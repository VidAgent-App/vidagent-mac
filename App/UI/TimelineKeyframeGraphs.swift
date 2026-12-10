// Graphs in the timeline editor:
// - The graph button, a small curve left of the diamond in the row under the preview, while a clip, photo or overlay is
//   selected (a sound has none); greyed until it has two keyframes;
// - The Graphs panel over the lower part of the screen: "Graphs", Apply to all (with three keyframes or more) and a
//   check; the curve editor while a curve other than Original is picked; then tabs (Basic · Smooth · Bounce · Flow),
//   each a sideways row of tiles with the curve drawn small and its name under it. A tap sets the curve of the stretch
//   the playhead is in, one undo step ("Graphs"), and plays that stretch once;
// - The curve editor: Reset, Play, + Add beat (a point on the curve at the playhead) or − Delete beat (the playhead on
//   a point), and the curve on a grid with its points dragged up, down and sideways and the playhead's upright line (a
//   tap moves it), laid out as the speed curve's editor (TimelineSpeedCurve.swift); each finished change one undo step
//   ("Graphs");
// - The clip or overlay with a curve on its keyframes shows "Graphs" by its length on the timeline.
import SwiftUI
import VideoAgentCore

/// Graphs open: whose keyframes, and whether its Edit is showing.
struct GraphsOpen: Equatable {
  var owner: TimelineCut.KeyframeOwner
  var editing = false
}

extension TimelineEditorModel {
  /// What Graphs works on: the selected clip or photo, or overlay (an effect block's keyframes have no Graphs).
  var graphsOwner: TimelineCut.KeyframeOwner? {
    if selectedEffectIndex != nil { return nil }
    if let owner = layerKeyframeOwner { return owner }
    if let j = selectedClipOverlay { return cut.clipOverlays.indices.contains(j) ? .clipOverlay(j) : nil }
    if let i = selected { return cut.pieces.indices.contains(i) ? .piece(i) : nil }
    return nil
  }
  /// Whether the graph button shows: beside the diamond, for what has Graphs.
  var graphButtonShows: Bool { keyframeButtonShows && graphsOwner != nil }
  /// Whether it's lit: two keyframes or more showing, so there's a stretch.
  var graphButtonLit: Bool { graphsOwner.map { cut.keyframeStretch($0, at: time) != nil } ?? false }

  /// The curve of the stretch the playhead is in, as its tile names it.
  var graphCurve: EditDocument.KeyframeEase? { graphs.flatMap { cut.keyframeCurve($0.owner, at: time) } }
  var graphKind: String { graphCurve?.kind ?? "linear" }

