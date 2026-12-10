// Text: typed in the panel (TimelineTextPanel.swift; a line per line) at the playhead for 3 s, on the text lane under
// the audio (drag to move, edges to trim), and over the preview drawn as the render draws the edit's text blocks
// (Graphics.textBlock): tap it to select it, drag it up or down, pinch to size it. A new text waits beside the timeline
// as a draft, boxed on the preview, until it's kept. Playing, it comes in and goes out as the render draws it
// (Graphics.textState: up and in over 0.3 s, out over the last 0.12 s); paused, it sits where it settles, to edit.
import SwiftUI
import UniformTypeIdentifiers
import VideoAgentCore

/// The text on screen at the playhead, over the preview, and Add text's draft; or (`box`) the box round the one being
/// worked on, drawn over the preview's edges. A selected text has the layer box and gesture (TimelineLayerBox): a drag
/// moves it anywhere, with cyan guides at the frame's middle; a pinch sizes it; two fingers turn it, the turn read out in
/// whole degrees over the preview. One undo step when the gesture ends.
struct TimelineTexts: View {
  let model: TimelineEditorModel
  /// Text's panel is open: the text it's for stays selected, and a tap doesn't change that.
  let panelOpen: Bool
  /// The panel's field has the keyboard.
  var typing = false
  /// The box alone.
  var box = false
  /// The box's ✕ on Add text's draft.
  var discardDraft: () -> Void = {}
  /// The box's pencil: the keyboard on its words.
  var edit: () -> Void = {}
  /// The box's copy.
  var copy: () -> Void = {}
  /// These alone (where Arrange layers put them among the overlay clips and stickers: TimelineDrawnLayers); nil for all.
  var only: Set<Int>? = nil
  /// Whether Add text's draft is drawn here (once, in front of the texts).
  var draws = true
  /// Each text's picture cut into its letters, for a letter-by-letter animation (kept with its picture's key).
  @State private var letterCells = LetterCellCache()
  /// The last tap on a text: a second one on it soon after is a double tap (opens its words without delaying single taps).
  @State private var lastTap: (index: Int, at: Date)?

  /// What a text with no words shows.
  static let placeholder = "Enter text"

  var body: some View {
    // (read so a font of the person's own removed or replaced draws the texts again at once: Graphics.textPictureKey)
    let _ = MyFonts.shared.fonts
    // (read so a text's exact picture, drawn off the main thread once its size rests, is shown when it lands)
    let _ = model.textPictures.landed
    GeometryReader { g in
      let k = g.size.width / model.frameSize.width                      // preview points per edit-frame pixel
      ZStack(alignment: .topLeading) {
        if box {
          selectedBox(k: k, canvas: g.size)
          guides(canvas: g.size)
        } else {
          let tRows = model.cut.textRows
          ForEach(model.cut.texts.indices.filter { j in
            (only?.contains(j) ?? true)
              && model.cut.texts[j].from <= model.time && model.time < model.cut.texts[j].to
              && !(tRows.indices.contains(j) && model.isRowHidden(.text, row: min(tRows[j], DesktopTrackLayout.maxCompactRows - 1)))
          }, id: \.self) { j in
            if let b = shown(j) { item(b, j: j, k: k, canvas: g.size) }
          }
          if draws, let b = draft { item(b, j: nil, k: k, canvas: g.size) }
        }
      }
    }
    .coordinateSpace(.named(LayerCanvas.space))
  }

  /// Text `j` as it's drawn: emptied in the panel, it says so until the panel closes, or shows nothing while typing.
  private func shown(_ j: Int) -> EditDocument.TextBlock? {
    guard let shown = model.cut.textShown(j, at: model.time) else { return nil }
    var b = TimelineCut.textBlock(shown)
    if panelOpen, model.selectedText == j, model.textEmptied {
      guard !typing else { return nil }
      b.lines = [Self.placeholder]
    }
    return b
  }
  /// Add text's draft: without words it says so, or shows nothing while typing.
  private var draft: EditDocument.TextBlock? {
    guard let d = model.textDraft else { return nil }
    var b = TimelineCut.textBlock(d)
    if b.lines.isEmpty {
      guard !typing else { return nil }
      b.lines = [Self.placeholder]
    }
    return b
  }

  /// A text (`j`: nil for Add text's draft), selected or not.
  @ViewBuilder private func item(_ whole: EditDocument.TextBlock, j: Int?, k: CGFloat, canvas: CGSize) -> some View {
    // (wrapped to the frame before it moves, as the render does: a letter-by-letter move has the lines drawn)
    let b = Graphics.fitted(whole, frameW: Int(model.frameSize.width))
    let id = j.map(String.init) ?? TimelineEditorModel.draftID
    // playing, it moves as the render draws it (TextAnimations); paused, it sits where it settles, to edit
    let moving = model.playing ? TextAnimations.frame(b, at: model.time, frameHeight: model.frameSize.height) ?? TextFrame(opacity: 0) : .still
    let drawn = moving.font.map { font -> EditDocument.TextBlock in var c = b; c.font = font; return c } ?? b   // (Font change)
    // a moving look's step at the playhead (paused too: what the render shows at that moment)
    let step = b.look == nil ? 0 : b.resolvedLook.step(at: model.time - b.from)
    // a moving look's flames, fire or flickering glow at the playhead (paused too: what the render shows at that moment)
    // (a text bigger than the frame's own, zoomed through a letter: only the part on screen, drawn for where it is now;
    // its window too big to draw at full size, the picture smaller than the frame's pixels, an effect or a mosaic, which
    // work in the picture's pixels, aren't drawn on it in the preview: the saved video draws them)
    let windowed = Graphics.needsWindow(drawn, frameW: Int(model.frameSize.width))
    let onScreen = windowed ? onScreenPart(drawn, motion: moving, step: step) : nil
    let shrunk = (onScreen?.scale ?? 1) != 1
    let motion = shrunk ? Self.withoutPictureEffects(moving) : moving
    let lookFX = shrunk ? nil : b.look?.fx.flatMap { TextAnimationEffects.lookEffects.contains($0) ? (kind: $0, seconds: model.time - b.from) : nil }
    // a text drawn as a whole picture (no effect, mosaic or letter-by-letter move on it) may be shown from a picture of
    // it at a size near its own, sharp and at its exact size, while its size moves (TextPictures' sizes)
    let plain = motion.fx == nil && lookFX == nil && motion.pixel == 0 && motion.letters == nil && motion.font == nil && step == 0
    if let r = windowed ? onScreen : raster(drawn, id: id, step: step, sized: plain) {
      let selected = j == nil || model.selectedText == j
      let w = CGFloat(r.image.width) * r.scale * k, h = CGFloat(r.image.height) * r.scale * k
      // the words in the picture (frame px), where it's grabbed and what it turns about
      let words = Graphics.textBounds(drawn, frameW: Int(model.frameSize.width)).offsetBy(dx: -r.origin.x, dy: -r.origin.y)
      let grab = Self.grab(words, k: k)
      // letter by letter: the picture's letters each moved on their own (a curved text's can't be: it fades as a whole)
      // (not when windowed: the picture is only the part on screen; it fades as a whole, as the render draws it)
      let cut = motion.letters == nil || motion.font != nil || windowed ? nil : letterCells.cut(b, id: id, raster: (r.image, r.origin), frameW: Int(model.frameSize.width))
      let poses = motion.letters.flatMap { cut?.cells.count == $0.count ? $0 : nil }
      let mean = motion.letters.map { l in l.map(\.opacity).reduce(0, +) / Double(max(1, l.count)) } ?? 1
      let pivot = anchor(words, CGSize(width: CGFloat(r.image.width) * r.scale, height: CGFloat(r.image.height) * r.scale)), turn = (b.rotate ?? 0) + motion.rotate
      let sizes = CGPoint(x: motion.scale * motion.squashX, y: motion.scale)
      let strength = motion.opacity * (motion.letters != nil && poses == nil ? mean : 1) * (b.opacity ?? 1)   // (a curve: faded whole)
      let place = CGPoint(x: (r.origin.x + (b.x ?? 0) + motion.dx) * k + w / 2, y: r.origin.y * k + h / 2 + CGFloat(motion.dy) * k)
      let value = describe(b) + (poses != nil ? ", moving letter by letter" : "")
      picture(b: b, drawn: drawn, r: (r.image, r.origin), motion: motion, lookFX: lookFX, words: words, cut: cut, poses: poses, mean: mean, w: w, h: h, k: k)
        .blur(radius: motion.blur * k)
        .contentShape(WordsShape(rect: CGRect(x: words.midX * k - grab.width / 2, y: words.midY * k - grab.height / 2, width: grab.width, height: grab.height)))
        .scaleEffect(x: sizes.x, y: sizes.y, anchor: pivot)
        .rotationEffect(.degrees(turn), anchor: pivot)
        // (drawn into the picture behind an effect placed in front of it: its view kept, all but unseen, to tap and move)
        .opacity(j.map { model.drawnBehindEffect?.texts.contains($0) == true } == true ? 0.001 : strength)
        .blendMode(b.blend.flatMap(EditDocument.OverlayBlend.init(rawValue:))?.mode ?? .normal)
        .position(place)
        .onTapGesture {
          guard !model.shouldIgnoreLayerTap(), !panelOpen, let j else { return }
          model.pause()
          let locked = model.isRowLocked(.text, row: model.clampedRow(.text, index: j))
          // a second tap on the same text soon after opens its words (as CaptionBox's double tap); a single tap isn't
          // held back waiting to see whether another comes
          if !locked, let last = lastTap, last.index == j, Date().timeIntervalSince(last.at) < 0.4 {
            lastTap = nil
            model.selectedText = j
            edit()
            return
          }
          lastTap = (j, Date())
          model.selectedText = selected ? nil : j
        }
        .modifier(LayerFingers(editor: model, id: id, canvas: canvas,
                               on: selected && (j.map { !model.isRowLocked(.text, row: model.clampedRow(.text, index: $0)) } ?? true)))
        .accessibilityElement()
        .accessibilityLabel("Text on screen: \(b.lines.joined(separator: " "))")
        .accessibilityValue(value)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("timeline.textOnScreen." + id)
    }
  }

