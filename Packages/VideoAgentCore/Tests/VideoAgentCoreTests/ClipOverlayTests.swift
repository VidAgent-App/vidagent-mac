import Testing
import Foundation
import CoreImage
@testable import VideoAgentCore

/// Two pieces of clip A (0–4 and 6–10) and one of B (2–5): 11 s, 1080 × 1920.
private func edit() -> [String: Any] {
  [
    "format": ["width": 1080, "height": 1920, "fps": 30],
    "pieces": [
      ["clip": "A", "in": 0.0, "out": 4.0],
      ["clip": "A", "in": 6.0, "out": 10.0],
      ["clip": "B", "in": 2.0, "out": 5.0],
    ],
  ]
}

@Test func anOverlayIsAClipOnItsOwnLaneSavedInTheEdit() throws {
  var e = edit()
  var cut = TimelineCut(edit: e, photos: ["P"])
  // a 10 s video the video's own shape, at 2 s: whole, in the middle, a little smaller than the frame
  let iMade = cut.addClipOverlay("V", length: 10, photo: false, aspect: 9.0 / 16, at: 2)
  let i = try #require(iMade)
  var o = cut.clipOverlays[i]
  #expect(o.a == 0 && o.b == 10 && o.from == 2 && o.to == 12)
  #expect(cut.duration == 11 && cut.videoLength == 12)
  #expect(o.x == 0.5 && o.y == 0.5 && o.size == 0.94 && !o.photo)
  // a wide clip in a tall video is as wide; a tall one in a wide video has its height inside the same share
  var wide = TimelineCut(edit: ["format": ["width": 1920, "height": 1080], "pieces": [["clip": "A", "in": 0.0, "out": 4.0]]])
  let wMade = wide.addClipOverlay("V", length: 3, photo: false, aspect: 9.0 / 16, at: 0)
  let w = try #require(wMade)
  #expect(abs(wide.clipOverlays[w].size - 0.94 * (9.0 / 16) / (16.0 / 9)) < 0.0001)
  // a photo shows for the seconds asked
  let pMade = cut.addClipOverlay("P", length: 3, photo: true, aspect: 1, at: 1)
  let p = try #require(pMade)
  #expect(cut.clipOverlays[p].a == 0 && cut.clipOverlays[p].b == 3 && cut.clipOverlays[p].photo)
  // no later than the video's end, and nothing on a video with no clips
  let late = cut.addClipOverlay("V", length: 10, photo: false, at: 30)
  #expect(late.map { cut.clipOverlays[$0].from } == 12)
  cut.deleteClipOverlay(cut.clipOverlays.count - 1)
  var none = TimelineCut(edit: [:])
  let nothing = none.addClipOverlay("V", length: 10, photo: false, at: 0)
  #expect(nothing == nil)

  cut.placeClipOverlay(i, x: 0.3, y: 0.7, size: 0.5, rotate: 12)
  cut.setClipOverlayVolume(i, 0.5)
  let saved = cut.apply(to: e)
  e = saved
  let list = try #require(saved["clipOverlays"] as? [[String: Any]])
  #expect(list.count == 2)
  let d = list[0]
  #expect(d["clip"] as? String == "V" && d["in"] as? Double == 0 && d["out"] as? Double == 10 && d["from"] as? Double == 2)
  #expect(d["x"] as? Double == 0.3 && d["y"] as? Double == 0.7 && d["size"] as? Double == 0.5 && d["rotate"] as? Double == 12)
  #expect(d["gainDb"] as? Double == -6)
  // it reads back the same, and the render's document reads it
  let back = TimelineCut(edit: e, photos: ["P"], sourceLength: ["V": 10])
  o = back.clipOverlays[0]
  #expect(o.clip == "V" && o.b == 10 && o.size == 0.5 && o.rotate == 12 && abs(back.clipOverlayVolume(0) - 0.5) < 0.01)
  #expect(back.clipOverlays[1].photo)
  #expect(back.apply(to: e)["clipOverlays"] as? [[String: Any]] != nil)
  let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: e))
  #expect(doc.clipOverlays.count == 2 && doc.clipOverlays[0].clip == "V" && doc.clipOverlays[0].to == 12 && doc.clipOverlays[0].valid)
  #expect(doc.mainDuration == 11 && doc.duration == 12, "the saved video runs on with it")
  #expect(doc.clipOverlays[0].audible)
  // a field another build wrote on it survives a save here
  var extra = e
  var withMore = list; withMore[0]["somethingNewer"] = "kept"
  extra["clipOverlays"] = withMore
  var again = TimelineCut(edit: extra, photos: ["P"], sourceLength: ["V": 10])
  again.moveClipOverlay(0, to: 1)
  #expect(((again.apply(to: extra)["clipOverlays"] as? [[String: Any]])?[0]["somethingNewer"] as? String) == "kept")
  // the last one deleted: the edit has no list
  var gone = TimelineCut(edit: e, photos: ["P"])
  gone.deleteClipOverlay(1); gone.deleteClipOverlay(0)
  #expect(gone.apply(to: e)["clipOverlays"] == nil)
}

