// A piece's velocity effect: the clip speeds up and slows down round each beat of a sound, and a look (a flash, a blur
// and shake, a fade, a colour wash…) lands on each beat. Saved as the piece's `velocity` (the effect, its beats, its
// settings) beside a speed curve made from the beats, so the speed goes through everything that already follows a curve
// (SpeedCurve: the render, the sound, the preview, captions).
//
// - The speed, per beat: slow (0.3x) as the beat comes, a burst to about 5.7x straight after it (three quarters of the
//   beat's footage in its first quarter), then easing back down to 0.27x; the clip keeps its length (each beat's stretch
//   plays exactly its own footage), and before the first beat and after the last it plays at 1x;
// - Each look as tables over the 0.395 s between two beats at the default intensity (Velocity.Look); between beats that
//   are further apart the parts next to a beat keep their timing and the middle holds, and closer ones squeeze.
import CoreImage
import Foundation

public struct VelocityEffect: Codable, Sendable, Equatable {
  /// Which look ("flash", "blurshake", "fadeblur", "rainbow").
  public var kind: String
  /// The beats it follows, as fractions 0…1 along the piece's footage (as its curve's x), so a trim or a split keeps
  /// them where they are on the footage, as it does the curve.
  public var beats: [Double]
  /// Adjust's Intensity (0…1, nil: the look's own default), Speed (0…1, nil: 0.5) and Beat frequency (1…5,
  /// nil: 5, every beat).
  public var intensity: Double?
  public var speed: Double?
  public var frequency: Int?
  /// Music source: the sound the beats were found in, an audio track's clip id, or "video" for the clip's own.
  public var source: String?
  /// The number of its first beat (nil: 0), so a look that goes by the beat's number (Rainbow's colours) can count from
  /// a beat before its first. A cut keeps every beat, so it keeps this as it is.
  public var first: Int?

  public init(kind: String, beats: [Double], intensity: Double? = nil, speed: Double? = nil, frequency: Int? = nil, source: String? = nil,
              first: Int? = nil) {
    self.kind = kind; self.beats = beats; self.intensity = intensity; self.speed = speed; self.frequency = frequency; self.source = source
    self.first = first
  }

  /// The beats made usable: in order, no two at the same place. A split half or a trimmed clip also keeps the beats on
  /// the footage that was cut off (below 0 or above 1): see restricted.
  public var usable: [Double] {
    var out: [Double] = []
    for b in beats.filter({ $0.isFinite && abs($0) < 1e7 }).sorted() where out.last.map({ b - $0 > 1e-6 }) ?? true { out.append(b) }
    return out
  }
  /// The beats on its footage (0…1): the ones its speed changes round.
  public var inside: [Double] { usable.filter { $0 >= 0 && $0 <= 1 } }
  /// Its intensity, speed and beat frequency as set or by default.
  public var strength: Double { min(1, max(0, intensity ?? Velocity.defaultIntensity(kind))) }
  public var speedSetting: Double { min(1, max(0, speed ?? 0.5)) }
  public var frequencySetting: Int { min(5, max(1, frequency ?? 5)) }
  public var firstIndex: Int { max(0, first ?? 0) }
  /// The same beats, numbering and speed (so the same curve: Velocity.curve): only its look or intensity differs.
  public func sameTiming(_ o: VelocityEffect) -> Bool { usable == o.usable && firstIndex == o.firstIndex && speedSetting == o.speedSetting }
  /// Its look is one there is.
  public var known: Bool { Velocity.effects.contains { $0.kind == kind } }

  /// The part from fraction f0 to f1 of the footage (either may be beyond 0…1: a trim outwards), as an effect of its own:
  /// a split piece's half or a trimmed clip. Every beat is kept where it was on the footage, those now beyond its ends
  /// too (below 0 or above 1), so each beat keeps its number, a moment next to a cut is placed between the same two beats,
  /// the part-stretches at its ends keep their speed, and a trim back outwards finds its beats again.
  public func restricted(_ f0: Double, _ f1: Double) -> VelocityEffect {
    guard f1 > f0 else { return self }
    var v = self
    v.beats = usable.map { (($0 - f0) / (f1 - f0) * 1e9).rounded() / 1e9 }
    return v
  }
}

