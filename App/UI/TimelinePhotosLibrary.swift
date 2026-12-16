// The picker's Recents: the whole Photos library in our own grid. An album picker (Recents sorted by date-added,
// Slow-Mo, Cinematic, Favorites, Shared & user albums with covers and counts), All · Videos · Photos · Live, a video's
// length on its tile, and a tap picks or previews it, numbered in the order tapped with the picker's other tabs. Nothing
// is copied until Add: a pick isn't brought in just to be looked at.
import SwiftUI
import Photos
import PhotosUI

/// The Photos library as the grid shows it: what access there is, the albums (loaded off-main with covers & counts),
/// and the assets of the album and kind picked.
@MainActor @Observable final class PhotosLibrary: NSObject, PHPhotoLibraryChangeObserver {
  enum Kind: String, CaseIterable {
    case all = "All"
    case videos = "Videos"
    case photos = "Photos"
    case live = "Live"

    /// The kinds a picker's filter offers (no `All`).
    static var pickerCases: [Kind] { [.videos, .photos, .live] }
  }

  struct Album: Identifiable, Sendable {
    let id: String
    let title: String
    let count: Int
    let coverAssetID: String?
    let isRecents: Bool
    let isShared: Bool
  }

  private(set) var status: PHAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
  private(set) var albums: [Album] = []
  var album: String? { didSet { if album != oldValue { reload() } } }
  var kind: Kind = .videos { didSet { if kind != oldValue { reload() } } }
  private(set) var assets: PHFetchResult<PHAsset>?
  /// Recents uses Photos' native date-added order (oldest→newest), so the grid indexes from the end so newly saved or
  /// AirDropped clips with older EXIF creation dates still appear right at the top.
  private(set) var reversedOrder = false
  @ObservationIgnored private(set) lazy var images = PHCachingImageManager()
  @ObservationIgnored nonisolated(unsafe) private var watching = false
  @ObservationIgnored private var started = false
  @ObservationIgnored private var albumCollections: [String: PHAssetCollection] = [:]
  @ObservationIgnored private var albumLoadTask: Task<Void, Never>?
  @ObservationIgnored private var cachedRange: Range<Int> = 0..<0

  /// Whether there's a library to show (all of it, or what was allowed).
  var canShow: Bool { status == .authorized || status == .limited }

  /// Number of assets in the current album/kind fetch.
  var assetCount: Int { assets?.count ?? 0 }

  /// Asset at display position `index` (0 = newest).
  func asset(at index: Int) -> PHAsset? {
    guard let assets, index >= 0, index < assets.count else { return nil }
    let raw = reversedOrder ? (assets.count - 1 - index) : index
    return assets.object(at: raw)
  }

  /// Pre-warms `PHCachingImageManager` ahead of the scrolling viewport so 3-column tiles scroll smoothly.
  func prefetch(around index: Int) {
    guard let assets, assets.count > 0 else { return }
    let start = max(0, index - 6)
    let end = min(assets.count, index + 24)
    let target = start..<end
    guard target != cachedRange else { return }
    cachedRange = target
    var batch: [PHAsset] = []
    batch.reserveCapacity(target.count)
    for i in target {
      let raw = reversedOrder ? (assets.count - 1 - i) : i
      batch.append(assets.object(at: raw))
    }
    let side = 300 * UIScreen.main.scale / 3
    let opts = PHImageRequestOptions()
    opts.deliveryMode = .opportunistic
    opts.isNetworkAccessAllowed = true
    opts.resizeMode = .fast
    images.startCachingImages(for: batch, targetSize: CGSize(width: side, height: side), contentMode: .aspectFill, options: opts)
  }

  /// The first time Photos shows: asks for access once when undetermined, then loads albums off-main and fetches assets.
  func start() async {
    let current = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    status = current
    if status == .notDetermined { status = await PHPhotoLibrary.requestAuthorization(for: .readWrite) }
    guard canShow else { return }
    if !watching { PHPhotoLibrary.shared().register(self); watching = true }
    if !started || assets == nil {
      started = true
      reload()
      loadAlbumsAsync()
    }
  }