@Test func anOverlayMovesTrimsAndSplitsOnItsLane() throws {
  var cut = TimelineCut(edit: edit(), photos: ["P"])
  let iMade = cut.addClipOverlay("V", length: 6, photo: false, at: 2)
  let i = try #require(iMade)            // 2–8, footage 0–6
  // Slid along the lane, whole, never before the start; past the main track's end, as far as where the video ends
  // without it
  cut.moveClipOverlay(i, to: 4)
  #expect(cut.clipOverlays[i].from == 4 && cut.clipOverlays[i].to == 10 && cut.clipOverlays[i].a == 0)
  cut.moveClipOverlay(i, to: 99)
  #expect(cut.clipOverlays[i].from == 11 && cut.clipOverlays[i].to == 17 && cut.videoLength == 17)
  cut.moveClipOverlay(i, to: -3)
  #expect(cut.clipOverlays[i].from == 0)
  cut.moveClipOverlay(i, to: 2)
  // its start dragged later plays less of its start; its end holds still
  cut.trimClipOverlayStart(i, to: 3.5)
  #expect(cut.clipOverlays[i].from == 3.5 && cut.clipOverlays[i].a == 1.5 && cut.clipOverlays[i].to == 8)
  // dragged back out, no further than its footage's first frame
  cut.trimClipOverlayStart(i, to: 0)
  #expect(cut.clipOverlays[i].from == 2 && cut.clipOverlays[i].a == 0 && cut.clipOverlays[i].to == 8)
  // its end dragged in, then out no further than its footage goes (6 s), then never shorter than the shortest
  cut.trimClipOverlayEnd(i, to: 5)
  #expect(cut.clipOverlays[i].b == 3 && cut.clipOverlays[i].to == 5)
  cut.trimClipOverlayEnd(i, to: 20)
  #expect(cut.clipOverlays[i].b == 6 && cut.clipOverlays[i].to == 8)
  cut.trimClipOverlayEnd(i, to: 0)
  #expect(abs(cut.clipOverlays[i].length - 1.0 / 30) < 0.0011, "as short as a frame")
  cut.trimClipOverlayEnd(i, to: 8)
  // cut in two at 5 s: the halves play on from each other, the right one straight after the left
  let rMade = cut.splitClipOverlay(i, at: 5)
  let r = try #require(rMade)
  #expect(r == i + 1 && cut.clipOverlays.count == 2)
  #expect(cut.clipOverlays[i].from == 2 && cut.clipOverlays[i].b == 3 && cut.clipOverlays[r].from == 5 && cut.clipOverlays[r].a == 3 && cut.clipOverlays[r].b == 6)
  let sliver = cut.splitClipOverlay(i, at: 2.01), off = cut.splitClipOverlay(i, at: 9)        // a sliver (under half a frame), and off it
  #expect(sliver == nil && off == nil)
  // a photo's start goes back as far as the video's, and its end as far as it's dragged (past the main track's end)
  let pMade = cut.addClipOverlay("P", length: 3, photo: true, at: 4)
  let p = try #require(pMade)
  cut.trimClipOverlayStart(p, to: 0)
  #expect(cut.clipOverlays[p].from == 0 && cut.clipOverlays[p].length == 7)
  cut.trimClipOverlayEnd(p, to: 20)
  #expect(cut.clipOverlays[p].to == 20 && cut.videoLength == 20)
  let qMade = cut.splitClipOverlay(p, at: 4)
  let q = try #require(qMade)
  #expect(cut.clipOverlays[p].length == 4 && cut.clipOverlays[q].from == 4 && cut.clipOverlays[q].a == 0 && cut.clipOverlays[q].length == 16)
  // rows: one over another goes down a row; the one in front is found first
  #expect(cut.clipOverlayRows == [0, 0, 1, 1])
  #expect(cut.clipOverlay(at: 3) == p && cut.clipOverlay(at: 3, row: 0) == i && cut.clipOverlay(at: 10.5, row: 0) == nil)
  // volume: 100 % is nothing saved, 0 mutes
  cut.setClipOverlayVolume(i, 1)
  #expect(cut.clipOverlays[i].gainDb == nil && cut.clipOverlayVolume(i) == 1)
  cut.setClipOverlayVolume(i, 0)
  #expect(cut.clipOverlays[i].gainDb == TimelineCut.muted && cut.clipOverlayVolume(i) == 0 && cut.clipOverlay(i)?.audible == false)
  cut.setClipOverlayVolume(i, 2)
  #expect(abs(cut.clipOverlayVolume(i) - 2) < 0.01)
}

