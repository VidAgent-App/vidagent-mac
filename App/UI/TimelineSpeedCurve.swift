// Speed › Curve in the timeline editor's Speed panel: the clip's length before and after, then a row of tiles, None,
// Custom and the presets (SpeedCurve.presets), each drawn as its speed along the clip. A tap sets it (part of the panel's
// one undo step, as the speed is); None goes back to normal speed. The picked tile is kept in view when the row comes
// back; the picked tile shows a sliders icon marked Edit and clicking it again opens the editor: its points on a graph from 0.1x to 10x along the clip's footage, dragged up and down and
// sideways; Add beat (at the playhead, on the curve) and Delete beat (the point the playhead is on; never the first or
// last); Reset; the duration before and after; the playhead's line, a tap on the graph moving it; play; and a check back
// to the tiles. Each finished change is one undo step ("Curve"). Velocity effects are TimelineVelocity.swift.
import SwiftUI
import VideoAgentCore

struct SpeedCurvePanel: View {
  let model: TimelineEditorModel
  let index: Int
  @Binding var editing: Bool
  var overlay = false

  private var piece: TimelineCut.Piece? { model.speedSubject(index, overlay: overlay) }

  var body: some View {
    Group {
      if editing, let c = piece?.curve, piece?.velocity == nil {
        SpeedCurveEditor(model: model, index: index, curve: c, overlay: overlay) { editing = false }
      } else {
        tiles
      }
    }
    // the curve gone from under the editor (Undo, or a velocity effect): back to the tiles
    .onChange(of: piece?.curve == nil || piece?.velocity != nil) { _, gone in if gone { editing = false } }
    .onDisappear { model.finishCurve() }
  }

  private var tiles: some View {
    VStack(spacing: 0) {
      HStack(spacing: 6) {
        // (the clip's own length before the arrow, whatever its speed when the panel opened; the editor's readout reads
        // the same)
        Text("Duration: \(SpeedSlider.duration((piece.map { $0.b - $0.a }) ?? 0))").foregroundStyle(VA.dim)
        Image(systemName: "arrow.right").font(.caption2.weight(.bold)).foregroundStyle(VA.gold)
        Text(SpeedSlider.duration(piece?.length ?? 0)).foregroundStyle(VA.text)
      }
      .font(.footnote.monospacedDigit())
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 16).padding(.top, 12)
      .accessibilityElement(children: .combine)
      .accessibilityIdentifier("timeline.curveDuration")
      ScrollViewReader { row in
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(alignment: .top, spacing: 10) {
            tile(nil, "None").id("none")
            tile(SpeedCurve.custom, "Custom").id(SpeedCurve.custom)
            ForEach(SpeedCurve.presets, id: \.kind) { p in tile(p.kind, p.title).id(p.kind) }
          }
          .padding(.horizontal, 16).padding(.vertical, 14)
        }
        .onAppear { if let on = picked { row.scrollTo(on, anchor: .center) } }
      }
    }
  }

  /// The picked tile's id, nil while None is.
  private var picked: String? {
    guard let c = piece?.curve, piece?.velocity == nil else { return nil }
    return c.isCustom ? SpeedCurve.custom : c.kind
  }

  /// Whether the clip's curve is this tile's: None for none, Custom for points set by hand.
  private func isOn(_ kind: String?) -> Bool {
    guard let c = piece?.curve, piece?.velocity == nil else { return kind == nil && piece?.velocity == nil }
    return kind == SpeedCurve.custom ? c.isCustom : c.kind == kind && kind != nil
  }

  private func tile(_ kind: String?, _ title: String) -> some View {
    let on = isOn(kind)
    return Button {
      if on, kind != nil {
        editing = true
      } else {
        model.setCurve(kind)
      }
    } label: {
      VStack(spacing: 6) {
        ZStack {
          RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.08))
          if (kind == SpeedCurve.custom || (on && kind != nil)) {
            VStack(spacing: 2) {
              Image(systemName: "slider.horizontal.3").font(.system(size: 20, weight: .semibold)).foregroundStyle(on ? VA.text : VA.gold)
              if on { Text("Edit").font(.caption2.weight(.semibold)).foregroundStyle(VA.text) }
            }
          } else if kind == SpeedCurve.custom {
            Image(systemName: "slider.horizontal.3").font(.system(size: 18, weight: .semibold)).foregroundStyle(on ? VA.gold : VA.text)
          } else if let kind, let c = SpeedCurve.preset(kind) {
            CurveShape(curve: c)
          } else {
            Image(systemName: "nosign").font(.system(size: 22, weight: .medium)).foregroundStyle(VA.text)
          }
        }
        .frame(width: 64, height: 56)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(on ? VA.text : .clear, lineWidth: 2))
        Text(title).font(.caption).foregroundStyle(on ? VA.text : VA.dim).lineLimit(1).fixedSize()
      }
    }
    .buttonStyle(.plain)
    .accessibilityLabel(on && kind != nil ? "\(title), Edit" : title)
    .accessibilityAddTraits(on ? .isSelected : [])
    .accessibilityIdentifier("timeline.curve." + (kind ?? "none"))
  }
}