  /// A text's picture as it is at this moment, before it's placed: an effect drawn on it, in blocks, or its letters moved
  /// one by one; tinted, glowing or shone on; and only what a wipe or a type-on has shown. (Apart from `item`, so the
  /// compiler can check each in good time.)
  @ViewBuilder private func picture(b: EditDocument.TextBlock, drawn: EditDocument.TextBlock, r: (image: CGImage, origin: CGPoint), motion: TextFrame, lookFX: (kind: String, seconds: Double)?, words: CGRect, cut: LetterCellCache.Cut?, poses: [LetterPose]?, mean: Double, w: CGFloat, h: CGFloat, k: CGFloat) -> some View {
    let shown = motion.typed.map { n in
      Graphics.typedRects(b, frameW: Int(model.frameSize.width), letters: n).map { q in
        CGRect(x: (q.minX - r.origin.x) * k, y: (q.minY - r.origin.y) * k, width: q.width * k, height: q.height * k)
      }
    }
    let cursor = motion.cursor.map { ($0, $0.box(words: words, unit: TextCursor.letterHeight * b.size)) }
    let wipedRight: CGFloat? = motion.reveal < 1 && !motion.revealFromRight ? (words.minX + words.width * motion.reveal) * k : nil
    let wipedLeft: CGFloat? = motion.reveal < 1 && motion.revealFromRight ? (words.maxX - words.width * motion.reveal) * k : nil
    let byCursor: CGFloat? = cursor.flatMap { $0.0.wipes ? $0.1.midX * k : nil }
    let right: CGFloat? = [wipedRight, byCursor].compactMap { $0 }.min()
    Group {
      if motion.fx != nil || lookFX != nil {
        // an effect one (particles, fire, electricity, glitch, a bend) or a moving look (flames, fire, a flickering glow):
        // drawn by the render's own code, reaching past the picture, the look's first, then a named preset's treatment, as
        // the render does; nothing at all when it draws nothing
        if let made = TextAnimationEffects.preview(motion.fx, picture: r.image, shape: cut?.shape, wordsAlone: cut?.wordsAlone, cells: cut?.cells, poses: poses,
                                          words: words, size: drawn.size, seed: TextAnimationEffects.seed(b), frame: motion, look: lookFX,
                                          canvas: CGRect(x: -(r.origin.x + CGFloat((b.x ?? 0) + motion.dx)), y: -(r.origin.y + CGFloat(motion.dy)),
                                                         width: model.frameSize.width, height: model.frameSize.height)) {   // (where the frame is, as the render has it: a sideways drag and the move included)
          Image(decorative: made.image, scale: 1).resizable()
            .frame(width: CGFloat(made.image.width) * k, height: CGFloat(made.image.height) * k)
            .offset(x: made.origin.x * k, y: made.origin.y * k)
            .frame(width: w, height: h, alignment: .topLeading)
        } else { Color.clear }
      } else if motion.pixel > 0, let small = letterCells.pixelated(r.image, block: motion.pixel) {   // a mosaic: in blocks
        Image(decorative: small, scale: 1).interpolation(.none).resizable()
          .frame(width: CGFloat(small.width) * motion.pixel * k, height: CGFloat(small.height) * motion.pixel * k)
          .frame(width: w, height: h, alignment: .topLeading)
          .clipped()                                    // (its last blocks cut at the picture's edge, as the render's are)
      } else if let poses, let cut {
        ZStack(alignment: .topLeading) {
          // a label's shape stays whole, fading as its letters do on average; its words move letter by letter
          if let shape = cut.shape { Image(decorative: shape, scale: 1).resizable().opacity(mean) }
          LetterPieces(cut: cut, poses: poses, k: k, centre: CGPoint(x: words.midX, y: words.midY))
        }
      } else { Image(decorative: r.image, scale: 1).resizable() }
    }
      .frame(width: w, height: h)
      .modifier(TextTreatment(f: motion.fx == nil && lookFX == nil ? motion : .still, image: r.image, words: words, k: k))   // a named preset's tint, grey, shine, glow (an effect's: drawn with it)
      // a wipe or a type-on: the words shown so far (and nothing masked otherwise: letters may move past the picture)
      .modifier(ShownSoFar(rects: shown, left: wipedLeft, right: right, width: w, height: h))
      // the cursor over them, a yellow rounded box (the render draws the same)
      .overlay(alignment: .topLeading) {
        if let cursor {
          let c = cursor.0, box = cursor.1
          RoundedRectangle(cornerRadius: min(box.width, box.height) * k / 2)
            .fill(Color(red: TextCursor.colour.r, green: TextCursor.colour.g, blue: TextCursor.colour.b).opacity(c.opacity))
            .frame(width: box.width * k, height: box.height * k)
            .offset(x: box.minX * k, y: box.minY * k)
            .allowsHitTesting(false)
            .accessibilityElement().accessibilityIdentifier("timeline.textCursor")
            .accessibilityValue(String(format: "at %.2f, %.2f wide, %.2f high", c.at, c.w, c.h))
        }
      }
  }

  /// The colour a named preset tints or glows at `hue` (TextAnimations.tint); white for none (below 0).
  static func colour(_ hue: Double) -> Color {
    guard hue >= 0 else { return .white }
    let c = TextAnimations.tint(hue)
    return Color(red: c.r, green: c.g, blue: c.b)
  }

  /// Where a text turns and scales about: its words' middle, in its picture.
  private func anchor(_ words: CGRect, _ size: CGSize) -> UnitPoint {
    UnitPoint(x: words.midX / max(1, size.width), y: words.midY / max(1, size.height))
  }

