// A saved video's chunks are kept by what they show. A velocity clip's chunk records its effect, all of it (look,
// intensity, beats, the first beat's number), and so does the held last frame of an outgoing velocity clip that an
// incoming chunk blends from (a blending transition): changing only one of them doesn't reuse a chunk drawn before.
import Testing
import Foundation
@testable import VideoAgentCore

@Suite struct VelocityChunkTests {
  private func document(_ v: String) throws -> EditDocument {
    try JSONDecoder().decode(EditDocument.self, from: Data(#"""
    {"format":{"fps":20},"transitions":[{"at":2,"kind":"fade","dur":0.4}],
     "pieces":[{"clip":"v","in":0,"out":2,"velocity":\#(v)},{"clip":"w","in":0,"out":2}]}
    """#.utf8))
  }
  private func key(_ d: EditDocument, frame: Int) -> String { ChunkedRender.descriptor(d, renderer: Renderer(d, media: [:]), frame: frame, graphicsKey: "") }
  private let base = #"{"kind":"rainbow","beats":[0.2,0.4,0.6,0.8],"intensity":0.5}"#
  private let changes = [
    ("its look", #"{"kind":"flash","beats":[0.2,0.4,0.6,0.8],"intensity":0.5}"#),
    ("its intensity", #"{"kind":"rainbow","beats":[0.2,0.4,0.6,0.8],"intensity":0.6}"#),
    ("a beat it doesn't fall between", #"{"kind":"rainbow","beats":[0.1,0.4,0.6,0.8],"intensity":0.5}"#),
    ("its first beat's number, by four (Rainbow's colours come round again)", #"{"kind":"rainbow","beats":[0.2,0.4,0.6,0.8],"intensity":0.5,"first":4}"#),
  ]

  /// The velocity clip's own chunk (frame 22 of 20 fps: 1.1 s in, between the beats at 0.8 s and 1.2 s).
  @Test func aVelocityClipsChunkRecordsAllOfItsEffect() throws {
    let a = key(try document(base), frame: 22)
    #expect(a == key(try document(base), frame: 22), "not stable")
    for (what, v) in changes { #expect(key(try document(v), frame: 22) != a, "a chunk would be reused after changing only \(what)") }
  }

  /// The incoming clip's chunk while the fade blends from the outgoing velocity clip, run on past its cut (frame 42: 2.1 s).
  @Test func anIncomingChunkRecordsTheOutgoingClipsVelocity() throws {
    let a = key(try document(base), frame: 42)
    #expect(a.contains("partner-piece"), "the frame isn't in the transition: \(a)")
    for (what, v) in changes { #expect(key(try document(v), frame: 42) != a, "an incoming chunk would be reused after changing only the outgoing clip's \(what)") }
  }
}
