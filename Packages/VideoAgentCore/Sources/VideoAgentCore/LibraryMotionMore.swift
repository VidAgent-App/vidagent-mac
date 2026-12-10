// More of the Library: six more moving backgrounds, green-screen graphics, intros and endings, and transitions, all
// drawn in code like the first four backgrounds (LibraryMotion.swift). The green-screen pieces, the circle opening and
// closing and the transitions are drawn in solid colours only over plain green, so Chroma key takes the green out
// cleanly; each ends on plain green (a transition, a green-screen graphic) or on its last picture (a title band, a
// circle closed to black).
import Foundation
import CoreGraphics
import CoreText

extension LibraryMotion {
  private static func hexes(_ list: [String]) -> [LibraryCard.RGB] { list.map { LibraryCard.RGB(hex: $0)! } }

  static let more: [LibraryMotion] = {
    let g = "#00FF00"
    func make(_ id: String, _ name: String, _ style: Style, _ colors: [String], _ category: Category, _ seconds: Double) -> LibraryMotion {
      LibraryMotion(id: id, name: name, style: style, colors: hexes(colors), category: category, seconds: seconds)
    }
    return [
      // Background: 10-second loops
      make("particles", "Particles, moving", .particles, ["#0D0820", "#B794FF", "#7DD3FC", "#F0ABFC"], .background, 10),
      make("light-leaks", "Light leaks, moving", .lightLeaks, ["#140805", "#FF6A00", "#FFB000", "#FF3D6E"], .background, 10),
      make("stars", "Stars, moving", .stars, ["#02030A", "#0B1638", "#FFFFFF", "#BFD7FF"], .background, 10),
      make("confetti", "Confetti, moving", .confetti, ["#1B1B2F", "#FF3D6E", "#FFD400", "#22D3EE", "#7B61FF", "#34D399"], .background, 10),
      make("neon-grid", "Neon grid, moving", .grid, ["#0A0620", "#2A0B4A", "#FF2BD6", "#22D3EE", "#FF9A3D"], .background, 10),
      make("blobs", "Colour blobs, moving", .blobs, ["#120B2E", "#FF4D8D", "#7C3AED", "#06B6D4", "#F59E0B", "#10B981"], .background, 10),
      // Green Screen
      make("subscribe", "Subscribe button, green screen", .subscribe, [g, "#FF2D2D", "#FFFFFF", "#3A3A3A", "#BDBDBD"], .greenScreen, 4),
      make("heart", "Heart, green screen", .heart, [g, "#FF3B5C", "#FFFFFF"], .greenScreen, 3),
      make("arrow", "Arrow pointing down, green screen", .arrow, [g, "#FFD400", "#111111"], .greenScreen, 3),
      make("burst", "Comic burst, green screen", .burst, [g, "#FFE11A", "#FF7A00", "#D7261E"], .greenScreen, 3),
      make("confetti-pop", "Confetti pop, green screen", .confettiPop, [g, "#FF3D6E", "#FFD400", "#22D3EE", "#7B61FF", "#FFFFFF"], .greenScreen, 3),
      make("tap", "Tap, green screen", .tap, [g, "#FFFFFF", "#111111"], .greenScreen, 3),
      // Intro & End
      make("countdown", "Countdown 3 2 1", .countdown, ["#1C1C1C", "#3A3A3A", "#FFFFFF", "#8A8A8A"], .introEnd, 3),
      make("the-end", "The End", .theEnd, ["#000000", "#FFFFFF"], .introEnd, 4),
      make("thanks", "Thanks for watching", .thanks, ["#6A5CFF", "#FF7AB6", "#FFFFFF"], .introEnd, 4),
      make("title-bars", "Title bars", .titleBars, ["#0E1631", "#FFD400", "#FF3D6E", "#FFFFFF"], .introEnd, 3),
      make("circle-open", "Circle opening, green screen", .circleOpen, [g, "#000000"], .introEnd, 2),
      make("circle-close", "Circle closing, green screen", .circleClose, [g, "#000000"], .introEnd, 2),
      // Transitions: covering the frame at their middle
      make("circle-wipe", "Circle wipe", .circleWipe, [g, "#7B61FF"], .transitions, 2),
      make("diagonal-bars", "Diagonal bars", .diagonalBars, [g, "#FF3D6E", "#FFD400", "#22D3EE", "#7B61FF", "#111111"], .transitions, 2),
      make("stripes", "Stripes", .stripes, [g, "#F5F5F5", "#111111"], .transitions, 2),
      make("doors", "Doors", .doors, [g, "#111111", "#FFD400"], .transitions, 2),
    ]
  }()

