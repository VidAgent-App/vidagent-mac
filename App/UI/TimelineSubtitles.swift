// Subtitle files in and out of the timeline's captions: the captions list's last two rows, Import subtitles (.srt) and
// Save subtitles (.srt), through Files, and Import on Auto captions' sheet for a video with no captions yet. Reading and
// writing the file: Subtitles.swift.
import SwiftUI
import UniformTypeIdentifiers
import VideoAgentCore

/// An .srt file: its words, for the save sheet.
struct SubtitleFile: FileDocument {
  /// SubRip, as the app declares it (project.yml › UTImportedTypeDeclarations: the systems have no type for .srt). A
  /// type made up from the extension here, undeclared, wasn't one Files matched .srt files to: they were greyed out.
  static let srt = UTType(importedAs: "com.vidagent.subrip", conformingTo: .plainText)
  /// Ours, plain text, and any other app's type for .srt (on a Mac with a transcriber installed, its own type for
  /// .srt is the one a file gets: one that didn't conform to plain text would grey the files out again).
  static var readableContentTypes: [UTType] {
    assert(srt.preferredFilenameExtension == "srt", "SubRip's type isn't declared (project.yml › UTImportedTypeDeclarations)")
    return [srt, .plainText] + UTType.types(tag: "srt", tagClass: .filenameExtension, conformingTo: nil).filter { $0 != srt }
  }
  let text: String
  init(text: String) { self.text = text }
  init(configuration: ReadConfiguration) throws { text = String(decoding: configuration.file.regularFileContents ?? Data(), as: UTF8.self) }
  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: Data(text.utf8)) }

  /// A picked file's entries: its words as UTF-8 (or, failing that, Latin-1, as older files are), nil when it can't be
  /// read.
  static func entries(at url: URL) -> [Subtitles.Entry]? {
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    guard let data = try? Data(contentsOf: url), data.count < 20_000_000 else { return nil }
    // (a "Unicode" file saved on Windows is UTF-16, with its byte-order mark; an older one Windows' own Western letters)
    let bom = [UInt8](data.prefix(2))
    let utf16 = bom == [0xFF, 0xFE] || bom == [0xFE, 0xFF]
    guard let text = (utf16 ? String(data: data, encoding: .utf16) : nil) ?? String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .windowsCP1252) else { return nil }
    return Subtitles.read(text)
  }

  #if DEBUG
  /// UI tests (-uiTestSubtitleFile <path>): Import reads this file without Files, and Save writes beside it.
  static var testFile: URL? {
    let args = ProcessInfo.processInfo.arguments
    guard args.contains("-uiPreview"), let at = args.firstIndex(of: "-uiTestSubtitleFile"), at + 1 < args.count else { return nil }
    return URL(fileURLWithPath: args[at + 1])
  }
  #endif
}

/// The editor's subtitle sheets: Files to pick one, the question before replacing captions, what went wrong, and the save
/// sheet (on views of their own: two file pickers on one view, only one opens).
struct SubtitleFilesHost: ViewModifier {
  let model: TimelineEditorModel
  @Binding var importing: Bool
  @Binding var incoming: [Subtitles.Entry]?
  @Binding var problem: String?
  @Binding var outgoing: SubtitleFile?
  /// A picked file's entries (nil: it couldn't be read).
  let take: ([Subtitles.Entry]?) -> Void
  /// Brought in after the question: the captions list opens on them.
  let imported: () -> Void

  func body(content: Content) -> some View {
    content
      .background {
        Color.clear
          .fileImporter(isPresented: $importing, allowedContentTypes: SubtitleFile.readableContentTypes) { result in
            guard case .success(let url) = result else { return }
            take(SubtitleFile.entries(at: url))
          }
        Color.clear
          .fileExporter(isPresented: Binding(get: { outgoing != nil }, set: { if !$0 { outgoing = nil } }), document: outgoing,
                        contentType: SubtitleFile.srt,
                        defaultFilename: Subtitles.filename(title: model.store.title, fallback: model.store.name)) { result in
            if case .success = result { model.show("Subtitles saved") }
            outgoing = nil
          }
      }
      .confirmationDialog("Bring in the subtitles?", isPresented: Binding(get: { incoming != nil }, set: { if !$0 { incoming = nil } }), titleVisibility: .visible) {
        Button("Continue") { if let e = incoming, model.importSubtitles(e) { imported() }; incoming = nil }
          .accessibilityIdentifier("timeline.subtitlesReplace")
        Button("Cancel", role: .cancel) { incoming = nil }
      } message: {
        Text("Current captions will be deleted.")
      }
      .alert("Couldn't bring in the subtitles", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
        Button("OK", role: .cancel) {}
      } message: { Text(problem ?? "") }
  }
}
