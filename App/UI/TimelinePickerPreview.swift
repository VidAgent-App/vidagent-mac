// The media picker's preview and Trim: when adding (the timeline's + or Add overlay), a tap on a tile's picture (not
// its circle) opens it on its own page, playing, with a scrub bar, the select circle at the top right, Trim at the
// bottom left (a video's only) and Add (n) at the bottom right. Trim shows the clip's filmstrip in a yellow frame with
// a handle at each end and "Selected 14.7s" above it; ✓ goes back to the grid with the clip chosen and only that part
// kept (the tile then wears a scissors badge and its length is the part's), and opened again the ends are where they
// were left. The piece lands as that part (TimelineCut.insert / addClipOverlay `part`), and its ends pull back out to
// what was cut off. Nothing here changes the edit: Add (n) does, one undo step.
import SwiftUI
import AVFoundation
import Photos
import VideoAgentCore

struct PickerPreview: View {
  enum Source {
    case clip(ImportedClip)
    case asset(PHAsset)
    case libraryCard(LibraryCard, TimelineCut.Shape)
    case libraryMotion(LibraryMotion, TimelineCut.Shape)

    var isPhoto: Bool {
      switch self {
      case .clip(let c): return c.kind == .photo
      case .asset(let a): return a.mediaType != .video
      case .libraryCard, .libraryMotion: return true
      }
    }
    var label: String {
      switch self {
      case .clip(let c): return c.id
      case .asset(let a): return a.mediaType == .video ? "Video" : "Photo"
      case .libraryCard(let c, _): return c.name
      case .libraryMotion(let m, _): return m.name
      }
    }
  }
  let source: Source
  /// Its number among the picks, nil when it isn't chosen.
  let number: Int?
  /// How many are chosen (Add (n) counts this one too once Add chooses it).
  let chosenCount: Int
  /// The part chosen with Trim (source seconds), nil for all of it.
  let part: ClosedRange<Double>?
  let toggle: () -> Void
  let trimmed: (ClosedRange<Double>) -> Void
  let add: () -> Void
  /// Picks from Photos are still coming in: Add waits for them, as the grid's does.
  var waiting = false
  let back: () -> Void
  @State private var player = AVPlayer()
  @State private var looper: Any?
  @State private var total = 0.0
  @State private var now = 0.0
  @State private var playing = true
  @State private var scrubbing = false
  /// Trim is open, with the ends being dragged.
  @State private var trimming = false
  @State private var from = 0.0
  @State private var to = 0.0
  @State private var frames: [UIImage] = []
  @State private var photo: UIImage?
  @State private var loading = false
  @State private var loadFailed = false
  @State private var retryToken = 0

  private var isPhoto: Bool { source.isPhoto }
  /// The part the player keeps to: Trim's ends while it's open, else all of it.
  private var loop: ClosedRange<Double> { trimming ? from...max(from, to) : 0...max(0, total) }

  var body: some View {
    VStack(spacing: 0) {
      if trimming { trimBar } else { topBar }
      picture
      if !isPhoto {
        if trimming { trimmer } else { scrubBar }
      }
      if trimming { trimButtons } else { bottomBar }
    }
    .background(VA.bg.ignoresSafeArea())
    .task(id: retryToken) { await load() }
    .onDisappear { player.pause(); if let looper { player.removeTimeObserver(looper); self.looper = nil } }
  }

  // MARK: the page

