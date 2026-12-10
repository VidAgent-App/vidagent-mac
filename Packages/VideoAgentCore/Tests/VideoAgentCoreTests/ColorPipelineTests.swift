import Testing
import Foundation
import AVFoundation
import CoreImage
import CoreGraphics
import CoreVideo
import ImageIO
import UniformTypeIdentifiers
@testable import VideoAgentCore

/// Preview frames and the encoded file have to be the same picture. HDR is tone-mapped once, by the SDR composition.
@Test(.media) func previewMatchesExportOnHDR() async throws {
  let url = FileManager.default.temporaryDirectory.appendingPathComponent("va-color-\(UUID().uuidString).mov")
  defer { try? FileManager.default.removeItem(at: url) }
  try await writeHLGRamp(url)
  let asset = AVURLAsset(url: url)
  let hdr = try await asset.loadTracks(withMediaType: .video).first?.load(.mediaCharacteristics).contains(.containsHDRVideo) ?? false
  #expect(hdr)

  let doc = try JSONDecoder().decode(EditDocument.self, from: Data("""
  {"format":{"width":160,"height":90,"fps":30},"pieces":[{"clip":"ramp","in":0,"out":0.4}]}
  """.utf8))
  let renderer = Renderer(doc, media: ["ramp": url])
  let preview = try await renderer.frame(at: 0.2, scale: 1)
  var options = RenderOptions()
  options.audio = false
  options.to = 0.4
  options.bitrate = 20_000_000
  let out = FileManager.default.temporaryDirectory.appendingPathComponent("va-color-out-\(UUID().uuidString).mp4")
  defer { try? FileManager.default.removeItem(at: out) }
  _ = try await renderer.render(to: out, options: options)
  let encoded = try await decodedBuffer(AVURLAsset(url: out), at: 0.2)
  let error = meanAbs(preview, buffer: encoded)
  #expect(error < 6, "preview vs export mean error \(error)")

  let still = try await Frames.deliveredStill(asset, at: 0.2, maxSide: 160)
  #expect(still.colorSpace.map { CFEqual($0, PictureColor.delivery) } == true)
  let stillError = meanAbs(preview, still)
  #expect(stillError < 6, "preview vs still mean error \(stillError)")
}

/// An ordinary Rec.709 clip (as an iPhone or a Mac records one) saved with no look comes out as it went in: every
/// level within 2 of 255 of its own.
@Test(.media) func plainSDRClipKeepsItsLevels() async throws {
  let url = FileManager.default.temporaryDirectory.appendingPathComponent("va-sdr-\(UUID().uuidString).mov")
  defer { try? FileManager.default.removeItem(at: url) }
  try await writeSDRRamp(url)
  let doc = try JSONDecoder().decode(EditDocument.self, from: Data("""
  {"format":{"width":192,"height":96,"fps":30},"pieces":[{"clip":"ramp","in":0,"out":0.4}]}
  """.utf8))
  var options = RenderOptions()
  options.audio = false
  options.to = 0.4
  options.bitrate = 20_000_000
  let out = FileManager.default.temporaryDirectory.appendingPathComponent("va-sdr-out-\(UUID().uuidString).mp4")
  defer { try? FileManager.default.removeItem(at: out) }
  _ = try await Renderer(doc, media: ["ramp": url]).render(to: out, options: options)
  // both decoded the same way (stored values, no colour conversion), one row at a time well inside the picture
  let source = try await decodedBuffer(AVURLAsset(url: url), at: 0.2), saved = try await decodedBuffer(AVURLAsset(url: out), at: 0.2)
  var sums = [Double](repeating: 0, count: 8), counts = [Double](repeating: 0, count: 8)
  CVPixelBufferLockBaseAddress(source, .readOnly); CVPixelBufferLockBaseAddress(saved, .readOnly)
  defer { CVPixelBufferUnlockBaseAddress(source, .readOnly); CVPixelBufferUnlockBaseAddress(saved, .readOnly) }
  let a = CVPixelBufferGetBaseAddress(source)!.assumingMemoryBound(to: UInt8.self), ra = CVPixelBufferGetBytesPerRow(source)
  let b = CVPixelBufferGetBaseAddress(saved)!.assumingMemoryBound(to: UInt8.self), rb = CVPixelBufferGetBytesPerRow(saved)
  for y in 8..<88 {
    for x in 8..<184 {
      for c in 0..<3 {
        let v = Int(a[y * ra + x * 4 + c]), band = v / 32
        sums[band] += Double(Int(b[y * rb + x * 4 + c]) - v); counts[band] += 1
      }
    }
  }
  let bands = (0..<8).filter { counts[$0] > 100 }.map { sums[$0] / counts[$0] }
  #expect(bands.count == 8)
  #expect(bands.allSatisfy { abs($0) <= 2 }, "saved minus source by level band: \(bands.map { String(format: "%+.1f", $0) })")
}

