// Mac Desktop Pro NLE primitives in VideoAgentCore:
// 1. Main Track Magnet (Magnet OFF = real silent black photo gaps registered in store.media, so the AVFoundation preview
//    and the export both play them as black silence, drawn as any photo is).
// 2. Non-destructive Compound Clips (⌥G / ⇧⌥G): persistent multi-layer groups stored in desktop-state.json that
//    collapse onto a single block on the timeline, track live members via stable ItemToken UUIDs (immune to moves,
//    trims, splits, text edits, and upstream magnetic ripples), shift/duplicate/delete atomically, and step-inside
//    for nested editing, while edit.json stays exactly what the preview and the export read.
import Foundation

extension TimelineCut {
  // MARK: - Main Track Gaps (Magnet OFF)

  /// Collision-safe clip ID prefix for solid-black silent still PNGs representing empty Main Track gaps.
  public static let gapClipPrefix = "__gap-"

  /// True when any main-track piece is a silent black gap created while Main Track Magnet is OFF.
  public var hasGaps: Bool { pieces.contains(where: \.isGap) }

  /// Builds a silent, still black photo piece of length `length` seconds for Main Track Magnet OFF gaps.
  public static func gapPiece(clip: String, length: Double, token: ItemToken = ItemToken()) -> Piece {
    var p = Piece(clip: clip, a: 0, b: Self.round(max(Self.tiniest, length)), gainDb: Self.muted, photo: true, pushIn: 0)
    p.token = token
    return p
  }

  /// Ensures every piece, overlay, text, track, and sticker carries a globally unique `ItemToken.id`
  /// (assigning fresh tokens to any duplicate copies from split/duplicate/paste) and returns all live token sets.
  @discardableResult
  public mutating func ensureUniqueTokens() -> (
    pieces: Set<UUID>,
    clipOverlays: Set<UUID>,
    texts: Set<UUID>,
    tracks: Set<UUID>,
    stickers: Set<UUID>
  ) {
    var pSeen = Set<UUID>()
    for i in pieces.indices {
      if !pSeen.insert(pieces[i].token.id).inserted {
        pieces[i].token = ItemToken()
        pSeen.insert(pieces[i].token.id)
      }
    }
    var oSeen = Set<UUID>()
    for j in clipOverlays.indices {
      if !oSeen.insert(clipOverlays[j].token.id).inserted {
        clipOverlays[j].token = ItemToken()
        oSeen.insert(clipOverlays[j].token.id)
      }
    }
    var txSeen = Set<UUID>()
    for j in texts.indices {
      if !txSeen.insert(texts[j].token.id).inserted {
        texts[j].token = ItemToken()
        txSeen.insert(texts[j].token.id)
      }
    }
    var trSeen = Set<UUID>()
    for j in tracks.indices {
      if !trSeen.insert(tracks[j].token.id).inserted {
        tracks[j].token = ItemToken()
        trSeen.insert(tracks[j].token.id)
      }
    }
    var stSeen = Set<UUID>()
    for j in overlays.indices {
      if !stSeen.insert(overlays[j].token.id).inserted {
        overlays[j].token = ItemToken()
        stSeen.insert(overlays[j].token.id)
      }
    }
    return (pSeen, oSeen, txSeen, trSeen, stSeen)
  }

  /// Merges adjacent gap pieces (always normalizing to `a = 0, speed = 1, gainDb = muted, pushIn = 0`),
  /// drops sub-2ms slivers, removes trailing gaps (or empties the timeline if only gaps remain), and strips
  /// transitions touching any gap. Updates `trackedIndex` to follow a single real piece across merges.
  mutating func coalesceGaps(tracking trackedIndex: inout Int?) {
    var out: [Piece] = []
    var nextTracked: Int? = nil
    for (idx, raw) in pieces.enumerated() {
      var p = raw
      if p.isGap {
        let len = p.length
        guard len >= Self.tiniest else { continue }
        if let last = out.last, last.isGap {
          out[out.count - 1] = Self.gapPiece(clip: last.clip, length: last.length + len, token: last.token)
        } else {
          out.append(Self.gapPiece(clip: p.clip, length: len, token: p.token))
        }
      } else {
        if out.last?.isGap == true {
          p.transition = nil
          p.transitionOrigin = nil
        }
        if trackedIndex == idx { nextTracked = out.count }
        out.append(p)
      }
    }
    while out.last?.isGap == true { out.removeLast() }
    if let t = nextTracked, !out.indices.contains(t) { nextTracked = nil }
    pieces = out
    trackedIndex = nextTracked
  }

  /// Remove the last real desktop picture while preserving independently editable overlays.
  @discardableResult
  public mutating func deleteLastMainClipKeepingOverlays(_ i: Int, gapClip: String) -> Bool {
    guard pieces.indices.contains(i), !pieces[i].isGap, !clipOverlays.isEmpty,
          gapClip.hasPrefix(Self.gapClipPrefix),
          pieces.indices.allSatisfy({ $0 == i || pieces[$0].isGap }) else { return false }
    let upperEnd = clipOverlays.reduce(textsEnd) { max($0, $1.to) }
    pieces = [Self.gapPiece(clip: gapClip, length: upperEnd)]
    return true
  }

  /// Deletes piece `i` while Main Track Magnet is OFF:
  /// - Deleting a gap piece closes that gap (rippling downstream clips left).
  /// - Deleting the final clip removes it cleanly (plus any newly-trailing gaps) and settles upper layers.
  /// - Deleting an interior clip lifts it into a silent black gap of identical length so all downstream clips
  ///   and upper/audio layers stay pinned at their exact timestamps.
  @discardableResult
  public mutating func deleteLeavingGap(_ i: Int, gapClip: String) -> Bool {
    guard pieces.indices.contains(i) else { return false }
    if pieces[i].isGap { return closeGap(i) }
    // Deleting the sole remaining real clip empties the timeline cleanly (including any leading gaps)
    if pieces.indices.allSatisfy({ $0 == i || pieces[$0].isGap }) {
      let old = pieces
      let oldEnd = duration
      if linkage {
        let start = starts[i]
        splitEffects(at: [start, start + pieces[i].length], dropping: (start, start + pieces[i].length))
        splitFilterBlocks(at: [start, start + pieces[i].length], dropping: (start, start + pieces[i].length))
        splitGraphicClips(at: [start, start + pieces[i].length], dropping: (start, start + pieces[i].length))
      }
      pieces.removeAll()
      if linkage { soundsFollow(old, map: { t in t < oldEnd + 0.0005 ? nil : t }) }
      settleLayers()
      return true
    }
    if i == pieces.count - 1 {
      guard delete(i) else { return false }
      var trk: Int? = nil
      coalesceGaps(tracking: &trk)
      settleLayers()
      return true
    }
    let len = pieces[i].length
    pieces[i] = Self.gapPiece(clip: gapClip, length: len)
    if i + 1 < pieces.count {
      pieces[i + 1].transition = nil
      pieces[i + 1].transitionOrigin = nil
    }
    var trk: Int? = nil
    coalesceGaps(tracking: &trk)
    return true
  }

