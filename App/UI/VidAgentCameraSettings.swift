// The VidAgent camera's choices, apart from the capture so they can be tested: the countdown, the recording limit,
// the takes, which qualities and zoom stops a camera offers, the looks and the backgrounds.
import Foundation
import VideoAgentCore

/// Seconds before recording starts once you press record. The screen counts down 10 … 1.
enum CameraCountdown: Int, CaseIterable, Identifiable {
  case none = 0, three = 3, five = 5, ten = 10
  var id: Int { rawValue }
  var title: String { self == .none ? "None" : "\(rawValue)s" }

  /// The numbers shown, one a second: [10, 9 … 1].
  var numbers: [Int] { rawValue == 0 ? [] : Array((1...rawValue).reversed()) }

  /// The number on screen `elapsed` seconds after record was pressed; nil before it starts and once it's over.
  func number(at elapsed: Double) -> Int? {
    guard rawValue > 0, elapsed >= 0, elapsed < Double(rawValue) else { return nil }
    return rawValue - Int(elapsed)
  }
}

/// A take stops on its own at the limit (the slider in Timer, up to 10 minutes).
struct RecordingLimit: Equatable {
  static let range: ClosedRange<Double> = 5...600
  var seconds: Double = 600 { didSet { seconds = Self.clamp(seconds) } }

  init(seconds: Double = 600) { self.seconds = Self.clamp(seconds) }
  static func clamp(_ s: Double) -> Double { min(max(s.rounded(), range.lowerBound), range.upperBound) }
  func reached(_ elapsed: Double) -> Bool { elapsed >= seconds }
  func remaining(_ elapsed: Double) -> Double { max(0, seconds - elapsed) }
}

/// The takes so far, oldest first: the strip under the preview, and the order they join the project's media.
struct CameraTakes {
  struct Take: Identifiable, Equatable {
    let id = UUID()
    let url: URL
    var duration: Double
  }
  private(set) var all: [Take] = []

  var isEmpty: Bool { all.isEmpty }
  var count: Int { all.count }
  var urls: [URL] { all.map(\.url) }

  @discardableResult mutating func add(_ url: URL, duration: Double) -> Take {
    let t = Take(url: url, duration: duration)
    all.append(t)
    return t
  }

  /// Takes it out of the list and hands back its file, for the caller to delete.
  mutating func remove(_ id: UUID) -> URL? {
    guard let i = all.firstIndex(where: { $0.id == id }) else { return nil }
    return all.remove(at: i).url
  }
}

// MARK: quality

enum CameraResolution: String, CaseIterable, Identifiable {
  case hd = "HD", twoK = "2K", fourK = "4K"
  var id: String { rawValue }
  /// The file's size, upright (portrait; `size(landscape:)` swaps it for 16:9 landscape).
  var size: (width: Int, height: Int) {
    switch self { case .hd: (1080, 1920); case .twoK: (1440, 2560); case .fourK: (2160, 3840) }
  }
  func size(landscape: Bool) -> (width: Int, height: Int) {
    let s = size
    return landscape ? (s.height, s.width) : s
  }
  /// The camera format it's drawn from (landscape, as the sensor reads): HD from 1080p, 2K and 4K from 2160p.
  var captureWidth: Int { self == .hd ? 1920 : 3840 }
  var captureHeight: Int { self == .hd ? 1080 : 2160 }
}

/// What one of the camera's formats can do.
struct CameraFormatInfo: Equatable {
  var width: Int, height: Int
  var maxFPS: Double
  var hdr: Bool
}

struct CameraQuality: Equatable {
  var resolution: CameraResolution = .hd
  var fps: Int = 30
  var hdr = false
  /// The button: "HD" over "30".
  var label: String { "\(resolution.rawValue)\n\(fps)" }
}

/// Which qualities a camera offers: a resolution, frame rate and HDR only show when one of its formats can do them.
struct CameraQualityOptions {
  static let frameRates = [24, 30, 60]
  let formats: [CameraFormatInfo]

  private func formats(_ r: CameraResolution) -> [CameraFormatInfo] {
    formats.filter { $0.width == r.captureWidth && $0.height == r.captureHeight }
  }
  func offers(_ q: CameraQuality) -> Bool {
    formats(q.resolution).contains { $0.maxFPS >= Double(q.fps) - 0.5 && (!q.hdr || $0.hdr) }
  }

  /// The resolutions shown.
  var resolutions: [CameraResolution] {
    CameraResolution.allCases.filter { r in Self.frameRates.contains { offers(CameraQuality(resolution: r, fps: $0)) } }
  }
  /// The frame rates shown for a resolution.
  func frameRates(_ r: CameraResolution) -> [Int] { Self.frameRates.filter { offers(CameraQuality(resolution: r, fps: $0)) } }
  /// Whether HDR shows for a resolution (at any of its frame rates).
  func hdr(_ r: CameraResolution) -> Bool { Self.frameRates.contains { offers(CameraQuality(resolution: r, fps: $0, hdr: true)) } }

  enum Choice { case resolution, fps, hdr }

