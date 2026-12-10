// Smooth slow-mo on an overlay: an overlay's `smooth` (a piece's: Faster process or Better quality) kept in the edit
// at any speed and read back, none on a photo, carried up and down with a clip; and in the saved video a slowed
// overlay's frames made between its footage's own, where without it each is held; the chunk's key follows it.
import Testing
import Foundation
import CoreImage
import AVFoundation
@testable import VideoAgentCore

@Suite(.serialized, .media) struct ClipOverlaySmoothTests {
  typealias Base = ClipOverlayRenderTests

  private static func edit(_ b: [String: Any] = [:]) -> [String: Any] {
    var second: [String: Any] = ["clip": "B", "in": 0.0, "out": 6.0]
    for (k, v) in b { second[k] = v }
    return ["format": ["width": 1080, "height": 1920, "fps": 30], "pieces": [["clip": "A", "in": 0.0, "out": 6.0], second]]
  }

  @Test func itsKeptAndCarried() throws {
    var cut = TimelineCut(edit: Self.edit(), photos: ["P"], sourceLength: ["V": 4])
    let made = cut.addClipOverlay("V", length: 4, photo: false, aspect: 9.0 / 16, at: 1)
    let i = try #require(made)
    let set = cut.setClipOverlaySmooth(i, .flow)
    #expect(set && cut.clipOverlays[i].smooth == .flow && !cut.clipOverlays[i].slowed)
    var saved = cut.apply(to: Self.edit())
    #expect((saved["clipOverlays"] as? [[String: Any]])?[i]["smooth"] as? String == "flow")
    var doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: saved))
    #expect(doc.clipOverlays[i].smooth == "flow" && doc.clipOverlays[i].smoothing == nil, "at 1x nothing is made")
    // slowed: it's on, read back by the editor and by the render's document
    cut.setClipOverlaySpeed(i, 0.5)
    #expect(cut.clipOverlays[i].smooth == .flow && cut.clipOverlays[i].slowed, "Speed keeps it")
    saved = cut.apply(to: Self.edit())
    #expect(TimelineCut(edit: saved, photos: ["P"], sourceLength: ["V": 4]).clipOverlays[i].smooth == .flow)
    doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: saved))
    #expect(doc.clipOverlays[i].smoothing == .flow && doc.clipOverlays[i].smoothing(atSource: 1) == .flow && cut.clipOverlay(i)?.smoothing == .flow)
    // along a curve: only where it's under 1x (its fast stretches keep the footage's own frames)
    _ = cut.setClipOverlayCurve(i, curve: SpeedCurve(points: [[0, 0.5], [0.4, 0.5], [0.6, 4], [1, 4]]))
    let curved = try #require(cut.clipOverlay(i))
    #expect(cut.clipOverlays[i].smooth == .flow && cut.clipOverlays[i].slowed)
    #expect(curved.smoothing(atSource: 0.5) == .flow && curved.smoothing(atSource: 3.5) == nil)
    // a way nobody knows is none, for both
    var odd = saved
    odd["clipOverlays"] = [["clip": "V", "in": 0.0, "out": 4.0, "from": 1.0, "x": 0.5, "y": 0.5, "size": 0.5, "speed": 0.5, "smooth": "warp"]]
    #expect(TimelineCut(edit: odd, sourceLength: ["V": 4]).clipOverlays[0].smooth == nil)
    #expect(try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: odd)).clipOverlays[0].smoothing == nil)
    // off; a split's halves and a duplicate keep it; a photo has none, and Replace by a photo drops it
    _ = cut.setClipOverlaySmooth(i, nil)
    #expect((cut.apply(to: Self.edit())["clipOverlays"] as? [[String: Any]])?[i]["smooth"] == nil)
    _ = cut.setClipOverlaySmooth(i, .blend)
    let dMade = cut.duplicateClipOverlay(i)
    let dup = try #require(dMade)
    #expect(cut.clipOverlays[dup].smooth == .blend)
    let rMade = cut.splitClipOverlay(i, at: cut.clipOverlays[i].from + 1)
    let r = try #require(rMade)
    #expect(cut.clipOverlays[i].smooth == .blend && cut.clipOverlays[r].smooth == .blend)
    let pMade = cut.addClipOverlay("P", length: 3, photo: true, at: 0)
    let p = try #require(pMade)
    let onPhoto = cut.setClipOverlaySmooth(p, .blend)
    #expect(!onPhoto && cut.clipOverlays[p].smooth == nil)
    let aPhoto = cut.replaceClipOverlay(i, with: "P", length: 3, photo: true, aspect: 1, was: 0.5)
    #expect(aPhoto && cut.clipOverlays[i].smooth == nil)
    // a clip's Optical flow (Video quality) makes the same frames: it goes up as Better quality
    var flowing = TimelineCut(edit: Self.edit(["speed": 0.5]), sourceLength: ["A": 9, "B": 9])
    var q = EditDocument.Quality(); q.flow = 60
    flowing.setQuality(1, q)
    #expect(flowing.leftOffOverlay(1) == [])
    let fMade = flowing.movePieceToOverlay(1, upright: CGSize(width: 1080, height: 1920))
    let f = try #require(fMade)
    #expect(flowing.clipOverlays[f].smooth == .flow && flowing.clipOverlays[f].quality == nil)
    // up and down with a slowed clip
    var lane = TimelineCut(edit: Self.edit(["speed": 0.5, "smooth": "flow"]), sourceLength: ["A": 9, "B": 9])
    #expect(lane.leftOffOverlay(1) == [])
    let upMade = lane.movePieceToOverlay(1, upright: CGSize(width: 1080, height: 1920))
    let up = try #require(upMade)
    #expect(lane.clipOverlays[up].smooth == .flow && lane.clipOverlays[up].speed == 0.5)
    let downMade = lane.moveOverlayToMainTrack(up, upright: CGSize(width: 1080, height: 1920))
    let down = try #require(downMade)
    #expect(lane.pieces[down].smooth == .flow)
  }

  /// A square moving 8 px a frame on an overlay the size of the frame, slowed to 0.25x: off, each of its frames is held
  /// four times; with Smooth slow-mo three of every four frames are made between two of the footage's.
  @Test func itMakesInBetweenFramesInTheSavedVideo() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("overlay-smooth-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let bg = root.appendingPathComponent("bg.png")
    try Base.writePhoto(bg, r: 0, g: 0, b: 1)
    let square = try await SpeedRangeTests.movingSquareClip()
    defer { try? FileManager.default.removeItem(at: square) }
    let media = ["bg": bg, "c": square]
    func doc(_ smooth: String?, speed: Double = 0.25) throws -> EditDocument {
      var o: [String: Any] = ["clip": "c", "in": 0.0, "out": 0.4, "from": 0.0, "x": 0.5, "y": 0.5, "size": 1.0, "speed": speed]
      o["smooth"] = smooth
      return try Base.doc(o)
    }
    func centres(_ smooth: String?, chunked: Bool = false) async throws -> [Double] {
      let out = root.appendingPathComponent("\(smooth ?? "off")\(chunked ? "-chunked" : "").mp4")
      var options = RenderOptions(); options.audio = false
      if chunked { _ = try await ChunkedRender.render(try doc(smooth), media: media, to: out, chunkDir: root.appendingPathComponent("chunks-\(smooth ?? "off")"), workers: 1) }
      else { _ = try await Renderer(try doc(smooth), media: media).render(to: out, options: options) }
      let gen = AVAssetImageGenerator(asset: AVURLAsset(url: out))
      gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
      var xs: [Double] = []
      for i in 0..<44 { xs.append(SpeedRangeTests.squareCentre(try await gen.image(at: CMTime(value: CMTimeValue(i * 2 + 1), timescale: 60)).image)) }
      return xs
    }
    let off = try await centres(nil), blend = try await centres("blend"), flow = try await centres("flow"), parts = try await centres("blend", chunked: true)
    var positions: [Double] = []
    for x in off where positions.allSatisfy({ abs($0 - x) > 1.5 }) { positions.append(x) }
    func between(_ xs: [Double]) -> Int { xs.filter { x in positions.allSatisfy { abs($0 - x) > 1.5 } }.count }
    print("overlay smooth slow-mo, square centres: off \(off.map { Int($0.rounded()) })\n  blend \(blend.map { Int($0.rounded()) })\n  flow \(flow.map { Int($0.rounded()) })")
    #expect(positions.count <= 12, "off: its footage's own frames, each held: \(positions.count) places")
    for (name, xs) in [("blend", blend), ("flow", flow), ("blend, in chunks", parts)] {
      #expect(between(xs) >= 25, "\(name): three of every four frames made between: \(between(xs))")
      #expect(zip(xs, xs.dropFirst()).allSatisfy { $1 >= $0 - 0.75 }, "\(name) goes back: \(xs)")
    }
    // the chunk's key: a slowed frame's changes with it on, off and its way; at normal speed it keys as without it
    func key(_ d: EditDocument, _ frame: Int = 7) -> String {
      let r = d.resolvingPhotos(media)
      return ChunkedRender.descriptor(r, renderer: Renderer(r, media: media), frame: frame, graphicsKey: "")
    }
    #expect(try key(doc("blend")) != key(doc(nil)) && key(doc("blend")) != key(doc("flow")))
    // (how, and where between two of its footage's frames: 7 frames in at 0.25x is footage second 7 / 120)
    #expect(try key(doc("blend"), 7).contains("|smooth:blend@" + String(format: "%.5f", 7.0 / 120)) && !key(doc(nil), 7).contains("|smooth:"))
    #expect(try key(doc("flow"), 8).contains("|smooth:flow@" + String(format: "%.5f", 8.0 / 120)))
    #expect(try key(doc("blend", speed: 1)) == key(doc(nil, speed: 1)), "at 1x nothing is made")
  }
}
