// Label marks on a zoomed still: a red outline and a yellow highlighter placed in a photo's own pixels land on the
// same words of it whatever its Transform or its keyframes zoom it to, so changing a zoom never moves a mark off its
// words. The words found on the still's reading, across a line break, the right copy picked by the words printed
// near it.
import Testing
import Foundation
import CoreGraphics
@testable import VideoAgentCore

@Suite(.media) struct LabelMarkRenderTests {
  static let W = 360.0, H = 640.0
  /// The printed "word" on the photo: a dark bar, in still pixels (y down).
  static let word = CGRect(x: 120, y: 260, width: 120, height: 30)

  /// A light grey photo the frame's shape with the dark bar on it.
  static func writePhoto(_ url: URL) throws {
    let c = try #require(CGContext(data: nil, width: Int(W), height: Int(H), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                   bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    c.setFillColor(CGColor(srgbRed: 0.85, green: 0.85, blue: 0.85, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: W, height: H))
    c.setFillColor(CGColor(srgbRed: 0.15, green: 0.15, blue: 0.15, alpha: 1))
    c.fill(CGRect(x: word.minX, y: H - word.maxY, width: word.width, height: word.height))   // (CG's y up)
    try Frames.writePNG(#require(c.makeImage()), to: url)
  }

  static func doc(transform: [String: Any]? = nil, keyframes: [[String: Any]]? = nil, marks: [[String: Any]]) throws -> EditDocument {
    var p: [String: Any] = ["clip": "a", "in": 0.0, "out": 2.0, "pushIn": 0.0, "highlights": marks]
    p["transform"] = transform
    p["keyframes"] = keyframes
    return try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: [
      "format": ["width": Int(W), "height": Int(H), "fps": 30], "background": "#000000", "pieces": [p]]))
  }

  /// Where still pixel `p` lands with a Transform (the model: the photo fills the frame, sized about its middle, then moved).
  static func landed(_ p: CGPoint, _ t: EditDocument.PieceTransform?) -> CGPoint {
    let z = t?.zoom ?? 1
    return CGPoint(x: (p.x - W / 2) * z + W / 2 + (t?.x ?? 0), y: (p.y - H / 2) * z + H / 2 + (t?.y ?? 0))
  }
  static func px(_ img: CGImage, _ p: CGPoint) -> [Int] { ShapeMaskTests.pixel(img, Int(p.x.rounded(.down)), Int(p.y.rounded(.down))) }
  static func isRed(_ p: [Int]) -> Bool { p[0] > 200 && p[1] < 110 && p[2] < 110 }
  static func isGrey(_ p: [Int]) -> Bool { abs(p[0] - p[2]) < 12 && p[0] > 180 }

  static func render(_ doc: EditDocument, at t: Double) async throws -> (CGImage, URL) {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("label-marks-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let file = root.appendingPathComponent("a.png")
    try writePhoto(file)
    return (try await Renderer(doc, media: ["a": file]).frame(at: t, scale: 1), root)
  }

  /// A red outline on the photo at zoom 1 and zoomed in 2x and moved: its four sides on the padded word each time, the
  /// word inside it untouched, nothing drawn a little way outside it.
  @Test(arguments: [(1.0, 0.0, 0.0), (2.0, -40.0, 30.0)])
  func anOutlineStaysOnItsWordsAtEachZoom(zoom: Double, x: Double, y: Double) async throws {
    let mark: [String: Any] = ["kind": "outline", "box": [Self.word.minX, Self.word.minY, Self.word.maxX, Self.word.maxY], "at": 0, "enter": "none"]
    let doc = try Self.doc(transform: zoom == 1 ? nil : ["zoom": zoom, "x": x, "y": y], marks: [mark])
    let (img, root) = try await Self.render(doc, at: 1.0)
    defer { try? FileManager.default.removeItem(at: root) }
    let t = doc.pieces[0].transform
    let pad = 0.22 * Self.word.height, box = Self.word.insetBy(dx: -pad, dy: -pad)
    for (name, p) in [("top", CGPoint(x: box.midX, y: box.minY)), ("bottom", CGPoint(x: box.midX, y: box.maxY)),
                      ("left", CGPoint(x: box.minX, y: box.midY)), ("right", CGPoint(x: box.maxX, y: box.midY))] {
      let at = Self.landed(p, t)
      #expect(Self.isRed(Self.px(img, at)), "zoom \(t?.zoom ?? 1): the outline's \(name) side should be red at \(at), got \(Self.px(img, at))")
    }
    let middle = Self.px(img, Self.landed(CGPoint(x: Self.word.midX, y: Self.word.midY), t))
    #expect(middle[0] < 80, "the word inside the outline is left as it is: \(middle)")
    let outside = Self.landed(CGPoint(x: box.midX, y: box.minY - 12), t)
    #expect(Self.isGrey(Self.px(img, outside)), "nothing drawn above the outline at \(outside): \(Self.px(img, outside))")
  }

  /// A yellow highlighter on a photo its keyframes zoom from 1x to 2x: at both ends the band lies over the word's padded
  /// sides (the grey there turned yellow by the multiply, the dark word staying dark), where the keyframes put them.
  @Test(arguments: [0.0, 1.9])
  func aHighlighterFollowsTheKeyframesZoom(t: Double) async throws {
    let keyframes: [[String: Any]] = [["t": 0.0, "zoom": 1.0, "x": 0.0, "y": 0.0], ["t": 2.0, "zoom": 2.0, "x": 50.0, "y": -60.0]]
    let mark: [String: Any] = ["kind": "highlighter", "found": [[Self.word.minX, Self.word.minY, Self.word.maxX, Self.word.maxY]], "at": -1, "enter": "none"]
    let doc = try Self.doc(keyframes: keyframes, marks: [mark])
    let (img, root) = try await Self.render(doc, at: t)
    defer { try? FileManager.default.removeItem(at: root) }
    let list = Keyframes.tidy(try JSONDecoder().decode([EditDocument.Keyframe].self, from: JSONSerialization.data(withJSONObject: keyframes)))
    let model = Keyframes.transform(nil, list, at: t)
    // the band's padding (0.12 of the line) left and right of the word, on the grey
    let side = 0.06 * Self.word.height
    for p in [CGPoint(x: Self.word.minX - side, y: Self.word.midY), CGPoint(x: Self.word.maxX + side, y: Self.word.midY)] {
      let at = Self.landed(p, model), got = Self.px(img, at)
      #expect(got[0] > 180 && got[2] < got[0] - 35, "zoom \(model?.zoom ?? 1) at \(t) s: the band should yellow the grey at \(at), got \(got)")
    }
    let dark = Self.px(img, Self.landed(CGPoint(x: Self.word.midX, y: Self.word.midY), model))
    #expect(dark[0] < 80, "the printed word stays dark under the multiply: \(dark)")
    let clear = Self.landed(CGPoint(x: Self.word.midX, y: Self.word.minY - 0.12 * Self.word.height - 10), model)
    #expect(Self.isGrey(Self.px(img, clear)), "nothing above the band at \(clear): \(Self.px(img, clear))")
  }

  /// Words found across a line break (a box per line), and a phrase printed twice taking the copy by the words near it.
  @Test func wordsAreFoundAcrossLinesAndNearSettlesRepeats() {
    func w(_ s: String, _ line: Int, _ x: Double, _ y: Double) -> OCRWord {
      OCRWord(w: s, line: line, conf: 1, tl: [x, y], tr: [x + 40, y], bl: [x, y + 10], br: [x + 40, y + 10])
    }
    let read = LabelFrame(t: 0, sharpness: 1, width: 288, height: 512, words: [
      w("ORGANIC", 0, 10, 10), w("CANE", 0, 60, 10), w("SUGAR,", 1, 10, 30), w("SALT", 1, 60, 30),
      w("NUTRITION", 2, 10, 200), w("SALT", 3, 10, 220), w("INGREDIENTS:", 4, 10, 400), w("SALT", 5, 10, 420)])
    let across = LabelMarks.occurrences(of: "organic cane sugar", in: read)
    #expect(across.count == 1 && across[0].boxes.count == 2, "one copy over two lines: \(across)")
    // (the reading was 288 × 512; the still is twice that)
    let marks = LabelMarks.resolved([EditDocument.Highlight(kind: .outline, words: "salt", nearWords: "INGREDIENTS")], read: read, sx: 2, sy: 2)
    #expect(marks[0].found == [[20, 840, 100, 860]], "the SALT by INGREDIENTS, in still pixels: \(String(describing: marks[0].found))")
    let biggest = LabelMarks.resolved([EditDocument.Highlight(kind: .outline, words: "cane sugar")], read: read, sx: 2, sy: 2)
    #expect(biggest[0].found == [[120, 20, 200, 40], [20, 60, 100, 80]], "a box per line: \(String(describing: biggest[0].found))")
  }
}
