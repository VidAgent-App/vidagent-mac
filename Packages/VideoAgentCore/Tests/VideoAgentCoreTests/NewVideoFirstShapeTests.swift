// A new video takes its first item's shape: the edit's size for the first photo or video (one of the Ratio row's shapes
// when it is one, else its own shape), the first cut at that size and named Original, the rest of the media of another
// shape whole in it with bars; the same in the empty timeline's first Add media; and the shape can still be changed
// after.
import Testing
import Foundation
import CoreGraphics
@testable import VideoAgentCore

@Suite struct NewVideoFirstShapeTests {
  static let threeTwo = CGSize(width: 4288, height: 2848)      // a camera's 3:2 photo
  static let tall = CGSize(width: 1080, height: 1920), wide = CGSize(width: 1920, height: 1080)

  @Test func thePicturesSizeGivesTheEditsSize() {
    // a shape on the row is that shape's own size
    #expect(TimelineCut.shape(forPicture: Self.wide) == .init(width: 1920, height: 1080))
    #expect(TimelineCut.shape(forPicture: CGSize(width: 3840, height: 2160)) == .init(width: 1920, height: 1080))
    #expect(TimelineCut.shape(forPicture: Self.tall) == .init(width: 1080, height: 1920))
    #expect(TimelineCut.shape(forPicture: CGSize(width: 4032, height: 3024)) == .init(width: 1440, height: 1080))   // 4:3
    #expect(TimelineCut.shape(forPicture: CGSize(width: 300, height: 300)) == .init(width: 1080, height: 1080))
    let s = TimelineCut.shape(forPicture: Self.threeTwo)
    #expect(s == .init(width: 1626, height: 1080))
    #expect(abs((s?.aspect ?? 0) - 4288.0 / 2848) < 0.002)
    #expect(TimelineCut.shape(forPicture: CGSize(width: 1668, height: 2500)) == .init(width: 1080, height: 1618))   // a tall 2:3
    // never past 4 to 1, and nothing for no picture
    #expect(TimelineCut.shape(forPicture: CGSize(width: 9000, height: 1000)) == .init(width: 1920, height: 480))
    #expect(TimelineCut.shape(forPicture: .zero) == nil)
  }

