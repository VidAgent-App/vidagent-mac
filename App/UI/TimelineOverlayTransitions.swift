// Transitions on the upper tracks. A transition dropped on the join of two clips on one overlay row is a real transition
// there (VideoAgentCore's OverlayTransitions.swift): one block on the join, as a cut's on the main track, its edges
// dragged to make it longer or shorter, Delete Transition in its menu; the preview draws it with the saved video's own
// drawing (OverlayTransitionPicture).
import SwiftUI
import VideoAgentCore

extension TimelineEditorModel {
  /// A transition of `kind` at the join into overlay k (a drop on it), at the kind's own length up to the cap there; the
  /// one already there is replaced. One undo step.
  func addOverlayTransition(_ kind: String, into k: Int) {
    guard cut.clipOverlays.indices.contains(k), cut.clipOverlayJoin(into: k) != nil else {
      show("Drop a transition between two clips", for: 1.6); return
    }
    let dur = min(TimelineCut.defaultLength(kind), cut.clipOverlayTransitionCap(k))
    change("Transition") { c in
      c.setClipOverlayTransition(k, .init(kind: kind, dur: dur))
      return c.clipOverlays[k].transition != nil
    }
    show("Added \(TransitionPanel.name(kind))", for: 1.3)
  }

  /// The transition into overlay k taken off. One undo step.
  func deleteOverlayTransition(_ k: Int) {
    change("Delete transition") { c in
      guard c.clipOverlays.indices.contains(k), c.clipOverlays[k].transition != nil else { return false }
      c.setClipOverlayTransition(k, nil)
      return true
    }
  }
}

/// The blocks of the transitions at the joins on the overlay rows, on the Mac's timeline, as a cut's on the main track
/// (DesktopTransitionBlock): grey, with a bow tie, centred on the join, as long as the transition runs.
struct OverlayTransitionBlocks: View {
  let model: TimelineEditorModel
  let clipOverlays: [TimelineCut.ClipOverlayItem]
  let rows: [Int]
  let layout: DesktopTrackLayout
  let pps: Double

  var body: some View {
    ZStack(alignment: .topLeading) {
      ForEach(clipOverlays.indices.filter { clipOverlays[$0].transition != nil && model.cut.clipOverlayJoin(into: $0) != nil }, id: \.self) { k in
        if let tr = clipOverlays[k].transition, rows.indices.contains(k) {
          let row = min(rows[k], TimelineStrip.clipOverlayRowsShown - 1)
          let rowH = model.desktopTrackHeight(forOverlayRow: row).overlayClipHeight
          let y = layout.overlayRowY(rows[k])
          let dur = model.cut.clipOverlayTransitionLength(k) ?? tr.dur
          let w = max(18, CGFloat(dur * pps)), h = max(16, rowH - 8)
          OverlayTransitionBlock(model: model, into: k, transition: tr, width: w, height: h)
            .opacity(model.isRowHidden(.overlay, row: row) ? 0.35 : 1)
            .offset(x: clipOverlays[k].from * pps - w / 2, y: y + (rowH - h) / 2)
        }
      }
    }
  }
}

/// One transition's block on an overlay row: its edges drag to resize it (both edges at once, about the join, as a
/// cut's), its menu deletes it.
struct OverlayTransitionBlock: View {
  let model: TimelineEditorModel
  let into: Int
  let transition: TimelineCut.CutTransition
  let width: CGFloat
  let height: CGFloat

  @State private var hovered = false
  @State private var dragBase: (cut: TimelineCut, dur: Double)?
  @State private var liveDur: Double?

  private var locked: Bool { model.isRowLocked(.overlay, row: model.clampedRow(.overlay, index: into)) }

