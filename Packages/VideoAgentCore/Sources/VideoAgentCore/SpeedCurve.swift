// A piece's speed curve: its speed changes along it, following points of speed against position along the piece's
// footage (x 0…1 from its in to its out). How the speed goes from one point to the next is the curve's `timing`, saved
// with it:
// - "time": the speed changes evenly over the time the stretch takes, so a stretch of footage l from v0 to v1 lasts
//   2l / (v0 + v1). Its speed squared changes evenly along the footage.
// - none: the speed changes evenly along the footage, so the stretch lasts l·ln(v1/v0) / (v1 − v0).
// Either way time maps exactly both ways in closed form, the same here and in the app's caption JavaScript
// (CaptionDeriver.swift), and a curve cut at any moment gives two curves that play exactly as the whole one did
// (restricted).
import Foundation

public struct SpeedCurve: Codable, Sendable, Equatable {
  /// The preset it came from ("montage", "hero"…), nil for points set by hand.
  public var kind: String?
  /// [x, speed] pairs, x from 0 to 1 along the footage, speed within EditDocument.Piece.speeds.
  public var points: [[Double]]
  /// How the speed goes between points: "time", or nil for the first rule (evenly along the footage), which every
  /// curve saved before it keeps. Any other value plays as nil.
  public var timing: String?

  public init(kind: String? = nil, points: [[Double]], timing: String? = nil) { self.kind = kind; self.points = points; self.timing = timing }

  public static let evenTime = "time"
  public var evenInTime: Bool { timing == Self.evenTime }
  /// The same curve with other points (an edit, a cut): its kind and timing kept.
  public func with(points: [[Double]]) -> SpeedCurve { SpeedCurve(kind: kind, points: points, timing: timing) }

  /// The presets: name, title, points. They go beyond 0.25x–4x, where a kept pitch is put back in one step:
  /// TimeStretch.warp puts it back in two.
  public static let presets: [(kind: String, title: String, points: [[Double]])] = [
    ("montage", "Montage", [[0, 0.9], [0.1, 0.9], [0.5, 6.9], [0.65, 0.3], [0.8, 1], [1, 1]]),
    ("hero", "Hero", [[0, 1], [0.05, 1], [0.35, 5.6], [0.45, 0.5], [0.55, 0.5], [0.65, 5.6], [0.95, 1], [1, 1]]),
    ("bullet", "Bullet", [[0, 5], [0.4, 5], [0.46, 0.5], [0.54, 0.5], [0.6, 5], [1, 5]]),
    ("jumpcut", "Jump Cut", [[0, 0.6], [0.43, 0.6], [0.5, 6], [0.57, 0.6], [1, 0.6]]),
    ("flashin", "Flash In", [[0, 5.2], [0.4, 5.2], [0.6, 1], [1, 1]]),
    ("flashout", "Flash Out", [[0, 1], [0.4, 1], [0.6, 5.2], [1, 5.2]]),
  ]
  /// The presets this app had before: a clip saved with one keeps its own points and timing, and still reads as that
  /// preset.
  public static let firstPresets: [String: [[Double]]] = [
    "montage": [[0, 1], [0.12, 1], [0.28, 4], [0.45, 1], [0.6, 0.25], [0.75, 1], [1, 1]],
    "hero": [[0, 1], [0.18, 4], [0.32, 4], [0.5, 0.25], [0.68, 4], [0.82, 4], [1, 1]],
    "bullet": [[0, 4], [0.25, 4], [0.38, 0.25], [0.62, 0.25], [0.75, 4], [1, 4]],
    "jumpcut": [[0, 1], [0.6, 1], [0.72, 4], [0.84, 1], [1, 1]],
    "flashin": [[0, 4], [0.3, 4], [0.5, 1], [1, 1]],
    "flashout": [[0, 1], [0.5, 1], [0.7, 4], [1, 4]],
  ]
  /// A preset's title ("Bullet"), or "Custom" for points set by hand (Custom's, or set_edit's with no kind).
  public static func title(_ kind: String?) -> String { presets.first { $0.kind == kind }?.title ?? "Custom" }
  public static func preset(_ kind: String) -> SpeedCurve? {
    if kind == Self.custom { return SpeedCurve(kind: custom, points: customStart, timing: evenTime) }
    return presets.first { $0.kind == kind }.map { SpeedCurve(kind: $0.kind, points: $0.points, timing: evenTime) }
  }


