// Beats on a clip: marks on a video clip's footage, added by hand at the playhead (Add beat), taken off (Delete beat), or
// found in the sound under it on the device (Auto-generate, Light to Intense). They're kept as footage seconds of the
// clip's own file (EditDocument.Piece.beatMarks), so they stay on the same moments whatever is done to the clip: moved,
// split (each half keeps them all, shown where its footage is), trimmed (the ones cut off are kept for a trim back out),
// sped up, given a curve or a velocity effect (each shows where its moment plays, through the clip's own mapping:
// Piece.timeline(toFootage:)), duplicated. Replace drops them (other footage), and a photo has none. They don't change
// the picture or the sound: the render never reads them, and nothing that keys a render (ChunkedRender's descriptors)
// includes them. A dragged edge, text or sound snaps to them (snapPoints). A sound on the audio lane has the same marks,
// on its own file's seconds: TrackBeats.swift. A video on the overlay lane has a clip's, through the same workings:
// ClipOverlayBeats.swift.
import Foundation

public struct BeatMarks: Codable, Sendable, Equatable {
  /// Added by hand (Add beat): footage seconds.
  public var marks: [Double]?
  /// Auto-generate's: footage seconds; nil while Auto-generate is off (an empty list: on, every one deleted).
  public var auto: [Double]?
  /// Auto-generate's Light (0) to Intense (1), one of `levels` (nil: Light).
  public var level: Double?

  public init(marks: [Double]? = nil, auto: [Double]? = nil, level: Double? = nil) { self.marks = marks; self.auto = auto; self.level = level }

  enum CodingKeys: String, CodingKey { case marks, auto, level }
  /// Read leniently: a field that isn't what it should be is left out, and something that isn't marks at all reads as none,
  /// so a bad value never stops the edit it's in from being read (the renderer reads EditDocument whole).
  public init(from decoder: Decoder) throws {
    guard let c = try? decoder.container(keyedBy: CodingKeys.self) else { self.init(); return }
    self.init(marks: (try? c.decodeIfPresent([Double].self, forKey: .marks)) ?? nil, auto: (try? c.decodeIfPresent([Double].self, forKey: .auto)) ?? nil,
              level: (try? c.decodeIfPresent(Double.self, forKey: .level)) ?? nil)
  }

  /// Every mark, by hand or found, in order, each once.
  public var all: [Double] { Self.tidied((marks ?? []) + (auto ?? [])) }
  public var autoOn: Bool { auto != nil }
  public var levelSetting: Double { min(1, max(0, level ?? 0)) }

  /// The slider's five stops, Light to Intense. The marks themselves are saved, so only moving the knob picks again.
  public static let levels: [Double] = [0, 0.25, 0.5, 0.75, 1]
  /// Where Auto-generate starts when it's switched on: Intense.
  public static let startLevel = 1.0
  /// The stop nearest `level` (0 Light … 4 Intense): a value between stops (an edit written elsewhere, the Mac's
  /// slider) counts as the nearest.
  public static func stop(_ level: Double) -> Int { level.isFinite ? Int((min(1, max(0, level)) * 4).rounded()) : 0 }
  /// Which beats a level keeps, as every how many, counted from the song's bar's first beat: Light every 8th, then every
  /// 4th, every other, every other again (with the strongest off-beats: strongOffBeats) and Intense every beat.
  public static func every(_ level: Double) -> Int { [8, 4, 2, 2, 1][stop(level)] }
  /// Whether a level adds the off-beats that hit hardest to every other beat: the off-beats that stand out from the
  /// rest (Velocity.pick).
  public static func strongOffBeats(_ level: Double) -> Bool { stop(level) == 3 }
  /// At most this many marks on a clip (an hour at 200 BPM is 12,000; a clip that long with marks is an outlier).
  public static let most = 5000
  /// Two marks closer than this (footage seconds) are one.
  public static let apart = 0.001

  /// Footage seconds as kept: a tenth of a millisecond.
  public static func round(_ s: Double) -> Double { (s * 10_000).rounded() / 10_000 }