/// A clip tagged with the sRGB curve (screen recorders, web downloads, some editing apps) saved with no look comes out as
/// it went in: its values taken as they're coded, as a Rec.709 clip's are (such a clip once came out 8–12 levels darker, read with the sRGB curve and written with Rec.709's). As the main
/// clip and as an overlay over the whole frame.
@Test(.media, arguments: [false, true]) func anSRGBTaggedClipKeepsItsLevels(asOverlay: Bool) async throws {
  let url = FileManager.default.temporaryDirectory.appendingPathComponent("va-srgb-\(UUID().uuidString).mov")
  defer { try? FileManager.default.removeItem(at: url) }
  try await writeSDRRamp(url, sRGB: true)
  let format = try #require(try await AVURLAsset(url: url).loadTracks(withMediaType: .video).first?.load(.formatDescriptions).first)
  #expect(CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String == kCMFormatDescriptionTransferFunction_sRGB as String,
          "the test clip isn't tagged sRGB")
  let json = asOverlay
    ? #"{"format":{"width":192,"height":96,"fps":30},"pieces":[{"clip":"black","in":0,"out":0.4,"pushIn":0}],"clipOverlays":[{"clip":"ramp","in":0,"out":0.4,"from":0,"x":0.5,"y":0.5,"size":1}]}"#
    : #"{"format":{"width":192,"height":96,"fps":30},"pieces":[{"clip":"ramp","in":0,"out":0.4}]}"#
  let doc = try JSONDecoder().decode(EditDocument.self, from: Data(json.utf8))
  var media = ["ramp": url]
  if asOverlay {
    let black = FileManager.default.temporaryDirectory.appendingPathComponent("va-srgb-black-\(UUID().uuidString).png")
    try ClipOverlayRenderTests.writePhoto(black, r: 0, g: 0, b: 0)
    media["black"] = black
  }
  defer { if let b = media["black"] { try? FileManager.default.removeItem(at: b) } }
  var options = RenderOptions()
  options.audio = false
  options.to = 0.4
  options.bitrate = 20_000_000
  let out = FileManager.default.temporaryDirectory.appendingPathComponent("va-srgb-out-\(UUID().uuidString).mp4")
  defer { try? FileManager.default.removeItem(at: out) }
  _ = try await Renderer(doc, media: media).render(to: out, options: options)
  let source = try await decodedBuffer(AVURLAsset(url: url), at: 0.2), saved = try await decodedBuffer(AVURLAsset(url: out), at: 0.2)
  let bands = levelBands(source, saved)
  #expect(bands.count >= 7)
  #expect(bands.allSatisfy { abs($0) <= 2 }, "\(asOverlay ? "overlay" : "main clip"): saved minus source by level band: \(bands.map { String(format: "%+.1f", $0) })")
}

