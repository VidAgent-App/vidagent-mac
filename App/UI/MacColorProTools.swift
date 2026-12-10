// Color, audio EQ and creative recents tools for the Mac inspector:
// - MacInlineHistogramView: live 64-bin RGB + Luma Histogram directly inside the Inspector Adjust tab (computed off-main
//   from `model.scopeFrame`, zero CPU when collapsed).
// - MacCameraLogProfile: starting looks for flat (Log, HLG) footage, made of Adjust's sliders and a Luma tone curve, so
//   a clip keeps them as any Adjust and they draw the same everywhere.
// - MacAudioEQCard: a drawn four-point curve and six presets, each one of the voice filters that is EQ alone
//   (VoiceFilters), with a button that puts a volume keyframe at the playhead or takes it off.
// - MacCreativeRecents: persisted MRU list powering a "Recents" tab on Effects, Filters & Transitions.
import CoreGraphics
import Foundation
import Observation
import SwiftUI
import VideoAgentCore

// MARK: - Live Inline RGB + Luma Histogram

struct MacHistogramData: Sendable, Equatable {
  let red: [Float]
  let green: [Float]
  let blue: [Float]
  let luma: [Float]
  let clippedLowPct: Double
  let clippedHighPct: Double

  static func compute(from cgImage: CGImage, bins: Int = 64) -> MacHistogramData? {
    let w = min(144, max(16, cgImage.width))
    let h = min(96, max(16, cgImage.height))
    let bytesPerRow = w * 4
    var pixels = [UInt8](repeating: 0, count: bytesPerRow * h)
    let cs = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
      data: &pixels,
      width: w,
      height: h,
      bitsPerComponent: 8,
      bytesPerRow: bytesPerRow,
      space: cs,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    ) else { return nil }
    ctx.interpolationQuality = .low
    ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))

    var rCounts = [Int](repeating: 0, count: bins)
    var gCounts = [Int](repeating: 0, count: bins)
    var bCounts = [Int](repeating: 0, count: bins)
    var yCounts = [Int](repeating: 0, count: bins)
    let total = w * h
    var lowClip = 0
    var highClip = 0
    let scale = Double(bins - 1) / 255.0

    for i in stride(from: 0, to: pixels.count, by: 4) {
      let r = Int(pixels[i])
      let g = Int(pixels[i + 1])
      let b = Int(pixels[i + 2])
      let y = (54 * r + 183 * g + 19 * b) >> 8
      rCounts[min(bins - 1, Int(Double(r) * scale))] += 1
      gCounts[min(bins - 1, Int(Double(g) * scale))] += 1
      bCounts[min(bins - 1, Int(Double(b) * scale))] += 1
      yCounts[min(bins - 1, Int(Double(y) * scale))] += 1
      if y <= 4 { lowClip += 1 }
      if y >= 250 { highClip += 1 }
    }

    // Ignore extreme edge spikes when normalizing so midtone shape stays readable.
    let innerPeak = max(
      1,
      (2..<(bins - 2)).reduce(1) { acc, idx in
        max(acc, rCounts[idx], gCounts[idx], bCounts[idx], yCounts[idx])
      }
    )
    let norm = Float(innerPeak)
    func normalize(_ arr: [Int]) -> [Float] {
      arr.map { min(1.0, Float($0) / norm) }
    }
    return MacHistogramData(
      red: normalize(rCounts),
      green: normalize(gCounts),
      blue: normalize(bCounts),
      luma: normalize(yCounts),
      clippedLowPct: Double(lowClip) * 100.0 / Double(max(1, total)),
      clippedHighPct: Double(highClip) * 100.0 / Double(max(1, total))
    )
  }
}

struct MacInlineHistogramView: View {
  let model: TimelineEditorModel
  let desktop: MacEditorState

