// How a photo sits in the frame on the main track: whole, on the edit's background; a photo placed by hand holds still,
// the AI's pushes in.
import Testing
import Foundation
import CoreGraphics
import CoreImage
import ImageIO
import UniformTypeIdentifiers
@testable import VideoAgentCore

@Suite(.serialized, .media) struct PhotoFramingTests {
  private func document(_ json: String) throws -> EditDocument { try JSONDecoder().decode(EditDocument.self, from: Data(json.utf8)) }

  private func folder() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("photo-framing-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
  }

  /// A photo of `size`: all `color`, with a `band` colour from x = bandFrom to its right edge when given.
  private func photo(_ url: URL, _ size: CGSize, color: (CGFloat, CGFloat, CGFloat) = (1, 0, 0),
                     band: (from: CGFloat, color: (CGFloat, CGFloat, CGFloat))? = nil) throws {
    let c = try #require(CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                   space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    c.setFillColor(CGColor(red: color.0, green: color.1, blue: color.2, alpha: 1))
    c.fill(CGRect(origin: .zero, size: size))
    if let band {
      c.setFillColor(CGColor(red: band.color.0, green: band.color.1, blue: band.color.2, alpha: 1))
      c.fill(CGRect(x: band.from, y: 0, width: size.width - band.from, height: size.height))
    }
    let image = try #require(c.makeImage())
    let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(dest, image, nil)
    #expect(CGImageDestinationFinalize(dest))
  }

  /// The colour at (x, y) of a frame (y down), 0…255 as RGB in the video's colour.
  private func pixel(_ image: CGImage, _ x: Int, _ y: Int) throws -> [Int] {
    var rgba = [UInt8](repeating: 0, count: 4)
    PictureColor.context.render(CIImage(cgImage: image), toBitmap: &rgba, rowBytes: 4,
      bounds: CGRect(x: x, y: image.height - 1 - y, width: 1, height: 1), format: .RGBA8, colorSpace: PictureColor.delivery)
    return [Int(rgba[0]), Int(rgba[1]), Int(rgba[2])]
  }

  // the video's colour isn't quite the photo's sRGB: a pure red comes out as about (255, 49, 0)
  private func isRed(_ p: [Int]) -> Bool { p[0] > 200 && p[2] < 60 }
  private func isBlue(_ p: [Int]) -> Bool { p[2] > 200 && p[0] < 60 }
  private func isGreen(_ p: [Int]) -> Bool { p[1] > 200 && p[0] < 60 && p[2] < 60 }
  private func isBlack(_ p: [Int]) -> Bool { p.allSatisfy { $0 < 24 } }

  // MARK: shown whole