  /// Called on foreground resume: only reloads when authorization actually changed in Settings (never resets scroll!).
  func refreshIfAuthorizationChanged() async {
    let now = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    guard now != status else { return }
    status = now
    if canShow {
      if !watching { PHPhotoLibrary.shared().register(self); watching = true }
      started = true
      reload()
      loadAlbumsAsync()
    } else {
      assets = nil
      albums = []
    }
  }

  /// Scans smart albums (including Slow-Mo, Cinematic, Timelapses, Panoramas), Shared albums, and user albums off
  /// `@MainActor` so opening the picker never freezes the UI thread.
  private func loadAlbumsAsync() {
    albumLoadTask?.cancel()
    albumLoadTask = Task {
      let scanned = await Task.detached(priority: .userInitiated) {
        Self.scanAlbums()
      }.value
      guard !Task.isCancelled else { return }
      var map: [String: PHAssetCollection] = [:]
      for entry in scanned { map[entry.album.id] = entry.collection }
      albumCollections = map
      albums = scanned.map(\.album)
      if album == nil || !albums.contains(where: { $0.id == album }) {
        album = albums.first?.id
      }
    }
  }

  private nonisolated static func scanAlbums() -> [(album: Album, collection: PHAssetCollection)] {
    let smart: [PHAssetCollectionSubtype] = [
      .smartAlbumUserLibrary,
      .smartAlbumVideos,
      .smartAlbumRecentlyAdded,
      .smartAlbumFavorites,
      .smartAlbumSlomoVideos,
      .smartAlbumCinematic,
      .smartAlbumLivePhotos,
      .smartAlbumTimelapses,
      .smartAlbumScreenshots,
      .smartAlbumDepthEffect,
      .smartAlbumSelfPortraits,
      .smartAlbumPanoramas,
    ]
    var out: [(Album, PHAssetCollection)] = []
    for sub in smart {
      PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: sub, options: nil).enumerateObjects { c, _, _ in
        let fetchOpts = PHFetchOptions()
        fetchOpts.predicate = NSPredicate(format: "mediaType == %d OR mediaType == %d", PHAssetMediaType.video.rawValue, PHAssetMediaType.image.rawValue)
        let res = PHAsset.fetchAssets(in: c, options: fetchOpts)
        let count = res.count
        if sub == .smartAlbumUserLibrary || count > 0 {
          let cover = sub == .smartAlbumUserLibrary ? res.lastObject?.localIdentifier : res.firstObject?.localIdentifier
          let title = sub == .smartAlbumUserLibrary ? "Recents" : (c.localizedTitle ?? "Album")
          out.append((Album(id: c.localIdentifier, title: title, count: count, coverAssetID: cover, isRecents: sub == .smartAlbumUserLibrary, isShared: false), c))
        }
      }
    }
    PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumCloudShared, options: nil).enumerateObjects { c, _, _ in
      let res = PHAsset.fetchAssets(in: c, options: nil)
      if res.count > 0 {
        out.append((Album(id: c.localIdentifier, title: c.localizedTitle ?? "Shared Album", count: res.count, coverAssetID: res.lastObject?.localIdentifier, isRecents: false, isShared: true), c))
      }
    }
    PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil).enumerateObjects { c, _, _ in
      let res = PHAsset.fetchAssets(in: c, options: nil)
      if res.count > 0 {
        out.append((Album(id: c.localIdentifier, title: c.localizedTitle ?? "Album", count: res.count, coverAssetID: res.lastObject?.localIdentifier, isRecents: false, isShared: false), c))
      }
    }
    return out
  }

  /// Fetches the active album's assets for the chosen filter. Recents omits `sortDescriptors` so Photos returns true
  /// date-added order (indexed from the end so newly saved/AirDropped older clips sit first).
  private func reload() {
    guard canShow else { assets = nil; return }
    images.stopCachingImagesForAllAssets()
    cachedRange = 0..<0
    let o = PHFetchOptions()
    let selectedAlbum = albums.first { $0.id == album }
    let isRecents = selectedAlbum?.isRecents ?? (album == nil)
    reversedOrder = isRecents
    if !isRecents {
      o.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
    }
    switch kind {
    case .all:
      o.predicate = NSPredicate(format: "mediaType == %d OR mediaType == %d", PHAssetMediaType.video.rawValue, PHAssetMediaType.image.rawValue)
    case .videos:
      o.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.video.rawValue)
    case .photos:
      o.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
    case .live:
      o.predicate = NSPredicate(format: "mediaType == %d AND (mediaSubtypes & %d) != 0", PHAssetMediaType.image.rawValue, PHAssetMediaSubtype.photoLive.rawValue)
    }
    if let album, let collection = albumCollections[album] {
      assets = PHAsset.fetchAssets(in: collection, options: o)
    } else if isRecents, let recents = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumUserLibrary, options: nil).firstObject {
      assets = PHAsset.fetchAssets(in: recents, options: o)
    } else {
      reversedOrder = false
      o.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
      assets = PHAsset.fetchAssets(with: o)
    }
  }

  var albumTitle: String { albums.first { $0.id == album }?.title ?? "Recents" }

  nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
    Task { @MainActor in
      let now = PHPhotoLibrary.authorizationStatus(for: .readWrite)
      if now != self.status {
        self.status = now
        self.loadAlbumsAsync()
        self.reload()
        return
      }
      if let a = self.assets, let d = changeInstance.changeDetails(for: a) {
        self.assets = d.fetchResultAfterChanges
      }
    }
  }

  deinit {
    if watching { PHPhotoLibrary.shared().unregisterChangeObserver(self) }
  }

  /// The pick's id in the picker's chosen list, and back.
  static let prefix = "ph:"
  static func asset(_ id: String) -> PHAsset? {
    guard id.hasPrefix(prefix) else { return nil }
    return PHAsset.fetchAssets(withLocalIdentifiers: [String(id.dropFirst(prefix.count))], options: nil).firstObject
  }
}

