// Remove BG's Stroke: an outline round the cut-out (CutoutOutline draws it in the preview and the render). Its button
// sits after Erase in Custom removal and beside None / Auto / HD in Auto removal, greyed until the clip is cut out. Its
// panel: Reset, the title and a close at the top; the styles with Cancel first; the colour row (Text's, with its
// eyedropper); the style's sliders, 0–100, with the value over the thumb while it's dragged.
import SwiftUI
import VideoAgentCore

/// Stroke's button in Remove BG's tool rows: greyed until there's a cut-out; tapped then, it says why.
struct StrokeToolButton: View {
  let enabled: Bool
  let open: () -> Void
  let why: () -> Void

  var body: some View {
    Button { enabled ? open() : why() } label: {
      VStack(spacing: 5) {
        Image(systemName: "person.crop.circle.badge.plus").font(.system(size: 18))
          .frame(width: 46, height: 46)
          .overlay { Circle().stroke(VA.text.opacity(enabled ? 0.25 : 0.12), lineWidth: 1) }
          .foregroundStyle(enabled ? VA.text : VA.dim.opacity(0.6))
        Text("Stroke").font(.caption2).foregroundStyle(enabled ? VA.text : VA.dim.opacity(0.6)).lineLimit(1).fixedSize()
      }
      .frame(minWidth: 52)
    }
    .buttonStyle(.plain)
    .accessibilityLabel("Stroke")
    .accessibilityValue(enabled ? "" : "Dimmed")
    .accessibilityIdentifier("timeline.removeBG.Stroke")
  }
}

struct StrokeDivider: View {
  var body: some View { Rectangle().fill(VA.line).frame(width: 1, height: 34).padding(.bottom, 18) }
}

/// Stroke's panel under its header: the styles, the colour row and the style's sliders.
struct StrokeControls: View {
  let outline: EditDocument.Outline?
  /// A change: the stroke (nil: none), the undo step's name, and a drag's id (one step for the whole drag).
  let set: (EditDocument.Outline?, String, Int?) -> Void
  let eyedrop: (@escaping (String) -> Void) -> Void
  let say: (String) -> Void
  @State private var dragging: (slider: CutoutOutline.Slider, id: Int)?
  /// The undo step a slider's changes join (one for a whole drag), kept a moment after the drag (keepStep).
  @State private var step: (slider: CutoutOutline.Slider, id: Int)?

  static let noColour = "Can't change the color of this stroke"

  private var style: CutoutOutline.Style? { outline.flatMap { CutoutOutline.Style(rawValue: $0.style) } }

  var body: some View {
    ScrollView(.vertical, showsIndicators: false) {
      VStack(spacing: 14) {
        tiles
        colours
        VStack(spacing: 6) {
          ForEach((style ?? .paper).sliders, id: \.self) { s in slider(s) }
        }
        .disabled(style == nil)
        .opacity(style == nil ? 0.35 : 1)
      }
      .padding(.top, 12).padding(.bottom, 8)
    }
  }

  // MARK: the styles

