// Auto reframe: a clip's crop in the edit's shape that follows the main person through the clip, like a camera operator
// panning to keep them in the frame. The timeline editor finds the faces on the device (`track`, Vision, four times a
// second), picks the main person and sticks with them (`subject`), and makes the camera's path (`make`): with Camera
// moving speed at Slow the camera waits until the person has left the middle for a while and then glides over (the
// steady framing Reframe gives Clips), at Fast it follows them closely; in between it follows sooner and faster the
// further the slider is moved. The path is kept on the piece (EditDocument.Piece.reframe) as points of the clip's own
// upright pixels, so it's the same whatever the edit's shape: the crop is the largest box of the edit's shape round the
// point (`crop`), kept inside the picture. The render (Renderer.footage) and the editor's preview
// (TimelinePreview.drawn) both place the footage through `crop`, so they draw the same.
import Foundation
import AVFoundation
import CoreGraphics
import Vision

extension EditDocument {
  /// A piece's Auto reframe: the crop follows `path` (its own crop, `crop`, comes back when this is taken off).
  public struct AutoReframe: Codable, Sendable, Equatable {
    /// Camera moving speed: 0 Slow, 0.5 Normal (nil), 1 Fast.
    public var speed: Double?
    /// Where the crop's middle is, [source second, x, y] in the clip's upright pixels, in time order: in a straight line
    /// from one point to the next, holding before the first and after the last. Empty: no one was found, so the crop
    /// stays in the middle.
    public var path: [[Double]]
    public init(speed: Double? = nil, path: [[Double]]) { self.speed = speed; self.path = path }
    enum CodingKeys: String, CodingKey { case speed, path }
    /// Whatever's there (the AI may write anything): an edit with a broken one still opens and renders, the points that
    /// aren't three numbers left out (AutoReframe.tidy does the rest).
    public init(from decoder: Decoder) throws {
      guard case .object(let o)? = try? JSONValue(from: decoder) else { self.init(path: []); return }
      var speed: Double?
      if case .number(let n)? = o["speed"] { speed = n }
      var path: [[Double]] = []
      if case .array(let points)? = o["path"] {
        for p in points {
          guard case .array(let v) = p else { continue }
          let n = v.compactMap { if case .number(let x) = $0 { return x } else { return nil } }
          if n.count == 3 && v.count == 3 { path.append(n) }
        }
      }
      self.init(speed: speed, path: path)
    }
  }
}

public enum AutoReframe {
  /// One of the panel's shapes, and the edit's size in it: the longer side 1920 for the wide ones and 16:9, the
  /// shorter side 1080 for the rest, as the project's own sizes (Plan › Video size).
  public struct Shape: Sendable, Equatable, Identifiable {
    public let name: String
    public let width: Int, height: Int
    public var aspect: Double { Double(width) / Double(height) }
    public var id: String { name }
  }

  public static let original = "Original"
  public static let shapes: [Shape] = [
    Shape(name: "9:16", width: 1080, height: 1920), Shape(name: "16:9", width: 1920, height: 1080),
    Shape(name: "1:1", width: 1080, height: 1080), Shape(name: "4:3", width: 1440, height: 1080),
    Shape(name: "3:4", width: 1080, height: 1440), Shape(name: "5.8\"", width: 1080, height: 2338),
    Shape(name: "2:1", width: 1920, height: 960), Shape(name: "2.35:1", width: 1920, height: 818),
    Shape(name: "1.85:1", width: 1920, height: 1038),
  ]
  public static func shape(named name: String) -> Shape? { shapes.first { $0.name == name } }
  /// The shape an edit of this size is (within 1 %), nil for none of them.
  public static func shape(width: Int, height: Int) -> Shape? {
    guard width > 0, height > 0 else { return nil }
    let a = Double(width) / Double(height)
    return shapes.first { abs($0.aspect / a - 1) < 0.01 }
  }