public enum Velocity {
  /// The looks: name, title, the intensity Adjust's slider starts at.
  public static let effects: [(kind: String, title: String, intensity: Double)] = [
    ("flash", "Flash", 0.5), ("blurshake", "Blur shake", 0.5), ("fadeblur", "Fade blur", 0.375), ("rainbow", "Rainbow", 0.5),
  ]
  public static func title(_ kind: String?) -> String { effects.first { $0.kind == kind }?.title ?? "Velocity" }
  public static func defaultIntensity(_ kind: String) -> Double { effects.first { $0.kind == kind }?.intensity ?? 0.5 }
  /// The seconds between two beats in the looks' and the speed's tables (151.9 BPM).
  public static let cycle = 0.395

  // MARK: Beats

  /// Beat frequency's five stops, as every how many beats: 5 is every beat; the others halve it each step.
  public static func every(_ frequency: Int) -> Int { [16, 8, 4, 2, 1][min(5, max(1, frequency)) - 1] }

  /// The beats a piece follows, as fractions of its footage: the beats of its sound (timeline seconds) that fall on it
  /// (`start`, `length` on the timeline at normal speed), every `every`th counted from the bar's first beat (`downbeat`),
  /// none before the music starts, and none within a tenth of a second of either end. `interval`: the song's beat spacing
  /// (else the beats' median gap), so every nth is counted on the song's beats even when only one of them is given.
  /// `strongOffBeats` (Beats' fourth stop, with `every` 2): the off-beats that stand out are kept too, those hitting
  /// nearer the hardest off-beat than a typical one (above halfway between the off-beats' middle strength and their
  /// strongest; `strengths`, one for each of `beats`: BeatGrid.strengths), so it lands between every other beat and every
  /// beat, unevenly spaced. Without strengths that tell them apart (none given, or within a tenth of each other: a click
  /// track), every other off-beat is.
  public static func pick(_ beats: [Double], downbeat: Double? = nil, musicStarts: Double = 0, start: Double, length: Double, every n: Int = 1,
                          interval known: Double? = nil, strengths: [Double]? = nil, strongOffBeats: Bool = false) -> [Double] {
    guard length > 0.2 else { return [] }
    let gaps = zip(beats, beats.dropFirst()).map { $1 - $0 }.sorted()
    let interval = known.flatMap { $0 > 0 ? $0 : nil } ?? (gaps.isEmpty ? 0 : gaps[gaps.count / 2])
    let origin = downbeat ?? beats.first ?? 0
    func count(_ b: Double) -> Int { Int(((b - origin) / interval).rounded()) }
    func mod(_ k: Int, _ m: Int) -> Int { ((k % m) + m) % m }
    // the strength an off-beat must beat: halfway from the off-beats' (lower) middle to their strongest
    var bar: Double? = nil
    if strongOffBeats, n > 1, interval > 0, let s = strengths, s.count == beats.count {
      let off = beats.indices.filter { mod(count(beats[$0]), n) != 0 }.map { s[$0] }.sorted()
      if let top = off.last, top - off[(off.count - 1) / 2] >= 0.1 { bar = (off[(off.count - 1) / 2] + top) / 2 }
    }
    return beats.indices.filter { i in
      let b = beats[i]
      guard b >= musicStarts - 0.02, b > start + 0.1, b < start + length - 0.1 else { return false }
      if n <= 1 || interval <= 0 { return true }
      let k = count(b)
      if mod(k, n) == 0 { return true }
      guard strongOffBeats else { return false }
      if let bar, let s = strengths { return s[i] > bar }
      return mod(k, 2 * n) == 2 * n - 1
    }.map { ((beats[$0] - start) / length * 1e6).rounded() / 1e6 }
  }

  /// A stretch of a sound on the timeline: from `from` to `to` (timeline seconds) it plays its file from `srcIn` (source
  /// seconds), `rate` times as fast (a lane sound's Speed; a clip's own sound, as a velocity effect finds its beats, is
  /// heard at normal speed: the effect keeps the clip's length).
  public struct Heard: Equatable, Sendable {
    public var srcIn: Double, from: Double, to: Double, rate: Double
    public init(srcIn: Double, from: Double, to: Double, rate: Double = 1) { self.srcIn = srcIn; self.from = from; self.to = to; self.rate = rate > 0 ? rate : 1 }
  }

