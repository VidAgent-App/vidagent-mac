// Volume keyframes, on a sound on the audio lane and on a clip's own sound: the diamond with a song, voice-over or
// extracted sound selected (no graph button: a sound has no Graphs), its diamonds on its block, and Volume's slider
// setting the level of the keyframe under the playhead, adding one there between keyframes, or with none showing the
// whole sound's. The format is Keyframes.swift's: `volume` dB on top of the levelling, as `gainDb` is; a track's `t` a
// second of its sound (as `srcIn`, so a trim, a move or a speed change leaves each where it was on the sound), a clip's a
// second of its footage (its own keyframes, which hold its place too).
// - Between two keyframes the level moves evenly in decibels. Fade in and Fade out still go on top, and the preview's mix
//   and the save's follow the same levels.
// - On a clip, the first change of Volume with keyframes showing gives every keyframe the level it had (the clip's own),
//   as Adjust's does, and from then on the diamond records the level too; a clip whose volume was never keyframed keeps
//   one level, and its keyframes save as before.
// - A split gives each half its keyframes with one at the cut holding the level there; Duplicate copies them.
import Foundation

extension Keyframes {
  /// The level (dB) at moment `s` from the keyframes that set one, evenly in dB between the nearest either side, held
  /// before the first and after the last; nil when none sets one.
  public static func volumeDb(_ list: [Keyframe], at s: Double) -> Double? {
    guard list.contains(where: { $0.volume != nil }) else { return nil }
    return at(list, s, rest: Keyframe(t: 0), only: [\.volume])?.volume
  }
  /// A level in dB as a factor (the mute, -60 dB and below, is silence).
  public static func factor(_ db: Double) -> Double { db <= -60 ? 0 : pow(10, db / 20) }
}

extension EditDocument.Piece {
  /// Its sound's level (dB on top of the levelling) at footage second `s`: its keyframes' there, its own `gainDb` without.
  public func volumeDb(atSource s: Double) -> Double { keyframes.flatMap { Keyframes.volumeDb($0, at: s) } ?? gainDb ?? 0 }
  /// Whether its keyframes change its sound's level.
  public var keyframesVolume: Bool { keyframes?.contains { $0.volume != nil } == true }
}

extension EditDocument.AudioTrack {
  /// Its level (dB on top of the levelling) at source second `s`: its keyframes' there, its own `gainDb` without.
  public func volumeDb(atSource s: Double) -> Double { keyframes.flatMap { Keyframes.volumeDb($0, at: s) } ?? gainDb }
  /// Whether any of it is heard: its own level or a keyframe's above the mute.
  public var heard: Bool { gainDb > -60 || keyframes?.contains { ($0.volume ?? -96) > -60 } == true }
}

extension TimelineCut.Track {
  /// The keyframes it shows: those on the sound it plays (a trim hides the rest).
  public var shownKeyframes: [EditDocument.Keyframe] {
    keyframes.filter { $0.t >= srcIn - Keyframes.same && $0.t <= srcIn + srcLength + Keyframes.same }
  }
  /// Its level (dB) at source second `s`.
  public func volumeDb(atSource s: Double) -> Double { Keyframes.volumeDb(keyframes, at: s) ?? gainDb }
  /// Whether any of it is heard: its own level or a keyframe's above the mute.
  public var heard: Bool { gainDb > TimelineCut.muted || keyframes.contains { ($0.volume ?? -96) > TimelineCut.muted } }
}

extension TimelineCut {
  /// Whether piece `i`'s own sound is heard anywhere: its level, or a keyframe's that brings it above the mute (not Mute
  /// clip audio, which is the whole video's).
  public func pieceHeard(_ i: Int) -> Bool {
    guard pieces.indices.contains(i) else { return false }
    return volume(i) > 0 || pieces[i].keyframes.contains { ($0.volume ?? -96) > Self.muted }
  }

  /// Track `j`'s source second at timeline second `t`, kept on it, to the millisecond (a millionth at another speed).
  func trackKeyframeTime(_ j: Int, at t: Double) -> Double {
    let tr = tracks[j], s = min(tr.srcIn + tr.srcLength, max(tr.srcIn, tr.source(at: t)))
    return tr.speed == 1 ? Self.round(s) : (s * 1_000_000).rounded() / 1_000_000
  }
  /// Where each keyframe track `j` shows sits on the timeline, with its place in its list.
  func trackKeyframeTimes(_ j: Int) -> [(index: Int, time: Double)] {
    guard tracks.indices.contains(j) else { return [] }
    let tr = tracks[j]
    return tr.keyframes.enumerated().compactMap { k, f in
      f.t >= tr.srcIn - Keyframes.same && f.t <= tr.srcIn + tr.srcLength + Keyframes.same ? (k, tr.from + min(tr.length, max(0, (f.t - tr.srcIn) / tr.speed))) : nil
    }
  }

