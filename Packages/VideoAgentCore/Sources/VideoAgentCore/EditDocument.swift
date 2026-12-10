// The edit document: what the editor or an AI's tool writes and the renderer draws. A piece's in and out are
// source-clip seconds; everything else is in timeline seconds (0 = start of the video). A photo can stand in for a
// clip in pieces/broll (in 0, out = seconds on screen); see Media.swift. Pixel boxes (crop, highlight boxes) are in
// the source's display pixels after any orientation fix.
import Foundation
import CoreGraphics

public struct EditDocument: Codable, Sendable {
  public var version = 1
  public var format = Format()
  public var clips: [String: ClipOptions] = [:]
  /// Background treatment of an original source, wherever the edit uses it. Keys are stable project clip IDs.
  public var clipBackgrounds: [String: ClipBackground] = [:]
  public var pieces: [Piece] = []
  public var broll: [BRoll] = []
  public var freezes: [Freeze] = []
  public var texts: [TextBlock] = []
  /// Stickers and other pictures laid over the video by hand, each with its time (the timeline's Stickers).
  public var overlays: [Overlay] = []
  /// Videos and photos laid over the main track by hand, each on the overlay lane with its time and its place on the
  /// frame (the timeline's Overlay). A later one is drawn in front; all of them under the texts and stickers.
  public var clipOverlays: [ClipOverlay] = []
  public var audio = AudioPlan()
  /// Seconds, for a video with no pieces: graphics only (the page paints the whole frame) over black.
  public var length: Double?
  /// Motion blur for the graphics layer: each frame is the average of this many evenly spaced captures across the
  /// frame's time (4 = the look of rendering at 4× the frame rate and blending). nil or 1: none.
  public var motionBlur: Int?
  /// Optional HyperFrames composition for the graphics layer (transparent page, timeline seconds). Drawn by WebKit
  /// over the native render whenever VidAgent is on screen, and always for the final export; WebKit can't paint
  /// in the background, so previews made while the app is backgrounded show only the native layers.
  public var graphics: GraphicsPage?
  /// The edit's captions and graphics as motion items. When the app's runtime implements the `core` it needs, the
  /// renderer draws these instead of `graphics`.
  public var motion: MotionDoc?
  /// The captions' In, Out and Loop (`captions.enter`, `exit`, `loop`: CaptionAnimations), put on the caption items as
  /// they're drawn. The rest of `captions` is the motion runtime's, already in `motion`.
  public var captions: CaptionMotions?
  /// The look of the footage (Look.swift): camera moves, transitions at cuts, the colour grade and timed effects.
  /// `style` names the preset they were made from, if any (kept for the record).
  public var moves: [Move] = []
  public var transitions: [Transition] = []
  public var grade: Grade?
  public var effects: [Effect] = []
  public var creatorEffects: [CreatorEffect] = []
  /// Filters and sets of adjustments laid over stretches of the video by hand (the timeline's filter lane:
  /// FilterBlocks.swift), back to front: a later one is applied on top.
  public var filterBlocks: [FilterBlock] = []
  /// First-class native timeline motion graphic clips (`GraphicClips.swift`), each running on its own local clock.
  public var graphicClips: [GraphicClip] = []
  public var frames: [Frame] = []        // the speaker in a box (a card, a split, an arch) over a ground, for a while
  public var cutouts: [Span] = []        // the person drawn again over "behind" graphics (text behind someone)
  public var style: String?
  /// What shows around a speaker in a box, or a zoomed-out shot: "black" (default), "blur" or a colour.
  public var background: String?
  /// The video's cover (Cover.swift): its picture in VidAgent and the image saved beside it in Photos. Not drawn in the
  /// video.
  public var cover: Cover?
  /// The colours label marks take when a mark gives none (a channel's house pair: LabelMarks), nil for VidAgent's own.
  public var markColors: MarkColors?

