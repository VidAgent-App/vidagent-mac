import AVFoundation
import CoreGraphics
import CoreImage
import Foundation
import Testing
@testable import VideoAgentCore

enum KeyframeRenderTests {
  /// A 2 s red clip with a white square at its top left.
  static func writeClip(_ url: URL) async throws {
    let w = 180, h = 320, fps = 30
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vIn, sourcePixelBufferAttributes: [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
      kCVPixelBufferWidthKey as String: w,
      kCVPixelBufferHeightKey as String: h,
    ])
    vIn.expectsMediaDataInRealTime = false
    writer.add(vIn)
    guard writer.startWriting() else { throw writer.error ?? RenderError("writer failed") }
    writer.startSession(atSourceTime: .zero)
    for f in 0..<(2 * fps + 6) {
      while !vIn.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
      var pb: CVPixelBuffer?
      CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
      CVPixelBufferLockBaseAddress(pb!, [])
      let ctx = CGContext(
        data: CVPixelBufferGetBaseAddress(pb!), width: w, height: h, bitsPerComponent: 8,
        bytesPerRow: CVPixelBufferGetBytesPerRow(pb!), space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
      )!
      ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
      ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
      ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
      ctx.fill(CGRect(x: 0, y: h - 100, width: 90, height: 100))
      CVPixelBufferUnlockBaseAddress(pb!, [])
      guard adaptor.append(pb!, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps))) else {
        throw writer.error ?? RenderError("append failed")
      }
    }
    vIn.markAsFinished()
    await writer.finishWriting()
    if writer.status != .completed { throw writer.error ?? RenderError("writer didn't finish") }
  }

  /// A red photo with a white square at its top left.
  static func writePhoto(_ url: URL) throws {
    let c = try #require(CGContext(
      data: nil, width: 320, height: 180, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    ))
    c.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
    c.fill(CGRect(x: 0, y: 0, width: 320, height: 180))
    c.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    c.fill(CGRect(x: 0, y: 100, width: 120, height: 80))
    try Frames.writePNG(#require(c.makeImage()), to: url)
  }

  static func frame(_ url: URL, at t: Double) async throws -> CGImage {
    let g = AVAssetImageGenerator(asset: AVURLAsset(url: url))
    g.requestedTimeToleranceBefore = .zero
    g.requestedTimeToleranceAfter = .zero
    return try await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image
  }
}

enum ClipOverlayToolsRenderTests {
  static func writeTwoColours(_ url: URL) async throws {
    let w = 180, h = 320, fps = 30
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vIn, sourcePixelBufferAttributes: [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
      kCVPixelBufferWidthKey as String: w,
      kCVPixelBufferHeightKey as String: h,
    ])
    vIn.expectsMediaDataInRealTime = false
    writer.add(vIn)
    guard writer.startWriting() else { throw writer.error ?? RenderError("writer failed") }
    writer.startSession(atSourceTime: .zero)
    for f in 0..<(2 * fps + 6) {
      while !vIn.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
      var pb: CVPixelBuffer?
      CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
      CVPixelBufferLockBaseAddress(pb!, [])
      let ctx = CGContext(
        data: CVPixelBufferGetBaseAddress(pb!), width: w, height: h, bitsPerComponent: 8,
        bytesPerRow: CVPixelBufferGetBytesPerRow(pb!), space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
      )!
      ctx.setFillColor(f < fps ? CGColor(red: 1, green: 0, blue: 0, alpha: 1) : CGColor(red: 0, green: 1, blue: 0, alpha: 1))
      ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
      ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
      ctx.fill(CGRect(x: 0, y: h - 100, width: 90, height: 100))
      CVPixelBufferUnlockBaseAddress(pb!, [])
      guard adaptor.append(pb!, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps))) else {
        throw writer.error ?? RenderError("append failed")
      }
    }
    vIn.markAsFinished()
    await writer.finishWriting()
    if writer.status != .completed { throw writer.error ?? RenderError("writer didn't finish") }
  }
}

enum MotionBlurTests {
  static let ctx = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!])
  static let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

  static func picture(_ g: MotionFields.Grey, k: Int = 1) -> CIImage {
    let w = g.width * k, h = g.height * k
    var data = [UInt8](repeating: 255, count: w * h * 4)
    for y in 0..<h {
      for x in 0..<w {
        let v = UInt8((g.pixels[(y / k) * g.width + x / k] * 255).rounded())
        data[(y * w + x) * 4] = v
        data[(y * w + x) * 4 + 1] = v
        data[(y * w + x) * 4 + 2] = v
      }
    }
    return CIImage(bitmapData: Data(data), bytesPerRow: w * 4, size: CGSize(width: w, height: h), format: .RGBA8, colorSpace: srgb)
  }

  static func values(_ img: CIImage) -> (w: Int, h: Int, px: [Double]) {
    let w = Int(img.extent.width), h = Int(img.extent.height)
    var data = [UInt8](repeating: 0, count: w * h * 4)
    ctx.render(img, toBitmap: &data, rowBytes: w * 4, bounds: img.extent, format: .RGBA8, colorSpace: srgb)
    return (w, h, (0..<(w * h)).map { Double(data[$0 * 4 + 1]) / 255 })
  }
}

