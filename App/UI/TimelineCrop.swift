// The timeline editor's Crop: the crop box always fills the canvas and the clip's picture moves under it.
// Drag the picture to move it, pinch to zoom it, drag a corner to change the box (free with Custom, keeping its
// shape with any other); let go and the picture zooms so the box fills the canvas again. Rotate (−30°…30°) turns the
// picture (it zooms in so the box stays covered), the scrubber shows any moment of the clip, Reset goes back to the
// centred crop. The box is kept in the clip's upright pixels, as the edit keeps crops; a box of another shape than
// the video fits in it with black bars (Framing). A photo has no scrubber, and starts (and resets to) the whole
// picture, as it shows with no crop.
import SwiftUI
import AVFoundation
import CoreImage
import VideoAgentCore

/// What the crop screen works on: the piece's clip, its stretch of it, a first frame, and its crop and tilt.
struct CropSession: Identifiable {
  let id = UUID()
  let file: URL
  let rotate: Int
  /// The piece's source seconds.
  let range: ClosedRange<Double>
  let at: Double
  let image: UIImage
  /// The clip's upright pixel size: what the crop is in.
  let size: CGSize
  let crop: CGRect?
  let tilt: Double
  /// The video's shape (width / height).
  let aspect: CGFloat
  /// A photo: no moments to scrub through, and with no crop it shows whole.
  var photo = false
  /// An overlay's (a video's too): with no crop it shows whole. Its Rotate turns its picture inside its crop; the overlay
  /// itself turns on the preview.
  var overlay = false

  /// What no crop means: the centred crop of the video's shape, or a photo or an overlay whole.
  var uncropped: CGRect { photo || overlay ? CGRect(origin: .zero, size: size) : Framing.centred(size, aspect: aspect) }

  private static let sharedCIContext = CIContext()

  /// A frame of `file` at source time `t`, upright as its crop's pixels are (its own orientation, then the edit's
  /// extra rotation), with the size of those pixels.
  static func frame(_ file: URL, at t: Double, rotate: Int) async -> (UIImage, CGSize)? {
    let asset = AVURLAsset(url: file)
    guard let track = try? await asset.loadTracks(withMediaType: .video).first,
          let (natural, xf) = try? await track.load(.naturalSize, .preferredTransform) else { return nil }
    let r = CGRect(origin: .zero, size: natural)
      .applying(xf.concatenating(CGAffineTransform(rotationAngle: CGFloat(rotate) * .pi / 180)))
    let gen = AVAssetImageGenerator(asset: asset)
    gen.appliesPreferredTrackTransform = true
    gen.maximumSize = CGSize(width: 1400, height: 1400)
    gen.requestedTimeToleranceBefore = CMTime(seconds: 0.1, preferredTimescale: 600)
    gen.requestedTimeToleranceAfter = CMTime(seconds: 0.1, preferredTimescale: 600)
    guard var cg = try? await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)).image else { return nil }
    let turn = ((rotate % 360) + 360) % 360
    if turn != 0, let o: CGImagePropertyOrientation = [90: .right, 180: .down, 270: .left][turn] {
      let ci = CIImage(cgImage: cg).oriented(o)
      if let turned = sharedCIContext.createCGImage(ci, from: ci.extent) { cg = turned }
    }
    return (UIImage(cgImage: cg), CGSize(width: abs(r.width), height: abs(r.height)))
  }
}

struct CropEditor: View {
  let session: CropSession
  /// The new crop (nil: none) and tilt.
  let done: (CGRect?, Double) -> Void
  let cancel: () -> Void

  /// Shapes for crop presets.
  static var shapes: [(name: String, ratio: CGFloat?)] {
    [
      ("Custom", nil), ("9:16", 9.0 / 16), ("16:9", 16.0 / 9), ("1:1", 1), ("4:3", 4.0 / 3), ("2:1", 2),
      ("2.35:1", 2.35), ("3:4", 3.0 / 4), ("1.85:1", 1.85),
    ]
  }
  static let tilts = RotateDial.range

