// Aspect ratio: a row of shapes in the Inspector, titled Ratio with ✓ at its right: Original · 9:16 · 1:1 ·
// 16:9 · 4:3 · 3:4 · 2:1 · 2.35:1 · 1.85:1, each tile drawn in its own shape. A pick changes the edit's shape at
// the tap, one undo step ("Canvas"); ✓ only closes the row.
//
// The change itself is the core's (TimelineCut.setShape, the `.whole` rule): each clip goes on showing what it showed,
// whole in the new frame with the background round it, at the size its Transform gives it; texts, stickers and captions
// keep their share of the frame's width. While the row is open the clip under the playhead is moved, pinched and turned
// on the preview without being selected (ClipPlaceGestures, TimelineKeyframes.swift), per clip, each its own step.
import SwiftUI
import AVFoundation
import VideoAgentCore

/// The row while it's open: each main-track clip's upright size, read as it opens so a pick applies at the tap.
@MainActor final class RatioSession {
  private(set) var sizes: [String: CGSize] = [:]
  /// The clips looked at already (one whose file isn't on this device has no size, and isn't waited for again).
  private var tried: Set<String> = []
  private var reading: Task<Void, Never>?
  /// Cancels any previous in-flight pick when tapping ratios rapidly before clip sizes finish settling.
  var pendingPick: Task<Void, Never>?
  private weak var model: TimelineEditorModel?

  init(model: TimelineEditorModel) {
    self.model = model
    reading = Task { [weak self] in await self?.read() }
  }

  func cancelPendingPick() {
    pendingPick?.cancel()
    pendingPick = nil
  }

  private func read() async {
    guard let model else { return }
    for clip in Set(model.cut.pieces.map(\.clip)) where !tried.contains(clip) {
      let size = await model.uprightSize(clip)
      tried.insert(clip)
      if let size { sizes[clip] = size }
    }
  }

  /// Whether a pick can apply now: every clip on the track has been looked at.
  var complete: Bool { model?.cut.pieces.allSatisfy { tried.contains($0.clip) } ?? true }

  /// The sizes once every clip on the track now has been looked at (one added, or brought back by Undo, since it opened).
  func settle() async -> [String: CGSize] {
    let before = reading
    let task = Task { [weak self] in await before?.value; await self?.read() }
    reading = task
    await task.value
    return sizes
  }
}

extension TimelineEditorModel {
  /// The undo step's name (its message is "Canvas: " and the shape now showing, not "Undo: Canvas").
  static let canvasStep = "Canvas"
  /// The row's first tile: the first clip's shape.
  static let originalRatio = AutoReframe.original

  /// The Ratio row opened: nothing selected, the video stopped where it is.
  func openRatio() {
    pause()
    selected = nil; selectedTrack = nil; selectedText = nil; selectedCaption = nil; selectedOverlay = nil; selectedClipOverlay = nil
    ratio = RatioSession(model: self)
  }

  /// ✓ (or the row giving way: RatioGivesWay): the row closed. Every pick already applied at its tap.
  func closeRatio() {
    guard let session = ratio else { return }
    session.cancelPendingPick()
    if clipPlaceBase != nil { closeClipPlace() }
    ratio = nil
  }

  /// Whether anything on the timeline is selected, or Draw is open (the row gives way to it).
  var ratioGivesWay: Bool {
    selected != nil || selectedTrack != nil || selectedText != nil || selectedCaption != nil || selectedOverlay != nil
      || selectedClipOverlay != nil || transitionCut != nil || draw != nil
  }

  /// A clip's upright picture size (the edit's turn included), nil when its file isn't on this device.
  func uprightSize(_ clip: String) async -> CGSize? {
    guard let file = store.media[clip] else { return nil }
    if cut.photos.contains(clip) { return PhotoLoader.size(file) }
    let asset = AVURLAsset(url: file)
    guard let v = try? await asset.loadTracks(withMediaType: .video).first, let (n, xf) = try? await v.load(.naturalSize, .preferredTransform) else { return nil }
    return TimelinePreview.upright(size: n, transform: xf, rotate: clipRotate(clip)).1
  }

  /// The edit's size for a picture of this size: one of the row's shapes when it is one (within 1 %), else its own shape
  /// with the shorter side 1080 (the longer 1920 for one wider than 16:9), even numbers, as the row's own sizes.
  static func canvas(for picture: CGSize) -> TimelineCut.Shape? { TimelineCut.shape(forPicture: picture) }

