// An overlay's row of tools in the cut: Speed, Animations, Mirror and Rotate, Adjust and Filters, Crop, Mask,
// Duplicate and Replace are each kept on the overlay in the edit, read back the same, and read by the render's
// document; trims and splits follow its speed.
import Testing
import Foundation
import CoreGraphics
@testable import VideoAgentCore

/// One 12 s piece of clip A, 1080 × 1920.
private func edit() -> [String: Any] {
  ["format": ["width": 1080, "height": 1920, "fps": 30], "pieces": [["clip": "A", "in": 0.0, "out": 12.0]]]
}

@Test func anOverlaysToolsAreKeptInTheEdit() throws {
  var cut = TimelineCut(edit: edit(), photos: ["P"])
  let made = cut.addClipOverlay("V", length: 8, photo: false, aspect: 9.0 / 16, at: 1)
  let i = try #require(made)
  cut.setClipOverlaySpeed(i, 2)
  cut.setClipOverlayMotion(i, enter: .some(.init(kind: "fade", dur: 0.4)), exit: .some(.init(kind: "slide-left", dur: 0.3)))
  cut.flipClipOverlay(i)
  cut.turnClipOverlay(i)
  cut.setClipOverlayAdjust(i, "saturation", 0.5)
  cut.setClipOverlayMap(i, "hsl", "red", [10, 20, 30])
  cut.setClipOverlayFilter(i, "noir", amount: 0.6)
  cut.setClipOverlayCrop(i, CGRect(x: 100, y: 200, width: 540, height: 960), whole: CGSize(width: 1080, height: 1920))
  cut.setClipOverlayMask(i, .init(kind: "circle", feather: 20))
  cut.setClipOverlayOpacity(i, 0.4)

  var o = cut.clipOverlays[i]
  #expect(o.speed == 2 && o.length == 4 && o.to == 5, "at 2x its 8 s play in 4")
  #expect(o.flipX == true && o.rotate == 90)
  #expect(o.size == TimelineCut.clipOverlayStart / 2, "cropped to half its width, the box is half as wide: the picture stays the size it was")
  #expect(o.x == 0.5 && o.y == 0.5)

  let saved = cut.apply(to: edit())
  let d = try #require((saved["clipOverlays"] as? [[String: Any]])?.first)
  #expect(d["speed"] as? Double == 2 && d["in"] as? Double == 0 && d["out"] as? Double == 8)
  #expect((d["enter"] as? [String: Any])?["kind"] as? String == "fade" && (d["enter"] as? [String: Any])?["dur"] as? Double == 0.4)
  #expect((d["exit"] as? [String: Any])?["kind"] as? String == "slide-left")
  #expect(d["flipX"] as? Bool == true && d["rotate"] as? Double == 90 && d["opacity"] as? Double == 0.4)
  let grade = try #require(d["grade"] as? [String: Any])
  #expect(grade["saturation"] as? Double == 0.5 && grade["filter"] as? String == "noir" && grade["filterAmount"] as? Double == 0.6)
  #expect(((grade["hsl"] as? [String: Any])?["red"] as? [Double]) == [10, 20, 30])
  let crop = try #require(d["crop"] as? [String: Any])
  #expect(crop["x"] as? Double == 100 && crop["y"] as? Double == 200 && crop["w"] as? Double == 540 && crop["h"] as? Double == 960)
  #expect((d["mask"] as? [String: Any])?["kind"] as? String == "circle" && (d["mask"] as? [String: Any])?["feather"] as? Double == 20)

  // it reads back the same, and saving it again changes nothing
  let back = TimelineCut(edit: saved, photos: ["P"], sourceLength: ["V": 8])
  o = back.clipOverlays[0]
  #expect(o.speed == 2 && o.enter?.kind == "fade" && o.exit?.dur == 0.3 && o.adjust["saturation"] == 0.5 && o.maps["hsl"]?["red"] == [10, 20, 30])
  #expect(o.filter == "noir" && o.filterAmount == 0.6 && o.crop == EditDocument.Rect(x: 100, y: 200, w: 540, h: 960) && o.mask?.kind == "circle")
  #expect(NSDictionary(dictionary: back.apply(to: saved)).isEqual(to: saved))

  // the render's document reads each of them
  let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: saved))
  let r = try #require(doc.clipOverlays.first)
  #expect(r.rate == 2 && r.length == 4 && r.to == 5 && r.source(at: 2) == 2 && r.valid)
  #expect(r.enter == .init(kind: "fade", dur: 0.4) && r.exit == .init(kind: "slide-left", dur: 0.3))
  #expect(r.grade?.saturation == 0.5 && r.grade?.filter == "noir" && r.grade?.filterAmount == 0.6)
  #expect(r.cropped == CGRect(x: 100, y: 200, width: 540, height: 960) && r.mask?.kind == "circle")
  // and the cut's overlay for the preview is the same one
  #expect(back.clipOverlay(0) == r)

  // each taken off again leaves nothing of it in the edit
  var off = back
  off.setClipOverlaySpeed(0, 1)
  off.setClipOverlayMotion(0, enter: .some(nil), exit: .some(nil))
  off.flipClipOverlay(0)
  off.setClipOverlayAdjust(0, all: [:])
  off.setClipOverlayFilter(0, nil)
  off.setClipOverlayCrop(0, nil, whole: CGSize(width: 1080, height: 1920))
  off.setClipOverlayMask(0, nil)
  off.setClipOverlayOpacity(0, 1)
  let plain = try #require((off.apply(to: saved)["clipOverlays"] as? [[String: Any]])?.first)
  for key in ["speed", "enter", "exit", "flipX", "grade", "crop", "mask", "opacity"] { #expect(plain[key] == nil, "\(key) is still in the edit") }
  #expect(off.clipOverlays[0].size == TimelineCut.clipOverlayStart, "the crop taken off, it's as wide as it was")
}

