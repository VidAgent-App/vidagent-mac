// A clip's Background: on the main toolbar, on the clip under the playhead; Color (an eyedropper, a colour wheel, then
// the swatches), Image (a photo of the video's) and Blur (four strengths, as tiles of the clip blurred), with None; what
// shows round a picture that doesn't fill the frame. Apply to all sits in the panel's title line (TimelineEditor). Its
// Opacity, one slider. Both drawn in the preview and the render (EditDocument.Piece.ground, opacity).
import CoreImage
import SwiftUI
import VideoAgentCore

struct GroundControls: View {
  let model: TimelineEditorModel
  let pickImage: () -> Void
  /// The eyedropper: a frozen frame to pick from, the Background following the pointer.
  let eyedrop: () -> Void
  enum Tab: String, CaseIterable { case color = "Color", image = "Image", blur = "Blur" }
  @State private var tab = Tab.color
  /// Blur's four tiles, the clip under the playhead blurred at each strength (empty until they're made).
  @State private var tiles: [UIImage] = []
  /// Coalesces live ColorPicker wheel drags into a single Undo entry once dragging settles or the panel closes.
  @State private var pendingColorHex: String?
  @State private var colorCommitTask: Task<Void, Never>?

  /// Shared GPU CIContext reused across Background blur tile generation (never allocated per call).
  nonisolated static let sharedCIContext = CIContext(options: [.cacheIntermediates: false])

  static let colors = ["#000000", "#ffffff", "#8e8e93", "#ff3b30", "#ff9500", "#ffcc00", "#34c759", "#00c7be", "#32ade6", "#007aff", "#5856d6", "#af52de", "#ff2d55", "#a2845e"]

  private var blurTileKey: String {
    guard let i = model.selected, model.cut.pieces.indices.contains(i) else { return "none" }
    let p = model.cut.pieces[i]
    // Quantize playhead time to 0.5s buckets so scrubbing refreshes blur previews without thrashing at 60fps.
    return "\(i)|\(p.clip)|\(Int((model.time * 2).rounded()))"
  }

  private func flushPendingColor() {
    colorCommitTask?.cancel()
    colorCommitTask = nil
    if let hex = pendingColorHex {
      pendingColorHex = nil
      model.setGroundColor(hex, editing: false)
    }
  }

