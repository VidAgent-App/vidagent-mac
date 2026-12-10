// A template's slots while they're filled from the media picker: numbered slots along the bottom of the picker, each with
// its length, the next one to fill framed, "Select 3 items" and Next. A tap on a clip fills the framed slot; a clip
// shorter than that slot is dimmed; the same clip can fill several slots (its tile then reads ×2). A filled slot shows
// the clip's picture with a − badge that empties it, and a tap on it opens "Drag to select your highlight moment"
// (PartChooser, TimelineReplace.swift). Each slot starts on the clip's best moment (the engine's
// suggestion), so nobody has to drag, and a line on the tray says so. `TemplateSlotFilling` is what's in the slots;
// `TemplateSlotTray` draws them. The picker itself is ReplacePicker with `slots` set (TimelineReplace.swift): the same
// grid, tabs and Photos access as the timeline's +.
import SwiftUI

/// A filled slot, as the engine is asked for its best moment: which slot, the clip in it as the picker names it (a clip
/// of the video by its id, one from the Photos library by `ph:` and its asset), and a video's length.
struct TemplateMomentAsk: Equatable {
  let slot: Int
  let source: String
  let photo: Bool
  let duration: Double
}

/// One of a template's slots as the tray shows it: its number (from 1), how long it's on screen (what its tile says)
/// and how much footage a video needs to fill it (more than its seconds when it plays fast): a shorter video can't.
struct TemplateSlotInfo: Identifiable, Equatable {
  let id: Int
  let seconds: Double
  var footage: Double
  init(id: Int, seconds: Double, footage: Double? = nil) { self.id = id; self.seconds = seconds; self.footage = footage ?? seconds }
  var label: String { String(format: "%.1fs", seconds) }
  /// Seconds a video may fall short of a slot and still fill it (a file's length is rarely exact to the frame).
  static let slack = 0.05
  /// Whether a video this long can fill it. A photo always can.
  func fits(_ duration: Double) -> Bool { duration >= footage - Self.slack }
  /// The latest a video this long can start in it.
  func latestStart(_ duration: Double) -> Double { max(0, duration - footage) }
}

/// What's in the slots. A clip is named as the picker names it: a clip of the video by its id, one from the Photos
/// library by `ph:` and its asset (PhotosLibrary.prefix), which isn't copied in until Next.
@MainActor @Observable final class TemplateSlotFilling {
  struct Fill: Equatable {
    var source: String
    var photo: Bool
    /// A video's length in seconds (nil for a photo).
    var duration: Double?
    /// Where its part starts in the clip, in seconds.
    var start = 0.0
    /// The person chose `start` in the highlight picker: a suggestion arriving later leaves it alone.
    var chosen = false
  }
  let slots: [TemplateSlotInfo]
  private(set) var fills: [Fill?]
  /// Bumped when a slot is filled or emptied (not when its moment changes): the picker's thumbnails follow it.
  private(set) var revision = 0

  init(slots: [TemplateSlotInfo]) {
    self.slots = slots
    fills = Array(repeating: nil, count: slots.count)
  }

  /// The slot the next tap fills: the first empty one (the one framed), nil when they're all filled.
  var next: Int? { fills.firstIndex { $0 == nil } }
  var complete: Bool { !slots.isEmpty && next == nil }
  var filled: Int { fills.filter { $0 != nil }.count }
  /// How many slots a clip fills (its tile's ×2).
  func count(of source: String) -> Int { fills.filter { $0?.source == source }.count }

  /// Whether a tap on a clip does nothing now: every slot is filled, or it's a video shorter than the framed slot.
  /// A photo is never too short: it's held for as long as the slot runs.
  func dimmed(duration: Double?, photo: Bool) -> Bool {
    guard let i = next else { return true }
    if photo { return false }
    guard let duration else { return false }             // (its length not read yet: let the tap decide)
    return !slots[i].fits(duration)
  }