  private var topBar: some View {
    HStack {
      Button(action: { player.pause(); back() }) {
        Image(systemName: "chevron.left").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44)
      }
      .accessibilityLabel("Back")
      .accessibilityIdentifier("timeline.pickerPreviewBack")
      Spacer()
      Button(action: toggle) { PickCircle(number: number) }
        .buttonStyle(.plain)
        .accessibilityLabel(number == nil ? "Choose" : "Chosen")
        .accessibilityValue(number.map(String.init) ?? "")
        .accessibilityIdentifier("timeline.pickerPreviewSelect")
    }
    .foregroundStyle(VA.text)
    .padding(.horizontal, 8)
  }

  @ViewBuilder private var picture: some View {
    Group {
      if loadFailed {
        VStack(spacing: 12) {
          Image(systemName: "icloud.slash").font(.system(size: 32)).foregroundStyle(VA.dim)
          Text("Couldn't load preview")
            .font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
          Text("Check your connection if this item is stored in iCloud.")
            .font(.footnote).foregroundStyle(VA.dim).multilineTextAlignment(.center)
            .padding(.horizontal, 32)
          Button("Retry") {
            loadFailed = false
            retryToken += 1
          }
          .font(.subheadline.weight(.semibold)).foregroundStyle(.black)
          .padding(.horizontal, 18).padding(.vertical, 9)
          .background(VA.gold, in: Capsule())
          .accessibilityIdentifier("timeline.pickerPreviewRetry")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
      } else if isPhoto {
        Color.black.overlay {
          if let photo { Image(uiImage: photo).resizable().scaledToFit() }
          else if loading { ProgressView().tint(.white) }
        }
      } else {
        PlayerLayerView(player: player)
          .overlay {
            if loading {
              ProgressView().tint(.white)
            } else if !playing && !trimming {
              Image(systemName: "play.fill").font(.system(size: 34)).foregroundStyle(.white.opacity(0.85)).shadow(radius: 4)
            }
          }
          .contentShape(Rectangle())
          .onTapGesture { playing ? pause() : resume() }
          .accessibilityElement()
          .accessibilityLabel(source.label)
          .accessibilityAddTraits(.isButton)
          .accessibilityValue(playing ? "Playing" : "Paused")
          .accessibilityIdentifier("timeline.pickerPreviewPlayer")
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .padding(.top, 8)
  }

  private var scrubBar: some View {
    HStack(spacing: 10) {
      Text(TimelineEditor.clock(now)).font(.caption.monospacedDigit()).foregroundStyle(VA.text)
      Slider(value: Binding(get: { now }, set: { now = $0; seek($0) }), in: 0...max(0.1, total), onEditingChanged: { editing in
        scrubbing = editing
        if editing { player.pause() } else if playing { player.play() }
      })
      .tint(VA.text)
      .accessibilityLabel("Scrub")
      .accessibilityIdentifier("timeline.pickerPreviewScrub")
      Text(TimelineEditor.clock(total)).font(.caption.monospacedDigit()).foregroundStyle(VA.dim)
    }
    .padding(.horizontal, 16).padding(.top, 12)
  }

  private var bottomBar: some View {
    HStack {
      if !isPhoto {
        Button { openTrim() } label: {
          Label("Trim", systemImage: "scissors").font(.subheadline.weight(.semibold)).frame(minHeight: 44)
        }
        .foregroundStyle(VA.text)
        .accessibilityIdentifier("timeline.pickerTrim")
      }
      Spacer()
      Button { player.pause(); add() } label: {
        Text("Add (\(chosenCount + (number == nil ? 1 : 0)))").font(.subheadline.weight(.semibold)).foregroundStyle(.black)
          .padding(.horizontal, 16).padding(.vertical, 9).background(VA.gold, in: RoundedRectangle(cornerRadius: 8))
      }
      .disabled(waiting)
      .opacity(waiting ? 0.5 : 1)
      .accessibilityIdentifier("timeline.pickerPreviewAdd")
    }
    .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 20)
  }

  // MARK: Trim

  private var trimBar: some View {
    Text(String(format: "Selected %.1fs", max(0, to - from)))
      .font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(VA.text)
      .frame(maxWidth: .infinity, minHeight: 44)
      .accessibilityIdentifier("timeline.pickerTrimLength")
  }

  private var trimmer: some View {
    // (a handle held: paused on the moment under it, not looped back to the part's start; let go, the part plays)
    PartTrimmer(total: total, frames: frames, from: $from, to: $to, dragging: { t in pause(); seek(t) }, dropped: { resume(at: from) })
      .frame(height: 56)
      .padding(.horizontal, 16).padding(.top, 16)
  }

  private var trimButtons: some View {
    HStack {
      Button { trimming = false; resume(at: 0) } label: {
        Image(systemName: "xmark").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44)
      }
      .accessibilityLabel("Cancel")
      .accessibilityIdentifier("timeline.pickerTrimCancel")
      Spacer()
      Text("Trim").font(.subheadline.weight(.semibold))
      Spacer()
      Button {
        player.pause()
        trimmed(from...max(from, to))
      } label: {
        Image(systemName: "checkmark").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44)
      }
      .accessibilityLabel("Done")
      .accessibilityIdentifier("timeline.pickerTrimDone")
    }
    .foregroundStyle(VA.text)
    .padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 20)
  }

  private func openTrim() {
    guard total > 0 else { return }
    // opened again, the ends are where they were left
    from = part?.lowerBound ?? 0
    to = min(total, part?.upperBound ?? total)
    trimming = true
    resume(at: from)
  }

  // MARK: playing

  private func load() async {
    loadFailed = false
    switch source {
    case .clip(let clip):
      if isPhoto {
        loading = true
        let file = clip.file
        let loaded = await Task.detached(priority: .userInitiated) {
          PhotoLoader.load(file, maxSide: 1600).map { UIImage(cgImage: $0) }
        }.value
        loading = false
        if let loaded { photo = loaded } else { loadFailed = true }
        return
      }
      await loadVideo(AVURLAsset(url: clip.file))
    case .asset(let asset):
      // read directly from Photos (never copied into the video's media until Add, keeping the Photos prompt's promise)
      loading = true
      if isPhoto {
        let o = PHImageRequestOptions()
        o.deliveryMode = .opportunistic
        o.isNetworkAccessAllowed = true
        o.resizeMode = .fast
        let mgr = PHImageManager.default()
        let stream = AsyncStream<UIImage> { out in
          let id = mgr.requestImage(for: asset, targetSize: CGSize(width: 1600, height: 1600), contentMode: .aspectFit, options: o) { img, info in
            if let img { out.yield(img) }
            let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
            if !degraded { out.finish() }
          }
          out.onTermination = { _ in mgr.cancelImageRequest(id) }
        }
        for await img in stream {
          guard !Task.isCancelled else { return }
          photo = img
          loading = false
        }
        loading = false
        if photo == nil { loadFailed = true }
        return
      }
      let avAsset = await Self.requestAVAsset(asset)
      loading = false
      guard !Task.isCancelled else { return }
      guard let avAsset else { loadFailed = true; return }
      await loadVideo(avAsset)
    case .libraryCard(let card, let shape):
      loading = true
      let aspect = min(4, max(0.25, shape.aspect))
      let w = aspect < 1 ? Int(720 * aspect) : 720
      let h = aspect < 1 ? 720 : Int(720 / aspect)
      let rendered: UIImage? = await Task.detached(priority: .userInitiated) {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("preview-card-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard (try? card.write(to: tmp, width: w, height: h)) != nil else { return nil }
        return PhotoLoader.load(tmp, maxSide: 1200).map { UIImage(cgImage: $0) }
      }.value
      loading = false
      if let rendered { photo = rendered } else { loadFailed = true }
    case .libraryMotion(let motion, let shape):
      loading = true
      let aspect = min(4, max(0.25, shape.aspect))
      let w = aspect < 1 ? Int(720 * aspect) : 720
      let h = aspect < 1 ? 720 : Int(720 / aspect)
      let cg = await Task.detached(priority: .userInitiated) {
        motion.picture(width: w, height: h, at: motion.stillAt)
      }.value
      loading = false
      if let cg { photo = UIImage(cgImage: cg) } else { loadFailed = true }
    }
  }

  private func loadVideo(_ asset: AVAsset) async {
    let dur = (try? await asset.load(.duration).seconds) ?? 0
    total = dur.isFinite && dur > 0 ? dur : 0
    guard !Task.isCancelled else { return }              // (closed while it was read: nothing left playing)
    guard total > 0 else { loadFailed = true; return }
    let item = await SDRPlayer.item(asset: asset)
    guard !Task.isCancelled else { return }
    player.replaceCurrentItem(with: item)
    if let looper { player.removeTimeObserver(looper); self.looper = nil }
    // round and round: all of it, or Trim's part while it's open
    looper = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 20), queue: .main) { t in
      MainActor.assumeIsolated {
        guard !scrubbing else { return }
        now = t.seconds
        if playing, t.seconds >= loop.upperBound - 0.05 { resume(at: loop.lowerBound) }
      }
    }
    resume(at: part?.lowerBound ?? 0)
    let gen = AVAssetImageGenerator(asset: asset)
    gen.appliesPreferredTrackTransform = true
    gen.maximumSize = CGSize(width: 120, height: 120)
    var out: [UIImage] = []
    for k in 0..<10 {
      if Task.isCancelled { return }
      if let cg = try? await gen.image(at: CMTime(seconds: total * (Double(k) + 0.5) / 10, preferredTimescale: 600)).image { out.append(UIImage(cgImage: cg)) }
    }
    frames = out
  }

  /// A video in the Photos library as it plays, read from Photos (downloaded from iCloud when it has to be). Nothing is
  /// copied into the video's media. (PartChooser uses it too, for a template slot's highlight moment.)
  static func requestAVAsset(_ asset: PHAsset) async -> AVAsset? {
    let o = PHVideoRequestOptions()
    o.deliveryMode = .automatic
    o.version = .current
    o.isNetworkAccessAllowed = true
    let mgr = PHImageManager.default()
    final class Box: @unchecked Sendable { var id: PHImageRequestID = PHInvalidImageRequestID; var done = false; let lock = NSLock() }
    let box = Box()
    return await withTaskCancellationHandler {
      await withCheckedContinuation { cont in
        let reqID = mgr.requestAVAsset(forVideo: asset, options: o) { av, _, _ in
          box.lock.lock()
          let first = !box.done
          box.done = true
          box.lock.unlock()
          if first { cont.resume(returning: av) }
        }
        box.lock.lock()
        box.id = reqID
        box.lock.unlock()
      }
    } onCancel: {
      box.lock.lock()
      let reqID = box.id
      box.lock.unlock()
      if reqID != PHInvalidImageRequestID { mgr.cancelImageRequest(reqID) }
    }
  }

  private func seek(_ t: Double) {
    player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
  }
  private func resume(at t: Double? = nil) {
    if let t { seek(t); now = t }
    playing = true
    player.play()
  }
  private func pause() { playing = false; player.pause() }
}