  /// The part of the sound's file to listen to for the beats under `h` (source seconds): the whole file when it's no
  /// longer than `whole` seconds (a song: so the beats, their spacing and their count are the song's own, the same however
  /// the sound is cut up on the lane), else what's heard and `around` seconds either side.
  /// `near` (timeline seconds: the clip it's for): with a longer file only the part of `h` under it is listened to, so
  /// a few seconds of clip under an hour-long sound (or cut from an hour-long recording) never decodes the hour.
  public static func listening(_ h: Heard, fileLength: Double?, near: ClosedRange<Double>? = nil, whole: Double = 900, around: Double = 30) -> (from: Double, to: Double) {
    if let L = fileLength, L > 0, L <= whole { return (0, L) }
    var from = h.from, to = h.to
    if let near { from = max(from, near.lowerBound); to = min(to, near.upperBound); if to < from { to = from } }
    let a = h.srcIn + (from - h.from) * h.rate
    return (max(0, a - around), min(fileLength.map { $0 > 0 ? $0 : .infinity } ?? .infinity, a + (to - from) * h.rate + around))
  }

  /// The beats of `grid` (found in the file from source second `listenedFrom`) placed on the timeline where that audio
  /// plays in `h`, only those inside the stretch heard; with the song's bar's first beat, where its music starts and
  /// its beat spacing, placed the same way, so Beat frequency counts the song's beats however few the stretch holds.
  public static func placed(_ grid: BeatGrid, listenedFrom: Double, heard h: Heard) -> Placed {
    // (at a speed the song's own seconds come that much closer together on the timeline)
    func at(_ s: Double) -> Double { h.from + (s + listenedFrom - h.srcIn) / h.rate }
    let g = grid.keeping { at($0) >= h.from - 1e-9 && at($0) < h.to }
    return Placed(beats: g.beats.map(at), downbeat: at(grid.firstDownbeat), musicStarts: at(grid.musicStarts), interval: grid.interval / h.rate,
                  strengths: g.strengths)
  }
  /// A stretch's beats on the timeline (placed), with how hard each hits when known (BeatGrid.strengths).
  public struct Placed: Equatable, Sendable {
    public var beats: [Double], downbeat: Double, musicStarts: Double, interval: Double
    public var strengths: [Double]?
    public init(beats: [Double], downbeat: Double, musicStarts: Double, interval: Double, strengths: [Double]? = nil) {
      self.beats = beats; self.downbeat = downbeat; self.musicStarts = musicStarts; self.interval = interval
      self.strengths = strengths.flatMap { $0.count == beats.count ? $0 : nil }
    }
  }

  /// The beats a piece follows from every stretch of its sound (each found as `placed` gives it, picked as `pick`), in
  /// order: a sound split or trimmed on the lane gives the beats of each part where it plays.
  /// Every nth is counted from the song's bar's first beat; when that leaves a short clip with none (no bar's first beat
  /// falls on it: a 3 s clip at 60–90 BPM, every 8th or 16th on most short clips), it's counted from the first beat on
  /// the clip instead, so a clip with any beat on it always gets at least one (Beat frequency, Beats' Light).
  public static func pick(_ parts: [Placed], start: Double, length: Double, every n: Int = 1, strongOffBeats: Bool = false) -> [Double] {
    var all: [Double] = []
    for p in parts {
      all += pick(p.beats, downbeat: p.downbeat, musicStarts: p.musicStarts, start: start, length: length, every: n, interval: p.interval,
                  strengths: p.strengths, strongOffBeats: strongOffBeats)
    }
    if all.isEmpty, n > 1 {
      let on = parts.flatMap { p in pick(p.beats, musicStarts: p.musicStarts, start: start, length: length, every: 1, interval: p.interval) }
      if let first = on.min() {
        let origin = start + first * length
        for p in parts {
          all += pick(p.beats, downbeat: origin, musicStarts: p.musicStarts, start: start, length: length, every: n, interval: p.interval,
                      strengths: p.strengths, strongOffBeats: strongOffBeats)
        }
      }
    }
    var out: [Double] = []
    for b in all.sorted() where out.last.map({ b - $0 > 0.001 / max(length, 0.001) }) ?? true { out.append(b) }
    return out
  }

