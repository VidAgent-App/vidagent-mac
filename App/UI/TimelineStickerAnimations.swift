// A sticker's Animations: a panel with ✓ over In · Out · Loop, None first and a tile for each (a star doing the move
// over and over, drawn by the same StickerAnimations the render uses), the line "In and out animations can be applied
// together.", and under them one bar for both lengths: In's handle from the left, Out's from the right, which can't
// cross; Loop has a speed slider, Fast to Slow. A drawing (Draw) is a sticker, so it has them too.
import SwiftUI
import VideoAgentCore

struct StickerAnimationsPanel: View {
  let model: TimelineEditorModel
  let done: () -> Void
  enum Slot: String, CaseIterable { case enter = "In", exit = "Out", loop = "Loop" }
  @State private var slot = Slot.enter
  static let height: CGFloat = 330

  private var item: TimelineCut.OverlayItem? {
    model.selectedOverlay.flatMap { model.cut.overlays.indices.contains($0) ? model.cut.overlays[$0] : nil }
  }
  private var key: String { slot == .enter ? "enter" : slot == .exit ? "exit" : "loop" }
  private var motion: EditDocument.TextMotion? {
    switch slot { case .enter: return item?.enter; case .exit: return item?.exit; case .loop: return item?.loop }
  }

  var body: some View {
    VStack(spacing: 8) {
      ZStack {
        Text("Animations").font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
        HStack {
          Spacer()
          Button(action: done) {
            Image(systemName: "checkmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(VA.text).frame(width: 44, height: 40)
          }
          .accessibilityLabel("Done")
          .accessibilityIdentifier("timeline.stickerAnimDone")
        }
      }
      .padding(.horizontal, 8)
      HStack(spacing: 22) {
        ForEach(Slot.allCases, id: \.self) { s in
          Button { slot = s } label: {
            Text(s.rawValue).font(.footnote.weight(.semibold)).foregroundStyle(slot == s ? VA.text : VA.dim).frame(minHeight: 28)
              .overlay(alignment: .bottom) { if slot == s { Capsule().fill(VA.gold).frame(width: 16, height: 2) } }
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(slot == s ? .isSelected : [])
          .accessibilityIdentifier("timeline.stickerAnimSlot.\(s.rawValue.lowercased())")
        }
        Spacer()
      }
      .padding(.horizontal, 16)
      ScrollView(.horizontal, showsIndicators: false) {
        LazyHStack(spacing: 8) {
          Button { model.setStickerMotion(key, kind: nil) } label: {
            tile(on: motion == nil, name: "None") { Image(systemName: "circle.slash").font(.system(size: 20)).foregroundStyle(VA.dim) }
          }
          .buttonStyle(.plain)
          .accessibilityLabel("None")
          .accessibilityAddTraits(motion == nil ? .isSelected : [])
          .accessibilityIdentifier("timeline.stickerAnim.none")
          ForEach(Array((slot == .loop ? StickerAnimations.loops : (item?.strokes != nil ? StickerAnimations.drawingMoves : []) + StickerAnimations.moves).enumerated()), id: \.element.id) { n, k in
            let title = slot == .loop ? k.name : StickerAnimations.name(k, out: slot == .exit)
            Button { model.setStickerMotion(key, kind: k.id) } label: {
              tile(on: motion?.kind == k.id, name: title) { StarDoing(kind: k.id, slot: slot, phase: Double(n) * 0.13) }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityAddTraits(motion?.kind == k.id ? .isSelected : [])
            .accessibilityIdentifier("timeline.stickerAnim." + k.id)
          }
        }
        .padding(.horizontal, 12)
      }
      if slot != .loop {
        Text("In and out animations can be applied together.").font(.caption).foregroundStyle(VA.dim)
          .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16)
      }
      if let o = item {
        if slot == .loop, let loop = o.loop {
          loopSpeed(loop)
        } else if slot != .loop, o.enter != nil || o.exit != nil {
          LengthsBar(item: o, live: { enter, exit in
            model.stickerMotionLive { c, j in c.setOverlayMotionLengths(j, enter: enter, exit: exit) }
          }, done: { which in model.endStickerMotionLive(which) })
          .padding(.horizontal, 16)
        }
      }
      Spacer(minLength: 0)
    }
    .padding(.top, 4)
    .background(VA.card)
  }

  /// Loop's speed: Fast (once round in 0.1 s) to Slow (3 s), the time round shown.
  private func loopSpeed(_ loop: EditDocument.TextMotion) -> some View {
    let cycle = loop.dur ?? StickerAnimations.defaultCycle
    return VStack(spacing: 2) {
      HStack(spacing: 8) {
        Text("Fast").font(.caption).foregroundStyle(VA.dim)
        Slider(value: Binding(get: { cycle }, set: { v in model.stickerMotionLive { c, j in c.setOverlayLoopCycle(j, v) } }),
               in: StickerAnimations.fastest...StickerAnimations.slowest) { editing in if !editing { model.endStickerMotionLive("loop") } }
          .tint(VA.text)
          .accessibilityIdentifier("timeline.stickerAnimSpeed")
          .accessibilityValue(String(format: "%.1f s", cycle))
        Text("Slow").font(.caption).foregroundStyle(VA.dim)
      }
      Text(String(format: "%.1fs", cycle)).font(.caption.monospacedDigit()).foregroundStyle(VA.text)
    }
    .padding(.horizontal, 16)
  }

  private func tile(on: Bool, name: String, @ViewBuilder _ face: () -> some View) -> some View {
    VStack(spacing: 4) {
      face()
        .frame(width: 58, height: 50)
        .background(VA.bg, in: RoundedRectangle(cornerRadius: 8))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(on ? VA.gold : .clear, lineWidth: 2))
      Text(name).font(.system(size: 10)).foregroundStyle(on ? VA.text : VA.dim).lineLimit(1).frame(width: 60)
    }
  }
}

/// One bar for an In's and an Out's lengths: In's handle (teal, ▸) from the left, Out's (red, ◂) from the right, the
/// time in a bubble while one is held; they stop against each other.
private struct LengthsBar: View {
  let item: TimelineCut.OverlayItem
  let live: (_ enter: Double?, _ exit: Double?) -> Void
  let done: (_ slot: String) -> Void
  @State private var held: String?
  static let teal = Color(red: 0.2, green: 0.82, blue: 0.82), red = Color(red: 0.96, green: 0.3, blue: 0.3)

