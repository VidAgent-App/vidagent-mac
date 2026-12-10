// A sound's Fade in and Fade out on a quarter-sine (equal-power) curve: the curve's values; a saved video's sound (a
// steady tone on the audio lane, 1 s in and 2 s out) at a quarter, a half and three quarters of each fade, against
// sin(π/2·x) in and cos(π/2·x) out; and the preview's ramps (the curve handed over as short straight ramps, VolumeRamps)
// on the same curve.
import Testing
import Foundation
import AVFoundation
@testable import VideoAgentCore

@Suite struct FadeCurveTests {
  @Test func theCurve() {
    #expect(FadeCurve.gain(0) == 0 && FadeCurve.gain(1) == 1 && FadeCurve.gain(-1) == 0 && FadeCurve.gain(2) == 1)
    for x in stride(from: 0.1, through: 0.9, by: 0.1) {
      #expect(abs(FadeCurve.gain(x) - sin(.pi / 2 * x)) < 1e-12)
      #expect(abs(FadeCurve.gain(1 - x) - cos(.pi / 2 * x)) < 1e-12, "a fade-out's gain, of the share left")
    }
    #expect(abs(FadeCurve.gain(0.33) - 0.49) < 0.02 && abs(FadeCurve.gain(0.5) - 0.74) < 0.04)
  }

  @Test(.media) func aSavedSoundFadesOnTheCurve() async throws {
    let url = try VolumeKeyframeTests.tone()
    defer { try? FileManager.default.removeItem(at: url) }
    let json = #"{"format":{"width":180,"height":320,"fps":30},"pieces":[{"clip":"v","in":0,"out":4}],"audio":{"muteClips":true,"tracks":[{"clip":"m","from":0,"to":4,"fadeInMs":1000,"fadeOutMs":2000}]}}"#
    let doc = try JSONDecoder().decode(EditDocument.self, from: Data(json.utf8))
    let s = try await VoiceBuilder(doc: doc, asset: { _ in AVURLAsset(url: url) }).build().samples
    let full = VolumeKeyframeTests.rms(s, 1.2, 1.8)
    #expect(full > 0.01, "no tone: \(full)")
    func gain(at t: Double) -> Double { VolumeKeyframeTests.rms(s, t - 0.01, t + 0.01) / full }
    for x in [0.25, 0.5, 0.75] {
      let fadeIn = gain(at: x * 1), fadeOut = gain(at: 2 + x * 2)
      #expect(abs(fadeIn - sin(.pi / 2 * x)) < 0.03, "\(Int(x * 100))% into the fade-in: \(fadeIn), the curve \(sin(.pi / 2 * x)), a straight line \(x)")
      #expect(abs(fadeOut - cos(.pi / 2 * x)) < 0.03, "\(Int(x * 100))% into the fade-out: \(fadeOut), the curve \(cos(.pi / 2 * x)), a straight line \(1 - x)")
    }
  }

  @Test func thePreviewsRampsLieOnTheCurve() {
    var plan = VolumeRamps()
    let made = plan.ramps(at: 0, length: 1) { o in FadeCurve.gain(o / 1) }
    #expect(made.level == 0 && made.ramps.count >= 10, "\(made.ramps.count) ramps")
    for r in made.ramps {
      let t = Double(r.end) / Double(VolumeRamps.scale)
      #expect(abs(Double(r.to) - FadeCurve.gain(t)) < 0.002, "at \(t) s: \(r.to), the curve \(FadeCurve.gain(t))")
    }
    // and the most a straight piece between them is off the curve: within a hundredth
    for r in made.ramps {
      let a = Double(r.start) / 600, b = Double(r.end) / 600, m = (a + b) / 2
      #expect(abs((Double(r.from) + Double(r.to)) / 2 - FadeCurve.gain(m)) < 0.01)
    }
  }
}
