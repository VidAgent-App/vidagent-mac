// Beats on a sound on the audio lane (TrackBeats.swift): the marks kept on the track in seconds of its own file through
// a move, both trims (and back out), a split, a duplicate, a cut made with its picture, save and reopen; Auto-generate on
// a made-up click track at each strength; the marks as snap points; the render and its keys ignoring them; and a seeded
// random walk of all of those.
import Testing
import Foundation
@testable import VideoAgentCore

@Suite struct TrackBeatsTests {
  /// A 7 s video with a song on the lane from 1 s to 6 s, playing its file from 2 s (so file second s shows at s - 1).
  static let edit: [String: Any] = [
    "format": ["width": 180, "height": 320, "fps": 30],
    "pieces": [["clip": "c", "in": 1.0, "out": 5.0], ["clip": "c", "in": 6.0, "out": 9.0]],
    "audio": ["tracks": [["clip": "song", "srcIn": 2.0, "from": 1.0, "to": 6.0, "gainDb": -6.0, "fadeInMs": 0.0, "fadeOutMs": 0.0, "title": "Song"]]],
  ]
  static let lengths = ["c": 12.0, "song": 20.0]
  static func cut(_ e: [String: Any] = edit) -> TimelineCut { TimelineCut(edit: e, sourceLength: lengths) }
  static func reopened(_ c: TimelineCut, from e: [String: Any] = edit) -> TimelineCut { TimelineCut(edit: c.apply(to: e), sourceLength: lengths) }
  static func near(_ a: [Double], _ b: [Double], _ e: Double = 1e-3) -> Bool { a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) <= e } }
  static func saved(_ c: TimelineCut, from e: [String: Any] = edit) -> [[String: Any]] {
    ((c.apply(to: e)["audio"] as? [String: Any])?["tracks"] as? [[String: Any]]) ?? []
  }

  @Test func addAndDeleteAtATime() throws {
    var c = Self.cut()
    do { let ok = c.addTrackBeat(0, at: 1.5); #expect(ok) }
    do { let ok = c.addTrackBeat(0, at: 3.0); #expect(ok) }
    do { let ok = c.addTrackBeat(0, at: 3.0); #expect(!ok, "one there already") }
    do { let ok = c.addTrackBeat(0, at: 0.5); #expect(!ok, "before the block") }
    do { let ok = c.addTrackBeat(0, at: 6.5); #expect(!ok, "after the block") }
    #expect(c.trackBeatFootage(0) == [2.5, 4.0], "seconds of the song's own file")
    #expect(Self.near(c.trackBeatTimes(0), [1.5, 3.0]))
    let s = try #require(c.trackBeat(near: 3.004, in: 0, within: 0.01))
    #expect(s == 4.0)
    #expect(c.trackBeat(near: 3.2, in: 0, within: 0.01) == nil)
    do { let ok = c.deleteTrackBeat(0, footage: s); #expect(ok) }
    #expect(c.trackBeatFootage(0) == [2.5])
    do { let ok = c.deleteTrackBeat(0, footage: 2.5); #expect(ok) }
    #expect(c.tracks[0].beatMarks == nil, "nothing left: none, as an old edit")
    do { let ok = c.deleteTrackBeat(0, footage: 2.5); #expect(!ok) }
    #expect(c.pieces.allSatisfy { $0.beatMarks == nil }, "the clips' own marks are another thing")
  }

  @Test func aMoveTakesThemAlong() throws {
    var c = Self.cut()
    c.addTrackBeat(0, at: 1.5); c.addTrackBeat(0, at: 3.0)
    c.moveTrack(0, to: 0.25)
    #expect(c.trackBeatFootage(0) == [2.5, 4.0], "the same moments of the song")
    #expect(Self.near(c.trackBeatTimes(0), [0.75, 2.25]), "where the block now plays them")
  }

  @Test func trimsHideThemAndBringThemBack() throws {
    var c = Self.cut()
    c.addTrackBeat(0, at: 1.5); c.addTrackBeat(0, at: 3.0); c.addTrackBeat(0, at: 5.5)
    c.trimTrackStart(0, to: 2.0)                         // the song now plays from 3 s of its file
    #expect(c.trackBeatFootage(0) == [4.0, 6.5])
    #expect(Self.near(c.trackBeatTimes(0), [3.0, 5.5]), "the ones left stay put on the timeline")
    c.trimTrackEnd(0, to: 5.0)
    #expect(Self.near(c.trackBeatTimes(0), [3.0]))
    #expect(c.tracks[0].beatMarks?.all == [2.5, 4.0, 6.5], "the ones cut off are kept")
    c.trimTrackStart(0, to: 1.0); c.trimTrackEnd(0, to: 6.0)
    #expect(Self.near(c.trackBeatTimes(0), [1.5, 3.0, 5.5]), "and come back with a trim out")
    // an edge on a mark keeps it
    c.trimTrackEnd(0, to: 5.5)
    #expect(Self.near(c.trackBeatTimes(0), [1.5, 3.0, 5.5]))
  }

  @Test func aSplitKeepsEachWhereItWas() throws {
    var c = Self.cut()
    c.addTrackBeat(0, at: 1.5); c.addTrackBeat(0, at: 3.0); c.addTrackBeat(0, at: 5.5)
    let before = c.trackBeatTimes()
    do { let ok = c.splitTrack(0, at: 4.0); #expect(ok) }
    #expect(Self.near(c.trackBeatTimes(0), [1.5, 3.0]))
    #expect(Self.near(c.trackBeatTimes(1), [5.5]))
    #expect(Self.near(c.trackBeatTimes(), before), "nothing moved or went")
    #expect(c.tracks[0].beatMarks == c.tracks[1].beatMarks, "each half keeps them all, for a trim back out")
    c.trimTrackEnd(0, to: 6.0)
    #expect(Self.near(c.trackBeatTimes(0), [1.5, 3.0, 5.5]))
    // a split on a mark: it shows on both edges, one dot's place
    var d = Self.cut()
    d.addTrackBeat(0, at: 3.0)
    d.splitTrack(0, at: 3.0)
    #expect(Self.near(d.trackBeatTimes(0), [3.0]) && Self.near(d.trackBeatTimes(1), [3.0]))
  }

  @Test func aDuplicateHasThemToo() throws {
    var c = Self.cut()
    c.addTrackBeat(0, at: 1.5); c.addTrackBeat(0, at: 3.0)
    let copy = c.duplicateTrack(0)
    let j = try #require(copy)
    #expect(c.tracks[j].beatMarks == c.tracks[0].beatMarks)
    #expect(Self.near(c.trackBeatTimes(j), [6.5, 8.0]), "the copy follows on: its dots with it")
    c.deleteTrackBeat(j, footage: 2.5)
    #expect(Self.near(c.trackBeatTimes(0), [1.5, 3.0]), "the copy's are its own")
  }

  /// A clip's sound extracted to the lane is cut as its picture is (cutSynced: deleting a word cuts both alike): each
  /// part keeps the marks, on their moments.
  @Test func cutWithItsPictureTheyStayOnTheirMoments() throws {
    var c = TimelineCut(edit: ["pieces": [["clip": "V", "in": 0.0, "out": 5.0, "gainDb": -60.0]],
                               "audio": ["tracks": [["clip": "V", "srcIn": 0.0, "from": 0.0, "to": 5.0, "fadeInMs": 12.0, "fadeOutMs": 12.0,
                                                     "beatMarks": ["marks": [0.5, 3.0]]]]]],
                        sourceLength: ["V": 9])
    #expect(c.syncedTracks() == [0: [0]])
    #expect(Self.near(c.trackBeatTimes(0), [0.5, 3.0]))
    let r = c.deleteCaptionWords(["V:1.000"], words: TimelineCutWordsTests.vWords, dips: [:])   // "um": 0.97…1.33 s goes
    #expect(abs(r.cut - 0.36) < 0.0011)
    #expect(c.tracks.count == 2, "\(c.tracks.map { ($0.srcIn, $0.from, $0.to) })")
    #expect(c.tracks.allSatisfy { $0.beatMarks == BeatMarks(marks: [0.5, 3.0]) }, "each part keeps them all")
    #expect(Self.near(c.trackBeatTimes(0), [0.5]))
    #expect(Self.near(c.trackBeatTimes(1), [3.0 - r.cut]), "still on its moment of the picture: \(c.trackBeatTimes(1))")
  }

  @Test func savedAndReopened() throws {
    var c = Self.cut()
    c.addTrackBeat(0, at: 3.0); c.addTrackBeat(0, at: 1.5)
    c.setAutoTrackBeats(0, [3.2, 9.0, 2.2], level: 0.5, heard: 0...20)
    let d = Self.saved(c)
    #expect(d.count == 1)
    let m = try #require(d[0]["beatMarks"] as? [String: Any])
    #expect(m["marks"] as? [Double] == [2.5, 4.0])
    #expect(m["auto"] as? [Double] == [2.2, 3.2, 9.0], "in order, the one past the block's end kept")
    #expect(m["level"] as? Double == 0.5)
    #expect(d[0]["title"] as? String == "Song" && d[0]["gainDb"] as? Double == -6, "the rest of the track as it was")
    let again = Self.reopened(c)
    #expect(again.tracks == c.tracks)
    #expect(Self.near(again.trackBeatTimes(0), [1.2, 1.5, 2.2, 3.0]))
    // every mark off: the field goes, as an old edit
    var none = again
    none.setAutoTrackBeats(0, nil)
    none.deleteTrackBeat(0, footage: 2.5); none.deleteTrackBeat(0, footage: 4.0)
    #expect(Self.saved(none, from: c.apply(to: Self.edit))[0]["beatMarks"] == nil)
    #expect(Self.cut().tracks[0].beatMarks == nil, "an old edit reads as none")
  }

  @Test func nonsenseIsTidiedAndNeverStopsTheEditOpening() throws {
    func track(_ marks: Any) -> TimelineCut {
      var e = Self.edit
      e["audio"] = ["tracks": [["clip": "song", "srcIn": 2.0, "from": 1.0, "to": 6.0, "beatMarks": marks]]]
      return Self.cut(e)
    }
    #expect(track(["marks": [4.0, 2.5, 2.5, 2.50001], "level": 7]).tracks[0].beatMarks == BeatMarks(marks: [2.5, 4.0]))
    #expect(track(["marks": "every beat"]).tracks[0].beatMarks == nil)
    #expect(track([1, 2]).tracks.count == 1 && track([1, 2]).tracks[0].beatMarks == nil)
    #expect(track(["auto": [Double]()]).tracks[0].beatMarks == BeatMarks(auto: []), "Auto-generate on, every found one deleted")
    // the render's reading of the edit doesn't care either
    var e = Self.edit
    e["audio"] = ["tracks": [["clip": "song", "srcIn": 2.0, "from": 1.0, "to": 6.0, "beatMarks": "nonsense"]]]
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: e))
    #expect(doc.audio.tracks.count == 1)
  }

  /// A built-in sound effect (when present) has no marks; a sound swapped for another loses them.
  @Test func aBuiltInSoundHasNoneAndAnotherSoundDropsThem() throws {
    var c = Self.cut()
    if let name = SoundLibrary.timing.keys.sorted().first {
      let added = c.addSound(name, at: 2.0)
      let k = try #require(added)
      #expect(!c.trackTakesBeats(k))
      do { let ok = c.addTrackBeat(k, at: 2.05); #expect(!ok) }
      do { let ok = c.setAutoTrackBeats(k, [0.1]); #expect(!ok) }
      #expect(c.trackBeatTimes(k).isEmpty)
    }
    c.addTrackBeat(0, at: 3.0)
    c.setTrackSound(0, clip: "other", srcIn: 0, title: "Other")
    #expect(c.tracks[0].beatMarks == nil, "its beats were on the old sound's moments")
  }

  @Test func theyAreSnapPointsButNotForTheirOwnBlock() throws {
    var c = Self.cut()
    c.addTrackBeat(0, at: 2.7)
    #expect(c.snapPoints().contains { abs($0 - 2.7) < 1e-9 })
    #expect(TimelineCut.snap(2.74, to: c.snapPoints(), within: 0.1) == 2.7, "a dragged edge or block catches on it")
    #expect(!c.snapPoints(exceptTrack: 0).contains { abs($0 - 2.7) < 1e-9 }, "its own marks move with it")
    // a mark past the video's end is still one (a last clip pulled out to it lands on it)
    c.moveTrack(0, to: 4.0)
    #expect(c.snapPoints().contains { abs($0 - 5.7) < 1e-9 })
  }

  @Test func autoGenerateOffKeepsTheOnesByHand() throws {
    var c = Self.cut()
    c.addTrackBeat(0, at: 1.5)
    do { let ok = c.setAutoTrackBeats(0, [2.5, 3.0, 3.5], level: 1, heard: 0...20); #expect(ok) }
    #expect(c.tracks[0].beatMarks == BeatMarks(marks: [2.5], auto: [3.0, 3.5], level: 1), "the one on a mark by hand is that mark")
    // found again at another level: the found ones in what was heard are replaced, those beyond it stay
    do { let ok = c.setAutoTrackBeats(0, [3.0], level: 0, heard: 0...3.2); #expect(ok) }
    #expect(c.tracks[0].beatMarks == BeatMarks(marks: [2.5], auto: [3.0, 3.5]))
    do { let ok = c.setAutoTrackBeats(0, nil); #expect(ok) }
    #expect(c.tracks[0].beatMarks == BeatMarks(marks: [2.5]))
    do { let ok = c.setAutoTrackBeats(0, nil); #expect(!ok, "off already") }
  }

  /// The finder on a made-up click track (120 BPM, a click every half second from 0.3 s) gives the beats it should at
  /// each strength: Intense every beat, the middle stop every other, the second every 4th, Light every 8th; over the whole
  /// song, so a trim back out shows its beats too.
  @Test func autoGenerateOnAClickTrackAtEachStrength() throws {
    let g = try BeatMarksTests.clickGrid(bpm: 120, lead: 0.3, seconds: 20)
    #expect(abs(g.bpm - 120) < 0.3)
    let sound = Velocity.placed(BeatMarks.kept(g, ownSound: false), listenedFrom: 0, heard: Velocity.Heard(srcIn: 0, from: 0, to: 20))
    var c = Self.cut()
    let every = c.autoTrackBeats(0, sound: sound, heard: 0...20, level: 1)
    let clicks = stride(from: 0.3, through: 19.8, by: 0.5).map { $0 }   // (the finder's beats run on to the song's end)
    #expect(every.count >= clicks.count - 1 && every.allSatisfy { e in clicks.contains { abs($0 - e) < 0.03 } }, "every click, on the click: \(every) of \(g.beats)")
    #expect(every.contains { abs($0 - 0.3) < 0.03 }, "the song's first beat too")
    let half = c.autoTrackBeats(0, sound: sound, heard: 0...20, level: 0.5), fourth = c.autoTrackBeats(0, sound: sound, heard: 0...20, level: 0.25)
    let light = c.autoTrackBeats(0, sound: sound, heard: 0...20, level: 0), strong = c.autoTrackBeats(0, sound: sound, heard: 0...20, level: 0.75)
    #expect(abs(half.count * 2 - every.count) <= 1 && Set(half).isSubset(of: Set(every)), "the middle stop: every other (\(half))")
    #expect(abs(fourth.count * 4 - every.count) <= 3 && Set(fourth).isSubset(of: Set(half)), "stop 2: every 4th (\(fourth))")
    #expect(abs(light.count * 8 - every.count) <= 7 && Set(light).isSubset(of: Set(fourth)), "Light: every 8th (\(light))")
    #expect(strong.count > half.count && strong.count < every.count && Set(half).isSubset(of: Set(strong)) && Set(strong).isSubset(of: Set(every)),
            "stop 4: every other and some off-beats (\(strong.count) of \(every.count))")
    #expect(zip(fourth, fourth.dropFirst()).allSatisfy { abs(($1 - $0) - 2.0) < 0.05 }, "a bar apart")
    #expect(zip(light, light.dropFirst()).allSatisfy { abs(($1 - $0) - 4.0) < 0.05 }, "two bars apart")
    #expect(zip(half, half.dropFirst()).allSatisfy { abs(($1 - $0) - 1.0) < 0.05 })
    // on the block (the song's 2…7 s at 1…6 s): the clicks at 2.3, 2.8 … 6.8 s of the file
    guard case .found(let found) = c.autoTrackBeats(0, sound: sound, heard: 0...20, audible: true, level: 1) else { Issue.record("no beats"); return }
    do { let ok = c.setAutoTrackBeats(0, found, level: 1, heard: 0...20); #expect(ok) }
    #expect(Self.near(c.trackBeatTimes(0), stride(from: 1.3, to: 5.9, by: 0.5).map { $0 }, 0.03), "\(c.trackBeatTimes(0))")
    #expect(c.tracks[0].beatMarks?.autoOn == true && c.tracks[0].beatMarks?.levelSetting == 1)
    c.trimTrackEnd(0, to: 8.0)
    #expect(c.trackBeatTimes(0).count == 14, "pulled out, the rest of the song's beats are there: \(c.trackBeatTimes(0))")
    // Light on the block, then off
    guard case .found(let few) = c.autoTrackBeats(0, sound: sound, heard: 0...20, audible: true, level: 0) else { Issue.record("no beats at Light"); return }
    do { let ok = c.setAutoTrackBeats(0, few, level: 0, heard: 0...20); #expect(ok) }
    #expect((1...2).contains(c.trackBeatTimes(0).count), "\(c.trackBeatTimes(0))")
    c.setAutoTrackBeats(0, nil)
    #expect(c.tracks[0].beatMarks == nil)
  }

  @Test func eachOutcomeSaysWhatIsTrue() throws {
    let c = Self.cut()
    let beats = Velocity.Placed(beats: stride(from: 10.0, to: 19.0, by: 0.5).map { $0 }, downbeat: 10, musicStarts: 10, interval: 0.5)
    #expect(c.autoTrackBeats(0, sound: beats, heard: 0...20, audible: false, level: 1) == .noSound)
    #expect(c.autoTrackBeats(0, sound: nil, heard: 0...20, audible: true, level: 1) == .noBeats)
    #expect(c.autoTrackBeats(0, sound: Velocity.Placed(beats: [], downbeat: 0, musicStarts: 0, interval: 0.5), heard: 0...20, audible: true, level: 1) == .noBeats)
    #expect(c.autoTrackBeats(0, sound: beats, heard: 0...20, audible: true, level: 1) == .noneOnClip, "the song's beats start after the part on the timeline")
    var later = c
    later.trimTrackEnd(0, to: 6.9)                        // (as far as the video's last clip lets a test go: still short of 10 s)
    #expect(later.autoTrackBeats(0, sound: beats, heard: 0...20, audible: true, level: 1) == .noneOnClip)
  }

  /// No level leaves a block that has a beat on it with none: where no bar's first beat falls on the part it plays, Light
  /// and the middle stop count from the first beat on it.
  @Test func noLevelLeavesABlockWithABeatBare() throws {
    var rng = VelocityInvariantTests.Seeded(state: 11)
    for _ in 0..<300 {
      let interval = Double.random(in: 0.3...1.0, using: &rng), first = Double.random(in: 0...2, using: &rng)
      let beats = stride(from: first, to: 20, by: interval).map { $0 }
      let sound = Velocity.Placed(beats: beats, downbeat: first + interval * Double(Int.random(in: 0..<4, using: &rng)), musicStarts: first, interval: interval)
      var c = Self.cut()
      let from = Double.random(in: 0...4, using: &rng), length = Double.random(in: 0.3...2.5, using: &rng)
      c.moveTrack(0, to: from); c.trimTrackEnd(0, to: from + length)
      let t = c.tracks[0], on = { (s: Double) in s >= t.srcIn - 1e-6 && s <= t.srcIn + t.length + 1e-6 }
      let every = c.autoTrackBeats(0, sound: sound, heard: 0...20, level: 1).filter(on)
      for level in [0.0, 0.5] {
        let kept = c.autoTrackBeats(0, sound: sound, heard: 0...20, level: level).filter(on)
        #expect(every.isEmpty == kept.isEmpty, "level \(level): \(kept) of \(every)")
        #expect(kept.allSatisfy { k in every.contains { abs($0 - k) < 1e-3 } })
        #expect(kept.count <= every.count)
      }
    }
  }

  @Test func aFullSoundRefusesRatherThanDrops() throws {
    var c = Self.cut()
    let many = (0..<BeatMarks.most).map { 2.0 + Double($0) * 0.002 }
    do { let ok = c.setAutoTrackBeats(0, many, level: 1, heard: 0...20); #expect(ok) }
    #expect(c.tracks[0].beatMarks?.all.count == BeatMarks.most)
    do { let ok = c.addTrackBeat(0, at: 5.9); #expect(!ok, "full") }
    let kept = c.tracks[0].beatMarks
    do { let ok = c.setAutoTrackBeats(0, many + [19.0], level: 1, heard: 0...20); #expect(!ok, "one too many") }
    #expect(c.tracks[0].beatMarks == kept, "nothing dropped")
    // on a sound with none: refused, not cut short to the first 5,000
    var fresh = Self.cut()
    do { let ok = fresh.setAutoTrackBeats(0, many + [19.0], level: 1, heard: 0...20); #expect(!ok, "one too many on a bare sound") }
    #expect(fresh.tracks[0].beatMarks == nil)
  }

  /// A save of marks alone leaves the rest of the edit's audio exactly as it was written, so the render kept for the edit
  /// isn't out of date: an edit written by the AI holds its track another way (no srcIn or to, one fadeMs), and built-in
  /// sounds and the loudness settings sit beside it.
  @Test func aSaveOfMarksAloneLeavesTheAudioAsItWasWritten() throws {
    var e = Self.edit
    e["audio"] = ["targetLufs": -14.0, "muteClips": false,
                  "tracks": [["clip": "song", "from": 0.0, "gainDb": -12.0, "fadeMs": 300.0, "note": "kept"], ["clip": "c", "srcIn": 1.0, "from": 2.0, "to": 3.0]]] as [String: Any]
    func bytes(_ x: Any) throws -> Data { try JSONSerialization.data(withJSONObject: x, options: .sortedKeys) }
    var c = Self.cut(e)
    c.addTrackBeat(0, at: 1.5); c.setAutoTrackBeats(1, [1.2, 1.7], level: 1)
    var saved = c.apply(to: e)
    var audio = try #require(saved["audio"] as? [String: Any]), list = try #require(audio["tracks"] as? [[String: Any]])
    #expect((list[0]["beatMarks"] as? [String: Any])?["marks"] as? [Double] == [1.5])
    #expect((list[1]["beatMarks"] as? [String: Any])?["auto"] as? [Double] == [1.2, 1.7])
    for k in list.indices { list[k]["beatMarks"] = nil }
    audio["tracks"] = list; saved["audio"] = audio
    #expect(try bytes(saved) == bytes(e), "everything but the marks is byte for byte what was written")
    // reopened, the marks are there; taken off again, the edit is as it was
    var again = TimelineCut(edit: c.apply(to: e), sourceLength: Self.lengths)
    #expect(Self.near(again.trackBeatTimes(0), [1.5]) && again.tracks[1].beatMarks?.autoOn == true)
    again.deleteTrackBeat(0, footage: 1.5); again.setAutoTrackBeats(1, nil)
    #expect(try bytes(again.apply(to: c.apply(to: e))) == bytes(e))
    // with anything else changed, the audio is written the timeline's way as before
    var moved = c
    moved.moveTrack(0, to: 0.5)
    let full = try #require((moved.apply(to: e)["audio"] as? [String: Any])?["tracks"] as? [[String: Any]])
    #expect(full[0]["to"] != nil && (full[0]["beatMarks"] as? [String: Any])?["marks"] as? [Double] == [1.5] && full[0]["note"] as? String == "kept")
  }

  /// Beats close together at this zoom catch only within a quarter of the gap between them, so an edge or the playhead
  /// can always rest between two dots; far apart, they catch as far as anything does; other points are as they were.
  @Test func beatsCloseTogetherCatchLessFar() throws {
    let beats = stride(from: 0.0, through: 10.0, by: 0.5).map { $0 }
    // 20 points a second, 10 points to catch: half a second either side of every beat, which is everywhere
    #expect(TimelineCut.snap(1.2, to: beats, within: 0.5) == 1.0, "as plain points, everything catches")
    #expect(TimelineCut.snap(1.2, to: beats, within: 0.5, beats: beats) == nil, "as beats, the middle of the gap is free")
    #expect(TimelineCut.snap(1.1, to: beats, within: 0.5, beats: beats) == 1.0, "and near the beat still catches")
    #expect(TimelineCut.snap(1.13, to: beats, within: 0.5, beats: beats) == nil)
    var free = 0
    for k in 0..<1000 where TimelineCut.snapBeat(Double(k) / 100, to: beats, within: 0.5) == nil { free += 1 }
    #expect((480...520).contains(free), "half the timeline is off the beat: \(free) of 1000")
    // zoomed in (0.1 s to catch): every beat catches as far as anything
    #expect(TimelineCut.snap(1.09, to: beats, within: 0.1, beats: beats) == 1.0)
    #expect(TimelineCut.snap(1.11, to: beats, within: 0.1, beats: beats) == nil)
    // a cut between two beats keeps its own reach, and the nearer of a cut and a beat wins
    let points = beats + [1.25]
    #expect(TimelineCut.snap(1.36, to: points, within: 0.5, beats: beats) == 1.25)
    #expect(TimelineCut.snap(1.4, to: points, within: 0.5, beats: beats) == 1.5, "the beat is nearer, and within its reach")
    #expect(TimelineCut.snap(1.05, to: points, within: 0.5, beats: beats) == 1.0)
    // a clip's mark and its song's on one beat are one, not two a hair apart with no reach
    #expect(TimelineCut.snapBeat(2.05, to: [2.0, 2.002, 4.0], within: 0.1) == 2.0)
    #expect(TimelineCut.snapBeat(7.0, to: [], within: 1) == nil)
    #expect(TimelineCut.snapBeat(2.3, to: [2.0], within: 0.5) == 2.0, "a lone beat catches as far as anything")
  }

  /// The marks are the finder's beats themselves, to the tenth of a millisecond, however long the file: a beat at the
  /// very start of the song is kept, and one deep into a 15-minute file isn't moved.
  @Test func foundBeatsAreTheBeatsThemselves() throws {
    var e = Self.edit
    e["audio"] = ["tracks": [["clip": "long", "srcIn": 0.0, "from": 0.0, "to": 7.0]]]
    let c = TimelineCut(edit: e, sourceLength: ["c": 12, "long": 900])
    let beats = stride(from: 0.0, to: 899.9, by: 0.4637).map { BeatMarks.round($0) }
    let sound = Velocity.Placed(beats: beats, downbeat: 0, musicStarts: 0, interval: 0.4637)
    let found = c.autoTrackBeats(0, sound: sound, heard: 0...900, level: 1)
    #expect(found == beats, "\(found.count) of \(beats.count)")
    #expect(found.first == 0)
    let light = c.autoTrackBeats(0, sound: sound, heard: 0...900, level: 0)
    #expect(light == beats.enumerated().filter { $0.offset % 8 == 0 }.map(\.element))
    let fourth = c.autoTrackBeats(0, sound: sound, heard: 0...900, level: 0.25)
    #expect(fourth == beats.enumerated().filter { $0.offset % 4 == 0 }.map(\.element))
  }

  /// The dots' places are worked out once and kept until the track changes (the lane asks every frame).
  @Test func markTimesAreKeptUntilTheTrackChanges() throws {
    var c = Self.cut()
    c.addTrackBeat(0, at: 1.5); c.addTrackBeat(0, at: 3.0)
    let cache = BeatTimesCache()
    for _ in 0..<50 { #expect(Self.near(cache.marks(c, track: 0).times, [1.5, 3.0])) }
    #expect(cache.computed == 1)
    #expect(cache.beat(c, near: 3.003, track: 0, within: 0.01) == 4.0)
    #expect(Self.near(cache.trackTimes(c), [1.5, 3.0]))
    #expect(cache.computed == 1)
    c.moveTrack(0, to: 2.0)
    #expect(Self.near(cache.marks(c, track: 0).times, [2.5, 4.0]))
    c.addBeat(0, at: 1.0)                                  // a clip's marks: nothing of the track's
    _ = cache.marks(c, track: 0)
    #expect(cache.computed == 2)
    #expect(cache.marks(c, track: 5).times.isEmpty)
  }

  /// A clip's Auto-generate listening to the song isn't thrown away because the song's own marks changed meanwhile, and a
  /// sound's is when the sound itself was moved, trimmed or swapped.
  @Test func foundBeatsLandOnlyOnWhatWasHeard() throws {
    var c = Self.cut()
    let clip = c.beatsListen(0), sound = c.trackBeatsListen(0)
    c.addTrackBeat(0, at: 3.0)
    #expect(c.beatsListen(0) == clip)
    #expect(c.trackBeatsListen(0) == sound, "marks by hand meanwhile don't matter")
    var moved = c; moved.moveTrack(0, to: 0.5)
    #expect(moved.trackBeatsListen(0) != sound)
    var trimmed = c; trimmed.trimTrackEnd(0, to: 5.0)
    #expect(trimmed.trackBeatsListen(0) != sound)
    var gone = c; gone.deleteTrack(0)
    #expect(gone.trackBeatsListen(0) == nil)
  }

  /// The render reads none of it: the edit with marks on its song decodes to the same audio plan, and every frame's key
  /// is the same.
  @Test func theRenderAndItsKeysIgnoreThem() throws {
    var marked = Self.cut()
    marked.addTrackBeat(0, at: 1.5); marked.setAutoTrackBeats(0, [3.0, 3.5], level: 1, heard: 0...20)
    let a = try JSONSerialization.data(withJSONObject: Self.cut().apply(to: Self.edit), options: .sortedKeys)
    let b = try JSONSerialization.data(withJSONObject: marked.apply(to: Self.edit), options: .sortedKeys)
    #expect(a != b, "the marks are saved")
    let plain = try JSONDecoder().decode(EditDocument.self, from: a), withMarks = try JSONDecoder().decode(EditDocument.self, from: b)
    let sorted = JSONEncoder(); sorted.outputFormatting = .sortedKeys
    #expect(try sorted.encode(plain.audio) == sorted.encode(withMarks.audio), "the render's audio plan is the same")
    for f in [0, 15, 30, 45, 100, 150, 200] {
      #expect(ChunkedRender.descriptor(plain, renderer: Renderer(plain, media: [:]), frame: f, graphicsKey: "")
              == ChunkedRender.descriptor(withMarks, renderer: Renderer(withMarks, media: [:]), frame: f, graphicsKey: ""))
    }
    #expect(marked.effectsStillReady(after: Self.cut()), "and nothing made for the preview is made again")
  }

  /// A seeded random walk of everything that can be done to a marked sound: each mark stays on its moment of the file,
  /// shows where its block plays it, is a snap point, and is the same after a save and reopen.
  @Test(arguments: 0..<12) func everyMarkStaysOnItsMoment(seed: Int) throws {
    var rng = VelocityInvariantTests.Seeded(state: UInt64(seed) &+ 101)
    var c = Self.cut(), e = Self.edit
    if let name = SoundLibrary.timing.keys.sorted().first { c.addSound(name, at: 2.0) }   // a built-in sound on the lane: never marked
    for step in 0..<200 {
      guard !c.tracks.isEmpty else { break }
      let j = Int.random(in: 0..<c.tracks.count, using: &rng), t = c.tracks[j], before = t.beatMarks?.all ?? []
      var expected: [Double]? = before                      // the track's marks after the step, nil when it's free to change
      switch Int.random(in: 0..<11, using: &rng) {
      case 0:
        let at = Double.random(in: t.from...t.to, using: &rng)
        if c.addTrackBeat(j, at: at) { expected = BeatMarks.tidied(before + [BeatMarks.round(t.srcIn + at - t.from)]) }
      case 1:
        if let s = before.randomElement(using: &rng) { c.deleteTrackBeat(j, footage: s); expected = before.filter { abs($0 - s) >= BeatMarks.apart } }
      case 2: c.moveTrack(j, to: Double.random(in: 0...6, using: &rng))
      case 3: c.trimTrackStart(j, to: t.from + Double.random(in: -1...1, using: &rng))
      case 4: c.trimTrackEnd(j, to: t.to + Double.random(in: -1...1, using: &rng))
      case 5:
        if c.tracks.count < 6, c.splitTrack(j, at: Double.random(in: t.from...t.to, using: &rng)) {
          #expect(c.tracks[j + 1].beatMarks?.all ?? [] == before, "seed \(seed) step \(step): the second half")
        }
      case 6:
        if c.tracks.count < 6, let k = c.duplicateTrack(j) { #expect(c.tracks[k].beatMarks?.all ?? [] == before, "seed \(seed) step \(step): the copy") }
      case 7:
        let found = (0..<Int.random(in: 0...6, using: &rng)).map { _ in Double.random(in: 0...20, using: &rng) }
        c.setAutoTrackBeats(j, Bool.random(using: &rng) ? found : nil, level: 1, heard: 0...20)
        expected = nil
      case 8:
        e = c.apply(to: e); c = TimelineCut(edit: e, sourceLength: Self.lengths)
      case 9:
        if t.sound == nil { c.setTrackSound(j, clip: Bool.random(using: &rng) ? "song" : "song2", srcIn: t.srcIn, title: t.title); expected = [] }
      default:
        if c.tracks.count > 1 { c.deleteTrack(j); expected = nil }
      }
      if let expected, c.tracks.indices.contains(j) {
        #expect(c.tracks[j].beatMarks?.all ?? [] == expected, "seed \(seed) step \(step): the marks changed under an edit that isn't theirs")
      }
      for k in c.tracks.indices {
        let tr = c.tracks[k], all = tr.beatMarks?.all ?? []
        #expect(tr.sound == nil || tr.beatMarks == nil, "seed \(seed) step \(step): marks on a built-in sound")
        let shown = all.filter { $0 >= tr.srcIn - 1e-6 && $0 <= tr.srcIn + tr.length + 1e-6 }
        #expect(c.trackBeatFootage(k) == shown, "seed \(seed) step \(step)")
        #expect(Self.near(c.trackBeatTimes(k), shown.map { min(tr.to, max(tr.from, tr.from + $0 - tr.srcIn)) }, 1e-9), "seed \(seed) step \(step)")
        #expect(all == all.sorted() && all.count <= BeatMarks.most)
      }
      let points = c.snapPoints()
      #expect(c.trackBeatTimes().allSatisfy { m in points.contains { abs($0 - m) < 1e-9 } }, "seed \(seed) step \(step): not snap points")
      // (all but where each came from in the edit, which a reopen numbers afresh)
      // (and the built-in sound aside: it's saved by its loudest moment, to the millisecond)
      let plain = { (ts: [TimelineCut.Track]) in ts.filter { $0.sound == nil }.map { t -> TimelineCut.Track in var t = t; t.origin = nil; return t } }
      #expect(plain(TimelineCut(edit: c.apply(to: e), sourceLength: Self.lengths).tracks) == plain(c.tracks), "seed \(seed) step \(step): not the same after a reopen")
    }
  }
}