  /// What a shape is called: the name it was picked by (Original), else the row's name for it, else its size.
  static func ratioName(_ cut: TimelineCut) -> String {
    cut.shapeName ?? AutoReframe.shape(width: cut.shape.width, height: cut.shape.height)?.name ?? "\(cut.shape.width) × \(cut.shape.height)"
  }

  /// The tile lit: Original while an empty project is still adapting to its first clip, else the one picked, else the
  /// edit's shape when the row has it. Nil for a shape that isn't on the row.
  var ratioLit: String? {
    if cut.pieces.isEmpty && takesFirstShape { return Self.originalRatio }
    return cut.shapeName ?? AutoReframe.shape(width: cut.shape.width, height: cut.shape.height)?.name
  }

  /// A tile tapped: the edit turns to that shape now, one undo step. Original is the first clip's shape.
  func pickRatio(_ name: String) {
    guard let session = ratio else { return }
    session.cancelPendingPick()
    if session.complete { applyRatio(name, sizes: session.sizes) }
    else {
      session.pendingPick = Task {
        let sizes = await session.settle()
        guard !Task.isCancelled, ratio === session else { return }
        applyRatio(name, sizes: sizes)
      }
    }
  }

  /// Apply an aspect ratio directly from the desktop Ratio menu or the Project Settings modal without opening the Ratio bar.
  func setDesktopRatio(_ name: String) {
    desktopRatioTask?.cancel()
    desktopRatioTask = nil
    let session = ratio ?? RatioSession(model: self)
    session.cancelPendingPick()
    if session.complete {
      applyRatio(name, sizes: session.sizes)
    } else {
      desktopRatioTask = Task {
        let sizes = await session.settle()
        guard !Task.isCancelled else { return }
        applyRatio(name, sizes: sizes)
      }
    }
  }

  private func applyRatio(_ name: String, sizes: [String: CGSize]) {
    var shape: TimelineCut.Shape
    if name == Self.originalRatio {
      if cut.pieces.isEmpty {
        // an empty project goes back to adapting to the first clip added later
        store.settings.ratio = "9:16"
        store.settings.shapePicked = nil
        store.saveMeta()
        let fallback = TimelineCut.Shape(width: 1080, height: 1920)
        pause()
        if cut.shape != fallback || cut.shapeName != nil {
          change(Self.canvasStep) { $0.setShape(fallback, frames: sizes, rule: .whole, name: nil) }
        }
        return
      }
      guard let first = cut.pieces.first, let size = sizes[first.clip], let s = Self.canvas(for: size) else {
        show("Couldn't read the first clip's shape", for: 2); return
      }
      shape = s
    } else {
      guard let s = AutoReframe.shape(named: name) else { return }
      shape = .init(width: s.width, height: s.height)
      // Lock the chosen ratio on the project so adding clips later (or reopening) keeps this ratio rather than taking
      // the first clip's dimensions.
      store.settings.ratio = name
      store.settings.shapePicked = true
      store.saveMeta()
    }
    // the shape the edit has already (within 1 %, as the tile is lit): its own width and height stay, so tapping the
    // lit tile changes nothing and Original on a video of the first clip's shape changes only the name
    if abs(shape.aspect / cut.shape.aspect - 1) < 0.01 { shape = cut.shape }
    pause()
    change(Self.canvasStep) { $0.setShape(shape, frames: sizes, rule: .whole, name: name == Self.originalRatio ? name : nil) }
  }

  /// Undo or Redo with the row open: a step made with something selected doesn't select it again (the row stays, and
  /// the lit tile follows): nothing is selected while the row is up.
  func ratioKeepsTheBar() {
    guard ratio != nil else { return }
    selected = nil; selectedTrack = nil; selectedText = nil; selectedCaption = nil; selectedOverlay = nil; selectedClipOverlay = nil
  }

  /// What Undo or Redo says over the preview: "Undo: Split", or for a change of shape "Canvas: " and the shape now
  /// showing.
  func historyNote(_ kind: String, _ step: String) -> String {
    step == Self.canvasStep ? "Canvas: \(Self.ratioName(cut))" : "\(kind): \(step)"
  }

  /// The clip a drag or pinch on the preview places: the selected one, or with the Ratio row open the one under the playhead
  /// (the last one past the end), unselected.
  var placing: Int? {
    if let selected { return selected }
    guard ratio != nil, !cut.pieces.isEmpty else { return nil }
    return cut.index(at: time) ?? cut.pieces.count - 1
  }
  /// Its Transform at the playhead.
  var placingTransform: EditDocument.PieceTransform {
    placing.flatMap { cut.pieces.indices.contains($0) ? cut.transform($0, at: time) : nil } ?? .init()
  }
}

