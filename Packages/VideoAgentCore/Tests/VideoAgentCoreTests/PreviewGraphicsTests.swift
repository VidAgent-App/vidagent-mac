import Testing
import Foundation
@testable import VideoAgentCore

// The timeline editor's preview draws the edit's graphics (its motion items other than captions), moved with the cut
// as their blocks are, so each is where a save puts it (TimelineCut.graphicsMotion, previewMotion).

/// Two pieces of clip A (0–4 and 6–10) and one of B (2–5): 11 s. Three graphic blocks with their motion items, as a
/// save writes them (an item's start and length are its block's from and to): one on the first piece (1–3), one
/// from 5 s to 9 s, one from 8 s to the end; a title drawn behind the person, and one caption.
private func graphicEdit() -> [String: Any] {
  func graphic(_ id: String, _ from: Double, _ to: Double, behind: Bool = false) -> (block: [String: Any], item: [String: Any]) {
    var item: [String: Any] = ["id": id, "type": "graphic", "start": from, "duration": to - from, "track": 10,
                               "box": ["x": 25, "y": 241, "w": 309.6, "h": 158.6], "src": ["block": id],
                               "fields": ["template": "big-stat", "values": ["value": "41%"], "speed": 1]]
    if behind { item["behind"] = true }
    return (["id": id, "type": "graphic", "template": "big-stat", "from": from, "to": to, "fields": ["value": "41%"]], item)
  }
  let g = [graphic("b_one", 1, 3), graphic("b_two", 5, 9), graphic("b_end", 8, 11), graphic("b_behind", 6, 7, behind: true)]
  let caption: [String: Any] = ["id": "cap:A:6.000", "type": "caption", "start": 5.0, "duration": 1.0, "track": 100,
                                "fields": ["style": "hype", "words": [["w": "hi", "a": 0.0, "b": 0.5]]]]
  return [
    "pieces": [["clip": "A", "in": 0.0, "out": 4.0], ["clip": "A", "in": 6.0, "out": 10.0], ["clip": "B", "in": 2.0, "out": 5.0]],
    "blocks": g.map(\.block),
    "motion": ["v": 1, "core": 1, "width": 1080, "height": 1920, "fps": 30, "duration": 11.0, "items": g.map(\.item) + [caption]],
  ]
}

private func ids(_ items: [[String: Any]]) -> [String] { items.map { $0["id"] as! String } }

@Test func previewGraphicsMoveWithTheCutAsTheirBlocksDo() {
  let e = graphicEdit()
  let opened = TimelineCut(edit: e)
  // as opened: every graphic where it was made, the caption and the one behind the person left out
  let same = opened.graphicsMotion(e["motion"] as? [String: Any], from: opened)
  #expect(ids(same) == ["b_one", "b_two", "b_end"])
  #expect(same.map { $0["start"] as! Double } == [1, 5, 8] && same.map { $0["duration"] as! Double } == [2, 4, 3])
  // the first piece deleted: its graphic goes, the rest come 4 s earlier keeping their length (the last cut short at
  // the new end of the video only if it ran past it)
  var cut = opened
  _ = cut.delete(0)
  let moved = cut.graphicsMotion(e["motion"] as? [String: Any], from: opened)
  #expect(ids(moved) == ["b_two", "b_end"])
  #expect(moved.map { $0["start"] as! Double } == [1, 4] && moved.map { $0["duration"] as! Double } == [4, 3])
  // the same times the cut gives their blocks, which the saved video's items are derived from
  let blocks = cut.apply(to: e)["blocks"] as! [[String: Any]]
  for it in moved {
    let b = blocks.first { $0["id"] as? String == it["id"] as? String }!
    #expect(b["from"] as? Double == it["start"] as? Double)
    #expect(TimelineCut.round((b["to"] as! Double) - (b["from"] as! Double)) == it["duration"] as? Double)
  }
  // an offline save keeps the one behind the person too, moved the same way (6 s on the second piece: 2 s)
  let all = cut.graphicsMotion(e["motion"] as? [String: Any], from: opened, behind: true)
  #expect(ids(all) == ["b_two", "b_end", "b_behind"] && all.last?["start"] as? Double == 2)
  // the last piece deleted: its graphic goes, and the one that ran into it is cut short at the new end (8 s)
  var trimmed = opened
  _ = trimmed.delete(2)
  let short = trimmed.graphicsMotion(e["motion"] as? [String: Any], from: opened)
  #expect(ids(short) == ["b_one", "b_two"])
  #expect(short.map { $0["start"] as! Double } == [1, 5] && short.map { $0["duration"] as! Double } == [2, 3])
  let kept = trimmed.apply(to: e)["blocks"] as! [[String: Any]]
  #expect(kept.first { $0["id"] as? String == "b_two" }?["to"] as? Double == 8)
}

