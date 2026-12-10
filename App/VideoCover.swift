// The video's cover outside the cover editor (VideoAgentCore's Cover): the picture drawn of it, kept in the video's
// folder (video-cover.jpg) with what it was drawn from (video-cover.json: the cover's fingerprint, and VidAgent's
// default cover until the person saves one); the default (the sharpest face in the opening, as best_frame picks one,
// with what's said first, Cover.hook); and saving one: into the edit at once (no new cut, no render), so the timeline
// editor's Discard can't take it back. A new video opened straight in the timeline has no edit yet: its cover waits in
// video-cover.json and goes into the first edit written here.
import UIKit
import AVFoundation
import CryptoKit
import ImageIO
import VideoAgentCore

enum VideoCover {
  static func pictureURL(_ dir: URL) -> URL { dir.appendingPathComponent("video-cover.jpg") }
  private static func stateURL(_ dir: URL) -> URL { dir.appendingPathComponent("video-cover.json") }

  /// What the picture was drawn from (the cover and the frames, `drawn(_:frames:)`), VidAgent's default cover with the
  /// cut it was made for, a cover saved before the video had an edit, and the cover editor's changes kept by its Leave
  /// (until Save).
  struct State: Codable, Equatable {
    var drawn: String?
    var auto: Cover?
    var autoFor: String?
    var pending: Cover?
    var draft: Cover?
    /// The video's saved cover the draft was made on (its fingerprint; nil: none saved then).
    var draftOn: String?
    /// The `"WxH"` edit shape the custom cover was authored at, preventing double-reshape on save.
    var authoredShape: String?
  }

  static func state(_ dir: URL) -> State {
    (try? Data(contentsOf: stateURL(dir))).flatMap { try? JSONDecoder().decode(State.self, from: $0) } ?? State()
  }

  /// The picture, when one has been drawn.
  static func picture(_ dir: URL) -> URL? {
    let u = pictureURL(dir)
    return FileManager.default.fileExists(atPath: u.path) ? u : nil
  }

  /// The video's cover (the person's, or an AI's) in its folder's edit, or the one waiting for its first edit; nil
  /// without one.
  static func saved(in dir: URL) -> Cover? {
    let edit = (try? Data(contentsOf: dir.appendingPathComponent("edit.json"))).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    return Cover(json: edit?["cover"]) ?? (edit == nil ? state(dir).pending : nil)
  }

  private static func setState(_ s: State, _ dir: URL) {
    if let d = try? JSONEncoder().encode(s) { try? d.write(to: stateURL(dir), options: .atomic) }
  }

  /// A video's first edit, about to be written here, with the cover saved before it (`clearPending` once it's written).
  static func withPending(_ edit: [String: Any], dir: URL) -> [String: Any] {
    guard let pending = state(dir).pending, edit["cover"] == nil else { return edit }
    var out = edit
    out["cover"] = pending.json
    return out
  }

  /// The edit's written (with the cover in it): nothing waits any more.
  static func clearPending(_ dir: URL) {
    var s = state(dir)
    guard s.pending != nil else { return }
    s.pending = nil
    setState(s, dir)
  }

  /// The cover put in edit.json as it is (nil takes it out), the rest left alone: the cut doesn't change, so nothing
  /// renders (the render leaves the cover out of what it's made from). No edit yet: it waits for the first one.
  @MainActor static func write(_ cover: Cover?, into store: ProjectStore) throws {
    guard let d = try? Data(contentsOf: store.editURL) else {
      var s = state(store.dir)
      s.pending = cover
      try JSONEncoder().encode(s).write(to: stateURL(store.dir), options: .atomic)
      return
    }
    guard var edit = try JSONSerialization.jsonObject(with: d) as? [String: Any] else { throw CocoaError(.fileReadCorruptFile) }
    edit["cover"] = cover?.json
    let data = try JSONSerialization.data(withJSONObject: edit, options: [.sortedKeys])
    guard data != d else { return }
    try data.write(to: store.editURL, options: .atomic)
  }

