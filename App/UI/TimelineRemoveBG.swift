// The clip's Remove BG panel: None or Auto (on the device); Only people (a microphone or a desk in front goes too);
// what goes behind. Its masks are made once (CutoutJobs), with a progress bar; the preview shows the cut-out when
// they're done. Custom removal: Brush keeps what's painted on the preview, Erase
// takes it away (BrushCanvas), Quick brush and Quick erase do the same to the whole thing a scribble covers
// (QuickBrush), each stroke followed through the clip.
import SwiftUI
import AVFoundation
import VideoAgentCore

struct RemoveBGControls: View {
  static let grounds: [(name: String, value: String, color: Color?)] = [
    ("Black", "#000000", .black), ("White", "#ffffff", .white), ("Green", "#00b140", Color(red: 0, green: 0.69, blue: 0.25)),
    ("Blue", "#2f6bff", Color(red: 0.18, green: 0.42, blue: 1)), ("Blur", "blur", nil),
  ]

  let look: EditDocument.ClipBackground?
  /// While this clip's masks are being made: what's happening and how far.
  let making: (step: String?, progress: Double)?
  /// Why the last try didn't work, if it was this clip's.
  let failure: String?
  /// The colours to put behind it (a clip's); an overlay has none: what's taken away shows the picture under it.
  var showsGrounds = true
  /// false: None; true: Auto.
  let setWay: (Bool) -> Void
  let setPeople: (Bool) -> Void
  let setGround: (String) -> Void
  var pickGroundImage: (() -> Void)? = nil
  var canStroke = false
  var openStroke: () -> Void = {}
  var strokeWhy: () -> Void = {}
  /// Feather, Expand and Invert: a change and a slider drag's id (one undo step for the whole drag).
  var refine: (Refine, Int?) -> Void = { _, _ in }
  /// Optional cancel action while a cutout job is running.
  var cancelMaking: (() -> Void)? = nil
  enum Refine { case feather(Double), expand(Double), invert(Bool) }

  private var refinable: Bool { look.map { $0.off != true && !Cutout.isCustom($0) } ?? false }

