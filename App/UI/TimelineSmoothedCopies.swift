import AVFoundation
import Foundation
import SwiftUI
import VideoAgentCore

/// Smooth slow-mo in the editor: each slowed piece with its in-between frames made (Smooth slow-mo, or Video quality's
/// Optical flow) gets a copy for the preview, its footage as the timeline plays it with those frames made
/// (SmoothedFootage), kept in the project's `smoothed/` folder and played by the preview over the piece's picture at 1x
/// (TimelinePreview.build). A copy is named by what it's made from, so a change to the piece's speed, curve, trim or way
/// wants another, made after the preview is made again; until it's made the preview plays the footage's own frames.
extension TimelineEditorModel {
  /// Where piece `i`'s copy is (made or not), nil when it wants none: Smooth slow-mo's, or a sped-up piece's with its
  /// Motion blur smeared in as the saved video smears it, played the same way. (A sped-up piece's smeared copy wins over
  /// Smooth slow-mo's: one copy for a curve both slowed and sped up, its slowed frames made in it too.)
  func smoothedFile(_ i: Int, media: [String: URL]) -> URL? {
    guard cut.pieces.indices.contains(i), !smoothSeeThrough.contains(cut.pieces[i].clip), let file = media[cut.pieces[i].clip] else { return nil }
    let p = cut.pieces[i]
    let name: String
    // (where the movement couldn't be worked out, a slowed piece still gets Smooth slow-mo's own copy)
    if let s = smearSource(i, media: media), !(motionFailed && SmoothedFootage.wanted(p)) {
      name = SmearedFootage.name(s.piece, source: MediaFingerprint.shortID(s.file), rotate: doc.clips[p.clip]?.rotate ?? 0,
                                 fps: doc.format.fps, phase: s.phase, continuesAtEnd: s.continues)
    } else if SmoothedFootage.wanted(p) { name = SmoothedFootage.name(p, source: MediaFingerprint.shortID(file), fps: doc.format.fps) }
    else { return nil }
    return store.smoothedDir.appendingPathComponent(name).appendingPathExtension("mov")
  }

  /// Whether piece `i` continues without a trim into `i + 1` on the same forward footage (a split, not a cut, matching
  /// `Renderer.framePick`).
  func continuesAfterSplit(_ i: Int) -> Bool {
    guard cut.pieces.indices.contains(i), i + 1 < cut.pieces.count else { return false }
    let p = cut.pieces[i], n = cut.pieces[i + 1]
    return n.clip == p.clip && !n.reversed && !p.reversed && abs(n.a - p.b) < 1e-6
  }

  /// What piece `i`'s smeared copy is made from (SmearedFootage): the piece and its clip, or a reversed piece played
  /// forwards through its reversed copy (none until that's made), its start's phase within an edit frame, and whether
  /// the next piece continues the same footage at a split; nil when it wants none.
  func smearSource(_ i: Int, media: [String: URL]) -> (piece: TimelineCut.Piece, file: URL, phase: Double, continues: Bool)? {
    guard cut.pieces.indices.contains(i) else { return nil }
    let p = cut.pieces[i]
    guard SmearedFootage.wanted(p), !smearSkipped.contains(p.clip),
          let f = MotionBlurs.footage(clip: p.clip, a: p.a, b: p.b, reversed: p.reversed, media: media) else { return nil }
    return (SmearedFootage.forward(p, copy: f.copy), f.url,
            SmearedFootage.phase(from: cut.starts[i], fps: doc.format.fps), continuesAfterSplit(i))
  }

