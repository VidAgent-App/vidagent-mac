// An overlay's sound tools: a clip's Isolate voice and Reduce noise on the overlay's video, by its clip wherever it plays
// (saved as the edit's audio.voiceEnhance and removeVoice, which the preview and the render clean an overlay's sound
// with), and Extract audio putting its sound on the audio lane where it plays, the overlay muted.
import Testing
import Foundation
@testable import VideoAgentCore

struct ClipOverlaySoundTests {
  private static func edit() -> [String: Any] {
    ["format": ["width": 1080, "height": 1920, "fps": 30], "pieces": [["clip": "A", "in": 0.0, "out": 8.0]]]
  }
  private func overlay(_ cut: inout TimelineCut, _ clip: String = "V", photo: Bool = false, at: Double = 1) throws -> Int {
    let made = cut.addClipOverlay(clip, length: photo ? 3 : 4, photo: photo, aspect: 9.0 / 16, at: at)
    return try #require(made)
  }

  @Test func isolateVoiceAndReduceNoiseCleanTheOverlaysVideo() throws {
    var cut = TimelineCut(edit: Self.edit())
    let i = try overlay(&cut)
    #expect(cut.clipOverlayIsolation(i) == .none && !cut.clipOverlayReducesNoise(i))
    // Reduce noise: its video cleaned at Reduce noise's strength, saved by its clip
    cut.setClipOverlayReduceNoise(i, true)
    #expect(cut.clipOverlayReducesNoise(i) && cut.cleanings["V"] != nil)
    var audio = try #require(cut.apply(to: Self.edit())["audio"] as? [String: Any])
    #expect((audio["voiceEnhance"] as? [String: Double])?["V"] == TimelineCut.reduceNoise)
    #expect(cut.clipOverlayIsolation(i) == .none, "a weaker cleaning is None in Isolate voice")
    // Keep voice is that cleaning at full strength; Remove voice takes any cleaning off
    cut.setClipOverlayIsolation(i, .keep)
    #expect(cut.clipOverlayIsolation(i) == .keep && cut.clipOverlayReducesNoise(i))
    cut.setClipOverlayIsolation(i, .remove)
    #expect(cut.clipOverlayIsolation(i) == .remove && !cut.clipOverlayReducesNoise(i))
    audio = try #require(cut.apply(to: Self.edit())["audio"] as? [String: Any])
    #expect((audio["removeVoice"] as? [String]) == ["V"] && (audio["voiceEnhance"] as? [String: Double])?["V"] == nil)
    // Reduce noise on takes Remove voice off; None leaves a weaker cleaning it didn't set
    cut.setClipOverlayReduceNoise(i, true)
    #expect(cut.clipOverlayIsolation(i) == .none && cut.clipOverlayReducesNoise(i))
    cut.setClipOverlayIsolation(i, .none)
    #expect(cut.clipOverlayReducesNoise(i), "None took off a Reduce noise it didn't set")
    cut.setClipOverlayIsolation(i, .keep)
    cut.setClipOverlayIsolation(i, .none)
    #expect(!cut.clipOverlayReducesNoise(i) && cut.cleanings["V"] == nil)
    // read back the same; the render's document cleans the overlay's clip
    cut.setClipOverlayIsolation(i, .remove)
    let saved = cut.apply(to: Self.edit())
    let back = TimelineCut(edit: saved, sourceLength: ["V": 4])
    #expect(back.clipOverlayIsolation(0) == .remove)
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: saved))
    #expect(doc.audio.cleaning("V") == .removeVoice)
    // by its clip: the same clip on the main track is cleaned with it, as every piece of a video is
    var both = TimelineCut(edit: ["format": ["width": 1080, "height": 1920], "pieces": [["clip": "V", "in": 0.0, "out": 4.0]]])
    let j = try overlay(&both)
    both.setClipOverlayReduceNoise(j, true)
    #expect(both.reducesNoise(0))
    // Enhance voice: a strength by its clip, as a sound's on the lane; on takes Remove voice off; 1 is Keep voice
    cut.setClipOverlayEnhance(0, 0.4)
    #expect(cut.clipOverlayEnhance(0) == 0.4 && cut.clipOverlayIsolation(0) == .none && cut.clipOverlayReducesNoise(0))
    cut.setClipOverlayEnhance(0, 1)
    #expect(cut.clipOverlayIsolation(0) == .keep)
    cut.setClipOverlayEnhance(0, nil)
    #expect(cut.clipOverlayEnhance(0) == nil && cut.cleanings["V"] == nil)
    // a photo has no sound to clean
    let p = try overlay(&cut, "P", photo: true)
    cut.setClipOverlayReduceNoise(p, true); cut.setClipOverlayIsolation(p, .keep); cut.setClipOverlayEnhance(p, 0.5)
    #expect(cut.cleanings["P"] == nil && cut.clipOverlayIsolation(p) == .none)
  }

  @Test func extractAudioPutsItsSoundOnTheLaneWhereItPlays() throws {
    var cut = TimelineCut(edit: Self.edit())
    let i = try overlay(&cut, at: 2)
    cut.trimClipOverlayStart(i, to: 2.5)                         // (its footage from 0.5 s, on the timeline from 2.5 s)
    let o = cut.clipOverlays[i]
    let made = cut.extractClipOverlayAudio(i)
    let t = try #require(made)
    #expect(cut.tracks[t].clip == "V" && cut.tracks[t].from == o.from && cut.tracks[t].srcIn == o.a && abs(cut.tracks[t].length - o.length) < 1e-9)
    #expect(cut.clipOverlayVolume(i) == 0, "the overlay isn't muted")
    // once: a muted overlay has no sound to take
    #expect(cut.extractClipOverlayAudio(i) == nil)
    // nor one at another speed, nor a photo
    let fast = try overlay(&cut, at: 0)
    cut.setClipOverlaySpeed(fast, 2)
    #expect(cut.extractClipOverlayAudio(fast) == nil)
    let p = try overlay(&cut, "P", photo: true, at: 0)
    #expect(cut.extractClipOverlayAudio(p) == nil)
    // saved as a sound on the lane, the overlay at -60 dB
    let saved = cut.apply(to: Self.edit())
    let tracks = try #require((saved["audio"] as? [String: Any])?["tracks"] as? [[String: Any]])
    #expect(tracks.contains { $0["clip"] as? String == "V" && $0["srcIn"] as? Double == 0.5 && $0["from"] as? Double == 2.5 })
    let list = try #require(saved["clipOverlays"] as? [[String: Any]])
    #expect(list[i]["gainDb"] as? Double == TimelineCut.muted)
  }
}
