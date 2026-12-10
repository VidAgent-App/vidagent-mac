import Foundation
import Testing
@testable import VideoAgentCore

@Test func inlineKeyframeUnifiedAddRemoveEaseAndValueEditingAcrossOwners() {
  var cut = TimelineCut.firstCut([
    (clip: "a", length: 8.0, photo: false),
    (clip: "p", length: 4.0, photo: true),
  ], photoLength: 4.0)
  _ = cut.addTrack(clip: "music", from: 0, length: 6.0)
  _ = cut.addText(["Hello"], size: 70, top: 300, at: 1.0, length: 4.0)
  _ = cut.addClipOverlay("ov", length: 5.0, photo: false, at: 0.5)
  _ = cut.addOverlay(image: "sticker.png", at: 1.0, length: 4.0)

  // 1. Main video piece: add, scale/opacity/rotation/volume value writes, stretch ease, and exact index removal
  let pAdd1 = cut.addKeyframe(for: .piece(0), at: 1.0)
  let pAdd2 = cut.addKeyframe(for: .piece(0), at: 4.0)
  #expect(pAdd1 && pAdd2)
  #expect(cut.keyframeTimes(.piece(0)).count == 2)

  let setScale = cut.setInlineKeyframeValue(.piece(0), index: 1, channel: .scale, value: 1.85)
  #expect(setScale)
  #expect(abs((cut.inlineKeyframeValue(.piece(0), index: 1, channel: .scale) ?? 0) - 1.85) < 0.01)

  let setOpacity = cut.setInlineKeyframeValue(.piece(0), index: 1, channel: .opacity, value: 0.45)
  #expect(setOpacity)
  #expect(abs((cut.inlineKeyframeValue(.piece(0), index: 1, channel: .opacity) ?? 0) - 0.45) < 0.01)

  let setRot = cut.setInlineKeyframeValue(.piece(0), index: 1, channel: .rotation, value: -30)
  #expect(setRot)
  #expect(abs((cut.inlineKeyframeValue(.piece(0), index: 1, channel: .rotation) ?? 0) - (-30)) < 0.2)

  let setVol = cut.setInlineKeyframeValue(.piece(0), index: 0, channel: .volume, value: -12.0)
  #expect(setVol)
  #expect(abs((cut.inlineKeyframeValue(.piece(0), index: 0, channel: .volume) ?? 0) - (-12.0)) < 0.2)

  let setEase = cut.setKeyframeStretchEase(.piece(0), keyframeIndex: 1, ease: EditDocument.KeyframeEase(kind: "easeOut"))
  #expect(setEase)
  #expect(cut.keyframes(.piece(0))[0].ease?.kind == "easeOut")

  // Photo piece rejects volume channel & inline volume edits
  #expect(!TimelineCut.InlineKeyframeChannel.available(for: .piece(1), isPhoto: true).contains(.volume))
  let photoAdd = cut.addKeyframe(for: .piece(1), at: 9.0)
  #expect(photoAdd)
  #expect(cut.inlineKeyframeValue(.piece(1), index: 0, channel: .volume) == nil)
  let photoVol = cut.setInlineKeyframeValue(.piece(1), index: 0, channel: .volume, value: -6)
  #expect(!photoVol)

  // 2. Audio track: volume channel + muted recovery clears preMute + rejects ease curves
  #expect(TimelineCut.InlineKeyframeChannel.available(for: .track(0)) == [.volume])
  let tAdd1 = cut.addKeyframe(for: .track(0), at: 1.0)
  let tAdd2 = cut.addKeyframe(for: .track(0), at: 3.0)
  #expect(tAdd1 && tAdd2)
  cut.setTrackMuted(0, true)
  #expect(cut.tracks[0].preMute != nil)
  #expect((cut.inlineKeyframeValue(.track(0), index: 1, channel: .volume) ?? 0) <= TimelineCut.muted)
  // Raising muted keyframe above -35.5 dB recovers sound and clears preMute
  let tRaise = cut.setInlineKeyframeValue(.track(0), index: 1, channel: .volume, value: -8.0)
  #expect(tRaise)
  #expect(abs((cut.inlineKeyframeValue(.track(0), index: 1, channel: .volume) ?? 0) - (-8.0)) < 0.2)
  #expect(cut.tracks[0].preMute == nil)
  let tEase = cut.setKeyframeStretchEase(.track(0), keyframeIndex: 0, ease: EditDocument.KeyframeEase(kind: "ease"))
  #expect(!tEase)

  // 3. Clip overlay & sticker: scale range aligned with Inspector (0.05×...50×) + overlay volume & position channels
  #expect(TimelineCut.InlineKeyframeChannel.scale.valueRange(for: .clipOverlay(0)) == 0.05...TimelineCut.largestZoom)
  #expect(TimelineCut.InlineKeyframeChannel.scale.valueRange(for: .sticker(0)) == 0.05...TimelineCut.largestZoom)
  #expect(TimelineCut.InlineKeyframeChannel.volume.valueRange == -60...20)
  #expect(TimelineCut.InlineKeyframeChannel.available(for: .clipOverlay(0), isPhoto: false).contains(.volume))
  #expect(TimelineCut.InlineKeyframeChannel.available(for: .piece(0), isPhoto: false).contains(.posX))
  let ovAdd = cut.addKeyframe(for: .clipOverlay(0), at: 1.0)
  let ovScale = cut.setInlineKeyframeValue(.clipOverlay(0), index: 0, channel: .scale, value: 0.06)
  #expect(ovAdd && ovScale)
  #expect(abs((cut.inlineKeyframeValue(.clipOverlay(0), index: 0, channel: .scale) ?? 0) - 0.06) < 0.005)
  let stAdd = cut.addKeyframe(for: .sticker(0), at: 1.5)
  let stScale = cut.setInlineKeyframeValue(.sticker(0), index: 0, channel: .scale, value: 0.07)
  #expect(stAdd && stScale)
  #expect(abs((cut.inlineKeyframeValue(.sticker(0), index: 0, channel: .scale) ?? 0) - 0.07) < 0.005)

  // 4. Text layer: opacity + exact removal settles base value on last keyframe
  let txAdd = cut.addKeyframe(for: .text(0), at: 2.0)
  let txOp = cut.setInlineKeyframeValue(.text(0), index: 0, channel: .opacity, value: 0.35)
  let txRem = cut.removeKeyframe(.text(0), index: 0)
  #expect(txAdd && txOp && txRem)
  #expect(cut.texts[0].keyframes.isEmpty)
  #expect(abs((cut.texts[0].opacity ?? 1.0) - 0.35) < 0.02)

  // 5. Effect owner exposes intensity inline channel and rejects stretch ease
  #expect(TimelineCut.InlineKeyframeChannel.available(for: .effect(0)) == [.effectIntensity])
  let fxEase = cut.setKeyframeStretchEase(.effect(0), keyframeIndex: 0, ease: EditDocument.KeyframeEase(kind: "easeIn"))
  #expect(!fxEase)

  // 6. Reversed clip with 3 keyframes: direct stretch-start ease updates the exact stretch without touching adjacent stretches
  let revAdd3 = cut.addKeyframe(for: .piece(0), at: 6.0)
  let revOk = cut.reverse(0)
  let revStretch = cut.keyframeStretch(.piece(0), at: 3.0)
  #expect(revAdd3 && revOk && revStretch == 1)
  let revEase = cut.setKeyframeEaseAtStretchStart(.piece(0), stretchStartIndex: 1, ease: EditDocument.KeyframeEase(kind: "flow1"))
  #expect(revEase)
  #expect(cut.keyframes(.piece(0))[1].ease?.kind == "flow1")
  #expect(cut.keyframes(.piece(0))[0].ease?.kind == "easeOut")

  // 7. Direct index removal on a high-speed clip removes the exact requested index even when timeline spacing < onKeyframe
  var fast = TimelineCut.firstCut([(clip: "f", length: 10.0, photo: false)], photoLength: 3.0)
  let fAdd1 = fast.addKeyframe(for: .piece(0), at: 1.0)
  let fAdd2 = fast.addKeyframe(for: .piece(0), at: 1.08)
  let fSc1 = fast.setInlineKeyframeValue(.piece(0), index: 0, channel: .scale, value: 1.2)
  let fSc2 = fast.setInlineKeyframeValue(.piece(0), index: 1, channel: .scale, value: 2.4)
  #expect(fAdd1 && fAdd2 && fSc1 && fSc2)
  fast.setSpeed(0, 10.0)
  #expect(fast.keyframes(.piece(0)).count == 2)
  let fRem = fast.removeKeyframe(.piece(0), index: 0)
  #expect(fRem)
  #expect(fast.keyframes(.piece(0)).count == 1)
  #expect(abs((fast.inlineKeyframeValue(.piece(0), index: 0, channel: .scale) ?? 0) - 2.4) < 0.01)
}