  /// The most points a path keeps (a long clip's simplified path is far fewer: a point where it turns).
  public static let mostPoints = 20_000
  public static let normal = 0.5

  // MARK: drawing

  /// Whether a piece follows a path (a photo never does).
  public static func active(_ r: EditDocument.AutoReframe?, photo: Bool = false) -> Bool { r != nil && !photo }

  /// The crop's middle at source second `s`, nil for a path with no points (the middle of the picture).
  public static func point(_ r: EditDocument.AutoReframe, at s: Double) -> CGPoint? {
    let p = r.path
    guard let first = p.first, let last = p.last else { return nil }
    if s <= first[0] { return CGPoint(x: first[1], y: first[2]) }
    if s >= last[0] { return CGPoint(x: last[1], y: last[2]) }
    var lo = 0, hi = p.count - 1                    // the last point at or before s, found by halving
    while hi - lo > 1 { let m = (lo + hi) / 2; if p[m][0] <= s { lo = m } else { hi = m } }
    let a = p[lo], b = p[hi], w = b[0] > a[0] ? (s - a[0]) / (b[0] - a[0]) : 0
    return CGPoint(x: a[1] + (b[1] - a[1]) * w, y: a[2] + (b[2] - a[2]) * w)
  }

  /// The crop at source second `s` of a clip whose upright picture is `frame`, for an edit `aspect` wide for its height:
  /// the largest box of that shape round the path's point, inside the picture.
  public static func crop(_ r: EditDocument.AutoReframe, at s: Double, frame: CGSize, aspect: Double) -> CGRect {
    let box = Framing.centred(frame, aspect: aspect)
    guard let c = point(r, at: s) else { return box }
    return placed(box.size, at: c, in: frame)
  }

  /// A box `box` moved so its middle is on the path at source second `s`, kept inside the clip's upright picture
  /// `frame`; where it was with no point (no one found). The overlay's box on the frame keeps its shape while the part
  /// of the picture in it follows.
  public static func moving(_ r: EditDocument.AutoReframe, box: CGRect, at s: Double, frame: CGSize) -> CGRect {
    guard let c = point(r, at: s), frame.width > 0, frame.height > 0 else { return box }
    return placed(box.size, at: c, in: frame)
  }

  /// A box of `size` centred on `c`, moved back inside `frame` where it would leave it.
  static func placed(_ size: CGSize, at c: CGPoint, in frame: CGSize) -> CGRect {
    let x = min(max(c.x - size.width / 2, 0), max(0, frame.width - size.width))
    let y = min(max(c.y - size.height / 2, 0), max(0, frame.height - size.height))
    return CGRect(x: x, y: y, width: size.width, height: size.height)
  }

  /// A path as written by anyone (the AI too): points of three finite numbers, in time order, at most `mostPoints`; the
  /// speed within 0…1, nil at Normal.
  public static func tidy(_ r: EditDocument.AutoReframe?) -> EditDocument.AutoReframe? {
    guard let r else { return nil }
    let points = r.path.filter { $0.count == 3 && $0.allSatisfy { $0.isFinite && abs($0) < 1e7 } && $0[0] >= 0 }
      .sorted { $0[0] < $1[0] }.prefix(mostPoints)
    let speed = r.speed.flatMap { $0.isFinite ? min(1, max(0, $0)) : nil }
    return EditDocument.AutoReframe(speed: speed.flatMap { abs($0 - normal) < 0.005 ? nil : ($0 * 100).rounded() / 100 }, path: Array(points))
  }

  // MARK: finding the person

  /// The faces in one frame, in the clip's upright pixels (top-left origin).
  public struct Sample: Sendable, Equatable {
    public var t: Double
    public var faces: [CGRect]
    public init(t: Double, faces: [CGRect]) { self.t = t; self.faces = faces }
  }
  /// The faces through a stretch of a clip, and the upright picture's size.
  public struct Faces: Sendable, Equatable {
    public var frame: CGSize
    public var samples: [Sample]
    public init(frame: CGSize, samples: [Sample]) { self.frame = frame; self.samples = samples }
  }

