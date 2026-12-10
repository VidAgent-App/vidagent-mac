// Drawing only where a text is on screen changes nothing for a text at or under 300 px: these pictures, plain and
// styled, turned, moved and keyframed in size, saved and in the preview's own drawing, match hashes taken before that
// change, to the byte.
import Testing
import CoreGraphics
import CoreImage
import Foundation
@testable import VideoAgentCore

@Suite struct TextWindowSameTests {
  static let frame = CGRect(x: 0, y: 0, width: 1080, height: 1920)

  /// The texts: each a JSON text block on a 1080 × 1920 edit, at moment t.
  static let cases: [(name: String, text: String, t: Double)] = [
    ("label", ##"{"lines":["Hello there"],"size":120,"top":800,"from":0,"to":3}"##, 1),
    ("outline turned", ##"{"lines":["TURNED","TWO LINES"],"size":300,"top":600,"from":0,"to":3,"style":"outline","rotate":20}"##, 1),
    ("shadow moved", ##"{"lines":["Moved"],"size":80,"top":300,"from":0,"to":3,"style":"shadow","x":150,"color":"#FFD400"}"##, 1),
    ("plain wrapped", ##"{"lines":["a line far too long for the frame to hold it whole"],"size":140,"top":900,"from":0,"to":3,"style":"plain"}"##, 1),
    ("styled turned", ##"{"lines":["STYLED"],"size":200,"top":700,"from":0,"to":3,"rotate":-15,"look":{"fill":"#FFFFFF","outline":0.08,"outlineColor":"#000000","glow":0.3,"glowColor":"#00AAFF"}}"##, 1),
    ("keyframed size and turn", ##"{"lines":["GROW"],"size":100,"top":800,"from":0,"to":3,"keyframes":[{"t":0,"zoom":100,"rotate":0},{"t":2,"zoom":300,"rotate":30}]}"##, 1),
    ("keyframed styled at 300", ##"{"lines":["TOP"],"size":120,"top":800,"from":0,"to":3,"look":{"fill":"#FF0000","box":"#000000"},"keyframes":[{"t":0,"zoom":120},{"t":1,"zoom":300}]}"##, 2),
  ]

  static func doc(_ text: String) throws -> EditDocument {
    let json = #"{"format":{"width":1080,"height":1920,"fps":30},"pieces":[{"clip":"a","in":0,"out":3}],"texts":["# + text + "]}"
    return try JSONDecoder().decode(EditDocument.self, from: Data(json.utf8))
  }

  /// FNV-1a of an image's pixels drawn into 8-bit sRGB RGBA.
  static func hash(_ image: CGImage) -> String {
    let w = image.width, h = image.height
    guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let data = c.data else { return "none" }
    c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    let p = data.bindMemory(to: UInt8.self, capacity: w * h * 4)
    var f: UInt64 = 0xcbf29ce484222325
    for i in 0..<(w * h * 4) { f = (f ^ UInt64(p[i])) &* 0x100000001b3 }
    return "\(w)x\(h):" + String(f, radix: 16)
  }

  /// Each case's saved-video drawing over black, at full size and at half, and its own picture (the preview's).
  static func hashes() throws -> [String: String] {
    var out: [String: String] = [:]
    let ctx = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
    for c in cases {
      let d = try doc(c.text)
      for k in [1.0, 0.5] {
        let f = CGRect(x: 0, y: 0, width: 1080 * k, height: 1920 * k)
        let drawn = Renderer(d, media: [:]).drawnText(0, over: CIImage(color: .black).cropped(to: f), t: c.t, scale: k)
        out["\(c.name) saved \(k)"] = ctx.createCGImage(drawn, from: f).map(hash) ?? "none"
      }
      let shown = d.texts[0].shown(at: c.t)
      out["\(c.name) picture"] = Graphics.textBlock(shown, frameW: 1080).map { hash($0.image) + "@\(Int($0.origin.x)),\(Int($0.origin.y))" } ?? "none"
    }
    return out
  }

  static let before: [String: String] = [
    "keyframed size and turn picture": "1080x344:528d751245cc5590@0,760",
    "keyframed size and turn saved 0.5": "540x960:a54324284d88384f",
    "keyframed size and turn saved 1.0": "1080x1920:a1c4b23ab7cde8e8",
    "keyframed styled at 300 picture": "795x556:5fb929607011ab22@142,722",
    "keyframed styled at 300 saved 0.5": "540x960:d6992e9bebd7f79",
    "keyframed styled at 300 saved 1.0": "1080x1920:1740c0d5a47cf1a7",
    "label picture": "1080x239:da433e7cdd5dcdf1@0,760",
    "label saved 0.5": "540x960:5a4e13d80659d877",
    "label saved 1.0": "1080x1920:e66e8a1d39540a08",
    "outline turned picture": "1080x1268:f8ce1d68c3b297e3@0,362",
    "outline turned saved 0.5": "540x960:77ab4387021a15f3",
    "outline turned saved 1.0": "1080x1920:56f2a87419b1755f",
    "plain wrapped picture": "1080x820:ad1305337f924ae9@0,582",
    "plain wrapped saved 0.5": "540x960:49d701fcd70e00cb",
    "plain wrapped saved 1.0": "1080x1920:e324230d5ad56455",
    "shadow moved picture": "1080x186:3ae77465e6ab33a4@0,260",
    "shadow moved saved 0.5": "540x960:7f162f26c80ad8ba",
    "shadow moved saved 1.0": "1080x1920:9ce63d98eb440440",
    "styled turned picture": "1140x623:3ad39d723ec0f6ed@-29,522",
    "styled turned saved 0.5": "540x960:d13e99c10bd71dd0",
    "styled turned saved 1.0": "1080x1920:f949202a3a327c70",
  ]

  @Test func atOrUnder300NothingChanges() throws {
    let now = try Self.hashes()
    for key in now.keys.sorted() where now[key] != Self.before[key] { print("HASH\t\(key)\t\(now[key]!)") }
    #expect(now == Self.before)
  }
}
