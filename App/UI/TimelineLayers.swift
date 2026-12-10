// Arrange layers across kinds: Layers on a text's or an overlay's row (and a sticker's) opens one panel with a chip for
// everything showing at the playhead, front-most first: the texts, stickers and overlay clips where they're drawn, and
// the effects and filter blocks; All ▾ shows one kind; Front and Back move the selected one; a chip held and dragged goes
// where it's dropped; a tap picks it. Each change is one undo step, "Layer order". The order is TimelineCutLayers.swift's
// (each one's `layer`, LayerOrder). Effects and filter blocks move among their own kind: they colour or change what's
// under them and keep their place. The preview draws what's over the main track in the same order (TimelineDrawnLayers:
// the overlay clips', texts' and stickers' views in runs of one kind, back to front), as the render does.
import SwiftUI
import VideoAgentCore

/// A run of one kind drawn over the main track (TimelineEditorModel.drawnRuns).
struct DrawnRun {
  let kind: Int, first: Int
  var items: Set<Int>
  var name: String { "\(kind)-\(first)" }
}

extension TimelineEditorModel {
  /// What's drawn over the main track at the playhead, back to front, in runs of one kind (0 overlay clips, 1 texts, 2
  /// stickers; 4 the picture of the texts and stickers in front of an overlay clip and behind an effect placed over them,
  /// at that effect's place: OverClipsPicture), each named by its kind and its first one (so a run keeps its views, an overlay's player too, while a
  /// text comes and goes beside it): nil when nothing has a place of its own, so they're drawn as they always were.
  var drawnRuns: [DrawnRun]? {
    guard cut.clipOverlays.contains(where: { $0.layer != nil }) || cut.texts.contains(where: { $0.layer != nil })
            || cut.overlays.contains(where: { $0.layer != nil }) || cut.graphicClips.contains(where: { $0.layer != nil }) || cut.captionEdits.layer != nil else { return nil }
    var runs: [DrawnRun] = []
    let overClips = drawnOverClipsBehindEffect?.effect
    for item in cut.drawnOrder where cut.showing(item, at: time) {
      if item == .captions && cut.captionEdits.layer == nil { continue }
      let (kind, j): (Int, Int)
      // (an effect placed among them isn't a view here: the preview's picture draws it, with what's behind it, PreviewLook.drawEffectsOverLayers)
      switch item {
      case .clipOverlay(let i): (kind, j) = (0, i)
      case .text(let i): (kind, j) = (1, i)
      case .sticker(let i): (kind, j) = (2, i)
      case .graphicClip: continue
      case .captions: (kind, j) = (3, 0)
      case .effect(let e): if e == overClips { (kind, j) = (4, e) } else { continue }
      }
      if let last = runs.last, last.kind == kind { runs[runs.count - 1].items.insert(j) } else { runs.append(DrawnRun(kind: kind, first: j, items: [j])) }
    }
    return runs
  }

  /// The selected thing as a chip in Arrange layers, nil for none of its kinds.
  var selectedLayer: LayerRef? {
    if let j = selectedClipOverlay { return .drawn(.clipOverlay(j)) }
    if let i = selectedText { return .drawn(.text(i)) }
    if let k = selectedOverlay { return .drawn(.sticker(k)) }
    if selectedCaption != nil || captionsLayerPicked { return .drawn(.captions) }
    switch selectedBlock {
    case .effect(let id): return .effect(id)
    case .filter(let id): return .filter(id)
    case .graphic(let id): return cut.graphicIndex(id: id).map { .drawn(.graphicClip($0)) }
    case nil: return nil
    }
  }

  /// A chip tapped: that one selected.
  func selectLayer(_ r: LayerRef) {
    pause()
    switch r {
    case .drawn(.clipOverlay(let j)): selectedClipOverlay = j
    case .drawn(.text(let i)): selectedText = i
    case .drawn(.sticker(let k)): selectedOverlay = k
    case .drawn(.graphicClip(let g)): if cut.graphicClips.indices.contains(g) { selectedBlock = .graphic(cut.graphicClips[g].id) }
    case .drawn(.captions): selectCaptionsLayer()
    case .drawn(.effect(let e)): if cut.creatorEffects.indices.contains(e) { selectedBlock = .effect(cut.creatorEffects[e].id) }
    case .effect(let id): selectedBlock = .effect(id)
    case .filter(let id): selectedBlock = .filter(id)
    }
  }

