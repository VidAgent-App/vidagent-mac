// Beats on a clip: the panel, in the Inspector, with the clip's sound as a waveform under the
// fixed playhead line (drag it to move through the clip), the marks as small dots under it, the one the playhead is on
// larger; + Add beat at the playhead, − Delete beat when it's on a mark; Auto-generate's switch with a Light to Intense
// slider beside it (greyed while off), "Adding beats…" while it listens; the title and ✓ at the foot. Each change is one
// undo step. The slider has five stops, Light to Intense, and switching Auto-generate on starts at Intense
// (BeatMarks.levels). Auto-generate listens on the device to the sound under the clip (the lane's under most of it, else
// the clip's own) with the beat finder Velocity effects use (Beats.analyze); when there are no beats, a notice says so
// with Add sound. Free. The marks are BeatMarks (VideoAgentCore): on the clip's footage, drawn as dots on the clip in
// the timeline afterwards, and snap points for dragged edges, texts and sounds. Beats on a sound opens the same
// panel on the sound's own waveform (BeatsOn.track): the marks are the sound's (TrackBeats.swift, seconds of its file),
// Auto-generate listens to the sound itself, and the dots sit along the bottom of its block on the lane. The timeline's
// playhead catches on a dot as the timeline is dragged under it (catchOnBeat), so Split lands on the beat. Beats on a
// video overlay opens it on the overlay (BeatsOn.overlay): a clip's marks on the overlay's footage
// (ClipOverlayBeats.swift), Auto-generate listening to the lane sound under most of it, else its own, and the dots
// along the bottom of its block on the overlay lane.
import SwiftUI
import AVFoundation
import VideoAgentCore

// MARK: - the model

extension TimelineEditorModel {
  /// The beats of each stretch of sound (its file, heard from `srcIn` between `from` and `to`), each found once per file,
  /// stretch and tempo prior (kept in beatGrids; `fresh` listens again), placed where it plays. `keep` trims a grid's
  /// beats before they're placed. Nil when cancelled. `heardAny`: some sound was read; `audible`: and it wasn't silence.
  /// Velocity effects and Beats' Auto-generate both listen this way.
  /// `near`: the clip it's for (timeline seconds, as the parts' heard stretches are): a file over 15 minutes is listened
  /// to only round it (Velocity.listening), so a few seconds under an hour-long sound decodes about two minutes.
  func listenForBeats(_ parts: [(file: URL, heard: Velocity.Heard)], near: ClosedRange<Double>, fresh: Bool, tempoNear: Double, tempos: ClosedRange<Double>,
                      keep: ((BeatGrid) -> BeatGrid)? = nil, progress: (Double) -> Void) async -> (found: [Velocity.Placed], heardAny: Bool, audible: Bool, listened: [(from: Double, to: Double)])? {
    var found: [Velocity.Placed] = []
    var listened: [(from: Double, to: Double)] = []          // the part of each file listened to (seconds of the file)
    var heardAny = false, audible = false
    for (k, part) in parts.enumerated() {
      let length = try? await AVURLAsset(url: part.file).load(.duration).seconds
      let range = Velocity.listening(part.heard, fileLength: length.flatMap { $0.isFinite ? $0 : nil }, near: near)
      listened.append(range)
      let key = "\(part.file.path)|\(range.from)|\(range.to)|\(tempoNear)"
      var grid = fresh ? nil : beatGrids[key]
      if grid == nil {
        progress(0.1 + 0.8 * Double(k) / Double(parts.count))
        let span = CMTimeRange(start: CMTime(seconds: range.from, preferredTimescale: 600), end: CMTime(seconds: range.to, preferredTimescale: 600))
        let audio = try? await AudioDecoder.decodeMono(AVURLAsset(url: part.file), sampleRate: 22_050, timeRange: span)
        guard !Task.isCancelled else { return nil }
        progress(0.1 + 0.8 * (Double(k) + 0.5) / Double(parts.count))
        if let audio, !audio.samples.isEmpty {
          heardAny = true
          if audio.samples.contains(where: { abs($0) > 0.002 }) { audible = true }
          grid = await Task.detached(priority: .userInitiated) { Beats.analyze(audio.samples, sampleRate: audio.sampleRate, tempoNear: tempoNear, tempos: tempos) }.value
        }
        guard !Task.isCancelled else { return nil }
        if let grid { beatGrids[key] = grid }
      } else { heardAny = true; audible = true }
      if let grid { found.append(Velocity.placed(keep?(grid) ?? grid, listenedFrom: range.from, heard: part.heard)) }
    }
    return (found, heardAny, audible, listened)
  }

