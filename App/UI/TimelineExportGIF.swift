// Save the video as a GIF: the export settings' GIF tab, beside Video. With it picked, the button left of Save reads
// "GIF", the panel shows the GIF's Resolution and Frame rate (each a slider with its stops, as the video's rows are) and
// its estimated size, and Save makes the GIF on the device from the edit as it is here, by the same renderer as the
// video (Exporter.gifFile, GIFExport in the core), saves it to Downloads/VidAgent, and offers to share it.
//
// Like Sound only it isn't one of the video's settings (ProjectStore.exportKind: this visit to the editor only): picking
// it renders nothing again, and Save doesn't save the edit or make a version; the editor stays open. Once the GIF is
// saved the choice goes back to Video, so the next Save saves the edit.
import SwiftUI
import VideoAgentCore

/// What the panel shows in place of the video's rows while GIF is picked.
struct ExportGIFRows: View {
  let store: ProjectStore
  /// The edit's length and its picture's size.
  let seconds: Double
  let format: EditDocument.Format
  @State private var resolution = 1.0
  @State private var fps = 1.0

  private var gif: GIFExport { store.gifSettings }

  var body: some View {
    VStack(alignment: .leading, spacing: 30) {
      let o = gif.output(width: format.width, height: format.height)
      row("Resolution", caption: "\(o.width) × \(o.height)", id: "gif.resolution") {
        StopSlider(value: $resolution, labels: GIFExport.shortSides.map { "\($0)p" }, ids: GIFExport.shortSides.map(String.init),
                   name: "GIF resolution", spoken: { "\(Self.stop(GIFExport.shortSides, $0))p" }) { p in
          store.gifSettings.shortSide = Self.stop(GIFExport.shortSides, p)
        }
      }
      row("Frame rate", caption: Self.frameRateCaption(gif.fps), id: "gif.frameRate") {
        StopSlider(value: $fps, labels: GIFExport.frameRates.map(String.init), ids: GIFExport.frameRates.map(String.init),
                   name: "GIF frame rate", spoken: { "\(Self.stop(GIFExport.frameRates, $0)) frames a second" }) { p in
          store.gifSettings.fps = Self.stop(GIFExport.frameRates, p)
        }
      }
      Text(Self.explanation(seconds: seconds))
        .font(.footnote).foregroundStyle(VA.dim).fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("export.gif.explanation")
    }
    .onAppear(perform: load)
    .onChange(of: store.gifSettings) { load() }
  }

  private func load() {
    resolution = Double(GIFExport.shortSides.firstIndex(of: gif.shortSide) ?? 1)
    fps = Double(GIFExport.frameRates.firstIndex(of: gif.fps) ?? 1)
  }

  static func stop(_ stops: [Int], _ p: Double) -> Int { stops[min(max(Int(p.rounded()), 0), stops.count - 1)] }

  static func frameRateCaption(_ fps: Int) -> String {
    switch fps {
    case 10: "Smallest file, a choppier look"
    case 15: "The usual rate for a GIF"
    case 20: "Smoother, a bigger file"
    default: "Smoothest, the biggest file"
    }
  }

  static func explanation(seconds: Double) -> String {
    let what = "Save makes an animated GIF of this video, with no sound, and puts it in Downloads/VidAgent Open. Your edit isn't saved and no new version is made: pick Video for that."
    return GIFExport.isCut(seconds)
      ? "GIFs are kept short: this one is the first \(Int(GIFExport.longestSeconds)) seconds of your video. " + what
      : what
  }

  private func row<Content: View>(_ title: String, caption: String, id: String, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        Text(title).font(.body.weight(.medium)).foregroundStyle(VA.text)
        Spacer(minLength: 8)
        Text(caption).font(.footnote).foregroundStyle(VA.dim).multilineTextAlignment(.trailing)
          .accessibilityIdentifier("export.\(id).caption")
      }
      content()
    }
  }
}

/// A made GIF on its way out: saved, then the question whether to share it too. One per project (ProjectStore.gifSave),
/// one GIF at a time, asked by the newest open editor (as SoundSave); with no editor left, it's over (and its file goes).
@MainActor @Observable
final class GIFSave {
  /// The saved GIF being asked about, what saving it said, and the editor asking.
  private(set) var file: URL?
  private(set) var saved = ""
  private(set) var presenter: UUID?
  /// UI tests only (-uiTestGIFInfo): the last GIF made and what became of it ("saved 320x568 30f 2.00s 81234B", then
  /// "shared …" or "done …").
  private(set) var info = ""
  @ObservationIgnored private var facts = ""
  @ObservationIgnored private var hosts: [UUID] = []

