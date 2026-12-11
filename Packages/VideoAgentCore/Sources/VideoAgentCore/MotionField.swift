// How each part of a footage frame moves, for Motion blur (MotionBlur.swift): the frame against the one after it
// (`ahead`) and the one before it (`behind`), worked out on a small copy of the upright frame (320 px on its long side)
// by matching blocks coarse to fine and then each pixel against its own block's and its neighbours' movements, so a thin
// thing moving fast over a still background keeps its own movement and the background its own. Plain arithmetic on the
// CPU: the same numbers on every Mac, so the preview and every render smear alike.
//   Worked out once per footage frame and kept in the caches (MotionFields), by the file, its rotation and the frame's
// time: the editor works the frames out when Motion blur is applied (the "Applying motion blur…" box), the render any
// it finds missing, and a split, trim or duplicate of the same footage reads the same ones.
import Foundation
import CoreImage
import CoreGraphics
import AVFoundation
import CryptoKit

/// One footage frame's movement: pixels of its small copy a frame (x right, y down), towards the next frame and from
/// the one before (both forward in time).
public struct MotionField: Sendable, Equatable {
  public let width: Int, height: Int
  /// Per pixel, x then y, rows from the top: where it's going (to the next frame) and how it came (from the one before).
  public let ahead: [SIMD2<Float>], behind: [SIMD2<Float>]
  /// The fastest movement either way, small-copy pixels a frame.
  public let fastest: Double
  /// The kernel's pictures of it, made once per block size (a frame shown again, or held, draws without making them again).
  private let made = Made()

  public init(width: Int, height: Int, ahead: [SIMD2<Float>], behind: [SIMD2<Float>]) {
    self.width = width; self.height = height; self.ahead = ahead; self.behind = behind
    var m: Float = 0
    for list in [ahead, behind] { list.withUnsafeBufferPointer { b in for v in b { m = max(m, v.x * v.x + v.y * v.y) } } }
    fastest = Double(m.squareRoot())
  }

  public static func == (a: MotionField, b: MotionField) -> Bool {
    a.width == b.width && a.height == b.height && a.ahead == b.ahead && a.behind == b.behind
  }

  final class Made: @unchecked Sendable {
    let lock = NSLock()
    var pictures: [Int: (ahead: CIImage, behind: CIImage, aheadMax: CIImage, behindMax: CIImage)] = [:]
    var far: [Int: (ahead: CIImage, behind: CIImage)] = [:]
  }

  func tiles(_ tile: Int) -> (Int, Int) { ((width + tile - 1) / tile, (height + tile - 1) / tile) }

  /// The kernel's pictures: each way's movement (one picture pixel a field pixel), and its fastest within a `tile`-wide
  /// block or the 8 round it (one pixel a block); x and y in red and green, field pixels a frame, y up. Made once per tile.
  func pictures(tile: Int) -> (ahead: CIImage, behind: CIImage, aheadMax: CIImage, behindMax: CIImage) {
    made.lock.lock(); defer { made.lock.unlock() }
    if let p = made.pictures[tile] { return p }
    let size = tiles(tile)
    let p = (Self.image(ahead, width, height), Self.image(behind, width, height),
             Self.image(neighbourMax(ahead, tile: tile), size.0, size.1), Self.image(neighbourMax(behind, tile: tile), size.0, size.1))
    made.pictures[tile] = p
    return p
  }

  /// Each way's fastest within `rings` blocks of a `tile`-wide block (one pixel a block, as `pictures`' maxima): on a
  /// sped-up piece, what a still pixel takes in as it passes from further away than the next block. Made once per tile
  /// and reach.
  func farPictures(tile: Int, rings: Int) -> (ahead: CIImage, behind: CIImage) {
    if rings <= 1 { let p = pictures(tile: tile); return (p.aheadMax, p.behindMax) }
    made.lock.lock(); defer { made.lock.unlock() }
    let key = tile * 64 + rings
    if let p = made.far[key] { return p }
    let size = tiles(tile)
    let p = (Self.image(neighbourMax(ahead, tile: tile, rings: rings), size.0, size.1), Self.image(neighbourMax(behind, tile: tile, rings: rings), size.0, size.1))
    made.far[key] = p
    return p
  }

  /// For each `tile`×`tile` block, the fastest movement in it or the 8 blocks round it (so a still pixel knows what's
  /// passing near it), as a smaller field of blocks; `rings` blocks round it instead of one, when asked.
  func neighbourMax(_ v: [SIMD2<Float>], tile: Int, rings: Int = 1) -> [SIMD2<Float>] {
    let (tw, th) = tiles(tile), W = width, H = height
    var maxes = [SIMD2<Float>](repeating: .zero, count: tw * th), power = [Float](repeating: 0, count: tw * th)
    v.withUnsafeBufferPointer { V in
      maxes.withUnsafeMutableBufferPointer { M in
        power.withUnsafeMutableBufferPointer { P in
          for y in 0..<H {
            let row = (y / tile) * tw
            for x in 0..<W {
              let u = V[y * W + x], m = u.x * u.x + u.y * u.y, k = row + x / tile
              if m > P[k] { P[k] = m; M[k] = u }
            }
          }
        }
      }
    }
    var out = maxes
    for ty in 0..<th {
      for tx in 0..<tw {
        var best = SIMD2<Float>.zero, bm: Float = 0
        for y in max(0, ty - rings)...min(th - 1, ty + rings) {
          for x in max(0, tx - rings)...min(tw - 1, tx + rings) where power[y * tw + x] > bm { bm = power[y * tw + x]; best = maxes[y * tw + x] }
        }
        out[ty * tw + tx] = best
      }
    }
    return out
  }

  /// Where anything moves at least `minimum` field pixels a frame, or is next to something that does (each `tile` block
  /// with its neighbours', `rings` blocks out): 1 there, 0 elsewhere, one pixel a block, rows from the top.
  func movingBlocks(tile: Int, minimum: Float, rings: Int = 1) -> (Int, Int, [Float]) {
    let (tw, th) = tiles(tile)
    let a = neighbourMax(ahead, tile: tile, rings: rings), b = neighbourMax(behind, tile: tile, rings: rings)
    let m2 = minimum * minimum
    return (tw, th, (0..<(tw * th)).map { i in (a[i] * a[i]).sum() >= m2 || (b[i] * b[i]).sum() >= m2 ? 1 : 0 })
  }

  /// `v` (w × h, rows from the top) as a picture: x and y in red and green, y up. (A bitmap's first row is the top.)
  static func image(_ v: [SIMD2<Float>], _ w: Int, _ h: Int) -> CIImage {
    var data = [Float](repeating: 1, count: w * h * 4)
    v.withUnsafeBufferPointer { V in
      data.withUnsafeMutableBufferPointer { D in
        for i in 0..<(w * h) { D[i * 4] = V[i].x; D[i * 4 + 1] = -V[i].y; D[i * 4 + 2] = 0 }
      }
    }
    return CIImage(bitmapData: Data(bytes: data, count: data.count * 4), bytesPerRow: w * 16, size: CGSize(width: w, height: h),
                   format: .RGBAf, colorSpace: nil)
  }
}

/// Why the movement couldn't be worked out: a read cut short for a passing reason (the app sent to the background, the
/// media server reset: trying again works, and what was worked out is kept), or footage that can't be read at all.
public enum MotionFieldFailure: Error, Sendable {
  case interrupted, unreadable
  /// AVFoundation's error, sorted: the passing ones (interrupted, reset, out of memory for now) are `interrupted`.
  static func of(_ e: Error?) -> MotionFieldFailure {
    guard let e = e as NSError? else { return .interrupted }
    if e.domain == AVFoundationErrorDomain, [-11819, -11847, -11803, -11872, -11800].contains(e.code) { return .interrupted }
    if e.domain == NSPOSIXErrorDomain || e.domain == NSOSStatusErrorDomain { return .interrupted }
    return .unreadable
  }
}

/// Working out a footage frame's movement against another (`flow`), and keeping each frame's in the caches.
public enum MotionFields {
  /// The small copy's long side, pixels.
  public static let side = 320
  /// Changes when the way it's worked out changes, so kept fields from before are made again.
  static let version = 17

  // MARK: the movement between two frames

  /// A grey picture, rows from the top, 0…1.
  public struct Grey: Sendable {
    public let width: Int, height: Int
    public var pixels: [Float]
    public init(width: Int, height: Int, pixels: [Float]) { self.width = width; self.height = height; self.pixels = pixels }
    @inline(__always) func at(_ x: Int, _ y: Int) -> Float {
      pixels[min(height - 1, max(0, y)) * width + min(width - 1, max(0, x))]
    }
    /// Half the size, anti-aliased with a centred [1, 3, 3, 1]/8 separable filter so fine texture forms clean matchable
    /// blobs at coarse pyramid levels without shifting sub-pixel alignment.
    func halved() -> Grey {
      let w = max(1, width / 2), h = max(1, height / 2)
      let W = width, H = height
      var tmp = [Float](repeating: 0, count: H * w)
      var out = [Float](repeating: 0, count: h * w)
      pixels.withUnsafeBufferPointer { P in
        tmp.withUnsafeMutableBufferPointer { T in
          for y in 0..<H {
            let row = y * W, trow = y * w
            for x in 0..<w {
              let x0 = max(0, 2 * x - 1), x1 = min(W - 1, 2 * x)
              let x2 = min(W - 1, 2 * x + 1), x3 = min(W - 1, 2 * x + 2)
              T[trow + x] = (P[row + x0] + 3 * P[row + x1] + 3 * P[row + x2] + P[row + x3]) * 0.125
            }
          }
        }
      }
      tmp.withUnsafeBufferPointer { T in
        out.withUnsafeMutableBufferPointer { O in
          for y in 0..<h {
            let y0 = max(0, 2 * y - 1) * w, y1 = min(H - 1, 2 * y) * w
            let y2 = min(H - 1, 2 * y + 1) * w, y3 = min(H - 1, 2 * y + 2) * w
            let orow = y * w
            for x in 0..<w {
              O[orow + x] = (T[y0 + x] + 3 * T[y1 + x] + 3 * T[y2 + x] + T[y3 + x]) * 0.125
            }
          }
        }
      }
      return Grey(width: w, height: h, pixels: out)
    }
    /// Half the size, each pixel the mean of four (used by crisp block matching on slow/local-object frames).
    func halvedBox() -> Grey {
      let w = max(1, width / 2), h = max(1, height / 2)
      var out = [Float](repeating: 0, count: w * h)
      for y in 0..<h { for x in 0..<w {
        out[y * w + x] = (at(2 * x, 2 * y) + at(2 * x + 1, 2 * y) + at(2 * x, 2 * y + 1) + at(2 * x + 1, 2 * y + 1)) / 4
      } }
      return Grey(width: w, height: h, pixels: out)
    }
  }

  static let block = 8, margin = 2

  /// Bilinear sample of a grey buffer at `(fx, fy)`, clamped to the border.
  @inline(__always) private static func sampleBilinear(_ P: UnsafeBufferPointer<Float>, _ W: Int, _ H: Int, _ fx: Float, _ fy: Float) -> Float {
    let cx = max(0, min(Float(W - 1), fx)), cy = max(0, min(Float(H - 1), fy))
    let x0 = Int(cx), y0 = Int(cy)
    let x1 = min(W - 1, x0 + 1), y1 = min(H - 1, y0 + 1)
    let tx = cx - Float(x0), ty = cy - Float(y0)
    let r0 = y0 * W, r1 = y1 * W
    let v0 = P[r0 + x0] + (P[r0 + x1] - P[r0 + x0]) * tx
    let v1 = P[r1 + x0] + (P[r1 + x1] - P[r1 + x0]) * tx
    return v0 + (v1 - v0) * ty
  }

  /// Upsamples a dense vector field `(cw × ch)` to `(fw × fh)` with exact cell-centre alignment and scale ratio.
  private static func upsampleFlow(_ src: [SIMD2<Float>], _ cw: Int, _ ch: Int, to fw: Int, _ fh: Int) -> [SIMD2<Float>] {
    var dst = [SIMD2<Float>](repeating: .zero, count: fw * fh)
    let sx = Float(fw) / Float(cw), sy = Float(fh) / Float(ch)
    let invSx = 1 / sx, invSy = 1 / sy
    src.withUnsafeBufferPointer { S in
      dst.withUnsafeMutableBufferPointer { D in
        for y in 0..<fh {
          let fy = max(0, min(Float(ch - 1), (Float(y) + 0.5) * invSy - 0.5))
          let y0 = Int(fy), y1 = min(ch - 1, y0 + 1), ty = fy - Float(y0)
          let r0 = y0 * cw, r1 = y1 * cw, drow = y * fw
          for x in 0..<fw {
            let fx = max(0, min(Float(cw - 1), (Float(x) + 0.5) * invSx - 0.5))
            let x0 = Int(fx), x1 = min(cw - 1, x0 + 1), tx = fx - Float(x0)
            let v0 = S[r0 + x0] + (S[r0 + x1] - S[r0 + x0]) * tx
            let v1 = S[r1 + x0] + (S[r1 + x1] - S[r1 + x0]) * tx
            let v = v0 + (v1 - v0) * ty
            D[drow + x] = SIMD2(v.x * sx, v.y * sy)
          }
        }
      }
    }
    return dst
  }

