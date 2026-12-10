import Testing
import Foundation
@testable import VideoAgentCore

/// The Media shelf reads the file. A wrong name must not move it, and a file that isn't audio, video, or a photo
/// is other (MediaKind.of would have called that video).
struct MediaShelfTests {
  @Test func bytesWinOverTheName() throws {
    let dir = try scratch()
    #expect(MediaShelf.of(try write(dir, "photo.mp4", [0xFF, 0xD8, 0xFF, 0xD9])) == .photo)
    #expect(MediaShelf.of(try write(dir, "song.jpg", [0x49, 0x44, 0x33, 0x03])) == .audio)
    #expect(MediaShelf.of(try write(dir, "clip.png", ftyp("isom"))) == .video)
    #expect(MediaShelf.of(try write(dir, "voice.mov", ftyp("M4A "))) == .audio)
    #expect(MediaShelf.of(try write(dir, "still.mp4", ftyp("heic"))) == .photo)
    #expect(MediaShelf.of(try write(dir, "notes.mov", Array("%PDF-1.4".utf8))) == .other)
    let wav = Array("RIFF".utf8) + [0, 0, 0, 0] + Array("WAVE".utf8)
    #expect(MediaShelf.of(try write(dir, "take.mp4", wav)) == .audio)
    #expect(MediaShelf.of(try write(dir, "pack.bin", [0x50, 0x4B, 0x03, 0x04])) == .other)
  }

  /// No recognisable header: the type the system gives the extension. Unknown extensions stay other, not video.
  @Test func nameOnlyWhenTheHeaderSaysNothing() throws {
    let dir = try scratch()
    func named(_ name: String) throws -> MediaShelf { MediaShelf.of(try write(dir, name, [0x00])) }
    #expect(try named("a.mp3") == .audio)
    #expect(try named("a.m4a") == .audio)
    #expect(try named("a.wav") == .audio)
    #expect(try named("a.mov") == .video)
    #expect(try named("a.mp4") == .video)
    #expect(try named("a.jpg") == .photo)
    #expect(try named("a.heic") == .photo)
    #expect(try named("a.png") == .photo)
    #expect(try named("a.gif") == .photo)
    #expect(try named("a.txt") == .other)
    #expect(try named("a.pdf") == .other)
    #expect(try named("a.json") == .other)
    #expect(try named("a.no-such-type") == .other)
  }

  private func scratch() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("media-shelf-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  private func write(_ dir: URL, _ name: String, _ bytes: [UInt8]) throws -> URL {
    let url = dir.appendingPathComponent(name)
    try Data(bytes).write(to: url)
    return url
  }

  /// A 20-byte ftyp box with a 4-character brand.
  private func ftyp(_ brand: String) -> [UInt8] {
    var bytes: [UInt8] = [0x00, 0x00, 0x00, 0x14]
    bytes += Array("ftyp".utf8)
    bytes += Array(brand.utf8.prefix(4))
    while bytes.count < 12 { bytes.append(0x20) }
    return bytes
  }
}
