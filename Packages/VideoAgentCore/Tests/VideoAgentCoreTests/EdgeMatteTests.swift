import Foundation
import CoreVideo
import Testing
@testable import VideoAgentCore

struct EdgeMatteTests {
  @Test func framesGoIntoTheShapeTheyFillMost() {
    let landscape = EdgeMatte.fit(w: 1920, h: 1080)
    #expect(landscape.shape == EdgeMatte.Shape(w: 1024, h: 576) && landscape.w == 1024 && landscape.h == 576)
    let portrait = EdgeMatte.fit(w: 1080, h: 1920)
    #expect(portrait.shape == EdgeMatte.Shape(w: 576, h: 1024) && portrait.w == 576 && portrait.h == 1024)
    // 4:3 either way up fills a 4:3 shape; a smaller frame is scaled up into it
    let fourThree = EdgeMatte.fit(w: 640, h: 480)
    #expect(fourThree.shape == EdgeMatte.Shape(w: 1024, h: 768) && fourThree.w == 1024 && fourThree.h == 768)
    #expect(EdgeMatte.fit(w: 1440, h: 1920).shape == EdgeMatte.Shape(w: 768, h: 1024))
    // in between: the nearer shape, proportions kept, the rest left over
    let odd = EdgeMatte.fit(w: 816, h: 648)
    #expect(odd.shape == EdgeMatte.Shape(w: 1024, h: 768) && odd.w == 967 && odd.h == 768)
    let square = EdgeMatte.fit(w: 1080, h: 1080)
    #expect(square.w == 768 && square.h == 768 && square.shape.w * square.shape.h == 1024 * 768)
    // never past the shape
    for (w, h) in [(1, 1), (4000, 10), (10, 4000), (1921, 1081)] {
      let f = EdgeMatte.fit(w: w, h: h)
      #expect(f.w >= 1 && f.h >= 1 && f.w <= f.shape.w && f.h <= f.shape.h)
    }
  }

  @Test func theBandIsTwoPercentOfTheShortSideAtLeastSix() {
    #expect(EdgeMatte.band(w: 1024, h: 576) == 12)
    #expect(EdgeMatte.band(w: 576, h: 1024) == 12)
    #expect(EdgeMatte.band(w: 1024, h: 768) == 15)
    #expect(EdgeMatte.band(w: 200, h: 100) == 6)
  }

  @Test func squaredDistanceMatchesCountingEveryPixel() {
    let w = 37, h = 23
    var rng = SystemRandomNumberGenerator()
    let target = (0..<(w * h)).map { _ in Int.random(in: 0..<40, using: &rng) == 0 }
    let shape = target.map { $0 ? UInt8(200) : 0 }
    let d = EdgeMatte.squaredDistance(shape, w: w, h: h, to: true)
    #expect(EdgeMatte.squaredDistance(shape.map { 255 - $0 }, w: w, h: h, to: false) == d)
    let points = target.indices.filter { target[$0] }
    for i in 0..<(w * h) {
      let x = i % w, y = i / w
      let best = points.map { let dx = $0 % w - x, dy = $0 / w - y; return Float(dx * dx + dy * dy) }.min() ?? Float((w + h) * (w + h))
      #expect(d[i] == best)
    }
    // nowhere: (w + h)² everywhere
    #expect(EdgeMatte.squaredDistance([UInt8](repeating: 0, count: 20), w: 5, h: 4, to: true).allSatisfy { $0 == 81 })
  }

  @Test func threeWayMapIsSolidInsideClearOutsideAndUnsureAlongTheEdge() {
    let w = 200, h = 100, r = EdgeMatte.band(w: w, h: h)        // 6
    var shape = [UInt8](repeating: 0, count: w * h)
    for y in 20..<80 { for x in 50..<150 { shape[y * w + x] = 200 } }
    let tri = EdgeMatte.threeWay(shape, w: w, h: h)
    #expect(Set(tri) == [0, 128, 255])
    #expect(tri[50 * w + 100] == 255)                           // deep inside
    #expect(tri[50 * w + 5] == 0)                               // well outside
    #expect(tri[50 * w + 50] == 128 && tri[50 * w + 49] == 128) // either side of the edge
    #expect(tri[50 * w + 49 + r] == 128 && tri[50 * w + 50 + r] == 255)
    #expect(tri[50 * w + 50 - r] == 128 && tri[50 * w + 49 - r] == 0)
    // the frame's own edge isn't an edge of the shape
    let full = EdgeMatte.threeWay([UInt8](repeating: 255, count: w * h), w: w, h: h)
    #expect(full.allSatisfy { $0 == 255 })
    #expect(EdgeMatte.threeWay([UInt8](repeating: 0, count: w * h), w: w, h: h).allSatisfy { $0 == 0 })
    // only above 127 counts
    #expect(EdgeMatte.threeWay([UInt8](repeating: 127, count: w * h), w: w, h: h).allSatisfy { $0 == 0 })
  }

  @Test func nothingLoadsWithoutTheModels() throws {
    let empty = FileManager.default.temporaryDirectory.appendingPathComponent("edge-matte-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: empty) }
    #expect(EdgeMatte.modelDirectory(override: empty) == nil)
    #expect(EdgeMatte.Matter(width: 1920, height: 1080, modelDirectory: empty) == nil)
    var pb: CVPixelBuffer?
    CVPixelBufferCreate(nil, 64, 36, kCVPixelFormatType_32BGRA, nil, &pb)
    let follower = try EdgeTAMTracker.Follower(frame: pb!, shape: [UInt8](repeating: 255, count: 64 * 36), w: 64, h: 36, modelDirectory: empty)
    #expect(follower == nil)
  }
}