  private var tiles: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(alignment: .top, spacing: 10) {
        tile(title: "Cancel", id: "cancel", on: style == nil) {
          RoundedRectangle(cornerRadius: 8).fill(VA.bg)
            .overlay(Image(systemName: "circle.slash").font(.system(size: 22)).foregroundStyle(VA.dim))
        } action: {
          if outline != nil { set(nil, "Stroke", nil) }
        }
        ForEach(CutoutOutline.Style.allCases, id: \.self) { s in
          tile(title: s.title, id: s.rawValue, on: style == s) {
            StrokeTileArt(style: s)
          } action: {
            guard style != s else { return }
            set(EditDocument.Outline(style: s.rawValue), "Stroke", nil)
            if !s.hasColor { say(Self.noColour) }
          }
        }
      }
      .padding(.horizontal, 12)
    }
  }

  private func tile<Art: View>(title: String, id: String, on: Bool, @ViewBuilder art: () -> Art, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      VStack(spacing: 5) {
        art().frame(width: 58, height: 58).clipShape(RoundedRectangle(cornerRadius: 8))
          .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(on ? VA.text : .clear, lineWidth: 2).padding(-3) }
        Text(title).font(.caption2).foregroundStyle(on ? VA.text : VA.dim).lineLimit(1).truncationMode(.tail).frame(width: 64)
      }
    }
    .buttonStyle(.plain)
    .accessibilityLabel(title)
    .accessibilityAddTraits(on ? .isSelected : [])
    .accessibilityIdentifier("timeline.stroke." + id)
  }

  // MARK: the colour

  private var colours: some View {
    let picked = style?.hasColor == true ? (outline?.color ?? (style == .luminescence ? nil : style?.standardColor)) : nil
    return TextColorRow(current: picked, eyedrop: { eyedrop { pickColour($0) } }, pick: pickColour, idPrefix: "timeline.stroke.color.")
      .disabled(style?.hasColor != true)
      .opacity(style?.hasColor == true ? 1 : 0.35)
      .overlay {
        // Paper's colour can't change: a tap on its dimmed row says so
        if style == .paper {
          Color.black.opacity(0.001).contentShape(Rectangle()).onTapGesture { say(Self.noColour) }
            .accessibilityElement().accessibilityLabel("Colour").accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("timeline.stroke.colorLocked")
        }
      }
  }

  private func pickColour(_ hex: String) {
    guard var o = outline, style?.hasColor == true, o.color?.lowercased() != hex.lowercased() else { return }
    o.color = hex.lowercased()
    set(o, "Stroke color", nil)
  }

  // MARK: the sliders

  private func slider(_ s: CutoutOutline.Slider) -> some View {
    let value = outline.map { CutoutOutline.value($0, s) } ?? (style ?? .paper).standard(s)
    return HStack(spacing: 12) {
      Text(s.title).font(.caption).foregroundStyle(VA.text).lineLimit(1).frame(width: 74, alignment: .leading)
      Slider(value: Binding(get: { value }, set: { v in change(s, v) }), in: 0...100) { editing in
        if editing {
          if step?.slider != s { step = (s, Int.random(in: 1...Int.max)) }
          dragging = step
        } else {
          dragging = nil
          keepStep()
        }
      }
      .tint(VA.gold)
      .accessibilityLabel(s.title)
      .accessibilityValue("\(Int(value.rounded()))")
      .accessibilityIdentifier("timeline.stroke.slider." + s.rawValue)
      .overlay(alignment: .topLeading) {
        if dragging?.slider == s {
          GeometryReader { g in
            Text("\(Int(value.rounded()))").font(.caption2.monospacedDigit().weight(.semibold)).foregroundStyle(VA.text)
              .fixedSize()
              .position(x: 14 + (g.size.width - 28) * value / 100, y: -10)
          }
          .allowsHitTesting(false)
          .accessibilityIdentifier("timeline.stroke.sliderValue")
        }
      }
    }
    .padding(.horizontal, 16).padding(.top, 10)
  }

  private func change(_ s: CutoutOutline.Slider, _ v: Double) {
    guard var o = outline else { return }
    o[keyPath: s.keyPath] = v.rounded()
    guard o != outline else { return }
    if step?.slider != s { step = (s, Int.random(in: 1...Int.max)); if dragging == nil { keepStep() } }
    set(o, "Stroke", step?.id)
  }

  /// The drag's undo step stays open a moment after the drag ends: dragged past the end, the slider's last value (its
  /// end) comes after it says the drag is over, and would make a second step, so Undo would go to 99, not back. A change
  /// on its own (VoiceOver's swipe) is one step.
  private func keepStep() {
    let id = step?.id
    Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(400))
      if dragging == nil, step?.id == id { step = nil }
    }
  }
}

/// A style's tile: a figure on grey with that style drawn round it by the same code as the preview, made once.
struct StrokeTileArt: View {
  let style: CutoutOutline.Style
  @State private var image: UIImage?

  var body: some View {
    ZStack {
      Color(white: 0.55)
      if let image { Image(uiImage: image).resizable().scaledToFill() }
    }
    .task { image = await Self.art(style) }
  }

  @MainActor private static var made: [CutoutOutline.Style: UIImage] = [:]

  @MainActor static func art(_ s: CutoutOutline.Style) async -> UIImage? {
    if let m = made[s] { return m }
    let made = await Task.detached(priority: .utility) { draw(s) }.value
    if let made { Self.made[s] = made }
    return made
  }

  nonisolated private static let ciContext = CIContext()

  /// A figure (the person symbol) in orange on grey, cut out with the style round it.
  nonisolated private static func draw(_ s: CutoutOutline.Style) -> UIImage? {
    let side: CGFloat = 116
    let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
    let config = UIImage.SymbolConfiguration(pointSize: 70, weight: .regular)
    guard let symbol = UIImage(systemName: "person.fill", withConfiguration: config)?.withTintColor(.white, renderingMode: .alwaysOriginal) else { return nil }
    let maskImage = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { c in
      UIColor.black.setFill(); c.fill(CGRect(x: 0, y: 0, width: side, height: side))
      let w = symbol.size.width, h = symbol.size.height
      symbol.draw(in: CGRect(x: (side - w) / 2, y: side - h + 6, width: w, height: h))
    }
    guard let maskCG = maskImage.cgImage else { return nil }
    let mask = CIImage(cgImage: maskCG)
    let frame = mask.extent
    let orange = CIImage(color: CIColor(red: 0.98, green: 0.45, blue: 0.12)).cropped(to: frame)
    // Paper Stroke expands the original photo margin at Distance > 0; give the tile's figure a soft backdrop so the torn
    // photo rim shows cleanly between the figure and the white torn-paper edge.
    let tilePhoto = CIImage(color: CIColor(red: 0.78, green: 0.82, blue: 0.86)).cropped(to: frame)
    let figure = s == .paper
      ? orange.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: tilePhoto, kCIInputMaskImageKey: mask]).cropped(to: frame)
      : orange
    let look = EditDocument.ClipBackground(background: "#8c8c8c", outline: EditDocument.Outline(style: s.rawValue))
    let out = Cutout.composite(figure, mask: mask, look: look, scale: Double(side) / 1080)
    guard let cg = Self.ciContext.createCGImage(out, from: frame) else { return nil }
    return UIImage(cgImage: cg)
  }
}
