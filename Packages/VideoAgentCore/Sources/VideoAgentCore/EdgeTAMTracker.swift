// On-device arbitrary-object segmentation and frame-by-frame video tracking powered by Meta's EdgeTAM (Apache 2.0)
// converted to four compiled Core ML models (EdgeTAMImageEncoder, EdgeTAMInitializer, EdgeTAMMemoryEncoder,
// EdgeTAMPropagator).
//
// How it fits into Custom removal › Smart:
// - Single-frame Smart selection (`segment`): encodes the paused frame once (cached across consecutive strokes on the
//   same frame) and runs `EdgeTAMInitializer` from points sampled along the user's tap or scribble, cleanly isolating
//   any object (people, pets, vehicles, props, clothing, handheld items) for live outline preview before Apply.
// - Clip-wide tracking (`track`): seeds `EdgeTAMMemoryEncoder` (`binarize = 1`) from the user's exact confirmed outline
//   on frame `start` plus an interior-point appearance pointer from `EdgeTAMInitializer`, then propagates forward and
//   backward through the clip with a 7-slot temporal memory bank (`slot 0` conditioning, `slot 6` = t-1 … `slot 1` =
//   t-6) and 16-slot pointer bank. Occluded or exited frames (`object_score <= 0`) emit empty outlines (`[]`) without
//   polluting the memory bank so the object re-identifies cleanly when it returns.
// - Graceful fallback: whenever the optional model files are absent (offline before first download, or unit
//   tests without a model directory), `isAvailable` is `false` and callers fall back to Apple Vision / QuickBrush.
import Foundation
import Accelerate
import CoreGraphics
import CoreML
import CoreVideo

public enum EdgeTAMTracker {
  /// The four compiled Core ML model bundles expected inside the EdgeTAM model directory.
  public static let modelNames = [
    "EdgeTAMImageEncoder.mlmodelc",
    "EdgeTAMInitializer.mlmodelc",
    "EdgeTAMMemoryEncoder.mlmodelc",
    "EdgeTAMPropagator.mlmodelc",
  ]

  static let imageSide = 1024
  static let maskSide = 256
  static let memorySlots = 7       // slot 0 = conditioning frame, slots 6..1 = most recent (t-1) .. oldest (t-6)
  static let memoryTokens = 512
  static let memoryChannels = 64
  static let memorySlotCount = memoryTokens * memoryChannels
  static let pointerSlots = 16     // slot 0 = conditioning pointer, slots 1..15 = up to 15 recent pointers
  static let pointerChannels = 256
  static let maxPromptPoints = 8

  private static let providerLock = NSLock()
  nonisolated(unsafe) private static var _modelDirectoryProvider: (@Sendable () -> URL?)?

  /// App-supplied hook returning the verified local directory containing the four `.mlmodelc` bundles, or `nil` when
  /// not yet downloaded.
  public static var modelDirectoryProvider: (@Sendable () -> URL?)? {
    get { providerLock.withLock { _modelDirectoryProvider } }
    set { providerLock.withLock { _modelDirectoryProvider = newValue } }
  }

  /// Verified directory containing all four `.mlmodelc` bundles, or `nil` if unavailable.
  public static func modelDirectory(override: URL? = nil) -> URL? {
    guard let dir = override ?? modelDirectoryProvider?() else { return nil }
    let fm = FileManager.default
    for name in modelNames {
      var isDir: ObjCBool = false
      let path = dir.appendingPathComponent(name).path
      guard fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { return nil }
    }
    return dir
  }

  /// Whether EdgeTAM models are present and ready to run on this device.
  public static var isAvailable: Bool { modelDirectory() != nil }

  /// Releases loaded Core ML models and cached frame features (e.g. on memory warnings or when removing models).
  public static func unload() {
    Engine.shared.unload()
  }

  // MARK: - Single-frame smart selection

  /// Segments the object under `stroke` on `picture` using `EdgeTAMImageEncoder` + `EdgeTAMInitializer`.
  /// Returns a `picture.w × picture.h` boolean mask (rows top-first) or `nil` if models are unavailable or no confident
  /// object was found (signalling `QuickBrush` to fall back to Vision / colour growing).
  public static func segment(picture: QuickBrush.Picture, stroke: EditDocument.Stroke,
                             modelDirectory overrideDir: URL? = nil) -> [Bool]? {
    guard let dir = modelDirectory(override: overrideDir) else { return nil }
    let w = picture.w, h = picture.h
    guard w > 0, h > 0, picture.rgb.count == w * h * 3 else { return nil }
    let prompts = sampleStrokePoints(stroke.points, maxCount: maxPromptPoints)
    guard !prompts.isEmpty else { return nil }
    return Engine.shared.segment(picture: picture, points: prompts, stroke: stroke, from: dir)
  }

  // MARK: - Bidirectional video object tracking

  /// Tracks the user's confirmed outline on `frames[start]` forward and backward through `frames` using EdgeTAM's
  /// temporal memory bank. Returns one entry per frame (`nil` on `start` so the exact user outline is kept; `[]` on
  /// occluded/absent frames; smooth closed loops on present frames), or `nil` when EdgeTAM models are unavailable or
  /// cannot initialize. Propagates `CancellationError` immediately when the calling `Task` is cancelled.
  public static func track(frames: [(t: Double, buffer: CVPixelBuffer)], w: Int, h: Int, start: Int,
                           stroke: EditDocument.Stroke, modelDirectory overrideDir: URL? = nil,
                           progress: (@Sendable (Double) -> Void)? = nil) throws -> [[[[Double]]]?]? {
    guard let dir = modelDirectory(override: overrideDir),
          frames.indices.contains(start), w > 0, h > 0,
          stroke.erase != true, stroke.fill?.isEmpty == false else { return nil }
    return try Engine.shared.track(frames: frames, w: w, h: h, start: start, stroke: stroke, from: dir, progress: progress)
  }

  /// Constant-RAM streaming bidirectional tracking for long clips: processes frames one at a time via `streamForward`
  /// and `streamBackward` (wrapped in per-frame `autoreleasepool`s) instead of holding every `CVPixelBuffer` in RAM.
  public static func trackStreaming(
    startFrame: (t: Double, buffer: CVPixelBuffer),
    w: Int, h: Int,
    estimatedCount: Int,
    stroke: EditDocument.Stroke,
    modelDirectory overrideDir: URL? = nil,
    streamForward: ((Double, CVPixelBuffer) throws -> Void) throws -> Void,
    streamBackward: ((Double, CVPixelBuffer) throws -> Void) throws -> Void,
    progress: (@Sendable (Double) -> Void)? = nil
  ) throws -> (times: [Double], shapes: [[[[Double]]]?])? {
    guard let dir = modelDirectory(override: overrideDir),
          w > 0, h > 0,
          stroke.erase != true, stroke.fill?.isEmpty == false else { return nil }
    return try Engine.shared.trackStreaming(
      startFrame: startFrame, w: w, h: h, estimatedCount: estimatedCount,
      stroke: stroke, from: dir,
      streamForward: streamForward, streamBackward: streamBackward,
      progress: progress
    )
  }

  // MARK: - Following a whole subject (Remove BG's tracked cut-out)

  /// Follows a subject forward through a clip from its shape on one frame, a frame at a time, in constant memory: what
  /// Remove BG's tracked cut-out runs on (CutoutTracked.swift). Each `next` frame gives the subject's hard-edged shape at
  /// the size the follower started with (`w × h` bytes, 255 inside), or nil where the subject has gone or the tracker
  /// lost it. Not for more than one thread at a time.
  public final class Follower {
    let w: Int, h: Int
    private let state: Engine.FollowState

    /// Starts on `frame` (BGRA, any size) from `shape` (`w × h` bytes, kept above 127). Nil when the models aren't
    /// downloaded, don't load, or the shape is too small to follow.
    public init?(frame: CVPixelBuffer, shape: [UInt8], w: Int, h: Int, modelDirectory overrideDir: URL? = nil) throws {
      guard let dir = modelDirectory(override: overrideDir), w > 0, h > 0, shape.count == w * h,
            let state = try Engine.shared.startFollowing(frame: frame, shape: shape, w: w, h: h, from: dir) else { return nil }
      self.w = w; self.h = h; self.state = state
    }

    deinit { Engine.shared.stopFollowing() }

    /// The subject's shape on the next frame, or nil where it isn't there.
    public func next(_ frame: CVPixelBuffer) throws -> [UInt8]? {
      try Task.checkCancellation()
      guard let logits = try Engine.shared.follow(state, frame: frame) else { return nil }
      return EdgeTAMTracker.resampleLogitsToMask(logits, w: w, h: h).map { $0 ? 255 : 0 }
    }
  }

