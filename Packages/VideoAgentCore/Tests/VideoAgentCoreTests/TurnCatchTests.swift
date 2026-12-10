import Testing
import Foundation
@testable import VideoAgentCore

struct TurnCatchTests {
  @Test(arguments: [(0.76, 0.0), (2.1, 2.1), (-1.5, 0.0), (89.0, 90.0), (91.9, 90.0), (179.2, 180.0), (-179.2, -180.0),
                    (-90.8, -90.0), (45.0, 45.0), (3.0, 3.0), (-2.4, -2.4)])
  func catchesNearARightAngle(turn: Double, want: Double) {
    #expect(TurnCatch.caught(turn) == want, "\(turn) → \(TurnCatch.caught(turn))")
  }

  @Test func onlyWithinItsReach() {
    #expect(TurnCatch.reach == 2)
    #expect(TurnCatch.caught(1.99) == 0 && TurnCatch.caught(2.01) == 2.01)
    #expect(TurnCatch.isCaught(0.5) && !TurnCatch.isCaught(10))
  }
}
