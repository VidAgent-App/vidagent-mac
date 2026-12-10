// Video effects catalog interface and timed effects (Look.swift: flash, shake, glow, VHS…).
// Standalone builds ship with no bundled effect templates; host applications may register catalogs via CoreExtensions.
import Foundation
import AVFoundation
import CoreImage
import CoreGraphics
import Vision

extension CreatorEffects {
  public struct Slider: Codable, Sendable, Hashable {
    public let key: String, name: String
    public let low: Double, high: Double
    public init(key: String, name: String, low: Double, high: Double) {
      self.key = key; self.name = name; self.low = low; self.high = high
    }
    public func value(_ shown: Double) -> Double { low + (high - low) * shown / 100 }
    public func shown(_ value: Double) -> Double { high == low ? 0 : (value - low) / (high - low) * 100 }
  }
}

public enum PersonEffects {
  public static let kind = Cutout.kind(hd: false, person: true)
  public static let nobody = 0.004
  public static let pad = 0.5
  public static var kinds: Set<String> { CoreExtensions.effects.personKinds }
  public static func needsMask(_ kind: String) -> Bool { CoreExtensions.effects.personNeedsMask(kind) }
  public static func needsFace(_ kind: String) -> Bool { CoreExtensions.effects.personNeedsFace(kind) }
  public static func follows(_ kind: String) -> Bool { needsMask(kind) || needsFace(kind) }
  public static func ranges(_ cut: TimelineCut, lengths: [String: Double] = [:]) -> [(clip: String, from: Double, to: Double, mask: Bool, face: Bool)] {
    CoreExtensions.effects.personRangesCut(cut, lengths)
  }
}

/// On-device Vision face-box track stored beside person masks (`.vaface`).
public struct PersonFaces: Codable, Sendable, Equatable {
  public static let kind = "face"
  public static let fileExtension = "vaface"
  public var times: [Double]
  public var boxes: [[Double]]

  public init(times: [Double], boxes: [[Double]]) { self.times = times; self.boxes = boxes }

  public var from: Double { times.first ?? 0 }
  public var to: Double { times.last ?? 0 }

  public func covers(_ t: Double) -> Bool {
    guard times.count > 1 else { return times.first.map { abs($0 - t) < 0.02 } ?? false }
    let half = (to - from) / Double(times.count - 1) / 2
    return t >= from - half && t <= to + half
  }

  public func shows(at t: Double, settle: Double = 0.1) -> Bool {
    var any = false
    for (i, x) in times.enumerated() where x <= t + 0.017 && x >= t - settle - 0.017 && i < boxes.count {
      if boxes[i].count < 4 { return false }
      any = true
    }
    return any
  }

  public func box(at t: Double, reach: Double = 0.2) -> [Double]? {
    var sum = [0.0, 0.0, 0.0, 0.0, 0.0], seen = 0, all = 0
    for (i, x) in times.enumerated() where abs(x - t) <= reach + 1e-6 && i < boxes.count {
      all += 1
      guard boxes[i].count >= 4 else { continue }
      seen += 1
      for j in 0..<min(5, boxes[i].count) { sum[j] += boxes[i][j] }
    }
    guard all > 0, seen * 2 >= all else { return nil }
    return sum.map { $0 / Double(seen) }
  }

  public static func read(_ url: URL) -> PersonFaces? {
    (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(PersonFaces.self, from: $0) }
  }
  public func write(_ url: URL) throws { try JSONEncoder().encode(self).write(to: url, options: .atomic) }

  public static func largest(_ img: CIImage, ctx: CIContext) -> [Double] {
    let e = img.extent
    guard e.width > 0, e.height > 0, !e.isInfinite else { return [] }
    let req = VNDetectFaceRectanglesRequest()
    req.revision = VNDetectFaceRectanglesRequestRevision3
    guard (try? VNImageRequestHandler(ciImage: img, options: [.ciContext: ctx]).perform([req])) != nil,
          let best = req.results?.max(by: { $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height }) else { return [] }
    let b = best.boundingBox
    return [Double(b.minX), Double(1 - b.maxY), Double(b.width), Double(b.height), best.roll?.doubleValue ?? 0].map { ($0 * 10000).rounded() / 10000 }
  }

  public static let side = 640.0

  public static func make(_ clip: URL, from: Double, to: Double, rotate: Int = 0, out: URL, progress: (@Sendable (Double) -> Void)? = nil) async throws {
    let asset = AVURLAsset(url: clip)
    guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw RenderError("no video in the clip") }
    let (natural, xf) = try await track.load(.naturalSize, .preferredTransform)
    let reader = try AVAssetReader(asset: asset)
    reader.timeRange = CMTimeRange(start: CMTime(seconds: max(0, from), preferredTimescale: 600), end: CMTime(seconds: to, preferredTimescale: 600))
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    output.alwaysCopiesSampleData = false
    reader.add(output)
    guard reader.startReading() else { throw reader.error ?? RenderError("couldn't read the clip") }
    let turn = xf.concatenating(CGAffineTransform(rotationAngle: CGFloat(rotate) * .pi / 180))
    let r = CGRect(origin: .zero, size: natural).applying(turn)
    let s = min(1, side / max(abs(r.width), abs(r.height)))
    let w = (abs(r.width) * s).rounded(), h = (abs(r.height) * s).rounded()
    let upright = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: natural.height)
      .concatenating(turn).concatenating(CGAffineTransform(translationX: -r.minX, y: -r.minY))
      .concatenating(CGAffineTransform(scaleX: s, y: s))
      .concatenating(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: h))
    let ctx = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
    var faces = PersonFaces(times: [], boxes: [])
    while let sb = output.copyNextSampleBuffer() {
      try Task.checkCancellation()
      guard let pb = CMSampleBufferGetImageBuffer(sb) else { continue }
      let t = CMSampleBufferGetPresentationTimeStamp(sb).seconds
      let img = CIImage(cvPixelBuffer: pb).transformed(by: upright).cropped(to: CGRect(x: 0, y: 0, width: w, height: h))
      faces.times.append((t * 100000).rounded() / 100000)
      faces.boxes.append(largest(img, ctx: ctx))
      progress?(min(1, (t - from) / max(0.01, to - from)))
    }
    if reader.status == .failed { throw reader.error ?? RenderError("couldn't read the clip") }
    guard !faces.times.isEmpty else { throw RenderError("no frames in that part of the clip") }
    try faces.write(out)
  }
}