  /// What VoiceOver (and the UI tests) hear about a text.
  private func describe(_ b: EditDocument.TextBlock) -> String {
    var parts = [b.font ?? Graphics.textFonts[0].name, b.look != nil ? "look" : b.style ?? "label"]
    if let c = b.color { parts.append(c) }
    if let a = b.align { parts.append(a) }
    if let e = b.edge { parts.append("edge " + e) }
    if let x = b.x { parts.append("moved \(Int(x.rounded()))") }
    if let r = b.rotate { parts.append("turned \(Int(r.rounded()))°") }
    if let l = b.look {
      if let c = l.outlineColor, l.outline != nil { parts.append("stroke " + c) }
      if let c = l.glowColor, l.glow != nil { parts.append("glow " + c + (l.glowStyle == Cover.Look.glowRays ? " rays" : "")) }
      if let n = l.shadows?.count, n > 0 { parts.append("\(n) shadows") }
      // every picture the look lays, on the letters or any outline or shadow
      let pictures = [l.texture].compactMap { $0 } + (l.outlines ?? []).compactMap(\.picture?.texture) + (l.innerShadows ?? []).compactMap(\.picture?.texture)
        + (l.shadows ?? []).flatMap { s in [s.picture?.texture].compactMap { $0 } + (s.outlines ?? []).compactMap(\.picture?.texture) }
      for t in Array(NSOrderedSet(array: pictures)) { if let t = t as? String { parts.append("texture " + t) } }
      if let n = l.innerShadows?.count, n > 0 { parts.append("\(n) inside") }
      if let c = l.box { parts.append("box " + c) }
      if let c = l.shadowColor, l.shadow != nil { parts.append("shadow " + c) }
      if let c = l.fill { parts.append("fill " + c) }
      if let fx = l.fx { parts.append("moving " + fx) }
    }
    if let o = b.opacity { parts.append("opacity \(Int((o * 100).rounded()))%") }
    if let bubble = b.bubble { parts.append("bubble " + bubble + (b.bubbleFlip == true ? " mirrored" : "")) }
    if let m = b.enter, m != .off { parts.append("in " + m.kind + (m.dur.map { String(format: " %.1fs", $0) } ?? "")) }
    if let m = b.exit, m != .off { parts.append("out " + m.kind + (m.dur.map { String(format: " %.1fs", $0) } ?? "")) }
    if let m = b.loop { parts.append("loop " + m.kind) }
    if let t = b.typography {
      if t.bold == true { parts.append("bold") }
      if t.italic == true { parts.append("italic") }
      if t.underline == true { parts.append("underlined") }
      if let v = t.spacing { parts.append("letter spacing \(Int(v))") }
      if let v = t.lineSpacing { parts.append("line spacing \(Int(v))") }
      if let v = t.curve { parts.append("curved \(Int(v))°") }
      // each styled word: its letters and what's its own
      for r in t.runs ?? [] where b.lines.indices.contains(r.line) {
        let chars = Array(b.lines[r.line]), word = String(chars[min(r.from, chars.count)..<min(r.to, chars.count)])
        var own = [r.color, r.scale.map { "size \(Int(($0 * 100).rounded()))%" }].compactMap { $0 }
        if r.bold == true { own.append("bold") }
        if r.italic == true { own.append("italic") }
        if r.underline == true { own.append("underlined") }
        if let f = r.font { own.append("in \(f)") }
        parts.append("\u{201C}\(word)\u{201D} " + own.joined(separator: " "))
      }
    }
    return parts.joined(separator: ", ")
  }

  /// Where a text is grabbed and its box: round its words, at least big enough that the corners sit clear of a small text.
  static func grab(_ words: CGRect, k: CGFloat) -> CGSize {
    CGSize(width: max(64, words.width * k), height: max(44, words.height * k))
  }

  private struct WordsShape: Shape {
    let rect: CGRect
    func path(in r: CGRect) -> Path { Path(rect) }
  }

  /// The box round the text being worked on (none while playing, or when the playhead's off it). A fresh placeholder has
  /// only ✕ and the turn corner; with its words gone while typing, the corners fold to a tight 2 by 2.
  @ViewBuilder private func selectedBox(k: CGFloat, canvas: CGSize) -> some View {
    let drafting = model.textDraft != nil
    let hidden = !drafting && (model.selectedText.map { model.isRowHidden(.text, row: model.clampedRow(.text, index: $0)) } ?? false)
    let locked = !drafting && (model.selectedText.map { model.isRowLocked(.text, row: model.clampedRow(.text, index: $0)) } ?? false)
    if !hidden, let id = drafting ? TimelineEditorModel.draftID : model.selectedText.map(String.init), let place = model.layerPlace(id), !model.playing,
       drafting || model.selectedText.map({ model.cut.texts[$0].from <= model.time && model.time < model.cut.texts[$0].to }) == true {
      let empty = panelOpen && model.textEmptied, fresh = drafting && empty
      let size = (empty && typing) ? CGSize(width: 14, height: 14) : Self.grab(wordsBounds(id), k: k)
      LayerBox(editor: model, id: id, center: CGPoint(x: place.x * canvas.width, y: place.y * canvas.height), turn: place.rotate, size: size,
               canvas: canvas, idPrefix: "timeline.textBox.",
               topLeft: LayerBox.Corner(icon: "xmark", label: "Delete", id: "delete") { if drafting { discardDraft() } else { model.deleteText() } },
               topRight: fresh ? nil : LayerBox.Corner(icon: "pencil", label: "Edit", id: "edit", action: edit),
               bottomLeft: fresh ? nil : LayerBox.Corner(icon: "plus.square.on.square", label: "Duplicate", id: "duplicate", action: copy),
               outline: !(empty && typing), buttons: !locked)
    }
  }

  /// The words of the text with this id (its placeholder's when it has none), in frame px.
  private func wordsBounds(_ id: String) -> CGRect {
    guard let b = model.textBlock(id, placeholder: Self.placeholder) else { return .zero }
    return Graphics.textBounds(b, frameW: Int(model.frameSize.width))
  }

  /// The cyan guides at the frame's middle while it's on them, and the turn in whole degrees.
  @ViewBuilder private func guides(canvas: CGSize) -> some View {
    if model.textGuides.v {
      Rectangle().fill(Color.cyan).frame(width: 1, height: canvas.height).position(x: canvas.width / 2, y: canvas.height / 2)
        .allowsHitTesting(false).accessibilityIdentifier("timeline.textGuide.v")
    }
    if model.textGuides.h {
      Rectangle().fill(Color.cyan).frame(width: canvas.width, height: 1).position(x: canvas.width / 2, y: canvas.height / 2)
        .allowsHitTesting(false).accessibilityIdentifier("timeline.textGuide.h")
    }
    if let turn = model.textTurn {
      Text("\(turn)°").font(.footnote.weight(.semibold).monospacedDigit()).foregroundStyle(.white)
        .padding(.horizontal, 8).padding(.vertical, 3).background(.black.opacity(0.55), in: Capsule())
        .position(x: canvas.width / 2, y: 16)
        .allowsHitTesting(false)
        .accessibilityIdentifier("timeline.textTurn")
    }
  }

  private func reach(_ f: TextFrame, _ b: EditDocument.TextBlock) -> Double {
    Graphics.effectReach(f, size: b.size, scale: 1, lookEffect: b.look?.fx.map { TextAnimationEffects.lookEffects.contains($0) } ?? false)
  }

  /// `f` with no effect or mosaic (drawn in a picture's own pixels).
  private static func withoutPictureEffects(_ f: TextFrame) -> TextFrame { var m = f; m.fx = nil; m.pixel = 0; return m }

  /// A text past Graphics.wholeUpTo: only the part of it on the frame, where its place, turn and scale put it at this
  /// moment (Graphics.textWindow), drawn as the render draws it; not kept (it changes as it moves).
  private func onScreenPart(_ b: EditDocument.TextBlock, motion: TextFrame, step: Int) -> TextPictures.Shown? {
    let frameW = Int(model.frameSize.width), words = Graphics.textBounds(b, frameW: frameW)
    let window = Graphics.textWindow(frame: CGRect(origin: .zero, size: model.frameSize), centre: CGPoint(x: words.midX, y: words.midY),
                                     dx: (b.x ?? 0) + motion.dx, dy: motion.dy, turn: (b.rotate ?? 0) + motion.rotate,
                                     scaleX: motion.scale * motion.squashX, scaleY: motion.scale)
      // (with room for what's drawn over the picture afterwards: a blur, a glow, an effect)
      .insetBy(dx: -reach(motion, b), dy: -reach(motion, b))
    guard let made = Graphics.textBlock(b, frameW: frameW, step: step, window: window) else { return nil }
    return TextPictures.Shown(image: made.image, origin: made.origin, scale: 1 / made.scale)
  }

