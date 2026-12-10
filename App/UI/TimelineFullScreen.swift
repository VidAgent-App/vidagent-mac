// Watching the video full screen from the editor: the button at the left of the row under the preview hides everything
// but the preview, which fills the screen in the video's own shape on black, the status bar hidden, with a bar along the
// bottom that stays: a filmstrip of the clips to scrub on, with the playhead, and under it Play (Pause while playing), the
// time and the total, and Edit to go back. The preview is the editor's own (TimelineEditor), so captions, texts, stickers
// and effects show as they do there; the playhead is where full screen left it on the way back.
import SwiftUI
import UIKit
import VideoAgentCore

/// Expanded full-screen bottom bar: proportional overflow-free filmstrip + playhead-isolated 60fps updates + gold playhead + Edit return pill.
struct FullScreenRow: View {
  let model: TimelineEditorModel
  let exit: () -> Void

  var body: some View {
    VStack(spacing: 8) {
      // Live scrubbable clip filmstrip across the full width (filmstrip isolated from 60fps playhead ticks)
      GeometryReader { geo in
        let w = max(1, geo.size.width)
        let total = length
        ZStack(alignment: .leading) {
          FullScreenStripFrames(model: model, pieces: model.cut.pieces, totalLength: total, width: w, revision: model.filmstrip.revision)
            .equatable()

          // Playhead-isolated live gold playhead bar (re-renders only this 3pt bar at 60fps)
          PlayheadReader(model: model) { time in
            let frac = CGFloat(min(1, max(0, time / total)))
            let x = max(0, min(w - 3, frac * w - 1.5))
            VStack(spacing: 0) {
              Capsule()
                .fill(.white)
                .frame(width: 3, height: 0)
              Capsule()
                .fill(.white)
                .frame(width: 2.5, height: 40)
            }
            .shadow(color: .black.opacity(0.65), radius: 2)
            .offset(x: max(0, min(w - 3, x - 0)))
            .allowsHitTesting(false)
          }

          // Real invisible Slider overlaid for native VoiceOver & XCUITest slider scrubbing;
          // simultaneous DragGesture below gives instant tap/drag-anywhere scrubbing on the filmstrip.
          FullScreenScrubSlider(model: model, total: total, width: w)
        }
        .contentShape(Rectangle())
        .simultaneousGesture(
          DragGesture(minimumDistance: 0)
            .onChanged { g in
              model.pause()
              let pct = Double(max(0, min(1, g.location.x / w)))
              model.scrub(to: pct * total)
            }
        )
      }
      .frame(height: 40)
      .padding(.horizontal, 14)

      // Compact transport row: Play · Time / Total · Edit return pill
      HStack(spacing: 12) {
        Button { model.togglePlay() } label: {
          Image(systemName: model.playing ? "pause.fill" : "play.fill").font(.system(size: 18)).frame(width: 40, height: 38)
        }
        .disabled(model.cut.pieces.isEmpty)
        .accessibilityLabel(model.playing ? "Pause" : "Play")
        .accessibilityIdentifier("timeline.fullScreenPlay")

        HStack(spacing: 4) {
          PlayheadReader(model: model) { time in
            Text(TimelineEditor.clock(time)).font(.caption.weight(.semibold).monospacedDigit())
              .accessibilityIdentifier("timeline.fullScreenTime")
          }
          Text("/").font(.caption2).foregroundStyle(.white.opacity(0.45))
          Text(TimelineEditor.totalClock(model.cut.videoLength)).font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.65))
            .accessibilityIdentifier("timeline.fullScreenTotal")
        }

        Spacer()

        Button(action: exit) {
          HStack(spacing: 5) {
            Image(systemName: "chevron.up").font(.system(size: 12, weight: .bold))
            Text("Edit").font(.footnote.weight(.semibold))
          }
          .foregroundStyle(.black)
          .padding(.horizontal, 14).padding(.vertical, 7)
          .background(.white, in: Capsule())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.cancelAction)
        .accessibilityLabel("Exit full screen")
        .accessibilityIdentifier("timeline.fullScreenExit")
      }
      .foregroundStyle(.white)
      .padding(.horizontal, 14)
    }
    .padding(.top, 6).padding(.bottom, 8)
    .background(Color.black.opacity(0.88))
  }

  /// The scrub bar's end (never 0, which a slider can't take).
  private var length: Double { max(0.01, model.cut.videoLength) }
}

/// Playhead-isolated VoiceOver / UI-test slider overlaid on the full-screen filmstrip.
private struct FullScreenScrubSlider: View {
  let model: TimelineEditorModel
  let total: Double
  let width: CGFloat
  var body: some View {
    PlayheadReader(model: model) { time in
      Slider(value: Binding(get: { min(total, max(0, time)) }, set: { model.pause(); model.scrub(to: $0) }), in: 0...total)
        .opacity(0.011)
        .frame(width: width, height: 40)
        .accessibilityLabel("Playhead")
        .accessibilityIdentifier("timeline.fullScreenScrub")
    }
  }
}