  var body: some View {
    let length = max(0.1, item.length)
    GeometryReader { g in
      let played = StickerAnimations.lengths(enter: item.enter, exit: item.exit, length: item.length)
      let w = g.size.width, a = item.enter == nil ? 0 : played.enter, b = item.exit == nil ? 0 : played.exit
      ZStack(alignment: .leading) {
        Capsule().fill(VA.bg).frame(height: 6)
        if item.enter != nil { Capsule().fill(Self.teal).frame(width: w * a / length, height: 6) }
        if item.exit != nil { Capsule().fill(Self.red).frame(width: w * b / length, height: 6).offset(x: w - w * b / length) }
        if item.enter != nil { handle("enter", at: w * a / length, value: a, colour: Self.teal, icon: "arrowtriangle.right.fill", width: w, length: length) }
        if item.exit != nil { handle("exit", at: w - w * b / length, value: b, colour: Self.red, icon: "arrowtriangle.left.fill", width: w, length: length) }
      }
      .frame(height: 44)
      .coordinateSpace(name: "lengths")
    }
    .frame(height: 44)
  }

  private func handle(_ slot: String, at x: CGFloat, value: Double, colour: Color, icon: String, width w: CGFloat, length: Double) -> some View {
    ZStack {
      Circle().fill(colour).frame(width: 26, height: 26)
      Image(systemName: icon).font(.system(size: 9)).foregroundStyle(.white)
    }
    .overlay(alignment: .top) {
      if held == slot {
        Text(String(format: "%.1fs", value)).font(.caption2.monospacedDigit()).foregroundStyle(.black)
          .padding(.horizontal, 6).padding(.vertical, 2).background(.white, in: Capsule()).offset(y: -24).fixedSize()
      }
    }
    .position(x: x, y: 22)
    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("lengths")).onChanged { v in
      held = slot
      let t = Double(max(0, min(w, v.location.x)) / max(1, w)) * length
      if slot == "enter" { live(t, nil) } else { live(nil, length - t) }
    }.onEnded { _ in held = nil; done(slot) })
    // to VoiceOver and the tests, each handle is a slider of its length
    .accessibilityRepresentation {
      Slider(value: Binding(get: { value }, set: { v in if slot == "enter" { live(v, nil) } else { live(nil, v) } }), in: 0.1...max(0.11, length)) { editing in
        if !editing { done(slot) }
      }
      .accessibilityLabel(slot == "enter" ? "In's length" : "Out's length")
    }
    .accessibilityIdentifier(slot == "enter" ? "timeline.stickerAnimIn" : "timeline.stickerAnimOut")
  }
}

