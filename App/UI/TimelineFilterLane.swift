// The filter lane: a filter, or a set of Adjust values, as a block on a lane of its own under the main track, over a
// stretch of the video, across cuts. The Browser's filters and adjustments, and the panel (Filters · Adjust) opened for a
// new block, make a block over the whole clip under the playhead, selected; ✓ leaves it selected with its row, and
// Filters' row (‹ · Filters · Adjust) opens the panel for another. A block's row: ‹ · Adjust · Duplicate · Split ·
// Delete · Layers. Its ends trim it and a drag slides it; Duplicate stacks a copy on the row below (the looks add up),
// Layers says which is applied on top. No fade. Saved as the edit's filterBlocks (FilterBlocks.swift), drawn by the
// preview and the saved video alike.
import SwiftUI
import VideoAgentCore

extension TimelineEditorModel {
  /// The selected filter block, by its place in the list.
  var selectedFilterIndex: Int? {
    guard case .filter(let id)? = selectedBlock else { return nil }
    return cut.filterIndex(id: id)
  }

  /// What a filter block is called on the lane: its name ("Adjust 2"), or its filter's.
  static func filterBlockName(_ b: EditDocument.FilterBlock) -> String {
    // (a block named after its filter, ours, from before the filter's rename: its name now; a name given by hand stays)
    if let n = b.name, !n.isEmpty {
      let ours = b.grade.filterBuiltin == true || MyLooks.shared.current(n) == nil
      return n == b.grade.filter && ours ? Filters.shownName(n) ?? n : n
    }
    if b.isAdjust { return "Adjust" }
    if b.grade.filterBuiltin == true { return Filters.shownName(b.grade.filter) ?? "Filter" }     // (ours, though a look of theirs shares the name)
    return MyLooks.shared.current(b.grade.filter) ?? Filters.shownName(b.grade.filter) ?? "Filter"
  }

  /// The panel (Filters · Adjust) on that tab: for a new block (made by the first change, over the clip under the
  /// playhead), or on the selected block.
  func openFilterLook(adjust: Bool, new: Bool) {
    pause()
    if new { selectedBlock = nil }
    filterTab = adjust ? .adjust : .filters
    filterNew = new
    filterLookBase = nil
    blockPanel = .filterLook
  }

  func finishFilterLook() {
    if let base = filterLookBase { filterLookBase = nil; recordStep(from: base, name: "Adjust") }
    if filterNew, selectedFilterIndex != nil { filtersOpen = true }
    filterNew = false
  }

  /// A change from the panel on the selected block, or on a new one made over the clip under the playhead (`kind`, as the
  /// tab it was made on), live; one undo step when it's let go (`editing` false). `rename`: the block's new name.
  func filterLookChange(editing: Bool, name: String, kind: String, rename: String? = nil, _ apply: (inout EditDocument.Grade) -> Void) {
    pause()
    if filterLookBase == nil { filterLookBase = cut }
    var next = cut
    var j = selectedFilterIndex
    if j == nil {
      guard filterNew, let made = next.addFilterBlock(kind: kind, name: kind == "adjust" ? next.nextAdjustName : (rename ?? "Filter"), grade: .init(), at: time) else {
        if filterNew {
          show(next.filterBlocks.count >= TimelineCut.filterBlockLimit ? "Use up to \(TimelineCut.filterBlockLimit) filter blocks in one video" : "Couldn't add a filter block here", for: 3)
        }
        filterLookBase = nil
        return
      }
      j = made
    }
    guard let i = j else { return }
    var g = next.filterBlocks[i].grade
    apply(&g)
    next.setFilterBlockGrade(i, g)
    if let rename, !next.filterBlocks[i].isAdjust { next.renameFilterBlock(i, rename) }
    let id = next.filterBlocks[i].id
    setCut(next)
    if selectedFilterIndex == nil { selectedBlock = .filter(id) }
    redraw()
    guard !editing, let base = filterLookBase else { return }
    filterLookBase = nil
    recordStep(from: base, name: name)
  }