  func openGraphs() {
    guard let owner = graphsOwner, graphButtonLit else { return }
    if isInlineKeyframeOwnerLocked(owner) { show("Track is locked", for: 1.4); return }
    pause()
    // When opened while parked on keyframe #2 (share ≈ 1.0), nudge to the midpoint (0.5) so `+ Add beat` works immediately.
    if let share = cut.keyframeStretchShare(owner, at: time), share > 0.96 || share < 0.04,
       let mid = cut.keyframeStretchTime(owner, at: time, share: 0.5) {
      scrub(to: mid)
    }
    graphs = GraphsOpen(owner: owner)
  }
  /// Plays just the active keyframe stretch once so the user feels the chosen easing immediately.
  func playGraphStretch() {
    guard let g = graphs, let span = cut.keyframeStretchSpan(g.owner, at: time) else { return }
    scrub(to: span.lowerBound)
    if !playing { togglePlay() }
    let targetEnd = span.upperBound
    Task { @MainActor in
      let dur = max(0.15, min(6.0, targetEnd - span.lowerBound))
      try? await Task.sleep(for: .seconds(dur))
      if self.graphs?.owner == g.owner && self.playing {
        self.pause()
        self.scrub(to: (span.lowerBound + targetEnd) / 2)
      }
    }
  }
  /// Applies the currently selected curve to every keyframe stretch on this owner in one undo step.
  func applyGraphToAllStretches() {
    guard let g = graphs, let ease = graphCurve ?? Optional(EditDocument.KeyframeEase(kind: graphKind)) else { return }
    let times = cut.keyframeTimes(g.owner).map(\.time).sorted()
    guard times.count >= 2 else { return }
    pause()
    change("Apply graph to all", remake: false) { c in
      var changed = false
      for k in 0..<(times.count - 1) {
        let mid = (times[k] + times[k + 1]) / 2
        if c.setKeyframeCurve(g.owner, ease, at: mid) { changed = true }
      }
      return changed
    }
    redraw()
    show("Applied \(KeyframeCurves.title(ease.kind)) to all \(times.count - 1) stretches", for: 1.5)
  }
  func closeGraphs() {
    endGraphDrag()
    graphs = nil
  }
  /// A tile tapped: its curve on the stretch under the playhead, one undo step.
  func pickGraph(_ kind: String) {
    guard let g = graphs else { return }
    pause()
    let at = time
    change("Graphs", remake: false) { $0.setKeyframeCurve(g.owner, EditDocument.KeyframeEase(kind: kind), at: at) }
    redraw()
  }
  /// Edit's points changed (`finished`: one undo step now; otherwise a drag's step, made when it ends).
  func setGraphPoints(_ points: [[Double]], finished: Bool) {
    guard let g = graphs else { return }
    let at = time, kind = graphKind
    if finished {
      endGraphDrag()
      change("Graphs", remake: false) { $0.setKeyframeCurve(g.owner, EditDocument.KeyframeEase(kind: kind, points: points), at: at) }
    } else {
      if graphDragBase == nil { pause(); graphDragBase = cut }
      guard var next = graphDragBase else { return }
      next.setKeyframeCurve(g.owner, EditDocument.KeyframeEase(kind: kind, points: points), at: at)
      setCut(next)
    }
    redraw()
  }
  /// A point's drag on Edit let go: its one undo step.
  func endGraphDrag() {
    guard let base = graphDragBase else { return }
    graphDragBase = nil
    recordStep(from: base, name: "Graphs")
  }
  /// Reset: the curve's own shape again (its points gone).
  func resetGraph() { pickGraph(graphKind) }
  /// Where the playhead is along the stretch's curve, 0…1 (Edit's upright line).
  var graphPlayhead: Double { graphs.flatMap { cut.keyframeStretchShare($0.owner, at: time) } ?? 0 }
  /// A tap on Edit's graph: the playhead to that share of the stretch.
  func scrubGraph(to f: Double) {
    guard let g = graphs, let k = cut.keyframeStretch(g.owner, at: time), var t = cut.keyframeStretchTime(g.owner, at: time, share: f),
          let span = cut.keyframeStretchSpan(g.owner, at: time) else { return }
    // (on the keyframe at its far end on the timeline is the next stretch's start: kept just short of it, so Edit stays on
    // this stretch)
    if cut.keyframeStretch(g.owner, at: t) != k { t = max(span.lowerBound, span.upperBound - TimelineCut.onKeyframe - 0.002) }
    pause()
    scrub(to: t)
    redraw()
  }
}

/// The graph button: a small curve in a box, greyed until there's a stretch.
struct GraphButtonIcon: View {
  let lit: Bool
  var size: CGFloat = 40
  var body: some View {
    Canvas { ctx, size in
      let r = CGRect(x: size.width / 2 - 9, y: size.height / 2 - 9, width: 18, height: 18)
      ctx.stroke(Path(roundedRect: r, cornerRadius: 3), with: .color(lit ? VA.text : VA.dim), lineWidth: 1.4)
      var c = Path()
      c.move(to: CGPoint(x: r.minX + 3, y: r.maxY - 3))
      c.addCurve(to: CGPoint(x: r.maxX - 3, y: r.minY + 3), control1: CGPoint(x: r.midX + 2, y: r.maxY - 3), control2: CGPoint(x: r.midX - 2, y: r.minY + 3))
      ctx.stroke(c, with: .color(lit ? VA.text : VA.dim), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
    }
    .frame(width: size, height: size)
  }
}

/// A curve drawn small or large: the change (up) over the stretch's time (along).
struct KeyframeCurveShape: View {
  let ease: EditDocument.KeyframeEase
  var color: Color = VA.text
  var lineWidth: CGFloat = 2
  /// Room above and below for a Rebound's overshoot, as a share of the height.
  var inset: CGFloat = 0.18
  var body: some View {
    Canvas { ctx, size in
      ctx.stroke(Self.path(ease, in: CGRect(origin: .zero, size: size), inset: inset), with: .color(color),
                 style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
    }
    .allowsHitTesting(false)
  }
  /// Where the change `v` (0 at the foot of the box's middle part, 1 at its top) and the time `f` are drawn.
  static func place(_ f: Double, _ v: Double, in r: CGRect, inset: CGFloat) -> CGPoint {
    let top = r.minY + r.height * inset, h = r.height * (1 - 2 * inset)
    return CGPoint(x: r.minX + r.width * CGFloat(f), y: top + h * CGFloat(1 - v))
  }
  static func path(_ e: EditDocument.KeyframeEase, in r: CGRect, inset: CGFloat) -> Path {
    var line = Path()
    let n = max(40, Int(r.width / 2))
    for k in 0...n {
      let f = Double(k) / Double(n), p = place(f, e.progress(f), in: r, inset: inset)
      if k == 0 { line.move(to: p) } else { line.addLine(to: p) }
    }
    return line
  }
}

/// The Graphs panel: its title and check, then the tiles; the picked one's Edit.
struct GraphsPanel: View {
  let model: TimelineEditorModel
  static let teal = Color(red: 0.2, green: 0.82, blue: 0.82)
  static let height: CGFloat = 196, editHeight: CGFloat = 370

