// First-class native timeline Graphics lane (`graphicClips[]`): each item is an independent, draggable, trimmable,
// splittable motion graphic clip on its own local clock `0…duration` (advancing `srcIn` on left-trim or split, matching
// HyperFrames' sub-composition timing model). A clip holds custom local-time HTML (`html`), a reusable graphic template
// (`template` + `fields`), or one of the motion runtime's own blocks, and supports `x/y/size/rotate/opacity/blend`,
// `layer` (Arrange Layers), `disabled`, and `keyframes`.
import Foundation
import CoreImage

extension EditDocument {
  /// A motion graphic clip on the timeline's Graphics lane (`graphicClips[]`).
  public struct GraphicClip: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    /// Short label shown on the timeline lane (e.g. "Intro title", "Growth chart").
    public var name: String?
    /// Timeline span [from, to] in seconds.
    public var from: Double, to: Double
    /// Local animation start offset in seconds (advances when trimmed from the left or split).
    public var srcIn: Double?
    /// Horizontal & vertical center as shares of the frame (0.5, 0.5 = centered).
    public var x: Double?, y: Double?
    /// Width scale relative to the frame (1 = full frame width).
    public var size: Double?
    /// Rotation in degrees clockwise.
    public var rotate: Double?
    /// Opacity 0…1.
    public var opacity: Double?
    /// Optional Core Image blend mode raw value (`OverlayBlend`).
    public var blend: String?
    /// Optional stacking rank across all layers (`LayerOrder` / Arrange Layers).
    public var layer: Int?
    /// Hidden while kept in place on the timeline.
    public var disabled: Bool?
    /// Local-time transform/opacity keyframes (`t` in clip-local seconds).
    public var keyframes: [Keyframe]?
    /// Custom local-time HTML document (0…duration, `data-composition-id="main"`, `window.__timelines["main"]` or `seek(t)`).
    public var html: String?
    /// Built-in or saved graphic template ID (compiled into `edit.motion` on save).
    public var template: String?
    /// Template field values when `template` is set.
    public var fields: [String: JSONValue]?
    /// One of the motion runtime's own blocks, `{type, …its fields}` (card, chips, lowerThird, phone, piece or
    /// styleText), when the clip is neither HTML nor a template: kept as it is, drawn by the motion runtime as that block
    /// (compiled into `edit.motion` on save, its times the clip's).
    public var block: [String: JSONValue]?
    /// Optional HTML capture viewport width/height (defaults to the edit's format).
    public var width: Int?, height: Int?
    /// True when generated automatically rather than made by hand; cleared on manual edit.
    public var auto: Bool?

    public init(id: String = UUID().uuidString, name: String? = nil, from: Double, to: Double, srcIn: Double? = nil,
                x: Double? = nil, y: Double? = nil, size: Double? = nil, rotate: Double? = nil, opacity: Double? = nil,
                blend: String? = nil, layer: Int? = nil, disabled: Bool? = nil, keyframes: [Keyframe]? = nil,
                html: String? = nil, template: String? = nil, fields: [String: JSONValue]? = nil,
                block: [String: JSONValue]? = nil, width: Int? = nil, height: Int? = nil, auto: Bool? = nil) {
      self.id = id; self.name = name; self.from = from; self.to = to; self.srcIn = srcIn
      self.x = x; self.y = y; self.size = size; self.rotate = rotate; self.opacity = opacity
      self.blend = blend; self.layer = layer; self.disabled = disabled; self.keyframes = keyframes
      self.html = html; self.template = template; self.fields = fields; self.block = block
      self.width = width; self.height = height; self.auto = auto
    }

