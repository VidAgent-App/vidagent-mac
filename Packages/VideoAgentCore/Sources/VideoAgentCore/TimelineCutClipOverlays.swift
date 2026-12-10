// The clip overlay lane: a video or photo on a lane of its own under the main track, drawn over the main clip in a box
// that's moved, sized and turned on the preview, for as long as its block runs. Its sound plays with the video's. The
// lane's blocks are added at the playhead, dragged along it, trimmed at either end (a video no further than its footage
// goes), split and deleted; they stay on their footage as the main track's clips change (TimelineCut.soundsFollow). One
// longer than what's left of the main track keeps its length and runs past its end: the video gets longer
// (TimelineCut.videoLength), the edit's background behind it after the last clip. Saved as the edit's `clipOverlays`
// (EditDocument.ClipOverlay). Blend (how one mixes with the picture under it) and its strength are set here too, and the
// rest of its tools, each a piece's own on the overlay's settings: Opacity, Animations, Speed, Duplicate, Replace,
// Mirror and Rotate, Adjust and Filters, Crop and Mask. Several at once. The edit's list is the overlays back to front: a
// later one is drawn in front, in the preview and the saved video alike. The lane shows that order, the lower the row the
// further in front: an overlay sits one row under the lowest of those behind it that it overlaps in time, and on the
// first row when it overlaps none (clipOverlayRows). So the rows aren't saved: they're read off the order, and the same
// list always draws the same picture. A new overlay lands on the first row with room at its
// moment (behind what's on the rows under it); a block dragged to another row goes in front of what's above it there and
// behind what's below; Layers moves one to the front or the back of them all. A block slid or trimmed keeps the row it's
// on while that row has room where it now is, and otherwise takes the next row down, the others staying put
// (settleClipOverlay). No more than `clipOverlaysAtOnce` show at the same moment, `clipOverlayVideosAtOnce` of them
// videos.
import Foundation

extension TimelineCut {
  /// How big a new overlay is: a little smaller than the frame: 94% of its width. Overlays already in an edit keep
  /// the size they were saved with.
  public static let clipOverlayStart = 0.94
  /// A UI test's own starting size, in place of `clipOverlayStart` (the app's DEBUG `-uiTestOverlayStart`): nil in use.
  nonisolated(unsafe) public static var clipOverlayStartForTests: Double?

  /// The most overlay videos that show at the same moment: as many as overlays of any kind. Each one is a decoder open
  /// while it plays and while the video saves, beside the main clip's (a save with more than three readers at a moment
  /// is made by one worker, ChunkedRender.workers).
  public static var clipOverlayVideosAtOnce: Int { clipOverlayVideosForTests ?? deviceOverlayVideos }
  public static let deviceOverlayVideos = overlayVideos(memory: ProcessInfo.processInfo.physicalMemory)
  public static let clipOverlayVideosAnywhere = 6
  public static func overlayVideos(memory: UInt64) -> Int { memory >= 7_000_000_000 ? clipOverlaysAtOnce : clipOverlayVideosAnywhere }
  /// A test's own number, in place of that (the package's tests, written for six; the app's DEBUG
  /// `-uiTestOverlayVideos`): nil in use.
  nonisolated(unsafe) public static var clipOverlayVideosForTests: Int?
  /// The most overlays, videos and photos together, that show at the same moment: a photo needs no decoder, so photos
  /// go past the videos' limit. Adding, duplicating, sliding, trimming or slowing one so that more would show is
  /// refused, judged where that overlay is. An edit that already has more somewhere (another build's, or the main track cut shorter under them) opens and
  /// saves as it is, and isn't made worse.
  public static let clipOverlaysAtOnce = 12

  /// How many show at a moment, or at most over a stretch: all of them, and the videos among them.
  public struct ClipOverlaysShowing: Equatable, Sendable {
    public var all = 0, videos = 0
    public init(all: Int = 0, videos: Int = 0) { self.all = all; self.videos = videos }
  }

  static func clipOverlaysOverlap(_ a: ClipOverlayItem, _ b: ClipOverlayItem) -> Bool { a.from < b.to - 1e-9 && b.from < a.to - 1e-9 }

  /// How many overlays show at timeline second `t` (`videos`: only the videos among them).
  func clipOverlaysShowing(at t: Double, videos: Bool = false) -> Int {
    clipOverlays.filter { $0.from <= t + 1e-9 && t < $0.to - 1e-9 && (!videos || !$0.photo) }.count
  }
  /// The most overlays showing at one moment (it's reached at some overlay's start).
  public var clipOverlayPeak: Int { clipOverlays.map { clipOverlaysShowing(at: $0.from) }.max() ?? 0 }
  /// The most overlay videos showing at one moment.
  public var clipOverlayVideoPeak: Int { clipOverlays.map { clipOverlaysShowing(at: $0.from, videos: true) }.max() ?? 0 }
  /// The most showing at one moment of overlay i's own stretch, itself among them (reached at its start, or at the
  /// start of one that begins during it): all of them, and the videos.
  func clipOverlaysShowing(with i: Int) -> ClipOverlaysShowing {
    let me = clipOverlays[i]
    let moments = [me.from] + clipOverlays.map(\.from).filter { $0 > me.from + 1e-9 && $0 < me.to - 1e-9 }
    return ClipOverlaysShowing(all: moments.map { clipOverlaysShowing(at: $0) }.max() ?? 0,
                               videos: moments.map { clipOverlaysShowing(at: $0, videos: true) }.max() ?? 0)
  }
  /// Whether overlay i, where it now is, shows with no more than can show at once (all of them, and the videos), or
  /// with no more than `before` (what it showed with where it was: an edit that came with more isn't made worse).
  public func clipOverlayFits(_ i: Int, was before: ClipOverlaysShowing = .init()) -> Bool {
    let now = clipOverlaysShowing(with: i)
    return now.all <= max(Self.clipOverlaysAtOnce, before.all) && now.videos <= max(Self.clipOverlayVideosAtOnce, before.videos)
  }

  /// A name for a new overlay (ClipOverlayItem.tag).
  public var freshClipOverlayTag: ClipOverlayTag { ClipOverlayTag((clipOverlays.map(\.tag.value).max() ?? -1) + 1) }

  /// A video (`length` its footage's) or a photo (on screen `length` seconds) laid over the main track from `from`, in
  /// the middle of the frame and a little smaller than it (`aspect`: its width over its height, upright): its index, nil
  /// for none. All of it: longer than what's left, it runs past the main track's end and the video gets longer. It lands
  /// on the first row with room at its moment: in front of the overlays on the rows above it there, behind any on the
  /// rows below. Nil too when as many as can show at once (`clipOverlaysAtOnce`) already do somewhere in its stretch. A
  /// video can bring only `part` of its footage; its ends pull back out to the rest. (`startShare`: the desktop's own
  /// starting share of the fitted size, 1 there; nil is `clipOverlayStart`.)
  public mutating func addClipOverlay(_ clip: String, length: Double, photo: Bool, aspect: Double = 1, at from: Double, part: ClosedRange<Double>? = nil, startShare: Double? = nil) -> Int? {
    let (a, b) = photo ? (0, Self.round(length)) : Self.part(part, of: length)
    guard aspect > 0, aspect.isFinite, let (start, shown) = clipOverlayStretch(length: b - a, at: from) else { return nil }
    let size = clipOverlayStartSize(aspect: aspect, share: startShare)
    var item = ClipOverlayItem(clip: clip, a: a, b: Self.round(a + shown), from: start, x: 0.5, y: 0.5, size: size, photo: photo)
    item.tag = freshClipOverlayTag
    let rowsNow = clipOverlayRows
    clipOverlays.append(item)
    guard clipOverlayFits(clipOverlays.count - 1) else { clipOverlays.removeLast(); return nil }   // (nothing else changed)
    if !photo { sourceLength[clip] = max(sourceLength[clip] ?? 0, length) }
    return seatClipOverlay(clipOverlays.count - 1, wanting: 0, among: rowsNow + [0])
  }

  /// Where an overlay `length` seconds long added at `from` would start and how long it would show: from there (no later
  /// than the video's end), all of it. Nil with no main track to lay it over, or no length. It starts a thousandth at or
  /// before `from`, never after it: the preview shows an overlay from its start, so one added at the playhead and
  /// starting a hair after it wasn't on the picture until the playhead moved, its box drawn over nothing
  /// (a text's start is kept the same way: draftText).
  func clipOverlayStretch(length: Double, at from: Double) -> (start: Double, shown: Double)? {
    guard duration >= Self.shortest, length >= Self.shortest - 1e-9, length.isFinite, from.isFinite else { return nil }
    return (Self.roundDown(min(max(0, from), videoLength)), Self.round(length))
  }

  /// Where the video ends without overlay `i`: the main track's end, or another overlay's past it. The latest an overlay
  /// can be slid to start (it doesn't start a stretch of nothing beyond everything else).
  func videoLength(without i: Int) -> Double {
    max(clipOverlays.indices.reduce(duration) { $1 == i ? $0 : max($0, clipOverlays[$1].to) }, textsEnd, tracksEnd)
  }