  /// Finite, in order, rounded, none closer than `apart`, at most `most` (only an edit written elsewhere can hold more:
  /// Add beat and Auto-generate refuse to go past it).
  static func tidied(_ xs: [Double]) -> [Double] { Array(merged(xs).prefix(most)) }
  /// The same with no cap: how many there'd be.
  static func merged(_ xs: [Double]) -> [Double] {
    var out: [Double] = []
    for x in xs.filter({ $0.isFinite && abs($0) < 1e7 }).map(round).sorted() where out.last.map({ x - $0 >= apart }) ?? true { out.append(x) }
    return out
  }

  /// As read from or written to an edit: tidied, and nil when there's nothing to keep (no marks and Auto-generate off), so
  /// an old edit and one with every mark taken off read the same. One function for both directions.
  public static func tidy(_ m: BeatMarks?) -> BeatMarks? {
    guard let m else { return nil }
    let marks = tidied(m.marks ?? []), auto = m.auto.map(tidied)
    guard !marks.isEmpty || auto != nil else { return nil }
    return BeatMarks(marks: marks.isEmpty ? nil : marks, auto: auto,
                     level: auto == nil ? nil : m.level.flatMap { $0.isFinite ? min(1, max(0, $0)) : nil }.flatMap { $0 == 0 ? nil : $0 })
  }
}

extension TimelineCut {
  /// Piece i's marks on its footage, in the order it plays them (footage seconds): those between its first and last frame
  /// (a reversed piece plays its later marks first).
  public func beatFootage(_ i: Int) -> [Double] {
    guard pieces.indices.contains(i) else { return [] }
    return Self.beatFootage(pieces[i].beatMarks, on: pieces[i])
  }
  /// `m`'s marks on the footage `p` plays, in the order it plays them: a clip's own, or a video overlay's on the overlay
  /// as a piece (ClipOverlayItem.timing; ClipOverlayBeats.swift). None on a photo.
  /// `slack`: how far past its first or last frame (footage seconds) a mark still counts as on it.
  static func beatFootage(_ m: BeatMarks?, on p: Piece, slack e: Double = 1e-6) -> [Double] {
    guard !p.photo, let m else { return [] }
    let on = m.all.filter { $0 >= p.a - e && $0 <= p.b + e }
    return p.reversed ? on.reversed() : on
  }
  /// Where they are on the timeline when `p` starts at `start`: each footage moment where it plays, through its own
  /// speed, curve or velocity effect (its mapping built once for them all: Piece.footageMap).
  static func beatTimes(_ m: BeatMarks?, on p: Piece, start: Double, slack: Double = 1e-6) -> [Double] {
    let f = beatFootage(m, on: p, slack: slack)
    guard !f.isEmpty else { return [] }
    let map = p.footageMap(), l = p.length
    return f.map { start + min(l, max(0, map.timeline($0))) }
  }
  /// The footage second (as kept) `p` shows `off` seconds from its start, for a mark added there; nil outside it or on a
  /// photo.
  static func beatSecond(on p: Piece, at off: Double) -> Double? {
    guard !p.photo, off >= -1e-6, off <= p.length + 1e-6 else { return nil }
    return BeatMarks.round(min(p.b, max(p.a, p.footage(atTimeline: min(p.length, max(0, off))))))
  }

  /// Where piece i's marks are on the timeline (seconds), in order: each footage moment where the clip plays it, through
  /// its own speed, curve or velocity effect (its mapping built once for them all: Piece.footageMap).
  public func beatTimes(_ i: Int) -> [Double] {
    guard pieces.indices.contains(i) else { return [] }
    return beatTimes(i, start: starts[i])
  }
  func beatTimes(_ i: Int, start: Double) -> [Double] { Self.beatTimes(pieces[i].beatMarks, on: pieces[i], start: start) }

