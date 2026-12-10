// Where the package keeps files it can make again (motion fields read from footage, a compiled model). An app points
// `base` at its own caches folder before it renders; left alone, it is a folder of this process's own in the user's
// caches.
import Foundation

public enum CacheFolder {
  nonisolated(unsafe) public static var base: URL = {
    let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
    return caches.appendingPathComponent(Bundle.main.bundleIdentifier ?? "VidAgent", isDirectory: true)
  }()
}