/// The row in the Inspector: the shapes, then the title centred with ✓ at its right.
struct RatioPanel: View {
  let model: TimelineEditorModel
  var body: some View {
    VStack(spacing: 0) {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(alignment: .bottom, spacing: 14) {
          tile(TimelineEditorModel.originalRatio, aspect: 1)
          ForEach(AutoReframe.shapes.sorted { Self.order($0.name) < Self.order($1.name) }) { s in tile(s.name, aspect: s.aspect) }
        }
        .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 6)
      }
      ZStack {
        Text("Ratio").font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
          .accessibilityAddTraits(.isHeader)
        Button { model.closeRatio() } label: {
          Image(systemName: "checkmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(VA.text).frame(width: 44, height: 44)
        }
        .accessibilityLabel("Done")
        .accessibilityIdentifier("timeline.ratioDone")
        .frame(maxWidth: .infinity, alignment: .trailing)
      }
      .padding(.horizontal, 8)
      Spacer(minLength: 0)
    }
    .background(VA.card)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("timeline.ratioPanel")
  }

  /// Aspect ratio tile order (`5.8"` retired while keeping backward-compatible decoding in `AutoReframe`).
  static let names = ["9:16", "1:1", "16:9", "4:3", "3:4", "2:1", "2.35:1", "1.85:1"]
  private static func order(_ name: String) -> Int { names.firstIndex(of: name) ?? names.count }

  /// A shape's tile: a dark rounded box of that shape (Original's a square with two corner brackets), a platform's own
  /// logo on it where one is in the app (RatioLogo), a plain outline otherwise; lit, a white outline and a white name.
  private func tile(_ name: String, aspect a: Double) -> some View {
    let lit = model.ratioLit == name
    let w = a >= 1 ? min(72, 40 * a) : max(24, 50 * a), h = a >= 1 ? max(28, w / a) : 50
    return Button { withAnimation(.easeInOut(duration: 0.25)) { model.pickRatio(name) } } label: {
      VStack(spacing: 6) {
        ZStack {
          RoundedRectangle(cornerRadius: 7).fill(VA.text.opacity(0.12)).frame(width: w, height: h)
          if name == TimelineEditorModel.originalRatio {
            RatioBrackets().stroke(VA.text, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round)).frame(width: w * 0.46, height: h * 0.46)
          } else if let logo = RatioLogo.asset(name) {
            // the file as the company made it, its own clear space round the mark, as large as the tile lets it be
            Image(logo).resizable().scaledToFit().frame(width: w, height: h * logo.heightShare)
              .accessibilityIdentifier("timeline.ratioLogo." + name)
              .accessibilityHidden(!RatioLogo.probed)            // (VoiceOver reads the shape; UI tests find the logo)
          } else {
            RoundedRectangle(cornerRadius: 2).strokeBorder(VA.text.opacity(0.7), lineWidth: 1.4).frame(width: w * 0.5, height: h * 0.5)
          }
        }
        .padding(3)
        .overlay { if lit { RoundedRectangle(cornerRadius: 10).strokeBorder(.white, lineWidth: 2) } }
        .frame(height: 58, alignment: .bottom)
        Text(name).font(.caption2).foregroundStyle(lit ? .white : VA.dim).lineLimit(1).fixedSize()
      }
    }
    .buttonStyle(.plain)
    .disabled(model.cut.pieces.isEmpty)
    .accessibilityLabel(name)
    .accessibilityAddTraits(lit ? .isSelected : [])
    .accessibilityIdentifier("timeline.ratio." + name)
  }
}

/// Original's mark: two corner brackets, top left and bottom right.
struct RatioBrackets: Shape {
  func path(in r: CGRect) -> Path {
    var p = Path()
    let k = min(r.width, r.height) * 0.42
    p.move(to: CGPoint(x: r.minX, y: r.minY + k)); p.addLine(to: CGPoint(x: r.minX, y: r.minY)); p.addLine(to: CGPoint(x: r.minX + k, y: r.minY))
    p.move(to: CGPoint(x: r.maxX, y: r.maxY - k)); p.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); p.addLine(to: CGPoint(x: r.maxX - k, y: r.maxY))
    return p
  }
}

