// A clip's or photo's Mask: its tool near the end of the clip's row; a panel of round tiles (None, the shapes, Text with
// its words and font, Pen with its point tools) with Invert and ✓; a picked tile shows a sliders icon, and tapping it
// again opens the numbers (Position's X and Y axis, Rotate, Size's length and width, Feather
// 0–100, Round corners 0–100, a ⌄ to close and Reset). On the preview: the shape's thin gold outline, a gold ring in its
// middle (drag anywhere to move it), a white double chevron under it for the feather, ↕ and ↔ to stretch a circle or a
// rectangle and a corner handle for the rectangle's round corners; two fingers turn it (its angle over the picture) and
// pinch it. Each change is one undo step. Free, on the device (ShapeMasks draws it in the preview and the render).
import SwiftUI
import VideoAgentCore

struct MaskPanel: View {
  let model: TimelineEditorModel
  @Binding var numbers: Bool
  let done: () -> Void
  @State private var tab = ShapeMasks.Tab.position
  /// Text's words as they're typed (set on the mask when typing ends: one undo step), and the mask they're for (the
  /// clip or overlay selected when typing began: set on no other).
  @State private var words = ""
  @State private var typingOn: String?
  @FocusState private var typing: Bool
  private var selectionKey: String { "\(model.selectedClipOverlay.map { "o\($0)" } ?? "")|\(model.selected.map { "p\($0)" } ?? "")" }

  private var mask: EditDocument.ShapeMask? { model.selectedMask }
  private var kind: ShapeMasks.Kind? { ShapeMasks.kind(mask) }
  private var inverted: Bool { ShapeMasks.geometry(mask, aspect: model.selectedPictureAspect)?.invert == true }

  var body: some View {
    VStack(spacing: 0) {
      if numbers, let mask, let g = ShapeMasks.geometry(mask, aspect: model.selectedPictureAspect) { numbersPanel(g.kind, mask, g) } else { tiles }
    }
    .background(VA.card)
  }


  private var wordsRow: some View {
    HStack(spacing: 8) {
      TextField("Words", text: $words)
        .font(.subheadline).foregroundStyle(VA.text)
        .padding(.horizontal, 10).frame(height: 36)
        .background(VA.bg, in: RoundedRectangle(cornerRadius: 8))
        .focused($typing).onSubmit { setWords() }
        .accessibilityIdentifier("timeline.mask.text")
      Menu {
        ForEach(Graphics.textFonts, id: \.name) { f in
          Button(f.name) { setShape("Mask font") { $0.font = f.name == Graphics.textFonts[0].name ? nil : f.name } }
        }
      } label: {
        HStack(spacing: 4) {
          Text(mask?.font ?? Graphics.textFonts[0].name).font(.footnote).lineLimit(1)
          Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
        }
        .foregroundStyle(VA.text).padding(.horizontal, 10).frame(height: 36)
        .background(VA.bg, in: RoundedRectangle(cornerRadius: 8))
      }
      .accessibilityLabel("Font")
      .accessibilityIdentifier("timeline.mask.font")
    }
    .padding(.horizontal, 12).padding(.top, 10)
    .onAppear { words = mask?.text ?? ShapeMasks.firstText }
    .onDisappear { setWords() }
    .onChange(of: typing) { _, now in if now { typingOn = selectionKey } else { setWords() } }
    // (another clip picked while typing: what was typed goes, the new one's words show, so nothing is set on it)
    .onChange(of: selectionKey) { _, _ in words = mask?.text ?? ShapeMasks.firstText; typingOn = nil; typing = false }
    .onChange(of: mask?.text) { _, now in if !typing { words = now ?? ShapeMasks.firstText } }
  }

  /// The words typed set on the mask, when they've changed.
  private func setWords() {
    let now = words.trimmingCharacters(in: .whitespacesAndNewlines)
    // (only on the mask they were typed for)
    guard !now.isEmpty, now != mask?.text, typingOn == nil || typingOn == selectionKey else { return }
    setShape("Mask text") { $0.text = now }
  }

  /// Text's words or font changed, one undo step.
  private func setShape(_ name: String, _ f: (inout EditDocument.ShapeMask) -> Void) {
    guard var m = mask, kind == .text else { return }
    f(&m)
    model.setMask(ShapeMasks.tidy(m) ?? m, name: name)
  }