/// The preview reads an sRGB-tagged frame the same way (its compositor's source frames, as the decoder hands them over:
/// video-range YUV): as coded, as a Rec.709 one. A mid grey, the same coded values tagged each way.
@Test func thePreviewReadsAnSRGBTaggedFrameAsCoded() throws {
  func frame(_ transfer: CFString, byTags: Bool = false) throws -> CIImage {
    var pb: CVPixelBuffer?
    CVPixelBufferCreate(nil, 8, 8, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pb)
    let buf = try #require(pb)
    CVPixelBufferLockBaseAddress(buf, [])
    for (plane, v) in [(0, UInt8(110)), (1, UInt8(128))] {
      let base = CVPixelBufferGetBaseAddressOfPlane(buf, plane)!.assumingMemoryBound(to: UInt8.self)
      for i in 0..<(CVPixelBufferGetBytesPerRowOfPlane(buf, plane) * CVPixelBufferGetHeightOfPlane(buf, plane)) { base[i] = v }
    }
    CVPixelBufferUnlockBaseAddress(buf, [])
    CVBufferSetAttachment(buf, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
    CVBufferSetAttachment(buf, kCVImageBufferTransferFunctionKey, transfer, .shouldPropagate)
    CVBufferSetAttachment(buf, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
    return byTags ? CIImage(cvPixelBuffer: buf) : FrameCompositor.read(buf, hdr: false)
  }
  func value(_ image: CIImage) -> Int {
    var px = [UInt8](repeating: 0, count: 4)
    CIContext().render(image, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 2, y: 2, width: 1, height: 1), format: .RGBA8, colorSpace: HDRToneMap.rec709)
    return Int(px[1])
  }
  let coded = value(try frame(kCVImageBufferTransferFunction_ITU_R_709_2)), sRGB = value(try frame(kCVImageBufferTransferFunction_sRGB))
  #expect(coded > 90 && coded < 120, "Rec.709-tagged grey read as \(coded)")
  #expect(abs(sRGB - coded) <= 1, "the same grey tagged sRGB read as \(sRGB), tagged Rec.709 as \(coded)")
  // an overlay's filter composition: its source picture made by its tags, then read again as coded
  let filtered = value(SRGBVideo.asCoded(try frame(kCVImageBufferTransferFunction_sRGB, byTags: true)))
  #expect(abs(filtered - coded) <= 1, "an overlay's sRGB picture taken as coded: \(filtered), Rec.709 \(coded)")
}

/// Saved minus source, by band of 32 levels, over the picture well inside its edges (both decoded as stored).
private func levelBands(_ source: CVPixelBuffer, _ saved: CVPixelBuffer) -> [Double] {
  var sums = [Double](repeating: 0, count: 8), counts = [Double](repeating: 0, count: 8)
  CVPixelBufferLockBaseAddress(source, .readOnly); CVPixelBufferLockBaseAddress(saved, .readOnly)
  defer { CVPixelBufferUnlockBaseAddress(source, .readOnly); CVPixelBufferUnlockBaseAddress(saved, .readOnly) }
  let a = CVPixelBufferGetBaseAddress(source)!.assumingMemoryBound(to: UInt8.self), ra = CVPixelBufferGetBytesPerRow(source)
  let b = CVPixelBufferGetBaseAddress(saved)!.assumingMemoryBound(to: UInt8.self), rb = CVPixelBufferGetBytesPerRow(saved)
  for y in 8..<88 {
    for x in 8..<184 {
      for c in 0..<3 {
        let v = Int(a[y * ra + x * 4 + c]), band = v / 32
        sums[band] += Double(Int(b[y * rb + x * 4 + c]) - v); counts[band] += 1
      }
    }
  }
  return (0..<8).filter { counts[$0] > 100 }.map { sums[$0] / counts[$0] }
}

/// A grey ramp across the frame, black to white, tinted a little each row: an H.264 clip tagged Rec.709 throughout.
private func writeSDRRamp(_ url: URL, sRGB: Bool = false) async throws {
  try? FileManager.default.removeItem(at: url)
  let w = 192, h = 96
  let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
  let tags = [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
              AVVideoTransferFunctionKey: sRGB ? AVVideoTransferFunction_IEC_sRGB : AVVideoTransferFunction_ITU_R_709_2,
              AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]
  let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
    AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h, AVVideoColorPropertiesKey: tags,
    AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 20_000_000]])
  let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
  writer.add(input)
  guard writer.startWriting() else { throw writer.error ?? RenderError("writer failed") }
  writer.startSession(atSourceTime: .zero)
  for f in 0..<12 {
    while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
    var pb: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
    let buf = try #require(pb)
    CVBufferSetAttachment(buf, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
    CVBufferSetAttachment(buf, kCVImageBufferTransferFunctionKey, sRGB ? kCVImageBufferTransferFunction_sRGB : kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
    CVBufferSetAttachment(buf, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
    CVPixelBufferLockBaseAddress(buf, [])
    let row = CVPixelBufferGetBytesPerRow(buf), base = CVPixelBufferGetBaseAddress(buf)!.assumingMemoryBound(to: UInt8.self)
    for y in 0..<h {
      for x in 0..<w {
        let o = y * row + x * 4, grey = (x * 255) / (w - 1), tint = (y - h / 2) / 6
        base[o] = UInt8(clamping: grey - tint); base[o + 1] = UInt8(grey); base[o + 2] = UInt8(clamping: grey + tint); base[o + 3] = 255
      }
    }
    CVPixelBufferUnlockBaseAddress(buf, [])
    if !adaptor.append(buf, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: 30)) { throw writer.error ?? RenderError("append failed") }
  }
  input.markAsFinished()
  await writer.finishWriting()
  if writer.status != .completed { throw writer.error ?? RenderError("not completed") }
}

/// Many stills at once (a library's thumbnails), more than there are cores. Reading a frame blocks until the
/// composition draws it; when that happened on Swift's shared threads, a dozen stills took every one of them and
/// nothing could finish, not even a timer (the Mac app froze that way). So a regression shows as this test
/// never finishing: the runner's or CI's time limit catches it.
@Test(.media) func manyStillsAtOnceAllFinish() async throws {
  let url = FileManager.default.temporaryDirectory.appendingPathComponent("va-stills-\(UUID().uuidString).mov")
  defer { try? FileManager.default.removeItem(at: url) }
  try await writeHLGRamp(url)
  let n = ProcessInfo.processInfo.activeProcessorCount * 3
  let made = try await withThrowingTaskGroup(of: Int.self) { group in
    for _ in 0..<n { group.addTask { _ = try await Frames.deliveredStill(AVURLAsset(url: url), at: 0.2, maxSide: 160); return 1 } }
    return try await group.reduce(0, +)
  }
  #expect(made == n)
}

/// A real iPhone HLG / Dolby Vision clip, when VA_COLOR_CLIP points at one.
@Test(.media) func previewMatchesExportOnAnHDRClip() async throws {
  let path = ProcessInfo.processInfo.environment["VA_COLOR_CLIP"] ?? ""
  if path.isEmpty { return }
  let url = URL(fileURLWithPath: path)
  let asset = AVURLAsset(url: url)
  let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
  let size = try await track.load(.naturalSize)
  let w = Int(abs(size.width)), h = Int(abs(size.height))
  let doc = try JSONDecoder().decode(EditDocument.self, from: Data("""
  {"format":{"width":\(w),"height":\(h),"fps":30},"pieces":[{"clip":"clip","in":1.5,"out":2.5}]}
  """.utf8))
  let renderer = Renderer(doc, media: ["clip": url])
  let preview = try await renderer.frame(at: 0.5, scale: 1)
  var options = RenderOptions()
  options.audio = false
  options.from = 0.5
  options.to = 0.6
  options.bitrate = 30_000_000
  let out = FileManager.default.temporaryDirectory.appendingPathComponent("va-color-phone-\(UUID().uuidString).mp4")
  defer { try? FileManager.default.removeItem(at: out) }
  _ = try await renderer.render(to: out, options: options)
  let encoded = try await decodedBuffer(AVURLAsset(url: out), at: 0)
  let error = meanAbs(preview, buffer: encoded)
  #expect(error < 8, "preview vs export mean error \(error)")
  try writePNG(preview, FileManager.default.temporaryDirectory.appendingPathComponent("va-color-preview.png"))
  try writePNG(buffer: encoded, FileManager.default.temporaryDirectory.appendingPathComponent("va-color-export.png"))
}

private func writeHLGRamp(_ url: URL) async throws {
  try? FileManager.default.removeItem(at: url)
  let w = 160, h = 90
  let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
  let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
    AVVideoCodecKey: AVVideoCodecType.hevc,
    AVVideoWidthKey: w, AVVideoHeightKey: h,
    AVVideoColorPropertiesKey: [
      AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
      AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
      AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020,
    ],
  ])
  let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
    kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
    kCVImageBufferColorPrimariesKey as String: AVVideoColorPrimaries_ITU_R_2020,
    kCVImageBufferTransferFunctionKey as String: AVVideoTransferFunction_ITU_R_2100_HLG,
    kCVImageBufferYCbCrMatrixKey as String: AVVideoYCbCrMatrix_ITU_R_2020,
  ])
  writer.add(input)
  guard writer.startWriting() else { throw writer.error ?? RenderError("writer failed") }
  writer.startSession(atSourceTime: .zero)
  for f in 0..<12 {
    while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
    var pb: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
    let buf = pb!
    CVBufferSetAttachment(buf, kCVImageBufferColorPrimariesKey, AVVideoColorPrimaries_ITU_R_2020 as CFString, .shouldPropagate)
    CVBufferSetAttachment(buf, kCVImageBufferTransferFunctionKey, AVVideoTransferFunction_ITU_R_2100_HLG as CFString, .shouldPropagate)
    CVBufferSetAttachment(buf, kCVImageBufferYCbCrMatrixKey, AVVideoYCbCrMatrix_ITU_R_2020 as CFString, .shouldPropagate)
    CVPixelBufferLockBaseAddress(buf, [])
    let row = CVPixelBufferGetBytesPerRow(buf)
    let base = CVPixelBufferGetBaseAddress(buf)!.assumingMemoryBound(to: UInt8.self)
    for y in 0..<h {
      for x in 0..<w {
        let o = y * row + x * 4
        base[o] = UInt8((x * 255) / w)          // B
        base[o + 1] = UInt8(80 + f * 8)         // G
        base[o + 2] = UInt8((y * 255) / h)      // R
        base[o + 3] = 255
      }
    }
    CVPixelBufferUnlockBaseAddress(buf, [])
    if !adaptor.append(buf, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: 30)) {
      throw writer.error ?? RenderError("append failed")
    }
  }
  input.markAsFinished()
  await writer.finishWriting()                      // awaited: a blocked shared thread can stall the whole run
  if writer.status != .completed { throw writer.error ?? RenderError("not completed") }
}

