// va-render: renders an edit document with the app's renderer, from the command line.
//   va-render <edit.json> <media-dir> <out.mp4> [--scale 0.5] [--from s] [--to s] [--fonts <dir>]   (--fonts: <dir>/<Family>/ files)
//   va-render <edit.json> <media-dir> --frames t1,t2,... <out-dir> [--scale 0.5]
//   va-render <edit.json> <media-dir> <out.mp4> --chunks <dir> [--workers 2] [--even] [--mbps n] [--error-file <path>]   chunked:
//     re-renders only changed chunks; --even and --mbps as the app's export settings pass them (a preset's even sizes, a
//     chosen bitrate); a failure is printed as the app's renders/render-error.json (and written to --error-file)
//   … [--hdr]   save in HDR where the edit shows HDR footage: HEVC 10-bit, HLG; with or without --chunks
//   … [--overlay <png-dir>] [--behind <png-dir>]   graphics frames (NNNN.png) over the picture, and behind the person
//   … [--graphic-clips <dir>]   custom-HTML graphic clips' pictures made elsewhere, <dir>/<clip's index>/<its own ms>.png
//   va-render <edit.json> <media-dir> --audio <out.wav>   just the mixed audio (voice, tracks, sound effects), 48 kHz mono
//   va-render --hdr-cube <hlg|pq> <side> <out.cube>   the renderer's reading of HDR footage as a colour table
//   va-render --text-look <look.json> <words.txt> <out.png> [--width 1920] [--height 1080] [--size 64.5] [--background #000000|none]
//     [--font-file <ttf> [--weight 400]] [--step n]   words in a text look (Cover.Look, as Text › Effects sets it), centred on a
//     moving look's step
// Clip ids map to <media-dir>/IMG_<id>.MOV (iPhone names) or <media-dir>/<id>.mov|.mp4.
import Foundation
import VideoAgentCore
import CoreImage
import ImageIO

var args = Array(CommandLine.arguments.dropFirst())
if args.first == "--hdr-cube" {
  guard args.count == 4, let transfer = HDRToneMap.Transfer(rawValue: args[1]), let side = Int(args[2]), (2...65).contains(side),
        let text = HDRToneMap.cubeText(transfer, side: side) else { print("usage: va-render --hdr-cube <hlg|pq> <side> <out.cube>"); exit(2) }
  try text.write(toFile: args[3], atomically: true, encoding: .utf8)
  print("wrote \(args[3])")
  exit(0)
}
if args.first == "--make-person-mask" {
  // the person mask and face track a person effect draws from, made as the app makes them (PersonEffects), into
  // <media-dir>/cutouts/<clip id>/, with how long each took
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
  if ground != "none" {                    // "none" leaves the frame clear, to lay over a ground of your own
    ctx.setFillColor(Graphics.color(hex: ground) ?? CGColor(gray: 0, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
  }
  // the words' own box in the middle of the frame (the room round them for outlines and shadows isn't counted)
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
let saveHDR = args.contains("--hdr"); args.removeAll { $0 == "--hdr" }       // an HDR save (RenderOptions.hdr), where the edit shows HDR footage
// --fonts <dir>: the fonts the app downloads (google-fonts.json) or a person's own, for texts in them, as the app's
// FontDownloads hands them to the renderer: <dir>/<Family>/ holds a family's files, used in name order (the Latin
// file first, the other scripts after). Without it a text in such a font is drawn in the default face.
if let fontsDir = opt("--fonts") {
  Graphics.extraFont = { family in
    let folder = URL(fileURLWithPath: fontsDir).appendingPathComponent(family)
    guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return nil }
    let files = names.filter { !$0.hasPrefix(".") && ["ttf", "otf", "woff", "woff2"].contains(($0 as NSString).pathExtension.lowercased()) }
      .sorted().map { folder.appendingPathComponent($0) }
    return files.isEmpty ? nil : (files: files, weight: nil)
  }
}
let overlayDir = opt("--overlay"), behindDir = opt("--behind"), graphicClipsDir = opt("--graphic-clips")
let audioOut = opt("--audio")
guard args.count >= 3 || (audioOut != nil && args.count >= 2) else { print("usage: va-render <edit.json> <media-dir> <out.mp4 | out-dir with --frames> [--scale k] [--from s] [--to s]"); exit(2) }
let doc = try EditDocument.decode(Data(contentsOf: URL(fileURLWithPath: args[0])))
let dir = URL(fileURLWithPath: args[1])
var media: [String: URL] = [:]
// any file in the folder whose name (minus IMG_ and the extension) is the clip id: videos, photos, audio
for f in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] where media[ClipAnalyzer.shortID(f)] == nil {
  media[ClipAnalyzer.shortID(f)] = f
}
// masks made ahead (Remove BG's, a person effect's) in <media-dir>/cutouts/<clip>/<kind>_<from ms>_<to ms>.vamask, and face
// tracks beside them (.vaface), as the app hands them over (CutoutFiles.media)
for c in (try? FileManager.default.contentsOfDirectory(at: dir.appendingPathComponent("cutouts"), includingPropertiesForKeys: nil)) ?? [] {
  for f in (try? FileManager.default.contentsOfDirectory(at: c, includingPropertiesForKeys: nil)) ?? [] where ["vamask", PersonFaces.fileExtension].contains(f.pathExtension) {
    let name = f.deletingPathExtension().lastPathComponent
    guard let kind = name.split(separator: "_").first else { continue }
    media[Cutout.mediaKey(clip: c.lastPathComponent, kind: String(kind), name: name)] = f
  }
}
if args.contains("--listen") {           // splice the edit's audio, re-transcribe it, mark the cuts
  let l = try await Listen.edit(doc, media: media)
  var out = "", j = 0
  for w in l.transcript.words { while j < l.joins.count && l.joins[j] <= w.a { out += " ‖"; j += 1 }; out += " " + w.w }
  print("heard:" + out); print("joins:", l.joins)
  exit(0)
}
let r = Renderer(doc, media: media)
if let audioOut {                        // the mix only, as the export would have it (levelled, limited)
  let s = try await r.voiceSamples()
  try AudioDecoder.writeWAV(MonoAudio(sampleRate: 48_000, samples: s), to: URL(fileURLWithPath: audioOut))
  print("wrote \(String(format: "%.2f", Double(s.count) / 48_000)) s of audio to \(audioOut)")
  exit(0)
}
// graphics captured elsewhere: one PNG per frame, NNNN.png at the edit's frame rate.
// --overlay: the page in front; --behind: the graphics that go behind the person during cutouts
func pngs(_ dir: String?) -> ((Double) async throws -> CIImage?)? {
  guard let dir else { return nil }
  let fps = Double(doc.format.fps)
  return { t in
    let f = URL(fileURLWithPath: dir).appendingPathComponent(String(format: "%04d.png", Int((t * fps).rounded())))
    return FileManager.default.fileExists(atPath: f.path) ? CIImage(contentsOf: f) : nil
  }
}
r.overlay = pngs(overlayDir); r.overlayBehind = pngs(behindDir)
// --graphic-clips: a custom-HTML graphic clip's page photographed elsewhere at its own clock (srcIn + the time since it
// began, to the millisecond), handed over as GraphicClipsHost hands over the web view's picture (an sRGB surface)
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
  // a failure is said as the app writes it to renders/render-error.json (RenderFailure): on stderr, and in
  // --error-file <path> when given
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
