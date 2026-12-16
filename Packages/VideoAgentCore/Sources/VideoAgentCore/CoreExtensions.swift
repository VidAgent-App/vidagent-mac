// Extension registries for optional asset catalogs, custom renderers, and matting backends.
// Standalone builds leave every registry at its empty default; host applications may register
// additional libraries once at startup before rendering begins.
import Foundation
import CoreGraphics
import CoreImage

public enum CoreExtensions {
  private static let lock = NSLock()

  // MARK: - Filters

  public struct FilterProvider: Sendable {
    public var groups: [String]
    public var all: [Filters.Filter]
    public var formerNames: [String: String]
    public var sharedNames: Set<String>
    public var cube: @Sendable (String) -> CubeLUT?

    public init(
      groups: [String] = [],
      all: [Filters.Filter] = [],
      formerNames: [String: String] = [:],
      sharedNames: Set<String> = [],
      cube: @escaping @Sendable (String) -> CubeLUT? = { _ in nil }
    ) {
      self.groups = groups
      self.all = all
      self.formerNames = formerNames
      self.sharedNames = sharedNames
      self.cube = cube
    }

    public static let empty = FilterProvider()
  }

  nonisolated(unsafe) private static var _filters = FilterProvider.empty
  nonisolated(unsafe) private static var _filtersByName: [String: Filters.Filter] = [:]

  public static var filters: FilterProvider {
    lock.lock(); defer { lock.unlock() }
    return _filters
  }

  public static func filter(named key: String) -> Filters.Filter? {
    lock.lock(); defer { lock.unlock() }
    return _filtersByName[key]
  }

  public static func registerFilters(_ provider: FilterProvider) {
    lock.lock()
    _filters = provider
    _filtersByName = Dictionary(uniqueKeysWithValues: provider.all.map { ($0.name, $0) })
    lock.unlock()
  }

  // MARK: - Transitions

  public struct TransitionRenderContext {
    public let renderer: Renderer
    public let prev: CIImage?
    public let cur: CIImage
    public let transition: EditDocument.Transition
    public let time: Double
    public let progress: Double
    public let envelope: Double
    public let before: Bool
    public let frame: CGRect
    public let scale: Double

    public init(
      renderer: Renderer,
      prev: CIImage?,
      cur: CIImage,
      transition: EditDocument.Transition,
      time: Double,
      progress: Double,
      envelope: Double,
      before: Bool,
      frame: CGRect,
      scale: Double
    ) {
      self.renderer = renderer
      self.prev = prev
      self.cur = cur
      self.transition = transition
      self.time = time
      self.progress = progress
      self.envelope = envelope
      self.before = before
      self.frame = frame
      self.scale = scale
    }
  }

  public struct TransitionProvider: Sendable {
    public var ownLengths: [String: Double]
    public var blendingKinds: Set<String>
    public var render: @Sendable (TransitionRenderContext) -> CIImage?

    public init(
      ownLengths: [String: Double] = [:],
      blendingKinds: Set<String> = [],
      render: @escaping @Sendable (TransitionRenderContext) -> CIImage? = { _ in nil }
    ) {
      self.ownLengths = ownLengths
      self.blendingKinds = blendingKinds
      self.render = render
    }

    public static let empty = TransitionProvider()
  }

  nonisolated(unsafe) private static var _transitions = TransitionProvider.empty

  public static var transitions: TransitionProvider {
    lock.lock(); defer { lock.unlock() }
    return _transitions
  }

  public static func registerTransitions(_ provider: TransitionProvider) {
    lock.lock()
    _transitions = provider
    lock.unlock()
  }

  // MARK: - Effects (Creator, Video, Person)

  public struct EffectProvider: Sendable {
    public var creatorAll: [CreatorEffects.Template]
    public var creatorReplaced: [String: String]
    public var heldByReading: Set<String>
    public var registerFonts: @Sendable () -> Void

    public var videoAll: [CreatorEffects.Template]
    public var videoCategories: [String]
    public var videoTemplate: @Sendable (String) -> CreatorEffects.Template?
    public var videoDrawn: @Sendable (String) -> Bool
    public var videoDrawingKey: @Sendable (String) -> String

