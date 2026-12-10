import Testing
import Foundation
@testable import VideoAgentCore

/// A made-up track: a kick on beats 1 and 3, a snare on 2 and 4, hats on every eighth, a bass note per bar, over
/// noise, starting after `lead` seconds of silence. The grid must find the tempo, the first beat to the
/// millisecond-ish and the bar's first beat.
func track(bpm: Double, lead: Double, seconds: Double, sr: Double = 48_000) -> [Float] {
  var s = [Float](repeating: 0, count: Int(seconds * sr))
  var rng = SystemRandomNumberGenerator()
  for i in s.indices { s[i] = Float.random(in: -0.003...0.003, using: &rng) }
  let spb = 60 / bpm
  func hit(_ t: Double, _ len: Double, _ f: (Double) -> Float) {
    let a = Int(t * sr)
    for k in 0..<Int(len * sr) where a + k < s.count { s[a + k] += f(Double(k) / sr) }
  }
  var n = 0
  var t = lead
  while t < seconds {
    let beat = n % 4
    if beat == 0 || beat == 2 { hit(t, 0.25) { u in Float(0.9 * exp(-u * 18) * sin(2 * .pi * (55 + 90 * exp(-u * 30)) * u)) } }
    if beat == 1 || beat == 3 { hit(t, 0.15) { _ in Float.random(in: -0.4...0.4) } }
    if beat == 0 { hit(t, spb * 3.5) { u in Float(0.25 * sin(2 * .pi * 41.2 * u) * exp(-u * 0.6)) } }
    hit(t, 0.04) { _ in Float.random(in: -0.12...0.12) }
    hit(t + spb / 2, 0.04) { _ in Float.random(in: -0.08...0.08) }
    n += 1; t = lead + Double(n) * spb
  }
  return s
}

@Test(arguments: [(120.0, 0.3), (128.0, 0.05), (97.0, 1.1)])
func findsTheGrid(bpm: Double, lead: Double) throws {
  let g = try #require(Beats.analyze(track(bpm: bpm, lead: lead, seconds: 30), sampleRate: 48_000))
  #expect(abs(g.bpm - bpm) < 0.05, "bpm \(g.bpm)")
  #expect(abs(g.firstBeat - lead.truncatingRemainder(dividingBy: 60 / bpm)) < 0.008, "first beat \(g.firstBeat)")
  #expect(abs(g.firstDownbeat - lead) < 0.008, "first downbeat \(g.firstDownbeat)")
  // no drift: the last beat is still on a hit
  let last = try #require(g.beats.last)
  let n = ((last - lead) / (60 / bpm)).rounded()
  #expect(abs(last - (lead + n * 60 / bpm)) < 0.008, "last beat \(last)")
  #expect(g.confidence > 0.3)
}

/// A random generator that gives the same numbers every run (SplitMix64).
struct BeatsSeeded: RandomNumberGenerator {
  var seed: UInt64
  mutating func next() -> UInt64 {
    seed &+= 0x9E37_79B9_7F4A_7C15
    var z = seed
    z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
    z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
    return z ^ (z >> 31)
  }
}

/// Four on the floor: a kick on every beat (louder on the bar's first), a loud noise snare on 2 and 4, hats on the
/// off-beats, a quiet drone. The snare drowns the kicks in the full band, so the finder used to take the snares' tempo,
/// half the song's.
func fourOnTheFloor(bpm: Double, lead: Double, seconds: Double, snare: Float = 0.6, sr: Double = 48_000) -> [Float] {
  var s = [Float](repeating: 0, count: Int(seconds * sr))
  var rng = BeatsSeeded(seed: UInt64(bpm * 1000))                   // the same noise every run
  let spb = 60 / bpm
  func hit(_ t: Double, _ len: Double, _ f: (Double) -> Float) {
    let a = Int(t * sr)
    for k in 0..<Int(len * sr) where a + k < s.count { s[a + k] += f(Double(k) / sr) }
  }
  var n = 0
  var t = lead
  while t < seconds {
    let loud: Double = n % 4 == 0 ? 1 : 0.8
    hit(t, 0.15) { u in Float(loud * exp(-u * 18) * sin(2 * .pi * (55 + 90 * exp(-u * 30)) * u)) }
    if n % 2 == 1 { hit(t, 0.12) { u in snare * Float.random(in: -1...1, using: &rng) * Float(exp(-u * 25)) } }
    hit(t + spb / 2, 0.03) { u in 0.15 * Float.random(in: -1...1, using: &rng) * Float(exp(-u * 120)) }
    n += 1; t = lead + Double(n) * spb
  }
  for i in s.indices { s[i] += Float(0.05 * sin(2 * .pi * 110 * Double(i) / sr)) }
  return s
}

@Test(arguments: [(120.0, 0.25, Float(0.6)), (124.0, 0.1, Float(1.0)), (140.0, 0.4, Float(0.3))])
func fourOnTheFloorKeepsEveryBeat(bpm: Double, lead: Double, snare: Float) throws {
  let g = try #require(Beats.analyze(fourOnTheFloor(bpm: bpm, lead: lead, seconds: 12, snare: snare), sampleRate: 48_000))
  #expect(abs(g.bpm - bpm) < 0.5, "bpm \(g.bpm)")
  // every beat, on the kicks: the first at the lead, the next one beat later (not two)
  #expect(abs(g.firstBeat - lead) < 0.01, "first beat \(g.firstBeat)")
  #expect(g.beats.count >= 2 && abs(g.beats[1] - g.beats[0] - 60 / bpm) < 0.01, "beats \(g.beats.prefix(3))")
}

/// A slow song with a kick on 1 and 3 and a snare on 2 and 4 stays slow: nothing low halfway between its beats.
@Test(arguments: [80.0, 88.0])
func slowBackbeatStaysSlow(bpm: Double) throws {
  let g = try #require(Beats.analyze(track(bpm: bpm, lead: 0.3, seconds: 30), sampleRate: 48_000))
  #expect(abs(g.bpm - bpm) < 0.5, "bpm \(g.bpm)")
}
