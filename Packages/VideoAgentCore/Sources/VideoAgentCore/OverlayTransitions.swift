// Transitions between two overlays butted on one row. A transition dropped on the join of two upper-track clips is a real
// transition there, as a cut's on the main track: one block on the join, saved on the incoming overlay
// (EditDocument.ClipOverlay.transition), drawn by the main track's own drawing (Look.transitioned) between the two of
// them.
// - Where: the overlay on the incoming one's row whose end meets its start, within `overlayJoinSlack` (the editor's:
//   TimelineCut.clipOverlayJoin, which saves it on the transition as `from`, the outgoing overlay's id; a saved edit's:
//   that one, or with none named the one on its row as the rows are read off the order, EditDocument.clipOverlayJoin).
// - When: centred on the join, as a cut's: its length, no more than half the shorter of the two
//   (TimelineCut.transitionCap), from half of it before the join to half after.
// - What: each of the two drawn over the picture beneath them as it is then, and the transition run between those two
//   pictures, so neither the main track nor anything under them shows through between the two, as it did when the drop
//   made an Out on one and an In on the other. A blending kind's other overlay runs on past its end (the outgoing one) or
//   from before its start (the incoming one) at its speed, within its file, held on its last (or first) frame where the
//   file has none and always for a photo, a curve, a velocity effect or a reversed one; its In, Out and Combo are left
//   off there (the transition is how it goes and comes). A kind that peaks on the join draws on whichever is showing.
import CoreImage
import Foundation

extension EditDocument {
  /// A transition at the join into an overlay (ClipOverlay.transition): one of the main track's kinds, `dur` seconds long
  /// (nil: the kind's own length, TimelineCut.defaultLength).
  public struct OverlayTransition: Codable, Equatable, Sendable {
    public var kind: String
    public var dur: Double?
    /// The overlay it comes from (its `id`), as the editor saw the join: the one on the incoming overlay's row whose end
    /// meets its start. Nil (an edit written by hand or by the AI): worked out from the rows (clipOverlayJoin).
    public var from: String?
    public init(kind: String, dur: Double? = nil, from: String? = nil) { self.kind = kind; self.dur = dur; self.from = from }
  }

  /// How far apart one overlay's end and the next one's start may be for the two to be joined (the editor's drop reaches
  /// a join this near: MacTransitionDropTarget).
  public static let overlayJoinSlack = 0.15

  /// The overlay whose end meets overlay k's start (within `overlayJoinSlack`), the one its transition comes from: the
  /// one its transition names (`from`, the editor's join, saved with it), and with no name the one on k's row (the rows
  /// read off the order, as the editor reads them on opening: TimelineCut.clipOverlayRows); of those the nearest, and of
  /// two as near the one listed last before it. Nil for none.
  public func clipOverlayJoin(into k: Int) -> Int? {
    guard clipOverlays.indices.contains(k), clipOverlays[k].valid, clipOverlays[k].disabled != true else { return nil }
    let b = clipOverlays[k]
    var found = clipOverlays.indices.filter { j in
      let a = clipOverlays[j]
      return j != k && a.valid && a.disabled != true && a.from < b.from && abs(a.to - b.from) <= Self.overlayJoinSlack + 1e-9
    }
    if let from = b.transition?.from, !from.isEmpty {
      found = found.filter { clipOverlays[$0].id == from }
    } else if !found.isEmpty {
      let rows = Self.clipOverlayRows(clipOverlays)
      found = found.filter { rows[$0] == rows[k] }
    }
    return found.min { x, y in
      let gx = abs(clipOverlays[x].to - b.from), gy = abs(clipOverlays[y].to - b.from)
      if abs(gx - gy) > 1e-9 { return gx < gy }
      return (x < k ? k - x : clipOverlays.count + x) < (y < k ? k - y : clipOverlays.count + y)
    }
  }

  /// The lane's rows read off the overlays' order, as the editor reads a saved edit's (TimelineCut.clipOverlayRows with
  /// no row of its own kept): each one row under the lowest of those before it that it overlaps in time, the first row
  /// when it overlaps none (one that can't be drawn is on none: -1). Only which share a row matters here.
  static func clipOverlayRows(_ list: [ClipOverlay]) -> [Int] {
    var rows: [Int] = []
    for (j, o) in list.enumerated() {
      guard o.valid else { rows.append(-1); continue }
      var r = 0
      for k in 0..<j where rows[k] >= 0 && list[k].from < o.to - 1e-9 && o.from < list[k].to - 1e-9 { r = max(r, rows[k] + 1) }
      rows.append(r)
    }
    return rows
  }

