// Adjust's Video quality tab: Enhance (one tap: Enhance quality, Reduce image noise and Auto adjust together), a
// line, then Enhance quality, Reduce image noise, Auto adjust, Stabilize, Optical flow, Super resolution and Remove
// flickers, each a row of steps under it (None first); Reset. All on the device (Quality, in VideoAgentCore):
// Stabilize and Remove flickers look at the clip once first, with a progress bar.
import SwiftUI
import VideoAgentCore

struct QualityControls: View {
  struct Tool: Identifiable {
    let name: String, icon: String
    let steps: [String]
    /// The Quality field it sets ("auto": Adjust's Auto adjust).
    let key: String
    var id: String { name }
  }
  static let tools: [Tool] = [
    Tool(name: "Enhance quality", icon: "sparkles.tv", steps: ["None", "HD", "Ultra HD", "Portrait HD"], key: "enhance"),
    Tool(name: "Reduce image noise", icon: "waveform.path", steps: ["None", "Weak", "Recommended", "Strong"], key: "denoise"),
    Tool(name: "Auto adjust", icon: "wand.and.stars", steps: ["None", "On"], key: "auto"),
    Tool(name: "Stabilize", icon: "camera.metering.center.weighted", steps: ["None", "Minimal cropping", "Recommended", "Most stable"], key: "stabilize"),
    Tool(name: "Optical flow", icon: "wind", steps: ["None", "30", "50", "60"], key: "flow"),
    Tool(name: "Super resolution", icon: "arrow.up.left.and.arrow.down.right", steps: ["None", "2K", "4K"], key: "superRes"),
    Tool(name: "Remove flickers", icon: "light.max", steps: ["None", "Weak", "Recommended", "Strong"], key: "deflicker"),
  ]

  /// Stabilize's steps (None, Minimal cropping, Recommended, Most stable), shared with the clip row's shortcut.
  static var stabilizeSteps: [String] { tools.first { $0.key == "stabilize" }!.steps }

  /// Tools that need more than one frame: nothing for them to do on a photo.
  static let acrossFrames: Set<String> = ["stabilize", "flow", "deflicker"]

  /// Each tool's step for the clip (0: None).
  let level: (String) -> Int
  /// While Stabilize or Remove flickers looks at the clip: how far, 0…1.
  let analysing: Double?
  /// A photo: the tools that work across frames are greyed.
  var photo = false
  /// Tools left off (an overlay's: Optical flow, which makes frames between its footage's own).
  var hidden: Set<String> = []
  let set: (String, Int) -> Void
  let enhance: () -> Void
  let reset: () -> Void
  /// What to say under a tool's steps (Super resolution's: whether it adds detail to this clip when saved, or only
  /// sharpens it, and why: SuperScaler.note), asked when the tool is picked or its step changes.
  var note: (String) async -> String? = { _ in nil }
  /// What the note depends on besides the tool and its step (the clip, its crop, the export size): asked again on a change.
  var noteID = ""
  @State private var chosen: String?
  @State private var noteText: String?

  var body: some View {
    VStack(spacing: 12) {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 10) {
          button("Enhance", "wand.and.rays", on: false, set: ["enhance", "denoise", "auto"].allSatisfy { level($0) > 0 }) { chosen = nil; enhance() }
          Rectangle().fill(VA.text.opacity(0.25)).frame(width: 1, height: 34).padding(.horizontal, 4).padding(.bottom, 26)
          ForEach(Self.tools.filter { !hidden.contains($0.key) }) { t in
            button(t.name, t.icon, on: chosen == t.key, set: level(t.key) > 0) { chosen = t.key }
              .disabled(photo && Self.acrossFrames.contains(t.key))
              .opacity(photo && Self.acrossFrames.contains(t.key) ? 0.35 : 1)
          }
        }
        .padding(.horizontal, 16)
      }
      if let analysing {
        VStack(spacing: 6) {
          ProgressView(value: analysing).tint(VA.gold)
          Text("Looking at the clip…").font(.caption).foregroundStyle(VA.dim)
        }
        .padding(.horizontal, 28)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("timeline.qualityAnalysing")
      } else if let t = Self.tools.first(where: { $0.key == chosen }) {
        StepSlider(title: t.name, steps: t.steps, value: level(t.key)) { set(t.key, $0) }
          .padding(.horizontal, 20)
        if let noteText, level(t.key) > 0 {
          Text(noteText).font(.caption).foregroundStyle(VA.dim).multilineTextAlignment(.center)
            .padding(.horizontal, 24)
            .accessibilityIdentifier("timeline.qualityNote")
        }
      } else {
        Color.clear.frame(height: 44)
      }
      HStack {
        Button(action: reset) { Label("Reset", systemImage: "arrow.counterclockwise") }
          .accessibilityIdentifier("timeline.qualityReset")
        Spacer()
      }
      .font(.footnote).foregroundStyle(VA.text)
      .padding(.horizontal, 16)
    }
    .padding(.top, 10)
    .task(id: "\(chosen ?? "")|\(chosen.map(level) ?? 0)|\(noteID)") { noteText = nil; if let chosen { noteText = await note(chosen) } }
  }

  private func button(_ title: String, _ icon: String, on: Bool, set: Bool, _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
      VStack(spacing: 5) {
        Image(systemName: icon).font(.system(size: 18))
          .frame(width: 46, height: 46)
          .overlay { Circle().stroke(VA.text.opacity(0.25), lineWidth: 1) }
          .foregroundStyle(on ? VA.gold : VA.text)
        Text(title).font(.caption2).foregroundStyle(on ? VA.gold : VA.text).lineLimit(1).fixedSize()
        Circle().fill(set ? (on ? VA.gold : VA.dim) : .clear).frame(width: 4, height: 4)
      }
      .frame(minWidth: 52)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(title + (set ? ", on" : ""))
    .accessibilityAddTraits(on ? .isSelected : [])
    .accessibilityIdentifier("timeline.quality." + title)
  }
}

