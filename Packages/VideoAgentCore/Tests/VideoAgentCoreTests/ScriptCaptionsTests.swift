// Captions made from a script: a caption for each line, from 0:00, end to end, on a lane of their own under the texts,
// and on past the main track's end when there's more script than video (the video gets longer, as with an overlay past
// the end). Each is a text marked `caption`; saved, the whole saved video, a single frame and a chunked save go on with
// them.
import Testing
import Foundation
import AVFoundation
@testable import VideoAgentCore

@Suite struct ScriptCaptionsTests {
  /// A 4 s clip: the video is 4 s.
  static func edit() -> [String: Any] {
    ["format": ["width": 1080, "height": 1920, "fps": 30], "pieces": [["clip": "A", "in": 0.0, "out": 4.0]]]
  }
  static func cut() -> TimelineCut { TimelineCut(edit: edit(), sourceLength: ["A": 9]) }

  /// Each line with words is a caption; a long script with no line breaks asks to be split, a word or a short sentence
  /// doesn't; Split breaks at sentences, and a long sentence into even pieces no longer than a caption's.
  @Test func linesAndSplit() {
    #expect(TimelineCut.captionLines("Hello\n\n  there   you \n") == ["Hello", "there you"])
    #expect(!TimelineCut.asksToSplit("Hello"))
    #expect(!TimelineCut.asksToSplit("A short sentence."))
    #expect(!TimelineCut.asksToSplit("One line.\nTwo lines."), "line breaks already split it")
    let long = "Today I'm going to show you five tools. The first one is the one I use every single day without thinking about it. Then the rest!"
    #expect(TimelineCut.asksToSplit(long))
    let split = TimelineCut.captionLines(TimelineCut.splitScript(long))
    #expect(split.first == "Today I'm going to show you five tools.")
    #expect(split.last == "Then the rest!")
    #expect(split.count == 4, "\(split)")
    #expect(split.allSatisfy { $0.count <= TimelineCut.captionPiece }, "\(split)")
    #expect(split.joined(separator: " ") == long, "no word lost or split")
    // a word longer than a piece stays whole
    let word = String(repeating: "x", count: 60)
    #expect(TimelineCut.captionLines(TimelineCut.splitScript("\(word) and more words here to read")).first == word)
  }

  /// Without a voice each line shows for its reading time, end to end from 0; with one, each while it's said.
  @Test func times() {
    let read = TimelineCut.captionTimes(["Hello", "This line takes a little longer to read"], words: nil, length: nil)
    #expect(read.map(\.from) == [0, 1])
    #expect(read[0].to == 1 && abs(read[1].to - (1 + 0.04 * 39)) < 0.001)
    let words = [Word(w: "Hello", a: 0.2, b: 0.6), Word(w: "you", a: 1.0, b: 1.3), Word(w: "two", a: 1.4, b: 1.8)]
    let said = TimelineCut.captionTimes(["Hello", "you two"], words: words, length: 2)
    #expect(said.map(\.from) == [0.2, 1.0] && said.last?.to == 1.8)
    let shared = TimelineCut.captionTimes(["ab", "cd"], words: nil, length: 4)
    #expect(shared.map(\.from) == [0, 2])
  }

  /// Added from 0:00, end to end, as small white outlined words low in the picture, with no In or Out; past the main
  /// track's end, the video gets longer; on rows under the texts; a long line on two; again, the old ones go.
  @Test func addedFromTheStartPastTheEnd() {
    var c = Self.cut()
    _ = c.addText(["Title"], size: 70, top: 200, at: 0, length: 4)
    // (1 s, 1.96 s, 1 s and 1 s at Auto split's pace: 4.96 s, past the 4 s video)
    let lines = TimelineCut.captionTimes(["Hello", "A caption that runs on past the end of this video", "Last one", "And the very last"], words: nil, length: nil)
    let made = c.addCaptions(lines, size: 54, bottom: 1400)
    #expect(made.count == 4 && c.captionTexts == made)
    let first = c.texts[made[0]], last = c.texts[made[3]]
    #expect(first.from == 0 && first.caption == true && first.style == "outline" && first.enter == .off && first.exit == .off)
    #expect(first.lines == ["Hello"] && first.top == 1400 && first.size == 54)
    #expect(c.texts[made[1]].lines.count == 2, "a long line shown on two: \(c.texts[made[1]].lines)")
    #expect(abs(c.texts[made[1]].top - (1400 - 54 * 1.32)) < 0.01, "its last line where a one-line caption's is")
    #expect(c.texts[made[1]].from == first.to && c.texts[made[2]].from == c.texts[made[1]].to && last.from == c.texts[made[2]].to, "end to end")
    #expect(c.duration == 4 && c.videoLength == last.to && last.to > 4, "\(c.videoLength)")
    #expect(c.textRows == [0, 1, 1, 1, 1], "the captions on a row of their own under the text")
    // again: the old captions go, the text stays
    let again = c.addCaptions(TimelineCut.captionTimes(["New"], words: nil, length: nil), size: 54, bottom: 1400)
    #expect(c.texts.count == 2 && c.texts[0].lines == ["Title"] && c.texts[again[0]].lines == ["New"] && c.videoLength == 4)
    // a script with no spaces (Chinese, Japanese): split at its sentence ends, a long run shown on lines of 14
    let cjk = String(repeating: "字", count: 50) + "。" + "短い。"
    #expect(TimelineCut.asksToSplit(cjk) && TimelineCut.captionLines(TimelineCut.splitScript(cjk)).count == 3)
    #expect(TimelineCut.captionShownLines(String(repeating: "字", count: 30)).map(\.count) == [14, 14, 2])
    // no words: nothing
    let none = c.addCaptions([TimelineCut.ScriptLine(text: "  ", from: 0, to: 1)], size: 54, bottom: 1400)
    #expect(none.isEmpty)
  }

