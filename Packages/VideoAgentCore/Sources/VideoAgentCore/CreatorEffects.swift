// Timeline effect block model and extensible effect catalog interface.
// Standalone builds ship with no bundled effect templates; host applications may register catalogs via CoreExtensions.
import Foundation
import CoreGraphics
import CoreImage

extension EditDocument {
  public struct CreatorEffect: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var kind: String
    public var from: Double
    public var to: Double
    public var options: [String: String]
    public var images: [String]
    public var object: String?
    public var keyframes: [Keyframe]?
    public var attached: Bool?
    public var layer: Int?
    public var auto: Bool?

    public init(
      kind: String, from: Double, to: Double, options: [String: String] = [:], images: [String] = [],
      id: String = UUID().uuidString, object: String? = nil, keyframes: [Keyframe]? = nil,
      attached: Bool? = nil, layer: Int? = nil, auto: Bool? = nil
    ) {
      self.id = id; self.kind = kind; self.from = from; self.to = to
      self.options = options; self.images = images; self.object = object
      self.keyframes = keyframes; self.attached = attached; self.layer = layer; self.auto = auto
    }

    public init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      id = try c.decode(String.self, forKey: .id); kind = try c.decode(String.self, forKey: .kind)
      from = try c.decode(Double.self, forKey: .from); to = try c.decode(Double.self, forKey: .to)
      options = try c.decode([String: String].self, forKey: .options); images = try c.decode([String].self, forKey: .images)
      object = try c.decodeIfPresent(String.self, forKey: .object)
      attached = (try? c.decodeIfPresent(Bool.self, forKey: .attached)) == true ? true : nil
      layer = try? c.decodeIfPresent(Int.self, forKey: .layer)
      auto = (try? c.decodeIfPresent(Bool.self, forKey: .auto)) == true ? true : nil
      if let list = try? c.decodeIfPresent([Lenient<Keyframe>].self, forKey: .keyframes) {
        let k = Keyframes.tidy(list.compactMap(\.value))
        keyframes = k.isEmpty ? nil : k
      }
    }

    public var onAllVideos: Bool { object == "all" }
    public var overlayID: String? {
      guard let o = object, o.hasPrefix(Self.overlayPrefix), o.count > Self.overlayPrefix.count else { return nil }
      return String(o.dropFirst(Self.overlayPrefix.count))
    }
    public static let overlayPrefix = "overlay:"
    public static func playsOnAnOverlay(_ kind: String) -> Bool { VideoEffects.drawn(kind) && !heldByReading.contains(kind) && !PersonEffects.follows(kind) }
    public static var heldByReading: Set<String> { CoreExtensions.effects.heldByReading }
  }
}

public enum EffectTiming {
  private static func step(_ t: Double) -> Double { (t * 10).rounded() / 10 }
  private static func exact(_ t: Double) -> Double { (t * 1000).rounded() / 1000 }
  public static func least(_ from: Double, _ to: Double) -> Double { min(0.3, max(0, to - from)) }
  public static func start(_ t: Double, end: Double, least: Double) -> Double {
    let s = step(t)
    return end - s >= least - 0.0005 ? s : exact(t)
  }
  public static func end(_ t: Double, start: Double, least: Double) -> Double {
    let s = step(t)
    return s - start >= least - 0.0005 ? s : exact(t)
  }
  public static func moved(to t: Double, length: Double) -> (from: Double, to: Double) {
    let a = step(t), b = step(t + length)
    return b - a >= min(0.3, length) - 0.0005 ? (a, b) : (exact(t), exact(t + length))
  }
}

public enum CreatorEffects {
  public static let pixelVersion = 2
  public struct Template: Codable, Sendable, Identifiable, Hashable {
    public let id: String, name: String, category: String, summary: String
    public let words: [String]?
    public let defaults: [String: String]
    public let looks: [String]
    public let images: Bool
    public let sliders: [Slider]?
    public let hidden: Bool?
    public let length: Double?
    public let pack: Bool?

