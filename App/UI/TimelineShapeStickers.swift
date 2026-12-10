// Stickers › Shapes: plain shapes drawn in code, the first collection in the sticker panel's strip on the timeline. A
// square, a rounded square, a circle, a triangle, a line and an arrow, filled or outlined, in the colour picked on the
// shelf's colour row (white at first): a tap adds one at the playhead, as a sticker; a colour picked while a shape is
// selected recolours it (one undo step). Drawn here with the same path the render draws (ShapeStickers.swift), so the
// preview is the saved video.
import SwiftUI
import VideoAgentCore

/// A shape, drawn to fill the frame it's given.
struct ShapeStickerView: View {
  let shape: EditDocument.StickerShape
  var body: some View {
    Canvas { ctx, size in
      let path = Path(ShapeSticker.path(shape, w: size.width, h: size.height))
      let color = Color(css: shape.color ?? "#ffffff") ?? .white
      if shape.outline == true && ShapeSticker.outlines(shape.kind) {
        ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: ShapeSticker.lineWidth(shape.kind, w: size.width, h: size.height), lineJoin: .miter, miterLimit: 10))
      } else {
        ctx.fill(path, with: .color(color))
      }
    }
  }
}

/// What the timeline gives the sticker panel for its Shapes shelf.
struct ShapeShelf {
  /// A shape tapped: on the video at the playhead.
  let add: (EditDocument.StickerShape) -> Void
  /// The selected sticker's shape, when it's one (its tile is outlined, and a colour picked recolours it).
  let selected: () -> EditDocument.StickerShape?
  let recolor: (String) -> Void
  /// Its tiles, when they're not the timeline's (the cover's add a star and a burst), and its identifiers' start.
  var tiles: [EditDocument.StickerShape]? = nil
  var idPrefix = "timeline.shape"
}

/// The shelf: its colour row, then the shapes four across (the filled ones, then the outlined).
struct ShapeShelfView: View {
  let shelf: ShapeShelf
  @AppStorage("stickers.shapeColor") private var color = "#ffffff"

  /// Every tile: each kind filled, then each that has one outlined.
  static let tiles: [EditDocument.StickerShape] = ShapeSticker.kinds.map { EditDocument.StickerShape(kind: $0) }
    + ShapeSticker.kinds.filter(ShapeSticker.outlines).map { EditDocument.StickerShape(kind: $0, outline: true) }

  var body: some View {
    let on = shelf.selected()
    VStack(spacing: 8) {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 8) {
          ColorPicker("Any colour", selection: Binding(get: { Color(css: on.map { $0.color ?? "#ffffff" } ?? color) ?? .white }, set: { c in
            if let hex = UIColor(c).hexString { pick(hex) }
          }), supportsOpacity: false)
          .labelsHidden()
          .frame(width: 34, height: 34)
          .accessibilityIdentifier(shelf.idPrefix + "ColorWheel")
          Rectangle().fill(VA.line).frame(width: 1, height: 26)
          ForEach(TextColorRow.swatches, id: \.self) { hex in
            let lit = (on.map { $0.color ?? "#ffffff" } ?? color).lowercased() == hex
            Button { pick(hex) } label: {
              Circle().fill(Color(css: hex) ?? .white).frame(width: 32, height: 32)
                .overlay(Circle().strokeBorder(lit ? VA.text : VA.line, lineWidth: lit ? 2.5 : 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(hex)
            .accessibilityAddTraits(lit ? .isSelected : [])
            .accessibilityIdentifier(shelf.idPrefix + "Color." + hex.dropFirst())
          }
        }
        .padding(.horizontal, 12).padding(.vertical, 2)
      }
      ScrollView {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
          ForEach(shelf.tiles ?? Self.tiles, id: \.self) { t in tile(t, lit: on.map { $0.kind == t.kind && ($0.outline == true) == (t.outline == true) } ?? false) }
        }
        .padding(.horizontal, 12)
      }
    }
  }

  private func tile(_ s: EditDocument.StickerShape, lit: Bool) -> some View {
    let aspect = ShapeSticker.aspect(s.kind)
    var shown = s
    shown.color = color
    return Button { shelf.add(shown) } label: {
      ZStack {
        RoundedRectangle(cornerRadius: 8).fill(VA.card)
        ShapeStickerView(shape: shown).aspectRatio(aspect, contentMode: .fit).padding(aspect > 1 ? 10 : 16)
      }
      .aspectRatio(1, contentMode: .fit)
      .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(lit ? VA.text : .clear, lineWidth: 1.5))
    }
    .buttonStyle(.plain)
    .accessibilityLabel(ShapeSticker.name(s.kind) + (s.outline == true ? ", outline" : ""))
    .accessibilityAddTraits(lit ? .isSelected : [])
    .accessibilityIdentifier("\(shelf.idPrefix).\(s.kind)\(s.outline == true ? ".outline" : "")")
  }

  /// A colour: the next shapes', and the selected shape's.
  private func pick(_ hex: String) {
    color = hex
    if shelf.selected() != nil { shelf.recolor(hex) }
  }
}
