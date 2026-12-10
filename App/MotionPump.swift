// Motion items in the render: when an edit has `motion` and this build's runtime implements the core its items need,
// the graphics layer comes from the motion runtime (MotionOverlay) instead of the legacy HyperFrames page. Capture is
// planned from the runtime's per-item signatures and done per item: each distinct (item, signature) is
// captured once, alone, cut to what it paints, by several web views ahead of the native render, and each frame is its
// items' sprites composited in drawing order. While an item only moves and fades (a graphic's exit, a caption's pop),
// its frames are one sprite moved natively. Sprites are kept in the disk cache by their signature, with no
// timeline time in it, so a retime or re-cut captures nothing it already has; ChunkedRender's graphics key is
// built from the frames' keys. The number of web views follows the device's heat and memory.
import Foundation
import UIKit
import CoreImage
import VideoAgentCore

@MainActor
enum MotionPump {
  /// True when the renderer draws this edit's graphics from its motion items.
  static func usable(_ doc: EditDocument) -> Bool {
    guard let m = doc.motion, m.itemCount > 0, MotionFiles.available else { return false }
    return MotionFiles.core >= m.core
  }

  /// Choose the motion renderer, but never let a final export drop graphics that have no legacy-page fallback.
  /// Optional previews may still show the native layers while graphics are unavailable, as they do off screen.
  static func useForRendering(_ doc: EditDocument, requireGraphics: Bool) throws -> Bool {
    try useForRendering(doc, requireGraphics: requireGraphics, runtimeAvailable: MotionFiles.available, runtimeCore: MotionFiles.core)
  }

  static func useForRendering(_ doc: EditDocument, requireGraphics: Bool, runtimeAvailable: Bool, runtimeCore: Int) throws -> Bool {
    guard let m = doc.motion, m.itemCount > 0 else { return false }
    let supported = runtimeAvailable && runtimeCore >= m.core
    if requireGraphics, !supported, doc.graphics == nil { throw RenderErrorText(unavailableMessage) }
    return supported
  }

  static let unavailableMessage = "The graphics needed for this video aren't available yet. Keep VidAgent open while connected to the internet, then try exporting again. If this continues, update VidAgent."

  /// Sprites unless turned off (UserDefaults motionWholeFrames: every frame one whole capture).
  static var sprites: Bool { !UserDefaults.standard.bool(forKey: "motionWholeFrames") }

  /// How many capture web views a full render gets: 4 when the Mac is cool and has 16 GB or more, 3 when it's warm,
  /// has less memory or is in Low Power Mode, 2 when it's critically hot; never below 2. Each view is
  /// its own WebKit process (about 100–150 MB). UserDefaults motionWorkers overrides it (benchmarks).
  static func workers() -> Int {
    let forced = UserDefaults.standard.integer(forKey: "motionWorkers")
    if forced > 0 { return min(forced, 8) }
    let pi = ProcessInfo.processInfo
    var n: Int
    switch pi.thermalState {
    case .nominal: n = 6
    case .fair: n = 4
    case .serious: n = 3
    default: n = 2
    }
    let gb = Double(pi.physicalMemory) / 1_073_741_824
    // Cap Mac Catalyst default capture WebViews to 4 (each spawns a ~120MB WebContent process, multiplied across
    // companion/captions pumps); explicit UserDefaults `motionWorkers` still overrides for benchmarks.
    n = min(n, gb >= 16 && pi.thermalState == .nominal ? 4 : 3)
    if pi.isLowPowerModeEnabled { n = min(n, 3) }
    return max(2, n)
  }

  /// The graphics pump for an edit's motion items, with a companion for the items drawn behind the person, and one for
  /// Single Line captions (laid on with a difference blend: `difference`).
  static func make(doc: EditDocument, media: [String: URL], views n: Int, captureScale: Double, pause: Double) async throws -> HFFramePump {
    guard let m = doc.motion else { throw RenderErrorText("This edit has no motion items.") }
    let fileKeys = MediaFingerprint.fileKeys(media)
    let sourceKeys = MediaFingerprint.motionItemReferences(m, available: Set(media.keys)).mapValues {
      $0.isEmpty ? "" : MediaFingerprint.combined(fileKeys, ids: $0)
    }
    let one = singleLine(doc, m)
    let caps = doc.captions?.layer != nil ? captionIDs(m) : []
    let hideFromFront = one.union(caps)
    let front = try await pump(doc, m, media: media, sourceKeys: sourceKeys, views: caps.isEmpty ? n : max(1, n / 2), captureScale: captureScale, pause: pause,
                               layer: m.behind.isEmpty ? .all : .front, hiding: hideFromFront)
    if !m.behind.subtracting(hideFromFront).isEmpty {
      front.companion = try await pump(doc, m, media: media, sourceKeys: sourceKeys, views: 1, captureScale: captureScale, pause: pause, layer: .behind, hiding: hideFromFront)
    }
    let layeredCaps = caps.subtracting(one)
    if !layeredCaps.isEmpty {
      front.captions = try await pump(doc, m, media: media, sourceKeys: sourceKeys, views: n, captureScale: captureScale, pause: pause, layer: .all, only: layeredCaps)
    }
    if !one.isEmpty {
      let diffPump = try await pump(doc, m, media: media, sourceKeys: sourceKeys, views: 1, captureScale: captureScale, pause: pause, layer: .all, only: one)
      if doc.captions?.layer != nil { front.captionsDifference = diffPump } else { front.difference = diffPump }
    }
    return front
  }