    public init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? UUID().uuidString
      name = try? c.decodeIfPresent(String.self, forKey: .name)
      from = (try? c.decode(Double.self, forKey: .from)) ?? 0
      to = (try? c.decode(Double.self, forKey: .to)) ?? from
      srcIn = try? c.decodeIfPresent(Double.self, forKey: .srcIn)
      x = try? c.decodeIfPresent(Double.self, forKey: .x)
      y = try? c.decodeIfPresent(Double.self, forKey: .y)
      size = try? c.decodeIfPresent(Double.self, forKey: .size)
      rotate = try? c.decodeIfPresent(Double.self, forKey: .rotate)
      opacity = try? c.decodeIfPresent(Double.self, forKey: .opacity)
      blend = try? c.decodeIfPresent(String.self, forKey: .blend)
      layer = try? c.decodeIfPresent(Int.self, forKey: .layer)
      disabled = try? c.decodeIfPresent(Bool.self, forKey: .disabled)
      keyframes = try? c.decodeIfPresent([Keyframe].self, forKey: .keyframes)
      html = try? c.decodeIfPresent(String.self, forKey: .html)
      template = try? c.decodeIfPresent(String.self, forKey: .template)
      fields = try? c.decodeIfPresent([String: JSONValue].self, forKey: .fields)
      block = try? c.decodeIfPresent([String: JSONValue].self, forKey: .block)
      width = try? c.decodeIfPresent(Int.self, forKey: .width)
      height = try? c.decodeIfPresent(Int.self, forKey: .height)
      auto = try? c.decodeIfPresent(Bool.self, forKey: .auto)
    }

    public var valid: Bool { from.isFinite && to.isFinite && to > from }
    public var length: Double { max(0, to - from) }
    public var isHTML: Bool { !(html?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) }
    public var isTemplate: Bool { !(template?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) }
    /// The block's type when the clip is drawn as one of the motion runtime's blocks (neither HTML nor a template).
    public var blockType: String? {
      guard !isHTML, !isTemplate, case .string(let t)? = block?["type"], Self.blockTypes.contains(t) else { return nil }
      return t
    }
    /// A clip drawn as its block: where and as its block puts it, so its own place, turn and fade aren't drawn yet.
    public var isBlock: Bool { blockType != nil }
    public static let blockTypes: Set<String> = ["card", "chips", "lowerThird", "phone", "piece", "styleText"]
    public var displayName: String {
      if let n = name?.trimmingCharacters(in: .whitespacesAndNewlines), !n.isEmpty { return n }
      if let t = template?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { return t }
      switch blockType {
      case "card": return "Card"
      case "chips": return "Chips"
      case "lowerThird": return "Lower third"
      case "phone": return "Phone"
      case "piece": return "Piece"
      case "styleText": return "Title"
      default: return "Graphic"
      }
    }

    /// Local animation clock in seconds for timeline time `timelineT`.
    public func localTime(at timelineT: Double) -> Double {
      max(0, (srcIn ?? 0) + (timelineT - from))
    }

    /// Evaluated placement and opacity at timeline time `timelineT`, applying local-time `keyframes` when present.
    public func placed(at timelineT: Double) -> (x: Double, y: Double, size: Double, rotate: Double, opacity: Double) {
      let baseX = x ?? 0.5, baseY = y ?? 0.5, baseSize = max(0.01, size ?? 1), baseRot = rotate ?? 0, baseOp = min(max(opacity ?? 1, 0), 1)
      guard let kfs = keyframes, !kfs.isEmpty else { return (baseX, baseY, baseSize, baseRot, baseOp) }
      let rest = Keyframe(t: 0, x: baseX, y: baseY, zoom: baseSize, rotate: baseRot, opacity: baseOp)
      guard let at = Keyframes.at(kfs, localTime(at: timelineT), rest: rest) else {
        return (baseX, baseY, baseSize, baseRot, baseOp)
      }
      return (at.x ?? baseX, at.y ?? baseY, max(0.01, at.zoom ?? baseSize), at.rotate ?? baseRot, min(max(at.opacity ?? baseOp, 0), 1))
    }
  }

  /// True when at least one enabled HTML graphic clip needs per-clip WebKit capture.
  public var hasHTMLGraphics: Bool {
    graphicClips.contains { $0.valid && $0.disabled != true && $0.isHTML }
  }
}

