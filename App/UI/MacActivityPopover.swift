// The top bar's activity pill and its popover: live progress for playback proxies, background removal, clip analysis and
// transcription, and renders and exports.
import SwiftUI

struct MacActivityItem: Identifiable, Equatable {
  let id: String
  let icon: String
  let title: String
  let detail: String
  let progress: Double?
  let tint: Color
}

struct MacActivityPill: View {
  let model: TimelineEditorModel
  let saving: Bool
  let estimating: Bool

  @State private var open = false

  private var proxyMonitor: PreviewProxyMonitor { .shared }
  private var cutouts: CutoutJobs { .shared }
  private var analysis: AnalysisRunner { .shared }
  private var exporter: Exporter { .shared }

  private var activeItems: [MacActivityItem] {
    var items: [MacActivityItem] = []
    let projectName = model.store.name

    // 1. Local Playback Proxies
    if let clipName = proxyMonitor.activeClipName, proxyMonitor.activeProjectName == projectName {
      let prog: Double? = proxyMonitor.totalCount > 0
        ? Double(proxyMonitor.completedCount) / Double(max(1, proxyMonitor.totalCount))
        : nil
      items.append(MacActivityItem(
        id: "proxy",
        icon: "bolt.horizontal.circle.fill",
        title: "Building playback proxies",
        detail: "\(clipName) (\(proxyMonitor.completedCount + 1)/\(max(1, proxyMonitor.totalCount)))",
        progress: prog,
        tint: MacTheme.accentText
      ))
    }

    // 2. Remove BG / Brush Tracking
    if let running = cutouts.running, CutoutJobs.sameDir(running.dir, model.store.dir) {
      let queued = cutouts.queue.filter { CutoutJobs.sameDir($0.dir, model.store.dir) }.count
      let label = running.stroke != nil ? "Tracking brush stroke" : "Removing background"
      let detail = (cutouts.step ?? running.clip) + (queued > 0 ? " · +\(queued) queued" : "")
      items.append(MacActivityItem(
        id: "cutout",
        icon: "person.crop.rectangle.stack",
        title: label,
        detail: detail,
        progress: cutouts.progress > 0 ? cutouts.progress : nil,
        tint: Color(red: 0.68, green: 0.60, blue: 1.0)
      ))
    }

    // 3. Clip Analysis / Transcription / Quality
    if let p = model.analysing {
      items.append(MacActivityItem(
        id: "clip-enhance",
        icon: "wand.and.rays",
        title: "Analyzing clip quality",
        detail: "\(Int((min(1, max(0, p)) * 100).rounded()))% complete",
        progress: p,
        tint: MacTheme.accentText
      ))
    } else if analysis.activeProjects.contains(projectName) {
      items.append(MacActivityItem(
        id: "analysis",
        icon: "waveform.and.magnifyingglass",
        title: "Preparing clips & transcript",
        detail: "Indexing audio, speech, and visual metadata",
        progress: nil,
        tint: Color(red: 0.34, green: 0.75, blue: 0.79)
      ))
    }

    // 4. Render & Export
    if let rp = exporter.rangeProgress {
      items.append(MacActivityItem(
        id: "range-export",
        icon: "film.stack",
        title: "Exporting MP4",
        detail: "\(Int((min(1, max(0, rp)) * 100).rounded()))% rendered",
        progress: rp,
        tint: MacTheme.accentText
      ))
    } else if exporter.activeRenderProject == projectName, let p = exporter.progress {
      items.append(MacActivityItem(
        id: "render",
        icon: "film",
        title: "Rendering video",
        detail: "\(Int((min(1, max(0, p)) * 100).rounded()))% complete",
        progress: p,
        tint: MacTheme.accentText
      ))
    } else if saving || estimating {
      items.append(MacActivityItem(
        id: "save",
        icon: "arrow.triangle.2.circlepath",
        title: estimating ? "Estimating export" : "Saving edit",
        detail: "Writing timeline changes…",
        progress: nil,
        tint: MacTheme.accentText
      ))
    }

    return items
  }

