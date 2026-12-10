// Edit Pilot's saved chats: each project's conversations with the person's own AI on this Mac, kept on the Mac only.
// A chat keeps its messages, the steps each turn took, and the AI's own session ids so its command-line tool picks up
// where it left off.
import Foundation

/// One saved conversation.
struct EditPilotChat: Codable, Identifiable, Equatable, Sendable {
  let id: UUID
  var title: String
  let createdAt: Date
  var updatedAt: Date
  var messages: [LocalAIChatMessage]
  /// Each provider's session id (LocalAIProviderID raw value → id), so the CLI resumes its own conversation.
  var sessionIDs: [String: String]

  init(id: UUID = UUID(), title: String = "", createdAt: Date = Date(), updatedAt: Date = Date(),
       messages: [LocalAIChatMessage] = [], sessionIDs: [String: String] = [:]) {
    self.id = id
    self.title = title
    self.createdAt = createdAt
    self.updatedAt = updatedAt
    self.messages = messages
    self.sessionIDs = sessionIDs
  }

  /// A title from the first thing the person asked: its first line, up to 48 characters.
  static func title(from text: String) -> String {
    let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.count > 48 else { return trimmed }
    return String(trimmed.prefix(47)).trimmingCharacters(in: .whitespaces) + "…"
  }
}

/// What the chat list shows for each saved chat.
struct EditPilotChatSummary: Identifiable, Equatable, Sendable {
  let id: UUID
  var title: String
  var updatedAt: Date
  var messageCount: Int
  /// Everything the person and the AI wrote, lowercased, for the list's search.
  var searchText: String
}

/// Reads and writes one project's chats on this Mac (`EditPilotChats/<project>` in the app's support folder), and removes them
/// when the project is permanently deleted.
struct EditPilotChatStore: Sendable {
  let folder: URL

  nonisolated private static let ioLock = NSLock()

  nonisolated static var baseRoot: URL {
    AppFolders.support
      .appendingPathComponent("EditPilotChats", isDirectory: true)
  }

  /// Removes saved Edit Pilot chats for a permanently deleted project. Returns `true` only when its folder is gone.
  @discardableResult
  nonisolated static func purgeProject(_ project: String) -> Bool {
    ioLock.withLock {
      let fm = FileManager.default
      let dir = baseRoot.appendingPathComponent(safeName(project), isDirectory: true)
      guard fm.fileExists(atPath: dir.path) else { return true }
      do {
        try fm.removeItem(at: dir)
        return !fm.fileExists(atPath: dir.path)
      } catch {
        return false
      }
    }
  }

  /// Copies Edit Pilot chats from `fromProject` to `toProject` when keeping a re-keyed Trash copy while another active
  /// or trashed copy still references `fromProject`.
  @discardableResult
  nonisolated static func copyProjectChats(from fromProject: String, to toProject: String) -> Bool {
    ioLock.withLock {
      let fm = FileManager.default
      let src = baseRoot.appendingPathComponent(safeName(fromProject), isDirectory: true)
      let dst = baseRoot.appendingPathComponent(safeName(toProject), isDirectory: true)
      guard src.standardizedFileURL.path != dst.standardizedFileURL.path,
            fm.fileExists(atPath: src.path) else { return true }
      guard !fm.fileExists(atPath: dst.path) else { return false }
      do {
        try fm.copyItem(at: src, to: dst)
        return true
      } catch {
        return false
      }
    }
  }

  init(project: String, root: URL? = nil) {
    if let root {
      folder = root.appendingPathComponent(Self.safeName(project), isDirectory: true)
      return
    }
    let base = Self.baseRoot
    folder = base.appendingPathComponent(Self.safeName(project), isDirectory: true)
  }

  /// A folder name from a project's name: letters, digits, dot, dash and underscore; anything else becomes "_".
  nonisolated static func safeName(_ project: String) -> String {
    let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_"))
    let mapped = String(project.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
    let trimmed = mapped.trimmingCharacters(in: CharacterSet(charactersIn: "."))
    return trimmed.isEmpty ? "_" : String(trimmed.prefix(120))
  }

  private static let encoder: JSONEncoder = {
    let e = JSONEncoder()
    e.dateEncodingStrategy = .iso8601
    return e
  }()

  private static let decoder: JSONDecoder = {
    let d = JSONDecoder()
    d.dateDecodingStrategy = .iso8601
    return d
  }()

  private func url(for id: UUID) -> URL { folder.appendingPathComponent("\(id.uuidString).json") }

  /// Every saved chat with at least one message, newest first.
  func loadAll() -> [EditPilotChat] {
    guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return [] }
    return files
      .filter { $0.pathExtension == "json" }
      .compactMap { try? Self.decoder.decode(EditPilotChat.self, from: Data(contentsOf: $0)) }
      .filter { !$0.messages.isEmpty }
      .sorted { $0.updatedAt > $1.updatedAt }
  }

  func load(_ id: UUID) -> EditPilotChat? {
    (try? Data(contentsOf: url(for: id))).flatMap { try? Self.decoder.decode(EditPilotChat.self, from: $0) }
  }

  /// Saves the chat (an empty one isn't kept). Fenced under `ioLock` against a project purge running at the same time.
  func save(_ chat: EditPilotChat) {
    guard !chat.messages.isEmpty else { return }
    Self.ioLock.withLock {
      do {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Self.encoder.encode(chat).write(to: url(for: chat.id), options: .atomic)
      } catch {
        // A chat that can't be saved stays in memory for this session; nothing else depends on the file.
      }
    }
  }

  func delete(_ id: UUID) {
    try? FileManager.default.removeItem(at: url(for: id))
  }

  static func summary(of chat: EditPilotChat) -> EditPilotChatSummary {
    let words = ([chat.title] + chat.messages.map(\.text)).joined(separator: "\n").lowercased()
    return EditPilotChatSummary(id: chat.id, title: chat.title, updatedAt: chat.updatedAt,
                                messageCount: chat.messages.count, searchText: words)
  }
}
