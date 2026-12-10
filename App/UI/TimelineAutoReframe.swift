// Auto reframe: after Transform on a video clip's row. Its panel: the title and ✓, a line saying what it does, the shapes
// and Camera moving speed (Slow · Normal · Fast, starting at Normal). Tapping a shape finds the person through the clip
// on the device ("Applying auto reframe…" with its progress and ✕ to stop, on the preview's bottom left), then plays the
// clip: its whole picture dimmed with a bright box of the shape following them, and "Auto reframe applied". Moving the
// speed makes the camera's path again from what was found. ✓ turns the whole edit to that shape with the clip following
// its person (one undo step, "Auto reframe"); Original takes the clip's Auto reframe off and leaves the edit's shape. The
// path and the crop are AutoReframe's (VideoAgentCore), which the render draws the same. On a video overlay's row: the
// same panel, Camera moving speed on its three stops. While it's open the overlay shows its whole picture in a box of the
// picture's own shape, dimmed round the bright box of the shape picked; ✓ gives the overlay's box that shape (the same
// middle, the same width) with its picture following the person (TimelineCut.setClipOverlayReframe); the edit's shape
// stays. Crop and Auto reframe are never on together: each asks before taking the other off (TimelineEditor's
// reframeAsk).
import AVFoundation
import SwiftUI
import VideoAgentCore

/// The panel's state while it's open: the clip, the shape and speed picked, what was found and the path made from it.
@MainActor @Observable
final class ReframeSession {
  /// The piece it's open on (an overlay's: its place in the lane when it opened; `overlayTag` finds it again).
  let index: Int
  /// The overlay it's open on, by its name (its place in the list can change), nil for a main-track clip.
  let overlayTag: Int?
  var isOverlay: Bool { overlayTag != nil }
  let clip: String
  /// This panel's opening: a look still running when it's closed (or another opened) mustn't touch the preview.
  let id = UUID()
  private(set) var closed = false
  /// Whether this is the panel on screen.
  private var live: Bool { !closed && model?.reframing?.id == id }
  /// The footage looked at: the piece and a second either side (a later trim outwards still has a path).
  let from: Double, to: Double
  /// The shape picked: AutoReframe.original, a shape's name, or "" for the clip's Auto reframe as it was (the edit's shape
  /// isn't one of the panel's).
  private(set) var shape: String
  private(set) var speed: Double
  /// While it's looking for the person: how far, 0…1.
  private(set) var progress: Double?
  /// The camera's path for the shape picked (nil: Original).
  private(set) var path: EditDocument.AutoReframe?
  /// "Auto reframe applied", for a moment after a path is made.
  private(set) var applied = false
  /// The clip's upright picture size (for the box on the preview).
  private(set) var frame: CGSize?
  /// How long the last look took, and over how many seconds of footage (shown to UI tests and in the log).
  private(set) var timing: (footage: Double, seconds: Double)?
  /// Nothing changed yet: ✓ just closes.
  private(set) var touched = false
  @ObservationIgnored private var faces: AutoReframe.Faces?
  /// What the panel showed before the pick being looked for: ✕ (or a failed look) goes back to it.
  @ObservationIgnored private var before: (shape: String, path: EditDocument.AutoReframe?, speed: Double, touched: Bool)?
  @ObservationIgnored private var looking: Task<AutoReframe.Faces, Error>?
  @ObservationIgnored private var flash: Task<Void, Never>?
  @ObservationIgnored private weak var model: TimelineEditorModel?
  @ObservationIgnored private let file: URL
  @ObservationIgnored private let rotate: Int

  init?(model: TimelineEditorModel, index i: Int) {
    let cut = model.cut
    guard cut.pieces.indices.contains(i), !cut.pieces[i].photo, let file = model.store.media[cut.pieces[i].clip] else { return nil }
    let p = cut.pieces[i]
    self.model = model; index = i; overlayTag = nil; clip = p.clip; self.file = file; rotate = model.clipRotate(p.clip)
    from = max(0, p.a - 1); to = min(cut.sourceLength[p.clip] ?? (p.b + 1), p.b + 1)
    speed = p.reframe?.speed ?? AutoReframe.normal
    path = p.reframe
    // a clip already following its person shows the edit's shape picked; any other, Original
    shape = p.reframe == nil ? AutoReframe.original : AutoReframe.shape(width: cut.shape.width, height: cut.shape.height)?.name ?? ""
    Task { [weak self] in await self?.loadFrame() }
  }