  var body: some View {
    VStack(spacing: 8) {
      HStack(spacing: 14) {
        way("None", "circle.slash", on: look == nil) { setWay(false) }
        way("Auto", "person.and.background.dotted", on: look != nil && !Cutout.isCustom(look)) { setWay(true) }
        StrokeDivider()
        StrokeToolButton(enabled: canStroke, open: openStroke, why: strokeWhy)
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 16)
      VStack(spacing: 2) {
        RefineSlider(title: "Feather", key: "feather", value: look?.feather ?? 0, range: 0...100) { refine(.feather($0), $1) }
        RefineSlider(title: "Expand", key: "expand", value: look?.expand ?? 0, range: -100...100) { refine(.expand($0), $1) }
      }
      .disabled(!refinable)
      HStack {
        Button { refine(.invert(look?.invert != true), nil) } label: {
          HStack(spacing: 6) {
            Image(systemName: "square.lefthalf.filled").font(.system(size: 15))
            Text("Invert").font(.caption)
          }
          .foregroundStyle(!refinable ? VA.dim : look?.invert == true ? VA.gold : VA.text)
          .padding(.vertical, 2)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!refinable)
        .accessibilityLabel("Invert")
        .accessibilityAddTraits(look?.invert == true ? .isSelected : [])
        .accessibilityIdentifier("timeline.removeBG.invert")
        Spacer()
        Toggle(isOn: Binding(get: { look?.subject == "person" }, set: { setPeople($0) })) {
          Text("Only people").font(.caption).foregroundStyle(VA.text)
        }
        .toggleStyle(.switch).tint(VA.gold).fixedSize()
        .disabled(look == nil || Cutout.isCustom(look))
        .accessibilityIdentifier("timeline.removeBG.people")
      }
      .padding(.horizontal, 16)
      if let making {
        VStack(spacing: 6) {
          ProgressView(value: making.progress).tint(VA.gold)
          HStack(spacing: 10) {
            Text(making.step ?? "Removing the background…").font(.caption).foregroundStyle(VA.dim)
            if let cancelMaking {
              Spacer(minLength: 4)
              Button("Cancel", action: cancelMaking)
                .font(.caption.weight(.semibold))
                .foregroundStyle(VA.gold)
                .buttonStyle(.plain)
                .accessibilityIdentifier("timeline.removeBG.cancel")
            }
          }
        }
        .padding(.horizontal, 28)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("timeline.removeBGMaking")
      } else if let failure {
        Text(failure).font(.caption).foregroundStyle(.red).multilineTextAlignment(.center).padding(.horizontal, 20)
          .accessibilityIdentifier("timeline.removeBGFailed")
      } else if look != nil, !showsGrounds {
        Text("What's taken away shows the video under it.").font(.caption).foregroundStyle(VA.dim)
          .accessibilityIdentifier("timeline.removeBG.seeThrough")
      } else if look != nil {
        HStack(spacing: 12) {
          ForEach(Self.grounds, id: \.name) { g in
            let selected = look?.image == nil && look?.background == g.value
            Button { setGround(g.value) } label: {
              ZStack {
                if let c = g.color { Circle().fill(c) } else {
                  Circle().fill(LinearGradient(colors: [VA.dim, VA.text.opacity(0.4)], startPoint: .top, endPoint: .bottom)).blur(radius: 1.5)
                  Image(systemName: "drop.halffull").font(.system(size: 13)).foregroundStyle(VA.text)
                }
              }
              .frame(width: 30, height: 30)
              .overlay { Circle().stroke(selected ? VA.gold : VA.text.opacity(0.25), lineWidth: selected ? 2 : 1) }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(g.name + " background")
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("timeline.removeBG.background." + g.name)
          }
          if let pickGroundImage {
            let photoOn = look?.image != nil
            Button(action: pickGroundImage) {
              ZStack {
                Circle().fill(photoOn ? VA.gold.opacity(0.18) : VA.bg)
                Image(systemName: "photo").font(.system(size: 13)).foregroundStyle(photoOn ? VA.gold : VA.text)
              }
              .frame(width: 30, height: 30)
              .overlay { Circle().stroke(photoOn ? VA.gold : VA.text.opacity(0.25), lineWidth: photoOn ? 2 : 1) }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Photo background")
            .accessibilityAddTraits(photoOn ? .isSelected : [])
            .accessibilityIdentifier("timeline.removeBG.background.Photo")
          }
        }
      } else {
        let deviceName = "this Mac"
        Text("Auto cuts out on \(deviceName).").font(.caption).foregroundStyle(VA.dim)
      }
    }
    .padding(.top, 8)
  }

  private func way(_ title: String, _ icon: String, on: Bool, _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
      VStack(spacing: 5) {
        Image(systemName: icon).font(.system(size: 18))
          .frame(width: 46, height: 46)
          .overlay { Circle().stroke(on ? VA.gold : VA.text.opacity(0.25), lineWidth: on ? 2 : 1) }
          .foregroundStyle(on ? VA.gold : VA.text)
        Text(title).font(.caption2).foregroundStyle(on ? VA.gold : VA.text)
      }
    }
    .buttonStyle(.plain)
    .accessibilityLabel(title)
    .accessibilityAddTraits(on ? .isSelected : [])
    .accessibilityIdentifier("timeline.removeBG." + title)
  }
}

/// One of Auto removal's Feather and Expand sliders: its name, the custom slider (center-zero for bipolar ranges, dimmed
/// neutral grey when disabled with zero gold fill), the value over the thumb while it's dragged, one undo step for a whole
/// drag (as Stroke's sliders, StrokeControls).
struct RefineSlider: View {
  let title: String
  let key: String
  let value: Double
  let range: ClosedRange<Double>
  let set: (Double, Int?) -> Void
  @Environment(\.isEnabled) private var isEnabled
  @State private var dragging = false
  /// The undo step a drag's changes join, kept a moment after the drag ends (keepStep).
  @State private var step: Int?
  private let knob: CGFloat = 22

  private var bipolar: Bool { range.lowerBound < 0 && range.upperBound > 0 }

