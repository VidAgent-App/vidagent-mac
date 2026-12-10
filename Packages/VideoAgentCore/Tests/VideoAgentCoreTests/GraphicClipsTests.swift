import XCTest
@testable import VideoAgentCore

final class GraphicClipsTests: XCTestCase {
  func testGraphicClipCodableAndLocalClock() throws {
    let html = #"<div data-composition-id="main"></div><script>function seek(t){}</script>"#
    let json = """
    {
      "version": 1,
      "format": {"width": 1080, "height": 1920, "fps": 30},
      "pieces": [{"clip": "c1", "in": 0, "out": 6}],
      "graphicClips": [
        {
          "id": "gc-intro",
          "name": "Intro burst",
          "from": 1.0,
          "to": 4.0,
          "srcIn": 0.5,
          "x": 0.5,
          "y": 0.4,
          "size": 0.8,
          "rotate": 12,
          "opacity": 0.9,
          "blend": "screen",
          "layer": 2,
          "html": \(String(data: try JSONEncoder().encode(html), encoding: .utf8)!)
        }
      ]
    }
    """
    let doc = try JSONDecoder().decode(EditDocument.self, from: Data(json.utf8))
    XCTAssertEqual(doc.graphicClips.count, 1)
    XCTAssertTrue(doc.hasHTMLGraphics)
    XCTAssertTrue(doc.layered)

    let g = doc.graphicClips[0]
    XCTAssertEqual(g.displayName, "Intro burst")
    XCTAssertEqual(g.localTime(at: 1.0), 0.5, accuracy: 1e-6)
    XCTAssertEqual(g.localTime(at: 2.25), 1.75, accuracy: 1e-6)
    let p = g.placed(at: 2.0)
    XCTAssertEqual(p.x, 0.5, accuracy: 1e-6)
    XCTAssertEqual(p.y, 0.4, accuracy: 1e-6)
    XCTAssertEqual(p.size, 0.8, accuracy: 1e-6)
    XCTAssertEqual(p.rotate, 12, accuracy: 1e-6)
    XCTAssertEqual(p.opacity, 0.9, accuracy: 1e-6)
  }

  func testTimelineCutGraphicClipOperationsAdvanceSrcIn() throws {
    let edit: [String: Any] = [
      "version": 1,
      "format": ["width": 1080, "height": 1920, "fps": 30],
      "pieces": [["clip": "c1", "in": 0.0, "out": 10.0]],
      "graphicClips": [[
        "id": "g1",
        "name": "Chart",
        "from": 1.0,
        "to": 5.0,
        "html": "<div data-composition-id=\"main\"></div><script>function seek(t){}</script>"
      ]]
    ]
    var cut = TimelineCut(edit: edit, photos: [], sourceLength: ["c1": 10.0])
    XCTAssertEqual(cut.graphicClips.count, 1)

    // Left-trim from 1.0 -> 2.25 advances srcIn to 1.25
    cut.trimGraphicClipStart(0, to: 2.25)
    XCTAssertEqual(cut.graphicClips[0].from, 2.25, accuracy: 0.01)
    XCTAssertEqual(cut.graphicClips[0].srcIn ?? 0, 1.25, accuracy: 0.01)

    // Split at 3.5 -> left [2.25..3.5] srcIn=1.25, right [3.5..5.0] srcIn=2.5
    let rightIdx = try XCTUnwrap(cut.splitGraphicClip(0, at: 3.5))
    XCTAssertEqual(cut.graphicClips.count, 2)
    XCTAssertEqual(cut.graphicClips[0].to, 3.5, accuracy: 0.01)
    XCTAssertEqual(cut.graphicClips[rightIdx].from, 3.5, accuracy: 0.01)
    XCTAssertEqual(cut.graphicClips[rightIdx].srcIn ?? 0, 2.5, accuracy: 0.01)

    // Move right half to 6.0 preserves length (1.5s) and srcIn (2.5s)
    cut.moveGraphicClip(rightIdx, to: 6.0)
    XCTAssertEqual(cut.graphicClips[rightIdx].from, 6.0, accuracy: 0.01)
    XCTAssertEqual(cut.graphicClips[rightIdx].to, 7.5, accuracy: 0.01)
    XCTAssertEqual(cut.graphicClips[rightIdx].srcIn ?? 0, 2.5, accuracy: 0.01)

    // Disable & duplicate & delete
    cut.setGraphicClipDisabled(rightIdx, true)
    XCTAssertEqual(cut.graphicClips[rightIdx].disabled, true)
    let dupIdx = try XCTUnwrap(cut.duplicateGraphicClip(0))
    XCTAssertEqual(cut.graphicClips.count, 3)
    XCTAssertTrue(cut.deleteGraphicClip(dupIdx))
    XCTAssertEqual(cut.graphicClips.count, 2)

    // Round-trip through apply(to:)
    let applied = cut.apply(to: edit)
    let saved = try XCTUnwrap(applied["graphicClips"] as? [[String: Any]])
    XCTAssertEqual(saved.count, 2)
  }