  /// The diamond's + on track `j`: a keyframe at the playhead holding its level there. False when it can't.
  @discardableResult
  public mutating func addTrackKeyframe(_ j: Int, at t: Double) -> Bool {
    guard tracks.indices.contains(j), tracks[j].sound == nil, layerKeyframe(.track(j), at: t) == nil, tracks[j].keyframes.count < Keyframes.most,
          t >= tracks[j].from - 0.0005, t <= tracks[j].to + 0.0005 else { return false }
    let before = tracks[j].keyframes
    tracks[j].keyframes = Keyframes.adding(before, at: trackKeyframeTime(j, at: t), rest: EditDocument.Keyframe(t: 0, volume: tracks[j].gainDb))
    return tracks[j].keyframes != before
  }
  /// The diamond's − on track `j`: the keyframe under the playhead off; the last one it shows leaves the sound at the level
  /// it had there (and takes the hidden ones too).
  @discardableResult
  public mutating func removeTrackKeyframe(_ j: Int, at t: Double) -> Bool {
    guard let k = layerKeyframe(.track(j), at: t) else { return false }
    if tracks[j].shownKeyframes.count == 1 {
      tracks[j].gainDb = Self.tidyDb(tracks[j].volumeDb(atSource: tracks[j].keyframes[k].t), whole: 0)
      tracks[j].keyframes = []
      return true
    }
    tracks[j].keyframes = Keyframes.removing(tracks[j].keyframes, at: k)
    return true
  }

  public func trackRowMuted(_ row: Int, shown: Int) -> Bool {
    let rows = trackRows
    return tracks.indices.contains { tracks[$0].rowMuted && min(rows[$0], shown - 1) == row }
  }
  /// The audio lane's row muted or unmuted: every sound on it, its level and keyframes kept for the unmute.
  public mutating func setTrackRowMuted(_ row: Int, _ muted: Bool, shown: Int) {
    let rows = trackRows
    for j in tracks.indices where min(rows[j], shown - 1) == row {
      tracks[j].rowMuted = muted
      setTrackMuted(j, muted)
    }
  }

  /// Mutes or unmutes track `j` across both its base `gainDb` and any volume keyframes while preserving the
  /// authored gain and volume envelope in `preMute` so unmuting restores the exact original mix.
  public mutating func setTrackMuted(_ j: Int, _ muted: Bool) {
    guard tracks.indices.contains(j) else { return }
    if muted {
      if tracks[j].heard {
        let savedKFs = tracks[j].keyframes.compactMap { kf in
          kf.volume.map { Track.MuteSnapshot.SavedVolume(t: kf.t, volume: $0) }
        }
        tracks[j].preMute = Track.MuteSnapshot(gainDb: tracks[j].gainDb, keyframeVolumes: savedKFs)
      }
      tracks[j].gainDb = Self.muted
      for k in tracks[j].keyframes.indices where tracks[j].keyframes[k].volume != nil {
        tracks[j].keyframes[k].volume = Self.muted
      }
    } else if let saved = tracks[j].preMute {
      tracks[j].gainDb = saved.gainDb
      let fallback = saved.gainDb > Self.muted ? saved.gainDb : 0
      let savedEnvelope = saved.keyframeVolumes.map { EditDocument.Keyframe(t: $0.t, volume: $0.volume) }
      for k in tracks[j].keyframes.indices where tracks[j].keyframes[k].volume != nil {
        let kt = tracks[j].keyframes[k].t
        let restored = Keyframes.volumeDb(savedEnvelope, at: kt) ?? fallback
        tracks[j].keyframes[k].volume = Self.tidyDb(restored, whole: 0)
      }
      tracks[j].preMute = nil
    } else {
      setTrackVolume(j, 1)
      for k in tracks[j].keyframes.indices where tracks[j].keyframes[k].volume != nil {
        tracks[j].keyframes[k].volume = 0
      }
    }
  }

  /// Track `j`'s volume as a factor at timeline second `t` (Volume's slider: its keyframes' level there).
  public func trackVolume(_ j: Int, at t: Double) -> Double {
    guard tracks.indices.contains(j) else { return 1 }
    guard !tracks[j].keyframes.isEmpty else { return trackVolume(j) }
    let s = layerKeyframe(.track(j), at: t).map { tracks[j].keyframes[$0].t } ?? trackKeyframeTime(j, at: t)
    return Keyframes.factor(tracks[j].volumeDb(atSource: s))
  }
  /// Piece `i`'s volume as a factor at timeline second `t` (its keyframes' level there).
  public func volume(_ i: Int, at t: Double) -> Double {
    guard pieces.indices.contains(i) else { return 1 }
    guard pieces[i].keyframes.contains(where: { $0.volume != nil }) else { return volume(i) }
    return Keyframes.factor(Keyframes.volumeDb(pieces[i].keyframes, at: toolSource(i, at: t)) ?? pieces[i].gainDb ?? 0)
  }