  var body: some View {
    let lo = range.lowerBound, hi = range.upperBound
    let span = max(0.0001, hi - lo)
    HStack(spacing: 12) {
      Text(title).font(.caption).foregroundStyle(isEnabled ? VA.text : VA.dim).frame(width: 58, alignment: .leading)
      GeometryReader { geo in
        let w = max(1, geo.size.width - knob)
        let x = { (v: Double) in knob / 2 + w * CGFloat((min(hi, max(lo, v)) - lo) / span) }
        let zero = x(bipolar ? 0 : lo)
        let cur = x(value)
        ZStack(alignment: .leading) {
          Capsule().fill(VA.text.opacity(isEnabled ? 0.2 : 0.12)).frame(height: 3).padding(.horizontal, knob / 2)
          if isEnabled {
            let fillWidth = abs(cur - zero)
            if fillWidth > 0.5 {
              Capsule().fill(VA.gold).frame(width: fillWidth, height: 3).offset(x: min(cur, zero))
            }
          }
          if bipolar {
            Circle().fill(VA.text.opacity(isEnabled ? 0.6 : 0.25)).frame(width: 4, height: 4).offset(x: zero - 2)
          }
          Circle()
            .fill(isEnabled ? Color.white : VA.dim.opacity(0.6))
            .shadow(color: isEnabled ? .black.opacity(0.25) : .clear, radius: 1.5, y: 1)
            .frame(width: knob, height: knob)
            .offset(x: cur - knob / 2)
          if dragging {
            Text("\(Int(value.rounded()))").font(.caption2.monospacedDigit().weight(.semibold)).foregroundStyle(VA.text)
              .fixedSize()
              .position(x: cur, y: -8)
              .allowsHitTesting(false)
          }
        }
        .frame(height: geo.size.height)
        .contentShape(Rectangle())
        .gesture(
          DragGesture(minimumDistance: 0)
            .onChanged { g in
              guard isEnabled else { return }
              if !dragging {
                if step == nil { step = Int.random(in: 1...Int.max) }
                dragging = true
              }
              let u = min(1, max(0, (g.location.x - knob / 2) / w))
              change(lo + Double(u) * span)
            }
            .onEnded { _ in
              let wasDragging = dragging
              dragging = false
              if wasDragging { keepStep() }
            }
        )
      }
      .frame(height: 28)
      .onChange(of: isEnabled) {
        if !isEnabled, dragging {
          dragging = false
          keepStep()
        }
      }
      .accessibilityRepresentation {
        Slider(value: Binding(get: { value }, set: { change($0) }), in: range)
          .disabled(!isEnabled)
          .accessibilityLabel(title)
          .accessibilityValue("\(Int(value.rounded()))")
          .accessibilityIdentifier("timeline.removeBG.\(key)")
      }
    }
    .padding(.horizontal, 16)
    .frame(height: 28)
  }

  private func change(_ v: Double) {
    let r = v.rounded()
    guard r != value else { return }
    if step == nil { step = Int.random(in: 1...Int.max); if !dragging { keepStep() } }
    set(r, step)
  }

  /// The drag's step stays open a moment after the drag ends (the slider's last value can come after it says the drag
  /// is over: StrokeControls.keepStep). A change on its own (VoiceOver's swipe) is one step.
  private func keepStep() {
    let id = step
    Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(400))
      if !dragging, step == id { step = nil }
    }
  }
}

/// Quick brush and Quick erase snap a scribble to the whole thing under it when the stroke ends (QuickBrush).
struct CustomRemovalControls: View {
  enum Tool: String, CaseIterable {
    case quick, brush, quickErase, erase
    var title: String { switch self { case .quick: "Quick brush"; case .brush: "Brush"; case .quickErase: "Quick erase"; case .erase: "Erase" } }
    var icon: String { switch self { case .quick: "wand.and.rays"; case .brush: "paintbrush.pointed"; case .quickErase: "eraser.line.dashed"; case .erase: "eraser" } }
    var erases: Bool { self == .quickErase || self == .erase }
    var quick: Bool { self == .quick || self == .quickErase }
    var hint: String {
      switch self {
      case .quick: "Scribble over what to keep"
      case .brush: "Paint over what to keep"
      case .quickErase: "Scribble over what to take away"
      case .erase: "Paint over what to take away"
      }
    }
  }
  let tool: Tool
  let size: Double
  let strokes: Int
  /// While a stroke is being followed through the clip: how far.
  let following: Double?
  /// While Quick brush or Quick erase finds the edges of what a scribble covers.
  var snapping = false
  /// True when strokes on a video clip are previewed on the current frame and waiting for the user to tap Apply to track across the clip.
  var pendingApply = false
  /// Starts tracking the current selection across the clip.
  var apply: (() -> Void)? = nil
  /// Whether the red over what's kept shows on the preview (KeptTint), and its eye button's tap.
  var tintShown = true
  var toggleTint: () -> Void = {}
  let setTool: (Tool) -> Void
  let setSize: (Double) -> Void
  let reset: () -> Void
  var canStroke = false
  var openStroke: () -> Void = {}
  var strokeWhy: () -> Void = {}