  /// Every clip's marks on the timeline, for snapping; `pieces`: only those pieces'.
  public func beatTimes(pieces only: Range<Int>? = nil) -> [Double] {
    let s = starts
    return (only ?? pieces.indices).clamped(to: pieces.indices).flatMap { beatTimes($0, start: s[$0]) }
  }

  /// The mark of piece i nearest timeline time t within `within` seconds (its footage seconds), nil for none: the one
  /// Delete beat takes off.
  public func beat(near t: Double, in i: Int, within: Double) -> Double? {
    let f = beatFootage(i), times = beatTimes(i)
    return zip(f, times).filter { abs($1 - t) <= within }.min { abs($0.1 - t) < abs($1.1 - t) }?.0
  }

  /// Add beat: a mark on piece i at timeline time t (the frame the playhead shows). False on a photo, outside the clip,
  /// where there's one already, or with the clip full (BeatMarks.most: the editor says so; nothing is ever dropped).
  @discardableResult
  public mutating func addBeat(_ i: Int, at t: Double) -> Bool {
    guard pieces.indices.contains(i) else { return false }
    let p = pieces[i]
    guard let s = Self.beatSecond(on: p, at: t - starts[i]), let m = (p.beatMarks ?? BeatMarks()).adding(s) else { return false }
    setBeatMarks(i, BeatMarks.tidy(m))
    return pieces[i].beatMarks != p.beatMarks
  }

  /// Delete beat: piece i's mark at footage s taken off, whether added by hand or found.
  @discardableResult
  public mutating func deleteBeat(_ i: Int, footage s: Double) -> Bool {
    guard pieces.indices.contains(i), let m = pieces[i].beatMarks?.deleting(s) else { return false }
    setBeatMarks(i, BeatMarks.tidy(m))
    return true
  }

  /// Auto-generate on with the beats found (footage seconds) at `level`, or off (nil): its marks go, those added by hand
  /// stay. Found beats replace the found ones on the clip's footage; found ones beyond it (a split half's, a trimmed
  /// clip's) stay for a trim back out; one within `apart` of a mark added by hand is that mark already. False, and
  /// nothing changes, when they'd take the clip past BeatMarks.most (the editor says so).
  @discardableResult
  public mutating func setAutoBeats(_ i: Int, _ found: [Double]?, level: Double? = nil) -> Bool {
    guard pieces.indices.contains(i), !pieces[i].photo else { return false }
    let p = pieces[i]
    guard let m = (p.beatMarks ?? BeatMarks()).withAuto(found, level: level, over: p.a...p.b) else { return false }
    setBeatMarks(i, BeatMarks.tidy(m))
    return pieces[i].beatMarks != p.beatMarks
  }
}

/// What Add beat, Delete beat and Auto-generate do to a clip's marks or a sound's (TrackBeats.swift): the one place.
extension BeatMarks {
  /// With a mark at `s` (seconds of the file), nil where there's one already or with it full (`most`).
  func adding(_ s: Double) -> BeatMarks? {
    let all = all
    guard all.count < BeatMarks.most, !all.contains(where: { abs($0 - s) < BeatMarks.apart }) else { return nil }
    var m = self
    m.marks = (m.marks ?? []) + [s]
    return m
  }

  /// Without the mark at `s`, whether added by hand or found (every mark within `apart` of it: they show as one dot, so
  /// one press takes them all); nil when there's none there.
  func deleting(_ s: Double) -> BeatMarks? {
    var m = self
    m.marks = m.marks?.filter { abs($0 - s) >= BeatMarks.apart }
    m.auto = m.auto?.filter { abs($0 - s) >= BeatMarks.apart }
    return m == self ? nil : m
  }

