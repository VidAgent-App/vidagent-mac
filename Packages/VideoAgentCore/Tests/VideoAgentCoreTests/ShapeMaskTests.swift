import Testing
import Foundation
import CoreImage
import AVFoundation
import ImageIO
import UniformTypeIdentifiers
@testable import VideoAgentCore

/// Mask (ShapeMask.swift): a piece shown only through a shape, in the preview and the render alike.
@Suite(.media) struct ShapeMaskTests {
  static let w = 540, h = 960
  static let frame = CGRect(x: 0, y: 0, width: w, height: h)
  static let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
  /// The picture: mid grey everywhere.
  static let grey = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: frame)

  /// The grey picture through `m` over black, as RGBA bytes (rows top first); MASK_PNG_DIR writes it out to look at.
  static func drawn(_ m: EditDocument.ShapeMask?, name: String? = nil) -> [UInt8] {
    let img = ShapeMasks.applied(grey, m, shown: frame).composited(over: CIImage(color: .black).cropped(to: frame))
    var out = [UInt8](repeating: 0, count: w * h * 4)
    out.withUnsafeMutableBytes { context.render(img, toBitmap: $0.baseAddress!, rowBytes: w * 4, bounds: frame, format: .RGBA8, colorSpace: nil) }
    if let name, let dir = ProcessInfo.processInfo.environment["MASK_PNG_DIR"],
       let cg = context.createCGImage(img, from: frame, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)),
       let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: dir).appendingPathComponent(name + ".png") as CFURL, UTType.png.identifier as CFString, 1, nil) {
      CGImageDestinationAddImage(dest, cg, nil); CGImageDestinationFinalize(dest)
    }
    return out
  }
  /// How much of the picture shows at (x, y), rows down from the top: 0…1.
  static func shows(_ b: [UInt8], _ x: Int, _ y: Int) -> Double { Double(b[(y * w + x) * 4]) / 128 }
  static func on(_ b: [UInt8], _ x: Int, _ y: Int) -> Bool { shows(b, x, y) > 0.95 }
  static func off(_ b: [UInt8], _ x: Int, _ y: Int) -> Bool { shows(b, x, y) < 0.05 }
  static let aspect = Double(w) / Double(h)
  static func made(_ k: ShapeMasks.Kind) -> EditDocument.ShapeMask { ShapeMasks.made(k, aspect: aspect) }

  @Test func noMaskLeavesThePictureAsItWas() {
    let none = Self.drawn(nil), unknown = Self.drawn(EditDocument.ShapeMask(kind: "triangle"))
    #expect(none == unknown)
    #expect(Self.on(none, 5, 5) && Self.on(none, 535, 955) && Self.on(none, 270, 480))
  }

  @Test func horizontalShowsAboveItsLine() {
    let b = Self.drawn(Self.made(.horizontal), name: "horizontal")
    #expect(Self.on(b, 270, 470) && Self.on(b, 10, 10) && Self.on(b, 530, 300))
    #expect(Self.off(b, 270, 490) && Self.off(b, 10, 950) && Self.off(b, 530, 700))
  }

  @Test func mirrorShowsTheBandBetweenItsLines() {
    // half the width thick: 270 px, 135 either side of the middle
    let b = Self.drawn(Self.made(.mirror), name: "mirror")
    #expect(Self.on(b, 10, 480) && Self.on(b, 270, 350) && Self.on(b, 530, 610))
    #expect(Self.off(b, 270, 340) && Self.off(b, 270, 620) && Self.off(b, 10, 10))
  }

  @Test func circleIsARoundQuarterOfTheWidthAcross() {
    // 135 px across each way (a quarter of 540): 67.5 from the middle
    let b = Self.drawn(Self.made(.circle), name: "circle")
    #expect(Self.on(b, 270, 480) && Self.on(b, 270 + 63, 480) && Self.on(b, 270, 480 + 63))
    #expect(Self.off(b, 270 + 72, 480) && Self.off(b, 270, 480 + 72) && Self.off(b, 270 + 55, 480 + 55), "its corner box is off")
    // an oval when it's made one: 270 × 216 px, 135 across and 108 up and down from the middle
    var oval = Self.made(.circle)
    oval.w = 0.5; oval.h = 0.225
    let o = Self.drawn(oval, name: "oval")
    #expect(Self.on(o, 270, 480) && Self.on(o, 270 + 130, 480) && Self.on(o, 270, 480 + 104))
    #expect(Self.off(o, 270 + 140, 480) && Self.off(o, 270, 480 + 112) && Self.off(o, 270 + 125, 480 + 100), "its corner box is off")
  }

  @Test func rectangleKeepsItsCornersUntilTheyreRounded() {
    var m = Self.made(.rectangle)
    let square = Self.drawn(m, name: "rectangle")
    #expect(Self.on(square, 270 + 130, 480 + 130) && Self.off(square, 270 + 142, 480) && Self.off(square, 270, 480 + 142))
    m.corners = 100
    let round = Self.drawn(m, name: "rectangle-round")
    #expect(Self.off(round, 270 + 130, 480 + 130), "the corner rounded off")
    #expect(Self.on(round, 270 + 130, 480) && Self.on(round, 270, 480 + 130), "the sides stay")
  }

  @Test func heartHasTwoLobesADipAndAPoint() {
    let b = Self.drawn(Self.made(.heart), name: "heart")
    // half the width across (270 px), as tall as its shape: 241 px, centred
    let top = 480 - 120, bottom = 480 + 120
    #expect(Self.on(b, 270, 480) && Self.on(b, 270 - 70, top + 12) && Self.on(b, 270 + 70, top + 12), "the lobes")
    #expect(Self.off(b, 270, top + 10), "the dip between them")
    #expect(Self.on(b, 270, bottom - 8) && Self.off(b, 270 - 60, bottom - 8), "narrowing to the point")
    #expect(Self.off(b, 270 - 140, 480) && Self.off(b, 10, 10))
  }

  @Test func starHasFivePoints() {
    let b = Self.drawn(Self.made(.star), name: "star")
    #expect(Self.on(b, 270, 480))
    // its top point, and the gap beside it; its side points, and below them
    let R = 270 / (2 * sin(0.4 * Double.pi)), top = 480 - Int((R + R * cos(0.2 * Double.pi)) / 2)
    #expect(Self.on(b, 270, top + 12) && Self.off(b, 270 - 40, top + 12), "the top point")
    #expect(Self.on(b, 270 - 125, 480 - Int(R * 0.31) + Int((R - R * cos(0.2 * Double.pi)) / 2) + 4), "the left point")
    #expect(Self.off(b, 270, 480 + Int(R * 0.85)), "between the two lower points")
  }

  @Test func featherSoftensTheEdgeMoreTheHigherItIs() {
    var m = Self.made(.horizontal)
    m.feather = 50
    let some = Self.drawn(m, name: "horizontal-feather-50")
    m.feather = 100
    let most = Self.drawn(m, name: "horizontal-feather-100")
    // half way on the line, ramping away either side
    #expect(abs(Self.shows(some, 270, 480) - 0.5) < 0.1 && abs(Self.shows(most, 270, 480) - 0.5) < 0.1)
    #expect(Self.shows(some, 270, 520) < Self.shows(most, 270, 520) && Self.shows(some, 270, 520) > 0.05, "a softer ramp below the line")
    #expect(Self.shows(some, 270, 440) > Self.shows(most, 270, 440) && Self.shows(some, 270, 440) < 0.95, "and above it")
    #expect(Self.on(most, 270, 200) && Self.off(most, 270, 760), "far from the line as it was")
    // feather 100 ramps over about ±1.6 σ: σ is 15.5 % of the short side, 84 px
    #expect(Self.shows(most, 270, 480 + 130) < 0.1 && Self.shows(most, 270, 480 + 60) > 0.15)
  }

  @Test func turnSizeAndPlace() {
    var m = Self.made(.horizontal)
    m.rotate = 90                                    // a quarter turn clockwise: the right side shows
    let turned = Self.drawn(m, name: "horizontal-90")
    #expect(Self.on(turned, 300, 100) && Self.on(turned, 300, 900) && Self.off(turned, 240, 100) && Self.off(turned, 240, 900))
    var c = Self.made(.circle)
    c.x = 0.25; c.y = -0.25                           // a quarter of the width right, a quarter of the height up
    c.w = 0.2; c.h = 0.2 * Self.aspect                // a circle a fifth of the width across: 54 px each way
    let moved = Self.drawn(c, name: "circle-moved")
    #expect(Self.on(moved, 405, 240) && Self.on(moved, 405 + 50, 240) && Self.off(moved, 405 + 58, 240) && Self.off(moved, 270, 480))
    var r = Self.made(.rectangle)
    r.w = 0.8; r.h = 0.05; r.rotate = 90               // a long thin box stood on end
    let stood = Self.drawn(r, name: "rectangle-90")
    #expect(Self.on(stood, 270, 480 - 200) && Self.on(stood, 270, 480 + 200) && Self.off(stood, 270 + 40, 480))
  }

  @Test func invertShowsRoundTheShapeInstead() {
    var m = Self.made(.circle)
    m.w = 0.5; m.h = 0.225                            // (half the width across: wide enough that a feather leaves its middle off)
    m.invert = true
    let b = Self.drawn(m, name: "circle-invert")
    #expect(Self.off(b, 270, 480) && Self.on(b, 270 + 150, 480) && Self.on(b, 10, 10) && Self.on(b, 530, 950))
    m.feather = 40                                   // feathered too
    let soft = Self.drawn(m, name: "circle-invert-feather")
    #expect(Self.off(soft, 270, 480) && Self.on(soft, 10, 10) && Self.on(soft, 530, 950), "\(Self.shows(soft, 270, 480)) \(Self.shows(soft, 10, 10))")
    var s = Self.made(.star)
    s.invert = true; s.feather = 40; s.x = 0.114; s.y = -0.049; s.w = 0.53; s.h = 0.362
    let star = Self.drawn(s, name: "star-invert-feather")
    #expect(Self.off(star, 270 + 61, 480 - 47) && Self.on(star, 10, 10), "\(Self.shows(star, 331, 433))")
    var h = Self.made(.horizontal)
    h.invert = true
    let below = Self.drawn(h)
    #expect(Self.off(below, 270, 300) && Self.on(below, 270, 700))
  }

  @Test func onAPictureThatDoesntFillTheFrameItsSharesAreThePictures() {
    // a 540 × 304 picture in the middle of the frame (bars above and below): the mask on it, not on the frame
    let box = CGRect(x: 0, y: 328, width: 540, height: 304)
    let img = ShapeMasks.applied(Self.grey.cropped(to: box), Self.made(.horizontal), shown: box).composited(over: CIImage(color: .black).cropped(to: Self.frame))
    var out = [UInt8](repeating: 0, count: Self.w * Self.h * 4)
    out.withUnsafeMutableBytes { Self.context.render(img, toBitmap: $0.baseAddress!, rowBytes: Self.w * 4, bounds: Self.frame, format: .RGBA8, colorSpace: nil) }
    #expect(Self.on(out, 270, 470) && Self.off(out, 270, 490), "the line through the picture's middle")
    #expect(Self.off(out, 270, 100), "the bars stay clear")
  }

  @Test func shapesFollowFromOneToTheNext() {
    var m = Self.made(.rectangle)
    m.x = 0.1; m.rotate = 20; m.feather = 30; m.corners = 40; m.w = 0.6; m.h = 0.3; m.invert = true
    let heart = ShapeMasks.made(.heart, aspect: Self.aspect, from: m)
    #expect(heart.kind == "heart" && heart.x == 0.1 && heart.rotate == 20 && heart.feather == 30 && heart.invert == true)
    #expect(heart.w == 0.6 && heart.h == 0.3, "the size carries between shapes that have one")
    #expect(heart.corners == nil, "round corners are the rectangle's")
    let mirror = ShapeMasks.made(.mirror, aspect: Self.aspect, from: heart)
    #expect(mirror.x == 0.1 && mirror.h == 0.281 && mirror.w == nil, "Mirror's own band")
    let circle = ShapeMasks.made(.circle, aspect: Self.aspect, from: mirror)
    #expect(circle.w == 0.25 && circle.h == 0.141, "a shape with a size starts at its own after the lines")
  }

  @Test func theMaskIsSavedAndAnOldEditHasNone() throws {
    let old = ##"{"clip":"a","in":0,"out":2}"##
    let piece = try JSONDecoder().decode(EditDocument.Piece.self, from: Data(old.utf8))
    #expect(piece.mask == nil)
    let m = EditDocument.ShapeMask(kind: "rectangle", x: 0.1, y: -0.2, w: 0.4, h: 0.3, rotate: 15, feather: 20, corners: 50, invert: true)
    let back = try JSONDecoder().decode(EditDocument.ShapeMask.self, from: JSONEncoder().encode(m))
    #expect(back == m)
    // through the timeline's cut and back into the edit
    let edit: [String: Any] = ["format": ["width": 1080, "height": 1920, "fps": 30], "pieces": [["clip": "a", "in": 0, "out": 4,
      "mask": ["kind": "star", "x": 0.1, "w": 0.4, "h": 0.2, "feather": 35, "corners": 50, "invert": true]]]]
    var cut = TimelineCut(edit: edit, sourceLength: ["a": 10])
    #expect(cut.pieces.first?.mask == EditDocument.ShapeMask(kind: "star", x: 0.1, w: 0.4, h: 0.2, feather: 35, invert: true), "a star's corners are dropped")
    let saved = cut.apply(to: edit)
    let mask = try #require(((saved["pieces"] as? [[String: Any]])?.first)?["mask"] as? [String: Any])
    #expect(mask["kind"] as? String == "star" && (mask["feather"] as? NSNumber)?.doubleValue == 35 && mask["invert"] as? Bool == true, "\(mask)")
    // nonsense reads as none; a split's halves keep it; Replace (another picture) takes it off
    let bad = TimelineCut(edit: ["format": ["width": 1080, "height": 1920, "fps": 30], "pieces": [["clip": "a", "in": 0, "out": 4, "mask": ["kind": "squiggle"]]]], sourceLength: ["a": 10])
    #expect(bad.pieces.first?.mask == nil)
    _ = cut.split(at: 2)
    #expect(cut.pieces.count == 2 && cut.pieces.allSatisfy { $0.mask?.kind == "star" })
    cut.setMask(1, nil)
    #expect(cut.pieces[1].mask == nil && cut.pieces[0].mask != nil)
    cut.setMask(1, EditDocument.ShapeMask(kind: "circle", x: 0.0004, rotate: 365, feather: 140))
    #expect(cut.pieces[1].mask == EditDocument.ShapeMask(kind: "circle", rotate: 5, feather: 100), "tidied: rounded, in range")
    _ = cut.replace(0, with: "b", from: 0, photo: false, sourceLength: 10)
    #expect(cut.pieces[0].mask == nil)
  }

  @Test func theSavedVideosChunksKnowTheMask() throws {
    func doc(_ mask: [String: Any]?) throws -> EditDocument {
      var p: [String: Any] = ["clip": "a", "in": 0.0, "out": 2.0]
      if let mask { p["mask"] = mask }
      return try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: ["format": ["width": 320, "height": 180, "fps": 20], "pieces": [p]]))
    }
    let plain = try doc(nil), circle = try doc(["kind": "circle"]), inverted = try doc(["kind": "circle", "invert": true])
    let keys = [plain, circle, inverted].map { ChunkedRender.descriptor($0, renderer: Renderer($0, media: [:]), frame: 10, graphicsKey: "") }
    #expect(Set(keys).count == 3, "\(keys)")
    #expect(ChunkedRender.photoKey(circle, renderer: Renderer(circle, media: [:]), at: 1) != ChunkedRender.photoKey(plain, renderer: Renderer(plain, media: [:]), at: 1))
  }

  // MARK: the render

  static func photo(in root: URL, _ color: CGColor) throws -> URL {
    let a = root.appendingPathComponent("a.png")
    let c = try #require(CGContext(data: nil, width: 320, height: 180, bitsPerComponent: 8, bytesPerRow: 0,
                                   space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    c.setFillColor(color); c.fill(CGRect(x: 0, y: 0, width: 320, height: 180))
    try Frames.writePNG(#require(c.makeImage()), to: a)
    return a
  }
  static func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> [Int] {
    var rgba = [UInt8](repeating: 0, count: 4)
    PictureColor.context.render(CIImage(cgImage: image), toBitmap: &rgba, rowBytes: 4,
      bounds: CGRect(x: x, y: image.height - 1 - y, width: 1, height: 1), format: .RGBA8, colorSpace: PictureColor.delivery)
    return [Int(rgba[0]), Int(rgba[1]), Int(rgba[2])]
  }
  static func red(_ p: [Int]) -> Bool { p[0] > 200 && p[1] < 60 && p[2] < 60 }
  static func blue(_ p: [Int]) -> Bool { p[2] > 200 && p[0] < 60 && p[1] < 60 }

  /// A red photo on a blue edit background, the photo's piece masked: red where the mask shows it, the background
  /// elsewhere; the same through a crop, a turn, Remove BG and a grade.
  @Test func theRenderDrawsTheMaskAsThePreviewDoes() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("mask-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let a = try Self.photo(in: root, CGColor(red: 1, green: 0, blue: 0, alpha: 1))
    func frame(_ extra: [String: Any], cutout: Bool = false) async throws -> CGImage {
      var p: [String: Any] = ["clip": "a", "in": 0.0, "out": 2.0, "pushIn": 0.0]
      for (k, v) in extra { p[k] = v }
      let edit: [String: Any] = ["format": ["width": 320, "height": 180, "fps": 20], "background": "#0000ff", "pieces": [p]]
      let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: edit))
      let r = Renderer(doc, media: ["a": a])
      if cutout {          // Remove BG keeps the photo's left half, over a green background
        r.clipBackgroundMask = { image in
          let e = image.extent
          return CIImage(color: .white).cropped(to: CGRect(x: e.minX, y: e.minY, width: e.width / 2, height: e.height)).composited(over: CIImage(color: .black).cropped(to: e))
        }
      }
      return try await r.frame(at: 1, scale: 1)
    }
    let plain = try await frame([:])
    #expect(Self.red(Self.pixel(plain, 160, 170)) && Self.red(Self.pixel(plain, 160, 10)))
    let horizontal = try await frame(["mask": ["kind": "horizontal"]])
    #expect(Self.red(Self.pixel(horizontal, 160, 80)) && Self.blue(Self.pixel(horizontal, 160, 100)), "\(Self.pixel(horizontal, 160, 100))")
    // the preview's own drawing of the same mask on the same picture: the same rows
    let preview = ShapeMasks.applied(CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 180)),
                                     EditDocument.ShapeMask(kind: "circle", w: 0.5, h: 0.5), shown: CGRect(x: 0, y: 0, width: 320, height: 180))
      .composited(over: CIImage(color: CIColor(red: 0, green: 0, blue: 1)).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 180)))
    let previewImage = try #require(PictureColor.context.createCGImage(preview, from: CGRect(x: 0, y: 0, width: 320, height: 180)))
    let circle = try await frame(["mask": ["kind": "circle", "w": 0.5, "h": 0.5]])
    for (x, y) in [(160, 90), (235, 90), (245, 90), (160, 45), (160, 30), (40, 20), (230, 140)] {
      #expect(Self.red(Self.pixel(circle, x, y)) == Self.red(Self.pixel(previewImage, x, y)) && Self.blue(Self.pixel(circle, x, y)) == Self.blue(Self.pixel(previewImage, x, y)),
              "(\(x), \(y)): render \(Self.pixel(circle, x, y)), preview \(Self.pixel(previewImage, x, y))")
    }
    #expect(Self.red(Self.pixel(circle, 160, 90)) && Self.blue(Self.pixel(circle, 245, 90)) && Self.blue(Self.pixel(circle, 20, 20)))
    // with a grade (Adjust and a filter that glows): what's hidden stays the background, untinted (the vignette, drawn over the
    // whole frame, would darken it as it darkens any background)
    let graded = try await frame(["mask": ["kind": "circle", "w": 0.5, "h": 0.5], "grade": ["fade": 0.4, "temperature": 30, "contrast": 0.2, "filter": "Glow"]])
    for (x, y) in [(20, 20), (300, 160), (262, 90)] {   // (Glow's bloom spreads a few pixels past the shape, as it would past any edge)
      let p = Self.pixel(graded, x, y)
      #expect(p[0] < 8 && p[1] < 8 && p[2] > 247, "(\(x), \(y)) is the background as it was: \(p)")
    }
    // through a crop of another shape (a square in the middle: bars either side), the mask on the square
    let cropped = try await frame(["crop": ["x": 70, "y": 0, "w": 180, "h": 180], "mask": ["kind": "horizontal"]])
    #expect(Self.red(Self.pixel(cropped, 160, 60)) && Self.blue(Self.pixel(cropped, 160, 120)) && Self.blue(Self.pixel(cropped, 20, 60)), "\(Self.pixel(cropped, 160, 60))")
    // with Transform: it moves with the picture (moved right 100 px: the line's still across the picture)
    let moved = try await frame(["transform": ["x": 100], "mask": ["kind": "mirror", "rotate": 90, "h": 0.2]])
    #expect(Self.red(Self.pixel(moved, 260, 90)) && Self.blue(Self.pixel(moved, 160, 90)), "a band down the moved picture's middle: \(Self.pixel(moved, 260, 90)) \(Self.pixel(moved, 160, 90))")
    // with Remove BG: the cut-out and what's behind it, then the mask over both (the right half: green behind it)
    let cut = try await frame(["background": ["background": "#00ff00"], "mask": ["kind": "horizontal"]], cutout: true)
    let g = Self.pixel(cut, 240, 40)
    #expect(Self.red(Self.pixel(cut, 80, 40)) && g[1] > 200 && g[0] < 60, "kept red, green behind: \(Self.pixel(cut, 80, 40)) \(g)")
    #expect(Self.blue(Self.pixel(cut, 80, 140)) && Self.blue(Self.pixel(cut, 240, 140)), "under the line: the edit's background")
  }

  /// A video clip renders through its mask too, frame after frame, and a clip without one is untouched.
  @Test func aVideoClipRendersThroughItsMask() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("va-mask-\(UUID().uuidString).mov")
    defer { try? FileManager.default.removeItem(at: url) }
    try await Self.writeClip(url)
    func frame(_ mask: [String: Any]?) async throws -> CGImage {
      var p: [String: Any] = ["clip": "v", "in": 0.0, "out": 1.0, "crop": ["x": 0, "y": 0, "w": 180, "h": 320]]
      if let mask { p["mask"] = mask }
      let edit: [String: Any] = ["format": ["width": 180, "height": 320, "fps": 30], "background": "#0000ff", "pieces": [p]]
      let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: edit))
      return try await Renderer(doc, media: ["v": url]).frame(at: 0.5, scale: 1)
    }
    let plain = try await frame(nil), heart = try await frame(["kind": "heart", "invert": true])
    #expect(Self.red(Self.pixel(plain, 90, 160)) && Self.red(Self.pixel(plain, 5, 5)))
    #expect(Self.blue(Self.pixel(heart, 90, 160)) && Self.red(Self.pixel(heart, 5, 5)), "inverted: the heart's inside hidden \(Self.pixel(heart, 90, 160))")
  }

  static func writeClip(_ url: URL) async throws {
    let w = 180, h = 320, fps = 30
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vIn, sourcePixelBufferAttributes: [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
    vIn.expectsMediaDataInRealTime = false
    writer.add(vIn)
    guard writer.startWriting() else { throw writer.error ?? RenderError("writer failed") }
    writer.startSession(atSourceTime: .zero)
    for f in 0..<fps {
      while !vIn.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
      var pb: CVPixelBuffer?
      CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
      CVPixelBufferLockBaseAddress(pb!, [])
      let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb!), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pb!),
                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
      ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
      CVPixelBufferUnlockBaseAddress(pb!, [])
      guard adaptor.append(pb!, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps))) else { throw writer.error ?? RenderError("append failed") }
    }
    vIn.markAsFinished()
    await writer.finishWriting()
    if writer.status != .completed { throw writer.error ?? RenderError("writer didn't finish") }
  }
}