  @AppStorage("mac.inspectorShowHistogram") private var expanded = true
  @State private var data: MacHistogramData?

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 6) {
        Button {
          withAnimation(.snappy(duration: 0.16)) { expanded.toggle() }
        } label: {
          HStack(spacing: 5) {
            Image(systemName: expanded ? "chevron.down" : "chevron.right")
              .font(.system(size: 8.5, weight: .bold))
              .foregroundStyle(MacTheme.textMuted)
              .frame(width: 10)
            Text("RGB Histogram")
              .font(.system(size: 11, weight: .semibold))
              .foregroundStyle(MacTheme.textPrimary)
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)

        Spacer()

        if expanded, let d = data {
          HStack(spacing: 6) {
            if d.clippedLowPct >= 1.5 {
              HStack(spacing: 3) {
                Circle().fill(Color.blue.opacity(0.9)).frame(width: 5, height: 5)
                Text(String(format: "%.0f%%", d.clippedLowPct))
                  .font(.system(size: 9, weight: .medium).monospacedDigit())
                  .foregroundStyle(MacTheme.textMuted)
              }
              .help("Crushed shadows")
            }
            if d.clippedHighPct >= 1.5 {
              HStack(spacing: 3) {
                Circle().fill(Color(red: 1.0, green: 0.34, blue: 0.34)).frame(width: 5, height: 5)
                Text(String(format: "%.0f%%", d.clippedHighPct))
                  .font(.system(size: 9, weight: .medium).monospacedDigit())
                  .foregroundStyle(MacTheme.textMuted)
              }
              .help("Clipped highlights")
            }
          }
        }
      }

      if expanded {
        Canvas { ctx, size in
          // Subtle 25 / 50 / 75 IRE vertical graticules
          for step in [0.25, 0.5, 0.75] {
            let x = size.width * step
            var grid = Path()
            grid.move(to: CGPoint(x: x, y: 0))
            grid.addLine(to: CGPoint(x: x, y: size.height))
            ctx.stroke(grid, with: .color(.white.opacity(0.08)), lineWidth: 1)
          }
          guard let d = data else { return }
          drawChannel(d.red, color: Color(red: 1.0, green: 0.28, blue: 0.28), in: &ctx, size: size)
          drawChannel(d.green, color: Color(red: 0.24, green: 0.90, blue: 0.44), in: &ctx, size: size)
          drawChannel(d.blue, color: Color(red: 0.28, green: 0.58, blue: 1.0), in: &ctx, size: size)
          drawLumaOutline(d.luma, in: &ctx, size: size)
        }
        .frame(height: 64)
        .frame(maxWidth: .infinity)
        .background(Color(red: 0.08, green: 0.085, blue: 0.095), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(MacTheme.subtleLine, lineWidth: 1))
        .accessibilityIdentifier("mac.inspector.histogram")
        .task(id: expanded) {
          guard expanded else { return }
          var lastKey = ""
          while !Task.isCancelled {
            if model.cut.pieces.isEmpty {
              data = nil
              try? await Task.sleep(for: .milliseconds(300))
              continue
            }
            let sampleT = (desktop.skimEnabled ? desktop.skimTime : nil) ?? model.time
            let bucket = Int((sampleT * (model.playing ? 6.0 : 15.0)).rounded())
            let key = "\(bucket)|\(model.scopeRevision)|\(model.playing)"
            if key != lastKey {
              lastKey = key
              if let cg = await model.scopeFrame(at: sampleT, size: CGSize(width: 144, height: 96)) {
                let next = await Task.detached(priority: .utility) {
                  MacHistogramData.compute(from: cg)
                }.value
                if !Task.isCancelled { data = next }
              }
            }
            try? await Task.sleep(for: .milliseconds(model.playing ? 140 : 100))
          }
        }
      }
    }
    .padding(10)
    .background(MacTheme.controlBg.opacity(0.65), in: RoundedRectangle(cornerRadius: 8))
    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(MacTheme.subtleLine, lineWidth: 1))
  }

  private func drawChannel(_ bins: [Float], color: Color, in ctx: inout GraphicsContext, size: CGSize) {
    guard bins.count >= 2 else { return }
    var path = Path()
    path.move(to: CGPoint(x: 0, y: size.height))
    for (idx, val) in bins.enumerated() {
      let x = size.width * CGFloat(idx) / CGFloat(bins.count - 1)
      let y = size.height * (1 - CGFloat(val) * 0.92)
      path.addLine(to: CGPoint(x: x, y: y))
    }
    path.addLine(to: CGPoint(x: size.width, y: size.height))
    path.closeSubpath()
    ctx.fill(path, with: .color(color.opacity(0.32)))
    ctx.stroke(path, with: .color(color.opacity(0.72)), lineWidth: 1)
  }

  private func drawLumaOutline(_ bins: [Float], in ctx: inout GraphicsContext, size: CGSize) {
    guard bins.count >= 2 else { return }
    var path = Path()
    for (idx, val) in bins.enumerated() {
      let x = size.width * CGFloat(idx) / CGFloat(bins.count - 1)
      let y = size.height * (1 - CGFloat(val) * 0.92)
      if idx == 0 { path.move(to: CGPoint(x: x, y: y)) }
      else { path.addLine(to: CGPoint(x: x, y: y)) }
    }
    ctx.stroke(path, with: .color(.white.opacity(0.75)), lineWidth: 1.1)
  }
}

