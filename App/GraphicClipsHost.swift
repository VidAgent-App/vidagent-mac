// Per-clip HyperFrames rendering host for native timeline `graphicClips[]`: each enabled HTML graphic clip runs
// inside its own isolated `HFOverlay` (`WKWebView`) driven on its own local clock `0…duration` (`srcIn + (t - from)`).
// Template graphic clips compile into `edit.motion` and are rendered by `MotionPump`, while custom HTML graphic clips
// render here and composite natively in `Renderer.drawnGraphicClip` (with Core Image transform, opacity, blend & layer order).
import Foundation
import CoreImage
import VideoAgentCore

@MainActor
final class GraphicClipsHost {
  private let doc: EditDocument
  private let media: [String: URL]
  private let captureScale: Double
  private let zoom: Double
  private let pause: Double
  private var views: [Int: HFOverlay] = [:]
  private var lastFrame: [Int: (ms: Int, image: CIImage)] = [:]
  private var removed = false

  init(doc: EditDocument, media: [String: URL], captureScale: Double = 1, pause: Double = 0) {
    self.doc = doc
    self.media = media
    self.captureScale = captureScale
    self.zoom = captureScale < 1 ? 1.0 : 1.25
    self.pause = pause
  }

  /// Ensures the `WKWebView` for enabled HTML graphic clip `index` is loaded and ready to seek.
  private func overlay(for index: Int) async throws -> HFOverlay? {
    guard !removed, doc.graphicClips.indices.contains(index) else { return nil }
    let clip = doc.graphicClips[index]
    guard clip.valid, clip.disabled != true, clip.isHTML, let html = clip.html else { return nil }
    if let existing = views[index] { return existing }
    let w = clip.width ?? doc.format.width
    let h = clip.height ?? doc.format.height
    let scheme = VAScheme(html: html, renderer: Renderer(doc, media: media))
    let hf = HFOverlay(width: w, height: h, scheme: scheme, captureScale: captureScale, zoom: zoom)
    views[index] = hf
    do {
      try await hf.loadPage()
      if removed { hf.remove(); views[index] = nil; throw CancellationError() }
      return hf
    } catch {
      hf.remove()
      views[index] = nil
      throw error
    }
  }

  /// Seeks graphic clip `index` to clip-local time `localTime` (seconds) and returns an IOSurface-backed CIImage.
  func frame(index: Int, localTime: Double) async throws -> CIImage? {
    guard !removed else { throw CancellationError() }
    let ms = Int((max(0, localTime) * 1000).rounded())
    if let cached = lastFrame[index], cached.ms == ms {
      return cached.image
    }
    guard let hf = try await overlay(for: index) else { return nil }
    let cg = try await hf.frame(at: max(0, localTime), waitForForeground: pause)
    let img = Renderer.surfaceImage(cg)
    lastFrame[index] = (ms, img)
    return img
  }

  func remove() {
    guard !removed else { return }
    removed = true
    for (_, v) in views { v.remove() }
    views.removeAll()
    lastFrame.removeAll()
  }
}
