import Testing
import Foundation
@testable import VideoAgentCore

/// Synthetic speech: tone bursts over a quiet floor. A 0.30 s gap must split chunks, a 0.10 s gap must not.
@Test func pausesSplitOnlyAtRealGaps() {
  let sr = 16_000.0
  var s = [Float](repeating: 0, count: Int(4 * sr))
  for i in s.indices { s[i] = Float.random(in: -0.0005...0.0005) }            // ~ -70 dB room tone
  func speech(_ a: Double, _ b: Double) { for i in Int(a * sr)..<Int(b * sr) { s[i] += 0.2 * sin(Float(i) * 0.15) } }
  speech(0.5, 1.5); speech(1.6, 2.0)      // 0.10 s gap: same chunk
  speech(2.3, 3.5)                        // 0.30 s gap: new chunk
  let map = PauseMapper.map(Levels(MonoAudio(sampleRate: sr, samples: s)))
  #expect(map.chunks.count == 2)
  #expect(abs(map.chunks[0].a - 0.5) <= 0.02 && abs(map.chunks[0].b - 2.0) <= 0.02)
  #expect(abs(map.chunks[1].a - 2.3) <= 0.02 && abs(map.chunks[1].b - 3.5) <= 0.02)
}
