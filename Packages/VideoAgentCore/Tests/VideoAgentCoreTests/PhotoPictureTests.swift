// What's done to a photo on the main track reaches its picture and the saved video's chunk key: its crop, tilt, grade,
// Video quality and Remove BG, as a clip's do.
import Testing
import Foundation
import CoreGraphics
import CoreImage
import ImageIO
import UniformTypeIdentifiers
@testable import VideoAgentCore

@Suite(.serialized, .media) struct PhotoPictureTests {
  private func document(_ json: String) throws -> EditDocument { try JSONDecoder().decode(EditDocument.self, from: Data(json.utf8)) }

  /// A file of `size`, red with blue from x = bandFrom on.
  private func photo(_ root: URL, _ size: CGSize = CGSize(width: 120, height: 90), bandFrom: CGFloat = 60) throws -> URL {
    let c = try #require(CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                   space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    c.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1)); c.fill(CGRect(origin: .zero, size: size))
    c.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1)); c.fill(CGRect(x: bandFrom, y: 0, width: size.width - bandFrom, height: size.height))
    let url = root.appendingPathComponent("a.png")
    let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(dest, try #require(c.makeImage()), nil)
    #expect(CGImageDestinationFinalize(dest))
    return url
  }

  private func folder() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("photo-picture-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
  }

  private func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> [Int] {
    var rgba = [UInt8](repeating: 0, count: 4)
    PictureColor.context.render(CIImage(cgImage: image), toBitmap: &rgba, rowBytes: 4,
      bounds: CGRect(x: x, y: image.height - 1 - y, width: 1, height: 1), format: .RGBA8, colorSpace: PictureColor.delivery)
    return [Int(rgba[0]), Int(rgba[1]), Int(rgba[2])]
  }
  private func isRed(_ p: [Int]) -> Bool { p[0] > 200 && p[2] < 60 }
  private func isBlue(_ p: [Int]) -> Bool { p[2] > 200 && p[0] < 60 }
  private func isGreen(_ p: [Int]) -> Bool { p[1] > 200 && p[0] < 60 && p[2] < 60 }

  private func piece(_ extra: String) -> String {
    #"{"format":{"width":160,"height":90,"fps":20},"pieces":[{"clip":"a","in":0,"out":2,"pushIn":0\#(extra)}]}"#
  }

  // MARK: the picture

  @Test func aCropOnAPhotoIsWhatShows() async throws {
    let root = try folder(); defer { try? FileManager.default.removeItem(at: root) }
    let file = try photo(root)
    // the right half: all blue, shown whole as a 2:3 box with bars
    let doc = try document(piece(#","crop":{"x":60,"y":0,"w":60,"h":90}"#))
    let frame = try await Renderer(doc, media: ["a": file]).frame(at: 1, scale: 1)
    #expect(isBlue(pixel(frame, 80, 45)), "the crop's middle: \(pixel(frame, 80, 45))")
    #expect(pixel(frame, 5, 45).allSatisfy { $0 < 24 }, "bars round a box of another shape: \(pixel(frame, 5, 45))")
  }

  @Test func aCropOfTheFramesShapeFillsIt() async throws {
    let root = try folder(); defer { try? FileManager.default.removeItem(at: root) }
    let file = try photo(root)
    let doc = try document(piece(#","crop":{"x":0,"y":0,"w":120,"h":67.5}"#))   // 16:9
    let frame = try await Renderer(doc, media: ["a": file]).frame(at: 1, scale: 1)
    #expect(isRed(pixel(frame, 10, 45)) && isBlue(pixel(frame, 150, 45)), "no bars: \(pixel(frame, 10, 45)) \(pixel(frame, 150, 45))")
  }

  @Test func aPhotosOwnGradeIsDrawn() async throws {
    let root = try folder(); defer { try? FileManager.default.removeItem(at: root) }
    let file = try photo(root)
    let plain = try await Renderer(try document(piece("")), media: ["a": file]).frame(at: 1, scale: 1)
    let dark = try await Renderer(try document(piece(#","grade":{"exposure":-3}"#)), media: ["a": file]).frame(at: 1, scale: 1)
    #expect(pixel(dark, 80, 45)[2] < pixel(plain, 80, 45)[2] / 2, "plain \(pixel(plain, 80, 45)), dark \(pixel(dark, 80, 45))")
  }

  @Test func aPhotosRemoveBGCutsItOutOnceAndShowsItsBackground() async throws {
    let root = try folder(); defer { try? FileManager.default.removeItem(at: root) }
    let file = try photo(root)
    let doc = try document(piece(##","background":{"background":"#00ff00"}"##))
    let r = Renderer(doc, media: ["a": file])
    let calls = Counter()
    // keeps the left half of the picture
    r.clipBackgroundMask = { image in
      _ = calls.add(1)
      let e = image.extent
      return CIImage(color: .white).cropped(to: CGRect(x: e.minX, y: e.minY, width: e.width / 2, height: e.height))
        .composited(over: CIImage(color: .black).cropped(to: e))
    }
    let frame = try await r.frame(at: 0.5, scale: 1)
    _ = try await r.frame(at: 1.5, scale: 1)
    #expect(isRed(pixel(frame, 50, 45)), "kept: \(pixel(frame, 50, 45))")
    #expect(isGreen(pixel(frame, 110, 45)), "cut out onto its background: \(pixel(frame, 110, 45))")
    #expect(calls.add(0) == 1, "a photo's mask is worked out once, not every frame")
  }

  @Test func aCropOnAPhotoOverTheLoadLimitIsInTheFilesPixels() async throws {
    let root = try folder(); defer { try? FileManager.default.removeItem(at: root) }
    let file = try photo(root, CGSize(width: 6000, height: 4000), bandFrom: 5000)   // loaded at 4096 wide
    let doc = try document(piece(#","crop":{"x":5000,"y":0,"w":1000,"h":1000}"#))
    let frame = try await Renderer(doc, media: ["a": file]).frame(at: 1, scale: 1)
    #expect(isBlue(pixel(frame, 80, 45)), "the blue end of the file: \(pixel(frame, 80, 45))")
  }

  // MARK: Transform (the photo is 120×90, red with its right half blue, whole in a 160×90 frame: x 20…140)

  private func transformed(_ transform: String) async throws -> CGImage {
    let root = try folder(); defer { try? FileManager.default.removeItem(at: root) }
    return try await Renderer(try document(piece(#","transform":\#(transform)"#)), media: ["a": try photo(root)]).frame(at: 1, scale: 1)
  }

  @Test func mirrorFlipsThePictureLeftToRight() async throws {
    let f = try await transformed(#"{"mirror":true}"#)
    #expect(isBlue(pixel(f, 40, 45)) && isRed(pixel(f, 120, 45)), "\(pixel(f, 40, 45)) \(pixel(f, 120, 45))")
  }

  @Test func aQuarterTurnRefitsThePictureOnItsSide() async throws {
    let f = try await transformed(#"{"turns":1}"#)
    // 67.5×90 in the middle, turned clockwise: its left (red) at the top, its right (blue) below
    #expect(isRed(pixel(f, 80, 20)) && isBlue(pixel(f, 80, 70)), "\(pixel(f, 80, 20)) \(pixel(f, 80, 70))")
    #expect(pixel(f, 30, 45).allSatisfy { $0 < 24 }, "on its side it no longer reaches the frame's edges: \(pixel(f, 30, 45))")
  }

  @Test func positionMovesThePictureAndZoomSizesIt() async throws {
    var f = try await transformed(#"{"x":40}"#)
    #expect(pixel(f, 30, 45).allSatisfy { $0 < 24 } && isRed(pixel(f, 90, 45)) && isBlue(pixel(f, 130, 45)), "moved right: \(pixel(f, 30, 45)) \(pixel(f, 90, 45)) \(pixel(f, 130, 45))")
    f = try await transformed(#"{"zoom":0.5}"#)
    #expect(pixel(f, 30, 45).allSatisfy { $0 < 24 } && isRed(pixel(f, 70, 45)) && isBlue(pixel(f, 90, 45)), "half the size: \(pixel(f, 70, 45)) \(pixel(f, 90, 45))")
  }

  // MARK: Background and Opacity

  @Test func aBackgroundColourShowsRoundThePicture() async throws {
    let root = try folder(); defer { try? FileManager.default.removeItem(at: root) }
    let f = try await Renderer(try document(piece(##","ground":{"background":"#00ff00"}"##)), media: ["a": try photo(root)]).frame(at: 1, scale: 1)
    #expect(isGreen(pixel(f, 5, 45)) && isRed(pixel(f, 40, 45)), "\(pixel(f, 5, 45)) \(pixel(f, 40, 45))")
  }

  @Test func opacityFadesToWhatsBehind() async throws {
    let root = try folder(); defer { try? FileManager.default.removeItem(at: root) }
    let f = try await Renderer(try document(piece(##","opacity":0.25,"ground":{"background":"#00ff00"}"##)), media: ["a": try photo(root)]).frame(at: 1, scale: 1)
    let c = pixel(f, 40, 45)
    #expect(c[1] > c[0], "mostly the green behind the faded red: \(c)")
  }

  @Test func aBlurredBackgroundWorksFromTheWholeFrame() throws {
    func renderer(_ extra: String) throws -> Renderer {
      Renderer(try document(#"{"format":{"fps":20},"pieces":[{"clip":"v","in":0,"out":2,"crop":{"x":40,"y":0,"w":80,"h":45}\#(extra)}]}"#), media: [:])
    }
    #expect(try renderer("").segmented("v") == false)
    #expect(try renderer(##","ground":{"background":"blur"}"##).segmented("v"), "the decoder mustn't crop what the blur needs")
    #expect(try renderer(##","ground":{"background":"#00ff00"}"##).segmented("v") == false, "a colour needs nothing from the frame")
  }

  @Test func aSpeakersOpacityOverBRollIsInItsChunk() throws {
    func edit(_ extra: String) -> String {
      #"{"format":{"fps":20},"pieces":[{"clip":"v","in":0,"out":2\#(extra)}],"broll":[{"clip":"w","srcIn":0,"from":0,"to":2}],"frames":[{"from":0,"to":2,"overBroll":true,"box":{"x":0,"y":0,"w":100,"h":100}}]}"#
    }
    func key(_ json: String) throws -> String { let d = try document(json); return ChunkedRender.descriptor(d, renderer: Renderer(d, media: [:]), frame: 10, graphicsKey: "") }
    #expect(try key(edit("")) != key(edit(#","opacity":0.5"#)), "the speaker over the B-roll fades with it")
  }

  @Test func aBackgroundPhotoIsOneOfTheVideosSources() throws {
    let doc = try document(piece(#","ground":{"image":"bg"}"#))
    let media = ["a": URL(fileURLWithPath: "/tmp/a.png"), "bg": URL(fileURLWithPath: "/tmp/bg.png"), "other": URL(fileURLWithPath: "/tmp/o.png")]
    #expect(Set(MediaFingerprint.referencedMedia(doc, media: media).keys) == ["a", "bg"], "replacing it has to make a new render")
  }

  @Test func theOutgoingPiecesBackgroundPhotoCountsInTheFade() throws {
    let json = #"{"format":{"width":160,"height":90,"fps":20},"pieces":[{"clip":"a","in":0,"out":1,"ground":{"image":"bg"}},{"clip":"b","in":0,"out":1}],"transitions":[{"at":1,"kind":"fade","dur":0.4}]}"#
    let media = ["a": URL(fileURLWithPath: "/tmp/a.png"), "b": URL(fileURLWithPath: "/tmp/b.png"), "bg": URL(fileURLWithPath: "/tmp/bg.png")]
    let doc = try document(json).resolvingPhotos(media)
    #expect(ChunkedRender.sourceDependencies(doc, renderer: Renderer(doc, media: media), at: 1.1).contains("bg"))
  }

  // MARK: the chunk key

  private func key(_ json: String, frame: Int = 10) throws -> String {
    let media = ["a": URL(fileURLWithPath: "/tmp/a.png"), "b": URL(fileURLWithPath: "/tmp/b.png")]
    let doc = try document(json).resolvingPhotos(media)
    return ChunkedRender.descriptor(doc, renderer: Renderer(doc, media: media), frame: frame, graphicsKey: "")
  }

  @Test(arguments: [#","crop":{"x":0,"y":0,"w":60,"h":90}"#, #","tilt":5"#, #","quality":{"enhance":1}"#, #","grade":{"exposure":-1}"#,
                    ##","background":{"background":"#00ff00"}"##, #","transform":{"mirror":true}"#, ##","ground":{"background":"#00ff00"}"##, #","opacity":0.5"#])
  func whatsDoneToAPhotoChangesItsChunk(change: String) throws {
    #expect(try key(piece("")) != key(piece(change)), "an edited photo must not reuse an old chunk: \(change)")
  }

  @Test func changingTheOutgoingPhotoChangesTheFadeIntoTheNextShot() throws {
    func edit(_ outgoing: String) -> String {
      #"{"format":{"width":160,"height":90,"fps":20},"pieces":[{"clip":"a","in":0,"out":1\#(outgoing)},{"clip":"b","in":0,"out":1}],"transitions":[{"at":1,"kind":"fade","dur":0.4}]}"#
    }
    #expect(try key(edit(""), frame: 22) != key(edit(#","crop":{"x":0,"y":0,"w":60,"h":90}"#), frame: 22))
    #expect(try key(edit(""), frame: 30) == key(edit(#","crop":{"x":0,"y":0,"w":60,"h":90}"#), frame: 30), "past the fade it no longer shows")
  }

  @Test func changingTheOutgoingClipsTransformChangesTheFadeIntoTheNextShot() throws {
    func edit(_ outgoing: String) -> String {
      #"{"format":{"width":160,"height":90,"fps":20},"pieces":[{"clip":"v","in":0,"out":1\#(outgoing)},{"clip":"w","in":0,"out":1}],"transitions":[{"at":1,"kind":"fade","dur":0.4}]}"#
    }
    func k(_ json: String, frame: Int) throws -> String {
      let d = try document(json)
      return ChunkedRender.descriptor(d, renderer: Renderer(d, media: [:]), frame: frame, graphicsKey: "")
    }
    #expect(try k(edit(""), frame: 22) != k(edit(#","transform":{"mirror":true}"#), frame: 22))
    #expect(try k(edit(""), frame: 30) == k(edit(#","transform":{"mirror":true}"#), frame: 30), "past the fade it no longer shows")
  }

  @Test func aClipsTiltAndQualityChangeItsChunk() throws {
    func edit(_ extra: String) -> String { #"{"format":{"fps":20},"pieces":[{"clip":"v","in":0,"out":2\#(extra)}]}"# }
    let doc = try document(edit(""))
    func k(_ d: EditDocument) -> String { ChunkedRender.descriptor(d, renderer: Renderer(d, media: [:]), frame: 10, graphicsKey: "") }
    #expect(k(doc) != k(try document(edit(#","tilt":5"#))))
    #expect(k(doc) != k(try document(edit(#","quality":{"enhance":1}"#))))
    #expect(k(doc) != k(try document(edit(#","transform":{"mirror":true}"#))))
  }
}
