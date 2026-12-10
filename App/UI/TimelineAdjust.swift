// The timeline editor's Adjust panel: Smart · Customize over a scrolling row of round tools (first the Smart tools: Auto
// adjust and Color correction work their numbers out from the clip when tapped, their slider the strength, and Color
// match opens a screen; HSL, Graphs and Color wheel, after Clarity, open screens of their own: TimelineAdjustScreens),
// one slider for the chosen tool (−50…50 from the middle, or 0…100 from the left, the number over the knob while it's
// dragged; nothing until a tool is chosen), Reset and Apply to all. Each drag is one undo step and the preview follows it live. The numbers become
// grade fields (Adjust, in VideoAgentCore).
import SwiftUI
import VideoAgentCore

struct AdjustControls: View {
  /// The clip's Adjust, as grade fields.
  let values: [String: Double]
  /// The clip's HSL, curves and wheels (Adjust.mapKeys).
  let maps: [String: [String: [Double]]]
  @Binding var tool: Int?
  /// Auto adjust ("auto") or Color correction ("correct") while chosen.
  @Binding var smartTool: String?
  @Binding var screen: AdjustScreen?
  /// Auto adjust or Color correction tapped (worked out from the clip if it isn't set), and a new strength. Nil (an
  /// overlay's Adjust): without the Smart tools (and Color match's screen).
  let pickSmart: ((String) -> Void)?
  /// Whether the HSL, Graphs and Color wheel screens are in the row, after Clarity; nil: with the Smart tools.
  var screens: Bool? = nil
  let setSmart: (String, Double, Bool) -> Void
  /// A grade field's new value (nil: unset); `editing` while the drag lasts.
  let set: (String, Double?, Bool) -> Void
  let reset: () -> Void
  /// Nil: no Apply to all (an overlay's).
  let applyToAll: (() -> Void)?
  /// Optional callbacks (default nil).
  var setMap: ((_ key: String, _ name: String, _ v: [Double], _ resting: [Double], _ editing: Bool) -> Void)? = nil
  var resetMap: ((_ key: String, _ only: String?) -> Void)? = nil
  var applyPreset: ((_ values: [String: Double], _ maps: [String: [String: [Double]]]) -> Void)? = nil
  var presetNone: (() -> Void)? = nil
  var presetDone: (() -> Void)? = nil
  var matchRef: UIImage? = nil
  var pickMatch: (() -> Void)? = nil
  var onCompare: ((Bool) -> Void)? = nil
  var say: ((String) -> Void)? = nil

  static let icons = ["Brightness": "sun.max", "Contrast": "circle.lefthalf.filled", "Saturation": "drop", "Brilliance": "sparkles",
                      "Sharpen": "triangle", "Clarity": "triangle.lefthalf.filled", "Highlights": "circle.tophalf.filled",
                      "Shadows": "circle.bottomhalf.filled", "Whites": "square", "Blacks": "square.fill", "Temp": "thermometer.medium",
                      "Hue": "paintpalette", "Fade": "circle.dashed", "Vignette": "circle.square", "Grain": "circle.grid.3x3"]

  var body: some View {
    classicBody
  }

