// In › Morph: each letter in one after another, stretched out of shape (flat and wide, tall and thin, small and high)
// and springing back into the word, its foot on the line.
import Testing
@testable import VideoAgentCore

@Suite struct TextMorphAnimationTests {
  static func block(dur: Double = 1.0, out: Bool = false) -> EditDocument.TextBlock {
    var b = EditDocument.TextBlock(lines: ["MORPH"], size: 200, top: 800, from: 0, to: 4)
    if out { b.exit = EditDocument.TextMotion(kind: "morph", dur: dur); b.enter = .off }
    else { b.enter = EditDocument.TextMotion(kind: "morph", dur: dur) }
    return b
  }

  @Test func registeredAsALetterMoveAt08Seconds() {
    #expect(TextAnimations.moves.contains { $0.id == "morph" && $0.name == "Morph" })
    #expect(TextAnimations.letterMoves.contains("morph"))
    #expect(TextAnimations.startLength("morph") == 0.8)
    #expect(TextAnimations.matches(("morph", "Morph"), query: "stretch"))
  }

  @Test func lettersStartOutOfShapeInTurnAndSettle() throws {
    let f = try #require(TextAnimations.frame(Self.block(), at: 0.01))
    let l = try #require(f.letters)
    #expect(l.count == 5)
    // M flat and wide, sitting on the line; O tall and thin; R small and lifted
    #expect(l[0].scale * l[0].squash > 1.5 && l[0].scale < 0.4 && l[0].dy > 0, "M: \(l[0])")
    #expect(l[1].scale > 1.4 && l[1].scale * l[1].squash < 0.6, "O: \(l[1])")
    #expect(l[2].scale < 0.6 && l[2].dy < 0, "R: \(l[2])")
    // a later letter hasn't started yet
    #expect(l[4].opacity == 0)
    #expect(try #require(TextAnimations.frame(Self.block(), at: 1.0)).letters == nil, "settled whole")
  }

  @Test func springsPastItsShapeAndBack() {
    let mid = TextAnimations.morphPose(0, 0.6)        // the swing back past its own height
    #expect(mid.sy > 1 && mid.sx < 1, "\(mid)")
    let end = TextAnimations.morphPose(0, 0.99)
    #expect(abs(end.sx - 1) < 0.01 && abs(end.sy - 1) < 0.01 && abs(end.dy) < 0.01)
    #expect(TextAnimations.morphPose(3, 0).sx == TextAnimations.morphPose(0, 0).sx, "shapes take turns, three apart")
  }

  @Test func asAnOutTheFirstLetterLeavesFirst() throws {
    let b = Self.block(out: true)
    let f = try #require(TextAnimations.frame(b, at: 3.6))
    let l = try #require(f.letters)
    // (In backwards, as Wave and Bounce: the first letter goes first)
    #expect(l[0].opacity < l[4].opacity, "first letter is further gone: \(l[0].opacity) vs \(l[4].opacity)")
  }
}
