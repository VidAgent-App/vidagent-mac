// HDR footage (what an iPhone records by default: HLG, Rec.2020, 10-bit, often Dolby Vision) in the SDR video VidAgent
// saves. The clips are made here (HDRClip): patches whose stored values are known, some above SDR white.
//
// What's checked: the footage is tone-mapped as it's read (highlights brought down into the picture, not cut off, and
// not pale as HDR left untreated is); the saved video, whole and in chunks, is that picture in ordinary colour; every
// layer and tool draws on HDR footage as it does on the same picture in SDR, with no box, cut-off highlight or colour
// shift where a see-through text, sticker, overlay or Blend sits on it; a freeze frame is its footage; and the table
// the editor's preview tone-maps with (HDRToneMap) gives the reader's picture.
import Testing
import Foundation
import AVFoundation
import CoreImage
@testable import VideoAgentCore

@Suite(.media) struct HDRFootageTests {
  static let px = ShapeMaskTests.pixel
  /// Every patch's middle, in a frame of the clip's size: the top row's greys, then the bottom row's colours.
  static let points: [(x: Int, y: Int)] = (0..<8).map { HDRClip.centre($0, bottomRow: false) } + (0..<8).map { HDRClip.centre($0, bottomRow: true) }
  static func patches(_ image: CGImage) -> [[Int]] { points.map { px(image, $0.x, $0.y) } }
  /// The furthest any channel of any patch is between two frames.
  static func apart(_ a: CGImage, _ b: CGImage) -> Int { zip(patches(a), patches(b)).map { p, q in zip(p, q).map { abs($0 - $1) }.max()! }.max()! }