@Test func anOverlayStaysOnItsFootageAsTheClipsChange() throws {
  // on the second clip (4–8) from 5 to 7
  var cut = TimelineCut(edit: edit())
  let iMade = cut.addClipOverlay("V", length: 2, photo: false, at: 5)
  let i = try #require(iMade)
  // the clip before it deleted: it comes 4 s earlier with its clip
  var earlier = cut
  let cutBefore = earlier.delete(0)
  #expect(cutBefore)
  #expect(earlier.clipOverlays[i].from == 1 && earlier.clipOverlays[i].length == 2)
  // its own clip deleted: it goes
  var gone = cut
  let cutOwn = gone.delete(1)
  #expect(cutOwn)
  #expect(gone.clipOverlays.isEmpty)
  // the clips reordered: it rides with its clip (the last clip moved to the front: 3 s later)
  var moved = cut
  let reordered = moved.move(2, to: 0)
  #expect(reordered)
  #expect(moved.clipOverlays[i].from == 8)
  var short = TimelineCut(edit: edit())
  let jMade = short.addClipOverlay("V", length: 5, photo: false, at: 9)
  let j = try #require(jMade)          // 9–14, past the 11 s main track
  #expect(short.clipOverlays[j].length == 5 && short.videoLength == 14)
  short.trimEnd(2, to: 3.5)                                                                // the last clip now ends at 9.5
  #expect(short.duration == 9.5 && short.clipOverlays[j].from == 9 && short.clipOverlays[j].length == 5 && short.videoLength == 14)
  // undo is the cut before: nothing of the overlay was touched in it
  #expect(cut.clipOverlays[i].from == 5)
  // the video's shape changed: its width stays the same share of the shorter side
  var shaped = cut
  shaped.placeClipOverlay(i, x: 0.25, y: 0.75, size: 0.5, rotate: 0)
  shaped.setShape(.init(width: 1920, height: 1080))
  #expect(shaped.clipOverlays[i].x == 0.25 && shaped.clipOverlays[i].y == 0.75)
  #expect(abs(shaped.clipOverlays[i].size - 0.5 * 1080 / 1920) < 0.0001)
}