  @ViewBuilder private var classicBody: some View {
    let smart = maps["smart"] ?? [:]
    VStack(spacing: 12) {
      ScrollViewReader { row in
        if pickSmart != nil {
        HStack(spacing: 18) {
          Button("Smart") { withAnimation { row.scrollTo("smart", anchor: .leading) } }
            .frame(minHeight: 44).contentShape(Rectangle())
            .accessibilityIdentifier("timeline.adjustSmart")
          Button("Customize") { withAnimation { row.scrollTo(0, anchor: .leading) } }
            .frame(minHeight: 44).contentShape(Rectangle())
            .accessibilityIdentifier("timeline.adjustCustomize")
          Spacer()
        }
        .font(.subheadline).foregroundStyle(VA.text)
        .padding(.horizontal, 16)
        }
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 10) {
            if pickSmart != nil {
              smartButton("Auto adjust", "auto", "wand.and.stars", smart).id("smart")
              screenButton(.match)
              smartButton("Color correction", "correct", "drop.halffull", smart)
              Rectangle().fill(VA.text.opacity(0.25)).frame(width: 1, height: 34).padding(.horizontal, 4).padding(.bottom, 26)
            }
            ForEach(Adjust.tools.indices, id: \.self) { i in
              toolButton(i).id(i)
              if screens ?? (pickSmart != nil), Adjust.tools[i].name == "Clarity" { ForEach([AdjustScreen.hsl, .graphs, .wheel], id: \.self) { screenButton($0) } }
            }
          }
          .padding(.horizontal, 16)
        }
      }
      if let st = smartTool {
        AdjustSlider(tool: Adjust.Tool(name: st == "auto" ? "Auto adjust" : "Color correction", key: "smart", centred: false),
                     value: ((smart[st]?.first ?? 0) * 100).rounded()) { v, editing in setSmart(st, v / 100, editing) }
          .padding(.horizontal, 28)
      } else {
        AdjustSlider(tool: tool.map { Adjust.tools[$0] }, value: tool.map { Adjust.tools[$0].slider(values[Adjust.tools[$0].key]) } ?? 0) { v, editing in
          guard let t = tool.map({ Adjust.tools[$0] }) else { return }
          set(t.key, t.grade(v), editing)
        }
        .padding(.horizontal, 28)
      }
      // one line each, the row scrolling when larger text makes it wider than the screen
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 18) {
          Button(action: reset) { Label("Reset", systemImage: "arrow.counterclockwise").lineLimit(1).fixedSize() }
            .frame(minHeight: 44).contentShape(Rectangle())
            .accessibilityIdentifier("timeline.adjustReset")
          if let applyToAll {
            Button(action: applyToAll) { Label("Apply to all", systemImage: "square.stack.3d.up").lineLimit(1).fixedSize() }
              .frame(minHeight: 44).contentShape(Rectangle())
              .accessibilityIdentifier("timeline.adjustApplyAll")
          }
        }
        .padding(.horizontal, 16)
      }
      .font(.footnote).foregroundStyle(VA.text)
    }
  }

  private func smartButton(_ title: String, _ name: String, _ icon: String, _ smart: [String: [Double]]) -> some View {
    let on = smartTool == name, set = smart[name] != nil
    return Button { tool = nil; smartTool = name; pickSmart?(name) } label: {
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
    .accessibilityLabel(title + (set ? ", changed" : ""))
    .accessibilityAddTraits(on ? .isSelected : [])
    .accessibilityIdentifier("timeline.adjust." + title)
  }

  private func screenButton(_ s: AdjustScreen) -> some View {
    let set = s == .match ? maps["smart"]?["match"] != nil : maps[s.key] != nil
    return Button { screen = s } label: {
      VStack(spacing: 5) {
        Image(systemName: s.icon).font(.system(size: 18))
          .frame(width: 46, height: 46)
          .overlay { Circle().stroke(VA.text.opacity(0.25), lineWidth: 1) }
          .foregroundStyle(VA.text)
        Text(s.rawValue).font(.caption2).foregroundStyle(VA.text).lineLimit(1).fixedSize()
        Circle().fill(set ? VA.dim : .clear).frame(width: 4, height: 4)
      }
      .frame(minWidth: 52)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(s.rawValue + (set ? ", changed" : ""))
    .accessibilityIdentifier("timeline.adjust." + s.rawValue)
  }

  private func toolButton(_ i: Int) -> some View {
    let t = Adjust.tools[i], on = tool == i, set = values[t.key] != nil
    return Button { smartTool = nil; tool = i } label: {
      VStack(spacing: 5) {
        Image(systemName: Self.icons[t.name] ?? "slider.horizontal.3").font(.system(size: 18))
          .frame(width: 46, height: 46)
          .overlay { Circle().stroke(VA.text.opacity(0.25), lineWidth: 1) }
          .foregroundStyle(on ? VA.gold : VA.text)
        Text(t.name).font(.caption2).foregroundStyle(on ? VA.gold : VA.text).lineLimit(1).fixedSize()
        Circle().fill(set ? (on ? VA.gold : VA.dim) : .clear).frame(width: 4, height: 4)
      }
      .frame(minWidth: 52)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(t.name + (set ? ", changed" : ""))
    .accessibilityAddTraits(on ? .isSelected : [])
    .accessibilityIdentifier("timeline.adjust." + t.name)
  }
}

/// Adjust's slider: from the middle (−50…50) or from the left (0…100), whole numbers, the number over the knob while
/// it's dragged. Off (grey, at 0) until a tool is chosen.
struct AdjustSlider: View {
  let tool: Adjust.Tool?
  let value: Double
  var id = "timeline.adjustSlider"
  let change: (Double, Bool) -> Void
  @State private var dragging = false
  private let knob: CGFloat = 22

  private var lo: Double { tool?.centred == false ? 0 : -50 }
  private var hi: Double { tool?.centred == false ? 100 : 50 }

  var body: some View {
    GeometryReader { geo in
      let w = geo.size.width - knob
      let x = { (v: Double) in knob / 2 + w * CGFloat((v - lo) / (hi - lo)) }
      let reading = { (xPos: CGFloat) in min(hi, max(lo, (lo + Double((xPos - knob / 2) / max(1, w)) * (hi - lo)).rounded())) }
      let zero = x(tool?.centred == false ? 0 : 0)
      ZStack(alignment: .leading) {
        Capsule().fill(VA.text.opacity(0.18)).frame(height: 3).padding(.horizontal, knob / 2)
        if tool != nil {
          Capsule().fill(VA.gold).frame(width: abs(x(value) - zero), height: 3).offset(x: min(x(value), zero))
          if tool?.centred == true { Circle().fill(VA.text.opacity(0.6)).frame(width: 4, height: 4).offset(x: zero - 2) }
        }
        Circle().fill(tool == nil ? VA.dim : .white).frame(width: knob, height: knob).offset(x: x(value) - knob / 2)
        if dragging {
          Text("\(Int(value))").font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(.black)
            .padding(.horizontal, 6).padding(.vertical, 2).background(.white, in: Capsule())
            .fixedSize().position(x: x(value), y: -14)
        }
      }
      .frame(height: geo.size.height)
      .contentShape(Rectangle())
      .gesture(
        DragGesture(minimumDistance: 0)
          .onChanged { g in
            guard tool != nil else { return }
            dragging = true
            change(reading(g.location.x), true)
          }
          .onEnded { g in
            guard tool != nil else { return }
            dragging = false
            change(reading(g.location.x), false)
          }
      )
    }
    .frame(height: 30)
    .disabled(tool == nil)
    .accessibilityElement()
    .accessibilityLabel(tool?.name ?? "Adjust")
    .accessibilityValue("\(Int(value))")
    .accessibilityAdjustableAction { d in
      guard tool != nil else { return }
      change(min(hi, max(lo, value + (d == .increment ? 5 : -5))), false)
    }
    .accessibilityIdentifier(id)
  }
}
