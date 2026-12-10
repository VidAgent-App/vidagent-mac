// Why a render stopped, in a form someone outside the app can act on: the stage it was at, the timeline moment and the
// piece, overlay clip, sticker or text being drawn, the file being read, and the system's own error (domain, code). The
// app writes it as renders/render-error.json (Exporter) and va-render prints it; an outside editor reads it to find the
// field that broke the video. Without it, a render that stopped with AVFoundation's -11828 left nothing on disk to say
// which of the edit's pieces was being drawn.
import Foundation

public struct RenderFailure: Sendable, Codable, Equatable {
  /// Where in the render it stopped.
  public enum Stage: String, Sendable, Codable {
    case prepare        // reading the edit's media and working out its chunks
    case compose        // drawing a chunk's frames (reading footage and stills, compositing the layers)
    case encode         // writing a drawn chunk to its file
    case voice          // mixing the sound
    case join           // the final stitch: every chunk and the sound into the saved video
  }
  /// What was being drawn: `kind` is piece, clipOverlay, overlay (a sticker or shape), text, broll or freeze; `index`
  /// is its place in the edit's list of that kind; `clip` its media id, when it has one.
  public struct Item: Sendable, Codable, Equatable {
    public var kind: String
    public var index: Int?
    public var clip: String?
    public init(kind: String, index: Int? = nil, clip: String? = nil) { self.kind = kind; self.index = index; self.clip = clip }
  }
  /// Everything on screen at the moment it stopped, by index in the edit's lists.
  public struct OnScreen: Sendable, Codable, Equatable {
    public var pieces: [Int] = []
    public var clipOverlays: [Int] = []
    public var overlays: [Int] = []
    public var texts: [Int] = []
    public var broll: [Int] = []
  }
  /// The underlying system error, and the errors under it (NSUnderlyingErrorKey), outermost first.
  public struct SystemError: Sendable, Codable, Equatable {
    public var domain: String
    public var code: Int
    public var description: String
    public var reason: String?
    public var underlying: [SystemError]?
  }

  public var at: Date
  public var stage: Stage
  /// The chunk being made (its number and timeline span), for compose and encode.
  public var chunk: Int?
  public var chunkFrom: Double?
  public var chunkTo: Double?
  /// Timeline seconds of the frame being drawn.
  public var time: Double?
  public var drawing: Item?
  public var onScreen: OnScreen?
  /// The file being read when it stopped (a file URL), if any.
  public var source: String?
  public var error: SystemError

  public init(stage: Stage, error: Error, at: Date = Date()) {
    self.at = at; self.stage = stage; self.error = Self.describe(error)
  }

  /// The error and those under it. A Swift error that isn't an NSError subclass still bridges to one (its type's
  /// domain), so every error has a domain and code to report.
  public static func describe(_ error: Error) -> SystemError {
    var chain: [SystemError] = []
    var next: NSError? = error as NSError
    var seen = 0
    while let e = next, seen < 6 {
      chain.append(SystemError(domain: e.domain, code: e.code, description: e.localizedDescription,
                               reason: e.localizedFailureReason ?? (e.userInfo[NSDebugDescriptionErrorKey] as? String), underlying: nil))
      next = e.userInfo[NSUnderlyingErrorKey] as? NSError
      seen += 1
    }
    var top = chain.removeFirst()
    if !chain.isEmpty { top.underlying = chain }
    return top
  }

  /// A file a system error names (AVFoundation and Foundation put it in the user info), as a file URL.
  public static func fileNamed(by error: Error) -> URL? {
    var next: NSError? = error as NSError
    while let e = next {
      if let u = e.userInfo[NSURLErrorKey] as? URL, u.isFileURL { return u }
      if let p = e.userInfo[NSFilePathErrorKey] as? String { return URL(fileURLWithPath: p) }
      next = e.userInfo[NSUnderlyingErrorKey] as? NSError
    }
    return nil
  }

  /// The edit's items on screen at timeline time `t`.
  public static func onScreen(_ doc: EditDocument, at t: Double) -> OnScreen {
    var s = OnScreen()
    if let i = pieceIndex(doc, at: t) { s.pieces = [i] }
    s.clipOverlays = doc.clipOverlays.indices.filter { doc.clipOverlays[$0].valid && t >= doc.clipOverlays[$0].from && t < doc.clipOverlays[$0].to }
    s.overlays = doc.overlays.indices.filter { t >= doc.overlays[$0].from && t < doc.overlays[$0].to }
    s.texts = doc.texts.indices.filter { t >= doc.texts[$0].from && t < doc.texts[$0].to }
    s.broll = doc.broll.indices.filter { t >= doc.broll[$0].from && t < doc.broll[$0].to }
    return s
  }

  /// The main track's piece showing at timeline time `t`, as the renderer finds it (Renderer.source: a frame at a cut,
  /// as near as a sum of lengths gets, is the next piece's).
  public static func pieceIndex(_ doc: EditDocument, at t: Double) -> Int? {
    var start = 0.0
    for (i, p) in doc.pieces.enumerated() {
      if t >= start - Renderer.edgeHair && t < start + p.length - Renderer.edgeHair { return i }
      start += p.length
    }
    return nil
  }

  /// One line for a person or an editor: what stopped, where, and the system's words.
  public var line: String {
    var s = "The render stopped while " + Self.doing(stage)
    if let time { s += String(format: " at %.2f s", time) }
    if let d = drawing { s += " (" + d.kind + (d.index.map { "[\($0)]" } ?? "") + (d.clip.map { " \($0)" } ?? "") + ")" }
    s += ": \(error.description) [\(error.domain) \(error.code)]"
    if let u = error.underlying?.last { s += " ← [\(u.domain) \(u.code)]" }
    return s
  }

  static func doing(_ stage: Stage) -> String {
    switch stage {
    case .prepare: return "reading the edit's media"
    case .compose: return "drawing the video"
    case .encode: return "writing a part of the video"
    case .voice: return "mixing the sound"
    case .join: return "joining the parts into the saved video"
    }
  }

  /// renders/render-error.json's text.
  public func json() -> Data {
    let e = JSONEncoder()
    e.outputFormatting = [.prettyPrinted, .sortedKeys]
    e.dateEncodingStrategy = .iso8601
    var d = (try? e.encode(self)) ?? Data("{}".utf8)
    // the one-line reason too, first thing a reader looks for
    if var o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] {
      o["reason"] = line
      d = (try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys])) ?? d
    }
    return d
  }
}

/// What a Renderer is drawing right now, kept as it goes so a failure can say (RenderFailure). Set on the renderer's
/// own task; read on that task after a throw.
public struct RenderMark: Sendable {
  public var time: Double?
  public var drawing: RenderFailure.Item?
  public var source: URL?
  public init() {}
}