    public var fillsSeeThrough: @Sendable (Renderer, EditDocument.CreatorEffect) -> Bool
    public var prepareCreatorEffects: @Sendable (Renderer, Double, Double, Double) async throws -> Void
    public var renderCreatorEffects: (@Sendable (Renderer, CIImage, Double, Set<String>?, Bool?, String?) throws -> CIImage?)?
    public var renderVideoEffect: @Sendable (Renderer, EditDocument.CreatorEffect, CIImage, Double, Double) -> CIImage?
    public var footageMoment: @Sendable (Renderer, Double) -> Double
    public var chunkedExtraSources: @Sendable (EditDocument, Renderer, EditDocument.CreatorEffect, Double) -> Set<String>

    public var personKinds: Set<String>
    public var personNeedsMask: @Sendable (String) -> Bool
    public var personNeedsFace: @Sendable (String) -> Bool
    public var personRangesCut: @Sendable (TimelineCut, [String: Double]) -> [(clip: String, from: Double, to: Double, mask: Bool, face: Bool)]

    public init(
      creatorAll: [CreatorEffects.Template] = [],
      creatorReplaced: [String: String] = [:],
      heldByReading: Set<String> = [],
      registerFonts: @escaping @Sendable () -> Void = {},
      videoAll: [CreatorEffects.Template] = [],
      videoCategories: [String] = [],
      videoTemplate: @escaping @Sendable (String) -> CreatorEffects.Template? = { _ in nil },
      videoDrawn: @escaping @Sendable (String) -> Bool = { _ in false },
      videoDrawingKey: @escaping @Sendable (String) -> String = { _ in "" },
      fillsSeeThrough: @escaping @Sendable (Renderer, EditDocument.CreatorEffect) -> Bool = { _, _ in false },
      prepareCreatorEffects: @escaping @Sendable (Renderer, Double, Double, Double) async throws -> Void = { _, _, _, _ in },
      renderCreatorEffects: (@Sendable (Renderer, CIImage, Double, Set<String>?, Bool?, String?) throws -> CIImage?)? = nil,
      renderVideoEffect: @escaping @Sendable (Renderer, EditDocument.CreatorEffect, CIImage, Double, Double) -> CIImage? = { _, _, _, _, _ in nil },
      footageMoment: @escaping @Sendable (Renderer, Double) -> Double = { _, t in t },
      chunkedExtraSources: @escaping @Sendable (EditDocument, Renderer, EditDocument.CreatorEffect, Double) -> Set<String> = { _, _, _, _ in [] },
      personKinds: Set<String> = [],
      personNeedsMask: @escaping @Sendable (String) -> Bool = { _ in false },
      personNeedsFace: @escaping @Sendable (String) -> Bool = { _ in false },
      personRangesCut: @escaping @Sendable (TimelineCut, [String: Double]) -> [(clip: String, from: Double, to: Double, mask: Bool, face: Bool)] = { _, _ in [] }
    ) {
      self.creatorAll = creatorAll
      self.creatorReplaced = creatorReplaced
      self.heldByReading = heldByReading
      self.registerFonts = registerFonts
      self.videoAll = videoAll
      self.videoCategories = videoCategories
      self.videoTemplate = videoTemplate
      self.videoDrawn = videoDrawn
      self.videoDrawingKey = videoDrawingKey
      self.fillsSeeThrough = fillsSeeThrough
      self.prepareCreatorEffects = prepareCreatorEffects
      self.renderCreatorEffects = renderCreatorEffects
      self.renderVideoEffect = renderVideoEffect
      self.footageMoment = footageMoment
      self.chunkedExtraSources = chunkedExtraSources
      self.personKinds = personKinds
      self.personNeedsMask = personNeedsMask
      self.personNeedsFace = personNeedsFace
      self.personRangesCut = personRangesCut
    }

    public static let empty = EffectProvider()
  }

  nonisolated(unsafe) private static var _effects = EffectProvider.empty
  nonisolated(unsafe) private static var _creatorByID: [String: CreatorEffects.Template] = [:]