  /// The block the panel shows: the selected one's look (nil while it's for a new block not made yet).
  var filterLookGrade: EditDocument.Grade? { selectedFilterIndex.map { cut.filterBlocks[$0].grade } }

  func pickBlockFilter(_ name: String?, builtIn: Bool = false) {
    // None with no block yet makes none
    guard name != nil || selectedFilterIndex != nil else { return }
    let shown = name.map { Self.marksOurs($0, builtIn) ? $0 : MyLooks.shared.current($0) ?? $0 } ?? "Filter"
    filterLookChange(editing: false, name: "Filter", kind: "filter", rename: shown) { g in
      g.filter = name
      g.filterBuiltin = Self.marksOurs(name, builtIn) ? true : nil   // (ours where a look of theirs has the name)
      g.filterAmount = name == nil ? nil : g.filterAmount ?? Filters.standardAmount
    }
  }
  func setBlockFilterAmount(_ v: Double, editing: Bool) {
    guard filterLookGrade?.filter != nil else { return }
    filterLookChange(editing: editing, name: "Filter", kind: "filter") { $0.filterAmount = (v * 100).rounded() / 100 }
  }
  func adjustBlock(_ key: String, _ v: Double?, editing: Bool) {
    filterLookChange(editing: editing, name: "Adjust", kind: "adjust") { $0 = $0.adjusting(key, v) }
  }
  /// Inline HSL / Curves / Wheels editing on a filter/adjustment lane block.
  func adjustBlockMap(_ key: String, _ name: String, _ v: [Double]?, resting: [Double] = [], editing: Bool) {
    filterLookChange(editing: editing, name: "Adjust", kind: "adjust") { g in
      switch key {
      case "hsl": g.hsl = Adjust.setting(g.hsl, key, name, v, resting: resting)
      case "curves": g.curves = Adjust.setting(g.curves, key, name, v, resting: resting)
      case "wheels": g.wheels = Adjust.setting(g.wheels, key, name, v, resting: resting)
      default: break
      }
    }
  }
  func resetBlockMap(_ key: String) {
    guard filterLookGrade != nil else { return }
    filterLookChange(editing: false, name: "Reset", kind: "adjust") { g in
      switch key {
      case "hsl": g.hsl = nil
      case "curves": g.curves = nil
      case "wheels": g.wheels = nil
      default: break
      }
    }
  }
  /// A saved preset (Filters › Presets) on the selected block, or on a new one over the clip under the playhead.
  func applyBlockPreset(_ values: [String: Double], maps: [String: [String: [Double]]]) {
    guard selectedFilterIndex != nil || AdjustPresets.adjusted(values, maps: maps) else { return }
    if presetBase == nil { presetBase = (cut, nil) }
    filterLookChange(editing: false, name: "Preset", kind: "adjust") { $0 = $0.withAdjust(values, maps: maps) }
  }
  /// The desktop browser's adjustment tiles: a new adjustment layer named `name` over the clip under the playhead, or
  /// under `t` (a tile dropped on the timeline: the playhead goes there), set up by `configure`, one undo step and left
  /// selected. False when none could be made.
  @discardableResult func addAdjustmentLayer(name: String, at t: Double? = nil, _ configure: (inout EditDocument.Grade) -> Void) -> Bool {
    guard !cut.pieces.isEmpty else { return false }
    if let t { scrub(to: t) }
    openFilterLook(adjust: true, new: true)
    filterLookChange(editing: false, name: name, kind: "adjust", rename: name, configure)
    closeBlockPanel()
    filtersOpen = false
    return selectedFilterIndex != nil
  }
  /// A saved preset as a new adjustment layer, the same way.
  @discardableResult func addAdjustmentPreset(_ p: AdjustPresets.Preset, at t: Double? = nil) -> Bool {
    addAdjustmentLayer(name: p.name, at: t) { g in Self.applyPreset(p, to: &g) }
  }
  static func applyPreset(_ p: AdjustPresets.Preset, to g: inout EditDocument.Grade) {
    for (k, v) in p.values { g = g.adjusting(k, v) }
    for (mk, map) in p.maps {
      for (ck, arr) in map {
        if mk == "curves" {
          g = g.adjustingMap(mk, ck, arr, resting: CurvesScreen.straight)
        } else {
          g = g.adjustingMap(mk, ck, arr)
        }
      }
    }
  }
  /// `slidersOnly` (the desktop's Reset on the sliders' tab): the block's HSL, Graphs and Color wheel stay.
  func resetBlockAdjust(slidersOnly: Bool = false) {
    guard filterLookGrade != nil else { return }
    filterLookChange(editing: false, name: "Reset", kind: "adjust") { $0 = slidersOnly ? $0.withoutAdjustSliders : $0.withoutAdjust }
  }