extension Renderer {
  /// Fetches rendered frames for every enabled HTML graphic clip active at timeline time `t`.
  func gatherGraphicClips(at t: Double) async throws -> [Int: CIImage] {
    guard let fetch = graphicClipFrame, !doc.graphicClips.isEmpty else { return [:] }
    var out: [Int: CIImage] = [:]
    for (i, g) in doc.graphicClips.enumerated() where g.valid && g.disabled != true && g.isHTML && t >= g.from && t < g.to {
      if let img = try await fetch(i, g.localTime(at: t)) {
        out[i] = img
      }
    }
    return out
  }

  /// Composites a rendered HTML graphic clip frame (`image`, y-up sRGB CIImage) over `img` with its evaluated
  /// transform, opacity and blend mode at timeline time `t`.
  func drawnGraphicClip(_ i: Int, image raw: CIImage, over img: CIImage, frame: CGRect, t: Double, scale k: Double) -> CIImage {
    guard doc.graphicClips.indices.contains(i) else { return img }
    let g = doc.graphicClips[i]
    guard g.valid, g.disabled != true, t >= g.from, t < g.to else { return img }
    let p = g.placed(at: t)
    guard p.opacity > 0.001, raw.extent.width > 0, raw.extent.height > 0 else { return img }

    // Fit captured graphic to the output frame at scale `p.size`, centered at (p.x, p.y) with clockwise rotation `p.rotate`
    let targetW = frame.width * p.size
    let fitScale = targetW / raw.extent.width
    var layer = raw.transformed(by: CGAffineTransform(translationX: -raw.extent.midX, y: -raw.extent.midY))
    var xf = CGAffineTransform(scaleX: fitScale, y: fitScale)
    if abs(p.rotate) > 1e-4 {
      xf = xf.concatenating(CGAffineTransform(rotationAngle: -p.rotate * .pi / 180))
    }
    let cx = frame.minX + p.x * frame.width
    let cy = frame.minY + (1 - p.y) * frame.height
    xf = xf.concatenating(CGAffineTransform(translationX: cx, y: cy))
    layer = layer.transformed(by: xf).cropped(to: frame)

    if let blend = g.blend.flatMap(EditDocument.OverlayBlend.init(rawValue:)) {
      return upToWhite(img) { under in
        Framing.faded(layer, p.opacity).applyingFilter("CILinearToSRGBToneCurve")
          .applyingFilter(blend.filter, parameters: [kCIInputBackgroundImageKey: under.applyingFilter("CILinearToSRGBToneCurve")])
          .applyingFilter("CISRGBToneCurveToLinear").cropped(to: frame)
      }
    }
    return Framing.laid(layer, at: p.opacity, over: img).cropped(to: frame)
  }
}

extension TimelineCut {
  /// Maximum graphic clips on a single timeline.
  public static let graphicClipLimit = 100

  private var graphicSpans: [LaneOrder.Span] { graphicClips.map { ($0.from, $0.to) } }
  /// Each graphic clip's row on the Graphics lane, derived from non-overlapping packing.
  public var graphicRows: [Int] { LaneOrder.rows(graphicSpans) }
  public func graphicIndex(id: String) -> Int? { graphicClips.firstIndex { $0.id == id } }
  /// The top-most graphic clip under timeline second `t` (on `row`, or any), nil for none.
  public func graphicClip(at t: Double, row: Int? = nil) -> Int? {
    let rows = graphicRows
    return graphicClips.indices.last { graphicClips[$0].from <= t + 1e-9 && t < graphicClips[$0].to - 1e-9 && (row == nil || rows[$0] == row) }
  }

  /// Appends a graphic clip onto the timeline and seats it cleanly on the Graphics lane.
  @discardableResult public mutating func addGraphicClip(_ clip: EditDocument.GraphicClip) -> Int? {
    guard graphicClips.count < Self.graphicClipLimit, clip.valid else { return nil }
    let rows = graphicRows
    graphicClips.append(clip)
    let idx = seatGraphicClip(graphicClips.count - 1, wanting: 0, among: rows + [0])
    settleLayers()
    return idx
  }

  @discardableResult mutating func seatGraphicClip(_ i: Int, wanting want: Int, among rows: [Int], up: Bool = false) -> Int {
    let order = LaneOrder.seat(i, wanting: want, spans: graphicSpans, rows: rows, up: up)
    graphicClips = order.map { graphicClips[$0] }
    return order.firstIndex(of: i) ?? i
  }