  /// Whether an overlay added there would be one more than can show at once: what addClipOverlay refuses for (and not
  /// for anything else), so the editor can say why.
  /// (`photo`: a photo counts only against all of them; a video against the videos too.)
  public func clipOverlaysFull(adding length: Double, at from: Double, photo: Bool = false) -> Bool {
    guard let (start, shown) = clipOverlayStretch(length: length, at: from) else { return false }
    let moments = [start] + clipOverlays.map(\.from).filter { $0 > start + 1e-9 && $0 < start + shown - 1e-9 }
    return moments.contains { clipOverlaysShowing(at: $0) >= Self.clipOverlaysAtOnce || (!photo && clipOverlaysShowing(at: $0, videos: true) >= Self.clipOverlayVideosAtOnce) }
  }

  /// How wide a new overlay starts (a share of the frame's width): a little smaller than the frame, as wide as fits with
  /// its height inside the same share of the frame's (`aspect`: its width over its height, as shown). Transform's
  /// Advanced Reset puts it back to this.
  /// (`share`: the desktop's own share of the fitted size; a UI test's starting size still wins over it.)
  public func clipOverlayStartSize(aspect: Double, share: Double? = nil) -> Double {
    let start: Double = Self.clipOverlayStartForTests ?? share ?? Self.clipOverlayStart
    return ((start * clipOverlayFitSize(aspect: aspect)) * 10_000).rounded() / 10_000
  }

  /// How wide an overlay is when it just fits inside the frame (a share of the frame's width): the whole width, or
  /// less when its height is what fills the frame. What the desktop's Scale calls 100%.
  public func clipOverlayFitSize(aspect: Double) -> Double {
    let frame = Double(shape.width) / Double(max(1, shape.height))
    return min(1, max(0.0001, aspect) / frame)
  }

  /// Where a clip overlay sits on the frame.
  public mutating func placeClipOverlay(_ i: Int, x: Double, y: Double, size: Double, rotate: Double) {
    guard clipOverlays.indices.contains(i), x.isFinite, y.isFinite, size.isFinite, rotate.isFinite else { return }
    clipOverlays[i].x = x; clipOverlays[i].y = y
    clipOverlays[i].size = min(Self.largestZoom, max(0.05, size))
    clipOverlays[i].rotate = abs(rotate) < 0.05 ? nil : rotate
  }

  /// A clip overlay slid along its lane, whole: past the main track's end too (the video gets longer), starting no later
  /// than where the video ends without it. Its place in the order isn't changed here (settleClipOverlay gives it its row
  /// afterwards). False, and nothing moved, when that would put more on screen at once than can show.
  @discardableResult public mutating func moveClipOverlay(_ i: Int, to from: Double, allowGapPastEnd: Bool = false) -> Bool {
    guard clipOverlays.indices.contains(i), from.isFinite else { return false }
    let before = clipOverlaysShowing(with: i), was = clipOverlays[i]
    let maxStart = allowGapPastEnd ? max(videoLength(without: i), was.from) + 3600 : videoLength(without: i)
    clipOverlays[i].from = Self.round(min(max(0, from), maxStart))
    clipOverlayOnFrames(i)
    if !clipOverlayFits(i, was: before) { clipOverlays[i] = was; return false }
    return true
  }

  /// Advances a video clip overlay's leading footage `a` by `trimSeconds` and anchors it at timeline 0
  /// (used by negative-lag multi-cam sync so V2 stays frame-locked when its camera started rolling before `t = 0`).
  @discardableResult public mutating func slipClipOverlayStartToZero(_ i: Int, trimSeconds: Double) -> Bool {
    guard clipOverlays.indices.contains(i), !clipOverlays[i].photo, !clipOverlays[i].timed, !clipOverlays[i].reversed,
          trimSeconds > 0, trimSeconds < clipOverlays[i].length - Self.shortest else { return false }
    let before = clipOverlaysShowing(with: i), was = clipOverlays[i]
    clipOverlays[i].a = Self.footage(was.a + trimSeconds * was.speed, was.speed)
    clipOverlays[i].from = 0
    clipOverlayOnFrames(i)
    if clipOverlays[i].length < Self.shortest - 1e-6 || !clipOverlayFits(i, was: before) {
      clipOverlays[i] = was
      return false
    }
    return true
  }

  /// Its start dragged to `from`: later plays less of its start, earlier more (a video no further back than its footage's
  /// first frame; a photo as far as the video's start). False, and nothing changed, when that would put more on screen
  /// at once than can show.
  @discardableResult public mutating func trimClipOverlayStart(_ i: Int, to from: Double) -> Bool {
    guard clipOverlays.indices.contains(i) else { return false }
    let o = clipOverlays[i], before = clipOverlaysShowing(with: i)
    if o.timed {
      // a curve: its edge lands where the curve puts it (and past its old start at the speed the curve had there), its
      // curve cut to the footage left, as a piece's trim cuts it, so every frame left plays exactly as before
      // (its end isn't on a thousandth: the latest start is the last thousandth that leaves the shortest length, as a
      // piece's is floored; and its footage's start is rounded down, so the rounding never makes it shorter than that)
      let earliest = max(0, o.from + o.offset(toFootage: 0))
      let f = min(max(Self.ceilMs(earliest), Self.round(from)), Self.floorMs(o.to - Self.shortest))
      let a = min((max(0, o.footage(atOffset: f - o.from)) * 1_000_000).rounded(.down) / 1_000_000, o.b - 1e-6)
      clipOverlays[i].a = a
      clipOverlays[i].cutTiming(from: o, to: a, o.b)
      // (its end stays where it was: its start is where the footage left begins)
      clipOverlays[i].from = Self.round(max(0, o.to - clipOverlays[i].length))
      if clipOverlays[i].length < Self.shortest - 1e-6 || !clipOverlayFits(i, was: before) { clipOverlays[i] = o; return false }
      return true
    }
    if o.reversed {
      // Reversed: its start shows the end of its footage, so a trim there takes footage off its end (or brings back
      // what's after it, as far as the clip goes), its end staying where it is
      let after = sourceLength[o.clip].map { max(0, $0 - o.b) } ?? 0
      let f = Self.round(min(max(max(0, o.from - after / o.speed), from), o.to - oneFrame))
      clipOverlays[i].b = Self.footage(o.b - (f - o.from) * o.speed, o.speed)
      clipOverlays[i].from = f
      clipOverlays[i].a = Self.footage(max(0, clipOverlays[i].b - (o.to - f) * o.speed), o.speed)
      clipOverlayOnFrames(i, keepingEnd: true)
      if !clipOverlayFits(i, was: before) { clipOverlays[i] = o; return false }
      return true
    }
    let earliest = o.photo ? 0 : max(0, o.from - o.a / o.speed)
    let f = Self.round(min(max(earliest, from), o.to - oneFrame))
    if o.photo { clipOverlays[i].b = Self.round(o.to - f) } else { clipOverlays[i].a = Self.footage(max(0, o.a + (f - o.from) * o.speed), o.speed) }
    // (a photo's seconds start at its left edge: its keyframes stay where they were on it)
    if o.photo { clipOverlays[i].keyframes = Keyframes.shifted(o.keyframes, by: o.from - f) }
    clipOverlays[i].from = f
    // (rounding never lets its end move)
    if !o.photo { clipOverlays[i].b = Self.footage(clipOverlays[i].a + (o.to - f) * o.speed, o.speed) }
    clipOverlayOnFrames(i, keepingEnd: true)
    if !clipOverlayFits(i, was: before) { clipOverlays[i] = o; return false }
    return true
  }

  /// The longest a photo overlay is on screen (its end dragged out past the main track's end makes the video longer;
  /// a video's goes no further than its footage).
  public static let longestPhotoOverlay = 600.0

  /// Its end dragged to `to`: a video no further than its footage goes, a photo no longer than `longestPhotoOverlay`;
  /// past the main track's end it makes the video longer. False, and nothing changed, when that would put more on screen
  /// at once than can show.
  @discardableResult public mutating func trimClipOverlayEnd(_ i: Int, to: Double) -> Bool {
    guard clipOverlays.indices.contains(i), to.isFinite else { return false }
    let o = clipOverlays[i], before = clipOverlaysShowing(with: i)
    if o.timed {
      // a curve: as far as its footage goes through the curve (past its old end at the speed the curve had there), its
      // curve cut to the footage left
      let latest = sourceLength[o.clip].map { o.from + o.offset(toFootage: $0) } ?? Double.infinity
      let t = max(min(latest, to), o.from + Self.shortest)
      // (rounded up, so the rounding never leaves it shorter than the shortest length)
      let b = max(o.a + 1e-6, min(sourceLength[o.clip] ?? .infinity, (o.footage(atOffset: t - o.from) * 1_000_000).rounded(.up) / 1_000_000))
      clipOverlays[i].b = b
      clipOverlays[i].cutTiming(from: o, to: o.a, b)
      if clipOverlays[i].length < Self.shortest - 1e-6 || !clipOverlayFits(i, was: before) { clipOverlays[i] = o; return false }
      return true
    }
    if o.reversed {
      // reversed: its end shows the start of its footage, so a trim there takes footage off its start (or brings back
      // what's before it, as far as the clip's first frame)
      let t = max(min(o.from + o.b / o.speed, to), o.from + oneFrame)
      clipOverlays[i].a = Self.footage(max(0, o.b - (t - o.from) * o.speed), o.speed)
      clipOverlayOnFrames(i)
      if !clipOverlayFits(i, was: before) { clipOverlays[i] = o; return false }
      return true
    }
    var latest = o.photo ? o.from + Self.longestPhotoOverlay : Double.infinity
    if !o.photo, let whole = sourceLength[o.clip] { latest = min(latest, o.from + (whole - o.a) / o.speed) }
    let t = max(min(latest, to), o.from + oneFrame)
    clipOverlays[i].b = Self.footage(o.a + (t - o.from) * o.speed, o.speed)
    clipOverlayOnFrames(i)
    if !clipOverlayFits(i, was: before) { clipOverlays[i] = o; return false }
    return true
  }

