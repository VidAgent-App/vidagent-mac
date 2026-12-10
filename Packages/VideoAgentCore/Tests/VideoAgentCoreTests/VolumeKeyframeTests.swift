// Volume keyframes: on a sound on the audio lane and on a clip's own sound, the diamond, Volume at the playhead (on a
// keyframe, between keyframes, with none), the level evenly in dB between them (a curve has no say), split, trim, saved
// and reopened; and the sound: the voice track follows the levels, and a whole save and a chunked save sound the same.
import Testing
import Foundation
import AVFoundation
@testable import VideoAgentCore

@Suite struct VolumeKeyframeTests {
  typealias K = EditDocument.Keyframe
  /// A 10 s clip, and a song on the lane from 1 s to 7 s playing its sound from 2 s.
  static let edit: [String: Any] = ["format": ["width": 1080, "height": 1920, "fps": 30],
                                    "pieces": [["clip": "c", "in": 0.0, "out": 10.0]],
                                    "audio": ["tracks": [["clip": "m", "srcIn": 2.0, "from": 1.0, "to": 7.0, "gainDb": 0.0, "fadeInMs": 0.0, "fadeOutMs": 0.0]]]]
  static func cut(_ edit: [String: Any] = edit) -> TimelineCut { TimelineCut(edit: edit, photos: [], sourceLength: ["c": 10, "m": 20]) }
  static func reopened(_ c: TimelineCut) -> TimelineCut {
    let json = try! JSONSerialization.data(withJSONObject: c.apply(to: edit))
    return cut(try! JSONSerialization.jsonObject(with: json) as! [String: Any])
  }
  /// The song keyframed at 2 s (as it is, 0 dB) and 5 s (down to -20 dB): seconds 3 and 6 of its sound.
  static func ducked() -> TimelineCut {
    var c = cut()
    do { let r = c.addTrackKeyframe(0, at: 2); #expect(r) }
    let r = c.setTrackVolume(0, 0.1, at: 5)
    #expect(r == .changed)
    return c
  }

  @Test func aSoundsDiamondAndVolumeAtThePlayhead() throws {
    var c = Self.cut()
    do { let r = c.addTrackKeyframe(0, at: 2); #expect(r) }
    #expect(c.tracks[0].keyframes == [K(t: 3, volume: 0)], "a second of its sound, its level: \(c.tracks[0].keyframes)")
    #expect(c.layerKeyframe(.track(0), at: 2.01) == 0)
    // Volume between keyframes: one added there by itself
    let r1 = c.setTrackVolume(0, 0.1, at: 5)
    #expect(r1 == .changed && c.tracks[0].keyframes.map(\.t) == [3, 6] && c.tracks[0].keyframes[1].volume == -20 && c.tracks[0].gainDb == 0)
    // evenly in dB: half way, -10 dB
    #expect(abs(c.trackVolume(0, at: 3.5) - pow(10, -10.0 / 20)) < 1e-6, "\(c.trackVolume(0, at: 3.5))")
    #expect(c.trackVolume(0, at: 1.2) == 1 && abs(c.trackVolume(0, at: 6.5) - 0.1) < 1e-9, "held outside")
    // the same level changes nothing; on a keyframe, it changes that one
    let r2 = c.setTrackVolume(0, 0.1, at: 5), r3 = c.setTrackVolume(0, 0.5, at: 2)
    #expect(r2 == .unchanged && r3 == .changed && c.tracks[0].keyframes.count == 2 && abs(c.tracks[0].keyframes[0].volume! + 6) < 0.05)
    // a curve on its keyframe (written by the AI) doesn't bend the level: a sound has no Graphs
    c.tracks[0].keyframes[0].ease = EditDocument.KeyframeEase(kind: "easeIn")
    #expect(abs(Keyframes.volumeDb(c.tracks[0].keyframes, at: 4.5)! - (-13)) < 0.05)
    // the diamond's −: the last one leaves the sound at its level there
    do { let r = c.removeTrackKeyframe(0, at: 5) && c.removeTrackKeyframe(0, at: 2); #expect(r) }
    #expect(c.tracks[0].keyframes.isEmpty && abs(c.tracks[0].gainDb + 6) < 0.05)
    // with none: the whole sound, as before
    let r4 = c.setTrackVolume(0, 1, at: 3)
    #expect(r4 == .changed && c.tracks[0].gainDb == 0)
    // a sound effect has none (when bundled sounds are present)
    if let soundKey = SoundLibrary.timing.keys.sorted().first {
      var e = Self.cut(Self.edit.merging(["audio": ["sounds": [["sound": soundKey, "at": 1.0]]]]) { $1 })
      let effectKeyed = e.addTrackKeyframe(0, at: e.tracks[0].from + 0.01)
      #expect(!effectKeyed)
    }
  }

  @Test func editsCarryThem() throws {
    // a split: each half its own, one at the cut holding the level there
    var s = Self.ducked()
    let split = s.splitTrack(0, at: 3.5)
    #expect(split)
    #expect(s.tracks[0].keyframes.map(\.t) == [3, 4.5] && s.tracks[1].keyframes.map(\.t) == [4.5, 6], "\(s.tracks.map { $0.keyframes.map(\.t) })")
    #expect(abs(s.trackVolume(1, at: 3.5) - pow(10, -10.0 / 20)) < 1e-3 && abs(s.trackVolume(0, at: 3.0) - Self.ducked().trackVolume(0, at: 3.0)) < 1e-6)
    // a trim of its start keeps them on the sound (the timeline under them moves with it)
    var t = Self.ducked()
    t.trimTrackStart(0, to: 3)
    #expect(t.tracks[0].keyframes.map(\.t) == [3, 6] && t.tracks[0].shownKeyframes.count == 1)
    // moved along the lane: they go with it
    var m = Self.ducked()
    m.moveKeyframe(.track(0), 1, to: 4)
    #expect(m.tracks[0].keyframes.map(\.t) == [3, 5])
    let back = Self.reopened(Self.ducked())
    #expect(back.tracks[0].keyframes == Self.ducked().tracks[0].keyframes)
  }

  @Test func aClipsOwnSound() throws {
    var c = Self.cut()
    _ = c.addKeyframe(0, at: 1); _ = c.addKeyframe(0, at: 3)
    #expect(c.pieces[0].keyframes.allSatisfy { $0.volume == nil }, "the diamond records no level until Volume is keyframed")
    let r1 = c.setVolume(0, 0.1, at: 3)
    #expect(r1 == .changed && c.pieces[0].keyframes.map(\.volume) == [0, -20] && c.pieces[0].gainDb == nil, "\(c.pieces[0].keyframes.map(\.volume))")
    #expect(abs(c.volume(0, at: 2) - pow(10, -10.0 / 20)) < 1e-6)
    // between keyframes: one added there
    let r2 = c.setVolume(0, 0, at: 5)
    #expect(r2 == .changed && c.pieces[0].keyframes.count == 3 && c.pieces[0].keyframes[2].volume == TimelineCut.muted && c.volume(0, at: 6) == 0)
    // a new keyframe from the diamond holds the level there now
    _ = c.addKeyframe(0, at: 2)
    #expect(abs((c.pieces[0].keyframes.first { $0.t == 2 }?.volume ?? 9) + 10) < 0.01)
    // the last one off: the clip keeps the level it had there
    var one = Self.cut()
    _ = one.addKeyframe(0, at: 1)
    _ = one.setVolume(0, 0.5, at: 1)
    _ = one.removeKeyframe(0, at: 1)
    #expect(one.pieces[0].keyframes.isEmpty && abs((one.pieces[0].gainDb ?? 0) + 6) < 0.05)
  }

  @Test func extractAudioANewTakeAndTrimmedOffKeyframes() throws {
    // Extract audio: the clip's level keyframes go with its sound, and the clip is silent
    var x = Self.cut()
    _ = x.addKeyframe(0, at: 1); _ = x.setVolume(0, 0.1, at: 3)
    let extracted = x.extractAudio(0)
    let t = try #require(extracted)
    #expect(x.tracks[t].keyframes.map(\.t) == [1, 3] && x.tracks[t].keyframes[1].volume == -20)
    #expect(!x.pieceHeard(0) && x.pieces[0].keyframes.allSatisfy { $0.volume == nil })
    // a clip at 0 % brought up by a keyframe is heard, so Extract audio takes it
    var up = Self.cut()
    up.setVolume(0, 0)
    _ = up.addKeyframe(0, at: 1); _ = up.setVolume(0, 1, at: 3)
    #expect(up.pieceHeard(0))
    // a new take keeps the keyframes on the same moments of the block
    var v = Self.ducked()
    let before = v.trackKeyframeTimes(0).map(\.time)
    v.setTrackSound(0, clip: "take", srcIn: 0, title: nil)
    #expect(v.trackKeyframeTimes(0).map(\.time) == before, "\(v.trackKeyframeTimes(0))")
    // Volume on a clip whose keyframes are all trimmed off: the whole clip's level, heard
    var h = Self.cut()
    _ = h.addKeyframe(0, at: 1); _ = h.setVolume(0, 0.1, at: 1)
    h.pieces[0].a = 2
    #expect(h.pieces[0].shownKeyframes.isEmpty)
    _ = h.setVolume(0, 0.5, at: 3)
    #expect(abs(h.volume(0, at: 3) - 0.5) < 0.01, "\(h.volume(0, at: 3))")
  }

  // MARK: the sound

  /// 10 s of a 440 Hz tone.
  static func tone() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("volume-kf-\(UUID().uuidString).wav")
    try SoundExportTests.writeTone(url, seconds: 10, hz: 440)
    return url
  }
  static func rms(_ s: [Float], _ from: Double, _ to: Double) -> Double {
    let a = Int(from * 48_000), b = min(s.count, Int(to * 48_000))
    guard b > a else { return 0 }
    return (s[a..<b].reduce(0.0) { $0 + Double($1 * $1) } / Double(b - a)).squareRoot()
  }

  @Test(.media) func theVoiceTrackFollowsTheLevels() async throws {
    let url = try Self.tone()
    defer { try? FileManager.default.removeItem(at: url) }
    // the clip silent, the song from 0 s for 4 s: 0 dB at 1 s, -20 dB at 3 s; and the clip's own sound keyframed the same
    let song = #"{"format":{"width":180,"height":320,"fps":30},"pieces":[{"clip":"v","in":0,"out":4}],"audio":{"muteClips":true,"tracks":[{"clip":"m","from":0,"to":4,"fadeInMs":0,"fadeOutMs":0,"keyframes":[{"t":1,"volume":0},{"t":3,"volume":-20}]}]}}"#
    let own = #"{"format":{"width":180,"height":320,"fps":30},"pieces":[{"clip":"v","in":0,"out":4,"keyframes":[{"t":1,"volume":0},{"t":3,"volume":-20}]}]}"#
    for json in [song, own] {
      let doc = try JSONDecoder().decode(EditDocument.self, from: Data(json.utf8))
      let s = try await VoiceBuilder(doc: doc, asset: { _ in AVURLAsset(url: url) }).build().samples
      let start = Self.rms(s, 0.3, 0.9), mid = Self.rms(s, 1.9, 2.1), end = Self.rms(s, 3.2, 3.8)
      let down = 20 * log10(end / start), half = 20 * log10(mid / start)
      #expect(abs(down + 20) < 1, "\(json.contains("tracks") ? "a song" : "a clip's sound"): 20 dB down after the second keyframe: \(down)")
      #expect(abs(half + 10) < 1, "evenly in dB: 10 dB down half way: \(half)")
    }
  }

  @Test(.media, .slow) func aWholeSaveAndAChunkedSaveSoundTheSame() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("volume-kf-render-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let photo = root.appendingPathComponent("a.png"), song = root.appendingPathComponent("m.wav")
    try KeyframeRenderTests.writePhoto(photo)
    try SoundExportTests.writeTone(song, seconds: 10, hz: 440)
    let json = #"{"format":{"width":320,"height":180,"fps":30},"pieces":[{"clip":"a","in":0,"out":4,"pushIn":0}],"audio":{"tracks":[{"clip":"m","from":0,"to":4,"fadeInMs":0,"fadeOutMs":0,"keyframes":[{"t":1,"volume":0},{"t":3,"volume":-20}]}]}}"#
    let doc = try JSONDecoder().decode(EditDocument.self, from: Data(json.utf8))
    let media = ["a": photo, "m": song]
    let full = root.appendingPathComponent("full.mp4"), chunked = root.appendingPathComponent("chunked.mp4")
    _ = try await Renderer(doc, media: media).render(to: full, options: RenderOptions())
    _ = try await ChunkedRender.render(doc, media: media, to: chunked, chunkDir: root.appendingPathComponent("chunks"), workers: 1)
    func samples(_ url: URL) async throws -> [Float] { try await AudioDecoder.decodeMono(AVURLAsset(url: url), sampleRate: 48_000).samples }
    let a = try await samples(full), b = try await samples(chunked)
    for (from, to) in [(0.3, 0.9), (1.9, 2.1), (3.2, 3.8)] {
      let x = Self.rms(a, from, to), y = Self.rms(b, from, to)
      #expect(x > 0 && abs(20 * log10(y / x)) < 0.5, "\(from)–\(to) s: the whole save at \(x), the chunked one at \(y)")
    }
    #expect(abs(20 * log10(Self.rms(a, 3.2, 3.8) / Self.rms(a, 0.3, 0.9)) + 20) < 1.5, "the save follows the levels")
  }
}