  /// One of the person's looks was removed: the blocks using it don't keep it (as a clip doesn't), one undo step.
  func lookRemovedFromBlocks(_ name: String) {
    guard cut.filterBlocks.contains(where: { $0.grade.filter == name && $0.grade.filterBuiltin != true }) else { return }
    change("Filter", remake: false) { c in
      for i in c.filterBlocks.indices where c.filterBlocks[i].grade.filter == name && c.filterBlocks[i].grade.filterBuiltin != true {
        var g = c.filterBlocks[i].grade
        g.filter = nil; g.filterAmount = nil; g.filterBuiltin = nil
        c.setFilterBlockGrade(i, g)
        if !c.filterBlocks[i].isAdjust { c.renameFilterBlock(i, "Filter") }
      }
      return true
    }
    redraw()
  }

  /// A block tapped: selected (tapped again, let go); the playhead goes to it when it isn't on it.
  func selectFilterBlock(_ i: Int) {
    guard cut.filterBlocks.indices.contains(i) else { return }
    pause()
    if blockPanel != nil, blockPanel != .layers { closeBlockPanel() }
    let b = cut.filterBlocks[i]
    if selectedFilterIndex == i { return }   // (the desktop's click keeps it, as a clip's)
    selectedBlock = .filter(b.id)
    if time < b.from - 1e-9 || time >= b.to - 1e-9 { scrub(to: b.from) }
  }

  func duplicateFilterBlock() {
    guard let i = selectedFilterIndex else { return }
    pause()
    var made: Int?
    change("Duplicate", remake: false) { c in made = c.duplicateFilterBlock(i); return made != nil }
    guard let made else { return }
    selectedBlock = .filter(cut.filterBlocks[made].id)
    redraw()
  }
  func splitFilterBlock() {
    guard let i = selectedFilterIndex else { return }
    pause()
    var made: Int?
    change("Split", remake: false) { c in made = c.splitFilterBlock(i, at: time); return made != nil }
    guard let made else { show("Move the playhead inside the block to split it"); return }
    selectedBlock = .filter(cut.filterBlocks[made].id)
  }
  var canSplitFilterBlock: Bool {
    guard let i = selectedFilterIndex else { return false }
    let b = cut.filterBlocks[i]
    return time - b.from >= TimelineCut.shortest - 1e-9 && b.to - time >= TimelineCut.shortest - 1e-9
  }
  func deleteFilterBlock() {
    guard let i = selectedFilterIndex else { return }
    pause()
    change("Delete", remake: false) { $0.deleteFilterBlock(i) }
    selectedBlock = nil
    redraw()
  }
  func arrangeFilterBlock(front: Bool) {
    guard let i = selectedFilterIndex else { return }
    change("Layers", remake: false) { c in c.arrangeFilterBlock(i, front: front); return true }
    redraw()
  }