  @State private var crop: CGRect
  @State private var tilt: Double
  @State private var shape = 0
  @State private var image: UIImage
  @State private var time: Double
  /// A corner being dragged: the box on the canvas until it's let go.
  @State private var live: CGRect?
  @State private var panFrom: CGRect?
  @State private var zoomFrom: CGRect?
  @State private var loading: Task<Void, Never>?

  init(session: CropSession, done: @escaping (CGRect?, Double) -> Void, cancel: @escaping () -> Void) {
    self.session = session; self.done = done; self.cancel = cancel
    let initialCrop = session.crop ?? session.uncropped
    _crop = State(initialValue: initialCrop)
    _tilt = State(initialValue: session.tilt)
    _image = State(initialValue: session.image)
    _time = State(initialValue: session.at)
    // Preserve matching preset on reopen instead of resetting to Custom.
    var matchedShape = 0
    if let existing = session.crop, existing.height > 0 {
      let existingRatio = existing.width / existing.height
      if let idx = Self.shapes.firstIndex(where: { $0.ratio.map { abs($0 - existingRatio) < 0.015 } ?? false }) {
        matchedShape = idx
      }
    }
    _shape = State(initialValue: matchedShape)
  }

  private var centred: CGRect { session.uncropped }

  var body: some View {
    VStack(spacing: 0) {
      topBar
      cropPage
    }
    .background(VA.bg.ignoresSafeArea())
    .preferredColorScheme(nil)
  }

