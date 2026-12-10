// Beats on a sound: the marks a clip has (BeatMarks.swift), kept on an audio track in seconds of its own file
// (TimelineCut.Track.beatMarks, the edit's audio.tracks[].beatMarks). So they stay on the same moments of the sound
// whatever is done to its block: moved, trimmed (the ones cut off are kept for a trim back out), split (each half keeps
// them all, each showing the ones on its part), duplicated, cut with its picture (cutSynced). A sound swapped for another
// drops them. A built-in sound effect is saved another way (audio.sounds) and has none. At
// its Speed a mark shows at `from + (s - srcIn) / speed` (Track.timeline(of:)). Nothing draws or plays them: the render
// never reads a track's marks (EditDocument.AudioTrack doesn't have them), and the render stamp leaves them out
// (Exporter.withoutCover). Dragged edges, blocks and the playhead catch on them.
import Foundation

extension TimelineCut {
  /// Whether track j can hold marks: a sound from a file (not a built-in sound effect).
  public func trackTakesBeats(_ j: Int) -> Bool { tracks.indices.contains(j) && tracks[j].sound == nil }

  /// Track j's marks on the part of its file it plays (seconds of the file), in order.
  public func trackBeatFootage(_ j: Int) -> [Double] {
    guard trackTakesBeats(j), let m = tracks[j].beatMarks else { return [] }
    let t = tracks[j], e = 1e-6
    return m.all.filter { $0 >= t.srcIn - e && $0 <= t.srcIn + t.srcLength + e }
  }

  /// Where track j's marks are on the timeline (seconds), in order.
  public func trackBeatTimes(_ j: Int) -> [Double] {
    guard tracks.indices.contains(j) else { return [] }
    let t = tracks[j]
    return trackBeatFootage(j).map { min(t.to, max(t.from, t.timeline(of: $0))) }
  }

  /// Every sound's marks on the timeline, for snapping (all but track `except`'s).
  public func trackBeatTimes(except: Int? = nil) -> [Double] {
    tracks.indices.filter { $0 != except }.flatMap { trackBeatTimes($0) }
  }

  /// The mark of track j nearest timeline time t within `within` seconds (seconds of its file), nil for none: the one
  /// Delete beat takes off.
  public func trackBeat(near t: Double, in j: Int, within: Double) -> Double? {
    BeatTimesCache.nearest((trackBeatFootage(j), trackBeatTimes(j)), to: t, within: within)
  }

  /// Add beat: a mark on track j at timeline time t. False on a built-in sound, outside the block, where there's one
  /// already, or with the sound full (BeatMarks.most).
  @discardableResult
  public mutating func addTrackBeat(_ j: Int, at t: Double) -> Bool {
    guard trackTakesBeats(j) else { return false }
    let tr = tracks[j], off = t - tr.from
    guard off >= -1e-6, off <= tr.length + 1e-6 else { return false }
    let s = BeatMarks.round(tr.source(at: tr.from + min(tr.length, max(0, off))))
    guard let m = (tr.beatMarks ?? BeatMarks()).adding(s) else { return false }
    tracks[j].beatMarks = BeatMarks.tidy(m)
    return tracks[j].beatMarks != tr.beatMarks
  }

  /// Delete beat: track j's mark at second `s` of its file taken off, whether added by hand or found.
  @discardableResult
  public mutating func deleteTrackBeat(_ j: Int, footage s: Double) -> Bool {
    guard trackTakesBeats(j), let m = tracks[j].beatMarks?.deleting(s) else { return false }
    tracks[j].beatMarks = BeatMarks.tidy(m)
    return true
  }

  /// Auto-generate on with the beats found (seconds of the file) at `level`, or off (nil): its marks go, those added by
  /// hand stay. Found beats replace the found ones in `heard` (the part of the file listened to; left out, the part the
  /// block plays); found ones beyond it stay. False, and nothing changes, when they'd take the sound past BeatMarks.most.
  @discardableResult
  public mutating func setAutoTrackBeats(_ j: Int, _ found: [Double]?, level: Double? = nil, heard: ClosedRange<Double>? = nil) -> Bool {
    guard trackTakesBeats(j) else { return false }
    let tr = tracks[j]
    guard let m = (tr.beatMarks ?? BeatMarks()).withAuto(found, level: level, over: heard ?? tr.srcIn...(tr.srcIn + tr.srcLength)) else { return false }
    tracks[j].beatMarks = BeatMarks.tidy(m)
    return tracks[j].beatMarks != tr.beatMarks
  }

