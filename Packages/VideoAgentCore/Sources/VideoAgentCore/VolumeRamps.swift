// A sound's level along one of a player's tracks, as the times its volume ramps and level changes are handed over at
// (the timeline editor's preview: TimelinePreview.mix). A player refuses a ramp that overlaps one it already has, or a
// level set inside one, by throwing, which closes the app. The ramps were worked out in seconds, 50 ms apart, and each
// start turned into the player's time on its own, which cuts a time down to the 600th below it rather than rounding: a
// start that came out a hair under its 600th (1.0517 s as 630.9999999999999) began one 600th early, inside the ramp
// before it. For a clip that starts on the player's clock, as every clip on the main track does, that was 4 starts in
// 10. So the times are whole 600ths here from the start, rounded once, and nothing begins before the last ramp on its
// track ended.
import AVFoundation
import Foundation

public struct VolumeRamps: Sendable {
  /// The clock: 600ths of a second.
  public static let scale: Int64 = 600
  /// A changing level is handed over as straight ramps this long (50 ms).
  public static let step: Int64 = 30

  public struct Ramp: Equatable, Sendable {
    /// Whole 600ths of a second.
    public var start: Int64, duration: Int64
    public var from: Float, to: Float
    public var end: Int64 { start + duration }
  }

  /// Where the last ramp on this track ended.
  public private(set) var ended: Int64 = 0

  public init() {}

  /// Seconds as whole 600ths, to the nearest (a length; a start is the player's own whole 600th, `at`). None for a
  /// number that isn't one, or is past any video's.
  static func whole(_ seconds: Double) -> Int64 { seconds.isFinite && abs(seconds) < 1e9 ? Int64((seconds * Double(scale)).rounded()) : 0 }

  /// When a level set at the 600th `at` takes hold: then, or where the last ramp ended if that's later (a level can't
  /// be set inside a ramp).
  public func held(_ at: Int64) -> Int64 { max(ended, at) }

  /// One ramp from the 600th `at` for `length` seconds, `from` one level `to` another: nil when nothing of it is left
  /// after the last ramp (or it has no length). What's left of one the last ramp reaches into starts at the level it
  /// would have had there.
  public mutating func ramp(at: Int64, length: Double, _ from: Float, _ to: Float) -> Ramp? {
    let b = at + Self.whole(length), a = max(ended, at)
    guard b > a, b > at else { return nil }
    ended = b
    let begun = Float(Double(a - at) / Double(b - at))
    return Ramp(start: a, duration: b - a, from: from + (to - from) * begun, to: to)
  }

  /// A level that changes along a stretch (keyframes, fades on top): from the 600th `at` (where the sound itself is
  /// placed on the track) for `length` seconds, `level` the level `t` seconds in. The level it starts at, when that's
  /// set, and the ramps after it, each beginning where the one before ended. One the last ramp reaches into starts
  /// where that ended, at its own level there; no ramps for one with nothing left after it.
  ///
  /// The tracks' stretches are handed over in time order: a ramp laid over a level set earlier at a later time would
  /// be refused too, and nothing here remembers those.
  public mutating func ramps(at: Int64, length: Double, _ level: (Double) -> Double) -> (at: Int64, level: Float, ramps: [Ramp]) {
    let first = max(ended, at), last = at + Self.whole(length), seconds = max(0, length)
    func read(_ t: Int64) -> Float { Float(level(min(seconds, max(0, Double(t - at) / Double(Self.scale))))) }
    var was = read(first), out: [Ramp] = []
    let opening = was
    var a = first
    while a < last {
      let b = min(last, a + Self.step), now = read(b)
      out.append(Ramp(start: a, duration: b - a, from: was, to: now))
      was = now
      a = b
    }
    if last > first { ended = last }
    return (first, opening, out)
  }
}

extension VolumeRamps {
  /// A track's levels and ramps as they were worked out, in time order, and their handing to the player.
  ///
  /// The player keeps a track's ramps in time order and looks through them from the earliest for where a new one goes,
  /// so one handed over after all it has costs a look at every one of them: a sound with volume keyframes is a ramp
  /// each 50 ms, 3,520 for three minutes of music, and handed over earliest first those took a second on the main
  /// thread every time the preview was made (after a trim, a split, a keyframe, an undo), and again for every move of
  /// a volume slider. Handed over latest first each goes in at the front: the same 3,520 take 2 ms, and the track ends
  /// up holding the very same levels and ramps.
  public struct Steps {
    enum Step { case level(CMTime, Float), ramp(Ramp) }
    private(set) var steps: [Step] = []
    public init() {}
    public var count: Int { steps.count }
    /// (A level set where the last step was a level too takes its place: the player keeps one for a moment, the last
    /// it's given, and latest first the earlier of the two would be the last given. A sliver of a clip a 600th long
    /// between two others puts two there.)
    public mutating func level(_ volume: Float, at time: CMTime) {
      if case .level(let was, _)? = steps.last, CMTimeCompare(was, time) == 0 { steps.removeLast() }
      steps.append(.level(time, volume))
    }
    public mutating func ramp(_ r: Ramp) { steps.append(.ramp(r)) }

    private static func whole(_ t: Int64) -> CMTime { CMTime(value: t, timescale: CMTimeScale(VolumeRamps.scale)) }
    private static func give(_ step: Step, to params: AVMutableAudioMixInputParameters) {
      switch step {
      case .level(let at, let v): params.setVolume(v, at: at)
      case .ramp(let r): params.setVolumeRamp(fromStartVolume: r.from, toEndVolume: r.to, timeRange: CMTimeRange(start: whole(r.start), duration: whole(r.duration)))
      }
    }

    /// Hands them to the player's track, the latest first. A level and the ramps worked out after it (a stretch: the
    /// level it opens at, then its ramps) keep their own order among themselves, the level before its ramps, since a
    /// ramp that starts where a level was set takes its place, as it did in time order.
    public func hand(to params: AVMutableAudioMixInputParameters) {
      var end = steps.count
      while end > 0 {
        var start = end - 1
        while start > 0, case .ramp = steps[start] { start -= 1 }
        // (steps[start] is the stretch's level, or its first ramp when it has none)
        if case .level = steps[start] {
          Self.give(steps[start], to: params)
          for k in stride(from: end - 1, to: start, by: -1) { Self.give(steps[k], to: params) }
        } else {
          for k in stride(from: end - 1, through: start, by: -1) { Self.give(steps[k], to: params) }
        }
        end = start
      }
    }
    /// The same in the order they were worked out, as they used to be handed over (the tests set the two side by side).
    public func handInTimeOrder(to params: AVMutableAudioMixInputParameters) { for s in steps { Self.give(s, to: params) } }
  }
}