  @Test func theFirstCutIsAtTheFirstPhotosShapeAndTheRestFitWithBars() throws {
    let shape = try #require(TimelineCut.shape(forPicture: Self.threeTwo))
    let cut = TimelineCut.firstCut([("photo 1", 0, true), ("tall video", 5, false), ("wide video", 4, false), ("photo 2", 0, true)],
                                   photoLength: 3, shape: shape,
                                   frames: ["tall video": Self.tall, "wide video": CGSize(width: 3000, height: 2000)],
                                   name: AutoReframe.original)
    #expect(cut.shape == shape)
    #expect(cut.shapeName == "Original")
    #expect(cut.pieces.map(\.clip) == ["photo 1", "tall video", "wide video", "photo 2"])
    // the photos are whole already; the tall video sits whole with bars beside it; the 3:2 video (within 1 %) fills
    #expect(cut.pieces[0].crop == nil && cut.pieces[3].crop == nil)
    #expect(cut.pieces[1].crop?.cg == CGRect(origin: .zero, size: Self.tall))
    #expect(cut.pieces[2].crop == nil)
    let shown = Framing.shown(try #require(cut.pieces[1].crop).cg, CGSize(width: shape.width, height: shape.height))
    #expect(abs(shown.width / Double(shape.width) - (9.0 / 16) / (1626.0 / 1080)) < 0.002 && shown.height == 1080)
    // the name isn't a change: the cut as `changed` compares it is the cut without it
    let plain = TimelineCut.firstCut([("photo 1", 0, true)], photoLength: 3, shape: shape)
    let named = TimelineCut.firstCut([("photo 1", 0, true)], photoLength: 3, shape: shape, name: AutoReframe.original)
    #expect(plain.unnamed == named.unnamed)
  }

  @Test func savedTheEditIsAtThatSizeWhenTheEditBeganAtIt() throws {
    // the editor begins a new video's edit at the first item's size (its format), so Save writes it as it is
    let edit: [String: Any] = ["format": ["width": 1626, "height": 1080, "fps": 30]]
    let shape = TimelineCut.Shape(width: 1626, height: 1080)
    let cut = TimelineCut.firstCut([("photo 1", 0, true), ("tall video", 5, false)], photoLength: 3, shape: shape,
                                   frames: ["tall video": Self.tall], name: AutoReframe.original)
    let saved = cut.apply(to: edit, before: TimelineCut(edit: edit, photos: ["photo 1"]))
    let f = try #require(saved["format"] as? [String: Any])
    #expect((f["width"] as? NSNumber)?.intValue == 1626 && (f["height"] as? NSNumber)?.intValue == 1080)
    #expect(f["textScale"] == nil)
    let pieces = try #require(saved["pieces"] as? [[String: Any]])
    #expect(pieces.count == 2 && pieces[0]["crop"] == nil && pieces[1]["crop"] != nil)
  }

  @Test func theEmptyTimelinesFirstAddGivesTheShapeInOneStepAndItCanBeChangedAfter() throws {
    // a new video with nothing in it (9:16, as a new video starts): the first pick, a 16:9 video, makes it 16:9, named
    // Original, and lands filling it; a 9:16 one after it sits whole with bars
    var cut = TimelineCut(edit: ["format": ["width": 1080, "height": 1920, "fps": 30]])
    let shape = try #require(TimelineCut.shape(forPicture: Self.wide))
    let named = cut.setShape(shape, rule: .whole, name: AutoReframe.original)
    #expect(named)
    let ok1 = cut.insert("wide", at: 0, length: 6, photo: false, frame: Self.wide)
    let ok2 = cut.insert("tall", at: 1, length: 6, photo: false, frame: Self.tall)
    #expect(ok1 && ok2)
    #expect(cut.shape == .init(width: 1920, height: 1080) && cut.shapeName == "Original")
    #expect(cut.pieces[0].crop == nil)
    #expect(cut.pieces[1].crop?.cg == CGRect(origin: .zero, size: Self.tall))
    // saved: the format is the new shape, as a change of shape by the Ratio row writes it
    let saved = cut.apply(to: ["format": ["width": 1080, "height": 1920, "fps": 30]], before: TimelineCut(edit: ["format": ["width": 1080, "height": 1920, "fps": 30]]))
    let f = try #require(saved["format"] as? [String: Any])
    #expect((f["width"] as? NSNumber)?.intValue == 1920 && (f["height"] as? NSNumber)?.intValue == 1080)
    // the Ratio row still changes it after: 9:16, the wide clip whole with bars, the tall one filling again
    let back = cut.setShape(.init(width: 1080, height: 1920), frames: ["wide": Self.wide, "tall": Self.tall], rule: .whole)
    #expect(back)
    #expect(cut.shape == .init(width: 1080, height: 1920) && cut.shapeName == nil)
    #expect(cut.pieces[0].crop?.cg == CGRect(origin: .zero, size: Self.wide))
    #expect(cut.pieces[1].crop == nil)
  }
}

/// A Library colour card picked first into a new video, with landscape clips after it, is made at the clips' shape, so
/// the video opens 16:9 like them.
struct LibraryCardShapeTests {
  let tall = TimelineCut.Shape(width: 1080, height: 1920)

  @Test func aCardFirstInANewVideoTakesTheFirstPicturesShape() {
    let s = LibraryCard.videoShape(tall, followsPicks: true, firstPicture: CGSize(width: 1920, height: 1080))
    #expect(s.width == 1920 && s.height == 1080, "\(s)")
    let square = LibraryCard.videoShape(tall, followsPicks: true, firstPicture: CGSize(width: 800, height: 800))
    #expect(square.width == square.height, "\(square)")
  }

  @Test func otherwiseTheVideosOwnShape() {
    // a video that already has its shape (or one picked in Plan), or a pick of cards alone
    #expect(LibraryCard.videoShape(tall, followsPicks: false, firstPicture: CGSize(width: 1920, height: 1080)) == tall)
    #expect(LibraryCard.videoShape(tall, followsPicks: true, firstPicture: nil) == tall)
    #expect(LibraryCard.videoShape(tall, followsPicks: true, firstPicture: .zero) == tall)
  }
}