@Test func anOverlayAddedAtTheVideosEndRunsOnPastIt() throws {
  var cut = TimelineCut(edit: edit())                                            // 11 s
  let made = cut.addClipOverlay("V", length: 6, photo: false, at: 11)
  let i = try #require(made)
  #expect(cut.clipOverlays[i].from == 11 && cut.clipOverlays[i].length == 6 && cut.videoLength == 17)
  // one shorter than a second too
  let short = cut.addClipOverlay("S", length: 0.4, photo: false, at: 11)
  let j = try #require(short)
  #expect(cut.clipOverlays[j].from == 11 && abs(cut.clipOverlays[j].length - 0.4) < 1e-9)
  // with room, it starts at the playhead as before
  let roomy = cut.addClipOverlay("V", length: 6, photo: false, at: 3)
  let k = try #require(roomy)
  #expect(cut.clipOverlays[k].from == 3 && cut.clipOverlays[k].length == 6)
}

@Test func whatAnotherBuildWroteIsReadAsTheEditorKeepsIt() {
  // a photo given a footage start (a hand-written edit can have one): it has no footage to start into, so it shows
  // from 0 for as long, and trims as any photo; a size past what the box allows is brought back
  var e = edit()
  e["clipOverlays"] = [["clip": "P", "in": 1.0, "out": 3.0, "from": 2.0, "x": 0.5, "y": 0.5, "size": 60.0]]
  var cut = TimelineCut(edit: e, photos: ["P"])
  #expect(cut.clipOverlays[0].a == 0 && cut.clipOverlays[0].b == 2 && cut.clipOverlays[0].to == 4 && cut.clipOverlays[0].size == TimelineCut.largestZoom)
  cut.trimClipOverlayStart(0, to: 3)
  #expect(cut.clipOverlays[0].from == 3 && cut.clipOverlays[0].to == 4)
  // the shape changed to one where it would be wider than the box allows: held at the most
  var wide = TimelineCut(edit: ["format": ["width": 1920, "height": 1080], "pieces": [["clip": "A", "in": 0.0, "out": 4.0]]])
  let made = wide.addClipOverlay("V", length: 3, photo: false, aspect: 16.0 / 9, at: 0)
  wide.placeClipOverlay(made!, x: 0.5, y: 0.5, size: 40, rotate: 0)
  wide.setShape(.init(width: 1080, height: 1920))
  #expect(wide.clipOverlays[0].size == TimelineCut.largestZoom)
  // what the editor writes at its shortest passes its own reading back
  var tight = TimelineCut(edit: edit(), sourceLength: ["V": 10])
  let t = tight.addClipOverlay("V", length: 10, photo: false, at: 0)
  tight.trimClipOverlayStart(t!, to: 99)
  let saved = tight.apply(to: edit())
  let d = (saved["clipOverlays"] as? [[String: Any]])?.first
  #expect(d?["out"] as? Double == 10 && abs((10 - ((d?["in"] as? Double) ?? 0)) - 1.0 / 30) < 0.0011, "\(String(describing: d))")
  #expect(TimelineCut(edit: saved, sourceLength: ["V": 10]).clipOverlays.count == 1)
}

