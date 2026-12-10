// A video template: a finished edit with numbered empty slots. Its cuts, texts, stickers, effects, filters, transitions,
// keyframes, speed curves, music and sound effects stay in place; the footage the person shot is taken out, and each
// stretch of it becomes a slot to fill with a clip or a photo of their own.
//
//   VideoTemplate what a template's `template.json` holds: its title, length, shape, slots and the media it carries. Its
//   edit is beside it (`edit.json`): the edit it was saved from with every piece of footage naming a slot ("slot:1") in
//   place of a clip. VideoTemplate.make Save as template: an edit and what's known of its media in, the template and its
//   edit out. VideoTemplate.fill a template's edit and a clip (or photo) for each slot in, an ordinary edit out. Every
//   piece that came from a slot keeps `slot: <number>`, which nothing draws. VideoTemplate.suggest where each slot's clip
//   should start, from the analysis the device already has (VideoTemplateMoments.swift).
//
// Everything here works on the edit as JSON, as TimelineCut does, so whatever it doesn't know goes through as it came.
import Foundation
import CoreGraphics

public struct VideoTemplate: Codable, Sendable, Equatable, Identifiable {
  /// The format's version: a file written by a later one this build can't fill says so (`readable`).
  public static let formatVersion = 1
  public var version: Int
  /// Its folder's name: "t" and a UUID.
  public var id: String
  public var title: String
  public var created: Date
  public var updated: Date
  /// Seconds it runs.
  public var duration: Double
  /// Its shape and frame rate (the edit's `format`).
  public var width: Int
  public var height: Int
  public var fps: Int
  /// The slots, in the order they first show.
  public var slots: [Slot]
  /// What it carries besides the slots (music, pictures, a sticker's own picture…): copies in its `media` folder, each
  /// under the name that gives it the id its edit names it by.
  public var media: [Media]
  /// The fonts its texts name (the app copies the person's own font files beside it).
  public var fonts: [String]
  /// What saving left out, in the person's words ("Captions of what was said").
  public var dropped: [String]
  /// Files in its folder, nil for none.
  public var cover: String?
  public var preview: String?
  /// The video it was saved from (a note: that video can be deleted without harm).
  public var source: Source?
  /// The caption style the new video starts with, nil for captions off.
  public var captions: Captions?

  public struct Slot: Codable, Sendable, Equatable, Identifiable, Hashable {
    public enum Kind: String, Codable, Sendable { case video, photo }
    /// 1, 2, 3… in the order they first show.
    public var number: Int
    public var id: Int { number }
    /// Seconds it's on screen: what its tile shows.
    public var seconds: Double
    /// The footage a video needs to fill it, in seconds (its seconds on screen at the speed it plays): a shorter video
    /// can't. A photo fills any slot.
    public var footage: Double
    /// What it was in the video the template was saved from. Either kind fills it.
    public var kind: Kind
    /// When it first shows (seconds from the start).
    public var at: Double
    /// How many pieces of the edit it fills (a clip split in two for an effect is one slot, two pieces).
    public var pieces: Int
    /// The upright size of the picture it was made from, 0 when it wasn't known: what its crop is refitted from.
    public var frameWidth: Int
    public var frameHeight: Int
    /// Whether its own sound is heard in the template (not muted).
    public var audible: Bool
    /// Optional bundled clip path for a template slot (`originals/slot-<n>.mp4`), nil when absent.
    public var original: String?

