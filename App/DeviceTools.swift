// The tools an AI calls (through Edit Pilot, the local connector or the Automation Server) that need the footage, the
// audio or the renderer: frames, contact sheets, text read from a frame, a stretch transcribed again, beats, listening
// to the mix, previews, covers, scopes and exports. Everything runs on this device.
import Foundation
import AVFoundation
import CoreGraphics
import CoreImage
import Observation
import UIKit
import UniformTypeIdentifiers
import Vision
import VideoAgentCore

@MainActor @Observable
final class DeviceTools {
  static let shared = DeviceTools()

  /// The open project, when the app has one.
  private var store: ProjectStore? { ProjectLibrary.live?.current }

  // MARK: tools that need the footage

  struct ToolError: LocalizedError { var errorDescription: String? }

  /// render_preview's `only`: the edit's graphics without the footage, over black, at their timeline times: all of them
  /// ("graphics"), the captions alone ("captions") or one block by its id (a motion item's id is its block's).
  nonisolated static func graphicsOnly(_ doc: EditDocument, _ only: String) throws -> EditDocument {
    var d = EditDocument()
    d.format = doc.format
    d.length = doc.duration
    d.motionBlur = doc.motionBlur
    if only == "graphics" {
      d.texts = doc.texts; d.graphics = doc.graphics; d.motion = doc.motion; d.graphicClips = doc.graphicClips
      return d
    }
    guard let m = doc.motion, var o = try JSONSerialization.jsonObject(with: Data(m.json.utf8)) as? [String: Any],
          let items = o["items"] as? [[String: Any]] else {
      throw ToolError(errorDescription: "this edit's graphics are one hand-written page, so they can't be shown one at a time: use only: \"graphics\"")
    }
    let keep = items.filter { only == "captions" ? $0["type"] as? String == "caption" : $0["id"] as? String == only }
    guard !keep.isEmpty else {
      let ids = items.compactMap { $0["type"] as? String == "caption" ? nil : $0["id"] as? String }
      throw ToolError(errorDescription: only == "captions" ? "this edit has no captions" : "no graphic \"\(only)\" (the blocks' ids: \(ids.joined(separator: ", ")))")
    }
    o["items"] = keep
    d.motion = try EditDocument.MotionDoc(json: String(decoding: try JSONSerialization.data(withJSONObject: o), as: UTF8.self))
    return d
  }

  /// Runs one tool (frames, previews, export, re-transcribe, OCR…). Pass `store` to work on a project other than the
  /// open one, and `overrideDoc` to inspect an unsaved in-memory `EditDocument` without changing `edit.json` on disk.
  func runLocal(
    _ tool: String,
    _ args: [String: Any],
    store overrideStore: ProjectStore? = nil,
    overrideDoc: EditDocument? = nil
  ) async throws -> [[String: Any]] {
    try await runTool(tool, args, overrideStore: overrideStore, overrideDoc: overrideDoc)
  }