  /// Edge-aware, confidence-weighted Gauss-Seidel diffusion of `u` anchored to `(data, conf)`: propagates smooth
  /// rotational/shearing flow across low-confidence gaps and plain interiors while respecting luminance edges.
  private static func diffuseFlow(
    _ u: inout [SIMD2<Float>], data: [SIMD2<Float>], conf: [Float],
    grey: [Float], width W: Int, height H: Int,
    iterations: Int, dataWeight: Float, edgeSigma: Float
  ) {
    guard W > 1, H > 1, iterations > 0 else { return }
    let n = W * H
    var wx = [Float](repeating: 0, count: n)
    var wy = [Float](repeating: 0, count: n)
    let invSig = 1 / edgeSigma
    grey.withUnsafeBufferPointer { G in
      wx.withUnsafeMutableBufferPointer { WX in
        wy.withUnsafeMutableBufferPointer { WY in
          for y in 0..<H {
            let row = y * W
            for x in 0..<(W - 1) { WX[row + x] = exp(-abs(G[row + x + 1] - G[row + x]) * invSig) }
          }
          for y in 0..<(H - 1) {
            let row = y * W, nextRow = (y + 1) * W
            for x in 0..<W { WY[row + x] = exp(-abs(G[nextRow + x] - G[row + x]) * invSig) }
          }
        }
      }
    }
    u.withUnsafeMutableBufferPointer { U in
      data.withUnsafeBufferPointer { D in
        conf.withUnsafeBufferPointer { C in
          wx.withUnsafeBufferPointer { WX in
            wy.withUnsafeBufferPointer { WY in
              for iter in 0..<iterations {
                let rev = (iter & 1) == 1
                let ys = rev ? stride(from: H - 1, through: 0, by: -1) : stride(from: 0, through: H - 1, by: 1)
                for y in ys {
                  let row = y * W
                  let xs = rev ? stride(from: W - 1, through: 0, by: -1) : stride(from: 0, through: W - 1, by: 1)
                  for x in xs {
                    let i = row + x
                    let wd = dataWeight * C[i]
                    var sum = D[i] * wd
                    var wsum = wd
                    if x > 0 { let w = WX[i - 1]; sum += U[i - 1] * w; wsum += w }
                    if x + 1 < W { let w = WX[i]; sum += U[i + 1] * w; wsum += w }
                    if y > 0 { let w = WY[i - W]; sum += U[i - W] * w; wsum += w }
                    if y + 1 < H { let w = WY[i]; sum += U[i + W] * w; wsum += w }
                    if wsum > 1e-6 { U[i] = sum / wsum }
                  }
                }
              }
            }
          }
        }
      }
    }
  }

  /// A globally verified 6-parameter affine motion model fitted to a horizontal band of the frame:
  /// `u(x, y) = a0 + a1*(x - cx) + a2*(y - cy)`, `v(x, y) = b0 + b1*(x - cx) + b2*(y - cy)` in `level 0` pixel units.
  /// Captures fast pans (up to ~500 px/frame), fast zooms, and orbiting/shearing planes (rotation + perspective shear)
  /// cleanly across whole bands before local Warped DIS refines every pixel.
  private struct AffineBand {
    let y0Frac: Float, y1Frac: Float
    let padTop: Float, padBot: Float
    let cx0: Float, cy0: Float
    let a0: Float, a1: Float, a2: Float
    let b0: Float, b1: Float, b2: Float
    let ratio: Float

    @inline(__always) func covers(_ y: Int, height H: Int) -> Bool {
      let yf = (Float(y) + 0.5) / Float(max(1, H))
      return yf >= y0Frac - padTop && yf <= y1Frac + padBot
    }

    @inline(__always) func strictlyInside(_ y: Int, height H: Int) -> Bool {
      let yf = (Float(y) + 0.5) / Float(max(1, H))
      return yf >= y0Frac && yf <= y1Frac
    }

    /// Velocity in pixels at pyramid level `(W, H)` for pixel `(x, y)`, given level-0 size `(W0, H0)`.
    @inline(__always) func velocity(at x: Float, _ y: Float, levelW: Int, levelH: Int, baseW: Int, baseH: Int) -> SIMD2<Float> {
      let sx = Float(levelW) / Float(baseW), sy = Float(levelH) / Float(baseH)
      let x0 = (x + 0.5) / sx - 0.5
      let y0 = (y + 0.5) / sy - 0.5
      let dx = x0 - cx0, dy = y0 - cy0
      return SIMD2((a0 + a1 * dx + a2 * dy) * sx, (b0 + b1 * dx + b2 * dy) * sy)
    }
  }

  /// Solves a 6×6 linear system `M * x = rhs` via Gaussian elimination with partial pivoting; returns `nil` if singular.
  private static func solve6x6(_ mat: [Double], _ rhs: [Double]) -> [Double]? {
    var a = mat
    var b = rhs
    for col in 0..<6 {
      var piv = col, best = abs(a[col * 6 + col])
      for r in (col + 1)..<6 {
        let v = abs(a[r * 6 + col])
        if v > best { best = v; piv = r }
      }
      if best < 1e-10 { return nil }
      if piv != col {
        for c in col..<6 { let t = a[col * 6 + c]; a[col * 6 + c] = a[piv * 6 + c]; a[piv * 6 + c] = t }
        let tb = b[col]; b[col] = b[piv]; b[piv] = tb
      }
      let inv = 1.0 / a[col * 6 + col]
      for r in (col + 1)..<6 {
        let f = a[r * 6 + col] * inv
        for c in (col + 1)..<6 { a[r * 6 + c] -= f * a[col * 6 + c] }
        b[r] -= f * b[col]
      }
    }
    var x = [Double](repeating: 0, count: 6)
    for r in stride(from: 5, through: 0, by: -1) {
      var s = b[r]
      for c in (r + 1)..<6 { s -= a[r * 6 + c] * x[c] }
      x[r] = s / a[r * 6 + r]
    }
    return x
  }

