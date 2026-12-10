// Save only the sound: the export settings' second tab, **Sound only**. With it picked, Save makes the whole edit's mix
// as an M4A (the sound the saved video carries: SoundExport, Exporter.soundFile) and hands it to the system's save sheet
// (the save panel), named for the video.
//
// The video's rows give way to a line saying what Save does, and the estimate is the sound file's size.
//
// It isn't one of the video's settings (ProjectStore.exportKind: this visit to the editor only, never saved, no render
// kept under it), so picking it renders nothing again; and making the file touches nothing in renders/.
import SwiftUI
import UniformTypeIdentifiers
import AVFoundation
import VideoAgentCore

/// Video · GIF · Sound only, at the top of the export settings.
struct ExportKindTabs: View {
  let store: ProjectStore

  var body: some View {
    HStack(spacing: 24) {
      tab("Video", id: "video", on: store.exportKind == .video) { store.exportKind = .video }
      tab("GIF", id: "gif", on: store.exportKind == .gif) { store.exportKind = .gif }       // (TimelineExportGIF.swift)
      tab("Sound only", id: "sound", on: store.exportKind == .sound) { store.exportKind = .sound }
      Spacer(minLength: 0)
    }
  }

  private func tab(_ title: String, id: String, on: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      VStack(spacing: 6) {
        Text(title).font(.body.weight(on ? .semibold : .regular)).foregroundStyle(on ? VA.text : VA.dim)
        Rectangle().fill(on ? VA.gold : .clear).frame(height: 2)
      }
      .fixedSize()
      .frame(minHeight: 36)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(on ? .isSelected : [])
    .accessibilityIdentifier("export.kind.\(id)")
  }
}

/// What the panel shows in place of the video's rows while Sound only is picked.
struct ExportSoundRow: View {
  static let title = "Sound only"
  static let caption = "An M4A file"
  static let explanation = "Save makes a file of this video's sound on its own: everything you hear, mixed the way the video's sound is. You choose where it goes. Your edit isn't saved and no new version is made: pick Video for that."

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        Text(Self.title).font(.body.weight(.medium)).foregroundStyle(VA.text)
        Spacer(minLength: 8)
        Text(Self.caption).font(.footnote).foregroundStyle(VA.dim).accessibilityIdentifier("export.sound.caption")
      }
      Text(Self.explanation).font(.footnote).foregroundStyle(VA.dim).fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("export.sound.explanation")
    }
  }
}

/// The made sound file, for the save panel: an M4A and nothing else.
struct SoundFile: FileDocument {
  /// The type whose files are named ".m4a" (the writer's own, com.apple.m4a-audio). Not `UTType.mpeg4Audio`: the sheet
  /// names the saved file by its type, and that one's extension is "mp4".
  static let m4a = UTType(AVFileType.m4a.rawValue) ?? UTType(filenameExtension: "m4a") ?? .mpeg4Audio
  static var readableContentTypes: [UTType] { [m4a] }
  let url: URL
  init(url: URL) { self.url = url }
  init(configuration: ReadConfiguration) throws { throw CocoaError(.fileReadUnsupportedScheme) }
  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { try FileWrapper(url: url) }
}

/// A made sound file on its way out through the system's save sheet. One per project (ProjectStore.soundSave), one
/// file at a time, shown by one editor: the export settings of each open editor are a host (`mounted`), and the newest
/// one shows the sheet, so two windows never show it for the same file. With no editor left to show it (it was closed
/// while the sound was being made, or closes under the sheet), the hand-over ends as cancelled.
@MainActor @Observable
final class SoundSave {
  enum Outcome: Equatable { case saved, cancelled, failed(String) }

  /// The file the save sheet is showing for, and the host showing it.
  private(set) var file: URL?
  private(set) var presenter: UUID?
  /// UI tests only (-uiTestSoundInfo): the last file made and what became of it ("made 3.00s 72311B", then
  /// "cancelled …" or "saved … My video.m4a", with the name it was saved under).
  private(set) var info = ""
  /// The name the save sheet saved the last file under.
  @ObservationIgnored private var savedAs = ""
  @ObservationIgnored private var waiting: CheckedContinuation<Outcome, Never>?
  @ObservationIgnored private var hosts: [UUID] = []

  /// An editor's export settings came on screen: they can show the sheet.
  func mounted(_ host: UUID) { if !hosts.contains(host) { hosts.append(host) } }
  /// It went away: a sheet it was showing is over.
  func unmounted(_ host: UUID) {
    hosts.removeAll { $0 == host }
    if presenter == host { finish(.cancelled) }
  }
  func isShowing(in host: UUID) -> Bool { file != nil && presenter == host }

