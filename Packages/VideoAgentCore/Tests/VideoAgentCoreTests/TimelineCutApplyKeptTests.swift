// TimelineCut.apply(to:before:): the editor keeps the original edit's own cut instead of making it again on every step
// of a drag. What it writes must be byte for byte what apply(to:) writes, and a kept cut made with other photos or
// source lengths must not be used.
#if DEBUG
import Foundation
import Testing
@testable import VideoAgentCore

@Suite struct TimelineCutApplyKeptTests {
  private func json(_ d: [String: Any]) throws -> Data { try JSONSerialization.data(withJSONObject: d, options: .sortedKeys) }

  /// A multi-track sample edit covering video clips, photos, texts, stickers, overlays and audio tracks.
  private static func sampleEdit() -> [String: Any] {
    var pieces: [[String: Any]] = []
    for i in 0..<8 {
      let isPhoto = i % 3 == 2
      pieces.append(["clip": isPhoto ? "p\(i)" : "v\(i)", "in": 0.0, "out": 4.0])
    }
    return [
      "format": ["width": 1080, "height": 1920, "fps": 30],
      "pieces": pieces,
      "texts": [["lines": ["Title"], "from": 1.0, "to": 5.0, "top": 200.0, "size": 64.0]],
      "overlays": [["image": "sticker.png", "from": 2.0, "to": 6.0, "x": 0.5, "y": 0.5, "size": 0.2]],
      "clipOverlays": [["clip": "v0", "in": 0.0, "out": 4.0, "from": 3.0, "x": 0.5, "y": 0.5, "size": 0.4]],
      "audio": [
        "tracks": [
          ["clip": "m1", "from": 0.0, "to": 12.0, "srcIn": 0.0, "gainDb": -6.0],
          ["clip": "v_voice", "from": 2.0, "to": 8.0, "srcIn": 0.0, "gainDb": 0.0],
        ]
      ],
    ]
  }
  private static let samplePhotos: Set<String> = ["p2", "p5"]

  /// The same changes a drag, a trim and a move make.
  private static let changes: [(String, (inout TimelineCut) -> Void)] = [
    ("nothing", { _ in }),
    ("a text moved along its lane", { $0.texts[0].from += 1.5; $0.texts[0].to += 1.5 }),
    ("a sticker moved", { $0.overlays[0].from += 0.7; $0.overlays[0].to += 0.7 }),
    ("an overlay moved", { $0.clipOverlays[0].from += 2 }),
    ("a clip's end trimmed", { $0.pieces[0].b -= 1 }),
    ("a clip taken out", { $0.pieces.remove(at: 3) }),
    ("a sound moved", { $0.tracks[1].from += 0.5; $0.tracks[1].to += 0.5 }),
  ]

  @Test func writesWhatApplyWrites() throws {
    let edit = Self.sampleEdit()
    let base = TimelineCut(edit: edit, photos: Self.samplePhotos, sourceLength: ["x": 1])
    let kept = TimelineCut(edit: edit, photos: base.photos, sourceLength: base.sourceLength)
    for (what, change) in Self.changes {
      var cut = base
      change(&cut)
      #expect(try json(cut.apply(to: edit, before: kept)) == json(cut.apply(to: edit)), "\(what)")
    }
  }

  @Test func aCutMadeWithOtherPhotosOrLengthsIsNotUsed() throws {
    let edit = Self.sampleEdit()
    let photos = Self.samplePhotos
    var cut = TimelineCut(edit: edit, photos: photos, sourceLength: ["x": 1])
    cut.pieces[0].b -= 1
    // kept cuts that don't match: no photos (the photo pieces read as videos), and other source lengths
    let wrongPhotos = TimelineCut(edit: edit, photos: [], sourceLength: cut.sourceLength)
    var wrongLengths = TimelineCut(edit: edit, photos: photos, sourceLength: ["x": 2])
    wrongLengths.sourceLength["y"] = 3
    let plain = try json(cut.apply(to: edit))
    #expect(try json(cut.apply(to: edit, before: wrongPhotos)) == plain)
    #expect(try json(cut.apply(to: edit, before: wrongLengths)) == plain)
  }
}
#endif