  /// The clip Beats is open on.
  var beatsPiece: Int? { selected.flatMap { cut.pieces.indices.contains($0) && !cut.pieces[$0].photo ? $0 : nil } }

  /// What Beats is open on: the selected clip, or the selected sound on the audio lane (one from a file: a built-in
  /// sound effect has no marks).
  var beatsOn: BeatsOn? {
    if let i = beatsPiece { return .piece(i) }
    if let j = selectedClipOverlay { return cut.clipOverlayTakesBeats(j) ? .overlay(j) : nil }
    return selectedTrack.flatMap { cut.trackTakesBeats($0) ? .track($0) : nil }
  }

  /// The stretch of the timeline the panel's playhead moves through: the clip, or the sound's block as far as the video
  /// goes (what's past the video's end isn't played).
  var beatsSpan: (start: Double, end: Double)? {
    switch beatsOn {
    case .piece(let i): return (cut.starts[i], cut.starts[i] + cut.pieces[i].length)
    case .track(let j): return (min(cut.tracks[j].from, cut.duration), min(cut.tracks[j].to, cut.duration))
    // (all of the overlay: one that runs past the last clip makes the video that much longer)
    case .overlay(let j): return (cut.clipOverlays[j].from, cut.clipOverlays[j].to)
    case nil: return nil
    }
  }

  /// Beats opened: the playhead to the clip's start. On a sound it stays where it is while it's on the sound, and goes
  /// to the sound's start otherwise; on an overlay too.
  func openBeats() {
    guard let on = beatsOn, let span = beatsSpan else { return }
    pause()
    beatsUndoFloor = on.isPiece ? nil : undo.count
    if !on.isPiece, time >= span.start, time <= span.end { return }
    scrub(to: span.start)
  }

  /// After an undo or redo with Beats open on a sound: a step from before the panel opened has been undone (a sound
  /// deleted, added or moved in the list), so the selected place on the lane may hold another sound now. The sound is put
  /// down, which closes the panel, rather than its marks going onto whatever sits there. An overlay the same.
  func beatsAfterUndo() {
    guard let floor = beatsUndoFloor, undo.count < floor else { return }
    beatsUndoFloor = nil
    cancelAutoBeats()
    if case .overlay = beatsOn { selectedClipOverlay = nil } else { selectedTrack = nil }
  }

  /// Beats closed: Auto-generate still listening stops (nothing it found is put on the clip), and its card goes.
  func endBeats() {
    cancelAutoBeats()
    beatsProblem = nil
    beatsUndoFloor = nil
  }

  /// The playhead moved inside the clip `seconds` from `from` (where it was when the drag began on the waveform),
  /// catching on a mark within `catchOn` seconds (so Delete beat can be reached on the dot).
  func scrubBeats(from: Double, by seconds: Double, catchOn: Double) {
    guard let on = beatsOn, let span = beatsSpan else { return }
    if playing { pause() }
    var t = min(span.end, max(span.start, from + seconds))
    if let caught = TimelineCut.snap(t, to: beatMarks(on).times, within: catchOn), caught <= span.end { t = caught }
    scrub(to: t)
  }

  /// The mark the playhead is on (its footage seconds) within `within` seconds: Delete beat's.
  func beatAtPlayhead(within: Double) -> Double? {
    switch beatsOn {
    case .piece(let i): return beatCache.beat(cut, near: time, in: i, within: within)
    case .track(let j): return beatCache.beat(cut, near: time, track: j, within: within)
    case .overlay(let j): return beatCache.beat(cut, near: time, overlay: j, within: within)
    case nil: return nil
    }
  }