  // MARK: The speed

  /// Default velocity beat-ramp shape: slow into the beat, quick ramp up, then decelerating into the next beat.
  static let shape: [(w: Double, v: Double)] = [(0, 0.303), (0.005, 1.336), (0.375, 5.664), (0.824, 0.268), (1, 0.303)]

  /// The shape for Adjust's Speed (0…1; 0.5 is the default): its speeds raised to a power (0.4 at 0, 1.4 at 1, so
  /// it ramps less or more), then all scaled so the beat's stretch lasts exactly as long as its footage. Within the
  /// edit's speeds.
  static func shape(speed s: Double) -> [(w: Double, v: Double)] {
    var e = 0.4 + 1.2 * min(1, max(0, s))
    while true {
      let raw = shape.map { ($0.w, pow($0.v, e)) }
      // the stretch's timeline length for one second of footage: speeds changing evenly with the footage
      var t = 0.0
      for (p, q) in zip(raw, raw.dropFirst()) {
        let l = q.0 - p.0
        t += abs(q.1 - p.1) < 1e-12 ? l / p.1 : l * log(q.1 / p.1) / (q.1 - p.1)
      }
      let out = raw.map { ($0.0, $0.1 * t) }       // (speeds k times faster last 1/k as long: t → 1)
      let r = EditDocument.Piece.speeds
      if out.allSatisfy({ r.contains($0.1) }) || e <= 0.41 { return out.map { (w: $0.0, v: min(r.upperBound, max(r.lowerBound, $0.1))) } }
      e -= 0.05
    }
  }

  /// The speed over the beats' whole reach: from the earlier of the footage's start and the first beat to the later of
  /// its end and the last beat (fractions of the piece's footage, either may be beyond 0…1), as a curve over that reach.
  /// 1x up to the first beat, the beat's shape between each two, 1x after the last. Nil when no two beats have footage of
  /// the piece between them.
  /// `anyway`: also when no two beats have the piece's footage between them (a clip trimmed wholly past its beats: a trim
  /// back out over them plays them as the whole clip did).
  static func reach(_ beats: [Double], speed: Double, anyway: Bool = false) -> (curve: SpeedCurve, lo: Double, hi: Double)? {
    let b = VelocityEffect(kind: "", beats: beats).usable
    guard b.count >= 2, anyway || zip(b, b.dropFirst()).contains(where: { $1 > 0 && $0 < 1 }) else { return nil }
    let lo = min(0, b[0]), hi = max(1, b[b.count - 1]), w = hi - lo
    let sh = shape(speed: speed)
    let eps = 1e-6
    var pts: [[Double]] = [[lo, 1]]
    if b[0] - lo > eps { pts.append([b[0] - eps / 2, 1]) } else { pts = [] }
    for (u0, u1) in zip(b, b.dropFirst()) {
      for (i, k) in sh.enumerated() {
        if i == 0, let last = pts.last, abs(last[0] - u0) < eps, abs(last[1] - k.v) < 1e-9 { continue }   // (the last stretch's end)
        pts.append([u0 + k.w * (u1 - u0), k.v])
      }
    }
    if let last = b.last, hi - last > eps { pts.append([last + eps / 2, 1]); pts.append([hi, 1]) }
    return (SpeedCurve(kind: "velocity", points: pts.map { [($0[0] - lo) / w, $0[1]] }), lo, hi)
  }

  /// The speed curve for beats at footage fractions `beats` (see reach): each stretch between two beats plays exactly as
  /// long as its footage, so a clip given its beats keeps its length. Beats beyond the footage (a split half's or a
  /// trimmed clip's neighbours) give the part-stretches at its ends the speed that part of the whole beat had, so a cut
  /// clip plays exactly as it did there. Nil with nothing to speed up.
  public static func curve(beats: [Double], speed: Double = 0.5) -> SpeedCurve? {
    guard let r = reach(beats, speed: speed) else { return nil }
    let c = r.lo == 0 && r.hi == 1 ? r.curve : r.curve.restricted(-r.lo / (r.hi - r.lo), (1 - r.lo) / (r.hi - r.lo))
    return SpeedCurve(kind: "velocity", points: c.points.map { [($0[0] * 1e9).rounded() / 1e9, ($0[1] * 1e6).rounded() / 1e6] })
  }

