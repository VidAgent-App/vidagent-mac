// Collage from the media picker: with two or more ticked in the timeline's + picker, Collage shows beside Add (n). It
// opens the layouts for that many (grids that fill the frame, each drawn with its cells numbered in the order tapped);
// a tap on one puts the picks in it: the first a clip on the main track at the nearest cut, the rest overlays over it,
// each filling its cell, as long as the shortest video, one undo step (TimelineCut.addCollage,
// TimelineCutCollage.swift). Up to 7 (TimelineCut.collageMost).
import SwiftUI
import VideoAgentCore

extension TimelineEditorModel {
  /// Collage's picks in `layout`, at the cut nearest the playhead: one undo step ("Collage"); nothing selected after, the
  /// playhead on its start, as Add (n) leaves it.
  func addCollage(_ picks: [ReplacePick], layout: CollageLayout) async {
    guard picks.count >= 2 else { await addClips(picks); return }
    pause()
    var made: [TimelineCut.CollagePick] = []
    for p in picks {
      // (its upright pixels as its crop is measured: a clip the edit turns, turned, as Overlay and Maintrack read it)
      let measured = await uprightPixels(p.clip, photo: p.photo)
      var upright = measured
      if upright == nil { upright = await Self.uprightSize(p.file, photo: p.photo) }
      guard let size = upright, size.width > 0, size.height > 0 else { show("Couldn't make a collage of those"); return }
      made.append(.init(clip: p.clip, photo: p.photo, length: p.photo ? Self.photoLength : p.sourceLength ?? 0, part: p.photo ? nil : p.part, upright: size))
      clipOverlayWholes[p.clip] = size
      clipOverlayAspects[p.clip] = Double(size.width / size.height)
    }
    let cuts = cut.starts + [cut.duration]
    let at = cuts.indices.min { abs(cuts[$0] - time) < abs(cuts[$1] - time) } ?? cut.pieces.count
    var placed: Int?
    change("Collage") { c in placed = c.addCollage(made, layout: layout, at: at, photoLength: Self.photoLength); return placed != nil }
    guard let placed, cut.pieces.indices.contains(placed) else {
      let note = picks.count > TimelineCut.collageMost ? "A collage takes up to \(TimelineCut.collageMost)"
        : TimelineCut.collageLength(made, photoLength: Self.photoLength) < TimelineCut.shortest - 1e-9 ? "Too short for a collage"
        : Self.clipOverlayLimitNote
      show(note, for: 2)
      return
    }
    for p in picks { filmstrip.add(p.clip, file: p.file, photo: p.photo) }
    selected = nil
    selectedClipOverlay = nil
    scrub(to: cut.starts[placed])
    syncClipOverlayPlayers()
  }
}

/// Collage's layouts for the picks, over the picker: each a little frame of the video's shape with its cells numbered;
/// a tap makes the collage. ✕ goes back to the picker with the picks as they were.
struct CollageLayouts: View {
  let count: Int
  /// The video's width over its height.
  let aspect: Double
  let pick: (CollageLayout) -> Void
  let back: () -> Void

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Button(action: back) {
          Image(systemName: "xmark").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44)
        }
        .accessibilityLabel("Back")
        .accessibilityIdentifier("timeline.collageBack")
        Spacer()
        Text("Collage").font(.headline)
        Spacer()
        Color.clear.frame(width: 44, height: 44)
      }
      .foregroundStyle(VA.text)
      .padding(.horizontal, 8)
      let layouts = CollageLayout.layouts(for: count)
      if layouts.isEmpty {
        Spacer()
        Text("A collage takes 2 to \(TimelineCut.collageMost). Untick some to make one.")
          .font(.subheadline).foregroundStyle(VA.dim).multilineTextAlignment(.center).padding(24)
          .accessibilityIdentifier("timeline.collageTooMany")
        Spacer()
      } else {
        ScrollView {
          LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16), count: 4), spacing: 16) {
            ForEach(layouts) { l in
              Button { pick(l) } label: { tile(l) }
                .buttonStyle(.plain)
                .accessibilityLabel(Self.name(l))
                .accessibilityIdentifier("timeline.collageLayout." + l.id)
            }
          }
          .padding(16)
        }
      }
    }
    .background(VA.bg.ignoresSafeArea())
  }

  private func tile(_ l: CollageLayout) -> some View {
    GeometryReader { geo in
      let s = geo.size
      ZStack(alignment: .topLeading) {
        ForEach(l.cells.indices, id: \.self) { k in
          let c = l.cells[k]
          let cw: CGFloat = max(1, c.width * s.width - 3)
          let ch: CGFloat = max(1, c.height * s.height - 3)
          let ox: CGFloat = c.minX * s.width + 1.5
          let oy: CGFloat = c.minY * s.height + 1.5
          let label = "\(k + 1)"
          RoundedRectangle(cornerRadius: 6, style: .continuous).fill(EditorPalette.starterSurface)
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(VA.gold.opacity(0.42), lineWidth: 1))
            .overlay(Text(label).font(.caption.weight(.bold)).foregroundStyle(VA.gold))
            .frame(width: cw, height: ch)
            .offset(x: ox, y: oy)
        }
      }
    }
    .aspectRatio(max(0.2, aspect), contentMode: .fit)
    .frame(maxHeight: 220)
  }

  /// "3 rows", "1 over 2", "2 columns", "1 beside 3": what the layout's tile says to VoiceOver.
  static func name(_ l: CollageLayout) -> String {
    let parts = l.id.split(separator: "-").dropFirst().map(String.init)
    let rows = l.id.hasPrefix("rows")
    if parts.allSatisfy({ $0 == "1" }) { return "\(parts.count) " + (rows ? "rows" : "columns") }
    return parts.joined(separator: rows ? " over " : " beside ")
  }
}
