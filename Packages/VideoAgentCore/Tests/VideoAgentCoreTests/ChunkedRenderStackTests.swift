import Foundation
import Testing
@testable import VideoAgentCore

/// A chunked render keys each frame (ChunkedRender.descriptor) on a Swift concurrency thread, 512 KB of stack in all. In
/// a debug build each function gets one stack frame holding every value it ever makes, and EditDocument.Piece is a big
/// value: descriptor was 236 KB, the sources it asks for 116 KB, Renderer.transitionPartner 83 KB and piece(at:) 47 KB.
/// On a frame in a blending transition they ran one inside the other, and PhotoTransitionTests'
/// transitionDependsOnOutgoingFreezeFileEvenAfterFreezeEnds ended the core tests' process, hiding every test after it.
/// Split into functions that run one after another, they fit in a fraction.
struct ChunkedRenderStackTests {
  /// Every frame's key, and its sources, across a blending transition from a photo (a Freeze) and one from a video, on a
  /// thread with half a concurrency thread's stack, in a process of its own (an overflow ends the process it's in).
  @Test func aFrameInATransitionIsKeyedOnASmallStack() async {
    await #expect(processExitsWith: .success) {
      final class Keyed: @unchecked Sendable { var keys = 0 }
      let keyed = Keyed()
      let done = DispatchSemaphore(value: 0)
      let thread = Thread {
        let edits = [
          #"{"format":{"fps":20},"pieces":[{"clip":"hidden","in":0,"out":1},{"clip":"incoming","in":0,"out":1}],"freezes":[{"from":0,"to":1,"still":{"file":"/tmp/outgoing-photo.png"}}],"transitions":[{"at":1,"kind":"fade","dur":0.4}]}"#,
          #"{"format":{"fps":20},"pieces":[{"clip":"a","in":0,"out":1,"opacity":0.5},{"clip":"b","in":0,"out":1,"speed":2}],"transitions":[{"at":1,"kind":"fade","dur":0.4}],"grade":{"exposure":0.2}}"#,
        ]
        for json in edits {
          guard let doc = try? JSONDecoder().decode(EditDocument.self, from: Data(json.utf8)) else { exit(2) }
          let renderer = Renderer(doc, media: [:])
          for f in 0..<40 {
            _ = ChunkedRender.descriptor(doc, renderer: renderer, frame: f, graphicsKey: "")
            keyed.keys += 1
          }
        }
        done.signal()
      }
      thread.stackSize = 256 * 1024
      thread.start()
      done.wait()
      if keyed.keys != 80 { exit(1) }
    }
  }
}
