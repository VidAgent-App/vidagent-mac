// HyperFrames graphics in a hidden WKWebView, captured frame by frame as transparent images and composited over the
// native video by Renderer.overlay. Seeking uses the HyperFrames runtime's own window.__player.renderSeek(t), exactly
// as the CLI drives Chrome, then the page's own window.seek(t) if it has one (pages that compute every style from the
// time, with va://lib/va-motion.js). The page comes from the edit document, served over a va:// scheme (VAScheme
// below).
import Foundation
import UIKit
import WebKit
import ImageIO
import CoreImage
import UniformTypeIdentifiers
import Compression
import VideoAgentCore

@MainActor
final class HFOverlay: NSObject, WKNavigationDelegate {
  let web: WKWebView
  let pixelSize: CGSize
  private var loaded: CheckedContinuation<Void, Error>?

  private let scheme: VAScheme?
  /// A font this view's page couldn't get (VAScheme.missedFont): what it draws isn't kept in the frame cache.
  var missedFont: String? { scheme?.missedFont }

  let captureScale: Double
  let zoom: Double

  /// `captureScale` < 1 captures at reduced size (previews). `zoom` > 1 supersamples camera layers
  /// for native push-ins with a larger web view. Each view gets its own
  /// data store so parallel views can run in separate WebKit processes.
  init(width: Int = 1080, height: Int = 1920, scheme: VAScheme? = nil, captureScale: Double = 1, zoom: Double = 1) {
    let scale = UIScreen.main.scale / zoom
    pixelSize = CGSize(width: width, height: height)
    self.scheme = scheme
    self.captureScale = captureScale
    self.zoom = zoom
    let cfg = WKWebViewConfiguration()
    cfg.websiteDataStore = .nonPersistent()
    if let scheme { cfg.setURLSchemeHandler(scheme, forURLScheme: "va") }
    cfg.suppressesIncrementalRendering = true
    cfg.mediaTypesRequiringUserActionForPlayback = []
    // keep drawing when the window is hidden, minimized or on another Space (a Mac render would stall there)
    cfg.preferences.inactiveSchedulingPolicy = .none
    // view is (width/scale) points wide; the page's viewport width=1080 then maps 1 CSS px to 1 device pixel
    web = WKWebView(frame: CGRect(x: 0, y: 0, width: CGFloat(width) / scale, height: CGFloat(height) / scale), configuration: cfg)
    web.isOpaque = false
    web.backgroundColor = .clear
    web.scrollView.backgroundColor = .clear
    web.scrollView.isScrollEnabled = false
    web.scrollView.contentInsetAdjustmentBehavior = .never
    super.init()
    web.navigationDelegate = self
  }

  /// Loads a graphics page from an edit document (served by the VAScheme this overlay was made with) and waits for the
  /// HyperFrames runtime to report ready. The web view has to be in the window to paint, so it sits off-screen to the
  /// left.
  func loadPage() async throws {
    try await load { $0.load(URLRequest(url: URL(string: "va://page/index.html")!)) }
  }

  private func load(_ start: (WKWebView) -> Void) async throws {
    // the Mac: the render window, which is always on screen (RenderHost); otherwise the app's window
    if let window = RenderHost.window ?? UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first {
      web.frame.origin = CGPoint(x: -web.frame.width - 50, y: 0)
      window.addSubview(web)
    }
    try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
      loaded = c
      start(web)
    }
    for _ in 0..<200 {
      let ready = try? await web.evaluateJavaScript("Boolean(window.__renderReady && window.__player && window.__player.renderSeek)") as? Bool
      if ready == true { return }
      try await Task.sleep(for: .milliseconds(50))
    }
    throw RenderErrorText("The graphics never became ready")
  }

  nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    Task { @MainActor in loaded?.resume(); loaded = nil }
  }
  nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    Task { @MainActor in loaded?.resume(throwing: error); loaded = nil }
  }
  nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
    Task { @MainActor in loaded?.resume(throwing: error); loaded = nil }
  }

  /// Seeks the composition to t and returns the painted frame (transparent where there are no graphics).
  /// Waits for a VidAgent window to be on screen (up to `waitForForeground` seconds).
  func frame(at t: Double, waitForForeground: Double = 0, prepare: String = "", args: [String: Any] = [:]) async throws -> CGImage {
    let deadline = Date().addingTimeInterval(waitForForeground)
    while !Platform.canDrawGraphics {
      if removed { throw CancellationError() }      // its render stopped: don't keep waiting for the app
      if Date() > deadline { throw RenderErrorText(Platform.offScreenHint) }
      try await Task.sleep(for: .milliseconds(500))
    }
    var a = args; a["t"] = t
    _ = try await web.callAsyncJavaScript("""
      if (window.__motion) window.__motion.solo(null);   // a motion page whose view also captures sprites
      await window.__player.renderSeek(t);
      if (typeof window.seek === "function") await window.seek(t);
      \(prepare)
      await new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)));
      return true;
      """, arguments: a, contentWorld: .page)
    defer { if !prepare.isEmpty { web.evaluateJavaScript("window.__vaLayerRestore && window.__vaLayerRestore()", completionHandler: nil) } }
    return try await GraphicsCapture.image(web, scale: captureScale * 1, documentWidth: pixelSize.width)
  }

  func remove() { removed = true; web.removeFromSuperview() }
  private(set) var removed = false

  /// Installs the fingerprint helper (va-fingerprint.js). Returns "ok" or why this page can't be fingerprinted.
  func initFingerprints(source: String) async -> String {
    guard let url = Bundle.main.url(forResource: "va-fingerprint", withExtension: "js"), let js = try? String(contentsOf: url, encoding: .utf8) else { return "helper missing" }
    do {
      _ = try await web.evaluateJavaScript(js)
      return (try await web.callAsyncJavaScript("return window.__vaFingerprintInit(src);", arguments: ["src": source], contentWorld: .page) as? String) ?? "no result"
    } catch { return "helper failed: \(error.localizedDescription)" }
  }

  /// Layer plan per time (see __vaPlan in va-fingerprint.js).
  func plan(_ times: [Double]) async throws -> [[String: Any]] {
    (try await web.callAsyncJavaScript("return window.__vaPlan(times);", arguments: ["times": times], contentWorld: .page) as? [[String: Any]]) ?? []
  }

  func cameras() async throws -> [[Double]] {
    (try await web.callAsyncJavaScript("return window.__vaCams();", arguments: [:], contentWorld: .page) as? [[Double]]) ?? []
  }

  /// Captures one layer of the frame at t: "under", "cam" (with the reference transform) or "over".
  func layer(at t: Double, mode: String, cam: Int, ref: [String: Double], waitForForeground: Double) async throws -> CGImage {
    try await frame(at: t, waitForForeground: waitForForeground, prepare: "await window.__vaLayer(mode, cam, ref);", args: ["mode": mode, "cam": cam, "ref": ref])
  }

  func fingerprints(_ times: [Double]) async throws -> [String] {
    (try await web.callAsyncJavaScript("return window.__vaFingerprints(times);", arguments: ["times": times], contentWorld: .page) as? [String]) ?? []
  }
}

struct RenderErrorText: LocalizedError {
  var errorDescription: String?
  init(_ s: String) { errorDescription = s }
}

final class Box: @unchecked Sendable {
  private let lock = NSLock()
  private var v = 0.0
  var value: Double { lock.lock(); defer { lock.unlock() }; return v }
  func add(_ x: Double) { lock.lock(); v += x; lock.unlock() }
}