  public struct MarkColors: Codable, Sendable, Equatable {
    public var outline: String?, highlighter: String?
    public init(outline: String? = nil, highlighter: String? = nil) { self.outline = outline; self.highlighter = highlighter }
    public init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      outline = try? c.decodeIfPresent(String.self, forKey: .outline)
      highlighter = try? c.decodeIfPresent(String.self, forKey: .highlighter)
    }
    enum CodingKeys: String, CodingKey { case outline, highlighter }
  }

  public struct GraphicsPage: Codable, Sendable {
    public var html: String
    public init(html: String) { self.html = html }
  }

  /// `edit.motion`, kept as the JSON it came in (the runtime reads it; the app only needs a few of its fields).
  public struct MotionDoc: Codable, Sendable {
    /// The whole MotionDoc as JSON text.
    public var json: String
    /// The MAJOR of the runtime contract its items need.
    public var core: Int
    /// The ids of the items drawn under the cut-out person (`behind`).
    public var behind: Set<String>
    public var itemCount: Int

    public init(json: String) throws {
      guard let o = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else {
        throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "motion isn't an object"))
      }
      self.json = json
      core = (o["core"] as? NSNumber)?.intValue ?? 1
      let items = o["items"] as? [[String: Any]] ?? []
      itemCount = items.count
      behind = Set(items.compactMap { it in
        guard let id = it["id"] as? String, let b = it["behind"] else { return nil }
        return (b as? Bool) == true || b is String ? id : nil
      })
    }

    public init(from decoder: Decoder) throws {
      let v = try JSONValue(from: decoder)
      try self.init(json: String(decoding: try JSONEncoder().encode(v), as: UTF8.self))
    }

    public func encode(to encoder: Encoder) throws {
      try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8)).encode(to: encoder)
    }
  }

  public init() {}

  /// Lenient decoding: an edit holds only what it needs, so every section and setting is optional and falls
  /// back to its default (a plain cut is just `pieces`).
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
    format = try c.decodeIfPresent(Format.self, forKey: .format) ?? Format()
    clips = try c.decodeIfPresent([String: ClipOptions].self, forKey: .clips) ?? [:]
    clipBackgrounds = try c.decodeIfPresent([String: ClipBackground].self, forKey: .clipBackgrounds) ?? [:]
    pieces = try c.decodeIfPresent([Piece].self, forKey: .pieces) ?? []
    broll = try c.decodeIfPresent([BRoll].self, forKey: .broll) ?? []
    freezes = try c.decodeIfPresent([Freeze].self, forKey: .freezes) ?? []
    texts = try c.decodeIfPresent([TextBlock].self, forKey: .texts) ?? []
    overlays = try c.decodeIfPresent([Overlay].self, forKey: .overlays) ?? []
    clipOverlays = (try? c.decodeIfPresent([ClipOverlay].self, forKey: .clipOverlays)) ?? []   // unreadable: none, the video still renders
    audio = try c.decodeIfPresent(AudioPlan.self, forKey: .audio) ?? AudioPlan()
    graphics = try c.decodeIfPresent(GraphicsPage.self, forKey: .graphics)
    motion = try? c.decodeIfPresent(MotionDoc.self, forKey: .motion)   // unreadable: the legacy page draws it
    captions = try? c.decodeIfPresent(CaptionMotions.self, forKey: .captions)   // unreadable: captions without animations
    length = try c.decodeIfPresent(Double.self, forKey: .length)
    motionBlur = try c.decodeIfPresent(Int.self, forKey: .motionBlur)
    moves = try c.decodeIfPresent([Move].self, forKey: .moves) ?? []
    transitions = try c.decodeIfPresent([Transition].self, forKey: .transitions) ?? []
    grade = try c.decodeIfPresent(Grade.self, forKey: .grade)
    effects = try c.decodeIfPresent([Effect].self, forKey: .effects) ?? []
    creatorEffects = try c.decodeIfPresent([CreatorEffect].self, forKey: .creatorEffects) ?? []
    filterBlocks = (try? c.decodeIfPresent([FilterBlock].self, forKey: .filterBlocks)) ?? []   // unreadable: none, the video still renders
    graphicClips = (try? c.decodeIfPresent([GraphicClip].self, forKey: .graphicClips)) ?? []   // unreadable: none, the video still renders
    frames = try c.decodeIfPresent([Frame].self, forKey: .frames) ?? []
    cutouts = try c.decodeIfPresent([Span].self, forKey: .cutouts) ?? []
    style = try c.decodeIfPresent(String.self, forKey: .style)
    background = try c.decodeIfPresent(String.self, forKey: .background)
    cover = try? c.decodeIfPresent(Cover.self, forKey: .cover)     // unreadable: no cover, the video still renders
    markColors = try? c.decodeIfPresent(MarkColors.self, forKey: .markColors)
    holdLanes()
  }

  /// Each lane cut to as many as the timeline keeps of it (EditSafety.most(on:), which TimelineCut reads by too), so the
  /// video has what the timeline shows and no more. EditSafety.cleaned cuts a big edit's lanes before they're decoded;
  /// this holds whichever edit is read, however it was.
  mutating func holdLanes() {
    func hold<T>(_ list: inout [T], _ lane: String) {
      let most = EditSafety.most(on: lane)
      if list.count > most { list.removeLast(list.count - most) }
    }
    hold(&pieces, "pieces"); hold(&broll, "broll"); hold(&freezes, "freezes"); hold(&texts, "texts"); hold(&overlays, "overlays")
    hold(&clipOverlays, "clipOverlays"); hold(&moves, "moves"); hold(&transitions, "transitions"); hold(&effects, "effects")
    hold(&creatorEffects, "creatorEffects"); hold(&filterBlocks, "filterBlocks"); hold(&graphicClips, "graphicClips")
    hold(&frames, "frames"); hold(&cutouts, "cutouts"); hold(&audio.tracks, "tracks"); hold(&audio.sounds, "sounds")
  }

  public struct Format: Codable, Sendable {
    public var width = 1080, height = 1920, fps = 30
    public init() {}
    enum CodingKeys: String, CodingKey { case width, height, fps, w, h }
    public init(from decoder: Decoder) throws {   // accepts width/height or w/h
      let c = try decoder.container(keyedBy: CodingKeys.self)
      width = try c.decodeIfPresent(Int.self, forKey: .width) ?? c.decodeIfPresent(Int.self, forKey: .w) ?? 1080
      height = try c.decodeIfPresent(Int.self, forKey: .height) ?? c.decodeIfPresent(Int.self, forKey: .h) ?? 1920
      fps = try c.decodeIfPresent(Int.self, forKey: .fps) ?? 30
      // (held to a frame that can be drawn and a rate that can be played, as the timeline reads them: TimelineCut.shape(of:),
      // fps(of:). A frame a billion pixels wide or a rate of a million plans what no device finishes.)
      width = min(Self.largestSide, max(2, width)); height = min(Self.largestSide, max(2, height))
      if !(1...240).contains(fps) { fps = 30 }
    }
    /// The longest a side of the frame is read as, in pixels (four times 4K's).
    public static let largestSide = 16_384
    public func encode(to encoder: Encoder) throws {
      var c = encoder.container(keyedBy: CodingKeys.self)
      try c.encode(width, forKey: .width); try c.encode(height, forKey: .height); try c.encode(fps, forKey: .fps)
    }
  }
  public struct ClipOptions: Codable, Sendable {
    public var rotate: Int?            // extra clockwise rotation when the file's tag is wrong (0517: 270)
    public init(rotate: Int? = nil) { self.rotate = rotate }
  }
  public struct ClipBackground: Codable, Sendable, Equatable {
    /// Explicit original-source override when an older timeline-wide removal would otherwise remain active.
    public var off: Bool?
    public var background: String?
    public var pattern: String?
    public var patternColor: String?
    /// Original project photo used behind the person; it does not need its own timeline piece.
    public var image: String?
    /// On a piece (the timeline editor's Remove BG), how it's cut out: nil for Apple's cut-out (Auto), "hd" for a
    /// cut-out video (Cutout.swift). Masks made ahead are used when there are any; otherwise each frame is cut out
    /// as it's drawn. "custom": Custom removal alone: nothing is cut out, nothing is kept
    /// but what the strokes keep (Cutout.custom).
    public var cutout: String?
    /// On a piece: "person" keeps only people (a microphone or a desk in front goes too); nil keeps whatever stands
    /// out in front.
    public var subject: String?
    /// On a piece: Remove BG's brush (Custom removal), in the order painted: each keeps or takes away what it covers,
    /// following that part through the clip (Cutout.swift's StrokeTracker).
    public var strokes: [Stroke]?
    /// On a piece: Remove BG's Stroke, an outline drawn round what's kept, over what goes behind and under the
    /// cut-out (CutoutOutline). nil: none (Cancel).
    public var outline: Outline?
    /// With `background` "blur": how strongly, 1 (light) to 4 (heaviest), as Background's four Blur tiles. nil is 3,
    /// the one blur there was before them (Renderer.groundBlurSigma).
    public var blur: Int?
    /// Auto removal's Feather: how soft the cut-out's edge is, 0 (as made) to 100. nil is 0. Applied to the mask
    /// after it's made (Cutout.refined), never by making it again.
    public var feather: Double?
    /// Auto removal's Expand: grows (up to 100) or shrinks (down to -100) what's kept. nil is 0.
    public var expand: Double?
    /// Auto removal's Invert: what was kept goes, what went is kept (the background stays, the person goes). nil is off.
    public var invert: Bool?
    public init(background: String? = nil, pattern: String? = nil, patternColor: String? = nil, image: String? = nil, off: Bool? = nil,
                cutout: String? = nil, subject: String? = nil, strokes: [Stroke]? = nil, outline: Outline? = nil, blur: Int? = nil,
                feather: Double? = nil, expand: Double? = nil, invert: Bool? = nil) {
      self.background = background; self.pattern = pattern; self.patternColor = patternColor; self.image = image; self.off = off
      self.cutout = cutout; self.subject = subject; self.strokes = strokes; self.outline = outline; self.blur = blur
      self.feather = feather; self.expand = expand; self.invert = invert
    }
  }
  /// Remove BG's Stroke: a style (CutoutOutline.Style's raw values: "paper", "luminescence", "handDrawn",
  /// "straightCut", "solid", "offset", "dotted"), its colour and the style's sliders, each 0–100 (nil: the style's own).
  public struct Outline: Codable, Sendable, Equatable {
    public var style: String
    /// "#rrggbb"; nil: the style's own (Paper has no colour).
    public var color: String?
    public var size: Double?
    public var distance: Double?
    public var texture: Double?
    public var opacity: Double?
    /// Offset Stroke's Horizontal and Vertical: 50 is right behind it, 0 and 100 the furthest left and right (down and up).
    public var x: Double?
    public var y: Double?
    public init(style: String, color: String? = nil, size: Double? = nil, distance: Double? = nil, texture: Double? = nil,
                opacity: Double? = nil, x: Double? = nil, y: Double? = nil) {
      self.style = style; self.color = color; self.size = size; self.distance = distance; self.texture = texture
      self.opacity = opacity; self.x = x; self.y = y
    }
  }
  /// Change BG on a photo: a picture is the piece's `ground`, covering the frame, with the photo cut out
  /// over it (its `background` clear) and placed by its `transform`. This keeps what was there before, so taking the
  /// picture away brings it back. It draws nothing itself.
  public struct ChangeBG: Codable, Sendable, Equatable {
    /// The made picture, a photo in the video's media (the piece's ground while it's on).
    public var image: String
    /// What was round the piece, its Remove BG, its Transform and its push-in before the first Change BG.
    public var ground: ClipBackground?
    public var background: ClipBackground?
    public var transform: PieceTransform?
    public var pushIn: Double?
    public init(image: String, ground: ClipBackground? = nil, background: ClipBackground? = nil, transform: PieceTransform? = nil, pushIn: Double? = nil) {
      self.image = image; self.ground = ground; self.background = background; self.transform = transform; self.pushIn = pushIn
    }
  }
  /// A brush stroke over a cut-out piece.
  public struct Stroke: Codable, Sendable, Equatable {
    public var id: String
    /// The source second of the frame it was painted on.
    public var t: Double
    /// true: takes away what it covers (Erase); nil: keeps it (Keep).
    public var erase: Bool?
    /// The brush's width, a share of the upright frame's width.
    public var size: Double
    /// Where it went: [x, y], shares of the upright frame (0, 0 its top left).
    public var points: [[Double]]
    /// Quick brush and Quick erase: the outline of the whole thing the scribble snapped to (QuickBrush), closed loops
    /// filled even-odd, as shares of the upright frame; painted in place of the scribble. nil: the brush as painted.
    /// An outline with no scribble (`points` empty: one traced by an AI) is exact (`isOutline`): painted as given, sharp,
    /// moved by its track when it's followed, and never
    /// worked out again on each frame as Quick brush's is (StrokeShapes).
    public var fill: [[[Double]]]?
    /// false: pinned. It's never followed through the clip (no StrokeTracker job, and a track from before is ignored), so
    /// it stays where it was painted on every frame: for something that doesn't move (a microphone on a stand), whose
    /// plain edge a followed stroke can slide along. nil: followed, as every stroke was before.
    public var follow: Bool?
    public init(id: String = String(UUID().uuidString.prefix(8)).lowercased(), t: Double, erase: Bool? = nil, size: Double, points: [[Double]],
                fill: [[[Double]]]? = nil, follow: Bool? = nil) {
      self.id = id; self.t = t; self.erase = erase; self.size = size; self.points = points; self.fill = fill; self.follow = follow
    }
    /// Whether it's followed through the clip (StrokeTracker): every stroke but a pinned one (`follow` false).
    public var follows: Bool { follow != false }
    /// An exact outline: a `fill` with no scribble round it, painted exactly as given (never snapped or worked out again).
    public var isOutline: Bool { fill?.isEmpty == false && points.isEmpty }
    /// Quick brush's keep stroke (a scribble and the outline it snapped to): its shape is worked out again on each frame
    /// it's followed through (StrokeShapes). Quick erase's isn't, nor an exact outline's.
    public var reshapes: Bool { erase != true && fill?.isEmpty == false && !points.isEmpty }
  }
  public struct Rect: Codable, Sendable, Equatable {
    public var x: Double, y: Double, w: Double, h: Double
    public var cg: CGRect { CGRect(x: x, y: y, width: w, height: h) }
    public init(x: Double, y: Double, w: Double, h: Double) { self.x = x; self.y = y; self.w = w; self.h = h }
    public init(_ r: CGRect) { self.init(x: r.minX, y: r.minY, w: r.width, h: r.height) }
  }
  /// Stereo channel routing for single-ear lav/shotgun recordings (e.g., Fill right with left).
  public enum AudioChannelMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case fillRightWithLeft
    case fillLeftWithRight
    case swap
    case mono
    /// The ones the Channels menu offers: those the preview and the saved video play. The other two stay only so an
    /// edit saved with one still opens; nothing but the meter ever read them.
    public static let offered: [AudioChannelMode] = [.fillRightWithLeft, .fillLeftWithRight]
    public var id: String { rawValue }
    public var title: String {
      switch self {
      case .fillRightWithLeft: return "Fill right with left"
      case .fillLeftWithRight: return "Fill left with right"
      case .swap: return "Swap left & right"
      case .mono: return "Mix to mono"
      }
    }
  }

  public struct Piece: Codable, Sendable {
    public var clip: String
    public var `in`: Double
    public var out: Double
    public var crop: Rect?             // default: centred crop to the output aspect; another shape fits with bars (Framing)
    public var tilt: Double?
    public var gainDb: Double?         // extra gain on top of per-clip levelling; <= -60 mutes before normalization
    public var grade: Grade?           // on top of the edit's grade
    public var speed: Double?          // playback speed, 0.1–100 (default 1): the piece lasts (out - in) / speed, pitch kept
    public var changePitch: Bool?      // Change audio pitch: true lets the sound's pitch follow the speed (2x an octave up)
    public var voiceFilter: String?    // Audio effects: a voice filter on its sound, after its speed (VoiceFilters; a clip overlay's and a sound's too)
    public var curve: SpeedCurve?      // Speed › Curve: the speed changing along it (in place of `speed`, which then holds its average)
    public var velocity: VelocityEffect?   // Speed › Velocity effects: a look on each beat (its speed is `curve`, made from the same beats)
    public var quality: Quality?       // Video quality: enhance, denoise, stabilize, optical flow, super resolution, flicker
    public var background: ClipBackground?   // Remove BG: the piece cut out (cutout, subject) over a background
    public var pushIn: Double?         // a photo's slow push-in over the shot: nil for the default 7 %, 0 to hold still (placed by hand)
    public var transform: PieceTransform?   // Transform: flipped, turned, placed and sized on the frame
    public var ground: ClipBackground?  // Background: what shows round it, a colour or "blur" (background) or a photo (image)
    public var opacity: Double?         // 0…1, fading to what's behind it
    public var chroma: Chroma?          // Chroma key: a colour taken out of it (ChromaKey)
    public var enter: ClipMotion?, exit: ClipMotion?   // Animations: how it comes in and goes out (ClipAnimations)
    public var combo: String?           // Animations › Combo: one animation over its whole length in place of `enter` and `exit` (ClipAnimations.combos)
    public var changeBG: ChangeBG?      // Change BG: the made picture behind it (its `ground`), and what was there before
    public var mask: ShapeMask?         // Mask: a shape it shows through (ShapeMasks), what's behind it showing elsewhere
    public var smooth: String?          // Smooth slow-mo: in-between frames where it's slowed, "blend" (Faster process) or "flow" (Better quality)
    public var beatMarks: BeatMarks?    // Beats: marks on its footage (BeatMarks.swift); never drawn or heard, so never in a render's key
    public var motionBlur: MotionBlur?  // Motion blur: its footage smeared along how it moves (MotionBlur.swift); never on a photo
    public var keyframes: [Keyframe]?   // Keyframes: place, size, turn and Opacity at moments of its footage (Keyframes.swift)
    public var reframe: AutoReframe?    // Auto reframe: a crop of the edit's shape following the person (AutoReframe.swift), over `crop`
    public var ownCrop: JSONValue?      // the crop the person set and the edit's shape then (OwnCrop, read by TimelineCut alone): kept as written, so a bad one never stops the edit opening
    public var reverse: Bool?           // Reverse: its footage plays backwards, from `out` to `in`, picture and sound (ReversedFootage.swift)
    public var frozen: Frozen?          // the timeline's Freeze: the clip and moment this photo piece is a still of (an HDR save draws it from there)
    public var disabled: Bool?          // Deactivate clip (V): hidden from video & muted in audio while kept in place on the timeline
    public var channelMode: AudioChannelMode?   // Stereo channel routing (Fill right with left, etc.)
    public var normalizeDb: Double?
    /// Label marks on a photo (a Freeze's still or any photo): outlines and highlighters placed in its own pixels and
    /// drawn through its crop, Transform, keyframes and push-in (LabelMarks); `at` and `to` are seconds into the piece.
    public var highlights: [Highlight]?

    /// Whether it plays backwards (Reverse). A photo never does.
    public var reversed: Bool { reverse == true }
    /// The footage `g` seconds into it as it plays (its speed and curve aside): forwards from `in`, or reversed back from `out`.
    public func played(_ g: Double) -> Double { reversed ? out - g : `in` + g }
    /// How far into its footage, as it plays, source time `s` is (played's inverse): seconds from `in`, or reversed from `out`.
    public func playedOffset(_ s: Double) -> Double { reversed ? out - s : s - `in` }

    /// A speed curve's speeds (Speed › Curve, Velocity effects): 0.1x to 10x.
    public static let speeds = 0.1...10.0
    /// Speed › Normal's speeds: 0.1x to 100x.
    public static let rates = 0.1...100.0
    /// The speed as played: 1 when unset, within `rates`.
    public var rate: Double { min(Self.rates.upperBound, max(Self.rates.lowerBound, speed ?? 1)) }
    /// Smooth slow-mo, when it's on and the piece is slowed somewhere (only there are frames made between others).
    public var smoothing: SmoothSlowMo? { slowed ? smooth.flatMap(SmoothSlowMo.init(rawValue:)) : nil }
    /// Whether its sound's pitch follows its speed (Change audio pitch); at normal speed nothing changes either way.
    public var pitchFollowsSpeed: Bool { changePitch == true }
    /// Its speed curve, when it has a usable one: then it, not `speed`, times the piece.
    public var curved: SpeedCurve? { curve?.knots == nil ? nil : curve }
    /// Whether it plays at normal speed all along.
    public var normalSpeed: Bool { curved == nil && rate == 1 }
    /// Whether it's slowed anywhere (Optical flow blends frames there).
    public var slowed: Bool { curved.map { $0.range.lowerBound < 1 } ?? (rate < 1) }
    /// Seconds on the timeline.
    public var length: Double { curved.map { $0.length(span: out - `in`) } ?? (out - `in`) / rate }
    /// The source time `t` seconds into the piece on the timeline (a reversed piece's mirrored: its last frame first).
    public func source(at t: Double) -> Double { played(curved.map { $0.source(at: t, span: out - `in`) } ?? t * rate) }
    /// The timeline seconds into the piece at which source time `s` shows.
    public func timeline(of s: Double) -> Double { playedTimeline(playedOffset(s)) }
    /// The timeline seconds into the piece at which the footage `g` seconds into it as it plays shows (through its speed
    /// or curve; the same either way round).
    public func playedTimeline(_ g: Double) -> Double { curved.map { $0.timeline(of: g, span: out - `in`) } ?? g / rate }
  }
  /// The crop the person (or the AI) set on a piece, and the edit's width and height then: when the edit's shape changes
  /// (Auto reframe's ✓) the piece's `crop` is refitted from this, not from the last refit, so going back gives it back
  /// exactly. Nothing draws it.
  public struct OwnCrop: Codable, Sendable, Equatable {
    public var x: Double, y: Double, w: Double, h: Double
    public var width: Int, height: Int
    public init(x: Double, y: Double, w: Double, h: Double, width: Int, height: Int) {
      self.x = x; self.y = y; self.w = w; self.h = h; self.width = width; self.height = height
    }
    public var rect: CGRect { CGRect(x: x, y: y, width: w, height: h) }
    /// Numbers that make a crop: a size, a box with room, inside any sensible picture.
    public var valid: Bool {
      [x, y, w, h].allSatisfy { $0.isFinite && abs($0) < 1e6 } && w > 0 && h > 0 && width > 1 && height > 1 && width < 100_000 && height < 100_000
    }
  }
  /// A piece flipped, turned, placed and sized on the frame (Transform), after its crop (Framing.placement).
  public struct PieceTransform: Codable, Sendable, Equatable {
    public var mirror: Bool?           // flipped left to right
    public var turns: Int?             // quarter turns clockwise, 1…3, the picture refitted to the frame
    public var x: Double?, y: Double?  // the edit's pixels from where it sits, right and down
    public var zoom: Double?           // its size: 1 as it sits
    public var rotate: Double?         // degrees clockwise
    public init() {}
    public var isEmpty: Bool {
      mirror != true && ((turns ?? 0) % 4 + 4) % 4 == 0 && (x ?? 0) == 0 && (y ?? 0) == 0 && (zoom ?? 1) == 1 && (rotate ?? 0) == 0
    }
  }
  /// A cutaway. Full frame by default (it replaces the speaker); with a `layout` or `box` it sits in a box over
  /// the speaker (a split screen, a card, picture-in-picture), coming in and out with `enter` / `exit`.
  public struct BRoll: Codable, Sendable {
    public var clip: String
    public var srcIn: Double
    public var from: Double, to: Double
    public var crop: Rect?
    public var layout: String?         // full | top | bottom | left | right | card | pip | circle | wide
    public var box: Rect?              // or an exact box, output pixels from the top-left
    public var radius: Double?
    public var border: Border?
    public var shadow: Bool?
    public var tilt: Double?           // degrees, clockwise
    public var zoom: [Double]?         // Ken Burns inside the box: [start, end] (also for a full-frame B-roll)
    public var grade: Grade?
    public var enter: LayerMotion?, exit: LayerMotion?
    public var shape: String?          // rect | rounded | circle | arch | slant | slantLeft
    public var backing: [Backing]?     // coloured cards stacked behind it
    public var under: String?          // what happens to the speaker behind it: "blur" | "dim"
    public var glass: Bool?            // on a frosted-glass panel
    public var sticker: Bool?          // the subject lifted out of it, a white edge, like a photo sticker
    public var trail: Int?             // echoes of the card where it just was, fading (a dragged window)
  }
  /// A still the timeline's Freeze made (a photo piece): the clip and footage second it's a frame of, and the still's
  /// own photo id. An HDR save draws the still from the clip's HDR frame there (brighter than white kept, as the
  /// footage either side of it), where the photo is ordinary colour; only while the piece shows that same photo, so
  /// a piece given another picture since draws its own.
  public struct Frozen: Codable, Sendable, Equatable {
    public var clip: String
    public var t: Double
    public var still: String
    public init(clip: String, t: Double, still: String) { self.clip = clip; self.t = t; self.still = still }
    /// (a field missing or of the wrong kind never stops the edit opening: it matches no still, so the photo is drawn)
    public init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      clip = (try? c.decodeIfPresent(String.self, forKey: .clip)) ?? ""
      t = (try? c.decodeIfPresent(Double.self, forKey: .t)) ?? 0
      still = (try? c.decodeIfPresent(String.self, forKey: .still)) ?? ""
    }
    enum CodingKeys: String, CodingKey { case clip, t, still }
  }
  public struct Still: Codable, Sendable {
    public var clip: String?           // a frame of a clip at t (a photo: the photo itself)...
    public var t: Double?
    public var file: String?           // ...or an image file
    public init(clip: String? = nil, t: Double? = nil, file: String? = nil) { self.clip = clip; self.t = t; self.file = file }
  }
  public struct Camera: Codable, Sendable {
    public var x: Double, y: Double, scale: Double   // still pixel (0,0) lands at (x, y) in the frame, scaled by `scale`
  }
  /// A mark on a still: on a freeze (`at`/`to` timeline seconds) or a photo piece (`at`/`to` seconds into it), placed in
  /// the still's own pixels (LabelMarks draws it).
  public struct Highlight: Codable, Sendable, Equatable {
    /// Marker and oval: a freeze's first marks; outline (a rounded box, stroke only) and highlighter (a band laid on with
    /// a multiply): the label marks (LabelMarks.swift)
    public enum Kind: String, Codable, Sendable { case oval, marker, outline, highlighter }
    public var kind: Kind
    public var at: Double?             // when the draw-on starts (before the freeze or piece = already drawn); default: 0.3 s in
    public var to: Double?             // when it's gone, fading out over the 0.2 s before; default: the freeze's or piece's end
    public var box: [Double]?          // [x0, y0, x1, y1] in still pixels…
    public var words: String?          // …or the printed words to find on the still ("RAW HONEY"); the renderer reads the still
    public var near: [Double]?         // when the words are printed more than once: the [x, y] still pixel to pick near…
    public var nearWords: String?      // …or words printed beside the right copy ("INGREDIENTS"; written as `near`)
    /// Where `words` were found on the still's text (the analysis' reading, in still pixels), a box per line: what a
    /// photo piece's mark is drawn at when it has no `box`, so the preview and the saved video agree.
    public var found: [[Double]]?
    public var color: String?          // "#rrggbb"; default: the kind's (or the edit's markColors)
    public var opacity: Double?        // 0…1; default 1 (a highlighter 0.45)
    public var pad: Double?            // room round the words, a share of a line's height; default the kind's
    public var enter: String?          // wipe | pop | fade | draw | none; default: a highlighter wipes, an outline pops
    enum CodingKeys: String, CodingKey { case kind, at, to, box, words, near, found, color, opacity, pad, enter }
    public init(kind: Kind, at: Double? = nil, to: Double? = nil, box: [Double]? = nil, words: String? = nil, near: [Double]? = nil,
                nearWords: String? = nil, found: [[Double]]? = nil, color: String? = nil, opacity: Double? = nil, pad: Double? = nil, enter: String? = nil) {
      self.kind = kind; self.at = at; self.to = to; self.box = box; self.words = words; self.near = near; self.nearWords = nearWords
      self.found = found; self.color = color; self.opacity = opacity; self.pad = pad; self.enter = enter
    }
    /// (a field of the wrong kind is left out rather than stopping the edit opening; a kind this build doesn't know is a marker)
    public init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      kind = (try? c.decodeIfPresent(Kind.self, forKey: .kind)) ?? .marker
      at = try? c.decodeIfPresent(Double.self, forKey: .at)
      to = try? c.decodeIfPresent(Double.self, forKey: .to)
      box = try? c.decodeIfPresent([Double].self, forKey: .box)
      words = (try? c.decodeIfPresent(String.self, forKey: .words)) ?? (try? c.decodeIfPresent([String].self, forKey: .words))?.joined(separator: " ")
      near = try? c.decodeIfPresent([Double].self, forKey: .near)
      nearWords = near == nil ? (try? c.decodeIfPresent(String.self, forKey: .near)) : nil
      found = try? c.decodeIfPresent([[Double]].self, forKey: .found)
      color = try? c.decodeIfPresent(String.self, forKey: .color)
      opacity = try? c.decodeIfPresent(Double.self, forKey: .opacity)
      pad = try? c.decodeIfPresent(Double.self, forKey: .pad)
      enter = try? c.decodeIfPresent(String.self, forKey: .enter)
    }
    public func encode(to encoder: Encoder) throws {
      var c = encoder.container(keyedBy: CodingKeys.self)
      try c.encode(kind, forKey: .kind)
      try c.encodeIfPresent(at, forKey: .at); try c.encodeIfPresent(to, forKey: .to)
      try c.encodeIfPresent(box, forKey: .box); try c.encodeIfPresent(words, forKey: .words)
      if let near { try c.encode(near, forKey: .near) } else { try c.encodeIfPresent(nearWords, forKey: .near) }
      try c.encodeIfPresent(found, forKey: .found); try c.encodeIfPresent(color, forKey: .color)
      try c.encodeIfPresent(opacity, forKey: .opacity); try c.encodeIfPresent(pad, forKey: .pad); try c.encodeIfPresent(enter, forKey: .enter)
    }
  }
  public struct Freeze: Codable, Sendable {
    public var still: Still
    public var from: Double, to: Double
    public var highlights: [Highlight]
    /// nil = auto: frame the highlights around (width/2, focusY), push in by `pushIn` over the freeze,
    /// fill the frame when the zoom allows, otherwise float over a blurred copy.
    public var cameraFrom: Camera?, cameraTo: Camera?
    public var focusY: Double?         // default 760 on 1920-high output (above the text zone)
    public var pushIn: Double?         // default 0.07
    public var photo: Bool?            // made from a photo piece: framed as a photo (see Renderer.camera)
    public var piece: Bool?            // that photo is on the main track: shown whole on the edit's background
    public var frozen: Frozen?         // that photo is a still the timeline's Freeze made (its piece's `frozen`)
    enum CodingKeys: String, CodingKey { case still, from, to, highlights, cameraFrom, cameraTo, focusY, pushIn, photo, piece, frozen }
    init(photo clip: String, from: Double, to: Double, piece: Bool? = nil, pushIn: Double? = nil, frozen: Frozen? = nil) {
      still = Still(clip: clip); self.from = from; self.to = to; highlights = []; photo = true; self.piece = piece; self.pushIn = pushIn
      self.frozen = frozen
    }
    public init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      still = try c.decode(Still.self, forKey: .still)
      from = try c.decode(Double.self, forKey: .from); to = try c.decode(Double.self, forKey: .to)
      highlights = try c.decodeIfPresent([Highlight].self, forKey: .highlights) ?? []
      cameraFrom = try c.decodeIfPresent(Camera.self, forKey: .cameraFrom); cameraTo = try c.decodeIfPresent(Camera.self, forKey: .cameraTo)
      focusY = try c.decodeIfPresent(Double.self, forKey: .focusY); pushIn = try c.decodeIfPresent(Double.self, forKey: .pushIn)
      photo = try c.decodeIfPresent(Bool.self, forKey: .photo)
      piece = try c.decodeIfPresent(Bool.self, forKey: .piece)
      frozen = try? c.decodeIfPresent(Frozen.self, forKey: .frozen)
    }
  }
  public struct TextBlock: Codable, Sendable {
    public var lines: [String]         // same-size lines; they merge into one label shape
    public var size: Double            // font px
    public var top: Double             // px from the top of the frame
    public var from: Double, to: Double
    public var delay: Double?          // entrance delay after `from`
    // the look (the timeline's Text › Style; Graphics.textBlock draws it): nil for the label in Schibsted
    // Grotesk, centred
    public var font: String?           // one of Graphics.textFonts' names
    public var color: String?          // "#rrggbb": the label's (its words black or white to read on it), else the words'
    public var style: String?          // Graphics.TextStyle: label (nil), plain, outline, shadow
    public var align: String?          // left, center (nil), right
    public var edge: String?           // "#rrggbb": the outline's (outline) or the shadow's (shadow) colour; nil, the default
    public var x: Double?              // px of the frame sideways from where its alignment puts it; nil for 0
    public var rotate: Double?         // degrees clockwise about the words' middle; nil for 0
    // how it comes in, goes out and loops (nil: the rise and fade every text had before these)
    public var enter: TextMotion?
    public var exit: TextMotion?
    public var loop: TextMotion?
    // a richer look (Cover.Look, drawn by CoverText), which takes over from style, color and edge when it's set; how see-through
    public var look: Cover.Look?
    public var opacity: Double?
    // a shape behind the words (Bubbles) and whether it's mirrored
    public var bubble: String?
    public var bubbleFlip: Bool?
    // its type (Styles › Curve, Spacing, Bold italic) and words styled on their own, drawn by CoverText; nil for none
    public var typography: Typography?
    // Its place among everything drawn over the main track; nil: where texts always were, over the overlay clips
    // (one that isn't a whole number: none, LayerPlace)
    @LayerPlace public var layer: Int? = nil
    // A caption made from a script or a subtitle file: drawn as any text; the video goes on to its end when it runs past
    // the main track's (`duration`)
    public var caption: Bool? = nil
    // font px at which lines wrap to the frame when scaled via Basic › Zoom or pinch; nil wraps at `size` up to Graphics.wrapsUpTo
    public var wrapSize: Double? = nil
    // Keyframes: its place, size, turn and Opacity at moments of its own time (seconds from `from`), each value its own
    // field: x its x, y its top, zoom its size, rotate, opacity (Keyframes.swift); nil for none
    public var keyframes: [Keyframe]? = nil
    /// Optional blend mode (OverlayBlend's raw value, e.g. "difference" for inverted colours against the video under it).
    public var blend: String? = nil
  }
  /// A picture laid over the video for a while (a cover layer's fields, with a time): a sticker's address or a media clip.
  public struct Overlay: Codable, Equatable, Sendable {
    public var image: String
    /// Its middle (shares of the frame) and its width (a share of the frame's).
    public var x: Double, y: Double, size: Double
    public var rotate: Double?, flipX: Bool?, flipY: Bool?, opacity: Double?
    public var from: Double, to: Double
    /// A picture of the person's own with its background taken out (Remove BG).
    public var cutout: Bool?
    /// A drawing (Draw): no picture, these strokes (their points shares of this item's box) in a box this wide for its height.
    public var strokes: [DrawStroke]?
    public var aspect: Double?
    /// How it comes in, goes out and loops (StickerAnimations: an In's and an Out's `dur` its length, a Loop's its time
    /// round); nil for none, as stickers always were.
    public var enter: TextMotion?
    public var exit: TextMotion?
    public var loop: TextMotion?
    /// Its place among everything drawn over the main track; nil: where stickers always were, over the texts (one
    /// that isn't a whole number: none, LayerPlace).
    @LayerPlace public var layer: Int? = nil
    /// A plain shape (Stickers › Shapes, ShapeStickers.swift): no picture, this shape drawn in a box `aspect` as wide as
    /// it's tall.
    @LenientShape public var shape: StickerShape? = nil
    /// Keyframes: its middle, size, turn and Opacity at moments of its own time (seconds from `from`), as an overlay
    /// clip's values are (x, y its middle, zoom its size); nil for none.
    public var keyframes: [Keyframe]?
    public init(image: String, x: Double, y: Double, size: Double, from: Double, to: Double, rotate: Double? = nil, flipX: Bool? = nil, flipY: Bool? = nil, opacity: Double? = nil, cutout: Bool? = nil,
                strokes: [DrawStroke]? = nil, aspect: Double? = nil, enter: TextMotion? = nil, exit: TextMotion? = nil, loop: TextMotion? = nil, layer: Int? = nil, shape: StickerShape? = nil,
                keyframes: [Keyframe]? = nil) {
      self.image = image; self.x = x; self.y = y; self.size = size; self.from = from; self.to = to
      self.rotate = rotate; self.flipX = flipX; self.flipY = flipY; self.opacity = opacity; self.cutout = cutout
      self.strokes = strokes; self.aspect = aspect; self.enter = enter; self.exit = exit; self.loop = loop; self.layer = layer; self.shape = shape
      self.keyframes = keyframes
    }
  }

  /// One of a text's animations: "none", or a kind drawn by Graphics.textState; `dur` seconds for In and Out, `speed` for Loop.
  /// A video or photo over the main track (the timeline's Overlay): `clip` from source second `in` to `out` (a photo: 0
  /// to how long it shows), on the timeline from `from` for that long (a video at another `speed`: that much shorter or
  /// longer), in a box placed as a sticker's is. A video's sound plays with the pieces' (`gainDb` on top of its
  /// levelling; <= -60 mutes). It takes a piece's own tools: Speed, Animations (`enter`, `exit`),
  /// Adjust and Filters (`grade`), Crop and Mask, each drawn on its own picture (ClipOverlayPictures).
  public struct ClipOverlay: Codable, Equatable, Sendable {
    public var clip: String
    public var `in`: Double, out: Double
    public var from: Double
    /// Its middle (shares of the frame) and its width (a share of the frame's): the width of the part it shows (`crop`).
    public var x: Double, y: Double, size: Double
    public var rotate: Double?, flipX: Bool?, opacity: Double?
    public var gainDb: Double?
    public var preMuteGainDb: Double?   // the volume a muted overlay comes back to (TimelineCut keeps it)
    public var normalizeDb: Double?
    /// How it mixes with the picture under it (OverlayBlend, the timeline's Blend): nil, or a name this build doesn't
    /// know, simply covers it.
    public var blend: String?
    /// Speed: how fast a video's footage plays, 0.1–100 (nil: 1), its pitch kept. A photo has none. With a `curve` it
    /// holds the curve's average, for what doesn't know curves.
    public var speed: Double?
    /// Animations: how it comes in and goes out (ClipAnimations), about its own middle.
    public var enter: ClipMotion?, exit: ClipMotion?
    /// Animations › Combo: one animation over its whole length in place of `enter` and `exit` (ClipAnimations.combos).
    public var combo: String?
    /// Adjust and Filters: its own grade (the edit's isn't on it).
    public var grade: Grade?
    /// Crop: the part of its upright picture it shows, in the clip's own pixels; nil for all of it.
    public var crop: Rect?
    /// Mask: a shape it shows through (ShapeMasks), its numbers shares of the picture as cropped.
    public var mask: ShapeMask?
    /// Remove BG: cut out as a piece is (Auto or HD, Only people, Custom removal's strokes, a Stroke round it), what's
    /// taken away showing the picture under it (`background`, `pattern` and `image`, what goes behind a piece, aren't
    /// drawn on an overlay). Nil, or `off`, for none.
    public var background: ClipBackground?
    /// Keyframes: its place, size, turn and Opacity at moments of its footage (Keyframes.swift: `x` and `y` its middle,
    /// `zoom` its size, as its own fields are), moving between them; nil or empty for none.
    public var keyframes: [Keyframe]?
    /// Its place among everything drawn over the main track; nil: by its place in the list, under the texts.
    public var layer: Int?
    /// A Freeze's still lifted onto the lane (Overlay): the clip and moment it's a frame of, as its piece's
    /// `frozen` was. An HDR save draws it from the clip's HDR frame there while it shows that same still. Nil for none.
    public var frozen: Frozen?
    /// Label marks on a photo overlay (a freeze moved onto the lane, or any photo there), a photo
    /// piece's: in its still's own pixels, `at` and `to` seconds into the overlay, drawn on its picture (LabelMarks). Nil
    /// for none; a video overlay's are never drawn.
    public var highlights: [Highlight]?
    /// Video quality: a piece's (Enhance quality, Reduce image noise, Stabilize, Super resolution, Remove flickers; not
    /// Optical flow), on its own whole picture before its Crop. Nil for none.
    public var quality: Quality?
    /// Crop's Rotate: degrees clockwise its picture turns inside its crop, as a piece's `tilt` (the box stays as it
    /// is; the overlay itself turns with `rotate`). Nil for none.
    public var tilt: Double?
    /// Audio effects: a voice filter on its sound, as a sound's on the audio lane (VoiceFilters.all's ids, and
    /// VoiceFilters.characters' made on the device; an AI character isn't on an overlay). Nil for none, and on a photo.
    public var voiceFilter: String?
    /// Its name, which an effect on it alone names: given when one is put on it, kept by both halves of a split (the
    /// effect plays on whichever shows), not by a duplicate. Nil for none.
    public var id: String?
    /// Speed's Change audio pitch: its sound's pitch follows its speed, as a piece's; nil or false keeps the pitch.
    public var changePitch: Bool?
    /// Motion blur: its footage smeared along how it moves, as a piece's (MotionBlur.swift), drawn on its whole
    /// frame before its Video quality and Crop. Nil for none, and on a photo.
    public var motionBlur: MotionBlur?
    /// Speed › Curve: its speed changing along its footage, as a piece's `curve`, in place of `speed`. Nil, or one
    /// with no usable point, for none.
    public var curve: SpeedCurve?
    /// Speed › Velocity effects: a look on each beat, as a piece's `velocity` (its speed is `curve`, made from the same
    /// beats), drawn on the overlay's own picture. Nil, or a look this build doesn't know, for none.
    public var velocity: VelocityEffect?
    /// Smooth slow-mo: in-between frames where it's slowed, as a piece's `smooth`: "blend" (Faster process) or "flow"
    /// (Better quality), made in the saved video. Nil for none.
    public var smooth: String?
    /// Beats: marks on a video overlay's footage, as a piece's `beatMarks` (BeatMarks.swift;
    /// ClipOverlayBeats.swift). Never drawn or heard, so never in a render's key. Nil for none; a photo has none.
    public var beatMarks: BeatMarks?
    /// Auto reframe: a video overlay's crop following the main person, as a piece's `reframe` (its path in the clip's
    /// upright pixels, its Camera moving speed). `crop` is then the box of the shape picked, where it is at the overlay's
    /// first frame: its size and shape are the box's on the frame, and its middle follows the path
    /// (`cropped(at:whole:)`). Never with Crop's Rotate. Nil for none; nothing on a photo, or with no crop.
    public var reframe: AutoReframe?
    /// Reverse: a video overlay's footage plays backwards, from `out` to `in`, picture and sound, as a piece's `reverse`
    /// (its picture read from a reversed copy, ReversedFootage). At one speed: with a curve or a velocity effect it plays
    /// forwards (`reversed`). Nil for forwards.
    public var reverse: Bool?
    /// Chroma key: a colour taken out of its own picture, as a piece's `chroma` (ChromaKey), on its whole frame before
    /// its Remove BG, Crop, grade and Mask; what's taken out shows the picture under it. Its sliders can change along its
    /// keyframes (Keyframe.chroma), as a piece's. Nil for none.
    public var chroma: Chroma?
    /// Deactivated clip (`V` shortcut): hidden from video & muted in audio while kept in place on the timeline.
    public var disabled: Bool?
    /// Stereo channel routing (e.g., Fill right with left).
    public var channelMode: AudioChannelMode?
    /// The transition into it from the overlay that ends where it starts (on its row), as a cut's on the main
    /// track. Nil for none.
    public var transition: OverlayTransition?
    /// Its card look, as a boxed B-roll's (Look.swift boxedCard), so a B-roll with one moves onto
    /// the lane looking the same: a coloured edge `border.width` of the edit's pixels round its shape (its picture's own
    /// outline grown that much: square corners on a plain box, as a B-roll's), and a drop shadow (`shadow`: black at
    /// 0.45, 14 px lower, blurred 22) under both, in its own shape. Measured at its size on the frame at that moment, they
    /// turn, flip, grow and fade with it (ClipOverlayPictures.carded). Nil for none.
    public var border: Border?
    public var shadow: Bool?
    /// Coloured cards stacked behind it (a B-roll's `backing`: scrapbook stacks), each in its shape, moved by its `offset`
    /// (the edit's pixels, right and down; 18, 18 when none) and turned `tilt` degrees about its middle; the last one
    /// listed sits nearest it. Between its shadow and its border (ClipOverlayPictures.cardSurround). Nil for none.
    public var backing: [Backing]?
    /// On a frosted-glass pane (a B-roll's `glass`): the picture under it blurred and lightened in a rounded box 28 px
    /// bigger than it each way (its corners its own Round corners and 20 px more; 44 with none), with a pale rim and a
    /// sheen, as Renderer.compose puts one behind a B-roll card. Where it rests, upright: not turned with it, nor moved
    /// by its In or Out, there the whole time it shows. Nil for none.
    public var glass: Bool?
    /// A zoom inside its box (a boxed B-roll's `zoom`, Ken Burns): its picture scaled about its box's middle by these
    /// steps, evenly along its length (LookMath.along, linear: [1, 1.1] pushes in a tenth), the box itself staying as it
    /// is, as boxedCard zooms a card's picture. A keyframe's `zoom` sizes the whole overlay instead. 1 or more each (one
    /// below 1 is held at 1: it would show past its crop). Nil for none.
    public var innerZoom: [Double]?
    /// Its trail (a B-roll's `trail`, a dragged window): this many echoes of it where it was 0.07 s, 0.14 s … earlier (its
    /// In or Out, its keyframes), the same picture, each dimmed as well as thinned to 0.55 to the power of how far back,
    /// under it; seen while it moves. 1 to 8; nil for none.
    public var trail: Int?
    /// A photo sticker's edge round it (a B-roll's `sticker`, with its Remove BG cutting the subject out): its outline in
    /// white grown 10 px all round, and under that the sticker's shadow, that edge in black at 0.4, 6 px right and 10 px
    /// lower, blurred 10, as LookMore.sticker draws one; over its border and drop shadow if it has those. Nil for none.
    public var sticker: Bool?
    /// What happens to the speaker behind it while it's up (a B-roll's `under`): "blur" (blurred up to 22 px) or "dim"
    /// (down to 0.3 of its light), coming on over its In (0.3 s with none) and going over its Out (0.2 s), drawn on the
    /// main track's picture before the effects and the overlays, as Renderer.compose does a B-roll card's; of several
    /// up at once, the one furthest from its ends. Nil, or a word this build doesn't know, for none.
    public var under: String?
    public init(clip: String, in a: Double, out b: Double, from: Double, x: Double, y: Double, size: Double, rotate: Double? = nil, flipX: Bool? = nil,
                opacity: Double? = nil, gainDb: Double? = nil, blend: String? = nil, speed: Double? = nil, enter: ClipMotion? = nil, exit: ClipMotion? = nil,
                grade: Grade? = nil, crop: Rect? = nil, mask: ShapeMask? = nil, background: ClipBackground? = nil, keyframes: [Keyframe]? = nil, layer: Int? = nil, frozen: Frozen? = nil,
                quality: Quality? = nil, tilt: Double? = nil, changePitch: Bool? = nil, voiceFilter: String? = nil, motionBlur: MotionBlur? = nil, id: String? = nil,
                curve: SpeedCurve? = nil, velocity: VelocityEffect? = nil, smooth: String? = nil, beatMarks: BeatMarks? = nil, reframe: AutoReframe? = nil, reverse: Bool? = nil, combo: String? = nil, chroma: Chroma? = nil,
                disabled: Bool? = nil, channelMode: AudioChannelMode? = nil, border: Border? = nil, shadow: Bool? = nil, backing: [Backing]? = nil, glass: Bool? = nil, innerZoom: [Double]? = nil, trail: Int? = nil, sticker: Bool? = nil, under: String? = nil) {
      self.clip = clip; self.in = a; self.out = b; self.from = from; self.x = x; self.y = y; self.size = size
      self.rotate = rotate; self.flipX = flipX; self.opacity = opacity; self.gainDb = gainDb; self.blend = blend
      self.speed = speed; self.enter = enter; self.exit = exit; self.grade = grade; self.crop = crop; self.mask = mask; self.background = background
      self.keyframes = keyframes; self.layer = layer; self.frozen = frozen; self.quality = quality; self.tilt = tilt; self.changePitch = changePitch; self.voiceFilter = voiceFilter
      self.motionBlur = motionBlur; self.id = id; self.curve = curve; self.velocity = velocity; self.smooth = smooth
      self.beatMarks = beatMarks; self.reframe = reframe; self.reverse = reverse; self.combo = combo; self.chroma = chroma
      self.disabled = disabled; self.channelMode = channelMode
      self.border = border.flatMap { $0.width.isFinite && $0.width > 0 ? $0 : nil }; self.shadow = shadow == true ? true : nil
      self.backing = backing.flatMap { $0.isEmpty ? nil : $0 }
      self.glass = glass == true ? true : nil
      self.innerZoom = Self.tidyZoom(innerZoom)
      self.trail = trail.flatMap { $0 > 0 ? min(8, $0) : nil }
      self.sticker = sticker == true ? true : nil
      self.under = under.flatMap { $0 == "blur" || $0 == "dim" ? $0 : nil }
    }
    /// (Read by hand for `blend` and the other tools: one that isn't what it should be is read as none, as the editor
    /// reads it, rather than failing the overlay and with it the whole lane.)
    public init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      clip = try c.decode(String.self, forKey: .clip)
      `in` = try c.decode(Double.self, forKey: .in)
      out = try c.decode(Double.self, forKey: .out)
      from = try c.decode(Double.self, forKey: .from)
      x = try c.decode(Double.self, forKey: .x)
      y = try c.decode(Double.self, forKey: .y)
      size = try c.decode(Double.self, forKey: .size)
      rotate = try c.decodeIfPresent(Double.self, forKey: .rotate)
      flipX = try c.decodeIfPresent(Bool.self, forKey: .flipX)
      opacity = try c.decodeIfPresent(Double.self, forKey: .opacity)
      gainDb = try c.decodeIfPresent(Double.self, forKey: .gainDb)
      blend = (try? c.decodeIfPresent(String.self, forKey: .blend)) ?? nil
      speed = (try? c.decodeIfPresent(Double.self, forKey: .speed)) ?? nil
      enter = (try? c.decodeIfPresent(ClipMotion.self, forKey: .enter)) ?? nil
      exit = (try? c.decodeIfPresent(ClipMotion.self, forKey: .exit)) ?? nil
      combo = (try? c.decodeIfPresent(String.self, forKey: .combo)) ?? nil
      grade = (try? c.decodeIfPresent(Grade.self, forKey: .grade)) ?? nil
      crop = (try? c.decodeIfPresent(Rect.self, forKey: .crop)) ?? nil
      mask = (try? c.decodeIfPresent(ShapeMask.self, forKey: .mask)) ?? nil
      background = (try? c.decodeIfPresent(ClipBackground.self, forKey: .background)) ?? nil
      // (each read on its own: one that isn't a keyframe is left out, not the rest with it)
      if let list = try? c.decodeIfPresent([Lenient<Keyframe>].self, forKey: .keyframes) {
        let k = Keyframes.tidy(list.compactMap(\.value))
        keyframes = k.isEmpty ? nil : k
      }
      layer = (try? c.decodeIfPresent(Int.self, forKey: .layer)) ?? nil
      frozen = (try? c.decodeIfPresent(Frozen.self, forKey: .frozen)) ?? nil
      // (each read on its own: one that isn't a mark is left out, not the rest with it)
      highlights = ((try? c.decodeIfPresent([Lenient<Highlight>].self, forKey: .highlights)) ?? nil).map { $0.compactMap(\.value) }.flatMap { $0.isEmpty ? nil : $0 }
      quality = ((try? c.decodeIfPresent(Quality.self, forKey: .quality)) ?? nil).flatMap { $0.isEmpty ? nil : $0 }
      tilt = ((try? c.decodeIfPresent(Double.self, forKey: .tilt)) ?? nil).flatMap { $0.isFinite && abs($0) <= 180 && $0 != 0 ? $0 : nil }
      changePitch = (try? c.decodeIfPresent(Bool.self, forKey: .changePitch)) ?? nil
      voiceFilter = (try? c.decodeIfPresent(String.self, forKey: .voiceFilter)) ?? nil
      motionBlur = MotionBlurs.tidy((try? c.decodeIfPresent(MotionBlur.self, forKey: .motionBlur)) ?? nil)
      id = ((try? c.decodeIfPresent(String.self, forKey: .id)) ?? nil).flatMap { $0.isEmpty ? nil : $0 }
      curve = ((try? c.decodeIfPresent(SpeedCurve.self, forKey: .curve)) ?? nil).flatMap { $0.knots == nil ? nil : $0 }
      velocity = ((try? c.decodeIfPresent(VelocityEffect.self, forKey: .velocity)) ?? nil).flatMap { $0.known ? $0 : nil }
      smooth = ((try? c.decodeIfPresent(String.self, forKey: .smooth)) ?? nil).flatMap { SmoothSlowMo(rawValue: $0)?.rawValue }
      beatMarks = BeatMarks.tidy((try? c.decodeIfPresent(BeatMarks.self, forKey: .beatMarks)) ?? nil)
      reframe = VideoAgentCore.AutoReframe.tidy((try? c.decodeIfPresent(AutoReframe.self, forKey: .reframe)) ?? nil)
      reverse = ((try? c.decodeIfPresent(Bool.self, forKey: .reverse)) ?? nil).flatMap { $0 ? true : nil }
      if let own = mask?.numbers, let list = keyframes {
        keyframes = list.map { k in var k = k; k.mask = k.mask.map { own.merging($0) { $1 } }; return k }
      }
      chroma = (try? c.decodeIfPresent(Chroma.self, forKey: .chroma)) ?? nil
      // (a keyframe's Chroma key that leaves a slider out holds the overlay's own for it, as a piece's)
      if let own = chroma?.sliders, let list = keyframes {
        keyframes = list.map { k in var k = k; k.chroma = k.chroma.map { own.merging($0) { $1 } }; return k }
      }
      disabled = ((try? c.decodeIfPresent(Bool.self, forKey: .disabled)) ?? nil).flatMap { $0 ? true : nil }
      channelMode = (try? c.decodeIfPresent(AudioChannelMode.self, forKey: .channelMode)) ?? nil
      normalizeDb = ((try? c.decodeIfPresent(Double.self, forKey: .normalizeDb)) ?? nil).flatMap { $0.isFinite ? $0 : nil }
      transition = ((try? c.decodeIfPresent(OverlayTransition.self, forKey: .transition)) ?? nil).flatMap { $0.kind.isEmpty ? nil : $0 }
      // (its card look: a border with no width, or a width that isn't a number, is none)
      border = ((try? c.decodeIfPresent(Border.self, forKey: .border)) ?? nil).flatMap { $0.width.isFinite && $0.width > 0 ? $0 : nil }
      shadow = ((try? c.decodeIfPresent(Bool.self, forKey: .shadow)) ?? nil).flatMap { $0 ? true : nil }
      // (each card read on its own: one that isn't a card is left out, not the rest with it)
      backing = ((try? c.decodeIfPresent([Lenient<Backing>].self, forKey: .backing)) ?? nil).flatMap { l in
        let cards = l.compactMap(\.value); return cards.isEmpty ? nil : Array(cards.prefix(Self.mostBacking)) }
      glass = ((try? c.decodeIfPresent(Bool.self, forKey: .glass)) ?? nil).flatMap { $0 ? true : nil }
      innerZoom = Self.tidyZoom((try? c.decodeIfPresent([Double].self, forKey: .innerZoom)) ?? nil)
      trail = ((try? c.decodeIfPresent(Int.self, forKey: .trail)) ?? nil).flatMap { $0 > 0 ? min(8, $0) : nil }
      sticker = ((try? c.decodeIfPresent(Bool.self, forKey: .sticker)) ?? nil).flatMap { $0 ? true : nil }
      under = ((try? c.decodeIfPresent(String.self, forKey: .under)) ?? nil).flatMap { $0 == "blur" || $0 == "dim" ? $0 : nil }
    }
    /// A zoom inside its box as it's drawn: up to 8 steps, each a number held to 1…10; nil when there's none to draw (no
    /// step, or every one 1).
    public static func tidyZoom(_ z: [Double]?) -> [Double]? {
      guard let z, !z.isEmpty, z.count <= 8, z.allSatisfy(\.isFinite) else { return nil }
      let held = z.map { min(10, max(1, $0)) }
      return held.allSatisfy { abs($0 - 1) < 1e-9 } ? nil : held
    }
    /// How much its picture is zoomed inside its box at timeline second `t` (1: not at all).
    public func innerZoom(at t: Double) -> Double { Self.innerZoom(innerZoom, progress: (t - from) / max(0.001, length)) }
    /// A zoom inside the box `p` of the way along (0 at its start, 1 at its end): its steps evenly, linear.
    public static func innerZoom(_ z: [Double]?, progress p: Double) -> Double {
      guard let z else { return 1 }
      return LookMath.along(z, p, ease: "linear", rest: 1)
    }
    /// The most cards behind one overlay that are drawn.
    public static let mostBacking = 8
    /// Whether it has a card look to draw round it (a border, a drop shadow or cards behind it).
    public var carded: Bool { border != nil || shadow == true || backing != nil || sticker == true }
    /// Its Freeze mark while it shows the still it was made of (a Replace gives it another picture: none).
    public var frozenStill: Frozen? { frozen.flatMap { $0.still == clip ? $0 : nil } }
    /// A still of another clip's frame (a freeze moved onto the lane): its Freeze
    /// mark, when it names another clip and moment. Where the project has no file of its own clip (the still isn't made
    /// yet), it's that frame: the renderer reads it from the clip, and the timeline editor keeps it as a photo when it
    /// opens the video. Nil for any other overlay.
    public var stillOfFrame: Frozen? { frozenStill.flatMap { !$0.clip.isEmpty && $0.clip != clip ? $0 : nil } }
    /// Its Remove BG when it cuts anything out (set, not `off`).
    public var cutout: ClipBackground? { background.flatMap { $0.off == true ? nil : $0 } }
    /// An overlay's speeds, a piece's: 0.1x to 100x.
    public static let rates = Piece.rates
    /// The speed as played: 1 when unset, not a number or not above 0, within `rates`.
    public var rate: Double { speed.flatMap { $0.isFinite && $0 > 0 ? min(Self.rates.upperBound, max(Self.rates.lowerBound, $0)) : nil } ?? 1 }
    /// Its speed curve, when it has a usable one: then it, not `speed`, times the overlay (as a piece's `curved`).
    public var curved: SpeedCurve? { curve?.knots == nil ? nil : curve }
    /// Whether it plays at normal speed all along.
    public var normalSpeed: Bool { curved == nil && rate == 1 }
    /// Whether it's slowed anywhere (only there are frames made between others).
    public var slowed: Bool { curved.map { $0.range.lowerBound < 1 } ?? (rate < 1) }
    /// Smooth slow-mo, when it's on and the overlay is slowed somewhere, as a piece's.
    public var smoothing: SmoothSlowMo? { slowed && !reversed ? smooth.flatMap(SmoothSlowMo.init(rawValue:)) : nil }
    /// How its in-between frames are made at footage second `s`, nil where none are: only where it plays slower than
    /// normal (a curve's fast stretches keep the footage's own frames), as a piece's (Renderer.smoothing).
    public func smoothing(atSource s: Double) -> SmoothSlowMo? {
      guard let way = smoothing else { return nil }
      let v = curved.map { $0.speed(atSource: s - `in`, span: out - `in`) } ?? rate
      return v < 1 ? way : nil
    }
    /// Whether it plays backwards: Reverse at one speed (a curve or a velocity effect plays forwards).
    public var reversed: Bool { reverse == true && curved == nil && (velocity?.known != true) && rate <= 10 }
    /// Seconds on the timeline.
    public var length: Double { curved.map { $0.length(span: out - `in`) } ?? (out - `in`) / rate }
    public var to: Double { from + length }
    /// The footage second showing at timeline second `t` (reversed: from its end back).
    public func source(at t: Double) -> Double {
      if reversed { return out - (t - from) * rate }
      return `in` + (curved.map { $0.source(at: t - from, span: out - `in`) } ?? (t - from) * rate)
    }
    /// The timeline second at which footage second `s` shows (source's inverse).
    public func timeline(of s: Double) -> Double {
      if reversed { return from + (out - s) / rate }
      return from + (curved.map { $0.timeline(of: s - `in`, span: out - `in`) } ?? (s - `in`) / rate)
    }
    /// Where timeline second `t` falls between its velocity effect's beats (Velocity.moment, as a piece's): what its look
    /// on the beat is drawn by. Nil with no effect.
    public func velocityMoment(at t: Double) -> Velocity.Moment? {
      guard let v = velocity, v.known, out > `in` else { return nil }
      let span = out - `in`, c = curved, r = rate, l = length
      return Velocity.moment(v, x: (source(at: t) - `in`) / span, t: t - from) { f in
        Velocity.beatTime(f, v, span: span, length: l) { g in c.map { $0.timeline(of: g, span: span) } ?? g / r }
      }
    }
    /// Whether its sound is heard.
    public var audible: Bool { (gainDb ?? 0) > -60 }
    /// The crop when it's one a renderer can cut: numbers, with some width and height.
    public var cropped: CGRect? {
      guard let c = crop, [c.x, c.y, c.w, c.h].allSatisfy({ $0.isFinite }), c.w >= 1, c.h >= 1 else { return nil }
      return c.cg
    }
    /// The crop at footage second `s` of a clip whose upright picture is `whole`: its Auto reframe's box following the
    /// person there, else its crop as it is. A photo's (the caller knows) is `cropped`.
    public func cropped(at s: Double, whole: CGSize) -> CGRect? {
      guard let c = cropped else { return nil }
      guard let r = reframe, tilt == nil else { return c }
      return VideoAgentCore.AutoReframe.moving(r, box: c, at: s, frame: whole)
    }
    /// Numbers a renderer can draw: a stretch with some length, a place and a size.
    public var valid: Bool {
      [`in`, out, from, x, y, size, rotate ?? 0, opacity ?? 1, gainDb ?? 0].allSatisfy { $0.isFinite } && `in` >= 0 && out > `in` && from >= 0 && size > 0
    }
  }

  /// The ways an overlay mixes with the picture under it (the timeline's Blend), in the panel's order after Normal
  /// (none). `title` is what the panel calls each; the saved names are the blend modes' (`screen`, `multiply`…).
  public enum OverlayBlend: String, CaseIterable, Sendable {
    case screen, darken, overlay, multiply, lighten, hardLight, softLight, linearBurn, colorBurn, colorDodge, difference
    public var title: String {
      switch self {
      case .screen: "Screen"; case .darken: "Darken"; case .overlay: "Overlay"; case .multiply: "Multiply"; case .lighten: "Lighten"
      case .hardLight: "Hard light"; case .softLight: "Soft light"; case .linearBurn: "Linear burn"; case .colorBurn: "Color burn"
      case .colorDodge: "Color dodge"; case .difference: "Difference"
      }
    }
    /// Core Image's filter for it.
    public var filter: String {
      switch self {
      case .darken: "CIDarkenBlendMode"; case .lighten: "CILightenBlendMode"; case .overlay: "CIOverlayBlendMode"; case .screen: "CIScreenBlendMode"
      case .hardLight: "CIHardLightBlendMode"; case .softLight: "CISoftLightBlendMode"; case .multiply: "CIMultiplyBlendMode"
      case .linearBurn: "CILinearBurnBlendMode"; case .colorBurn: "CIColorBurnBlendMode"; case .colorDodge: "CIColorDodgeBlendMode"
      case .difference: "CIDifferenceBlendMode"
      }
    }
  }

  public struct TextMotion: Codable, Equatable, Sendable {
    public var kind: String
    public var dur: Double?
    public var speed: Double?
    /// A Loop's head start, in seconds: the half of a text cut in two carries on from where the loop had got to.
    public var phase: Double?
    public init(kind: String, dur: Double? = nil, speed: Double? = nil, phase: Double? = nil) { self.kind = kind; self.dur = dur; self.speed = speed; self.phase = phase }
    public static let off = TextMotion(kind: "none")
  }
  public struct AudioPlan: Codable, Sendable {
    public var targetLufs = -14.0      // (not read: the stereo programme loudness)
    public var clipLevelLufs = -20.0   // (not read: each clip levelled to this before joining)
    public var fadeMs = 12.0
    public var limiter = 0.76          // peak ceiling, linear
    public var tracks: [AudioTrack] = []   // voice-over, music: mixed under/with the pieces' voice
    public var sounds: [Sound] = []        // built-in sound effects (SoundLibrary)
    /// Per-source voice cleanup, 0...1. Only explicitly selected sources are processed, before mixing.
    public var voiceEnhance: [String: Double] = [:]
    /// Isolate voice › Remove voice: these sources play with their voice taken out (VoiceIsolation). It wins over a
    /// strength in `voiceEnhance` for the same source; read the two together through `cleaning(_:)`.
    public var removeVoice: [String] = []
    /// The pieces' own sound off (the timeline's "Mute clip audio"); the tracks and sound effects still play.
    public var muteClips: Bool?
    /// A loudness for the finished mix (VoiceBuilder): one gain on the whole sound so it measures `target` LUFS, and a
    /// true-peak limiter only where that gain would take a peak past `truePeak`. nil: each sound at its own level. The project
    /// setting `loudnessTarget` fills it in where an edit has none.
    public var loudness: LoudnessTarget?
    public init() {}
    enum CodingKeys: String, CodingKey { case targetLufs, clipLevelLufs, fadeMs, limiter, tracks, sounds, voiceEnhance, removeVoice, muteClips, loudness }
    /// Any JSON value, read and dropped (it always succeeds, so a list moves past it).
    private struct Skip: Decodable { init(from decoder: Decoder) throws {} }
    /// How a source's sound is cleaned before it's mixed, nil for as recorded.
    public func cleaning(_ clip: String) -> VoiceCleaning? {
      VoiceCleaning.of(clip, voiceEnhance: voiceEnhance, removeVoice: Set(removeVoice))
    }
    public init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      targetLufs = try c.decodeIfPresent(Double.self, forKey: .targetLufs) ?? -14
      clipLevelLufs = try c.decodeIfPresent(Double.self, forKey: .clipLevelLufs) ?? -20
      fadeMs = try c.decodeIfPresent(Double.self, forKey: .fadeMs) ?? 12
      limiter = try c.decodeIfPresent(Double.self, forKey: .limiter) ?? 0.76
      tracks = try c.decodeIfPresent([AudioTrack].self, forKey: .tracks) ?? []
      sounds = try c.decodeIfPresent([Sound].self, forKey: .sounds) ?? []
      voiceEnhance = try c.decodeIfPresent([String: Double].self, forKey: .voiceEnhance) ?? [:]
      // clip ids; anything else in the list is skipped, not allowed to lose the rest
      if var list = try? c.nestedUnkeyedContainer(forKey: .removeVoice) {
        while !list.isAtEnd {
          if let id = try? list.decode(String.self) { removeVoice.append(id) } else if (try? list.decode(Skip.self)) == nil { break }
        }
      }
      muteClips = try c.decodeIfPresent(Bool.self, forKey: .muteClips)
      // (one that can't be read, e.g. a target that isn't a number, is left out rather than losing the edit)
      loudness = (try? c.decodeIfPresent(LoudnessTarget.self, forKey: .loudness)) ?? nil
    }
  }
  /// `audio.loudness`: the integrated loudness the finished mix is brought to (LUFS, EBU R128 / BS.1770) and the true
  /// peak it stays under (dBTP, default -1). Shorts and Reels: -14 and -1.
  public struct LoudnessTarget: Codable, Equatable, Sendable {
    public var target: Double
    public var truePeak: Double?
    public init(target: Double, truePeak: Double? = nil) { self.target = target; self.truePeak = truePeak }
    /// The range the renderer keeps them in.
    public static let targetRange = -40.0 ... -5.0
    public static let truePeakRange = -9.0 ... 0.0
    public var targetLufs: Double { min(max(target.isFinite ? target : -14, Self.targetRange.lowerBound), Self.targetRange.upperBound) }
    public var ceilingDbtp: Double { min(max((truePeak ?? -1).isFinite ? (truePeak ?? -1) : -1, Self.truePeakRange.lowerBound), Self.truePeakRange.upperBound) }
  }
  /// A built-in sound effect (SoundLibrary.names) whose loudest moment lands at timeline time `at`, so a click
  /// sounds exactly on the beat or the frame it belongs to. `gainDb` on top of the library's level. `srcIn`: where in
  /// the sound it starts playing, seconds from the sound's own start (nil from there: the timeline's split or trimmed
  /// start; the sound stays where it was, so `at` doesn't move). `dur`: play only this long (seconds from that point,
  /// e.g. to end with a title's entrance), fading out over `fadeMs` (default 40 ms when it's cut short; 0 for none) and
  /// in over `fadeInMs` (default none).
  public struct Sound: Codable, Sendable {
    public var sound: String
    public var at: Double
    public var gainDb: Double
    public var dur: Double?
    public var fadeMs: Double?
    public var srcIn: Double?
    public var fadeInMs: Double?
    enum CodingKeys: String, CodingKey { case sound, at, gainDb, dur, fadeMs, srcIn, fadeInMs }
    public init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      sound = try c.decode(String.self, forKey: .sound)
      at = try c.decodeIfPresent(Double.self, forKey: .at) ?? 0
      gainDb = try c.decodeIfPresent(Double.self, forKey: .gainDb) ?? 0
      dur = try c.decodeIfPresent(Double.self, forKey: .dur)
      fadeMs = try c.decodeIfPresent(Double.self, forKey: .fadeMs)
      srcIn = try c.decodeIfPresent(Double.self, forKey: .srcIn)
      fadeInMs = try c.decodeIfPresent(Double.self, forKey: .fadeInMs)
    }
  }
  /// Extra audio on the timeline: a recording, music, or a clip's sound. At its own level times `gainDb` (e.g. -12 for music under talking), faded in and out by `fadeMs`, or by
  /// `fadeInMs` and `fadeOutMs` where they're set (the timeline's Fade: 0 for none).
  public struct AudioTrack: Codable, Sendable {
    public var clip: String
    public var srcIn: Double           // source seconds where it starts
    public var from: Double            // timeline seconds
    public var to: Double?             // default: the source's end or the video's end, whichever comes first
    public var gainDb: Double
    public var fadeMs: Double
    public var fadeInMs: Double?
    public var fadeOutMs: Double?
    /// What the timeline's audio lane calls it (a song's title, "Voiceover 1"); nil for its Media id.
    public var title: String?
    /// A voice filter (VoiceFilters) its sound goes through, nil for none.
    public var filter: String?
    /// A remade take of another sound: the Media id it was remade from (a text's speech stays linked through it).
    public var voiceOf: String?
    /// Speed (0.1x–100x, nil for 1x): from `from` it plays `(to - from) * speed` source seconds from `srcIn`.
    public var speed: Double?
    /// Change audio pitch: at its speed the pitch follows it (true), or the voice keeps its pitch.
    public var changePitch: Bool?
    /// Volume keyframes: its level (`volume`, dB as `gainDb` is) at moments of its sound (source seconds, as `srcIn`),
    /// moving evenly in dB from one to the next; nil for none.
    public var keyframes: [Keyframe]?
    /// Deactivated audio track (`V` shortcut): muted & dimmed on timeline without deleting.
    public var disabled: Bool?
    /// Stereo channel routing (e.g., Fill right with left).
    public var channelMode: AudioChannelMode?
    /// Normalize loudness: the dB it's turned up or down by to the target loudness, on top of its Volume (`gainDb`)
    /// and its keyframes; nil for off.
    public var normalizeDb: Double?
    /// Its speed, 1 for none or one out of range.
    public var rate: Double { speed.map { $0.isFinite && $0 > 0 ? min(100, max(0.1, $0)) : 1 } ?? 1 }
    public var fadeIn: Double { fadeInMs ?? fadeMs }
    public var fadeOut: Double { fadeOutMs ?? fadeMs }
    enum CodingKeys: String, CodingKey { case clip, srcIn, from, to, gainDb, fadeMs, fadeInMs, fadeOutMs, title, filter, voiceOf, speed, changePitch, keyframes, disabled, channelMode, normalizeDb }
    public init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      clip = try c.decode(String.self, forKey: .clip)
      srcIn = try c.decodeIfPresent(Double.self, forKey: .srcIn) ?? 0
      from = try c.decodeIfPresent(Double.self, forKey: .from) ?? 0
      to = try c.decodeIfPresent(Double.self, forKey: .to)
      gainDb = try c.decodeIfPresent(Double.self, forKey: .gainDb) ?? 0
      fadeMs = try c.decodeIfPresent(Double.self, forKey: .fadeMs) ?? 300
      fadeInMs = try c.decodeIfPresent(Double.self, forKey: .fadeInMs)
      fadeOutMs = try c.decodeIfPresent(Double.self, forKey: .fadeOutMs)
      title = try c.decodeIfPresent(String.self, forKey: .title)
      filter = try c.decodeIfPresent(String.self, forKey: .filter)
      voiceOf = try c.decodeIfPresent(String.self, forKey: .voiceOf)
      speed = try? c.decodeIfPresent(Double.self, forKey: .speed)
      changePitch = try? c.decodeIfPresent(Bool.self, forKey: .changePitch)
      keyframes = (try? c.decodeIfPresent([Keyframe].self, forKey: .keyframes)).flatMap { $0.map(Keyframes.tidy) }
      disabled = ((try? c.decodeIfPresent(Bool.self, forKey: .disabled)) ?? nil).flatMap { $0 ? true : nil }
      channelMode = (try? c.decodeIfPresent(AudioChannelMode.self, forKey: .channelMode)) ?? nil
      normalizeDb = ((try? c.decodeIfPresent(Double.self, forKey: .normalizeDb)) ?? nil).flatMap { $0.isFinite ? $0 : nil }
    }
  }

  /// How long the video is: the main track (`mainDuration`), or longer where an overlay runs past its end. A text runs on
  /// past it the same way, a caption made from a script or a subtitle file or any other, as the editor counts it
  /// (TimelineCut.textsEnd). And a sound on the audio lane with an end of its own (`to`): the video runs to whatever ends
  /// last, picture or sound, the background past the last picture. One with no `to` ends with the video; a built-in sound
  /// effect is cut at the video's end, as before.
  public var duration: Double {
    max(clipOverlays.reduce(mainDuration) { $1.valid ? max($0, $1.to) : $0 }, texts.reduce(0) { $1.to > $1.from ? max($0, $1.to) : $0 },
        graphicClips.reduce(0) { ($1.valid && $1.disabled != true) ? max($0, $1.to) : $0 },
        audio.tracks.reduce(0) { end, t in t.to.map { $0 > t.from ? max(end, $0) : end } ?? end })
  }
  /// The main track's length: the pieces back to back; with no pieces, `length` (a graphics-only video).
  public var mainDuration: Double { pieces.isEmpty ? max(0, length ?? 0) : pieces.reduce(0) { $0 + $1.length } }

  /// Timeline start of each piece.
  public var pieceStarts: [Double] {
    var t = 0.0
    return pieces.map { p in defer { t += p.length }; return t }
  }
}

