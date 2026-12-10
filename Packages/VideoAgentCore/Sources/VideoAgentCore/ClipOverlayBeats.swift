// Beats on a video overlay: the marks a clip has (BeatMarks.swift), kept on the overlay in seconds of its own footage
// (TimelineCut.ClipOverlayItem.beatMarks, the edit's clipOverlays[].beatMarks). So they stay on the same moments whatever
// is done to it: moved along the lane or to another row, trimmed (the ones cut off are kept for a trim back out), split
// (each half keeps them all, each showing the ones on its part), duplicated, sped up or given a curve or a velocity
// effect (each shows where its moment plays), put down onto the main track and lifted back (the clip's own marks:
// TimelineCutOverlaySwitch). Replace drops them (other footage), as a clip's Replace does, and a photo has none.
// Everything is the clip's own workings on the overlay as a piece (ClipOverlayItem.timing: its footage, speed, curve and
// velocity effect) starting where the overlay starts: TimelineCut.beatFootage(_:on:), beatTimes(_:on:start:),
// beatSecond(on:at:), autoBeats(_:start:…) and beatsListen(_:start:), and BeatMarks' adding, deleting and withAuto.
// Nothing draws or plays them: the render never reads them, and nothing that keys a render includes them.
import Foundation

extension TimelineCut {
  /// Whether overlay j can hold marks: a video (a photo has no sound and no footage to mark).
  public func clipOverlayTakesBeats(_ j: Int) -> Bool { clipOverlays.indices.contains(j) && !clipOverlays[j].photo }

  /// How far past an overlay's first or last frame (footage seconds) a mark still counts as on it: a little over half a
  /// thousandth of a second on the timeline, at its speed. An overlay's edges are kept to the thousandth and a mark to a
  /// tenth of that, so an edge trimmed onto its own mark (it catches on it) can land a hair past it, and a mark added on
  /// its very first or last frame a hair outside: both stay on it, at its edge.
  static func clipOverlayBeatSlack(_ o: ClipOverlayItem) -> Double { 0.00056 * max(1, o.averageSpeed, o.curve?.range.upperBound ?? 0) }

  /// Overlay j's marks on the footage it plays (footage seconds), in order.
  public func clipOverlayBeatFootage(_ j: Int) -> [Double] {
    guard clipOverlayTakesBeats(j) else { return [] }
    return Self.beatFootage(clipOverlays[j].beatMarks, on: clipOverlays[j].timing, slack: Self.clipOverlayBeatSlack(clipOverlays[j]))
  }

  /// Where overlay j's marks are on the timeline (seconds), in order: each where its footage's moment plays, through its
  /// speed, curve or velocity effect.
  public func clipOverlayBeatTimes(_ j: Int) -> [Double] {
    guard clipOverlayTakesBeats(j), clipOverlays[j].beatMarks != nil else { return [] }
    return Self.beatTimes(clipOverlays[j].beatMarks, on: clipOverlays[j].timing, start: clipOverlays[j].from, slack: Self.clipOverlayBeatSlack(clipOverlays[j]))
  }

  /// Every overlay's marks on the timeline, for snapping (all but overlay `except`'s, which move with it).
  /// `startingBefore`: only the overlays that start before that second (a main-track clip's end trimmed: the overlays
  /// over later footage move with the trim, so their marks aren't places for the edge to catch).
  public func clipOverlayBeatTimes(except: Int? = nil, startingBefore: Double? = nil) -> [Double] {
    clipOverlays.indices.filter { j in j != except && clipOverlays[j].beatMarks != nil && (startingBefore.map { t in clipOverlays[j].from < t - 1e-6 } ?? true) }
      .flatMap { clipOverlayBeatTimes($0) }
  }

  /// Where every mark of overlay j would be on the timeline as it lies now, those a trim has hidden too (before its
  /// start, past its end): what its own trimmed edge catches on, as a sound's does. They hold still under a trim.
  public func clipOverlayBeatTimesBeyond(_ j: Int) -> [Double] {
    guard clipOverlayTakesBeats(j), let m = clipOverlays[j].beatMarks else { return [] }
    let o = clipOverlays[j], map = o.timing.footageMap()
    return m.all.map { o.from + map.timeline($0) }
  }