  // MARK: easing

  private static func clamp(_ x: Double) -> Double { min(1, max(0, x)) }
  private static func smooth(_ x: Double) -> Double { let x = clamp(x); return x * x * (3 - 2 * x) }
  private static func outCubic(_ x: Double) -> Double { let x = clamp(x); return 1 - pow(1 - x, 3) }
  private static func inCubic(_ x: Double) -> Double { let x = clamp(x); return x * x * x }
  /// Past 1 and back, as a pop.
  private static func outBack(_ x: Double) -> Double {
    let x = clamp(x), c1 = 1.70158, c3 = c1 + 1
    return 1 + c3 * pow(x - 1, 3) + c1 * pow(x - 1, 2)
  }
  /// 0 → 1 → 0 over `width` seconds from `at`.
  private static func bump(_ t: Double, at: Double, width: Double) -> Double {
    let x = (t - at) / width
    return x <= 0 || x >= 1 ? 0 : sin(.pi * x)
  }
  /// A graphic's size: popping in over `inFor`, shrinking away over the last 0.4 s (gone just before the end, so its
  /// last frame is plain green).
  private func pop(_ t: Double, inFor: Double = 0.45) -> Double {
    let outAt = seconds - 0.4
    if t < inFor { return Self.outBack(t / inFor) }
    if t > outAt { return max(0, 1 - Self.inCubic((t - outAt) / 0.35)) }
    return 1
  }

  // MARK: drawing