/// The platforms' logos on four tiles (9:16 TikTok's, 1:1 Instagram's, 16:9 and 4:3 YouTube's). Each is the company's
/// own file from its own brand page, unaltered, in the asset catalogue under the name here; a tile whose file isn't in
/// the app is drawn plain.
/// - TikTok: its simplified Note, black on the light tile and white on the dark one, as TikTok's rules say for a Note on
///   a background that isn't plain black or white. Its file carries its own clear space.
/// - Instagram: its glyph, black on the light tile and white on the dark one, the two colours its brand allows for the
///   glyph alone. Its file has no clear space of its own, so it takes half the tile.
/// - YouTube: its full-colour icon, which reads on both tiles. Its file carries the clear space YouTube asks for (the
///   size of the icon's triangle on every side).
enum RatioLogo {
  struct Asset {
    let name: String
    /// How much of the tile's height the file (mark and clear space) may take: the most that keeps it inside the tile.
    let heightShare: CGFloat
  }
  static let assets: [String: Asset] = [
    "9:16": Asset(name: "RatioLogoTikTok", heightShare: 0.6),
    "1:1": Asset(name: "RatioLogoInstagram", heightShare: 0.5),    // (its file has no clear space round it: half the tile)
    "16:9": Asset(name: "RatioLogoYouTube", heightShare: 0.92),
    "4:3": Asset(name: "RatioLogoYouTube", heightShare: 0.92),
  ]
  /// The tile's logo when its file is in the app.
  static func asset(_ shape: String) -> Asset? { assets[shape].flatMap { UIImage(named: $0.name) == nil ? nil : $0 } }
  /// UI tests find the logos (VoiceOver doesn't: it reads the tile's shape).
  static let probed = ProcessInfo.processInfo.arguments.contains("-uiPreview")
}

extension Image {
  init(_ logo: RatioLogo.Asset) { self.init(logo.name) }
}

/// Over the preview while the row is open: a hint across the top.
struct RatioHint: View {
  let model: TimelineEditorModel
  var body: some View {
    Text("Pinch on the trackpad to resize your video").font(.footnote).foregroundStyle(.white.opacity(0.85))
      .shadow(color: .black.opacity(0.6), radius: 2, y: 1)
      .padding(.top, 8).allowsHitTesting(false)
      .accessibilityIdentifier("timeline.ratioHint")
      .background { if Self.probed { probe } }
  }

  private static let probed = ProcessInfo.processInfo.arguments.contains("-uiPreview")
  /// For UI tests only: the clip under the playhead as the preview frames it (its number, the share of the frame's
  /// width and height its picture covers before its Transform, and its Transform's size), and the first text's size and
  /// middle as shares of the frame.
  private var probe: some View {
    Color.clear.frame(width: 1, height: 1).allowsHitTesting(false)
      .accessibilityElement().accessibilityLabel("Clip on the preview").accessibilityValue(Self.reading(model))
      .accessibilityIdentifier("timeline.ratioProbe")
  }
  static func reading(_ model: TimelineEditorModel) -> String {
    let cut = model.cut, out = CGSize(width: cut.shape.width, height: cut.shape.height)
    var parts: [String] = []
    if let i = model.placing, cut.pieces.indices.contains(i) {
      let p = cut.pieces[i], zoom = cut.transform(i, at: model.time)?.zoom ?? 1
      // where its picture sits before its Transform: its crop fitted in the frame, the whole frame for a clip with none
      // (a photo's own box is the model's, after its Transform: taken back out by its size)
      let on = p.crop.map { Framing.shown($0.cg, out) } ?? (p.photo ? model.shown(i).applying(CGAffineTransform(scaleX: out.width / zoom, y: out.height / zoom)) : CGRect(origin: .zero, size: out))
      let w = on.width, h = on.height
      parts.append(String(format: "clip %d w %.3f h %.3f zoom %.3f", i + 1, w / out.width, h / out.height, zoom))
    }
    if let t = cut.texts.first {
      let tall = Double(max(1, t.lines.count)) * 1.32
      parts.append(String(format: "text size %.4f mid %.3f x %.3f", t.size / out.width, (t.top + tall * t.size / 2) / out.height, (t.x ?? 0) / out.width))
    }
    return parts.joined(separator: " | ")
  }
}

/// The row closes when something on the timeline is selected or Draw opens.
struct RatioGivesWay: ViewModifier {
  let model: TimelineEditorModel
  func body(content: Content) -> some View {
    content.onChange(of: model.ratioGivesWay) { if model.ratioGivesWay { model.closeRatio() } }
  }
}
