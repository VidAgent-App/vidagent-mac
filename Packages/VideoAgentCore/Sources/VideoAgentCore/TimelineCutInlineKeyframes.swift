// Inline Keyframe Timeline Lane helpers (Mac Desktop):
// - Unified add/remove/ease by KeyframeOwner & keyframe index for diamond context menus and inline curve lanes.
// - Live vertical value reading/writing for Volume, Scale, Opacity, and Rotation directly on the timeline.
import Foundation

extension TimelineCut {
  /// Parameter channels editable directly inside the Mac Desktop expandable inline Keyframe Curve Lane.
  public enum InlineKeyframeChannel: String, CaseIterable, Identifiable, Sendable {
    case curve
    case volume
    case scale
    case posX
    case posY
    case opacity
    case rotation
    case maskFeather
    case adjustBrightness
    case effectIntensity

    public var id: String { rawValue }
    public var title: String {
      switch self {
      case .curve: "Ease Curve"
      case .volume: "Volume"
      case .scale: "Scale"
      case .posX: "Position X"
      case .posY: "Position Y"
      case .opacity: "Opacity"
      case .rotation: "Rotate"
      case .maskFeather: "Mask Feather"
      case .adjustBrightness: "Adjust"
      case .effectIntensity: "Effect"
      }
    }
    public var shortTitle: String {
      switch self {
      case .curve: "Curve"
      case .volume: "Vol"
      case .scale: "Scale"
      case .posX: "Pos X"
      case .posY: "Pos Y"
      case .opacity: "Opac"
      case .rotation: "Rot"
      case .maskFeather: "Mask"
      case .adjustBrightness: "Adjust"
      case .effectIntensity: "Effect"
      }
    }

    /// Default value range for vertical dragging on each value channel (unused for `.curve`).
    public var valueRange: ClosedRange<Double> {
      switch self {
      case .curve: 0...1
      case .volume: -60...20
      case .scale: 0.1...TimelineCut.largestZoom
      case .posX: -1080...1080
      case .posY: -1080...1080
      case .opacity: 0...1
      case .rotation: -180...180
      case .maskFeather: 0...100
      case .adjustBrightness: -50...50
      case .effectIntensity: 0...100
      }
    }

    /// Owner-aware value range (overlays and stickers allow scaling down to 0.05×; layer positions use normalized 0…1 coordinates).
    public func valueRange(for owner: KeyframeOwner) -> ClosedRange<Double> {
      switch self {
      case .scale:
        switch owner {
        case .clipOverlay, .sticker: return 0.05...TimelineCut.largestZoom
        default: return 0.1...TimelineCut.largestZoom
        }
      case .posX, .posY:
        switch owner {
        case .piece, .text: return -1080...1080
        default: return -0.5...1.5
        }
      default:
        return valueRange
      }
    }

    /// Channels supported by `owner`.
    public static func available(for owner: KeyframeOwner, isPhoto: Bool = false) -> [InlineKeyframeChannel] {
      switch owner {
      case .track:
        return [.volume]
      case .piece:
        let base: [InlineKeyframeChannel] = [.curve, .scale, .posX, .posY, .opacity, .rotation, .maskFeather, .adjustBrightness]
        return isPhoto ? base : base + [.volume]
      case .clipOverlay:
        let base: [InlineKeyframeChannel] = [.curve, .scale, .posX, .posY, .opacity, .rotation, .maskFeather, .adjustBrightness]
        return isPhoto ? base : base + [.volume]
      case .text, .sticker:
        return [.curve, .scale, .posX, .posY, .opacity, .rotation]
      case .effect:
        return [.effectIntensity]
      }
    }

    public func formatted(_ v: Double) -> String {
      switch self {
      case .curve: "\(Int((v * 100).rounded()))%"
      case .volume: v <= TimelineCut.muted + 0.5 ? "Mute" : String(format: "%+.1f dB", v)
      case .scale: "\(Int((v * 100).rounded()))%"
      case .posX, .posY:
        abs(v) <= 2.5 ? "\(Int((v * 100).rounded()))%" : "\(Int(v.rounded())) px"
      case .opacity: "\(Int((v * 100).rounded()))%"
      case .rotation: String(format: "%.0f°", v)
      case .maskFeather: "\(Int(v.rounded()))"
      case .adjustBrightness: "\(Int(v.rounded()))"
      case .effectIntensity: "\(Int(v.rounded()))"
      }
    }
  }

