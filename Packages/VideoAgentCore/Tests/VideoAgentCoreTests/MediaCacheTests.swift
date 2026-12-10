import Testing
import Foundation
import AVFoundation
import CoreGraphics
import CoreImage
@testable import VideoAgentCore

@Suite(.media) struct MediaCacheTests {
  @Test func replacingPhotoInvalidatesChunksButUnchangedMediaReusesThem() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("media-cache-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let photo = root.appendingPathComponent("photo.png"), chunks = root.appendingPathComponent("chunks")
    let doc = try JSONDecoder().decode(EditDocument.self, from: Data(#"{"format":{"width":160,"height":90,"fps":10},"pieces":[{"clip":"photo","in":0,"out":0.5}]}"#.utf8))
    try writePhoto(photo, red: 1, blue: 0)
    let red = try await ChunkedRender.render(doc, media: ["photo": photo], to: root.appendingPathComponent("red.mp4"), chunkDir: chunks, workers: 1)
    #expect(red.rendered == 1 && red.reused == 0)
    let unchanged = try await ChunkedRender.render(doc, media: ["photo": photo], to: root.appendingPathComponent("unchanged.mp4"), chunkDir: chunks, workers: 1)
    #expect(unchanged.rendered == 0 && unchanged.reused == 1)
    try writePhoto(photo, red: 0, blue: 1)
    let result = root.appendingPathComponent("blue.mp4")
    let blue = try await ChunkedRender.render(doc, media: ["photo": photo], to: result, chunkDir: chunks, workers: 1)
    #expect(blue.rendered == 1 && blue.reused == 0)
    let frame = try await Frames.deliveredStill(AVURLAsset(url: result), at: 0.2)
    var pixel = [UInt8](repeating: 0, count: 4)
    PictureColor.context.render(CIImage(cgImage: frame), toBitmap: &pixel, rowBytes: 4,
      bounds: CGRect(x: 80, y: 45, width: 1, height: 1), format: .RGBA8, colorSpace: PictureColor.delivery)
    #expect(pixel[2] > 200 && pixel[0] < 30, "The exported frame must be the replacement blue photo, not the cached red one")
  }

  @Test func replacingOnePhotoReusesTheOtherChunkAndUnusedImportsChangeNothing() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("media-sections-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let first = root.appendingPathComponent("first.png"), second = root.appendingPathComponent("second.png")
    let unused = root.appendingPathComponent("unused.png"), chunks = root.appendingPathComponent("chunks")
    let doc = try document(#"{"format":{"width":160,"height":90,"fps":10},"pieces":[{"clip":"first","in":0,"out":0.5},{"clip":"second","in":0,"out":0.5}]}"#)
    try writePhoto(first, red: 1, blue: 0)
    try writePhoto(second, red: 0, blue: 0)
    let media = ["first": first, "second": second]
    let original = try await ChunkedRender.render(doc, media: media, to: root.appendingPathComponent("original.mp4"), chunkDir: chunks, workers: 1)
    #expect(original.rendered == 2 && original.reused == 0)
    try writePhoto(first, red: 0, blue: 1)
    let changedURL = root.appendingPathComponent("changed.mp4")
    let changed = try await ChunkedRender.render(doc, media: media, to: changedURL, chunkDir: chunks, workers: 1)
    #expect(changed.rendered == 1 && changed.reused == 1)
    let blue = try await pixel(changedURL, at: 0.2), black = try await pixel(changedURL, at: 0.7)
    #expect(blue[2] > 200 && blue[0] < 30)
    #expect(black[0] < 30 && black[1] < 30 && black[2] < 30)
    try writePhoto(unused, red: 1, blue: 1)
    let withUnused = media.merging(["unused": unused]) { $1 }
    let added = try await ChunkedRender.render(doc, media: withUnused, to: root.appendingPathComponent("added.mp4"), chunkDir: chunks, workers: 1)
    #expect(added.rendered == 0 && added.reused == 2)
    try writePhoto(unused, red: 0, blue: 0)
    let replacedUnused = try await ChunkedRender.render(doc, media: withUnused, to: root.appendingPathComponent("unused-replaced.mp4"), chunkDir: chunks, workers: 1)
    #expect(replacedUnused.rendered == 0 && replacedUnused.reused == 2)
  }

  @Test func frameDependenciesIncludeVisibleLayersAndOutgoingTransitionOnlyWhereUsed() throws {
    let doc = try document(#"{"format":{"fps":10},"pieces":[{"clip":"a","in":0,"out":1},{"clip":"b","in":0,"out":1}],"broll":[{"clip":"card","srcIn":0,"from":1.2,"to":1.5,"layout":"pip"}],"transitions":[{"kind":"fade","at":1,"dur":0.3}]}"#)
    let renderer = Renderer(doc, media: [:])
    #expect(ChunkedRender.sourceDependencies(doc, renderer: renderer, at: 0.5) == ["a"])
    #expect(ChunkedRender.sourceDependencies(doc, renderer: renderer, at: 1.1) == ["a", "b"])
    #expect(ChunkedRender.sourceDependencies(doc, renderer: renderer, at: 0.9) == ["a", "b"], "before the cut the fade reads the incoming clip")
    #expect(ChunkedRender.sourceDependencies(doc, renderer: renderer, at: 1.2) == ["b", "card"])
    #expect(ChunkedRender.sourceDependencies(doc, renderer: renderer, at: 1.4) == ["b", "card"])
    #expect(ChunkedRender.sourceDependencies(doc, renderer: renderer, at: 1.6) == ["b"])
    let frozen = try document(#"{"length":1,"freezes":[{"from":0,"to":1,"still":{"file":"/tmp/standalone.png"}}]}"#)
    #expect(ChunkedRender.sourceDependencies(frozen, renderer: Renderer(frozen, media: [:]), at: 0.5).contains("file:/tmp/standalone.png"))
  }

  @Test func graphicsAndMotionReferencesIncludeOffTimelineImagesWithoutUnusedMedia() throws {
    let available: Set<String> = ["a", "card", "card two", "unused", "music"]
    #expect(MediaFingerprint.graphicsReferences(#"<img src="va://frame/card%20two/0">"#, available: available) == ["card two"])
    let doc = try document(#"{"pieces":[{"clip":"a","in":0,"out":2}],"audio":{"tracks":[{"clip":"music"}]},"motion":{"items":[{"id":"photo","type":"graphic","start":0,"duration":1,"fields":{"photo":{"clip":"card","t":0}}},{"id":"caption","type":"text","start":1,"duration":1,"fields":{"text":"Hello"}}]}}"#)
    let refs = MediaFingerprint.motionItemReferences(doc.motion, available: available)
    #expect(refs["photo"] == ["card"])
    #expect(refs["caption"] == [])
    let media = Dictionary(uniqueKeysWithValues: available.map { ($0, URL(fileURLWithPath: "/tmp/" + $0)) })
    #expect(Set(MediaFingerprint.referencedMedia(doc, media: media).keys) == ["a", "card", "music"])
  }

  @Test func opaqueHTMLIncludesOffTimelineSourcesEvenWithoutLiteralFrameURLs() throws {
    let available: Set<String> = ["photo", "other"]
    let constructed = #"<img id="p"><script>document.getElementById('p').src = ['va:', '', 'frame', 'photo', '0'].join('/');</script>"#
    #expect(!constructed.contains("va://frame/"))
    #expect(MediaFingerprint.graphicsReferences(constructed, available: available) == available)
    for executable in [#"<SCRIPT src="https://example.invalid/page.js"></SCRIPT>"#,
                       #"<img onload="this.src = ['va:', '', 'frame', 'photo', '0'].join('/')">"#,
                       #"<iframe srcdoc="&lt;script&gt;loadImage()&lt;/script&gt;"></iframe>"#] {
      #expect(MediaFingerprint.graphicsReferences(executable, available: available) == available)
    }
    // An inspectable static card still has only its declared source as a dependency.
    #expect(MediaFingerprint.graphicsReferences(#"<img src="va://frame/photo/0">"#, available: available) == ["photo"])

    let root = FileManager.default.temporaryDirectory.appendingPathComponent("script-source-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let photo = root.appendingPathComponent("photo.png")
    try Data([1, 2, 3]).write(to: photo)
    var doc = EditDocument(); doc.length = 1; doc.graphics = .init(html: constructed)
    let sources = MediaFingerprint.referencedMedia(doc, media: ["photo": photo])
    #expect(Set(sources.keys) == ["photo"])
    let before = MediaFingerprint.key(sources)
    try Data([4, 5, 6]).write(to: photo, options: .atomic)
    #expect(before != MediaFingerprint.key(sources))
  }

  private func document(_ json: String) throws -> EditDocument { try JSONDecoder().decode(EditDocument.self, from: Data(json.utf8)) }

  private func pixel(_ url: URL, at time: Double) async throws -> [UInt8] {
    let frame = try await Frames.deliveredStill(AVURLAsset(url: url), at: time)
    var pixel = [UInt8](repeating: 0, count: 4)
    PictureColor.context.render(CIImage(cgImage: frame), toBitmap: &pixel, rowBytes: 4,
      bounds: CGRect(x: 80, y: 45, width: 1, height: 1), format: .RGBA8, colorSpace: PictureColor.delivery)
    return pixel
  }

  @Test func atomicReplacementWithPreservedSizeAndModificationTimeChangesIdentity() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("media-fingerprint-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: file) }
    try Data([1, 2, 3]).write(to: file)
    let oldDate = try #require(FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date)
    let first = MediaFingerprint.key(["clip": file])
    #expect(first == MediaFingerprint.key(["clip": file]))
    try Data([4, 5, 6]).write(to: file, options: .atomic)
    try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: file.path)
    #expect(first != MediaFingerprint.key(["clip": file]))
  }

  @Test func movingTheProjectsFolderKeepsIdentity() throws {
    let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent("media-move-\(UUID().uuidString)")
    let before = root.appendingPathComponent("A/Projects/p1/media"), after = root.appendingPathComponent("B/Projects/p1/media")
    try fm.createDirectory(at: before, withIntermediateDirectories: true)
    try fm.createDirectory(at: root.appendingPathComponent("B"), withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    try Data([1, 2, 3]).write(to: before.appendingPathComponent("clip.mov"))
    try Data([1, 2, 3]).write(to: before.appendingPathComponent("other.mov"))
    let first = MediaFingerprint.key(["clip": before.appendingPathComponent("clip.mov")])
    // the projects folder moves: the same files, somewhere else
    try fm.moveItem(at: root.appendingPathComponent("A/Projects"), to: root.appendingPathComponent("B/Projects"))
    #expect(first == MediaFingerprint.key(["clip": after.appendingPathComponent("clip.mov")]))
    #expect(first != MediaFingerprint.key(["clip": after.appendingPathComponent("other.mov")]))
  }

  private func writePhoto(_ url: URL, red: CGFloat, blue: CGFloat) throws {
    let context = try #require(CGContext(data: nil, width: 160, height: 90, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(CGColor(red: red, green: 0, blue: blue, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 160, height: 90))
    try Frames.writePNG(#require(context.makeImage()), to: url)
  }
}
