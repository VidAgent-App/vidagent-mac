// EditSafety: an edit that comes from outside this device is held to what a video can be before the app's typed readers
// see it. An edit isn't always this app's own: an AI or another tool may have written it. A number no video holds (1e19 for a
// time, a size, a count) traps where it's rounded to a whole one, a time of a billion seconds plans a billion chunks,
// and a list of a hundred thousand items is laid out row by row: the editor went down opening such an edit. This is
// the device's own guard, for whatever reaches it.
//
// It works on the edit's JSON, since the typed readers are many (EditDocument and every part the timeline decodes on its
// own): `cleaned` is what they decode. An edit that's already fine, which is every real one, is only looked through (a
// pass over its bytes for a number long enough to matter) and comes back as it was.
import Foundation

public enum EditSafety {
  /// The largest number an edit holds: one past it is held to it. (TimelineCut.largest: nothing in an edit is near it.)
  public static let largest = TimelineCut.largest
  /// The longest a time is, in seconds: one past it is held to it (TimelineCut.longest, 100 hours).
  public static let longest = TimelineCut.longest
  /// The most items a list holds (a clip's reframe points are the longest real one): the rest are left out.
  public static let mostInAList = 20_000
  /// The most items a lane holds: the rest are left out. Far past any video's (a two-hour film's subtitles are two
  /// thousand texts), and few enough that a lane of them all at one moment is still laid out in a blink: the heavy
  /// lanes, whose items each carry a clip's worth of settings, hold fewer.
  public static func most(on lane: String) -> Int { mostOn[lane] ?? TimelineCut.mostOnALane }
  static let mostOn: [String: Int] = ["clipOverlays": 500, "overlays": 2000, "tracks": 1000, "sounds": 2000, "creatorEffects": 200,
                                      "filterBlocks": 200, "graphicClips": 200, "broll": 1000, "freezes": 500, "frames": 500]

  /// The fields that hold a time in seconds, wherever they are in the edit.
  static let timeKeys: Set<String> = ["in", "out", "from", "to", "at", "t", "start", "end", "dur", "duration", "srcIn", "length", "delay"]
  /// The edit's lanes (its top-level lists, and the audio's).
  static let lanes: Set<String> = ["pieces", "clipOverlays", "texts", "overlays", "creatorEffects", "filterBlocks", "graphicClips", "transitions",
                                   "tracks", "sounds", "broll", "blocks", "freezes", "frames", "moves", "effects", "cutouts"]

  /// The edit's JSON, held to what a video can be: as it was when nothing in it is past a limit.
  public static func cleaned(_ data: Data) -> Data {
    guard mayNeedCleaning(data), let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return data }
    var changed = false
    let held = hold(object, key: nil, depth: 0, changed: &changed)
    guard changed, JSONSerialization.isValidJSONObject(held), let out = try? JSONSerialization.data(withJSONObject: held) else { return data }
    return out
  }

  /// An edit as the timeline reads it (its JSON as a dictionary), held the same way.
  public static func cleaned(_ edit: [String: Any]) -> [String: Any] {
    var changed = false
    let held = hold(edit, key: nil, depth: 0, changed: &changed)
    return changed ? (held as? [String: Any]) ?? edit : edit
  }

  /// JSON for a part of an edit, nil when it can't be written (JSONSerialization raises on what isn't JSON, a number
  /// that isn't finite among them, and Swift can't catch that).
  public static func data(_ object: Any) -> Data? {
    guard JSONSerialization.isValidJSONObject(object), let d = try? JSONSerialization.data(withJSONObject: object) else { return nil }
    return cleaned(d)
  }

  /// A whole number from one an edit holds, nil for one that isn't finite or doesn't fit (`Int(_:)` traps on those).
  public static func whole(_ v: Double) -> Int? {
    let r = v.rounded()
    return r.isFinite && abs(r) <= largest ? Int(r) : nil
  }

  // MARK: looking through the bytes

  /// Whether the JSON could hold something past a limit: a number with six digits or more before its point or an
  /// exponent of five or more, or enough bytes for a long list. (A long fraction, 0.3333333333333333, is neither.)
  static func mayNeedCleaning(_ data: Data) -> Bool {
    if data.count > 150_000 { return true }
    var inString = false, escaped = false
    var whole = 0, exponent = 0, inFraction = false, inExponent = false, smallExponent = false, inNumber = false
    func large() -> Bool { whole >= 6 || (inExponent && !smallExponent && exponent >= 5) }
    for b in data {
      if inString {
        if escaped { escaped = false } else if b == 0x5C { escaped = true } else if b == 0x22 { inString = false }
        continue
      }
      switch b {
      case 0x30...0x39:
        inNumber = true
        if inExponent { exponent = min(1000, exponent * 10 + Int(b - 0x30)) } else if !inFraction { whole += 1 }
      case 0x2E where inNumber: inFraction = true
      case 0x65 where inNumber, 0x45 where inNumber: inExponent = true
      case 0x2D where inExponent && exponent == 0: smallExponent = true      // 1e-9: a small number
      case 0x2B where inExponent && exponent == 0: break
      default:
        if inNumber && large() { return true }
        whole = 0; exponent = 0; inFraction = false; inExponent = false; smallExponent = false; inNumber = false
        if b == 0x22 { inString = true }
      }
    }
    return inNumber && large()
  }

  // MARK: holding it

  private static func hold(_ value: Any, key: String?, depth: Int, changed: inout Bool) -> Any {
    if let n = value as? NSNumber {
      guard CFGetTypeID(n) != CFBooleanGetTypeID() else { return value }
      let d = n.doubleValue
      let most = key.map(timeKeys.contains) == true ? longest : largest
      guard d.isFinite else { changed = true; return 0 }
      guard abs(d) > most else { return value }
      changed = true
      return d < 0 ? -most : most
    }
    if depth > 64 { changed = true; return NSNull() }
    if let list = value as? [Any] {
      let most = key.map { lanes.contains($0) ? Self.most(on: $0) : mostInAList } ?? mostInAList
      let kept = list.count > most ? Array(list.prefix(most)) : list
      if kept.count != list.count { changed = true }
      var out: [Any]?
      for (i, item) in kept.enumerated() {
        var one = false
        let held = hold(item, key: key, depth: depth + 1, changed: &one)
        if one {
          if out == nil { out = kept }
          out?[i] = held
          changed = true
        }
      }
      return out ?? (kept.count != list.count ? kept : value)
    }
    if let dict = value as? [String: Any] {
      var out: [String: Any]?
      for (k, item) in dict {
        var one = false
        let held = hold(item, key: k, depth: depth + 1, changed: &one)
        if one {
          if out == nil { out = dict }
          out?[k] = held
          changed = true
        }
      }
      return out ?? value
    }
    return value
  }
}

extension EditDocument {
  /// An edit read from its JSON, as every renderer and the editor's preview read it: held to what a video can be first
  /// (EditSafety), then decoded.
  public static func decode(_ data: Data) throws -> EditDocument {
    try JSONDecoder().decode(EditDocument.self, from: EditSafety.cleaned(data))
  }
}