  // MARK: Where a moment is between beats

  /// A moment of a piece against its beats: seconds since the beat before it and until the one after (nil when there's
  /// none), and the nearer beat's number (from 0).
  public struct Moment: Equatable, Sendable {
    public var since: Double?, until: Double?
    public var index: Int
    public init(since: Double?, until: Double?, index: Int) { self.since = since; self.until = until; self.index = index }

    /// Where it falls in the reference beat cycle (0…cycle): next to a beat it keeps its timing, the middle of a long gap
    /// holds, and between beats closer than the reference cycle it's squeezed.
    public var cycleTime: Double {
      let P = Velocity.cycle
      if let s = since, let u = until, s + u <= P { return s / (s + u) * P }
      if let s = since, s < P / 2 { return s }
      if let u = until, u < P / 2 { return P - u }
      return P / 2
    }
    /// Signed seconds (in the reference beat cycle) from the nearer beat: after it positive, before it negative.
    public var fromBeat: Double { let c = cycleTime; return c < Velocity.cycle / 2 ? c : c - Velocity.cycle }
  }

  /// The moment `t` timeline seconds into a piece whose beats show at `beatTimes` (timeline seconds into it, in order).
  public static func moment(at t: Double, beatTimes: [Double]) -> Moment? {
    guard !beatTimes.isEmpty else { return nil }
    // the first beat after t (a beat within a microsecond counts as on t, so a frame on a beat is placed the same however
    // the piece around it was cut: the beat's place there comes out a hair either side)
    var lo = 0, hi = beatTimes.count
    while lo < hi { let m = (lo + hi) / 2; if beatTimes[m] <= t + 1e-6 { lo = m + 1 } else { hi = m } }
    let prev = lo > 0 ? lo - 1 : nil, next = lo < beatTimes.count ? lo : nil
    let since = prev.map { max(0, t - beatTimes[$0]) }, until = next.map { beatTimes[$0] - t }
    let m = Moment(since: since, until: until, index: 0)
    let nearer = m.fromBeat >= 0 ? (prev ?? next!) : (next ?? prev!)
    return Moment(since: since, until: until, index: nearer)
  }

  /// The moment of a piece `t` timeline seconds in, its beats placed through `timeline` (footage fraction → timeline
  /// seconds into the piece; only those next to it are placed). `x` is t's footage fraction.
  public static func moment(_ v: VelocityEffect, x: Double, t: Double, timeline: (Double) -> Double) -> Moment? {
    let b = v.usable
    guard !b.isEmpty else { return nil }
    var lo = 0, hi = b.count
    while lo < hi { let m = (lo + hi) / 2; if b[m] <= x + 1e-9 { lo = m + 1 } else { hi = m } }
    let ids = [lo - 2, lo - 1, lo, lo + 1].filter { b.indices.contains($0) }   // (two either side: one may be on t)
    guard var m = moment(at: t, beatTimes: ids.map { timeline(b[$0]) }) else { return nil }
    m.index = ids[m.index] + v.firstIndex                  // (numbered as the whole clip's beats were)
    return m
  }

  /// Timeline seconds from footage fraction 0 to fraction `f` (any f, beyond 0…1 too) of footage `span` seconds long, as
  /// beats at `beats` with Speed `speed` play it (reach; 1x beyond the outermost beats): how a trim of a velocity clip,
  /// at either end and either way, times the footage it leaves or brings back.
  public static func time(toFraction f: Double, beats: [Double], speed: Double, span: Double) -> Double {
    Mapping(beats: beats, speed: speed, span: span).time(toFraction: f)
  }
  /// The footage fraction at timeline seconds `t` from fraction 0 (time(toFraction:)'s inverse).
  public static func fraction(atTime t: Double, beats: [Double], speed: Double, span: Double) -> Double {
    Mapping(beats: beats, speed: speed, span: span).fraction(atTime: t)
  }

