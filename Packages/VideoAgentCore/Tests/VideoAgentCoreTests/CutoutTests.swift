import Testing
import Foundation
import AVFoundation
import CoreImage
@testable import VideoAgentCore

/// Remove BG on a piece (Cutout.swift): the mask file, the smoothing, the masks made ahead in the render.
@Suite(.serialized, .media) struct CutoutTests {
  @Test func maskFileKeepsFramesTimesAndRowsTopFirst() throws {
    let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("m.vamask")
    let w = try MaskFile.Writer(url, w: 4, h: 2)
    // the top row white, the bottom black; then the other way up
    try w.add([255, 255, 255, 255, 0, 0, 0, 0], time: 1)
    try w.add([0, 0, 0, 0, 255, 255, 255, 255], time: 1.0333)
    try w.finish()
    let f = try MaskFile(url)
    #expect(f.index.times == [1, 1.0333])
    #expect(f.covers(1.04) && !f.covers(1.2) && !f.covers(0.9))
    #expect(f.nearest(1.01) == 0 && f.nearest(1.03) == 1)
    #expect(f.bytes(1) == [0, 0, 0, 0, 255, 255, 255, 255])
    // as an image, y up: the top row is the higher one
    let img = try #require(f.image(at: 1))
    var top = [UInt8](repeating: 0, count: 1), bottom = top
    let ctx = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
    ctx.render(img, toBitmap: &top, rowBytes: 1, bounds: CGRect(x: 1, y: 1, width: 1, height: 1), format: .L8, colorSpace: nil)
    ctx.render(img, toBitmap: &bottom, rowBytes: 1, bounds: CGRect(x: 1, y: 0, width: 1, height: 1), format: .L8, colorSpace: nil)
    #expect(top[0] > 250 && bottom[0] < 5)
  }

  @Test func smoothingSpreadsAOneFrameBlinkAndKeepsEveryFrame() {
    let s = CutoutMaker.Smoother(w: 2, h: 1, person: false)
    var out: [(mask: [UInt8], time: Double)] = []
    for (i, v) in [0, 0, 255, 0, 0].enumerated() { out += s.add([UInt8(v), UInt8(v)], person: nil, time: Double(i)) }
    out += s.finish()
    #expect(out.map(\.time) == [0, 1, 2, 3, 4])
    #expect(out.map { $0.mask[0] } == [0, 64, 128, 64, 0])
  }