enum ReverseRenderTests {
  static let fps = 30, frames = 60, sr = 48_000.0
  static func grey(_ f: Int) -> Int { 20 + 3 * f }

  static func writeClip(_ url: URL, soundSeconds: Double = 2) async throws {
    let w = 128, h = 128
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: [
      AVVideoCodecKey: AVVideoCodecType.h264,
      AVVideoWidthKey: w,
      AVVideoHeightKey: h,
      AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 4_000_000],
    ])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vIn, sourcePixelBufferAttributes: [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
      kCVPixelBufferWidthKey as String: w,
      kCVPixelBufferHeightKey as String: h,
    ])
    let aIn = AVAssetWriterInput(mediaType: .audio, outputSettings: [
      AVFormatIDKey: kAudioFormatLinearPCM,
      AVSampleRateKey: sr,
      AVNumberOfChannelsKey: 1,
      AVLinearPCMBitDepthKey: 32,
      AVLinearPCMIsFloatKey: true,
      AVLinearPCMIsBigEndianKey: false,
      AVLinearPCMIsNonInterleaved: false,
    ])
    vIn.expectsMediaDataInRealTime = false
    aIn.expectsMediaDataInRealTime = false
    writer.add(vIn)
    writer.add(aIn)
    guard writer.startWriting() else { throw writer.error ?? RenderError("writer failed") }
    writer.startSession(atSourceTime: .zero)
    let n = Int(soundSeconds * sr)
    var samples = [Float](repeating: 0, count: n)
    for i in Int(0.5 * sr)..<Int(0.6 * sr) {
      samples[i] = 0.5 * Float(sin(2 * .pi * 1000 * Double(i) / sr))
    }
    var asbd = AudioStreamBasicDescription(
      mSampleRate: sr, mFormatID: kAudioFormatLinearPCM,
      mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
      mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4,
      mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0
    )
    var fmt: CMAudioFormatDescription?
    CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &fmt)
    var pos = 0, f = 0
    while f < frames || pos < n {
      if writer.status == .failed { throw writer.error ?? RenderError("writer failed") }
      var fed = false
      if f < frames, vIn.isReadyForMoreMediaData {
        var pb: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
        CVPixelBufferLockBaseAddress(pb!, [])
        memset(CVPixelBufferGetBaseAddress(pb!)!, Int32(grey(f)), CVPixelBufferGetBytesPerRow(pb!) * h)
        CVPixelBufferUnlockBaseAddress(pb!, [])
        guard adaptor.append(pb!, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps))) else {
          throw writer.error ?? RenderError("append")
        }
        f += 1
        fed = true
        if f == frames { vIn.markAsFinished() }
      }
      if pos < n, aIn.isReadyForMoreMediaData {
        let k = min(4800, n - pos)
        var bb: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: k * 4, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: k * 4, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &bb)
        samples[pos..<pos + k].withUnsafeBytes {
          _ = CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: bb!, offsetIntoDestination: 0, dataLength: k * 4)
        }
        var sb: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: bb!, formatDescription: fmt!, sampleCount: k, presentationTimeStamp: CMTime(value: CMTimeValue(pos), timescale: CMTimeScale(sr)), packetDescriptions: nil, sampleBufferOut: &sb)
        guard aIn.append(sb!) else { throw writer.error ?? RenderError("audio append") }
        pos += k
        fed = true
        if pos == n { aIn.markAsFinished() }
      }
      if !fed { try await Task.sleep(for: .milliseconds(2)) }
    }
    await writer.finishWriting()
    if writer.status != .completed { throw writer.error ?? RenderError("writer didn't finish") }
  }

  static func greys(_ url: URL) throws -> [(t: Double, grey: Double)] {
    let asset = AVURLAsset(url: url)
    let track = asset.tracks(withMediaType: .video)[0]
    let reader = try AVAssetReader(asset: asset)
    let out = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    reader.add(out)
    reader.startReading()
    var got: [(Double, Double)] = []
    while let sb = out.copyNextSampleBuffer() {
      guard let pb = CMSampleBufferGetImageBuffer(sb) else { continue }
      CVPixelBufferLockBaseAddress(pb, .readOnly)
      let base = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self)
      let row = CVPixelBufferGetBytesPerRow(pb), w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
      let p = base + row * (h / 2) + 4 * (w / 2)
      got.append((CMSampleBufferGetPresentationTimeStamp(sb).seconds, (Double(p[0]) + Double(p[1]) + Double(p[2])) / 3))
      CVPixelBufferUnlockBaseAddress(pb, .readOnly)
    }
    return got
  }

  static func reference(_ clip: URL, dir: URL) async throws -> [(t: Double, grey: Double)] {
    let data = Data(#"{"format":{"width":64,"height":64,"fps":30},"pieces":[{"clip":"c","in":0,"out":2}]}"#.utf8)
    let doc = try JSONDecoder().decode(EditDocument.self, from: data)
    let out = dir.appendingPathComponent("reference.mp4")
    var o = RenderOptions()
    o.audio = false
    _ = try await Renderer(doc, media: ["c": clip]).render(to: out, options: o)
    let g = try greys(out)
    #expect(g.count == frames)
    return g
  }

  static func frame(ofGrey g: Double, in reference: [(t: Double, grey: Double)]) -> Int {
    reference.indices.min { abs(reference[$0].grey - g) < abs(reference[$1].grey - g) }!
  }
}

