// A clip, a photo, an overlay, a text or a sticker trimmed or split down to a single frame of the edit (a white
// flash of one or two frames at a cut). Each is counted as the saved video counts it: frame k shows timeline second
// k / fps, and a piece over [start, end) shows in every frame whose time falls inside it. Checked at 24, 30 and 60
// frames a second, and through a saved video.
import Testing
import Foundation
import CoreGraphics
import AVFoundation
@testable import VideoAgentCore

@Suite struct OneFrameTrimTests {
  /// How many frames of the saved video show [from, to) at `fps` (as the renderer times them: k / fps).
  static func frames(_ from: Double, _ to: Double, fps: Int) -> Int {
    (0...Int((to * Double(fps)).rounded(.up)) + 1).filter { k in let t = Double(k) / Double(fps); return t >= from - 1e-9 && t < to - 1e-9 }.count
  }

  static func cut(fps: Int) -> TimelineCut {
    TimelineCut(edit: ["format": ["width": 1080, "height": 1920, "fps": fps],
                       "pieces": [["clip": "A", "in": 0.0, "out": 4.0], ["clip": "B", "in": 0.0, "out": 4.0]]],
                photos: ["W"], sourceLength: ["A": 10, "B": 10])
  }

  /// A white card on an overlay, from 1.37 s (off a frame's edge), trimmed from its end and from its start down to one
  /// frame, and to two: exactly that many frames show; nothing else on the timeline moves.
  @Test(arguments: [24, 30, 60]) func aWhiteCardOverlayTrimsToOneFrame(fps: Int) throws {
    var c = Self.cut(fps: fps)
    let made = c.addClipOverlay("W", length: 2, photo: true, at: 1.37)
    let j = try #require(made)
    let pieces = c.pieces
    c.trimClipOverlayEnd(j, to: c.clipOverlays[j].from + 0.001)
    var o = c.clipOverlays[j]
    #expect(Self.frames(o.from, o.to, fps: fps) == 1, "\(fps) fps, its end trimmed in: \(o.from)–\(o.to)")
    c.trimClipOverlayEnd(j, to: o.from + 2.0 / Double(fps))
    o = c.clipOverlays[j]
    #expect(Self.frames(o.from, o.to, fps: fps) == 2, "\(fps) fps, two frames: \(o.from)–\(o.to)")
    c.trimClipOverlayEnd(j, to: o.from + 1)
    c.trimClipOverlayStart(j, to: c.clipOverlays[j].to - 0.001)
    o = c.clipOverlays[j]
    #expect(Self.frames(o.from, o.to, fps: fps) == 1, "\(fps) fps, its start trimmed in: \(o.from)–\(o.to)")
    #expect(c.pieces == pieces, "the clips under it as they were")
  }

  /// A main-track clip trimmed to one frame from either end, and a photo, after a clip ending off a frame's edge: one
  /// frame each.
  @Test(arguments: [24, 30, 60]) func aClipOrPhotoTrimsToOneFrame(fps: Int) {
    var c = Self.cut(fps: fps)
    c.trimEnd(0, to: 1.234)                       // (the next piece starts off a frame's edge)
    c.trimEnd(1, to: 0.001)
    #expect(Self.frames(c.starts[1], c.starts[1] + c.pieces[1].length, fps: fps) == 1, "\(fps) fps, its end: \(c.pieces[1].length)")
    c.trimEnd(1, to: 2)
    c.trimStart(1, to: 1.999)
    #expect(Self.frames(c.starts[1], c.starts[1] + c.pieces[1].length, fps: fps) == 1, "\(fps) fps, its start: \(c.pieces[1].length)")
    var p = TimelineCut(edit: ["format": ["fps": fps], "pieces": [["clip": "A", "in": 0.0, "out": 1.234], ["clip": "P", "in": 0.0, "out": 3.0]]],
                        photos: ["P"], sourceLength: ["A": 10])
    p.trimEnd(1, to: 0.001)
    #expect(Self.frames(p.starts[1], p.starts[1] + p.pieces[1].length, fps: fps) == 1, "\(fps) fps, a photo: \(p.pieces[1].length)")
  }

