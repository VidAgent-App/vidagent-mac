// The shapes a text can sit in (a speech bubble, a burst, a neon outline…), drawn in code for any length of words, the
// same in the preview and the export.
import Foundation
import CoreGraphics

public enum Bubbles {
  /// The designs, in order: id, name, and the words' colour that reads on it.
  public static let designs: [(id: String, name: String, ink: String)] = [
    ("balloon", "Speech", "#111111"), ("balloon-dark", "Speech dark", "#ffffff"), ("thought", "Thought", "#111111"), ("cloud", "Cloud", "#111111"),
    ("burst", "Burst", "#111111"), ("burst-red", "Red burst", "#ffffff"), ("pill", "Pill", "#111111"), ("tag", "Tag", "#ffffff"),
    ("arrow", "Arrow", "#111111"), ("ribbon", "Ribbon", "#ffffff"), ("neon-rect", "Neon box", "#ffffff"), ("neon-round", "Neon pill", "#ffffff"),
  ] + TextArt.bubbles.map { (id: $0.id, name: $0.name, ink: $0.ink) }
  public static func isDesign(_ id: String?) -> Bool { designs.contains { $0.id == id } }

  /// `id` behind words in `r` (in y-down coordinates, `size` the font size); `flip` mirrors it left to right.
  public static func draw(_ ctx: CGContext, id: String, around r: CGRect, size: Double, flip: Bool = false) {
    ctx.saveGState()
    if flip { ctx.translateBy(x: r.midX * 2, y: 0); ctx.scaleBy(x: -1, y: 1) }
    let pad = size * 0.45
    let box = r.insetBy(dx: -pad, dy: -pad * 0.7)
    func fill(_ path: CGPath, _ c: CGColor) { ctx.addPath(path); ctx.setFillColor(c); ctx.fillPath() }
    func stroke(_ path: CGPath, _ c: CGColor, _ w: Double) { ctx.addPath(path); ctx.setStrokeColor(c); ctx.setLineWidth(w); ctx.setLineJoin(.round); ctx.strokePath() }
    let white = CGColor(red: 1, green: 1, blue: 1, alpha: 1), ink = CGColor(red: 0.07, green: 0.07, blue: 0.07, alpha: 1)
    switch id {
    case "balloon", "balloon-dark":
      let body = balloon(box, size: size), face = id == "balloon" ? white : ink
      fill(body, face)
      if id == "balloon" { stroke(body, ink, size * 0.08) }
    case "thought":
      let o = CGMutablePath()
      o.addRoundedRect(in: box, cornerWidth: box.height / 2, cornerHeight: box.height / 2)
      o.addEllipse(in: CGRect(x: box.minX + size * 0.4, y: box.maxY + size * 0.12, width: size * 0.4, height: size * 0.32))
      o.addEllipse(in: CGRect(x: box.minX + size * 0.12, y: box.maxY + size * 0.55, width: size * 0.24, height: size * 0.2))
      fill(o, white); stroke(o, ink, size * 0.06)
    case "cloud":
      let path = cloud(box)
      stroke(path, ink, size * 0.12); fill(path, white)   // the outline under the fill, so the puffs' overlaps don't show
    case "burst", "burst-red":
      let path = burst(box.insetBy(dx: -size * 0.3, dy: -size * 0.45))
      fill(path, id == "burst" ? CGColor(red: 1, green: 0.84, blue: 0.04, alpha: 1) : CGColor(red: 0.9, green: 0.16, blue: 0.14, alpha: 1))
      stroke(path, ink, size * 0.06)
    case "pill":
      let path = CGPath(roundedRect: box, cornerWidth: box.height / 2, cornerHeight: box.height / 2, transform: nil)
      fill(path, white); stroke(path, ink, size * 0.05)
    case "tag":
      let path = CGPath(roundedRect: box, cornerWidth: size * 0.12, cornerHeight: size * 0.12, transform: nil)
      fill(path, CGColor(red: 0.9, green: 0.2, blue: 0.4, alpha: 1))
    case "arrow":
      let o = CGMutablePath(), tip = size * 0.7
      o.move(to: CGPoint(x: box.minX, y: box.minY)); o.addLine(to: CGPoint(x: box.maxX, y: box.minY)); o.addLine(to: CGPoint(x: box.maxX + tip, y: box.midY))
      o.addLine(to: CGPoint(x: box.maxX, y: box.maxY)); o.addLine(to: CGPoint(x: box.minX, y: box.maxY)); o.closeSubpath()
      fill(o, CGColor(red: 1, green: 0.84, blue: 0.04, alpha: 1))
    case "ribbon":
      let o = CGMutablePath(), notch = size * 0.4
      o.move(to: CGPoint(x: box.minX, y: box.minY)); o.addLine(to: CGPoint(x: box.maxX, y: box.minY)); o.addLine(to: CGPoint(x: box.maxX - notch, y: box.midY))
      o.addLine(to: CGPoint(x: box.maxX, y: box.maxY)); o.addLine(to: CGPoint(x: box.minX, y: box.maxY)); o.addLine(to: CGPoint(x: box.minX + notch, y: box.midY)); o.closeSubpath()
      fill(o, CGColor(red: 0.04, green: 0.52, blue: 1, alpha: 1))
    case "neon-rect", "neon-round":
      let radius = id == "neon-rect" ? size * 0.12 : box.height / 2
      let path = CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil)
      let c = id == "neon-rect" ? CGColor(red: 0.13, green: 0.83, blue: 0.93, alpha: 1) : CGColor(red: 1, green: 0.18, blue: 0.57, alpha: 1)
      ctx.saveGState(); ctx.setShadow(offset: .zero, blur: size * 0.5, color: c); stroke(path, c, size * 0.09); ctx.restoreGState()
      stroke(path, c, size * 0.07)
    default: TextArt.draw(id, around: r, size: size, in: ctx)     // torn paper and tape
    }
    ctx.restoreGState()
  }

  private static func balloon(_ box: CGRect, size: Double) -> CGPath {
    let o = CGMutablePath()
    o.addRoundedRect(in: box, cornerWidth: box.height * 0.42, cornerHeight: box.height * 0.42)
    let tail = CGMutablePath(), x = box.minX + box.width * 0.24
    tail.move(to: CGPoint(x: x, y: box.maxY - 2)); tail.addLine(to: CGPoint(x: x - size * 0.28, y: box.maxY + size * 0.55)); tail.addLine(to: CGPoint(x: x + size * 0.45, y: box.maxY - 2)); tail.closeSubpath()
    o.addPath(tail)
    return o
  }

  private static func cloud(_ box: CGRect) -> CGPath {
    let o = CGMutablePath(), h = box.height
    o.addRoundedRect(in: box, cornerWidth: h * 0.5, cornerHeight: h * 0.5)
    let circles = [CGPoint(x: box.minX + box.width * 0.2, y: box.minY), CGPoint(x: box.midX, y: box.minY - h * 0.1), CGPoint(x: box.minX + box.width * 0.8, y: box.minY)]
    for c in circles { o.addEllipse(in: CGRect(x: c.x - h * 0.42, y: c.y - h * 0.42, width: h * 0.84, height: h * 0.84)) }
    return o
  }

  private static func burst(_ box: CGRect, points: Int = 14) -> CGPath {
    let o = CGMutablePath(), c = CGPoint(x: box.midX, y: box.midY)
    for i in 0..<(points * 2) {
      let t = Double(i) / Double(points * 2) * 2 * .pi, far = i % 2 == 0 ? 1.0 : 0.72
      let p = CGPoint(x: c.x + cos(t) * box.width / 2 * far, y: c.y + sin(t) * box.height / 2 * far)
      i == 0 ? o.move(to: p) : o.addLine(to: p)
    }
    o.closeSubpath()
    return o
  }
}
