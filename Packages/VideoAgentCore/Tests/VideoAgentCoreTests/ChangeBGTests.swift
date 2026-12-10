// Change BG on a photo: the made picture is the piece's Background, covering the frame, and the photo is cut out over it
// (its Remove BG on a clear ground) and placed by its Transform. What was there before is kept on the piece, so taking
// it away brings that back.
import Testing
import Foundation
import CoreGraphics
import CoreImage
import ImageIO
import UniformTypeIdentifiers
@testable import VideoAgentCore

@Suite(.serialized, .media) struct ChangeBGTests {
  private func folder() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("change-bg-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
  }
  private func photo(_ url: URL, _ size: CGSize, _ color: (CGFloat, CGFloat, CGFloat)) throws {
    let c = try #require(CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                   space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    c.setFillColor(CGColor(red: color.0, green: color.1, blue: color.2, alpha: 1)); c.fill(CGRect(origin: .zero, size: size))
    try Frames.writePNG(#require(c.makeImage()), to: url)
  }
  private func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> [Int] {
    var rgba = [UInt8](repeating: 0, count: 4)
    PictureColor.context.render(CIImage(cgImage: image), toBitmap: &rgba, rowBytes: 4,
      bounds: CGRect(x: x, y: image.height - 1 - y, width: 1, height: 1), format: .RGBA8, colorSpace: PictureColor.delivery)
    return [Int(rgba[0]), Int(rgba[1]), Int(rgba[2])]
  }
  private func isRed(_ p: [Int]) -> Bool { p[0] > 200 && p[2] < 60 }
  private func isBlue(_ p: [Int]) -> Bool { p[2] > 200 && p[0] < 60 }
  private func isBlack(_ p: [Int]) -> Bool { p.allSatisfy { $0 < 24 } }
  /// The cut-out a test can't run: the picture's left half stands out.
  private func leftHalf(_ image: CIImage) -> CIImage? {
    let e = image.extent
    return CIImage(color: .white).cropped(to: CGRect(x: e.minX, y: e.minY, width: e.width / 2, height: e.height)).composited(over: CIImage(color: .black).cropped(to: e))
  }
  /// The edit a TimelineCut makes, as the editor hands it to the render.
  private func document(_ cut: TimelineCut, format: String = #"{"width":160,"height":90,"fps":20}"#) throws -> EditDocument {
    var edit = cut.apply(to: [:])
    edit["format"] = try JSONSerialization.jsonObject(with: Data(format.utf8))
    return try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: edit))
  }

  /// A 4:3 red photo on a 16:9 edit (whole, with bars), its left half the subject: Change BG with a blue picture puts the
  /// blue behind the cut-out, covering the frame, bars and all; moved right, the subject goes with it; taken away, the
  /// photo and its bars are as they were.
  @Test func aMadePictureIsRenderedBehindThePhotosCutOutAndCoversTheFrame() async throws {
    let root = try folder(); defer { try? FileManager.default.removeItem(at: root) }
    let a = root.appendingPathComponent("a.png"), bg = root.appendingPathComponent("bg.png")
    try photo(a, CGSize(width: 120, height: 90), (1, 0, 0)); try photo(bg, CGSize(width: 90, height: 160), (0, 0, 1))
    let media = ["a": a, "ai-background-1": bg]
    var cut = TimelineCut(edit: ["pieces": [["clip": "a", "in": 0.0, "out": 2.0, "pushIn": 0.0]]], photos: ["a"])
    let before = try await Renderer(try document(cut), media: media).frame(at: 1, scale: 1)
    #expect(isRed(pixel(before, 110, 45)) && isBlack(pixel(before, 5, 45)), "the photo (x 20…140) with bars")

    let done1 = cut.changeBackground(0, image: "ai-background-1", x: 0, y: 0, zoom: 1)

    #expect(done1)
    let r = Renderer(try document(cut), media: media); r.clipBackgroundMask = leftHalf
    let after = try await r.frame(at: 1, scale: 1)
    #expect(isRed(pixel(after, 50, 45)), "the subject (the photo's left half) stays: \(pixel(after, 50, 45))")
    #expect(isBlue(pixel(after, 110, 45)), "the made picture where the photo's background was: \(pixel(after, 110, 45))")
    #expect(isBlue(pixel(after, 5, 45)), "covering the frame, where the bar was: \(pixel(after, 5, 45))")

    let done2 = cut.changeBackground(0, image: "ai-background-1", x: 40, y: 0, zoom: 1)

    #expect(done2, "moved 40 px right on it (pinch and drag)")
    let m = Renderer(try document(cut), media: media); m.clipBackgroundMask = leftHalf
    let moved = try await m.frame(at: 1, scale: 1)
    #expect(isRed(pixel(moved, 110, 45)) && isBlue(pixel(moved, 40, 45)), "the subject moved with it: \(pixel(moved, 110, 45)) \(pixel(moved, 40, 45))")

    let done3 = cut.removeChangeBG(0)

    #expect(done3)
    let back = try await Renderer(try document(cut), media: media).frame(at: 1, scale: 1)
    #expect(isRed(pixel(back, 110, 45)) && isBlack(pixel(back, 5, 45)), "taken away: the photo and its bars as they were")
  }

  @Test func whatWasThereIsKeptAndBroughtBack() throws {
    let edit: [String: Any] = ["pieces": [["clip": "a", "in": 0.0, "out": 3.0, "ground": ["background": "blur"], "background": ["background": "#000000", "subject": "person"],
                                           "transform": ["y": 12.0], "opacity": 0.5]]]
    var cut = TimelineCut(edit: edit, photos: ["a"])
    let original = cut.pieces[0]
    #expect(!cut.hasChangeBG(0))
    let done4 = cut.changeBackground(0, image: "ai-background-1", x: 30, y: -10, zoom: 0.8)
    #expect(done4)
    var p = cut.pieces[0]
    #expect(cut.hasChangeBG(0))
    #expect(p.ground == EditDocument.ClipBackground(image: "ai-background-1"))
    #expect(p.background?.background == TimelineCut.clearGround && p.background?.subject == "person", "its Remove BG kept (Only people), on a clear ground")
    #expect(p.transform?.x == 30 && p.transform?.y == -10 && p.transform?.zoom == 0.8)
    #expect(p.pushIn == 0 && p.opacity == 0.5, "held still on its new picture; everything else stays")
    // a second one, then saved and opened again: what was there before the first is still what comes back
    let done5 = cut.changeBackground(0, image: "ai-background-2", x: 30, y: -10, zoom: 0.8)
    #expect(done5)
    let saved = TimelineCut(edit: cut.apply(to: edit), photos: ["a"])
    #expect(saved.pieces[0].changeBG == cut.pieces[0].changeBG, "kept with the clip in the edit")
    #expect(saved.pieces[0].changeBG?.image == "ai-background-2" && saved.pieces[0].changeBG?.ground == original.ground)
    cut = saved
    let done6 = cut.removeChangeBG(0)
    #expect(done6)
    p = cut.pieces[0]
    #expect(p.ground == original.ground && p.background == original.background && p.transform == original.transform && p.pushIn == original.pushIn)
    let again = cut.removeChangeBG(0)
    #expect(p.changeBG == nil && !again, "taken away once")
    // another Background picked meanwhile: nothing of Change BG to take back
    let done7 = cut.changeBackground(0, image: "ai-background-3", x: 0, y: 0, zoom: 1)
    #expect(done7)
    cut.setGround(0, EditDocument.ClipBackground(background: "#ffffff"))
    #expect(!cut.hasChangeBG(0) && cut.pieces[0].changeBG == nil)
    // a video clip gets it too (Remove BG's Change BG): its picture behind it, cut out on the clear ground, and taken back
    var video = TimelineCut(edit: ["pieces": [["clip": "v", "in": 0.0, "out": 3.0]]], photos: [], sourceLength: ["v": 10])
    let done8 = video.changeBackground(0, image: "ai-background-1", x: 0, y: 0, zoom: 1)
    #expect(done8 && video.hasChangeBG(0))
    #expect(video.pieces[0].ground?.image == "ai-background-1" && video.pieces[0].background?.background == TimelineCut.clearGround)
    let done9 = video.removeChangeBG(0)
    #expect(done9 && video.pieces[0].ground == nil && video.pieces[0].background == nil)
  }

  /// Not a check: a live look at Change BG. With CHANGE_BG_LIVE set to "<made-up photo>|<made picture>|<out.png>|<w>x<h>",
  /// it renders the photo cut out by Apple's own cut-out (this Mac's) over the made picture, as the app's render would.
  @Test func liveLook() async throws {
    guard let spec = ProcessInfo.processInfo.environment["CHANGE_BG_LIVE"] else { return }
    let parts = spec.split(separator: "|").map(String.init)
    let size = parts[3].split(separator: "x").compactMap { Int($0) }
    var cut = TimelineCut(edit: ["pieces": [["clip": "a", "in": 0.0, "out": 2.0, "pushIn": 0.0]]], photos: ["a"])
    let done9 = cut.changeBackground(0, image: "bg", x: 0, y: 0, zoom: 1)
    #expect(done9)
    let doc = try document(cut, format: #"{"width":\#(size[0]),"height":\#(size[1]),"fps":30}"#)
    let frame = try await Renderer(doc, media: ["a": URL(fileURLWithPath: parts[0]), "bg": URL(fileURLWithPath: parts[1])]).frame(at: 1, scale: 1)
    try Frames.writePNG(frame, to: URL(fileURLWithPath: parts[2]))
  }
}
