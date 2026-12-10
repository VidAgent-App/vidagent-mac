import Testing
import Foundation
import AVFoundation
import CoreImage
@testable import VideoAgentCore

@Suite(.serialized, .media) struct ClipBackgroundTests {
  @Test func decodesSourceLooksWithoutChangingOlderDocuments() throws {
    let old = try document(#"{"pieces":[{"clip":"a","in":0,"out":1}]}"#)
    #expect(old.clipBackgrounds.isEmpty)
    let looks: [String: EditDocument.ClipBackground] = [
      "color": .init(background: "#f0f0f0"), "blur": .init(background: "blur"),
      "gradient": .init(background: "gradient:#112233,#445566@90"),
      "pattern": .init(background: "paper", pattern: "grid", patternColor: "#123456"),
      "photo": .init(image: "photo-id"), "original": .init(off: true)
    ]
    var edit = old; edit.clipBackgrounds = looks
    #expect(try JSONDecoder().decode(EditDocument.self, from: JSONEncoder().encode(edit)).clipBackgrounds == looks)
  }

  @Test func selectedPhotoFollowsSourceThroughTrimReorderAndRepeatedUses() async throws {
    let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
    let photo = root.appendingPathComponent("source.png"); try writePhoto(photo)
    let doc = try document(##"{"format":{"width":160,"height":90,"fps":20},"pieces":[{"clip":"unselected","in":0,"out":0.5},{"clip":"selected","in":3,"out":3.5},{"clip":"selected","in":1,"out":1.5}],"clipBackgrounds":{"selected":{"background":"#00ff00"}}}"##)
    let r = Renderer(doc, media: ["selected": photo, "unselected": photo])
    var masks = 0
    r.clipBackgroundMask = { image in masks += 1; return self.halfMask(image) }
    let untouched = try await r.frame(at: 0.2, scale: 1)
    #expect(pixel(untouched, x: 140)[0] > 220)
    for time in [0.7, 1.2] {
      let image = try await r.frame(at: time, scale: 1)
      #expect(pixel(image, x: 20)[0] > 220)
      #expect(pixel(image, x: 140)[1] > 220 && pixel(image, x: 140)[0] < 30)
    }
    #expect(masks == 1, "Repeated uses of a photo reuse its source mask")
    var reordered = doc; reordered.pieces.swapAt(0, 2)
    let moved = Renderer(reordered, media: ["selected": photo, "unselected": photo]); moved.clipBackgroundMask = halfMask
    #expect(pixel(try await moved.frame(at: 0.2, scale: 1), x: 140)[1] > 220)
    #expect(pixel(try await moved.frame(at: 1.2, scale: 1), x: 140)[0] > 220)
  }

  @Test func selectedVideoIsSegmentedBeforeCropInPreviewAndExport() async throws {
    let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
    let photo = root.appendingPathComponent("source.png"), movie = root.appendingPathComponent("source.mov")
    try writePhoto(photo, width: 320, height: 180)
    let source = try document(#"{"format":{"width":320,"height":180,"fps":20},"pieces":[{"clip":"photo","in":0,"out":1}]}"#)
    var options = RenderOptions(); options.audio = false
    _ = try await Renderer(source, media: ["photo": photo]).render(to: movie, options: options)
    let doc = try document(##"{"format":{"width":160,"height":90,"fps":20},"pieces":[{"clip":"a","in":0,"out":1,"crop":{"x":160,"y":45,"w":160,"h":90}}],"clipBackgrounds":{"a":{"background":"#00ff00"}}}"##)
    // the crop: the right half, in the video's shape so it fills the frame (another shape sits in it with bars: Framing)
    let r = Renderer(doc, media: ["a": movie]); var sizes: [CGSize] = []
    r.clipBackgroundMask = { image in sizes.append(image.extent.size); return self.halfMask(image) }
    let preview = try await r.frame(at: 0.2, scale: 1)
    #expect(pixel(preview, x: 20)[1] > 220 && pixel(preview, x: 20)[0] < 30)
    let output = root.appendingPathComponent("result.mp4")
    _ = try await r.render(to: output, options: options)
    let encoded = try await Frames.deliveredStill(AVURLAsset(url: output), at: 0.2)
    #expect(pixel(encoded, x: 20)[1] > 200 && pixel(encoded, x: 20)[0] < 40)
    #expect(sizes.allSatisfy { $0 == CGSize(width: 320, height: 180) }, "The mask must see the full original, not a cropped decoder frame")
  }

  @Test(arguments: [false, true]) func selectedSourcesWorkAsFullAndBoxedBrollOverPhotoPieces(video: Bool) async throws {
    let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
    let photo = root.appendingPathComponent("source.png"); try writePhoto(photo)
    let doc = try document(##"{"format":{"width":160,"height":90,"fps":20},"pieces":[{"clip":"base","in":0,"out":2}],"broll":[{"clip":"selected","from":0.5,"to":1,"srcIn":0},{"clip":"selected","from":1,"to":1.5,"srcIn":0,"box":{"x":0,"y":0,"w":80,"h":90}}],"clipBackgrounds":{"selected":{"background":"#00ff00"}}}"##)
    var selected = photo
    if video {
      selected = root.appendingPathComponent("selected.mov")
      let source = try document(#"{"format":{"width":160,"height":90,"fps":20},"pieces":[{"clip":"photo","in":0,"out":1}]}"#)
      var options = RenderOptions(); options.audio = false
      _ = try await Renderer(source, media: ["photo": photo]).render(to: selected, options: options)
    }
    let r = Renderer(doc, media: ["base": photo, "selected": selected]); r.clipBackgroundMask = halfMask
    let full = try await r.frame(at: 0.7, scale: 1)
    #expect(pixel(full, x: 140)[1] > 220, "Full-frame B-roll must cover the main photo")
    let card = try await r.frame(at: 1.2, scale: 1)
    #expect(pixel(card, x: 65)[1] > 220)
    let untouched = Renderer(docWithoutBackgrounds(doc), media: ["base": photo, "selected": selected])
    #expect(pixel(card, x: 140) == pixel(try await untouched.frame(at: 1.2, scale: 1), x: 140), "The unselected main photo remains unchanged around the card")
  }

  @Test(arguments: [false, true]) func freezeAndVideoHeldTransitionsKeepSelectedBackground(video: Bool) async throws {
    let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
    let photo = root.appendingPathComponent("source.png"); try writePhoto(photo)
    var doc = try document(##"{"format":{"width":160,"height":90,"fps":20},"pieces":[{"clip":"a","in":0,"out":1},{"clip":"b","in":0,"out":1}],"freezes":[{"from":0,"to":1,"still":{"clip":"a","t":0},"cameraFrom":{"x":0,"y":0,"scale":1},"cameraTo":{"x":0,"y":0,"scale":1}}],"transitions":[{"at":1,"kind":"fade","dur":0.4}],"clipBackgrounds":{"a":{"image":"background"}}}"##)
    let background = root.appendingPathComponent("background.png"); try writePhoto(background, red: 0, blue: 1)
    var outgoing = photo
    if video {
      outgoing = root.appendingPathComponent("outgoing.mov"); doc.freezes = []
      let source = try document(#"{"format":{"width":160,"height":90,"fps":20},"pieces":[{"clip":"photo","in":0,"out":1}]}"#)
      var options = RenderOptions(); options.audio = false
      _ = try await Renderer(source, media: ["photo": photo]).render(to: outgoing, options: options)
    }
    let r = Renderer(doc, media: ["a": outgoing, "b": photo, "background": background]); r.clipBackgroundMask = halfMask
    // Begin inside the fade; this fresh renderer has not seen its outgoing selected freeze yet.
    let held = try await r.frame(at: 0.8, scale: 1)   // (the fade's start)
    #expect(pixel(held, x: 140)[2] > 220 && pixel(held, x: 140)[0] < 30)
    let middle = try await r.frame(at: 1, scale: 1)
    #expect(pixel(middle, x: 140)[2] > 70 && pixel(middle, x: 140)[0] > 70)
    #expect(pixel(try await r.frame(at: 1.5, scale: 1), x: 140)[2] < 30)
  }

  @Test func noPersonPreservesOriginalAndNativeVisionRejectsEmptyMask() async throws {
    let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
    let photo = root.appendingPathComponent("source.png"); try writePhoto(photo)
    let doc = try document(##"{"format":{"width":160,"height":90,"fps":20},"pieces":[{"clip":"a","in":0,"out":1}],"clipBackgrounds":{"a":{"background":"#00ff00"}}}"##)
    let r = Renderer(doc, media: ["a": photo]); r.clipBackgroundMask = { _ in nil }
    let result = try await r.frame(at: 0.2, scale: 1)
    let original = try await Renderer(docWithoutBackgrounds(doc), media: ["a": photo]).frame(at: 0.2, scale: 1)
    #expect(pixel(result, x: 140) == pixel(original, x: 140), "No person must preserve the original pixels")
    #expect(r.personMask(CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 160, height: 90)), confirmPerson: true) == nil)
  }

  @Test func cacheTracksOnlyActiveSelectedSourcesAndTheirBackgroundPhotos() throws {
    let doc = try document(##"{"format":{"fps":20},"pieces":[{"clip":"a","in":0,"out":1},{"clip":"b","in":0,"out":1}],"transitions":[{"at":1,"kind":"fade","dur":0.4}],"clipBackgrounds":{"a":{"image":"background"},"unused":{"image":"unused-image"}}}"##)
    let r = Renderer(doc, media: [:])
    #expect(ChunkedRender.sourceDependencies(doc, renderer: r, at: 0.2) == ["a", "background"])
    #expect(ChunkedRender.sourceDependencies(doc, renderer: r, at: 1.1) == ["a", "b", "background"])
    #expect(ChunkedRender.sourceDependencies(doc, renderer: r, at: 1.5) == ["b"])
    var changed = doc; changed.clipBackgrounds["a"] = .init(background: "blur")
    let updated = Renderer(changed, media: [:])
    for f in [4, 22] { #expect(ChunkedRender.descriptor(doc, renderer: r, frame: f, graphicsKey: "") != ChunkedRender.descriptor(changed, renderer: updated, frame: f, graphicsKey: "")) }
    #expect(ChunkedRender.descriptor(doc, renderer: r, frame: 30, graphicsKey: "") == ChunkedRender.descriptor(changed, renderer: updated, frame: 30, graphicsKey: ""))
    let media = ["a", "b", "background", "unused", "unused-image"].reduce(into: [String: URL]()) { $0[$1] = URL(fileURLWithPath: "/tmp/\($1).png") }
    #expect(Set(MediaFingerprint.referencedMedia(doc, media: media).keys) == ["a", "b", "background"])
  }

  @Test func originalOverrideSuppressesOnlySelectedLegacyRemovalWithinItsRange() throws {
    var doc = try document(##"{"format":{"width":160,"height":90,"fps":20},"pieces":[{"clip":"a","in":0,"out":1},{"clip":"b","in":0,"out":1}],"frames":[{"role":"removeBackground","from":0.2,"to":1.8,"box":{"x":0,"y":0,"w":80,"h":90},"background":"#0000ff","cutout":true}],"clipBackgrounds":{"a":{"off":true}}}"##)
    let r = Renderer(doc, media: [:]); var calls = 0
    r.clipBackgroundMask = { image in calls += 1; return self.halfMask(image) }
    let original = CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 160, height: 90))
    func rendered(_ renderer: Renderer, _ time: Double) throws -> CGImage {
      try renderer.delivered(renderer.compose(t: time, base: original, baseSize: original.extent.size, crop: nil, scale: 1))
    }
    #expect(pixel(try rendered(r, 0.5), x: 140)[0] > 220, "Restore keeps the selected original, even under a partial legacy removal")
    #expect(calls == 0)
    #expect(pixel(try rendered(r, 1.5), x: 140)[2] > 220, "Unselected sources keep their legacy treatment")
    #expect(pixel(try rendered(r, 1.9), x: 140)[0] > 220, "Legacy effect keeps its original time range")
    doc.frames[0].role = "speakerCard"
    #expect(pixel(try rendered(Renderer(doc, media: [:]), 0.5), x: 140)[2] > 220, "Ordinary speaker frames are not disabled")
  }

  @Test func replacingBackgroundPhotoInvalidatesOnlyChunksUsingThatSource() async throws {
    let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
    let photo = root.appendingPathComponent("source.png"), background = root.appendingPathComponent("background.png")
    try writePhoto(photo); try writePhoto(background, red: 0, blue: 1)
    let doc = try document(#"{"format":{"width":160,"height":90,"fps":20},"pieces":[{"clip":"a","in":0,"out":0.5},{"clip":"b","in":0,"out":0.5}],"clipBackgrounds":{"a":{"image":"background"}}}"#)
    let media = ["a": photo, "b": photo, "background": background], chunks = root.appendingPathComponent("chunks")
    let first = try await ChunkedRender.render(doc, media: media, to: root.appendingPathComponent("first.mp4"), chunkDir: chunks, workers: 1)
    #expect(first.rendered == 2)
    let identity = MediaFingerprint.key(MediaFingerprint.referencedMedia(doc, media: media))
    try writePhoto(background, red: 1, blue: 0)
    #expect(identity != MediaFingerprint.key(MediaFingerprint.referencedMedia(doc, media: media)))
    let changed = try await ChunkedRender.render(doc, media: media, to: root.appendingPathComponent("changed.mp4"), chunkDir: chunks, workers: 1)
    #expect(changed.rendered == 1 && changed.reused == 1, "Changing the off-timeline background must rebuild its source's chunk, while keeping the unselected chunk")
    var restore = doc; restore.clipBackgrounds = [:]
    let restored = try await ChunkedRender.render(restore, media: media, to: root.appendingPathComponent("restored.mp4"), chunkDir: chunks, workers: 1)
    #expect(restored.rendered == 1 && restored.reused == 1, "Restoring the original must invalidate the selected source look")
  }

  private func document(_ json: String) throws -> EditDocument { try JSONDecoder().decode(EditDocument.self, from: Data(json.utf8)) }
  private func docWithoutBackgrounds(_ document: EditDocument) -> EditDocument { var d = document; d.clipBackgrounds = [:]; return d }
  private func directory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("clip-background-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true); return url
  }
  private func halfMask(_ image: CIImage) -> CIImage? {
    let frame = image.extent
    return CIImage(color: .white).cropped(to: CGRect(x: frame.minX, y: frame.minY, width: frame.width / 2, height: frame.height))
      .composited(over: CIImage(color: .black).cropped(to: frame))
  }
  private func pixel(_ frame: CGImage, x: Int) -> [UInt8] {
    var rgba = [UInt8](repeating: 0, count: 4)
    PictureColor.context.render(CIImage(cgImage: frame), toBitmap: &rgba, rowBytes: 4,
      bounds: CGRect(x: x, y: 45, width: 1, height: 1), format: .RGBA8, colorSpace: PictureColor.delivery)
    return rgba
  }
  private func writePhoto(_ url: URL, width: Int = 160, height: Int = 90, red: CGFloat = 1, blue: CGFloat = 0) throws {
    let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(CGColor(red: red, green: 0, blue: blue, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    try Frames.writePNG(#require(context.makeImage()), to: url)
  }
}