    public init(number: Int, seconds: Double, footage: Double, kind: Kind, at: Double, pieces: Int = 1, frameWidth: Int = 0, frameHeight: Int = 0, audible: Bool = false, original: String? = nil) {
      self.number = number; self.seconds = seconds; self.footage = footage; self.kind = kind; self.at = at; self.pieces = pieces
      self.frameWidth = frameWidth; self.frameHeight = frameHeight; self.audible = audible; self.original = original
    }
    public init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      number = try c.decode(Int.self, forKey: .number)
      seconds = try c.decode(Double.self, forKey: .seconds)
      footage = (try? c.decodeIfPresent(Double.self, forKey: .footage)) ?? seconds
      kind = (try? c.decodeIfPresent(Kind.self, forKey: .kind)) ?? .video
      at = (try? c.decodeIfPresent(Double.self, forKey: .at)) ?? 0
      pieces = (try? c.decodeIfPresent(Int.self, forKey: .pieces)) ?? 1
      frameWidth = (try? c.decodeIfPresent(Int.self, forKey: .frameWidth)) ?? 0
      frameHeight = (try? c.decodeIfPresent(Int.self, forKey: .frameHeight)) ?? 0
      audible = (try? c.decodeIfPresent(Bool.self, forKey: .audible)) ?? false
      original = (try? c.decodeIfPresent(String.self, forKey: .original)) ?? nil
    }
    /// The picture it was made from, nil when its size wasn't known.
    public var frame: CGSize? { frameWidth > 0 && frameHeight > 0 ? CGSize(width: frameWidth, height: frameHeight) : nil }
    /// Whether a video this long can fill it. A photo always can.
    public func fits(videoSeconds: Double) -> Bool { videoSeconds >= footage - VideoTemplate.slack }
    /// The latest a video this long can start in it.
    public func latestStart(videoSeconds: Double) -> Double { max(0, videoSeconds - footage) }
  }

  public struct Media: Codable, Sendable, Equatable, Hashable {
    /// The id the edit names it by.
    public var id: String
    /// Its file in the template's folder ("media/music-1.m4a").
    public var file: String
    public var kind: MediaKind
    /// Its credit line, where it came with one.
    public var credit: String?
    public init(id: String, file: String, kind: MediaKind, credit: String? = nil) { self.id = id; self.file = file; self.kind = kind; self.credit = credit }
  }

  public struct Source: Codable, Sendable, Equatable {
    public var project: String
    public var title: String
    public init(project: String, title: String) { self.project = project; self.title = title }
  }

  /// Word captions on the new video: the style, and the look the person gave it (the app's CaptionLook, as JSON).
  public struct Captions: Codable, Sendable, Equatable {
    public var style: String
    public var look: JSONValue?
    public init(style: String, look: JSONValue? = nil) { self.style = style; self.look = look }
  }

  public init(id: String = VideoTemplate.newID(), title: String, created: Date = Date(), duration: Double, width: Int, height: Int, fps: Int = 30,
              slots: [Slot], media: [Media] = [], fonts: [String] = [], dropped: [String] = [], cover: String? = nil, preview: String? = nil,
              source: Source? = nil, captions: Captions? = nil) {
    version = Self.formatVersion
    self.id = id; self.title = title; self.created = created; updated = created; self.duration = duration
    self.width = width; self.height = height; self.fps = fps; self.slots = slots; self.media = media; self.fonts = fonts
    self.dropped = dropped; self.cover = cover; self.preview = preview; self.source = source; self.captions = captions
  }

  /// (Lenient: a field a later build adds or an earlier one lacks never stops the list reading the rest.)
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    // (a version that's there but not a number is a later format's: not readable, never taken as 1)
    if c.contains(.version), (try? c.decodeNil(forKey: .version)) == false { version = (try? c.decode(Int.self, forKey: .version)) ?? Int.max }
    else { version = 1 }
    id = try c.decode(String.self, forKey: .id)
    title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? "Template"
    created = (try? c.decodeIfPresent(Date.self, forKey: .created)) ?? Date(timeIntervalSince1970: 0)
    updated = (try? c.decodeIfPresent(Date.self, forKey: .updated)) ?? created
    duration = (try? c.decodeIfPresent(Double.self, forKey: .duration)) ?? 0
    width = (try? c.decodeIfPresent(Int.self, forKey: .width)) ?? 1080
    height = (try? c.decodeIfPresent(Int.self, forKey: .height)) ?? 1920
    fps = (try? c.decodeIfPresent(Int.self, forKey: .fps)) ?? 30
    slots = try c.decodeIfPresent([Slot].self, forKey: .slots) ?? []
    media = (try? c.decodeIfPresent([Media].self, forKey: .media)) ?? []
    fonts = (try? c.decodeIfPresent([String].self, forKey: .fonts)) ?? []
    dropped = (try? c.decodeIfPresent([String].self, forKey: .dropped)) ?? []
    cover = try? c.decodeIfPresent(String.self, forKey: .cover)
    preview = try? c.decodeIfPresent(String.self, forKey: .preview)
    source = try? c.decodeIfPresent(Source.self, forKey: .source)
    captions = try? c.decodeIfPresent(Captions.self, forKey: .captions)
  }

  /// Whether this build can fill it (a later format: update the app).
  public var readable: Bool { version <= Self.formatVersion }
  /// Its width over its height.
  public var aspect: Double { Double(width) / Double(max(1, height)) }
  /// "t" and a UUID: unique on every device, so two templates never share a folder.
  public static func newID() -> String { "t" + UUID().uuidString.lowercased() }
  /// Whether `id` is one this format makes: what a folder's name must be before anything reads or removes it.
  public static func isID(_ id: String) -> Bool {
    id.count == 37 && id.hasPrefix("t") && UUID(uuidString: String(id.dropFirst())) != nil && id == id.lowercased()
  }

  // MARK: slots in an edit

  /// The clip a slot's pieces name in a template's edit, in place of a clip: "slot:3".
  public static func slotClip(_ number: Int) -> String { "\(slotPrefix)\(number)" }
  public static let slotPrefix = "slot:"
  /// The slot a template's piece names, nil for a clip.
  public static func slotNumber(ofClip clip: String?) -> Int? {
    guard let clip, clip.hasPrefix(slotPrefix), let n = Int(clip.dropFirst(slotPrefix.count)), n > 0 else { return nil }
    return n
  }
  /// A piece's `slot` (an edit's tag: which slot it came from), nil for none or one that isn't a whole number above 0.
  public static func slotTag(_ value: Any?) -> Int? {
    guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
    let d = n.doubleValue
    return d.isFinite && d >= 1 && d == d.rounded() && d < 100_000 ? Int(d) : nil
  }
  /// Seconds a video may fall short of a slot and still fill it (a file's length is rarely exact to the frame).
  public static let slack = 0.05

  // MARK: errors

  public enum Failure: Error, Equatable, LocalizedError {
    /// The edit has nothing a clip could go in.
    case noSlots
    /// A slot has no clip picked.
    case missing(slot: Int)
    /// The video picked is shorter than the slot (`needs`, `has` in seconds).
    case tooShort(slot: Int, needs: Double, has: Double)
    /// The template's edit can't be read.
    case unreadable
    /// Two clips were given for the same slot.
    case slotTaken(slot: Int)
    /// A slot the template doesn't have (`last`: its last slot's number).
    case noSuchSlot(slot: Int, last: Int)
    /// More clips without a slot than slots left for them (`given` such clips, `free` slots).
    case tooManyClips(given: Int, free: Int)

    public var errorDescription: String? {
      switch self {
      case .noSlots: "This video has no clips to swap out, so there's nothing to make a template of."
      case .missing(let slot): "Pick a clip for slot \(slot)."
      case .tooShort(let slot, let needs, let has):
        String(format: "That video is %.1f s long and slot %d needs %.1f s. Pick a longer one, or a photo.", has, slot, needs)
      case .unreadable: "This template can't be read."
      case .slotTaken(let slot): "Two clips were given for slot \(slot). Give each slot one clip."
      case .noSuchSlot(let slot, let last): "This template has no slot \(slot): its slots are 1 to \(last)."
      case .tooManyClips(let given, let free):
        "\(given) clips were given without a slot, and this template has \(free == 0 ? "no slots" : free == 1 ? "1 slot" : "\(free) slots") left for them. Give fewer clips, or say which slot each fills."
      }
    }
  }
}

// MARK: - Save as template

