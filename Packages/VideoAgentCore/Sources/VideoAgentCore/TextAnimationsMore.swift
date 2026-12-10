// More text animations: the letters spiralling in, spinning off and falling apart one by one; loops that move enough to
// see at a title's size (See-saw, Swing, Drunken, Jiggle, Boil); and a real blink, off and on (Blink, Flicker,
// Warning). Then a group of named looks: opening out from the middle (Open out, which as an Out closes in
// from both ends), a grain dissolve, a bright shine streak out, the words round a turning circle or a tilted ring, and a
// rainbow neon throb. Most move each letter on its own: a pose per letter (TextFrame.letters), drawn by cutting the
// text's picture into its letters, as the other letter-by-letter ones are; Dissolve's grain is drawn by
// TextAnimationEffects. Where a letter sits along its line is estimated from its place in the line (Letters.place), so
// the bends and waves need no layout here.
import Foundation

extension TextAnimations {
  /// These In and Out kinds, and these Loop kinds.
  static let moreMoves: [(id: String, name: String)] = [
    ("spiral", "Spiral"), ("spin-letters", "Spin letters"), ("fall-apart", "Fall apart"),
    ("open-out", "Open out"), ("dissolve", "Dissolve"), ("shine-streak", "Shine streak"), ("feather", "Feather"),
  ]
  static let moreLoops: [(id: String, name: String)] = [
    ("blink", "Blink"), ("flicker", "Flicker"), ("warning", "Warning"), ("see-saw", "See-saw"), ("swing", "Swing"),
    ("drunken", "Drunken"), ("jiggle", "Jiggle"), ("boil", "Boil"), ("twirl-letters", "Twirl letters"),
    ("random-fade", "Random pulses"), ("wave-across", "Wave across"), ("circle", "Circle"), ("ring", "Annular rolling"),
    ("neon-throb", "Neon throb"),
  ]
  /// The ones that move each letter on its own (all but Blink, Dissolve and Shine streak).
  static let moreLooks: Set = ["open-out", "dissolve", "shine-streak", "feather", "circle", "ring", "neon-throb"]
  static let moreLetterMoves = Set(moreMoves.map(\.id)).subtracting(["dissolve", "shine-streak"]),
             moreLetterLoops = Set(moreLoops.map(\.id)).subtracting(["blink"])
  /// What an In or Out is called in the Out slot, where it isn't its In's name: an Out is its In backwards, so the In
  /// that grows from small shrinks away as an Out, and Open out closes in from both ends.
  static let outNames = ["zoom-in": "Zoom out", "zoom-out": "Zoom in", "open-out": "Close in"]
  /// `kind`'s name in the In slot (`out` false) or the Out slot.
  public static func name(_ kind: (id: String, name: String), out: Bool) -> String { out ? outNames[kind.id] ?? kind.name : kind.name }

