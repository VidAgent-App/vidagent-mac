// The timeline editor's cut: the edit's pieces (the main track) as the person splits, trims, deletes and sets the
// volume, speed, crop and colour (Adjust) of them, duplicate them and replace their footage by hand; and its audio
// tracks (music, voice-over, a clip's extracted sound) and built-in sound effects as they're moved, trimmed, split,
// faded and turned up or down. It works on the edit as JSON so everything it doesn't touch (blocks, captions, motion,
// whatever an AI wrote) goes back exactly as it came. `apply` writes the new pieces and moves the timeline
// items that sit on the footage (B-roll, freezes, text, effects, sound effects…) so they stay on the same moment of
// the same clip; an item whose moment was cut out goes.
import Foundation

public struct TimelineCut: Equatable, Sendable {
  public struct Piece: Equatable, Sendable {
    public var clip: String
    /// Source seconds. For a photo: 0 and the seconds on screen.
    public var a: Double
    public var b: Double
    /// Extra gain on top of the edit's levelling (EditDocument.Piece.gainDb); <= -60 mutes.
    public var gainDb: Double?
    public var photo: Bool
    /// The original piece this one came from (its crop and grade come along), nil for none.
    public var origin: Int?
    /// A new piece made to look like an original one (Freeze's still, TimelineCutFreeze.swift): that piece's whole grade
    /// comes along, the fields the editor doesn't set too; nil for none. (`origin` takes everything; this, the grade only.)
    public internal(set) var lookOrigin: Int?
    /// A piece put back from the overlay lane (Maintrack, TimelineCutOverlaySwitch.swift): the rest of the overlay's
    /// grade, which the editor doesn't set (an AI's tint, bloom, duotone…), as its JSON. Written as its grade's other
    /// fields when it has neither `origin` nor `lookOrigin` (those bring the edit's own); nil for none.
    public internal(set) var gradeRest: String?
    /// Playback speed (EditDocument.Piece.speed): 2 plays the source in half the time.
    public var speed = 1.0
    /// Change audio pitch (EditDocument.Piece.changePitch): its sound's pitch follows its speed; off keeps the pitch.
    public var changePitch = false
    /// Audio effects (EditDocument.Piece.voiceFilter): a voice filter on its sound, nil for none
    /// (never on a photo, which has no sound).
    public var voiceFilter: String?
    /// Speed › Curve (EditDocument.Piece.curve): its speed changing along it, in place of `speed`; nil for none.
    public var curve: SpeedCurve?
    /// Speed › Velocity effects (EditDocument.Piece.velocity): a look on each beat; its speed is `curve`, made from the
    /// same beats (Velocity.curve). Nil for none.
    public var velocity: VelocityEffect?
    /// Smooth slow-mo (EditDocument.Piece.smooth): frames made between the footage's own where it's slowed, nil for off.
    /// Kept when it's not slowed, and made only where it is.
    public var smooth: SmoothSlowMo?
    /// The part of the frame it shows, in the clip's upright pixels (EditDocument.Piece.crop, placed by Framing):
    /// nil for the centred crop of the video's shape.
    public var crop: EditDocument.Rect?
    /// Degrees clockwise the picture turns inside its crop (EditDocument.Piece.tilt).
    public var tilt = 0.0
    /// Its own grade's fields that Adjust sets (Adjust.keys); the rest of its grade comes along untouched.
    public var adjust: [String: Double] = [:]
    /// Its own grade's fields that Adjust's screens set (Adjust.mapKeys: hsl, curves, wheels), each by name.
    public var maps: [String: [String: [Double]]] = [:]
    /// Its filter (Filters) and how strong, 0…1.
    public var filter: String?
    public var filterAmount = 1.0
    /// The filter is our built-in one although a person's own look has its name (EditDocument.Grade.filterBuiltin).
    public var filterBuiltin = false
    /// Its Video quality (EditDocument.Quality), nil for none.
    public var quality: EditDocument.Quality?
    /// Its Remove BG: how it's cut out and what goes behind (EditDocument.Piece.background), nil for none.
    public var background: EditDocument.ClipBackground?
    /// A photo's slow push-in (EditDocument.Piece.pushIn): nil for the default, 0 to hold still (placed or cut by hand).
    public var pushIn: Double?
    /// Transform: flipped, turned, placed and sized on the frame (EditDocument.Piece.transform), nil for none.
    public var transform: EditDocument.PieceTransform?
    /// Background: what shows round it (EditDocument.Piece.ground), nil for the edit's own colour.
    public var ground: EditDocument.ClipBackground?
    /// Opacity, 0…1 (nil: fully there), fading to what's behind.
    public var opacity: Double?
    /// Chroma key: a colour taken out of it (EditDocument.Piece.chroma), nil for none.
    public var chroma: EditDocument.Chroma?
    /// Animations: how it comes in and goes out (EditDocument.Piece.enter, exit), nil for none.
    public var enter: EditDocument.ClipMotion?, exit: EditDocument.ClipMotion?
    /// Animations › Combo: one animation over its whole length in place of its In and Out (EditDocument.Piece.combo), nil for none.
    public var combo: String?
    /// Change BG: the made picture behind it and what was there before (EditDocument.Piece.changeBG), nil for none.
    public var changeBG: EditDocument.ChangeBG?
    /// Mask: a shape it shows through (EditDocument.Piece.mask, ShapeMasks), nil for none.
    public var mask: EditDocument.ShapeMask?
    /// The timeline's Freeze: the clip and moment this still is a frame of (EditDocument.Piece.frozen), nil for none.
    public var frozen: EditDocument.Frozen?
    /// Beats: marks on its footage (EditDocument.Piece.beatMarks, BeatMarks.swift), nil for none. A photo has none.
    public var beatMarks: BeatMarks?
    /// Motion blur: its footage smeared along how it moves (EditDocument.Piece.motionBlur, MotionBlurs), nil for none.
    /// A photo has none.
    public var motionBlur: EditDocument.MotionBlur?
    /// Keyframes: its place, size, turn and Opacity at moments of its footage (EditDocument.Piece.keyframes,
    /// Keyframes.swift; TimelineCutKeyframes.swift), in time order, tidy; empty for none.
    public var keyframes: [EditDocument.Keyframe] = []
    /// Auto reframe: a crop of the edit's shape following the person (EditDocument.Piece.reframe, AutoReframe.swift), drawn
    /// over `crop` while it's set; nil for none. A photo has none. Its path is on the footage's own seconds, so a split, a
    /// trim, a duplicate or a speed keeps it.
    public var reframe: EditDocument.AutoReframe?
    /// The crop the person set and the edit's shape then (EditDocument.Piece.ownCrop), kept while the edit is another
    /// shape; nil when `crop` is theirs as it is.
    public var ownCrop: EditDocument.OwnCrop?
    /// The transition at the cut into it (the timeline's Transitions), one set by hand or a generated one (`auto`),
    /// nil for none; and the edit's transition it was read from (its other fields come along).
    public var transition: CutTransition?
    public var transitionOrigin: Int?
    /// A piece pasted in (⌘V, TimelineCutCopy.swift), told apart from the piece it was copied from and from other pastes
    /// of it: what rides on its footage stays on it, and what rides on the original's stays there (timeMap). Not saved (a
    /// saved edit opened again tells its pieces apart by their places); its split halves and Duplicate's copy share it.
    var pasted: UUID?
    /// Its own effect, picked from its Effects: it lasts from its start to its end on the timeline, whatever its own from
    /// and to say, and comes along with whatever the clip goes through (a trim, a speed, a move, a split's halves and a
    /// copy each with an effect of its own; not a freeze's still). Saved as an effect on the main video over it, marked
    /// attached. Nil for none.
    public var ownEffect: EditDocument.CreatorEffect?
    /// The part of its upright picture (`upright` pixels) it shows at source second `s`, as the render places it: its Auto
    /// reframe's crop there, else its crop, else the centred crop of the edit's shape (`aspect`); a photo with none, whole.
    /// What a point on the preview maps through to the clip (Remove BG's brush, the crop screen).
    public func shownBox(atSource s: Double, upright: CGSize, aspect: Double) -> CGRect {
      if let r = reframe, !photo { return AutoReframe.crop(r, at: s, frame: upright, aspect: aspect) }
      if let c = crop { return c.cg }
      return photo ? CGRect(origin: .zero, size: upright) : Framing.centred(upright, aspect: aspect)
    }
    /// Reverse (EditDocument.Piece.reverse): its footage plays backwards, from `b` to `a`, picture and sound; its speed,
    /// curve or velocity effect times the footage as it plays, so they stay where they are on the timeline. A photo never
    /// does.
    public var reversed = false
    /// Deactivated clip (`V` shortcut): kept in place on the timeline, hidden in preview/export and muted in audio.
    public var disabled = false
    /// Stereo channel routing (e.g., Fill right with left).
    public var channelMode: EditDocument.AudioChannelMode? = nil
    public var normalizeDb: Double? = nil
    /// The slot of the template it was filled from, nil for none. Nothing draws it; a split's halves and a duplicate
    /// keep it.
    public var slot: Int? = nil
    /// Where the footage moments under it were when the cut was read (FootageKey), for what rides along.
    public var key = FootageKey()
    /// Stable ephemeral identity carried across trims, moves, and edits while open (ignored by Equatable, not saved).
    public var token = ItemToken()
    /// The footage `g` seconds into it as it plays (its speed and curve aside): forwards from `a`, or reversed back from `b`.
    public func played(_ g: Double) -> Double { reversed ? b - g : a + g }
    /// How far into its footage, as it plays, source time `s` is (played's inverse).
    public func playedOffset(_ s: Double) -> Double { reversed ? b - s : s - a }
    /// The share of its footage played by source time `s`: 0 at its first frame on the timeline, 1 at its last (a split's
    /// and a trim's cut of its curve or velocity effect).
    func progress(_ s: Double) -> Double { b > a ? playedOffset(s) / (b - a) : 0 }
    /// Its footage from source `x` to `y` (x before y) in the order it plays: the first played and the last.
    func playOrder(_ x: Double, _ y: Double) -> (first: Double, last: Double) { reversed ? (y, x) : (x, y) }
    /// Seconds on the timeline.
    public var length: Double { curve.map { $0.length(span: b - a) } ?? (b - a) / speed }
    /// The source time `t` seconds into it on the timeline (reversed: its last frame first).
    public func source(at t: Double) -> Double { played(curve.map { $0.source(at: t, span: b - a) } ?? t * speed) }
    /// The seconds into it on the timeline at which source time `s` shows.
    public func offset(of s: Double) -> Double { curve.map { $0.timeline(of: playedOffset(s), span: b - a) } ?? playedOffset(s) / speed }
    /// Whether it plays at normal speed all along.
    public var normalSpeed: Bool { curve == nil && speed == 1 }
    /// Whether it's slowed anywhere (where Smooth slow-mo makes frames).
    public var slowed: Bool { !photo && (curve.map { $0.range.lowerBound < 1 } ?? (speed < 1)) }
    /// Its speed where source time `s` plays.
    public func speed(atSource s: Double) -> Double { curve.map { $0.speed(atSource: playedOffset(s), span: b - a) } ?? speed }
    /// Its fastest speed (footage seconds a timeline second, at most): for the shortest a trim leaves.
    public var topSpeed: Double { curve?.range.upperBound ?? speed }
    /// About the least footage a trim leaves it: the shortest length at edgeSpeed. (A curved or velocity clip's trims
    /// work it out exactly through its own speed: footage(atTimeline:).)
    public var trimFootage: Double { TimelineCut.shortest * edgeSpeed(leading: false) }
    /// Footage seconds per timeline second on average: its speed, or with a curve the curve's average. (Where an edge
    /// lands when dragged is footage(atTimeline:), through the curve.)
    public func edgeSpeed(leading: Bool) -> Double { curve != nil && length > 0 ? (b - a) / length : speed }
    /// Timeline seconds from its first frame to footage `s` (any s: beyond its ends, as a trim outwards would play it).
    /// A velocity clip's through its beats (a trim keeps its speed over the footage: Velocity.time); a curved clip's
    /// through its curve, and beyond its ends at the speed there (a trim keeps each frame's timing: cutCurve); any
    /// other at its speed.
    public func timeline(toFootage s: Double) -> Double { footageMap().timeline(s) }
    /// The footage `t` timeline seconds from its first frame, as a trim moves an edge there (timeline(toFootage:)'s inverse).
    public func footage(atTimeline t: Double) -> Double { footageMap().footage(t) }

    /// timeline(toFootage:) and footage(atTimeline:) made once for many calls (its beat marks, the Beats panel's
    /// waveform, a drag): a velocity clip's beats or a curve built once, each call then found by halving. The one
    /// implementation of both.
    public struct FootageMap {
      public let timeline: (Double) -> Double
      public let footage: (Double) -> Double
    }
    public func footageMap() -> FootageMap {
      let forward = forwardMap()
      guard reversed else { return forward }
      // reversed: the same timing over the footage mirrored in its ends (a + b - s), so beyond its first frame on the
      // timeline lies the footage after `b`, as a trim outwards at its start brings back
      let a = a, b = b
      return FootageMap(timeline: { s in forward.timeline(a + b - s) }, footage: { t in a + b - forward.footage(t) })
    }
    private func forwardMap() -> FootageMap {
      let a = a, b = b
      if let v = velocity, b > a, !photo {
        let m = Velocity.Mapping(beats: v.beats, speed: v.speedSetting, span: b - a)
        return FootageMap(timeline: { s in m.time(toFraction: (s - a) / (b - a)) }, footage: { t in a + (b - a) * m.fraction(atTime: t) })
      }
      if let c = curve, b > a, !photo {
        let tl = c.timelineMapper(span: b - a), src = c.mapper(span: b - a), l = length
        let v0 = c.speed(atSource: 0, span: b - a), v1 = c.speed(atSource: b - a, span: b - a)
        return FootageMap(timeline: { s in s < a ? (s - a) / v0 : s > b ? l + (s - b) / v1 : tl(s - a) },
                          footage: { t in t < 0 ? a + t * v0 : t > l ? b + (t - l) * v1 : a + src(t).s })
      }
      let v = edgeSpeed(leading: true)
      return FootageMap(timeline: { s in (s - a) / v }, footage: { t in a + t * v })
    }
  }

  /// A text block on the timeline (EditDocument.TextBlock, the timeline's Text): its lines, its size and how far down
  /// (px of the edit's frame), from and to, and its look (Text › Style). It sits on its footage as the clips change,
  /// as the edit's texts do.
  public struct TextItem: Equatable, Sendable {
    public var lines: [String]
    public var size: Double
    public var top: Double
    public var from: Double
    public var to: Double
    /// Its font (Graphics.textFonts' name), colour ("#rrggbb"), style (Graphics.TextStyle) and alignment (left,
    /// right): nil for the default (Schibsted Grotesk, white, the label, centred).
    public var font: String?
    public var color: String?
    public var style: String?
    public var align: String?
    /// The outline's or the shadow's colour ("#rrggbb"), nil for the default (dark or white, or the soft black shadow).
    public var edge: String?
    /// Px of the frame sideways from where its alignment puts it, nil for 0 (existing edits don't move); degrees
    /// clockwise about the words' middle, nil for 0.
    public var x: Double?
    public var rotate: Double?
    /// How it comes in, goes out and loops (EditDocument.TextMotion; nil keeps the rise and fade).
    public var enter: EditDocument.TextMotion?
    public var exit: EditDocument.TextMotion?
    public var loop: EditDocument.TextMotion?
    /// On screen for the whole video (Lasting text): it keeps the whole length when clips change.
    public var lasting: Bool?
    /// A richer look (Cover.Look), which takes over from style, color and edge, and how see-through it is (nil: not at all).
    public var look: Cover.Look?
    public var opacity: Double?
    /// The Text template its look came from (none once it's restyled by hand, so a new text doesn't copy a template).
    public var template: String?
    /// A shape behind the words (Bubbles) and whether it's mirrored.
    public var bubble: String?
    public var bubbleFlip: Bool?
    /// An AI text's wait after `from` before it comes in (it plays as the edit's does).
    public internal(set) var delay: Double?
    var origin: Int?
    /// Text to speech: the Media id of the speech read from its words (its sound on the audio lane, which moves with it and
    /// stays if it's deleted: Text to speech, at the end of this file), and the voice it was read in; nil for none.
    public internal(set) var speech: String?
    public internal(set) var voice: String?
    /// The words its speech says (its lines, a line a row), so changed words can be read again in the same voice.
    public internal(set) var spoken: String?
    /// Its type and words styled on their own (Typography), nil for none.
    public var typography: EditDocument.Typography?
    /// Its place among everything drawn over the main track (Arrange layers: LayerOrder), nil for where texts always were.
    public var layer: Int?
    /// A caption typed or pasted (Add captions) or read from a subtitle file: drawn as any text, on a lane of its own
    /// under the texts, and it may run past the main track's end, the video going on with it
    /// (TimelineCutScriptCaptions.swift); nil for a text.
    public var caption: Bool?
    /// The voice-over Add captions read the script in (the Media id of its sound on the audio lane), on each of its
    /// captions, so adding captions again takes it away with them; nil for none.
    public var voiceover: String?
    /// Font px at which lines wrap to the frame when scaled via Basic › Zoom or pinch; nil wraps at `size` up to Graphics.wrapsUpTo.
    public var wrapSize: Double?
    /// Optional blend mode (OverlayBlend's raw value, e.g. "difference" for inverted colours against the video under it).
    public var blend: String?
    /// A mark that follows it through edits while the editor's open (markText), never saved.
    var mark = TextMark()
    /// The desktop lane row this text was dragged onto (transient, not saved; participates in undo).
    public var laneRow = LaneRow()
    /// Stable ephemeral identity carried across trims, moves, and edits while open (ignored by Equatable, not saved).
    public var token = ItemToken()
    /// Keyframes: its place, size, turn and Opacity at moments of its own time (seconds from `from`); x its x, y its top,
    /// zoom its size.
    public var keyframes: [EditDocument.Keyframe] = []
    public var length: Double { to - from }
  }

  /// A track's mark (markTrack), as a text's: no part of what the track is.
  struct TrackMark: Equatable, Sendable {
    var id: Int?
    static func == (_: Self, _: Self) -> Bool { true }
  }

  /// Stable ephemeral identity carried by timeline items across trims, moves, splits, text edits, and ripples while
  /// the editor is open. Ignored by Equatable so it never alters edit equality or `edit.json` serialization.
  public struct ItemToken: Equatable, Hashable, Sendable {
    public var id: UUID
    public init(_ id: UUID = UUID()) { self.id = id }
    public static func == (_: Self, _: Self) -> Bool { true }
    public func hash(into hasher: inout Hasher) {}
  }

  /// Where a piece's footage moments were when the cut was read: a moment then is `sign * s + shift` now. What rides along
  /// on the timeline (texts, stickers, effects, sounds, B-roll) moves with its footage moment (timeMap), but Reverse keeps
  /// it where it is on the timeline, so the footage under it changes: each Reverse mirrors the moments in the piece's ends.
  /// Never saved, and no part of what the piece is (two pieces that differ only by it are equal).
  public struct FootageKey: Equatable, Sendable {
    public var sign = 1.0, shift = 0.0
    public init(sign: Double = 1.0, shift: Double = 0.0) { self.sign = sign; self.shift = shift }
    public static func == (_: Self, _: Self) -> Bool { true }
    /// The moment now of `s` when the cut was read.
    public func now(_ s: Double) -> Double { sign * s + shift }
    /// The moment when the cut was read of `s` now.
    public func then(_ s: Double) -> Double { (s - shift) / sign }
    /// After a Reverse of footage `a`…`b`: the moment s now shows where a + b - s did.
    public func mirrored(a: Double, b: Double) -> FootageKey { FootageKey(sign: -sign, shift: a + b - shift) }
  }

  /// The overlay lane's row an overlay was put on, while the editor has the cut open. Not saved (opened again, the
  /// rows are read off the order), but part of the cut: a block dragged to another row alone is a change, one undo
  /// step, and the lane draws it.
  public struct LaneRow: Equatable, Sendable {
    public var value = 0
  }

  /// Transient desktop track-linkage mode flag (true = upper layers & SFX follow Main Track edits; false = Main Track
  /// edits leave upper tracks & SFX at their absolute timestamps). Ignored by Equatable so toggling never dirties undo.
  public struct LinkageFlag: Equatable, Sendable {
    public var value = true
    public static func == (_: Self, _: Self) -> Bool { true }
  }
  public var linkageFlag = LinkageFlag()
  public var linkage: Bool {
    get { linkageFlag.value }
    set { linkageFlag.value = newValue }
  }

  /// A text's mark (markText): no part of what the text is, so two texts that differ only by it are equal, and a marked
  /// edit isn't a changed one.
  struct TextMark: Equatable, Sendable {
    var id: Int?
    static func == (_: Self, _: Self) -> Bool { true }
  }

  /// A picture on the overlay lane (EditDocument.Overlay, the timeline's Stickers): where it sits, as a cover layer does, and
  /// when. It sits on its footage as the clips change, as a text does.
  public struct OverlayItem: Equatable, Sendable {
    public var image: String
    public var x: Double, y: Double, size: Double
    public var from: Double, to: Double
    public var rotate: Double?, flipX: Bool?, flipY: Bool?, opacity: Double?
    public var cutout: Bool?
    /// A drawing: its strokes, and its box's width over its height.
    public var strokes: [DrawStroke]?
    public var aspect: Double?
    /// Its In, Out and Loop (StickerAnimations), nil for none.
    public var enter: EditDocument.TextMotion?
    public var exit: EditDocument.TextMotion?
    public var loop: EditDocument.TextMotion?
    /// Its place among everything drawn over the main track (Arrange layers: LayerOrder), nil for where stickers always were.
    public var layer: Int?
    /// A plain shape (Stickers › Shapes): drawn in code in its `aspect` box, no picture; nil for a sticker or a drawing.
    public var shape: EditDocument.StickerShape?
    var origin: Int?
    /// Keyframes: its middle, size, turn and Opacity at moments of its own time (seconds from `from`), as an overlay
    /// clip's values are.
    public var keyframes: [EditDocument.Keyframe] = []
    /// Stable ephemeral identity carried across trims, moves, and edits while open (ignored by Equatable, not saved).
    public var token = ItemToken()
    public var length: Double { to - from }
  }

  /// Where an overlay was lifted from (ClipOverlayItem.lift): its place among the pieces then, how many pieces were left,
  /// and where the overlay started. Any two are equal, so it never makes two cuts differ.
  public struct LiftMark: Equatable, Sendable {
    public var place: Int?, pieces = 0, from = 0.0
    public init(place: Int? = nil, pieces: Int = 0, from: Double = 0.0) { self.place = place; self.pieces = pieces; self.from = from }
    public static func == (a: Self, b: Self) -> Bool { true }
  }

  /// An overlay's name for the editor (ClipOverlayItem.tag): any two are equal, so it never makes two cuts differ.
  public struct ClipOverlayTag: Equatable, Sendable {
    public var value: Int
    public init(_ value: Int) { self.value = value }
    public static func == (a: Self, b: Self) -> Bool { true }
  }

  /// A video or photo on the overlay lane: `clip` from source second `a` to `b` (a photo: 0 to how long it shows), on
  /// the timeline from `from`, drawn over the main track in a box placed as a sticker's is. It sits on its footage as
  /// the clips change, as a sticker does, and its sound plays with the video's.
  public struct ClipOverlayItem: Equatable, Sendable {
    public var clip: String
    public var a: Double, b: Double
    public var from: Double
    /// Its middle (shares of the frame) and its width (a share of the frame's).
    public var x: Double, y: Double, size: Double
    public var rotate: Double?, flipX: Bool?, opacity: Double?
    /// On top of its levelling; <= -60 mutes. nil: as it is.
    public var gainDb: Double?
    /// How it mixes with the picture under it (EditDocument.OverlayBlend's name; one another build wrote is kept as it is
    /// and drawn plain): nil covers it.
    public var blend: String?
    public var photo: Bool
    var origin: Int?
    /// Which overlay this is while the editor has the cut open, whatever its place in the order: Layers and a drag to
    /// another row move it in the list, and its selection, its block and its player follow it by this. Not saved, and
    /// not part of what makes two overlays equal (a Split's right half and a Duplicate's copy get a new one).
    public var tag = ClipOverlayTag(0)
    /// Its own effect, picked from its Effects: it lasts as long as the overlay, whatever its own from and to say, and
    /// comes along with whatever the overlay goes through (a trim, a move, a split's halves, a duplicate, a freeze's
    /// parts). Saved as an effect on it alone, marked attached.
    public var ownEffect: EditDocument.CreatorEffect?
    public var laneRow = LaneRow()
    /// Original gain saved before a desktop row-mute toggle so unmuting restores custom volume levels.
    public var preMuteGainDb: Double? = nil
    /// Muted because the row it's on is: it plays again when it leaves the row, and one that comes onto the row is
    /// muted with it. Not saved (the Mac's desktop state keeps the muted rows).
    public var rowMuted = false
    /// Deactivated overlay (`V` shortcut): hidden from preview/export and muted in audio while kept on the timeline.
    public var disabled = false
    /// Stereo channel routing (e.g., Fill right with left).
    public var channelMode: EditDocument.AudioChannelMode? = nil
    public var normalizeDb: Double? = nil
    public var slot: Int? = nil
    /// Where it was lifted from (Overlay on a clip), while the editor has the cut open: Maintrack puts it back there
    /// while it and the main track are as they were left. Not saved, and not part of what makes two overlays equal.
    public var lift = LiftMark()
    /// Speed (EditDocument.ClipOverlay.speed): 2 plays its footage in half the time. A photo's stays 1.
    public var speed = 1.0
    /// Speed › Curve: its speed changing along its footage, in place of `speed` (then 1); nil for none. A photo has
    /// none.
    public var curve: SpeedCurve?
    /// Speed › Velocity effects: a look on each beat; its speed is `curve`, made from the same beats (Velocity.curve).
    /// Nil for none. A photo has none.
    public var velocity: VelocityEffect?
    /// Smooth slow-mo: frames made between the footage's own where it's slowed, nil for off. Kept at any speed, as a
    /// piece's. A photo has none.
    public var smooth: SmoothSlowMo?
    /// Whether it's slowed anywhere (where Smooth slow-mo makes frames).
    public var slowed: Bool { !photo && (curve.map { $0.range.lowerBound < 1 } ?? (speed < 1)) }
    /// Animations: how it comes in and goes out (EditDocument.ClipOverlay.enter, exit), nil for none.
    public var enter: EditDocument.ClipMotion?, exit: EditDocument.ClipMotion?
    /// Animations › Combo: one animation over its whole length in place of its In and Out (EditDocument.ClipOverlay.combo).
    public var combo: String?
    /// The transition into it from the overlay that ends where it starts on its row (EditDocument.ClipOverlay.transition;
    /// OverlayTransitions.swift), nil for none.
    public var transition: CutTransition?
    /// Its own grade's fields that Adjust sets (Adjust.keys) and its screens set (Adjust.mapKeys), as a piece's; the rest
    /// of its grade comes along untouched.
    public var adjust: [String: Double] = [:]
    public var maps: [String: [String: [Double]]] = [:]
    /// Its filter (Filters) and how strong, 0…1.
    public var filter: String?
    public var filterAmount = 1.0
    /// The filter is our built-in one although a person's own look has its name (EditDocument.Grade.filterBuiltin).
    public var filterBuiltin = false
    /// The rest of its grade, which the editor doesn't set (an AI's tint, bloom, duotone…), as it's written (JSON, its
    /// keys in order): kept with it through a split, a duplicate and a save, and drawn with the rest. Nil for none.
    public var gradeRest: String?
    /// Whether it has a grade to draw at all.
    public var graded: Bool { filter != nil || !adjust.isEmpty || !maps.isEmpty || gradeRest != nil }
    /// Crop: the part of its upright picture it shows, in the clip's own pixels (EditDocument.ClipOverlay.crop); nil for
    /// all of it. `size` is the width of what it shows.
    public var crop: EditDocument.Rect?
    /// Mask: a shape it shows through (EditDocument.ClipOverlay.mask), nil for none.
    public var mask: EditDocument.ShapeMask?
    /// Remove BG (EditDocument.ClipOverlay.background): cut out as a piece is, what's taken away showing the picture under
    /// it; nil for none.
    public var background: EditDocument.ClipBackground?
    /// Video quality (EditDocument.ClipOverlay.quality), nil for none.
    public var quality: EditDocument.Quality?
    /// Crop's Rotate (EditDocument.ClipOverlay.tilt): degrees clockwise its picture turns inside its crop, 0 for none.
    public var tilt = 0.0
    /// What it shows of its picture, for the preview's player to draw each frame by (ClipOverlayPictures.playerFrame):
    /// its crop and its turn inside it, both, as the saved video draws them.
    public var part: ClipOverlayPictures.Part { .init(crop: crop?.cg, tilt: tilt, reframe: reframed ? reframe : nil) }
    /// Speed's Change audio pitch (EditDocument.ClipOverlay.changePitch): its sound's pitch follows its speed.
    public var changePitch = false
    /// Audio effects (EditDocument.ClipOverlay.voiceFilter): a voice filter on its sound, nil for none.
    public var voiceFilter: String?
    /// Motion blur (EditDocument.ClipOverlay.motionBlur): its footage smeared along how it moves, nil for none (tidy).
    public var motionBlur: EditDocument.MotionBlur?
    /// Its saved name (EditDocument.ClipOverlay.id), which an effect on it alone names; nil until one is put on it.
    public var id: String?
    /// Beats (EditDocument.ClipOverlay.beatMarks; ClipOverlayBeats.swift): marks on its footage, as a clip's, nil for
    /// none. A photo has none.
    public var beatMarks: BeatMarks?
    /// Auto reframe (EditDocument.ClipOverlay.reframe; TimelineCutClipOverlays.swift's setClipOverlayReframe): its crop
    /// following the main person, `crop` the box of its shape at its first frame. Nil for none. A photo has none.
    public var reframe: EditDocument.AutoReframe?
    /// Reverse (EditDocument.ClipOverlay.reverse; TimelineCutClipOverlays.swift's reverseClipOverlay): its footage plays
    /// backwards, from `b` to `a`, at one speed (never with a curve or a velocity effect). A photo never does.
    public var reversed = false
    /// Chroma key: a colour taken out of its own picture, its sliders along its keyframes as a piece's
    /// (TimelineCutOverlayKeyframes.swift's setClipOverlayChroma); nil for none.
    public var chroma: EditDocument.Chroma?
    /// Its card look (EditDocument.ClipOverlay.border, shadow): a coloured edge round it and a
    /// drop shadow under it, as a boxed B-roll's. The editor has no control for them: they come with it through every edit
    /// (a move, a trim, a split's halves, a duplicate, a copy). Nil and false for none.
    public var border: EditDocument.Border?
    public var shadow = false
    /// Its cards behind (EditDocument.ClipOverlay.backing), kept as they are; nil for none.
    public var backing: [EditDocument.Backing]?
    /// On a frosted-glass pane (EditDocument.ClipOverlay.glass), kept as it is.
    public var glass = false
    /// Its zoom inside its box (EditDocument.ClipOverlay.innerZoom), kept as it is; nil for none. Along its length, so a
    /// split's halves each zoom the whole steps over their own length (as a trimmed B-roll's zoom did).
    public var innerZoom: [Double]?
    /// Its trail (EditDocument.ClipOverlay.trail), kept as it is; nil for none.
    public var trail: Int?
    /// A photo sticker's edge round it (EditDocument.ClipOverlay.sticker), kept as it is.
    public var sticker = false
    /// The speaker behind it blurred or dimmed while it's up (EditDocument.ClipOverlay.under), kept as it is.
    public var under: String?
    /// Whether its crop follows a path now (a video's, with a box to move).
    public var reframed: Bool { reframe != nil && !photo && crop != nil }
    /// Its crop at footage second `s` of a clip `whole` big (upright): Auto reframe's box there, else its crop.
    public func crop(atSource s: Double, whole: CGSize) -> CGRect? {
      guard let c = crop?.cg else { return nil }
      guard reframed, let r = reframe else { return c }
      return AutoReframe.moving(r, box: c, at: s, frame: whole)
    }
    /// Keyframes (EditDocument.ClipOverlay.keyframes; TimelineCutOverlayKeyframes.swift): its place, size, turn and
    /// Opacity at seconds of its footage, in time order, tidy; empty for none.
    public var keyframes: [EditDocument.Keyframe] = []
    /// Its place among everything drawn over the main track (Arrange layers: LayerOrder), nil for by its place in the list.
    public var layer: Int?
    /// A Freeze's still lifted onto the lane: where it was frozen from (EditDocument.ClipOverlay.frozen), nil for none.
    public var frozen: EditDocument.Frozen?
    /// Stable ephemeral identity carried across trims, moves, and edits while open (ignored by Equatable, not saved).
    public var token = ItemToken()
    /// Seconds on the timeline.
    public var length: Double { curve.map { $0.length(span: b - a) } ?? (b - a) / speed }
    public var to: Double { from + length }
    /// The footage second showing at timeline second `t` (reversed: from its end back).
    public func source(at t: Double) -> Double {
      if reversed { return b - (t - from) * speed }
      return a + (curve.map { $0.source(at: t - from, span: b - a) } ?? (t - from) * speed)
    }
    /// The timeline second at which footage second `s` shows (source's inverse), kept on the overlay.
    public func timeline(of s: Double) -> Double {
      if reversed { return from + min(length, max(0, (b - s) / speed)) }
      return from + min(length, max(0, curve.map { $0.timeline(of: s - a, span: b - a) } ?? (s - a) / speed))
    }
    /// Whether it plays at normal speed all along.
    public var normalSpeed: Bool { curve == nil && speed == 1 }
    /// Whether its speed changes along it (a curve, a velocity effect): its trims, its split and its sound then go
    /// through its timing.
    public var timed: Bool { (curve != nil || velocity != nil) && !photo }
    /// Footage seconds a timeline second on average: its speed, or with a curve the curve's average.
    public var averageSpeed: Double { curve != nil && length > 0 ? (b - a) / length : speed }
    /// Its footage and how it's timed as a piece's (its speed or curve), for the piece's own maps between the timeline
    /// and the footage (Piece.footageMap): one implementation of where a trim's edge lands. (And what the clip's own
    /// Speed panels read on an overlay.)
    public var timing: Piece {
      var p = Piece(clip: clip, a: a, b: b, photo: photo)
      p.speed = speed; p.curve = curve; p.velocity = velocity; p.smooth = smooth; p.reversed = reversed && !photo
      return p
    }
    /// The footage second `t` timeline seconds from its start, as a trim moves an edge there: through its curve, and
    /// beyond its ends at the speed the curve has there (Piece.footage(atTimeline:)).
    func footage(atOffset t: Double) -> Double { timing.footage(atTimeline: t) }
    /// Timeline seconds from its start to footage second `s` (any s: beyond its ends, as a trim outwards would play it).
    func offset(toFootage s: Double) -> Double { timing.timeline(toFootage: s) }
    /// The share of its footage played by footage second `s`: 0 at its first frame, 1 at its last (a cut of its curve).
    func progress(_ s: Double) -> Double { b > a ? (s - a) / (b - a) : 0 }
    /// Its curve cut to footage `x`…`y` of what it had (a trim, a split's half), so every frame left plays exactly as
    /// before; nil with none.
    func curve(cutTo x: Double, _ y: Double) -> SpeedCurve? {
      guard let c = curve, b > a, y > x else { return curve }
      return c.restricted(progress(x), progress(y))
    }
    /// Its timing cut to footage `x`…`y` of what `old` had (its own footage already moved there): a velocity effect keeps
    /// its beats where they are on the footage and its timing is made from them again, a curve is cut to the footage left
    /// (as a piece's trim and split: cutVelocity, cutCurve), so every frame left plays and looks as before.
    public mutating func cutTiming(from old: ClipOverlayItem, to x: Double, _ y: Double) {
      guard old.b > old.a, y > x else { return }
      if let v = old.velocity {
        velocity = v.restricted(old.progress(x), old.progress(y))
        velocityTiming()
      } else { curve = old.curve(cutTo: x, y) }
    }
    /// A velocity overlay's timing, always made from its effect (a piece's velocityTiming): its curve from its beats and
    /// Speed (none when no two beats have its footage between them: it then plays at 1x), and its speed 1.
    mutating func velocityTiming() {
      guard let v = velocity else { return }
      curve = Velocity.curve(beats: v.beats, speed: v.speedSetting)
      speed = 1
    }
    /// Its grade's fields as the edit keeps them: what the editor doesn't set, then Adjust's fields and its filter.
    var gradeFields: [String: Any] {
      var d = gradeRest.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] } ?? [:]
      for (k, v) in adjust { d[k] = v }
      for (k, v) in maps { d[k] = v }
      if let f = filter { d["filter"] = f; if filterAmount != 1 { d["filterAmount"] = filterAmount }; if filterBuiltin { d["filterBuiltin"] = true } }
      return d
    }
    /// Its own grade as the saved video draws it, nil for none: what the preview draws too.
    public var grade: EditDocument.Grade? {
      let d = gradeFields
      guard !d.isEmpty, let data = try? JSONSerialization.data(withJSONObject: d) else { return nil }
      return try? JSONDecoder().decode(EditDocument.Grade.self, from: data)
    }
  }

  /// A transition at a cut (EditDocument.Transition).
  public struct CutTransition: Equatable, Sendable {
    public var kind: String
    /// Seconds.
    public var dur: Double
    /// A generated one, as it was made (`auto` in the edit), until the person changes it. Any transition set from the
    /// timeline is theirs (false), so changing a generated one makes it theirs.
    public var auto: Bool
    public init(kind: String, dur: Double, auto: Bool = false) { self.kind = kind; self.dur = dur; self.auto = auto }
  }

  /// An audio track (EditDocument.AudioTrack) on the audio lane: `clip` from source second `srcIn`, on the timeline
  /// from `from` to `to`, at `speed` (its Speed: `length * speed` source seconds play in its `length`). A built-in sound
  /// effect (EditDocument.Sound) is one too, its clip "sound:<name>" (SoundLibrary.clip): it sits on its moment of the footage, as the edit's sounds do; split or trimmed at its
  /// start, the part left plays from `srcIn` where it was.
  public struct Track: Equatable, Sendable {
    public var clip: String
    public var srcIn: Double
    public var from: Double
    public var to: Double
    /// On top of its levelling; <= -60 mutes.
    public var gainDb = 0.0
    public var fadeInMs = 0.0
    public var fadeOutMs = 0.0
    /// What the lane calls it (EditDocument.AudioTrack.title): nil for a built-in sound, or one added before titles or
    /// by an AI (`name` makes one up).
    public var title: String?
    /// A voice filter (VoiceFilters) its sound goes through, nil for none.
    public var filter: String?
    /// A remade take of another sound: the Media id it was remade from, nil for a track playing its own sound. A text
    /// whose speech that was keeps its link through it (speechTracks).
    public var voiceOf: String?
    /// Beats: marks on its sound, in seconds of its own file (TrackBeats.swift), nil for none. A built-in sound has none.
    public var beatMarks: BeatMarks?
    /// Speed (the clip's Speed › Normal on a sound, 0.1x–100x: `rates`): how fast its sound plays, 1 as recorded. A
    /// built-in sound effect has none.
    public var speed = 1.0
    /// Change audio pitch: at another speed the pitch follows it, as a record's does; off, the voice keeps its pitch.
    public var changePitch = false
    /// Deactivated audio track (`V` shortcut): muted and dimmed on timeline without deleting.
    public var disabled = false
    /// Stereo channel routing (e.g., Fill right with left).
    public var channelMode: EditDocument.AudioChannelMode? = nil
    public var normalizeDb: Double? = nil
    public var rowMuted = false
    /// The source seconds it plays: its length at its speed.
    public var srcLength: Double { length * speed }
    /// Its source second at timeline time t.
    public func source(at t: Double) -> Double { srcIn + (t - from) * speed }
    /// The timeline time its source second s plays at (outside the block too).
    public func timeline(of s: Double) -> Double { from + (s - srcIn) / speed }
    /// A mark that follows it through edits while the editor's open (markTrack), never saved.
    var mark = TrackMark()
    /// Snapshot of a track's base gain and volume keyframes saved before a desktop row-mute toggle
    /// so unmuting restores the exact authored mix/ducking envelope (even after saving & reopening).
    public struct MuteSnapshot: Codable, Equatable, Sendable {
      public struct SavedVolume: Codable, Equatable, Sendable {
        public var t: Double
        public var volume: Double
        public init(t: Double, volume: Double) { self.t = t; self.volume = volume }
      }
      public var gainDb: Double
      public var keyframeVolumes: [SavedVolume]
      public init(gainDb: Double, keyframeVolumes: [SavedVolume] = []) {
        self.gainDb = gainDb
        self.keyframeVolumes = keyframeVolumes
      }
      enum CodingKeys: String, CodingKey {
        case gainDb
        case keyframeVolumes = "keyframes"
      }
      public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        gainDb = try c.decode(Double.self, forKey: .gainDb)
        keyframeVolumes = try c.decodeIfPresent([SavedVolume].self, forKey: .keyframeVolumes) ?? []
      }
      public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(gainDb, forKey: .gainDb)
        if !keyframeVolumes.isEmpty {
          try c.encode(keyframeVolumes, forKey: .keyframeVolumes)
        }
      }
      /// Drops invalid/non-finite entries and orders saved keyframes chronologically.
      static func tidy(_ snap: MuteSnapshot?) -> MuteSnapshot? {
        guard var snap, snap.gainDb.isFinite else { return nil }
        snap.keyframeVolumes = snap.keyframeVolumes
          .filter { $0.t.isFinite && $0.volume.isFinite }
          .sorted { $0.t < $1.t }
        return snap
      }
    }
    /// The desktop audio row this track was dragged onto (transient, not saved; participates in undo).
    public var laneRow = LaneRow()
    /// Stable ephemeral identity carried across trims, moves, and edits while open (ignored by Equatable, not saved).
    public var token = ItemToken()
    /// Saved mix/envelope before a desktop row-mute toggle (persisted while muted so reopening preserves unmute).
    public var preMute: MuteSnapshot? = nil
    /// The edit's track (or sound) it came from (its other fields come along), nil for a new one.
    public var origin: Int?
    /// Volume keyframes: its level at moments of its sound (source seconds), each `volume` dB as `gainDb` is.
    public var keyframes: [EditDocument.Keyframe] = []
    public var length: Double { to - from }
    /// The built-in sound it plays, nil for a track.
    public var sound: String? { SoundLibrary.name(clip: clip) }
    /// What sort of sound it is, from where it came (the lane colours each sort): by its Media id (ProjectStore.adoptMade's
    /// prefixes) or the built-in sound it names.
    public enum Kind: Sendable { case music, voice, extracted, effect, speech }
    public var kind: Kind {
      if sound != nil || clip.hasPrefix("sound-") { return .effect }
      if clip.hasPrefix("speech-") { return .speech }
      if clip.hasPrefix("voice-") { return .voice }
      if clip.hasPrefix("music-") { return .music }
      return .extracted
    }
    /// What the lane calls it: its title; a built-in sound's own name; or, for a clip with neither, one made from its
    /// Media id ("voice-3": Voiceover 3), or the id itself for a video or a song kept under its own name.
    public var name: String {
      if let title, !title.isEmpty { return title }
      if let sound { return SoundLibrary.title(sound) }
      let parts = clip.split(separator: "-", omittingEmptySubsequences: false)
      guard parts.count == 2, let n = Int(parts[1]), let what = ["voice": "Voiceover", "music": "Music", "sound": "Sound effect", "speech": "Text to audio"][String(parts[0])] else { return clip }
      return "\(what) \(n)"
    }
    /// Seconds from the sound's own start to its loudest moment (what lands on an EditDocument.Sound's `at`).
    var peak: Double { sound.flatMap { SoundLibrary.timing[$0]?.peak } ?? 0 }
    /// Where the sound's loudest moment is on the timeline (an EditDocument.Sound's `at`), even if it's been trimmed
    /// away: where the sound keeps its place on the footage.
    var at: Double { from - srcIn + peak }
    public init(clip: String, srcIn: Double, from: Double, to: Double, gainDb: Double = 0, fadeInMs: Double = 0, fadeOutMs: Double = 0, title: String? = nil) {
      self.clip = clip; self.srcIn = srcIn; self.from = from; self.to = to; self.gainDb = gainDb
      self.fadeInMs = fadeInMs; self.fadeOutMs = fadeOutMs; self.title = title
    }
  }

  public static let shortest = 0.1          // seconds on the timeline: no piece gets shorter than this (but see `oneFrame`)
  /// The edit's frame rate (`format.fps`, 30 when it has none): a trim or split can leave a clip, a photo, an overlay, a
  /// text or a sticker as short as one of its frames.
  public internal(set) var fps = 30
  /// One frame of the edit, to the thousandth below: the least a trim or split leaves (its edge then put on a frame's
  /// edge, `frameLength`, so it shows in exactly that many frames of the saved video; one frame there is this or a
  /// thousandth more).
  public var oneFrame: Double { Self.floorMs(1 / Double(fps)) }
  /// The edge before frame k: the last thousandth strictly before it starts (k / fps), so a piece ending there never
  /// shows it, and one starting there does, whatever a sum's last bit (a frame on a thousandth, 1.4 s at 60, included).
  func frameEdge(_ k: Double) -> Double { k <= 0 ? 0 : Self.round(Self.ceilMs(k / Double(fps)) - 0.001) }
  /// Where a piece starting with frame k starts: the last thousandth at or before it (a start may be on the frame: a
  /// piece shows the frame at its start), so one already on a frame stays where it is.
  func frameStartEdge(_ k: Double) -> Double { k <= 0 ? 0 : Self.floorMs(k / Double(fps)) }

  /// A span under the shortest put on frames: its start at the frame nearest it (`frameStartEdge`), its end as many frames on as
  /// its length is nearest to (at least one). Moved or carried along anywhere, it then still shows in exactly that many
  /// frames of the saved video. One of the shortest or longer is as it was. (Idempotent: one on frames stays put.)
  /// `keepingEnd`: its end on the edge of the frame nearest it and its start that many frames before (a start trimmed).
  public func onFrames(_ from: Double, _ to: Double, keepingEnd: Bool = false) -> (from: Double, to: Double) {
    guard to - from < Self.shortest - 1e-9, to > from, from.isFinite, to.isFinite else { return (from, to) }
    let r = Double(fps), n = max(1, ((to - from) * r).rounded())
    if keepingEnd { let k = max(n, (to * r).rounded()); return (frameStartEdge(k - n), frameEdge(k)) }
    let j = max(0, (from * r).rounded())
    return (frameStartEdge(j), frameEdge(j + n))
  }

  /// Every text, sticker and overlay (not on a curve) under the shortest put on frames (`onFrames`), after the clips
  /// change under them. A caption from a script or a file stays at its time.
  mutating func shortOnesOnFrames() {
    for i in texts.indices { textOnFrames(i) }
    for i in overlays.indices { stickerOnFrames(i) }
    for i in clipOverlays.indices { clipOverlayOnFrames(i) }
  }

  /// A text under the shortest put on frames (`onFrames`; `keepingEnd`: a start trimmed): its keyframes stay where they
  /// were on it, its speech goes with its start. Not a caption made from a script or a file (at its time, as its voice).
  mutating func textOnFrames(_ i: Int, keepingEnd: Bool = false) {
    guard texts.indices.contains(i), texts[i].caption != true, texts[i].length < Self.shortest - 1e-9 else { return }
    let (f, t) = onFrames(texts[i].from, texts[i].to, keepingEnd: keepingEnd), was = texts[i].from
    guard f != was || t != texts[i].to else { return }
    texts[i].keyframes = Keyframes.shifted(texts[i].keyframes, by: was - f)
    moveSpeech(of: i, by: f - was)
    texts[i].from = f; texts[i].to = t
  }

  /// A sticker under the shortest put on frames (`onFrames`), its keyframes where they were on it.
  mutating func stickerOnFrames(_ i: Int, keepingEnd: Bool = false) {
    guard overlays.indices.contains(i), overlays[i].length < Self.shortest - 1e-9 else { return }
    let (f, t) = onFrames(overlays[i].from, overlays[i].to, keepingEnd: keepingEnd), was = overlays[i].from
    guard f != was || t != overlays[i].to else { return }
    overlays[i].keyframes = Keyframes.shifted(overlays[i].keyframes, by: was - f)
    overlays[i].from = f; overlays[i].to = t
    Self.fitMotions(&overlays[i])
  }

  /// An overlay (not on a curve) under the shortest put on frames (`onFrames`): its start, and its footage's end (a
  /// reversed one's start) for the length (no further than its footage goes).
  /// `keepingEnd` (a start trimmed): the footage at its end stays, its start's footage follows the start.
  mutating func clipOverlayOnFrames(_ i: Int, keepingEnd: Bool = false) {
    guard clipOverlays.indices.contains(i) else { return }
    let o = clipOverlays[i]
    guard !o.timed, o.length < Self.shortest - 1e-9, o.length > 0 else { return }
    let (f, t) = onFrames(o.from, o.to, keepingEnd: keepingEnd), length = t - f
    guard f != o.from || abs(length - o.length) > 1e-9 else { return }
    let whole = sourceLength[o.clip] ?? .infinity, before = clipOverlaysShowing(with: i)
    // (the end of its footage, a forward video's out; a reversed one plays its footage back, so its out is at its start)
    let growsOut = keepingEnd == o.reversed
    if o.photo { clipOverlays[i].b = Self.round(o.a + length * o.speed) }
    else if growsOut {
      let b = Self.footage(o.a + length * o.speed, o.speed)
      guard b <= whole + 1e-9 else { return }          // (its footage runs out first: it stays as it is, the frames it has)
      clipOverlays[i].b = b
    } else {
      let a = Self.footage(o.b - length * o.speed, o.speed)
      guard a >= -1e-9 else { return }                  // (the same at its footage's start)
      clipOverlays[i].a = max(0, a)
    }
    clipOverlays[i].from = keepingEnd ? Self.round(max(0, t - clipOverlays[i].length)) : f
    // (a photo's keyframes are seconds on it: where they were on the timeline)
    if o.photo { clipOverlays[i].keyframes = Keyframes.shifted(o.keyframes, by: o.from - clipOverlays[i].from) }
    if !clipOverlayFits(i, was: before) { clipOverlays[i] = o }   // (never more on screen at once than can show)
  }
  /// A leftover a delete by words keeps to hold part of a word that wasn't picked can be shorter than `shortest`, but never
  /// shorter than this (seconds on the timeline): the preview can't show less (CMTime at timescale 600 truncates it).
  public static let tiniest = 0.002
  public static let muted = -60.0
  /// A curve's speeds (0.1x–10x).
  public static let speeds = EditDocument.Piece.speeds
  /// An overlay's speeds, a piece's (0.1x–100x).
  public static let overlayRates = EditDocument.ClipOverlay.rates
  /// Speed › Normal's (0.1x–100x).
  public static let rates = EditDocument.Piece.rates

  public var pieces: [Piece]
  /// The edit's width and height in pixels (EditDocument.Format): Auto reframe's ✓ changes it (setShape).
  public struct Shape: Equatable, Sendable {
    public var width: Int, height: Int
    public init(width: Int, height: Int) { self.width = width; self.height = height }
    public var aspect: Double { Double(width) / Double(max(1, height)) }
  }
  public private(set) var shape: Shape
  /// Whether setShape changed it here: only then does `apply` write a format (a cut made without an edit, `firstCut`,
  /// has the default shape and must leave the video's own alone).
  private(set) var shapeSet = false
  /// How the rest follows a new shape (setShape): the clips still filling it (Auto reframe's ✓), or each shown whole as
  /// it was, with bars.
  public enum ShapeRule: String, Sendable { case fill, whole }
  /// The rule the shape was last changed by here (`apply` writes `format.textScale` by it).
  public private(set) var shapeRule = ShapeRule.fill
  /// How many times bigger type is than when this cut was made: each change of shape's own factor (the width's by
  /// `.whole`, the shorter side's by `.fill`) multiplied together, so the edit's own parts that the cut doesn't hold (the
  /// AI's blocks, the cover's layers) follow the texts exactly, whichever rules got it here.
  public private(set) var shapeType = 1.0
  /// The cut as `changed` compares it: without the name its shape was picked by, which no saved edit carries, and, with
  /// type the size it began at, without the memory of having changed shape (a shape and back is the shape it was).
  public var unnamed: TimelineCut {
    var c = self
    c.shapeName = nil
    if c.shapeType == 1 { c.shapeSet = false; c.shapeRule = .fill }
    return c
  }
  /// The name the shape was picked by in the Ratio panel when it isn't the shape's own ("Original": the first clip's
  /// shape), so the tile lit and the undo message follow the tap. Never saved: an edit opened again is named by its shape.
  public private(set) var shapeName: String?
  /// The audio lane, in the edit's order.
  public internal(set) var tracks: [Track]
  /// The text lane, in the edit's order.
  public internal(set) var texts: [TextItem] = []
  /// The overlay lane (stickers and pictures laid over the video), in the edit's order.
  public internal(set) var overlays: [OverlayItem] = []
  /// The clip overlay lane (videos and photos laid over the main track: TimelineCutClipOverlays.swift), in the edit's
  /// order, back to front: a later one is drawn in front, and the lane shows it on a lower row (clipOverlayRows).
  public var clipOverlays: [ClipOverlayItem] = []
  /// The effects lane (the edit's creatorEffects, the render's: TimelineCutEffects.swift), back to front.
  public internal(set) var creatorEffects: [EditDocument.CreatorEffect] = []
  /// The filter lane (the edit's filterBlocks: FilterBlocks.swift), back to front.
  public internal(set) var filterBlocks: [EditDocument.FilterBlock] = []
  /// The Graphics lane (the edit's graphicClips: GraphicClips.swift), back to front.
  public internal(set) var graphicClips: [EditDocument.GraphicClip] = []
  /// Mute clip audio: the pieces' own sound off (EditDocument.AudioPlan.muteClips).
  public private(set) var muteClips: Bool
  /// Reduce noise: each video's sound cleaned before it's mixed, by strength 0…1 (EditDocument.AudioPlan.voiceEnhance).
  /// It's the video's, so every piece of it and its extracted sound are cleaned alike, as the render does.
  public private(set) var voiceEnhance: [String: Double]
  /// Isolate voice › Remove voice: the videos whose sound plays with the voice taken out (EditDocument.AudioPlan.removeVoice).
  /// A video is in this or in `voiceEnhance`, never both.
  public private(set) var removeVoice: Set<String>
  /// The captions lane's changes (TimelineCutCaptions.swift): the edit's `captions` as the person fixes them.
  public internal(set) var captionEdits: CaptionEdits
  /// Each clip's source length in seconds (trims can't reach past it). Photos: none.
  public var sourceLength: [String: Double]
  /// The clips that are photos.
  public let photos: Set<String>
  /// The rest of each of the edit's pieces' grades (by its place in the edit), the fields the editor doesn't set (an AI's
  /// tint, bloom, duotone…), as JSON: what a piece lifted onto the overlay lane takes with it (Overlay). Read
  /// once from the edit; no part of what the cut is (two cuts are never different by it).
  struct PieceGrades: Equatable, Sendable {
    var rest: [Int: String] = [:]
    /// The edit's own grade, which every piece is drawn with under its own (Renderer.grade), as
    /// JSON: a clip lifted onto the overlay lane, which has only its own, takes it along so it looks the same.
    var edit: String?
    /// Its fields Adjust's sliders set: what a keyframe's unset slider shows (Keyframes.adjust's `under`).
    var editAdjust: [String: Double] = [:]
    static func == (_: Self, _: Self) -> Bool { true }
  }
  var pieceGrades = PieceGrades()
  /// The edit's own grade's Adjust fields, which a clip's slider at 0 shows (Keyframes.adjust's `under`).
  public var editAdjust: [String: Double] { pieceGrades.editAdjust }

  public init(edit: [String: Any], photos: Set<String> = [], sourceLength: [String: Double] = [:]) {
    self.sourceLength = sourceLength
    self.photos = photos
    shape = Self.shape(of: edit)
    fps = Self.fps(of: edit)
    for (i, p) in ((edit["pieces"] as? [[String: Any]]) ?? []).enumerated() {
      if let r = Self.gradeRest(p["grade"]) { pieceGrades.rest[i] = r }
    }
    if let g = edit["grade"] as? [String: Any], !g.isEmpty, JSONSerialization.isValidJSONObject(g),
       let data = try? JSONSerialization.data(withJSONObject: g, options: .sortedKeys) {
      pieceGrades.edit = String(decoding: data, as: UTF8.self)
      pieceGrades.editAdjust = (try? JSONDecoder().decode(EditDocument.Grade.self, from: data))?.adjustValues ?? [:]
    }
    pieces = ((edit["pieces"] as? [[String: Any]]) ?? []).prefix(Self.mostOnALane).enumerated().compactMap { i, p in
      guard let clip = p["clip"] as? String, let a = Self.time(p["in"]), let b = Self.time(p["out"]), b > a else { return nil }
      let speed = Self.num(p["speed"]).map { min(Self.rates.upperBound, max(Self.rates.lowerBound, $0)) } ?? 1
      let crop = (p["crop"] as? [String: Any]).flatMap { c -> EditDocument.Rect? in
        guard let x = Self.num(c["x"]), let y = Self.num(c["y"]), let w = Self.num(c["w"]), let h = Self.num(c["h"]) else { return nil }
        return EditDocument.Rect(x: x, y: y, w: w, h: h)
      }
      let grade = (p["grade"] as? [String: Any]) ?? [:]
      let adjust = grade.reduce(into: [String: Double]()) { d, kv in if Adjust.keys.contains(kv.key), let v = Self.num(kv.value) { d[kv.key] = v } }
      let maps = grade.reduce(into: [String: [String: [Double]]]()) { d, kv in
        guard Adjust.mapKeys.contains(kv.key), let m = kv.value as? [String: Any] else { return }
        let named = m.compactMapValues { v in (v as? [Any]).map { $0.compactMap(Self.num) } }
        if !named.isEmpty { d[kv.key] = named }
      }
      var piece = Piece(clip: clip, a: a, b: b, gainDb: Self.num(p["gainDb"]), photo: photos.contains(clip), origin: i, speed: speed, changePitch: p["changePitch"] as? Bool == true,
                   curve: (Self.decode(p["curve"]) as SpeedCurve?).flatMap { $0.knots == nil ? nil : $0 },
                   velocity: (Self.decode(p["velocity"]) as VelocityEffect?).flatMap { $0.known ? $0 : nil }, crop: crop,
                   tilt: Self.num(p["tilt"]) ?? 0, adjust: adjust, maps: maps, filter: grade["filter"] as? String,
                   filterAmount: Self.num(grade["filterAmount"]).map { min(1, max(0, $0)) } ?? 1, filterBuiltin: grade["filterBuiltin"] as? Bool == true,
                   quality: Self.decode(p["quality"]), background: Self.decode(p["background"]), pushIn: Self.num(p["pushIn"]),
                   transform: Self.decode(p["transform"]), ground: Self.decode(p["ground"]), opacity: Self.num(p["opacity"]).map { min(1, max(0, $0)) },
                   chroma: Self.decode(p["chroma"]), enter: Self.decode(p["enter"]), exit: Self.decode(p["exit"]),
                   changeBG: Self.decode(p["changeBG"]), mask: ShapeMasks.tidy(Self.decode(p["mask"])))
      piece.frozen = Self.decode(p["frozen"])
      piece.combo = (p["combo"] as? String).flatMap { $0.isEmpty ? nil : $0 }
      // a velocity clip's saved `speed` is its curve's average, for what doesn't know curves: it plays at 1x where it
      // has no curve (velocityTiming)
      if piece.velocity != nil { piece.speed = 1 }
      if !piece.photo { piece.smooth = (p["smooth"] as? String).flatMap(SmoothSlowMo.init(rawValue:)) }
      if !piece.photo { piece.beatMarks = BeatMarks.tidy(Self.decode(p["beatMarks"])) }
      piece.motionBlur = MotionBlurs.tidy(Self.decode(p["motionBlur"]))
      if !piece.photo { piece.voiceFilter = VoiceFilters.named(p["voiceFilter"] as? String)?.id }   // (one this build doesn't know: none, as the render has it)
      if !piece.photo { piece.reframe = AutoReframe.tidy(Self.decode(p["reframe"])) }
      piece.ownCrop = piece.crop == nil ? nil : (Self.decode(p["ownCrop"]) as EditDocument.OwnCrop?).flatMap { $0.valid ? $0 : nil }
      if !piece.photo { piece.reversed = p["reverse"] as? Bool == true }
      piece.disabled = p["disabled"] as? Bool == true
      piece.channelMode = (p["channelMode"] as? String).flatMap(EditDocument.AudioChannelMode.init(rawValue:))
      piece.normalizeDb = piece.photo ? nil : Self.num(p["normalizeDb"]).flatMap { $0.isFinite ? $0 : nil }
      piece.slot = VideoTemplate.slotTag(p["slot"])
      // (each read on its own: one that isn't a keyframe is left out, not the rest with it)
      piece.keyframes = Keyframes.tidy(((p["keyframes"] as? [Any]) ?? []).compactMap { Self.decode($0) as EditDocument.Keyframe? })
      // (a keyframe's mask that leaves numbers out, as the AI may write it, holds the clip's own for them: what's drawn,
      // and what a keyframe added beside it or a split's edge takes)
      if let own = piece.mask?.numbers {
        for k in piece.keyframes.indices { piece.keyframes[k].mask = piece.keyframes[k].mask.map { own.merging($0) { $1 } } }
      }
      // (and a keyframe's Chroma key the same: a slider it leaves out is the clip's own)
      if let own = piece.chroma?.sliders {
        for k in piece.keyframes.indices { piece.keyframes[k].chroma = piece.keyframes[k].chroma.map { own.merging($0) { $1 } } }
      }
      return piece
    }
    let own = Self.effects(in: edit), lifted = Self.liftedEffects(in: edit, own: own, duration: pieces.reduce(0) { $0 + $1.length })
    // (the AI's timed effects that open as blocks too: written as blocks from then on, apply)
    creatorEffects = lifted.map(\.block) + own
    filterBlocks = Self.filterBlocks(in: edit)
    graphicClips = Self.graphicClips(in: edit)
    let audio = (edit["audio"] as? [String: Any]) ?? [:]
    muteClips = audio["muteClips"] as? Bool == true
    voiceEnhance = ((audio["voiceEnhance"] as? [String: Any]) ?? [:]).compactMapValues { v in
      Self.num(v).flatMap { $0.isFinite && $0 > 0 && $0 <= 1 ? $0 : nil }
    }
    removeVoice = Set((audio["removeVoice"] as? [Any] ?? []).compactMap { $0 as? String })
    for clip in removeVoice { voiceEnhance[clip] = nil }          // Remove voice wins (VoiceCleaning.of)
    captionEdits = CaptionEdits(edit["captions"] as? [String: Any])
    tracks = []
    // (the video's end: an overlay past the main track's end makes it later, as the render plays it; read off the edit, as
    // the overlays themselves are read further down)
    let video = ((edit["clipOverlays"] as? [[String: Any]]) ?? []).prefix(EditSafety.most(on: "clipOverlays")).reduce(duration) { end, o in
      guard let a = Self.time(o["in"]), let b = Self.time(o["out"]), let from = Self.time(o["from"]), b > a, from >= 0 else { return end }
      let speed = Self.num(o["speed"]).flatMap { $0 > 0 ? min(Self.overlayRates.upperBound, max(Self.overlayRates.lowerBound, $0)) : nil } ?? 1
      let curve = (Self.decode(o["curve"]) as SpeedCurve?).flatMap { $0.knots == nil ? nil : $0 }
      return max(end, from + (photos.contains(o["clip"] as? String ?? "") ? b - a : curve.map { $0.length(span: b - a) } ?? (b - a) / speed))
    }
    tracks = ((audio["tracks"] as? [[String: Any]]) ?? []).prefix(EditSafety.most(on: "tracks")).enumerated().compactMap { i, t in
      guard let clip = t["clip"] as? String else { return nil }
      let srcIn = max(0, Self.time(t["srcIn"]) ?? 0), from = max(0, Self.time(t["from"]) ?? 0)
      let speed = Self.num(t["speed"]).flatMap { $0 > 0 ? min(Self.rates.upperBound, max(Self.rates.lowerBound, $0)) : nil } ?? 1
      // no `to`: the source's end or the video's, whichever comes first (as the render plays it)
      // (a `to` no video reaches is none: the source's end, as with no `to`)
      let to = Self.time(t["to"]) ?? min(video, sourceLength[clip].map { from + ($0 - srcIn) / speed } ?? video)
      guard to > from else { return nil }
      let fade = Self.num(t["fadeMs"]) ?? 300
      var tr = Track(clip: clip, srcIn: srcIn, from: from, to: to, gainDb: Self.num(t["gainDb"]) ?? 0,
                     fadeInMs: Self.num(t["fadeInMs"]) ?? fade, fadeOutMs: Self.num(t["fadeOutMs"]) ?? fade, title: t["title"] as? String)
      tr.filter = t["filter"] as? String
      tr.voiceOf = t["voiceOf"] as? String
      tr.beatMarks = BeatMarks.tidy(Self.decode(t["beatMarks"]))
      tr.speed = speed
      tr.changePitch = t["changePitch"] as? Bool == true
      tr.disabled = t["disabled"] as? Bool == true
      tr.channelMode = (t["channelMode"] as? String).flatMap(EditDocument.AudioChannelMode.init(rawValue:))
      tr.normalizeDb = Self.num(t["normalizeDb"]).flatMap { $0.isFinite ? $0 : nil }
      tr.keyframes = Keyframes.tidy(((t["keyframes"] as? [Any]) ?? []).compactMap { Self.decode($0) as EditDocument.Keyframe? })
      if !tr.heard { tr.preMute = Track.MuteSnapshot.tidy(Self.decode(t["preMute"])) }
      tr.origin = i
      return tr
    }
    tracks += ((audio["sounds"] as? [[String: Any]]) ?? []).prefix(EditSafety.most(on: "sounds")).enumerated().compactMap { i, d in
      guard let name = d["sound"] as? String, let timing = SoundLibrary.timing[name], let at = Self.time(d["at"]) else { return nil }
      let srcIn = min(timing.length, max(0, Self.num(d["srcIn"]) ?? 0)), from = at - timing.peak + srcIn, left = timing.length - srcIn
      let length = min(left, Self.num(d["dur"]).map { max(0, $0) } ?? left)
      guard length > 0 else { return nil }
      var tr = Track(clip: SoundLibrary.clip(name), srcIn: srcIn, from: from, to: from + length, gainDb: Self.num(d["gainDb"]) ?? 0,
                     fadeInMs: Self.num(d["fadeInMs"]) ?? 0, fadeOutMs: Self.num(d["fadeMs"]) ?? (length < left - 0.0005 ? 40 : 0))
      if !tr.heard { tr.preMute = Track.MuteSnapshot.tidy(Self.decode(d["preMute"])) }
      tr.origin = i
      return tr
    }
    texts = ((edit["texts"] as? [[String: Any]]) ?? []).prefix(Self.mostOnALane).enumerated().compactMap { i, d in
      guard let lines = d["lines"] as? [String], let size = Self.num(d["size"]), let top = Self.num(d["top"]),
            let from = Self.time(d["from"]), let to = Self.time(d["to"]), to > from else { return nil }
      var t = TextItem(lines: lines, size: size, top: top, from: from, to: to, font: d["font"] as? String, color: d["color"] as? String,
                      style: d["style"] as? String, align: d["align"] as? String, edge: d["edge"] as? String,
                      x: Self.num(d["x"]), rotate: Self.num(d["rotate"]), enter: Self.motion(d["enter"]), exit: Self.motion(d["exit"]),
                      loop: Self.motion(d["loop"]), lasting: d["lasting"] as? Bool, look: (d["look"] as? [String: Any]).flatMap(Self.look), opacity: Self.num(d["opacity"]),
                      template: d["template"] as? String, bubble: d["bubble"] as? String, bubbleFlip: d["bubbleFlip"] as? Bool, delay: Self.num(d["delay"]), origin: i)
      t.speech = d["speech"] as? String; t.voice = t.speech == nil ? nil : d["voice"] as? String
      t.spoken = t.speech == nil ? nil : d["spoken"] as? String
      t.typography = Self.typography(d["typography"])
      t.layer = Self.layerPlace(d["layer"])
      t.keyframes = Keyframes.tidy(((d["keyframes"] as? [Any]) ?? []).compactMap { Self.decode($0) as EditDocument.Keyframe? })
      t.caption = d["caption"] as? Bool == true ? true : nil
      t.voiceover = t.caption == true ? d["voiceover"] as? String : nil
      t.wrapSize = Self.num(d["wrapSize"]).flatMap { $0 > 0 ? $0 : nil }
      t.blend = (d["blend"] as? String).flatMap { $0.isEmpty ? nil : $0 }
      return t
    }
    overlays = ((edit["overlays"] as? [[String: Any]]) ?? []).prefix(EditSafety.most(on: "overlays")).enumerated().compactMap { i, d in
      guard let image = d["image"] as? String, let x = Self.num(d["x"]), let y = Self.num(d["y"]), let size = Self.num(d["size"]),
            let from = Self.time(d["from"]), let to = Self.time(d["to"]), to > from else { return nil }
      var o = OverlayItem(image: image, x: x, y: y, size: size, from: from, to: to, rotate: Self.num(d["rotate"]), flipX: d["flipX"] as? Bool,
                         flipY: d["flipY"] as? Bool, opacity: Self.num(d["opacity"]), cutout: d["cutout"] as? Bool, strokes: Self.strokes(d["strokes"]), aspect: Self.num(d["aspect"]),
                         enter: Self.motion(d["enter"]).flatMap { StickerAnimations.isMove($0.kind) ? $0 : nil },
                         exit: Self.motion(d["exit"]).flatMap { StickerAnimations.isMove($0.kind) ? $0 : nil },
                         loop: Self.motion(d["loop"]).flatMap { StickerAnimations.isLoop($0.kind) ? $0 : nil }, layer: Self.layerPlace(d["layer"]),
                         shape: Self.stickerShape(d["shape"]), origin: i)
      o.keyframes = Keyframes.tidy(((d["keyframes"] as? [Any]) ?? []).compactMap { Self.decode($0) as EditDocument.Keyframe? })
      return o
    }
    // (a shape with no box or one that can't be: its kind's, as the saved video draws it)
    for k in overlays.indices where overlays[k].shape != nil && !(overlays[k].aspect.map { $0 > 0 && $0.isFinite } ?? false) {
      overlays[k].aspect = overlays[k].shape.map { ShapeSticker.aspect($0.kind) }
    }
    clipOverlays = ((edit["clipOverlays"] as? [[String: Any]]) ?? []).prefix(EditSafety.most(on: "clipOverlays")).enumerated().compactMap { i, d in
      guard let clip = d["clip"] as? String, let a = Self.time(d["in"]), let b = Self.time(d["out"]), b > a, a >= 0,
            let from = Self.time(d["from"]), from >= 0, let x = Self.num(d["x"]), let y = Self.num(d["y"]),
            let size = Self.num(d["size"]), size > 0 else { return nil }
      // (a photo has no footage to start part-way into: it shows from 0 for as long, whatever `in` says; a frozen still no
      // file has yet, a freeze moved onto the lane, is a photo too: its frame is read from its clip, Self.isStillOfFrame)
      let still = photos.contains(clip) || Self.isStillOfFrame(d, clip: clip)
      var o = ClipOverlayItem(clip: clip, a: still ? 0 : a, b: still ? Self.round(b - a) : b, from: from, x: x, y: y, size: min(Self.largestZoom, size), rotate: Self.num(d["rotate"]),
                             flipX: d["flipX"] as? Bool, opacity: Self.num(d["opacity"]), gainDb: Self.num(d["gainDb"]), blend: d["blend"] as? String,
                             photo: still, origin: i)
      if !still, (o.gainDb ?? 0) <= Self.muted, let pm = Self.num(d["preMuteGainDb"]), pm.isFinite {
        o.preMuteGainDb = pm
      }
      // its other tools, each read as a piece's is (one that isn't what it should be is none)
      if !still { o.speed = Self.num(d["speed"]).flatMap { $0 > 0 ? min(Self.overlayRates.upperBound, max(Self.overlayRates.lowerBound, $0)) : nil } ?? 1 }
      // its speed curve, as a piece's is read (one with no usable point is none); its saved `speed` is then the curve's
      // average, for what doesn't know curves, and isn't its speed
      if !still, let c = (Self.decode(d["curve"]) as SpeedCurve?), c.knots != nil { o.curve = c; o.speed = 1 }
      // its velocity effect, as a piece's is read (a look nobody knows is none); it plays at 1x where it has no curve
      if !still, let v = (Self.decode(d["velocity"]) as VelocityEffect?), v.known { o.velocity = v; o.speed = 1 }
      if !still { o.smooth = (d["smooth"] as? String).flatMap(SmoothSlowMo.init(rawValue:)) }
      o.enter = Self.decode(d["enter"]); o.exit = Self.decode(d["exit"])
      o.combo = (d["combo"] as? String).flatMap { $0.isEmpty ? nil : $0 }
      Self.readGrade((d["grade"] as? [String: Any]) ?? [:], into: &o)
      o.crop = (Self.decode(d["crop"]) as EditDocument.Rect?).flatMap { [$0.x, $0.y, $0.w, $0.h].allSatisfy { $0.isFinite } && $0.w >= 1 && $0.h >= 1 ? $0 : nil }
      o.mask = ShapeMasks.tidy(Self.decode(d["mask"]))
      o.background = Self.decode(d["background"])
      let quality = (Self.decode(d["quality"]) as EditDocument.Quality?).flatMap { $0.isEmpty ? nil : $0 }
      o.quality = still ? quality?.onAStill : quality
      o.tilt = Self.num(d["tilt"]).flatMap { $0.isFinite && abs($0) <= 180 ? $0 : nil } ?? 0
      o.changePitch = !still && (d["changePitch"] as? Bool) == true
      // (one of the voice filters or Voice characters' made on the device, as the saved video plays it: a name nobody knows
      // is none)
      o.id = (d["id"] as? String).flatMap { $0.isEmpty ? nil : $0 }
      o.voiceFilter = still ? nil : VoiceFilters.named(d["voiceFilter"] as? String)?.id
      o.motionBlur = MotionBlurs.tidy(Self.decode(d["motionBlur"]))
      if !still { o.beatMarks = BeatMarks.tidy(Self.decode(d["beatMarks"])) }
      // (Auto reframe: a path needs its box, and never with Crop's Rotate: one written so is none)
      if !still, o.crop != nil, o.tilt == 0 { o.reframe = AutoReframe.tidy(Self.decode(d["reframe"])) }
      // (Reverse: at one speed; with a curve or a velocity effect it's read as forwards, as the render plays it)
      o.reversed = !still && (d["reverse"] as? Bool) == true && o.curve == nil && o.velocity == nil && o.speed <= 10
      // (each read on its own: one that isn't a keyframe is left out, not the rest with it; a photo's seconds count from
      // its `in`, which the editor reads as 0)
      o.keyframes = Keyframes.shifted(Keyframes.tidy(((d["keyframes"] as? [Any]) ?? []).compactMap { Self.decode($0) as EditDocument.Keyframe? }), by: still ? -a : 0)
      if let own = o.mask?.numbers {
        for k in o.keyframes.indices { o.keyframes[k].mask = o.keyframes[k].mask.map { own.merging($0) { $1 } } }
      }
      o.chroma = Self.decode(d["chroma"])
      // (a keyframe's Chroma key that leaves a slider out holds the overlay's own for it, as a piece's)
      if let own = o.chroma?.sliders {
        for k in o.keyframes.indices { o.keyframes[k].chroma = o.keyframes[k].chroma.map { own.merging($0) { $1 } } }
      }
      o.layer = Self.layerPlace(d["layer"])
      o.frozen = Self.decode(d["frozen"])
      o.disabled = d["disabled"] as? Bool == true
      o.channelMode = (d["channelMode"] as? String).flatMap(EditDocument.AudioChannelMode.init(rawValue:))
      o.normalizeDb = o.photo ? nil : Self.num(d["normalizeDb"]).flatMap { $0.isFinite ? $0 : nil }
      o.slot = VideoTemplate.slotTag(d["slot"])
      o.transition = Self.overlayTransition(d["transition"])
      o.border = (Self.decode(d["border"]) as EditDocument.Border?).flatMap { $0.width.isFinite && $0.width > 0 ? $0 : nil }
      o.shadow = d["shadow"] as? Bool == true
      let cards = ((d["backing"] as? [Any]) ?? []).compactMap { Self.decode($0) as EditDocument.Backing? }.prefix(EditDocument.ClipOverlay.mostBacking)
      o.backing = cards.isEmpty ? nil : Array(cards)
      o.glass = d["glass"] as? Bool == true
      o.innerZoom = EditDocument.ClipOverlay.tidyZoom(Self.decode(d["innerZoom"]))
      o.trail = (d["trail"] as? Int).flatMap { $0 > 0 ? min(8, $0) : nil }
      o.sticker = d["sticker"] as? Bool == true
      o.under = (d["under"] as? String).flatMap { $0 == "blur" || $0 == "dim" ? $0 : nil }
      o.tag = ClipOverlayTag(i)
      return o
    }
    liftOwnEffects()                                    // (an overlay's own effect, held on it: TimelineCutOwnEffects.swift)
    rowsFromOrder()
    // The transitions at the cuts, each with the clip it leads into: one set by hand, else a generated one (`auto`),
    // so the person sees and changes what plays there
    let list = (edit["transitions"] as? [[String: Any]]) ?? [], cuts = starts
    for i in pieces.indices.dropFirst() {
      let here = { (k: Int) in (list[k]["kind"] as? String) != nil && Self.num(list[k]["at"]).map { abs($0 - cuts[i]) < 0.05 } == true }
      guard let k = list.indices.first(where: { here($0) && list[$0]["auto"] as? Bool != true }) ?? list.indices.first(where: here) else { continue }
      pieces[i].transition = CutTransition(kind: list[k]["kind"] as! String, dur: Self.num(list[k]["dur"]) ?? Self.defaultLength(list[k]["kind"] as! String),
                                           auto: list[k]["auto"] as? Bool == true)
      pieces[i].transitionOrigin = k
    }
  }

  /// The main track's length: its pieces end to end.
  public var duration: Double { pieces.reduce(0) { $0 + $1.length } }
  /// Where the last enabled graphic clip ends.
  public var graphicsEnd: Double { graphicClips.reduce(0) { ($1.valid && $1.disabled != true) ? max($0, $1.to) : $0 } }
  /// How long the video is: the main track, or longer where an overlay, a text, a sound on the audio lane or a graphic
  /// clip runs past its end. The playhead, the time shown and the saved video go to here.
  public var videoLength: Double { max(clipOverlays.reduce(duration) { max($0, $1.to) }, textsEnd, tracksEnd, graphicsEnd) }
  /// Where the last visual element (main track, video/photo overlay, graphic clip, or text) ends.
  public var pictureEnd: Double { max(duration, clipOverlays.reduce(0) { max($0, $1.to) }, textsEnd, graphicsEnd) }
  /// Seconds of non-SFX audio extending past `pictureEnd` (producing a black-screen tail at the end of an export).
  public var trailingAudioSeconds: Double { max(0, tracksEnd - pictureEnd) }
  /// Trims or drops non-SFX audio tracks extending past `pictureEnd` so the export ends with the last visual clip.
  /// Returns the number of tracks adjusted or removed.
  @discardableResult
  public mutating func trimTrailingAudioToPictureEnd() -> Int {
    let limit = Self.round(pictureEnd)
    guard limit > 0, tracksEnd > limit + 0.0005 else { return 0 }
    var changed = 0
    var kept: [Track] = []
    kept.reserveCapacity(tracks.count)
    for var t in tracks {
      guard t.sound == nil, t.to > limit + 0.0005 else { kept.append(t); continue }
      changed += 1
      if t.from >= limit - Self.shortest + 1e-9 {
        continue
      }
      t.to = limit
      let maxFade = max(0.0, ((t.to - t.from) * 1000).rounded(.down))
      if t.fadeOutMs > maxFade { t.fadeOutMs = maxFade }
      kept.append(t)
    }
    tracks = kept
    return changed
  }
  /// Where the last sound on the audio lane ends (0 with none): the video goes on to here (EditDocument.duration counts a
  /// track's `to` the same way). A built-in sound effect isn't counted: it sits on its moment of the footage and is cut
  /// at the video's end, as before.
  public var tracksEnd: Double { tracks.reduce(0) { $1.sound == nil ? max($0, $1.to) : $0 } }

  /// A setting stored as JSON in the edit (Video quality, Remove BG), nil when it isn't one.
  private static func effects(in edit: [String: Any]) -> [EditDocument.CreatorEffect] {
    (edit["creatorEffects"] as? [Any]).map { Array($0.prefix(EditSafety.most(on: "creatorEffects"))) }.flatMap(EditSafety.data)
      .flatMap { try? JSONDecoder().decode([EditDocument.CreatorEffect].self, from: $0) } ?? []
  }
  /// The edit's timed effects that open as blocks on the effects lane (VideoEffects.liftable), with their places in
  /// `effects`: behind the lane's own (the render draws the timed ones first), as many as the lane has room for, each
  /// with an id of its own made from its place (the same every time the edit is read).
  static func liftedEffects(in edit: [String: Any], own: [EditDocument.CreatorEffect], duration: Double) -> [(at: Int, block: EditDocument.CreatorEffect)] {
    var taken = Set(own.map(\.id)), out: [(at: Int, block: EditDocument.CreatorEffect)] = []
    for (i, fx) in ((edit["effects"] as? [[String: Any]]) ?? []).enumerated() where own.count + out.count < CreatorEffects.limit {
      var id = "look-\(i)"
      while taken.contains(id) { id += "+" }
      guard let b = VideoEffects.block(fx, id: id, duration: duration) else { continue }
      taken.insert(id)
      out.append((i, b))
    }
    return out
  }
  /// An overlay's grade as the editor holds it: Adjust's fields, its screens', its filter and the rest.
  static func readGrade(_ grade: [String: Any], into o: inout ClipOverlayItem) {
    o.adjust = grade.reduce(into: [String: Double]()) { m, kv in if Adjust.keys.contains(kv.key), let v = Self.num(kv.value) { m[kv.key] = v } }
    o.maps = grade.reduce(into: [String: [String: [Double]]]()) { m, kv in
      guard Adjust.mapKeys.contains(kv.key), let named = kv.value as? [String: Any] else { return }
      let lists = named.compactMapValues { v in (v as? [Any]).map { $0.compactMap(Self.num) } }
      if !lists.isEmpty { m[kv.key] = lists }
    }
    o.filter = grade["filter"] as? String
    o.filterAmount = Self.num(grade["filterAmount"]).map { min(1, max(0, $0)) } ?? 1
    o.filterBuiltin = grade["filterBuiltin"] as? Bool == true
    o.gradeRest = Self.gradeRest(grade)
  }

  /// A grade's fields the editor doesn't set (anything but Adjust's, its screens' and the filter), as JSON with its keys
  /// in order; nil for none.
  static func gradeRest(_ grade: Any?) -> String? {
    let rest = ((grade as? [String: Any]) ?? [:]).filter { !Adjust.allKeys.contains($0.key) }
    guard !rest.isEmpty, JSONSerialization.isValidJSONObject(rest), let data = try? JSONSerialization.data(withJSONObject: rest, options: .sortedKeys) else { return nil }
    return String(decoding: data, as: UTF8.self)
  }
  static func decode<T: Decodable>(_ value: Any?) -> T? {
    // (EditSafety.data: nil for what isn't JSON, where JSONSerialization would raise, and its numbers held to what a
    // video can hold before the part's own reader has them)
    (value as? [String: Any]).flatMap(EditSafety.data).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
  }
  public static func encode<T: Encodable>(_ value: T?) -> Any? {
    value.flatMap { try? JSONEncoder().encode($0) }.flatMap { try? JSONSerialization.jsonObject(with: $0) }
  }

  /// Where a dragged edge snaps: the moment in `points` nearest to `t` within `within` seconds, nil when none is
  /// that close.
  public static func snap(_ t: Double, to points: [Double], within: Double) -> Double? {
    points.filter { abs($0 - t) <= within }.min { abs($0 - t) < abs($1 - t) }
  }

  /// The same where some of `points` are beats (`beats`: the times of the beat marks on the timeline, a clip's or a
  /// sound's). A beat catches only within a quarter of the gap to the beat next to it, so beats that sit close together
  /// at this zoom (a song's, every half second along the whole video) leave as much of the timeline free between them as
  /// they take: an edge or the playhead can always rest off the beat, and a cut can still go to a pause in the speech.
  /// The other points catch as they do.
  public static func snap(_ t: Double, to points: [Double], within: Double, beats: [Double]) -> Double? {
    guard !beats.isEmpty else { return snap(t, to: points, within: within) }
    let set = Set(beats)
    let plain = snap(t, to: points.filter { !set.contains($0) }, within: within)
    guard let beat = snapBeat(t, to: points.filter { set.contains($0) }, within: within) else { return plain }
    guard let plain else { return beat }
    return abs(beat - t) < abs(plain - t) ? beat : plain
  }

  /// The beat in `beats` nearest to `t`, when `t` is within `within` seconds of it and within a quarter of the gap to
  /// the beat next to it (marks within 5 ms of each other, a clip's and its song's on one beat, count as one).
  public static func snapBeat(_ t: Double, to beats: [Double], within: Double) -> Double? {
    var marks: [Double] = []
    for b in beats.sorted() where marks.last.map({ b - $0 > 0.005 }) ?? true { marks.append(b) }
    guard let k = marks.indices.min(by: { abs(marks[$0] - t) < abs(marks[$1] - t) }) else { return nil }
    let gap = min(k > 0 ? marks[k] - marks[k - 1] : .infinity, k + 1 < marks.count ? marks[k + 1] - marks[k] : .infinity)
    return abs(marks[k] - t) <= min(within, gap / 4) ? marks[k] : nil
  }

  /// The moments a dragged edge snaps to: the start, each cut between clips, the end, the audio lane's edges (all but
  /// track `except`'s), the texts', the overlay blocks' starts and ends on every row, the clips' beats (BeatMarks), the
  /// sounds' (TrackBeats.swift: not track `except`'s) and the overlays' (ClipOverlayBeats.swift: not overlay
  /// `exceptOverlay`'s).
  public func snapPoints(exceptTrack except: Int? = nil, exceptOverlay: Int? = nil) -> [Double] {
    let edges: [Double] = [0] + starts.dropFirst() + [duration]
    let sounds: [Double] = tracks.indices.filter { $0 != except }.flatMap { [tracks[$0].from, tracks[$0].to] }
    let blocks = clipOverlayEdges(except: exceptOverlay)
    let beats: [Double] = beatTimes() + trackBeatTimes(except: except) + clipOverlayBeatTimes(except: exceptOverlay)
    return edges + sounds + texts.flatMap { [$0.from, $0.to] } + blocks + beats
  }

  /// Every overlay block's start and end but overlay `except`'s: what a dragged edge catches on, among the rest
  /// (snapPoints), so copies on other rows line up.
  public func clipOverlayEdges(except: Int? = nil) -> [Double] {
    clipOverlays.indices.filter { $0 != except }.flatMap { [clipOverlays[$0].from, clipOverlays[$0].to] }
  }

  /// Timeline start of each piece.
  public var starts: [Double] {
    var t = 0.0
    return pieces.map { p in defer { t += p.length }; return t }
  }

  /// The piece under timeline time t (the last one at the very end).
  public func index(at t: Double) -> Int? {
    guard !pieces.isEmpty else { return nil }
    let s = starts
    return s.lastIndex { $0 <= t + 1e-9 } ?? 0
  }

  /// Splits the piece under timeline time t in two there. False when t is too close to either end.
  @discardableResult
  public mutating func split(at t: Double) -> Bool {
    let old = pieces; defer { soundsFollow(old) }
    guard let i = index(at: t), !pieces[i].isGap else { return false }
    let curved = pieces[i].velocity != nil || pieces[i].curve != nil, least = curved ? Self.shortest : oneFrame
    let at = curved ? t : frameCut(t, from: starts[i], to: starts[i] + pieces[i].length)
    // (a part put on frames shows a whole frame or more however short it is on the timeline: a last frame off a frame's edge)
    let snapped = abs(at - t) > 1e-9, need = snapped ? 0.001 : least
    let offset = at - starts[i]
    guard offset >= need - 1e-9, pieces[i].length - offset >= need - 1e-9 else { return false }
    // (a cut put on frames: its footage rounded towards the left part, so a slowed clip's thousandth of footage never
    // carries the cut past the frame it's before)
    let src = pieces[i].source(at: offset)
    let cut = !snapped ? Self.round(src) : pieces[i].reversed ? Self.ceilMs(src) : Self.floorMs(src)
    var second = pieces[i]
    second.token = ItemToken()
    // (each half has its own effect, under an id of its own: not when that's more effects than an edit can hold)
    if second.ownEffect != nil {
      guard drawnEffects.count < CreatorEffects.limit else { return false }
      second.ownEffect?.id = UUID().uuidString
    }
    // (cut along its footage as it plays: a reversed piece's first half is the footage after the cut)
    let f = pieces[i].progress(cut)
    // a velocity effect: each half keeps the beats on its own footage (and the
    // nearest beyond each end), placed along the whole curve, before the curve is cut
    if let v = pieces[i].velocity {
      second.velocity = v.restricted(f, 1); pieces[i].velocity = v.restricted(0, f)
    }
    // a curve: each half keeps its own part of it, so the two play exactly as the whole did (a velocity effect's is made
    // from its beats again, which comes to the same: Velocity.curve)
    if pieces[i].velocity != nil {
      Self.velocityTiming(&second); Self.velocityTiming(&pieces[i])
    } else if let c = pieces[i].curve {
      second.curve = c.restricted(f, 1); pieces[i].curve = c.restricted(0, f)
    }
    // keyframes: each half keeps those on its own footage (and those a trim hid beyond its outer end), with one added
    // at the cut on each side holding the values there, so the motion doesn't change (in play order: a reversed
    // piece's first half is the footage after the cut)
    (pieces[i].keyframes, second.keyframes) = Keyframes.split(pieces[i].keyframes, at: cut, reversed: pieces[i].reversed, rest: pieces[i].keyframeRest,
                                                                    a: pieces[i].a, b: pieces[i].b, under: editAdjust)
    second.transition = nil; second.transitionOrigin = nil   // a new cut: nothing on it yet
    // each half of a photo would push in from its own start and jump at the cut: cut by hand, it holds still
    if second.photo { second.pushIn = 0; pieces[i].pushIn = 0 }
    if pieces[i].reversed { second.b = cut; pieces[i].a = cut } else { second.a = cut; pieces[i].b = cut }
    pieces.insert(second, at: i + 1)
    // (an effect over the cut stays one block over both halves: it's on the effects lane, not the clip's)
    return true
  }

  public func pauseCut(at t: Double, speech: [String: SpeechCuts]) -> Double? {
    guard let i = index(at: t) else { return nil }
    let p = pieces[i], margin = Self.shortest * p.topSpeed
    guard !p.photo, p.b - p.a > 2 * margin, let s = speech[p.clip],
          let x = s.snap(p.source(at: t - starts[i]), edge: .split, within: (p.a + margin)...(p.b - margin)) else { return nil }
    return starts[i] + p.offset(of: x)
  }

  /// Where a trimmed edge let go inside a word goes (source time): the nearest pause within 0.3 s (SpeechCuts.snap),
  /// still leaving the piece its shortest length and inside its source. Nil when it wasn't inside a word or no pause
  /// is that near. The editor trims the cut from before the drag to it, so what sits on the footage is placed once.
  public func pauseEdge(_ i: Int, leading: Bool, speech: [String: SpeechCuts]) -> Double? {
    guard pieces.indices.contains(i), !pieces[i].photo, let s = speech[pieces[i].clip] else { return nil }
    let p = pieces[i], margin = p.trimFootage
    // (a curved or velocity clip's latest start and earliest end through its own speed, as its trims work them out)
    let timed = p.velocity != nil || p.curve != nil
    if p.reversed {
      // its first frame on the timeline is footage `b`: the start edge moves `b` (an end of the footage kept), the end
      // edge `a`, each leaving it the shortest length through its own speed
      let earliest = timed ? Self.ceilMs(p.footage(atTimeline: p.length - Self.shortest)) : p.a + margin
      let latest = timed ? Self.floorMs(p.footage(atTimeline: Self.shortest)) : p.b - margin
      if !leading { return latest >= 0 ? s.snap(p.a, edge: .start, within: 0...latest) : nil }
      let limit = sourceLength[p.clip] ?? .infinity
      return earliest <= limit ? s.snap(p.b, edge: .end, within: earliest...limit) : nil
    }
    let latest = timed ? Self.floorMs(p.footage(atTimeline: p.length - Self.shortest)) : p.b - margin
    let earliest = timed ? Self.ceilMs(p.footage(atTimeline: Self.shortest)) : p.a + margin
    if leading {
      guard latest >= 0 else { return nil }
      return s.snap(p.a, edge: .start, within: 0...latest)
    }
    let limit = sourceLength[p.clip] ?? .infinity
    guard earliest <= limit else { return nil }
    return s.snap(p.b, edge: .end, within: earliest...limit)
  }

  /// Removes a piece, the only one too: the timeline is left empty, with its + to add media, and an undo brings the clip
  /// back. What's on the lanes follows as when any clip is deleted.
  @discardableResult
  public mutating func delete(_ i: Int) -> Bool {
    guard pieces.indices.contains(i) else { return false }
    let old = pieces
    // an effect block over the clip loses only that part when linkage is on: what's over the clips either side stays
    let start = starts[i]
    if linkage {
      splitEffects(at: [start, start + pieces[i].length], dropping: (start, start + pieces[i].length))
      splitFilterBlocks(at: [start, start + pieces[i].length], dropping: (start, start + pieces[i].length))
      splitGraphicClips(at: [start, start + pieces[i].length], dropping: (start, start + pieces[i].length))
    }
    if pieces.count == 1 {
      let end = pieces[0].length
      pieces.removeAll()
      if linkage { soundsFollow(old, map: { t in t < end + 0.0005 ? nil : t }) }
      return true
    }
    defer { soundsFollow(old) }
    pieces.remove(at: i)
    sanitizeTransitions()
    return true
  }

  /// Cuts stretches of footage out of the main track and closes the gaps, in one step, as splitting at each end of each
  /// stretch and deleting what's between would (TimelineCutWords.swift says how much goes with a word).
  /// - Each stretch goes from every piece that shows that footage (footage shown twice loses it in both places, as a
  ///   caption word's key names both); stretches that touch or overlap are one cut, so footage goes once.
  /// - The footage left keeps its timing through the piece's own mapping: a speed curve is cut as a split cuts it
  ///   (`restricted`), a velocity effect keeps its beats where they are on the footage and its timing is made from them
  ///   again (velocityTiming), so every remaining frame plays and looks as before.
  /// - `keep` (the words not picked) is never cut, whatever the stretches and the pieces' edges: a stretch reaching into
  ///   one stops short of it.
  /// - A part left shorter than the shortest length (on the timeline) goes with the cut, so no sliver is left, unless it
  ///   holds speech that must stay: then it stays, shorter than the shortest length.
  /// - The parts keep the piece's settings (crop, grade, mask, stroke…), as a split's halves do. A transition into the
  ///   piece stays on its first part while its first frame is kept, and goes with the footage when it's cut; the new cuts
  ///   have none, as a split's.
  /// - Effects over a cut's ends are split there first (as split does), then everything on the footage follows it as a
  ///   delete moves it (soundsFollow on the editor's lanes, remapTimes when the edit is written): what started in a cut
  ///   stretch goes, what's after moves up by what was cut, music and voice-over stay put. Returns the timeline seconds
  ///   cut; 0 (nothing changed) when nothing would be cut, or when it would leave no footage.
  @discardableResult
  public mutating func cutFootage(_ spans: [FootageSpan], keep: [FootageSpan] = []) -> Double {
    let byClip = FootageSpan.merged(spans), held = FootageSpan.merged(keep)
    guard !byClip.isEmpty else { return 0 }
    let old = pieces, oldStarts = starts, oldLength = duration
    var out: [Piece] = [], gone: [(Double, Double)] = []      // gone: stretches of the old timeline
    var partsOf: [[Int]] = []                                    // each old piece's parts, by their place in `out`
    var room = CreatorEffects.limit - drawnEffects.count
    for (i, p) in pieces.enumerated() {
      let first = out.count
      defer { partsOf.append(Array(first..<out.count)) }
      guard !p.photo, p.b > p.a, let ranges = byClip[p.clip], ranges.contains(where: { $0.b > p.a + 0.0005 && $0.a < p.b - 0.0005 }) else { out.append(p); continue }
      let mustStay = (held[p.clip] ?? []).filter { $0.b > p.a && $0.a < p.b }
      // the cuts inside the piece, on the millisecond as a split's but never past their stretch (a start rounded up, an
      // end down), and never into what must stay (`keep`: the words not picked), whatever was asked
      var cuts: [(a: Double, b: Double)] = []
      for r in ranges where r.b > p.a + 0.0005 && r.a < p.b - 0.0005 {
        var bits = [(a: r.a <= p.a + 0.0005 ? p.a : Self.ceilMs(r.a), b: r.b >= p.b - 0.0005 ? p.b : Self.floorMs(r.b))]
        for k in mustStay {
          bits = bits.flatMap { c -> [(a: Double, b: Double)] in
            guard k.b > c.a, k.a < c.b else { return [c] }
            return [(c.a, min(c.b, Self.floorMs(k.a))), (max(c.a, Self.ceilMs(k.b)), c.b)]
          }
        }
        cuts += bits.filter { $0.b > $0.a + 0.0005 }
      }
      guard !cuts.isEmpty else { out.append(p); continue }
      func parts() -> [(a: Double, b: Double)] {
        var list: [(a: Double, b: Double)] = [], x = p.a
        for c in cuts { if c.a > x + 0.0005 { list.append((x, c.a)) }; x = max(x, c.b) }
        if x < p.b - 0.0005 { list.append((x, p.b)) }
        return list
      }
      func holds(_ x: Double, _ y: Double) -> Bool { mustStay.contains { $0.b > x && $0.a < y } }
      func short(_ x: Double, _ y: Double) -> Bool { Self.part(of: p, x, y).length < Self.shortest - 1e-9 }
      // a part shorter than the shortest length goes with the cut, unless it holds speech that must stay: then it stays,
      // short, rather than lose part of a word not picked (or, grown into the cut, keep part of the word that was picked:
      // a 0.05 s piece is better than an um half heard)
      // (and under 2 ms it goes anyway: the preview can't show it, CMTime at timescale 600, and 2 ms of a word isn't heard)
      var kept = cuts.isEmpty ? [p] : parts().filter { !short($0.a, $0.b) || holds($0.a, $0.b) && Self.part(of: p, $0.a, $0.b).length >= Self.tiniest }
        .map { Self.part(of: p, $0.a, $0.b, under: editAdjust) }
      if p.reversed { kept.reverse() }                            // (a reversed piece plays its later footage first)
      // (each part its own effect while the edit has room: one past the most an edit can hold
      // goes without, rather than the words not being cut)
      for n in kept.indices.dropFirst() where kept[n].ownEffect != nil {
        if room > 0 { kept[n].ownEffect?.id = UUID().uuidString; room -= 1 } else { kept[n].ownEffect = nil }
      }
      // what went, on the old timeline: everything of the piece outside the parts kept
      var t = oldStarts[i]
      for k in kept {
        let (first, last) = p.playOrder(k.a, k.b)
        let k0 = oldStarts[i] + p.offset(of: first)
        if k0 > t + 1e-9 { gone.append((t, k0)) }
        t = oldStarts[i] + p.offset(of: last)
      }
      if oldStarts[i] + p.length > t + 1e-9 { gone.append((t, oldStarts[i] + p.length)) }
      out += kept
    }
    guard !out.isEmpty, out != old else { return 0 }
    // an effect over a cut's end becomes one each side of it, as a split makes it (when the video has room for them)
    if linkage {
      for (t0, t1) in gone {
        // (at the cut's own times, not rounded: on a fast piece a time rounded to the millisecond can fall in the footage on
        // the wrong side of the cut; soundsFollow rounds where each half lands)
        for at in [t0, t1] {
          let halves = creatorEffects.flatMap { e -> [EditDocument.CreatorEffect] in
            guard e.from < at - 0.001, e.to > at + 0.001 else { return [e] }
            var left = e, right = e                  // (all it has, its Object too, with an id of its own)
            right.id = UUID().uuidString
            left.to = at; right.from = at
            (left.keyframes, right.keyframes) = Self.splitEffectKeyframes(e, at: at)   // (each part its own, one at the cut)
            return [left, right]
          }
          if halves.count + ownEffectsCount <= CreatorEffects.limit { creatorEffects = halves }   // (own effects count too)
          splitFilterBlocks(at: at)                      // (a filter block too)
          splitGraphicClips(at: at)                      // (and a graphic clip, advancing srcIn on the right half)
        }
      }
    }
    let synced = syncedTracks()
    pieces = out
    tracks = Self.cutSynced(tracks, synced: synced, old: old, oldStarts: oldStarts, partsOf: partsOf, new: out)
    soundsFollow(old)
    return Self.round(oldLength - duration)
  }

  /// The part of piece `p` from source `x` to `y`, timed as it was there (a split's and a trim's way).
  static func part(of p: Piece, _ x: Double, _ y: Double, under: [String: Double] = [:]) -> Piece {
    guard x != p.a || y != p.b else { return p }
    var q = p
    let (first, last) = p.playOrder(x, y)
    let f0 = p.progress(first), f1 = p.progress(last)
    q.a = x; q.b = y
    // keyframes as a split cuts them: a keyframe added at each new edge, those a trim hid beyond the old edges kept
    // (footage x to y whichever way it plays: the edges are the footage's)
    q.keyframes = Keyframes.part(p.keyframes, from: x == p.a ? nil : x, to: y == p.b ? nil : y, rest: p.keyframeRest, shown: x...y, under: under)
    if let v = p.velocity {
      q.velocity = v.restricted(f0, f1)
      velocityTiming(&q)
    } else if let c = p.curve {
      q.curve = c.restricted(f0, f1)
    }
    if first != p.played(0) { q.transition = nil; q.transitionOrigin = nil }    // a new cut: nothing on it yet
    return q
  }

  /// The audio lane's tracks that are their pictures' own sound (Extract audio's: the same clip, playing the same moment
  /// of it at the same moment of the timeline as a piece at normal speed shows it, all along the track), each with the
  /// pieces it's in step with. Music, a voice-over, or a track moved or trimmed out of step isn't one.
  public func syncedTracks() -> [Int: [Int]] {
    let s = starts
    var out: [Int: [Int]] = [:]
    for (k, t) in tracks.enumerated() where t.sound == nil && t.length > 0 && t.speed == 1 {
      var covered = 0.0, with: [Int] = []
      for (i, p) in pieces.enumerated() where p.clip == t.clip && !p.photo && p.normalSpeed && !p.reversed {
        let o0 = max(t.from, s[i]), o1 = min(t.to, s[i] + p.length)
        guard o1 > o0 + 1e-6, abs((t.srcIn - t.from) - (p.a - s[i])) < 0.002 else { continue }
        covered += o1 - o0; with.append(i)
      }
      if !with.isEmpty, covered >= t.length - 0.002 { out[k] = with }
    }
    return out
  }

  /// Synced tracks (syncedTracks, of the pieces before) cut as their pictures were, stretch for stretch, so picture and
  /// sound stay in step: each becomes a track for each part of its pieces still showing its footage, placed where that part
  /// now plays (its fade in on the first, its fade out on the last, none at the new cuts, as splitTrack leaves them), parts
  /// that still follow on one from another kept one block. A track whose footage all went goes. Other tracks stay where
  /// they are on the timeline, as a delete leaves them.
  static func cutSynced(_ tracks: [Track], synced: [Int: [Int]], old: [Piece], oldStarts: [Double], partsOf: [[Int]], new: [Piece]) -> [Track] {
    guard !synced.isEmpty else { return tracks }
    var newStarts: [Double] = [], t = 0.0
    for p in new { newStarts.append(t); t += p.length }
    var out: [Track] = []
    for (k, tr) in tracks.enumerated() {
      // (one whose pieces weren't cut stays as it is: the pieces before it may have moved, and so it does, through the
      // same parts below; it's only left alone when nothing of it or before it changed)
      guard let with = synced[k] else { out.append(tr); continue }
      var segs: [Track] = []
      for j in with.sorted(by: { oldStarts[$0] < oldStarts[$1] }) {
        let p = old[j], o0 = max(tr.from, oldStarts[j]), o1 = min(tr.to, oldStarts[j] + p.length)
        let s0 = tr.srcIn + (o0 - tr.from), s1 = tr.srcIn + (o1 - tr.from)
        for q in partsOf[j] {
          let part = new[q], a = max(s0, part.a), b = min(s1, part.b)
          guard b > a + 0.0005 else { continue }
          var seg = tr
          seg.srcIn = Self.round(a)
          seg.from = Self.round(newStarts[q] + (a - part.a))
          seg.to = Self.round(seg.from + (b - a))
          seg.fadeInMs = 0; seg.fadeOutMs = 0
          if !segs.isEmpty { seg.mark = TrackMark() }
          segs.append(seg)
        }
      }
      // parts that still play on one after another, footage and timeline alike (a track over two pieces neither of which
      // was cut, or cut elsewhere): one block again, as the track was
      var joined: [Track] = []
      for seg in segs {
        if let last = joined.last, abs(last.to - seg.from) < 0.0015, abs((last.srcIn + last.length) - seg.srcIn) < 0.0005 {
          joined[joined.count - 1].to = Self.round(last.to + seg.length)
        } else { joined.append(seg) }
      }
      segs = joined
      guard !segs.isEmpty else { continue }
      segs[0].fadeInMs = tr.fadeInMs
      segs[segs.count - 1].fadeOutMs = tr.fadeOutMs
      out += segs
    }
    return out
  }

  @discardableResult
  public mutating func duplicate(_ i: Int) -> Bool {
    let old = pieces; defer { soundsFollow(old) }
    guard pieces.indices.contains(i), !pieces[i].isGap else { return false }
    var copy = pieces[i]
    copy.token = ItemToken()
    copy.transition = nil; copy.transitionOrigin = nil       // the cut between them is a new one
    if copy.ownEffect != nil {
      guard drawnEffects.count < CreatorEffects.limit else { return false }
      copy.ownEffect?.id = UUID().uuidString
    }
    pieces.insert(copy, at: i + 1)
    return true
  }

  /// A piece moved to place `j` among the others: its footage and settings go with it, and so do the timeline items
  /// and sound effects on that footage.
  @discardableResult
  public mutating func move(_ i: Int, to j: Int) -> Bool {
    let old = pieces; defer { soundsFollow(old) }
    guard pieces.indices.contains(i), pieces.indices.contains(j), i != j else { return false }
    pieces.insert(pieces.remove(at: i), at: j)
    sanitizeTransitions()
    return true
  }

  /// Drops any impossible transition on the first piece or beside a gap, and clamps remaining transitions to their
  /// valid neighbor cap after deletions, reorders, or gap insertions.
  mutating func sanitizeTransitions() {
    guard !pieces.isEmpty else { return }
    pieces[0].transition = nil
    pieces[0].transitionOrigin = nil
    for i in pieces.indices.dropFirst() {
      if pieces[i - 1].isGap || pieces[i].isGap {
        pieces[i].transition = nil
        pieces[i].transitionOrigin = nil
      } else if var tr = pieces[i].transition {
        let cap = transitionCap(i)
        if min(pieces[i - 1].length, pieces[i].length) < Self.shortest - 1e-9 || cap < Self.shortest - 1e-9 {
          pieces[i].transition = nil
          pieces[i].transitionOrigin = nil
        } else if tr.dur > cap {
          tr.dur = cap
          pieces[i].transition = tr
        }
      }
    }
  }

  /// The first cut of a video with no edit yet: its media end to end in the order it was added, each video whole
  /// (`length`, its source length) and each photo on screen `photoLength` seconds. Media too short to be a piece is left
  /// out. `frames`: each clip's upright picture size, where it's known: a video of another shape than the edit comes in
  /// whole, with bars (`addedCrop`). `name`: what the Ratio row calls its shape ("Original", when it was taken from the
  /// first item).
  public static func firstCut(_ media: [(clip: String, length: Double, photo: Bool)], photoLength: Double, shape: Shape? = nil,
                              frames: [String: CGSize] = [:], name: String? = nil) -> TimelineCut {
    var cut = TimelineCut(edit: shape.map { ["format": ["width": $0.width, "height": $0.height]] } ?? [:], photos: Set(media.filter(\.photo).map(\.clip)))
    cut.shapeName = name
    for m in media { cut.insert(m.clip, at: cut.pieces.count, length: m.photo ? photoLength : m.length, photo: m.photo, frame: frames[m.clip]) }
    return cut
  }

  /// A clip added at place `i`: a video whole (`length` = its source length), or only `part` of it, a photo on screen
  /// `length` seconds. A part keeps the whole clip's length, so its ends pull back out to what was trimmed off. What
  /// sits on the footage after it moves along with it.
  @discardableResult
  public mutating func insert(_ clip: String, at i: Int, length: Double, photo: Bool, part: ClosedRange<Double>? = nil, frame: CGSize? = nil) -> Bool {
    let old = pieces; defer { soundsFollow(old) }
    guard (0...pieces.count).contains(i), length >= Self.shortest else { return false }
    let (a, b) = photo ? (0, Self.round(length)) : Self.part(part, of: length)
    guard b - a >= Self.shortest - 1e-9 else { return false }
    if !photo { sourceLength[clip] = length }
    // a photo placed by hand holds still (the AI's push in)
    var p = Piece(clip: clip, a: a, b: b, photo: photo, pushIn: photo ? 0 : nil)
    p.crop = Self.addedCrop(photo: photo, frame: frame, in: shape)
    pieces.insert(p, at: i)
    return true
  }

  /// The box a video added by hand starts with: in a frame of another shape its whole picture, so it sits whole in the
  /// middle with the Background round it (black bars unless changed), as a photo does, and Transform or Crop fill it
  /// by hand. Nil (no crop: it fills the frame) for one of the edit's own shape (within 1 %, as Framing's), a photo
  /// (whole in any frame already) and a video whose size isn't known. A default for new clips only: a saved piece with
  /// no crop still fills, so no saved edit changes how it looks.
  public static func addedCrop(photo: Bool, frame: CGSize?, in shape: Shape) -> EditDocument.Rect? {
    guard !photo, let frame, frame.width >= 1, frame.height >= 1 else { return nil }
    let whole = CGRect(origin: .zero, size: CGSize(width: frame.width.rounded(), height: frame.height.rounded()))
    return Framing.fills(whole, CGSize(width: shape.width, height: shape.height)) ? nil : EditDocument.Rect(whole)
  }

  /// The source seconds a pick uses: `part` inside the clip's `length` (rounded), or all of it.
  static func part(_ part: ClosedRange<Double>?, of length: Double) -> (a: Double, b: Double) {
    guard let part, part.lowerBound.isFinite, part.upperBound.isFinite else { return (0, round(length)) }
    let a = round(min(max(0, part.lowerBound), length)), b = round(min(max(a, part.upperBound), length))
    return (a, b)
  }


  // MARK: the overlay lane (the timeline's Stickers)

  /// A sticker at `from` for 3 s (or what's left of the video), small in the middle of the frame: its index, nil for none.
  public mutating func addOverlay(image: String, at from: Double, size: Double = 0.35, length: Double = textLength) -> Int? {
    guard duration >= Self.shortest else { return nil }
    // A thousandth at or before the playhead, never after it: the preview draws a sticker (a shape, a drawing) from its
    // start, so one starting a hair after the playhead wasn't on the picture until the playhead moved
    // (a text and a clip overlay start the same way: draftText, clipOverlayStretch)
    let len = min(length, duration), start = min(Self.roundDown(max(0, from)), Self.round(duration - len))
    overlays.append(OverlayItem(image: image, x: 0.5, y: 0.5, size: size, from: start, to: Self.round(start + len)))
    settleLayers()                                      // (with places given: in front, as a new one always went)
    return overlays.count - 1
  }
  /// Where an overlay sits on the frame.
  public mutating func placeOverlay(_ i: Int, x: Double, y: Double, size: Double, rotate: Double) {
    guard overlays.indices.contains(i) else { return }
    // (the size floor doesn't bring a very thin drawing up to it)
    overlays[i].x = x; overlays[i].y = y; overlays[i].size = min(3, max(min(0.02, overlays[i].size), size)); overlays[i].rotate = abs(rotate) < 0.05 ? nil : rotate
  }
  public mutating func moveOverlay(_ i: Int, to from: Double) {
    guard overlays.indices.contains(i) else { return }
    let len = overlays[i].length, f = Self.round(min(max(0, from), max(0, duration - len)))
    overlays[i].from = f; overlays[i].to = Self.round(f + len)
    stickerOnFrames(i)
  }
  public mutating func trimOverlayStart(_ i: Int, to from: Double) {
    guard overlays.indices.contains(i) else { return }
    let was = overlays[i].from
    overlays[i].from = Self.round(min(max(0, from), overlays[i].to - oneFrame))
    overlays[i].keyframes = Keyframes.shifted(overlays[i].keyframes, by: was - overlays[i].from)   // (where they were on it)
    Self.fitMotions(&overlays[i])
    stickerOnFrames(i, keepingEnd: true)
  }
  public mutating func trimOverlayEnd(_ i: Int, to: Double) {
    guard overlays.indices.contains(i) else { return }
    overlays[i].to = Self.round(max(min(duration, to), overlays[i].from + oneFrame))
    stickerOnFrames(i)
    Self.fitMotions(&overlays[i])
  }
  /// A sticker's In and Out made to fit it (trimmed shorter, or one picked with no room left): shortened together,
  /// keeping their shares, as they play.
  static func fitMotions(_ o: inout OverlayItem) {
    let (a, b) = StickerAnimations.lengths(enter: o.enter, exit: o.exit, length: o.length)
    if var m = o.enter, StickerAnimations.isMove(m.kind), (m.dur ?? StickerAnimations.defaultDuration) > a + 0.001 { m.dur = motionLength(a); o.enter = m }
    if var m = o.exit, StickerAnimations.isMove(m.kind), (m.dur ?? StickerAnimations.defaultDuration) > b + 0.001 { m.dur = motionLength(b); o.exit = m }
  }
  @discardableResult public mutating func deleteOverlay(_ i: Int) -> Bool {
    guard overlays.indices.contains(i) else { return false }
    overlays.remove(at: i)
    settleLayers()
    return true
  }
  public mutating func duplicateOverlay(_ i: Int) -> Int? {
    guard overlays.indices.contains(i) else { return nil }
    var copy = overlays[i]
    copy.origin = nil; copy.x = min(0.95, copy.x + 0.04); copy.y = min(0.95, copy.y + 0.03)
    copy.keyframes = copy.keyframes.map { k in var k = k; k.x = k.x.map { min(0.95, $0 + 0.04) }; k.y = k.y.map { min(0.95, $0 + 0.03) }; return k }
    copy.layer = nil                                    // (a new one, in front: Arrange layers puts it elsewhere)
    overlays.append(copy)
    settleLayers()
    return overlays.count - 1
  }
  /// Cuts a sticker, shape, or drawing in two at `t`, preserving keyframes and splitting In/Out/Loop cleanly.
  public mutating func splitOverlay(_ i: Int, at t: Double) -> Int? {
    guard overlays.indices.contains(i) else { return nil }
    let asked = Self.round(t), t = frameCut(asked, from: overlays[i].from, to: overlays[i].to)
    let least = abs(t - asked) > 1e-9 ? 0.001 : oneFrame
    guard t >= overlays[i].from + least - 1e-9, t <= overlays[i].to - least + 1e-9 else { return nil }
    var right = overlays[i]
    right.origin = nil
    right.token = ItemToken()
    right.from = Self.round(t)
    right.enter = nil
    if var l = right.loop {
      let cycle = min(StickerAnimations.slowest, max(StickerAnimations.fastest, l.dur ?? StickerAnimations.defaultCycle))
      l.phase = Self.round((l.phase ?? 0) + (t - overlays[i].from) / cycle)
      right.loop = l
    }
    if let enter = overlays[i].enter, StickerAnimations.isMove(enter.kind),
       t < overlays[i].from + (enter.dur ?? StickerAnimations.defaultDuration) {
      overlays[i].enter = nil
    }
    if let exit = right.exit, StickerAnimations.isMove(exit.kind),
       t > right.to - (exit.dur ?? StickerAnimations.defaultDuration) {
      right.exit = nil
    }
    let cut = Self.round(t) - overlays[i].from
    (overlays[i].keyframes, right.keyframes) = Self.splitOwnKeyframes(overlays[i].keyframes, at: cut, length: overlays[i].length, rest: overlays[i].keyframeRest)
    overlays[i].to = Self.round(t)
    overlays[i].exit = nil
    Self.fitMotions(&overlays[i])
    Self.fitMotions(&right)
    overlays.insert(right, at: i + 1)
    settleLayers()
    return i + 1
  }
  /// A sticker's In, Out or Loop (`slot` "enter", "exit" or "loop"; nil `kind` for None). A new In or Out keeps the
  /// length its slot had (half a second for a first), made shorter if it would run into the other; a new Loop keeps its time round.
  public mutating func setOverlayMotion(_ i: Int, _ slot: String, kind: String?) {
    guard overlays.indices.contains(i) else { return }
    var o = overlays[i]
    switch slot {
    case "enter", "exit":
      guard let kind, StickerAnimations.isMove(kind) else { if slot == "enter" { o.enter = nil } else { o.exit = nil }; break }
      let mine = slot == "enter" ? o.enter : o.exit, other = slot == "enter" ? o.exit : o.enter
      let room = o.length - (StickerAnimations.isMove(other?.kind) ? (other?.dur ?? StickerAnimations.defaultDuration) : 0)
      let dur = Self.motionLength(min(mine?.dur ?? StickerAnimations.defaultDuration, room))
      let m = EditDocument.TextMotion(kind: kind, dur: max(0.1, dur))
      if slot == "enter" { o.enter = m } else { o.exit = m }
    default:
      guard let kind, StickerAnimations.isLoop(kind) else { o.loop = nil; break }
      o.loop = EditDocument.TextMotion(kind: kind, dur: o.loop?.dur ?? StickerAnimations.defaultCycle)
    }
    Self.fitMotions(&o)
    overlays[i] = o
  }
  /// The bar's two handles: an In's and an Out's lengths, each kept from running into the other (nil leaves one as it is).
  public mutating func setOverlayMotionLengths(_ i: Int, enter: Double? = nil, exit: Double? = nil) {
    guard overlays.indices.contains(i) else { return }
    var o = overlays[i]
    let played = StickerAnimations.lengths(enter: o.enter, exit: o.exit, length: o.length)
    if let v = enter, var m = o.enter {
      let other = played.exit
      m.dur = Self.motionLength(max(0.1, min(v, o.length - other))); o.enter = m
    }
    if let v = exit, var m = o.exit {
      let other = StickerAnimations.lengths(enter: o.enter, exit: o.exit, length: o.length).enter
      m.dur = Self.motionLength(max(0.1, min(v, o.length - other))); o.exit = m
    }
    overlays[i] = o
  }
  /// Loop's speed: its time round, Fast (0.1 s) to Slow (3 s).
  public mutating func setOverlayLoopCycle(_ i: Int, _ seconds: Double) {
    guard overlays.indices.contains(i), var m = overlays[i].loop else { return }
    m.dur = Self.motionLength(min(StickerAnimations.slowest, max(StickerAnimations.fastest, seconds)))
    overlays[i].loop = m
  }
  static func motionLength(_ v: Double) -> Double { (v * 100).rounded() / 100 }
  public mutating func flipOverlay(_ i: Int) {
    guard overlays.indices.contains(i) else { return }
    overlays[i].flipX = overlays[i].flipX == true ? nil : true
  }
  public mutating func flipOverlayVertical(_ i: Int) {
    guard overlays.indices.contains(i) else { return }
    overlays[i].flipY = overlays[i].flipY == true ? nil : true
  }
  /// A drawing from what was drawn over the whole frame (a frame `frameAspect` wide for its height) at `from`, its box hugging
  /// the marks, so it's selected and moved as what you see: its index, nil when nothing shows.
  public mutating func addDrawing(_ strokes: [DrawStroke], frameAspect: Double, at from: Double, length: Double = textLength) -> Int? {
    var left = 1.0, right = 0.0, top = 1.0, bottom = 0.0
    for s in strokes where s.brush != DrawPainter.erase {
      let pad = s.size * DrawPainter.reach(s)
      var k = 0
      while k + 1 < s.points.count {
        left = min(left, s.points[k] - pad); right = max(right, s.points[k] + pad)
        top = min(top, s.points[k + 1] - pad * frameAspect); bottom = max(bottom, s.points[k + 1] + pad * frameAspect)
        k += 2
      }
    }
    left = max(0, left); top = max(0, top); right = min(1, right); bottom = min(1, bottom)
    guard right > left, bottom > top, let i = addOverlay(image: "", at: from, size: right - left, length: length) else { return nil }
    let w = right - left, h = bottom - top
    overlays[i].x = left + w / 2
    overlays[i].y = top + h / 2
    overlays[i].aspect = w * frameAspect / h
    overlays[i].strokes = strokes.map { s in
      var moved = s
      moved.size = s.size / w
      moved.points = s.points.enumerated().map { k, v in ((k % 2 == 0 ? (v - left) / w : (v - top) / h) * 10000).rounded() / 10000 }
      return moved
    }
    return i
  }
  public mutating func setOverlayCutout(_ i: Int, _ on: Bool) {
    guard overlays.indices.contains(i) else { return }
    overlays[i].cutout = on ? true : nil
  }
  public mutating func setOverlayOpacity(_ i: Int, _ o: Double) {
    guard overlays.indices.contains(i) else { return }
    let v = min(1, max(0, o))
    overlays[i].opacity = v >= 0.995 ? nil : (v * 100).rounded() / 100
  }
  public mutating func setOverlayLayer(_ i: Int, _ layer: Int?) {
    guard overlays.indices.contains(i) else { return }
    overlays[i].layer = layer
    settleLayers()
  }
  /// The overlay lane's rows: one that overlaps another goes down a row.
  public var overlayRows: [Int] {
    var rows: [Int] = []
    var marks = RowMarks()
    let spans = overlays.map { (from: $0.from, to: $0.to) }
    for j in spans.indices {
      marks.begin()                                     // (the rows of the ones it overlaps, marked in one look: textRows)
      let from = spans[j].from, to = spans[j].to
      for k in 0..<j where spans[k].from < to - 1e-9 && from < spans[k].to - 1e-9 { marks.take(rows[k]) }
      rows.append(marks.firstFree(from: 0))
    }
    return rows
  }

  /// The rows taken at one moment while a lane's rows are worked out: `begin` for each item, `take` the row of each one
  /// it overlaps, `firstFree` for the first row at or after its own that none of them is on. One list for the whole
  /// lane, marked with the item's number, so nothing is cleared or made between items.
  struct RowMarks {
    private var by: [Int] = []
    private var item = 0
    mutating func begin() { item += 1 }
    mutating func take(_ row: Int) {
      guard row >= 0, row < 1_000_000 else { return }
      if row >= by.count { by.append(contentsOf: repeatElement(0, count: row + 1 - by.count)) }
      by[row] = item
    }
    func firstFree(from row: Int) -> Int {
      var r = max(0, row)
      while r < by.count, by[r] == item { r += 1 }
      return r
    }
  }
  /// `i` as the edit's overlay, to draw.
  public func overlay(_ i: Int) -> EditDocument.Overlay? {
    guard overlays.indices.contains(i) else { return nil }
    let o = overlays[i]
    return EditDocument.Overlay(image: o.image, x: o.x, y: o.y, size: o.size, from: o.from, to: o.to, rotate: o.rotate, flipX: o.flipX, flipY: o.flipY, opacity: o.opacity, cutout: o.cutout, strokes: o.strokes, aspect: o.aspect,
                                enter: o.enter, exit: o.exit, loop: o.loop, layer: o.layer, shape: o.shape)
  }

  private static func strokes(_ any: Any?) -> [DrawStroke]? {
    guard let list = any as? [[String: Any]] else { return nil }
    return list.compactMap { d in
      guard let brush = d["brush"] as? String, let size = num(d["size"]), let points = d["points"] as? [Any] else { return nil }
      return DrawStroke(brush: brush, color: d["color"] as? String, size: size, opacity: num(d["opacity"]), seed: d["seed"] as? Int ?? 1, points: points.compactMap(num),
                        hardness: num(d["hardness"]).flatMap { $0.isFinite ? min(100, max(0, $0)) : nil })
    }
  }

  /// How long new text is on screen.
  public static let textLength = 3.0

  /// One caption of a script: its words and when they're said, in seconds from the start of the speech.
  public struct ScriptLine: Equatable, Sendable {
    public var text: String, from: Double, to: Double
    public init(text: String, from: Double, to: Double) { self.text = text; self.from = from; self.to = to }
  }
  /// How long a script takes to read with no voice (Voiceover off): about fifteen characters a second.
  public static func readingLength(_ script: String) -> Double { max(1.5, Double(script.count) / 15) }

  /// A script's captions: one for each of its lines, a long one in pieces of at most `maxWords` so it fits on screen. Timed to
  /// `words` when they're the script's, otherwise shared out over `length` by how long each piece is.
  public static func scriptLines(_ script: String, words: [Word]?, length: Double, maxWords: Int = 8) -> [ScriptLine] {
    let tokens = script.split(whereSeparator: \.isNewline).map { $0.split(whereSeparator: \.isWhitespace).map(String.init) }.filter { !$0.isEmpty }
    let pieces = tokens.flatMap { line in stride(from: 0, to: line.count, by: maxWords).map { Array(line[$0..<min($0 + maxWords, line.count)]) } }
    let count = pieces.reduce(0) { $0 + $1.count }
    var out: [ScriptLine] = []
    if let words, words.count == count {
      var at = 0
      for p in pieces {
        out.append(ScriptLine(text: p.joined(separator: " "), from: words[at].a, to: words[at + p.count - 1].b))
        at += p.count
      }
    } else {
      let chars = max(1, pieces.reduce(0) { $0 + $1.joined(separator: " ").count })
      var done = 0
      for p in pieces {
        let text = p.joined(separator: " ")
        out.append(ScriptLine(text: text, from: length * Double(done) / Double(chars), to: length * Double(done + text.count) / Double(chars)))
        done += text.count
      }
    }
    for i in out.indices where i + 1 < out.count { out[i].to = out[i + 1].from }   // each stays up until the next
    return out
  }

  /// A text for each line of a script spoken from `from`: one running past the video's end is cut off there rather than moved
  /// earlier, one starting past it is left out, and a very short one stays up a moment, but never into the next.
  public mutating func addScriptTexts(_ lines: [ScriptLine], from: Double, size: Double, top: Double) {
    for (i, l) in lines.enumerated() {
      let at = from + l.from
      guard at < duration - Self.shortest else { continue }
      let room = i + 1 < lines.count ? lines[i + 1].from - l.from : .infinity
      let shown = max(Self.shortest, max(min(0.3, room), l.to - l.from))
      _ = addText([l.text], size: size, top: top, at: at, length: min(shown, duration - at))
    }
  }

  /// A script's words spread over `length`, for captions when the voice sent no timings.
  public static func scriptWords(_ script: String, length: Double) -> [Word] {
    let tokens = script.split(whereSeparator: \.isWhitespace).map(String.init), chars = max(1, tokens.reduce(0) { $0 + $1.count })
    var done = 0
    return tokens.map { w in
      defer { done += w.count }
      return Word(w: w, a: length * Double(done) / Double(chars), b: length * Double(done + w.count) / Double(chars))
    }
  }

  /// Text at `from`, `length` long, past the clips' end too (the video gets longer): its index, nil for none.
  public mutating func addText(_ lines: [String], size: Double, top: Double, at from: Double, length: Double = textLength) -> Int? {
    let words = Self.textLines(lines)
    guard !words.isEmpty, var draft = draftText(size: size, top: top, at: from, length: length) else { return nil }
    draft.lines = words
    texts.append(draft)
    settleLayers()                                      // (with places given: where a new text goes, in front of the overlays)
    return texts.count - 1
  }
  public mutating func setText(_ i: Int, lines: [String]) {
    let words = Self.textLines(lines)
    guard texts.indices.contains(i), !words.isEmpty else { return }
    texts[i].typography = Self.keepRuns(texts[i].typography, from: texts[i].lines, to: words)
    texts[i].lines = words
  }
  /// A draft's words typed (Add text's, before it's on the timeline), its styled words kept as setText keeps them.
  public static func retype(_ t: inout TextItem, _ lines: [String]) {
    let words = textLines(lines)
    t.typography = keepRuns(t.typography, from: t.lines, to: words)
    t.lines = words
  }
  /// The lines a text keeps of what was typed: trimmed, the blank ones gone.
  public static func textLines(_ lines: [String]) -> [String] {
    lines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
  }
  /// A text that isn't on the timeline yet, without words (Add text's, in the panel): where addText would put it, nil
  /// when the video's too short for one.
  public func draftText(size: Double, top: Double, at from: Double, length: Double = textLength) -> TextItem? {
    guard duration >= Self.shortest, length >= Self.shortest - 1e-9 else { return nil }
    let len = length
    // A thousandth at or before the playhead, never after it: the preview draws a text from its start, so one starting a
    // hair after the playhead wasn't on the picture (nor there to drag) when Done was tapped
    let start = Self.roundDown(min(max(0, from), videoLength))
    var t = TextItem(lines: [], size: size, top: top, from: start, to: Self.round(start + len))
    t.enter = .off; t.exit = .off
    return t
  }
  /// A draft put on the timeline, once it has words: its index, nil without.
  public mutating func addText(_ draft: TextItem) -> Int? {
    guard !draft.lines.isEmpty else { return nil }
    texts.append(draft)
    settleLayers()
    return texts.count - 1
  }
  /// Holds a draft in a copy of the cut, words or not, so the look's setters reach it: its index.
  public mutating func holdDraft(_ draft: TextItem) -> Int {
    texts.append(draft)
    return texts.count - 1
  }
  /// The biggest a text gets (font px on the edit's frame): far past the frame, so a title can be zoomed until one letter
  /// fills it. Past Graphics.wholeUpTo only the part on screen is drawn: a plain text's picture is then the frame's width
  /// (a letter pushed past it is cut off) and all its lines tall, where a styled one's whole would be gigabytes at 4K.
  /// Clips and overlays already grow to `largestZoom`.
  public static let largestText = 10_000.0
  /// A text's own size (font px), from pinching, the Basic › Zoom ruler and the AI: 16 px up to `largestText`.
  public static let textSizes = 16.0...largestText
  /// The Size slider's range, kept to everyday sizes so it moves finely (a text pinched past it shows at its end).
  public static let textSliderSizes = 16.0...300.0
  /// A text's size on its keyframes: down to nothing, so a text can be scaled until it disappears, and drawn as nothing
  /// there (Graphics.smallestDrawnText); up to `largestText`.
  public static let keyframedTextSizes = 0.0...largestText
  /// The biggest a clip's Transform zoom and an overlay's size (a share of the frame's width) get: far past the frame, to
  /// dive into a title.
  public static let largestZoom = 50.0
  /// Where a text sits: its size, how far down and sideways (px of the edit's frame), and its turn (degrees).
  public mutating func placeText(_ i: Int, size: Double, top: Double, x: Double, rotate: Double) {
    guard texts.indices.contains(i) else { return }
    Self.place(&texts[i], size: size, top: top, x: x, rotate: rotate)
  }
  /// The same for a text, on the timeline or a draft. Off the frame is allowed; no sideways place or turn is saved as
  /// none. `smallest`: its own size stays 16 px and up (`textSizes`); where its keyframes have it, it can come to
  /// nothing.
  public static func place(_ t: inout TextItem, size: Double, top: Double, x: Double, rotate: Double, smallest: Double = textSizes.lowerBound) {
    t.size = min(textSizes.upperBound, max(smallest, size))
    t.top = top
    t.x = abs(x) < 0.5 ? nil : (x * 10).rounded() / 10
    let turn = (rotate * 10).rounded() / 10
    t.rotate = abs(turn) < 0.05 ? nil : turn
  }
  public mutating func moveText(_ i: Int, to from: Double) {
    guard texts.indices.contains(i) else { return }
    let len = texts[i].length
    // (as late as the rest of the video goes, as an overlay can: past the clips' end, the video gets longer)
    let latest = videoLength(withoutText: i)
    let f = Self.round(min(max(0, from), latest))
    if f != texts[i].from { texts[i].lasting = nil }   // moved by hand, it isn't the whole video any more
    moveSpeech(of: i, by: f - texts[i].from)          // its speech goes with it
    texts[i].from = f; texts[i].to = Self.round(f + len)
    textOnFrames(i)
  }
  public mutating func trimTextStart(_ i: Int, to from: Double) {
    guard texts.indices.contains(i) else { return }
    let f = Self.round(min(max(0, from), texts[i].to - oneFrame))
    if f != texts[i].from { texts[i].lasting = nil }
    texts[i].keyframes = Keyframes.shifted(texts[i].keyframes, by: texts[i].from - f)   // (where they were on it)
    texts[i].from = f
    textOnFrames(i, keepingEnd: true)
  }
  public mutating func trimTextEnd(_ i: Int, to: Double) {
    guard texts.indices.contains(i) else { return }
    let end = texts[i].from + Self.longestPhotoOverlay
    let t = Self.round(max(min(end, to), texts[i].from + oneFrame))
    if t != texts[i].to { texts[i].lasting = nil }
    texts[i].to = t
    textOnFrames(i)
  }
  /// Lasting text: on screen from the start to the end of the video, and it stays so as the clips change.
  public mutating func setTextLasting(_ i: Int) {
    guard texts.indices.contains(i), duration >= Self.shortest else { return }
    texts[i].keyframes = Keyframes.shifted(texts[i].keyframes, by: texts[i].from)   // (where they were on the timeline)
    texts[i].from = 0; texts[i].to = duration; texts[i].lasting = true; texts[i].delay = nil
  }
  public mutating func clearTextLasting(_ i: Int) {
    guard texts.indices.contains(i) else { return }
    texts[i].lasting = nil
  }
  public mutating func setTextLayer(_ i: Int, _ layer: Int?) {
    guard texts.indices.contains(i) else { return }
    texts[i].layer = layer
    settleLayers()
  }
  public mutating func setTextCaption(_ i: Int, _ on: Bool) {
    guard texts.indices.contains(i) else { return }
    texts[i].caption = on ? true : nil
  }
  /// The look, size and place of `look` on a new text (which keeps its own words and times).
  public static func takeLook(of look: TextItem, onto t: inout TextItem) {
    t.size = look.size; t.top = look.top; t.font = look.font; t.color = look.color; t.style = look.style; t.align = look.align
    t.edge = look.edge; t.x = look.x; t.rotate = look.rotate; t.look = look.look; t.opacity = look.opacity
    // the whole text's type carries on, not the last text's words styled on their own
    var type = look.typography; type?.runs = nil
    t.typography = type.flatMap { $0.isEmpty ? nil : $0 }
  }
  /// A richer look on a text (nil takes it off); it takes over from style, color and edge.
  public mutating func setTextLook(_ i: Int, _ look: Cover.Look?) {
    guard texts.indices.contains(i) else { return }
    texts[i].look = look
    texts[i].template = nil                            // restyled by hand, it isn't a template's any more
    if look != nil { texts[i].style = nil; texts[i].color = nil; texts[i].edge = nil }
  }
  /// A Text template on a text: its look, font, size (px) and turn.
  public mutating func applyTextTemplate(_ i: Int, id: String, look: Cover.Look, font: String?, size: Double, rotate: Double) {
    guard texts.indices.contains(i) else { return }
    setTextLook(i, look)
    texts[i].template = id
    texts[i].font = font
    texts[i].size = min(Self.textSizes.upperBound, max(Self.textSizes.lowerBound, size))
    texts[i].rotate = rotate == 0 ? nil : rotate
  }
  /// Changes a text's look, starting from what it looks like now.
  public mutating func changeTextLook(_ i: Int, _ f: (inout Cover.Look) -> Void) {
    guard texts.indices.contains(i) else { return }
    var look = texts[i].currentLook
    f(&look)
    setTextLook(i, look)
  }
  /// A saved look (`preset`: font, color, style, align, edge, size, look, opacity, bubble, bubbleFlip) on a text.
  public mutating func applyTextPreset(_ i: Int, _ preset: [String: Any]) {
    guard texts.indices.contains(i) else { return }
    if let d = preset["look"] as? [String: Any], let l = Self.look(d) { setTextLook(i, l) } else { texts[i].look = nil; texts[i].template = nil }
    if preset["look"] == nil { texts[i].style = preset["style"] as? String; texts[i].color = preset["color"] as? String; texts[i].edge = preset["edge"] as? String }
    texts[i].font = preset["font"] as? String
    texts[i].align = preset["align"] as? String
    if let size = Self.num(preset["size"]) { texts[i].size = min(Self.textSizes.upperBound, max(Self.textSizes.lowerBound, size)) }
    texts[i].opacity = Self.num(preset["opacity"])
    texts[i].bubble = Bubbles.isDesign(preset["bubble"] as? String) ? preset["bubble"] as? String : nil
    texts[i].bubbleFlip = texts[i].bubble == nil ? nil : preset["bubbleFlip"] as? Bool
  }
  /// A block for a preset's tile: `b` with the preset's look.
  public static func previewBlock(_ b: EditDocument.TextBlock, preset: [String: Any]) -> EditDocument.TextBlock {
    var b = b
    if let d = preset["look"] as? [String: Any] { b.look = look(d) }
    b.font = preset["font"] as? String; b.color = preset["color"] as? String; b.style = preset["style"] as? String; b.edge = preset["edge"] as? String
    b.bubble = Bubbles.isDesign(preset["bubble"] as? String) ? preset["bubble"] as? String : nil
    return b
  }
  /// A text's look as a preset, without its words or times.
  public func textPreset(_ i: Int) -> [String: Any]? {
    guard texts.indices.contains(i) else { return nil }
    let t = texts[i]
    var d: [String: Any] = ["size": t.size]
    d["look"] = t.look.flatMap(Self.lookJSON); d["font"] = t.font; d["color"] = t.color; d["style"] = t.style; d["align"] = t.align
    d["edge"] = t.edge; d["opacity"] = t.opacity; d["bubble"] = t.bubble; d["bubbleFlip"] = t.bubbleFlip
    return d
  }
  /// A shape behind a text's words (nil takes it off).
  /// An Effect on a text, its words in a colour that still reads on the text's bubble if it has one.
  public mutating func setTextEffect(_ i: Int, _ look: Cover.Look) {
    guard texts.indices.contains(i) else { return }
    var l = look
    if let ink = texts[i].bubble.flatMap({ id in Bubbles.designs.first { $0.id == id }?.ink }) { l.fill = ink; l.gradient = nil }
    setTextLook(i, l)
  }
  /// The look off, plain words, in a colour that still reads on the text's bubble if it has one.
  public mutating func takeTextLookOff(_ i: Int) {
    guard texts.indices.contains(i) else { return }
    let ink = texts[i].bubble.flatMap { id in Bubbles.designs.first { $0.id == id }?.ink }
    setTextLook(i, nil)
    setTextStyle(i, .plain)
    if let ink { texts[i].color = ink }
  }
  /// `ink`: the words' colour that reads on it (a white text on a white balloon can't be read).
  public mutating func setTextBubble(_ i: Int, _ id: String?, flip: Bool? = nil, ink: String? = nil) {
    guard texts.indices.contains(i) else { return }
    texts[i].bubble = Bubbles.isDesign(id) ? id : nil
    texts[i].bubbleFlip = texts[i].bubble == nil ? nil : flip ?? texts[i].bubbleFlip
    if let ink, texts[i].bubble != nil {
      if texts[i].look != nil { texts[i].look?.fill = ink; texts[i].look?.gradient = nil } else { texts[i].color = ink }
    }
  }
  /// A text's animation in a slot (nil takes it off the slot, back to the rise and fade an old text had; `.off` is None).
  public mutating func setTextMotion(_ i: Int, enter: EditDocument.TextMotion?? = .none, exit: EditDocument.TextMotion?? = .none, loop: EditDocument.TextMotion?? = .none) {
    guard texts.indices.contains(i) else { return }
    if let enter { texts[i].enter = enter }
    if let exit { texts[i].exit = exit }
    if let loop { texts[i].loop = loop }
  }
  /// How see-through a text is, 0…1 (1 is none).
  public mutating func setTextOpacity(_ i: Int, _ o: Double) {
    guard texts.indices.contains(i) else { return }
    let v = min(1, max(0, o))
    texts[i].opacity = v >= 0.995 ? nil : (v * 100).rounded() / 100
  }
  /// How a text blends with the picture under it (e.g. Difference for inverted colours; nil is Normal).
  public mutating func setTextBlend(_ i: Int, _ blend: EditDocument.OverlayBlend?) {
    guard texts.indices.contains(i) else { return }
    texts[i].blend = blend?.rawValue
  }
  /// A text's blend mode, nil for Normal or a mode this build doesn't know.
  public func textBlend(_ i: Int) -> EditDocument.OverlayBlend? {
    guard texts.indices.contains(i) else { return nil }
    return texts[i].blend.flatMap(EditDocument.OverlayBlend.init(rawValue:))
  }
  /// A text's size in px of the edit's frame (Styles › Size: clears any Basic › Zoom wrap lock so lines wrap at the new size).
  public mutating func setTextSize(_ i: Int, _ size: Double) {
    guard texts.indices.contains(i) else { return }
    texts[i].size = min(Self.textSizes.upperBound, max(Self.textSizes.lowerBound, size))
    texts[i].wrapSize = nil
  }
  /// Locks or clears the font px at which a zoomed/pinched text's lines wrap to the frame.
  public mutating func setTextWrapSize(_ i: Int, _ wrapSize: Double?) {
    guard texts.indices.contains(i) else { return }
    texts[i].wrapSize = wrapSize.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
  }
  private static func look(_ d: [String: Any]) -> Cover.Look? {
    (try? JSONSerialization.data(withJSONObject: d)).flatMap { try? JSONDecoder().decode(Cover.Look.self, from: $0) }
  }
  private static func lookJSON(_ l: Cover.Look) -> [String: Any]? {
    (try? JSONEncoder().encode(l)).flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
  }
  @discardableResult
  public mutating func deleteText(_ i: Int) -> Bool {
    guard texts.indices.contains(i) else { return false }
    texts.remove(at: i)
    compactTextLaneRows()
    settleLayers()                                      // (back to the order with none: the places go)
    return true
  }
  /// Its font (Text › Style's Font): one of Graphics.textFonts, the first (the default) or another for none.
  public mutating func setTextFont(_ i: Int, _ name: String?) {
    guard texts.indices.contains(i) else { return }
    // a bundled one, or one of the downloaded ones the render can draw (Graphics.extraFont)
    let known = Graphics.textFonts.dropFirst().contains { $0.name == name } || name.map { Graphics.extraFont?($0) != nil } == true
    texts[i].font = known ? name : nil
  }
  /// Its colour ("#rrggbb"), nil (or one that isn't a colour) for the default.
  public mutating func setTextColor(_ i: Int, _ hex: String?) {
    guard texts.indices.contains(i) else { return }
    texts[i].color = Graphics.color(hex: hex) == nil ? nil : hex?.lowercased()
  }
  /// Its outline's or shadow's colour ("#rrggbb"), nil (or one that isn't a colour) for the default.
  public mutating func setTextEdge(_ i: Int, _ hex: String?) {
    guard texts.indices.contains(i) else { return }
    texts[i].edge = Graphics.color(hex: hex) == nil ? nil : hex?.lowercased()
  }
  /// Its style (the label is the default).
  public mutating func setTextStyle(_ i: Int, _ style: Graphics.TextStyle) {
    guard texts.indices.contains(i) else { return }
    texts[i].style = style == .label ? nil : style.rawValue
  }
  /// Its alignment: left or right, anything else centred.
  public mutating func setTextAlign(_ i: Int, _ align: String?) {
    guard texts.indices.contains(i) else { return }
    texts[i].align = ["left", "right"].contains(align) ? align : nil
  }
  /// Cuts a text in two at `t`, each with all its words and its look: the left piece no longer goes out, the right piece
  /// no longer comes in, so nothing shows at the cut. The right piece's index, nil if either piece would be too short.
  public mutating func splitText(_ i: Int, at t: Double) -> Int? {
    guard texts.indices.contains(i) else { return nil }
    let asked = Self.round(t), t = frameCut(asked, from: texts[i].from, to: texts[i].to)
    let least = abs(t - asked) > 1e-9 ? 0.001 : oneFrame          // (a half put on frames shows a frame or more)
    guard t >= texts[i].from + least - 1e-9, t <= texts[i].to - least + 1e-9 else { return nil }
    var right = texts[i]
    right.origin = nil; right.delay = nil              // a new block: an AI text's delay doesn't play again on it
    right.speech = nil; right.voice = nil; right.spoken = nil   // its speech stays with the left piece, where it starts
    right.mark = TextMark()
    right.lasting = nil; texts[i].lasting = nil        // cut in two, neither is the whole video any more
    right.from = Self.round(t)
    right.enter = .off
    // a Loop carries on from where it had got to, so the cut doesn't jump
    if var l = right.loop { l.phase = Self.round((l.phase ?? 0) + t - (texts[i].from + (texts[i].delay ?? 0))); right.loop = l }
    // a cut inside the In or the Out would show it half done: that side goes without
    let inFor = texts[i].enter.map { $0.dur ?? TextAnimations.defaultDuration } ?? Graphics.textRise
    let outFor = right.exit.map { $0.dur ?? TextAnimations.defaultDuration } ?? Graphics.textFade
    if texts[i].enter != .off, t < texts[i].from + (texts[i].delay ?? 0) + inFor { texts[i].enter = .off }
    if right.exit != .off, t > right.to - outFor { right.exit = .off }
    let cut = Self.round(t) - texts[i].from
    (texts[i].keyframes, right.keyframes) = Self.splitOwnKeyframes(texts[i].keyframes, at: cut, length: texts[i].length, rest: texts[i].keyframeRest)
    texts[i].to = Self.round(t)
    texts[i].exit = .off
    texts.insert(right, at: i + 1)
    settleLayers()                                      // (the right half just in front of the left, where it was)
    return i + 1
  }

  public mutating func reorderTexts(frontFirst: [Int]) -> [Int: Int] {
    let slots = frontFirst.sorted(by: >)
    guard slots.allSatisfy(texts.indices.contains), Set(slots).count == slots.count else { return [:] }
    var next = texts
    var moved: [Int: Int] = [:]
    for (slot, old) in zip(slots, frontFirst) { next[slot] = texts[old]; moved[old] = slot }
    texts = next
    settleLayers()
    return moved
  }
  /// Takes these texts off together.
  public mutating func deleteTexts(_ indices: Set<Int>) -> Bool {
    guard !indices.isEmpty else { return false }
    texts = texts.enumerated().filter { !indices.contains($0.offset) }.map(\.element)
    compactTextLaneRows()
    settleLayers()
    return true
  }

  /// Writes compacted non-caption row assignments back into `laneRow.value` when any text has a custom row,
  /// preventing stale `laneRow` values from jumping rows after deletions.
  private mutating func compactTextLaneRows() {
    guard texts.contains(where: { $0.caption != true && $0.laneRow.value > 0 }) else { return }
    let rows = textRows
    for k in texts.indices where texts[k].caption != true {
      texts[k].laneRow.value = rows[k]
    }
  }
  /// Auto split: a clip per line, the time shared by each line's length, the look and place kept. The new first and last
  /// indices, nil for a single line or when some piece would be shorter than the shortest.
  public mutating func autoSplitText(_ i: Int) -> (first: Int, last: Int)? {
    guard texts.indices.contains(i), texts[i].lines.count >= 2 else { return nil }
    let t = texts[i], lines = t.lines, weights = lines.map { Double(max(1, $0.count)) }, total = weights.reduce(0, +)
    // shared out over the time it shows: an AI text's entrance delay is the first line's to wait through
    let wait = min(t.length, max(0, t.delay ?? 0)), shares = weights.map { (t.length - wait) * $0 / total }
    guard shares.allSatisfy({ $0 >= Self.shortest }) else { return nil }
    var from = t.from + wait, pieces: [TextItem] = []
    for (n, line) in lines.enumerated() {
      var p = t
      p.lines = [line]; p.lasting = nil
      // its line's styled words, now on its only line
      if var type = t.typography {
        type.runs = type.runs?.filter { $0.line == n }.map { r in var r = r; r.line = 0; return r }
        if type.runs?.isEmpty == true { type.runs = nil }
        p.typography = type.isEmpty && type.runs == nil ? nil : type
      }
      p.origin = nil; p.delay = nil                    // new blocks: an AI text's delay doesn't play again on them
      if n > 0 { p.speech = nil; p.voice = nil; p.spoken = nil; p.mark = TextMark() }   // the speech stays with the first, where it starts
      p.from = n == 0 ? t.from : Self.round(from)
      p.to = n == lines.count - 1 ? t.to : Self.round(from + shares[n])
      // nothing shows at the cuts between them, the first keeps its entrance and the last its exit
      if n > 0 { p.enter = .off }
      if n < lines.count - 1 { p.exit = .off }
      p.keyframes = Self.ownPart(t.keyframes, from: p.from - t.from, to: p.to - t.from, length: t.length, rest: t.keyframeRest)
      from += shares[n]
      pieces.append(p)
    }
    pieces[0].origin = t.origin; pieces[0].delay = t.delay
    texts.replaceSubrange(i...i, with: pieces)
    return (i, i + lines.count - 1)
  }
  /// How long a pasted script's line stays up: as long as it takes to read (0.04 s a character), and never under a
  /// second.
  public static func readingTime(_ line: String) -> Double { max(1, 0.04 * Double(line.count)) }

  /// The ⤢ page's Apply: a text for each line of `script`, one after another from where `base` starts, each with `base`'s
  /// look and place and held for its reading time. A line running past the video's end is cut off there and those after
  /// it are left out. The texts made, in order; empty when no line has words or none fits.
  public func scriptTexts(_ base: TextItem, script: String) -> [TextItem] {
    let lines = Self.textLines(script.components(separatedBy: .newlines))
    var at = base.from, out: [TextItem] = []
    for (n, line) in lines.enumerated() {
      guard at <= duration - Self.shortest else { break }
      var t = base
      t.lines = [line]; t.lasting = nil
      // a styled word stays on its line (the script's lines are the field's, a draft's styled words counted through them)
      if var type = base.typography {
        type.runs = type.runs?.filter { $0.line == n }.map { r in var r = r; r.line = 0; return r }
        if type.runs?.isEmpty == true { type.runs = nil }
        t.typography = type.isEmpty && type.runs == nil ? nil : type
      }
      if n > 0 { t.origin = nil; t.delay = nil; t.speech = nil; t.voice = nil; t.spoken = nil; t.mark = TextMark() }
      t.from = Self.round(at)
      // an AI text's wait before it comes in stays with the first, and it's held for its reading after it
      let wait = n == 0 ? max(0, t.delay ?? 0) : 0
      t.to = Self.round(min(duration, at + wait + Self.readingTime(line)))
      t.keyframes = n == 0 ? Self.ownPart(base.keyframes, from: 0, to: t.length, length: base.length, rest: base.keyframeRest) : []
      at = t.to
      out.append(t)
    }
    return out
  }

  /// Puts texts made by `scriptTexts` on the timeline: the first one's index, nil for none.
  public mutating func addTexts(_ made: [TextItem]) -> Int? {
    guard !made.isEmpty else { return nil }
    texts.append(contentsOf: made)
    settleLayers()
    return texts.count - made.count
  }

  /// Apply on the selected text `i`: it becomes `script`'s first line and the rest follow it, one text a line. Indices of
  /// the first and last, nil when the script has no words.
  public mutating func replaceTextWithScript(_ i: Int, script: String) -> (first: Int, last: Int)? {
    guard texts.indices.contains(i) else { return nil }
    let pieces = scriptTexts(texts[i], script: script)
    guard !pieces.isEmpty else { return nil }
    texts.replaceSubrange(i...i, with: pieces)
    settleLayers()                                      // (each line where the text was)
    return (i, i + pieces.count - 1)
  }

  public mutating func duplicateText(_ i: Int) -> Int? {
    guard texts.indices.contains(i) else { return nil }
    var copy = texts[i]
    copy.origin = nil                                   // (its delay kept: at the same moment, it comes in with the original)
    copy.speech = nil; copy.voice = nil; copy.spoken = nil   // the speech stays with the one it was read from
    copy.mark = TextMark()
    copy.layer = nil                                    // (a new one, where a new text goes: Arrange layers puts it elsewhere)
    texts.append(copy)
    settleLayers()
    return texts.count - 1
  }
  /// The text lane's rows: text that overlaps another goes down a row.
  public var textRows: [Int] {
    var rows = Array(repeating: 0, count: texts.count)
    var base = 0
    var marks = RowMarks()
    // (each one's times, read once: a text is a large value to look at again for every pair on the lane)
    let spans = texts.map { (from: $0.from, to: $0.to) }
    for captions in [false, true] {
      let these = texts.indices.filter { (texts[$0].caption == true) == captions }
      var placed: [Int] = []
      for j in these {
        let t = texts[j]
        // (the rows of the ones it overlaps, marked in one look at them: asked again for every row tried, a lane of
        // thousands at one moment took the cube of their number to lay out, and the editor lays it out at every change)
        marks.begin()
        let from = spans[j].from, to = spans[j].to
        for k in placed where spans[k].from < to - 1e-9 && from < spans[k].to - 1e-9 { marks.take(rows[k]) }
        rows[j] = marks.firstFree(from: captions ? base : base + max(0, t.laneRow.value))
        placed.append(j)
      }
      if !captions && !placed.isEmpty {
        // Close empty gaps between used non-caption text rows
        let used = Array(Set(placed.map { rows[$0] })).sorted()
        if used.last.map({ $0 + 1 != used.count }) == true {
          let place = Dictionary(uniqueKeysWithValues: used.enumerated().map { ($1, $0) })
          for j in placed { rows[j] = place[rows[j]] ?? rows[j] }
        }
        base = (placed.map { rows[$0] }.max() ?? -1) + 1
      }
    }
    return rows
  }

  /// Settles text `i`'s lane row after a horizontal slide or vertical row drag (`by` rows upward when positive on desktop).
  /// Preserves array indices so active drag gestures never cancel, swaps cleanly both up and down even when unrelated
  /// blocks occupy the origin row, and compacts empty gaps.
  @discardableResult
  public mutating func settleText(_ i: Int, from base: TimelineCut, rows by: Int = 0, maxRow: Int? = nil) -> Int {
    guard texts.indices.contains(i), base.texts.count == texts.count, texts[i].caption != true else { return i }
    let baseRows = base.textRows
    let t = texts[i]
    let overlapping = texts.indices.filter {
      $0 != i && texts[$0].caption != true && texts[$0].from < t.to - 1e-9 && t.from < texts[$0].to - 1e-9
    }
    let taken = Set(overlapping.map { baseRows[$0] })
    let rawDesired = max(0, baseRows[i] + by)
    var desired = maxRow.map { min($0, rawDesired) } ?? rawDesired
    var nextRow = Dictionary(uniqueKeysWithValues: texts.indices.filter { texts[$0].caption != true }.map { ($0, baseRows[$0]) })
    if taken.contains(desired) {
      if by < 0 {
        nextRow[i] = desired
        for k in overlapping where baseRows[k] >= desired && baseRows[k] < baseRows[i] {
          nextRow[k] = baseRows[k] + 1
        }
      } else if by > 0 {
        nextRow[i] = desired
        for k in overlapping where baseRows[k] > baseRows[i] && baseRows[k] <= desired {
          nextRow[k] = max(0, baseRows[k] - 1)
        }
      } else {
        while taken.contains(desired) { desired += 1 }
        if let maxRow { desired = min(maxRow, desired) }
        nextRow[i] = desired
      }
    } else {
      nextRow[i] = desired
    }
    for (k, r) in nextRow { texts[k].laneRow.value = r }
    let resolved = textRows
    if resolved == baseRows {
      for k in texts.indices where texts[k].caption != true { texts[k].laneRow = base.texts[k].laneRow }
    } else {
      for k in texts.indices where texts[k].caption != true { texts[k].laneRow.value = resolved[k] }
    }
    return i
  }
  /// `b` as the edit's text block, to draw (Graphics.textBlock).
  public func textBlock(_ i: Int) -> EditDocument.TextBlock? {
    guard texts.indices.contains(i) else { return nil }
    return Self.textBlock(texts[i])
  }
  /// A text, on the timeline or a draft, as the edit's text block.
  public static func textBlock(_ t: TextItem) -> EditDocument.TextBlock {
    EditDocument.TextBlock(lines: t.lines, size: t.size, top: t.top, from: t.from, to: t.to, delay: t.delay, font: t.font, color: t.color, style: t.style, align: t.align, edge: t.edge, x: t.x, rotate: t.rotate,
                           enter: t.enter, exit: t.exit, loop: t.loop, look: t.look, opacity: t.opacity, bubble: t.bubble, bubbleFlip: t.bubbleFlip,
                           typography: t.typography?.bounded, layer: t.layer, caption: t.caption, wrapSize: t.wrapSize, keyframes: t.keyframes.isEmpty ? nil : t.keyframes, blend: t.blend)
  }
  /// A saved `typography`, nil when there's none or it isn't one.
  static func typography(_ v: Any?) -> EditDocument.Typography? {
    guard var d = v as? [String: Any] else { return nil }
    // each run read on its own, so one an AI got wrong drops only itself
    let runs = (d["runs"] as? [Any] ?? []).compactMap { r -> EditDocument.Typography.Run? in
      guard let r = r as? [String: Any], JSONSerialization.isValidJSONObject(r), let data = try? JSONSerialization.data(withJSONObject: r) else { return nil }
      return try? JSONDecoder().decode(EditDocument.Typography.Run.self, from: data)
    }
    d["runs"] = nil
    func flag(_ k: String) -> Bool? { d[k] as? Bool }
    var t = EditDocument.Typography()
    t.bold = flag("bold"); t.italic = flag("italic"); t.underline = flag("underline")
    t.spacing = num(d["spacing"]); t.lineSpacing = num(d["lineSpacing"]); t.curve = num(d["curve"])
    t.runs = runs.isEmpty ? nil : runs
    return t.isEmpty && t.runs == nil ? nil : t
  }
  static func typographyJSON(_ t: EditDocument.Typography?) -> [String: Any]? {
    guard let t, let data = try? JSONEncoder().encode(t) else { return nil }
    return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
  }
  private static func motion(_ v: Any?) -> EditDocument.TextMotion? {
    guard let d = v as? [String: Any], let kind = d["kind"] as? String else { return nil }
    return EditDocument.TextMotion(kind: kind, dur: num(d["dur"]), speed: num(d["speed"]), phase: num(d["phase"]))
  }
  private static func motionJSON(_ m: EditDocument.TextMotion?) -> [String: Any]? {
    guard let m else { return nil }
    var d: [String: Any] = ["kind": m.kind]
    d["dur"] = m.dur; d["speed"] = m.speed; d["phase"] = m.phase
    return d
  }

  public static let transitionLength = 0.5
  public static var ownLengths: [String: Double] { CoreExtensions.transitions.ownLengths }
  /// How long a new transition of this kind is, in seconds.
  public static func defaultLength(_ kind: String) -> Double { ownLengths[kind] ?? transitionLength }

  /// The transition at the cut into piece `i` (nil: none). The first piece has no cut before it.
  public mutating func setTransition(_ i: Int, _ t: CutTransition?) {
    guard pieces.indices.contains(i), i > 0 else { return }
    // (never beside a gap: it would blend with the gap's black and has no box to pick it by; taking one off still works)
    if t != nil, pieces[i].isGap || pieces[i - 1].isGap { return }
    pieces[i].transition = t.map { CutTransition(kind: $0.kind, dur: min(Self.longestTransition, max(0.1, Self.round($0.dur)))) }
  }

  /// The same transition at every cut (Transitions' Apply to all).
  public mutating func setTransitionEverywhere(_ t: CutTransition?) {
    for i in pieces.indices.dropFirst() { setTransition(i, t) }
  }

  /// `doc` with this cut's hand-set transitions on their cuts (for the editor's preview, which draws them as the render
  /// does).
  public func previewTransitions(_ doc: EditDocument) -> EditDocument {
    var d = doc
    let s = starts
    d.transitions = pieces.indices.dropFirst().compactMap { i in
      pieces[i].transition.map { EditDocument.Transition(at: s[i], kind: $0.kind, dur: transitionLength(i) ?? $0.dur) }
    }
    // (its lengths are the cut's, already kept within the pieces: the document's pieces may be older than the cut's,
    // so the renderer isn't given them to keep it within again)
    d.pieces = []
    return d
  }

  /// How long piece i's transition (at its start) runs as drawn: its length, up to the cap at its cut (`transitionCap`),
  /// whatever its kind, so it never reaches past a short clip beside it into the shot beyond, and the two at a short
  /// clip's ends never overlap (Renderer caps a saved edit's the same way).
  public func transitionLength(_ i: Int) -> Double? {
    guard pieces.indices.contains(i), let t = pieces[i].transition else { return nil }
    return min(t.dur, transitionCap(i))
  }
  /// For the editor's preview: the other shot at timeline moment t of the blending
  /// transition at piece i's start, read as the render reads it (Renderer.transitionPartner, which the preview's own
  /// renderer can't: it's given no pieces): the piece whose footage it is (the incoming one before the cut, the outgoing
  /// one after), the second of its file it's read at (at its speed by the cut, held at its file's start and end, a
  /// reversed one held still), the moment next to the cut its piece is drawn at (`proxy`: half a frame into the incoming
  /// one, a frame before the cut for the outgoing one) and its file's second there (`base`). Nil for a photo.
  public func transitionPartner(cut i: Int, at t: Double, fps: Double) -> (index: Int, time: Double, proxy: Double, base: Double, rate: Double)? {
    guard i > 0, pieces.indices.contains(i) else { return nil }
    let s = starts, cutAt = s[i], before = t < cutAt, index = before ? i : i - 1, p = pieces[index]
    guard !p.photo else { return nil }
    let eps = 1 / max(1, fps), proxy = before ? cutAt + eps / 2 : cutAt - eps, edge = before ? proxy + eps : proxy - eps
    func source(_ x: Double) -> Double { p.source(at: min(max(0, x - s[index]), p.length)) }
    let base = source(proxy), next = source(edge)
    let rate = p.reversed ? 0 : max(0, (before ? next - base : base - next) / eps)
    var time = max(0, base + (t - proxy) * rate)
    if let length = sourceLength[p.clip] { time = min(time, max(0, length - 0.05)) }
    return (index, time, proxy, base, rate)
  }
  /// For the editor's preview: what to draw for the other shot at timeline moment t of the blending transition at piece
  /// i's start, so it's the picture the render draws (Renderer.partnerPicture: the frame `transitionPartner` reads, the
  /// rest of the piece's look as it stands next to the cut): a copy of the cut with that piece's footage moved along its
  /// file (`shifting`, its keyframes and reframe path with it) and the moment to draw it at. Where the file runs out
  /// before the move does (an outgoing clip that ends at its file's end, an incoming one that starts at its start), the
  /// rest is taken by drawing a moment nearer the cut, inside the piece. Nil for a photo.
  public func transitionPartnerStill(cut i: Int, at t: Double, fps: Double) -> (index: Int, cut: TimelineCut, at: Double)? {
    guard let q = transitionPartner(cut: i, at: t, fps: fps), let (c, moved) = shiftedFootage(q.index, by: q.time - q.base) else { return nil }
    let rest = q.time - q.base - moved, s0 = starts[q.index], length = pieces[q.index].length
    var at = q.proxy
    if abs(rest) > 1e-9, q.rate > 0 { at = min(max(q.proxy + rest / q.rate, s0 + 1e-3), s0 + length - 1e-3) }
    return (q.index, c, at)
  }
  /// A copy with piece i's footage moved `seconds` along its file, the same length on the timeline (its in and out points
  /// both moved): for the editor's preview, the other shot of a blending transition from before its in point or past its
  /// out point, drawn as the piece is drawn. Kept within its file, as the render holds
  /// the other shot on its first or last frame there. Nil for a photo. Its look stays as it was next to the cut: its
  /// keyframes and Auto reframe path, on its footage's clock, move with it, as the render draws the other shot's look at
  /// the piece's own moment.
  public func shifting(_ i: Int, bySource seconds: Double) -> TimelineCut? { shiftedFootage(i, by: seconds)?.cut }
  /// `shifting`, and how far the footage really moved (less than asked where its file runs out).
  func shiftedFootage(_ i: Int, by seconds: Double) -> (cut: TimelineCut, moved: Double)? {
    guard pieces.indices.contains(i), !pieces[i].photo else { return nil }
    let p = pieces[i]
    var moved = seconds
    if let length = sourceLength[p.clip] { moved = min(moved, max(0, length - p.b)) }   // (not past the file's end)
    moved = max(moved, -p.a)                                                            // (nor before its start)
    var c = self
    c.pieces[i].a += moved
    c.pieces[i].b += moved
    for k in c.pieces[i].keyframes.indices { c.pieces[i].keyframes[k].t += moved }
    if var r = c.pieces[i].reframe {
      r.path = r.path.map { pt in pt.isEmpty ? pt : [pt[0] + moved] + pt.dropFirst() }
      c.pieces[i].reframe = r
    }
    return (c, moved)
  }
  /// The longest a transition gets, in seconds.
  public static let longestTransition = 5.0
  /// The longest a transition at a cut between clips `before` and `after` seconds long is: half the shorter clip, down to
  /// a tenth of a second, from 0.1 s up to `longestTransition`.
  public static func transitionCap(before: Double, after: Double) -> Double {
    let half = min(before, after) / 2
    return min(longestTransition, max(0.1, ((half * 10) + 1e-6).rounded(.down) / 10))
  }
  /// The cap at piece i's cut (its start), `longestTransition` where there's no clip before it.
  public func transitionCap(_ i: Int) -> Double {
    guard i > 0, pieces.indices.contains(i) else { return Self.longestTransition }
    return Self.transitionCap(before: pieces[i - 1].length, after: pieces[i].length)
  }

  /// The piece's footage swapped for `clip` from source time `a`: the same place and length on the timeline, the same
  /// volume and speed; the crop and tilt go (another picture). A photo is on screen as long. `frame`: the new video's
  /// upright picture size, when known (of another shape than the edit, it sits whole with bars).
  @discardableResult
  public mutating func replace(_ i: Int, with clip: String, from a: Double, photo: Bool, sourceLength: Double? = nil, frame: CGSize? = nil, keepEffects: Bool = false) -> Bool {
    let old = pieces; defer { soundsFollow(old) }
    guard pieces.indices.contains(i) else { return false }
    var p = pieces[i]
    let length = p.length
    // (a video of another shape comes in whole, with bars, as one added with the +: `addedCrop`)
    p.clip = clip; p.photo = photo; p.crop = Self.addedCrop(photo: photo, frame: frame, in: shape); p.tilt = 0
    p.quality = nil                  // what Stabilize and Remove flickers found was the old footage's
    p.background = nil               // and its cut-out was the old footage's
    p.pushIn = photo ? 0 : nil       // a photo placed by hand holds still
    if !keepEffects { p.transform = nil } // its place on the frame (preserved when "Use the original video effect" is checked)
    p.chroma = nil                   // and its colour taken out
    if !keepEffects { p.mask = nil } // and the shape it showed through (preserved when keeping effects, e.g. split-screen mask)
    p.reframe = nil                  // and the person its Auto reframe followed (the new clip gets the edit's usual fit)
    p.ownCrop = nil
    if !keepEffects { p.enter = nil; p.exit = nil; p.combo = nil } // and how it came in and went out
    if let c = p.changeBG, p.ground?.image == c.image { p.ground = c.ground }   // a made background was the old picture's
    p.changeBG = nil
    // Reduce noise and Keep voice are the sound's, kept like the volume: the new video gets the old one's cleaning,
    // unless it's heard elsewhere on the timeline already (the setting is the video's, so that would change those too)
    let before = pieces[i].clip == clip ? nil : pieces[i].clip
    if let before, !photo, voiceEnhance[clip] == nil, !removeVoice.contains(clip),
       !pieces.contains(where: { $0.clip == clip }), !tracks.contains(where: { $0.clip == clip }) {
      if let strength = voiceEnhance[before] { voiceEnhance[clip] = strength }
      if removeVoice.contains(before) { removeVoice.insert(clip) }
    }
    p.beatMarks = nil                // and its beats were on the old footage's moments
    // Motion blur stays with a video, as its speed does (it's a look on whatever footage is there); a photo has none
    p.reversed = false               // the new footage plays forwards (Reverse makes its copy from what's picked)
    p.key = FootageKey()
    if photo { p.voiceFilter = nil }                 // (a photo has no sound)
    if photo { p.speed = 1; p.changePitch = false; p.curve = nil; p.velocity = nil; p.smooth = nil; p.motionBlur = nil; p.a = 0; p.b = Self.round(length) }
    else {
      if let sourceLength { self.sourceLength[clip] = sourceLength }
      let limit = self.sourceLength[clip] ?? .infinity
      let footage = p.b - p.a                        // (a curve: the same footage length plays as long)
      p.a = Self.round(min(max(0, a), max(0, limit - footage)))
      p.b = Self.round(min(limit, p.a + footage))
    }
    // keyframes stay on the same moments of the clip on the timeline (its motion and fades go on), now on the new footage
    let was = pieces[i]
    if !was.keyframes.isEmpty {
      let from = was.footageMap(), to = p.footageMap()
      p.keyframes = Keyframes.tidy(was.keyframes.map { k in var k = k; k.t = Self.round(to.footage(from.timeline(k.t))); return k })
    }
    pieces[i] = p
    return true
  }

  public mutating func carryVoice(from: String, to clip: String) {
    guard voiceEnhance[clip] == nil, !removeVoice.contains(clip) else { return }
    if let strength = voiceEnhance[from] { voiceEnhance[clip] = strength }
    if removeVoice.contains(from) { removeVoice.insert(clip) }
  }

  public mutating func moveVoice(from: String, to clip: String, photo: Bool) {
    guard from != clip else { return }
    if !photo { carryVoice(from: from, to: clip) }
    let played = pieces.contains { $0.clip == from } || clipOverlays.contains { $0.clip == from } || tracks.contains { $0.clip == from }
    if !played { voiceEnhance[from] = nil; removeVoice.remove(from) }
  }

  /// The sound's settings another cut has for its clips, taken for the clips this one has none for (a filled template
  /// put into an open video: TimelineCutTemplates.swift).
  mutating func takeVoice(of other: TimelineCut) {
    for (clip, strength) in other.voiceEnhance where voiceEnhance[clip] == nil && !removeVoice.contains(clip) { voiceEnhance[clip] = strength }
    for clip in other.removeVoice where voiceEnhance[clip] == nil { removeVoice.insert(clip) }
  }

  /// A photo's picture swapped for an edited copy of it (`clip`), everything else
  /// kept: its place, length, look, cut-out, transform and animations. `sameShape`: the new picture has the old one's
  /// pixel size, so its crop still fits; otherwise the crop goes. False for a video or the same picture.
  @discardableResult
  public mutating func swapPhoto(_ i: Int, with clip: String, sameShape: Bool) -> Bool {
    guard pieces.indices.contains(i), pieces[i].photo, pieces[i].clip != clip else { return false }
    pieces[i].clip = clip
    if !sameShape { pieces[i].crop = nil }
    return true
  }

  /// Moves the piece's start to source time `a` (dragging its left edge), within the source and the shortest length.
  /// A reversed piece's start shows the end of its footage: `a` is where its footage now ends (footage(atTimeline:) says
  /// where the pointer is either way).
  public mutating func trimStart(_ i: Int, to a: Double) {
    let old = pieces; defer { soundsFollow(old) }
    guard pieces.indices.contains(i) else { return }
    var p = pieces[i]
    if p.reversed && !p.photo {
      // as trimEnd moves a forward piece's end: never past the footage's end, the earliest leaving the shortest length
      let limit = sourceLength[p.clip] ?? .infinity
      let earliest = min(max(p.a, p.b), p.velocity != nil || p.curve != nil ? Self.ceilMs(p.footage(atTimeline: p.length - Self.shortest)) : p.a + frameFootage(p))
      p.b = Self.round(min(limit, max(earliest, min(a, limit))))
      if let b = framed(p, at: i) { p.b = min(limit, Self.floorMs(p.a + b)) }
    } else if p.photo {
      // a photo has no source time: its left edge only changes how long it's on screen (its keyframes moving with
      // the rest of it, so each stays on the same moment of it on the timeline, as on a video's footage)
      // (never under the shortest length from its own start: a split photo's second half starts after 0)
      p.b = Self.round(max(p.a + oneFrame * p.speed, p.b - (a - p.a)))
      if let b = framed(p, at: i) { p.b = Self.floorMs(p.a + b) }
      p.keyframes = Keyframes.shifted(p.keyframes, by: p.b - pieces[i].b)
    } else {
      // never before the footage's start, whatever the shortest length would want; the latest start leaving the shortest
      // length, through the clip's own speed (a velocity clip keeps its speeds over the footage left)
      // (a piece already shorter than that, a leftover a delete by words kept to hold part of a word, is never grown by the
      // clamp: its start doesn't move back over footage that was cut)
      let latest = max(min(p.a, p.b), p.velocity != nil || p.curve != nil ? Self.floorMs(p.footage(atTimeline: p.length - Self.shortest)) : p.b - frameFootage(p))
      p.a = Self.round(max(0, min(max(0, a), latest)))
      if let b = framed(p, at: i) { p.a = max(0, Self.ceilMs(p.b - b)) }
    }
    cutVelocity(&p, from: pieces[i])
    cutCurve(&p, from: pieces[i])
    pieces[i] = p
  }

  /// Moves the piece's end to source time `b` (dragging its right edge). A reversed piece's end shows the start of its
  /// footage: `b` is where its footage now starts.
  public mutating func trimEnd(_ i: Int, to b: Double) {
    let old = pieces; defer { soundsFollow(old) }
    guard pieces.indices.contains(i) else { return }
    var p = pieces[i]
    if p.reversed && !p.photo {
      // as trimStart moves a forward piece's start: never before the footage's start, the latest leaving the shortest length
      let latest = max(min(p.a, p.b), p.velocity != nil || p.curve != nil ? Self.floorMs(p.footage(atTimeline: Self.shortest)) : p.b - frameFootage(p))
      p.a = Self.round(max(0, min(max(0, b), latest)))
      if let f = framed(p, at: i) { p.a = max(0, Self.ceilMs(p.b - f)) }
      cutVelocity(&p, from: pieces[i])
      cutCurve(&p, from: pieces[i])
      pieces[i] = p
      return
    }
    let limit = p.photo ? .infinity : sourceLength[p.clip] ?? .infinity
    // never past the footage's end, whatever the shortest length would want; the earliest end leaving the shortest length
    // through the clip's own speed (as trimStart)
    // (and an end already nearer than that never goes out over footage that was cut, or that the next piece plays)
    let earliest = min(max(p.a, p.b), (p.velocity != nil || p.curve != nil) && !p.photo ? Self.ceilMs(p.footage(atTimeline: Self.shortest)) : p.a + frameFootage(p))
    p.b = Self.round(min(limit, max(earliest, min(b, limit))))
    if let f = framed(p, at: i) { p.b = min(limit, Self.floorMs(p.a + f)) }
    cutVelocity(&p, from: pieces[i])
    cutCurve(&p, from: pieces[i])
    pieces[i] = p
  }

  func frameFootage(_ p: Piece) -> Double { oneFrame * p.edgeSpeed(leading: false) }

  /// A piece (not on a curve) left shorter than the shortest by a trim, as piece i: the footage it then keeps for whole
  /// frames from where it starts on the timeline (`frameLength`; the caller rounds its moving end in, down at an end and
  /// up at a start, to the thousandth a saved edit keeps, so a slowed one never reaches the next frame); nil when it's
  /// the shortest or longer, on a curve, shorter than a frame (a leftover a delete by words kept to hold part of a word
  /// stays as it is), or when whole frames would make it longer than it was before the trim (a trim inwards never brings
  /// back what was cut).
  func framed(_ p: Piece, at i: Int) -> Double? {
    guard p.velocity == nil, p.curve == nil, p.length < Self.shortest - 1e-9, p.length >= oneFrame - 1e-9,
          pieces.indices.contains(i), starts.indices.contains(i) else { return nil }
    let length = frameLength(from: starts[i], p.length)
    guard length <= max(p.length, pieces[i].length) + 1e-9 else { return nil }
    return length * p.speed
  }

  /// Piece i's beat marks (BeatMarks.swift: Add beat, Delete beat, Auto-generate).
  mutating func setBeatMarks(_ i: Int, _ m: BeatMarks?) { pieces[i].beatMarks = m }

  /// A velocity clip whose footage moved from `old`'s (a trim, at either end, inwards or out): its beats kept where they
  /// are on the footage (and numbered as before) and its timing made from them (velocityTiming), so every frame left
  /// plays and looks exactly as before.
  private func cutVelocity(_ p: inout Piece, from old: Piece) {
    guard let v = old.velocity, !p.photo, old.b > old.a, p.a != old.a || p.b != old.b else { return }
    let (first, last) = p.playOrder(p.a, p.b)
    p.velocity = v.restricted(old.progress(first), old.progress(last))
    Self.velocityTiming(&p)
  }

  /// A curved clip (a preset, Custom, or a preset's points edited) whose footage moved from `old`'s: its curve cut to
  /// the footage left, as a split's halves are, so every frame left plays exactly as before; footage brought back past
  /// its old ends plays at the speed its curve had there (what's beyond them wasn't kept). The edge follows the pointer
  /// through the same mapping (Piece.footage(atTimeline:)).
  private func cutCurve(_ p: inout Piece, from old: Piece) {
    guard old.velocity == nil, let c = old.curve, !p.photo, old.b > old.a, p.a != old.a || p.b != old.b, p.b > p.a else { return }
    let (first, last) = p.playOrder(p.a, p.b)
    p.curve = c.restricted(old.progress(first), old.progress(last))
  }

  /// A velocity clip's timing, always made from its effect, so nothing stands in for it out of step: its curve from its
  /// beats and Speed (Velocity.curve; none when no two beats have its footage between them, and then it plays at 1x), and
  /// its speed 1 (what plays without a curve; a saved velocity clip's `speed` holds its curve's average, which isn't it).
  static func velocityTiming(_ p: inout Piece) {
    guard let v = p.velocity else { return }
    p.curve = Velocity.curve(beats: v.beats, speed: v.speedSetting)
    p.speed = 1
  }
  static func floorMs(_ x: Double) -> Double { (x * 1000 + 1e-6).rounded(.down) / 1000 }
  static func ceilMs(_ x: Double) -> Double { (x * 1000 - 1e-6).rounded(.up) / 1000 }

  /// The piece's volume as a factor (1 = as levelled, 0 = muted).
  public func volume(_ i: Int) -> Double {
    guard pieces.indices.contains(i), let db = pieces[i].gainDb else { return 1 }
    return db <= Self.muted ? 0 : pow(10, db / 20)
  }
  /// What Normalize loudness turns the piece's sound by, as a factor on its Volume: what it plays at is the two together,
  /// in the preview, the meter and the saved video.
  public func normalizeFactor(_ i: Int) -> Double {
    guard pieces.indices.contains(i), let db = pieces[i].normalizeDb else { return 1 }
    return pow(10, db / 20)
  }
  /// Normalize loudness on piece i: `db` turns its sound to the target loudness, and its Volume goes back to 0 dB so
  /// what it's typed to afterwards trims from there (a muted one stays muted; its keyframes stay on top). Nil turns it
  /// off and leaves its Volume as it is.
  public mutating func setNormalize(_ i: Int, _ db: Double?) {
    guard pieces.indices.contains(i), !pieces[i].photo else { return }
    pieces[i].normalizeDb = db.flatMap { $0.isFinite ? ($0 * 10).rounded() / 10 : nil }
    if db != nil, let g = pieces[i].gainDb, g > Self.muted { pieces[i].gainDb = nil }
  }

  public mutating func setVolume(_ i: Int, _ v: Double) {
    guard pieces.indices.contains(i) else { return }
    pieces[i].gainDb = v <= 0.001 ? Self.muted : abs(v - 1) < 0.005 ? nil : (20 * log10(v) * 10).rounded() / 10
  }

  /// The strength Reduce noise cleans a video's sound with (the Voice Enhance skill's own starting strength).
  public static let reduceNoise = 0.75

  /// Whether the piece's video has its noise reduced.
  public func reducesNoise(_ i: Int) -> Bool { pieces.indices.contains(i) && voiceEnhance[pieces[i].clip] != nil }

  /// Reduce noise on or off for the piece's video. A strength set elsewhere (Voice Enhance) is kept when it's turned
  /// on.
  public mutating func setReduceNoise(_ i: Int, _ on: Bool) {
    guard pieces.indices.contains(i), !pieces[i].photo else { return }
    let clip = pieces[i].clip
    voiceEnhance[clip] = on ? voiceEnhance[clip] ?? Self.reduceNoise : nil
    if on { removeVoice.remove(clip) }                          // cleaning the voice and removing it don't go together
  }

  public func pieceVoiceFilter(_ i: Int) -> String? { pieces.indices.contains(i) && !pieces[i].photo ? pieces[i].voiceFilter : nil }

  /// Audio effects on a main clip, as an overlay's (setClipOverlayVoiceFilter): a voice filter (or a Voice character
  /// made on the device) on this piece's sound alone, nil for none. A photo has no sound.
  public mutating func setPieceVoiceFilter(_ i: Int, _ id: String?) {
    guard pieces.indices.contains(i), !pieces[i].photo else { return }
    pieces[i].voiceFilter = VoiceFilters.named(id)?.id
  }

  /// The piece's video's Enhance voice strength (a main clip's, as an overlay's), 0…1, nil for
  /// off or a photo. The same setting as its Reduce noise (which is Enhance voice at its starting strength).
  public func pieceEnhance(_ i: Int) -> Double? { pieces.indices.contains(i) && !pieces[i].photo ? voiceEnhance[pieces[i].clip] : nil }

  /// Enhance voice for the piece's video (every piece of it, and its sound on the lane), as an overlay's
  /// (setClipOverlayEnhance): a strength, or nil for off; on takes Remove voice off. A photo has none.
  public mutating func setPieceEnhance(_ i: Int, _ strength: Double?) {
    guard pieces.indices.contains(i), !pieces[i].photo else { return }
    let clip = pieces[i].clip
    voiceEnhance[clip] = strength.map { min(1, max(0.01, ($0 * 100).rounded() / 100)) }
    if strength != nil { removeVoice.remove(clip) }
  }

  /// The strength Keep voice cleans with: the cleaner's whole output, everything it hears as not voice taken out.
  public static let keepVoice = 1.0

  /// Whether the piece's video has Isolate voice › Keep voice: its cleaning at full strength (set here, or by Enhance
  /// voice's slider or the Voice Enhance skill at 100 %, which sound the same).
  public func keepsVoice(_ i: Int) -> Bool {
    pieces.indices.contains(i) && !pieces[i].photo && (voiceEnhance[pieces[i].clip] ?? 0) >= Self.keepVoice - 0.005
  }

  /// Isolate voice for the piece's video (every piece of it, and its sound on the lane): Keep voice is Reduce noise at full
  /// strength, so the two are one setting and the sound is never cleaned twice. None takes Keep voice off (the sound as
  /// recorded); a weaker Reduce noise or Enhance voice it didn't set is left alone.
  public mutating func setKeepVoice(_ i: Int, _ on: Bool) {
    guard pieces.indices.contains(i), !pieces[i].photo else { return }
    let clip = pieces[i].clip
    if on { voiceEnhance[clip] = Self.keepVoice; removeVoice.remove(clip) } else if keepsVoice(i) { voiceEnhance[clip] = nil }
  }

  /// Isolate voice's three choices.
  public enum Isolation: String, Sendable, CaseIterable { case none, keep, remove }

  /// The piece's video's Isolate voice choice (a weaker Reduce noise or Enhance voice is None here).
  public func isolation(_ i: Int) -> Isolation {
    guard pieces.indices.contains(i), !pieces[i].photo else { return .none }
    return removeVoice.contains(pieces[i].clip) ? .remove : keepsVoice(i) ? .keep : .none
  }

  /// Isolate voice for the piece's video: Keep voice (Reduce noise at full strength), Remove voice (the voice taken out,
  /// the rest kept; any cleaning of the voice goes, as it would be removed anyway), or None (the sound as recorded; a
  /// weaker Reduce noise or Enhance voice that Isolate voice didn't set is left alone). Keep and Remove exclude each other.
  public mutating func setIsolation(_ i: Int, _ choice: Isolation) {
    guard pieces.indices.contains(i), !pieces[i].photo else { return }
    let clip = pieces[i].clip
    switch choice {
    case .keep: setKeepVoice(i, true)
    case .remove: removeVoice.insert(clip); voiceEnhance[clip] = nil
    case .none: removeVoice.remove(clip); setKeepVoice(i, false)
    }
  }

  /// Remove voice on or off for a video by its clip id, wherever it plays (its pieces, and its sound on the lane: an
  /// extracted track, whose clip may be gone from the timeline). On takes any cleaning of the voice off, as setIsolation does.
  public mutating func setRemoveVoice(clip: String, _ on: Bool) {
    guard pieces.contains(where: { $0.clip == clip && !$0.photo }) || tracks.contains(where: { $0.clip == clip && $0.sound == nil }) else { return }
    if on { removeVoice.insert(clip); voiceEnhance[clip] = nil } else { removeVoice.remove(clip) }
  }

  /// Whether the track's clip plays with its voice taken out (Remove voice, set on its video).
  public func trackRemovesVoice(_ i: Int) -> Bool { tracks.indices.contains(i) && removeVoice.contains(tracks[i].clip) }

  /// Whether a sound on the lane has its noise reduced (any cleaning of its voice: Reduce noise, Enhance voice, Keep
  /// voice), as a clip's Reduce noise reads.
  public func trackReducesNoise(_ i: Int) -> Bool { tracks.indices.contains(i) && tracks[i].sound == nil && voiceEnhance[tracks[i].clip] != nil }

  /// Reduce noise on or off for a sound on the lane, as a clip's switch: its file's sound cleaned at Reduce noise's
  /// strength, or a strength already set (Enhance voice) kept; off, its cleaning goes. On takes Remove voice off
  /// (cleaning the voice and removing it don't go together). False on a built-in sound effect.
  @discardableResult
  public mutating func setTrackReduceNoise(_ i: Int, _ on: Bool) -> Bool {
    guard tracks.indices.contains(i), tracks[i].sound == nil else { return false }
    let clip = tracks[i].clip
    voiceEnhance[clip] = on ? voiceEnhance[clip] ?? Self.reduceNoise : nil
    if on { removeVoice.remove(clip) }
    return true
  }

  /// Isolate voice on a sound on the lane, as a clip's: its sound's choice, by its clip (a split sound's halves, and
  /// every sound playing that file, alike, as every piece of a video is). A built-in sound has none.
  public func trackIsolation(_ i: Int) -> Isolation {
    guard tracks.indices.contains(i), tracks[i].sound == nil else { return .none }
    let clip = tracks[i].clip
    return removeVoice.contains(clip) ? .remove : (voiceEnhance[clip] ?? 0) >= Self.keepVoice - 0.005 ? .keep : .none
  }

  /// Isolate voice for a sound on the lane: Keep voice (its cleaning at full strength, as a clip's), Remove voice (the
  /// voice taken out, any cleaning off), or None (as recorded; a weaker Enhance voice it didn't set stays). False, and
  /// nothing changed, on a built-in sound effect.
  @discardableResult
  public mutating func setTrackIsolation(_ i: Int, _ choice: Isolation) -> Bool {
    guard tracks.indices.contains(i), tracks[i].sound == nil else { return false }
    let clip = tracks[i].clip
    switch choice {
    case .keep: voiceEnhance[clip] = Self.keepVoice; removeVoice.remove(clip)
    case .remove: removeVoice.insert(clip); voiceEnhance[clip] = nil
    case .none:
      removeVoice.remove(clip)
      if trackIsolation(i) == .keep { voiceEnhance[clip] = nil }
    }
    return true
  }

  // An overlay's sound tools: a clip's Extract audio, Isolate voice and Reduce noise. Isolate voice and Reduce noise
  // clean its video's sound by its clip, wherever it plays (its pieces, other overlays of it, its sound on the audio
  // lane), as a clip's do: the edit's audio.voiceEnhance and removeVoice, which the preview and the render already clean
  // an overlay's sound with.

  /// Whether overlay i is a video whose sound can be cleaned (a photo has none).
  public func clipOverlayHasSound(_ i: Int) -> Bool { clipOverlays.indices.contains(i) && !clipOverlays[i].photo }

  /// Whether the overlay's video has its noise reduced.
  public func clipOverlayReducesNoise(_ i: Int) -> Bool { clipOverlayHasSound(i) && voiceEnhance[clipOverlays[i].clip] != nil }

  /// Reduce noise on or off for the overlay's video, as a clip's (setReduceNoise): a strength set elsewhere (Enhance
  /// voice) kept when it's turned on; on takes Remove voice off.
  public mutating func setClipOverlayReduceNoise(_ i: Int, _ on: Bool) {
    guard clipOverlayHasSound(i) else { return }
    let clip = clipOverlays[i].clip
    voiceEnhance[clip] = on ? voiceEnhance[clip] ?? Self.reduceNoise : nil
    if on { removeVoice.remove(clip) }
  }

  /// The overlay's video's Isolate voice choice (a weaker Reduce noise or Enhance voice is None here), as a clip's.
  public func clipOverlayIsolation(_ i: Int) -> Isolation {
    guard clipOverlayHasSound(i) else { return .none }
    let clip = clipOverlays[i].clip
    return removeVoice.contains(clip) ? .remove : (voiceEnhance[clip] ?? 0) >= Self.keepVoice - 0.005 ? .keep : .none
  }

  /// Isolate voice for the overlay's video, as a clip's (setIsolation): Keep voice (Reduce noise at full strength),
  /// Remove voice (the voice taken out, any cleaning off), or None (as recorded; a weaker Reduce noise or Enhance voice
  /// it didn't set is left alone).
  public mutating func setClipOverlayIsolation(_ i: Int, _ choice: Isolation) {
    guard clipOverlayHasSound(i) else { return }
    let clip = clipOverlays[i].clip
    switch choice {
    case .keep: voiceEnhance[clip] = Self.keepVoice; removeVoice.remove(clip)
    case .remove: removeVoice.insert(clip); voiceEnhance[clip] = nil
    case .none:
      if clipOverlayIsolation(i) == .keep { voiceEnhance[clip] = nil }
      removeVoice.remove(clip)
    }
  }

  /// The overlay's own sound as a sound on the audio lane under it, where it plays, the overlay muted (a clip's Extract
  /// audio, extractAudio): its index there. Nil for a photo, a muted overlay, or one at another speed (the lane's sound
  /// plays its footage at its own speed: a clip at another speed has none to take either).
  @discardableResult
  public mutating func extractClipOverlayAudio(_ i: Int, title: String? = nil) -> Int? {
    // (reversed, its sound plays backwards: a sound on the lane plays forwards, as a reversed clip's Extract audio refuses)
    guard clipOverlayHasSound(i), clipOverlays[i].normalSpeed, !clipOverlays[i].reversed, (clipOverlays[i].gainDb ?? 0) > Self.muted else { return nil }
    let o = clipOverlays[i]
    guard let t = addTrack(clip: o.clip, srcIn: o.a, from: o.from, length: o.length, gainDb: o.gainDb ?? 0,
                           fadeInMs: 12, fadeOutMs: 12, title: title ?? nextExtractedTitle()) else { return nil }
    clipOverlays[i].gainDb = Self.muted
    if let f = o.voiceFilter { tracks[t].filter = f; clipOverlays[i].voiceFilter = nil }
    tracks[t].normalizeDb = o.normalizeDb
    clipOverlays[i].normalizeDb = nil
    if let ch = o.channelMode { tracks[t].channelMode = ch; clipOverlays[i].channelMode = nil }
    return t
  }

  /// How each video's sound is cleaned (VoiceCleaning), by clip: what the preview and the render play.
  public var cleanings: [String: VoiceCleaning] {
    Set(voiceEnhance.keys).union(removeVoice).reduce(into: [:]) { d, clip in
      d[clip] = VoiceCleaning.of(clip, voiceEnhance: voiceEnhance, removeVoice: removeVoice)
    }
  }

  /// Whether a clip is heard from the audio lane alone: a recording, a song, or a video's sound extracted (its piece muted).
  public func heardOnlyOnLane(_ clip: String) -> Bool {
    guard tracks.contains(where: { $0.clip == clip }) else { return false }
    if clipOverlays.contains(where: { $0.clip == clip && !$0.photo && ($0.gainDb ?? 0) > Self.muted }) { return false }
    return muteClips || !pieces.indices.contains { pieces[$0].clip == clip && !pieces[$0].photo && pieceHeard($0) }
  }

  /// The voice filter on the track, nil for none (Audio effects; it's the track's, not its clip's).
  public mutating func setTrackFilter(_ i: Int, _ id: String?) {
    guard tracks.indices.contains(i), tracks[i].sound == nil else { return }
    tracks[i].filter = id.flatMap { VoiceFilters.named($0)?.id }
  }

  /// The track's sound swapped for another clip (a remade copy of the part it plays, or
  /// the original back), where it sits on the timeline unchanged. Its voice filter comes off: the new sound is the voice.
  /// `voiceOf`: the Media id a remade take was made from (nil when it's the track's own sound again), so a text's speech
  /// stays linked to it.
  public mutating func setTrackSound(_ i: Int, clip: String, srcIn: Double, title: String?, voiceOf: String? = nil) {
    guard tracks.indices.contains(i), tracks[i].sound == nil, !clip.isEmpty else { return }
    let was = tracks[i].srcIn
    tracks[i].clip = clip
    tracks[i].srcIn = max(0, srcIn)
    tracks[i].title = title
    tracks[i].filter = nil
    tracks[i].voiceOf = voiceOf == clip ? nil : voiceOf
    let shift = tracks[i].srcIn - was
    tracks[i].beatMarks = nil                    // (its beats were on the old sound's moments)
    tracks[i].keyframes = Keyframes.shifted(tracks[i].keyframes, by: shift)
    if var pm = tracks[i].preMute, abs(shift) > 1e-9 {
      pm.keyframeVolumes = pm.keyframeVolumes.map { .init(t: max(0, $0.t + shift), volume: $0.volume) }
      tracks[i].preMute = pm
    }
  }


  public func remadeSrcIn(_ i: Int, madeFrom srcIn: Double, length: Double) -> Double? {
    guard tracks.indices.contains(i) else { return nil }
    let t = tracks[i], slack = 0.002
    guard t.srcIn >= srcIn - slack, t.srcIn + t.srcLength <= srcIn + length + slack else { return nil }
    return Self.round(max(0, t.srcIn - srcIn))
  }

  public mutating func markTrack(_ i: Int, _ id: Int) {
    guard tracks.indices.contains(i) else { return }
    tracks[i].mark.id = id
  }

  public func track(marked id: Int) -> Int? { tracks.firstIndex { $0.mark.id == id } }

  /// How strongly the track's clip is cleaned (Enhance voice), 0…1, nil when it isn't.
  public func trackEnhance(_ i: Int) -> Double? { tracks.indices.contains(i) ? voiceEnhance[tracks[i].clip] : nil }

  public func clipOverlayEnhance(_ i: Int) -> Double? { clipOverlayHasSound(i) ? voiceEnhance[clipOverlays[i].clip] : nil }

  /// Enhance voice for the overlay's video, by its clip as a sound's on the lane (setTrackEnhance): a strength, or nil
  /// for off; on takes Remove voice off. A photo has none.
  public mutating func setClipOverlayEnhance(_ i: Int, _ strength: Double?) {
    guard clipOverlayHasSound(i) else { return }
    let clip = clipOverlays[i].clip
    voiceEnhance[clip] = strength.map { min(1, max(0.01, ($0 * 100).rounded() / 100)) }
    if strength != nil { removeVoice.remove(clip) }
  }

  /// Audio effects on the overlay's sound: one of the voice filters or the Voice characters made on the device
  /// (VoiceFilters.named, as on a sound on the audio lane), nil for Original. A photo has none; the AI characters aren't
  /// among them.
  public mutating func setClipOverlayVoiceFilter(_ i: Int, _ id: String?) {
    guard clipOverlayHasSound(i) else { return }
    clipOverlays[i].voiceFilter = VoiceFilters.named(id)?.id      // (a voice filter, or a Voice character made on the device)
  }

  /// The overlay's sound as a sound on the lane plays it, for what the preview makes of it (its voice filter, through
  /// its speed: the lane's FilteredVoice): nil with no voice filter (its own sound plays as it is).
  public func clipOverlaySound(_ i: Int) -> Track? {
    // (one with a curve is made along it instead: the preview's curved sound, its voice filter put on there)
    // (a velocity effect with no curve plays at 1x: made here, as any other)
    guard clipOverlayHasSound(i), let f = clipOverlays[i].voiceFilter, clipOverlays[i].curve == nil else { return nil }
    let o = clipOverlays[i]
    var t = Track(clip: o.clip, srcIn: o.a, from: o.from, to: o.to)
    t.speed = o.speed; t.filter = f; t.changePitch = o.changePitch    // (its pitch following its speed, as the saved video plays it)
    return t
  }

  /// Enhance voice for the track's clip: a strength, or nil for off (it's the clip's, as Reduce noise is).
  public mutating func setTrackEnhance(_ i: Int, _ strength: Double?) {
    guard tracks.indices.contains(i), tracks[i].sound == nil else { return }
    voiceEnhance[tracks[i].clip] = strength.map { min(1, max(0.01, ($0 * 100).rounded() / 100)) }
    if strength != nil { removeVoice.remove(tracks[i].clip) }
  }

  /// Sets the piece's speed, in steps of 0.1 within `rates`. Its footage stays the same; its length on the timeline
  /// changes. A speed that would leave it shorter than the shortest length gives it the nearest speed that doesn't
  /// (as Velocity's Adjust does), the fastest its footage allows (9.5 s: 95x).
  public mutating func setSpeed(_ i: Int, _ v: Double) {
    let old = pieces; defer { soundsFollow(old) }
    guard pieces.indices.contains(i) else { return }
    let p = pieces[i], footage = p.b - p.a
    var speed = Self.fittingSpeed(v, footage: footage)
    // a piece already shorter than the shortest length (a leftover a delete by words kept to hold part of a word) takes the
    // speed asked for, or the nearest that doesn't make it shorter than it is now (never the slowest because it's short)
    if !p.photo, p.length < Self.shortest - 1e-9, p.length > 0 {
      let now = ((footage / p.length + 1e-9) * 10).rounded(.down) / 10
      speed = min(Self.rates.upperBound, max(Self.rates.lowerBound, min((v * 10).rounded() / 10, max(speed, now))))
    }
    pieces[i].speed = speed
    pieces[i].curve = nil                       // Normal's speed replaces a curve
    pieces[i].velocity = nil                    // and a velocity effect
  }

  /// `v` in tenths within `rates`, no faster than leaves `footage` seconds the shortest length on the timeline.
  public static func fittingSpeed(_ v: Double, footage: Double) -> Double {
    let fastest = max(rates.lowerBound, ((footage / shortest + 1e-9) * 10).rounded(.down) / 10)
    return min(fastest, rates.upperBound, max(rates.lowerBound, (v * 10).rounded() / 10))
  }

  /// Smooth slow-mo for the piece: Faster process (.blend), Better quality (.flow) or nil for off. A photo has none.
  /// It's kept at any speed and frames are made only where it's slowed.
  @discardableResult
  public mutating func setSmooth(_ i: Int, _ way: SmoothSlowMo?) -> Bool {
    guard pieces.indices.contains(i), !pieces[i].photo else { return false }
    pieces[i].smooth = way
    return true
  }

  /// Reverse: piece i's footage plays backwards, its last frame first, or (a reversed piece) forwards again. Its place
  /// and length on the timeline don't change, and nor does anything riding along on the timeline: texts, stickers,
  /// effects, sounds and the edit's B-roll stay where they are (FootageKey), while its own beat marks stay on their
  /// footage moments, now elsewhere on it. Its speed, curve or velocity effect time the footage as it plays, so they stay
  /// too. False on a photo, or while its sound plays in step on the audio lane (reverseRefusal).
  @discardableResult
  public mutating func reverse(_ i: Int) -> Bool {
    guard pieces.indices.contains(i), reverseRefusal(i) == nil else { return false }
    let p = pieces[i]
    pieces[i].key = p.key.mirrored(a: p.a, b: p.b)
    pieces[i].reversed.toggle()
    // a velocity effect whose beats were heard in the clip's own sound: that sound now plays the other way, so its beats
    // are mirrored with it (as an effect made after Reverse hears them), and it stays in step with what's heard
    if let v = p.velocity, v.source == "video" {
      var w = v
      w.beats = v.usable.map { ((1 - $0) * 1e9).rounded() / 1e9 }.reversed()
      pieces[i].velocity = w
      Self.velocityTiming(&pieces[i])
    }
    return true
  }

  /// A reopened draft's Reverse bookkeeping (footageKeys), put back only when the saved edit is still the one the draft was
  /// made on: against a newer one (another device, the AI) the keys say nothing true, and graphics mapped through them
  /// would land mirrored, so they're dropped and the reopened cut maps its graphics as read.
  public mutating func restoreFootageKeys(_ keys: [[Double]]?, sameSavedEdit: Bool) {
    guard let keys, sameSavedEdit else { return }
    footageKeys = keys
  }

  /// Reverse's bookkeeping for what rides along (each piece's FootageKey: [sign, shift]), which the edit doesn't save: a
  /// draft kept on the device keeps it beside the edit, so reopened it places the graphics where this session had them.
  public var footageKeys: [[Double]] {
    get { pieces.map { [$0.key.sign, $0.key.shift] } }
    set {
      for (i, k) in newValue.enumerated() where pieces.indices.contains(i) && k.count == 2 && k[0] != 0 && k[1].isFinite {
        pieces[i].key = FootageKey(sign: k[0] < 0 ? -1 : 1, shift: k[1])
      }
    }
  }

  /// Why piece i can't be reversed, nil when it can: a photo has no footage to turn round, and a video whose sound was
  /// extracted to the audio lane in step with it would leave that sound playing forwards under it (the lane plays
  /// forwards only, and a clip's own sound stays in step with its picture).
  public enum ReverseRefusal: Equatable, Sendable { case photo, soundOnLane }
  public func reverseRefusal(_ i: Int) -> ReverseRefusal? {
    guard pieces.indices.contains(i), !pieces[i].photo, pieces[i].b > pieces[i].a else { return .photo }
    return syncedTracks().values.contains { $0.contains(i) } ? .soundOnLane : nil
  }

  /// The footage moment showing at timeline time `t` in piece i (kept inside it), to the millisecond: where a brush
  /// stroke painted then belongs (Custom removal), through the piece's speed or curve.
  public func footageTime(_ i: Int, at t: Double) -> Double {
    guard pieces.indices.contains(i) else { return 0 }
    let p = pieces[i]
    return Self.round(p.source(at: min(max(0, t - starts[i]), p.length)))
  }

  /// Speed › Curve: one of SpeedCurve's presets along the piece (its footage stays the same, its length follows the
  /// curve), or nil (None) for normal speed. A photo has no speed.
  /// False (nothing changes) when it would leave the clip shorter than the shortest length.
  @discardableResult
  public mutating func setCurve(_ i: Int, _ kind: String?) -> Bool {
    setCurve(i, curve: kind.flatMap(SpeedCurve.preset))
  }

  /// Speed › Curve with any points (Custom, or a preset's points dragged): the curve along the piece in place of a speed
  /// or a velocity effect (whichever was picked last wins: Normal's speed, a preset, Custom or a velocity effect each
  /// replace the others); nil for normal speed. Never moves its footage in or out. False, and nothing changes, when it
  /// has no usable point or would leave the piece shorter than the shortest length. A photo has no speed.
  @discardableResult
  public mutating func setCurve(_ i: Int, curve: SpeedCurve?) -> Bool {
    let old = pieces; defer { soundsFollow(old) }
    guard pieces.indices.contains(i), !pieces[i].photo else { return false }
    var p = pieces[i]
    if let curve {
      guard curve.knots != nil else { return false }
      p.curve = curve
    } else {
      p.curve = nil
    }
    p.velocity = nil                            // a curve replaces a velocity effect
    p.speed = 1
    if curve != nil, p.length < Self.shortest - 1e-9, p.length < pieces[i].length { return false }
    pieces[i] = p
    return true
  }

  /// A change to piece i's speed (Normal's speed, a preset, Custom, a point dragged) worked out from `base`, the cut when
  /// the drag began or the Speed panel's undo step began, never from the update before: `f` runs on this cut (so
  /// it sees the piece's other speed settings as they are now, Change audio pitch included, and can refuse), and only
  /// piece i's speed settings it leaves are put on `base`, the texts, stickers, effects and sounds riding along following
  /// once. So a drag that comes back to where it started gives `base` exactly, and nothing a moment's shorter clip cut
  /// short or dropped stays cut. Nil when `f` refuses, or piece i isn't the same footage in both.
  public func retiming(_ i: Int, from base: TimelineCut, _ f: (inout TimelineCut) -> Bool) -> TimelineCut? {
    var scratch = self
    guard f(&scratch), scratch.pieces.indices.contains(i), base.pieces.indices.contains(i),
          base.pieces[i].clip == scratch.pieces[i].clip, base.pieces[i].a == scratch.pieces[i].a, base.pieces[i].b == scratch.pieces[i].b else { return nil }
    var next = base
    next.linkage = linkage
    next.setTiming(i, like: scratch.pieces[i])
    return next
  }

  /// Piece i's speed settings (speed, Change audio pitch, curve, velocity effect) set to `p`'s, what rides along
  /// following once.
  public mutating func setTiming(_ i: Int, like p: Piece) {
    let old = pieces; defer { soundsFollow(old) }
    guard pieces.indices.contains(i) else { return }
    pieces[i].speed = p.speed; pieces[i].changePitch = p.changePitch
    pieces[i].curve = p.curve; pieces[i].velocity = p.velocity; pieces[i].smooth = p.smooth
  }

  /// Speed › Velocity effects: a look on each of `v`'s beats and the speed changing round them (Velocity.curve, from
  /// the same beats and its Speed), in place of a speed or a curve; nil (None) for normal speed. Never moves the piece's
  /// footage in or out: only a trim or a split does. Its timing is made in one go from the effect asked for
  /// (velocityTiming); when that would leave it shorter than the shortest length:
  /// - a different Speed only: it takes the Speed nearest the one asked for (in Adjust's steps of 0.01, towards the one it
  ///   had) that keeps it at the shortest length or longer;
  /// - other beats (Beat frequency, Music source, Refresh on a very short cut clip): nothing changes, and it says false.
  /// A photo has no speed.
  @discardableResult
  public mutating func setVelocity(_ i: Int, _ v: VelocityEffect?) -> Bool {
    let old = pieces; defer { soundsFollow(old) }
    guard pieces.indices.contains(i), !pieces[i].photo else { return false }
    let was = pieces[i]
    guard var v else {
      pieces[i].velocity = nil; pieces[i].curve = nil; pieces[i].speed = 1
      return true
    }
    // only its look or intensity changed: its timing (and so its length and everything after it) stays exactly as it is
    if let w = was.velocity, v.sameTiming(w) {
      pieces[i].velocity = v; pieces[i].speed = 1
      return true
    }
    func timed(_ e: VelocityEffect) -> Piece { var p = was; p.velocity = e; Self.velocityTiming(&p); return p }
    var p = timed(v)
    if p.length < Self.shortest - 1e-9 {
      guard let w = was.velocity, w.usable == v.usable, w.firstIndex == v.firstIndex else { return false }
      // the nearest Speed (towards the one it had) that keeps it the shortest length or longer
      let from = v.speedSetting, to = w.speedSetting
      let steps = Int((abs(to - from) * 100).rounded(.up))
      var found: Piece?
      for k in 1...max(1, steps) {
        var e = v
        e.speed = ((from + (to - from) * min(1, Double(k) / Double(max(1, steps)))) * 100).rounded() / 100
        let q = timed(e)
        if q.length >= Self.shortest - 1e-9 { found = q; v = e; break }
      }
      guard let found else { return false }
      p = found
    }
    pieces[i] = p
    return true
  }

  /// Change audio pitch, in Speed › Normal: on, the piece's sound gets higher sped up and lower slowed down; off (the
  /// default) keeps its pitch. A photo has no sound.
  public mutating func setChangePitch(_ i: Int, _ on: Bool) {
    guard pieces.indices.contains(i), !pieces[i].photo else { return }
    pieces[i].changePitch = on
  }

  /// Sets the part of the frame the piece shows (whole pixels; nil for the centred crop) and how far its picture
  public mutating func setCrop(_ i: Int, _ r: EditDocument.Rect?, tilt: Double = 0) {
    guard pieces.indices.contains(i) else { return }
    pieces[i].crop = r.map { EditDocument.Rect(x: $0.x.rounded(), y: $0.y.rounded(), w: $0.w.rounded(), h: $0.h.rounded()) }
    pieces[i].tilt = (tilt * 10).rounded() / 10
    pieces[i].reframe = nil          // a crop set by hand is a fixed box: it takes the place of an Auto reframe
    pieces[i].ownCrop = nil          // and it's theirs as it is, in this shape
  }

  /// `was` is the crop the screen opened on (the box shown then) and `none` what no crop means for this piece (the
  /// centred crop of the frame's shape, or a photo whole), both in the clip's upright pixels; `output` the edit's frame.
  /// The size is kept only when the box changed (a tilt alone keeps the Transform), and not over Transform keyframes,
  /// which place it themselves.
  public mutating func setCropKeepingSize(_ i: Int, _ r: EditDocument.Rect?, tilt: Double = 0, was: CGRect?, none: CGRect, output: CGSize) {
    guard pieces.indices.contains(i) else { return }
    let p = pieces[i], oldBox = was ?? none, newBox = r?.cg ?? none
    setCrop(i, r, tilt: tilt)
    let moved = abs(oldBox.minX - newBox.minX) >= 1 || abs(oldBox.minY - newBox.minY) >= 1 || abs(oldBox.width - newBox.width) >= 1 || abs(oldBox.height - newBox.height) >= 1
    let keyed = p.keyframes.contains { $0.x != nil || $0.y != nil || $0.zoom != nil || $0.rotate != nil }
    // ✓ with the box as it was: the crop it had stays (the screen hands back its centred box as no crop, which would drop
    // a box chosen before and leave its kept size on whatever box the video's shape gives)
    // (the box shown when the screen opened, not the piece's stored crop: under an Auto reframe that's an old hand crop
    // nobody saw)
    if !moved, r == nil, let box = was { pieces[i].crop = EditDocument.Rect(x: box.minX.rounded(), y: box.minY.rounded(), w: box.width.rounded(), h: box.height.rounded()) }
    guard moved, !keyed else { return }
    // the box itself, not "no crop": no crop means the centred box of whatever shape the video has, so after a change of
    // Aspect ratio the kept size would go on a box nobody chose (a square kept at 56% turned into the whole clip at 56%)
    if pieces[i].crop == nil { pieces[i].crop = EditDocument.Rect(x: newBox.minX.rounded(), y: newBox.minY.rounded(), w: newBox.width.rounded(), h: newBox.height.rounded()) }
    pieces[i].transform = Framing.keptTransform(oldCrop: oldBox, oldTilt: p.tilt, old: p.transform, newCrop: pieces[i].crop?.cg ?? none, output: output)
  }

  /// Auto reframe on piece `i` (nil: off, its own crop back). A photo has none.
  public mutating func setReframe(_ i: Int, _ r: EditDocument.AutoReframe?) {
    guard pieces.indices.contains(i), !pieces[i].photo else { return }
    pieces[i].reframe = AutoReframe.tidy(r)
  }

  /// The effect on piece i (playing over any of it), nil for none.
  public func effect(on i: Int) -> EditDocument.CreatorEffect? {
    guard pieces.indices.contains(i) else { return nil }
    let from = starts[i], to = from + pieces[i].length
    return creatorEffects.first { $0.from < to - 0.001 && $0.to > from + 0.001 }
  }
  /// Puts `e` on piece i over its whole time, nil for none. Everything else playing over the piece comes off it, and stays
  /// on the clips either side if it runs on over them. False, with nothing changed, when that's more than a video can have.
  @discardableResult public mutating func setEffect(_ e: EditDocument.CreatorEffect?, on i: Int) -> Bool {
    guard pieces.indices.contains(i) else { return false }
    let start = starts[i], end = start + pieces[i].length, from = Self.round(start), to = Self.round(end)
    var result = creatorEffects.flatMap { x -> [EditDocument.CreatorEffect] in
      guard x.from < end - 0.001, x.to > start + 0.001 else { return [x] }
      var before = x
      before.to = from
      if x.from < from - 0.001 { before.keyframes = Self.splitEffectKeyframes(x, at: from).left }
      var after = x
      after.id = UUID().uuidString; after.from = to
      if x.to > to + 0.001 { after.keyframes = Self.splitEffectKeyframes(x, at: to).right }   // (on the same moments of the timeline)
      return [before, after].filter { $0.to - $0.from >= Self.shortest }
    }
    if var e {
      e.from = from; e.to = to
      result.append(e)
    }
    guard result.count + ownEffectsCount <= CreatorEffects.limit else { return false }
    creatorEffects = result
    return true
  }
  /// Whether what the preview got ready for `old`'s effects still holds: the same effects, over the same pictures. (The
  /// sound, and the words and stickers on top, don't come into it, and getting ready can mean tracking faces through a clip.)
  public func effectsStillReady(after old: TimelineCut) -> Bool {
    let drawn = drawnEffects
    guard drawn == old.drawnEffects else { return false }
    func pictures(_ pieces: [Piece]) -> [Piece] { pieces.map { var p = $0; p.gainDb = nil; p.beatMarks = nil; return p } }   // (beat marks aren't seen)
    return drawn.isEmpty || pictures(pieces) == pictures(old.pieces)
  }
  /// The effect with e's id changed as it is now (its settings, when it plays). An overlay's or a clip's own effect keeps
  /// to its owner's time.
  public mutating func updateEffect(_ e: EditDocument.CreatorEffect) {
    if let j = clipOverlays.firstIndex(where: { $0.ownEffect?.id == e.id }) { var own = e; own.attached = true; clipOverlays[j].ownEffect = own; return }
    // (a clip's own: on the main video, over the clip)
    if let i = pieceOwning(effect: e.id) { var own = e; own.attached = true; own.object = nil; pieces[i].ownEffect = own; return }
    guard let k = creatorEffects.firstIndex(where: { $0.id == e.id }) else { return }
    creatorEffects[k] = e
  }

  /// Animations: its In (`enter`) or Out, nil for none; or its Combo, which takes their place.
  public mutating func setMotion(_ i: Int, enter e: EditDocument.ClipMotion?? = nil, exit x: EditDocument.ClipMotion?? = nil, combo k: String?? = nil) {
    guard pieces.indices.contains(i) else { return }
    if let e { pieces[i].enter = e; if e != nil { pieces[i].combo = nil } }
    if let x { pieces[i].exit = x; if x != nil { pieces[i].combo = nil } }
    if let k { pieces[i].combo = k; if k != nil { pieces[i].enter = nil; pieces[i].exit = nil } }
  }
  /// Chroma key: what colour's taken out, nil for none.
  public mutating func setChroma(_ i: Int, _ c: EditDocument.Chroma?) {
    guard pieces.indices.contains(i) else { return }
    pieces[i].chroma = c
  }
  /// Background: what shows round the piece, nil for the edit's own colour.
  public mutating func setGround(_ i: Int, _ g: EditDocument.ClipBackground?) {
    guard pieces.indices.contains(i) else { return }
    pieces[i].ground = g
    if g?.image != pieces[i].changeBG?.image { pieces[i].changeBG = nil }   // Change BG's picture replaced: nothing to take back
  }

  /// Background's Apply to all: every clip on the main track gets piece `i`'s Background (none too). A photo whose
  /// Change BG picture is replaced loses its way back (setGround), as one changed by hand does.
  public mutating func applyGroundToAll(from i: Int) {
    guard pieces.indices.contains(i) else { return }
    let g = pieces[i].ground
    for j in pieces.indices where j != i { setGround(j, g) }
  }

  /// The see-through ground a Change BG cut-out sits on, so the piece's own Background (the made picture) shows round it.
  public static let clearGround = "#00000000"

  /// Change BG on photo (or video clip) `i`: `image` (a photo in the video's media) becomes what's round it, covering the frame; the photo
  /// is cut out over it (its Remove BG kept, Only people and the brush too, on a clear ground) and placed at `x`, `y`
  /// (the edit's pixels) and `zoom`. What was there before the first one is kept, so `removeChangeBG` brings it back.
  @discardableResult
  public mutating func changeBackground(_ i: Int, image: String, x: Double, y: Double, zoom: Double) -> Bool {
    guard pieces.indices.contains(i) else { return false }   // a photo, or a video clip (Remove BG's Change BG, each frame cut out)
    var p = pieces[i]
    let on = p.changeBG.flatMap { p.ground?.image == $0.image ? $0 : nil }
    var record = on ?? EditDocument.ChangeBG(image: image, ground: p.ground, background: p.background, transform: p.transform, pushIn: p.pushIn)
    record.image = image
    p.changeBG = record
    p.ground = EditDocument.ClipBackground(image: image)
    var look = p.background.flatMap { $0.off == true ? nil : $0 } ?? EditDocument.ClipBackground()
    look.background = Self.clearGround; look.pattern = nil; look.patternColor = nil; look.image = nil
    p.background = look
    var t = p.transform ?? EditDocument.PieceTransform()
    let r = { (v: Double) in (v * 100).rounded() / 100 }
    t.x = abs(x) < 0.005 ? nil : r(x); t.y = abs(y) < 0.005 ? nil : r(y); t.zoom = abs(zoom - 1) < 0.0005 ? nil : (zoom * 1000).rounded() / 1000
    p.transform = t.isEmpty ? nil : t
    p.pushIn = 0                                       // placed by hand on its new picture: it holds still
    pieces[i] = p
    return true
  }

  /// Where Change BG's picture goes when it's made: the piece showing the footage it was opened on (`span`, that piece's
  /// in and out: pieces move while Generate runs, and a split clip has several pieces of one footage), the `nth` of
  /// several that do (a duplicate goes after what it copies, so the one it was opened on keeps its place among them;
  /// `changeBGNth` when it's opened); else, trimmed where it was, the piece still at its place if it shows some of that
  /// footage; else the nearest showing all of it; else, trimmed or split and moved, the one showing most of
  /// that footage; else the piece it was opened on if it still shows `clip`, else the selected one if it does, else the
  /// first that does (a photo first).
  public func changeBGTarget(clip: String, piece: Int?, span: (a: Double, b: Double)? = nil, nth: Int = 0, selected: Int? = nil) -> Int? {
    let shows = { (i: Int?) in i.flatMap { pieces.indices.contains($0) && pieces[$0].clip == clip ? $0 : nil } }
    if let span {
      let near = { (i: Int) in abs(i - (piece ?? i)) }
      let same = pieces.indices.filter { pieces[$0].clip == clip && abs(pieces[$0].a - span.a) < 1e-6 && abs(pieces[$0].b - span.b) < 1e-6 }
      if same.indices.contains(nth) { return same[nth] }
      // (how much of the footage each piece of the clip still shows)
      let overlap = { (i: Int) in max(0, min(pieces[i].b, span.b) - max(pieces[i].a, span.a)) }
      // trimmed where it was (a duplicate's twin untouched beside it): the piece still at its place, showing some of it
      if let p = piece, pieces.indices.contains(p), pieces[p].clip == clip, overlap(p) > 1e-6 { return p }
      if let best = same.min(by: { near($0) < near($1) }) { return best }
      let sharing = pieces.indices.filter { pieces[$0].clip == clip && overlap($0) > 1e-6 }
      if let best = sharing.max(by: { overlap($0) != overlap($1) ? overlap($0) < overlap($1) : near($0) > near($1) }) { return best }
    }
    return shows(piece) ?? shows(selected) ?? pieces.firstIndex { $0.photo && $0.clip == clip } ?? pieces.firstIndex { $0.clip == clip }
  }

  /// Whether photo `i` shows a Change BG picture now (its ground is still the one made).
  /// Which of the pieces showing the same footage as piece `i` it is (0: the first), for changeBGTarget.
  public func changeBGNth(_ i: Int) -> Int {
    guard pieces.indices.contains(i) else { return 0 }
    let p = pieces[i]
    return pieces[..<i].filter { $0.clip == p.clip && abs($0.a - p.a) < 1e-6 && abs($0.b - p.b) < 1e-6 }.count
  }

  public func hasChangeBG(_ i: Int) -> Bool {
    guard pieces.indices.contains(i), let c = pieces[i].changeBG else { return false }
    return pieces[i].ground?.image == c.image
  }

  /// Change BG taken away from piece `i`: what was round it, its Remove BG, its Transform and its push-in as they were before.
  @discardableResult
  public mutating func removeChangeBG(_ i: Int) -> Bool {
    guard hasChangeBG(i), let c = pieces[i].changeBG else { return false }
    pieces[i].ground = c.ground; pieces[i].background = c.background; pieces[i].transform = c.transform; pieces[i].pushIn = c.pushIn
    pieces[i].changeBG = nil
    return true
  }
  /// Opacity, 0…1; nil when it's all there.
  public mutating func setOpacity(_ i: Int, _ a: Double) {
    guard pieces.indices.contains(i) else { return }
    pieces[i].opacity = a >= 0.995 ? nil : (a * 100).rounded() / 100
  }

  /// Motion blur: Blur, Blend, Direction, Times and Angle (tidied: whole steps, in range, nil when all are at their defaults).
  public mutating func setMotionBlur(_ i: Int, _ m: EditDocument.MotionBlur?) {
    guard pieces.indices.contains(i) else { return }
    pieces[i].motionBlur = MotionBlurs.tidy(m)
  }

  /// Mask: the shape it shows through, nil for none (tidied: rounded, in range, nothing at its default).
  public mutating func setMask(_ i: Int, _ m: EditDocument.ShapeMask?) {
    guard pieces.indices.contains(i) else { return }
    pieces[i].mask = ShapeMasks.tidy(m)
  }

  /// The piece's Transform changed (it's nil again when nothing's left set).
  public mutating func setTransform(_ i: Int, _ f: (inout EditDocument.PieceTransform) -> Void) {
    guard pieces.indices.contains(i) else { return }
    var t = pieces[i].transform ?? EditDocument.PieceTransform()
    f(&t)
    pieces[i].transform = t.isEmpty ? nil : t
  }

  /// One of the piece's Adjust fields (nil: unset).
  public mutating func setAdjust(_ i: Int, _ key: String, _ v: Double?) {
    guard pieces.indices.contains(i), Adjust.keys.contains(key) else { return }
    pieces[i].adjust[key] = v.map { ($0 * 1000).rounded() / 1000 }
  }

  /// One name in one of the piece's Adjust screens (HSL's "red", Graphs' "luma"…): nil, or nothing but the resting
  /// numbers, unsets it.
  public mutating func setMap(_ i: Int, _ key: String, _ name: String, _ v: [Double]?, resting: [Double] = []) {
    guard pieces.indices.contains(i), Adjust.mapKeys.contains(key) else { return }
    pieces[i].maps[key] = Adjust.setting(pieces[i].maps[key], key, name, v, resting: resting)
  }

  /// The piece's Video quality (nil, or nothing on: none).
  public mutating func setQuality(_ i: Int, _ q: EditDocument.Quality?) {
    guard pieces.indices.contains(i) else { return }
    pieces[i].quality = q.flatMap { $0.isEmpty ? nil : $0 }
  }

  /// The piece's Remove BG (nil: none).
  public mutating func setBackground(_ i: Int, _ look: EditDocument.ClipBackground?) {
    guard pieces.indices.contains(i) else { return }
    pieces[i].background = look
  }

  /// The piece's filter (nil: none) and its strength, the whole clip's (its keyframes' strengths go:
  /// TimelineCutKeyframes.swift sets one at the playhead).
  /// `builtIn`: ours although a person's own look has the name (written only then).
  public mutating func setFilter(_ i: Int, _ name: String?, amount: Double = 1, builtIn: Bool = false) {
    guard pieces.indices.contains(i) else { return }
    pieces[i].filter = name
    pieces[i].filterBuiltin = name != nil && builtIn
    pieces[i].filterAmount = name == nil ? 1 : (min(1, max(0, amount)) * 100).rounded() / 100
    for k in pieces[i].keyframes.indices { pieces[i].keyframes[k].filterAmount = nil }
  }

  /// All of the piece's Adjust fields at once (Reset: none; Apply to all: another piece's).
  public mutating func setAdjust(_ i: Int, all values: [String: Double], maps: [String: [String: [Double]]] = [:]) {
    guard pieces.indices.contains(i) else { return }
    pieces[i].adjust = values
    pieces[i].maps = maps
  }

  /// The edit with this cut: new pieces (each keeping the crop, grade and other settings of the piece it came from)
  /// and the timeline items moved with the footage, and its audio tracks. The original as it was when nothing changed.
  public func apply(to edit: [String: Any]) -> [String: Any] { apply(to: edit, before: nil) }

  /// The same, with `edit`'s own cut already made (`made`: `TimelineCut(edit: edit, photos:, sourceLength:)` with this
  /// cut's photos and source lengths), which is most of the time apply takes. One made with other photos or source
  /// lengths isn't used: it's made again here, as without it.
  public func apply(to edit: [String: Any], before made: TimelineCut?) -> [String: Any] {
    let old = (edit["pieces"] as? [[String: Any]]) ?? []
    let before = made.flatMap { $0.photos == photos && $0.sourceLength == sourceLength ? $0 : nil }
      ?? TimelineCut(edit: edit, photos: photos, sourceLength: sourceLength)
    var out = edit
    let piecesMoved = before.pieces != pieces && Self.ownless(before.pieces) != Self.ownless(pieces)
    // the text lane's blocks come out before the rest move with the footage, and go back where they now sit
    let oldTexts = (edit["texts"] as? [[String: Any]]) ?? []
    let readTexts = Set(before.texts.compactMap(\.origin))
    let textsChanged = (before.texts != texts || piecesMoved) && (!readTexts.isEmpty || !texts.isEmpty)
    if textsChanged { out["texts"] = oldTexts.enumerated().filter { !readTexts.contains($0.offset) }.map(\.element) }
    if piecesMoved { writePieces(&out, old: old, before: before) }
    // generated (`auto`) transitions and effects the person changed, removed or took over (TimelineCutStyleItems.swift):
    // a changed effect is theirs, and the rest are remembered in the edit (`styleRemoved`)
    let style = styleItemsTaken(before: before)
    if !style.removed.isEmpty { out["styleRemoved"] = ((out["styleRemoved"] as? [Any]) ?? []) + (style.removed as [Any]) }
    // (writePieces moved them as they were: if they've been changed since, what's written is where they are now)
    let lifted = Self.liftedEffects(in: edit, own: Self.effects(in: edit), duration: before.duration)
    let names = Set(clipOverlays.compactMap(\.id))
    // (and each clip's own effect, written first as an effect on the main video over it, and each overlay's, as an effect
    // on it alone)
    let own = ownEffectsSaved
    let effectsKept = (own.filter { $0.object == nil } + creatorEffects.filter { e in e.overlayID.map(names.contains) ?? true } + own.filter { $0.object != nil })
      .map { e in var e = e; if style.cleared.contains(e.id) { e.auto = nil }; return e }
    if !lifted.isEmpty {
      // the AI's timed effects opened as blocks: written as blocks, where they are on the lane, and out of `effects`
      // (those left there moved with the footage as they always were)
      let gone = Set(lifted.map(\.at))
      var kept: [String: Any] = ["effects": ((edit["effects"] as? [Any]) ?? []).enumerated().filter { !gone.contains($0.offset) }.map(\.element)]
      if piecesMoved { Self.remapTimes(&kept, old: before.pieces, new: pieces) }
      out["effects"] = (kept["effects"] as? [Any]).flatMap { $0.isEmpty ? nil : $0 }
      out["creatorEffects"] = effectsKept.isEmpty ? nil : (try? JSONEncoder().encode(effectsKept)).flatMap { try? JSONSerialization.jsonObject(with: $0) }
    } else if Self.effects(in: out) != effectsKept {
      out["creatorEffects"] = effectsKept.isEmpty ? nil : (try? JSONEncoder().encode(effectsKept)).flatMap { try? JSONSerialization.jsonObject(with: $0) }
    }
    if Self.filterBlocks(in: out) != filterBlocks {
      out["filterBlocks"] = filterBlocks.isEmpty ? nil : (try? JSONEncoder().encode(filterBlocks)).flatMap { try? JSONSerialization.jsonObject(with: $0) }
    }
    // (a style's title the person changed is theirs: its `auto` comes off, as a changed effect's does)
    let graphicsKept = graphicClips.map { g in var g = g; if style.cleared.contains(g.id) { g.auto = nil }; return g }
    if Self.graphicClips(in: out) != graphicsKept {
      out["graphicClips"] = graphicsKept.isEmpty ? nil : (try? JSONEncoder().encode(graphicsKept)).flatMap { try? JSONSerialization.jsonObject(with: $0) }
    }
    if textsChanged {
      out["texts"] = ((out["texts"] as? [[String: Any]]) ?? []) + texts.map { t -> [String: Any] in
        var d = t.origin.flatMap { oldTexts.indices.contains($0) ? oldTexts[$0] : nil } ?? [:]
        d["lines"] = t.lines; d["size"] = t.size; d["top"] = Self.round(t.top); d["from"] = Self.round(t.from); d["to"] = Self.round(t.to)
        d["font"] = t.font; d["color"] = t.color; d["style"] = t.style; d["align"] = t.align; d["edge"] = t.edge
        d["x"] = t.x; d["rotate"] = t.rotate
        d["enter"] = Self.motionJSON(t.enter); d["exit"] = Self.motionJSON(t.exit); d["loop"] = Self.motionJSON(t.loop)
        d["lasting"] = t.lasting; d["delay"] = t.delay; d["look"] = t.look.flatMap(Self.lookJSON); d["opacity"] = t.opacity; d["template"] = t.template; d["bubble"] = t.bubble; d["bubbleFlip"] = t.bubbleFlip
        d["speech"] = t.speech; d["voice"] = t.voice; d["spoken"] = t.spoken
        d["typography"] = Self.typographyJSON(t.typography)
        d["layer"] = t.layer
        d["caption"] = t.caption
        d["voiceover"] = t.voiceover
        d["wrapSize"] = t.wrapSize
        d["blend"] = t.blend
        d["keyframes"] = t.keyframes.isEmpty ? nil : Self.encode(t.keyframes)
        return d
      }
    }
    if before.overlays != overlays || piecesMoved {
      let old = (edit["overlays"] as? [[String: Any]]) ?? []
      out["overlays"] = overlays.map { o -> [String: Any] in
        var d = o.origin.flatMap { old.indices.contains($0) ? old[$0] : nil } ?? [:]
        d["image"] = o.image; d["x"] = o.x; d["y"] = o.y; d["size"] = o.size; d["from"] = Self.round(o.from); d["to"] = Self.round(o.to)
        d["rotate"] = o.rotate; d["flipX"] = o.flipX; d["flipY"] = o.flipY; d["opacity"] = o.opacity; d["cutout"] = o.cutout
        d["aspect"] = o.aspect
        d["layer"] = o.layer
        d["shape"] = Self.stickerShapeJSON(o.shape)
        d["keyframes"] = o.keyframes.isEmpty ? nil : Self.encode(o.keyframes)
        d["enter"] = Self.motionJSON(o.enter); d["exit"] = Self.motionJSON(o.exit); d["loop"] = Self.motionJSON(o.loop)
        d["strokes"] = o.strokes?.map { s -> [String: Any] in
          var m: [String: Any] = ["brush": s.brush, "size": s.size, "seed": s.seed, "points": s.points]
          m["color"] = s.color; m["opacity"] = s.opacity; m["hardness"] = s.hardness
          return m
        }
        return d
      }
      if overlays.isEmpty { out["overlays"] = nil }
    }
    let laneWritten = before.clipOverlays != clipOverlays || piecesMoved
    if laneWritten {
      let old = (edit["clipOverlays"] as? [[String: Any]]) ?? []
      out["clipOverlays"] = clipOverlays.map { o -> [String: Any] in
        var d = o.origin.flatMap { old.indices.contains($0) ? old[$0] : nil } ?? [:]
        d["clip"] = o.clip; d["in"] = o.timed ? Self.micro(o.a) : Self.footage(o.a, o.speed); d["out"] = o.timed ? Self.micro(o.b) : Self.footage(o.b, o.speed); d["from"] = Self.round(o.from)
        d["x"] = o.x; d["y"] = o.y; d["size"] = o.size
        d["rotate"] = o.rotate; d["flipX"] = o.flipX; d["opacity"] = o.opacity; d["gainDb"] = o.gainDb; d["blend"] = o.blend
        d["preMuteGainDb"] = o.photo ? nil : o.preMuteGainDb.flatMap { $0.isFinite ? $0 : nil }
        // its other tools, as a piece's are written: Adjust's fields and the filter into its grade, whose other fields stay
        d["speed"] = o.speed == 1 ? nil : o.speed
        // a curve, and its average speed in `speed` (so whatever doesn't know curves still has the right length), as a piece's
        d["curve"] = o.photo ? nil : Self.encode(o.curve)
        d["velocity"] = o.photo ? nil : Self.encode(o.velocity)
        d["smooth"] = o.photo ? nil : o.smooth?.rawValue
        if o.timed, o.length > 0 { d["speed"] = o.curve == nil ? nil : (o.b - o.a) / o.length }
        d["enter"] = Self.encode(o.enter); d["exit"] = Self.encode(o.exit)
        d["combo"] = o.combo
        let grade = o.gradeFields
        d["grade"] = grade.isEmpty ? nil : grade
        d["crop"] = Self.encode(o.crop); d["mask"] = Self.encode(o.mask)
        d["background"] = Self.encode(o.background)
        d["quality"] = Self.encode(o.quality)
        d["tilt"] = o.tilt == 0 ? nil : o.tilt
        d["changePitch"] = o.changePitch ? true : nil
        d["voiceFilter"] = o.voiceFilter
        d["motionBlur"] = Self.encode(MotionBlurs.tidy(o.motionBlur))
        d["beatMarks"] = o.photo ? nil : Self.encode(BeatMarks.tidy(o.beatMarks))
        d["reframe"] = o.reframed ? Self.encode(AutoReframe.tidy(o.reframe)) : nil
        d["reverse"] = o.reversed && !o.photo ? true : nil
        d["id"] = savedID(o)
        d["chroma"] = Self.encode(o.chroma)
        d["keyframes"] = o.keyframes.isEmpty ? nil : Self.encode(o.keyframes)
        d["layer"] = o.layer
        d["frozen"] = Self.encode(o.frozen)
        d["disabled"] = o.disabled ? true : nil
        d["channelMode"] = o.channelMode?.rawValue
        d["normalizeDb"] = o.photo ? nil : o.normalizeDb
        d["slot"] = o.slot
        d["border"] = Self.encode(o.border)
        d["shadow"] = o.shadow ? true : nil
        d["backing"] = Self.encode(o.backing)
        d["glass"] = o.glass ? true : nil
        d["innerZoom"] = o.innerZoom
        d["trail"] = o.trail
        d["sticker"] = o.sticker ? true : nil
        d["under"] = o.under
        Self.styleKeysKept(&d, was: o.origin.flatMap { old.indices.contains($0) ? old[$0] : nil },
                           changed: o.origin.map { i in !before.clipOverlays.contains { var b = $0; b.from = o.from; return b.origin == i && b == o } } ?? true)
        return d
      }
      savedOverlayTransitions(&out)                     // (OverlayTransitions.swift: where its join is still there)
      if clipOverlays.isEmpty { out["clipOverlays"] = nil }
    }
    // After the footage's items have moved with it: the lane's sounds already sit where their moments went. Remove voice
    // is saved only for videos the edit still plays; the cut keeps the rest, so undoing the delete brings it back
    let playedRemoved = removeVoice.filter { clip in pieces.contains { $0.clip == clip && !$0.photo } || tracks.contains { $0.clip == clip }
      || clipOverlays.contains { $0.clip == clip && !$0.photo } }
    // Only the sounds' beat marks changed (Beats on a sound: nothing heard): each goes onto its track as the edit has it,
    // and the rest of the audio is left as it was written (an edit written by the AI holds its tracks another way: no
    // `to`, one `fadeMs`), so a save of marks alone never makes the render kept for the edit out of date
    let unmarked = { (ts: [Track]) in ts.map { t -> Track in var t = t; t.beatMarks = nil; return t } }
    // the lane's sound effects where the footage took the edit's (remapTimes) somewhere else, or away: Overlay on a clip
    // keeps one that sat on the lifted clip where it was, which no footage holds any more
    let laneSounds = tracks.compactMap { t in t.sound.map { ($0, Self.round(t.at)) } }
    let savedSounds = (((out["audio"] as? [String: Any])?["sounds"] as? [[String: Any]]) ?? []).compactMap { d -> (String, Double)? in
      guard let name = d["sound"] as? String, SoundLibrary.timing[name] != nil, let at = Self.num(d["at"]) else { return nil }
      return (name, Self.round(at))
    }
    let soundsMoved = piecesMoved && !laneSounds.elementsEqual(savedSounds) { $0.0 == $1.0 && abs($0.1 - $1.1) < 0.0015 }
    if !soundsMoved, before.tracks != tracks, unmarked(before.tracks) == unmarked(tracks), before.muteClips == muteClips, before.voiceEnhance == voiceEnhance,
       before.removeVoice == playedRemoved, var audio = out["audio"] as? [String: Any], var list = audio["tracks"] as? [[String: Any]],
       tracks.allSatisfy({ $0.beatMarks == nil || ($0.sound == nil && $0.origin.map(list.indices.contains) == true) }) {
      for t in tracks where t.sound == nil {
        guard let o = t.origin, list.indices.contains(o) else { continue }
        list[o]["beatMarks"] = Self.encode(BeatMarks.tidy(t.beatMarks))
      }
      audio["tracks"] = list
      out["audio"] = audio
    } else if soundsMoved || before.tracks != tracks || before.muteClips != muteClips || before.voiceEnhance != voiceEnhance || before.removeVoice != playedRemoved {
      var audio = (out["audio"] as? [String: Any]) ?? [:]
      let oldTracks = ((edit["audio"] as? [String: Any])?["tracks"] as? [[String: Any]]) ?? []
      let oldSounds = ((edit["audio"] as? [String: Any])?["sounds"] as? [[String: Any]]) ?? []
      audio["tracks"] = tracks.filter { $0.sound == nil }.map { t -> [String: Any] in
        var d = t.origin.flatMap { oldTracks.indices.contains($0) ? oldTracks[$0] : nil } ?? [:]
        d["clip"] = t.clip; d["srcIn"] = t.srcIn; d["from"] = t.from; d["to"] = t.to; d["gainDb"] = t.gainDb
        d["fadeInMs"] = t.fadeInMs; d["fadeOutMs"] = t.fadeOutMs
        d["title"] = t.title
        d["filter"] = t.filter
        d["voiceOf"] = t.voiceOf
        d["beatMarks"] = Self.encode(BeatMarks.tidy(t.beatMarks))
        d["speed"] = t.speed != 1 ? t.speed : nil
        d["changePitch"] = t.changePitch ? true : nil
        d["disabled"] = t.disabled ? true : nil
        d["channelMode"] = t.channelMode?.rawValue
        d["normalizeDb"] = t.normalizeDb
        d["keyframes"] = t.keyframes.isEmpty ? nil : Self.encode(t.keyframes)
        d["preMute"] = Self.encode(Track.MuteSnapshot.tidy(t.preMute))
        return d
      }
      audio["sounds"] = tracks.compactMap { t -> [String: Any]? in
        guard let name = t.sound, let full = SoundLibrary.timing[name]?.length else { return nil }
        var d = t.origin.flatMap { oldSounds.indices.contains($0) ? oldSounds[$0] : nil } ?? [:]
        let short = t.length < full - t.srcIn - 0.0005
        d["sound"] = name; d["at"] = Self.round(t.at); d["gainDb"] = t.gainDb
        d["srcIn"] = t.srcIn > 0.0005 ? Self.round(t.srcIn) : nil
        d["dur"] = short ? Self.round(t.length) : nil
        // a cut with no fade written says so (the render's default for one cut short is a 40 ms fade)
        d["fadeMs"] = t.fadeOutMs > 0 ? t.fadeOutMs : short ? 0.0 : nil
        d["fadeInMs"] = t.fadeInMs > 0 ? t.fadeInMs : nil
        d["preMute"] = Self.encode(Track.MuteSnapshot.tidy(t.preMute))
        return d
      }
      audio["muteClips"] = muteClips ? true : nil
      audio["voiceEnhance"] = voiceEnhance.isEmpty ? nil : voiceEnhance
      audio["removeVoice"] = playedRemoved.isEmpty ? nil : playedRemoved.sorted()
      out["audio"] = audio
    }
    if before.captionEdits != captionEdits { out["captions"] = captionEdits.write(edit["captions"] as? [String: Any]) }
    // (also back in the shape it began in with type another size: a path of both rules, which the blocks follow too)
    if shapeSet && (before.shape != shape || shapeType != 1) { Self.reshape(&out, from: before.shape, to: shape, rule: shapeRule, type: shapeType) }
    // (the lane as it was written, its transitions given the overlays they come from: OverlayTransitions.swift)
    if !laneWritten { namedOverlayJoins(&out, unless: edit) }
    return out
  }

  private func writePieces(_ out: inout [String: Any], old: [[String: Any]], before: TimelineCut) {
    // the hand-set transitions at the cuts come out before the rest move with the footage, and go back on their cuts
    let oldTransitions = (out["transitions"] as? [[String: Any]]) ?? []
    let read = Set(before.pieces.compactMap(\.transitionOrigin))
    if !read.isEmpty { out["transitions"] = oldTransitions.enumerated().filter { !read.contains($0.offset) }.map(\.element) }
    defer {
      let s = starts
      let set = pieces.indices.dropFirst().compactMap { i -> [String: Any]? in
        guard let t = pieces[i].transition else { return nil }
        var d = pieces[i].transitionOrigin.flatMap { oldTransitions.indices.contains($0) ? oldTransitions[$0] : nil } ?? [:]
        d["at"] = Self.round(s[i]); d["kind"] = t.kind; d["dur"] = t.dur; d["auto"] = t.auto ? true : nil
        return d
      }
      if !set.isEmpty || !read.isEmpty { out["transitions"] = ((out["transitions"] as? [[String: Any]]) ?? []) + set }
    }
    out["pieces"] = pieces.map { p -> [String: Any] in
      var d = p.origin.flatMap { old.indices.contains($0) ? old[$0] : nil } ?? [:]
      if p.origin == nil, let o = p.lookOrigin, old.indices.contains(o) { d["grade"] = old[o]["grade"] }   // (its known fields set below)
      else if p.origin == nil, p.lookOrigin == nil, let r = p.gradeRest {             // (put back from the overlay lane)
        d["grade"] = try? JSONSerialization.jsonObject(with: Data(r.utf8))
      }
      d["clip"] = p.clip; d["in"] = p.a; d["out"] = p.b
      if let g = p.gainDb { d["gainDb"] = g } else { d["gainDb"] = nil }
      d["speed"] = p.speed == 1 ? nil : p.speed
      d["changePitch"] = p.changePitch ? true : nil
      d["voiceFilter"] = p.photo ? nil : p.voiceFilter
      // a curve, and its average speed in `speed` (so whatever doesn't know curves still has the right length)
      d["curve"] = Self.encode(p.curve)
      if p.curve != nil { d["speed"] = (p.b - p.a) / p.length }
      d["velocity"] = Self.encode(p.velocity)
      d["smooth"] = p.smooth?.rawValue
      d["crop"] = p.crop.map { ["x": $0.x, "y": $0.y, "w": $0.w, "h": $0.h] }
      d["tilt"] = p.tilt == 0 ? nil : p.tilt
      d["quality"] = Self.encode(p.quality)
      d["background"] = Self.encode(p.background)
      d["pushIn"] = p.pushIn
      d["transform"] = Self.encode(p.transform)
      d["ground"] = Self.encode(p.ground)
      d["opacity"] = p.opacity
      d["chroma"] = Self.encode(p.chroma)
      d["enter"] = Self.encode(p.enter)
      d["exit"] = Self.encode(p.exit)
      d["combo"] = p.combo
      d["changeBG"] = Self.encode(p.changeBG)
      d["mask"] = Self.encode(p.mask)
      d["frozen"] = Self.encode(p.frozen)
      d["beatMarks"] = p.photo ? nil : Self.encode(BeatMarks.tidy(p.beatMarks))
      d["motionBlur"] = Self.encode(MotionBlurs.tidy(p.motionBlur))
      d["keyframes"] = p.keyframes.isEmpty ? nil : Self.encode(p.keyframes)
      d["disabled"] = p.disabled ? true : nil
      d["channelMode"] = p.channelMode?.rawValue
      d["normalizeDb"] = p.photo ? nil : p.normalizeDb
      d["slot"] = p.slot
      d["reframe"] = p.photo ? nil : Self.encode(AutoReframe.tidy(p.reframe))
      d["ownCrop"] = p.crop == nil ? nil : Self.encode(p.ownCrop)
      d["reverse"] = p.reversed && !p.photo ? true : nil
      var grade = ((d["grade"] as? [String: Any]) ?? [:]).filter { !Adjust.allKeys.contains($0.key) }
      for (k, v) in p.adjust { grade[k] = v }
      for (k, v) in p.maps { grade[k] = v }
      if let f = p.filter { grade["filter"] = f; if p.filterAmount != 1 { grade["filterAmount"] = p.filterAmount }; if p.filterBuiltin { grade["filterBuiltin"] = true } }
      d["grade"] = grade.isEmpty ? nil : grade
      return d
    }
    Self.remapTimes(&out, old: before.pieces, new: pieces)
  }

  /// The lane's sounds kept on their moments of the footage after the pieces changed from `old` (as remapTimes moves
  /// the edit's): one whose moment was cut out goes.
  /// `soundsOnly`: only the lane's sound effects (Freeze moves the rest itself). `given`: where each moment goes, in
  /// place of its footage's new place (Overlay on a clip keeps what's on the lifted clip where it was).
  public mutating func soundsFollow(_ old: [Piece], soundsOnly: Bool = false, map given: ((Double) -> Double?)? = nil) {
    guard linkage, pieces != old else { return }
    let map = given ?? Self.timeMap(old: old, new: pieces), end = duration
    if !soundsOnly {
      // an effect stays on its moment of the footage; one whose start was cut out goes, one that now runs past the end is
      // shortened (and goes if that leaves too little: a short one that's all still there, as a split can make, stays)
      creatorEffects = creatorEffects.compactMap { e in
        guard let f = map(e.from) else { return nil }
        var m = e
        m.from = f; m.to = Self.round(min(end, f + (e.to - e.from)))
        let left = Self.round(m.to - m.from)
        return left > 0 && left >= min(Self.shortest, Self.round(e.to - e.from)) ? m : nil
      }
      filterBlocksFollow(map, end: end)               // a filter block the same way
      graphicClipsFollow(map, end: end)               // and a graphic clip the same way
      // The text too: one whose start was cut out goes, one that now runs past the end is shortened (a caption made from
      // a script or a file stays at its time, as its voice-over on the audio lane does: so the captions stay end to end
      // and with what's said, running on past the end if the clips get shorter)
      let textsOldEnd = old.reduce(0) { $0 + $1.length }
      texts = texts.compactMap { t in
        if t.lasting == true, end >= Self.shortest { var m = t; m.from = 0; m.to = end; return m }    // the whole video, whatever changed
        if t.caption == true { return t }
        if t.from >= textsOldEnd - 1e-6 { return t }           // (one starting on the clips' end too, as an overlay clip)
        guard let f = map(t.from) else { return nil }
        var m = t
        m.from = f; m.to = Self.round(f + t.length)
        return m.to - m.from >= min(Self.shortest, t.length) - 1e-6 ? m : nil      // (a 0.1 s text, or one as short as a frame, kept whatever the floating point)
      }
      overlays = overlays.compactMap { t in
        guard let f = map(t.from) else { return nil }
        var m = t
        m.from = f; m.to = Self.round(min(end, f + t.length))
        return m.to - m.from >= min(Self.shortest, t.length) - 1e-6 ? m : nil      // (one as short as a frame kept at its length)
      }
      // a clip overlay too, keeping its length: one that now runs past the main track's end makes the video longer
      let oldEnd = old.reduce(0) { $0 + $1.length }
      clipOverlays = clipOverlays.compactMap { t in
        if t.from >= oldEnd - 0.0005 { return t }
        guard let f = map(t.from) else { return nil }
        var m = t
        m.from = f
        return m
      }
      shortOnesOnFrames()
    }
    guard tracks.contains(where: { $0.sound != nil }) else { return }
    let sound = Self.soundMap(old: old, map: map)
    tracks = tracks.compactMap { t in
      guard t.sound != nil else { return t }
      guard let at = sound(t.at) else { return nil }
      var m = t
      m.from = Self.round(at - t.peak + t.srcIn); m.to = Self.round(m.from + t.length)
      return m
    }
  }

  // MARK: the audio lane

  /// The track under timeline time t (in `row`, or any), the last one added first, nil for none. A sound effect counts
  /// as at least `soundLength` long (the lane draws one wide enough to click).
  public func track(at t: Double, row: Int? = nil, soundLength: Double = 0) -> Int? {
    let rows = row == nil ? [] : trackRows
    return tracks.indices.last { j in
      let tr = tracks[j], end = tr.sound == nil ? tr.to : max(tr.to, tr.from + soundLength)
      return tr.from <= t + 1e-9 && t < end - 1e-9 && (row == nil || rows[j] == row)
    }
  }

  /// Each track's row on the lane: the first row where it overlaps no track before it.
  public var trackRows: [Int] {
    var rows: [Int] = []
    var marks = RowMarks()
    let spans = tracks.map { (from: $0.from, to: $0.to) }
    for (j, t) in tracks.enumerated() {
      marks.begin()                                     // (the rows of the ones it overlaps, marked in one look: textRows)
      let from = spans[j].from, to = spans[j].to
      for k in 0..<j where spans[k].from < to - 1e-9 && from < spans[k].to - 1e-9 { marks.take(rows[k]) }
      rows.append(marks.firstFree(from: t.laneRow.value))
    }
    let used = Array(Set(rows)).sorted()
    guard used.last.map({ $0 + 1 != used.count }) == true else { return rows }
    let place = Dictionary(uniqueKeysWithValues: used.enumerated().map { ($1, $0) })
    return rows.map { place[$0] ?? $0 }
  }

  /// Settles audio track `i`'s lane row after a horizontal slide or vertical row drag (`by` rows downward when positive).
  /// Preserves array indices so active drag gestures never cancel, swaps cleanly both up and down even when unrelated
  /// tracks occupy the origin row, and closes empty rows.
  @discardableResult
  public mutating func settleTrack(_ i: Int, from base: TimelineCut, rows by: Int = 0, maxRow: Int? = nil) -> Int {
    guard tracks.indices.contains(i), base.tracks.count == tracks.count else { return i }
    let baseRows = base.trackRows
    let t = tracks[i]
    let overlapping = tracks.indices.filter {
      $0 != i && tracks[$0].from < t.to - 1e-9 && t.from < tracks[$0].to - 1e-9
    }
    let taken = Set(overlapping.map { baseRows[$0] })
    let rawDesired = max(0, baseRows[i] + by)
    var desired = maxRow.map { min($0, rawDesired) } ?? rawDesired
    var nextRow = Dictionary(uniqueKeysWithValues: tracks.indices.map { ($0, baseRows[$0]) })
    if taken.contains(desired) {
      if by < 0 {
        nextRow[i] = desired
        for k in overlapping where baseRows[k] >= desired && baseRows[k] < baseRows[i] {
          nextRow[k] = baseRows[k] + 1
        }
      } else if by > 0 {
        nextRow[i] = desired
        for k in overlapping where baseRows[k] > baseRows[i] && baseRows[k] <= desired {
          nextRow[k] = max(0, baseRows[k] - 1)
        }
      } else {
        while taken.contains(desired) { desired += 1 }
        if let maxRow { desired = min(maxRow, desired) }
        nextRow[i] = desired
      }
    } else {
      nextRow[i] = desired
    }
    for (k, r) in nextRow { tracks[k].laneRow.value = r }
    let resolved = trackRows
    if resolved == baseRows {
      for k in tracks.indices { tracks[k].laneRow = base.tracks[k].laneRow }
    } else {
      for k in tracks.indices { tracks[k].laneRow.value = resolved[k] }
    }
    return i
  }

  /// How far a track can reach into its source: the source's end, or none known.
  private func sourceEnd(_ t: Track) -> Double {
    if let name = t.sound { return t.from - t.srcIn + (SoundLibrary.timing[name]?.length ?? t.length + t.srcIn) }
    return sourceLength[t.clip].map { t.timeline(of: $0) } ?? .infinity
  }

  public var nextVoiceoverTitle: String { "Voiceover \(nextNumber(after: "Voiceover "))" }

  public func nextExtractedTitle(on day: Date = Date()) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyyMMdd"
    let stem = "Extracted\(f.string(from: day))-"
    return stem + String(format: "%02d", nextNumber(after: stem))
  }

  /// One more than the highest number after `stem` in the lane's titles.
  private func nextNumber(after stem: String) -> Int {
    (tracks.compactMap { t in t.title.flatMap { $0.hasPrefix(stem) ? Int($0.dropFirst(stem.count)) : nil } }.max() ?? 0) + 1
  }

  /// Adds a track (music, a recording) at `from`, as long as `length` or its source, whichever is shorter. Its index.
  @discardableResult
  public mutating func addTrack(clip: String, srcIn: Double = 0, from: Double, length: Double, gainDb: Double = 0,
                                fadeInMs: Double = 0, fadeOutMs: Double = 0, title: String? = nil) -> Int? {
    var t = Track(clip: clip, srcIn: Self.round(max(0, srcIn)), from: Self.round(max(0, from)), to: 0, gainDb: gainDb,
                  fadeInMs: fadeInMs, fadeOutMs: fadeOutMs, title: title)
    t.to = Self.round(min(t.from + length, sourceEnd(t)))
    guard t.length >= Self.shortest else { return nil }
    tracks.append(t)
    return tracks.count - 1
  }

  /// A built-in sound effect (SoundLibrary) starting at timeline time `from`, as Audio › Sound FX adds one. Its index.
  @discardableResult
  public mutating func addSound(_ name: String, at from: Double) -> Int? {
    guard let timing = SoundLibrary.timing[name] else { return nil }
    let f = Self.round(max(0, from))
    tracks.append(Track(clip: SoundLibrary.clip(name), srcIn: 0, from: f, to: Self.round(f + timing.length)))
    return tracks.count - 1
  }

  /// The piece's own sound as a track under it, the piece muted. A piece at another speed or a photo has none to
  /// take.
  @discardableResult
  public mutating func extractAudio(_ i: Int, title: String? = nil) -> Int? {
    guard pieces.indices.contains(i), !pieces[i].photo, pieces[i].normalSpeed, !pieces[i].reversed, pieceHeard(i) else { return nil }
    let p = pieces[i]
    guard let t = addTrack(clip: p.clip, srcIn: p.a, from: starts[i], length: p.length, gainDb: p.gainDb ?? 0,
                           fadeInMs: 12, fadeOutMs: 12, title: title ?? nextExtractedTitle()) else { return nil }
    tracks[t].keyframes = Keyframes.tidy(p.keyframes.compactMap { k in k.volume.map { EditDocument.Keyframe(t: k.t, volume: $0) } })
    for k in pieces[i].keyframes.indices { pieces[i].keyframes[k].volume = nil }
    pieces[i].keyframes.removeAll(where: \.isEmpty)
    pieces[i].keyframes = Keyframes.tidy(pieces[i].keyframes)
    pieces[i].gainDb = Self.muted
    // its voice filter goes with its sound, as an overlay's (Audio effects: the lane's sound has them too)
    if let f = p.voiceFilter { tracks[t].filter = f; pieces[i].voiceFilter = nil }
    tracks[t].normalizeDb = p.normalizeDb
    pieces[i].normalizeDb = nil
    if let ch = p.channelMode { tracks[t].channelMode = ch; pieces[i].channelMode = nil }
    return t
  }

  /// Moves a track along the timeline, its length kept; it can't start before 0.
  public mutating func moveTrack(_ i: Int, to from: Double) {
    guard tracks.indices.contains(i) else { return }
    let f = Self.round(max(0, from))
    tracks[i].to = Self.round(f + tracks[i].length)
    tracks[i].from = f
  }

  /// Moves a track's start (its left edge) to timeline time `from`: the sound under it stays where it was, so its
  /// source start moves too; not before the source's start, and the shortest length kept.
  public mutating func trimTrackStart(_ i: Int, to from: Double) {
    guard tracks.indices.contains(i) else { return }
    var t = tracks[i]
    // (a sound can be shorter than the shortest length: its start stays where it is rather than going past its source)
    let f = min(max(from, t.timeline(of: 0), 0), t.to - min(Self.shortest, t.length))
    t.srcIn = Self.roundSource(max(0, t.source(at: f)), speed: t.speed)
    t.from = Self.round(f)
    tracks[i] = t
  }

  /// Moves a track's end (its right edge) to timeline time `to`, within its source.
  public mutating func trimTrackEnd(_ i: Int, to: Double) {
    guard tracks.indices.contains(i) else { return }
    tracks[i].to = Self.round(min(max(to, tracks[i].from + Self.shortest), sourceEnd(tracks[i])))
  }

  /// Splits the track at timeline time t: no fade at the cut, so the two halves play as one.
  @discardableResult
  public mutating func splitTrack(_ i: Int, at t: Double) -> Bool {
    guard tracks.indices.contains(i), t - tracks[i].from >= Self.shortest, tracks[i].to - t >= Self.shortest else { return false }
    let at = Self.round(t)
    var second = tracks[i]
    second.mark = TrackMark()
    second.token = ItemToken()
    second.srcIn = Self.roundSource(second.source(at: at), speed: second.speed)
    // its volume keyframes: each half those on its own sound, with one at the cut holding the level there
    if !tracks[i].keyframes.isEmpty {
      let tr = tracks[i]
      (tracks[i].keyframes, second.keyframes) = Keyframes.split(tr.keyframes, at: second.srcIn, reversed: false, rest: EditDocument.Keyframe(t: 0, volume: tr.gainDb),
                                                                a: tr.srcIn, b: tr.srcIn + tr.srcLength)
    }
    second.from = at
    second.fadeInMs = 0
    tracks[i].to = at
    tracks[i].fadeOutMs = 0
    tracks.insert(second, at: i + 1)
    return true
  }

  @discardableResult
  public mutating func deleteTrack(_ i: Int) -> Bool {
    guard tracks.indices.contains(i) else { return false }
    tracks.remove(at: i)
    if tracks.contains(where: { $0.laneRow.value > 0 }) {
      let rows = trackRows
      for k in tracks.indices { tracks[k].laneRow.value = rows[k] }
    }
    return true
  }

  /// A copy of the track right after it on the timeline (it may run past the video's end, where it isn't heard).
  @discardableResult
  public mutating func duplicateTrack(_ i: Int) -> Int? {
    guard tracks.indices.contains(i) else { return nil }
    var t = tracks[i]
    t.mark = TrackMark()
    t.origin = tracks[i].origin
    let len = t.length
    t.from = t.to; t.to = Self.round(t.from + len)
    tracks.insert(t, at: i + 1)
    return i + 1
  }

  /// A copy of track `i` placed at the same timeline range (used by desktop Option+Drag duplication so the clone drags cleanly).
  @discardableResult
  public mutating func duplicateTrackInPlace(_ i: Int) -> Int? {
    guard tracks.indices.contains(i) else { return nil }
    var t = tracks[i]
    t.mark = TrackMark()
    t.origin = tracks[i].origin
    tracks.append(t)
    return tracks.count - 1
  }

  /// The track's volume as a factor (1 = as levelled, 0 = muted).
  public func trackVolume(_ i: Int) -> Double {
    guard tracks.indices.contains(i) else { return 1 }
    return tracks[i].gainDb <= Self.muted ? 0 : pow(10, tracks[i].gainDb / 20)
  }
  public func trackNormalizeFactor(_ i: Int) -> Double {
    guard tracks.indices.contains(i), let db = tracks[i].normalizeDb else { return 1 }
    return pow(10, db / 20)
  }
  /// Normalize loudness on track i, as a piece's (setNormalize).
  public mutating func setTrackNormalize(_ i: Int, _ db: Double?) {
    guard tracks.indices.contains(i) else { return }
    tracks[i].normalizeDb = db.flatMap { $0.isFinite ? ($0 * 10).rounded() / 10 : nil }
    if db != nil, tracks[i].gainDb > Self.muted { tracks[i].gainDb = 0 }
  }

  public mutating func setTrackVolume(_ i: Int, _ v: Double) {
    guard tracks.indices.contains(i) else { return }
    tracks[i].gainDb = v <= 0.001 ? Self.muted : abs(v - 1) < 0.005 ? 0 : (20 * log10(v) * 10).rounded() / 10
    if v > 0.001 { tracks[i].preMute = nil }
  }

  /// The track's fades in milliseconds, each at most half its length (0: none).
  public mutating func setTrackFade(_ i: Int, in fadeIn: Double, out fadeOut: Double) {
    guard tracks.indices.contains(i) else { return }
    let most = tracks[i].length * 500
    tracks[i].fadeInMs = min(max(0, fadeIn), most).rounded()
    tracks[i].fadeOutMs = min(max(0, fadeOut), most).rounded()
  }

  /// Deactivate / activate a main-track clip, video overlay, or audio track without removing it from the timeline.
  public mutating func setPieceDisabled(_ i: Int, _ disabled: Bool) {
    guard pieces.indices.contains(i), !pieces[i].isGap else { return }
    pieces[i].disabled = disabled
  }

  public mutating func setClipOverlayDisabled(_ j: Int, _ disabled: Bool) {
    guard clipOverlays.indices.contains(j) else { return }
    clipOverlays[j].disabled = disabled
  }

  public mutating func setTrackDisabled(_ j: Int, _ disabled: Bool) {
    guard tracks.indices.contains(j) else { return }
    tracks[j].disabled = disabled
  }

  /// Stereo channel routing (`Fill right with left`, `Fill left with right`, `Swap left & right`, `Mix to mono`, or `nil`).
  public mutating func setPieceChannelMode(_ i: Int, _ mode: EditDocument.AudioChannelMode?) {
    guard pieces.indices.contains(i), !pieces[i].isGap, !pieces[i].photo else { return }
    pieces[i].channelMode = mode
  }

  public mutating func setClipOverlayChannelMode(_ j: Int, _ mode: EditDocument.AudioChannelMode?) {
    guard clipOverlays.indices.contains(j), !clipOverlays[j].photo else { return }
    clipOverlays[j].channelMode = mode
  }

  public mutating func setTrackChannelMode(_ j: Int, _ mode: EditDocument.AudioChannelMode?) {
    guard tracks.indices.contains(j), tracks[j].sound == nil else { return }
    tracks[j].channelMode = mode
  }

  /// Advances a track's leading `srcIn` by `trimSeconds` and anchors it at timeline 0 (used by negative-lag audio sync).
  @discardableResult
  public mutating func slipTrackStartToZero(_ j: Int, trimSeconds: Double) -> Bool {
    guard tracks.indices.contains(j), trimSeconds > 0, trimSeconds < tracks[j].length - 0.1 else { return false }
    tracks[j].srcIn = Self.round(tracks[j].srcIn + trimSeconds * tracks[j].speed)
    tracks[j].to = Self.round(tracks[j].to - trimSeconds)
    moveTrack(j, to: 0)
    return true
  }

  /// Synchronized multi-track edge trim across selected main-track pieces, video overlays, and audio tracks.
  /// Preserves exact A/V sync in BOTH magnetic mode (`mainTrackMagnet == true`: ripples trimmed AND downstream
  /// unselected overlays, audio tracks, texts, and stickers by the exact cumulative main-track ripple delta without
  /// letting `soundsFollow` delete boundary overlays) and Free Layer mode (`mainTrackMagnet == false`: leaves a
  /// matching main-track gap).
  public mutating func multiTrimEdges(
    from base: TimelineCut,
    pieces ps: [Int],
    overlays ovs: [Int],
    tracks trs: [Int],
    leading: Bool,
    by seconds: Double,
    mainTrackMagnet: Bool,
    gapClip: String?,
    allowGapPastEnd: Bool = true
  ) {
    let sortedPieces = Array(Set(ps)).sorted(by: >)
    let sortedOverlays = Array(Set(ovs)).sorted()
    let sortedTracks = Array(Set(trs)).sorted()
    let rippleLeading = leading && mainTrackMagnet && !sortedPieces.isEmpty
    let savedLinkage = linkage
    if rippleLeading { linkage = false }
    defer { linkage = savedLinkage }

    if rippleLeading {
      let baseStarts = base.starts
      let origOvFrom = clipOverlays.map(\.from)
      let origTrFrom = tracks.map(\.from)
      let origTxFrom = texts.map(\.from)
      let origStFrom = overlays.map(\.from)

      var pieceShifts: [(origStart: Double, delta: Double)] = []
      for i in sortedPieces where pieces.indices.contains(i) && base.pieces.indices.contains(i) {
        let baseP = base.pieces[i]
        let oldLen = baseP.length
        trimStart(i, to: baseP.footage(atTimeline: seconds))
        let delta = oldLen - pieces[i].length
        if abs(delta) > 1e-6, baseStarts.indices.contains(i) {
          pieceShifts.append((baseStarts[i], delta))
        }
      }
      for j in sortedOverlays where clipOverlays.indices.contains(j) && base.clipOverlays.indices.contains(j) {
        let baseO = base.clipOverlays[j]
        _ = trimClipOverlayStart(j, to: baseO.from + seconds)
      }
      for j in sortedTracks where tracks.indices.contains(j) && base.tracks.indices.contains(j) {
        let baseT = base.tracks[j]
        trimTrackStart(j, to: baseT.from + seconds)
      }
      if !pieceShifts.isEmpty {
        func shiftFor(_ origFrom: Double) -> Double {
          var total = 0.0
          for s in pieceShifts where s.origStart <= origFrom + 0.002 { total += s.delta }
          return total
        }
        for j in clipOverlays.indices where origOvFrom.indices.contains(j) {
          let shift = shiftFor(origOvFrom[j])
          if abs(shift) > 1e-6 {
            _ = moveClipOverlay(j, to: max(0, clipOverlays[j].from - shift), allowGapPastEnd: allowGapPastEnd)
          }
        }
        for j in tracks.indices where origTrFrom.indices.contains(j) {
          let shift = shiftFor(origTrFrom[j])
          if abs(shift) > 1e-6 {
            moveTrack(j, to: max(0, tracks[j].from - shift))
          }
        }
        for j in texts.indices where origTxFrom.indices.contains(j) {
          let shift = shiftFor(origTxFrom[j])
          if abs(shift) > 1e-6 {
            let len = texts[j].length
            let nf = Self.round(max(0, texts[j].from - shift))
            texts[j].from = nf
            texts[j].to = Self.round(nf + len)
          }
        }
        for j in overlays.indices where origStFrom.indices.contains(j) {
          let shift = shiftFor(origStFrom[j])
          if abs(shift) > 1e-6 {
            let len = overlays[j].length
            let nf = Self.round(max(0, overlays[j].from - shift))
            overlays[j].from = nf
            overlays[j].to = Self.round(nf + len)
          }
        }
      }
    } else {
      for j in sortedOverlays where clipOverlays.indices.contains(j) && base.clipOverlays.indices.contains(j) {
        let baseO = base.clipOverlays[j]
        if leading { _ = trimClipOverlayStart(j, to: baseO.from + seconds) }
        else { _ = trimClipOverlayEnd(j, to: baseO.to + seconds) }
      }
      for j in sortedTracks where tracks.indices.contains(j) && base.tracks.indices.contains(j) {
        let baseT = base.tracks[j]
        if leading { trimTrackStart(j, to: baseT.from + seconds) }
        else { trimTrackEnd(j, to: baseT.to + seconds) }
      }
      for i in sortedPieces where pieces.indices.contains(i) && base.pieces.indices.contains(i) {
        let baseP = base.pieces[i]
        if let gapClip, !mainTrackMagnet {
          _ = trimLeavingGap(i, leading: leading, by: seconds, gapClip: gapClip)
        } else if leading {
          trimStart(i, to: baseP.footage(atTimeline: seconds))
        } else {
          trimEnd(i, to: baseP.footage(atTimeline: baseP.length + seconds))
        }
      }
    }
    _ = ensureUniqueTokens()
  }

  /// Multi-select `Q` (`before == true`) / `W` (`before == false`) trim across selected main-track pieces, overlays,
  /// audio tracks, texts, and stickers, preserving exact A/V lockstep across ALL selected and downstream layers when
  /// main-track magnet ripples left.
  @discardableResult
  public mutating func multiDeleteSide(
    pieces ps: [Int],
    overlays ovs: [Int],
    tracks trs: [Int],
    texts txs: [Int] = [],
    stickers sts: [Int] = [],
    at: Double,
    before: Bool,
    mainTrackMagnet: Bool,
    gapClip: String?,
    allowGapPastEnd: Bool = true
  ) -> Int {
    let sortedPieces = Array(Set(ps)).sorted(by: >)
    let sortedOverlays = Array(Set(ovs)).sorted(by: >)
    let sortedTracks = Array(Set(trs)).sorted(by: >)
    let sortedTexts = Array(Set(txs)).sorted(by: >)
    let sortedStickers = Array(Set(sts)).sorted(by: >)
    let rippleBefore = before && mainTrackMagnet && !sortedPieces.isEmpty
    let savedLinkage = linkage
    if rippleBefore { linkage = false }
    defer { linkage = savedLinkage }

    let origStarts = starts
    let origOvFrom = clipOverlays.map(\.from)
    let origTrFrom = tracks.map(\.from)
    let origTxFrom = texts.map(\.from)
    let origStFrom = overlays.map(\.from)

    var trimmed = 0
    var pieceShifts: [(origStart: Double, delta: Double)] = []

    for j in sortedOverlays where clipOverlays.indices.contains(j) {
      if deleteClipOverlaySide(j, at: at, before: before) { trimmed += 1 }
    }
    for j in sortedTracks where tracks.indices.contains(j) {
      if deleteTrackSide(j, at: at, before: before) { trimmed += 1 }
    }
    for j in sortedTexts where texts.indices.contains(j) {
      if deleteTextSide(j, at: at, before: before) { trimmed += 1 }
    }
    for j in sortedStickers where overlays.indices.contains(j) {
      if deleteOverlaySide(j, at: at, before: before) { trimmed += 1 }
    }
    for i in sortedPieces where pieces.indices.contains(i) {
      let oldLen = pieces[i].length
      if let gapClip, !mainTrackMagnet {
        if deleteSideLeavingGap(i, at: at, before: before, gapClip: gapClip) != nil { trimmed += 1 }
      } else if deleteSide(i, at: at, before: before) {
        trimmed += 1
        if rippleBefore, origStarts.indices.contains(i) {
          let delta = oldLen - pieces[i].length
          if delta > 1e-6 { pieceShifts.append((origStarts[i], delta)) }
        }
      }
    }

    if rippleBefore && !pieceShifts.isEmpty {
      func shiftFor(_ origFrom: Double) -> Double {
        var total = 0.0
        for s in pieceShifts where s.origStart <= origFrom + 0.002 { total += s.delta }
        return total
      }
      for j in clipOverlays.indices where origOvFrom.indices.contains(j) {
        let shift = shiftFor(origOvFrom[j])
        if shift > 1e-6 {
          _ = moveClipOverlay(j, to: max(0, clipOverlays[j].from - shift), allowGapPastEnd: allowGapPastEnd)
        }
      }
      for j in tracks.indices where origTrFrom.indices.contains(j) {
        let shift = shiftFor(origTrFrom[j])
        if shift > 1e-6 {
          moveTrack(j, to: max(0, tracks[j].from - shift))
        }
      }
      for j in texts.indices where origTxFrom.indices.contains(j) {
        let shift = shiftFor(origTxFrom[j])
        if shift > 1e-6 {
          let len = texts[j].length
          let nf = Self.round(max(0, texts[j].from - shift))
          texts[j].from = nf
          texts[j].to = Self.round(nf + len)
        }
      }
      for j in overlays.indices where origStFrom.indices.contains(j) {
        let shift = shiftFor(origStFrom[j])
        if shift > 1e-6 {
          let len = overlays[j].length
          let nf = Self.round(max(0, overlays[j].from - shift))
          overlays[j].from = nf
          overlays[j].to = Self.round(nf + len)
        }
      }
    }
    return trimmed
  }

  /// Strips transforms, adjustments, filters, masks, animations, and effects from piece `i`
  /// (used when replacing a clip with "Use the original video effect" unchecked).
  public mutating func clearPieceEffects(_ i: Int) {
    guard pieces.indices.contains(i), !pieces[i].isGap else { return }
    pieces[i].transform = nil
    pieces[i].adjust = [:]
    pieces[i].maps = [:]
    pieces[i].filter = nil
    pieces[i].filterAmount = 1
    pieces[i].filterBuiltin = false
    pieces[i].mask = nil
    pieces[i].enter = nil
    pieces[i].exit = nil
    pieces[i].combo = nil
    pieces[i].ownEffect = nil
    pieces[i].keyframes = []
  }

  /// Speed on a sound (Speed › Normal, 0.1x–100x, as a clip's): the part of its source it played in `base` (the cut when
  /// the panel opened, so the ruler going back brings back what it was) now plays this fast, from where it starts, the
  /// block getting shorter or longer at its end; nothing else on the lane moves (sounds don't push each other). Its speed
  /// keeps it at least the shortest length. A built-in sound effect has none: false, nothing changed.
  @discardableResult
  public mutating func setTrackSpeed(_ i: Int, _ v: Double, from base: TimelineCut? = nil) -> Bool {
    guard tracks.indices.contains(i), tracks[i].sound == nil, v.isFinite else { return false }
    var t = tracks[i]
    // (only while it still plays the part of its sound it played then: one trimmed or moved meanwhile with the panel open
    // keeps that change, and its speed is set from where it is now)
    if let b = base?.tracks, b.indices.contains(i), b[i].clip == t.clip, abs(b[i].from - t.from) < 0.0005, abs(b[i].srcIn - t.srcIn) < 0.0005,
       abs(b[i].srcLength - t.srcLength) < 0.002 * max(1, t.speed) {
      t.srcIn = b[i].srcIn; t.to = b[i].to; t.speed = b[i].speed; t.fadeInMs = b[i].fadeInMs; t.fadeOutMs = b[i].fadeOutMs
    }
    let footage = t.srcLength
    guard footage > 0 else { return false }
    let speed = Self.fittingSpeed(v, footage: footage)
    t.to = Self.round(t.from + footage / speed)
    t.speed = speed
    // its fades each at most half of it, as Fade's sliders keep them (the ruler going back brings back what they were)
    let most = t.length * 500
    t.fadeInMs = min(t.fadeInMs, most).rounded(); t.fadeOutMs = min(t.fadeOutMs, most).rounded()
    tracks[i] = t
    return true
  }

  /// A sound's source second kept to the millisecond at 1x, and to the microsecond at another speed (as an overlay's
  /// footage is): at 0.1x a millisecond of its sound is ten of the timeline, heard as a skip at a split.
  static func roundSource(_ s: Double, speed: Double) -> Double { speed == 1 ? round(s) : (s * 1e6).rounded() / 1e6 }

  /// Change audio pitch on a sound: at another speed its pitch follows the speed (on) or stays (off). It can be set at
  /// normal speed too, where it changes nothing until the speed moves, as a clip's.
  public mutating func setTrackChangePitch(_ i: Int, _ on: Bool) {
    guard tracks.indices.contains(i), tracks[i].sound == nil else { return }
    tracks[i].changePitch = on
  }

  /// Mute clip audio on or off.
  public mutating func setMuteClips(_ on: Bool) { muteClips = on }

  // MARK: moving timeline items with the footage

  /// Timeline items keep their place on the footage: a time inside an old piece is the same source moment in
  /// whichever new piece still has it. An item whose start was cut out goes; one that now runs past the end is
  /// shortened. Music and voice-over tracks stay where they are on the timeline.
  static func remapTimes(_ edit: inout [String: Any], old: [Piece], new: [Piece]) {
    let length = new.reduce(0) { $0 + $1.length }
    let map = timeMap(old: old, new: new)
    func remap(_ items: [[String: Any]]) -> [[String: Any]] {
      items.compactMap { item in
        var it = item
        if let at = num(item["at"]) {
          guard let t = map(at) else { return nil }
          it["at"] = t
        }
        if let from = num(item["from"]) {
          guard let f = map(from) else { return nil }
          it["from"] = f
          if let to = num(item["to"]) { it["to"] = round(min(length, f + (to - from))) }
        }
        return it
      }
    }
    for key in ["broll", "freezes", "texts", "frames", "cutouts", "effects", "creatorEffects", "filterBlocks", "graphicClips", "moves", "transitions", "blocks",
                "styleRemoved"] {
      if let items = edit[key] as? [[String: Any]] { edit[key] = remap(items) }
    }
    if var audio = edit["audio"] as? [String: Any], let sounds = audio["sounds"] as? [[String: Any]] {
      // (one peaking past the old end stays, as soundsFollow keeps it on the lane)
      let sound = soundMap(old: old, map: map)
      audio["sounds"] = sounds.compactMap { item in
        guard let at = num(item["at"]) else { return item }
        guard let t = sound(at) else { return nil }
        var it = item
        it["at"] = t
        return it
      }
      edit["audio"] = audio
    }
  }

  /// Where a sound's loudest moment goes (timeMap), and one past the old video's end too (a sound added near the end, its
  /// peak a moment later): no footage holds that, so timeMap had none for it (or found the same footage shown elsewhere),
  /// and the sound went with any change of the pieces though nothing cut it out. It keeps its distance from where the old
  /// end's footage now is, and goes when that footage goes.
  static func soundMap(old: [Piece], map: @escaping (Double) -> Double?) -> (Double) -> Double? {
    let end = old.reduce(0) { $0 + $1.length }
    return { t in t > end - 0.0005 && !old.isEmpty ? map(end).map { round($0 + (t - end)) } : map(t) }
  }

  /// A time on the old cut's timeline as the same source moment on the new one: nil when that moment was cut out.
  static func timeMap(old: [Piece], new: [Piece]) -> (Double) -> Double? {
    func spans(_ ps: [Piece]) -> [(p: Piece, start: Double)] {
      var t = 0.0
      return ps.map { p in defer { t += p.length }; return (p, t) }
    }
    let o = spans(old), n = spans(new)
    return { t in
      guard let k = o.firstIndex(where: { t >= $0.start && t < $0.start + $0.p.length }) ?? o.lastIndex(where: { t >= $0.start }) else { return t }
      // a piece's last moment (within a millisecond: a time rounded to the millisecond may fall a hair before a cut) belongs
      // to the piece after it when that piece was deleted outright (none of its footage is left anywhere): what started it
      // goes with it, however the times were rounded, rather than landing on the end of the piece before. Anything else
      // (that piece trimmed, moved, sped up) leaves the moment where it always went. (The end of the video has nothing after.)
      if t >= o[k].start + o[k].p.length - 0.001, k + 1 < o.count, !o[k + 1].p.photo {
        let next = o[k + 1].p
        let gone = !n.contains { !$0.p.photo && $0.p.clip == next.clip && $0.p.b > next.a + 0.0005 && $0.p.a < next.b - 0.0005 }
        if gone { return nil }
      }
      let s = o[k]
      let atEnd = t >= s.start + s.p.length - 0.001
      if s.p.isGap {
        guard let m = n.first(where: { $0.p.isGap && $0.p.token.id == s.p.token.id }) else { return nil }
        let into = t - s.start
        return into >= -0.001 && (atEnd ? into <= m.p.length + 0.001 : into < m.p.length - 0.001) ? round(m.start + max(0, min(into, m.p.length))) : nil
      }
      if s.p.photo {
        // a photo's time is time on screen: the same photo piece keeps it, cut short if it got shorter. Split in two its
        // halves share an origin, so the half is the one whose stretch of it holds this moment
        let same = n.filter { $0.p.photo && !$0.p.isGap && $0.p.clip == s.p.clip && $0.p.origin == s.p.origin && $0.p.pasted == s.p.pasted }
        let along = s.p.a + (t - s.start) * s.p.speed
        // (its very end, within a millisecond: the first piece that ends there, which is the half that ends there when it's been
        // split, and the photo itself rather than a duplicate of it later in the video)
        guard let m = same.first(where: { along >= $0.p.a - 0.001 && along < $0.p.b - 0.001 })
                ?? (atEnd ? same.first(where: { along >= $0.p.a - 0.001 && along <= $0.p.b + 0.001 }) : nil) ?? same.first else { return nil }
        let into = along - m.p.a
        return into >= -0.001 && (atEnd ? into <= m.p.length + 0.001 : into < m.p.length - 0.001) ? round(m.start + max(0, min(into, m.p.length))) : nil     // (its part may be gone)
      }
      let src = s.p.source(at: t - s.start)
      // (a moment on a piece Reverse has turned round since is where that moment shows now: FootageKey)
      let then = s.p.key.then(src)
      // the same piece first (the footage added again elsewhere doesn't take its items), else any that has the moment:
      // a millisecond of the timeline either way, as footage of the piece the time was read on, at its speed there (a time
      // rounded to the millisecond on a 5x stretch is up to 5 ms of footage off, and still the moment it was rounded from;
      // the piece matched against has nothing to do with that error, so its speed doesn't widen it)
      let tol = 0.001 * max(1, s.p.speed(atSource: src))
      let has = { (m: (p: Piece, start: Double)) -> Bool in
        let src = m.p.key.now(then)
        // (its last moment on the timeline: a reversed piece's is the start of its footage)
        let (first, last) = m.p.playOrder(m.p.a, m.p.b)
        let past = m.p.reversed ? (atEnd ? src < last - tol : src <= last + tol) : (atEnd ? src > last + tol : src >= last - tol)
        let before = m.p.reversed ? src > first + tol : src < first - tol
        return !m.p.photo && m.p.clip == s.p.clip && !past && !before
      }
      // (a pasted piece is the same piece only as itself; one that isn't pasted prefers one that isn't: TimelineCutCopy)
      guard let m = n.first(where: { has($0) && (s.p.origin != nil || s.p.pasted != nil) && $0.p.origin == s.p.origin && $0.p.pasted == s.p.pasted })
              ?? n.first(where: { has($0) && s.p.pasted == nil && $0.p.pasted == nil }) ?? n.first(where: has) else { return nil }
      let at = min(m.p.b, max(m.p.a, m.p.key.now(then)))
      return round(m.start + max(0, m.p.offset(of: at)))
    }
  }

  /// The edit's caption items (its `motion`) as they'd sit on this cut, for the preview while editing: each caption
  /// moved with its footage from `old`, the cut they were made for, stretched or squeezed with its piece's speed and kept
  /// inside it; one whose start was cut out goes. Nil without captions.
  public func captionMotion(_ motion: [String: Any]?, from old: TimelineCut) -> [String: Any]? {
    guard var m = motion, let items = m["items"] as? [[String: Any]] else { return nil }
    let map = Self.timeMap(old: old.pieces, new: pieces)
    let starts = self.starts
    let captions: [[String: Any]] = items.compactMap { item in
      guard item["type"] as? String == "caption", let s = Self.num(item["start"]), let d = Self.num(item["duration"]), d > 0,
            let t = map(s), let i = index(at: t), let o = old.index(at: s) else { return nil }
      // a reversed clip's speech plays backwards: no words are said, so it has no captions
      guard !pieces[i].reversed else { return nil }
      let end = starts[i] + pieces[i].length
      // each moment of it (its end, each word's ends) through the footage it shows: old timeline → source → new
      // timeline, so a caption over a speed curve stretches and squeezes along it (a photo's time is time on screen)
      let op = old.pieces[o], np = pieces[i], os = old.starts[o]
      let gap = np.photo ? 0.0 : t - (starts[i] + np.offset(of: min(max(op.source(at: s - os), np.a), np.b)))
      func moved(_ x: Double) -> Double {          // old timeline seconds after the caption's start → new ones
        if np.photo { return x }
        let src = min(max(op.source(at: min(s + x, os + op.length) - os), np.a), np.b)
        return starts[i] + np.offset(of: src) + gap - t
      }
      var it = item
      it["start"] = t
      it["duration"] = Self.round(min(moved(d), end - t))
      if var f = it["fields"] as? [String: Any], let words = f["words"] as? [[String: Any]] {
        f["words"] = words.map { w in
          var w = w
          if let a = Self.num(w["a"]) { w["a"] = Self.round(moved(a)) }
          if let b = Self.num(w["b"]) { w["b"] = Self.round(moved(b)) }
          return w
        }
        it["fields"] = f
      }
      return it
    }
    guard !captions.isEmpty else { return nil }
    m["items"] = captions
    m["duration"] = duration
    return m
  }

  /// The edit's graphics (its motion items other than captions) as they'd sit on this cut, for the preview while
  /// editing: each moved with the footage under its start from `old`, the cut they were made for, keeping its length
  /// and shortened at the end of the video, as the cut moves the blocks they're made from (remapTimes). One whose start
  /// was cut out goes. Items drawn behind the person (`behind`) are left out unless `behind`: the render draws them only
  /// under the person cut out of the picture, which the preview can't. Empty without any.
  public func graphicsMotion(_ motion: [String: Any]?, from old: TimelineCut, behind: Bool = false) -> [[String: Any]] {
    guard let items = motion?["items"] as? [[String: Any]] else { return [] }
    let map = Self.timeMap(old: old.pieces, new: pieces)
    let length = duration
    return items.compactMap { item in
      guard item["type"] as? String != "caption", behind || !Self.isBehind(item), let s = Self.num(item["start"]), let d = Self.num(item["duration"]), d > 0,
            let t = map(s), t < length else { return nil }
      var it = item
      it["start"] = t
      it["duration"] = Self.round(min(length, t + d) - t)
      return it
    }
  }

  /// True when a photo gesture only changes this piece's static placement.
  public func onlyPhotoTransformChanged(at i: Int, from old: TimelineCut) -> Bool {
    guard pieces.count == old.pieces.count, pieces.indices.contains(i),
          pieces[i].photo, old.pieces[i].photo, pieces[i].transform != old.pieces[i].transform else { return false }
    var withoutPlacement = self
    withoutPlacement.pieces[i].transform = old.pieces[i].transform
    return withoutPlacement == old && withoutPlacement.samePieceLook(as: old)
  }

  /// True when every input that `PreviewLook` (`setLook`) and cut transitions (`showTransitions`) depend on is unchanged
  /// since `old` (including `footageKeys` and `origin`, which `Piece.==` ignores), so dragging stickers, overlays, texts,
  /// captions or audio tracks skips rebuilding piece look arrays on every step.
  public func samePieceLook(as old: TimelineCut) -> Bool {
    shape == old.shape
      && fps == old.fps
      && pieces == old.pieces
      && footageKeys == old.footageKeys
      && pieces.map { $0.origin } == old.pieces.map { $0.origin }
      && pieces.map { $0.lookOrigin } == old.pieces.map { $0.lookOrigin }
      && filterBlocks == old.filterBlocks
  }

  /// True when only upper non-caption layers (`clipOverlays`, `overlays`, `filterBlocks`, `creatorEffects`) changed since
  /// `old` AND none of the changed top-level fields were read by `CaptionDeriver`'s last pass (`readKeys`), allowing
  /// `refreshCaptions` to keep its derived captions and `previewDoc` without serializing the whole edit via `applied()`.
  public func onlyLayersChanged(since old: TimelineCut, readKeys: Set<String>) -> Bool {
    guard shape == old.shape,
          fps == old.fps,
          pieces == old.pieces,
          footageKeys == old.footageKeys,
          pieces.map({ $0.origin }) == old.pieces.map({ $0.origin }),
          tracks == old.tracks,
          texts == old.texts,
          muteClips == old.muteClips,
          voiceEnhance == old.voiceEnhance,
          removeVoice == old.removeVoice,
          captionEdits == old.captionEdits else { return false }
    if clipOverlays != old.clipOverlays && readKeys.contains("clipOverlays") { return false }
    if overlays != old.overlays && readKeys.contains("overlays") { return false }
    if filterBlocks != old.filterBlocks && readKeys.contains("filterBlocks") { return false }
    if graphicClips != old.graphicClips && readKeys.contains("graphicClips") { return false }
    if creatorEffects != old.creatorEffects && readKeys.contains("creatorEffects") { return false }
    return true
  }

  /// The motion document the preview draws: the graphics of `motion` (graphicsMotion) under `captions` (a motion
  /// document of caption items: captionMotion, or the captions made on the device). Just `captions` when the edit has
  /// no graphics, so an edit without them is drawn as before. Whatever else of `motion` its graphics draw with comes
  /// along: its own templates (`library`, which captions made on the device don't carry) and any other part of it the
  /// captions' document lacks, objects merged entry by entry (the captions' entry kept where both have one).
  public func previewMotion(_ motion: [String: Any]?, captions: [String: Any]?, from old: TimelineCut) -> [String: Any]? {
    let graphics = graphicsMotion(motion, from: old)
    guard !graphics.isEmpty, var m = captions ?? motion else { return captions }
    for (key, value) in motion ?? [:] where key != "items" {
      if let mine = value as? [String: Any], let theirs = m[key] as? [String: Any] {
        m[key] = mine.merging(theirs) { _, caption in caption }
      } else if m[key] == nil {
        m[key] = value
      }
    }
    let core = max(Self.num(motion?["core"]) ?? 1, Self.num(captions?["core"]) ?? 1)
    m["core"] = Int(core)
    m["items"] = graphics + ((captions?["items"] as? [[String: Any]]) ?? [])
    m["duration"] = duration
    return m
  }

  /// A motion item drawn under the person cut out of the picture (MotionDoc.behind's rule).
  public static func isBehind(_ item: [String: Any]) -> Bool {
    guard let b = item["behind"] else { return false }
    return (b as? Bool) == true || b is String
  }

  /// A saved `layer` (Arrange layers): a whole number, or none (one that isn't, as the render reads it).
  static func layerPlace(_ v: Any?) -> Int? {
    guard let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
    let d = n.doubleValue
    return d.isFinite && d == d.rounded() && abs(d) < 1e9 ? Int(d) : nil
  }
  /// A number the edit holds: none for one that isn't finite, or past `largest`.
  public static func num(_ v: Any?) -> Double? {
    guard let d = (v as? NSNumber)?.doubleValue, d.isFinite, abs(d) <= largest else { return nil }
    return d
  }
  /// The largest number read from an edit (`num`).
  public static let largest = 1e15
  /// A time the edit holds, in seconds: none for one further from 0 than `longest`.
  static func time(_ v: Any?) -> Double? { num(v).flatMap { abs($0) <= longest ? $0 : nil } }
  /// The longest a video, and so any time in an edit, can be: 100 hours. (The export plans a chunk for every three
  /// seconds, and the lanes are laid out along it.)
  public static let longest = 360_000.0
  /// The most items read onto a lane: past any video's, so that a list of a hundred thousand isn't laid out.
  public static let mostOnALane = 5000
  /// Milliseconds, as the edit keeps its times.
  public static func round(_ s: Double) -> Double { (s * 1000).rounded() / 1000 }
  /// To the thousandth at or before `s`: the nearest one, or the one before it when the nearest is after `s` (an exact
  /// thousandth stays as it is, though `1.001 * 1000` is a hair under 1001).
  static func roundDown(_ s: Double) -> Double {
    var k = (s * 1000).rounded()
    if k / 1000 > s { k -= 1 }
    return max(0, k / 1000)
  }
  /// An overlay's footage second, as it's kept: a thousandth at normal speed; at another speed a millionth, so the moment
  /// it ends on the timeline (its footage over its speed) doesn't drift from where it was cut (at 0.1x a thousandth of
  /// footage is a third of a frame).
  static func footage(_ s: Double, _ speed: Double) -> Double { speed == 1 ? round(s) : (s * 1_000_000).rounded() / 1_000_000 }
  /// A footage second to the millionth: a curved overlay's ends, which a thousandth would move on the timeline.
  public static func micro(_ s: Double) -> Double { (s * 1_000_000).rounded() / 1_000_000 }
}

extension TimelineCut.TextItem {
  /// Its look as a Cover.Look, whichever way it's held.
  public var currentLook: Cover.Look { TimelineCut.textBlock(self).resolvedLook }
}

// Text to speech on a text: the speech read from a text's words goes on the audio lane at the text's start, and the text
// keeps a link to it (TextItem.speech, its Media id). The text's block is retimed to the speech; moved, the text takes
// its speech along (moveText); deleted, it leaves its speech on the lane.

extension TimelineCut {
  /// The audio lane's tracks playing this text's speech (more than one once it's been split), nil-safe.
  public func speechTracks(ofText i: Int) -> [Int] {
    guard texts.indices.contains(i), let clip = texts[i].speech else { return [] }
    return tracks.indices.filter { tracks[$0].clip == clip || tracks[$0].voiceOf == clip }   // (or a remade take of it)
  }

  /// Marks text `i` with `id`, so it can be found again whatever's edited meanwhile (Text to speech, while its speech is
  /// made): it goes where the text goes (moved, restyled, renumbered by a delete) and leaves with it; a copy, a split's right
  /// piece and Auto split's later pieces don't carry it. Not saved, and the cut doesn't count as changed.
  public mutating func markText(_ i: Int, _ id: Int) {
    guard texts.indices.contains(i) else { return }
    texts[i].mark.id = id
  }
  /// The text marked with `id` (markText), nil once it's gone.
  public func text(marked id: Int) -> Int? { texts.firstIndex { $0.mark.id == id } }

  /// Whether this text's speech is still on the lane (the text lane's badge).
  public func hasSpeech(_ i: Int) -> Bool { !speechTracks(ofText: i).isEmpty }

  public func speechIsCurrent(_ i: Int, voice: String) -> Bool {
    guard texts.indices.contains(i), texts[i].voice == voice, hasSpeech(i) else { return false }
    return texts[i].spoken == texts[i].lines.joined(separator: "\n")
  }

  @discardableResult
  public mutating func setTextSpeech(_ i: Int, clip: String, length: Double, voice: String?, title: String?, words: [String]? = nil) -> Bool {
    guard texts.indices.contains(i), length >= Self.shortest else { return false }
    let kept = speechTracks(ofText: i).first.map { (speed: tracks[$0].speed, pitch: tracks[$0].changePitch) }
    takeSpeechOff(i)
    let from = texts[i].from
    guard let k = addTrack(clip: clip, from: from, length: length, gainDb: 0, fadeInMs: 12, fadeOutMs: 12, title: title) else { return false }
    var heard = length
    if let kept, kept.speed != 1 {
      let speed = Self.fittingSpeed(kept.speed, footage: tracks[k].srcLength)
      tracks[k].to = Self.round(tracks[k].from + tracks[k].srcLength / speed)
      tracks[k].speed = speed
      tracks[k].changePitch = kept.pitch
      heard = tracks[k].length
    } else if let kept { tracks[k].changePitch = kept.pitch }
    texts[i].speech = clip
    texts[i].voice = voice
    texts[i].spoken = (words ?? texts[i].lines).joined(separator: "\n")
    let to = Self.round(min(duration, from + heard))
    if to - from >= Self.shortest, to != texts[i].to { texts[i].to = to; texts[i].lasting = nil }
    return true
  }

  public mutating func takeTextSpeechOff(_ i: Int) {
    guard texts.indices.contains(i) else { return }
    takeSpeechOff(i)
    texts[i].speech = nil
    texts[i].voice = nil
    texts[i].spoken = nil
  }

  private mutating func takeSpeechOff(_ i: Int) {
    for k in speechTracks(ofText: i).reversed() { deleteTrack(k) }
  }

  /// A text moved by `delta` seconds takes its speech along (not before 0).
  mutating func moveSpeech(of i: Int, by delta: Double) {
    guard abs(delta) > 1e-9 else { return }
    for k in speechTracks(ofText: i) { moveTrack(k, to: tracks[k].from + delta) }
  }
}


extension TimelineCut {
  /// The edit's width and height (its `format`, width/height or w/h; 1080×1920 when it has none, as EditDocument's).
  /// The edit's frame rate (`format.fps`; 30 when it has none or one out of 1 to 240, as EditDocument's).
  static func fps(of edit: [String: Any]) -> Int {
    let f = (edit["format"] as? [String: Any]) ?? [:]
    guard let v = num(f["fps"]), v.isFinite, (1...240).contains(Int(v.rounded())) else { return 30 }
    return Int(v.rounded())
  }

  /// A length under the shortest (`shortest`) made whole frames from timeline second `start`: as many as it's nearest
  /// to (at least one), its end put on the next frame's edge (`frameEdge`). The saved video shows frame k at k / fps and
  /// a piece over [start, end), so it shows in exactly that many frames. A length of the shortest or more is as it was.
  public func frameLength(from start: Double, _ length: Double) -> Double {
    guard length < Self.shortest - 1e-9, start.isFinite, length.isFinite else { return length }
    let r = Double(fps), n = max(1, (length * r).rounded())
    let first = (start * r - 1e-6).rounded(.up)                      // the first frame at or after its start
    return max(0.001, Self.round(frameEdge(first + n) - start))
  }

  /// Where a start goes for a length under the shortest ending at timeline second `end`: whole frames before it (as
  /// many as it's nearest to, at least one), the start on the first one's edge (`frameEdge`). A length of
  /// the shortest or more starts where it did (`end - length`).
  public func frameStart(to end: Double, _ length: Double) -> Double {
    guard length < Self.shortest - 1e-9, end.isFinite, length.isFinite else { return end - length }
    let r = Double(fps), n = max(1, (length * r).rounded())
    let last = (end * r - 1e-6).rounded(.up) - 1                     // the last frame before its end
    return min(Self.round(end - 0.001), frameEdge(last - n + 1))
  }

  /// A cut at timeline second `t` in [from, to) that leaves a part under the shortest put on a frame's edge, that part
  /// whole frames (as near as it is, at least one: `frameLength`, `frameStart`); otherwise where it was.
  /// (Less than half a frame from an end it stays where it is, and the split's guard turns it down.)
  func frameCut(_ t: Double, from: Double, to: Double) -> Double {
    let r = Double(fps)
    if t - from < Self.shortest - 1e-9 { return (t - from) * r < 0.5 ? t : Self.round(from + frameLength(from: from, t - from)) }
    if to - t < Self.shortest - 1e-9 { return (to - t) * r < 0.5 ? t : frameStart(to: to, to - t) }
    return t
  }

  static func shape(of edit: [String: Any]) -> Shape {
    let f = (edit["format"] as? [String: Any]) ?? [:]
    let w = num(f["width"]) ?? num(f["w"]) ?? 1080, h = num(f["height"]) ?? num(f["h"]) ?? 1920
    return Shape(width: min(largestSide, max(2, Int(w.rounded()))), height: min(largestSide, max(2, Int(h.rounded()))))
  }
  /// The longest a side of the frame is read as, in pixels (four times 4K's).
  static let largestSide = 16_384

  /// The edit's size for a picture of this size (Aspect ratio's Original, and a new video's first item):
  /// one of the Ratio row's shapes when it is one (within 1 %), else its own shape with the
  /// shorter side 1080 (the longer 1920 for one wider than 16:9), even numbers, as the row's own sizes; never past 4 to
  /// 1.
  public static func shape(forPicture picture: CGSize) -> Shape? {
    guard picture.width >= 1, picture.height >= 1 else { return nil }
    if let s = AutoReframe.shape(width: Int(picture.width.rounded()), height: Int(picture.height.rounded())) { return .init(width: s.width, height: s.height) }
    let a = picture.width / picture.height
    func even(_ v: Double) -> Int { max(2, Int((v / 2).rounded()) * 2) }
    // (never past what an export can be: a strip of a picture is held to 4 to 1)
    let held = min(4, max(0.28, a))
    if held > 16.0 / 9 { return .init(width: 1920, height: even(1920 / held)) }
    return held >= 1 ? .init(width: even(1080 * held), height: 1080) : .init(width: 1080, height: even(1080 / held))
  }

  /// The edit turned to another shape. There are two ways the rest follows (`rule`):
  ///
  /// `.fill`, Auto reframe's ✓. Each clip gets the edit's usual fit for the new shape: one with no crop is still the
  /// centred fill; one cropped to fill the old shape (the AI's framing, or a crop by hand) fills the new one round the
  /// same middle (from its clip's upright size in `frames`; unknown, the centred fill); one cropped to another shape on
  /// purpose keeps its bars; an Auto reframe follows its person in the new shape. Texts and stickers keep their place as
  /// shares of the frame and their size against its shorter side, so a caption at the bottom stays at the bottom and
  /// reads the same size.
  ///
  /// `.whole`, Aspect ratio's pick. Each clip sits whole in the new frame with the background round it (bars), never
  /// cropped to fill, at the size its Transform gives it against fitting whole: a clip nobody cropped shows all of its
  /// picture (its size from `frames`; one whose size isn't known stays the centred fill), and a crop someone set is kept
  /// and shown whole. Texts, stickers and captions keep their share of the frame's width and their middle's place. A clip
  /// of the edit's own shape, a text and a sticker are exactly as they were after a shape and back.
  ///
  /// Either way a Transform's move keeps its share of the frame. `name`: what the Ratio panel's tile calls the shape when
  /// that isn't its own name ("Original"). False when nothing changes (already that shape, under that name).
  @discardableResult
  public mutating func setShape(_ to: Shape, frames: [String: CGSize] = [:], rule: ShapeRule = .fill, name: String? = nil) -> Bool {
    guard to.width > 1, to.height > 1 else { return false }
    guard to != shape else {
      // the shape it has, picked under another name (Original, when the first clip's shape is the edit's): the name alone
      guard rule == .whole, name != shapeName else { return false }
      shapeName = name
      return true
    }
    let from = shape
    let sx = Double(to.width) / Double(from.width), sy = Double(to.height) / Double(from.height)
    let short = Double(min(to.width, to.height)) / Double(min(from.width, from.height))
    let type = rule == .whole ? sx : short              // what a text's size follows: the frame's width, or its shorter side
    texts = texts.map { t in
      var m = t
      let tall = Double(max(1, t.lines.count)) * 1.32           // (its height, in sizes: the label's line height)
      m.size = (t.size * type * 10).rounded() / 10
      let top = (t.top + tall * t.size / 2) * sy - tall * m.size / 2
      // (by the width it may run off the top; kept as it lands, a thousandth only when it's on one, so it comes back
      // exactly where it was)
      let near = (top * 1000).rounded() / 1000
      m.top = rule == .whole ? (abs(top - near) < 1e-7 ? near : top) : Self.round(max(0, top))
      m.x = t.x.map { ($0 * sx * 10).rounded() / 10 }
      m.keyframes = t.keyframes.map { k in
        var k = k
        let was = k.zoom ?? t.size, now = min(Self.largestText, max(0, (was * type * 10).rounded() / 10))   // (a keyframed text's size range)
        if k.zoom != nil { k.zoom = now }
        if let y = k.y {
          let top = (y + tall * was / 2) * sy - tall * now / 2, near = (top * 1000).rounded() / 1000
          k.y = rule == .whole ? (abs(top - near) < 1e-7 ? near : top) : Self.round(max(0, top))
        }
        k.x = k.x.map { ($0 * sx * 10).rounded() / 10 }
        return k
      }
      return m
    }
    // (a sticker's and an overlay's size is a share of the width already: by the width, it's left as it is)
    if rule == .fill {
      overlays = overlays.map { o in
        var m = o
        m.size = (o.size * short / sx * 10_000).rounded() / 10_000
        m.keyframes = o.keyframes.map { k in var k = k; k.zoom = k.zoom.map { ($0 * short / sx * 10_000).rounded() / 10_000 }; return k }
        return m
      }
      clipOverlays = clipOverlays.map { o in
        var m = o
        m.size = min(Self.largestZoom, (o.size * short / sx * 10_000).rounded() / 10_000)       // (never past what the box allows)
        m.keyframes = Keyframes.tidy(o.keyframes.map { k in var k = k; k.zoom = k.zoom.map { min(Self.largestZoom, ($0 * short / sx * 1_000_000).rounded() / 1_000_000) }; return k })
        return m
      }
    }
    // a place scaled as it is, never rounded (there and back to a shape comes back exactly where it was): a value that
    // lands within a ten-millionth of a thousandth, where the editor keeps places, is that thousandth
    func scaled(_ v: Double, _ k: Double) -> Double {
      let w = v * k, r = (w * 1000).rounded() / 1000
      return abs(w - r) < 1e-7 ? r : w
    }
    func moved(_ t: EditDocument.PieceTransform?) -> EditDocument.PieceTransform? {
      guard var t else { return nil }
      t.x = t.x.map { scaled($0, sx) }; t.y = t.y.map { scaled($0, sy) }
      return t.isEmpty ? nil : t
    }
    for i in pieces.indices {
      pieces[i].transform = moved(pieces[i].transform)
      // its keyframes' places too, as its own Transform's: the same motion in the new shape (sizes and turns as they are)
      pieces[i].keyframes = pieces[i].keyframes.map { k in
        var m = k
        m.x = k.x.map { scaled($0, sx) }; m.y = k.y.map { scaled($0, sy) }
        return m
      }
      if var c = pieces[i].changeBG, c.transform != nil { c.transform = moved(c.transform); pieces[i].changeBG = c }
      switch rule {
      case .fill: refitCrop(i, from: from, to: to, frame: frames[pieces[i].clip])
      case .whole: keepCrop(i, to: to, frame: frames[pieces[i].clip])
      }
    }
    captionEdits.reshape(sx: sx, sy: sy, short: type)
    shape = to
    shapeSet = true
    shapeRule = rule
    shapeName = rule == .whole ? name : nil
    shapeType *= type
    if abs(shapeType - 1) < 1e-9 { shapeType = 1 }      // (back where it began)
    return true
  }

  /// Piece i's crop under the `.whole` rule: nothing is cropped to fill. A clip with no crop shows the centred box of the
  /// edit's shape, which is all of it only while the two are the same shape: in any other frame it gets its whole picture
  /// as its crop, and so sits whole with bars. Back in a frame of its own shape, a crop that is the whole picture is no
  /// crop again. A crop someone set is kept as it is. A photo with no crop is whole in any frame, an Auto reframe follows
  /// its person in the new shape, and a clip whose size isn't known here keeps none: all left as they are.
  private mutating func keepCrop(_ i: Int, to: Shape, frame: CGSize?) {
    guard !pieces[i].photo, pieces[i].reframe == nil, let frame, frame.width > 0, frame.height > 0 else { return }
    let whole = CGRect(origin: .zero, size: frame)
    let fills = Framing.fills(whole, CGSize(width: to.width, height: to.height))
    if let c = pieces[i].crop?.cg {
      let all = abs(c.minX) < 0.02 && abs(c.minY) < 0.02 && abs(c.width - frame.width) < 0.02 && abs(c.height - frame.height) < 0.02
      // (not one Auto reframe's ✓ refitted from the person's own crop: that is how it finds its way back to it)
      if all && fills && pieces[i].tilt == 0 && pieces[i].ownCrop == nil { pieces[i].crop = nil }
    } else if !fills {
      pieces[i].crop = EditDocument.Rect(whole)
    }
  }

  /// Piece i's crop in the edit's new shape. What it starts from is the crop the person set (`ownCrop`, while its refit
  /// is still what the piece shows), else the crop as it is. One of another shape than the edit on purpose keeps its
  /// bars; one made to fill it fills the new shape round the same middle, zoomed in as much (a crop at half the width of
  /// the largest box stays at half), moved back inside the picture if it must be. Back in the shape it was set in, it's
  /// the person's own again, exactly. A clip whose size can't be read here (not on this device) is left as it is.
  private mutating func refitCrop(_ i: Int, from: Shape, to: Shape, frame: CGSize?) {
    guard let c = pieces[i].crop, let frame, frame.width > 0, frame.height > 0 else { return }
    var base = (rect: c.cg, shape: from)
    if let own = pieces[i].ownCrop {
      let ownShape = Shape(width: own.width, height: own.height)
      let shown = Self.refit(own.rect, from: ownShape, to: from, frame: frame)
      if abs(shown.minX - c.x) <= 1.5, abs(shown.minY - c.y) <= 1.5, abs(shown.width - c.w) <= 1.5, abs(shown.height - c.h) <= 1.5 { base = (own.rect, ownShape) }
    }
    guard Framing.fills(base.rect, CGSize(width: base.shape.width, height: base.shape.height)) else { pieces[i].ownCrop = nil; return }
    if to == base.shape {
      pieces[i].crop = EditDocument.Rect(base.rect); pieces[i].ownCrop = nil
    } else {
      let r = Self.refit(base.rect, from: base.shape, to: to, frame: frame)
      pieces[i].crop = EditDocument.Rect(x: r.minX.rounded(), y: r.minY.rounded(), w: r.width.rounded(), h: r.height.rounded())
      pieces[i].ownCrop = EditDocument.OwnCrop(x: base.rect.minX, y: base.rect.minY, w: base.rect.width, h: base.rect.height,
                                               width: base.shape.width, height: base.shape.height)
    }
  }

  /// A crop made for `from` as it is in `to`: the same middle, zoomed in as much against the largest box of each shape,
  /// inside the picture.
  public static func refit(_ crop: CGRect, from: Shape, to: Shape, frame: CGSize) -> CGRect {
    let fillFrom = Framing.centred(frame, aspect: from.aspect).size, fillTo = Framing.centred(frame, aspect: to.aspect).size
    let zoom = min(1, max(0.01, crop.width / max(1, fillFrom.width)))
    return AutoReframe.placed(CGSize(width: fillTo.width * zoom, height: fillTo.height * zoom), at: CGPoint(x: crop.midX, y: crop.midY), in: frame)
  }

  /// The edit as its captions are drawn from it (CaptionDeriver does the same):
  /// with `format.textScale` "short" (its shape changed in the editor), captions with no size get the style's own size
  /// (`styleSize`, px of a 1080-wide frame) against the frame's shorter side, as the runtime reads it, so picking a style
  /// or turning captions on later doesn't make them grow with a wide frame. A line with a style of its own and no size
  /// takes the captions' size, as the runtime has it, so it follows. Anything else as it is.
  public static func captionsForDrawing(_ edit: [String: Any], styleSize: (String) -> Double?) -> [String: Any] {
    let f = (edit["format"] as? [String: Any]) ?? [:]
    guard f["textScale"] as? String == "short", var c = edit["captions"] as? [String: Any], c["off"] as? Bool != true else { return edit }
    let W = num(f["width"]) ?? num(f["w"]) ?? 1080, H = num(f["height"]) ?? num(f["h"]) ?? 1920
    guard W > 0, H > 0 else { return edit }
    let short = min(W, H)
    guard c["size"] == nil, let style = c["style"] as? String, style != "none", let s = styleSize(style) else { return edit }
    c["size"] = s * short / W
    var out = edit
    out["captions"] = c
    return out
  }

  /// The cover in the edit's new shape: its layers keep their place, and their size follows the timeline's stickers'
  /// and texts' (a layer's size is a share of the width). `type`: how many times bigger type is since the cover was made
  /// (the cut's `shapeType`); nil, Auto reframe's rule for this one change, the same size against the frame's shorter side.
  public static func reshaped(_ cover: Cover, from: Shape, to: Shape, type: Double? = nil) -> Cover {
    let sx = Double(to.width) / Double(from.width)
    let short = type ?? Double(min(to.width, to.height)) / Double(min(from.width, from.height))
    guard abs(short / sx - 1) > 1e-9 else { return cover }      // (by the width alone, a share of the width is what it keeps)
    var c = cover
    c.layers = cover.layers.map { l in var m = l; m.size = (l.size * short / sx * 10_000).rounded() / 10_000; return m }
    return c
  }

  /// The edit's own parts that the cut doesn't hold, moved to the new shape as `setShape` moves the rest: its format, and
  /// what's placed in the frame's pixels (B-roll and speaker boxes, effects' boxes, freezes' cameras, the captions'
  /// height) keeping their shares of the frame.
  /// `type`: how many times bigger type is (the cut's `shapeType`); nil, the rule's own factor for this one change.
  static func reshape(_ out: inout [String: Any], from: Shape, to: Shape, rule: ShapeRule = .fill, type: Double? = nil) {
    var f = (out["format"] as? [String: Any]) ?? [:]
    f["w"] = nil; f["h"] = nil
    f["width"] = to.width; f["height"] = to.height
    if f["fps"] == nil { f["fps"] = 30 }
    // captions with the style's own size drawn against the shorter side (captionsForDrawing). By the Ratio panel's rule
    // they follow the frame's width, which is how the runtime draws them with nothing written: an edit that already has
    // it (its shape was changed by Auto reframe before) keeps it.
    if rule == .fill { f["textScale"] = "short" }
    out["format"] = f
    let sx = Double(to.width) / Double(from.width), sy = Double(to.height) / Double(from.height)
    func scaled(_ v: Any?) -> Any? {
      guard var b = v as? [String: Any] else { return v }
      for (k, s) in [("x", sx), ("w", sx), ("y", sy), ("h", sy)] { if let n = num(b[k]) { b[k] = (n * s * 10).rounded() / 10 } }
      return b
    }
    for key in ["broll", "frames", "effects"] {
      guard let list = out[key] as? [[String: Any]] else { continue }
      out[key] = list.map { d in var d = d; if d["box"] != nil { d["box"] = scaled(d["box"]) }; return d }
    }
    // a freeze's camera (a still's pixel (0, 0) lands at x, y, scaled by `scale`): the same point of the still in the
    // frame's middle, as much bigger as fills the new frame the way it filled the old one
    let grow = max(sx, sy), W = Double(from.width), H = Double(from.height), W2 = Double(to.width), H2 = Double(to.height)
    func camera(_ v: Any?) -> Any? {
      guard var c = v as? [String: Any], let x = num(c["x"]), let y = num(c["y"]), let k = num(c["scale"]), k > 0 else { return v }
      let mid = ((W / 2 - x) / k, (H / 2 - y) / k), k2 = k * grow
      c["scale"] = (k2 * 10_000).rounded() / 10_000
      let nx = (W2 / 2 - mid.0 * k2) * 10
      let ny = (H2 / 2 - mid.1 * k2) * 10
      c["x"] = nx.rounded() / 10
      c["y"] = ny.rounded() / 10
      return c
    }
    // the AI's graphics blocks: their place in the frame's pixels keeps its share, their type its size as the
    // timeline's texts' (against the shorter side, or the frame's width by the Ratio panel's rule)
    // (one change by one rule is that rule's own factor, to the last digit: only a path of both rules needs the cut's)
    let direct = rule == .whole ? sx : Double(min(to.width, to.height)) / Double(min(from.width, from.height))
    let short = type.flatMap { abs($0 / direct - 1) < 1e-9 ? nil : $0 } ?? direct
    if let list = out["blocks"] as? [[String: Any]] {
      out["blocks"] = list.map { d in
        var d = d
        // (the runtime's own places for one left without them are on a 1920-high frame: written in at the new frame's
        // share, in whole pixels, so a later change of frame can find them)
        var given: Set<String> = []
        if d["top"] == nil, let t = d["type"] as? String, let base = ["text": 1180.0, "title": 260, "card": 1080, "chips": 1460][t] { d["top"] = (base * Double(to.height) / 1920).rounded(); given.insert("top") }
        if d["y"] == nil, d["type"] as? String == "image" { d["y"] = (280 * Double(to.height) / 1920).rounded(); given.insert("y") }
        for (k, s) in [("top", sy), ("x", sx), ("y", sy), ("w", sx), ("h", sy)] where !given.contains(k) { if let n = num(d[k]) { d[k] = (n * s * 10).rounded() / 10 } }
        if let n = num(d["size"]) { d["size"] = (n * short * 10).rounded() / 10 }
        if d["box"] != nil { d["box"] = scaled(d["box"]) }
        return d
      }
    }
    if let list = out["freezes"] as? [[String: Any]] {
      out["freezes"] = list.map { d in
        var d = d
        for k in ["cameraFrom", "cameraTo"] where d[k] != nil { d[k] = camera(d[k]) }
        if let y = num(d["focusY"]) { d["focusY"] = (y * sy).rounded() }
        return d
      }
    }
    // (captions.top moves with the captions' other places, in CaptionEdits.reshape)
  }
}

// MARK: Typography (Typography.swift): editing a text's type and its words styled on their own

extension TimelineCut {
  /// The whole text's type changed (Bold italic, Spacing, Curve); an empty one comes off.
  public mutating func setTypography(_ i: Int, _ change: (inout EditDocument.Typography) -> Void) {
    guard texts.indices.contains(i) else { return }
    var t = texts[i].typography ?? EditDocument.Typography()
    change(&t)
    texts[i].typography = t.isEmpty && (t.runs ?? []).isEmpty ? nil : t
    texts[i].template = nil
  }

  /// Some letters of a text styled on their own (Edit style): `range` counts characters through the text's lines joined
  /// with a new line. The style goes on each line's part of it, over what was there.
  public mutating func styleWords(_ i: Int, _ range: Range<Int>, _ change: (inout EditDocument.Typography.Run) -> Void) {
    guard texts.indices.contains(i), !range.isEmpty else { return }
    let parts = Self.lineParts(texts[i].lines, range)
    guard !parts.isEmpty else { return }
    var t = texts[i].typography ?? EditDocument.Typography()
    var runs = t.runs ?? []
    for p in parts {
      // the letters cut where what's on them changes, each piece's own style kept under the change
      var edges = Set([p.from, p.to])
      for r in runs where r.line == p.line {
        if r.from > p.from && r.from < p.to { edges.insert(r.from) }
        if r.to > p.from && r.to < p.to { edges.insert(r.to) }
      }
      let cuts = edges.sorted()
      var made: [EditDocument.Typography.Run] = []
      for (a, b) in zip(cuts, cuts.dropFirst()) {
        var r = runs.last { $0.line == p.line && $0.from <= a && a < $0.to } ?? EditDocument.Typography.Run(line: p.line, from: a, to: b)
        r.line = p.line; r.from = a; r.to = b
        change(&r)
        if !r.isPlain { made.append(r) }
      }
      runs = Self.cutOut(runs, line: p.line, p.from..<p.to) + made
    }
    t.runs = runs.isEmpty ? nil : runs.sorted { ($0.line, $0.from) < ($1.line, $1.from) }
    texts[i].typography = t.isEmpty && (t.runs ?? []).isEmpty ? nil : t
    texts[i].template = nil
  }

  /// What a run of `range` (through the lines joined with a new line) says, for the panel to show: nil for none.
  public func wordStyle(_ i: Int, _ range: Range<Int>) -> EditDocument.Typography.Run? {
    texts.indices.contains(i) ? wordStyleOf(texts[i], range) : nil
  }
  /// The same for a text on the timeline or a draft.
  public func wordStyleOf(_ t: TextItem, _ range: Range<Int>) -> EditDocument.Typography.Run? {
    guard let p = Self.lineParts(t.lines, range).first else { return nil }
    return t.typography?.style(line: p.line, at: p.from)
  }
  /// Where character `i` of the field's words (`typed`, as typed: blank lines and spaces round the lines kept) falls in
  /// the text's lines joined with a new line (textLines' trimmed lines).
  public static func joinedOffset(in typed: String, _ i: Int) -> Int {
    var done = 0, out = 0, kept = 0
    for raw in typed.components(separatedBy: .newlines) {
      let n = raw.count, trimmed = raw.trimmingCharacters(in: .whitespaces)
      let lead = raw.prefix { $0 == " " || $0 == "\t" }.count
      if !trimmed.isEmpty {
        if i <= done + n { return out + (kept > 0 ? 1 : 0) + min(max(0, i - done - lead), trimmed.count) }
        out += (kept > 0 ? 1 : 0) + trimmed.count
        kept += 1
      } else if i <= done + n { return out }
      done += n + 1
    }
    return out
  }

  public mutating func setTextCase(_ i: Int, _ kind: String, range: Range<Int>? = nil) {
    guard texts.indices.contains(i) else { return }
    func cased(_ s: String) -> String {
      switch kind {
      case "upper": return s.uppercased()
      case "lower": return s.lowercased()
      default: return s.capitalized
      }
    }
    var lines = texts[i].lines
    if let range {
      for p in Self.lineParts(lines, range) {
        // cased as part of its whole line (a word's first letter is the line's), the selected letters taken from it
        let chars = Array(lines[p.line]), whole = Array(cased(lines[p.line]))
        guard whole.count == chars.count else { continue }          // (a letter that becomes two would move the styles)
        lines[p.line] = String(chars[..<p.from]) + String(whole[p.from..<p.to]) + String(chars[p.to...])
      }
    } else {
      lines = lines.map { l in let c = cased(l); return c.count == l.count ? c : l }
    }
    texts[i].lines = lines
  }

  /// Each line's letters inside `range`, which counts through the lines joined with a new line.
  static func lineParts(_ lines: [String], _ range: Range<Int>) -> [(line: Int, from: Int, to: Int)] {
    var start = 0, out: [(Int, Int, Int)] = []
    for (n, l) in lines.enumerated() {
      let end = start + l.count
      let a = max(range.lowerBound, start), b = min(range.upperBound, end)
      if a < b { out.append((n, a - start, b - start)) }
      start = end + 1
    }
    return out
  }

  /// The runs with `cut` taken out of `line`'s (a run across it keeps what's either side).
  static func cutOut(_ runs: [EditDocument.Typography.Run], line: Int, _ cut: Range<Int>) -> [EditDocument.Typography.Run] {
    runs.flatMap { r -> [EditDocument.Typography.Run] in
      guard r.line == line, r.from < cut.upperBound, cut.lowerBound < r.to else { return [r] }
      var out: [EditDocument.Typography.Run] = []
      if r.from < cut.lowerBound { var a = r; a.to = cut.lowerBound; out.append(a) }
      if cut.upperBound < r.to { var b = r; b.from = cut.upperBound; out.append(b) }
      return out
    }
  }

  /// The words changed (typed): each line's runs stay on the letters they were on while the line is the same, and are
  /// kept inside a changed line's length; runs on a line that's gone go.
  static func keepRuns(_ t: EditDocument.Typography?, from old: [String], to new: [String]) -> EditDocument.Typography? {
    guard var t, let runs = t.runs else { return t }
    // where each old line went: the same words on a line of their own first, then a changed line where it was
    var went: [Int: Int] = [:], taken = Set<Int>()
    for (o, words) in old.enumerated() {
      if let n = new.indices.first(where: { !taken.contains($0) && new[$0] == words && (new.count == old.count ? $0 == o : true) })
          ?? new.indices.first(where: { !taken.contains($0) && new[$0] == words }) {
        went[o] = n; taken.insert(n)
      }
    }
    if new.count == old.count { for o in old.indices where went[o] == nil && !taken.contains(o) { went[o] = o; taken.insert(o) } }
    t.runs = runs.compactMap { r in
      guard let n = went[r.line], old.indices.contains(r.line) else { return nil }
      let was = Array(old[r.line]), now = Array(new[n])
      var r = r
      r.line = n
      guard was != now else { return r }
      // the letters before and after what was typed stay; a run in the typed part keeps to its edges
      var head = 0
      while head < min(was.count, now.count), was[head] == now[head] { head += 1 }
      var tail = 0
      while tail < min(was.count, now.count) - head, was[was.count - 1 - tail] == now[now.count - 1 - tail] { tail += 1 }
      let shift = now.count - was.count
      // a run's start before the typing stays, after it moves with it, inside it goes to where the typing began; its end
      // inside the typing takes in what was typed
      func start(_ i: Int) -> Int { i < head ? i : i >= was.count - tail ? i + shift : head }
      func end(_ i: Int) -> Int { i <= head ? i : i >= was.count - tail ? i + shift : now.count - tail }
      r.from = max(0, start(r.from)); r.to = min(now.count, end(r.to))
      return r.to > r.from ? r : nil
    }
    if t.runs?.isEmpty == true { t.runs = nil }
    return t.isEmpty && t.runs == nil ? nil : t
  }
}