  /// A clip overlay cut in two at timeline second `t`: the right half's index (it goes straight after the left, so what's
  /// in front stays in front), nil when a half would be too short.
  /// An overlay's zoom inside its box (`innerZoom`) for the two halves of a split `p` of the way along it: a zoom from
  /// one size to another goes on from where it was, each half the part it had ([1, 1.2] split half way: [1, 1.1] and
  /// [1.1, 1.2]); one of more steps is kept whole on each half, which plays all of it over its own length.
  static func splitZoom(_ z: [Double]?, at p: Double) -> ([Double]?, [Double]?) {
    guard let z, z.count == 2 else { return (z, z) }
    let mid = z[0] + (z[1] - z[0]) * min(1, max(0, p)), r = { (v: Double) in (v * 10000).rounded() / 10000 }
    return (EditDocument.ClipOverlay.tidyZoom([z[0], r(mid)]), EditDocument.ClipOverlay.tidyZoom([r(mid), z[1]]))
  }

  public mutating func splitClipOverlay(_ i: Int, at t: Double) -> Int? {
    guard clipOverlays.indices.contains(i) else { return nil }
    let o = clipOverlays[i], cut = o.timed ? Self.round(t) : frameCut(Self.round(t), from: o.from, to: o.to)
    // frame or more however short it is on the timeline, a last frame off a frame's edge)
    let least = o.timed ? Self.shortest : abs(cut - Self.round(t)) > 1e-9 ? 0.001 : oneFrame
    guard cut - o.from >= least - 1e-9, o.to - cut >= least - 1e-9 else { return nil }
    if o.ownEffect != nil, drawnEffects.count >= CreatorEffects.limit { return nil }
    var left = o, right = o
    if o.reversed {
      let s = Self.footage(o.b - (cut - o.from) * o.speed, o.speed)
      guard s > o.a, s < o.b else { return nil }
      left.a = s; right.b = s
      right.from = cut
      right.tag = freshClipOverlayTag
      right.transition = nil                               // (a new join: nothing on it yet)
      right.ownEffect?.id = UUID().uuidString
      left.lift = LiftMark(); right.lift = LiftMark()
      (left.keyframes, right.keyframes) = Keyframes.split(o.keyframes, at: s, reversed: true, rest: o.keyframeRest, a: o.a, b: o.b, fine: true)
      (left.innerZoom, right.innerZoom) = Self.splitZoom(o.innerZoom, at: (cut - o.from) / max(0.001, o.length))
      clipOverlays[i] = left
      clipOverlays.insert(right, at: i + 1)
      settleLayers()
      return i + 1
    }
    // (a curve: the footage showing at the cut, each half keeping its own part of the curve, so the two play exactly as
    // the whole did, as a piece's split)
    left.b = o.timed ? Self.micro(o.source(at: cut)) : Self.footage(o.a + (cut - o.from) * o.speed, o.speed)
    if o.timed {
      guard left.b > o.a, left.b < o.b else { return nil }
      left.cutTiming(from: o, to: o.a, left.b); right.cutTiming(from: o, to: left.b, o.b)
      // (where it's slow, a millionth of footage is several of time: neither half under the shortest length)
      guard left.length >= Self.shortest - 1e-6, right.length >= Self.shortest - 1e-6 else { return nil }
    }
    right.from = cut                                   // (it keeps its origin: what another build wrote on it comes along, as a duplicate's)
    right.tag = freshClipOverlayTag
    right.transition = nil                             // (a new join: nothing on it yet, as a split clip's)
    right.ownEffect?.id = UUID().uuidString
    left.lift = LiftMark(); right.lift = LiftMark()                // (two halves aren't the clip it was)
    // keyframes: each half keeps those on its own footage, with one added at the cut on each side holding the values
    // there, so neither moves differently (a photo's right half counts its seconds from the cut)
    let at = o.photo ? Self.round(cut - o.from) : left.b
    (left.keyframes, right.keyframes) = Keyframes.split(o.keyframes, at: at, reversed: false, rest: o.keyframeRest, a: o.a, b: o.b, fine: true)
    if o.photo { right.keyframes = Keyframes.shifted(right.keyframes, by: -at) }
    if o.photo { right.a = 0; right.b = Self.round(o.to - cut) } else { right.a = left.b }
    (left.innerZoom, right.innerZoom) = Self.splitZoom(o.innerZoom, at: (cut - o.from) / max(0.001, o.length))
    clipOverlays[i] = left
    clipOverlays.insert(right, at: i + 1)
    settleLayers()                                      // (the right half just in front of the left, where it was)
    return i + 1
  }

  @discardableResult public mutating func deleteClipOverlay(_ i: Int) -> Bool {
    guard clipOverlays.indices.contains(i) else { return false }
    let gone = clipOverlays.remove(at: i)
    if let id = gone.id, !clipOverlays.contains(where: { $0.id == id }) { creatorEffects.removeAll { $0.overlayID == id } }
    settleLayers()
    return true
  }

  /// Its volume as the Volume slider has it (0…10, up to +20 dB; 1 as it is), kept as decibels on top of its levelling as a piece's is.
  public mutating func setClipOverlayVolume(_ i: Int, _ volume: Double) {
    guard clipOverlays.indices.contains(i), volume.isFinite else { return }
    let v = min(10, max(0, volume))
    clipOverlays[i].gainDb = abs(v - 1) < 0.005 ? nil : v <= 0.001 ? Self.muted : (20 * log10(v) * 10).rounded() / 10
    if v > 0.001 { clipOverlays[i].preMuteGainDb = nil }
  }
  /// Mutes or unmutes video overlay `i` while preserving custom gain levels across a desktop row Mute/Unmute toggle.
  public mutating func setClipOverlayMuted(_ i: Int, _ muted: Bool) {
    guard clipOverlays.indices.contains(i), !clipOverlays[i].photo else { return }
    if muted {
      let cur = clipOverlays[i].gainDb ?? 0
      if cur > Self.muted { clipOverlays[i].preMuteGainDb = cur }
      clipOverlays[i].gainDb = Self.muted
    } else if let saved = clipOverlays[i].preMuteGainDb {
      clipOverlays[i].gainDb = abs(saved) < 0.05 ? nil : saved
      clipOverlays[i].preMuteGainDb = nil
    } else {
      setClipOverlayVolume(i, 1)
    }
  }
  /// Whether the overlay lane's row `row` is muted: what's on it is silent, and so is whatever comes onto it, until
  /// it's unmuted. Rows from `shown - 1` up count as that one, as the lane shows them.
  public func clipOverlayRowMuted(_ row: Int, shown: Int) -> Bool {
    let rows = clipOverlayRows
    return clipOverlays.indices.contains { clipOverlays[$0].rowMuted && min(rows[$0], shown - 1) == row }
  }
  /// The overlay lane's row muted or unmuted: everything on it, its volumes kept for the unmute (setClipOverlayMuted).
  public mutating func setClipOverlayRowMuted(_ row: Int, _ muted: Bool, shown: Int) {
    let rows = clipOverlayRows
    for j in clipOverlays.indices where min(rows[j], shown - 1) == row {
      clipOverlays[j].rowMuted = muted
      setClipOverlayMuted(j, muted)
    }
  }
  /// After any change: an overlay or a sound that came onto a muted row is muted with it, and one that left it plays
  /// again. `old` is the cut before the change. Which ones moved is told by who they share a row with, so rows
  /// renumbered when one empties (they close up) move nothing. Whether anything changed.
  @discardableResult
  public mutating func settleRowMutes(from old: TimelineCut, overlayRowsShown: Int, trackRowsShown: Int) -> Bool {
    guard clipOverlays.contains(where: \.rowMuted) || tracks.contains(where: \.rowMuted)
      || old.clipOverlays.contains(where: \.rowMuted) || old.tracks.contains(where: \.rowMuted) else { return false }
    let o = Self.rowMutesWanted(oldRows: old.clipOverlayRows.map { min($0, overlayRowsShown - 1) }, oldTokens: old.clipOverlays.map(\.token.id),
                                newRows: clipOverlayRows.map { min($0, overlayRowsShown - 1) }, newTokens: clipOverlays.map(\.token.id),
                                flags: clipOverlays.map(\.rowMuted))
    let t = Self.rowMutesWanted(oldRows: old.trackRows.map { min($0, trackRowsShown - 1) }, oldTokens: old.tracks.map(\.token.id),
                                newRows: trackRows.map { min($0, trackRowsShown - 1) }, newTokens: tracks.map(\.token.id),
                                flags: tracks.map(\.rowMuted))
    var any = false
    for j in clipOverlays.indices where o[j] != clipOverlays[j].rowMuted {
      clipOverlays[j].rowMuted = o[j]
      if o[j] || (clipOverlays[j].gainDb ?? 0) <= Self.muted { setClipOverlayMuted(j, o[j]) }
      any = true
    }
    for j in tracks.indices where t[j] != tracks[j].rowMuted {
      tracks[j].rowMuted = t[j]
      if t[j] || !tracks[j].heard { setTrackMuted(j, t[j]) }
      any = true
    }
    return any
  }
  /// What each item's row mute should be after a change (settleRowMutes). Each row before is followed to the row now
  /// that most of what's still there of it is on (a tie goes to where it would be with the rows that emptied closed up),
  /// so a row renumbered when one under it empties is the same row; an item on the row its old row went to stayed, the
  /// rest moved or are new. A row now is muted when anything that stayed on it is (two rows that met, one of them muted,
  /// are muted), and everything on it takes that; a row nothing stayed on is a new one: not muted.
  static func rowMutesWanted(oldRows: [Int], oldTokens: [UUID], newRows: [Int], newTokens: [UUID], flags: [Bool]) -> [Bool] {
    guard newRows.count == newTokens.count, flags.count == newTokens.count, oldRows.count == oldTokens.count else { return flags }
    let newRow = Dictionary(zip(newTokens, newRows), uniquingKeysWith: { a, _ in a })
    var kept: [Int: [Int]] = [:]                       // an old row: the rows now of what's still there of it
    for (t, r) in zip(oldTokens, oldRows) { if let n = newRow[t] { kept[r, default: []].append(n) } }
    let emptied = Set(oldRows).filter { kept[$0] == nil }
    var follows: [Int: Int] = [:]
    for (r, rows) in kept {
      let counts = Dictionary(rows.map { ($0, 1) }, uniquingKeysWith: +), most = counts.values.max() ?? 0
      let expected = r - emptied.filter { $0 < r }.count
      follows[r] = counts.filter { $0.value == most }.keys.min { (abs($0 - expected), $0) < (abs($1 - expected), $1) }
    }
    let oldRow = Dictionary(zip(oldTokens, oldRows), uniquingKeysWith: { a, _ in a })
    var muted: [Int: Bool] = [:]
    for k in newTokens.indices {
      guard let r0 = oldRow[newTokens[k]], follows[r0] == newRows[k] else { continue }   // (it stayed)
      muted[newRows[k]] = (muted[newRows[k]] ?? false) || flags[k]
    }
    return newRows.map { muted[$0] ?? false }
  }

