// A share page after Save: when the video the timeline editor's Save made is ready, and the person is still in the app on
// that video's screen, a page comes up: a header (‹, where the video was saved, Done), the video's picture
// with ▶, a card with a big Share button and a row of share choices, then Quick actions. ‹ goes back to the editor; Done
// (or a swipe down) closes the page, leaving the video's screen, where the Save left the person.
//
// The share choices are plain words: Downloads (a copy in Downloads, as the version's own
// button saves it), Message and Email (the system's own message and mail pages with the video
// attached, where this device can send them; otherwise the share sheet), Files (the Files picker) and More (the share
// sheet). The big Share button opens the whole share sheet.
//
// Quick actions: New project (a new video, straight to the media picker, as Home's New video),
// Export options and Video quality (the editor with its export settings open, Resolution first).
//
// It never gets in the way: it shows only for a Save made in the editor (SaveShare.expect), only once the render that
// read that Save is done, only while the app is on screen and the video's screen is the one showing with nothing over it
// (within a minute of the version being ready), and at most `fresh` after the Save; a version finished while the app was
// away doesn't bring it up later (the render finishing in the background says so as it always has). Once up, it stays
// until the person closes it.
import SwiftUI
import MessageUI
import Photos
import UniformTypeIdentifiers
import VideoAgentCore

/// Which Save is waiting for its version, and the version once it's made: one at a time, the newest Save's.
///
/// A Save waits for the next run of the video's own render (Exporter.renderLatest) that reads the edit it saved (edit.json
/// written since the Save began): that run answers it whichever way it ends (a new version, the edit's version already there, nothing at all), so a Save that
/// makes no version doesn't leave the page to come up for a later one (an AI's, say). Labelled options and an AI's export
/// never answer it.
@MainActor @Observable
final class SaveShare {
  static let shared = SaveShare()

  struct Ready: Identifiable, Equatable {
    var project: String
    var file: URL
    var number: Int?
    /// When the version was ready: a page not shown within `showWithin` of it isn't shown later.
    var at: Date
    var id: String { file.path }
  }

  /// How long after a Save its version still brings the page up.
  static let fresh: TimeInterval = 15 * 60
  /// How long a ready version waits for the video's screen to be free (the editor closing, or a sheet
  /// over it) before it no longer brings the page up: shown much later, it would come out of nowhere.
  static let showWithin: TimeInterval = 60

  /// The made version for the page, until a screen takes it (`take`).
  private(set) var ready: Ready?
  private var waiting: (project: String, since: Date, requestedAt: Date)?

  struct Banner: Equatable {
    var id = UUID()
    var project: String
    var message: String
  }
  private(set) var banner: Banner?

  func noteSaved(_ project: String, message: String) {
    banner = Banner(project: project, message: message)
  }

  func takeBanner(for project: String) -> String? {
    guard let b = banner, b.project == project else { return nil }
    banner = nil
    return b.message
  }

  /// The editor's Save for `project`, begun at `began`, went through: the render that reads its edit brings the page up.
  /// Pass `acceptExistingEdit: true` when the edit was already saved earlier (e.g. Mac Export's share with no unsaved edits)
  /// so an already-rendered or newly-rendered version for that existing `edit.json` still opens SharePage.
  func expect(_ project: String, began: Date, acceptExistingEdit: Bool = false) {
    waiting = (project, acceptExistingEdit ? .distantPast : began, Date())
    ready = nil
  }

  /// A run of `project`'s render that read an edit written at `editWritten` has its version (`file`): the page's, if a
  /// Save begun before that write is waiting, the app is on screen and the Save isn't stale.
  func versionMade(_ project: String, file: URL, number: Int?, editWritten: Date, active: Bool, now: Date = Date()) {
    guard let w = waiting, w.project == project, w.since <= editWritten else { return }
    waiting = nil
    guard active, now.timeIntervalSince(w.requestedAt) <= Self.fresh else { return }
    ready = Ready(project: project, file: file, number: number, at: now)
  }

