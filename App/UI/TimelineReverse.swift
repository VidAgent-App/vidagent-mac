// Reverse: the clip plays backwards, its last frame first, picture and sound; its place and length on the timeline don't
// change. A tap makes a reversed copy of the clip's footage on the device behind a box counting "Reversing… n%" (× stops
// it, and nothing changes), then plays it: "Video reversed", one undo step "Reverse". A second tap plays it forwards
// again, at once (its footage never changed: no copy is needed). The piece keeps its footage times; only its mapping is
// mirrored (VideoAgentCore's ReversedFootage.swift says how its picture and sound are read backwards, and
// TimelineCut.reverse what stays put).
import SwiftUI
import VideoAgentCore

struct ReversingCard: View {
  let progress: Double
  let cancel: () -> Void
  /// Minimize: the card goes, a small "Reversing…" pill by the preview stays, and it goes on reversing. Nil: no Minimize.
  var minimize: (() -> Void)? = nil

  var body: some View {
    let pct = Int((progress * 100).rounded())
    ZStack {
      Color.black.opacity(0.45).ignoresSafeArea().contentShape(Rectangle())
      VStack(spacing: 12) {
        ZStack {
          Circle().stroke(VA.ink.opacity(0.18), lineWidth: 3.5)
          Circle()
            .trim(from: 0, to: max(0.05, min(1, progress)))
            .stroke(VA.gold, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
            .rotationEffect(.degrees(-90))
          Image(systemName: "arrow.uturn.backward")
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(VA.gold)
        }
        .frame(width: 44, height: 44)
        Text("Reversing… \(pct)%").font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(.white)
        if let minimize {
          Button("Minimize", action: minimize)
            .font(.footnote.weight(.semibold)).foregroundStyle(.black)
            .padding(.horizontal, 16).padding(.vertical, 7)
            .background(VA.gold, in: Capsule())
            .buttonStyle(.plain)
            .accessibilityIdentifier("timeline.reverseMinimize")
        }
      }
      .frame(width: 186, height: minimize == nil ? 156 : 186)
      .background(EditorPalette.sheetSurface.opacity(0.96), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
      .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(VA.line, lineWidth: 1) }
      .overlay(alignment: .topTrailing) {
        Button(action: cancel) {
          Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(VA.dim).frame(width: 36, height: 36)
        }
        .accessibilityLabel("Stop reversing")
        .accessibilityIdentifier("timeline.reverseCancel")
      }
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("timeline.reversing")
    }
  }
}

extension TimelineCut.Piece {
  /// The footage of its first frame on the timeline: its start, or a reversed clip's last frame (a hair before its end),
  /// for the tiles that show a clip by its first frame (Filters, Velocity effects, the cover's fallback).
  var firstShown: Double { reversed ? max(a, source(at: 0.001)) : a }
}

extension TimelineEditorModel {