  init?(model: TimelineEditorModel, overlay j: Int) {
    let cut = model.cut
    guard cut.clipOverlays.indices.contains(j), !cut.clipOverlays[j].photo, let file = model.store.media[cut.clipOverlays[j].clip] else { return nil }
    let o = cut.clipOverlays[j]
    self.model = model; index = j; overlayTag = o.tag.value; clip = o.clip; self.file = file; rotate = model.clipRotate(o.clip)
    from = max(0, o.a - 1); to = min(cut.sourceLength[o.clip] ?? (o.b + 1), o.b + 1)
    speed = o.reframe?.speed ?? AutoReframe.normal
    path = o.reframed ? o.reframe : nil
    // (a reframed overlay shows the shape its box is, "" for one none of the panel's is)
    shape = !o.reframed ? AutoReframe.original : o.crop.flatMap { c in AutoReframe.shapes.first { abs($0.aspect / max(0.0001, c.w / max(1, c.h)) - 1) < 0.01 }?.name } ?? ""
    ownAspect = o.crop.map { $0.w / max(1, $0.h) }
    openedAt = model.time >= o.from && model.time < o.to ? model.time : max(0, o.from)
    Task { [weak self] in await self?.loadFrame() }
  }
  /// An overlay's box's own shape when it opened reframed (the shape "" stands for).
  private var ownAspect: Double?
  /// Where the playhead was when it opened on an overlay: closed, the playing it started stops and the playhead goes
  /// back there, on the overlay (played through, it would rest past the overlay's end).
  private var openedAt: Double?

  /// The overlay's place in the lane now, nil once it's gone (or for a main-track clip).
  var overlayIndex: Int? { overlayTag.flatMap { model?.clipOverlayIndex(tag: $0) } }

  /// The shape's width for its height (the edit's for "", or an overlay's own box's).
  var aspect: Double {
    if let s = AutoReframe.shape(named: shape) { return s.aspect }
    if isOverlay { return ownAspect ?? 9.0 / 16 }
    return model?.cut.shape.aspect ?? 9.0 / 16
  }

  private func loadFrame() async {
    let asset = AVURLAsset(url: file)
    guard let v = try? await asset.loadTracks(withMediaType: .video).first, let (n, xf) = try? await v.load(.naturalSize, .preferredTransform) else { return }
    frame = TimelinePreview.upright(size: n, transform: xf, rotate: rotate).1
  }

  /// A shape tapped: Original takes the box away; another finds the person (once) and makes the camera's path.
  func pick(_ name: String) {
    guard progress == nil, name != shape || path == nil && name != AutoReframe.original else { return }
    before = (shape, path, speed, touched)
    touched = true
    shape = name
    guard name != AutoReframe.original else {
      path = nil
      showWhole(false)
      return
    }
    showWhole(true)
    Task { await follow() }
  }

  /// Camera moving speed let go: the path made again from what was found.
  func setSpeed(_ v: Double) {
    let v = min(1, max(0, v))
    guard abs(v - speed) > 0.001, progress == nil else { return }
    before = (shape, path, speed, touched)
    touched = true
    speed = v
    guard shape != AutoReframe.original else { return }
    if shape == "" { showWhole(true) }
    Task { await follow() }
  }

  /// Opened on a clip already following its person: its whole picture under the box at once, as after a tap.
  func opened() { if path != nil && shape != AutoReframe.original { showWhole(true) } }

  /// The clip drawn whole under the box (on), or as it is (off): this panel's clip only. An overlay shows its whole
  /// picture in a box of the picture's own shape, as wide.
  private func showWhole(_ on: Bool) {
    guard live, let model else { return }
    if let tag = overlayTag {
      model.clipOverlayWholeTag = on ? tag : (model.clipOverlayWholeTag == tag ? nil : model.clipOverlayWholeTag)
      model.syncClipOverlayPlayers()
      return
    }
    if on { model.look.setWhole(index); model.previewWhole = index } else { model.look.clearWhole(index); if model.previewWhole == index { model.previewWhole = nil } }
    model.redraw()
  }