  @ViewBuilder private var penRow: some View {
    if let m = mask, kind == .pen {
      let pts = m.points ?? []
      let isOpen = m.closed == false
      HStack(spacing: 10) {
        Text(isOpen
             ? (pts.isEmpty ? "Click the picture to add points" : "\(pts.count) point\(pts.count == 1 ? "" : "s") · \(pts.count >= 3 ? "Click the 1st point or Close" : "Add \(3 - pts.count) more")")
             : "Closed (\(pts.count) points) · Drag points")
          .font(.caption)
          .foregroundStyle(VA.dim)
          .lineLimit(1)
        Spacer(minLength: 4)
        Button {
          model.setMask(ShapeMasks.undonePenPoint(m), name: "Undo mask point")
        } label: {
          Image(systemName: "arrow.uturn.backward").font(.system(size: 13, weight: .semibold)).foregroundStyle(pts.isEmpty ? VA.dim : VA.text)
            .frame(width: 32, height: 32).background(VA.bg, in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .disabled(pts.isEmpty)
        .accessibilityLabel("Undo point")
        .accessibilityIdentifier("timeline.mask.penUndo")

        if isOpen {
          Button {
            model.setMask(ShapeMasks.closedPen(m), name: "Close mask")
          } label: {
            Text("Close").font(.caption.weight(.semibold))
              .foregroundStyle(pts.count >= 3 ? .black : VA.dim)
              .padding(.horizontal, 10).frame(height: 32)
              .background(pts.count >= 3 ? VA.gold : VA.bg, in: RoundedRectangle(cornerRadius: 7))
          }
          .buttonStyle(.plain)
          .disabled(pts.count < 3)
          .accessibilityIdentifier("timeline.mask.penClose")
        } else {
          Button {
            var cleared = ShapeMasks.made(.pen, aspect: model.selectedPictureAspect)
            cleared.invert = m.invert
            cleared.feather = m.feather
            cleared.expand = m.expand
            model.setMask(cleared, name: "Clear mask points")
          } label: {
            Text("Redraw").font(.caption.weight(.semibold)).foregroundStyle(VA.text)
              .padding(.horizontal, 10).frame(height: 32)
              .background(VA.bg, in: RoundedRectangle(cornerRadius: 7))
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("timeline.mask.penClear")
        }
      }
      .padding(.horizontal, 12).padding(.top, 10)
    }
  }

  // MARK: the shapes

  private var tiles: some View {
    VStack(spacing: 0) {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(alignment: .top, spacing: 14) {
          tile(nil)
          ForEach(ShapeMasks.Kind.tiles(showing: kind), id: \.self) { tile($0) }
        }
        .padding(.horizontal, 12).padding(.top, 14)
      }
      if kind == .text { wordsRow }
      if kind == .pen { penRow }
      if let m = mask, let g = ShapeMasks.geometry(m, aspect: model.selectedPictureAspect), kind != .text, kind != .pen {
        let aspect = model.selectedPictureAspect
        VStack(spacing: 2) {
          HStack(spacing: 8) {
            Text("Feather").font(.caption2.weight(.medium)).foregroundStyle(VA.dim).frame(width: 48, alignment: .leading)
            MaskSlider(name: "Feather", id: "inlineFeather", value: g.feather, compact: true) { v, editing in
              model.setMask(ShapeMasks.with(m, aspect: aspect) { $0.feather = v }, name: "Feather mask", editing: editing)
            }
          }
          if kind == .rectangle {
            HStack(spacing: 8) {
              Text("Corners").font(.caption2.weight(.medium)).foregroundStyle(VA.dim).frame(width: 48, alignment: .leading)
              MaskSlider(name: "Round corners", id: "inlineCorners", value: g.corners, compact: true) { v, editing in
                model.setMask(ShapeMasks.with(m, aspect: aspect) { $0.corners = v }, name: "Round corners", editing: editing)
              }
            }
          }
        }
        .padding(.horizontal, 12).padding(.top, 6)
      }
      Spacer(minLength: 0)
      ZStack {
        Text("Mask").font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
        HStack {
          Button {
            guard let m = mask else { return }
            model.setMask(ShapeMasks.with(m, aspect: model.selectedPictureAspect) { $0.invert.toggle() }, name: "Reverse mask")
          } label: {
            HStack(spacing: 5) {
              Image(systemName: "rectangle.lefthalf.inset.filled").font(.system(size: 14))
              Text("Invert").font(.footnote)
            }
            .foregroundStyle(mask == nil ? VA.dim : inverted ? VA.gold : VA.text)
            .frame(minHeight: 44)
          }
          .buttonStyle(.plain)
          .disabled(mask == nil)
          .accessibilityAddTraits(inverted ? .isSelected : [])
          .accessibilityValue(inverted ? "On" : "Off")
          .accessibilityIdentifier("timeline.mask.invert")
          Spacer()
          Button { setWords(); done() } label: {
            Image(systemName: "checkmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(VA.text).frame(width: 44, height: 44)
          }
          .accessibilityLabel("Done")
          .accessibilityIdentifier("timeline.maskDone")
        }
      }
      .padding(.horizontal, 12).padding(.bottom, 4)
    }
  }

  private func tile(_ k: ShapeMasks.Kind?) -> some View {
    let on = kind == k
    let title = k?.title ?? "None"
    return Button {
      if let k {
        if on { tab = k.tabs.contains(tab) ? tab : (k.tabs.first ?? .position); numbers = true }
        else { model.setMask(ShapeMasks.made(k, aspect: model.selectedPictureAspect, from: mask), name: "Mask: " + title) }
      } else if mask != nil {
        model.setMask(nil, name: "Mask: None")
      }
    } label: {
      VStack(spacing: 5) {
        ZStack {
          RoundedRectangle(cornerRadius: 12).fill(VA.bg)
          if on && k != nil {
            Image(systemName: "slider.horizontal.3").font(.system(size: 20)).foregroundStyle(VA.text)   // tap again: the numbers
          } else {
            MaskTileIcon(kind: k).stroke(VA.text, lineWidth: 1.4).frame(width: 26, height: 26)
          }
        }
        .frame(width: 52, height: 52)
        .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(on ? VA.text : .clear, lineWidth: 2).padding(-3) }
        Text(title).font(.caption2).foregroundStyle(on ? VA.text : VA.dim).lineLimit(1).fixedSize()
      }
      .frame(minWidth: 56)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(title)
    .accessibilityAddTraits(on ? .isSelected : [])
    .accessibilityHint(on && k != nil ? "Opens its numbers" : "")
    .accessibilityIdentifier("timeline.mask." + (k?.rawValue ?? "none"))
  }

  // MARK: the numbers

  /// `g`: every number as it's drawn (ShapeMasks.geometry fills in what the saved mask leaves out).
  private func numbersPanel(_ kind: ShapeMasks.Kind, _ m: EditDocument.ShapeMask, _ g: ShapeMasks.Geometry) -> some View {
    let t = kind.tabs.contains(tab) ? tab : (kind.tabs.first ?? .position)
    let aspect = model.selectedPictureAspect
    return VStack(spacing: 0) {
      HStack(spacing: 0) {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 12) {
            ForEach(kind.tabs, id: \.self) { k in
              Button { tab = k } label: {
                Text(k.rawValue).font(.footnote.weight(.semibold)).foregroundStyle(t == k ? VA.text : VA.dim).lineLimit(1).fixedSize()
                  .padding(.vertical, 8).frame(minHeight: 38)
                  .overlay(alignment: .bottom) { if t == k { Capsule().fill(VA.gold).frame(width: 18, height: 2).padding(.bottom, 4) } }
              }
              .buttonStyle(.plain)
              .accessibilityAddTraits(t == k ? .isSelected : [])
              .accessibilityIdentifier("timeline.maskTab." + k.rawValue)
            }
          }
          .padding(.leading, 12).padding(.trailing, 8)
        }
        Button { numbers = false } label: {
          Image(systemName: "chevron.down.circle").font(.system(size: 16, weight: .semibold)).foregroundStyle(VA.text).frame(width: 38, height: 38)
        }
        .accessibilityLabel("Close")
        .accessibilityIdentifier("timeline.mask.numbersClose")
        .padding(.trailing, 4)
      }
      Rectangle().fill(VA.line).frame(height: 1)
      switch t {
      case .position:
        ruler("X axis", "x", g.x * 2000, ShapeMasks.positionRange, perUnit: 0.3, major: 200, minor: 40, undo: "Move mask") { $0.x = $1 / 2000 }
          .padding(.top, 2)
        ruler("Y axis", "y", -g.y * 2000, ShapeMasks.positionRange, perUnit: 0.3, major: 200, minor: 40, undo: "Move mask") { $0.y = -$1 / 2000 }
      case .rotate:
        ruler("Rotate", "rotate", g.rotate, ShapeMasks.rotateRange, perUnit: 3, major: 45, minor: 15, undo: "Rotate mask", unit: "°", label: false) { $0.rotate = $1 }
          .padding(.top, 16)
      case .size:
        ruler("length", "length", g.h * 1000, ShapeMasks.sizeRange, perUnit: 0.25, major: 200, minor: 40, undo: "Resize mask") { $0.h = $1 / 1000 }
          .padding(.top, 2)
        ruler("width", "width", g.w * 1000, ShapeMasks.sizeRange, perUnit: 0.25, major: 200, minor: 40, undo: "Resize mask") { $0.w = $1 / 1000 }
      case .feather:
        MaskSlider(name: "Feather", id: "feather", value: g.feather) { v, editing in
          model.setMask(ShapeMasks.with(m, aspect: aspect) { $0.feather = v }, name: "Feather mask", editing: editing)
        }
      case .corners:
        MaskSlider(name: "Round corners", id: "corners", value: g.corners) { v, editing in
          model.setMask(ShapeMasks.with(m, aspect: aspect) { $0.corners = v }, name: "Round corners", editing: editing)
        }
      case .expand:
        MaskSlider(name: "Expansion", id: "expand", value: g.expand, range: ShapeMasks.expandRange) { v, editing in
          model.setMask(ShapeMasks.with(m, aspect: aspect) { $0.expand = v }, name: "Expand mask", editing: editing)
        }
      }
      Spacer(minLength: 0)
      HStack {
        Button {
          // the shape as it starts, Invert kept
          let fresh = ShapeMasks.made(kind, aspect: aspect)
          model.setMask(ShapeMasks.with(fresh, aspect: aspect) { $0.invert = g.invert }, name: "Reset mask", absoluteTurn: true)
        } label: {
          Label("Reset", systemImage: "arrow.counterclockwise").font(.footnote).foregroundStyle(VA.text).frame(minHeight: 36)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("timeline.mask.reset")
        Spacer()
      }
      .padding(.horizontal, 16).padding(.bottom, 2)
    }
  }

  private func ruler(_ name: String, _ id: String, _ value: Double, _ range: ClosedRange<Double>, perUnit: CGFloat, major: Double, minor: Double,
                     undo: String, unit: String = "", label: Bool = true, _ apply: @escaping (inout ShapeMasks.Geometry, Double) -> Void) -> some View {
    TickRuler(name: name, id: id, value: value, range: range, perUnit: perUnit, major: major, minor: minor, format: { "\(Int($0.rounded()))" + unit },
              began: {}, changed: { v in
                guard let m = model.selectedMask else { return }
                model.setMask(ShapeMasks.with(m, aspect: model.selectedPictureAspect) { apply(&$0, v) }, name: undo, editing: true)
              }, ended: { model.setMask(model.selectedMask, name: undo, editing: false) },
              prefix: "timeline.mask.", label: label ? 52 : nil, verticalPadding: 4)
  }
}

/// A slider for Feather and Round corners, 0 to 100 unless `range` says otherwise.
struct MaskSlider: View {
  let name: String
  let id: String
  let value: Double
  var range: ClosedRange<Double> = 0...100
  var compact: Bool = false
  /// The new value, and whether a drag is still going (one undo step for all of it).
  let set: (Double, Bool) -> Void
  @State private var dragging = false
  @State private var latest: Double?

  var body: some View {
    let span = max(1, range.upperBound - range.lowerBound)
    HStack(spacing: compact ? 8 : 12) {
      if !compact {
        Text("\(Int(range.lowerBound.rounded()))").font(.caption.monospacedDigit()).foregroundStyle(VA.dim)
      }
      Slider(value: Binding(get: { value }, set: { v in
        let r = v.rounded()
        latest = r
        set(r, dragging)
      }), in: range) { editing in
        if editing {
          dragging = true
          latest = value.rounded()
        } else {
          let finalValue = latest ?? value.rounded()
          dragging = false
          latest = nil
          set(finalValue, false)
        }
      }
      .tint(VA.gold)
      .accessibilityLabel(name)
      .accessibilityValue("\(Int(value.rounded()))")
      .accessibilityIdentifier("timeline.mask.slider." + id)
      .overlay(alignment: .topLeading) {
        if !compact {
          GeometryReader { g in
            Text("\(Int(value.rounded()))").font(.caption2.monospacedDigit().weight(.semibold)).foregroundStyle(VA.text)
              .fixedSize()
              .position(x: 14 + (g.size.width - 28) * (value - range.lowerBound) / span, y: -10)
          }
          .allowsHitTesting(false)
          .accessibilityHidden(true)
        }
      }
      if compact {
        Text("\(Int(value.rounded()))").font(.caption2.monospacedDigit()).foregroundStyle(VA.dim).frame(width: 28, alignment: .trailing)
      } else {
        Text("\(Int(range.upperBound.rounded()))").font(.caption.monospacedDigit()).foregroundStyle(VA.dim)
      }
    }
    .padding(.horizontal, compact ? 0 : 16).padding(.top, compact ? 0 : 24)
    .onDisappear {
      if dragging, let v = latest {
        dragging = false
        latest = nil
        set(v, false)
      }
    }
  }
}

/// A shape tile's drawing: a box with the shape in it (None: a circle struck through).
struct MaskTileIcon: Shape {
  let kind: ShapeMasks.Kind?
  func path(in r: CGRect) -> Path {
    var p = Path()
    let s = min(r.width, r.height), box = CGRect(x: r.midX - s / 2, y: r.midY - s / 2, width: s, height: s)
    guard let kind else {
      p.addEllipse(in: box.insetBy(dx: 2, dy: 2))
      p.move(to: CGPoint(x: box.minX + s * 0.2, y: box.maxY - s * 0.2)); p.addLine(to: CGPoint(x: box.maxX - s * 0.2, y: box.minY + s * 0.2))
      return p
    }
    p.addRoundedRect(in: box, cornerSize: CGSize(width: 4, height: 4))
    let inner = box.insetBy(dx: s * 0.22, dy: s * 0.22)
    switch kind {
    case .horizontal: p.move(to: CGPoint(x: box.minX, y: box.midY)); p.addLine(to: CGPoint(x: box.maxX, y: box.midY))
    case .mirror:
      for y in [box.minY + s / 3, box.minY + 2 * s / 3] { p.move(to: CGPoint(x: box.minX, y: y)); p.addLine(to: CGPoint(x: box.maxX, y: y)) }
    case .circle: p.addEllipse(in: inner)
    case .rectangle: p.addRect(inner)
    case .heart, .star, .text, .arch, .slant, .slantLeft, .torn, .blob:
      let m = EditDocument.ShapeMask(kind: kind.rawValue, w: 1, h: 1, text: kind == .text ? "T" : nil)
      let unit = CGRect(x: 0, y: 0, width: inner.width, height: inner.height)
      p.addPath(Path(ShapeMasks.area(m, in: unit)).applying(CGAffineTransform(translationX: inner.midX, y: inner.midY)))
    case .pen:
      let a = CGPoint(x: inner.midX, y: inner.minY + inner.height * 0.06)
      let b = CGPoint(x: inner.maxX - inner.width * 0.08, y: inner.midY + inner.height * 0.08)
      let c = CGPoint(x: inner.midX, y: inner.maxY - inner.height * 0.06)
      let d = CGPoint(x: inner.minX + inner.width * 0.08, y: inner.midY + inner.height * 0.08)
      p.move(to: a); p.addLine(to: b); p.addLine(to: c); p.addLine(to: d); p.closeSubpath()
      for pt in [a, b, d] {
        p.addEllipse(in: CGRect(x: pt.x - 1.8, y: pt.y - 1.8, width: 3.6, height: 3.6))
      }
    }
    return p
  }
}

/// The mask on the preview: its outline, the ring in its middle and its handles, and the gestures that move, size, turn,
/// feather and round it. The picture's own box and Transform place it (TimelineEditorModel.maskFrame), so it sits on a
/// cropped, turned, moved or flipped picture where the render draws it.
struct MaskHandles: View {
  let model: TimelineEditorModel
  /// The mask when a gesture began, and the undo step's name.
  @State private var start: EditDocument.ShapeMask?
  @State private var undoName = "Move mask"
  @State private var active: Set<String> = []
  @State private var turning = false

  var body: some View {
    GeometryReader { g in
      if let m = model.selectedMask, let kind = ShapeMasks.kind(m), let f = model.selectedMaskFrame {
        let k = g.size.width / max(1, model.frameSize.width)
        let push = CGFloat(model.maskViewScale)          // a photo pushing in: about the preview's middle
        let view = f.place.concatenating(CGAffineTransform(scaleX: k, y: k))
          .concatenating(CGAffineTransform(translationX: -g.size.width / 2, y: -g.size.height / 2))
          .concatenating(CGAffineTransform(scaleX: push, y: push))
          .concatenating(CGAffineTransform(translationX: g.size.width / 2, y: g.size.height / 2))
        let local = ShapeMasks.placement(m, in: f.box).concatenating(view)
        let half = ShapeMasks.halfSize(m, in: f.box)
        let centre = CGPoint.zero.applying(local)
        let ux = unit(CGPoint(x: 1, y: 0).applying(local) - centre), uy = unit(CGPoint(x: 0, y: 1).applying(local) - centre)
        let bottom = kind == .horizontal ? centre : CGPoint(x: 0, y: half.height).applying(local)
        let shape = ShapeMasks.geometry(m, in: f.box), aspect = Double(f.box.width / max(1, f.box.height))
        let feather = bottom + uy * (24 + CGFloat(shape?.feather ?? 0) * 0.6)
        ZStack(alignment: .topLeading) {
          if kind == .pen {
            penHandles(m: m, box: f.box, size: g.size, local: local, view: view, aspect: aspect)
          } else {
          // anywhere on the picture: a drag moves it, two fingers turn and size it
          Color.clear.contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2).onChanged { v in
              change("move", "Move mask", [\.x, \.y]) { s in
                let d = Self.linear(view.inverted(), v.translation)
                return ShapeMasks.moved(s, aspect: aspect, dx: Double(d.x / max(1, f.box.width)), dy: Double(d.y / max(1, f.box.height)))
              }
            }.onEnded { _ in end("move") })
            .simultaneousGesture(MagnificationGesture().onChanged { v in
              change("pinch", "Resize mask", [\.w, \.h]) { s in ShapeMasks.pinched(s, aspect: aspect, scale: Double(v)) }
            }.onEnded { _ in end("pinch") })
            .simultaneousGesture(RotationGesture().onChanged { a in
              turning = true
              change("turn", "Rotate mask", [\.rotate]) { s in
                // a flipped picture turns the other way under the pointer
                let flip: Double = view.a * view.d - view.b * view.c < 0 ? -1 : 1
                return ShapeMasks.turned(s, aspect: aspect, degrees: a.degrees * flip)
              }
            }.onEnded { _ in turning = false; end("turn") })
            .accessibilityElement()
            .accessibilityLabel("Mask")
            .accessibilityValue(Self.describe(m, aspect: aspect))
            .accessibilityIdentifier("timeline.mask.preview")
          Path(ShapeMasks.outline(m, in: f.box)).applying(local)
            .stroke(VA.gold, lineWidth: 1.5)
            .frame(width: g.size.width, height: g.size.height)
            .clipped()
            .allowsHitTesting(false)
          Circle().stroke(VA.gold, lineWidth: 1.5).frame(width: 14, height: 14).position(centre).allowsHitTesting(false)
            .accessibilityElement().accessibilityIdentifier("timeline.mask.ring")
          let yAngle = Angle(radians: atan2(Double(uy.y), Double(uy.x)) - .pi / 2)
          let xAngle = Angle(radians: atan2(Double(ux.y), Double(ux.x)))
          handle("feather", at: feather, in: g.size) {
            VStack(spacing: -7) { Image(systemName: "chevron.down"); Image(systemName: "chevron.down") }
              .font(.system(size: 9, weight: .bold))
              .rotationEffect(yAngle)
          } drag: { t in
            change("feather", "Feather mask", [\.feather]) { s in ShapeMasks.feathered(s, aspect: aspect, by: Double(dot(t, uy)) / 0.6) }
          }
          if kind == .circle || kind == .rectangle {
            handle("height", at: CGPoint(x: 0, y: -half.height).applying(local) - uy * 24, in: g.size) {
              Image(systemName: "arrow.up.and.down").font(.system(size: 11, weight: .bold)).rotationEffect(yAngle)
            } drag: { t in
              change("height", "Resize mask", [\.h]) { s in ShapeMasks.stretched(s, in: f.box, up: -Double(Self.linear(local.inverted(), t).y)) }
            }
            handle("width", at: CGPoint(x: half.width, y: 0).applying(local) + ux * 24, in: g.size) {
              Image(systemName: "arrow.left.and.right").font(.system(size: 11, weight: .bold)).rotationEffect(xAngle)
            } drag: { t in
              change("width", "Resize mask", [\.w]) { s in ShapeMasks.stretched(s, in: f.box, outwards: Double(Self.linear(local.inverted(), t).x)) }
            }
          }
          if kind == .rectangle {
            let cornerAngle = Angle(radians: atan2(Double(ux.y + uy.y), Double(ux.x + uy.x)) - .pi / 4)
            handle("corners", at: CGPoint(x: -half.width, y: -half.height).applying(local) - (ux + uy) * 18, in: g.size) {
              CornerIcon().stroke(Color.black, lineWidth: 1.4).frame(width: 11, height: 11).rotationEffect(cornerAngle)
            } drag: { t in
              // drawn inwards, the corners round: by the short side's half, fully
              let inward = unit(ux + uy)
              let short = max(8, min(half.width * length(CGPoint(x: 1, y: 0).applying(local) - centre), half.height * length(CGPoint(x: 0, y: 1).applying(local) - centre)))
              change("corners", "Round corners", [\.corners]) { s in ShapeMasks.rounded(s, aspect: aspect, by: Double(dot(t, inward) / short) * 100) }
            }
          }
          }
          if turning {
            Text("\(Int((shape?.rotate ?? 0).rounded()))°").font(.caption.monospacedDigit().weight(.semibold)).foregroundStyle(.white)
              .padding(.horizontal, 6).padding(.vertical, 2).background(.black.opacity(0.35), in: Capsule())
              .position(x: g.size.width / 2, y: 14)
              .allowsHitTesting(false)
              .accessibilityIdentifier("timeline.mask.angle")
          }
        }
        .frame(width: g.size.width, height: g.size.height)
        // Clip vertically to the preview band so bottom/top handles never spill over the playback/keyframe bar or top
        // navigation bar, while keeping horizontal handles reachable in the portrait side bars on full-width masks.
        .clipShape(MaskVerticalClip())
      }
    }
  }

