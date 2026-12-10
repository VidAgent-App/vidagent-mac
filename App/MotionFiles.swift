// The motion runtime bundled with the app (MotionRuntime/), for drawing captions and motion graphics.
import Foundation

@MainActor
enum MotionFiles {
  private static let fm = FileManager.default

  static var bundled: URL? {
    guard let u = Bundle.main.url(forResource: "MotionRuntime", withExtension: nil),
          fm.fileExists(atPath: u.appendingPathComponent("shell.html").path) else { return nil }
    return u
  }

  private static func manifest(in dir: URL?) -> [String: Any]? {
    guard let dir, let d = try? Data(contentsOf: dir.appendingPathComponent("motion-files.json")) else { return nil }
    return try? JSONSerialization.jsonObject(with: d) as? [String: Any]
  }

  static var available: Bool { bundled != nil }
  static var core: Int { (manifest(in: bundled)?["core"] as? Int) ?? 0 }
  static var build: String? { manifest(in: bundled)?["build"] as? String }

  nonisolated static func file(_ path: String) -> URL? {
    guard !path.contains(".."),
          let dir = Bundle.main.url(forResource: "MotionRuntime", withExtension: nil) else { return nil }
    let u = dir.appendingPathComponent(path)
    return FileManager.default.fileExists(atPath: u.path) ? u : nil
  }
}