  func testGraphicClipLayerOrdering() {
    let order = LayerOrder.merged(
      overlays: [nil],
      texts: [2],
      stickers: [],
      captions: .some(nil),
      effects: [],
      graphics: [1]
    )
    // Graphic clip at layer 1 renders BEHIND text at layer 2
    guard let gPos = order.firstIndex(of: .graphicClip(0)),
          let tPos = order.firstIndex(of: .text(0)) else {
      return XCTFail("Expected both graphicClip and text in drawn order: \(order)")
    }
    XCTAssertLessThan(gPos, tPos)
  }

  /// A card, chips, lower third, phone, piece or title moved onto the Graphics lane keeps its
  /// `block` through the editor: decoded, saved, moved, split and saved again, its block is the same (an app that drops
  /// it would lose the graphic when it saves). Named by its block on the lane when it has no name.
  func testBlockClipKeepsItsBlock() throws {
    let card: [String: Any] = ["type": "card", "title": "Ingredients", "tone": "bad", "top": 1080,
                               "items": [["text": "Seed oils", "mark": "bad", "at": 1.4], "Salt"], "image": ["clip": "c1", "t": 0]]
    let edit: [String: Any] = [
      "version": 1,
      "format": ["width": 1080, "height": 1920, "fps": 30],
      "pieces": [["clip": "c1", "in": 0.0, "out": 10.0]],
      "graphicClips": [["id": "b_card", "from": 1.0, "to": 5.0, "block": card],
                       ["id": "b_title", "name": "Hook", "from": 6.0, "to": 7.0, "block": ["type": "styleText", "kind": "titleCard", "text": "HI", "look": ["behind": true]]]]
    ]
    var cut = TimelineCut(edit: edit, photos: [], sourceLength: ["c1": 10.0])
    XCTAssertEqual(cut.graphicClips.map(\.blockType), ["card", "styleText"])
    XCTAssertEqual(cut.graphicClips.map(\.displayName), ["Card", "Hook"])
    XCTAssertTrue(cut.graphicClips[0].isBlock)
    XCTAssertFalse(cut.graphicClips[0].isHTML)
    XCTAssertFalse(cut.graphicClips[0].isTemplate)
    let want = try JSONSerialization.jsonObject(with: JSONSerialization.data(withJSONObject: card, options: [.sortedKeys])) as? NSDictionary

    cut.moveGraphicClip(0, to: 2.0)
    let right = try XCTUnwrap(cut.splitGraphicClip(0, at: 4.0))
    let saved = try XCTUnwrap(cut.apply(to: edit)["graphicClips"] as? [[String: Any]])
    XCTAssertEqual(saved.count, 3)
    for i in [0, right] { XCTAssertEqual(saved[i]["block"] as? NSDictionary, want, "the block as it was, on both halves") }
    XCTAssertEqual(saved[right]["srcIn"] as? Double ?? 0, 2.0, accuracy: 0.001)
    XCTAssertEqual(((saved[2]["block"] as? [String: Any])?["look"] as? [String: Any])?["behind"] as? Bool, true)

    // decoded by the renderer's document too, the same block (and no template or HTML of its own)
    let data = try JSONSerialization.data(withJSONObject: cut.apply(to: edit))
    let doc = try JSONDecoder().decode(EditDocument.self, from: data)
    XCTAssertEqual(doc.graphicClips.map(\.blockType), ["card", "card", "styleText"])
    XCTAssertFalse(doc.hasHTMLGraphics)
    // a block of a type the runtime doesn't draw as a clip isn't one
    XCTAssertNil(EditDocument.GraphicClip(from: 0, to: 1, block: ["type": .string("graphic")]).blockType)
    XCTAssertNil(EditDocument.GraphicClip(from: 0, to: 1, template: "big-stat", block: ["type": .string("card")]).blockType)
  }
}
