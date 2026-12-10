// A project: a folder in the library (ProjectLibrary.root) holding the imported clips (media/), the analysis bundle
// (analysis.json, thumbs/, proxies/), the edit and renders, plus project.json (title, dates). Footage never leaves
// the device. ProjectLibrary lists, creates and switches projects.
import Foundation
import AVFoundation
import Observation
import os
import Photos
import PhotosUI
import SwiftUI
import CoreTransferable
import UniformTypeIdentifiers
import VideoAgentCore

enum ClipStatus: Equatable {
  case queued
  case analyzing(String, Double)
  case done
  case failed(String)
}

struct ImportedClip: Identifiable, Equatable {
  var id: String
  var file: URL
  var status: ClipStatus
  var isLinked: Bool = false
  var kind: MediaKind { MediaKind.of(file) }
}

@MainActor @Observable
final class ProjectStore {
  let name: String
  let dir: URL
  var analysis = ProjectAnalysis() { didSet { analysisRevision &+= 1 } }
  /// Goes up whenever the analysis changes (a clip analysed, its words read again): what's made from it can tell.
  private(set) var analysisRevision = 0
  var clips: [ImportedClip] = []
  var importing = 0
  var editRevision = 0                   // bumps whenever the edit or what it plays changes
  var editDocumentRevision = 0           // bumps only when edit.json itself is written (saveEditChecked)
  var editURL: URL { dir.appendingPathComponent("edit.json") }
  var hasEdit: Bool { _ = editRevision; return FileManager.default.fileExists(atPath: editURL.path) }
  var title = "Untitled video"
  var created = Date()
  var updated = Date()

  struct Meta: Codable {
    var title: String; var created: Date; var updated: Date; var settings: VideoSettings?; var credits: [String: String]?
    var clipBackgrounds: [String: ClipBackgroundSetting]?
    var clipBackgroundRevision: Int?
    var clipBackgroundRemovals: [String]?
  }
  var clipBackgrounds: [String: ClipBackgroundSetting] = [:]
  var clipBackgroundRevision = 0
  /// Security-scoped URLs held open for Mac "Leave files in place" linked clips, released cleanly in `deinit` or unlink.
  @ObservationIgnored private let linkedScopedURLs = OSAllocatedUnfairLock<[String: URL]>(initialState: [:])

  deinit {
    let urls = linkedScopedURLs.withLock { map -> [URL] in
      let all = Array(map.values)
      map.removeAll()
      return all
    }
    for u in urls { u.stopAccessingSecurityScopedResource() }
  }
  /// In-memory source short sides learned before full clip analysis finishes, keyed by clip id.
  private var knownShortSides: [String: Int] = [:]
  /// A clip's duration and upright size read before its analysis finishes, so editing needn't wait for it.
  struct ProbedMedia: Equatable { var duration: Double?; var width: Int?; var height: Int? }
  private(set) var probedMedia: [String: ProbedMedia] = [:]

  @discardableResult
  func recordProbe(id: String, duration: Double? = nil, size: CGSize? = nil) -> Bool {
    guard analysis(for: id) == nil else { return false }
    var next = probedMedia[id] ?? ProbedMedia()
    if let d = duration, d.isFinite, d > 0 { next.duration = d }
    if let s = size, s.width.isFinite, s.height.isFinite, s.width >= 1, s.height >= 1 {
      next.width = Int(s.width.rounded())
      next.height = Int(s.height.rounded())
    }
    guard next != probedMedia[id], next.duration != nil || (next.width != nil && next.height != nil) else { return false }
    probedMedia[id] = next
    return true
  }
  var clipBackgroundRemovals: Set<String> = []
  /// Local source treatments survive later AI edits. Zero explicitly restores an original source.
  var voiceEnhancement: [String: Double] = [:]
  private var voiceEnhancementURL: URL { dir.appendingPathComponent("voice-enhance.json") }

  func setVoiceEnhancement(_ strength: Double, clip: String) throws {
    guard strength.isFinite, (0...1).contains(strength), clips.contains(where: { $0.id == clip && $0.kind != .photo }) else {
      throw VoiceEnhanceError.invalidAudio
    }
    var next = voiceEnhancement
    next[clip] = strength
    try Self.encoder.encode(next).write(to: voiceEnhancementURL, options: .atomic)
    voiceEnhancement = next
    editRevision += 1
    if hasEdit { Task { await Exporter.shared.renderLatest(self) } }
  }

  /// Clips a skill remade (Explore › Skills): each copy, the clip it was made from and the skill. The original stays;
  /// `swaps` says which originals the video plays as their copy, so later AI edits naming the original get the copy too.
  struct Remade: Codable, Equatable {
    var from: String                      // the original clip
    var base: String                      // the version it was made from (the original, or an earlier copy)
    var skill: String                     // Skill.rawValue
    var strength: Double?                 // Voice Enhance's strength
    var upright: Bool                     // drawn by the renderer: an orientation fix is already in the picture
  }
  private struct RemadeFile: Codable { var remade: [String: Remade]; var swaps: [String: String] }
  private(set) var remade: [String: Remade] = [:]               // copy id → what it came from
  private(set) var swaps: [String: String] = [:]                // original id → the copy used in its place
  private var remadeURL: URL { dir.appendingPathComponent("remade.json") }

  /// Moves a file a skill made from `base` into the project, and uses it wherever the video uses `original`.
  func addRemade(_ file: URL, from original: String, base: String, skill: String, strength: Double? = nil, drawn: Bool) throws -> ImportedClip {
    guard let clip = adopt(file, move: true) else { throw CocoaError(.fileWriteUnknown) }
    remade[clip.id] = Remade(from: original, base: base, skill: skill, strength: strength,
                             upright: drawn || remade[base]?.upright == true)
    try use(clip.id, for: original)
    return clip
  }

  /// The version of `original` a skill starts from: what the video uses now, so skills add up, except a copy this
  /// same skill made (remaking it starts again from what that copy was made from).
  func remakeBase(_ original: String, skill: String) -> String {
    guard let current = swaps[original], let made = remade[current] else { return original }
    return made.skill == skill ? made.base : current
  }

  /// The orientation fix `base` needs when drawn as `original`: none for a copy the renderer drew upright.
  func turn(_ original: String, base: String) -> Int {
    remade[base]?.upright == true ? 0 : analysis(for: original)?.orientation?.suggestedExtraRotation ?? 0
  }

  /// The copies behind what the video uses for `original`, newest first (a background copy made from a voice copy…).
  func remadeChain(_ original: String) -> [(id: String, made: Remade)] {
    var chain: [(id: String, made: Remade)] = [], next = swaps[original]
    while let id = next, let made = remade[id], !chain.contains(where: { $0.id == id }) { chain.append((id, made)); next = made.base }
    return chain
  }

  /// The copy by `skill` in what the video uses for `original`.
  func remadeCopy(_ original: String, by skill: String) -> (id: String, made: Remade)? {
    remadeChain(original).first { $0.made.skill == skill }
  }

  /// Takes `skill` back out: the video steps back to the version before the newest copy when that copy is the
  /// skill's, and to the original when the skill's copy is further down (later copies were made on top of it).
  func restore(_ original: String, skill: String) throws {
    let chain = remadeChain(original)
    guard let i = chain.firstIndex(where: { $0.made.skill == skill }) else { return }
    try use(i == 0 && chain[0].made.base != original ? chain[0].made.base : nil, for: original)
  }

  /// The video uses `copy` in place of `original`, or the original again when nil.
  func use(_ copy: String?, for original: String) throws {
    var next = swaps
    next[original] = copy
    try Self.encoder.encode(RemadeFile(remade: remade, swaps: next)).write(to: remadeURL, options: .atomic)
    swaps = next
    editRevision += 1
    if hasEdit { Task { await Exporter.shared.renderLatest(self) } }
  }

  /// The timeline's Reduce noise decides this clip's cleanup from now on (the edit's `audio.voiceEnhance`): a strength
  /// kept here the older way no longer overrides it.
  func forgetVoiceEnhancement(_ clip: String) {
    guard voiceEnhancement.removeValue(forKey: clip) != nil else { return }
    if let data = try? Self.encoder.encode(voiceEnhancement) { try? data.write(to: voiceEnhancementURL, options: .atomic) }
  }

