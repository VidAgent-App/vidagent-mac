// A copy of a cut-out overlay drawn just behind it (Edit Pilot's blur_behind, TimelineCut.addClipOverlayCopyBehind): the
// same place, size and timing, its other footage, no Remove BG, muted, and right behind the original in the order, so the
// blurred room shows round the person and nothing else changes.
import Testing
import Foundation
@testable import VideoAgentCore

@Suite struct ClipOverlayCopyBehindTests {
  @Test func theCopySitsJustBehindWithTheSamePlace() throws {
    var c = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.0, "out": 20.0]]], sourceLength: ["A": 30, "T": 40, "S": 10])
    let backOpt = c.addClipOverlay("S", length: 10, photo: false, at: 0)
    let back = try #require(backOpt)
    let headOpt = c.addClipOverlay("T", length: 40, photo: false, at: 2)
    let head = try #require(headOpt)
    c.placeClipOverlay(head, x: 0.7, y: 0.8, size: 0.5, rotate: 0)
    c.clipOverlays[head].background = EditDocument.ClipBackground(background: "#000000")
    let was = c.clipOverlays[head]
    let copyOpt = c.addClipOverlayCopyBehind(head, showing: "T blurred 3")
    let copy = try #require(copyOpt)
    #expect(c.clipOverlays.count == 3)
    let o = c.clipOverlays[copy]
    #expect(o.clip == "T blurred 3")
    #expect(o.background == nil, "all of its picture shows")
    #expect(o.from == was.from && o.to == was.to && o.a == was.a && o.b == was.b)
    #expect(o.x == 0.7 && o.y == 0.8 && o.size == 0.5)
    #expect(c.sourceLength["T blurred 3"] == 40)
    // right behind the original: the original next in front of it, the other overlay still behind both
    let original = try #require(c.clipOverlays.firstIndex { $0.clip == "T" })
    let other = try #require(c.clipOverlays.firstIndex { $0.clip == "S" })
    #expect(copy + 1 == original)
    #expect(other < copy)
    #expect(back == 0)
    #expect(c.clipOverlays[original].background != nil, "the original keeps its cut-out")
  }

  @Test func aSmallerCopyShowsTheSamePartOfItsPicture() throws {
    var c = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.0, "out": 20.0]]], sourceLength: ["A": 30, "T": 40])
    let headOpt = c.addClipOverlay("T", length: 40, photo: false, at: 0)
    let head = try #require(headOpt)
    c.clipOverlays[head].crop = EditDocument.Rect(x: 400, y: 100, w: 800, h: 800)
    let copyOpt = c.addClipOverlayCopyBehind(head, showing: "T small", scale: 0.25)
    let copy = try #require(copyOpt)
    #expect(c.clipOverlays[copy].crop == EditDocument.Rect(x: 100, y: 25, w: 200, h: 200))
  }
}
