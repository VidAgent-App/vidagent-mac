import Testing
import Foundation
import AVFoundation
@testable import VideoAgentCore

@Suite(.serialized, .media) struct VoiceEnhanceTests {
  @Test func strengthEndpointsAndDurationAreExact() throws {
    let original: [Float] = [0.5, -0.5, 0, 0.25], enhanced: [Float] = [0.1, -0.1, 0, 0.05]
    #expect(try VoiceEnhanceMix.blend(original: original, enhanced: [], strength: 0) == original)
    #expect(try VoiceEnhanceMix.blend(original: original, enhanced: enhanced, strength: 1) == enhanced)
    #expect(try VoiceEnhanceMix.blend(original: original, enhanced: enhanced, strength: 0.5) == [0.3, -0.3, 0, 0.15])
    #expect(throws: VoiceEnhanceError.self) { try VoiceEnhanceMix.blend(original: original, enhanced: [], strength: 1) }
    #expect(throws: VoiceEnhanceError.self) { try VoiceEnhanceMix.blend(original: original, enhanced: enhanced, strength: .nan) }
  }

  @Test func modelPreservesLengthFlushesTailAndResetsBetweenClips() async throws {
    let enhancer = VoiceEnhancer()
    // Non-hop-aligned input with a tail: covers delay compensation and partial final frames.
    let input = (0..<24_137).map { Float(sin(Double($0) * 0.0248709418)) * 0.08 }
    let first = try await enhancer.enhance(input)
    _ = try await enhancer.enhance([Float](repeating: 0.05, count: 4800))
    let again = try await enhancer.enhance(input)
    #expect(first.count == input.count)
    #expect(first.allSatisfy { $0.isFinite })
    #expect(first == again, "Each clip must start with fresh recurrent and DSP state")
    let silence = try await enhancer.enhance([Float](repeating: 0, count: 517))
    #expect(silence.count == 517)
    #expect(silence.allSatisfy { abs($0) < 1e-8 })
    #expect(try await enhancer.enhance([]).isEmpty)
  }

  @Test func selectedSourceIsEnhancedBeforeMixingAndMutedAudioStaysSilent() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("enhance-test-\(UUID()).wav")
    defer { try? FileManager.default.removeItem(at: url) }
    let input = (0..<4800).map { Float(sin(Double($0) * 0.0287979327)) * 0.15 }
    try AudioDecoder.writeWAV(.init(sampleRate: 48_000, samples: input), to: url)
    var doc = try JSONDecoder().decode(EditDocument.self, from: Data(#"{"pieces":[{"clip":"speech","in":0,"out":0.1}],"audio":{"voiceEnhance":{"speech":0.8}}}"#.utf8))
    let audio = try await VoiceBuilder(doc: doc, asset: { _ in AVURLAsset(url: url) }).build()
    #expect(audio.samples.count == 4800)
    #expect(audio.samples.allSatisfy { $0.isFinite })
    #expect(audio.samples.contains { abs($0) > 0.001 })
    doc.pieces[0].gainDb = -96
    let muted = try await VoiceBuilder(doc: doc, asset: { _ in AVURLAsset(url: url) }).build()
    #expect(muted.samples.allSatisfy { $0 == 0 })
    let encoded = try JSONEncoder().encode(doc)
    #expect(try JSONDecoder().decode(EditDocument.self, from: encoded).audio.voiceEnhance == ["speech": 0.8])
    #expect(try JSONDecoder().decode(EditDocument.self, from: Data("{}".utf8)).audio.voiceEnhance.isEmpty)
  }

  @Test func referenceAudioValidationWhenProvided() async throws {
    guard let root = ProcessInfo.processInfo.environment["VOICE_VALIDATION_DIR"] else { return }
    let directory = URL(fileURLWithPath: root)
    let input = try await AudioDecoder.decodeMono(AVURLAsset(url: directory.appendingPathComponent("noisy.wav")), sampleRate: 48_000)
    let start = Date()
    let enhanced = try await VoiceEnhancer.shared.enhance(input.samples)
    try AudioDecoder.writeWAV(.init(sampleRate: 48_000, samples: enhanced), to: directory.appendingPathComponent("coreml.wav"))
    #expect(enhanced.count == input.samples.count)
    print("VOICE_VALIDATION duration=\(input.duration) processing=\(Date().timeIntervalSince(start))")
  }

  @Test func enhancedAudioReachesChunkedExportWithoutChangingVideoTiming() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("voice-export-\(UUID())")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let source = folder.appendingPathComponent("speech.wav")
    let input: [Float] = (0..<48_000).map { i -> Float in
      let tone = Float(sin(Double(i) * 0.02487094)) * 0.15
      let noise = Float((i * 137 % 997) - 498) / 20_000.0
      return tone + noise
    }
    try AudioDecoder.writeWAV(.init(sampleRate: 48_000, samples: input), to: source)
    let sourceBytes = try Data(contentsOf: source)
    var doc = try JSONDecoder().decode(EditDocument.self, from: Data(#"{"length":1,"format":{"width":64,"height":64,"fps":10},"audio":{"tracks":[{"clip":"speech","from":0,"to":1}],"voiceEnhance":{"speech":1}}}"#.utf8))
    let output = folder.appendingPathComponent("enhanced.mp4"), chunks = folder.appendingPathComponent("chunks")
    let report = try await ChunkedRender.render(doc, media: ["speech": source], to: output, chunkDir: chunks, workers: 1)
    #expect(abs(report.seconds - 1) < 0.001)
    let enhanced = try await AudioDecoder.decodeMono(AVURLAsset(url: output), sampleRate: 48_000)
    #expect(abs(enhanced.duration - 1) < 0.03)
    // (the enhanced take at its own level: nothing turns it up, so a test tone with no voice in it comes out
    // quiet; that it differs from the original's export is checked below)
    doc.audio.voiceEnhance = [:]
    let originalOutput = folder.appendingPathComponent("original.mp4")
    let originalReport = try await ChunkedRender.render(doc, media: ["speech": source], to: originalOutput, chunkDir: chunks, workers: 1)
    let original = try await AudioDecoder.decodeMono(AVURLAsset(url: originalOutput), sampleRate: 48_000)
    #expect(originalReport.reused > 0, "Changing voice strength can reuse video frames but must rebuild audio")
    #expect(enhanced.samples != original.samples)
    #expect(try Data(contentsOf: source) == sourceBytes)
  }
}