/// Photos grid: filter pills (`All | Videos | Photos | Live`), optional Slot 0 Camera tile, smooth prefetched 3-column
/// thumbnails, and clean empty states.
struct PhotosLibraryGrid: View {
  let library: PhotosLibrary
  @Binding var chosen: [String]
  /// Trimmed parts kept before Add, keyed by `ph:<localIdentifier>`.
  var parts: [String: ClosedRange<Double>] = [:]
  /// Tapping a tile's picture opens it full screen (with Trim for videos), without copying it into the project until Add.
  var preview: ((String) -> Void)? = nil
  /// Replace mode: single tap selects an asset directly instead of multi-numbering.
  var singlePick: ((PHAsset) -> Void)? = nil
  /// Optional Camera action shown as the grid's first tile.
  var openCamera: (() -> Void)? = nil
  /// Whether to render the inline album header (false when a sheet's own header hosts `Recents ▾`).
  var showAlbumHeader = true
  var slots: TemplateSlotFilling? = nil
  var fillSlot: ((String, Bool, Double?) -> Void)? = nil

  var body: some View {
    VStack(spacing: 0) {
      if library.canShow {
        if showAlbumHeader {
          HStack(spacing: 14) {
            Menu {
              ForEach(library.albums) { a in Button("\(a.title) (\(a.count))") { library.album = a.id } }
            } label: {
              HStack(spacing: 4) {
                Text(library.albumTitle).font(.subheadline.weight(.semibold))
                Image(systemName: "chevron.down").font(.caption.weight(.semibold))
              }
              .foregroundStyle(VA.text)
            }
            .accessibilityIdentifier("timeline.photosAlbums")
            Spacer()
            if library.status == .limited {
              Button("Manage") { Self.manageLimitedAccess() }
                .font(.footnote.weight(.semibold)).foregroundStyle(VA.text)
                .accessibilityIdentifier("timeline.photosManage")
            }
          }
          .padding(.horizontal, 14).padding(.vertical, 8)
        }
        HStack(spacing: 8) {
          let kinds = PhotosLibrary.Kind.pickerCases
          ForEach(kinds, id: \.self) { k in
            let active = library.kind == k
            Button { library.kind = k } label: {
              Text(k.rawValue)
                .font(.footnote.weight(active ? .semibold : .regular))
                .foregroundStyle(active ? .black : VA.dim)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(active ? VA.gold : VA.card, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(active ? .isSelected : [])
            .accessibilityIdentifier("timeline.photosKind." + k.rawValue)
          }
          Spacer()
          if !showAlbumHeader && library.status == .limited {
            Button("Manage") { Self.manageLimitedAccess() }
              .font(.caption.weight(.semibold)).foregroundStyle(VA.gold)
              .accessibilityIdentifier("timeline.photosManage")
          }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)

        if library.assetCount == 0 && openCamera == nil {
          emptyGrid
        } else {
          ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
              if let openCamera, singlePick == nil {
                Button(action: openCamera) {
                  VStack(spacing: 6) {
                    Image(systemName: "camera.aperture")
                      .font(.system(size: 24, weight: .semibold))
                      .foregroundStyle(VA.gold)
                    Text("Camera")
                      .font(.caption.weight(.semibold))
                      .foregroundStyle(VA.text)
                  }
                  .frame(maxWidth: .infinity)
                  .aspectRatio(1, contentMode: .fit)
                  .background(EditorPalette.starterSurface)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open VidAgent Camera")
                .accessibilityIdentifier("timeline.photosCameraTile")
              }
              ForEach(0..<library.assetCount, id: \.self) { i in
                if let a = library.asset(at: i) {
                  PhotosTile(
                    library: library,
                    asset: a,
                    index: i,
                    chosen: $chosen,
                    part: parts[PhotosLibrary.prefix + a.localIdentifier],
                    preview: preview,
                    singlePick: singlePick,
                    slots: slots,
                    fillSlot: fillSlot
                  )
                  .id(a.localIdentifier)
                  .onAppear { library.prefetch(around: i) }
                }
              }
            }
            if library.assetCount == 0 {
              emptyGrid.padding(.top, 36)
            }
          }
          .accessibilityIdentifier("timeline.photosGrid")
        }
      } else if library.status == .notDetermined {
        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        VStack(spacing: 12) {
          Image(systemName: "photo.on.rectangle.angled").font(.system(size: 34)).foregroundStyle(VA.dim)
          Text("Photos access is off")
            .font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
          Text("Allow Photos access in Settings to browse Recents here, or use the Photos button above.")
            .font(.footnote).foregroundStyle(VA.dim).multilineTextAlignment(.center)
            .padding(.horizontal, 28)
          Button("Open Settings") {
            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
          }
          .font(.subheadline.weight(.semibold)).foregroundStyle(.black)
          .padding(.horizontal, 18).padding(.vertical, 9)
          .background(VA.gold, in: Capsule())
          .accessibilityIdentifier("timeline.photosSettings")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .task { await library.start() }
    .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
      Task { await library.refreshIfAuthorizationChanged() }
    }
  }

  private var emptyGrid: some View {
    VStack(spacing: 10) {
      Image(systemName: library.kind == .live ? "livephoto" : library.kind == .photos ? "photo" : "film")
        .font(.system(size: 30)).foregroundStyle(VA.dim)
      Text("No \(library.kind == .all ? "media" : library.kind.rawValue.lowercased()) in \(library.albumTitle)")
        .font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
      if library.kind != .all {
        Button("Show All") { library.kind = .all }
          .font(.footnote.weight(.semibold)).foregroundStyle(.black)
          .padding(.horizontal, 14).padding(.vertical, 7)
          .background(VA.gold, in: Capsule())
      } else if library.status == .limited {
        Button("Manage allowed photos") { Self.manageLimitedAccess() }
          .font(.footnote.weight(.semibold)).foregroundStyle(VA.gold)
      }
    }
    .padding(24)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .accessibilityIdentifier("timeline.photosEmpty")
  }

  /// The system's own sheet for changing which photos are allowed.
  static func manageLimitedAccess() {
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
    guard var top = scene?.keyWindow?.rootViewController else { return }
    while let p = top.presentedViewController { top = p }
    PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: top)
  }
}

/// Searchable album sheet with album cover thumbnails, counts, and Shared/Slow-Mo/Cinematic albums.
struct PhotosAlbumPickerSheet: View {
  let library: PhotosLibrary
  let dismiss: () -> Void
  @State private var query = ""

  private var filtered: [PhotosLibrary.Album] {
    let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !q.isEmpty else { return library.albums }
    return library.albums.filter { $0.title.localizedCaseInsensitiveContains(q) }
  }

  var body: some View {
    VStack(spacing: 0) {
      Capsule()
        .fill(VA.text.opacity(0.24))
        .frame(width: 36, height: 4)
        .padding(.top, 8).padding(.bottom, 6)
      HStack {
        Text("Albums")
          .font(.headline).foregroundStyle(VA.text)
        Spacer()
        Button(action: dismiss) {
          Image(systemName: "xmark")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(VA.text)
            .frame(width: 32, height: 32)
            .background(EditorPalette.starterSurface, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close albums")
      }
      .padding(.horizontal, 16).padding(.bottom, 10)

      HStack(spacing: 8) {
        Image(systemName: "magnifyingglass").font(.footnote).foregroundStyle(VA.dim)
        TextField("Search albums", text: $query)
          .font(.subheadline).foregroundStyle(VA.text)
          .autocorrectionDisabled()
        if !query.isEmpty {
          Button { query = "" } label: {
            Image(systemName: "xmark.circle.fill").font(.footnote).foregroundStyle(VA.dim)
          }
          .buttonStyle(.plain)
        }
      }
      .padding(.horizontal, 12).padding(.vertical, 9)
      .background(EditorPalette.starterSurface, in: RoundedRectangle(cornerRadius: 12))
      .padding(.horizontal, 16).padding(.bottom, 10)

      ScrollView {
        LazyVStack(spacing: 4) {
          ForEach(filtered) { a in
            let selected = (library.album ?? library.albums.first?.id) == a.id
            Button {
              library.album = a.id
              dismiss()
            } label: {
              HStack(spacing: 12) {
                AlbumCoverThumb(assetID: a.coverAssetID, images: library.images)
                  .frame(width: 52, height: 52)
                  .clipShape(RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 2) {
                  HStack(spacing: 6) {
                    Text(a.title)
                      .font(.subheadline.weight(.semibold))
                      .foregroundStyle(selected ? VA.gold : VA.text)
                    if a.isShared {
                      Text("Shared")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(VA.dim)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(EditorPalette.starterSurface, in: Capsule())
                    }
                  }
                  Text("\(a.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(VA.dim)
                }
                Spacer()
                if selected {
                  Image(systemName: "checkmark")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(VA.gold)
                }
              }
              .padding(.horizontal, 12).padding(.vertical, 8)
              .background(selected ? EditorPalette.starterSurface : .clear, in: RoundedRectangle(cornerRadius: 12))
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
          }
          if filtered.isEmpty {
            Text("No matching albums")
              .font(.footnote).foregroundStyle(VA.dim)
              .padding(.top, 36)
          }
        }
        .padding(.horizontal, 10).padding(.bottom, 24)
      }
    }
    .background(EditorPalette.sheetSurface.ignoresSafeArea())
    .preferredColorScheme(.dark)
  }
}

private struct AlbumCoverThumb: View {
  let assetID: String?
  let images: PHCachingImageManager
  @State private var image: UIImage?

  var body: some View {
    ZStack {
      EditorPalette.starterSurface
      if let image {
        Image(uiImage: image).resizable().scaledToFill()
      } else {
        Image(systemName: "photo.on.rectangle").font(.subheadline).foregroundStyle(VA.dim)
      }
    }
    .clipped()
    .task(id: assetID) {
      guard let assetID, let asset = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil).firstObject else { return }
      let o = PHImageRequestOptions()
      o.deliveryMode = .opportunistic
      o.isNetworkAccessAllowed = true
      o.resizeMode = .fast
      images.requestImage(for: asset, targetSize: CGSize(width: 140, height: 140), contentMode: .aspectFill, options: o) { img, _ in
        if let img { Task { @MainActor in image = img } }
      }
    }
  }
}

/// One of the library's tiles: its picture (tapped to preview & trim), a video's length, Slow-Mo / Live badge, and the
/// circle that chooses it.
private struct PhotosTile: View {
  let library: PhotosLibrary
  let asset: PHAsset
  let index: Int
  @Binding var chosen: [String]
  let part: ClosedRange<Double>?
  let preview: ((String) -> Void)?
  var singlePick: ((PHAsset) -> Void)? = nil
  var slots: TemplateSlotFilling? = nil
  var fillSlot: ((String, Bool, Double?) -> Void)? = nil
  @State private var picture: UIImage?

  var body: some View {
    let id = PhotosLibrary.prefix + asset.localIdentifier
    let number = chosen.firstIndex(of: id).map { $0 + 1 }
    let shownDuration = part.map { $0.upperBound - $0.lowerBound } ?? asset.duration
    let toggle = { if let i = chosen.firstIndex(of: id) { chosen.remove(at: i) } else { chosen.append(id) } }
    let isPhoto = asset.mediaType != .video
    let isSlowMo = asset.mediaType == .video && asset.mediaSubtypes.contains(.videoHighFrameRate)
    let isLive = asset.mediaType == .image && asset.mediaSubtypes.contains(.photoLive)
    let dim = slots?.dimmed(duration: isPhoto ? nil : asset.duration, photo: isPhoto) ?? false
    let fills = slots?.count(of: id) ?? 0
    Button(action: {
      if let singlePick { singlePick(asset) }
      else if slots != nil { fillSlot?(id, isPhoto, isPhoto ? nil : asset.duration) }
      else if let preview { preview(id) } else { toggle() }
    }) {
      ZStack(alignment: .bottomTrailing) {
        Color(VA.card).aspectRatio(1, contentMode: .fit)
          .overlay { if let picture { Image(uiImage: picture).resizable().scaledToFill().allowsHitTesting(false) } }
          .clipped()
        if asset.mediaType == .video {
          HStack(spacing: 3) {
            if isSlowMo {
              Image(systemName: "slowmo").font(.system(size: 9, weight: .bold))
            }
            Text(TimelineEditor.totalClock(shownDuration)).font(.caption2.monospacedDigit().weight(.medium))
          }
          .foregroundStyle(.white)
          .padding(.horizontal, 5).padding(.vertical, 2)
          .background(.black.opacity(0.45), in: Capsule())
          .padding(5)
        } else if isLive {
          Image(systemName: "livephoto")
            .font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
            .padding(4).background(.black.opacity(0.45), in: Circle())
            .padding(5)
        }
      }
      .overlay(alignment: .bottomLeading) {
        if part != nil {
          Image(systemName: "scissors").font(.system(size: 10, weight: .bold)).foregroundStyle(.black)
            .frame(width: 20, height: 20).background(VA.gold, in: Circle()).padding(5)
            .accessibilityIdentifier("timeline.photosTrimmed.\(index)")
        }
      }
    }
    .buttonStyle(.plain)
    .opacity(dim ? 0.35 : 1)
    .disabled(dim)
    .accessibilityLabel(asset.mediaType == .video ? "Video \(index + 1), picture" : "Photo \(index + 1), picture")
    .accessibilityValue(slots != nil ? (fills > 0 ? "×\(fills)" : dim && slots?.next != nil ? "Too short" : "")
                        : asset.mediaType == .video ? TimelineEditor.totalClock(shownDuration) : "")
    .accessibilityIdentifier("timeline.photosPreview.\(index)")
    .overlay(alignment: .topTrailing) {
      if singlePick != nil {
        EmptyView()
      } else if slots != nil {
        TemplateSlotCount(count: fills)
      } else {
        Button(action: toggle) { PickCircle(number: number) }
          .buttonStyle(.plain)
          .accessibilityLabel(spokenPick)
          .accessibilityValue(spoken(number))
          .accessibilityIdentifier("timeline.photosItem.\(index)")
      }
    }
    .task(id: asset.localIdentifier) {
      picture = nil
      let o = PHImageRequestOptions()
      o.deliveryMode = .opportunistic
      o.isNetworkAccessAllowed = true
      o.resizeMode = .fast
      let side = 300 * UIScreen.main.scale / 3
      for await image in Self.pictures(library.images, asset, CGSize(width: side, height: side), o) { picture = image }
    }
  }

  // (worked out apart from the tile: inside it, Xcode 27.3's compiler gives up on them)
  private var spokenPick: String {
    let what: String = asset.mediaType == .video ? "Video" : "Photo"
    return "\(what) \(index + 1)\(part != nil ? ", trimmed" : "")"
  }
  private func spoken(_ number: Int?) -> String { number.map { String($0) } ?? "" }

  /// The tile's picture: a quick one first, then the better one (opportunistic delivery).
  private static func pictures(_ m: PHCachingImageManager, _ a: PHAsset, _ size: CGSize, _ o: PHImageRequestOptions) -> AsyncStream<UIImage> {
    AsyncStream { out in
      let id = m.requestImage(for: a, targetSize: size, contentMode: .aspectFill, options: o) { image, info in
        if let image { out.yield(image) }
        let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
        if !degraded { out.finish() }
      }
      out.onTermination = { _ in m.cancelImageRequest(id) }
    }
  }
}