  /// Reverse tapped on the selected clip: backwards, or forwards again. One undo step, "Reverse"; the clip and what
  /// rides along stay where they are on the timeline.
  func reverseSelected() {
    guard let i = selected, cut.pieces.indices.contains(i), !cut.pieces[i].isGap, reversing == nil else { return }
    if isRowLocked(.main, row: 0) { show("Main track is locked", for: 1.4); return }
    pause()
    switch cut.reverseRefusal(i) {
    case .photo?: return
    case .soundOnLane?:
      // (the lane plays forwards: reversing the picture would leave its own sound out of step under it)
      show("This clip's sound is on the audio lane, so it can't play backwards", for: 2.5)
      return
    case nil: break
    }
    let p = cut.pieces[i]
    if p.reversed {                                    // forwards again: its own footage, nothing to make
      change("Reverse") { $0.reverse(i) }
      return
    }
    guard let file = store.media[p.clip] else { return }
    if ReversedFootage.copy(clip: p.clip, a: p.a, b: p.b, media: store.media) != nil {
      change("Reverse") { $0.reverse(i) }
      show("Video reversed")
      return
    }
    reversing = 0
    reverseMinimized = false; reversingOverlay = false
    let dir = store.reversedDir
    reverseTask = Task { [weak self] in
      #if DEBUG
      // UI tests: the box held a moment first, so a test sees it and can stop it (the test video reverses in a blink)
      if ProcessInfo.processInfo.arguments.contains("-timelineSlowReverse") {
        for k in 1...10 { try? await Task.sleep(for: .milliseconds(300)); guard !Task.isCancelled else { return }; self?.reversing = Double(k) / 20 }
      }
      #endif
      do {
        _ = try await Renderer.offMain {
          try await ReversedFootage.make(clip: p.clip, file: file, a: p.a, b: p.b, dir: dir) { v in
            Task { @MainActor [weak self] in if self?.reversing != nil { self?.reversing = min(0.99, v) } }
          }
        }
      } catch {
        guard let self, !Task.isCancelled else { return }
        self.reversing = nil; self.reverseTask = nil; self.reverseMinimized = false; self.reversingOverlay = false
        self.show("Couldn't reverse this clip", for: 2.5)
        return
      }
      guard let self, !Task.isCancelled, self.reversing != nil else { return }
      self.reversing = nil; self.reverseTask = nil; self.reverseMinimized = false; self.reversingOverlay = false
      // (the rest of the editor can be used meanwhile, so the clip is checked: it's still the same footage)
      guard self.cut.pieces.indices.contains(i), self.cut.pieces[i] == p, !self.cut.pieces[i].reversed else {
        self.show("The clip changed while it was reversing: click Reverse again", for: 2.5)
        return
      }
      if self.isRowLocked(.main, row: 0) {
        self.show("Main track is locked", for: 1.4)
        return
      }
      self.change("Reverse") { $0.reverse(i) }
      self.show("Video reversed")
    }
  }

  /// Reverse on a video overlay: backwards, or forwards again at once. It stays where it is on its row, the same length;
  /// one undo step "Reverse".
  func reverseSelectedOverlay() {
    guard let j = selectedClipOverlay, cut.clipOverlays.indices.contains(j), reversing == nil else { return }
    if isRowLocked(.overlay, row: clampedRow(.overlay, index: j)) { show("Overlay track is locked", for: 1.4); return }
    pause()
    switch cut.clipOverlayReverseRefusal(j) {
    case .photo?: return
    case .timed?: show("An overlay plays backwards at one speed: take its Curve or Velocity effect off first", for: 3); return
    case .fast?: show("An overlay plays backwards up to 10x", for: 2.5); return
    case nil: break
    }
    let o = cut.clipOverlays[j], tag = o.tag.value
    if o.reversed { change("Reverse") { $0.reverseClipOverlay(j) }; return }
    guard let file = store.media[o.clip] else { return }
    func done() {
      guard let k = clipOverlayIndex(tag: tag), cut.clipOverlays[k].clip == o.clip, cut.clipOverlays[k].a == o.a, cut.clipOverlays[k].b == o.b, !cut.clipOverlays[k].reversed else {
        show("The overlay changed while it was reversing: click Reverse again", for: 2.5)
        return
      }
      if isRowLocked(.overlay, row: clampedRow(.overlay, index: k)) {
        show("Overlay track is locked", for: 1.4)
        return
      }
      var took = false
      change("Reverse") { took = $0.reverseClipOverlay(k); return took }
      syncClipOverlayPlayers()
      if took { show("Video reversed") } else { show("An overlay plays backwards at one speed up to 10x", for: 2.5) }
    }
    if ReversedFootage.copy(clip: o.clip, a: o.a, b: o.b, media: store.media) != nil { done(); return }
    reversing = 0
    reverseMinimized = false; reversingOverlay = true
    let dir = store.reversedDir
    reverseTask = Task { [weak self] in
      #if DEBUG
      if ProcessInfo.processInfo.arguments.contains("-timelineSlowReverse") {
        for k in 1...10 { try? await Task.sleep(for: .milliseconds(300)); guard !Task.isCancelled else { return }; self?.reversing = Double(k) / 20 }
      }
      #endif
      do {
        _ = try await Renderer.offMain {
          try await ReversedFootage.make(clip: o.clip, file: file, a: o.a, b: o.b, dir: dir) { v in
            Task { @MainActor [weak self] in if self?.reversing != nil { self?.reversing = min(0.99, v) } }
          }
        }
      } catch {
        guard let self, !Task.isCancelled else { return }
        self.reversing = nil; self.reverseTask = nil; self.reverseMinimized = false; self.reversingOverlay = false
        self.show("Couldn't reverse this clip", for: 2.5)
        return
      }
      guard let self, !Task.isCancelled, self.reversing != nil else { return }
      self.reversing = nil; self.reverseTask = nil; self.reverseMinimized = false; self.reversingOverlay = false
      done()
    }
  }