  /// Fits globally-verified 6-parameter affine motion proposals on `All`, `Top`, `Mid`, `Bot` horizontal bands at `L2`
  /// (with `L3` translation sweep and `L1` polish). Fast (~0.4 ms) and strict: rejects slow/small-object frames and
  /// compares warped vs still MAD over the exact same in-bounds mask so random noise never produces a false proposal.
  private static func fitAffineBands(_ pa: [Grey], _ pb: [Grey], quiet2: Float) -> [AffineBand] {
    guard pa.count >= 4 else { return [] }
    let baseW = pa[0].width, baseH = pa[0].height
    let A1 = pa[1], B1 = pb[1]
    let A2 = pa[2], B2 = pb[2]
    let A3 = pa[3], B3 = pb[3]
    let W1 = A1.width, H1 = A1.height
    let W2 = A2.width, H2 = A2.height
    let W3 = A3.width, H3 = A3.height
    guard W2 >= 16, H2 >= 16, W3 >= 8, H3 >= 8 else { return [] }

    // Precompute gradients of A2 and A1 (needed for Huber IRLS Gauss-Newton).
    var gx2 = [Float](repeating: 0, count: W2 * H2)
    var gy2 = [Float](repeating: 0, count: W2 * H2)
    A2.pixels.withUnsafeBufferPointer { P in
      gx2.withUnsafeMutableBufferPointer { GX in
        gy2.withUnsafeMutableBufferPointer { GY in
          for y in 0..<H2 {
            let r = y * W2, ru = max(0, y - 1) * W2, rd = min(H2 - 1, y + 1) * W2
            for x in 0..<W2 {
              GX[r + x] = 0.5 * (P[r + min(W2 - 1, x + 1)] - P[r + max(0, x - 1)])
              GY[r + x] = 0.5 * (P[rd + x] - P[ru + x])
            }
          }
        }
      }
    }

    var gx1 = [Float](repeating: 0, count: W1 * H1)
    var gy1 = [Float](repeating: 0, count: W1 * H1)
    A1.pixels.withUnsafeBufferPointer { P in
      gx1.withUnsafeMutableBufferPointer { GX in
        gy1.withUnsafeMutableBufferPointer { GY in
          for y in 0..<H1 {
            let r = y * W1, ru = max(0, y - 1) * W1, rd = min(H1 - 1, y + 1) * W1
            for x in 0..<W1 {
              GX[r + x] = 0.5 * (P[r + min(W1 - 1, x + 1)] - P[r + max(0, x - 1)])
              GY[r + x] = 0.5 * (P[rd + x] - P[ru + x])
            }
          }
        }
      }
    }

    let bandSpecs: [(Float, Float, Float, Float, Bool)] = [
      (0.05, 0.95, 0.05, 0.05, true),   // Whole frame (pan / zoom / whip)
      (0.00, 0.38, 0.00, 0.06, false),  // Top band (scenery / sky)
      (0.34, 0.66, 0.04, 0.04, false),  // Middle band (horizon / subject / gravel)
      (0.58, 1.00, 0.06, 0.00, false),  // Bottom band (ground / road)
    ]

    var subBands: [AffineBand] = []
    var wholeBand: AffineBand? = nil
    var wholeCoversAllChangingSubBands = true
    var anySubBandBeatWhole = false

    A2.pixels.withUnsafeBufferPointer { PA2 in
      B2.pixels.withUnsafeBufferPointer { PB2 in
        A3.pixels.withUnsafeBufferPointer { PA3 in
          B3.pixels.withUnsafeBufferPointer { PB3 in
            A1.pixels.withUnsafeBufferPointer { PA1 in
              B1.pixels.withUnsafeBufferPointer { PB1 in
                gx2.withUnsafeBufferPointer { GX2 in
                  gy2.withUnsafeBufferPointer { GY2 in
                    gx1.withUnsafeBufferPointer { GX1 in
                      gy1.withUnsafeBufferPointer { GY1 in
                        // Evaluates an affine vector `p = (a0, a1, a2, b0, b1, b2)` on `A2` vs `B2` inside `[y0..<y1]`
                        // over the exact same in-bounds mask for both warped and still.
                        func evalL2(_ p: [Double], y0: Int, y1: Int, cx: Float, cy: Float, stride s: Int) -> (ratio: Float, err: Float, still: Float, frac: Float) {
                          let maxX = Float(W2) - 1.5, maxY = Float(H2) - 1.5
                          var errSum: Float = 0, stillSum: Float = 0, inCnt = 0, totCnt = 0
                          let a0 = Float(p[0]), a1 = Float(p[1]), a2 = Float(p[2])
                          let b0 = Float(p[3]), b1 = Float(p[4]), b2 = Float(p[5])
                          var y = y0
                          while y < y1 {
                            let dy = Float(y) - cy, r = y * W2
                            var x = 0
                            while x < W2 {
                              totCnt += 1
                              let dx = Float(x) - cx
                              let wx = Float(x) + a0 + a1 * dx + a2 * dy
                              let wy = Float(y) + b0 + b1 * dx + b2 * dy
                              if wx >= 0.5 && wx <= maxX && wy >= 0.5 && wy <= maxY {
                                let av = PA2[r + x]
                                errSum += abs(sampleBilinear(PB2, W2, H2, wx, wy) - av)
                                stillSum += abs(PB2[r + x] - av)
                                inCnt += 1
                              }
                              x += s
                            }
                            y += s
                          }
                          let frac = Float(inCnt) / Float(max(1, totCnt))
                          if frac < 0.45 || inCnt < 24 { return (1.0, .infinity, 0, frac) }
                          let err = errSum / Float(inCnt), still = stillSum / Float(inCnt)
                          if still < 1e-4 { return (1.0, err, still, frac) }
                          return (err / still, err, still, frac)
                        }

                        // Huber IRLS Gauss-Newton 6-parameter affine refinement on `(PA, PB, GX, GY)` over `[y0..<y1]`.
                        func refineGN(
                          _ pInit: [Double],
                          PA: UnsafeBufferPointer<Float>, PB: UnsafeBufferPointer<Float>,
                          GX: UnsafeBufferPointer<Float>, GY: UnsafeBufferPointer<Float>,
                          W: Int, H: Int, y0: Int, y1: Int, cx: Float, cy: Float, stride s: Int, iters: Int
                        ) -> [Double] {
                          var p = pInit
                          let maxX = Float(W) - 1.5, maxY = Float(H) - 1.5
                          let totEst = ((y1 - y0 + s - 1) / s) * ((W + s - 1) / s)
                          let minIn = max(24, Int(Float(totEst) * 0.42))
                          let diagReg: [Double] = [0.01, 0.25, 0.25, 0.01, 0.25, 0.25]
                          let maxStep: [Double] = [2.0, 0.06, 0.06, 2.0, 0.06, 0.06]
                          for _ in 0..<iters {
                            var hmat = [Double](repeating: 0, count: 36)
                            var bvec = [Double](repeating: 0, count: 6)
                            var inCnt = 0
                            let a0 = Float(p[0]), a1 = Float(p[1]), a2 = Float(p[2])
                            let b0 = Float(p[3]), b1 = Float(p[4]), b2 = Float(p[5])
                            var y = y0
                            while y < y1 {
                              let dy = Float(y) - cy, r = y * W
                              var x = 0
                              while x < W {
                                let dx = Float(x) - cx
                                let wx = Float(x) + a0 + a1 * dx + a2 * dy
                                let wy = Float(y) + b0 + b1 * dx + b2 * dy
                                if wx >= 0.5 && wx <= maxX && wy >= 0.5 && wy <= maxY {
                                  let i = r + x
                                  let res = Double(sampleBilinear(PB, W, H, wx, wy) - PA[i])
                                  let wt = min(1.0, 0.08 / max(1e-4, abs(res)))
                                  let gx = Double(GX[i]), gy = Double(GY[i])
                                  let dxd = Double(dx), dyd = Double(dy)
                                  let j0 = gx, j1 = gx * dxd, j2 = gx * dyd
                                  let j3 = gy, j4 = gy * dxd, j5 = gy * dyd
                                  let j = (j0, j1, j2, j3, j4, j5)
                                  let wj0 = wt * j0, wj1 = wt * j1, wj2 = wt * j2
                                  let wj3 = wt * j3, wj4 = wt * j4, wj5 = wt * j5
                                  // Accumulate symmetric 6×6 upper triangle + RHS
                                  hmat[0] += wj0 * j.0; hmat[1] += wj0 * j.1; hmat[2] += wj0 * j.2; hmat[3] += wj0 * j.3; hmat[4] += wj0 * j.4; hmat[5] += wj0 * j.5
                                  hmat[7] += wj1 * j.1; hmat[8] += wj1 * j.2; hmat[9] += wj1 * j.3; hmat[10] += wj1 * j.4; hmat[11] += wj1 * j.5
                                  hmat[14] += wj2 * j.2; hmat[15] += wj2 * j.3; hmat[16] += wj2 * j.4; hmat[17] += wj2 * j.5
                                  hmat[21] += wj3 * j.3; hmat[22] += wj3 * j.4; hmat[23] += wj3 * j.5
                                  hmat[28] += wj4 * j.4; hmat[29] += wj4 * j.5
                                  hmat[35] += wj5 * j.5
                                  bvec[0] += wj0 * res; bvec[1] += wj1 * res; bvec[2] += wj2 * res
                                  bvec[3] += wj3 * res; bvec[4] += wj4 * res; bvec[5] += wj5 * res
                                  inCnt += 1
                                }
                                x += s
                              }
                              y += s
                            }
                            if inCnt < minIn { break }
                            for r in 0..<6 {
                              hmat[r * 6 + r] += diagReg[r]
                              for c in 0..<r { hmat[r * 6 + c] = hmat[c * 6 + r] }
                            }
                            guard let dp = solve6x6(hmat, bvec) else { break }
                            var maxMove: Double = 0
                            for k in 0..<6 {
                              let stepK = max(-maxStep[k], min(maxStep[k], -dp[k]))
                              p[k] += stepK
                              if k == 0 || k == 3 { maxMove = max(maxMove, abs(stepK)) }
                            }
                            if maxMove < 0.03 && abs(dp[1]) + abs(dp[2]) + abs(dp[4]) + abs(dp[5]) < 0.002 { break }
                          }
                          return p
                        }

                        for (yf0, yf1, padTop, padBot, isWhole) in bandSpecs {
                          let y0_2 = Int(Float(H2) * yf0), y1_2 = min(H2, max(y0_2 + 6, Int(Float(H2) * yf1)))
                          let y0_3 = Int(Float(H3) * yf0), y1_3 = min(H3, max(y0_3 + 3, Int(Float(H3) * yf1)))
                          var still2All: Float = 0
                          let bandPixels = max(1, (y1_2 - y0_2) * W2)
                          for y in y0_2..<y1_2 {
                            let r = y * W2
                            for x in 0..<W2 { still2All += abs(PA2[r + x] - PB2[r + x]) }
                          }
                          still2All /= Float(bandPixels)
                          if still2All < 0.003 { continue }
                          // Reject bands where only a tiny isolated object changed (e.g. one thin bar over flat/grainy
                          // background): a global camera pan/zoom/orbit moves a wide share of the band.
                          let chgThresh = max(0.003, 0.5 * still2All)
                          var chgCnt = 0
                          for y in y0_2..<y1_2 {
                            let r = y * W2
                            for x in 0..<W2 where abs(PA2[r + x] - PB2[r + x]) > chgThresh { chgCnt += 1 }
                          }
                          if Float(chgCnt) / Float(bandPixels) < 0.22 { continue }

                          let cx2 = Float(W2) * 0.5, cy2 = Float(y0_2 + y1_2) * 0.5
                          let sx32 = Float(W2) / Float(W3), sy32 = Float(H2) / Float(H3)

                          // Check whether `wholeBand` actually explains this changing sub-band before any early exit
                          // (so opposite-direction parallax never lets `wholeBand` hijack a band it failed to explain).
                          var wholeRatioOnBand: Float = 1.0
                          if !isWhole, let wb = wholeBand {
                            let sx02 = Double(W2) / Double(baseW), sy02 = Double(H2) / Double(baseH)
                            let dyShift = Double(cy2) - Double(wb.cy0) * sy02
                            let wp = [
                              (Double(wb.a0) + Double(wb.a2) * (dyShift / sy02)) * sx02,
                              Double(wb.a1), Double(wb.a2) * (sx02 / sy02),
                              (Double(wb.b0) + Double(wb.b2) * (dyShift / sy02)) * sy02,
                              Double(wb.b1) * (sy02 / sx02), Double(wb.b2)
                            ]
                            wholeRatioOnBand = evalL2(wp, y0: y0_2, y1: y1_2, cx: cx2, cy: cy2, stride: 1).ratio
                            if wholeRatioOnBand > 0.85 { wholeCoversAllChangingSubBands = false }
                          }

                          // 1. Fast L3 pure translation sweep (same-mask ratio).
                          var bestTrRatio: Float = 1.0, bestTrDx = 0, bestTrDy = 0
                          let rx3 = min(12, W3 / 2 + 2), ry3 = min(6, H3 / 3)
                          let minW3 = max(8, Int(Float(W3) * 0.42)), minH3 = max(3, Int(Float(y1_3 - y0_3) * 0.6))
                          for dy in -ry3...ry3 {
                            let by0 = max(y0_3, -dy), by1 = min(y1_3, H3 - dy)
                            if by1 - by0 < minH3 { continue }
                            for dx in -rx3...rx3 {
                              if dx == 0 && dy == 0 { continue }
                              let bx0 = max(0, -dx), bx1 = min(W3, W3 - dx)
                              if bx1 - bx0 < minW3 { continue }
                              var mSum: Float = 0, sSum: Float = 0
                              for y in by0..<by1 {
                                let ar = y * W3, br = (y + dy) * W3 + dx
                                for x in bx0..<bx1 {
                                  let av = PA3[ar + x]
                                  mSum += abs(PB3[br + x] - av)
                                  sSum += abs(PB3[ar + x] - av)
                                }
                              }
                              if sSum < 1e-4 { continue }
                              let cnt = Float((by1 - by0) * (bx1 - bx0))
                              let r = (mSum / cnt + 0.0001 * Float(abs(dx) + abs(dy))) / (sSum / cnt)
                              if r < bestTrRatio { bestTrRatio = r; bestTrDx = dx; bestTrDy = dy }
                            }
                          }

                          // Collect fast initial seeds: zero (catches smooth slow/medium zooms & turns immediately),
                          // L3 translation winner, and the 4 isotropic zoom seeds.
                          var seeds: [[Double]] = [[0, 0, 0, 0, 0, 0]]
                          if bestTrDx != 0 || bestTrDy != 0 {
                            seeds.append([Double(Float(bestTrDx) * sx32), 0, 0, Double(Float(bestTrDy) * sy32), 0, 0])
                          }
                          if still2All > 0.015 {
                            var bestZRatio: Float = 0.94
                            var bestZSeed: [Double]? = nil
                            for zv in [-0.12, -0.06, 0.06, 0.12] {
                              let cand = [0.0, zv, 0.0, 0.0, 0.0, zv]
                              let ev = evalL2(cand, y0: y0_2, y1: y1_2, cx: cx2, cy: cy2, stride: 2)
                              if ev.ratio < bestZRatio { bestZRatio = ev.ratio; bestZSeed = cand }
                            }
                            if let zs = bestZSeed { seeds.append(zs) }
                          }

                          // Refine fast seeds first with Huber IRLS Gauss-Newton at L2.
                          var bestScore: Float = .infinity
                          var bestEval: (ratio: Float, err: Float, still: Float, frac: Float) = (1, .infinity, 0, 0)
                          var bestP: [Double] = [0, 0, 0, 0, 0, 0]
                          for s in seeds {
                            let p = refineGN(s, PA: PA2, PB: PB2, GX: GX2, GY: GY2, W: W2, H: H2,
                                             y0: y0_2, y1: y1_2, cx: cx2, cy: cy2, stride: 1, iters: 6)
                            if max(abs(p[1]), abs(p[2]), abs(p[4]), abs(p[5])) > 0.68 { continue }
                            let ev = evalL2(p, y0: y0_2, y1: y1_2, cx: cx2, cy: cy2, stride: 1)
                            let pen = 0.003 * Float(abs(p[0]) + abs(p[3])) / Float(W2)
                            let sc = ev.ratio + pen
                            if sc < bestScore { bestScore = sc; bestEval = ev; bestP = p }
                          }

                          // Only run the coarse shear+rotation grid when fast seeds did NOT already explain the band
                          // cleanly (e.g. a fast orbiting ground plane with large sweep + shear + turn).
                          if bestEval.ratio > 0.50 && still2All > 0.02 {
                            var bestAfRatio: Float = 0.94
                            var bestAfSeed: [Double]? = nil
                            let uSteps: [Double] = [-12, -9, -6, -3, 0, 3, 6, 9, 12]
                            let a2Steps: [Double] = [-0.50, -0.25, 0.0, 0.25, 0.50]
                            let b1Steps: [Double] = [-0.25, 0.0, 0.25]
                            for u0 in uSteps {
                              for a2v in a2Steps {
                                for b1v in b1Steps {
                                  if u0 == 0 && a2v == 0 && b1v == 0 { continue }
                                  let cand = [u0, 0.0, a2v, 0.0, b1v, 0.0]
                                  let ev = evalL2(cand, y0: y0_2, y1: y1_2, cx: cx2, cy: cy2, stride: 2)
                                  if ev.ratio < bestAfRatio { bestAfRatio = ev.ratio; bestAfSeed = cand }
                                }
                              }
                            }
                            if let s = bestAfSeed {
                              let p = refineGN(s, PA: PA2, PB: PB2, GX: GX2, GY: GY2, W: W2, H: H2,
                                               y0: y0_2, y1: y1_2, cx: cx2, cy: cy2, stride: 1, iters: 6)
                              if max(abs(p[1]), abs(p[2]), abs(p[4]), abs(p[5])) <= 0.68 {
                                let ev = evalL2(p, y0: y0_2, y1: y1_2, cx: cx2, cy: cy2, stride: 1)
                                let pen = 0.003 * Float(abs(p[0]) + abs(p[3])) / Float(W2)
                                let sc = ev.ratio + pen
                                if sc < bestScore { bestScore = sc; bestEval = ev; bestP = p }
                              }
                            }
                          }

                          guard bestEval.ratio < 0.76, (bestEval.still - bestEval.err) >= max(0.0008, 0.25 * quiet2) else { continue }

                          // Convert L2 affine to L1 for a quick 3-iter stride-2 sub-pixel polish, then to L0 units.
                          let sx21 = Double(W1) / Double(W2), sy21 = Double(H1) / Double(H2)
                          let y0_1 = Int(Float(H1) * yf0), y1_1 = min(H1, max(y0_1 + 8, Int(Float(H1) * yf1)))
                          let cx1 = Float(W1) * 0.5, cy1 = Float(y0_1 + y1_1) * 0.5
                          let p1Init = [bestP[0] * sx21, bestP[1], bestP[2] * (sx21 / sy21),
                                        bestP[3] * sy21, bestP[4] * (sy21 / sx21), bestP[5]]
                          let p1 = refineGN(p1Init, PA: PA1, PB: PB1, GX: GX1, GY: GY1, W: W1, H: H1,
                                            y0: y0_1, y1: y1_1, cx: cx1, cy: cy1, stride: 2, iters: 3)
                          let useP1 = max(abs(p1[1]), abs(p1[2]), abs(p1[4]), abs(p1[5])) <= 0.70

                          let sx10 = Double(baseW) / Double(W1), sy10 = Double(baseH) / Double(H1)
                          let pFin = useP1 ? p1 : p1Init
                          let a0 = Float(pFin[0] * sx10), a1 = Float(pFin[1]), a2 = Float(pFin[2] * (sx10 / sy10))
                          let b0 = Float(pFin[3] * sy10), b1 = Float(pFin[4] * (sy10 / sx10)), b2 = Float(pFin[5])
                          let cx0 = Float(baseW) * 0.5, cy0 = (yf0 + yf1) * 0.5 * Float(baseH)

                          // Check speed range in level-0 px: only activate parametric band proposals for fast motion
                          // (>= 7 small-copy px ≈ 42 px/f at 1080p) and within plausible bounds (<= 96 px).
                          let hw = Float(baseW) * 0.5, hh = (yf1 - yf0) * 0.5 * Float(baseH)
                          var maxSpd: Float = 0
                          for sx in [-hw, hw] {
                            for sy in [-hh, hh] {
                              let vx = a0 + a1 * sx + a2 * sy, vy = b0 + b1 * sx + b2 * sy
                              maxSpd = max(maxSpd, (vx * vx + vy * vy).squareRoot())
                            }
                          }
                          guard maxSpd >= 9.5 && maxSpd <= 130.0 else { continue }

                          let band = AffineBand(y0Frac: yf0, y1Frac: yf1, padTop: padTop, padBot: padBot,
                                                cx0: cx0, cy0: cy0,
                                                a0: a0, a1: a1, a2: a2, b0: b0, b1: b1, b2: b2, ratio: bestEval.ratio)
                          if isWhole {
                            wholeBand = band
                          } else {
                            if wholeBand != nil && wholeRatioOnBand > bestEval.ratio * 1.12 {
                              anySubBandBeatWhole = true
                            }
                            subBands.append(band)
                          }
                        }
                      }
                    }
                  }
                }
              }
            }
          }
        }
      }
    }
    // Use the single whole-frame affine model when it fits every changing band (pans, whips, zooms); otherwise use
    // only the per-band affine models so opposite-direction parallax (e.g. scenery vs ground) never hijacks another band.
    if let wb = wholeBand, wholeCoversAllChangingSubBands && !anySubBandBeatWhole {
      return [wb]
    }
    if !subBands.isEmpty { return subBands }
    return wholeBand.map { [$0] } ?? []
  }

