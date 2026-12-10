import Foundation
import Observation

/// A save only succeeds when the platform destination confirms it. Keep the failure visible and allow retrying.
/// A video's cover (VideoCover) goes with it, as a picture beside it.
@MainActor @Observable
final class PhotoSave {
  private(set) var saving = false
  private(set) var saved = false
  /// The last save took the video's cover too.
  private(set) var withCover = false
  var problem: String?
  @ObservationIgnored var write: (URL, URL?) async throws -> Void = { _ = try await Exporter.shared.saveVideo($0, cover: $1) }

  func save(_ url: URL, cover: URL? = nil) async {
    guard !saving else { return }
    saving = true; saved = false; withCover = false; problem = nil
    defer { saving = false }
    do { try await write(url, cover); saved = true; withCover = cover != nil }
    catch { problem = error.localizedDescription }
  }
}