/// Static proportional clip filmstrip rendered once per edit/revision (never re-diffed during 60fps playback, never overflows).
private struct FullScreenStripFrames: View, Equatable {
  let model: TimelineEditorModel
  let pieces: [TimelineCut.Piece]
  let totalLength: Double
  let width: CGFloat
  let revision: Int

  static func == (a: Self, b: Self) -> Bool {
    a.model === b.model && a.pieces == b.pieces && a.totalLength == b.totalLength && a.width == b.width && a.revision == b.revision
  }

  var body: some View {
    let tiles = Self.layoutTiles(pieces: pieces, totalLength: totalLength, width: width)
    Canvas(rendersAsynchronously: false) { ctx, size in
      let h = size.height
      for tile in tiles {
        let rect = CGRect(x: tile.x, y: 0, width: tile.w, height: h)
        if let img = model.filmstrip.frame(tile.clip, at: tile.sourceTime) {
          let resolved = ctx.resolve(Image(uiImage: img))
          // Aspect-fill crop into rect
          let iw = max(1, img.size.width), ih = max(1, img.size.height)
          let scale = max(rect.width / iw, rect.height / ih)
          let drawW = iw * scale, drawH = ih * scale
          let drawRect = CGRect(x: rect.midX - drawW / 2, y: rect.midY - drawH / 2, width: drawW, height: drawH)
          ctx.drawLayer { layer in
            layer.clip(to: Path(rect))
            layer.draw(resolved, in: drawRect)
          }
        } else {
          ctx.fill(Path(rect), with: .color(Color(white: 0.18)))
        }
        if tile.x > 0.5 {
          ctx.fill(Path(CGRect(x: tile.x - 0.5, y: 0, width: 1, height: h)), with: .color(.black.opacity(0.75)))
        }
      }
    }
    .frame(width: width, height: 34)
    .clipShape(RoundedRectangle(cornerRadius: 7))
    .overlay {
      RoundedRectangle(cornerRadius: 7).strokeBorder(.white.opacity(0.18), lineWidth: 1)
    }
    .allowsHitTesting(false)
  }

  private struct Tile { let x: CGFloat; let w: CGFloat; let clip: String; let sourceTime: Double }

  /// Computes strictly proportional, overflow-free tile rects across `[0, width]` regardless of clip count (1 to 200+).
  private static func layoutTiles(pieces: [TimelineCut.Piece], totalLength: Double, width: CGFloat) -> [Tile] {
    guard !pieces.isEmpty, width > 0, totalLength > 0 else { return [] }
    // When clip count is high enough that raw proportional tiles get tiny (< 10pt average), sample evenly-spaced buckets
    // mapped directly onto timeline time so total width is ALWAYS exactly `width` and playhead maps 1:1 to time.
    let maxBuckets = max(1, Int((width / 18).rounded(.down)))
    if pieces.count > maxBuckets {
      let count = maxBuckets
      let bucketW = width / CGFloat(count)
      var starts: [Double] = []
      starts.reserveCapacity(pieces.count)
      var acc = 0.0
      for p in pieces { starts.append(acc); acc += p.length }
      return (0..<count).map { k in
        let t = (Double(k) + 0.5) / Double(count) * totalLength
        // Binary search piece at time t
        var lo = 0, hi = pieces.count - 1
        while lo < hi {
          let mid = (lo + hi + 1) / 2
          if starts[mid] <= t { lo = mid } else { hi = mid - 1 }
        }
        let p = pieces[lo]
        let local = max(0, min(p.length, t - starts[lo]))
        let src = p.photo ? 0 : min(max(p.source(at: local), min(p.a, p.b)), max(p.a, p.b))
        return Tile(x: CGFloat(k) * bucketW, w: bucketW, clip: p.clip, sourceTime: src)
      }
    }
    // Proportional exact shares summing strictly to `width` (no per-tile min-width inflation that causes overflow!)
    var out: [Tile] = []
    out.reserveCapacity(pieces.count)
    var cursor: CGFloat = 0
    for (idx, p) in pieces.enumerated() {
      let share = CGFloat(max(0, p.length) / totalLength)
      let w = idx == pieces.count - 1 ? max(0, width - cursor) : max(1, share * width)
      let src = p.photo ? 0 : (p.a + p.b) / 2
      out.append(Tile(x: cursor, w: min(w, max(0, width - cursor)), clip: p.clip, sourceTime: src))
      cursor += w
    }
    return out
  }
}