  private func jsonText(_ obj: [String: Any]) throws -> [[String: Any]] {
    let data = try JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])
    return [["type": "text", "text": String(decoding: data, as: UTF8.self)]]
  }

  private func runTool(
    _ tool: String,
    _ args: [String: Any],
    overrideStore: ProjectStore? = nil,
    overrideDoc: EditDocument? = nil
  ) async throws -> [[String: Any]] {
    // the project the call names when it isn't the one open here (an AI exporting one of its clips' videos), else the
    // open one: a tool never acts on a different video than the one it was asked about
    let store: ProjectStore
    if let overrideStore {
      store = overrideStore
    } else if let requested = (args["project"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !requested.isEmpty {
      if requested == self.store?.name, let openStore = self.store {
        store = openStore
      } else {
        guard ProjectLibrary.names().contains(requested) else {
          throw ToolError(errorDescription: "Project \"\(requested)\" is not on this Mac.")
        }
        store = ProjectLibrary.live?.store(requested) ?? ProjectStore(name: requested)
      }
    } else {
      guard let resolved = self.store ?? ProjectLibrary.live?.current else { throw ToolError(errorDescription: "no project open") }
      store = resolved
    }
    let clipID = args["clip"] as? String ?? ""
    func clip() throws -> (URL, ClipAnalysis) {
      guard let c = store.clips.first(where: { $0.id == clipID }) else {
        throw ToolError(errorDescription: "no clip \(clipID) on this Mac")
      }
      if let a = store.analysis(for: clipID) { return (c.file, a) }
      // Pass-1 clip already on disk: synthesize lightweight ClipAnalysis from probed dimensions/duration so frame & range tools work immediately.
      let probed = store.probedMedia[clipID]
      let rawFallback: [String: Any] = [
        "id": c.id,
        "source": c.file.lastPathComponent,
        "kind": c.kind.rawValue,
        "duration": probed?.duration ?? 0,
        "media": [
          "width": probed?.width ?? 0,
          "height": probed?.height ?? 0,
          "fps": 30,
          "hdr": false,
          "rotationDegrees": 0,
          "codec": "",
          "audioChannels": c.kind == .photo ? 0 : 2
        ]
      ]
      let fallbackData = try JSONSerialization.data(withJSONObject: rawFallback)
      let fallback = try JSONDecoder().decode(ClipAnalysis.self, from: fallbackData)
      return (c.file, fallback)
    }
    switch tool {
    case "get_frames":
      let (url, a) = try clip()
      if a.kind == .audio { throw ToolError(errorDescription: "\(clipID) is audio; it has no frames (use its transcript)") }
      if a.kind == .photo {
        let size = min(max(args["size"] as? Int ?? 512, 128), 1024)
        guard let img = PhotoLoader.load(url, maxSide: size) else { throw ToolError(errorDescription: "can't read photo \(clipID)") }
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("frame-\(UUID().uuidString).jpg")
        defer { try? FileManager.default.removeItem(at: f) }
        try Frames.writeJPEG(img, to: f, quality: 0.75)
        return [["type": "image", "mimeType": "image/jpeg", "data": try Data(contentsOf: f).base64EncodedString()],
                ["type": "text", "text": "photo \(clipID), \(a.media.width)×\(a.media.height) (the whole photo; times don't apply)"]]
      }
      let times = (args["times"] as? [Double] ?? []).prefix(8).map { min(max($0, 0), a.duration - 0.05) }
      let size = min(max(args["size"] as? Int ?? 512, 128), 1024)
      let extra = a.orientation?.suggestedExtraRotation ?? 0
      let asset = AVURLAsset(url: url)
      var frames: [(t: Double, image: CGImage)] = []
      for t in times {
        guard let img = try? await Frames.deliveredStill(asset, at: t, maxSide: size, extraRotation: extra) else { continue }
        frames.append((t, img))
      }
      return try frames.map { t, img in
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("frame-\(UUID().uuidString).jpg")
        defer { try? FileManager.default.removeItem(at: f) }
        try Frames.writeJPEG(img, to: f, quality: 0.75)
        return ["type": "image", "mimeType": "image/jpeg", "data": try Data(contentsOf: f).base64EncodedString()]
      } + [["type": "text", "text": "frames at \(frames.map { String(format: "%.2f", $0.t) }.joined(separator: ", ")) s"]]

    case "transcribe_range":
      let (url, _) = try clip()
      let a = args["a"] as? Double ?? 0, b = args["b"] as? Double ?? 0
      guard b > a else { throw ToolError(errorDescription: "b must be after a") }
      let audio = try await AudioDecoder.decodeMono(AVURLAsset(url: url))
      let wav = FileManager.default.temporaryDirectory.appendingPathComponent("range-\(UUID().uuidString).wav")
      defer { try? FileManager.default.removeItem(at: wav) }
      try AudioDecoder.writeWAV(audio, to: wav, from: a, to: b)
      let tr = try await Transcriber.transcribe(wav, offset: a)
      return [["type": "text", "text": "\(clipID) \(a)-\(b): \(tr.text)"]]

    case "read_text":
      let (url, a) = try clip()
      let t = args["t"] as? Double ?? 0
      let extra = a.orientation?.suggestedExtraRotation ?? 0
      guard let img = try? await Frames.deliveredStill(AVURLAsset(url: url), at: t, extraRotation: extra) else {
        throw ToolError(errorDescription: "couldn't decode a frame at \(t)")
      }
      let lf = LabelReader.ocr(img, t: t, sharpness: Frames.sharpness(img), extraRotation: 0)
      let d = try ProjectStore.encoder.encode(lf)
      return [["type": "text", "text": String(data: d, encoding: .utf8) ?? "{}"]]

    case "render_preview":
      var doc = try overrideDoc ?? store.editDocument()
      guard doc.duration > 0 else {
        return [["type": "text", "text": "The timeline is currently empty (0.00 s), so there are no frames to preview."]]
      }
      let a = args["from"] as? Double ?? 0, b = min(args["to"] as? Double ?? doc.duration, doc.duration)
      let only = (args["only"] as? String).flatMap { $0.isEmpty ? nil : $0 }
      if let only { doc = try Self.graphicsOnly(doc, only) }
      let n = min(max(args["frames"] as? Int ?? 4, 1), 8)
      let times = (0..<n).map { a + (b - a) * (Double($0) + 0.5) / Double(n) }
      let (r, hf) = try await EditRendering.renderer(doc, media: store.media, preview: true)
      defer { hf?.remove() }
      let images = try await Renderer.offMain { () -> [CGImage] in
        var imgs: [CGImage] = []
        for t in times { imgs.append(try await r.frame(at: t, scale: 0.5)) }
        return imgs
      }
      var out: [[String: Any]] = []
      for img in images {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("preview-\(UUID().uuidString).jpg")
        defer { try? FileManager.default.removeItem(at: f) }
        try Frames.writeJPEG(img, to: f, quality: 0.75)
        out.append(["type": "image", "mimeType": "image/jpeg", "data": try Data(contentsOf: f).base64EncodedString()])
      }
      var note = "timeline \(times.map { String(format: "%.2f", $0) }.joined(separator: ", ")) s of \(String(format: "%.2f", doc.duration)) s"
      if let only { note += only == "graphics" ? ", graphics only, over black" : only == "captions" ? ", the captions alone, over black" : ", graphic \(only) alone, over black" }
      if (doc.graphics != nil || doc.motion != nil || doc.hasHTMLGraphics) && hf == nil {
        note += ". VidAgent's window is minimized or on another desktop, so these frames show the video and native layers only: the graphics (captions, titles, motion items) render only while the window is on screen (ask the user to bring it back; the export waits for it)."
      } else if let hf {
        note += ", graphics included"
        if FrameCache.checking { note += " (" + FrameCache.checkReport(hf.caches) + ")" }   // -frameCacheCheck
      }
      out.append(["type": "text", "text": note])
      return out

    case "export" where args["graphics_only"] as? Bool == true:
      let saved = try await Exporter.shared.exportGraphics(store)
      return [["type": "text", "text": "\(saved): the graphics alone, with a see-through background (HEVC with alpha, .mov), to lay over the video in another editor."]]
    case "export":
      if let doc = try? store.editDocument(), doc.duration <= 0 {
        throw ToolError(errorDescription: "The timeline is empty — add at least one clip before exporting.")
      }
      let result = try await Exporter.shared.export(store)
      let report = result.report
      let peak = report.truePeak.map { String(format: ", true peak %.1f dBTP", $0) } ?? ""
      return [["type": "text", "text": "\(result.savedDescription). \(String(format: "%.1f", report.seconds)) s at \(String(format: "%.1f", report.lufs)) LUFS\(peak), rendered in \(report.renderSeconds) s on this Mac (\(report.detail))."]]
    case "render_cover":
      return try await renderCoverTool(args, store: store, overrideDoc: overrideDoc)
    case "export_cover":
      return try await exportCoverTool(args, store: store, overrideDoc: overrideDoc)
    case "export_gif":
      return try await exportGIFTool(args, store: store, overrideDoc: overrideDoc)
    case "export_audio":
      return try await exportAudioTool(store: store, overrideDoc: overrideDoc)
    case "export_range":
      return try await exportRangeTool(args, store: store)
    case "listen":
      var doc: EditDocument
      if let pieces = args["pieces"] as? [[String: Any]] {
        doc = try EditDocument.decode(JSONSerialization.data(withJSONObject: ["pieces": pieces]))
      } else if let overrideDoc {
        doc = overrideDoc
      } else {
        guard store.hasEdit else { throw ToolError(errorDescription: "there's no edit yet: pass pieces to listen to, or set_edit first") }
        doc = try store.editDocument()
      }
      let from = args["from"] as? Double ?? 0, to = args["to"] as? Double
      let media = store.media, d = doc
      let r = try await Renderer.offMain { try await Listen.edit(d, media: media, from: from, to: to) }
      let words = r.transcript.words
      var heard = "", ji = 0
      for w in words {
        while ji < r.joins.count && r.joins[ji] <= w.a { heard += " ‖"; ji += 1 }
        heard += " " + w.w
      }
      let notes = r.joins.map { j -> String in
        let before = words.filter { $0.b <= j + 0.05 }.suffix(3).map(\.w).joined(separator: " ")
        let after = words.filter { $0.a >= j - 0.05 }.prefix(3).map(\.w).joined(separator: " ")
        let crossing = words.first { $0.a < j - 0.05 && $0.b > j + 0.05 }
        return String(format: "join at %.2f s: …%@ ‖ %@…", j, before, after) + (crossing.map { " (\"\($0.w)\" runs across the cut: check it)" } ?? "")
      }
      return [["type": "text", "text": "Heard (‖ = a cut):\(heard)\n" + notes.joined(separator: "\n")]]

    case "find_beats":
      let (url, a) = try clip()
      guard a.kind != .photo else { throw ToolError(errorDescription: "\(clipID) is a photo; it has no sound") }
      let audio = try await AudioDecoder.decodeMono(AVURLAsset(url: url), sampleRate: 22_050)
      let from = args["from"] as? Double ?? 0, to = args["to"] as? Double
      guard var grid = Beats.analyze(audio.samples, sampleRate: audio.sampleRate, from: from, to: to, beatsPerBar: args["beatsPerBar"] as? Int ?? 4) else {
        throw ToolError(errorDescription: "\(clipID): too short (or silent) to find a beat; give at least 4 s of music")
      }
      let total = grid.beats.count
      if total > 160 { grid.beats = Array(grid.beats.prefix(160)) }   // the rest follow from firstBeat + n × interval
      let json = String(decoding: try JSONEncoder().encode(grid), as: UTF8.self)
      return [["type": "text", "text": "\(clipID): \(json)" + (total > 160 ? "\n(first 160 of \(total) beats listed; beat n = firstBeat + n × interval)" : "")]]

    case "contact_sheet":
      let (url, a) = try clip()
      if a.kind == .audio { throw ToolError(errorDescription: "\(clipID) is audio") }
      let from = args["from"] as? Double ?? 0, to = min(args["to"] as? Double ?? a.duration, a.duration)
      let every = max(args["every"] as? Double ?? max((to - from) / 20, 0.5), 0.25)
      let times = Array(stride(from: from + min(0.1, every / 2), to: to, by: every).prefix(30))
      let extra = a.orientation?.suggestedExtraRotation ?? 0
      var frames: [(t: Double, image: CGImage)] = []
      let sheetAsset = AVURLAsset(url: url)
      for t in times {
        guard let img = try? await Frames.deliveredStill(sheetAsset, at: t, maxSide: 360, extraRotation: extra) else { continue }
        frames.append((t, img))
      }
      guard let sheet = ContactSheet.make(frames, cols: 5, cell: 240) else { throw ToolError(errorDescription: "couldn't make the sheet") }
      return [try jpegBlock(sheet, quality: 0.72), ["type": "text", "text": "\(clipID): \(frames.count) frames every \(String(format: "%.2f", every)) s from \(String(format: "%.1f", from)) to \(String(format: "%.1f", to)) (times stamped on each)"]]

    case "best_frame":
      let (url, a) = try clip()
      guard a.kind != .audio else { throw ToolError(errorDescription: "\(clipID) is audio") }
      let extra = a.orientation?.suggestedExtraRotation ?? 0
      var t = 0.0
      if a.kind != .photo {
        let goal = BestFrame.Goal(rawValue: args["for"] as? String ?? "sharp") ?? .sharp
        let lo = max(args["a"] as? Double ?? 0, 0), hi = min(args["b"] as? Double ?? a.duration, a.duration)
        guard hi > lo, let best = await BestFrame.find(AVURLAsset(url: url), a: lo, b: hi, goal: goal, extraRotation: extra) else { throw ToolError(errorDescription: "no frames between a and b") }
        t = best.t
      }
      let full: CGImage? = a.kind == .photo ? PhotoLoader.load(url) : try? await Frames.deliveredStill(AVURLAsset(url: url), at: t, extraRotation: extra)
      guard let img = full else { throw ToolError(errorDescription: "couldn't decode the frame at \(t)") }
      let read = LabelReader.ocr(img, t: t)
      let words = read.words.prefix(120).map { w -> [Any] in
        let xs = [w.tl[0], w.tr[0], w.bl[0], w.br[0]], ys = [w.tl[1], w.tr[1], w.bl[1], w.br[1]]
        return [w.w, xs.min()!, ys.min()!, xs.max()!, ys.max()!]
      }
      let info: [String: Any] = ["clip": clipID, "t": t, "size": [img.width, img.height], "words": words,
                                 "note": "boxes are [word, x0, y0, x1, y1] in still pixels; for highlights give words (and near) or a box"]
      let small = PhotoLoader.resize(img, maxSide: 1024)
      return [try jpegBlock(small, quality: 0.8), ["type": "text", "text": String(data: try JSONSerialization.data(withJSONObject: info), encoding: .utf8) ?? "{}"]]

    case "inspect_cutout":
      let inspected = try await CutoutInspector.inspect(args, store: store, overrideDoc: overrideDoc)
      let json = String(data: try JSONSerialization.data(withJSONObject: inspected.info, options: [.sortedKeys]), encoding: .utf8) ?? "{}"
      return [try jpegBlock(inspected.image, quality: 0.82), ["type": "text", "text": json]]

    case "inspect_audio_mix":
      return try await MCPDeepInspectors.inspectAudioMix(args, store: store, overrideDoc: overrideDoc)

    case "inspect_color_scopes":
      return try await MCPDeepInspectors.inspectColorScopes(args, store: store, overrideDoc: overrideDoc) { img, q in
        try self.jpegBlock(img, quality: q)
      }

    case "focus_editor":
      return MCPDeepInspectors.focusEditor(args, store: store)

    default:
      throw ToolError(errorDescription: "unknown tool \(tool)")
    }
  }

  // MARK: - Device Tools: Cover, Export Variants, Vision Object Tracking

  private func renderCoverImage(_ coverArg: [String: Any]?, store: ProjectStore, overrideDoc: EditDocument?) async throws -> (image: CGImage, cover: Cover) {
    let doc = try? overrideDoc ?? store.editDocument()
    let fallbackSize = store.settings.size
    let width = max(16, doc?.format.width ?? fallbackSize.w)
    let height = max(16, doc?.format.height ?? fallbackSize.h)
    let size = CGSize(width: width, height: height)

    let cover: Cover
    if let coverArg {
      guard let parsed = Cover(json: coverArg) else {
        throw ToolError(errorDescription: "Invalid `cover` object supplied to render_cover.")
      }
      cover = parsed
    } else if let saved = VideoCover.saved(in: store.dir) {
      cover = saved
    } else {
      cover = Cover(time: 0, layers: [])
    }

    var baseImage: CGImage? = nil
    if let picID = cover.picture, let url = store.media[picID] {
      baseImage = PhotoLoader.load(url, maxSide: max(width, height))
    } else if let clipID = cover.clip, let url = store.media[clipID] {
      let at = max(0, cover.at ?? 0)
      let extra = store.analysis(for: clipID)?.orientation?.suggestedExtraRotation ?? 0
      baseImage = try? await Frames.deliveredStill(AVURLAsset(url: url), at: at, maxSide: max(width, height), extraRotation: extra)
    } else if let doc, doc.duration > 0 {
      let t = max(0, min(cover.time ?? 0, max(0, doc.duration - 0.05)))
      let media = await VideoCover.withStickers(doc, store.media)
      let (r, hf) = try await EditRendering.renderer(doc, media: media, preview: true)
      defer { hf?.remove() }
      baseImage = try? await Renderer.offMain { try await r.frame(at: t, scale: 1.0) }
    } else if let first = store.clips.first(where: { $0.kind != .audio }) {
      if first.kind == .photo {
        baseImage = PhotoLoader.load(first.file, maxSide: max(width, height))
      } else {
        baseImage = try? await Frames.deliveredStill(AVURLAsset(url: first.file), at: 0, maxSide: max(width, height))
      }
    }

    var layerImages: [String: CGImage] = [:]
    for layer in cover.layers where layer.kind == .photo || layer.kind == .sticker {
      if let img = await VideoCover.layerPicture(layer, media: store.media, side: max(width, height)) {
        layerImages[layer.id] = img
      }
    }
    guard let drawn = CoverPainter.draw(cover, base: baseImage, size: size, image: { layerImages[$0.id] }) else {
      throw ToolError(errorDescription: "Couldn't render cover image for \"\(store.title)\".")
    }
    return (drawn, cover)
  }

  private func renderCoverTool(_ args: [String: Any], store: ProjectStore, overrideDoc: EditDocument?) async throws -> [[String: Any]] {
    let (img, cover) = try await renderCoverImage(args["cover"] as? [String: Any], store: store, overrideDoc: overrideDoc)
    let preview = PhotoLoader.resize(img, maxSide: 1024)
    let meta: [String: Any] = [
      "ok": true,
      "project": store.name,
      "width": img.width,
      "height": img.height,
      "layers": cover.layers.count,
      "previewOnly": args["cover"] != nil
    ]
    return [try jpegBlock(preview, quality: 0.82), ["type": "text", "text": String(decoding: try JSONSerialization.data(withJSONObject: meta, options: [.sortedKeys]), as: UTF8.self)]]
  }

  private func exportCoverTool(_ args: [String: Any], store: ProjectStore, overrideDoc: EditDocument?) async throws -> [[String: Any]] {
    let (img, _) = try await renderCoverImage(nil, store: store, overrideDoc: overrideDoc)
    let fmt = ((args["format"] as? String) ?? "png").lowercased() == "jpg" ? "jpg" : "png"
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("cover-\(UUID().uuidString).\(fmt)")
    defer { try? FileManager.default.removeItem(at: tmp) }
    if fmt == "jpg" {
      try Frames.writeJPEG(img, to: tmp, quality: 0.92)
    } else {
      guard let data = UIImage(cgImage: img).pngData() else { throw ToolError(errorDescription: "Couldn't encode cover PNG.") }
      try data.write(to: tmp, options: .atomic)
    }
    let saved = try await Exporter.shared.saveExportedFile(tmp, name: "\(store.title) cover", ext: fmt, toPhotos: true, photo: true)
    let preview = PhotoLoader.resize(img, maxSide: 720)
    let meta: [String: Any] = ["ok": true, "project": store.name, "saved": saved, "format": fmt, "width": img.width, "height": img.height, "device": "Mac"]
    return [try jpegBlock(preview, quality: 0.8), ["type": "text", "text": String(decoding: try JSONSerialization.data(withJSONObject: meta, options: [.sortedKeys]), as: UTF8.self)]]
  }

  private func exportGIFTool(_ args: [String: Any], store: ProjectStore, overrideDoc: EditDocument?) async throws -> [[String: Any]] {
    let doc = try overrideDoc ?? store.editDocument()
    guard doc.duration > 0 else { throw ToolError(errorDescription: "The timeline is empty — add at least one clip before exporting a GIF.") }
    let shortSide = (args["shortSide"] as? NSNumber)?.intValue ?? GIFExport.defaultShortSide
    let fps = (args["fps"] as? NSNumber)?.intValue ?? GIFExport.defaultFPS
    let from = (args["from"] as? NSNumber)?.doubleValue
    let to = (args["to"] as? NSNumber)?.doubleValue
    let gif = GIFExport(shortSide: shortSide, fps: fps)
    let (url, report) = try await Exporter.shared.gifFile(store, document: doc, gif: gif, from: from, to: to)
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let saved = try await Exporter.shared.saveExportedFile(url, name: store.title, ext: "gif", toPhotos: true, photo: true)
    return try jsonText([
      "ok": true,
      "project": store.name,
      "saved": saved,
      "width": report.width,
      "height": report.height,
      "frames": report.frames,
      "seconds": (report.seconds * 100).rounded() / 100,
      "bytes": report.bytes,
      "device": "Mac"
    ])
  }

  private func exportAudioTool(store: ProjectStore, overrideDoc: EditDocument?) async throws -> [[String: Any]] {
    let (url, report) = try await Exporter.shared.soundFile(store, document: overrideDoc)
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let saved = try await Exporter.shared.saveExportedFile(url, name: store.title, ext: "m4a", toPhotos: false)
    return try jsonText([
      "ok": true,
      "project": store.name,
      "saved": saved,
      "seconds": (report.seconds * 100).rounded() / 100,
      "bytes": report.bytes,
      "device": "Mac"
    ])
  }

  private func exportRangeTool(_ args: [String: Any], store: ProjectStore) async throws -> [[String: Any]] {
    guard let from = (args["from"] as? NSNumber)?.doubleValue,
          let to = (args["to"] as? NSNumber)?.doubleValue,
          to > from else {
      throw ToolError(errorDescription: "Provide valid `from` and `to` seconds (to > from).")
    }
    let result = try await Exporter.shared.exportRange(store, from: from, to: to)
    return try jsonText([
      "ok": true,
      "project": store.name,
      "saved": result.savedDescription,
      "from": from,
      "to": to,
      "seconds": (result.report.seconds * 100).rounded() / 100,
      "renderSeconds": result.report.renderSeconds,
      "device": "Mac"
    ])
  }

  private func jpegBlock(_ img: CGImage, quality: Double) throws -> [String: Any] {
    let f = FileManager.default.temporaryDirectory.appendingPathComponent("img-\(UUID().uuidString).jpg")
    defer { try? FileManager.default.removeItem(at: f) }
    try Frames.writeJPEG(img, to: f, quality: quality)
    return ["type": "image", "mimeType": "image/jpeg", "data": try Data(contentsOf: f).base64EncodedString()]
  }
}