  /// That run ended: a Save it read stops waiting, version or not.
  func renderEnded(_ project: String, editWritten: Date) {
    if let w = waiting, w.project == project, w.since <= editWritten { waiting = nil }
  }

  /// The page for `project` if one is ready and still fresh enough to show; taken, it's the screen's to show and close
  /// (so it stays up as long as the person keeps it, and no other screen shows it too).
  func take(for project: String, now: Date = Date()) -> Ready? {
    guard let r = ready, r.project == project else { return nil }
    ready = nil
    return now.timeIntervalSince(r.at) <= Self.showWithin ? r : nil
  }

  /// Whether a Save for `project` is waiting for its render to finish.
  func isWaiting(for project: String) -> Bool { waiting?.project == project }

  /// Cancels any waiting Save for `project`.
  func cancelWaiting(for project: String) {
    if waiting?.project == project { waiting = nil }
  }

  /// Whether a page is ready for `project` (the screen tries to take it).
  func isReady(for project: String) -> Bool { ready?.project == project }

  #if DEBUG
  /// Tests: back to nothing waiting.
  func reset() { ready = nil; waiting = nil; banner = nil }
  #endif
}

/// The page itself.
struct SharePage: View {
  let ready: SaveShare.Ready
  let title: String
  /// The video's cover (VideoCover), its picture here when it has one.
  let cover: URL?
  /// Done (or a swipe down): the page goes, leaving the video's screen.
  let close: () -> Void
  /// ‹ and the quick actions: the page goes, then the video's screen does what was asked (SimpleDesign).
  var act: (Action) -> Void = { _ in }
  @State private var photoSave = PhotoSave()
  @State private var compose: Compose?
  @State private var playing = false
  /// UI tests only (-uiTestShareInfo): what Share handed the share sheet ("shared edit-1789.mp4 812345B").
  @State private var shareInfo = ""

  enum Compose: Identifiable { case message, email; var id: Self { self } }

  /// What the page asks the video's screen to do once it has gone.
  enum Action: Equatable {
    /// ‹: back into the editor.
    case backToEditor
    /// A new video, opened in the editor on its media picker.
    case newProject
    /// The editor with its export settings open (Export options and Video quality).
    case exportSettings
  }

  static func quickActions() -> [(title: String, icon: String, id: String, action: Action)] {
    [("New project", "plus.square", "newProject", .newProject),
     ("Export options", "square.and.arrow.up", "exportOptions", .exportSettings),
     ("Video quality", "4k.tv", "videoQuality", .exportSettings)]
  }

  static func headline(savedToLibrary: Bool) -> String {
    savedToLibrary ? "Saved to Downloads" : "Saved in VidAgent"
  }

  static func subtitle(title: String, version: Int?, savedToLibrary: Bool, saving: Bool) -> String {
    let named = version.map { "“\(title)”, version \($0)" } ?? "“\(title)”"
    if savedToLibrary {
      let subject = version.map { "“\(title)”, version \($0)," } ?? "“\(title)”"
      return "\(subject) is in Downloads and VidAgent."
    }
    if saving { return "Saving to Downloads…" }
    return "\(named). Click Downloads below to save a copy."
  }

