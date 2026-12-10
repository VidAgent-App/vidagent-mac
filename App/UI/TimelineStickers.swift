// Stickers on the video: from Text's menu the same panel the cover uses; a tap adds the sticker at the playhead for 3 s,
// small in the middle, selected, on a lane, with the cover's box, and the panel stays open, as on the cover. One timed
// overlay item (a cover layer's fields plus from and to), saved in the edit and drawn in the render, that Draw and your
// own pictures reuse. The strip's first chip makes one from a picture of your own, kept in the project's media, with
// Remove BG.
import SwiftUI
import VideoAgentCore

/// The stickers on screen at the playhead, over the preview (or, `box`, the selected one's box over the preview's edges).
struct TimelineOverlays: View {
  let model: TimelineEditorModel
  var box = false
  /// These alone (where Arrange layers put them among the overlay clips and texts: TimelineDrawnLayers); nil for all.
  var only: Set<Int>? = nil

  var body: some View {
    GeometryReader { g in
      ZStack(alignment: .topLeading) {
        if box { selectedBox(in: g.size) } else {
          let needsRowCheck = !model.cut.overlays.isEmpty && (!model.hiddenRows.isEmpty || !model.hiddenLanes.isEmpty)
          let sRows = needsRowCheck ? model.cut.overlayRows : []
          ForEach(model.cut.overlays.indices.filter { j in
            (only?.contains(j) ?? true)
              && model.cut.overlays[j].from <= model.time && model.time < model.cut.overlays[j].to
              && !(needsRowCheck && sRows.indices.contains(j) && model.isRowHidden(.sticker, row: min(sRows[j], DesktopTrackLayout.maxCompactRows - 1)))
          }, id: \.self) { j in
            item(j, in: g.size)
          }
        }
      }
    }
    .coordinateSpace(.named(LayerCanvas.space))
  }

  private func item(_ j: Int, in canvas: CGSize) -> some View {
    let o = model.cut.stickerShown(j, at: model.time) ?? model.cut.overlays[j], selected = model.selectedOverlay == j, id = TimelineEditorModel.overlayID(j), w = o.size * canvas.width
    // its In, Out and Loop at the playhead, as the render draws them (none: as stickers always were)
    let aspect = o.aspect ?? model.overlayAspect(o.image)
    let frameAspect = canvas.width > 0 ? Double(canvas.height / canvas.width) : 16.0 / 9.0
    let f = o.enter == nil && o.exit == nil && o.loop == nil ? TextFrame.still
      : StickerAnimations.frame(enter: o.enter, exit: o.exit, loop: o.loop, from: o.from, to: o.to, at: model.time,
                                x: o.x, y: o.y, size: o.size, aspect: aspect, frameAspect: frameAspect) ?? .still
    return Group {
      // a plain shape, drawn with the render's path (ShapeStickers.swift)
      if let shape = o.shape { ShapeStickerView(shape: shape) }
      // a drawing drawing itself on: the strokes so far, as the render draws them
      else if let strokes = o.strokes {
        DrawingImage(strokes: f.drawn.map { DrawPainter.drawnSoFar(strokes, share: $0, reversed: f.drawnReversed, aspect: o.aspect ?? 1) } ?? strokes,
                     aspect: o.aspect ?? 1, keep: f.drawn == nil)
      }
      else { StickerImage(address: model.overlayAddress(o.image), cutout: o.cutout == true) { model.noteOverlaySize(o.image, $0) } }
    }
      .frame(width: w, height: w / (o.aspect ?? model.overlayAspect(o.image)))
      .scaleEffect(x: o.flipX == true ? -1 : 1, y: o.flipY == true ? -1 : 1)
      // a wipe shows it left to right as it's seen, mirrored or not (as the render crops it)
      .mask(alignment: .leading) { GeometryReader { g in Rectangle().frame(width: g.size.width * f.reveal) } }
      .contentShape(Rectangle())
      .scaleEffect(f.scale)
      .blur(radius: f.blur * canvas.width)
      .rotationEffect(.degrees((o.rotate ?? 0) + f.rotate))
      // (drawn into the picture behind an effect placed in front of it: its view kept, all but unseen, to tap and move)
      .opacity(model.drawnBehindEffect?.stickers.contains(j) == true ? 0.001 : (o.opacity ?? 1) * f.opacity)
      .position(x: (o.x + f.dx) * canvas.width, y: o.y * canvas.height + f.dy * canvas.width)
      .onTapGesture {
        guard !model.shouldIgnoreLayerTap() else { return }
        model.pause()
        model.selectedOverlay = selected ? nil : j
      }
      .modifier(LayerFingers(editor: model, id: id, canvas: canvas, on: selected && !model.isRowLocked(.sticker, row: model.clampedRow(.sticker, index: j))))
      .accessibilityElement()
      .accessibilityLabel("Sticker on screen")
      .accessibilityValue(describe(o))
      .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
      .accessibilityIdentifier("timeline.overlayOnScreen.\(j)")
  }