  /// Piece i's marks (footage seconds) and where they show, kept until the piece changes (BeatTimesCache): the strip and
  /// the panel ask every frame.
  func beatMarks(_ i: Int) -> (footage: [Double], times: [Double]) { beatCache.marks(cut, i) }
  /// The same for what the panel is open on, a clip or a sound.
  func beatMarks(_ on: BeatsOn) -> (footage: [Double], times: [Double]) {
    switch on { case .piece(let i): beatCache.marks(cut, i); case .track(let j): beatCache.marks(cut, track: j); case .overlay(let j): beatCache.marks(cut, overlay: j) }
  }
  /// Where sound j's marks are on the timeline: the dots on its block on the lane.
  func trackBeatTimes(_ j: Int) -> [Double] { beatCache.marks(cut, track: j).times }
  /// Where overlay j's marks are on the timeline: the dots on its block on the overlay lane (nothing worked out for one
  /// with none).
  func clipOverlayBeatTimes(_ j: Int) -> [Double] {
    cut.clipOverlays.indices.contains(j) && cut.clipOverlays[j].beatMarks != nil ? beatCache.marks(cut, overlay: j).times : []
  }

  /// The marks the panel is open on, as the edit keeps them.
  private func marks(_ on: BeatsOn) -> BeatMarks? {
    switch on { case .piece(let i): cut.pieces[i].beatMarks; case .track(let j): cut.tracks[j].beatMarks; case .overlay(let j): cut.clipOverlays[j].beatMarks }
  }

  func addBeat() {
    guard let on = beatsOn else { return }
    pause()
    if beatMarks(on).footage.count >= BeatMarks.most { show(on.isTrack ? "This sound can't hold more beats" : "This clip can't hold more beats", for: 2.5); return }
    change("Add beat", remake: false) { cut in
      switch on { case .piece(let i): cut.addBeat(i, at: time); case .track(let j): cut.addTrackBeat(j, at: time); case .overlay(let j): cut.addClipOverlayBeat(j, at: time) }
    }
  }

  func deleteBeat(_ s: Double) {
    guard let on = beatsOn else { return }
    pause()
    change("Delete beat", remake: false) { cut in
      switch on { case .piece(let i): cut.deleteBeat(i, footage: s); case .track(let j): cut.deleteTrackBeat(j, footage: s); case .overlay(let j): cut.deleteClipOverlayBeat(j, footage: s) }
    }
  }

  /// Auto-generate's switch: on listens and puts the beats found on the clip (one undo step when they land); off takes the
  /// found ones off (one step), keeping those added by hand, and stops a listen going on.
  func setAutoBeats(_ isOn: Bool) {
    guard let on = beatsOn else { return }
    if isOn { generateBeats(on, level: BeatMarks.startLevel); return }
    cancelAutoBeats()
    change("Auto-generate", remake: false) { cut in
      switch on { case .piece(let i): cut.setAutoBeats(i, nil); case .track(let j): cut.setAutoTrackBeats(j, nil); case .overlay(let j): cut.setAutoClipOverlayBeats(j, nil) }
    }
  }

  /// Light to Intense let go: the beats picked again from the same sound (found before, so at once).
  func setBeatLevel(_ level: Double) {
    guard let on = beatsOn, marks(on)?.autoOn == true else { return }
    generateBeats(on, level: level)
  }

  private func generateBeats(_ on: BeatsOn, level: Double) {
    switch on {
    case .piece(let i): generateClipBeats(on, cut.pieces[i], start: cut.starts[i], level: level)
    case .overlay(let j): generateClipBeats(on, cut.clipOverlays[j].timing, start: cut.clipOverlays[j].from, level: level)
    case .track(let j): generateTrackBeats(j, level: level)
    }
  }

  func cancelAutoBeats() {
    beatsTask?.cancel(); beatsTask = nil
    beatsAdding = false
  }

  /// Whether Auto-generate is on for the panel's clip or sound (or listening to turn on).
  var autoBeatsOn: Bool { beatsAdding || beatsOn.map { marks($0)?.autoOn == true } == true }