  /// A filter block moved or trimmed (as an effect block: dragEffect), one undo step when the drag ends.
  func dragFilter(_ id: String, _ how: TrackDrag, by moved: Double) {
    guard let d = effectDrag, let j = d.base.filterIndex(id: d.id) else { return }
    var next = d.base
    let b = d.base.filterBlocks[j]
    let points = d.base.snapPoints().filter { abs($0 - b.from) > 1e-6 && abs($0 - b.to) > 1e-6 } + (how == .move ? [time] : [])
    let edges = how == .move ? [b.from + moved, b.to + moved] : [(how == .start ? b.from : b.to) + moved]
    let seconds = moved + snapShift(edges, to: points)
    switch how {
    case .move: next.moveFilterBlock(j, to: b.from + seconds)
    case .start: next.trimFilterBlockStart(j, to: b.from + seconds)
    case .end: next.trimFilterBlockEnd(j, to: b.to + seconds)
    }
    let beforeSettle = next
    var at = next.settleFilterBlock(j, from: d.base, rows: how == .move ? effectDragRows : 0)
    if !respectsRowLocks(.filter, baseRows: d.base.filterRows, nextRows: next.filterRows, draggedIndex: at, baseIDs: d.base.filterBlocks.map(\.id), nextIDs: next.filterBlocks.map(\.id), maxRow: BlockLanes.rowsShown - 1) {
      var fallback = beforeSettle
      let fallbackAt = fallback.settleFilterBlock(j, from: d.base, rows: 0)
      guard respectsRowLocks(.filter, baseRows: d.base.filterRows, nextRows: fallback.filterRows, draggedIndex: fallbackAt, baseIDs: d.base.filterBlocks.map(\.id), nextIDs: fallback.filterBlocks.map(\.id), maxRow: BlockLanes.rowsShown - 1) else { return }
      next = fallback
      at = fallbackAt
    }
    setCut(next)
    redraw()
    if how == .start { scrub(to: next.filterBlocks[at].from) } else if how == .end { scrub(to: max(next.filterBlocks[at].from, next.filterBlocks[at].to - 1.0 / 30)) }
  }
}

/// The panel's tabs on a filter block.
enum FilterLookTab: String, CaseIterable { case presets = "Presets", filters = "Filters", adjust = "Adjust" }

// MARK: - the lane in the strip

