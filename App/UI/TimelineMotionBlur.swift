// Motion blur on a clip: a panel with Reset, the title and ✓ along its top, then Blur and Blend (0
// to 100, both starting at 0, the number over the knob while it's dragged), Streak (the clip's movement, or a set Angle
// with its slider), Direction (Forward, Backward, Both) and Times (6 times, 4 times, Twice, Once) as menus. Each change
// is one undo step, a drag's whole length one. While the blur is worked out, "Applying motion blur… N %" shows under the
// controls.
import AVFoundation
import CoreImage
import SwiftUI
import VideoAgentCore

struct MotionBlurPanel: View {
  @Bindable var model: TimelineEditorModel
  let done: () -> Void

  private var m: EditDocument.MotionBlur { model.selectedMotionBlur ?? .init() }

  var body: some View {
    VStack(spacing: 0) {
      ZStack {
        Text("Motion blur").font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
        HStack {
          Button { model.setMotionBlur(nil, name: "Reset") } label: {
            Label("Reset", systemImage: "arrow.counterclockwise").font(.footnote)
              .foregroundStyle(model.selectedMotionBlur != nil ? VA.text : VA.dim).frame(minHeight: 44)
          }
          .buttonStyle(.plain)
          .disabled(model.selectedMotionBlur == nil)
          .accessibilityIdentifier("timeline.motionBlur.reset")
          Spacer()
          Button(action: done) {
            Image(systemName: "checkmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(VA.text).frame(width: 44, height: 44)
          }
          .accessibilityLabel("Done")
          .accessibilityIdentifier("timeline.motionBlurDone")
        }
      }
      .padding(.horizontal, 12)
      Rectangle().fill(VA.line).frame(height: 1)
      ScrollView(.vertical, showsIndicators: false) {
        VStack(spacing: 4) {
          row("Blur") {
            MotionBlurSlider(title: "Blur", id: "timeline.motionBlur.blur", value: m.blur ?? 0) { v, editing in
              var n = m; n.blur = v
              if model.selectedMotionBlurIsStill && !model.selectedHasKeyframedMove && n.angle == nil && v > 0 { n.angle = 0 }
              model.setMotionBlur(n, name: "Blur", editing: editing)
            }
          }
          row("Blend") {
            MotionBlurSlider(title: "Blend", id: "timeline.motionBlur.blend", value: m.blend ?? 0) { v, editing in
              var n = m; n.blend = v; model.setMotionBlur(n, name: "Blend", editing: editing)
            }
          }
          row("Streak") {
            choice(m.angle == nil ? "Movement" : "Angle", id: "timeline.motionBlur.mode") {
              Button {
                var n = m; n.angle = nil; model.setMotionBlur(n, name: "Streak")
              } label: {
                if m.angle == nil { Label("Movement", systemImage: "checkmark") } else { Text("Movement") }
              }
              .accessibilityIdentifier("timeline.motionBlur.mode.movement")
              Button {
                var n = m
                if n.angle == nil { n.angle = 0 }
                if (n.blur ?? 0) == 0 { n.blur = 40 }
                model.setMotionBlur(n, name: "Streak")
              } label: {
                if m.angle != nil { Label("Angle", systemImage: "checkmark") } else { Text("Angle") }
              }
              .accessibilityIdentifier("timeline.motionBlur.mode.angle")
            }
          }
          if m.angle != nil {
            row("Angle") {
              MotionBlurAngleSlider(value: m.angle ?? 0) { v, editing in
                var n = m; n.angle = v; model.setMotionBlur(n, name: "Angle", editing: editing)
              }
            }
          }
          row("Direction") {
            choice(MotionBlurs.direction(m).title, id: "timeline.motionBlur.direction") {
              ForEach(MotionBlurs.Direction.allCases, id: \.self) { d in
                Button { var n = m; n.direction = d.rawValue; model.setMotionBlur(n, name: "Direction") } label: {
                  if MotionBlurs.direction(m) == d { Label(d.title, systemImage: "checkmark") } else { Text(d.title) }
                }
                .accessibilityIdentifier("timeline.motionBlur.direction." + d.rawValue)
              }
            }
          }
          row("Times") {
            choice(MotionBlurs.timesTitle(MotionBlurs.passes(m)), id: "timeline.motionBlur.times") {
              ForEach(MotionBlurs.times, id: \.self) { n in
                Button { var x = m; x.times = n; model.setMotionBlur(x, name: "Times") } label: {
                  if MotionBlurs.passes(m) == n { Label(MotionBlurs.timesTitle(n), systemImage: "checkmark") } else { Text(MotionBlurs.timesTitle(n)) }
                }
                .accessibilityIdentifier("timeline.motionBlur.times.\(n)")
              }
            }
          }
          if let w = model.motionWorking {
            HStack(spacing: 8) {
              ProgressView(value: w).tint(VA.gold).frame(maxWidth: 120)
              Text("Applying motion blur… \(Int((w * 100).rounded())) %").font(.caption.monospacedDigit()).foregroundStyle(VA.dim)
            }
            .padding(.top, 6)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("timeline.motionBlur.working")
          }
          #if DEBUG
          MotionBlurProbe(model: model)
          #endif
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
      }
    }
    .background(VA.card)
  }

  private func row<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
    HStack(spacing: 14) {
      Text(title).font(.subheadline).foregroundStyle(VA.text).frame(width: 78, alignment: .leading)
      content()
    }
    .frame(minHeight: 50)
  }

  /// A menu button on the right of a row: its choice and a small triangle.
  private func choice<C: View>(_ shown: String, id: String, @ViewBuilder _ items: () -> C) -> some View {
    HStack {
      Spacer(minLength: 0)
      Menu { items() } label: {
        HStack(spacing: 4) {
          Text(shown).font(.subheadline)
          Image(systemName: "arrowtriangle.up.fill").font(.system(size: 7))
        }
        .foregroundStyle(VA.text).frame(width: 128, height: 40)
        .background(VA.text.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
      }
      .accessibilityLabel(id.hasSuffix("direction") ? "Direction" : id.hasSuffix("mode") ? "Streak" : "Times")
      .accessibilityValue(shown)
      .accessibilityIdentifier(id)
    }
  }
}

/// A -180° to 180° slider for directional streak angle on a still or cut-out.
struct MotionBlurAngleSlider: View {
  let value: Double
  let change: (Double, Bool) -> Void
  @State private var dragging = false
  @State private var latest: Double?
  private let knob: CGFloat = 22

  var body: some View {
    GeometryReader { geo in
      let w = max(1, geo.size.width - knob)
      let shown = latest ?? value
      let x = { (v: Double) in knob / 2 + w * CGFloat((v + 180) / 360) }
      ZStack(alignment: .leading) {
        Capsule().fill(VA.text.opacity(0.18)).frame(height: 3).padding(.horizontal, knob / 2)
        Circle().fill(VA.text.opacity(0.35)).frame(width: 5, height: 5).position(x: x(0), y: geo.size.height / 2)
        Circle().fill(.white).frame(width: knob, height: knob).offset(x: x(shown) - knob / 2)
        if dragging {
          Text("\(Int(shown.rounded()))°").font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(.black)
            .padding(.horizontal, 6).padding(.vertical, 2).background(.white, in: Capsule())
            .fixedSize().position(x: x(shown), y: -14)
        }
      }
      .frame(height: geo.size.height)
      .contentShape(Rectangle())
      .gesture(
        DragGesture(minimumDistance: 0)
          .onChanged { g in
            dragging = true
            let raw = (Double((g.location.x - knob / 2) / w) * 360 - 180).rounded()
            let clamped = min(180, max(-180, raw))
            latest = clamped
            change(clamped, true)
          }
          .onEnded { g in
            dragging = false
            let raw = (Double((g.location.x - knob / 2) / w) * 360 - 180).rounded()
            let final = latest ?? min(180, max(-180, raw))
            latest = nil
            change(final, false)
          }
      )
    }
    .frame(height: 30)
    .accessibilityElement()
    .accessibilityLabel("Angle")
    .accessibilityValue("\(Int(value.rounded())) degrees")
    .accessibilityAdjustableAction { d in change(min(180, max(-180, value + (d == .increment ? 15 : -15))), false) }
    .accessibilityIdentifier("timeline.motionBlur.angle")
  }
}

/// A 0 to 100 slider, whole numbers, the number over the knob while it's dragged.
struct MotionBlurSlider: View {
  let title: String
  let id: String
  let value: Double
  let change: (Double, Bool) -> Void
  @State private var dragging = false
  @State private var latest: Double?
  private let knob: CGFloat = 22

  var body: some View {
    GeometryReader { geo in
      let w = max(1, geo.size.width - knob)
      let shown = latest ?? value
      let x = { (v: Double) in knob / 2 + w * CGFloat(v / 100) }
      ZStack(alignment: .leading) {
        Capsule().fill(VA.text.opacity(0.18)).frame(height: 3).padding(.horizontal, knob / 2)
        Capsule().fill(VA.gold).frame(width: max(0, x(shown) - knob / 2), height: 3).offset(x: knob / 2)
        Circle().fill(.white).frame(width: knob, height: knob).offset(x: x(shown) - knob / 2)
        if dragging {
          Text("\(Int(shown))").font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(.black)
            .padding(.horizontal, 6).padding(.vertical, 2).background(.white, in: Capsule())
            .fixedSize().position(x: x(shown), y: -14)
        }
      }
      .frame(height: geo.size.height)
      .contentShape(Rectangle())
      .gesture(
        DragGesture(minimumDistance: 0)
          .onChanged { g in
            dragging = true
            let clamped = min(100, max(0, (Double((g.location.x - knob / 2) / w) * 100).rounded()))
            latest = clamped
            change(clamped, true)
          }
          .onEnded { g in
            dragging = false
            let final = latest ?? min(100, max(0, (Double((g.location.x - knob / 2) / w) * 100).rounded()))
            latest = nil
            change(final, false)
          }
      )
    }
    .frame(height: 30)
    .accessibilityElement()
    .accessibilityLabel(title)
    .accessibilityValue("\(Int(value))")
    .accessibilityAdjustableAction { d in change(min(100, max(0, value + (d == .increment ? 10 : -10))), false) }
    .accessibilityIdentifier(id)
  }
}

/// The box over the editor while Motion blur is applied after ✓: the progress, its advice, × (stop) and Minimize.
struct MotionBlurBox: View {
  @Bindable var model: TimelineEditorModel

  var body: some View {
    ZStack {
      Color.black.opacity(0.55).ignoresSafeArea()
      VStack(spacing: 14) {
        HStack {
          Spacer()
          Button { model.stopMotionBlur() } label: {
            Image(systemName: "xmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(VA.text).frame(width: 36, height: 36)
          }
          .accessibilityLabel("Stop")
          .accessibilityIdentifier("timeline.motionBlurBox.stop")
        }
        Text("Applying motion blur… \(Int(((model.motionWorking ?? 1) * 100).rounded())) %")
          .font(.headline.monospacedDigit()).foregroundStyle(VA.text)
        Text("Shorten your video to reduce processing time").font(.footnote).foregroundStyle(VA.dim).multilineTextAlignment(.center)
        Button { model.motionBox = false } label: {
          Text("Minimize").font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
            .frame(maxWidth: .infinity, minHeight: 44).background(VA.text.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        }
        .accessibilityIdentifier("timeline.motionBlurBox.minimize")
      }
      .padding(.horizontal, 20).padding(.bottom, 20).padding(.top, 8)
      .frame(maxWidth: 300)
      .background(VA.card, in: RoundedRectangle(cornerRadius: 16))
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("timeline.motionBlurBox")
    }
  }
}

#if DEBUG
/// UI tests only (-uiTestSmearProbe): a sped-up piece with Motion blur in the playing preview against the saved video at
/// the same moment. Halfway through the first such piece: the preview's frame as it plays (its own composition with the
/// piece's smeared copy, SmearedFootage), and its old stretched smear (a
/// still of the preview, which plays no copy), each against the saved video's frame (Renderer.frame(at:), the save's
/// smear from the frames passed: MotionBlurPassingRenderTests), as the mean grey difference in ten-thousandths. "waiting"
/// until the copy's made. In an invisible element's value.
struct SmearProbe: View {
  let model: TimelineEditorModel
  @State private var value = "-"
  static let on = ProcessInfo.processInfo.arguments.contains("-uiTestSmearProbe") || overlay
  /// -uiTestOverlaySmearProbe: the first sped-up video overlay with Motion blur instead (overlaySmearProbe).
  static let overlay = ProcessInfo.processInfo.arguments.contains("-uiTestOverlaySmearProbe")

  var body: some View {
    Color.clear.frame(width: 1, height: 1)
      .accessibilityElement()
      .accessibilityLabel("Smear")
      .accessibilityValue(value)
      .accessibilityIdentifier("timeline.motionBlur.smearProbe")
      .task {
        while !Task.isCancelled {
          // (read again until the overlay's player has its copy: plays=0 a moment after it's made)
          if value == "-" || value == "waiting" || value.hasPrefix("plays=0") { value = await (Self.overlay ? model.overlaySmearProbe() : model.smearProbe()) ?? "-" }
          // (then, once no overlay wants a smeared copy, what a reversed one's player went back to)
          else if Self.overlay, let plain = model.overlayPlainProbe() { value = plain }
          try? await Task.sleep(for: .seconds(1))
        }
      }
  }

  /// A frame's grey values on a 90 by 160 grid.
  static func grid(_ img: CGImage) -> [Double] {
    let w = 90, h = 160
    var px = [UInt8](repeating: 0, count: w * h * 4)
    guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [] }
    ctx.interpolationQuality = .medium
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    return (0..<(w * h)).map { i -> Double in
      let o = i * 4
      let sum = Double(px[o]) + Double(px[o + 1]) + Double(px[o + 2])
      return sum / 3.0
    }
  }
  static func difference(_ a: CGImage, _ b: CGImage) -> Int {
    let x = grid(a), y = grid(b)
    guard !x.isEmpty, x.count == y.count else { return -1 }
    return Int((zip(x, y).reduce(0) { $0 + abs($1.0 - $1.1) } / Double(x.count) / 255 * 10_000).rounded())
  }
}

extension TimelineEditorModel {
  /// SmearProbe's reading: "copies=n preview=d stretched=s", or "waiting".
  func smearProbe() async -> String? {
    let media = store.media, made = smoothedToPlay(media)
    guard let i = cut.pieces.indices.first(where: { smearSource($0, media: media) != nil }) else { return nil }
    guard made[i] != nil, let now = try? currentDocument() else { return "waiting" }
    let t = cut.starts[i] + cut.pieces[i].length / 2, size = CGSize(width: 180, height: 320)
    guard let built = await TimelinePreview.build(cut: cut, media: media, doc: doc, look: look, size: size, smoothed: made, smeared: smearedAmong(made)) else { return nil }
    let g = AVAssetImageGenerator(asset: built.item.asset)
    g.videoComposition = built.videoComposition
    g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
    guard let playing = try? await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image,
          let stretched = await TimelinePreview.still(cut: cut, media: media, doc: doc, look: look, at: t, size: size),
          let saved = try? await Renderer(now, media: media).frame(at: t, scale: Double(size.width) / Double(max(1, now.format.width))) else { return nil }
    return "copies=\(built.smoothed) preview=\(SmearProbe.difference(playing, saved)) stretched=\(SmearProbe.difference(stretched, saved))"
  }
}

extension TimelineEditorModel {
  /// SmearProbe's reading for the first sped-up video overlay with Motion blur (-uiTestOverlaySmearProbe), halfway
  /// through it: "plays=1|0 preview=d stretched=s", whether its player plays its smeared copy, and the copy's frame there
  /// and the preview's old smear (its footage's frame smeared by that frame's movement stretched by the speed; sharp for
  /// a clip with the edit's extra turn, as the preview drew it) against the saved video's frame. A reversed one's copy is
  /// made from its reversed copy, played forwards (its frames and movement the reversed copy's); a turned clip's copy is
  /// written unturned, as its player shows it, and is turned here as the saved video turns it.
  func overlaySmearProbe() async -> String? {
    let media = store.media
    guard let o = cut.clipOverlays.first(where: { clipOverlaySmearSource($0, media: media) != nil }),
          let s = clipOverlaySmearSource(o, media: media), let mb = o.motionBlur else { return nil }
    guard let copy = clipOverlaySmeared(o, media: media), let now = try? currentDocument() else { return "waiting" }
    let item = clipOverlayPlayers[clipOverlayPlayerKey(o)]?.currentItem?.asset as? AVURLAsset
    let t = o.from + o.length / 2, size = CGSize(width: 180, height: 320)
    func frame(_ url: URL, _ at: Double) async -> CGImage? {
      let g = AVAssetImageGenerator(asset: AVURLAsset(url: url))
      g.appliesPreferredTrackTransform = true
      g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
      return try? await g.image(at: CMTime(seconds: at, preferredTimescale: 600)).image
    }
    // (the edit's extra turn, clockwise, as the saved video turns the picture)
    let context = CIContext()
    func turned(_ img: CIImage) -> CGImage? {
      let o: CGImagePropertyOrientation = s.rotate == 90 ? .right : s.rotate == 180 ? .down : s.rotate == 270 ? .left : .up
      let r = img.oriented(o)
      return context.createCGImage(r, from: r.extent)
    }
    // (the second of the file the copy is made from: its footage's, a reversed one's copy's)
    let st = s.piece.source(at: t - o.from)
    guard let playing = await frame(copy, t - o.from).flatMap({ turned(CIImage(cgImage: $0)) }), let raw = await frame(s.file, st),
          let saved = try? await Renderer(now, media: media).frame(at: t, scale: Double(size.width) / Double(max(1, now.format.width))) else { return nil }
    let smeared = s.rotate != 0 ? CIImage(cgImage: raw)
      : MotionBlurs.applied(CIImage(cgImage: raw), mb, field: MotionFields.field(s.file, rotate: 0, at: st), outputScale: 0.5, rate: o.speed)
    guard let stretched = turned(smeared.cropped(to: CIImage(cgImage: raw).extent)) else { return nil }
    return "plays=\(item?.url == copy ? 1 : 0) preview=\(SmearProbe.difference(playing, saved)) stretched=\(SmearProbe.difference(stretched, saved))"
  }

  /// Once no video overlay wants a smeared copy (its Motion blur reset): "plain=reversed" when the first reversed one's
  /// player plays its reversed copy again, "plain=other" when it plays anything else (its footage forwards), nil before.
  func overlayPlainProbe() -> String? {
    let media = store.media
    guard !cut.clipOverlays.contains(where: { clipOverlaySmearSource($0, media: media) != nil }),
          let o = cut.clipOverlays.first(where: { $0.reversed && !$0.photo }), let r = clipOverlayReversed(o),
          clipOverlayItemKeys[clipOverlayPlayerKey(o), default: "x"].isEmpty,
          let item = clipOverlayPlayers[clipOverlayPlayerKey(o)]?.currentItem?.asset as? AVURLAsset else { return nil }
    return "plain=" + (item.url == r.file ? "reversed" : "other")
  }
}

/// UI tests only (-uiTestMotionProbe): how sharp the preview's picture is at the playhead, drawn through the preview's own
/// composition, as the summed squared steps along its middle rows; Motion blur
/// lowers it. In the panel as an invisible element's value.
struct MotionBlurProbe: View {
  let model: TimelineEditorModel
  @State private var value = "-"
  static let on = ProcessInfo.processInfo.arguments.contains("-uiTestMotionProbe")

  var body: some View {
    if Self.on {
      Color.clear.frame(width: 1, height: 1)
        .accessibilityElement()
        .accessibilityLabel("Sharpness")
        .accessibilityValue(value)
        .accessibilityIdentifier("timeline.motionBlur.probe")
        .task(id: "\(String(describing: model.selectedMotionBlur))|\(model.motionWorking == nil)") {
          guard model.motionWorking == nil, let img = await model.previewStill(size: CGSize(width: 270, height: 480)) else { value = "-"; return }
          value = String(Int(Self.sharpness(img).rounded()))
        }
    }
  }

  static func sharpness(_ img: CGImage) -> Double {
    let w = img.width, h = img.height
    var px = [UInt8](repeating: 0, count: w * h * 4)
    guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    var sum = 0.0
    for y in stride(from: h / 4, to: 3 * h / 4, by: 4) {
      for x in 1..<w {
        let a = (y * w + x) * 4, b = a - 4
        let d = Double(Int(px[a + 1]) - Int(px[b + 1]))
        sum += d * d                                   // (squared: a softened edge has the same total step, less steep)
      }
    }
    return sum / 1000
  }
}
#endif