  /// The transition at the join into overlay k as it's drawn: from overlay `out`, centred on k's start (`seam`), `dur`
  /// long (its length, no more than half the shorter of the two, as at a cut: TimelineCut.transitionCap). Nil for none.
  public func clipOverlayTransition(into k: Int) -> (out: Int, seam: Double, dur: Double, kind: String)? {
    guard clipOverlays.indices.contains(k), let tr = clipOverlays[k].transition, !tr.kind.isEmpty, let j = clipOverlayJoin(into: k) else { return nil }
    let own = tr.dur.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? TimelineCut.defaultLength(tr.kind)
    let cap = TimelineCut.transitionCap(before: clipOverlays[j].length, after: clipOverlays[k].length)
    return (j, clipOverlays[k].from, max(0.04, min(own, TimelineCut.longestTransition, cap)), tr.kind)
  }

  /// Overlay `o` as it's drawn at timeline second `t` outside its own stretch, as the other overlay of a blending
  /// transition at its join: a copy moved along the timeline to show at t, its footage running on at its speed from its
  /// last frame (t past its end) or from before its first (t before its start), within its file (`fileLength`, when
  /// known), its keyframes moved along with it (they hold as they are by the join); held still for a photo, a curve, a
  /// velocity effect or a reversed one. Its In, Out and Combo are left off.
  public static func overlayRunOn(_ o: ClipOverlay, at t: Double, photo: Bool, fileLength: Double?, fps: Double) -> ClipOverlay {
    var c = o
    c.enter = nil; c.exit = nil; c.combo = nil
    // (the moment inside it the copy is drawn as: a frame before its end, or its start)
    let edge = t >= o.to ? o.to - min(1 / max(1, fps), o.length / 2) : o.from
    let dt = t - edge
    c.from = o.from + dt
    guard !photo, o.curved == nil, o.velocity?.known != true, !o.reversed, o.frozen == nil else { return c }
    let at = o.source(at: edge)
    var target = max(0, at + dt * o.rate)
    if let l = fileLength, l.isFinite, l > 0 { target = min(target, max(at, l - 0.05)) }
    let shift = target - at
    guard abs(shift) > 1e-9 else { return c }
    c.in += shift; c.out += shift
    c.keyframes = c.keyframes?.map { k in var k = k; k.t += shift; return k }
    return c
  }
}

extension Renderer {
  /// The transition at a join of two overlays whose window holds timeline second t: from overlay `out` into overlay
  /// `into`, as the main track's drawing takes it (`tr`, at the join, its drawn length), its progress `p` (0…1 over the
  /// window), the peaking kinds' envelope `env` (1 on the join) and which side of the join t is (`before`).
  struct OverlayTransitionNow {
    let out: Int, into: Int
    let tr: EditDocument.Transition
    let p: Double, env: Double, before: Bool, blending: Bool
  }

  /// Every transition at a join of two overlays whose window holds timeline second t, in the lane's order: two on
  /// different rows play at once. An overlay is in one of them at most (the first that has it).
  func overlayTransitions(at t: Double) -> [OverlayTransitionNow] {
    guard doc.clipOverlays.contains(where: { $0.transition != nil }) else { return [] }
    var found: [OverlayTransitionNow] = [], taken = Set<Int>()
    for k in doc.clipOverlays.indices where doc.clipOverlays[k].transition != nil {
      guard let w = doc.clipOverlayTransition(into: k), !taken.contains(k), !taken.contains(w.out) else { continue }
      let h = w.dur / 2
      guard t >= w.seam - h, t < w.seam + h else { continue }
      let p = (t - (w.seam - h)) / w.dur
      taken.insert(k); taken.insert(w.out)
      found.append(OverlayTransitionNow(out: w.out, into: k, tr: EditDocument.Transition(at: w.seam, kind: w.kind, dur: w.dur), p: p,
                                        env: 1 - abs(2 * p - 1), before: t < w.seam, blending: Self.blending(w.kind)))
    }
    return found
  }