  static func captionIDs(_ m: EditDocument.MotionDoc) -> Set<String> {
    guard let motion = try? JSONSerialization.jsonObject(with: Data(m.json.utf8)) as? [String: Any],
          let items = motion["items"] as? [[String: Any]] else { return [] }
    return Set(items.compactMap { ($0["type"] as? String) == "caption" ? $0["id"] as? String : nil })
  }

  static func singleLine(_ doc: EditDocument, _ m: EditDocument.MotionDoc) -> Set<String> {
    guard let c = doc.captions, c.hasSingleLine,
          let motion = try? JSONSerialization.jsonObject(with: Data(m.json.utf8)) as? [String: Any],
          let table = CaptionAnimations.singleLineTable(motion: motion, enter: c.enter, overrides: c.overrides ?? [:], fps: Double(doc.format.fps)) else { return [] }
    return Set(table.keys)
  }

  private static func pump(_ doc: EditDocument, _ m: EditDocument.MotionDoc, media: [String: URL], sourceKeys: [String: String], views n: Int, captureScale: Double,
                           pause: Double, layer: MotionOverlay.Layer, hiding: Set<String> = [], only: Set<String>? = nil) async throws -> HFFramePump {
    let zoom = captureScale < 1 ? 1.0 : 1.25            // as the legacy pump: camera-free, but the same capture sizes
    let sub = min(max(doc.motionBlur ?? 1, 1), 8)
    // the captions' In, Out and Loop (CaptionAnimations), at the capture rate
    let moves = doc.captions.flatMap { c in
      (try? JSONSerialization.jsonObject(with: Data(m.json.utf8)) as? [String: Any]).flatMap {
        CaptionAnimations.table(motion: $0, enter: c.enter, exit: c.exit, loop: c.loop, overrides: c.overrides ?? [:],
                                rotation: c.rotation, opacity: c.opacity, fps: Double(doc.format.fps * sub))
      }
    }
    // Bilingual captions' second lines (CaptionTranslation), for the captions whose words they were made from
    let subs = doc.captions?.translation.flatMap { t in
      (try? JSONSerialization.jsonObject(with: Data(m.json.utf8)) as? [String: Any]).flatMap { t.subs(motion: $0) }
    }
    // Per-word caption highlights (CaptionHighlights)
    let highlights = doc.captions?.highlights.flatMap { h in
      (try? JSONSerialization.jsonObject(with: Data(m.json.utf8)) as? [String: Any]).flatMap { h.table(motion: $0) }
    }
    // Single Line captions' words, on the page that shows them
    let one = only == nil ? nil : doc.captions.flatMap { c in
      (try? JSONSerialization.jsonObject(with: Data(m.json.utf8)) as? [String: Any]).flatMap {
        CaptionAnimations.singleLineTable(motion: $0, enter: c.enter, overrides: c.overrides ?? [:], fps: Double(doc.format.fps * sub))
      }
    }
    guard let html = MotionOverlay.page(json: m.json, width: doc.format.width, height: doc.format.height, fps: doc.format.fps * sub, layer: layer,
                                        captionMoves: CaptionAnimations.script(moves), captionSubs: CaptionTranslation.script(subs),
                                        captionHighlights: CaptionHighlights.script(highlights),
                                        captionOne: CaptionAnimations.singleLineScript(one), hiding: hiding, only: only) else {
      throw RenderErrorText(unavailableMessage)
    }
    let scheme = VAScheme(html: html, renderer: Renderer(doc, media: media))
    let views = (0..<n).map { _ in HFOverlay(width: doc.format.width, height: doc.format.height, scheme: scheme, captureScale: captureScale, zoom: zoom) }
    try await withThrowingTaskGroup(of: Void.self) { g in for v in views { g.addTask { try await v.loadPage() } }; try await g.waitForAll() }
    let z = zoom * captureScale
    let cap = CGSize(width: (Double(doc.format.width) * z).rounded(), height: (Double(doc.format.height) * z).rounded())
    let first = views[0]
    let pump = try await HFFramePump.make(views: views, doc: doc, z: z, capSize: cap, pause: pause, label: "motion \(MotionFiles.build ?? "?") \(only == nil ? layer.rawValue : "difference")",
                                      sprites: sprites) { times in
      try await MotionOverlay.plans(first, times: times, behind: m.behind, layer: layer, hiding: hiding, only: only)?.map {
        mediaEntries($0, sourceKeys: sourceKeys)
      }
    }
    // (an animated caption is captured from WebKit, where its animation is drawn: the painter doesn't draw it)
    // (and one with a second line or per-word highlights, which the painter doesn't draw either)
    pump.native = sprites ? NativeCaptions.items(m.json)
      .subtracting(moves.map { Set($0.keys) } ?? [])
      .subtracting(subs.map { Set($0.keys) } ?? [])
      .subtracting(CaptionHighlights.itemIDs(highlights)) : []
    return pump
  }

  /// Both complete-frame and rest-sprite signatures must change when a referenced image changes.
  static func mediaEntries(_ entries: [MotionOverlay.Entry], sourceKeys: [String: String]) -> [MotionOverlay.Entry] {
    entries.map { entry in
      guard let key = sourceKeys[entry.id], !key.isEmpty else { return entry }
      let suffix = "|media:" + key
      return MotionOverlay.Entry(id: entry.id, sig: entry.sig + suffix, isolated: entry.isolated,
        m: entry.m, c: entry.c, a: entry.a, at: entry.at, rest: entry.rest.map { $0 + suffix })
    }
  }
}