/// Curve's editor: the duration before and after, play, Add beat or Delete beat; the speed of the point the playhead is
/// on; the graph; Reset, the curve's name and a check.
private struct SpeedCurveEditor: View {
  let model: TimelineEditorModel
  let index: Int
  let curve: SpeedCurve
  var overlay = false
  let close: () -> Void
  /// The point being dragged, and the curve when the drag began (each move is made from it).
  @State private var dragging: (j: Int, from: SpeedCurve)?
  @State private var moved = false

  private var piece: TimelineCut.Piece? { model.speedSubject(index, overlay: overlay) }
  private var points: [[Double]] { curve.editable }
  /// The point the playhead is on (or the one being dragged): the one Delete beat takes out.
  private func current(width: CGFloat) -> Int? {
    if let d = dragging { return d.j }
    return curve.point(near: model.curvePlayhead, within: Double(12 / max(1, width)))
  }
  private var resetTo: SpeedCurve { SpeedCurve.preset(curve.kind ?? SpeedCurve.custom) ?? SpeedCurve.preset(SpeedCurve.custom)! }

  var body: some View {
    GeometryReader { geo in
      let gw = geo.size.width - 2 * Self.side - 26
      let on = current(width: gw)
      VStack(spacing: 0) {
        top(on: on)
        Text(on.map { "Speed \(Self.label(points[$0][1]))" } ?? " ")
          .font(.caption.monospacedDigit()).foregroundStyle(VA.text)
          .frame(height: 18)
          .accessibilityIdentifier("timeline.curveSpeed")
        graph(on: on)
          .padding(.horizontal, Self.side)
          .frame(maxHeight: .infinity)
        SmoothSlowMoControl(way: piece?.smooth, slowed: piece?.slowed == true, savedOnly: overlay) { model.setSmooth($0) }
          .padding(.top, 6)
        foot
      }
    }
    .onAppear { model.ensureCurvePlayheadInSpan() }
  }

  static let side: CGFloat = 8

  static func label(_ v: Double) -> String { String(format: "%.1fx", v) }

  private func top(on: Int?) -> some View {
    HStack {
      HStack(spacing: 6) {
        Text("Duration: \(SpeedSlider.duration((piece.map { $0.b - $0.a }) ?? 0))").foregroundStyle(VA.dim)
        Image(systemName: "arrow.right").font(.caption2.weight(.bold)).foregroundStyle(VA.gold)
        Text(SpeedSlider.duration(piece?.length ?? 0)).foregroundStyle(VA.text)
      }
      .font(.footnote.monospacedDigit())
      .accessibilityElement(children: .combine)
      .accessibilityIdentifier("timeline.curveEditorDuration")
      .frame(maxWidth: .infinity, alignment: .leading)
      Button { model.toggleCurvePlay() } label: {
        Image(systemName: model.playing ? "pause.fill" : "play.fill").font(.system(size: 17)).foregroundStyle(VA.text).frame(width: 44, height: 44)
      }
      .accessibilityLabel(model.playing ? "Pause" : "Play")
      .accessibilityIdentifier("timeline.curvePlay")
      beatButton(on: on).frame(maxWidth: .infinity, alignment: .trailing)
    }
    .padding(.horizontal, 16).padding(.top, 8)
  }

