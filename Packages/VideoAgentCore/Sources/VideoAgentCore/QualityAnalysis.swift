// Stabilize's and Remove flickers' one look at a clip: every frame of a source range read small, how far the picture
// moved and turned from the frame before (the median of Vision's optical flow) and how bright it is. Kept in the
// piece's Quality (motion, spin, light), so the render only moves, turns and brightens frames.
import Foundation
import AVFoundation
import CoreImage
import Vision

public enum QualityAnalysis {
  public struct Result: Sendable {
    /// [start, step, x0, y0, x1, y1…]: where the picture had drifted to, a share of the upright frame, x right, y down.
    public let motion: [Double]
    /// [start, step, a0, a1…]: how far the picture had turned, radians clockwise (upright).
    public let spin: [Double]
    /// [start, step, l0, l1…]: each frame's brightness, 0…1 gamma-encoded.
    public let light: [Double]
  }

  /// How the camera moved between two frames, from their optical flow (`flow`: each spot's move from the earlier
  /// frame to the later, in its pixels): the median move (a share of the frame, x right, y down) and the median turn
  /// about the middle (radians clockwise), so whatever moves across less than half the picture is left out. nil past
  /// a sixth of the frame or about 6°: a cut or a wrong match, not the camera.
  static func cameraMove(_ flow: CVPixelBuffer) -> (x: CGFloat, y: CGFloat, turn: Double)? {
    CVPixelBufferLockBaseAddress(flow, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(flow, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(flow) else { return nil }
    let w = CVPixelBufferGetWidth(flow), h = CVPixelBufferGetHeight(flow), row = CVPixelBufferGetBytesPerRow(flow)
    var us: [Float] = [], vs: [Float] = [], spots: [(x: Float, y: Float, u: Float, v: Float)] = []
    let step = max(2, min(w, h) / 48)
    for yy in Swift.stride(from: step / 2, to: h, by: step) {
      let line = (base + yy * row).assumingMemoryBound(to: Float.self)
      for xx in Swift.stride(from: step / 2, to: w, by: step) {
        let u = line[xx * 2], v = line[xx * 2 + 1]
        guard u.isFinite, v.isFinite else { continue }
        us.append(u); vs.append(v); spots.append((Float(xx) - Float(w) / 2, Float(yy) - Float(h) / 2, u, v))
      }
    }
    guard us.count > 16 else { return nil }
    func median(_ a: [Float]) -> Float { let s = a.sorted(); return s[s.count / 2] }
    let mu = median(us), mv = median(vs)
    // the turn: each spot's move around the middle, less the shift (clockwise in y-down pixels: u = -θy, v = θx),
    // from spots away from the middle
    let far = Float(min(w, h)) * 0.2
    let turns = spots.compactMap { s -> Float? in
      let r2 = s.x * s.x + s.y * s.y
      return r2 > far * far ? ((s.v - mv) * s.x - (s.u - mu) * s.y) / r2 : nil
    }
    let turn = turns.count > 8 ? Double(median(turns)) : 0
    guard abs(mu) < Float(w) / 6, abs(mv) < Float(h) / 6, abs(turn) < 0.1 else { return nil }
    return (CGFloat(mu) / CGFloat(w), CGFloat(mv) / CGFloat(h), turn)
  }

  /// Reads the clip from `from` to `to` (source seconds); `rotate` is the edit's extra turn for it, degrees clockwise.
  /// `progress` hears 0…1.
  public static func analyse(_ url: URL, from: Double, to: Double, rotate: Int = 0,
                             progress: (@Sendable (Double) -> Void)? = nil) async throws -> Result {
    let asset = AVURLAsset(url: url)
    guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw RenderError("no video in the clip") }
    let (natural, xf, fps) = try await track.load(.naturalSize, .preferredTransform, .nominalFrameRate)
    let step = 1 / Double(fps > 1 ? fps : 30)
    // small frames are plenty to see the camera move: 256 on the long side
    let side = 256.0, s = side / max(1, max(natural.width, natural.height))
    let w = Int((natural.width * s).rounded()), h = Int((natural.height * s).rounded())
    let reader = try AVAssetReader(asset: asset)
    reader.timeRange = CMTimeRange(start: CMTime(seconds: max(0, from), preferredTimescale: 600), end: CMTime(seconds: to, preferredTimescale: 600))
    let out = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    out.alwaysCopiesSampleData = false
    reader.add(out)
    guard reader.startReading() else { throw reader.error ?? RenderError("couldn't read the clip") }
    // the upright frame's directions: the track's own turn, then the edit's
    let turn = xf.concatenating(CGAffineTransform(rotationAngle: CGFloat(rotate) * .pi / 180))
    let upright = CGRect(origin: .zero, size: natural).applying(turn)
    let ctx = CIContext(options: [.workingColorSpace: NSNull()])
    var prev: CVPixelBuffer?
    var x = 0.0, y = 0.0, angle = 0.0, start: Double?, second: Double?
    var lastMove: (x: CGFloat, y: CGFloat, turn: Double)?
    var motion: [Double] = [], light: [Double] = [], spin: [Double] = []
    // a mirrored turn (the front camera's) turns the other way
    let mirrored = turn.a * turn.d - turn.b * turn.c < 0
    var smallPool: CVPixelBufferPool?
    CVPixelBufferPoolCreate(nil, nil, [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey: w,
                                       kCVPixelBufferHeightKey: h, kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &smallPool)
    while let sb = out.copyNextSampleBuffer() {
      try Task.checkCancellation()
      guard let pb = CMSampleBufferGetImageBuffer(sb) else { continue }
      let t = CMSampleBufferGetPresentationTimeStamp(sb).seconds
      // the reader gives the first frame the range's start as its time, though it began up to a frame earlier
      // (29.97 fps clips: every time a frame late): the second frame's time, less a frame, is the first's
      if start == nil { start = t } else if second == nil { second = t }
      let img = CIImage(cvPixelBuffer: pb).transformed(by: CGAffineTransform(scaleX: s, y: s))
      var small: CVPixelBuffer?
      if let smallPool { CVPixelBufferPoolCreatePixelBuffer(nil, smallPool, &small) }
      guard let small else { continue }
      ctx.render(img, to: small)
      // brightness: the small frame's mean (Rec. 709 weights)
      CVPixelBufferLockBaseAddress(small, .readOnly)
      let row = CVPixelBufferGetBytesPerRow(small)
      if let base = CVPixelBufferGetBaseAddress(small) {
        let p = base.assumingMemoryBound(to: UInt8.self)
        var sum = 0.0
        for yy in Swift.stride(from: 0, to: h, by: 2) {
          for xx in Swift.stride(from: 0, to: w, by: 2) {
            let o = yy * row + xx * 4         // BGRA
            sum += 0.0722 * Double(p[o]) + 0.7152 * Double(p[o + 1]) + 0.2126 * Double(p[o + 2])
          }
        }
        light.append(sum / Double(((h + 1) / 2) * ((w + 1) / 2)) / 255)
      }
      CVPixelBufferUnlockBaseAddress(small, .readOnly)
      // movement since the frame before: Vision's optical flow (how each spot moved) and its median, so a hand or
      // a product moving across the shot doesn't count as the camera (one whole-frame match followed them)
      if let prev {
        let req = VNGenerateOpticalFlowRequest(targetedCVPixelBuffer: small)
        // the most accurate flow: at .medium a turn of a fraction of a pixel a frame reads about 30 % short (0.4° a frame
        // at 256 px measured as 0.28°), and a shake's wobble with it; .veryHigh costs about the same here
        req.computationAccuracy = .veryHigh
        req.outputPixelFormat = kCVPixelFormatType_TwoComponent32Float
        try? VNImageRequestHandler(cvPixelBuffer: prev).perform([req])
        // no flow (Vision busy or failing): the move before again, so the drift doesn't lose a frame's worth; a cut
        // or a wrong match (cameraMove nil): none
        let flow = req.results?.first?.pixelBuffer
        if let move = flow.map(cameraMove) ?? lastMove {
          lastMove = move
          // the raw frame's directions (x right, y down) to the upright frame's, by the track's turn
          let r = CGPoint(x: move.x * natural.width, y: move.y * natural.height)
            .applying(CGAffineTransform(a: turn.a, b: turn.b, c: turn.c, d: turn.d, tx: 0, ty: 0))
          x += Double(r.x / abs(upright.width)); y += Double(r.y / abs(upright.height))
          angle += mirrored ? -move.turn : move.turn
        } else if flow != nil { lastMove = nil }
      }
      motion.append(contentsOf: [(x * 10000).rounded() / 10000, (y * 10000).rounded() / 10000])
      spin.append((angle * 100000).rounded() / 100000)
      prev = small
      progress?(min(1, (t - from) / max(0.01, to - from)))
    }
    if reader.status == .failed { throw reader.error ?? RenderError("couldn't read the clip") }
    let t0 = ((second.map { $0 - step } ?? start ?? from) * 1000).rounded() / 1000, st = (step * 100000).rounded() / 100000
    return Result(motion: [t0, st] + motion, spin: [t0, st] + spin, light: [t0, st] + light.map { ($0 * 1000).rounded() / 1000 })
  }
}