/// A star doing an animation over and over, by the same code as the render.
struct StarDoing: View {
  let kind: String
  let slot: StickerAnimationsPanel.Slot
  let phase: Double
  @State private var visible = false

  var body: some View {
    TimelineView(.animation(paused: !visible)) { ctx in
      let f = frame(ctx.date.timeIntervalSinceReferenceDate + phase)
      Group {
        if kind.hasPrefix("draw") {                     // a scribble drawing itself on (last first: its second half first)
          ZStack {
            Scribble(half: 0).trim(from: 0, to: f.drawnReversed ? max(0, (f.drawn ?? 1) * 2 - 1) : min(1, (f.drawn ?? 1) * 2))
              .stroke(VA.gold, style: StrokeStyle(lineWidth: 3, lineCap: .round))
            Scribble(half: 1).trim(from: 0, to: f.drawnReversed ? min(1, (f.drawn ?? 1) * 2) : max(0, (f.drawn ?? 1) * 2 - 1))
              .stroke(VA.gold, style: StrokeStyle(lineWidth: 3, lineCap: .round))
          }
          .frame(width: 34, height: 22)
        } else {
          Image(systemName: "star.fill").font(.system(size: 20)).foregroundStyle(VA.gold)
        }
      }
        .mask(alignment: .leading) { GeometryReader { g in Rectangle().frame(width: g.size.width * f.reveal) } }
        .blur(radius: f.blur * 60)
        .scaleEffect(f.scale)
        .rotationEffect(.degrees(f.rotate))
        .offset(x: f.dx * (StickerAnimations.isFullSlide(kind) ? 58 : 120), y: f.dy * (StickerAnimations.isFullSlide(kind) ? 58 : 120))
        .opacity(f.opacity)
    }
    .onAppear { visible = true }
    .onDisappear { visible = false }
  }

  /// Where the tile's star is at `now`: a short sticker played from its start, over and over.
  private func frame(_ now: Double) -> TextFrame {
    let length = 1.4, t = now.truncatingRemainder(dividingBy: length + 0.4)
    let m = EditDocument.TextMotion(kind: kind, dur: slot == .loop ? 1 : 0.6)
    let f: TextFrame?
    switch slot {
    case .enter: f = StickerAnimations.frame(enter: m, exit: nil, loop: nil, from: 0, to: length, at: t, size: 0.35, frameAspect: 50.0 / 58.0)
    case .exit: f = StickerAnimations.frame(enter: nil, exit: m, loop: nil, from: 0, to: length, at: t, size: 0.35, frameAspect: 50.0 / 58.0)
    case .loop: f = StickerAnimations.frame(enter: nil, exit: nil, loop: m, from: 0, to: 100, at: t, size: 0.35, frameAspect: 50.0 / 58.0)
    }
    return f ?? TextFrame(opacity: slot == .exit ? 0 : 1)
  }
}

/// Two strokes for a drawing's tile: a wave (the first drawn) and a loop (the second).
private struct Scribble: Shape {
  let half: Int
  func path(in r: CGRect) -> Path {
    var p = Path()
    if half == 0 {
      p.move(to: CGPoint(x: r.minX, y: r.midY))
      p.addCurve(to: CGPoint(x: r.midX, y: r.midY), control1: CGPoint(x: r.minX + r.width * 0.15, y: r.minY), control2: CGPoint(x: r.minX + r.width * 0.35, y: r.maxY))
    } else {
      p.move(to: CGPoint(x: r.midX + 2, y: r.maxY))
      p.addCurve(to: CGPoint(x: r.maxX, y: r.minY), control1: CGPoint(x: r.midX + r.width * 0.3, y: r.maxY), control2: CGPoint(x: r.maxX, y: r.midY))
    }
    return p
  }
}