  /// The cover editor's changes kept by its Leave, made on the video's saved cover `on`, for it to open on next time
  /// (nil: none, after Save).
  static func keepDraft(_ cover: Cover?, on saved: Cover? = nil, dir: URL) {
    var s = state(dir)
    s.draft = cover
    s.draftOn = cover == nil ? nil : saved?.fingerprint
    setState(s, dir)
  }

  /// The draft Leave kept, while the video's cover is still the one it was made on: a cover saved since (here or by
  /// the AI) wins over it.
  static func draft(over saved: Cover?, dir: URL) -> Cover? {
    let s = state(dir)
    guard let d = s.draft, s.draftOn == saved?.fingerprint else { return nil }
    return d
  }

  /// What a picture is of: the cover, and what the cut's frames look like (`frames(of:swaps:)`), so a picture from a
  /// frame since cropped or graded is drawn again.
  static func drawn(_ cover: Cover, frames: String) -> String { cover.fingerprint + "|" + frames }

  /// What the frames of an edit look like: the video's shape (its format), its pieces (their crops, turns, grades, Video
  /// quality, Remove BG), the edit's grade, the clips' turns and backgrounds, the copies clips play as, and the Remove BG
  /// masks made so far (`masks`: one entry per file, so one finishing changes it).
  static func frames(of edit: [String: Any], swaps: [String: String], masks: [String] = []) -> String {
    let looks: [String: Any] = ["format": edit["format"] ?? NSNull(), "pieces": edit["pieces"] ?? [], "grade": edit["grade"] ?? NSNull(),
                                "clips": edit["clips"] ?? [:], "clipBackgrounds": edit["clipBackgrounds"] ?? [:], "swaps": swaps,
                                "masks": masks]
    let d = (try? JSONSerialization.data(withJSONObject: looks, options: [.sortedKeys])) ?? Data()
    return SHA256.hash(data: d).prefix(10).map { String(format: "%02x", $0) }.joined()
  }

  /// The picture kept, with what it's of (`drawn`), and while it's VidAgent's default, the default with the cut it's for.
  static func keep(_ picture: CGImage, drawn: String, auto: Cover? = nil, autoFor: String? = nil, dir: URL) {
    guard let jpeg = UIImage(cgImage: picture).jpegData(compressionQuality: 0.88) else { return }
    try? jpeg.write(to: pictureURL(dir), options: .atomic)
    var s = state(dir)
    s.drawn = drawn
    if let auto { s.auto = auto; s.autoFor = autoFor }
    setState(s, dir)
  }

  /// The person saved a cover: in the edit now (throws when it can't be written: nothing else changes then), and its
  /// picture kept.
  @MainActor static func save(_ cover: Cover, picture: CGImage, drawn: String, store: ProjectStore, authoredShape: String? = nil) throws {
    try write(cover, into: store)
    keep(picture, drawn: drawn, dir: store.dir)
    if let authoredShape {
      var s = state(store.dir)
      s.authoredShape = authoredShape
      setState(s, store.dir)
    }
    NotificationCenter.default.post(name: .projectsChanged, object: nil)
  }

  /// Resets the project's custom cover back to VidAgent's automatic cover.
  @MainActor static func resetToAuto(store: ProjectStore) throws {
    try write(nil, into: store)
    var s = state(store.dir)
    s.drawn = nil
    s.draft = nil
    s.draftOn = nil
    s.authoredShape = nil
    setState(s, store.dir)
    NotificationCenter.default.post(name: .projectsChanged, object: nil)
  }

  /// The picture drawn again where it's out of date: the cover changed by an AI, or VidAgent's default is for an older
  /// cut. After a render (a new cut) and before an export, so the video's picture everywhere is its cover even if the
  /// editor is never opened.
  @MainActor static func refresh(_ store: ProjectStore) async {
    guard store.hasEdit else { return }
    let before = modified(pictureURL(store.dir))
    await TimelineEditorModel(store: store).loadCover()
    if modified(pictureURL(store.dir)) != before { NotificationCenter.default.post(name: .projectsChanged, object: nil) }
  }

