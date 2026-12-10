// The media picker's Library tab: beside the video's own Videos and Photos, ready-made pieces to add like your own clip.
// Background holds plain colour cards, a card in any shade from the colour wheel, gradients of our own
// (LibraryCards.swift) and moving backgrounds drawn in code (LibraryMotion.swift); Green Screen, Intro & End and
// Transitions hold graphics, titles and wipes drawn in code (LibraryMotionMore.swift), each with its length. Tiles show
// each at the video's shape and number in the order tapped with the picker's other tiles, and Add (n) places them all: on
// the main track at the nearest cut (a card for 3 s, a moving one whole), or on the overlay lane at the playhead (Add
// overlay). Each is made on the device when it's added, at the video's own size, and joins the video's media, a card as a
// photo and a moving one as a clip (one made before at that size is used again), so everything that draws a photo or a
// clip draws it.
import SwiftUI
import VideoAgentCore

extension ProjectStore {
  /// `card` at `width` × `height` in the video's media: the one made before at that size, or a new PNG named after it.
  /// Nil when it couldn't be made or the picker stopped it (✕).
  func libraryCard(_ card: LibraryCard, width: Int, height: Int) async -> ImportedClip? {
    if let id = card.made(in: clips.map { (id: $0.id, file: $0.file) }, width: width, height: height) { return clips.first { $0.id == id } }
    return await libraryPiece(card.fileStem + ".png") { file in try card.write(to: file, width: width, height: height) }
  }

  /// `motion` at `width` × `height` in the video's media: the one made before at that size, or a new video named after
  /// it (a few seconds' drawing; `progress` 0…1). Nil when it couldn't be made or the picker stopped it (✕).
  func libraryMotion(_ motion: LibraryMotion, width: Int, height: Int, progress: @escaping @Sendable (Double) -> Void) async -> ImportedClip? {
    if let id = await motion.made(in: clips.map { (id: $0.id, file: $0.file) }, width: width, height: height) { return clips.first { $0.id == id } }
    return await libraryPiece(motion.fileStem + ".mp4") { file in try await motion.write(to: file, width: width, height: height, progress: progress) }
  }

  /// A Library piece drawn off the main thread into a temporary `name`, then moved into the video's media (as `name`, or
  /// name-2 beside another size). Cancelling the caller stops the drawing and leaves nothing behind.
  private func libraryPiece(_ name: String, make: @escaping @Sendable (URL) async throws -> Void) async -> ImportedClip? {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("library-\(UUID().uuidString)", isDirectory: true)
    let file = folder.appendingPathComponent(name)
    defer { try? FileManager.default.removeItem(at: folder) }
    let drawing = Task.detached(priority: .userInitiated) {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      try await make(file)
    }
    do { try await withTaskCancellationHandler { try await drawing.value } onCancel: { drawing.cancel() } } catch { return nil }
    guard !Task.isCancelled else { return nil }
    return adoptNamed(file)
  }
}

/// What the Library's tiles add, by the picker's tile ids ("library.black").
enum LibraryPick {
  static let prefix = "library."
  /// The card the colour wheel makes.
  static let shadeID = prefix + "shade"
  static func id(_ card: LibraryCard) -> String { prefix + card.id }
  static func id(_ motion: LibraryMotion) -> String { prefix + motion.id }
  /// The card a tile id stands for (the wheel's at `shade`), nil for a clip of the video or a moving background.
  static func card(_ id: String, shade: LibraryCard.RGB) -> LibraryCard? {
    guard id.hasPrefix(prefix) else { return nil }
    if id == shadeID { return LibraryCard.color(shade) }
    return LibraryCard.all.first { Self.id($0) == id }
  }
  /// The moving piece (a background, a green-screen graphic, a title, a transition) a tile id stands for.
  static func motion(_ id: String) -> LibraryMotion? { LibraryMotion.all.first { Self.id($0) == id } }
}

