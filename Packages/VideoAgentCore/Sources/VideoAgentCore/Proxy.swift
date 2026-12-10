// HDR -> SDR proxy. AVFoundation tone-maps iPhone HLG / Dolby Vision when the video
// composition's colour properties are Rec.709. An HDR clip is exported at full size
// (the editor plays this file); every SDR clip stays on the 720p preset. Rotation from the track
// transform is applied, plus `extraRotation` (clockwise degrees) when the orientation check found the tag wrong; audio
// is kept. `output` scales the frame to that size.
import Foundation
import AVFoundation

public enum ProxyMaker {
  public static func make(_ asset: AVAsset, to url: URL, preset: String = AVAssetExportPreset1280x720, extraRotation: Int = 0,
                          output: CGSize? = nil, progress: (@Sendable (Double) -> Void)? = nil) async throws {
    try? FileManager.default.removeItem(at: url)
    let comp = try await SDRComposition.make(asset, extraRotation: extraRotation, output: output)
    guard let ex = AVAssetExportSession(asset: asset, presetName: preset) else { throw CocoaError(.featureUnsupported) }
    ex.videoComposition = comp
    let watcher = Task {
      guard let progress else { return }
      for await s in ex.states(updateInterval: 0.5) {
        if case .exporting(let p) = s { progress(p.fractionCompleted) }
      }
    }
    defer { watcher.cancel() }
    try await ex.export(to: url, as: .mp4)
  }
}