  /// The sound under a clip Auto-generate listens to (`p` starting at `a`: a main-track clip, or a video overlay as a
  /// piece): the lane sound under most of it (laneSound(under:): its stretches under the clip), else the clip's own
  /// sound, its whole file placed on its footage seconds (`own`: so beats only in footage trimmed off are told apart
  /// from none; a file over 15 minutes is heard only round the clip's footage). The clip's window to listen round
  /// (`near`), in the same seconds as the parts.
  private func beatSound(_ p: TimelineCut.Piece, start a: Double) -> (parts: [(file: URL, heard: Velocity.Heard)], own: Bool, near: ClosedRange<Double>) {
    let b = a + p.length
    if let lane = cut.laneSound(under: a, b) {
      let parts = cut.tracks.filter { $0.clip == lane && min(b, $0.to) > max(a, $0.from) }.compactMap { t -> (file: URL, heard: Velocity.Heard)? in
        guard let file = SoundLibrary.name(clip: t.clip).flatMap(SoundLibrary.url) ?? store.media[t.clip] else { return nil }
        return (file, Velocity.Heard(srcIn: t.srcIn, from: t.from, to: t.to, rate: t.speed))
      }
      if !parts.isEmpty { return (parts, false, a...b) }
    }
    guard let file = store.media[p.clip] else { return ([], true, p.a...p.b) }
    return ([(file, Velocity.Heard(srcIn: 0, from: 0, to: max(p.b, cut.sourceLength[p.clip] ?? p.b)))], true, p.a...p.b)
  }

  /// What Auto-generate would listen to now for the clip or overlay Beats is open on (TimelineCut.BeatsListen), nil once
  /// it's gone.
  private func clipBeatsListen(_ on: BeatsOn) -> TimelineCut.BeatsListen? {
    switch on {
    case .piece(let i): cut.beatsListen(i)
    case .overlay(let j): cut.clipOverlayBeatsListen(j)
    case .track: nil
    }
  }

  /// Auto-generate at `level` on a main-track clip or a video overlay (`p`: the clip, or the overlay as a piece,
  /// starting at `start`): the beats of the sound under it found on the device, then put on its footage as one undo
  /// step, only if the clip is still as it was (nothing is half put on when it's cancelled or the clip changed).
  /// Otherwise its notice says which is true (AutoBeats): no sound, no beat in it, or none on this clip.
  private func generateClipBeats(_ on: BeatsOn, _ p: TimelineCut.Piece, start: Double, level: Double) {
    cancelAutoBeats()
    beatsProblem = nil
    let (parts, own, near) = beatSound(p, start: start)
    guard !parts.isEmpty else { beatsProblem = .noSound; return }
    let listened = clipBeatsListen(on)
    // (an overlay is found again by its own name when the beats land: its place in the list is another's after a redo
    // or a change of row)
    let tag: Int? = { if case .overlay(let j) = on { return cut.clipOverlays[j].tag.value } else { return nil } }()
    beatsAdding = true
    beatsTask = Task { [weak self] in
      guard let self else { return }
      let heard = await self.listenForBeats(parts, near: near, fresh: false, tempoNear: 120, tempos: 60...200, keep: { BeatMarks.kept($0, ownSound: own) }, progress: { _ in })
      guard let heard, !Task.isCancelled else { return }
      self.beatsAdding = false
      self.beatsTask = nil
      var on = on
      if let tag { guard let now = self.clipOverlayIndex(tag: tag) else { return }; on = .overlay(now) }
      // (the clip and the sound it listened to still where and as they were: nothing deleted, trimmed, moved, retimed or
      // undone meanwhile; marks added by hand are fine)
      guard listened != nil, self.clipBeatsListen(on) == listened else { return }
      let outcome: AutoBeats
      switch on {
      case .piece(let i): outcome = self.cut.autoBeats(i, parts: heard.found, ownSound: own, audible: heard.audible, level: level)
      case .overlay(let j): outcome = self.cut.autoClipOverlayBeats(j, parts: heard.found, ownSound: own, audible: heard.audible, level: level)
      case .track: return
      }
      guard case .found(let found) = outcome else { self.beatsProblem = outcome; return }
      var took = false
      self.change("Auto-generate", remake: false) { cut in
        switch on {
        case .piece(let i): took = cut.setAutoBeats(i, found, level: level)
        case .overlay(let j): took = cut.setAutoClipOverlayBeats(j, found, level: level)
        case .track: break
        }
        return took
      }
      if !took, self.marks(on)?.autoOn != true { self.show("Too many beats for this clip", for: 2.5) }
    }
  }

