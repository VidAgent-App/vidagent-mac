// The edge model of Remove BG's tracked cut-out (CutoutTracked.swift): MEMatte, the edge part of Matting Anything 2
// (Apache 2.0; MEMatte and ViTMatte MIT), converted to one compiled Core ML model (EdgeMatte.mlmodelc,
// scripts/convert-edge-matte.py). Given a frame and the subject's hard-edged shape, it draws the cut-out's edge: deep
// inside the shape stays solid, well outside it stays clear, and in a band along its edge (2% of the frame's short
// side each way, at least 6 pixels) the model decides from the picture, so hair, a glass's rim and a hand in motion
// keep their real edge.
//
// Core ML wants fixed input sizes, so the model holds one function per frame shape (`shapes`), all sharing one copy of
// the weights. A frame goes into the shape it fills most, scaled to fit with its proportions kept; the picture and the
// map carry on from their last row and column over what's left, and the answer is cropped back.
//
// The app downloads the model the first time background removal is used (App/EdgeMatteModels.swift). Until then
// `isAvailable` is false and Remove BG cuts out the way it did before.
import Foundation
import Accelerate
import CoreML
import CoreVideo

public enum EdgeMatte {
  /// The compiled Core ML bundle expected inside the edge model's folder.
  public static let modelName = "EdgeMatte.mlmodelc"

  /// One of the model's input sizes.
  struct Shape: Equatable, Sendable {
    let w: Int, h: Int
    /// Its function's name in the model.
    var function: String { "w\(w)_h\(h)" }
  }
  /// 16:9 and 4:3 frames either way up, 1024 on the long side (scripts/convert-edge-matte.py's `SHAPES`).
  static let shapes = [Shape(w: 1024, h: 576), Shape(w: 576, h: 1024), Shape(w: 1024, h: 768), Shape(w: 768, h: 1024)]

  private static let providerLock = NSLock()
  nonisolated(unsafe) private static var _modelDirectoryProvider: (@Sendable () -> URL?)?

  /// App-supplied hook returning the verified local folder holding `EdgeMatte.mlmodelc`, or nil when it isn't
  /// downloaded.
  public static var modelDirectoryProvider: (@Sendable () -> URL?)? {
    get { providerLock.withLock { _modelDirectoryProvider } }
    set { providerLock.withLock { _modelDirectoryProvider = newValue } }
  }

  /// The folder holding `EdgeMatte.mlmodelc`, or nil.
  public static func modelDirectory(override: URL? = nil) -> URL? {
    guard let dir = override ?? modelDirectoryProvider?() else { return nil }
    var isDir: ObjCBool = false
    guard FileManager.default.fileExists(atPath: dir.appendingPathComponent(modelName).path, isDirectory: &isDir), isDir.boolValue else { return nil }
    return dir
  }

  /// Whether the edge model is downloaded.
  public static var isAvailable: Bool { modelDirectory() != nil }

  /// Lets go of the loaded model (on a memory warning); the next cut-out loads it again.
  public static func unload() { loadedLock.withLock { _loaded = [:] } }

  /// Loaded functions, by folder and shape.
  private static let loadedLock = NSLock()
  nonisolated(unsafe) private static var _loaded: [String: MLModel] = [:]

  // MARK: - arithmetic (unit-tested)

  /// The shape a w × h frame goes into (the one it fills most), and the size it's scaled to inside it.
  static func fit(w: Int, h: Int) -> (shape: Shape, w: Int, h: Int) {
    var best: (shape: Shape, w: Int, h: Int, filled: Double)?
    for s in shapes {
      let k = min(Double(s.w) / Double(max(1, w)), Double(s.h) / Double(max(1, h)))
      let fw = min(s.w, max(1, Int((Double(w) * k).rounded()))), fh = min(s.h, max(1, Int((Double(h) * k).rounded())))
      let filled = Double(fw * fh) / Double(s.w * s.h)
      if best == nil || filled > best!.filled + 1e-9 { best = (s, fw, fh, filled) }
    }
    return (best!.shape, best!.w, best!.h)
  }

  /// The edge band's half-width for a w × h map: 2% of the short side, at least 6 pixels.
  static func band(w: Int, h: Int) -> Int { max(6, Int((Double(min(w, h)) * 0.02).rounded())) }