  /// How each pixel of `a` moves to get to `b`, pixels a frame (x right, y down): coarse-to-fine dense warped optical
  /// flow backed by globally-verified parametric band affine proposals (handling extreme pans up to ~500 px/frame,
  /// fast zooms, and orbiting/shearing planes) and refined at every level by inverse-compositional warped Lucas-Kanade,
  /// inverse-residual weighted densification and edge-aware diffusion. Plain arithmetic on the CPU: deterministic
  /// across every device.
  public static func flow(_ a: Grey, _ b: Grey) -> [SIMD2<Float>] {
    var pa = [a], pb = [b]
    while pa.count < 4, min(pa.last!.width, pa.last!.height) >= 24 {
      pa.append(pa.last!.halved()); pb.append(pb.last!.halved())
    }
    let baseW = a.width, baseH = a.height

    // Precompute quietest-10% grain estimate at L2 (for band fitting) and per level inside the loop.
    func estimateQuiet(_ A: UnsafeBufferPointer<Float>, _ B: UnsafeBufferPointer<Float>, _ W: Int, _ H: Int) -> Float {
      let qs = max(4, min(8, min(W, H) / 4))
      var stills: [Float] = []
      stills.reserveCapacity(((W + qs - 1) / qs) * ((H + qs - 1) / qs))
      var by = 0
      while by < H {
        var bx = 0
        while bx < W {
          let y1 = min(H, by + qs), x1 = min(W, bx + qs)
          var s: Float = 0
          let cnt = (y1 - by) * (x1 - bx)
          for y in by..<y1 {
            let r = y * W
            for x in bx..<x1 { s += abs(A[r + x] - B[r + x]) }
          }
          stills.append(s / Float(max(1, cnt)))
          bx += qs
        }
        by += qs
      }
      stills.sort()
      return min(0.025, stills.isEmpty ? 0 : stills[stills.count / 10])
    }

    let quiet2: Float = pa.count >= 4 ? pa[2].pixels.withUnsafeBufferPointer { A in
      pb[2].pixels.withUnsafeBufferPointer { B in estimateQuiet(A, B, pa[2].width, pa[2].height) }
    } : 0
    let bands = fitAffineBands(pa, pb, quiet2: quiet2)

    // When no globally-verified fast camera sweep, zoom or shearing plane (>= 7 small-copy px/frame) is present,
    // use crisp coarse-to-fine block matching + 3×3 per-pixel boundary selection so thin moving objects, flat subjects
    // and slow-to-medium camera moves keep razor-sharp boundaries and zero diffusion bleed.
    if bands.isEmpty {
      var bpa = [a], bpb = [b]
      while bpa.count < 4, min(bpa.last!.width, bpa.last!.height) >= 4 * block {
        bpa.append(bpa.last!.halvedBox()); bpb.append(bpb.last!.halvedBox())
      }
      return blockFlow(bpa, bpb)
    }

    var dense: [SIMD2<Float>] = []
    var prevW = 0, prevH = 0

    for level in stride(from: pa.count - 1, through: 0, by: -1) {
      let W = pa[level].width, H = pa[level].height
      let n = W * H
      let isCoarsest = (level == pa.count - 1)

      let uInit: [SIMD2<Float>] = isCoarsest
        ? [SIMD2<Float>](repeating: .zero, count: n)
        : upsampleFlow(dense, prevW, prevH, to: W, H)

      var uData = [SIMD2<Float>](repeating: .zero, count: n)
      var wData = [Float](repeating: 0, count: n)

      pa[level].pixels.withUnsafeBufferPointer { A in
        pb[level].pixels.withUnsafeBufferPointer { B in
          let quiet = estimateQuiet(A, B, W, H)
          let maxX = Float(W - 1), maxY = Float(H - 1)

          // In-bounds MAD for an integer-shifted patch (requires >= 70% overlap so border clipping never hallucinates).
          @inline(__always) func patchMADInt(_ cx: Int, _ cy: Int, _ pr: Int, _ dx: Int, _ dy: Int, _ limit: Float) -> Float {
            let y0 = max(0, cy - pr), y1 = min(H - 1, cy + pr)
            let x0 = max(0, cx - pr), x1 = min(W - 1, cx + pr)
            let by0 = max(y0, -dy), by1 = min(y1, H - 1 - dy)
            let bx0 = max(x0, -dx), bx1 = min(x1, W - 1 - dx)
            if by0 > by1 || bx0 > bx1 { return .infinity }
            let total = (y1 - y0 + 1) * (x1 - x0 + 1)
            let count = (by1 - by0 + 1) * (bx1 - bx0 + 1)
            if count * 10 < total * 7 || count < 6 { return .infinity }
            let cap = limit.isFinite ? limit * Float(count) : Float.infinity
            var s: Float = 0
            var y = by0
            while y <= by1 {
              let ar = y * W, br = (y + dy) * W + dx
              var x = bx0
              while x <= bx1 {
                s += abs(A[ar + x] - B[br + x])
                x += 1
              }
              if s > cap { return .infinity }
              y += 1
            }
            return s / Float(count)
          }

          // Evaluates an accepted affine band over `[x0...x1] × [y0...y1]` at this level.
          @inline(__always) func evalBandPatch(_ band: AffineBand, _ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int, offset: SIMD2<Float> = .zero) -> (mad: Float, oob: Bool) {
            let total = (y1 - y0 + 1) * (x1 - x0 + 1)
            var s: Float = 0, cnt = 0
            for y in y0...y1 {
              let r = y * W
              for x in x0...x1 {
                let v = band.velocity(at: Float(x), Float(y), levelW: W, levelH: H, baseW: baseW, baseH: baseH) + offset
                let wx = Float(x) + v.x, wy = Float(y) + v.y
                if wx >= -0.5 && wx <= maxX + 0.5 && wy >= -0.5 && wy <= maxY + 0.5 {
                  s += abs(sampleBilinear(B, W, H, wx, wy) - A[r + x])
                  cnt += 1
                }
              }
            }
            if cnt * 2 < total || cnt < 6 { return (.infinity, true) }
            return (s / Float(cnt), false)
          }

          if isCoarsest {
            // Coarsest level: safe local r=3 search (±24 small-copy px) PLUS globally-verified affine band proposals.
            let pr = 2, step = 2, rLocal = 3
            let gw = (W + step - 1) / step, gh = (H + step - 1) / step
            var gVec = [SIMD2<Float>](repeating: .zero, count: gw * gh)
            var gConf = [Float](repeating: 0, count: gw * gh)

            for gy in 0..<gh {
              let cy = min(H - 1, gy * step + step / 2)
              let y0 = max(0, cy - pr), y1 = min(H - 1, cy + pr)
              for gx in 0..<gw {
                let cx = min(W - 1, gx * step + step / 2)
                let x0 = max(0, cx - pr), x1 = min(W - 1, cx + pr)

                var detail: Float = 0, cnt = 0
                for y in y0...y1 {
                  let r = y * W, r1 = min(H - 1, y + 1) * W
                  for x in x0...x1 {
                    detail += abs(A[r + min(W - 1, x + 1)] - A[r + x]) + abs(A[r1 + x] - A[r + x])
                    cnt += 1
                  }
                }
                if detail / Float(max(1, cnt)) < 0.008 { continue }

                let stillMAD = patchMADInt(cx, cy, pr, 0, 0, .infinity)
                if stillMAD < 0.003 {
                  gVec[gy * gw + gx] = .zero; gConf[gy * gw + gx] = 1.0
                  continue
                }

                // 1. Local search in [-3...3] × [-3...3]
                var bestDx = 0, bestDy = 0, bestScore = stillMAD
                for dy in -rLocal...rLocal {
                  for dx in -rLocal...rLocal {
                    if dx == 0 && dy == 0 { continue }
                    let pen = 0.0002 * Float(abs(dx) + abs(dy))
                    if pen >= bestScore { continue }
                    let m = patchMADInt(cx, cy, pr, dx, dy, bestScore - pen)
                    let sc = m + pen
                    if sc < bestScore { bestScore = sc; bestDx = dx; bestDy = dy }
                  }
                }
                var bestMAD = (bestDx == 0 && bestDy == 0) ? stillMAD : (bestScore - 0.0002 * Float(abs(bestDx) + abs(bestDy)))
                var bestVec = SIMD2<Float>(Float(bestDx), Float(bestDy))
                var fromBand = false
                var bandOOBVec: SIMD2<Float>? = nil

                // 2. Test globally-verified affine band proposals covering this row
                for band in bands where band.covers(cy, height: H) {
                  let bv = band.velocity(at: Float(cx), Float(cy), levelW: W, levelH: H, baseW: baseW, baseH: baseH)
                  let ev = evalBandPatch(band, x0, y0, x1, y1)
                  if ev.oob {
                    if (bv.x * bv.x + bv.y * bv.y) > 4 { bandOOBVec = bv }
                  } else if ev.mad < bestMAD {
                    bestMAD = ev.mad; bestVec = bv; fromBand = true
                  }
                }

                // If an affine band covers this exiting border patch and local search found nothing better than still,
                // carry the smooth band velocity across the border at moderate confidence.
                if !fromBand, let oobV = bandOOBVec, bestMAD > 0.85 * stillMAD, stillMAD > 0.015 {
                  gVec[gy * gw + gx] = oobV; gConf[gy * gw + gx] = 0.35
                  continue
                }

                let gain = stillMAD - bestMAD
                let accept = gain >= max(0.0003, 0.10 * stillMAD, 0.25 * quiet)
                  || (fromBand && stillMAD > 0.03 && bestMAD <= stillMAD * 0.96)
                if accept && (bestVec.x != 0 || bestVec.y != 0) {
                  if !fromBand {
                    let l = patchMADInt(cx, cy, pr, bestDx - 1, bestDy, .infinity)
                    let rr = patchMADInt(cx, cy, pr, bestDx + 1, bestDy, .infinity)
                    let u = patchMADInt(cx, cy, pr, bestDx, bestDy - 1, .infinity)
                    let d = patchMADInt(cx, cy, pr, bestDx, bestDy + 1, .infinity)
                    if l.isFinite && rr.isFinite {
                      let denom = l - 2 * bestMAD + rr
                      if denom > 1e-4 { bestVec.x += max(-0.5, min(0.5, (l - rr) / (2 * denom))) }
                    }
                    if u.isFinite && d.isFinite {
                      let denom = u - 2 * bestMAD + d
                      if denom > 1e-4 { bestVec.y += max(-0.5, min(0.5, (u - d) / (2 * denom))) }
                    }
                  }
                  gVec[gy * gw + gx] = bestVec
                  gConf[gy * gw + gx] = min(1.0, max(0.3, gain / max(0.015, stillMAD)))
                } else if stillMAD < 0.025 {
                  gVec[gy * gw + gx] = .zero; gConf[gy * gw + gx] = 0.95
                } else {
                  gVec[gy * gw + gx] = .zero; gConf[gy * gw + gx] = 0.0
                }
              }
            }

            for gy in 0..<gh {
              let cy = min(H - 1, gy * step + step / 2)
              let y0 = gy * step, y1 = min(H, (gy + 1) * step)
              for gx in 0..<gw {
                let cx = min(W - 1, gx * step + step / 2)
                let gi = gy * gw + gx
                let v = gVec[gi], c = gConf[gi]
                let x0 = gx * step, x1 = min(W, (gx + 1) * step)
                for y in y0..<y1 {
                  for x in x0..<x1 {
                    let i = y * W + x
                    uData[i] = v
                    wData[i] = (x == cx && y == cy) ? c : c * 0.5
                  }
                }
              }
            }
            dense = uData
            diffuseFlow(&dense, data: uData, conf: wData, grey: pa[level].pixels, width: W, height: H,
                        iterations: 8, dataWeight: 0.7, edgeSigma: 0.08)
          } else {
            // Finer levels (45 × 80, 90 × 160, 180 × 320): Warped DIS backed by accepted affine band proposals.
            let pr = 3, step = 4
            let lkIters = (level == 0) ? 2 : 3

            var gradX = [Float](repeating: 0, count: n)
            var gradY = [Float](repeating: 0, count: n)
            gradX.withUnsafeMutableBufferPointer { GX in
              gradY.withUnsafeMutableBufferPointer { GY in
                for y in 0..<H {
                  let r = y * W
                  let ru = max(0, y - 1) * W, rd = min(H - 1, y + 1) * W
                  for x in 0..<W {
                    GX[r + x] = 0.5 * (A[r + min(W - 1, x + 1)] - A[r + max(0, x - 1)])
                    GY[r + x] = 0.5 * (A[rd + x] - A[ru + x])
                  }
                }
              }
            }

            var accU = [SIMD2<Float>](repeating: .zero, count: n)
            var accW = [Float](repeating: 0, count: n)
            var accConf = [Float](repeating: 0, count: n)

            uInit.withUnsafeBufferPointer { UI in
              gradX.withUnsafeBufferPointer { GX in
                gradY.withUnsafeBufferPointer { GY in
                  accU.withUnsafeMutableBufferPointer { AU in
                    accW.withUnsafeMutableBufferPointer { AW in
                      accConf.withUnsafeMutableBufferPointer { AC in
                        // Mode: 0 = warped UI + offset, 1 = rigid vector + offset, 2 = affine band + offset
                        @inline(__always) func evalMode(
                          _ mode: Int, _ bandIdx: Int, _ rigid: SIMD2<Float>, _ offset: SIMD2<Float>,
                          _ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int
                        ) -> (mad: Float, oob: Bool) {
                          let total = (y1 - y0 + 1) * (x1 - x0 + 1)
                          var s: Float = 0, cnt = 0
                          for y in y0...y1 {
                            let r = y * W
                            for x in x0...x1 {
                              let v: SIMD2<Float>
                              if mode == 0 {
                                v = UI[r + x] + offset
                              } else if mode == 2 {
                                v = bands[bandIdx].velocity(at: Float(x), Float(y), levelW: W, levelH: H, baseW: baseW, baseH: baseH) + offset
                              } else {
                                v = rigid + offset
                              }
                              let wx = Float(x) + v.x, wy = Float(y) + v.y
                              if wx >= -0.5 && wx <= maxX + 0.5 && wy >= -0.5 && wy <= maxY + 0.5 {
                                s += abs(sampleBilinear(B, W, H, wx, wy) - A[r + x])
                                cnt += 1
                              }
                            }
                          }
                          if cnt * 2 < total || cnt < 6 { return (.infinity, true) }
                          return (s / Float(cnt), false)
                        }

                        var cy = pr
                        while cy < H + step - pr {
                          let cY = min(H - 1, cy)
                          let y0 = max(0, cY - pr), y1 = min(H - 1, cY + pr)
                          var cx = pr
                          while cx < W + step - pr {
                            let cX = min(W - 1, cx)
                            let x0 = max(0, cX - pr), x1 = min(W - 1, cX + pr)
                            let total = (y1 - y0 + 1) * (x1 - x0 + 1)

                            var hxx: Float = 0, hxy: Float = 0, hyy: Float = 0
                            var detail: Float = 0, stillSum: Float = 0
                            for y in y0...y1 {
                              let r = y * W
                              for x in x0...x1 {
                                let i = r + x
                                let gx = GX[i], gy = GY[i]
                                hxx += gx * gx; hxy += gx * gy; hyy += gy * gy
                                detail += abs(gx) + abs(gy)
                                stillSum += abs(A[i] - B[i])
                              }
                            }
                            let invTotal = 1 / Float(total)
                            detail *= invTotal
                            let stillMAD = stillSum * invTotal

                            if detail < 0.008 { cx += step; continue }

                            // Textured & literally static: lock straight to exact zero.
                            if stillMAD < 0.003 {
                              for y in y0...y1 {
                                let r = y * W
                                for x in x0...x1 {
                                  let i = r + x
                                  let w: Float = 1.0 / (abs(A[i] - B[i]) + 0.015)
                                  AW[i] += w
                                  AC[i] = max(AC[i], 1.0)
                                }
                              }
                              cx += step; continue
                            }

                            // Candidate selection: (a) warped UI, (b) accepted affine bands, (c) neighbours, (d) still.
                            let wEv = evalMode(0, 0, .zero, .zero, x0, y0, x1, y1)
                            var mode = 0, bandIdx = 0
                            var rigid = SIMD2<Float>.zero
                            var bestMAD = wEv.mad
                            var oobMode = wEv.oob ? 0 : -1
                            var oobBandIdx = 0
                            let ownU = UI[cY * W + cX]

                            for bi in bands.indices where bands[bi].covers(cY, height: H) {
                              let ev = evalMode(2, bi, .zero, .zero, x0, y0, x1, y1)
                              if ev.oob {
                                let bv = bands[bi].velocity(at: Float(cX), Float(cY), levelW: W, levelH: H, baseW: baseW, baseH: baseH)
                                if (bv.x * bv.x + bv.y * bv.y) > 9 { oobMode = 2; oobBandIdx = bi }
                              } else {
                                // Prefer a globally-verified smooth affine band over slightly noisy upsampled flow
                                // when they match nearly as well, keeping zooms and orbits step-free.
                                let bias: Float = (mode == 0) ? 0.005 : 0.0
                                if ev.mad < bestMAD + bias {
                                  mode = 2; bandIdx = bi; bestMAD = ev.mad
                                }
                              }
                            }

                            let nOff = step * 2
                            let nCoords = [(max(0, cX - nOff), cY), (min(W - 1, cX + nOff), cY),
                                           (cX, max(0, cY - nOff)), (cX, min(H - 1, cY + nOff))]
                            for (nx, ny) in nCoords {
                              let nv = UI[ny * W + nx]
                              let d = nv - ownU
                              if d.x * d.x + d.y * d.y < 1.0 { continue }
                              let ev = evalMode(1, 0, nv, .zero, x0, y0, x1, y1)
                              let nBias: Float = (mode == 2) ? 0.006 : 0.002
                              if ev.mad + nBias < bestMAD {
                                mode = 1; rigid = nv; bestMAD = ev.mad
                              }
                            }

                            // Out-of-bounds exiting border (check BEFORE still/±1 snap so exiting high-speed borders
                            // never get hijacked by a bogus (-1, 0) snap).
                            if oobMode == 2 && (!bestMAD.isFinite || (mode != 2 && stillMAD > 0.022 && bestMAD > 0.65 * stillMAD)) {
                              for y in y0...y1 {
                                let r = y * W
                                for x in x0...x1 {
                                  let i = r + x
                                  let v = bands[oobBandIdx].velocity(at: Float(x), Float(y), levelW: W, levelH: H, baseW: baseW, baseH: baseH)
                                  let w: Float = 0.55
                                  AU[i] += v * w; AW[i] += w; AC[i] = max(AC[i], 0.45)
                                }
                              }
                              cx += step; continue
                            }
                            if !bestMAD.isFinite && oobMode == 0 && (ownU.x * ownU.x + ownU.y * ownU.y) > 9 {
                              for y in y0...y1 {
                                let r = y * W
                                for x in x0...x1 {
                                  let i = r + x
                                  let w: Float = 0.35
                                  AU[i] += UI[i] * w; AW[i] += w; AC[i] = max(AC[i], 0.25)
                                }
                              }
                              cx += step; continue
                            }

                            // Standing still beats a globally-verified affine band inside its own fitted zone ONLY when
                            // the patch genuinely stayed static (`stillMAD < max(0.032, 1.6 * quiet)`, e.g. a still car,
                            // grainy still foreground subject, or title overlay): sparse high-contrast dots on a fast
                            // moving surface (`stillMAD > 0.035`) can score 2× still from a tiny perspective residual
                            // and must not freeze to zero.
                            let insideVerifiedBand = (mode == 2 && bands[bandIdx].strictlyInside(cY, height: H))
                            let staticCeil = max(Float(0.024), 1.4 * quiet)
                            if insideVerifiedBand {
                              if stillMAD < staticCeil && stillMAD < bestMAD * 0.65 {
                                mode = 1; rigid = .zero; bestMAD = stillMAD
                              }
                            } else {
                              let stillMargin: Float = (mode == 2 && stillMAD > staticCeil) ? 0.65 : 1.0
                              if stillMAD < bestMAD * stillMargin {
                                mode = 1; rigid = .zero; bestMAD = stillMAD
                              }
                            }

                            // For local (non-band) flow, check integer ±1 offsets around the upsampled flow so thin
                            // moving features (e.g. a 4-px bar) snap cleanly without LK step-edge overshoot.
                            if mode != 2 && (level >= 1 || bestMAD > 0.015) && bestMAD.isFinite {
                              let seedV = (mode == 0) ? ownU : rigid
                              let baseIx = Int(seedV.x.rounded()), baseIy = Int(seedV.y.rounded())
                              for (ox, oy) in [(0, 0), (-1, 0), (1, 0), (0, -1), (0, 1)] {
                                let cand = SIMD2<Float>(Float(baseIx + ox), Float(baseIy + oy))
                                let ev = evalMode(1, 0, cand, .zero, x0, y0, x1, y1)
                                if ev.mad + 0.001 < bestMAD {
                                  mode = 1; rigid = cand; bestMAD = ev.mad
                                }
                              }
                            }

                            // Small-object rescue search ONLY when near-zero motion leaves a large unexplained change
                            // (e.g. a small fast ball/hand over a static background). Never fires on moving bands.
                            let candCenterV: SIMD2<Float> = mode == 0 ? ownU
                              : mode == 2 ? bands[bandIdx].velocity(at: Float(cX), Float(cY), levelW: W, levelH: H, baseW: baseW, baseH: baseH)
                              : rigid
                            if level <= 1, (candCenterV.x * candCenterV.x + candCenterV.y * candCenterV.y) < 4,
                               stillMAD > max(0.05, 4 * quiet), bestMAD > 0.55 * stillMAD {
                              let far = (level == 0) ? 14 : 10
                              var wDx = 0, wDy = 0, wBest = bestMAD
                              var dy = -far
                              while dy <= far {
                                var dx = -far
                                while dx <= far {
                                  if abs(dx) > 1 || abs(dy) > 1 {
                                    let pen = 0.0005 * Float(abs(dx) + abs(dy))
                                    if pen < wBest {
                                      let m = patchMADInt(cX, cY, pr, dx, dy, wBest - pen)
                                      if m + pen < wBest { wBest = m + pen; wDx = dx; wDy = dy }
                                    }
                                  }
                                  dx += 2
                                }
                                dy += 2
                              }
                              let cdx = wDx, cdy = wDy
                              for oy in -1...1 {
                                for ox in -1...1 {
                                  let dx = cdx + ox, dy = cdy + oy
                                  if dx == 0 && dy == 0 { continue }
                                  let pen = 0.0005 * Float(abs(dx) + abs(dy))
                                  if pen < wBest {
                                    let m = patchMADInt(cX, cY, pr, dx, dy, wBest - pen)
                                    if m + pen < wBest { wBest = m + pen; wDx = dx; wDy = dy }
                                  }
                                }
                              }
                              if wDx != 0 || wDy != 0 {
                                let cand = SIMD2<Float>(Float(wDx), Float(wDy))
                                let ev = evalMode(1, 0, cand, .zero, x0, y0, x1, y1)
                                if ev.mad < bestMAD && ev.mad < 0.45 * stillMAD {
                                  mode = 1; rigid = cand; bestMAD = ev.mad
                                }
                              }
                            }

                            // Inverse-compositional Warped Lucas-Kanade (DIS) residual refinement.
                            // On globally-verified affine bands (`mode == 2`), only deviate when LK improves residual
                            // decisively (>= 4%) and keep `|du| <= 1.5` so smooth zooms/orbits stay jitter-free.
                            // Skip LK when standing still already won on a low-change grainy patch so 0.2 px hand-held
                            // tremor doesn't get stretched 10× into visible blur on a still subject.
                            var du = SIMD2<Float>.zero
                            let reg = 0.002 * Float(total) + 0.025 * (hxx + hyy)
                            let dxx = hxx + reg, dyy = hyy + reg
                            let det = dxx * dyy - hxy * hxy
                            let maxDu2: Float = (mode == 2) ? 2.25 : 9.0
                            let lkBaseMAD = bestMAD
                            let skipStillLK = (mode == 1 && rigid == .zero && stillMAD < max(Float(0.035), 1.8 * quiet))
                            if !skipStillLK && det > 1e-6 && bestMAD.isFinite {
                              let invDet = 1 / det
                              for _ in 0..<lkIters {
                                var bx: Float = 0, by: Float = 0, cnt = 0
                                for y in y0...y1 {
                                  let r = y * W
                                  for x in x0...x1 {
                                    let i = r + x
                                    let baseV: SIMD2<Float> = mode == 0 ? UI[i]
                                      : mode == 2 ? bands[bandIdx].velocity(at: Float(x), Float(y), levelW: W, levelH: H, baseW: baseW, baseH: baseH)
                                      : rigid
                                    let v = baseV + du
                                    let wx = Float(x) + v.x, wy = Float(y) + v.y
                                    if wx >= -0.5 && wx <= maxX + 0.5 && wy >= -0.5 && wy <= maxY + 0.5 {
                                      let err = sampleBilinear(B, W, H, wx, wy) - A[i]
                                      bx += GX[i] * err; by += GY[i] * err
                                      cnt += 1
                                    }
                                  }
                                }
                                if cnt * 2 < total { break }
                                var dx = -(dyy * bx - hxy * by) * invDet
                                var dy = -(-hxy * bx + dxx * by) * invDet
                                let stepLen = max(abs(dx), abs(dy))
                                if stepLen < 0.04 { break }
                                if stepLen > 1.25 { let s = 1.25 / stepLen; dx *= s; dy *= s }
                                var candDu = du + SIMD2(dx, dy)
                                if (candDu.x * candDu.x + candDu.y * candDu.y) > maxDu2 { break }
                                let candEv = evalMode(mode, bandIdx, rigid, candDu, x0, y0, x1, y1)
                                if candEv.mad <= bestMAD + 0.001 {
                                  du = candDu; bestMAD = candEv.mad
                                } else {
                                  candDu = du + SIMD2(dx * 0.5, dy * 0.5)
                                  let halfEv = evalMode(mode, bandIdx, rigid, candDu, x0, y0, x1, y1)
                                  if halfEv.mad < bestMAD { du = candDu; bestMAD = halfEv.mad } else { break }
                                }
                              }
                              if mode == 2 && bestMAD > lkBaseMAD * 0.96 {
                                du = .zero; bestMAD = lkBaseMAD
                              }
                            }

                            // Confidence & still gate.
                            let gain = stillMAD - bestMAD
                            let patchConf: Float
                            let acceptMove = gain >= max(0.0004, 0.07 * stillMAD, 0.25 * quiet)
                              || (insideVerifiedBand && stillMAD >= staticCeil)
                              || (mode == 2 && stillMAD > 0.035 && bestMAD <= stillMAD * 1.15)
                            if acceptMove {
                              patchConf = mode == 2
                                ? min(1.0, max(0.55, gain / max(0.015, stillMAD)))
                                : min(1.0, max(0.30, gain / max(0.015, stillMAD)))
                            } else if stillMAD < 0.025 {
                              mode = 1; rigid = .zero; du = .zero; bestMAD = stillMAD
                              patchConf = 0.95
                            } else if mode == 2 || (mode == 0 && (ownU.x * ownU.x + ownU.y * ownU.y) > 16 && wEv.mad <= stillMAD * 1.05) {
                              // Keep verified/fast upsampled motion gently across high-change sheared texture.
                              du = .zero
                              patchConf = 0.25
                            } else {
                              mode = 1; rigid = .zero; du = .zero
                              patchConf = 0.10
                            }

                            // Inverse-residual weighted densification across the patch.
                            for y in y0...y1 {
                              let r = y * W
                              for x in x0...x1 {
                                let i = r + x
                                let baseV: SIMD2<Float> = mode == 0 ? UI[i]
                                  : mode == 2 ? bands[bandIdx].velocity(at: Float(x), Float(y), levelW: W, levelH: H, baseW: baseW, baseH: baseH)
                                  : rigid
                                let v = baseV + du
                                let wx = Float(x) + v.x, wy = Float(y) + v.y
                                let pixRes: Float = (wx >= -0.5 && wx <= maxX + 0.5 && wy >= -0.5 && wy <= maxY + 0.5)
                                  ? abs(sampleBilinear(B, W, H, wx, wy) - A[i])
                                  : 0.08
                                let w = patchConf / (pixRes + 0.04)
                                AU[i] += v * w
                                AW[i] += w
                                AC[i] = max(AC[i], patchConf)
                              }
                            }
                            cx += step
                          }
                          cy += step
                        }
                      }
                    }
                  }
                }
              }
            }

            for i in 0..<n {
              if accW[i] > 1e-6 {
                uData[i] = accU[i] / accW[i]
                wData[i] = accConf[i]
              } else {
                uData[i] = uInit[i]
                wData[i] = 0
              }
            }
            dense = uData
            let iters = (level == 0) ? 3 : (level == 1 ? 3 : 5)
            let dw: Float = (level == 0) ? 1.6 : (level == 1 ? 1.4 : 1.0)
            diffuseFlow(&dense, data: uData, conf: wData, grey: pa[level].pixels, width: W, height: H,
                        iterations: iters, dataWeight: dw, edgeSigma: 0.07)

            // Snap tiny sub-0.25-px tremor to exact zero at the finest level (keeps still subjects & still marks crisp).
            if level == 0 {
              dense.withUnsafeMutableBufferPointer { O in
                for i in 0..<n {
                  let v = O[i]
                  if v.x * v.x + v.y * v.y < 0.0625 { O[i] = .zero }
                }
              }
            }
          }
        }
      }
      prevW = W; prevH = H
    }
    return dense
  }