  public static var effects: EffectProvider {
    lock.lock(); defer { lock.unlock() }
    return _effects
  }

  public static func creatorTemplate(_ id: String) -> CreatorEffects.Template? {
    lock.lock(); defer { lock.unlock() }
    return _creatorByID[id]
  }

  public static func registerEffects(_ provider: EffectProvider) {
    lock.lock()
    _effects = provider
    _creatorByID = Dictionary(uniqueKeysWithValues: provider.creatorAll.map { ($0.id, $0) })
    lock.unlock()
  }

  // MARK: - Sound Library

  public struct SoundProvider: Sendable {
    public var families: [(title: String, sounds: [String])]
    public var names: [String]
    public var timing: [String: (length: Double, peak: Double)]
    public var title: @Sendable (String) -> String
    public var url: @Sendable (String) -> URL?
    public var load: @Sendable (String, Double) async throws -> SoundLibrary.Sound?

    public init(
      families: [(title: String, sounds: [String])] = [],
      names: [String]? = nil,
      timing: [String: (length: Double, peak: Double)] = [:],
      title: @escaping @Sendable (String) -> String = { $0.prefix(1).uppercased() + $0.dropFirst() },
      url: @escaping @Sendable (String) -> URL? = { _ in nil },
      load: @escaping @Sendable (String, Double) async throws -> SoundLibrary.Sound? = { _, _ in nil }
    ) {
      self.families = families
      self.names = names ?? families.flatMap(\.sounds)
      self.timing = timing
      self.title = title
      self.url = url
      self.load = load
    }

    public static let empty = SoundProvider()
  }

  nonisolated(unsafe) private static var _sounds = SoundProvider.empty

  public static var sounds: SoundProvider {
    lock.lock(); defer { lock.unlock() }
    return _sounds
  }

  public static func registerSounds(_ provider: SoundProvider) {
    lock.lock()
    _sounds = provider
    lock.unlock()
  }

  // MARK: - Text Art & Text Effect Catalog

  public struct TextArtProvider: Sendable {
    public var bubbles: [TextArt.Piece]
    public var effects: [TextArt.Piece]
    public var image: @Sendable (String) -> CGImage?

    public init(
      bubbles: [TextArt.Piece] = [],
      effects: [TextArt.Piece] = [],
      image: @escaping @Sendable (String) -> CGImage? = { _ in nil }
    ) {
      self.bubbles = bubbles
      self.effects = effects
      self.image = image
    }

    public static let empty = TextArtProvider()
  }

  nonisolated(unsafe) private static var _textArt = TextArtProvider.empty
  nonisolated(unsafe) private static var _textEffects: [TextEffectCatalog.Effect] = []
  nonisolated(unsafe) private static var _textTexture: @Sendable (String) -> CGImage? = { _ in nil }

  public static var textArt: TextArtProvider {
    lock.lock(); defer { lock.unlock() }
    return _textArt
  }

  public static func registerTextArt(_ provider: TextArtProvider) {
    lock.lock()
    _textArt = provider
    lock.unlock()
  }

  public static var textEffects: [TextEffectCatalog.Effect] {
    lock.lock(); defer { lock.unlock() }
    return _textEffects
  }

  public static func registerTextEffects(_ effects: [TextEffectCatalog.Effect]) {
    lock.lock()
    _textEffects = effects
    lock.unlock()
  }

  public static var textTexture: @Sendable (String) -> CGImage? {
    lock.lock(); defer { lock.unlock() }
    return _textTexture
  }

  public static func registerTextTexture(_ provider: @escaping @Sendable (String) -> CGImage?) {
    lock.lock()
    _textTexture = provider
    lock.unlock()
  }

  // MARK: - Text Animation Effects