  /// Shows the save sheet for `url` and waits until it's closed: saved, cancelled, or failed with the system's words.
  func hand(_ url: URL, report: SoundExport.Report) async -> Outcome {
    finish(.cancelled)                               // (a sheet still up for an earlier file: that one is over)
    let facts = String(format: "%.2fs %lldB", report.seconds, report.bytes)
    guard let host = hosts.last else { info = "cancelled " + facts; return .cancelled }   // the editor has gone
    info = "made " + facts
    file = url
    presenter = host
    let outcome = await withCheckedContinuation { waiting = $0 }
    info = outcome == .saved ? "saved \(facts) \(savedAs)" : (outcome == .cancelled ? "cancelled " : "failed ") + facts
    return outcome
  }

  /// The save sheet saved the file, at `url`.
  func saved(at url: URL) {
    savedAs = url.lastPathComponent
    finish(.saved)
  }

  /// The save sheet closed.
  func finish(_ outcome: Outcome) {
    file = nil
    presenter = nil
    waiting?.resume(returning: outcome)
    waiting = nil
  }

  /// The sheet went away. It says how (saved, failed or cancelled) itself; should it never (it couldn't be shown), that
  /// counts as cancelled after a while, so the Save waiting on it ends and its file is cleared away.
  func dismissed(after seconds: Double = 5) {
    guard let shown = file else { return }
    Task {
      try? await Task.sleep(for: .seconds(seconds))
      if file == shown, waiting != nil { finish(.cancelled) }
    }
  }
}

extension View {
  /// The system's save sheet for a made sound file (SoundSave), shown by `host`: the save panel, offering the video's
  /// name.
  func soundSaveSheet(_ sound: SoundSave, host: UUID) -> some View {
    fileExporter(isPresented: Binding(get: { sound.isShowing(in: host) }, set: { if !$0 { sound.dismissed() } }),
                 document: sound.file.map(SoundFile.init), contentTypes: [SoundFile.m4a],
                 defaultFilename: sound.file?.deletingPathExtension().lastPathComponent,
                 onCompletion: { result in
                   switch result {
                   case .success(let url): sound.saved(at: url)
                   case .failure(let error): sound.finish(.failed(error.localizedDescription))
                   }
                 },
                 onCancellation: { sound.finish(.cancelled) })
  }
}

extension TimelineEditorModel {
  /// The edit as it is here, saved or not (what the preview plays), as the renderer reads it: the cut written over the
  /// saved edit. A Reduce noise strength kept the older way goes in first, as it did when this opened, so a strength
  /// changed or turned off here is the cut's to decide (as Save has it), not put back from the older one.
  func currentDocument() throws -> EditDocument {
    let size = store.settings.size
    var saved = (try? Data(contentsOf: store.editURL)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
      ?? ["format": ["width": size.w, "height": size.h, "fps": 30]]
    if !store.voiceEnhancement.isEmpty {
      var audio = (saved["audio"] as? [String: Any]) ?? [:]
      var strengths = (audio["voiceEnhance"] as? [String: Any]) ?? [:]
      for (clip, strength) in store.voiceEnhancement { strengths[clip] = strength }
      audio["voiceEnhance"] = strengths
      saved["audio"] = audio
    }
    return try EditDocument.decode(JSONSerialization.data(withJSONObject: cut.apply(to: saved)))
  }

  /// Save with Sound only picked: the sound of the edit as it is here, made and handed to the save sheet. The edit isn't
  /// saved, no version is made and the editor stays open. Once the file is saved the choice goes back to Video, so the
  /// next Save saves the edit; cancelled, it stays, to try again. The editor closed meanwhile: nothing is shown, and the
  /// file made is cleared away.
  @discardableResult
  func saveSound() async -> Bool {
    guard !saving else { return false }
    pause()
    saving = true
    let made: (url: URL, report: SoundExport.Report)
    do {
      made = try await Exporter.shared.soundFile(store, document: try currentDocument())
    } catch {
      saving = false
      problem = error.localizedDescription
      return false
    }
    saving = false
    let outcome = await store.soundSave.hand(made.url, report: made.report)
    try? FileManager.default.removeItem(at: made.url.deletingLastPathComponent())
    switch outcome {
    case .saved: store.exportSoundOnly = false; show("Sound saved", for: 2); return true
    case .cancelled: return false
    case .failed(let message): problem = message; return false
    }
  }
}

#if DEBUG
/// UI tests only (-uiTestSoundInfo): the last sound file made and what became of it, as a label a test reads.
struct SoundInfoProbe: View {
  let sound: SoundSave
  var body: some View {
    if ProcessInfo.processInfo.arguments.contains("-uiTestSoundInfo") {
      Text(sound.info.isEmpty ? "none" : sound.info).font(.system(size: 6)).opacity(0.02).allowsHitTesting(false)
        .accessibilityIdentifier("debug.soundInfo")
    }
  }
}
#endif