extension VideoTemplate {
  /// What's known of a piece of the video's media when its template is made.
  public struct SourceMedia: Sendable, Equatable {
    public var id: String
    public var kind: MediaKind
    /// Seconds (0 for a photo, or when it isn't known).
    public var duration: Double
    /// Its upright picture size, 0 when it isn't known.
    public var width: Int
    public var height: Int
    public var credit: String?
    public init(id: String, kind: MediaKind, duration: Double = 0, width: Int = 0, height: Int = 0, credit: String? = nil) {
      self.id = id; self.kind = kind; self.duration = duration; self.width = width; self.height = height; self.credit = credit
    }
  }

  /// A template as `make` leaves it: what goes in `template.json`, the edit beside it, and the media to copy in.
  public struct Draft {
    public var template: VideoTemplate
    public var edit: [String: Any]
    /// The ids of the media the template carries (each is in `template.media` once its file is known).
    public var carried: [String]
    /// Source ranges for each slot's original footage, keyed by slot number.
    public var originals: [Int: Original] = [:]
  }

  public struct Original: Sendable, Equatable {
    public var clip: String
    public var photo: Bool
    public var start: Double
    public var length: Double
    public init(clip: String, photo: Bool, start: Double, length: Double) {
      self.clip = clip; self.photo = photo; self.start = start; self.length = length
    }
  }

  /// The media `make` would keep in the template rather than turn into slots when nobody says (`keep` nil): an overlay
  /// that's a layer of the look rather than footage (one blended into the picture under it, as light leaks and film
  /// burns are, or with a colour keyed out of it), so long as the main track doesn't play it too.
  public static func suggestedKeep(in edit: [String: Any]) -> Set<String> {
    let main = Set(((edit["pieces"] as? [[String: Any]]) ?? []).compactMap { $0["clip"] as? String })
    var keep = Set<String>()
    for o in (edit["clipOverlays"] as? [[String: Any]]) ?? [] {
      guard let clip = o["clip"] as? String, !main.contains(clip) else { continue }
      let blended = (o["blend"] as? String).map { !$0.isEmpty } ?? false
      if blended || o["chroma"] is [String: Any] { keep.insert(clip) }
    }
    return keep
  }

