// Remove BG's tracked cut-out, when the tracker's (EdgeTAMTracker) and the edge model's (EdgeMatte) files are both
// downloaded: Apple's cut-out of the first frame says what the subject is, the tracker follows that one subject
// through the clip, and the edge model draws each frame's edge from the tracker's shape.
//
// - Apple's cut-out of a frame stands in, and starts the tracker again from what it finds, on the first frame, after a
//   cut (the picture changes all at once), and wherever the tracker has lost the subject or the subject has gone; when
//   Apple finds nothing either, the frame is cut out empty, as Apple's would be.
// - Person only: Apple's cut-out times Vision's person mask, so the tracker follows the person and not what they hold.
// - Frames go in at the edge model's size (1024 on the long side), and masks come out at the quality's size.
// - Above 30 frames a second, 30 a second are cut out (as the other paths); the masks are looked up by time.
// - The tracker and the edge model each hold one frame at a time, so a long clip takes no more memory than a short
//   one; the edge model works on one frame while the tracker reads the next.
import Foundation
import Accelerate
import AVFoundation
import CoreImage

extension CutoutMaker {
  /// Writes the masks for `from`…`to` the tracked way and returns how many it wrote; nil, having written nothing, when
  /// the tracker's or the edge model's files aren't there (the caller cuts out as before). `natural` and `turn` are the
  /// track's size and its turn with the edit's; `w × h` is the masks' size.
  static func makeTracked(asset: AVURLAsset, track: AVAssetTrack, from: Double, to: Double, natural: CGSize, turn: CGAffineTransform,
                          w: Int, h: Int, decimateStep: Double?, person: Bool, writer: MaskFile.Writer,
                          onPartial: (@Sendable (MaskFile.Index) -> Void)?, progress: (@Sendable (Double) -> Void)?) async throws -> Int? {
    guard EdgeTAMTracker.isAvailable else { return nil }
    // the frame upright, at the edge model's size for it
    let r = CGRect(origin: .zero, size: natural).applying(turn)
    let uw = abs(r.width), uh = abs(r.height)
    guard uw >= 2, uh >= 2, let matter = EdgeMatte.Matter(width: Int(uw.rounded()), height: Int(uh.rounded())) else { return nil }
    let fw = matter.w, fh = matter.h
    let upright = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: natural.height)
      .concatenating(turn).concatenating(CGAffineTransform(translationX: -r.minX, y: -r.minY))
      .concatenating(CGAffineTransform(scaleX: CGFloat(fw) / uw, y: CGFloat(fh) / uh))
      .concatenating(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(fh)))
    let frame = CGRect(x: 0, y: 0, width: fw, height: fh)
    let plainUpright = turn.isIdentity
    let ctx = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
    let pool = makePool(w: fw, h: fh, minCount: 3)

    let reader = try AVAssetReader(asset: asset)
    reader.timeRange = CMTimeRange(start: CMTime(seconds: max(0, from), preferredTimescale: 600), end: CMTime(seconds: to, preferredTimescale: 600))
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    output.alwaysCopiesSampleData = false
    reader.add(output)
    guard reader.startReading() else { throw reader.error ?? RenderError("couldn't read the clip") }

    // a small picture of each frame, to see a cut by
    let lw = 64, lh = max(1, Int((64 * Double(fh) / Double(fw)).rounded()))
    var follower: EdgeTAMTracker.Follower?
    var trackerFailed = false
    // the last frame and its shape, and the last few shapes' areas, to see a shape fall apart by
    var last: (picture: CVPixelBuffer, shape: [UInt8])?
    var areas: [Int] = [], retryWait = 0
    var lastLuma: [UInt8]?, lastTime: Double?
    var pending: Task<TrackedFrame, Never>?
    var written = 0

    func write(_ done: TrackedFrame) throws {
      try writer.add(done.mask, time: done.time)
      written += 1
      if let onPartial, written == 3 || written == 12 || (written > 12 && written % 40 == 0), let snap = writer.flushSnapshot() {
        onPartial(snap)
      }
      progress?(min(1, (done.time - from) / max(0.01, to - from)))
    }

    do {
      while true {
        try Task.checkCancellation()
        var reachedEnd = false
        let next: (t: Double, pb: CVPixelBuffer)? = autoreleasepool {
          guard let sb = output.copyNextSampleBuffer() else { reachedEnd = true; return nil }
          guard let pb = CMSampleBufferGetImageBuffer(sb) else { return nil }
          let t = CMSampleBufferGetPresentationTimeStamp(sb).seconds
          if let step = decimateStep, let prev = lastTime, t - prev < step, t < to - 0.04 { return nil }
          guard let up = prepareUpright(pb, w: fw, h: fh, plainUpright: plainUpright, upright: upright, frame: frame, pool: pool, ctx: ctx) else { return nil }
          lastTime = t
          return (t, up)
        }
        if reachedEnd { break }
        guard let next else { continue }
        let t = next.t, pb = next.pb

        let luma = fastLuma(pb, w: lw, h: lh)
        let cut = lastLuma.map { meanLumaDelta($0, luma) >= 18 } ?? false
        lastLuma = luma
        if cut { follower = nil }
        var shape: [UInt8]?
        if let f = follower {
          do {
            shape = try f.next(pb)
            if retryWait > 0 {
              retryWait -= 1
            } else if let s = shape, let last, !areas.isEmpty, Double(area(s)) < 0.8 * Double(areas.sorted()[areas.count / 2]),
                      let again = try EdgeTAMTracker.Follower(frame: last.picture, shape: last.shape, w: fw, h: fh),
                      let retried = try again.next(pb) {
              // A fifth of the subject gone at once, and the tracker hasn't lost it: it may have taken one part for the
              // whole (the people at a table without the table and the glasses they hold up). Started again from the
              // last frame's shape, on that frame, it's asked once more. When that gives the subject back, the new
              // start goes on; when it agrees (the subject really is going), the first answer stands, with its memory,
              // and it isn't asked again for half a second.
              if Double(area(retried)) > 1.1 * Double(area(s)) {
                follower = again
                shape = retried
                areas = []
              } else {
                retryWait = 15
              }
            }
          } catch is CancellationError { throw CancellationError() } catch { trackerFailed = true; shape = nil }
          if shape == nil { follower = nil }
        }
        if shape == nil {
          // Apple's cut-out of this frame, and the tracker started again from it
          var apple = foreground(pb: pb, w: fw, h: fh)
          if person, let people = personMask(pb: pb, side: fw, h: fh) {
            for i in apple.indices { apple[i] = UInt8((UInt16(apple[i]) * UInt16(people[i]) + 127) / 255) }
          }
          if !trackerFailed {
            do { follower = try EdgeTAMTracker.Follower(frame: pb, shape: apple, w: fw, h: fh) }
            catch is CancellationError { throw CancellationError() } catch { trackerFailed = true }
          }
          shape = apple
          areas = []
        }
        areas.append(area(shape!))
        if areas.count > 6 { areas.removeFirst() }
        last = (pb, shape!)

        // the edge model on this frame while the tracker reads the next (one at a time: it keeps its buffers)
        if let pending { try write(await pending.value) }
        let job = TrackedJob(matter: matter, picture: pb, shape: shape!, time: t, w: w, h: h)
        pending = Task.detached(priority: .userInitiated) { job.run() }
      }
      if let pending { try write(await pending.value) }
      pending = nil
    } catch {
      _ = await pending?.value
      throw error
    }
    if reader.status == .failed { throw reader.error ?? RenderError("couldn't read the clip") }
    return written
  }
}

