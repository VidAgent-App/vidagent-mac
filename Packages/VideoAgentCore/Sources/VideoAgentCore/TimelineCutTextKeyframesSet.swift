// A text's keyframes set as a whole (Edit Pilot's manage_text): tidied as an edit's are read, kept to its own time.
import Foundation

extension TimelineCut {
  /// Text `j`'s keyframes, all at once (an empty list takes them off): tidied (Keyframes.tidy), at most Keyframes.most,
  /// none before its start or after its end.
  public mutating func setTextKeyframes(_ j: Int, _ list: [EditDocument.Keyframe]) {
    guard texts.indices.contains(j) else { return }
    let length = texts[j].length
    texts[j].keyframes = Array(Keyframes.tidy(list.map { var k = $0; k.t = min(length, max(0, k.t)); return k }).prefix(Keyframes.most))
  }
}