  /// Save as template: `edit` with its footage taken out. Every main-track clip, overlay clip and cutaway that shows a
  /// video or photo becomes a slot, numbered in the order they first show; pieces that carry on the same footage (a clip
  /// split in two, an overlay in step with the clip under it) share one. `keep`: the media to carry in the template
  /// instead (nil: `suggestedKeep`). `media`: what's known of the video's media (a clip it doesn't list is footage of
  /// unknown size). The edit handed in is never changed.
  public static func make(from edit: [String: Any], media: [SourceMedia], title: String, keep: Set<String>? = nil,
                          id: String = VideoTemplate.newID(), now: Date = Date()) throws -> Draft {
    let known = Dictionary(media.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    let photos = Set(media.filter { $0.kind == .photo }.map(\.id))
    let lengths = Dictionary(media.filter { $0.kind == .video && $0.duration > 0 }.map { ($0.id, $0.duration) }, uniquingKeysWith: { a, _ in a })
    let kept = keep ?? suggestedKeep(in: edit)
    let cut = TimelineCut(edit: edit, photos: photos, sourceLength: lengths)
    var notes: [String] = []
    func note(_ s: String) { if !notes.contains(s) { notes.append(s) } }

    // every stretch of footage the edit shows: a use
    var uses: [Use] = []
    let starts = cut.starts
    let muted = ((edit["audio"] as? [String: Any])?["muteClips"] as? Bool) == true
    func footage(_ clip: String) -> Bool {
      guard !kept.contains(clip), !clip.hasPrefix(TimelineCut.gapClipPrefix), SoundLibrary.name(clip: clip) == nil else { return false }
      return known[clip].map { $0.kind != .audio } ?? true
    }
    for (k, p) in cut.pieces.enumerated() {
      guard let i = p.origin, footage(p.clip) else { continue }
      uses.append(Use(lane: .main, index: i, clip: p.clip, a: p.a, b: p.b, from: starts[k], to: starts[k] + p.length, photo: p.photo,
                      reversed: p.reversed, audible: !p.photo && !muted && (p.gainDb ?? 0) > TimelineCut.muted, source: { t in p.source(at: t - starts[k]) }))
    }
    for o in cut.clipOverlays {
      guard let j = o.origin, footage(o.clip) else { continue }
      uses.append(Use(lane: .overlay, index: j, clip: o.clip, a: o.a, b: o.b, from: o.from, to: o.to, photo: o.photo, reversed: o.reversed,
                      audible: !o.photo && (o.gainDb ?? 0) > TimelineCut.muted, source: { t in o.source(at: t) }))
    }
    let cutaways = (edit["broll"] as? [[String: Any]]) ?? []
    for (k, b) in cutaways.enumerated() {
      guard let clip = b["clip"] as? String, footage(clip), let from = TimelineCut.num(b["from"]), let to = TimelineCut.num(b["to"]), to > from else { continue }
      let still = photos.contains(clip), a = still ? 0 : max(0, TimelineCut.num(b["srcIn"]) ?? 0)
      uses.append(Use(lane: .cutaway, index: k, clip: clip, a: a, b: a + (to - from), from: from, to: to, photo: still, reversed: false, audible: false,
                      source: { t in a + (t - from) }))
    }
    guard !uses.isEmpty else { throw Failure.noSlots }

    // uses that carry on the same footage share a slot
    var group = Array(uses.indices)
    func root(_ i: Int) -> Int { var i = i; while group[i] != i { i = group[i] }; return i }
    for i in uses.indices {
      for j in uses.indices where j > i && uses[i].clip == uses[j].clip && root(i) != root(j) && uses[i].joins(uses[j]) { group[root(j)] = root(i) }
    }
    var bySlot: [Int: [Int]] = [:]
    for i in uses.indices { bySlot[root(i), default: []].append(i) }
    let ordered = bySlot.values.sorted { x, y in
      let a = x.map { uses[$0] }.min(by: Use.earlier)!, b = y.map { uses[$0] }.min(by: Use.earlier)!
      return Use.earlier(a, b)
    }
    var slots: [Slot] = [], numberOf: [Int: Int] = [:], base: [Int: Double] = [:], originals: [Int: Original] = [:]
    for (n, members) in ordered.enumerated() {
      let us = members.map { uses[$0] }, number = n + 1
      let first = us.min(by: Use.earlier)!
      let f0 = us.map(\.a).min()!, f1 = us.map(\.b).max()!
      let from = us.map(\.from).min()!, to = us.map(\.to).max()!
      let size = known[first.clip]
      slots.append(Slot(number: number, seconds: TimelineCut.round(to - from), footage: TimelineCut.round(f1 - f0), kind: first.photo ? .photo : .video,
                        at: TimelineCut.round(from), pieces: us.count, frameWidth: size?.width ?? 0, frameHeight: size?.height ?? 0,
                        audible: us.contains(where: \.audible)))
      originals[number] = Original(clip: first.clip, photo: first.photo, start: first.photo ? 0 : TimelineCut.micro(f0),
                                   length: TimelineCut.round(first.photo ? to - from : f1 - f0))
      for m in members { numberOf[m] = number; base[m] = f0 }
    }

    // the edit with each use naming its slot, its footage counted from the slot's start, and what was the old footage's gone
    var out = edit.filter { !$0.key.hasPrefix("_") }
    var slotsOfClip: [String: [Int]] = [:]
    for (i, u) in uses.enumerated() { slotsOfClip[u.clip, default: []].append(numberOf[i]!) }
    func rewritten(_ list: [[String: Any]], lane: Use.Lane) -> [[String: Any]] {
      // (a slot tag from the template this video was filled from, on something kept rather than made a slot, goes)
      var list = list.map { d -> [String: Any] in var d = d; d["slot"] = nil; return d }
      for (i, u) in uses.enumerated() where u.lane == lane && list.indices.contains(u.index) {
        var d = list[u.index]
        let f0 = base[i]!, was = TimelineCut.num(d[lane == .cutaway ? "srcIn" : "in"]) ?? 0
        d["clip"] = slotClip(numberOf[i]!); d["slot"] = numberOf[i]!
        if lane == .cutaway {
          d["srcIn"] = TimelineCut.micro(u.a - f0)
        } else {
          // (a photo on the overlay lane shows from 0 whatever its `in` says, and its keyframes count from that `in`)
          let shift = u.photo && lane == .overlay ? was : f0
          d["in"] = TimelineCut.micro(u.a - f0); d["out"] = TimelineCut.micro(u.b - f0)
          if let ks = d["keyframes"] as? [[String: Any]] {
            d["keyframes"] = ks.map { k in var k = k; if let t = TimelineCut.num(k["t"]) { k["t"] = TimelineCut.micro(t - shift) }; k["chroma"] = nil; return k }
          }
          Self.clean(&d, note: note)
        }
        list[u.index] = d
      }
      return list
    }
    // (pieces the editor can't read aren't drawn either: they go, so nothing in the template names a clip it doesn't have)
    let readable = Set(cut.pieces.compactMap(\.origin))
    if let pieces = edit["pieces"] as? [[String: Any]] {
      out["pieces"] = rewritten(pieces, lane: .main).enumerated().filter { readable.contains($0.offset) }.map(\.element)
    }
    if let overlays = edit["clipOverlays"] as? [[String: Any]] { out["clipOverlays"] = rewritten(overlays, lane: .overlay) }
    if !cutaways.isEmpty { out["broll"] = rewritten(cutaways, lane: .cutaway) }

    // what belonged to the old footage, by section
    out["clips"] = nil; out["cover"] = nil
    if let b = out["clipBackgrounds"] as? [String: Any], !b.isEmpty { note("Backgrounds removed from a whole clip") }
    out["clipBackgrounds"] = nil
    if let f = out["freezes"] as? [Any], !f.isEmpty { note("Freeze frames with marks on them") }
    out["freezes"] = nil
    let gone = Set(uses.map(\.clip))                    // the footage: nothing left may name it
    let hadCaptions = Self.dropCaptions(&out)
    if hadCaptions { note("Captions of what was said (the new clips get their own)") }
    var audio = (out["audio"] as? [String: Any]) ?? [:]
    var keptSounds = Set<String>()
    if let tracks = audio["tracks"] as? [[String: Any]] {
      let left = tracks.filter { t in
        guard let clip = t["clip"] as? String else { return false }
        let from = (t["voiceOf"] as? String) ?? clip
        if gone.contains(clip) || gone.contains(from) || (known[clip]?.kind == .video && !kept.contains(clip)) { note("Sound taken from your clips"); return false }
        if clip.hasPrefix("voice-") || from.hasPrefix("voice-") { note("Voice-over recordings"); return false }
        return true
      }
      keptSounds = Set(left.compactMap { $0["clip"] as? String })
      audio["tracks"] = left.isEmpty ? nil : left
    }
    audio["quiet"] = nil
    // the sound's cleaning is the footage's: it follows each slot to whatever fills it
    if let enhance = audio["voiceEnhance"] as? [String: Any] {
      var next: [String: Any] = [:]
      for (clip, v) in enhance {
        if let ns = slotsOfClip[clip] { for n in ns { next[slotClip(n)] = v } } else if keptSounds.contains(clip) || kept.contains(clip) { next[clip] = v }
      }
      audio["voiceEnhance"] = next.isEmpty ? nil : next
    }
    if let removed = audio["removeVoice"] as? [Any] {
      let next = removed.compactMap { $0 as? String }.flatMap { clip in
        slotsOfClip[clip].map { $0.map(slotClip) } ?? (keptSounds.contains(clip) || kept.contains(clip) ? [clip] : [])
      }
      audio["removeVoice"] = next.isEmpty ? nil : Array(Set(next)).sorted()
    }
    out["audio"] = audio.isEmpty ? nil : audio
    // a caption made from a script goes with the voice it was made for, unless the template keeps that voice
    if let texts = out["texts"] as? [[String: Any]] {
      let left = texts.filter { t in
        guard t["caption"] as? Bool == true else { return true }
        let voice = (t["voiceover"] as? String) ?? (t["speech"] as? String)
        if let voice, keptSounds.contains(voice) { return true }
        note("Captions made from a script for your voice-over"); return false
      }
      out["texts"] = left.isEmpty ? nil : left
    }
    // anything else that showed the footage itself
    for key in ["frames", "creatorEffects"] {
      guard let list = out[key] as? [[String: Any]] else { continue }
      let left = list.filter { item in !Self.references(item).contains(where: gone.contains) }
      if left.count != list.count { note(key == "frames" ? "Frames round a clip that's gone" : "Effects made of your own pictures") }
      out[key] = left.isEmpty ? nil : left
    }

    // what the template carries: every clip, picture and sound its edit still names
    let carried = Self.references(out).filter { known[$0] != nil && !gone.contains($0) }
    let made = TimelineCut(edit: out, photos: photos.union(slots.filter { $0.kind == .photo }.map { slotClip($0.number) }), sourceLength: lengths)
    let shape = made.shape
    var template = VideoTemplate(id: id, title: title, created: now, duration: TimelineCut.round(made.videoLength), width: shape.width, height: shape.height,
                                 fps: made.fps, slots: slots, dropped: notes)
    template.fonts = Array(Set(((out["texts"] as? [[String: Any]]) ?? []).compactMap { $0["font"] as? String })).sorted()
    return Draft(template: template, edit: out, carried: Array(Set(carried)).sorted(), originals: originals)
  }

  /// A stretch of footage the edit shows.
  struct Use {
    enum Lane: Int { case main, overlay, cutaway }
    var lane: Lane
    /// Its place in the edit's list.
    var index: Int
    var clip: String
    /// The footage it plays, first second to last (a photo's: its seconds on screen).
    var a: Double, b: Double
    /// When it shows.
    var from: Double, to: Double
    var photo: Bool
    var reversed: Bool
    var audible: Bool
    /// The footage second showing at a timeline second inside it.
    var source: (Double) -> Double

    /// Whether `o` (of the same clip) carries on this one's footage: straight after it on the same lane, from the frame
    /// this one ends on; or on screen at the same time showing the same moment (an overlay in step with the clip under
    /// it, as a blurred copy behind a picture is).
    func joins(_ o: Use) -> Bool {
      let (x, y) = from <= o.from ? (self, o) : (o, self)
      if x.lane == y.lane, !x.reversed, !y.reversed, abs(y.from - x.to) < 0.02, abs(y.a - x.b) < 0.02 { return true }
      let lo = max(x.from, y.from), hi = min(x.to, y.to)
      guard hi - lo > 0.02 else { return false }
      if x.photo && y.photo { return true }
      let t = lo + min(0.01, (hi - lo) / 2)
      return abs(x.source(t) - y.source(t)) < 0.05
    }
    /// Earlier on the timeline first; at the same moment the main track, then the overlays, then the cutaways.
    static func earlier(_ a: Use, _ b: Use) -> Bool {
      abs(a.from - b.from) > 0.0005 ? a.from < b.from : a.lane.rawValue != b.lane.rawValue ? a.lane.rawValue < b.lane.rawValue : a.index < b.index
    }
  }

  /// A slot's piece without what was only true of the old footage: where its person was (Auto reframe), the strokes
  /// painted on it, its beats, what Stabilize and Remove flickers found, its loudness, the colour keyed out of it.
  static func clean(_ d: inout [String: Any], note: (String) -> Void) {
    if d["reframe"] != nil { note("Auto reframe (it followed the person in the old clip)") }
    if d["chroma"] != nil { note("Chroma key (the colour was the old clip's)") }
    for key in ["reframe", "ownCrop", "beatMarks", "normalizeDb", "channelMode", "highlights", "chroma", "frozen"] { d[key] = nil }
    if var q = d["quality"] as? [String: Any] {
      if q["stabilize"] != nil || q["deflicker"] != nil { note("Stabilize and Remove flickers (worked out for the old clip)") }
      for key in ["stabilize", "deflicker", "motion", "spin", "light"] { q[key] = nil }
      d["quality"] = q.isEmpty ? nil : q
    }
    if var g = d["grade"] as? [String: Any], g["smart"] != nil {
      g["smart"] = nil
      d["grade"] = g.isEmpty ? nil : g
    }
    if var b = d["background"] as? [String: Any] {
      if b["cutout"] as? String == "custom" {
        note("Custom removal (its strokes were painted on the old clip)")
        d["background"] = nil
      } else {
        if let s = b["strokes"] as? [Any], !s.isEmpty { note("Brush strokes on a cut-out (painted on the old clip)") }
        b["strokes"] = nil
        b["cutout"] = nil                                // (cut out on the device as it's drawn: the one saved was made for the old clip)
        d["background"] = b
      }
    }
  }

  /// The captions of what was said taken out of a template's edit: the words go, the style stays. True when there were
  /// any.
  static func dropCaptions(_ out: inout [String: Any]) -> Bool {
    var had = false
    if var c = out["captions"] as? [String: Any] {
      for key in ["overrides", "wordCorrections", "translation", "highlights"] where c[key] != nil { c[key] = nil; had = true }
      out["captions"] = c.isEmpty ? nil : c
    }
    if var m = out["motion"] as? [String: Any], let items = m["items"] as? [[String: Any]] {
      let left = items.filter { $0["type"] as? String != "caption" }
      if left.count != items.count { had = true }
      m["items"] = left
      out["motion"] = left.isEmpty ? nil : m
    }
    // (the legacy page has the captions drawn into it: gone with them, and made again from the blocks on the next save)
    if had { out["graphics"] = nil }
    return had
  }

  /// Every clip, picture and sound a part of an edit names: the values of the fields that hold a media id.
  static func references(_ value: Any) -> [String] {
    var found: [String] = []
    func walk(_ v: Any, key: String?) {
      if let d = v as? [String: Any] { for (k, x) in d { walk(x, key: k) } }
      else if let a = v as? [Any] { for x in a { walk(x, key: key) } }
      else if let s = v as? String, let key, referenceKeys.contains(key), !s.isEmpty { found.append(s) }
    }
    walk(value, key: nil)
    return found
  }
  static let referenceKeys: Set<String> = ["clip", "image", "images", "speech", "voiceover", "voiceOf", "still", "picture"]

  /// The clips an edit shows (its main track's, its overlays' and its cutaways'), each once.
  public static func clips(in edit: [String: Any]) -> [String] {
    var seen = Set<String>(), out: [String] = []
    for key in ["pieces", "clipOverlays", "broll"] {
      for item in (edit[key] as? [[String: Any]]) ?? [] { if let clip = item["clip"] as? String, seen.insert(clip).inserted { out.append(clip) } }
    }
    return out
  }

  /// An edit with some of its media under other ids (`names`: old id to new): a template's music brought into a video
  /// that already had a file of that name. Every field that names media follows, and the sound settings kept by clip.
  public static func renamed(_ edit: [String: Any], _ names: [String: String]) -> [String: Any] {
    guard !names.isEmpty else { return edit }
    func walk(_ v: Any, key: String?) -> Any {
      if let d = v as? [String: Any] { return Dictionary(uniqueKeysWithValues: d.map { ($0.key, walk($0.value, key: $0.key)) }) }
      if let a = v as? [Any] { return a.map { walk($0, key: key) } }
      if let s = v as? String, let key, referenceKeys.contains(key), let to = names[s] { return to }
      return v
    }
    var out = walk(edit, key: nil) as? [String: Any] ?? edit
    if var audio = out["audio"] as? [String: Any] {
      if let enhance = audio["voiceEnhance"] as? [String: Any] {
        audio["voiceEnhance"] = Dictionary(enhance.map { (names[$0.key] ?? $0.key, $0.value) }, uniquingKeysWith: { a, _ in a })
      }
      if let removed = audio["removeVoice"] as? [Any] { audio["removeVoice"] = removed.map { ($0 as? String).flatMap { names[$0] } ?? $0 } }
      out["audio"] = audio
    }
    return out
  }
}

// MARK: - Fill

extension VideoTemplate {
  /// What fills a slot: a clip of the new video (a video from `start`, or a photo).
  public struct Fill: Sendable, Equatable {
    public var slot: Int
    public var clip: String
    public var photo: Bool
    /// Where in a video its part starts, in seconds.
    public var start: Double
    /// A video's whole length, in seconds.
    public var duration: Double
    /// Its upright picture size, 0 when it isn't known.
    public var width: Int
    public var height: Int
    public init(slot: Int, clip: String, photo: Bool, start: Double = 0, duration: Double = 0, width: Int = 0, height: Int = 0) {
      self.slot = slot; self.clip = clip; self.photo = photo; self.start = start; self.duration = duration; self.width = width; self.height = height
    }
    var size: CGSize? { width > 0 && height > 0 ? CGSize(width: width, height: height) : nil }
  }