enum BeatMarksTests {
  static let edit: [String: Any] = [
    "format": ["width": 180, "height": 320, "fps": 30],
    "pieces": [["clip": "c", "in": 1.0, "out": 5.0], ["clip": "c", "in": 6.0, "out": 9.0]],
  ]
  static let lengths = ["c": 12.0, "d": 12.0]
  static func near(_ a: [Double], _ b: [Double], _ e: Double = 1e-3) -> Bool {
    a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) <= e }
  }

  static func clickGrid(bpm: Double, lead: Double, seconds: Double) throws -> BeatGrid {
    let sr = 22_050.0
    var clicks = [Float](repeating: 0, count: Int(seconds * sr))
    var t = lead
    while t < seconds - 0.2 {
      let a = Int(t * sr)
      for k in 0..<Int(0.12 * sr) where a + k < clicks.count {
        let u = Double(k) / sr
        clicks[a + k] += Float(0.8 * exp(-u * 30) * sin(2 * .pi * (60 + 120 * exp(-u * 40)) * u))
      }
      t += 60 / bpm
    }
    return try #require(Beats.analyze(clicks, sampleRate: sr))
  }
}

enum MotionBlurEditTests {
  static func writeBarClip(_ url: URL) async throws {
    let w = 180, h = 320, fps = 30
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vIn, sourcePixelBufferAttributes: [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
      kCVPixelBufferWidthKey as String: w,
      kCVPixelBufferHeightKey as String: h,
    ])
    vIn.expectsMediaDataInRealTime = false
    writer.add(vIn)
    guard writer.startWriting() else { throw writer.error ?? RenderError("writer failed") }
    writer.startSession(atSourceTime: .zero)
    for f in 0..<(2 * fps) {
      while !vIn.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
      var pb: CVPixelBuffer?
      CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
      CVPixelBufferLockBaseAddress(pb!, [])
      let ctx = CGContext(
        data: CVPixelBufferGetBaseAddress(pb!), width: w, height: h, bitsPerComponent: 8,
        bytesPerRow: CVPixelBufferGetBytesPerRow(pb!), space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
      )!
      ctx.setFillColor(CGColor(gray: 0.3, alpha: 1))
      ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
      ctx.setFillColor(CGColor(gray: 0.15, alpha: 1))
      ctx.fill(CGRect(x: 0, y: 140, width: w, height: 40))
      ctx.setFillColor(CGColor(gray: 1, alpha: 1))
      ctx.fill(CGRect(x: 20 + 2 * f, y: 0, width: 8, height: h))
      CVPixelBufferUnlockBaseAddress(pb!, [])
      guard adaptor.append(pb!, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps))) else {
        throw writer.error ?? RenderError("append failed")
      }
    }
    vIn.markAsFinished()
    await writer.finishWriting()
    if writer.status != .completed { throw writer.error ?? RenderError("writer didn't finish") }
  }

  static func frames(_ url: URL) async throws -> [[UInt8]] {
    let asset = AVURLAsset(url: url)
    let track = try await asset.loadTracks(withMediaType: .video).first!
    let reader = try AVAssetReader(asset: asset)
    let out = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    reader.add(out)
    reader.startReading()
    var all: [[UInt8]] = []
    while let sb = out.copyNextSampleBuffer(), let pb = CMSampleBufferGetImageBuffer(sb) {
      CVPixelBufferLockBaseAddress(pb, .readOnly)
      let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb), row = CVPixelBufferGetBytesPerRow(pb)
      let p = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self)
      all.append((0..<(w * h)).map { p[($0 / w) * row + ($0 % w) * 4 + 1] })
      CVPixelBufferUnlockBaseAddress(pb, .readOnly)
    }
    return all
  }

  static func meanDifference(_ a: [UInt8], _ b: [UInt8]) -> Double {
    zip(a, b).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(max(1, a.count))
  }

  static func steepness(_ f: [UInt8], row: Int = 60) -> Double {
    (1..<180).reduce(0.0) { s, x in
      let d = Double(f[row * 180 + x]) - Double(f[row * 180 + x - 1])
      return s + d * d
    }
  }
}

enum VelocityTests {
  static func apart(_ a: Velocity.Look, _ b: Velocity.Look) -> Double {
    let x = a.gain + a.lift + [a.blur, a.vblur, a.dx, a.dy, a.zoom, a.glow, a.glowMix]
    let y = b.gain + b.lift + [b.blur, b.vblur, b.dx, b.dy, b.zoom, b.glow, b.glowMix]
    return zip(x, y).map { abs($0 - $1) }.max()! + (a.fromBottom == b.fromBottom ? 0 : 1)
  }
}