  /// A hand waved fast: each frame's cut-out has the hand somewhere else. Where the picture moved, a neighbour's mask
  /// doesn't count: no see-through ghost where the hand was a frame before or will be a frame on (the room behind
  /// showing through it), and the hand itself not half see-through. Where the picture holds still, a one-frame blink of
  /// the model's is still spread as before.
  @Test func smoothingLeavesNoGhostOfAFastHand() {
    // 16 pixels in a row: the hand (picture 200, mask 255) 3 pixels wide at 0…2, 4…6 and 8…10 in three frames; the
    // room (picture 60, mask 0) elsewhere; pixel 15 is still room in the picture, but the model blinks it on in frame 1
    func frame(_ at: Int) -> (mask: [UInt8], picture: [UInt8]) {
      var m = [UInt8](repeating: 0, count: 16), p = [UInt8](repeating: 60, count: 16)
      for x in at..<(at + 3) { m[x] = 255; p[x] = 200 }
      return (m, p)
    }
    let s = CutoutMaker.Smoother(w: 16, h: 1, person: false, divisor: 1)
    var out: [(mask: [UInt8], time: Double)] = []
    for (i, at) in [0, 4, 8].enumerated() {
      var f = frame(at)
      if i == 1 { f.mask[15] = 255 }
      out += s.add(f.mask, person: nil, time: Double(i), picture: f.picture)
    }
    out += s.finish()
    #expect(out.count == 3)
    let middle = out[1].mask
    // (Smoother.reach spreads what moved 2 pixels: the gap at 3 and 7 counts as moved too)
    #expect(middle[0...2].allSatisfy { $0 == 0 }, "a ghost where the hand was a frame before: \(middle)")
    #expect(middle[8...10].allSatisfy { $0 == 0 }, "a ghost where the hand will be a frame on: \(middle)")
    #expect(middle[4...6].allSatisfy { $0 == 255 }, "the hand half see-through: \(middle)")
    #expect((127...128).contains(middle[15]), "a blink where the picture held still is spread as before: \(middle)")
    // as the maker gives them: pictures at half the mask's size (the mask 32 × 2, each picture pixel two by two of it)
    let half = CutoutMaker.Smoother(w: 32, h: 2, person: false)
    #expect(half.lw == 16 && half.lh == 1)
    var made: [(mask: [UInt8], time: Double)] = []
    for (i, at) in [0, 4, 8].enumerated() {
      let f = frame(at), wide = f.mask.flatMap { [$0, $0] }
      made += half.add(wide + wide, person: nil, time: Double(i), picture: f.picture)
    }
    made += half.finish()
    for row in [made[1].mask.prefix(32), made[1].mask.suffix(32)].map(Array.init) {
      // (the stillness stretched to the mask's size rounds a level or two at its edges)
      #expect(row[0...5].allSatisfy { $0 <= 2 } && row[16...21].allSatisfy { $0 <= 2 }, "a ghost at half size: \(row)")
      #expect(row[8...13].allSatisfy { $0 >= 253 }, "the hand half see-through at half size: \(row)")
    }
    // given no pictures, the 1-2-1 as it was (the ghost and the half see-through hand)
    let old = CutoutMaker.Smoother(w: 16, h: 1, person: false)
    var before: [(mask: [UInt8], time: Double)] = []
    for at in [0, 4, 8] { before += old.add(frame(at).mask, person: nil, time: 0) }
    before += old.finish()
    #expect(before[1].mask[0] == 64 && (127...128).contains(before[1].mask[4]))
  }