  /// The overlays of the blending transitions at joins at t that aren't showing then (the incoming one before the join,
  /// the outgoing one after its end), each as it's drawn there (EditDocument.overlayRunOn): they're among the overlays
  /// showing (clipOverlaysShowing), so their frames are read and drawn as the others' are.
  func overlayTransitionPartners(at t: Double) -> [(j: Int, o: EditDocument.ClipOverlay)] {
    overlayTransitions(at: t).filter(\.blending).flatMap { now in
      [now.out, now.into].compactMap { j -> (j: Int, o: EditDocument.ClipOverlay)? in
        let o = doc.clipOverlays[j]
        guard t < o.from || t >= o.to, o.valid, let url = media[o.clip] else { return nil }
        return (j, EditDocument.overlayRunOn(o, at: t, photo: MediaKind.of(url) == .photo, fileLength: partnerSeconds[o.clip], fps: Double(doc.format.fps)))
      }
    }
  }

  /// How much further than its own stretch an overlay may be drawn: half the longest transition, when the edit has an
  /// overlay transition (its pictures are made ready that much sooner).
  var overlayTransitionReach: Double { doc.clipOverlays.contains { $0.transition != nil } ? TimelineCut.longestTransition / 2 : 0 }

  /// Learns the length of each outgoing overlay's file whose transition's window meets [a, b), so it runs on no further
  /// than its file (preparePartners).
  func prepareOverlayPartners(from a: Double, to b: Double) async {
    for k in doc.clipOverlays.indices where doc.clipOverlays[k].transition != nil {
      guard let w = doc.clipOverlayTransition(into: k), w.seam + w.dur / 2 > a, w.seam - w.dur / 2 < b else { continue }
      let clip = doc.clipOverlays[w.out].clip
      guard partnerSeconds[clip] == nil, let url = media[clip], MediaKind.of(url) != .photo else { continue }
      if let d = try? await asset(clip).load(.duration).seconds, d.isFinite, d > 0 { partnerSeconds[clip] = d }
    }
  }

  /// The two overlays of the transition `now` drawn over `img` (the picture beneath them at t): each laid over it as it
  /// is, and the transition run between the two pictures (Look.transitioned, as at a cut). One of them not drawn (gone
  /// from the frame, hidden, its file missing) is the picture beneath.
  func overlayTransitionDrawn(over img: CIImage, _ now: OverlayTransitionNow, t: Double, frame: CGRect, layers: [Int: CIImage]) -> CIImage {
    let a = clipOverlaysDrawn(over: img, t: t, frame: frame, layers: layers, only: now.out, alone: true)
    let b = clipOverlaysDrawn(over: img, t: t, frame: frame, layers: layers, only: now.into, alone: true)
    let k = frame.width / Double(max(1, doc.format.width))
    return transitioned(now.before ? a : b, t: t, prev: now.blending ? (now.before ? b : a) : nil, frame: frame, scale: k,
                        given: (now.tr, now.p, now.env, now.before)).cropped(to: frame)
  }

  /// A key for the chunked render's frame (ChunkedRender): the transitions at joins at t and how far through each is.
  func overlayTransitionKey(at t: Double) -> String {
    overlayTransitions(at: t).map { now in "|cot:\(now.out)>\(now.into):\(now.tr.kind):\(String(format: "%.4f", now.p))" }.joined()
  }
}

extension TimelineCut {
  /// The overlay on overlay k's row whose end meets k's start (within EditDocument.overlayJoinSlack), the one a
  /// transition into k comes from: the nearest. Nil for none.
  public func clipOverlayJoin(into k: Int) -> Int? {
    guard clipOverlays.indices.contains(k), !clipOverlays[k].disabled else { return nil }
    let rows = clipOverlayRows, b = clipOverlays[k]
    return clipOverlays.indices.filter { j in
      j != k && rows[j] == rows[k] && !clipOverlays[j].disabled && clipOverlays[j].from < b.from
        && abs(clipOverlays[j].to - b.from) <= EditDocument.overlayJoinSlack + 1e-9
    }.min { abs(clipOverlays[$0].to - b.from) < abs(clipOverlays[$1].to - b.from) }
  }

  /// The longest the transition into overlay k can be (half the shorter of it and the one before it, as at a cut:
  /// transitionCap); `longestTransition` with no join.
  public func clipOverlayTransitionCap(_ k: Int) -> Double {
    guard let j = clipOverlayJoin(into: k) else { return Self.longestTransition }
    return Self.transitionCap(before: clipOverlays[j].length, after: clipOverlays[k].length)
  }