  /// The block drawn at the edit's size (kept while its words, size, look and font file stay the same:
  /// Graphics.textPictureKey), and its top-left in the frame (Graphics.textBlock leaves 40 px round it for the blur).
  /// `step`: a moving look's step (Cover.Look.move), each kept apart. Kept by the editor's model (TextPictures), which
  /// draws the texts' pictures ahead off the main thread: one that's there is used, one that isn't is drawn here.
  private func raster(_ b: EditDocument.TextBlock, id: String, step: Int = 0, sized: Bool = false) -> TextPictures.Shown? {
    model.textPictures.picture(b, id: id, step: step, frameW: Int(model.frameSize.width),
                               live: Set(model.cut.texts.indices.map(String.init)).union([TimelineEditorModel.draftID]), sized: sized)
  }
}

/// The texts' pictures as the preview shows them (Graphics.textBlock: the render's own drawing), kept for the editor:
/// one per text and step of a moving look, with what it was drawn for, so a pinch through many sizes keeps only the
/// last. A rich look takes a tenth of a second and more to draw on a phone (an outline grown round every letter,
/// shadows, a glow), and drawn where it's first needed, in the middle of the screen being worked out, that held the
/// whole editor still each time a text came into view. So `drawAhead` draws them on another thread as the editor opens
/// and after the texts change, and the preview finds them made. Nothing about a picture changes: the same call draws
/// it, and one that isn't ready when it's needed is still drawn on the spot.
///
/// **A text whose size moves** (size keyframes: each size is a new picture, 40 to 60 ms each on a phone for a rich
/// look, on every frame it plays or is scrubbed across). The nearest that keeps the editor fluid: the sizes it passes
/// through are drawn ahead off the main thread, a few percent apart (`sizes`: at most 25 for a text, `Ladder`), and
/// each frame shows the nearest of them at or above its size, scaled down to exactly its size (placed by its words,
/// Graphics.textBounds, so it sits and measures as the exact picture would). Scaled down by under 6% it stays sharp;
/// the outline's and shadow's pixels are those of a size up to 6% larger. When the size comes to rest, its exact
/// picture is drawn off the main thread and replaces it (`landed`). Only a text drawn whole: one with an effect, a
/// mosaic or letters moving on their own is drawn exactly.
@MainActor @Observable final class TextPictures {
  /// A picture to show: drawn at `scale` times the text's own size shown at 1/scale (`scale` 1: drawn at its size).
  struct Shown {
    let image: CGImage
    /// Its top-left in the frame, px, as shown.
    let origin: CGPoint
    /// Shown at this many times its pixels (under 1 for a larger size's picture shrunk to this one).
    var scale: CGFloat = 1
  }
  /// (with the frame's width it was drawn for: Auto reframe can change the width and leave a text's key as it was)
  @ObservationIgnored private var kept: [String: (key: String, frameW: Int, image: CGImage, origin: CGPoint)] = [:]
  @ObservationIgnored private var keptUsed: [String: Int] = [:]
  private static let maxKeptPictures = 48
  /// Pictures being drawn ahead: slot and key.
  @ObservationIgnored private var drawing: Set<String> = []
  @ObservationIgnored private var ahead: Task<Void, Never>?
  /// Goes up when a text's exact picture, drawn off the main thread after its size came to rest, is kept: the preview
  /// reads it, so it shows it.
  private(set) var landed = 0

  /// A text's pictures at the sizes it passes through, by its slot: each with what it was drawn for (its key but for the
  /// size: `sizeless`), its size, and its words in the picture (px from its top-left).
  struct Rung { let sizeless: String; let size: Double; let frameW: Int; let image: CGImage; let origin: CGPoint; let words: CGRect }
  @ObservationIgnored private var sizes: [String: [Rung]] = [:]
  /// When each slot's sizes were last used, to let the oldest go past `sizeBudget`.
  @ObservationIgnored private var used: [String: Int] = [:]
  @ObservationIgnored private var tick = 0
  /// Pixels the sizes may keep in all (about 96 MB), the least lately used text's going first.
  static let sizeBudget = 24_000_000
  /// The exact picture waited for while a size rests, by slot.
  @ObservationIgnored private var exact: [String: Task<Void, Never>] = [:]
  /// The most sizes kept for one text (a run of main-thread draws adds one each).
  private static let sizesEach = 32

  private static func slot(_ id: String, _ step: Int) -> String { step == 0 ? id : "\(id)|\(step)" }
  /// The key of `b` with no size in it: what the pictures of one text at different sizes share.
  static func sizeless(_ b: EditDocument.TextBlock) -> String { var c = b; c.size = 0; return Graphics.textPictureKey(c) }

  /// Cancels background text rasterization tasks and drops all cached text bitmaps when closing an editor.
  func clear() {
    ahead?.cancel()
    ahead = nil
    for t in exact.values { t.cancel() }
    exact.removeAll()
    kept.removeAll()
    keptUsed.removeAll()
    sizes.removeAll()
    used.removeAll()
    drawing.removeAll()
    overBudget.removeAll()
  }

  /// The picture of `b` (text `id`, its look's `step`) and its top-left in the frame. `sized`: it may be shown from a
  /// picture of it at a size a little above its own (the header).
  func picture(_ b: EditDocument.TextBlock, id: String, step: Int, frameW: Int, live: Set<String>, sized: Bool = false) -> Shown? {
    let key = Graphics.textPictureKey(b), slot = Self.slot(id, step)
    if let r = kept[slot], r.key == key, r.frameW == frameW {
      tick += 1
      keptUsed[slot] = tick
      return Shown(image: r.image, origin: CGPoint(x: r.origin.x, y: b.top + r.origin.y))
    }
    if sized, step == 0, let shown = fromSizes(b, slot: slot, key: key, frameW: frameW) { return shown }
    guard let made = Graphics.textBlock(b, frameW: frameW, step: step) else { return nil }
    kept = kept.filter { live.contains(String($0.key.prefix { $0 != "|" })) }                       // texts gone: their pictures too
    keptUsed = keptUsed.filter { kept[$0.key] != nil }
    while kept.count >= Self.maxKeptPictures && kept[slot] == nil,
          let victim = kept.keys.min(by: { (keptUsed[$0] ?? 0) < (keptUsed[$1] ?? 0) }) {
      kept.removeValue(forKey: victim)
      keptUsed.removeValue(forKey: victim)
    }
    sizes = sizes.filter { live.contains(String($0.key.prefix { $0 != "|" })) }
    kept[slot] = (key, frameW, made.image, CGPoint(x: made.origin.x, y: made.origin.y - b.top))
    tick += 1
    keptUsed[slot] = tick
    // (a text whose size moves: one more size to show from; not one drawn as nothing, which stands in for no other)
    if sized, step == 0, sizes[slot] != nil, b.size >= Graphics.smallestDrawnText {
      let words = Graphics.textBounds(b, frameW: frameW).offsetBy(dx: -made.origin.x, dy: -made.origin.y)
      add(Rung(sizeless: Self.sizeless(b), size: b.size, frameW: frameW, image: made.image, origin: CGPoint(x: made.origin.x, y: made.origin.y - b.top), words: words), to: slot)
    }
    return Shown(image: made.image, origin: made.origin)
  }

