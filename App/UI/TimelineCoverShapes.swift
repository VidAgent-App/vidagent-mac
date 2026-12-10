// The cover's Shapes: the Stickers tab's Shapes chip, first in its strip, opens the timeline's shelf
// (TimelineShapeStickers) with a star and a burst added: a tile adds the shape in the middle of the cover, on top and
// selected, filled in the shelf's colour or (the outlined tiles) only its outline. It moves, sizes, turns and goes
// forward or back like the cover's stickers (its box, its gestures, Layers). Its pencil opens its tools in the panel's
// place: Fill (on or off, its colour), Outline (its colour and width, off at 0), Width and Height (its box, apart from
// each other), Fit frame (its box the frame's, in the middle, unturned: with Fill off and an outline, a border round the
// cover), Opacity, Horizontal, Vertical, Duplicate and Delete. Each change is one step of the cover's undo. Drawn by
// CoverPainter.shape, on the canvas and in the saved cover.
import SwiftUI
import VideoAgentCore

extension CoverEditorModel {
  /// The Shapes shelf's tiles: each of the cover's shapes filled, then each that has one outlined.
  static let shapeTiles: [EditDocument.StickerShape] = Cover.shapes.map { EditDocument.StickerShape(kind: $0) }
    + Cover.shapes.filter(ShapeSticker.outlines).map { EditDocument.StickerShape(kind: $0, outline: true) }

  /// A Shapes tile tapped: the shape in the middle of the cover, on top and selected (one step).
  func addShape(_ s: EditDocument.StickerShape) {
    guard Cover.shapes.contains(s.kind) else { return }
    endTyping()
    let l = Cover.Layer.shape(s.kind, color: s.color, outline: s.outline == true && ShapeSticker.outlines(s.kind))
    change("Add shape") { $0.layers.append(l) }
    selected = l.id
  }

  /// The selected shape as the shelf's tile it matches (outlined when it has no fill), lit there; nil for anything else.
  var selectedShapeTile: EditDocument.StickerShape? {
    guard let l = selectedLayer, l.kind == .shape, let kind = l.shape else { return nil }
    return l.filled == false ? EditDocument.StickerShape(kind: kind, outline: true, color: l.stroke)
                             : EditDocument.StickerShape(kind: kind, color: l.color)
  }

  /// A colour picked on the shelf while a shape is selected: its fill's, or its outline's when it has no fill (one step).
  func recolorShape(_ hex: String) {
    guard let l = selectedLayer, l.kind == .shape else { return }
    if l.filled == false { setShapeStroke(l.id, hex) } else { setShapeFill(l.id, hex) }
  }

  /// One step on shape `id`.
  func changeShape(_ id: String, _ name: String, _ f: @escaping (inout Cover.Layer) -> Void) {
    endTyping()
    change(name) { c in if let i = c.layers.firstIndex(where: { $0.id == id && $0.kind == .shape }) { f(&c.layers[i]) } }
  }

  /// Fill on or off; off with no outline, it gets one in the fill's colour (a shape with neither would vanish).
  func setShapeFilled(_ id: String, _ on: Bool) {
    changeShape(id, "Fill") { l in
      l.filled = on ? nil : false
      if !on, (l.strokeWidth ?? 0) <= 0 { l.stroke = l.color ?? "#ffffff"; l.strokeWidth = Cover.shapeStroke }
    }
  }
  /// The fill's colour ("#rrggbb"; white is none), and the fill on.
  func setShapeFill(_ id: String, _ hex: String) {
    guard Graphics.color(hex: hex) != nil else { return }
    changeShape(id, "Fill") { $0.filled = nil; $0.color = hex.lowercased() == "#ffffff" ? nil : hex.lowercased() }
  }
  /// The outline's colour; an outline that was off comes on at the usual width.
  func setShapeStroke(_ id: String, _ hex: String) {
    guard Graphics.color(hex: hex) != nil else { return }
    changeShape(id, "Outline") { l in
      l.stroke = hex.lowercased()
      if (l.strokeWidth ?? 0) <= 0 { l.strokeWidth = Cover.shapeStroke }
    }
  }
  /// The outline off (with Fill off too, the fill comes back on: a shape with neither would vanish).
  func removeShapeStroke(_ id: String) {
    changeShape(id, "Outline") { l in
      l.strokeWidth = nil
      if l.filled == false { l.filled = nil }
    }
  }