/// A tile's select circle: empty, or its number in the order chosen.
struct PickCircle: View {
  let number: Int?
  var body: some View {
    Group {
      if let number {
        Text("\(number)").font(.caption.weight(.bold)).foregroundStyle(.black)
          .frame(width: 22, height: 22).background(VA.gold, in: Circle())
      } else {
        Circle().strokeBorder(.white, lineWidth: 1.5).background(Circle().fill(.black.opacity(0.25))).frame(width: 22, height: 22)
      }
    }
    .shadow(color: .black.opacity(0.3), radius: 2)
    .frame(width: 44, height: 44)
    .contentShape(Rectangle())
  }
}

struct PartTrimmer: View {
  let total: Double
  let frames: [UIImage]
  @Binding var from: Double
  @Binding var to: Double
  /// A handle is being dragged: the moment under it, to show.
  let dragging: (Double) -> Void
  let dropped: () -> Void
  @State private var base: Double?
  private let handle: CGFloat = 16
  /// The shortest part, as the timeline's shortest piece.
  private let shortest = 0.1

  var body: some View {
    GeometryReader { geo in
      let w = max(1, geo.size.width - handle * 2), h = geo.size.height
      let x = { (t: Double) in handle + CGFloat(t / max(total, 0.001)) * w }
      ZStack(alignment: .topLeading) {
        HStack(spacing: 0) {
          ForEach(frames.indices, id: \.self) { k in
            Image(uiImage: frames[k]).resizable().scaledToFill()
              .frame(width: w / CGFloat(max(1, frames.count)), height: h).clipped()
          }
        }
        .frame(width: w, height: h, alignment: .leading)
        .background(VA.card)
        .clipped()
        .offset(x: handle)
        .allowsHitTesting(false)
        // what's left out, dimmed
        Path { p in
          p.addRect(CGRect(x: handle, y: 0, width: w, height: h))
          p.addRect(CGRect(x: x(from), y: 0, width: max(0, x(to) - x(from)), height: h))
        }
        .fill(.black.opacity(0.6), style: FillStyle(eoFill: true))
        .allowsHitTesting(false)
        // the yellow frame
        RoundedRectangle(cornerRadius: 0).strokeBorder(VA.gold, lineWidth: 3)
          .frame(width: max(0, x(to) - x(from)) + handle * 2, height: h)
          .offset(x: x(from) - handle)
          .allowsHitTesting(false)
        end(left: true, at: x(from) - handle, height: h, width: w)
        end(left: false, at: x(to), height: h, width: w)
      }
    }
  }