  var body: some View {
    ZStack {
      RoundedRectangle(cornerRadius: 4).fill(Color(white: 0.24).opacity(hovered ? 0.9 : 0.8))
      Canvas { ctx, size in
        let cx = size.width / 2, cy = size.height / 2, hw: CGFloat = 5, hh: CGFloat = 3.8
        var tie = Path()
        tie.move(to: CGPoint(x: cx - hw, y: cy - hh)); tie.addLine(to: CGPoint(x: cx, y: cy)); tie.addLine(to: CGPoint(x: cx - hw, y: cy + hh)); tie.closeSubpath()
        tie.move(to: CGPoint(x: cx + hw, y: cy - hh)); tie.addLine(to: CGPoint(x: cx, y: cy)); tie.addLine(to: CGPoint(x: cx + hw, y: cy + hh)); tie.closeSubpath()
        ctx.stroke(tie, with: .color(.white.opacity(0.92)), lineWidth: 1.2)
      }
      .allowsHitTesting(false)
    }
    .frame(width: width, height: height)
    .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(Color.white.opacity(hovered ? 0.65 : 0.28), lineWidth: 1).allowsHitTesting(false) }
    .contentShape(Rectangle())
    .onHover { hovered = $0 }
    .onTapGesture {
      // (to the join, a little before it, to see it — and open the Overlay Transition Inspector)
      guard model.cut.clipOverlays.indices.contains(into) else { return }
      model.openOverlayTransition(into)
    }
    .overlay(alignment: .leading) { edge(leading: true) }
    .overlay(alignment: .trailing) { edge(leading: false) }
    .overlay(alignment: .top) {
      if let d = liveDur {
        Text(String(format: "%.1fs", d))
          .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
          .foregroundStyle(.white)
          .padding(.horizontal, 6).padding(.vertical, 2)
          .background(MacTheme.windowBg.opacity(0.95), in: Capsule())
          .offset(y: -22)
          .allowsHitTesting(false)
      }
    }
    .contextMenu {
      Button("Delete Transition", role: .destructive) { model.deleteOverlayTransition(into) }
    }
    .help("\(TransitionPanel.name(transition.kind)) (\(String(format: "%.1fs", transition.dur))) — drag edges to resize")
    .accessibilityElement()
    .accessibilityLabel("Transition into overlay \(into + 1), \(TransitionPanel.name(transition.kind)), \(String(format: "%.1f", transition.dur)) seconds")
    .accessibilityIdentifier("timeline.overlayTransition.\(into)")
    .accessibilityAdjustableAction { d in
      guard !locked else { return }
      let base = model.cut
      model.resizeOverlayTransitionLive(into, dur: transition.dur + (d == .increment ? 0.1 : -0.1))
      model.commitTransitionResize(base: base)
    }
  }

  private func edge(leading: Bool) -> some View {
    Color.clear
      .frame(width: min(8, width * 0.28), height: height)
      .contentShape(Rectangle())
      .macCursor(.trimEdge)
      .highPriorityGesture(
        DragGesture(minimumDistance: 1, coordinateSpace: .named("strip"))
          .onChanged { g in
            guard !locked, model.cut.clipOverlays.indices.contains(into) else { return }
            if dragBase == nil { model.pause(); dragBase = (model.cut, transition.dur) }
            guard let base = dragBase else { return }
            // (both edges move about the join: a point's drag is two of the block's width)
            let delta = (leading ? -Double(g.translation.width) : Double(g.translation.width)) * 2 / max(1, model.pps)
            let d = (min(base.cut.clipOverlayTransitionCap(into), max(0.1, base.dur + delta)) * 10).rounded() / 10
            liveDur = d
            model.resizeOverlayTransitionLive(into, dur: d)
          }
          .onEnded { _ in
            if let base = dragBase { model.commitTransitionResize(base: base.cut) }
            dragBase = nil; liveDur = nil
          }
      )
  }
}

/// The preview's picture of the transitions at joins of two overlays while the playhead is in a window: the frame as the
/// saved video draws it there (the app's renderer, OverlayTransitions.swift), the main track, its effects and the
/// overlays under the texts, laid over the preview in place of the overlays' own views (TimelineClipOverlays leaves them
/// out once it has one: OverlayTransitionFrames.picture). At the preview's own size, and drawn ahead of the playhead
/// (OverlayTransitionFrames), so it plays at the preview's rate through the window; there while the playhead is within
/// reach of a window (TimelinePreview.edgeReach) to ask for them, showing nothing outside one.
struct OverlayTransitionPicture: View {
  let model: TimelineEditorModel