  /// A tap on a clip: into the framed slot. The slot's index, or nil when it didn't go in (dimmed).
  @discardableResult func fill(_ source: String, photo: Bool, duration: Double?) -> Int? {
    guard let i = next, !dimmed(duration: duration, photo: photo) else { return nil }
    fills[i] = Fill(source: source, photo: photo, duration: duration)
    revision += 1
    return i
  }

  /// The − badge: the slot empty again (it's the framed one next, if it's the first empty).
  func clear(_ i: Int) {
    guard fills.indices.contains(i), fills[i] != nil else { return }
    fills[i] = nil
    revision += 1
  }

  /// A fill's source changed its name (a clip from the Photos library copied in at Next: its id in the video).
  func rename(_ source: String, to id: String) {
    for i in fills.indices where fills[i]?.source == source { fills[i]?.source = id }
  }

  /// Where a slot's part starts: the highlight picker's ✓ (`chosen`), or the suggested best moment, which never
  /// replaces a moment the person chose. Kept inside the clip.
  func setStart(_ i: Int, _ start: Double, chosen: Bool, source: String? = nil) {
    guard fills.indices.contains(i), var f = fills[i], !f.photo else { return }
    if let source, f.source != source { return }         // (the slot was emptied or filled with another clip meanwhile)
    if !chosen, f.chosen { return }
    f.start = min(max(0, start), f.duration.map(slots[i].latestStart) ?? .infinity)
    if chosen { f.chosen = true }
    fills[i] = f
  }

  /// The filled slots that hold a video, as the engine is asked for their best moments.
  var asks: [TemplateMomentAsk] {
    slots.indices.compactMap { i in
      guard let f = fills[i], !f.photo, let d = f.duration else { return nil }
      return TemplateMomentAsk(slot: slots[i].id, source: f.source, photo: false, duration: d)
    }
  }

  /// The best moments (by slot number) as they are for the slots filled now: each slot the person hasn't set themselves
  /// starts there. A clip that fills two slots gets a part of its own for each, so every one is set again as slots
  /// fill and empty.
  func apply(moments: [Int: Double]) {
    for i in slots.indices { if let start = moments[slots[i].id] { setStart(i, start, chosen: false) } }
  }

  /// The slots filled in order from `sources` (the card "Add clips from project?"): each empty slot takes the next
  /// source long enough for it, going round the sources again when there are fewer than slots (one clip then fills
  /// several, as a tap can). How many went in.
  @discardableResult func fillInOrder(_ sources: [(source: String, photo: Bool, duration: Double?)]) -> Int {
    guard !sources.isEmpty else { return 0 }
    var k = 0, n = 0
    for i in slots.indices where fills[i] == nil {
      for step in 0..<sources.count {
        let s = sources[(k + step) % sources.count]
        guard s.photo || slots[i].fits(s.duration ?? 0) else { continue }
        fills[i] = Fill(source: s.source, photo: s.photo, duration: s.duration)
        k = (k + step + 1) % sources.count
        n += 1
        break
      }
    }
    if n > 0 { revision += 1 }
    return n
  }
}