  var body: some View {
    VStack(spacing: 0) {
      header
      ScrollView {
        VStack(alignment: .leading, spacing: 28) {
          VStack(spacing: 20) {
            picture
            VStack(spacing: 6) {
              Text(Self.headline(savedToLibrary: photoSave.saved)).font(.headline).foregroundStyle(VA.text)
                .accessibilityIdentifier("share.title")
              Text(Self.subtitle(title: title, version: ready.number, savedToLibrary: photoSave.saved, saving: photoSave.saving))
                .font(.footnote).foregroundStyle(VA.dim).multilineTextAlignment(.center)
                .accessibilityIdentifier("share.subtitle")
            }
            Button {
              #if DEBUG
              shareInfo = "shared \(ready.file.lastPathComponent) \((try? FileManager.default.attributesOfItem(atPath: ready.file.path)[.size] as? Int) ?? 0)B"
              #endif
              ShareSheet.present(ready.file)
            } label: {
              Label("Share", systemImage: "square.and.arrow.up").font(.headline).foregroundStyle(.black)
                .frame(maxWidth: .infinity, minHeight: 52).background(VA.gold, in: RoundedRectangle(cornerRadius: 12))
            }
            .accessibilityIdentifier("share.share")
            choices
            if let problem = photoSave.problem {
              Text(problem).font(.footnote).foregroundStyle(.orange).multilineTextAlignment(.center)
                .accessibilityIdentifier("share.problem")
            }
          }
          .padding(.horizontal, 18).padding(.vertical, 22)
          .frame(maxWidth: .infinity)
          .background(VA.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 18))
          quickActions
        }
        .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 30)
        .frame(maxWidth: 480)
        .frame(maxWidth: .infinity)
      }
    }
    .background(VA.bg.ignoresSafeArea())
    #if DEBUG
    .overlay(alignment: .bottom) {
      if ProcessInfo.processInfo.arguments.contains("-uiTestShareInfo") {
        Text(shareInfo.isEmpty ? "none" : shareInfo).font(.system(size: 6)).opacity(0.02).allowsHitTesting(false)
          .accessibilityIdentifier("debug.shareInfo")
      }
    }
    #endif
    .sheet(item: $compose) { kind in
      ComposeSheet(kind: kind, file: ready.file, title: title) { compose = nil }.ignoresSafeArea()
    }
  }

  private var header: some View {
    ZStack {
      Text("Saved to this Mac").font(.headline).foregroundStyle(VA.dim)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("share.header")
      HStack {
        Button { act(.backToEditor) } label: {
          Image(systemName: "chevron.left").font(.system(size: 19, weight: .semibold)).foregroundStyle(VA.text).frame(width: 44, height: 44)
        }
        .accessibilityLabel("Back to the editor")
        .accessibilityIdentifier("share.back")
        Spacer()
        Button("Done", action: close)
          .font(.headline).foregroundStyle(VA.text).frame(minWidth: 44, minHeight: 44)
          .accessibilityIdentifier("share.close")
      }
    }
    .padding(.horizontal, 10)
  }

  /// The video's picture; ▶ plays the saved file.
  private var picture: some View {
    Button { playing = true } label: {
      Color.clear.frame(width: 150, height: 266)
        .overlay { if let cover { CoverPicture(url: cover) } else { VideoThumb(url: ready.file, at: 1.0) } }
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay {
          Image(systemName: "play.fill").font(.system(size: 22, weight: .semibold)).foregroundStyle(.white)
            .frame(width: 52, height: 52).background(.black.opacity(0.45), in: Circle())
        }
    }
    .buttonStyle(.plain)
    .accessibilityLabel("Play the video")
    .accessibilityIdentifier("share.play")
    .fullScreenCover(isPresented: $playing) { MediaViewer(url: ready.file) }
  }

  private var quickActions: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Quick actions").font(.title3.weight(.bold)).foregroundStyle(VA.text)
        .accessibilityAddTraits(.isHeader)
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(alignment: .top, spacing: 10) {
          ForEach(Self.quickActions(), id: \.id) { q in
            Button { act(q.action) } label: {
              VStack(spacing: 8) {
                Image(systemName: q.icon).font(.system(size: 22, weight: .medium)).foregroundStyle(VA.text)
                  .frame(width: 82, height: 62).background(VA.ink.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                Text(q.title).font(.caption).foregroundStyle(VA.dim).lineLimit(1).minimumScaleFactor(0.8)
              }
              .frame(width: 86)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(q.title)
            .accessibilityIdentifier("share.quick.\(q.id)")
          }
        }
      }
    }
  }

  private var choices: some View {
    HStack(alignment: .top, spacing: 6) {
      choice("Downloads", icon: photoSave.saved ? "checkmark" : "arrow.down.circle", id: "photos", saved: photoSave.saved, busy: photoSave.saving) {
        Task { await photoSave.save(ready.file, cover: cover) }
      }
      .disabled(photoSave.saving || photoSave.saved)
      choice("Message", icon: "message", id: "message") {
        if MFMessageComposeViewController.canSendText() && MFMessageComposeViewController.canSendAttachments() { compose = .message }
        else { ShareSheet.present(ready.file) }
      }
      choice("Email", icon: "envelope", id: "email") {
        // (mail takes attachments of a few megabytes only: a bigger video goes through the share sheet, where mail sends it its own way)
        let bytes = (try? FileManager.default.attributesOfItem(atPath: ready.file.path)[.size] as? Int) ?? 0
        if MFMailComposeViewController.canSendMail() && bytes < 20_000_000 { compose = .email } else { ShareSheet.present(ready.file) }
      }
      choice("Files", icon: "folder", id: "files") { FilesExport.present(ready.file) }
      choice("More", icon: "ellipsis", id: "more") { ShareSheet.present(ready.file) }
    }
  }

  private func choice(_ title: String, icon: String, id: String, saved: Bool = false, busy: Bool = false, action: @escaping () -> Void) -> some View {
    Button {
      action()
    } label: {
      VStack(spacing: 8) {
        ZStack {
          Circle().fill(saved ? Color.green.opacity(0.18) : VA.ink.opacity(0.1))
          if busy {
            ProgressView().tint(VA.text)
          } else {
            Image(systemName: icon).font(.system(size: 20, weight: saved ? .bold : .medium))
              .foregroundStyle(saved ? .green : VA.text)
          }
        }
        .frame(width: 52, height: 52)
        Text(title).font(.caption).foregroundStyle(saved ? .green : VA.dim).lineLimit(1).minimumScaleFactor(0.8)
      }
      .frame(maxWidth: .infinity)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(id == "photos" && photoSave.saved ? ("Saved to Downloads") : title)
    .accessibilityIdentifier("share.\(id)")
  }
}

