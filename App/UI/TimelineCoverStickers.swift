// The cover's Stickers panel: a picture of the person's own made into a sticker, and the shapes drawn in code
// (TimelineShapeStickers.swift). A sticker's picture loads as it's shown; one on the video or the cover is kept on the
// device (VideoCover.stickerFile), so the saved video draws it.
import SwiftUI
import PhotosUI
import VideoAgentCore

struct StickersPanel: View {
  /// A picture of the person's own made into a sticker (the row's chip; the cover has its Photo tab instead).
  var own: ((Data, String) -> Void)? = nil
  /// The timeline's Shapes (TimelineShapeStickers.swift): its shelf under the row.
  var shapes: ShapeShelf? = nil
  @State private var ownPick: PhotosPickerItem?

  var body: some View {
    VStack(spacing: 10) {
      if own != nil {
        HStack(spacing: 6) { ownChip; Spacer(minLength: 0) }
          .padding(.horizontal, 10)
      }
      if let shapes { ShapeShelfView(shelf: shapes) }
      Spacer(minLength: 0)
    }
    .padding(.top, 12)
    .onChange(of: ownPick) { _, item in
      guard let item else { return }
      ownPick = nil
      Task {
        guard let data = try? await item.loadTransferable(type: Data.self) else { return }
        own?(data, item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg")
      }
    }
  }

  /// Your own picture: Apple's picker (a UI test's stand-in hands over a drawn one).
  @ViewBuilder private var ownChip: some View {
    let look = Image(systemName: "photo.badge.plus").font(.system(size: 21)).foregroundStyle(VA.text).frame(width: 46, height: 42).contentShape(Rectangle())
    if Self.testing {
      Button { own?(Self.ownForTests, "png") } label: { look }
        .buttonStyle(.plain)
        .accessibilityLabel("Your own picture")
        .accessibilityIdentifier("cover.stickerOwn")
    } else {
      PhotosPicker(selection: $ownPick, matching: .images) { look }
        .accessibilityLabel("Your own picture")
        .accessibilityIdentifier("cover.stickerOwn")
    }
  }

  // MARK: UI tests (-uiTestStickers): the own-picture chip hands over a picture drawn here

  #if DEBUG
  private static let testing = ProcessInfo.processInfo.arguments.contains("-uiTestStickers")
  #else
  private static let testing = false
  #endif

  /// What the own-picture chip hands over in a UI test.
  private static var ownForTests: Data {
    UIGraphicsImageRenderer(size: CGSize(width: 300, height: 150)).image { c in UIColor.systemTeal.setFill(); c.fill(CGRect(x: 0, y: 0, width: 300, height: 150)) }.pngData() ?? Data()
  }
}

/// A sticker's small picture, loaded when it's shown (kept in memory while the app runs); blank until it's here.
struct StickerThumb: View {
  let address: String
  /// A sticker on the video: from the copy kept for the render.
  var kept = false
  @State private var image: UIImage?
  nonisolated(unsafe) private static let cache = NSCache<NSString, UIImage>()
  private static let turns = StickerDownloads(limit: 6)

  var body: some View {
    ZStack {
      if let image { Image(uiImage: image).resizable().scaledToFit() }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .task(id: address) { image = kept ? await Self.loadKept(address) : await Self.load(address) }
  }

  /// A sticker's picture from the file the render uses, downloaded once and kept.
  static func loadKept(_ address: String) async -> UIImage? {
    guard address.hasPrefix("https"), let file = await VideoCover.stickerFile(address) else { return await load(address) }
    return await load(file.absoluteString)
  }

  static func load(_ address: String) async -> UIImage? {
    if let hit = cache.object(forKey: address as NSString) { return hit }
    guard let url = URL(string: address) else { return nil }
    if url.isFileURL {                                      // upright, and no bigger than it's ever shown (a phone's photo is huge)
      guard let pic = await Task.detached(priority: .userInitiated, operation: { CoverPhoto.picture(url, side: 1600) }).value else { return nil }
      let img = UIImage(cgImage: pic)
      cache.setObject(img, forKey: address as NSString)
      return img
    }
    guard url.scheme == "https", let data = await download(url), let img = UIImage(data: data) else { return nil }
    cache.setObject(img, forKey: address as NSString)
    return img
  }

  /// A picture with only what stands out in front kept (Remove BG); nil when nothing does.
  static func cutout(_ address: String) async -> UIImage? {
    let key = (address + "|cut") as NSString
    if let hit = cache.object(forKey: key) { return hit }
    guard let url = URL(string: address), url.isFileURL,
          let cut = await Task.detached(priority: .userInitiated, operation: { CoverPhoto.picture(url, side: 1600).flatMap(CoverPhoto.cutout) }).value else { return nil }
    let img = UIImage(cgImage: cut)
    cache.setObject(img, forKey: key)
    return img
  }

  /// A sticker's picture from its address, a few at a time; one turned away (503) is asked for again.
  private static func download(_ url: URL) async -> Data? {
    for wait in [0.0, 1, 3, 6] {
      try? await Task.sleep(for: .seconds(wait))
      guard !Task.isCancelled else { return nil }
      await turns.enter()
      let got = try? await URLSession.shared.data(from: url)
      await turns.leave()
      if let got, (got.1 as? HTTPURLResponse)?.statusCode == 200 { return got.0 }
    }
    return nil
  }
}

/// At most `limit` at a time; the rest wait their turn, first come first served.
private actor StickerDownloads {
  private let limit: Int
  private var busy = 0
  private var waiting: [CheckedContinuation<Void, Never>] = []
  init(limit: Int) { self.limit = limit }

  func enter() async {
    if busy < limit { busy += 1; return }
    await withCheckedContinuation { waiting.append($0) }   // the one leaving hands on its place
  }

  func leave() {
    if waiting.isEmpty { busy -= 1 } else { waiting.removeFirst().resume() }
  }
}