/// The filter lane's blocks and the selected one's handles, drawn in the strip from `top` (under the effects lane), in
/// the lanes' own points (TimelineStrip: a time's place is time × pps; the strip scrolls them under the playhead).
struct FilterLane: View, Equatable {
  let model: TimelineEditorModel
  let blocks: [EditDocument.FilterBlock]
  var hiddenIDs: Set<String> = []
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
    a.model === b.model && arrayEqualFast(a.blocks, b.blocks) && a.hiddenIDs == b.hiddenIDs && arrayEqualFast(a.rows, b.rows)
      && a.pps == b.pps && a.top == b.top && a.stripTop == b.stripTop
      && a.selectedIndex == b.selectedIndex && a.dragID == b.dragID && a.viewportHeight == b.viewportHeight
      && ((a.lockedRows == b.lockedRows && a.lockedLanes == b.lockedLanes
          && a.hiddenRows == b.hiddenRows && a.hiddenLanes == b.hiddenLanes))
  }

  var body: some View {
    let viewH = max(200, viewportHeight)
    StripPageReader(model: model) { page in
      ZStack(alignment: .topLeading) {
        ForEach(Array(blocks.enumerated()), id: \.element.id) { j, b in
          if !hiddenIDs.contains(b.id) {
            let visualRow = min(rows[j], BlockLanes.rowsShown - 1)
            let x = b.from * pps, w = max(24, (b.to - b.from) * pps)
            let by = top + BlockLanes.rowStep * CGFloat(visualRow)
            let pinned = selectedIndex == j || dragID == b.id
            let visibleY = by + BlockLanes.blockHeight >= -40 && by <= viewH + 40
            if (visibleY && page.overlaps(from: x, width: w)) || pinned {
              block(j, b, x: x, y: by, row: rows[j], visualRow: visualRow)
                .opacity(model.isRowHidden(.filter, row: visualRow) ? 0.35 : 1)
            }
          }
        }
        if let j = selectedIndex, blocks.indices.contains(j) {
          let visualRow = min(rows[j], BlockLanes.rowsShown - 1)
          if !model.isRowLocked(.filter, row: visualRow) {
            let b = blocks[j], x = b.from * pps + 1, w = max(24, (b.to - b.from) * pps)
            let y = top + BlockLanes.rowStep * CGFloat(visualRow) - 2
            handle(b.id, .start).offset(x: x - 20, y: y)
            handle(b.id, .end).offset(x: x + w, y: y)
          }
        }
      }
    }
  }

  private func block(_ j: Int, _ b: EditDocument.FilterBlock, x: CGFloat, y: CGFloat, row: Int, visualRow: Int) -> some View {
    let w = max(24, (b.to - b.from) * pps), selected = selectedIndex == j
    let name = TimelineEditorModel.filterBlockName(b)
    let locked = model.isRowLocked(.filter, row: visualRow)
    return HStack(spacing: 4) {
      Text(name).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white).lineLimit(1).fixedSize()
        .padding(.horizontal, 5).padding(.vertical, 1)
        .background(BlockLanes.filterChip, in: RoundedRectangle(cornerRadius: 3))
      Spacer(minLength: 0)
    }
    .padding(.leading, 6)
    .frame(width: w, height: BlockLanes.blockHeight, alignment: .leading)
    .background {
      RoundedRectangle(cornerRadius: 3).fill(BlockLanes.filterColor)
    }
    .clipShape(RoundedRectangle(cornerRadius: 3))
    .overlay {
      if selected {
        RoundedRectangle(cornerRadius: 3)
          .strokeBorder(.white, lineWidth: 2).padding(-2).allowsHitTesting(false)
      }
    }
    .opacity(dragID == b.id ? 0.7 : 1)
    .contentShape(Rectangle())
    .onTapGesture(coordinateSpace: .named("strip")) { loc in
      model.commitDesktopClickTime(model.stripTime(at: loc.x))
      model.selectFilterBlock(j)
    }
    .highPriorityGesture(
      DragGesture(minimumDistance: 6, coordinateSpace: .named("strip"))
        .onChanged { g in
          if model.effectDrag == nil && locked { return }
          let down = (g.translation.height + model.effectDragDrift(top: stripTop)) / BlockLanes.rowStep
          model.effectDragRows = abs(down) < 0.75 ? 0 : Int(down.rounded())
          model.edgeDrag(x: g.location.x, translation: g.translation.width) { model.dragEffect(b.id, .move, by: $0) }
        }
        .onEnded { _ in model.endEffectDrag("Move filter") },
      including: .all
    )
    .overlay {
      if !locked {
        DesktopHoverTrimEdges(
          width: w,
          height: BlockLanes.blockHeight,
          pillBelow: true,
          currentLength: {
            if let idx = model.cut.filterIndex(id: b.id) { return model.cut.filterBlocks[idx].to - model.cut.filterBlocks[idx].from }
            return b.to - b.from
          },
          onBegin: { model.selectedBlock = .filter(b.id) },
          onTrim: { leading, loc, moved in
            model.edgeDrag(x: loc.x, translation: moved) { model.dragEffect(b.id, leading ? .start : .end, by: $0) }
          },
          onEnd: { _ in model.endEffectDrag("Trim filter") }
        )
      }
    }
    .padding(.horizontal, 1)
    .offset(x: x, y: y)
    .accessibilityElement()
    .accessibilityLabel("\(b.isAdjust ? "Adjust" : "Filter") \(j + 1), \(name), \(String(format: "%.1f", b.to - b.from)) seconds")
    .accessibilityValue(String(format: "from %.1f, row %d", b.from, row + 1))
    .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    .accessibilityIdentifier("timeline.filterBlock.\(j)")
    .accessibilityAction { model.selectFilterBlock(j) }
    .contextMenu {
      if !locked {
        Button("Duplicate") { model.selectedBlock = .filter(b.id); model.duplicateFilterBlock() }
        Divider()
        Button("Delete", role: .destructive) { model.selectedBlock = .filter(b.id); model.deleteFilterBlock() }
      } else {
        Text("Filter track is locked")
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
      // (held at the strip's edge, the timeline scrolls under it; read in the screen's space, as
      // TimelineEditorModel.edgeDrag(screen:) says why)
      DragGesture(minimumDistance: 1, coordinateSpace: .global)
        .onChanged { g in model.edgeDrag(screen: g) { model.dragEffect(id, how, by: $0) } }
        .onEnded { _ in model.endEffectDrag("Trim filter") }
    )
    .accessibilityElement()
    .accessibilityLabel(how == .start ? "Start of the filter" : "End of the filter")
    .accessibilityIdentifier(how == .start ? "timeline.filterStart" : "timeline.filterEnd")
    .accessibilityAdjustableAction { d in
      model.dragEffect(id, how, by: d == .increment ? 0.1 : -0.1)
      model.endEffectDrag("Trim filter")
    }
  }
}

