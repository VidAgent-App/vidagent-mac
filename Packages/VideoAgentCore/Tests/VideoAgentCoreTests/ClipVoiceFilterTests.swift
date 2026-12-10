// Audio effects on a main-track clip: a voice filter on that piece's sound (`voiceFilter`, as an
// overlay's and a sound's on the lane), saved and read back, kept by a split, carried up to the overlay lane and back,
// handed to the lane's sound by Extract audio, never on a photo, and heard through in the saved video.
import AVFoundation
import Foundation
import Testing
@testable import VideoAgentCore

@Suite struct ClipVoiceFilterTests {
  static func edit() -> [String: Any] {
    ["format": ["width": 1080, "height": 1920, "fps": 30],
     "pieces": [["clip": "A", "in": 0.0, "out": 4.0], ["clip": "B", "in": 0.0, "out": 3.0], ["clip": "P", "in": 0.0, "out": 2.0]]]
  }

  @Test func itsSavedReadBackAndOnlyOnThatPiece() throws {
    var cut = TimelineCut(edit: Self.edit(), photos: ["P"], sourceLength: ["A": 9, "B": 9])
    #expect(cut.pieceVoiceFilter(0) == nil)
    cut.setPieceVoiceFilter(0, "echo")
    #expect(cut.pieceVoiceFilter(0) == "echo" && cut.pieceVoiceFilter(1) == nil, "that piece's sound alone")
    cut.setPieceVoiceFilter(2, "echo")
    #expect(cut.pieceVoiceFilter(2) == nil, "a photo has no sound")
    cut.setPieceVoiceFilter(1, "nope")
    #expect(cut.pieceVoiceFilter(1) == nil, "a filter this build doesn't know is none")
    cut.setPieceVoiceFilter(1, "robot")                 // (a Voice character is a voice filter too)
    let saved = cut.apply(to: Self.edit())
    let list = try #require(saved["pieces"] as? [[String: Any]])
    #expect(list[0]["voiceFilter"] as? String == "echo" && list[1]["voiceFilter"] as? String == "robot" && list[2]["voiceFilter"] == nil)
    let back = TimelineCut(edit: saved, photos: ["P"], sourceLength: ["A": 9, "B": 9])
    #expect(back.pieceVoiceFilter(0) == "echo" && back.pieceVoiceFilter(1) == "robot")
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: saved))
    #expect(doc.pieces[0].voiceFilter == "echo", "the render reads it")
    cut.setPieceVoiceFilter(0, nil)
    #expect((cut.apply(to: Self.edit())["pieces"] as? [[String: Any]])?[0]["voiceFilter"] == nil, "Original takes it off")
  }

  @Test func aSplitKeepsItOnBothHalvesAndExtractAudioHandsItToTheSound() throws {
    var cut = TimelineCut(edit: Self.edit(), photos: ["P"], sourceLength: ["A": 9, "B": 9])
    cut.setPieceVoiceFilter(0, "echo")
    let split = cut.split(at: 2)
    #expect(split)
    #expect(cut.pieceVoiceFilter(0) == "echo" && cut.pieceVoiceFilter(1) == "echo")
    let extracted = cut.extractAudio(0)
    let t = try #require(extracted)
    #expect(cut.tracks[t].filter == "echo" && cut.pieceVoiceFilter(0) == nil, "its filter goes with its sound, as an overlay's")
  }

  @Test func itGoesUpToTheOverlayLaneAndBack() throws {
    var cut = TimelineCut(edit: Self.edit(), photos: ["P"], sourceLength: ["A": 9, "B": 9])
    cut.setPieceVoiceFilter(1, "echo")
    #expect(!cut.leftOffOverlay(1).contains("Audio effects"))
    let lifted = cut.movePieceToOverlay(1, upright: TimelineCutFreezeTests.upright)
    let j = try #require(lifted)
    #expect(cut.clipOverlays[j].voiceFilter == "echo", "carried up")
    #expect(!cut.leftOffMainTrack(j).contains("Audio effects"), "a main clip has Audio effects now")
    let down = cut.moveOverlayToMainTrack(j, upright: TimelineCutFreezeTests.upright)
    let i = try #require(down)
    #expect(cut.pieceVoiceFilter(i) == "echo", "and back down")
  }

  /// Half a second of a 440 Hz tone, then silence: with Echo on the clip, its tone comes back after it stops.
  @Test func itsHeardThroughTheFilterInTheSavedVideo() async throws {
    let sr = 48_000.0
    let samples = (0..<96_000).map { i -> Float in i < 24_000 ? Float(sin(2 * .pi * 440 * Double(i) / sr) * 0.5) : 0 }
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("clip-voice-filter-\(UUID().uuidString).wav")
    defer { try? FileManager.default.removeItem(at: url) }
    try AudioDecoder.writeWAV(MonoAudio(sampleRate: sr, samples: samples), to: url)
    func mix(_ filter: String?) async throws -> [Float] {
      let extra = filter.map { #","voiceFilter":"\#($0)""# } ?? ""
      let doc = try JSONDecoder().decode(EditDocument.self, from: Data((#"{"pieces":[{"clip":"v","in":0,"out":2"# + extra + "}]}").utf8))
      return try await VoiceBuilder(doc: doc, asset: { _ in AVURLAsset(url: url) }).build().samples
    }
    func peak(_ m: [Float], _ a: Double, _ b: Double) -> Float { m[Int(a * sr)..<Int(b * sr)].map(abs).max() ?? 0 }
    let dry = try await mix(nil), wet = try await mix("echo")
    #expect(peak(dry, 0.1, 0.4) > 0.05 && peak(wet, 0.1, 0.4) > 0.05, "the tone isn't heard")
    #expect(peak(dry, 0.6, 0.85) < 0.005, "without a filter it's silent after the tone: \(peak(dry, 0.6, 0.85))")
    #expect(peak(wet, 0.6, 0.85) > 0.01, "Echo should bring the tone back after it stops: \(peak(wet, 0.6, 0.85))")
  }
}