  private func describe(_ o: TimelineCut.OverlayItem) -> String {
    var parts = ["at \(Int((o.x * 100).rounded()))% \(Int((o.y * 100).rounded()))%", "size \(Int((o.size * 100).rounded()))"]
    if let s = o.shape { parts.insert("\(ShapeSticker.name(s.kind).lowercased())\(s.outline == true ? " outline" : "") \(s.color ?? "#ffffff")", at: 0) }
    if let r = o.rotate { parts.append("turned \(Int(r.rounded()))°") }
    if o.flipX == true { parts.append("mirrored") }
    if let v = o.opacity { parts.append("opacity \(Int((v * 100).rounded()))%") }
    if let m = o.enter { parts.append("in \(m.kind) \(String(format: "%.1f", m.dur ?? 0))s") }
    if let m = o.exit { parts.append("out \(m.kind) \(String(format: "%.1f", m.dur ?? 0))s") }
    if let m = o.loop { parts.append("loop \(m.kind) \(String(format: "%.1f", m.dur ?? 0))s") }
    if let h = o.strokes?.compactMap(\.hardness).min() { parts.append("hardness \(Int(h.rounded()))") }   // a drawing's softest stroke
    return parts.joined(separator: ", ")
  }

  @ViewBuilder private func selectedBox(in canvas: CGSize) -> some View {
    if let j = model.selectedOverlay, model.cut.overlays.indices.contains(j), !model.playing,
       model.cut.overlays[j].from <= model.time, model.time < model.cut.overlays[j].to {
      let row = model.clampedRow(.sticker, index: j)
      if !model.isRowHidden(.sticker, row: row) {
        let locked = model.isRowLocked(.sticker, row: row)
        let o = model.cut.stickerShown(j, at: model.time) ?? model.cut.overlays[j], w = o.size * canvas.width
        LayerBox(editor: model, id: TimelineEditorModel.overlayID(j), center: CGPoint(x: o.x * canvas.width, y: o.y * canvas.height), turn: o.rotate ?? 0,
                 size: CGSize(width: w, height: w / (o.aspect ?? model.overlayAspect(o.image))), canvas: canvas, idPrefix: "timeline.overlayBox.",
                 topLeft: LayerBox.Corner(icon: "xmark", label: "Delete", id: "delete") { model.deleteOverlay() },
                 bottomLeft: LayerBox.Corner(icon: "arrow.left.and.right.righttriangle.left.righttriangle.right", label: "Mirror", id: "mirror") { model.flipOverlay() },
                 buttons: !locked)
      }
    }
  }
}

/// A sticker's whole picture, for the preview (kept once it's been fetched for the render).
private struct StickerImage: View {
  let address: String
  var cutout = false
  /// Its size once it's here: a sticker's width is what's saved, its height follows the picture, as in the render.
  let loaded: (CGSize) -> Void
  @State private var image: UIImage?

  var body: some View {
    ZStack { if let image { Image(uiImage: image).resizable().scaledToFit() } }
      .task(id: address + (cutout ? "|cut" : "")) {
        var got = cutout ? await StickerThumb.cutout(address) : nil
        if got == nil { got = await StickerThumb.loadKept(address) }
        image = got
        if let got { loaded(got.size) }
      }
  }
}
