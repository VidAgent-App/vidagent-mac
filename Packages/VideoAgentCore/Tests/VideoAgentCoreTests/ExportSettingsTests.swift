// The export settings: their defaults (a project nobody touched renders as it always did), the recommendation, the
// caption, the bitrate slider and its catch, bad values, the picture's size for every shape, the size estimate against
// real renders, the free space a render needs, the encoder's verdict, renders at every resolution and frame rate (the
// file's size in pixels, its rate, bitrate and length), which footage frame every output frame shows for footage and
// exports at every rate, a reversed clip at 24 and 60, and the features that depend on time at 24, 25, 50 and 60.
import Testing
import Foundation
import AVFoundation
import CoreImage
import ImageIO
import VideoToolbox
@testable import VideoAgentCore

@Suite struct ExportSettingsModelTests {
  /// The bitrate every render had before (RenderOptions: 16 Mb/s at the edit's size, times the scale squared).
  private func areaScaled(_ k: Double) -> Int { Int(Double(16_000_000) * k * k) }

  @Test func untouchedItIsTheRenderAsItWas() {
    let e = ExportSettings(shortSide: 1080, fps: nil, mbps: nil)
    #expect(e.fps == 30 && !e.fpsChosen && e.chosenMbps == nil && e.scale == 1)
    #expect(e.videoBitsPerSecond == 16_000_000 && e.mbps == 16 && e.bitrateNote == .recommended)
    // 7.1 at 720p, 16 at 1080p, 28.4 at 1440p, 64 at 4K, whatever the frame rate, handed to the renderer as its own
    // default (nil); the new 480p stop recommends the slider's lowest, 5, where the rule would give 3.2
    for side in ExportSettings.shortSides.dropFirst() {
      for fps in [24, 30, 60] {
        let u = ExportSettings(shortSide: side, fps: nil, mbps: nil, editFPS: fps)
        #expect(u.videoBitsPerSecond == areaScaled(Double(side) / 1080) && u.renderBitrate == nil, "\(side)p at \(fps): \(u.videoBitsPerSecond)")
      }
    }
    let p480 = ExportSettings(shortSide: 480, fps: nil, mbps: nil)
    #expect(p480.videoBitsPerSecond == 5_000_000 && p480.renderBitrate == 5_000_000 && p480.mbps == 5 && p480.bitrateNote == .recommended)
    #expect(ExportSettings(shortSide: 480, fps: nil, mbps: nil, editWidth: 1233, editHeight: 567, custom: true).renderBitrate == nil, "a custom size isn't a stop")
    #expect(ExportSettings(shortSide: 720, fps: nil, mbps: nil).videoBitsPerSecond == 7_111_111)
    #expect(ExportSettings(shortSide: 2160, fps: 60, mbps: nil).videoBitsPerSecond == 64_000_000)
    // relative to the edit's own size, capped at the bitrate ceiling: a 360 × 640 edit at 1080p is three times its size
    #expect(ExportSettings(shortSide: 1080, fps: nil, mbps: nil, editWidth: 360, editHeight: 640).videoBitsPerSecond == min(ExportSettings.bitrateRange.upperBound * 1_000_000, areaScaled(3)))
    #expect(ExportSettings.recommendation == (16, 0))
  }

  /// An edit's own rate stays its own when none is chosen, even off the stops (an AI's 15 isn't made 24); the panel's
  /// knob sits on the nearest stop.
  @Test func theEditsOwnRateIsKept() {
    let e = ExportSettings(shortSide: 1080, fps: nil, mbps: nil, editFPS: 15)
    #expect(e.fps == 15 && e.fpsStop == 24 && !e.fpsChosen)
    #expect(ExportSettings(shortSide: 1080, fps: nil, mbps: nil, editFPS: 60).fps == 60)
    #expect(ExportSettings(shortSide: 1080, fps: nil, mbps: nil, editFPS: 0).fps == 30, "a nonsense rate isn't drawn")
    #expect(ExportSettings(shortSide: 1080, fps: 24, mbps: nil, editFPS: 60).fps == 24)
  }

  @Test func theBitratesCaption() {
    #expect(ExportSettings.note(mbps: 16, recommended: 16) == .recommended)
    #expect(ExportSettings.note(mbps: 19, recommended: 16) == .recommended)       // up to a fifth over
    #expect(ExportSettings.note(mbps: 20, recommended: 16) == .better)
    #expect(ExportSettings.note(mbps: 10, recommended: 16) == .saveSpace)
    #expect(ExportSettings.note(mbps: 7, recommended: 7.11) == .recommended)
    #expect(ExportSettings(shortSide: 1080, fps: 60, mbps: 10).bitrateNote == .saveSpace)
  }

