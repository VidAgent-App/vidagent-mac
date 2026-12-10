// Subtitle files (.srt) in and out of the captions: read as the common files are written (a byte-order mark, Windows
// line ends, a full stop before the milliseconds, no numbers, tags, out of order), each entry a caption at its own times
// when brought in (overlapping ones end where the next begins, past the video's end kept), and written back with every
// caption.
import Testing
import Foundation
@testable import VideoAgentCore

@Suite struct SubtitlesTests {
  @Test func readAsTheyAreWritten() {
    let file = "\u{FEFF}1\r\n00:00:01,000 --> 00:00:02,500\r\nHello there\r\nsecond line\r\n\r\n2\r\n00:00:03.250 --> 00:00:04.000 X1:40 X2:600\r\n<i>Tagged</i> {\\an8}words\r\n\r\n"
      + "00:01:05,000 --> 00:01:06,000\nNo number\n\n4\n00:00:00,500 --> 00:00:00,900\nEarlier\n\n5\n00:00:09,000 --> 00:00:08,000\nBackwards\n\n6\n00:00:10,000 --> 00:00:11,000\n\n7\nnot a time\nwords\n"
    let e = Subtitles.read(file)
    #expect(e.map(\.text) == ["Earlier", "Hello there second line", "Tagged words", "No number"], "\(e)")
    #expect(e.map(\.start) == [0.5, 1, 3.25, 65] && e.map(\.end) == [0.9, 2.5, 4, 66])
    // no blank line between two entries: the second's number isn't the first's words; a position after a tab
    let tight = Subtitles.read("1\n00:00:01,000 --> 00:00:02,000\nHello\n2\n00:00:03,000 --> 00:00:04,000\tX1:40\nThere\n")
    #expect(tight.map(\.text) == ["Hello", "There"] && tight.last?.end == 4, "\(tight)")
    #expect(Subtitles.read("").isEmpty && Subtitles.read("just some words\nand more").isEmpty)
    #expect(abs((Subtitles.seconds("01:02:03,456") ?? 0) - 3723.456) < 1e-9 && Subtitles.seconds("02:03.5") == 123.5 && Subtitles.seconds("1:x") == nil && Subtitles.seconds("1.5:00") == nil)
  }

  @Test func writtenBack() {
    let out = Subtitles.write([.init(start: 0.5, end: 1.5, text: "One"), .init(start: 3723.4567, end: 3724, text: "Two")])
    #expect(out == "1\n00:00:00,500 --> 00:00:01,500\nOne\n\n2\n01:02:03,457 --> 01:02:04,000\nTwo\n")
    let back = Subtitles.read(out)
    #expect(back.map(\.text) == ["One", "Two"] && back[0].start == 0.5 && abs(back[1].start - 3723.457) < 1e-9 && back[1].end == 3724)
  }

  /// Brought in: a caption an entry at its own times; one overlapping the next ends where the next begins; one past the
  /// video's end is kept and the video gets longer; new words on one keep its last line where it was.
  @Test func broughtInAsCaptions() {
    var c = TimelineCut(edit: ["pieces": [["clip": "A", "in": 0.0, "out": 4.0]]], sourceLength: ["A": 9])
    let e = Subtitles.read("1\n00:00:00,500 --> 00:00:02,000\nOne\n\n2\n00:00:01,500 --> 00:00:03,000\nTwo\n\n3\n00:00:03,500 --> 00:00:06,000\nA caption long enough for two lines\n")
    let made = c.addCaptions(e.map { .init(text: $0.text, from: $0.start, to: $0.end) }, size: 54, bottom: 1400)
    #expect(made.map { c.texts[$0].from } == [0.5, 1.5, 3.5] && made.map { c.texts[$0].to } == [1.5, 3, 6])
    #expect(c.videoLength == 6)
    c.setCaptionTextWords(made[2], "Short now")
    #expect(c.texts[made[2]].lines == ["Short now"] && abs(c.texts[made[2]].top - 1400) < 0.01)
    c.setCaptionTextWords(made[0], "Now this one is long enough for two")
    #expect(c.texts[made[0]].lines.count == 2 && abs(c.texts[made[0]].top - (1400 - 54 * 1.32)) < 0.01)
  }

  @Test func exportFilenameUsesSanitizedProjectTitle() {
    #expect(Subtitles.filename(title: "Summer Trip 2026", fallback: "vid-123") == "Summer Trip 2026")
    #expect(Subtitles.filename(title: "  Part 1/2: Intro.srt ", fallback: "vid-123") == "Part 1-2- Intro")
    #expect(Subtitles.filename(title: " ... ", fallback: "vid-123") == "vid-123")
  }
}
