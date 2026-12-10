// The motion runtime bundled with the app (MotionRuntime/), or overridden by the active EditorHost,
// for drawing captions and motion graphics.
import Foundation

@MainActor
enum MotionFiles {
  private static let fm = FileManager.default

  static var bundled: URL? {
    guard let u = Bundle.main.url(forResource: "MotionRuntime", withExtension: nil),
          fm.fileExists(atPath: u.appendingPathComponent("shell.html").path) else { return nil }
    return u
  }

  /// Active motion-runtime directory: prefers a host-managed directory when available, otherwise the bundled copy.
  static var activeDirectory: URL? {
    if let dir = EditorHostRuntime.shared.resolveMotionRuntimeDirectory(),
       fm.fileExists(atPath: dir.appendingPathComponent("shell.html").path) {
      return dir
    }
    return bundled
  }

  private static func manifest(in dir: URL?) -> [String: Any]? {
    guard let dir, let d = try? Data(contentsOf: dir.appendingPathComponent("motion-files.json")) else { return nil }
    return try? JSONSerialization.jsonObject(with: d) as? [String: Any]
  }

  static var available: Bool { activeDirectory != nil }
  static var core: Int { (manifest(in: activeDirectory)?["core"] as? Int) ?? 0 }
  static var build: String? { manifest(in: activeDirectory)?["build"] as? String }

  static func refresh() {
    EditorHostRuntime.shared.refreshMotionRuntime()
  }

  nonisolated static func file(_ path: String) -> URL? {
    guard !path.contains("..") else { return nil }
    if let hostDir = EditorHostRuntime.config.motionRuntimeDirectoryResolver?() {
      let candidate = hostDir.appendingPathComponent(path)
      if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
    }
    guard let dir = Bundle.main.url(forResource: "MotionRuntime", withExtension: nil) else { return nil }
    let u = dir.appendingPathComponent(path)
    return FileManager.default.fileExists(atPath: u.path) ? u : nil
  }
}
