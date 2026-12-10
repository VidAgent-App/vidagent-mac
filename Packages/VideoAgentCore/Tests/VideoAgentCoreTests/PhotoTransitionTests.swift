import Testing
import Foundation
import AVFoundation
import CoreImage
@testable import VideoAgentCore

@Suite(.serialized, .media) struct PhotoTransitionTests {
  @Test(arguments: ["photo-photo", "photo-video", "video-photo"])
  func outgoingShotBlendsAcrossMediaKinds(pair: String) async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("photo-transition-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let red = root.appendingPathComponent("red.png"), blue = root.appendingPathComponent("blue.png")
    try writePhoto(red, red: 1, blue: 0)
    try writePhoto(blue, red: 0, blue: 1)
    let kinds = pair.split(separator: "-")
    var media = ["a": red, "b": blue]
    for (id, kind) in zip(["a", "b"], kinds) where kind == "video" {
      let movie = root.appendingPathComponent("\(id).mov")
      let still = try document(#"{"format":{"width":160,"height":90,"fps":20},"pieces":[{"clip":"photo","in":0,"out":1}]}"#)
      var options = RenderOptions(); options.audio = false
      _ = try await Renderer(still, media: ["photo": media[id]!]).render(to: movie, options: options)
      media[id] = movie
    }
    let doc = try document(#"{"format":{"width":160,"height":90,"fps":20},"pieces":[{"clip":"a","in":0,"out":1},{"clip":"b","in":0,"out":1}],"transitions":[{"at":1,"kind":"fade","dur":0.4}]}"#)
    let renderer = Renderer(doc, media: media)
    // Start directly inside the transition: a new chunk/preview has never loaded the outgoing shot.
    let middle = try pixel(await renderer.frame(at: 1, scale: 1))   // (the cut: the blend's middle)
    #expect(middle[0] > 70 && middle[2] > 70, "\(pair) midpoint must contain both outgoing red and incoming blue, got \(middle)")
    #expect(middle[0] < 230 && middle[2] < 230)
    let start = try pixel(await renderer.frame(at: 0.8, scale: 1))
    #expect(start[0] > 220 && start[2] < 30, "\(pair) must start on the outgoing frame, got \(start)")
    let end = try pixel(await renderer.frame(at: 1.5, scale: 1))
    #expect(end[0] < 30 && end[2] > 220)
  }

  @Test func anOutgoingClipsBlurBackgroundIsKeptInTheFade() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("photo-transition-ground-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let red = root.appendingPathComponent("red.png"), blue = root.appendingPathComponent("blue.png"), movie = root.appendingPathComponent("a.mov")
    try writePhoto(red, red: 1, blue: 0)
    try writePhoto(blue, red: 0, blue: 1)
    var options = RenderOptions(); options.audio = false
    _ = try await Renderer(try document(#"{"format":{"width":160,"height":90,"fps":20},"pieces":[{"clip":"p","in":0,"out":2,"pushIn":0}]}"#), media: ["p": red]).render(to: movie, options: options)
    // the clip cropped to a narrower box, so it has bars, a blurred copy of itself behind them, fading into blue
    let doc = try document(#"{"format":{"width":160,"height":90,"fps":20},"pieces":[{"clip":"a","in":0,"out":1,"crop":{"x":40,"y":0,"w":80,"h":90},"ground":{"background":"blur"}},{"clip":"b","in":0,"out":1,"pushIn":0}],"transitions":[{"at":1,"kind":"fade","dur":0.4}]}"#)
    let frame = try await Renderer(doc, media: ["a": movie, "b": blue]).frame(at: 1, scale: 1)
    var rgba = [UInt8](repeating: 0, count: 4)
    PictureColor.context.render(CIImage(cgImage: frame), toBitmap: &rgba, rowBytes: 4, bounds: CGRect(x: 8, y: 45, width: 1, height: 1), format: .RGBA8, colorSpace: PictureColor.delivery)
    #expect(rgba[0] > 60, "the bar at the fade's start is the blurred red, not black: \(rgba)")
  }

  @Test func transitionDependsOnOutgoingFreezeFileEvenAfterFreezeEnds() throws {
    let doc = try document(#"{"format":{"fps":20},"pieces":[{"clip":"hidden","in":0,"out":1},{"clip":"incoming","in":0,"out":1}],"freezes":[{"from":0,"to":1,"still":{"file":"/tmp/outgoing-photo.png"}}],"transitions":[{"at":1,"kind":"fade","dur":0.4}]}"#)
    let renderer = Renderer(doc, media: [:])
    #expect(ChunkedRender.sourceDependencies(doc, renderer: renderer, at: 1.1) == ["file:/tmp/outgoing-photo.png", "incoming"])
    #expect(ChunkedRender.sourceDependencies(doc, renderer: renderer, at: 1.5) == ["incoming"])
    var changed = doc; changed.freezes[0].pushIn = 0.3
    let updated = Renderer(changed, media: [:])
    #expect(ChunkedRender.descriptor(doc, renderer: renderer, frame: 22, graphicsKey: "") !=
            ChunkedRender.descriptor(changed, renderer: updated, frame: 22, graphicsKey: ""),
            "Changing the outgoing photo framing must invalidate frames that still blend it")
    #expect(ChunkedRender.descriptor(doc, renderer: renderer, frame: 30, graphicsKey: "") ==
            ChunkedRender.descriptor(changed, renderer: updated, frame: 30, graphicsKey: ""))
  }

  @Test func replacingOutgoingPhotoRebuildsIncomingTransitionChunk() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("photo-transition-cache-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let red = root.appendingPathComponent("outgoing.png"), blue = root.appendingPathComponent("incoming.png")
    try writePhoto(red, red: 1, blue: 0)
    try writePhoto(blue, red: 0, blue: 1)
    let doc = try document(#"{"format":{"width":160,"height":90,"fps":20},"pieces":[{"clip":"a","in":0,"out":1},{"clip":"b","in":0,"out":1}],"transitions":[{"at":1,"kind":"fade","dur":0.4}]}"#)
    let media = ["a": red, "b": blue], chunks = root.appendingPathComponent("chunks")
    let first = root.appendingPathComponent("first.mp4"), second = root.appendingPathComponent("second.mp4")
    let original = try await ChunkedRender.render(doc, media: media, to: first, chunkDir: chunks, workers: 1)
    #expect(original.rendered == 2)
    let before = try pixel(await Frames.deliveredStill(AVURLAsset(url: first), at: 1))
    #expect(before[0] > 70 && before[2] > 70)
    try writePhoto(red, red: 0, blue: 0)
    let changed = try await ChunkedRender.render(doc, media: media, to: second, chunkDir: chunks, workers: 1)
    #expect(changed.rendered == 2 && changed.reused == 0,
            "The incoming chunk still depends on the replaced outgoing photo during its fade")
    let after = try pixel(await Frames.deliveredStill(AVURLAsset(url: second), at: 1))
    #expect(after[0] < 30 && after[2] > 70, "Cached red must not remain in the incoming chunk: \(after)")
  }

  @Test func outgoingZoomedFreezeKeepsItsCanvasFraming() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("photo-transition-framing-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let photo = root.appendingPathComponent("pattern.png"), blue = root.appendingPathComponent("blue.png")
    let context = try #require(CGContext(data: nil, width: 160, height: 90, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 80, height: 90))
    context.setFillColor(CGColor(red: 0, green: 1, blue: 0, alpha: 1)); context.fill(CGRect(x: 80, y: 0, width: 80, height: 90))
    try Frames.writePNG(#require(context.makeImage()), to: photo)
    try writePhoto(blue, red: 0, blue: 1)
    let doc = try document(#"{"format":{"width":160,"height":90,"fps":20},"pieces":[{"clip":"a","in":0,"out":1},{"clip":"b","in":0,"out":1}],"freezes":[{"from":0,"to":1,"still":{"clip":"a"},"cameraFrom":{"x":-80,"y":-45,"scale":2},"cameraTo":{"x":-80,"y":-45,"scale":2}}],"transitions":[{"at":1,"kind":"fade","dur":0.4}]}"#)
    let renderer = Renderer(doc, media: ["a": photo, "b": blue])
    let before = try await renderer.frame(at: 0.75, scale: 1), atCut = try await renderer.frame(at: 0.8, scale: 1)   // (just before the fade, and its start)
    func pixels(_ frame: CGImage) -> [UInt8] {
      var bytes = [UInt8](repeating: 0, count: 160 * 90 * 4)
      PictureColor.context.render(CIImage(cgImage: frame), toBitmap: &bytes, rowBytes: 160 * 4,
        bounds: CGRect(x: 0, y: 0, width: 160, height: 90), format: .RGBA8, colorSpace: PictureColor.delivery)
      return bytes
    }
    let difference = zip(pixels(before), pixels(atCut)).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
    #expect(Double(difference) / (160 * 90 * 4) < 3, "Transition start must preserve the outgoing crop, without moving its oversized image extent")
  }

  @Test func transparentOutgoingPhotoKeepsDocumentBackgroundInEncodedFade() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("photo-transition-alpha-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let cutout = root.appendingPathComponent("cutout.png"), blue = root.appendingPathComponent("blue.png")
    let context = try #require(CGContext(data: nil, width: 160, height: 90, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.clear(CGRect(x: 0, y: 0, width: 160, height: 90))
    context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 40, height: 90))
    try Frames.writePNG(#require(context.makeImage()), to: cutout)
    try writePhoto(blue, red: 0, blue: 1)
    var doc = try document(##"{"format":{"width":160,"height":90,"fps":20},"background":"#ffffff","pieces":[{"clip":"a","in":0,"out":1},{"clip":"b","in":0,"out":1}],"transitions":[{"at":1,"kind":"fade","dur":0.4}]}"##)
    let media = ["a": cutout, "b": blue], chunks = root.appendingPathComponent("chunks")
    let whiteURL = root.appendingPathComponent("white.mp4"), blackURL = root.appendingPathComponent("black.mp4")
    _ = try await ChunkedRender.render(doc, media: media, to: whiteURL, chunkDir: chunks, workers: 1)
    // Inspect encoded frames: JPEG previews can flatten transparent pixels to white and hide this bug.
    let start = try pixel(await Frames.deliveredStill(AVURLAsset(url: whiteURL), at: 0.8))
    #expect(start[0] > 220 && start[1] > 220 && start[2] > 220, "Transparent area must retain the white canvas at fade start, got \(start)")
    let middle = try pixel(await Frames.deliveredStill(AVURLAsset(url: whiteURL), at: 1))
    #expect(middle[0] > 70 && middle[1] > 70 && middle[2] > 220, "White canvas must blend into blue, not flash black: \(middle)")
    doc.background = "#000000"
    let changed = try await ChunkedRender.render(doc, media: media, to: blackURL, chunkDir: chunks, workers: 1)
    #expect(changed.rendered == 2 && changed.reused == 0, "Canvas changes must invalidate photo and outgoing-transition chunks")
    let black = try pixel(await Frames.deliveredStill(AVURLAsset(url: blackURL), at: 0.8))
    #expect(black[0] < 30 && black[1] < 30 && black[2] < 30)
  }

  private func document(_ json: String) throws -> EditDocument {
    try JSONDecoder().decode(EditDocument.self, from: Data(json.utf8))
  }

  private func pixel(_ frame: CGImage) throws -> [UInt8] {
    var rgba = [UInt8](repeating: 0, count: 4)
    PictureColor.context.render(CIImage(cgImage: frame), toBitmap: &rgba, rowBytes: 4,
      bounds: CGRect(x: 80, y: 45, width: 1, height: 1), format: .RGBA8, colorSpace: PictureColor.delivery)
    return rgba
  }

  private func writePhoto(_ url: URL, red: CGFloat, blue: CGFloat) throws {
    let context = try #require(CGContext(data: nil, width: 160, height: 90, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(CGColor(red: red, green: 0, blue: blue, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 160, height: 90))
    try Frames.writePNG(#require(context.makeImage()), to: url)
  }
}