  @ViewBuilder
  private func penHandles(
    m: EditDocument.ShapeMask,
    box: CGRect,
    size: CGSize,
    local: CGAffineTransform,
    view: CGAffineTransform,
    aspect: Double
  ) -> some View {
    let pts = m.points ?? []
    let isOpen = m.closed == false || pts.count < 3
    let toUV = { (pt: CGPoint) -> (u: Double, v: Double) in
      let p = pt.applying(local.inverted())
      return (Double(p.x / max(1, box.width)) + 0.5, Double(p.y / max(1, box.height)) + 0.5)
    }
    let screenPt = { (uv: [Double]) -> CGPoint in
      CGPoint(x: (uv[0] - 0.5) * Double(box.width), y: (uv[1] - 0.5) * Double(box.height)).applying(local)
    }

    Color.clear.contentShape(Rectangle())
      .gesture(
        DragGesture(minimumDistance: isOpen ? 0 : 2)
          .onChanged { v in
            guard !isOpen else { return }
            change("move", "Move mask", [\.x, \.y]) { s in
              let d = Self.linear(view.inverted(), v.translation)
              return ShapeMasks.moved(s, aspect: aspect, dx: Double(d.x / max(1, box.width)), dy: Double(d.y / max(1, box.height)))
            }
          }
          .onEnded { v in
            if isOpen {
              guard hypot(v.translation.width, v.translation.height) < 10 else { return }
              if pts.count >= 3, pts[0].count >= 2, length(v.location - screenPt(pts[0])) <= 22 {
                model.setMask(ShapeMasks.closedPen(m), name: "Close mask")
              } else {
                let uv = toUV(v.location)
                model.setMask(ShapeMasks.addedPenPoint(m, u: uv.u, v: uv.v), name: "Add mask point")
              }
            } else {
              end("move")
            }
          }
      )
      .simultaneousGesture(
        MagnificationGesture()
          .onChanged { v in
            guard !isOpen else { return }
            change("pinch", "Resize mask", [\.w, \.h]) { s in ShapeMasks.pinched(s, aspect: aspect, scale: Double(v)) }
          }
          .onEnded { _ in if !isOpen { end("pinch") } }
      )
      .simultaneousGesture(
        RotationGesture()
          .onChanged { a in
            guard !isOpen else { return }
            turning = true
            change("turn", "Rotate mask", [\.rotate]) { s in
              let flip: Double = view.a * view.d - view.b * view.c < 0 ? -1 : 1
              return ShapeMasks.turned(s, aspect: aspect, degrees: a.degrees * flip)
            }
          }
          .onEnded { _ in
            if !isOpen {
              turning = false
              end("turn")
            }
          }
      )
      .accessibilityElement()
      .accessibilityLabel("Pen mask")
      .accessibilityValue("\(pts.count) points\(isOpen ? " open" : " closed")")
      .accessibilityIdentifier("timeline.mask.preview")

    Path(ShapeMasks.outline(m, in: box)).applying(local)
      .stroke(VA.gold, style: StrokeStyle(lineWidth: 1.75, lineJoin: .round))
      .frame(width: size.width, height: size.height)
      .clipped()
      .allowsHitTesting(false)

    ForEach(Array(pts.enumerated()), id: \.offset) { idx, uv in
      if uv.count >= 2 {
        let p = screenPt(uv)
        let closesHere = isOpen && idx == 0 && pts.count >= 3
        ZStack {
          if closesHere {
            Circle().stroke(VA.gold, lineWidth: 2).frame(width: 20, height: 20)
          }
          Circle().fill(idx == 0 ? VA.gold : Color.white).frame(width: 11, height: 11)
            .overlay { Circle().stroke(Color.black.opacity(0.45), lineWidth: 1) }
        }
        .frame(width: 38, height: 38)
        .contentShape(Circle())
        .position(p)
        .highPriorityGesture(
          DragGesture(minimumDistance: 0)
            .onChanged { v in
              let moved = hypot(v.translation.width, v.translation.height)
              if closesHere && moved < 4 { return }
              if active.isEmpty { start = model.selectedMask; undoName = "Move mask point" }
              active.insert("pt\(idx)")
              guard let base = start else { return }
              let nextUV = toUV(v.location)
              model.setMask(ShapeMasks.movedPenPoint(base, index: idx, u: nextUV.u, v: nextUV.v), name: "Move mask point", editing: true)
            }
            .onEnded { v in
              if closesHere && hypot(v.translation.width, v.translation.height) < 5 && !active.contains("pt\(idx)") {
                model.setMask(ShapeMasks.closedPen(m), name: "Close mask")
                return
              }
              guard active.remove("pt\(idx)") != nil else { return }
              start = nil
              model.setMask(model.selectedMask, name: "Move mask point", editing: false)
            }
        )
        .accessibilityElement()
        .accessibilityLabel(closesHere ? "Close pen mask" : "Mask point \(idx + 1)")
        .accessibilityIdentifier("timeline.mask.point.\(idx)")
      }
    }

    if !isOpen, !pts.isEmpty {
      let screenPts = pts.filter { $0.count >= 2 }.map(screenPt)
      if let maxY = screenPts.map(\.y).max(), !screenPts.isEmpty {
        let midX = screenPts.map(\.x).reduce(0, +) / CGFloat(screenPts.count)
        let shape = ShapeMasks.geometry(m, in: box)
        let uy = unit(CGPoint(x: 0, y: 1).applying(local) - CGPoint.zero.applying(local))
        let yAngle = Angle(radians: atan2(Double(uy.y), Double(uy.x)) - .pi / 2)
        let featherPos = CGPoint(x: midX, y: maxY) + uy * (24 + CGFloat(shape?.feather ?? 0) * 0.6)
        handle("feather", at: featherPos, in: size) {
          VStack(spacing: -7) { Image(systemName: "chevron.down"); Image(systemName: "chevron.down") }
            .font(.system(size: 9, weight: .bold))
            .rotationEffect(yAngle)
        } drag: { t in
          change("feather", "Feather mask", [\.feather]) { s in ShapeMasks.feathered(s, aspect: aspect, by: Double(dot(t, uy)) / 0.6) }
        }
      }
    }
  }

