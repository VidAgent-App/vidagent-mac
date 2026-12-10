import Testing
import Foundation
@testable import VideoAgentCore

struct PlayheadOnFramesTests {
  static func cut(fps: Int = 30) -> TimelineCut {
    TimelineCut(edit: ["format": ["fps": fps], "pieces": [["clip": "A", "in": 0.0, "out": 2.35], ["clip": "B", "in": 0.0, "out": 4.0]]],
                sourceLength: ["A": 10, "B": 10])
  }

  @Test(arguments: [(30, 2.294, 2.3), (30, 2.216, 2.2), (30, 1.0161, 1.0), (24, 1.05, 1.041), (60, 0.3, 0.3), (60, 0.309, 0.316)])
  func restsOnTheNearestFrame(fps: Int, t: Double, want: Double) {
    let c = Self.cut(fps: fps)
    #expect(abs(c.playheadAtRest(t) - want) < 0.0005, "\(fps) fps \(t) → \(c.playheadAtRest(t))")
  }

  @Test func onACutOrAnEndItStaysPut() {
    let c = Self.cut()
    // the cut at 2.35 isn't on a frame at 30 fps (2.333 / 2.366): a playhead caught on it stays on it, so Split there
    // splits there
    #expect(c.playheadAtRest(2.35) == 2.35)
    #expect(c.playheadAtRest(0) == 0)
    #expect(c.playheadAtRest(c.videoLength) == c.videoLength)
  }

  @Test func alreadyOnAFrameItStaysPut() {
    let c = Self.cut()
    for k in [1, 33, 66, 69, 100] {
      let t = c.playheadAtRest(Double(k) / 30)
      #expect(c.playheadAtRest(t) == t)
    }
  }
}