  static func folder() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("hdr-footage-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
  }
  /// A 2 s edit of clip "c" at its own size, with `more` in the edit and `piece` in its one piece (or `pieces`).
  static func doc(_ more: [String: Any] = [:], piece: [String: Any] = [:], pieces: [[String: Any]]? = nil) throws -> EditDocument {
    var p: [String: Any] = ["clip": "c", "in": 0.0, "out": 2.0, "pushIn": 0.0]
    p.merge(piece) { $1 }
    var e: [String: Any] = ["format": ["width": HDRClip.width, "height": HDRClip.height, "fps": 30], "pieces": pieces ?? [p]]
    e.merge(more) { $1 }
    return try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: e))
  }
  /// A saved video's patches at `t`, as its file stores them (decoded, no colour conversion).
  static func stored(_ file: URL, at t: Double) async throws -> [[Int]] {
    let asset = AVURLAsset(url: file)
    let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
    let reader = try AVAssetReader(asset: asset)
    reader.timeRange = CMTimeRange(start: CMTime(seconds: max(0, t - 0.02), preferredTimescale: 600), end: CMTime(seconds: t + 0.2, preferredTimescale: 600))
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    reader.add(output)
    guard reader.startReading() else { throw reader.error ?? RenderError("reader failed") }
    var found: CVPixelBuffer?
    while let sb = output.copyNextSampleBuffer() {
      if CMSampleBufferGetPresentationTimeStamp(sb).seconds + 0.001 >= t - 0.04 { found = CMSampleBufferGetImageBuffer(sb); break }
    }
    let pb = try #require(found)
    CVPixelBufferLockBaseAddress(pb, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
    let row = CVPixelBufferGetBytesPerRow(pb), base = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self)
    return points.map { p in [2, 1, 0].map { Int(base[p.y * row + p.x * 4 + $0]) } }
  }
  /// A turned clip's patches (HDRClip, `turned`): the greys down the right-hand side, the colours down the left.
  static let turnedPoints: [(Int, Int)] = {
    var points: [(Int, Int)] = []
    for i in 0..<8 { points.append((135, 20 + 40 * i)); points.append((45, 20 + 40 * i)) }
    return points
  }()
  static let plain = #"{"format":{"width":320,"height":180,"fps":30},"pieces":[{"clip":"c","in":0,"out":2,"pushIn":0}]}"#

  @Test(arguments: [HDRClip.Kind.hlg, .pq]) func anHDRClipIsToneMappedNotCutOffOrPale(kind: HDRClip.Kind) async throws {
    let root = try Self.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let clip = root.appendingPathComponent("hdr.mov"), untreated = root.appendingPathComponent("untreated.mov")
    try await HDRClip.write(clip, seconds: 2, kind: kind)
    try await HDRClip.write(untreated, seconds: 2, kind: .sdr)
    let tags = try await HDRClip.tags(clip)
    #expect(tags.hdr && tags.bits == 10 && tags.primaries == "ITU_R_2020", "the test clip isn't HDR as a phone stores it: \(tags)")
    let d = try JSONDecoder().decode(EditDocument.self, from: Data(Self.plain.utf8))
    let got = Self.patches(try await Renderer(d, media: ["c": clip]).frame(at: 1, scale: 1))
    let raw = Self.patches(try await Renderer(d, media: ["c": untreated]).frame(at: 1, scale: 1))
    let greys = got[0..<8].map { $0[0] }
    #expect(greys[0] < 5, "black: \(greys)")
    // every step of the ramp is its own tone, up to the brightest the clip can hold: nothing is cut off at white
    let rises = zip(greys, greys.dropFirst()).map { $1 - $0 }
    if kind == .hlg {
      #expect(rises.allSatisfy { $0 >= 12 }, "the greys should each be brighter than the last: \(greys)")
      #expect(greys[7] >= 250, "the brightest highlight is white: \(greys)")
      // Reference white (a sheet of paper) is a light grey with room above it for highlights; mid grey is a mid grey
      #expect((145...175).contains(greys[5]) && (70...95).contains(greys[2]), "reference white \(greys[5]), mid grey \(greys[2])")
      // colours keep their strength (untreated, HDR's wider colours show pale: a red of 201,67,68)
      let red = got[8], untreatedRed = raw[8]
      #expect(red[0] > 190 && red[1] < 25 && red[2] < 60, "red: \(red)")
      #expect(untreatedRed[1] > red[1] + 40, "the test can't tell tone-mapped from untreated: \(red), \(untreatedRed)")
      // a highlight brighter than white keeps its colour: orange stays orange, not yellow or white
      let orange = got[13]
      #expect(orange[0] >= 250 && (120...200).contains(orange[1]) && orange[2] < 100, "a bright orange: \(orange)")
      // and against the same values untreated, the mid-tones are darker (untreated, HDR shows washed out)
      #expect(raw[2][0] - greys[2] > 10 && raw[5][0] - greys[5] > 20, "mid grey \(greys[2]) against \(raw[2][0]) untreated, white \(greys[5]) against \(raw[5][0])")
    } else {
      // PQ holds far more above white than a screen shows: its top steps may meet at white, the rest are distinct
      #expect(rises.allSatisfy { $0 >= 0 } && Set(greys).count >= 6, "the greys should rise: \(greys)")
      #expect(greys[2] > 20 && greys[2] < 200, "a mid tone is a mid tone: \(greys)")
    }
  }

  @Test func theSavedVideoIsThatPictureInOrdinaryColourWholeAndInChunks() async throws {
    let root = try Self.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let clip = root.appendingPathComponent("hdr.mov")
    try await HDRClip.write(clip, seconds: 2)
    let d = try JSONDecoder().decode(EditDocument.self, from: Data(Self.plain.utf8)), media = ["c": clip]
    let frame = try await Renderer(d, media: media).frame(at: 1, scale: 1)
    let full = root.appendingPathComponent("full.mp4"), chunked = root.appendingPathComponent("chunked.mp4")
    var o = RenderOptions(); o.audio = false
    _ = try await Renderer(d, media: media).render(to: full, options: o)
    _ = try await ChunkedRender.render(d, media: media, to: chunked, chunkDir: root.appendingPathComponent("chunks"), workers: 1)
    for (name, file) in [("the full render", full), ("the chunked render", chunked)] {
      let tags = try await HDRClip.tags(file)
      #expect(!tags.hdr && tags.bits == 8 && tags.primaries == "ITU_R_709_2" && tags.transfer == "ITU_R_709_2" && tags.matrix == "ITU_R_709_2",
              "\(name) should be an ordinary Rec.709 8-bit video: \(tags)")
      for t in [0.5, 1.5] {
        // (the file's own stored values against the frame's: read through a player's colour handling they'd shift)
        let saved = try await Self.stored(file, at: t), want = Self.patches(frame)
        let apart = zip(saved, want).map { p, q in zip(p, q).map { abs($0 - $1) }.max()! }.max()!
        #expect(apart <= 4, "\(name) at \(t) s is \(saved); the frame is \(want)")
      }
    }
  }

  /// The first frame of an HDR clip is tone-mapped like the rest. Left to convert HDR to Rec.709 itself, the system
  /// hands the first frame of every read over unconverted (macOS 27): a saved video's first frame of a clip used from
  /// its very start, the first frame of each chunk and a still of a clip's first moments were pale and bright
  /// (reference white 202 for 169). The renderer reads HDR clips as stored and tone-maps them itself.
  @Test func theFirstFrameOfAnHDRClipIsToneMappedLikeTheRest() async throws {
    let root = try Self.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let clip = root.appendingPathComponent("hdr.mov")
    try await HDRClip.write(clip, seconds: 4)
    let media = ["c": clip]
    // (what the system gives when it's left to convert: the first frame of a read as stored, the rest tone-mapped)
    let asset = AVURLAsset(url: clip)
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderVideoCompositionOutput(videoTracks: try await asset.loadTracks(withMediaType: .video), videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    output.videoComposition = try await SDRComposition.make(asset)
    reader.add(output)
    #expect(reader.startReading())
    var systems: [Int] = [], third: [[Int]] = []
    for i in 0..<3 {
      guard let pb = output.copyNextSampleBuffer().flatMap({ CMSampleBufferGetImageBuffer($0) }) else { break }
      CVPixelBufferLockBaseAddress(pb, .readOnly)
      let p = Self.points[5]
      systems.append(Int(CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self)[p.y * CVPixelBufferGetBytesPerRow(pb) + p.x * 4 + 1]))
      CVPixelBufferUnlockBaseAddress(pb, .readOnly)
      if i == 2, let cg = PictureColor.context.createCGImage(CIImage(cvPixelBuffer: pb), from: CGRect(x: 0, y: 0, width: HDRClip.width, height: HDRClip.height), format: .BGRA8, colorSpace: PictureColor.delivery) {
        third = Self.patches(cg)
      }
    }
    print("HDR: the system's own conversion, reference white in its first three frames: \(systems)")
    // the renderer's own tone-map (the table) is the system's, once the system does convert: a frame after the first
    #expect(HDRToneMap.cube(.hlg) != nil, "no table: the renderer would be reading the old way, by the system's conversion")
    let own = Self.patches(try await Renderer(try Self.doc(pieces: [["clip": "c", "in": 0.0, "out": 4.0, "pushIn": 0.0]]), media: media).frame(at: 1, scale: 1))
    #expect(third.count == own.count && zip(own, third).allSatisfy { p, q in zip(p, q).allSatisfy { abs($0 - $1) <= 3 } }, "the renderer reads \(own); the system's conversion gives \(third)")
    // a clip used from its very start, 4 s: the saved video's first frame, and the first frame of each chunk
    let d = try Self.doc(pieces: [["clip": "c", "in": 0.0, "out": 4.0, "pushIn": 0.0]])
    let full = root.appendingPathComponent("full.mp4"), chunked = root.appendingPathComponent("chunked.mp4")
    var o = RenderOptions(); o.audio = false
    _ = try await Renderer(d, media: media).render(to: full, options: o)
    let report = try await ChunkedRender.render(d, media: media, to: chunked, chunkDir: root.appendingPathComponent("chunks"), workers: 2)
    #expect(report.chunks >= 2)
    for (name, file) in [("the full render", full), ("the chunked render", chunked)] {
      let settled = try await Self.stored(file, at: 2.5)
      for t in [0.0, 1.0 / 30, 3.0, 3.0 + 1.0 / 30, 1.5] {
        let got = try await Self.stored(file, at: t)
        let apart = zip(got, settled).map { p, q in zip(p, q).map { abs($0 - $1) }.max()! }.max()!
        #expect(apart <= 3, "\(name) at \(t) s: \(got); at 2.5 s \(settled)")
      }
      #expect((146...164).contains(settled[5][0]), "\(name): reference white should be tone-mapped: \(settled[5])")
    }
    // stills: a clip's first moments as its middle
    let middle = Self.patches(try await Frames.deliveredStill(asset, at: 2))
    for t in [0.0, 0.03, 0.07] {
      let still = Self.patches(try await Frames.deliveredStill(asset, at: t))
      #expect(zip(still, middle).allSatisfy { p, q in zip(p, q).allSatisfy { abs($0 - $1) <= 2 } }, "a still at \(t) s: \(still); at 2 s \(middle)")
    }
    let frame = Self.patches(try await Renderer(d, media: media).frame(at: 0, scale: 1))
    #expect(zip(frame, middle).allSatisfy { p, q in zip(p, q).allSatisfy { abs($0 - $1) <= 2 } }, "the renderer's frame at 0 s: \(frame)")
    let frozen = try #require(await Frames.freezeStill(clip, at: 0, rotate: 0))
    let image = try #require(CGImageSourceCreateWithData(frozen.jpeg as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
    #expect(zip(Self.patches(image), middle).allSatisfy { p, q in zip(p, q).allSatisfy { abs($0 - $1) <= 4 } }, "a freeze of the first frame: \(Self.patches(image))")
  }

  /// What a player shows of an HDR clip through the playback composition (a compositor of our own, handed every
  /// frame as stored) is the renderer's picture on every frame it draws: the first, that frame drawn again (its
  /// composition handed over anew, as the editor does when a grade changes under a paused frame), after a move and
  /// while it plays. Left to the system, the first two came through un-mapped (reference white 201 for 169).
  /// Each frame is read as it's drawn, so none is missed; what reaches the screen is read at the end.
  @Test func aPlayerShowsAnHDRClipAsTheRendererReadsItFromItsFirstFrame() async throws {
    let root = try Self.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let clip = root.appendingPathComponent("hdr.mov")
    try await HDRClip.write(clip, seconds: 3)
    let asset = AVURLAsset(url: clip)
    let rendered = Self.patches(try await Renderer(try Self.doc(), media: ["c": clip]).frame(at: 1, scale: 1))
    let drawn = Self.Drawn()
    let vc = try #require(await HDRToneMap.playbackComposition(asset, draw: { image, time in drawn.add(image, at: time); return image }))
    let item = await AVPlayerItem(asset: asset)
    item.videoComposition = vc
    let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    item.add(output)
    let player = AVPlayer(playerItem: item)
    await MainActor.run { player.isMuted = true }
    func close(_ got: [[Int]]) -> Bool { zip(got, rendered).allSatisfy { p, q in zip(p, q).allSatisfy { abs($0 - $1) <= 4 } } }
    // its first frames: whatever it draws as it loads, paused
    try await drawn.wait(for: 1)
    var n = drawn.count
    await MainActor.run { item.videoComposition = (vc.mutableCopy() as! AVVideoComposition) }
    try await drawn.wait(for: n + 1)                                      // the frame drawn again
    n = drawn.count
    await player.seek(to: CMTime(seconds: 1.2, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    try await drawn.wait(for: n + 1)                                      // moved while paused
    n = drawn.count
    await MainActor.run { player.play() }
    try await drawn.wait(for: n + 6)
    await MainActor.run { player.pause() }
    let all = drawn.frames
    #expect(all.count >= 9, "the player drew \(all.count) frames")
    for (i, f) in all.enumerated() { #expect(close(f.patches), "frame \(i + 1) the player drew, at \(f.time) s: \(f.patches); the renderer reads \(rendered)") }
    let shown = try await Self.shown(output, item)
    #expect(close(shown), "what the player shows: \(shown); the renderer reads \(rendered)")
  }

  /// A cut of ordinary and HDR clips on one track, drawn by the compositor: each frame is handed over in its own
  /// clip's colour, so the ordinary clip is the picture it always was and the HDR one is tone-mapped, as stills (each
  /// the first frame of its own read) and played through. (Left to the system, whichever kind had to be converted
  /// to the composition's colour came through unconverted on its first frame.)
  @Test func aCutOfOrdinaryAndHDRClipsIsDrawnFromEachInItsOwnColour() async throws {
    let root = try Self.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let hdr = root.appendingPathComponent("hdr.mov"), sdr = root.appendingPathComponent("sdr.mov")
    try await HDRClip.write(hdr, seconds: 2)
    try await HDRClip.write(sdr, seconds: 2, kind: .sdr)
    let ofHDR = Self.patches(try await Renderer(try Self.doc(), media: ["c": hdr]).frame(at: 1, scale: 1))
    let ofSDR = Self.patches(try await Renderer(try Self.doc(), media: ["c": sdr]).frame(at: 1, scale: 1))
    #expect(zip(ofHDR, ofSDR).contains { p, q in zip(p, q).contains { abs($0 - $1) > 20 } }, "the test can't tell the two clips apart")
    // the ordinary clip for a second, the HDR one, the ordinary one again
    let cut = AVMutableComposition()
    let track = try #require(cut.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid))
    let a = AVURLAsset(url: sdr), b = AVURLAsset(url: hdr)
    let ordinary = try #require(try await a.loadTracks(withMediaType: .video).first), bright = try #require(try await b.loadTracks(withMediaType: .video).first)
    let second = CMTime(seconds: 1, preferredTimescale: 600)
    try track.insertTimeRange(CMTimeRange(start: .zero, duration: second), of: ordinary, at: .zero)
    try track.insertTimeRange(CMTimeRange(start: .zero, duration: second), of: bright, at: second)
    try track.insertTimeRange(CMTimeRange(start: .zero, duration: second), of: ordinary, at: second + second)
    await HDRToneMap.prepare([.hlg])
    let drawn = Self.Drawn()
    let vc = FrameCompositor.composition(renderSize: CGSize(width: HDRClip.width, height: HDRClip.height))
    vc.instructions = [FrameCompositor.Instruction(track: track.trackID, timeRange: CMTimeRange(start: .zero, duration: cut.duration)) { frame in
      if let source = frame.source { drawn.add(source, at: frame.time) }
      return frame.source
    }]
    func close(_ got: [[Int]], _ want: [[Int]]) -> Bool { zip(got, want).allSatisfy { p, q in zip(p, q).allSatisfy { abs($0 - $1) <= 4 } } }
    let g = AVAssetImageGenerator(asset: cut)
    g.videoComposition = vc
    g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
    for (t, want, name) in [(0.0, ofSDR, "the ordinary clip"), (0.5, ofSDR, "the ordinary clip"), (1.0, ofHDR, "the HDR clip"), (1.5, ofHDR, "the HDR clip"), (2.5, ofSDR, "the ordinary clip")] {
      let still = Self.patches(try await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image)
      #expect(close(still, want), "a still at \(t) s, in \(name): \(still); the renderer reads \(want)")
    }
    // a player: paused in the ordinary clip, moved into the HDR one, played back across the cut into the ordinary
    // one. Every frame it draws is its own clip's picture.
    let before = drawn.count
    let item = await AVPlayerItem(asset: cut)
    item.videoComposition = vc
    // (something to draw for: a player with no screen or output draws no frames)
    item.add(AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]))
    let player = AVPlayer(playerItem: item)
    await MainActor.run { player.isMuted = true }
    await player.seek(to: CMTime(seconds: 0.6, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    try await drawn.wait(for: before + 1)
    var n = drawn.count
    await player.seek(to: CMTime(seconds: 1.4, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    try await drawn.wait(for: n + 1)
    n = drawn.count
    await player.seek(to: CMTime(seconds: 1.8, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    await MainActor.run { player.play() }
    for _ in 0..<400 where !drawn.frames.dropFirst(n).contains(where: { $0.time > 2.1 }) { try await Task.sleep(for: .milliseconds(20)) }
    await MainActor.run { player.pause() }
    let played = Array(drawn.frames.dropFirst(before))
    #expect(played.contains { $0.time < 0.99 } && played.contains { $0.time > 1.01 && $0.time < 1.99 } && played.contains { $0.time > 2.1 }, "the player drew at \(played.map(\.time))")
    for f in played where abs(f.time - 1) > 0.01 && abs(f.time - 2) > 0.01 {
      let want = f.time > 1 && f.time < 2 ? ofHDR : ofSDR
      #expect(close(f.patches, want), "a player's frame at \(f.time) s: \(f.patches); the renderer reads \(want)")
    }
  }

  /// The frames a compositor has drawn, each read as it was drawn (a player draws when it's ready, not when it's
  /// asked, and what reaches its output later may be a newer frame).
  final class Drawn: @unchecked Sendable {
    private let lock = NSLock()
    private var drawn: [(time: Double, patches: [[Int]])] = []
    func add(_ image: CIImage, at time: CMTime) {
      let frame = CGRect(x: 0, y: 0, width: HDRClip.width, height: HDRClip.height)
      guard let cg = PictureColor.context.createCGImage(image, from: frame, format: .BGRA8, colorSpace: PictureColor.delivery) else { return }
      let read = HDRFootageTests.patches(cg)
      lock.lock(); drawn.append((time.seconds, read)); lock.unlock()
    }
    var frames: [(time: Double, patches: [[Int]])] { lock.lock(); defer { lock.unlock() }; return drawn }
    var count: Int { frames.count }
    /// (up to 10 s: other tests may be running on the machine at once)
    func wait(for wanted: Int) async throws {
      for _ in 0..<500 where count < wanted { try await Task.sleep(for: .milliseconds(20)) }
      try #require(count >= wanted, "the compositor drew \(count) frames, not the \(wanted) waited for")
    }
  }
  /// What a player is showing: its newest frame's patches, as the saved video would store them.
  static func shown(_ output: AVPlayerItemVideoOutput, _ item: AVPlayerItem) async throws -> [[Int]] {
    var latest: CVPixelBuffer?
    // (the frame reaches the output a moment after the compositor has drawn it: the newest it has, given up to 5 s
    // for a first one and half a second for a newer)
    for i in 0..<250 where latest == nil || i < 25 {
      try await Task.sleep(for: .milliseconds(20))
      if let pb = output.copyPixelBuffer(forItemTime: item.currentTime(), itemTimeForDisplay: nil) { latest = pb }
    }
    let pb = try #require(latest, "the player shows no frame")
    let image = CIImage(cvPixelBuffer: pb)
    return patches(try #require(PictureColor.context.createCGImage(image, from: image.extent, format: .BGRA8, colorSpace: PictureColor.delivery)))
  }

  /// Each edit drawn twice: on the HDR clip, and on an SDR clip holding the picture the renderer reads from it. They
  /// have to be the same frame: nothing downstream of the read may treat HDR footage differently.
  @Test func layersAndToolsDrawOnHDRFootageAsOnTheSamePictureInSDR() async throws {
    let root = try Self.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let hdr = root.appendingPathComponent("hdr.mov"), sdr = root.appendingPathComponent("sdr.mov")
    try await HDRClip.write(hdr, seconds: 2)
    try await HDRClip.writeSDRPicture(of: hdr, to: sdr, seconds: 2)
    var photos: [String: URL] = [:]
    for (name, v) in [("white", 1.0), ("grey", 0.5), ("black", 0.0)] {
      photos[name] = root.appendingPathComponent(name + ".png")
      try ClipOverlayRenderTests.writePhoto(photos[name]!, r: v, g: v, b: v)
    }
    photos["halves"] = root.appendingPathComponent("halves.png")
    try ClipOverlayRenderTests.writeHalves(photos["halves"]!)
    let stills = photos

    let over: [String: Any] = ["in": 0.0, "out": 2.0, "from": 0.0, "x": 0.5, "y": 0.5, "size": 1.0]
    var edits: [(String, EditDocument, Double)] = [
      ("as it is", try Self.doc(), 1),
      ("a see-through text", try Self.doc(["texts": [["lines": ["HDR HDR"], "size": 70, "top": 30, "from": 0.0, "to": 2.0, "color": "#ffffff", "opacity": 0.5]]]), 1),
      ("a see-through sticker", try Self.doc(["overlays": [["image": "white", "x": 0.75, "y": 0.5, "size": 0.45, "from": 0.0, "to": 2.0, "opacity": 0.5]]]), 1),
      ("a see-through overlay", try Self.doc(["clipOverlays": [over.merging(["clip": "grey", "opacity": 0.5]) { $1 }]]), 1),
      ("the HDR clip as an overlay", try Self.doc(["clipOverlays": [over.merging(["clip": "c"]) { $1 }]], pieces: [["clip": "grey", "in": 0.0, "out": 2.0, "pushIn": 0.0]]), 1),
      ("the HDR clip as a see-through overlay", try Self.doc(["clipOverlays": [over.merging(["clip": "c", "opacity": 0.6]) { $1 }]], pieces: [["clip": "grey", "in": 0.0, "out": 2.0, "pushIn": 0.0]]), 1),
      ("the HDR clip as a Screen overlay", try Self.doc(["clipOverlays": [over.merging(["clip": "c", "blend": "screen"]) { $1 }]], pieces: [["clip": "grey", "in": 0.0, "out": 2.0, "pushIn": 0.0]]), 1),
      ("a faded clip", try Self.doc(["background": "#3060c0"], piece: ["opacity": 0.5]), 1),
      ("a clip fading in", try Self.doc(piece: ["enter": ["kind": "fade", "dur": 1.0]]), 0.3),
      ("Adjust", try Self.doc(piece: ["grade": ["exposure": 0.5, "contrast": 1.2, "saturation": 1.3, "highlights": -0.5, "shadows": 0.4]]), 1),
      ("a cross-fade", try Self.doc(["transitions": [["at": 1.0, "kind": "fade", "dur": 0.6]]],
                                    pieces: [["clip": "c", "in": 0.0, "out": 1.0, "pushIn": 0.0], ["clip": "c", "in": 1.0, "out": 2.0, "pushIn": 0.0, "grade": ["exposure": -1.0]]]), 1.3),
      ("played backwards", try Self.doc(piece: ["reverse": true]), 1),
      ("at twice the speed", try Self.doc(piece: ["speed": 2.0]), 0.5),
      ("a freeze in the edit", try Self.doc(["freezes": [["still": ["clip": "c", "t": 0.5], "from": 0.5, "to": 1.5, "highlights": []]]]), 1),
      ("Remove BG", try Self.doc(piece: ["background": ["background": "#00ff00"]]), 1),
      ("a mask", try Self.doc(["background": "#0000ff"], piece: ["mask": ["kind": "horizontal"]]), 1),
    ]
    for blend in EditDocument.OverlayBlend.allCases {
      edits.append(("Blend › \(blend.title)", try Self.doc(["clipOverlays": [over.merging(["clip": "halves", "blend": blend.rawValue]) { $1 }]]), 1))
      edits.append(("Blend › \(blend.title), see-through", try Self.doc(["clipOverlays": [over.merging(["clip": "halves", "blend": blend.rawValue, "opacity": 0.6]) { $1 }]]), 1))
    }
    func frame(_ name: String, _ d: EditDocument, at t: Double, clip: URL, _ tag: String) async throws -> CGImage {
      var media = stills
      media["c"] = clip
      let r = Renderer(d, media: media)
      r.reversedDir = root.appendingPathComponent("reversed-\(tag)")
      if name == "Remove BG" {          // keeps the picture's left half, over green
        r.clipBackgroundMask = { image in
          let e = image.extent
          return CIImage(color: .white).cropped(to: CGRect(x: e.minX, y: e.minY, width: e.width / 2, height: e.height)).composited(over: CIImage(color: .black).cropped(to: e))
        }
      }
      return try await r.frame(at: t, scale: 1)
    }
    let asItIs = Self.patches(try await frame("as it is", edits[0].1, at: 1, clip: hdr, "hdr"))
    for (name, d, t) in edits {
      let a = try await frame(name, d, at: t, clip: hdr, "hdr"), b = try await frame(name, d, at: t, clip: sdr, "sdr")
      // (the SDR clip is the picture encoded again: a level or two of its own)
      #expect(Self.apart(a, b) <= 5, "\(name): on the HDR clip \(Self.patches(a)), on its SDR picture \(Self.patches(b))")
      // and the edit is really drawn: the frame isn't the footage as it is
      // (but for the ones that show the same footage: it stands still)
      if !["as it is", "played backwards", "at twice the speed", "a freeze in the edit", "the HDR clip as an overlay"].contains(name) {
        #expect(zip(Self.patches(a), asItIs).contains { p, q in zip(p, q).contains { abs($0 - $1) > 12 } }, "\(name) changed nothing on the frame")
      }
    }
  }

  /// A see-through text, sticker or overlay, and a Blend, on HDR footage's brightest patches: round the layer the
  /// footage is as it was, under it the mix is the one a screen shows, and a layer that adds nothing changes nothing.
  @Test func aSeeThroughLayerLeavesNoBoxOrCutOffHighlightOnHDRFootage() async throws {
    let root = try Self.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let clip = root.appendingPathComponent("hdr.mov"), white = root.appendingPathComponent("white.png"), black = root.appendingPathComponent("black.png")
    try await HDRClip.write(clip, seconds: 2)
    try ClipOverlayRenderTests.writePhoto(white, r: 1, g: 1, b: 1)
    try ClipOverlayRenderTests.writePhoto(black, r: 0, g: 0, b: 0)
    let media = ["c": clip, "white": white, "black": black]
    func frame(_ d: EditDocument) async throws -> [[Int]] { Self.patches(try await Renderer(d, media: media).frame(at: 1, scale: 1)) }
    let bare = try await frame(try Self.doc())
    // a white picture over the right-hand patches (the brightest greys and colours), the left ones clear of it:
    // 0.4 of the frame wide and taller than it, centred at 0.78 → x from 186 to 314, patches 5, 6 and 7 of each row
    let under = [5, 6, 7, 13, 14, 15], clear = [0, 1, 2, 3, 8, 9, 10, 11]
    let place: [String: Any] = ["x": 0.78, "y": 0.5, "size": 0.4, "from": 0.0, "to": 2.0]
    let layers: [(String, (Double) -> [String: Any])] = [
      ("a sticker", { a in ["overlays": [place.merging(["image": "white", "opacity": a]) { $1 }]] }),
      ("an overlay", { a in ["clipOverlays": [place.merging(["clip": "white", "in": 0.0, "out": 2.0, "opacity": a]) { $1 }]] }),
    ]
    for (name, layer) in layers {
      let whole = try await frame(try Self.doc(layer(1)))
      #expect(under.allSatisfy { whole[$0].allSatisfy { $0 > 245 } }, "\(name) should cover patches \(under): \(whole)")
      for a in [0.5, 0.25] {
        let got = try await frame(try Self.doc(layer(a)))
        for i in clear { #expect(zip(got[i], bare[i]).allSatisfy { abs($0 - $1) <= 1 }, "\(name) at \(a): round it, patch \(i) is \(got[i]), it was \(bare[i])") }
        for i in under {
          let want = bare[i].map { FadeRenderTests.laid(255, a, on: $0) }
          #expect(zip(got[i], want).allSatisfy { abs($0 - $1) <= 6 }, "\(name) at \(a) on patch \(i) (\(bare[i])) is \(got[i]); a screen shows \(want)")
        }
      }
      // all but clear: the footage under it keeps its highlights (taken through the screen's curve and back), and a
      // hundredth of white is all that's added (on a channel at nothing that's 13: a screen's curve is steep there)
      let faint = try await frame(try Self.doc(layer(0.01)))
      for i in under {
        let want = bare[i].map { FadeRenderTests.laid(255, 0.01, on: $0) }
        #expect(zip(faint[i], want).allSatisfy { abs($0 - $1) <= 3 }, "\(name) all but clear on patch \(i) (\(bare[i])): \(faint[i]); a screen shows \(want)")
      }
      let clearLayer = try await frame(try Self.doc(layer(0)))
      #expect(zip(clearLayer, bare).allSatisfy { p, q in zip(p, q).allSatisfy { abs($0 - $1) <= 1 } }, "\(name), clear, should change nothing: \(clearLayer) for \(bare)")
    }
    // a see-through text over the frame's middle: the patches it doesn't touch are as they were
    let text = try await frame(try Self.doc(["texts": [["lines": ["I"], "size": 40, "top": 70, "from": 0.0, "to": 2.0, "color": "#ffffff", "opacity": 0.5]]]))
    let unchangedCount = zip(text, bare).filter { p, q in
      zip(p, q).allSatisfy { abs($0 - $1) <= 1 }
    }.count
    #expect(unchangedCount >= 12, "a see-through text moved patches it isn't on: \(text) for \(bare)")
    // Blend with a picture that adds nothing (black on Screen and Lighten, white on Multiply and Darken) over the
    // whole frame: every patch as it was, the highlights not cut off and no colour moved
    let all: [String: Any] = ["in": 0.0, "out": 2.0, "from": 0.0, "x": 0.5, "y": 0.5, "size": 1.0]
    for (blend, picture) in [("screen", "black"), ("lighten", "black"), ("multiply", "white"), ("darken", "white")] {
      let got = try await frame(try Self.doc(["clipOverlays": [all.merging(["clip": picture, "blend": blend]) { $1 }]]))
      #expect(zip(got, bare).allSatisfy { p, q in zip(p, q).allSatisfy { abs($0 - $1) <= 2 } }, "\(blend) with \(picture) should leave the footage as it was: \(got) for \(bare)")
    }
  }

  @Test func aFreezeFrameOfAnHDRClipIsItsFootage() async throws {
    let root = try Self.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    for kind in [HDRClip.Kind.hlg, .sdr] {
      let clip = root.appendingPathComponent("clip-\(kind).mov"), still = root.appendingPathComponent("freeze-\(kind).jpg")
      try await HDRClip.write(clip, seconds: 1, kind: kind)
      let made = try #require(await Frames.freezeStill(clip, at: 0.5, rotate: 0))
      #expect(made.upright == CGSize(width: HDRClip.width, height: HDRClip.height))
      try made.jpeg.write(to: still)
      // the clip, then its still as the editor's Freeze puts it in (a photo piece)
      let d = try Self.doc(pieces: [["clip": "c", "in": 0.0, "out": 1.0, "pushIn": 0.0], ["clip": "still", "in": 0.0, "out": 1.0, "pushIn": 0.0]])
      let r = Renderer(d, media: ["c": clip, "still": still])
      let footage = try await r.frame(at: 0.5, scale: 1), frozen = try await r.frame(at: 1.5, scale: 1)
      #expect(Self.apart(footage, frozen) <= 3, "\(kind): the footage is \(Self.patches(footage)), its freeze frame \(Self.patches(frozen))")
    }
    // the edit's own quarter turn: an HDR clip's still (the reader's) is turned the way an ordinary clip's (the
    // still-maker's) is, the greys now down the right-hand side from black at the top to white at the bottom
    for kind in [HDRClip.Kind.hlg, .sdr] {
      let made = try #require(await Frames.freezeStill(root.appendingPathComponent("clip-\(kind).mov"), at: 0.5, rotate: 90))
      #expect(made.upright == CGSize(width: HDRClip.height, height: HDRClip.width), "\(kind), turned: \(made.upright)")
      let image = try #require(CGImageSourceCreateWithData(made.jpeg as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
      #expect(image.width == HDRClip.height && image.height == HDRClip.width)
      let top = Self.px(image, 135, 20)[0], low = Self.px(image, 135, 220)[0], bottom = Self.px(image, 135, 300)[0]
      #expect(top < 8 && bottom > 245 && low > top + 60 && low < bottom - 30, "\(kind), turned a quarter: the greys read \(top), \(low), \(bottom) down the right")
      #expect(Self.px(image, 45, 20)[0] > 150 && Self.px(image, 45, 20)[1] < 90, "\(kind), turned a quarter: red should be top left: \(Self.px(image, 45, 20))")
    }
    // a clip filmed upright (stored on its side): the still is upright too, the size its crop is measured in
    let turned = root.appendingPathComponent("turned.mov")
    try await HDRClip.write(turned, seconds: 1, turned: true)
    let made = try #require(await Frames.freezeStill(turned, at: 0.5, rotate: 0))
    #expect(made.upright == CGSize(width: HDRClip.height, height: HDRClip.width))
    let image = try #require(CGImageSourceCreateWithData(made.jpeg as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
    #expect(image.width == HDRClip.height && image.height == HDRClip.width)
    let read = try await Frames.deliveredStill(AVURLAsset(url: turned), at: 0.5)
    for (x, y) in Self.turnedPoints {
      #expect(zip(Self.px(image, x, y), Self.px(read, x, y)).allSatisfy { abs($0 - $1) <= 3 }, "the turned still at \(x),\(y): \(Self.px(image, x, y)) for \(Self.px(read, x, y))")
    }
    // (the points are on the patches: the greys rise down the right-hand side)
    #expect(Self.px(read, 135, 20)[0] < 5 && Self.px(read, 135, 300)[0] > 250 && Self.px(read, 135, 220)[0] > Self.px(read, 135, 100)[0] + 40)
  }

  /// The editor's preview: a player (and the still-maker) hands an HDR clip's frames over as they're stored, labelled
  /// Rec.709. Through HDRToneMap they're the frames the renderer reads.
  @Test(arguments: [HDRClip.Kind.hlg, .pq]) func thePreviewsToneMapGivesTheRenderersPicture(kind: HDRClip.Kind) async throws {
    let root = try Self.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let clip = root.appendingPathComponent("hdr.mov")
    try await HDRClip.write(clip, seconds: 1, kind: kind)
    let asset = AVURLAsset(url: clip)
    let transfer = try #require(await HDRToneMap.transfer(of: asset))
    #expect(transfer == (kind == .hlg ? .hlg : .pq))
    let d = try JSONDecoder().decode(EditDocument.self, from: Data(Self.plain.replacingOccurrences(of: #""out":2"#, with: #""out":1"#).utf8))
    let rendered = try await Renderer(d, media: ["c": clip]).frame(at: 0.5, scale: 1)

    // the frame as it's stored, labelled Rec.709 (what a player hands over), then mapped
    let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange])
    reader.add(output)
    #expect(reader.startReading())
    let stored = try #require(output.copyNextSampleBuffer().flatMap { CMSampleBufferGetImageBuffer($0) })
    let handed = CIImage(cvPixelBuffer: stored, options: [.colorSpace: HDRToneMap.rec709])
    func delivered(_ image: CIImage) throws -> CGImage {
      try #require(PictureColor.context.createCGImage(image, from: image.extent, format: .BGRA8, colorSpace: PictureColor.delivery))
    }
    let mapped = try delivered(HDRToneMap.mapped(handed, transfer))
    #expect(Self.apart(mapped, rendered) <= 4, "mapped, a player's frame is \(Self.patches(mapped)); the renderer's is \(Self.patches(rendered))")
    if kind == .hlg {
      #expect(Self.apart(try delivered(handed), rendered) > 20, "the test can't tell a mapped frame from one left as it's stored")
    }

    // the whole way, as a clip is played or grabbed on its own: the still-maker with the playback composition
    let composition = try #require(await HDRToneMap.playbackComposition(asset))
    let g = AVAssetImageGenerator(asset: asset)
    g.videoComposition = composition
    g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
    let grabbed = try await g.image(at: CMTime(seconds: 0.5, preferredTimescale: 600)).image
    #expect(Self.apart(grabbed, rendered) <= 4, "grabbed through the playback composition: \(Self.patches(grabbed)); the renderer's: \(Self.patches(rendered))")
  }

  /// A real iPhone clip (HLG or Dolby Vision), when VA_HDR_CLIP points at one: its frames as they're stored, through
  /// the table, are the frames the reader gives.
  @Test func aRealPhoneClipThroughTheTableIsTheReadersPicture() async throws {
    let path = ProcessInfo.processInfo.environment["VA_HDR_CLIP"] ?? ""
    if path.isEmpty { return }
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
    let transfer = try #require(await HDRToneMap.transfer(of: track), "not an HDR clip")
    let (natural, range) = try await track.load(.naturalSize, .timeRange)
    // the reader's frame as the file stores it (not turned), so the two line up pixel for pixel
    let comp = try await AVMutableVideoComposition.videoComposition(withPropertiesOf: asset)
    let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
    layer.setTransform(.identity, at: .zero)
    let instruction = AVMutableVideoCompositionInstruction()
    instruction.timeRange = range; instruction.layerInstructions = [layer]
    comp.instructions = [instruction]; comp.renderSize = natural
    comp.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2; comp.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2; comp.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
    let at = min(0.5, range.duration.seconds / 2)
    let read = try await SequentialReader.oneFrame(asset: asset, composition: comp, at: at, half: 1e-4)
    let reader = try AVAssetReader(asset: asset)
    reader.timeRange = CMTimeRange(start: .zero, end: CMTime(seconds: at + 0.5, preferredTimescale: 600))
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange])
    reader.add(output)
    #expect(reader.startReading())
    var stored: CVPixelBuffer?
    while let sb = output.copyNextSampleBuffer() {
      guard CMSampleBufferGetPresentationTimeStamp(sb).seconds <= at + 1e-4 else { break }
      if let b = CMSampleBufferGetImageBuffer(sb) { stored = b }
    }
    let mapped = HDRToneMap.mapped(CIImage(cvPixelBuffer: try #require(stored), options: [.colorSpace: HDRToneMap.rec709]), transfer)
    var out: CVPixelBuffer?
    CVPixelBufferCreate(nil, Int(natural.width), Int(natural.height), kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &out)
    let drawn = try #require(out)
    PictureColor.context.render(mapped, to: drawn, bounds: CGRect(origin: .zero, size: natural), colorSpace: HDRToneMap.rec709)
    CVPixelBufferLockBaseAddress(read, .readOnly); CVPixelBufferLockBaseAddress(drawn, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(read, .readOnly); CVPixelBufferUnlockBaseAddress(drawn, .readOnly) }
    let w = Int(natural.width), h = Int(natural.height), rowA = CVPixelBufferGetBytesPerRow(read), rowB = CVPixelBufferGetBytesPerRow(drawn)
    let a = CVPixelBufferGetBaseAddress(read)!.assumingMemoryBound(to: UInt8.self), b = CVPixelBufferGetBaseAddress(drawn)!.assumingMemoryBound(to: UInt8.self)
    var sum = 0
    for y in 0..<h { for x in 0..<w { for c in 0..<3 { sum += abs(Int(a[y * rowA + x * 4 + c]) - Int(b[y * rowB + x * 4 + c])) } } }
    let mean = Double(sum) / Double(w * h * 3)
    print("HDR: \(path): the table against the reader, \(mean) of 255 apart on average")
    #expect(mean < 1.5, "through the table a real clip's frame is \(mean) of 255 from the reader's on average")
  }

  @Test func anSDRClipNeedsNoToneMapAndATurnedHDRClipPlaysUpright() async throws {
    let root = try Self.folder()
    defer { try? FileManager.default.removeItem(at: root) }
    let sdr = root.appendingPathComponent("sdr.mov"), turned = root.appendingPathComponent("turned.mov")
    try await HDRClip.write(sdr, seconds: 1, kind: .sdr)
    try await HDRClip.write(turned, seconds: 1, turned: true)
    #expect(await HDRToneMap.transfer(of: AVURLAsset(url: sdr)) == nil)
    #expect(await HDRToneMap.playbackComposition(AVURLAsset(url: sdr)) == nil, "an SDR clip plays as it always has")
    let asset = AVURLAsset(url: turned)
    let composition = try #require(await HDRToneMap.playbackComposition(asset))
    #expect(composition.renderSize == CGSize(width: HDRClip.height, height: HDRClip.width), "upright: \(composition.renderSize)")
    let g = AVAssetImageGenerator(asset: asset)
    g.videoComposition = composition
    g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
    let grabbed = try await g.image(at: CMTime(seconds: 0.5, preferredTimescale: 600)).image
    let read = try await Frames.deliveredStill(asset, at: 0.5)
    #expect(grabbed.width == read.width && grabbed.height == read.height)
    for (x, y) in Self.turnedPoints {
      #expect(zip(Self.px(grabbed, x, y), Self.px(read, x, y)).allSatisfy { abs($0 - $1) <= 3 }, "turned, at \(x),\(y): \(Self.px(grabbed, x, y)) for \(Self.px(read, x, y))")
    }
  }
}