  private func handle<Icon: View>(_ id: String, at p: CGPoint, in bounds: CGSize, @ViewBuilder icon: () -> Icon, drag: @escaping (CGSize) -> Void) -> some View {
    let verticalVisible = p.y >= -11 && p.y <= bounds.height + 11
    return icon().foregroundStyle(Color.black)
      .frame(width: 22, height: 22).background(Color.white, in: Circle())
      .frame(width: 44, height: 44)
      .contentShape(MaskHandleHitShape(minY: 22 - p.y, maxY: 22 - p.y + bounds.height))
      .position(p)
      .highPriorityGesture(DragGesture(minimumDistance: 0).onChanged { v in drag(v.translation) }.onEnded { _ in end(id) })
      .allowsHitTesting(verticalVisible || active.contains(id))
      .accessibilityElement()
      .accessibilityLabel(id == "feather" ? "Feather" : id == "corners" ? "Round corners" : id == "height" ? "Stretch up and down" : "Stretch side to side")
      .accessibilityIdentifier("timeline.mask.handle." + id)
  }

  /// A gesture's change: `f` makes the new mask from the one it began with (`s`), and only its `fields` are taken from
  /// that onto the mask as it is (two fingers size and turn at once, each gesture its own numbers); one undo step until
  /// every gesture ends.
  private func change(_ gesture: String, _ name: String, _ fields: [WritableKeyPath<ShapeMasks.Geometry, Double>],
                      _ f: (EditDocument.ShapeMask) -> EditDocument.ShapeMask) {
    guard let now = model.selectedMask else { return }
    if active.isEmpty { start = now; undoName = name }
    active.insert(gesture)
    let aspect = model.selectedPictureAspect
    guard let s = start, let target = ShapeMasks.geometry(f(s), aspect: aspect) else { return }
    model.setMask(ShapeMasks.with(now, aspect: aspect) { g in for k in fields { g[keyPath: k] = target[keyPath: k] } }, name: undoName, editing: true)
  }
  private func end(_ gesture: String) {
    guard active.remove(gesture) != nil, active.isEmpty else { return }
    // the picture's gestures go together (two fingers size and turn at once): named by what they changed
    var name = undoName
    let aspect = model.selectedPictureAspect
    if let s = ShapeMasks.geometry(start, aspect: aspect), let now = ShapeMasks.geometry(model.selectedMask, aspect: aspect),
       ["Move mask", "Resize mask", "Rotate mask"].contains(name) {
      let turned = abs(now.rotate - s.rotate), grew = s.h > 0 ? abs(now.h / s.h - 1) : 0
      if turned >= 3 && grew < 0.1 { name = "Rotate mask" }          // a turn that sized it a little on the way
      else if now.w != s.w || now.h != s.h { name = "Resize mask" }
      else if now.rotate != s.rotate { name = "Rotate mask" }
      else if now.x != s.x || now.y != s.y { name = "Move mask" }
    }
    start = nil
    model.setMask(model.selectedMask, name: name, editing: false)
  }