  public func clipOverlayVolume(_ i: Int) -> Double {
    guard clipOverlays.indices.contains(i), let g = clipOverlays[i].gainDb else { return 1 }
    return g <= Self.muted ? 0 : min(10, pow(10, g / 20))
  }
  public func clipOverlayNormalizeFactor(_ i: Int) -> Double {
    guard clipOverlays.indices.contains(i), let db = clipOverlays[i].normalizeDb else { return 1 }
    return pow(10, db / 20)
  }
  /// Normalize loudness on overlay i, as a piece's (setNormalize).
  public mutating func setClipOverlayNormalize(_ i: Int, _ db: Double?) {
    guard clipOverlays.indices.contains(i), !clipOverlays[i].photo else { return }
    clipOverlays[i].normalizeDb = db.flatMap { $0.isFinite ? ($0 * 10).rounded() / 10 : nil }
    if db != nil, let g = clipOverlays[i].gainDb, g > Self.muted { clipOverlays[i].gainDb = nil }
  }

  /// How it mixes with the picture under it (Blend): nil for none.
  public mutating func setClipOverlayBlend(_ i: Int, _ blend: EditDocument.OverlayBlend?) {
    guard clipOverlays.indices.contains(i) else { return }
    clipOverlays[i].blend = blend?.rawValue
  }
  /// The mode it's drawn with: nil for none, or for a name this build doesn't know (drawn plain).
  public func clipOverlayBlend(_ i: Int) -> EditDocument.OverlayBlend? {
    guard clipOverlays.indices.contains(i) else { return nil }
    return clipOverlays[i].blend.flatMap(EditDocument.OverlayBlend.init(rawValue:))
  }
  /// How strongly it shows, 0…1 (Blend's slider): 1 is nothing saved.
  public mutating func setClipOverlayOpacity(_ i: Int, _ opacity: Double) {
    guard clipOverlays.indices.contains(i), opacity.isFinite else { return }
    let v = min(1, max(0, opacity))
    clipOverlays[i].opacity = v >= 0.995 ? nil : (v * 100).rounded() / 100
  }

  /// The lane's rows, read off the order: each overlay on the row it was put on (laneRow), or lower where it has to be,
  /// one row under the lowest of those behind it that it overlaps in time. So of two that show together the one in front
  /// is always the lower, and a block trimmed or slid along its row stays on it. A row nobody's on any more closes up.
  /// Opened again, every overlay's row is read off the order alone.
  public var clipOverlayRows: [Int] { Self.clipOverlayRows(clipOverlays) }
  static func clipOverlayRows(_ list: [ClipOverlayItem]) -> [Int] {
    var rows: [Int] = []
    for (j, t) in list.enumerated() {
      var r = max(0, t.laneRow.value)
      for k in 0..<j where clipOverlaysOverlap(list[k], t) { r = max(r, rows[k] + 1) }
      rows.append(r)
    }
    // (the rows in use, numbered from the first: an empty one between closes up)
    let used = Array(Set(rows)).sorted()
    guard used.last.map({ $0 + 1 != used.count }) == true else { return rows }
    let place = Dictionary(uniqueKeysWithValues: used.enumerated().map { ($1, $0) })
    return rows.map { place[$0] ?? $0 }
  }

  /// Every overlay's row read off the order alone, as on opening: after Layers changes the order, which decides the rows
  /// again.
  mutating func rowsFromOrder() {
    for k in clipOverlays.indices { clipOverlays[k].laneRow.value = 0 }
    let rows = clipOverlayRows
    for k in clipOverlays.indices { clipOverlays[k].laneRow.value = rows[k] }
  }

  /// The clip overlay under timeline second t (in `row`, or any), the one in front first, nil for none.
  public func clipOverlay(at t: Double, row: Int? = nil) -> Int? {
    let rows = row == nil ? [] : clipOverlayRows
    return clipOverlays.indices.last { j in t >= clipOverlays[j].from && t < clipOverlays[j].to && (row == nil || rows[j] == row) }
  }

  // MARK: which is in front

  /// The overlays' order (their places now, back to front) with overlay i on row `row` of the lane, the others' rows
  /// being `rows` (by their places now; overlay i's own isn't looked at): in front of those it overlaps on the rows
  /// above, behind those on the rows below. The others keep their order where they can; when they can't (one in front
  /// of it is listed before one behind it, the two never showing together) they go back to front by row, which changes
  /// nothing between any two that show together.
  func clipOverlayOrder(_ i: Int, onRow row: Int, among rows: [Int]) -> [Int] {
    let over = clipOverlays.indices.filter { $0 != i && Self.clipOverlaysOverlap(clipOverlays[$0], clipOverlays[i]) }
    let behind = over.filter { rows[$0] < row }, front = over.filter { rows[$0] > row }
    var others = clipOverlays.indices.filter { $0 != i }
    func place(_ list: [Int]) -> Int? {
      let lo = (behind.compactMap { list.firstIndex(of: $0) }.max() ?? -1) + 1
      let hi = front.compactMap { list.firstIndex(of: $0) }.min() ?? list.count
      return lo <= hi ? min(max(min(i, list.count), lo), hi) : nil
    }
    if place(others) == nil { others.sort { rows[$0] != rows[$1] ? rows[$0] < rows[$1] : $0 < $1 } }
    others.insert(i, at: place(others) ?? others.count)
    return others
  }

  /// Overlay i given a row among the others, whose rows are `rows` (by their places now): row `want` when none of those
  /// it overlaps is on it, otherwise the next row with room below; `up` (it was dragged upwards): the next with room
  /// above first. Its new place in the order. Where it is already does, nothing moves.
  public mutating func seatClipOverlay(_ i: Int, wanting want: Int, among rows: [Int], up: Bool = false) -> Int {
    guard clipOverlays.indices.contains(i), rows.count == clipOverlays.count else { return i }
    let taken = Set(clipOverlays.indices.filter { $0 != i && Self.clipOverlaysOverlap(clipOverlays[$0], clipOverlays[i]) }.map { rows[$0] })
    var row = max(0, want)
    if up, let above = stride(from: row, through: 0, by: -1).first(where: { !taken.contains($0) }) { row = above }
    while taken.contains(row) { row += 1 }
    for k in clipOverlays.indices { clipOverlays[k].laneRow.value = k == i ? row : rows[k] }
    let order = clipOverlayOrder(i, onRow: row, among: rows)
    clipOverlays = order.map { clipOverlays[$0] }
    settleLayers()                            // (placed among the texts and stickers: their places follow the order)
    return order.firstIndex(of: i) ?? i
  }