  /// `b` shown from the nearest of its sizes at or above its own (below only within 10%, before the larger are drawn),
  /// shrunk to its words' size and put where its words are; its exact picture asked for once its size rests. Nil when
  /// none fits: a size with its lines laid out otherwise (a word wrapped at a larger size) never stands in.
  private func fromSizes(_ b: EditDocument.TextBlock, slot: String, key: String, frameW: Int) -> Shown? {
    guard let list = sizes[slot], !list.isEmpty else { return nil }
    let sizeless = Self.sizeless(b)
    let fitting = list.filter { $0.sizeless == sizeless && $0.frameW == frameW && $0.words.width > 0 && $0.words.height > 0 }
    guard !fitting.isEmpty else { return nil }
    let want = Graphics.textBounds(b, frameW: frameW)
    guard want.width > 0, want.height > 0 else { return nil }
    let shape = want.width / want.height
    // (and never one cut off at the frame's edge: a text wider than the frame, shrunk, would show the cut inside it)
    let alike = fitting.filter { abs($0.words.width / $0.words.height - shape) < shape * 0.03
      && $0.words.minX >= -0.5 && $0.words.maxX <= CGFloat($0.image.width) + 0.5 }
    guard let rung = alike.filter({ $0.size >= b.size - 1e-6 }).min(by: { $0.size < $1.size })
            ?? alike.filter({ $0.size >= b.size / 1.1 }).max(by: { $0.size < $1.size }) else { return nil }
    tick += 1; used[slot] = tick
    let k = want.width / rung.words.width
    awaitExact(b, slot: slot, key: key, frameW: frameW)
    return Shown(image: rung.image, origin: CGPoint(x: want.minX - rung.words.minX * k, y: want.minY - rung.words.minY * k), scale: k)
  }

  /// Once the size has rested a moment (no other picture asked for meanwhile: a play or a scrub asks every frame), the
  /// exact picture drawn off the main thread and kept, and the preview told.
  private func awaitExact(_ b: EditDocument.TextBlock, slot: String, key: String, frameW: Int) {
    exact[slot]?.cancel()
    let before = kept[slot]?.key
    exact[slot] = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(150))
      guard !Task.isCancelled else { return }
      let made = await Task.detached(priority: .userInitiated) { Graphics.textBlock(b, frameW: frameW).map { Drawn(image: $0.image, origin: $0.origin) } }.value
      guard !Task.isCancelled, let self, let made else { return }
      // (not over a picture kept meanwhile, perhaps of the text as it has become: its look or words changed)
      guard self.kept[slot]?.key == before else { return }
      self.kept[slot] = (key, frameW, made.image, CGPoint(x: made.origin.x, y: made.origin.y - b.top))
      self.landed += 1
    }
  }

  /// A size kept for `slot` (one already there at that size and key replaced), the slots least lately used let go past
  /// the budget.
  private func add(_ r: Rung, to slot: String) {
    var list = (sizes[slot] ?? []).filter { $0.sizeless == r.sizeless && $0.frameW == r.frameW && abs($0.size - r.size) > 1e-6 }
    list.append(r)
    // (past the most for one text, the sizes farthest from the newest go)
    if list.count > Self.sizesEach { list = Array(list.sorted { abs(log($0.size / r.size)) < abs(log($1.size / r.size)) }.prefix(Self.sizesEach)) }
    sizes[slot] = list
    tick += 1; used[slot] = tick
    var total = sizes.values.joined().reduce(0) { $0 + $1.image.width * $1.image.height }
    for old in sizes.keys.sorted(by: { (used[$0] ?? 0) < (used[$1] ?? 0) }) where total > Self.sizeBudget && old != slot {
      total -= sizes[old]!.reduce(0) { $0 + $1.image.width * $1.image.height }
      sizes[old] = []; used[old] = nil              // (emptied, not forgotten: it fills again as it's drawn)
    }
    // still over with this text's sizes alone (a big text of many lines in a wide edit): its own farthest from the newest
    // go, the newest always kept
    if total > Self.sizeBudget, var own = sizes[slot] {
      own.sort { abs(log($0.size / r.size)) < abs(log($1.size / r.size)) }
      while own.count > 1, total > Self.sizeBudget, let far = own.popLast() { total -= far.image.width * far.image.height }
      sizes[slot] = own
      overBudget[slot] = (r.sizeless, r.frameW)
    }
  }
  /// Texts whose own sizes went past the budget: no more of them are drawn ahead (they'd push out the ones kept, pass
  /// after pass); main-thread draws still join.
  /// (with the look and frame width it went over for: the text edited to another look, or the frame's width changed, starts
  /// again, whatever was kept meanwhile)
  @ObservationIgnored private var overBudget: [String: (sizeless: String, frameW: Int)] = [:]
  /// Sizes drawn ahead so far (for tests).
  @ObservationIgnored private(set) var sizesDrawn = 0
  /// The pixels all the texts' sizes keep, and the last drawing ahead finished (for tests).
  var sizePixels: Int { sizes.values.joined().reduce(0) { $0 + $1.image.width * $1.image.height } }
  func drawnAhead() async { await ahead?.value }
  /// Whether `slot`'s sizes alone fill the budget: drawing more of them ahead would only push its own out.
  private func full(_ slot: String) -> Bool {
    (sizes[slot] ?? []).reduce(0) { $0 + $1.image.width * $1.image.height } >= Self.sizeBudget * 9 / 10
  }

  /// The sizes a text passes through (its shown block at each moment of its span, Ladder), to draw ahead.
  enum Ladder {
    /// From the smallest size to the largest, each 6% above the one before (wider when that would be more than 25),
    /// the largest last; empty when the size doesn't move by more than 1%.
    static func sizes(_ shown: [Double]) -> [Double] {
      // (from the smallest size drawn at all: a text keyframed down to nothing is drawn as nothing there)
      guard let least = shown.min(), let hi = shown.max() else { return [] }
      let lo = max(least, 1)
      guard hi > lo * 1.01 else { return [] }
      let ratio = max(1.06, pow(hi / lo, 1.0 / 24))
      var out: [Double] = [], s = lo
      while s < hi - 1e-9 { out.append(s); s *= ratio }
      out.append(hi)
      return out
    }
  }

  /// Draws the pictures of `texts` that aren't kept yet, off the main thread, one after another: each text as it first
  /// shows, and each step of a moving look; then, for a text whose size moves (`ladders`: its block at each size it
  /// passes through, smallest first), each of those sizes. A little after the last call (a drag changes the texts many
  /// times a second), and only what's still missing then.
  func drawAhead(_ texts: @escaping @MainActor () -> [(id: String, block: EditDocument.TextBlock)],
                 ladders: @escaping @MainActor () -> [(id: String, blocks: [EditDocument.TextBlock])] = { [] }, frameW: Int) {
    ahead?.cancel()
    ahead = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(250))
      guard !Task.isCancelled, let self else { return }
      // (not a text past Graphics.wholeUpTo: the preview draws only the part of it on screen, as it is at each moment)
      for (id, b) in texts() where b.size <= Graphics.wholeUpTo {
        let key = Graphics.textPictureKey(b)
        for step in 0..<(b.look == nil ? 1 : b.resolvedLook.stepCount) {
          guard !Task.isCancelled else { return }
          let slot = Self.slot(id, step)
          let mark = "\(slot)\n\(key)\n\(frameW)"
          guard !(self.kept[slot]?.key == key && self.kept[slot]?.frameW == frameW), self.drawing.insert(mark).inserted else { continue }
          let made = await Task.detached(priority: .utility) { Graphics.textBlock(b, frameW: frameW, step: step).map { Drawn(image: $0.image, origin: $0.origin) } }.value
          self.drawing.remove(mark)
          // Kept unless one was drawn meanwhile where it was needed (for this key and width it's the same picture, for
          // another perhaps the newer). A run overtaken by a newer one (a drag) still keeps its picture in an empty
          // slot: the newer run skipped that slot while this one was drawing it, and a read checks key and width.
          guard let made, !(self.kept[slot]?.key == key && self.kept[slot]?.frameW == frameW),
                !Task.isCancelled || self.kept[slot] == nil else { continue }
          self.kept[slot] = (key, frameW, made.image, CGPoint(x: made.origin.x, y: made.origin.y - b.top))
        }
      }
      // the sizes of the texts whose size moves (a moving look's steps aren't laddered: it's drawn exactly)
      for (id, blocks) in ladders() {
        guard let first = blocks.first, first.look == nil || first.resolvedLook.stepCount <= 1 else { continue }
        let sizeless = Self.sizeless(first), wanted = blocks.map(\.size)
        // (sizes it no longer passes through, after its keyframes changed, or of another look or width, go)
        let had = self.sizes[id] ?? []
        self.sizes[id] = had.filter { r in r.sizeless == sizeless && r.frameW == frameW && wanted.contains { abs($0 - r.size) < 1e-6 } }
        // another look or width, or other sizes to pass through (its keyframes changed): a new start
        if let o = self.overBudget[id], o.sizeless != sizeless || o.frameW != frameW || self.sizes[id]?.count != had.count { self.overBudget[id] = nil }
        for b in blocks where b.size <= Graphics.wholeUpTo {
          guard !Task.isCancelled else { return }
          guard self.overBudget[id] == nil, !self.full(id) else { break }     // (its sizes fill the budget already)
          guard self.sizes[id]?.contains(where: { abs($0.size - b.size) < 1e-6 }) != true else { continue }
          let made = await Task.detached(priority: .utility) { () -> (Drawn, CGRect)? in
            guard let r = Graphics.textBlock(b, frameW: frameW) else { return nil }
            return (Drawn(image: r.image, origin: r.origin), Graphics.textBounds(b, frameW: frameW).offsetBy(dx: -r.origin.x, dy: -r.origin.y))
          }.value
          guard let made, self.sizes[id] != nil else { continue }
          let (d, words) = made
          self.add(Rung(sizeless: sizeless, size: b.size, frameW: frameW, image: d.image, origin: CGPoint(x: d.origin.x, y: d.origin.y - b.top), words: words), to: id)
          self.sizesDrawn += 1
        }
      }
    }
  }
  private struct Drawn: @unchecked Sendable { let image: CGImage; let origin: CGPoint }
}

