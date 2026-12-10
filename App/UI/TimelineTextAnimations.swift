// A text's Animations: In, Out and Loop slots, None first in each, a grid of tiles each showing ABC123 doing its
// animation over and over (drawn by the same TextAnimations the export uses, only the tiles on screen playing), and a
// slider at the foot for how long it lasts or how fast it loops. A pick is one undo step, plays once and stops.
import SwiftUI
import VideoAgentCore

struct TextAnimationsPage: View {
  let model: TimelineEditorModel
  /// The first pick drops the panel, as a template's does, and the text plays.
  let picked: () -> Void
  enum Slot: String, CaseIterable { case enter = "In", exit = "Out", loop = "Loop" }
  @State private var slot = Slot.enter
  /// The slider's knob held: its value shows in a bubble over it ("1.3s").
  @State private var held = false
  @State private var searching = false
  @State private var query = ""

  private var motion: EditDocument.TextMotion? {
    let t = model.panelText
    switch slot { case .enter: return t?.enter; case .exit: return t?.exit; case .loop: return t?.loop }
  }

  /// Active slot's matching animations; when a query has no match in the active slot, also checks the other slots.
  private var shownKinds: [(slot: Slot, kind: (id: String, name: String))] {
    let list = (slot == .loop ? TextAnimations.loops : TextAnimations.moves)
      .filter { TextAnimations.matches($0, query: query, out: slot == .exit) }
      .map { (slot, $0) }
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, list.isEmpty else { return list }
    return Slot.allCases.filter { $0 != slot }.flatMap { s in
      (s == .loop ? TextAnimations.loops : TextAnimations.moves)
        .filter { TextAnimations.matches($0, query: trimmed, out: s == .exit) }
        .map { (s, $0) }
    }
  }

