// Transform › Advanced's Position in thousandths: X in thousandths of the frame's width counting right, Y in thousandths
// of its height counting down; the edit keeps pixels.
import Testing
@testable import VideoAgentCore

@Suite struct PositionUnitsTests {
  @Test func positionNumbersMoveAsFar() {
    // 16:9 at 1080p: X −54 is about 101 px left
    let px = PositionUnits.pixels(-54, y: false, width: 1920, height: 1080)
    #expect(abs(px - -103.68) < 1e-9 && abs(px - -101) < 4)
    // the six strips: ±84, ±252, ±420 are the middles of six equal columns across the frame
    for (k, u) in [-420.0, -252, -84, 84, 252, 420].enumerated() {
      let middle = (Double(k) + 0.5) / 6 * 1920 - 960
      #expect(abs(PositionUnits.pixels(u, y: false, width: 1920, height: 1080) - middle) < 1920 * 0.01, "column \(k)")   // (within 1 %)
    }
    // the edges are ±500
    #expect(PositionUnits.shown(960, y: false, width: 1920, height: 1080) == 500 && PositionUnits.shown(-960, y: false, width: 1920, height: 1080) == -500)
  }

  @Test func positionNumbersInBothShapes() {
    // 9:16 (1080 × 1920): X 355 at 0.357 of the width right; Y −269 at 0.271 of the height up
    #expect(abs(PositionUnits.shown(0.357 * 1080, y: false, width: 1080, height: 1920) - 355) < 3)
    #expect(abs(PositionUnits.shown(-0.271 * 1920, y: true, width: 1080, height: 1920) - -269) < 3)
    // 16:9 (1920 × 1080): Y −220 at 0.220 of the height up; X 158 at 0.158 of the width right
    #expect(abs(PositionUnits.shown(-0.220 * 1080, y: true, width: 1920, height: 1080) - -220) < 3)
    #expect(abs(PositionUnits.shown(0.158 * 1920, y: false, width: 1920, height: 1080) - 158) < 3)
  }

  @Test func yCountsDownInTheHeightsUnit() {
    // the top edge is Y −500 and the bottom 500, in either shape
    #expect(PositionUnits.pixels(-500, y: true, width: 1080, height: 1920) == -960)
    #expect(PositionUnits.pixels(500, y: true, width: 1920, height: 1080) == 540)
    #expect(PositionUnits.shown(-960, y: true, width: 1080, height: 1920) == -500)
    // and back again
    let px = PositionUnits.pixels(-269, y: true, width: 1080, height: 1920)
    #expect(abs(PositionUnits.shown(px, y: true, width: 1080, height: 1920) - -269) < 1e-9)
    // X stays the width's in 9:16
    #expect(PositionUnits.pixels(500, y: false, width: 1080, height: 1920) == 540)
  }
}