  /// Auto-generate on a sound at `level`: the beats of its own file found on the device (the whole of a song, so a trim
  /// back out shows its beats too; a file over 15 minutes only round the part its block plays), then put on it as one
  /// undo step, only if the sound is still as it was. Otherwise its notice says which is true (AutoBeats). A recording or
  /// a text's speech is held to the beat finder being sure, as a clip's own sound is (a voice has no beat to mark); music
  /// and everything else on the lane isn't.
  private func generateTrackBeats(_ j: Int, level: Double) {
    cancelAutoBeats()
    beatsProblem = nil
    let t = cut.tracks[j], played = t.srcIn...(t.srcIn + t.srcLength)
    guard let file = store.media[t.clip] else { beatsProblem = .noSound; return }
    // (the whole file, however long: listenForBeats reads its length; the editor only knows the length of a sound that
    // was there when it opened)
    let whole = Velocity.Heard(srcIn: 0, from: 0, to: 1e7)
    let voice = t.kind == .voice || t.kind == .speech
    let listened = cut.trackBeatsListen(j)
    beatsAdding = true
    beatsTask = Task { [weak self] in
      guard let self else { return }
      let heard = await self.listenForBeats([(file, whole)], near: played, fresh: false, tempoNear: 120, tempos: 60...200, keep: { BeatMarks.kept($0, ownSound: voice) }, progress: { _ in })
      guard let heard, !Task.isCancelled else { return }
      self.beatsAdding = false
      self.beatsTask = nil
      guard listened != nil, self.cut.trackBeatsListen(j) == listened else { return }
      let range = heard.listened.first.map { $0.from...max($0.from, $0.to) } ?? played
      let outcome = self.cut.autoTrackBeats(j, sound: heard.found.first, heard: range, audible: heard.audible, level: level)
      guard case .found(let found) = outcome else { self.beatsProblem = outcome; return }
      var took = false
      self.change("Auto-generate", remake: false) { took = $0.setAutoTrackBeats(j, found, level: level, heard: range); return took }
      if !took, self.cut.tracks[j].beatMarks?.autoOn != true { self.show("Too many beats for this sound", for: 2.5) }
    }
  }

  // MARK: the timeline's playhead and the beats

  /// Whether playhead/cut scrubbing snaps magnetically onto beat dots (defaults on; toggled in BeatsPanel).
  static let snapToBeatsKey = "timelineSnapToBeats"
  static var snapToBeatsEnabled: Bool {
    UserDefaults.standard.object(forKey: snapToBeatsKey) as? Bool ?? true
  }

  /// The timeline dragged under the playhead to `t`: the beat within 6 points of it (a clip's or a sound's dot) when
  /// there is one, so Split lands on the beat; else `t`.
  /// Beats close together at this zoom catch only within a quarter of the gap between them (TimelineCut.snapBeat), so
  /// the playhead can always rest between two dots.
  func catchOnBeat(_ t: Double) -> Double {
    guard Self.snapToBeatsEnabled else { return t }
    let points = beatPoints
    guard !points.isEmpty, let caught = TimelineCut.snapBeat(t, to: points, within: Double(BeatsPanel.onMark) / pps), caught <= cut.videoLength else { return t }
    return caught
  }

  /// Whether the playhead is on a beat (to the millisecond): Split cuts there, not at a pause in the speech near it.
  var playheadOnBeat: Bool { beatPoints.contains { abs($0 - time) < 0.0006 } }

  /// Where every beat mark is on the timeline, the clips' and the sounds' (nothing worked out for a clip or a sound
  /// with none, so an edit without marks costs a drag nothing).
  var beatPoints: [Double] {
    cut.tracks.indices.filter { cut.tracks[$0].beatMarks != nil }.flatMap { beatCache.marks(cut, track: $0).times }
      + cut.pieces.indices.filter { cut.pieces[$0].beatMarks != nil }.flatMap { beatMarks($0).times }
      + cut.clipOverlays.indices.flatMap { clipOverlayBeatTimes($0) }
  }
}

/// What the Beats panel is open on: a clip, a sound on the audio lane, or a video on the overlay lane.
enum BeatsOn: Equatable {
  case piece(Int), track(Int), overlay(Int)
  var isTrack: Bool { if case .track = self { true } else { false } }
  var isPiece: Bool { if case .piece = self { true } else { false } }
}