  @ViewBuilder private var cropPage: some View {
      GeometryReader { geo in canvas(geo.size) }
        .padding(.horizontal, 12).padding(.vertical, 8)
      if !session.photo { scrubber.padding(.horizontal, 16).padding(.top, 4) }
      Text("Rotate").font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.top, 18)
      RotateDial(value: Binding(get: { tilt }, set: { turn(to: $0) })).frame(height: 44).padding(.top, 6)
      Text("Aspect ratio").font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.top, 14)
      shapes.padding(.top, 8)
      HStack {
        Button { reset() } label: {
          Label("Reset", systemImage: "arrow.counterclockwise").font(.footnote.weight(.medium))
            .padding(.horizontal, 12).padding(.vertical, 8).background(VA.card, in: RoundedRectangle(cornerRadius: 8))
        }
        .foregroundStyle(VA.text)
        .accessibilityIdentifier("timeline.cropReset")
        Spacer()
      }
      .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 20)
  }

  private var topBar: some View {
    HStack {
      Button(action: cancel) {
        Image(systemName: "xmark").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44)
      }
      .accessibilityLabel("Cancel")
      .accessibilityIdentifier("timeline.cropCancel")
      Spacer()
      Text("Crop").font(.subheadline.weight(.semibold))
      Spacer()
      Button {
        let plain = tilt == 0 && abs(crop.minX - centred.minX) < 1 && abs(crop.minY - centred.minY) < 1
          && abs(crop.width - centred.width) < 1 && abs(crop.height - centred.height) < 1
        done(plain ? nil : crop, tilt)
      } label: {
        Image(systemName: "checkmark").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44)
      }
      .accessibilityLabel("Done")
      .accessibilityIdentifier("timeline.cropDone")
    }
    .foregroundStyle(VA.text)
    .padding(.horizontal, 8)
  }

  // MARK: the canvas

  /// The box on a canvas of this size: the crop's shape, as big as fits with room for the corners.
  private func fitted(_ canvas: CGSize) -> CGRect {
    let room = CGSize(width: canvas.width - 32, height: canvas.height - 32)
    let k = min(room.width / crop.width, room.height / crop.height)
    let w = crop.width * k, h = crop.height * k
    return CGRect(x: (canvas.width - w) / 2, y: (canvas.height - h) / 2, width: w, height: h)
  }

  private func canvas(_ size: CGSize) -> some View {
    let box = fitted(size), k = box.width / crop.width
    let shown = live ?? box
    // the picture: its centre where the crop puts it, turned, at the canvas's scale
    let place = CGAffineTransform(translationX: -crop.midX, y: -crop.midY)
      .concatenating(CGAffineTransform(rotationAngle: tilt * .pi / 180))
      .concatenating(CGAffineTransform(scaleX: k, y: k))
      .concatenating(CGAffineTransform(translationX: box.midX, y: box.midY))
    let middle = CGPoint(x: session.size.width / 2, y: session.size.height / 2).applying(place)
    return ZStack(alignment: .topLeading) {
      Image(uiImage: image).resizable()
        .frame(width: session.size.width * k, height: session.size.height * k)
        .rotationEffect(.degrees(tilt))
        .position(middle)
      Path { p in p.addRect(CGRect(origin: .zero, size: size)); p.addRect(shown) }
        .fill(.black.opacity(0.6), style: FillStyle(eoFill: true))
      grid(shown)
      if Self.shapes[shape].ratio == nil {
        ForEach(EdgeSide.allCases, id: \.self) { e in edgeHandle(e, box: shown, canvas: box, k: k, size: size) }
      }
      ForEach(Corner.allCases, id: \.self) { c in corner(c, box: shown, canvas: box, k: k, size: size) }
    }
    .frame(width: size.width, height: size.height)
    .clipped()
    .contentShape(Rectangle())
    .gesture(
      DragGesture(minimumDistance: 1)
        .onChanged { g in pan(by: g.translation, k: k) }
        .onEnded { _ in panFrom = nil }
    )
    .simultaneousGesture(
      MagnifyGesture()
        .onChanged { g in zoom(by: g.magnification) }
        .onEnded { _ in zoomFrom = nil }
    )
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("timeline.cropCanvas")
    .animation((panFrom != nil || zoomFrom != nil || live != nil) ? nil : .easeOut(duration: 0.2), value: crop)
  }

  private func grid(_ b: CGRect) -> some View {
    Path { p in
      for f in [1.0 / 3, 2.0 / 3] {
        p.move(to: CGPoint(x: b.minX + b.width * f, y: b.minY)); p.addLine(to: CGPoint(x: b.minX + b.width * f, y: b.maxY))
        p.move(to: CGPoint(x: b.minX, y: b.minY + b.height * f)); p.addLine(to: CGPoint(x: b.maxX, y: b.minY + b.height * f))
      }
    }
    .stroke(.white.opacity(0.5), lineWidth: 0.5)
    .overlay { Path { $0.addRect(b) }.stroke(.white, lineWidth: 1) }
    .allowsHitTesting(false)
    .accessibilityElement()
    .accessibilityLabel("Crop box")
    .accessibilityValue("\(Int(crop.width)) by \(Int(crop.height))")
    .accessibilityIdentifier("timeline.cropBox")
  }

  enum Corner: CaseIterable { case topLeft, topRight, bottomLeft, bottomRight
    var sx: CGFloat { self == .topLeft || self == .bottomLeft ? -1 : 1 }
    var sy: CGFloat { self == .topLeft || self == .topRight ? -1 : 1 }
    var name: String { ["topLeft": "tl", "topRight": "tr", "bottomLeft": "bl", "bottomRight": "br"]["\(self)"]! }
  }

  enum EdgeSide: CaseIterable { case top, bottom, left, right
    var isHorizontal: Bool { self == .top || self == .bottom }
    var name: String { ["top": "top", "bottom": "bottom", "left": "left", "right": "right"]["\(self)"]! }
  }

  /// Mid-edge handle in Custom freeform mode so a tall or wide frame crops down along a single axis.
  private func edgeHandle(_ side: EdgeSide, box b: CGRect, canvas: CGRect, k: CGFloat, size: CGSize) -> some View {
    let pt: CGPoint = switch side {
    case .top: CGPoint(x: b.midX, y: b.minY)
    case .bottom: CGPoint(x: b.midX, y: b.maxY)
    case .left: CGPoint(x: b.minX, y: b.midY)
    case .right: CGPoint(x: b.maxX, y: b.midY)
    }
    let pillW: CGFloat = side.isHorizontal ? min(28, max(12, b.width * 0.25)) : 4
    let pillH: CGFloat = side.isHorizontal ? 4 : min(28, max(12, b.height * 0.25))
    let hitW: CGFloat = side.isHorizontal ? 48 : 32
    let hitH: CGFloat = side.isHorizontal ? 32 : 48
    return Capsule()
      .fill(.white)
      .frame(width: pillW, height: pillH)
      .position(pt)
      .contentShape(Rectangle().path(in: CGRect(x: pt.x - hitW / 2, y: pt.y - hitH / 2, width: hitW, height: hitH)))
      .highPriorityGesture(
        DragGesture(minimumDistance: 1)
          .onChanged { g in live = reshapedEdge(canvas, side: side, by: g.translation, within: CGRect(origin: .zero, size: size)) }
          .onEnded { _ in commit(live, canvas: canvas, k: k) }
      )
      .accessibilityElement()
      .accessibilityLabel("Crop edge")
      .accessibilityIdentifier("timeline.cropEdge." + side.name)
  }

  private func reshapedEdge(_ b: CGRect, side: EdgeSide, by d: CGSize, within area: CGRect) -> CGRect {
    let minSide: CGFloat = 32
    let minH = min(minSide, b.height)
    let minW = min(minSide, b.width)
    switch side {
    case .top:
      let newMinY = min(b.maxY - minH, max(area.minY, b.minY + d.height))
      return CGRect(x: b.minX, y: newMinY, width: b.width, height: b.maxY - newMinY)
    case .bottom:
      let newMaxY = max(b.minY + minH, min(area.maxY, b.maxY + d.height))
      return CGRect(x: b.minX, y: b.minY, width: b.width, height: newMaxY - b.minY)
    case .left:
      let newMinX = min(b.maxX - minW, max(area.minX, b.minX + d.width))
      return CGRect(x: newMinX, y: b.minY, width: b.maxX - newMinX, height: b.height)
    case .right:
      let newMaxX = max(b.minX + minW, min(area.maxX, b.maxX + d.width))
      return CGRect(x: b.minX, y: b.minY, width: newMaxX - b.minX, height: b.height)
    }
  }

  /// A corner: an L in the corner of the box, a bigger area to grab. Dragging it changes the box on the canvas;
  /// letting go makes that the crop, and the canvas fits it again.
  private func corner(_ c: Corner, box b: CGRect, canvas: CGRect, k: CGFloat, size: CGSize) -> some View {
    let x = c.sx < 0 ? b.minX : b.maxX, y = c.sy < 0 ? b.minY : b.maxY, arm: CGFloat = 18
    return Path { p in
      p.move(to: CGPoint(x: x - c.sx * arm, y: y)); p.addLine(to: CGPoint(x: x, y: y)); p.addLine(to: CGPoint(x: x, y: y - c.sy * arm))
    }
    .stroke(.white, style: StrokeStyle(lineWidth: 4, lineCap: .square))
    .contentShape(Rectangle().path(in: CGRect(x: x - 24, y: y - 24, width: 48, height: 48)))
    .highPriorityGesture(
      DragGesture(minimumDistance: 1)
        .onChanged { g in live = reshaped(canvas, corner: c, by: g.translation, within: CGRect(origin: .zero, size: size)) }
        .onEnded { _ in commit(live, canvas: canvas, k: k) }
    )
    .accessibilityElement()
    .accessibilityLabel("Crop corner")
    .accessibilityIdentifier("timeline.cropCorner." + c.name)
  }

  /// The box with one corner moved, the opposite one staying put: any shape with Custom, else its shape kept.
  private func reshaped(_ b: CGRect, corner c: Corner, by d: CGSize, within area: CGRect) -> CGRect {
    let anchor = CGPoint(x: c.sx < 0 ? b.maxX : b.minX, y: c.sy < 0 ? b.maxY : b.minY)
    var w = max(40, b.width + c.sx * d.width), h = max(40, b.height + c.sy * d.height)
    if let ratio = Self.shapes[shape].ratio {
      let grow = (c.sx * d.width + c.sy * d.height * ratio) / 2
      w = max(40, b.width + grow); h = w / ratio
    }
    w = min(w, c.sx < 0 ? anchor.x - area.minX : area.maxX - anchor.x)
    h = min(h, c.sy < 0 ? anchor.y - area.minY : area.maxY - anchor.y)
    if let ratio = Self.shapes[shape].ratio { w = min(w, h * ratio); h = w / ratio }
    return CGRect(x: c.sx < 0 ? anchor.x - w : anchor.x, y: c.sy < 0 ? anchor.y - h : anchor.y, width: w, height: h)
  }

  /// A box drawn on the canvas as the crop: the same part of the picture, then kept covered.
  private func commit(_ r: CGRect?, canvas: CGRect, k: CGFloat) {
    defer { live = nil }
    guard let r else { return }
    let back = CGAffineTransform(translationX: -canvas.midX, y: -canvas.midY)
      .concatenating(CGAffineTransform(scaleX: 1 / k, y: 1 / k))
      .concatenating(CGAffineTransform(rotationAngle: -tilt * .pi / 180))
      .concatenating(CGAffineTransform(translationX: crop.midX, y: crop.midY))
    let mid = CGPoint(x: r.midX, y: r.midY).applying(back)
    crop = covered(CGRect(x: mid.x - r.width / k / 2, y: mid.y - r.height / k / 2, width: r.width / k, height: r.height / k), tilt: tilt)
  }

  /// Dragging the picture: it follows the pointer, so the crop moves the other way (turned with the picture).
  private func pan(by d: CGSize, k: CGFloat) {
    guard live == nil else { return }
    let from = panFrom ?? crop
    if panFrom == nil { panFrom = from }
    let v = CGPoint(x: -d.width / k, y: -d.height / k).applying(CGAffineTransform(rotationAngle: -tilt * .pi / 180))
    crop = covered(from.offsetBy(dx: v.x, dy: v.y), tilt: tilt, shrink: false)
  }

  /// Pinching the picture: bigger is a smaller crop about the same middle.
  private func zoom(by s: CGFloat) {
    guard live == nil else { return }
    let from = zoomFrom ?? crop
    if zoomFrom == nil { zoomFrom = from }
    let w = min(max(from.width / s, session.size.width * 0.08), session.size.width * 4), h = w * from.height / from.width
    crop = covered(CGRect(x: from.midX - w / 2, y: from.midY - h / 2, width: w, height: h), tilt: tilt)
  }

  private func turn(to v: Double) {
    tilt = (min(Self.tilts.upperBound, max(Self.tilts.lowerBound, v)) * 10).rounded() / 10
    crop = covered(crop, tilt: tilt)
  }

  /// The crop kept on the picture: the box, turned against the picture, has every corner on it. Too big for that,
  /// it gets smaller about its middle; then it moves back on.
  private func covered(_ r: CGRect, tilt: Double, shrink: Bool = true) -> CGRect {
    let W = session.size.width, H = session.size.height, a = -tilt * .pi / 180
    let ex = abs(r.width / 2 * cos(a)) + abs(r.height / 2 * sin(a)), ey = abs(r.width / 2 * sin(a)) + abs(r.height / 2 * cos(a))
    var s = 1.0
    if shrink {
      if ex * 2 > W { s = min(s, W / (ex * 2)) }
      if ey * 2 > H { s = min(s, H / (ey * 2)) }
    }
    var out = r
    if shrink, s < 1 {
      let w = r.width * s, h = r.height * s
      out = CGRect(x: r.midX - w / 2, y: r.midY - h / 2, width: w, height: h)
    }
    let fx = min(W / 2, ex * s), fy = min(H / 2, ey * s)
    let cx = min(max(out.midX, fx), W - fx), cy = min(max(out.midY, fy), H - fy)
    return out.offsetBy(dx: cx - out.midX, dy: cy - out.midY)
  }

  // MARK: the controls

  /// A moment of the clip to look at while cropping.
  private var scrubber: some View {
    HStack(spacing: 10) {
      Text(Self.clock(time - session.range.lowerBound))
      Slider(value: Binding(get: { time }, set: { see($0) }), in: session.range)
        .tint(VA.gold)
        .accessibilityLabel("Moment")
        .accessibilityIdentifier("timeline.cropScrub")
      Text(Self.clock(session.range.upperBound - session.range.lowerBound))
    }
    .font(.caption.monospacedDigit()).foregroundStyle(VA.dim)
  }

  private func see(_ t: Double) {
    time = t
    loading?.cancel()
    loading = Task {
      try? await Task.sleep(for: .milliseconds(60))
      guard !Task.isCancelled, let (img, _) = await CropSession.frame(session.file, at: t, rotate: session.rotate) else { return }
      image = img
    }
  }

  private var shapes: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 8) {
        ForEach(Self.shapes.indices, id: \.self) { i in
          let s = Self.shapes[i]
          Button { pick(i) } label: {
            VStack(spacing: 6) {
              Group {
                if let r = s.ratio {
                  RoundedRectangle(cornerRadius: 2).stroke(VA.text, lineWidth: 1.5)
                    .frame(width: r >= 1 ? 22 : 22 * r, height: r >= 1 ? 22 / r : 22)
                } else {
                  Image(systemName: "crop").font(.system(size: 17))
                }
              }
              .frame(width: 52, height: 44)
              .background(VA.card, in: RoundedRectangle(cornerRadius: 8))
              .overlay { if shape == i { RoundedRectangle(cornerRadius: 8).stroke(VA.text, lineWidth: 2) } }
              Text(s.name).font(.caption2.weight(shape == i ? .semibold : .regular))
                .foregroundStyle(shape == i ? VA.text : VA.dim)
            }
            .foregroundStyle(VA.text)
          }
          .buttonStyle(.plain)
          .accessibilityLabel(s.name)
          .accessibilityAddTraits(shape == i ? .isSelected : [])
          .accessibilityIdentifier("timeline.cropShape." + s.name)
        }
      }
      .padding(.horizontal, 16)
    }
  }

  /// A shape: the biggest box of it about the crop's middle that the picture covers. Custom keeps the box as it is.
  private func pick(_ i: Int) {
    shape = i
    guard let ratio = Self.shapes[i].ratio else { return }
    let w = min(session.size.width, session.size.height * ratio), h = w / ratio
    crop = covered(CGRect(x: crop.midX - w / 2, y: crop.midY - h / 2, width: w, height: h), tilt: tilt)
  }

  private func reset() {
    crop = centred; tilt = 0; shape = 0
  }

  static func clock(_ s: Double) -> String {
    let t = Int(max(0, s).rounded())
    return String(format: "%02d:%02d", t / 60, t % 60)
  }
}

