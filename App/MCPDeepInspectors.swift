// On-device sensory, Quick Brush cutout, and live co-pilot MCP handlers (`inspect_audio_mix`, `inspect_color_scopes`,
// `smart_cutout_brush`, `focus_editor`). Runs on the device holding the project's footage.
import Foundation
import AVFoundation
import CoreGraphics
import CoreImage
import VideoAgentCore

enum MCPDeepInspectors {
  private static let maskContext = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])

  // MARK: - 1. Audio Mix Loudness & Speech Margin Inspector

  @MainActor
  static func inspectAudioMix(_ args: [String: Any], store: ProjectStore, overrideDoc: EditDocument? = nil) async throws -> [[String: Any]] {
    let baseDoc: EditDocument
    if let overrideDoc {
      baseDoc = overrideDoc
    } else {
      guard store.hasEdit else {
        throw DeviceTools.ToolError(errorDescription: "no edit yet: create an edit first to inspect the audio mix")
      }
      baseDoc = try store.editDocument()
    }
    let doc = baseDoc.resolvingPhotos(store.media)
    let media = store.media
    let fromArg = (args["from"] as? Double) ?? (args["from"] as? Int).map(Double.init)
    let toArg = (args["to"] as? Double) ?? (args["to"] as? Int).map(Double.init)

    let report = try await Task.detached(priority: .userInitiated) {
      let renderer = Renderer(doc, media: media)
      return try await renderer.inspectAudioMix(from: fromArg, to: toArg)
    }.value

    let r1 = { (v: Double) in (v * 10).rounded() / 10 }
    let r2 = { (v: Double) in (v * 100).rounded() / 100 }
    let limiterPct = (report.limiterTouched * 1000).rounded() / 10

    var recommendations: [String] = []
    if report.integratedLufs <= -69.5 {
      recommendations.append("The inspected timeline window is completely silent.")
    } else {
      if report.integratedLufs < -20.0 {
        recommendations.append("Overall loudness (\(r1(report.integratedLufs)) LUFS) is quiet for social video (-16 to -14 LUFS is typical); raise clip or voice-over gainDb.")
      } else if report.integratedLufs > -11.0 {
        recommendations.append("Overall loudness (\(r1(report.integratedLufs)) LUFS) is hot; lower loud stems so the mix breathes.")
      }
      if report.clippingSamples > 0 || limiterPct > 5.0 {
        recommendations.append("Pre-limiter peaks hit \(r1(report.samplePeakDb)) dBFS (\(limiterPct)% of 20 ms blocks limited > 1 dB); pull overlapping music/SFX or boosted clips down by 2–4 dB.")
      }
      if report.maskedSegmentCount > 0 {
        recommendations.append("Background music or SFX masks spoken lines (< 6 dB speech margin) in \(report.maskedSegmentCount) second(s); duck music `gainDb` or add volume keyframes during speech.")
      }
      if !report.silenceGaps.isEmpty {
        recommendations.append("Found \(report.silenceGaps.count) dead-air gap(s) >= 0.4 s; consider `timeline_edit_ops` `ripple_delete_range` if unintentional.")
      }
    }

    let payload: [String: Any] = [
      "from": r2(report.from),
      "to": r2(report.to),
      "duration": r2(report.to - report.from),
      "integratedLufs": r1(report.integratedLufs),
      "speechLufs": r1(report.speechLufs),
      "musicAndSfxLufs": r1(report.musicAndSfxLufs),
      "samplePeakDb": r1(report.samplePeakDb),
      "postLimiterPeakDb": r1(report.postLimiterPeakDb),
      "limiterTouchedPct": limiterPct,
      "clippingSamples": report.clippingSamples,
      "silenceGaps": report.silenceGaps.map { ["from": r2($0.from), "to": r2($0.to), "duration": r2($0.to - $0.from)] },
      "maskedSegmentCount": report.maskedSegmentCount,
      "segments": report.segments.map { seg in
        var d: [String: Any] = [
          "from": r2(seg.from),
          "to": r2(seg.to),
          "mixDb": r1(seg.mixDb),
          "speechDb": r1(seg.speechDb),
          "musicAndSfxDb": r1(seg.musicAndSfxDb),
          "masked": seg.masked
        ]
        if let m = seg.speechMarginDb { d["speechMarginDb"] = r1(m) }
        return d
      },
      "recommendations": recommendations
    ]
    let json = String(data: try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]), encoding: .utf8) ?? "{}"
    return [["type": "text", "text": json]]
  }

  // MARK: - 2. Color Scopes, Skin-Tone Vector & Shot-Match Inspector

  private struct ScopeMetrics: Sendable {
    let at: Double
    let width: Int
    let height: Int
    let lumaMean: Double
    let lumaP5: Double
    let lumaP50: Double
    let lumaP95: Double
    let lumaHistogram16: [Double]
    let clippedShadowsPct: Double
    let clippedHighlightsPct: Double
    let rMean: Double
    let gMean: Double
    let bMean: Double
    let warmth: Double
    let tintBalance: Double
    let satMean: Double
    let satP95: Double
    let skinPixelSharePct: Double
    let skinHueDeg: Double?
    let skinDriftDeg: Double?
    let columnR: [Double]
    let columnG: [Double]
    let columnB: [Double]
    let columnLumaHi: [Double]
    let columnLumaLo: [Double]
  }

  @MainActor
  static func inspectColorScopes(
    _ args: [String: Any],
    store: ProjectStore,
    overrideDoc: EditDocument? = nil,
    encodeJPEG: (CGImage, Double) throws -> [String: Any]
  ) async throws -> [[String: Any]] {
    let requestedClip = (args["clip"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    let rawClipID = (requestedClip?.isEmpty == false) ? requestedClip : nil
    let rawTimes = (args["times"] as? [Any])?.compactMap { ($0 as? Double) ?? ($0 as? Int).map(Double.init) }

    var frames: [(at: Double, image: CGImage)] = []
    var sourceLabel = "edit"

    if let clipID = rawClipID {
      guard let item = store.clips.first(where: { $0.id == clipID }) else {
        throw DeviceTools.ToolError(errorDescription: "unknown clip \(clipID)")
      }
      let analysis = store.analysis(for: clipID)
      let kind = analysis?.kind ?? item.kind
      guard kind != .audio else {
        throw DeviceTools.ToolError(errorDescription: "\(clipID) is audio; it has no video frames")
      }
      sourceLabel = "clip:\(clipID)"
      let dur = max(0, analysis?.duration ?? 0)
      let extraRot = (overrideDoc ?? (try? store.editDocument()))?.clips[clipID]?.rotate ?? 0
      let sampleTimes: [Double]
      if kind == .photo {
        sampleTimes = [0]
      } else if let rawTimes, !rawTimes.isEmpty {
        sampleTimes = Array(rawTimes.prefix(8)).map { min(max(0, $0), max(0, dur - 0.05)) }
      } else if dur <= 0.5 {
        sampleTimes = [0]
      } else {
        sampleTimes = [0.15 * dur, 0.5 * dur, 0.85 * dur]
      }
      for t in sampleTimes {
        if kind == .photo {
          guard let cg = PhotoLoader.load(item.file, maxSide: 540) else {
            throw DeviceTools.ToolError(errorDescription: "couldn't decode photo \(clipID)")
          }
          frames.append((t, cg))
        } else {
          guard let cg = try? await Frames.deliveredStill(AVURLAsset(url: item.file), at: t, maxSide: 540, extraRotation: extraRot) else {
            throw DeviceTools.ToolError(errorDescription: "couldn't decode \(clipID) at \(String(format: "%.2f", t)) s")
          }
          frames.append((t, cg))
        }
      }
    } else {
      let baseDoc: EditDocument
      if let overrideDoc {
        baseDoc = overrideDoc
      } else {
        guard store.hasEdit else {
          throw DeviceTools.ToolError(errorDescription: "no edit yet: pass `clip` to inspect raw footage or create an edit first")
        }
        baseDoc = try store.editDocument()
      }
      let doc = baseDoc.resolvingPhotos(store.media)
      let media = store.media
      let dur = max(0.05, doc.duration)
      let sampleTimes: [Double]
      if let rawTimes, !rawTimes.isEmpty {
        sampleTimes = Array(rawTimes.prefix(8)).map { min(max(0, $0), max(0, dur - 0.04)) }
      } else if dur <= 1.0 {
        sampleTimes = [dur * 0.5]
      } else {
        let count = min(4, max(2, Int(dur.rounded())))
        sampleTimes = (0..<count).map { i in dur * (Double(i) + 0.5) / Double(count) }
      }
      frames = try await Task.detached(priority: .userInitiated) {
        let renderer = Renderer(doc, media: media)
        var out: [(Double, CGImage)] = []
        let maxDim = Double(max(doc.format.width, doc.format.height, 1))
        let scale = min(0.5, max(0.2, 480.0 / maxDim))
        for t in sampleTimes {
          let cg = try await renderer.frame(at: t, scale: scale)
          out.append((t, cg))
        }
        return out
      }.value
    }

    guard !frames.isEmpty else {
      throw DeviceTools.ToolError(errorDescription: "no frames available for colour scope inspection")
    }

    let refIdx = min(max(0, (args["referenceIndex"] as? Int) ?? 0), frames.count - 1)
    let computed = try await Task.detached(priority: .userInitiated) { () throws -> ([ScopeMetrics], CGImage) in
      let metrics = try frames.map { try Self.measureFrameScopes(at: $0.at, image: $0.image) }
      let strip = try Self.drawScopeStrip(frames: frames, metrics: metrics)
      return (metrics, strip)
    }.value

    let r2 = { (v: Double) in (v * 100).rounded() / 100 }
    let r3 = { (v: Double) in (v * 1000).rounded() / 1000 }
    let ref = computed.0[refIdx]

    var deltas: [[String: Any]] = []
    for (idx, m) in computed.0.enumerated() where idx != refIdx {
      // Translate luma/contrast/WB/saturation offsets into VidAgent Adjust grade slider deltas (-1..1).
      let expDelta = max(-1.0, min(1.0, (ref.lumaP50 - m.lumaP50) * 1.35))
      let refSpan = max(0.08, ref.lumaP95 - ref.lumaP5)
      let curSpan = max(0.08, m.lumaP95 - m.lumaP5)
      let contrastDelta = max(-0.6, min(0.6, (refSpan - curSpan) / refSpan * 0.5))
      let tempDelta = max(-0.8, min(0.8, (ref.warmth - m.warmth) * 1.8))
      let tintDelta = max(-0.8, min(0.8, (ref.tintBalance - m.tintBalance) * 2.0))
      let satDelta = max(-0.8, min(0.8, (ref.satMean - m.satMean) * 1.5))
      deltas.append([
        "frameIndex": idx,
        "at": r2(m.at),
        "againstReferenceIndex": refIdx,
        "lumaMedianDiff": r3(m.lumaP50 - ref.lumaP50),
        "warmthDiff": r3(m.warmth - ref.warmth),
        "saturationDiff": r3(m.satMean - ref.satMean),
        "suggestedAdjust": [
          "exposure": r2(expDelta),
          "contrast": r2(contrastDelta),
          "temperature": r2(tempDelta),
          "tint": r2(tintDelta),
          "saturation": r2(satDelta)
        ]
      ])
    }

    let framePayloads: [[String: Any]] = computed.0.enumerated().map { idx, m in
      var skin: [String: Any] = ["pixelSharePct": r2(m.skinPixelSharePct)]
      if let hue = m.skinHueDeg, let drift = m.skinDriftDeg {
        skin["meanHueDeg"] = r2(hue)
        skin["driftFromSkinLineDeg"] = r2(drift)
      }
      return [
        "index": idx,
        "at": r2(m.at),
        "size": [m.width, m.height],
        "luma": [
          "mean": r3(m.lumaMean),
          "p5": r3(m.lumaP5),
          "p50": r3(m.lumaP50),
          "p95": r3(m.lumaP95),
          "clippedShadowsPct": r2(m.clippedShadowsPct),
          "clippedHighlightsPct": r2(m.clippedHighlightsPct),
          "histogram16": m.lumaHistogram16.map(r3)
        ],
        "rgbBalance": [
          "rMean": r3(m.rMean),
          "gMean": r3(m.gMean),
          "bMean": r3(m.bMean),
          "warmth": r3(m.warmth),
          "tintBalance": r3(m.tintBalance)
        ],
        "saturation": [
          "mean": r3(m.satMean),
          "p95": r3(m.satP95)
        ],
        "skinTone": skin
      ]
    }

    let payload: [String: Any] = [
      "source": sourceLabel,
      "referenceIndex": refIdx,
      "frames": framePayloads,
      "shotMatchDeltas": deltas,
      "panels": "top row = sampled frames; bottom row = Luma 5-95% band (white) + RGB Parade column means (red/green/blue)"
    ]
    let json = String(data: try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]), encoding: .utf8) ?? "{}"
    return [try encodeJPEG(computed.1, 0.82), ["type": "text", "text": json]]
  }

  private nonisolated static func measureFrameScopes(at: Double, image: CGImage) throws -> ScopeMetrics {
    let maxSide = 256.0
    let scale = min(1.0, maxSide / Double(max(image.width, image.height, 1)))
    let w = max(8, Int((Double(image.width) * scale).rounded()))
    let h = max(8, Int((Double(image.height) * scale).rounded()))
    var rgba = [UInt8](repeating: 0, count: w * h * 4)
    let ok = rgba.withUnsafeMutableBytes { buf -> Bool in
      guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
            let ctx = CGContext(
              data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
              space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
      ctx.interpolationQuality = .medium
      ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
      return true
    }
    guard ok else {
      throw DeviceTools.ToolError(errorDescription: "couldn't rasterize frame for scope measurement")
    }

    let total = w * h
    var lumas = [Double](repeating: 0, count: total)
    var sats = [Double](repeating: 0, count: total)
    var hist16 = [Double](repeating: 0, count: 16)
    var rSum = 0.0, gSum = 0.0, bSum = 0.0, lSum = 0.0, sSum = 0.0
    var clipLo = 0, clipHi = 0
    var skinCount = 0
    var skinCos = 0.0, skinSin = 0.0

    let cols = 48
    var colR = [Double](repeating: 0, count: cols)
    var colG = [Double](repeating: 0, count: cols)
    var colB = [Double](repeating: 0, count: cols)
    var colN = [Int](repeating: 0, count: cols)
    var colLumas = Array(repeating: [Double](), count: cols)

    for y in 0..<h {
      for x in 0..<w {
        let idx = y * w + x
        let p = idx * 4
        let r = Double(rgba[p]) / 255.0
        let g = Double(rgba[p + 1]) / 255.0
        let b = Double(rgba[p + 2]) / 255.0
        let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
        lumas[idx] = luma
        lSum += luma
        rSum += r; gSum += g; bSum += b
        if luma < 0.02 { clipLo += 1 }
        if luma > 0.98 { clipHi += 1 }
        let bin = min(15, max(0, Int(luma * 16.0)))
        hist16[bin] += 1

        let cMax = max(r, max(g, b))
        let cMin = min(r, min(g, b))
        let delta = cMax - cMin
        let sat = cMax > 1e-5 ? delta / cMax : 0
        sats[idx] = sat
        sSum += sat

        // Physiological skin-tone gate in sRGB / HSV (hues 0..46 deg, moderate saturation & non-clipped luma).
        if delta > 0.04, r > g, g > b * 0.82, luma > 0.12, luma < 0.92, sat >= 0.14, sat <= 0.68 {
          var hue = 60.0 * ((g - b) / delta)
          if hue < 0 { hue += 360.0 }
          if hue <= 46.0 || hue >= 348.0 {
            skinCount += 1
            let rad = hue * .pi / 180.0
            skinCos += cos(rad)
            skinSin += sin(rad)
          }
        }

        let c = min(cols - 1, x * cols / w)
        colR[c] += r; colG[c] += g; colB[c] += b; colN[c] += 1
        colLumas[c].append(luma)
      }
    }

    let sortedLuma = lumas.sorted()
    let sortedSat = sats.sorted()
    func pct(_ arr: [Double], _ q: Double) -> Double {
      guard !arr.isEmpty else { return 0 }
      let pos = min(arr.count - 1, max(0, Int((Double(arr.count - 1) * q).rounded())))
      return arr[pos]
    }
    let invN = 1.0 / Double(max(1, total))
    let rMean = rSum * invN, gMean = gSum * invN, bMean = bSum * invN
    let skinShare = Double(skinCount) * invN * 100.0
    var skinHue: Double? = nil
    var skinDrift: Double? = nil
    if skinCount >= max(12, total / 200) {
      var deg = atan2(skinSin, skinCos) * 180.0 / .pi
      if deg < 0 { deg += 360.0 }
      skinHue = deg
      // Natural skin-tone vector sits around ~18 deg hue in sRGB (+ drift = yellow/greenish, - drift = magenta/reddish).
      var diff = deg - 18.0
      if diff > 180 { diff -= 360 }
      if diff < -180 { diff += 360 }
      skinDrift = diff
    }

    var colLumaLo = [Double](repeating: 0, count: cols)
    var colLumaHi = [Double](repeating: 0, count: cols)
    for c in 0..<cols {
      let n = Double(max(1, colN[c]))
      colR[c] /= n; colG[c] /= n; colB[c] /= n
      let sl = colLumas[c].sorted()
      colLumaLo[c] = pct(sl, 0.08)
      colLumaHi[c] = pct(sl, 0.92)
    }

    return ScopeMetrics(
      at: at,
      width: image.width,
      height: image.height,
      lumaMean: lSum * invN,
      lumaP5: pct(sortedLuma, 0.05),
      lumaP50: pct(sortedLuma, 0.50),
      lumaP95: pct(sortedLuma, 0.95),
      lumaHistogram16: hist16.map { $0 * invN },
      clippedShadowsPct: Double(clipLo) * invN * 100.0,
      clippedHighlightsPct: Double(clipHi) * invN * 100.0,
      rMean: rMean,
      gMean: gMean,
      bMean: bMean,
      warmth: rMean - bMean,
      tintBalance: gMean - 0.5 * (rMean + bMean),
      satMean: sSum * invN,
      satP95: pct(sortedSat, 0.95),
      skinPixelSharePct: skinShare,
      skinHueDeg: skinHue,
      skinDriftDeg: skinDrift,
      columnR: colR,
      columnG: colG,
      columnB: colB,
      columnLumaHi: colLumaHi,
      columnLumaLo: colLumaLo
    )
  }

  private nonisolated static func drawScopeStrip(frames: [(at: Double, image: CGImage)], metrics: [ScopeMetrics]) throws -> CGImage {
    let count = frames.count
    let cellW = 240
    let thumbH = 150
    let scopeH = 120
    let pad = 8
    let totalW = count * cellW + (count + 1) * pad
    let totalH = thumbH + scopeH + pad * 3

    guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
          let ctx = CGContext(
            data: nil, width: totalW, height: totalH, bitsPerComponent: 8, bytesPerRow: 0,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
          ) else {
      throw DeviceTools.ToolError(errorDescription: "couldn't allocate colour scope canvas")
    }
    ctx.setFillColor(red: 0.06, green: 0.06, blue: 0.08, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: totalW, height: totalH))

    for i in 0..<count {
      let x0 = pad + i * (cellW + pad)
      let thumbY = scopeH + pad * 2
      let img = frames[i].image
      let aspect = Double(img.width) / Double(max(1, img.height))
      let boxAspect = Double(cellW) / Double(thumbH)
      let drawW: Double
      let drawH: Double
      if aspect > boxAspect {
        drawW = Double(cellW); drawH = Double(cellW) / aspect
      } else {
        drawH = Double(thumbH); drawW = Double(thumbH) * aspect
      }
      ctx.setFillColor(red: 0.11, green: 0.11, blue: 0.14, alpha: 1)
      ctx.fill(CGRect(x: x0, y: thumbY, width: cellW, height: thumbH))
      ctx.draw(img, in: CGRect(
        x: Double(x0) + (Double(cellW) - drawW) / 2,
        y: Double(thumbY) + (Double(thumbH) - drawH) / 2,
        width: drawW,
        height: drawH
      ))

      // Scope plot area (bottom row: y from `pad` to `pad + scopeH`)
      let sy = Double(pad)
      let sh = Double(scopeH)
      ctx.setFillColor(red: 0.09, green: 0.09, blue: 0.12, alpha: 1)
      ctx.fill(CGRect(x: x0, y: pad, width: cellW, height: scopeH))

      // IRE graticule lines (25%, 50%, 75%)
      ctx.setStrokeColor(red: 0.25, green: 0.25, blue: 0.30, alpha: 0.65)
      ctx.setLineWidth(1)
      for g in [0.25, 0.50, 0.75] {
        let gy = sy + g * sh
        ctx.move(to: CGPoint(x: Double(x0), y: gy))
        ctx.addLine(to: CGPoint(x: Double(x0 + cellW), y: gy))
        ctx.strokePath()
      }

      let m = metrics[i]
      let cols = m.columnR.count
      // Luma 8..92% vertical bars
      ctx.setStrokeColor(red: 0.88, green: 0.88, blue: 0.92, alpha: 0.28)
      ctx.setLineWidth(max(1.5, Double(cellW) / Double(cols) * 0.7))
      for c in 0..<cols {
        let cx = Double(x0) + (Double(c) + 0.5) / Double(cols) * Double(cellW)
        ctx.move(to: CGPoint(x: cx, y: sy + m.columnLumaLo[c] * sh))
        ctx.addLine(to: CGPoint(x: cx, y: sy + m.columnLumaHi[c] * sh))
        ctx.strokePath()
      }

      // RGB column mean traces
      func trace(_ vals: [Double], r: CGFloat, g: CGFloat, b: CGFloat) {
        guard !vals.isEmpty else { return }
        ctx.setStrokeColor(red: r, green: g, blue: b, alpha: 0.92)
        ctx.setLineWidth(1.8)
        for c in 0..<vals.count {
          let cx = Double(x0) + (Double(c) + 0.5) / Double(vals.count) * Double(cellW)
          let cy = sy + min(1, max(0, vals[c])) * sh
          if c == 0 { ctx.move(to: CGPoint(x: cx, y: cy)) }
          else { ctx.addLine(to: CGPoint(x: cx, y: cy)) }
        }
        ctx.strokePath()
      }
      trace(m.columnR, r: 0.98, g: 0.30, b: 0.28)
      trace(m.columnG, r: 0.25, g: 0.92, b: 0.45)
      trace(m.columnB, r: 0.32, g: 0.62, b: 1.00)
    }

    guard let out = ctx.makeImage() else {
      throw DeviceTools.ToolError(errorDescription: "couldn't finalize colour scope image")
    }
    return out
  }

  // MARK: - 3. Smart Cutout Quick Brush + Optical-Flow Stroke Tracker

  // MARK: - 4. Live Timeline Co-Pilot (`focus_editor`)

  @MainActor
  static func focusEditor(_ args: [String: Any], store: ProjectStore) -> [[String: Any]] {
    let payload = applyFocusEditor(args, store: store)
    let json = (try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]))
      .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    return [["type": "text", "text": json]]
  }

  /// Moves the playhead and the selection of the timeline editor open on `store` (if one is), then says where they are.
  @MainActor
  private static func applyFocusEditor(_ args: [String: Any], store: ProjectStore) -> [String: Any] {
    guard let model = EditorResume.openModel(for: store.name) else {
      return [
        "ok": false,
        "open": false,
        "project": store.name,
        "note": "Timeline editor is not currently open for this project on this Mac."
      ]
    }
    model.pause()
    if let rawTime = (args["time"] as? Double) ?? (args["time"] as? Int).map(Double.init), rawTime.isFinite {
      model.scrub(to: max(0, rawTime))
    }
    if let sel = args["select"] as? [String: Any], let kind = (sel["kind"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) {
      let idx = sel["index"] as? Int
      switch kind {
      case "none":
        model.selected = nil
        model.selectedTrack = nil
        model.selectedText = nil
        model.selectedCaption = nil
        model.selectedOverlay = nil
        model.selectedClipOverlay = nil
        model.selectedBlock = nil
      case "piece":
        if let idx, model.cut.pieces.indices.contains(idx) { model.selected = idx }
      case "clipOverlay", "overlay":
        if let idx, model.cut.clipOverlays.indices.contains(idx) { model.selectedClipOverlay = idx }
      case "sticker":
        if let idx, model.cut.overlays.indices.contains(idx) { model.selectedOverlay = idx }
      case "text":
        if let idx, model.cut.texts.indices.contains(idx) { model.selectedText = idx }
      case "track", "audioTrack":
        if let idx {
          let nonSoundIndices = model.cut.tracks.indices.filter { model.cut.tracks[$0].sound == nil }
          if nonSoundIndices.indices.contains(idx) {
            model.selectedTrack = nonSoundIndices[idx]
          } else if model.cut.tracks.indices.contains(idx) {
            model.selectedTrack = idx
          }
        }
      case "sound":
        if let idx {
          let soundIndices = model.cut.tracks.indices.filter { model.cut.tracks[$0].sound != nil }
          if soundIndices.indices.contains(idx) { model.selectedTrack = soundIndices[idx] }
        }
      case "caption":
        if let key = sel["key"] as? String, model.captionLines.contains(where: { $0.key == key }) {
          model.selectedCaption = key
        } else if let idx, model.captionLines.indices.contains(idx) {
          model.selectedCaption = model.captionLines[idx].key
        }
      case "effect", "effectBlock":
        if let id = sel["id"] as? String, model.cut.creatorEffects.contains(where: { $0.id == id }) {
          model.selectedBlock = .effect(id)
        } else if let idx, model.cut.creatorEffects.indices.contains(idx) {
          model.selectedBlock = .effect(model.cut.creatorEffects[idx].id)
        }
      case "filter", "filterBlock":
        if let id = sel["id"] as? String, model.cut.filterBlocks.contains(where: { $0.id == id }) {
          model.selectedBlock = .filter(id)
        } else if let idx, model.cut.filterBlocks.indices.contains(idx) {
          model.selectedBlock = .filter(model.cut.filterBlocks[idx].id)
        }
      case "graphic", "graphicClip":
        if let id = sel["id"] as? String, model.cut.graphicClips.contains(where: { $0.id == id }) {
          model.selectedBlock = .graphic(id)
        } else if let idx, model.cut.graphicClips.indices.contains(idx) {
          model.selectedBlock = .graphic(model.cut.graphicClips[idx].id)
        }
      default:
        break
      }
    }
    let r2 = { (v: Double) in (v * 100).rounded() / 100 }
    return [
      "ok": true,
      "project": model.store.name,
      "open": true,
      "playing": model.playing,
      "playhead": r2(max(0, model.time.isFinite ? model.time : 0)),
      "duration": r2(max(0, model.cut.duration)),
      "selectedItem": LocalTimelineBridge.selectedItemPayload(model: model) as Any? ?? NSNull()
    ]
  }
}
