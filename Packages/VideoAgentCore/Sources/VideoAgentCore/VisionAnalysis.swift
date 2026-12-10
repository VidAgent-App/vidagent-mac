import Foundation
import AVFoundation
import CoreGraphics
import ImageIO
import Vision
import CoreML

func faceRequest() -> VNDetectFaceRectanglesRequest {
  let r = VNDetectFaceRectanglesRequest()
  #if targetEnvironment(simulator)
  if let cpu = MLComputeDevice.allComputeDevices.first(where: { if case .cpu = $0 { return true }; return false }) {
    r.setComputeDevice(cpu, for: .main)
  }
  #endif
  return r
}

public enum FaceTracker {
  /// Largest face every `step` seconds, in display pixels (top-left origin) of the full-size frame.
  /// Frames are decoded at `decodeMax` px for speed and the boxes scaled back up.
  /// `precheck`: look at that many frames spread over the stretch first; when none has a face, the full scan is skipped
  /// and the track says no face at every sample time (footage with no one in it: most B-roll). 0 always scans.
  public static func track(_ asset: AVAsset, displaySize: CGSize, step: Double = 0.25, t0: Double = 0, t1: Double? = nil,
                           decodeMax: Int = 960, extraRotation: Int = 0, precheck: Int = 0) async throws -> FaceTrack {
    let dur = try await asset.load(.duration).seconds
    let end = min(t1 ?? dur, dur)
    let times = Frames.sampleTimes(from: t0, to: end - 0.01, step: step, cap: 900)
    let step = times.count > 1 ? times[1] - times[0] : step
    let rotated = extraRotation % 180 != 0
    let W = Double(rotated ? displaySize.height : displaySize.width), H = Double(rotated ? displaySize.width : displaySize.height)
    if precheck > 0, times.count > precheck,
       await !seesAFace(asset, at: precheckTimes(from: t0, to: end, count: precheck), decodeMax: decodeMax, extraRotation: extraRotation) {
      return FaceTrack(step: r3(step), frameWidth: Int(W), frameHeight: Int(H), samples: times.map { FaceSample(t: r3($0)) })
    }
    var samples: [FaceSample] = []
    await Frames.each(Frames.generator(asset, maxSize: decodeMax), at: times) { t, img in
      let req = faceRequest()
      try? VNImageRequestHandler(cgImage: img, orientation: Orientation.cg(extraRotation), options: [:]).perform([req])
      if let f = (req.results ?? []).max(by: { $0.boundingBox.width * $0.boundingBox.height < $1.boundingBox.width * $1.boundingBox.height }) {
        let b = f.boundingBox
        samples.append(FaceSample(t: r3(t), x: r1(b.minX * W), y: r1((1 - b.maxY) * H), w: r1(b.width * W), h: r1(b.height * H)))
      } else {
        samples.append(FaceSample(t: r3(t)))
      }
    }
    return FaceTrack(step: r3(step), frameWidth: Int(W), frameHeight: Int(H), samples: samples.sorted { $0.t < $1.t })
  }

  /// The pre-check's frames: `count` spread evenly over the stretch, each in the middle of its share.
  public static func precheckTimes(from t0: Double, to t1: Double, count: Int) -> [Double] {
    guard count > 0, t1 > t0 else { return [] }
    return (0..<count).map { t0 + (t1 - t0) * (Double($0) + 0.5) / Double(count) }
  }

  /// Whether any of these frames has a face in it (the same detector and size as the full scan). A frame that can't be
  /// decoded counts as a face, so a clip that won't decode cleanly is scanned in full rather than written off.
  public static func seesAFace(_ asset: AVAsset, at times: [Double], decodeMax: Int = 960, extraRotation: Int = 0) async -> Bool {
    let frames = await Frames.images(Frames.generator(asset, maxSize: decodeMax), at: times)
    if frames.count < times.count { return true }
    for (_, img) in frames {
      let req = faceRequest()
      try? VNImageRequestHandler(cgImage: img, orientation: Orientation.cg(extraRotation), options: [:]).perform([req])
      if !(req.results ?? []).isEmpty { return true }
    }
    return false
  }

  static func r1(_ v: Double) -> Double { (v * 10).rounded() / 10 }
  static func r3(_ v: Double) -> Double { (v * 1000).rounded() / 1000 }
}

public enum Orientation {
  /// Extra clockwise rotation (0/90/180/270) as the Vision orientation that undoes it.
  public static func cg(_ extraCW: Int) -> CGImagePropertyOrientation {
    switch (extraCW % 360 + 360) % 360 { case 90: return .right; case 180: return .down; case 270: return .left; default: return .up }
  }