  /// Non-magnetic Q/W (`deleteSide`): removes footage before or after playhead `t` on piece `i` while inserting
  /// a gap in the removed space so downstream clips remain pinned at their timestamps.
  /// Returns the updated index of piece `i`, or `nil` if unchanged.
  @discardableResult
  public mutating func deleteSideLeavingGap(_ i: Int, at t: Double, before: Bool, gapClip: String) -> Int? {
    guard pieces.indices.contains(i), !pieces[i].isGap, t.isFinite else { return nil }
    let start = starts[i], len = pieces[i].length, end = start + len
    guard t > start + Self.shortest - 1e-9, t < end - Self.shortest + 1e-9 else { return nil }
    return trimLeavingGap(i, leading: before, by: before ? (t - start) : (t - end), gapClip: gapClip)
  }

  /// Non-magnetic edge trim on piece `i` (Magnet OFF):
  /// - Trimming shorter inserts or expands an adjacent gap so every other clip and upper/audio layer stays pinned.
  /// - Trimming longer consumes adjacent gap space (strictly capped to `availGap`, even for speed-curved clips,
  ///   so downstream clips never shift or get overwritten).
  /// Returns the updated index of piece `i` (which may shift by ±1 when a leading gap is inserted/removed), or `nil` if unchanged.
  @discardableResult
  public mutating func trimLeavingGap(_ i: Int, leading: Bool, by deltaSeconds: Double, gapClip: String) -> Int? {
    guard pieces.indices.contains(i), !pieces[i].isGap, deltaSeconds.isFinite else { return nil }
    let beforePieces = pieces
    let savedLinkage = linkage
    linkage = false
    defer { linkage = savedLinkage }

    var tracked: Int? = i
    var shrunkFinalClip = false

    func extendPieceCapped(_ idx: Int, leading: Bool, maxPull: Double, availGap: Double) -> Double {
      let basePiece = pieces[idx]
      let oldLen = basePiece.length
      func tryPull(_ p: Double) -> Piece {
        var copy = self
        copy.pieces[idx] = basePiece
        if leading {
          copy.trimStart(idx, to: basePiece.footage(atTimeline: -p))
        } else {
          copy.trimEnd(idx, to: basePiece.footage(atTimeline: oldLen + p))
        }
        return copy.pieces[idx]
      }
      var candidate = tryPull(maxPull)
      if candidate.length - oldLen > availGap + 1e-4 {
        // Speed-curved clips can map linear pull slightly past availGap: binary-search exact capped pull
        var lo = 0.0, hi = maxPull
        for _ in 0..<14 {
          let mid = (lo + hi) * 0.5
          let probe = tryPull(mid)
          if probe.length - oldLen <= availGap + 1e-4 {
            lo = mid
            candidate = probe
          } else {
            hi = mid
          }
        }
        if candidate.length - oldLen > availGap + 1e-4 {
          candidate = tryPull(lo)
        }
      }
      pieces[idx] = candidate
      return Self.round(max(0, candidate.length - oldLen))
    }

    if leading {
      if deltaSeconds > 0 {
        let oldLen = pieces[i].length
        trimStart(i, to: pieces[i].footage(atTimeline: deltaSeconds))
        let shrunk = Self.round(oldLen - pieces[i].length)
        guard shrunk >= Self.tiniest else { return nil }
        if i > 0 && pieces[i - 1].isGap {
          let existing = pieces[i - 1]
          pieces[i - 1] = Self.gapPiece(clip: existing.clip, length: existing.length + shrunk, token: existing.token)
        } else {
          pieces.insert(Self.gapPiece(clip: gapClip, length: shrunk), at: i)
          tracked = i + 1
        }
      } else if deltaSeconds < 0 {
        guard i > 0 && pieces[i - 1].isGap else { return nil }
        let existing = pieces[i - 1]
        let availGap = existing.length
        let pull = min(-deltaSeconds, availGap)
        let grown = extendPieceCapped(i, leading: true, maxPull: pull, availGap: availGap)
        guard grown >= Self.tiniest else { return nil }
        let remGap = Self.round(availGap - grown)
        if remGap < Self.tiniest {
          pieces.remove(at: i - 1)
          tracked = i - 1
        } else {
          pieces[i - 1] = Self.gapPiece(clip: existing.clip, length: remGap, token: existing.token)
        }
      } else {
        return nil
      }
    } else {
      if deltaSeconds < 0 {
        let oldLen = pieces[i].length
        trimEnd(i, to: pieces[i].footage(atTimeline: oldLen + deltaSeconds))
        let shrunk = Self.round(oldLen - pieces[i].length)
        guard shrunk >= Self.tiniest else { return nil }
        if i < pieces.count - 1 {
          if pieces[i + 1].isGap {
            let existing = pieces[i + 1]
            pieces[i + 1] = Self.gapPiece(clip: existing.clip, length: existing.length + shrunk, token: existing.token)
          } else {
            pieces.insert(Self.gapPiece(clip: gapClip, length: shrunk), at: i + 1)
          }
        } else {
          shrunkFinalClip = true
        }
      } else if deltaSeconds > 0 {
        if i < pieces.count - 1 {
          guard pieces[i + 1].isGap else { return nil }
          let existing = pieces[i + 1]
          let availGap = existing.length
          let pull = min(deltaSeconds, availGap)
          let grown = extendPieceCapped(i, leading: false, maxPull: pull, availGap: availGap)
          guard grown >= Self.tiniest else { return nil }
          let remGap = Self.round(availGap - grown)
          if remGap < Self.tiniest {
            pieces.remove(at: i + 1)
          } else {
            pieces[i + 1] = Self.gapPiece(clip: existing.clip, length: remGap, token: existing.token)
          }
        } else {
          let oldLen = pieces[i].length
          trimEnd(i, to: pieces[i].footage(atTimeline: oldLen + deltaSeconds))
          guard abs(pieces[i].length - oldLen) >= Self.tiniest else { return nil }
        }
      } else {
        return nil
      }
    }

    coalesceGaps(tracking: &tracked)
    if shrunkFinalClip { settleLayers() }
    return pieces == beforePieces ? nil : tracked
  }