/// Serves a graphics page and everything it may reference, so the edit's HTML needs no files:
///   va://page/index.html          the page from the edit document (HyperFrames runtime injected first in <head>)
///   va://lib/<file>.js            a script bundled with the app (va://lib/hf-runtime.js is injected automatically)
///   va://font/SchibstedGrotesk.ttf     (and the caption fonts: Bangers.ttf, ArchivoBlack.ttf…, and the font library's WOFF2s)
///   va://frame/<clip>/<seconds>   a full-resolution SDR frame of a clip, orientation fixed (for freezes); a PNG photo as it is
final class VAScheme: NSObject, WKURLSchemeHandler {
  let html: String
  let renderer: Renderer
  private var cache: [String: Data] = [:]
  private var cacheOrder: [String] = []
  private static let maxCachedFrames = 48
  private let lock = NSLock()

  private var missed: String?

  init(html: String, renderer: Renderer) { self.html = html; self.renderer = renderer }

  /// The first font this page asked for and didn't get, so it drew a fallback (Schibsted Grotesk, or WebKit's own for a
  /// Google face), or nil. Pictures drawn once it's set stay out of the frame cache: they'd be saved under the real
  /// font's key, and a later render, with the font here, would reuse the wrong-font picture instead of drawing it.
  var missedFont: String? { lock.lock(); defer { lock.unlock() }; return missed }
  private func missing(_ font: String) {
    lock.lock(); let first = missed == nil; if first { missed = font }; lock.unlock()
    if first { FileHandle.standardError.write("[fonts] \(font) isn't here: drawn with a fallback, not kept in the frame cache\n".data(using: .utf8)!) }
  }

  func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
    guard let url = task.request.url, let host = url.host else { return fail(task, "bad url") }
    let parts = url.pathComponents.filter { $0 != "/" }
    switch host {
    case "page":
      var page = html
      if !page.contains("hf-runtime.js") && !page.contains("va://motion/motion-runtime.js") {   // the motion shell brings its own runtime
        let tag = "<script src=\"va://lib/hf-runtime.js\"></script>"
        if let r = page.range(of: "<head>", options: .caseInsensitive) { page.insert(contentsOf: "\n" + tag, at: r.upperBound) } else { page = tag + page }
      }
      respond(task, Data(page.utf8), "text/html; charset=utf-8")   // pages carry ✓, ✕, curly quotes
    case "lib":
      let name = parts.last ?? ""
      let (base, ext) = ((name as NSString).deletingPathExtension, (name as NSString).pathExtension)
      guard let f = Bundle.main.url(forResource: base, withExtension: ext), let d = try? Data(contentsOf: f) else { return fail(task, "no lib \(name)") }
      respond(task, d, "application/javascript")
    case "font":                         // SchibstedGrotesk.ttf, a caption font (Bangers.ttf…), a library font (GreatVibes-400.woff2), or a user-imported font (mine/…)
      let name = parts.last ?? ""
      let ext = (name as NSString).pathExtension.lowercased()
      let type = ext == "woff2" ? "font/woff2" : ext == "otf" ? "font/otf" : "font/ttf"
      if parts.first == "mine", parts.count == 2, ["ttf", "otf"].contains(ext), !name.contains(".."), !name.contains("/") {
        let local = MyFonts.folder.appendingPathComponent(name)
        if let d = try? Data(contentsOf: local) { return respond(task, d, type) }
        missing("mine/" + name)
        guard let f = Graphics.fontURL, let d = try? Data(contentsOf: f) else { return fail(task, "no font") }
        return respond(task, d, "font/ttf")
      }
      // the Google fonts downloaded on demand (FontDownloads): a family's faces for the motion runtime
      // (google/families/<id>.json) or a page (…/<id>.css), and a file by its SHA-256 (google/<sha>.woff2), fetched
      // now if it isn't here yet
      if parts.first == "google" {
        if parts.count == 3, parts[1] == "families" {
          let id = (name as NSString).deletingPathExtension, css = (name as NSString).pathExtension == "css"
          guard let d = css ? FontDownloads.catalog?.css(id) : FontDownloads.catalog?.shard(id) else { missing(name); return fail(task, "no font family \(name)") }
          return respond(task, d, css ? "text/css; charset=utf-8" : "application/json")
        }
        let sha = (name as NSString).deletingPathExtension
        if FontDownloads.has(sha), let d = try? Data(contentsOf: FontDownloads.file(sha)) { return respond(task, d, "font/woff2") }
        Task {
          let got = await FontDownloads.fetch(sha)
          await MainActor.run {
            guard let got, let d = try? Data(contentsOf: got) else { self.missing(name); return fail(task, "no font \(name)") }
            respond(task, d, "font/woff2")
          }
        }
        return
      }
      let file = name == "SchibstedGrotesk.ttf" ? Graphics.fontURL
        : Bundle.main.url(forResource: (name as NSString).deletingPathExtension, withExtension: (name as NSString).pathExtension)
          ?? MotionFiles.file("fonts/" + name)        // one the motion runtime ships with it
      if file == nil { missing(name) }
      guard let f = file ?? Graphics.fontURL, let d = try? Data(contentsOf: f) else { return fail(task, "no font") }
      respond(task, d, type)
    case "motion":                       // the motion runtime (MotionFiles): va://motion/motion-runtime.js
      let path = parts.joined(separator: "/")
      guard let f = MotionFiles.file(path), let d = try? Data(contentsOf: f) else { return fail(task, "no motion file \(path)") }
      let ext = (path as NSString).pathExtension.lowercased()
      respond(task, d, ext == "js" || ext == "mjs" ? "application/javascript" : ext == "html" ? "text/html; charset=utf-8" : ext == "json" ? "application/json" : "application/octet-stream")
    case "frame":
      guard parts.count >= 2, let t = Double((parts[1] as NSString).deletingPathExtension) else { return fail(task, "use va://frame/<clip>/<seconds>") }
      // a PNG photo (a collage piece cut out on a transparent ground) goes as it is: a JPEG would fill its transparency
      if let f = renderer.photoFile(parts[0]), f.pathExtension.lowercased() == "png", let d = try? Data(contentsOf: f) { return respond(task, d, "image/png") }
      let key = "\(parts[0])@\(t)"
      lock.lock(); let hit = cache[key]; lock.unlock()
      if let hit { return respond(task, hit, "image/jpeg") }
      Task {
        do {
          let img = try await renderer.stillFrame(clip: parts[0], t: t)
          let f = FileManager.default.temporaryDirectory.appendingPathComponent("vaframe-\(UUID().uuidString).jpg")
          defer { try? FileManager.default.removeItem(at: f) }
          try Frames.writeJPEG(img, to: f, quality: 0.92)
          let d = try Data(contentsOf: f)
          lock.lock()
          if cache[key] == nil {
            cacheOrder.append(key)
            while cacheOrder.count > Self.maxCachedFrames {
              let old = cacheOrder.removeFirst()
              cache.removeValue(forKey: old)
            }
          }
          cache[key] = d
          lock.unlock()
          await MainActor.run { respond(task, d, "image/jpeg") }
        } catch {
          await MainActor.run { fail(task, error.localizedDescription) }
        }
      }
    default:
      fail(task, "unknown va:// host \(host)")
    }
  }

  func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}

  private func respond(_ task: WKURLSchemeTask, _ data: Data, _ type: String) {
    let r = HTTPURLResponse(url: task.request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
                            headerFields: ["Content-Type": type, "Content-Length": "\(data.count)", "Access-Control-Allow-Origin": "*"])!
    task.didReceive(r); task.didReceive(data); task.didFinish()
  }
  private func fail(_ task: WKURLSchemeTask, _ why: String) {
    task.didFailWithError(NSError(domain: "VAScheme", code: 404, userInfo: [NSLocalizedDescriptionKey: why]))
  }
}