  /// The three-way map the model takes, from a shape (w × h, kept above 127): 255 where every pixel within the band is
  /// the subject, 0 where none is, 128 between.
  static func threeWay(_ shape: [UInt8], w: Int, h: Int) -> [UInt8] {
    let n = w * h
    guard n > 0, shape.count == n else { return [UInt8](repeating: 0, count: max(0, n)) }
    let r = Float(band(w: w, h: h)), r2 = r * r
    let toOutside = squaredDistance(shape, w: w, h: h, to: false)
    let toInside = squaredDistance(shape, w: w, h: h, to: true)
    var out = [UInt8](repeating: 0, count: n)
    out.withUnsafeMutableBufferPointer { o in
      toOutside.withUnsafeBufferPointer { a in
        toInside.withUnsafeBufferPointer { b in
          for i in 0..<n where a[i] <= r2 { o[i] = b[i] <= r2 ? 128 : 0 }
          for i in 0..<n where a[i] > r2 { o[i] = 255 }
        }
      }
    }
    return out
  }

  /// Each pixel's squared distance to the nearest pixel inside the shape (`to: true`, above 127) or outside it
  /// (Felzenszwalb and Huttenlocher's exact transform: down the columns, then along the rows); `(w + h)²` where there
  /// is none (more than any distance in the map, and small enough that every sum stays a whole number in a Float).
  static func squaredDistance(_ shape: [UInt8], w: Int, h: Int, to inside: Bool) -> [Float] {
    let far = Float((w + h) * (w + h)), n = w * h, m = max(w, h)
    var d = [Float](repeating: far, count: n)
    var line = [Float](repeating: 0, count: m), out = line
    var v = [Int](repeating: 0, count: m), z = [Float](repeating: 0, count: m + 1)
    d.withUnsafeMutableBufferPointer { d in
      shape.withUnsafeBufferPointer { s in for i in 0..<n where (s[i] > 127) == inside { d[i] = 0 } }
      line.withUnsafeMutableBufferPointer { f in
        out.withUnsafeMutableBufferPointer { o in
          v.withUnsafeMutableBufferPointer { v in
            z.withUnsafeMutableBufferPointer { z in
              // the lower envelope of the parabolas rooted at each of the line's first `count` values
              func pass(_ count: Int) {
                var k = 0
                v[0] = 0; z[0] = -.infinity; z[1] = .infinity
                var q = 1
                while q < count {
                  var s: Float = 0
                  while true {
                    let p = v[k]
                    s = ((f[q] + Float(q * q)) - (f[p] + Float(p * p))) / Float(2 * (q - p))
                    if s <= z[k] { k -= 1 } else { break }
                  }
                  k += 1
                  v[k] = q; z[k] = s; z[k + 1] = .infinity
                  q += 1
                }
                k = 0
                for q in 0..<count {
                  while z[k + 1] < Float(q) { k += 1 }
                  let p = v[k]
                  o[q] = min(far, Float((q - p) * (q - p)) + f[p])
                }
              }
              for x in 0..<w {
                for y in 0..<h { f[y] = d[y * w + x] }
                pass(h)
                for y in 0..<h { d[y * w + x] = o[y] }
              }
              for y in 0..<h {
                let row = y * w
                for x in 0..<w { f[x] = d[row + x] }
                pass(w)
                for x in 0..<w { d[row + x] = o[x] }
              }
            }
          }
        }
      }
    }
    return d
  }

  // MARK: - running it

  /// The edge model for frames of one size. Not for more than one thread at a time.
  final class Matter {
    /// The size frames are scaled to before `matte` (their proportions kept).
    let w: Int, h: Int
    let shape: Shape
    private let model: MLModel
    private let image: MLMultiArray, trimap: MLMultiArray
    private var planes: [Float]

    /// Loads the function for frames of `width × height`; nil when the model isn't downloaded or doesn't load.
    init?(width: Int, height: Int, modelDirectory overrideDir: URL? = nil) {
      guard let dir = EdgeMatte.modelDirectory(override: overrideDir) else { return nil }
      let fit = EdgeMatte.fit(w: width, h: height)
      let key = dir.standardizedFileURL.path + "#" + fit.shape.function
      if let m = EdgeMatte.loadedLock.withLock({ EdgeMatte._loaded[key] }) {
        model = m
      } else {
        let cfg = MLModelConfiguration()
        cfg.computeUnits = .cpuAndGPU              // (31 ms a 1024 × 576 frame on an M2 Ultra's GPU, 107 with the Neural Engine)
        cfg.functionName = fit.shape.function
        guard let m = try? MLModel(contentsOf: dir.appendingPathComponent(EdgeMatte.modelName), configuration: cfg) else { return nil }
        EdgeMatte.loadedLock.withLock { EdgeMatte._loaded[key] = m }
        model = m
      }
      guard let image = try? MLMultiArray(shape: [1, 3, NSNumber(value: fit.shape.h), NSNumber(value: fit.shape.w)], dataType: .float16),
            let trimap = try? MLMultiArray(shape: [1, 1, NSNumber(value: fit.shape.h), NSNumber(value: fit.shape.w)], dataType: .float16) else { return nil }
      self.image = image; self.trimap = trimap
      shape = fit.shape; w = fit.w; h = fit.h
      planes = [Float](repeating: 0, count: 4 * fit.shape.w * fit.shape.h)
    }