  /// The pictures the smoothing compares are the frame's brightness, rows top first like the masks, at half the mask's
  /// size (rounded up for an odd size): a frame bright at its top reads bright in its first rows.
  @Test func thePicturesAreTheFramesBrightnessTopFirstAtHalfSize() {
    let s = CutoutMaker.Smoother(w: 11, h: 21, person: false)
    #expect(s.lw == 6 && s.lh == 11)
    // Core Image's y up: the top half (y 10.5…21) white, the rest black
    let frame = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 10.5, width: 11, height: 10.5))
      .composited(over: CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 11, height: 21)))
    let grey = CutoutMaker.luma(frame, w: s.lw, h: s.lh, ctx: CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()]))
    #expect(grey.count == 6 * 11)
    #expect(grey[0] > 240 && grey[6 * 11 - 1] < 15, "the first row bright, the last dark: \(grey[0]), \(grey[6 * 11 - 1])")
  }

  @Test func personOnlyKeepsWhereThePersonMaskIsSureOverTime() {
    // the person mask: sure on the left pixel, unsure on the right; one frame says the right is a person too
    let s = CutoutMaker.Smoother(w: 2, h: 1, person: true)
    var out: [(mask: [UInt8], time: Double)] = []
    for i in 0..<20 { out += s.add([255, 255], person: [255, i == 10 ? 255 : 60], time: Double(i)) }
    out += s.finish()
    #expect(out.count == 20)
    #expect(out.allSatisfy { $0.mask[0] > 250 }, "the person stays")
    #expect(out.allSatisfy { $0.mask[1] < 5 }, "a one-frame person (the median) doesn't bring the microphone back")
  }

  @Test func pieceCutoutUsesTheMaskMadeAheadOnItsOwnPieceOnly() async throws {
    let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
    let movie = try await redMovie(root)
    // a mask made ahead: the left half kept, every 0.05 s of the source's first second
    let maskURL = root.appendingPathComponent("a.vamask")
    let w = try MaskFile.Writer(maskURL, w: 16, h: 9)
    let half = (0..<9).flatMap { _ in [UInt8](repeating: 255, count: 8) + [UInt8](repeating: 0, count: 8) }
    for i in 0...20 { try w.add(half, time: Double(i) * 0.05) }
    try w.finish()
    // the first piece Remove BG'd (HD asked, Auto's masks there: they stand in), the second the same clip untouched
    let doc = try document(##"{"format":{"width":160,"height":90,"fps":20},"pieces":[{"clip":"a","in":0,"out":1,"background":{"background":"#00ff00","cutout":"hd"}},{"clip":"a","in":0,"out":1}]}"##)
    let r = Renderer(doc, media: ["a": movie, Cutout.mediaKey(clip: "a", kind: "auto", name: "0-1"): maskURL])
    r.clipBackgroundMask = { _ in Issue.record("the mask made ahead should be used"); return nil }
    let cut = try await r.frame(at: 0.5, scale: 1)
    #expect(pixel(cut, x: 20)[0] > 200 && pixel(cut, x: 20)[1] < 100, "the kept half is the footage (red, after encoding)")
    #expect(pixel(cut, x: 140)[1] > 200 && pixel(cut, x: 140)[0] < 40, "the rest is the background")
    let other = try await r.frame(at: 1.5, scale: 1)
    #expect(pixel(other, x: 140)[0] > 200, "the clip's other piece keeps its background")
    // Person only has no masks made ahead here: the frame is cut out as it's drawn
    var person = doc; person.pieces[0].background?.subject = "person"
    let r2 = Renderer(person, media: ["a": movie, Cutout.mediaKey(clip: "a", kind: "auto", name: "0-1"): maskURL])
    var drawn = 0
    r2.clipBackgroundMask = { image in drawn += 1; return self.halfMask(image) }
    _ = try await r2.frame(at: 0.5, scale: 1)
    #expect(drawn == 1)
  }

  @Test func makerWritesAMaskForEveryFrameOfTheRange() async throws {
    let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
    let movie = try await redMovie(root)
    for person in [false, true] {
      let out = root.appendingPathComponent("made-\(person).vamask")
      try await CutoutMaker.make(movie, from: 0.2, to: 0.8, person: person, out: out)
      let f = try MaskFile(out)
      #expect(f.index.w == 160 && f.index.h == 90)
      #expect(f.index.times.count >= 11 && f.index.times.count <= 14, "about 12 frames at 20 fps")
      #expect(zip(f.index.times, f.index.times.dropFirst()).allSatisfy { $0 < $1 })
      #expect(f.from <= 0.25 && f.to >= 0.75)
      // a plain red frame has nothing in front
      #expect(f.bytes(5)?.allSatisfy { $0 < 10 } == true)
    }
  }

  @Test func timelineCutKeepsRemoveBGAndReplaceDropsIt() throws {
    let edit: [String: Any] = ["pieces": [["clip": "a", "in": 0.0, "out": 2.0], ["clip": "b", "in": 0.0, "out": 1.0]]]
    var cut = TimelineCut(edit: edit)
    cut.setBackground(0, .init(background: "#000000", subject: "person"))
    let saved = cut.apply(to: edit)
    let pieces = try #require(saved["pieces"] as? [[String: Any]])
    #expect((pieces[0]["background"] as? [String: Any])?["subject"] as? String == "person")
    #expect(pieces[1]["background"] == nil)
    var again = TimelineCut(edit: saved)
    #expect(again.pieces[0].background == .init(background: "#000000", subject: "person"))
    again.replace(0, with: "b", from: 0, photo: false, sourceLength: 5)
    #expect(again.pieces[0].background == nil)
  }


  // MARK: the brush

  @Test func strokeTrackBlendsBetweenTimesAndHoldsItsEnds() {
    let t = StrokeTrack(times: [1, 2, 3], x: [0, 0.1, 0.3], y: [0, -0.2, -0.2])
    #expect(t.offset(at: 0) == .zero && t.offset(at: 9) == CGPoint(x: 0.3, y: -0.2))
    #expect(abs(t.offset(at: 1.5).x - 0.05) < 1e-9 && abs(t.offset(at: 2.5).x - 0.2) < 1e-9)
    #expect(StrokeTrack(times: [], x: [], y: []).offset(at: 1) == .zero)
  }

  @Test func brushKeepsAndErasesWhereItsPaintedAndMovesWithItsTrack() throws {
    // the left half kept; Keep painted top right, Erase painted on the left half's middle
    let frame = CGRect(x: 0, y: 0, width: 200, height: 100)
    let mask = try #require(halfMask(CIImage(color: .red).cropped(to: frame)))
    let keep = EditDocument.Stroke(id: "k", t: 1, size: 0.1, points: [[0.7, 0.2], [0.9, 0.2]])
    let erase = EditDocument.Stroke(id: "e", t: 1, erase: true, size: 0.1, points: [[0.25, 0.5]])
    let still = Cutout.brushed(mask, strokes: [keep, erase], at: 1) { _ in nil }
    #expect(grey(still, 0.8, 0.2) > 240, "Keep brings it back")
    #expect(grey(still, 0.8, 0.8) < 15, "not past the stroke")
    #expect(grey(still, 0.25, 0.5) < 15, "Erase takes it away")
    #expect(grey(still, 0.1, 0.9) > 240, "not past the stroke")
    // later strokes win: Keep over the Erase brings it back
    let again = Cutout.brushed(mask, strokes: [erase, EditDocument.Stroke(id: "k2", t: 1, size: 0.1, points: [[0.25, 0.5]])], at: 1) { _ in nil }
    #expect(grey(again, 0.25, 0.5) > 240)
    // its track moves it: down a fifth of the frame by second 2
    let track = StrokeTrack(times: [1, 2], x: [0, 0], y: [0, 0.2])
    let moved = Cutout.brushed(mask, strokes: [keep], at: 2) { $0 == "k" ? track : nil }
    #expect(grey(moved, 0.8, 0.4) > 240 && grey(moved, 0.8, 0.2) < 15)
  }

  @Test func aPhotosCutoutForChangeBGIsItsRemoveBGsWithTheBrush() throws {
    // Change BG's panel cuts the photo out as the piece's Remove BG has it (TimelineCut.changeBackground keeps it), brush included
    let renderer = Renderer(EditDocument(), media: [:])
    renderer.setTestMask { self.halfMask($0.transformed(by: CGAffineTransform(scaleX: 0.5, y: 0.5))) }   // (smaller than the photo, as Apple's is)
    let photo = CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 400, height: 200))
    let plain = try #require(renderer.stillCutoutMask(of: photo, look: EditDocument.ClipBackground()))
    #expect(plain.extent == photo.extent, "the photo's size")
    #expect(grey(plain, 0.25, 0.5) > 240 && grey(plain, 0.8, 0.2) < 15, "Auto: what stands out")
    var look = EditDocument.ClipBackground(background: "#00000000")
    look.strokes = [EditDocument.Stroke(id: "k", t: 0, size: 0.1, points: [[0.7, 0.2], [0.9, 0.2]]),
                    EditDocument.Stroke(id: "e", t: 0, erase: true, size: 0.1, points: [[0.25, 0.5]])]
    let brushed = try #require(renderer.stillCutoutMask(of: photo, look: look))
    #expect(grey(brushed, 0.8, 0.2) > 240, "Custom removal's Keep is in the panel too")
    #expect(grey(brushed, 0.25, 0.5) < 15, "and its Erase")
    #expect(grey(brushed, 0.1, 0.9) > 240 && grey(brushed, 0.8, 0.8) < 15, "the rest as Auto has it")
    // what the render draws for the piece: the same mask
    let drawn = try #require(renderer.pieceCutout(photo, clip: "", look: look, at: 0))
    for (x, y) in [(0.8, 0.2), (0.25, 0.5), (0.1, 0.9), (0.8, 0.8)] { #expect((grey(drawn, x, y) > 128) == (grey(brushed, x, y) > 128), "(\(x), \(y))") }
    renderer.setTestMask { _ in nil }
    #expect(renderer.stillCutoutMask(of: photo, look: look) == nil, "nothing stands out")
  }

  @Test func trackerFollowsWhatTheStrokeCovers() async throws {
    let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
    // a patterned square moving right 3 px a frame over a still, speckled room; 30 frames at 30 fps, 320 × 180
    let movie = try await movingSquareMovie(root, step: 3)
    let onSquare = EditDocument.Stroke(t: 0.5, size: 0.05, points: [[(60 + 15 * 3 + 20) / 320.0, 0.5]])
    let track = try await StrokeTracker.track(movie, from: 0, to: 1, stroke: onSquare)
    #expect(track.times.count >= 28)
    let start = track.offset(at: 0.0), end = track.offset(at: 0.97)
    // painted at frame 15: it was 45 px back at the start and 42 px on by the end
    #expect(abs(start.x * 320 + 45) < 3, "start \(start.x * 320) px")
    #expect(abs(end.x * 320 - 42) < 3, "end \(end.x * 320) px")
    #expect(abs(end.y * 180) < 3)
    #expect(abs(track.offset(at: 0.5).x) < 0.005, "nought where it was painted")
    let onRoom = EditDocument.Stroke(t: 0.5, size: 0.05, points: [[0.9, 0.15]])
    let still = try await StrokeTracker.track(movie, from: 0, to: 1, stroke: onRoom)
    #expect(abs(still.offset(at: 0).x * 320) < 2 && abs(still.offset(at: 0.97).x * 320) < 2, "the room stays")
  }

  @Test func renderDrawsTheBrushWithItsTrack() async throws {
    let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
    let movie = try await redMovie(root)
    // nothing kept, then Keep painted on the right, moved left over the second (its track)
    let maskURL = root.appendingPathComponent("a.vamask")
    let w = try MaskFile.Writer(maskURL, w: 16, h: 9)
    for i in 0...20 { try w.add([UInt8](repeating: 0, count: 144), time: Double(i) * 0.05) }
    try w.finish()
    let trackURL = root.appendingPathComponent("s.vastroke")
    try StrokeTrack(times: [0, 1], x: [0, -0.5], y: [0, 0]).write(trackURL)
    let doc = try document(##"{"format":{"width":160,"height":90,"fps":20},"pieces":[{"clip":"a","in":0,"out":1,"background":{"background":"#00ff00","strokes":[{"id":"s","t":0,"size":0.3,"points":[[0.85,0.5]]}]}}]}"##)
    let r = Renderer(doc, media: ["a": movie, Cutout.mediaKey(clip: "a", kind: "auto", name: "0-1"): maskURL,
                                  Cutout.strokeKey(clip: "a", id: "s"): trackURL])
    let first = try await r.frame(at: 0.0, scale: 1)
    #expect(pixel(first, x: 136)[0] > 200 && pixel(first, x: 136)[1] < 100, "kept where it's painted")
    #expect(pixel(first, x: 56)[1] > 200, "the rest is the background")
    let later = try await r.frame(at: 0.9, scale: 1)
    #expect(pixel(later, x: 64)[0] > 200 && pixel(later, x: 64)[1] < 100, "kept where it moved to")
    #expect(pixel(later, x: 136)[1] > 200, "and not where it was")
  }

  // MARK: helpers

  /// A mask's grey at a share of its width and height (y down).
  private func grey(_ img: CIImage, _ x: Double, _ y: Double) -> UInt8 {
    var v = [UInt8](repeating: 0, count: 4)
    let e = img.extent
    PictureColor.context.render(img, toBitmap: &v, rowBytes: 4,
      bounds: CGRect(x: e.minX + e.width * x, y: e.minY + e.height * (1 - y), width: 1, height: 1), format: .RGBA8, colorSpace: nil)
    return v[0]
  }

  /// 320 × 180, 30 fps, a second: a speckled room, and a blotched 40 px square from x 60 moving right `step` px a frame.
  private func movingSquareMovie(_ root: URL, step: Int) async throws -> URL {
    let url = root.appendingPathComponent("moving.mov")
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 180])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 180])
    writer.add(input)
    writer.startWriting(); writer.startSession(atSourceTime: .zero)
    var seed: UInt64 = 7
    let room = (0..<(320 * 180)).map { _ -> UInt8 in seed = seed &* 6364136223846793005 &+ 1442695040888963407; return UInt8(60 + (seed >> 59) * 4) }
    // the square's own pattern: blotches 2 px across, bright and dark
    let patch = (0..<400).map { _ -> UInt8 in seed = seed &* 6364136223846793005 &+ 1442695040888963407; return seed >> 63 == 0 ? 235 : UInt8(20 + (seed >> 59) * 2) }
    for f in 0..<30 {
      while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
      var pb: CVPixelBuffer?
      CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
      let buffer = try #require(pb)
      CVPixelBufferLockBaseAddress(buffer, [])
      let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRow(buffer)
      let sx = 60 + f * step
      for y in 0..<180 { for x in 0..<320 {
        var v = room[y * 320 + x]
        if x >= sx, x < sx + 40, y >= 70, y < 110 { v = patch[(y - 70) / 2 * 20 + (x - sx) / 2] }
        let p = base + y * row + x * 4
        p[0] = v; p[1] = v; p[2] = v; p[3] = 255
      } }
      CVPixelBufferUnlockBaseAddress(buffer, [])
      adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: 30))
    }
    input.markAsFinished()
    await writer.finishWriting()
    return url
  }

  /// Vision's masks fade along the frame's edges (its mask scaled up against nothing past them): under a person reaching
  /// the frame's foot the last rows kept 254…137 of 255, a see-through line along the bottom of a cut-out. Held, they
  /// keep what's just inside; what's taken away at an edge stays taken away.
  @Test func visionsFadeAtTheFramesEdgesIsHeld() throws {
    let w = 40, h = 720
    #expect(Cutout.edgeFade(w: 720, h: 1280) == 9 && Cutout.edgeFade(w: 540, h: 960) == 7)
    let k = Cutout.edgeFade(w: w, h: h)
    // columns 10…29: a person down to the foot, fading on the last six rows as measured; elsewhere nothing
    var m = [UInt8](repeating: 0, count: w * h)
    let fade: [UInt8] = [254, 252, 245, 223, 201, 137]
    for y in 300..<h { for x in 10..<30 { m[y * w + x] = y >= h - 6 ? fade[y - (h - 6)] : 255 } }
    Cutout.holdEdges(&m, w: w, h: h)
    #expect((h - k..<h).allSatisfy { y in (10..<30).allSatisfy { m[y * w + $0] == 255 } }, "the last rows under the person: \((h - 8..<h).map { m[$0 * w + 20] })")
    #expect((h - k..<h).allSatisfy { y in m[y * w + 2] == 0 && m[y * w + 37] == 0 }, "nothing kept beside it")
    #expect((0..<k).allSatisfy { y in m[y * w + 20] == 0 }, "the top, taken away, stays taken away")
    // a head stopping a few rows short of the top: the room above it (nothing kept) stays taken away
    var near = [UInt8](repeating: 0, count: w * h)
    for y in 4..<200 { for x in 10..<30 { near[y * w + x] = 255 } }
    Cutout.holdEdges(&near, w: w, h: h)
    #expect((0..<4).allSatisfy { y in near[y * w + 20] == 0 }, "the room above a head near the top: \((0..<6).map { near[$0 * w + 20] })")
    // as an image (the render's own cut-out of a frame): its foot row, read back
    // (720 tall: a fade 6 rows deep, held as Vision's own at that size)
    let tall = [UInt8](repeating: 255, count: 64 * 714) + fade.flatMap { [UInt8](repeating: $0, count: 64) }
    let held = Cutout.holdingEdges(CIImage(bitmapData: Data(tall), bytesPerRow: 64, size: CGSize(width: 64, height: 720), format: .L8, colorSpace: nil))
    var px = [UInt8](repeating: 0, count: 4)
    // (a bitmap's last row is Core Image's y 0: unheld, it reads the fade's last value)
    CIContext().render(CIImage(bitmapData: Data(tall), bytesPerRow: 64, size: CGSize(width: 64, height: 720), format: .L8, colorSpace: nil),
                       toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 32, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
    #expect(px[0] == 137, "the unheld image's foot row: \(px[0])")
    CIContext().render(held, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 32, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
    #expect(px[0] == 255, "the image's foot row: \(px[0])")
    // and nothing, near the edge, stays nothing in the image too
    let empty = Cutout.holdingEdges(CIImage(bitmapData: Data([UInt8](repeating: 0, count: 64 * 4) + [UInt8](repeating: 255, count: 64 * 716)),
                                            bytesPerRow: 64, size: CGSize(width: 64, height: 720), format: .L8, colorSpace: nil))
    CIContext().render(empty, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 32, y: 719, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
    #expect(px[0] == 0, "the image's top row, nothing kept there: \(px[0])")
    // a mask made ahead stretched 1.5 times to the frame (720 × 1280 to 1080 × 1920) keeps the frame's last row
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("edge-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("all.vamask")
    let writer = try MaskFile.Writer(url, w: 720, h: 1280)
    for i in 0...2 { try writer.add([UInt8](repeating: 255, count: 720 * 1280), time: Double(i) * 0.5) }
    try writer.finish()
    let r = Renderer(EditDocument(), media: [Cutout.mediaKey(clip: "v", kind: "auto", name: "0-1"): url])
    let stretched = try #require(r.cutoutMask(clip: "v", kind: "auto", at: 0.5, frame: CGRect(x: 0, y: 0, width: 1080, height: 1920)))
    for (x, y) in [(540, 0), (540, 1919), (0, 960), (1079, 960)] {
      CIContext().render(stretched, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
      #expect(px[0] == 255, "the stretched mask at \(x),\(y): \(px[0])")
    }
  }

  /// End to end: Apple's cut-out of a drawn figure whose shirt reaches the frame's foot, as Remove BG's masks are made,
  /// keeps the shirt's last row.
  @Test func aCutOutKeepsAPersonsLastRow() throws {
    let w = 540, h = 960
    let cg = try #require(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    // (CG's y up: the foot is y 0) a cream ground with coloured stars, the figure in front: shirt, neck, face, hair, eyes
    cg.setFillColor(CGColor(red: 0.98, green: 0.96, blue: 0.89, alpha: 1)); cg.fill(CGRect(x: 0, y: 0, width: w, height: h))
    var seed: UInt64 = 4
    func rand(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % UInt64(n)) }
    for _ in 0..<70 {
      let cx = CGFloat(rand(w)), cy = CGFloat(rand(h)), r = CGFloat(30 + rand(50))
      cg.setFillColor(CGColor(red: CGFloat(rand(255)) / 255, green: CGFloat(rand(255)) / 255, blue: CGFloat(rand(255)) / 255, alpha: 1))
      cg.beginPath()
      for k in 0..<10 { let a = CGFloat(k) * .pi / 5 - .pi / 2, rr = k % 2 == 0 ? r : r * 0.45; let p = CGPoint(x: cx + rr * cos(a), y: cy + rr * sin(a)); k == 0 ? cg.move(to: p) : cg.addLine(to: p) }
      cg.closePath(); cg.fillPath()
    }
    func flip(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: CGFloat(h) - r.maxY, width: r.width, height: r.height) }
    cg.setFillColor(CGColor(red: 0.84, green: 0.80, blue: 0.75, alpha: 1)); cg.fillEllipse(in: flip(CGRect(x: 130, y: 560, width: 280, height: 540)))
    cg.setFillColor(CGColor(red: 0.84, green: 0.67, blue: 0.55, alpha: 1)); cg.fill(flip(CGRect(x: 220, y: 470, width: 100, height: 130)))
    cg.setFillColor(CGColor(red: 0.86, green: 0.69, blue: 0.57, alpha: 1)); cg.fillEllipse(in: flip(CGRect(x: 180, y: 250, width: 180, height: 250)))
    cg.setFillColor(CGColor(red: 0.24, green: 0.18, blue: 0.14, alpha: 1)); cg.fillEllipse(in: flip(CGRect(x: 175, y: 230, width: 190, height: 100)))
    cg.setFillColor(CGColor(red: 0.16, green: 0.12, blue: 0.12, alpha: 1))
    cg.fillEllipse(in: flip(CGRect(x: 225, y: 360, width: 20, height: 15))); cg.fillEllipse(in: flip(CGRect(x: 295, y: 360, width: 20, height: 15)))
    let img = CIImage(cgImage: try #require(cg.makeImage()))
    let m = CutoutMaker.foreground(img, w: w, h: h, ctx: CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()]))
    let shirt = (200..<340)
    let kept = shirt.map { Int(m[(h - 20) * w + $0]) }.reduce(0, +) / shirt.count
    #expect(kept > 240, "Apple's cut-out should find the figure (its shirt, 20 rows up, kept \(kept))")
    let foot = shirt.map { Int(m[(h - 1) * w + $0]) }.reduce(0, +) / shirt.count
    #expect(foot >= kept - 3, "the shirt's last row: \(foot), 20 rows up: \(kept); the last rows \((h - 8..<h).map { m[$0 * w + 270] })")
  }

  private func redMovie(_ root: URL) async throws -> URL {
    let photo = root.appendingPathComponent("red.png"), movie = root.appendingPathComponent("red.mov")
    let context = try #require(CGContext(data: nil, width: 160, height: 90, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 160, height: 90))
    try Frames.writePNG(#require(context.makeImage()), to: photo)
    let source = try document(#"{"format":{"width":160,"height":90,"fps":20},"pieces":[{"clip":"photo","in":0,"out":2}]}"#)
    var options = RenderOptions(); options.audio = false
    _ = try await Renderer(source, media: ["photo": photo]).render(to: movie, options: options)
    return movie
  }
  private func document(_ json: String) throws -> EditDocument { try JSONDecoder().decode(EditDocument.self, from: Data(json.utf8)) }
  private func directory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("cutout-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true); return url
  }
  private func halfMask(_ image: CIImage) -> CIImage? {
    let frame = image.extent
    return CIImage(color: .white).cropped(to: CGRect(x: frame.minX, y: frame.minY, width: frame.width / 2, height: frame.height))
      .composited(over: CIImage(color: .black).cropped(to: frame))
  }
  private func pixel(_ frame: CGImage, x: Int) -> [UInt8] {
    var rgba = [UInt8](repeating: 0, count: 4)
    PictureColor.context.render(CIImage(cgImage: frame), toBitmap: &rgba, rowBytes: 4,
      bounds: CGRect(x: x, y: 45, width: 1, height: 1), format: .RGBA8, colorSpace: PictureColor.delivery)
    return rgba
  }
}