  /// Overlay i's row after it was slid or trimmed, or dragged `by` rows down the lane (up: negative): `base` is the
  /// cut as it was before (the same overlays in the same order; only i's times differ). It keeps the row it was on,
  /// or goes to the one it was dragged to, when none of the overlays it now shows with is on that row; otherwise it
  /// takes the next row with room below (dragged upwards: the next above, when there is one). The others stay on
  /// their rows. So it is in front of what it shows with on the rows above it and behind what's below. Its new place
  /// in the order.
  @discardableResult public mutating func settleClipOverlay(_ i: Int, from base: TimelineCut, rows by: Int = 0) -> Int {
    guard clipOverlays.indices.contains(i), base.clipOverlays.count == clipOverlays.count else { return i }
    let rows = base.clipOverlayRows
    return seatClipOverlay(i, wanting: rows[i] + by, among: rows, up: by < 0)
  }

  /// A block dragged `by` rows down the lane (up: negative) where it is (settleClipOverlay): its new place in the order.
  @discardableResult public mutating func moveClipOverlay(_ i: Int, rows by: Int) -> Int { settleClipOverlay(i, from: self, rows: by) }

  /// Layers' Front and Back: overlay i in front of every other, or behind them all. Its new place in the order.
  @discardableResult public mutating func arrangeClipOverlay(_ i: Int, front: Bool) -> Int {
    guard clipOverlays.indices.contains(i) else { return i }
    let o = clipOverlays.remove(at: i)
    clipOverlays.insert(o, at: front ? clipOverlays.count : 0)
    rowsFromOrder()
    settleLayers()
    return front ? clipOverlays.count - 1 : 0
  }

  /// Layers' list dragged: the overlays in this order, the front-most first (every one of them, once). Each overlay's
  /// new place by its old one; empty when the list isn't that.
  @discardableResult public mutating func reorderClipOverlays(frontFirst: [Int]) -> [Int: Int] {
    guard frontFirst.count == clipOverlays.count, Set(frontFirst) == Set(clipOverlays.indices) else { return [:] }
    let order = Array(frontFirst.reversed())
    clipOverlays = order.map { clipOverlays[$0] }
    rowsFromOrder()
    settleLayers()
    return Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
  }

  /// `i` as the edit's overlay, to draw.
  public func clipOverlay(_ i: Int) -> EditDocument.ClipOverlay? {
    guard clipOverlays.indices.contains(i) else { return nil }
    let o = clipOverlays[i]
    return EditDocument.ClipOverlay(clip: o.clip, in: o.a, out: o.b, from: o.from, x: o.x, y: o.y, size: o.size, rotate: o.rotate, flipX: o.flipX,
                                    opacity: o.opacity, gainDb: o.gainDb, blend: o.blend, speed: o.timed ? (o.curve == nil ? nil : o.averageSpeed) : o.speed == 1 ? nil : o.speed, enter: o.enter, exit: o.exit,
                                    grade: o.grade, crop: o.crop, mask: o.mask, background: o.background, keyframes: o.keyframes.isEmpty ? nil : o.keyframes, layer: o.layer, frozen: o.frozen, quality: o.quality, tilt: o.tilt == 0 ? nil : o.tilt, changePitch: o.changePitch ? true : nil, voiceFilter: o.voiceFilter,
                                    motionBlur: MotionBlurs.tidy(o.motionBlur), id: o.id, curve: o.photo ? nil : o.curve,
                                    velocity: o.photo ? nil : o.velocity, smooth: o.photo ? nil : o.smooth?.rawValue,
                                    beatMarks: o.photo ? nil : BeatMarks.tidy(o.beatMarks), reframe: o.reframed ? AutoReframe.tidy(o.reframe) : nil,
                                    reverse: o.reversed && !o.photo ? true : nil, combo: o.combo, chroma: o.chroma, border: o.border, shadow: o.shadow ? true : nil, backing: o.backing, glass: o.glass ? true : nil, innerZoom: o.innerZoom, trail: o.trail, sticker: o.sticker ? true : nil, under: o.under)
  }

  // MARK: the overlay's tools (a piece's, on the overlay's own settings)

  /// The fastest an overlay with `footage` seconds can play and still be the shortest length, and `v` within it, to a tenth.
  public static func fittingOverlaySpeed(_ v: Double, footage: Double) -> Double {
    let fastest = max(overlayRates.lowerBound, ((footage / shortest + 1e-9) * 10).rounded(.down) / 10)
    return min(fastest, overlayRates.upperBound, max(overlayRates.lowerBound, (v * 10).rounded() / 10))
  }

  /// Speed: how fast its footage plays (0.1x–100x, a piece's), from where it starts, all of it (slowed past the main track's end, the
  /// video gets longer). A photo has none. False, and nothing changed, when slowed it would run into a moment that
  /// already shows as many overlays as can.
  @discardableResult public mutating func setClipOverlaySpeed(_ i: Int, _ v: Double) -> Bool {
    guard clipOverlays.indices.contains(i), !clipOverlays[i].photo, v.isFinite else { return false }
    let o = clipOverlays[i], before = clipOverlaysShowing(with: i)
    let speed = Self.fittingOverlaySpeed(v, footage: o.b - o.a)
    clipOverlays[i].speed = speed
    clipOverlays[i].curve = nil                          // Normal's speed replaces a curve, as a piece's
    if speed > 10 { clipOverlays[i].reversed = false }   // (an overlay plays backwards up to 10x: the editor says so)
    clipOverlays[i].velocity = nil                       // and a velocity effect
    // (slowed, it runs longer: not into a moment that already shows as many as can)
    if !clipOverlayFits(i, was: before) { clipOverlays[i] = o; return false }
    return true
  }

  /// Overlay i's footage and speed as they are in `base` (the cut when its Speed panel opened), everything else kept: the
  /// ruler's each tick is worked out from there.
  public mutating func restoreClipOverlayFootage(_ i: Int, from base: TimelineCut) {
    guard clipOverlays.indices.contains(i), base.clipOverlays.indices.contains(i) else { return }
    clipOverlays[i].a = base.clipOverlays[i].a; clipOverlays[i].b = base.clipOverlays[i].b; clipOverlays[i].speed = base.clipOverlays[i].speed
    clipOverlays[i].curve = base.clipOverlays[i].curve; clipOverlays[i].velocity = base.clipOverlays[i].velocity
    clipOverlays[i].reversed = base.clipOverlays[i].reversed
  }

  /// Smooth slow-mo for the overlay: Faster process (.blend), Better quality (.flow) or nil for off, as a piece's
  /// (setSmooth): kept at any speed, frames made only where it's slowed. A photo has none.
  @discardableResult public mutating func setClipOverlaySmooth(_ i: Int, _ way: SmoothSlowMo?) -> Bool {
    guard clipOverlays.indices.contains(i), !clipOverlays[i].photo else { return false }
    clipOverlays[i].smooth = way
    return true
  }

  /// Speed › Curve: one of SpeedCurve's presets along the overlay's footage, or nil (None) for normal speed, as a
  /// piece's (setCurve).
  @discardableResult public mutating func setClipOverlayCurve(_ i: Int, _ kind: String?) -> Bool {
    setClipOverlayCurve(i, curve: kind.flatMap(SpeedCurve.preset))
  }

  /// Speed › Curve with any points (Custom, or a preset's points dragged): the curve along the overlay's footage in
  /// place of a speed (whichever was picked last wins), from where it starts, all of its footage; nil for normal speed.
  /// False, and nothing changed, on a photo, with no usable point, when it would leave it shorter than the shortest
  /// length, or when slowed it would run into a moment that already shows as many overlays as can.
  @discardableResult public mutating func setClipOverlayCurve(_ i: Int, curve: SpeedCurve?) -> Bool {
    guard clipOverlays.indices.contains(i), !clipOverlays[i].photo else { return false }
    let o = clipOverlays[i], before = clipOverlaysShowing(with: i)
    if let curve, curve.knots == nil { return false }
    clipOverlays[i].curve = curve
    clipOverlays[i].velocity = nil                       // a curve replaces a velocity effect
    if curve != nil { clipOverlays[i].reversed = false } // (an overlay plays backwards at one speed: the editor says so)
    clipOverlays[i].speed = 1
    if curve != nil, clipOverlays[i].length < Self.shortest - 1e-9, clipOverlays[i].length < o.length { clipOverlays[i] = o; return false }
    if !clipOverlayFits(i, was: before) { clipOverlays[i] = o; return false }
    return true
  }