  /// Outline width while its slider moves (a share of the frame's width; the slider's gesture makes the undo step): at
  /// none the outline is off. With Fill off it goes no thinner than the thinnest outline, so the shape never has neither
  /// and vanishes.
  func setShapeStrokeWidth(_ id: String, _ w: Double) {
    place(id) { l in
      let width = l.filled == false ? max(Self.thinnestOutline, w) : w
      l.strokeWidth = width <= 0.0005 ? nil : (width * 1000).rounded() / 1000
    }
  }
  /// The thinnest outline a shape with no fill keeps (1 on Outline width's scale).
  static let thinnestOutline = 0.001

  /// Fit frame: the shape's box the frame's, in the middle and unturned (one step).
  func fitShapeToFrame(_ id: String) {
    let frame = editor.frameSize
    changeShape(id, "Fit frame") { l in
      l.x = 0.5; l.y = 0.5; l.rotate = nil
      l.setShapeBox(width: 1, height: 1, frame: frame)
    }
  }
}

/// A selected shape's tools, in the panel's place (its pencil's).
struct CoverShapeTools: View {
  let model: CoverEditorModel
  /// The edit's frame, in pixels (its Width and Height are shares of it).
  let frame: CGSize

  var body: some View {
    if let l = model.selectedLayer, l.kind == .shape {
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
              tool("Fill", "paintbrush.fill", on: l.filled != false) { model.setShapeFilled(l.id, l.filled == false) }
              tool("Fit frame", "rectangle.dashed") { model.fitShapeToFrame(l.id) }
              tool("Opacity", "drop", on: model.opacityOpen, closes: false) { model.opacityOpen.toggle() }
              tool("Horizontal", "arrow.left.and.right.righttriangle.left.righttriangle.right") { model.flip(l.id) }
              tool("Vertical", "arrow.up.and.down.righttriangle.up.righttriangle.down") { model.flip(l.id, vertical: true) }
              tool("Duplicate", "plus.square.on.square") { model.duplicateLayer(l.id) }
              tool("Delete", "trash") { model.deleteLayer(l.id) }
            }
            .padding(.horizontal, 8)
          }
          if model.opacityOpen { CoverOpacityRuler(model: model, id: l.id, opacity: l.opacity ?? 1).padding(.horizontal, 16) }
          colours("Fill", current: l.filled == false ? nil : l.color ?? "#ffffff", id: "fill",
                  off: l.filled == false ? nil : { model.setShapeFilled(l.id, false) }) { model.setShapeFill(l.id, $0) }
          colours("Outline", current: (l.strokeWidth ?? 0) > 0 ? l.stroke ?? "#000000" : nil, id: "stroke",
                  off: (l.strokeWidth ?? 0) > 0 ? { model.removeShapeStroke(l.id) } : nil) { model.setShapeStroke(l.id, $0) }
          slider("Outline width", value: l.strokeWidth ?? 0, in: (l.filled == false ? CoverEditorModel.thinnestOutline : 0)...0.1, id: "strokeWidth",
                 shown: { "\(Int(($0 * 1000).rounded()))" }) { w in model.setShapeStrokeWidth(l.id, w) }
          slider("Width", value: l.size, in: 0.02...1.5, id: "width", shown: { "\(Int(($0 * 100).rounded()))%" }) { w in
            let h = l.shapeHeight(frame: frame)
            model.place(l.id) { $0.setShapeBox(width: w, height: h, frame: frame) }
          }
          slider("Height", value: l.shapeHeight(frame: frame), in: 0.02...1.5, id: "height", shown: { "\(Int(($0 * 100).rounded()))%" }) { h in
            let w = l.size
            model.place(l.id) { $0.setShapeBox(width: w, height: h, frame: frame) }
          }
        }
        .padding(.top, 14).padding(.bottom, 10)
      }
    }
  }

  /// A tool, as the sticker's and photo's (CoverPhotoTools); tapping one closes Opacity's ruler, keeping its value.
  private func tool(_ name: String, _ icon: String, on: Bool = false, closes: Bool = true, action: @escaping () -> Void) -> some View {
    Button { if closes { model.opacityOpen = false }; action() } label: {
      VStack(spacing: 6) {
        Image(systemName: icon).font(.system(size: 17)).frame(width: 44, height: 44)
          .background(Color(white: 0.15), in: Circle())
        Text(name).font(.caption2).lineLimit(1)
      }
      .foregroundStyle(on ? VA.gold : VA.text)
      .frame(width: 74)
      .contentShape(Rectangle())
      .accessibilityHidden(true)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(name)
    .accessibilityAddTraits(on ? .isSelected : [])
    .accessibilityIdentifier("cover.shapeTool." + name.replacingOccurrences(of: " ", with: ""))
  }

  /// A colour row: its name, None (when there's one to turn off), any colour, and the swatches; the one now lit.
  private func colours(_ name: String, current: String?, id: String, off: (() -> Void)?, pick: @escaping (String) -> Void) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(name).font(.caption.weight(.semibold)).foregroundStyle(VA.dim).padding(.horizontal, 16)
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 8) {
          Button { off?() } label: {
            Image(systemName: "nosign").font(.system(size: 16)).foregroundStyle(current == nil ? VA.text : VA.dim)
              .frame(width: 32, height: 32)
              .overlay(Circle().strokeBorder(current == nil ? VA.text : VA.line, lineWidth: current == nil ? 2.5 : 1))
          }
          .buttonStyle(.plain)
          .accessibilityLabel("No \(name.lowercased())")
          .accessibilityAddTraits(current == nil ? .isSelected : [])
          .accessibilityIdentifier("cover.shape.\(id).none")
          ColorPicker("Any colour", selection: Binding(get: { Color(css: current ?? "#ffffff") ?? .white }, set: { c in
            if let hex = UIColor(c).hexString { pick(hex) }
          }), supportsOpacity: false)
          .labelsHidden()
          .frame(width: 34, height: 34)
          .accessibilityIdentifier("cover.shape.\(id).wheel")
          ForEach(TextColorRow.swatches, id: \.self) { hex in
            let lit = current?.lowercased() == hex
            Button { pick(hex) } label: {
              Circle().fill(Color(css: hex) ?? .white).frame(width: 32, height: 32)
                .overlay(Circle().strokeBorder(lit ? VA.text : VA.line, lineWidth: lit ? 2.5 : 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(hex)
            .accessibilityAddTraits(lit ? .isSelected : [])
            .accessibilityIdentifier("cover.shape.\(id)." + hex.dropFirst())
          }
        }
        .padding(.horizontal, 16).padding(.vertical, 2)
      }
    }
  }

  /// A slider, live as it slides and one step when it's let go.
  private func slider(_ name: String, value: Double, in range: ClosedRange<Double>, id: String, shown: @escaping (Double) -> String,
                      set: @escaping (Double) -> Void) -> some View {
    HStack(spacing: 10) {
      Text(name).font(.caption.weight(.semibold)).foregroundStyle(VA.dim).frame(width: 92, alignment: .leading)
      Slider(value: Binding(get: { min(range.upperBound, max(range.lowerBound, value)) }, set: set), in: range, onEditingChanged: { editing in
        if editing { model.beginGesture() } else { model.endGesture(name) }
      })
      .tint(VA.gold)
      .accessibilityLabel(name)
      .accessibilityValue(shown(value))
      .accessibilityIdentifier("cover.shape.\(id)")
      Text(shown(value)).font(.caption.monospacedDigit()).foregroundStyle(VA.text).frame(width: 44, alignment: .trailing)
    }
    .padding(.horizontal, 16)
  }
}