/// Any JSON value, for parts of the edit the app passes through untouched (`motion`).
public enum JSONValue: Codable, Sendable, Equatable {
  case null, bool(Bool), number(Double), string(String), array([JSONValue]), object([String: JSONValue])

  public init(from decoder: Decoder) throws {
    let c = try decoder.singleValueContainer()
    if c.decodeNil() { self = .null }
    else if let b = try? c.decode(Bool.self) { self = .bool(b) }
    else if let n = try? c.decode(Double.self) { self = .number(n) }
    else if let s = try? c.decode(String.self) { self = .string(s) }
    else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
    else { self = .object(try c.decode([String: JSONValue].self)) }
  }

  public func encode(to encoder: Encoder) throws {
    var c = encoder.singleValueContainer()
    switch self {
    case .null: try c.encodeNil()
    case .bool(let b): try c.encode(b)
    case .number(let n): if n == n.rounded(), abs(n) < 1e15 { try c.encode(Int64(n)) } else { try c.encode(n) }
    case .string(let s): try c.encode(s)
    case .array(let a): try c.encode(a)
    case .object(let o): try c.encode(o)
    }
  }
}

extension EditDocument.TextBlock {
  public init(lines: [String], size: Double, top: Double, from: Double, to: Double) {
    self.init(lines: lines, size: size, top: top, from: from, to: to, delay: nil)
  }
}