// MARK: - the panel

struct BeatsPanel: View {
  let model: TimelineEditorModel
  /// The clip or the sound it's open on.
  let on: BeatsOn
  /// Add sound (the music page), and the panel closing.
  let addSound: () -> Void
  let close: () -> Void
  /// Light to Intense while dragged (set when let go).
  @State private var level = 0.0
  /// The drag on the waveform: where it began and the playhead then (a new drag starts afresh, even after one the
  /// system cancelled).
  @State private var drag: (start: CGPoint, from: Double)?
  @AppStorage(TimelineEditorModel.snapToBeatsKey) private var snapToBeats = true

  /// The waveform's scale: points a timeline second.
  static let pps: CGFloat = 60
  /// Semantic gold beat dot token.
  static let dot = VA.gold
  /// How near the playhead a mark has to be (points) for Delete beat.
  static let onMark: CGFloat = 6

  /// The sound the waveform shows: its Media id, where its block starts on the timeline and how long it is, and the
  /// second of its file it plays at each moment of that (a clip's through its speed, its mapping built once; a lane
  /// sound's straight on from where it starts in its file). Nil once the clip or sound has gone.
  private var sound: (clip: String, start: Double, length: Double, file: (Double) -> Double, marks: BeatMarks?)? {
    switch on {
    case .piece(let i):
      guard model.cut.pieces.indices.contains(i) else { return nil }
      let p = model.cut.pieces[i], map = p.footageMap()
      return (p.clip, model.cut.starts[i], p.length, { map.footage($0) }, p.beatMarks)
    case .track(let j):
      guard model.cut.tracks.indices.contains(j) else { return nil }
      let t = model.cut.tracks[j]
      return (t.clip, t.from, t.length, { t.srcIn + $0 * t.speed }, t.beatMarks)
    case .overlay(let j):
      // (a clip's, on the overlay as a piece: its footage through its speed, curve or velocity effect)
      guard model.cut.clipOverlays.indices.contains(j) else { return nil }
      let o = model.cut.clipOverlays[j], map = o.timing.footageMap()
      return (o.clip, o.from, o.length, { map.footage($0) }, o.beatMarks)
    }
  }
  private var marks: BeatMarks? { sound?.marks }