  /// Speed › Velocity effects: a look on each of `v`'s beats and the speed changing round them (Velocity.curve, from the
  /// same beats and its Speed), in place of a speed or a curve; nil (None) for normal speed, as a piece's (setVelocity).
  /// Its footage and its start stay. When that would leave it shorter than the shortest length: a different Speed only
  /// takes the Speed nearest the one asked for that keeps it long enough; other beats change nothing. False, and nothing
  /// changed, then, on a photo, or when it would run into a moment that already shows as many overlays as can.
  @discardableResult public mutating func setClipOverlayVelocity(_ i: Int, _ v: VelocityEffect?) -> Bool {
    guard clipOverlays.indices.contains(i), !clipOverlays[i].photo else { return false }
    let was = clipOverlays[i], before = clipOverlaysShowing(with: i)
    guard var v else {
      clipOverlays[i].velocity = nil; clipOverlays[i].curve = nil; clipOverlays[i].speed = 1
      if !clipOverlayFits(i, was: before) { clipOverlays[i] = was; return false }
      return true
    }
    // only its look or intensity changed: its timing (and so its length) stays exactly as it is
    if let w = was.velocity, v.sameTiming(w) {
      clipOverlays[i].velocity = v; clipOverlays[i].speed = 1
      return true
    }
    // (an overlay plays backwards at one speed: a velocity effect plays it forwards, and the editor says so)
    func timed(_ e: VelocityEffect) -> ClipOverlayItem { var o = was; o.reversed = false; o.velocity = e; o.velocityTiming(); return o }
    var o = timed(v)
    if o.length < Self.shortest - 1e-9 {
      guard let w = was.velocity, w.usable == v.usable, w.firstIndex == v.firstIndex else { return false }
      // the nearest Speed (towards the one it had) that keeps it the shortest length or longer
      let from = v.speedSetting, to = w.speedSetting
      let steps = Int((abs(to - from) * 100).rounded(.up))
      var found: ClipOverlayItem?
      for k in 1...max(1, steps) {
        var e = v
        e.speed = ((from + (to - from) * min(1, Double(k) / Double(max(1, steps)))) * 100).rounded() / 100
        let q = timed(e)
        if q.length >= Self.shortest - 1e-9 { found = q; v = e; break }
      }
      guard let found else { return false }
      o = found
    }
    clipOverlays[i] = o
    if !clipOverlayFits(i, was: before) { clipOverlays[i] = was; return false }
    return true
  }

  /// Animations: how it comes in and goes out, or its Combo in their place (nil: leave as it is; .some(nil): none), as a
  /// piece's.
  public mutating func setClipOverlayMotion(_ i: Int, enter e: EditDocument.ClipMotion?? = nil, exit x: EditDocument.ClipMotion?? = nil, combo k: String?? = nil) {
    guard clipOverlays.indices.contains(i) else { return }
    if let e { clipOverlays[i].enter = e; if e != nil { clipOverlays[i].combo = nil } }
    if let x { clipOverlays[i].exit = x; if x != nil { clipOverlays[i].combo = nil } }
    if let k { clipOverlays[i].combo = k; if k != nil { clipOverlays[i].enter = nil; clipOverlays[i].exit = nil } }
  }

  /// Mirror: flipped left to right, or back.
  public mutating func flipClipOverlay(_ i: Int) {
    guard clipOverlays.indices.contains(i) else { return }
    clipOverlays[i].flipX = clipOverlays[i].flipX == true ? nil : true
  }

  /// Rotate: a quarter turn clockwise from where it is (its turn kept within half a turn either way).
  public mutating func turnClipOverlay(_ i: Int) {
    guard clipOverlays.indices.contains(i) else { return }
    var turn = ((clipOverlays[i].rotate ?? 0) + 90).truncatingRemainder(dividingBy: 360)
    if turn > 180 { turn -= 360 } else if turn <= -180 { turn += 360 }
    clipOverlays[i].rotate = abs(turn) < 0.05 ? nil : (turn * 10).rounded() / 10
    // (keyframed, it turns all along: every keyframe a quarter turn more, its motion kept)
    clipOverlays[i].keyframes = Keyframes.tidy(clipOverlays[i].keyframes.map { k in var k = k; k.rotate = k.rotate.map { $0 + 90 }; return k })
  }

  /// One of its Adjust fields (nil: unset), as a piece's.
  public mutating func setClipOverlayAdjust(_ i: Int, _ key: String, _ v: Double?) {
    guard clipOverlays.indices.contains(i), Adjust.keys.contains(key) else { return }
    let value = v.map { ($0 * 1000).rounded() / 1000 }
    guard clipOverlays[i].adjust[key] != value else { return }        // (a slider let go where it was: nothing changes)
    clipOverlays[i].adjust[key] = value
    dropKeyframedAdjust(i)
  }
  /// A clip lifted from the main track keeps its keyframes' Adjust for Maintrack; once its Adjust is changed here,
  /// that's what it takes back, so they go.
  private mutating func dropKeyframedAdjust(_ i: Int) {
    for k in clipOverlays[i].keyframes.indices { clipOverlays[i].keyframes[k].grade = nil }
  }
  /// One name in one of its Adjust screens (HSL, Graphs, Color wheel): nil, or nothing but the resting numbers, unsets it.
  public mutating func setClipOverlayMap(_ i: Int, _ key: String, _ name: String, _ v: [Double]?, resting: [Double] = []) {
    guard clipOverlays.indices.contains(i), Adjust.mapKeys.contains(key) else { return }
    clipOverlays[i].maps[key] = Adjust.setting(clipOverlays[i].maps[key], key, name, v, resting: resting)
  }
  /// All of its Adjust fields at once (Reset: none).
  public mutating func setClipOverlayAdjust(_ i: Int, all values: [String: Double], maps: [String: [String: [Double]]] = [:]) {
    guard clipOverlays.indices.contains(i), clipOverlays[i].adjust != values || clipOverlays[i].maps != maps else { return }
    clipOverlays[i].adjust = values
    clipOverlays[i].maps = maps
    dropKeyframedAdjust(i)
  }
  /// Its filter (nil: none) and its strength.
  /// `builtIn`: ours although a person's own look has the name (written only then).
  public mutating func setClipOverlayFilter(_ i: Int, _ name: String?, amount: Double = 1, builtIn: Bool = false) {
    guard clipOverlays.indices.contains(i) else { return }
    let strength = name == nil ? 1 : (min(1, max(0, amount)) * 100).rounded() / 100, marked = name != nil && builtIn
    guard clipOverlays[i].filter != name || clipOverlays[i].filterAmount != strength || clipOverlays[i].filterBuiltin != marked else { return }   // (let go where it was)
    clipOverlays[i].filter = name
    clipOverlays[i].filterBuiltin = marked
    clipOverlays[i].filterAmount = strength
    // (a lifted clip's keyframed strengths, kept for Maintrack: its filter set here is what goes back)
    for k in clipOverlays[i].keyframes.indices { clipOverlays[i].keyframes[k].filterAmount = nil }
  }

  /// Crop: the part of its picture it shows (`whole`: the clip's upright pixels), nil or all of it for none. The picture
  /// stays the size it is on screen and the box keeps its middle, so what's cut away simply goes.
  public mutating func setClipOverlayCrop(_ i: Int, _ r: CGRect?, whole: CGSize, tilt: Double? = nil) {
    guard clipOverlays.indices.contains(i), whole.width >= 1, whole.height >= 1 else { return }
    if clipOverlays[i].reframe != nil { setClipOverlayReframe(i, nil, aspect: nil, whole: whole) }
    // Crop's Rotate: its picture turned inside the box, as a piece's (the crop screen keeps the box on the turned
    // picture); nil leaves it as it is
    let turnedBefore = clipOverlays[i].tilt
    if let tilt, tilt.isFinite { clipOverlays[i].tilt = abs(tilt) < 0.05 ? 0 : (min(180, max(-180, tilt)) * 10).rounded() / 10 }
    let all = CGRect(origin: .zero, size: whole)
    // (turned, the crop screen keeps the box's corners on the turned picture, which can reach past the unturned one's
    // edge: the box is kept as it showed; straight, it's the part of the picture there)
    var box = clipOverlays[i].tilt != 0 ? (r ?? all).standardized : (r ?? all).standardized.intersection(all)
    box = CGRect(x: box.minX.rounded(), y: box.minY.rounded(), width: box.width.rounded(), height: box.height.rounded())
    guard box.width >= 2, box.height >= 2 else { return }
    let o = clipOverlays[i]
    // (a box saved turned can be wider than the picture: its own width is what the size was set by)
    let before = o.crop.map { max(1, $0.w) } ?? Double(whole.width)
    let none = abs(box.minX) < 1 && abs(box.minY) < 1 && abs(box.width - whole.width) < 1 && abs(box.height - whole.height) < 1
    let crop = none ? nil : EditDocument.Rect(box)
    guard crop != o.crop else { return }               // (✓ with nothing changed: nothing changes, its size neither; its turn may have)
    clipOverlays[i].crop = crop
    // a box of the same shape after a turn is the crop screen keeping it on the turned picture: the overlay stays the
    // size it was and its picture zooms in
    let oldShape = o.crop.map { $0.w / max(1, $0.h) } ?? Double(whole.width / whole.height), newShape = Double(box.width / box.height)
    if clipOverlays[i].tilt != turnedBefore, abs(newShape / max(0.0001, oldShape) - 1) < 0.01 { return }
    clipOverlays[i].size = min(Self.largestZoom, max(0.02, ((o.size * Double(box.width) / before) * 10_000).rounded() / 10_000))
    clipOverlays[i].keyframes = Keyframes.tidy(o.keyframes.map { k in
      var k = k; k.zoom = k.zoom.map { min(Self.largestZoom, max(0.02, (($0 * Double(box.width) / before) * 1_000_000).rounded() / 1_000_000)) }; return k
    })
  }

