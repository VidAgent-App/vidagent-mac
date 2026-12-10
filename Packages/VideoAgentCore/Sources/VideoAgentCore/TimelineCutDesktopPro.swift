// Mac Desktop Pro NLE primitives in VideoAgentCore:
// 1. Copy / Paste Attributes (⇧⌘C / ⇧⌘V) between Main Clips & Overlay Clips (single or batch multi-selection).
// 2. Multi-Select Group Shift & Main-Track Group Reorder (atomic relative spacing + speech-link dedupe).
// 3. Audio Auto-Ducking: generates smooth editable volume keyframes on any audio track under
//    voiceovers/speech, spoken captions, or audible video clips, so the preview and the export match.
import Foundation

extension TimelineCut {
  // MARK: - Copy / Paste Attributes (⇧⌘C / ⇧⌘V)

  public struct AttributeGroups: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    /// Transform (position, scale, rotation, mirror, opacity), crop, and crop tilt.
    public static let transform = AttributeGroups(rawValue: 1 << 0)
    /// Color adjustments (15 sliders), HSL / Curves / Wheels maps, and filter + strength.
    public static let color = AttributeGroups(rawValue: 1 << 1)
    /// Volume gain, voice filter, and change-pitch flag.
    public static let audio = AttributeGroups(rawValue: 1 << 2)
    /// Speed rate, speed curve, velocity effect, and smooth slow-mo.
    public static let speed = AttributeGroups(rawValue: 1 << 3)
    /// Mask, chroma key, remove-BG cutout, video quality, and motion blur.
    public static let maskAndChroma = AttributeGroups(rawValue: 1 << 4)
    /// In/Out/Combo animations, overlay blend mode, and attached clip effect.
    public static let animationAndFX = AttributeGroups(rawValue: 1 << 5)

