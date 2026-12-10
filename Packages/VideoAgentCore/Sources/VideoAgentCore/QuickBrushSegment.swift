// Quick brush on something Apple's cut-out doesn't see, on a busy picture: a tower of windows up from a street. The fill
// on the picture's edges runs out over the street and the sky there, and where it stalls first is a part of the thing
// (the tower's raised middle bay, its wings and spire left out), so it can't say where the thing ends. What can: the
// thing's own colours. The scribble lies on the thing, so the colours under its middle line are the thing's (walls and
// windows both); the frame's edge is mostly what's round it (sky, street, the buildings beside). Each pixel is weighed
// by which of the two it's nearer in colour, and by how far it is from the scribble against the scribble's own length,
// and the line between thing and not is drawn where the picture's own edges are, as a minimum cut through the frame (as
// the interactive cut-outs of photo editors do: a scribble, then the cut). Things Apple's cut-out does see that the
// scribble doesn't lie on (the buildings beside the tower) are never taken.
import Foundation

extension QuickBrush {
  /// How strongly a step between two pixels of about the same colour holds them together, against the colour each is
  /// weighed by (0…1).
  static let together: Float = 1.6
  /// Colours of the thing, and of what's round it, each summed up as this many (k-means).
  static let shades = 8

  /// The thing under the scribble's middle line (`seeds`), from colour and the picture's edges (see the top of this file).
  /// `others`: masks of things Apple's cut-out sees, never taken (each 255 where it is). nil when the colours can't tell
  /// the thing from what's round it: what's found is hardly more than the line, or a third of the frame or more.
  static func segment(from seeds: [Int], picture p: Picture, open isOpen: (Int) -> Bool, others: [[UInt8]] = [], least: Double) -> [Bool]? {
    let w = p.w, h = p.h, n = w * h
    let open = (0..<n).map(isOpen)
    let line = Array(Set(seeds.filter { $0 >= 0 && $0 < n && open[$0] })).sorted()
    guard line.count >= 4 else { return nil }
    var isSeed = [Bool](repeating: false, count: n)
    for i in line { isSeed[i] = true }
    var never = [Bool](repeating: false, count: n)
    for m in others where m.count == n { for i in 0..<n where m[i] >= 128 && !isSeed[i] { never[i] = true } }
    let rgb = p.rgb
    func colour(_ i: Int) -> SIMD3<Float> { SIMD3(rgb[i * 3], rgb[i * 3 + 1], rgb[i * 3 + 2]) }
    // what's round it: the frame's edge, three pixels deep, and the things the cut-out sees
    var round: [Int] = []
    let band = 3
    for y in 0..<h { for x in 0..<w where x < band || y < band || x >= w - band || y >= h - band {
      let i = y * w + x
      if open[i] && !isSeed[i] { round.append(i) }
    } }
    let stride = max(1, never.reduce(0) { $0 + ($1 ? 1 : 0) } / 3000)
    var k = 0
    for i in 0..<n where never[i] && open[i] { if k % stride == 0 { round.append(i) }; k += 1 }
    guard round.count >= 8 else { return nil }
    let thing = means(line.map(colour), k: shades), rest = means(round.map(colour), k: shades)

    // how far each pixel is from the line, in pixels (a chamfer pass each way), against the line's own length
    var far = [Float](repeating: .infinity, count: n)
    for i in line { far[i] = 0 }
    for y in 0..<h { for x in 0..<w {
      let i = y * w + x
      if x > 0 { far[i] = min(far[i], far[i - 1] + 1) }
      if y > 0 { far[i] = min(far[i], far[i - w] + 1) }
      if x > 0 && y > 0 { far[i] = min(far[i], far[i - w - 1] + 1.414) }
      if x < w - 1 && y > 0 { far[i] = min(far[i], far[i - w + 1] + 1.414) }
    } }
    for y in (0..<h).reversed() { for x in (0..<w).reversed() {
      let i = y * w + x
      if x < w - 1 { far[i] = min(far[i], far[i + 1] + 1) }
      if y < h - 1 { far[i] = min(far[i], far[i + w] + 1) }
      if x < w - 1 && y < h - 1 { far[i] = min(far[i], far[i + w + 1] + 1.414) }
      if x > 0 && y < h - 1 { far[i] = min(far[i], far[i + w - 1] + 1.414) }
    } }
    let xs = line.map { $0 % w }, ys = line.map { $0 / w }
    let length = Float(max(8, hypot(Double(xs.max()! - xs.min()!), Double(ys.max()! - ys.min()!))))
    // what calling a pixel of this colour, this far from the line, the thing costs, and what calling it the rest does
    func weigh(_ c: SIMD3<Float>, far d: Float, _ thing: [SIMD3<Float>], _ rest: [SIMD3<Float>]) -> (thing: Float, rest: Float) {
      let a = nearest(c, thing), b = nearest(c, rest)
      var asThing = a / max(1e-4, a + b), asRest = b / max(1e-4, a + b)
      // much further from the line than the line is long: less likely the thing
      let beyond = max(0, d / length - 0.75)
      asThing += min(1, beyond * 0.5)
      asRest = max(0, asRest - min(asRest, beyond * 0.25))
      return (asThing, asRest)
    }

    var on: [Bool]
    if w >= 64 && h >= 64 {
      // the cut drawn on the frame at half the size (a quarter of the pixels, the most of the work), then again at full
      // size only along the line it drew there, two pixels either side
      let cw = w / 2, ch = h / 2, cn = cw * ch
      var crgb = [Float](repeating: 0, count: cn * 3)
      var cOpen = [Bool](repeating: false, count: cn), cFixed = cOpen, cFree = cOpen
      for cy in 0..<ch { for cx in 0..<cw {
        let ci = cy * cw + cx
        var opened = 0, seeded = false, nevers = 0
        for (dx, dy) in [(0, 0), (1, 0), (0, 1), (1, 1)] {
          let i = (cy * 2 + dy) * w + cx * 2 + dx
          for c in 0..<3 { crgb[ci * 3 + c] += rgb[i * 3 + c] / 4 }
          if open[i] { opened += 1 }
          if isSeed[i] { seeded = true }
          if never[i] { nevers += 1 }
        }
        cOpen[ci] = opened >= 2 || seeded
        if seeded { cFixed[ci] = true } else if cOpen[ci] && nevers < 2 { cFree[ci] = true }
      } }
      func cColour(_ i: Int) -> SIMD3<Float> { SIMD3(crgb[i * 3], crgb[i * 3 + 1], crgb[i * 3 + 2]) }
      // (each weighed as its four pixels are, together: their colours blended would lose what tells a window from the sky)
      let coarse = cut(w: cw, h: ch, free: cFree, fixed: cFixed, open: cOpen, colour: cColour) { ci in
        let cx = ci % cw, cy = ci / cw
        var t: Float = 0, r: Float = 0
        for (dx, dy) in [(0, 0), (1, 0), (0, 1), (1, 1)] {
          let i = (cy * 2 + dy) * w + cx * 2 + dx
          let v = weigh(colour(i), far: far[i], thing, rest)
          t += v.thing / 4; r += v.rest / 4
        }
        return (t, r)
      }
      // up to full size, then the band along its edge drawn again
      var up = [Bool](repeating: false, count: n)
      for y in 0..<h { for x in 0..<w { up[y * w + x] = coarse[min(ch - 1, y / 2) * cw + min(cw - 1, x / 2)] } }
      var free = [Bool](repeating: false, count: n), fixed = up
      for y in 0..<h { for x in 0..<w {
        let i = y * w + x
        if isSeed[i] { fixed[i] = true; continue }
        if never[i] || !open[i] { fixed[i] = false; continue }
        var edge = false
        for yy in max(0, y - 2)...min(h - 1, y + 2) where !edge { for xx in max(0, x - 2)...min(w - 1, x + 2) where up[yy * w + xx] != up[i] { edge = true; break } }
        free[i] = edge
      } }
      on = cut(w: w, h: h, free: free, fixed: fixed, open: open, colour: colour) { weigh(colour($0), far: far[$0], thing, rest) }
    } else {
      let free = (0..<n).map { open[$0] && !isSeed[$0] && !never[$0] }
      on = cut(w: w, h: h, free: free, fixed: isSeed, open: open, colour: colour) { weigh(colour($0), far: far[$0], thing, rest) }
    }
    // only what joins the line
    var joined = [Bool](repeating: false, count: n)
    var stack = line, count = 0
    for i in line where on[i] && !joined[i] { joined[i] = true; count += 1 }
    while let i = stack.popLast() {
      let x = i % w, y = i / w
      for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] where nx >= 0 && nx < w && ny >= 0 && ny < h {
        let j = ny * w + nx
        if on[j] && open[j] && !joined[j] { joined[j] = true; count += 1; stack.append(j) }
      }
    }
    on = joined
    let workable = open.reduce(0) { $0 + ($1 ? 1 : 0) }
    guard Double(count) >= max(least, Double(line.count) * 1.5), Double(count) <= Double(workable) / 3 else { return nil }
    return on
  }

  /// Which pixels of a `w` × `h` frame are the thing: the `free` ones decided by a minimum cut (`weigh`: what calling each
  /// the thing costs and what calling it the rest does, 0…1), the others kept as `fixed` says; nothing is linked to a
  /// pixel that isn't `open`. A step between neighbours costs `together`, less the more the colour changes there (against
  /// the frame's usual change), so the line is drawn along the picture's own edges.
  static func cut(w: Int, h: Int, free: [Bool], fixed: [Bool], open: [Bool], colour: (Int) -> SIMD3<Float>,
                  weigh: (Int) -> (thing: Float, rest: Float)) -> [Bool] {
    let n = w * h
    var id = [Int32](repeating: -1, count: n), pixels: [Int] = []
    for i in 0..<n where free[i] { id[i] = Int32(pixels.count); pixels.append(i) }
    var out = fixed
    guard !pixels.isEmpty else { return out }
    var sum: Float = 0, pairs = 0
    for y in 0..<h { for x in 0..<w {
      let i = y * w + x
      if x + 1 < w { let d = colour(i) - colour(i + 1); sum += (d * d).sum(); pairs += 1 }
      if y + 1 < h { let d = colour(i) - colour(i + w); sum += (d * d).sum(); pairs += 1 }
    } }
    let beta = 1 / max(1e-6, 2 * sum / Float(max(1, pairs)))
    let scale: Float = 1000
    var graph = Cut(nodes: pixels.count)
    let around = [(1, 0, Float(1)), (0, 1, 1), (1, 1, 1.414), (-1, 1, 1.414), (-1, 0, 1), (0, -1, 1), (-1, -1, 1.414), (1, -1, 1.414)]
    for (k, i) in pixels.enumerated() {
      let x = i % w, y = i / w
      var (asThing, asRest) = weigh(i)
      asThing *= scale; asRest *= scale
      for (q, (dx, dy, step)) in around.enumerated() {
        let nx = x + dx, ny = y + dy
        guard nx >= 0, nx < w, ny >= 0, ny < h else { continue }
        let j = ny * w + nx
        guard open[j] else { continue }
        let d = colour(i) - colour(j)
        let weight = together * exp(-beta * (d * d).sum()) / step * scale
        if free[j] {
          if q < 4 { graph.link(k, Int(id[j]), Int32(weight)) }     // (each pair once)
        } else if fixed[j] {
          asRest += weight                                          // beside the thing: calling it the rest cuts there
        } else {
          asThing += weight
        }
      }
      graph.terminal(k, source: Int32(min(asRest, 1e8)), sink: Int32(min(asThing, 1e8)))
    }
    let side = graph.sourceSide()
    for (k, i) in pixels.enumerated() { out[i] = side[k] }
    return out
  }

  /// `k` colours summing up `colours` (k-means, started from colours far apart; the same every time).
  static func means(_ colours: [SIMD3<Float>], k: Int) -> [SIMD3<Float>] {
    guard !colours.isEmpty else { return [] }
    let step = max(1, colours.count / 4000)
    let some = Swift.stride(from: 0, to: colours.count, by: step).map { colours[$0] }
    var centres = [some[0]]
    var gap = some.map { ($0 - some[0]) * ($0 - some[0]) }.map { $0.sum() }
    while centres.count < k, let far = gap.indices.max(by: { gap[$0] < gap[$1] }), gap[far] > 1e-5 {
      centres.append(some[far])
      for i in some.indices { let d = some[i] - some[far]; gap[i] = min(gap[i], (d * d).sum()) }
    }
    for _ in 0..<8 {
      var total = [SIMD3<Float>](repeating: .zero, count: centres.count), count = [Int](repeating: 0, count: centres.count)
      for c in some {
        var best = 0, bestD = Float.infinity
        for (j, m) in centres.enumerated() { let d = ((c - m) * (c - m)).sum(); if d < bestD { bestD = d; best = j } }
        total[best] += c; count[best] += 1
      }
      for j in centres.indices where count[j] > 0 { centres[j] = total[j] / Float(count[j]) }
    }
    return centres
  }

  /// How far a colour is from the nearest of `centres`.
  static func nearest(_ c: SIMD3<Float>, _ centres: [SIMD3<Float>]) -> Float {
    var best = Float.infinity
    for m in centres { best = min(best, ((c - m) * (c - m)).sum()) }
    return best.squareRoot()
  }

  /// A minimum cut between a source and a sink through a graph of pixels (Dinic's: shortest augmenting paths in layers).
  struct Cut {
    let n: Int
    private var head: [Int32], next: [Int32] = [], to: [Int32] = [], cap: [Int32] = []
    private var source: [Int32], sink: [Int32]
    init(nodes: Int) {
      n = nodes
      head = [Int32](repeating: -1, count: nodes + 2)
      source = [Int32](repeating: 0, count: nodes); sink = source
    }
    private var s: Int { n }
    private var t: Int { n + 1 }

    /// A pixel's links to the source and the sink (what putting it on the other side costs). The flow both can carry is
    /// taken off at once: it's cut either way.
    mutating func terminal(_ i: Int, source a: Int32, sink b: Int32) {
      let m = min(a, b)
      source[i] = a - m; sink[i] = b - m
    }
    /// A link between two pixels, the same both ways.
    mutating func link(_ i: Int, _ j: Int, _ c: Int32) {
      guard c > 0 else { return }
      add(i, j, c, c)
    }
    private mutating func add(_ a: Int, _ b: Int, _ c: Int32, _ back: Int32) {
      to.append(Int32(b)); cap.append(c); next.append(head[a]); head[a] = Int32(to.count - 1)
      to.append(Int32(a)); cap.append(back); next.append(head[b]); head[b] = Int32(to.count - 1)
    }

    /// The pixels left on the source's side once the most flow has gone through.
    mutating func sourceSide() -> [Bool] {
      for i in 0..<n {
        if source[i] > 0 { add(s, i, source[i], 0) }
        if sink[i] > 0 { add(i, t, sink[i], 0) }
      }
      let head = self.head, next = self.next, to = self.to, s = self.s, t = self.t
      var cap = self.cap
      var level = [Int32](repeating: -1, count: n + 2)
      var it = head
      var queue = [Int32](repeating: 0, count: n + 2)
      func bfs() -> Bool {
        for i in level.indices { level[i] = -1 }
        level[s] = 0
        var a = 0, b = 0
        queue[b] = Int32(s); b += 1
        while a < b {
          let u = Int(queue[a]); a += 1
          var e = head[u]
          while e >= 0 {
            let v = Int(to[Int(e)])
            if cap[Int(e)] > 0 && level[v] < 0 { level[v] = level[u] + 1; queue[b] = Int32(v); b += 1 }
            e = next[Int(e)]
          }
        }
        return level[t] >= 0
      }
      // paths from the source to the sink along the layers, without recursion (paths can be long): after each, back up
      // only to the first link it filled and go on from there
      var path: [Int32] = []
      func blocking() {
        path.removeAll(keepingCapacity: true)
        var u = s
        while true {
          if u == t {
            var f = Int32.max, first = 0
            for (k, e) in path.enumerated() where cap[Int(e)] < f { f = cap[Int(e)]; first = k }
            for e in path { cap[Int(e)] -= f; cap[Int(e) ^ 1] += f }
            path.removeSubrange(first...)
            u = path.last.map { Int(to[Int($0)]) } ?? s
            continue
          }
          var advanced = false
          while it[u] >= 0 {
            let e = Int(it[u]), v = Int(to[e])
            if cap[e] > 0 && level[v] == level[u] + 1 { path.append(Int32(e)); u = v; advanced = true; break }
            it[u] = next[e]
          }
          if advanced { continue }
          // a dead end: it's no use this round; back up
          level[u] = -1
          guard let e = path.popLast() else { return }
          u = Int(to[Int(e) ^ 1])
          it[u] = next[Int(it[u])]
        }
      }
      while bfs() {
        it = head
        blocking()
      }
      // what the source still reaches
      var seen = [Bool](repeating: false, count: n + 2)
      var stack = [s]
      seen[s] = true
      while let u = stack.popLast() {
        var e = head[u]
        while e >= 0 {
          let v = Int(to[Int(e)])
          if cap[Int(e)] > 0 && !seen[v] { seen[v] = true; stack.append(v) }
          e = next[Int(e)]
        }
      }
      return Array(seen[0..<n])
    }
  }
}