  /// One of these Ins or Outs at `p` (0 hidden … 1 settled); `out`: an Out, whose first letter leaves first. `size`: the text's.
  static func applyMore(_ kind: String, progress p: Double, out: Bool, size: Double, _ text: Letters?, to f: inout TextFrame) {
    guard p < 1 else { return }
    let q = max(0, min(1, p))
    switch kind {
    case "dissolve":                              // the letters coming in out of grain (an Out: breaking up into it), drawn by
                                                  // TextAnimationEffects
      if f.fx == nil { f.fx = TextFX(kind: "grain-dissolve", amount: q, loop: false) }
      return
    case "shine-streak":                          // a bright streak across, the words lit, then stretched and flashed away
      let u = 1 - q                               // 0 settled … 1 gone
      if u < 0.45 { let k = u / 0.45; f.shine = k; f.glow = max(f.glow, 0.3 * size * k) }
      else {
        let k = (u - 0.45) / 0.55
        f.glow = max(f.glow, 0.3 * size * (1 - k))
        f.squashX *= 1 + 2.5 * k; f.dx += (out ? 1 : -1) * 1.5 * size * k
        f.blur = max(f.blur, 0.1 * size * k)
        f.opacity *= 1 - k
      }
      return
    default: break
    }
    guard moreLetterMoves.contains(kind), let text else { return }
    let shown = (0..<text.count).filter { !text.blank[$0] }, m = shown.count
    switch kind {
    case "spiral":                                // each letter in along a spiral round its place, turning, one after another
      let w = min(1, max(0.35, 2.6 / Double(max(1, m))))
      eachLetter(text, &f) { i, l in
        guard let k = shown.firstIndex(of: i) else { return }
        let a = 1 - along(max(0, p), out ? m - 1 - k : k, m, window: w)   // 0 in its place … 1 far out
        guard a > 0 else { return }
        let turn = unit(i, 81) * 2 * .pi + a * 2.2 * .pi, r = 3.4 * size * pow(a, 1.3)
        l.dx += r * cos(turn); l.dy += r * sin(turn)
        l.rotate += (unit(i, 82) < 0.5 ? -1 : 1) * 300 * a
        l.opacity *= min(1, (1 - a) * 4)
      }
    case "spin-letters":                          // each letter spinning off down and away, one after another (In: back)
      let w = min(1, max(0.35, 2.4 / Double(max(1, m))))
      eachLetter(text, &f) { i, l in
        guard let k = shown.firstIndex(of: i) else { return }
        let a = 1 - along(max(0, p), out ? m - 1 - k : k, m, window: w), a2 = a * a
        guard a > 0 else { return }
        l.rotate += (unit(i, 83) < 0.3 ? -1 : 1) * 540 * pow(a, 1.3)
        l.dx += (0.4 + 1.6 * unit(i, 84)) * size * a2
        l.dy += 2.6 * size * a2 - 0.5 * size * sin(.pi * min(1, a * 1.5))
        l.scale *= 1 - 0.35 * a
        l.opacity *= min(1, (1 - a) / 0.3)
      }
    case "open-out":                              // shown from the middle outwards, softly, the words sharpening (an Out: closing in
                                                  // from both ends)
      f.blur = max(f.blur, 0.06 * size * (1 - q))
      eachLetter(text, &f) { i, l in
        let x = min(1, abs(text.place[i]) / max(1, text.half))   // (0 the middle … 1 the longest line's ends)
        l.opacity *= max(0, min(1, (q * 1.35 - x) / 0.35))
      }
    case "feather":                               // a feather sweeping across, the words wiped away behind it, then floating off
                                                  // up (In: down and across, the words left behind it); the feather drawn by
                                                  // TextAnimationEffects, at the same place (featherSweep)
      if f.fx == nil { f.fx = TextFX(kind: "feather", amount: q, loop: false) }
      let at = featherSweep(1 - q)
      eachLetter(text, &f) { i, l in
        let x = (max(-1, min(1, text.place[i] / max(1, text.half))) + 1) / 2   // (0 the line's left end … 1 its right)
        l.opacity *= max(0, min(1, (x - at + 0.05) / 0.1))
      }
    case "fall-apart":                            // the letters dropping out in no order, tumbling down (In: falling into place)
      let w = 0.45
      eachLetter(text, &f) { i, l in
        guard !text.blank[i] else { return }
        let a = 1 - max(0, min(1, (max(0, p) - unit(i, 85) * (1 - w)) / w)), a2 = a * a
        guard a > 0 else { return }
        l.dy += 4 * size * a2
        l.dx += (unit(i, 86) - 0.5) * 1.4 * size * a
        l.rotate += (unit(i, 87) < 0.5 ? -1 : 1) * (90 + 120 * unit(i, 88)) * a
        l.opacity *= a < 0.8 ? 1 : (1 - a) / 0.2
      }
    default: break
    }
  }