/// The Library tab: its categories, then the tiles.
struct LibraryGrid: View {
  /// The video's shape: each card is shown (and made) at it.
  let shape: TimelineCut.Shape
  /// The picker's tiles tapped, in order (a clip's id, or LibraryPick's).
  @Binding var chosen: [String]
  /// Optional preview handler: choosing a Library piece previews it before adding.
  var preview: ((String) -> Void)? = nil
  /// The colour wheel's shade, kept for next time.
  @AppStorage("libraryShade") private var shadeHex = "#7B61FF"
  /// The moving pieces' tiles: a frame of each at the video's shape, drawn small.
  @State private var stills: [String: UIImage] = [:]
  /// The category shown (Background first, as it holds the cards people reach for).
  @State private var category: LibraryMotion.Category = .background

  var shade: LibraryCard.RGB { LibraryCard.RGB(hex: shadeHex) ?? LibraryCard.RGB(r: 0.48, g: 0.38, b: 1) }

  var body: some View {
    VStack(spacing: 0) {
      categories
      ScrollView {
        if let hint { Text(hint).font(.caption).foregroundStyle(VA.text.opacity(0.6)).frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.bottom, 8).accessibilityIdentifier("timeline.libraryHint") }
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
          if category == .background {
            shadeTile
            ForEach(LibraryCard.all) { card in tile(card, id: LibraryPick.id(card)) }
          }
          ForEach(LibraryMotion.all(in: category)) { m in motionTile(m) }
        }
      }
    }
    .task(id: category) { await drawStills() }
  }

  private func motionTile(_ m: LibraryMotion) -> some View {
    let id = LibraryPick.id(m)
    let number = chosen.firstIndex(of: id).map { $0 + 1 }
    return Button {
      if let preview { preview(id) } else { toggle(id) }
    } label: {
      Self.face(shape: shape) { if let still = stills[m.id] { Image(uiImage: still).resizable() } else { Color.black } }
        .overlay(alignment: .bottomTrailing) {
          Text(TimelineEditor.totalClock(m.seconds)).font(.caption2.monospacedDigit().weight(.medium)).foregroundStyle(.white)
            .padding(5).shadow(radius: 2)
        }
    }
    .buttonStyle(.plain)
    .overlay(alignment: .topTrailing) {
      if preview != nil {
        Button { toggle(id) } label: { PickCircle(number: number) }
          .buttonStyle(.plain)
          .accessibilityLabel(m.name)
          .accessibilityValue(number.map(String.init) ?? "")
      } else {
        badge(number)
      }
    }
    .accessibilityLabel(m.name)
    .accessibilityValue(number.map(String.init) ?? "")
    .accessibilityIdentifier("timeline.library." + m.id)
  }

  private func drawStills() async {
    let aspect = min(4, max(0.25, shape.aspect))
    let w = aspect < 1 ? Int(240 * aspect) : 240, h = aspect < 1 ? 240 : Int(240 / aspect)
    // the open category's first, so its tiles aren't left waiting for the others'
    for m in LibraryMotion.all(in: category) + LibraryMotion.all.filter({ $0.category != category }) where stills[m.id] == nil {
      if Task.isCancelled { return }
      let image = await Task.detached { m.picture(width: w, height: h, at: m.stillAt) }.value
      if let image { stills[m.id] = UIImage(cgImage: image) }
    }
  }

  /// The categories, each holding pieces drawn in code.
  private var categories: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 18) {
        ForEach(LibraryMotion.Category.allCases, id: \.self) { c in
          Button { category = c } label: {
            Text(c.rawValue).font(.subheadline.weight(c == category ? .semibold : .regular))
              .foregroundStyle(c == category ? VA.text : VA.text.opacity(0.5))
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(c == category ? .isSelected : [])
          .accessibilityIdentifier("timeline.libraryCategory." + c.rawValue.filter(\.isLetter))
        }
      }
      .padding(.horizontal, 16).padding(.vertical, 10)
    }
  }

  /// How the green ones are used: laid as an overlay, their green taken out.
  private var hint: String? {
    switch category {
    case .greenScreen: "Add it with Add overlay, then Remove BG › Chroma key takes the green out."
    case .transitions: "Lay one as an overlay over a cut, its middle on the cut, and take the green out with Chroma key."
    case .introEnd: "The circles are drawn over green: lay one as an overlay and take the green out with Chroma key."
    default: nil
    }
  }

  private func tile(_ card: LibraryCard, id: String) -> some View {
    let number = chosen.firstIndex(of: id).map { $0 + 1 }
    return Button { toggle(id) } label: {
      Self.cardFace(card, shape: shape)
        .overlay(alignment: .topTrailing) { badge(number) }
    }
    .buttonStyle(.plain)
    .accessibilityLabel(card.name)
    .accessibilityValue(number.map(String.init) ?? "")
    .accessibilityIdentifier("timeline.library." + card.id)
  }

  /// A card in the wheel's shade, the wheel at its corner: tapping the card picks it, the wheel changes its shade (and
  /// picks it).
  private var shadeTile: some View {
    let number = chosen.firstIndex(of: LibraryPick.shadeID).map { $0 + 1 }
    return ZStack(alignment: .bottomTrailing) {
      Button { toggle(LibraryPick.shadeID) } label: {
        Self.cardFace(LibraryCard.color(shade), shape: shape)
          .overlay(alignment: .topTrailing) { badge(number) }
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Any colour, \(shadeHex.uppercased())")
      .accessibilityValue(number.map(String.init) ?? "")
      .accessibilityIdentifier("timeline.library.shade")
      ColorPicker("Pick the colour", selection: Binding(get: { Color(UIColor(cgColor: shade.cg)) }, set: { c in
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard UIColor(c).getRed(&r, green: &g, blue: &b, alpha: &a) else { return }
        shadeHex = "#" + LibraryCard.RGB(r: r, g: g, b: b).hex  // (a wider-than-sRGB colour from the wheel is brought into sRGB)
        if !chosen.contains(LibraryPick.shadeID) { chosen.append(LibraryPick.shadeID) }
      }), supportsOpacity: false)
      .labelsHidden()
      .frame(width: 30, height: 30)
      .padding(6)
      .accessibilityIdentifier("timeline.libraryShadeWheel")
    }
  }

  private func toggle(_ id: String) {
    if let i = chosen.firstIndex(of: id) { chosen.remove(at: i) } else { chosen.append(id) }
  }

  @ViewBuilder private func badge(_ number: Int?) -> some View {
    if let number {                                      // numbered in the order tapped, as the picker's other tiles
      Text("\(number)").font(.caption.weight(.bold)).foregroundStyle(.black)
        .frame(width: 22, height: 22).background(VA.gold, in: Circle()).padding(6)
    }
  }

  static func cardFace(_ card: LibraryCard, shape: TimelineCut.Shape) -> some View {
    face(shape: shape) { fill(card, shape: shape) }
  }

  /// A square tile with `content` at the video's shape in its middle.
  static func face<Content: View>(shape: TimelineCut.Shape, @ViewBuilder _ content: () -> Content) -> some View {
    let aspect = min(4, max(0.25, shape.aspect)), inner = content()
    return Color(VA.card).aspectRatio(1, contentMode: .fit)
      .overlay {
        GeometryReader { g in
          let side = g.size.width * 0.86
          let size = aspect < 1 ? CGSize(width: side * aspect, height: side) : CGSize(width: side, height: side / aspect)
          inner
            .frame(width: size.width, height: size.height)
            .overlay(Rectangle().strokeBorder(.white.opacity(0.12), lineWidth: 0.5))   // a black card on the dark tile
            .position(x: g.size.width / 2, y: g.size.height / 2)
        }
      }
  }

  /// The card as the made picture has it: a turned gradient's line in the video's own proportions (LibraryCard.line).
  @ViewBuilder private static func fill(_ card: LibraryCard, shape: TimelineCut.Shape) -> some View {
    switch card.fill {
    case .color(let c): Color(UIColor(cgColor: c.cg))
    case .gradient(let stops, let degrees):
      let w = Double(max(1, shape.width)), h = Double(max(1, shape.height))
      let (from, to) = LibraryCard.line(width: w, height: h, degrees: degrees)      // (y up)
      LinearGradient(colors: stops.map { Color(UIColor(cgColor: $0.cg)) },
                     startPoint: UnitPoint(x: from.x / w, y: 1 - from.y / h), endPoint: UnitPoint(x: to.x / w, y: 1 - to.y / h))
    }
  }
}