  /// A template filled: its edit with every slot's pieces playing what was picked for it, an ordinary edit any editor
  /// opens. One clip may fill several slots. A photo fills any slot; a video shorter than its slot can't
  /// (`Failure.tooShort`). Each piece keeps `slot`. `edit` is the template's own (`edit.json`), unchanged.
  public func fill(_ edit: [String: Any], with fills: [Fill]) throws -> [String: Any] {
    var chosen: [Int: Fill] = [:]
    for f in fills { chosen[f.slot] = f }
    for s in slots {
      guard var f = chosen[s.number] else { throw Failure.missing(slot: s.number) }
      if !f.photo {
        guard s.fits(videoSeconds: f.duration) else { throw Failure.tooShort(slot: s.number, needs: s.footage, has: f.duration) }
        f.start = min(max(0, f.start.isFinite ? f.start : 0), s.latestStart(videoSeconds: f.duration))
        chosen[s.number] = f
      }
    }
    let photoSlots = Set(slots.filter { $0.kind == .photo }.map { Self.slotClip($0.number) })
    let cut = TimelineCut(edit: edit, photos: photoSlots.union(media.filter { $0.kind == .photo }.map(\.id)))
    let frames = Dictionary(slots.map { ($0.number, $0.frame) }, uniquingKeysWith: { a, _ in a })
    let output = CGSize(width: cut.shape.width, height: cut.shape.height)
    var out = edit

    if var pieces = out["pieces"] as? [[String: Any]] {
      // when each slot first shows on the main track: a photo's pieces count their seconds on screen from there
      var began: [Int: Double] = [:]
      let starts = cut.starts
      for (k, p) in cut.pieces.enumerated() { if let n = Self.slotNumber(ofClip: p.clip) { began[n] = min(began[n] ?? .infinity, starts[k]) } }
      for (k, p) in cut.pieces.enumerated() {
        guard let i = p.origin, pieces.indices.contains(i), let n = Self.slotNumber(ofClip: p.clip), let f = chosen[n] else { continue }
        var d = pieces[i]
        d["clip"] = f.clip; d["slot"] = n
        let crop = (d["crop"] as? [String: Any]).flatMap(Self.rect)
        let refitted = crop.flatMap { c in frames[n].flatMap { $0 }.flatMap { was in f.size.map { Self.refit(c, from: was, to: $0) } } }
        if f.photo, p.photo {
          d["crop"] = Self.box(refitted)                 // (a photo in a photo's place: on screen as long, placed as it was)
        } else if f.photo {
          // a photo in a video's place: on screen as long, its keyframes at the same moments of the piece
          let length = TimelineCut.round(p.length), into = TimelineCut.round(starts[k] - (began[n] ?? starts[k])), map = p.footageMap()
          d["in"] = into; d["out"] = TimelineCut.round(into + length)
          if let ks = d["keyframes"] as? [[String: Any]] {
            d["keyframes"] = ks.map { key in
              var key = key
              if let t = TimelineCut.num(key["t"]) { key["t"] = TimelineCut.round(into + min(length, max(0, map.timeline(t)))) }
              return key
            }
          }
          for key in Self.videoOnly { d[key] = nil }
          d["pushIn"] = 0.0                               // (it holds still: the template moves it)
          // it fills the frame as the video did (a photo with no crop would sit whole, with bars)
          d["crop"] = Self.box(refitted ?? f.size.map { Framing.centred($0, aspect: output.width / max(1, output.height)) })
        } else {
          d["in"] = TimelineCut.micro(f.start + p.a); d["out"] = TimelineCut.micro(f.start + p.b)
          if let ks = d["keyframes"] as? [[String: Any]] {
            d["keyframes"] = ks.map { key in var key = key; if let t = TimelineCut.num(key["t"]) { key["t"] = TimelineCut.micro(t + f.start) }; return key }
          }
          if p.photo { d["pushIn"] = nil }
          d["crop"] = Self.box(refitted)
        }
        pieces[i] = d
      }
      out["pieces"] = pieces
    }

    if var overlays = out["clipOverlays"] as? [[String: Any]] {
      for o in cut.clipOverlays {
        guard let j = o.origin, overlays.indices.contains(j), let n = Self.slotNumber(ofClip: o.clip), let f = chosen[n] else { continue }
        var d = overlays[j]
        d["clip"] = f.clip; d["slot"] = n
        // the box it showed in stays: the new picture is cropped to the old one's shape, about its middle
        let was = frames[n].flatMap { $0 }
        let shown = (d["crop"] as? [String: Any]).flatMap(Self.rect) ?? was.map { CGRect(origin: .zero, size: $0) }
        if f.photo {
          let length = TimelineCut.round(o.length)
          d["in"] = 0.0; d["out"] = length
          if let ks = d["keyframes"] as? [[String: Any]], !o.photo {
            d["keyframes"] = ks.map { k in
              var k = k
              if let t = TimelineCut.num(k["t"]) { k["t"] = TimelineCut.round(min(length, max(0, o.timeline(of: t) - o.from))) }
              return k
            }
          }
          for key in Self.videoOnly { d[key] = nil }
        } else {
          d["in"] = TimelineCut.micro(f.start + o.a); d["out"] = TimelineCut.micro(f.start + o.b)
          if let ks = d["keyframes"] as? [[String: Any]] {
            d["keyframes"] = ks.map { k in var k = k; if let t = TimelineCut.num(k["t"]) { k["t"] = TimelineCut.micro(t + f.start) }; return k }
          }
        }
        if let shown, let was, let to = f.size {
          let fitted = Self.refit(shown, from: was, to: to)
          d["crop"] = Self.whole(fitted, of: to) ? nil : Self.box(fitted)
        } else { d["crop"] = nil }
        overlays[j] = d
      }
      out["clipOverlays"] = overlays
    }

    if var cutaways = out["broll"] as? [[String: Any]] {
      for k in cutaways.indices {
        guard let n = Self.slotNumber(ofClip: cutaways[k]["clip"] as? String), let f = chosen[n] else { continue }
        cutaways[k]["clip"] = f.clip; cutaways[k]["slot"] = n
        cutaways[k]["srcIn"] = f.photo ? 0.0 : TimelineCut.micro(f.start + (TimelineCut.num(cutaways[k]["srcIn"]) ?? 0))
        cutaways[k]["crop"] = nil
      }
      out["broll"] = cutaways
    }

    // the sound's cleaning goes to whatever fills its slot (a photo has no sound)
    if var audio = out["audio"] as? [String: Any] {
      if let enhance = audio["voiceEnhance"] as? [String: Any] {
        var next: [String: Any] = [:]
        for (clip, v) in enhance.sorted(by: { $0.key < $1.key }) {
          if let n = Self.slotNumber(ofClip: clip) { if let f = chosen[n], !f.photo, next[f.clip] == nil { next[f.clip] = v } } else { next[clip] = v }
        }
        audio["voiceEnhance"] = next.isEmpty ? nil : next
      }
      if let removed = audio["removeVoice"] as? [Any] {
        let next = removed.compactMap { $0 as? String }.compactMap { clip -> String? in
          guard let n = Self.slotNumber(ofClip: clip) else { return clip }
          return chosen[n].flatMap { $0.photo ? nil : $0.clip }
        }
        audio["removeVoice"] = next.isEmpty ? nil : Array(Set(next)).sorted()
      }
      // (a video's sound is cleaned one way: Remove voice wins, as the editor has it)
      if let removed = audio["removeVoice"] as? [String], var enhance = audio["voiceEnhance"] as? [String: Any] {
        for clip in removed { enhance[clip] = nil }
        audio["voiceEnhance"] = enhance.isEmpty ? nil : enhance
      }
      out["audio"] = audio.isEmpty ? nil : audio
    }
    return out
  }