  var body: some View {
    let items = shownKinds
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    VStack(spacing: 8) {
      if searching {
        HStack(spacing: 10) {
          HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 13)).foregroundStyle(VA.dim)
            TextField("Search animations", text: $query).font(.footnote).foregroundStyle(VA.text)
              .textInputAutocapitalization(.never).autocorrectionDisabled()
              .accessibilityIdentifier("timeline.textAnimSearch")
          }
          .padding(.horizontal, 10).frame(minHeight: 30).background(VA.bg, in: Capsule())
          Button("Cancel") { searching = false; query = "" }.font(.footnote).foregroundStyle(VA.text)
            .accessibilityIdentifier("timeline.textAnimSearchCancel")
        }
        .padding(.horizontal, 16)
      } else {
        HStack(spacing: 18) {
          Button { searching = true } label: { Image(systemName: "magnifyingglass").font(.system(size: 14)).frame(minWidth: 26, minHeight: 30) }
            .buttonStyle(.plain).foregroundStyle(VA.text)
            .accessibilityLabel("Search animations")
            .accessibilityIdentifier("timeline.textAnimSearchOpen")
          ForEach(Slot.allCases, id: \.self) { s in
            Button { slot = s } label: {
              Text(s.rawValue).font(.footnote.weight(.semibold)).foregroundStyle(slot == s ? VA.text : VA.dim).frame(minHeight: 30)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(slot == s ? .isSelected : [])
            .accessibilityIdentifier("timeline.textAnimSlot.\(s.rawValue.lowercased())")
          }
          Spacer()
        }
        .padding(.horizontal, 16)
      }
      ScrollView {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
          if trimmed.isEmpty {
            Button { pick(nil) } label: { tile(on: motion == nil || motion == .off) { Image(systemName: "circle.slash").font(.system(size: 20)).foregroundStyle(VA.dim) } }
              .buttonStyle(.plain)
              .accessibilityLabel("None")
              .accessibilityIdentifier("timeline.textAnim.none")
          }
          ForEach(Array(items.enumerated()), id: \.offset) { n, item in
            let s = item.slot, k = item.kind
            let active = s == slot && motion?.kind == k.id
            let label = TextAnimations.name(k, out: s == .exit)
            Button { if s != slot { slot = s }; pick(k.id, in: s) } label: {
              tile(on: active, name: s == slot ? label : "\(label) (\(s.rawValue))") { TextAnimationLoop(kind: k.id, slot: s, phase: Double(n) * 0.11) }
            }
              .buttonStyle(.plain)
              .accessibilityLabel(label)
              .accessibilityAddTraits(active ? .isSelected : [])
              .accessibilityIdentifier("timeline.textAnim." + k.id)
          }
        }
        .padding(.horizontal, 12)
      }
      if let m = motion, m != .off {                    // how long it lasts, or how fast it loops
        let longest = min(TextAnimations.longest, max(0.1, model.panelText?.length ?? 1))
        let amount = slot == .loop ? (m.speed ?? 1) : min(longest, m.dur ?? TextAnimations.defaultDuration)
        slider(slot == .loop ? "Speed" : "Length", id: "timeline.textAnimAmount", value: amount,
               in: slot == .loop ? 0.25...3 : 0.1...max(0.11, longest),
               bubble: slot == .loop ? String(format: (amount * 10).rounded() == amount * 10 ? "%.1fx" : "%.2fx", amount) : String(format: "%.1fs", amount)) { v in
          model.styleLive { c, i in
            switch slot {
            case .enter: c.setTextMotion(i, enter: .init(kind: m.kind, dur: v))
            case .exit: c.setTextMotion(i, exit: .init(kind: m.kind, dur: v))
            case .loop: c.setTextMotion(i, loop: .init(kind: m.kind, speed: v))
            }
          }
        } done: { model.endStyleLive("Animation"); model.playTextOnce(slot) }
      }
    }
    .padding(.vertical, 8)
  }

  private func pick(_ kind: String?, in targetSlot: Slot? = nil) {
    let activeSlot = targetSlot ?? slot
    // (each animation starts at its own length, TextAnimations.startLength, no longer than what the text has left on
    // screen beside its other In or Out, as a sticker's: TimelineCut.setOverlayMotion; the one already picked, tapped
    // again, keeps the length it has)
    let t = model.panelText, other = activeSlot == .enter ? t?.exit : activeSlot == .exit ? t?.enter : nil
    let current = activeSlot == .enter ? t?.enter : activeSlot == .exit ? t?.exit : t?.loop
    func length(_ k: String) -> Double {
      k == current?.kind ? (current?.dur ?? TextAnimations.defaultDuration)
        : TextAnimations.startLength(k, out: activeSlot == .exit, textLength: t?.length ?? TextAnimations.longest, delay: t?.delay ?? 0, beside: other)
    }
    model.styleText("Animation") { c, i in
      switch activeSlot {
      case .enter: c.setTextMotion(i, enter: kind.map { .init(kind: $0, dur: length($0)) } ?? .off)
      case .exit: c.setTextMotion(i, exit: kind.map { .init(kind: $0, dur: length($0)) } ?? .off)
      case .loop: c.setTextMotion(i, loop: kind.map { .init(kind: $0, speed: 1) } ?? .some(nil))
      }
    }
    if kind != nil { picked(); model.playTextOnce(activeSlot) }
  }

  private func tile(on: Bool, name: String? = nil, @ViewBuilder _ face: () -> some View) -> some View {
    VStack(spacing: 4) {
      face()
        // (its picture can reach past the tile, clipped only where it's drawn: Electric's sparks over Flame beside it would
        // take Flame's taps; the tile's own square takes them instead)
        .allowsHitTesting(false)
        .frame(height: 46).frame(maxWidth: .infinity)
        .background(VA.bg, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(on ? VA.gold : .clear, lineWidth: 2))
      if let name { Text(name).font(.system(size: 10)).foregroundStyle(on ? VA.text : VA.dim).lineLimit(1).minimumScaleFactor(0.75) }
    }
  }

  private func slider(_ name: String, id: String, value: Double, in range: ClosedRange<Double>, bubble: String, _ change: @escaping (Double) -> Void, done: @escaping () -> Void) -> some View {
    HStack(spacing: 8) {
      Text(name).font(.caption).foregroundStyle(VA.dim).frame(width: 52, alignment: .leading)
      Slider(value: Binding(get: { value }, set: { change($0) }), in: range) { editing in held = editing; if !editing { done() } }
        .tint(VA.text)
        .accessibilityIdentifier(id)
        .onDisappear { held = false }                       // (taken away mid-drag, by an undo or another text: no bubble left up)
        // its value in a bubble over the knob while it's held, as the sticker animations' lengths bar shows its own
        .overlay(alignment: .topLeading) {
          if held {
            GeometryReader { g in
              let knob: CGFloat = 28, share = CGFloat((value - range.lowerBound) / max(0.0001, range.upperBound - range.lowerBound))
              Text(bubble).font(.caption2.monospacedDigit()).foregroundStyle(.black)
                .padding(.horizontal, 6).padding(.vertical, 2).background(.white, in: Capsule()).fixedSize()
                .position(x: knob / 2 + min(1, max(0, share)) * (g.size.width - knob), y: -10)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)                      // (the slider says its own value)
          }
        }
    }
    .padding(.horizontal, 16)
  }
}