// MARK: - Built-In Camera Log-to-Rec.709 Input Transforms

struct MacCameraLogProfile: Identifiable, Equatable {
  let id: String
  let name: String
  let detail: String
  /// The clip's Adjust as the edit keeps it: grade values (contrast and saturation rest at 1, most others run −1…1).
  let values: [String: Double]
  let maps: [String: [String: [Double]]]

  /// `sliders` are numbers on Adjust's own sliders (−50…50 from the middle, 0…100 from the left: Adjust.tools), turned
  /// into the grade values a clip keeps. `curve` is the tone curve's points (x0, y0, x1, y1…), Graphs' Luma.
  init(id: String, name: String, detail: String, sliders: [String: Double], curve: [Double] = []) {
    self.id = id; self.name = name; self.detail = detail
    values = sliders.reduce(into: [:]) { out, kv in
      if let tool = Adjust.tools.first(where: { $0.key == kv.key }), let grade = tool.grade(kv.value) { out[kv.key] = grade }
    }
    maps = curve.isEmpty ? [:] : ["curves": ["luma": curve]]
  }

  /// Starting points for flat footage, made of Adjust's own sliders and a Luma tone curve, so a clip keeps them as any
  /// Adjust. They aren't a camera's own conversion table: a look to start from, in neutral names.
  static let all: [MacCameraLogProfile] = [
    MacCameraLogProfile(
      id: "log-standard",
      name: "Log → Rec.709",
      detail: "Balanced contrast and saturation for standard 10-bit Log footage",
      sliders: ["contrast": 26, "saturation": 22, "shadows": -12, "highlights": -8, "blacks": -10, "sharpen": 8],
      curve: [0.0, 0.0, 0.25, 0.21, 0.50, 0.52, 0.75, 0.80, 1.0, 1.0]
    ),
    MacCameraLogProfile(
      id: "log-flat-cinema",
      name: "Flat Log-3",
      detail: "Deeper roll-off for very flat cinema Log profiles",
      sliders: ["contrast": 34, "saturation": 30, "shadows": -16, "highlights": -10, "blacks": -14],
      curve: [0.0, 0.0, 0.22, 0.17, 0.50, 0.53, 0.78, 0.84, 1.0, 1.0]
    ),
    MacCameraLogProfile(
      id: "log-wide-dynamic",
      name: "Wide Log-M",
      detail: "Restores punch on action-camera and drone wide-gamut Log",
      sliders: ["contrast": 22, "saturation": 20, "shadows": -8, "highlights": -12, "whites": 6, "clarity": 8],
      curve: [0.0, 0.0, 0.25, 0.22, 0.50, 0.51, 0.75, 0.78, 1.0, 1.0]
    ),
    MacCameraLogProfile(
      id: "hlg-to-sdr",
      name: "HLG → Rec.709",
      detail: "Holds HLG highlights down for an SDR Rec.709 picture",
      sliders: ["exposure": -6, "contrast": 14, "highlights": -22, "shadows": 8, "saturation": 10]
    ),
    MacCameraLogProfile(
      id: "film-print",
      name: "Film Print",
      detail: "Warm highlights, rich shadows, a little fade",
      sliders: ["contrast": 18, "saturation": 12, "temperature": 8, "shadows": -10, "highlights": -6, "fade": 6],
      curve: [0.0, 0.03, 0.25, 0.22, 0.50, 0.52, 0.75, 0.80, 1.0, 0.97]
    ),
    MacCameraLogProfile(
      id: "neutral-broadcast",
      name: "Clean Neutral",
      detail: "Crisp neutral contrast for talking-head video",
      sliders: ["contrast": 12, "saturation": 8, "highlights": -6, "shadows": 6, "sharpen": 6]
    )
  ]
}