  // MARK: - Pure geometry, prompt sampling, and mask post-processing helpers (unit-tested)

  /// Samples up to `maxCount` evenly spaced normalized `(x, y)` points along a scribble polyline (clamped to `0…1`).
  static func sampleStrokePoints(_ raw: [[Double]], maxCount: Int = maxPromptPoints) -> [(Double, Double)] {
    let pts: [(Double, Double)] = raw.compactMap { q in
      guard q.count >= 2, q[0].isFinite, q[1].isFinite else { return nil }
      return (min(1, max(0, q[0])), min(1, max(0, q[1])))
    }
    guard !pts.isEmpty, maxCount > 0 else { return [] }
    if pts.count == 1 { return pts }
    // Deduplicate near-identical consecutive points and measure cumulative arc length.
    var clean: [(Double, Double)] = [pts[0]]
    var cum: [Double] = [0]
    for p in pts.dropFirst() {
      let prev = clean.last!
      let d = hypot(p.0 - prev.0, p.1 - prev.1)
      if d >= 1e-4 {
        clean.append(p)
        cum.append(cum.last! + d)
      }
    }
    if clean.count <= maxCount { return clean }
    let total = cum.last ?? 0
    guard total > 1e-6 else { return [clean[0]] }
    // Trim 5% off each tip when sampling many points so slightly sloppy start/end flicks stay inside the object.
    let lo = total * 0.05, hi = total * 0.95
    var out: [(Double, Double)] = []
    out.reserveCapacity(maxCount)
    for k in 0..<maxCount {
      let target = maxCount == 1 ? total * 0.5 : lo + (hi - lo) * Double(k) / Double(maxCount - 1)
      var idx = 1
      while idx < cum.count - 1 && cum[idx] < target { idx += 1 }
      let d0 = cum[idx - 1], d1 = cum[idx]
      let f = d1 > d0 ? (target - d0) / (d1 - d0) : 0
      let a = clean[idx - 1], b = clean[idx]
      out.append((a.0 + (b.0 - a.0) * f, a.1 + (b.1 - a.1) * f))
    }
    return out
  }

  /// Picks up to `maxCount` well-spaced interior positive points (`0…1`) inside a `w × h` binary mask (`> 127`),
  /// preferring eroded interior pixels away from edges via farthest-point sampling.
  static func sampleInteriorPoints(mask: [UInt8], w: Int, h: Int, maxCount: Int = 6) -> [(Double, Double)] {
    guard w > 0, h > 0, mask.count == w * h, maxCount > 0 else { return [] }
    let r = max(1, min(w, h) / 60)
    var interior: [(Int, Int)] = []
    var all: [(Int, Int)] = []
    for y in 0..<h {
      let row = y * w
      for x in 0..<w where mask[row + x] > 127 {
        all.append((x, y))
        if x >= r && x + r < w && y >= r && y + r < h
            && mask[row + x - r] > 127 && mask[row + x + r] > 127
            && mask[(y - r) * w + x] > 127 && mask[(y + r) * w + x] > 127 {
          interior.append((x, y))
        }
      }
    }
    let pool = interior.count >= 16 ? interior : all
    guard !pool.isEmpty else { return [] }
    // Thin pool to at most ~1200 candidates for instant farthest-point sampling.
    let strideStep = max(1, pool.count / 1200)
    let candidates = stride(from: 0, to: pool.count, by: strideStep).map { pool[$0] }
    // Start at the candidate nearest the mask centroid (so point 0 sits squarely in the body of the subject).
    var cx = 0.0, cy = 0.0
    for p in candidates { cx += Double(p.0); cy += Double(p.1) }
    cx /= Double(candidates.count); cy /= Double(candidates.count)
    let firstIdx = candidates.indices.min { a, b in
      let da = hypot(Double(candidates[a].0) - cx, Double(candidates[a].1) - cy)
      let db = hypot(Double(candidates[b].0) - cx, Double(candidates[b].1) - cy)
      return da < db
    } ?? 0
    var picked: [(Int, Int)] = [candidates[firstIdx]]
    var minDistSq = candidates.map { p -> Double in
      let dx = Double(p.0 - picked[0].0), dy = Double(p.1 - picked[0].1)
      return dx * dx + dy * dy
    }
    let targetCount = min(maxCount, candidates.count)
    while picked.count < targetCount {
      var bestIdx = -1, bestD = 0.0
      for i in candidates.indices where minDistSq[i] > bestD {
        bestD = minDistSq[i]; bestIdx = i
      }
      // Stop adding points if the remaining interior is tiny (within ~4% of frame short side).
      let minSpacing = Double(min(w, h)) * 0.04
      guard bestIdx >= 0, bestD >= minSpacing * minSpacing else { break }
      let chosen = candidates[bestIdx]
      picked.append(chosen)
      for i in candidates.indices {
        let dx = Double(candidates[i].0 - chosen.0), dy = Double(candidates[i].1 - chosen.1)
        let d2 = dx * dx + dy * dy
        if d2 < minDistSq[i] { minDistSq[i] = d2 }
      }
    }
    let W = Double(w), H = Double(h)
    return picked.map { ((Double($0.0) + 0.5) / W, (Double($0.1) + 0.5) / H) }
  }

  /// Downsamples a `w × h` byte mask (`> 127`) into `maskSide × maskSide` logits (`+10` inside, `-10` outside) using
  /// box-averaged coverage so thin limbs or props survive cleanly at `256 × 256`.
  static func maskBytesToLogits(_ bytes: [UInt8], w: Int, h: Int, side: Int = maskSide) -> [Float] {
    var out = [Float](repeating: -10, count: side * side)
    guard w > 0, h > 0, bytes.count == w * h else { return out }
    let sx = Double(w) / Double(side), sy = Double(h) / Double(side)
    bytes.withUnsafeBufferPointer { src in
      out.withUnsafeMutableBufferPointer { dst in
        for y in 0..<side {
          let y0 = max(0, min(h - 1, Int((Double(y) * sy).rounded(.down))))
          let y1 = max(y0 + 1, min(h, Int((Double(y + 1) * sy).rounded(.up))))
          for x in 0..<side {
            let x0 = max(0, min(w - 1, Int((Double(x) * sx).rounded(.down))))
            let x1 = max(x0 + 1, min(w, Int((Double(x + 1) * sx).rounded(.up))))
            var hits = 0, total = 0
            for yy in y0..<y1 {
              let row = yy * w
              for xx in x0..<x1 {
                if src[row + xx] > 127 { hits += 1 }
                total += 1
              }
            }
            dst[y * side + x] = hits * 2 >= total ? 10 : -10
          }
        }
      }
    }
    return out
  }

  /// Edge-preserving temporal smoothing over a 3-frame logit window `(prev, curr, next)`: averages `curr` with present
  /// adjacent frames only at pixels where adjacent logits agree closely (`|curr - neighbor| < maxDelta`), eliminating
  /// steady-edge flicker without smearing fast motion.
  static func smoothLogits(prev: [Float]?, curr: [Float], next: [Float]?, maxDelta: Float = 4.5) -> [Float] {
    guard prev != nil || next != nil else { return curr }
    let n = curr.count
    var out = curr
    out.withUnsafeMutableBufferPointer { dst in
      curr.withUnsafeBufferPointer { cBuf in
        let pOK = prev?.count == n
        let nOK = next?.count == n
        for i in 0..<n {
          let c = cBuf[i]
          // Only smooth near the decision boundary where small logit noise flips pixels on/off.
          if abs(c) > 6.0 { continue }
          var sum: Float = c * 2.0
          var weight: Float = 2.0
          if pOK, let p = prev?[i], abs(c - p) < maxDelta { sum += p; weight += 1.0 }
          if nOK, let q = next?[i], abs(c - q) < maxDelta { sum += q; weight += 1.0 }
          dst[i] = sum / weight
        }
      }
    }
    return out
  }

  /// Bilinearly resamples `side × side` logits to `w × h` and thresholds `> 0`.
  static func resampleLogitsToMask(_ logits: [Float], side: Int = maskSide, w: Int, h: Int) -> [Bool] {
    var out = [Bool](repeating: false, count: w * h)
    guard side > 0, w > 0, h > 0, logits.count == side * side else { return out }
    let sx = Double(side) / Double(w), sy = Double(side) / Double(h)
    logits.withUnsafeBufferPointer { src in
      out.withUnsafeMutableBufferPointer { dst in
        for y in 0..<h {
          let fy = (Double(y) + 0.5) * sy - 0.5
          let y0 = max(0, min(side - 1, Int(floor(fy))))
          let y1 = min(side - 1, y0 + 1)
          let wy = Float(max(0, min(1, fy - Double(y0))))
          let r0 = y0 * side, r1 = y1 * side
          let dstRow = y * w
          for x in 0..<w {
            let fx = (Double(x) + 0.5) * sx - 0.5
            let x0 = max(0, min(side - 1, Int(floor(fx))))
            let x1 = min(side - 1, x0 + 1)
            let wx = Float(max(0, min(1, fx - Double(x0))))
            let top = src[r0 + x0] * (1 - wx) + src[r0 + x1] * wx
            let bot = src[r1 + x0] * (1 - wx) + src[r1 + x1] * wx
            if top * (1 - wy) + bot * wy > 0 { dst[dstRow + x] = true }
          }
        }
      }
    }
    return out
  }

