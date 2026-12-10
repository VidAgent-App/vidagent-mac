// va-timeline: opens an edit with the app's own timeline model and exporter plan, with no media (TimelineProbe), and
// prints what the timeline holds as JSON. A trap in here is the crash a person would get opening that edit in the editor.
//   va-timeline <edit.json> [--media <media.json>] [--ops n] [--seed n] [--write <out.json>]
//   va-timeline --batch [--media <media.json>] [--ops n] [--seed n]     edit paths on stdin, one a line (or a path, a
//       tab and that edit's own media.json); for each, BEGIN\t<path> before it's opened (so a trap names its edit: the
//       last BEGIN without an END), then END\t<path>\t<json>
// media.json: {"photos": ["<clip id>", …], "sourceLength": {"<clip id>": seconds, …}}: which clips are photos and how
// long each video is. --ops: after opening, make n of a person's edits, from --seed; --write saves the edit as the
// editor would after them.
import Foundation
import VideoAgentCore

var args = Array(CommandLine.arguments.dropFirst())
func opt(_ name: String) -> String? {
  guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
  defer { args.removeSubrange(i...(i + 1)) }
  return args[i + 1]
}
func flag(_ name: String) -> Bool {
  guard let i = args.firstIndex(of: name) else { return false }
  args.remove(at: i)
  return true
}
let ops = opt("--ops").flatMap(Int.init) ?? 0
let writeTo = opt("--write")
let seed = opt("--seed").flatMap(UInt64.init) ?? 1
struct Media { var photos = Set<String>(); var sourceLength: [String: Double] = [:] }
var mediaRead: [String: Media] = [:]
/// A media file's photos and lengths (read once); nil when it can't be read.
func media(_ path: String) -> Media? {
  if let m = mediaRead[path] { return m }
  guard let d = try? Data(contentsOf: URL(fileURLWithPath: path)), let m = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return nil }
  var out = Media(photos: Set((m["photos"] as? [String]) ?? []))
  for (k, v) in (m["sourceLength"] as? [String: Any]) ?? [:] { if let n = (v as? NSNumber)?.doubleValue { out.sourceLength[k] = n } }
  mediaRead[path] = out
  return out
}
var shared = Media()
if let path = opt("--media") {
  guard let m = media(path) else { FileHandle.standardError.write(Data("va-timeline: can't read media \(path)\n".utf8)); exit(2) }
  shared = m
}

func line(_ s: String) {
  FileHandle.standardOutput.write(Data((s + "\n").utf8))
}
func result(_ path: String, _ m: Media) -> String {
  guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return #"{"read":false}"# }
  var r = TimelineProbe.run(edit: data, photos: m.photos, sourceLength: m.sourceLength, ops: ops, seed: seed, keep: writeTo != nil)
  if let writeTo, let saved = r["saved"] as? String {
    try? Data(saved.utf8).write(to: URL(fileURLWithPath: writeTo))
    r["saved"] = writeTo
  }
  guard JSONSerialization.isValidJSONObject(r), let out = try? JSONSerialization.data(withJSONObject: r, options: [.sortedKeys]) else { return #"{"report":false}"# }
  return String(decoding: out, as: UTF8.self)
}

if flag("--batch") {
  // a line is an edit's path, or its path, a tab and its own media file
  while let entry = readLine(strippingNewline: true) {
    guard !entry.isEmpty else { continue }
    let parts = entry.split(separator: "\t", maxSplits: 1).map(String.init)
    let path = parts[0]
    line("BEGIN\t\(path)")
    line("END\t\(path)\t\(result(path, parts.count > 1 ? (media(parts[1]) ?? shared) : shared))")
  }
  exit(0)
}
guard let path = args.first else {
  print("usage: va-timeline <edit.json> [--media <media.json>] [--ops n] [--seed n] | va-timeline --batch … (paths on stdin)")
  exit(2)
}
line(result(path, shared))