// MARK: - 4-Band Studio Audio EQ & Track Automation Controls

/// The EQ card's presets: each is one of the voice filters that is EQ alone (VoiceFilters: no pitch, echo, reverb or
/// distortion), and its line says what that filter does. `bands` draws its shape; it isn't a setting.
struct MacAudioEQPreset: Identifiable, Equatable {
  let id: String
  let title: String
  let voiceFilterID: String?
  let detail: String
  /// The drawn curve's heights (−1…1) at 100 Hz, 250 Hz, 3 kHz and 8 kHz.
  let bands: [Double]

  static let all: [MacAudioEQPreset] = [
    MacAudioEQPreset(id: "flat", title: "Flat", voiceFilterID: nil, detail: "No EQ", bands: [0, 0, 0, 0]),
    MacAudioEQPreset(id: "auto-eq", title: "Clear", voiceFilterID: "clear-vocals", detail: "120 Hz high-pass · +3 dB at 3 kHz · +1.5 dB air", bands: [-0.72, -0.10, 0.65, 0.35]),
    MacAudioEQPreset(id: "high-pass", title: "Crisp", voiceFilterID: "sharpener", detail: "100 Hz high-pass · +4 dB shelf from 5 kHz", bands: [-0.80, -0.15, 0.20, 0.78]),
    MacAudioEQPreset(id: "presence", title: "Presence", voiceFilterID: "voice-focus", detail: "150 Hz high-pass · +3 dB at 2.5 kHz · 9 kHz low-pass", bands: [-0.80, -0.20, 0.65, -0.35]),
    MacAudioEQPreset(id: "warm", title: "Warm", voiceFilterID: "studio-mic", detail: "+1 dB lows · +2 dB at 3 kHz · +1.5 dB air", bands: [0.25, 0.12, 0.45, 0.35]),
    MacAudioEQPreset(id: "muffled", title: "Muffled", voiceFilterID: "hand", detail: "Band-pass round 1 kHz · 6 kHz low-pass", bands: [-0.55, -0.15, -0.40, -0.85])
  ]

  static func matching(voiceFilterID: String?) -> MacAudioEQPreset? {
    all.first { $0.voiceFilterID == voiceFilterID }
  }
}

struct MacAudioEQCard: View {
  let activeVoiceFilterID: String?
  let onSelectFilter: (String?) -> Void
  var onAddVolumeAutomationPoint: (() -> Void)? = nil