  /// A distance on screen through `t`'s linear part (no move).
  static func linear(_ t: CGAffineTransform, _ d: CGSize) -> CGPoint {
    CGPoint(x: t.a * d.width + t.c * d.height, y: t.b * d.width + t.d * d.height)
  }
  /// The numbers, for VoiceOver and the UI tests.
  static func describe(_ m: EditDocument.ShapeMask, aspect: Double) -> String {
    guard let g = ShapeMasks.geometry(m, aspect: aspect) else { return "" }
    let r = { (v: Double) in String(Int(v.rounded())) }
    return "\(g.kind.rawValue) x \(r(g.x * 2000)) y \(r(-g.y * 2000)) width \(r(g.w * 1000)) length \(r(g.h * 1000)) rotate \(r(g.rotate)) feather \(r(g.feather)) corners \(r(g.corners))\(g.invert ? " inverted" : "")"
  }
}

/// The round-corners handle's drawing: a square with one round corner.
private struct CornerIcon: Shape {
  func path(in r: CGRect) -> Path {
    var p = Path()
    p.move(to: CGPoint(x: r.minX, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX, y: r.minY + r.height * 0.45))
    p.addQuadCurve(to: CGPoint(x: r.minX + r.width * 0.45, y: r.minY), control: CGPoint(x: r.minX, y: r.minY))
    p.addLine(to: CGPoint(x: r.maxX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); p.closeSubpath()
    return p
  }
}

private func unit(_ p: CGPoint) -> CGPoint { let l = length(p); return l > 0.0001 ? CGPoint(x: p.x / l, y: p.y / l) : CGPoint(x: 0, y: 1) }
private func length(_ p: CGPoint) -> CGFloat { hypot(p.x, p.y) }
private func dot(_ t: CGSize, _ u: CGPoint) -> CGFloat { t.width * u.x + t.height * u.y }
private func + (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x + b.x, y: a.y + b.y) }
private func - (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x - b.x, y: a.y - b.y) }
private func * (a: CGPoint, k: CGFloat) -> CGPoint { CGPoint(x: a.x * k, y: a.y * k) }

/// Clips MaskHandles vertically to the preview band while keeping horizontal side-bar space open for wide-mask handles.
private struct MaskVerticalClip: Shape {
  func path(in r: CGRect) -> Path {
    Path(CGRect(x: -1000, y: 0, width: r.width + 2000, height: r.height))
  }
}

/// A circular 44×44 handle hit region intersected vertically with the preview band (`minY...maxY` in handle-local
/// coordinates), so a handle peeking near the top or bottom edge never steals touches from adjacent bars.
private struct MaskHandleHitShape: Shape {
  let minY: CGFloat
  let maxY: CGFloat
  func path(in r: CGRect) -> Path {
    let clippedY = CGRect(x: r.minX, y: max(r.minY, minY), width: r.width, height: max(0, min(r.maxY, maxY) - max(r.minY, minY)))
    guard clippedY.height > 0 else { return Path() }
    let circle = Path(ellipseIn: r)
    return circle.intersection(Path(clippedY))
  }
}