  /// Adds a keyframe at timeline second `t` on `owner` using that owner's canonical keyframe insertion rules.
  @discardableResult
  public mutating func addKeyframe(for owner: KeyframeOwner, at t: Double) -> Bool {
    guard t.isFinite else { return false }
    switch owner {
    case .piece(let i): return addKeyframe(i, at: t)
    case .clipOverlay(let j): return addClipOverlayKeyframe(j, at: t)
    case .effect(let j): return addEffectKeyframe(j, at: t)
    case .text, .sticker: return addLayerKeyframe(owner, at: t)
    case .track(let j): return addTrackKeyframe(j, at: t)
    }
  }

  /// Removes keyframe at exact index `k` of `owner` without timeline-tolerance ambiguity on dense/sped-up clips,
  /// preserving canonical base-value settlement when removing the last shown keyframe.
  @discardableResult
  public mutating func removeKeyframe(_ owner: KeyframeOwner, index k: Int) -> Bool {
    let shown = keyframeTimes(owner)
    guard shown.contains(where: { $0.index == k }) else { return false }
    switch owner {
    case .piece(let i):
      guard pieces.indices.contains(i), pieces[i].keyframes.indices.contains(k) else { return false }
      if pieces[i].shownKeyframes.count == 1 {
        let at = pieces[i].keyframes[k].t
        let place = pieces[i].transform(atSource: at), fade = pieces[i].opacity(atSource: at), look = pieces[i].adjust(atSource: at, under: editAdjust)
        let strength = pieces[i].filterAmount(atSource: at), shape = ShapeMasks.tidy(pieces[i].mask(atSource: at))
        let key = pieces[i].chroma(atSource: at).map(Self.tidyChroma)
        if let level = Keyframes.volumeDb(pieces[i].keyframes, at: at) {
          pieces[i].gainDb = level <= Self.muted ? Self.muted : abs(level) < 0.05 ? nil : (level * 10).rounded() / 10
        }
        pieces[i].mask = shape
        pieces[i].chroma = key
        pieces[i].transform = place
        pieces[i].opacity = fade
        pieces[i].adjust = look
        pieces[i].filterAmount = strength
        pieces[i].keyframes = []
        return true
      }
      pieces[i].keyframes = Keyframes.removing(pieces[i].keyframes, at: k)
      return true

    case .clipOverlay(let j):
      guard clipOverlays.indices.contains(j), clipOverlays[j].keyframes.indices.contains(k) else { return false }
      if clipOverlays[j].shownKeyframes.count == 1 {
        settle(j, at: clipOverlays[j].keyframes[k].t)
        return true
      }
      clipOverlays[j].keyframes = Keyframes.removing(clipOverlays[j].keyframes, at: k)
      return true

    case .effect(let j):
      guard creatorEffects.indices.contains(j), let list = creatorEffects[j].keyframes, list.indices.contains(k) else { return false }
      if effectKeyframeTimes(j).count == 1 {
        settleEffectKeyframes(j, atOwn: list[k].t)
        return true
      }
      creatorEffects[j].keyframes = Keyframes.removing(list, at: k)
      return true

    case .text, .sticker:
      let list = keyframes(owner)
      guard list.indices.contains(k) else { return false }
      if shown.count == 1 {
        settleLayer(owner, atOwn: list[k].t)
        return true
      }
      setKeyframeList(owner, Keyframes.removing(list, at: k))
      return true

    case .track(let j):
      guard tracks.indices.contains(j), tracks[j].keyframes.indices.contains(k) else { return false }
      if tracks[j].shownKeyframes.count == 1 {
        tracks[j].gainDb = Self.tidyDb(tracks[j].volumeDb(atSource: tracks[j].keyframes[k].t), whole: 0)
        tracks[j].keyframes = []
        return true
      }
      tracks[j].keyframes = Keyframes.removing(tracks[j].keyframes, at: k)
      return true
    }
  }