  /// Auto-generate on with the beats found at `level`, or off (nil): its marks go, those added by hand stay. Found beats
  /// replace the found ones in `range` (what was listened to: a clip's footage as it's cut, a sound's file); found ones
  /// beyond it stay; one within `apart` of a mark added by hand is that mark already. Nil when they'd come to more than
  /// `most`.
  func withAuto(_ found: [Double]?, level: Double?, over range: ClosedRange<Double>) -> BeatMarks? {
    var m = self
    guard let found else { m.auto = nil; m.level = nil; return m }
    let e = 1e-6, a = range.lowerBound, b = range.upperBound, hand = m.marks ?? []
    // (every one found, not the first `most` of them: too many is refused below, never cut short unseen)
    let fresh = BeatMarks.merged(found).filter { f in f >= a - e && f <= b + e && !hand.contains { abs($0 - f) < BeatMarks.apart } }
    m.auto = (m.auto ?? []).filter { $0 < a - e || $0 > b + e } + fresh
    guard BeatMarks.merged((m.marks ?? []) + (m.auto ?? [])).count <= BeatMarks.most else { return nil }
    m.level = level
    return m
  }
}

extension BeatMarks {
  /// How sure the beat finder must be (BeatGrid.confidence) before a clip's own sound gives beats: a voice or a room
  /// scores 0.3–0.6 (a made-up voice and white noise, in BeatMarksTests), a beat 0.85 and up. A sound on the lane was put
  /// there by the person (music, mostly) and isn't held to it. A guess from made-up sounds, not real ones.
  public static let sureOfOwnSound = 0.7

  /// The beats of `grid` Auto-generate keeps: none from a clip's own sound the finder isn't sure of (`ownSound`), and none
  /// in a stretch where the beats don't land on the hits (BeatGrid.offGrid: a breakdown, no drums, talking).
  public static func onBeat(_ grid: BeatGrid, ownSound: Bool) -> [Double] { kept(grid, ownSound: ownSound).beats }
  /// The grid with only those beats (what Velocity.placed puts on the timeline), each with its strength.
  public static func kept(_ grid: BeatGrid, ownSound: Bool) -> BeatGrid {
    if ownSound && grid.confidence < sureOfOwnSound { return grid.keeping { _ in false } }
    return grid.keeping { b in !grid.offGrid.contains { $0.count == 2 && b >= $0[0] && b <= $0[1] } }
  }
}

extension TimelineCut {
  /// Auto-generate's beats for piece i (footage seconds): the beats of the sound under it, each stretch of it placed on the
  /// timeline (Velocity.placed), kept at `level` (every how many counted from the song's bar's first beat, by its spacing:
  /// Velocity.pick) and put on the footage the clip shows when each plays, through its own speed, curve or velocity effect.
  public func autoBeats(_ i: Int, laneSound parts: [Velocity.Placed], level: Double) -> [Double] {
    guard pieces.indices.contains(i) else { return [] }
    return Self.autoBeats(pieces[i], start: starts[i], laneSound: parts, level: level)
  }
  /// The same for any piece starting at `start` (a clip, or a video overlay as a piece: ClipOverlayBeats.swift).
  static func autoBeats(_ p: Piece, start: Double, laneSound parts: [Velocity.Placed], level: Double) -> [Double] {
    guard !p.photo else { return [] }
    return Velocity.pick(parts, start: start, length: p.length, every: BeatMarks.every(level), strongOffBeats: BeatMarks.strongOffBeats(level))
      .map { BeatMarks.round(min(p.b, max(p.a, p.footage(atTimeline: $0 * p.length)))) }
  }

  /// The same from the clip's own sound, its file placed with the footage seconds standing for the timeline's (the whole
  /// file: Velocity.Heard(srcIn: 0, from: 0, to: its length), so beats in footage trimmed off are found too, and told
  /// apart from none): its beats are footage moments already.
  public func autoBeats(_ i: Int, ownSound parts: [Velocity.Placed], level: Double) -> [Double] {
    guard pieces.indices.contains(i) else { return [] }
    return Self.autoBeats(pieces[i], ownSound: parts, level: level)
  }
  static func autoBeats(_ p: Piece, ownSound parts: [Velocity.Placed], level: Double) -> [Double] {
    guard !p.photo else { return [] }
    return Velocity.pick(parts, start: p.a, length: p.b - p.a, every: BeatMarks.every(level), strongOffBeats: BeatMarks.strongOffBeats(level)).map { BeatMarks.round(p.a + $0 * (p.b - p.a)) }
  }
}

