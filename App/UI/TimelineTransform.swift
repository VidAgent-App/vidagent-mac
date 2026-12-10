// A clip's Transform: the row and its Advanced tabs (with a Back button in Advanced).
import SwiftUI
import VideoAgentCore

struct TransformControls: View {
  let model: TimelineEditorModel
  @Binding var advanced: Bool
  var openCrop: (() -> Void)? = nil
  var done: () -> Void = {}
  enum Tab: String, CaseIterable { case position = "Position", zoom = "Zoom", rotate = "Rotate" }
  @State private var tab = Tab.position

  var body: some View {
    classicSheet
  }

  // MARK: The row and its Advanced tabs

  private var classicSheet: some View {
    let t = model.selectedTransform, W = Double(model.frameSize.width), H = Double(model.frameSize.height)
    return Group {
      if advanced {
        VStack(spacing: 0) {
          HStack(spacing: 14) {
            Button { advanced = false } label: {
              Image(systemName: "chevron.left").font(.system(size: 14, weight: .semibold)).foregroundStyle(VA.text)
                .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back")
            ForEach(Tab.allCases, id: \.self) { k in
              Button { tab = k } label: {
                Text(k.rawValue).font(.subheadline.weight(.semibold)).foregroundStyle(tab == k ? VA.text : VA.dim)
                  .padding(.vertical, 8)
                  .overlay(alignment: .bottom) { if tab == k { Capsule().fill(VA.gold).frame(width: 18, height: 2) } }
              }
              .buttonStyle(.plain)
              .accessibilityAddTraits(tab == k ? .isSelected : [])
              .accessibilityIdentifier("timeline.transformTab.\(k.rawValue.lowercased())")
            }
            Spacer()
          }
          .padding(.horizontal, 12)
          switch tab {
          case .position:
            let reach = max(1, t.zoom ?? 1)
            let across = PositionUnits.across
            ruler("X", "x", PositionUnits.shown(t.x ?? 0, y: false, width: W, height: H), -across * reach...across * reach, perUnit: 0.25 * W / across, major: 100, minor: 20) { "\(Int($0.rounded()))" }
            ruler("Y", "y", PositionUnits.shown(t.y ?? 0, y: true, width: W, height: H), -across * reach...across * reach, perUnit: 0.15 * H / across, major: 100, minor: 20) { "\(Int($0.rounded()))" }
          case .zoom:
            TickRuler(name: "Zoom", id: "zoom", value: (t.zoom ?? 1) * 100, range: 10...(TimelineCut.largestZoom * 100), perUnit: 2, major: 50, minor: 10, format: { "\(Int($0.rounded()))%" },
                      began: {}, changed: { model.setTransform("zoom", $0 / 100, editing: true) }, ended: { model.setTransform("zoom", (model.selectedTransform.zoom ?? 1), editing: false) },
                      prefix: "timeline.transform.")
          case .rotate:
            ruler("Rotate", "rotate", LayerPlace.tidy(t.rotate ?? 0), -180...180, perUnit: 3, major: 45, minor: 15) { "\(Int($0.rounded()))°" }
          }
          Spacer(minLength: 0)
          Rectangle().fill(VA.line).frame(height: 1)
          HStack {
            Button { model.resetTransformAll() } label: {
              Label("Reset", systemImage: "arrow.counterclockwise").font(.footnote.weight(.semibold)).foregroundStyle(VA.text)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("timeline.transformReset")
            Spacer()
            Button(action: done) {
              Image(systemName: "checkmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(VA.text)
                .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Done")
            .accessibilityIdentifier("timeline.transformDone")
          }
          .padding(.leading, 16).padding(.trailing, 8)
        }
        .padding(.top, 2)
      } else {
        HStack(spacing: 0) {
          button("Mirror", "arrow.left.and.right.righttriangle.left.righttriangle.right", on: t.mirror == true) { model.mirrorSelected() }
          button("Rotate", "rotate.right", on: false) { model.turnSelected() }
          button("Advanced", "square.resize", on: false) { advanced = true }
        }
        .padding(.horizontal, 24).padding(.top, 12)
      }
    }
  }

  private func ruler(_ name: String, _ id: String, _ value: Double, _ range: ClosedRange<Double>, perUnit: CGFloat, major: Double, minor: Double, format: @escaping (Double) -> String) -> some View {
    TickRuler(name: name, id: id, value: value, range: range, perUnit: perUnit, major: major, minor: minor, format: format,
              began: {}, changed: { v in model.setTransform(id, pixels(id, v), editing: true) }, ended: { model.setTransform(id, current(id), editing: false) },
              prefix: "timeline.transform.")
  }

  private func pixels(_ id: String, _ v: Double) -> Double {
    let W = Double(model.frameSize.width), H = Double(model.frameSize.height)
    return id == "x" || id == "y" ? PositionUnits.pixels(v, y: id == "y", width: W, height: H) : v
  }

  private func current(_ id: String) -> Double {
    let t = model.selectedTransform
    switch id { case "x": return t.x ?? 0; case "y": return t.y ?? 0; default: return LayerPlace.tidy(t.rotate ?? 0) }
  }

  private func button(_ title: String, _ icon: String, on: Bool, _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
      VStack(spacing: 5) {
        Image(systemName: icon).font(.system(size: 19)).frame(height: 22)
        Text(title).font(.caption2)
      }
      .foregroundStyle(on ? VA.gold : VA.text).frame(maxWidth: .infinity, minHeight: 52)
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(on ? .isSelected : [])
    .accessibilityIdentifier("timeline.transform." + title)
  }
}
