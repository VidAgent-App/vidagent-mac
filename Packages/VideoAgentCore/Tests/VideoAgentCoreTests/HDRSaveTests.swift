// Saving in HDR (RenderOptions.hdr): where an edit shows HDR footage, the saved file stays HDR, HEVC 10-bit tagged HLG
// and Rec.2020, with ordinary clips, texts, stickers and graphics at HLG's reference white (a signal of 0.75).
// An edit with no HDR footage is saved exactly as it always was, whatever was asked, and the two kinds of save never
// share a chunk. Single frames stay ordinary colour. The clips are made here (HDRClip): patches whose stored values
// are known, some of them brighter than white.
//
// Cuts, crops, speed, slow-mo, fades, cross-fades, see-through stickers, a freeze in the edit, Adjust, filters and
// Blend keep what's brighter than white. The tools that only know black to white (tone curves, colour tables, blend
// modes, grain, the colour fringe) work on the picture up to white, as they do on an ordinary one, and the rest is
// carried through on top (HDRCarry).
import Testing
import Foundation
import AVFoundation
import CoreImage
@testable import VideoAgentCore

@Suite(.media) struct HDRSaveTests {
  static let hlg = CGColorSpace(name: CGColorSpace.itur_2100_HLG)!
  /// The patches' stored signals (0…1): the greys, then the colours.
  static let filmed: [[Double]] = HDRClip.greys.map { [$0, $0, $0] } + HDRClip.colours.map(\.rgb)