  /// Resolves the nearest collision-free Main Track start time for sliding piece `i` toward `targetStart` (Magnet OFF)
  /// without moving any other main-track clip. Shared by both the live drag ghost and `slidePiece`.
  public func nearestFreeSlideStart(for i: Int, targetStart: Double) -> Double? {
    guard pieces.indices.contains(i), !pieces[i].isGap, targetStart.isFinite else { return nil }
    let st = starts
    let len = pieces[i].length
    var others: [(start: Double, end: Double)] = []
    for k in pieces.indices where k != i && !pieces[k].isGap && st.indices.contains(k) {
      others.append((st[k], st[k] + pieces[k].length))
    }
    others.sort { $0.start < $1.start }

    var freeRanges: [(lo: Double, hi: Double)] = []
    var cursor = 0.0
    for o in others {
      if o.start - cursor >= len - 1e-4 {
        freeRanges.append((cursor, max(cursor, o.start - len)))
      }
      cursor = max(cursor, o.end)
    }
    freeRanges.append((cursor, Double.greatestFiniteMagnitude))

    let want = max(0, Self.round(targetStart))
    var placed = st[i]
    var bestDist = Double.infinity
    for slot in freeRanges {
      let candidate = Self.round(min(slot.hi, max(slot.lo, want)))
      let dist = abs(candidate - want)
      if dist < bestDist - 1e-6 {
        bestDist = dist
        placed = candidate
      }
    }
    return placed
  }

  /// Where a clip `length` seconds long would start in the Main Track's empty space (Magnet OFF): inside a gap long
  /// enough to hold all of it, as near `t` as that gap allows; of several gaps, the place nearest `t`. Nil when no gap
  /// is long enough.
  public func mainGapStart(fitting length: Double, near t: Double) -> Double? {
    guard length.isFinite, t.isFinite else { return nil }
    let st = starts
    var best: Double?
    for (g, p) in pieces.enumerated() where p.isGap && p.length >= length - 0.002 {
      let lo = st[g], hi = max(lo, lo + p.length - length)
      let candidate = Self.round(min(hi, max(lo, t)))
      if let b = best, abs(b - t) <= abs(candidate - t) { continue }
      best = candidate
    }
    return best
  }

  /// Slides piece `i` freely along the Main Track to `targetStart` (Magnet OFF), filling empty space with gaps
  /// while keeping every other main-track clip stationary at its exact timestamp.
  /// Returns the piece's new index, or `nil` if unchanged.
  @discardableResult
  public mutating func slidePiece(_ i: Int, to targetStart: Double, gapClip: String) -> Int? {
    guard pieces.indices.contains(i), !pieces[i].isGap,
          let placed = nearestFreeSlideStart(for: i, targetStart: targetStart) else { return nil }
    let oldPieces = pieces
    let oldStarts = starts
    var moved = pieces[i]
    let len = moved.length
    let origStart = oldStarts[i]
    guard abs(placed - origStart) >= Self.tiniest else { return nil }

    var others: [(piece: Piece, start: Double, end: Double)] = []
    for k in pieces.indices where k != i && !pieces[k].isGap {
      others.append((pieces[k], oldStarts[k], oldStarts[k] + pieces[k].length))
    }
    others.sort { $0.start < $1.start }

    moved.transition = nil
    moved.transitionOrigin = nil

    var entries: [(piece: Piece, start: Double, isMoved: Bool)] = others.map { ($0.piece, $0.start, false) }
    entries.append((moved, placed, true))
    entries.sort { a, b in
      if abs(a.start - b.start) > 1e-6 { return a.start < b.start }
      return a.isMoved && !b.isMoved
    }

    var out: [Piece] = []
    var cur = 0.0
    var tracked: Int? = nil
    for e in entries {
      let gap = Self.round(e.start - cur)
      if gap >= Self.tiniest {
        out.append(Self.gapPiece(clip: gapClip, length: gap))
        cur += gap
      }
      var p = e.piece
      if out.last?.isGap == true {
        p.transition = nil
        p.transitionOrigin = nil
      }
      if e.isMoved { tracked = out.count }
      out.append(p)
      cur += p.length
    }

    pieces = out
    coalesceGaps(tracking: &tracked)
    // Explicit piecewise map: items riding on `moved` follow to `placed`; every other timestamp stays stationary
    // (soundsFollow maps start timestamps `from`/`at` only and preserves item durations, so endpoints never invert).
    let delta = placed - origStart
    soundsFollow(oldPieces, map: { t in
      if t >= origStart - 0.001 && t < origStart + len - 0.001 {
        return Self.round(max(0, t + delta))
      }
      return t
    })
    return tracked
  }

  /// Closes gap piece `i`, rippling downstream clips and linked layers left by the gap's exact duration.
  @discardableResult
  public mutating func closeGap(_ i: Int) -> Bool {
    guard pieces.indices.contains(i), pieces[i].isGap else { return false }
    let old = pieces
    let gStart = starts[i]
    let gLen = pieces[i].length
    pieces.remove(at: i)
    var trk: Int? = nil
    coalesceGaps(tracking: &trk)
    soundsFollow(old, map: { t in
      if t <= gStart + 1e-6 { return t }
      if t < gStart + gLen { return gStart }
      return Self.round(max(0, t - gLen))
    })
    settleLayers()
    return true
  }