  /// Every face every `step` seconds from source second `from` to `to`, on the device (Vision), `progress` 0…1 as it
  /// goes. Stops when its task is cancelled (throwing CancellationError).
  public static func track(_ asset: AVAsset, from: Double, to: Double, step: Double = 0.25, extraRotation: Int = 0,
                           decodeMax: Int = 640, progress: (@Sendable (Double) -> Void)? = nil) async throws -> Faces {
    guard let v = try await asset.loadTracks(withMediaType: .video).first else { throw RenderError("no video in the clip") }
    let (natural, xf) = try await v.load(.naturalSize, .preferredTransform)
    let shown = CGRect(origin: .zero, size: natural).applying(xf).size
    let rotated = extraRotation % 180 != 0
    let W = Double(abs(rotated ? shown.height : shown.width)), H = Double(abs(rotated ? shown.width : shown.height))
    let dur = try await asset.load(.duration).seconds
    let a = max(0, from), b = min(to, dur)
    let times = Frames.sampleTimes(from: a, to: max(a + 0.001, b - 0.01), step: step, cap: 2400)
    var samples: [Sample] = [], done = 0, failed = 0
    try await Frames.each(Frames.generator(asset, maxSize: decodeMax, tolerance: min(0.1, step / 2)), at: times) { t, img in
      try Task.checkCancellation()
      let req = faceRequest()
      // (a frame Vision couldn't look at, as when the app is in the background, isn't a frame with no one in it)
      do { try VNImageRequestHandler(cgImage: img, orientation: Orientation.cg(extraRotation), options: [:]).perform([req]) } catch { failed += 1; done += 1; return }
      let faces = (req.results ?? []).filter { $0.confidence > 0.5 }.map { f -> CGRect in
        let r = f.boundingBox
        return CGRect(x: r.minX * W, y: (1 - r.maxY) * H, width: r.width * W, height: r.height * H)
      }
      samples.append(Sample(t: (t * 1000).rounded() / 1000, faces: faces))
      done += 1
      progress?(Double(done) / Double(max(1, times.count)))
    }
    try Task.checkCancellation()
    // more frames it couldn't look at than it could, or none read at all: a failure, not a clip with no one in it
    if !times.isEmpty && (samples.isEmpty || failed > samples.count) { throw LookFailed(frames: times.count, failed: failed) }
    return Faces(frame: CGSize(width: W, height: H), samples: samples.sorted { $0.t < $1.t })
  }

  /// Looking for faces failed (Vision couldn't run, or no frame could be read): not the same as finding no one.
  public struct LookFailed: Error, Equatable { public let frames: Int, failed: Int }

  /// The main person's face middle in each sample, nil where they aren't seen. The largest face at the start; then
  /// whoever is nearest where that person was, so the camera doesn't hop between two people of about the same size. It
  /// moves to someone else only when they're clearly the main person (half as wide again, for a second) or the person
  /// it had has been gone half a second (a cut to another shot, or they've walked out).
  public static func subject(_ f: Faces) -> [(t: Double, at: CGPoint?)] {
    var cur: CGRect?, lost: Double?, bigger: Double?
    var out: [(t: Double, at: CGPoint?)] = []
    func area(_ r: CGRect) -> Double { r.width * r.height }
    func dist(_ a: CGRect, _ b: CGRect) -> Double { hypot(a.midX - b.midX, a.midY - b.midY) }
    for s in f.samples {
      guard let largest = s.faces.max(by: { area($0) < area($1) }) else {
        if cur != nil, lost == nil { lost = s.t }
        out.append((s.t, nil)); continue
      }
      guard let c = cur, lost.map({ s.t - $0 < 0.5 }) ?? true else {
        cur = largest; lost = nil; bigger = nil
        out.append((s.t, CGPoint(x: largest.midX, y: largest.midY))); continue
      }
      let near = s.faces.min { dist($0, c) < dist($1, c) }!
      guard dist(near, c) <= 1.5 * max(c.width, near.width) else {   // not them: someone else, while they're out of sight
        if lost == nil { lost = s.t }
        out.append((s.t, nil)); continue
      }
      lost = nil
      var pick = near
      if largest != near, area(largest) >= 2.25 * area(near) {
        if bigger == nil { bigger = s.t }
        if s.t - bigger! >= 1.0 { pick = largest; bigger = nil }
      } else { bigger = nil }
      cur = pick
      out.append((s.t, CGPoint(x: pick.midX, y: pick.midY)))
    }
    return out
  }