/// The system's own message or mail page, with the video attached.
private struct ComposeSheet: UIViewControllerRepresentable {
  let kind: SharePage.Compose
  let file: URL
  let title: String
  /// Sent or cancelled: the sheet goes (through SwiftUI's own state, so the same choice opens it again).
  let done: () -> Void

  func makeCoordinator() -> Coordinator { Coordinator(done: done) }

  func makeUIViewController(context: Context) -> UIViewController {
    let name = Exporter.fileBase(title) + "." + (file.pathExtension.isEmpty ? "mp4" : file.pathExtension)
    let type = UTType(filenameExtension: file.pathExtension)?.identifier ?? UTType.mpeg4Movie.identifier
    switch kind {
    case .message:
      let m = MFMessageComposeViewController()
      m.messageComposeDelegate = context.coordinator
      m.addAttachmentURL(file, withAlternateFilename: name)
      return m
    case .email:
      let m = MFMailComposeViewController()
      m.mailComposeDelegate = context.coordinator
      m.setSubject(title)
      if let data = try? Data(contentsOf: file, options: .mappedIfSafe) { m.addAttachmentData(data, mimeType: UTType(type)?.preferredMIMEType ?? "video/mp4", fileName: name) }
      return m
    }
  }
  func updateUIViewController(_ vc: UIViewController, context: Context) {}

  final class Coordinator: NSObject, MFMessageComposeViewControllerDelegate, MFMailComposeViewControllerDelegate {
    let done: () -> Void
    init(done: @escaping () -> Void) { self.done = done }
    func messageComposeViewController(_ controller: MFMessageComposeViewController, didFinishWith result: MessageComposeResult) { done() }
    func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: Error?) { done() }
  }
}

/// The Files picker, to keep a copy of the video where the person chooses (presented over whatever is on screen, as
/// ShareSheet is).
@MainActor enum FilesExport {
  static func present(_ url: URL) {
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
    guard var shown = scene?.keyWindow?.rootViewController else { return }
    while let next = shown.presentedViewController { shown = next }
    shown.present(UIDocumentPickerViewController(forExporting: [url], asCopy: true), animated: true)
  }
}