  /// A factor as dB as Volume keeps it (to a tenth; the mute at nothing).
  static func db(_ v: Double) -> Double { v <= 0.001 ? muted : (20 * log10(v) * 10).rounded() / 10 }
  /// A level kept as a whole sound keeps it: the mute at -60, `whole` for unchanged.
  static func tidyDb(_ db: Double, whole: Double) -> Double { db <= muted ? muted : abs(db) < 0.05 ? whole : (db * 10).rounded() / 10 }

  /// Track `j`'s Volume set at the playhead `t`: on its keyframe there, on one added there between the keyframes it shows,
  /// or with none showing the whole sound's (its hidden ones go). The level it has there already changes nothing.
  @discardableResult
  public mutating func setTrackVolume(_ j: Int, _ v: Double, at t: Double) -> KeyframeEdit {
    guard tracks.indices.contains(j), v.isFinite else { return .unchanged }
    let db = Self.db(v), owner = KeyframeOwner.track(j)
    guard !tracks[j].shownKeyframes.isEmpty else {
      let was = tracks[j]
      tracks[j].keyframes = []
      setTrackVolume(j, v)
      return tracks[j] == was ? .unchanged : .changed
    }
    let on = layerKeyframe(owner, at: t), s = on.map { tracks[j].keyframes[$0].t } ?? trackKeyframeTime(j, at: t)
    if abs(tracks[j].volumeDb(atSource: s) - db) < 0.05 || (db <= Self.muted && tracks[j].volumeDb(atSource: s) <= Self.muted) { return .unchanged }
    var list = tracks[j].keyframes
    let k: Int
    if let on { k = on } else {
      guard list.count < Keyframes.most else { return .full }
      list = Keyframes.adding(list, at: s, rest: EditDocument.Keyframe(t: 0, volume: tracks[j].gainDb))
      guard let added = Keyframes.index(list, at: s) else { return .unchanged }
      k = added
    }
    list[k].volume = db
    tracks[j].keyframes = list
    if v > 0.001 { tracks[j].preMute = nil }
    return .changed
  }

  /// Directly updates a specific volume keyframe `k` on track `j` (used by desktop on-clip diamond dragging).
  @discardableResult
  public mutating func setTrackKeyframeVolume(_ j: Int, keyframeIndex k: Int, volume v: Double) -> Bool {
    guard tracks.indices.contains(j), tracks[j].keyframes.indices.contains(k), v.isFinite else { return false }
    let db = Self.db(v)
    if let cur = tracks[j].keyframes[k].volume, abs(cur - db) < 0.05 { return false }
    tracks[j].keyframes[k].volume = db
    if v > 0.001 { tracks[j].preMute = nil }
    return true
  }

  /// Piece `i`'s Volume set at the playhead `t`: on its keyframe there, on one added there between the keyframes it
  /// shows, or with none showing the whole clip's. The first time, every keyframe is given the level it had (the clip's
  /// own), as Adjust's. The level it has there already changes nothing.
  @discardableResult
  public mutating func setVolume(_ i: Int, _ v: Double, at t: Double) -> KeyframeEdit {
    guard pieces.indices.contains(i), v.isFinite else { return .unchanged }
    guard !pieces[i].shownKeyframes.isEmpty else {
      let was = pieces[i]
      // (the levels hidden keyframes hold, those a trim cut off, go: the whole clip's level is what's heard now)
      for k in pieces[i].keyframes.indices { pieces[i].keyframes[k].volume = nil }
      setVolume(i, v)
      return pieces[i] == was ? .unchanged : .changed
    }
    let db = Self.db(v), on = keyframe(i, at: t), s = on.map { pieces[i].keyframes[$0].t } ?? keyframeTime(i, at: t)
    let now = Keyframes.volumeDb(pieces[i].keyframes, at: s) ?? pieces[i].gainDb ?? 0
    if abs(now - db) < 0.05 || (db <= Self.muted && now <= Self.muted) { return .unchanged }
    if on == nil, pieces[i].keyframes.count >= Keyframes.most { return .full }
    if !pieces[i].keyframes.contains(where: { $0.volume != nil }) {
      let own = pieces[i].gainDb ?? 0
      for k in pieces[i].keyframes.indices { pieces[i].keyframes[k].volume = own }
    }
    let k: Int
    if let on { k = on } else {
      pieces[i].keyframes = Keyframes.adding(pieces[i].keyframes, at: s, rest: pieces[i].keyframeRest, under: editAdjust)
      guard let added = Keyframes.index(pieces[i].keyframes, at: s) else { return .unchanged }
      k = added
    }
    pieces[i].keyframes[k].volume = db
    return .changed
  }
}