  /// How long the transition into overlay k runs as drawn (its length, up to the cap at its join); nil with none, or
  /// where its join is gone.
  public func clipOverlayTransitionLength(_ k: Int) -> Double? {
    guard clipOverlays.indices.contains(k), let t = clipOverlays[k].transition, clipOverlayJoin(into: k) != nil else { return nil }
    return min(t.dur, clipOverlayTransitionCap(k))
  }

  /// Every transition at a join of two overlays whose window holds timeline second t, in the lane's order (two on
  /// different rows play at once, as the saved video draws them: Renderer.overlayTransitions). An overlay is in one of
  /// them at most.
  public func clipOverlayTransitionWindows(at t: Double) -> [(out: Int, into: Int, seam: Double, dur: Double)] {
    var found: [(out: Int, into: Int, seam: Double, dur: Double)] = [], taken = Set<Int>()
    for k in clipOverlays.indices where clipOverlays[k].transition != nil {
      guard let j = clipOverlayJoin(into: k), let d = clipOverlayTransitionLength(k), !taken.contains(k), !taken.contains(j) else { continue }
      let seam = clipOverlays[k].from
      if t >= seam - d / 2, t < seam + d / 2 { found.append((j, k, seam, d)); taken.insert(j); taken.insert(k) }
    }
    return found
  }

  public func clipOverlayTransitionWindow(at t: Double) -> (out: Int, into: Int, seam: Double, dur: Double)? {
    clipOverlayTransitionWindows(at: t).first
  }

  /// The transitions at joins of two overlays whose window comes within `reach` of timeline second t (the preview draws
  /// their pictures ahead: clipOverlayTransitionMoments), in the lane's order.
  public func clipOverlayTransitionWindows(near t: Double, reach: Double) -> [(out: Int, into: Int, seam: Double, dur: Double)] {
    guard clipOverlays.contains(where: { $0.transition != nil }) else { return [] }
    return clipOverlays.indices.compactMap { k in
      guard clipOverlays[k].transition != nil, let j = clipOverlayJoin(into: k), let d = clipOverlayTransitionLength(k) else { return nil }
      let seam = clipOverlays[k].from
      return seam + d / 2 > t - reach && seam - d / 2 < t + reach ? (j, k, seam, d) : nil
    }
  }

  /// The transition at the join into overlay k (nil: none). Only where another overlay on its row ends at its start.
  public mutating func setClipOverlayTransition(_ k: Int, _ t: CutTransition?) {
    guard clipOverlays.indices.contains(k) else { return }
    if t != nil, clipOverlayJoin(into: k) == nil { return }
    clipOverlays[k].transition = t.map { CutTransition(kind: $0.kind, dur: min(Self.longestTransition, max(0.1, Self.round($0.dur)))) }
  }

  /// After any change: each overlay transition whose join is gone (a clip moved, trimmed, deleted or put on another row
  /// away from it) taken off the overlay, as a cut that's gone takes its transition with it, so it never comes back by
  /// itself on a join someone else makes later. Undo brings it back with the rest. Whether any went.
  @discardableResult public mutating func dropBrokenOverlayTransitions() -> Bool {
    guard clipOverlays.contains(where: { $0.transition != nil }) else { return false }
    let gone = clipOverlays.indices.filter { clipOverlays[$0].transition != nil && clipOverlayJoin(into: $0) == nil }
    for k in gone { clipOverlays[k].transition = nil }
    return !gone.isEmpty
  }