  /// Where Feather's feather is across the words when `u` of the way gone (0 settled … 1 gone): 0 their left … 1 their
  /// right, a little before and past them.
  public static func featherSweep(_ u: Double) -> Double { u * 1.3 - 0.12 }

  /// One of these Loops `s` seconds in (Blink moves the whole text; the rest each letter).
  static func applyMoreLoop(_ kind: String, seconds s: Double, _ text: Letters?, to f: inout TextFrame) {
    func cycle(_ period: Double) -> Double { let r = (s / period).truncatingRemainder(dividingBy: 1); return r < 0 ? r + 1 : r }
    if kind == "blink" { if cycle(0.5) >= 0.55 { f.opacity = 0 }; return }   // fully off and on, twice a second
    guard moreLetterLoops.contains(kind), let text, text.size > 0 else { return }   // (a text keyframed down to nothing: still)
    let size = text.size, adv = 0.55 * size, half = max(1, text.half) * adv
    // letter i's place along its line, -1 (its left end) … 1 (its right end) of the longest line
    func u(_ i: Int) -> Double { max(-1, min(1, text.place[i] * adv / half)) }
    switch kind {
    case "flicker":                               // letters blinking out at random, the words blurring in and out
      let step = Int((s * 10).rounded(.down))
      f.blur = max(f.blur, 0.04 * size + 0.06 * size * abs(sin(2 * .pi * 1.3 * s)))
      f.opacity *= 0.55 + 0.45 * abs(cos(.pi * 1.1 * s))
      eachLetter(text, &f) { i, l in if unit(i &* 13 &+ step, 95) < 0.25 { l.opacity *= 0.1 } }
    case "warning":                               // glowing orange, letters going off and on one by one
      let step = Int((s * 6).rounded(.down))
      f.tint = 25; f.glow = max(f.glow, 0.35 * size); f.glowHue = 25
      eachLetter(text, &f) { i, l in if unit(i &* 17 &+ step, 96) < 0.3 { l.opacity *= 0.2 } }
    case "see-saw":                               // tilted well over each way, the line bending as it goes
      let swing = sin(2 * .pi * s / 1.6), bend = 0.45 * size * swing
      f.rotate += 14 * swing
      eachLetter(text, &f) { i, l in
        let x = u(i)
        l.dy += bend * x * x
        l.rotate += atan(2 * bend * x / half) * 180 / .pi
      }
    case "swing":                                 // the words arched, the arch swinging side to side and the letters along it
      let swing = sin(2 * .pi * s / 1.4), depth = 0.5 * size
      f.rotate += 10 * swing
      eachLetter(text, &f) { i, l in
        let x = max(-1.3, min(1.3, u(i) + 0.3 * swing))
        l.dy += depth * x * x
        l.rotate += atan(2 * depth * x / half) * 180 / .pi
      }
    case "drunken":                               // swaying, blurred, flashes of colour, and now and then gone
      let sway = sin(2 * .pi * s / 1.8), step = Int((s * 4).rounded(.down))
      f.rotate += 12 * sway
      f.dx += 0.25 * size * sin(2 * .pi * s / 1.8 + 1)
      f.blur = max(f.blur, 0.05 * size + 0.08 * size * abs(sin(2 * .pi * s / 0.9)))
      if (0.72..<0.85).contains(cycle(2.4)) { f.opacity = 0 }
      eachLetter(text, &f) { i, l in
        if unit(i &* 19 &+ step, 97) < 0.3 { l.tint = unit(i &* 23 &+ step, 98) * 360 }
        l.dy += sin(2 * .pi * s * 1.1 + Double(i) * 0.9) * 0.06 * size
      }
    case "jiggle":                                // the letters bobbing and tilting, every other one the other way
      eachLetter(text, &f) { i, l in
        let a = 2 * .pi * 2 * s + (i % 2 == 0 ? 0 : .pi)
        l.dy -= abs(sin(a)) * 0.14 * size
        l.rotate += sin(a) * 9
      }
    case "boil":                                  // each letter jittering eight times a second, as if drawn again each time
      let step = Int((s * 8).rounded(.down))
      eachLetter(text, &f) { i, l in
        l.dx += (unit(i &* 7 &+ step, 91) - 0.5) * 0.07 * size
        l.dy += (unit(i &* 7 &+ step, 92) - 0.5) * 0.07 * size
        l.rotate += (unit(i &* 7 &+ step, 93) - 0.5) * 9
        l.scale *= 1 + (unit(i &* 7 &+ step, 94) - 0.5) * 0.08
      }
    case "twirl-letters":                         // each letter turning about its upright, out of step with the next
      eachLetter(text, &f) { i, l in l.squash *= cos(2 * .pi * (s / 1.2 + Double(i) * 0.12)) }
    case "random-fade":                           // letters fading out and back at random, each on its own clock
      eachLetter(text, &f) { i, l in
        let period = 0.9 + 0.8 * unit(i, 99)
        l.opacity *= 0.12 + 0.88 * (0.5 + 0.5 * sin(2 * .pi * (s / period + unit(i, 100))))
      }
    case "wave-across":                           // the letters riding in on a wave from the left, across, and out to the right
      let c = cycle(3), n = text.count, w = min(1, max(0.3, 2.5 / Double(max(1, n))))
      eachLetter(text, &f) { i, l in
        let into = along(c / 0.3, i, n, window: w), away = along((c - 0.7) / 0.3, i, n, window: w)
        l.opacity *= min(into, 1 - away)
        l.dx += -1.5 * size * (1 - into) + 1.5 * size * away
        let wave = 2 * .pi * (s * 0.8) - u(i) * .pi
        l.dy += sin(wave) * 0.3 * size
        l.rotate += atan(-cos(wave) * 0.3 * size * .pi / half) * 180 / .pi
      }
    case "circle":                                // the letters round a circle, tops outwards, turning
      let n = Double(max(1, text.count)), r = max(size, n * adv * 1.15 / (2 * .pi))
      eachLetter(text, &f) { i, l in
        let a = -.pi / 2 + 2 * .pi * (Double(i) / n + s / 5)
        l.gather = 1
        l.dx += r * cos(a); l.dy += r * sin(a)
        l.rotate += a * 180 / .pi + 90
      }
    case "ring":                                  // the letters round a 3D ring turning in depth: foreshortened at the sides, mirrored behind
      let slots = Double(max(1, text.count)) + 3
      let r = max(1.35 * size, slots * adv * 0.88 / (2 * .pi))
      eachLetter(text, &f) { i, l in
        // (the front, big and bright, is the ring's bottom: there the letters read left to right, turning leftwards;
        //  sin(a) is +1 dead front, 0 at the cylinder's sides, -1 dead behind so the far side reads mirrored)
        let a = 2 * .pi * (s / 1.8 - Double(i) / slots), face = sin(a), depth = (face + 1) / 2, edge = abs(face)
        l.gather = 1
        l.dx += r * cos(a); l.dy += 0.34 * r * face
        l.scale *= 0.72 + 0.38 * depth
        if edge < 0.06 {
          l.squash *= face < 0 ? -0.06 : 0.06
          l.opacity = 0
        } else {
          l.squash *= face
          l.opacity *= min(1, (edge - 0.06) / 0.10) * (0.85 + 0.15 * depth)
        }
        l.rotate += -20 * cos(a) * face
      }
    case "neon-throb":                            // rainbow neon: each letter its own colour, running round, throbbing
      f.glow = max(f.glow, (0.25 + 0.15 * sin(2 * .pi * s * 1.5)) * size)
      eachLetter(text, &f) { i, l in
        l.tint = (Double(i) * 67 + s * 180).truncatingRemainder(dividingBy: 360)
        l.scale *= 1 + 0.12 * sin(2 * .pi * (s * 1.5 + Double(i) * 0.17))
      }
    default: break
    }
  }
}