  /// Closes every gap on the Main Track in one atomic step, monotonically shifting downstream linked layers left.
  /// Returns number of gaps closed.
  @discardableResult
  public mutating func closeAllGaps() -> Int {
    let st = starts
    var closedSpans: [(start: Double, end: Double)] = []
    for (i, p) in pieces.enumerated() where p.isGap && st.indices.contains(i) {
      closedSpans.append((st[i], st[i] + p.length))
    }
    guard !closedSpans.isEmpty else { return 0 }
    let old = pieces
    pieces.removeAll(where: \.isGap)
    soundsFollow(old, map: { t in
      var removed = 0.0
      for g in closedSpans {
        if t >= g.end {
          removed += g.end - g.start
        } else if t > g.start {
          removed += t - g.start
        }
      }
      return Self.round(max(0, t - removed))
    })
    settleLayers()
    return closedSpans.count
  }

  // MARK: - Compound Clips (⌥G / ⇧⌥G)

  /// Non-destructive multi-layer Compound Clip grouping persisted in `desktop-state.json`.
  /// Live sessions track membership by stable `ItemToken` UUIDs (immune to moves, trims, splits, text edits,
  /// and upstream ripples); `desktop-state.json` stores compact fingerprints rebound cleanly on reopen.
  public struct CompoundClip: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var pieceFingerprints: [String]
    public var overlayFingerprints: [String]
    public var textFingerprints: [String]
    public var trackFingerprints: [String]
    public var stickerFingerprints: [String]

    /// Ephemeral live item tokens (not written to desktop-state.json; rebound on session load).
    public var pieceTokens: Set<UUID> = []
    public var overlayTokens: Set<UUID> = []
    public var textTokens: Set<UUID> = []
    public var trackTokens: Set<UUID> = []
    public var stickerTokens: Set<UUID> = []

    enum CodingKeys: String, CodingKey {
      case id, name, pieceFingerprints, overlayFingerprints, textFingerprints, trackFingerprints, stickerFingerprints
    }

    public var hasLiveTokens: Bool {
      !pieceTokens.isEmpty || !overlayTokens.isEmpty || !textTokens.isEmpty || !trackTokens.isEmpty || !stickerTokens.isEmpty
    }

    public init(
      id: UUID = UUID(),
      name: String,
      pieceFingerprints: [String] = [],
      overlayFingerprints: [String] = [],
      textFingerprints: [String] = [],
      trackFingerprints: [String] = [],
      stickerFingerprints: [String] = [],
      pieceTokens: Set<UUID> = [],
      overlayTokens: Set<UUID> = [],
      textTokens: Set<UUID> = [],
      trackTokens: Set<UUID> = [],
      stickerTokens: Set<UUID> = []
    ) {
      self.id = id
      self.name = name
      self.pieceFingerprints = pieceFingerprints
      self.overlayFingerprints = overlayFingerprints
      self.textFingerprints = textFingerprints
      self.trackFingerprints = trackFingerprints
      self.stickerFingerprints = stickerFingerprints
      self.pieceTokens = pieceTokens
      self.overlayTokens = overlayTokens
      self.textTokens = textTokens
      self.trackTokens = trackTokens
      self.stickerTokens = stickerTokens
    }