  /// Writes `ease` directly onto the stretch anchored at keyframe list index `stretchKeyIdx` (as returned by `keyframeStretch`).
  /// Effects and audio tracks do not support ease curves and return `false`.
  @discardableResult
  public mutating func setKeyframeEaseAtStretchStart(_ owner: KeyframeOwner, stretchStartIndex stretchKeyIdx: Int, ease: EditDocument.KeyframeEase?) -> Bool {
    switch owner {
    case .effect, .track: return false
    default: break
    }
    var list = keyframes(owner)
    guard list.indices.contains(stretchKeyIdx) else { return false }
    var next = ease
    if var n = next {
      n.points = n.points.map(KeyframeCurves.tidy).flatMap { $0.isEmpty ? nil : $0 }
      if n.range == [0, 1] { n.range = nil }
      next = n
    }
    guard list[stretchKeyIdx].ease != next else { return false }
    list[stretchKeyIdx].ease = next
    setKeyframeList(owner, Keyframes.tidy(list))
    return true
  }

  /// Sets the easing curve on the stretch anchored at clicked keyframe `k` (or the preceding stretch if `k` is the last shown keyframe).
  /// Effects and audio tracks do not support ease curves and return `false`.
  @discardableResult
  public mutating func setKeyframeStretchEase(_ owner: KeyframeOwner, keyframeIndex k: Int, ease: EditDocument.KeyframeEase?) -> Bool {
    switch owner {
    case .effect, .track: return false
    default: break
    }
    let shown = keyframeTimes(owner).sorted { $0.time < $1.time }
    guard shown.count >= 2, let pos = shown.firstIndex(where: { $0.index == k }) else { return false }
    let stretchPos = pos < shown.count - 1 ? pos : pos - 1
    let stretchKeyIdx = min(shown[stretchPos].index, shown[stretchPos + 1].index)
    return setKeyframeEaseAtStretchStart(owner, stretchStartIndex: stretchKeyIdx, ease: ease)
  }

