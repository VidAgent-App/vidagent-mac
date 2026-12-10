// Word-timed transcript with Apple's on-device SpeechAnalyzer / SpeechTranscriber (macOS 26).
// Word times are used to label chunks and find words, never as cut points (see PauseMap).
import Foundation
import AVFoundation
import Speech

public enum Transcriber {
  public enum Failure: LocalizedError {
    case unsupportedLocale(String)
    public var errorDescription: String? {
      switch self {
      case .unsupportedLocale(let l): "On-device speech recognition for \(l) isn't available on this Mac."
      }
    }
  }

  public static let defaultLocale = Locale(identifier: "en-US")

  /// The speech languages this device can transcribe on its own, by identifier.
  public static func languages() async -> [Locale] {
    await SpeechTranscriber.supportedLocales.sorted { $0.identifier < $1.identifier }
  }

  /// Transcribes a WAV (or any file AVAudioFile reads). `offset` is added to every time, for range re-transcribes.
  /// `progress`: how far through the sound it is (0 to 1), as results come in; needs `duration`.
  public static func transcribe(_ url: URL, locale: Locale = defaultLocale, offset: Double = 0, duration: Double? = nil,
                                progress: (@Sendable (Double) -> Void)? = nil) async throws -> Transcript {
    guard let loc = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else { throw Failure.unsupportedLocale(locale.identifier) }
    let module = SpeechTranscriber(locale: loc, transcriptionOptions: [], reportingOptions: [],
                                   attributeOptions: [.audioTimeRange, .transcriptionConfidence])
    if let install = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
      try await install.downloadAndInstall()
    }
    let analyzer = SpeechAnalyzer(modules: [module])
    let collector = Task { () -> [Word] in
      var words: [Word] = []
      for try await r in module.results where r.isFinal {
        if let progress, let duration, duration > 0 { progress(min(1, max(0, r.range.end.seconds / duration))) }
        for run in r.text.runs {
          guard let range = run.audioTimeRange else { continue }
          let s = String(r.text[run.range].characters).trimmingCharacters(in: .whitespacesAndNewlines)
          if s.isEmpty { continue }
          words.append(Word(w: s, a: r3(range.start.seconds + offset), b: r3(range.end.seconds + offset),
                            conf: run.transcriptionConfidence.map { Float($0) }))
        }
      }
      return words
    }
    let file = try AVAudioFile(forReading: url)
    if let last = try await analyzer.analyzeSequence(from: file) {
      try await analyzer.finalizeAndFinish(through: last)
    } else {
      await analyzer.cancelAndFinishNow()
    }
    let words = try await collector.value.sorted { $0.a < $1.a }
    return Transcript(engine: "SpeechTranscriber", locale: loc.identifier, words: words)
  }

  /// Puts each word into the chunk that holds its midpoint.
  public static func label(_ map: inout PauseMap, with t: Transcript) {
    for i in map.chunks.indices {
      let c = map.chunks[i]
      let ws = t.words.filter { let m = ($0.a + $0.b) / 2; return m >= c.a - 0.05 && m <= c.b + 0.05 }
      map.chunks[i].text = ws.isEmpty ? nil : ws.map(\.w).joined(separator: " ")
    }
  }

  static func r3(_ v: Double) -> Double { (v * 1000).rounded() / 1000 }
}