  /// A sped-up copy the preview plays has its Motion blur baked in: once the piece's Motion blur, speed or trim changes
  /// (or Motion blur comes off), the preview is made again, a little after the last change (a slider's drag is many),
  /// so it stops playing the old smear (with the new copy once it's made, the preview's own smear meanwhile).
  func checkSmearedPlaying() {
    guard !smearedPlaying.isEmpty else { return }
    smearedCheck?.cancel()
    smearedCheck = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(400))
      guard let self, !Task.isCancelled else { return }
      let media = self.store.media
      guard self.smearedPlaying.contains(where: { self.smoothedFile($0.key, media: media) != $0.value }) else { return }
      self.smearedPlaying = [:]
      await self.remakePreview()
    }
  }

  /// The pieces among `made` playing a sped-up copy with Motion blur in it (SmearedFootage): the preview leaves its own off them.
  func smearedAmong(_ made: [Int: URL]) -> Set<Int> {
    let media = store.media
    return Set(made.keys.filter { smearSource($0, media: media) != nil })
  }

  /// Whether piece `i`'s sped-up copy can be made: the movement of every footage frame it passes is worked out (the
  /// Motion blur box's work, prepareMotionBlur). Always for Smooth slow-mo's.
  func smearReady(_ i: Int, media: [String: URL]) -> Bool {
    guard let s = smearSource(i, media: media) else { return true }
    return MotionFields.ready(s.file, rotate: doc.clips[cut.pieces[i].clip]?.rotate ?? 0,
                              times: SmearedFootage.fieldTimes(s.piece, fps: doc.format.fps, phase: s.phase, continuesAtEnd: s.continues))
  }

  /// The copies made, by piece, for the preview to play.
  func smoothedToPlay(_ media: [String: URL]) -> [Int: URL] {
    var made: [Int: URL] = [:]
    for i in cut.pieces.indices {
      if let url = smoothedFile(i, media: media), FileManager.default.fileExists(atPath: url.path) { made[i] = url }
    }
    return made
  }

  /// Makes the first copy a piece wants that isn't made yet (one at a time, off the main thread), then makes the preview
  /// again with it and goes on to the next. One that fails is tried `reverseCopyLimit` times, then left: that piece plays
  /// the footage's own frames.
  func makeMissingSmoothed() {
    let media = store.media
    // (a copy for a setting no piece has now, the speed let go elsewhere since, say: stopped, so the one wanted goes next)
    if smoothCopyTask != nil, let making = smoothCopyName,
       !cut.pieces.indices.contains(where: { smoothedFile($0, media: media)?.lastPathComponent == making }),
       !clipOverlaySmearNames(media).contains(making) {
      smoothCopyTask?.cancel(); smoothCopyTask = nil; smoothingCopy = nil; smoothCopyName = nil
    }
    // (nothing left for the box: it or its chip goes, with "Smooth slow motion applied" when one of its copies was just
    // made and plays, or quietly when Smooth slow-mo was undone while it was made)
    if smoothAnnounce, !boxWaiting {
      let plays = cut.pieces.indices.contains { i in
        smoothedFile(i, media: media).map { smoothBoxNames.contains($0.lastPathComponent) && FileManager.default.fileExists(atPath: $0.path) } ?? false
      }
      smoothAnnounce = false; smoothBox = false; smoothWaitedOnMotion = false
      if smoothMadeOne, plays { show("Smooth slow motion applied") }
      smoothBoxNames = []
    }
    smoothMadeOne = false
    // (a copy not for the box being made while the box waits on its own, a sped-up piece's smeared one say: stopped, and
    // made after, so the box's percentage is its own copy's and its ✕ stops only that)
    if smoothCopyTask != nil, let making = smoothCopyName, !smoothBoxNames.isEmpty, !smoothBoxNames.contains(making), boxWaiting {
      smoothCopyTask?.cancel(); smoothCopyTask = nil; smoothingCopy = nil; smoothCopyName = nil
    }
    // (not while a panel is open, Speed's say: the speed may still change)
    guard shown, !closed, smoothCopyTask == nil, panelBase == nil else { return }
    func missing(_ i: Int) -> Bool {
      guard let url = smoothedFile(i, media: media) else { return false }
      return !FileManager.default.fileExists(atPath: url.path) && smoothCopyFailures[url.lastPathComponent, default: 0] < Self.reverseCopyLimit
        && !smoothStopped.contains(url.lastPathComponent) && smearReady(i, media: media)
    }
    // (the box's first: what Speed's ✓ asked for)
    guard let i = cut.pieces.indices.first(where: { missing($0) && smoothBoxNames.contains(smoothedFile($0, media: media)?.lastPathComponent ?? "") })
            ?? cut.pieces.indices.first(where: missing),
          let out = smoothedFile(i, media: media), let clipFile = media[cut.pieces[i].clip] else { makeMissingClipOverlaySmeared(); return }
    let fps = doc.format.fps, dir = store.smoothedDir, name = out.lastPathComponent, rotate = doc.clips[cut.pieces[i].clip]?.rotate ?? 0
    // (a smeared copy from its source: the piece, or a reversed one forwards through its reversed copy)
    let smearFrom = smearSource(i, media: media), smear = smearFrom != nil
    let piece = smearFrom?.piece ?? cut.pieces[i], file = smearFrom?.file ?? clipFile
    let phase = smearFrom?.phase ?? 0, continues = smearFrom?.continues ?? false
    smoothingCopy = 0
    smoothCopyName = name
    smoothCopyTask = Task { [weak self] in
      #if DEBUG
      // (UI tests: held a moment, so the box is there to minimize: -uiTestSmoothSlow)
      if ProcessInfo.processInfo.arguments.contains("-uiTestSmoothSlow") { try? await Task.sleep(for: .seconds(4)) }
      #endif
      // (not footage with see-through parts, HEVC with alpha or ProRes 4444: the copy would have none and show them solid,
      // as a working copy would, PreviewCopies.seeThrough; its pieces keep the footage's own frames)
      if let v = try? await AVURLAsset(url: file).loadTracks(withMediaType: .video).first,
         let formats = try? await v.load(.formatDescriptions), formats.contains(where: PreviewCopies.seeThrough) {
        guard let self, !Task.isCancelled else { return }
        self.smoothSeeThrough.insert(piece.clip)
        self.smoothingCopy = nil; self.smoothCopyTask = nil; self.smoothCopyName = nil
        self.makeMissingSmoothed()
        return
      }
      // (true: made; false: HDR footage, which gets no smeared copy; nil: failed)
      let outcome = try? await Renderer.offMain { () async throws -> Bool in
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let said: (Double) -> Void = { v in Task { @MainActor [weak self] in if self?.smoothingCopy != nil { self?.smoothingCopy = v } } }
        if smear {
          do {
            try await SmearedFootage.make(piece, file: file, rotate: rotate, fps: fps, phase: phase,
                                          continuesAtEnd: continues, to: out, progress: said)
          } catch is SmearedFootage.NotForHDR { return false }
        } else { try await SmoothedFootage.make(piece, file: file, fps: fps, to: out, progress: said) }
        return true
      }
      let made = outcome == true, hdr = outcome == false
      guard let self, !Task.isCancelled else { return }
      self.smoothingCopy = nil; self.smoothCopyTask = nil; self.smoothCopyName = nil
      if hdr { self.smearSkipped.insert(piece.clip) }      // (HDR footage: its preview keeps its own smear, not tried again)
      if made {
        self.smoothCopyFailures[name] = nil
        if self.smoothBoxNames.contains(name) { self.smoothMadeOne = true }   // (its "applied" said as the preview is made again with it)
        await self.remakePreview()
        return
      }
      self.smoothCopyFailures[name, default: 0] += 1
      if self.smoothCopyFailures[name, default: 0] >= Self.reverseCopyLimit, self.smoothAnnounce, self.smoothBoxNames.contains(name) {
        self.show("Smooth slow motion didn't apply in the preview", for: 3)
      }
      self.makeMissingSmoothed()                          // (tried again, up to the limit, then the next)
    }
  }

  // MARK: sped-up overlays' smeared copies

  /// What a sped-up video overlay with Motion blur plays in the preview instead of its clip: the overlay as a piece
  /// timed as it is (its speed or curve, its trim, its Motion blur) and its clip's file; nil when it wants none. A
  /// reversed one is the same piece played forwards through its reversed copy (none until that's made), as a reversed
  /// piece's (smearSource) and as the saved video reads it. A clip with the edit's extra turn is smeared turned, as the
  /// saved video smears it (the movement worked out for the turned picture), and written back unturned, as its player
  /// shows its file (`rotate`). Not HDR or see-through footage (found when one is tried).
  func clipOverlaySmearSource(_ o: TimelineCut.ClipOverlayItem, media: [String: URL]) -> (piece: TimelineCut.Piece, file: URL, rotate: Int, phase: Double)? {
    guard !o.photo, !smearSkipped.contains(o.clip), !smoothSeeThrough.contains(o.clip) else { return nil }
    var p = o.timing
    p.motionBlur = o.motionBlur
    guard SmearedFootage.wanted(p), let f = MotionBlurs.footage(clip: o.clip, a: p.a, b: p.b, reversed: p.reversed, media: media) else { return nil }
    return (SmearedFootage.forward(p, copy: f.copy), f.url, clipRotate(o.clip), SmearedFootage.phase(from: o.from, fps: doc.format.fps))
  }

  /// Where overlay `o`'s smeared copy is (made or not), nil when it wants none.
  func clipOverlaySmearedFile(_ o: TimelineCut.ClipOverlayItem, media: [String: URL]) -> URL? {
    guard let s = clipOverlaySmearSource(o, media: media) else { return nil }
    // (as small as a piece's, SmearedFootage.defaultSide: the passed frames it reads are kept at its size; its look is
    // drawn at the clip's size, ClipOverlayLooks.copyOf)
    let name = SmearedFootage.name(s.piece, source: MediaFingerprint.shortID(s.file), rotate: s.rotate, fps: doc.format.fps, phase: s.phase)
    return store.smoothedDir.appendingPathComponent(name).appendingPathExtension("mov")
  }

  /// Overlay `o`'s smeared copy when it's made: what its player plays.
  func clipOverlaySmeared(_ o: TimelineCut.ClipOverlayItem, media: [String: URL]) -> URL? {
    clipOverlaySmearedFile(o, media: media).flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
  }

  /// The file names of the overlays' smeared copies the cut wants now.
  func clipOverlaySmearNames(_ media: [String: URL]) -> Set<String> {
    Set(cut.clipOverlays.compactMap { clipOverlaySmearedFile($0, media: media)?.lastPathComponent })
  }

  /// Makes the first overlay's smeared copy wanted and not made (once the movement of every footage frame it passes is
  /// worked out: prepareMotionBlur), in the pieces' queue (makeMissingSmoothed: one copy at a time), then puts it on the
  /// overlay's player and goes on. One that fails is tried `reverseCopyLimit` times, then left: that overlay keeps the
  /// preview's own smear.
  func makeMissingClipOverlaySmeared() {
    guard shown, !closed, smoothCopyTask == nil, panelBase == nil else { return }
    let media = store.media, fps = doc.format.fps
    guard let o = cut.clipOverlays.first(where: { o in
      guard let url = clipOverlaySmearedFile(o, media: media), let s = clipOverlaySmearSource(o, media: media) else { return false }
      return !FileManager.default.fileExists(atPath: url.path) && smoothCopyFailures[url.lastPathComponent, default: 0] < Self.reverseCopyLimit
        && MotionFields.ready(s.file, rotate: s.rotate, times: SmearedFootage.fieldTimes(s.piece, fps: fps, phase: s.phase))
    }), let s = clipOverlaySmearSource(o, media: media), let out = clipOverlaySmearedFile(o, media: media) else { return }
    let dir = store.smoothedDir, name = out.lastPathComponent, piece = s.piece, file = s.file, rotate = s.rotate, phase = s.phase
    smoothingCopy = 0
    smoothCopyName = name
    smoothCopyTask = Task { [weak self] in
      // (not footage with see-through parts: the copy would have none, as for a piece's)
      if let v = try? await AVURLAsset(url: file).loadTracks(withMediaType: .video).first,
         let formats = try? await v.load(.formatDescriptions), formats.contains(where: PreviewCopies.seeThrough) {
        guard let self, !Task.isCancelled else { return }
        self.smoothSeeThrough.insert(piece.clip)
        self.smoothingCopy = nil; self.smoothCopyTask = nil; self.smoothCopyName = nil
        self.makeMissingSmoothed()
        return
      }
      // (true: made; false: HDR footage, which gets no smeared copy; nil: failed)
      let outcome = try? await Renderer.offMain { () async throws -> Bool in
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let said: (Double) -> Void = { v in Task { @MainActor [weak self] in if self?.smoothingCopy != nil { self?.smoothingCopy = v } } }
        do { try await SmearedFootage.make(piece, file: file, rotate: rotate, fps: fps, phase: phase, to: out, progress: said) }
        catch is SmearedFootage.NotForHDR { return false }
        return true
      }
      guard let self, !Task.isCancelled else { return }
      self.smoothingCopy = nil; self.smoothCopyTask = nil; self.smoothCopyName = nil
      if outcome == false { self.smearSkipped.insert(piece.clip) }
      if outcome == true { self.smoothCopyFailures[name] = nil; self.invalidateOverlayMediaCache(); self.syncClipOverlayPlayers() }   // (its player plays it now)
      else if outcome == nil { self.smoothCopyFailures[name, default: 0] += 1 }
      self.makeMissingSmoothed()                          // (the next, or this one tried again up to the limit)
    }
  }

  /// The editor closing: a copy being made stops (its part-made file goes with it), and the copies the cut as it's left
  /// doesn't play go (made again if an edit wants one back).
  func closeSmoothed() {
    smoothCopyTask?.cancel(); smoothCopyTask = nil; smoothingCopy = nil; smoothCopyName = nil
    let media = store.media
    let keep = Set(cut.pieces.indices.compactMap { smoothedFile($0, media: media)?.lastPathComponent }).union(clipOverlaySmearNames(media))
    let dir = store.smoothedDir
    Task.detached {
      for name in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] where !keep.contains(name) {
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(name))
      }
    }
  }

  /// Whether a copy the box is for is still to be made (wanted, not made, not failed for good).
  var boxWaiting: Bool {
    let media = store.media
    return cut.pieces.indices.contains { i in
      guard let url = smoothedFile(i, media: media), smoothBoxNames.contains(url.lastPathComponent) else { return false }
      return !FileManager.default.fileExists(atPath: url.path) && smoothCopyFailures[url.lastPathComponent, default: 0] < Self.reverseCopyLimit
        && !smoothStopped.contains(url.lastPathComponent)
    }
  }

  /// The copies the open panel's changes want and aren't made: of the pieces whose speed, curve or Smooth slow-mo it
  /// changed (asked before it closes).
  func smoothAsked() -> Set<String> {
    guard let base = panelBase?.cut else { return [] }
    let media = store.media
    return Set(cut.pieces.indices.compactMap { i -> String? in
      let p = cut.pieces[i]
      guard !base.pieces.indices.contains(i) || base.pieces[i].speed != p.speed || base.pieces[i].curve != p.curve || base.pieces[i].smooth != p.smooth,
            // (Smooth slow-mo's copy, or a smeared one with its slowed frames in it, a reversed curve's too: not a sped-up
            // piece's smeared copy alone, which Motion blur's own box covers)
            SmoothedFootage.wanted(p) || (SmoothedFootage.way(p) != nil && p.slowed && smearSource(i, media: media) != nil),
            let url = smoothedFile(i, media: media), !FileManager.default.fileExists(atPath: url.path) else { return nil }
      return url.lastPathComponent
    })
  }

  /// Progress (0…1) shown in Smooth slow-mo's box and minimized chip: when a curved piece with Motion blur must work
  /// out its `MotionFields` before its combined smeared+smoothed copy can start (`smoothWaitedOnMotion`), the first
  /// half tracks `motionWorking` (0…50 %) and the second half tracks `smoothingCopy` (50…100 %) instead of sitting at 0 %.
  var smoothProgress: Double {
    if smoothWaitedOnMotion {
      if let w = motionWorking, smoothingCopy == nil { return min(0.49, 0.5 * w) }
      return 0.5 + 0.5 * (smoothingCopy ?? 0)
    }
    return smoothingCopy ?? 0
  }

  /// Speed's ✓: while the copies its changes want are made, its box ("Smooth slow motion applying… n %"), then
  /// "applied".
  func boxSmoothing(_ asked: Set<String>) {
    guard !asked.isEmpty else { return }
    smoothBoxNames = asked
    guard boxWaiting else { smoothBoxNames = []; return }
    let media = store.media
    smoothWaitedOnMotion = motionWorking != nil && cut.pieces.indices.contains { i in
      guard let url = smoothedFile(i, media: media), asked.contains(url.lastPathComponent) else { return false }
      return !smearReady(i, media: media)
    }
    smoothAnnounce = true; smoothBox = true
    makeMissingSmoothed()
  }

  /// The box's ✕: its copies stop and Smooth slow-mo comes off their pieces (one undo step); a copy wanted by Optical
  /// flow (Video quality) is left unmade too, not started again quietly.
  func stopSmoothing() {
    smoothCopyTask?.cancel(); smoothCopyTask = nil; smoothingCopy = nil; smoothCopyName = nil
    smoothBox = false; smoothAnnounce = false; smoothWaitedOnMotion = false
    let media = store.media, names = smoothBoxNames
    smoothBoxNames = []
    let waiting = cut.pieces.indices.filter { i in
      guard let url = smoothedFile(i, media: media), names.contains(url.lastPathComponent) else { return false }
      return !FileManager.default.fileExists(atPath: url.path)
    }
    guard !waiting.isEmpty else { return }
    // (what each piece wants after: none, or Optical flow's copy, which is left unmade, not begun again quietly; kept
    // apart from the failures, and forgotten when Smooth slow-mo is picked again, or on Undo or Redo)
    var stopped = names
    change("Smooth slow-mo") { c in for i in waiting { _ = c.setSmooth(i, nil) }; return true }
    for i in waiting { if let url = smoothedFile(i, media: media) { stopped.insert(url.lastPathComponent) } }
    smoothStopped.formUnion(stopped)
    smoothCopyTask?.cancel(); smoothCopyTask = nil; smoothingCopy = nil; smoothCopyName = nil
  }
}

