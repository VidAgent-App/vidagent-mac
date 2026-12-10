// Isolate voice: None, Keep voice or Remove voice. Keep voice is the video's Reduce noise at full strength
// (TimelineCut.keepVoice), so the two never clean the sound twice; Remove voice is the edit's `audio.removeVoice`: the
// same cleaner's one pass, the cleaned voice taken away and a mask over what's left (VoiceIsolation.removeVoice). A
// sound on the audio lane has it too: the same three choices on its sound's file (TimelineCut.trackIsolation).
import SwiftUI
import VideoAgentCore

struct IsolateVoicePanel: View {
  let model: TimelineEditorModel
  /// A sound on the audio lane's (its index), nil for the selected clip's.
  var track: Int? = nil

  var body: some View {
    HStack(spacing: 10) {
      let now = track.map(model.cut.trackIsolation) ?? model.isolation
      let set = { (c: TimelineCut.Isolation) in if track != nil { model.setTrackIsolation(c) } else { model.setIsolation(c) } }
      choice("None", id: "none", picked: now == .none) { set(.none) }
      choice("Keep voice", id: "keep", picked: now == .keep) { set(.keep) }
      choice("Remove voice", id: "remove", picked: now == .remove) { set(.remove) }
    }
    .padding(.horizontal, 16).padding(.top, 18)
  }

  private func choice(_ title: String, id: String, picked: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(title).font(.subheadline.weight(.medium)).foregroundStyle(picked ? VA.text : VA.dim)
        .lineLimit(1).minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, minHeight: 52)
        .background(VA.line, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(picked ? VA.text : .clear, lineWidth: 1.5))
        .contentShape(RoundedRectangle(cornerRadius: 10))
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(picked ? .isSelected : [])
    .accessibilityIdentifier("timeline.isolate." + id)
  }
}

extension TimelineEditorModel {
  /// Isolate voice for the selected sound on the lane (its file, wherever it plays), one undo step; its sound is made for
  /// the preview while it plays on as it was, as a clip's is.
  func setTrackIsolation(_ choice: TimelineCut.Isolation) {
    guard let j = selectedTrack, cut.tracks.indices.contains(j), cut.tracks[j].sound == nil, cut.trackIsolation(j) != choice else { return }
    let clip = cut.tracks[j].clip
    if choice != .none, store.analysis(for: clip)?.media.audioChannels == 0 { show("This sound is silent"); return }
    if choice != .none, voiceRemade(clip) { show("This sound's voice is already enhanced (Voice Enhance)", for: 2.5); return }
    defer { noteLaneCleaning(clip, by: choice == .none ? nil : .isolate) }   // (its card and notice say Isolate voice)
    change("Isolate voice") { $0.setTrackIsolation(j, choice) }
  }

  /// The selected clip's video's Isolate voice choice.
  var isolation: TimelineCut.Isolation {
    if let j = selectedClipOverlay { return cut.clipOverlayIsolation(j) }
    return selected.map(cut.isolation) ?? .none
  }

  /// Whether the selected clip's video has Keep voice.
  var keepsVoice: Bool { isolation == .keep }

  /// Isolate voice for the selected clip's video, one undo step. Its sound is made for the preview while it plays on
  /// as it was.
  func setIsolation(_ choice: TimelineCut.Isolation) {
    let overlay = selectedClipOverlay.flatMap { cut.clipOverlays.indices.contains($0) && !cut.clipOverlays[$0].photo ? $0 : nil }
    let piece = selected.flatMap { cut.pieces.indices.contains($0) && !cut.pieces[$0].photo ? $0 : nil }
    guard overlay != nil || (selectedClipOverlay == nil && piece != nil), isolation != choice else { return }
    let clip = overlay.map { cut.clipOverlays[$0].clip } ?? piece.map { cut.pieces[$0].clip } ?? ""
    if choice != .none, store.analysis(for: clip)?.media.audioChannels == 0 { show("This clip has no sound"); return }
    // a copy Voice Enhance made is cleaned already: not cleaned twice, nor its voice taken from a cleaned copy
    if choice != .none, voiceRemade(clip) { show("This clip's voice is already enhanced (Voice Enhance)", for: 2.5); return }
    defer { noteLaneCleaning(clip, by: choice == .none ? nil : .isolate) }   // (heard only on the lane: Isolate voice's words)
    if let j = overlay { change("Isolate voice") { $0.setClipOverlayIsolation(j, choice); return true } }
    else if let i = piece { change("Isolate voice") { $0.setIsolation(i, choice); return true } }
  }

  /// Whether the video plays a copy Voice Enhance made (itself, or under a later copy such as Remove background's).
  private func voiceRemade(_ clip: String) -> Bool {
    var id: String? = store.remade[clip] != nil ? clip : store.swaps[clip]
    for _ in 0..<16 {
      guard let c = id, let made = store.remade[c] else { return false }
      if made.skill == Skill.voiceEnhance.rawValue { return true }
      id = made.base == made.from ? nil : made.base
    }
    return false
  }
}