  /// time(toFraction:) and fraction(atTime:) made once for many calls (a clip's beat marks, the Beats panel's waveform):
  /// its beats' reach and curve built once, each call then found by halving. The one implementation of both.
  public struct Mapping {
    let span: Double
    let r: (lo: Double, hi: Double)?
    let toTimeline: (Double) -> Double, toSource: (Double) -> (s: Double, v: Double)
    let zero: Double, length: Double
    public init(beats: [Double], speed: Double, span: Double) {
      self.span = span
      guard let r = Velocity.reach(beats, speed: speed, anyway: true), span > 0 else {
        self.r = nil; toTimeline = { $0 }; toSource = { ($0, 1) }; zero = 0; length = 0; return
      }
      let ext = span * (r.hi - r.lo)
      self.r = (r.lo, r.hi)
      toTimeline = r.curve.timelineMapper(span: ext); toSource = r.curve.mapper(span: ext)
      zero = toTimeline(-r.lo * span); length = r.curve.length(span: ext)
    }
    private func at(_ g: Double) -> Double {
      guard let r else { return g * span }
      return toTimeline((min(r.hi, max(r.lo, g)) - r.lo) * span)
    }
    public func time(toFraction f: Double) -> Double {
      guard let r else { return f * span }
      if f < r.lo { return at(r.lo) - zero - (r.lo - f) * span }
      if f > r.hi { return at(r.hi) - zero + (f - r.hi) * span }
      return at(f) - zero
    }
    public func fraction(atTime t: Double) -> Double {
      guard let r else { return span > 0 ? t / span : 0 }
      let lo = -zero, hi = length - zero
      if t < lo { return r.lo - (lo - t) / span }
      if t > hi { return r.hi + (t - hi) / span }
      return r.lo + toSource(t + zero).s / span
    }
  }

  /// When a beat at footage fraction `f` of a piece with effect `v` shows, in timeline seconds from the piece's start:
  /// through `timeline` (footage seconds from its in → timeline seconds) on the piece, and beyond its ends (a cut clip's
  /// neighbours) along the speed its beats give that cut-off footage (reach), which is how the whole clip played it.
  public static func beatTime(_ f: Double, _ v: VelocityEffect, span: Double, length: Double, timeline: (Double) -> Double) -> Double {
    if f >= 0 && f <= 1 { return timeline(f * span) }
    guard let r = reach(v.beats, speed: v.speedSetting, anyway: true) else { return f < 0 ? f * span : length + (f - 1) * span }
    let ext = span * (r.hi - r.lo)
    func at(_ g: Double) -> Double { r.curve.timeline(of: (g - r.lo) * span, span: ext) }
    return f < 0 ? -(at(0) - at(f)) : length + (at(f) - at(1))
  }

  /// The moment `t` timeline seconds into piece `p` (showing source time `s`).
  public static func moment(_ v: VelocityEffect, piece p: EditDocument.Piece, at t: Double, sourceTime s: Double) -> Moment? {
    let span = p.out - p.in
    guard span > 0 else { return nil }
    return moment(v, x: p.playedOffset(s) / span, t: t) { f in beatTime(f, v, span: span, length: p.length) { p.playedTimeline($0) } }
  }

  // MARK: The looks

  /// A look at one moment, at its default intensity: the colour (gain and lift per channel, in gamma-encoded 0…1),
  /// blurs (px of a 1080-wide frame), a shake (px, y down), a zoom (about the middle, or the bottom edge's middle) and a
  /// glow (a blurred copy mixed in).
  struct Look: Equatable {
    var gain = [1.0, 1.0, 1.0], lift = [0.0, 0.0, 0.0]
    var blur = 0.0, vblur = 0.0
    var dx = 0.0, dy = 0.0, zoom = 1.0, fromBottom = false
    var glow = 0.0, glowMix = 0.0
    /// The same look `k` times as strong (1: the default intensity), 0 leaving the picture as it was.
    func scaled(_ k: Double) -> Look {
      var l = Look()
      l.gain = gain.map { max(0, 1 + ($0 - 1) * k) }; l.lift = lift.map { $0 * k }
      l.blur = blur * k; l.vblur = vblur * k; l.dx = dx * k; l.dy = dy * k; l.zoom = 1 + (zoom - 1) * k; l.fromBottom = fromBottom
      l.glow = glow; l.glowMix = min(1, glowMix * k)
      return l
    }
    var none: Bool { var l = self; l.fromBottom = false; if l.glowMix == 0 { l.glow = 0 }; return l == Look() }
  }