  var body: some View {
    let t = model.time, frames = OverlayTransitionFrames.of(model)
    let joins = model.cut.clipOverlayTransitionWindows(at: t).map { (out: $0.out, into: $0.into) }
    Group {
      if let cg = frames.picture(joins, at: t) { Image(decorative: cg, scale: 1).resizable() } else { Color.clear }
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
    .onAppear { frames.ask(model, at: t) }
    .onChange(of: t) { _, now in frames.ask(model, at: now) }
    // (out of reach: the frames kept let go, next() keeping only those near the playhead)
    .onDisappear { frames.ask(model, at: model.time) }
  }
}

/// The frames OverlayTransitionPicture shows, one an editor. One renderer of the edit as it stands (made again when the
/// cut changes) draws, off the main thread and one at a time, at the preview's own size
/// (TimelineEditorModel.previewSize, the main track's frames' size): first the playhead's own moment while paused or
/// scrubbing, then every frame of the windows within reach of the playhead, ahead of it first
/// (TimelineCut.clipOverlayTransitionMoments: at the edit's rate for a join up to about a second, 15 or 7.5 a second for
/// a longer one, as the main track keeps a transition's other shot), so by the time playback gets there each frame is
/// waiting and is shown as the player's clock passes it. Frames out of reach are let go.
@MainActor @Observable final class OverlayTransitionFrames {
  private static let each = NSMapTable<TimelineEditorModel, OverlayTransitionFrames>.weakToStrongObjects()
  static func of(_ model: TimelineEditorModel) -> OverlayTransitionFrames {
    if let f = each.object(forKey: model) { return f }
    let f = OverlayTransitionFrames()
    each.setObject(f, forKey: model)
    return f
  }

  /// Releases cached 1080p overlay transition frames and the held `Renderer` when closing an editor.
  static func clearIfPresent(for model: TimelineEditorModel) {
    if let f = each.object(forKey: model) {
      f.clear()
      each.removeObject(forKey: model)
    }
  }

  func clear() {
    kept.removeAll()
    last = nil
    failed.removeAll()
    wanted = nil
    made = nil
    model = nil
  }

  /// A join, by its two overlays' tags.
  struct Join: Equatable { let out: Int, into: Int }
  /// A frame drawn: its moment, how long it's shown (0: the playhead's own, not kept), and the joins at it.
  struct Frame { let at: Double, step: Double, image: CGImage, of: [Join] }

  /// Goes up as a frame arrives (what the pictures are drawn from is read through `picture`).
  private(set) var arrived = 0
  /// The window's frames kept, by moment (in ten-thousandths of a second), for the cut they were drawn from.
  @ObservationIgnored private var kept: [Int: Frame] = [:]
  /// The newest drawn at the playhead itself (paused, or scrubbing), shown until its moment's own frame is there.
  @ObservationIgnored private var last: Frame?
  @ObservationIgnored private var failed: Set<Int> = []
  @ObservationIgnored private var busy = false
  @ObservationIgnored private var wanted: Double?
  @ObservationIgnored private var made: (cut: TimelineCut, renderer: Renderer, scale: Double)?
  @ObservationIgnored private weak var model: TimelineEditorModel?

  static func key(_ t: Double) -> Int { Int((t * 10_000).rounded()) }
  /// The moments of the frames kept, in order (for tests).
  var keptMoments: [Double] { kept.values.map(\.at).sorted() }

  /// The picture of the joins (from overlay `out` into `into`, each) at t: the playhead's own when it's been drawn, else
  /// the kept frame showing then (within half its step), else the last one drawn of the same joins; nil for none (the
  /// overlays' own views stay until there is one: TimelineClipOverlays).
  func picture(_ joins: [(out: Int, into: Int)], at t: Double) -> CGImage? {
    _ = arrived
    guard !joins.isEmpty, let model else { return nil }
    let list = model.cut.clipOverlays
    guard joins.allSatisfy({ list.indices.contains($0.out) && list.indices.contains($0.into) }) else { return nil }
    let now = joins.map { Join(out: list[$0.out].tag.value, into: list[$0.into].tag.value) }
    return Self.pick(kept: Array(kept.values), last: last, joins: now, at: t)
  }