  /// The overlay transitions as the edit keeps them (`out["clipOverlays"]`, in the lane's order): each one whose join is
  /// still there; one whose join is gone (a clip moved or trimmed away from it) is left off, as a cut that's gone takes
  /// its transition with it. Each is saved with the overlay it comes from (`from`, that overlay's `id`, given one here
  /// if it has none), so the saved video draws the join the editor shows, whatever rows it would read.
  func savedOverlayTransitions(_ out: inout [String: Any]) {
    guard var list = out["clipOverlays"] as? [[String: Any]], list.count == clipOverlays.count else { return }
    for k in list.indices {
      if let t = clipOverlays[k].transition, let j = clipOverlayJoin(into: k) {
        let named = (list[j]["id"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let id = named ?? {
          let taken = Set(list.compactMap { $0["id"] as? String })
          var made = "join\(clipOverlays[j].tag.value)"
          while taken.contains(made) { made += "x" }
          return made
        }()
        list[j]["id"] = id
        list[k]["transition"] = ["kind": t.kind, "dur": Self.round(t.dur), "from": id]
      } else { list[k]["transition"] = nil }
    }
    out["clipOverlays"] = list
  }

  /// The overlay transitions of an edit whose lane is saved as it was written (nothing on it changed here, nothing moved
  /// with the footage: `out["clipOverlays"]` is the written list): each one whose join the editor sees and that names no
  /// overlay it comes from (the AI's, or one from an app before `from`) given the outgoing overlay's `id` as `from`, that
  /// overlay given an `id` if it has none, by the overlays' places in the written list (`origin`), as a changed lane's
  /// are (savedOverlayTransitions); nothing else of the lane is touched, and one that names one already is left as it is.
  /// Only when the edit saved differs from `edit` otherwise: an edit nothing changed in comes back as it was (apply), so
  /// the editor never finds a change to save in one just opened.
  func namedOverlayJoins(_ out: inout [String: Any], unless edit: [String: Any]) {
    guard clipOverlays.contains(where: { $0.transition != nil }), var list = out["clipOverlays"] as? [[String: Any]] else { return }
    var names: [(into: Int, from: Int)] = []
    for k in clipOverlays.indices where clipOverlays[k].transition != nil {
      guard let j = clipOverlayJoin(into: k), let ok = clipOverlays[k].origin, let oj = clipOverlays[j].origin, ok != oj,
            list.indices.contains(ok), list.indices.contains(oj), let tr = list[ok]["transition"] as? [String: Any],
            ((tr["from"] as? String) ?? "").isEmpty else { continue }
      names.append((ok, oj))
    }
    guard !names.isEmpty, !NSDictionary(dictionary: out).isEqual(to: edit) else { return }
    for (k, j) in names {
      let id = (list[j]["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? {
        let taken = Set(list.compactMap { $0["id"] as? String })
        var made = "join\(j)"
        while taken.contains(made) { made += "x" }
        return made
      }()
      list[j]["id"] = id
      var tr = (list[k]["transition"] as? [String: Any]) ?? [:]
      tr["from"] = id
      list[k]["transition"] = tr
    }
    out["clipOverlays"] = list
  }

  /// The moments the editor's preview draws the picture of the transitions at joins of two overlays at, ahead of the
  /// playhead at t (OverlayTransitionFrames, in the app): every frame of each window within `reach` of t, at the edit's
  /// rate `fps` while that's no more than `framesKept` of them, else 15 a second, else 7.5, as the main track's moving
  /// frames are kept (TimelinePreview.prefetchesEdges), each on its frame's start (where the player's clock shows it);
  /// `step` is how long each is shown. Ahead of t first, nearest first, then behind it.
  public func clipOverlayTransitionMoments(near t: Double, reach: Double, fps: Double) -> [(at: Double, step: Double)] {
    guard clipOverlays.contains(where: { $0.transition != nil }) else { return [] }
    var found: [(at: Double, step: Double)] = []
    for k in clipOverlays.indices where clipOverlays[k].transition != nil {
      guard let d = clipOverlayTransitionLength(k) else { continue }
      let a = clipOverlays[k].from - d / 2, b = clipOverlays[k].from + d / 2
      guard b > t - reach, a < t + reach else { continue }
      let rate = [max(1, fps), 15, 7.5].first { d * $0 <= Double(Self.framesKept) } ?? 7.5
      for n in Int((a * rate - 1e-6).rounded(.up))... {
        let m = Double(n) / rate
        guard m < b - 1e-9 else { break }
        if !found.contains(where: { abs($0.at - m) < 1e-6 }) { found.append((m, 1 / rate)) }
      }
    }
    return found.sorted { x, y in (x.at < t - 1e-6) == (y.at < t - 1e-6) ? abs(x.at - t) < abs(y.at - t) : x.at >= t - 1e-6 }
  }

  /// The most frames of one join's window the preview keeps (clipOverlayTransitionMoments), about as many as the main
  /// track keeps of a transition's other shot.
  public static let framesKept = 32

  /// An overlay's saved transition (`clipOverlays[].transition`): its kind, and its length or its kind's own.
  static func overlayTransition(_ v: Any?) -> CutTransition? {
    guard let d = v as? [String: Any], let kind = d["kind"] as? String, !kind.isEmpty else { return nil }
    return CutTransition(kind: kind, dur: min(longestTransition, max(0.1, num(d["dur"]) ?? defaultLength(kind))))
  }
}