private func decodedBuffer(_ asset: AVAsset, at t: Double) async throws -> CVPixelBuffer {
  let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
  let reader = try AVAssetReader(asset: asset)
  let start = max(0, t - 0.02)
  reader.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600), end: CMTime(seconds: t + 0.2, preferredTimescale: 600))
  let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
  output.alwaysCopiesSampleData = true
  reader.add(output)
  guard reader.startReading() else { throw reader.error ?? RenderError("reader failed") }
  var found: CVPixelBuffer?
  while let sb = output.copyNextSampleBuffer() {
    let pts = CMSampleBufferGetPresentationTimeStamp(sb).seconds
    if pts + 0.001 >= t - 0.04 { found = CMSampleBufferGetImageBuffer(sb); break }
  }
  return PixelCopy.detach(try #require(found))
}

/// Mean channel error between a delivered CGImage and a BGRA buffer, in stored code values (no second conversion).
/// Row 0 of the Core Image frame and row 0 of the encoder buffer are the same edge, so the draw is not flipped.
private func meanAbs(_ cg: CGImage, buffer: CVPixelBuffer) -> Double {
  let w = min(cg.width, CVPixelBufferGetWidth(buffer)), h = min(cg.height, CVPixelBufferGetHeight(buffer))
  var px = [UInt8](repeating: 0, count: w * h * 4)
  let space = cg.colorSpace ?? CGColorSpace(name: CGColorSpace.itur_709)!
  let drew = px.withUnsafeMutableBytes { raw -> Bool in
    guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return false }
    ctx.interpolationQuality = .none
    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
    return true
  }
  guard drew else { return 999 }
  CVPixelBufferLockBaseAddress(buffer, .readOnly)
  defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
  let row = CVPixelBufferGetBytesPerRow(buffer)
  let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
  var sum = 0.0
  for y in 0..<h {
    for x in 0..<w {
      let o = y * row + x * 4
      let i = (y * w + x) * 4
      sum += abs(Double(px[i]) - Double(base[o])) + abs(Double(px[i + 1]) - Double(base[o + 1])) + abs(Double(px[i + 2]) - Double(base[o + 2]))
    }
  }
  return sum / Double(w * h * 3)
}