  public static let custom = "custom"
  public static let customStart: [[Double]] = [[0, 1], [0.25, 1], [0.5, 1], [0.75, 1], [1, 1]]
  /// The most points a curve takes by hand, and how close two may come along the footage.
  public static let mostPoints = 20
  public static let closest = 0.01
  public static func handSpeed(_ v: Double) -> Double {
    let r = EditDocument.Piece.speeds
    return min(r.upperBound, max(r.lowerBound, (v * 10).rounded() / 10))
  }
  /// Whether it's points set by hand rather than a preset or a velocity effect's.
  public var isCustom: Bool { kind == nil || kind == Self.custom }

  /// The editor's height for a speed, -1…1: 0.1x at the bottom, 1x in the middle, 10x at the top, each half even in
  /// speed.
  public static func height(_ v: Double) -> Double {
    let r = EditDocument.Piece.speeds
    let s = min(r.upperBound, max(r.lowerBound, v))
    return s >= 1 ? (s - 1) / (r.upperBound - 1) : -(1 - s) / (1 - r.lowerBound)
  }
  /// The speed at a height on the editor's graph (height's inverse).
  public static func speed(atHeight h: Double) -> Double {
    let r = EditDocument.Piece.speeds, y = min(1, max(-1, h))
    return y >= 0 ? 1 + y * (r.upperBound - 1) : 1 + y * (1 - r.lowerBound)
  }

  /// The points as the editor shows them: knots, from 0 to 1.
  public var editable: [[Double]] { (knots ?? [(0, 1), (1, 1)]).map { [$0.x, $0.v] } }

  /// Point j moved to x along the footage at `speed`: the first and last stay at 0 and 1, the others between their
  /// neighbours (`closest` apart); the speed in a tenth within the edit's speeds.
  public func moving(_ j: Int, to x: Double, speed: Double) -> SpeedCurve {
    var p = editable
    guard p.indices.contains(j) else { return self }
    let nx: Double
    if j == 0 { nx = 0 } else if j == p.count - 1 { nx = 1 } else {
      let lo = p[j - 1][0] + Self.closest, hi = p[j + 1][0] - Self.closest
      nx = lo <= hi ? min(hi, max(lo, x)) : p[j][0]
    }
    p[j] = [(nx * 1e6).rounded() / 1e6, Self.handSpeed(speed)]
    return with(points: p)
  }

  /// A point added at x, on the line as the editor draws it there; nil when it has the most points already or x is
  /// closer than `closest` to one. The clip then plays through that speed there, so its length can change a little.
  public func adding(at x: Double) -> SpeedCurve? {
    let p = editable
    guard p.count < Self.mostPoints, x > 0, x < 1, !p.contains(where: { abs($0[0] - x) < Self.closest }) else { return nil }
    let rx = (x * 1e6).rounded() / 1e6, v = Self.handSpeed(Self.speed(atHeight: drawnHeight(at: rx)))
    var out = p
    out.insert([rx, v], at: p.firstIndex { $0[0] > rx } ?? p.count)
    return with(points: out)
  }

  public func removing(_ j: Int) -> SpeedCurve? {
    var p = editable
    guard j > 0, j < p.count - 1 else { return nil }
    p.remove(at: j)
    return with(points: p)
  }

  /// The point within `within` of x along the footage, the nearest; nil for none (the playhead isn't on a point).
  public func point(near x: Double, within: Double) -> Int? {
    let p = editable
    return p.indices.filter { abs(p[$0][0] - x) <= within }.min { abs(p[$0][0] - x) < abs(p[$1][0] - x) }
  }

