import Accelerate
import Foundation

/// Architecture-portable IEEE-754 binary16 (float16) bit helpers using `UInt16`.
/// Swift's `Float16` is unavailable in Mac Catalyst universal builds (`x86_64`), whereas Core ML `.float16`
/// `MLMultiArray` tensors use raw IEEE-754 binary16 (`UInt16`) storage on every architecture.
public enum Float16Bits {
  public static let zero: UInt16 = 0x0000
  public static let one: UInt16 = 0x3C00

  @inline(__always)
  public static func fromFloat(_ value: Float) -> UInt16 {
    #if arch(arm64) && !targetEnvironment(macCatalyst)
    return Float16(value).bitPattern
    #else
    return encodeIEEE754(value)
    #endif
  }

  @inline(__always)
  public static func toFloat(_ bits: UInt16) -> Float {
    #if arch(arm64) && !targetEnvironment(macCatalyst)
    return Float(Float16(bitPattern: bits))
    #else
    return decodeIEEE754(bits)
    #endif
  }

  /// IEEE-754 binary32 → binary16 conversion with round-to-nearest-even (tested on every architecture).
  public static func encodeIEEE754(_ value: Float) -> UInt16 {
    let bits = value.bitPattern
    let sign = UInt16((bits >> 16) & 0x8000)
    let exp = Int((bits >> 23) & 0xFF)
    let mant = bits & 0x007F_FFFF
    if exp == 255 {
      if mant == 0 { return sign | 0x7C00 }
      let payload = UInt16(mant >> 13)
      return sign | 0x7C00 | (payload == 0 ? 1 : payload)
    }
    let halfExp = exp - 127 + 15
    if halfExp >= 31 {
      return sign | 0x7C00
    }
    if halfExp <= 0 {
      if halfExp < -10 { return sign }
      let fullMant = mant | 0x0080_0000
      let shift = 14 - halfExp
      let halfBit: UInt32 = 1 << (shift - 1)
      let remainderMask: UInt32 = (1 << shift) - 1
      let remainder = fullMant & remainderMask
      var rounded = fullMant >> shift
      if remainder > halfBit || (remainder == halfBit && (rounded & 1) != 0) {
        rounded += 1
      }
      return sign | UInt16(rounded)
    }
    let remainder = mant & 0x1FFF
    var roundedMant = mant >> 13
    if remainder > 0x1000 || (remainder == 0x1000 && (roundedMant & 1) != 0) {
      roundedMant += 1
      if roundedMant == 0x0400 {
        let nextExp = halfExp + 1
        if nextExp >= 31 { return sign | 0x7C00 }
        return sign | UInt16(nextExp << 10)
      }
    }
    return sign | UInt16(halfExp << 10) | UInt16(roundedMant)
  }

  /// IEEE-754 binary16 → binary32 conversion (handles normals, subnormals, signed zeros, ±Inf, NaN).
  public static func decodeIEEE754(_ h: UInt16) -> Float {
    let sign = UInt32(h & 0x8000) << 16
    let exp = Int((h >> 10) & 0x1F)
    let mant = UInt32(h & 0x03FF)
    let fBits: UInt32
    if exp == 0 {
      if mant == 0 {
        fBits = sign
      } else {
        var m = mant
        var e: Int32 = 127 - 14
        while (m & 0x0400) == 0 {
          m <<= 1
          e -= 1
        }
        m &= 0x03FF
        fBits = sign | (UInt32(e) << 23) | (m << 13)
      }
    } else if exp == 31 {
      fBits = sign | 0x7F80_0000 | (mant << 13)
    } else {
      fBits = sign | (UInt32(exp + (127 - 15)) << 23) | (mant << 13)
    }
    return Float(bitPattern: fBits)
  }

  /// SIMD-accelerated contiguous conversion of `count` float16 values (`UInt16`) into `Float`.
  @discardableResult
  public static func convertToFloat(_ src: UnsafeRawPointer, into dst: UnsafeMutablePointer<Float>, count: Int) -> Bool {
    guard count > 0 else { return true }
    var sBuf = vImage_Buffer(
      data: UnsafeMutableRawPointer(mutating: src),
      height: 1,
      width: vImagePixelCount(count),
      rowBytes: count * MemoryLayout<UInt16>.stride
    )
    var dBuf = vImage_Buffer(
      data: UnsafeMutableRawPointer(dst),
      height: 1,
      width: vImagePixelCount(count),
      rowBytes: count * MemoryLayout<Float>.stride
    )
    return vImageConvert_Planar16FtoPlanarF(&sBuf, &dBuf, vImage_Flags(kvImageNoFlags)) == kvImageNoError
  }

  /// SIMD-accelerated contiguous conversion of `count` `Float` values into float16 (`UInt16`).
  @discardableResult
  public static func convertFromFloat(_ src: UnsafePointer<Float>, into dst: UnsafeMutableRawPointer, count: Int) -> Bool {
    guard count > 0 else { return true }
    var sBuf = vImage_Buffer(
      data: UnsafeMutableRawPointer(mutating: src),
      height: 1,
      width: vImagePixelCount(count),
      rowBytes: count * MemoryLayout<Float>.stride
    )
    var dBuf = vImage_Buffer(
      data: dst,
      height: 1,
      width: vImagePixelCount(count),
      rowBytes: count * MemoryLayout<UInt16>.stride
    )
    return vImageConvert_PlanarFtoPlanar16F(&sBuf, &dBuf, vImage_Flags(kvImageNoFlags)) == kvImageNoError
  }
}
