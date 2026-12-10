// In an HDR save (RenderOptions.hdr) footage runs brighter than ordinary white, up to 4.9 times, and holds colours
// ordinary colour can't. Some tools only know values from black to white: a tone curve, a colour table, a blend
// mode, grain. Handed more they stop it at white, or squeeze the whole picture down to fit. `through` gives such a
// tool the part of the picture it knows, then makes each highlight as much brighter than the tool's result as it was
// brighter than white: the tool changes everything up to white as it does an ordinary picture, and a highlight goes
// where the tool took white (darker under a darkening blend, black-and-white under a black-and-white look), still
// that much brighter. A tool that changes nothing leaves an HDR picture exactly as it was.
import Foundation
import CoreImage

/// A frame being drawn for an HDR picture outside a render: the editor's preview of an HDR save. Set round the
/// drawing of one frame (`HDRPicture.$drawing.withValue(true) { … }`); the renderer's tools then treat what's brighter
/// than white as they do in an HDR save, so the preview shows what the save will be.
public enum HDRPicture {
  @TaskLocal public static var drawing = false

  /// A tool that only knows black to white, on a picture that may run brighter (HDRCarry.through), when an HDR frame
  /// is being drawn; otherwise the tool is handed the picture as it is.
  public static func upToWhite(_ image: CIImage, _ tool: (CIImage) -> CIImage) -> CIImage {
    drawing ? HDRCarry.through(image, tool) : tool(image)
  }
}

public enum HDRCarry {
  /// `tool` applied to `image` up to ordinary white, with what's brighter than white, and what's outside ordinary
  /// colour, carried through on top.
  public static func through(_ image: CIImage, _ tool: (CIImage) -> CIImage) -> CIImage {
    guard let kernel else { return tool(image) }
    let extent = image.extent
    let done = tool(under(image))
    return kernel.apply(extent: extent, arguments: [done, image])?.cropped(to: extent) ?? done
  }