  /// The box's ×: the copy stops (nothing half made is kept) and the clip stays as it was.
  func cancelReverse() {
    reverseTask?.cancel(); reverseTask = nil
    reversing = nil; reverseMinimized = false; reversingOverlay = false
  }

  /// A reversed clip whose copy doesn't cover it (trimmed out past it, an edit from another device, or its copy deleted
  /// meanwhile): its copy made now, "Reversing… n%" at the preview's foot meanwhile (the clip shows black until it's
  /// ready, never its footage forwards), and the preview made again with it. Tried again whenever it's missing; only a
  /// stretch that failed `reverseCopyLimit` times is left alone (black, with a notice), so a clip that can't be reversed
  /// isn't tried over and over.
  func makeMissingReversed() {
    guard shown, reverseCopyTask == nil, reversing == nil else { return }
    let media = store.media
    let stretches = cut.pieces.filter { $0.reversed && !$0.photo }.map { (clip: $0.clip, a: $0.a, b: $0.b) }
      + cut.clipOverlays.filter { $0.reversed && !$0.photo }.map { (clip: $0.clip, a: $0.a, b: $0.b) }
    guard let p = stretches.first(where: { media[$0.clip] != nil
                                            && ReversedFootage.copy(clip: $0.clip, a: $0.a, b: $0.b, media: media) == nil
                                            && reverseCopyFailures["\($0.clip)|\($0.a)|\($0.b)", default: 0] < Self.reverseCopyLimit }),
          let file = media[p.clip] else { return }
    let id = "\(p.clip)|\(p.a)|\(p.b)"
    reversingCopy = 0
    let dir = store.reversedDir
    reverseCopyTask = Task { [weak self] in
      let made = (try? await Renderer.offMain {
        try await ReversedFootage.make(clip: p.clip, file: file, a: p.a, b: p.b, dir: dir) { v in
          Task { @MainActor [weak self] in if self?.reversingCopy != nil { self?.reversingCopy = v } }
        }
      }) != nil
      guard let self, !Task.isCancelled else { return }
      self.reversingCopy = nil; self.reverseCopyTask = nil
      if made { self.reverseCopyFailures[id] = nil; self.invalidateOverlayMediaCache(); await self.remakePreview(); self.syncClipOverlayPlayers(); return }
      let failed = self.reverseCopyFailures[id, default: 0] + 1
      self.reverseCopyFailures[id] = failed
      if failed >= Self.reverseCopyLimit { self.show("Couldn't reverse this clip, so it shows black", for: 3) }
      else { self.makeMissingReversed() }                         // (tried again at once, up to the limit)
    }
  }

  /// How many times a stretch's copy is tried before it's left black.
  static let reverseCopyLimit = 3

  /// The editor closing: copies being made stop (nothing half made is kept), and the copies no edit still kept needs go
  /// (ReversedFootage.tidy, which also takes those of clips gone from the project). Its undo history ends here, so only
  /// what lasts is kept: the cut as it's left (the draft ✕ kept, or what Save just saved), the draft on disk and the
  /// saved edit.
  func closeReverse() {
    reverseTask?.cancel(); reverseTask = nil; reversing = nil; reverseMinimized = false; reversingOverlay = false
    reverseCopyTask?.cancel(); reverseCopyTask = nil; reversingCopy = nil
    let media = store.media
    var pieces = cut.pieces.filter(\.reversed).map { (clip: $0.clip, a: $0.a, b: $0.b) }
      + cut.clipOverlays.filter(\.reversed).map { (clip: $0.clip, a: $0.a, b: $0.b) }      // (reversed overlays' too)
    for data in [try? Data(contentsOf: store.editURL), TimelineDraft.load(store.dir)?.edit].compactMap({ $0 }) {
      if let doc = try? store.editDocument(data: data) { pieces += ReversedFootage.reversedStretches(doc.pieces, doc.clipOverlays) }
    }
    let keep = ReversedFootage.needed(pieces, media: media)
    let dir = store.reversedDir
    Task.detached { ReversedFootage.tidy(dir, keeping: keep, clips: media) }
  }
}