  /// Slid past the main track's end, as far as where the video ends without it; its end dragged as far as the rest goes;
  /// a plain text still keeps to the main track.
  @Test func slidAndTrimmed() throws {
    var c = Self.cut()
    let made = c.addCaptions(TimelineCut.captionTimes(["One", "Two"], words: nil, length: nil), size: 54, bottom: 1400)
    let a = made[0], b = made[1]
    c.moveText(b, to: 3.5)
    #expect(c.texts[b].from == 3.5 && abs(c.videoLength - 4.5) < 1e-9)
    c.moveText(a, to: 20)
    #expect(abs(c.texts[a].from - 4.5) < 1e-9, "no later than the rest of the video goes: \(c.texts[a].from)")
    c.trimTextEnd(b, to: 30)
    #expect(c.texts[b].to == 30 && c.videoLength == 30, "its end as far as it's dragged: \(c.texts[b].to)")
    c.trimTextEnd(b, to: 5)
    let dup = c.duplicateText(b)
    #expect(dup.map { c.texts[$0].from } == 3.5 && dup.map { c.texts[$0].to } == 5 && dup.map { c.texts[$0].caption } == true)
    let pasted = c.pasteText(c.texts[a], at: 7)
    #expect(pasted.map { c.texts[$0].to } == 8 && c.videoLength == 8)
    let added = c.addText(["Plain"], size: 70, top: 200, at: 0, length: 2)
    let t = try #require(added)
    c.moveText(t, to: 10)
    #expect(c.texts[t].from == 8 && c.texts[t].to == 10, "a text goes as far as the rest of the video, past the clips' end")
  }

  /// The main track shortened under them: they stay at their times (as the voice-over they were read in does), end to end,
  /// running on past the end.
  @Test func theMainTrackChanging() {
    var c = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.0, "out": 2.0], ["clip": "B", "in": 0.0, "out": 2.0]]], sourceLength: ["A": 9, "B": 9])
    let made = c.addCaptions([.init(text: "Over", from: 2.5, to: 3.5), .init(text: "After", from: 5, to: 6)], size: 54, bottom: 1400)
    let deleted = c.delete(0)
    #expect(deleted)
    #expect(c.duration == 2)
    #expect(c.texts[made[0]].from == 2.5 && c.texts[made[0]].to == 3.5 && c.texts[made[1]].from == 5 && c.texts[made[1]].to == 6, "at their times")
    #expect(c.videoLength == 6)
  }

  /// Adding captions again takes away the voice-over the old ones were read in, not another sound.
  @Test func theOldVoiceoverGoesWithThem() {
    var c = Self.cut()
    _ = c.addTrack(clip: "voice1", from: 0, length: 2, gainDb: 0, fadeInMs: 0, fadeOutMs: 0, title: "One")
    _ = c.addTrack(clip: "music", from: 0, length: 4, gainDb: 0, fadeInMs: 0, fadeOutMs: 0, title: "Song")
    c.addCaptions([.init(text: "One", from: 0, to: 2)], size: 54, bottom: 1400, voiceover: "voice1")
    #expect(c.texts.first?.voiceover == "voice1")
    let back = TimelineCut(edit: c.apply(to: Self.edit()), sourceLength: ["A": 9])
    #expect(back.texts.first?.voiceover == "voice1")
    c.addCaptions([.init(text: "Two", from: 0, to: 1)], size: 54, bottom: 1400)
    #expect(c.tracks.map(\.clip) == ["music"] && c.texts.first?.voiceover == nil)
  }

  /// Saved and read back: marked `caption`, and the saved video's length takes them in; a plain text doesn't.
  @Test func savedTheVideoIsAsLong() throws {
    var c = Self.cut()
    c.addCaptions([.init(text: "Past", from: 3, to: 6)], size: 54, bottom: 1400)
    let out = c.apply(to: Self.edit())
    let saved = try #require((out["texts"] as? [[String: Any]])?.first)
    #expect(saved["caption"] as? Bool == true)
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: out))
    #expect(doc.mainDuration == 4 && doc.duration == 6 && doc.texts.first?.caption == true)
    let back = TimelineCut(edit: out, sourceLength: ["A": 9])
    #expect(back.texts.first?.caption == true && back.videoLength == 6)
    var plain = doc
    plain.texts[0].caption = nil
    #expect(plain.duration == 6, "a plain text runs past the end the same way")
  }
}