  /// ✕ on "Applying auto reframe…": it stops looking, and the panel goes back to what it showed before (the clip's own
  /// Auto reframe, if it had one: ✓ then keeps it).
  func stop() {
    looking?.cancel()
  }

  /// UI tests (-uiPreview -uiTestSlowReframe): each look takes 8 s more, so ✕ can be tested on the fixture's made-up clips
  /// (with no one in them a look is done in about a second, before ✕ can be pressed).
  private static var slowForTests: Bool {
    let a = ProcessInfo.processInfo.arguments
    return a.contains("-uiPreview") && a.contains("-uiTestSlowReframe")
  }

  /// The person found (if not yet), then the path for the shape and speed, shown at once and played.
  private func follow() async {
    if faces == nil {
      progress = 0
      let asset = AVURLAsset(url: file), (a, b, turn) = (from, to, rotate), me = self
      let slow = Self.slowForTests
      let task = Task.detached(priority: .userInitiated) { () throws -> AutoReframe.Faces in
        if slow { try await Task.sleep(for: .seconds(8)) }    // (✕ stops it as it stops a real look)
        return try await AutoReframe.track(asset, from: a, to: b, extraRotation: turn) { v in
          Task { @MainActor in if me.progress != nil { me.progress = v } }
        }
      }
      looking = task
      let started = Date()
      do {
        faces = try await task.value
        timing = (b - a, Date().timeIntervalSince(started))
        print(String(format: "[reframe] looked at %.1f s of footage in %.2f s", b - a, Date().timeIntervalSince(started)))
      } catch {
        progress = nil; looking = nil
        if let b = before { shape = b.shape; path = b.path; speed = b.speed; touched = b.touched } else { shape = AutoReframe.original; path = nil }
        // (the panel closed meanwhile, or another opened: the data goes back, the preview is left to what's on screen now)
        guard live else { return }
        showWhole(shape != AutoReframe.original && path != nil)
        // stopped by ✕, nothing to say; a failure (Vision can't run with the app in the background) isn't "no one found"
        if !(error is CancellationError) { model?.show("Couldn't look at this clip. Try again", for: 2.5) }
        return
      }
      progress = nil; looking = nil
    }
    guard let faces, live, shape != AutoReframe.original else { return }
    if frame == nil { frame = faces.frame }
    path = AutoReframe.make(faces, aspect: aspect, speed: speed, from: from, to: to)
    if path?.path.isEmpty == true { model?.show("No one found: the crop stays in the middle", for: 2) }
    applied = true
    flash?.cancel()
    flash = Task { [weak self] in
      try? await Task.sleep(for: .seconds(2))
      guard !Task.isCancelled else { return }
      self?.applied = false
    }
    if let j = overlayIndex, let model { model.playOnce(from: max(0, model.cut.clipOverlays[j].from), to: model.cut.clipOverlays[j].to) }
    else if !isOverlay { model?.playOnce(index) }
  }

  /// The box on the preview at timeline time t: where the whole picture sits on the frame and where the box sits on it,
  /// both as shares of the frame (y down); nil before there's a box to show.
  /// On an overlay: its whole picture in its box on the frame (the picture's own shape, as wide, about its middle) and
  /// the box of the shape inside it, and how far the overlay is turned (degrees, about the picture's middle).
  func box(at t: Double, cut: TimelineCut) -> (picture: CGRect, box: CGRect, rotate: Double)? {
    if isOverlay { return overlayBox(at: t, cut: cut) }
    guard let frame, let path, shape != AutoReframe.original, cut.pieces.indices.contains(index) else { return nil }
    let p = cut.pieces[index], start = cut.starts[index]
    let s = t >= start && t < start + p.length ? p.source(at: t - start) : p.a
    let out = CGSize(width: cut.shape.width, height: cut.shape.height)
    let pic = Framing.shown(CGRect(origin: .zero, size: frame), out)
    let c = AutoReframe.crop(path, at: s, frame: frame, aspect: aspect)
    let k = pic.width / frame.width
    let box = CGRect(x: pic.minX + c.minX * k, y: pic.minY + c.minY * k, width: c.width * k, height: c.height * k)
    func share(_ r: CGRect) -> CGRect { CGRect(x: r.minX / out.width, y: r.minY / out.height, width: r.width / out.width, height: r.height / out.height) }
    return (share(pic), share(box), 0)
  }

