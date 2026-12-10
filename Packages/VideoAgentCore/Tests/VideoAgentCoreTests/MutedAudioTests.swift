import Testing
import Foundation
import AVFoundation
@testable import VideoAgentCore

@Suite(.media) struct MutedAudioTests {
  private func tone() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("mute-\(UUID().uuidString).wav")
    let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000)!
    buffer.frameLength = 48_000
    for i in 0..<48_000 { buffer.floatChannelData![0][i] = 0.2 * sin(Float(i) * 2 * .pi * 440 / 48_000) }
    let file = try AVAudioFile(forWriting: url, settings: format.settings)
    try file.write(from: buffer)
    return url
  }

  @Test func mutedPiecesAndTracksStaySilentAfterNormalization() async throws {
    let url = try tone()
    defer { try? FileManager.default.removeItem(at: url) }
    for audio in [
      #"{"pieces":[{"clip":"tone","in":0,"out":1,"gainDb":-96}]}"#,
      #"{"length":1,"audio":{"tracks":[{"clip":"tone","from":0,"gainDb":-99}]}}"#
    ] {
      let doc = try JSONDecoder().decode(EditDocument.self, from: Data(audio.utf8))
      let result = try await VoiceBuilder(doc: doc, asset: { _ in AVURLAsset(url: url) }).build()
      #expect(result.samples.count == 48_000)
      #expect(result.samples.allSatisfy { $0 == 0 }, "Normalization must never turn muted sound back on")
    }
  }

  @Test func mutingOnePieceKeepsItsTimingAndOtherAudio() async throws {
    let url = try tone()
    defer { try? FileManager.default.removeItem(at: url) }
    let doc = try JSONDecoder().decode(EditDocument.self, from: Data(#"{"pieces":[{"clip":"tone","in":0,"out":1,"gainDb":-96},{"clip":"tone","in":0,"out":1}]}"#.utf8))
    let result = try await VoiceBuilder(doc: doc, asset: { _ in AVURLAsset(url: url) }).build()
    #expect(result.samples.count == 96_000)
    #expect(result.samples.prefix(48_000).allSatisfy { $0 == 0 })
    #expect(result.samples.suffix(48_000).contains { abs($0) > 0.01 })
    let own = Loudness.integrated([result.samples.suffix(48_000).map { $0 }, result.samples.suffix(48_000).map { $0 }])
    let tone = (0..<48_000).map { 0.2 * Float(0.5.squareRoot()) * sin(Float($0) * 2 * .pi * 440 / 48_000) }
    #expect(abs(own - Loudness.integrated([tone, tone])) < 0.2, "not at its own panned level: \(own) LUFS")
    #expect(result.lufs > -70)
  }
}