  @Test func theBitrateSliderLandsOnWholeNumbersAndEveryOneCanBeChosen() {
    for (i, stop) in ExportSettings.bitrateStops.enumerated() {
      #expect(ExportSettings.sliderPosition(mbps: stop) == Double(i))
      #expect(ExportSettings.mbps(atSliderPosition: Double(i)) == stop)
    }
    for m in ExportSettings.bitrateRange { #expect(ExportSettings.mbps(atSliderPosition: ExportSettings.sliderPosition(mbps: m)) == m) }
    #expect(ExportSettings.mbps(atSliderPosition: 1.5) == 15)
    #expect(ExportSettings.mbps(atSliderPosition: -3) == 5 && ExportSettings.mbps(atSliderPosition: 9) == 100)
    // every whole number from 5 to 100 can be let go on, at every resolution (and for an edit of another size), the knob
    // resting on the recommendation's own mark only for its own whole number
    for (w, h) in [(1080, 1920), (360, 640)] {
      for side in ExportSettings.shortSides {
        let r = ExportSettings(shortSide: side, fps: nil, mbps: nil, editWidth: w, editHeight: h).recommendedMbps
        for m in ExportSettings.bitrateRange {
          let landed = ExportSettings.released(ExportSettings.sliderPosition(mbps: m), recommendedMbps: r)
          #expect(landed.mbps == m, "\(side)p (recommended \(r)): \(m) lands on \(landed.mbps)")
          if m == Int(r.rounded()) && r <= 100 { #expect(landed.position == ExportSettings.sliderPosition(mbps: r)) }
        }
      }
    }
    // 64 at 4K: 63 and 65 are their own
    #expect(ExportSettings.released(ExportSettings.sliderPosition(mbps: 63), recommendedMbps: 64).mbps == 63)
  }

  @Test func badValuesLandOnTheNearestStop() {
    #expect(ExportSettings(shortSide: 99_999, fps: nil, mbps: nil).shortSide == 2160)
    #expect(ExportSettings(shortSide: -5, fps: nil, mbps: nil).shortSide == 480)
    #expect(ExportSettings(shortSide: 1080, fps: 0, mbps: nil).fps == 24)
    #expect(ExportSettings(shortSide: 1080, fps: 1000, mbps: nil).fps == 60)
    #expect(ExportSettings(shortSide: 1080, fps: 29, mbps: nil).fps == 30)
    #expect(ExportSettings(shortSide: 1080, fps: nil, mbps: 0).chosenMbps == 5)
    #expect(ExportSettings(shortSide: 1080, fps: nil, mbps: 1_000_000).chosenMbps == 100)
  }

  /// Resolution is the short side for every shape. A side that rounds odd goes down to even; every size that rounded even
  /// before is exactly what it was (the renderer's rounding); a custom size is as it is, odd sides too.
  @Test func everyShapeGetsAnEvenSizeAndOldSizesStay() {
    let shapes = [(1080, 1920), (1920, 1080), (1080, 1080), (1080, 1350), (1080, 1440), (1440, 1080), (1350, 1080), (1080, 2340), (1012, 1800), (1001, 1777), (1081, 1081)]
    for (w, h) in shapes {
      for side in ExportSettings.shortSides {
        let o = ExportSettings.output(width: w, height: h, shortSide: side)
        #expect(o.width % 2 == 0 && o.height % 2 == 0, "\(w)×\(h) at \(side): \(o.width)×\(o.height)")
        let k = Double(side) / Double(min(w, h)), rw = Int((Double(w) * k).rounded()), rh = Int((Double(h) * k).rounded())
        guard Double(max(w, h)) * k <= 4096 else { continue }        // held to 4096 (autoReframesShapes…)
        if rw % 2 == 0 { #expect(o.width == rw) }
        if rh % 2 == 0 { #expect(o.height == rh) }
        #expect(abs(Double(o.width) / Double(o.height) - Double(w) / Double(h)) / (Double(w) / Double(h)) < 0.005)
      }
    }
    let tall = ExportSettings.output(width: 1080, height: 1920, shortSide: 480)
    #expect(tall.width == 480 && tall.height == 852)
    let custom = ExportSettings.output(width: 1233, height: 567, shortSide: 2160, custom: true)
    #expect(custom.scale == 1 && custom.width == 1233 && custom.height == 567)
  }

  /// Every Auto reframe shape at every resolution: even sides, its shape kept, the short side the resolution, except the
  /// very wide and tall ones at 4K, held to a 4096 long side (and the panel says so).
  @Test func autoReframesShapesAtEveryResolution() {
    for shape in AutoReframe.shapes {
      for side in ExportSettings.shortSides {
        let e = ExportSettings(shortSide: side, fps: 60, mbps: 100, editWidth: shape.width, editHeight: shape.height)
        let fits = Double(max(shape.width, shape.height)) * Double(side) / Double(min(shape.width, shape.height)) <= 4096
        #expect(e.width % 2 == 0 && e.height % 2 == 0 && max(e.width, e.height) <= 4096, "\(shape.name) at \(side): \(e.width)×\(e.height)")
        #expect(abs(Double(e.width) / Double(e.height) / shape.aspect - 1) < 0.005, "\(shape.name) at \(side): \(e.width)×\(e.height)")
        if fits { #expect(min(e.width, e.height) == side && !e.clamped, "\(shape.name) at \(side): \(e.width)×\(e.height)") }
        else { #expect(e.clamped && max(e.width, e.height) >= 4094, "\(shape.name) at \(side): \(e.width)×\(e.height)") }
      }
    }
    let wide = ExportSettings(shortSide: 2160, fps: nil, mbps: nil, editWidth: 1920, editHeight: 818)
    #expect(wide.width == 4096 && wide.height == 1744 && wide.clamped)
    let tall = ExportSettings(shortSide: 2160, fps: nil, mbps: nil, editWidth: 1080, editHeight: 2338)
    #expect(tall.width == 1892 && tall.height == 4096)
    #expect(!ExportSettings(shortSide: 2160, fps: nil, mbps: nil, editWidth: 1920, editHeight: 1080).clamped, "16:9 at 4K is 3840 wide")
  }

  @Test func theEstimateAndTheRoomARenderNeeds() {
    #expect(ExportSettings.estimatedBytes(seconds: 8, bitsPerSecond: 10_000_000) == 10_192_000)
    #expect(ExportSettings.sizeText(10_192_000) == "10.2 MB")
    #expect(ExportSettings.estimatedBytes(seconds: 0, bitsPerSecond: 50_000_000) == 0)   // an empty project
    // proportionate: 5 s at 480p needs tens of megabytes, not 300; chunks already made aren't counted again
    let small = ExportSettings(shortSide: 480, fps: nil, mbps: nil)
    let need = ExportSettings.spaceNeeded(missingSeconds: 5, totalSeconds: 5, bitsPerSecond: small.videoBitsPerSecond)
    #expect(need < 30_000_000, "\(need)")
    #expect(ExportSettings.spaceNeeded(missingSeconds: 0, totalSeconds: 5, bitsPerSecond: small.videoBitsPerSecond) < need)
    let hour4K = ExportSettings.spaceNeeded(missingSeconds: 3600, totalSeconds: 3600, bitsPerSecond: 100_000_000)
    #expect(hour4K > 90_000_000_000)
  }

  @Test func outOfSpaceIsRecognised() {
    #expect(ExportSettings.isOutOfSpace(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)))
    #expect(ExportSettings.isOutOfSpace(NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))))
    #expect(ExportSettings.isOutOfSpace(NSError(domain: "AVFoundationErrorDomain", code: -11800, userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))])))
    #expect(!ExportSettings.isOutOfSpace(NSError(domain: "AVFoundationErrorDomain", code: -11800)))
  }
}

/// The encoder's verdict. Serialized: it swaps the shared probe.
@Suite(.serialized) struct ExportEncoderVerdictTests {
  @Test func theEncoderTakesEveryStopAndRefusesASizePastAnyEncoders() {
    for side in ExportSettings.shortSides {
      let o = ExportSettings.output(width: 1080, height: 1920, shortSide: side)
      #expect(ExportSettings.probeEncoder(width: o.width, height: o.height, fps: 60, bitsPerSecond: 100_000_000) == .accepted, "\(side)p at 60")
    }
    #expect(ExportSettings.probeEncoder(width: 40_000, height: 40_000, fps: 60, bitsPerSecond: 100_000_000) == .refused)
    // Auto reframe's widest and tallest at 4K, as they're held: the encoder takes them at 60
    for shape in AutoReframe.shapes {
      let e = ExportSettings(shortSide: 2160, fps: 60, mbps: 100, editWidth: shape.width, editHeight: shape.height)
      #expect(ExportSettings.probeEncoder(width: e.width, height: e.height, fps: 60, bitsPerSecond: 100_000_000) == .accepted, "\(shape.name): \(e.width)×\(e.height)")
    }
  }

  /// No encoder, or settings it won't take, is a "no"; busy, backgrounded, broken, anything else, is "couldn't tell".
  @Test func whatAFailureMeans() {
    for s in [kVTCouldNotFindVideoEncoderErr, kVTPropertyNotSupportedErr, kVTParameterErr] { #expect(ExportSettings.verdict(failed: s) == .refused, "\(s)") }
    for s in [kVTVideoEncoderNotAvailableNowErr, kVTVideoEncoderMalfunctionErr, kVTInvalidSessionErr, OSStatus(-1), OSStatus(-12345)] {
      #expect(ExportSettings.verdict(failed: s) == .unknown, "\(s)")
    }
  }

  /// Only "yes" is remembered: a "no" or a "couldn't tell" (the encoder busy a moment) is asked again next time.
  @Test func onlyAYesIsRemembered() {
    let saved = ExportSettings.encoderProbe
    defer { ExportSettings.encoderProbe = saved; ExportSettings.forgetEncoderAnswers() }
    ExportSettings.forgetEncoderAnswers()
    var answers: [ExportSettings.EncoderVerdict] = [.unknown, .refused, .accepted, .refused], asked = 0
    ExportSettings.encoderProbe = { _, _, _, _ in asked += 1; return answers.removeFirst() }
    let ask = { ExportSettings.encoderVerdict(width: 640, height: 360, fps: 30, bitsPerSecond: 5_000_000) }
    #expect(ask() == .unknown && ask() == .refused && ask() == .accepted)
    #expect(ask() == .accepted && asked == 3, "a yes is kept; asked \(asked) times")
  }
}

@Suite(.serialized, .media) struct ExportSettingsRenderTests {
  /// Every resolution: the file is the size the panel promised, as long as the edit, at its frame rate.
  @Test func aRenderAtEachResolutionHasItsSize() async throws {
    let src = try await Source.make(width: 270, height: 480, seconds: 1)
    defer { src.remove() }
    let doc = try Source.doc(#"{"format":{"width":1080,"height":1920,"fps":30},"pieces":[{"clip":"c","in":0,"out":1}]}"#)
    for side in ExportSettings.shortSides {
      let (got, e) = try await Output.render(doc, media: ["c": src.url], shortSide: side)
      defer { got.remove() }
      #expect(got.width == e.width && got.height == e.height, "\(side)p: \(got.width)×\(got.height)")
      #expect(abs(got.seconds - 1) < 0.04 && abs(got.fps - 30) < 0.5, "\(side)p: \(got.seconds) s at \(got.fps)")
      #expect(got.videoBitrate < Double(e.videoBitsPerSecond) * 1.1, "\(side)p: \(got.videoBitrate) b/s over \(e.videoBitsPerSecond)")
    }
  }

  /// Every frame rate: that many frames a second, the same length, the sound in step to the last frame.
  @Test func aRenderAtEachFrameRateHasItsRateAndLength() async throws {
    let src = try await Source.make(width: 360, height: 640, seconds: 2.5, tone: true)
    defer { src.remove() }
    let doc = try Source.doc(#"{"format":{"width":720,"height":1280,"fps":30},"pieces":[{"clip":"c","in":0.2,"out":2.2}]}"#)
    for fps in ExportSettings.frameRates {
      let (got, _) = try await Output.render(doc, media: ["c": src.url], shortSide: 720, fps: fps, mbps: 5)
      defer { got.remove() }
      #expect(abs(got.fps - Double(fps)) < 0.5, "\(fps): nominal \(got.fps)")
      #expect(got.frames == 2 * fps, "\(fps): \(got.frames) frames")
      #expect(abs(got.seconds - 2) < 1 / Double(fps) + 0.001, "\(fps): \(got.seconds) s")
      #expect(abs(got.audioSeconds - got.seconds) <= 1 / Double(fps) + 0.03, "\(fps): sound \(got.audioSeconds) s, picture \(got.seconds) s")
    }
  }

  /// A project nobody touched: the export through the settings gives the chunks the same keys (the same files) and the
  /// same bitrate as the chunked render called as it always was, at each of the old resolutions.
  @Test func anUntouchedProjectKeepsItsChunksAndBitrate() async throws {
    let src = try await Source.make(width: 360, height: 640, seconds: 1, grain: true)
    defer { src.remove() }
    let doc = try Source.doc(#"{"format":{"width":1080,"height":1920,"fps":30},"pieces":[{"clip":"c","in":0,"out":1}]}"#)
    for side in [720, 1080, 1440] {
      let dir = FileManager.default.temporaryDirectory.appendingPathComponent("va-export-same-\(UUID().uuidString)")
      defer { try? FileManager.default.removeItem(at: dir) }
      let (now, e) = try await Output.render(doc, media: ["c": src.url], shortSide: side, chunks: dir.appendingPathComponent("now"))
      defer { now.remove() }
      let before = dir.appendingPathComponent("before.mp4")
      _ = try await ChunkedRender.render(doc, media: ["c": src.url], to: before, chunkDir: dir.appendingPathComponent("before"), scale: Double(side) / 1080)
      let names = { (d: String) in Set((try? FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent(d).path)) ?? []).filter { $0.hasSuffix(".mp4") } }
      #expect(!names("now").isEmpty && names("now") == names("before"), "\(side)p: the chunks' keys changed")
      #expect(e.videoBitsPerSecond == Int(Double(16_000_000) * e.scale * e.scale))
    }
  }

  /// The estimate against real files. Footage-like grain and movement comes within 15 % of it at each bitrate and
  /// resolution tried (the encoder aims at the bitrate on average); flat footage comes in under it; pure noise, more detail
  /// than any bitrate holds, comes out over it (the encoder won't go coarser): recorded, held to a sanity bound.
  @Test(.slow) func theEstimateIsCloseToTheRealFile() async throws {
    let grainy = try await Source.make(width: 720, height: 1280, seconds: 3, grain: true)
    let noisy = try await Source.make(width: 720, height: 1280, seconds: 3, noise: true)
    let flat = try await Source.make(width: 720, height: 1280, seconds: 3)
    defer { grainy.remove(); noisy.remove(); flat.remove() }
    let doc = try Source.doc(#"{"format":{"width":720,"height":1280,"fps":30},"pieces":[{"clip":"c","in":0,"out":3}]}"#)
    var lines: [String] = []
    func measure(_ src: Source, _ side: Int, _ mbps: Int?, _ what: String) async throws -> Double {
      let (got, e) = try await Output.render(doc, media: ["c": src.url], shortSide: side, mbps: mbps)
      defer { got.remove() }
      let estimate = Double(e.estimatedBytes(seconds: 3)), ratio = Double(got.bytes) / estimate
      lines.append(String(format: "%@ %dp %@: estimate %.2f MB, file %.2f MB (%.0f %%)", what, side, mbps.map { "\($0) Mb/s" } ?? "default", estimate / 1e6, Double(got.bytes) / 1e6, ratio * 100))
      return ratio
    }
    for (side, mbps) in [(720, 5), (720, 10), (1080, 10), (1080, 20), (1080, nil)] as [(Int, Int?)] {
      let r = try await measure(grainy, side, mbps, "grain")
      #expect(abs(r - 1) < 0.15, "grain \(side)p at \(mbps ?? 0): \(Int(r * 100)) % of the estimate")
    }
    for (side, mbps) in [(720, 5), (1080, 20)] {
      let r = try await measure(noisy, side, mbps, "noise")
      #expect(r < 8, "noise \(side)p at \(mbps): \(Int(r * 100)) % of the estimate")
    }
    let r = try await measure(flat, 720, 20, "flat")
    #expect(r <= 1.05, "flat: \(Int(r * 100)) % of the estimate")
    print("export estimate:\n  " + lines.joined(separator: "\n  "))
  }

  /// The highest of everything at once, 4K at 60 frames a second and 100 Mb/s, and the lowest, 480p at 24 and 5 Mb/s, on
  /// footage-like grain: each the size and rate asked for. One second only (4K at 60 leans hardest on the encoder).
  @Test func theHighestAndLowestOfEverything() async throws {
    let grainy = try await Source.make(width: 1080, height: 1920, seconds: 1, grain: true)
    defer { grainy.remove() }
    let doc = try Source.doc(#"{"format":{"width":1080,"height":1920,"fps":30},"pieces":[{"clip":"c","in":0,"out":1}]}"#)
    for (side, fps, mbps) in [(2160, 60, 100), (480, 24, 5)] {
      let t0 = Date()
      let (got, e) = try await Output.render(doc, media: ["c": grainy.url], shortSide: side, fps: fps, mbps: mbps)
      defer { got.remove() }
      print(String(format: "export %dp/%d/%d: %d×%d, %.1f fps, %.1f Mb/s, %.2f MB, %.1f s to render 1 s", side, fps, mbps, got.width, got.height, got.fps,
                   got.videoBitrate / 1e6, Double(got.bytes) / 1e6, Date().timeIntervalSince(t0)))
      #expect(got.width == e.width && got.height == e.height)
      #expect(abs(got.fps - Double(fps)) < 0.5 && got.frames == fps)
      #expect(got.videoBitrate < Double(e.videoBitsPerSecond) * 1.6, "\(got.videoBitrate) b/s for \(mbps) Mb/s")
    }
  }

  /// Which footage frame each output frame shows, for footage at 24, 25, 30, 50 and 60 exported at each of them: the
  /// one showing at the middle of the output frame. 60 on 60 (and every rate on itself) is frame for frame; 30 on 60 is
  /// even pairs; 30 on 30 is what it always was (the frame at or before t plus half a 30th).
  @Test(.slow) func everyOutputFrameShowsTheRightFootageFrame() async throws {
    for src in ExportSettings.frameRates {
      let clip = try await Source.make(width: 64, height: 64, seconds: 1.5, fps: src, numbered: true)
      defer { clip.remove() }
      for out in ExportSettings.frameRates {
        let doc = try Source.doc(#"{"format":{"width":64,"height":64,"fps":\#(out)},"pieces":[{"clip":"c","in":0,"out":1.4}]}"#)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("va-export-cadence-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: file) }
        var o = RenderOptions(); o.audio = false
        _ = try await Renderer(doc, media: ["c": clip.url]).render(to: file, options: o)
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: file))
        gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
        var shown: [Int] = [], want: [Int] = []
        for f in 0..<Int((1.4 * Double(out)).rounded()) {
          shown.append(Source.number(try await gen.image(at: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(out))).image))
          let cadencePos = (Double(f) + 0.5) * Double(src) / Double(out) + 1e-9
          want.append(Int(cadencePos.rounded(.down)))
          if out == 30 {
            let old: Double = (Double(f) / 30 + 0.5 / 30) * Double(src) + 1e-9      // the rule before: t plus half a 30th
            #expect(want.last == Int(old.rounded(.down)), "30's rule changed")
          }
        }
        #expect(shown == want, "footage \(src) at \(out): \(shown.prefix(16))… want \(want.prefix(16))…")
        // the chunk's key changed against the render before the export settings exactly where a frame did
        try Self.keysFollowThePicks(doc, clip: clip.url, src: src, shown: shown)
      }
    }
  }

  /// Each output frame's chunk key names the frame it picks wherever that isn't the frame the render before the export
  /// settings picked (half a 30th on, whatever the rate or speed, no bound): the key changes exactly when a frame does.
  static func keysFollowThePicks(_ doc: EditDocument, clip: URL, src: Int, shown: [Int]) throws {
    let r = Renderer(doc, media: ["c": clip])
    for (f, frame) in shown.enumerated() {
      let t = Double(f) / Double(doc.format.fps)
      guard let s = r.source(at: t) else { continue }
      let before = Int(((s.time + 0.5 / 30) * Double(src) + 1e-9).rounded(.down))
      let key = ChunkedRender.descriptor(doc, renderer: r, frame: f, graphicsKey: "", frameRates: ["c": Double(src)])
      #expect(key.contains("|pick:") == (frame != before), "footage \(src) at \(doc.format.fps), frame \(f): shows \(frame), before \(before), key \(key.contains("|pick:") ? "names it" : "doesn't")")
    }
  }

  /// Pieces cut on awkward boundaries (odd tenths, odd 60ths) and played at 0.5x and 2x, for footage at every rate
  /// exported at every rate: no output frame shows a footage frame outside its piece (none the person trimmed off), and
  /// the keys follow the frames. (A piece split in two, the next carrying on from the same footage, isn't a cut: there the
  /// frame at the split shows as it did in the whole piece, SpeedCurveTests.aSplitCurveRendersAsTheWholeOne.)
  @Test(.slow) func noFrameFromOutsideItsPiece() async throws {
    let pieces = #"[{"clip":"c","in":0.1,"out":0.55},{"clip":"c","in":0.5667,"out":0.9833,"speed":0.5},{"clip":"c","in":1.0167,"out":1.75,"speed":2},{"clip":"c","in":3.0,"out":3.5}]"#
    for src in ExportSettings.frameRates {
      let clip = try await Source.make(width: 64, height: 64, seconds: 3.6, fps: src, numbered: true)
      defer { clip.remove() }
      for out in ExportSettings.frameRates {
        let doc = try Source.doc(#"{"format":{"width":64,"height":64,"fps":\#(out)},"pieces":\#(pieces)}"#)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("va-export-trim-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: file) }
        var o = RenderOptions(); o.audio = false
        let r = Renderer(doc, media: ["c": clip.url])
        _ = try await r.render(to: file, options: o)
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: file))
        gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
        var shown: [Int] = [], outside: [String] = []
        for f in 0..<Int((doc.duration * Double(out)).rounded()) {
          let n = Source.number(try await gen.image(at: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(out))).image)
          shown.append(n)
          guard let p = r.piece(at: Double(f) / Double(out))?.piece else { continue }
          // footage frame n covers [n, n + 1) / src: it must start before the out point and end after the in point
          if !(Double(n) / Double(src) < p.out - 1e-6 && Double(n + 1) / Double(src) > p.in + 1e-6) { outside.append("f\(f)→\(n) (\(p.in)…\(p.out))") }
        }
        #expect(outside.isEmpty, "footage \(src) at \(out): \(outside)")
        try Self.keysFollowThePicks(doc, clip: clip.url, src: src, shown: shown)
      }
    }
  }

  /// An Auto reframed clip (its crop following a bar across a wide clip into a tall edit) at every frame rate: every
  /// output frame has the bar in the middle, the crop path read at each frame's own time, and the file has the rate.
  @Test func aReframedClipAtEveryRate() async throws {
    let clip = try await Source.make(width: 320, height: 180, seconds: 2, bar: true)
    defer { clip.remove() }
    for fps in ExportSettings.frameRates {
      let doc = try Source.doc(#"{"format":{"width":90,"height":160,"fps":30},"pieces":[{"clip":"c","in":0,"out":2,"reframe":{"speed":1,"path":[[0,60,90],[2,260,90]]}}]}"#)
      let (got, e) = try await Output.render(doc, media: ["c": clip.url], shortSide: 480, fps: fps, mbps: 10)
      defer { got.remove() }
      #expect(abs(got.fps - Double(fps)) < 0.5 && got.frames == 2 * fps, "\(fps): \(got.frames) frames at \(got.fps)")
      let gen = AVAssetImageGenerator(asset: AVURLAsset(url: got.url))
      gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
      var off: [Int] = []
      for f in stride(from: 0, to: 2 * fps, by: max(1, fps / 12)) {
        let img = try await gen.image(at: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps))).image
        let mid = pixel(img, e.width / 2, e.height / 2), edge = pixel(img, e.width / 12, e.height / 2)
        if !(mid > 150 && edge < 80) { off.append(f) }
      }
      #expect(off.isEmpty, "\(fps): the bar isn't in the middle at frames \(off)")
    }
  }

  /// A keyframed clip (half size, moving 80 px left to right across a black frame over its footage) at every frame
  /// rate: its place is worked out at each output frame's own time, so every frame's picture is where the keyframes put it
  /// then (their easing included), never stepping back.
  @Test func aKeyframedClipMovesSmoothlyAtEveryRate() async throws {
    let clip = try await Source.make(width: 160, height: 160, seconds: 2.2)
    defer { clip.remove() }
    for fps in ExportSettings.frameRates {
      let doc = try Source.doc(##"{"format":{"width":160,"height":160,"fps":\##(fps)},"background":"#000000","pieces":[{"clip":"c","in":0,"out":2,"keyframes":[{"t":0,"x":-40,"zoom":0.4},{"t":2,"x":40,"zoom":0.4}]}]}"##)
      let file = FileManager.default.temporaryDirectory.appendingPathComponent("va-export-keyframes-\(UUID().uuidString).mp4")
      defer { try? FileManager.default.removeItem(at: file) }
      var o = RenderOptions(); o.audio = false
      _ = try await Renderer(doc, media: ["c": clip.url]).render(to: file, options: o)
      let gen = AVAssetImageGenerator(asset: AVURLAsset(url: file))
      gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
      var middles: [Double] = []
      for f in 0..<(2 * fps) {
        let img = try await gen.image(at: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps))).image
        let lit = (0..<img.width).filter { pixel(img, $0, img.height / 2) > 25 }
        middles.append(lit.isEmpty ? .nan : Double(lit.first! + lit.last!) / 2)
      }
      // where the keyframes put it at each output frame's time (their easing included), and never stepping back
      let list = Keyframes.tidy(doc.pieces[0].keyframes ?? [])
      for (f, m) in middles.enumerated() {
        let x = Keyframes.transform(nil, list, at: Double(f) / Double(fps))?.x ?? 0
        #expect(abs(m - (80 + x)) < 2, "\(fps), frame \(f): middle at \(m), want \(80 + x)")
      }
      #expect(zip(middles, middles.dropFirst()).allSatisfy { $1 >= $0 - 0.5 }, "\(fps): it stepped back")
    }
  }

  /// A clip with Motion blur, its bar moving unevenly (4 px, then 24, then 4…, so each frame's smear is its own), exported
  /// at 24 and 60: every output frame is the blurred footage frame it shows, smeared by that frame's own movement, the same
  /// picture as that footage frame in a 30 fps export (where the frame shown and the frame at its time are one).
  @Test func motionBlurFollowsTheFrameShownAt24And60() async throws {
    let clip = try await Source.make(width: 320, height: 64, seconds: 1.5, steps: true)
    defer { clip.remove() }
    func render(_ fps: Int) async throws -> [CGImage] {
      let doc = try Source.doc(#"{"format":{"width":320,"height":64,"fps":\#(fps)},"pieces":[{"clip":"c","in":0,"out":1.4,"motionBlur":{"blur":100}}]}"#)
      let file = FileManager.default.temporaryDirectory.appendingPathComponent("va-export-blur-\(fps)-\(UUID().uuidString).mov")
      defer { try? FileManager.default.removeItem(at: file) }
      var o = RenderOptions(); o.audio = false
      _ = try await Renderer(doc, media: ["c": clip.url]).render(to: file, options: o)
      let gen = AVAssetImageGenerator(asset: AVURLAsset(url: file))
      gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
      var out: [CGImage] = []
      for f in 0..<Int((1.4 * Double(fps)).rounded()) { out.append(try await gen.image(at: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps))).image) }
      return out
    }
    func row(_ img: CGImage) -> [Double] { (0..<80).map { pixel(img, $0 * 4, img.height / 2) } }
    let reference = try await render(30).map(row)
    for fps in [24, 60] {
      let frames = try await render(fps)
      var worst = 0.0, at = 0
      for (f, img) in frames.enumerated() {
        let blurPos = (Double(f) + 0.5) * 30.0 / Double(fps) + 1e-9
        let shown = Int(blurPos.rounded(.down))
        guard shown < reference.count else { continue }
        let d = zip(row(img), reference[shown]).map { abs($0 - $1) }.max() ?? 0
        if d > worst { worst = d; at = f }
      }
      #expect(worst < 24, "\(fps) fps: frame \(at) differs from its footage frame's blurred picture by \(worst)")
    }
  }

  /// A reversed clip exports backwards at 24 and at 60: as many frames as the rate says, its last frame first, each the
  /// mirror of what the clip shows forwards at that moment.
  @Test func aReversedClipAt24And60() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("va-export-reverse-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let clip = dir.appendingPathComponent("clip.mov")
    try await ReverseRenderTests.writeClip(clip)
    let original = try await ReverseRenderTests.reference(clip, dir: dir)
    for fps in [24, 60] {
      let out = dir.appendingPathComponent("out-\(fps).mp4")
      let doc = try Source.doc(#"{"format":{"width":64,"height":64,"fps":\#(fps)},"pieces":[{"clip":"c","in":0,"out":2,"reverse":true}]}"#)
      let r = Renderer(doc, media: ["c": clip])
      r.reversedDir = dir.appendingPathComponent("reversed")
      var o = RenderOptions(); o.audio = false
      _ = try await r.render(to: out, options: o)
      let shown = try ReverseRenderTests.greys(out).map { ReverseRenderTests.frame(ofGrey: $0.grey, in: original) }
      #expect(shown.count == 2 * fps, "\(fps): \(shown.count) frames")
      let want = (0..<(2 * fps)).map { 59 - Int(((Double($0) + 0.5) * 30 / Double(fps)).rounded(.down)) }
      #expect(zip(shown, want).allSatisfy { abs($0 - $1) <= 1 } && zip(shown, shown.dropFirst()).allSatisfy { $0 >= $1 }, "\(fps): \(shown)")
    }
  }

  /// Smooth slow-mo, a speed curve, velocity effects, a transition and a text's animation, at each frame rate: the
  /// file's length doesn't change, and every moment that's a whole frame at both rates (each 0.1 s at 60, 0.2 s at 25
  /// and 50, 0.5 s at 24) shows the same picture as at 30, as do 1 s and 2 s. 30 is the reference.
  @Test func timedFeaturesKeepTheirTimingAtEveryRate() async throws {
    let src = try await Source.make(width: 180, height: 320, seconds: 3)
    defer { src.remove() }
    let json = #"""
    {"format":{"width":180,"height":320,"fps":FPS},
     "pieces":[{"clip":"c","in":0,"out":0.6,"speed":0.5,"smooth":"blend"},
               {"clip":"c","in":0.6,"out":1.8,"speed":1,"curve":{"kind":"custom","points":[[0,2],[0.5,0.5],[1,2]],"timing":"time"}},
               {"clip":"c","in":1.8,"out":3,"velocity":{"kind":"flash","beats":[0.25,0.5,0.75],"intensity":0.6}}],
     "transitions":[{"at":1.2,"kind":"fade","dur":0.4}],
     "texts":[{"lines":["Hi"],"size":40,"top":120,"from":0.2,"to":2.4,"enter":{"kind":"fade","dur":0.8},"exit":{"kind":"rise","dur":0.6}}]}
    """#
    var reference: (seconds: Double, at1: Double, at2: Double)?
    var at30: [Double: Double] = [:]
    for fps in [30, 24, 25, 50, 60] {
      let doc = try Source.doc(json.replacingOccurrences(of: "FPS", with: "\(fps)"))
      let out = FileManager.default.temporaryDirectory.appendingPathComponent("va-export-timed-\(fps)-\(UUID().uuidString).mp4")
      defer { try? FileManager.default.removeItem(at: out) }
      var o = RenderOptions(); o.audio = false
      let r = Renderer(doc, media: ["c": src.url])
      _ = try await r.render(to: out, options: o)
      let asset = AVURLAsset(url: out)
      let seconds = try await asset.load(.duration).seconds
      #expect(abs(seconds - doc.duration) < 1 / Double(fps) + 0.001, "\(fps): \(seconds) s for \(doc.duration)")
      let gen = AVAssetImageGenerator(asset: asset)
      gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
      func written(_ f: Int) async throws -> Double {
        brightness(try await gen.image(at: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps))).image)
      }
      // the picture at each moment that is a whole frame both at this rate and at 30 is the same as at 30
      let shared = stride(from: 0.0, to: doc.duration - 0.05, by: 0.1).filter { t in
        abs((t * Double(fps)).rounded() - t * Double(fps)) < 1e-6 && abs((t * 30).rounded() - t * 30) < 1e-6 }
      var pictures: [Double: Double] = [:]
      for t in shared { pictures[t] = try await written(Int((t * Double(fps)).rounded())) }
      if fps == 30 { at30 = pictures } else {
        for t in shared { if let a = at30[t], let b = pictures[t] { #expect(abs(a - b) < 8, "\(fps) fps at \(t) s: \(b), at 30 fps \(a)") } }
        #expect(shared.count >= 5, "\(fps): only \(shared.count) moments to compare")
      }
      let at1 = try await written(fps), at2 = try await written(2 * fps)
      if let ref = reference {
        #expect(abs(seconds - ref.seconds) < 1 / Double(fps) + 1 / 30 + 0.001, "\(fps): \(seconds) s, 30 fps \(ref.seconds) s")
        #expect(abs(at1 - ref.at1) < 8 && abs(at2 - ref.at2) < 8, "\(fps): 1 s \(at1) / 2 s \(at2), at 30 fps \(ref.at1) / \(ref.at2)")
      } else { reference = (seconds, at1, at2) }
    }
  }
}


// MARK: helpers

private struct Source {
  var url: URL
  func remove() { try? FileManager.default.removeItem(at: url) }
  static func doc(_ json: String) throws -> EditDocument { try JSONDecoder().decode(EditDocument.self, from: Data(json.utf8)) }

  /// A clip at 30 fps: a grey that brightens over its length (a frame says its time); or random noise (more than any
  /// encoder can keep: eight noise frames in turn, so no frame looks like the one before); or `grain`, stripes drifting
  /// across with a film grain over them (like footage: movement and detail an encoder can keep at a sensible bitrate).
  /// With a 440 Hz tone if asked.
  /// `numbered`: each frame's number written in it (eight black or white columns, `Source.number`), for checking which footage
  /// frame each output frame shows; `fps` the footage's rate.
  /// `bar`: a dark clip with a 20 px white bar moving from x 60 at the start to x 260 at the end (a 320-wide clip; a tall crop round it stays inside).
  static func make(width w: Int, height h: Int, seconds: Double, fps: Int = 30, noise: Bool = false, grain: Bool = false, numbered: Bool = false,
                   bar: Bool = false, steps: Bool = false, tone: Bool = false) async throws -> Source {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("va-export-src-\(UUID().uuidString).mov")
    let frames = Int((seconds * Double(fps)).rounded())
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    // noise kept as noise (ProRes barely compresses it); the grey ramp in H.264
    let settings: [String: Any] = [AVVideoCodecKey: noise || grain || numbered || bar || steps ? AVVideoCodecType.proRes422 : AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h]
    let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vIn, sourcePixelBufferAttributes: [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
    vIn.expectsMediaDataInRealTime = false
    writer.add(vIn)
    let aIn = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1,
                                                                      AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
                                                                      AVLinearPCMIsNonInterleaved: false])
    aIn.expectsMediaDataInRealTime = false
    if tone { writer.add(aIn) }
    guard writer.startWriting() else { throw writer.error ?? RenderError("writer failed") }
    writer.startSession(atSourceTime: .zero)
    // the sound first, whole: with two inputs the writer holds the picture back while the sound lags behind it
    if tone {
      let n = Int(seconds * 48_000)
      var samples = [Int16](repeating: 0, count: n)
      for i in 0..<n { samples[i] = Int16(sin(2 * .pi * 440 * Double(i) / 48_000) * 8000) }
      var asbd = AudioStreamBasicDescription(mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
                                             mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
      var format: CMAudioFormatDescription?
      CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
      var block: CMBlockBuffer?
      let bytes = n * 2
      CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: bytes, flags: 0, blockBufferOut: &block)
      samples.withUnsafeBytes { _ = CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block!, offsetIntoDestination: 0, dataLength: bytes) }
      var sample: CMSampleBuffer?
      CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block!, formatDescription: format!, sampleCount: n, presentationTimeStamp: .zero, packetDescriptions: nil, sampleBufferOut: &sample)
      while !aIn.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
      guard aIn.append(sample!) else { throw writer.error ?? RenderError("audio append failed") }
      aIn.markAsFinished()
    }
    let noiseFrames: [[UInt8]] = noise ? (0..<8).map { _ in var b = [UInt8](repeating: 0, count: w * h * 4); arc4random_buf(&b, b.count); return b } : []
    let grainFrames: [[UInt8]] = grain ? (0..<8).map { _ in var b = [UInt8](repeating: 0, count: w * h); arc4random_buf(&b, b.count); return b.map { $0 / 12 } } : []
    let stripes: [UInt8] = grain ? (0..<(w + h + 4 * frames)).map { UInt8(100 + 70 * sin(Double($0) / 23)) } : []
    for f in 0..<frames {
      while !vIn.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
      var pb: CVPixelBuffer?
      CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
      CVPixelBufferLockBaseAddress(pb!, [])
      let base = CVPixelBufferGetBaseAddress(pb!)!, row = CVPixelBufferGetBytesPerRow(pb!)
      if steps {
        // a 12 px bar on black, moving 4 px then 24 px then 4 px… frame by frame
        let p = base.assumingMemoryBound(to: UInt8.self)
        let x0 = 20 + (f / 2) * 28 + (f % 2) * 4
        for y in 0..<h { for x in 0..<w { let v: UInt8 = (x0..<(x0 + 12)).contains(x) ? 240 : 16, i = y * row + x * 4; p[i] = v; p[i + 1] = v; p[i + 2] = v; p[i + 3] = 255 } }
      } else if bar {
        let p = base.assumingMemoryBound(to: UInt8.self)
        let x0 = Int(60 + 200 * Double(f) / Double(frames)) - 10
        for y in 0..<h { for x in 0..<w { let v: UInt8 = (x0..<(x0 + 20)).contains(x) ? 240 : 25, i = y * row + x * 4; p[i] = v; p[i + 1] = v; p[i + 2] = v; p[i + 3] = 255 } }
      } else if numbered {
        // eight columns, black or white: frame f's number in binary, the left column its highest bit
        let p = base.assumingMemoryBound(to: UInt8.self)
        for y in 0..<h { for x in 0..<w {
          let bit = (f >> (7 - min(7, x * 8 / w))) & 1, v: UInt8 = bit == 1 ? 235 : 16, i = y * row + x * 4
          p[i] = v; p[i + 1] = v; p[i + 2] = v; p[i + 3] = 255
        } }
      } else if grain {
        let p = base.assumingMemoryBound(to: UInt8.self)
        grainFrames[f % 8].withUnsafeBufferPointer { g in
          for y in 0..<h { for x in 0..<w {
            let v = stripes[x + y + 4 * f] &+ g[y * w + x], i = y * row + x * 4
            p[i] = v; p[i + 1] = v &+ 10; p[i + 2] = v; p[i + 3] = 255
          } }
        }
      } else if noise {
        noiseFrames[f % 8].withUnsafeBytes { src in for y in 0..<h { memcpy(base + y * row, src.baseAddress! + y * w * 4, w * 4) } }
      } else {
        memset(base, Int32(40 + 180 * f / max(frames, 1)), row * h)
      }
      CVPixelBufferUnlockBaseAddress(pb!, [])
      guard adaptor.append(pb!, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps))) else { throw writer.error ?? RenderError("append failed") }
    }
    vIn.markAsFinished()
    await writer.finishWriting()
    if writer.status != .completed { throw writer.error ?? RenderError("writer didn't finish") }
    return Source(url: url)
  }

  /// The frame number a decoded numbered picture says: each column's middle, light or dark.
  static func number(_ image: CGImage) -> Int {
    (0..<8).reduce(0) { n, c in
      let x = (2 * c + 1) * image.width / 16
      return n << 1 | (brightness(image.cropping(to: CGRect(x: x, y: image.height / 2, width: 1, height: 1))!) > 128 ? 1 : 0)
    }
  }
}

private struct Output {
  var url: URL, chunks: URL
  var width = 0, height = 0, frames = 0, bytes = 0
  var fps = 0.0, seconds = 0.0, audioSeconds = 0.0, videoBitrate = 0.0
  func remove() { try? FileManager.default.removeItem(at: url); try? FileManager.default.removeItem(at: chunks) }

  /// A saved video's render as the app makes it (Exporter): the export settings worked out for the document, the chosen
  /// frame rate set on it, its scale, even sizes and the chosen bitrate given to the chunked render (none chosen: what
  /// every render has always had).
  static func render(_ doc: EditDocument, media: [String: URL], shortSide: Int, fps: Int? = nil, mbps: Int? = nil, chunks: URL? = nil) async throws -> (Output, ExportSettings) {
    var doc = doc
    let e = ExportSettings(shortSide: shortSide, fps: fps, mbps: mbps, editWidth: doc.format.width, editHeight: doc.format.height, editFPS: doc.format.fps)
    if e.fpsChosen { doc.format.fps = e.fps }
    let tmp = FileManager.default.temporaryDirectory
    var out = Output(url: tmp.appendingPathComponent("va-export-out-\(UUID().uuidString).mp4"), chunks: chunks ?? tmp.appendingPathComponent("va-export-chunks-\(UUID().uuidString)"))
    _ = try await ChunkedRender.render(doc, media: media, to: out.url, chunkDir: out.chunks, scale: e.scale, videoBitrate: e.renderBitrate, evenSize: true)
    let asset = AVURLAsset(url: out.url)
    let v = try #require(try await asset.loadTracks(withMediaType: .video).first)
    let size = try await v.load(.naturalSize)
    out.width = Int(size.width); out.height = Int(size.height)
    out.fps = Double(try await v.load(.nominalFrameRate))
    out.seconds = try await v.load(.timeRange).duration.seconds
    out.audioSeconds = try await asset.loadTracks(withMediaType: .audio).first?.load(.timeRange).duration.seconds ?? 0
    out.bytes = (try FileManager.default.attributesOfItem(atPath: out.url.path)[.size] as? Int) ?? 0
    // the picture's own bitrate: its samples' bytes over its length
    let reader = try AVAssetReader(asset: asset)
    let ro = AVAssetReaderTrackOutput(track: v, outputSettings: nil)
    reader.add(ro); reader.startReading()
    var vbytes = 0
    while let s = ro.copyNextSampleBuffer() { if CMSampleBufferGetNumSamples(s) > 0 { out.frames += 1; vbytes += CMSampleBufferGetTotalSampleSize(s) } }
    out.videoBitrate = Double(vbytes) * 8 / max(out.seconds, 0.001)
    return (out, e)
  }
}

/// The image's mean brightness, 0–255.
private func brightness(_ image: CGImage) -> Double {
  var px: [UInt8] = [0, 0, 0, 0]
  let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  ctx.interpolationQuality = .medium
  ctx.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
  return (Double(px[0]) + Double(px[1]) + Double(px[2])) / 3
}

/// A pixel's brightness, 0–255.
private func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> Double {
  brightness(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1))!)
}

@Suite(.serialized, .media) struct ExportAndCaptionEdgeTests {
  /// Writes a real 2-channel 32-bit float WAV file with independent Left & Right amplitudes for stereo metering checks.
  private static func writeStereoWAV(leftAmp: Float, rightAmp: Float, seconds: Double = 0.6, sampleRate: Double = 48_000) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("va-stereo-\(UUID().uuidString).wav")
    let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 2, interleaved: false)!
    let count = AVAudioFrameCount(seconds * sampleRate)
    let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: count)!
    buf.frameLength = count
    let ch = buf.floatChannelData!
    for i in 0..<Int(count) {
      let s = Float(sin(2.0 * Double.pi * 1000.0 * Double(i) / sampleRate))
      ch[0][i] = s * leftAmp
      ch[1][i] = s * rightAmp
    }
    let file = try AVAudioFile(forWriting: url, settings: fmt.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
    try file.write(from: buf)
    return url
  }

  @Test func stereoMeterPeaksSeparatesLeftAndRightChannels() async throws {
    let leftOnlyURL = try Self.writeStereoWAV(leftAmp: 0.50, rightAmp: 0.0)
    let rightOnlyURL = try Self.writeStereoWAV(leftAmp: 0.0, rightAmp: 0.25)
    defer {
      try? FileManager.default.removeItem(at: leftOnlyURL)
      try? FileManager.default.removeItem(at: rightOnlyURL)
    }

    let leftPeaks = try await StereoMeterPeaks.read(AVURLAsset(url: leftOnlyURL))
    let lrLeft = leftPeaks.levels(from: 0.1, to: 0.4)
    #expect(abs(lrLeft.left - 0.50) < 0.04, "Left-only L expected ~0.50, got \(lrLeft.left)")
    #expect(lrLeft.right < 0.01, "Left-only R expected 0, got \(lrLeft.right)")

    // Channel routing reflects fillRightWithLeft / swap accurately on the meter
    let filled = leftPeaks.levels(from: 0.1, to: 0.4, channelMode: .fillRightWithLeft)
    #expect(abs(filled.left - filled.right) < 0.01 && filled.right > 0.45)
    let swapped = leftPeaks.levels(from: 0.1, to: 0.4, channelMode: .swap)
    #expect(swapped.left < 0.01 && abs(swapped.right - 0.50) < 0.04)

    let rightPeaks = try await StereoMeterPeaks.read(AVURLAsset(url: rightOnlyURL))
    let lrRight = rightPeaks.levels(from: 0.1, to: 0.4)
    #expect(lrRight.left < 0.01, "Right-only L expected 0, got \(lrRight.left)")
    #expect(abs(lrRight.right - 0.25) < 0.04, "Right-only R expected ~0.25, got \(lrRight.right)")

    // Serialized cache round-trip preserves exact L/R values
    let roundTrip = try #require(StereoMeterPeaks(serialized: rightPeaks.serialized, rate: rightPeaks.rate))
    #expect(roundTrip == rightPeaks)
  }

  @Test func twoFrameSourceTrimExportsExactFirstAndLastFrames() async throws {
    // 30 numbered frames (0..29) at 30 fps = 1.000s; trim 2 frames off start and 2 frames off end -> frames 2..27 (26 frames)
    let src = try await Source.make(width: 320, height: 180, seconds: 1.0, fps: 30, numbered: true)
    defer { src.remove() }
    let inT = 2.0 / 30.0
    let outT = 28.0 / 30.0
    let doc = try Source.doc(#"{"format":{"width":320,"height":180,"fps":30},"pieces":[{"clip":"c","in":\#(inT),"out":\#(outT)}]}"#)
    let outURL = FileManager.default.temporaryDirectory.appendingPathComponent("va-twoframe-\(UUID().uuidString).mp4")
    defer { try? FileManager.default.removeItem(at: outURL) }
    var ro = RenderOptions(); ro.audio = false
    let rep = try await Renderer(doc, media: ["c": src.url]).render(to: outURL, options: ro)
    #expect(rep.frames == 26, "Expected 26 trimmed frames, got \(rep.frames)")

    let gen = AVAssetImageGenerator(asset: AVURLAsset(url: outURL))
    gen.requestedTimeToleranceBefore = .zero
    gen.requestedTimeToleranceAfter = .zero
    let firstImg = try await gen.image(at: .zero).image
    let lastImg = try await gen.image(at: CMTime(value: 25, timescale: 30)).image
    #expect(Source.number(firstImg) == 2, "First exported frame should be source frame 2, got \(Source.number(firstImg))")
    #expect(Source.number(lastImg) == 27, "Last exported frame should be source frame 27, got \(Source.number(lastImg))")
  }

  @Test func cbrAndVbrProduceDistinctRateControlledStreamsAndChunkKeys() async throws {
    let src = try await Source.make(width: 640, height: 360, seconds: 2.0, grain: true)
    defer { src.remove() }
    let doc = try Source.doc(#"{"format":{"width":640,"height":360,"fps":30},"pieces":[{"clip":"c","in":0,"out":2.0}]}"#)
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("va-cbr-vbr-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let vbrURL = dir.appendingPathComponent("vbr.mp4")
    let cbrURL = dir.appendingPathComponent("cbr.mp4")
    let vbrChunks = dir.appendingPathComponent("chunks-vbr")
    let cbrChunks = dir.appendingPathComponent("chunks-cbr")

    _ = try await ChunkedRender.render(doc, media: ["c": src.url], to: vbrURL, chunkDir: vbrChunks, scale: 1, videoBitrate: 5_000_000, constantBitrate: false)
    _ = try await ChunkedRender.render(doc, media: ["c": src.url], to: cbrURL, chunkDir: cbrChunks, scale: 1, videoBitrate: 5_000_000, constantBitrate: true)

    let vbrNames = Set(((try? FileManager.default.contentsOfDirectory(atPath: vbrChunks.path)) ?? []).filter { $0.hasSuffix(".mp4") })
    let cbrNames = Set(((try? FileManager.default.contentsOfDirectory(atPath: cbrChunks.path)) ?? []).filter { $0.hasSuffix(".mp4") })
    #expect(!vbrNames.isEmpty && !cbrNames.isEmpty && vbrNames != cbrNames, "CBR and VBR chunk cache keys must be distinct")

    func packetSizes(_ url: URL) async throws -> [Int] {
      let asset = AVURLAsset(url: url)
      let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
      let reader = try AVAssetReader(asset: asset)
      let out = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
      reader.add(out); reader.startReading()
      var sizes: [Int] = []
      while let sb = out.copyNextSampleBuffer() {
        if CMSampleBufferGetNumSamples(sb) > 0 { sizes.append(CMSampleBufferGetTotalSampleSize(sb)) }
      }
      return sizes
    }

    let vbrSizes = try await packetSizes(vbrURL)
    let cbrSizes = try await packetSizes(cbrURL)
    #expect(vbrSizes.count == 60 && cbrSizes.count == 60)
    #expect(vbrSizes != cbrSizes, "CBR and VBR encoders must produce measurably different packet bitstreams")
  }

  @Test func consecutiveScriptCaptionSplitsPreserveOrderTimingAndStyle() throws {
    let rawEdit: [String: Any] = [
      "format": ["width": 1920, "height": 1080, "fps": 30],
      "pieces": [["clip": "camA", "in": 0.0, "out": 10.0]]
    ]
    var cut = TimelineCut(edit: rawEdit, sourceLength: ["camA": 10])
    let r1 = cut.appendScriptCaption(
      text: "add sprinkles and cherries on top then enjoy",
      from: 1.0,
      to: 7.0,
      size: 52,
      bottom: 900
    )
    let firstIdx = try #require(r1)
    let r2 = cut.splitScriptCaption(firstIdx, first: "add sprinkles", second: "and cherries on top then enjoy", at: 3.0)
    let secondIdx = try #require(r2)
    // A second split, on the caption the first split made
    let r3 = cut.splitScriptCaption(secondIdx, first: "and cherries on top", second: "then enjoy", at: 5.0)
    let thirdIdx = try #require(r3)

    #expect(cut.captionTexts.count == 3)
    #expect(cut.texts[firstIdx].lines.joined(separator: " ") == "add sprinkles")
    #expect(cut.texts[secondIdx].lines.joined(separator: " ") == "and cherries on top")
    #expect(cut.texts[thirdIdx].lines.joined(separator: " ") == "then enjoy")
    #expect(cut.texts[firstIdx].to == cut.texts[secondIdx].from)
    #expect(cut.texts[secondIdx].to == cut.texts[thirdIdx].from)
    #expect(cut.texts[thirdIdx].to == 7.0)
  }

  @Test func freezeStillMatchesSequentialReaderColorSpaceOnSDRVideo() async throws {
    let src = try await Source.make(width: 320, height: 180, seconds: 1.0, fps: 30, grain: true)
    defer { src.remove() }

    let result = try #require(await Frames.freezeStill(src.url, at: 0.5, rotate: 0))
    #expect(result.upright == CGSize(width: 320, height: 180))
    let imgSrc = try #require(CGImageSourceCreateWithData(result.jpeg as CFData, nil))
    let freezeCG = try #require(CGImageSourceCreateImageAtIndex(imgSrc, 0, nil))

    // Freeze still JPEG must carry explicit Rec.709 color profile matching PictureColor.delivery (never untagged DeviceRGB)
    let csName = freezeCG.colorSpace?.name as String?
    #expect(csName == (PictureColor.delivery.name as String?), "Expected PictureColor.delivery on freeze still, got \(csName ?? "nil")")

    // Brightness must match SequentialReader delivered still within 2/255 (zero washout)
    let refCG = try await Frames.deliveredStill(AVURLAsset(url: src.url), at: 0.5)
    let diff = abs(brightness(freezeCG) - brightness(refCG))
    #expect(diff < 2.0, "Freeze still brightness (\(brightness(freezeCG))) drifted from video frame (\(brightness(refCG))) by \(diff)")
  }

  @Test func cutoutFastQualityDecimates60fpsAndEmitsReadableProgressiveSnapshots() async throws {
    let src = try await Source.make(width: 320, height: 180, seconds: 1.0, fps: 60, grain: true)
    defer { src.remove() }

    let out = FileManager.default.temporaryDirectory.appendingPathComponent("cutout-fast-\(UUID().uuidString).vamask")
    defer { try? FileManager.default.removeItem(at: out) }

    final class PartialBox: @unchecked Sendable {
      let lock = NSLock()
      var count = 0
      var lastFrames = 0
      var readablePartial = false
    }
    let box = PartialBox()

    try await CutoutMaker.make(
      src.url,
      from: 0,
      to: 1.0,
      person: false,
      quality: .fast,
      out: out,
      onPartial: { index in
        let opened = try? MaskFile(partialURL: out, index: index)
        box.lock.lock()
        box.count += 1
        box.lastFrames = index.times.count
        if opened != nil { box.readablePartial = true }
        box.lock.unlock()
      },
      progress: { _ in }
    )

    let finalMask = try MaskFile(out)
    // 60fps 1s clip must be decimated down to ~30fps (well under 40 frames) instead of processing all 60 frames
    #expect(finalMask.index.times.count >= 20 && finalMask.index.times.count <= 36)
    #expect(box.count >= 1, "Expected at least one progressive partial snapshot")
    #expect(box.readablePartial, "Expected progressive partial snapshot to be readable via MaskFile(partialURL:index:)")
    #expect(finalMask.bytes(finalMask.nearest(0.5)) != nil)
  }
}