  var body: some View {
    VStack(spacing: 0) {
      waveform.frame(height: 114)
      beatButton.padding(.top, 4)
      autoRow.padding(.top, 12)
      Toggle(isOn: $snapToBeats) {
        HStack(spacing: 8) {
          Circle().fill(VA.gold).frame(width: 7, height: 7)
          Text("Snap cuts to beats").font(.footnote.weight(.medium)).foregroundStyle(VA.text)
        }
      }
      .tint(VA.gold)
      .padding(.horizontal, 12).padding(.vertical, 6)
      .background(EditorPalette.starterSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
      .padding(.horizontal, 16).padding(.top, 10)
      .accessibilityIdentifier("timeline.beatsSnap")
      Spacer(minLength: 0)
      foot
    }
    .frame(maxWidth: .infinity)
    .background(EditorPalette.sheetSurface)
    .clipShape(EditorPalette.sheetShape)
    .onAppear { level = BeatMarks.levels[BeatMarks.stop(marks?.levelSetting ?? 0)] }
    .onChange(of: marks?.level) { _, _ in level = BeatMarks.levels[BeatMarks.stop(marks?.levelSetting ?? 0)] }
    // what Auto-generate found instead of beats, each saying what's true (AutoBeats)
    .alert(Self.title(model.beatsProblem, sound: on.isTrack), isPresented: Binding(get: { model.beatsProblem != nil }, set: { if !$0 { model.beatsProblem = nil } })) {
      // (on a sound there's nothing to add: it's the sound that was listened to)
      if model.beatsProblem == .noneOnClip || on.isTrack {
        Button("OK", role: .cancel) { model.beatsProblem = nil }
      } else {
        Button("Add sound") { model.beatsProblem = nil; close(); addSound() }
        Button("Cancel", role: .cancel) { model.beatsProblem = nil }
      }
    } message: { Text(Self.message(model.beatsProblem, sound: on.isTrack)) }
  }

  /// What Auto-generate found instead of beats, saying what's true: no sound at all, sound with no steady beat in it (a
  /// voice, a room), or beats that fall only outside this clip as it's cut now. `sound`: Beats on a sound on the audio
  /// lane, where it's the sound itself that has none.
  static func title(_ p: AutoBeats?, sound: Bool = false) -> String {
    switch p { case .noBeats: "No beats found"; case .noneOnClip: sound ? "No beats on this part" : "No beats on this clip"; default: "No sounds detected" }
  }
  static func message(_ p: AutoBeats?, sound: Bool = false) -> String {
    if sound {
      return switch p {
      case .noBeats: "This sound has no steady beat to mark."
      case .noneOnClip: "The sound's beats fall outside the part on the timeline. Lengthen it, then try again."
      default: "There's nothing to hear in this sound, so there are no beats to mark."
      }
    }
    return switch p {
    case .noBeats: "There's sound under this clip, but no steady beat to mark. Add music to auto-generate beats."
    case .noneOnClip: "The sound's beats fall outside this clip as it's cut now. Lengthen the clip or move the sound, then try again."
    default: "Add sounds to auto-generate beats."
    }
  }

  // MARK: The waveform, the playhead and the dots

  private var waveform: some View {
    GeometryReader { geo in
      let w = geo.size.width, mid = w / 2, h = geo.size.height
      let marks = model.beatMarks(on), times = marks.times
      let on = model.beatAtPlayhead(within: Double(Self.onMark / Self.pps))
      let onTime = on.flatMap { s in zip(marks.footage, times).first { $0.0 == s }?.1 }
      Canvas { ctx, _ in
        guard let p = sound else { return }                    // (a clip's mapping built once a frame, not once a point)
        let x = { (t: Double) in mid + CGFloat(t - model.time) * Self.pps }, start = p.start
        let x0 = max(0, x(start)), x1 = min(w, x(start + p.length)), waveY = h * 0.42, reach = h * 0.2
        // the sound, as it plays (each point the moment of its file heard there: a clip's through its speed)
        if let peaks = model.waveforms.peaks(p.clip), x1 > x0 {
          var top: [CGPoint] = [], low: [CGPoint] = []
          var px = x0
          while px <= x1 {
            let t0 = Double((px - mid) / Self.pps) + model.time - start, t1 = t0 + Double(2 / Self.pps)
            let s0 = p.file(min(p.length, max(0, t0))), s1 = p.file(min(p.length, max(0, t1)))
            let level = CGFloat(peaks.level(from: min(s0, s1), to: max(s0, s1, min(s0, s1) + 0.001))) * reach
            top.append(CGPoint(x: px, y: waveY - max(0.5, level))); low.append(CGPoint(x: px, y: waveY + max(0.5, level)))
            px += 2
          }
          var path = Path()
          if let f = top.first { path.move(to: f); top.dropFirst().forEach { path.addLine(to: $0) }; low.reversed().forEach { path.addLine(to: $0) }; path.closeSubpath() }
          ctx.fill(path, with: .color(EditorPalette.sageEdge))
        } else if x1 > x0 {
          var line = Path(); line.move(to: CGPoint(x: x0, y: waveY)); line.addLine(to: CGPoint(x: x1, y: waveY))
          ctx.stroke(line, with: .color(EditorPalette.sageEdge), lineWidth: 1)
        }
        // the marks: dots under the waveform, the one the playhead is on larger
        for t in times {
          let big = onTime.map { abs($0 - t) < 1e-9 } == true, r: CGFloat = big ? 5 : 2.5, cx = x(t)
          guard cx > -r, cx < w + r else { continue }
          ctx.fill(Path(ellipseIn: CGRect(x: cx - r, y: h * 0.72 - r, width: 2 * r, height: 2 * r)), with: .color(Self.dot))
        }
        // the playhead
        var head = Path(); head.move(to: CGPoint(x: mid, y: h * 0.12)); head.addLine(to: CGPoint(x: mid, y: h * 0.78))
        ctx.stroke(head, with: .color(.white), lineWidth: 2)
      }
      .contentShape(Rectangle())
      .gesture(DragGesture(minimumDistance: 0)
        .onChanged { g in
          if drag?.start != g.startLocation { drag = (g.startLocation, model.time) }
          model.scrubBeats(from: drag?.from ?? model.time, by: -Double(g.translation.width / Self.pps), catchOn: Double(Self.onMark / Self.pps))
        }
        .onEnded { _ in drag = nil })
      .accessibilityElement()
      .accessibilityLabel("Beats")
      .accessibilityValue("\(times.count) beat\(times.count == 1 ? "" : "s")" + (on != nil ? ", on a beat" : ""))
      .accessibilityIdentifier("timeline.beatsWaveform")
      .accessibilityAdjustableAction { d in
        // a VoiceOver swipe: on to the next mark, or a tenth of a second
        let next = d == .increment ? times.first { $0 > model.time + 0.001 } : times.last { $0 < model.time - 0.001 }
        model.scrubBeats(from: model.time, by: (next ?? model.time + (d == .increment ? 0.1 : -0.1)) - model.time, catchOn: 0)
      }
    }
  }

  // MARK: Add beat · Delete beat

  private var beatButton: some View {
    let on = model.beatAtPlayhead(within: Double(Self.onMark / Self.pps))
    return Button {
      if let on { model.deleteBeat(on) } else { model.addBeat() }
    } label: {
      Label(on == nil ? "Add beat" : "Delete beat", systemImage: on == nil ? "plus" : "minus")
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(Color.black)
        .padding(.horizontal, 16).frame(minHeight: 36)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
    .buttonStyle(.plain)
    .transaction { $0.animation = nil }                      // (Add beat to Delete beat at once, no crossfade)
    .accessibilityIdentifier(on == nil ? "timeline.addBeat" : "timeline.deleteBeat")
  }

  // MARK: Auto-generate · Light to Intense

  private var autoRow: some View {
    HStack(spacing: 14) {
      VStack(spacing: 4) {
        Toggle("Auto-generate", isOn: Binding(get: { model.autoBeatsOn }, set: { model.setAutoBeats($0) }))
          .labelsHidden().tint(VA.gold)
          .accessibilityLabel("Auto-generate")
          .accessibilityIdentifier("timeline.beatsAuto")
        Text("Auto-generate").font(.caption2).foregroundStyle(VA.dim).lineLimit(1).fixedSize()
          .accessibilityHidden(true)
      }
      Rectangle().fill(VA.line).frame(width: 1, height: 36)
      if model.beatsAdding {
        HStack(spacing: 8) {
          ProgressView().controlSize(.small).tint(VA.text)
          Text("Adding beats…").font(.footnote).foregroundStyle(VA.text)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("timeline.beatsAdding")
      } else {
        let off = marks?.autoOn != true
        VStack(spacing: 2) {
          Slider(value: $level, in: 0...1, step: 0.25) { editing in if !editing { model.setBeatLevel(level) } }
            .tint(VA.gold)
            .accessibilityLabel("Light to Intense")
            .accessibilityValue(["Light", "2 of 5", "3 of 5", "4 of 5", "Intense"][BeatMarks.stop(level)])
            .accessibilityIdentifier("timeline.beatsLevel")
          HStack {
            Text("Light"); Spacer(); Text("Intense")
          }
          .font(.caption2).foregroundStyle(VA.dim).accessibilityHidden(true)
        }
        .disabled(off).opacity(off ? 0.4 : 1)
      }
    }
    .padding(.horizontal, 16)
  }

  private var foot: some View {
    ZStack {
      Text("Beats").font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
      Button(action: close) {
        Image(systemName: "checkmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(VA.text).frame(width: 44, height: 44)
      }
      .accessibilityLabel("Done")
      .accessibilityIdentifier("timeline.beatsDone")
      .frame(maxWidth: .infinity, alignment: .trailing)
    }
    .padding(.horizontal, 12)
  }
}

/// A clip's marks in the timeline: small yellow dots along its bottom edge (`offsets`: seconds from its first frame),
/// selected or not.
struct BeatDots: View {
  let offsets: [Double]
  let pps: Double

  var body: some View {
    Canvas { ctx, size in
      for o in offsets {
        let x = CGFloat(o * pps)
        guard x > -3, x < size.width + 3 else { continue }
        ctx.fill(Path(ellipseIn: CGRect(x: x - 2, y: size.height - 6, width: 4, height: 4)), with: .color(BeatsPanel.dot))
      }
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}