  var body: some View {
    let g = model.selectedGround
    VStack(spacing: 10) {
      HStack(spacing: 18) {
        ForEach(Tab.allCases, id: \.self) { k in
          Button { tab = k } label: {
            Text(k.rawValue).font(.subheadline.weight(.semibold)).foregroundStyle(tab == k ? VA.text : VA.dim)
              .padding(.vertical, 8)
              .overlay(alignment: .bottom) { if tab == k { Capsule().fill(VA.gold).frame(width: 18, height: 2) } }
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(tab == k ? .isSelected : [])
          .accessibilityIdentifier("timeline.groundTab.\(k.rawValue.lowercased())")
        }
        Spacer()
      }
      .padding(.horizontal, 16)
      switch tab {
      case .color:
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 6) {
            none(on: g == nil)
            Button(action: eyedrop) {
              Image(systemName: "eyedropper").font(.system(size: 15, weight: .medium)).foregroundStyle(VA.text)
                .frame(width: 34, height: 34)
                .background(VA.bg, in: Circle())
                .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Pick a colour from the picture")
            .accessibilityIdentifier("timeline.ground.eyedropper")
            ColorPicker("Any colour", selection: Binding(get: { (g?.background).flatMap { Color(css: $0) } ?? .black }, set: { c in
              guard let hex = UIColor(c).hexString else { return }
              pendingColorHex = hex
              model.setGroundColor(hex, editing: true)
              colorCommitTask?.cancel()
              colorCommitTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                flushPendingColor()
              }
            }), supportsOpacity: false)
            .labelsHidden()
            .frame(width: 44, height: 44)
            .accessibilityIdentifier("timeline.ground.colorWheel")
            Rectangle().fill(VA.line).frame(width: 1, height: 26).padding(.horizontal, 4)
            ForEach(Self.colors, id: \.self) { hex in
              let c = LookMath.color(hex) ?? .black
              Button { model.setGround(hex) } label: {
                Circle().fill(Color(red: Double(c.red), green: Double(c.green), blue: Double(c.blue))).frame(width: 34, height: 34)
                  .overlay { Circle().stroke(g?.background == hex ? VA.gold : VA.text.opacity(0.25), lineWidth: g?.background == hex ? 2 : 1) }
                  .frame(minWidth: 44, minHeight: 44)
              }
              .buttonStyle(.plain)
              .accessibilityLabel(hex)
              .accessibilityAddTraits(g?.background == hex ? .isSelected : [])
              .accessibilityIdentifier("timeline.ground.color.\(hex)")
            }
          }
          .padding(.horizontal, 12)
        }
      case .image:
        HStack(spacing: 14) {
          none(on: g == nil)
          Button(action: pickImage) {
            VStack(spacing: 5) {
              Image(systemName: "photo").font(.system(size: 19)).foregroundStyle(g?.image != nil ? VA.gold : VA.text)
              Text(g?.image != nil ? "Change photo" : "Choose a photo").font(.caption2).foregroundStyle(VA.text)
            }
            .frame(minWidth: 96, minHeight: 52)
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("timeline.ground.image")
          Spacer()
        }
        .padding(.horizontal, 16)
      case .blur:
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 10) {
            none(on: g == nil)
            ForEach(1...4, id: \.self) { k in
              let on = g?.background == "blur" && (g?.blur ?? 3) == k
              Button { model.setGroundBlur(k) } label: {
                Group {
                  if tiles.count == 4 { Image(uiImage: tiles[k - 1]).resizable().scaledToFill() } else { VA.bg }
                }
                .frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).stroke(on ? VA.gold : VA.text.opacity(0.25), lineWidth: on ? 2 : 1) }
              }
              .buttonStyle(.plain)
              .accessibilityLabel("Blur \(k)")
              .accessibilityAddTraits(on ? .isSelected : [])
              .accessibilityIdentifier("timeline.ground.blur.\(k)")
            }
          }
          .padding(.horizontal, 16)
        }
        .task(id: blurTileKey) { await makeTiles() }
      }
    }
    .padding(.top, 8)
    .onDisappear { flushPendingColor() }
  }

  /// Blur's four tiles from the clip under the playhead covering a small frame of the video's shape, each blurred as that
  /// strength draws it behind the clip (its sigma scaled from a 1080-wide frame to the tile's), off the main thread.
  private func makeTiles() async {
    guard let cg = await model.groundThumbSource() else { return }
    let made = await Task.detached(priority: .userInitiated) { () -> [UIImage] in
      let source = CIImage(cgImage: cg), k = Double(cg.width) / 1080, context = Self.sharedCIContext
      return (1...4).compactMap { strength in
        let blurred = source.clampedToExtent().applyingGaussianBlur(sigma: Renderer.groundBlurSigma(strength) * k)
          .cropped(to: source.extent).applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: -0.6])
        return context.createCGImage(blurred, from: source.extent).map { UIImage(cgImage: $0) }
      }
    }.value
    guard !Task.isCancelled else { return }
    tiles = made
  }

  private func none(on: Bool) -> some View {
    Button { model.setGround(nil) } label: {
      Image(systemName: "circle.slash").font(.system(size: 18)).foregroundStyle(on ? VA.gold : VA.text)
        .frame(width: 34, height: 34).overlay { Circle().stroke(on ? VA.gold : VA.text.opacity(0.25), lineWidth: on ? 2 : 1) }
        .frame(minWidth: 44, minHeight: 44)
    }
    .buttonStyle(.plain)
    .accessibilityLabel("None")
    .accessibilityAddTraits(on ? .isSelected : [])
    .accessibilityIdentifier("timeline.ground.none")
  }
}

/// One slider from 0 to 100.
struct OpacitySlider: View {
  let value: Double
  let change: (Double, Bool) -> Void

  var body: some View {
    HStack(spacing: 14) {
      Text("0").font(.caption.monospacedDigit()).foregroundStyle(VA.dim)
      Slider(value: Binding(get: { value * 100 }, set: { change($0 / 100, true) }), in: 0...100) { editing in
        if !editing { change(value, false) }
      }
      .tint(VA.gold)
      .accessibilityLabel("Opacity")
      .accessibilityIdentifier("timeline.opacitySlider")
      Text("100").font(.caption.monospacedDigit()).foregroundStyle(VA.dim)
    }
    .padding(.horizontal, 20).padding(.top, 18)
  }
}