  /// Drops tiny disconnected foreground speckles (`< max(minPixels, largestComponent / 60)`) and fills tiny interior
  /// pinholes (`< max(8, totalArea / 120)`), returning `nil` if nothing remains.
  public static func cleanMask(_ raw: [Bool], w: Int, h: Int, minPixels: Int = 10) -> [Bool]? {
    let n = w * h
    guard n > 0, raw.count == n else { return nil }
    var visited = [Bool](repeating: false, count: n)
    var components: [[Int]] = []
    var stack: [Int] = []
    for i in 0..<n where raw[i] && !visited[i] {
      visited[i] = true
      stack.removeAll(keepingCapacity: true)
      stack.append(i)
      var comp: [Int] = []
      while let cur = stack.popLast() {
        comp.append(cur)
        let x = cur % w, y = cur / w
        if x > 0 && raw[cur - 1] && !visited[cur - 1] { visited[cur - 1] = true; stack.append(cur - 1) }
        if x + 1 < w && raw[cur + 1] && !visited[cur + 1] { visited[cur + 1] = true; stack.append(cur + 1) }
        if y > 0 && raw[cur - w] && !visited[cur - w] { visited[cur - w] = true; stack.append(cur - w) }
        if y + 1 < h && raw[cur + w] && !visited[cur + w] { visited[cur + w] = true; stack.append(cur + w) }
      }
      components.append(comp)
    }
    guard let largest = components.map(\.count).max(), largest >= minPixels else { return nil }
    let keepThreshold = max(minPixels, largest / 60)
    var out = [Bool](repeating: false, count: n)
    var total = 0
    for comp in components where comp.count >= keepThreshold {
      for idx in comp { out[idx] = true }
      total += comp.count
    }
    guard total >= minPixels else { return nil }
    QuickBrush.fillHoles(&out, w: w, h: h, under: max(8, total / 120))
    return out
  }

  /// Converts a `maskSide × maskSide` smoothed logit grid into clean normalized polygon loops (`[[[Double]]]`),
  /// returning `[]` when the object is absent or too small.
  static func logitsToLoops(_ logits: [Float], side: Int = maskSide, minPixels: Int = 10) -> [[[Double]]] {
    guard logits.count == side * side else { return [] }
    let raw = logits.map { $0 > 0 }
    guard let cleaned = cleanMask(raw, w: side, h: side, minPixels: minPixels),
          let loops = QuickBrush.loops(cleaned, w: side, h: side, least: 4, epsilon: 0.45, smooth: true) else {
      return []
    }
    return loops
  }

  /// Computes the memory-bank slot index (`1…6`) for the `age`-th most recent non-conditioning frame (`age = 0` is
  /// `t - 1` → slot `6`; `age = 5` is `t - 6` → slot `1`). Slot `0` is always reserved for the conditioning frame.
  static func recentMemorySlot(age: Int) -> Int? {
    guard age >= 0 && age < memorySlots - 1 else { return nil }
    return (memorySlots - 1) - age
  }

  // MARK: - Core ML runtime engine

  private final class Engine: @unchecked Sendable {
    static let shared = Engine()

    fileprivate struct Models {
      let directory: URL
      let imageEncoder: MLModel
      let initializer: MLModel
      let memoryEncoder: MLModel
      let propagator: MLModel
    }

    private struct CachedFeatures {
      let key: UInt64
      let features: MLFeatureValue
      let highRes0: MLFeatureValue
      let highRes1: MLFeatureValue
    }

    private let lock = NSLock()
    private var models: Models?
    private var cachedSingle: CachedFeatures?
    private var pixelBufferPool: CVPixelBufferPool?
    private var activeJobs = 0
    private var idleUnloadWork: DispatchWorkItem?
    private static let idleTTLSeconds: TimeInterval = 45

    private func beginJobLocked() {
      activeJobs += 1
      idleUnloadWork?.cancel()
      idleUnloadWork = nil
    }

    private func endJobLocked() {
      activeJobs = max(0, activeJobs - 1)
      if activeJobs == 0 { scheduleIdleUnloadLocked() }
    }

    private func scheduleIdleUnloadLocked() {
      idleUnloadWork?.cancel()
      guard activeJobs == 0 else {
        idleUnloadWork = nil
        return
      }
      let item = DispatchWorkItem { [weak self] in
        self?.unloadIfIdle()
      }
      idleUnloadWork = item
      DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + Self.idleTTLSeconds, execute: item)
    }

    private func unloadIfIdle() {
      lock.withLock {
        guard activeJobs == 0 else { return }
        idleUnloadWork = nil
        models = nil
        cachedSingle = nil
        pixelBufferPool = nil
      }
    }

    func unload() {
      lock.withLock {
        idleUnloadWork?.cancel()
        idleUnloadWork = nil
        models = nil
        cachedSingle = nil
        pixelBufferPool = nil
      }
    }

    private func loadModels(from dir: URL) throws -> Models {
      if let existing = models, existing.directory.standardizedFileURL == dir.standardizedFileURL {
        return existing
      }
      let cfg = MLModelConfiguration()
      // `.cpuAndGPU` avoids Neural Engine SDPA compilation regressions while sustaining ~30 fps on Apple
      // Silicon GPUs.
      cfg.computeUnits = .cpuAndGPU
      let enc = try MLModel(contentsOf: dir.appendingPathComponent(EdgeTAMTracker.modelNames[0]), configuration: cfg)
      let ini = try MLModel(contentsOf: dir.appendingPathComponent(EdgeTAMTracker.modelNames[1]), configuration: cfg)
      let mem = try MLModel(contentsOf: dir.appendingPathComponent(EdgeTAMTracker.modelNames[2]), configuration: cfg)
      let prop = try MLModel(contentsOf: dir.appendingPathComponent(EdgeTAMTracker.modelNames[3]), configuration: cfg)
      let loaded = Models(directory: dir, imageEncoder: enc, initializer: ini, memoryEncoder: mem, propagator: prop)
      models = loaded
      cachedSingle = nil
      return loaded
    }