/// A text's picture cut into its letters (Graphics.letterCells), kept per text with what it was cut for: the cells, each
/// letter's piece and the letter alone as pictures, and for a label its shape and words drawn apart (Graphics.TextPart),
/// the words then what's cut. A class: filling it while drawing doesn't redraw the view.
@MainActor final class LetterCellCache {
  struct Cut {
    let cells: [Graphics.LetterCell]
    /// Each letter's piece of the picture, and the letter alone (what's shown in another's place for a scramble).
    let pieces: [CGImage?], glyphs: [CGImage?]
    /// A label's shape, drawn whole under its letters, and its words alone.
    let shape: CGImage?
    var wordsAlone: CGImage? = nil
  }
  private var kept: [String: (key: String, image: CGImage, cut: Cut?)] = [:]
  private var blocks: (image: CGImage, block: Double, small: CGImage?)?
  /// A picture in blocks (Graphics.pixelated), the last one kept: a Digital mosaic steps through a few sizes.
  func pixelated(_ image: CGImage, block: Double) -> CGImage? {
    if let b = blocks, b.image === image, b.block == block { return b.small }
    let small = Graphics.pixelated(image, block: block)
    blocks = (image, block, small)
    return small
  }
  func cut(_ b: EditDocument.TextBlock, id: String, raster r: (image: CGImage, origin: CGPoint), frameW: Int) -> Cut? {
    let key = "\(b.lines)|\(b.size)|\(b.font ?? "")|\(b.color ?? "")|\(b.style ?? "")|\(b.align ?? "")|\(b.edge ?? "")|\(String(describing: b.look))|\(b.bubble ?? "")|\(String(describing: b.typography))|\(frameW)"
    if let k = kept[id], k.key == key, k.image === r.image { return k.cut }
    let made: Cut? = Graphics.letterCells(b, frameW: frameW, origin: r.origin, size: CGSize(width: r.image.width, height: r.image.height)).map { cells in
      let parts = Graphics.labelled(b) ? (Graphics.textBlock(b, frameW: frameW, part: .shape), Graphics.textBlock(b, frameW: frameW, part: .words)) : (nil, nil)
      let words = parts.1?.image ?? r.image
      return Cut(cells: cells, pieces: cells.map { words.cropping(to: $0.piece) }, glyphs: cells.map { words.cropping(to: $0.glyph.integral) },
                 shape: parts.1 == nil ? nil : parts.0?.image, wordsAlone: parts.0 == nil ? nil : parts.1?.image)
    }
    kept[id] = (key, r.image, made)
    return made
  }
}

/// A text's letters each moved by its pose (TextAnimations' letter-by-letter moves), as the render draws them: each
/// letter's piece of the picture turned and grown about the letter's middle, moved, tinted and faded; another letter
/// shown in its place for a scramble. `k`: preview points per picture pixel.
private struct LetterPieces: View {
  let cut: LetterCellCache.Cut, poses: [LetterPose], k: CGFloat
  /// The middle of the words in the picture (px, y down), where a gathered pose (Donut's ring) moves from.
  var centre: CGPoint? = nil

  var body: some View {
    let order = poses.contains(where: { $0.gather > 0 })
      ? (0..<min(cut.cells.count, poses.count)).sorted { poses[$0].scale < poses[$1].scale }
      : Array(0..<min(cut.cells.count, poses.count))
    ZStack(alignment: .topLeading) {
      ForEach(order, id: \.self) { j in
        let cell = cut.cells[j], pose = poses[j]
        let stand = pose.shows.flatMap { cut.cells.indices.contains($0) ? $0 : nil }
        let source = stand.map { cut.cells[$0].glyph.integral } ?? cell.piece
        if pose.opacity > 0.001, let crop = stand.map({ cut.glyphs[$0] }) ?? cut.pieces[j] {
          let place = stand == nil ? source : CGRect(x: cell.glyph.midX - source.width / 2, y: cell.glyph.midY - source.height / 2, width: source.width, height: source.height)
          let mid = UnitPoint(x: (cell.glyph.midX - place.minX) / max(1, place.width), y: (cell.glyph.midY - place.minY) / max(1, place.height))
          Image(decorative: crop, scale: 1).resizable()
            .frame(width: place.width * k, height: place.height * k)
            .modifier(Tinted(hue: pose.tint))
            .scaleEffect(x: pose.scale * pose.squash, y: pose.scale, anchor: mid)
            .rotationEffect(.degrees(pose.rotate), anchor: mid)
            .opacity(pose.opacity)
            .offset(x: (place.minX + shift(cell, pose).x) * k, y: (place.minY + shift(cell, pose).y) * k)
        }
      }
    }
  }

  /// How far a letter is moved (picture px): its pose's move, from the words' middle (or part way there) for a gathered one.
  private func shift(_ cell: Graphics.LetterCell, _ pose: LetterPose) -> CGPoint {
    let mid = CGPoint(x: cell.glyph.midX, y: cell.glyph.midY), toward = centre ?? mid
    let from = CGPoint(x: mid.x + (toward.x - mid.x) * pose.gather, y: mid.y + (toward.y - mid.y) * pose.gather)
    return CGPoint(x: from.x - cell.glyph.midX + pose.dx, y: from.y - cell.glyph.midY + pose.dy)
  }
}

/// A named preset's tint, grey, shine and glow on a text's picture (TextFrame), as Renderer.treated draws them; nothing
/// at all for a text without one.
private struct TextTreatment: ViewModifier {
  let f: TextFrame, image: CGImage, words: CGRect, k: CGFloat
  func body(content: Content) -> some View {
    if f.treated {
      let glow = TimelineTexts.colour(f.glowHue ?? f.tint ?? -1)
      content
        .colorMultiply(f.tint.map(TimelineTexts.colour) ?? .white)
        .saturation(1 - f.grey)
        .overlay {
          if let at = f.shine {
            let shown = Image(decorative: image, scale: 1).resizable()
            // (the lit letters' glow spreads past them, as the render's halo does)
            ShineBand(at: at, words: words, k: k).mask { shown }.blur(radius: words.height * 0.08 * k)
            ShineBand(at: at, words: words, k: k).mask { shown }
          }
        }
        .shadow(color: f.glow > 0 ? glow : .clear, radius: f.glow * k / 2)
        .shadow(color: f.glow > 0 ? glow : .clear, radius: f.glow * k / 2)
    } else {
      content
    }
  }
}