  /// Reads the effective display value of keyframe `k` on `owner` for a value `channel` (nil for `.curve` or invalid index).
  public func inlineKeyframeValue(_ owner: KeyframeOwner, index k: Int, channel: InlineKeyframeChannel) -> Double? {
    let list = keyframes(owner)
    guard list.indices.contains(k), channel != .curve else { return nil }
    let kf = list[k]
    switch (owner, channel) {
    case (.track(let j), .volume):
      guard tracks.indices.contains(j) else { return nil }
      return kf.volume ?? tracks[j].gainDb
    case (.piece(let i), .volume):
      guard pieces.indices.contains(i), !pieces[i].photo else { return nil }
      return kf.volume ?? pieces[i].gainDb ?? 0
    case (.piece(let i), .scale):
      guard pieces.indices.contains(i) else { return nil }
      return kf.zoom ?? pieces[i].transform?.zoom ?? 1.0
    case (.piece(let i), .posX):
      guard pieces.indices.contains(i) else { return nil }
      return kf.x ?? pieces[i].transform?.x ?? 0
    case (.piece(let i), .posY):
      guard pieces.indices.contains(i) else { return nil }
      return kf.y ?? pieces[i].transform?.y ?? 0
    case (.piece(let i), .opacity):
      guard pieces.indices.contains(i) else { return nil }
      return kf.opacity ?? pieces[i].opacity ?? 1.0
    case (.piece(let i), .rotation):
      guard pieces.indices.contains(i) else { return nil }
      return kf.rotate ?? pieces[i].transform?.rotate ?? 0.0
    case (.piece(let i), .maskFeather):
      guard pieces.indices.contains(i) else { return nil }
      return kf.mask?["feather"] ?? pieces[i].mask?.feather ?? 0
    case (.piece(let i), .adjustBrightness):
      guard pieces.indices.contains(i) else { return nil }
      let tool = Adjust.tools[0]
      return tool.slider(kf.grade?["brightness"] ?? pieces[i].adjust["brightness"])
    case (.clipOverlay(let j), .volume):
      guard clipOverlays.indices.contains(j), !clipOverlays[j].photo else { return nil }
      return kf.volume ?? clipOverlays[j].gainDb ?? 0
    case (.clipOverlay(let j), .scale):
      guard clipOverlays.indices.contains(j) else { return nil }
      return kf.zoom ?? clipOverlays[j].size
    case (.clipOverlay(let j), .posX):
      guard clipOverlays.indices.contains(j) else { return nil }
      return kf.x ?? clipOverlays[j].x
    case (.clipOverlay(let j), .posY):
      guard clipOverlays.indices.contains(j) else { return nil }
      return kf.y ?? clipOverlays[j].y
    case (.clipOverlay(let j), .opacity):
      guard clipOverlays.indices.contains(j) else { return nil }
      return kf.opacity ?? clipOverlays[j].opacity ?? 1.0
    case (.clipOverlay(let j), .rotation):
      guard clipOverlays.indices.contains(j) else { return nil }
      return kf.rotate ?? clipOverlays[j].rotate ?? 0.0
    case (.clipOverlay(let j), .maskFeather):
      guard clipOverlays.indices.contains(j) else { return nil }
      return kf.mask?["feather"] ?? clipOverlays[j].mask?.feather ?? 0
    case (.clipOverlay(let j), .adjustBrightness):
      guard clipOverlays.indices.contains(j) else { return nil }
      let tool = Adjust.tools[0]
      return tool.slider(kf.grade?["brightness"] ?? clipOverlays[j].adjust["brightness"])
    case (.text(let j), .scale):
      guard texts.indices.contains(j) else { return nil }
      return kf.zoom ?? 1.0
    case (.text(let j), .posX):
      guard texts.indices.contains(j) else { return nil }
      return kf.x ?? texts[j].x ?? 0
    case (.text(let j), .posY):
      guard texts.indices.contains(j) else { return nil }
      return kf.y ?? texts[j].top
    case (.text(let j), .opacity):
      guard texts.indices.contains(j) else { return nil }
      return kf.opacity ?? texts[j].opacity ?? 1.0
    case (.text(let j), .rotation):
      guard texts.indices.contains(j) else { return nil }
      return kf.rotate ?? texts[j].rotate ?? 0.0
    case (.sticker(let j), .scale):
      guard overlays.indices.contains(j) else { return nil }
      return kf.zoom ?? overlays[j].size
    case (.sticker(let j), .posX):
      guard overlays.indices.contains(j) else { return nil }
      return kf.x ?? overlays[j].x
    case (.sticker(let j), .posY):
      guard overlays.indices.contains(j) else { return nil }
      return kf.y ?? overlays[j].y
    case (.sticker(let j), .opacity):
      guard overlays.indices.contains(j) else { return nil }
      return kf.opacity ?? overlays[j].opacity ?? 1.0
    case (.sticker(let j), .rotation):
      guard overlays.indices.contains(j) else { return nil }
      return kf.rotate ?? overlays[j].rotate ?? 0.0
    case (.effect(let j), .effectIntensity):
      guard creatorEffects.indices.contains(j),
            let slider = VideoEffects.template(creatorEffects[j].kind)?.sliders?.first else { return nil }
      let raw = kf.effect?[slider.key] ?? creatorEffects[j].sliderValues[slider.key] ?? slider.low
      return min(100, max(0, slider.shown(raw)))
    default:
      return nil
    }
  }