  /// When a file last changed (distantPast when it isn't there).
  static func modified(_ url: URL) -> Date {
    (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
  }

  /// The picture small, for the lists and cards (made off the main thread).
  static func small(_ url: URL, side: Int = 640) async -> UIImage? {
    await Task.detached(priority: .utility) { downsampled(url, side: side) }.value
  }

  private static func downsampled(_ url: URL, side: Int) -> UIImage? {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
          ] as CFDictionary) else { return nil }
    return UIImage(cgImage: cg)
  }

  /// A photo's or sticker's picture, at most `side` pixels: a photo from the video's media (its background off with
  /// Remove BG), a sticker from its address (downloaded once and kept, stickerFile); nil when it can't be had.
  static func layerPicture(_ l: Cover.Layer, media: [String: URL], side: Int) async -> CGImage? {
    guard let image = l.image else { return nil }
    let file: URL?
    switch l.kind {
    case .photo: file = media[image]
    case .sticker: file = await stickerFile(image)
    case .text, .shape: file = nil                         // (drawn, no picture: CoverPainter)
    }
    guard let file else { return nil }
    let cut = l.cutout == true
    return await Task.detached(priority: .userInitiated) { () -> CGImage? in
      guard let pic = CoverPhoto.picture(file, side: side) else { return nil }
      return cut ? (CoverPhoto.cutout(pic) ?? pic) : pic
    }.value
  }

  /// Where a sticker's download is kept on this Mac.
  private static func stickerDestination(_ url: URL, address: String) -> URL {
    let name = SHA256.hash(data: Data(address.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    return stickerFolder.appendingPathComponent(name + "." + (url.pathExtension.isEmpty ? "img" : url.pathExtension))
  }
  /// Whether a sticker at this address (https) has been downloaded.
  static func stickerKept(_ address: String) -> Bool {
    guard let url = URL(string: address) else { return false }
    return FileManager.default.fileExists(atPath: stickerDestination(url, address: address).path)
  }

  /// `media` with each sticker on the video added, fetched first, for anything that renders the edit.
  static func withStickers(_ doc: EditDocument, _ media: [String: URL]) async -> [String: URL] {
    var out = media
    for o in doc.overlays where o.image.hasPrefix("https") && out["overlay:" + o.image] == nil {
      if let file = await stickerFile(o.image) { out["overlay:" + o.image] = file }
    }
    return out
  }

  /// Returns true only for public `https://` sticker URLs (never `file://`, `http://`, localhost, or private IP literals).
  private static func isSafeStickerURL(_ url: URL) -> Bool {
    guard url.scheme?.lowercased() == "https",
          let rawHost = url.host?.lowercased(), !rawHost.isEmpty else { return false }
    let host = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
    if host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local") || host.hasSuffix(".internal") { return false }
    if host == "::1" || host.hasPrefix("fe80:") || host.hasPrefix("fc") || host.hasPrefix("fd") { return false }
    let octets = host.split(separator: ".").compactMap { Int($0) }
    if octets.count == 4 {
      let (a, b) = (octets[0], octets[1])
      if a == 10 || a == 127 || a == 0 || (a == 169 && b == 254) || (a == 172 && (16...31).contains(b)) || (a == 192 && b == 168) || (a == 100 && (64...127).contains(b)) {
        return false
      }
    }
    return true
  }

  /// A sticker's picture on this Mac: strictly public `https://` downloaded once into the caches (no `file://`, no redirects, <= 20 MB).
  static func stickerFile(_ address: String) async -> URL? {
    guard let url = URL(string: address), isSafeStickerURL(url) else { return nil }
    let dest = stickerDestination(url, address: address)
    if FileManager.default.fileExists(atPath: dest.path) { return dest }
    do {
      var req = URLRequest(url: url, timeoutInterval: 30)
      req.httpMethod = "GET"
      let (bytes, resp) = try await stickerSession.bytes(for: req)
      guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
      let maxBytes = 20 * 1024 * 1024
      if http.expectedContentLength > Int64(maxBytes) { return nil }
      var data = Data()
      if http.expectedContentLength > 0 { data.reserveCapacity(Int(http.expectedContentLength)) }
      for try await byte in bytes {
        data.append(byte)
        if data.count > maxBytes { return nil }
      }
      guard !data.isEmpty else { return nil }
      try data.write(to: dest, options: .atomic)
      return dest
    } catch {
      return nil
    }
  }

  /// Fetches stickers without following redirects, so a checked address can't lead to one that isn't.
  private static let stickerSession = URLSession(configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)
  private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
  }

  /// Where downloaded stickers are kept (the caches: the system may clear it, and they're fetched again).
  static let stickerFolder: URL = {
    let dir = AppFolders.caches.appendingPathComponent("cover-stickers")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }()

  /// A cut, for knowing whether a default cover was made for it.
  static func key(_ cut: TimelineCut) -> String {
    Cover(time: cut.duration, layers: cut.pieces.map { Cover.Layer(id: "\($0.clip)@\($0.a)-\($0.b)x\($0.speed)\($0.curve.map { "~\($0.points)\($0.timing ?? "")" } ?? "")", kind: .text, size: 1) }).fingerprint
  }

  /// VidAgent's default cover for a cut: the frame with the clearest face (else the sharpest) in its first ten seconds,
  /// found as the AI's best_frame finds one (BestFrame), and what's said first over it (Cover.hook), in the upper
  /// middle, clear of the apps' buttons and inside the square they show on a profile.
  @MainActor static func makeDefault(cut: TimelineCut, store: ProjectStore) async -> Cover {
    let starts = cut.starts
    var best: (t: Double, score: Double)?
    var looked = 0
    for (i, p) in cut.pieces.enumerated() where starts.indices.contains(i) && starts[i] < 10 && !p.photo && looked < 4 {
      guard let file = store.media[p.clip] else { continue }
      looked += 1
      // the footage it shows in the video's first 10 s (a reversed clip's: from its end back)
      let reach = p.source(at: min(p.length, 10 - starts[i]))
      let (lo, hi) = p.reversed ? (max(p.a, reach), p.b) : (p.a, min(p.b, reach))
      let turn = store.analysis(for: p.clip)?.orientation?.suggestedExtraRotation ?? 0
      guard hi > lo, let f = await BestFrame.find(AVURLAsset(url: file), a: lo, b: hi, goal: .face, extraRotation: turn) else { continue }
      if f.score > (best?.score ?? -.infinity) { best = (starts[i] + p.offset(of: f.t), f.score) }
    }
    var words: [String] = []
    // (a reversed clip's speech plays backwards: no words said)
    for (i, p) in cut.pieces.enumerated() where words.count < 12 && starts.indices.contains(i) && starts[i] < 15 && !p.photo && !p.reversed {
      guard let said = store.analysis(for: p.clip)?.transcript?.words else { continue }
      words += said.filter { $0.a >= p.a - 0.05 && $0.a < p.b }.map(\.w)
    }
    var cover = Cover(auto: true)
    cover.pick(min(max(0, best?.t ?? 0), max(0, cut.duration - 0.05)), in: cut)
    if let hook = Cover.hook(words) {
      cover.layers = [Cover.Layer(id: "hook", kind: .text, x: 0.5, y: 0.35, size: Cover.textSize, text: hook)]
    }
    return cover
  }
}

extension Notification.Name {
  /// A video's cover changed outside the editor: `object` is the project's name.
  static let videoCoverChanged = Notification.Name("vidagent.videoCoverChanged")
}