  /// Linear between table rows [time, values…].
  static func along(_ rows: [[Double]], _ t: Double) -> [Double] {
    guard let first = rows.first, let last = rows.last else { return [] }
    if t <= first[0] { return Array(first.dropFirst()) }
    if t >= last[0] { return Array(last.dropFirst()) }
    let j = rows.firstIndex { $0[0] > t }!
    let p = rows[j - 1], q = rows[j], f = (t - p[0]) / (q[0] - p[0])
    return (1..<p.count).map { p[$0] + (q[$0] - p[$0]) * f }
  }

  // Fade blur: [time after the beat, gain, lift r g b (0–255), blur]: dark as the beat comes, a pale blurred wash on it
  // that fades over the next quarter second
  static let fadeTable: [[Double]] = [
    [0, 0.11, 178, 170, 158, 40], [0.025, 0.13, 179, 171, 163, 40], [0.041, 0.18, 171, 161, 151, 40], [0.058, 0.22, 162, 152, 142, 35],
    [0.074, 0.28, 151, 140, 129, 30], [0.091, 0.33, 142, 130, 119, 30], [0.107, 0.38, 130, 119, 109, 22], [0.123, 0.42, 120, 109, 100, 20],
    [0.140, 0.47, 107, 97, 88, 17], [0.156, 0.49, 93, 83, 75, 15], [0.173, 0.50, 77, 68, 62, 12], [0.189, 0.51, 64, 57, 51, 10],
    [0.206, 0.51, 51, 45, 40, 8], [0.222, 0.49, 41, 37, 32, 6], [0.239, 0.49, 31, 28, 24, 4], [0.255, 0.46, 24, 21, 18, 0],
    [0.272, 0.44, 17, 15, 13, 0], [0.288, 0.41, 12, 10, 9, 0], [0.304, 0.38, 7, 7, 5, 0], [0.321, 0.33, 4, 4, 3, 0],
    [0.337, 0.29, 2, 2, 1, 0], [0.354, 0.25, 0, 0, 0, 0], [0.370, 0.21, 0, 0, 0, 0], [0.387, 0.16, 0, 0, 0, 0], [0.395, 0.14, 0, 0, 0, 0],
  ]
  // Blur shake: [time after the beat, vertical blur, gain, lift (0–255)]; then its shake, held in steps: [from, dx, dy]
  static let shakeTable: [[Double]] = [[0, 0, 1, 0], [0.017, 0, 1, 0], [0.033, 25, 1.05, 2], [0.067, 50, 1.10, 9], [0.1, 50, 1.11, 11],
                                       [0.133, 30, 1.09, 7], [0.16, 0, 1, 0], [0.395, 0, 1, 0]]
  static let shakeSteps: [[Double]] = [[0, 0, 0], [0.017, 10, -20], [0.05, 7, -27], [0.083, 7, 2], [0.117, 7, 10], [0.15, -7, 15],
                                       [0.25, -9, -15], [0.32, 0, 0]]
  // Rainbow: each beat's colour in turn (pink, cyan, violet, yellow): its gain and lift (0–255) at the beat, where the
  // picture is also pushed in 5.5 % from its bottom edge and softly glows
  static let rainbow: [(gain: [Double], lift: [Double])] = [
    ([1.08, 1.08, 1.15], [40, -6, -5]), ([1.08, 1.11, 1.14], [-6, 30, 23]),
    ([1.10, 1.06, 1.13], [4, -4, 17]), ([1.07, 1.10, 1.12], [39, 35, -7]),
  ]