  /// What a photo in a video's place can't have: a speed, a sound, or anything made of its movement.
  public static let videoOnly = ["speed", "changePitch", "curve", "velocity", "smooth", "reverse", "voiceFilter", "motionBlur", "gainDb", "preMuteGainDb", "normalizeDb", "channelMode"]

  /// A crop made on a picture `from` big, as the same view of one `to` big: the same shape, the same zoom (how much of
  /// the largest box of that shape it shows) about the same point, kept inside the picture.
  public static func refit(_ crop: CGRect, from: CGSize, to: CGSize) -> CGRect {
    guard crop.width > 0, crop.height > 0, from.width > 0, from.height > 0, to.width > 0, to.height > 0 else { return CGRect(origin: .zero, size: to) }
    let aspect = crop.width / crop.height
    let largest = Framing.centred(from, aspect: aspect), room = Framing.centred(to, aspect: aspect)
    let zoom = max(1, largest.width / crop.width)
    let w = room.width / zoom, h = w / aspect
    let cx = crop.midX / from.width * to.width, cy = crop.midY / from.height * to.height
    let x = min(max(0, cx - w / 2), to.width - w), y = min(max(0, cy - h / 2), to.height - h)
    return CGRect(x: (x * 100).rounded() / 100, y: (y * 100).rounded() / 100, width: (w * 100).rounded() / 100, height: (h * 100).rounded() / 100)
  }
  /// Whether a box is all of a picture (within a pixel): no crop to write.
  public static func whole(_ r: CGRect, of size: CGSize) -> Bool {
    abs(r.minX) < 1 && abs(r.minY) < 1 && abs(r.width - size.width) < 1 && abs(r.height - size.height) < 1
  }
  public static func rect(_ d: [String: Any]) -> CGRect? {
    guard let x = TimelineCut.num(d["x"]), let y = TimelineCut.num(d["y"]), let w = TimelineCut.num(d["w"]), let h = TimelineCut.num(d["h"]), w > 0, h > 0 else { return nil }
    return CGRect(x: x, y: y, width: w, height: h)
  }
  public static func box(_ r: CGRect?) -> [String: Any]? {
    func hundredth(_ v: CGFloat) -> Double { (Double(v) * 100).rounded() / 100 }
    return r.map { ["x": hundredth($0.minX), "y": hundredth($0.minY), "w": hundredth($0.width), "h": hundredth($0.height)] }
  }
}

// MARK: - Files and guards

extension VideoTemplate {
  /// A file a template names (`template.json`'s media, cover, preview; a font's file) inside its folder `dir`, nil when
  /// the name would reach outside it: an absolute path, `..`, a backslash, or a link that leads elsewhere. On the Mac
  /// the videos folder is open to other apps, so a template's file names aren't trusted.
  public static func file(_ relative: String, in dir: URL) -> URL? {
    let parts = relative.split(separator: "/", omittingEmptySubsequences: false)
    guard !relative.isEmpty, !relative.hasPrefix("/"), !relative.hasPrefix("~"), !relative.contains("\\"), !relative.contains("\0"),
          parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { return nil }
    let url = dir.standardizedFileURL.appendingPathComponent(relative)
    return canonical(url).hasPrefix(canonical(dir) + "/") ? url : nil
  }