  /// The points made usable: sorted, x within 0…1 and speeds within the edit's limits, starting at 0 and ending at 1
  /// (the end speeds carried out flat). Nil with no point.
  public var knots: [(x: Double, v: Double)]? {
    let r = EditDocument.Piece.speeds
    var k = points.compactMap { p -> (x: Double, v: Double)? in
      guard p.count >= 2, p[0].isFinite, p[1].isFinite, p[1] > 0 else { return nil }
      return (min(1, max(0, p[0])), min(r.upperBound, max(r.lowerBound, p[1])))
    }.sorted { $0.x < $1.x }
    guard let first = k.first, let last = k.last else { return nil }
    if first.x > 0 { k.insert((0, first.v), at: 0) }
    if last.x < 1 { k.append((1, last.v)) }
    return k
  }

  /// Seconds of footage played in each stretch between two points, the speeds at its ends, and its timeline seconds,
  /// for `span` seconds of footage.
  private func stretches(_ span: Double) -> [(l: Double, v0: Double, v1: Double, d: Double)] {
    guard let k = knots else { return [(span, 1, 1, span)] }
    return zip(k, k.dropFirst()).compactMap { p, q in
      let l = span * (q.x - p.x)
      guard l > 0 else { return nil }
      return (l, p.v, q.v, time(l, p.v, q.v, l))
    }
  }

  // The one place a stretch's timing is worked out, for both rules: a stretch of `l` seconds of footage whose speed
  // goes from v0 to v1.

  /// The timeline seconds `w` seconds of footage into the stretch.
  private func time(_ l: Double, _ v0: Double, _ v1: Double, _ w: Double) -> Double {
    if abs(v1 - v0) < 1e-9 { return w / v0 }
    if evenInTime { return 2 * w / (v0 + speed(l, v0, v1, w)) }       // (the speed even in time: its mean over the time)
    let v = v0 + (v1 - v0) * w / l
    return l * log(v / v0) / (v1 - v0)
  }
  /// The footage seconds into the stretch `r` timeline seconds in (time's inverse), and the speed there; `d` is the
  /// stretch's whole time.
  private func footage(_ l: Double, _ v0: Double, _ v1: Double, _ d: Double, _ r: Double) -> (w: Double, v: Double) {
    if abs(v1 - v0) < 1e-9 { return (min(l, r * v0), v0) }
    if evenInTime {
      let v = v0 + (v1 - v0) * min(1, r / d)
      return (min(l, r * (v0 + v) / 2), v)
    }
    let v = v0 * exp(r * (v1 - v0) / l)
    return (min(l, (v - v0) / (v1 - v0) * l), v)
  }
  /// The speed `w` seconds of footage into the stretch.
  private func speed(_ l: Double, _ v0: Double, _ v1: Double, _ w: Double) -> Double {
    let u = l > 0 ? min(1, max(0, w / l)) : 1
    return evenInTime ? (v0 * v0 + (v1 * v1 - v0 * v0) * u).squareRoot() : v0 + (v1 - v0) * u
  }

  /// Timeline seconds for `span` seconds of footage.
  public func length(span: Double) -> Double { stretches(span).reduce(0) { $0 + $1.d } }

  /// The footage seconds (from the piece's in) shown `t` timeline seconds into it.
  public func source(at t: Double, span: Double) -> Double {
    var s = 0.0, at = 0.0
    let st = stretches(span)
    for (i, x) in st.enumerated() {
      if t < at + x.d || i == st.count - 1 { return s + footage(x.l, x.v0, x.v1, x.d, min(max(0, t - at), x.d)).w }
      s += x.l; at += x.d
    }
    return s
  }

  /// The timeline seconds (from the piece's start) at which footage `s` seconds after its in shows.
  public func timeline(of s: Double, span: Double) -> Double {
    var from = 0.0, at = 0.0
    let st = stretches(span)
    for (i, x) in st.enumerated() {
      if s < from + x.l || i == st.count - 1 { return at + time(x.l, x.v0, x.v1, min(max(0, s - from), x.l)) }
      from += x.l; at += x.d
    }
    return at
  }

