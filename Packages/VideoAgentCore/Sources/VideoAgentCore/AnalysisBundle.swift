// The analysis bundle: everything the device learns about a clip at import, small enough (kilobytes) to hand to an AI.
// One `ClipAnalysis` per clip; a project bundle is a folder with `analysis.json` plus thumbnail JPEGs.
import Foundation

public struct ProjectAnalysis: Codable, Sendable {
  public var version = 1
  public var createdAt = Date()
  public var clips: [ClipAnalysis] = []
  public init() {}
}

public struct ClipAnalysis: Codable, Sendable {
  public var id: String                  // short name, e.g. "0487" for IMG_0487.MOV
  public var source: String              // file name or Photos local identifier
  public var kind: MediaKind?            // nil = video (bundles from before photos and audio)
  public var duration: Double            // 0 for a photo
  public var media: MediaInfo
  public var orientation: OrientationCheck?
  public var proxy: String?              // relative path of the SDR proxy (full size for HDR, 720p otherwise)
  public var thumbnails: [Thumbnail] = []
  public var envelope: Envelope?         // RMS dB, 10 ms hops (kept so pauses can be re-cut without decoding again)
  public var pauses: PauseMap?
  public var transcript: Transcript?
  public var faces: FaceTrack?
  public var labels: [LabelFrame] = []
  public var moments: [Moment]?          // what's seen / shown / sharp, every half second, grouped (Perception.swift)
  public var timings: [String: Double] = [:]   // seconds spent per stage, for the cost report
  /// What's still to be read for the AI (Stage names: transcript, faces, labels, moments) once the clip is ready to
  /// edit (ClipAnalyzer.prepare, then readForAI). Nil when all of it is read, as in every bundle from before the two passes.
  public var aiPending: [String]? = nil
}

extension ClipAnalysis {
  /// The AI's readings still to come, in the order they're read.
  public var pendingForAI: [Stage] { Stage.forAI.filter { (aiPending ?? []).contains($0.rawValue) } }
  /// Everything the AI reads about this clip is here (transcript, faces, text, what's seen).
  public var readyForAI: Bool { pendingForAI.isEmpty }
}

extension ClipAnalysis {
  /// The engine of a transcript taken from a script: its words are the script's, so a later read of the sound doesn't replace them.
  public static let scriptEngine = "script"
  /// A sound made from a script: its words, ready for the captions before (or without) the usual analysis.
  public static func scripted(id: String, source: String, duration: Double, words: [Word], locale: String) -> ClipAnalysis {
    ClipAnalysis(id: id, source: source, kind: .audio, duration: duration,
                 media: MediaInfo(width: 0, height: 0, fps: 0, hdr: false, rotationDegrees: 0, codec: "", audioChannels: 1),
                 transcript: Transcript(engine: scriptEngine, locale: locale, words: words))
  }
}

public struct MediaInfo: Codable, Sendable {
  public var width: Int, height: Int     // display size (track transform applied)
  public var fps: Double
  public var hdr: Bool
  public var rotationDegrees: Int        // from the track's preferred transform
  public var codec: String
  public var audioChannels: Int
}

/// Orientation sanity check.
public struct OrientationCheck: Codable, Sendable {
  public var taggedDegrees: Int
  public var faceRollsDegrees: [Double]          // roll of the largest face per sampled frame, as displayed
  public var suggestedExtraRotation: Int         // 0 when the tag looks right
  public var suspect: Bool { suggestedExtraRotation != 0 }
}

public struct Thumbnail: Codable, Sendable {
  public var t: Double
  public var file: String
}

public struct Envelope: Codable, Sendable {
  public var hop: Double                 // seconds per value
  public var db: [Float]                 // RMS level in dBFS per hop
}

public struct PauseMap: Codable, Sendable {
  public var floorDb: Float              // 10th-percentile level
  public var thresholdDb: Float          // speech threshold = max(-50, floor + 9)
  public var minPause: Double            // pause length that ends a chunk (0.18 s)
  public var chunks: [SpeechChunk]       // speech between real pauses: safe cut points are in the gaps
  public var dips: [Dip]                 // deep local minima inside chunks: candidate cuts within a sentence
}

public struct SpeechChunk: Codable, Sendable {
  public var a: Double, b: Double
  public var text: String?               // filled by the transcriber (words whose middle falls in the chunk)
}

public struct Dip: Codable, Sendable {
  public var t: Double
  public var db: Float
}

public struct Transcript: Codable, Sendable {
  public var engine: String              // "SpeechTranscriber"
  public var locale: String
  public var words: [Word]
  public var text: String { words.map(\.w).joined(separator: " ") }
}

public struct Word: Codable, Sendable {
  public var w: String
  public var a: Double, b: Double
  public var conf: Float?
  public init(w: String, a: Double, b: Double, conf: Float? = nil) { self.w = w; self.a = a; self.b = b; self.conf = conf }
}

public struct FaceTrack: Codable, Sendable {
  public var step: Double
  public var frameWidth: Int, frameHeight: Int
  public var samples: [FaceSample]       // largest face per sample, top-left pixel coords, nil box = no face
}

public struct FaceSample: Codable, Sendable {
  public var t: Double
  public var x: Double?, y: Double?, w: Double?, h: Double?
}

public struct LabelFrame: Codable, Sendable {
  public var t: Double
  public var sharpness: Double
  public var width: Int, height: Int
  public var words: [OCRWord]
}

public struct OCRWord: Codable, Sendable {
  public var w: String
  public var line: Int
  public var conf: Float
  public var tl: [Double], tr: [Double], bl: [Double], br: [Double]   // top-left-origin pixel corners
}
