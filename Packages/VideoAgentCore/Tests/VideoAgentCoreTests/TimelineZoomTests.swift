import Testing
import Foundation
@testable import VideoAgentCore

/// The timeline's zoom: pinch, the Mac's ⌘= ⌘- and ⇧Z, and ⌘ with a scroll, all inside the same limits.
@Suite struct TimelineZoomTests {
  @Test func keysStepInAndOutAndUndoEachOther() {
    let a = TimelineZoom.stepped(60, in: true)
    #expect(abs(a - 90) < 1e-9)
    #expect(abs(TimelineZoom.stepped(a, in: false) - 60) < 1e-9, "⌘- after ⌘= is back where it was")
  }

  @Test func everyWayStopsAtTheLimits() {
    #expect(TimelineZoom.stepped(1190, in: true) == 1200)
    #expect(TimelineZoom.stepped(9, in: false) == 8)
    #expect(TimelineZoom.pinched(from: 900, magnification: 3) == 1200)
    #expect(TimelineZoom.pinched(from: 20, magnification: 0.1) == 8)
    #expect(TimelineZoom.scrolled(60, by: 10_000) == 1200)
    #expect(TimelineZoom.scrolled(60, by: -10_000) == 8)
  }

  @Test func scrollingTowardsTheEndZoomsInAndBackComesBack() {
    let near = TimelineZoom.scrolled(60, by: 10)
    #expect(near > 60 && near < 64, "a wheel's click is a few percent")
    #expect(abs(TimelineZoom.scrolled(near, by: -10) - 60) < 1e-9)
    #expect(TimelineZoom.scrolled(60, by: 0) == 60)
  }

  @Test func fitPutsTheWholeVideoOnEitherHalfOfTheStrip() {
    // 20 s on a 1,000-point strip: 476 points either side of the playhead hold all 20 s
    let pps = TimelineZoom.fit(length: 20, width: 1000)
    #expect(abs(pps - 476.0 / 20) < 1e-9)
    #expect(20 * pps <= 1000 / 2, "from the start or the end the other end is on screen")
    #expect(TimelineZoom.fit(length: 0.1, width: 1000) == 1200, "a short video as near as it goes")
    #expect(TimelineZoom.fit(length: 3600, width: 1000) == 8, "an hour as far out as it goes")
    #expect(TimelineZoom.fit(length: 0, width: 1000) == 60, "nothing to fit: as it opens")
  }

  /// Zoomed in as far as it goes a frame at 30 fps is 40 points (wide enough to trim one), and the ruler counts frames
  /// between the seconds: every 2 at 30 fps, every frame's own number in its second.
  @Test func zoomedInTheRulerCountsFrames() {
    #expect(TimelineZoom.range.upperBound / 30 >= 40, "a frame at 30 fps 40 points wide")
    let marks = TimelineZoom.marks(from: 0, to: 1, pps: 1200, fps: 30)
    #expect(marks.map(\.label) == ["00:00"] + stride(from: 2, to: 30, by: 2).map { "\($0)f" } + ["00:01"], "\(marks.map(\.label))")
    #expect(abs(marks[1].t - 2.0 / 30) < 1e-12)
    // at 24 fps, from each second (24 isn't a multiple of 5): 0, 5, 10, 15, 20
    let film = TimelineZoom.marks(from: 3, to: 3.99, pps: 400, fps: 24)
    #expect(film.map(\.label) == ["00:03", "5f", "10f", "15f", "20f"], "\(film.map(\.label))")
    #expect(TimelineZoom.marks(from: 3, to: 4, pps: 200, fps: 24).map(\.label) == ["00:03", "10f", "00:04"], "20f, 4 frames from the next second, left out")
    // further out, seconds as before, a half second its frame
    #expect(TimelineZoom.marks(from: 0, to: 2, pps: 60, fps: 30).map(\.label) == ["00:00", "00:01", "00:02"])
    #expect(TimelineZoom.marks(from: 0, to: 1, pps: 120, fps: 30).map(\.label) == ["00:00", "15f", "00:01"])
  }
}