  /// Crisp coarse-to-fine block matching with 3×3 per-pixel boundary selection for slow-to-medium and local-object
  /// motion (when no fast global camera sweep/orbit/zoom band is active).
  private static func blockFlow(_ pa: [Grey], _ pb: [Grey]) -> [SIMD2<Float>] {
    var vectors: [SIMD2<Float>] = [], bw = 0, bh = 0
    for level in stride(from: pa.count - 1, through: 0, by: -1) {
      let W = pa[level].width, H = pa[level].height
      let nw = (W + block - 1) / block, nh = (H + block - 1) / block
      var next = [SIMD2<Float>](repeating: .zero, count: nw * nh)
      var plain = [Bool](repeating: false, count: nw * nh)
      let seedsFrom = vectors, sw = bw, sh = bh
      pa[level].pixels.withUnsafeBufferPointer { A in
        pb[level].pixels.withUnsafeBufferPointer { B in
          func cost(_ bx0: Int, _ by0: Int, _ dx: Int, _ dy: Int, _ limit: Float) -> Float {
            var c: Float = 0
            let x0 = max(0, bx0 - margin), y0 = max(0, by0 - margin)
            let x1 = min(W, bx0 + block + margin), y1 = min(H, by0 + block + margin)
            var y = y0
            while y < y1 {
              let by = min(H - 1, max(0, y + dy)) * W, ay = y * W
              var x = x0
              while x < x1 {
                c += abs(A[ay + x] - B[by + min(W - 1, max(0, x + dx))])
                x += 1
              }
              if c > limit { return c }
              y += 1
            }
            return c
          }
          var quiet: Float = 0
          do {
            var stills: [Float] = []
            stills.reserveCapacity(nw * nh)
            for by in 0..<nh { for bx in 0..<nw { stills.append(cost(bx * block, by * block, 0, 0, .infinity)) } }
            stills.sort()
            quiet = stills[stills.count / 2]
          }
          for by in 0..<nh {
            for bx in 0..<nw {
              let x0 = bx * block, y0 = by * block
              var seeds: [(Int, Int)] = [(0, 0)]
              if !seedsFrom.isEmpty {
                let px = min(sw - 1, bx / 2), py = min(sh - 1, by / 2)
                let own = seedsFrom[py * sw + px] * 2
                seeds.append((Int(own.x.rounded()), Int(own.y.rounded())))
                var xs: [Float] = [], ys: [Float] = []
                for dy in -1...1 { for dx in -1...1 {
                  let x = px + dx, y = py + dy
                  guard x >= 0, y >= 0, x < sw, y < sh else { continue }
                  xs.append(seedsFrom[y * sw + x].x); ys.append(seedsFrom[y * sw + x].y)
                } }
                xs.sort(); ys.sort()
                let mid = (Int((xs[xs.count / 2] * 2).rounded()), Int((ys[ys.count / 2] * 2).rounded()))
                if !seeds.contains(where: { $0 == mid }) { seeds.append(mid) }
              }
              let r = seedsFrom.isEmpty ? 4 : 1
              let still = cost(x0, y0, 0, 0, .infinity)
              var best = (0, 0), bestCost = still
              for s in seeds {
                for dy in -r...r { for dx in -r...r {
                  let cx = s.0 + dx, cy = s.1 + dy
                  if cx == 0 && cy == 0 { continue }
                  let pen = 0.002 * Float(abs(cx) + abs(cy))
                  let c = cost(x0, y0, cx, cy, bestCost - pen) + pen
                  if c < bestCost { bestCost = c; best = (cx, cy) }
                } }
              }
              var detail: Float = 0
              for y in max(0, y0 - margin)..<min(H, y0 + block + margin) {
                for x in max(0, x0 - margin)..<min(W, x0 + block + margin) {
                  let i = y * W + x
                  detail += abs(A[min(i + 1, y * W + W - 1)] - A[i]) + abs(A[min(H - 1, y + 1) * W + x] - A[i])
                }
              }
              if level == 0, seedsFrom.count > 0, still > max(1.0, 4 * quiet), bestCost > 0.5 * still {
                let far = 16
                var wide = best, wideCost = bestCost
                for dy in stride(from: -far, through: far, by: 2) { for dx in stride(from: -far, through: far, by: 2) where abs(dx) > 1 || abs(dy) > 1 {
                  let pen = 0.002 * Float(abs(dx) + abs(dy))
                  let c = cost(x0, y0, dx, dy, wideCost - pen) + pen
                  if c < wideCost { wideCost = c; wide = (dx, dy) }
                } }
                for dy in -1...1 { for dx in -1...1 {
                  let cx = wide.0 + dx, cy = wide.1 + dy, pen = 0.002 * Float(abs(cx) + abs(cy))
                  let c = cost(x0, y0, cx, cy, wideCost - pen) + pen
                  if c < wideCost { wideCost = c; wide = (cx, cy) }
                } }
                if wideCost < bestCost, wideCost < 0.5 * still { bestCost = wideCost; best = wide }
              }
              if detail < 1.0 { plain[by * nw + bx] = true }
              if detail < 1.0 || still - bestCost < max(0.05, 0.08 * still, 0.25 * quiet) { best = (0, 0); bestCost = still }
              var v = SIMD2<Float>(Float(best.0), Float(best.1))
              if best != (0, 0) {
                let l = cost(x0, y0, best.0 - 1, best.1, .infinity), rr = cost(x0, y0, best.0 + 1, best.1, .infinity)
                let u = cost(x0, y0, best.0, best.1 - 1, .infinity), d = cost(x0, y0, best.0, best.1 + 1, .infinity)
                let cx = l - 2 * bestCost + rr, cy = u - 2 * bestCost + d
                if cx > 1e-4 { v.x += max(-0.5, min(0.5, (l - rr) / (2 * cx))) }
                if cy > 1e-4 { v.y += max(-0.5, min(0.5, (u - d) / (2 * cy))) }
              }
              next[by * nw + bx] = v
            }
          }
        }
      }
      next = filled(next, plain, nw, nh)
      vectors = level > 0 ? median(next, nw, nh) : next; bw = nw; bh = nh
    }
    let a = pa[0], b = pb[0]
    let W = a.width, H = a.height
    var out = [SIMD2<Float>](repeating: .zero, count: W * H)
    a.pixels.withUnsafeBufferPointer { A in
      b.pixels.withUnsafeBufferPointer { B in
        out.withUnsafeMutableBufferPointer { O in
          for y in 0..<H {
            let by = min(bh - 1, y / block)
            for x in 0..<W {
              let bx = min(bw - 1, x / block)
              let own = vectors[by * bw + bx]
              var best = own
              var differs = false
              for dy in -1...1 { for dx in -1...1 {
                let nx = bx + dx, ny = by + dy
                if nx >= 0, ny >= 0, nx < bw, ny < bh {
                  let d = vectors[ny * bw + nx] - own
                  if d.x * d.x + d.y * d.y > 1 { differs = true }
                }
              } }
              if differs {
                func fit(_ v: SIMD2<Float>) -> Float {
                  let ix = Int(v.x.rounded()), iy = Int(v.y.rounded())
                  var c: Float = 0
                  for yy in -1...1 {
                    let ay = min(H - 1, max(0, y + yy)), byy = min(H - 1, max(0, y + yy + iy))
                    for xx in -1...1 {
                      c += abs(A[ay * W + min(W - 1, max(0, x + xx))] - B[byy * W + min(W - 1, max(0, x + xx + ix))])
                    }
                  }
                  return c
                }
                var bestCost = fit(own)
                for dy in -1...1 { for dx in -1...1 where dx != 0 || dy != 0 {
                  let nx = bx + dx, ny = by + dy
                  guard nx >= 0, ny >= 0, nx < bw, ny < bh else { continue }
                  let v = vectors[ny * bw + nx]
                  let dv = v - own
                  if dv.x * dv.x + dv.y * dv.y <= 1 { continue }
                  let c = fit(v) + 0.06
                  if c < bestCost { bestCost = c; best = v }
                } }
              }
              O[y * W + x] = best
            }
          }
        }
      }
    }
    return out
  }

