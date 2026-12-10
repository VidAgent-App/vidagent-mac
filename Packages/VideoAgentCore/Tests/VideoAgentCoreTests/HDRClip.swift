// An HDR test clip, made when a test asks for it: what an iPhone records by default (HLG, Rec.2020, 10-bit HEVC), with
// patches whose stored values are known, some of them above SDR white. Nothing here is a file in the repo.
import Foundation
import AVFoundation
import CoreVideo
import VideoToolbox
@testable import VideoAgentCore

enum HDRClip {
  static let width = 320, height = 180
  /// The top row, left to right: greys by their HLG signal (0…1). 0.75 is HLG's reference white (what a white sheet of
  /// paper is filmed at); above it are highlights an SDR video has no room for.
  static let greys: [Double] = [0.0, 0.2, 0.38, 0.5, 0.625, 0.75, 0.875, 1.0]
  /// The bottom row: colours, as HLG signals in Rec.2020 (R, G, B). The last four are brighter than reference white.
  static let colours: [(name: String, rgb: [Double])] = [
    ("red", [0.75, 0.2, 0.2]), ("green", [0.2, 0.75, 0.2]), ("blue", [0.2, 0.2, 0.75]), ("skin", [0.62, 0.5, 0.42]),
    ("bright sky", [0.7, 0.85, 1.0]), ("bright orange", [1.0, 0.8, 0.45]), ("bright red", [1.0, 0.3, 0.3]), ("bright yellow", [1.0, 1.0, 0.4]),
  ]
  static let patch = width / greys.count          // 40 px wide, each row 90 px tall
  /// The middle of a patch, in pixels from the top left (a frame of `scale` times the clip's size).
  static func centre(_ column: Int, bottomRow: Bool, scale: Double = 1) -> (x: Int, y: Int) {
    (Int((Double(column * patch + patch / 2)) * scale), Int(Double(bottomRow ? height * 3 / 4 : height / 4) * scale))
  }

  /// HLG's curve: scene light (0…1) to its signal, and back.
  static func signal(_ light: Double) -> Double {
    let a = 0.17883277, b = 1 - 4 * a, c = 0.5 - a * log(4 * a)
    return light <= 1 / 12 ? (3 * light).squareRoot() : a * log(12 * light - b) + c
  }
  static func light(_ signal: Double) -> Double {
    let a = 0.17883277, b = 1 - 4 * a, c = 0.5 - a * log(4 * a)
    return signal <= 0.5 ? signal * signal / 3 : (exp((signal - c) / a) + b) / 12
  }

  enum Kind { case hlg, pq, sdr }