  @Test func aPhotoOfAnotherShapeShowsWholeWithBarsOfBlack() async throws {
    let root = try folder(); defer { try? FileManager.default.removeItem(at: root) }
    // 4:3 in 16:9: the old rule filled the frame (a 1.33× zoom, under its 1.45 limit) and lost the top and bottom
    let file = root.appendingPathComponent("a.png")
    try photo(file, CGSize(width: 120, height: 90))
    let doc = try document(#"{"format":{"width":160,"height":90,"fps":20},"pieces":[{"clip":"a","in":0,"out":2,"pushIn":0}]}"#)
    let frame = try await Renderer(doc, media: ["a": file]).frame(at: 1, scale: 1)
    #expect(isRed(try pixel(frame, 80, 45)), "the photo in the middle")
    #expect(isBlack(try pixel(frame, 5, 45)), "a bar at the left")
    #expect(isBlack(try pixel(frame, 155, 45)), "a bar at the right")
  }

  @Test func theBarsAreTheEditsBackgroundColour() async throws {
    let root = try folder(); defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent("a.png")
    try photo(file, CGSize(width: 120, height: 90))
    let doc = try document(##"{"format":{"width":160,"height":90,"fps":20},"background":"#00ff00","pieces":[{"clip":"a","in":0,"out":2,"pushIn":0}]}"##)
    let frame = try await Renderer(doc, media: ["a": file]).frame(at: 1, scale: 1)
    #expect(isGreen(try pixel(frame, 5, 45)))
    #expect(isRed(try pixel(frame, 80, 45)))
  }

  @Test func aFullFrameBRollPhotoStillFillsTheFrame() async throws {
    let root = try folder(); defer { try? FileManager.default.removeItem(at: root) }
    let a = root.appendingPathComponent("a.png"), b = root.appendingPathComponent("b.png")
    try photo(a, CGSize(width: 120, height: 90))
    try photo(b, CGSize(width: 120, height: 90), color: (0, 0, 1))
    let doc = try document(#"{"format":{"width":160,"height":90,"fps":20},"pieces":[{"clip":"a","in":0,"out":2}],"broll":[{"clip":"b","srcIn":0,"from":0,"to":2}]}"#)
    let frame = try await Renderer(doc, media: ["a": a, "b": b]).frame(at: 1, scale: 1)
    #expect(isBlue(try pixel(frame, 5, 45)), "as before: its shape is close, so it fills")
  }

  @Test func theSamePhotoOnTheMainTrackAndAsAFullFrameBRollIsFramedForEach() async throws {
    let root = try folder(); defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent("a.png")
    try photo(file, CGSize(width: 120, height: 90))
    let doc = try document(#"{"format":{"width":160,"height":90,"fps":20},"pieces":[{"clip":"a","in":0,"out":2,"pushIn":0}],"broll":[{"clip":"a","srcIn":0,"from":0.5,"to":1.5}]}"#)
    let r = Renderer(doc, media: ["a": file])
    #expect(isBlack(try pixel(try await r.frame(at: 0.25, scale: 1), 5, 45)), "on the main track: whole, with bars")
    #expect(isRed(try pixel(try await r.frame(at: 1, scale: 1), 5, 45)), "as the B-roll: it fills the frame, as before")
  }

  // MARK: pushing in

  /// 160×90 with blue from x = 100: pushed in about the middle, x = 105 goes from blue to red.
  private func pushed(_ pushIn: String) async throws -> (start: [Int], end: [Int]) {
    let root = try folder(); defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent("a.png")
    try photo(file, CGSize(width: 160, height: 90), band: (100, (0, 0, 1)))
    let doc = try document(#"{"format":{"width":160,"height":90,"fps":20},"pieces":[{"clip":"a","in":0,"out":2\#(pushIn)}]}"#)
    let r = Renderer(doc, media: ["a": file])
    return (try pixel(try await r.frame(at: 0, scale: 1), 105, 45), try pixel(try await r.frame(at: 1.95, scale: 1), 105, 45))
  }

  @Test func aPhotoPlacedByHandHoldsStill() async throws {
    let (start, end) = try await pushed(#","pushIn":0"#)
    #expect(isBlue(start) && isBlue(end), "start \(start), end \(end)")
  }

  @Test func theAIsPhotosPushIn() async throws {
    let (start, end) = try await pushed(#","pushIn":0.5"#)
    #expect(isBlue(start), "start \(start)")
    #expect(isRed(end), "the band has moved past it by the end: \(end)")
    // the default, 7 %, also moves: a smaller step than a pixel test can see at this size, so it's checked in the key
  }

  @Test func theChunkKeyTellsAPhotoHeldStillFromOnePushingIn() throws {
    let doc = try document(#"{"format":{"fps":20},"pieces":[{"clip":"a","in":0,"out":2}]}"#)
    let held = try document(#"{"format":{"fps":20},"pieces":[{"clip":"a","in":0,"out":2,"pushIn":0}]}"#)
    let media = ["a": URL(fileURLWithPath: "/tmp/a.png")]
    let resolved = doc.resolvingPhotos(media), resolvedHeld = held.resolvingPhotos(media)
    #expect(ChunkedRender.descriptor(resolved, renderer: Renderer(doc, media: media), frame: 10, graphicsKey: "") !=
            ChunkedRender.descriptor(resolvedHeld, renderer: Renderer(held, media: media), frame: 10, graphicsKey: ""))
  }

  // MARK: placed by hand, in the cut

  @Test func aPhotoAddedByHandIsMarkedToHoldStill() {
    var cut = TimelineCut(edit: ["pieces": []], photos: ["a"])
    let added = cut.insert("a", at: 0, length: 3, photo: true)
    #expect(added)
    #expect(cut.pieces[0].pushIn == 0)
    let out = cut.apply(to: ["pieces": [[String: Any]]()])
    #expect(((out["pieces"] as? [[String: Any]])?.first?["pushIn"] as? Double) == 0)
  }

  @Test func theAIsPhotoKeepsItsPushInUntilItIsCut() {
    let edit: [String: Any] = ["pieces": [["clip": "a", "in": 0.0, "out": 3.0]]]
    var cut = TimelineCut(edit: edit, photos: ["a"])
    #expect(cut.pieces[0].pushIn == nil, "the AI's: pushes in")
    let cutInTwo = cut.split(at: 1.5)
    #expect(cutInTwo)
    #expect(cut.pieces.map(\.pushIn) == [0, 0], "cut by hand it holds still, so the halves don't jump at the cut")
  }

  @Test func anAIEditedPictureKeepsEverythingButItsCropWhenItChangesShape() {
    let edit: [String: Any] = ["pieces": [["clip": "a", "in": 0.0, "out": 3.0, "crop": ["x": 10.0, "y": 0.0, "w": 100.0, "h": 80.0], "opacity": 0.5]]]
    var cut = TimelineCut(edit: edit, photos: ["a", "b", "c"])
    let before = cut.pieces[0]
    let toB = cut.swapPhoto(0, with: "b", sameShape: true)
    #expect(toB)
    var kept = before; kept.clip = "b"
    #expect(cut.pieces[0] == kept, "the same shape: only the picture changes")
    let toC = cut.swapPhoto(0, with: "c", sameShape: false)
    #expect(toC)
    #expect(cut.pieces[0].clip == "c" && cut.pieces[0].crop == nil && cut.pieces[0].opacity == before.opacity, "a new shape: the crop goes")
    let again = cut.swapPhoto(0, with: "c", sameShape: true)
    #expect(!again, "the same picture again: no step")
    var video = TimelineCut(edit: ["pieces": [["clip": "v", "in": 0.0, "out": 3.0]]], photos: [], sourceLength: ["v": 10])
    let onVideo = video.swapPhoto(0, with: "b", sameShape: true)
    #expect(!onVideo, "a video clip's footage isn't swapped this way")
  }

  @Test func replacingAClipWithAPhotoHoldsItStill() {
    var cut = TimelineCut(edit: ["pieces": [["clip": "v", "in": 0.0, "out": 3.0]]], photos: ["a"], sourceLength: ["v": 10])
    let toPhoto = cut.replace(0, with: "a", from: 0, photo: true)
    #expect(toPhoto && cut.pieces[0].pushIn == 0)
    let toVideo = cut.replace(0, with: "v", from: 0, photo: false)
    #expect(toVideo && cut.pieces[0].pushIn == nil)
  }
}