  public struct TextAnimationEffectsProvider: Sendable {
    public var moves: [(id: String, name: String)]
    public var loops: [(id: String, name: String)]
    public var drawn: Set<String>
    public var lookEffects: [String]
    public var fonts: [String]
    public var drawingKey: @Sendable (String) -> String
    public var trailPath: @Sendable (Double) -> (x: Double, y: Double)
    public var drawsTile: @Sendable (String, Bool) -> Bool
    public var apply: @Sendable (TextFX, CIImage, CGRect, Double, Double, Int, CGRect?) -> CIImage
    public var applyLook: @Sendable (String, CIImage, CGRect, Double, Double, Double, Int) -> CIImage
    public var preview: (@Sendable (
      TextFX?, CGImage, CGImage?, CGImage?, [Graphics.LetterCell]?, [LetterPose]?,
      CGRect, Double, Int, TextFrame?, (kind: String, seconds: Double)?, CGRect?
    ) -> (image: CGImage, origin: CGPoint)?)?
    public var tile: @Sendable (String, Bool, Bool, Double) -> (image: CGImage, origin: CGPoint, frame: TextFrame, middle: CGPoint)?
    public var lookTile: @Sendable (Cover.Look, Double) -> (image: CGImage, words: CGRect)?

    public init(
      moves: [(id: String, name: String)] = [],
      loops: [(id: String, name: String)] = [],
      drawn: Set<String> = [],
      lookEffects: [String] = [],
      fonts: [String] = [],
      drawingKey: @escaping @Sendable (String) -> String = { _ in "" },
      trailPath: @escaping @Sendable (Double) -> (x: Double, y: Double) = { _ in (0, 0) },
      drawsTile: @escaping @Sendable (String, Bool) -> Bool = { _, _ in false },
      apply: @escaping @Sendable (TextFX, CIImage, CGRect, Double, Double, Int, CGRect?) -> CIImage = { _, layer, _, _, _, _, _ in layer },
      applyLook: @escaping @Sendable (String, CIImage, CGRect, Double, Double, Double, Int) -> CIImage = { _, layer, _, _, _, _, _ in layer },
      preview: (@Sendable (
        TextFX?, CGImage, CGImage?, CGImage?, [Graphics.LetterCell]?, [LetterPose]?,
        CGRect, Double, Int, TextFrame?, (kind: String, seconds: Double)?, CGRect?
      ) -> (image: CGImage, origin: CGPoint)?)? = nil,
      tile: @escaping @Sendable (String, Bool, Bool, Double) -> (image: CGImage, origin: CGPoint, frame: TextFrame, middle: CGPoint)? = { _, _, _, _ in nil },
      lookTile: @escaping @Sendable (Cover.Look, Double) -> (image: CGImage, words: CGRect)? = { _, _ in nil }
    ) {
      self.moves = moves
      self.loops = loops
      self.drawn = drawn
      self.lookEffects = lookEffects
      self.fonts = fonts
      self.drawingKey = drawingKey
      self.trailPath = trailPath
      self.drawsTile = drawsTile
      self.apply = apply
      self.applyLook = applyLook
      self.preview = preview
      self.tile = tile
      self.lookTile = lookTile
    }

    public static let empty = TextAnimationEffectsProvider()
  }

  nonisolated(unsafe) private static var _textAnimationEffects = TextAnimationEffectsProvider.empty

  public static var textAnimationEffects: TextAnimationEffectsProvider {
    lock.lock(); defer { lock.unlock() }
    return _textAnimationEffects
  }

  public static func registerTextAnimationEffects(_ provider: TextAnimationEffectsProvider) {
    lock.lock()
    _textAnimationEffects = provider
    lock.unlock()
  }

  // MARK: - Clip Animations

  public struct ClipAnimationProvider: Sendable {
    public var extraCombos: [ClipAnimations.Combo]
    public var isBasic: @Sendable (String) -> Bool
    /// Whether a registered combo `isBasic` names shows on an upper-track clip (ClipAnimations.movesAnOverlay).
    public var movesAnOverlay: @Sendable (String) -> Bool
    public var basicComboState: @Sendable (String, Double, Double) -> ClipAnimations.State?
    public var drawMore: @Sendable (CIImage, ClipAnimations.State, CGAffineTransform, CGSize) -> CIImage?