struct TemplateSlotTray: View {
  let filling: TemplateSlotFilling
  /// A fill's picture (the picker's thumbnail of that clip), nil until it's read.
  let picture: (String) -> UIImage?
  /// A filled slot tapped: its highlight moment (a video's only).
  let open: (Int) -> Void
  let next: () -> Void
  /// What Next is doing ("Bringing in 2…", "Making your video…"), nil while it waits to be tapped.
  var busy: String? = nil

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      ScrollViewReader { proxy in
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 10) {
            ForEach(Array(filling.slots.enumerated()), id: \.element.id) { i, slot in
              tile(i, slot).id(slot.id)
            }
          }
          .padding(.horizontal, 16).padding(.top, 8)       // (room for the − badges over the tiles' corners)
        }
        // the framed slot stays in view as the slots fill (a template with more than fit across)
        .onChange(of: filling.next) { _, n in
          if let n { withAnimation(.snappy) { proxy.scrollTo(filling.slots[n].id, anchor: .center) } }
        }
      }
      Text("Each clip starts on its best moment. Click a slot to change it.")
        .font(.caption).foregroundStyle(VA.dim).lineLimit(2).fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 16)
        .accessibilityIdentifier("template.slots.hint")
      HStack(spacing: 12) {
        Text(busy ?? countLine).font(.subheadline).foregroundStyle(VA.text).lineLimit(1).minimumScaleFactor(0.8)
          .accessibilityIdentifier("template.slots.count")
        Spacer(minLength: 8)
        Button(action: next) {
          Text("Next").font(.subheadline.weight(.semibold)).foregroundStyle(.black)
            .padding(.horizontal, 22).frame(minHeight: 44)
            .background(VA.gold, in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .disabled(!filling.complete || busy != nil)
        .opacity(filling.complete && busy == nil ? 1 : 0.4)
        .accessibilityIdentifier("template.slots.next")
      }
      .padding(.horizontal, 16)
    }
    .padding(.top, 4).padding(.bottom, 10)
    .background(VA.bg)
    .overlay(alignment: .top) { Rectangle().fill(VA.line).frame(height: 1) }
    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)          // the tray keeps the grid above it in reach
  }

  private var countLine: String {
    let n = filling.slots.count, items = n == 1 ? "item" : "items"
    return filling.complete ? "\(n) \(items) selected" : "Select \(n) \(items)"
  }

  private func tile(_ i: Int, _ slot: TemplateSlotInfo) -> some View {
    let fill = filling.fills[i], framed = filling.next == i
    let shape = RoundedRectangle(cornerRadius: 8)
    return Button { if fill != nil { open(i) } } label: {
      ZStack {
        VA.card
        if let fill, let image = picture(fill.source) {
          Image(uiImage: image).resizable().scaledToFill().allowsHitTesting(false)
          Color.black.opacity(0.25)
        }
        Text(slot.label).font(.footnote.weight(.bold).monospacedDigit()).foregroundStyle(.white).shadow(radius: 2)
      }
      .frame(width: 60, height: 68)
      .clipShape(shape)
      .overlay(alignment: .topLeading) {
        Text("\(slot.id)").font(.caption2.weight(.bold)).foregroundStyle(.white)
          .frame(minWidth: 16, minHeight: 16).background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 4)).padding(4)
      }
      .overlay { if framed { shape.strokeBorder(VA.text, lineWidth: 2) } }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel("Slot \(slot.id), \(slot.label)")
    .accessibilityValue(fill == nil ? (framed ? "Next to fill" : "Empty") : (fill?.photo == true ? "Photo" : String(format: "From %.1f seconds", fill?.start ?? 0)))
    .accessibilityHint(fill == nil || fill?.photo == true ? "" : "Opens its highlight moment")
    .accessibilityIdentifier("template.slot.\(slot.id)")
    .overlay(alignment: .topTrailing) {
      if fill != nil {
        // (44 points to click, though the badge is small: it reaches past the tile's corner)
        Button { filling.clear(i) } label: {
          Image(systemName: "minus").font(.system(size: 11, weight: .heavy)).foregroundStyle(.black)
            .frame(width: 20, height: 20).background(.white, in: Circle())
            .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .offset(x: 18, y: -18)
        .accessibilityLabel("Empty slot \(slot.id)")
        .accessibilityIdentifier("template.slot.\(slot.id).clear")
      }
    }
  }
}

/// A tile's mark in the picker while a template's slots are filled: ×2 for a clip that fills two, nothing for one
/// that fills none (in place of the timeline's + numbering: PickCircle).
struct TemplateSlotCount: View {
  let count: Int
  var body: some View {
    Group {
      if count > 0 {
        Text("×\(count)").font(.caption.weight(.bold)).foregroundStyle(.black)
          .padding(.horizontal, 6).frame(minWidth: 26, minHeight: 22).background(VA.gold, in: RoundedRectangle(cornerRadius: 6))
          .shadow(color: .black.opacity(0.3), radius: 2)
      }
    }
    .padding(6)
    .allowsHitTesting(false)
  }
}