  private func overlayBox(at t: Double, cut: TimelineCut) -> (picture: CGRect, box: CGRect, rotate: Double)? {
    guard let frame, let path, shape != AutoReframe.original, let j = overlayIndex, let model, frame.width > 0, frame.height > 0 else { return nil }
    let o = model.clipOverlayShown(j), out = CGSize(width: cut.shape.width, height: cut.shape.height)
    let s = t >= o.from && t < o.to ? o.source(at: t) : o.a
    // (the picture whole, as wide as the overlay's box, about its middle; in the frame's own pixels, then shares)
    let w = o.size * out.width, h = w * frame.height / frame.width
    let pic = CGRect(x: o.x * out.width - w / 2, y: o.y * out.height - h / 2, width: w, height: h)
    let c = AutoReframe.moving(path, box: Framing.centred(frame, aspect: aspect), at: s, frame: frame)
    let k = w / frame.width
    // (mirrored, the overlay's picture is shown the other way round: the box over the person is too)
    let x = o.flipX == true ? pic.maxX - c.maxX * k : pic.minX + c.minX * k
    let box = CGRect(x: x, y: pic.minY + c.minY * k, width: c.width * k, height: c.height * k)
    func share(_ r: CGRect) -> CGRect { CGRect(x: r.minX / out.width, y: r.minY / out.height, width: r.width / out.width, height: r.height / out.height) }
    return (share(pic), share(box), o.rotate ?? 0)
  }

  /// What ✓ keeps: the path and the edit's shape, or nil for the clip with no Auto reframe; `.none` when nothing changes.
  var result: (path: EditDocument.AutoReframe?, shape: AutoReframe.Shape?)? {
    guard touched, progress == nil else { return nil }
    if shape == AutoReframe.original { return (nil, nil) }
    guard let path else { return nil }
    return (path, AutoReframe.shape(named: shape))
  }

  func close() {
    closed = true
    looking?.cancel(); flash?.cancel()
    if let model, let tag = overlayTag {
      if model.clipOverlayWholeTag == tag { model.clipOverlayWholeTag = nil }
      if model.playing { model.pause() }
      if let t = openedAt { model.scrub(to: t) }
      model.syncClipOverlayPlayers()
    } else if let model {
      model.look.clearWhole(index)
      if model.previewWhole == index { model.previewWhole = nil }
      model.redraw()
    }
  }
}

extension TimelineEditorModel {
  /// Auto reframe's panel opened on the selected clip, or the selected overlay.
  func openReframe() {
    reframing?.close()
    if let j = selectedClipOverlay { reframing = ReframeSession(model: self, overlay: j) }
    else { reframing = selected.flatMap { ReframeSession(model: self, index: $0) } }
    reframing?.opened()
  }

  /// The panel closed without ✓ (another clip tapped, the panel left): what was picked is dropped.
  func endReframe() {
    reframing?.close()
    reframing = nil
  }

  /// ✓: the clip follows its person in the shape picked and the whole edit turns to it, one undo step ("Auto reframe");
  /// Original takes the clip's Auto reframe off (its own crop back) and leaves the edit's shape.
  func closeReframe(apply: Bool) async {
    guard let s = reframing else { return }
    let result = apply ? s.result : nil
    s.close()
    reframing = nil
    // an overlay's box takes the shape, about the same middle at the same width; the edit's shape stays
    if s.isOverlay {
      guard let result, s.overlayIndex != nil else { return }
      guard let whole = await uprightPixels(s.clip, photo: false) ?? s.frame else { return }
      // (found again by its name after the wait: the lane's order may have changed)
      guard let j = s.overlayIndex, cut.clipOverlays[j].clip == s.clip else { return }
      let aspect = result.shape?.aspect ?? (result.path == nil ? nil : s.aspect)
      change("Auto reframe") { $0.setClipOverlayReframe(j, result.path, aspect: aspect, whole: whole) }
      return
    }
    guard let result, cut.pieces.indices.contains(s.index), cut.pieces[s.index].clip == s.clip else { return }
    let i = s.index
    var frames: [String: CGSize] = [:]
    if let shape = result.shape, TimelineCut.Shape(width: shape.width, height: shape.height) != cut.shape {
      frames = await uprightSizes()
    }
    change("Auto reframe") { c in
      c.setReframe(i, result.path)
      if let shape = result.shape { c.setShape(.init(width: shape.width, height: shape.height), frames: frames) }
      return true
    }
  }