  /// The mark of overlay j nearest timeline time t within `within` seconds (its footage seconds), nil for none: the one
  /// Delete beat takes off.
  public func clipOverlayBeat(near t: Double, in j: Int, within: Double) -> Double? {
    BeatTimesCache.nearest((clipOverlayBeatFootage(j), clipOverlayBeatTimes(j)), to: t, within: within)
  }

  /// Add beat: a mark on overlay j at timeline time t (the frame the playhead shows). False on a photo, outside the
  /// overlay, where there's one already, or with it full (BeatMarks.most).
  @discardableResult
  public mutating func addClipOverlayBeat(_ j: Int, at t: Double) -> Bool {
    guard clipOverlayTakesBeats(j) else { return false }
    let o = clipOverlays[j]
    guard let s = Self.beatSecond(on: o.timing, at: t - o.from), let m = (o.beatMarks ?? BeatMarks()).adding(s) else { return false }
    clipOverlays[j].beatMarks = BeatMarks.tidy(m)
    return clipOverlays[j].beatMarks != o.beatMarks
  }

  /// Delete beat: overlay j's mark at footage second `s` taken off, whether added by hand or found.
  @discardableResult
  public mutating func deleteClipOverlayBeat(_ j: Int, footage s: Double) -> Bool {
    guard clipOverlayTakesBeats(j), let m = clipOverlays[j].beatMarks?.deleting(s) else { return false }
    clipOverlays[j].beatMarks = BeatMarks.tidy(m)
    return true
  }

  /// Auto-generate on with the beats found (footage seconds) at `level`, or off (nil): its marks go, those added by hand
  /// stay. Found beats replace the found ones on the footage it plays; found ones beyond it (a split half's, a trimmed
  /// overlay's) stay for a trim back out. False, and nothing changes, when they'd take it past BeatMarks.most.
  @discardableResult
  public mutating func setAutoClipOverlayBeats(_ j: Int, _ found: [Double]?, level: Double? = nil) -> Bool {
    guard clipOverlayTakesBeats(j) else { return false }
    let o = clipOverlays[j]
    guard let m = (o.beatMarks ?? BeatMarks()).withAuto(found, level: level, over: o.a...o.b) else { return false }
    clipOverlays[j].beatMarks = BeatMarks.tidy(m)
    return clipOverlays[j].beatMarks != o.beatMarks
  }

  /// The lane sound Auto-generate listens to for overlay j: the one under most of it (as a clip's: laneSoundUnder), nil
  /// for none, when it listens to the overlay's own sound instead.
  public func laneSoundUnderClipOverlay(_ j: Int) -> String? {
    guard clipOverlays.indices.contains(j) else { return nil }
    return laneSound(under: clipOverlays[j].from, clipOverlays[j].to)
  }

  /// Auto-generate's outcome for overlay j at `level` (AutoBeats, as a clip's), from the stretches heard: the lane
  /// sound's placed on the timeline, or (`ownSound`) its own file's on its footage seconds.
  public func autoClipOverlayBeats(_ j: Int, parts: [Velocity.Placed], ownSound: Bool, audible: Bool, level: Double) -> AutoBeats {
    guard clipOverlayTakesBeats(j) else { return .noSound }
    return Self.autoBeats(clipOverlays[j].timing, start: clipOverlays[j].from, parts: parts, ownSound: ownSound, audible: audible, level: level)
  }

  /// What Auto-generate listens to for overlay j, to check its beats still fit when they land (a clip's BeatsListen): the
  /// overlay as a piece and where it starts, and the lane sound under it with every stretch of it. Undo, a trim, a move,
  /// another speed or other footage while it listens makes it another, and the beats found are thrown away.
  public func clipOverlayBeatsListen(_ j: Int) -> BeatsListen? {
    guard clipOverlayTakesBeats(j) else { return nil }
    return beatsListen(clipOverlays[j].timing, start: clipOverlays[j].from)
  }
}