public enum VideoEffects {
  public static var all: [CreatorEffects.Template] { CoreExtensions.effects.videoAll }
  public static func template(_ id: String) -> CreatorEffects.Template? { CoreExtensions.effects.videoTemplate(id) }
  public static func drawn(_ kind: String) -> Bool { CoreExtensions.effects.videoDrawn(kind) }
  public static var categories: [String] { CoreExtensions.effects.videoCategories }
  public static func drawingKey(_ kind: String) -> String { CoreExtensions.effects.videoDrawingKey(kind) }

  public static let timed: Set<String> = [
    "flash", "leak", "shake", "blur", "glow", "rgb", "zoomBlur", "strobe", "bw", "tint", "grain", "vhs",
    "letterbox", "bars", "frame", "prism", "ribbed", "halftone", "kaleido", "iridescent", "glass",
  ]

  public static func liftable(_ fx: [String: Any]) -> Bool {
    guard let kind = fx["kind"] as? String, timed.contains(kind), number(fx["from"]) != nil, number(fx["to"]) != nil else { return false }
    if fx["under"] as? Bool == true { return false }
    return !(kind == "glass" && fx["box"] != nil)
  }

  public static func block(_ fx: [String: Any], id: String, duration: Double = .infinity) -> EditDocument.CreatorEffect? {
    guard liftable(fx), let kind = fx["kind"] as? String, let start = number(fx["from"]), let end = number(fx["to"]) else { return nil }
    let from = max(0, start), to = min(duration, end)
    guard to - from >= 0.05 else { return nil }
    var options: [String: String] = [:]
    for key in ["amount", "radius"] { if let v = number(fx[key]) { options[key] = String(v) } }
    if options["amount"] == nil, let d = defaultAmount[kind] { options["amount"] = String(d) }
    if let c = number(fx["count"]) { options["count"] = String(Int(min(200, max(1, c)))) }
    if let c = fx["color"] as? String { options["color"] = c }
    if let s = fx["style"] as? String { options[kind == "frame" ? "look" : "style"] = s }
    if let b = fx["box"] as? [String: Any], let x = number(b["x"]), let y = number(b["y"]), let w = number(b["w"]), let h = number(b["h"]) {
      options["box"] = [x, y, w, h].map { String($0) }.joined(separator: ",")
    }
    return EditDocument.CreatorEffect(kind: kind, from: from, to: to, options: options, id: id, auto: fx["auto"] as? Bool == true ? true : nil)
  }

  static let defaultAmount: [String: Double] = Dictionary(uniqueKeysWithValues: timed.subtracting(["frame", "glass"]).map {
    ($0, ["shake": 12, "blur": 16, "letterbox": 0.1, "bars": 0.1][$0] ?? 1)
  })

  public static func timedEffect(_ e: EditDocument.CreatorEffect) -> EditDocument.Effect {
    let o = e.options
    func n(_ k: String) -> Double? { o[k].flatMap(Double.init).flatMap { $0.isFinite ? $0 : nil } }
    let box = o["box"].map { $0.split(separator: ",").compactMap { Double($0) } }.flatMap { $0.count == 4 ? EditDocument.Rect(x: $0[0], y: $0[1], w: $0[2], h: $0[3]) : nil }
    return EditDocument.Effect(
      kind: e.kind, from: e.from, to: e.to, amount: n("amount"), color: o["color"],
      style: e.kind == "frame" ? (o["look"].flatMap { $0.isEmpty ? nil : $0 } ?? o["style"]) : o["style"],
      under: nil, count: n("count").map { Int(min(200, max(1, $0))) }, box: box, radius: n("radius")
    )
  }

  static func number(_ v: Any?) -> Double? {
    guard let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
    return n.doubleValue.isFinite ? n.doubleValue : nil
  }
}

extension Renderer {

  func footageMoment(_ t: Double) -> Double {
    CoreExtensions.effects.footageMoment(self, t)
  }

  public func videoEffect(_ e: EditDocument.CreatorEffect, on img: CIImage, t: Double, scale k: Double) -> CIImage {
    let e = e.settled(at: t)
    if let rendered = CoreExtensions.effects.renderVideoEffect(self, e, img, t, k) { return rendered }
    if VideoEffects.timed.contains(e.kind) { return timedEffect(VideoEffects.timedEffect(e), on: img, t: t, scale: k) }
    return img
  }
}