  /// A clip split three frames in keeps a three-frame piece (and the rest whole frames from there).
  @Test(arguments: [24, 30, 60]) func aClipSplitThreeFramesInKeepsThreeFrames(fps: Int) {
    var c = Self.cut(fps: fps)
    let r = Double(fps)
    let first = c.split(at: 4 + 3 / r)
    #expect(first)
    #expect(Self.frames(c.starts[1], c.starts[1] + c.pieces[1].length, fps: fps) == 3, "\(fps) fps: \(c.pieces[1].length)")
    let second = c.split(at: c.starts[1] + 1 / r)
    #expect(second, "one frame in")
    #expect(Self.frames(c.starts[1], c.starts[1] + c.pieces[1].length, fps: fps) == 1)
    #expect(Self.frames(c.starts[2], c.starts[2] + c.pieces[2].length, fps: fps) == 2)
  }

  /// A text and a sticker trimmed to one frame, a text split one frame in; a short text kept when the clips change.
  @Test(arguments: [24, 30, 60]) func aTextOrStickerTrimsToOneFrame(fps: Int) throws {
    var c = Self.cut(fps: fps)
    let made = c.addText(["FLASH"], size: 80, top: 800, at: 2.345, length: 2)
    let i = try #require(made)
    c.trimTextEnd(i, to: c.texts[i].from)
    #expect(Self.frames(c.texts[i].from, c.texts[i].to, fps: fps) == 1, "\(fps) fps, a text's end: \(c.texts[i].from)–\(c.texts[i].to)")
    c.trimTextEnd(i, to: c.texts[i].from + 1)
    c.trimTextStart(i, to: c.texts[i].to)
    #expect(Self.frames(c.texts[i].from, c.texts[i].to, fps: fps) == 1, "\(fps) fps, a text's start")
    c.trimTextStart(i, to: c.texts[i].to - 1)
    let split = c.splitText(i, at: c.texts[i].from + 1 / Double(fps))
    let right = try #require(split)
    #expect(Self.frames(c.texts[i].from, c.texts[i].to, fps: fps) == 1, "\(fps) fps, a text split one frame in")
    #expect(c.texts.count == 2 && c.texts[right].to > c.texts[right].from)
    // the clips change before it: it keeps its one frame
    c.trimEnd(0, to: 3.5)
    #expect(c.texts.count == 2 && Self.frames(c.texts[i].from, c.texts[i].to, fps: fps) == 1, "a one-frame text kept when the clips change, one frame")
    let sticker = c.addOverlay(image: "star", at: 1.2)
    let s = try #require(sticker)
    c.trimOverlayEnd(s, to: c.overlays[s].from)
    #expect(Self.frames(c.overlays[s].from, c.overlays[s].to, fps: fps) == 1, "\(fps) fps, a sticker")
  }
  /// The white card trimmed to one frame then dragged onto the cut, and carried along when a clip before it is trimmed:
  /// still one frame.
  @Test(arguments: [24, 30, 60]) func aOneFrameCardMovedOrCarriedStaysOneFrame(fps: Int) throws {
    var c = Self.cut(fps: fps)
    let made = c.addClipOverlay("W", length: 2, photo: true, at: 1.37)
    let j = try #require(made)
    c.trimClipOverlayEnd(j, to: 1.371)
    for to in [1.4, 1.43, 3.987, 2.511] {
      c.moveClipOverlay(j, to: to)
      let o = c.clipOverlays[j]
      #expect(Self.frames(o.from, o.to, fps: fps) == 1, "\(fps) fps, moved to \(to): \(o.from)–\(o.to)")
    }
    let added = c.addText(["FLASH"], size: 80, top: 800, at: 1.37, length: 2)
    let text = try #require(added)
    c.trimTextEnd(text, to: 1.371)
    c.moveText(text, to: 2.011)
    #expect(Self.frames(c.texts[text].from, c.texts[text].to, fps: fps) == 1, "\(fps) fps, a text moved")
    c.trimEnd(0, to: 3.271)                        // the clip before them shorter by an odd amount: both carried back
    let o = c.clipOverlays[j]
    #expect(Self.frames(o.from, o.to, fps: fps) == 1, "\(fps) fps, carried: \(o.from)–\(o.to)")
    #expect(Self.frames(c.texts[text].from, c.texts[text].to, fps: fps) == 1, "\(fps) fps, a text carried")
  }