/// What Auto-generate found for a clip, each its own notice, so the panel never dead-ends while there are beats to be
/// had: no sound to listen to; sound but no steady beat in it; beats, but none on the clip as it's cut now (all before or
/// after it on the timeline, or in footage trimmed off it); or the beats at the level asked. No level keeps none while
/// the clip has a beat on it (Velocity.pick counts from the first beat on the clip when no bar's first beat falls on it),
/// so a level never needs raising.
public enum AutoBeats: Equatable, Sendable {
  case noSound, noBeats, noneOnClip
  case found([Double])
}

extension TimelineCut {
  /// Auto-generate's outcome for piece i at `level`, from the stretches heard (`audible`: some sound was read and it
  /// wasn't silence): autoBeats(laneSound:) or, `ownSound`, autoBeats(ownSound:).
  public func autoBeats(_ i: Int, parts: [Velocity.Placed], ownSound: Bool, audible: Bool, level: Double) -> AutoBeats {
    // (no such piece: as before, whichever notice is true of the sound, and no beats on it)
    guard pieces.indices.contains(i) else { return !audible ? .noSound : parts.contains(where: { !$0.beats.isEmpty }) ? .noneOnClip : .noBeats }
    return Self.autoBeats(pieces[i], start: starts[i], parts: parts, ownSound: ownSound, audible: audible, level: level)
  }
  static func autoBeats(_ p: Piece, start: Double, parts: [Velocity.Placed], ownSound: Bool, audible: Bool, level: Double) -> AutoBeats {
    guard audible else { return .noSound }
    guard parts.contains(where: { !$0.beats.isEmpty }) else { return .noBeats }
    let found = ownSound ? autoBeats(p, ownSound: parts, level: level) : autoBeats(p, start: start, laneSound: parts, level: level)
    return found.isEmpty ? .noneOnClip : .found(found)
  }
}

/// Each clip's marks on the timeline, worked out once and kept until that piece or where it starts changes (the strip and
/// the Beats panel ask every frame while playing or scrubbing: the playhead never changes them). One per editor.
public final class BeatTimesCache: @unchecked Sendable {
  private var kept: [Int: (piece: TimelineCut.Piece, start: Double, footage: [Double], times: [Double])] = [:]
  /// How many times marks were worked out (for tests).
  public private(set) var computed = 0
  public init() {}

  /// Piece i's marks: their footage seconds and where they are on the timeline, in order.
  public func marks(_ cut: TimelineCut, _ i: Int) -> (footage: [Double], times: [Double]) {
    guard cut.pieces.indices.contains(i) else { return ([], []) }
    let p = cut.pieces[i], start = cut.starts[i]
    if let k = kept[i], k.start == start, k.piece == p { return (k.footage, k.times) }
    computed += 1
    let f = cut.beatFootage(i), t = cut.beatTimes(i, start: start)
    kept[i] = (p, start, f, t)
    return (f, t)
  }

  /// Piece i's mark nearest timeline time t within `within` seconds (its footage seconds): TimelineCut.beat(near:in:within:).
  public func beat(_ cut: TimelineCut, near t: Double, in i: Int, within: Double) -> Double? {
    Self.nearest(marks(cut, i), to: t, within: within)
  }

  private var keptTracks: [Int: (track: TimelineCut.Track, footage: [Double], times: [Double])] = [:]

  /// Track j's marks (TrackBeats.swift): their seconds of its file and where they are on the timeline, in order, kept
  /// until the track changes.
  public func marks(_ cut: TimelineCut, track j: Int) -> (footage: [Double], times: [Double]) {
    guard cut.tracks.indices.contains(j) else { return ([], []) }
    let t = cut.tracks[j]
    if let k = keptTracks[j], k.track == t { return (k.footage, k.times) }
    computed += 1
    let f = cut.trackBeatFootage(j), times = cut.trackBeatTimes(j)
    keptTracks[j] = (t, f, times)
    return (f, times)
  }