  /// Slides graphic clip `i` horizontally while preserving its length and `srcIn`.
  public mutating func moveGraphicClip(_ i: Int, to from: Double) {
    guard graphicClips.indices.contains(i) else { return }
    let length = graphicClips[i].to - graphicClips[i].from
    let limit = max(duration, graphicClips[i].to)
    let f = Self.round(min(max(0, from), max(0, limit - length)))
    graphicClips[i].from = f
    graphicClips[i].to = Self.round(f + length)
    graphicClips[i].auto = nil
  }

  /// Trims the left edge of graphic clip `i`, advancing or pulling back `srcIn` so internal local-clock motion stays anchored.
  public mutating func trimGraphicClipStart(_ i: Int, to from: Double) {
    guard graphicClips.indices.contains(i) else { return }
    let g = graphicClips[i]
    let least = min(Self.shortest, g.to - g.from)
    let currentSrcIn = g.srcIn ?? 0
    // Don't let extending left push srcIn below 0
    let minFrom = max(0, g.from - currentSrcIn)
    let nextFrom = Self.round(min(max(minFrom, from), g.to - least))
    let delta = nextFrom - g.from
    let nextSrcIn = Self.round(max(0, currentSrcIn + delta))
    graphicClips[i].from = nextFrom
    graphicClips[i].srcIn = nextSrcIn > 0.0005 ? nextSrcIn : nil
    graphicClips[i].auto = nil
  }

  /// Trims the right edge of graphic clip `i`.
  public mutating func trimGraphicClipEnd(_ i: Int, to: Double) {
    guard graphicClips.indices.contains(i) else { return }
    let g = graphicClips[i]
    let least = min(Self.shortest, g.to - g.from)
    let maxEnd = max(duration, to)
    graphicClips[i].to = Self.round(max(min(maxEnd, to), g.from + least))
    graphicClips[i].auto = nil
  }

  /// Seats graphic clip `i` after a drag or vertical row shift.
  @discardableResult public mutating func settleGraphicClip(_ i: Int, from base: TimelineCut, rows by: Int = 0) -> Int {
    guard graphicClips.indices.contains(i), base.graphicClips.count == graphicClips.count else { return i }
    let rows = base.graphicRows
    return seatGraphicClip(i, wanting: rows[i] + by, among: rows, up: by < 0)
  }

  /// Duplicates graphic clip `i` onto the next row at the same time span.
  public mutating func duplicateGraphicClip(_ i: Int) -> Int? {
    guard graphicClips.indices.contains(i), graphicClips.count < Self.graphicClipLimit else { return nil }
    let rows = graphicRows
    var copy = graphicClips[i]
    copy.id = UUID().uuidString
    copy.auto = nil
    graphicClips.insert(copy, at: i + 1)
    let idx = seatGraphicClip(i + 1, wanting: rows[i] + 1, among: Array(rows[...i]) + [rows[i] + 1] + Array(rows[(i + 1)...]))
    settleLayers()
    return idx
  }

  /// Splits graphic clip `i` at timeline second `t`, advancing the right half's `srcIn` so playback is seamless across the split.
  public mutating func splitGraphicClip(_ i: Int, at t: Double) -> Int? {
    guard graphicClips.indices.contains(i), graphicClips.count < Self.graphicClipLimit else { return nil }
    let g = graphicClips[i], cut = Self.round(t)
    guard cut - g.from >= Self.shortest - 1e-9, g.to - cut >= Self.shortest - 1e-9 else { return nil }
    var right = g
    right.id = UUID().uuidString
    right.from = cut
    let nextSrcIn = Self.round((g.srcIn ?? 0) + (cut - g.from))
    right.srcIn = nextSrcIn > 0.0005 ? nextSrcIn : nil
    right.auto = nil
    graphicClips[i].to = cut
    graphicClips[i].auto = nil
    graphicClips.insert(right, at: i + 1)
    settleLayers()
    return i + 1
  }

