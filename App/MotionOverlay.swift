// The motion runtime's page in a capture web view: the runtime's shell.html (MotionFiles) with the edit's MotionDoc
// booted in render mode on the device's assets (va://font, va://frame), showing one layer (the items in front of the
// person, or those drawn behind). The shell installs the names HFOverlay.frame already drives
// (window.__player.renderSeek, __renderReady), so whole frames are captured by the legacy code unchanged;
// window.__motion.plan gives each frame's items with their signatures, window.__motion.solo and bounds let one item
// be captured alone, cut to what it paints (a sprite).
import Foundation
import CryptoKit
import WebKit
import VideoAgentCore

@MainActor
enum MotionOverlay {
  enum Layer: String { case front, behind, all }

  /// The page served at va://page/index.html for `json` (a MotionDoc): the shell sized like the legacy pages
  /// (viewport = the composition, so 1 CSS px is one composition px at any capture scale), the runtime from
  /// va://motion/, the doc booted before it runs. `fps`: the capture rate (the frame rate × motion-blur subframes),
  /// so render-mode seeks land on every subframe. Nil when the app has no runtime.
  /// `scale`: drawn at that size in a view of the device's width (the timeline editor's live captions) instead.
  /// `captionMoves`: the captions' animations (CaptionAnimations.script), put on them by va-caption-moves.js; with
  /// `captionMovesLater` the script is on the page without them (the editor's preview, which sets them as they change).
  /// `captionSubs`: Bilingual captions' second lines (CaptionTranslation.script), put on them by va-caption-subs.js;
  /// `captionSubsLater` likewise for the editor's preview.
  /// `captionOne`: Single Line captions' words (CaptionAnimations.singleLineScript), shown one at a time and white by
  /// va-caption-one.js; `captionOneLater` ("hide" or "only") puts the script on with that mode and no words yet (the
  /// editor's preview). `hiding`: items left out of this page (Single Line captions, on a page of their own); `only`:
  /// the items it shows, the rest left out (that page).
  static func page(json: String, width: Int, height: Int, fps: Int, layer: Layer, scale: Double? = nil,
                   captionMoves: String? = nil, captionMovesLater: Bool = false,
                   captionSubs: String? = nil, captionSubsLater: Bool = false,
                   captionHighlights: String? = nil, captionHighlightsLater: Bool = false,
                   captionOne: String? = nil, captionOneLater: String? = nil, hiding: Set<String> = [], only: Set<String>? = nil) -> String? {
    guard let shellURL = MotionFiles.file("shell.html"), var html = try? String(contentsOf: shellURL, encoding: .utf8),
          var doc = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else { return nil }
    // the page draws only what the runtime gives it: a script from anywhere else goes (anything it drew would be
    // painted into every export)
    html = html.replacingOccurrences(of: #"<script\b[^>]*\bsrc="https?://[^"]*"[^>]*>\s*</script>"#, with: "", options: .regularExpression)
    doc["fps"] = fps
    guard let d = try? JSONSerialization.data(withJSONObject: doc),
          let docJS = String(data: d, encoding: .utf8)?.replacingOccurrences(of: "</", with: "<\\/") else { return nil }
    if let r = html.range(of: #"<meta name="viewport"[^>]*>"#, options: .regularExpression) {
      let viewport = scale == nil ? "width=\(width), height=\(height)" : "width=device-width, initial-scale=1, user-scalable=no"
      html.replaceSubrange(r, with: "<meta name=\"viewport\" content=\"\(viewport)\" />")
    }
    html = html.replacingOccurrences(of: "src=\"motion-runtime.js\"", with: "src=\"va://motion/motion-runtime.js\"")
    var boot = "<script>window.__MOTION_BOOT__ = {doc: \(docJS), mode: \"render\", device: true\(scale.map { ", scale: \($0)" } ?? "")};</script>"
    // native captions read the faces the runtime declares, so this goes before it (NativeCaptions)
    if NativeCaptions.enabled { boot = "<script src=\"va://lib/va-native-captions.js\"></script>\n" + boot }
    // Single Line: after the animations' and the second lines' scripts (so its marks go on after theirs)
    // (`captionOneLater`: its mode, the words set later: the editor's preview, "hide" or "only")
    if captionOne != nil || captionOneLater != nil {
      let mode = captionOneLater.map { "window.__VA_CAPTION_ONE_MODE__ = \"\($0)\";" } ?? ""
      boot = "<script>\(mode)\(captionOne ?? "window.__VA_CAPTION_ONE__ = null;")</script>\n<script src=\"va://lib/va-caption-one.js\"></script>\n" + boot
    }
    // per-word caption highlights: styled with their chosen script/accent font, colour and scale
    if captionHighlights != nil || captionHighlightsLater {
      boot = "<script>\(captionHighlights ?? "window.__VA_CAPTION_HIGHLIGHTS__ = null;")</script>\n<script src=\"va://lib/va-caption-highlights.js\"></script>\n" + boot
    }
    // the second lines: before the runtime, after the animations' script (so they're on before a pose is worked out)
    if captionSubs != nil || captionSubsLater {
      boot = "<script>\(captionSubs ?? "window.__VA_CAPTION_SUBS__ = null;")</script>\n<script src=\"va://lib/va-caption-subs.js\"></script>\n" + boot
    }
    // the captions' animations: before the runtime, which sets the window.__motion the script wraps
    if captionMoves != nil || captionMovesLater {
      boot = "<script>\(captionMoves ?? "window.__VA_CAPTION_MOVES__ = null;")</script>\n<script src=\"va://lib/va-caption-moves.js\"></script>\n" + boot
    }
    guard let rt = html.range(of: "<script src=\"va://motion/motion-runtime.js\"") else { return nil }
    html.insert(contentsOf: boot + "\n", at: rt.lowerBound)
    // items left out of this page, or all but some (Single Line captions' own page)
    func ids(_ set: Set<String>) -> [String] { set.sorted().map { "[data-item=\"" + $0.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "<", with: "\\3c ") + "\"]" } }
    var css = ""
    if !hiding.isEmpty { css += ids(hiding).joined(separator: ", ") + " { visibility: hidden !important; }" }
    if let only { css += "[data-item]" + ids(only).map { ":not(\($0))" }.joined() + " { visibility: hidden !important; }" }
    if !css.isEmpty, let head = html.range(of: "</head>") { html.insert(contentsOf: "<style>\(css)</style>", at: head.lowerBound) }
    if layer != .all, let end = html.range(of: "</body>", options: .backwards) {
      html.insert(contentsOf: "<script>window.__motion && window.__motion.layer(\"\(layer.rawValue)\")</script>\n", at: end.lowerBound)
    }
    return html
  }