  /// The brush's width, a share of the preview's.
  static let sizes = 0.03...0.3

  var body: some View {
    VStack(spacing: 12) {
      HStack(spacing: 10) {
        ForEach(Tool.allCases, id: \.self) { t in button(t) }
        StrokeDivider()
        StrokeToolButton(enabled: canStroke, open: openStroke, why: strokeWhy)
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 12)
      HStack(spacing: 8) {
        if snapping {
          ProgressView().controlSize(.small).tint(VA.gold)
          Text("Applying custom removal…").font(.caption).foregroundStyle(VA.dim)
        } else if let following {
          Text("Following your brush").font(.caption).foregroundStyle(VA.dim)
          ProgressView(value: following).tint(VA.gold).frame(width: 70)
        } else if pendingApply {
          Text("Selection ready — click Apply to track").font(.caption).foregroundStyle(VA.gold)
        } else {
          Text(tool.hint).font(.caption).foregroundStyle(VA.dim)
        }
        Spacer(minLength: 0)
      }
      .accessibilityElement(children: .combine)
      .accessibilityIdentifier(snapping ? "timeline.removeBG.snapping" : following != nil ? "timeline.removeBG.following" : "timeline.removeBG.hint")
      .padding(.horizontal, 16)
      HStack(spacing: 12) {
        Text("Size").font(.caption).foregroundStyle(VA.text)
        Slider(value: Binding(get: { size }, set: { setSize($0) }), in: Self.sizes).tint(VA.gold)
          .accessibilityIdentifier("timeline.removeBG.size")
        Circle().fill(VA.text.opacity(0.8)).frame(width: 4 + 60 * size, height: 4 + 60 * size).frame(width: 24)
      }
      .padding(.horizontal, 16)
      HStack {
        Button(action: reset) {
          Label("Reset", systemImage: "arrow.counterclockwise").font(.caption).foregroundStyle(strokes > 0 ? VA.text : VA.dim)
        }
        .buttonStyle(.plain)
        .disabled(strokes == 0)
        .accessibilityIdentifier("timeline.removeBG.reset")
        Spacer()
        if pendingApply, let apply {
          Button(action: apply) {
            Text("Apply")
              .font(.caption.weight(.semibold))
              .foregroundStyle(.black)
              .padding(.horizontal, 14)
              .frame(height: 28)
              .background(VA.gold, in: Capsule())
          }
          .buttonStyle(.plain)
          .disabled(snapping)
          .accessibilityIdentifier("timeline.removeBG.apply")
        }
        Button(action: toggleTint) {
          Image(systemName: tintShown ? "eye" : "eye.slash").font(.system(size: 16))
            .foregroundStyle(strokes > 0 ? VA.text : VA.dim)
            .frame(width: 36, height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tintShown ? "Hide what's kept" : "Show what's kept")
        .accessibilityValue(tintShown ? "Shown" : "Hidden")
        .accessibilityIdentifier("timeline.removeBG.tint")
      }
      .padding(.horizontal, 16)
    }
    .padding(.top, 12)
  }

  private func button(_ t: Tool) -> some View {
    let on = tool == t
    return Button { setTool(t) } label: {
      VStack(spacing: 5) {
        Image(systemName: t.icon).font(.system(size: 18))
          .frame(width: 46, height: 46)
          .overlay { Circle().stroke(on ? VA.gold : VA.text.opacity(0.25), lineWidth: on ? 2 : 1) }
          .foregroundStyle(on ? VA.gold : VA.text)
        Text(t.title).font(.caption2).foregroundStyle(on ? VA.gold : VA.text).lineLimit(1).fixedSize()
      }
      .frame(minWidth: 58)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(t.title)
    .accessibilityAddTraits(on ? .isSelected : [])
    .accessibilityIdentifier("timeline.removeBG." + t.title)
  }
}

/// Custom removal's red over what's kept: once a stroke lands, the selected clip's or overlay's cut-out mask as the
/// preview draws it, laid over its picture through its BrushFrame (an overlay's in its own box), cut to where the
/// picture shows. The mask's picture is made once per stroke, mask or frame (TimelineEditorModel.keptTint); each frame
/// only lays that picture.
struct KeptTint: View {
  let model: TimelineEditorModel
  let frame: TimelineEditorModel.BrushFrame
  @State private var image: CGImage?

  var body: some View {
    // (read here, not in the editor's body, so a change only draws this again)
    let key = model.keptTintKey(frame)
    Canvas { ctx, size in
      guard let image, key != nil else { return }
      ctx.clip(to: frame.shownPath(size))
      ctx.concatenate(frame.transform(size))
      // Interior tint alpha and crisp outline opacity are baked into `image` (`TimelineEditorModel.keptTint`).
      ctx.draw(Image(decorative: image, scale: 1), in: CGRect(origin: .zero, size: frame.upright))
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
    .task(id: key) {
      let made = await model.keptTint(key)
      if !Task.isCancelled { image = made }             // (an older one finishing late doesn't cover a newer one)
    }
  }
}

/// Custom removal's BrushFrame kept where the selected clip or overlay is at the paused playhead: the tab finds it once
/// when it opens, and a keyframed, reframed or animated one is somewhere else after a scrub, so the brush and the red
/// over what's kept would land on its old place. Found again once the playhead settles (not on each move of a drag, and
/// not while it plays); with the playhead off the clip it stays as it was.
struct BrushFrameFollower: View {
  let model: TimelineEditorModel
  @Binding var frame: TimelineEditorModel.BrushFrame?

  var body: some View {
    // (read here, not in the editor's body: the playhead's moves only draw this again)
    let at = model.playing ? nil : model.time
    Color.clear
      .allowsHitTesting(false)
      .accessibilityHidden(true)
      .task(id: at) {
        guard at != nil else { return }
        try? await Task.sleep(for: .milliseconds(150))
        guard !Task.isCancelled, let found = await model.brushFrameHere(), !Task.isCancelled, found != frame else { return }
        frame = found
      }
  }
}

/// Custom removal's canvas over the preview: a stroke painted with the pointer (shown as it goes, gold to keep, red to take
/// away), handed over when it's let go as shares of the clip's upright frame, with the brush's width as a share of its
/// upright width.
struct BrushCanvas: View {
  let frame: TimelineEditorModel.BrushFrame
  let erase: Bool
  /// The brush's width, a share of the preview's.
  let size: Double
  /// The stroke's colour as it's painted; nil: gold to keep, red to take away.
  var tint: Color? = nil
  var id = "timeline.removeBG.canvas"
  let done: ([CGPoint], Double) -> Void
  @State private var points: [CGPoint] = []
  @State private var hoverPoint: CGPoint?

  var body: some View {
    GeometryReader { g in
      let xf = frame.transform(g.size)
      let width = size * g.size.width
      // the preview's points per upright pixel
      let scale = sqrt(abs(xf.a * xf.d - xf.b * xf.c))
      Canvas { ctx, _ in
        strokePath(ctx, width)
        let ringAt = points.last ?? hoverPoint
        if let ringAt {
          let rect = CGRect(x: ringAt.x - width / 2, y: ringAt.y - width / 2, width: width, height: width)
          ctx.stroke(Path(ellipseIn: rect), with: .color(.black.opacity(0.45)), lineWidth: 2.2)
          ctx.stroke(Path(ellipseIn: rect), with: .color(.white), lineWidth: 1.2)
        }
      }
      .contentShape(Rectangle())
      .onContinuousHover { phase in
        switch phase {
        case .active(let loc):
          hoverPoint = loc
        case .ended:
          hoverPoint = nil
        }
      }
      .gesture(
        DragGesture(minimumDistance: 0)
          .onChanged { v in
            hoverPoint = v.location
            // a point every few screen points is plenty
            if let last = points.last, hypot(last.x - v.location.x, last.y - v.location.y) < 3 { return }
            points.append(v.location)
          }
          .onEnded { v in
            let bounds = CGRect(origin: .zero, size: g.size)
            if !bounds.contains(v.location) { hoverPoint = nil }
            let back = xf.inverted()
            let shares = points.map { p -> CGPoint in
              let u = p.applying(back)
              return CGPoint(x: u.x / frame.upright.width, y: u.y / frame.upright.height)
            }
            points = []
            done(shares, width / max(0.0001, scale) / frame.upright.width)
          }
      )
    }
    .accessibilityElement()
    .accessibilityLabel(erase ? "Erase brush" : "Brush")
    .accessibilityIdentifier(id)
  }

  private func strokePath(_ ctx: GraphicsContext, _ width: CGFloat) {
    guard let first = points.first else { return }
    var path = Path()
    path.move(to: first)
    for p in points.dropFirst() { path.addLine(to: p) }
    if points.count == 1 { path.addLine(to: first) }
    ctx.stroke(path, with: .color((tint ?? (erase ? Color.red : VA.gold)).opacity(0.55)), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
  }
}

struct ChromaControls: View {
  let chroma: EditDocument.Chroma?
  /// Color picker: its ring on the picture (ColorSampler) or, `picking`, put away again.
  let pickColour: () -> Void
  let set: (String, Double, Bool) -> Void
  let reset: () -> Void
  /// The ring is on the picture: Color picker lit.
  var picking = false
  var stopPicking: () -> Void = {}
  /// The slider being dragged, whose number shows over its knob.
  @State private var dragging: String?
  /// Most recent slider value during a drag so `editing == false` commits cleanly without stale/dangling undo steps.
  @State private var latestValue: [String: Double] = [:]

  var body: some View {
    VStack(spacing: 10) {
      HStack {
        Button(action: pickColour) {
          VStack(spacing: 5) {
            Image(systemName: "eyedropper.halffull").font(.system(size: 18))
              .frame(width: 46, height: 46)
              .overlay { Circle().stroke(lit ? VA.gold : VA.text.opacity(0.25), lineWidth: lit ? 2 : 1) }
              .foregroundStyle(lit ? VA.gold : VA.text)
            Text("Color picker").font(.caption2).foregroundStyle(lit ? VA.gold : VA.text)
          }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(picking ? .isSelected : [])
        .accessibilityIdentifier("timeline.chroma.pick")
        Spacer()
        Button { stopPicking(); reset() } label: { Label("Reset", systemImage: "arrow.counterclockwise").font(.footnote) }
          .foregroundStyle(VA.text)
          .disabled(chroma == nil)
          .accessibilityIdentifier("timeline.chroma.reset")
      }
      .padding(.horizontal, 16)
      slider("Intensity", "intensity", chroma?.intensity ?? 0.2)
      slider("Shadow", "shadow", chroma?.shadow ?? 0)
      slider("Feather edge", "feather", chroma?.feather ?? 0)
      slider("Clean up edge", "clean", chroma?.clean ?? 0)
    }
    .padding(.top, 8)
    .onDisappear {
      if let key = dragging, let v = latestValue[key] {
        dragging = nil
        set(key, v, false)
      }
    }
  }

  private var lit: Bool { chroma != nil || picking }

  private func slider(_ title: String, _ key: String, _ value: Double) -> some View {
    HStack(spacing: 10) {
      Text(title).font(.caption).foregroundStyle(chroma != nil ? VA.text : VA.dim).frame(width: 92, alignment: .leading)
      Slider(value: Binding(get: { value }, set: { v in
        stopPicking()
        latestValue[key] = v
        set(key, v, dragging == key)
      }), in: 0...1) { editing in
        if editing {
          dragging = key
          latestValue[key] = value
          stopPicking()
        } else {
          let finalValue = latestValue[key] ?? value
          if dragging == key { dragging = nil }
          latestValue.removeValue(forKey: key)
          set(key, finalValue, false)
        }
      }
      .tint(VA.gold)
      .disabled(chroma == nil)
      .accessibilityLabel(title)
      .accessibilityIdentifier("timeline.chroma.\(key)")
      // its number, 0–100, over the knob while it's dragged (as Auto removal's Feather and Expand: RefineSlider)
      .overlay(alignment: .topLeading) {
        if dragging == key {
          GeometryReader { g in
            Text("\(Int((value * 100).rounded()))").font(.caption2.monospacedDigit().weight(.semibold)).foregroundStyle(VA.text)
              .fixedSize()
              .position(x: 14 + (g.size.width - 28) * value, y: -8)
          }
          .allowsHitTesting(false)
          .accessibilityHidden(true)
        }
      }
    }
    .padding(.horizontal, 16)
    .frame(height: 30)          // (the panel fits the timeline it covers: TimelineEditor.toolbarHeight)
  }
}