/// Captured graphics frames and sprites on disk, keyed by fingerprint or plan signature (+ capture size), so
/// re-renders skip pictures already drawn.
///
/// The format is the captured pixels themselves (premultiplied BGRA, the pixel buffer the renderer composites) with
/// LZ4 over them: graphics are mostly transparent, so a frame packs to a few hundred KB, and both ways are a memcpy
/// and LZ4, a few ms where HEIC took 50–100 ms per frame in software (Mac Catalyst) and was lossy, so a
/// re-render didn't match the first. Writes are one queue below the render's priority, never waited on: up to
/// 256 MB of pictures may wait, beyond that a picture simply isn't cached.
final class FrameCache: @unchecked Sendable {
  let dir: URL
  private let queue = DispatchQueue(label: "va.framecache", qos: .utility)
  private var pendingBytes = 0
  private let lock = NSLock()
  private(set) var written = 0, dropped = 0, bytesWritten = 0
  private(set) var writeSeconds = 0.0
  static let maxPendingBytes = 256 << 20

  /// A cached picture: its pixels and where its top-left sits in the capture (sprites); nil pixels: it paints nothing.
  struct Picture: @unchecked Sendable {
    let pixels: CVPixelBuffer?
    let x: Int, y: Int
  }

  init(width: Int, height: Int) {
    dir = AppFolders.caches.appendingPathComponent("hf-frames/\(width)x\(height)")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    prune()
  }
  private func url(_ key: String) -> URL { dir.appendingPathComponent(key + ".vaf") }

  func has(_ key: String) -> Bool { FileManager.default.fileExists(atPath: url(key).path) }

  private static let magic: UInt32 = 0x3146_4156       // "VAF1"
  private static let headerSize = 32                   // magic, w, h, x, y, packed bytes, stored bytes, flags