  /// The look of `kind` at moment `m`, at its default intensity.
  static func look(_ kind: String, _ m: Moment) -> Look {
    var l = Look()
    let c = m.cycleTime, d = m.fromBeat
    switch kind {
    case "flash":
      // a white added, a bell 0.07 s wide either side of the beat
      let w = exp(-d * d / (2 * 0.07 * 0.07))
      l.lift = [59, 59, 55].map { $0 / 255 * w }
    case "blurshake":
      let r = along(shakeTable, c)
      l.vblur = r[0]; l.gain = [r[1], r[1], r[1]]; l.lift = [r[2] / 255, r[2] / 255, r[2] / 255]
      if let s = shakeSteps.last(where: { c >= $0[0] }) { l.dx = s[1]; l.dy = s[2] }
    case "fadeblur":
      let r = along(fadeTable, c)
      l.gain = [r[0], r[0], r[0]]; l.lift = [r[1] / 255, r[2] / 255, r[3] / 255]; l.blur = r[4]
    case "rainbow":
      // the nearer beat's colour, strongest on it and gone half way to the next (a 10 % dimming stays)
      let w = cos(.pi * min(abs(d), cycle / 2) / cycle)
      let col = rainbow[((m.index % 4) + 4) % 4]
      l.gain = col.gain.map { 0.9 + ($0 - 0.9) * w }; l.lift = col.lift.map { $0 / 255 * w }
      l.zoom = 1 + 0.055 * w; l.fromBottom = true
      l.glow = 20; l.glowMix = 0.4 * w
    default: break
    }
    return l
  }

  /// The piece's picture with its velocity look at moment `m` (nil: none here), on a frame `scale` times 1080 wide.
  public static func applied(_ img: CIImage, _ v: VelocityEffect, at m: Moment?, scale: Double) -> CIImage {
    guard let m, v.known else { return img }
    let l = look(v.kind, m).scaled(v.strength / max(0.01, defaultIntensity(v.kind)))
    return applied(img, l, scale: scale)
  }

  static func applied(_ img: CIImage, _ l: Look, scale k: Double) -> CIImage {
    guard !l.none, !img.extent.isInfinite, !img.extent.isEmpty else { return img }
    let e = img.extent
    var out = img
    // place: pushed in about the middle and shaken (the edges carried out, so no gap shows)
    if l.zoom != 1 || l.dx != 0 || l.dy != 0 {
      let ay = l.fromBottom ? e.minY : e.midY            // (Core Image's y is up: the bottom edge is minY)
      out = out.clampedToExtent().transformed(by: CGAffineTransform(translationX: -e.midX, y: -ay)
        .concatenating(CGAffineTransform(scaleX: l.zoom, y: l.zoom))
        .concatenating(CGAffineTransform(translationX: e.midX + l.dx * k, y: ay - l.dy * k))).cropped(to: e)
    }
    if l.glow > 0.3 && l.glowMix > 0.001 {
      let soft = out.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: l.glow * k]).cropped(to: e)
      out = soft.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: out, kCIInputTimeKey: 1 - l.glowMix]).cropped(to: e)
    }
    if l.blur > 0.3 {
      out = out.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: l.blur * k]).cropped(to: e)
    }
    if l.vblur > 0.3 {
      // up and down only: squashed f times, blurred, stretched back (so across it's blurred only σ/f, a few pixels)
      let sigma = l.vblur * k, f = max(1, sigma / 5)
      let squash = CGAffineTransform(scaleX: 1, y: 1 / f)
      out = out.clampedToExtent().transformed(by: squash)
        .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: sigma / f])
        .transformed(by: squash.inverted()).cropped(to: e)
    }
    if l.gain != [1, 1, 1] || l.lift != [0, 0, 0] {
      out = out.applyingFilter("CILinearToSRGBToneCurve")
        .applyingFilter("CIColorMatrix", parameters: [
          "inputRVector": CIVector(x: l.gain[0], y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: l.gain[1], z: 0, w: 0),
          "inputBVector": CIVector(x: 0, y: 0, z: l.gain[2], w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
          "inputBiasVector": CIVector(x: l.lift[0], y: l.lift[1], z: l.lift[2], w: 0)])
        .applyingFilter("CIColorClamp")
        .applyingFilter("CISRGBToneCurveToLinear")
    }
    return out.cropped(to: e)
  }
}