@Test func previewMotionPutsGraphicsUnderTheCaptions() {
  let e = graphicEdit()
  let opened = TimelineCut(edit: e)
  var cut = opened
  _ = cut.delete(0)
  let captions = cut.captionMotion(e["motion"] as? [String: Any], from: opened)
  let m = cut.previewMotion(e["motion"] as? [String: Any], captions: captions, from: opened)!
  #expect(ids(m["items"] as! [[String: Any]]) == ["b_two", "b_end", "cap:A:6.000"])
  #expect(m["duration"] as? Double == cut.duration && m["core"] as? Int == 1 && m["width"] as? Int == 1080)
  // graphics alone (no captions): the edit's own document, retimed
  let alone = cut.previewMotion(e["motion"] as? [String: Any], captions: nil, from: opened)!
  #expect(ids(alone["items"] as! [[String: Any]]) == ["b_two", "b_end"])
}

@Test func anEditWithoutGraphicsPreviewsItsCaptionsAsBefore() {
  var e = graphicEdit()
  var motion = e["motion"] as! [String: Any]
  motion["items"] = (motion["items"] as! [[String: Any]]).filter { $0["type"] as? String == "caption" }
  e["motion"] = motion
  let opened = TimelineCut(edit: e)
  let captions = opened.captionMotion(motion, from: opened)
  let m = opened.previewMotion(motion, captions: captions, from: opened)
  #expect(NSDictionary(dictionary: m ?? [:]).isEqual(to: captions ?? [:]))
  #expect(opened.previewMotion(nil, captions: nil, from: opened) == nil)
  #expect(opened.graphicsMotion(nil, from: opened).isEmpty)
}

/// A custom graphic (one of the person's own templates, save_graphic) is drawn from the edit's motion `library`. The
/// captions made on the device come in a document of their own with no library (CaptionDeriver runs deriveMotion without
/// the person's templates), so the preview's document keeps the edit's library, and anything else of the edit's
/// document the captions' lacks.
@Test func previewMotionKeepsTheCustomGraphicsLibraryBesideDeviceCaptions() {
  var e = graphicEdit()
  var motion = e["motion"] as! [String: Any]
  var items = motion["items"] as! [[String: Any]]
  items[0]["fields"] = ["template": "u:green-tag", "values": ["word": "GO"], "speed": 1]
  motion["items"] = items
  let template: [String: Any] = ["id": "u:green-tag", "name": "Green tag", "seconds": 1.5, "width": 600, "height": 300,
                                 "html": "<div class=\"tag\">{{word}}</div>", "draw": "el.style.opacity = 1;"]
  motion["library"] = ["u:green-tag": template]
  motion["theme"] = ["accent": "#00FF66"]                 // (a part of the edit's document the captions' doesn't have)
  e["motion"] = motion
  let opened = TimelineCut(edit: e)
  // the device's captions: their own header, an empty library of their own, and a caption
  let device: [String: Any] = ["v": 1, "core": 1, "width": 1080, "height": 1920, "fps": 30, "duration": 11.0, "library": [String: Any](),
                               "items": [["id": "cap:A:0.500", "type": "caption", "start": 0.5, "duration": 1.0, "fields": ["style": "hype"]]]]
  let m = opened.previewMotion(motion, captions: device, from: opened)!
  #expect(ids(m["items"] as! [[String: Any]]) == ["b_one", "b_two", "b_end", "cap:A:0.500"])
  let library = m["library"] as? [String: Any]
  #expect(library?.keys.sorted() == ["u:green-tag"])
  let drawn = library?["u:green-tag"] as? [String: Any] ?? [:]
  #expect(NSDictionary(dictionary: drawn).isEqual(to: template))
  #expect((m["theme"] as? [String: String]) == ["accent": "#00FF66"])
  #expect(m["fps"] as? Int == 30 && m["width"] as? Int == 1080)
  // the captions' own entries win where both have one
  var both = device
  both["library"] = ["u:green-tag": ["id": "u:green-tag", "name": "Captions' copy"]]
  let kept = opened.previewMotion(motion, captions: both, from: opened)!
  #expect(((kept["library"] as? [String: Any])?["u:green-tag"] as? [String: Any])?["name"] as? String == "Captions' copy")
}