// MARK: - the lane's rows

struct FiltersRow: View {
  let model: TimelineEditorModel
  var body: some View {
    HStack(spacing: 0) {
      Button { model.closeEffects() } label: {
        Image(systemName: "chevron.left").font(.system(size: 15, weight: .semibold)).foregroundStyle(VA.text)
          .frame(width: 36, height: 52).background(VA.card, in: RoundedRectangle(cornerRadius: 8))
      }
      .accessibilityLabel("Back")
      .accessibilityIdentifier("timeline.filtersBack")
      .padding(.trailing, 6)
      BarTool(title: "Filters", icon: "camera.filters", id: "timeline.filtersRowFilters") { model.openFilterLook(adjust: false, new: true) }
      BarTool(title: "Adjust", icon: "slider.horizontal.3", id: "timeline.filtersRowAdjust") { model.openFilterLook(adjust: true, new: true) }
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 10)
  }
}

struct FilterBlockRow: View {
  let model: TimelineEditorModel
  var body: some View {
    HStack(spacing: 0) {
      Button { model.selectedBlock = nil } label: {
        Image(systemName: "chevron.left").font(.system(size: 15, weight: .semibold)).foregroundStyle(VA.text)
          .frame(width: 36, height: 52).background(VA.card, in: RoundedRectangle(cornerRadius: 8))
      }
      .accessibilityLabel("Done with this filter")
      .accessibilityIdentifier("timeline.filterBack")
      .padding(.trailing, 6)
      // (five tools sharing the row; with larger text, when they don't fit, it scrolls as the other rows do)
      ViewThatFits(in: .horizontal) { filterTools(spread: true); ScrollView(.horizontal, showsIndicators: false) { filterTools(spread: false) } }
    }
    .padding(.horizontal, 10)
  }

  @ViewBuilder private func filterTools(spread: Bool) -> some View {
    HStack(spacing: 0) {
      BarTool(title: "Adjust", icon: "slider.horizontal.3", id: "timeline.filterAdjust", width: 56) {
        let adjust = model.selectedFilterIndex.map { model.cut.filterBlocks[$0].isAdjust } ?? false
        model.openFilterLook(adjust: adjust, new: false)
      }
      .frame(maxWidth: spread ? .infinity : nil)
      BarTool(title: "Duplicate", icon: "plus.square.on.square", id: "timeline.filterDuplicate", width: 56) { model.duplicateFilterBlock() }
        .keyboardShortcut("d", modifiers: .command)
        .frame(maxWidth: spread ? .infinity : nil)
      BarTool(title: "Split", icon: "square.split.2x1", id: "timeline.filterSplit", width: 56) { model.splitFilterBlock() }
        .disabled(!model.canSplitFilterBlock)
        .frame(maxWidth: spread ? .infinity : nil)
      BarTool(title: "Delete", icon: "trash", id: "timeline.filterDelete", width: 56) { model.deleteFilterBlock() }
        .keyboardShortcut(.delete, modifiers: [])
        .frame(maxWidth: spread ? .infinity : nil)
      BarTool(title: "Layers", icon: "square.3.layers.3d", id: "timeline.filterLayers", width: 56) { model.pause(); model.blockPanel = .layers }
        .frame(maxWidth: spread ? .infinity : nil)
    }
  }
}