  /// Auto reframe: its crop becomes the largest box `aspect` wide for its height inside its upright picture (`whole`),
  /// following `path` (AutoReframe.make's, in the same pixels), and its box on the frame takes that shape about the same
  /// middle at the same width (its `size`, place and keyframes stay: they place the box, so its Mask and keyframes stay
  /// on the box while the picture moves under it). Nil takes it off: the whole picture again, the box its own shape, as
  /// wide. It replaces a crop by hand and Crop's Rotate, as the crop screen's replaces it (the editor asks first). A
  /// photo has none. False when nothing changed.
  @discardableResult public mutating func setClipOverlayReframe(_ i: Int, _ path: EditDocument.AutoReframe?, aspect: Double?, whole: CGSize) -> Bool {
    guard clipOverlays.indices.contains(i), !clipOverlays[i].photo, whole.width >= 1, whole.height >= 1 else { return false }
    let was = clipOverlays[i]
    guard let path = AutoReframe.tidy(path), let aspect, aspect.isFinite, aspect > 0 else {
      guard was.reframe != nil else { return false }
      clipOverlays[i].reframe = nil
      clipOverlays[i].crop = nil
      clipOverlays[i].tilt = 0
      return true
    }
    let box = Framing.centred(whole, aspect: aspect)
    // (its crop: where the box is at its first frame)
    let first = AutoReframe.moving(path, box: box, at: was.a, frame: whole)
    clipOverlays[i].crop = EditDocument.Rect(x: (first.minX * 10).rounded() / 10, y: (first.minY * 10).rounded() / 10,
                                             w: (first.width * 10).rounded() / 10, h: (first.height * 10).rounded() / 10)
    clipOverlays[i].tilt = 0
    clipOverlays[i].reframe = path
    return clipOverlays[i] != was
  }

  /// Why overlay `i` can't be reversed now (nil: it can): a photo, or one whose speed changes along it (a curve or a
  /// velocity effect: an overlay plays backwards at one speed).
  public enum OverlayReverseRefusal: Equatable, Sendable { case photo, timed, fast }
  public func clipOverlayReverseRefusal(_ i: Int) -> OverlayReverseRefusal? {
    guard clipOverlays.indices.contains(i), !clipOverlays[i].photo, clipOverlays[i].b > clipOverlays[i].a else { return .photo }
    if clipOverlays[i].timed { return .timed }
    // (past 10x the preview plays a track of its own made from its footage forwards: TimelinePreview.overlayItem)
    return clipOverlays[i].speed > 10 ? .fast : nil
  }

  /// Reverse: overlay `i` plays its footage backwards, its last frame first, picture and sound, or (reversed) forwards
  /// again. It stays where it is on its row, the same length; its keyframes, beat marks and Auto reframe path are on its
  /// footage, so they stay on the same moments of it. False when it can't (clipOverlayReverseRefusal).
  @discardableResult public mutating func reverseClipOverlay(_ i: Int) -> Bool {
    guard clipOverlayReverseRefusal(i) == nil else { return false }
    clipOverlays[i].reversed.toggle()
    return true
  }

  /// Mask: the shape it shows through, nil for none (tidied, as a piece's).
  public mutating func setClipOverlayMask(_ i: Int, _ m: EditDocument.ShapeMask?) {
    guard clipOverlays.indices.contains(i), ShapeMasks.tidy(m) != clipOverlays[i].mask else { return }   // (a handle let go where it was)
    clipOverlays[i].mask = ShapeMasks.tidy(m)
    // (a lifted clip's keyframed masks, kept for Maintrack: its mask set here is what goes back)
    for k in clipOverlays[i].keyframes.indices { clipOverlays[i].keyframes[k].mask = nil }
  }

  public mutating func setClipOverlayMotionBlur(_ i: Int, _ m: EditDocument.MotionBlur?) {
    guard clipOverlays.indices.contains(i) else { return }
    clipOverlays[i].motionBlur = MotionBlurs.tidy(m)
  }

  /// Speed's Change audio pitch: its sound's pitch follows its speed, as a piece's (setChangePitch); it can be
  /// set at 1x, where it changes nothing until the speed moves. A photo has no sound.
  public mutating func setClipOverlayChangePitch(_ i: Int, _ on: Bool) {
    guard clipOverlays.indices.contains(i), !clipOverlays[i].photo else { return }
    clipOverlays[i].changePitch = on
  }

  public mutating func clipOverlayID(_ i: Int) -> String? {
    guard clipOverlays.indices.contains(i) else { return nil }
    if let id = clipOverlays[i].id { return id }
    let taken = Set(clipOverlays.compactMap(\.id))
    var id = String(UUID().uuidString.prefix(8)).lowercased()
    while taken.contains(id) { id = String(UUID().uuidString.prefix(8)).lowercased() }
    clipOverlays[i].id = id
    return id
  }

  /// Effect i to play on overlay j alone (Object › that overlay); one of VidAgent's own video effects only (a creator
  /// effect follows the main video). False, and nothing changed, otherwise.
  @discardableResult public mutating func setEffectOverlay(_ i: Int, overlay j: Int) -> Bool {
    guard creatorEffects.indices.contains(i), clipOverlays.indices.contains(j), EditDocument.CreatorEffect.playsOnAnOverlay(creatorEffects[i].kind),
          let id = clipOverlayID(j) else { return false }
    creatorEffects[i].object = EditDocument.CreatorEffect.overlayPrefix + id
    return true
  }

  /// Video quality: a piece's (setQuality), nil or nothing on for none. An overlay has no Optical flow (it plays its
  /// footage's own frames), and a photo only what works on one picture (Quality.onAStill: Enhance quality, Reduce
  /// image noise, Super resolution), as a main-track photo's panel greys the rest.
  public mutating func setClipOverlayQuality(_ i: Int, _ q: EditDocument.Quality?) {
    guard clipOverlays.indices.contains(i) else { return }
    var q = q
    q?.flow = nil
    if clipOverlays[i].photo { q = q?.onAStill }
    clipOverlays[i].quality = q.flatMap { $0.isEmpty ? nil : $0 }
  }

  /// Remove BG: how it's cut out, nil for none, as a piece's (setBackground). What's taken away shows the picture
  /// under it.
  public mutating func setClipOverlayBackground(_ i: Int, _ look: EditDocument.ClipBackground?) {
    guard clipOverlays.indices.contains(i) else { return }
    clipOverlays[i].background = look
  }

  /// Duplicate: a copy with everything it has, straight after it on the lane (past the main track's end, the video gets
  /// longer). It takes the original's row where that has room, or the next row with room below; the others stay on
  /// their rows. Its index. Nil when the copy would be one more than can show at once.
  public mutating func duplicateClipOverlay(_ i: Int) -> Int? {
    guard clipOverlays.indices.contains(i) else { return nil }
    let rows = clipOverlayRows
    var copy = clipOverlays[i]
    copy.tag = freshClipOverlayTag
    copy.lift = LiftMark()
    copy.transition = nil                               // (the join it lands on is a new one)
    copy.id = nil                                       // (a copy of its own: the effects on the original stay on it alone)
    copy.ownEffect?.id = UUID().uuidString
    // (not one more effect than an edit can hold)
    if copy.ownEffect != nil, drawnEffects.count >= CreatorEffects.limit { return nil }
    // (after it: from the first thousandth at or past its end, which at another speed isn't on one, so the two never
    // show together for a sliver)
    let after = ((copy.to - 1e-9) * 1000).rounded(.up) / 1000
    copy.from = after
    clipOverlays.insert(copy, at: i + 1)
    guard clipOverlayFits(i + 1) else { clipOverlays.remove(at: i + 1); return nil }
    if copy.ownEffect != nil { _ = clipOverlayID(i + 1) }    // (the name its effect is saved on)
    return seatClipOverlay(i + 1, wanting: rows[i], among: Array(rows[...i]) + [0] + Array(rows[(i + 1)...]))
  }

  /// A copy of overlay `i` placed at the same start time (used by desktop Option+Drag duplication so the clone drags cleanly).
  @discardableResult
  public mutating func duplicateClipOverlayInPlace(_ i: Int) -> Int? {
    guard clipOverlays.indices.contains(i) else { return nil }
    var copy = clipOverlays[i]
    copy.tag = freshClipOverlayTag
    copy.lift = LiftMark()
    copy.transition = nil
    copy.id = nil
    copy.ownEffect?.id = UUID().uuidString
    if copy.ownEffect != nil, drawnEffects.count >= CreatorEffects.limit { return nil }
    clipOverlays.append(copy)
    let idx = clipOverlays.count - 1
    guard clipOverlayFits(idx) else { clipOverlays.remove(at: idx); return nil }
    if copy.ownEffect != nil { _ = clipOverlayID(idx) }
    return idx
  }

