// Freezes as frozen photo blocks on the overlay lane: a photo overlay whose still isn't made yet (its clip a name no
// file has, `frozen` naming the clip and moment) is a photo on the timeline, listed for the editor to make, and drawn
// by the renderer from its clip's frame, its label marks on it.
import Testing
import Foundation
import AVFoundation
import CoreGraphics
@testable import VideoAgentCore

@Suite(.media) struct FrozenStillTests {
  static let still = "still-talk-800"
  static func overlay(marks: [[String: Any]]? = nil) -> [String: Any] {
    var o: [String: Any] = ["clip": still, "in": 0.0, "out": 0.6, "from": 0.1, "x": 0.5, "y": 0.5, "size": 1.0,
                            "frozen": ["clip": "talk", "t": 0.8, "still": still]]
    o["highlights"] = marks
    return o
  }
  static func edit(marks: [[String: Any]]? = nil) -> [String: Any] {
    ["format": ["width": 180, "height": 320, "fps": 30], "pieces": [["clip": "talk", "in": 0.0, "out": 0.9]], "clipOverlays": [overlay(marks: marks)]]
  }

  /// On the timeline: a photo however the project's files read, as long as it shows; the editor's list of stills to make
  /// has it while the video lacks it (once, and not once it's there); its marks come back as the edit has them.
  @Test func aFrozenStillIsAPhotoTheEditorMakes() throws {
    let marks: [[String: Any]] = [["kind": "highlighter", "box": [20, 100, 160, 140], "at": 0.1]]
    let c = TimelineCut(edit: Self.edit(marks: marks), sourceLength: ["talk": 1])
    let o = try #require(c.clipOverlays.first)
    #expect(o.photo && o.a == 0 && o.b == 0.6 && o.length == 0.6)
    let make = c.stillsToMake(have: ["talk"])
    #expect(make.count == 1 && make[0].still == Self.still && make[0].frame.clip == "talk" && make[0].frame.t == 0.8)
    #expect(c.stillsToMake(have: ["talk", Self.still]).isEmpty)
    #expect(c.stillsToMake(have: []).isEmpty, "nothing to make it from")
    #expect(c.clipOverlayMarks(0, edit: Self.edit(marks: marks)).map(\.kind) == [.highlighter])
    // the editor's own Freeze still (a photo it keeps) is a photo too, and nothing to make
    var own = Self.edit(); var ov = Self.overlay(); ov["clip"] = "freeze-1"; ov["frozen"] = ["clip": "talk", "t": 0.8, "still": "freeze-1"]
    own["clipOverlays"] = [ov]
    let c2 = TimelineCut(edit: own, photos: ["freeze-1"], sourceLength: ["talk": 1])
    #expect(c2.clipOverlays[0].photo && c2.stillsToMake(have: ["talk", "freeze-1"]).isEmpty)
    // the marks survive a save of the cut (carried with the overlay, as a photo piece's are)
    var moved = c; moved.clipOverlays[0].from = 0.2
    let out = moved.apply(to: Self.edit(marks: marks))
    let saved = try #require((out["clipOverlays"] as? [[String: Any]])?.first)
    #expect((saved["highlights"] as? [Any])?.count == 1 && saved["from"] as? Double == 0.2)
  }

  /// The decoder keeps an overlay's marks (one that isn't a mark left out, not the rest) and the still of a frame.
  @Test func theMarksAndTheFrameAreRead() throws {
    let marks: [[String: Any]] = [["kind": "outline", "box": [1, 2, 3, 4]], ["kind": 7], ["kind": "oval", "words": "SEA SALT"]]
    let doc = try EditDocument.decode(JSONSerialization.data(withJSONObject: Self.edit(marks: marks)))
    let o = try #require(doc.clipOverlays.first)
    #expect(o.highlights?.map(\.kind) == [.outline, .marker, .oval])
    #expect(o.stillOfFrame == EditDocument.Frozen(clip: "talk", t: 0.8, still: Self.still))
  }

  /// The saved video: the still is the clip's frame at its moment (white, where the main track under it is black), and
  /// its highlighter is laid on it where the still's pixels put it.
  @Test func theRendererDrawsTheFrameAndItsMarks() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("frozen-still-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent("talk.mov")
    try await Self.writeBlackThenWhite(file)
    let marks: [[String: Any]] = [["kind": "highlighter", "box": [20, 100, 160, 140], "at": -1, "enter": "none"]]
    let doc = try EditDocument.decode(JSONSerialization.data(withJSONObject: Self.edit(marks: marks)))
    let r = Renderer(doc, media: ["talk": file])
    let under = try await r.frame(at: 0.05, scale: 1)                  // (before it: the main track's black)
    let over = try await r.frame(at: 0.3, scale: 1)
    let dark = ShapeMaskTests.pixel(under, 90, 60), white = ShapeMaskTests.pixel(over, 90, 60), band = ShapeMaskTests.pixel(over, 90, 120)
    #expect(dark[0] < 40, "the main track before the still: \(dark)")
    #expect(white[0] > 200 && white[2] > 200, "the still is the clip's frame at 0.8 s (white): \(white)")
    #expect(band[0] > 200 && band[2] < band[0] - 60, "the highlighter on the still: \(band)")
  }

  /// A 1-second 180×320 clip: black for its first half, white for its second. Picture only.
  static func writeBlackThenWhite(_ url: URL) async throws {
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
      memset(CVPixelBufferGetBaseAddress(pb!)!, f < fps / 2 ? 0 : 255, CVPixelBufferGetBytesPerRow(pb!) * h)
      CVPixelBufferUnlockBaseAddress(pb!, [])
      guard adaptor.append(pb!, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps))) else {
        throw writer.error ?? RenderError("video append failed")
      }
    }
    vIn.markAsFinished()
    await writer.finishWriting()
    if writer.status != .completed { throw writer.error ?? RenderError("writer didn't finish") }
  }
}