    public init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      id = try c.decode(UUID.self, forKey: .id)
      name = try c.decode(String.self, forKey: .name)
      pieceFingerprints = try c.decodeIfPresent([String].self, forKey: .pieceFingerprints) ?? []
      overlayFingerprints = try c.decodeIfPresent([String].self, forKey: .overlayFingerprints) ?? []
      textFingerprints = try c.decodeIfPresent([String].self, forKey: .textFingerprints) ?? []
      trackFingerprints = try c.decodeIfPresent([String].self, forKey: .trackFingerprints) ?? []
      stickerFingerprints = try c.decodeIfPresent([String].self, forKey: .stickerFingerprints) ?? []
    }
  }

  /// Resolved live indices and timeline bounds `[from, to]` of a `CompoundClip` within the current `TimelineCut`.
  public struct CompoundMembers: Equatable, Sendable {
    public var pieces: Set<Int>
    public var clipOverlays: Set<Int>
    public var texts: Set<Int>
    public var tracks: Set<Int>
    public var stickers: Set<Int>
    public var from: Double
    public var to: Double

    public init(
      pieces: Set<Int> = [],
      clipOverlays: Set<Int> = [],
      texts: Set<Int> = [],
      tracks: Set<Int> = [],
      stickers: Set<Int> = [],
      from: Double = 0,
      to: Double = 0
    ) {
      self.pieces = pieces
      self.clipOverlays = clipOverlays
      self.texts = texts
      self.tracks = tracks
      self.stickers = stickers
      self.from = from
      self.to = to
    }

    public var isEmpty: Bool {
      pieces.isEmpty && clipOverlays.isEmpty && texts.isEmpty && tracks.isEmpty && stickers.isEmpty
    }
    public var layerCount: Int {
      pieces.count + clipOverlays.count + texts.count + tracks.count + stickers.count
    }
    public var duration: Double { max(0, to - from) }
  }

  private static func compoundCentis(_ t: Double) -> Int {
    guard t.isFinite else { return 0 }
    return Int((max(-1e6, min(1e6, t)) * 100).rounded())
  }

  /// Stable fingerprint for a Main Track piece (excluding gaps) used for session persistence of Compound Clips.
  public static func pieceRowFingerprint(_ p: Piece, start: Double) -> String {
    "p|\(p.clip)|\(compoundCentis(start))|\(compoundCentis(p.a))|\(compoundCentis(p.b))"
  }

  /// Stable fingerprint for a sticker/drawing/shape overlay used for session persistence of Compound Clips.
  public static func stickerRowFingerprint(_ o: OverlayItem) -> String {
    "s|\(o.image)|\(o.shape?.kind ?? "")|\(compoundCentis(o.from))|\(compoundCentis(o.to))|\(compoundCentis(o.x))|\(compoundCentis(o.y))"
  }

  private func buildCompoundMembers(
    pieces usedPieces: Set<Int>,
    clipOverlays usedOverlays: Set<Int>,
    texts usedTexts: Set<Int>,
    tracks usedTracks: Set<Int>,
    stickers usedStickers: Set<Int>,
    starts st: [Double]
  ) -> CompoundMembers {
    var lo = Double.infinity, hi = -Double.infinity
    for i in usedPieces where pieces.indices.contains(i) && st.indices.contains(i) {
      lo = min(lo, st[i]); hi = max(hi, st[i] + pieces[i].length)
    }
    for j in usedOverlays where clipOverlays.indices.contains(j) {
      lo = min(lo, clipOverlays[j].from); hi = max(hi, clipOverlays[j].to)
    }
    for j in usedTexts where texts.indices.contains(j) {
      lo = min(lo, texts[j].from); hi = max(hi, texts[j].to)
    }
    for j in usedTracks where tracks.indices.contains(j) {
      lo = min(lo, tracks[j].from); hi = max(hi, tracks[j].to)
    }
    for j in usedStickers where overlays.indices.contains(j) {
      lo = min(lo, overlays[j].from); hi = max(hi, overlays[j].to)
    }
    if !lo.isFinite || !hi.isFinite { lo = 0; hi = 0 }
    return CompoundMembers(pieces: usedPieces, clipOverlays: usedOverlays, texts: usedTexts, tracks: usedTracks, stickers: usedStickers, from: lo, to: hi)
  }

  /// Resolves `compound` to live indices and timeline bounds in `self`.
  /// Uses live `ItemToken` UUIDs whenever bound (immune to trims, moves, splits, edits, and upstream ripples),
  /// falling back to fingerprint matching only for freshly decoded compounds prior to `rebindCompoundsAfterLoad`.
  public func resolveCompound(_ compound: CompoundClip) -> CompoundMembers {
    let st = starts
    if compound.hasLiveTokens {
      let usedPieces = Set(pieces.indices.filter { !pieces[$0].isGap && compound.pieceTokens.contains(pieces[$0].token.id) })
      let usedOverlays = Set(clipOverlays.indices.filter { compound.overlayTokens.contains(clipOverlays[$0].token.id) })
      let usedTexts = Set(texts.indices.filter { compound.textTokens.contains(texts[$0].token.id) })
      let usedTracks = Set(tracks.indices.filter { compound.trackTokens.contains(tracks[$0].token.id) })
      let usedStickers = Set(overlays.indices.filter { compound.stickerTokens.contains(overlays[$0].token.id) })
      return buildCompoundMembers(pieces: usedPieces, clipOverlays: usedOverlays, texts: usedTexts, tracks: usedTracks, stickers: usedStickers, starts: st)
    }

    var usedPieces = Set<Int>()
    for fp in compound.pieceFingerprints {
      if let hit = pieces.indices.first(where: { !pieces[$0].isGap && !usedPieces.contains($0) && st.indices.contains($0) && Self.pieceRowFingerprint(pieces[$0], start: st[$0]) == fp }) {
        usedPieces.insert(hit)
      }
    }
    var usedOverlays = Set<Int>()
    for fp in compound.overlayFingerprints {
      if let hit = clipOverlays.indices.first(where: { !usedOverlays.contains($0) && Self.overlayRowFingerprint(clipOverlays[$0]) == fp }) {
        usedOverlays.insert(hit)
      }
    }
    var usedTexts = Set<Int>()
    for fp in compound.textFingerprints {
      if let hit = texts.indices.first(where: { !usedTexts.contains($0) && Self.textRowFingerprint(texts[$0]) == fp }) {
        usedTexts.insert(hit)
      }
    }
    var usedTracks = Set<Int>()
    for fp in compound.trackFingerprints {
      if let hit = tracks.indices.first(where: { !usedTracks.contains($0) && Self.trackRowFingerprint(tracks[$0]) == fp }) {
        usedTracks.insert(hit)
      }
    }
    var usedStickers = Set<Int>()
    for fp in compound.stickerFingerprints {
      if let hit = overlays.indices.first(where: { !usedStickers.contains($0) && Self.stickerRowFingerprint(overlays[$0]) == fp }) {
        usedStickers.insert(hit)
      }
    }
    return buildCompoundMembers(pieces: usedPieces, clipOverlays: usedOverlays, texts: usedTexts, tracks: usedTracks, stickers: usedStickers, starts: st)
  }

  /// Binds persisted compounds loaded from `desktop-state.json` 1-to-1 onto live `ItemToken`s across the entire cut,
  /// guaranteeing no two loaded compounds ever claim the same item and pruning any empty/stale entries.
  public func rebindCompoundsAfterLoad(_ saved: [CompoundClip]) -> [CompoundClip] {
    let st = starts
    var claimedPieces = Set<Int>(), claimedOverlays = Set<Int>(), claimedTexts = Set<Int>(), claimedTracks = Set<Int>(), claimedStickers = Set<Int>()
    var bound: [CompoundClip] = []
    for raw in saved {
      var pIdx = Set<Int>(), oIdx = Set<Int>(), txIdx = Set<Int>(), trIdx = Set<Int>(), stIdx = Set<Int>()
      for fp in raw.pieceFingerprints {
        if let hit = pieces.indices.first(where: { !pieces[$0].isGap && !claimedPieces.contains($0) && st.indices.contains($0) && Self.pieceRowFingerprint(pieces[$0], start: st[$0]) == fp }) {
          claimedPieces.insert(hit); pIdx.insert(hit)
        }
      }
      for fp in raw.overlayFingerprints {
        if let hit = clipOverlays.indices.first(where: { !claimedOverlays.contains($0) && Self.overlayRowFingerprint(clipOverlays[$0]) == fp }) {
          claimedOverlays.insert(hit); oIdx.insert(hit)
        }
      }
      for fp in raw.textFingerprints {
        if let hit = texts.indices.first(where: { !claimedTexts.contains($0) && Self.textRowFingerprint(texts[$0]) == fp }) {
          claimedTexts.insert(hit); txIdx.insert(hit)
        }
      }
      for fp in raw.trackFingerprints {
        if let hit = tracks.indices.first(where: { !claimedTracks.contains($0) && Self.trackRowFingerprint(tracks[$0]) == fp }) {
          claimedTracks.insert(hit); trIdx.insert(hit)
        }
      }
      for fp in raw.stickerFingerprints {
        if let hit = overlays.indices.first(where: { !claimedStickers.contains($0) && Self.stickerRowFingerprint(overlays[$0]) == fp }) {
          claimedStickers.insert(hit); stIdx.insert(hit)
        }
      }
      guard !pIdx.isEmpty || !oIdx.isEmpty || !txIdx.isEmpty || !trIdx.isEmpty || !stIdx.isEmpty else { continue }
      var c = raw
      c.pieceTokens = Set(pIdx.map { pieces[$0].token.id })
      c.overlayTokens = Set(oIdx.map { clipOverlays[$0].token.id })
      c.textTokens = Set(txIdx.map { texts[$0].token.id })
      c.trackTokens = Set(trIdx.map { tracks[$0].token.id })
      c.stickerTokens = Set(stIdx.map { overlays[$0].token.id })
      bound.append(refreshCompound(c))
    }
    return bound
  }

  /// Creates a `CompoundClip` referencing the specified live indices (gap pieces excluded) with both live tokens and fingerprints.
  public func createCompound(
    name: String,
    pieces pieceIndices: Set<Int> = [],
    clipOverlays overlayIndices: Set<Int> = [],
    texts textIndices: Set<Int> = [],
    tracks trackIndices: Set<Int> = [],
    stickers stickerIndices: Set<Int> = []
  ) -> CompoundClip? {
    let st = starts
    let validPieces = pieceIndices.filter { pieces.indices.contains($0) && !pieces[$0].isGap && st.indices.contains($0) }.sorted()
    let validOverlays = overlayIndices.filter { clipOverlays.indices.contains($0) }.sorted()
    let validTexts = textIndices.filter { texts.indices.contains($0) }.sorted()
    let validTracks = trackIndices.filter { tracks.indices.contains($0) }.sorted()
    let validStickers = stickerIndices.filter { overlays.indices.contains($0) }.sorted()
    guard !validPieces.isEmpty || !validOverlays.isEmpty || !validTexts.isEmpty || !validTracks.isEmpty || !validStickers.isEmpty else {
      return nil
    }
    return CompoundClip(
      name: name,
      pieceFingerprints: validPieces.map { Self.pieceRowFingerprint(pieces[$0], start: st[$0]) },
      overlayFingerprints: validOverlays.map { Self.overlayRowFingerprint(clipOverlays[$0]) },
      textFingerprints: validTexts.map { Self.textRowFingerprint(texts[$0]) },
      trackFingerprints: validTracks.map { Self.trackRowFingerprint(tracks[$0]) },
      stickerFingerprints: validStickers.map { Self.stickerRowFingerprint(overlays[$0]) },
      pieceTokens: Set(validPieces.map { pieces[$0].token.id }),
      overlayTokens: Set(validOverlays.map { clipOverlays[$0].token.id }),
      textTokens: Set(validTexts.map { texts[$0].token.id }),
      trackTokens: Set(validTracks.map { tracks[$0].token.id }),
      stickerTokens: Set(validStickers.map { overlays[$0].token.id })
    )
  }

  /// Re-encodes `compound`'s serialized fingerprints & pruned live tokens from its currently resolved members in `self`.
  public func refreshCompound(_ compound: CompoundClip) -> CompoundClip {
    let members = resolveCompound(compound)
    let st = starts
    var out = compound
    let validPieces = members.pieces.filter { pieces.indices.contains($0) && !pieces[$0].isGap && st.indices.contains($0) }.sorted()
    let validOverlays = members.clipOverlays.filter { clipOverlays.indices.contains($0) }.sorted()
    let validTexts = members.texts.filter { texts.indices.contains($0) }.sorted()
    let validTracks = members.tracks.filter { tracks.indices.contains($0) }.sorted()
    let validStickers = members.stickers.filter { overlays.indices.contains($0) }.sorted()
    out.pieceFingerprints = validPieces.map { Self.pieceRowFingerprint(pieces[$0], start: st[$0]) }
    out.overlayFingerprints = validOverlays.map { Self.overlayRowFingerprint(clipOverlays[$0]) }
    out.textFingerprints = validTexts.map { Self.textRowFingerprint(texts[$0]) }
    out.trackFingerprints = validTracks.map { Self.trackRowFingerprint(tracks[$0]) }
    out.stickerFingerprints = validStickers.map { Self.stickerRowFingerprint(overlays[$0]) }
    out.pieceTokens = Set(validPieces.map { pieces[$0].token.id })
    out.overlayTokens = Set(validOverlays.map { clipOverlays[$0].token.id })
    out.textTokens = Set(validTexts.map { texts[$0].token.id })
    out.trackTokens = Set(validTracks.map { tracks[$0].token.id })
    out.stickerTokens = Set(validStickers.map { overlays[$0].token.id })
    return out
  }

  /// Shifts all constituent layers of `compound` horizontally as a single rigid unit by `delta` seconds
  /// and refreshes `compound`'s fingerprints atomically.
  /// - Upper/audio-only compounds shift freely via `shiftSelection`.
  /// - Compounds containing main-track pieces require `gapClip != nil` (Main Track Magnet OFF) to slide main-track
  ///   pieces rigidly in sync with their upper/audio layers without moving non-member main clips.
  @discardableResult
  public mutating func shiftCompound(
    _ compound: inout CompoundClip,
    by delta: Double,
    gapClip: String? = nil,
    lockedTracks: Set<Int> = []
  ) -> Double {
    guard delta.isFinite, abs(delta) >= 1e-4 else { return 0 }
    let members = resolveCompound(compound)
    guard !members.isEmpty else { return 0 }

    if members.pieces.isEmpty {
      let applied = shiftSelection(
        tracks: members.tracks,
        texts: members.texts,
        overlays: members.stickers,
        clipOverlays: members.clipOverlays,
        lockedTracks: lockedTracks,
        by: delta
      )
      if abs(applied) >= 1e-4 {
        compound = refreshCompound(compound)
      }
      return applied
    }

    // Main-track pieces included: slide the whole member piece group rigidly into gap space when gapClip is provided
    guard let gapClip else { return 0 }
    let oldStarts = starts
    let memberPieces = members.pieces.sorted()
    guard !memberPieces.isEmpty else { return 0 }

    let groupEntries: [(piece: Piece, start: Double, end: Double)] = memberPieces.map {
      (pieces[$0], oldStarts[$0], oldStarts[$0] + pieces[$0].length)
    }
    let others: [(piece: Piece, start: Double, end: Double)] = pieces.indices.compactMap { k in
      guard !members.pieces.contains(k), !pieces[k].isGap else { return nil }
      return (pieces[k], oldStarts[k], oldStarts[k] + pieces[k].length)
    }.sorted { $0.start < $1.start }

    // Clamp delta against 0, neighboring non-member main-track clips, and non-moving upper-layer bounds
    var minDelta = -members.from
    var maxDelta = Double.greatestFiniteMagnitude
    for g in groupEntries {
      minDelta = max(minDelta, -g.start)
      for o in others {
        if o.end <= g.start + 0.002 {
          minDelta = max(minDelta, o.end - g.start)
        } else if o.start >= g.end - 0.002 {
          maxDelta = min(maxDelta, o.start - g.end)
        }
      }
    }
    var clamped = Self.round(min(maxDelta, max(minDelta, delta)))
    guard abs(clamped) >= Self.tiniest else { return 0 }

    for g in groupEntries {
      let ns = g.start + clamped, ne = g.end + clamped
      for o in others where ne > o.start + 0.002 && ns < o.end - 0.002 {
        return 0
      }
    }

    let beforeCut = self
    let hasUpperOrAudio = !members.clipOverlays.isEmpty || !members.texts.isEmpty || !members.tracks.isEmpty || !members.stickers.isEmpty

    // Helper that materializes the main track shifted by `shiftD`
    func rebuildPieces(shiftBy shiftD: Double) {
      var allEntries: [(piece: Piece, start: Double, isMember: Bool)] = others.map { ($0.piece, $0.start, false) }
      for g in groupEntries {
        var p = g.piece
        p.transition = nil
        p.transitionOrigin = nil
        allEntries.append((p, Self.round(g.start + shiftD), true))
      }
      allEntries.sort { a, b in
        if abs(a.start - b.start) > 1e-6 { return a.start < b.start }
        return a.isMember && !b.isMember
      }
      var out: [Piece] = []
      var cur = 0.0
      for e in allEntries {
        let gap = Self.round(e.start - cur)
        if gap >= Self.tiniest {
          out.append(Self.gapPiece(clip: gapClip, length: gap))
          cur += gap
        }
        var p = e.piece
        if out.last?.isGap == true { p.transition = nil; p.transitionOrigin = nil }
        out.append(p)
        cur += p.length
      }
      pieces = out
      var trk: Int? = nil
      coalesceGaps(tracking: &trk)
    }

    rebuildPieces(shiftBy: clamped)

    if hasUpperOrAudio {
      let applied = shiftSelection(
        tracks: members.tracks,
        texts: members.texts,
        overlays: members.stickers,
        clipOverlays: members.clipOverlays,
        lockedTracks: lockedTracks,
        by: clamped
      )
      if abs(applied) < Self.tiniest {
        self = beforeCut
        return 0
      }
      if abs(applied - clamped) > 0.005 {
        // Upper layers hit a bound (e.g. sticker/text ceiling): rebuild main pieces to match the exact clamped `applied` delta
        self = beforeCut
        clamped = Self.round(applied)
        guard abs(clamped) >= Self.tiniest else { return 0 }
        for g in groupEntries {
          let ns = g.start + clamped, ne = g.end + clamped
          for o in others where ne > o.start + 0.002 && ns < o.end - 0.002 { return 0 }
        }
        rebuildPieces(shiftBy: clamped)
        let retry = shiftSelection(
          tracks: members.tracks,
          texts: members.texts,
          overlays: members.stickers,
          clipOverlays: members.clipOverlays,
          lockedTracks: lockedTracks,
          by: clamped
        )
        if abs(retry - clamped) > 0.005 {
          self = beforeCut
          return 0
        }
      }
    }

    // Tokens stayed intact on every moved piece & upper layer — refresh fingerprints directly from live tokens!
    compound = refreshCompound(compound)
    return clamped
  }

  /// Duplicates all constituent layers of `compound` immediately after its span and returns the new `CompoundClip`.
  /// Preserves internal gaps between non-contiguous main pieces and shifts upper layers by the exact main-piece offset.
  @discardableResult
  public mutating func duplicateCompound(_ compound: CompoundClip, gapClip: String? = nil) -> CompoundClip? {
    let members = resolveCompound(compound)
    guard !members.isEmpty else { return nil }
    let oldStarts = starts
    var shift = max(Self.shortest, members.duration)

    // Snapshot member tokens and pre-ripple timestamps before inserting main pieces so:
    // 1. Original compound members starting at/past origLastEnd aren't shifted by soundsFollow (preventing double-shift)
    // 2. Duplicating multiple tracks/overlays (which insert at i+1 or re-seat) always locates items by stable ItemToken.id
    let origOverlays: [(token: UUID, from: Double)] = members.clipOverlays.sorted()
      .compactMap { clipOverlays.indices.contains($0) ? (clipOverlays[$0].token.id, clipOverlays[$0].from) : nil }
    let origTexts: [(token: UUID, from: Double, len: Double)] = members.texts.sorted()
      .compactMap { texts.indices.contains($0) ? (texts[$0].token.id, texts[$0].from, texts[$0].length) : nil }
    let origTracks: [(token: UUID, from: Double, len: Double)] = members.tracks.sorted()
      .compactMap { tracks.indices.contains($0) ? (tracks[$0].token.id, tracks[$0].from, tracks[$0].length) : nil }
    let origStickers: [(token: UUID, from: Double, len: Double)] = members.stickers.sorted()
      .compactMap { overlays.indices.contains($0) ? (overlays[$0].token.id, overlays[$0].from, overlays[$0].length) : nil }

    var newPieces = Set<Int>()
    if let firstPiece = members.pieces.min(), let lastPiece = members.pieces.max(),
       oldStarts.indices.contains(firstPiece), oldStarts.indices.contains(lastPiece) {
      let origFirstStart = oldStarts[firstPiece]
      let origLastEnd = oldStarts[lastPiece] + pieces[lastPiece].length
      let sorted = members.pieces.sorted()
      let insertIndex = lastPiece + 1
      var copies: [Piece] = []
      var prevEnd = origFirstStart
      for idx in sorted {
        let gap = Self.round(oldStarts[idx] - prevEnd)
        if gap >= Self.tiniest, let gapClip {
          copies.append(Self.gapPiece(clip: gapClip, length: gap))
        }
        var copy = pieces[idx]
        copy.token = ItemToken()
        copy.transition = nil
        copy.transitionOrigin = nil
        if copy.ownEffect != nil {
          if drawnEffects.count + copies.filter({ $0.ownEffect != nil }).count < CreatorEffects.limit {
            copy.ownEffect?.id = UUID().uuidString
          } else {
            copy.ownEffect = nil
          }
        }
        copies.append(copy)
        prevEnd = oldStarts[idx] + pieces[idx].length
      }
      let oldPieces = pieces
      pieces.insert(contentsOf: copies, at: insertIndex)
      let insertedTokens = Set(copies.filter { !$0.isGap }.map(\.token.id))
      newPieces = Set(pieces.indices.filter { insertedTokens.contains(pieces[$0].token.id) })
      let insertedLen = copies.reduce(0.0) { $0 + $1.length }
      // Shift downstream non-compound linked layers past origLastEnd right by insertedLen so downstream clips stay synced
      soundsFollow(oldPieces, map: { t in
        t >= origLastEnd - 0.001 ? Self.round(t + insertedLen) : t
      })
      // Keep original compound members pinned at their pre-ripple timestamps (preventing double-shift if one started >= origLastEnd)
      for entry in origOverlays {
        if let idx = clipOverlays.firstIndex(where: { $0.token.id == entry.token }) {
          clipOverlays[idx].from = entry.from
        }
      }
      for entry in origTexts {
        if let idx = texts.firstIndex(where: { $0.token.id == entry.token }) {
          texts[idx].from = entry.from
          texts[idx].to = Self.round(entry.from + entry.len)
        }
      }
      for entry in origTracks {
        if let idx = tracks.firstIndex(where: { $0.token.id == entry.token }) {
          tracks[idx].from = entry.from
          tracks[idx].to = Self.round(entry.from + entry.len)
        }
      }
      for entry in origStickers {
        if let idx = overlays.firstIndex(where: { $0.token.id == entry.token }) {
          overlays[idx].from = entry.from
          overlays[idx].to = Self.round(entry.from + entry.len)
        }
      }
      if let firstNew = newPieces.min(), starts.indices.contains(firstNew) {
        shift = max(Self.shortest, starts[firstNew] - origFirstStart)
      }
    }

    var newOverlayTokens = Set<UUID>()
    for entry in origOverlays {
      guard let src = clipOverlays.firstIndex(where: { $0.token.id == entry.token }),
            let dup = duplicateClipOverlay(src) else { continue }
      let fresh = ItemToken()
      clipOverlays[dup].token = fresh
      let target = Self.round(entry.from + shift)
      _ = moveClipOverlay(dup, to: target)
      newOverlayTokens.insert(fresh.id)
    }

    var newTextTokens = Set<UUID>()
    for entry in origTexts {
      guard let src = texts.firstIndex(where: { $0.token.id == entry.token }),
            let dup = duplicateText(src) else { continue }
      let fresh = ItemToken()
      texts[dup].token = fresh
      let target = Self.round(entry.from + shift)
      moveText(dup, to: target)
      newTextTokens.insert(fresh.id)
    }

    var newTrackTokens = Set<UUID>()
    for entry in origTracks {
      guard let src = tracks.firstIndex(where: { $0.token.id == entry.token }),
            let dup = duplicateTrack(src) else { continue }
      let fresh = ItemToken()
      tracks[dup].token = fresh
      let target = Self.round(entry.from + shift)
      moveTrack(dup, to: target)
      newTrackTokens.insert(fresh.id)
    }

    var newStickerTokens = Set<UUID>()
    for entry in origStickers {
      guard let src = overlays.firstIndex(where: { $0.token.id == entry.token }),
            let dup = duplicateOverlay(src) else { continue }
      let fresh = ItemToken()
      overlays[dup].token = fresh
      let target = Self.round(entry.from + shift)
      moveOverlay(dup, to: target)
      newStickerTokens.insert(fresh.id)
    }

    _ = ensureUniqueTokens()
    let newOverlays = Set(clipOverlays.indices.filter { newOverlayTokens.contains(clipOverlays[$0].token.id) })
    let newTexts = Set(texts.indices.filter { newTextTokens.contains(texts[$0].token.id) })
    let newTracks = Set(tracks.indices.filter { newTrackTokens.contains(tracks[$0].token.id) })
    let newStickers = Set(overlays.indices.filter { newStickerTokens.contains(overlays[$0].token.id) })
    return createCompound(
      name: "\(compound.name) Copy",
      pieces: newPieces,
      clipOverlays: newOverlays,
      texts: newTexts,
      tracks: newTracks,
      stickers: newStickers
    )
  }

  /// Deletes all constituent layers of `compound` in one atomic operation (leaving gaps on the Main Track when `leavingGapClip != nil`).
  @discardableResult
  public mutating func deleteCompound(_ compound: CompoundClip, leavingGapClip: String? = nil) -> Bool {
    let members = resolveCompound(compound)
    guard !members.isEmpty else { return false }
    var any = false
    for j in members.stickers.sorted(by: >) where overlays.indices.contains(j) {
      if deleteOverlay(j) { any = true }
    }
    for j in members.tracks.sorted(by: >) where tracks.indices.contains(j) {
      if deleteTrack(j) { any = true }
    }
    for j in members.texts.sorted(by: >) where texts.indices.contains(j) {
      if deleteText(j) { any = true }
    }
    for j in members.clipOverlays.sorted(by: >) where clipOverlays.indices.contains(j) {
      if deleteClipOverlay(j) { any = true }
    }
    for i in members.pieces.sorted(by: >) where pieces.indices.contains(i) {
      if let gapClip = leavingGapClip {
        if deleteLeavingGap(i, gapClip: gapClip) { any = true }
      } else {
        if delete(i) { any = true }
      }
    }
    if any { settleLayers() }
    return any
  }
}

extension TimelineCut.Piece {
  /// True when this piece represents an empty Main Track gap created while Main Track Magnet is OFF.
  public var isGap: Bool { photo && clip.hasPrefix(TimelineCut.gapClipPrefix) }
}