  @ViewBuilder private func beatButton(on: Int?) -> some View {
    let add = on == nil
    let next: SpeedCurve? = add ? curve.adding(at: model.curvePlayhead) : on.flatMap { curve.removing($0) }
    Button {
      guard let next else { return }
      model.editCurve(next, finished: true)
    } label: {
      Label(add ? "Add beat" : "Delete beat", systemImage: add ? "plus" : "minus")
        .font(.footnote.weight(.semibold)).foregroundStyle(next == nil ? VA.dim : Color.black)
        .padding(.horizontal, 12).frame(height: 32)
        .background(next == nil ? Color.white.opacity(0.12) : Color.white, in: RoundedRectangle(cornerRadius: 6))
    }
    .buttonStyle(.plain)
    .disabled(next == nil)
    .accessibilityIdentifier(add ? "timeline.curveAddBeat" : "timeline.curveDeleteBeat")
  }

  private var foot: some View {
    ZStack {
      Text(SpeedCurve.title(curve.kind)).font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
      HStack {
        Button { model.editCurve(resetTo, finished: true) } label: {
          Label("Reset", systemImage: "arrow.counterclockwise").font(.footnote).foregroundStyle(curve == resetTo ? VA.dim : VA.text)
            .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .disabled(curve == resetTo)
        .accessibilityIdentifier("timeline.curveReset")
        Spacer()
        Button { model.finishCurve(); close() } label: {
          Image(systemName: "checkmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(VA.text).frame(width: 44, height: 44)
        }
        .accessibilityLabel("Done")
        .accessibilityIdentifier("timeline.curveEditorDone")
      }
    }
    .padding(.horizontal, 12)
  }

  // MARK: The graph

  private func graph(on: Int?) -> some View {
    GeometryReader { geo in
      let r: CGFloat = 11, pad = r + 2, w = max(1, geo.size.width - 2 * pad), h = geo.size.height
      let half = h / 2 - r
      let place = { (x: Double, v: Double) in CGPoint(x: pad + w * CGFloat(x), y: h / 2 - half * CGFloat(SpeedCurve.height(v))) }
      let drawn = { (x: Double) in CGPoint(x: pad + w * CGFloat(x), y: h / 2 - half * CGFloat(curve.drawnHeight(at: x))) }
      ZStack(alignment: .topLeading) {
        Canvas { ctx, _ in
          ctx.stroke(Path(CGRect(x: pad, y: 0, width: w, height: h)), with: .color(.white.opacity(0.18)), lineWidth: 1)
          var dash = Path()
          for v in [5.5, 0.55] { let y = place(0, v).y; dash.move(to: CGPoint(x: pad, y: y)); dash.addLine(to: CGPoint(x: pad + w, y: y)) }
          ctx.stroke(dash, with: .color(.white.opacity(0.22)), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
          var mid = Path(); mid.move(to: CGPoint(x: pad, y: h / 2)); mid.addLine(to: CGPoint(x: pad + w, y: h / 2))
          ctx.stroke(mid, with: .color(.white.opacity(0.3)), lineWidth: 1)
          var line = Path()
          let n = max(60, Int(w / 2))
          for k in 0...n {
            let x = Double(k) / Double(n), p = drawn(x)
            if k == 0 { line.move(to: p) } else { line.addLine(to: p) }
          }
          ctx.stroke(line, with: .color(VA.gold), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
          // the playhead
          let px = pad + w * CGFloat(model.curvePlayhead)
          var head = Path(); head.move(to: CGPoint(x: px, y: 0)); head.addLine(to: CGPoint(x: px, y: h))
          ctx.stroke(head, with: .color(.white), lineWidth: 2)
          for (j, p) in points.enumerated() {
            let c = place(p[0], p[1]), dot = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            ctx.fill(dot, with: .color(j == on ? .white : Color(white: 0.08)))
            ctx.stroke(dot, with: .color(.white), lineWidth: 2.5)
          }
        }
        Text("10x").position(x: pad + 16, y: 10)
        Text("1x").position(x: pad + 22, y: h / 2 - 9)
        Text("0.1x").position(x: pad + 18, y: h - 10)
        // each point for VoiceOver (and UI tests): its speed, adjustable in tenths
        ForEach(Array(points.enumerated()), id: \.offset) { j, p in
          Color.clear.frame(width: 2 * r, height: 2 * r)
            .position(place(p[0], p[1]))
            .accessibilityElement()
            .accessibilityLabel("Point \(j + 1) of \(points.count)")
            .accessibilityValue(Self.label(p[1]))
            .accessibilityIdentifier("timeline.curvePoint.\(j)")
            .accessibilityAdjustableAction { d in
              model.editCurve(curve.moving(j, to: p[0], speed: p[1] + (d == .increment ? 0.1 : -0.1)), finished: true)
            }
        }
      }
      .font(.system(size: 10).monospacedDigit()).foregroundStyle(VA.dim)
      .contentShape(Rectangle())
      .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
        .onChanged { g in
          let x = Double((g.location.x - pad) / w)
          if dragging == nil {
            // on a point: it's dragged; anywhere else the playhead goes there
            let hit = points.indices.filter { j in
              let c = place(points[j][0], points[j][1])
              return hypot(c.x - g.startLocation.x, c.y - g.startLocation.y) <= 24
            }.min { j, k in
              let a = place(points[j][0], points[j][1]), b = place(points[k][0], points[k][1])
              return hypot(a.x - g.startLocation.x, a.y - g.startLocation.y) < hypot(b.x - g.startLocation.x, b.y - g.startLocation.y)
            }
            if let hit { dragging = (hit, curve); moved = false } else { model.scrubCurve(to: x); return }
          }
          guard let d = dragging else { return }
          if !moved && hypot(g.translation.width, g.translation.height) < 3 { return }
          moved = true
          let from = d.from.editable[d.j]
          // the point follows the pointer from where it was picked up
          let nx = from[0] + Double(g.translation.width / w)
          let nh = SpeedCurve.height(from[1]) - Double(g.translation.height / max(1, half))
          model.editCurve(d.from.moving(d.j, to: nx, speed: SpeedCurve.speed(atHeight: nh)), finished: false)
        }
        .onEnded { _ in
          guard let d = dragging else { return }
          dragging = nil
          if moved { model.finishCurve() }
          let ps = curve.editable
          if ps.indices.contains(d.j) { model.scrubCurve(to: ps[d.j][0]) }
        })
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("timeline.curveGraph")
    }
  }
}

/// A curve along the clip on the editor's scale (SpeedCurve.height: 0.1x at the foot, 1x half way, 10x at the top),
/// drawn as the editor draws it (a smooth S between points), dashed lines at 5.5x and 0.55x.
private struct CurveShape: View {
  let curve: SpeedCurve

  var body: some View {
    Canvas { ctx, size in
      let inset: CGFloat = 8, w = size.width - 2 * inset, h = size.height - 2 * inset
      func y(_ v: Double) -> CGFloat { inset + h * CGFloat(0.5 - SpeedCurve.height(v) / 2) }
      var dash = Path()
      for v in [5.5, 0.55] { dash.move(to: CGPoint(x: inset, y: y(v))); dash.addLine(to: CGPoint(x: inset + w, y: y(v))) }
      ctx.stroke(dash, with: .color(.white.opacity(0.3)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
      var mid = Path()
      mid.move(to: CGPoint(x: inset, y: y(1))); mid.addLine(to: CGPoint(x: inset + w, y: y(1)))
      ctx.stroke(mid, with: .color(.white.opacity(0.18)), lineWidth: 1)
      var line = Path()
      for k in 0...40 {
        let x = Double(k) / 40, p = CGPoint(x: inset + w * CGFloat(x), y: inset + h * CGFloat(0.5 - curve.drawnHeight(at: x) / 2))
        if k == 0 { line.move(to: p) } else { line.addLine(to: p) }
      }
      ctx.stroke(line, with: .color(VA.gold), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
    }
    .allowsHitTesting(false)
  }
}