  func load(_ key: String) async -> Picture? {
    let u = url(key)
    return await Task.detached(priority: .userInitiated) { () -> Picture? in
      guard let d = try? Data(contentsOf: u, options: .alwaysMapped), d.count >= Self.headerSize else { return nil }
      return d.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Picture? in
        let h = raw.bindMemory(to: UInt32.self)
        guard h[0] == Self.magic else { return nil }
        let w = Int(h[1]), ht = Int(h[2]), x = Int(Int32(bitPattern: h[3])), y = Int(Int32(bitPattern: h[4]))
        let packed = Int(h[5]), stored = Int(h[6]), algo = h[7] & 1 == 1 ? COMPRESSION_LZ4 : h[7] & 2 == 2 ? COMPRESSION_LZFSE : nil
        guard w > 0, ht > 0 else { return Picture(pixels: nil, x: x, y: y) }
        guard packed == w * ht * 4, d.count >= Self.headerSize + stored, let pb = Self.makeBuffer(w, ht) else { return nil }
        let src = raw.baseAddress!.advanced(by: Self.headerSize).assumingMemoryBound(to: UInt8.self)
        let tmp = UnsafeMutablePointer<UInt8>.allocate(capacity: packed)
        defer { tmp.deallocate() }
        if let algo {
          guard compression_decode_buffer(tmp, packed, src, stored, nil, algo) == packed else { return nil }
        } else {
          guard stored == packed else { return nil }
          tmp.update(from: src, count: packed)
        }
        CVPixelBufferLockBaseAddress(pb, [])
        let base = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self), bpr = CVPixelBufferGetBytesPerRow(pb)
        for r in 0..<ht { (base + r * bpr).update(from: tmp + r * w * 4, count: w * 4) }
        CVPixelBufferUnlockBaseAddress(pb, [])
        return Picture(pixels: pb, x: x, y: y)
      }
    }.value
  }

  /// Queues a picture's write. `pixels` nil: it paints nothing (kept too, so a re-render needn't ask again).
  func save(_ key: String, _ pic: Picture) {
    #if DEBUG
    if UserDefaults.standard.bool(forKey: "noFrameCacheWrites") { return }   // -noFrameCacheWrites YES (benchmarks)
    #endif
    let bytes = pic.pixels.map { CVPixelBufferGetWidth($0) * CVPixelBufferGetHeight($0) * 4 } ?? 0
    lock.lock()
    if pendingBytes + bytes > Self.maxPendingBytes { dropped += 1; lock.unlock(); return }
    pendingBytes += bytes
    lock.unlock()
    let u = url(key)
    queue.async { [self] in
      let t0 = Date()
      let d = Self.encode(pic)
      let ok = (try? d.write(to: u, options: .atomic)) != nil
      lock.lock(); pendingBytes -= bytes; if ok { written += 1; bytesWritten += d.count }; writeSeconds += Date().timeIntervalSince(t0); lock.unlock()
    }
  }

  /// LZ4. LZFSE packs these pictures to 40 % of LZ4's size, but took 45 ms a picture where LZ4 takes 5 (a 60 s edit
  /// on the simulator: 40 s of encoding against 5), and even on the background queue that slowed the render 4×.
  /// UserDefaults frameCacheLZFSE picks it (benchmarks). Reads take either.
  private static var algorithm: (compression_algorithm, UInt32) {
    UserDefaults.standard.bool(forKey: "frameCacheLZFSE") ? (COMPRESSION_LZFSE, 2) : (COMPRESSION_LZ4, 1)
  }

  /// The cache's share of the disk: past `budget` bytes the pictures used least recently go, down to 3/4 of it.
  /// Once per size per launch, in the background.
  static let budget = 2_000_000_000
  private static var pruned = Set<String>()
  private static let pruneLock = NSLock()
  private func prune() {
    Self.pruneLock.lock()
    let first = Self.pruned.insert(dir.path).inserted
    Self.pruneLock.unlock()
    guard first else { return }
    let dir = self.dir
    DispatchQueue.global(qos: .background).async {
      let fm = FileManager.default, keys: [URLResourceKey] = [.fileSizeKey, .contentAccessDateKey, .contentModificationDateKey]
      let root = dir.deletingLastPathComponent()             // every capture size shares the budget
      var files: [(URL, Int, Date)] = []
      for case let u as URL in fm.enumerator(at: root, includingPropertiesForKeys: keys) ?? FileManager.DirectoryEnumerator() {
        if u.pathExtension == "heic" { try? fm.removeItem(at: u); continue }   // the earlier format: nothing reads it
        guard let v = try? u.resourceValues(forKeys: Set(keys)), let size = v.fileSize else { continue }
        files.append((u, size, v.contentAccessDate ?? v.contentModificationDate ?? .distantPast))
      }
      var total = files.reduce(0) { $0 + $1.1 }
      guard total > Self.budget else { return }
      for (u, size, _) in files.sorted(by: { $0.2 < $1.2 }) where total > Self.budget * 3 / 4 {
        try? fm.removeItem(at: u)
        total -= size
      }
    }
  }

  private static func encode(_ pic: Picture) -> Data {
    var header = [UInt32](repeating: 0, count: headerSize / 4)
    header[0] = magic
    header[3] = UInt32(bitPattern: Int32(pic.x)); header[4] = UInt32(bitPattern: Int32(pic.y))
    guard let pb = pic.pixels else { return header.withUnsafeBytes { Data($0) } }
    let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb), packed = w * h * 4
    let tmp = UnsafeMutablePointer<UInt8>.allocate(capacity: packed)
    defer { tmp.deallocate() }
    CVPixelBufferLockBaseAddress(pb, .readOnly)
    let base = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self), bpr = CVPixelBufferGetBytesPerRow(pb)
    for r in 0..<h { (tmp + r * w * 4).update(from: base + r * bpr, count: w * 4) }
    CVPixelBufferUnlockBaseAddress(pb, .readOnly)
    let cap = packed + packed / 255 + 64
    let dst = UnsafeMutablePointer<UInt8>.allocate(capacity: cap)
    defer { dst.deallocate() }
    let n = compression_encode_buffer(dst, cap, tmp, packed, nil, algorithm.0)
    header[1] = UInt32(w); header[2] = UInt32(h); header[5] = UInt32(packed)
    var out = Data(capacity: headerSize + (n > 0 ? n : packed))
    if n > 0 {
      header[6] = UInt32(n); header[7] = algorithm.1
      header.withUnsafeBytes { out.append(contentsOf: $0) }
      out.append(dst, count: n)
    } else {
      header[6] = UInt32(packed)
      header.withUnsafeBytes { out.append(contentsOf: $0) }
      out.append(tmp, count: packed)
    }
    return out
  }

  /// A BGRA pixel buffer on an IOSurface (the GPU reads it without a copy).
  static func makeBuffer(_ w: Int, _ h: Int) -> CVPixelBuffer? {
    var pb: CVPixelBuffer?
    CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pb)
    return pb
  }

  /// A snapshot's pixels in such a buffer (premultiplied, sRGB: what Renderer.surfaceImage makes).
  static func pixels(_ cg: CGImage) -> CVPixelBuffer? {
    guard let pb = makeBuffer(cg.width, cg.height) else { return nil }
    CVPixelBufferLockBaseAddress(pb, [])
    defer { CVPixelBufferUnlockBaseAddress(pb, []) }
    guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: cg.width, height: cg.height, bitsPerComponent: 8,
                              bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
    ctx.clear(CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
    return pb
  }

  /// A picture as the renderer composites it; a sprite placed at its spot in a capture `height` px tall (Core Image's
  /// origin is the bottom left). Empty when it paints nothing.
  /// Sprites come untagged (their sRGB values as they are): HFFramePump composites them in sRGB, as the page does, and
  /// only then tags the frame (Core Image's linear working space blends overlapping edges differently).
  static func image(_ pic: Picture, sprite: Bool, captureHeight height: Double) -> CIImage {
    guard let pb = pic.pixels else { return .empty() }
    guard sprite else { return CIImage(cvPixelBuffer: pb, options: [.colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!]) }
    let img = CIImage(cvPixelBuffer: pb, options: [.colorSpace: NSNull()])
    return img.transformed(by: CGAffineTransform(translationX: CGFloat(pic.x), y: CGFloat(height) - CGFloat(pic.y) - CGFloat(CVPixelBufferGetHeight(pb))))
  }

  /// Waits (up to `seconds`) for queued writes, so a following render can use them.
  func flush(seconds: Double = 30) async {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end { lock.lock(); let n = pendingBytes; lock.unlock(); if n == 0 { return }; try? await Task.sleep(for: .milliseconds(50)) }
  }

  var report: String {
    lock.lock(); defer { lock.unlock() }
    return "cache written \(written) (\(bytesWritten / 1024) KB, \(String(format: "%.2f", writeSeconds)) s on the write queue), dropped \(dropped)"
      + (Self.checking ? ", " + Self.checkReport([self]) : "")
  }

  // -frameCacheCheck YES (debug builds): every picture the cache serves is also drawn fresh and the two compared, so an
  // entry whose key missed a change (a stale frame) shows in the log and the render's report instead of in a video.
  // The fresh picture is served (and replaces the entry) when they differ. Off, it's one constant per cache hit.
  #if DEBUG
  static let checking = UserDefaults.standard.bool(forKey: "frameCacheCheck")
  #else
  static let checking = false
  #endif
  /// The largest channel difference (of 255) still a match; -frameCacheCheckTolerance n changes it.
  static var checkTolerance: Int {
    UserDefaults.standard.object(forKey: "frameCacheCheckTolerance") == nil ? 8 : UserDefaults.standard.integer(forKey: "frameCacheCheckTolerance")
  }
  private(set) var checkHits = 0, checkMismatches = 0

  /// How far two pictures are apart: `shape` false when their sizes or places differ (or one paints nothing).
  struct Difference: CustomStringConvertible {
    var shape = true
    var max = 0                      // the largest channel difference, of 255
    var mean = 0.0, mse = 0.0        // per channel
    var psnr: Double { mse == 0 ? .infinity : 10 * log10(255 * 255 / mse) }
    func mismatch(tolerance: Int) -> Bool { !shape || max > tolerance }
    var description: String {
      shape ? "max \(max)/255, mean \(String(format: "%.3f", mean)), PSNR \(String(format: "%.1f", psnr)) dB" : "size or place differs"
    }
  }

  static func difference(_ a: Picture, _ b: Picture) -> Difference {
    guard let pa = a.pixels, let pb = b.pixels else { return Difference(shape: a.pixels == nil && b.pixels == nil) }
    let w = CVPixelBufferGetWidth(pa), h = CVPixelBufferGetHeight(pa)
    guard a.x == b.x, a.y == b.y, w == CVPixelBufferGetWidth(pb), h == CVPixelBufferGetHeight(pb) else { return Difference(shape: false) }
    CVPixelBufferLockBaseAddress(pa, .readOnly); CVPixelBufferLockBaseAddress(pb, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(pa, .readOnly); CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
    let ba = CVPixelBufferGetBaseAddress(pa)!.assumingMemoryBound(to: UInt8.self), ra = CVPixelBufferGetBytesPerRow(pa)
    let bb = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self), rb = CVPixelBufferGetBytesPerRow(pb)
    var mx = 0, sum = 0, sq = 0
    for r in 0..<h {
      let p = ba + r * ra, q = bb + r * rb
      for i in 0..<(w * 4) { let d = abs(Int(p[i]) - Int(q[i])); mx = Swift.max(mx, d); sum += d; sq += d * d }
    }
    let n = Double(max(w * h * 4, 1))
    return Difference(max: mx, mean: Double(sum) / n, mse: Double(sq) / n)
  }

  /// -frameCacheCheck: the picture `cached` (loaded for `key`) against `fresh` (the same item drawn again now). Counts
  /// the hit; on a mismatch logs it with the key, item and time, rewrites the entry and returns the fresh picture.
  func check(_ key: String, cached: Picture, fresh: Picture, item: String, time: Double, keep: Bool = true) async -> Picture {
    let d = await Task.detached(priority: .userInitiated) { Self.difference(cached, fresh) }.value
    let bad = d.mismatch(tolerance: Self.checkTolerance)
    lock.lock(); checkHits += 1; if bad { checkMismatches += 1 }; lock.unlock()
    guard bad else { return cached }
    FileHandle.standardError.write("[frame cache check] mismatch: key \(key), item \(item), t \(String(format: "%.4f", time)) s: \(d)\n".data(using: .utf8)!)
    if keep { save(key, fresh) }       // not when the fresh one is in a fallback font
    return fresh
  }

  /// "frame cache check: N hits, M mismatches" across `caches` (a render's pumps and their companions).
  static func checkReport(_ caches: [FrameCache]) -> String {
    var hits = 0, bad = 0
    for c in caches { c.lock.lock(); hits += c.checkHits; bad += c.checkMismatches; c.lock.unlock() }
    return "frame cache check: \(hits) hits, \(bad) mismatches"
  }
}