/// How much of a mask is kept (above 127).
private func area(_ m: [UInt8]) -> Int {
  m.withUnsafeBufferPointer { p in var n = 0; for v in p where v > 127 { n += 1 }; return n }
}

/// Mean absolute pixel difference (0…255) between two same-size grayscale frames, for scene-cut detection.
private func meanLumaDelta(_ a: [UInt8], _ b: [UInt8]) -> Double {
  let n = min(a.count, b.count)
  guard n > 0 else { return 0 }
  var sum = 0
  a.withUnsafeBufferPointer { ap in
    b.withUnsafeBufferPointer { bp in
      for i in 0..<n { sum += abs(Int(ap[i]) - Int(bp[i])) }
    }
  }
  return Double(sum) / Double(n)
}

/// One frame's mask, at the masks' size.
struct TrackedFrame: Sendable {
  let mask: [UInt8]
  let time: Double
}

/// One frame for the edge model: its picture and the subject's shape at the edge model's size, to a mask at `w × h`.
private struct TrackedJob: @unchecked Sendable {
  let matter: EdgeMatte.Matter
  let picture: CVPixelBuffer
  let shape: [UInt8]
  let time: Double
  let w: Int, h: Int

  func run() -> TrackedFrame {
    let fw = matter.w, fh = matter.h
    // (the shape itself if the model fails on a frame)
    var alpha = autoreleasepool { matter.matte(picture, shape: shape) } ?? shape
    var out: [UInt8]
    if fw == w && fh == h {
      out = alpha
    } else {
      out = [UInt8](repeating: 0, count: w * h)
      let ok = alpha.withUnsafeMutableBytes { a in
        out.withUnsafeMutableBytes { o in
          var src = vImage_Buffer(data: a.baseAddress, height: vImagePixelCount(fh), width: vImagePixelCount(fw), rowBytes: fw)
          var dst = vImage_Buffer(data: o.baseAddress, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w)
          return vImageScale_Planar8(&src, &dst, nil, vImage_Flags(kvImageEdgeExtend)) == kvImageNoError
        }
      }
      if !ok { for y in 0..<h { for x in 0..<w { out[y * w + x] = alpha[min(fh - 1, y * fh / h) * fw + min(fw - 1, x * fw / w)] } } }
    }
    Cutout.holdEdges(&out, w: w, h: h)
    return TrackedFrame(mask: out, time: time)
  }
}