  /// A saved video's patches at `t`: an HDR file's as HLG signals (0…1), an ordinary file's as light (0…1, its stored
  /// values through the delivery space's curve, FadeRenderTests.light).
  static func patches(_ file: URL, at t: Double) async throws -> [[Double]] {
    if try await !HDRClip.tags(file).hdr {
      return try await HDRFootageTests.stored(file, at: t).map { $0.map { FadeRenderTests.light($0) } }
    }
    let image = try await frame(file, at: t)
    return HDRFootageTests.points.map { p in
      var px = [Float](repeating: 0, count: 4)
      PictureColor.context.render(image, toBitmap: &px, rowBytes: 16, bounds: CGRect(x: p.x, y: HDRClip.height - 1 - p.y, width: 1, height: 1), format: .RGBAf, colorSpace: hlg)
      return px[0..<3].map(Double.init)
    }
  }
  /// An HDR file's patches as light, ordinary white 1 (what Core Image composites in): to set beside an ordinary save's.
  static func light(_ file: URL, at t: Double) async throws -> [[Double]] {
    let image = try await frame(file, at: t)
    return HDRFootageTests.points.map { p in
      var px = [Float](repeating: 0, count: 4)
      PictureColor.context.render(image, toBitmap: &px, rowBytes: 16, bounds: CGRect(x: p.x, y: HDRClip.height - 1 - p.y, width: 1, height: 1), format: .RGBAf, colorSpace: PictureColor.working)
      return px[0..<3].map(Double.init)
    }
  }
  /// A saved file's frame at `t` as it's stored (10-bit for an HDR file).
  static func frame(_ file: URL, at t: Double) async throws -> CIImage {
    let asset = AVURLAsset(url: file)
    let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
    let reader = try AVAssetReader(asset: asset)
    reader.timeRange = CMTimeRange(start: CMTime(seconds: max(0, t - 0.02), preferredTimescale: 600), end: CMTime(seconds: t + 0.3, preferredTimescale: 600))
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange])
    reader.add(output)
    guard reader.startReading() else { throw reader.error ?? RenderError("reader failed") }
    return CIImage(cvPixelBuffer: PixelCopyPlanar.copy(try #require(output.copyNextSampleBuffer().flatMap { CMSampleBufferGetImageBuffer($0) })))
  }
  static func apart(_ a: [[Double]], _ b: [[Double]]) -> Double { zip(a, b).map { p, q in zip(p, q).map { abs($0 - $1) }.max()! }.max()! }
  static func show(_ v: [[Double]]) -> String { v.map { "[" + $0.map { String(format: "%.3f", $0) }.joined(separator: ", ") + "]" }.joined(separator: " ") }

  static func saved(_ d: EditDocument, media: [String: URL], hdr: Bool, to file: URL) async throws {
    var o = RenderOptions(); o.audio = false; o.hdr = hdr
    _ = try await Renderer(d, media: media).render(to: file, options: o)
  }
  static func photos(_ root: URL) throws -> [String: URL] {
    var m: [String: URL] = [:]
    for (name, v) in [("white", 1.0), ("grey", 0.5)] {
      m[name] = root.appendingPathComponent(name + ".png")
      try ClipOverlayRenderTests.writePhoto(m[name]!, r: v, g: v, b: v)
    }
    return m
  }

  @Test func anHDRSaveKeepsTheFootageAsItWasFilmedWholeAndInChunks() async throws {
    let root = try HDRFootageTests.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let clip = root.appendingPathComponent("hdr.mov")
    try await HDRClip.write(clip, seconds: 2)
    let d = try HDRFootageTests.doc(), media = ["c": clip]
    let full = root.appendingPathComponent("full.mp4"), chunked = root.appendingPathComponent("chunked.mp4")
    try await Self.saved(d, media: media, hdr: true, to: full)
    _ = try await ChunkedRender.render(d, media: media, to: chunked, chunkDir: root.appendingPathComponent("chunks"), hdr: true, workers: 1)
    for (name, file) in [("the full render", full), ("the chunked render", chunked)] {
      let tags = try await HDRClip.tags(file)
      #expect(tags.hdr && tags.bits == 10 && tags.primaries == "ITU_R_2020" && tags.transfer == "ITU_R_2100_HLG" && tags.matrix == "ITU_R_2020", "\(name) should be 10-bit HLG, Rec.2020: \(tags)")
      let codec = try await AVURLAsset(url: file).loadTracks(withMediaType: .video).first?.load(.formatDescriptions).first.map { CMFormatDescriptionGetMediaSubType($0) }
      #expect(codec == kCMVideoCodecType_HEVC, "\(name) should be HEVC")
      for t in [0.5, 1.5] {
        let got = try await Self.patches(file, at: t)
        // every patch as it was filmed: the highlights, and the colours ordinary colour can't hold
        #expect(Self.apart(got, Self.filmed) <= 0.012, "\(name) at \(t) s: \(Self.show(got)); filmed \(Self.show(Self.filmed))")
      }
    }
    // cut, cropped to its bright right-hand half and played at twice the speed: still as filmed
    let cut = try HDRFootageTests.doc(pieces: [["clip": "c", "in": 0.0, "out": 0.6, "pushIn": 0.0], ["clip": "c", "in": 1.0, "out": 2.0, "speed": 2.0, "pushIn": 0.0, "crop": ["x": 160, "y": 45, "w": 160, "h": 90]]])
    let cutFile = root.appendingPathComponent("cut.mp4")
    try await Self.saved(cut, media: media, hdr: true, to: cutFile)
    #expect(Self.apart(try await Self.patches(cutFile, at: 0.3), Self.filmed) <= 0.012)
    let cropped = try await Self.patches(cutFile, at: 0.8)
    // (the crop's top half is the greys 0.625 to 1, each now two patches wide; its bottom half is their lower edge)
    for (i, want) in [(0, 0.625), (2, 0.75), (4, 0.875), (6, 1.0)] {
      #expect(abs(cropped[i][0] - want) <= 0.012 && abs(cropped[i + 1][0] - want) <= 0.012, "cropped, patch \(i): \(cropped[i]) for \(want)")
    }
  }

  /// Several chunks, on two workers: an HDR clip long enough to be cut in two, then an ordinary clip, whose chunk shows
  /// no HDR footage at all and still has to be the same kind of file to join the others.
  @Test func anHDRSaveInSeveralChunksJoinsIntoOneHDRFile() async throws {
    let root = try HDRFootageTests.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let hdr = root.appendingPathComponent("hdr.mov"), sdr = root.appendingPathComponent("sdr.mov")
    try await HDRClip.write(hdr, seconds: 4)
    try await HDRClip.write(sdr, seconds: 2, kind: .sdr)
    let media = ["c": hdr, "s": sdr]
    let d = try HDRFootageTests.doc(pieces: [["clip": "c", "in": 0.0, "out": 4.0, "pushIn": 0.0], ["clip": "s", "in": 0.0, "out": 2.0, "pushIn": 0.0]])
    let file = root.appendingPathComponent("out.mp4"), whole = root.appendingPathComponent("whole.mp4")
    let report = try await ChunkedRender.render(d, media: media, to: file, chunkDir: root.appendingPathComponent("chunks"), hdr: true, workers: 2)
    #expect(report.chunks >= 3 && report.rendered == report.chunks, "\(report.chunks) chunks, \(report.rendered) rendered")
    let tags = try await HDRClip.tags(file)
    #expect(tags.hdr && tags.bits == 10 && tags.transfer == "ITU_R_2100_HLG", "the joined file: \(tags)")
    let length = try await AVURLAsset(url: file).load(.duration).seconds
    #expect(abs(length - 6) < 0.05, "the joined file is \(length) s long")
    // the HDR clip as filmed in its first chunk, past the chunks' joint, and just before the cut
    for t in [0.5, 2.9, 3.1, 3.9] {
      let got = try await Self.patches(file, at: t)
      #expect(Self.apart(got, Self.filmed) <= 0.012, "in chunks, at \(t) s: \(Self.show(got))")
    }
    // the ordinary clip's chunk: the picture the whole render gives, no brighter than ordinary white
    try await Self.saved(d, media: media, hdr: true, to: whole)
    let inChunks = try await Self.patches(file, at: 5), inOne = try await Self.patches(whole, at: 5)
    #expect(Self.apart(inChunks, inOne) <= 0.012 && inChunks.flatMap { $0 }.max()! <= 0.76, "the ordinary clip in chunks \(Self.show(inChunks)); whole \(Self.show(inOne))")
  }

  @Test func ordinaryThingsSitAtOrdinaryWhiteInAnHDRSave() async throws {
    let root = try HDRFootageTests.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let hdr = root.appendingPathComponent("hdr.mov"), sdr = root.appendingPathComponent("sdr.mov")
    try await HDRClip.write(hdr, seconds: 1)
    try await HDRClip.write(sdr, seconds: 1, kind: .sdr)
    var media = try Self.photos(root)
    media["c"] = hdr; media["s"] = sdr
    // an HDR clip with a white sticker over its right-hand patches, then an ordinary clip
    let sticker: [String: Any] = ["image": "white", "x": 0.78, "y": 0.5, "size": 0.4, "from": 0.0, "to": 1.0]
    let d = try HDRFootageTests.doc(["overlays": [sticker]], pieces: [["clip": "c", "in": 0.0, "out": 1.0, "pushIn": 0.0], ["clip": "s", "in": 0.0, "out": 1.0, "pushIn": 0.0]])
    let asHDR = root.appendingPathComponent("hdr.mp4"), ordinary = root.appendingPathComponent("ordinary.mp4")
    try await Self.saved(d, media: media, hdr: true, to: asHDR)
    try await Self.saved(d, media: media, hdr: false, to: ordinary)
    #expect(try await HDRClip.tags(asHDR).hdr)
    let first = try await Self.patches(asHDR, at: 0.5)
    // the white sticker is at reference white, with the footage beside it as filmed and nothing of it changed
    for i in [5, 6, 7, 13, 14, 15] { #expect(first[i].allSatisfy { abs($0 - 0.75) <= 0.012 }, "a white sticker in an HDR save should be HLG's reference white: \(first[i])") }
    for i in [0, 1, 2, 3, 8, 9, 10, 11] { #expect(zip(first[i], Self.filmed[i]).allSatisfy { abs($0 - $1) <= 0.012 }, "beside the sticker, patch \(i): \(first[i])") }
    // the ordinary clip gives the same light as in an ordinary save (white at 1), its white no brighter than the sticker
    let inHDR = try await Self.light(asHDR, at: 1.5), inOrdinary = try await Self.patches(ordinary, at: 1.5)
    let asStored = { (v: [[Double]]) in v.map { $0.map { Double(FadeRenderTests.stored($0)) } } }
    #expect(Self.apart(asStored(inHDR), asStored(inOrdinary)) <= 4, "an ordinary clip in an HDR save \(Self.show(asStored(inHDR))); in an ordinary save \(Self.show(asStored(inOrdinary)))")
    #expect(inHDR.flatMap { $0 }.max()! <= 1.03, "an ordinary clip went brighter than ordinary white: \(Self.show(inHDR))")
  }

  @Test func anEditWithNoHDRFootageIsSavedAsItAlwaysWas() async throws {
    let root = try HDRFootageTests.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let sdr = root.appendingPathComponent("sdr.mov"), hdr = root.appendingPathComponent("hdr.mov")
    try await HDRClip.write(sdr, seconds: 2, kind: .sdr)
    try await HDRClip.write(hdr, seconds: 2)
    var media = try Self.photos(root)
    media["c"] = sdr; media["unused"] = hdr                    // (an HDR clip in the video's files that the edit doesn't show)
    let d = try HDRFootageTests.doc(["overlays": [["image": "white", "x": 0.5, "y": 0.5, "size": 0.2, "from": 0.0, "to": 2.0, "opacity": 0.5]]])
    #expect(await Renderer.showsHDRFootage(d, media: media) == false)
    let asked = root.appendingPathComponent("asked.mp4"), plain = root.appendingPathComponent("plain.mp4")
    try await Self.saved(d, media: media, hdr: true, to: asked)
    try await Self.saved(d, media: media, hdr: false, to: plain)
    let tags = try await HDRClip.tags(asked)
    #expect(!tags.hdr && tags.bits == 8 && tags.transfer == "ITU_R_709_2", "with no HDR footage the file is an ordinary one: \(tags)")
    let a = try await HDRFootageTests.stored(asked, at: 1), b = try await HDRFootageTests.stored(plain, at: 1)
    #expect(zip(a, b).allSatisfy { p, q in zip(p, q).allSatisfy { abs($0 - $1) <= 1 } }, "asked for HDR, an ordinary edit's file should be the one it always was: \(a) against \(b)")
    // and its chunks are the ones it has: nothing renders again when the switch goes on, or off
    let chunks = root.appendingPathComponent("chunks")
    let once = try await ChunkedRender.render(d, media: media, to: root.appendingPathComponent("c1.mp4"), chunkDir: chunks, workers: 1)
    let again = try await ChunkedRender.render(d, media: media, to: root.appendingPathComponent("c2.mp4"), chunkDir: chunks, hdr: true, workers: 1)
    #expect(once.rendered == once.chunks && again.rendered == 0 && again.reused == once.chunks, "\(once.rendered) of \(once.chunks) first, then \(again.rendered) rendered and \(again.reused) kept")
    // a see-through file is never HDR
    var o = RenderOptions(); o.hdr = true; o.alpha = true
    #expect(await Renderer(try HDRFootageTests.doc(), media: ["c": hdr]).savesHDR(o) == false)
    // an HDR clip the edit names but doesn't draw doesn't make it an HDR save: an overlay with no length, and a freeze
    // whose still is a file of its own
    let named = try HDRFootageTests.doc(["clipOverlays": [["clip": "unused", "in": 0.0, "out": 0.0, "from": 0.0, "x": 0.5, "y": 0.5, "size": 0.5]],
                                         "freezes": [["still": ["clip": "unused", "t": 0.5, "file": media["white"]!.path], "from": 0.5, "to": 1.0, "highlights": []]]])
    let namedShows = await Renderer.showsHDRFootage(named, media: media)
    #expect(named.clipOverlays.first?.valid == false && !namedShows)
    // how HDR footage is read is in an edit's chunk keys only where it may read some: a clip it shows, a video whose
    // first frame is a background, a freeze's clip (read if its still's file can't be); never an edit of ordinary
    // footage with an HDR clip among the video's files, or an overlay of no length
    let reads = await Renderer(try HDRFootageTests.doc(), media: ["c": hdr]).readsHDR()
    let ground = await Renderer(try HDRFootageTests.doc(pieces: [["clip": "c", "in": 0.0, "out": 2.0, "pushIn": 0.0, "ground": ["image": "unused"]]]), media: media).readsHDR()
    let cutoutPhoto = await Renderer(try HDRFootageTests.doc(pieces: [["clip": "c", "in": 0.0, "out": 2.0, "pushIn": 0.0, "background": ["image": "unused"]]]), media: media).readsHDR()
    let unshown = try HDRFootageTests.doc(["clipOverlays": [["clip": "unused", "in": 0.0, "out": 0.0, "from": 0.0, "x": 0.5, "y": 0.5, "size": 0.5]]])
    let plainReads = await Renderer(d, media: media).readsHDR(), unshownReads = await Renderer(unshown, media: media).readsHDR()
    let frozenReads = await Renderer(named, media: media).readsHDR()
    #expect(reads && ground && cutoutPhoto && frozenReads && !plainReads && !unshownReads,
            "reads HDR: shown \(reads), a background \(ground), a cutout photo \(cutoutPhoto), a freeze's clip \(frozenReads), ordinary \(plainReads), an overlay of no length \(unshownReads)")
  }

  /// The timeline's Freeze: its still is a photo piece (a JPEG of the frame, ordinary colour), marked with the clip and
  /// moment it was frozen from. An HDR save draws it from the clip's HDR frame there, so a frozen highlight is as
  /// bright as the footage either side of it; a still with no mark, or whose piece shows another picture now, is the
  /// photo, and an ordinary save is as it was.
  @Test func aFreezesStillKeepsWhatsBrighterThanWhite() async throws {
    let root = try HDRFootageTests.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let clip = root.appendingPathComponent("hdr.mov"), still = root.appendingPathComponent("freeze-1.jpg")
    try await HDRClip.write(clip, seconds: 2)
    let frame = try #require(await Frames.freezeStill(clip, at: 0.5, rotate: 0))
    try frame.jpeg.write(to: still)
    let media = ["c": clip, "freeze-1": still]
    func doc(frozen: [String: Any]?) throws -> EditDocument {
      var held: [String: Any] = ["clip": "freeze-1", "in": 0.0, "out": 1.0, "pushIn": 0.0]
      if let frozen { held["frozen"] = frozen }
      return try HDRFootageTests.doc(pieces: [["clip": "c", "in": 0.0, "out": 0.5, "pushIn": 0.0], held, ["clip": "c", "in": 0.5, "out": 1.5, "pushIn": 0.0]])
    }
    let mark: [String: Any] = ["clip": "c", "t": 0.5, "still": "freeze-1"]
    func savedPatches(_ d: EditDocument, hdr: Bool, _ name: String) async throws -> [[Double]] {
      let file = root.appendingPathComponent(name + ".mp4")
      try await Self.saved(d, media: media, hdr: hdr, to: file)
      return try await Self.patches(file, at: 1.0)                         // (the still: 0.5 to 1.5 s)
    }
    let frozen = try await savedPatches(try doc(frozen: mark), hdr: true, "frozen")
    #expect(Self.apart(frozen, Self.filmed) <= 0.015, "a Freeze's still in an HDR save: \(Self.show(Array(frozen[0..<8])))")
    let footage = try await Self.patches(root.appendingPathComponent("frozen.mp4"), at: 1.8)
    #expect(Self.apart(frozen, footage) <= 0.015, "the same as the footage after it: \(Self.show(Array(footage[0..<8])))")
    // no mark, or the piece now showing another picture: the photo, which stops at white
    let photo = try await savedPatches(try doc(frozen: nil), hdr: true, "photo")
    #expect(photo[7][0] < 0.8 && photo[6][0] < 0.8, "the photo stops at white: \(Self.show(Array(photo[0..<8])))")
    let other = try await savedPatches(try doc(frozen: ["clip": "c", "t": 0.5, "still": "freeze-2"]), hdr: true, "other")
    #expect(Self.apart(other, photo) <= 0.01, "a piece showing another picture than the one frozen: its own")
    // the clip turned since it was frozen (its frame is another shape now than the photo): the photo, not a squashed frame
    var turnedSince = try doc(frozen: mark); turnedSince.clips["c"] = .init(rotate: 90)
    let since = try await savedPatches(turnedSince, hdr: true, "turned-since")
    #expect(since[7][0] < 0.8, "frozen from a clip turned since: the photo: \(Self.show(Array(since[0..<8])))")
    // a mark that's not what it should be never stops the edit opening
    let odd = try JSONDecoder().decode(EditDocument.self, from: Data(#"{"pieces":[{"clip":"freeze-1","in":0,"out":1,"frozen":{"clip":3}}]}"#.utf8))
    #expect(odd.pieces.first?.frozen?.still == "", "an odd mark matches no still")
    // an ordinary save: the photo, mark or not
    let plain = try await savedPatches(try doc(frozen: mark), hdr: false, "plain"), plainPhoto = try await savedPatches(try doc(frozen: nil), hdr: false, "plain-photo")
    #expect(Self.apart(plain, plainPhoto) <= 0.003, "an ordinary save is as it was: \(Self.show(Array(plain[0..<8]))) for \(Self.show(Array(plainPhoto[0..<8])))")
    // a turned clip (filmed upright, stored on its side): the still is the way up its footage is
    let turned = root.appendingPathComponent("turned.mov"), turnedStill = root.appendingPathComponent("freeze-t.jpg")
    try await HDRClip.write(turned, seconds: 2, turned: true)
    let turnedFrame = try #require(await Frames.freezeStill(turned, at: 0.5, rotate: 0))
    try turnedFrame.jpeg.write(to: turnedStill)
    // (frozen as the timeline does it: TimelineCut.freeze, which gives the still its crop and its mark)
    let base: [String: Any] = ["format": ["width": HDRClip.width, "height": HDRClip.height, "fps": 30], "pieces": [["clip": "t", "in": 0.0, "out": 1.5, "pushIn": 0.0]]]
    var cut = TimelineCut(edit: base, sourceLength: ["t": 2])
    let at = cut.freeze(0, at: 0.5, still: "freeze-t", upright: turnedFrame.upright, frame: CGSize(width: HDRClip.width, height: HDRClip.height), length: 1)
    #expect(at == 1)
    let turnedDoc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: cut.apply(to: base)))
    #expect(turnedDoc.pieces.map(\.clip) == ["t", "freeze-t", "t"] && turnedDoc.pieces[1].frozen?.clip == "t")
    let turnedFile = root.appendingPathComponent("turned.mp4")
    try await Self.saved(turnedDoc, media: ["t": turned, "freeze-t": turnedStill], hdr: true, to: turnedFile)
    let stillTurned = try await Self.patches(turnedFile, at: 1.0), footageTurned = try await Self.patches(turnedFile, at: 1.8)
    #expect(Self.apart(stillTurned, footageTurned) <= 0.015, "a turned clip's still: \(Self.show(stillTurned)); its footage: \(Self.show(footageTurned))")
  }

  /// A Freeze's still lifted onto the overlay lane (Overlay) keeps its mark: an HDR save draws it from the
  /// clip's HDR frame there, as on the main track, whole and in chunks; with no mark, or a mark for another still, it's
  /// the photo; an ordinary save is as it was. A chunk's key and sources hold where it was frozen from.
  @Test func aFreezesStillOnTheOverlayLaneKeepsWhatsBrighterThanWhite() async throws {
    let root = try HDRFootageTests.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let clip = root.appendingPathComponent("hdr.mov"), still = root.appendingPathComponent("freeze-1.jpg")
    try await HDRClip.write(clip, seconds: 2)
    let frame = try #require(await Frames.freezeStill(clip, at: 0.5, rotate: 0))
    try frame.jpeg.write(to: still)
    var media = try Self.photos(root); media["c"] = clip; media["freeze-1"] = still
    // the HDR clip, a grey photo, the clip again; the still laid over the grey photo, the whole frame
    func doc(frozen: [String: Any]?) throws -> EditDocument {
      var o: [String: Any] = ["clip": "freeze-1", "in": 0.0, "out": 1.0, "from": 0.5, "x": 0.5, "y": 0.5, "size": 1.0]
      if let frozen { o["frozen"] = frozen }
      return try HDRFootageTests.doc(["clipOverlays": [o]], pieces: [["clip": "c", "in": 0.0, "out": 0.5, "pushIn": 0.0], ["clip": "grey", "in": 0.0, "out": 1.0, "pushIn": 0.0],
                                                                     ["clip": "c", "in": 0.5, "out": 1.5, "pushIn": 0.0]])
    }
    let mark: [String: Any] = ["clip": "c", "t": 0.5, "still": "freeze-1"]
    func savedPatches(_ d: EditDocument, hdr: Bool, _ name: String) async throws -> [[Double]] {
      let file = root.appendingPathComponent(name + ".mp4")
      try await Self.saved(d, media: media, hdr: hdr, to: file)
      return try await Self.patches(file, at: 1.0)                         // (the overlay: 0.5 to 1.5 s)
    }
    let frozen = try await savedPatches(try doc(frozen: mark), hdr: true, "frozen")
    #expect(Self.apart(frozen, Self.filmed) <= 0.015, "a Freeze's still on the lane in an HDR save: \(Self.show(Array(frozen[0..<8])))")
    let photo = try await savedPatches(try doc(frozen: nil), hdr: true, "photo")
    #expect(photo[7][0] < 0.8 && photo[6][0] < 0.8, "no mark: the photo, which stops at white: \(Self.show(Array(photo[0..<8])))")
    let other = try await savedPatches(try doc(frozen: ["clip": "c", "t": 0.5, "still": "freeze-2"]), hdr: true, "other")
    #expect(Self.apart(other, photo) <= 0.01, "a mark for another still: its own picture")
    let plain = try await savedPatches(try doc(frozen: mark), hdr: false, "plain"), plainPhoto = try await savedPatches(try doc(frozen: nil), hdr: false, "plain-photo")
    #expect(Self.apart(plain, plainPhoto) <= 0.003, "an ordinary save is as it was: \(Self.show(Array(plain[0..<8]))) for \(Self.show(Array(plainPhoto[0..<8])))")
    // in chunks, the same
    let d = try doc(frozen: mark), chunked = root.appendingPathComponent("chunked.mp4")
    _ = try await ChunkedRender.render(d, media: media, to: chunked, chunkDir: root.appendingPathComponent("chunks"), hdr: true, workers: 2)
    let inChunks = try await Self.patches(chunked, at: 1.0)
    #expect(Self.apart(inChunks, Self.filmed) <= 0.015, "in chunks: \(Self.show(Array(inChunks[0..<8])))")
    // a chunk's key and sources: where it was frozen from, only where the overlay shows and only with the mark
    // (photo pieces resolved into freezes, as a render does)
    let fps = Double(d.format.fps), at1 = Int(1.0 * fps)
    let none = try doc(frozen: nil).resolvingPhotos(media), r = d.resolvingPhotos(media)
    let key = ChunkedRender.descriptor(r, renderer: Renderer(r, media: media), frame: at1, graphicsKey: "")
    let plainKey = ChunkedRender.descriptor(none, renderer: Renderer(none, media: media), frame: at1, graphicsKey: "")
    #expect(key.contains("|frozen:c@0.5") && !plainKey.contains("frozen"), "\(key)")
    #expect(ChunkedRender.descriptor(r, renderer: Renderer(r, media: media), frame: Int(0.2 * fps), graphicsKey: "")
              == ChunkedRender.descriptor(none, renderer: Renderer(none, media: media), frame: Int(0.2 * fps), graphicsKey: ""), "before the overlay: the key it had")
    #expect(ChunkedRender.sourceDependencies(r, renderer: Renderer(r, media: media), at: 1.0).contains("c"))
    #expect(!ChunkedRender.sourceDependencies(none, renderer: Renderer(none, media: media), at: 1.0).contains("c"))
  }

  @Test func anHDRSaveAndAnOrdinaryOneNeverShareAChunk() async throws {
    let root = try HDRFootageTests.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let clip = root.appendingPathComponent("hdr.mov")
    try await HDRClip.write(clip, seconds: 2)
    let d = try HDRFootageTests.doc(), media = ["c": clip], chunks = root.appendingPathComponent("chunks")
    #expect(await Renderer.showsHDRFootage(d, media: media))
    func save(_ name: String, hdr: Bool) async throws -> (ChunkedReport, Bool) {
      let file = root.appendingPathComponent(name + ".mp4")
      let report = try await ChunkedRender.render(d, media: media, to: file, chunkDir: chunks, hdr: hdr, workers: 1)
      return (report, try await HDRClip.tags(file).hdr)
    }
    let ordinary = try await save("a", hdr: false), inHDR = try await save("b", hdr: true)
    #expect(!ordinary.1 && inHDR.1)
    #expect(ordinary.0.rendered == ordinary.0.chunks && inHDR.0.rendered == inHDR.0.chunks && inHDR.0.reused == 0, "the HDR save drew \(inHDR.0.rendered) of \(inHDR.0.chunks) chunks and kept \(inHDR.0.reused)")
    // each kind keeps its own: saving either again draws nothing
    let ordinaryAgain = try await save("c", hdr: false), hdrAgain = try await save("d", hdr: true)
    #expect(ordinaryAgain.0.rendered == 0 && hdrAgain.0.rendered == 0 && !ordinaryAgain.1 && hdrAgain.1)
  }

  @Test func singleFramesStayOrdinaryColourAfterAnHDRSave() async throws {
    let root = try HDRFootageTests.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let clip = root.appendingPathComponent("hdr.mov")
    try await HDRClip.write(clip, seconds: 2)
    let d = try HDRFootageTests.doc(["freezes": [["still": ["clip": "c", "t": 0.5], "from": 1.2, "to": 1.8, "highlights": []]]]), media = ["c": clip]
    let fresh = HDRFootageTests.patches(try await Renderer(d, media: media).frame(at: 0.5, scale: 1))
    let r = Renderer(d, media: media)
    var o = RenderOptions(); o.audio = false; o.hdr = true
    let file = root.appendingPathComponent("out.mp4")
    _ = try await r.render(to: file, options: o)
    // the same renderer, still set for the HDR save: a still (the graphics page's, a freeze's label reading) is what
    // it always is, tone-mapped and 8-bit; then a frame, which sets it back to ordinary reading, and a still again
    #expect(r.savingHDR)
    let during = HDRFootageTests.patches(try await r.stillFrame(clip: "c", t: 0.5))
    #expect(zip(during, fresh).allSatisfy { p, q in zip(p, q).allSatisfy { abs($0 - $1) <= 1 } }, "a still from a renderer set for HDR \(during); an ordinary one \(fresh)")
    let after = HDRFootageTests.patches(try await r.frame(at: 0.5, scale: 1))
    #expect(after == fresh && !r.savingHDR, "a frame after an HDR save \(after); from a renderer that never saved HDR \(fresh)")
    let still = HDRFootageTests.patches(try await r.stillFrame(clip: "c", t: 0.5))
    #expect(zip(still, fresh).allSatisfy { p, q in zip(p, q).allSatisfy { abs($0 - $1) <= 1 } }, "a still after an HDR save \(still)")
    // and the freeze in the saved file kept what's brighter than white (its still is read as the footage is)
    let frozen = try await Self.frame(file, at: 1.5)
    var px = [Float](repeating: 0, count: HDRClip.width * HDRClip.height * 4)
    PictureColor.context.render(frozen, toBitmap: &px, rowBytes: HDRClip.width * 16, bounds: CGRect(x: 0, y: 0, width: HDRClip.width, height: HDRClip.height), format: .RGBAf, colorSpace: Self.hlg)
    var brightest: Float = 0                               // (red, green and blue: the fourth value is the frame's opacity)
    for i in stride(from: 0, to: px.count, by: 4) { brightest = max(brightest, px[i], px[i + 1], px[i + 2]) }
    #expect(brightest > 0.95, "the freeze's brightest highlight is \(brightest) of HLG's 1")
    // (the same freeze in an ordinary save tops out at white, so the test can tell)
  }

  /// A saved file's whole frame at `t` as light (ordinary white 1, as Core Image composites), top row first: [r, g, b].
  static func wholeLight(_ file: URL, at t: Double) async throws -> [[Float]] {
    let image = try await frame(file, at: t)
    let w = Int(image.extent.width), h = Int(image.extent.height)
    var px = [Float](repeating: 0, count: w * h * 4)
    PictureColor.context.render(image, toBitmap: &px, rowBytes: w * 16, bounds: image.extent, format: .RGBAf, colorSpace: PictureColor.working)
    return (0..<(w * h)).map { i in Array(px[i * 4..<i * 4 + 3]) }
  }

  /// A text's glow in an HDR save: drawn brighter than white, so it lights bright footage as it lights an ordinary save,
  /// in its own colour; the letters stay at ordinary white; an ordinary save draws it as before.
  @Test func aTextsGlowIsBrighterThanWhiteInAnHDRSave() async throws {
    let root = try HDRFootageTests.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let clip = root.appendingPathComponent("hdr.mov")
    try await HDRClip.write(clip, seconds: 1)
    let piece: [String: Any] = ["clip": "c", "in": 0.0, "out": 1.0, "pushIn": 0.0]
    // (over the clip's dark patches, at the top left: a glow lights footage darker than itself)
    func text(_ look: [String: Any]) -> [String: Any] { ["lines": ["GLOW"], "size": 30, "top": 25, "align": "left", "from": 0.0, "to": 1.0, "look": look] }
    func saved(_ texts: [[String: Any]], hdr: Bool) async throws -> [[Float]] {
      let file = root.appendingPathComponent("\(UUID().uuidString).mp4")
      try await Self.saved(try HDRFootageTests.doc(["texts": texts], pieces: [piece]), media: ["c": clip], hdr: hdr, to: file)
      return try await Self.wholeLight(file, at: 0.5)
    }
    func luma(_ p: [Float]) -> Float { 0.2126 * p[0] + 0.7152 * p[1] + 0.0722 * p[2] }
    let plain = try await saved([], hdr: false), bare = try await saved([text(["fill": "#ffffff"])], hdr: false)
    let bareHDR = try await saved([text(["fill": "#ffffff"])], hdr: true)
    // where the letters are (from the ordinary saves: the same pixels in both), and round them, past their soft edge
    let w = HDRClip.width, h = HDRClip.height
    let letters = Set(plain.indices.filter { i in (0..<3).contains { abs(bare[i][$0] - plain[i][$0]) > 0.05 } })
    let near = Set(letters.flatMap { i in (-3...3).flatMap { dy in (-3...3).map { dx in (i / w + dy) * w + i % w + dx } } }.filter { $0 >= 0 && $0 < w * h })
    #expect(letters.count > 600, "the letters: \(letters.count) px")
    let middle = letters.filter { i in (-2...2).allSatisfy { d in letters.contains(i + d) && letters.contains(i + d * w) } }
    for (name, look) in [("soft", ["fill": "#ffffff", "glow": 0.43, "glowColor": "#bf5af2"]), ("rayed", ["fill": "#ffffff", "glow": 0.43, "glowColor": "#bf5af2", "glowStyle": "rays"])] {
      let ordinary = try await saved([text(look)], hdr: false), inHDR = try await saved([text(look)], hdr: true)
      // the glow: what it changes in the ordinary save, off the letters
      // (in the patches round the words, the top row's first three: footage under a quarter of white)
      let glow = plain.indices.filter { i in i / w < h / 2 - 4 && i % w < 3 * HDRClip.patch - 4 && !near.contains(i)
        && (0..<3).contains { abs(ordinary[i][$0] - bare[i][$0]) > 0.03 } }
      #expect(glow.count > 1000, "\(name): the glow covers \(glow.count) px")
      // in the ordinary save, at its own colour: never past white
      let ordinaryMost = glow.map { ordinary[$0].max()! }.max() ?? 9
      #expect(ordinaryMost <= 1.02, "\(name): the ordinary save's glow at most \(ordinaryMost) of white")
      // in the HDR save, past white where it's strong, purple (blue and red over green), not a white blob
      // (purple's blue, the glow's brightest channel: 2.5 times the ordinary save's where it's strongest, 1.6 measured)
      let lit = glow.filter { inHDR[$0][2] > 1.1 }
      let most = glow.map { inHDR[$0][2] }.max() ?? 0, ordinaryBlue = glow.map { ordinary[$0][2] }.max() ?? 9
      #expect(lit.count >= 10 && most > 1.3 && most > 1.8 * ordinaryBlue, "\(name): \(lit.count) of \(glow.count) glow px past white in the HDR save, its blue at most \(most) (\(ordinaryBlue) in the ordinary save)")
      #expect(lit.allSatisfy { inHDR[$0][2] > 2 * inHDR[$0][1] && inHDR[$0][0] > 1.5 * inHDR[$0][1] }, "\(name): the glow keeps its colour past white")
      #expect(most <= 4.95, "\(name): under HLG's peak")
      // it lights the picture round the words more than at its own colour (the ordinary save's light, over the HDR picture)
      let gain = glow.map { luma(inHDR[$0]) - luma(bareHDR[$0]) }.reduce(0, +) / Float(glow.count)
      let ownGain = glow.map { luma(ordinary[$0]) - luma(bare[$0]) }.reduce(0, +) / Float(glow.count)
      #expect(gain > 1.5 * ownGain, "\(name): the glow adds \(gain) of white round the words in HDR, \(ownGain) in an ordinary save")
      // the letters' middles at ordinary white in both
      let whites = middle.map { luma(inHDR[$0]) }.sorted()
      #expect(!whites.isEmpty && abs(whites[whites.count / 2] - 1) < 0.04, "\(name): the letters in the HDR save at \(whites.isEmpty ? 0 : whites[whites.count / 2]) of white")
    }
  }

  @Test func aPQClipIsBroughtIntoAnHLGSave() async throws {
    let root = try HDRFootageTests.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let clip = root.appendingPathComponent("pq.mov"), file = root.appendingPathComponent("out.mp4")
    try await HDRClip.write(clip, seconds: 1, kind: .pq)
    let d = try JSONDecoder().decode(EditDocument.self, from: Data(HDRFootageTests.plain.replacingOccurrences(of: #""out":2"#, with: #""out":1"#).utf8))
    try await Self.saved(d, media: ["c": clip], hdr: true, to: file)
    let tags = try await HDRClip.tags(file)
    #expect(tags.hdr && tags.transfer == "ITU_R_2100_HLG", "a PQ clip's HDR save is HLG too: \(tags)")
    let greys = try await Self.patches(file, at: 0.5)[0..<8].map { $0[0] }
    // PQ's 0.5 is about 90 nits (under reference white), its 0.625 about 320 and its 0.75 a thousand (HLG's peak)
    #expect(zip(greys, greys.dropFirst()).allSatisfy { $1 >= $0 - 0.005 } && greys[0] < 0.02, "the greys should rise: \(greys)")
    #expect(greys[3] > 0.5 && greys[3] < 0.75 && greys[4] > 0.75 && greys[5] > 0.95, "PQ's mid tones and highlights in HLG: \(greys)")
  }

  /// A see-through sticker, a faded clip, slow-mo and a cross-fade keep what's brighter than white.
  @Test func fadesLayersSlowMoAndCrossFadesKeepWhatsBrighterThanWhite() async throws {
    let root = try HDRFootageTests.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let clip = root.appendingPathComponent("hdr.mov")
    try await HDRClip.write(clip, seconds: 1)
    var media = try Self.photos(root)
    media["c"] = clip
    func saved(_ more: [String: Any] = [:], piece: [String: Any] = [:]) async throws -> [[Double]] {
      let file = root.appendingPathComponent("\(UUID().uuidString).mp4")
      var p: [String: Any] = ["clip": "c", "in": 0.0, "out": 1.0, "pushIn": 0.0]
      p.merge(piece) { $1 }
      try await Self.saved(try HDRFootageTests.doc(more, pieces: [p]), media: media, hdr: true, to: file)
      return try await Self.patches(file, at: 0.5)
    }
    let place: [String: Any] = ["x": 0.78, "y": 0.5, "size": 0.4, "from": 0.0, "to": 1.0]
    // a see-through white sticker over the brightest patches: between white and the highlight, and brighter than white
    let half = try await saved(["overlays": [place.merging(["image": "white", "opacity": 0.5]) { $1 }]])
    #expect(half[7][0] > 0.85 && half[7][0] < 0.95 && half[6][0] > 0.78 && half[6][0] < 0.86, "a half-strength white sticker on highlights: \(half[6]), \(half[7])")
    // all but clear, the highlight under it is as it was
    let faint = try await saved(["overlays": [place.merging(["image": "white", "opacity": 0.01]) { $1 }]])
    #expect(abs(faint[7][0] - 1) < 0.01 && abs(faint[6][0] - 0.875) < 0.01, "an all-but-clear sticker: \(faint[6]), \(faint[7])")
    // a clip faded to half over black: its highlights half as bright, still over white where they were far over
    let faded = try await saved(piece: ["opacity": 0.5])
    #expect(faded[7][0] > 0.85 && faded[7][0] < 0.92 && faded[5][0] < 0.7, "a half-faded clip: \(faded[5]), \(faded[7])")
    // slowed to half speed with Smooth slow-mo: the frames made in between keep their highlights as the footage's do,
    // Better quality's (the frame processor, handed HDR in HLG's encoding) as Faster process's (a blend)
    for way in ["flow", "blend"] {
      let slowed = root.appendingPathComponent("slow-\(way).mp4")
      try await Self.saved(try HDRFootageTests.doc(pieces: [["clip": "c", "in": 0.0, "out": 1.0, "speed": 0.5, "smooth": way, "pushIn": 0.0]]), media: media, hdr: true, to: slowed)
      for t in [0.5, 0.5 + 1.0 / 30, 0.5 + 2.0 / 30] {
        let got = try await Self.patches(slowed, at: t)
        #expect(Self.apart(got, Self.filmed) <= 0.015, "slowed (\(way)), at \(t) s: \(Self.show(Array(got[0..<8])))")
      }
    }
    // Reduce image noise, which takes noise out across frames with the frame processor too: as filmed
    let quiet = root.appendingPathComponent("denoised.mp4")
    try await Self.saved(try HDRFootageTests.doc(pieces: [["clip": "c", "in": 0.0, "out": 1.0, "pushIn": 0.0, "quality": ["denoise": 2]]]), media: media, hdr: true, to: quiet)
    for t in [0.3, 0.5] {
      let got = try await Self.patches(quiet, at: t)
      #expect(Self.apart(got, Self.filmed) <= 0.015, "Reduce image noise, at \(t) s: \(Self.show(Array(got[0..<8])))")
    }
    // a cross-fade from the HDR clip to itself darkened: half way, a highlight is between the two, still over white
    let fadeFile = root.appendingPathComponent("fade.mp4")
    try await Self.saved(try HDRFootageTests.doc(["transitions": [["at": 0.5, "kind": "fade", "dur": 0.4]]],
      pieces: [["clip": "c", "in": 0.0, "out": 0.5, "pushIn": 0.0], ["clip": "c", "in": 0.5, "out": 1.0, "pushIn": 0.0, "grade": ["exposure": -1.0]]]), media: media, hdr: true, to: fadeFile)
    let before = try await Self.patches(fadeFile, at: 0.25), mid = try await Self.patches(fadeFile, at: 0.5), after = try await Self.patches(fadeFile, at: 0.95)   // (the fade runs 0.3–0.7 s, centred on its cut)
    #expect(abs(before[7][0] - 1) < 0.012 && after[7][0] < before[7][0] - 0.05 && mid[7][0] < before[7][0] - 0.01 && mid[7][0] > after[7][0] + 0.01 && mid[7][0] > 0.78,
            "a cross-fade's highlight: \(before[7][0]) before, \(mid[7][0]) half way, \(after[7][0]) after")
  }

  /// Adjust's settings and filters, one at a time, on the HDR patches. Each leaves the highlights brighter than white
  /// and apart from each other. The second list are the tools that only know black to white (a tone curve, a colour
  /// table, grain, the colour fringe): they're given the picture up to white and the rest is carried through on top
  /// (HDRCarry).
  static let keepsHighlights: [(String, [String: Any])] = [
    ("exposure", ["exposure": 0.3]), ("contrast", ["contrast": 1.2]), ("saturation", ["saturation": 1.3]), ("temperature", ["temperature": 0.4]), ("tint", ["tint": 0.3]),
    ("fade", ["fade": 0.03]), ("a colour wash", ["tintColor": "#ff8800", "tintAmount": 0.3]), ("duotone", ["duotone": ["#101040", "#ffe0a0"]]), ("vignette", ["vignette": 0.5]),
    ("bloom", ["bloom": 0.5]), ("sharpen", ["sharpen": 0.5]), ("blur", ["blur": 4]), ("halation", ["halation": 0.5]), ("brilliance", ["brilliance": 0.5]),
    ("clarity", ["clarity": 0.5]), ("hue", ["hue": 0.3]), ("the Sepia filter", ["filter": "Sepia"]), ("the Mono filter", ["filter": "Mono"]),
  ]
  static let carriedThrough: [(String, [String: Any])] = [
    ("grain", ["grain": 0.3]), ("highlights", ["highlights": -0.5]), ("shadows", ["shadows": 0.5]), ("whites", ["whites": -0.3]), ("blacks", ["blacks": 0.3]),
    ("the colour fringe", ["chroma": 0.4]), ("HSL", ["hsl": ["red": [0.2, -0.3, 0.1]]]), ("curves", ["curves": ["luma": [0, 0, 0.5, 0.6, 1, 1]]]),
    ("the colour wheels", ["wheels": ["midtones": [0.2, 0.1, 0.1]]]), ("the Moody filter", ["filter": "Moody"]),
    ("an imported look", ["filter": "hdr-test-darker"]), ("Color match", ["smart": ["match": [1, 0.9, 0.9, 0.9, 0.02, 0.02, 0.02]]]),
    ("a colour wash at full strength", ["tintColor": "#ffd0a0", "tintAmount": 1.0]),
  ]
  /// Two looks from colour tables, as an imported .cube is: one a little darker, one black and white.
  static func registerLooks() throws {
    var darker = "LUT_3D_SIZE 2\n", grey = "LUT_3D_SIZE 2\n"
    for b in [0.0, 1.0] { for g in [0.0, 1.0] { for r in [0.0, 1.0] {
      darker += "\(r * 0.9) \(g * 0.9) \(b * 0.9)\n"
      let l = 0.2126 * r + 0.7152 * g + 0.0722 * b
      grey += "\(l) \(l) \(l)\n"
    } } }
    Looks.register("hdr-test-darker", try CubeLUT(text: darker))
    Looks.register("hdr-test-grey", try CubeLUT(text: grey))
  }
  /// The settings that change each pixel by its own colour alone (no blur, glow, grain or edge): what they do to an
  /// HDR picture's tones up to white has to be what they do to those tones in an ordinary picture.
  static let byColourAlone: [(String, [String: Any])] = [
    ("exposure down", ["exposure": -0.4]), ("contrast", ["contrast": 1.2]), ("saturation", ["saturation": 0.6]), ("fade", ["fade": 0.03]),
    ("highlights", ["highlights": -0.5]), ("shadows", ["shadows": 0.5]), ("whites", ["whites": -0.3]), ("blacks", ["blacks": 0.3]),
    ("HSL", ["hsl": ["red": [0.2, -0.3, 0.1]]]), ("curves", ["curves": ["luma": [0, 0, 0.5, 0.6, 1, 1]]]), ("curves, darker", ["curves": ["luma": [0, 0, 0.5, 0.4, 1, 0.9]]]),
    ("the colour wheels", ["wheels": ["midtones": [0.2, 0.1, 0.1]]]),
  ]

  @Test func adjustAndFiltersKeepWhatsBrighterThanWhite() async throws {
    let root = try HDRFootageTests.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let clip = root.appendingPathComponent("hdr.mov")
    try await HDRClip.write(clip, seconds: 1)
    func greens(_ grade: [String: Any]) async throws -> [Double] {
      let file = root.appendingPathComponent("\(UUID().uuidString).mp4")
      try await Self.saved(try HDRFootageTests.doc(pieces: [["clip": "c", "in": 0.0, "out": 1.0, "pushIn": 0.0, "grade": grade]]), media: ["c": clip], hdr: true, to: file)
      return try await Self.patches(file, at: 0.5)[0..<8].map { $0[1] }
    }
    try Self.registerLooks()
    for (name, grade) in Self.keepsHighlights + Self.carriedThrough {
      let g = try await greens(grade)
      #expect(g[7] > 0.88 && g[6] > 0.8 && g[7] > g[6] + 0.03, "\(name) should keep the highlights brighter than white: \(g)")
    }
    // a highlight goes where the tool took white. Under a black-and-white look a bright orange is a bright grey
    // (the same on every channel, still brighter than white), not an orange glow on a grey picture
    func patches(_ grade: [String: Any], _ more: [String: Any] = [:], piece: [String: Any] = [:]) async throws -> [[Double]] {
      let file = root.appendingPathComponent("\(UUID().uuidString).mp4")
      var p: [String: Any] = ["clip": "c", "in": 0.0, "out": 1.0, "pushIn": 0.0, "grade": grade]
      p.merge(piece) { $1 }
      try await Self.saved(try HDRFootageTests.doc(more, pieces: [p]), media: ["c": clip], hdr: true, to: file)
      return try await Self.patches(file, at: 0.5)
    }
    let grey = try await patches(["filter": "hdr-test-grey"])
    for i in [8, 12, 13, 14, 15] {
      #expect(grey[i].max()! - grey[i].min()! < 0.03, "a black-and-white look left colour in patch \(i): \(grey[i])")
    }
    #expect(grey[13][0] > 0.8 && grey[15][0] > 0.9 && grey[7][0] > 0.97, "under a black-and-white look the highlights should still be brighter than white: \(grey[13]), \(grey[15]), \(grey[7])")
    // curves that take white down to a dark grey take the highlights down with it: far under where they were
    let crushed = try await patches(["curves": ["luma": [0, 0, 1, 0.3]]])
    #expect(crushed[5][0] < 0.45 && crushed[7][0] < 0.75 && crushed[7][0] > crushed[5][0] + 0.15, "white pulled down to dark grey: white \(crushed[5][0]), the brightest \(crushed[7][0])")
    // a tool that changes nothing, on a clip faded to half over black: the same picture as with no tool at all (its
    // half-clear pixels are carried as the opaque ones are)
    let faded = try await patches([:], piece: ["opacity": 0.5]), fadedThroughATool = try await patches(["curves": ["luma": [0, 0, 0.5, 0.5001, 1, 1]]], piece: ["opacity": 0.5])
    #expect(Self.apart(faded, fadedThroughATool) <= 0.012, "a faded clip through a tool that changes nothing: \(Self.show(fadedThroughATool)); without it \(Self.show(faded))")
    // a mask with a grade (the mask is cut again over the look): the part showing keeps its highlights
    let masked = try await patches(["exposure": 0.1], ["background": "#000000"], piece: ["mask": ["kind": "horizontal"]])
    #expect(masked.map { $0[0] }.max()! > 0.9, "a mask with a grade: the brightest patch showing is \(masked.map { $0[0] }.max()!)")
  }

  @Test func adjustDoesToAnHDRPicturesOrdinaryTonesWhatItDoesToAnOrdinaryPicture() async throws {
    let root = try HDRFootageTests.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let clip = root.appendingPathComponent("hdr.mov")
    try await HDRClip.write(clip, seconds: 1)
    // the HDR clip's patches up to white as an ordinary picture: the same light, patch for patch (what's brighter, at
    // white), built in Core Image from plain colours, so it's a picture that never was HDR
    let plain = try await { () -> [[Double]] in
      let file = root.appendingPathComponent("plain.mp4")
      try await Self.saved(try HDRFootageTests.doc(pieces: [["clip": "c", "in": 0.0, "out": 1.0, "pushIn": 0.0]]), media: ["c": clip], hdr: true, to: file)
      return try await Self.light(file, at: 0.5)
    }()
    var picture = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: HDRClip.width, height: HDRClip.height))
    for (i, p) in HDRFootageTests.points.enumerated() {
      let v = plain[i].map { min(1, max(0, $0)) }
      let patch = CIImage(color: CIColor(red: v[0], green: v[1], blue: v[2], colorSpace: PictureColor.working)!)
        .cropped(to: CGRect(x: p.x - HDRClip.patch / 2, y: i < 8 ? HDRClip.height / 2 : 0, width: HDRClip.patch, height: HDRClip.height / 2))   // (Core Image's rows run up)
      picture = patch.composited(over: picture)
    }
    let ordinaryPicture = picture
    let renderer = Renderer(try HDRFootageTests.doc(), media: ["c": clip])
    #expect(!renderer.savingHDR)
    // the patches no brighter than white and inside ordinary colour: the greys up to reference white, and skin
    let ordinary = [0, 1, 2, 3, 4, 5, 11]
    let stored = { (v: [Double]) in v.map { 255 * pow(max(0, $0), 1 / 2.4) } }
    for (name, grade) in [("nothing", [String: Any]())] + Self.byColourAlone {
      let inHDR = root.appendingPathComponent("\(UUID().uuidString).mp4")
      try await Self.saved(try HDRFootageTests.doc(pieces: [["clip": "c", "in": 0.0, "out": 1.0, "pushIn": 0.0, "grade": grade]]), media: ["c": clip], hdr: true, to: inHDR)
      let a = try await Self.light(inHDR, at: 0.5)
      let g = try JSONDecoder().decode(EditDocument.Grade.self, from: JSONSerialization.data(withJSONObject: grade))
      let graded = renderer.graded(ordinaryPicture, g, scale: 1)
      for i in ordinary {
        let p = HDRFootageTests.points[i]
        var px = [Float](repeating: 0, count: 4)
        PictureColor.context.render(graded, toBitmap: &px, rowBytes: 16, bounds: CGRect(x: p.x, y: HDRClip.height - 1 - p.y, width: 1, height: 1), format: .RGBAf, colorSpace: PictureColor.working)
        let b = px[0..<3].map(Double.init)
        #expect(zip(stored(a[i]), stored(b)).allSatisfy { abs($0 - $1) <= 5 }, "\(name), patch \(i): on the HDR clip \(stored(a[i]).map { Int($0) }), on the same tones in an ordinary picture \(stored(b).map { Int($0) })")
      }
    }
  }

  /// How much of a saved HDR frame is brighter than white (the patches: 37.6 % as filmed), its brightest value, and
  /// whether anything in it isn't a number.
  static func highlights(_ file: URL, at t: Double) async throws -> (share: Double, brightest: Double, broken: Bool) {
    let image = try await frame(file, at: t)
    var px = [Float](repeating: 0, count: HDRClip.width * HDRClip.height * 4)
    PictureColor.context.render(image, toBitmap: &px, rowBytes: HDRClip.width * 16, bounds: CGRect(x: 0, y: 0, width: HDRClip.width, height: HDRClip.height), format: .RGBAf, colorSpace: hlg)
    var over = 0, brightest: Float = 0, broken = false
    for i in stride(from: 0, to: px.count, by: 4) {
      let m = max(px[i], px[i + 1], px[i + 2])
      if m.isNaN { broken = true; continue }
      brightest = max(brightest, m)
      if m > 0.78 { over += 1 }
    }
    return (Double(over) / Double(px.count / 4), Double(brightest), broken)
  }
  static let effects = ["flash", "leak", "shake", "blur", "rgb", "strobe", "bw", "tint", "grain", "letterbox", "bars", "prism", "vhs", "glow", "frame", "ribbed", "glass",
                        "iridescent", "zoomBlur", "halftone", "kaleido"]
  static let transitions = ["fade", "slide", "push", "whip", "wipe", "iris", "scale", "flash", "dip", "blur", "zoomIn", "zoomOut", "spin", "glitch", "prism", "leak", "sweep",
                            "sweepHatch", "sweepThrough", "sweepHatchThrough", "mosaic", "dust", "flip", "tear", "bubbles", "flash-through-white", "light-leak", "whip-pan",
                            "cinematic-zoom", "chromatic-split", "glitch-blend", "sdf-iris", "domain-warp", "kaleido", "swirl", "paperSweep",
                            "pageTurn", "blink", "shutter", "glow", "flashback", "electricFlip"]

  /// Every effect, over the HDR patches: the frame still has its highlights (the light leak, the colour split, the tint,
  /// grain, the prism, VHS, the sheen, the halftone and the kaleidoscope among them).
  @Test func everyEffectKeepsWhatsBrighterThanWhite() async throws {
    let root = try HDRFootageTests.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let clip = root.appendingPathComponent("hdr.mov")
    try await HDRClip.write(clip, seconds: 1)
    for kind in Self.effects {
      let file = root.appendingPathComponent("\(UUID().uuidString).mp4")
      var effect: [String: Any] = ["kind": kind, "from": 0.0, "to": 1.0]
      if kind == "glass" { effect["box"] = ["x": 170, "y": 20, "w": 140, "h": 140] }        // (a panel over the bright patches)
      try await Self.saved(try HDRFootageTests.doc(["effects": [effect]], pieces: [["clip": "c", "in": 0.0, "out": 1.0, "pushIn": 0.0]]), media: ["c": clip], hdr: true, to: file)
      let h = try await Self.highlights(file, at: 0.5)
      // (the kaleidoscope's mirrors don't all show the brightest patch: 16 % and 0.87 measured)
      #expect(!h.broken && h.share > (kind == "kaleido" ? 0.1 : 0.2) && h.brightest > (kind == "kaleido" ? 0.82 : 0.9), "the \(kind) effect: \(Int(h.share * 100)) % of the frame brighter than white, the brightest \(h.brightest)")
    }
  }

  /// Every transition, between two pieces of the HDR patches, part of the way through.
  @Test func everyTransitionKeepsWhatsBrighterThanWhite() async throws {
    let root = try HDRFootageTests.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let clip = root.appendingPathComponent("hdr.mov")
    try await HDRClip.write(clip, seconds: 1)
    for kind in Self.transitions {
      let file = root.appendingPathComponent("\(UUID().uuidString).mp4")
      try await Self.saved(try HDRFootageTests.doc(["transitions": [["at": 0.5, "kind": kind, "dur": 0.4]]],
        pieces: [["clip": "c", "in": 0.0, "out": 0.5, "pushIn": 0.0], ["clip": "c", "in": 0.5, "out": 1.0, "pushIn": 0.0]]), media: ["c": clip], hdr: true, to: file)
      // (0.6 s: inside the transition whichever way its kind sits on the cut, across it from 0.3 to 0.7 or after it from 0.5)
      let h = try await Self.highlights(file, at: 0.6)
      // Half way, a dip and a sweep that goes right across cover the frame, and a slide has most of the picture off
      // it: nothing to measure there but that the frame is sound. A flash, a flash through white and a light leak
      // wash the frame with light: the highlights are held a little over white while they pass (0.88, 0.80 and 0.83
      // measured) and are back as filmed after.
      // (the shutter's lens barrel covers all but the middle of the frame there, as a dip covers it all)
      if ["dip", "sweepThrough", "sweepHatchThrough", "shutter"].contains(kind) { #expect(!h.broken, "the \(kind) transition"); continue }
      let least = ["flash", "flash-through-white", "light-leak"].contains(kind) ? 0.78 : 0.9
      #expect(!h.broken && h.share > (kind == "slide" ? 0.02 : 0.12) && h.brightest > least, "the \(kind) transition: \(Int(h.share * 100)) % of the frame brighter than white, the brightest \(h.brightest)")
    }
  }

  /// The rest of what an edit can do to a clip, each on the HDR patches: a mask, Remove BG (on a colour and on its own
  /// blurred picture), cards, a glass card, a cutaway, a speaker frame, a crop over a blurred ground, texts, motion
  /// blur, a tilt, keyframes, an In animation, a green screen, sharpening. Each leaves the frame its highlights.
  @Test func masksCardsGroundsTextsAndTheRestKeepWhatsBrighterThanWhite() async throws {
    let root = try HDRFootageTests.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let clip = root.appendingPathComponent("hdr.mov")
    try await HDRClip.write(clip, seconds: 1)
    var media = try Self.photos(root)
    media["c"] = clip
    let clips = media
    let piece: [String: Any] = ["clip": "c", "in": 0.0, "out": 1.0, "pushIn": 0.0]
    let card: [String: Any] = ["clip": "c", "srcIn": 0.0, "from": 0.0, "to": 1.0, "box": ["x": 40, "y": 20, "w": 240, "h": 135], "radius": 0, "enter": ["kind": "cut"], "exit": ["kind": "cut"]]
    // (what it is, what's in the edit, what's on the piece, the least of the frame that should stay brighter than white)
    let cases: [(String, [String: Any], [String: Any], Double)] = [
      ("a mask", ["background": "#0000ff"], ["mask": ["kind": "horizontal"]], 0.08),
      ("Remove BG", [:], ["background": ["background": "#00ff00"]], 0.3),
      ("Remove BG over its own blurred picture", [:], ["background": ["background": "blur"]], 0.3),
      ("a card of the HDR clip", ["broll": [card]], [:], 0.3),
      ("a card over a blurred speaker", ["broll": [card.merging(["clip": "grey", "under": "blur"]) { $1 }]], [:], 0.12),
      ("a glass card", ["broll": [card.merging(["glass": true]) { $1 }]], [:], 0.3),
      ("a full-frame cutaway", ["broll": [["clip": "c", "srcIn": 0.0, "from": 0.0, "to": 1.0]]], ["clip": "grey"], 0.3),
      ("a speaker frame over a blurred ground", ["frames": [["from": 0.0, "to": 1.0, "box": ["x": 60, "y": 20, "w": 200, "h": 112], "background": "blur", "enter": ["kind": "cut"], "exit": ["kind": "cut"]]]], [:], 0.3),
      ("a crop of another shape over a blurred ground", [:], ["crop": ["x": 100, "y": 0, "w": 120, "h": 180], "ground": ["background": "blur"]], 0.3),
      ("a see-through text", ["texts": [["lines": ["HHHHHHHH", "HHHHHHHH"], "size": 120, "top": 0, "from": 0.0, "to": 1.0, "color": "#ffffff", "opacity": 0.5]]], [:], 0.2),
      ("a text", ["texts": [["lines": ["HHHH"], "size": 60, "top": 60, "from": 0.0, "to": 1.0, "color": "#ffffff"]]], [:], 0.2),
      ("motion blur", [:], ["motionBlur": ["blur": 0.6, "blend": 0.5]], 0.3),
      ("a tilt", [:], ["tilt": 8.0], 0.25),
      ("keyframed opacity", [:], ["keyframes": [["t": 0.0, "opacity": 0.4], ["t": 1.0, "opacity": 1.0]]], 0.3),
      ("an In animation", [:], ["enter": ["kind": "zoom", "dur": 0.8]], 0.3),
      ("a green screen", [:], ["chroma": ["color": "#00ff00", "intensity": 0.4]], 0.3),
      ("sharpening", [:], ["quality": ["sharpen": 0.5]], 0.3),
    ]
    for (name, more, onPiece, least) in cases {
      let file = root.appendingPathComponent("\(UUID().uuidString).mp4")
      var o = RenderOptions(); o.audio = false; o.hdr = true
      let r = Renderer(try HDRFootageTests.doc(more, pieces: [piece.merging(onPiece) { $1 }]), media: clips)
      if name.hasPrefix("Remove BG") {       // keeps the picture's right-hand half, the bright one
        r.clipBackgroundMask = { image in
          let e = image.extent
          return CIImage(color: .white).cropped(to: CGRect(x: e.midX, y: e.minY, width: e.width / 2, height: e.height)).composited(over: CIImage(color: .black).cropped(to: e))
        }
      }
      _ = try await r.render(to: file, options: o)
      #expect(try await HDRClip.tags(file).hdr, "\(name): the file isn't HDR")
      let h = try await Self.highlights(file, at: 0.5)
      #expect(!h.broken && h.share > least && h.brightest > 0.9, "\(name): \(Int(h.share * 100)) % of the frame brighter than white, the brightest \(h.brightest)")
    }
  }

  /// The green screen in an HDR save takes out what it takes out of an ordinary save, and leaves the rest as filmed.
  @Test func theGreenScreenKeysAnHDRClipAsItDoesAnOrdinaryOne() async throws {
    let root = try HDRFootageTests.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let clip = root.appendingPathComponent("hdr.mov")
    try await HDRClip.write(clip, seconds: 1)
    let d = try HDRFootageTests.doc(["background": "#0000ff"], pieces: [["clip": "c", "in": 0.0, "out": 1.0, "pushIn": 0.0, "chroma": ["color": "#00b300", "intensity": 0.5]]])
    let inHDR = root.appendingPathComponent("hdr.mp4"), ordinary = root.appendingPathComponent("ordinary.mp4")
    try await Self.saved(d, media: ["c": clip], hdr: true, to: inHDR)
    try await Self.saved(d, media: ["c": clip], hdr: false, to: ordinary)
    let a = try await Self.light(inHDR, at: 0.5), b = try await Self.patches(ordinary, at: 0.5)
    // the green patch (9) is gone in both: the blue behind it shows
    #expect(b[9][2] > 0.5 && b[9][1] < 0.2, "the test's key doesn't take the green out of an ordinary save: \(b[9])")
    #expect(a[9][2] > 0.5 && a[9][1] < 0.2, "the green patch in the HDR save should be keyed out to the blue behind it: \(a[9])")
    // with the colour fringe on as well, what was keyed out is still clear (the blue shows, it isn't black)
    let fringed = root.appendingPathComponent("fringed.mp4")
    try await Self.saved(try HDRFootageTests.doc(["background": "#0000ff"], pieces: [["clip": "c", "in": 0.0, "out": 1.0, "pushIn": 0.0, "chroma": ["color": "#00b300", "intensity": 0.5],
                                                                                    "grade": ["chroma": 0.4]]]), media: ["c": clip], hdr: true, to: fringed)
    let f = try await Self.light(fringed, at: 0.5)
    #expect(f[9][2] > 0.5 && f[9][1] < 0.2, "keyed out and fringed, the green patch should still show the blue behind it: \(f[9])")
    // nothing else is: the greys, red, skin and the highlights are as filmed
    let got = try await Self.patches(inHDR, at: 0.5)
    for i in [0, 1, 2, 3, 4, 5, 6, 7, 8, 11, 13, 14] {
      #expect(zip(got[i], Self.filmed[i]).allSatisfy { abs($0 - $1) <= 0.03 }, "the green screen changed patch \(i): \(got[i]) for \(Self.filmed[i])")
    }
  }

  /// A frame of the editor's HDR preview (drawn with `HDRPicture.drawing` set, outside any save) goes through the
  /// tools as an HDR save's frame does: a look from a colour table keeps a highlight brighter than white, where an
  /// ordinary frame through the same look stops at white.
  @Test func aFrameOfTheHDRPreviewIsDrawnAsAnHDRSavesIs() throws {
    let renderer = Renderer(try HDRFootageTests.doc(), media: [:])
    let grade = try JSONDecoder().decode(EditDocument.Grade.self, from: JSONSerialization.data(withJSONObject: ["curves": ["luma": [0, 0, 0.5, 0.6, 1, 1]]]))
    let box = CGRect(x: 0, y: 0, width: 8, height: 8)
    let highlight = CIImage(color: CIColor(red: 3, green: 3, blue: 3, colorSpace: PictureColor.working)!).cropped(to: box)
    func brightness(_ image: CIImage) -> Double {
      var px = [Float](repeating: 0, count: 4)
      PictureColor.context.render(image, toBitmap: &px, rowBytes: 16, bounds: CGRect(x: 4, y: 4, width: 1, height: 1), format: .RGBAf, colorSpace: PictureColor.working)
      return Double(px[1])
    }
    // (on a queue of its own, outside any task, as the compositor draws: the mark is set for that frame and gone after)
    let queue = DispatchQueue(label: "an HDR preview's frames")
    let (ordinary, preview, after) = queue.sync {
      (brightness(renderer.graded(highlight, grade, scale: 1)),
       HDRPicture.$drawing.withValue(true) { brightness(renderer.graded(highlight, grade, scale: 1)) },
       HDRPicture.drawing)
    }
    #expect(ordinary <= 1.01, "an ordinary frame through a colour table stops at white: \(ordinary)")
    #expect(abs(preview - 3) < 0.1, "an HDR preview's frame keeps its highlight through a look that leaves white alone: \(preview)")
    #expect(after == false && HDRPicture.drawing == false)
  }

  /// The editor's preview of an HDR save: a cut of an ordinary and an HDR clip in a composition set to HLG, drawn by
  /// the compositor (each frame handed over in its own clip's colour). The HDR clip is as it was filmed, which is
  /// what its HDR save is; the ordinary clip gives the light an ordinary save gives it, its white at HLG's reference
  /// white. On the first frame of a read of each, where the system left to convert them itself hands an ordinary
  /// clip over unconverted (its white at HDR's peak).
  @Test func theHDRPreviewShowsEachClipAsAnHDRSaveDoesFromItsFirstFrame() async throws {
    let root = try HDRFootageTests.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let hdr = root.appendingPathComponent("hdr.mov"), sdr = root.appendingPathComponent("sdr.mov")
    try await HDRClip.write(hdr, seconds: 1)
    try await HDRClip.write(sdr, seconds: 1, kind: .sdr)
    let cut = AVMutableComposition()
    let track = try #require(cut.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid))
    let a = AVURLAsset(url: sdr), b = AVURLAsset(url: hdr)
    let ordinaryTrack = try #require(try await a.loadTracks(withMediaType: .video).first), brightTrack = try #require(try await b.loadTracks(withMediaType: .video).first)
    let second = CMTime(seconds: 1, preferredTimescale: 600)
    try track.insertTimeRange(CMTimeRange(start: .zero, duration: second), of: ordinaryTrack, at: .zero)
    try track.insertTimeRange(CMTimeRange(start: .zero, duration: second), of: brightTrack, at: second)
    let vc = FrameCompositor.composition(renderSize: CGSize(width: HDRClip.width, height: HDRClip.height), hdr: true)
    vc.instructions = [FrameCompositor.Instruction(track: track.trackID, timeRange: CMTimeRange(start: .zero, duration: cut.duration)) { $0.source }]
    let videoTracks = try await cut.loadTracks(withMediaType: .video)
    /// The first frame of a read of the cut that starts at `t`, as the composition draws it: 10-bit, HLG.
    func first(at t: Double) throws -> CIImage {
      let reader = try AVAssetReader(asset: cut)
      let output = AVAssetReaderVideoCompositionOutput(videoTracks: videoTracks, videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange])
      output.videoComposition = vc
      reader.add(output)
      reader.timeRange = CMTimeRange(start: CMTime(seconds: t, preferredTimescale: 600), duration: CMTime(seconds: 0.2, preferredTimescale: 600))
      guard reader.startReading(), let sample = output.copyNextSampleBuffer(), let buffer = CMSampleBufferGetImageBuffer(sample) else { throw reader.error ?? RenderError("no frame at \(t)") }
      #expect(abs(CMSampleBufferGetPresentationTimeStamp(sample).seconds - t) < 0.02)
      #expect(CVBufferCopyAttachment(buffer, kCVImageBufferTransferFunctionKey, nil) as? String == kCVImageBufferTransferFunction_ITU_R_2100_HLG as String, "the HDR preview's frames are HLG")
      return CIImage(cvPixelBuffer: PixelCopy.detach(buffer), options: [.colorSpace: Self.hlg])
    }
    func values(_ image: CIImage, _ space: CGColorSpace) -> [[Double]] {
      HDRFootageTests.points.map { p in
        var px = [Float](repeating: 0, count: 4)
        PictureColor.context.render(image, toBitmap: &px, rowBytes: 16, bounds: CGRect(x: p.x, y: HDRClip.height - 1 - p.y, width: 1, height: 1), format: .RGBAf, colorSpace: space)
        return px[0..<3].map(Double.init)
      }
    }
    // the HDR clip: as filmed
    let shown = values(try first(at: 1.5), Self.hlg)
    #expect(Self.apart(shown, Self.filmed) <= 0.012, "the HDR clip in the HDR preview: \(Self.show(shown))")
    // the ordinary clip: the light an ordinary save gives it, its white at ordinary white
    let ordinary = root.appendingPathComponent("ordinary.mp4")
    try await Self.saved(try HDRFootageTests.doc(pieces: [["clip": "c", "in": 0.0, "out": 1.0, "pushIn": 0.0]]), media: ["c": sdr], hdr: false, to: ordinary)
    let frame = try first(at: 0.5)
    let saved = try await Self.patches(ordinary, at: 0.5), light = values(frame, PictureColor.working)
    let stored = { (v: [[Double]]) in v.map { $0.map { Double(FadeRenderTests.stored($0)) } } }
    // (the player's frame is 10-bit, the saved file 8-bit H.264: a few levels between them)
    #expect(Self.apart(stored(light), stored(saved)) <= 6, "the ordinary clip in the HDR preview (\(Self.apart(stored(light), stored(saved))) apart) \(Self.show(stored(light))); in an ordinary save \(Self.show(stored(saved)))")
    #expect(abs(values(frame, Self.hlg)[7][0] - 0.75) < 0.02, "an ordinary clip's white should be HLG's reference white: \(values(frame, Self.hlg)[7])")
  }

  /// A Blend that adds nothing leaves HDR footage as filmed, highlights and wide colours too; one that does something
  /// does it up to white and the highlights stay brighter than what's round them.
  @Test func blendKeepsWhatsBrighterThanWhite() async throws {
    let root = try HDRFootageTests.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let clip = root.appendingPathComponent("hdr.mov")
    try await HDRClip.write(clip, seconds: 1)
    var media = try Self.photos(root)
    media["black"] = root.appendingPathComponent("black.png")
    try ClipOverlayRenderTests.writePhoto(media["black"]!, r: 0, g: 0, b: 0)
    media["c"] = clip
    func saved(_ picture: String, _ blend: String, opacity: Double? = nil) async throws -> [[Double]] {
      let file = root.appendingPathComponent("\(UUID().uuidString).mp4")
      var all: [String: Any] = ["clip": picture, "blend": blend, "in": 0.0, "out": 1.0, "from": 0.0, "x": 0.5, "y": 0.5, "size": 1.0]
      all["opacity"] = opacity
      try await Self.saved(try HDRFootageTests.doc(["clipOverlays": [all]], pieces: [["clip": "c", "in": 0.0, "out": 1.0, "pushIn": 0.0]]), media: media, hdr: true, to: file)
      return try await Self.patches(file, at: 0.5)
    }
    for (blend, picture) in [("multiply", "white"), ("darken", "white"), ("screen", "black"), ("lighten", "black")] {
      let got = try await saved(picture, blend)
      #expect(Self.apart(got, Self.filmed) <= 0.015, "\(blend) with \(picture) should leave HDR footage as filmed: \(Self.show(got))")
    }
    // Multiply with mid grey darkens every tone up to white; the highlights are still brighter than white became
    let darker = try await saved("grey", "multiply")
    #expect(darker[5][0] < 0.7 && darker[2][0] < 0.36 && darker[7][0] > darker[5][0] + 0.2 && darker[6][0] > darker[5][0] + 0.08 && darker[7][0] > darker[6][0] + 0.05,
            "Multiply with grey: \(Self.show(Array(darker[0..<8])))")
    // Multiply with black is black, highlights and all, as in an ordinary save; at half strength it's between
    let blacked = try await saved("black", "multiply")
    #expect(blacked.flatMap { $0 }.max()! < 0.05, "Multiply with black should be black: \(Self.show(Array(blacked[0..<8])))")
    let halfBlack = try await saved("black", "multiply", opacity: 0.5)
    #expect(halfBlack[7][0] < 0.97 && halfBlack[7][0] > 0.6 && halfBlack[7][0] > halfBlack[5][0] + 0.1, "Multiply with black at half strength: \(Self.show(Array(halfBlack[0..<8])))")
    // Screen with mid grey lifts the dark tones; white stays white and the highlights stay over it
    let lifted = try await saved("grey", "screen")
    #expect(lifted[1][0] > 0.4 && abs(lifted[5][0] - 0.75) < 0.02 && lifted[7][0] > 0.95 && lifted[6][0] > 0.84, "Screen with grey: \(Self.show(Array(lifted[0..<8])))")
  }
}