  /// A clip at half speed trimmed to one frame, and split one frame in: one frame (its footage rounded inwards to the
  /// thousandth a saved edit keeps, never past the next frame).
  @Test(arguments: [24, 30, 60]) func aSlowedClipTrimsToOneFrame(fps: Int) {
    var c = Self.cut(fps: fps)
    c.setSpeed(0, 0.5)
    c.trimEnd(0, to: 0.001)
    #expect(Self.frames(0, c.pieces[0].length, fps: fps) == 1, "\(fps) fps at 0.5x: \(c.pieces[0].length)")
    var s = Self.cut(fps: fps)
    s.setSpeed(0, 0.5)
    let split = s.split(at: 1 / Double(fps))
    #expect(split && Self.frames(0, s.pieces[0].length, fps: fps) == 1, "\(fps) fps at 0.5x, split one frame in: \(s.pieces[0].length)")
  }

  /// An overlay ending off a frame's edge splits on its last frame (the right part shorter than a frame on the
  /// timeline, but a frame on screen).
  @Test func anOverlaySplitsOnItsLastFrame() throws {
    var c = Self.cut(fps: 30)
    let made = c.addClipOverlay("W", length: 1, photo: true, at: 1.02)
    let j = try #require(made)
    let r = c.splitClipOverlay(j, at: 1.987)
    let right = try #require(r)
    #expect(Self.frames(c.clipOverlays[right].from, c.clipOverlays[right].to, fps: 30) == 1)
  }

  /// Every short one tidied twice changes nothing (one on frames stays put, one whose
  /// footage ran out keeps the frames it has); a slowed and a reversed video overlay trimmed to one frame from either
  /// end, near its footage's end; a long text trimmed from its start to one frame keeps its end within half a frame;
  /// a sticker's keyframe stays where it was on the timeline; a caption isn't moved.
  @Test(arguments: [24, 30, 60]) func tidyingTwiceChangesNothingAndEveryKindTrimsToOneFrame(fps: Int) throws {
    var c = TimelineCut(edit: ["format": ["fps": fps], "pieces": [["clip": "A", "in": 0.0, "out": 6.0]]], photos: ["W"], sourceLength: ["A": 10, "V": 3.04])
    let s1 = c.addClipOverlay("V", length: 3, photo: false, at: 0.5)
    let slow = try #require(s1)
    c.setClipOverlaySpeed(slow, 0.5)
    c.trimClipOverlayEnd(slow, to: c.clipOverlays[slow].from + 0.001)
    #expect(Self.frames(c.clipOverlays[slow].from, c.clipOverlays[slow].to, fps: fps) == 1, "\(fps) fps, a slowed overlay")
    let n1 = c.addClipOverlay("V", length: 3, photo: false, at: 2)
    let near = try #require(n1)
    c.trimClipOverlayStart(near, to: c.clipOverlays[near].to - 0.04)      // its footage's last 0.04 s
    let once = c
    c.shortOnesOnFrames()
    #expect(c.clipOverlays == once.clipOverlays && c.texts == once.texts && c.overlays == once.overlays, "\(fps) fps: tidied again, nothing moved")
    let b1 = c.addClipOverlay("V", length: 2, photo: false, at: 3)
    let back = try #require(b1)
    c.reverseClipOverlay(back)
    c.trimClipOverlayStart(back, to: c.clipOverlays[back].to - 0.001)
    #expect(Self.frames(c.clipOverlays[back].from, c.clipOverlays[back].to, fps: fps) == 1, "\(fps) fps, a reversed overlay")
    #expect(c.clipOverlays[back].b <= 3.04 + 1e-9 && c.clipOverlays[back].a >= 0, "within its footage")
    let t1 = c.addText(["LONG"], size: 80, top: 800, at: 1.234, length: 2)
    let t = try #require(t1)
    let end = c.texts[t].to
    c.trimTextStart(t, to: end)
    #expect(Self.frames(c.texts[t].from, c.texts[t].to, fps: fps) == 1 && abs(c.texts[t].to - end) <= 0.5 / Double(fps) + 0.001, "\(fps) fps: \(c.texts[t].from)–\(c.texts[t].to), its end was \(end)")
    let st = c.addOverlay(image: "star", at: 1.37)
    let s = try #require(st)
    c.overlays[s].keyframes = [EditDocument.Keyframe(t: 0, zoom: 1)]
    c.trimOverlayEnd(s, to: 1.371)
    #expect(abs(c.overlays[s].from + (c.overlays[s].keyframes.first?.t ?? 0) - 1.37) < 1e-9, "\(fps) fps: the sticker's keyframe where it was")
    let k1 = c.addText(["hi"], size: 60, top: 1500, at: 4, length: 1)
    let k = try #require(k1)
    c.texts[k].caption = true; c.texts[k].from = 4.3721; c.texts[k].to = 4.4013
    let before = c.texts[k]
    c.shortOnesOnFrames()
    #expect(c.texts[k] == before, "a caption stays at its time")
  }
}

