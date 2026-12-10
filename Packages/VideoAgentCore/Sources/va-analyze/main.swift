// va-analyze: runs the app's import analysis from the command line.
//   va-analyze <out-dir> <clip.MOV>... [--no-proxy] [--no-transcript] [--no-faces] [--no-labels]
//   va-analyze --wav <out.wav> <clip.MOV>     decoded 16 kHz mono audio, exactly as the analysis hears it
//   va-analyze --beats <music file> [from to]  the beat grid find_beats returns (JSON)
// Writes <out-dir>/analysis.json (plus thumbs/ and proxies/) and prints per-stage timings.
import Foundation
import VideoAgentCore
import AVFoundation

var args = Array(CommandLine.arguments.dropFirst())
if args.first == "--wav", args.count == 3 {
  let audio = try await AudioDecoder.decodeMono(AVURLAsset(url: URL(fileURLWithPath: args[2])))
  try AudioDecoder.writeWAV(audio, to: URL(fileURLWithPath: args[1]))
  exit(0)
}
if args.first == "--beats", args.count == 2 || args.count == 4 {
  let audio = try await AudioDecoder.decodeMono(AVURLAsset(url: URL(fileURLWithPath: args[1])), sampleRate: 22_050)
  let t0 = Date()
  let range = args.count == 4 ? (Double(args[2]) ?? 0, Double(args[3])) : (0, nil)
  let near = ProcessInfo.processInfo.environment["VA_TEMPO"].flatMap(Double.init) ?? 120   // (velocity effects: 150)
  guard let grid = Beats.analyze(audio.samples, sampleRate: audio.sampleRate, from: range.0, to: range.1, tempoNear: near, tempos: near == 120 ? 60...200 : 110...200) else { print("too short to find beats"); exit(1) }
  let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
  print(String(decoding: try e.encode(grid), as: UTF8.self))
  FileHandle.standardError.write(String(format: "%.2f s\n", Date().timeIntervalSince(t0)).data(using: .utf8)!)
  exit(0)
}
// va-analyze --velocity <music file> <kind> <clip seconds> [start]   a piece's velocity effect and its curve (JSON), the
// beats found as the timeline editor finds them
if args.first == "--velocity", args.count >= 4, let seconds = Double(args[3]) {
  let audio = try await AudioDecoder.decodeMono(AVURLAsset(url: URL(fileURLWithPath: args[1])), sampleRate: 22_050)
  let start = args.count > 4 ? Double(args[4]) ?? 0 : 0
  guard let grid = Beats.analyze(audio.samples, sampleRate: audio.sampleRate, tempoNear: 150, tempos: 110...200) else { print("no beats"); exit(1) }
  let beats = Velocity.pick(grid.beats, downbeat: grid.firstDownbeat, musicStarts: grid.musicStarts, start: start, length: seconds)
  let v = VelocityEffect(kind: args[2], beats: beats, source: "music")
  struct Out: Encodable { let velocity: VelocityEffect; let curve: SpeedCurve?; let bpm: Double; let musicStarts: Double }
  print(String(decoding: try JSONEncoder().encode(Out(velocity: v, curve: Velocity.curve(beats: beats), bpm: grid.bpm, musicStarts: grid.musicStarts)), as: UTF8.self))
  exit(0)
}
var opts = AnalysisOptions()
for flag in ["--no-proxy", "--no-transcript", "--no-faces", "--no-labels"] where args.contains(flag) {
  args.removeAll { $0 == flag }
  switch flag {
  case "--no-proxy": opts.proxy = false
  case "--no-transcript": opts.transcript = false
  case "--no-faces": opts.faces = false
  default: opts.labels = false
  }
}
guard args.count >= 2 else {
  FileHandle.standardError.write("usage: va-analyze <out-dir> <clip>... [--no-proxy] [--no-transcript] [--no-faces] [--no-labels]\n".data(using: .utf8)!)
  exit(2)
}
let out = URL(fileURLWithPath: args[0])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
let jsonURL = out.appendingPathComponent("analysis.json")
var project = (try? JSONDecoder.va.decode(ProjectAnalysis.self, from: Data(contentsOf: jsonURL))) ?? ProjectAnalysis()

for path in args.dropFirst() {
  let url = URL(fileURLWithPath: path)
  let t0 = Date()
  do {
    let clip = try await ClipAnalyzer.analyze(url, into: out, options: opts)
    project.clips.removeAll { $0.id == clip.id }
    project.clips.append(clip)
    project.clips.sort { $0.id < $1.id }
    try JSONEncoder.va.encode(project).write(to: jsonURL)
    let o = clip.orientation.map { $0.suspect ? " ORIENTATION? +\($0.suggestedExtraRotation)°" : "" } ?? ""
    let st = clip.timings.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
    print(String(format: "%@ %.1fs clip in %.1fs: %d chunks, %d words, %d label frames%@ [%@]", clip.id, clip.duration,
                 Date().timeIntervalSince(t0), clip.pauses?.chunks.count ?? 0, clip.transcript?.words.count ?? 0, clip.labels.count, o, st))
  } catch {
    print("\(url.lastPathComponent) FAILED: \(error)")
  }
}

extension JSONEncoder {
  static var va: JSONEncoder { let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]; e.dateEncodingStrategy = .iso8601; return e }
}
extension JSONDecoder {
  static var va: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }
}