/// The saved video goes on past the main track's end while a caption does: its words over the edit's background there, in
/// a single frame, the whole saved video (as long as the captions) and a chunked save.
@Suite(.media) struct ScriptCaptionsRenderTests {
  /// How many bright white pixels there are (a caption's words), every other one counted.
  static func white(_ image: CGImage) -> Int {
    var n = 0
    for y in stride(from: 0, to: image.height, by: 2) { for x in stride(from: 0, to: image.width, by: 2) {
      let p = ShapeMaskTests.pixel(image, x, y)
      if p[0] > 220 && p[1] > 220 && p[2] > 220 { n += 1 }
    } }
    return n
  }

  @Test func theSavedVideoGoesOnWithTheCaptions() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("script-captions-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let bg = root.appendingPathComponent("bg.png")
    try ClipOverlayRenderTests.writePhoto(bg, r: 0, g: 0, b: 1)
    let media = ["bg": bg]
    let start: [String: Any] = ["format": ["width": 180, "height": 320, "fps": 30], "pieces": [["clip": "bg", "in": 0.0, "out": 1.0, "pushIn": 0.0]]]
    // a 1 s blue photo; a caption from 0.2 s to 0.6 s, and one from 1.3 s to 2.5 s past it: the video is 2.5 s
    var cut = TimelineCut(edit: start, photos: ["bg"])
    cut.addCaptions([.init(text: "HELLO", from: 0.2, to: 0.6), .init(text: "PAST", from: 1.3, to: 2.5)], size: 40, bottom: 220)
    let doc = try JSONDecoder().decode(EditDocument.self, from: JSONSerialization.data(withJSONObject: cut.apply(to: start)))
    #expect(doc.duration == 2.5)
    let px = ShapeMaskTests.pixel, blue = ClipOverlayRenderTests.blue
    func black(_ p: [Int]) -> Bool { p.allSatisfy { $0 < 40 } }
    // on the photo: blue round the words; past it: the edit's background (black) round them; between: none
    let on = try await Renderer(doc, media: media).frame(at: 0.4, scale: 1)
    let gap = try await Renderer(doc, media: media).frame(at: 1.1, scale: 1)
    let past = try await Renderer(doc, media: media).frame(at: 2.0, scale: 1)
    #expect(Self.white(on) > 20 && blue(px(on, 10, 10)), "\(Self.white(on)) \(px(on, 10, 10))")
    #expect(Self.white(gap) == 0 && black(px(gap, 10, 10)), "\(Self.white(gap)) \(px(gap, 10, 10))")
    #expect(Self.white(past) > 20 && black(px(past, 10, 10)), "\(Self.white(past)) \(px(past, 10, 10))")
    let full = root.appendingPathComponent("full.mp4"), chunked = root.appendingPathComponent("chunked.mp4")
    var o = RenderOptions(); o.audio = false
    _ = try await Renderer(doc, media: media).render(to: full, options: o)
    _ = try await ChunkedRender.render(doc, media: media, to: chunked, chunkDir: root.appendingPathComponent("chunks"), workers: 1)
    for (name, url) in [("full render", full), ("chunked render", chunked)] {
      let length = try await AVURLAsset(url: url).load(.duration).seconds
      #expect(abs(length - 2.5) < 0.05, "\(name) is \(length) s")
      let f = try await KeyframeRenderTests.frame(url, at: 2.0)
      #expect(Self.white(f) > 20 && black(px(f, 10, 10)), "\(name): \(Self.white(f)) \(px(f, 10, 10))")
      let g = try await KeyframeRenderTests.frame(url, at: 0.4)
      #expect(Self.white(g) > 20 && blue(px(g, 10, 10)), "\(name): \(Self.white(g)) \(px(g, 10, 10))")
    }
  }
}