  /// Whether Front (or Back) would move the selected one.
  func canArrangeLayer(front: Bool) -> Bool {
    guard let ref = selectedLayer else { return false }
    var trial = cut
    trial.arrangeLayer(ref, front: front, at: time)
    return trial != cut
  }

  /// Front or Back on the selected one, one undo step; it stays selected.
  func arrangeSelectedLayer(front: Bool) {
    guard let ref = selectedLayer else { return }
    let at = time
    relayer { $0.arrangeLayer(ref, front: front, at: at) }
  }

  /// Whether moving the selected layer one step forward (`forward == true`) or backward (`false`) at `time` changes order.
  func canArrangeLayerStep(forward: Bool) -> Bool {
    guard let ref = selectedLayer else { return false }
    let list = cut.layersShowing(at: time)
    guard let idx = list.firstIndex(of: ref) else { return false }
    let target = forward ? idx - 1 : idx + 1
    guard list.indices.contains(target) else { return false }
    var reordered = list
    reordered.swapAt(idx, target)
    var trial = cut
    _ = trial.reorderLayers(ref, frontFirst: reordered, at: time)
    return trial != cut
  }

  /// Moves the selected layer one step forward (`forward == true`) or backward (`false`) among layers showing at `time`.
  func arrangeSelectedLayerStep(forward: Bool) {
    guard let ref = selectedLayer else { return }
    let at = time
    let list = cut.layersShowing(at: at)
    guard let idx = list.firstIndex(of: ref) else { return }
    let target = forward ? idx - 1 : idx + 1
    guard list.indices.contains(target) else { return }
    var reordered = list
    reordered.swapAt(idx, target)
    relayer { $0.reorderLayers(ref, frontFirst: reordered, at: at) }
  }

  /// A chip dragged: `moved` where it is among the chips shown, front-most first. Only it moves. One undo step.
  func reorderLayers(_ moved: LayerRef, frontFirst: [LayerRef]) {
    let at = time
    relayer { $0.reorderLayers(moved, frontFirst: frontFirst, at: at) }
  }

  /// A change of order, one undo step ("Layer order"); what's selected follows its new place.
  private func relayer(_ f: (inout TimelineCut) -> LayerMoves) {
    pause()
    var trial = cut
    let moves = f(&trial)
    guard trial != cut else { return }
    let was = selectedLayer
    // (Undo puts the selected text or sticker back at the place it had)
    change("Layer order", text: selectedText, sticker: selectedOverlay) { c in _ = f(&c); return true }
    switch was {
    case .drawn(.clipOverlay(let j)): if let n = moves.overlays[j] { selectedClipOverlay = n }
    case .drawn(.text(let i)): if let n = moves.texts[i] { selectedText = n }
    case .drawn(.sticker(let k)): if let n = moves.stickers[k] { selectedOverlay = n }
    default: break
    }
    syncClipOverlayPlayers()
  }
}

/// What's drawn over the main track on the preview, in the order Arrange layers put it (TimelineEditorModel.drawnRuns):
/// the overlay clips', texts' and stickers' own views, a run of one kind each, back to front. With nothing given a place of
/// its own, the three as they always were: the overlay clips, then the texts, then the stickers.
struct TimelineDrawnLayers: View {
  let model: TimelineEditorModel
  let panelOpen: Bool
  let typing: Bool
  /// The preview's fingers may move the selected overlay clip (ClipOverlayPreviewFingers), while it shows at the playhead;
  /// otherwise it's moved by its own.
  var previewFingers = false
  /// Double tap on a text opens its words (matching the box's pencil action).
  var editText: () -> Void = {}