@Test func anOverlayReadsWhatItCanAndKeepsTheRest() throws {
  // a grade field the editor doesn't set stays through a save; a setting that isn't what it should be is read as none,
  // and the overlay (and the lane) still open
  var e = edit()
  e["clipOverlays"] = [
    ["clip": "V", "in": 0.0, "out": 4.0, "from": 1.0, "x": 0.5, "y": 0.5, "size": 0.5, "grade": ["bloom": 0.3, "exposure": 0.2],
     "speed": "fast", "enter": "fade", "crop": ["x": 0, "y": 0, "w": 0, "h": 10], "mask": ["kind": "squiggle"]],
    ["clip": "P", "in": 0.0, "out": 3.0, "from": 2.0, "x": 0.5, "y": 0.5, "size": 0.5, "speed": 2.0],
  ]
  var cut = TimelineCut(edit: e, photos: ["P"], sourceLength: ["V": 10])
  #expect(cut.clipOverlays.count == 2)
  let o = cut.clipOverlays[0]
  #expect(o.speed == 1 && o.enter == nil && o.crop == nil && o.adjust["exposure"] == 0.2)
  #expect(cut.clipOverlays[1].speed == 1 && cut.clipOverlays[1].length == 3, "a photo has no speed")
  cut.setClipOverlayAdjust(0, "exposure", 0.5)
  let grade = try #require(((cut.apply(to: e)["clipOverlays"] as? [[String: Any]])?[0])?["grade"] as? [String: Any])
  #expect(grade["bloom"] as? Double == 0.3 && grade["exposure"] as? Double == 0.5)
  // and the preview's overlay has the whole grade, as the saved video's: the field the editor doesn't set too
  #expect(cut.clipOverlays[0].graded && cut.clipOverlay(0)?.grade?.bloom == 0.3 && cut.clipOverlay(0)?.grade?.exposure == 0.5)
  // a split's right half and a duplicate keep it, and whatever another build wrote on the overlay
  var parts = e
  var list = try #require(e["clipOverlays"] as? [[String: Any]]); list[0]["somethingNewer"] = "kept"
  parts["clipOverlays"] = list
  var halves = TimelineCut(edit: parts, photos: ["P"], sourceLength: ["V": 10])
  let rightMade = halves.splitClipOverlay(0, at: 3)
  let right = try #require(rightMade)
  let copyMade = halves.duplicateClipOverlay(right)
  _ = try #require(copyMade)
  let written = try #require(halves.apply(to: parts)["clipOverlays"] as? [[String: Any]])
  #expect(written.count == 4)
  for d in written.prefix(3) {
    #expect(d["somethingNewer"] as? String == "kept" && (d["grade"] as? [String: Any])?["bloom"] as? Double == 0.3, "\(d)")
  }
  // a speed that's nothing (0, or below) is normal speed
  var odd = e
  odd["clipOverlays"] = [["clip": "V", "in": 0.0, "out": 4.0, "from": 1.0, "x": 0.5, "y": 0.5, "size": 0.5, "speed": 0.0]]
  #expect(TimelineCut(edit: odd, sourceLength: ["V": 10]).clipOverlays[0].speed == 1)
  #expect(try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: odd)).clipOverlays[0].rate == 1)
  let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: e))
  #expect(doc.clipOverlays.count == 2 && doc.clipOverlays[0].rate == 1 && doc.clipOverlays[0].enter == nil && doc.clipOverlays[0].cropped == nil)
  // a speed out of range plays at the nearest it can
  e["clipOverlays"] = [["clip": "V", "in": 0.0, "out": 4.0, "from": 1.0, "x": 0.5, "y": 0.5, "size": 0.5, "speed": 400.0]]
  #expect(TimelineCut(edit: e, sourceLength: ["V": 10]).clipOverlays[0].speed == 100)
  #expect(try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: e)).clipOverlays[0].rate == 100)
}