  /// Writes the patches as `seconds` of 30 fps HLG (or PQ, the other HDR curve). `.sdr` writes the same stored values
  /// as an ordinary Rec.709 8-bit H.264 clip instead (the tags and depth differ, nothing else): HDR left untreated.
  /// `turned`: filmed upright on a phone, the frames stored on their side with a quarter turn to play them by.
  /// `proRes`: an HDR clip as ProRes 422 HQ (what an iPhone films ProRes HDR as) instead of HEVC (HDR only).
  static func write(_ url: URL, seconds: Double = 1, kind: Kind = .hlg, turned: Bool = false, proRes: Bool = false) async throws {
    try? FileManager.default.removeItem(at: url)
    let w = width, h = height, hdr = kind != .sdr
    if proRes, !hdr { throw RenderError("HDRClip writes ProRes for an HDR clip only; .sdr is H.264") }
    let colour: [String: Any] = hdr
      ? [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
         AVVideoTransferFunctionKey: kind == .pq ? AVVideoTransferFunction_SMPTE_ST_2084_PQ : AVVideoTransferFunction_ITU_R_2100_HLG,
         AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020]
      : [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
         AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]
    let codec = hdr ? (proRes ? AVVideoCodecType.proRes422HQ : .hevc) : .h264
    var settings: [String: Any] = [AVVideoCodecKey: codec, AVVideoWidthKey: w, AVVideoHeightKey: h, AVVideoColorPropertiesKey: colour]
    if codec != .proRes422HQ {                       // (ProRes takes no bit rate, keyframes or profile)
      var compression: [String: Any] = [AVVideoAverageBitRateKey: 6_000_000, AVVideoMaxKeyFrameIntervalKey: 15]
      if hdr { compression[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel as String }
      settings[AVVideoCompressionPropertiesKey] = compression
    }
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
    if turned { input.transform = CGAffineTransform(rotationAngle: .pi / 2) }
    let format = hdr ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
      kCVPixelBufferPixelFormatTypeKey as String: format, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
    ])
    writer.add(input)
    guard writer.startWriting() else { throw writer.error ?? RenderError("writer failed") }
    writer.startSession(atSourceTime: .zero)
    // Y'CbCr from R'G'B' (the signal), with the matrix the file is tagged with, video range
    let (kr, kb) = hdr ? (0.2627, 0.0593) : (0.2126, 0.0722)
    func ycc(_ rgb: [Double]) -> (Double, Double, Double) {
      let y = kr * rgb[0] + (1 - kr - kb) * rgb[1] + kb * rgb[2]
      return (y, (rgb[2] - y) / (2 * (1 - kb)), (rgb[0] - y) / (2 * (1 - kr)))
    }
    let cells: [[(Double, Double, Double)]] = [greys.map { ycc([$0, $0, $0]) }, colours.map { ycc($0.rgb) }]
    for f in 0..<Int((seconds * 30).rounded()) {
      var waited = 0
      while !input.isReadyForMoreMediaData {     // (a writer that failed never gets ready: say so, don't hang)
        try await Task.sleep(for: .milliseconds(2)); waited += 1
        if waited > 5000 || writer.status == .failed { throw writer.error ?? RenderError("the encoder never took a frame") }
      }
      var pb: CVPixelBuffer?
      CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
      guard let buf = pb else { throw RenderError("no pixel buffer") }
      for (key, value) in [(kCVImageBufferColorPrimariesKey, colour[AVVideoColorPrimariesKey]!), (kCVImageBufferTransferFunctionKey, colour[AVVideoTransferFunctionKey]!),
                           (kCVImageBufferYCbCrMatrixKey, colour[AVVideoYCbCrMatrixKey]!)] {
        CVBufferSetAttachment(buf, key, value as! CFString, .shouldPropagate)
      }
      CVPixelBufferLockBaseAddress(buf, [])
      let lumaRow = CVPixelBufferGetBytesPerRowOfPlane(buf, 0), chromaRow = CVPixelBufferGetBytesPerRowOfPlane(buf, 1)
      let luma = CVPixelBufferGetBaseAddressOfPlane(buf, 0)!, chroma = CVPixelBufferGetBaseAddressOfPlane(buf, 1)!
      for y in 0..<h {
        for x in 0..<w {
          let c = cells[y < h / 2 ? 0 : 1][min(greys.count - 1, x / patch)]
          if hdr {
            luma.storeBytes(of: UInt16((64 + 876 * c.0).rounded()) << 6, toByteOffset: y * lumaRow + x * 2, as: UInt16.self)
            if y % 2 == 0, x % 2 == 0 {
              chroma.storeBytes(of: UInt16((512 + 896 * c.1).rounded()) << 6, toByteOffset: (y / 2) * chromaRow + x * 2, as: UInt16.self)
              chroma.storeBytes(of: UInt16((512 + 896 * c.2).rounded()) << 6, toByteOffset: (y / 2) * chromaRow + x * 2 + 2, as: UInt16.self)
            }
          } else {
            luma.storeBytes(of: UInt8((16 + 219 * c.0).rounded()), toByteOffset: y * lumaRow + x, as: UInt8.self)
            if y % 2 == 0, x % 2 == 0 {
              chroma.storeBytes(of: UInt8((128 + 224 * c.1).rounded()), toByteOffset: (y / 2) * chromaRow + x, as: UInt8.self)
              chroma.storeBytes(of: UInt8((128 + 224 * c.2).rounded()), toByteOffset: (y / 2) * chromaRow + x + 1, as: UInt8.self)
            }
          }
        }
      }
      CVPixelBufferUnlockBaseAddress(buf, [])
      if !adaptor.append(buf, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: 30)) { throw writer.error ?? RenderError("append failed") }
    }
    input.markAsFinished()
    await writer.finishWriting()
    if writer.status != .completed { throw writer.error ?? RenderError("not completed") }
  }

  /// The picture the renderer reads from an HDR clip (its SDR Rec.709 frame at `t`), as an ordinary Rec.709 8-bit
  /// H.264 clip of the same length: what the HDR clip has to behave as through every tool.
  static func writeSDRPicture(of hdr: URL, at t: Double = 0.5, to url: URL, seconds: Double = 1) async throws {
    try? FileManager.default.removeItem(at: url)
    let asset = AVURLAsset(url: hdr)
    let read = try await SequentialReader.oneFrame(asset: asset, composition: try await SDRComposition.make(asset), at: t)
    let w = CVPixelBufferGetWidth(read), h = CVPixelBufferGetHeight(read)
    let colour = [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                  AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
      AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h, AVVideoColorPropertiesKey: colour,
      AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 12_000_000, AVVideoMaxKeyFrameIntervalKey: 15]])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
    writer.add(input)
    guard writer.startWriting() else { throw writer.error ?? RenderError("writer failed") }
    writer.startSession(atSourceTime: .zero)
    CVPixelBufferLockBaseAddress(read, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(read, .readOnly) }
    for f in 0..<Int((seconds * 30).rounded()) {
      var waited = 0
      while !input.isReadyForMoreMediaData {     // (a writer that failed never gets ready: say so, don't hang)
        try await Task.sleep(for: .milliseconds(2)); waited += 1
        if waited > 5000 || writer.status == .failed { throw writer.error ?? RenderError("the encoder never took a frame") }
      }
      var pb: CVPixelBuffer?
      CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
      guard let buf = pb else { throw RenderError("no pixel buffer") }
      for (key, value) in [(kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2), (kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2),
                           (kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2)] {
        CVBufferSetAttachment(buf, key, value, .shouldPropagate)
      }
      CVPixelBufferLockBaseAddress(buf, [])
      let from = CVPixelBufferGetBaseAddress(read)!, to = CVPixelBufferGetBaseAddress(buf)!
      let fromRow = CVPixelBufferGetBytesPerRow(read), toRow = CVPixelBufferGetBytesPerRow(buf)
      for y in 0..<h { memcpy(to + y * toRow, from + y * fromRow, w * 4) }
      CVPixelBufferUnlockBaseAddress(buf, [])
      if !adaptor.append(buf, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: 30)) { throw writer.error ?? RenderError("append failed") }
    }
    input.markAsFinished()
    await writer.finishWriting()
    if writer.status != .completed { throw writer.error ?? RenderError("not completed") }
  }

  /// A clip's colour tags and depth, as its file says: (primaries, transfer, matrix, bits per channel, HDR).
  static func tags(_ url: URL) async throws -> (primaries: String, transfer: String, matrix: String, bits: Int, hdr: Bool) {
    let track = try await AVURLAsset(url: url).loadTracks(withMediaType: .video).first!
    let desc = try await track.load(.formatDescriptions).first!
    let ext = CMFormatDescriptionGetExtensions(desc) as? [String: Any] ?? [:]
    return (ext[kCMFormatDescriptionExtension_ColorPrimaries as String] as? String ?? "", ext[kCMFormatDescriptionExtension_TransferFunction as String] as? String ?? "",
            ext[kCMFormatDescriptionExtension_YCbCrMatrix as String] as? String ?? "", ext[kCMFormatDescriptionExtension_BitsPerComponent as String] as? Int ?? 8,
            try await track.load(.mediaCharacteristics).contains(.containsHDRVideo))
  }
}