/// The panel on a filter block: Filters (the looks, and a strength slider once one is picked, starting at 80) and Adjust
/// (the sliders), with ✓.
struct FilterLookPanel: View {
  let model: TimelineEditorModel
  let importLook: () -> Void
  var manageLooks: () -> Void = {}
  @State private var tool: Int?
  @State private var smartTool: String?
  @State private var screen: AdjustScreen?
  @State private var looks = MyLooks.shared

  var body: some View {
    let g = model.filterLookGrade
    VStack(spacing: 0) {
      ZStack {
        HStack(spacing: 18) {
          ForEach(FilterLookTab.allCases, id: \.self) { t in
            Button { model.filterTab = t } label: {
              Text(t.rawValue).font(.subheadline.weight(.semibold)).foregroundStyle(model.filterTab == t ? VA.text : VA.dim)
                .padding(.vertical, 10)
                .overlay(alignment: .topTrailing) { if t == .presets && model.filterTab != t { PresetsDot() } }
                .overlay(alignment: .bottom) { if model.filterTab == t { Capsule().fill(VA.gold).frame(width: 18, height: 2) } }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(model.filterTab == t ? .isSelected : [])
            .accessibilityIdentifier("timeline.filterLookTab." + t.rawValue)
          }
          Spacer(minLength: 0)
        }
        .padding(.leading, 12)
        Button { model.closeBlockPanel() } label: {
          Image(systemName: "checkmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(VA.text).frame(width: 44, height: 44)
        }
        .accessibilityLabel("Done")
        .accessibilityIdentifier("timeline.filterLookDone")
        .frame(maxWidth: .infinity, alignment: .trailing)
      }
      .padding(.horizontal, 8)
      Rectangle().fill(VA.line).frame(height: 1)
      switch model.filterTab {
      case .presets:
        AdjustPresetControls(values: g?.adjustValues ?? [:], maps: g?.adjustMaps ?? [:],
                             apply: { values, maps in model.applyBlockPreset(values, maps: maps) }, none: { model.presetNone() },
                             done: { model.presetBase = nil }, say: { model.show($0) })
      case .filters:
        FilterControls(filter: g?.filterBuiltin == true ? g?.filter : looks.current(g?.filter) ?? g?.filter, builtIn: g?.filterBuiltin == true, amount: g?.filterAmount ?? Filters.standardAmount, thumb: { model.filterThumb($0, builtIn: $1) },
                       pick: { name, ours in model.pickBlockFilter(name, builtIn: ours) },
                       setAmount: { v, editing in model.setBlockFilterAmount(v, editing: editing) },
                       applyToAll: nil, mine: looks.names,
                       importLook: importLook,
                       manageLooks: manageLooks,
                       deleteLook: { name in looks.remove(name); model.lookRemoved(name) },
                       onCompare: { model.setGradeBypass($0) })
      case .adjust:
        ScrollView(.vertical, showsIndicators: false) {
          AdjustControls(values: g?.adjustValues ?? [:], maps: g?.adjustMaps ?? [:], tool: $tool, smartTool: $smartTool, screen: $screen,
                         pickSmart: nil, screens: nil, setSmart: { _, _, _ in },
                         set: { key, v, editing in model.adjustBlock(key, v, editing: editing) },
                         reset: { model.resetBlockAdjust() }, applyToAll: nil,
                         setMap: { key, name, v, resting, editing in model.adjustBlockMap(key, name, v, resting: resting, editing: editing) },
                         resetMap: { key, _ in model.resetBlockMap(key) },
                         applyPreset: { values, maps in model.applyBlockPreset(values, maps: maps) },
                         presetNone: { model.presetNone() },
                         presetDone: { model.presetBase = nil },
                         onCompare: { model.setGradeBypass($0) },
                         say: { model.show($0) })
            .padding(.top, 10)
        }
      }
      Spacer(minLength: 0)
    }
    .background(VA.card)
  }
}