  /// The newer styles' frame at `t` seconds, over the ground `draw` filled.
  func drawMore(_ c: CGContext, width w: Double, height h: Double, at t: Double) {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let unit = min(w, h), cx = w / 2, cy = h / 2
    let loop = (t / seconds).truncatingRemainder(dividingBy: 1)
    let col = { (i: Int) -> LibraryCard.RGB in self.colors[min(i, self.colors.count - 1)] }
    func fill(_ rgb: LibraryCard.RGB, _ alpha: Double = 1) {
      c.setFillColor(CGColor(colorSpace: space, components: [CGFloat(rgb.r), CGFloat(rgb.g), CGFloat(rgb.b), CGFloat(alpha)])!)
    }
    func stroke(_ rgb: LibraryCard.RGB, _ width: Double) { c.setStrokeColor(rgb.cg); c.setLineWidth(width) }
    let rMax = hypot(w, h) / 2 + 2                       // a circle this big covers the frame from its middle
    switch style {
    case .turning, .bokeh, .snow, .waves:
      return

    // Background
    case .particles:
      var rng = Seeded(23)
      let dots = Array(colors.dropFirst())
      for i in 0..<110 {
        let r = unit * (0.004 + 0.012 * rng.next())
        let x0 = rng.next() * w, y0 = rng.next() * (h + 6 * r)
        let laps = Double(1 + Int(rng.next() * 2))
        let sway = unit * 0.03 * rng.next(), phase = rng.next() * 2 * .pi
        let y = (y0 + laps * loop * (h + 6 * r)).truncatingRemainder(dividingBy: h + 6 * r) - 3 * r
        let x = x0 + sway * sin(2 * .pi * loop * laps + phase)
        let twinkle = 0.5 + 0.5 * sin(2 * .pi * loop * Double(1 + i % 4) + phase)
        soft(c, space: space, at: CGPoint(x: x, y: y), radius: r * 2.5, color: dots[i % dots.count], alpha: 0.35 + 0.65 * twinkle, core: 0.25)
      }
    case .lightLeaks:
      var rng = Seeded(31)
      let warm = Array(colors.dropFirst())
      c.setBlendMode(.screen)
      for i in 0..<5 {
        let r = unit * (0.55 + 0.35 * rng.next())
        let bx = w * (0.2 + 0.6 * rng.next()), by = h * (0.2 + 0.6 * rng.next())
        let orbit = unit * (0.15 + 0.2 * rng.next()), phase = rng.next() * 2 * .pi
        let a = 2 * .pi * loop * (i % 2 == 0 ? 1 : -1) + phase
        soft(c, space: space, at: CGPoint(x: bx + orbit * cos(a), y: by + orbit * 1.4 * sin(a)), radius: r,
             color: warm[i % warm.count], alpha: 0.5 + 0.2 * sin(2 * .pi * loop + phase), core: 0.05)
      }
      c.setBlendMode(.normal)
    case .stars:
      if let g = CGGradient(colorsSpace: space, colors: [col(0).cg, col(1).cg] as CFArray, locations: nil) {
        c.drawLinearGradient(g, start: CGPoint(x: cx, y: h), end: CGPoint(x: cx, y: 0), options: [])
      }
      var rng = Seeded(41)
      for i in 0..<180 {
        let r = unit * (0.0015 + 0.0045 * pow(rng.next(), 2))
        let x0 = rng.next() * w, y = rng.next() * h
        let laps = Double(1 + Int(rng.next() * 2)), phase = rng.next() * 2 * .pi
        let x = (x0 + laps * loop * (w + 6 * r)).truncatingRemainder(dividingBy: w + 6 * r) - 3 * r   // (off the edge before it wraps)
        let twinkle = 0.55 + 0.45 * sin(2 * .pi * loop * Double(2 + i % 5) + phase)
        soft(c, space: space, at: CGPoint(x: x, y: y), radius: r * 3, color: i % 7 == 0 ? col(3) : col(2), alpha: twinkle, core: 0.35)
      }
    case .confetti:
      var rng = Seeded(53)
      let bits = Array(colors.dropFirst())
      for i in 0..<80 {
        let s = unit * (0.028 + 0.03 * rng.next())
        let x0 = rng.next() * w, y0 = rng.next() * (h + 4 * s)
        let laps = Double(1 + Int(rng.next() * 2))
        let spin = Double(1 + Int(rng.next() * 3)) * (rng.next() < 0.5 ? -1 : 1)
        let flip = Double(1 + Int(rng.next() * 4)), phase = rng.next() * 2 * .pi, sway = unit * 0.05 * rng.next()
        var y = (y0 - laps * loop * (h + 4 * s)).truncatingRemainder(dividingBy: h + 4 * s)
        if y < 0 { y += h + 4 * s }
        let x = x0 + sway * sin(2 * .pi * loop * laps + phase)
        c.saveGState()
        c.translateBy(x: x, y: y - 2 * s)
        c.rotate(by: 2 * .pi * loop * spin + phase)
        c.scaleBy(x: max(0.08, abs(cos(2 * .pi * loop * flip + phase))), y: 1)
        fill(bits[i % bits.count])
        c.fill(CGRect(x: -s / 2, y: -s * 0.25, width: s, height: s * 0.5))
        c.restoreGState()
      }
    case .grid:
      let horizon = h * 0.42
      let sky = CGRect(x: 0, y: horizon, width: w, height: h - horizon)
      c.saveGState(); c.clip(to: sky)
      if let g = CGGradient(colorsSpace: space, colors: [col(0).cg, col(1).cg] as CFArray, locations: nil) {
        c.drawLinearGradient(g, start: CGPoint(x: 0, y: h), end: CGPoint(x: 0, y: horizon), options: [])
      }
      // a sun on the horizon, gaps sliding down through its lower half
      let sunR = unit * 0.28, sun = CGPoint(x: cx, y: horizon + sunR * 0.55)
      c.addEllipse(in: CGRect(x: sun.x - sunR, y: sun.y - sunR, width: 2 * sunR, height: 2 * sunR)); c.clip()
      if let g = CGGradient(colorsSpace: space, colors: [col(4).cg, col(2).cg] as CFArray, locations: nil) {
        c.drawLinearGradient(g, start: CGPoint(x: cx, y: sun.y - sunR), end: CGPoint(x: cx, y: sun.y + sunR), options: [])
      }
      for k in 0..<6 {
        let f = (Double(k) + loop) / 6, thick = sunR * 0.1 * f
        fill(col(1)); c.fill(CGRect(x: 0, y: sun.y - f * sunR - thick / 2, width: w, height: thick))
      }
      c.restoreGState()
      // the floor's lines, rushing towards you
      c.saveGState(); c.clip(to: CGRect(x: 0, y: 0, width: w, height: horizon))
      let line = col(2)
      for glow in [true, false] {
        for k in -12...12 {
          c.move(to: CGPoint(x: cx + Double(k) * w * 0.16, y: 0))
          c.addLine(to: CGPoint(x: cx + Double(k) * w * 0.16 * 0.05, y: horizon))
        }
        c.setStrokeColor(CGColor(colorSpace: space, components: [CGFloat(line.r), CGFloat(line.g), CGFloat(line.b), glow ? 0.25 : 0.9])!)
        c.setLineWidth(unit * (glow ? 0.016 : 0.005)); c.strokePath()
        let n = 10
        for i in 0...n {                                 // (one past the last, below the frame: it's the next lap's first)
          let s = (Double(i) + loop) / Double(n), y = horizon * (1 - s * s)
          c.setStrokeColor(CGColor(colorSpace: space, components: [CGFloat(line.r), CGFloat(line.g), CGFloat(line.b), CGFloat(min(1, s) * (glow ? 0.25 : 0.95))])!)
          c.setLineWidth(unit * (0.002 + 0.008 * s) * (glow ? 3 : 1))
          c.move(to: CGPoint(x: 0, y: y)); c.addLine(to: CGPoint(x: w, y: y)); c.strokePath()
        }
      }
      c.restoreGState()
    case .blobs:
      var rng = Seeded(61)
      for (i, colour) in colors.dropFirst().enumerated() {
        let r = unit * (0.5 + 0.3 * rng.next())
        let ax = w * (0.25 + 0.2 * rng.next()), ay = h * (0.2 + 0.15 * rng.next())
        let fx = Double(1 + Int(rng.next() * 2)), fy = Double(1 + Int(rng.next() * 2)), phase = rng.next() * 2 * .pi
        let x = cx + ax * sin(2 * .pi * loop * fx + phase), y = cy + ay * sin(2 * .pi * loop * fy + phase * 1.3 + Double(i))
        soft(c, space: space, at: CGPoint(x: x, y: y), radius: r, color: colour, alpha: 0.75, core: 0)
      }

    // Green Screen: solid colours only, so the key is clean
    case .subscribe:
      let k = pop(t), tapAt = 1.7
      guard k > 0 else { return }
      let pressed = t >= tapAt + 0.08
      let squish = 1 - 0.08 * Self.bump(t, at: tapAt - 0.05, width: 0.3)
      let bw = unit * 0.72, bh = unit * 0.18, at = CGPoint(x: cx, y: h * 0.42)
      c.saveGState()
      c.translateBy(x: at.x, y: at.y); c.scaleBy(x: k * squish, y: k * squish)
      c.addPath(CGPath(roundedRect: CGRect(x: -bw / 2, y: -bh / 2, width: bw, height: bh), cornerWidth: bh * 0.22, cornerHeight: bh * 0.22, transform: nil))
      fill(pressed ? col(3) : col(1)); c.fillPath()
      Self.text(c, pressed ? "SUBSCRIBED" : "SUBSCRIBE", size: bh * 0.4, at: .zero, color: (pressed ? col(4) : col(2)).cg)
      c.restoreGState()
      // a finger's tap on it, and its ring
      let spot = CGPoint(x: at.x + bw * 0.28 * k, y: at.y - bh * 0.15)
      let dot = Self.bump(t, at: tapAt - 0.35, width: 0.6)
      if dot > 0 {
        let r = unit * 0.045 * min(1, dot * 1.6)
        c.addEllipse(in: CGRect(x: spot.x - r, y: spot.y - r, width: 2 * r, height: 2 * r))
        fill(col(2)); stroke(col(3), unit * 0.008); c.drawPath(using: .fillStroke)
      }
      let f = (t - tapAt) / 0.5
      if f > 0 && f < 1 {
        let r = unit * (0.05 + 0.12 * f)
        c.addEllipse(in: CGRect(x: spot.x - r, y: spot.y - r, width: 2 * r, height: 2 * r))
        stroke(col(2), unit * 0.014 * (1 - f)); c.strokePath()
      }
    case .heart:
      let k = pop(t)
      guard k > 0 else { return }
      let f = (t - 0.35) / 0.9                           // little hearts bursting out, shrinking away
      if f > 0 && f < 1 {
        for j in 0..<8 {
          let a = Double(j) * 2 * .pi / 8 + 0.2, d = unit * (0.2 + 0.24 * Self.outCubic(f))
          c.addPath(Self.heartPath(at: CGPoint(x: cx + d * cos(a), y: cy + d * sin(a)), size: unit * 0.08 * (1 - f)))
          fill(j % 2 == 0 ? col(1) : col(2)); c.fillPath()
        }
      }
      let beat = 1 + 0.12 * Self.bump(t, at: 1.25, width: 0.3) + 0.08 * Self.bump(t, at: 1.6, width: 0.25)
      c.addPath(Self.heartPath(at: CGPoint(x: cx, y: cy), size: unit * 0.42 * k * beat))
      fill(col(1)); c.fillPath()
    case .arrow:
      let k = pop(t)
      guard k > 0 else { return }
      let bounce = t > 0.45 ? unit * 0.06 * abs(sin(.pi * (t - 0.45) * 2.4)) : 0
      let sw = unit * 0.14, sh = unit * 0.22, hw = unit * 0.38, hh = unit * 0.2
      let top = (sh + hh) / 2, neck = top - sh, tip = -top
      c.saveGState()
      c.translateBy(x: cx, y: cy + bounce); c.scaleBy(x: k, y: k)
      c.addLines(between: [CGPoint(x: -sw / 2, y: top), CGPoint(x: sw / 2, y: top), CGPoint(x: sw / 2, y: neck), CGPoint(x: hw / 2, y: neck),
                           CGPoint(x: 0, y: tip), CGPoint(x: -hw / 2, y: neck), CGPoint(x: -sw / 2, y: neck)])
      c.closePath()
      fill(col(1)); stroke(col(2), unit * 0.02); c.setLineJoin(.round); c.drawPath(using: .fillStroke)
      c.restoreGState()
    case .burst:
      let k = pop(t, inFor: 0.3) * (t > 0.3 ? 1 + 0.05 * sin(2 * .pi * (t - 0.3) * 4) : 1)
      guard k > 0 else { return }
      c.saveGState()
      c.translateBy(x: cx, y: cy); c.rotate(by: 0.05 * sin(2 * .pi * t * 3)); c.scaleBy(x: k, y: k)
      c.addPath(Self.starPath(points: 14, outer: unit * 0.42, inner: unit * 0.28, seed: 71))
      fill(col(1)); stroke(col(3), unit * 0.02); c.setLineJoin(.round); c.drawPath(using: .fillStroke)
      c.addPath(Self.starPath(points: 14, outer: unit * 0.26, inner: unit * 0.17, seed: 73))
      fill(col(2)); c.fillPath()
      c.restoreGState()
    case .confettiPop:
      var rng = Seeded(83)
      let bits = Array(colors.dropFirst()), gravity = h * 1.5
      for i in 0..<90 {
        let s = unit * (0.05 + 0.04 * rng.next())
        let start = 0.08 * rng.next(), speed = h * (1.1 + 0.5 * rng.next())
        let angle = .pi / 2 + (rng.next() - 0.5) * 1.2
        let spin = Double(1 + Int(rng.next() * 3)) * (rng.next() < 0.5 ? -1 : 1), flip = 1 + 3 * rng.next()
        let tau = t - start
        guard tau > 0 else { continue }
        let x = cx + speed * cos(angle) * tau, y = -s + speed * sin(angle) * tau - 0.5 * gravity * tau * tau
        guard y > -2 * s else { continue }
        c.saveGState()
        c.translateBy(x: x, y: y); c.rotate(by: 2 * .pi * spin * tau)
        c.scaleBy(x: max(0.1, abs(cos(2 * .pi * flip * tau))), y: 1)
        fill(bits[i % bits.count]); c.fill(CGRect(x: -s / 2, y: -s * 0.25, width: s, height: s * 0.5))
        c.restoreGState()
      }
    case .tap:
      for tapAt in [0.7, 1.7] {
        let dot = Self.bump(t, at: tapAt - 0.35, width: 0.65)
        for lag in [0.0, 0.15] {
          let f = (t - tapAt - lag) / 0.6
          guard f > 0 && f < 1 else { continue }
          let r = unit * (0.13 + 0.18 * f)
          c.addEllipse(in: CGRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r))
          stroke(col(1), unit * 0.016 * (1 - f)); c.strokePath()
        }
        if dot > 0 {
          let r = unit * 0.13 * min(1, dot * 1.6)
          c.addEllipse(in: CGRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r))
          fill(col(1)); stroke(col(2), unit * 0.01); c.drawPath(using: .fillStroke)
        }
      }