/// Feeds the renderer HyperFrames frames as fast as the Mac allows:
///  - each frame is planned from fingerprints: a whole-frame key, or, while a camera (a freeze's push-in) is on
///    screen, three layer keys (under / camera content / over) plus the camera's transform;
///  - every distinct whole frame or layer is captured once (or loaded from the disk cache), by several web views
///    in parallel, ahead of the native video render;
///  - camera layers are moved natively, so a push-in costs one capture instead of one per frame;
///  - with motion blur (edit.motionBlur = n) the plan has n captures per frame, and each frame is their average;
///  - motion items (MotionPump) are planned per item instead: each distinct (item, signature) is one sprite, captured
///    alone and cut to what it paints, and a frame is its items' sprites composited in drawing order, moved and faded
///    natively while an item only moves.
@MainActor
final class HFFramePump {
  enum Kind: String { case whole = "W", under = "U", cam = "C", over = "O", sprite = "S" }
  struct Item {
    let id: String, kind: Kind, key: String?, time: Double, first: Int
    var last: Int
    var cam = -1
    var ref: [String: Double] = [:]          // cam: tx, ty, s (CSS px) and u0x, u0y (content px)
    var solo: String? = nil                  // sprite: the motion item drawn alone
  }
  /// One sprite of a frame: its pump item, and the move (composition px about the item's box centre `c`:
  /// [tx, ty, sx, sy, degrees]) and fade from it to this frame.
  struct Part { let id: String; let m: [Double]?; let c: [Double]?; let a: Double }
  enum Plan { case whole(String); case layered(under: String, cam: String, over: String?, m: [Double]); case sprites(key: String, [Part]) }

  let views: [HFOverlay]
  let fps: Double                               // captures per second: the frame rate × subframes
  let subframes: Int
  let cache: FrameCache
  let pause: Double
  let z: Double                                 // device px per CSS px in captures
  let capSize: CGSize                           // capture image size in px
  private(set) var plans: [Plan] = []
  private var items: [String: Item] = [:]
  private var order: [String] = []
  private var nextIdx = 0
  private var cursor = -1
  private var ready: [String: CIImage] = [:]
  private var inflight = Set<String>()
  private var urgent: [String] = []
  private var waiters: [String: [CheckedContinuation<CIImage, Error>]] = [:]
  private var failure: Error?
  private var stopped = false                   // removed: its capture workers end
  private var started = false
  private var mediaKey = ""                 // source identity for custom HTML whose layer dependencies are opaque
  private var alive = 0                         // running capture workers
  var stats = (frames: 0, items: 0, layeredFrames: 0, captured: 0, cacheHits: 0, views: 0, fingerprints: "", spritePixels: 0, painted: 0)
  /// Motion items whose sprites the app paints itself (NativeCaptions); one that turns out to need WebKit leaves.
  var native: Set<String> = []
  /// Captures by motion item (a sprite's item id; "whole" for whole frames): how many and their seconds.
  var capturesByItem: [String: (n: Int, seconds: Double)] = [:]
  static let lookahead = 24
  static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

  private init(views: [HFOverlay], fps: Double, subframes: Int, cache: FrameCache, pause: Double, z: Double, capSize: CGSize) {
    self.views = views; self.fps = fps; self.subframes = subframes; self.cache = cache; self.pause = pause; self.z = z; self.capSize = capSize
  }

