// Speed › Velocity effects in the timeline editor's Speed panel: a row of tiles, None and the looks (Velocity.effects:
// Flash, Blur shake, Fade blur, Rainbow), each the clip's own frame with its look. A tap finds the beats of the sound on
// the lane on the device ("Applying… n%", then "Effect applied"): the clip speeds up and slows down round each beat and
// the look lands on it. The picked tile shows a sliders icon; tapping it again opens Adjust: Refresh, Music source, Beat
// frequency, Speed and Intensity. Each change is one undo step.
import SwiftUI
import VideoAgentCore

struct VelocityPanel: View {
  let model: TimelineEditorModel
  let index: Int
  /// On an overlay: `index` is the overlay's, and the model's velocity functions go to it.
  var overlay = false
  @State private var adjusting = false
  /// The sliders' values while dragged (set when let go).
  @State private var frequency = 5.0
  @State private var speed = 0.5
  @State private var intensity = 0.5

  private var piece: TimelineCut.Piece? { model.speedSubject(index, overlay: overlay) }
  private var current: VelocityEffect? { piece?.velocity }

  var body: some View {
    Group {
      if adjusting, let v = current { adjust(v) } else { tiles }
    }
    .onChange(of: current?.kind) { _, k in if k == nil { adjusting = false } }
    // what the clip took (a Speed that would make a very short clip too short takes the nearest one that doesn't)
    .onChange(of: current?.speed) { _, _ in if let v = current { speed = v.speedSetting } }
    .onChange(of: current?.frequency) { _, _ in if let v = current { frequency = Double(v.frequencySetting) } }
  }

  // MARK: The tiles

  private var tiles: some View {
    VStack(spacing: 8) {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(alignment: .top, spacing: 10) {
          tile(nil, "None")
          ForEach(Velocity.effects, id: \.kind) { e in tile(e.kind, e.title) }
        }
        .padding(.horizontal, 16).padding(.top, 18).padding(.bottom, 18)
      }
    }
    .frame(maxHeight: .infinity, alignment: .top)
  }

  private func tile(_ kind: String?, _ title: String) -> some View {
    let on = current?.kind == kind
    return Button {
      if on, kind != nil { open() } else { model.pickVelocity(kind) }
    } label: {
      VStack(spacing: 6) {
        ZStack {
          RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.08))
          if let kind {
            if let img = model.velocityThumb(kind) {
              Image(uiImage: img).resizable().scaledToFill().frame(width: 64, height: 64).clipped()
            }
            if on {
              Color.black.opacity(0.45)
              Image(systemName: "slider.horizontal.3").font(.system(size: 20, weight: .semibold)).foregroundStyle(.white)
            }
          } else {
            Image(systemName: "nosign").font(.system(size: 22, weight: .medium)).foregroundStyle(VA.text)
          }
        }
        .frame(width: 64, height: 64)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(on ? VA.text : .clear, lineWidth: 2))
        Text(title).font(.caption).foregroundStyle(on ? VA.text : VA.dim).lineLimit(1).fixedSize()
      }
    }
    .buttonStyle(.plain)
    .accessibilityLabel(on && kind != nil ? "\(title), adjust" : title)
    .accessibilityAddTraits(on ? .isSelected : [])
    .accessibilityIdentifier("timeline.velocity." + (kind ?? "none"))
  }

  private func open() {
    guard let v = current else { return }
    frequency = Double(v.frequencySetting); speed = v.speedSetting; intensity = v.strength
    adjusting = true
  }

  // MARK: Adjust

  private func adjust(_ v: VelocityEffect) -> some View {
    VStack(spacing: 0) {
      ZStack {
        Text("Adjust").font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
        HStack {
          Button { model.refreshVelocity() } label: {
            Label("Refresh", systemImage: "arrow.clockwise").font(.footnote.weight(.medium)).foregroundStyle(VA.text)
              .frame(minHeight: 36)
          }
          .accessibilityIdentifier("timeline.velocityRefresh")
          Spacer()
          Button { adjusting = false } label: {
            Image(systemName: "chevron.down.circle").font(.system(size: 20)).foregroundStyle(VA.text).frame(width: 40, height: 36)
          }
          .accessibilityLabel("Close Adjust")
          .accessibilityIdentifier("timeline.velocityAdjustClose")
        }
      }
      .padding(.horizontal, 12).padding(.top, 6)
      ScrollView(.vertical, showsIndicators: false) {
        VStack(spacing: 10) {
          HStack {
            Text("Music source").font(.subheadline).foregroundStyle(VA.text)
            Spacer()
            let sources = model.velocitySources(index, overlay: overlay)
            Menu {
              ForEach(sources, id: \.id) { s in
                Button { model.adjustVelocity(source: s.id) } label: {
                  if s.id == v.source { Label(s.title, systemImage: "checkmark") } else { Text(s.title) }
                }
              }
            } label: {
              HStack(spacing: 8) {
                Text(sources.first { $0.id == v.source }?.title ?? "Sound").lineLimit(1)
                Image(systemName: "chevron.down").font(.caption.weight(.bold))
              }
              .font(.subheadline.weight(.medium)).foregroundStyle(VA.text)
              .padding(.horizontal, 12).frame(minWidth: 140, minHeight: 34)
              .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
            }
            .accessibilityIdentifier("timeline.velocitySource")
          }
          row("Beat frequency", value: $frequency, range: 1...5, step: 1, id: "timeline.velocityFrequency") { model.adjustVelocity(frequency: Int(frequency.rounded())) }
          row("Speed", value: $speed, range: 0...1, step: 0.01, id: "timeline.velocitySpeed") { model.adjustVelocity(speed: speed) }
          row("Intensity", value: $intensity, range: 0...1, step: 0.01, id: "timeline.velocityIntensity") { model.adjustVelocity(intensity: intensity) }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
      }
    }
  }

  /// A setting's slider: let go, it's set (one undo step).
  private func row(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double, id: String, set: @escaping () -> Void) -> some View {
    HStack(spacing: 12) {
      Text(title).font(.subheadline).foregroundStyle(VA.text).frame(width: 118, alignment: .leading)
      Slider(value: value, in: range, step: step) { editing in if !editing { set() } }
        .tint(VA.gold)
        .background {
          if step == 1 {
            HStack(spacing: 0) {
              ForEach(0..<5, id: \.self) { k in
                if k > 0 { Spacer(minLength: 0) }
                Capsule().fill(Color.white.opacity(0.35)).frame(width: 2, height: 8)
              }
            }
            .padding(.horizontal, 13)
            .allowsHitTesting(false)
          }
        }
        .accessibilityIdentifier(id)
        .accessibilityValue(step == 1 ? "\(Int(value.wrappedValue.rounded())) of 5" : "\(Int((value.wrappedValue * 100).rounded()))")
    }
  }
}