  private func end(left: Bool, at x: CGFloat, height h: CGFloat, width w: CGFloat) -> some View {
    RoundedRectangle(cornerRadius: 3).fill(VA.gold)
      .overlay { Capsule().fill(.black.opacity(0.75)).frame(width: 3, height: h * 0.42) }
      .frame(width: handle, height: h)
      .contentShape(Rectangle().inset(by: -10))
      .offset(x: x)
      .gesture(
        DragGesture(minimumDistance: 0)
          .onChanged { g in
            let start = base ?? (left ? from : to)
            if base == nil { base = start }
            let t = start + Double(g.translation.width / w) * total
            if left { from = min(max(0, t), to - shortest) } else { to = max(min(total, t), from + shortest) }
            dragging(left ? from : to)
          }
          .onEnded { _ in base = nil; dropped() }
      )
      .accessibilityElement()
      .accessibilityLabel(left ? "Start" : "End")
      .accessibilityValue(String(format: "%.1f seconds", left ? from : to))
      .accessibilityAdjustableAction { d in
        let step = d == .increment ? 1.0 : -1.0
        if left { from = min(max(0, from + step), to - shortest) } else { to = max(min(total, to + step), from + shortest) }
        dropped()
      }
      .accessibilityIdentifier(left ? "timeline.pickerTrimStart" : "timeline.pickerTrimEnd")
  }
}