  /// Writes keyframe `k`'s value directly for `channel` (used when dragging a node vertically inside the inline curve lane).
  @discardableResult
  public mutating func setInlineKeyframeValue(_ owner: KeyframeOwner, index k: Int, channel: InlineKeyframeChannel, value: Double) -> Bool {
    guard value.isFinite, channel != .curve else { return false }
    var list = keyframes(owner)
    guard list.indices.contains(k) else { return false }
    let before = list
    let r = channel.valueRange(for: owner)
    let clamped = min(r.upperBound, max(r.lowerBound, value))

    switch (owner, channel) {
    case (.track(let j), .volume):
      guard tracks.indices.contains(j) else { return false }
      let db = clamped <= -59.5 ? Self.muted : Self.tidyDb(clamped, whole: 0)
      let base = tracks[j].gainDb
      for idx in list.indices where list[idx].volume == nil { list[idx].volume = base }
      list[k].volume = db
      if db > Self.muted { tracks[j].preMute = nil }
      tracks[j].keyframes = Keyframes.tidy(list)
      return tracks[j].keyframes != before

    case (.piece(let i), .volume):
      guard pieces.indices.contains(i), !pieces[i].photo else { return false }
      let db = clamped <= -59.5 ? Self.muted : Self.tidyDb(clamped, whole: 0)
      let base = pieces[i].gainDb ?? 0
      for idx in list.indices where list[idx].volume == nil { list[idx].volume = base }
      list[k].volume = db
      pieces[i].keyframes = Keyframes.tidy(list)
      return pieces[i].keyframes != before

    case (.piece(let i), .scale):
      guard pieces.indices.contains(i) else { return false }
      let z = (min(Self.largestZoom, max(0.1, clamped)) * 100).rounded() / 100
      let base = pieces[i].transform?.zoom ?? 1.0
      for idx in list.indices where list[idx].zoom == nil { list[idx].zoom = base }
      list[k].zoom = z
      pieces[i].keyframes = Keyframes.tidy(list)
      return pieces[i].keyframes != before

    case (.piece(let i), .posX):
      guard pieces.indices.contains(i) else { return false }
      let v = clamped.rounded()
      let base = pieces[i].transform?.x ?? 0
      for idx in list.indices where list[idx].x == nil { list[idx].x = base }
      list[k].x = v
      pieces[i].keyframes = Keyframes.tidy(list)
      return pieces[i].keyframes != before

    case (.piece(let i), .posY):
      guard pieces.indices.contains(i) else { return false }
      let v = clamped.rounded()
      let base = pieces[i].transform?.y ?? 0
      for idx in list.indices where list[idx].y == nil { list[idx].y = base }
      list[k].y = v
      pieces[i].keyframes = Keyframes.tidy(list)
      return pieces[i].keyframes != before

    case (.piece(let i), .opacity):
      guard pieces.indices.contains(i) else { return false }
      let op = (min(1, max(0, clamped)) * 100).rounded() / 100
      let base = pieces[i].opacity ?? 1.0
      for idx in list.indices where list[idx].opacity == nil { list[idx].opacity = base }
      list[k].opacity = op
      pieces[i].keyframes = Keyframes.tidy(list)
      return pieces[i].keyframes != before

    case (.piece(let i), .rotation):
      guard pieces.indices.contains(i) else { return false }
      let rot = (clamped * 10).rounded() / 10
      let base = pieces[i].transform?.rotate ?? 0.0
      for idx in list.indices where list[idx].rotate == nil { list[idx].rotate = base }
      list[k].rotate = rot
      pieces[i].keyframes = Keyframes.tidy(list)
      return pieces[i].keyframes != before

    case (.piece(let i), .maskFeather):
      guard pieces.indices.contains(i) else { return false }
      let f = min(100, max(0, clamped)).rounded()
      let base = pieces[i].mask?.feather ?? 0
      for idx in list.indices where list[idx].mask?["feather"] == nil {
        var m = list[idx].mask ?? [:]; m["feather"] = base; list[idx].mask = m
      }
      var m = list[k].mask ?? [:]; m["feather"] = f; list[k].mask = m
      pieces[i].keyframes = Keyframes.tidy(list)
      return pieces[i].keyframes != before

    case (.piece(let i), .adjustBrightness):
      guard pieces.indices.contains(i) else { return false }
      let tool = Adjust.tools[0]
      let gVal = tool.grade(clamped.rounded())
      let base = pieces[i].adjust["brightness"]
      for idx in list.indices where list[idx].grade?["brightness"] == nil {
        if let base { var g = list[idx].grade ?? [:]; g["brightness"] = base; list[idx].grade = g }
      }
      var g = list[k].grade ?? [:]
      g["brightness"] = gVal
      list[k].grade = g.isEmpty ? nil : g
      pieces[i].keyframes = Keyframes.tidy(list)
      return pieces[i].keyframes != before

    case (.clipOverlay(let j), .volume):
      guard clipOverlays.indices.contains(j), !clipOverlays[j].photo else { return false }
      let db = clamped <= -59.5 ? Self.muted : Self.tidyDb(clamped, whole: 0)
      let base = clipOverlays[j].gainDb ?? 0
      for idx in list.indices where list[idx].volume == nil { list[idx].volume = base }
      list[k].volume = db
      clipOverlays[j].keyframes = Keyframes.tidy(list)
      return clipOverlays[j].keyframes != before

    case (.clipOverlay(let j), .scale):
      guard clipOverlays.indices.contains(j) else { return false }
      let z = (min(Self.largestZoom, max(0.05, clamped)) * 100).rounded() / 100
      let base = clipOverlays[j].size
      for idx in list.indices where list[idx].zoom == nil { list[idx].zoom = base }
      list[k].zoom = z
      clipOverlays[j].keyframes = Keyframes.tidy(list)
      return clipOverlays[j].keyframes != before

    case (.clipOverlay(let j), .posX):
      guard clipOverlays.indices.contains(j) else { return false }
      let v = (clamped * 1000).rounded() / 1000
      let base = clipOverlays[j].x
      for idx in list.indices where list[idx].x == nil { list[idx].x = base }
      list[k].x = v
      clipOverlays[j].keyframes = Keyframes.tidy(list)
      return clipOverlays[j].keyframes != before

    case (.clipOverlay(let j), .posY):
      guard clipOverlays.indices.contains(j) else { return false }
      let v = (clamped * 1000).rounded() / 1000
      let base = clipOverlays[j].y
      for idx in list.indices where list[idx].y == nil { list[idx].y = base }
      list[k].y = v
      clipOverlays[j].keyframes = Keyframes.tidy(list)
      return clipOverlays[j].keyframes != before

    case (.clipOverlay(let j), .opacity):
      guard clipOverlays.indices.contains(j) else { return false }
      let op = (min(1, max(0, clamped)) * 100).rounded() / 100
      let base = clipOverlays[j].opacity ?? 1.0
      for idx in list.indices where list[idx].opacity == nil { list[idx].opacity = base }
      list[k].opacity = op
      clipOverlays[j].keyframes = Keyframes.tidy(list)
      return clipOverlays[j].keyframes != before

    case (.clipOverlay(let j), .rotation):
      guard clipOverlays.indices.contains(j) else { return false }
      let rot = (clamped * 10).rounded() / 10
      let base = clipOverlays[j].rotate ?? 0.0
      for idx in list.indices where list[idx].rotate == nil { list[idx].rotate = base }
      list[k].rotate = rot
      clipOverlays[j].keyframes = Keyframes.tidy(list)
      return clipOverlays[j].keyframes != before

    case (.clipOverlay(let j), .maskFeather):
      guard clipOverlays.indices.contains(j) else { return false }
      let f = min(100, max(0, clamped)).rounded()
      let base = clipOverlays[j].mask?.feather ?? 0
      for idx in list.indices where list[idx].mask?["feather"] == nil {
        var m = list[idx].mask ?? [:]; m["feather"] = base; list[idx].mask = m
      }
      var m = list[k].mask ?? [:]; m["feather"] = f; list[k].mask = m
      clipOverlays[j].keyframes = Keyframes.tidy(list)
      return clipOverlays[j].keyframes != before

    case (.clipOverlay(let j), .adjustBrightness):
      guard clipOverlays.indices.contains(j) else { return false }
      let tool = Adjust.tools[0]
      let gVal = tool.grade(clamped.rounded())
      let base = clipOverlays[j].adjust["brightness"]
      for idx in list.indices where list[idx].grade?["brightness"] == nil {
        if let base { var g = list[idx].grade ?? [:]; g["brightness"] = base; list[idx].grade = g }
      }
      var g = list[k].grade ?? [:]
      g["brightness"] = gVal
      list[k].grade = g.isEmpty ? nil : g
      clipOverlays[j].keyframes = Keyframes.tidy(list)
      return clipOverlays[j].keyframes != before

    case (.text(let j), .scale):
      guard texts.indices.contains(j) else { return false }
      let z = (min(Self.largestZoom, max(0.1, clamped)) * 100).rounded() / 100
      for idx in list.indices where list[idx].zoom == nil { list[idx].zoom = 1.0 }
      list[k].zoom = z
      texts[j].keyframes = Keyframes.tidy(list)
      return texts[j].keyframes != before

    case (.text(let j), .posX):
      guard texts.indices.contains(j) else { return false }
      let v = clamped.rounded()
      let base = texts[j].x ?? 0
      for idx in list.indices where list[idx].x == nil { list[idx].x = base }
      list[k].x = v
      texts[j].keyframes = Keyframes.tidy(list)
      return texts[j].keyframes != before

    case (.text(let j), .posY):
      guard texts.indices.contains(j) else { return false }
      let v = clamped.rounded()
      let base = texts[j].top
      for idx in list.indices where list[idx].y == nil { list[idx].y = base }
      list[k].y = v
      texts[j].keyframes = Keyframes.tidy(list)
      return texts[j].keyframes != before

    case (.text(let j), .opacity):
      guard texts.indices.contains(j) else { return false }
      let op = (min(1, max(0, clamped)) * 100).rounded() / 100
      let base = texts[j].opacity ?? 1.0
      for idx in list.indices where list[idx].opacity == nil { list[idx].opacity = base }
      list[k].opacity = op
      texts[j].keyframes = Keyframes.tidy(list)
      return texts[j].keyframes != before

    case (.text(let j), .rotation):
      guard texts.indices.contains(j) else { return false }
      let rot = (clamped * 10).rounded() / 10
      let base = texts[j].rotate ?? 0.0
      for idx in list.indices where list[idx].rotate == nil { list[idx].rotate = base }
      list[k].rotate = rot
      texts[j].keyframes = Keyframes.tidy(list)
      return texts[j].keyframes != before

    case (.sticker(let j), .scale):
      guard overlays.indices.contains(j) else { return false }
      let z = (min(Self.largestZoom, max(0.05, clamped)) * 100).rounded() / 100
      let base = overlays[j].size
      for idx in list.indices where list[idx].zoom == nil { list[idx].zoom = base }
      list[k].zoom = z
      overlays[j].keyframes = Keyframes.tidy(list)
      return overlays[j].keyframes != before

    case (.sticker(let j), .posX):
      guard overlays.indices.contains(j) else { return false }
      let v = (clamped * 1000).rounded() / 1000
      let base = overlays[j].x
      for idx in list.indices where list[idx].x == nil { list[idx].x = base }
      list[k].x = v
      overlays[j].keyframes = Keyframes.tidy(list)
      return overlays[j].keyframes != before

    case (.sticker(let j), .posY):
      guard overlays.indices.contains(j) else { return false }
      let v = (clamped * 1000).rounded() / 1000
      let base = overlays[j].y
      for idx in list.indices where list[idx].y == nil { list[idx].y = base }
      list[k].y = v
      overlays[j].keyframes = Keyframes.tidy(list)
      return overlays[j].keyframes != before

    case (.sticker(let j), .opacity):
      guard overlays.indices.contains(j) else { return false }
      let op = (min(1, max(0, clamped)) * 100).rounded() / 100
      let base = overlays[j].opacity ?? 1.0
      for idx in list.indices where list[idx].opacity == nil { list[idx].opacity = base }
      list[k].opacity = op
      overlays[j].keyframes = Keyframes.tidy(list)
      return overlays[j].keyframes != before

    case (.sticker(let j), .rotation):
      guard overlays.indices.contains(j) else { return false }
      let rot = (clamped * 10).rounded() / 10
      let base = overlays[j].rotate ?? 0.0
      for idx in list.indices where list[idx].rotate == nil { list[idx].rotate = base }
      list[k].rotate = rot
      overlays[j].keyframes = Keyframes.tidy(list)
      return overlays[j].keyframes != before

    case (.effect(let j), .effectIntensity):
      guard creatorEffects.indices.contains(j),
            let slider = VideoEffects.template(creatorEffects[j].kind)?.sliders?.first else { return false }
      let mapped = slider.value(min(100, max(0, clamped)))
      let base = creatorEffects[j].sliderValues[slider.key] ?? slider.low
      for idx in list.indices where list[idx].effect?[slider.key] == nil {
        var ef = list[idx].effect ?? [:]; ef[slider.key] = base; list[idx].effect = ef
      }
      var ef = list[k].effect ?? [:]; ef[slider.key] = (mapped * 1000).rounded() / 1000; list[k].effect = ef
      creatorEffects[j].keyframes = Keyframes.tidy(list)
      return creatorEffects[j].keyframes != before

    default:
      return false
    }
  }
}
