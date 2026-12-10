// The native timeline Graphics lane (`graphicClips[]`): each motion graphic clip sits on its own draggable,
// trimmable, splittable timeline pill running on a local `0…duration` clock (`srcIn` advances on left-trim or split).
// Supports both custom local-time HTML graphics and reusable graphic templates side-by-side with captions & effects.
import SwiftUI
import VideoAgentCore

extension TimelineEditorModel {
  /// The selected graphic clip, by its place in `cut.graphicClips`.
  var selectedGraphicIndex: Int? {
    guard case .graphic(let id)? = selectedBlock else { return nil }
    return cut.graphicIndex(id: id)
  }

  func selectGraphicClip(_ i: Int) {
    guard cut.graphicClips.indices.contains(i) else { return }
    pause()
    if selectedGraphicIndex == i {
      return
    }
    selected = nil; selectedTrack = nil; selectedText = nil; selectedCaption = nil; selectedOverlay = nil; selectedClipOverlay = nil
    clearDesktopMarquee()
    selectedBlock = .graphic(cut.graphicClips[i].id)
  }

  var canSplitGraphicClip: Bool {
    guard let i = selectedGraphicIndex, cut.graphicClips.indices.contains(i) else { return false }
    let g = cut.graphicClips[i]
    return time - g.from >= TimelineCut.shortest - 1e-9 && g.to - time >= TimelineCut.shortest - 1e-9
  }

  func splitGraphicClip() {
    guard let i = selectedGraphicIndex else { return }
    pause()
    var rightId: String?
    change("Split graphic", remake: false) { c in
      guard let r = c.splitGraphicClip(i, at: time) else { return false }
      rightId = c.graphicClips[r].id
      return true
    }
    if let rightId { selectedBlock = .graphic(rightId) }
    redraw()
  }

  func duplicateGraphicClip() {
    guard let i = selectedGraphicIndex else { return }
    pause()
    var copyId: String?
    change("Duplicate graphic", remake: false) { c in
      guard let idx = c.duplicateGraphicClip(i) else { return false }
      copyId = c.graphicClips[idx].id
      return true
    }
    if let copyId { selectedBlock = .graphic(copyId) }
    redraw()
  }

  func deleteGraphicClip() {
    guard let i = selectedGraphicIndex else { return }
    pause()
    change("Delete graphic", remake: false) { $0.deleteGraphicClip(i) }
    selectedBlock = nil
    redraw()
  }

  func toggleGraphicClipDisabled() {
    guard let i = selectedGraphicIndex, cut.graphicClips.indices.contains(i) else { return }
    let nextDisabled = cut.graphicClips[i].disabled != true
    pause()
    change(nextDisabled ? "Hide graphic" : "Show graphic", remake: false) { c in
      c.setGraphicClipDisabled(i, nextDisabled)
      return true
    }
    redraw()
  }

  func renameGraphicClip(_ name: String) {
    guard let i = selectedGraphicIndex else { return }
    change("Rename graphic", remake: false) { c in
      c.renameGraphicClip(i, name)
      return true
    }
  }

  func setGraphicClipTransform(x: Double? = nil, y: Double? = nil, size: Double? = nil,
                               rotate: Double? = nil, opacity: Double? = nil, blend: String?? = nil) {
    guard let i = selectedGraphicIndex else { return }
    change("Transform graphic", remake: false) { c in
      c.setGraphicClipTransform(i, x: x, y: y, size: size, rotate: rotate, opacity: opacity, blend: blend)
      return true
    }
    redraw()
  }

  /// A graphic clip moved or trimmed on the Graphics lane (shares the drag lifecycle with `dragEffect` / `endEffectDrag`).
  func dragGraphic(_ id: String, _ how: TrackDrag, by moved: Double) {
    guard let d = effectDrag, let j = d.base.graphicIndex(id: d.id) else { return }
    var next = d.base
    let g = d.base.graphicClips[j]
    let points = d.base.snapPoints().filter { abs($0 - g.from) > 1e-6 && abs($0 - g.to) > 1e-6 } + (how == .move ? [time] : [])
    let edges = how == .move ? [g.from + moved, g.to + moved] : [(how == .start ? g.from : g.to) + moved]
    let seconds = moved + snapShift(edges, to: points)
    switch how {
    case .move: next.moveGraphicClip(j, to: g.from + seconds)
    case .start: next.trimGraphicClipStart(j, to: g.from + seconds)
    case .end: next.trimGraphicClipEnd(j, to: g.to + seconds)
    }
    let beforeSettle = next
    var at = next.settleGraphicClip(j, from: d.base, rows: how == .move ? effectDragRows : 0)
    if !respectsRowLocks(.graphic, baseRows: d.base.graphicRows, nextRows: next.graphicRows, draggedIndex: at, baseIDs: d.base.graphicClips.map(\.id), nextIDs: next.graphicClips.map(\.id), maxRow: BlockLanes.rowsShown - 1) {
      var fallback = beforeSettle
      let fallbackAt = fallback.settleGraphicClip(j, from: d.base, rows: 0)
      guard respectsRowLocks(.graphic, baseRows: d.base.graphicRows, nextRows: fallback.graphicRows, draggedIndex: fallbackAt, baseIDs: d.base.graphicClips.map(\.id), nextIDs: fallback.graphicClips.map(\.id), maxRow: BlockLanes.rowsShown - 1) else { return }
      next = fallback
      at = fallbackAt
    }
    setCut(next)
    redraw()
    if how == .start { scrub(to: next.graphicClips[at].from) } else if how == .end { scrub(to: max(next.graphicClips[at].from, next.graphicClips[at].to - 1.0 / 30)) }
  }
}