  private enum PresetGroup: String, CaseIterable {
    case basic = "Basic"
    case smooth = "Smooth"
    case bounce = "Bounce"
    case flow = "Flow"
  }

  @State private var presetGroup: PresetGroup = .basic

  var body: some View {
    sheetBody
      .background(EditorPalette.sheetSurface)
      // something else selected, or the keyframes gone from under it (Undo): Graphs closes
      .onChange(of: model.graphsOwner) { _, now in if now != model.graphs?.owner { model.closeGraphs() } }
      .onChange(of: model.graphButtonLit) { _, lit in if !lit { model.closeGraphs() } }
  }

  private func presets(for group: PresetGroup) -> [(kind: String, title: String)] {
    let all = KeyframeCurves.presets
    switch group {
    case .basic:
      return all.filter { ["original", "linear", "easeIn", "easeOut", "easeInOut"].contains($0.kind) }
    case .smooth:
      return all.filter { $0.kind.localizedCaseInsensitiveContains("quad") || $0.kind.localizedCaseInsensitiveContains("cubic") || $0.kind.localizedCaseInsensitiveContains("circ") }
    case .bounce:
      return all.filter { $0.kind.localizedCaseInsensitiveContains("rebound") || $0.kind.localizedCaseInsensitiveContains("bounce") || $0.kind.localizedCaseInsensitiveContains("elastic") }
    case .flow:
      return all.filter { $0.kind.localizedCaseInsensitiveContains("flow") }
    }
  }

