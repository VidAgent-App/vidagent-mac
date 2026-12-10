// The cover's Layers: Layers in the row under the cover (left of Compare) shows a see-through list over the cover's
// right side, one tile per thing on it, the front-most first: a text as its words in plain grey type (an empty one
// blank), a sticker or photo as its picture; each with − to take it off and ≡ to drag it (or hold the tile and drag):
// the others slide to open a gap and letting go drops it there, lit for a moment, one step. The frame is pinned last
// and doesn't move. A tile tapped selects its layer on the cover, and the selected one's tile is outlined. The list
// stays open across the tabs until Layers is tapped again.
import SwiftUI
import VideoAgentCore

struct CoverLayerList: View {
  let model: CoverEditorModel
  let editor: TimelineEditorModel
  /// The tile being moved: where it was in the list, where it would land, how far the drag's gone.
  @State private var held: (id: String, from: Int, to: Int, dy: CGFloat)?
  /// The tile just dropped, lit for a moment.
  @State private var lit: String?
  private static let tile: CGFloat = 55, gap: CGFloat = 10
  private var step: CGFloat { Self.tile + Self.gap }

  var body: some View {
    let front = Array(model.cover.layers.reversed())
    ScrollView(showsIndicators: false) {
      VStack(spacing: Self.gap) {
        ForEach(Array(front.enumerated()), id: \.element.id) { i, l in row(l, at: i, of: front.count) }
        frame
      }
      .padding(.vertical, 12).padding(.leading, 10).padding(.trailing, 6)
    }
    .scrollDisabled(held != nil)
    .coordinateSpace(.named("cover.layerList"))
    .frame(width: 100)
    .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 14))
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Layers")
    .accessibilityIdentifier("cover.layerList")
  }

  /// A layer's tile, its ≡ and its −; held and dragged, it moves in the list.
  private func row(_ l: Cover.Layer, at i: Int, of count: Int) -> some View {
    let moving = held?.id == l.id
    let shift: CGFloat = {                                  // the others make room where the held one would land
      guard let h = held, !moving else { return 0 }
      if h.from < i && i <= h.to { return -step }
      if h.to <= i && i < h.from { return step }
      return 0
    }()
    return ZStack(alignment: .topLeading) {
      HStack(spacing: 4) {
        picture(l)
          .contentShape(Rectangle())
          .onTapGesture { model.select(l.id) }
          // hold-then-drag on the tile; the ≡ handle drags at once
          .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.3)
              .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("cover.layerList")))
              .onChanged { v in if case .second(true, let drag) = v { move(l, from: i, of: count, by: drag?.translation.height) } }
              .onEnded { v in
                if case .second(true, let drag) = v { move(l, from: i, of: count, by: drag?.translation.height) }
                drop(l)
              }
          )
        // ≡: dragged at once
        Image(systemName: "line.3.horizontal").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color(white: 0.55))
          .frame(width: 20, height: Self.tile)
          .contentShape(Rectangle())
          .highPriorityGesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named("cover.layerList"))
              .onChanged { v in move(l, from: i, of: count, by: v.translation.height) }
              .onEnded { v in move(l, from: i, of: count, by: v.translation.height); drop(l) }
          )
          .accessibilityHidden(true)
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(name(l))
      .accessibilityValue(i == 0 ? "in front" : i == count - 1 ? "at the back" : "\(i + 1) of \(count)")
      .accessibilityAddTraits(model.selected == l.id ? [.isButton, .isSelected] : .isButton)
      .accessibilityAction { model.select(l.id) }
      .accessibilityAction(named: "Bring forward") { if i > 0 { model.moveLayer(l.id, toPlace: i - 1) } }
      .accessibilityAction(named: "Send backward") { if i < count - 1 { model.moveLayer(l.id, toPlace: i + 1) } }
      .accessibilityAction(named: "Remove") { model.deleteLayer(l.id) }
      .accessibilityIdentifier("cover.layerTile.\(l.id)")
      .contextMenu {
        Button { model.duplicateLayer(l.id) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
        if i > 0 {
          Button { model.moveLayer(l.id, toPlace: i - 1) } label: { Label("Bring Forward", systemImage: "arrow.up") }
          Button { model.moveLayer(l.id, toPlace: 0) } label: { Label("Bring to Front", systemImage: "square.3.layers.3d.top.filled") }
        }
        if i < count - 1 {
          Button { model.moveLayer(l.id, toPlace: i + 1) } label: { Label("Send Backward", systemImage: "arrow.down") }
          Button { model.moveLayer(l.id, toPlace: count - 1) } label: { Label("Send to Back", systemImage: "square.3.layers.3d.bottom.filled") }
        }
        Divider()
        Button(role: .destructive) { model.deleteLayer(l.id) } label: { Label("Remove", systemImage: "trash") }
      }
      HStack(spacing: 3) {
        if i > 0 {
          Button { model.moveLayer(l.id, toPlace: i - 1) } label: {
            Image(systemName: "chevron.up").font(.system(size: 8.5, weight: .bold)).foregroundStyle(.white)
              .frame(width: 16, height: 16).background(.black.opacity(0.72), in: Circle())
          }
          .buttonStyle(.plain)
          .help("Bring Forward")
        }
        if i < count - 1 {
          Button { model.moveLayer(l.id, toPlace: i + 1) } label: {
            Image(systemName: "chevron.down").font(.system(size: 8.5, weight: .bold)).foregroundStyle(.white)
              .frame(width: 16, height: 16).background(.black.opacity(0.72), in: Circle())
          }
          .buttonStyle(.plain)
          .help("Send Backward")
        }
        Button { model.duplicateLayer(l.id) } label: {
          Image(systemName: "plus.square.on.square").font(.system(size: 8.5, weight: .bold)).foregroundStyle(.white)
            .frame(width: 16, height: 16).background(.black.opacity(0.72), in: Circle())
        }
        .buttonStyle(.plain)
        .help("Duplicate Layer")
      }
      .offset(x: 2, y: Self.tile - 14)
      Button { model.deleteLayer(l.id) } label: {
        Image(systemName: "minus").font(.system(size: 9, weight: .heavy)).foregroundStyle(.black)
          .frame(width: 18, height: 18).background(.white, in: Circle())
          .frame(width: 30, height: 30).contentShape(Circle())
      }
      .buttonStyle(.plain)
      .offset(x: Self.tile - 21, y: -9)
      .accessibilityLabel("Remove " + name(l))
      .accessibilityIdentifier("cover.layerRemove.\(l.id)")
    }
    .opacity(moving ? 0.5 : 1)
    .offset(x: moving ? 8 : 0, y: moving ? (held?.dy ?? 0) : shift)
    .zIndex(moving ? 1 : 0)
  }

  /// The held tile `dy` points from where it was (nil: just picked up): where it would land, the others making room.
  private func move(_ l: Cover.Layer, from i: Int, of count: Int, by dy: CGFloat?) {
    if held?.id != l.id { held = (l.id, i, i, 0) }
    guard let dy, var h = held else { return }
    h.dy = dy
    let to = min(max(0, i + Int((dy / step).rounded())), count - 1)
    if to != h.to {
      h.to = to
      withAnimation(.easeOut(duration: 0.15)) { held = h }
    } else {
      held = h
    }
  }

  private func drop(_ l: Cover.Layer) {
    guard let h = held, h.id == l.id else { return }
    held = nil
    if h.to != h.from { model.moveLayer(l.id, toPlace: h.to) }
    lit = l.id
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { if lit == l.id { lit = nil } }
  }

  /// What VoiceOver calls a layer: a text's words, or what it is.
  private func name(_ l: Cover.Layer) -> String {
    switch l.kind {
    case .text: (l.text ?? "").isEmpty ? "Empty text" : l.lines.joined(separator: " ")
    case .sticker: "Sticker"
    case .photo: "Photo"
    case .shape: ShapeSticker.name(l.shape ?? "square")
    }
  }

  private func picture(_ l: Cover.Layer) -> some View {
    let on = model.selected == l.id || lit == l.id
    return ZStack {
      RoundedRectangle(cornerRadius: 9).fill(Color(white: lit == l.id ? 0.3 : 0.16))
      switch l.kind {
      case .text:
        Text(l.lines.joined(separator: " ")).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color(white: 0.72))
          .multilineTextAlignment(.center).lineLimit(3).minimumScaleFactor(0.6).padding(5)
      case .sticker, .photo:
        if let img = model.picture(of: l) {
          Image(decorative: img, scale: 1).resizable().scaledToFit().padding(4)
        } else {
          Image(systemName: l.kind == .sticker ? "face.smiling" : "photo").font(.system(size: 18)).foregroundStyle(Color(white: 0.72))
        }
      case .shape:
        // (drawn as on the cover, about the tile's size: its outline in proportion)
        if let img = CoverPainter.shape(l, frameWidth: 110 / max(0.01, l.size)) {
          Image(decorative: img, scale: 1).resizable().scaledToFit().padding(6)
        } else {
          Image(systemName: "square.on.circle").font(.system(size: 18)).foregroundStyle(Color(white: 0.72))
        }
      }
    }
    .frame(width: Self.tile, height: Self.tile)
    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(on ? Color.white : .clear, lineWidth: 1.5))
    .animation(.easeOut(duration: 0.2), value: lit)
  }

  /// The frame the cover's on (or its uploaded photo), pinned last: no −, no ≡, it doesn't move.
  private var frame: some View {
    HStack(spacing: 4) {
      ZStack {
        RoundedRectangle(cornerRadius: 9).fill(Color(white: 0.16))
        if let image = base { Image(uiImage: image).resizable().scaledToFill() }
      }
      .frame(width: Self.tile, height: Self.tile)
      .clipShape(RoundedRectangle(cornerRadius: 9))
      Color.clear.frame(width: 20, height: Self.tile)
    }
    .accessibilityElement()
    .accessibilityLabel(model.picture != nil ? "The photo, at the back" : "The frame, at the back")
    .accessibilityIdentifier("cover.layerFrame")
  }

  private var base: UIImage? {
    if let picture = model.picture { return picture }
    let cut = editor.cut, t = model.time
    guard let i = cut.index(at: t), cut.pieces.indices.contains(i) else { return nil }
    let p = cut.pieces[i]
    return editor.filmstrip.frame(p.clip, at: p.source(at: t - cut.starts[i]))
  }
}