/// ABC123 doing an animation over and over, by the same code as the export.
struct TextAnimationLoop: View {
  let kind: String
  let slot: TextAnimationsPage.Slot
  let phase: Double

  var body: some View {
    if TextAnimationEffects.drawsTile(kind, loop: slot == .loop) {
      effectTile                                        // drawn by the render's own code, twenty times a second
    } else {
      plainTile
    }
  }

  /// An effect one's tile: its ABC123 picture as the render draws it (TextAnimationEffects.tile), moved as its frame says.
  private var effectTile: some View { EffectAnimationTile(kind: kind, slot: slot, phase: phase) }

  private var plainTile: some View {
    TimelineView(.animation) { ctx in
      let f = frame(ctx.date.timeIntervalSinceReferenceDate + phase)
      words(f)
        .mask(alignment: .leading) {                    // (a wipe only: a letter moving above or below isn't cut)
          GeometryReader { g in Rectangle().frame(width: g.size.width * f.reveal, height: g.size.height * 9).offset(y: -g.size.height * 4) }
        }
        .overlay {                                      // a named preset's shine across the words
          if let at = f.shine {
            LinearGradient(colors: [.white.opacity(0), .white.opacity(0.95), .white.opacity(0)], startPoint: .leading, endPoint: .trailing)
              .frame(width: 14).rotationEffect(.degrees(20))
              .offset(x: (at - 0.5) * 52)
              .mask { words(f, plain: true) }
          }
        }
        .colorMultiply(f.tint.map(TimelineTexts.colour) ?? .white)
        .saturation(1 - f.grey)
        .shadow(color: f.glow > 0 ? TimelineTexts.colour(f.glowHue ?? f.tint ?? -1) : .clear, radius: f.glow / 12)
        .blur(radius: f.blur / 8 + f.pixel / 25)         // (a mosaic's blocks: softened, at a tile's size)
        .scaleEffect(x: f.scale * f.squashX, y: f.scale)
        .rotationEffect(.degrees(f.rotate))
        .offset(x: f.dx / 10, y: f.dy / 10)
        .opacity(f.opacity)
    }
  }