  /// A path with every link in it followed (realpath), for what exists of it, and the rest as written: where it really
  /// leads, `/private` and all, so two paths compare the same way whichever spelling they came in.
  public static func canonical(_ url: URL) -> String {
    var at = url.standardizedFileURL, tail: [String] = []
    while !FileManager.default.fileExists(atPath: at.path) && at.path != "/" { tail.insert(at.lastPathComponent, at: 0); at = at.deletingLastPathComponent() }
    var real = at.path
    if let r = realpath(at.path, nil) { real = String(cString: r); free(r) }
    return ([real == "/" ? "" : real] + tail).joined(separator: "/")
  }

  /// Whether `dir` is a template's own folder in `root` (its Templates folder): named by a template id, straight
  /// inside `root`, neither `root` nor `dir` a symlink, and holding a regular `template.json` under that same id.
  /// What a delete checks before it removes anything.
  public static func isFolder(_ dir: URL, in root: URL) -> Bool {
    let id = dir.lastPathComponent
    let stdRoot = root.standardizedFileURL
    let stdDir = dir.standardizedFileURL
    var rootSt = stat(), dirSt = stat()
    guard isID(id),
          stdDir.deletingLastPathComponent() == stdRoot,
          lstat(stdRoot.path, &rootSt) == 0, (rootSt.st_mode & S_IFMT) == S_IFDIR,
          lstat(stdDir.path, &dirSt) == 0, (dirSt.st_mode & S_IFMT) == S_IFDIR,
          canonical(stdDir.deletingLastPathComponent()) == canonical(stdRoot) else { return false }
    let metaURL = stdDir.appendingPathComponent("template.json")
    var metaSt = stat()
    guard lstat(metaURL.path, &metaSt) == 0, (metaSt.st_mode & S_IFMT) == S_IFREG else { return false }
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    guard let data = try? Data(contentsOf: metaURL), let t = try? decoder.decode(VideoTemplate.self, from: data) else { return false }
    return t.id == id
  }