/// A copy of a two-plane buffer (a 10-bit frame as a file stores it), so it outlives its reader.
enum PixelCopyPlanar {
  static func copy(_ src: CVPixelBuffer) -> CVPixelBuffer {
    var dst: CVPixelBuffer?
    CVPixelBufferCreate(nil, CVPixelBufferGetWidth(src), CVPixelBufferGetHeight(src), CVPixelBufferGetPixelFormatType(src), [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &dst)
    guard let dst else { return src }
    CVPixelBufferLockBaseAddress(src, .readOnly); CVPixelBufferLockBaseAddress(dst, [])
    defer { CVPixelBufferUnlockBaseAddress(src, .readOnly); CVPixelBufferUnlockBaseAddress(dst, []) }
    for plane in 0..<CVPixelBufferGetPlaneCount(src) {
      guard let s = CVPixelBufferGetBaseAddressOfPlane(src, plane), let d = CVPixelBufferGetBaseAddressOfPlane(dst, plane) else { continue }
      let sr = CVPixelBufferGetBytesPerRowOfPlane(src, plane), dr = CVPixelBufferGetBytesPerRowOfPlane(dst, plane)
      for y in 0..<CVPixelBufferGetHeightOfPlane(src, plane) { memcpy(d + y * dr, s + y * sr, min(sr, dr)) }
    }
    if let attachments = CVBufferCopyAttachments(src, .shouldPropagate) { CVBufferSetAttachments(dst, attachments, .shouldPropagate) }
    return dst
  }
}