  /// Track j's mark nearest timeline time t within `within` seconds (seconds of its file).
  public func beat(_ cut: TimelineCut, near t: Double, track j: Int, within: Double) -> Double? {
    Self.nearest(marks(cut, track: j), to: t, within: within)
  }

  private var keptOverlays: [Int: (overlay: TimelineCut.ClipOverlayItem, footage: [Double], times: [Double])] = [:]

  /// Overlay j's marks (ClipOverlayBeats.swift): their footage seconds and where they are on the timeline, in order,
  /// kept until the overlay changes.
  public func marks(_ cut: TimelineCut, overlay j: Int) -> (footage: [Double], times: [Double]) {
    guard cut.clipOverlays.indices.contains(j) else { return ([], []) }
    let o = cut.clipOverlays[j]
    if let k = keptOverlays[j], k.overlay == o { return (k.footage, k.times) }
    computed += 1
    let f = cut.clipOverlayBeatFootage(j), times = cut.clipOverlayBeatTimes(j)
    keptOverlays[j] = (o, f, times)
    return (f, times)
  }

  /// Overlay j's mark nearest timeline time t within `within` seconds (its footage seconds).
  public func beat(_ cut: TimelineCut, near t: Double, overlay j: Int, within: Double) -> Double? {
    Self.nearest(marks(cut, overlay: j), to: t, within: within)
  }

  /// Every sound's marks on the timeline (TimelineCut.trackBeatTimes), each track's kept until it changes.
  public func trackTimes(_ cut: TimelineCut) -> [Double] { cut.tracks.indices.flatMap { marks(cut, track: $0).times } }

  static func nearest(_ m: (footage: [Double], times: [Double]), to t: Double, within: Double) -> Double? {
    zip(m.footage, m.times).filter { abs($1 - t) <= within }.min { abs($0.1 - t) < abs($1.1 - t) }?.0
  }
}

extension TimelineCut {
  /// The same for any stretch of the timeline (a video overlay's: ClipOverlayBeats.swift).
  public func laneSound(under a: Double, _ b: Double) -> String? {
    var cover: [String: Double] = [:]
    for t in tracks { let o = min(b, t.to) - max(a, t.from); if o > 0 { cover[t.clip, default: 0] += o } }
    guard let best = cover.max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) }), best.value > (b - a) / 2 else { return nil }
    return best.key
  }
}

extension TimelineCut {
  /// What Auto-generate listens to for piece i, to check its beats still fit when they land: the piece (its marks aside)
  /// and where it starts, and the lane sound under it with every stretch of it. Undo, a trim, a move of the clip or of
  /// that sound while it listens makes it another, and the beats found are thrown away.
  public struct BeatsListen: Equatable, Sendable {
    var piece: Piece
    var start: Double
    var lane: String?
    var stretches: [Track]
  }
  public func beatsListen(_ i: Int) -> BeatsListen? {
    guard pieces.indices.contains(i) else { return nil }
    return beatsListen(pieces[i], start: starts[i])
  }
  /// The same for any piece starting at `start` (a video overlay as a piece: ClipOverlayBeats.swift).
  func beatsListen(_ piece: Piece, start: Double) -> BeatsListen {
    var p = piece
    p.beatMarks = nil
    let lane = laneSound(under: start, start + p.length)
    // (the sound's own marks aside: Beats on a sound, TrackBeats.swift)
    return BeatsListen(piece: p, start: start, lane: lane, stretches: lane.map { c in tracks.filter { $0.clip == c }.map { var t = $0; t.beatMarks = nil; return t } } ?? [])
  }

  /// The lane sound playing under piece `i`, if any.
  public func laneSoundUnder(_ i: Int) -> String? {
    guard pieces.indices.contains(i) else { return nil }
    return laneSound(under: starts[i], starts[i] + pieces[i].length)
  }
}
