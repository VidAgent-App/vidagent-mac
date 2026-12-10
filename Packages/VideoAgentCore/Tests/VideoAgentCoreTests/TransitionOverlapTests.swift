import Testing
import Foundation
import AVFoundation
import CoreImage
@testable import VideoAgentCore

/// A blending transition straddles its cut, with both shots still moving: the outgoing one runs
/// on past its end from its footage beyond the trim, the incoming one starts before its start from its footage ahead of
/// it, and a file with no more footage that way holds its last (or first) frame.
@Suite(.serialized) struct TransitionOverlapTests {
  private func document(_ json: String) throws -> EditDocument { try JSONDecoder().decode(EditDocument.self, from: Data(json.utf8)) }

  @Test func aBlendingTransitionIsCentredOnItsCut() throws {
    let doc = try document(#"{"format":{"fps":20},"pieces":[{"clip":"a","in":0,"out":1},{"clip":"b","in":0,"out":1}],"transitions":[{"at":1,"kind":"fade","dur":0.4}]}"#)
    let r = Renderer(doc, media: [:])
    #expect(r.transition(at: 0.79) == nil, "a 0.4 s Dissolve at 1 s starts 0.2 s before the cut")
    let first = try #require(r.transition(at: 0.8))
    #expect(first.before && abs(first.p) < 1e-9)
    let middle = try #require(r.transition(at: 1))
    #expect(!middle.before && abs(middle.p - 0.5) < 1e-9, "the cut is the blend's middle")
    #expect(r.transition(at: 1.2) == nil, "and it's over 0.2 s after it: the video's length doesn't change")
    // the peaking kinds were centred already
    let flash = Renderer(try document(#"{"format":{"fps":20},"pieces":[{"clip":"a","in":0,"out":1},{"clip":"b","in":0,"out":1}],"transitions":[{"at":1,"kind":"flash","dur":0.4}]}"#), media: [:])
    #expect(flash.transition(at: 0.85) != nil && flash.transition(at: 1.25) == nil)
  }

  @Test func aBlendNeverReachesPastTheMiddleOfAShortPiece() throws {
    // A 0.2 s piece b, then a 1 s Dissolve into c: capped at half the shorter clip, 0.1 s, it runs 0.05 s either side
    // of the cut, not 0.5 s (which would blend a's last frames into c, b popping in on top)
    let doc = try document(#"{"format":{"fps":20},"pieces":[{"clip":"a","in":0,"out":1},{"clip":"b","in":0,"out":0.2},{"clip":"c","in":0,"out":1}],"transitions":[{"at":1.2,"kind":"fade","dur":1}]}"#)
    let r = Renderer(doc, media: [:])
    #expect(r.transition(at: 1.1) == nil, "b's frames before the blend are b's alone")
    let start = try #require(r.transition(at: 1.15))
    #expect(abs(start.p) < 1e-9 && r.transitionPartner(at: 1.18)?.clip == "c")
    #expect(r.transition(at: 1.26) == nil)
  }

  @Test func theOtherShotRunsOnAtItsSpeedEitherSideOfTheCut() throws {
    let doc = try document(#"{"format":{"fps":20},"pieces":[{"clip":"a","in":2,"out":3},{"clip":"b","in":5,"out":6.8,"speed":2}],"transitions":[{"at":1,"kind":"fade","dur":0.4}]}"#)
    let r = Renderer(doc, media: [:])
    // (b 0.9 s on the timeline: the cap at the cut, half the shorter clip, is 0.4 s, the transition's own length)
    // before the cut the other shot is the incoming one, from before its in point (at its speed, 2×)
    let before = try #require(r.transitionPartner(at: 0.9))
    #expect(before.incoming && before.clip == "b")
    #expect(abs(before.time - (5 - 0.1 * 2)) < 0.02, "incoming at 0.1 s before the cut: \(before.time)")
    // after it, the outgoing one, past its out point: still moving
    let after = try #require(r.transitionPartner(at: 1.1)), later = try #require(r.transitionPartner(at: 1.15))
    #expect(!after.incoming && after.clip == "a")
    #expect(abs(after.time - 3.1) < 0.02, "outgoing 0.1 s past the cut: \(after.time)")
    #expect(later.time > after.time + 0.04, "the outgoing shot keeps moving, it isn't its last frame held")
    #expect(r.transitionPartner(at: 1.25) == nil)
  }

  @Test func aSavedChunkFromBeforeIsDrawnAgain() throws {
    let doc = try document(#"{"format":{"fps":20},"pieces":[{"clip":"a","in":0,"out":1},{"clip":"b","in":0,"out":1}],"transitions":[{"at":1,"kind":"fade","dur":0.4}]}"#)
    let r = Renderer(doc, media: [:])
    // (frames 17 and 22: 0.85 s and 1.1 s, either side of the cut; frame 25, 1.25 s, after the blend)
    let incoming = ChunkedRender.descriptor(doc, renderer: r, frame: 17, graphicsKey: "")
    let outgoing = ChunkedRender.descriptor(doc, renderer: r, frame: 22, graphicsKey: "")
    #expect(incoming.contains("|overlap:v1|incoming"))
    #expect(outgoing.contains("|overlap:v1|outgoing"), "the frames after the cut were drawn from a held frame before: their key changes")
    #expect(!ChunkedRender.descriptor(doc, renderer: r, frame: 25, graphicsKey: "").contains("overlap"))
    // before the cut it reads the incoming clip, so the frame depends on it
    #expect(ChunkedRender.sourceDependencies(doc, renderer: r, at: 0.85) == ["a", "b"])
  }

  @Test func theIncomingClipsAutoReframeIsInTheKeyBeforeTheCut() throws {
    func key(_ reframe: String) throws -> String {
      let doc = try document(#"{"format":{"fps":20},"pieces":[{"clip":"a","in":0,"out":1},{"clip":"b","in":0,"out":1,"reframe":{"path":[[0,\#(reframe),120],[1,90,120]]}}],"transitions":[{"at":1,"kind":"fade","dur":0.4}]}"#)
      return ChunkedRender.descriptor(doc, renderer: Renderer(doc, media: [:]), frame: 17, graphicsKey: "")
    }
    #expect(try key("90") != key("300"), "moving the incoming clip's Auto reframe changes the frames that blend into it")
  }

  /// A wipe from the left: the incoming shot on the right, the outgoing one on the left, so each can be seen alone.
  /// Clip a turns from red to magenta at 1.45 s, past the piece's out point (1.4 s); clip b is blue until 0.9 s and green
  /// after, before the piece's in point (1 s). The cut is at 1.2 s.
  @Test(.media, arguments: [false, true]) func bothShotsKeepMovingThroughTheBlend(saved: Bool) async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("transition-overlap-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let a = try await movie(root, "a", [(1, 0, 0, 1.45), (1, 0, 1, 0.95)])
    let b = try await movie(root, "b", [(0, 0, 1, 0.9), (0, 1, 0, 1.3)])
    let doc = try document(#"{"format":{"width":160,"height":90,"fps":20},"pieces":[{"clip":"a","in":0.2,"out":1.4},{"clip":"b","in":1,"out":2.2}],"transitions":[{"at":1.2,"kind":"wipe","dur":0.6}]}"#)
    let frames = try await frames(doc, media: ["a": a, "b": b], at: [1.05, 1.35], saved: saved, root: root)
    let incoming = pixel(frames[0], 155, 45), outgoing = pixel(frames[1], 4, 45)
    #expect(incoming[2] > 200 && incoming[1] < 60, "0.15 s before the cut the incoming shot shows its footage from before its in point (blue), not its first frame (green): \(incoming)")
    #expect(outgoing[0] > 200 && outgoing[2] > 200, "0.15 s after the cut the outgoing shot shows its footage past its out point (magenta), not its last frame (red): \(outgoing)")
  }

  @Test(.media, arguments: [false, true]) func aClipWithNoFootagePastItsTrimHoldsItsLastFrame(saved: Bool) async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("transition-overlap-end-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let a = try await movie(root, "a", [(1, 0, 0, 0.8), (1, 0, 1, 1.2)])
    let b = try await movie(root, "b", [(0, 1, 0, 1.5)])
    // a runs to its file's end (2 s), b starts at its file's start: neither has anything the other side of the cut
    // (both pieces 1.2 s, so the cap at the cut is the wipe's own 0.6 s)
    let doc = try document(#"{"format":{"width":160,"height":90,"fps":20},"pieces":[{"clip":"a","in":0.8,"out":2},{"clip":"b","in":0,"out":1.2}],"transitions":[{"at":1.2,"kind":"wipe","dur":0.6}]}"#)
    let frames = try await frames(doc, media: ["a": a, "b": b], at: [1.05, 1.35], saved: saved, root: root)
    let incoming = pixel(frames[0], 155, 45), outgoing = pixel(frames[1], 4, 45)
    #expect(incoming[1] > 200 && incoming[0] < 60, "the incoming shot's first frame, held: \(incoming)")
    #expect(outgoing[0] > 200 && outgoing[2] > 200, "the outgoing shot's last frame, held (never black): \(outgoing)")
  }

  // MARK: helpers

  /// Single frames (`frame(at:)`), or frames of a saved video (the render's own reading, frame by frame).
  private func frames(_ doc: EditDocument, media: [String: URL], at times: [Double], saved: Bool, root: URL) async throws -> [CGImage] {
    let r = Renderer(doc, media: media)
    guard saved else {
      var out: [CGImage] = []
      for t in times { out.append(try await r.frame(at: t, scale: 1)) }
      return out
    }
    let file = root.appendingPathComponent("saved.mov")
    var options = RenderOptions(); options.audio = false
    _ = try await r.render(to: file, options: options)
    var out: [CGImage] = []
    // (the middle of the output frame, as a viewer sees it)
    for t in times { out.append(try await Frames.deliveredStill(AVURLAsset(url: file), at: t + 0.025)) }
    return out
  }

  /// A video of plain colours one after another, each for its seconds, at 20 a second.
  private func movie(_ root: URL, _ name: String, _ colours: [(CGFloat, CGFloat, CGFloat, Double)]) async throws -> URL {
    var media: [String: URL] = [:], pieces: [String] = []
    for (i, c) in colours.enumerated() {
      let url = root.appendingPathComponent("\(name)\(i).png")
      try writePhoto(url, red: c.0, green: c.1, blue: c.2)
      media["p\(i)"] = url
      pieces.append(#"{"clip":"p\#(i)","in":0,"out":\#(c.3),"pushIn":0}"#)
    }
    let out = root.appendingPathComponent("\(name).mov")
    var options = RenderOptions(); options.audio = false
    let doc = try document(#"{"format":{"width":160,"height":90,"fps":20},"pieces":[\#(pieces.joined(separator: ","))]}"#)
    _ = try await Renderer(doc, media: media).render(to: out, options: options)
    return out
  }

  private func pixel(_ frame: CGImage, _ x: Int, _ y: Int) -> [UInt8] {
    var rgba = [UInt8](repeating: 0, count: 4)
    PictureColor.context.render(CIImage(cgImage: frame), toBitmap: &rgba, rowBytes: 4,
      bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBA8, colorSpace: PictureColor.delivery)
    return rgba
  }

  private func writePhoto(_ url: URL, red: CGFloat, green: CGFloat, blue: CGFloat) throws {
    let context = try #require(CGContext(data: nil, width: 160, height: 90, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(CGColor(red: red, green: green, blue: blue, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 160, height: 90))
    try Frames.writePNG(#require(context.makeImage()), to: url)
  }
}