  /// The part of a picture a tool that stops at white can take: every colour held between black and white, and told
  /// to Core Image as an ordinary picture (it would otherwise tone-map an HDR one on its way into a colour table).
  public static func under(_ image: CIImage) -> CIImage {
    image.applyingFilter("CIColorClamp", parameters: ["inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 0), "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1)])
      .settingContentHeadroom(1)
  }

  /// How far over white an HDR save's footage can run (HLG's peak is 4.926 times its reference white), with a little room.
  public static let peak = 5.0

  /// `tool` applied to the whole picture brought down so its brightest highlight is under white, and brought back up
  /// after. For a tool that only moves or mixes pixels (a mirror, a colour channel shifted sideways, a tile): what it
  /// does to a picture a fifth as bright is a fifth of what it does to the picture, so nothing is lost and a
  /// highlight goes where the picture under it goes. Not for a tool that adds light or bends tones (`through`).
  public static func scaled(_ image: CIImage, _ tool: (CIImage) -> CIImage) -> CIImage {
    times(peak, tool(times(1 / peak, image).settingContentHeadroom(1))).cropped(to: image.extent)
  }

  /// Gain applied to ordinary SDR pictures when compositing into HDR.
  public static let ordinaryGain = 2.5

  /// A picture `k` times as bright (its colours scaled, its opacity kept).
  public static func times(_ k: Double, _ i: CIImage) -> CIImage {
    i.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: k, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: k, z: 0, w: 0),
                                                   "inputBVector": CIVector(x: 0, y: 0, z: k, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)])
  }

  /// `colour`'s colours at `light`'s brightness, pixel by pixel (Rec.709 luma; `light`'s opacity): a tint worked out
  /// one way laid on a picture whose brightness was worked out another. Where `colour` is black, `light` as it is.
  public static func tint(of colour: CIImage, at light: CIImage) -> CIImage? {
    kernels["vaHDRTint"]?.apply(extent: light.extent, arguments: [colour, light])
  }

  /// Red from one picture, green from a second, blue from a third (the colour fringe's three shifted copies), as
  /// clear as the middle one. Core Image's own way of adding the three and clamping gives a third of the brightness
  /// on a picture read from HDR footage, and stops at white.
  public static func channels(red: CIImage, green: CIImage, blue: CIImage, extent: CGRect) -> CIImage? {
    kernels["vaHDRChannels"]?.apply(extent: extent, arguments: [red, green, blue])
  }

  static var kernel: CIColorKernel? { kernels["vaHDRCarry"] }

  /// How far apart two pictures are, channel by channel, as a share of the brighter where it's brighter than white
  /// (the difference itself up to white): a highlight's noise counts as much as a shadow's (FrameBetween.mixed).
  static func relativeDifference(_ a: CIImage, _ b: CIImage) -> CIImage? {
    kernels["vaHDRRelativeDifference"]?.apply(extent: a.extent, arguments: [a, b])
  }
  nonisolated(unsafe) static let kernels: [String: CIColorKernel] = {
    do {
      return Dictionary(try CIKernel.kernels(withMetalString: source).compactMap { k in (k as? CIColorKernel).map { (k.name, $0) } }, uniquingKeysWith: { a, _ in a })
    } catch {
      FileHandle.standardError.write("HDR carry kernel: \(error)\n".data(using: .utf8)!)
      return [:]
    }
  }()
  // (colours are premultiplied: white is the pixel's own opacity.)
  // kept: the picture as the tool saw it. gain: how much brighter the picture is than that. The tool's result is made
  // that much brighter, and the colour the clamp took off (what's left of the picture once `kept` at that gain is taken
  // away: nothing for a grey highlight) is put back as strong as the tool left the colour under it, so a tool that
  // changes nothing gives back the picture, and one that takes the colour out takes it out of the highlight too.
  static let source = #"""
  #include <CoreImage/CoreImage.h>
  using namespace metal;
  [[stitchable]] float4 vaHDRCarry(coreimage::sample_t done, coreimage::sample_t original) {
    const float3 w = float3(0.2126, 0.7152, 0.0722);
    float3 kept = clamp(original.rgb, float3(0.0), float3(original.a));
    float lumaKept = dot(kept, w), lumaOriginal = dot(original.rgb, w);
    float gain = lumaKept > 0.0001 ? max(lumaOriginal / lumaKept, 0.0) : 1.0;
    float3 colour = original.rgb - kept * gain;
    float spreadKept = max(kept.r, max(kept.g, kept.b)) - min(kept.r, min(kept.g, kept.b));
    float spreadDone = max(done.r, max(done.g, done.b)) - min(done.r, min(done.g, done.b));
    float strength = spreadKept > 0.0001 ? clamp(spreadDone / spreadKept, 0.0, 1.0) : (lumaKept > 0.0001 ? 1.0 : 0.0);
    float share = original.a > 0.0001 ? done.a / original.a : 0.0;
    return float4(done.rgb * gain + colour * strength * share, done.a);
  }
  [[stitchable]] float4 vaHDRTint(coreimage::sample_t colour, coreimage::sample_t light) {
    const float3 w = float3(0.2126, 0.7152, 0.0722);
    float lumaColour = dot(colour.rgb, w), lumaLight = dot(light.rgb, w);
    return float4(lumaColour > 0.0001 ? colour.rgb * (lumaLight / lumaColour) : light.rgb, light.a);
  }
  [[stitchable]] float4 vaHDRChannels(coreimage::sample_t r, coreimage::sample_t g, coreimage::sample_t b) {
    return float4(r.r, g.g, b.b, g.a);
  }
  [[stitchable]] float4 vaHDRRelativeDifference(coreimage::sample_t a, coreimage::sample_t b) {
    float3 d = abs(a.rgb - b.rgb) / max(float3(1.0), max(a.rgb, b.rgb));
    return float4(d, 1.0);
  }
  """#
}