  /// A copy of overlay `i` showing `clip` instead (a blurred copy of its footage, Edit Pilot's blur_behind), drawn just
  /// behind it: the same place, size, timing, crop, mask, keyframes and effect, without Remove BG (so all of its picture
  /// shows round the cut-out person in front) and muted. `scale`: the copy's pixels per the original's (a smaller copy),
  /// so its crop, which is in the clip's own pixels, shows the same part. The copy's index, nil when it doesn't fit.
  public mutating func addClipOverlayCopyBehind(_ i: Int, showing clip: String, scale: Double = 1) -> Int? {
    guard clipOverlays.indices.contains(i), let j = duplicateClipOverlayInPlace(i) else { return nil }
    clipOverlays[j].clip = clip
    clipOverlays[j].background = nil
    if let r = clipOverlays[j].crop, scale != 1 {
      clipOverlays[j].crop = EditDocument.Rect(x: r.x * scale, y: r.y * scale, w: r.w * scale, h: r.h * scale)
    }
    setClipOverlayMuted(j, true)
    if let len = sourceLength[clipOverlays[i].clip] { sourceLength[clip] = max(sourceLength[clip] ?? 0, len) }
    // (the order is back to front; the list takes front first)
    var order = Array(clipOverlays.indices)
    order.removeAll { $0 == j }
    order.insert(j, at: order.firstIndex(of: i) ?? 0)
    return reorderClipOverlays(frontFirst: order.reversed())[j]
  }

  /// Strips color adjustments, filters, animations, blend/opacity, and clip effects from overlay `j`
  /// (used when replacing an overlay with "Use the original video effect" unchecked).
  public mutating func clearClipOverlayEffects(_ j: Int) {
    guard clipOverlays.indices.contains(j) else { return }
    clipOverlays[j].adjust = [:]
    clipOverlays[j].maps = [:]
    clipOverlays[j].filter = nil
    clipOverlays[j].filterAmount = 1
    clipOverlays[j].filterBuiltin = false
    clipOverlays[j].enter = nil
    clipOverlays[j].exit = nil
    clipOverlays[j].combo = nil
    clipOverlays[j].ownEffect = nil
    clipOverlays[j].opacity = nil
    clipOverlays[j].blend = nil
    clipOverlays[j].mask = nil
    clipOverlays[j].keyframes = []
  }

  /// Replace: another video (`length` its footage's, the part from `start`, as a clip's Replace picks it) or photo in its
  /// place on the lane, playing as much footage as the old one did at its speed or along its curve (a shorter video: as
  /// far as it goes). It keeps its place, turn, Opacity, Blend, volume, Animations and colour; its Crop and Remove BG
  /// were the old picture's and go (its Mask stays when `keepMask` is true, e.g. replacing footage inside a split-screen mask),
  /// and it fits inside the box the old one had (`aspect`: the new picture's width over its height, `was`: the old
  /// one's as shown). False when there's nothing to put there.
  public mutating func replaceClipOverlay(_ i: Int, with clip: String, from start: Double = 0, length: Double, photo: Bool, aspect: Double, was: Double, keepMask: Bool = false) -> Bool {
    guard clipOverlays.indices.contains(i), aspect > 0, aspect.isFinite, was > 0, was.isFinite, start.isFinite, photo || length >= Self.shortest else { return false }
    let old = clipOverlays[i], before = clipOverlaysShowing(with: i), lengths = sourceLength
    var o = old
    let shown = old.length
    o.clip = clip; o.photo = photo
    o.crop = nil
    if !keepMask { o.mask = nil }
    o.background = nil                                  // (its cut-out was the old picture's, as a piece's Replace drops it)
    o.chroma = nil                                      // (and its colour taken out, as a piece's Replace drops it: its keyframes' sliders below)
    o.quality = nil                                     // (what Stabilize and Remove flickers found was the old footage's, as a piece's)
    o.tilt = 0                                          // (its crop went: its turn inside it with it)
    if photo { o.changePitch = false }                  // (a photo has no sound)
    if photo { o.voiceFilter = nil }                    // (a photo has no sound)
    if photo { o.motionBlur = nil }                     // (a photo doesn't move; a new video's movement is worked out for it)
    o.frozen = nil                                      // (and where the old still was frozen from)
    o.beatMarks = nil                                   // (its beats were on the old footage's moments, as a piece's Replace drops them)
    o.reframe = nil                                     // (its path followed the old footage's person, and its box went with its crop)
    o.reversed = false                                  // (other footage: it plays forwards, as a piece's Replace plays it)
    if photo {
      o.speed = 1; o.curve = nil; o.velocity = nil; o.smooth = nil; o.a = 0; o.b = Self.round(shown); o.gainDb = nil
    } else if old.timed {
      // a curve: the same length of footage plays as long, along the same curve, as a piece's Replace; a shorter video
      // plays as far as it goes, along the part of the curve that footage had
      sourceLength[clip] = max(sourceLength[clip] ?? 0, length)
      let span = old.b - old.a
      let a = Self.round(min(max(0, start), max(0, length - min(span, length))))
      o.a = a; o.b = Self.micro(min(length, a + span))
      if o.b - o.a < span - 1e-6 { o.cutTiming(from: old, to: old.a, old.a + (o.b - o.a)) }
    } else {
      sourceLength[clip] = max(sourceLength[clip] ?? 0, length)
      if old.photo { o.speed = 1 }                       // (a photo had none)
      let a = Self.round(min(max(0, start), max(0, length - Self.shortest)))
      o.a = a; o.b = Self.footage(min(length, a + shown * o.speed), o.speed)
      o.speed = Self.fittingOverlaySpeed(o.speed, footage: o.b - o.a)
    }
    // inside the box it had: as wide, or (a taller picture) as tall (its keyframed sizes too)
    let fit = min(1, aspect / was)
    o.size = min(Self.largestZoom, max(0.02, ((o.size * fit) * 10_000).rounded() / 10_000))
    // keyframes stay on the same moments of it on the timeline, now on the new footage
    o.keyframes = Keyframes.tidy(old.keyframes.map { k in
      var k = k
      // (a curve: the same footage plays as long, so each is as far into it as it was; a curved video replaced by a
      // photo: where the curve had its moment on the timeline)
      if old.timed { k.t = o.timed ? Self.round(o.a + (k.t - old.a)) : Self.round(o.a + old.offset(toFootage: k.t) * o.speed) }
      // (reversed, a keyframe's moment on the timeline is from its footage's end; the new footage plays forwards)
      else { k.t = Self.round(o.a + (old.reversed ? old.b - k.t : k.t - old.a) / old.speed * o.speed) }
      k.zoom = k.zoom.map { min(Self.largestZoom, max(0.02, ($0 * fit * 1_000_000).rounded() / 1_000_000)) }
      k.chroma = nil                                    // (the old key's sliders: its key went with the old picture)
      if !keepMask { k.mask = nil }                     // (and its mask's numbers unless keepMask preserved the mask)
      return k
    })
    guard o.length >= Self.shortest - 1e-9 else { sourceLength = lengths; return false }
    clipOverlays[i] = o
    // (a photo replaced by a video is one more video: no more than can show at once, judged where it is; nothing
    // changes when it would be)
    guard clipOverlayFits(i, was: before) else { clipOverlays[i] = old; sourceLength = lengths; return false }
    return true
  }

  /// True when the only delta from `old` to `self` is canvas placement (`x`, `y`, `size`, `rotate`, and
  /// placement-only keyframes) on existing `clipOverlays`, verified via `TimelineCut`'s full `Equatable`.
  public func onlyClipOverlayPlaceChanged(from old: TimelineCut) -> Bool {
    guard old.clipOverlays.count == clipOverlays.count, !clipOverlays.isEmpty else { return false }
    func stripPlacement(_ k: EditDocument.Keyframe) -> EditDocument.Keyframe {
      var copy = k
      copy.x = nil; copy.y = nil; copy.zoom = nil; copy.rotate = nil
      return copy
    }
    func hasNonPlacement(_ k: EditDocument.Keyframe) -> Bool {
      stripPlacement(k) != EditDocument.Keyframe(t: k.t)
    }
    var probe = old
    var anyPlacementDelta = false
    for i in old.clipOverlays.indices {
      let a = old.clipOverlays[i], b = clipOverlays[i]
      if a == b { continue }
      if a.keyframes != b.keyframes {
        let aOther = a.keyframes.filter(hasNonPlacement).map(stripPlacement)
        let bOther = b.keyframes.filter(hasNonPlacement).map(stripPlacement)
        guard aOther == bOther else { return false }
      }
      probe.clipOverlays[i].x = b.x
      probe.clipOverlays[i].y = b.y
      probe.clipOverlays[i].size = b.size
      probe.clipOverlays[i].rotate = b.rotate
      probe.clipOverlays[i].keyframes = b.keyframes
      anyPlacementDelta = true
    }
    return anyPlacementDelta && probe == self
  }
}