  @discardableResult public mutating func deleteGraphicClip(_ i: Int) -> Bool {
    guard graphicClips.indices.contains(i) else { return false }
    graphicClips.remove(at: i)
    settleLayers()
    return true
  }

  /// Trims the side before (`before == true`) or after (`before == false`) timeline second `at` (Q / W shortcut).
  @discardableResult public mutating func deleteGraphicClipSide(_ i: Int, at: Double, before: Bool) -> Bool {
    guard graphicClips.indices.contains(i) else { return false }
    let g = graphicClips[i], cut = Self.round(at)
    guard cut > g.from + Self.shortest - 1e-9, cut < g.to - Self.shortest + 1e-9 else { return false }
    if before { trimGraphicClipStart(i, to: cut) } else { trimGraphicClipEnd(i, to: cut) }
    return true
  }

  public mutating func setGraphicClipDisabled(_ i: Int, _ disabled: Bool) {
    guard graphicClips.indices.contains(i) else { return }
    graphicClips[i].disabled = disabled ? true : nil
    graphicClips[i].auto = nil
  }

  public mutating func renameGraphicClip(_ i: Int, _ name: String) {
    guard graphicClips.indices.contains(i) else { return }
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    graphicClips[i].name = trimmed.isEmpty ? nil : trimmed
    graphicClips[i].auto = nil
  }

  public mutating func setGraphicClipTransform(_ i: Int, x: Double? = nil, y: Double? = nil, size: Double? = nil,
                                               rotate: Double? = nil, opacity: Double? = nil, blend: String?? = nil) {
    guard graphicClips.indices.contains(i) else { return }
    if let x { graphicClips[i].x = Self.round(x) }
    if let y { graphicClips[i].y = Self.round(y) }
    if let size { graphicClips[i].size = Self.round(max(0.05, min(50, size))) }
    if let rotate { graphicClips[i].rotate = Self.round(rotate) }
    if let opacity { graphicClips[i].opacity = Self.round(min(max(opacity, 0), 1)) }
    if let blend { graphicClips[i].blend = blend }
    graphicClips[i].auto = nil
  }

  /// Splits graphic clips across cut edges (advancing `srcIn` on each right half) and optionally drops a deleted span.
  mutating func splitGraphicClips(at times: [Double], dropping gone: (Double, Double)? = nil) {
    var parts = graphicClips
    for t in times {
      parts = parts.flatMap { g -> [EditDocument.GraphicClip] in
        guard g.from < t - 0.001, g.to > t + 0.001 else { return [g] }
        var left = g, right = g
        right.id = UUID().uuidString
        left.to = t
        right.from = t
        let nextSrcIn = Self.round((g.srcIn ?? 0) + (t - g.from))
        right.srcIn = nextSrcIn > 0.0005 ? nextSrcIn : nil
        return [left, right]
      }
    }
    if let (a, b) = gone { parts.removeAll { $0.from >= a - 0.001 && $0.to <= b + 0.001 } }
    if parts.count <= Self.graphicClipLimit { graphicClips = parts }
  }
  mutating func splitGraphicClips(at t: Double) { splitGraphicClips(at: [t]) }

  /// Keeps graphic clips anchored to their moments of footage when pieces change.
  mutating func graphicClipsFollow(_ map: (Double) -> Double?, end: Double) {
    graphicClips = graphicClips.compactMap { g in
      guard let f = map(g.from) else { return nil }
      var m = g
      m.from = f
      m.to = Self.round(min(max(end, f + (g.to - g.from)), f + (g.to - g.from)))
      let left = Self.round(m.to - m.from)
      return left > 0 && left >= min(Self.shortest, Self.round(g.to - g.from)) ? m : nil
    }
  }

  static func graphicClips(in edit: [String: Any]) -> [EditDocument.GraphicClip] {
    (edit["graphicClips"] as? [Any]).map { Array($0.prefix(EditSafety.most(on: "graphicClips"))) }.flatMap(EditSafety.data)
      .flatMap { try? JSONDecoder().decode([EditDocument.GraphicClip].self, from: $0) } ?? []
  }
}
