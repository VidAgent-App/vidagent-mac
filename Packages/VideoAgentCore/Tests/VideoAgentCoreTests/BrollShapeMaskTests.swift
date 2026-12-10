import Testing
import Foundation
import CoreImage
@testable import VideoAgentCore

/// The old B-roll's shapes as masks: Arch, Slant, Slant left, Torn and Blob, drawn as
/// Look.swift's shapeMask drew a B-roll's box, so an AI's B-roll in one moves onto the overlay lane looking the same.
/// Each is drawn on the whole picture (w 1, h 1), on ShapeMaskTests' 540 × 960 grey picture.
@Suite(.media) struct BrollShapeMaskTests {
  typealias T = ShapeMaskTests
  static func whole(_ kind: String, seed: Double? = nil) -> EditDocument.ShapeMask { EditDocument.ShapeMask(kind: kind, w: 1, h: 1, seed: seed) }

  @Test func archHasARoundTop() {
    let b = T.drawn(Self.whole("arch"), name: "broll-arch")
    #expect(T.off(b, 5, 5) && T.off(b, 534, 5), "the top corners are cut round")
    #expect(T.on(b, 270, 6), "the top of the arch is the picture's top")
    #expect(T.on(b, 5, 954) && T.on(b, 534, 954) && T.on(b, 5, 300), "straight sides down to the bottom")
  }

  @Test func slantLeansOneSideIn() {
    // 12 % of the width: 64.8 px in at the top (Slant: the right side; Slant left: the left side, at the bottom)
    let r = T.drawn(Self.whole("slant"), name: "broll-slant")
    #expect(T.off(r, 534, 5) && T.on(r, 534, 954) && T.on(r, 5, 5) && T.on(r, 5, 954))
    #expect(T.on(r, 460, 5) && T.off(r, 490, 5))
    let l = T.drawn(Self.whole("slantLeft"), name: "broll-slantLeft")
    #expect(T.off(l, 5, 954) && T.on(l, 5, 5) && T.on(l, 534, 5) && T.on(l, 534, 954))
  }

  @Test func tornTearsTheSameWayForTheSameSeed() {
    let a = T.drawn(Self.whole("torn", seed: 13711), name: "broll-torn")
    #expect(T.on(a, 270, 480))
    #expect(a == T.drawn(Self.whole("torn", seed: 13711)), "the same seed: the same tear")
    #expect(a != T.drawn(Self.whole("torn", seed: 42)), "another seed: another tear")
    // its edges wander in and out: part of the row just inside the top edge shows, part doesn't
    let shown = (0..<T.w).filter { T.shows(a, $0, 3) > 0.5 }.count
    #expect(shown > T.w / 20 && shown < T.w * 19 / 20, "\(shown) of \(T.w)")
  }

  @Test func blobWobblesBySeed() {
    let a = T.drawn(Self.whole("blob", seed: 7256), name: "broll-blob")
    #expect(T.on(a, 270, 480) && T.off(a, 5, 5) && T.off(a, 534, 954))
    #expect(a == T.drawn(Self.whole("blob", seed: 7256)) && a != T.drawn(Self.whole("blob", seed: 3)))
  }

  @Test func theyAreSavedWithTheirSeedAndArentMaskTiles() throws {
    let edit: [String: Any] = ["format": ["width": 1080, "height": 1920, "fps": 30], "pieces": [["clip": "a", "in": 0, "out": 4]],
      "clipOverlays": [["clip": "b", "in": 0, "out": 2, "from": 0, "x": 0.5, "y": 0.5, "size": 0.84,
                        "mask": ["kind": "torn", "x": 0, "y": 0, "w": 1, "h": 1, "seed": 13711]]]]
    let cut = TimelineCut(edit: edit, sourceLength: ["a": 10, "b": 10])
    #expect(cut.clipOverlays.first?.mask == EditDocument.ShapeMask(kind: "torn", w: 1, h: 1, seed: 13711))
    let saved = try #require(((cut.apply(to: edit)["clipOverlays"] as? [[String: Any]])?.first)?["mask"] as? [String: Any])
    #expect(saved["kind"] as? String == "torn" && (saved["seed"] as? NSNumber)?.doubleValue == 13711, "\(saved)")
    // a seed is a whole number and only Torn's and Blob's; going from one to the other keeps it
    #expect(ShapeMasks.tidy(EditDocument.ShapeMask(kind: "arch", seed: 5))?.seed == nil)
    #expect(ShapeMasks.tidy(EditDocument.ShapeMask(kind: "blob", seed: 2.5))?.seed == 3)
    #expect(ShapeMasks.made(.blob, aspect: 9.0 / 16.0, from: Self.whole("torn", seed: 9)).seed == 9)
    #expect(ShapeMasks.made(.circle, aspect: 9.0 / 16.0, from: Self.whole("torn", seed: 9)).seed == nil)
    #expect(ShapeMasks.Kind.tiles(showing: nil) == ShapeMasks.Kind.picked)
    #expect(ShapeMasks.Kind.tiles(showing: .heart) == ShapeMasks.Kind.picked)
    #expect(ShapeMasks.Kind.tiles(showing: .torn) == ShapeMasks.Kind.picked + [.torn])
    #expect(ShapeMasks.Kind.allCases.filter(\.fromBroll) == [.arch, .slant, .slantLeft, .torn, .blob])
  }
}