/// The white card one frame long through a saved video: in exactly one of its frames (at 30 and at 60 fps).
@Suite(.media) struct OneFrameRenderTests {
  @Test(.slow, arguments: [30, 60]) func aOneFrameWhiteCardShowsInExactlyOneFrameOfTheSavedVideo(fps: Int) async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("one-frame-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let clip = root.appendingPathComponent("v.mov"), white = root.appendingPathComponent("w.png")
    try await KeyframeRenderTests.writeClip(clip)
    let c = try #require(CGContext(data: nil, width: 180, height: 320, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                   bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    c.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 180, height: 320))
    try Frames.writePNG(#require(c.makeImage()), to: white)
    var cut = TimelineCut(edit: ["format": ["width": 180, "height": 320, "fps": fps], "pieces": [["clip": "v", "in": 0.0, "out": 1.0]]],
                          photos: ["w"], sourceLength: ["v": 2])
    let made = cut.addClipOverlay("w", length: 0.5, photo: true, at: 0.37)
    let j = try #require(made)
    cut.trimClipOverlayEnd(j, to: 0.371)
    let edit = cut.apply(to: ["format": ["width": 180, "height": 320, "fps": fps]])
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: edit))
    let out = root.appendingPathComponent("out.mp4")
    var o = RenderOptions(); o.audio = false
    _ = try await Renderer(doc, media: ["v": clip, "w": white]).render(to: out, options: o)
    // each frame of the saved video: white all over, or the red clip
    let asset = AVURLAsset(url: out)
    let reader = try AVAssetReader(asset: asset)
    let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    reader.add(output); reader.startReading()
    var whiteFrames: [Int] = [], k = 0
    while let s = output.copyNextSampleBuffer() {
      if let pb = CMSampleBufferGetImageBuffer(s) {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        let base = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRow(pb)
        let px = base + 160 * row + 90 * 4                  // the middle (the clip's red there)
        if px[0] > 200 && px[1] > 200 && px[2] > 200 { whiteFrames.append(k) }
        CVPixelBufferUnlockBaseAddress(pb, .readOnly)
      }
      k += 1
    }
    #expect(whiteFrames.count == 1, "\(fps) fps: white in frames \(whiteFrames) of \(k)")
  }
}