    public init(
      extraCombos: [ClipAnimations.Combo] = [],
      isBasic: @escaping @Sendable (String) -> Bool = { _ in false },
      movesAnOverlay: @escaping @Sendable (String) -> Bool = { _ in false },
      basicComboState: @escaping @Sendable (String, Double, Double) -> ClipAnimations.State? = { _, _, _ in nil },
      drawMore: @escaping @Sendable (CIImage, ClipAnimations.State, CGAffineTransform, CGSize) -> CIImage? = { _, _, _, _ in nil }
    ) {
      self.extraCombos = extraCombos
      self.isBasic = isBasic
      self.movesAnOverlay = movesAnOverlay
      self.basicComboState = basicComboState
      self.drawMore = drawMore
    }

    public static let empty = ClipAnimationProvider()
  }

  nonisolated(unsafe) private static var _clipAnimations = ClipAnimationProvider.empty

  public static var clipAnimations: ClipAnimationProvider {
    lock.lock(); defer { lock.unlock() }
    return _clipAnimations
  }

  public static func registerClipAnimations(_ provider: ClipAnimationProvider) {
    lock.lock()
    _clipAnimations = provider
    lock.unlock()
  }

  // MARK: - External Matting / Cutout Backend

  public struct CutoutDirectRequest: Sendable {
    public let clip: URL
    public let from: Double
    public let to: Double
    public let rotate: Int
    public let natural: CGSize
    public let turn: CGAffineTransform
    public let w: Int
    public let h: Int
    public let quality: CutoutQuality
    public let decimateStep: Double?
    public let modelDirectory: URL?
    public let onPartial: (@Sendable (MaskFile.Index) -> Void)?
    public let progress: (@Sendable (Double) -> Void)?

    public init(
      clip: URL,
      from: Double,
      to: Double,
      rotate: Int,
      natural: CGSize,
      turn: CGAffineTransform,
      w: Int,
      h: Int,
      quality: CutoutQuality,
      decimateStep: Double?,
      modelDirectory: URL?,
      onPartial: (@Sendable (MaskFile.Index) -> Void)?,
      progress: (@Sendable (Double) -> Void)?
    ) {
      self.clip = clip
      self.from = from
      self.to = to
      self.rotate = rotate
      self.natural = natural
      self.turn = turn
      self.w = w
      self.h = h
      self.quality = quality
      self.decimateStep = decimateStep
      self.modelDirectory = modelDirectory
      self.onPartial = onPartial
      self.progress = progress
    }
  }

  public struct CutoutStrokeRequest: Sendable {
    public let clip: URL
    public let from: Double
    public let to: Double
    public let rotate: Int
    public let stroke: EditDocument.Stroke
    public let progress: (@Sendable (Double) -> Void)?

    public init(
      clip: URL,
      from: Double,
      to: Double,
      rotate: Int,
      stroke: EditDocument.Stroke,
      progress: (@Sendable (Double) -> Void)?
    ) {
      self.clip = clip
      self.from = from
      self.to = to
      self.rotate = rotate
      self.stroke = stroke
      self.progress = progress
    }
  }

  public struct CutoutProvider: Sendable {
    public var isAvailable: @Sendable () -> Bool
    public var makeDirect: (@Sendable (CutoutDirectRequest, MaskFile.Writer) async throws -> Int?)?
    public var trackStroke: (@Sendable (CutoutStrokeRequest) async throws -> StrokeTrack?)?

    public init(
      isAvailable: @escaping @Sendable () -> Bool = { false },
      makeDirect: (@Sendable (CutoutDirectRequest, MaskFile.Writer) async throws -> Int?)? = nil,
      trackStroke: (@Sendable (CutoutStrokeRequest) async throws -> StrokeTrack?)? = nil
    ) {
      self.isAvailable = isAvailable
      self.makeDirect = makeDirect
      self.trackStroke = trackStroke
    }

    public static let empty = CutoutProvider()
  }

  nonisolated(unsafe) private static var _cutout = CutoutProvider.empty

  public static var cutout: CutoutProvider {
    lock.lock(); defer { lock.unlock() }
    return _cutout
  }

  public static func registerCutout(_ provider: CutoutProvider) {
    lock.lock()
    _cutout = provider
    lock.unlock()
  }
}
