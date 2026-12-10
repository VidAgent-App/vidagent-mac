import Testing
import Foundation
import CoreGraphics
import CoreImage
@testable import VideoAgentCore

// Text animations that move each letter on its own (TextAnimations' letter-by-letter kinds): the letters' poses, the
// text's picture cut into its letters (Graphics.letterCells) and laid back together (Renderer.lettered), and the saved
// video's chunk keys.

private func block(_ lines: [String] = ["Wave hi"], enter: String? = nil, exit: String? = nil, loop: String? = nil) -> EditDocument.TextBlock {
  var b = EditDocument.TextBlock(lines: lines, size: 80, top: 400, from: 1, to: 5)
  b.enter = enter.map { .init(kind: $0, dur: 1) } ?? .off
  b.exit = exit.map { .init(kind: $0, dur: 1) } ?? .off
  b.loop = loop.map { .init(kind: $0, speed: 1) }
  return b
}

@Test func theLetterKindsAreInTheLists() {
  for k in ["wave", "random-type", "random-pop", "bounce", "fly-out"] { #expect(TextAnimations.isMove(k) && TextAnimations.letterMoves.contains(k), "\(k)") }
  for k in ["wave", "dance", "bounce"] { #expect(TextAnimations.isLoop(k) && TextAnimations.letterLoops.contains(k), "\(k)") }
  #expect(TextAnimations.byLetter(block(enter: "wave")) && TextAnimations.byLetter(block(loop: "dance")))
  #expect(!TextAnimations.byLetter(block(enter: "rise", loop: "float")), "the whole-text ones don't")
  #expect(TextAnimations.moves.count == Set(TextAnimations.moves.map(\.id)).count && TextAnimations.loops.count == Set(TextAnimations.loops.map(\.id)).count)
}

@Test func aWaveInBringsTheLettersUpOneAfterAnother() throws {
  let b = block(enter: "wave")
  let mid = try #require(TextAnimations.frame(b, at: 1.4)?.letters)
  #expect(mid.count == 7, "a pose per letter, the space too")
  #expect(mid[0].opacity > mid[6].opacity && mid[0].dy < mid[6].dy, "the first is further in than the last: \(mid.map(\.dy))")
  #expect(TextAnimations.frame(b, at: 1)?.letters?.allSatisfy { $0.opacity == 0 } == true, "nothing shows at its start")
  #expect(TextAnimations.frame(b, at: 2.2) == .still, "settled: drawn whole again")
  #expect(abs(mid[1].dy - -2.8350415756799983) < 1e-9, "a little past its place: \(mid[1].dy)")
  // an Out: the first letter goes first, up and away
  let out = try #require(TextAnimations.frame(block(exit: "wave"), at: 4.5)?.letters)
  #expect(out[0].opacity < out[6].opacity && out[0].dy < 0, "\(out.map(\.opacity))")
}

@Test func aBounceDropsLettersInFromAbove() throws {
  let l = try #require(TextAnimations.frame(block(enter: "bounce"), at: 1.3)?.letters)
  #expect(l[6].dy < 0 && l[6].dy < l[0].dy, "the later letters are still above: \(l.map(\.dy))")
  #expect(TextAnimations.bounced(0) == 0 && abs(TextAnimations.bounced(1) - 1) < 1e-9)
}

@Test func aRandomTypewriterScramblesTheNewestLetters() throws {
  let b = block(["ABCDEFGH"], enter: "random-type")
  let l = try #require(TextAnimations.frame(b, at: 1.5)?.letters)   // halfway: head at 5 of 8 (+2)
  #expect(l[0] == .still && l[1] == .still && l[2] == .still, "the first are typed: \(l)")
  #expect(l[3].shows != nil && l[4].shows != nil && l[3].shows != 3 && l[4].shows != 4, "the newest two are other letters for now")
  #expect(l[5].opacity == 0 && l[7].opacity == 0, "the rest aren't out yet")
  #expect(l[3].shows == 5 && l[4].shows == 1, "the stand-ins: \(l[3].shows ?? -1), \(l[4].shows ?? -1)")
  #expect(TextAnimations.frame(b, at: 2.1) == .still)
  // a space isn't scrambled: it stays empty until it's typed
  let spaced = try #require(TextAnimations.frame(block(["A B"], enter: "random-type"), at: 1.5)?.letters)
  #expect(spaced[1].shows == nil)
  #expect(spaced.compactMap(\.shows).allSatisfy { $0 != 1 }, "nor shown in another's place")
}

@Test func aRandomPopIsTheSameEveryTime() throws {
  let b = block(["ABCDEFGH"], enter: "random-pop")
  let a = try #require(TextAnimations.frame(b, at: 1.5)?.letters), again = try #require(TextAnimations.frame(b, at: 1.5)?.letters)
  #expect(a == again)
  #expect(Set(a.map(\.opacity)).count > 2, "the letters aren't in step: \(a.map(\.opacity))")
  // `unit` is pinned to these values
  #expect(abs(TextAnimations.unit(0, 7) - 0.6164100968744606) < 1e-12 && abs(TextAnimations.unit(5, 3) - 0.9299225199501961) < 1e-12)
}

@Test func theLetterLoopsKeepGoing() throws {
  let wave = try #require(TextAnimations.frame(block(loop: "wave"), at: 2.3)?.letters)
  #expect(Set(wave.map { ($0.dy * 100).rounded() }).count > 3, "a wave along the word")
  let dance = try #require(TextAnimations.frame(block(loop: "dance"), at: 2.3)?.letters)
  #expect(dance.allSatisfy { $0.tint != nil && $0.dy <= 0 } && Set(dance.map(\.tint)).count == 7, "each letter its own colour")
  let bounce = try #require(TextAnimations.frame(block(loop: "bounce"), at: 2.3)?.letters)
  #expect(bounce.allSatisfy { $0.dy <= 0 && $0.dy >= -0.35 * 80 })
  // with an In by letter too: both at once
  let both = try #require(TextAnimations.frame(block(enter: "wave", loop: "dance"), at: 1.4)?.letters)
  #expect(both[6].opacity < 1 && both[6].tint != nil)
  let c = TextAnimations.tint(0)
  #expect(c.r == 1 && c.g < 0.5 && c.b < 0.5, "hue 0 is red: \(c)")
}

@Test func aTextsPictureCutIntoItsLettersTilesIt() throws {
  for b in [block(["Wave hi", "two"]), { var b = block(["Hi there"]); b.style = "plain"; b.align = "left"; return b }(),
            { var b = block(["Look"]); b.look = Cover.Look(); b.look?.fill = "#ffcc00"; return b }()] {
    let r = try #require(Graphics.textBlock(b, frameW: 1080))
    let size = CGSize(width: r.image.width, height: r.image.height)
    let cells = try #require(Graphics.letterCells(b, frameW: 1080, origin: r.origin, size: size))
    #expect(cells.count == b.lines.joined().count)
    let area = cells.reduce(0.0) { $0 + $1.piece.width * $1.piece.height }
    #expect(abs(area - size.width * size.height) < 0.5, "the pieces cover the picture: \(area) of \(size.width * size.height)")
    for (i, a) in cells.enumerated() { for c in cells[(i + 1)...] { #expect(a.piece.intersection(c.piece).isEmpty || a.piece.intersection(c.piece).width * a.piece.intersection(c.piece).height == 0) } }
    #expect(cells.allSatisfy { $0.piece.minX == $0.piece.minX.rounded() && $0.piece.minY == $0.piece.minY.rounded() }, "on whole pixels")
    #expect(cells.allSatisfy { $0.piece.contains(CGPoint(x: $0.glyph.midX, y: $0.glyph.midY)) }, "each letter inside its piece")
  }
  var curved = block()
  var arch = EditDocument.Typography()
  arch.curve = 90
  curved.typography = arch
  let r = try #require(Graphics.textBlock(curved, frameW: 1080))
  #expect(Graphics.letterCells(curved, frameW: 1080, origin: r.origin, size: CGSize(width: r.image.width, height: r.image.height)) == nil, "a curve's letters aren't in a row")
}

@Test func lettersAtRestLayBackIntoThePicture() throws {
  let b = block(["Wavy text"])
  let r = try #require(Graphics.textBlock(b, frameW: 1080))
  let cells = try #require(Graphics.letterCells(b, frameW: 1080, origin: r.origin, size: CGSize(width: r.image.width, height: r.image.height)))
  let picture = CIImage(cgImage: r.image)
  let ctx = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
  func pixels(_ i: CIImage) -> [UInt8] {
    var out = [UInt8](repeating: 0, count: r.image.width * r.image.height * 4)
    ctx.render(i, toBitmap: &out, rowBytes: r.image.width * 4, bounds: picture.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
    return out
  }
  let whole = pixels(picture)
  let still = pixels(Renderer.lettered(picture, cells: cells, poses: Array(repeating: .still, count: cells.count), scale: 1))
  #expect(whole == still, "the pieces put back are the picture")
  var poses = Array(repeating: LetterPose.still, count: cells.count)
  poses[0].dy = -40
  let moved = pixels(Renderer.lettered(picture, cells: cells, poses: poses, scale: 1))
  #expect(moved != whole, "a letter moved")
  // only the first letter's column changed
  let right = Int(cells[1].piece.minX) + 2, w = r.image.width
  var changedRight = 0
  for y in 0..<r.image.height { for x in right..<w where moved[(y * w + x) * 4 + 3] != whole[(y * w + x) * 4 + 3] { changedRight += 1 } }
  #expect(changedRight == 0, "the other letters stayed put")
}

@Test func aLabelsShapeAndWordsDrawnApartMakeTheLabel() throws {
  var b = block(["Label me"])
  b.color = "#2050e0"
  #expect(Graphics.labelled(b))
  let all = try #require(Graphics.textBlock(b, frameW: 1080)), shape = try #require(Graphics.textBlock(b, frameW: 1080, part: .shape))
  let words = try #require(Graphics.textBlock(b, frameW: 1080, part: .words))
  #expect(shape.origin == all.origin && words.origin == all.origin && shape.image.width == all.image.width && words.image.height == all.image.height)
  let ctx = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
  func pixels(_ i: CIImage) -> [UInt8] {
    var out = [UInt8](repeating: 0, count: all.image.width * all.image.height * 4)
    ctx.render(i, toBitmap: &out, rowBytes: all.image.width * 4, bounds: CGRect(x: 0, y: 0, width: all.image.width, height: all.image.height), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
    return out
  }
  let whole = pixels(CIImage(cgImage: all.image)), apart = pixels(CIImage(cgImage: words.image).composited(over: CIImage(cgImage: shape.image)))
  #expect(zip(whole, apart).allSatisfy { abs(Int($0) - Int($1)) <= 2 }, "the words over the shape are the label")
  var outlined = b
  outlined.style = "outline"
  #expect(!Graphics.labelled(outlined))
  // the app counts an emoji with its variation selector as one letter
  #expect(TextAnimations.frame(block(["I \u{2764}\u{FE0F} u"], loop: "wave"), at: 2)?.letters?.count == 5)
}

@Test func flyOutFlipsTheLettersOffLastFirst() throws {
  let mid = try #require(TextAnimations.frame(block(["Fly out"], exit: "fly-out"), at: 4.1)?.letters)
  #expect(mid.count == 7)
  #expect(abs(mid[6].dx - 13.171610813662273) < 1e-6 && abs(mid[6].dy - -22.153326811581) < 1e-6 && abs(mid[6].squash - 0.23446738739748058) < 1e-6,
          "the last letter off first, flipping: \(mid[6])")
  #expect(mid[0] == .still && mid[3] == .still, "the first letter and the space still in place")
  let late = try #require(TextAnimations.frame(block(["Fly out"], exit: "fly-out"), at: 4.95)?.letters)
  #expect(late[0].opacity < 1 && late[6].opacity == 0, "the first letter the last to go")
  #expect(TextAnimations.frame(block(["Fly out"], exit: "fly-out"), at: 3.9)?.letters == nil, "before it, drawn whole")
  // drawn: a flipped letter is narrower (its piece squashed about its middle)
  let b = block(["O"])
  let r = try #require(Graphics.textBlock(b, frameW: 1080))
  let cells = try #require(Graphics.letterCells(b, frameW: 1080, origin: r.origin, size: CGSize(width: r.image.width, height: r.image.height)))
  var pose = LetterPose.still
  pose.squash = 0.3
  let picture = CIImage(cgImage: r.image)
  let ctx = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
  func inkWidth(_ i: CIImage) -> Int {
    var out = [UInt8](repeating: 0, count: r.image.width * r.image.height * 4)
    ctx.render(i, toBitmap: &out, rowBytes: r.image.width * 4, bounds: picture.extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
    let xs = (0..<r.image.width).filter { x in (0..<r.image.height).contains { out[($0 * r.image.width + x) * 4 + 3] > 128 } }
    return (xs.max() ?? 0) - (xs.min() ?? 0)
  }
  let whole = inkWidth(picture), flipped = inkWidth(Renderer.lettered(picture, cells: cells, poses: [pose], scale: 1))
  #expect(flipped < whole / 2 && flipped > 0, "\(flipped) against \(whole)")
}

@Test func aLetterAnimationChangesTheChunkKeyOnlyWhileItRuns() throws {
  func doc(_ b: EditDocument.TextBlock) throws -> EditDocument {
    let json: [String: Any] = ["pieces": [["clip": "A", "in": 0.0, "out": 6.0]], "texts": [try JSONSerialization.jsonObject(with: JSONEncoder().encode(b))]]
    return try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: json))
  }
  func key(_ d: EditDocument, _ f: Int) -> String { ChunkedRender.descriptor(d, renderer: Renderer(d, media: [:]), frame: f, graphicsKey: "") }
  let still = try doc(block()), wave = try doc(block(loop: "wave")), waveIn = try doc(block(enter: "wave"))
  #expect(!key(still, 60).contains("|ltr:"), "a text with no letter moves keeps the key it had")
  #expect(key(wave, 60).contains("|ltr:") && key(wave, 60) != key(wave, 61), "each frame of a wave is its own")
  #expect(key(waveIn, 40).contains("|ltr:") && !key(waveIn, 90).contains("|ltr:"), "an In's letters only while it comes in")
  let flying = try doc(block(exit: "fly-out"))
  #expect(key(flying, 135).contains("s0.") || key(flying, 135).contains("s-"), "a letter's flip is in the key")
}