/// Shine's band (TextFrame.shine) over a text's picture, as Renderer.shineBand draws it: white in its middle `at` of the
/// way across the words (picture px, y down), fading to nothing an eighth of their width either side, leaning 20°.
private struct ShineBand: View {
  let at: Double, words: CGRect, k: CGFloat
  var body: some View {
    let half = max(8, words.width * 0.12) * k
    LinearGradient(stops: [.init(color: .white.opacity(0), location: 0), .init(color: .white.opacity(0.9), location: 0.5), .init(color: .white.opacity(0), location: 1)],
                   startPoint: .leading, endPoint: .trailing)
      .frame(width: half * 2, height: words.height * k * 3)
      .rotationEffect(.degrees(20))
      .position(x: (words.minX + words.width * at) * k, y: words.midY * k)
  }
}

/// A letter times a bright colour at `hue` (TextAnimations.tint), as the render tints it; as it is with none.
private struct Tinted: ViewModifier {
  let hue: Double?
  func body(content: Content) -> some View {
    if let hue {
      let c = TextAnimations.tint(hue)
      content.colorMultiply(Color(red: c.r, green: c.g, blue: c.b))
    } else { content }
  }
}

/// A type-on's or a wipe's words so far (`rects`, or everything left of `right`, in preview points), tall enough to keep
/// letters that have moved above or below the picture; nothing masked when it's neither.
private struct ShownSoFar: ViewModifier {
  let rects: [CGRect]?, left: CGFloat?, right: CGFloat?, width: CGFloat, height: CGFloat
  func body(content: Content) -> some View {
    if let rects {
      content.mask(alignment: .topLeading) { Path { p in for q in rects { p.addRect(q) } } }
    } else if let left {
      content.mask(alignment: .leading) {
        Rectangle().frame(width: max(0, width - left), height: height * 9).offset(x: left)
      }
    } else if let right {
      content.mask(alignment: .leading) { Rectangle().frame(width: max(0, right), height: height * 9) }
    } else { content }
  }
}

/// Text › Font: a search, the groups, and each font as its name drawn in it, three across. Ours are the bundled
/// ones; the others are the Google fonts the app downloads (FontDownloads), drawn once their files are here, a tap
/// fetching one that isn't yet (the arrow) before it's picked. Each pick is one undo step.
struct TextFontGrid: View {
  let model: TimelineEditorModel
  let current: String
  @State private var query = ""
  @State private var group = "Trending"
  @State private var fetching: String?
  @State private var failed: Set<String> = []
  /// The groups: ours, then the Google fonts by their kind (google-fonts.json's).
  static let groups: [(String, Set<String>)] = [("Trending", []), ("Ours", []), ("Sans", ["sans", "humanist"]), ("Headline", ["headline"]), ("Script", ["script"]),
                                                ("Serif", ["serif", "serif-display", "slab", "classic"]), ("Mono", ["mono"]), ("Decorative", ["decorative"])]
  @MainActor private static var faces: [String: Font] = [:]
  @State private var searching = false
  /// The fonts kept in Favorites, on this device.
  @AppStorage("timelineTextFontFavorites") private var favoriteNames = ""
  private var favorites: [String] { favoriteNames.split(separator: "\n").map(String.init) }
  private func toggleFavorite(_ name: String) {
    var f = favorites
    if let i = f.firstIndex(of: name) { f.remove(at: i) } else { f.append(name) }
    favoriteNames = f.joined(separator: "\n")
  }
  private static let favoritesGroup = "Favorites"
  /// My fonts, font files of the person's own: its name last in the row while it's empty, first once it holds a font.
  private static let mineGroup = "My fonts"
  private var myFonts: MyFonts { MyFonts.shared }
  private var shownGroups: [String] {
    let rest = Self.groups.map(\.0)
    return myFonts.fonts.isEmpty ? rest + [Self.mineGroup] : [Self.mineGroup] + rest
  }
  @State private var addingFont = false
  @State private var fontProblem: String?
  @State private var removing: MyFonts.Font?
  /// The first time a font of their own is added, how to remove one.
  @AppStorage("myFonts.toldHowToRemove") private var toldHowToRemove = false

  /// The fonts offered: the Google list and the runtime's families, minus other companies' by name.
  private var all: [(name: String, kind: String)] {
    let google = (FontDownloads.catalog?.families ?? []).map { (name: $0.name, kind: $0.category) }
    let runtime = RuntimeFonts.table.map { (name: $0.key, kind: $0.value.kind) }
    let names = Set(runtime.map(\.name))
    return (runtime + google.filter { !names.contains($0.name) }).filter { !CoverFonts.hidden.contains($0.name) }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
  }

  private var names: [String] {
    let ours = Graphics.textFonts.map(\.name), all = self.all
    let q = query.trimmingCharacters(in: .whitespaces)
    // (theirs found by the name on their tile, and kept in Favorites like any other)
    if searching { return q.isEmpty ? [] : myFonts.fonts.filter { $0.title.localizedCaseInsensitiveContains(q) || $0.name.localizedCaseInsensitiveContains(q) }.map(\.name)
      + (ours + all.map(\.name)).filter { $0.localizedCaseInsensitiveContains(q) } }
    if group == Self.favoritesGroup { return favorites.filter { n in ours.contains(n) || all.contains { $0.name == n } || CoverFonts.bundled[n] != nil || myFonts.has(n) } }
    if group == "Trending" { return CoverFonts.trending }
    if group == Self.mineGroup { return myFonts.fonts.map(\.name) }
    guard let kinds = Self.groups.first(where: { $0.0 == group })?.1, !kinds.isEmpty else { return ours }
    return all.filter { kinds.contains($0.kind) }.map(\.name)
  }