  var body: some View {
    let clipOverlayFingers = !(previewFingers && model.selectedClipOverlayShowing != nil)
    let hideOverlays = model.hiddenLanes.contains(.overlays)
    let hideText = model.hiddenLanes.contains(.text)
    if let runs = model.drawnRuns {
      ZStack {
        ForEach(runs, id: \.name) { run in
          switch run.kind {
          case 0:
            TimelineClipOverlays(model: model, only: run.items, ownFingers: clipOverlayFingers)
              .opacity(hideOverlays ? 0 : 1)
              .allowsHitTesting(!hideOverlays)
          case 1:
            TimelineTexts(model: model, panelOpen: panelOpen, typing: typing, edit: editText, only: run.items, draws: false)
              .opacity(hideText ? 0 : 1)
              .allowsHitTesting(!hideText)
          case 3:
            CaptionsLayer(model: model, scope: .captionsOnly)
              .allowsHitTesting(false)
              .opacity(hideText ? 0 : 1)
          case 4:
            OverClipsPicture(model: model)
              .opacity(hideText ? 0 : 1)
          default:
            TimelineOverlays(model: model, only: run.items)
              .opacity(hideText ? 0 : 1)
              .allowsHitTesting(!hideText)
          }
        }
        // (Add text's draft, in front while it's typed: kept, a new text goes in front of the overlays and texts)
        TimelineTexts(model: model, panelOpen: panelOpen, typing: typing, edit: editText, only: [])
          .opacity(hideText ? 0 : 1)
          .allowsHitTesting(!hideText)
      }
    } else {
      ZStack {
        TimelineClipOverlays(model: model, ownFingers: clipOverlayFingers)
          .opacity(hideOverlays ? 0 : 1)
          .allowsHitTesting(!hideOverlays)
        TimelineTexts(model: model, panelOpen: panelOpen, typing: typing, edit: editText)
          .opacity(hideText ? 0 : 1)
          .allowsHitTesting(!hideText)
        TimelineOverlays(model: model)
          .opacity(hideText ? 0 : 1)
          .allowsHitTesting(!hideText)
      }
    }
  }
}

/// The texts and stickers in front of an overlay clip and behind an effect placed over them, as the saved video draws
/// them: a picture of their own, with the effect on them, laid at the effect's place among the preview's views, over the
/// overlay clip's. Their own views stay (hidden, to tap and move) once it's drawn; until then they show as always.
struct OverClipsPicture: View {
  let model: TimelineEditorModel

  var body: some View {
    GeometryReader { g in
      let t = model.time, frames = OverClipsFrames.of(model)
      let want = model.drawnOverClipsBehindEffect
      Group {
        if let want, frames.drawn(want, cut: model.cut), let cg = frames.image { Image(decorative: cg, scale: 1).resizable() } else { Color.clear }
      }
      .frame(width: g.size.width, height: g.size.height)
      .allowsHitTesting(false)
      .accessibilityHidden(true)
      .onAppear { frames.ask(model, at: t, width: g.size.width) }
      .onChange(of: t) { _, now in frames.ask(model, at: now, width: g.size.width) }
      .onChange(of: model.placedDrawerReady) { _, _ in frames.ask(model, at: model.time, width: g.size.width) }
    }
  }
}

/// The pictures OverClipsPicture shows, one an editor: one drawn at a time, the latest moment asked for next, at the
/// preview's size.
@MainActor @Observable final class OverClipsFrames {
  private static let each = NSMapTable<TimelineEditorModel, OverClipsFrames>.weakToStrongObjects()
  static func of(_ model: TimelineEditorModel) -> OverClipsFrames {
    if let f = each.object(forKey: model) { return f }
    let f = OverClipsFrames()
    each.setObject(f, forKey: model)
    return f
  }

  var image: CGImage?
  /// What the image is of: the cut it was drawn from, the effect it's at and the texts and stickers on it.
  private var imageOf: (cut: TimelineCut, effect: Int, texts: Set<Int>, stickers: Set<Int>)?
  @ObservationIgnored private var busy = false
  @ObservationIgnored private var wanted: (t: Double, scale: Double)?

  /// Whether the picture is of `want` (TimelineEditorModel.drawnOverClipsBehindEffect) in `cut`, to show in place of their views.
  func drawn(_ want: (effect: Int, texts: Set<Int>, stickers: Set<Int>), cut: TimelineCut) -> Bool {
    guard image != nil, let o = imageOf else { return false }
    return o.effect == want.effect && o.texts == want.texts && o.stickers == want.stickers && o.cut == cut
  }