@Test func anOverlaysSpeedTimesItsTrimsAndSplits() throws {
  var cut = TimelineCut(edit: edit(), sourceLength: ["V": 8])
  let made = cut.addClipOverlay("V", length: 8, photo: false, at: 2)
  let i = try #require(made)
  // Half speed: all of its footage, twice as long, past the 12 s main track's end
  cut.setClipOverlaySpeed(i, 0.5)
  var o = cut.clipOverlays[i]
  #expect(o.speed == 0.5 && o.from == 2 && o.to == 18 && o.b == 8 && cut.videoLength == 18, "\(o)")
  // faster than its footage allows for the shortest length: the fastest that fits
  var short = TimelineCut(edit: edit(), sourceLength: ["V": 8])
  let sMade = short.addClipOverlay("V", length: 0.5, photo: false, at: 0)
  let s = try #require(sMade)
  short.setClipOverlaySpeed(s, 10)
  #expect(short.clipOverlays[s].speed == 5 && abs(short.clipOverlays[s].length - 0.1) < 1e-9)

  cut.setClipOverlaySpeed(i, 2)
  o = cut.clipOverlays[i]
  #expect(o.a == 0 && o.b == 8 && o.length == 4 && o.to == 6)
  // its end dragged out: no further than its footage goes at that speed (8 s of it is 4 s)
  cut.trimClipOverlayEnd(i, to: 11)
  #expect(cut.clipOverlays[i].b == 8 && cut.clipOverlays[i].to == 6)
  // its start dragged a second later: two seconds of footage gone, its end where it was
  cut.trimClipOverlayStart(i, to: 3)
  o = cut.clipOverlays[i]
  #expect(o.from == 3 && o.a == 2 && o.b == 8 && o.to == 6)
  // and back out past its first frame: it stops there (a second of timeline is two of footage)
  cut.trimClipOverlayStart(i, to: 0)
  o = cut.clipOverlays[i]
  #expect(o.from == 2 && o.a == 0 && o.to == 6)
  // split a second in: the left half ends on the footage the right half starts on
  let rightMade = cut.splitClipOverlay(i, at: 3)
  let right = try #require(rightMade)
  #expect(cut.clipOverlays[i].b == 2 && cut.clipOverlays[i].to == 3)
  #expect(cut.clipOverlays[right].a == 2 && cut.clipOverlays[right].from == 3 && cut.clipOverlays[right].to == 6 && cut.clipOverlays[right].speed == 2)
  // split at a slowed speed on a frame's moment: the halves meet there, with no frame between them showing neither
  var slow = TimelineCut(edit: edit(), sourceLength: ["V": 8])
  let sMade2 = slow.addClipOverlay("V", length: 8, photo: false, at: 0)
  let q = try #require(sMade2)
  for speed in [0.5, 0.3, 0.1, 3, 7] {
    var c = slow
    c.setClipOverlaySpeed(q, speed)
    let moment = 20.0 / 30                               // 0.6667
    let halfMade = c.splitClipOverlay(q, at: moment)
    let half = try #require(halfMade)
    let saved = TimelineCut(edit: c.apply(to: edit()), sourceLength: ["V": 8])    // as it's written and read again
    for cut in [c, saved] {
      let l = cut.clipOverlays[q], r = cut.clipOverlays[half]
      #expect(abs(l.to - r.from) < 0.00002, "at \(speed)x the halves should meet: \(l.to) and \(r.from)")
      for f in 12...28 {
        let t = Double(f) / 30
        #expect((t >= l.from && t < l.to) != (t >= r.from && t < r.to), "at \(speed)x frame \(f) should be on one half only")
      }
    }
  }
  // Crop's ✓ with nothing changed changes nothing, a size set by a pinch neither
  var pinched = TimelineCut(edit: edit(), sourceLength: ["V": 8])
  let pMade2 = pinched.addClipOverlay("V", length: 8, photo: false, at: 0)
  let pi = try #require(pMade2)
  pinched.placeClipOverlay(pi, x: 0.5, y: 0.5, size: 0.123456789, rotate: 0)
  let before = pinched
  pinched.setClipOverlayCrop(pi, nil, whole: CGSize(width: 1080, height: 1920))
  pinched.setClipOverlayCrop(pi, CGRect(x: 0, y: 0, width: 1080, height: 1920), whole: CGSize(width: 1080, height: 1920))
  #expect(pinched == before)
  // the clips under it cut shorter: it keeps its length, running on past the main track's end
  var cutShort = TimelineCut(edit: edit(), sourceLength: ["V": 8])
  let kMade = cutShort.addClipOverlay("V", length: 8, photo: false, at: 2)
  let k = try #require(kMade)
  cutShort.setClipOverlaySpeed(k, 2)
  cutShort.trimEnd(0, to: 4)
  #expect(cutShort.clipOverlays[k].to == 6 && cutShort.clipOverlays[k].b == 8 && cutShort.duration == 4 && cutShort.videoLength == 6)
}