  static func make(html: String, doc: EditDocument, media: [String: URL], views n: Int, captureScale: Double, pause: Double) async throws -> HFFramePump {
    let zoom = captureScale < 1 ? 1.0 : 1.25
    let scheme = VAScheme(html: html, renderer: Renderer(doc, media: media))
    let views = (0..<n).map { _ in HFOverlay(width: doc.format.width, height: doc.format.height, scheme: scheme, captureScale: captureScale, zoom: zoom) }
    try await withThrowingTaskGroup(of: Void.self) { g in for v in views { g.addTask { try await v.loadPage() } }; try await g.waitForAll() }
    let W = Double(doc.format.width), H = Double(doc.format.height), z = zoom * captureScale
    let cap = CGSize(width: (W * z).rounded(), height: (H * z).rounded())
    let n = min(max(doc.motionBlur ?? 1, 1), 8)
    let pump = HFFramePump(views: views, fps: Double(doc.format.fps * n), subframes: n, cache: FrameCache(width: Int(cap.width), height: Int(cap.height)), pause: pause, z: z, capSize: cap)
    let references = MediaFingerprint.graphicsReferences(html, available: Set(media.keys))
    if !references.isEmpty { pump.mediaKey = MediaFingerprint.combined(MediaFingerprint.fileKeys(media), ids: references) }
    pump.stats.views = n
    // every view needs the helper: layer captures (under / cam / over) run on all of them
    pump.stats.fingerprints = await views[0].initFingerprints(source: html)
    for v in views.dropFirst() { _ = await v.initFingerprints(source: html) }
    let count = Int((doc.duration * pump.fps).rounded(.up))
    pump.stats.frames = count
    let times = (0..<count).map { Double($0) / pump.fps }
    var raw: [[String: Any]] = []
    var cams: [[Double]] = []
    if pump.stats.fingerprints == "ok" {
      raw = (try? await views[0].plan(times)) ?? []
      cams = (try? await views[0].cameras()) ?? []
    }
    if raw.count != count { raw = (0..<count).map { ["k": "", "f": $0] } }

    func add(_ kind: Kind, _ key: String?, _ f: Int, cam: Int = -1) -> String {
      let id = kind.rawValue + (key ?? "f\(f)") + (cam >= 0 ? "@\(cam)" : "")
      if items[id] == nil { items[id] = Item(id: id, kind: kind, key: key, time: times[f], first: f, last: f, cam: cam); order.append(id) } else { items[id]!.last = f }
      return id
    }
    var items: [String: Item] { get { pump.items } set { pump.items = newValue } }
    var order: [String] { get { pump.order } set { pump.order = newValue } }
    var camFrames: [String: [(m: [Double], f: Int)]] = [:]
    for (f, p) in raw.enumerated() {
      if let u = p["u"] as? String, let c = p["c"] as? String, let cam = p["cam"] as? Int, let m = p["m"] as? [Double], m.count == 4, cam < cams.count {
        let o = (p["o"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let cid = add(.cam, c, f, cam: cam)
        camFrames[cid, default: []].append((m, f))
        pump.plans.append(.layered(under: add(.under, u, f), cam: cid, over: o.map { add(.over, $0, f) }, m: m))
        pump.stats.layeredFrames += 1
      } else {
        let k = (p["k"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        pump.plans.append(.whole(add(.whole, k, f)))
      }
    }
    // camera references: the content region seen across all frames sharing this camera content, placed at the top
    // left of the capture at the largest scale that fits (zoom 1.25 keeps a 25 % push-in at full detail)
    for (cid, fs) in camFrames {
      guard let cam = pump.items[cid]?.cam, cam < cams.count else { continue }
      let box = cams[cam]                        // [w, h, lx, ly]
      var ux0 = Double.infinity, uy0 = Double.infinity, ux1 = -Double.infinity, uy1 = -Double.infinity
      for (m, _) in fs {
        ux0 = min(ux0, -m[0] / m[2]); ux1 = max(ux1, (W - m[0]) / m[2])
        uy0 = min(uy0, -m[1] / m[3]); uy1 = max(uy1, (H - m[1]) / m[3])
      }
      ux0 = max(ux0, -64); uy0 = max(uy0, -64); ux1 = min(ux1, box[0] + 64); uy1 = min(uy1, box[1] + 64)
      let s = min(W / max(ux1 - ux0, 1), H / max(uy1 - uy0, 1))
      pump.items[cid]!.ref = ["tx": -box[2] - s * ux0, "ty": -box[3] - s * uy0, "s": s, "u0x": ux0, "u0y": uy0]
    }
    pump.stats.items = pump.items.count
    return pump
  }

  /// A pump over views already showing a motion page, planned from the runtime's per-item plan (MotionOverlay.plans)
  /// instead of fingerprints. With `sprites`, each distinct item signature is one sprite (and one disk-cache entry,
  /// across renders and re-cuts: the key has no timeline time in it); a frame with an item that blends with what's
  /// under it (not isolated), or every frame without `sprites`, is one whole capture keyed by its items' signatures.
  static func make(views: [HFOverlay], doc: EditDocument, z: Double, capSize: CGSize, pause: Double, label: String, sprites: Bool,
                   plan: ([Double]) async throws -> [[MotionOverlay.Entry]]?) async throws -> HFFramePump {
    let n = min(max(doc.motionBlur ?? 1, 1), 8)
    let pump = HFFramePump(views: views, fps: Double(doc.format.fps * n), subframes: n,
                           cache: FrameCache(width: Int(capSize.width), height: Int(capSize.height)), pause: pause, z: z, capSize: capSize)
    pump.stats.views = views.count
    pump.stats.fingerprints = label + (sprites ? " sprites" : " whole frames")
    let count = Int((doc.duration * pump.fps).rounded(.up))
    pump.stats.frames = count
    let times = (0..<count).map { Double($0) / pump.fps }
    let frames = try await plan(times)
    func add(_ id: String, _ kind: Kind, _ key: String?, _ time: Double, _ f: Int, solo: String? = nil) {
      if pump.items[id] == nil { pump.items[id] = Item(id: id, kind: kind, key: key, time: time, first: f, last: f, solo: solo); pump.order.append(id) }
      else { pump.items[id]!.last = f }
    }
    for f in 0..<count {
      guard let frames, frames.count == count else {          // no plan: every frame its own capture
        add("Wf\(f)", .whole, nil, times[f], f); pump.plans.append(.whole("Wf\(f)")); continue
      }
      let entries = frames[f], key = MotionOverlay.frameKey(entries)
      if !sprites || entries.contains(where: { !$0.isolated }) {
        let id = Kind.whole.rawValue + key
        add(id, .whole, key, times[f], f)
        pump.plans.append(.whole(id))
        continue
      }
      var parts: [Part] = []
      for e in entries where !e.hidden {
        if e.moved, let rest = e.rest, let at = e.at {          // the rest sprite, moved and faded natively
          let sk = MotionOverlay.spriteKey(rest), id = Kind.sprite.rawValue + sk
          add(id, .sprite, sk, at, f, solo: e.id)
          parts.append(Part(id: id, m: e.m, c: e.c, a: e.a))
          pump.stats.layeredFrames += 1
        } else {
          let sk = MotionOverlay.spriteKey(e.sig), id = Kind.sprite.rawValue + sk
          add(id, .sprite, sk, times[f], f, solo: e.id)
          parts.append(Part(id: id, m: nil, c: nil, a: 1))
        }
      }
      pump.plans.append(.sprites(key: key, parts))
    }
    pump.stats.items = pump.items.count
    return pump
  }

  /// The behind-the-person page's pump, when the page has one (HFPages): removed with this one.
  var companion: HFFramePump?
  /// Single Line captions' pump (MotionPump), laid on last with a difference blend: removed with this one.
  var difference: HFFramePump?
  /// Auto captions' pump when Arrange layers placed them behind an overlay, text, sticker or effect: removed with this
  /// one.
  var captions: HFFramePump?
  var captionsDifference: HFFramePump?
  /// Removes the views and ends the capture workers. A worker whose renderer stopped before the end of the plan (its
  /// chunks were done) would otherwise wait for frames that never come, keeping its web views alive.
  /// A render waiting on a frame gets a CancellationError (so a cancelled render can't hang, holding the render lock).
  /// Extra cleanup invoked when this pump is removed (e.g. a paired `GraphicClipsHost`).
  var onRemove: (() -> Void)?

  /// Lightweight cleanup holder when an edit has HTML `graphicClips` without a full-page `HFFramePump`.
  static func holder(onRemove: @escaping () -> Void) -> HFFramePump {
    let p = HFFramePump(views: [], fps: 30, subframes: 1, cache: FrameCache(width: 1, height: 1), pause: 0, z: 1, capSize: .zero)
    p.onRemove = onRemove
    return p
  }

  func remove() {
    stopped = true; views.forEach { $0.remove() }; companion?.remove(); difference?.remove(); captions?.remove(); captionsDifference?.remove()
    onRemove?(); onRemove = nil
    if failure == nil { failure = CancellationError() }
    for (_, cs) in waiters { cs.forEach { $0.resume(throwing: CancellationError()) } }
    waiters.removeAll()
  }

  /// Pumps capturing the same page for one chunked render, one per chunk worker. A view with nothing of its own pump's
  /// due captures a peer's next item instead, so a worker whose part of the video has more graphics gets the help of
  /// the others' views (a sprite or frame is the same whichever view draws it).
  static func share(_ pumps: [HFFramePump]) {
    for p in pumps { p.peers = pumps.filter { $0 !== p }.map { Weak(pump: $0) } }
  }
  private struct Weak { weak var pump: HFFramePump? }
  private var peers: [Weak] = []

  /// Graphics content key per frame for chunk keys (frames without a fingerprint get a key that never matches).
  /// With motion blur, a frame's key is its captures' keys together.
  func frameKeys(pageHash: String) -> [String] {
    let keys = captureKeys(pageHash: pageHash).map { key -> String in
      mediaKey.isEmpty ? key : key + "|media:" + mediaKey
    }
    guard subframes > 1 else { return keys }
    return stride(from: 0, to: keys.count, by: subframes).map { "B\(subframes)|" + keys[$0..<min($0 + subframes, keys.count)].joined(separator: "+") }
  }

  private func captureKeys(pageHash: String) -> [String] {
    plans.enumerated().map { f, p in
      switch p {
      case .whole(let id): return items[id]?.key ?? "nofp-\(pageHash)-\(f)"
      case .layered(let u, let c, let o, let m):
        return "L|\(u)|\(c)|\(o ?? "-")|" + m.map { String(format: "%.3f", $0) }.joined(separator: ",") + "|" + (items[c]?.ref.map { "\($0.key)=\(String(format: "%.3f", $0.value))" }.sorted().joined(separator: ",") ?? "")
      case .sprites(let key, let parts):         // the whole frame's key: the same pixels as its sprites composited
        return parts.contains { items[$0.id]?.solo.map(native.contains) ?? false } ? key + "|" + NativeCaptions.version : key
      }
    }
  }

  private func startWorkers() {
    started = true
    for v in views { alive += 1; Task { await self.work(v); self.alive -= 1 } }
  }

  private func get(_ id: String) async throws -> CIImage {
    if let img = ready[id] { return img }
    if let failure { throw failure }              // removed, or a capture failed: no worker would answer
    if !inflight.contains(id) && !urgent.contains(id) { urgent.append(id) }
    if alive == 0 { startWorkers() }              // workers finish when the plan runs out; a later request restarts them
    return try await withCheckedThrowingContinuation { c in waiters[id, default: []].append(c) }
  }

  /// Sequential renders: the graphics frame at timeline time t (capture-sized; the renderer scales it). With motion
  /// blur, the average of the frame's captures, spread evenly across its time (like rendering at n× the frame rate
  /// and blending; summed in linear light).
  func frame(at t: Double) async throws -> CIImage {
    guard subframes > 1 else { return try await image(at: t) }
    var parts: [CIImage] = []
    for i in 0..<subframes { parts.append(try await image(at: t + Double(i) / fps)) }
    return Self.average(parts)
  }

  /// Random access (render_preview), blurred the same way.
  func stillFrame(at t: Double) async throws -> CIImage {
    guard subframes > 1 else { return try await still(at: t) }
    var parts: [CIImage] = []
    for i in 0..<subframes { parts.append(try await still(at: t + Double(i) / fps)) }
    return Self.average(parts)
  }

  static func average(_ parts: [CIImage]) -> CIImage {
    // Core Image's color matrix works on unpremultiplied color, so scaling alpha alone scales the whole pixel
    let k = 1 / CGFloat(parts.count)
    let scaled = parts.map { $0.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: k)]) }
    return scaled.dropFirst().reduce(scaled[0]) { $1.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: $0]) }
  }

  /// One capture (a subframe when there's motion blur).
  private func image(at t: Double) async throws -> CIImage {
    if let failure { throw failure }
    let f = max(0, min(plans.count - 1, Int((t * fps).rounded())))
    if !started { startWorkers() }
    cursor = max(cursor, f)
    for (id, _) in ready where (items[id]?.last ?? 0) < f { ready[id] = nil }
    switch plans[f] {
    case .whole(let id):
      return try await get(id)
    case .layered(let u, let c, let o, let m):
      let under = try await get(u), cam = try await get(c)
      var over: CIImage? = nil
      if let o { over = try await get(o) }
      guard let ref = items[c]?.ref, let s = ref["s"], let u0x = ref["u0x"], let u0y = ref["u0y"] else { return under }
      // cam pixel Q -> capture pixel: (sx/s)·Q + z·(e + s_frame·u0); flipped for Core Image's bottom-left origin
      let ax = m[2] / s, ay = m[3] / s
      let bx = z * (m[0] + m[2] * u0x), by = z * (m[1] + m[3] * u0y)
      let Hc = capSize.height, hc = cam.extent.height
      let moved = cam.transformed(by: CGAffineTransform(a: ax, b: 0, c: 0, d: ay, tx: bx, ty: Hc - ay * hc - by))
      var img = moved.composited(over: under)
      if let over { img = over.composited(over: img) }
      return img.cropped(to: CGRect(origin: .zero, size: capSize))
    case .sprites(_, let parts):
      // every sprite asked for first, so the workers fetch them together
      for p in parts where ready[p.id] == nil && !inflight.contains(p.id) && !urgent.contains(p.id) { urgent.append(p.id) }
      let frame = CGRect(origin: .zero, size: capSize)
      var img = CIImage(color: .clear).cropped(to: frame)       // the renderer scales by the overlay's width
      for p in parts {
        var s = try await get(p.id)
        if s.extent.isEmpty { continue }
        if let m = p.m, let c = p.c, m.count == 5, c.count == 2 { s = moved(s, m: m, c: c) }
        if p.a < 0.9999 { s = s.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(p.a))]) }
        img = s.composited(over: img)
      }
      // composited (and moved, and faded) on sRGB values like the page; now the sRGB picture it is
      return (img.matchedToWorkingSpace(from: Self.sRGB) ?? img).cropped(to: frame)
    }
  }

  /// A sprite moved by a plan's transform-only motion: m = [tx, ty, sx, sy, degrees] in composition px about the item's
  /// box centre c, i.e. P' = c + t + R·S·(P − c), done in capture px (z per composition px) with Core Image's y up.
  private func moved(_ s: CIImage, m: [Double], c: [Double]) -> CIImage {
    if m[0] == 0 && m[1] == 0 && m[2] == 1 && m[3] == 1 && m[4] == 0 { return s }
    let cx = z * c[0], cy = Double(capSize.height) - z * c[1]
    let t = CGAffineTransform(translationX: -cx, y: -cy)
      .concatenating(CGAffineTransform(scaleX: m[2], y: m[3]))
      .concatenating(CGAffineTransform(rotationAngle: -m[4] * .pi / 180))
      .concatenating(CGAffineTransform(translationX: cx + z * m[0], y: cy - z * m[1]))
    return s.transformed(by: t)
  }

  private func nextItem() -> String? {
    while let id = urgent.first {
      urgent.removeFirst()
      if ready[id] == nil && !inflight.contains(id) { return id }
    }
    while nextIdx < order.count {
      let it = items[order[nextIdx]]!
      if it.last < cursor || ready[it.id] != nil || inflight.contains(it.id) { nextIdx += 1; continue }
      if it.first > cursor + Self.lookahead { return nil }
      nextIdx += 1
      return it.id
    }
    return nil
  }

  private func work(_ v: HFOverlay) async {
    while failure == nil && !stopped {
      if let id = nextItem() { await capture(id, on: v); continue }
      if let (peer, id) = peerItem() { await peer.capture(id, on: v); continue }
      if nextIdx >= order.count && urgent.isEmpty { try? await Task.sleep(for: .milliseconds(20)); if nextIdx >= order.count && urgent.isEmpty && waiters.isEmpty && !peersBusy { return } }
      try? await Task.sleep(for: .milliseconds(4))
    }
  }

  /// A peer's next due item (`share`), for a view of this pump that has nothing of its own to capture.
  private func peerItem() -> (HFFramePump, String)? {
    for w in peers {
      guard let p = w.pump, p.failure == nil, !p.stopped, p.started, let id = p.nextItem() else { continue }
      return (p, id)
    }
    return nil
  }

  /// A peer still has items to capture (so this pump's views stay to help).
  private var peersBusy: Bool {
    peers.contains { w in w.pump.map { $0.failure == nil && !$0.stopped && $0.started && ($0.nextIdx < $0.order.count || !$0.urgent.isEmpty) } ?? false }
  }

  /// Captures (or loads from the disk cache) one of this pump's items on view `v`, which may be a peer's.
  private func capture(_ id: String, on v: HFOverlay) async {
    let it = items[id]!
    inflight.insert(id)
    do {
      let painted = it.kind == .sprite && it.solo.map(native.contains) == true
      let cacheKey = it.key.map { k in it.kind.rawValue + k + (mediaKey.isEmpty ? "" : "|media:" + mediaKey) + (it.kind == .cam ? "-" + ["s", "u0x", "u0y"].map { String(format: "%.3f", it.ref[$0] ?? 0) }.joined(separator: ",") : "")
        + (painted ? "|" + NativeCaptions.version : "") }
      var pic: FrameCache.Picture? = nil
      if let ck = cacheKey { pic = await cache.load(ck); if pic != nil { stats.cacheHits += 1 } }
      if FrameCache.checking, let ck = cacheKey, let cached = pic {   // -frameCacheCheck: the hit drawn again to compare
        let fresh = try await draw(it, painted: painted, on: v)
        pic = await cache.check(ck, cached: cached, fresh: fresh, item: it.solo ?? id, time: it.time, keep: v.missedFont == nil)
      }
      if pic == nil {
        let got = try await draw(it, painted: painted, on: v)
        if let ck = cacheKey, v.missedFont == nil { cache.save(ck, got) }   // a fallback font's picture isn't kept
        pic = got
      }
      let img = FrameCache.image(pic!, sprite: it.kind == .sprite, captureHeight: Double(capSize.height))
      inflight.remove(id)
      ready[id] = img
      for c in waiters.removeValue(forKey: id) ?? [] { c.resume(returning: img) }
    } catch {
      failure = error
      for (_, cs) in waiters { cs.forEach { $0.resume(throwing: error) } }
      waiters.removeAll()
    }
  }

  /// Draws one item on view `v` (a capture, or the caption painter's picture). -frameCacheCheck's second drawings of
  /// cache hits count in the stats too.
  private func draw(_ it: Item, painted: Bool, on v: HFOverlay) async throws -> FrameCache.Picture {
    var cg: CGImage? = nil, x = 0, y = 0, byPainter = false
    let began = Date()
    switch it.kind {
    case .whole: cg = try await v.frame(at: it.time, waitForForeground: pause)
    case .under: cg = try await v.layer(at: it.time, mode: "under", cam: camOf(it.id), ref: [:], waitForForeground: pause)
    case .over: cg = try await v.layer(at: it.time, mode: "over", cam: camOf(it.id), ref: [:], waitForForeground: pause)
    case .cam: cg = try await v.layer(at: it.time, mode: "cam", cam: it.cam, ref: ["tx": it.ref["tx"] ?? 0, "ty": it.ref["ty"] ?? 0, "s": it.ref["s"] ?? 1], waitForForeground: pause)
    case .sprite:
      if painted, let solo = it.solo {
        switch try await NativeCaptions.sprite(on: v, at: it.time, id: solo, waitForForeground: pause) {
        case .painted(let img, let px, let py): cg = img; x = px; y = py; byPainter = true
        case .nothing: byPainter = true
        case .unsupported(let why):           // WebKit draws this item from now on
          native.remove(solo)
          FileHandle.standardError.write("[native captions] \(solo): \(why); captured from WebKit\n".data(using: .utf8)!)
        }
      }
      if !byPainter, let s = try await v.sprite(at: it.time, id: it.solo ?? "", waitForForeground: pause) { cg = s.image; x = s.x; y = s.y; stats.spritePixels += s.image.width * s.image.height }
    }
    if byPainter { stats.painted += 1 } else { stats.captured += 1 }
    let who = (it.solo ?? "whole") + (byPainter ? " painted" : ""), took = Date().timeIntervalSince(began)
    capturesByItem[who, default: (0, 0)].n += 1; capturesByItem[who]!.seconds += took
    let got = await Task.detached(priority: .userInitiated) { [cg] in FrameCache.Picture(pixels: cg.flatMap(FrameCache.pixels), x: x, y: y) }.value
    if cg != nil && got.pixels == nil { throw RenderErrorText("couldn't read a graphics capture") }
    return got
  }

  /// This pump's disk caches: its own and its companion's (-frameCacheCheck's report).
  var caches: [FrameCache] { [cache] + (companion?.caches ?? []) + (difference?.caches ?? []) }

  /// under/over layers belong to the camera of the frame that first used them
  private func camOf(_ id: String) -> Int {
    let f = items[id]?.first ?? 0
    if case .layered(_, let c, _, _) = plans[f] { return items[c]?.cam ?? 0 }
    return 0
  }

  /// Random access (render_preview): plan, cache, else capture on the first view.
  private func still(at t: Double) async throws -> CIImage {
    if !started { startWorkers() }
    let f = max(0, min(plans.count - 1, Int((t * fps).rounded())))
    cursor = f
    return try await image(at: t)
  }
}

