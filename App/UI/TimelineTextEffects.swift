// A text's Effects and Bubbles: four across on the word ART, None first, one tap each, one undo step. Effects are looks
// drawn on the device (TextEffectCatalog, then looks using haze, a 3D side and sparkles); a tap sets the look. Their
// tiles sit on a mid grey, so a look's dark outline or shadow shows. Bubbles are shapes behind the words, drawn in code
// for any length of words, with a mirror for the ones with a point. The three that move (flames, burning letters, an
// electric glow: TextLookEffects.swift) come first, and move on their tiles.
import SwiftUI
import UIKit
import VideoAgentCore

enum TextEffects {
  /// None is first; these are ours.
  static let all: [(id: String, look: Cover.Look)] = moving + TextEffectCatalog.all.map { (id: $0.id, look: $0.look) } + [   // the moving ones, the catalogue's, then ours
    ("neon-cyan", Cover.Look(fill: "#e8ffff", glow: 0.5, glowColor: "#22d3ee")),
    ("neon-pink", Cover.Look(fill: "#fff0f8", glow: 0.5, glowColor: "#ff2d92")),
    ("neon-lime", Cover.Look(fill: "#f6ffe8", glow: 0.5, glowColor: "#a3ff12")),
    ("haze", Cover.Look(fill: "#ffffff", haze: 0.8, hazeColor: "#bf5af2")),
    ("gold-3d", Cover.Look(fill: "#ffd60a", depth: 0.12, depthColor: "#b45309")),
    ("red-3d", Cover.Look(fill: "#ffffff", depth: 0.12, depthColor: "#dc2626")),
    ("sky-3d", Cover.Look(fill: "#ffffff", depth: 0.1, depthColor: "#0a84ff")),
    ("sparkle-gold", Cover.Look(fill: "#ffd60a", sparkle: 14, sparkleColor: "#ffffff")),
    ("sparkle-white", Cover.Look(fill: "#ffffff", sparkle: 14, sparkleColor: "#ffd60a")),
    ("outline-glow", Cover.Look(fill: "#ffffff", outline: 0.07, outlineColor: "#111111", glow: 0.35, glowColor: "#ffffff")),
    ("candy", Cover.Look(gradient: ["#ff2d92", "#ffd60a"], angle: 90, outline: 0.06, outlineColor: "#ffffff")),
    ("chrome", Cover.Look(gradient: ["#ffffff", "#8e8e93", "#ffffff"], angle: 180, outline: 0.03, outlineColor: "#3a3a3c")),
  ] + TextArt.effects.map { (id: $0.id, look: Cover.Look(fill: $0.ink, art: $0.id)) }     // words on a picture
}

extension TextEffects {
  /// The ones that move (Cover.Look.fx): cartoon flames over yellow letters on a dark 3D side, dark letters burning,
  /// white letters in a flickering electric-blue glow.
  static let moving: [(id: String, look: Cover.Look)] = [
    ("comic-flames", Cover.Look(gradient: ["#fff27a", "#ffc800", "#ff8a00"], angle: 180, outline: 0.03, outlineColor: "#c8141c",
                                shadows: [Cover.Look.Shade(x: 0, y: 0, color: "#3a3a3a", outlines: [Cover.Look.Ring(width: 0.025, color: "#a8101a")], extrude: [0.03, 0.12])],
                                gradientStops: [0, 0.5, 1], fx: "flames")),
    // (dark letters with a faint orange rim inside: an orange fill, a dark copy of the letters a little smaller over it)
    ("burning-letters", Cover.Look(fill: "#b8420c", innerShadows: [Cover.Look.Shade(x: 0, y: 0, blur: 0.03, spread: -0.025, color: "#140c08")], fx: "burning")),
    ("electric-glow", Cover.Look(fill: "#ffffff", outline: 0.08, outlineColor: "#1748d4", glow: 0.42, glowColor: "#1cc4ff", fx: "electric")),
  ]

  /// Whether this text has this Effect (on a bubble its words take the bubble's ink, so their colour doesn't count).
  static func isOn(_ effect: Cover.Look, _ t: TimelineCut.TextItem?) -> Bool {
    guard var look = t?.look else { return false }
    guard t?.bubble != nil else { return look == effect }
    var e = effect
    look.fill = nil; look.gradient = nil; e.fill = nil; e.gradient = nil
    return look == e
  }
}

struct TextEffectsGrid: View {
  let model: TimelineEditorModel
  let picked: () -> Void
  @MainActor private static var tiles: [String: UIImage] = [:]