  /// ABC123, or each of its letters moved on its own (a tile's points are about a tenth of the edit's pixels).
  @ViewBuilder private func words(_ f: TextFrame, plain: Bool = false) -> some View {
    let font = Font.system(size: 13, weight: .bold)
    if !plain, let poses = f.letters, poses.count == Self.letters.count {
      HStack(spacing: 0) {
        ForEach(Self.letters.indices, id: \.self) { i in
          let pose = poses[i], shown = pose.shows.map { Self.letters.indices.contains($0) ? Self.letters[$0] : Self.letters[i] } ?? Self.letters[i]
          Text(String(shown)).font(font).foregroundStyle(pose.tint.map { let c = TextAnimations.tint($0); return Color(red: c.r, green: c.g, blue: c.b) } ?? VA.text)
            .fixedSize()
            .scaleEffect(x: pose.scale * pose.squash, y: pose.scale)
            .rotationEffect(.degrees(pose.rotate))
            // (a gathered pose, Donut's, moves from the middle: about 8.5 points a letter from its place)
            .offset(x: pose.dx / 6 - pose.gather * (Double(i) - Double(Self.letters.count - 1) / 2) * 8.5, y: pose.dy / 6)
            .opacity(pose.opacity)
            .zIndex(pose.gather > 0 ? pose.scale : 0)
        }
      }
    } else {
      Text("ABC123").font(font).foregroundStyle(VA.text).fixedSize()
    }
  }
  private static let letters = Array("ABC123")

  /// Where the tile's words are at `now`: a short block run from the start, over and over.
  private func frame(_ now: Double) -> TextFrame {
    // (a Loop runs on, round a long block; an In or Out plays over a short one, over and over)
    let length = slot == .loop ? 25 : 1.4, t = now.truncatingRemainder(dividingBy: slot == .loop ? 24 : length + 0.4)
    var b = EditDocument.TextBlock(lines: ["ABC123"], size: 70, top: 0, from: 0, to: length)
    b.enter = .off; b.exit = .off
    switch slot {
    case .enter: b.enter = .init(kind: kind, dur: 0.6)
    case .exit: b.exit = .init(kind: kind, dur: 0.6)
    case .loop: b.loop = .init(kind: kind, speed: 1)
    }
    return TextAnimations.frame(b, at: t, frameHeight: 300) ?? TextFrame(opacity: slot == .exit ? 0 : 1)
  }
}

/// An effect one's tile (TextAnimationEffects: particles, fire, electricity, glitch, bends): its ABC123 drawn by the render's own
/// code a dozen times a second on a queue of its own, so many tiles at once don't hold up the screen; only while it's
/// on screen.
private struct EffectAnimationTile: View {
  let kind: String
  let slot: TextAnimationsPage.Slot
  let phase: Double
  @State private var made: (image: CGImage, origin: CGPoint, frame: TextFrame, middle: CGPoint)?

  var body: some View {
    let k = 1.0 / 3                                     // (tile points per picture px: 240 px across about 80 points)
    Group {
      if let made {
        Image(decorative: made.image, scale: 1).resizable()
          .frame(width: CGFloat(made.image.width) * k, height: CGFloat(made.image.height) * k)
          .scaleEffect(x: made.frame.scale * made.frame.squashX, y: made.frame.scale, anchor: UnitPoint(x: made.middle.x / Double(made.image.width), y: made.middle.y / Double(made.image.height)))
          .rotationEffect(.degrees(made.frame.rotate))
          // (its words in the tile's middle, however far its particles reach one way)
          .offset(x: (Double(made.image.width) / 2 - made.middle.x + made.frame.dx) * k, y: (Double(made.image.height) / 2 - made.middle.y + made.frame.dy) * k)
          .opacity(made.frame.opacity)
      } else {
        Color.clear
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .clipped()                                          // (nor past its tile)
    .task(id: kind + slot.rawValue) {
      let loop = slot == .loop, out = slot == .exit, length = loop ? 24.0 : 1.8, kind = kind, phase = phase
      while !Task.isCancelled {
        let now = (Date().timeIntervalSinceReferenceDate + phase).truncatingRemainder(dividingBy: length)
        let next = await Task.detached(priority: .utility) { TextAnimationEffects.tile(kind, loop: loop, out: out, at: now) }.value
        made = next
        try? await Task.sleep(nanoseconds: 83_000_000)
      }
    }
  }
}