    // Intro & End
    case .countdown:
      let sec = min(2, Int(t)), f = t - Double(sec), r = unit * 0.36
      let mid = CGPoint(x: cx, y: cy)
      if f > 0.001 {                                     // a hand sweeping round from twelve, as a film leader
        c.move(to: mid)
        c.addArc(center: mid, radius: rMax, startAngle: .pi / 2, endAngle: .pi / 2 - f * 2 * .pi, clockwise: true)
        c.closePath(); fill(col(1)); c.fillPath()
      }
      stroke(col(3), unit * 0.006)
      c.move(to: CGPoint(x: 0, y: cy)); c.addLine(to: CGPoint(x: w, y: cy))
      c.move(to: CGPoint(x: cx, y: 0)); c.addLine(to: CGPoint(x: cx, y: h)); c.strokePath()
      stroke(col(2), unit * 0.012)
      for k in [1.0, 0.86] { c.addEllipse(in: CGRect(x: cx - r * k, y: cy - r * k, width: 2 * r * k, height: 2 * r * k)) }
      c.strokePath()
      Self.text(c, String(3 - sec), size: r * 1.15, at: mid, color: col(2).cg)
    case .theEnd:
      let a = Self.smooth((t - 0.2) / 1.2) * (1 - Self.smooth((t - (seconds - 0.8)) / 0.6))
      guard a > 0 else { return }
      let size = unit * 0.15, white = col(1)
      let ink = CGColor(colorSpace: space, components: [CGFloat(white.r), CGFloat(white.g), CGFloat(white.b), CGFloat(a)])!
      Self.text(c, "THE END", size: size, at: CGPoint(x: cx, y: cy), color: ink, font: "Georgia-Bold",
                kern: size * (0.08 + 0.6 * (1 - Self.outCubic(t / 1.8))))
      let lw = w * 0.5 * Self.outCubic((t - 0.6) / 0.9)
      fill(white, a)
      for y in [cy + size * 0.85, cy - size * 0.85] { c.fill(CGRect(x: cx - lw / 2, y: y, width: lw, height: unit * 0.004)) }
    case .thanks:
      if let g = CGGradient(colorsSpace: space, colors: [col(0).cg, col(1).cg] as CFArray, locations: nil) {
        let (from, to) = LibraryCard.line(width: w, height: h, degrees: 30 + 40 * t / seconds)
        c.drawLinearGradient(g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
      }
      let size = unit * 0.11, white = col(2)
      for (i, words) in ["THANKS FOR", "WATCHING"].enumerated() {
        let f = Self.outCubic((t - 0.2 - 0.25 * Double(i)) / 0.6)
        guard f > 0 else { continue }
        let y = cy + size * (i == 0 ? 0.7 : -0.7) - (1 - f) * unit * 0.08
        Self.text(c, words, size: size, at: CGPoint(x: cx, y: y),
                  color: CGColor(colorSpace: space, components: [CGFloat(white.r), CGFloat(white.g), CGFloat(white.b), CGFloat(f)])!)
      }
      let bar = unit * 0.5 * Self.outCubic((t - 0.9) / 0.5)
      fill(white); c.fill(CGRect(x: cx - bar / 2, y: cy - size * 1.6, width: bar, height: unit * 0.012))
    case .titleBars:
      let band = unit * 0.22 * Self.outCubic((t - 0.7) / 0.5), bar = unit * 0.035, gap = unit * 0.02
      let f1 = Self.outCubic((t - 0.1) / 0.6), f2 = Self.outCubic((t - 0.25) / 0.6)
      let edge = max(band / 2, unit * 0.02) + gap
      fill(col(1)); c.fill(CGRect(x: -w * (1 - f1), y: cy + edge, width: w, height: bar))
      fill(col(2)); c.fill(CGRect(x: w * (1 - f2), y: cy - edge - bar, width: w, height: bar))
      if band > 0 { fill(col(3)); c.fill(CGRect(x: 0, y: cy - band / 2, width: w, height: band)) }
    case .circleOpen, .circleClose:
      let f = Self.smooth((t - 0.15) / 1.5), r = rMax * (style == .circleOpen ? f : 1 - f)
      c.addRect(CGRect(x: 0, y: 0, width: w, height: h))
      if r > 0 { c.addEllipse(in: CGRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r)) }
      fill(col(1)); c.fillPath(using: .evenOdd)

