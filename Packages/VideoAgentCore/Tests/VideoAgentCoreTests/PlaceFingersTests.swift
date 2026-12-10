// The preview's fingers on the selected clip (PlaceFingers, the bookkeeping behind ClipPlaceGestures): each part works
// from where the clip was when that part began, a part's start stays until that part ends, the undo step comes when
// the last part ends, and a pinch's drag doesn't slide the clip.
import Testing
@testable import VideoAgentCore

@Suite struct PlaceFingersTests {
  typealias P = PlaceFingers.Place

  /// A drag, a pause (no updates while the finger is still), the drag again: no jump, one step.
  @Test func dragPauseDrag() {
    var f = PlaceFingers()
    var at = P(x: 10)
    at = f.move(dx: 30, dy: 0, now: at)!
    #expect(at.x == 40)
    // (a long pause: nothing arrives) then the same drag goes on, its translation still from where it began
    at = f.move(dx: 50, dy: 5, now: at)!
    #expect(at.x == 60 && at.y == 5, "from where the drag began, not added again: \(at)")
    #expect(f.end(.move) == "Move" && !f.going)
  }

  /// A pinch and a turn together; the pinch ends, the turn goes on: the turn keeps its start, the size stays, one step.
  @Test func pinchAndTurnThePinchEndsFirst() {
    var f = PlaceFingers()
    var at = P(zoom: 1, rotate: 10)
    at = f.size(1.5, now: at); at = f.turn(20, now: at)
    #expect(at.zoom == 1.5 && at.rotate == 30)
    at = f.size(2, now: at); at = f.turn(40, now: at)
    #expect(at.zoom == 2 && at.rotate == 50)
    #expect(f.end(.size) == nil && f.going, "the turn's still going: no step yet")
    at = f.turn(60, now: at)
    #expect(at.zoom == 2 && at.rotate == 70, "the turn from its own start, the size kept: \(at)")
    #expect(f.end(.turn) == "Size", "one step, named by the biggest change")
  }

  /// One finger of a pinch slides: left out while the pinch goes; the drag still going after carries on without a jump.
  @Test func aDragDuringAPinch() {
    var f = PlaceFingers()
    var at = P(x: 0, zoom: 1)
    at = f.move(dx: 10, dy: 0, now: at)!                  // a finger down and sliding
    #expect(at.x == 10)
    at = f.size(1.2, now: at)                              // a second finger: a pinch
    #expect(f.move(dx: 40, dy: 0, now: at) == nil, "no slide under the pinch")
    #expect(at.x == 10 && at.zoom == 1.2)
    #expect(f.end(.size) == nil)
    at = f.move(dx: 45, dy: 0, now: at)!                   // the pinch over, the first finger still sliding
    #expect(at.x == 10 && at.zoom == 1.2, "carries on from where the clip is: \(at)")
    at = f.move(dx: 55, dy: 0, now: at)!
    #expect(at.x == 20)
    #expect(f.end(.move) == "Size")
    // and a turn of a full turn and more is a plain number
    var g = PlaceFingers()
    #expect(g.turn(400, now: P(rotate: 350)).rotate == 750)
    #expect(g.end(.move) == nil, "a part that never began")
  }

  /// Two fingers land together: the pinch begins first and the drag is only ever left out while it goes. When the pinch
  /// ends and that finger keeps sliding, the clip carries on from where it is (the drag's translation has counted since
  /// the fingers landed), and a later drag of its own starts clean.
  @Test func aDragThatBeganUnderAPinch() {
    var f = PlaceFingers()
    var at = P(x: 100, zoom: 1)
    at = f.size(1.5, now: at)
    #expect(f.move(dx: 30, dy: 12, now: at) == nil && f.move(dx: 60, dy: 20, now: at) == nil)
    #expect(f.end(.size) == nil || !f.going)               // (the pinch was the only part: its step ends here)
    at = f.move(dx: 64, dy: 22, now: at)!                  // the finger left down slides on
    #expect(at.x == 100 && at.y == 0 && at.zoom == 1.5, "no jump by what it travelled under the pinch: \(at)")
    at = f.move(dx: 74, dy: 22, now: at)!
    #expect(at.x == 110 && at.y == 0)
    #expect(f.end(.move) == "Move")
    // a pinch whose drag ended under it, then a new drag: nothing held over
    var g = PlaceFingers()
    var p = P(x: 0)
    p = g.size(2, now: p)
    #expect(g.move(dx: 9, dy: 0, now: p) == nil)
    #expect(g.end(.move) == nil)
    _ = g.end(.size)
    p = g.move(dx: 5, dy: 0, now: p)!
    #expect(p.x == 5, "a new drag counts from its own start: \(p)")
  }
}