    /// The cut-out of `picture` (BGRA, `w × h`) from the subject's `shape` (`w × h`, kept above 127): `w × h` bytes, 255
    /// kept. Nil when the model fails on it.
    func matte(_ picture: CVPixelBuffer, shape mask: [UInt8]) -> [UInt8]? {
      guard mask.count == w * h, CVPixelBufferGetWidth(picture) == w, CVPixelBufferGetHeight(picture) == h else { return nil }
      let tri = EdgeMatte.threeWay(mask, w: w, h: h)
      // all inside or all outside: nothing for the model to decide
      if !tri.contains(128) { return tri }
      let W = shape.w, H = shape.h, plane = W * H
      let ok: Bool = planes.withUnsafeMutableBufferPointer { p in
        let base = p.baseAddress!
        // the picture's channels, 0...1, into the first three planes (B, G, R as they lie in BGRA)
        CVPixelBufferLockBaseAddress(picture, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(picture, .readOnly) }
        guard let src = CVPixelBufferGetBaseAddress(picture) else { return false }
        var s = vImage_Buffer(data: src, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: CVPixelBufferGetBytesPerRow(picture))
        func dest(_ c: Int) -> vImage_Buffer {
          vImage_Buffer(data: base + c * plane, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: W * 4)
        }
        var b = dest(2), g = dest(1), r = dest(0), a = dest(3)
        var maxF: [Float] = [1, 1, 1, 1], minF: [Float] = [0, 0, 0, 0]
        guard vImageConvert_ARGB8888toPlanarF(&s, &b, &g, &r, &a, &maxF, &minF, vImage_Flags(kvImageNoFlags)) == kvImageNoError else { return false }
        // the map into the fourth (over the alpha just written)
        tri.withUnsafeBufferPointer { t in
          for y in 0..<h {
            let row = base + 3 * plane + y * W
            for x in 0..<w { row[x] = Float(t[y * w + x]) / 255 }
          }
        }
        // what's left of the shape: each row's last value carried right, then the last row carried down
        for c in 0..<4 {
          let pl = base + c * plane
          if w < W { for y in 0..<h { let v = pl[y * W + w - 1]; for x in w..<W { pl[y * W + x] = v } } }
          if h < H { for y in h..<H { (pl + y * W).update(from: pl + (h - 1) * W, count: W) } }
        }
        return Float16Bits.convertFromFloat(base, into: image.dataPointer, count: 3 * plane)
          && Float16Bits.convertFromFloat(base + 3 * plane, into: trimap.dataPointer, count: plane)
      }
      guard ok,
            let input = try? MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(multiArray: image), "trimap": MLFeatureValue(multiArray: trimap)]),
            let alpha = (try? model.prediction(from: input))?.featureValue(for: "alpha")?.multiArrayValue,
            alpha.shape.count == 4, alpha.shape[2].intValue == H, alpha.shape[3].intValue == W else { return nil }
      // the fitted corner, back to bytes
      var row = [Float](repeating: 0, count: W), out = [UInt8](repeating: 0, count: w * h)
      let sy = alpha.strides[2].intValue, sx = alpha.strides[3].intValue
      let ptr = alpha.dataPointer
      for y in 0..<h {
        row.withUnsafeMutableBufferPointer { dst in
          if sx == 1, alpha.dataType == .float16 {
            Float16Bits.convertToFloat(ptr + y * sy * 2, into: dst.baseAddress!, count: W)
          } else {
            for x in 0..<W { dst[x] = alpha[[0, 0, NSNumber(value: y), NSNumber(value: x)]].floatValue }
          }
        }
        out.withUnsafeMutableBufferPointer { o in
          for x in 0..<w { o[y * w + x] = UInt8(max(0, min(255, (row[x] * 255).rounded()))) }
        }
      }
      return out
    }
  }
}