  /// Auto-generate's beats for track j (seconds of its file) from its own sound: `sound`, the beats found in its file,
  /// placed on the file's own seconds (Velocity.placed with the file standing for the timeline), over the part of the file
  /// listened to (`heard`: the whole of a song, so a trim back out shows its beats too). Kept at `level` as a clip's are
  /// (every how many, counted from the song's bar's first beat, the fourth stop with the strongest off-beats:
  /// Velocity.pick); when that leaves the part the block plays
  /// with none while it has a beat on it, counted from the first beat on that part instead, so no level leaves it bare.
  public func autoTrackBeats(_ j: Int, sound p: Velocity.Placed, heard: ClosedRange<Double>, level: Double) -> [Double] {
    guard trackTakesBeats(j) else { return [] }
    let tr = tracks[j], n = BeatMarks.every(level), strong = BeatMarks.strongOffBeats(level), e = 1e-6, a = tr.srcIn, b = tr.srcIn + tr.srcLength
    // (pick leaves out a beat within a tenth of a second of either end of what it's given: given a little more, none is)
    let lo = heard.lowerBound - 0.2, length = heard.upperBound - heard.lowerBound + 0.4
    let order = p.beats.indices.sorted { p.beats[$0] < p.beats[$1] }, beats = order.map { p.beats[$0] }
    let strengths = p.strengths.flatMap { s in s.count == p.beats.count ? order.map { s[$0] } : nil }
    // which beats pick keeps, then those beats themselves: pick answers in shares of the length, rounded, which over a
    // long file would move a mark by up to half a millisecond (and a beat at 0 s to just before it)
    func picked(from origin: Double) -> [Double] {
      let near = Velocity.pick(beats, downbeat: origin, musicStarts: p.musicStarts, start: lo, length: length, every: n, interval: p.interval,
                               strengths: strengths, strongOffBeats: strong).map { lo + $0 * length }
      var out: [Double] = [], k = 0
      for s in near {
        while k + 1 < beats.count, abs(beats[k + 1] - s) <= abs(beats[k] - s) { k += 1 }
        if k < beats.count, abs(beats[k] - s) < 0.002 { out.append(BeatMarks.round(max(0, beats[k]))) }
      }
      return out
    }
    func onBlock(_ s: Double) -> Bool { s >= a - e && s <= b + e }
    let byBar = picked(from: p.downbeat)
    if n > 1, !byBar.contains(where: onBlock), let first = p.beats.first(where: { onBlock($0) && $0 >= p.musicStarts - 0.02 }) { return picked(from: first) }
    return byBar
  }

  /// Auto-generate's outcome for track j at `level` (AutoBeats, as a clip's): no sound (`audible`: some was read and it
  /// wasn't silence), sound with no steady beat in it, beats but none on the part the block plays, or the beats.
  public func autoTrackBeats(_ j: Int, sound: Velocity.Placed?, heard: ClosedRange<Double>, audible: Bool, level: Double) -> AutoBeats {
    guard audible, trackTakesBeats(j) else { return .noSound }
    guard let sound, !sound.beats.isEmpty else { return .noBeats }
    let found = autoTrackBeats(j, sound: sound, heard: heard, level: level)
    let tr = tracks[j], e = 1e-6
    return found.contains { $0 >= tr.srcIn - e && $0 <= tr.srcIn + tr.srcLength + e } ? .found(found) : .noneOnClip
  }

  /// What Auto-generate listens to for track j, to check its beats still fit when they land: the track, its marks aside.
  /// Undo, a trim, a move or another sound in its place while it listens makes it another, and the beats are thrown away.
  public func trackBeatsListen(_ j: Int) -> Track? {
    guard trackTakesBeats(j) else { return nil }
    var t = tracks[j]
    t.beatMarks = nil
    return t
  }
}