    // Transitions: in over the first half, the frame covered at the middle, out by the end
    case .circleWipe:
      if t < 1 {
        let r = rMax * Self.smooth(t / 0.85)
        c.addEllipse(in: CGRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r))
        fill(col(1)); c.fillPath()
      } else {
        let r = rMax * Self.smooth((t - 1.15) / 0.75)
        c.addRect(CGRect(x: 0, y: 0, width: w, height: h))
        if r > 0 { c.addEllipse(in: CGRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r)) }
        fill(col(1)); c.fillPath(using: .evenOdd)
      }
    case .diagonalBars:
      let n = 5, side = hypot(w, h) + 4, band = side / Double(n)
      c.saveGState()
      c.translateBy(x: cx, y: cy); c.rotate(by: 0.35)
      for i in 0..<n {
        let delay = Double(i) * 0.07
        let right = -side / 2 + side * Self.smooth((t - delay) / 0.5), left = -side / 2 + side * Self.smooth((t - 1.15 - delay) / 0.5)
        guard right > left else { continue }
        fill(col(1 + i % (colors.count - 1)))
        c.fill(CGRect(x: left, y: -side / 2 + Double(i) * band, width: right - left, height: band + 1))
      }
      c.restoreGState()
    case .stripes:
      let n = 8, band = h / Double(n)
      for i in 0..<n {
        let delay = Double(i) * 0.04
        let fin = Self.smooth((t - delay) / 0.5), fout = Self.smooth((t - 1.15 - delay) / 0.5)
        let (left, right) = i % 2 == 0 ? (fout * w, fin * w) : (w - fin * w, w - fout * w)
        guard right > left else { continue }
        fill(col(1 + i % 2)); c.fill(CGRect(x: left, y: Double(i) * band, width: right - left, height: band + 1))
      }
    case .doors:
      let door = w / 2 * Self.smooth(t / 0.8) * (1 - Self.smooth((t - 1.15) / 0.75)), edge = unit * 0.02
      guard door > 0.5 else { return }
      fill(col(1))
      c.fill(CGRect(x: 0, y: 0, width: door + 0.5, height: h)); c.fill(CGRect(x: w - door - 0.5, y: 0, width: door + 0.5, height: h))
      if door > edge {
        fill(col(2))
        c.fill(CGRect(x: door - edge, y: 0, width: edge, height: h)); c.fill(CGRect(x: w - door, y: 0, width: edge, height: h))
      }
    }
  }

  // MARK: shapes and words

  /// A heart `size` wide around `at` (y up).
  static func heartPath(at p: CGPoint, size: Double) -> CGPath {
    let path = CGMutablePath(), k = size / 34
    for i in 0...96 {
      let a = Double(i) / 96 * 2 * .pi
      let x = 16 * pow(sin(a), 3), y = 13 * cos(a) - 5 * cos(2 * a) - 2 * cos(3 * a) - cos(4 * a)
      let q = CGPoint(x: p.x + x * k, y: p.y + (y + 2) * k)
      if i == 0 { path.move(to: q) } else { path.addLine(to: q) }
    }
    path.closeSubpath()
    return path
  }

  /// A spiky star round the origin, its points' lengths a little uneven (the same each time from `seed`).
  static func starPath(points: Int, outer: Double, inner: Double, seed: UInt64) -> CGPath {
    var rng = Seeded(seed)
    let path = CGMutablePath()
    for i in 0..<(points * 2) {
      let a = Double(i) / Double(points * 2) * 2 * .pi + .pi / 2
      let r = i % 2 == 0 ? outer * (0.85 + 0.3 * rng.next()) : inner
      let q = CGPoint(x: r * cos(a), y: r * sin(a))
      if i == 0 { path.move(to: q) } else { path.addLine(to: q) }
    }
    path.closeSubpath()
    return path
  }

  /// `words` in one line, centred on `at` by their capitals' height (y up).
  static func text(_ c: CGContext, _ words: String, size: Double, at p: CGPoint, color: CGColor, font name: String = "Helvetica-Bold", kern: Double = 0) {
    let font = CTFontCreateWithName(name as CFString, size, nil)
    let string = NSAttributedString(string: words, attributes: [
      NSAttributedString.Key(kCTFontAttributeName as String): font,
      NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
      NSAttributedString.Key(kCTKernAttributeName as String): kern])
    let line = CTLineCreateWithAttributedString(string)
    let width = CTLineGetTypographicBounds(line, nil, nil, nil) - kern   // (the kern after the last letter)
    c.saveGState()
    c.textMatrix = .identity
    c.textPosition = CGPoint(x: p.x - width / 2, y: p.y - CTFontGetCapHeight(font) / 2)
    CTLineDraw(line, c)
    c.restoreGState()
  }
}