  /// A picture at timeline second t for a preview `width` points wide (drawn at twice that, at most the edit's size).
  func ask(_ model: TimelineEditorModel, at t: Double, width: CGFloat) {
    guard model.drawnOverClipsBehindEffect != nil else { return }
    let w = Double(max(1, model.cut.shape.width))
    wanted = (t, min(1, max(0.1, Double(width) * 2 / w)))
    guard !busy else { return }
    busy = true
    Task { await self.draw(model) }
  }

  private func draw(_ model: TimelineEditorModel) async {
    defer { busy = false }
    while let want = wanted {
      wanted = nil
      guard let over = model.drawnOverClipsBehindEffect else { continue }
      let look = model.look, cut = model.cut
      let made = await Task.detached(priority: .userInitiated) { look.drawOverClips(at: want.t, scale: want.scale) }.value
      if let made, model.cut == cut {
        image = made.image; imageOf = (cut, over.effect, made.texts, made.stickers)
      }
    }
  }
}

/// Arrange layers: a chip for everything showing at the playhead, the front-most first; All ▾ for one kind; Front and Back
/// either side; ✓.
struct ArrangeLayersPanel: View {
  let model: TimelineEditorModel
  let done: () -> Void
  enum Kind: String, CaseIterable { case all = "All", text = "Text", sticker = "Sticker", overlay = "Overlay", effect = "Effect", filter = "Filter" }
  @State private var kind = Kind.all
  /// A chip being dragged and how far it has come.
  @GestureState private var dragging: (ref: LayerRef, by: CGFloat)? = nil
  private static let chip: CGFloat = 56, gap: CGFloat = 10

