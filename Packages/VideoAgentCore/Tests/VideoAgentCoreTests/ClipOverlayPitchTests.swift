// Change audio pitch on an overlay: its sound's pitch following its speed (`changePitch`, a piece's), kept in the
// edit and read back, none on a photo, carried up and down between the main track and the lane; and heard in the
// saved video's sound: at 2x an octave up, where it keeps its pitch without it.
import Testing
import Foundation
import AVFoundation
@testable import VideoAgentCore

@Suite(.media) struct ClipOverlayPitchTests {
  private static func edit() -> [String: Any] {
    ["format": ["width": 1080, "height": 1920, "fps": 30], "pieces": [["clip": "A", "in": 0.0, "out": 4.0], ["clip": "B", "in": 0.0, "out": 4.0]]]
  }

  @Test func itsKeptAndCarried() throws {
    var cut = TimelineCut(edit: Self.edit(), photos: ["P"])
    let made = cut.addClipOverlay("V", length: 6, photo: false, aspect: 9.0 / 16, at: 1)
    let i = try #require(made)
    cut.setClipOverlayChangePitch(i, true)
    let saved = cut.apply(to: Self.edit())
    #expect((saved["clipOverlays"] as? [[String: Any]])?[i]["changePitch"] as? Bool == true)
    #expect(TimelineCut(edit: saved, photos: ["P"], sourceLength: ["V": 6]).clipOverlays[i].changePitch)
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: saved))
    #expect(doc.clipOverlays[i].changePitch == true)
    cut.setClipOverlayChangePitch(i, false)
    #expect((cut.apply(to: Self.edit())["clipOverlays"] as? [[String: Any]])?[i]["changePitch"] == nil)
    let pMade = cut.addClipOverlay("P", length: 3, photo: true, at: 0)
    let p = try #require(pMade)
    cut.setClipOverlayChangePitch(p, true)
    #expect(!cut.clipOverlays[p].changePitch, "a photo has no sound")
    // Replace with a photo drops it
    cut.setClipOverlayChangePitch(i, true)
    let replaced = cut.replaceClipOverlay(i, with: "P", length: 3, photo: true, aspect: 1, was: 0.5)
    #expect(replaced && !cut.clipOverlays[i].changePitch)
    // up and down with a clip at 2x, its pitch following
    var lane = TimelineCut(edit: Self.edit())
    lane.setSpeed(1, 2)
    lane.setChangePitch(1, true)
    #expect(!lane.leftOffOverlay(1).contains("Change audio pitch"))
    let upMade = lane.movePieceToOverlay(1, upright: CGSize(width: 1080, height: 1920))
    let up = try #require(upMade)
    #expect(lane.clipOverlays[up].changePitch && lane.clipOverlays[up].speed == 2)
    let downMade = lane.moveOverlayToMainTrack(up, upright: CGSize(width: 1080, height: 1920))
    let down = try #require(downMade)
    #expect(lane.pieces[down].changePitch)
  }

  /// A 440 Hz tone on an overlay at 2x: about 440 crossings up a second with its pitch kept, about 880 with it following.
  @Test func itsHeardInTheSavedVideo() async throws {
    let sr = 48_000.0
    let samples = (0..<96_000).map { i -> Float in Float(sin(2 * .pi * 440 * Double(i) / sr) * 0.5) }
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("overlay-pitch-\(UUID().uuidString).wav")
    defer { try? FileManager.default.removeItem(at: url) }
    try AudioDecoder.writeWAV(MonoAudio(sampleRate: sr, samples: samples), to: url)
    func ups(_ pitch: Bool) async throws -> Int {
      let json = #"{"pieces":[{"clip":"v","in":0,"out":2}],"audio":{"muteClips":true},"clipOverlays":["#
        + #"{"clip":"o","in":0,"out":2,"from":0,"x":0.5,"y":0.5,"size":0.5,"speed":2"# + (pitch ? #","changePitch":true"# : "") + "}]}"
      let doc = try JSONDecoder().decode(EditDocument.self, from: Data(json.utf8))
      let mix = try await VoiceBuilder(doc: doc, asset: { _ in AVURLAsset(url: url) }).build().samples
      let part = Array(mix[Int(0.3 * sr)..<Int(0.6 * sr)])
      return zip(part, part.dropFirst()).filter { $0 <= 0 && $1 > 0 }.count
    }
    let kept = try await ups(false), following = try await ups(true)
    #expect(kept > 100 && kept < 165, "kept: \(kept) crossings in 0.3 s")
    #expect(following > 230 && following < 300, "following its speed it should be an octave up: \(following) crossings in 0.3 s")
  }
}