    public static let all: AttributeGroups = [.transform, .color, .audio, .speed, .maskAndChroma, .animationAndFX]
  }

  /// Transferable visual/audio/motion settings copied from a Main Clip or Overlay Clip.
  public struct ClipAttributes: Equatable, Sendable {
    public enum SourceKind: String, Equatable, Sendable { case piece, clipOverlay }
    public var sourceKind: SourceKind
    public var sourceLabel: String
    public var sourceIsPhoto: Bool

    // Transform & Crop
    public var transform: EditDocument.PieceTransform?
    public var overlayX: Double?
    public var overlayY: Double?
    public var overlaySize: Double?
    public var overlayRotate: Double?
    public var overlayFlipX: Bool?
    public var opacity: Double?
    public var crop: EditDocument.Rect?
    public var tilt: Double

    // Color & Filter
    public var adjust: [String: Double]
    public var maps: [String: [String: [Double]]]
    public var filter: String?
    public var filterAmount: Double
    public var filterBuiltin: Bool
    public var gradeRest: String?

    // Audio
    public var gainDb: Double?
    public var voiceFilter: String?
    public var changePitch: Bool

    // Speed
    public var speed: Double
    public var curve: SpeedCurve?
    public var velocity: VelocityEffect?
    public var smooth: SmoothSlowMo?

    // Mask, Chroma, Cutout, Quality, Motion Blur
    public var mask: EditDocument.ShapeMask?
    public var chroma: EditDocument.Chroma?
    public var background: EditDocument.ClipBackground?
    public var quality: EditDocument.Quality?
    public var motionBlur: EditDocument.MotionBlur?

    // Animation, Blend & Attached Effect
    public var enter: EditDocument.ClipMotion?
    public var exit: EditDocument.ClipMotion?
    public var combo: String?
    public var blend: String?
    public var ownEffect: EditDocument.CreatorEffect?
  }

  /// Captures transferable attributes from main-track piece `i`.
  public func copiedAttributes(piece i: Int, label: String? = nil) -> ClipAttributes? {
    guard pieces.indices.contains(i), !pieces[i].isGap else { return nil }
    let p = pieces[i]
    return ClipAttributes(
      sourceKind: .piece,
      sourceLabel: label ?? "Clip \(i + 1)",
      sourceIsPhoto: p.photo,
      transform: p.transform,
      overlayX: nil,
      overlayY: nil,
      overlaySize: nil,
      overlayRotate: p.transform?.rotate,
      overlayFlipX: p.transform?.mirror,
      opacity: p.opacity,
      crop: p.crop,
      tilt: p.tilt,
      adjust: p.adjust,
      maps: p.maps,
      filter: p.filter,
      filterAmount: p.filterAmount,
      filterBuiltin: p.filterBuiltin,
      gradeRest: p.gradeRest,
      gainDb: p.photo ? nil : p.gainDb,
      voiceFilter: p.photo ? nil : p.voiceFilter,
      changePitch: p.photo ? false : p.changePitch,
      speed: p.photo ? 1.0 : p.speed,
      curve: p.photo ? nil : p.curve,
      velocity: p.photo ? nil : p.velocity,
      smooth: p.photo ? nil : p.smooth,
      mask: p.mask,
      chroma: p.chroma,
      background: p.background,
      quality: p.quality,
      motionBlur: p.motionBlur,
      enter: p.enter,
      exit: p.exit,
      combo: p.combo,
      blend: nil,
      ownEffect: p.ownEffect
    )
  }

  /// Captures transferable attributes from video/photo overlay `j`.
  public func copiedAttributes(clipOverlay j: Int, label: String? = nil) -> ClipAttributes? {
    guard clipOverlays.indices.contains(j) else { return nil }
    let o = clipOverlays[j]
    var pieceTx = EditDocument.PieceTransform()
    pieceTx.mirror = o.flipX == true ? true : nil
    pieceTx.rotate = o.rotate
    return ClipAttributes(
      sourceKind: .clipOverlay,
      sourceLabel: label ?? "Overlay \(j + 1)",
      sourceIsPhoto: o.photo,
      transform: pieceTx.isEmpty ? nil : pieceTx,
      overlayX: o.x,
      overlayY: o.y,
      overlaySize: o.size,
      overlayRotate: o.rotate,
      overlayFlipX: o.flipX,
      opacity: o.opacity,
      crop: o.crop,
      tilt: o.tilt,
      adjust: o.adjust,
      maps: o.maps,
      filter: o.filter,
      filterAmount: o.filterAmount,
      filterBuiltin: o.filterBuiltin,
      gradeRest: o.gradeRest,
      gainDb: o.photo ? nil : o.gainDb,
      voiceFilter: o.photo ? nil : o.voiceFilter,
      changePitch: o.photo ? false : o.changePitch,
      speed: o.photo ? 1.0 : o.speed,
      curve: o.photo ? nil : o.curve,
      velocity: o.photo ? nil : o.velocity,
      smooth: o.photo ? nil : o.smooth,
      mask: o.mask,
      chroma: o.chroma,
      background: o.background,
      quality: o.quality,
      motionBlur: o.motionBlur,
      enter: o.enter,
      exit: o.exit,
      combo: o.combo,
      blend: o.blend,
      ownEffect: o.ownEffect
    )
  }

  /// Compares two attached clip effects ignoring their instance-specific `id`, `from`, `to`, and `object`.
  private static func sameEffectLook(_ a: EditDocument.CreatorEffect?, _ b: EditDocument.CreatorEffect?) -> Bool {
    guard let a, let b else { return a == nil && b == nil }
    return a.kind == b.kind && a.options == b.options && a.images == b.images
  }

  /// Applies selected attribute groups from `attrs` onto main-track piece `i`. Returns true iff piece `i` changed.
  @discardableResult
  public mutating func pasteAttributes(_ attrs: ClipAttributes, toPiece i: Int, groups: AttributeGroups = .all) -> Bool {
    guard pieces.indices.contains(i), !pieces[i].isGap, !groups.isEmpty else { return false }
    let before = pieces[i]
    let oldPieces = pieces
    let isPhoto = pieces[i].photo

    if groups.contains(.transform) {
      pieces[i].transform = attrs.transform
      pieces[i].opacity = attrs.opacity
      pieces[i].crop = attrs.crop
      pieces[i].ownCrop = nil
      pieces[i].tilt = attrs.tilt
    }
    if groups.contains(.color) {
      pieces[i].adjust = attrs.adjust
      pieces[i].maps = attrs.maps
      pieces[i].filter = attrs.filter
      pieces[i].filterAmount = attrs.filterAmount
      pieces[i].filterBuiltin = attrs.filterBuiltin
      pieces[i].gradeRest = attrs.gradeRest
      pieces[i].lookOrigin = nil
    }
    if groups.contains(.audio), !isPhoto, !attrs.sourceIsPhoto {
      pieces[i].gainDb = attrs.gainDb
      pieces[i].voiceFilter = attrs.voiceFilter
      pieces[i].changePitch = attrs.changePitch
      if pieces[i].keyframes.contains(where: { $0.volume != nil }) {
        for k in pieces[i].keyframes.indices { pieces[i].keyframes[k].volume = nil }
        pieces[i].keyframes = Keyframes.tidy(pieces[i].keyframes)
      }
    }
    if groups.contains(.speed), !isPhoto, !attrs.sourceIsPhoto {
      let savedSpeed = (pieces[i].speed, pieces[i].curve, pieces[i].velocity, pieces[i].smooth)
      if let v = attrs.velocity, v.known {
        pieces[i].velocity = v
        pieces[i].curve = nil
        pieces[i].speed = 1.0
      } else if let c = attrs.curve, c.knots != nil {
        pieces[i].curve = c
        pieces[i].velocity = nil
        pieces[i].speed = 1.0
      } else {
        pieces[i].curve = nil
        pieces[i].velocity = nil
        pieces[i].speed = min(Self.rates.upperBound, max(Self.rates.lowerBound, attrs.speed))
      }
      pieces[i].smooth = attrs.smooth
      if pieces[i].length < Self.shortest - 1e-9 {
        (pieces[i].speed, pieces[i].curve, pieces[i].velocity, pieces[i].smooth) = savedSpeed
      } else {
        // Clamp adjacent cut transitions to the new clip's valid transition cap
        if i > 0, var tr = pieces[i].transition {
          let cap = transitionCap(i)
          if cap < Self.shortest { pieces[i].transition = nil }
          else if tr.dur > cap { tr.dur = cap; pieces[i].transition = tr }
        }
        if i + 1 < pieces.count, var tr = pieces[i + 1].transition {
          let cap = transitionCap(i + 1)
          if cap < Self.shortest { pieces[i + 1].transition = nil }
          else if tr.dur > cap { tr.dur = cap; pieces[i + 1].transition = tr }
        }
        if abs(pieces[i].length - before.length) > 1e-6 {
          soundsFollow(oldPieces)
        }
      }
    }
    if groups.contains(.maskAndChroma) {
      pieces[i].mask = attrs.mask
      pieces[i].chroma = attrs.chroma
      pieces[i].background = attrs.background
      pieces[i].quality = isPhoto ? attrs.quality?.onAStill : attrs.quality
      pieces[i].motionBlur = attrs.motionBlur
    }
    if groups.contains(.animationAndFX) {
      pieces[i].enter = attrs.enter
      pieces[i].exit = attrs.exit
      pieces[i].combo = attrs.combo
      if !Self.sameEffectLook(pieces[i].ownEffect, attrs.ownEffect) {
        if var fx = attrs.ownEffect {
          fx.id = UUID().uuidString
          _ = setPieceOwnEffect(i, fx)
        } else {
          _ = setPieceOwnEffect(i, nil)
        }
      }
    }
    return pieces[i] != before
  }

  /// Applies selected attribute groups from `attrs` onto video/photo overlay `j`. Returns true iff overlay `j` changed.
  @discardableResult
  public mutating func pasteAttributes(_ attrs: ClipAttributes, toClipOverlay j: Int, groups: AttributeGroups = .all) -> Bool {
    guard clipOverlays.indices.contains(j), !groups.isEmpty else { return false }
    let before = clipOverlays[j]
    let isPhoto = clipOverlays[j].photo

    if groups.contains(.transform) {
      if let x = attrs.overlayX { clipOverlays[j].x = x }
      if let y = attrs.overlayY { clipOverlays[j].y = y }
      if let size = attrs.overlaySize { clipOverlays[j].size = min(Self.largestZoom, max(0.05, size)) }
      clipOverlays[j].rotate = attrs.overlayRotate ?? attrs.transform?.rotate
      clipOverlays[j].flipX = attrs.overlayFlipX ?? attrs.transform?.mirror
      clipOverlays[j].opacity = attrs.opacity
      clipOverlays[j].crop = attrs.crop
      clipOverlays[j].tilt = attrs.tilt
    }
    if groups.contains(.color) {
      clipOverlays[j].adjust = attrs.adjust
      clipOverlays[j].maps = attrs.maps
      clipOverlays[j].filter = attrs.filter
      clipOverlays[j].filterAmount = attrs.filterAmount
      clipOverlays[j].filterBuiltin = attrs.filterBuiltin
      clipOverlays[j].gradeRest = attrs.gradeRest
    }
    if groups.contains(.audio), !isPhoto, !attrs.sourceIsPhoto {
      clipOverlays[j].gainDb = attrs.gainDb
      clipOverlays[j].preMuteGainDb = nil
      clipOverlays[j].voiceFilter = attrs.voiceFilter
      clipOverlays[j].changePitch = attrs.changePitch
    }
    if groups.contains(.speed), !isPhoto, !attrs.sourceIsPhoto {
      let beforeShowing = clipOverlaysShowing(with: j)
      let savedSpeed = (clipOverlays[j].speed, clipOverlays[j].curve, clipOverlays[j].velocity, clipOverlays[j].smooth)
      if let v = attrs.velocity, v.known {
        clipOverlays[j].velocity = v
        clipOverlays[j].curve = nil
        clipOverlays[j].speed = 1.0
      } else if let c = attrs.curve, c.knots != nil {
        clipOverlays[j].curve = c
        clipOverlays[j].velocity = nil
        clipOverlays[j].speed = 1.0
      } else {
        clipOverlays[j].curve = nil
        clipOverlays[j].velocity = nil
        clipOverlays[j].speed = min(Self.overlayRates.upperBound, max(Self.overlayRates.lowerBound, attrs.speed))
      }
      clipOverlays[j].smooth = attrs.smooth
      if clipOverlays[j].length < Self.shortest - 1e-9 || !clipOverlayFits(j, was: beforeShowing) {
        (clipOverlays[j].speed, clipOverlays[j].curve, clipOverlays[j].velocity, clipOverlays[j].smooth) = savedSpeed
      }
    }
    if groups.contains(.maskAndChroma) {
      clipOverlays[j].mask = attrs.mask
      clipOverlays[j].chroma = attrs.chroma
      clipOverlays[j].background = attrs.background
      clipOverlays[j].quality = isPhoto ? attrs.quality?.onAStill : attrs.quality
      clipOverlays[j].motionBlur = attrs.motionBlur
    }
    if groups.contains(.animationAndFX) {
      clipOverlays[j].enter = attrs.enter
      clipOverlays[j].exit = attrs.exit
      clipOverlays[j].combo = attrs.combo
      if attrs.sourceKind == .clipOverlay { clipOverlays[j].blend = attrs.blend }
      if !Self.sameEffectLook(clipOverlays[j].ownEffect, attrs.ownEffect) {
        if var fx = attrs.ownEffect {
          fx.id = UUID().uuidString
          _ = setClipOverlayOwnEffect(j, fx)
        } else {
          _ = setClipOverlayOwnEffect(j, nil)
        }
      }
    }
    return clipOverlays[j] != before
  }

  /// Batch-applies attributes onto all specified main clips and overlay clips. Returns the number of items changed.
  @discardableResult
  public mutating func pasteAttributes(
    _ attrs: ClipAttributes,
    pieces pieceIndices: Set<Int>,
    clipOverlays overlayIndices: Set<Int>,
    groups: AttributeGroups = .all
  ) -> Int {
    var count = 0
    for i in pieceIndices.sorted() where pasteAttributes(attrs, toPiece: i, groups: groups) {
      count += 1
    }
    for j in overlayIndices.sorted() where pasteAttributes(attrs, toClipOverlay: j, groups: groups) {
      count += 1
    }
    return count
  }

  // MARK: - Multi-Select Group Drag & Main-Track Group Reorder

  /// Shifts a multi-selection of audio tracks, texts, stickers, and clip overlays horizontally by `delta` seconds
  /// while preserving exact relative spacing between every selected item and clamping so no item moves before `0`.
  /// Speech-linked tracks belonging to selected texts are moved once (never double-shifted), and texts linked to
  /// any track in `lockedTracks` are skipped so locked audio rows never move indirectly.
  /// Overlay concurrency is validated against the simultaneous post-shift overlay state; if any overlay would exceed
  /// the concurrent overlay limit, the entire group shift rolls back atomically and returns `0`.
  @discardableResult
  public mutating func shiftSelection(
    tracks trackIndices: Set<Int>,
    texts textIndices: Set<Int>,
    overlays stickerIndices: Set<Int>,
    clipOverlays overlayIndices: Set<Int>,
    lockedTracks: Set<Int> = [],
    by delta: Double
  ) -> Double {
    guard delta.isFinite else { return 0 }
    let validTracks = trackIndices.filter { tracks.indices.contains($0) && !lockedTracks.contains($0) }
    let validTexts = textIndices.filter { j in
      guard texts.indices.contains(j), texts[j].lasting != true else { return false }
      return !speechTracks(ofText: j).contains(where: lockedTracks.contains)
    }
    let validStickers = stickerIndices.filter(overlays.indices.contains)
    let validClipOverlays = overlayIndices.filter(clipOverlays.indices.contains)

    var minFrom = Double.infinity
    for j in validTracks { minFrom = min(minFrom, tracks[j].from) }
    for j in validTexts { minFrom = min(minFrom, texts[j].from) }
    for j in validStickers { minFrom = min(minFrom, overlays[j].from) }
    for j in validClipOverlays { minFrom = min(minFrom, clipOverlays[j].from) }
    guard minFrom.isFinite else { return 0 }

    let effective = Self.round(max(-minFrom, delta))
    guard abs(effective) >= 1e-6 else { return 0 }

    let beforeShift = self

    // Shift all selected overlays simultaneously first and validate concurrency on the final layout so adjacent
    // overlays moving together as a rigid group never falsely reject each other mid-loop.
    if !validClipOverlays.isEmpty {
      let beforeShowing = Dictionary(uniqueKeysWithValues: validClipOverlays.map { ($0, clipOverlaysShowing(with: $0)) })
      let maxEnd = max(duration, (clipOverlays.map(\.to).max() ?? 0)) + max(0, effective)
      for j in validClipOverlays {
        let target = Self.round(min(max(0, clipOverlays[j].from + effective), max(maxEnd, videoLength(without: j))))
        clipOverlays[j].from = target
        clipOverlayOnFrames(j)
      }
      if !validClipOverlays.allSatisfy({ j in beforeShowing[j].map { clipOverlayFits(j, was: $0) } ?? false }) {
        self = beforeShift
        return 0
      }
    }

    // Texts with linked speech tracks automatically shift their speech tracks inside moveText(_:to:),
    // so track those indices to avoid shifting them twice when both text & speech track are selected.
    var alreadyMovedTracks = Set<Int>()
    for j in validTexts.sorted() {
      for tj in speechTracks(ofText: j) { alreadyMovedTracks.insert(tj) }
      moveText(j, to: Self.round(max(0, texts[j].from + effective)))
    }
    for j in validTracks.sorted() where !alreadyMovedTracks.contains(j) {
      moveTrack(j, to: Self.round(max(0, tracks[j].from + effective)))
    }
    for j in validStickers.sorted() {
      moveOverlay(j, to: Self.round(max(0, overlays[j].from + effective)))
    }
    return effective
  }

  /// `shiftSelection` for a selection that includes main-track clips while Main Track Magnet is off: the picked clips
  /// slide as one block into empty space (gaps are made and used up around them; no other main clip moves) and the
  /// selected upper and audio items move by the same amount. The block stops against the nearest main clip that isn't
  /// picked, and at 0; when the upper items can't go as far, the clips go only as far as they do. What rides on a moved
  /// clip without being selected stays where it is, as with a Compound Clip. Returns how far it all moved.
  @discardableResult
  public mutating func shiftSelection(
    pieces pieceIndices: Set<Int>,
    tracks trackIndices: Set<Int>,
    texts textIndices: Set<Int>,
    overlays stickerIndices: Set<Int>,
    clipOverlays overlayIndices: Set<Int>,
    lockedTracks: Set<Int> = [],
    by delta: Double,
    gapClip: String
  ) -> Double {
    let picked: [Int] = pieceIndices.filter { pieces.indices.contains($0) && !pieces[$0].isGap }.sorted()
    guard !picked.isEmpty else {
      return shiftSelection(
        tracks: trackIndices,
        texts: textIndices,
        overlays: stickerIndices,
        clipOverlays: overlayIndices,
        lockedTracks: lockedTracks,
        by: delta
      )
    }
    guard delta.isFinite, abs(delta) >= 1e-4 else { return 0 }
    let pickedSet = Set(picked)
    let oldStarts = starts

    let groupEntries: [(piece: Piece, start: Double, end: Double)] = picked.map {
      (pieces[$0], oldStarts[$0], oldStarts[$0] + pieces[$0].length)
    }
    let others: [(piece: Piece, start: Double, end: Double)] = pieces.indices.compactMap { k in
      guard !pickedSet.contains(k), !pieces[k].isGap else { return nil }
      return (pieces[k], oldStarts[k], oldStarts[k] + pieces[k].length)
    }.sorted { $0.start < $1.start }

    // Clamp delta against 0 and the neighboring main-track clips that aren't picked
    var minDelta = -(groupEntries.first?.start ?? 0)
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
    // (the upper and audio items that can move at all, by shiftSelection's own rules: none, and the clips move alone)
    let upperTracks = trackIndices.filter { tracks.indices.contains($0) && !lockedTracks.contains($0) }
    let upperTexts = textIndices.filter { j in
      guard texts.indices.contains(j), texts[j].lasting != true else { return false }
      return !speechTracks(ofText: j).contains(where: lockedTracks.contains)
    }
    let upperStickers = stickerIndices.filter(overlays.indices.contains)
    let upperOverlays = overlayIndices.filter(clipOverlays.indices.contains)
    let hasUpperOrAudio = !upperTracks.isEmpty || !upperTexts.isEmpty || !upperStickers.isEmpty || !upperOverlays.isEmpty

    // Helper that materializes the main track with the picked clips shifted by `shiftD`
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
        tracks: trackIndices,
        texts: textIndices,
        overlays: stickerIndices,
        clipOverlays: overlayIndices,
        lockedTracks: lockedTracks,
        by: clamped
      )
      if abs(applied) < Self.tiniest {
        self = beforeCut
        return 0
      }
      if abs(applied - clamped) > 0.005 {
        // Upper layers hit a bound (an item already at 0): rebuild the main track to match the exact `applied` delta
        self = beforeCut
        clamped = Self.round(applied)
        guard abs(clamped) >= Self.tiniest else { return 0 }
        for g in groupEntries {
          let ns = g.start + clamped, ne = g.end + clamped
          for o in others where ne > o.start + 0.002 && ns < o.end - 0.002 { return 0 }
        }
        rebuildPieces(shiftBy: clamped)
        let retry = shiftSelection(
          tracks: trackIndices,
          texts: textIndices,
          overlays: stickerIndices,
          clipOverlays: overlayIndices,
          lockedTracks: lockedTracks,
          by: clamped
        )
        if abs(retry - clamped) > 0.005 {
          self = beforeCut
          return 0
        }
      }
    }
    return clamped
  }

  /// Moves a multi-selection of main-track pieces as a contiguous block (preserving their relative order)
  /// to cut slot `targetCut` (`0...pieces.count` in the pre-move timeline). Returns true if the order changed.
  @discardableResult
  public mutating func moveSelectedPieces(_ indices: Set<Int>, to targetCut: Int) -> Bool {
    let picked = indices.filter(pieces.indices.contains).sorted()
    guard !picked.isEmpty, picked.count < pieces.count else { return false }
    let clampedCut = max(0, min(pieces.count, targetCut))
    let pickedSet = Set(picked)
    let remaining = pieces.enumerated().filter { !pickedSet.contains($0.offset) }.map(\.element)
    let moved = picked.map { pieces[$0] }
    let insertAt = (0..<clampedCut).filter { !pickedSet.contains($0) }.count
    var next = remaining
    next.insert(contentsOf: moved, at: insertAt)
    guard next != pieces else { return false }
    let old = pieces
    pieces = next
    sanitizeTransitions()
    soundsFollow(old)
    return true
  }

  // MARK: - Audio Auto-Ducking

  /// Which timeline audio sources trigger music/track ducking.
  public enum DuckSpeechSource: String, CaseIterable, Codable, Sendable, Identifiable {
    case voiceTracks
    case captions
    case videoClips

    public var id: String { rawValue }
    public var title: String {
      switch self {
      case .voiceTracks: "Voiceover"
      case .captions: "Captions"
      case .videoClips: "Video Clips"
      }
    }
  }

  /// Parameters for generating smooth editable volume-keyframe ducking ramps on an audio track.
  public struct AutoDuckOptions: Equatable, Codable, Sendable {
    /// Reduction in decibels during speech (negative, e.g. -14 dB).
    public var duckDb: Double
    /// Attack & release ramp time in seconds (e.g. 0.35s).
    public var fadeSeconds: Double
    /// Pauses shorter than this between speech spans are bridged so audio doesn't pump.
    public var minGapSeconds: Double
    /// Which speech sources trigger ducking.
    public var source: DuckSpeechSource

    public init(
      duckDb: Double = -14.0,
      fadeSeconds: Double = 0.35,
      minGapSeconds: Double = 0.6,
      source: DuckSpeechSource = .voiceTracks
    ) {
      self.duckDb = min(-1.0, max(-36.0, duckDb.isFinite ? duckDb : -14.0))
      self.fadeSeconds = min(2.0, max(0.05, fadeSeconds.isFinite ? fadeSeconds : 0.35))
      self.minGapSeconds = min(3.0, max(0.0, minGapSeconds.isFinite ? minGapSeconds : 0.6))
      self.source = source
    }
  }

  /// Collects and merges timeline speech intervals `[from, to]` for auto-ducking track `excludingTrack`.
  public func speechIntervals(
    for source: DuckSpeechSource,
    excludingTrack j: Int,
    minGap: Double = 0.6,
    captionSpans: [(Double, Double)] = []
  ) -> [(from: Double, to: Double)] {
    var raw: [(Double, Double)] = []
    switch source {
    case .voiceTracks:
      for (idx, tr) in tracks.enumerated() where idx != j && tr.heard && tr.to > tr.from {
        if tr.kind == .voice || tr.kind == .speech || tr.kind == .extracted {
          raw.append((tr.from, tr.to))
        }
      }
    case .captions:
      for span in captionSpans where span.0.isFinite && span.1.isFinite && span.1 > span.0 {
        raw.append((max(0, span.0), span.1))
      }
    case .videoClips:
      if !muteClips {
        let st = starts
        for (i, p) in pieces.enumerated() where !p.photo && st.indices.contains(i) {
          let kfVols = p.keyframes.compactMap(\.volume)
          let audible = kfVols.isEmpty ? (p.gainDb ?? 0) > Self.muted : kfVols.contains { $0 > Self.muted }
          if audible && p.length > 0 {
            raw.append((st[i], st[i] + p.length))
          }
        }
      }
      for o in clipOverlays where !o.photo && o.length > 0 {
        if (o.gainDb ?? 0) > Self.muted {
          raw.append((o.from, o.to))
        }
      }
    }
    return Self.mergeIntervals(raw, minGap: max(0, minGap.isFinite ? minGap : 0.6))
  }

  /// Generates smooth, editable volume keyframes on audio track `j` so it automatically ducks underneath
  /// active speech intervals. The AVFoundation preview and the export both play `tracks[j].keyframes`, so they duck
  /// alike. Returns the number of ducked speech spans (0 if none overlap).
  @discardableResult
  public mutating func autoDuckTrack(
    _ j: Int,
    options: AutoDuckOptions = .init(),
    captionSpans: [(Double, Double)] = []
  ) -> Int {
    guard tracks.indices.contains(j) else { return 0 }
    let tr = tracks[j]
    let spanStart = tr.from
    let spanEnd = tr.to
    guard spanEnd > spanStart + 0.05 else { return 0 }

    let duckDb = min(-1.0, max(-36.0, options.duckDb.isFinite ? options.duckDb : -14.0))
    let fade = min(2.0, max(0.05, options.fadeSeconds.isFinite ? options.fadeSeconds : 0.35))
    let optGap = min(3.0, max(0.0, options.minGapSeconds.isFinite ? options.minGapSeconds : 0.6))
    let minGap = max(optGap, fade * 2.0 + 0.05)
    let allSpeech = speechIntervals(for: options.source, excludingTrack: j, minGap: minGap, captionSpans: captionSpans)

    // Intersect speech intervals with track j's visible timeline span
    var clipped: [(Double, Double)] = allSpeech.compactMap { iv in
      let a = max(spanStart, iv.from)
      let b = min(spanEnd, iv.to)
      return b - a >= 0.04 ? (a, b) : nil
    }
    guard !clipped.isEmpty else { return 0 }

    // Cap interval count so generated keyframes stay comfortably within Keyframes.most (4 points per interval max).
    let maxIntervals = max(1, (Keyframes.most - 2) / 4)
    while clipped.count > maxIntervals {
      var bestIdx = 0
      var bestGap = Double.infinity
      for idx in 0..<(clipped.count - 1) {
        let gap = clipped[idx + 1].0 - clipped[idx].1
        if gap < bestGap { bestGap = gap; bestIdx = idx }
      }
      clipped[bestIdx] = (clipped[bestIdx].0, clipped[bestIdx + 1].1)
      clipped.remove(at: bestIdx + 1)
    }

    // Use track's authored base gain (restoring preMute base gain if currently row-muted)
    let rawBase = tr.gainDb <= Self.muted ? (tr.preMute?.gainDb ?? 0.0) : tr.gainDb
    let baseDb = Self.tidyDb(rawBase <= Self.muted ? 0.0 : rawBase, whole: 0.0)
    let duckedDb = Self.tidyDb(max(Self.muted + 1.0, min(6.0, baseDb + duckDb)), whole: 0.0)

    var points: [EditDocument.Keyframe] = []
    func push(timeline t: Double, db: Double) {
      let s = tr.source(at: min(spanEnd, max(spanStart, t)))
      if let last = points.last, abs(last.t - s) < Keyframes.same {
        points[points.count - 1].volume = min(last.volume ?? db, db)
      } else {
        points.append(EditDocument.Keyframe(t: s, volume: db))
      }
    }

    for (a, b) in clipped {
      if a > spanStart + 0.02 {
        let rampInStart = max(spanStart, a - fade)
        push(timeline: rampInStart, db: baseDb)
        push(timeline: a, db: duckedDb)
      } else {
        push(timeline: spanStart, db: duckedDb)
      }

      if b < spanEnd - 0.02 {
        let rampOutEnd = min(spanEnd, b + fade)
        push(timeline: b, db: duckedDb)
        push(timeline: rampOutEnd, db: baseDb)
      } else {
        push(timeline: spanEnd, db: duckedDb)
      }
    }

    tracks[j].gainDb = baseDb
    tracks[j].preMute = nil
    tracks[j].keyframes = Keyframes.tidy(points)
    return clipped.count
  }

  /// Removes volume keyframes (including auto-ducking envelopes) from track `j`, restoring flat `gainDb`.
  @discardableResult
  public mutating func clearTrackDucking(_ j: Int) -> Bool {
    guard tracks.indices.contains(j), !tracks[j].keyframes.isEmpty else { return false }
    tracks[j].keyframes = []
    return true
  }

  /// Sorts and merges overlapping or nearby intervals within `minGap` seconds.
  static func mergeIntervals(_ raw: [(Double, Double)], minGap: Double) -> [(from: Double, to: Double)] {
    let valid = raw.filter { $0.0.isFinite && $0.1.isFinite && $0.1 > $0.0 }.sorted { $0.0 < $1.0 }
    var merged: [(from: Double, to: Double)] = []
    for (a, b) in valid {
      if let last = merged.last, a <= last.to + minGap {
        merged[merged.count - 1].to = max(last.to, b)
      } else {
        merged.append((a, b))
      }
    }
    return merged
  }

  // MARK: - Session Row Fingerprints (for persistent desktop laneRow restoration)

  private static func centis(_ t: Double) -> Int {
    guard t.isFinite else { return 0 }
    return Int((max(-1e6, min(1e6, t)) * 100).rounded())
  }

  /// Stable lightweight fingerprint for matching saved desktop `laneRow` values across project reopen.
  public static func textRowFingerprint(_ t: TextItem) -> String {
    let words = t.lines.joined(separator: " ").prefix(32)
    return "t|\(words)|\(centis(t.from))|\(centis(t.to))"
  }

  public static func trackRowFingerprint(_ t: Track) -> String {
    "a|\(t.clip)|\(centis(t.from))|\(centis(t.to))"
  }

  public static func overlayRowFingerprint(_ o: ClipOverlayItem) -> String {
    "o|\(o.clip)|\(centis(o.from))|\(centis(o.to))"
  }

  /// Sets a text item's persisted desktop row index (used when restoring `desktop-state.json`).
  public mutating func setTextLaneRow(_ i: Int, to row: Int) {
    guard texts.indices.contains(i), row >= 0 else { return }
    texts[i].laneRow.value = row
  }

  /// Sets an audio track's persisted desktop row index (used when restoring `desktop-state.json`).
  public mutating func setTrackLaneRow(_ i: Int, to row: Int) {
    guard tracks.indices.contains(i), row >= 0 else { return }
    tracks[i].laneRow.value = row
  }

  /// Sets a video/photo overlay's persisted desktop row index (used when restoring `desktop-state.json`).
  public mutating func setClipOverlayLaneRow(_ i: Int, to row: Int) {
    guard clipOverlays.indices.contains(i), row >= 0 else { return }
    clipOverlays[i].laneRow.value = row
  }

  // MARK: - Three-Point / In–Out Range Editing (I, O, ⇧⌫)

  /// Splits either a real piece or a silent gap piece at timeline time `t` on `cut` (with `cut.linkage == false`).
  private static func splitPieceOrGap(_ cut: inout TimelineCut, at t: Double, keepOuterPhotoPushIn: Bool?) {
    guard let i = cut.index(at: t) else { return }
    let s = cut.starts[i]
    let len = cut.pieces[i].length
    let e = s + len
    let minEdge = (cut.pieces[i].velocity != nil || cut.pieces[i].curve != nil) ? Self.shortest : cut.oneFrame
    guard t > s + minEdge - 1e-6, t < e - minEdge + 1e-6 else { return }
    if cut.pieces[i].isGap {
      let gp = cut.pieces[i]
      let left = Self.gapPiece(clip: gp.clip, length: t - s, token: gp.token)
      let right = Self.gapPiece(clip: gp.clip, length: e - t, token: ItemToken())
      cut.pieces.replaceSubrange(i...i, with: [left, right])
    } else {
      let pushIn = cut.pieces[i].pushIn
      if cut.split(at: t), cut.pieces[i].photo, let keepRight = keepOuterPhotoPushIn, cut.pieces.count > i + 1 {
        if keepRight {
          cut.pieces[i + 1].pushIn = pushIn
        } else {
          cut.pieces[i].pushIn = pushIn
        }
      }
    }
  }

  /// Cuts synced extracted audio tracks across `[lo, hi]` and shifts the post-`hi` segments left by `ripple`
  /// (`hi - lo` for ripple delete, `0` for lift) so extracted clip audio stays lip-synced with the remaining video.
  private static func cutSyncedAcrossRange(
    _ tracks: [Track],
    syncedKeys: Set<Int>,
    lo: Double,
    hi: Double,
    ripple: Double
  ) -> [Track] {
    guard !syncedKeys.isEmpty else { return tracks }
    var out: [Track] = []
    for (k, tr) in tracks.enumerated() {
      guard syncedKeys.contains(k) else {
        out.append(tr)
        continue
      }
      if tr.to <= lo + 0.001 {
        out.append(tr)
      } else if tr.from >= hi - 0.001 {
        var shifted = tr
        shifted.from = Self.round(max(0, tr.from - ripple))
        shifted.to = Self.round(shifted.from + tr.length)
        out.append(shifted)
      } else {
        if lo - tr.from >= Self.shortest - 1e-6 {
          var left = tr
          left.to = Self.round(lo)
          left.fadeOutMs = 0
          if !tr.keyframes.isEmpty {
            let cutSrc = tr.source(at: lo)
            left.keyframes = Keyframes.split(
              tr.keyframes,
              at: cutSrc,
              reversed: false,
              rest: EditDocument.Keyframe(t: 0, volume: tr.gainDb),
              a: tr.srcIn,
              b: tr.srcIn + tr.srcLength
            ).0
          }
          out.append(left)
        }
        if tr.to - hi >= Self.shortest - 1e-6 {
          var right = tr
          right.mark = TrackMark()
          right.token = ItemToken()
          right.srcIn = Self.roundSource(tr.source(at: hi), speed: tr.speed)
          if !tr.keyframes.isEmpty {
            right.keyframes = Keyframes.split(
              tr.keyframes,
              at: right.srcIn,
              reversed: false,
              rest: EditDocument.Keyframe(t: 0, volume: tr.gainDb),
              a: tr.srcIn,
              b: tr.srcIn + tr.srcLength
            ).1
          }
          right.from = Self.round(max(0, hi - ripple))
          right.to = Self.round(right.from + (tr.to - hi))
          right.fadeInMs = 0
          out.append(right)
        }
      }
    }
    return out
  }

  /// Extracts the timeline span `[rawIn, rawOut]` from the main track and ripples everything after `rawOut` left
  /// by the extracted length (respecting `linkage` for upper-lane items and keeping synced extracted audio in step).
  /// Returns `true` if the timeline changed.
  @discardableResult
  public mutating func rippleDeleteRange(from rawIn: Double, to rawOut: Double) -> Bool {
    guard !pieces.isEmpty, rawIn.isFinite, rawOut.isFinite else { return false }
    let lo = Self.round(max(0, min(rawIn, rawOut)))
    let hi = Self.round(min(duration, max(rawIn, rawOut)))
    guard hi - lo >= oneFrame - 1e-6 else { return false }

    let old = pieces
    let oldStarts = starts
    let oldEnd = duration
    let syncedKeys = Set(syncedTracks().keys)
    let savedLinkage = linkage

    // Full-timeline range ripple empties the main track cleanly, matching deleting the sole clip.
    if lo <= 0.001 && hi >= oldEnd - 0.001 {
      if savedLinkage {
        splitEffects(at: [0, oldEnd], dropping: (0, oldEnd))
        splitFilterBlocks(at: [0, oldEnd], dropping: (0, oldEnd))
        splitGraphicClips(at: [0, oldEnd], dropping: (0, oldEnd))
      }
      tracks = Self.cutSyncedAcrossRange(tracks, syncedKeys: syncedKeys, lo: 0, hi: oldEnd, ripple: oldEnd)
      pieces.removeAll()
      if savedLinkage {
        soundsFollow(old, map: { t in t < oldEnd + 0.0005 ? nil : Self.round(max(0, t - oldEnd)) })
      }
      settleLayers()
      return true
    }

    var work = self
    work.linkage = false

    // Remember if `lo` lands on an existing cut that carried a transition so the incoming clip after `hi` keeps it.
    let savedBoundaryTransition: (CutTransition, Int?)? = oldStarts.enumerated().first(where: { idx, s in
      idx > 0 && abs(s - lo) <= 0.002 && old[idx].transition != nil
    }).flatMap { idx, _ in old[idx].transition.map { ($0, old[idx].transitionOrigin) } }

    let hiTouchesStart = lo <= 0.002
    let loTouchesEnd = hi >= oldEnd - 0.002
    Self.splitPieceOrGap(&work, at: hi, keepOuterPhotoPushIn: hiTouchesStart ? true : nil)
    Self.splitPieceOrGap(&work, at: lo, keepOuterPhotoPushIn: loTouchesEnd ? false : nil)

    let wStarts = work.starts
    var kept: [Piece] = []
    var firstAfterIdx: Int? = nil
    for (k, p) in work.pieces.enumerated() {
      let mid = wStarts[k] + p.length * 0.5
      if mid > lo + 1e-5 && mid < hi - 1e-5 {
        continue
      }
      if mid >= hi - 1e-5 && firstAfterIdx == nil {
        firstAfterIdx = kept.count
      }
      kept.append(p)
    }
    guard kept.count < work.pieces.count else { return false }

    if let idx = firstAfterIdx, idx > 0, let saved = savedBoundaryTransition, !kept[idx - 1].isGap, !kept[idx].isGap {
      kept[idx].transition = saved.0
      kept[idx].transitionOrigin = saved.1
    }
    if !kept.isEmpty {
      kept[0].transition = nil
      kept[0].transitionOrigin = nil
    }

    if savedLinkage {
      splitEffects(at: [lo, hi], dropping: (lo, hi))
      splitFilterBlocks(at: [lo, hi], dropping: (lo, hi))
      splitGraphicClips(at: [lo, hi], dropping: (lo, hi))
    }

    let removedSpan = oldEnd - kept.reduce(0) { $0 + $1.length }
    tracks = Self.cutSyncedAcrossRange(tracks, syncedKeys: syncedKeys, lo: lo, hi: hi, ripple: max(0, removedSpan))

    pieces = kept
    if hasGaps {
      var trk: Int? = nil
      coalesceGaps(tracking: &trk)
    }
    sanitizeTransitions()

    linkage = savedLinkage
    if pieces.isEmpty {
      if savedLinkage {
        soundsFollow(old, map: { t in t < oldEnd + 0.0005 ? nil : Self.round(max(0, t - oldEnd)) })
      }
    } else {
      soundsFollow(old)
    }
    settleLayers()
    return pieces != old
  }

  /// Lifts `[rawIn, rawOut]` out of the main track while Main Track Magnet is OFF, inserting a silent black gap
  /// of identical length so all downstream clips and upper/audio layers stay pinned at their exact timestamps.
  @discardableResult
  public mutating func liftRangeLeavingGap(from rawIn: Double, to rawOut: Double, gapClip: String) -> Bool {
    guard !pieces.isEmpty, rawIn.isFinite, rawOut.isFinite else { return false }
    let lo = Self.round(max(0, min(rawIn, rawOut)))
    let hi = Self.round(min(duration, max(rawIn, rawOut)))
    guard hi - lo >= oneFrame - 1e-6 else { return false }

    // If the range reaches the end of the main track, trailing gaps collapse anyway — ripple-trim the tail with linkage off.
    if hi >= duration - 0.002 {
      if lo <= 0.002 {
        return rippleDeleteRange(from: lo, to: hi)
      }
      let saved = linkage
      linkage = false
      defer { linkage = saved }
      return rippleDeleteRange(from: lo, to: hi)
    }

    let beforePieces = pieces
    let syncedKeys = Set(syncedTracks().keys)
    var work = self
    work.linkage = false
    Self.splitPieceOrGap(&work, at: hi, keepOuterPhotoPushIn: nil)
    Self.splitPieceOrGap(&work, at: lo, keepOuterPhotoPushIn: nil)

    let wStarts = work.starts
    var next: [Piece] = []
    var insertedGapIndex: Int? = nil
    var removedReal = false
    var spanLen = 0.0
    for (k, p) in work.pieces.enumerated() {
      let mid = wStarts[k] + p.length * 0.5
      if mid > lo + 1e-5 && mid < hi - 1e-5 {
        spanLen += p.length
        if !p.isGap { removedReal = true }
        if insertedGapIndex == nil {
          insertedGapIndex = next.count
          next.append(Self.gapPiece(clip: gapClip, length: hi - lo))
        }
      } else {
        next.append(p)
      }
    }
    guard let gapIdx = insertedGapIndex, removedReal, spanLen > 0 else { return false }
    // Match exact removed footage duration so downstream timestamps never drift by a sub-millisecond.
    next[gapIdx] = Self.gapPiece(clip: gapClip, length: spanLen, token: next[gapIdx].token)

    tracks = Self.cutSyncedAcrossRange(tracks, syncedKeys: syncedKeys, lo: lo, hi: hi, ripple: 0)
    pieces = next
    var trk: Int? = nil
    coalesceGaps(tracking: &trk)
    sanitizeTransitions()
    settleLayers()
    return pieces != beforePieces
  }
}