/// The box while Smooth slow-mo's in-between frames are made for the preview: its progress ("Smooth slow motion
/// applying… 60 %"), "Make your video shorter to reduce processing time", ✕ (stop) and Minimize.
struct SmoothSlowMoBox: View {
  @Bindable var model: TimelineEditorModel

  var body: some View {
    ZStack {
      Color.black.opacity(0.55).ignoresSafeArea()
      VStack(spacing: 14) {
        HStack {
          Spacer()
          Button { model.stopSmoothing() } label: {
            Image(systemName: "xmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(VA.text).frame(width: 36, height: 36)
          }
          .accessibilityLabel("Stop")
          .accessibilityIdentifier("timeline.smoothBox.stop")
        }
        Text("Smooth slow motion applying… \(Int((model.smoothProgress * 100).rounded())) %")
          .font(.headline.monospacedDigit()).foregroundStyle(VA.text)
        Text("Make your video shorter to reduce processing time").font(.footnote).foregroundStyle(VA.dim).multilineTextAlignment(.center)
        Button { model.smoothBox = false } label: {
          Text("Minimize").font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
            .frame(maxWidth: .infinity, minHeight: 44).background(VA.text.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        }
        .accessibilityIdentifier("timeline.smoothBox.minimize")
      }
      .padding(.horizontal, 20).padding(.bottom, 20).padding(.top, 8)
      .frame(maxWidth: 300)
      .background(VA.card, in: RoundedRectangle(cornerRadius: 16))
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("timeline.smoothBox")
    }
  }
}