    private func makePixelBuffer() -> CVPixelBuffer? {
      if pixelBufferPool == nil {
        let poolAttrs: [CFString: Any] = [kCVPixelBufferPoolMinimumBufferCountKey: 2]
        let bufAttrs: [CFString: Any] = [
          kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
          kCVPixelBufferWidthKey: EdgeTAMTracker.imageSide,
          kCVPixelBufferHeightKey: EdgeTAMTracker.imageSide,
          kCVPixelBufferCGImageCompatibilityKey: true,
          kCVPixelBufferCGBitmapContextCompatibilityKey: true,
          kCVPixelBufferIOSurfacePropertiesKey: [:],
        ]
        var pool: CVPixelBufferPool?
        if CVPixelBufferPoolCreate(kCFAllocatorDefault, poolAttrs as CFDictionary, bufAttrs as CFDictionary, &pool) == kCVReturnSuccess {
          pixelBufferPool = pool
        }
      }
      var pb: CVPixelBuffer?
      if let pool = pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pb) == kCVReturnSuccess, let pb {
        return pb
      }
      let attrs: [CFString: Any] = [
        kCVPixelBufferCGImageCompatibilityKey: true,
        kCVPixelBufferCGBitmapContextCompatibilityKey: true,
        kCVPixelBufferIOSurfacePropertiesKey: [:],
      ]
      CVPixelBufferCreate(kCFAllocatorDefault, EdgeTAMTracker.imageSide, EdgeTAMTracker.imageSide,
                          kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pb)
      return pb
    }

    private func resizePixelBuffer(_ src: CVPixelBuffer) -> CVPixelBuffer? {
      guard let dst = makePixelBuffer() else { return nil }
      let sw = CVPixelBufferGetWidth(src), sh = CVPixelBufferGetHeight(src)
      guard sw > 0, sh > 0 else { return nil }
      CVPixelBufferLockBaseAddress(src, .readOnly)
      CVPixelBufferLockBaseAddress(dst, [])
      defer {
        CVPixelBufferUnlockBaseAddress(dst, [])
        CVPixelBufferUnlockBaseAddress(src, .readOnly)
      }
      guard let sBase = CVPixelBufferGetBaseAddress(src), let dBase = CVPixelBufferGetBaseAddress(dst) else { return nil }
      var sBuf = vImage_Buffer(data: sBase, height: vImagePixelCount(sh), width: vImagePixelCount(sw),
                               rowBytes: CVPixelBufferGetBytesPerRow(src))
      var dBuf = vImage_Buffer(data: dBase, height: vImagePixelCount(EdgeTAMTracker.imageSide),
                               width: vImagePixelCount(EdgeTAMTracker.imageSide),
                               rowBytes: CVPixelBufferGetBytesPerRow(dst))
      let err = vImageScale_ARGB8888(&sBuf, &dBuf, nil, vImage_Flags(kvImageHighQualityResampling))
      return err == kvImageNoError ? dst : nil
    }

    private func pictureToPixelBuffer(_ p: QuickBrush.Picture) -> CVPixelBuffer? {
      let w = p.w, h = p.h
      guard w > 0, h > 0, p.rgb.count == w * h * 3 else { return nil }
      // Convert float RGB (0…1) to BGRA8888 at source size, then high-quality scale into 1024×1024 BGRA CVPixelBuffer.
      var bgra = [UInt8](repeating: 255, count: w * h * 4)
      p.rgb.withUnsafeBufferPointer { rgb in
        bgra.withUnsafeMutableBufferPointer { dst in
          for i in 0..<(w * h) {
            let s = i * 3, d = i * 4
            dst[d]     = UInt8(max(0, min(255, (rgb[s + 2] * 255).rounded())))
            dst[d + 1] = UInt8(max(0, min(255, (rgb[s + 1] * 255).rounded())))
            dst[d + 2] = UInt8(max(0, min(255, (rgb[s] * 255).rounded())))
          }
        }
      }
      guard let dst = makePixelBuffer() else { return nil }
      CVPixelBufferLockBaseAddress(dst, [])
      defer { CVPixelBufferUnlockBaseAddress(dst, []) }
      guard let dBase = CVPixelBufferGetBaseAddress(dst) else { return nil }
      let ok = bgra.withUnsafeMutableBytes { sRaw -> Bool in
        var sBuf = vImage_Buffer(data: sRaw.baseAddress, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w * 4)
        var dBuf = vImage_Buffer(data: dBase, height: vImagePixelCount(EdgeTAMTracker.imageSide),
                                 width: vImagePixelCount(EdgeTAMTracker.imageSide),
                                 rowBytes: CVPixelBufferGetBytesPerRow(dst))
        return vImageScale_ARGB8888(&sBuf, &dBuf, nil, vImage_Flags(kvImageHighQualityResampling)) == kvImageNoError
      }
      return ok ? dst : nil
    }

    private func pictureFingerprint(_ p: QuickBrush.Picture) -> UInt64 {
      var h: UInt64 = 14695981039346656037
      func mix(_ v: UInt64) { h ^= v; h &*= 1099511628211 }
      mix(UInt64(bitPattern: Int64(p.w)))
      mix(UInt64(bitPattern: Int64(p.h)))
      let n = p.rgb.count
      let step = max(1, n / 256)
      var i = 0
      while i < n {
        mix(UInt64(p.rgb[i].bitPattern))
        i += step
      }
      return h
    }

    private func encodeImage(_ pb: CVPixelBuffer, models: Models) throws -> (features: MLFeatureValue, highRes0: MLFeatureValue, highRes1: MLFeatureValue) {
      let input = try MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: pb)])
      let out = try models.imageEncoder.prediction(from: input)
      guard let f = out.featureValue(for: "features"),
            let h0 = out.featureValue(for: "high_res_0"),
            let h1 = out.featureValue(for: "high_res_1") else {
        throw RenderError("EdgeTAM image encoder returned incomplete outputs")
      }
      return (f, h0, h1)
    }

    private func runInitializer(features: MLFeatureValue, highRes0: MLFeatureValue, highRes1: MLFeatureValue,
                                points: [(Double, Double)], multimask: Bool, models: Models) throws -> (mask: MLMultiArray, iou: Float, objectScore: Float, pointer: MLMultiArray) {
      let count = max(1, min(EdgeTAMTracker.maxPromptPoints, points.count))
      let coords = try MLMultiArray(shape: [1, NSNumber(value: count), 2], dataType: .float16)
      let labels = try MLMultiArray(shape: [1, NSNumber(value: count)], dataType: .float16)
      let cPtr = coords.dataPointer.assumingMemoryBound(to: UInt16.self)
      let lPtr = labels.dataPointer.assumingMemoryBound(to: UInt16.self)
      let cS1 = coords.strides[1].intValue, cS2 = coords.strides[2].intValue
      let lS1 = labels.strides[1].intValue
      for i in 0..<count {
        cPtr[i * cS1 + 0 * cS2] = Float16Bits.fromFloat(Float(points[i].0 * Double(EdgeTAMTracker.imageSide)))
        cPtr[i * cS1 + 1 * cS2] = Float16Bits.fromFloat(Float(points[i].1 * Double(EdgeTAMTracker.imageSide)))
        lPtr[i * lS1] = Float16Bits.one
      }
      let mm = try MLMultiArray(shape: [1], dataType: .float16)
      mm.dataPointer.assumingMemoryBound(to: UInt16.self)[0] = multimask ? Float16Bits.one : Float16Bits.zero
      let input = try MLDictionaryFeatureProvider(dictionary: [
        "features": features,
        "high_res_0": highRes0,
        "high_res_1": highRes1,
        "point_coords": MLFeatureValue(multiArray: coords),
        "point_labels": MLFeatureValue(multiArray: labels),
        "multimask": MLFeatureValue(multiArray: mm),
      ])
      let out = try models.initializer.prediction(from: input)
      guard let mask = out.featureValue(for: "mask")?.multiArrayValue,
            let iouArr = out.featureValue(for: "iou")?.multiArrayValue,
            let objArr = out.featureValue(for: "object_score")?.multiArrayValue,
            let ptr = out.featureValue(for: "pointer")?.multiArrayValue else {
        throw RenderError("EdgeTAM initializer returned incomplete outputs")
      }
      let iou = Float16Bits.toFloat(iouArr.dataPointer.assumingMemoryBound(to: UInt16.self)[0])
      let obj = Float16Bits.toFloat(objArr.dataPointer.assumingMemoryBound(to: UInt16.self)[0])
      return (mask, iou, obj, ptr)
    }

    private func runMemoryEncoder(features: MLFeatureValue, mask: MLMultiArray, binarize: Bool, models: Models) throws -> MLMultiArray {
      let b = try MLMultiArray(shape: [1], dataType: .float16)
      b.dataPointer.assumingMemoryBound(to: UInt16.self)[0] = binarize ? Float16Bits.one : Float16Bits.zero
      let input = try MLDictionaryFeatureProvider(dictionary: [
        "features": features,
        "mask": MLFeatureValue(multiArray: mask),
        "binarize": MLFeatureValue(multiArray: b),
      ])
      let out = try models.memoryEncoder.prediction(from: input)
      guard let mem = out.featureValue(for: "memory")?.multiArrayValue else {
        throw RenderError("EdgeTAM memory encoder returned no memory tensor")
      }
      return mem
    }

    /// Reads `[1, 1, 256, 256]` Float16 logits into a flat `[Float]` array, respecting arbitrary Core ML strides.
    private func readMaskLogits(_ arr: MLMultiArray) -> [Float] {
      let side = EdgeTAMTracker.maskSide
      var out = [Float](repeating: -10, count: side * side)
      let ptr = arr.dataPointer.assumingMemoryBound(to: UInt16.self)
      let sy = arr.strides[2].intValue
      let sx = arr.strides[3].intValue
      out.withUnsafeMutableBufferPointer { dst in
        if sx == 1 && sy == side, let base = dst.baseAddress,
           Float16Bits.convertToFloat(arr.dataPointer, into: base, count: side * side) {
          return
        }
        for y in 0..<side {
          let sRow = y * sy, dRow = y * side
          for x in 0..<side { dst[dRow + x] = Float16Bits.toFloat(ptr[sRow + x * sx]) }
        }
      }
      return out
    }

    /// Packs a flat `256 × 256` `[Float]` logit array into a contiguous `[1, 1, 256, 256]` Float16 `MLMultiArray`.
    private func writeMaskLogits(_ logits: [Float]) throws -> MLMultiArray {
      let side = EdgeTAMTracker.maskSide
      let arr = try MLMultiArray(shape: [1, 1, NSNumber(value: side), NSNumber(value: side)], dataType: .float16)
      let dst = arr.dataPointer.assumingMemoryBound(to: UInt16.self)
      let sy = arr.strides[2].intValue, sx = arr.strides[3].intValue
      logits.withUnsafeBufferPointer { src in
        if sx == 1 && sy == side, let base = src.baseAddress,
           Float16Bits.convertFromFloat(base, into: arr.dataPointer, count: side * side) {
          return
        }
        for y in 0..<side {
          let dRow = y * sy, sRow = y * side
          for x in 0..<side { dst[dRow + x * sx] = Float16Bits.fromFloat(src[sRow + x]) }
        }
      }
      return arr
    }

    /// Copies a `[1, 512, 64]` Float16 memory tensor into a compact `[UInt16]` buffer.
    private func copyMemory(_ arr: MLMultiArray) -> [UInt16] {
      let tokens = EdgeTAMTracker.memoryTokens, ch = EdgeTAMTracker.memoryChannels
      var out = [UInt16](repeating: Float16Bits.zero, count: tokens * ch)
      let src = arr.dataPointer.assumingMemoryBound(to: UInt16.self)
      let st = arr.strides[1].intValue, sc = arr.strides[2].intValue
      out.withUnsafeMutableBufferPointer { dst in
        if sc == 1 && st == ch {
          dst.baseAddress!.update(from: src, count: tokens * ch)
        } else {
          for t in 0..<tokens {
            let sRow = t * st, dRow = t * ch
            for c in 0..<ch { dst[dRow + c] = src[sRow + c * sc] }
          }
        }
      }
      return out
    }

    /// Copies a `[1, 256]` Float16 object pointer into a compact `[UInt16]` buffer.
    private func copyPointer(_ arr: MLMultiArray) -> [UInt16] {
      let ch = EdgeTAMTracker.pointerChannels
      var out = [UInt16](repeating: Float16Bits.zero, count: ch)
      let src = arr.dataPointer.assumingMemoryBound(to: UInt16.self)
      let sc = arr.strides[1].intValue
      out.withUnsafeMutableBufferPointer { dst in
        if sc == 1 {
          dst.baseAddress!.update(from: src, count: ch)
        } else {
          for c in 0..<ch { dst[c] = src[c * sc] }
        }
      }
      return out
    }

    /// Writes a compact memory buffer (`512 × 64`) into `bank` (`[1, 7, 512, 64]`) at `slot`.
    private func writeMemorySlot(_ mem: [UInt16], into bank: MLMultiArray, slot: Int) {
      let tokens = EdgeTAMTracker.memoryTokens, ch = EdgeTAMTracker.memoryChannels
      let dst = bank.dataPointer.assumingMemoryBound(to: UInt16.self)
      let sSlot = bank.strides[1].intValue, sTok = bank.strides[2].intValue, sCh = bank.strides[3].intValue
      mem.withUnsafeBufferPointer { src in
        if sCh == 1 && sTok == ch {
          dst.advanced(by: slot * sSlot).update(from: src.baseAddress!, count: tokens * ch)
        } else {
          let base = slot * sSlot
          for t in 0..<tokens {
            let dRow = base + t * sTok, sRow = t * ch
            for c in 0..<ch { dst[dRow + c * sCh] = src[sRow + c] }
          }
        }
      }
    }

    /// Writes a compact pointer buffer (`256`) into `bank` (`[1, 16, 256]`) at `slot`.
    private func writePointerSlot(_ ptr: [UInt16], into bank: MLMultiArray, slot: Int) {
      let ch = EdgeTAMTracker.pointerChannels
      let dst = bank.dataPointer.assumingMemoryBound(to: UInt16.self)
      let sSlot = bank.strides[1].intValue, sCh = bank.strides[2].intValue
      ptr.withUnsafeBufferPointer { src in
        if sCh == 1 {
          dst.advanced(by: slot * sSlot).update(from: src.baseAddress!, count: ch)
        } else {
          let base = slot * sSlot
          for c in 0..<ch { dst[base + c * sCh] = src[c] }
        }
      }
    }

    func segment(picture: QuickBrush.Picture, points: [(Double, Double)], stroke: EditDocument.Stroke, from dir: URL) -> [Bool]? {
      lock.lock()
      beginJobLocked()
      defer { endJobLocked(); lock.unlock() }
      return autoreleasepool {
        do {
          let models = try loadModels(from: dir)
          let key = pictureFingerprint(picture)
          let encoded: CachedFeatures
          if let cached = cachedSingle, cached.key == key {
            encoded = cached
          } else {
            guard let pb = pictureToPixelBuffer(picture) else { return nil }
            let enc = try encodeImage(pb, models: models)
            encoded = CachedFeatures(key: key, features: enc.features, highRes0: enc.highRes0, highRes1: enc.highRes1)
            cachedSingle = encoded
          }
          let initOut = try runInitializer(features: encoded.features, highRes0: encoded.highRes0, highRes1: encoded.highRes1,
                                           points: points, multimask: true, models: models)
          guard initOut.objectScore > 0, initOut.iou >= 0.35 else { return nil }
          let logits = readMaskLogits(initOut.mask)
          let full = EdgeTAMTracker.resampleLogitsToMask(logits, w: picture.w, h: picture.h)
          let w = picture.w, h = picture.h, n = w * h
          let area = full.reduce(0) { $0 + ($1 ? 1 : 0) }
          guard area >= 16 else { return nil }
          // Reject degenerate full-frame masks unless the user actually scribbled across most of the frame.
          let xs = points.map(\.0), ys = points.map(\.1)
          let span = max((xs.max() ?? 0) - (xs.min() ?? 0), (ys.max() ?? 0) - (ys.min() ?? 0))
          if Double(area) > Double(n) * 0.90 && span < 0.70 { return nil }
          // Ensure the predicted mask actually covers at least one prompt point (or immediate neighbourhood).
          var hit = false
          for (px, py) in points {
            let ix = max(0, min(w - 1, Int((px * Double(w)).rounded())))
            let iy = max(0, min(h - 1, Int((py * Double(h)).rounded())))
            for dy in -2...2 where !hit {
              let yy = iy + dy
              guard yy >= 0 && yy < h else { continue }
              for dx in -2...2 {
                let xx = ix + dx
                if xx >= 0 && xx < w && full[yy * w + xx] { hit = true; break }
              }
            }
            if hit { break }
          }
          guard hit else { return nil }
          return EdgeTAMTracker.cleanMask(full, w: w, h: h, minPixels: 16)
        } catch {
          return nil
        }
      }
    }

    func track(frames: [(t: Double, buffer: CVPixelBuffer)], w: Int, h: Int, start: Int,
               stroke: EditDocument.Stroke, from dir: URL,
               progress: (@Sendable (Double) -> Void)?) throws -> [[[[Double]]]?]? {
      lock.lock()
      beginJobLocked()
      defer { endJobLocked(); lock.unlock() }

      let models: Models
      do {
        models = try loadModels(from: dir)
      } catch {
        return nil
      }

      try Task.checkCancellation()
      guard let startPB = resizePixelBuffer(frames[start].buffer) else { return nil }
      let startEncoded: (features: MLFeatureValue, highRes0: MLFeatureValue, highRes1: MLFeatureValue)
      do {
        startEncoded = try encodeImage(startPB, models: models)
      } catch {
        return nil
      }

      let startBytes = Cutout.strokeBytes(stroke, w: w, h: h)
      let startLogits = EdgeTAMTracker.maskBytesToLogits(startBytes, w: w, h: h)
      let startArea256 = startLogits.reduce(0) { $0 + ($1 > 0 ? 1 : 0) }
      guard startArea256 >= 12 else { return nil }
      let minPresentPixels = max(10, min(32, startArea256 / 25))

      // Seed conditioning memory slot 0 with the user's exact previewed mask (binarize = 1), and seed conditioning
      // pointer slot 0 from interior points inside that mask so re-identification after occlusion stays crisp.
      let mem0: [UInt16]
      let ptr0: [UInt16]
      do {
        let startMaskArr = try writeMaskLogits(startLogits)
        let mem0Arr = try runMemoryEncoder(features: startEncoded.features, mask: startMaskArr, binarize: true, models: models)
        mem0 = copyMemory(mem0Arr)

        let interior = EdgeTAMTracker.sampleInteriorPoints(mask: startBytes, w: w, h: h, maxCount: 6)
        let promptPts = interior.isEmpty ? EdgeTAMTracker.sampleStrokePoints(stroke.points, maxCount: 6) : interior
        guard !promptPts.isEmpty else { return nil }
        let initOut = try runInitializer(features: startEncoded.features, highRes0: startEncoded.highRes0, highRes1: startEncoded.highRes1,
                                         points: promptPts, multimask: true, models: models)
        ptr0 = copyPointer(initOut.pointer)
      } catch {
        return nil
      }

      // Allocate reusable memory-bank and pointer-bank tensors once for the entire clip.
      let memBank: MLMultiArray
      let memValid: MLMultiArray
      let ptrBank: MLMultiArray
      let ptrValid: MLMultiArray
      do {
        memBank = try MLMultiArray(shape: [1, NSNumber(value: EdgeTAMTracker.memorySlots), NSNumber(value: EdgeTAMTracker.memoryTokens), NSNumber(value: EdgeTAMTracker.memoryChannels)], dataType: .float16)
        memValid = try MLMultiArray(shape: [1, NSNumber(value: EdgeTAMTracker.memorySlots)], dataType: .float16)
        ptrBank = try MLMultiArray(shape: [1, NSNumber(value: EdgeTAMTracker.pointerSlots), NSNumber(value: EdgeTAMTracker.pointerChannels)], dataType: .float16)
        ptrValid = try MLMultiArray(shape: [1, NSNumber(value: EdgeTAMTracker.pointerSlots)], dataType: .float16)
        // MLMultiArray buffers are uninitialized; zero them so unused slots never contain Float16 NaN/Inf that would
        // poison attention projections even when masked out by `memory_valid` / `pointer_valid`.
        memset(memBank.dataPointer, 0, memBank.count * MemoryLayout<UInt16>.stride)
        memset(memValid.dataPointer, 0, memValid.count * MemoryLayout<UInt16>.stride)
        memset(ptrBank.dataPointer, 0, ptrBank.count * MemoryLayout<UInt16>.stride)
        memset(ptrValid.dataPointer, 0, ptrValid.count * MemoryLayout<UInt16>.stride)
      } catch {
        return nil
      }

      var results = [[[[Double]]]?](repeating: nil, count: frames.count)
      let totalSteps = max(1, frames.count - 1)
      var doneSteps = 0

      // Forward pass (start+1 ..< count), then backward pass (start-1 ... 0). Each pass starts with a fresh rolling
      // recent memory window while keeping conditioning mem0 / ptr0 anchored in slot 0.
      let passes: [[Int]] = [
        start + 1 < frames.count ? Array((start + 1)..<frames.count) : [],
        start > 0 ? Array((0..<start).reversed()) : [],
      ]

      let memValidStride = memValid.strides[1].intValue
      let ptrValidStride = ptrValid.strides[1].intValue
      let memValidPtr = memValid.dataPointer.assumingMemoryBound(to: UInt16.self)
      let ptrValidPtr = ptrValid.dataPointer.assumingMemoryBound(to: UInt16.self)

      for pass in passes where !pass.isEmpty {
        var recentMems: [[UInt16]] = []
        var recentPtrs: [[UInt16]] = []

        // 3-frame streaming window for temporal logit smoothing (keeps peak RAM < 1 MB regardless of clip length):
        // pending = (frameIndex, rawLogits), with prevLogits from the immediately preceding present frame in this pass.
        var prevLogits: [Float]? = nil
        var pendingFrame: Int?
        var pendingLogits: [Float]?

        func flushPending(nextLogits: [Float]?) {
          guard let idx = pendingFrame, let curr = pendingLogits else { return }
          let smoothed = EdgeTAMTracker.smoothLogits(prev: prevLogits, curr: curr, next: nextLogits)
          results[idx] = EdgeTAMTracker.logitsToLoops(smoothed, minPixels: minPresentPixels)
          prevLogits = curr
          pendingFrame = nil
          pendingLogits = nil
        }

        for frameIdx in pass {
          try Task.checkCancellation()
          let stepOK = try autoreleasepool { () throws -> Bool in
            guard let pb = resizePixelBuffer(frames[frameIdx].buffer) else {
              flushPending(nextLogits: nil)
              results[frameIdx] = []
              prevLogits = nil
              doneSteps += 1
              progress?(Double(doneSteps) / Double(totalSteps))
              return true
            }

            let enc: (features: MLFeatureValue, highRes0: MLFeatureValue, highRes1: MLFeatureValue)
            do {
              enc = try encodeImage(pb, models: models)
            } catch {
              return false
            }

            // Populate memory bank: slot 0 = conditioning frame; slots 6..1 = most recent (t-1) .. oldest (t-6).
            writeMemorySlot(mem0, into: memBank, slot: 0)
            memValidPtr[0] = Float16Bits.one
            for s in 1..<EdgeTAMTracker.memorySlots { memValidPtr[s * memValidStride] = Float16Bits.zero }
            for (age, mem) in recentMems.reversed().enumerated() {
              guard let slot = EdgeTAMTracker.recentMemorySlot(age: age) else { break }
              writeMemorySlot(mem, into: memBank, slot: slot)
              memValidPtr[slot * memValidStride] = Float16Bits.one
            }

            // Populate pointer bank: slot 0 = conditioning pointer; slots 1..15 = recent pointers.
            writePointerSlot(ptr0, into: ptrBank, slot: 0)
            ptrValidPtr[0] = Float16Bits.one
            for s in 1..<EdgeTAMTracker.pointerSlots { ptrValidPtr[s * ptrValidStride] = Float16Bits.zero }
            for (idx, ptr) in recentPtrs.suffix(EdgeTAMTracker.pointerSlots - 1).enumerated() {
              let slot = 1 + idx
              writePointerSlot(ptr, into: ptrBank, slot: slot)
              ptrValidPtr[slot * ptrValidStride] = Float16Bits.one
            }

            let maskArr: MLMultiArray
            let iou: Float
            let objScore: Float
            let ptrArr: MLMultiArray
            do {
              let propIn = try MLDictionaryFeatureProvider(dictionary: [
                "features": enc.features,
                "high_res_0": enc.highRes0,
                "high_res_1": enc.highRes1,
                "memory": MLFeatureValue(multiArray: memBank),
                "memory_valid": MLFeatureValue(multiArray: memValid),
                "pointers": MLFeatureValue(multiArray: ptrBank),
                "pointer_valid": MLFeatureValue(multiArray: ptrValid),
              ])
              let out = try models.propagator.prediction(from: propIn)
              guard let m = out.featureValue(for: "mask")?.multiArrayValue,
                    let iouA = out.featureValue(for: "iou")?.multiArrayValue,
                    let objA = out.featureValue(for: "object_score")?.multiArrayValue,
                    let p = out.featureValue(for: "pointer")?.multiArrayValue else {
                return false
              }
              maskArr = m
              iou = Float16Bits.toFloat(iouA.dataPointer.assumingMemoryBound(to: UInt16.self)[0])
              objScore = Float16Bits.toFloat(objA.dataPointer.assumingMemoryBound(to: UInt16.self)[0])
              ptrArr = p
            } catch {
              return false
            }

            let logits = readMaskLogits(maskArr)
            let positiveCount = logits.reduce(0) { $0 + ($1 > 0 ? 1 : 0) }
            let present = objScore > 0 && positiveCount >= minPresentPixels

            if present {
              flushPending(nextLogits: logits)
              pendingFrame = frameIdx
              pendingLogits = logits

              // Only push confident visible frames into the rolling memory bank so occlusions or motion blur never
              // corrupt tracking identity.
              if objScore > 0.25 && iou > 0.45 {
                if let memArr = try? runMemoryEncoder(features: enc.features, mask: maskArr, binarize: false, models: models) {
                  recentMems.append(copyMemory(memArr))
                  if recentMems.count > EdgeTAMTracker.memorySlots - 1 { recentMems.removeFirst() }
                }
                recentPtrs.append(copyPointer(ptrArr))
                if recentPtrs.count > EdgeTAMTracker.pointerSlots - 1 { recentPtrs.removeFirst() }
              }
            } else {
              flushPending(nextLogits: nil)
              results[frameIdx] = []
              prevLogits = nil
            }

            doneSteps += 1
            progress?(Double(doneSteps) / Double(totalSteps))
            return true
          }
          if !stepOK { return nil }
        }

        flushPending(nextLogits: nil)
      }

      return results
    }

    /// What a `Follower` carries from frame to frame: the start's memory and pointer, the recent ones, and the banks.
    fileprivate final class FollowState {
      fileprivate let models: Models
      fileprivate let mem0: [UInt16], ptr0: [UInt16]
      fileprivate let memBank: MLMultiArray, memValid: MLMultiArray, ptrBank: MLMultiArray, ptrValid: MLMultiArray
      fileprivate let minPresentPixels: Int
      fileprivate var recentMems: [[UInt16]] = [], recentPtrs: [[UInt16]] = []
      fileprivate init(models: Models, mem0: [UInt16], ptr0: [UInt16], memBank: MLMultiArray, memValid: MLMultiArray,
                       ptrBank: MLMultiArray, ptrValid: MLMultiArray, minPresentPixels: Int) {
        self.models = models; self.mem0 = mem0; self.ptr0 = ptr0
        self.memBank = memBank; self.memValid = memValid; self.ptrBank = ptrBank; self.ptrValid = ptrValid
        self.minPresentPixels = minPresentPixels
      }
    }

    /// Seeds a follower as `trackStreaming` seeds its passes, from a shape in place of a stroke. Holds the models
    /// loaded until `stopFollowing`; nil (and nothing held) when it can't start.
    fileprivate func startFollowing(frame: CVPixelBuffer, shape: [UInt8], w: Int, h: Int, from dir: URL) throws -> FollowState? {
      lock.lock()
      defer { lock.unlock() }
      try Task.checkCancellation()
      guard let models = try? loadModels(from: dir) else { return nil }
      let startLogits = EdgeTAMTracker.maskBytesToLogits(shape, w: w, h: h)
      let startArea256 = startLogits.reduce(0) { $0 + ($1 > 0 ? 1 : 0) }
      guard startArea256 >= 12 else { return nil }
      let interior = EdgeTAMTracker.sampleInteriorPoints(mask: shape, w: w, h: h, maxCount: 6)
      guard !interior.isEmpty else { return nil }
      let state: FollowState? = autoreleasepool {
        guard let pb = resizePixelBuffer(frame),
              let enc = try? encodeImage(pb, models: models),
              let mem0 = try? copyMemory(runMemoryEncoder(features: enc.features, mask: writeMaskLogits(startLogits), binarize: true, models: models)),
              let initOut = try? runInitializer(features: enc.features, highRes0: enc.highRes0, highRes1: enc.highRes1,
                                                points: interior, multimask: true, models: models),
              let memBank = try? MLMultiArray(shape: [1, NSNumber(value: EdgeTAMTracker.memorySlots), NSNumber(value: EdgeTAMTracker.memoryTokens), NSNumber(value: EdgeTAMTracker.memoryChannels)], dataType: .float16),
              let memValid = try? MLMultiArray(shape: [1, NSNumber(value: EdgeTAMTracker.memorySlots)], dataType: .float16),
              let ptrBank = try? MLMultiArray(shape: [1, NSNumber(value: EdgeTAMTracker.pointerSlots), NSNumber(value: EdgeTAMTracker.pointerChannels)], dataType: .float16),
              let ptrValid = try? MLMultiArray(shape: [1, NSNumber(value: EdgeTAMTracker.pointerSlots)], dataType: .float16) else { return nil }
        for a in [memBank, memValid, ptrBank, ptrValid] { memset(a.dataPointer, 0, a.count * MemoryLayout<UInt16>.stride) }
        return FollowState(models: models, mem0: mem0, ptr0: copyPointer(initOut.pointer), memBank: memBank, memValid: memValid,
                           ptrBank: ptrBank, ptrValid: ptrValid, minPresentPixels: max(10, min(32, startArea256 / 25)))
      }
      if state != nil { beginJobLocked() }
      return state
    }

    fileprivate func stopFollowing() {
      lock.withLock { endJobLocked() }
    }

    /// One frame of a follower, as one step of `trackStreaming`'s passes: the frame's mask logits, or nil where the
    /// subject isn't there. Throws when the models fail.
    fileprivate func follow(_ state: FollowState, frame: CVPixelBuffer) throws -> [Float]? {
      lock.lock()
      defer { lock.unlock() }
      return try autoreleasepool { () throws -> [Float]? in
        guard let pb = resizePixelBuffer(frame) else { return nil }
        let models = state.models
        let enc = try encodeImage(pb, models: models)

        let memValidStride = state.memValid.strides[1].intValue, ptrValidStride = state.ptrValid.strides[1].intValue
        let memValidPtr = state.memValid.dataPointer.assumingMemoryBound(to: UInt16.self)
        let ptrValidPtr = state.ptrValid.dataPointer.assumingMemoryBound(to: UInt16.self)
        writeMemorySlot(state.mem0, into: state.memBank, slot: 0)
        memValidPtr[0] = Float16Bits.one
        for s in 1..<EdgeTAMTracker.memorySlots { memValidPtr[s * memValidStride] = Float16Bits.zero }
        for (age, mem) in state.recentMems.reversed().enumerated() {
          guard let slot = EdgeTAMTracker.recentMemorySlot(age: age) else { break }
          writeMemorySlot(mem, into: state.memBank, slot: slot)
          memValidPtr[slot * memValidStride] = Float16Bits.one
        }
        writePointerSlot(state.ptr0, into: state.ptrBank, slot: 0)
        ptrValidPtr[0] = Float16Bits.one
        for s in 1..<EdgeTAMTracker.pointerSlots { ptrValidPtr[s * ptrValidStride] = Float16Bits.zero }
        for (idx, ptr) in state.recentPtrs.suffix(EdgeTAMTracker.pointerSlots - 1).enumerated() {
          writePointerSlot(ptr, into: state.ptrBank, slot: 1 + idx)
          ptrValidPtr[(1 + idx) * ptrValidStride] = Float16Bits.one
        }

        let out = try models.propagator.prediction(from: MLDictionaryFeatureProvider(dictionary: [
          "features": enc.features,
          "high_res_0": enc.highRes0,
          "high_res_1": enc.highRes1,
          "memory": MLFeatureValue(multiArray: state.memBank),
          "memory_valid": MLFeatureValue(multiArray: state.memValid),
          "pointers": MLFeatureValue(multiArray: state.ptrBank),
          "pointer_valid": MLFeatureValue(multiArray: state.ptrValid),
        ]))
        guard let maskArr = out.featureValue(for: "mask")?.multiArrayValue,
              let iouA = out.featureValue(for: "iou")?.multiArrayValue,
              let objA = out.featureValue(for: "object_score")?.multiArrayValue,
              let ptrArr = out.featureValue(for: "pointer")?.multiArrayValue else {
          throw RenderError("EdgeTAM propagator returned incomplete outputs")
        }
        let iou = Float16Bits.toFloat(iouA.dataPointer.assumingMemoryBound(to: UInt16.self)[0])
        let objScore = Float16Bits.toFloat(objA.dataPointer.assumingMemoryBound(to: UInt16.self)[0])
        let logits = readMaskLogits(maskArr)
        let positiveCount = logits.reduce(0) { $0 + ($1 > 0 ? 1 : 0) }
        guard objScore > 0 && positiveCount >= state.minPresentPixels else { return nil }
        // only confident frames join the memory, so a blurred or covered frame doesn't teach it the wrong thing
        if objScore > 0.25 && iou > 0.45 {
          if let memArr = try? runMemoryEncoder(features: enc.features, mask: maskArr, binarize: false, models: models) {
            state.recentMems.append(copyMemory(memArr))
            if state.recentMems.count > EdgeTAMTracker.memorySlots - 1 { state.recentMems.removeFirst() }
          }
          state.recentPtrs.append(copyPointer(ptrArr))
          if state.recentPtrs.count > EdgeTAMTracker.pointerSlots - 1 { state.recentPtrs.removeFirst() }
        }
        return logits
      }
    }

    func trackStreaming(
      startFrame: (t: Double, buffer: CVPixelBuffer),
      w: Int, h: Int,
      estimatedCount: Int,
      stroke: EditDocument.Stroke,
      from dir: URL,
      streamForward: ((Double, CVPixelBuffer) throws -> Void) throws -> Void,
      streamBackward: ((Double, CVPixelBuffer) throws -> Void) throws -> Void,
      progress: (@Sendable (Double) -> Void)?
    ) throws -> (times: [Double], shapes: [[[[Double]]]?])? {
      lock.lock()
      beginJobLocked()
      defer { endJobLocked(); lock.unlock() }

      let models: Models
      do {
        models = try loadModels(from: dir)
      } catch {
        return nil
      }

      try Task.checkCancellation()
      let startBytes = Cutout.strokeBytes(stroke, w: w, h: h)
      let startLogits = EdgeTAMTracker.maskBytesToLogits(startBytes, w: w, h: h)
      let startArea256 = startLogits.reduce(0) { $0 + ($1 > 0 ? 1 : 0) }
      guard startArea256 >= 12 else { return nil }
      let minPresentPixels = max(10, min(32, startArea256 / 25))

      let seedState: (mem0: [UInt16], ptr0: [UInt16])? = autoreleasepool {
        guard let startPB = resizePixelBuffer(startFrame.buffer) else { return nil }
        do {
          let startEncoded = try encodeImage(startPB, models: models)
          let startMaskArr = try writeMaskLogits(startLogits)
          let mem0Arr = try runMemoryEncoder(features: startEncoded.features, mask: startMaskArr, binarize: true, models: models)
          let mem0 = copyMemory(mem0Arr)

          let interior = EdgeTAMTracker.sampleInteriorPoints(mask: startBytes, w: w, h: h, maxCount: 6)
          let promptPts = interior.isEmpty ? EdgeTAMTracker.sampleStrokePoints(stroke.points, maxCount: 6) : interior
          guard !promptPts.isEmpty else { return nil }
          let initOut = try runInitializer(features: startEncoded.features, highRes0: startEncoded.highRes0, highRes1: startEncoded.highRes1,
                                           points: promptPts, multimask: true, models: models)
          return (mem0, copyPointer(initOut.pointer))
        } catch {
          return nil
        }
      }
      guard let seedState else { return nil }
      let mem0 = seedState.mem0
      let ptr0 = seedState.ptr0

      let memBank: MLMultiArray
      let memValid: MLMultiArray
      let ptrBank: MLMultiArray
      let ptrValid: MLMultiArray
      do {
        memBank = try MLMultiArray(shape: [1, NSNumber(value: EdgeTAMTracker.memorySlots), NSNumber(value: EdgeTAMTracker.memoryTokens), NSNumber(value: EdgeTAMTracker.memoryChannels)], dataType: .float16)
        memValid = try MLMultiArray(shape: [1, NSNumber(value: EdgeTAMTracker.memorySlots)], dataType: .float16)
        ptrBank = try MLMultiArray(shape: [1, NSNumber(value: EdgeTAMTracker.pointerSlots), NSNumber(value: EdgeTAMTracker.pointerChannels)], dataType: .float16)
        ptrValid = try MLMultiArray(shape: [1, NSNumber(value: EdgeTAMTracker.pointerSlots)], dataType: .float16)
        memset(memBank.dataPointer, 0, memBank.count * MemoryLayout<UInt16>.stride)
        memset(memValid.dataPointer, 0, memValid.count * MemoryLayout<UInt16>.stride)
        memset(ptrBank.dataPointer, 0, ptrBank.count * MemoryLayout<UInt16>.stride)
        memset(ptrValid.dataPointer, 0, ptrValid.count * MemoryLayout<UInt16>.stride)
      } catch {
        return nil
      }

      let totalSteps = max(1, estimatedCount - 1)
      var doneSteps = 0
      let memValidStride = memValid.strides[1].intValue
      let ptrValidStride = ptrValid.strides[1].intValue
      let memValidPtr = memValid.dataPointer.assumingMemoryBound(to: UInt16.self)
      let ptrValidPtr = ptrValid.dataPointer.assumingMemoryBound(to: UInt16.self)

      struct PredictionAbort: Error {}

      func runStreamingPass(_ stream: ((Double, CVPixelBuffer) throws -> Void) throws -> Void) throws -> (times: [Double], shapes: [[[[Double]]]?])? {
        var times: [Double] = []
        var shapes: [[[[Double]]]?] = []
        var recentMems: [[UInt16]] = []
        var recentPtrs: [[UInt16]] = []
        var prevLogits: [Float]? = nil
        var pendingIndex: Int?
        var pendingLogits: [Float]?

        func flushPending(nextLogits: [Float]?) {
          guard let idx = pendingIndex, let curr = pendingLogits else { return }
          let smoothed = EdgeTAMTracker.smoothLogits(prev: prevLogits, curr: curr, next: nextLogits)
          shapes[idx] = EdgeTAMTracker.logitsToLoops(smoothed, minPixels: minPresentPixels)
          prevLogits = curr
          pendingIndex = nil
          pendingLogits = nil
        }

        do {
          try stream { t, buffer in
            try Task.checkCancellation()
            try autoreleasepool {
              let outIdx = times.count
              times.append(t)
              shapes.append([])

              guard let pb = resizePixelBuffer(buffer) else {
                flushPending(nextLogits: nil)
                shapes[outIdx] = []
                prevLogits = nil
                doneSteps += 1
                progress?(min(1, Double(doneSteps) / Double(totalSteps)))
                return
              }

              let enc: (features: MLFeatureValue, highRes0: MLFeatureValue, highRes1: MLFeatureValue)
              do {
                enc = try encodeImage(pb, models: models)
              } catch {
                throw PredictionAbort()
              }

              writeMemorySlot(mem0, into: memBank, slot: 0)
              memValidPtr[0] = Float16Bits.one
              for s in 1..<EdgeTAMTracker.memorySlots { memValidPtr[s * memValidStride] = Float16Bits.zero }
              for (age, mem) in recentMems.reversed().enumerated() {
                guard let slot = EdgeTAMTracker.recentMemorySlot(age: age) else { break }
                writeMemorySlot(mem, into: memBank, slot: slot)
                memValidPtr[slot * memValidStride] = Float16Bits.one
              }

              writePointerSlot(ptr0, into: ptrBank, slot: 0)
              ptrValidPtr[0] = Float16Bits.one
              for s in 1..<EdgeTAMTracker.pointerSlots { ptrValidPtr[s * ptrValidStride] = Float16Bits.zero }
              for (idx, ptr) in recentPtrs.suffix(EdgeTAMTracker.pointerSlots - 1).enumerated() {
                let slot = 1 + idx
                writePointerSlot(ptr, into: ptrBank, slot: slot)
                ptrValidPtr[slot * ptrValidStride] = Float16Bits.one
              }

              let maskArr: MLMultiArray
              let iou: Float
              let objScore: Float
              let ptrArr: MLMultiArray
              do {
                let propIn = try MLDictionaryFeatureProvider(dictionary: [
                  "features": enc.features,
                  "high_res_0": enc.highRes0,
                  "high_res_1": enc.highRes1,
                  "memory": MLFeatureValue(multiArray: memBank),
                  "memory_valid": MLFeatureValue(multiArray: memValid),
                  "pointers": MLFeatureValue(multiArray: ptrBank),
                  "pointer_valid": MLFeatureValue(multiArray: ptrValid),
                ])
                let out = try models.propagator.prediction(from: propIn)
                guard let m = out.featureValue(for: "mask")?.multiArrayValue,
                      let iouA = out.featureValue(for: "iou")?.multiArrayValue,
                      let objA = out.featureValue(for: "object_score")?.multiArrayValue,
                      let p = out.featureValue(for: "pointer")?.multiArrayValue else {
                  throw PredictionAbort()
                }
                maskArr = m
                iou = Float16Bits.toFloat(iouA.dataPointer.assumingMemoryBound(to: UInt16.self)[0])
                objScore = Float16Bits.toFloat(objA.dataPointer.assumingMemoryBound(to: UInt16.self)[0])
                ptrArr = p
              } catch is PredictionAbort {
                throw PredictionAbort()
              } catch {
                throw PredictionAbort()
              }

              let logits = readMaskLogits(maskArr)
              let positiveCount = logits.reduce(0) { $0 + ($1 > 0 ? 1 : 0) }
              let present = objScore > 0 && positiveCount >= minPresentPixels

              if present {
                flushPending(nextLogits: logits)
                pendingIndex = outIdx
                pendingLogits = logits

                if objScore > 0.25 && iou > 0.45 {
                  if let memArr = try? runMemoryEncoder(features: enc.features, mask: maskArr, binarize: false, models: models) {
                    recentMems.append(copyMemory(memArr))
                    if recentMems.count > EdgeTAMTracker.memorySlots - 1 { recentMems.removeFirst() }
                  }
                  recentPtrs.append(copyPointer(ptrArr))
                  if recentPtrs.count > EdgeTAMTracker.pointerSlots - 1 { recentPtrs.removeFirst() }
                }
              } else {
                flushPending(nextLogits: nil)
                shapes[outIdx] = []
                prevLogits = nil
              }

              doneSteps += 1
              progress?(min(1, Double(doneSteps) / Double(totalSteps)))
            }
          }
        } catch is PredictionAbort {
          return nil
        }

        flushPending(nextLogits: nil)
        return (times, shapes)
      }

      guard let fwd = try runStreamingPass(streamForward) else { return nil }
      guard let bwd = try runStreamingPass(streamBackward) else { return nil }

      var allTimes: [Double] = []
      var allShapes: [[[[Double]]]?] = []
      allTimes.reserveCapacity(bwd.times.count + 1 + fwd.times.count)
      allShapes.reserveCapacity(bwd.shapes.count + 1 + fwd.shapes.count)

      for i in stride(from: bwd.times.count - 1, through: 0, by: -1) {
        allTimes.append(bwd.times[i])
        allShapes.append(bwd.shapes[i])
      }
      allTimes.append(startFrame.t)
      allShapes.append(nil)   // exact user outline kept on painted frame
      allTimes.append(contentsOf: fwd.times)
      allShapes.append(contentsOf: fwd.shapes)

      return (allTimes, allShapes)
    }
  }
}