  // MARK: the camera

  /// How the camera moves at a Camera moving speed (0 Slow … 1 Fast): how far (a share of the crop) the person may drift
  /// from its middle before it moves, for how long (seconds) they must stay out first, how quickly it settles (seconds)
  /// and how fast it may go at most (crops a second).
  struct Follow: Equatable {
    var drift: Double, wait: Double, settle: Double, most: Double
    init(drift: Double, wait: Double, settle: Double, most: Double) { self.drift = drift; self.wait = wait; self.settle = settle; self.most = most }
    init(speed: Double) {
      let s = min(1, max(0, speed.isFinite ? speed : normal))
      func along(_ slow: Double, _ normal: Double, _ fast: Double) -> Double {
        s < 0.5 ? slow + (normal - slow) * s / 0.5 : normal + (fast - normal) * (s - 0.5) / 0.5
      }
      self.init(drift: along(0.22, 0.08, 0.02), wait: along(0.5, 0.25, 0), settle: along(0.9, 0.4, 0.15), most: along(0.35, 0.9, 2.4))
    }
  }

  /// The camera's path for a crop `aspect` wide for its height over source seconds `from`…`to`, at Camera moving speed
  /// `speed`. No one found: an empty path, the crop in the middle.
  public static func make(_ f: Faces, aspect: Double, speed: Double = normal, from: Double, to: Double) -> EditDocument.AutoReframe {
    let kept = abs(speed - normal) < 0.005 ? nil : (min(1, max(0, speed)) * 100).rounded() / 100
    let box = Framing.centred(f.frame, aspect: aspect).size
    let seen = subject(f).filter { $0.t >= from - 0.3 && $0.t <= to + 0.3 }
    guard to > from, box.width > 0, box.height > 0, seen.contains(where: { $0.at != nil }) else { return .init(speed: kept, path: []) }
    let follow = Follow(speed: speed)
    let lo = CGPoint(x: box.width / 2, y: box.height / 2), hi = CGPoint(x: f.frame.width - box.width / 2, y: f.frame.height - box.height / 2)
    func inside(_ p: CGPoint) -> CGPoint { CGPoint(x: min(max(p.x, lo.x), max(lo.x, hi.x)), y: min(max(p.y, lo.y), max(lo.y, hi.y))) }

    // where the person is, sample by sample: held where they weren't seen (before the first sighting, the first)
    var at: [(t: Double, p: CGPoint)] = []
    var last = seen.first { $0.at != nil }!.at!
    for s in seen { if let p = s.at { last = p }; at.append((s.t, inside(last))) }
    // where the camera is heading: it starts following the person once they've drifted out of the middle for `wait`,
    // and keeps following until they've held still for half a second (then it rests where they stopped)
    var aim: [(t: Double, p: CGPoint)] = []
    var goal = at[0].p, out: Double?, following = false, still: Double?
    for (k, s) in at.enumerated() {
      if following {
        goal = s.p
        let moved = k > 0 ? max(abs(s.p.x - at[k - 1].p.x) / box.width, abs(s.p.y - at[k - 1].p.y) / box.height) : 0
        if moved < follow.drift / 4 {
          if still == nil { still = s.t }
          if s.t - still! >= 0.5 - 1e-9 { following = false; still = nil }
        } else { still = nil }
      } else if max(abs(s.p.x - goal.x) / box.width, abs(s.p.y - goal.y) / box.height) > follow.drift {
        if out == nil { out = s.t }
        if s.t - out! >= follow.wait - 1e-9 { goal = s.p; following = true; out = nil }
      } else { out = nil }
      aim.append((s.t, goal))
    }
    func goalAt(_ t: Double) -> CGPoint {
      guard let j = aim.lastIndex(where: { $0.t <= t }) else { return aim[0].p }
      guard j + 1 < aim.count else { return aim[j].p }
      let a = aim[j], b = aim[j + 1], w = (t - a.t) / max(1e-6, b.t - a.t)
      return CGPoint(x: a.p.x + (b.p.x - a.p.x) * w, y: a.p.y + (b.p.y - a.p.y) * w)
    }
    // the camera glides after it, never faster than `most`, settling in about `settle` (a critically damped follow)
    let dt = 1.0 / 30
    var cam = goalAt(from), vx = 0.0, vy = 0.0
    var points: [[Double]] = []
    var t = from, n = 0
    while t < to + dt / 2 {
      if n > 0 {
        let g = goalAt(t)
        cam.x = damp(cam.x, g.x, &vx, settle: follow.settle, most: follow.most * box.width, dt: dt)
        cam.y = damp(cam.y, g.y, &vy, settle: follow.settle, most: follow.most * box.height, dt: dt)
      }
      if n % 3 == 0 || t + dt >= to + dt / 2 { points.append([min(t, to), cam.x, cam.y]) }
      n += 1; t = from + Double(n) * dt
    }
    let simple = simplified(points, within: 0.75).map { [($0[0] * 1000).rounded() / 1000, ($0[1] * 10).rounded() / 10, ($0[2] * 10).rounded() / 10] }
    return .init(speed: kept, path: Array(simple.prefix(mostPoints)))
  }