@Test func anOverlayIsDuplicatedReplacedMirroredAndTurned() throws {
  var cut = TimelineCut(edit: edit(), photos: ["P"], sourceLength: ["V": 4, "W": 2])
  let made = cut.addClipOverlay("V", length: 4, photo: false, aspect: 9.0 / 16, at: 1)
  let i = try #require(made)
  cut.setClipOverlayBlend(i, .screen)
  cut.setClipOverlayMask(i, .init(kind: "heart"))
  cut.setClipOverlayCrop(i, CGRect(x: 0, y: 0, width: 540, height: 1920), whole: CGSize(width: 1080, height: 1920))
  // a copy with everything it has, straight after it, in front
  let copyMade = cut.duplicateClipOverlay(i)
  let copy = try #require(copyMade)
  #expect(copy == i + 1 && cut.clipOverlays[copy].from == 5 && cut.clipOverlays[copy].to == 9)
  #expect(cut.clipOverlays[copy].blend == "screen" && cut.clipOverlays[copy].mask?.kind == "heart" && cut.clipOverlays[copy].crop != nil)
  #expect(cut.clipOverlayRows == [0, 0])
  let secondMade = cut.duplicateClipOverlay(copy)
  let second = try #require(secondMade)
  #expect(cut.clipOverlays[second].from == 9 && cut.clipOverlayRows == [0, 0, 0] && cut.videoLength == 13)
  // both are written, each on its own
  #expect((cut.apply(to: edit())["clipOverlays"] as? [[String: Any]])?.count == 3)

  // replaced by a shorter, wider video: as long as that one goes, from its start, inside the box it had; its crop and
  // mask (the old picture's) go, its Blend stays
  let was = 540.0 / 1920, size = cut.clipOverlays[i].size
  let swapped = cut.replaceClipOverlay(i, with: "W", length: 2, photo: false, aspect: 16.0 / 9, was: was)
  #expect(swapped)
  var o = cut.clipOverlays[i]
  #expect(o.clip == "W" && o.a == 0 && o.b == 2 && o.from == 1 && o.crop == nil && o.mask == nil && o.blend == "screen" && o.size == size)
  // by a longer video, from 3 s into it: as much of it as the old one played
  var longer = cut
  let part = longer.replaceClipOverlay(i, with: "L", from: 3, length: 10, photo: false, aspect: 16.0 / 9, was: was)
  #expect(part && longer.clipOverlays[i].a == 3 && longer.clipOverlays[i].b == 5 && longer.clipOverlays[i].to == cut.clipOverlays[i].to)
  // by a taller picture: as tall as the box was
  let pictured = cut.replaceClipOverlay(i, with: "P", length: 3, photo: true, aspect: was / 2, was: was)
  #expect(pictured)
  o = cut.clipOverlays[i]
  #expect(o.photo && o.b == 2 && o.speed == 1 && abs(o.size - size / 2) < 0.0001)
  // by nothing playable: left as it was
  let nothing = cut.replaceClipOverlay(i, with: "X", length: 0, photo: false, aspect: 1, was: was)
  #expect(!nothing)
  #expect(cut.clipOverlays[i].clip == "P")

  // Mirror is on and off; Rotate goes round in quarter turns from wherever it is
  cut.flipClipOverlay(i); #expect(cut.clipOverlays[i].flipX == true)
  cut.flipClipOverlay(i); #expect(cut.clipOverlays[i].flipX == nil)
  cut.placeClipOverlay(i, x: 0.5, y: 0.5, size: 0.3, rotate: 10)
  var turns: [Double?] = []
  for _ in 0..<4 { cut.turnClipOverlay(i); turns.append(cut.clipOverlays[i].rotate) }
  #expect(turns == [100, -170, -80, 10])
  cut.placeClipOverlay(i, x: 0.5, y: 0.5, size: 0.3, rotate: -90)
  cut.turnClipOverlay(i)
  #expect(cut.clipOverlays[i].rotate == nil)
}
