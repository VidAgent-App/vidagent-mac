// Reusable CLI implementation for `va-render` so both the standalone VideoAgentCore binary and the full
// VideoAgentAssets binary (with bundled sound effects, video effects, transitions, and LUTs) share one code path.
import Foundation
import CoreImage
import ImageIO

public enum VARenderCLI {
  private struct FontLibraryManifest: Decodable {
    struct Face: Decodable {
      let file: String
      let weight: String
      let style: String
    }
    struct Family: Decodable {
      let family: String
      let faces: [Face]
    }
    let families: [Family]
  }

  /// Resolves a font family name from an explicit `--fonts` folder (either `<dir>/<Family>/*.ttf|otf|woff|woff2`,
  /// a `font-library.json` catalog like `App/Resources/hyperframes/`, or direct files) plus any discovered
  /// `App/Resources/hyperframes` fallback directories.
  public static func makeFontResolver(explicitDir: String? = nil, searchRoots: [URL] = defaultFontSearchDirs()) -> @Sendable (String) -> (files: [URL], weight: Double?)? {
    var dirs: [URL] = []
    if let explicitDir, !explicitDir.isEmpty {
      dirs.append(URL(fileURLWithPath: explicitDir, isDirectory: true))
    }
    for d in searchRoots where !dirs.contains(where: { $0.standardizedFileURL == d.standardizedFileURL }) {
      dirs.append(d)
    }

    // Pre-parse any `font-library.json` catalogs once at startup so font lookups during rendering are O(1).
    var catalogLookup: [String: (url: URL, weight: Double?)] = [:]
    let fm = FileManager.default
    for dir in dirs {
      let manifestURL = dir.appendingPathComponent("font-library.json")
      guard let data = try? Data(contentsOf: manifestURL),
            let manifest = try? JSONDecoder().decode(FontLibraryManifest.self, from: data) else { continue }
      for fam in manifest.families {
        let key = fam.family.lowercased()
        guard catalogLookup[key] == nil else { continue }
        if let picked = pickManifestFace(fam.faces, in: dir, fm: fm) {
          catalogLookup[key] = picked
        }
      }
    }
    let frozenCatalog = catalogLookup
    let frozenDirs = dirs
    let allowedExts: Set<String> = ["ttf", "otf", "woff", "woff2"]

    return { family in
      let trimmed = family.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { return nil }
      // 1. `<dir>/<Family>/*` subfolder (explicit downloaded Google fonts or custom fonts)
      for dir in frozenDirs {
        let folder = dir.appendingPathComponent(trimmed, isDirectory: true)
        if let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) {
          let files = names.filter { !$0.hasPrefix(".") && allowedExts.contains(($0 as NSString).pathExtension.lowercased()) }
            .sorted().map { folder.appendingPathComponent($0) }
          if !files.isEmpty { return (files: files, weight: nil) }
        }
      }
      // 2. `font-library.json` catalog (e.g. `App/Resources/hyperframes/font-library.json` — Bodoni Moda, Abril Fatface, etc.)
      if let hit = frozenCatalog[trimmed.lowercased()] {
        return (files: [hit.url], weight: hit.weight)
      }
      // 3. Direct flat file match inside a fonts directory (e.g. `PlayfairDisplay.ttf`, `BodoniModa.woff2`)
      let squashed = trimmed.lowercased().filter { $0.isLetter || $0.isNumber }
      for dir in frozenDirs {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { continue }
        let matches = names.filter { name in
          guard !name.hasPrefix(".") else { return false }
          let ext = (name as NSString).pathExtension.lowercased()
          guard allowedExts.contains(ext) else { return false }
          let base = ((name as NSString).deletingPathExtension).lowercased().filter { $0.isLetter || $0.isNumber }
          return base == squashed || base == squashed + "regular"
        }.sorted()
        if let first = matches.first {
          return (files: [dir.appendingPathComponent(first)], weight: nil)
        }
      }
      return nil
    }
  }

  private static func pickManifestFace(_ faces: [FontLibraryManifest.Face], in dir: URL, fm: FileManager) -> (url: URL, weight: Double?)? {
    let existing = faces.filter { fm.fileExists(atPath: dir.appendingPathComponent($0.file).path) }
    guard !existing.isEmpty else { return nil }
    let uprights = existing.filter { $0.style.lowercased() != "italic" }
    let pool = uprights.isEmpty ? existing : uprights

    // Prefer a variable face (weight like "400 900"), using weight 700 clamped into its range (matching RuntimeFonts).
    for face in pool {
      let parts = face.weight.split(separator: " ").compactMap { Double($0) }
      if parts.count == 2 {
        let clamped = min(max(700.0, parts[0]), parts[1])
        return (dir.appendingPathComponent(face.file), clamped)
      }
    }
    // Otherwise prefer the static upright face closest to weight 700 (or 400 when only regular exists).
    let best = pool.min { a, b in
      let wa = Double(a.weight.trimmingCharacters(in: .whitespaces)) ?? 400
      let wb = Double(b.weight.trimmingCharacters(in: .whitespaces)) ?? 400
      return abs(wa - 700) < abs(wb - 700)
    } ?? pool[0]
    return (dir.appendingPathComponent(best.file), nil)
  }

  public static func defaultFontSearchDirs() -> [URL] {
    var out: [URL] = []
    let fm = FileManager.default
    func addIfExists(_ url: URL) {
      let std = url.standardizedFileURL
      guard fm.fileExists(atPath: std.path), !out.contains(std) else { return }
      out.append(std)
    }
    if let envDir = ProcessInfo.processInfo.environment["VA_FONTS_DIR"], !envDir.isEmpty {
      addIfExists(URL(fileURLWithPath: envDir, isDirectory: true))
    }
    var roots: [URL] = [URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true)]
    if let exe = CommandLine.arguments.first, !exe.isEmpty {
      roots.append(URL(fileURLWithPath: exe).resolvingSymlinksInPath().deletingLastPathComponent())
    }
    for root in roots {
      var cur = root.standardizedFileURL
      for _ in 0..<8 {
        addIfExists(cur.appendingPathComponent("App/Resources/hyperframes", isDirectory: true))
        let parent = cur.deletingLastPathComponent()
        if parent == cur { break }
        cur = parent
      }
    }
    return out
  }

  public static func run(arguments: [String] = Array(CommandLine.arguments.dropFirst())) async throws {
    var args = arguments
    if args.first == "--hdr-cube" {
      guard args.count == 4, let transfer = HDRToneMap.Transfer(rawValue: args[1]), let side = Int(args[2]), (2...65).contains(side),
            let text = HDRToneMap.cubeText(transfer, side: side) else { print("usage: va-render --hdr-cube <hlg|pq> <side> <out.cube>"); exit(2) }
      try text.write(toFile: args[3], atomically: true, encoding: .utf8)
      print("wrote \(args[3])")
      exit(0)
    }
    if args.first == "--make-person-mask" {
      guard args.count >= 5, let from = Double(args[3]), let to = Double(args[4]), to > from else {
        print("usage: va-render --make-person-mask <clip file> <media-dir> <from s> <to s> [rotate]"); exit(2)
      }
      let file = URL(fileURLWithPath: args[1]), id = ClipAnalyzer.shortID(file)
      let folder = URL(fileURLWithPath: args[2]).appendingPathComponent("cutouts").appendingPathComponent(id)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      let rotate = args.count > 5 ? Int(args[5]) ?? 0 : 0
      let name = "_\(Int((from * 1000).rounded()))_\(Int((to * 1000).rounded()))"
      let began = Date()
      try await CutoutMaker.make(file, from: from, to: to, rotate: rotate, person: true, out: folder.appendingPathComponent(PersonEffects.kind + name + ".vamask"))
      let mask = Date().timeIntervalSince(began)
      try await PersonFaces.make(file, from: from, to: to, rotate: rotate, out: folder.appendingPathComponent(PersonFaces.kind + name + "." + PersonFaces.fileExtension))
      print(String(format: "person mask %.2f s, faces %.2f s, for %.2f s of clip", mask, Date().timeIntervalSince(began) - mask, to - from))
      exit(0)
    }
    func opt(_ name: String) -> String? {
      guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
      defer { args.removeSubrange(i...(i + 1)) }
      return args[i + 1]
    }
    if args.first == "--text-look" {
      let width = opt("--width").flatMap(Int.init) ?? 1920, height = opt("--height").flatMap(Int.init) ?? 1080
      let size = opt("--size").flatMap(Double.init) ?? 64.5, ground = opt("--background") ?? "#000000"
      let fontFile = opt("--font-file"), weight = opt("--weight").flatMap(Double.init), step = opt("--step").flatMap(Int.init) ?? 0
      guard args.count == 4, width > 0, height > 0, size > 0,
            let look = try? JSONDecoder().decode(Cover.Look.self, from: Data(contentsOf: URL(fileURLWithPath: args[1]))),
            let words = try? String(contentsOfFile: args[2], encoding: .utf8) else {
        print("usage: va-render --text-look <look.json> <words.txt> <out.png> [--width w] [--height h] [--size px] [--background #rrggbb] [--font-file ttf [--weight n]]"); exit(2)
      }
      if let fontFile { Graphics.extraFont = { _ in (files: [URL(fileURLWithPath: fontFile)], weight: weight) } }
      var layer = Cover.Layer(kind: .text, size: size / Double(width), text: words.trimmingCharacters(in: .newlines))
      layer.look = look
      if fontFile != nil { layer.font = "--font-file" }
      guard let made = CoverText.draw(layer, look: look, frameWidth: Double(width), step: step),
            let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { print("couldn't draw the words"); exit(1) }
      if ground != "none" {
        ctx.setFillColor(Graphics.color(hex: ground) ?? CGColor(gray: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
      }
      ctx.draw(made.image, in: CGRect(x: (Double(width) - Double(made.image.width)) / 2, y: (Double(height) - Double(made.image.height)) / 2,
                                      width: Double(made.image.width), height: Double(made.image.height)))
      guard let image = ctx.makeImage(), let out = CGImageDestinationCreateWithURL(URL(fileURLWithPath: args[3]) as CFURL, "public.png" as CFString, 1, nil) else { print("couldn't make the picture"); exit(1) }
      CGImageDestinationAddImage(out, image, nil)
      guard CGImageDestinationFinalize(out) else { print("couldn't write \(args[3])"); exit(1) }
      print("wrote \(args[3])")
      exit(0)
    }
    let scale = opt("--scale").flatMap(Double.init) ?? 1
    let from = opt("--from").flatMap(Double.init), to = opt("--to").flatMap(Double.init)
    let frameList = opt("--frames")
    let chunkDir = opt("--chunks")
    let workers = opt("--workers").flatMap(Int.init) ?? 2
    let chosenMbps = opt("--mbps").flatMap(Int.init)
    let even = args.contains("--even"); args.removeAll { $0 == "--even" }
    let saveHDR = args.contains("--hdr"); args.removeAll { $0 == "--hdr" }
    let fontsDir = opt("--fonts")
    Graphics.extraFont = makeFontResolver(explicitDir: fontsDir)
    let overlayDir = opt("--overlay"), behindDir = opt("--behind"), graphicClipsDir = opt("--graphic-clips")
    let audioOut = opt("--audio")
    guard args.count >= 3 || (audioOut != nil && args.count >= 2) else { print("usage: va-render <edit.json> <media-dir> <out.mp4 | out-dir with --frames> [--scale k] [--from s] [--to s]"); exit(2) }
    let doc = try EditDocument.decode(Data(contentsOf: URL(fileURLWithPath: args[0])))
    let dir = URL(fileURLWithPath: args[1])
    var media: [String: URL] = [:]
    for f in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] where media[ClipAnalyzer.shortID(f)] == nil {
      media[ClipAnalyzer.shortID(f)] = f
    }
    for c in (try? FileManager.default.contentsOfDirectory(at: dir.appendingPathComponent("cutouts"), includingPropertiesForKeys: nil)) ?? [] {
      for f in (try? FileManager.default.contentsOfDirectory(at: c, includingPropertiesForKeys: nil)) ?? [] where ["vamask", PersonFaces.fileExtension].contains(f.pathExtension) {
        let name = f.deletingPathExtension().lastPathComponent
        guard let kind = name.split(separator: "_").first else { continue }
        media[Cutout.mediaKey(clip: c.lastPathComponent, kind: String(kind), name: name)] = f
      }
    }
    if args.contains("--listen") {
      let l = try await Listen.edit(doc, media: media)
      var out = "", j = 0
      for w in l.transcript.words { while j < l.joins.count && l.joins[j] <= w.a { out += " ‖"; j += 1 }; out += " " + w.w }
      print("heard:" + out); print("joins:", l.joins)
      exit(0)
    }
    let r = Renderer(doc, media: media)
    if let audioOut {
      let s = try await r.voiceSamples()
      try AudioDecoder.writeWAV(MonoAudio(sampleRate: 48_000, samples: s), to: URL(fileURLWithPath: audioOut))
      print("wrote \(String(format: "%.2f", Double(s.count) / 48_000)) s of audio to \(audioOut)")
      exit(0)
    }
    func pngs(_ dir: String?) -> ((Double) async throws -> CIImage?)? {
      guard let dir else { return nil }
      let fps = Double(doc.format.fps)
      return { t in
        let f = URL(fileURLWithPath: dir).appendingPathComponent(String(format: "%04d.png", Int((t * fps).rounded())))
        return FileManager.default.fileExists(atPath: f.path) ? CIImage(contentsOf: f) : nil
      }
    }
    r.overlay = pngs(overlayDir); r.overlayBehind = pngs(behindDir)
    if let graphicClipsDir {
      r.graphicClipFrame = { i, local in
        let f = URL(fileURLWithPath: graphicClipsDir).appendingPathComponent("\(i)").appendingPathComponent("\(Int((max(0, local) * 1000).rounded())).png")
        guard let source = CGImageSourceCreateWithURL(f as CFURL, nil), let cg = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        return Renderer.surfaceImage(cg)
      }
    }
    if let frameList {
      let out = URL(fileURLWithPath: args[2])
      try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
      for t in frameList.split(separator: ",").compactMap({ Double($0) }) {
        let img = try await r.frame(at: t, scale: scale)
        try Frames.writeJPEG(img, to: out.appendingPathComponent(String(format: "f_%06.2f.jpg", t)), quality: 0.9)
      }
      print("wrote frames to \(out.path)")
    } else if let chunkDir {
      let errorFile = opt("--error-file")
      let rep = try await ChunkedRender.render(doc, media: media, to: URL(fileURLWithPath: args[2]), chunkDir: URL(fileURLWithPath: chunkDir), scale: scale,
                                               videoBitrate: chosenMbps.map { $0 * 1_000_000 }, evenSize: even, hdr: saveHDR, workers: workers,
                                               onFailure: { f in
                                                 FileHandle.standardError.write(f.json() + Data("\n".utf8))
                                                 if let errorFile { try? f.json().write(to: URL(fileURLWithPath: errorFile)) }
                                               })
      let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
      print(String(data: try e.encode(rep), encoding: .utf8)!)
    } else {
      var o = RenderOptions(); o.scale = scale; o.hdr = saveHDR
      if let from { o.from = from }; o.to = to
      var last = -1
      let rep = try await r.render(to: URL(fileURLWithPath: args[2]), options: o) { p in
        let pc = Int(p * 10); if pc != last { last = pc; FileHandle.standardError.write("\(pc * 10)% ".data(using: .utf8)!) }
      }
      let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
      print("\n" + String(data: try e.encode(rep), encoding: .utf8)!)
    }
  }
}