private func meanAbs(_ a: CGImage, _ b: CGImage) -> Double {
  let w = min(a.width, b.width), h = min(a.height, b.height)
  func bytes(_ cg: CGImage) -> [UInt8] {
    var px = [UInt8](repeating: 0, count: w * h * 4)
    let space = cg.colorSpace ?? CGColorSpace(name: CGColorSpace.itur_709)!
    px.withUnsafeMutableBytes { raw in
      guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
      ctx.interpolationQuality = .none
      ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
    }
    return px
  }
  let x = bytes(a), y = bytes(b)
  var sum = 0.0
  for i in 0..<(w * h) {
    sum += abs(Double(x[i * 4]) - Double(y[i * 4])) + abs(Double(x[i * 4 + 1]) - Double(y[i * 4 + 1])) + abs(Double(x[i * 4 + 2]) - Double(y[i * 4 + 2]))
  }
  return sum / Double(w * h * 3)
}

private func writePNG(buffer: CVPixelBuffer, _ url: URL) throws {
  let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
  CVPixelBufferLockBaseAddress(buffer, .readOnly)
  defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
  guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: w, height: h, bitsPerComponent: 8,
                            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpace(name: CGColorSpace.itur_709)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
        let cg = ctx.makeImage() else { return }
  try writePNG(cg, url)
}

private func writePNG(_ cg: CGImage, _ url: URL) throws {
  guard let d = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return }
  CGImageDestinationAddImage(d, cg, nil)
  CGImageDestinationFinalize(d)
}