  private var sheetBody: some View {
    VStack(spacing: 0) {
      // Single header: Graphs · Apply to all · ✓
      HStack(spacing: 10) {
        Text("Graphs").font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
        Spacer()
        if model.activeKeyframeCount >= 3 {
          Button { model.applyGraphToAllStretches() } label: {
            Text("Apply to all")
              .font(.caption.weight(.semibold))
              .foregroundStyle(VA.gold)
              .padding(.horizontal, 10).padding(.vertical, 5)
              .background(EditorPalette.starterSurface, in: Capsule())
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("timeline.graphsApplyAll")
        }
        Button { model.closeGraphs() } label: {
          Image(systemName: "checkmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(VA.text).frame(width: 40, height: 40)
        }
        .accessibilityLabel("Done")
        .accessibilityIdentifier("timeline.graphsDone")
      }
      .padding(.horizontal, 14)

      // Inline Catmull-Rom curve editor right above the preset strip (no modal Edit, no duplicate Play button, no double ✓)
      if model.graphKind != "original" {
        GraphEditor(model: model)
          .frame(height: 138)
      }

      // 4 no-scroll grouped tabs: Basic · Smooth · Bounce · Flow
      HStack(spacing: 6) {
        ForEach(PresetGroup.allCases, id: \.self) { g in
          let on = presetGroup == g
          Button { presetGroup = g } label: {
            Text(g.rawValue)
              .font(.caption.weight(on ? .semibold : .regular))
              .foregroundStyle(on ? .black : VA.dim)
              .frame(maxWidth: .infinity, minHeight: 28)
              .background(on ? VA.gold : EditorPalette.starterSurface, in: Capsule())
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(on ? .isSelected : [])
          .accessibilityIdentifier("timeline.graphTab.\(g.rawValue.lowercased())")
        }
      }
      .padding(.horizontal, 14).padding(.top, 6)

      ScrollView(.horizontal, showsIndicators: false) {
        HStack(alignment: .top, spacing: 10) {
          let list = presets(for: presetGroup)
          let shown = list.isEmpty ? KeyframeCurves.presets : list
          ForEach(shown, id: \.kind) { p in curveTile(p.kind, p.title).id(p.kind) }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
      }
      Spacer(minLength: 0)
    }
  }

  private func curveTile(_ kind: String, _ title: String) -> some View {
    let on = model.graphKind == kind && (kind != "original" || model.graphCurve?.range == nil)
    let ease = EditDocument.KeyframeEase(kind: kind)
    let accent = VA.gold
    return Button {
      model.pickGraph(kind)
      model.playGraphStretch()
    } label: {
      VStack(spacing: 4) {
        ZStack {
          RoundedRectangle(cornerRadius: 10).fill(on ? accent.opacity(0.18) : EditorPalette.starterSurface)
          if kind == "original" {
            VStack(spacing: 2) {
              Image(systemName: "wand.and.stars").font(.system(size: 16, weight: .semibold)).foregroundStyle(on ? accent : VA.text)
              Text("Auto").font(.system(size: 9, weight: .semibold)).foregroundStyle(on ? accent : VA.dim)
            }
          } else {
            KeyframeCurveShape(ease: ease, color: on ? accent : VA.text).padding(10)
          }
        }
        .frame(width: 64, height: 52)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(on ? accent : .clear, lineWidth: 2))
        MotionDotStrip(ease: ease, active: on)
          .frame(width: 56, height: 6)
        Text(kind == "original" ? "Auto" : title).font(.caption2).foregroundStyle(on ? accent : VA.dim).lineLimit(1).fixedSize()
      }
    }
    .buttonStyle(.plain)
    .accessibilityLabel(kind == "original" ? "Auto" : title)
    .accessibilityAddTraits(on ? .isSelected : [])
    .accessibilityIdentifier("timeline.graph." + kind)
  }

  private var tiles: some View {
    VStack(spacing: 0) {
      ZStack {
        Text("Graphs").font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
        HStack {
          Spacer()
          Button { model.closeGraphs() } label: {
            Image(systemName: "checkmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(VA.text).frame(width: 44, height: 44)
          }
          .accessibilityLabel("Done")
          .accessibilityIdentifier("timeline.graphsDone")
        }
      }
      .padding(.horizontal, 8)
      ScrollViewReader { reader in
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(alignment: .top, spacing: 10) {
            ForEach(KeyframeCurves.presets, id: \.kind) { p in tile(p.kind, p.title).id(p.kind) }
          }
          .padding(.horizontal, 16).padding(.vertical, 12)
        }
        .onAppear { reader.scrollTo(model.graphKind, anchor: .center) }
      }
      Spacer(minLength: 0)
    }
  }

  private func tile(_ kind: String, _ title: String) -> some View {
    // (a stretch running part of Original, a keyframe added in its middle having cut it: Original tapped is the whole curve
    // again, so its tile isn't lit for the part)
    let on = model.graphKind == kind && (kind != "original" || model.graphCurve?.range == nil)
    return Button {
      if on, kind != "original", model.graphs != nil { model.graphs?.editing = true } else if !on { model.pickGraph(kind) }
    } label: {
      VStack(spacing: 6) {
        ZStack {
          RoundedRectangle(cornerRadius: 10).fill(on ? Self.teal.opacity(0.22) : Color.white.opacity(0.08))
          if kind == "original" {
            Image(systemName: "nosign").font(.system(size: 22, weight: .medium)).foregroundStyle(on ? Self.teal : VA.text)
          } else {
            KeyframeCurveShape(ease: EditDocument.KeyframeEase(kind: kind), color: on ? Self.teal : VA.text).padding(10)
          }
          if on, kind != "original" {
            VStack(spacing: 1) {
              Image(systemName: "pencil").font(.system(size: 13, weight: .semibold))
              Text("Edit").font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
          }
        }
        .frame(width: 64, height: 56)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(on ? Self.teal : .clear, lineWidth: 2))
        Text(title).font(.caption).foregroundStyle(on ? Self.teal : VA.dim).lineLimit(1).fixedSize()
      }
    }
    .buttonStyle(.plain)
    .accessibilityLabel(on && kind != "original" ? "\(title), edit" : title)
    .accessibilityAddTraits(on ? .isSelected : [])
    .accessibilityIdentifier("timeline.graph." + kind)
  }
}

/// Graphs' Edit, laid out as the speed curve's: Play and Add beat or Delete beat; the curve with its points and the
/// playhead's line; Reset, the curve's name and a check back to the tiles.
private struct GraphEditor: View {
  let model: TimelineEditorModel
  /// The point being dragged and the points when the drag began.
  @State private var dragging: (j: Int, from: [[Double]])?
  @State private var moved = false

  private var ease: EditDocument.KeyframeEase { model.graphCurve ?? EditDocument.KeyframeEase(kind: "linear") }
  private var points: [[Double]] { KeyframeCurves.points(ease) }
  private var resetTo: EditDocument.KeyframeEase { EditDocument.KeyframeEase(kind: ease.kind) }

  /// The point the playhead's line is on (or the one being dragged): the one Delete beat takes out.
  private func current(width: CGFloat) -> Int? {
    if let d = dragging { return d.j }
    let near = Double(12 / max(1, width)), at = model.graphPlayhead
    return points.indices.filter { abs(points[$0][0] - at) <= near }.min { abs(points[$0][0] - at) < abs(points[$1][0] - at) }
  }

  var body: some View {
    GeometryReader { geo in
      let on = current(width: geo.size.width - 2 * 8 - 26)
      VStack(spacing: 0) {
        top(on: on)
        graph(on: on).padding(.horizontal, 8).padding(.vertical, 4).frame(maxHeight: .infinity)
      }
    }
  }

  private func top(on: Int?) -> some View {
    HStack {
      if ease != resetTo {
        Button { model.resetGraph() } label: {
          Label("Reset", systemImage: "arrow.counterclockwise").font(.caption).foregroundStyle(VA.dim)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("timeline.graphReset")
      }
      Spacer()
      beatButton(on: on).frame(maxWidth: nil, alignment: .trailing)
    }
    .padding(.horizontal, 16).padding(.top, 2)
  }

  /// − Delete beat with the playhead's line on a point, + Add beat (a point on the curve there) when it isn't.
  @ViewBuilder private func beatButton(on: Int?) -> some View {
    let add = on == nil, at = model.graphPlayhead
    let next: [[Double]]? = add
      ? (points.count < KeyframeCurves.most && at > 0.02 && at < 0.98 ? KeyframeCurves.tidy(points + [[at, ease.progress(at)]]) : nil)
      : on.map { j in points.enumerated().filter { $0.offset != j }.map(\.element) }
    let changes = next.map { $0 != points } ?? false
    Button {
      guard let next, changes else { return }
      model.setGraphPoints(next, finished: true)
    } label: {
      Label(add ? "Add beat" : "Delete beat", systemImage: add ? "plus" : "minus")
        .font(.footnote.weight(.semibold)).foregroundStyle(changes ? Color.black : VA.dim)
        .padding(.horizontal, 12).frame(height: 32)
        .background(changes ? Color.white : Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
    }
    .buttonStyle(.plain)
    .disabled(!changes)
    .accessibilityIdentifier(add ? "timeline.graphAddBeat" : "timeline.graphDeleteBeat")
  }

  private func graph(on: Int?) -> some View {
    GeometryReader { geo in
      // (the box inset by a point's radius, so points on its edges sit whole, as the speed curve's)
      let r: CGFloat = 11, pad = r + 2, box = CGRect(x: pad, y: 0, width: max(1, geo.size.width - 2 * pad), height: geo.size.height)
      let inset: CGFloat = 0.16
      let place = { (f: Double, v: Double) in KeyframeCurveShape.place(f, v, in: box, inset: inset) }
      ZStack(alignment: .topLeading) {
        Canvas { ctx, _ in
          // the grid: quarters each way, the start's and the end's levels a little brighter
          ctx.stroke(Path(box), with: .color(.white.opacity(0.18)), lineWidth: 1)
          var grid = Path()
          for q in [0.25, 0.5, 0.75] {
            grid.move(to: place(q, -0.2)); grid.addLine(to: place(q, 1.2))
            grid.move(to: CGPoint(x: box.minX, y: place(0, q).y)); grid.addLine(to: CGPoint(x: box.maxX, y: place(0, q).y))
          }
          ctx.stroke(grid, with: .color(.white.opacity(0.1)), lineWidth: 1)
          var ends = Path()
          for v in [0.0, 1.0] { ends.move(to: CGPoint(x: box.minX, y: place(0, v).y)); ends.addLine(to: CGPoint(x: box.maxX, y: place(0, v).y)) }
          ctx.stroke(ends, with: .color(.white.opacity(0.3)), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
          ctx.stroke(KeyframeCurveShape.path(ease, in: box, inset: inset), with: .color(GraphsPanel.teal), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
          // the playhead
          let px = box.minX + box.width * CGFloat(model.graphPlayhead)
          var head = Path(); head.move(to: CGPoint(x: px, y: 0)); head.addLine(to: CGPoint(x: px, y: box.maxY))
          ctx.stroke(head, with: .color(.white), lineWidth: 2)
          for (j, p) in points.enumerated() {
            let c = place(p[0], p[1]), dot = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            ctx.fill(dot, with: .color(j == on ? .white : Color(white: 0.08)))
            ctx.stroke(dot, with: .color(.white), lineWidth: 2.5)
          }
        }
        // each point for VoiceOver (and UI tests): how far through the change it is, adjustable in twentieths
        ForEach(Array(points.enumerated()), id: \.offset) { j, p in
          Color.clear.frame(width: 2 * r, height: 2 * r)
            .position(place(p[0], p[1]))
            .accessibilityElement()
            .accessibilityLabel("Point \(j + 1) of \(points.count)")
            .accessibilityValue("\(Int((p[1] * 100).rounded())) percent")
            .accessibilityIdentifier("timeline.graphPoint.\(j)")
            .accessibilityAdjustableAction { d in
              var next = points
              next[j][1] = p[1] + (d == .increment ? 0.05 : -0.05)
              model.setGraphPoints(KeyframeCurves.tidy(next), finished: true)
            }
        }
      }
      .contentShape(Rectangle())
      .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
        .onChanged { g in
          let f = Double((g.location.x - box.minX) / box.width)
          if dragging == nil {
            // on a point: it's dragged; anywhere else the playhead goes there
            let hit = points.indices.map { ($0, hypot(place(points[$0][0], points[$0][1]).x - g.startLocation.x, place(points[$0][0], points[$0][1]).y - g.startLocation.y)) }
              .filter { $0.1 <= 24 }.min { $0.1 < $1.1 }?.0
            if let hit { dragging = (hit, points); moved = false } else { model.scrubGraph(to: f); return }
          }
          guard let d = dragging else { return }
          if !moved && hypot(g.translation.width, g.translation.height) < 3 { return }
          moved = true
          var next = d.from
          // the point follows the pointer, between its neighbours
          let lo = d.j > 0 ? d.from[d.j - 1][0] + 0.03 : 0.02, hi = d.j < d.from.count - 1 ? d.from[d.j + 1][0] - 0.03 : 0.98
          next[d.j][0] = min(hi, max(lo, d.from[d.j][0] + Double(g.translation.width / box.width)))
          next[d.j][1] = d.from[d.j][1] - Double(g.translation.height / (box.height * (1 - 2 * inset)))
          model.setGraphPoints(KeyframeCurves.tidy(next), finished: false)
        }
        .onEnded { _ in
          guard let d = dragging else { return }
          dragging = nil
          if moved { model.endGraphDrag() }
          // the playhead onto the point, as the speed curve's
          let ps = points
          if ps.indices.contains(d.j) { model.scrubGraph(to: ps[d.j][0]) }
        })
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("timeline.graphCurve")
    }
  }
}

private struct MotionDotStrip: View {
  let ease: EditDocument.KeyframeEase
  let active: Bool

  var body: some View {
    Canvas { ctx, size in
      let count = 7
      let r: CGFloat = 1.6
      let usable = max(1, size.width - r * 2)
      for i in 0..<count {
        let f = Double(i) / Double(count - 1)
        let p = min(1.0, max(0.0, ease.progress(f)))
        let x = r + CGFloat(p) * usable
        let rect = CGRect(x: x - r, y: size.height / 2 - r, width: r * 2, height: r * 2)
        ctx.fill(Path(ellipseIn: rect), with: .color(active ? VA.gold.opacity(0.9) : VA.dim.opacity(0.55)))
      }
    }
    .allowsHitTesting(false)
  }
}
