import Testing
import Foundation
@testable import VideoAgentCore
import CoreGraphics
import ImageIO

/// The video's cover: read from the edit (leniently), its default words, and drawn (the frame, then its layers).
@Suite struct CoverTests {
  @Test func readFromTheEditAndWrittenBack() throws {
    let edit: [String: Any] = ["pieces": [["clip": "A", "in": 0.0, "out": 5.0]],
                               "cover": ["time": 2.5, "auto": true, "layers": [
                                 ["kind": "text", "id": "t1", "x": 0.5, "y": 0.3, "size": 0.08, "text": "Big\nnews", "style": "outline"],
                                 ["kind": "hologram", "id": "x"],                  // a kind this app doesn't know: left out
                                 ["kind": "sticker", "image": "https://example.com/s.png", "size": 0.3, "rotate": 15, "flipX": true],
                               ]]]
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: edit))
    let c = try #require(doc.cover)
    #expect(c.time == 2.5 && c.auto == true && c.layers.count == 2)
    #expect(c.layers[0].lines == ["Big", "news"] && c.layers[0].style == "outline")
    #expect(c.layers[1].kind == .sticker && c.layers[1].rotate == 15 && c.layers[1].flipX == true && !c.layers[1].id.isEmpty)
    let again = try #require(Cover(json: c.json))
    #expect(again == c && again.fingerprint == c.fingerprint)
    var moved = c; moved.layers[0].x = 0.4
    #expect(moved.fingerprint != c.fingerprint)
    // a cover that can't be read at all leaves the rest of the edit readable
    let bad = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: ["pieces": [], "cover": "nope"]))
    #expect(bad.cover == nil)
  }

  /// The frame is kept on its footage: a cut reordered or trimmed since still finds it; a cut without that footage uses
  /// the second it was picked at.
  @Test func theFrameStaysOnItsFootage() {
    let edit: [String: Any] = ["pieces": [["clip": "A", "in": 0.0, "out": 4.0], ["clip": "B", "in": 2.0, "out": 6.0]]]
    var cut = TimelineCut(edit: edit, sourceLength: ["A": 10, "B": 10])
    var cover = Cover()
    cover.pick(5, in: cut)                                 // 1 s into B, which starts at 2 s of its clip
    #expect(cover.clip == "B" && cover.at == 3 && cover.time == 5)
    _ = cut.move(1, to: 0)                                 // B first now
    #expect(abs(cover.frame(in: cut) - 1) < 1e-9, "the same footage, wherever its clip is")
    cut.trimStart(0, to: 3)                                // B trimmed by a second at its start
    #expect(abs(cover.frame(in: cut)) < 1e-9)
    _ = cut.delete(0)                                      // B gone: the second it was picked at, inside the video
    #expect(abs(cover.frame(in: cut) - min(5, cut.duration - 0.01)) < 1e-9)
    let ai = Cover(time: 2.5)                              // an AI's: a second only
    #expect(ai.frame(in: cut) == 2.5)
    // footage shown twice (a piece duplicated): the showing that was picked, not the first
    let twice = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.0, "out": 4.0], ["clip": "B", "in": 2.0, "out": 6.0],
                                              ["clip": "A", "in": 1.0, "out": 3.0]]], sourceLength: ["A": 10, "B": 10])
    var again = Cover()
    again.pick(8.5, in: twice)                             // 0.5 s into the second A, at 1.5 s of the clip
    #expect(again.clip == "A" && again.at == 1.5)
    #expect(abs(again.frame(in: twice) - 8.5) < 1e-9, "the later showing, as picked")
    again.pick(1.5, in: twice)                             // the same footage in the first A
    #expect(abs(again.frame(in: twice) - 1.5) < 1e-9)
  }

  @Test func theDefaultWordsAreTheFirstSentenceShort() {
    #expect(Cover.hook(["Hello", "there", "this", "is", "red.", "And", "more"]) == "Hello there this\nis red")
    #expect(Cover.hook(["Would", "you", "drink", "this?", "Really"]) == "Would you drink\nthis?")
    #expect(Cover.hook(["one", "two", "three", "four", "five", "six", "seven", "eight"]) == "one two three\nfour five six\nseven")
    #expect(Cover.hook(["", "  "]) == nil && Cover.hook([]) == nil && Cover.hook(["..."]) == nil)
  }

  /// A red frame with a white label in its top half and a blue photo turned in its bottom half.
  @Test func drawnFrameThenLayers() throws {
    let red = try #require(Self.solid(r: 1, g: 0, b: 0, w: 90, h: 160))
    var cover = Cover(time: 1)
    cover.layers = [Cover.Layer(kind: .text, x: 0.5, y: 0.25, size: 0.12, text: "HI")]
    var photo = Cover.Layer(kind: .photo, x: 0.5, y: 0.75, size: 0.5)
    photo.image = "blue"; photo.rotate = 90; photo.opacity = 1
    cover.layers.append(photo)
    let blue = try #require(Self.solid(r: 0, g: 0, b: 1, w: 40, h: 20))
    let img = try #require(CoverPainter.draw(cover, base: red, size: CGSize(width: 360, height: 640)) { $0.image == "blue" ? blue : nil })
    #expect(img.width == 360 && img.height == 640)
    let px = try #require(Self.pixels(img))
    func at(_ x: Int, _ y: Int) -> (r: UInt8, g: UInt8, b: UInt8) { px[(y * 360 + x)] }
    #expect(at(10, 10).r > 200 && at(10, 10).g < 40, "the frame fills it")
    // the label's white is round the words, in the middle of the top half
    var labelCount = 0
    for x in 150...210 {
      for y in 140...180 {
        let p = at(x, y)
        if p.r > 220 && p.g > 220 && p.b > 220 { labelCount += 1 }
      }
    }
    #expect(labelCount > 100, "the text's label is drawn where it was put")
    // the photo, 180 × 90 turned upright: 90 wide and 180 tall around (180, 480)
    #expect(at(180, 420).b > 200 && at(180, 420).r < 40, "the photo is turned (taller than wide)")
    #expect(at(110, 480).r > 200, "and not as wide as before it turned")
  }

  @Test func aTextsPictureLeavesRoomAround() throws {
    let t = try #require(CoverPainter.text(Cover.Layer(kind: .text, size: 0.1, text: "Hello\nthere"), frameWidth: 1080))
    #expect(t.margin == 40)
    #expect(t.image.height > 2 * 108 && t.image.height < 2 * 108 + 2 * 40 + 80, "two lines and the room around them")
    #expect(t.image.width < 1080, "only as wide as the words")
    #expect(CoverPainter.text(Cover.Layer(kind: .text, size: 0.1, text: "  \n "), frameWidth: 1080) == nil)
  }

  /// A template's look (CoverText): the fill, two outlines round it, a box behind, a gradient from top to bottom,
  /// the letters' case.
  @Test func aRicherLookDrawsEveryPart() throws {
    func draw(_ look: Cover.Look, _ words: String = "HI") throws -> (img: CGImage, px: [(r: UInt8, g: UInt8, b: UInt8)], a: [UInt8]) {
      var l = Cover.Layer(kind: .text, size: 0.25, text: words)
      l.font = "Archivo Black"; l.look = look
      let t = try #require(CoverPainter.text(l, frameWidth: 1080))
      return (t.image, try #require(Self.pixels(t.image)), try #require(Self.alpha(t.image)))
    }
    let outlined = try draw(Cover.Look(fill: "#FFD400", outline: 0.05, outlineColor: "#000000", outline2: 0.04, outline2Color: "#FFFFFF"))
    let colours = zip(outlined.px, outlined.a).filter { $0.1 > 250 }.map(\.0)
    #expect(colours.contains { $0.r > 240 && $0.g > 190 && $0.b < 40 }, "the yellow fill")
    #expect(colours.contains { $0.r < 30 && $0.g < 30 && $0.b < 30 }, "the black outline")
    #expect(colours.contains { $0.r > 240 && $0.g > 240 && $0.b > 240 }, "the white outline round it")
    #expect(outlined.a.first == 0 && outlined.a.last == 0, "see-through round it")
    // a gradient, red at the top to blue at the bottom
    let graded = try draw(Cover.Look(gradient: ["#FF0000", "#0000FF"], angle: 180))
    let w = graded.img.width
    let rows = (0..<graded.img.height).filter { y in (0..<w).contains { graded.a[y * w + $0] > 250 } }
    let top = try #require(rows.first), bottom = try #require(rows.last)
    let topPx = (0..<w).compactMap { graded.a[top * w + $0] > 250 ? graded.px[top * w + $0] : nil }
    let bottomPx = (0..<w).compactMap { graded.a[bottom * w + $0] > 250 ? graded.px[bottom * w + $0] : nil }
    #expect(topPx.allSatisfy { $0.r > $0.b } && bottomPx.allSatisfy { $0.b > $0.r }, "red above, blue below")
    // a box behind the line
    let boxed = try draw(Cover.Look(fill: "#FFFFFF", box: "#000000", boxRadius: 0, boxPad: [0.3, 0.1]))
    let mid = boxed.img.height / 2 * boxed.img.width
    #expect(boxed.a[mid + 2 * Int(boxed.img.width) / 3 - 40] > 250 || boxed.a[mid + Int(boxed.img.width) / 2] > 250, "the box is solid behind the words")
    // a look with short lists or wild numbers (as an AI might send) still draws, at a sane size
    _ = try draw(Cover.Look(fill: "#FFFFFF", shadow: [0.1], box: "#000000", boxPad: [0.2]))
    _ = try draw(Cover.Look(fill: "#FFFFFF", box: "#000000", boxPad: []))
    let wild = try draw(Cover.Look(fill: "#FFFFFF", outline: 1e9, shadow: [0, 0, 1e308], glow: -4, box: "#000000", boxPad: [-5, .infinity],
                                   spacing: 1e9, slant: 1e9))
    #expect(wild.img.width < 16_384 && wild.img.height < 16_384, "kept to sizes a picture can have")
    // a gradient runs across the words, not the picture: a wide line still goes from the first colour to the last
    let wide = try draw(Cover.Look(gradient: ["#FF0000", "#0000FF"], angle: 180, glow: 0.5), "HELLO THERE WORLD")
    let ww = wide.img.width
    let lit = (0..<wide.img.height).filter { y in (0..<ww).contains { wide.a[y * ww + $0] > 250 && Int(wide.px[y * ww + $0].r) + Int(wide.px[y * ww + $0].b) > 200 } }
    func average(_ y: Int) -> (r: Double, b: Double) {
      let row = (0..<ww).filter { wide.a[y * ww + $0] > 250 }.map { wide.px[y * ww + $0] }
      return (Double(row.map { Int($0.r) }.reduce(0, +)) / Double(max(1, row.count)), Double(row.map { Int($0.b) }.reduce(0, +)) / Double(max(1, row.count)))
    }
    let topRow = average(try #require(lit.first)), bottomRow = average(try #require(lit.last))
    #expect(topRow.r > 170 && topRow.b < 90, "the words' top is the first colour (\(topRow))")
    #expect(bottomRow.b > 170 && bottomRow.r < 90, "the words' bottom is the last colour (\(bottomRow))")
    // the letters' case
    let lower = try draw(Cover.Look(letterCase: "lower"), "ABC"), upper = try draw(Cover.Look(letterCase: "upper"), "abc")
    #expect(lower.img.width < upper.img.width, "lower case is narrower than capitals")
  }

  /// A look keeps the text's alignment (left, centred, right), and its box's room above and below fits in the picture.
  @Test func aLookKeepsItsAlignmentAndItsBoxFits() throws {
    func picture(_ align: String?, _ look: Cover.Look) throws -> (w: Int, h: Int, a: [UInt8]) {
      var l = Cover.Layer(kind: .text, size: 0.1, text: "A long first line\nShort")
      l.font = "Archivo Black"; l.align = align; l.look = look
      let t = try #require(CoverPainter.text(l, frameWidth: 1080))
      return (t.image.width, t.image.height, try #require(Self.alpha(t.image)))
    }
    /// Each line's (top half's, bottom half's) first and last opaque column.
    func edges(_ p: (w: Int, h: Int, a: [UInt8])) -> (first: (Int, Int), last: (Int, Int)) {
      func cols(_ rows: Range<Int>) -> [Int] { rows.flatMap { y in (0..<p.w).filter { p.a[y * p.w + $0] > 128 } } }
      let top = cols(0..<p.h / 2), bottom = cols(p.h / 2..<p.h)
      return ((top.min() ?? -1, bottom.min() ?? -1), (top.max() ?? -1, bottom.max() ?? -1))
    }
    let plain = Cover.Look(fill: "#FFFFFF")
    let left = edges(try picture("left", plain)), centred = edges(try picture(nil, plain)), right = edges(try picture("right", plain))
    #expect(abs(left.first.0 - left.first.1) <= 4, "left: both lines start together")
    #expect(abs(right.last.0 - right.last.1) <= 4, "right: both lines end together")
    #expect(centred.first.1 - centred.first.0 > 20 && centred.last.0 - centred.last.1 > 20, "centred: the short line sits in the middle")
    // a box with a font size of room above and below: all of it in the picture, see-through round it
    let boxed = try picture(nil, Cover.Look(fill: "#FFFFFF", box: "#000000", boxRadius: 0, boxPad: [0.1, 1]))
    #expect((0..<boxed.w).allSatisfy { boxed.a[$0] == 0 }, "the box isn't cut at the top")
    #expect((0..<boxed.w).allSatisfy { boxed.a[(boxed.h - 1) * boxed.w + $0] == 0 }, "nor at the bottom")
    #expect((0..<boxed.h).contains { y in boxed.a[y * boxed.w + boxed.w / 2] > 250 }, "the box is drawn")
  }

  /// A wide outline round an O fills its middle: grown as a mask, not stroked (a pen wider than the counter, stroked
  /// round it, left a hole there), for a see-through shadow's ring (a paper box) as for the letters' own.
  @Test func aWideOutlineLeavesNoHoleInAnO() throws {
    for look in [Cover.Look(fill: "#000000", shadows: [Cover.Look.Shade(x: 0, y: 0, color: "#00000000", outlines: [Cover.Look.Ring(width: 0.45, color: "#FFFFFF")])]),
                 Cover.Look(fill: "#000000", outlines: [Cover.Look.Ring(width: 0.7, color: "#FFFFFF")])] {
      for word in ["O", "o", "0"] {
        var l = Cover.Layer(kind: .text, size: 0.25, text: word)
        l.font = "Montserrat"; l.look = look
        let t = try #require(CoverPainter.text(l, frameWidth: 1080))
        let a = try #require(Self.alpha(t.image)), px = try #require(Self.pixels(t.image)), w = t.image.width, h = t.image.height
        // the counter's middle: halfway between the letter's black edges, on the row through its middle
        let rows = (0..<h).filter { y in (0..<w).contains { a[y * w + $0] > 250 && px[y * w + $0].r < 30 } }
        let y = try #require(rows.isEmpty ? nil : (rows.first! + rows.last!) / 2)
        let ink = (0..<w).filter { a[y * w + $0] > 250 && px[y * w + $0].r < 30 }
        let x = try #require(ink.isEmpty ? nil : (ink.first! + ink.last!) / 2)
        #expect(a[y * w + x] > 250 && px[y * w + x].r > 225, "\(word)'s middle is filled white (\(a[y * w + x]), \(px[y * w + x]))")
      }
    }
    // a drop shadow under a wide outline is still cast, below it
    var l = Cover.Layer(kind: .text, size: 0.25, text: "HI")
    l.font = "Montserrat"
    l.look = Cover.Look(fill: "#000000", outline: 0.15, outlineColor: "#FFFFFF", shadow: [0, 0.3, 0], shadowColor: "#FF0000")
    let t = try #require(CoverPainter.text(l, frameWidth: 1080))
    let a = try #require(Self.alpha(t.image)), px = try #require(Self.pixels(t.image)), w = t.image.width, h = t.image.height
    func rows(_ keep: (Int) -> Bool) -> [Int] { (0..<h).filter { y in (0..<w).contains { keep(y * w + $0) } } }
    let white = rows { a[$0] > 250 && px[$0].g > 225 }, red = rows { a[$0] > 250 && px[$0].r > 225 && px[$0].g < 40 }
    let whiteEnd = try #require(white.last), redEnd = try #require(red.last)
    #expect(redEnd > whiteEnd + 30, "the red shadow falls below the outline (\(redEnd) vs \(whiteEnd))")
  }

  /// A gradient's colours one a letter in turn (`cycle`): each letter is one plain colour, the next in the list, and the
  /// second line goes on from where the first left off (a line break counting as one).
  @Test func coloursGoOneALetterInTurn() throws {
    var l = Cover.Layer(kind: .text, size: 0.2, text: "HHH\nHH")
    l.font = "Montserrat"
    l.look = Cover.Look(fill: "#FF0000", gradient: ["#FF0000", "#00FF00", "#0000FF"], gradientEach: "cycle")
    let t = try #require(CoverPainter.text(l, frameWidth: 1080))
    let a = try #require(Self.alpha(t.image)), px = try #require(Self.pixels(t.image)), w = t.image.width, h = t.image.height
    /// The colour of each letter along a row: runs of solid ink, red, green or blue by its strongest channel.
    func letters(_ y: Int) -> [String] {
      var out: [String] = [], inLetter = false
      for x in 0..<w {
        let p = px[y * w + x], solid = a[y * w + x] > 250
        if solid && !inLetter {
          // (an H's two strokes, or one run through its crossbar: a colour once however often it's met in a row)
          let c = p.r > p.g && p.r > p.b ? "r" : p.g > p.b ? "g" : "b"
          if out.last != c { out.append(c) }
        }
        inLetter = solid
      }
      return out
    }
    let inked = (0..<h).filter { y in (0..<w).contains { a[y * w + $0] > 250 } }
    let top = try #require(inked.first), bottom = try #require(inked.last)
    let lineHeight = (bottom - top) / 2
    let first = letters(top + lineHeight / 2), second = letters(bottom - lineHeight / 2)
    #expect(first == ["r", "g", "b"], "the first line: red, green, blue (\(first))")
    // "HHH" is 3, the line break 1: the second line starts at the fifth colour, green, then blue
    #expect(second == ["g", "b"], "the second line goes on from the first (\(second))")
  }

  /// A clear ring (an effect's outline that only widens what its shadows cast) doesn't take a drop shadow with it:
  /// the shadow added on top is cast in the outermost colour that's seen, so it still shows.
  @Test func aClearRingKeepsTheDropShadow() throws {
    var l = Cover.Layer(kind: .text, size: 0.25, text: "HI")
    l.font = "Montserrat"
    l.look = Cover.Look(fill: "#FFFFFF", shadow: [0, 0.3, 0], shadowColor: "#FF0000", outlines: [Cover.Look.Ring(width: 0.05, color: "#00000000")])
    let t = try #require(CoverPainter.text(l, frameWidth: 1080))
    let a = try #require(Self.alpha(t.image)), px = try #require(Self.pixels(t.image))
    #expect(zip(a, px).contains { $0.0 > 250 && $0.1.r > 225 && $0.1.g < 40 }, "the red drop shadow is drawn")
  }

  /// Stitches (`stitch`): a dashed line inside each letter, none outside them, in dashes; and bounded to their ranges.
  @Test func stitchesAreDashesInsideTheLetters() throws {
    var l = Cover.Layer(kind: .text, size: 0.25, text: "HH")
    l.font = "Montserrat"
    l.look = Cover.Look(fill: "#FFFFFF")
    let plain = try #require(CoverPainter.text(l, frameWidth: 1080))
    var sewn = Cover.Look(fill: "#FFFFFF"); sewn.stitch = Cover.Look.Stitch(color: "#0000FF", width: 0.02, inset: 0.05, dash: [0.06, 0.05])
    l.look = sewn
    let t = try #require(CoverPainter.text(l, frameWidth: 1080))
    #expect(t.image.width == plain.image.width && t.image.height == plain.image.height, "stitches need no more room")
    let a0 = try #require(Self.alpha(plain.image)), a = try #require(Self.alpha(t.image)), px = try #require(Self.pixels(t.image))
    let n = t.image.width * t.image.height
    let blue = (0..<n).filter { a[$0] > 250 && px[$0].b > 160 && px[$0].r < 90 && px[$0].g < 90 }
    #expect(blue.count > 300, "the stitches are drawn (\(blue.count) blue pixels)")
    #expect(blue.allSatisfy { a0[$0] > 128 }, "all inside the letters")
    var whole = sewn; whole.stitch?.dash = [1, 0.005]
    l.look = whole
    let w = try #require(CoverPainter.text(l, frameWidth: 1080)), aw = try #require(Self.alpha(w.image)), pw = try #require(Self.pixels(w.image))
    let solid = (0..<n).filter { aw[$0] > 250 && pw[$0].b > 160 && pw[$0].r < 90 && pw[$0].g < 90 }.count
    #expect(Double(blue.count) < Double(solid) * 0.75 && Double(blue.count) > Double(solid) * 0.35, "in dashes (\(blue.count) blue, \(solid) nearly whole)")
    var leaning = sewn; leaning.slant = 20
    l.look = leaning
    let lt = try #require(CoverPainter.text(l, frameWidth: 1080))
    var leanPlain = Cover.Look(fill: "#FFFFFF"); leanPlain.slant = 20
    l.look = leanPlain
    let lp = try #require(CoverPainter.text(l, frameWidth: 1080))
    let la0 = try #require(Self.alpha(lp.image)), la = try #require(Self.alpha(lt.image)), lpx = try #require(Self.pixels(lt.image))
    let leanBlue = (0..<(lt.image.width * lt.image.height)).filter { la[$0] > 250 && lpx[$0].b > 160 && lpx[$0].r < 90 && lpx[$0].g < 90 }
    #expect(leanBlue.count > 300 && leanBlue.allSatisfy { la0[$0] > 128 }, "inside leaning letters too (\(leanBlue.filter { la0[$0] <= 128 }.count) of \(leanBlue.count) outside)")
    let half = try JSONDecoder().decode(Cover.Look.self, from: Data(##"{"fill":"#FFFFFF","stitch":{"color":"#fff","width":0.01}}"##.utf8))
    #expect(half.bounded.stitch == nil, "a half-written stitch is read, and draws nothing")
    var b = Cover.Look(); b.stitch = Cover.Look.Stitch(color: "#000000", width: 9, inset: -1, dash: [0, 5])
    #expect(b.bounded.stitch == Cover.Look.Stitch(color: "#000000", width: 0.2, inset: 0, dash: [0.005, 1]))
  }

  /// Boxes behind each letter (`boxEach` "letter") in `boxColors` one a box in turn, meeting rather than overlapping; and a
  /// box's picture as a stencil (`boxPicture` "mask") keeps its colour only where the picture's shapes are.
  @Test func boxesBehindEachLetterInTurnAndAPictureInABox() throws {
    var l = Cover.Layer(kind: .text, size: 0.25, text: "HHH")
    l.font = "Montserrat"
    l.look = Cover.Look(fill: "#FFFFFF", box: "#FF0000", boxRadius: 0, boxPad: [0.3, 0.05], boxEach: "letter", boxColors: ["#FF0000", "#0000FF"])
    let t = try #require(CoverPainter.text(l, frameWidth: 1080))
    let a = try #require(Self.alpha(t.image)), px = try #require(Self.pixels(t.image))
    let w = t.image.width, h = t.image.height
    // along a row through the boxes above the letters' tops: red, then blue, then red, each a run of its own
    let y = try #require((0..<h).first { y in (0..<w).contains { a[y * w + $0] > 250 && px[y * w + $0].b > 200 } })
    var runs: [String] = []
    for x in 0..<w where a[y * w + x] > 250 {
      let p = px[y * w + x], ink = p.r > 200 && p.b < 60 ? "red" : p.b > 200 && p.r < 60 ? "blue" : "other"
      if runs.last != ink { runs.append(ink) }
    }
    #expect(runs.filter { $0 != "other" } == ["red", "blue", "red"], "a box behind each letter, its colours in turn (\(runs))")
    // the tiles meet half way between the letters: where red turns blue lies between the first H's ink and the second's
    // (with a padding of 0.3 each letter's box alone would reach well into its neighbour's ink)
    // the row with the most of the letters' ink runs through the H's crossbars: each letter one run of white
    func isWhite(_ k: Int) -> Bool { a[k] > 250 && px[k].r > 240 && px[k].g > 240 && px[k].b > 240 }
    let mid = try #require((y..<min(h, y + 400)).max { r1, r2 in (0..<w).filter { isWhite(r1 * w + $0) }.count < (0..<w).filter { isWhite(r2 * w + $0) }.count })
    var inks: [(Int, Int)] = []
    for x in 0..<w where isWhite(mid * w + x) { if let last = inks.last, x <= last.1 + 2 { inks[inks.count - 1].1 = x } else { inks.append((x, x)) } }
    // (where the first blue tile starts, a red one just before it: the pixel between them may be a mix of the two)
    let splitCandidate: Int? = (3..<w).first { x in
      let idx = y * w + x
      guard a[idx] > 250 && px[idx].b > 200 && px[idx].r < 60 else { return false }
      for d in 1...3 {
        let prev = px[idx - d]
        if prev.r > 200 && prev.b < 60 { return true }
      }
      return false
    }
    let split = try #require(splitCandidate)
    #expect(inks.count >= 3 && split > inks[0].1 && split < inks[1].0, "the tiles meet between the first two letters (ink \(inks.prefix(3)), red turns blue at \(split))")
  }

  /// Boxes behind each letter set unevenly (`boxJitter`): each letter's share is fixed by its place, so the
  /// boxes' tops differ where without it they line up.
  @Test func boxesSetUnevenlyByTheirPlace() throws {
    let firstFour: [[Double]] = (0..<4).map { idx in
      let j = Cover.Look.jitter(idx)
      let move = (j.move * 1000.0).rounded() / 1000.0
      let grow = (j.grow * 1000.0).rounded() / 1000.0
      return [move, grow]
    }
    #expect(firstFour == [[-0.916, -0.259], [-0.063, 0.378], [0.934, -0.908], [0.905, 0.185]])
    #expect(Cover.Look(boxJitter: 9).bounded.boxJitter == 0.3)
    var l = Cover.Layer(kind: .text, size: 0.25, text: "HHHH")
    l.font = "Montserrat"
    func tops(_ jitter: Double?) throws -> [Int] {
      let look = Cover.Look(fill: "#000000", box: "#00FF00", boxRadius: 0, boxPad: [0.3, 0.05], boxEach: "letter", boxJitter: jitter)
      var m = l; m.look = look
      let u = try #require(CoverPainter.text(m, frameWidth: 1080))
      let a = try #require(Self.alpha(u.image)), px = try #require(Self.pixels(u.image)), w = u.image.width, h = u.image.height
      // each box's top, along a column through its middle third
      let green = { (k: Int) in a[k] > 250 && px[k].g > 200 && px[k].r < 60 }
      let columns = (0..<w).filter { x in (0..<h).contains { green($0 * w + x) } }
      guard let x0 = columns.first, let x1 = columns.last else { return [] }
      return (0..<4).map { i in
        let x = x0 + (x1 - x0) * (2 * i + 1) / 8
        return (0..<h).first { green($0 * w + x) } ?? -1
      }
    }
    let even = try tops(nil), uneven = try tops(0.3)
    #expect(Set(even).count == 1, "without it the boxes line up (\(even))")
    #expect(Set(uneven).count >= 3 && uneven[1] < uneven[2], "with it each sits at its own height, the second higher than the third (\(uneven))")
  }

  /// A moving look's step/drift math and lenient decoding.
  @Test func aMovingLookModelAndBounds() throws {
    let moving = Cover.Look(fill: "#FF2080", move: .init(steps: 4, rate: 10))
    #expect([0.0, 0.09, 0.1, 0.35, 0.4, 0.95].map { moving.step(at: $0) } == [0, 0, 1, 3, 0, 1])
    #expect(Cover.Look(fill: "#FFFFFF").step(at: 0.35) == 0, "a look that doesn't move is always at its first")
    #expect(Cover.Look(move: .init(steps: 40, rate: 99)).bounded.move == .init(steps: 16, rate: 30))
    let falling = Cover.Look(fill: "#FF2080", move: .init(steps: 8, rate: 12, drift: [0, 1]))
    #expect(falling.bounded.move == falling.move)
    #expect(falling.tileShift(step: 0) == (0, 0) && falling.tileShift(step: 2).x == 0 && falling.tileShift(step: 2).y == 0.75)
    #expect(Cover.Look(move: .init(steps: 4, rate: 6, drift: [-1, 0])).tileShift(step: 1).x == 0.25)
    #expect(Cover.Look(move: .init(steps: 4, rate: 6)).tileShift(step: 1).x == 0.618)
    #expect(Cover.Look(fill: "#FFFFFF").tileShift(step: 3) == (0, 0))
    #expect(Cover.Look(move: .init(steps: 4, rate: 6, drift: [9, -2.7])).bounded.move == .init(steps: 4, rate: 6, drift: [3, -2]))
    #expect(Cover.Look(move: .init(steps: 4, rate: 6, drift: [0, 0.4])).bounded.move == .init(steps: 4, rate: 6))
    #expect(Cover.Look(move: .init(steps: 4, rate: 6, drift: [1])).bounded.move == .init(steps: 4, rate: 6))
    let drifting = try JSONDecoder().decode(Cover.Look.self, from: Data(#"{"move":{"steps":8,"rate":12,"drift":[0,1]}}"#.utf8))
    #expect(drifting.move == .init(steps: 8, rate: 12, drift: [0, 1]))
    #expect(try JSONDecoder().decode(Cover.Look.self, from: Data(#"{"move":{"steps":8,"rate":12,"drift":"down"}}"#.utf8)).move == .init(steps: 8, rate: 12))
    #expect(try JSONDecoder().decode(Cover.Look.self, from: JSONEncoder().encode(falling)) == falling)
    #expect(Cover.Look(move: .init(steps: 1, rate: .nan)).bounded.move == nil)
    let read = try JSONDecoder().decode(Cover.Look.self, from: Data(#"{"move":{"steps":2.5}}"#.utf8))
    #expect(read.move == .init(steps: 2, rate: 6))
  }

  /// A look's shadow falls where CSS puts it (down for a positive y), in a see-through colour ("#rrggbbaa").
  @Test func aShadowFallsBelowInItsSeeThroughColour() throws {
    var l = Cover.Layer(kind: .text, size: 0.25, text: "HI")
    l.font = "Archivo Black"
    l.look = Cover.Look(fill: "#FFFFFF", shadow: [0, 0.2, 0], shadowColor: "#00000080")
    let t = try #require(CoverPainter.text(l, frameWidth: 1080))
    let a = try #require(Self.alpha(t.image)), px = try #require(Self.pixels(t.image))
    let w = t.image.width, h = t.image.height
    func rows(_ keep: (Int) -> Bool) -> [Int] { (0..<h).filter { y in (0..<w).contains { keep(y * w + $0) } } }
    let letters = rows { a[$0] > 250 && px[$0].r > 240 }, shadow = rows { a[$0] > 110 && a[$0] < 150 && px[$0].r < 10 }
    let lettersEnd = try #require(letters.last), shadowEnd = try #require(shadow.last)
    #expect(shadowEnd > lettersEnd + 30, "the shadow falls below the letters (\(shadowEnd) vs \(lettersEnd))")
    #expect(CoverText.color(hex: "#00000080")?.alpha == 128.0 / 255 && CoverText.color(hex: "#FF0000")?.alpha == 1)
    #expect(CoverText.color(hex: "#GG000080") == nil && CoverText.color(hex: "red") == nil)
  }

  /// A photo's picture from its file, upright and no bigger than asked; Remove BG keeps what stands out in front and
  /// clears the rest, the photo's size kept.
  @Test func aPhotosPictureAndItsCutout() throws {
    // a big orange ball on a plain grey ground, as a PNG
    let w = 600, h = 400
    let ctx = try #require(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
    ctx.setFillColor(CGColor(red: 0.82, green: 0.82, blue: 0.8, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    let ball = CGRect(x: 200, y: 90, width: 220, height: 220)
    let colours = [CGColor(red: 1, green: 0.75, blue: 0.3, alpha: 1), CGColor(red: 0.85, green: 0.35, blue: 0.05, alpha: 1)]
    let shade = try #require(CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: colours as CFArray, locations: [0, 1]))
    ctx.saveGState(); ctx.addEllipse(in: ball); ctx.clip()
    ctx.drawRadialGradient(shade, startCenter: CGPoint(x: 280, y: 250), startRadius: 0, endCenter: CGPoint(x: 310, y: 200), endRadius: 130, options: [])
    ctx.restoreGState()
    let img = try #require(ctx.makeImage())
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("cover-photo-\(UUID().uuidString).png")
    let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
    CGImageDestinationAddImage(dest, img, nil)
    #expect(CGImageDestinationFinalize(dest))
    defer { try? FileManager.default.removeItem(at: url) }
    let small = try #require(CoverPhoto.picture(url, side: 300))
    #expect(small.width == 300 && small.height == 200, "no bigger than asked, its shape kept")
    guard let cut = CoverPhoto.cutout(try #require(CoverPhoto.picture(url, side: 600))) else {
      Issue.record("Apple's cut-out found nothing in front of a plain ground")
      return
    }
    #expect(cut.width == 600 && cut.height == 400, "the photo's size kept")
    let a = try #require(Self.alpha(cut))
    #expect(a[10 * w + 10] < 20, "the ground cleared")
    #expect(a[200 * w + 310] > 230, "the ball kept")
  }

  /// Alpha per pixel, top row first.
  static func alpha(_ img: CGImage) -> [UInt8]? {
    let w = img.width, h = img.height
    var data = [UInt8](repeating: 0, count: w * h * 4)
    guard let ctx = CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    return (0..<(w * h)).map { data[$0 * 4 + 3] }
  }

  static func solid(r: Double, g: Double, b: Double, w: Int, h: Int) -> CGImage? {
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    ctx?.setFillColor(CGColor(red: r, green: g, blue: b, alpha: 1)); ctx?.fill(CGRect(x: 0, y: 0, width: w, height: h))
    return ctx?.makeImage()
  }

  /// RGB per pixel, top row first.
  static func pixels(_ img: CGImage) -> [(r: UInt8, g: UInt8, b: UInt8)]? {
    let w = img.width, h = img.height
    var data = [UInt8](repeating: 0, count: w * h * 4)
    guard let ctx = CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    return (0..<(w * h)).map { (data[$0 * 4], data[$0 * 4 + 1], data[$0 * 4 + 2]) }
  }
}