@Test func anOverlaysBlendIsKeptInTheEdit() throws {
  var e = edit()
  var cut = TimelineCut(edit: e)
  let made = cut.addClipOverlay("V", length: 6, photo: false, at: 2)
  let i = try #require(made)
  #expect(cut.clipOverlays[i].blend == nil && cut.clipOverlayBlend(i) == nil)
  cut.setClipOverlayBlend(i, .screen)
  cut.setClipOverlayOpacity(i, 0.18)
  #expect(cut.clipOverlayBlend(i) == .screen && cut.clipOverlays[i].opacity == 0.18)
  e = cut.apply(to: e)
  let d = (e["clipOverlays"] as? [[String: Any]])?.first
  #expect(d?["blend"] as? String == "screen" && d?["opacity"] as? Double == 0.18)
  // read back, and the render's document reads it
  var back = TimelineCut(edit: e, sourceLength: ["V": 6])
  #expect(back.clipOverlayBlend(0) == .screen && back.clipOverlay(0)?.blend == "screen")
  let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: e))
  #expect(doc.clipOverlays[0].blend == "screen" && doc.clipOverlays[0].opacity == 0.18)
  // a split's halves both keep it
  let right = back.splitClipOverlay(0, at: 4)
  #expect(right != nil && back.clipOverlayBlend(0) == .screen && back.clipOverlayBlend(1) == .screen)
  // none again is nothing saved, and full strength is nothing saved
  back.setClipOverlayBlend(0, nil)
  back.setClipOverlayOpacity(0, 1)
  let plain = (back.apply(to: e)["clipOverlays"] as? [[String: Any]])?.first
  #expect(plain?["blend"] == nil && plain?["opacity"] == nil)
  // the strength stays in 0…1
  back.setClipOverlayOpacity(0, -3)
  #expect(back.clipOverlays[0].opacity == 0)
  back.setClipOverlayOpacity(0, 9)
  #expect(back.clipOverlays[0].opacity == nil)
  // a mode a newer build wrote is kept as it is through a save here, and drawn plain
  var newer = e
  newer["clipOverlays"] = [["clip": "V", "in": 0.0, "out": 3.0, "from": 1.0, "x": 0.5, "y": 0.5, "size": 0.5, "blend": "vividLight"]]
  var unknown = TimelineCut(edit: newer, sourceLength: ["V": 6])
  #expect(unknown.clipOverlays[0].blend == "vividLight" && unknown.clipOverlayBlend(0) == nil)
  unknown.moveClipOverlay(0, to: 2)
  #expect(((unknown.apply(to: newer)["clipOverlays"] as? [[String: Any]])?.first?["blend"] as? String) == "vividLight")
  // every mode has a name the panel shows and a filter Core Image has
  for b in EditDocument.OverlayBlend.allCases {
    #expect(!b.title.isEmpty && CIFilter(name: b.filter) != nil, "\(b.rawValue) has no filter")
  }
  #expect(EditDocument.OverlayBlend(rawValue: "difference")?.filter == "CIDifferenceBlendMode")
}

@Test func differenceBlendInvertsTextAgainstBackground() throws {
  let red = CIImage(color: CIColor(red: 0.9, green: 0.1, blue: 0.1)).cropped(to: CGRect(x: 0, y: 0, width: 640, height: 360))
  var block = EditDocument.TextBlock(lines: ["INVERT"], size: 120, top: 100, from: 0, to: 3)
  block.style = "plain"; block.color = "#ffffff"; block.blend = "difference"
  var doc = EditDocument()
  doc.format.width = 640; doc.format.height = 360; doc.format.fps = 30
  doc.texts = [block]
  let renderer = Renderer(doc, media: [:])
  let out = renderer.drawnText(0, over: red, t: 1.5, scale: 1)
  let ctx = CIContext()
  var px = [UInt8](repeating: 0, count: 640 * 360 * 4)
  ctx.render(out, toBitmap: &px, rowBytes: 640 * 4, bounds: CGRect(x: 0, y: 0, width: 640, height: 360), format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
  // White text with Difference over bright red (R~230, G~25, B~25) produces cyan letters (R low, G high, B high).
  var cyanPixels = 0
  for i in stride(from: 0, to: px.count, by: 4) {
    if px[i] < 100 && px[i + 1] > 180 && px[i + 2] > 180 { cyanPixels += 1 }
  }
  #expect(cyanPixels > 500, "Difference text should invert bright red into cyan pixels, got \(cyanPixels)")
}

@Test func textBlendModePersistsThroughTimelineCut() {
  let base: [String: Any] = [
    "pieces": [["clip": "V", "in": 0.0, "out": 5.0]],
    "texts": [["lines": ["INVERT"], "size": 100.0, "top": 200.0, "from": 0.0, "to": 3.0]],
  ]
  var cut = TimelineCut(edit: base, sourceLength: ["V": 5.0])
  #expect(cut.textBlend(0) == nil)
  cut.setTextBlend(0, .difference)
  #expect(cut.textBlend(0) == .difference && cut.textBlock(0)?.blend == "difference")
  let saved = cut.apply(to: base)
  var reloaded = TimelineCut(edit: saved, sourceLength: ["V": 5.0])
  #expect(reloaded.textBlend(0) == .difference && reloaded.textBlock(0)?.blend == "difference")
  reloaded.setTextBlend(0, nil)
  #expect(reloaded.textBlend(0) == nil && reloaded.textBlock(0)?.blend == nil)
}