  /// Vision finds faces at any rotation, so "which rotation finds a face" can't catch a wrong tag. Instead we read
  /// the roll of the largest face in a few frames as displayed: an upright presenter rolls about 0°, footage whose
  /// tag is off by a quarter turn rolls about ±90°. Clips with no confident face keep the tag.
  public static func check(_ asset: AVAsset, taggedDegrees: Int, duration: Double) async -> OrientationCheck {
    let times = [0.2, 0.35, 0.5, 0.65, 0.8].map { $0 * duration }
    let frames = await Frames.images(Frames.generator(asset, maxSize: 640, tolerance: 0.5), at: times)
    var rolls: [Double] = []
    for (_, img) in frames {
      let req = faceRequest()
      try? VNImageRequestHandler(cgImage: img, options: [:]).perform([req])
      let faces = (req.results ?? []).filter { $0.confidence > 0.6 && $0.boundingBox.width > 0.04 }
      if let f = faces.max(by: { $0.boundingBox.width < $1.boundingBox.width }), let r = f.roll?.doubleValue {
        rolls.append(r * 180 / .pi)
      }
    }
    // quarter turns needed to stand the face up, by majority vote
    var votes: [Int: Int] = [:]
    for r in rolls { votes[((Int((r / 90).rounded()) * 90) % 360 + 360) % 360, default: 0] += 1 }
    var suggestion = 0
    if let best = votes.max(by: { $0.value < $1.value }), best.value * 2 > rolls.count, rolls.count >= 2 { suggestion = best.key }
    return OrientationCheck(taggedDegrees: taggedDegrees, faceRollsDegrees: rolls.map { ($0 * 10).rounded() / 10 },
                            suggestedExtraRotation: suggestion)
  }
}

public enum LabelReader {
  /// OCR on the sharpest few frames of a clip: candidates every `every` seconds, best `count` kept at least
  /// `minGap` seconds apart, each read at full resolution with per-word quads.
  public static func read(_ asset: AVAsset, duration: Double, every: Double = 0.5, count: Int = 3, minGap: Double = 1.5,
                          extraRotation: Int = 0) async -> [LabelFrame] {
    var cand: [(Double, Double)] = []
    await Frames.each(Frames.generator(asset, maxSize: 640, tolerance: 0.1), at: Frames.sampleTimes(from: 0.2, to: duration - 0.1, step: every, cap: 400)) { t, img in
      cand.append((t, Frames.sharpness(img)))
    }
    let scored = cand.sorted { $0.1 > $1.1 }
    var picked: [(Double, Double)] = []
    for s in scored where picked.count < count && !picked.contains(where: { abs($0.0 - s.0) < minGap }) { picked.append(s) }
    picked.sort { $0.0 < $1.0 }
    let full = await Frames.images(Frames.generator(asset, tolerance: 1.0 / 60), at: picked.map(\.0))
    var out: [LabelFrame] = []
    for (t, img) in full {
      let sharp = picked.first { abs($0.0 - t) < 0.01 }?.1 ?? 0
      out.append(ocr(img, t: t, sharpness: sharp, extraRotation: extraRotation))
    }
    return out
  }

  public static func ocr(_ img: CGImage, t: Double = 0, sharpness: Double = 0, extraRotation: Int = 0) -> LabelFrame {
    let rotated = extraRotation % 180 != 0
    let W = Double(rotated ? img.height : img.width), H = Double(rotated ? img.width : img.height)
    let req = VNRecognizeTextRequest()
    req.recognitionLevel = .accurate
    req.usesLanguageCorrection = false
    try? VNImageRequestHandler(cgImage: img, orientation: Orientation.cg(extraRotation), options: [:]).perform([req])
    var words: [OCRWord] = []
    func px(_ p: CGPoint) -> [Double] { [(Double(p.x) * W).rounded(), ((1 - Double(p.y)) * H).rounded()] }
    for (li, obs) in (req.results ?? []).enumerated() {
      guard let cand = obs.topCandidates(1).first else { continue }
      let s = cand.string
      s.enumerateSubstrings(in: s.startIndex..<s.endIndex, options: .byWords) { sub, range, _, _ in
        guard let sub, let box = try? cand.boundingBox(for: range) else { return }
        words.append(OCRWord(w: sub, line: li, conf: cand.confidence, tl: px(box.topLeft), tr: px(box.topRight), bl: px(box.bottomLeft), br: px(box.bottomRight)))
      }
    }
    return LabelFrame(t: (t * 1000).rounded() / 1000, sharpness: sharpness.rounded(), width: Int(W), height: Int(H), words: words)
  }
}