  /// One step of a critically damped follow of `target` (Game Programming Gems 4's smooth damp): smooth, no overshoot,
  /// at most `most` a second.
  static func damp(_ x: Double, _ target: Double, _ v: inout Double, settle: Double, most: Double, dt: Double) -> Double {
    let st = max(0.0001, settle), w = 2 / st, k = w * dt
    let e = 1 / (1 + k + 0.48 * k * k + 0.235 * k * k * k)
    let room = most * st
    let change = min(max(x - target, -room), room), to = x - change
    let temp = (v + w * change) * dt
    v = (v - w * temp) * e
    var y = to + (change + temp) * e
    if (target - x > 0) == (y > target) { y = target; v = (y - target) / dt }
    return y
  }

  /// The points a straight line between their neighbours doesn't already pass within `within` pixels of left out
  /// (Ramer–Douglas–Peucker, by time).
  static func simplified(_ p: [[Double]], within: Double) -> [[Double]] {
    guard p.count > 2 else { return p }
    var keep = [Bool](repeating: false, count: p.count)
    keep[0] = true; keep[p.count - 1] = true
    var stack = [(0, p.count - 1)]
    while let (a, b) = stack.popLast() {
      guard b > a + 1 else { continue }
      var worst = 0.0, at = a
      for i in (a + 1)..<b {
        let w = (p[i][0] - p[a][0]) / max(1e-9, p[b][0] - p[a][0])
        let d = max(abs(p[a][1] + (p[b][1] - p[a][1]) * w - p[i][1]), abs(p[a][2] + (p[b][2] - p[a][2]) * w - p[i][2]))
        if d > worst { worst = d; at = i }
      }
      if worst > within { keep[at] = true; stack.append((a, at)); stack.append((at, b)) }
    }
    return p.indices.filter { keep[$0] }.map { p[$0] }
  }
}
