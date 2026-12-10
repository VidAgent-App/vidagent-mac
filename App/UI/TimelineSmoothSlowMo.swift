// The Smooth slow-mo control, under Speed › Normal's ruler and under Curve's editor: greyed unless the clip is slowed
// somewhere. A menu of the ways, which once on reads "Smooth: <way>" in gold with an × that turns it off. Frames are made between the footage's own
// (SmoothSlowMo in VideoAgentCore); where that happens only in the saved video, a line under the control says so. Free,
// on the device.
import SwiftUI
import VideoAgentCore

struct SmoothSlowMoControl: View {
  /// What's on, nil for off.
  let way: SmoothSlowMo?
  /// Whether the clip is slowed anywhere (the control does nothing otherwise, and is greyed).
  let slowed: Bool
  /// Made in the saved video only (an overlay's): it says so.
  var savedOnly = false
  let set: (SmoothSlowMo?) -> Void

  var body: some View {
    classicBody
  }

  private var classicBody: some View {
    VStack(spacing: 4) {
      HStack(spacing: 0) {
        Menu {
          ForEach(SmoothSlowMo.allCases, id: \.self) { w in
            Button { set(w) } label: {
              if way == w { Label(w.title, systemImage: "checkmark") } else { Text(w.title) }
            }
            .accessibilityIdentifier("timeline.smooth.\(w.rawValue)")
          }
        } label: {
          HStack(spacing: 6) {
            Text(way.map { "Smooth: \($0.title)" } ?? "Smooth slow-mo")
            if way == nil { Image(systemName: "chevron.up").font(.caption2.weight(.bold)) }
          }
          .font(.footnote.weight(.medium))
          .foregroundStyle(!slowed ? VA.dim : way == nil ? VA.text : VA.gold)
          .padding(.leading, 14).padding(.trailing, way == nil ? 14 : 8)
          .frame(height: 34)
        }
        // (opening upwards from the foot of the panel, the system would put the first item next to the button: the
        // order is kept as written)
        .menuOrder(.fixed)
        .accessibilityLabel(way.map { "Smooth slow-mo, \($0.title)" } ?? "Smooth slow-mo")
        .accessibilityIdentifier("timeline.smoothSlowMo")
        if way != nil {
          Rectangle().fill(VA.line).frame(width: 1, height: 16)
          Button { set(nil) } label: {
            Image(systemName: "xmark").font(.caption.weight(.semibold)).foregroundStyle(slowed ? VA.text : VA.dim)
              .frame(width: 34, height: 34)
          }
          .accessibilityLabel("Turn off Smooth slow-mo")
          .accessibilityIdentifier("timeline.smoothOff")
        }
      }
      .background(Color.white.opacity(slowed ? 0.12 : 0.06), in: RoundedRectangle(cornerRadius: 8))
      .opacity(slowed ? 1 : 0.6)
      .disabled(!slowed)
      if way != nil && slowed && savedOnly {
        Text("Smoothed in the saved video").font(.caption2).foregroundStyle(VA.dim)
          .accessibilityIdentifier("timeline.smoothNote")
      }
    }
  }
}