/// A page with graphics marked "behind" (class va-behind: text behind the person) is captured twice: the page
/// without them (in front of everything) and only them (drawn under the person cut out of the picture).
enum HFPages {
  static func split(_ html: String) -> (front: String, behind: String?) {
    guard html.contains("va-behind") else { return (html, nil) }
    func inject(_ css: String) -> String {
      html.replacingOccurrences(of: "</head>", with: "<style>\(css)</style></head>", options: [], range: html.range(of: "</head>"))
    }
    return (inject(".va-behind { visibility: hidden !important; }"),
            inject("[data-composition-id=\"main\"] > :not(.va-behind) { visibility: hidden !important; }"))
  }
}

/// Builds the renderer for an edit: native layers always; the HyperFrames page on top when the edit has one and
/// VidAgent is on screen. Full renders use 3 parallel web views at full size; previews one view at half size.
@MainActor
enum EditRendering {
  /// `requireGraphics`: throw instead of falling back to native-only when the app isn't on screen.
  /// `pause`: once started with graphics, how long a frame may wait for the app to come back to the foreground.
  /// `preview`: single stills, random access; their graphics drawn at `previewScale`.
  static func renderer(_ doc: EditDocument, media: [String: URL], requireGraphics: Bool = false, pause: Double = 0,
                       preview: Bool = false, previewScale: Double = 0.5) async throws -> (Renderer, HFFramePump?) {
    let media = await VideoCover.withStickers(doc, media)
    let motion = try MotionPump.useForRendering(doc, requireGraphics: requireGraphics)
    let hasHTMLGraphics = doc.graphicClips.contains { $0.valid && $0.disabled != true && $0.isHTML }
    let r = Renderer(doc, media: media)
    guard motion || doc.graphics != nil || hasHTMLGraphics else { return (r, nil) }
    if !Platform.canDrawGraphics {
      if requireGraphics { throw RenderErrorText("This edit has graphics. " + Platform.offScreenHint) }
      return (r, nil)
    }
    var graphicHost: GraphicClipsHost? = nil
    if hasHTMLGraphics {
      let host = GraphicClipsHost(doc: doc, media: media, captureScale: preview ? previewScale : 1, pause: pause)
      graphicHost = host
      r.graphicClipFrame = { idx, localT in try await host.frame(index: idx, localTime: localT) }
    }
    // motion items when this build's runtime draws them (MotionPump); otherwise the legacy page
    if motion {
      let pump = try await MotionPump.make(doc: doc, media: media, views: preview ? 1 : MotionPump.workers(), captureScale: preview ? previewScale : 1, pause: pause)
      r.overlay = preview ? { t in try await pump.stillFrame(at: t) } : { t in try await pump.frame(at: t) }
      if let b = pump.companion { r.overlayBehind = preview ? { t in try await b.stillFrame(at: t) } : { t in try await b.frame(at: t) } }
      if let d = pump.difference { r.overlayDifference = preview ? { t in try await d.stillFrame(at: t) } : { t in try await d.frame(at: t) } }
      if let c = pump.captions { r.captionsOverlay = preview ? { t in try await c.stillFrame(at: t) } : { t in try await c.frame(at: t) } }
      if let cd = pump.captionsDifference { r.captionsDifference = preview ? { t in try await cd.stillFrame(at: t) } : { t in try await cd.frame(at: t) } }
      if let host = graphicHost { pump.onRemove = { host.remove() } }
      return (r, pump)
    }
    if let page = doc.graphics?.html {
      let pages = HFPages.split(page)
      let pump = try await HFFramePump.make(html: pages.front, doc: doc, media: media, views: preview ? 1 : 4, captureScale: preview ? previewScale : 1, pause: pause)
      r.overlay = preview ? { t in try await pump.stillFrame(at: t) } : { t in try await pump.frame(at: t) }
      if let behind = pages.behind {
        let b = try await HFFramePump.make(html: behind, doc: doc, media: media, views: 1, captureScale: preview ? previewScale : 1, pause: pause)
        r.overlayBehind = preview ? { t in try await b.stillFrame(at: t) } : { t in try await b.frame(at: t) }
        pump.companion = b
      }
      if let host = graphicHost { pump.onRemove = { host.remove() } }
      return (r, pump)
    }
    if let host = graphicHost {
      return (r, HFFramePump.holder { host.remove() })
    }
    return (r, nil)
  }
}