  /// One visible item of a frame (the runtime's FramePlanItem), `sig` its picture. With `rest`, the item only moves
  /// and fades here: the picture is also the one of `rest` (the item at time `at`) moved by m ([tx, ty, sx, sy,
  /// degrees], composition px about the box centre `c`) and faded by `a`. `m` with `a` 0 and no rest: it shows nothing.
  struct Entry {
    let id: String, sig: String, isolated: Bool
    let m: [Double]?, c: [Double]?, a: Double, at: Double?, rest: String?
    /// Shows nothing in this frame.
    var hidden: Bool { m != nil && a <= 0 && rest == nil }
    /// The rest sprite moved stands for this frame: always for a pure fade (exact: the page fades a group the same
    /// way), and for a move or scale only with UserDefaults motionMoveSprites (a resampled sprite is close to the
    /// page's fresh raster, 44.5–45.6 dB on a graphic's exit, but not the same).
    var moved: Bool {
      guard let m, rest != nil, at != nil, c != nil else { return false }
      let still = m[0] == 0 && m[1] == 0 && m[2] == 1 && m[3] == 1 && m[4] == 0
      return still || UserDefaults.standard.bool(forKey: "motionMoveSprites")
    }
  }

  /// Each time's visible items of `layer`, in drawing order. Nil when the page can't plan.
  static func plans(_ view: HFOverlay, times: [Double], behind: Set<String>, layer: Layer, hiding: Set<String> = [], only: Set<String>? = nil) async throws -> [[Entry]]? {
    var out: [[Entry]] = []
    out.reserveCapacity(times.count)
    var i = 0
    while i < times.count {
      let part = Array(times[i..<min(i + 600, times.count)])
      let plans = (try await view.web.callAsyncJavaScript("return window.__motion.plan(times);", arguments: ["times": part], contentWorld: .page) as? [[String: Any]]) ?? []
      guard plans.count == part.count else { return nil }
      for p in plans {
        let items = (p["items"] as? [[String: Any]]) ?? []
        out.append(items.compactMap { it -> Entry? in
          guard let id = it["id"] as? String, let sig = it["sig"] as? String else { return nil }
          switch layer { case .front: if behind.contains(id) { return nil }; case .behind: if !behind.contains(id) { return nil }; case .all: break }
          if hiding.contains(id) || only.map({ !$0.contains(id) }) == true { return nil }
          let m = (it["m"] as? [NSNumber])?.map(\.doubleValue)
          return Entry(id: id, sig: sig, isolated: (it["isolated"] as? Bool) ?? true, m: m?.count == 5 ? m : nil,
                       c: (it["c"] as? [NSNumber])?.map(\.doubleValue), a: (it["a"] as? NSNumber)?.doubleValue ?? 1,
                       at: (it["at"] as? NSNumber)?.doubleValue, rest: it["rest"] as? String)
        })
      }
      i += part.count
    }
    return out
  }

  /// A frame's content key: its items in drawing order with their signatures (one that shows nothing left out),
  /// hashed. Frames with nothing on them share one key. "mo-<hash>": no timeline time in it, so a retime or re-cut
  /// reuses captures and chunks. The signatures carry the item's type, version, fields, box and the runtime's
  /// pixel generation (CORE_PIXELS), never the build.
  static func frameKey(_ entries: [Entry]) -> String {
    key(entries.filter { !$0.hidden }.map { $0.id + "=" + $0.sig })
  }