/// "Applying… n%" over the preview while the beats are found, with × to stop.
struct VelocityApplyingCard: View {
  let progress: Double
  let cancel: () -> Void

  var body: some View {
    VStack(spacing: 10) {
      Image(systemName: "metronome").font(.system(size: 26)).foregroundStyle(.white)
      Text("Applying… \(Int((progress * 100).rounded()))%").font(.subheadline.monospacedDigit()).foregroundStyle(.white)
    }
    .frame(width: 170, height: 150)
    .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 12))
    .overlay(alignment: .topTrailing) {
      Button(action: cancel) {
        Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).frame(width: 34, height: 34)
      }
      .accessibilityLabel("Stop applying")
      .accessibilityIdentifier("timeline.velocityCancel")
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("timeline.velocityApplying")
  }
}

/// The card when a velocity effect is picked with no sound on the lane: Add sound (`add`) or Cancel.
struct VelocityNeedsSoundCard: View {
  let add: () -> Void
  let cancel: () -> Void

  var body: some View {
    VStack(spacing: 14) {
      Text("To apply velocity, add sounds to the video.").font(.subheadline).foregroundStyle(.black).multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
      Button(action: add) {
        Text("Add sound").font(.subheadline.weight(.semibold)).foregroundStyle(.black).frame(maxWidth: .infinity, minHeight: 40)
          .background(VA.gold, in: RoundedRectangle(cornerRadius: 8))
      }
      .accessibilityIdentifier("timeline.velocityAddSound")
      Button("Cancel", action: cancel).font(.subheadline).foregroundStyle(.gray)
        .accessibilityIdentifier("timeline.velocityNeedsSoundCancel")
    }
    .padding(18)
    .frame(width: 270)
    .background(.white, in: RoundedRectangle(cornerRadius: 14))
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("timeline.velocityNeedsSound")
  }
}
