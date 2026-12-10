import Foundation

extension TimelineCut {
  /// The picked texts and stickers (by their places) and captions (by their lane keys) taken off together: each caption
  /// deleted as its own Delete does (hideCaption: a line stays out, a copy goes). False with nothing picked that's there.
  @discardableResult
  public mutating func deletePicked(texts picked: Set<Int>, stickers: Set<Int>, captions: Set<String>) -> Bool {
    let t = picked.filter(texts.indices.contains), s = stickers.filter(overlays.indices.contains)
    guard !t.isEmpty || !s.isEmpty || !captions.isEmpty else { return false }
    texts = texts.enumerated().filter { !t.contains($0.offset) }.map(\.element)
    overlays = overlays.enumerated().filter { !s.contains($0.offset) }.map(\.element)
    // (a line's copies go from the last: each one's place is counted among those before it)
    for key in captions.sorted(by: { (Self.captionKey($0).copy ?? -1, $0) > (Self.captionKey($1).copy ?? -1, $1) }) { hideCaption(key) }
    settleLayers()
    return true
  }
}
