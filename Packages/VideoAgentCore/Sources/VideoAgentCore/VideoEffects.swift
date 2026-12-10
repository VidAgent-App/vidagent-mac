// The video effects catalog and the look engine's timed effects (Look.swift: flash, shake, glow, VHS…). No catalog of
// effects is bundled, so its lists are empty; the timed effects an edit's `effects` name are drawn as before.
import Foundation
import CoreImage
import CoreGraphics

extension CreatorEffects {
  public struct Slider: Codable, Sendable, Hashable {
    public let key: String, name: String
    public let low: Double, high: Double
    public func value(_ shown: Double) -> Double { low + (high - low) * shown / 100 }
    public func shown(_ value: Double) -> Double { high == low ? 0 : (value - low) / (high - low) * 100 }
  }
}

public enum PersonEffects {
  public struct Range: Sendable, Equatable {
    public let clip: String, from: Double, to: Double, mask: Bool, face: Bool
  }
  public static let kind = "person"
  public static let kinds: Set<String> = []
  public static func follows(_ kind: String) -> Bool { false }
  public static func ranges(_ cut: TimelineCut, lengths: [String: Double]) -> [Range] { [] }
  public static func ranges(_ doc: EditDocument, lengths: [String: Double]) -> [Range] { [] }
}

public enum PersonFaces {
  public static let kind = "face"
  public static let fileExtension = "vaface"
  public static func make(
    _ file: URL, from: Double, to: Double, rotate: Int = 0, out: URL,
    progress: (@Sendable (Double) -> Void)? = nil
  ) async throws {}
}

public enum VideoEffects {
  public static let all: [CreatorEffects.Template] = []
  public static func template(_ id: String) -> CreatorEffects.Template? { nil }
  public static func drawn(_ kind: String) -> Bool { false }
  public static let categories: [String] = []
  static func drawingKey(_ kind: String) -> String { "" }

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

  static func timedEffect(_ e: EditDocument.CreatorEffect) -> EditDocument.Effect {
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

  func footageMoment(_ t: Double) -> Double { t }

  func videoEffect(_ e: EditDocument.CreatorEffect, on img: CIImage, t: Double, scale k: Double) -> CIImage {
    let e = e.settled(at: t)
    if VideoEffects.timed.contains(e.kind) { return timedEffect(VideoEffects.timedEffect(e), on: img, t: t, scale: k) }
    return img
  }
}