  var body: some View {
    VStack(spacing: 8) {
      // (with words picked, only theirs: said as Styles says it, with the way back to the whole text)
      if let words = model.wordRange { TextStylingWordsLine(model: model, t: model.panelText, words: words) }
      if searching {
        HStack(spacing: 10) {
          HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 13)).foregroundStyle(VA.dim)
            TextField("Search fonts", text: $query).font(.footnote).foregroundStyle(VA.text)
              .textInputAutocapitalization(.never).autocorrectionDisabled()
              .accessibilityIdentifier("timeline.textFontSearch")
          }
          .padding(.horizontal, 10).frame(minHeight: 32).background(VA.bg, in: Capsule())
          Button("Cancel") { searching = false; query = "" }.font(.footnote).foregroundStyle(VA.text)
            .accessibilityIdentifier("timeline.textFontSearchCancel")
        }
        .padding(.horizontal, 12)
      } else {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 14) {
            Button { searching = true } label: { Image(systemName: "magnifyingglass").frame(minWidth: 26, minHeight: 32) }
              .buttonStyle(.plain).foregroundStyle(VA.text)
              .accessibilityLabel("Search fonts")
              .accessibilityIdentifier("timeline.textFontSearchOpen")
            Button { group = Self.favoritesGroup } label: {
              Image(systemName: group == Self.favoritesGroup ? "bookmark.fill" : "bookmark").frame(minWidth: 26, minHeight: 32)
            }
            .buttonStyle(.plain).foregroundStyle(group == Self.favoritesGroup ? VA.gold : VA.text)
            .accessibilityLabel("Favorites")
            .accessibilityAddTraits(group == Self.favoritesGroup ? .isSelected : [])
            .accessibilityIdentifier("timeline.textFontFavorites")
            ForEach(shownGroups, id: \.self) { g in
              let on = group == g
              Button { group = g } label: {
                Text(g).font(.footnote.weight(.semibold)).foregroundStyle(on ? VA.text : VA.dim).frame(minHeight: 32)
              }
              .buttonStyle(.plain)
              .accessibilityAddTraits(on ? .isSelected : [])
              .accessibilityIdentifier("timeline.textFontGroup.\(g.replacingOccurrences(of: " ", with: ""))")
            }
          }
          .padding(.horizontal, 12)
        }
      }
      ScrollView {
        VStack(spacing: 0) {                                // (the grid, then the line under it: a column, not on top)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
          if !searching, group == Self.mineGroup { addTile }
          ForEach(names, id: \.self) { name in
            tile(name).contextMenu {
              Button(favorites.contains(name) ? "Remove from Favorites" : "Add to Favorites") { toggleFavorite(name) }
              if let mine = myFonts.fonts.first(where: { $0.name == name }) {
                Button("Remove font", role: .destructive) { removing = mine }
              }
            }
          }
        }
        .padding(.horizontal, 12).padding(.bottom, 10)
        if !searching, group == Self.mineGroup {
          // (the licence is theirs: said once, where the file is picked)
          Text("Use fonts you have the right to use. Your fonts are kept on this Mac for every project.")
            .font(.caption).foregroundStyle(VA.dim).multilineTextAlignment(.center).padding(.horizontal, 24).padding(.top, 4)
            .accessibilityIdentifier("timeline.myFontsLicence")
        }
        if !searching, group == Self.favoritesGroup, names.isEmpty {
          Text("Press and hold a font to add it to Favorites").font(.footnote).foregroundStyle(VA.dim).padding(.top, 8)
        }
        }
      }
    }
    .padding(.top, 8)
    .fileImporter(isPresented: $addingFont, allowedContentTypes: [.font, UTType(filenameExtension: "ttf") ?? .font, UTType(filenameExtension: "otf") ?? .font]) { result in
      guard case .success(let url) = result else { return }
      addFont(url)
    }
    .alert("Couldn't add the font", isPresented: Binding(get: { fontProblem != nil }, set: { if !$0 { fontProblem = nil } })) {
      Button("OK", role: .cancel) {}
    } message: { Text(fontProblem ?? "") }
    .confirmationDialog("Remove this font from VidAgent?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
      Button("Remove", role: .destructive) {
        if let f = removing { myFonts.remove([f.name]); if myFonts.fonts.isEmpty, group == Self.mineGroup { group = "Trending" } }
        removing = nil
      }
        .accessibilityIdentifier("timeline.myFontRemove")
      Button("Cancel", role: .cancel) { removing = nil }
    } message: {
      Text("Texts already set in it will show in the standard font. The font file is still where it was on your Mac.")
    }
  }

  /// My fonts' + Add: Files, for a .ttf or .otf (a UI test's stand-in takes its file straight away).
  private var addTile: some View {
    Button {
      #if DEBUG
      if let test = MyFonts.testFile { addFont(test); return }
      #endif
      addingFont = true
    } label: {
      Label("Add", systemImage: "plus").font(.footnote.weight(.semibold)).foregroundStyle(VA.text)
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(VA.bg, in: RoundedRectangle(cornerRadius: 8))
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("timeline.myFontAdd")
  }

  /// A picked font kept as theirs, set on the text (one undo step), and the first time, how to remove one.
  private func addFont(_ url: URL) {
    do {
      let font = try myFonts.add(url)
      group = Self.mineGroup
      Self.faces[font.name] = nil                         // (a file replaced: drawn again)
      setFont(font.name)
      if !toldHowToRemove { toldHowToRemove = true; model.show("Press and hold to remove imported font", for: 2.5) }
    } catch { fontProblem = error.localizedDescription }
  }

  private func tile(_ name: String) -> some View {
    let ours = Graphics.textFonts.contains { $0.name == name }, here = ours || FontDownloads.hasText(name)     // the trending ones are in the app
    let on = current == name
    return Button { pick(name, here: here) } label: {
      Group {
        if !here, let picture = Self.namePicture(name) {
          Image(uiImage: picture).renderingMode(.template).resizable().scaledToFit().foregroundStyle(VA.dim).frame(maxHeight: 22)
        } else {
          Text(myFonts.fonts.first { $0.name == name }?.title ?? name).font(here ? face(name) : .system(size: 14, weight: .semibold)).foregroundStyle(here ? VA.text : VA.dim)
            .lineLimit(1).minimumScaleFactor(0.5)
        }
      }
      .padding(.horizontal, 8)
      .frame(maxWidth: .infinity, minHeight: 44)
      .background(VA.bg, in: RoundedRectangle(cornerRadius: 8))
      .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(on ? VA.text : .clear, lineWidth: 2))
        .overlay(alignment: .topLeading) {
          if fetching == name { ProgressView().controlSize(.mini).padding(4) }
          else if failed.contains(name) { Image(systemName: "exclamationmark.circle").font(.system(size: 10, weight: .bold)).foregroundStyle(VA.dim).padding(4) }
          else if !here { Image(systemName: "arrow.down").font(.system(size: 9, weight: .bold)).foregroundStyle(VA.dim).padding(4) }
        }
    }
    .buttonStyle(.plain)
    .accessibilityLabel(myFonts.fonts.first { $0.name == name }?.title ?? name)
    .accessibilityValue(here ? "" : failed.contains(name) ? "Couldn't download" : "Not downloaded")
    .accessibilityAddTraits(on ? .isSelected : [])
    .accessibilityIdentifier("timeline.textFont." + name.replacingOccurrences(of: " ", with: ""))
  }

  private static var pictures: [String: UIImage?] = [:]
  private static func namePicture(_ name: String) -> UIImage? {
    if let p = pictures[name] { return p }
    let img = FontDownloads.catalog?.byName[name].flatMap { f in
      Bundle.main.url(forResource: f.id, withExtension: "png", subdirectory: "FontNames").flatMap { UIImage(contentsOfFile: $0.path) }
    }
    pictures[name] = .some(img)
    return img
  }

  /// The font's name drawn in it (kept: a downloaded file is read once).
  private func face(_ name: String) -> Font {
    if let f = Self.faces[name] { return f }
    let f = Font(Graphics.textFont(name, 17))
    Self.faces[name] = f
    return f
  }

  /// The font set on the text, or with words picked on those words alone. One undo step.
  private func setFont(_ name: String) {
    if let words = model.wordRange { model.styleText("Font") { c, i in Self.wordsFont(&c, i, words, name) } }
    else { model.styleText("Font") { $0.setTextFont($1, name) } }
  }
  /// Words' own font: none when it's the text's own.
  static func wordsFont(_ c: inout TimelineCut, _ i: Int, _ words: Range<Int>, _ name: String) {
    let own = c.texts.indices.contains(i) ? (c.texts[i].font ?? Graphics.textFonts[0].name) : nil
    c.styleWords(i, words) { $0.font = name == own ? nil : name }
  }

  private func pick(_ name: String, here: Bool) {
    guard fetching == nil else { return }
    guard !here else {
      setFont(name)
      // its other scripts' files, if an interrupted download left only the Latin one
      if !FontDownloads.textComplete(name) { Task { _ = await FontDownloads.fetchText(name) } }
      return
    }
    // the text it's for, held: another may be selected (or the panel closed) before the download finishes; one
    // changed meanwhile isn't found, and keeps its font. A draft is found while it's still being added.
    let draft = model.textDraft != nil ? model.textDraftTicket : nil, was = model.textDraft?.font, words = model.wordRange, lines = model.textDraft?.lines
    let text = model.selectedText.flatMap { model.cut.texts.indices.contains($0) ? model.cut.texts[$0] : nil }
    guard draft != nil || text != nil else { return }
    fetching = name; failed.remove(name)
    Task {
      let ok = await FontDownloads.fetchText(name)
      fetching = nil
      guard ok else { failed.insert(name); return }
      if let draft { model.draftFontArrived(name, ticket: draft, over: was, words: words, lines: lines) }
      else if let text, let now = model.cut.texts.firstIndex(of: text) {
        model.styleText(now, "Font") { c, i in if let words { Self.wordsFont(&c, i, words, name) } else { c.setTextFont(i, name) } }
      }
    }
  }
}
