// A text wrapped to the frame (Graphics.fitted): a long caption in a big template wraps to the video's width instead
// of running off both edges.
import Testing
import Foundation
import CoreGraphics
@testable import VideoAgentCore

@Suite struct TextFitTests {
  private func punch(_ words: String) -> EditDocument.TextBlock {
    var b = EditDocument.TextBlock(lines: [words], size: 0.085 * 1080, top: 900, from: 0, to: 3)
    b.font = "Poppins"
    b.look = Cover.Look(fill: "#FFFFFF", outline: 0.07, outlineColor: "#000000", shadow: [-0.04, 0.04, 0.2], shadowColor: "#000000", letterCase: "upper")
    return b
  }

  @Test func aLongCaptionInABigTemplateWrapsInsideTheFrame() {
    let long = punch("Here are three kitchen tips I wish I knew sooner.")
    let wide = Graphics.textBounds(EditDocument.TextBlock(lines: long.lines, size: long.size, top: 0, from: 0, to: 3).with { $0.font = "Poppins"; $0.look = long.look }, frameW: 100_000)
    #expect(wide.width > 1080, "the line is wider than the frame unwrapped: \(wide.width)")
    let f = Graphics.fitted(long, frameW: 1080)
    #expect(f.lines.count >= 3, "not wrapped: \(f.lines)")
    #expect(f.lines.joined(separator: " ") == long.lines[0], "the words aren't all there, in order: \(f.lines)")
    let box = Graphics.textBounds(long, frameW: 1080)
    #expect(box.minX >= 0 && box.maxX <= 1080, "the words run off the frame: \(box)")
    #expect(Graphics.fitted(f, frameW: 1080).lines == f.lines, "fitting a fitted text changes it")
    // grown about its middle: a caption near the bottom stays in the frame
    let oneLine = CoverText.measure(["Ag"], font: long.font, size: long.size, look: long.look!).lineBox
    #expect(abs(box.midY - (long.top + oneLine / 2)) < oneLine * 0.6, "not grown about its middle: \(box) from a top of \(long.top)")
    // the same at a quarter of the size in pixels (a smaller save): the same lines
    #expect(Graphics.fitted(long, frameW: 270, scale: 0.25).lines == f.lines, "a smaller save wraps differently")
  }

  /// With a Line spacing, a wrapped block moves up by half of what it grew, the gaps between its lines counted
  /// (CoverText.Shape puts them there): it stays about its middle.
  @Test func aWrappedTextWithLineSpacingStaysAboutItsMiddle() {
    var b = punch("Here are three kitchen tips I wish I knew sooner.")
    var type = EditDocument.Typography(); type.lineSpacing = 100      // (a line's gap: a whole size)
    b.typography = type
    let f = Graphics.fitted(b, frameW: 1080)
    let added = Double(f.lines.count - 1)
    let box = CoverText.measure(["Ag"], font: b.font, size: b.size, look: b.look!, type: type).lineBox
    #expect(added >= 2, "\(f.lines)")
    #expect(abs((b.top - f.top) - added * (box + b.size) / 2) < 1, "moved up \(b.top - f.top), not half of \(added) lines and their gaps")
  }

  @Test func textsThatFitAreLeftAsTheyAre() {
    let short = punch("Must try")
    #expect(Graphics.fitted(short, frameW: 1080).lines == ["Must try"])
    var typed = punch("One line\nand another")
    typed.lines = ["One line", "and another"]
    #expect(Graphics.fitted(typed, frameW: 1080).lines == ["One line", "and another"], "the person's own lines kept")
    // a plain label too: a long one wraps, a word wider than the frame keeps a line of its own
    let plain = EditDocument.TextBlock(lines: ["a few short words then Supercalifragilisticexpialidociousness and more"], size: 120, top: 0, from: 0, to: 3)
    let f = Graphics.fitted(plain, frameW: 1080)
    #expect(f.lines.count >= 3 && f.lines.contains("Supercalifragilisticexpialidociousness"), "\(f.lines)")
  }
}

private extension EditDocument.TextBlock {
  func with(_ change: (inout Self) -> Void) -> Self { var c = self; change(&c); return c }
}