  var body: some View {
    let t = model.panelText
    ScrollView {
      LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
        Button { model.styleText("Effect") { $0.takeTextLookOff($1) } } label: { tile(on: t?.look == nil) { Image(systemName: "circle.slash").font(.system(size: 20)).foregroundStyle(Color(white: 0.8)) } }
          .buttonStyle(.plain)
          .accessibilityLabel("None")
          .accessibilityIdentifier("timeline.textEffect.none")
        ForEach(TextEffects.all, id: \.id) { e in
          Button { model.styleText("Effect") { $0.setTextEffect($1, e.look) }; model.playTextOnce(); picked() } label: {
            tile(on: TextEffects.isOn(e.look, t)) {
              if e.look.fx != nil { MovingEffectTile(look: e.look) }
              else if let img = picture(e.id, e.look) { Image(uiImage: img).resizable().scaledToFit().padding(5) }
            }
          }
          .buttonStyle(.plain)
          .accessibilityLabel(e.id.replacingOccurrences(of: "-", with: " "))
          .accessibilityAddTraits(TextEffects.isOn(e.look, t) ? .isSelected : [])
          .accessibilityIdentifier("timeline.textEffect." + e.id)
        }
      }
      .padding(.horizontal, 12).padding(.vertical, 8)
    }
  }

  private func picture(_ id: String, _ look: Cover.Look) -> UIImage? {
    if let img = Self.tiles[id] { return img }
    var l = Cover.Layer(kind: .text, size: 0.16, text: "ART")
    l.look = look
    guard let made = CoverPainter.text(l, frameWidth: 300) else { return nil }
    let img = UIImage(cgImage: made.image)
    Self.tiles[id] = img
    return img
  }

  private func tile(on: Bool, @ViewBuilder _ face: () -> some View) -> some View {
    ZStack { RoundedRectangle(cornerRadius: 8).fill(Color(white: 0.36)); face() }
      .frame(height: 64)
      .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(on ? VA.text : .clear, lineWidth: 1.5))
  }
}

/// A moving Effect's tile (Cover.Look.fx): its ART drawn by the render's own code a dozen times a second on a queue of
/// its own, so the tiles don't hold up the screen; only while it's on screen (the grid is lazy, and its task stops when
/// it scrolls off).
struct MovingEffectTile: View {
  let look: Cover.Look
  @State private var made: (image: CGImage, words: CGRect)?

  var body: some View {
    // (drawn in a Canvas: the picture, with its flames, reaches past the tile, and nothing of it is laid out past it)
    Canvas { ctx, size in
      guard let made else { return }
      // the words about as wide as the other tiles' ART, in the tile's middle; their flames as far as the tile goes
      let w = Double(made.image.width), h = Double(made.image.height)
      let k = min(size.width * 0.8 / max(1, made.words.width), size.height * 0.62 / max(1, made.words.height))
      let rect = CGRect(x: size.width / 2 - made.words.midX * k, y: size.height / 2 - made.words.midY * k, width: w * k, height: h * k)
      ctx.draw(Image(decorative: made.image, scale: 1), in: rect)
    }
    .padding(3)
    .accessibilityHidden(true)
    .task(id: String(describing: look)) {
      let look = look
      while !Task.isCancelled {
        let now = Date().timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 60)
        made = await Task.detached(priority: .utility) { TextAnimationEffects.lookTile(look, at: now) }.value
        try? await Task.sleep(nanoseconds: 83_000_000)
      }
    }
  }
}

struct TextBubbleGrid: View {
  let model: TimelineEditorModel
  let picked: () -> Void
  @MainActor private static var tiles: [String: UIImage] = [:]

  var body: some View {
    let t = model.panelText
    VStack(spacing: 6) {
      if t?.bubble != nil {                            // mirrors the ones with a point
        Button { model.styleText("Bubble") { c, i in if let b = c.texts[i].bubble { c.setTextBubble(i, b, flip: !(c.texts[i].bubbleFlip ?? false)) } } } label: {
          Label("Mirror", systemImage: "arrow.left.and.right").font(.footnote.weight(.semibold)).foregroundStyle(VA.text)
        }
        .buttonStyle(.plain).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14)
        .accessibilityIdentifier("timeline.textBubbleMirror")
      }
      ScrollView {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
          Button { model.styleText("Bubble") { $0.setTextBubble($1, nil) } } label: { tile(on: t?.bubble == nil) { Image(systemName: "circle.slash").font(.system(size: 20)).foregroundStyle(VA.dim) } }
            .buttonStyle(.plain)
            .accessibilityLabel("None")
            .accessibilityIdentifier("timeline.textBubble.none")
          ForEach(Bubbles.designs, id: \.id) { d in
            Button { model.styleText("Bubble") { $0.setTextBubble($1, d.id, ink: d.ink) }; model.playTextOnce(); picked() } label: {
              tile(on: t?.bubble == d.id) { if let img = picture(d) { Image(uiImage: img).resizable().scaledToFit().padding(4) } }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(d.name)
            .accessibilityAddTraits(t?.bubble == d.id ? .isSelected : [])
            .accessibilityIdentifier("timeline.textBubble." + d.id)
          }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
      }
    }
    .padding(.top, 6)
  }

  private func picture(_ d: (id: String, name: String, ink: String)) -> UIImage? {
    if let img = Self.tiles[d.id] { return img }
    var b = EditDocument.TextBlock(lines: ["Aa"], size: 48, top: 0, from: 0, to: 1)
    b.look = Cover.Look(fill: d.ink); b.bubble = d.id
    guard let made = Graphics.textBlock(b, frameW: 300) else { return nil }
    let img = UIImage(cgImage: made.image)
    Self.tiles[d.id] = img
    return img
  }

  private func tile(on: Bool, @ViewBuilder _ face: () -> some View) -> some View {
    ZStack { RoundedRectangle(cornerRadius: 8).fill(VA.bg); face() }
      .frame(height: 64)
      .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(on ? VA.text : .clear, lineWidth: 1.5))
  }
}