  /// Include native audio choices in render identities and snapshots, preserving unknown edit fields.
  /// The project's loudness target goes in as the edit's `audio.loudness` where the edit has none (so the render and its
  /// stamp both have it; a project without one keeps its edit byte for byte).
  func renderEditData(_ data: Data) throws -> Data {
    let loudness = settings.loudnessTarget
    guard !voiceEnhancement.isEmpty || !swaps.isEmpty || loudness != nil else { return data }
    guard var edit = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw VoiceEnhanceError.invalidAudio }
    var audio = edit["audio"] as? [String: Any] ?? [:]
    var strengths = audio["voiceEnhance"] as? [String: Double] ?? [:]
    for (clip, strength) in voiceEnhancement where clips.contains(where: { $0.id == clip }) { strengths[clip] = strength }
    if !strengths.isEmpty { audio["voiceEnhance"] = strengths; edit["audio"] = audio }
    if let loudness, audio["loudness"] == nil { audio["loudness"] = ["target": loudness]; edit["audio"] = audio }
    if !swaps.isEmpty { edit["clipSwaps"] = swaps }
    return try JSONSerialization.data(withJSONObject: edit, options: [.sortedKeys])
  }

  /// What the user picked for the video. Ratio (or a custom size) is the shape a new video's first edit takes; quality
  /// is applied when the app renders.
  struct VideoSettings: Codable, Equatable {
    var ratio = "9:16"                   // or "custom" (customWidth × customHeight)
    /// The size was chosen, not left at a new video's 9:16: in Plan › Video size, the editor's Aspect ratio, or by the
    /// template the video was filled from. A new video then keeps it rather than taking its first item's shape.
    var shapePicked: Bool?
    var customWidth = 1080, customHeight = 1920
    var quality = Quality.standard.rawValue
    /// The export resolution was explicitly chosen (Export settings, Plan › Size and quality, or test launch args).
    /// A new video then keeps it rather than matching its source footage's short side.
    var qualityPicked: Bool?
    /// `quality` was auto-matched to the new video's source footage resolution, so adding higher-res footage before the
    /// first edit can raise it back to 1080p without ever touching an explicit choice.
    var qualityAutoMatched: Bool?
    // the export settings beside Save (TimelineExportSettings.swift) beyond the resolution, which is `quality`: nil is
    // the edit's own frame rate and the recommended bitrate (ExportSettings)
    var exportFPS: Int?
    var exportMbps: Int?
    /// Constant bitrate (CBR) when true; variable bitrate (VBR, nil/false) by default.
    var exportConstantBitrate: Bool?
    var savesConstantBitrate: Bool { exportConstantBitrate == true }
    /// The export settings' HDR switch: nil/false is off (Rec. 709 SDR by default so mixed SDR and HDR timelines match
    /// in brightness across displays and platforms). When true, an edit that shows HDR footage is saved in HDR (HEVC
    /// 10-bit HLG) and previewed in HDR on EDR-capable displays; an edit with no HDR footage is always saved in Rec.
    /// 709 SDR.
    var exportHDR: Bool?
    var savesHDR: Bool { exportHDR == true }
    /// The loudness every render of this video's sound is brought to (LUFS, e.g. -14 for Shorts), used where its edit
    /// sets none (`audio.loudness`, VoiceBuilder); nil is off: each sound at its own level, as before. Set by an AI with
    /// set_export_settings' `loudness`.
    var loudnessTarget: Double?
    var captions = true
    var notes = ""
    var wordCaptions = false             // every spoken word on screen
    var captionStyle = "hype"            // CaptionStyle id (pycaps looks)
    var captionLook: CaptionLook?        // the person's changes to that style (Caption style › Edit); cleared with a new style
    // the Plan tab
    var prompt = ""                      // what the video should be (the brief)
    var noMedia = false                  // started without footage (Continue without media): made from pictures, voice, text
    var creativeBrief = ""
    var inspiration: [PlanInspiration] = []
    var effects: [PlannedEffect] = []    // chosen effects and the user's placement instructions
    var speechLanguage: String?          // the language spoken (Speech language: the empty video, the Plan, the editor): import analysis transcribes in it; nil is English (US)

    /// A caption style picked (the Plan, a template, the editor): the changes made to the one before don't carry over.
    mutating func pickCaptionStyle(_ id: String) {
      if id != captionStyle { captionLook = nil }
      captionStyle = id
    }
    init() {}
    /// Older project files lack the newer fields: each one falls back to its default.
    init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      ratio = try c.decodeIfPresent(String.self, forKey: .ratio) ?? ratio
      shapePicked = try? c.decodeIfPresent(Bool.self, forKey: .shapePicked)
      customWidth = try c.decodeIfPresent(Int.self, forKey: .customWidth) ?? customWidth
      customHeight = try c.decodeIfPresent(Int.self, forKey: .customHeight) ?? customHeight
      quality = try c.decodeIfPresent(String.self, forKey: .quality) ?? quality
      qualityPicked = try? c.decodeIfPresent(Bool.self, forKey: .qualityPicked)
      qualityAutoMatched = try? c.decodeIfPresent(Bool.self, forKey: .qualityAutoMatched)
      exportFPS = try? c.decodeIfPresent(Int.self, forKey: .exportFPS)     // unreadable: as if never chosen
      exportMbps = try? c.decodeIfPresent(Int.self, forKey: .exportMbps)
      exportConstantBitrate = try? c.decodeIfPresent(Bool.self, forKey: .exportConstantBitrate)
      exportHDR = try? c.decodeIfPresent(Bool.self, forKey: .exportHDR)     // unreadable: off (Rec. 709 SDR default)
      loudnessTarget = (try? c.decodeIfPresent(Double.self, forKey: .loudnessTarget)) ?? nil   // unreadable: off
      captions = try c.decodeIfPresent(Bool.self, forKey: .captions) ?? captions
      notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? notes
      wordCaptions = try c.decodeIfPresent(Bool.self, forKey: .wordCaptions) ?? wordCaptions
      captionStyle = try c.decodeIfPresent(String.self, forKey: .captionStyle) ?? captionStyle
      captionLook = try c.decodeIfPresent(CaptionLook.self, forKey: .captionLook)
      prompt = try c.decodeIfPresent(String.self, forKey: .prompt) ?? prompt
      noMedia = try c.decodeIfPresent(Bool.self, forKey: .noMedia) ?? noMedia
      creativeBrief = try c.decodeIfPresent(String.self, forKey: .creativeBrief) ?? ""
      inspiration = try c.decodeIfPresent([PlanInspiration].self, forKey: .inspiration) ?? []
      effects = try c.decodeIfPresent([PlannedEffect].self, forKey: .effects) ?? []
      speechLanguage = try c.decodeIfPresent(String.self, forKey: .speechLanguage)
    }

    /// The export settings as the render uses them, for an edit of `format` (a chosen value out of range is on the
    /// nearest stop; nothing chosen is the edit's own rate and the bitrate renders have always had).
    func export(format: EditDocument.Format = EditDocument.Format()) -> ExportSettings {
      ExportSettings(shortSide: (Quality(rawValue: quality) ?? .standard).shortSide, fps: exportFPS, mbps: exportMbps,
                     editWidth: isCustom ? customWidth : format.width, editHeight: isCustom ? customHeight : format.height,
                     editFPS: format.fps, custom: isCustom, constantBitrate: savesConstantBitrate)
    }
    /// A frame rate picked on the panel: the edit's own rate is the same render as none chosen, so it sets nothing.
    mutating func pickExportFPS(_ rate: Int, editFPS: Int) { exportFPS = rate == editFPS ? nil : rate }
    /// A bitrate let go on the panel: kept as chosen, whatever it is (Recommended is the way back).
    mutating func pickExportMbps(_ mbps: Int) { exportMbps = mbps }
    /// The panel's Recommended: the bitrate follows the recommendation again.
    mutating func followRecommendedBitrate() { exportMbps = nil }
    /// Constant bitrate (CBR) vs variable bitrate (VBR).
    mutating func setExportConstantBitrate(_ cbr: Bool) { exportConstantBitrate = cbr ? true : nil }
    /// What a render is kept under (Exporter.renderStamp): the resolution, and the frame rate and bitrate once either
    /// has been chosen. A project never given them keeps its renders from before they existed (no re-render for nothing).
    /// HDR switched on is kept apart (its chunks of HDR footage are keyed apart too, ChunkedRender).
    var renderKey: String {
      let hdr = savesHDR ? "\nhdr=on" : ""
      let cbr = savesConstantBitrate ? "\ncbr=on" : ""
      guard exportFPS != nil || exportMbps != nil else { return quality + hdr + cbr }
      return quality + "\nexport=" + (exportFPS.map { "\($0)fps" } ?? "editfps") + "," + (exportMbps.map { "\($0)Mbps" } ?? "recommended") + hdr + cbr
    }
    static let ratios = ["9:16", "3:4", "4:5", "1:1", "4:3", "16:9", "2:1", "2.35:1", "1.85:1", "custom"]
    var isCustom: Bool { ratio == "custom" }
    var size: (w: Int, h: Int) {
      switch ratio {
      case "custom": (customWidth, customHeight)
      case "4:5": (1080, 1350)
      case "1:1": (1080, 1080)
      case "16:9": (1920, 1080)
      case "1.85:1": (1920, 1038)
      default:
        if let s = AutoReframe.shape(named: ratio) { (s.width, s.height) } else { (1080, 1920) }
      }
    }
  }
  /// Output resolution, by the short side; the render is scaled from the edit's format to it (a custom size renders
  /// at exactly that size). Above 1080p the app encodes HEVC.
  /// The export settings' Resolution writes the same value (one setting, two places to change it).
  enum Quality: String, CaseIterable, Identifiable {
    case q480 = "480", draft, standard, q1440 = "1440", q4k = "4k"
    var id: String { rawValue }
    var title: String { switch self { case .q480: "480p"; case .draft: "720p"; case .standard: "1080p"; case .q1440: "1440p"; case .q4k: "4K" } }
    var stop: String { switch self { case .q480: "480p"; case .draft: "720p"; case .standard: "1080p"; case .q1440: "2K"; case .q4k: "4K" } }
    var detail: String {
      switch self {
      case .q480: "Smallest file · renders fastest"; case .draft: "Draft · renders fast"; case .standard: "Full HD"
      case .q1440: "2K · sharper, bigger file"; case .q4k: "Ultra HD · slowest render, biggest file"
      }
    }
    var shortSide: Int { switch self { case .q480: 480; case .draft: 720; case .standard: 1080; case .q1440: 1440; case .q4k: 2160 } }
    static var hd720: Quality { .draft }
    init(shortSide: Int) { self = Self.allCases.first { $0.shortSide == ExportSettings.nearest(shortSide, in: ExportSettings.shortSides) } ?? .standard }
  }
  /// Default export quality for a new video given its visual clips' short sides: 720p
  /// when all analyzed footage has a short side under 1080p (no pointless upscaling), 1080p for ≥ 1080p footage, and
  /// nil when no visual dimensions are known yet (caller keeps the current 1080p default).
  nonisolated static func defaultQuality(forSourceShortSides shortSides: [Int]) -> Quality? {
    let positive = shortSides.filter { $0 > 0 }
    guard let maxShort = positive.max() else { return nil }
    return maxShort < Quality.standard.shortSide ? .hd720 : .standard
  }

  var settings = VideoSettings()
  /// What the editor's Save makes, the export settings' tabs: the video, a GIF of it or its sound only, for this visit
  /// to the editor. It isn't one of the video's settings: it's not saved with the project and no render is kept under
  /// it, so picking GIF or Sound only renders nothing again.
  enum ExportKind: Equatable { case video, gif, sound }
  var exportKind = ExportKind.video
  /// Sound only is picked (setting it false goes back to Video).
  var exportSoundOnly: Bool {
    get { exportKind == .sound }
    set { exportKind = newValue ? .sound : .video }
  }
  /// The GIF tab's size and frame rate: the person's for every video (not the project's), kept on the device.
  var gifSettings = ProjectStore.savedGIFSettings() { didSet { Self.keepGIFSettings(gifSettings) } }
  static func savedGIFSettings(_ d: UserDefaults = .standard) -> GIFExport {
    GIFExport(shortSide: d.object(forKey: "gifShortSide") as? Int ?? GIFExport.defaultShortSide, fps: d.object(forKey: "gifFPS") as? Int ?? GIFExport.defaultFPS)
  }
  static func keepGIFSettings(_ g: GIFExport, _ d: UserDefaults = .standard) { d.set(g.shortSide, forKey: "gifShortSide"); d.set(g.fps, forKey: "gifFPS") }
  /// The made GIF, saved and offered to share (TimelineExportGIF.swift).
  @ObservationIgnored let gifSave = GIFSave()
  /// The made sound file on its way to the save sheet (TimelineExportSound.swift).
  @ObservationIgnored let soundSave = SoundSave()
  var credits: [String: String] = [:]    // imported media id -> credit line (and license) to show on screen
  var quality: Quality { Quality(rawValue: settings.quality) ?? .standard }
  var metaURL: URL { dir.appendingPathComponent("project.json") }

  func saveMeta() {
    pruneInspiration()
    updated = Date()
    if let d = try? Self.encoder.encode(Meta(title: title, created: created, updated: updated, settings: settings, credits: credits.isEmpty ? nil : credits,
        clipBackgrounds: clipBackgrounds, clipBackgroundRevision: clipBackgroundRevision,
        clipBackgroundRemovals: clipBackgroundRemovals.sorted())) { try? d.write(to: metaURL, options: .atomic) }
  }

  func updatePrompt(_ raw: String) {
    let prompt = PlanPromptEditing.trimmedForSave(raw)
    guard prompt != settings.prompt else { return }
    settings.prompt = prompt
    saveMeta()
  }

  @discardableResult func rename(_ raw: String) -> Bool {
    let title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !title.isEmpty, title != self.title else { return false }
    self.title = title
    saveMeta()
    return true
  }

  /// Nothing in it yet: no clips, no edit, never named (New video reuses it; leaving it deletes it).
  var isEmpty: Bool {
    var plain = settings; plain.shapePicked = nil; plain.qualityPicked = nil; plain.qualityAutoMatched = nil   // (nor a size looked at and kept)
    return clips.isEmpty && importing == 0 && !hasEdit && title == "Untitled video" && plain == VideoSettings()
  }

  /// Positive on-disk proof that this project folder contains zero clips (including dot-prefixed legacy media),
  /// zero edits/drafts/renders/analysis, valid default metadata (preserving unreadable or newer-format
  /// `project.json`), and no unexpected entries before automatic blank-project cleanup deletes the folder recursively.
  /// Fails closed on any read/decode/enumeration error, symlink, or entry that isn't a directory where one is expected.
  var isEmptyOnDisk: Bool {
    guard isEmpty else { return false }
    var dirSt = stat()
    guard lstat(dir.path, &dirSt) == 0, (dirSt.st_mode & S_IFMT) == S_IFDIR else { return false }
    let fm = FileManager.default
    guard let topEntries = try? fm.contentsOfDirectory(atPath: dir.path) else { return false }
    let allowedTop: Set<String> = ["project.json", "media", ".DS_Store"]
    for entry in topEntries {
      guard allowedTop.contains(entry) else { return false }
    }
    let metaURL = dir.appendingPathComponent("project.json", isDirectory: false)
    var metaSt = stat()
    if lstat(metaURL.path, &metaSt) == 0 {
      guard (metaSt.st_mode & S_IFMT) == S_IFREG,
            let data = try? Data(contentsOf: metaURL),
            let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let decoded = try? Self.decoder.decode(Meta.self, from: data) else {
        return false
      }
      let knownMetaKeys: Set<String> = [
        "title", "created", "updated", "settings", "credits",
        "clipBackgrounds", "clipBackgroundRevision", "clipBackgroundRemovals",
      ]
      guard Set(raw.keys).isSubset(of: knownMetaKeys) else { return false }
      var plain = decoded.settings ?? VideoSettings()
      plain.shapePicked = nil; plain.qualityPicked = nil; plain.qualityAutoMatched = nil
      guard decoded.title == "Untitled video",
            plain == VideoSettings(),
            (decoded.credits ?? [:]).isEmpty,
            (decoded.clipBackgrounds ?? [:]).isEmpty,
            (decoded.clipBackgroundRemovals ?? []).isEmpty else {
        return false
      }
    }
    let mediaPath = dir.appendingPathComponent("media", isDirectory: true).path
    var mediaSt = stat()
    if lstat(mediaPath, &mediaSt) == 0 {
      guard (mediaSt.st_mode & S_IFMT) == S_IFDIR else { return false }
      guard let mediaEntries = try? fm.contentsOfDirectory(atPath: mediaPath) else { return false }
      for entry in mediaEntries where entry != ".DS_Store" {
        return false
      }
    }
    return true
  }

  /// Matches a new video's default export resolution to its source footage (720p when max short side < 1080, 1080p
  /// otherwise), without ever overriding an existing edit or an explicit user quality choice.
  @discardableResult
  func applyDefaultQuality(forSourceShortSides shortSides: [Int], hasUnknownVisualClips: Bool = false, save: Bool = true) -> Bool {
    guard !hasEdit, !settings.isCustom, settings.qualityPicked != true else { return false }
    guard settings.quality == Quality.standard.rawValue || settings.qualityAutoMatched == true else { return false }
    guard let target = Self.defaultQuality(forSourceShortSides: shortSides) else {
      guard settings.qualityAutoMatched == true else { return false }
      let qualityChanged = settings.quality != Quality.standard.rawValue
      settings.quality = Quality.standard.rawValue
      settings.qualityAutoMatched = nil
      if save { saveMeta() }
      return qualityChanged
    }
    if target == .hd720 && hasUnknownVisualClips { return false }
    let changed = settings.quality != target.rawValue || settings.qualityAutoMatched != true
    guard changed else { return false }
    let qualityChanged = settings.quality != target.rawValue
    settings.quality = target.rawValue
    settings.qualityAutoMatched = true
    if save { saveMeta() }
    return qualityChanged
  }

  /// Re-evaluates the new-video default export resolution from currently analyzed and pre-read visual clips.
  @discardableResult
  func applyDefaultQualityFromAnalysis(extraShortSides: [String: Int] = [:], save: Bool = true) -> Bool {
    let clipIDs = Set(clips.map(\.id))
    knownShortSides = knownShortSides.filter { clipIDs.contains($0.key) }
    for (id, side) in extraShortSides where side > 0 && clipIDs.contains(id) {
      knownShortSides[id] = side
    }
    var byClip = knownShortSides
    for c in analysis.clips where clipIDs.contains(c.id) && c.kind != .audio && c.media.width > 0 && c.media.height > 0 {
      byClip[c.id] = min(c.media.width, c.media.height)
    }
    let hasUnknownVisual = clips.contains { $0.kind != .audio && byClip[$0.id] == nil }
    return applyDefaultQuality(forSourceShortSides: Array(byClip.values), hasUnknownVisualClips: hasUnknownVisual, save: save)
  }

  /// A video being made outside the videos folder (a template filled: TemplateLibrary), moved into place once it's
  /// whole: until then nothing starts analysing it, so a fill that's interrupted leaves no half-made video on Home.
  /// False for every ordinary video.
  @ObservationIgnored private(set) var staged = false

  convenience init(name: String = "Default") {
    self.init(name: name, dir: ProjectLibrary.root.appendingPathComponent(name, isDirectory: true))
  }

  /// A video `name` in the videos folder `videos` (TemplateLibrary's fill, once its video is in place).
  convenience init(name: String, in videos: URL) {
    self.init(name: name, dir: videos.appendingPathComponent(name, isDirectory: true))
  }

  /// A video `name` built in `dir`, not in the videos folder (`staged`): TemplateLibrary's fill.
  convenience init(staging name: String, in dir: URL) {
    self.init(name: name, dir: dir)
    staged = true
  }

  #if DEBUG
  /// Explicitly stages (or reopens) a project fixture folder and its `media/` subfolder for unit and UI tests
  /// while keeping normal `ProjectStore(name:)` opens strictly non-creating.
  static func makeFixture(name: String) -> ProjectStore {
    let dir = ProjectLibrary.root.appendingPathComponent(name, isDirectory: true)
    if !FileManager.default.fileExists(atPath: dir.path) {
      _ = try? ProjectLibrary.createProjectDirectory(name: name)
    }
    return ProjectStore(name: name)
  }
  #endif

  /// Resolves `projectDir/media` without following any symlink (either on `projectDir` or `media/` itself),
  /// preventing media enumeration, imports, or clip removals from reading or unlinking files outside the project.
  nonisolated static func verifiedMediaDirectory(in projectDir: URL, createIfMissing: Bool = false) -> URL? {
    let stdDir = projectDir.standardizedFileURL
    var pSt = stat()
    guard lstat(stdDir.path, &pSt) == 0, (pSt.st_mode & S_IFMT) == S_IFDIR else { return nil }
    let realProject = stdDir.resolvingSymlinksInPath().standardizedFileURL
    let stdBase = ProjectLibrary.base.standardizedFileURL
    let realBase = stdBase.resolvingSymlinksInPath().standardizedFileURL
    if stdDir.path.hasPrefix(stdBase.path + "/") || realProject.path.hasPrefix(realBase.path + "/") {
      guard realProject.path.hasPrefix(realBase.path + "/") else { return nil }
      let rel = String(stdDir.path.dropFirst(stdBase.path.count + 1))
      var cur = stdBase
      for comp in rel.split(separator: "/") {
        cur = cur.appendingPathComponent(String(comp))
        var cSt = stat()
        guard lstat(cur.path, &cSt) == 0, (cSt.st_mode & S_IFMT) == S_IFDIR else { return nil }
      }
    }
    let mediaDir = realProject.appendingPathComponent("media", isDirectory: true).standardizedFileURL
    var mSt = stat()
    if lstat(mediaDir.path, &mSt) == 0 {
      guard (mSt.st_mode & S_IFMT) == S_IFDIR else { return nil }
      guard mediaDir.resolvingSymlinksInPath().standardizedFileURL == mediaDir else { return nil }
      return mediaDir
    }
    guard createIfMissing else { return nil }
    do {
      try FileManager.default.createDirectory(at: mediaDir, withIntermediateDirectories: false)
    } catch {
      return nil
    }
    var postSt = stat()
    guard lstat(mediaDir.path, &postSt) == 0,
          (postSt.st_mode & S_IFMT) == S_IFDIR,
          mediaDir.resolvingSymlinksInPath().standardizedFileURL == mediaDir else { return nil }
    return mediaDir
  }

  /// Resolves a direct child file inside a verified non-symlink `projectDir/media` directory, rejecting symlinks,
  /// directories, and path traversal at enumeration, import, and deletion time. Existing regular dot-prefixed media
  /// files from older builds remain readable (`allowMissing == false`) while Finder/AppleDouble junk is ignored.
  nonisolated static func verifiedMediaFileURL(_ file: URL, in projectDir: URL, allowMissing: Bool = false) -> URL? {
    guard let safeMedia = verifiedMediaDirectory(in: projectDir, createIfMissing: false) else { return nil }
    let fileName = file.lastPathComponent
    guard !fileName.isEmpty,
          fileName != ".",
          fileName != "..",
          fileName != ".DS_Store",
          !fileName.hasPrefix("._"),
          (!allowMissing || !fileName.hasPrefix(".")),
          !fileName.contains("/"),
          !fileName.contains("\\"),
          !fileName.contains("\0") else {
      return nil
    }
    let parentReal = file.standardizedFileURL.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
    guard parentReal == safeMedia else { return nil }
    let candidate = safeMedia.appendingPathComponent(fileName, isDirectory: false).standardizedFileURL
    guard candidate.deletingLastPathComponent() == safeMedia else { return nil }
    var st = stat()
    if lstat(candidate.path, &st) == 0 {
      guard (st.st_mode & S_IFMT) == S_IFREG else { return nil }
      guard candidate.resolvingSymlinksInPath().standardizedFileURL.deletingLastPathComponent() == safeMedia else { return nil }
      return candidate
    }
    return allowMissing ? candidate : nil
  }

  private init(name: String, dir: URL) {
    self.name = name
    self.dir = dir
    let safeMedia = Self.verifiedMediaDirectory(in: dir, createIfMissing: true)
    if let data = try? Data(contentsOf: voiceEnhancementURL),
       let saved = try? Self.decoder.decode([String: Double].self, from: data) {
      voiceEnhancement = saved.filter { $0.value.isFinite && (0...1).contains($0.value) }
    }
    if let d = try? Data(contentsOf: remadeURL), let r = try? Self.decoder.decode(RemadeFile.self, from: d) { remade = r.remade; swaps = r.swaps }
    if let d = try? Data(contentsOf: analysisURL), let a = try? Self.decoder.decode(ProjectAnalysis.self, from: d) { analysis = a }
    if let d = try? Data(contentsOf: dir.appendingPathComponent("project.json")), let m = try? Self.decoder.decode(Meta.self, from: d) {
      title = m.title; created = m.created; updated = m.updated; settings = m.settings ?? VideoSettings(); credits = m.credits ?? [:]
      clipBackgrounds = m.clipBackgrounds ?? [:]; clipBackgroundRevision = m.clipBackgroundRevision ?? 0
      clipBackgroundRemovals = Set(m.clipBackgroundRemovals ?? [])
    }
    let media = safeMedia.flatMap {
      try? FileManager.default.contentsOfDirectory(
        at: $0,
        includingPropertiesForKeys: [.isRegularFileKey]
      )
    } ?? []
    for f in media.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
      guard let safeFile = Self.verifiedMediaFileURL(f, in: dir, allowMissing: false) else { continue }
      let id = ClipAnalyzer.shortID(safeFile)
      clips.append(ImportedClip(id: id, file: safeFile, status: analysis.clips.contains { $0.id == id } ? .done : .queued))
    }
    let existingIDs = Set(clips.map(\.id))
    var linkedEntries = LinkedMediaStore.load(from: dir)
    var dirtyBookmarks = false
    for idx in linkedEntries.indices {
      let entry = linkedEntries[idx]
      guard !existingIDs.contains(entry.id) else { continue }
      if let resolved = LinkedMediaStore.resolve(entry) {
        if resolved.scoped {
          linkedScopedURLs.withLock { $0[entry.id] = resolved.url }
        }
        if let refreshed = resolved.refreshedBookmark {
          linkedEntries[idx].bookmark = refreshed
          dirtyBookmarks = true
        }
        clips.append(ImportedClip(
          id: entry.id,
          file: resolved.url,
          status: analysis.clips.contains { $0.id == entry.id } ? .done : .queued,
          isLinked: true
        ))
      }
    }
    if dirtyBookmarks {
      LinkedMediaStore.save(linkedEntries, to: dir)
    }
    if pruneInspiration() { saveMeta() }
  }

  var analysisURL: URL { dir.appendingPathComponent("analysis.json") }
  func analysis(for id: String) -> ClipAnalysis? { analysis.clips.first { $0.id == id } }
  var queued: [ImportedClip] { clips.filter { $0.status == .queued } }

  /// Rescans `dir/media/` on disk and adopts any files not yet tracked in memory (for example, files added by another
  /// process or copy on the same Mac) so the project's clips never miss them and follow-up imports never collide on
  /// `-2` names.
  @discardableResult
  func reconcileMediaFromDisk(startAnalysis: Bool = false) -> Int {
    guard let mediaDir = Self.verifiedMediaDirectory(in: dir, createIfMissing: false),
          let files = try? FileManager.default.contentsOfDirectory(at: mediaDir, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { return 0 }
    var knownFiles = Set(clips.map { $0.file.lastPathComponent.lowercased() }).union(reservedImportNames)
    var knownIDs = Set(clips.map(\.id)).union(reservedImportIDs)
    var diskAnalysisByID: [String: ClipAnalysis]?
    var added = 0
    for f in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
      guard let safeFile = Self.verifiedMediaFileURL(f, in: dir, allowMissing: false) else { continue }
      let fname = safeFile.lastPathComponent.lowercased()
      let id = ClipAnalyzer.shortID(safeFile)
      guard !knownFiles.contains(fname), !knownIDs.contains(id) else { continue }
      if !analysis.clips.contains(where: { $0.id == id }) {
        if diskAnalysisByID == nil {
          let decoded = (try? Data(contentsOf: analysisURL)).flatMap { try? Self.decoder.decode(ProjectAnalysis.self, from: $0) }
          diskAnalysisByID = Dictionary(uniqueKeysWithValues: (decoded?.clips ?? []).map { ($0.id, $0) })
        }
        if let saved = diskAnalysisByID?[id] {
          analysis.clips.append(saved)
          analysis.clips.sort { $0.id < $1.id }
        }
      }
      clips.append(ImportedClip(id: id, file: safeFile, status: analysis.clips.contains { $0.id == id } ? .done : .queued))
      knownFiles.insert(fname)
      knownIDs.insert(id)
      added += 1
    }
    if added > 0 && !staged && startAnalysis {
      AnalysisRunner.shared.start(self)
    }
    return added
  }

  /// Runs `work` over `items`, `width` at a time: picking 100 4K videos shouldn't copy them all at once.
  static func inBatches<T>(_ items: [T], width: Int = 3, _ work: @escaping @MainActor (T) async -> Void) async {
    await withTaskGroup(of: Void.self) { g in
      var next = items.makeIterator(), running = 0
      while let item = next.next() {
        if running == width { await g.next(); running -= 1 }
        g.addTask { await work(item) }; running += 1
      }
    }
  }

  /// One pick from Photos, a video or a photo (photos are named photo-1.heic, photo-2.jpg…, so an AI sees short ids).
  func importMovie(_ item: PhotosPickerItem, asInspiration: Bool = false) async -> ImportedClip? {
    guard Self.isLiveOnDisk(at: dir) else { return nil }
    importing += 1
    defer { importing -= 1 }
    if item.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) {
      guard let movie = try? await item.loadTransferable(type: PickedMovie.self) else { return nil }
      defer { try? FileManager.default.removeItem(at: movie.url.deletingLastPathComponent()) }   // (its own folder, PickedMovie)
      guard !Task.isCancelled, Self.isLiveOnDisk(at: dir) else { return nil }
      return adopt(movie.url, move: true, asInspiration: asInspiration)
    }
    guard let data = try? await item.loadTransferable(type: Data.self) else { return nil }
    guard !Task.isCancelled, Self.isLiveOnDisk(at: dir) else { return nil }
    let type = item.supportedContentTypes.first { $0.conforms(to: .image) }
    return adoptData(data, prefix: "photo", ext: type?.preferredFilenameExtension ?? "jpg", asInspiration: asInspiration)
  }

  /// One pick from the picker's own grid of the Photos library: a video's file under its own
  /// name (IMG_1234.MOV), preserving Slow-Mo speed ramps when exporting high-frame-rate compositions and paired motion
  /// video for Live Photos when `preferLiveVideo` is true; otherwise a photo as photo-N. Cancellable via Swift Task
  /// cancellation and reports real iCloud download progress (0…1). Nil when cancelled or unreadable/empty.
  func importAsset(_ asset: PHAsset, preferLiveVideo: Bool = false, progress: (@Sendable (Double) -> Void)? = nil) async -> ImportedClip? {
    guard Self.isLiveOnDisk(at: dir) else { return nil }
    importing += 1
    defer { importing -= 1 }
    if asset.mediaType == .video {
      let resources = PHAssetResource.assetResources(for: asset)
      let original = resources.first(where: { $0.type == .video })?.originalFilename ?? resources.first?.originalFilename ?? "video.mov"
      let folder = FileManager.default.temporaryDirectory.appendingPathComponent("library-\(UUID().uuidString)")
      try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      defer { try? FileManager.default.removeItem(at: folder) }
      let baseName = original.isEmpty ? "video.mov" : original

      // Slow-Mo clips are stored as an AVComposition speed ramp in Photos; exporting through PHImageManager preserves
      // the exact slow-mo timing shown in PickerPreview & PartTrimmer instead of dropping the ramp to raw 120/240fps.
      if asset.mediaSubtypes.contains(.videoHighFrameRate) {
        let stem = (baseName as NSString).deletingPathExtension
        let outURL = folder.appendingPathComponent("\(stem).mov")
        if await Self.exportSlowMo(asset, to: outURL, progress: progress),
           let size = try? outURL.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 {
          guard !Task.isCancelled else { return nil }
          return adopt(outURL, move: true)
        }
        if Task.isCancelled { return nil }
      }

      guard let r = resources.first(where: { $0.type == .fullSizeVideo }) ?? resources.first(where: { $0.type == .video }) else { return nil }
      let tmp = folder.appendingPathComponent(baseName)
      let wrote = await Self.writeResource(r, to: tmp, progress: progress)
      guard wrote, !Task.isCancelled, let size = try? tmp.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 else { return nil }
      return adopt(tmp, move: true)
    }
    guard asset.mediaType == .image else { return nil }

    // Live Photos selected with motion enabled: import the paired video clip so the motion plays on the timeline.
    if preferLiveVideo && asset.mediaSubtypes.contains(.photoLive) {
      let resources = PHAssetResource.assetResources(for: asset)
      if let paired = resources.first(where: { $0.type == .fullSizePairedVideo }) ?? resources.first(where: { $0.type == .pairedVideo }) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("live-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let name = paired.originalFilename.isEmpty ? "live-photo.mov" : paired.originalFilename
        let tmp = folder.appendingPathComponent(name)
        let wrote = await Self.writeResource(paired, to: tmp, progress: progress)
        if wrote, !Task.isCancelled, let size = try? tmp.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 {
          return adopt(tmp, move: true)
        }
        if Task.isCancelled { return nil }
      }
    }

    let options = PHImageRequestOptions()
    options.isNetworkAccessAllowed = true
    options.deliveryMode = .highQualityFormat
    options.version = .current
    if let progress {
      options.progressHandler = { p, _, _, _ in progress(max(0, min(1, p))) }
    }
    let mgr = PHImageManager.default()
    final class ImageReqBox: @unchecked Sendable {
      var id: PHImageRequestID = PHInvalidImageRequestID
      var done = false
      let lock = NSLock()
    }
    let box = ImageReqBox()
    let got: (Data, String?)? = await withTaskCancellationHandler {
      await withCheckedContinuation { cont in
        let reqID = mgr.requestImageDataAndOrientation(for: asset, options: options) { data, uti, _, _ in
          box.lock.lock()
          let first = !box.done
          box.done = true
          box.lock.unlock()
          if first { cont.resume(returning: data.map { ($0, uti) }) }
        }
        box.lock.lock()
        box.id = reqID
        box.lock.unlock()
      }
    } onCancel: {
      box.lock.lock()
      let reqID = box.id
      box.lock.unlock()
      if reqID != PHInvalidImageRequestID { mgr.cancelImageRequest(reqID) }
    }
    guard !Task.isCancelled, let (data, uti) = got, !data.isEmpty else { return nil }
    let ext = uti.flatMap { UTType($0)?.preferredFilenameExtension } ?? NewMedia.photoExtension(for: data)
    return adoptData(data, prefix: "photo", ext: ext)
  }

  /// Streams one PHAssetResource to disk via `requestData` so iCloud downloads report real progress AND can be
  /// cancelled immediately via `cancelDataRequest` when the user taps ✕.
  private static func writeResource(_ resource: PHAssetResource, to url: URL, progress: (@Sendable (Double) -> Void)?) async -> Bool {
    guard FileManager.default.createFile(atPath: url.path, contents: nil),
          let handle = try? FileHandle(forWritingTo: url) else { return false }
    let options = PHAssetResourceRequestOptions()
    options.isNetworkAccessAllowed = true
    if let progress {
      options.progressHandler = { p in progress(max(0, min(1, p))) }
    }
    let mgr = PHAssetResourceManager.default()
    final class ResReqBox: @unchecked Sendable {
      var id: PHAssetResourceDataRequestID = PHInvalidAssetResourceDataRequestID
      var done = false
      var writeFailed = false
      let lock = NSLock()
    }
    let box = ResReqBox()
    let ok: Bool = await withTaskCancellationHandler {
      await withCheckedContinuation { cont in
        let reqID = mgr.requestData(for: resource, options: options, dataReceivedHandler: { chunk in
          box.lock.lock()
          let skip = box.done || box.writeFailed
          box.lock.unlock()
          guard !skip else { return }
          do {
            try handle.write(contentsOf: chunk)
          } catch {
            box.lock.lock()
            box.writeFailed = true
            let cancelID = box.id
            box.lock.unlock()
            if cancelID != PHInvalidAssetResourceDataRequestID { mgr.cancelDataRequest(cancelID) }
          }
        }, completionHandler: { error in
          try? handle.close()
          box.lock.lock()
          let first = !box.done
          let failed = box.writeFailed
          box.done = true
          box.lock.unlock()
          if first { cont.resume(returning: error == nil && !failed) }
        })
        box.lock.lock()
        box.id = reqID
        box.lock.unlock()
      }
    } onCancel: {
      box.lock.lock()
      let reqID = box.id
      box.lock.unlock()
      if reqID != PHInvalidAssetResourceDataRequestID { mgr.cancelDataRequest(reqID) }
    }
    if !ok { try? FileManager.default.removeItem(at: url) }
    return ok
  }

  /// Exports a Slow-Mo PHAsset through PHImageManager so its edited speed ramp is baked cleanly into the imported file.
  private static func exportSlowMo(_ asset: PHAsset, to url: URL, progress: (@Sendable (Double) -> Void)?) async -> Bool {
    let opts = PHVideoRequestOptions()
    opts.version = .current
    opts.deliveryMode = .highQualityFormat
    opts.isNetworkAccessAllowed = true
    if let progress {
      opts.progressHandler = { p, _, _, _ in progress(max(0, min(0.5, p * 0.5))) }
    }
    let mgr = PHImageManager.default()
    final class ExportReqBox: @unchecked Sendable {
      var id: PHImageRequestID = PHInvalidImageRequestID
      var done = false
      let lock = NSLock()
    }
    let box = ExportReqBox()
    let session: AVAssetExportSession? = await withTaskCancellationHandler {
      await withCheckedContinuation { cont in
        let reqID = mgr.requestExportSession(forVideo: asset, options: opts, exportPreset: AVAssetExportPresetHighestQuality) { s, _ in
          box.lock.lock()
          let first = !box.done
          box.done = true
          box.lock.unlock()
          if first { cont.resume(returning: s) }
        }
        box.lock.lock()
        box.id = reqID
        box.lock.unlock()
      }
    } onCancel: {
      box.lock.lock()
      let reqID = box.id
      box.lock.unlock()
      if reqID != PHInvalidImageRequestID { mgr.cancelImageRequest(reqID) }
    }
    guard !Task.isCancelled, let session else { return false }
    let fileType: AVFileType = session.supportedFileTypes.contains(.mov) ? .mov : .mp4
    session.shouldOptimizeForNetworkUse = false
    let progressTask = Task {
      for await state in session.states(updateInterval: 0.12) {
        if case .exporting(let p) = state {
          progress?(0.5 + p.fractionCompleted * 0.5)
        }
      }
    }
    defer { progressTask.cancel() }
    do {
      try await session.export(to: url, as: fileType)
      return !Task.isCancelled
    } catch {
      return false
    }
  }

  /// A photo or recording made in the app (camera, voice recorder): written as camera-1.jpg, voice-1.m4a…
  /// byAI: the AI added it (import_asset, collage pieces), so it's made ready for the AI at once.
  func adoptData(_ data: Data, prefix: String, ext: String, asInspiration: Bool = false, byAI: Bool = false) -> ImportedClip? {
    guard staged || Self.isLiveOnDisk(at: dir) else { return nil }
    reconcileMediaFromDisk(startAnalysis: false)
    let mediaDir = dir.appendingPathComponent("media")
    let diskIDs = Set(((try? FileManager.default.contentsOfDirectory(at: mediaDir, includingPropertiesForKeys: nil)) ?? []).map(ClipAnalyzer.shortID))
    let takenIDs = Set(clips.map(\.id)).union(diskIDs).union(reservedImportIDs)
    var n = 1
    while takenIDs.contains("\(prefix)-\(n)") { n += 1 }
    let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("va-adopt-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmpDir) }
    let tmp = tmpDir.appendingPathComponent("\(prefix)-\(n).\(ext)")
    do { try data.write(to: tmp) } catch { return nil }
    return adopt(tmp, move: true, asInspiration: asInspiration, byAI: byAI)
  }

  /// A frozen still the edit names and no file has yet: `jpeg`, the frame read on this device, kept in the video's media
  /// under its own name `id` (`<id>.jpg`, so the edit's overlay finds it), as any added photo is. Nil when a clip or file already has that name,
  /// or it couldn't be kept.
  func adoptStill(_ jpeg: Data, id: String) -> ImportedClip? {
    guard !id.isEmpty, id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }), id.count <= 120 else { return nil }
    guard staged || Self.isLiveOnDisk(at: dir) else { return nil }
    reconcileMediaFromDisk(startAnalysis: false)
    let mediaDir = dir.appendingPathComponent("media")
    let diskIDs = Set(((try? FileManager.default.contentsOfDirectory(at: mediaDir, includingPropertiesForKeys: nil)) ?? []).map(ClipAnalyzer.shortID))
    guard !Set(clips.map(\.id)).union(diskIDs).union(reservedImportIDs).contains(id) else { return nil }
    let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("va-still-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmpDir) }
    let tmp = tmpDir.appendingPathComponent("\(id).jpg")
    do { try jpeg.write(to: tmp) } catch { return nil }
    return adopt(tmp, move: true, as: mediaDir.appendingPathComponent("\(id).jpg"))
  }

  func importFile(_ url: URL, asInspiration: Bool = false) -> ImportedClip? {
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    return adopt(url, move: false, asInspiration: asInspiration)
  }

  /// Destination names (lowercased) and clip IDs reserved by in-flight off-main batch imports so overlapping Finder
  /// drops or single imports never pick the same destination before files finish copying.
  @ObservationIgnored private var reservedImportNames: Set<String> = []
  @ObservationIgnored private var reservedImportIDs: Set<String> = []

  /// Batch-imports files off the main thread by staging copies in `temporaryDirectory` first (NEVER recreating `dir/media/`
  /// off-main if the project was deleted), then verifying the live project directory (the same folder it began in) under
  /// `ProjectLibrary.trashLock` before atomically publishing into `dir/media/` and saving metadata once.
  func importFilesOffMain(
    _ items: [(url: URL, folder: String?)],
    onProgress: (@Sendable (Int, String) -> Void)? = nil
  ) async -> [(clip: ImportedClip, folder: String?)] {
    guard !items.isEmpty else { return [] }
    let projectDir = dir
    guard staged || Self.isLiveOnDisk(at: projectDir) else { return [] }
    guard let startFolderID = ProjectLibrary.folderIdentity(at: projectDir) else { return [] }
    importing += 1
    defer { importing -= 1 }

    guard let stagingDir: URL = ProjectLibrary.trashLock.withLock({
      guard let root = ProjectLibrary.tempStagingRoot(prefix: "va-import-staging", create: true) else {
        return nil
      }
      let dir = root.appendingPathComponent("batch-\(UUID().uuidString)", isDirectory: true)
      do {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        return dir
      } catch {
        return nil
      }
    }) else { return [] }
    defer { try? FileManager.default.removeItem(at: stagingDir) }
    let preferLeaveInPlace = MacMediaImportMode.current == .leaveInPlace && !staged
    enum StagedOrLinked: Sendable {
      case copied(staged: URL, originalName: String, folder: String?)
      case linked(url: URL, bookmark: Data, originalName: String, folder: String?)
    }
    let copyTask = Task.detached(priority: .userInitiated) { () -> [StagedOrLinked] in
      let fm = FileManager.default
      var out: [StagedOrLinked] = []
      out.reserveCapacity(items.count)
      for (index, item) in items.enumerated() {
        if Task.isCancelled { break }
        let originalName = item.url.lastPathComponent
        let scoped = item.url.startAccessingSecurityScopedResource()
        defer { if scoped { item.url.stopAccessingSecurityScopedResource() } }
        if preferLeaveInPlace, let bm = LinkedMediaStore.createBookmark(for: item.url, projectDir: projectDir) {
          out.append(.linked(url: item.url.standardizedFileURL, bookmark: bm, originalName: originalName, folder: item.folder))
          onProgress?(index + 1, originalName)
          continue
        }
        let stagedFile = stagingDir.appendingPathComponent("\(index)-\(UUID().uuidString)-\(originalName)")
        do {
          try fm.copyItem(at: item.url, to: stagedFile)
          out.append(.copied(staged: stagedFile, originalName: originalName, folder: item.folder))
        } catch {
          print("import failed: \(error)")
        }
        onProgress?(index + 1, originalName)
      }
      return out
    }
    let stagedItems = await withTaskCancellationHandler {
      await copyTask.value
    } onCancel: {
      copyTask.cancel()
    }

    guard !stagedItems.isEmpty,
          !Task.isCancelled else {
      return []
    }

    let isStagedProject = staged
    let knownClips = Set(clips.map(\.id))
    let currentReservedNames = reservedImportNames
    let currentReservedIDs = reservedImportIDs
    enum PublishedEntry {
      case copied(dest: URL, folder: String?)
      case linked(entry: LinkedMediaEntry, resolvedURL: URL, scoped: Bool, folder: String?)
    }
    let published: [PublishedEntry] = ProjectLibrary.trashLock.withLock {
      let fm = FileManager.default
      guard (isStagedProject || Self.isLiveOnDisk(at: projectDir)),
            ProjectLibrary.folderIdentity(at: projectDir) == startFolderID,
            let safeMediaDir = Self.verifiedMediaDirectory(in: projectDir, createIfMissing: true) else {
        return []
      }
      let existingFiles = (try? fm.contentsOfDirectory(at: safeMediaDir, includingPropertiesForKeys: nil)) ?? []
      var existingLinked = LinkedMediaStore.load(from: projectDir)
      var linkedDirty = false
      var takenNames = Set(existingFiles.map { $0.lastPathComponent.lowercased() }).union(currentReservedNames)
      var takenIDs = knownClips
        .union(existingFiles.map(ClipAnalyzer.shortID))
        .union(existingLinked.map(\.id))
        .union(currentReservedIDs)
      var out: [PublishedEntry] = []
      out.reserveCapacity(stagedItems.count)
      for item in stagedItems {
        switch item {
        case .copied(let stagedURL, let name, let folder):
          let stem = (name as NSString).deletingPathExtension
          let ext = (name as NSString).pathExtension
          var dest = safeMediaDir.appendingPathComponent(name)
          var n = 2
          while takenNames.contains(dest.lastPathComponent.lowercased()) || takenIDs.contains(ClipAnalyzer.shortID(dest)) {
            let candidate = ext.isEmpty ? "\(stem)-\(n)" : "\(stem)-\(n).\(ext)"
            dest = safeMediaDir.appendingPathComponent(candidate)
            n += 1
          }
          guard let safeDest = Self.verifiedMediaFileURL(dest, in: projectDir, allowMissing: true) else { continue }
          do {
            try fm.moveItem(at: stagedURL, to: safeDest)
            takenNames.insert(safeDest.lastPathComponent.lowercased())
            takenIDs.insert(ClipAnalyzer.shortID(safeDest))
            out.append(.copied(dest: safeDest, folder: folder))
          } catch {
            print("import publish failed: \(error)")
          }
        case .linked(let url, let bookmark, let name, let folder):
          let baseID = ClipAnalyzer.shortID(url)
          var clipID = baseID
          var n = 2
          while takenIDs.contains(clipID) {
            clipID = "\(baseID)-\(n)"
            n += 1
          }
          let record = LinkedMediaEntry(id: clipID, originalName: name, bookmark: bookmark)
          guard let resolved = LinkedMediaStore.resolve(record) else { continue }
          let finalRecord = LinkedMediaEntry(id: clipID, originalName: name, bookmark: resolved.refreshedBookmark ?? bookmark)
          existingLinked.append(finalRecord)
          linkedDirty = true
          takenIDs.insert(clipID)
          out.append(.linked(entry: finalRecord, resolvedURL: resolved.url, scoped: resolved.scoped, folder: folder))
        }
      }
      if linkedDirty {
        LinkedMediaStore.save(existingLinked, to: projectDir)
      }
      return out
    }

    guard !published.isEmpty,
          (isStagedProject || Self.isLiveOnDisk(at: projectDir)),
          ProjectLibrary.folderIdentity(at: projectDir) == startFolderID else {
      for p in published {
        if case .linked(_, let u, let scoped, _) = p, scoped { u.stopAccessingSecurityScopedResource() }
      }
      return []
    }
    var added: [(clip: ImportedClip, folder: String?)] = []
    added.reserveCapacity(published.count)
    for entry in published {
      switch entry {
      case .copied(let dest, let folder):
        let clip = ImportedClip(id: ClipAnalyzer.shortID(dest), file: dest, status: .queued, isLinked: false)
        clips.append(clip)
        added.append((clip, folder))
      case .linked(let record, let resolvedURL, let scoped, let folder):
        if scoped {
          linkedScopedURLs.withLock { $0[record.id] = resolvedURL }
        }
        let clip = ImportedClip(id: record.id, file: resolvedURL, status: .queued, isLinked: true)
        clips.append(clip)
        added.append((clip, folder))
      }
    }
    saveMeta()
    return added
  }

  /// Copies a local file into this project's `media/` directory (never moves the source).
  func adoptCopy(_ src: URL, byAI: Bool = false) -> ImportedClip? { adopt(src, move: false, byAI: byAI) }

  /// Copies a local file off-main into the system temporary directory first (NEVER touching `dir/` off-main so an
  /// import can never recreate a deleted project or strand an uncommitted file inside Trash), then verifies
  /// `isLiveOnDisk` + `beforeCommit` and atomically publishes into `dir/media/` under `ProjectLibrary.trashLock`.
  func adoptCopyAsync(
    _ src: URL,
    byAI: Bool = false,
    beforeCommit: (@MainActor () -> Bool)? = nil
  ) async -> ImportedClip? {
    let projectDir = dir
    guard staged || Self.isLiveOnDisk(at: projectDir) else { return nil }
    guard let startFolderID = ProjectLibrary.folderIdentity(at: projectDir) else { return nil }
    let dest = uniqueDestination(for: src.lastPathComponent)
    let reservedName = dest.lastPathComponent.lowercased()
    let reservedID = ClipAnalyzer.shortID(dest)
    guard let stagedFile: URL = ProjectLibrary.trashLock.withLock({
      guard let root = ProjectLibrary.tempStagingRoot(prefix: "va-import-staging", create: true) else {
        return nil
      }
      return root.appendingPathComponent("single-\(UUID().uuidString)-\(dest.lastPathComponent)")
    }) else { return nil }
    reservedImportNames.insert(reservedName)
    reservedImportIDs.insert(reservedID)
    defer {
      reservedImportNames.remove(reservedName)
      reservedImportIDs.remove(reservedID)
      try? FileManager.default.removeItem(at: stagedFile)
    }
    let copied = await Task.detached(priority: .userInitiated) {
      do {
        try FileManager.default.copyItem(at: src, to: stagedFile)
        return true
      } catch {
        try? FileManager.default.removeItem(at: stagedFile)
        return false
      }
    }.value
    guard copied,
          !Task.isCancelled,
          Self.isLiveOnDisk(at: projectDir),
          ProjectLibrary.folderIdentity(at: projectDir) == startFolderID,
          (beforeCommit?() ?? true) else {
      return nil
    }
    let published: Bool = ProjectLibrary.trashLock.withLock {
      let fm = FileManager.default
      guard Self.isLiveOnDisk(at: projectDir),
            ProjectLibrary.folderIdentity(at: projectDir) == startFolderID,
            Self.verifiedMediaDirectory(in: projectDir, createIfMissing: true) != nil,
            let safeDest = Self.verifiedMediaFileURL(dest, in: projectDir, allowMissing: true) else {
        return false
      }
      do {
        try fm.moveItem(at: stagedFile, to: safeDest)
        return true
      } catch {
        return false
      }
    }
    guard published,
          Self.isLiveOnDisk(at: projectDir),
          ProjectLibrary.folderIdentity(at: projectDir) == startFolderID else { return nil }
    let clip = ImportedClip(id: reservedID, file: dest, status: .queued)
    clips.append(clip)
    saveMeta()
    if !staged { added(clip, byAI: byAI) }
    return clip
  }

  enum LocalImportValidation: Sendable {
    case valid(URL)
    case invalid(String)
  }

  /// Validates a local Mac file path for AI import (`import_local_file`):
  /// Mac-only, no symlinks (`lstat`), regular files only (no FIFOs/devices/directories), <= 2 GB,
  /// supported media UTType, and strictly within user media folders (Desktop/Documents/Downloads/Movies/Music/Volumes/tmp;
  /// never ~/Library, Photos Library, .ssh, or app containers).
  nonisolated static func validateLocalImportPath(_ raw: String) -> LocalImportValidation {
    let expanded = (raw as NSString).expandingTildeInPath
    guard expanded.hasPrefix("/") else { return .invalid("Path must be an absolute path.") }
    var st = stat()
    guard lstat(expanded, &st) == 0 else { return .invalid("File does not exist or cannot be accessed.") }
    let modeType = st.st_mode & S_IFMT
    guard modeType != S_IFLNK else { return .invalid("Symbolic links are not allowed for local import.") }
    guard modeType == S_IFREG else { return .invalid("Path must be a regular file (not a directory, pipe, or device).") }
    let maxBytes: Int64 = 2 * 1024 * 1024 * 1024
    guard st.st_size > 0 && st.st_size <= maxBytes else { return .invalid("File is empty or exceeds the 2 GB limit.") }

    let url = URL(fileURLWithPath: expanded).standardizedFileURL
    let realPath = url.resolvingSymlinksInPath().path
    var normalizedInput = url.path
    if normalizedInput.hasPrefix("/tmp/") || normalizedInput.hasPrefix("/var/") {
      normalizedInput = "/private" + normalizedInput
    }
    guard realPath == normalizedInput else { return .invalid("Paths traversing symbolic links are not allowed.") }

    let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).standardizedFileURL.path
    let allowedPrefixes = [
      home + "/Desktop/",
      home + "/Documents/",
      home + "/Downloads/",
      home + "/Movies/",
      home + "/Music/",
      "/Volumes/",
      FileManager.default.temporaryDirectory.standardizedFileURL.resolvingSymlinksInPath().path + "/",
      "/private/tmp/",
      "/tmp/"
    ]
    let forbiddenSubstrings = [".photoslibrary/", "/.ssh/", "/Library/", "/.Trash/"]
    guard allowedPrefixes.contains(where: { realPath.hasPrefix($0) }),
          !forbiddenSubstrings.contains(where: { realPath.localizedCaseInsensitiveContains($0) }) else {
      return .invalid("Local import is restricted to user media folders (Desktop, Documents, Downloads, Movies, Music, or external Volumes).")
    }
    // Never from the library's own folder: its files are already projects' media.
    let managedBase = ProjectLibrary.base.standardizedFileURL.resolvingSymlinksInPath().path
    if realPath == managedBase || realPath.hasPrefix(managedBase + "/") {
      return .invalid("Local import cannot read directly from VidAgent's project library.")
    }
    guard FileManager.default.isReadableFile(atPath: realPath) else { return .invalid("File is not readable.") }
    guard let type = UTType(filenameExtension: url.pathExtension),
          type.conforms(to: .image) || type.conforms(to: .audiovisualContent) || type.conforms(to: .audio) else {
      return .invalid("Not a supported video, photo, or audio file.")
    }
    return .valid(url)
  }

  /// Returns all clip IDs currently referenced in a decoded edit JSON dictionary (pieces, overlays, b-roll, freezes,
  /// stickers/photos, audio tracks, cover, clip backgrounds, piece grounds, and Change BG pictures).
  nonisolated static func referencedClipIDs(inObject doc: [String: Any]) -> Set<String> {
    var used = Set<String>()
    func collectBackground(_ raw: Any?) {
      guard let bg = raw as? [String: Any] else { return }
      if let cid = bg["clip"] as? String, !cid.isEmpty { used.insert(cid) }
      if let img = bg["image"] as? String, !img.isEmpty { used.insert(img) }
    }
    func collectChangeBG(_ raw: Any?) {
      guard let cb = raw as? [String: Any] else { return }
      if let img = cb["image"] as? String, !img.isEmpty { used.insert(img) }
      collectBackground(cb["ground"])
      collectBackground(cb["background"])
    }
    func collectFrozen(_ raw: Any?) {
      guard let frozen = raw as? [String: Any] else { return }
      if let cid = frozen["clip"] as? String, !cid.isEmpty { used.insert(cid) }
      if let still = frozen["still"] as? String, !still.isEmpty { used.insert(still) }
    }
    for key in ["pieces", "clipOverlays", "broll"] {
      for item in (doc[key] as? [[String: Any]]) ?? [] {
        if let cid = item["clip"] as? String, !cid.isEmpty { used.insert(cid) }
        collectBackground(item["background"])
        collectBackground(item["ground"])
        collectChangeBG(item["changeBG"])
        collectFrozen(item["frozen"])
      }
    }
    for item in (doc["freezes"] as? [[String: Any]]) ?? [] {
      if let still = item["still"] as? [String: Any], let cid = still["clip"] as? String, !cid.isEmpty {
        used.insert(cid)
      }
      collectFrozen(item["frozen"])
    }
    for item in (doc["overlays"] as? [[String: Any]]) ?? [] {
      if let img = item["image"] as? String, !img.isEmpty { used.insert(img) }
    }
    if let audio = doc["audio"] as? [String: Any] {
      for tr in (audio["tracks"] as? [[String: Any]]) ?? [] {
        if let cid = tr["clip"] as? String, !cid.isEmpty { used.insert(cid) }
      }
    }
    if let cover = doc["cover"] as? [String: Any] {
      if let pic = cover["picture"] as? String, !pic.isEmpty { used.insert(pic) }
      if let c = cover["clip"] as? String, !c.isEmpty { used.insert(c) }
      for layer in (cover["layers"] as? [[String: Any]]) ?? [] {
        if let img = layer["image"] as? String, !img.isEmpty { used.insert(img) }
      }
    }
    if let bgs = doc["clipBackgrounds"] as? [String: [String: Any]] {
      for (_, setting) in bgs {
        collectBackground(setting)
      }
    }
    collectBackground(doc["background"])
    collectBackground(doc["ground"])
    return used
  }

  /// Returns all clip IDs currently referenced in a project's saved `edit.json` (pieces, overlays, b-roll, audio tracks, cover, clip backgrounds).
  nonisolated static func referencedClipIDs(in editURL: URL) -> Set<String> {
    guard let data = try? Data(contentsOf: editURL),
          let doc = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
    return referencedClipIDs(inObject: doc)
  }

  /// A file the app made under the name it should keep (a piece of the picker's Library, TimelineLibrary.swift): moved
  /// in as it's named, or name-2 and so on beside another of that name.
  func adoptNamed(_ url: URL) -> ImportedClip? { adopt(url, move: true) }

  /// A file the app made (camera video, voice recording): moved in as prefix-N.ext.
  /// `byAI`: an AI made it, so it's made ready for the AI at once.
  func adoptMade(_ url: URL, prefix: String, byAI: Bool = false) -> ImportedClip? {
    let n = clips.filter { $0.id.hasPrefix(prefix + "-") }.count + 1
    let named = url.deletingLastPathComponent().appendingPathComponent("\(prefix)-\(n).\(url.pathExtension)")
    if named != url { try? FileManager.default.removeItem(at: named); try? FileManager.default.moveItem(at: url, to: named) }
    return adopt(named, move: true, byAI: byAI)
  }

  private func adopt(_ src: URL, move: Bool, asInspiration: Bool = false, as named: URL? = nil, byAI: Bool = false) -> ImportedClip? {
    let projectDir = dir
    let isStagedProject = staged
    let dest = named ?? uniqueDestination(for: src.lastPathComponent)
    let published: Bool = ProjectLibrary.trashLock.withLock {
      let fm = FileManager.default
      guard (isStagedProject || Self.isLiveOnDisk(at: projectDir)),
            Self.verifiedMediaDirectory(in: projectDir, createIfMissing: true) != nil,
            let safeDest = Self.verifiedMediaFileURL(dest, in: projectDir, allowMissing: true) else {
        return false
      }
      do {
        if move { try fm.moveItem(at: src, to: safeDest) } else { try fm.copyItem(at: src, to: safeDest) }
        return true
      } catch {
        print("import failed: \(error)")
        return false
      }
    }
    guard published else { return nil }
    let clip = ImportedClip(id: ClipAnalyzer.shortID(dest), file: dest, status: .queued)
    clips.append(clip)
    if asInspiration {
      settings.inspiration.append(PlanInspiration(id: clip.id))
      }
    saveMeta()
    if !staged { added(clip, byAI: byAI) }
    return clip
  }

  /// True when `id` is referenced by the open timeline editor's live model, its Undo/Redo history snapshots,
  /// saved `edit.json`, the nested `edit` inside `timeline-draft.json`, or clip background settings (or when the
  /// editor is marked open without an inspectable live model yet, failing closed).
  func isClipUsedInLiveEdit(_ id: String) -> Bool {
    if Self.referencedClipIDs(in: editURL).contains(id) { return true }
    if let draft = TimelineDraft.load(dir),
       let draftEdit = (try? JSONSerialization.jsonObject(with: draft.edit)) as? [String: Any],
       Self.referencedClipIDs(inObject: draftEdit).contains(id) {
      return true
    }
    if clipBackgrounds.values.contains(where: { $0.image == id }) { return true }
    guard EditorResume.isOpen(name) else { return false }
    guard let openModel = EditorResume.openModel(for: name) else { return true }
    return openModel.referencesClipInLiveOrHistory(id)
  }

  /// Removes an imported clip (Remove from project in Media): the copy and its analysis go, not the original in Photos. False when its file couldn't be deleted or when the project is open in an
  /// editor window (unless `allowWhileEditorOpen` is explicitly set by a caller that verified the live draft).
  @discardableResult
  func removeClip(_ id: String, allowWhileEditorOpen: Bool = false) -> Bool {
    guard allowWhileEditorOpen || !EditorResume.isOpen(name) else { return false }
    guard let i = clips.firstIndex(where: { $0.id == id }) else { return true }
    let clipFile = clips[i].file
    if clips[i].isLinked {
      // Linked ("Leave files in place") clips ONLY remove their bookmark reference — NEVER delete the user's original file on disk.
      if let scopedURL = linkedScopedURLs.withLock({ $0.removeValue(forKey: id) }) {
        scopedURL.stopAccessingSecurityScopedResource()
      }
      let remaining = LinkedMediaStore.load(from: dir).filter { $0.id != id }
      LinkedMediaStore.save(remaining, to: dir)
    } else if FileManager.default.fileExists(atPath: clipFile.path) {
      guard let safeFile = Self.verifiedMediaFileURL(clipFile, in: dir, allowMissing: false) else { return false }
      do { try FileManager.default.removeItem(at: safeFile) } catch { return false }
    }
    voiceEnhancement.removeValue(forKey: id)
    if let data = try? Self.encoder.encode(voiceEnhancement) { try? data.write(to: voiceEnhancementURL, options: .atomic) }
    if remade[id] != nil || swaps[id] != nil || swaps.values.contains(id) {
      remade.removeValue(forKey: id); swaps.removeValue(forKey: id); swaps = swaps.filter { $0.value != id }
      if let data = try? Self.encoder.encode(RemadeFile(remade: remade, swaps: swaps)) { try? data.write(to: remadeURL, options: .atomic) }
    }
    clips.remove(at: i)
    credits.removeValue(forKey: id)
    analysis.clips.removeAll { $0.id == id }
    clipBackgroundRemovals.insert(id)
    let localEdit = (try? Data(contentsOf: editURL)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    let legacyBackground = (localEdit?["frames"] as? [[String: Any]])?.contains { $0["role"] as? String == "removeBackground" } == true
    clipBackgrounds.removeValue(forKey: id)
    for (source, setting) in clipBackgrounds where setting.image == id {
      clipBackgrounds[source] = legacyBackground ? ClipBackgroundSetting(off: true) : nil
    }
    // Deleting must also leave the current edit renderable without a missing background photo.
    if var doc = localEdit, var backgrounds = doc["clipBackgrounds"] as? [String: [String: Any]] {
      backgrounds.removeValue(forKey: id)
      for (source, setting) in backgrounds where setting["image"] as? String == id {
        backgrounds[source] = legacyBackground ? ["off": true] : nil
      }
      doc["clipBackgrounds"] = backgrounds
      if let updated = try? JSONSerialization.data(withJSONObject: doc, options: [.sortedKeys]) {
        try? updated.write(to: editURL, options: .atomic)
        editRevision += 1
      }
    }
    if let d = try? Self.encoder.encode(analysis) { try? d.write(to: analysisURL, options: .atomic) }
    applyDefaultQualityFromAnalysis(save: false)
    saveMeta()                                       // removes the clip from the plan
    return true
  }

  func setStatus(_ id: String, _ s: ClipStatus) {
    if let i = clips.firstIndex(where: { $0.id == id }) { clips[i].status = s }
  }

  /// Whether a project's folder is still there to write into: a real directory, and when it's inside the library, a
  /// project of it or a template being filled (`Templates/.filling-*`). An import or an analysis that finishes after its
  /// project was deleted or moved to Trash checks this and writes nothing.
  nonisolated static func isLiveOnDisk(at dir: URL) -> Bool {
    let fm = FileManager.default
    var isDir: ObjCBool = false
    guard fm.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else { return false }
    let stdDir = dir.standardizedFileURL
    let stdRoot = ProjectLibrary.root.standardizedFileURL
    guard stdDir.path.hasPrefix(stdRoot.path + "/") else { return true }
    let parent = stdDir.deletingLastPathComponent()
    if parent == stdRoot { return !ProjectLibrary.isReservedLibraryName(stdDir.lastPathComponent) }
    if parent == TemplateLibrary.root(in: stdRoot).standardizedFileURL && stdDir.lastPathComponent.hasPrefix(".filling-") {
      var st = stat()
      return lstat(stdDir.path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR
    }
    return false
  }

  var isLiveOnDisk: Bool { Self.isLiveOnDisk(at: dir) }

  /// A clip ready to edit (AnalysisRunner's first pass; or read whole): it counts as done from here. What it still has
  /// to be read for the AI is in its `aiPending`, read next in the background (saveForAI).
  func save(_ new: ClipAnalysis) {
    guard isLiveOnDisk else { return }
    var clip = new
    guard clips.contains(where: { $0.id == clip.id }) else { return } // removed while analysis was running
    // a sound made from a script keeps the script's words when the analysis finishes reading it (and they aren't read again)
    if clip.transcript?.engine != ClipAnalysis.scriptEngine, let script = analysis(for: clip.id)?.transcript, script.engine == ClipAnalysis.scriptEngine {
      clip.transcript = script
      clip.aiPending = clip.aiPending?.filter { $0 != Stage.transcript.rawValue }
    }
    if clip.aiPending?.isEmpty == true { clip.aiPending = nil }
    analysis.clips.removeAll { $0.id == clip.id }
    analysis.clips.append(clip)
    analysis.clips.sort { $0.id < $1.id }
    probedMedia.removeValue(forKey: clip.id)
    if let d = try? Self.encoder.encode(analysis) { try? d.write(to: analysisURL, options: .atomic) }
    setStatus(clip.id, .done)
    applyDefaultQualityFromAnalysis()
  }

  /// A clip's readings for the AI (AnalysisRunner's second pass: `stages` of what's said, faces, text, what's seen), put
  /// into its analysis as it is now. Dropped when the clip was removed, or nothing of it waits any more (put back as it
  /// was meanwhile: Auto captions' Cancel).
  func saveForAI(_ read: ClipAnalysis, stages: [Stage]) {
    guard isLiveOnDisk else { return }
    guard clips.contains(where: { $0.id == read.id }), var clip = analysis(for: read.id) else { return }
    let waiting = Set(clip.pendingForAI)
    guard !waiting.isEmpty else { return }
    for s in stages where waiting.contains(s) {
      switch s {
      case .transcript:
        if clip.transcript?.engine != ClipAnalysis.scriptEngine { clip.transcript = read.transcript; clip.pauses = read.pauses }
        clip.timings["transcript_error"] = read.timings["transcript_error"]
      case .faces: clip.faces = read.faces
      case .labels: clip.labels = read.labels
      case .moments: clip.moments = read.moments
      default: break
      }
      if let t = read.timings[s.rawValue] { clip.timings[s.rawValue] = t }
    }
    let left = clip.pendingForAI.filter { !stages.contains($0) }.map(\.rawValue)
    clip.aiPending = left.isEmpty ? nil : left
    putForAI(clip)
  }

  /// The clip's AI readings given up on (they failed, or got the app killed twice): nothing of it waits any more, so the
  /// AI goes on with what's there.
  func giveUpForAI(_ id: String) {
    guard isLiveOnDisk else { return }
    guard var clip = analysis(for: id), !clip.readyForAI else { return }
    clip.aiPending = nil
    clip.timings["ai_error"] = -1
    putForAI(clip)
  }

  /// These clips to be read for the AI again (`stages`: Auto captions in another language reads what's said again).
  func markForAI(_ ids: Set<String>, _ stages: [Stage]) {
    guard isLiveOnDisk else { return }
    var changed = false
    for i in analysis.clips.indices where ids.contains(analysis.clips[i].id) {
      let kind = analysis.clips[i].kind ?? .video
      let want = stages.filter { $0 != .transcript || kind != .photo }
      guard !want.isEmpty else { continue }
      let now = Set(analysis.clips[i].pendingForAI + want)
      analysis.clips[i].aiPending = Stage.forAI.filter(now.contains).map(\.rawValue)
      changed = true
    }
    if changed, let d = try? Self.encoder.encode(analysis) { try? d.write(to: analysisURL, options: .atomic) }
  }

  private func putForAI(_ clip: ClipAnalysis) {
    guard isLiveOnDisk else { return }
    guard let i = analysis.clips.firstIndex(where: { $0.id == clip.id }) else { return }
    analysis.clips[i] = clip
    if let d = try? Self.encoder.encode(analysis) { try? d.write(to: analysisURL, options: .atomic) }
  }

  /// Whether everything the AI reads about this clip is here. A clip still being prepared isn't; one that failed, or isn't
  /// in the project, has nothing more coming.
  /// `need`: only these readings (nil: all of them).
  func isReadyForAI(_ id: String, need: Set<Stage>? = nil) -> Bool {
    guard let c = clips.first(where: { $0.id == id }) else { return true }
    switch c.status {
    case .queued, .analyzing: return false
    case .failed: return true
    case .done: return analysis(for: id)?.pendingForAI.contains { need?.contains($0) ?? true } != true
    }
  }
  /// Clips ready to edit with readings for the AI still to come (AnalysisRunner's second pass).
  var waitingForAI: [ImportedClip] { clips.filter { $0.status == .done && analysis(for: $0.id)?.readyForAI == false } }

  /// User clips eligible for AI preparation (excludes internal cover assets and failed clips).
  var aiPreparableClips: [ImportedClip] {
    userClips.filter { if case .failed = $0.status { return false }; return true }
  }

  /// Number of user clips whose full universal `analysis.json` AI readings are already present.
  var aiReadyClipCount: Int {
    aiPreparableClips.filter { isReadyForAI($0.id) }.count
  }

  /// Number of user clips that have not yet been prepared for AI.
  var aiUnpreparedClipCount: Int {
    max(0, aiPreparableClips.count - aiReadyClipCount)
  }

  /// True when at least one clip in this project has not been prepared for AI yet.
  var needsAIPreparation: Bool { aiUnpreparedClipCount > 0 }

  /// A video an AI already works on: some clip of it has been got ready for AI, or its clips are being got ready now.
  /// Clips the person adds to it later are got ready too (`added`). A video nobody has used AI on stays on demand.
  var usedWithAI: Bool {
    Self.keepsAddedClipsReady(readyForAI: aiReadyClipCount, preparing: AnalysisRunner.shared.isPreparing(self))
  }
  nonisolated static func keepsAddedClipsReady(readyForAI: Int, preparing: Bool) -> Bool { readyForAI > 0 || preparing }

  /// A clip was added to the video. One the AI added is got ready for it, as ever. One the person added to a video an
  /// AI already works on is too. A video nobody has used AI on stays on demand.
  private func added(_ clip: ImportedClip, byAI: Bool) {
    guard byAI || usedWithAI else { return }
    AnalysisRunner.shared.prepareClips([clip.id], in: self)
  }

  /// The current edit as the renderer reads it, with each clip's orientation fix from the analysis filled in.
  func editDocument() throws -> EditDocument {
    try editDocument(data: try Data(contentsOf: dir.appendingPathComponent("edit.json")))
  }

  /// An edit (this project's, changed: a preview of it) as the renderer reads it, orientation fixes filled in.
  func editDocument(data d: Data) throws -> EditDocument {
    var doc = try EditDocument.decode(renderEditData(d))
    // a clip swapped for a copy the renderer drew is upright already
    for c in analysis.clips where (c.orientation?.suggestedExtraRotation ?? 0) != 0 && doc.clips[c.id]?.rotate == nil
      && swaps[c.id].flatMap({ remade[$0] })?.upright != true {
      doc.clips[c.id] = .init(rotate: c.orientation!.suggestedExtraRotation)
    }
    return doc
  }

  /// Cover backdrop presets, picked cover images, and frame cutouts kept in `media/` for rendering
  /// are excluded from the user's Media tab and Home clip count.
  static func isCoverAsset(_ id: String) -> Bool {
    id.hasPrefix("cover-")
  }

  /// User-imported project clips excluding internal cover helper assets (`cover-*`, `cover-bg-*`, `cover-frame-*`).
  var userClips: [ImportedClip] {
    clips.filter { !Self.isCoverAsset($0.id) }
  }

  /// Every clip's own file.
  var sourceMedia: [String: URL] { Dictionary(clips.map { ($0.id, $0.file) }, uniquingKeysWith: { a, _ in a }) }
  /// What renders use: an original the video swapped for a remade copy plays as the copy; Remove BG's masks made
  /// ahead (CutoutFiles) come along.
  var media: [String: URL] {
    var media = sourceMedia
    for (original, copy) in swaps where media[original] != nil { if let file = media[copy] { media[original] = file } }
    media.merge(CutoutFiles.media(dir)) { a, _ in a }
    media.merge(ReversedFootage.media(in: reversedDir)) { a, _ in a }      // reversed pieces' copies (ReversedFootage)
    return media
  }

  /// Where Reverse keeps the reversed copies it makes of the stretches its pieces use (ReversedFootage), beside the media.
  var reversedDir: URL { dir.appendingPathComponent("reversed", isDirectory: true) }
  /// Smooth slow-mo's copies for the editor's preview (SmoothedFootage): made on the device.
  var smoothedDir: URL { dir.appendingPathComponent("smoothed", isDirectory: true) }

  /// Writes the edit and renders it, when it doesn't matter to the caller whether the write went through.
  func saveEdit(_ document: Any) {
    try? saveEditChecked(document)
  }

  /// Local editing controls must only report success after the atomic write succeeds.
  /// `render: false` lets a caller that already rendered this exact edit (such as Mac desktop Export) adopt its
  /// finished MP4 into `renders/` directly without triggering a redundant second render.
  func saveEditChecked(_ document: Any, render: Bool = true) throws {
    // a cover saved before the video had an edit goes into its first one (VideoCover)
    let document = (document as? [String: Any]).map { VideoCover.withPending($0, dir: dir) } ?? document
    let data = try JSONSerialization.data(withJSONObject: document, options: [.sortedKeys])
    try data.write(to: editURL, options: .atomic)
    ProjectChangeLog.record(projectDir: dir, kind: .saved, summary: "Saved edit", device: "Mac")
    VideoCover.clearPending(dir)                       // only once the edit holding it is written
    editDocumentRevision += 1
    editRevision += 1
    if render { Task { await Exporter.shared.renderLatest(self) } }
  }

  private func uniqueDestination(for name: String) -> URL {
    let media = dir.appendingPathComponent("media")
    // IDs omit extensions and the camera's IMG_ prefix. A HEIC and MOV from the same Live Photo,
    // or a JPEG beside a PNG export, must not share analysis, thumbnails or a renderer lookup.
    // Include disk files too: another import path may have copied one before the list is refreshed.
    let files = (try? FileManager.default.contentsOfDirectory(at: media, includingPropertiesForKeys: nil)) ?? []
    let ids = Set(clips.map(\.id)).union(files.map(ClipAnalyzer.shortID)).union(reservedImportIDs)
    var url = media.appendingPathComponent(name), n = 2
    let stem = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
    while FileManager.default.fileExists(atPath: url.path)
            || reservedImportNames.contains(url.lastPathComponent.lowercased())
            || ids.contains(ClipAnalyzer.shortID(url)) {
      let candidate = ext.isEmpty ? "\(stem)-\(n)" : "\(stem)-\(n).\(ext)"
      url = media.appendingPathComponent(candidate); n += 1
    }
    return url
  }

  static let encoder: JSONEncoder = { let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]; e.dateEncodingStrategy = .iso8601; return e }()
  static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()
}

/// A movie handed over by the Photos picker, copied to a temporary file we then move into the project.
struct PickedMovie: Transferable {
  let url: URL
  static var transferRepresentation: some TransferRepresentation {
    FileRepresentation(contentType: .movie) { SentTransferredFile($0.url) } importing: { received in
      // (a folder of its own, under the file's own name: picks come in side by side, and two can share a name, an edited
      // video's FullSizeRender.mov, say; one in the other's place would have been added twice and the other lost)
      let folder = FileManager.default.temporaryDirectory.appendingPathComponent("picked-\(UUID().uuidString)", isDirectory: true)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      let tmp = folder.appendingPathComponent(received.file.lastPathComponent)
      try FileManager.default.copyItem(at: received.file, to: tmp)
      return PickedMovie(url: tmp)
    }
  }
}