    public init(
      id: String, name: String, category: String, summary: String,
      words: [String]? = nil, defaults: [String: String] = [:], looks: [String] = [],
      images: Bool = false, sliders: [Slider]? = nil, hidden: Bool? = nil,
      length: Double? = nil, pack: Bool? = nil
    ) {
      self.id = id; self.name = name; self.category = category; self.summary = summary
      self.words = words; self.defaults = defaults; self.looks = looks
      self.images = images; self.sliders = sliders; self.hidden = hidden
      self.length = length; self.pack = pack
    }

    public func effect(from: Double = 0, to: Double = 4) -> EditDocument.CreatorEffect {
      .init(kind: id, from: from, to: to, options: defaults)
    }
  }

  public static var all: [Template] { CoreExtensions.effects.creatorAll }
  public static var offered: [Template] { VideoEffects.all.filter { $0.hidden != true } + all }
  public static var replaced: [String: String] { CoreExtensions.effects.creatorReplaced }

  public static func current(_ ids: [String]) -> [String] {
    var seen = Set<String>()
    return ids.map { replaced[$0] ?? $0 }.filter { seen.insert($0).inserted }
  }

  public static func template(_ id: String) -> Template? {
    CoreExtensions.creatorTemplate(id) ?? VideoEffects.template(id)
  }

  public static func searchItem(_ t: Template) -> LibrarySearch.Item { .init(name: t.name, category: t.category, words: t.words ?? []) }
  public static let limit = 100
  public static let limitMessage = "Use up to \(limit) effects in one video."

  public static func validate(_ effects: [EditDocument.CreatorEffect], duration: Double, media: Set<String>) throws {
    guard effects.count <= limit else { throw RenderError(limitMessage) }
    guard Set(effects.map(\.id)).count == effects.count else { throw RenderError("Effect identifiers must be unique.") }
    let hasCatalog = !all.isEmpty || !VideoEffects.all.isEmpty
    for e in effects {
      guard !e.id.isEmpty, e.id.count <= 100 else { throw RenderError("Each effect needs an identifier of up to 100 characters.") }
      if hasCatalog {
        guard template(e.kind) != nil else { throw RenderError("Update VidAgent to render the \(e.kind) effect.") }
      }
      guard e.from.isFinite, e.to.isFinite, e.from >= 0, e.to > e.from, e.to <= duration + 0.05 else { throw RenderError("The effect's start and end must be inside the video.") }
      guard e.images.count <= 12, e.images.allSatisfy(media.contains) else { throw RenderError("An effect's image is missing. Choose its media again.") }
      guard e.options.count <= 40, e.options.allSatisfy({ $0.key.count <= 40 && $0.value.count <= 2000 }) else { throw RenderError("The effect settings are too long.") }
    }
  }

  public static var registerFonts: Void { CoreExtensions.effects.registerFonts() }
}

extension Renderer {
  public func prepareEffects(from a: Double, to b: Double) async {
    try? await prepareCreatorEffects(from: a, to: b, scale: 0.5)
  }

  public func effectActive(_ t: Double, among ids: Set<String>? = nil) -> Bool {
    doc.creatorEffects.contains { t >= $0.from && t < $0.to && ids?.contains($0.id) != false && $0.overlayID == nil }
  }

  public func drawEffects(_ image: CIImage, at t: Double, among ids: Set<String>? = nil, overlay: String? = nil, allVideos: Bool? = nil) -> CIImage {
    (try? creatorEffects(image, at: t, among: ids, allVideos: allVideos, overlay: overlay)) ?? image
  }

  public func drawEffectsOver(overlayPicture image: CIImage, at t: Double, placed: Set<String>, among ids: Set<String>? = nil) -> CIImage {
    let over = doc.creatorEffects.filter { e in
      e.onAllVideos && t >= e.from && t < e.to && (e.layer == nil || placed.contains(e.id)) && ids?.contains(e.id) != false
        && EditDocument.CreatorEffect.playsOnAnOverlay(e.kind)
    }
    guard !over.isEmpty, !image.extent.isEmpty, !image.extent.isInfinite else { return image }
    let scale = image.extent.width / Double(max(1, doc.format.width))
    var out = image
    for e in over {
      let before = out
      out = videoEffect(e, on: out, t: t, scale: scale).cropped(to: image.extent)
      if fillsSeeThrough(e) { out = Self.keptToShape(out, of: before) }
    }
    return Framing.heldInside(out, image.extent)
  }