  private var activePreset: MacAudioEQPreset {
    MacAudioEQPreset.matching(voiceFilterID: activeVoiceFilterID) ?? MacAudioEQPreset.all[0]
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      // Visual 4-band frequency response plot
      ZStack {
        Canvas { ctx, size in
          let midY = size.height * 0.5
          // 0 dB reference line
          var zero = Path()
          zero.move(to: CGPoint(x: 0, y: midY))
          zero.addLine(to: CGPoint(x: size.width, y: midY))
          ctx.stroke(zero, with: .color(.white.opacity(0.14)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))

          // 4 frequency guide ticks (100Hz, 250Hz, 3kHz, 8kHz)
          let xs: [CGFloat] = [0.12, 0.36, 0.66, 0.88].map { $0 * size.width }
          for x in xs {
            var line = Path()
            line.move(to: CGPoint(x: x, y: 4))
            line.addLine(to: CGPoint(x: x, y: size.height - 4))
            ctx.stroke(line, with: .color(.white.opacity(0.06)), lineWidth: 1)
          }

          let pts: [CGPoint] = zip(xs, activePreset.bands).map { x, gain in
            CGPoint(x: x, y: midY - CGFloat(gain) * (size.height * 0.36))
          }
          var curve = Path()
          curve.move(to: CGPoint(x: 0, y: pts.first?.y ?? midY))
          for idx in pts.indices {
            let p = pts[idx]
            let prev = idx == 0 ? CGPoint(x: 0, y: p.y) : pts[idx - 1]
            let midX = (prev.x + p.x) * 0.5
            curve.addCurve(to: p, control1: CGPoint(x: midX, y: prev.y), control2: CGPoint(x: midX, y: p.y))
          }
          if let last = pts.last {
            curve.addLine(to: CGPoint(x: size.width, y: last.y))
          }

          var fill = curve
          fill.addLine(to: CGPoint(x: size.width, y: midY))
          fill.addLine(to: CGPoint(x: 0, y: midY))
          fill.closeSubpath()
          ctx.fill(fill, with: .color(MacTheme.accent.opacity(0.20)))
          ctx.stroke(curve, with: .color(MacTheme.accent), lineWidth: 1.8)

          for p in pts {
            let r = CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)
            ctx.fill(Path(ellipseIn: r), with: .color(MacTheme.accent))
            ctx.stroke(Path(ellipseIn: r), with: .color(.black.opacity(0.55)), lineWidth: 1)
          }
        }
        .frame(height: 54)

        VStack {
          Spacer()
          HStack {
            ForEach(["100Hz", "250Hz", "3kHz", "8kHz"], id: \.self) { freq in
              Text(freq)
                .font(.system(size: 8.5, weight: .medium).monospacedDigit())
                .foregroundStyle(Color.white.opacity(0.52))
                .frame(maxWidth: .infinity)
            }
          }
          .padding(.horizontal, 4)
          .padding(.bottom, 2)
        }
      }
      .frame(height: 56)
      .background(Color(red: 0.08, green: 0.085, blue: 0.095), in: RoundedRectangle(cornerRadius: 6))
      .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(MacTheme.subtleLine, lineWidth: 1))

      LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 5) {
        ForEach(MacAudioEQPreset.all) { preset in
          let on = activePreset.id == preset.id
          Button {
            onSelectFilter(preset.voiceFilterID)
          } label: {
            Text(preset.title)
              .font(.system(size: 10.5, weight: on ? .semibold : .medium))
              .foregroundStyle(on ? MacTheme.accentForeground : MacTheme.textSecondary)
              .frame(maxWidth: .infinity)
              .frame(height: 24)
              .background(on ? MacTheme.accent : MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 5))
          }
          .buttonStyle(.plain)
          .help(preset.detail)
          .accessibilityIdentifier("mac.audio.eq.\(preset.id)")
        }
      }

      Text(activePreset.detail)
        .font(.system(size: 10))
        .foregroundStyle(MacTheme.textMuted)
        .lineLimit(1)

      if let onAddVolumeAutomationPoint {
        Button(action: onAddVolumeAutomationPoint) {
          HStack(spacing: 6) {
            Image(systemName: "waveform.path.ecg")
              .font(.system(size: 11, weight: .semibold))
            Text("Volume Keyframe at Playhead")
              .font(.system(size: 11, weight: .medium))
            Spacer(minLength: 0)
          }
          .foregroundStyle(MacTheme.textPrimary)
          .padding(.horizontal, 9)
          .frame(height: 26)
          .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 5))
          .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(MacTheme.subtleLine, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help("Adds a volume keyframe at the playhead, or takes off the one that's there")
        .accessibilityIdentifier("mac.audio.addVolumeAutomation")
      }
    }
  }
}

// MARK: - Recently Used Creative Items (Effects / Filters / Transitions)

@MainActor @Observable
final class MacCreativeRecents {
  static let shared = MacCreativeRecents()

  enum Kind: String {
    case effects = "mac.recents.effects"
    case filters = "mac.recents.filters"
    case transitions = "mac.recents.transitions"
  }

  private(set) var effects: [String]
  private(set) var filters: [String]
  private(set) var transitions: [String]

  init() {
    effects = UserDefaults.standard.stringArray(forKey: Kind.effects.rawValue) ?? []
    filters = UserDefaults.standard.stringArray(forKey: Kind.filters.rawValue) ?? []
    transitions = UserDefaults.standard.stringArray(forKey: Kind.transitions.rawValue) ?? []
  }

  func record(_ id: String, kind: Kind) {
    let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    var current = list(for: kind).filter { $0 != trimmed }
    current.insert(trimmed, at: 0)
    if current.count > 16 { current = Array(current.prefix(16)) }
    switch kind {
    case .effects: effects = current
    case .filters: filters = current
    case .transitions: transitions = current
    }
    UserDefaults.standard.set(current, forKey: kind.rawValue)
  }

  func list(for kind: Kind) -> [String] {
    switch kind {
    case .effects: effects
    case .filters: filters
    case .transitions: transitions
    }
  }
}