/// The clip row's Stabilize: Video quality's Stabilize steps alone on one slider, the title and ✓ under it. It sets the
/// same field as Video quality (`setQuality("stabilize", …)`), so both always show the same step; the first pick looks
/// at the clip, with Video quality's progress bar in the slider's place.
struct StabilizePanel: View {
  let level: Int
  let analysing: Double?
  let set: (Int) -> Void
  let done: () -> Void

  var body: some View {
    VStack(spacing: 0) {
      Spacer(minLength: 0)
      if let analysing {
        VStack(spacing: 6) {
          ProgressView(value: analysing).tint(VA.gold)
          Text("Looking at the clip…").font(.caption).foregroundStyle(VA.dim)
        }
        .padding(.horizontal, 28)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("timeline.qualityAnalysing")
      } else {
        StepSlider(title: "Stabilize", steps: QualityControls.stabilizeSteps, value: level, change: set)
          .padding(.horizontal, 20)
      }
      Spacer(minLength: 0)
      Rectangle().fill(VA.line).frame(height: 1)
      ZStack {
        Text("Stabilize").font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
        Button(action: done) {
          Image(systemName: "checkmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(VA.text).frame(width: 44, height: 44)
        }
        .accessibilityLabel("Done")
        .accessibilityIdentifier("timeline.stabilizeDone")
        .frame(maxWidth: .infinity, alignment: .trailing)
      }
      .padding(.horizontal, 12).padding(.bottom, 4)
    }
    .background(VA.card)
    .clipShape(UnevenRoundedRectangle())
  }
}

/// A stepped slider: a stop for each step, its name under it; a drag or a tap snaps to the nearest.
struct StepSlider: View {
  let title: String
  let steps: [String]
  let value: Int
  let change: (Int) -> Void
  @State private var dragging: Int?

  var body: some View {
    let shown = dragging ?? value
    VStack(spacing: 8) {
      GeometryReader { geo in
        let w = geo.size.width - 20, x = { (i: Int) in 10 + w * CGFloat(i) / CGFloat(max(1, steps.count - 1)) }
        ZStack(alignment: .leading) {
          Capsule().fill(VA.text.opacity(0.18)).frame(height: 3).padding(.horizontal, 10)
          Capsule().fill(VA.gold).frame(width: max(0, x(shown) - 10), height: 3).offset(x: 10)
          ForEach(steps.indices, id: \.self) { i in Circle().fill(VA.text.opacity(0.5)).frame(width: 5, height: 5).offset(x: x(i) - 2.5) }
          Circle().fill(.white).frame(width: 20, height: 20).offset(x: x(shown) - 10)
        }
        .frame(height: geo.size.height)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
          .onChanged { g in dragging = nearest(g.location.x, w) }
          .onEnded { g in let i = nearest(g.location.x, w); dragging = nil; if i != value { change(i) } })
      }
      .frame(height: 24)
      HStack(spacing: 0) {
        ForEach(steps.indices, id: \.self) { i in
          Text(steps[i]).font(.caption2).foregroundStyle(i == shown ? VA.text : VA.dim).lineLimit(1).minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, alignment: i == 0 ? .leading : i == steps.count - 1 ? .trailing : .center)
        }
      }
    }
    .accessibilityElement()
    .accessibilityLabel(title)
    .accessibilityValue(steps[min(steps.count - 1, max(0, shown))])
    .accessibilityAdjustableAction { d in
      let i = min(steps.count - 1, max(0, value + (d == .increment ? 1 : -1)))
      if i != value { change(i) }
    }
    .accessibilityIdentifier("timeline.qualitySteps")
  }

  private func nearest(_ x: CGFloat, _ w: CGFloat) -> Int {
    min(steps.count - 1, max(0, Int(((x - 10) / w * CGFloat(steps.count - 1)).rounded())))
  }
}