/// Rotate: a ruler of degrees, −30° to 30°, sliding under a fixed mark: a tick every degree, a longer, brighter one and
/// its label every ten.
struct RotateDial: View {
  static let range = -30.0...30.0
  @Binding var value: Double
  @State private var from: Double?
  private let perDegree: CGFloat = 7

  var body: some View {
    GeometryReader { geo in
      let mid = geo.size.width / 2
      ZStack(alignment: .topLeading) {
        ForEach(Int(Self.range.lowerBound)...Int(Self.range.upperBound), id: \.self) { d in
          let x = mid + (CGFloat(d) - value) * perDegree
          if x > -20 && x < geo.size.width + 20 {
            Rectangle().fill(d % 10 == 0 ? VA.text : VA.dim).frame(width: d % 10 == 0 ? 1.5 : 1, height: d % 10 == 0 ? 14 : 10)
              .position(x: x, y: 9)
            if d % 10 == 0 {
              Text(d < 0 ? "−\(-d)°" : "\(d)°").font(.system(size: 10).monospacedDigit()).foregroundStyle(VA.dim).fixedSize()
                .position(x: x, y: 28)
            }
          }
        }
        Capsule().fill(VA.gold).frame(width: 2.5, height: 20).position(x: mid, y: 9)
      }
      .frame(width: geo.size.width, height: geo.size.height)
      .contentShape(Rectangle())
      .gesture(
        DragGesture(minimumDistance: 1)
          .onChanged { g in
            let start = from ?? value
            if from == nil { from = start }
            value = start - Double(g.translation.width / perDegree)
          }
          .onEnded { _ in from = nil }
      )
    }
    .clipped()
    .accessibilityElement()
    .accessibilityLabel("Rotate")
    .accessibilityValue(String(format: "%.1f degrees", value))
    .accessibilityAdjustableAction { d in value += d == .increment ? 1 : -1 }
    .accessibilityIdentifier("timeline.cropRotate")
  }
}
