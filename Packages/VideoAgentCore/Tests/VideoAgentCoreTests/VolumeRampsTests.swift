// The preview's volume ramps (VolumeRamps.swift): on one track none overlaps another and no level is set inside one,
// which a player refuses by throwing.
import AVFoundation
import Foundation
import Testing
@testable import VideoAgentCore

@Suite struct VolumeRampsTests {
  /// The ramps as they used to be timed: 50 ms apart in seconds, each start and length cut down to the 600th below
  /// it on its own, as the player's time made from seconds is (CMTime(seconds:preferredTimescale:) doesn't round).
  static func old(from start: Double, length: Double) -> [(start: Int64, end: Int64)] {
    func cut(_ s: Double) -> Int64 { Int64(s * 600) }
    let step = 0.05, n = max(1, Int((length / step).rounded(.up)))
    return (1...n).map { k in
      let a = Double(k - 1) * step, b = min(length, Double(k) * step)
      return (cut(start + a), cut(start + a) + cut(b - a))
    }
  }

  @Test func aStretchIsRampsEndToEndInWhole600ths() {
    var plan = VolumeRamps()
    let made = plan.ramps(at: 600, length: 0.32) { $0 }
    #expect(made.at == 600 && made.level == 0)
    #expect(made.ramps.map(\.start) == [600, 630, 660, 690, 720, 750, 780] && made.ramps.map(\.duration) == [30, 30, 30, 30, 30, 30, 12])
    // each starts at the level the last ended at, the level read at its own end
    for (a, b) in zip(made.ramps, made.ramps.dropFirst()) { #expect(a.to == b.from && a.end == b.start) }
    #expect(abs(Double(made.ramps[0].to) - 0.05) < 1e-6 && abs(Double(made.ramps.last!.to) - 0.32) < 1e-6)
    #expect(plan.ended == 792)
  }

  /// Clips one after another, each starting on the player's clock (a whole 600th, as a clip on the main track does)
  /// and each with a changing level: with the old timing a ramp began inside the one before it for about 4 starts in
  /// 10, and the plan's never does, within a clip or from one clip to the next.
  @Test func nothingOverlapsWhateverTheStartAndLength() {
    var seed: UInt64 = 42
    func random() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 11) / Double(1 << 53) }
    var oldOverlaps = 0, stretches = 0
    for round in 0..<4000 {
      var plan = VolumeRamps()
      // (a clip on the main track starts on the player's clock, a whole 600th; its length is any number of seconds)
      var at = Int64(random() * 30000), ranges: [(start: Int64, end: Int64)] = []
      for _ in 0..<3 {
        let length = round % 2 == 0 ? Double(1 + Int(random() * 3600)) / 600 : 0.02 + random() * 6
        let was = Self.old(from: Double(at) / 600, length: length)
        stretches += 1
        if zip(was, was.dropFirst()).contains(where: { $1.start < $0.end }) { oldOverlaps += 1 }
        let made = plan.ramps(at: at, length: length) { $0 }
        #expect(made.at == at, "the level is set where the clip starts")
        for r in made.ramps {
          #expect(r.duration > 0 && r.duration <= VolumeRamps.step)
          #expect(r.start >= (ranges.last?.end ?? 0), "a ramp starts at \(r.start), inside the one ending at \(ranges.last?.end ?? 0)")
          ranges.append((r.start, r.end))
        }
        // from where the clip starts to its end, to the nearest 600th; the level read inside the stretch
        #expect(made.ramps.first?.start == at && made.ramps.last?.end == at + Int64((length * 600).rounded()))
        #expect(made.ramps.allSatisfy { $0.to >= 0 && Double($0.to) <= length + 1e-6 })
        at = made.ramps.last!.end                         // the next clip starts where this one ends
      }
    }
    #expect(oldOverlaps > stretches / 10, "the old timing overlapped on \(oldOverlaps) of \(stretches): the test isn't trying what broke")
  }

  @Test func aLevelIsNeverSetInsideARampAndFadesThatTouchDontOverlap() {
    var plan = VolumeRamps()
    _ = plan.ramps(at: 0, length: 2.00049) { _ in 1 }     // ends on 1200 (2.00049 s is 1200.294 600ths)
    #expect(plan.ended == 1200)
    #expect(plan.held(1199) == 1200, "a level a 600th before the ramp's end waits for it")
    #expect(plan.held(1200) == 1200 && plan.held(1800) == 1800, "on or after it, it is set when it was asked for")
    // a short sound's fades, each half of it: the second starts where the first ended
    var fades = VolumeRamps()
    let a = fades.ramp(at: 6000, length: 0.0204, 0, 1), b = fades.ramp(at: 6012, length: 0.0204, 1, 0)
    #expect(a == VolumeRamps.Ramp(start: 6000, duration: 12, from: 0, to: 1) && b == VolumeRamps.Ramp(start: 6012, duration: 12, from: 1, to: 0))
    // nothing left of a ramp that would lie wholly inside the last one
    #expect(fades.ramp(at: 6000, length: 0.01, 0, 1) == nil)
  }

  /// A stretch the last ramp reaches into (a sound that starts before the one before it on its track has ended, or a
  /// fade the one before it runs over): what's left of it starts where that ended, at its own level there.
  @Test func whatsLeftOfAStretchStartsAtItsOwnLevelThere() {
    var plan = VolumeRamps()
    _ = plan.ramps(at: 0, length: 1) { _ in 1 }           // to 600
    let made = plan.ramps(at: 540, length: 1) { $0 }      // asked for from 0.9 s: 0.1 s of it is under the last ramp
    #expect(made.at == 600 && abs(Double(made.level) - 0.1) < 1e-6, "\(made.at), \(made.level)")
    #expect(made.ramps.first?.start == 600 && abs(Double(made.ramps.first!.from) - 0.1) < 1e-6 && made.ramps.last?.end == 1140)
    // a fade cut short the same way: from the level it had reached
    var fades = VolumeRamps()
    _ = fades.ramp(at: 0, length: 0.5, 1, 1)              // to 300
    #expect(fades.ramp(at: 240, length: 0.2, 0, 1) == VolumeRamps.Ramp(start: 300, duration: 60, from: 0.5, to: 1))
    // a number that isn't one, or far past any video's, is no time at all rather than a trap
    var odd = VolumeRamps()
    #expect(odd.ramps(at: 0, length: .infinity) { _ in 1 }.ramps.isEmpty && odd.ramps(at: 0, length: .nan) { _ in 1 }.ramps.isEmpty)
    #expect(odd.ramps(at: 0, length: 1e300) { _ in 1 }.ramps.isEmpty && odd.ramp(at: 0, length: -3, 0, 1) == nil)
  }

  /// What a player's track holds at `ticks` (600ths): the ramp over each, or the level, as the player itself says.
  static func held(_ params: AVMutableAudioMixInputParameters, at ticks: [Int64]) -> [String] {
    ticks.map { t in
      var from: Float = -1, to: Float = -1, range = CMTimeRange.invalid
      let has = params.getVolumeRamp(for: CMTime(value: t, timescale: 600), startVolume: &from, endVolume: &to, timeRange: &range)
      return has ? "\(from)>\(to)@\(range.start.value)+\(range.duration.value)" : "none"
    }
  }

  /// Handed to the player latest first, a track holds exactly what it held handed over in time order: three minutes
  /// of music with a changing level, clips with levels alone between them, short sounds with fades, a stretch pushed
  /// past the one before it. And it takes a small part of the time.
  @Test func latestFirstLeavesThePlayerHoldingTheSameAndIsQuick() {
    var plan = VolumeRamps(), steps = VolumeRamps.Steps()
    func whole(_ t: Int64) -> CMTime { CMTime(value: t, timescale: 600) }
    func stretch(at: Int64, length: Double, _ level: @escaping (Double) -> Double) {
      let made = plan.ramps(at: at, length: length, level)
      steps.level(made.level, at: whole(made.at))
      for r in made.ramps { steps.ramp(r) }
    }
    steps.level(0.8, at: whole(0))                                              // a clip with a level alone
    stretch(at: 1380, length: 3.0) { 1 - 0.2 * $0 }                             // a keyframed clip
    steps.level(0.5, at: whole(plan.held(3180)))                                // the clip after it
    stretch(at: 3600, length: 176) { 0.3 + 0.2 * sin($0) }                      // three minutes of music: 3,520 ramps
    stretch(at: 109_000, length: 2.5) { _ in 0.7 }                              // one that starts before the music ended: pushed past it
    let at = plan.held(111_000)
    steps.level(0.9, at: whole(at))                                            // a short sound with its two fades
    if let r = plan.ramp(at: at, length: 0.02, 0, 0.9) { steps.ramp(r) }
    if let r = plan.ramp(at: at + 12, length: 0.02, 0.9, 0) { steps.ramp(r) }
    steps.level(0.4, at: whole(120_000))
    // a sliver of a clip a 600th long after a keyframed one: its level is pushed to where that one's last ramp ended,
    // which is where the clip after it starts, so two levels fall on one moment (the later is the one that's heard)
    stretch(at: 121_000, length: 1.0525) { 1 - 0.5 * $0 }
    steps.level(0.3, at: whole(plan.held(121_631)))
    steps.level(1.0, at: whole(plan.held(121_632)))
    // and the same with a keyframed clip after the sliver: its first ramp starts on that moment
    stretch(at: 123_000, length: 1.0525) { 1 - 0.5 * $0 }
    steps.level(0.3, at: whole(plan.held(123_631)))
    stretch(at: 123_632, length: 2) { 0.2 + 0.1 * $0 }
    #expect(steps.count > 3_600)

    let inOrder = AVMutableAudioMixInputParameters(), latestFirst = AVMutableAudioMixInputParameters()
    let a = Date(); steps.handInTimeOrder(to: inOrder); let slow = Date().timeIntervalSince(a)
    let b = Date(); steps.hand(to: latestFirst); let quick = Date().timeIntervalSince(b)
    // every 600th where anything starts or ends, the one before and the one after, and one in ten of the rest
    var ticks = Set(stride(from: Int64(0), through: 125_000, by: 7))
    for t in [0, 1380, 3180, 3600, 109_000, 109_200, 110_500, at, at + 12, at + 24, 120_000, 121_000, 121_631, 121_632, 123_000, 123_631, 123_632, 124_832] as [Int64] {
      for d in -2...2 { ticks.insert(max(0, t + Int64(d))) }
    }
    let sorted = ticks.sorted()
    let want = Self.held(inOrder, at: sorted), got = Self.held(latestFirst, at: sorted)
    #expect(want == got, "\(zip(sorted, zip(want, got)).first { $0.1.0 != $0.1.1 }.map { "at \($0.0): \($0.1.0) in time order, \($0.1.1) latest first" } ?? "")")
    #expect(want.contains { $0 != "none" } && Set(want).count > 3_000, "the player says nothing of its ramps: the check is checking nothing")
    // (in time order these take about a second; latest first a few milliseconds. A fifth of a second leaves room for a
    // busy Mac without waiting on the player staying slow the other way)
    #expect(quick < 0.2, "latest first took \(quick * 1000) ms (in time order: \(slow * 1000) ms)")
  }
}