  var body: some View {
    let all = model.cut.layersShowing(at: model.time)
    let chips = all.filter(shows)
    let overlaysShown = all.reduce(0) { if case .drawn(.clipOverlay) = $1 { return $0 + 1 }; return $0 }
    VStack(spacing: 0) {
      ZStack {
        Text("Arrange layers").font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
        HStack {
          Menu {
            ForEach(Kind.allCases, id: \.self) { k in
              Button { kind = k } label: { if k == kind { Label(k.rawValue, systemImage: "checkmark") } else { Text(k.rawValue) } }
            }
          } label: {
            HStack(spacing: 3) {
              Text(kind.rawValue).font(.subheadline)
              Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
            }
            .foregroundStyle(VA.text).frame(minHeight: 44).padding(.horizontal, 8)
          }
          .accessibilityLabel("Show")
          .accessibilityValue(kind.rawValue)
          .accessibilityIdentifier("timeline.layersKind")
          Spacer()
          Button(action: done) {
            Image(systemName: "checkmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(VA.text).frame(width: 44, height: 44)
          }
          .accessibilityLabel("Done")
          .accessibilityIdentifier("timeline.layersDone")
        }
      }
      .padding(.horizontal, 8)
      Rectangle().fill(VA.line).frame(height: 1)
      HStack(spacing: 8) {
        end("Front", "arrow.left.to.line", on: model.canArrangeLayer(front: true)) { model.arrangeSelectedLayer(front: true) }
        GeometryReader { g in
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Self.gap) {
              ForEach(Array(chips.enumerated()), id: \.element) { place, r in chip(r, place: place, chips: chips, all: all, overlaysShown: overlaysShown) }
            }
            .padding(.horizontal, 4).padding(.vertical, 6)
            .frame(minWidth: g.size.width)
          }
        }
        .frame(height: Self.chip + 12)
        end("Back", "arrow.right.to.line", on: model.canArrangeLayer(front: false)) { model.arrangeSelectedLayer(front: false) }
      }
      .padding(.horizontal, 14).padding(.top, 14)
      Spacer(minLength: 0)
    }
    .background(VA.card)
    .accessibilityElement(children: .contain)            // (its buttons keep their own names)
    .accessibilityIdentifier("timeline.layersPanel")
  }

  /// Whether a chip is of the kind All ▾ shows.
  private func shows(_ r: LayerRef) -> Bool {
    switch (kind, r) {
    case (.all, _), (.text, .drawn(.text)), (.text, .drawn(.captions)), (.sticker, .drawn(.sticker)), (.overlay, .drawn(.clipOverlay)), (.effect, .effect), (.filter, .filter): return true
    default: return false
    }
  }

  private func end(_ title: String, _ icon: String, on: Bool, _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
      VStack(spacing: 5) {
        Image(systemName: icon).font(.system(size: 15, weight: .semibold))
          .frame(width: 40, height: 40).background(VA.text.opacity(0.1), in: Circle())
        Text(title).font(.caption2)
      }
      .foregroundStyle(on ? VA.text : VA.dim.opacity(0.5))
      .frame(width: 52)
    }
    .buttonStyle(.plain)
    .disabled(!on)
    .accessibilityIdentifier("timeline.layers\(title)")
  }

  /// What a chip shows and says: its kind's mark and colour, and a word or two.
  private func look(_ r: LayerRef, overlaysShown: Int) -> (icon: String, color: Color, word: String, label: String, picture: UIImage?, isText: Bool, isOverlay: Bool, isPhotoOverlay: Bool) {
    let c = model.cut
    switch r {
    case .drawn(.clipOverlay(let j)):
      guard c.clipOverlays.indices.contains(j) else { return ("film", .gray, "Overlay", "Overlay", nil, false, true, false) }
      let o = c.clipOverlays[j]
      let picture = o.photo ? model.clipOverlayPhotos[o.clip] ?? model.filmstrip.frame(o.clip, at: 0) : model.filmstrip.frame(o.clip, at: o.a)
      let tag = overlaysShown > 1 ? TimelineEditor.clock(o.from) : "Overlay"
      return (o.photo ? "photo" : "film", Color(red: 0.16, green: 0.42, blue: 0.62), tag,
              "Overlay \(o.photo ? "photo" : "video") from \(TimelineEditor.clock(o.from))", picture, false, true, o.photo)
    case .drawn(.text(let i)):
      let words = c.texts.indices.contains(i) ? c.texts[i].lines.joined(separator: " ") : ""
      return ("textformat", Color(red: 0.86, green: 0.22, blue: 0.27), words, "Text: \(words)", nil, true, false, false)
    case .drawn(.captions):
      let words = model.captionLines.last { model.time >= $0.start && model.time < $0.end }?.text ?? "Auto captions"
      return ("captions.bubble", Color(red: 0.86, green: 0.34, blue: 0.22), words, "Auto captions", nil, false, false, false)
    case .drawn(.sticker(let k)):
      let drawing = c.overlays.indices.contains(k) && c.overlays[k].strokes != nil
      if c.overlays.indices.contains(k), let s = c.overlays[k].shape {          // a plain shape, by its kind
        return ("square.on.circle", Color(red: 0.85, green: 0.6, blue: 0.15), ShapeSticker.name(s.kind), ShapeSticker.name(s.kind), nil, false, false, false)
      }
      return (drawing ? "scribble" : "face.smiling", Color(red: 0.85, green: 0.6, blue: 0.15), drawing ? "Drawing" : "Sticker", drawing ? "Drawing" : "Sticker", nil, false, false, false)
    case .drawn(.graphicClip(let g)):
      let name = c.graphicClips.indices.contains(g) ? c.graphicClips[g].displayName : "Graphic"
      return ("wand.and.stars", BlockLanes.graphicColor, name, "Graphic: \(name)", nil, false, false, false)
    case .drawn(.effect(let e)):        // (Arrange layers' chips name an effect by its id: this is never one, but drawn as one)
      return look(.effect(c.creatorEffects.indices.contains(e) ? c.creatorEffects[e].id : ""), overlaysShown: overlaysShown)
    case .effect(let id):
      let name = c.creatorEffects.first { $0.id == id }.map { TimelineEditorModel.effectName($0).name } ?? "Effect"
      return ("sparkles", Color(red: 0.5, green: 0.3, blue: 0.8), name, "Effect: \(name)", nil, false, false, false)
    case .filter(let id):
      let name = c.filterBlocks.first { $0.id == id }?.name ?? "Filter"
      return ("camera.filters", Color(red: 0.2, green: 0.55, blue: 0.5), name, "Filter: \(name)", nil, false, false, false)
    }
  }

  @ViewBuilder private func chip(_ r: LayerRef, place: Int, chips: [LayerRef], all: [LayerRef], overlaysShown: Int) -> some View {
    let l = look(r, overlaysShown: overlaysShown), selected = model.selectedLayer == r, held = dragging?.ref == r
    ZStack(alignment: l.isText || l.isOverlay ? .topLeading : .bottomLeading) {
      Group {
        if let p = l.picture {
          Image(uiImage: p).resizable().scaledToFill()
            .frame(width: Self.chip, height: Self.chip)
            .clipped()
            .background { if l.isPhotoOverlay { LayerAlphaBacking() } }
        } else {
          l.color.frame(width: Self.chip, height: Self.chip)
        }
      }
      if l.isText {
        VStack(alignment: .leading, spacing: 2) {
          Text("Text").font(.system(size: 8, weight: .semibold)).foregroundStyle(.white)
            .padding(.horizontal, 4).padding(.vertical, 1)
            .background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 3))
          Text(l.word).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(.white)
            .lineLimit(2).truncationMode(.tail)
        }
        .padding(4)
      } else if l.isOverlay {
        Text(l.word).font(.system(size: 9, weight: .semibold)).lineLimit(1)
          .foregroundStyle(.white)
          .padding(.horizontal, 4).padding(.vertical, 2)
          .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 4))
          .padding(4)
      } else {
        HStack(spacing: 3) {
          Image(systemName: l.icon).font(.system(size: 8, weight: .semibold))
          Text(l.word).font(.system(size: 9, weight: .semibold)).lineLimit(1)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 4).padding(.vertical, 2)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 4))
        .padding(3)
      }
    }
    .frame(width: Self.chip, height: Self.chip)
    .clipShape(RoundedRectangle(cornerRadius: 8))
    .overlay {
      RoundedRectangle(cornerRadius: 8)
        .strokeBorder(selected ? .white : VA.text.opacity(0.18), lineWidth: selected ? 2 : 1)
    }
    .opacity(held ? 0.7 : 1)
    .offset(x: held ? dragging?.by ?? 0 : 0)
    .zIndex(held ? 1 : 0)
    .contentShape(Rectangle())
    .onTapGesture { model.selectLayer(r) }
    .gesture(
      LongPressGesture(minimumDuration: 0.25).sequenced(before: DragGesture(minimumDistance: 0))
        .updating($dragging) { v, held, _ in if case .second(true, let drag) = v { held = (r, drag?.translation.width ?? 0) } }
        .onEnded { v in
          guard case .second(true, let drag?) = v else { return }
          let to = min(chips.count - 1, max(0, place + Int((drag.translation.width / (Self.chip + Self.gap)).rounded())))
          guard to != place else { return }
          var next = chips
          next.insert(next.remove(at: place), at: to)
          model.reorderLayers(r, frontFirst: next)
        }
    )
    .accessibilityElement()
    .accessibilityLabel(l.label)
    .accessibilityValue(place == 0 ? "in front" : place == chips.count - 1 ? "at the back" : "layer \(place + 1) of \(chips.count)")
    .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    .accessibilityIdentifier("timeline.layer.\(place)")
    .accessibilityAction(named: "Move forward") { step(place, by: -1, chips: chips, all: all) }
    .accessibilityAction(named: "Move back") { step(place, by: 1, chips: chips, all: all) }
  }

  private func step(_ place: Int, by: Int, chips: [LayerRef], all: [LayerRef]) {
    let to = place + by
    guard chips.indices.contains(to) else { return }
    var next = chips
    next.swapAt(place, to)
    model.reorderLayers(chips[place], frontFirst: next)
  }
}

/// Subtle neutral checkerboard behind photo overlay chips in `Arrange layers` so both dark semi-transparent PNGs
/// (drop shadows, vignettes) and bright transparent PNGs (white logos, line art) read cleanly against `VA.card`.
struct LayerAlphaBacking: View {
  var body: some View {
    Canvas { c, size in
      let s: CGFloat = 6
      c.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(white: 0.22)))
      for y in stride(from: 0, to: size.height, by: s) {
        for x in stride(from: 0, to: size.width, by: s) where (Int(x / s) + Int(y / s)) % 2 == 1 {
          c.fill(Path(CGRect(x: x, y: y, width: s, height: s)), with: .color(.white.opacity(0.08)))
        }
      }
    }
  }
}