  public static func keptToShape(_ image: CIImage, of shape: CIImage) -> CIImage {
    if let k = shapeKernel, let out = k.apply(extent: image.extent, arguments: [image, shape]) { return out }
    return image.applyingFilter("CIBlendWithAlphaMask", parameters: [
      kCIInputBackgroundImageKey: CIImage.clear.cropped(to: image.extent),
      kCIInputMaskImageKey: shape,
    ])
  }

  static let shapeKernel: CIColorKernel? = {
    let source = """
    #include <CoreImage/CoreImage.h>
    extern "C" { [[stitchable]] float4 vaKeepShape(coreimage::sample_t o, coreimage::sample_t s) { return o.a > s.a ? float4(min(o.rgb, float3(s.a)), s.a) : o; } }
    """
    return (try? CIKernel.kernels(withMetalString: source))?.compactMap { $0 as? CIColorKernel }.first
  }()

  func prepareCreatorEffects(from a: Double, to b: Double, scale: Double) async throws {
    guard !doc.creatorEffects.isEmpty else { return }
    try await CoreExtensions.effects.prepareCreatorEffects(self, a, b, scale)
  }

  public func fillsSeeThrough(_ e: EditDocument.CreatorEffect) -> Bool {
    CoreExtensions.effects.fillsSeeThrough(self, e)
  }

  func creatorEffects(_ image: CIImage, at time: Double, among ids: Set<String>? = nil, allVideos: Bool? = nil, overlay: String? = nil) throws -> CIImage {
    if let custom = CoreExtensions.effects.renderCreatorEffects,
       let rendered = try custom(self, image, time, ids, allVideos, overlay) {
      return rendered
    }
    let active = doc.creatorEffects.filter { e in
      guard time >= e.from && time < e.to && ids?.contains(e.id) != false else { return false }
      if let overlay { return e.overlayID == overlay && EditDocument.CreatorEffect.playsOnAnOverlay(e.kind) }
      return e.overlayID == nil && (allVideos == nil || e.onAllVideos == allVideos)
    }
    guard !active.isEmpty else { return image }
    var output = image
    let scale = image.extent.width / Double(max(1, doc.format.width))
    for e in active where VideoEffects.timed.contains(e.kind) {
      output = videoEffect(e, on: output, t: time, scale: scale).cropped(to: image.extent)
    }
    return overlay == nil ? output : Framing.heldInside(output, image.extent)
  }
}

extension EditDocument.CreatorEffect {
  public var sliderKeys: [String] { VideoEffects.template(kind)?.sliders?.map(\.key) ?? [] }
  public var sliderValues: [String: Double] {
    let t = VideoEffects.template(kind)
    var out: [String: Double] = [:]
    for s in t?.sliders ?? [] {
      if let v = Double(options[s.key] ?? t?.defaults[s.key] ?? ""), v.isFinite { out[s.key] = v }
    }
    return out
  }
  public var keyframeRest: EditDocument.Keyframe { EditDocument.Keyframe(t: 0, effect: sliderValues) }
  public func settled(atOwn s: Double) -> EditDocument.CreatorEffect {
    guard let list = keyframes, list.contains(where: { $0.effect != nil }), let k = Keyframes.at(list, s, rest: keyframeRest)?.effect else { return self }
    var e = self
    for (key, v) in k where sliderKeys.contains(key) { e.options[key] = String(format: "%g", (v * 1_000_000).rounded() / 1_000_000) }
    return e
  }
  public func settled(at t: Double) -> EditDocument.CreatorEffect { keyframes?.isEmpty == false ? settled(atOwn: t - from) : self }
}
