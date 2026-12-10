import Foundation
import CoreML

/// One serialized inference engine. No audio is uploaded and no model download is needed.
public actor VoiceEnhancer {
  public static let shared = VoiceEnhancer()
  private var engine: DeepFilterNet3Engine?
  public init() {}

  public func enhance(_ samples: [Float], progress: (@Sendable (Double) -> Void)? = nil) throws -> [Float] {
    try Task.checkCancellation()
    guard samples.allSatisfy({ $0.isFinite }) else { throw VoiceEnhanceError.invalidAudio }
    guard !samples.isEmpty else { return [] }
    if engine == nil {
      guard let directory = Bundle.module.url(forResource: "VoiceEnhance", withExtension: nil) else {
        throw VoiceEnhanceError.modelUnavailable
      }
      let cache = CacheFolder.base.appendingPathComponent("VoiceEnhance-dfc12319", isDirectory: true)
      try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
      let compiled = cache.appendingPathComponent("DeepFilterNet3.mlmodelc")
      if !FileManager.default.fileExists(atPath: compiled.path) {
        let temporary = try MLModel.compileModel(at: directory.appendingPathComponent("DeepFilterNet3-Streaming.mlpackage"))
        defer { try? FileManager.default.removeItem(at: temporary) }
        // Another process may have populated the same cache while Core ML compiled.
        if !FileManager.default.fileExists(atPath: compiled.path) { try FileManager.default.moveItem(at: temporary, to: compiled) }
      }
      let config = MLModelConfiguration()
      config.computeUnits = .cpuOnly // Tiny recurrent hops.
      engine = try DeepFilterNet3Engine(model: MLModel(contentsOf: compiled, configuration: config), directory: directory)
    }
    return try engine!.enhance(samples, progress: progress)
  }
}

public enum VoiceEnhanceError: Error, LocalizedError {
  case invalidAudio, modelUnavailable, mismatchedSamples
  public var errorDescription: String? {
    switch self {
    case .invalidAudio: "This clip contains unreadable audio."
    case .modelUnavailable: "The voice enhancement model is missing. Reinstall VidAgent to restore it."
    case .mismatchedSamples: "The enhanced audio did not match the original duration."
    }
  }
}

public enum VoiceEnhanceMix {
  /// 0 is bit-for-bit original. The model output is already delay-compensated before mixing.
  public static func blend(original: [Float], enhanced: [Float], strength: Double) throws -> [Float] {
    guard strength.isFinite else { throw VoiceEnhanceError.invalidAudio }
    let wet = Float(min(1, max(0, strength)))
    if wet == 0 { return original }
    guard original.count == enhanced.count else { throw VoiceEnhanceError.mismatchedSamples }
    return zip(original, enhanced).map { $0 * (1 - wet) + $1 * wet }
  }

  /// Compare at matched loudness without letting a louder sample masquerade as cleaner speech.
  public static func preview(original: [Float], enhanced: [Float], strength: Double) throws -> (before: [Float], after: [Float]) {
    let after = try blend(original: original, enhanced: enhanced, strength: strength)
    func level(_ samples: [Float]) -> [Float] {
      let lufs = Loudness.integrated([samples])
      guard lufs.isFinite, lufs > -60 else { return samples }
      let gain = Float(pow(10, min(12, -20 - lufs) / 20))
      return Loudness.limit(samples.map { $0 * gain }, ceiling: 0.9).0
    }
    return (level(original), level(after))
  }
}