  /// Each moving block's movement as the median of the moving ones among it and the eight round it (x and y apart):
  /// one block that matched something else (a line slid along itself) takes its neighbours' movement, and a thin thing
  /// moving past still blocks keeps its own. A still block stays still.
  static func median(_ v: [SIMD2<Float>], _ w: Int, _ h: Int) -> [SIMD2<Float>] {
    var out = v
    var xs: [Float] = [], ys: [Float] = []
    for y in 0..<h { for x in 0..<w {
      guard v[y * w + x] != .zero else { continue }
      xs.removeAll(keepingCapacity: true); ys.removeAll(keepingCapacity: true)
      for dy in -1...1 { for dx in -1...1 {
        let nx = x + dx, ny = y + dy
        guard nx >= 0, ny >= 0, nx < w, ny < h, v[ny * w + nx] != .zero else { continue }
        xs.append(v[ny * w + nx].x); ys.append(v[ny * w + nx].y)
      } }
      xs.sort(); ys.sort()
      out[y * w + x] = SIMD2(xs[xs.count / 2], ys[ys.count / 2])
    } }
    return out
  }

  /// `v` with each plain block given its nearest telling block's movement (spreading a block at a time; where two are as
  /// near, the slower, which can only smear less); all plain: all still.
  static func filled(_ v: [SIMD2<Float>], _ plain: [Bool], _ w: Int, _ h: Int) -> [SIMD2<Float>] {
    var out = v, known = plain.map { !$0 }
    guard known.contains(true), known.contains(false) else { return v }
    var changed = true
    while changed {
      changed = false
      var next = out, nextKnown = known
      for y in 0..<h { for x in 0..<w where !known[y * w + x] {
        var best: SIMD2<Float>? = nil, bm = Float.infinity
        for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1)] {
          let nx = x + dx, ny = y + dy
          guard nx >= 0, ny >= 0, nx < w, ny < h, known[ny * w + nx] else { continue }
          let u = out[ny * w + nx], m = u.x * u.x + u.y * u.y
          if m < bm { bm = m; best = u }
        }
        if let best { next[y * w + x] = best; nextKnown[y * w + x] = true; changed = true }
      } }
      out = next; known = nextKnown
    }
    return out
  }

  /// The small copy's size for an upright frame of `size`.
  public static func smallSize(_ size: CGSize) -> (Int, Int) {
    let k = Double(side) / Double(max(size.width, size.height))
    let f = min(1, k)
    return (max(8, Int((Double(size.width) * f).rounded())), max(8, Int((Double(size.height) * f).rounded())))
  }

  /// A frame (BGRA) as grey, rows from the top.
  static func grey(_ pb: CVPixelBuffer) -> Grey {
    CVPixelBufferLockBaseAddress(pb, .readOnly); defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
    let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb), row = CVPixelBufferGetBytesPerRow(pb)
    var out = [Float](repeating: 0, count: w * h)
    if let base = CVPixelBufferGetBaseAddress(pb) {
      let p = base.assumingMemoryBound(to: UInt8.self)
      for y in 0..<h { for x in 0..<w {
        let o = y * row + x * 4
        out[y * w + x] = (0.114 * Float(p[o]) + 0.587 * Float(p[o + 1]) + 0.299 * Float(p[o + 2])) / 255
      } }
    }
    return Grey(width: w, height: h, pixels: out)
  }

  /// A frame's field from the frames either side (either may be missing at the footage's ends: then the other's
  /// movement, carried on).
  public static func field(previous: Grey?, current: Grey, next: Grey?) -> MotionField {
    // a neighbour that's the same picture (footage of a varying frame rate repeats frames) says nothing about the movement:
    // the other side's is carried on instead of standing still
    var next = next.flatMap { same($0, current) ? nil : $0 }, previous = previous.flatMap { same($0, current) ? nil : $0 }
    // Nor does one from another shot, across a cut inside the footage: matched against it, the slower way won and the
    // first frame after each cut stayed sharp. A cut is a neighbour twice as unlike this frame as the other one is, or
    // more, and far from it
    if let p = previous, let n = next {
      let dp = difference(p, current), dn = difference(current, n)
      if dp > 0.15 && dp > 2 * dn { previous = nil } else if dn > 0.15 && dn > 2 * dp { next = nil }
    }
    var ahead = next.map { flow(current, $0) }
    var behind = previous.map { flow(current, $0).map { -$0 } }
    // The two ways should tell much the same story (footage moves smoothly from frame to frame): where they disagree,
    // check whether the faster vector leaves the frame on the slower side (entering/exiting border pixels can only be
    // tracked on the in-bounds side) or matches its own neighbour decisively better (one-sided disocclusion / fast turn);
    // otherwise both take the slower, which can only smear less.
    if var a = ahead, var b = behind, let prevImg = previous, let nextImg = next {
      let W = current.width, H = current.height
      let maxX = Float(W - 1), maxY = Float(H - 1)
      current.pixels.withUnsafeBufferPointer { C in
        prevImg.pixels.withUnsafeBufferPointer { P in
          nextImg.pixels.withUnsafeBufferPointer { N in
            @inline(__always) func patchErr3(_ T: UnsafeBufferPointer<Float>, _ x: Int, _ y: Int, _ vx: Float, _ vy: Float) -> Float {
              var s: Float = 0, cnt = 0
              for yy in max(0, y - 1)...min(H - 1, y + 1) {
                let cr = yy * W
                for xx in max(0, x - 1)...min(W - 1, x + 1) {
                  let wx = Float(xx) + vx, wy = Float(yy) + vy
                  if wx >= -0.5 && wx <= maxX + 0.5 && wy >= -0.5 && wy <= maxY + 0.5 {
                    s += abs(sampleBilinear(T, W, H, wx, wy) - C[cr + xx])
                    cnt += 1
                  }
                }
              }
              return cnt >= 4 ? s / Float(cnt) : .infinity
            }
            for y in 0..<H {
              let row = y * W
              for x in 0..<W {
                let i = row + x
                let va = a[i], vb = b[i]
                let ma = (va * va).sum().squareRoot(), mb = (vb * vb).sum().squareRoot()
                let gap = ((va - vb) * (va - vb)).sum().squareRoot()
                if gap <= max(1.5, 0.5 * max(ma, mb)) { continue }
                let aFaster = ma > mb
                let fast = aFaster ? va : vb
                let slow = aFaster ? vb : va
                // Where would `fast` land in the slower side's frame?
                let ox = aFaster ? (Float(x) - fast.x) : (Float(x) + fast.x)
                let oy = aFaster ? (Float(y) - fast.y) : (Float(y) + fast.y)
                let maxM = max(ma, mb)
                let oob = maxM >= 6.0 && (ox < 3 || ox > maxX - 3 || oy < 3 || oy > maxY - 3)
                if oob {
                  // Require spatial coherence with the flow 8 px further inside the frame so a lone stray border
                  // mismatch never inflates `fastest`, while coherent exiting pans/orbits keep full edge motion.
                  let inX = min(W - 1, max(0, x + (ox < 3 ? 8 : (ox > maxX - 3 ? -8 : 0))))
                  let inY = min(H - 1, max(0, y + (oy < 3 ? 8 : (oy > maxY - 3 ? -8 : 0))))
                  let inward = aFaster ? a[inY * W + inX] : b[inY * W + inX]
                  let inGap = ((fast - inward) * (fast - inward)).sum().squareRoot()
                  let errFast = aFaster ? patchErr3(N, x, y, fast.x, fast.y) : patchErr3(P, x, y, -fast.x, -fast.y)
                  let errStillFast = aFaster ? patchErr3(N, x, y, 0, 0) : patchErr3(P, x, y, 0, 0)
                  if inGap < max(4.0, 0.35 * maxM) && errFast < 0.18 && errFast < 0.90 * errStillFast {
                    a[i] = fast; b[i] = fast
                  } else {
                    a[i] = slow; b[i] = slow
                  }
                } else {
                  a[i] = slow; b[i] = slow
                }
              }
            }
          }
        }
      }
      ahead = a; behind = b
    }
    // smoothed within what looks like one surface: the blocks the flow matches each give a whole block one movement, and
    // a smear along those came out in stair-steps across a fast zoom's window rows
    if let a = ahead, let b = behind { let s = smoothed(a, b, current); ahead = s.0; behind = s.1 }
    else if let a = ahead { ahead = smoothed(a, a, current).0 } else if let b = behind { behind = smoothed(b, b, current).0 }
    let still = [SIMD2<Float>](repeating: .zero, count: current.width * current.height)
    return MotionField(width: current.width, height: current.height, ahead: ahead ?? behind ?? still, behind: behind ?? ahead ?? still)
  }

  /// The mean difference of two frames' greys (0…1), every second pixel each way.
  static func difference(_ a: Grey, _ b: Grey) -> Float {
    guard a.width == b.width, a.height == b.height, a.width > 0, a.height > 0 else { return 1 }
    var d: Float = 0, n = 0
    a.pixels.withUnsafeBufferPointer { A in b.pixels.withUnsafeBufferPointer { B in
      var y = 0
      while y < a.height { var x = 0; while x < a.width { let i = y * a.width + x; d += abs(A[i] - B[i]); n += 1; x += 2 }; y += 2 }
    } }
    return d / Float(max(1, n))
  }

  /// Each pixel's movement (both ways, `a` and `b`) the mean of those within `radius` round it, weighted by how near
  /// they are and how like it in grey (so it's smoothed within a surface, not across an edge between two things moving
  /// differently), where it moves fast itself: in part from 2 px a frame, in full from 6. (By its own speed, not its
  /// neighbours': a slow subject's edge against fast ground, alike in grey, would take the ground's movement. And so a
  /// pixel moving slowly, most of a frame at normal speed, costs nothing here.)
  static func smoothed(_ a: [SIMD2<Float>], _ b: [SIMD2<Float>], _ g: Grey, radius r: Int = 4) -> ([SIMD2<Float>], [SIMD2<Float>]) {
    let w = g.width, h = g.height
    guard a.count == w * h, b.count == w * h, w > 0, h > 0 else { return (a, b) }
    let side = 2 * r + 1
    var space = [Float](repeating: 0, count: side * side)
    let s2 = Float(r * r) / 2
    for dy in -r...r { for dx in -r...r { space[(dy + r) * side + dx + r] = exp(-Float(dx * dx + dy * dy) / (2 * s2)) } }
    // (the grey weight from a table: 256 steps of the difference)
    let range: Float = 1 / (2 * 0.06 * 0.06)
    let alike: [Float] = (0..<256).map { i in
      let d = Float(i) / 255
      return exp(-d * d * range)
    }
    var outA = a, outB = b
    a.withUnsafeBufferPointer { A in b.withUnsafeBufferPointer { B in g.pixels.withUnsafeBufferPointer { G in
      space.withUnsafeBufferPointer { S in alike.withUnsafeBufferPointer { L in
        outA.withUnsafeMutableBufferPointer { OA in outB.withUnsafeMutableBufferPointer { OB in
          for y in 0..<h { for x in 0..<w {
            let i = y * w + x
            let ax = A[i].x, ay = A[i].y
            let ka = min(Float(1), max(Float(0), ((ax * ax + ay * ay).squareRoot() - 2) / 4))
            let bx = B[i].x, by = B[i].y
            let kb = min(Float(1), max(Float(0), ((bx * bx + by * by).squareRoot() - 2) / 4))
            guard ka > 0 || kb > 0 else { continue }
            let gi = G[i]
            var sa = SIMD2<Float>(0, 0), sb = SIMD2<Float>(0, 0), total: Float = 0
            for dy in max(-r, -y)...min(r, h - 1 - y) {
              let row = (y + dy) * w, srow = (dy + r) * side + r
              for dx in max(-r, -x)...min(r, w - 1 - x) {
                let j = row + x + dx
                let diff = abs(G[j] - gi)
                let bin = min(255, Int(diff * 255))
                let wt = S[srow + dx] * L[bin]
                sa += A[j] * wt; sb += B[j] * wt; total += wt
              }
            }
            guard total > 0 else { continue }
            OA[i] = A[i] + (sa / total - A[i]) * ka
            OB[i] = B[i] + (sb / total - B[i]) * kb
          } }
        } }
      } }
    } } }
    return (outA, outB)
  }

  /// Whether two frames are the same picture: no 8 × 8 block of them differs by more than a video's compression noise
  /// (the most any block differs, not the frame's average, so a small thing moving fast still counts as a change).
  static func same(_ a: Grey, _ b: Grey) -> Bool {
    guard a.width == b.width, a.height == b.height else { return false }
    let w = a.width, h = a.height, n = 8
    var worst: Float = 0
    a.pixels.withUnsafeBufferPointer { A in b.pixels.withUnsafeBufferPointer { B in
      var by = 0
      while by < h {
        var bx = 0
        while bx < w {
          var d: Float = 0, c = 0
          for y in by..<min(h, by + n) { for x in bx..<min(w, bx + n) { d += abs(A[y * w + x] - B[y * w + x]); c += 1 } }
          worst = max(worst, d / Float(max(1, c)))
          bx += n
        }
        by += n
      }
    } }
    return worst < 0.02
  }

  // MARK: kept fields

  /// Where a footage file's fields are kept: by its path, size, when it last changed, its rotation and this version.
  static func folder(_ url: URL, rotate: Int) -> URL {
    let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
    // (by the file itself: /var/… and /private/var/… are one file on the Mac, so they're one folder)
    let key = "\(url.resolvingSymlinksInPath().path)|\(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)|\(values?.fileSize ?? 0)|r\(rotate)|v\(version)|\(side)"
    let name = SHA256.hash(data: Data(key.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    return CacheFolder.base.appendingPathComponent("motion-fields", isDirectory: true).appendingPathComponent(name, isDirectory: true)
  }

  private static let lock = NSLock()
  /// A folder's kept frames: each one's time (ms, in order) and length (ms).
  struct Index { var starts: [Int] = []; var lengths: [Int: Int] = [:] }
  nonisolated(unsafe) private static var indexes: [String: Index] = [:]
  /// How many times each folder has been listed from disk (tests: it mustn't grow with the frames kept).
  nonisolated(unsafe) static var listings: [String: Int] = [:]
  nonisolated(unsafe) private static var recent: [String: MotionField] = [:]
  nonisolated(unsafe) private static var recentOrder: [String] = []

  private static func index(_ dir: URL) -> Index {
    lock.lock(); if let i = indexes[dir.path] { lock.unlock(); return i }; lock.unlock()
    let i = listed(dir)
    lock.lock(); defer { lock.unlock() }
    if let j = indexes[dir.path] { return j }              // (listed meanwhile, with what's been kept since)
    indexes[dir.path] = i
    return i
  }

  /// The folder's kept frames as its files list them.
  private static func listed(_ dir: URL) -> Index {
    lock.lock(); listings[dir.path, default: 0] += 1; lock.unlock()
    var i = Index()
    for name in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] where name.hasSuffix(".mf") {
      let parts = name.dropLast(3).split(separator: "-")
      if parts.count == 2, let t = Int(parts[0]), let d = Int(parts[1]) { i.lengths[t] = d }
    }
    i.starts = i.lengths.keys.sorted()
    return i
  }

  /// The kept field of the footage frame showing at source time `t` (the last frame at or before t, as a player shows
  /// it), nil when it hasn't been worked out.
  /// `exact`: only the frame covering t (working out what's missing); otherwise the nearest within a frame's length too
  /// (drawing).
  public static func field(_ url: URL, rotate: Int = 0, at t: Double, exact: Bool = false) -> MotionField? {
    let dir = folder(url, rotate: rotate), idx = index(dir)
    // the frame showing: the latest at or before t plus a hair (a player shows a frame from its time on)
    guard let (start, len) = shown(idx, at: t, exact: exact) else { return nil }
    let key = dir.path + "/\(start)"
    lock.lock(); if let f = recent[key] { lock.unlock(); return f }; lock.unlock()
    guard let data = try? Data(contentsOf: dir.appendingPathComponent("\(start)-\(len).mf")), let f = decode(data) else {
      // gone (the system clears the caches when it needs room) or spoilt: off the list, so it's worked out again
      forgetFrame(dir, start)
      return nil
    }
    lock.lock()
    recent[key] = f; recentOrder.append(key)
    if recentOrder.count > 8 { recent[recentOrder.removeFirst()] = nil }     // (each about 3 MB with its pictures: a few, for a frame held or shown twice)
    lock.unlock()
    return f
  }

  /// The kept frame showing at source time `t` (its time and length, ms): the latest at or before t plus a hair (a
  /// player shows a frame from its time on), from the folder's list alone (a binary search: a long clip has thousands).
  private static func shown(_ idx: Index, at t: Double, exact: Bool = false) -> (Int, Int)? {
    let ms = Int((t * 1000).rounded())
    var lo = 0, hi = idx.starts.count
    while lo < hi { let mid = (lo + hi) / 2; if idx.starts[mid] <= ms + 2 { lo = mid + 1 } else { hi = mid } }
    // the frame covering t; else the nearest kept frame within a frame's length of it (footage of another frame rate, or
    // a piece starting off the preview's 1/30 s lines, can ask for a frame between the ones worked out)
    if lo > 0 {
      let start = idx.starts[lo - 1], len = idx.lengths[start] ?? 0
      if ms < start + len + 2 { return (start, len) }
      if exact { return nil }
      if ms < start + 2 * len + 2 { return (start, len) }
    }
    if !exact, lo < idx.starts.count {
      let start = idx.starts[lo], len = idx.lengths[start] ?? 0
      if start - ms <= len + 2 { return (start, len) }
    }
    return nil
  }

  /// Whether every frame showing at `times` (source seconds) has its field kept (the folder's list only: nothing read).
  public static func ready(_ url: URL, rotate: Int = 0, times: [Double]) -> Bool {
    let idx = index(folder(url, rotate: rotate))
    return times.allSatisfy { shown(idx, at: $0, exact: true) != nil }
  }

  /// Works out and keeps the field of every footage frame showing at `times` (source seconds) that isn't kept yet,
  /// reading the footage once from the first to the last. `progress` 0…1.
  public static func make(_ url: URL, rotate: Int = 0, times: [Double], progress: (@Sendable (Double) -> Void)? = nil) async throws {
    if failing(url) { throw MotionFieldFailure.interrupted }
    let idx0 = index(folder(url, rotate: rotate))
    let missing = times.filter { shown(idx0, at: $0, exact: true) == nil }.sorted()
    guard let first = missing.first, let last = missing.last else { progress?(1); return }
    let asset = AVURLAsset(url: url)
    let tracks: [AVAssetTrack]
    do { tracks = try await asset.loadTracks(withMediaType: .video) } catch { throw MotionFieldFailure.unreadable }
    guard let track = tracks.first else { throw MotionFieldFailure.unreadable }
    let (natural, xf, range, rate) = try await track.load(.naturalSize, .preferredTransform, .timeRange, .nominalFrameRate)
    let r = CGRect(origin: .zero, size: natural).applying(xf.concatenating(CGAffineTransform(rotationAngle: CGFloat(rotate) * .pi / 180)))
    let (w, h) = smallSize(CGSize(width: abs(r.width), height: abs(r.height)))
    let comp = try await SDRComposition.make(asset, extraRotation: rotate, output: CGSize(width: w, height: h))
    let reader = try AVAssetReader(asset: asset)
    let frameLength = 1 / Double(rate > 0 ? rate : 30)
    // times past the picture's end (sound running on) or before a late start are shown by its last or first frame: the
    // read always takes in a few frames of the picture next to them, never a stretch past it (which a reader refuses)
    let pictureStart = range.start.seconds, pictureEnd = range.end.seconds
    let firstIn = min(max(first, pictureStart), max(pictureStart, pictureEnd - 3 * frameLength))
    let lastIn = max(min(last, pictureEnd), min(pictureEnd, pictureStart + 3 * frameLength))
    let from = max(pictureStart, firstIn - 2 * frameLength - 0.05)
    let to = min(pictureEnd, lastIn + 2 * frameLength + 0.05)
    reader.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 600), end: CMTime(seconds: max(from + 0.01, to), preferredTimescale: 600))
    let out = AVAssetReaderVideoCompositionOutput(videoTracks: [track], videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    out.videoComposition = comp
    reader.add(out)
    guard reader.startReading() else { throw MotionFieldFailure.of(reader.error) }
    let dir = folder(url, rotate: rotate)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    // Reading blocks until the composition has drawn each frame, so it runs on its own queue, never on Swift's shared
    // threads (as SequentialReader.oneFrame): a few at once there (a chunked render's workers, the preview, the tests
    // run side by side) took every one of them and the compositor then waited forever.
    let stop = Stop()
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
        readers.addOperation {
          defer { reader.cancelReading() }
          done.resume(with: Result {
            try work(next: {
              if let sb = out.copyNextSampleBuffer() {
                guard let pb = CMSampleBufferGetImageBuffer(sb) else { return try nextOrFail() }
                return (grey(pb), CMSampleBufferGetPresentationTimeStamp(sb).seconds)
              }
              return try nextOrFail()
            }, wanted: missing, frameLength: frameLength, dir: dir, stop: stop, progress: progress)
            // no frame: the end, unless the reader failed (the app sent to the background, the media server reset, a
            // spoilt stretch of the file): then it's a failure, never "done" with frames missing
            func nextOrFail() throws -> (Grey, Double)? {
              if reader.status == .failed || reader.status == .unknown { throw MotionFieldFailure.of(reader.error) }
              return nil
            }
          })
        }
      }
    } onCancel: { stop.set() }
    progress?(1)
  }

  /// Set when the task that asked for the fields is cancelled.
  final class Stop: @unchecked Sendable {
    private let lock = NSLock(); private var stopped = false
    func set() { lock.lock(); stopped = true; lock.unlock() }
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return stopped }
  }
  private static let readers: OperationQueue = {
    let q = OperationQueue()
    q.name = "VidAgent motion fields"; q.maxConcurrentOperationCount = 2; q.qualityOfService = .userInitiated
    return q
  }()

  /// The reading loop (blocking), from `next` (a frame and its time, nil at the end; it throws when reading fails): keeps
  /// three frames, previous, current and next; a wanted time is shown by `current` when it falls from its time to the next
  /// frame's. A time before the first frame (a picture that starts late) is shown by the first, a time past the last (sound
  /// that runs on past the picture) by the last, as a reader holds the picture there.
  static func work(next: () throws -> (Grey, Double)?, wanted missing: [Double], frameLength: Double, dir: URL, stop: Stop,
                   progress: (@Sendable (Double) -> Void)?) throws {
    var window: [(Grey, Double)] = []
    var wanted = missing[...]
    var early: Double?                                   // the first wanted time before the first frame
    var ended = false
    while !wanted.isEmpty {
      if stop.isSet { throw CancellationError() }
      if !ended, let f = try next() { window.append(f); if window.count > 3 { window.removeFirst() } } else { ended = true }
      guard window.count >= 2 || ended else { continue }
      guard !window.isEmpty else { throw RenderError("Motion blur: the clip has no frames there") }
      let ci = ended ? window.count - 1 : window.count - 2
      guard ci >= 0, ci < window.count else { break }
      let cur = window[ci], nxt = ci + 1 < window.count ? window[ci + 1] : nil, prv = ci > 0 ? window[ci - 1] : nil
      let start = cur.1
      // past the last frame, the last frame shows every time that's left
      let end = nxt?.1 ?? max(start + frameLength, (wanted.last ?? start) + 0.001)
      var shows = false
      while let t = wanted.first, t < end - 0.0005 {
        if t >= start - 0.0025 { shows = true } else if prv == nil { early = early ?? t; shows = true }
        wanted.removeFirst()
      }
      if shows {
        let f = field(previous: prv?.0, current: cur.0, next: nxt?.0)
        let ms = Int((start * 1000).rounded()), len = max(1, Int(((end - start) * 1000).rounded()))
        try write(f, to: dir.appendingPathComponent("\(ms)-\(len).mf"))
        remember(dir, ms, len)
        // before the first frame: the first frame's movement, kept for the stretch up to it
        if prv == nil, let e = early {
          let ems = Int((e * 1000).rounded())
          if ems < ms { try write(f, to: dir.appendingPathComponent("\(ems)-\(ms - ems).mf")); remember(dir, ems, ms - ems) }
          early = nil
        }
        progress?(1 - Double(wanted.count) / Double(missing.count))
      }
      if ended { break }
    }
    if !wanted.isEmpty { throw RenderError("Motion blur: the clip ended before every frame was read") }
  }

  private static func forgetFrame(_ dir: URL, _ ms: Int) {
    lock.lock(); defer { lock.unlock() }
    guard var i = indexes[dir.path], i.lengths[ms] != nil else { return }
    i.lengths[ms] = nil; i.starts.removeAll { $0 == ms }
    indexes[dir.path] = i
  }

  private static func remember(_ dir: URL, _ ms: Int, _ len: Int) {
    // the folder is listed once and the list kept up to date as frames are kept (listing it for every frame made working a
    // long clip out take time growing with the square of its length); listed from disk only when nothing's in memory, so
    // the list is never only the new frames
    lock.lock(); let known = indexes[dir.path] != nil; lock.unlock()
    let fromDisk = known ? nil : listed(dir)
    lock.lock(); defer { lock.unlock() }
    var i = indexes[dir.path] ?? fromDisk ?? Index()
    if i.lengths[ms] == nil {
      var lo = 0, hi = i.starts.count
      while lo < hi { let mid = (lo + hi) / 2; if i.starts[mid] < ms { lo = mid + 1 } else { hi = mid } }
      i.starts.insert(ms, at: lo)
    }
    i.lengths[ms] = len
    indexes[dir.path] = i
  }

  // MARK: the file

  /// Each vector ×16 as two Int16s (a sixteenth of a pixel), ahead then behind, after the width and height; compressed.
  static func encode(_ f: MotionField) -> Data? {
    var raw = Data()
    func put(_ v: Int32) { var x = v.littleEndian; raw.append(Data(bytes: &x, count: 4)) }
    put(Int32(f.width)); put(Int32(f.height))
    var shorts = [Int16](); shorts.reserveCapacity(f.ahead.count * 4)
    for v in f.ahead + f.behind {
      shorts.append(Int16(max(-32767, min(32767, (v.x * 16).rounded())))); shorts.append(Int16(max(-32767, min(32767, (v.y * 16).rounded()))))
    }
    shorts.withUnsafeBytes { raw.append(contentsOf: $0) }
    return try? (raw as NSData).compressed(using: .lzfse) as Data
  }

  static func decode(_ data: Data) -> MotionField? {
    guard let raw = try? (data as NSData).decompressed(using: .lzfse) as Data, raw.count >= 8 else { return nil }
    let w = Int(raw.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 0, as: Int32.self) })
    let h = Int(raw.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: Int32.self) })
    let n = w * h
    guard w > 0, h > 0, raw.count == 8 + n * 8 else { return nil }
    var vs = [SIMD2<Float>](repeating: .zero, count: 2 * n)
    raw.withUnsafeBytes { b in
      vs.withUnsafeMutableBufferPointer { V in
        for i in 0..<(2 * n) {
          let x = b.loadUnaligned(fromByteOffset: 8 + i * 4, as: Int16.self), y = b.loadUnaligned(fromByteOffset: 10 + i * 4, as: Int16.self)
          V[i] = SIMD2(Float(x) / 16, Float(y) / 16)
        }
      }
    }
    return MotionField(width: w, height: h, ahead: Array(vs[0..<n]), behind: Array(vs[n...]))
  }

  static func write(_ f: MotionField, to url: URL) throws {
    guard let data = encode(f) else { throw RenderError("couldn't keep a motion field") }
    // written beside it and moved in, so a reader never sees half a file
    let part = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".part")
    try data.write(to: part)
    try? FileManager.default.removeItem(at: url)
    do { try FileManager.default.moveItem(at: part, to: url) } catch { try? FileManager.default.removeItem(at: part) }
  }

  /// Tests only: files whose reading fails part-way.
  nonisolated(unsafe) static var brokenReads: Set<String> = []
  static func failing(_ url: URL) -> Bool { lock.lock(); defer { lock.unlock() }; return brokenReads.contains(url.resolvingSymlinksInPath().path) }
  public static func breakReads(_ url: URL, _ on: Bool) {
    lock.lock(); defer { lock.unlock() }
    if on { brokenReads.insert(url.resolvingSymlinksInPath().path) } else { brokenReads.remove(url.resolvingSymlinksInPath().path) }
  }

  /// Forgets what's kept in memory (tests, after the caches folder is cleared).
  public static func forget() { lock.lock(); indexes = [:]; recent = [:]; recentOrder = []; lock.unlock() }
  /// Forgets what's kept in memory for one file's frames only (tests running side by side).
  public static func forget(_ url: URL, rotate: Int = 0) {
    let dir = folder(url, rotate: rotate).path
    lock.lock(); indexes[dir] = nil
    for k in recent.keys where k.hasPrefix(dir + "/") { recent[k] = nil }
    recentOrder.removeAll { $0.hasPrefix(dir + "/") }
    lock.unlock()
  }
}