  /// Each clip's upright picture size (the edit's turn included), for refitting the clips cropped to the old shape.
  private func uprightSizes() async -> [String: CGSize] {
    var out: [String: CGSize] = [:]
    for clip in Set(cut.pieces.filter { $0.crop != nil }.map(\.clip)) {
      guard let file = store.media[clip] else { continue }
      if cut.photos.contains(clip) { if let size = PhotoLoader.size(file) { out[clip] = size }; continue }
      let asset = AVURLAsset(url: file)
      guard let v = try? await asset.loadTracks(withMediaType: .video).first, let (n, xf) = try? await v.load(.naturalSize, .preferredTransform) else { continue }
      out[clip] = TimelinePreview.upright(size: n, transform: xf, rotate: clipRotate(clip)).1
    }
    return out
  }
}

/// The panel: the title and ✓, the line saying what it does, the shapes, Camera moving speed.
struct ReframePanel: View {
  let session: ReframeSession
  let done: () -> Void
  @State private var speed: Double?

  var body: some View {
    VStack(spacing: 0) {
      ZStack {
        Text("Auto reframe").font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
        Button(action: done) {
          Image(systemName: "checkmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(VA.text).frame(width: 44, height: 44)
        }
        .disabled(session.progress != nil)
        .accessibilityLabel("Done")
        .accessibilityIdentifier("timeline.reframeDone")
        .frame(maxWidth: .infinity, alignment: .trailing)
      }
      .padding(.horizontal, 8)
      HStack(alignment: .firstTextBaseline, spacing: 5) {
        Image(systemName: "info.circle")
        Text("Changes the video's shape and keeps the main person in the frame.").fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 0)
      }
      .font(.caption).foregroundStyle(VA.dim)
      .padding(.horizontal, 16)
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(alignment: .bottom, spacing: 12) {
          tile(AutoReframe.original, aspect: 1)
          ForEach(AutoReframe.shapes) { s in tile(s.name, aspect: s.aspect) }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
      }
      VStack(alignment: .leading, spacing: 6) {
        Text("Camera moving speed").font(.caption).foregroundStyle(VA.text)
        Slider(value: Binding(get: { speed ?? session.speed }, set: { speed = session.isOverlay ? ($0 * 2).rounded() / 2 : $0 }), in: 0...1) { editing in
          if !editing, let v = speed { session.setSpeed(v); speed = nil }
        }
        .tint(VA.gold)
        .accessibilityLabel("Camera moving speed")
        .accessibilityValue(Self.speedName(speed ?? session.speed))
        .accessibilityIdentifier("timeline.reframeSpeed")
        HStack {
          Text("Slow"); Spacer(); Text("Normal"); Spacer(); Text("Fast")
        }
        .font(.caption2).foregroundStyle(VA.dim)
      }
      .padding(.horizontal, 16)
      Spacer(minLength: 0)
    }
    .padding(.top, 2)
    .background(VA.card)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("timeline.reframePanel")
    // (how long it took, for UI tests' timings only: not something VoiceOver reads)
    .accessibilityValue(Self.timed ? session.timing.map { String(format: "%.1f s in %.2f s", $0.footage, $0.seconds) } ?? "" : "")
  }

  private static let timed = ProcessInfo.processInfo.arguments.contains("-uiPreview")
  /// The slider's nearest named stop.
  static func speedName(_ v: Double) -> String { v < 0.25 ? "Slow" : v > 0.75 ? "Fast" : "Normal" }

