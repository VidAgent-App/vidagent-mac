// A text added with Add text starts at or before the playhead, never a hair after it: the preview draws a text from
// its start, so one rounded up past the playhead wasn't on the picture after Done.
import Testing
import Foundation
@testable import VideoAgentCore

@Suite struct TextAtPlayheadTests {
  private let cut = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.0, "out": 20.0]]], sourceLength: ["A": 30])

  static let times: [Double] = [0.1, 0.5, 0.1, 0.5, 0.1.nextUp, 0.5.nextDown, 0.0995, 0.0004, 12.3456, Double(3) / 30, Double(15) / 30]

  @Test(arguments: times)
  func theNewTextCoversThePlayhead(at t: Double) throws {
    let d = try #require(cut.draftText(size: 70, top: 500, at: t))
    #expect(d.from <= t, "starts at or before the playhead: \(d.from) vs \(t)")
    #expect(t - d.from < 0.001 + 1e-9, "within a thousandth of it: \(d.from) vs \(t)")
    #expect(d.to > t)
  }

  static let thousandths: [Double] = [1.001, 1.005, 1.003, 12.345]

  @Test(arguments: thousandths)
  func anExactThousandthStaysWhereItIs(at t: Double) throws {
    let d = try #require(cut.draftText(size: 70, top: 500, at: t))
    #expect(d.from == t, "not a thousandth earlier: \(d.from) vs \(t)")
  }

  @Test func justUnderAThousandthGoesToTheOneBefore() throws {
    let t = 0.203.nextDown                                   // the nearest thousandth (0.203) is after it
    let d = try #require(cut.draftText(size: 70, top: 500, at: t))
    #expect(d.from <= t && d.from == 0.202, "\(d.from) vs \(t)")
  }

  @Test func everyFrameAtThirtyAndTwentyFourAFrameStepsIsCovered() throws {
    for fps in [24.0, 30.0, 60.0] {
      for n in 0..<600 {
        let t = Double(n) / fps, d = try #require(cut.draftText(size: 70, top: 500, at: t))
        #expect(d.from <= t, "frame \(n) at \(fps): \(d.from) vs \(t)")
      }
    }
  }

  @Test func addTextAtThePlayheadToo() throws {
    var c = cut
    let added = c.addText(["Hello"], size: 70, top: 500, at: 0.1)
    let i = try #require(added)
    #expect(c.texts[i].from <= 0.1)
  }
}