// MARK: - Graphics lane in the timeline strip

struct GraphicsLane: View, Equatable {
  let model: TimelineEditorModel
  let clips: [EditDocument.GraphicClip]
  let rows: [Int]
  let pps: Double
  let top: CGFloat
  let stripTop: CGFloat
  let selectedIndex: Int?
  let dragID: String?
  var viewportHeight: CGFloat = 600
  let lockedRows: Set<MacTrackRowID>
  let lockedLanes: Set<MacLaneKind>
  let hiddenRows: Set<MacTrackRowID>
  let hiddenLanes: Set<MacLaneKind>

  static func == (a: Self, b: Self) -> Bool {
    a.model === b.model && arrayEqualFast(a.clips, b.clips) && arrayEqualFast(a.rows, b.rows)
      && a.pps == b.pps && a.top == b.top && a.stripTop == b.stripTop
      && a.selectedIndex == b.selectedIndex && a.dragID == b.dragID && a.viewportHeight == b.viewportHeight
      && ((a.lockedRows == b.lockedRows && a.lockedLanes == b.lockedLanes
          && a.hiddenRows == b.hiddenRows && a.hiddenLanes == b.hiddenLanes))
  }

  var body: some View {
    let viewH = max(200, viewportHeight)
    StripPageReader(model: model) { page in
      ZStack(alignment: .topLeading) {
        ForEach(Array(clips.enumerated()), id: \.element.id) { j, g in
          let visualRow = min(rows[j], BlockLanes.rowsShown - 1)
          let x = g.from * pps, w = max(24, (g.to - g.from) * pps)
          let by = top + BlockLanes.rowStep * CGFloat(visualRow)
          let pinned = selectedIndex == j || dragID == g.id
          let visibleY = by + BlockLanes.blockHeight >= -40 && by <= viewH + 40
          if (visibleY && page.overlaps(from: x, width: w)) || pinned {
            block(j, g, x: x, y: by, row: rows[j], visualRow: visualRow)
              .opacity((model.isRowHidden(.graphic, row: visualRow) || g.disabled == true) ? 0.38 : 1)
          }
        }
        if let j = selectedIndex, clips.indices.contains(j) {
          let visualRow = min(rows[j], BlockLanes.rowsShown - 1)
          if !model.isRowLocked(.graphic, row: visualRow) {
            let g = clips[j], x = g.from * pps + 1, w = max(24, (g.to - g.from) * pps)
            let y = top + BlockLanes.rowStep * CGFloat(visualRow) - 2
            handle(g.id, .start).offset(x: x - 20, y: y)
            handle(g.id, .end).offset(x: x + w, y: y)
          }
        }
      }
    }
  }