  /// Which frame shows at t (`picture`): `last` when it's t's own, else the nearest kept within half its step, else
  /// `last`; each only when it's of these joins.
  nonisolated static func pick(kept: [Frame], last: Frame?, joins: [Join], at t: Double) -> CGImage? {
    if let l = last, l.of == joins, abs(l.at - t) < 1e-6 { return l.image }
    if let k = kept.filter({ abs($0.at - t) <= $0.step / 2 + 1e-3 }).min(by: { abs($0.at - t) < abs($1.at - t) }), k.of == joins { return k.image }
    if let l = last, l.of == joins { return l.image }
    return nil
  }

  /// The size the preview's frames are drawn at, as a share of the edit's.
  private func share(_ model: TimelineEditorModel) -> Double {
    min(1, max(0.1, Double(model.previewSize.width) / Double(max(1, model.doc.format.width))))
  }

  func ask(_ model: TimelineEditorModel, at t: Double) {
    self.model = model
    wanted = t
    guard !busy else { return }
    busy = true
    Task { await self.draw(model) }
  }

  /// After the cut changes: the joins near the playhead drawn again from it (the frames kept are the old cut's).
  func cutChanged(_ model: TimelineEditorModel) {
    guard !model.cut.clipOverlayTransitionWindows(near: model.time, reach: TimelinePreview.edgeReach).isEmpty else { return }
    ask(model, at: model.time)
  }

  /// What to draw next for the playhead at t: its own moment while paused in a window, then the next frame of a window
  /// within reach not drawn yet. Nil for nothing.
  private func next(_ t: Double, _ model: TimelineEditorModel, _ cut: TimelineCut) -> (at: Double, step: Double)? {
    if !model.playing, !cut.clipOverlayTransitionWindows(at: t).isEmpty, kept[Self.key(t)] == nil, !failed.contains(Self.key(t)),
       last.map({ abs($0.at - t) < 1e-6 }) != true {
      return (t, 0)
    }
    let moments = cut.clipOverlayTransitionMoments(near: t, reach: TimelinePreview.edgeReach, fps: Double(model.doc.format.fps))
    // (the frames of windows the playhead has left let go)
    let near = Set(moments.map { Self.key($0.at) })
    if kept.keys.contains(where: { !near.contains($0) }) { kept = kept.filter { near.contains($0.key) } }
    return moments.first { kept[Self.key($0.at)] == nil && !failed.contains(Self.key($0.at)) }
  }

  private func draw(_ model: TimelineEditorModel) async {
    defer { busy = false }
    while let t = wanted, !model.closed {
      // (the edit as it is now, without what the preview lays over the overlays itself: its texts, stickers, captions
      // and graphics), and a renderer of it kept while it stands
      let scale = share(model)
      if made?.cut != model.cut || made?.scale != scale {
        var edit = model.currentEditSnapshot()
        for key in ["texts", "overlays", "captions", "blocks", "motion", "graphics"] { edit[key] = nil }
        guard let data = try? JSONSerialization.data(withJSONObject: edit), let doc = try? model.store.editDocument(data: data) else { return }
        made = (model.cut, Renderer(doc, media: model.store.media), scale)
        kept = [:]; failed = []
      }
      guard let made, let job = next(t, model, made.cut) else {
        if wanted == t { wanted = nil }
        continue
      }
      let renderer = made.renderer, cut = made.cut
      let of = cut.clipOverlayTransitionWindows(at: job.at).map { Join(out: cut.clipOverlays[$0.out].tag.value, into: cut.clipOverlays[$0.into].tag.value) }
      let cg = try? await Renderer.offMain { try await renderer.frame(at: job.at, scale: scale) }
      // (drawn from a cut that's since changed: dropped, and drawn again from the new one)
      guard self.made?.renderer === renderer, model.cut == cut else { continue }
      guard let cg, !of.isEmpty else { failed.insert(Self.key(job.at)); continue }
      let frame = Frame(at: job.at, step: job.step, image: cg, of: of)
      if job.step > 0 { kept[Self.key(job.at)] = frame } else { last = frame }
      if job.step > 0, abs(job.at - (wanted ?? t)) <= job.step { last = frame }
      arrived &+= 1
    }
  }
}