  func mounted(_ host: UUID) { if !hosts.contains(host) { hosts.append(host) } }
  func unmounted(_ host: UUID) {
    hosts.removeAll { $0 == host }
    if presenter == host { done() }
  }
  func isAsking(in host: UUID) -> Bool { file != nil && presenter == host }

  /// The GIF at `url` was saved (`saved`: where): asks whether to share it too.
  func ask(_ url: URL, report: GIFExport.Report, saved: String) {
    done()
    var r = report, loops = true
    #if DEBUG
    // (UI tests: the file as written, read back; not otherwise, as reading every frame's details takes a moment)
    if ProcessInfo.processInfo.arguments.contains("-uiTestGIFInfo") { r = GIFExport.read(url) ?? report; loops = GIFExport.loops(url) }
    #endif
    facts = "\(r.width)x\(r.height) \(r.frames)f " + String(format: "%.2fs", r.seconds) + " \(r.bytes)B" + (loops ? " loops" : "")
    info = "saved " + facts
    guard let host = hosts.last else { clear(url); info = "done " + facts; return }
    self.saved = saved
    file = url
    presenter = host
  }

  /// Share: the system's share sheet with the GIF; its file goes once the sheet closes.
  func share() {
    guard let url = file else { return }
    file = nil; presenter = nil
    info = "sharing " + facts
    let facts = facts
    ShareSheet.present(url) { [weak self] sent in
      self?.info = (sent ? "shared " : "done ") + facts
      Self.clear(url)
    }
  }

  /// No share: the question goes, and the made file with it (the GIF is in Downloads/VidAgent).
  func done() {
    guard let url = file else { return }
    file = nil; presenter = nil
    info = "done " + facts
    clear(url)
  }

  private func clear(_ url: URL) { Self.clear(url) }
  nonisolated static func clear(_ url: URL) { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
}

extension View {
  /// "GIF saved", and Share or Done, shown by `host` (ExportSettingsButton, in the editor's top bar).
  func gifSavedAlert(_ gif: GIFSave, host: UUID) -> some View {
    alert("GIF saved", isPresented: Binding(get: { gif.isAsking(in: host) }, set: { if !$0 && gif.isAsking(in: host) { gif.done() } })) {
      Button("Share") { gif.share() }
      Button("Done", role: .cancel) { gif.done() }
    } message: {
      Text("\(gif.saved). Share it too?")
    }
  }
}

extension TimelineEditorModel {
  /// Save with GIF picked: the GIF of the edit as it is here, made, saved (Downloads/VidAgent) and
  /// offered to share. The edit isn't saved, no version is made and the editor stays open. Saved, the choice goes back
  /// to Video; not saved, it stays, to try again.
  func saveGIF() async {
    guard !saving else { return }
    pause()
    saving = true
    // a Quick brush scribble still being found is part of what's drawn
    if snapping > 0 { await settleSnaps() }
    show("Making the GIF…", for: 600)
    let made: (url: URL, report: GIFExport.Report)
    do {
      made = try await Exporter.shared.gifFile(store, document: try pictureDocument(), gif: store.gifSettings)
    } catch {
      saving = false
      hideNotice()
      problem = error.localizedDescription
      return
    }
    let saved: String
    do { saved = try await Exporter.shared.saveGIF(made.url) } catch {
      GIFSave.clear(made.url)
      saving = false
      hideNotice()
      problem = error.localizedDescription
      return
    }
    saving = false
    hideNotice()
    store.exportKind = .video
    store.gifSave.ask(made.url, report: made.report, saved: saved)
  }
}

#if DEBUG
/// UI tests only (-uiTestGIFInfo): the last GIF made and what became of it, as a label a test reads.
struct GIFInfoProbe: View {
  let gif: GIFSave
  var body: some View {
    if ProcessInfo.processInfo.arguments.contains("-uiTestGIFInfo") {
      Text(gif.info.isEmpty ? "none" : gif.info).font(.system(size: 6)).opacity(0.02).allowsHitTesting(false)
        .accessibilityIdentifier("debug.gifInfo")
    }
  }
}
#endif