  /// `timeline(of:)` made once for many footage moments (a clip's beat marks): the same answer, found by halving.
  public func timelineMapper(span: Double) -> (Double) -> Double {
    let st = stretches(span)
    guard !st.isEmpty else { return { _ in 0 } }
    var starts: [(s: Double, at: Double)] = []
    var s = 0.0, at = 0.0
    for x in st { starts.append((s, at)); s += x.l; at += x.d }
    return { w in
      var lo = 0, hi = st.count - 1
      while lo < hi { let m = (lo + hi + 1) / 2; if w >= starts[m].s { lo = m } else { hi = m - 1 } }
      let x = st[lo]
      return starts[lo].at + time(x.l, x.v0, x.v1, min(max(0, w - starts[lo].s), x.l))
    }
  }

  /// `source(at:)` and the speed there, made once for many times (the sound's every sample).
  public func mapper(span: Double) -> (Double) -> (s: Double, v: Double) {
    let st = stretches(span)
    guard !st.isEmpty else { return { _ in (0, 1) } }
    var starts: [(s: Double, at: Double)] = []
    var s = 0.0, at = 0.0
    for x in st { starts.append((s, at)); s += x.l; at += x.d }
    return { t in
      // the last stretch starting at or before t (a velocity effect's curve has hundreds: found by halving)
      var lo = 0, hi = st.count - 1
      while lo < hi { let m = (lo + hi + 1) / 2; if t >= starts[m].at { lo = m } else { hi = m - 1 } }
      let i = lo
      let x = st[i], f = footage(x.l, x.v0, x.v1, x.d, min(max(0, t - starts[i].at), x.d))
      return (starts[i].s + f.w, f.v)
    }
  }

  /// The speed at footage `s` seconds after its in.
  public func speed(atSource s: Double, span: Double) -> Double {
    guard let k = knots, span > 0 else { return 1 }
    let x = min(1, max(0, s / span))
    guard let j = k.firstIndex(where: { $0.x >= x }) else { return k.last!.v }
    if j == 0 || k[j].x == k[j - 1].x { return k[j].v }
    let p = k[j - 1], q = k[j]
    return speed(q.x - p.x, p.v, q.v, x - p.x)
  }

  /// How the curve editor (and its tiles) draw the line at x along the footage, on the editor's scale (`height`): between
  /// two points a smooth S (a quintic smoothstep), flat at each point. It's the drawing only: the clip plays
  /// `speed(atSource:span:)` (even over time between points), so the timing, the durations and the saved video are as
  /// they were.
  public func drawnHeight(at x: Double) -> Double {
    guard let k = knots else { return 0 }
    let x = min(1, max(0, x))
    guard let j = k.firstIndex(where: { $0.x >= x }) else { return Self.height(k.last!.v) }
    if j == 0 || k[j].x - k[j - 1].x < 1e-9 { return Self.height(k[j].v) }
    let p = k[j - 1], q = k[j], t = (x - p.x) / (q.x - p.x), s = t * t * t * (t * (6 * t - 15) + 10)
    let a = Self.height(p.v), b = Self.height(q.v)
    return a + (b - a) * s
  }

  /// Its slowest and fastest speeds.
  public var range: ClosedRange<Double> {
    let v = (knots ?? [(0, 1)]).map(\.v)
    return v.min()!...v.max()!
  }

  /// The part of the curve from fraction f0 to f1 of the footage, as a curve of its own (a split piece's half):
  /// played over that part of the footage, it plays exactly as the whole curve did there.
  public func restricted(_ f0: Double, _ f1: Double) -> SpeedCurve {
    guard let k = knots, f1 > f0 else { return self }
    func at(_ x: Double) -> Double { speed(atSource: x, span: 1) }
    var pts: [[Double]] = [[0, at(f0)]]
    for p in k where p.x > f0 && p.x < f1 { pts.append([(p.x - f0) / (f1 - f0), p.v]) }
    pts.append([1, at(f1)])
    return with(points: pts)
  }
}
