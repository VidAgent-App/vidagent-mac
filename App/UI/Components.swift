// Shared look and pieces: colours, the device the app runs on, media tiles and thumbnails.
import SwiftUI

enum VA {
  /// A color with one value in dark mode and another in light mode (it follows Appearance in Settings), and stronger
  /// ones, when given, for Increase Contrast (Settings › Accessibility › Display & Text Size).
  private static func pair(dark: UIColor, light: UIColor, darkHigh: UIColor? = nil, lightHigh: UIColor? = nil) -> Color {
    Color(UIColor { t in
      let high = t.accessibilityContrast == .high
      return t.userInterfaceStyle == .light ? (high ? lightHigh ?? light : light) : (high ? darkHigh ?? dark : dark)
    })
  }
  static let bg = pair(dark: UIColor(red: 0.043, green: 0.043, blue: 0.047, alpha: 1), light: UIColor(red: 0.953, green: 0.953, blue: 0.965, alpha: 1))
  static let card = pair(dark: UIColor(red: 0.095, green: 0.095, blue: 0.105, alpha: 1), light: .white)
  /// Text and icons (white in dark mode, near-black in light).
  static let text = pair(dark: .white, light: UIColor(red: 0.07, green: 0.07, blue: 0.08, alpha: 1))
  /// Text on a `text`-colored fill (a selected pill, the white button in dark mode).
  static let onText = pair(dark: UIColor(red: 0.043, green: 0.043, blue: 0.047, alpha: 1), light: .white)
  /// Tints, fields and hairlines: `ink.opacity(0.06)` is a faint field in either mode.
  static let ink = pair(dark: .white, light: .black)
  static let line = ink.opacity(0.08)
  static let gold = Color(red: 1, green: 0.77, blue: 0)           // fills (buttons, selected chips): black text on it in both modes
  /// Gold as text or an icon: deeper in light mode so small text still has 4.5:1 contrast on white and the grey page.
  static let accent = pair(dark: UIColor(red: 1, green: 0.77, blue: 0, alpha: 1), light: UIColor(red: 0.52, green: 0.33, blue: 0, alpha: 1),
                           lightHigh: UIColor(red: 0.42, green: 0.26, blue: 0, alpha: 1))
  /// Secondary text: at least 4.5:1 on the page and on cards in both modes (WCAG AA), stronger with Increase Contrast.
  static let dim = pair(dark: UIColor(white: 1, alpha: 0.55), light: UIColor(white: 0, alpha: 0.6),
                        darkHigh: UIColor(white: 1, alpha: 0.75), lightHigh: UIColor(white: 0, alpha: 0.75))
}

/// Settings › Appearance: follow the device, or always light or dark.
enum Appearance: String, CaseIterable, Identifiable {
  case system, light, dark
  var id: String { rawValue }
  var title: String { switch self { case .system: "System"; case .light: "Light"; case .dark: "Dark" } }
  var style: UIUserInterfaceStyle { switch self { case .system: .unspecified; case .light: .light; case .dark: .dark } }
  static let key = "appearance"
  static var current: Appearance { Appearance(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .system }
  /// Set on every window (sheets and the Mac's windows included), which also works going back to System.
  @MainActor static func apply(_ a: Appearance = current) {
    for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
      for w in scene.windows { w.overrideUserInterfaceStyle = a.style }
    }
  }
}

/// An error message with a Copy button (selecting text doesn't work everywhere), so it can be pasted.
struct CopyableError: View {
  let text: String
  var color: Color = .red
  @State private var copied = false
  var body: some View {
    VStack(spacing: 6) {
      Text(text).font(.footnote).foregroundStyle(color).multilineTextAlignment(.center).textSelection(.enabled)
      Button {
        UIPasteboard.general.string = text
        copied = true
        Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
      } label: {
        Label(copied ? "Copied" : "Copy error", systemImage: copied ? "checkmark" : "doc.on.doc").font(.caption.weight(.semibold)).foregroundStyle(VA.dim)
      }
      .buttonStyle(.plain)
    }
  }
}

/// What the app asks of the Mac it runs on.
enum Platform {
  /// Graphics are drawn from a window, so they can be drawn only while one is on screen.
  @MainActor static var canDrawGraphics: Bool { macWindowVisible }

  /// Some part of a VidAgent window is on screen (AppKit's occlusion state, read through the Objective-C runtime:
  /// a Mac Catalyst app can't import AppKit). True when it can't be told.
  @MainActor static var macWindowVisible: Bool {
    if RenderHost.window != nil { return RenderHost.visible }   // drawn in the render window, which is always on screen
    guard let app = (NSClassFromString("NSApplication") as? NSObject.Type)?.value(forKey: "sharedApplication") as? NSObject,
          let windows = app.value(forKey: "windows") as? [NSObject] else { return true }
    let visible: UInt = 1 << 1                     // NSWindowOcclusionStateVisible
    return windows.contains { (($0.value(forKey: "occlusionState") as? UInt) ?? visible) & visible != 0 && ($0.value(forKey: "isVisible") as? Bool ?? true) }
  }
  /// What to tell the person when graphics can't be drawn now.
  static var offScreenHint: String {
    "VidAgent's window is minimized or on another desktop, and the graphics only render while it's on screen. Bring the window back to continue."
  }
}

/// A length as minutes and seconds: "1:05".
enum MediaLength {
  static func time(_ s: Double) -> String { let t = Int(s.rounded()); return String(format: "%d:%02d", t / 60, t % 60) }
}

/// Shared off-main image cache for lightweight Home/Template/Explore thumbnail decoding (keeps 60fps scroll).
enum AsyncImageThumbCache {
  nonisolated(unsafe) static let cache: NSCache<NSString, UIImage> = {
    let c = NSCache<NSString, UIImage>()
    c.countLimit = 240
    return c
  }()

  static func load(url: URL) async -> UIImage? {
    let key = url.path as NSString
    if let hit = cache.object(forKey: key) { return hit }
    return await Task.detached(priority: .userInitiated) {
      guard let img = UIImage(contentsOfFile: url.path) else { return nil }
      cache.setObject(img, forKey: key)
      return img
    }.value
  }

}

struct Thumb: View {
  let url: URL?
  @State private var image: UIImage?
  var body: some View {
    Rectangle().fill(VA.ink.opacity(0.08))
      .overlay {
        if let image {
          Image(uiImage: image).resizable().scaledToFill().allowsHitTesting(false)
        }
      }
      .clipped()
      .allowsHitTesting(false)
      .task(id: url) {
        guard let url else { image = nil; return }
        if let hit = AsyncImageThumbCache.cache.object(forKey: url.path as NSString) {
          image = hit
          return
        }
        image = await AsyncImageThumbCache.load(url: url)
      }
  }
}