  var body: some View {
    let items = activeItems
    let busy = !items.isEmpty
    Button {
      open.toggle()
    } label: {
      HStack(spacing: 5) {
        if busy {
          ProgressView()
            .controlSize(.mini)
            .tint(MacTheme.accentText)
            .scaleEffect(0.75)
            .frame(width: 12, height: 12)
          Text("\(items.count)")
            .font(.system(size: 10.5, weight: .bold).monospacedDigit())
            .foregroundStyle(MacTheme.accentText)
        } else {
          Image(systemName: "checklist")
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(MacTheme.textSecondary)
        }
      }
      .padding(.horizontal, busy ? 8 : 7)
      .frame(height: 28)
      .background(busy ? MacTheme.accent.opacity(0.14) : MacTheme.panelBg, in: RoundedRectangle(cornerRadius: 7))
      .overlay(
        RoundedRectangle(cornerRadius: 7)
          .strokeBorder(busy ? MacTheme.accent.opacity(0.45) : MacTheme.subtleLine, lineWidth: 1)
      )
    }
    .buttonStyle(.plain)
    .help(busy ? "\(items.count) background operation\(items.count == 1 ? "" : "s") running" : "Background Operations (Idle)")
    .accessibilityLabel(busy ? "\(items.count) background operations running" : "Background operations idle")
    .accessibilityIdentifier("timeline.activity")
    .popover(isPresented: $open, arrowEdge: .top) {
      popoverContent(items: items)
    }
  }

  private func popoverContent(items: [MacActivityItem]) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text("Background Activity")
          .font(.system(size: 12.5, weight: .semibold))
          .foregroundStyle(MacTheme.textPrimary)
        Spacer()
        Text(items.isEmpty ? "All caught up" : "\(items.count) active")
          .font(.system(size: 10.5, weight: .medium))
          .foregroundStyle(items.isEmpty ? MacTheme.textMuted : MacTheme.accentText)
      }

      Divider().overlay(MacTheme.hairline)

      if items.isEmpty {
        HStack(spacing: 9) {
          Image(systemName: "checkmark.circle.fill")
            .font(.system(size: 16))
            .foregroundStyle(Color.green)
          VStack(alignment: .leading, spacing: 2) {
            Text("No background jobs running")
              .font(.system(size: 12, weight: .medium))
              .foregroundStyle(MacTheme.textPrimary)
            Text("Proxy generation, cutouts, analysis, and exports appear here.")
              .font(.system(size: 10.5))
              .foregroundStyle(MacTheme.textMuted)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
        .padding(.vertical, 6)
      } else {
        VStack(alignment: .leading, spacing: 8) {
          ForEach(items) { item in
            VStack(alignment: .leading, spacing: 4) {
              HStack(spacing: 7) {
                Image(systemName: item.icon)
                  .font(.system(size: 12, weight: .semibold))
                  .foregroundStyle(item.tint)
                  .frame(width: 16)
                Text(item.title)
                  .font(.system(size: 11.5, weight: .semibold))
                  .foregroundStyle(MacTheme.textPrimary)
                  .lineLimit(1)
                Spacer(minLength: 4)
              }
              Text(item.detail)
                .font(.system(size: 10.5))
                .foregroundStyle(MacTheme.textSecondary)
                .lineLimit(1)
                .padding(.leading, 23)
              if let p = item.progress {
                ProgressView(value: min(1, max(0, p)))
                  .tint(item.tint)
                  .padding(.leading, 23)
              } else {
                ProgressView()
                  .controlSize(.mini)
                  .tint(item.tint)
                  .padding(.leading, 23)
              }
            }
            .padding(8)
            .background(MacTheme.controlBg.opacity(0.65), in: RoundedRectangle(cornerRadius: 7))
          }
        }
      }
    }
    .padding(14)
    .frame(width: 300)
    .background(MacTheme.panelBg)
  }
}
