// Dissolve rises evenly: a 0.5 s Dissolve from a black photo to a white one, read frame by frame in the saved frames'
// stored values, climbs by an even step each frame from a quarter second before the cut to a quarter after, half way at
// the cut. It was a cubic ease-in-out mixed in light: nothing for three frames, then most of it in the middle few (0.02,
// 0.05, 0.09, 0.16, 0.28, 0.44, 0.60, 0.74 …).
import Testing
import Foundation
import CoreImage
@testable import VideoAgentCore

@Suite(.media) struct DissolveEvenTests {
  @Test func aDissolveRisesByAnEvenStepEachFrame() async throws {
    let root = try FadeRenderTests.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let media = try FadeRenderTests.media(root)
    let edit: [String: Any] = ["format": ["width": 180, "height": 320, "fps": 30],
                               "pieces": [["clip": "black", "in": 0.0, "out": 1.0, "pushIn": 0.0], ["clip": "white", "in": 0.0, "out": 1.0, "pushIn": 0.0]],
                               "transitions": [["at": 1.0, "kind": "fade", "dur": 0.5]]]
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: edit))
    let r = Renderer(doc, media: media)
    func share(_ t: Double) async throws -> Double { Double(FadeRenderTests.px(try await r.frame(at: t, scale: 1), 90, 160)[0]) / 255 }
    // a quarter, half and three quarters of the way
    for (t, want) in [(0.875, 0.25), (1.0, 0.5), (1.125, 0.75)] {
      let got = try await share(t)
      #expect(abs(got - want) <= 0.02, "at \(t) s the blend is \(got); evenly it's \(want)")
    }
    // an even step each frame through the middle of it
    var shares: [Double] = []
    for k in 0..<15 { shares.append(try await share(0.75 + Double(k) / 30 + 0.001)) }
    let steps = zip(shares, shares.dropFirst()).map { $1 - $0 }
    #expect((steps.max() ?? 0) - (steps.min() ?? 0) < 0.02, "steps \(steps.map { String(format: "%.3f", $0) })")
  }
}
