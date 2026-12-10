import Testing
import Foundation
import CoreImage
@testable import VideoAgentCore

/// Super-resolution model sizing, eligibility, cost formatting, and chunk cache key checks.
@Suite struct SuperResolutionTests {
  @Test func scaleStopsAt2KOr4K() {
    #expect(SuperScaler.scale(for: CGSize(width: 180, height: 320), level: 4) == 4, "a small clip: the model's whole 4×")
    #expect(SuperScaler.scale(for: CGSize(width: 1080, height: 1920), level: 4) == 2, "1080p to 4K: 3840 / 1920")
    #expect(abs(SuperScaler.scale(for: CGSize(width: 1080, height: 1920), level: 2) - 2560.0 / 1920) < 1e-9, "1080p to 2K")
    #expect(SuperScaler.scale(for: CGSize(width: 2160, height: 3840), level: 4) == 1, "4K footage: nothing to add")
    #expect(SuperScaler.longest(2) == 2560 && SuperScaler.longest(4) == 3840)
  }

  @Test func usedOnlyWhereTheFootageIsShownBigger() {
    let small = CGSize(width: 540, height: 960), full = CGSize(width: 1080, height: 1920), hd = CGSize(width: 720, height: 1280)
    #expect(SuperScaler.wanted(shown: small, onto: 1080, level: 2, whole: small), "540p shown at 1080: twice as big")
    #expect(SuperScaler.wanted(shown: hd, onto: 1080, level: 4, whole: hd), "a 720p clip in a 1080p video (1.5×)")
    #expect(!SuperScaler.wanted(shown: full, onto: 1080, level: 4, whole: full), "1080p at 1080: shown as filmed")
    #expect(!SuperScaler.wanted(shown: CGSize(width: 1000, height: 1778), onto: 1080, level: 4, whole: full), "8 % bigger: not worth it")
    #expect(!SuperScaler.wanted(shown: small, onto: 1080, level: 0, whole: small), "Super resolution off")
    #expect(!SuperScaler.wanted(shown: CGSize(width: 1080, height: 1920), onto: 2160, level: 4, whole: CGSize(width: 2160, height: 3840)),
            "4K footage: already 4K, nothing to grow into")
  }

  @Test func theFactorThatBestFits() {
    #expect(SuperScaler.pick(enlargement: 1.5, offered: [1.5]) == 1.5, "720p in 1080p: 1.5× straight")
    #expect(SuperScaler.pick(enlargement: 1.5, offered: [2]) == 2, "none smaller that reaches it: the next one up, scaled down")
    #expect(SuperScaler.pick(enlargement: 3, offered: [1.5, 2, 4]) == 4 && SuperScaler.pick(enlargement: 1.3, offered: [1.5, 2, 4]) == 1.5)
    #expect(SuperScaler.pick(enlargement: 3, offered: [1.5, 2]) == 2, "none reaches it: the biggest, scaled up the rest")
    #expect(SuperScaler.pick(enlargement: 2, offered: []) == nil)
  }

  @Test func theNoteSaysWhatItDoes() {
    let tiny = CGSize(width: 320, height: 568)
    #expect(SuperScaler.note(enlargement: 1, size: CGSize(width: 1080, height: 1920), video: true).contains("own size or smaller"))
    #expect(SuperScaler.note(enlargement: 1.5, size: CGSize(width: 2160, height: 3840), video: true).contains("too large"))
    let n = SuperScaler.note(enlargement: 3.4, size: tiny, video: true)
    if SuperScaler.offered(tiny).isEmpty { #expect(n.contains("doesn't take a clip this size"), "\(n)") }
    else { #expect(n.contains("Adds detail when you save") && n.contains("3.4×"), "\(n)") }
  }

  @Test func whatTheScalersTake() {
    #expect(SuperScaler.fits(CGSize(width: 1280, height: 720), video: true) && SuperScaler.fits(CGSize(width: 180, height: 320), video: true))
    #expect(!SuperScaler.fits(CGSize(width: 1920, height: 1080), video: true), "a clip over 1280: past the low-latency scaler's most")
    #expect(SuperScaler.fits(CGSize(width: 1280, height: 720), video: false) && !SuperScaler.fits(CGSize(width: 1920, height: 1080), video: false),
            "a photo up to 1280×720 (memory)")
    #expect(!SuperScaler.fits(CGSize(width: 2160, height: 3840), video: false) && !SuperScaler.fits(CGSize(width: 64, height: 64), video: true))
  }

  @Test func anAutoReframedPieceIsMeasuredByItsReframeCrop() throws {
    let p = try JSONDecoder().decode(EditDocument.Piece.self, from: Data(#"{"clip": "c", "in": 0, "out": 2, "crop": {"x": 0, "y": 0, "w": 1280, "h": 720}, "reframe": {"path": []}}"#.utf8))
    let size = CGSize(width: 1280, height: 720), frame = CGSize(width: 1080, height: 1920)
    let box = Renderer.superBox(p, size: size, frame: frame, photo: false)
    #expect(abs(box.width - 405) < 2 && abs(box.height - 720) < 1, "the reframe's crop: \(box)")
    #expect(SuperScaler.wanted(shown: box.size, onto: Framing.shown(box, frame).width, level: 4, whole: size), "so shown bigger")
  }

  @Test func theCostIsSaidInRoundNumbers() {
    func cost(_ s: Double, download: Bool = false) -> SuperResolutionCost { SuperResolutionCost(seconds: s, frames: 300, photos: 0, download: download) }
    #expect(cost(3).words == "about 5 seconds" && cost(42).words == "about 45 seconds" && cost(57).words == "about a minute" && cost(80).words == "about a minute"
            && cost(150).words == "about 3 minutes", "\(cost(150).words)")
    #expect(!cost(4).worthAsking && cost(12).worthAsking && cost(0, download: true).worthAsking)
  }

  @Test func keptAt2KOr4K() {
    let big = CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 4320, height: 7680))
    let k4 = Renderer.superKept(big, size: CGSize(width: 1080, height: 1920), level: 4)
    #expect(k4.factor == 2 && k4.image.extent.size == CGSize(width: 2160, height: 3840), "4K: \(k4.image.extent)")
    let small = CIImage(color: .gray).cropped(to: CGRect(x: 0, y: 0, width: 720, height: 1280))
    let s2 = Renderer.superKept(small, size: CGSize(width: 180, height: 320), level: 2)
    #expect(s2.factor == 4 && s2.image.extent.size == CGSize(width: 720, height: 1280), "under 2K: kept whole")
  }

  @Test func aSavesChunksAreDrawnAgainForTheModels() {
    var q = EditDocument.Quality()
    q.superRes = 4
    #expect(q.modelKey.contains("models:v"), "Super resolution")
    q.superRes = nil; q.enhance = 3
    #expect(q.modelKey.contains("models:v"), "Portrait HD")
    q.enhance = 1; q.denoise = 2
    #expect(q.modelKey.isEmpty, "HD and the rest keep their chunks")
  }
}