  /// What a clip given for a template fills: `slot` (nil: the next free one) and where in it to start (nil: its best
  /// moment).
  public struct Given: Sendable, Equatable {
    public var clip: String
    public var start: Double?
    public var slot: Int?
    public init(clip: String, start: Double? = nil, slot: Int? = nil) { self.clip = clip; self.start = start; self.slot = slot }
  }
  /// A clip in a slot, as `assign` places it.
  public struct Placed: Sendable, Equatable {
    public var slot: Int
    public var clip: String
    public var start: Double?
  }

  /// Every slot given a clip (the AI's use_template): a clip that names its slot goes there; the rest fill the slots
  /// left in order, going round again when there are fewer of them (one clip fills several slots), each start only the
  /// first time round. When every clip named its slot and some are left, those named go round. Refused: a slot named
  /// twice, a slot the template doesn't have, more clips without a slot than slots left (none is ever dropped), no clips.
  public func assign(_ given: [Given]) throws -> [Placed] {
    let numbers = slots.map(\.number)
    guard let last = numbers.max(), let first = given.first else { throw Failure.missing(slot: numbers.min() ?? 1) }
    var placed: [Int: Placed] = [:]
    for g in given {
      guard let n = g.slot else { continue }
      guard numbers.contains(n) else { throw Failure.noSuchSlot(slot: n, last: last) }
      guard placed[n] == nil else { throw Failure.slotTaken(slot: n) }
      placed[n] = Placed(slot: n, clip: g.clip, start: g.start)
    }
    let unslotted = given.filter { $0.slot == nil }
    let free = numbers.filter { placed[$0] == nil }.count
    guard unslotted.count <= free else { throw Failure.tooManyClips(given: unslotted.count, free: free) }
    let cycle = unslotted.isEmpty ? given : unslotted
    for (k, n) in numbers.filter({ placed[$0] == nil }).enumerated() {
      let g = cycle.isEmpty ? first : cycle[k % cycle.count]
      placed[n] = Placed(slot: n, clip: g.clip, start: k < cycle.count && g.slot == nil ? g.start : nil)
    }
    return numbers.compactMap { placed[$0] }
  }
}