  /// The closest quality the camera can do to `q`, keeping what was just chosen: another resolution costs most,
  /// then switching HDR, then a frame rate further away. nil when the camera has no formats at all.
  func fitted(_ q: CameraQuality, keeping kept: Choice? = nil) -> CameraQuality? {
    if offers(q) { return q }
    let order = CameraResolution.allCases
    var best: (CameraQuality, Double)?
    for r in order {
      for f in Self.frameRates {
        for h in [false, true] {
          let c = CameraQuality(resolution: r, fps: f, hdr: h)
          guard offers(c) else { continue }
          if kept == .resolution && r != q.resolution || kept == .fps && f != q.fps || kept == .hdr && h != q.hdr { continue }
          let cost = Double(abs(order.firstIndex(of: r)! - order.firstIndex(of: q.resolution)!)) * 1000
            + (h == q.hdr ? 0 : 100) + Double(abs(f - q.fps))
          if best == nil || cost < best!.1 { best = (c, cost) }
        }
      }
    }
    if best == nil, kept != nil { return fitted(q) }          // the choice itself can't be had: the nearest anyway
    return best?.0
  }
}

// MARK: zoom

enum CameraZoom {
  /// The stops on the zoom pill and in the rail, from the camera's lenses: 0.5× when it has an ultra wide, 1× and
  /// 2× (the main camera and its crop), each telephoto at the zoom where the camera switches to it, and a digital
  /// 5× on a camera with no telephoto. `min`, `max` and `lenses` are in the shown scale (1× = the main camera).
  static func stops(min lo: Double, max hi: Double, lenses: [Double]) -> [Double] {
    var out: [Double] = [1, 2]
    if lo <= 0.51 { out.append(0.5) }
    let tele = lenses.map { ($0 * 2).rounded() / 2 }.filter { $0 > 2.01 }     // a switch at or under 2× is the main camera
    out += tele
    if tele.isEmpty && hi >= 5 { out.append(5) }
    return Array(Set(out)).sorted().filter { $0 >= lo - 0.01 && $0 <= hi + 0.01 }
  }

  static func label(_ z: Double) -> String {
    let n = z.rounded() == z ? String(Int(z)) : String(format: "%g", z)
    return "\(n.hasPrefix("0.") ? String(n.dropFirst()) : n)×"
  }
}

// MARK: looks and backgrounds

/// A look in Filters: a VidAgent grade, recorded into the file.
struct CameraLook: Identifiable, Equatable {
  let id: String
  let name: String
  let grade: EditDocument.Grade?

  static let none = CameraLook(id: "none", name: "None", grade: nil)

  private static func look(_ id: String, _ name: String, _ set: (inout EditDocument.Grade) -> Void) -> CameraLook {
    var g = EditDocument.Grade(); set(&g); return CameraLook(id: id, name: name, grade: g)
  }

  /// None, then the graded looks, then a few plain ones.
  static let all: [CameraLook] = [
    none,
    look("warm-studio", "Warm Studio") { $0.exposure = -0.03; $0.contrast = 1.1; $0.saturation = 1.06; $0.temperature = 0.06; $0.fade = 0.01 },
    look("gold-rush", "Gold Rush") { $0.exposure = -0.05; $0.contrast = 1.1; $0.saturation = 1.08; $0.vignette = 0.18 },
    look("clean-take", "Clean Take") { $0.exposure = -0.1; $0.contrast = 1.12; $0.saturation = 0.9; $0.vignette = 0.1 },
    look("soft-haze", "Soft Haze") { $0.exposure = -0.03; $0.contrast = 1.08; $0.saturation = 1.02; $0.temperature = 0.02; $0.vignette = 0.2 },
    look("open-house", "Open House") { $0.exposure = 0.03; $0.contrast = 0.97; $0.temperature = -0.06; $0.fade = 0.03; $0.bloom = 0.08 },
    look("headroom", "Headroom") { $0.exposure = 0.05; $0.contrast = 1.04; $0.saturation = 1.1; $0.temperature = 0.08; $0.tint = -0.03 },
    look("glossy-spread", "Glossy Spread") { $0.contrast = 1.15; $0.saturation = 0.78 },
    look("fact-sheet", "Fact Sheet") { $0.exposure = 0.05; $0.contrast = 0.97; $0.saturation = 0.9; $0.fade = 0.05 },
    look("teal-flash", "Teal Flash") { $0.contrast = 1.08; $0.saturation = 1.05; $0.vignette = 0.12 },
    look("dark-diptych", "Dark Diptych") { $0.exposure = -0.03; $0.contrast = 1.08; $0.saturation = 0.92 },
    look("tape-collage", "Tape Collage") { $0.contrast = 1.08; $0.saturation = 1.1; $0.temperature = 0.05; $0.grain = 0.1 },
    look("punk-collage", "Punk Collage") { $0.contrast = 1.06; $0.saturation = 0.95; $0.grain = 0.08 },
    look("golden-hour", "Golden Hour") { $0.contrast = 1.04; $0.saturation = 1.12; $0.temperature = 0.3; $0.bloom = 0.1 },
    look("cool", "Cool") { $0.contrast = 1.05; $0.temperature = -0.28; $0.tint = -0.04 },
    look("matte", "Matte") { $0.contrast = 0.92; $0.saturation = 0.85; $0.fade = 0.06 },
    look("film", "Film") { $0.contrast = 1.06; $0.saturation = 0.9; $0.temperature = 0.06; $0.fade = 0.02; $0.halation = 0.25; $0.grain = 0.12 },
    look("mono", "Mono") { $0.contrast = 1.12; $0.saturation = 0 },
  ]
}

/// What's behind you: the camera's own picture, or you cut out over a green screen, a blur or a photo.
enum CameraBackground: Equatable {
  case none, green, blur, photo
  var title: String {
    switch self { case .none: "None"; case .green: "Green screen"; case .blur: "Blur"; case .photo: "Photo" }
  }
}
