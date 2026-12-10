import Foundation
import AVFoundation
import Testing
@testable import VideoAgentCore

@Suite("AudioMixInspectTests")
struct AudioMixInspectTests {
  private func writeSineWAV(url: URL, frequency: Double, amplitude: Float, duration: Double, sampleRate: Double = 48_000) throws {
    let n = Int((duration * sampleRate).rounded())
    var samples = [Float](repeating: 0, count: n)
    for i in 0..<n {
      samples[i] = amplitude * Float(sin(2.0 * .pi * frequency * Double(i) / sampleRate))
    }
    try AudioDecoder.writeWAV(MonoAudio(sampleRate: sampleRate, samples: samples), to: url)
  }

  private func writeSpeechWithGapWAV(url: URL, sampleRate: Double = 48_000) throws {
    let n = Int(3.0 * sampleRate)
    var samples = [Float](repeating: 0, count: n)
    // 0..1.0s: speech tone (-14 dBFS), 1.0..2.0s: silence, 2.0..3.0s: speech tone (-14 dBFS)
    let amp = Float(pow(10.0, -14.0 / 20.0))
    for i in 0..<Int(1.0 * sampleRate) {
      samples[i] = amp * Float(sin(2.0 * .pi * 220.0 * Double(i) / sampleRate))
    }
    for i in Int(2.0 * sampleRate)..<n {
      samples[i] = amp * Float(sin(2.0 * .pi * 220.0 * Double(i) / sampleRate))
    }
    try AudioDecoder.writeWAV(MonoAudio(sampleRate: sampleRate, samples: samples), to: url)
  }

  @Test("inspectAudioMix detects silence gaps and music masking speech")
  func detectsSilenceAndMasking() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("va-mix-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let speechURL = dir.appendingPathComponent("speech.wav")
    let musicURL = dir.appendingPathComponent("music.wav")
    try writeSpeechWithGapWAV(url: speechURL)
    // Loud music bed at -12 dBFS (louder than -14 dBFS speech -> margin < 6 dB -> masked!)
    try writeSineWAV(url: musicURL, frequency: 440, amplitude: Float(pow(10.0, -12.0 / 20.0)), duration: 3.0)

    // 1. Speech alone: should detect the ~1.0s silence gap in the middle and 0 masked segments.
    var soloDoc = EditDocument()
    soloDoc.pieces = [EditDocument.Piece(clip: "speech", in: 0, out: 3.0)]
    let soloReport = try await Renderer(soloDoc, media: ["speech": speechURL]).inspectAudioMix()
    #expect(soloReport.integratedLufs > -30 && soloReport.integratedLufs < -10)
    #expect(soloReport.maskedSegmentCount == 0)
    #expect(soloReport.silenceGaps.count == 1)
    #expect(abs(soloReport.silenceGaps[0].from - 1.0) < 0.15)
    #expect(abs(soloReport.silenceGaps[0].to - 2.0) < 0.15)

    func makeTrack(gainDb: Double) throws -> EditDocument.AudioTrack {
      let raw = #"{"clip":"music","srcIn":0,"from":0,"to":3.0,"gainDb":\#(gainDb),"fadeMs":20}"#
      return try JSONDecoder().decode(EditDocument.AudioTrack.self, from: Data(raw.utf8))
    }

    // 2. Speech + loud un-ducked music track: segments 0..1s and 2..3s have speechMarginDb < 6 dB -> masked == true!
    var maskedDoc = soloDoc
    maskedDoc.audio.tracks = [try makeTrack(gainDb: 0)]
    let maskedReport = try await Renderer(maskedDoc, media: ["speech": speechURL, "music": musicURL]).inspectAudioMix()
    #expect(maskedReport.maskedSegmentCount == 2)
    #expect(maskedReport.segments.count == 3)
    #expect(maskedReport.segments[0].masked == true)
    #expect((maskedReport.segments[0].speechMarginDb ?? 99) < 0)

    // 3. Ducking music by -14 dB restores > 6 dB speech margin -> maskedSegmentCount == 0!
    var duckedDoc = soloDoc
    duckedDoc.audio.tracks = [try makeTrack(gainDb: -14)]
    let duckedReport = try await Renderer(duckedDoc, media: ["speech": speechURL, "music": musicURL]).inspectAudioMix()
    #expect(duckedReport.maskedSegmentCount == 0)
    #expect((duckedReport.segments[0].speechMarginDb ?? 0) > 8.0)
  }
}
