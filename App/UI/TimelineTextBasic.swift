// A selected text's Basic: Position (an X and a Y ruler), Zoom and Rotate tabs over ticks that slide under a fixed mark,
// with the number beside them, and Reset and ✓. Live while it's dragged, one undo step a drag; Position is in thousandths
// of the frame's width and height from the middle, Y down (PositionUnits), Zoom a percent of a new text's size.
import SwiftUI
import VideoAgentCore

struct TextBasicPanel: View {
  let model: TimelineEditorModel
  /// The text's id in the shared gesture (TimelineLayerBox).
  let id: String
  let done: () -> Void
  enum Tab: String, CaseIterable { case position = "Position", zoom = "Zoom", rotate = "Rotate" }
  @State private var tab = Tab.position

  var body: some View {
    let place = model.layerPlace(id) ?? LayerPlace(x: 0.5, y: 0.5, size: model.newTextSize, rotate: 0)
    let W = Double(model.frameSize.width), H = Double(model.frameSize.height)
    VStack(spacing: 0) {
      HStack(spacing: 18) {
        ForEach(Tab.allCases, id: \.self) { k in
          Button { tab = k } label: {
            Text(k.rawValue).font(.subheadline.weight(.semibold)).foregroundStyle(tab == k ? VA.text : VA.dim)
              .padding(.vertical, 8)
              .overlay(alignment: .bottom) { if tab == k { Capsule().fill(VA.gold).frame(width: 18, height: 2) } }
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(tab == k ? .isSelected : [])
          .accessibilityIdentifier("timeline.textBasicTab.\(k.rawValue.lowercased())")
        }
        Spacer()
      }
      .padding(.horizontal, 16)
      Rectangle().fill(VA.line).frame(height: 1)
      switch tab {
      case .position:
        // (in thousandths of the frame's width and height, Y down: PositionUnits; the reach extends to match LayerReach so
        // a wide zoomed title can slide wholly off either edge)
        let across = PositionUnits.across
        let words = model.textBlock(id, placeholder: TimelineTexts.placeholder).map { Graphics.textBounds($0, frameW: Int(W)) } ?? .zero
        let half = 0.5 * hypot(Double(words.width), Double(words.height)) + 0.02 * W
        let reachX = min(TimelineCut.largestZoom, max(1.0, 0.5 + max(0.25, half / max(1, W))))
        let reachY = min(TimelineCut.largestZoom, max(1.0, 0.5 + max(0.25, half / max(1, H))))
        TickRuler(name: "X", id: "x", value: PositionUnits.shown((place.x - 0.5) * W, y: false, width: W, height: H), range: (-reachX * across)...(reachX * across), perUnit: 0.25 * W / across, major: 100, minor: 20, format: { "\(Int($0.rounded()))" },
                  began: began, changed: { v in change { $0.x = 0.5 + PositionUnits.pixels(v, y: false, width: W, height: H) / W } }, ended: { ended("Move") })
        TickRuler(name: "Y", id: "y", value: PositionUnits.shown((place.y - 0.5) * H, y: true, width: W, height: H), range: (-reachY * across)...(reachY * across), perUnit: 0.15 * H / across, major: 100, minor: 20, format: { "\(Int($0.rounded()))" },
                  began: began, changed: { v in change { $0.y = 0.5 + PositionUnits.pixels(v, y: true, width: W, height: H) / H } }, ended: { ended("Move") })
      case .zoom:
        let unit = model.newTextSize / 100
        TickRuler(name: "Zoom", id: "zoom", value: place.size / unit, range: (TimelineCut.textSizes.lowerBound / unit)...(TimelineCut.textSizes.upperBound / unit), perUnit: 2, major: 50, minor: 10, format: { "\(Int($0.rounded()))%" },
                  began: began, changed: { v in change { $0.size = v * unit } }, ended: { ended("Size") })
      case .rotate:
        TickRuler(name: "Rotate", id: "rotate", value: place.rotate, range: -180...180, perUnit: 3, major: 45, minor: 15, format: { "\(Int($0.rounded()))°" },
                  began: began, changed: { v in change { $0.rotate = v } }, ended: { ended("Turn") })
      }
      Spacer(minLength: 0)
      HStack {
        Button {                                            // one step: back to the middle, a new text's size, no turn
          model.beginLayerGesture()
          change { $0.x = 0.5; $0.y = 0.5; $0.size = model.newTextSize; $0.rotate = 0 }
          model.clearTextWrap(id)
          model.endLayerGesture("Move")
        } label: {
          Label("Reset", systemImage: "arrow.counterclockwise").font(.footnote.weight(.semibold)).foregroundStyle(VA.text)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("timeline.textBasicReset")
        Spacer()
        Button(action: done) {
          Image(systemName: "checkmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(VA.text).frame(width: 44, height: 44)
        }
        .accessibilityLabel("Done")
        .accessibilityIdentifier("timeline.textBasicDone")
      }
      .padding(.leading, 16).padding(.trailing, 6)
    }
    .background(VA.card)
  }

  private func began() { model.beginLayerGesture() }
  private func ended(_ name: String) { model.endLayerGesture(name) }
  /// The rulers change one number each, so the middle isn't caught and the turn isn't read out over the preview.
  private func change(_ f: (inout LayerPlace) -> Void) {
    guard var p = model.layerPlace(id) else { return }
    f(&p)
    model.setLayerPlace(id, p, part: .size)
  }
}

/// A ruler of ticks sliding under a fixed mark, the number beside it; live as it slides.
struct TickRuler: View {
  let name: String
  let id: String
  let value: Double
  let range: ClosedRange<Double>
  /// Points per unit, and where the long and short ticks fall.
  let perUnit: CGFloat
  let major: Double
  let minor: Double
  let format: (Double) -> String
  let began: () -> Void
  let changed: (Double) -> Void
  let ended: () -> Void
  /// What its accessibility identifier starts with.
  var prefix = "timeline.textBasic."
  /// Its name shown before it, this wide (X and Y show theirs anyway).
  var label: CGFloat? = nil
  /// Vertical breathing room around the ruler row.
  var verticalPadding: CGFloat = 8
  @State private var from: Double?
  @GestureState private var dragging = false

  private func finishDrag() {
    guard from != nil else { return }
    from = nil
    ended()
  }

  var body: some View {
    HStack(spacing: 8) {
      if let w = label ?? (id == "x" || id == "y" ? 14 : nil) {
        Text(name).font(.footnote.weight(.semibold)).foregroundStyle(VA.dim).lineLimit(1).minimumScaleFactor(0.7).frame(width: w, alignment: label == nil ? .center : .leading)
      }
      GeometryReader { geo in
        let mid = geo.size.width / 2
        let first = max(range.lowerBound, value - Double(mid / perUnit)), last = min(range.upperBound, value + Double(mid / perUnit))
        let low = (first / minor).rounded(.up), high = (last / minor).rounded(.down)
        ZStack(alignment: .topLeading) {
          ForEach(Array(stride(from: low, through: high, by: 1)), id: \.self) { k in
            let v = k * minor, long = (v / major).rounded() * major == v
            Rectangle().fill(long ? VA.text : VA.dim).frame(width: long ? 1.5 : 1, height: long ? 16 : 10)
              .position(x: mid + CGFloat(v - value) * perUnit, y: 14)
          }
          Capsule().fill(VA.gold).frame(width: 2.5, height: 24).position(x: mid, y: 14)
        }
        .frame(width: geo.size.width, height: 28)
        .contentShape(Rectangle())
        .gesture(
          DragGesture(minimumDistance: 1)
            .updating($dragging) { _, state, _ in state = true }
            .onChanged { g in
              let start = from ?? value
              if from == nil { from = start; began() }
              changed(min(range.upperBound, max(range.lowerBound, start - Double(g.translation.width / perUnit))))
            }
            .onEnded { _ in finishDrag() }
        )
        .onChange(of: dragging) { _, active in if !active { finishDrag() } }
        .onDisappear { finishDrag() }
      }
      .frame(height: 28)
      .clipped()
      Text(format(value)).font(.caption.monospacedDigit()).foregroundStyle(VA.text).lineLimit(1).minimumScaleFactor(0.75).frame(width: 54, alignment: .trailing)
    }
    .padding(.horizontal, 16).padding(.vertical, verticalPadding)
    .accessibilityElement()
    .accessibilityLabel(name)
    .accessibilityValue(format(value))
    .accessibilityAdjustableAction { d in
      began()
      changed(min(range.upperBound, max(range.lowerBound, value + (d == .increment ? minor : -minor))))
      ended()
    }
    .accessibilityIdentifier(prefix + id)
  }
}