extension EditDocument.TextBlock {
  /// Its look as a Cover.Look, whichever way it's held: a text in one of the four plain looks gets the nearest.
  public var resolvedLook: Cover.Look {
    if let look { return look }
    let chosen = Graphics.color(hex: color)
    var l = Cover.Look(fill: color ?? "#ffffff")
    switch style {
    case Graphics.TextStyle.outline.rawValue:
      l.outline = 0.09; l.outlineColor = edge ?? (chosen.map(Graphics.isLight) ?? true ? "#111111" : "#ffffff")
    case Graphics.TextStyle.shadow.rawValue:
      l.shadow = [0, 0.05, 0.1]; l.shadowColor = edge.map { $0 + "d9" } ?? "#000000bf"
    case Graphics.TextStyle.plain.rawValue:
      break
    default:                                            // the label: its box in the chosen colour, the words dark or white to read on it
      l.fill = chosen.map(Graphics.isLight) ?? true ? "#111111" : "#ffffff"
      l.box = color ?? "#ffffff"; l.boxRadius = 0.3; l.boxPad = [0.34, 0.08]
    }
    return l
  }
}

/// A text's or sticker's saved `layer` (Arrange layers), read as a whole number or none: one that isn't (1.5, "front")
/// is none, rather than the whole edit failing to open, as the render and the editor read it. None isn't written.
@propertyWrapper public struct LayerPlace: Codable, Equatable, Sendable {
  public var wrappedValue: Int?
  public init(wrappedValue: Int?) { self.wrappedValue = wrappedValue }
  public init(from decoder: Decoder) throws {
    let c = try decoder.singleValueContainer()
    if let n = try? c.decode(Int.self) { wrappedValue = n; return }
    let d = try? c.decode(Double.self)
    wrappedValue = d.flatMap { $0.isFinite && $0 == $0.rounded() && abs($0) < 1e9 ? Int($0) : nil }
  }
  public func encode(to encoder: Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(wrappedValue) }
}
extension KeyedDecodingContainer {
  /// (a `layer` missing, or of the wrong kind: none)
  public func decode(_ type: LayerPlace.Type, forKey key: Key) throws -> LayerPlace {
    (try? decodeIfPresent(LayerPlace.self, forKey: key)) ?? LayerPlace(wrappedValue: nil)
  }
}
extension KeyedEncodingContainer {
  /// (none isn't written)
  public mutating func encode(_ value: LayerPlace, forKey key: Key) throws {
    try encodeIfPresent(value.wrappedValue, forKey: key)
  }
}