  /// A shape's tile: a rounded box of that shape (Original's square) with a plain outline of it inside, its name under it.
  private func tile(_ name: String, aspect a: Double) -> some View {
    let picked = session.shape == name
    let w = a >= 1 ? min(78, 44 * a) : max(30, 54 * a), h = a >= 1 ? max(32, w / a) : 54
    return Button { session.pick(name) } label: {
      VStack(spacing: 6) {
        ZStack {
          RoundedRectangle(cornerRadius: 9).fill(VA.text.opacity(0.12)).frame(width: w, height: h)
          if name == AutoReframe.original {
            Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(VA.text)
          } else {
            RoundedRectangle(cornerRadius: 2.5).strokeBorder(VA.text, lineWidth: 1.6).frame(width: w * 0.42, height: h * 0.42)
          }
        }
        .padding(3)
        .overlay { if picked { RoundedRectangle(cornerRadius: 11).strokeBorder(VA.text, lineWidth: 2) } }
        Text(name).font(.caption2).foregroundStyle(picked ? VA.text : VA.dim).lineLimit(1).fixedSize()
      }
    }
    .buttonStyle(.plain)
    .disabled(session.progress != nil)
    .accessibilityLabel(name == "5.8\"" ? "5.8 inch phone" : name)
    .accessibilityAddTraits(picked ? .isSelected : [])
    .accessibilityIdentifier("timeline.reframe." + name)
  }
}

/// On the preview while the panel is open: the whole picture dimmed round a bright box of the shape picked, following
/// the person; "Applying auto reframe…" with ✕ while it looks, "Auto reframe applied" under the box once it's done.
struct ReframeBox: View {
  let model: TimelineEditorModel
  let session: ReframeSession

  var body: some View {
    GeometryReader { g in
      let size = g.size
      ZStack(alignment: .topLeading) {
        if let b = session.box(at: model.time, cut: model.cut) {
          let pic = scaled(b.picture, size), box = scaled(b.box, size)
          // (an overlay turned on the frame: the dimmed picture and its box turned with it, about the picture's middle)
          ZStack(alignment: .topLeading) {
            Path { p in p.addRect(pic); p.addRect(box) }
              .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
            Rectangle().strokeBorder(VA.gold, lineWidth: 2).frame(width: box.width, height: box.height).offset(x: box.minX, y: box.minY)
              .accessibilityElement()
              .accessibilityLabel("Reframed box")
              .accessibilityValue(String(format: "%.3f", box.width / max(1, box.height)))
              .accessibilityIdentifier("timeline.reframeBox")
          }
          .frame(width: size.width, height: size.height, alignment: .topLeading)
          .rotationEffect(.degrees(b.rotate), anchor: UnitPoint(x: pic.midX / max(1, size.width), y: pic.midY / max(1, size.height)))
          if session.applied {
            Label("Auto reframe applied", systemImage: "checkmark.circle.fill")
              .font(.caption.weight(.semibold)).foregroundStyle(.white).lineLimit(1).fixedSize()
              .padding(.horizontal, 9).padding(.vertical, 5).background(.black.opacity(0.55), in: Capsule())
              .frame(width: size.width)
              .offset(y: min(size.height - 30, box.maxY + 6))
              .accessibilityIdentifier("timeline.reframeApplied")
          }
        }
        if let v = session.progress {
          HStack(spacing: 6) {
            ProgressView().controlSize(.mini).tint(.white)
            Text("Applying auto reframe… \(Int((v * 100).rounded()))%").font(.caption2.weight(.semibold)).foregroundStyle(.white)
            Button { session.stop() } label: {
              Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white).frame(width: 22, height: 22)
            }
            .accessibilityLabel("Stop")
            .accessibilityIdentifier("timeline.reframeStop")
          }
          .padding(.leading, 9).padding(.trailing, 3).padding(.vertical, 3)
          .background(.black.opacity(0.6), in: Capsule())
          .offset(x: 8, y: size.height - 36)
          .accessibilityElement(children: .contain)
          .accessibilityIdentifier("timeline.reframeApplying")
        }
      }
      .frame(width: size.width, height: size.height, alignment: .topLeading)
    }
  }

  private func scaled(_ r: CGRect, _ s: CGSize) -> CGRect {
    CGRect(x: r.minX * s.width, y: r.minY * s.height, width: r.width * s.width, height: r.height * s.height)
  }
}