  static func key(_ sigs: [String]) -> String {
    let h = SHA256.hash(data: Data(sigs.joined(separator: "\n").utf8))
    return "mo-" + h.prefix(16).map { String(format: "%02x", $0) }.joined()
  }

  /// A sprite's key: its signature alone (equal signatures are equal pixels, whichever item and whenever).
  static func spriteKey(_ sig: String) -> String {
    let h = SHA256.hash(data: Data(sig.utf8))
    return "ms-" + h.prefix(16).map { String(format: "%02x", $0) }.joined()
  }
}

extension HFOverlay {
  /// The capture px a sprite is padded by on each side, past what the runtime measures it paints (antialiasing, and
  /// filters it doesn't measure).
  static let spritePad = 6.0
  #if DEBUG
  nonisolated(unsafe) static var loggedGeometry = false
  #endif

  /// Motion item `id` alone at t, cut to what it paints (its measured visual box, padded, on whole capture pixels):
  /// the image and its top-left in capture px; nil when it paints nothing.
  func sprite(at t: Double, id: String, waitForForeground: Double = 0) async throws -> (image: CGImage, x: Int, y: Int)? {
    let deadline = Date().addingTimeInterval(waitForForeground)
    while !Platform.canDrawGraphics {
      if removed { throw CancellationError() }
      if Date() > deadline { throw RenderErrorText(Platform.offScreenHint) }
      try await Task.sleep(for: .milliseconds(500))
    }
    let v = try await web.callAsyncJavaScript("""
      const m = window.__motion;
      m.solo(id);
      await m.seek(t);
      const b = m.bounds([id])[0];
      await new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)));
      return b && b.visual ? [b.visual.x, b.visual.y, b.visual.w, b.visual.h] : null;
      """, arguments: ["t": t, "id": id], contentWorld: .page) as? [NSNumber]
    guard let r = v?.map(\.doubleValue), let (x0, y0, x1, y1, pt) = spriteRect(r) else { return nil }
    let rect = CGRect(x: x0 * pt, y: y0 * pt, width: (x1 - x0) * pt, height: (y1 - y0) * pt)
    let cg = try await GraphicsCapture.image(web, rect: rect, scale: captureScale * 1, documentWidth: pixelSize.width)
    if cg.width != Int(x1 - x0) || cg.height != Int(y1 - y0) {
      FileHandle.standardError.write("[motion] sprite snapshot \(cg.width)x\(cg.height) for a \(Int(x1 - x0))x\(Int(y1 - y0)) rect\n".data(using: .utf8)!)
    }
    return (cg, Int(x0), Int(y0))
  }

  /// A sprite's rect in capture px (x0, y0, x1, y1) for the item's visual box `r` (composition px: x, y, w, h), padded
  /// and on the grid where capture px, view points and CSS px all fall on whole numbers; `pt` is view points per
  /// capture px. Nil when it paints nothing.
  func spriteRect(_ r: [Double]) -> (Double, Double, Double, Double, Double)? {
    guard r.count == 4, r[2] > 0, r[3] > 0 else { return nil }
    // capture px: z per CSS px (the page's viewport is the composition)
    let W = (Double(pixelSize.width) * zoom * captureScale).rounded(), H = (Double(pixelSize.height) * zoom * captureScale).rounded()
    let z = W / Double(pixelSize.width), pad = Self.spritePad
    let pt = Double(web.bounds.width) / W                // view points per capture px
    // A snapshot rect's edges go on whole capture px, whole view points and whole CSS px, or the sprite lands up to a
    // pixel off the whole-frame capture (the Mac rounds the rect in CSS px: with zoom 1.25 that's every 10 capture px)
    let whole = { (x: Double) in abs(x - x.rounded()) < 1e-6 }
    let g = Double((1...4096).first { k in whole(Double(k) * pt) && whole(Double(k) / z) } ?? 1)   // px per step
    func down(_ v: Double) -> Double { (v / g).rounded(.down) * g }
    func up(_ v: Double) -> Double { (v / g).rounded(.up) * g }
    let x0 = max(0, down(r[0] * z - pad)), y0 = max(0, down(r[1] * z - pad))
    let x1 = min(W, up((r[0] + r[2]) * z + pad)), y1 = min(H, up((r[1] + r[3]) * z + pad))
    guard x1 > x0, y1 > y0 else { return nil }
    #if DEBUG
    if !Self.loggedGeometry {
      Self.loggedGeometry = true
      FileHandle.standardError.write("[motion] sprite geometry: view \(web.bounds.size) pt, screen scale \(UIScreen.main.scale), window scale \(web.window?.screen.scale ?? 0), contentScale \(web.contentScaleFactor), capture \(W)x\(H) px, pt/px \(pt), grid \(g) px\n".data(using: .utf8)!)
    }
    #endif
    return (x0, y0, x1, y1, pt)
  }

  /// Capture px per composition px.
  var captureZ: Double { (Double(pixelSize.width) * zoom * captureScale).rounded() / Double(pixelSize.width) }
}