  private func block(_ j: Int, _ g: EditDocument.GraphicClip, x: CGFloat, y: CGFloat, row: Int, visualRow: Int) -> some View {
    let w = max(24, (g.to - g.from) * pps), selected = selectedIndex == j
    let name = g.displayName
    let locked = model.isRowLocked(.graphic, row: visualRow)
    return HStack(spacing: 4) {
      Image(systemName: g.disabled == true ? "eye.slash" : "wand.and.stars")
        .font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.9))
      Text(name).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white).lineLimit(1).fixedSize()
        .padding(.horizontal, 5).padding(.vertical, 1)
        .background(BlockLanes.graphicChip, in: RoundedRectangle(cornerRadius: 3))
      Spacer(minLength: 0)
    }
    .padding(.leading, 6)
    .frame(width: w, height: BlockLanes.blockHeight, alignment: .leading)
    .background {
      RoundedRectangle(cornerRadius: 3).fill(BlockLanes.graphicColor)
    }
    .clipShape(RoundedRectangle(cornerRadius: 3))
    .overlay {
      if selected {
        RoundedRectangle(cornerRadius: 3)
          .strokeBorder(.white, lineWidth: 2).padding(-2).allowsHitTesting(false)
      }
    }
    .opacity(dragID == g.id ? 0.7 : 1)
    .contentShape(Rectangle())
    .onTapGesture(coordinateSpace: .named("strip")) { loc in
      model.commitDesktopClickTime(model.stripTime(at: loc.x))
      model.selectGraphicClip(j)
    }
    .highPriorityGesture(
      DragGesture(minimumDistance: 6, coordinateSpace: .named("strip"))
        .onChanged { drag in
          if model.effectDrag == nil && locked { return }
          let down = (drag.translation.height + model.effectDragDrift(top: stripTop)) / BlockLanes.rowStep
          model.effectDragRows = abs(down) < 0.75 ? 0 : Int(down.rounded())
          model.edgeDrag(x: drag.location.x, translation: drag.translation.width) { model.dragEffect(g.id, .move, by: $0) }
        }
        .onEnded { _ in model.endEffectDrag("Move graphic") },
      including: .all
    )
    .overlay {
      if !locked {
        DesktopHoverTrimEdges(
          width: w,
          height: BlockLanes.blockHeight,
          pillBelow: true,
          currentLength: {
            if let idx = model.cut.graphicIndex(id: g.id) { return model.cut.graphicClips[idx].to - model.cut.graphicClips[idx].from }
            return g.to - g.from
          },
          onBegin: { model.selectedBlock = .graphic(g.id) },
          onTrim: { leading, loc, moved in
            model.edgeDrag(x: loc.x, translation: moved) { model.dragEffect(g.id, leading ? .start : .end, by: $0) }
          },
          onEnd: { _ in model.endEffectDrag("Trim graphic") }
        )
      }
    }
    .padding(.horizontal, 1)
    .offset(x: x, y: y)
    .accessibilityElement()
    .accessibilityLabel("Graphic \(j + 1), \(name), \(String(format: "%.1f", g.to - g.from)) seconds")
    .accessibilityValue(String(format: "from %.1f, row %d", g.from, row + 1))
    .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    .accessibilityIdentifier("timeline.graphicClip.\(j)")
    .accessibilityAction { model.selectGraphicClip(j) }
    .contextMenu {
      if !locked {
        Button("Split") { model.selectedBlock = .graphic(g.id); model.splitGraphicClip() }
          .disabled(!(model.time > g.from + model.cut.oneFrame && model.time < g.to - model.cut.oneFrame))
        Button("Duplicate") { model.selectedBlock = .graphic(g.id); model.duplicateGraphicClip() }
        Button(g.disabled == true ? "Show Graphic" : "Hide Graphic") { model.selectedBlock = .graphic(g.id); model.toggleGraphicClipDisabled() }
        Divider()
        Button("Delete", role: .destructive) { model.selectedBlock = .graphic(g.id); model.deleteGraphicClip() }
      } else {
        Text("Graphics track is locked")
      }
    }
  }

  private func handle(_ id: String, _ how: TimelineEditorModel.TrackDrag) -> some View {
    ZStack {
      UnevenRoundedRectangle(cornerRadii: how == .start ? .init(topLeading: 4, bottomLeading: 4) : .init(bottomTrailing: 4, topTrailing: 4))
        .fill(.white)
      Capsule().fill(Color(white: 0.78)).frame(width: 2, height: 8)
    }
    .frame(width: 20, height: BlockLanes.blockHeight + 4)
    .contentShape(Rectangle().inset(by: -6))
    .highPriorityGesture(
      DragGesture(minimumDistance: 1, coordinateSpace: .global)
        .onChanged { g in model.edgeDrag(screen: g) { model.dragEffect(id, how, by: $0) } }
        .onEnded { _ in model.endEffectDrag("Trim graphic") }
    )
    .accessibilityElement()
    .accessibilityLabel(how == .start ? "Start of the graphic" : "End of the graphic")
    .accessibilityIdentifier(how == .start ? "timeline.graphicStart" : "timeline.graphicEnd")
    .accessibilityAdjustableAction { d in
      model.dragEffect(id, how, by: d == .increment ? 0.1 : -0.1)
      model.endEffectDrag("Trim graphic")
    }
  }
}

// MARK: - Action bar row for a selected Graphic clip

struct GraphicClipRow: View {
  @Bindable var model: TimelineEditorModel

  var body: some View {
    let disabled = model.selectedGraphicIndex.map { model.cut.graphicClips[$0].disabled == true } ?? false
    HStack(spacing: 0) {
      Button { model.selectedBlock = nil } label: {
        Image(systemName: "chevron.left.2").font(.system(size: 13, weight: .semibold)).foregroundStyle(VA.text)
          .frame(width: 34, height: 42).background(VA.ink.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
      }
      .buttonStyle(.plain)
      .padding(.trailing, 8)
      .accessibilityLabel("Done with this graphic")
      .accessibilityIdentifier("timeline.graphicBack")

      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 0) {
          BarTool(title: "Split", icon: "square.split.2x1", id: "timeline.graphicSplit") { model.splitGraphicClip() }
            .disabled(!model.canSplitGraphicClip)
          BarTool(title: disabled ? "Show" : "Hide", icon: disabled ? "eye" : "eye.slash", id: "timeline.graphicToggle") {
            model.toggleGraphicClipDisabled()
          }
          BarTool(title: "Duplicate", icon: "plus.square.on.square", id: "timeline.graphicDuplicate") { model.duplicateGraphicClip() }
            .keyboardShortcut("d", modifiers: .command)
          BarTool(title: "Layers", icon: "square.3.layers.3d", id: "timeline.graphicLayers") { model.pause(); model.blockPanel = .layers }
          BarTool(title: "Delete", icon: "trash", id: "timeline.graphicDelete") { model.deleteGraphicClip() }
            .keyboardShortcut(.delete, modifiers: [])
        }
      }
    }
    .padding(.horizontal, 10)
  }
}
