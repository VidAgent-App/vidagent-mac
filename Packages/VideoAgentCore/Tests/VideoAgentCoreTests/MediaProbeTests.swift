import Testing
import Foundation
import AVFoundation
@testable import VideoAgentCore

@Suite(.media) struct MediaProbeTests {
  /// Use real audio containers: reporting zero channels means callers can mistake a recording for silent footage.
  @Test(arguments: [1, 2])
  func pcmAndAACChannelCounts(channels: Int) async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("audio-probe-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: AVAudioChannelCount(channels))!
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000)!
    buffer.frameLength = 48_000
    for ch in 0..<channels {
      for i in 0..<48_000 {
        buffer.floatChannelData![ch][i] = 0.2 * sin(Float(i) * 2 * .pi * Float(330 + ch * 110) / 48_000)
      }
    }
    for ext in ["wav", "m4a"] {
      let url = folder.appendingPathComponent("recording.\(ext)")
      var settings: [String: Any] = ext == "wav" ? format.settings : [
        AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000,
        AVNumberOfChannelsKey: channels, AVEncoderBitRateKey: 128_000
      ]
      if ext == "wav" { settings[AVLinearPCMIsNonInterleaved] = false }
      // Close the writer before AVFoundation probes the container's duration and format descriptors.
      do {
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        try file.write(from: buffer)
      }
      let (media, duration) = try await ClipAnalyzer.probe(AVURLAsset(url: url))
      #expect(media.audioChannels == channels, "\(ext) must preserve its actual channel count")
      #expect(abs(duration - 1) < 0.1)
      #expect(media.width == 0 && media.height == 0)
    }
  }
}
