// Adjust's three tools with screens of their own: HSL (eight colours, each with hue, saturation and lightness),
// Graphs (a curve for brightness and one for each of red, green and blue: drag a point, tap the grid to add one,
// drag one off the grid to take it away) and Color wheel (shadows, midtones, highlights and offset, each a colour to
// drag towards and a luma slider). Each screen has Reset (that screen only) and a close button; each drag is one undo
// step.
import SwiftUI
import VideoAgentCore

enum AdjustScreen: String, CaseIterable {
  case match = "Color match", hsl = "HSL", graphs = "Graphs", wheel = "Color wheel"
  var key: String { [.match: "smart", .hsl: "hsl", .graphs: "curves", .wheel: "wheels"][self]! }
  /// The one name in its grade field it sets, when it doesn't set them all (Color match: "match" of `smart`).
  var only: String? { self == .match ? "match" : nil }
  var icon: String { [.match: "eyedropper.halffull", .hsl: "circle.hexagongrid", .graphs: "chart.xyaxis.line", .wheel: "circle.circle"][self]! }
}

/// A screen's header: Reset, the title, and the round chevron that closes it.
struct AdjustScreenView<Content: View>: View {
  let screen: AdjustScreen
  let isSet: Bool
  let reset: () -> Void
  let close: () -> Void
  @ViewBuilder let content: Content

  var body: some View {
    VStack(spacing: 0) {
      ZStack {
        Text(screen.rawValue).font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
        HStack {
          Button(action: reset) {
            Label("Reset", systemImage: "arrow.counterclockwise").font(.footnote)
              .frame(minHeight: 44).contentShape(Rectangle())
          }
            .foregroundStyle(isSet ? VA.text : VA.dim).disabled(!isSet)
            .accessibilityIdentifier("timeline.screenReset")
          Spacer()
          Button(action: close) {
            Image(systemName: "chevron.down.circle").font(.system(size: 22)).foregroundStyle(VA.text).frame(width: 44, height: 44)
          }
          .accessibilityLabel("Close \(screen.rawValue)")
          .accessibilityIdentifier("timeline.screenClose")
        }
      }
      .padding(.horizontal, 14)
      content
      Spacer(minLength: 0)
    }
  }
}

// MARK: Color match

/// Color match: the reference (a frame of the video or an image) and its intensity.
struct ColorMatchScreen: View {
  /// The reference chosen in this session (nil: none yet, or chosen before).
  let reference: UIImage?
  /// The match's strength (nil: not matched).
  let strength: Double?
  let choose: () -> Void
  let setStrength: (Double, Bool) -> Void

  var body: some View {
    VStack(spacing: 14) {
      Button(action: choose) {
        ZStack {
          RoundedRectangle(cornerRadius: 6).fill(VA.text.opacity(0.08))
          if let reference { Image(uiImage: reference).resizable().scaledToFill() }
          else if strength != nil { Image(systemName: "checkmark").font(.system(size: 22)).foregroundStyle(VA.text) }
          else { Image(systemName: "plus").font(.system(size: 26, weight: .light)).foregroundStyle(VA.text) }
        }
        .frame(width: 70, height: 70).clipShape(RoundedRectangle(cornerRadius: 6))
      }
      .buttonStyle(.plain)
      .accessibilityLabel(strength == nil ? "Choose a reference" : "Change the reference")
      .accessibilityIdentifier("timeline.matchChoose")
      Text(strength == nil ? "Select a frame or upload an image." : "Its colours are on this clip.").font(.footnote).foregroundStyle(VA.text)
      HStack(spacing: 12) {
        Text("Intensity").font(.footnote).foregroundStyle(strength == nil ? VA.dim : VA.text)
        AdjustSlider(tool: strength == nil ? nil : Adjust.Tool(name: "Intensity", key: "smart", centred: false),
                     value: ((strength ?? 0) * 100).rounded(), id: "timeline.matchIntensity") { v, editing in setStrength(v / 100, editing) }
      }
      .padding(.horizontal, 20)
    }
    .padding(.top, 18)
  }
}

// MARK: HSL

struct HSLScreen: View {
  /// The clip's HSL: each colour's [hue, saturation, lightness], −1…1.
  let values: [String: [Double]]
  /// The desktop's: a number beside each slider to drag or type, and the third row called Brightness. (Declared before
  /// `set` so the closure stays the trailing one.)
  var desktop = false
  let set: (String, [Double], Bool) -> Void
  @State private var colour = 0
  /// The colour's numbers as the desktop's number field last set them, until its change is committed.
  @State private var typed: [Double]?

  static let swatches: [Color] = [.init(red: 0.9, green: 0.25, blue: 0.25), .init(red: 0.93, green: 0.6, blue: 0.25), .init(red: 0.88, green: 0.86, blue: 0.2),
                                  .init(red: 0.35, green: 0.85, blue: 0.3), .init(red: 0.2, green: 0.85, blue: 0.85), .init(red: 0.3, green: 0.52, blue: 0.9),
                                  .init(red: 0.55, green: 0.3, blue: 0.88), .init(red: 1, green: 0.1, blue: 0.9)]

  var body: some View {
    let name = Adjust.hslColours[colour], v = values[name] ?? [0, 0, 0]
    VStack(spacing: 22) {
      LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 12) {
        ForEach(Adjust.hslColours.indices, id: \.self) { i in
          Button { colour = i } label: {
            Circle().fill(Self.swatches[i]).frame(width: 36, height: 36)
              .padding(3).overlay { Circle().stroke(colour == i ? Self.swatches[i] : .clear, lineWidth: 2) }
              .overlay(alignment: .bottom) {
                if values[Adjust.hslColours[i]] != nil { Circle().fill(VA.text).frame(width: 5, height: 5).offset(y: 8) }
              }
          }
          .buttonStyle(.plain)
          .frame(maxWidth: .infinity)
          .accessibilityLabel(Adjust.hslColours[i].capitalized + (values[Adjust.hslColours[i]] != nil ? ", changed" : ""))
          .accessibilityAddTraits(colour == i ? .isSelected : [])
          .accessibilityIdentifier("timeline.hsl." + Adjust.hslColours[i])
        }
      }
      .padding(.horizontal, 12)
      VStack(spacing: 18) {
        row("Hue", 0, v, track: [hueColour(-30), Self.swatches[colour], hueColour(30)])
        row("Saturation", 1, v, track: [Color(white: 0.5), Self.swatches[colour]])
        row("Lightness", 2, v, track: [.black, Self.swatches[colour], .white])
      }
      .padding(.horizontal, 18)
    }
    .padding(.top, 14)
  }

  private func row(_ title: String, _ k: Int, _ v: [Double], track: [Color]) -> some View {
    HStack(spacing: 12) {
      // (the slider keeps `title`, which names it for VoiceOver and the tests; it reads −100…100, saved as −1…1)
      Text(desktop && k == 2 ? "Brightness" : title).font(.footnote).foregroundStyle(VA.text).frame(width: 78, alignment: .leading)
      ColourSlider(title: title, value: (v[k] * 100).rounded(), track: track) { x, editing in
        var next = v; next[k] = x / 100
        set(Adjust.hslColours[colour], next, editing)
      }
      if desktop { number(k, v) }
    }
  }

  /// The desktop's number for a row, −100…100: dragged sideways or double-clicked and typed.
  private func number(_ k: Int, _ v: [Double]) -> some View {
    let name = Adjust.hslColours[colour]
    let shown = Int((v[k] * 100).rounded())
    let value = Binding<Double>(
      get: { (v[k] * 100).rounded() },
      set: { x in
        var next = typed ?? v
        next[k] = x.rounded() / 100
        typed = next
        set(name, next, true)
      })
    return InspectorValuePill(value: value, range: -100...100, formatted: "\(shown)") { editing in
      // (what was just set, not the numbers this row was drawn with: a typed one is committed before it's drawn again)
      if !editing { set(name, typed ?? v, false); typed = nil }
    }
  }

  /// The chosen colour turned `degrees` round the wheel, for the hue slider's ends.
  private func hueColour(_ degrees: Double) -> Color {
    let c = Adjust.hslAngles[colour] + degrees
    return Color(hue: ((c + 360).truncatingRemainder(dividingBy: 360)) / 360, saturation: 0.8, brightness: 0.9)
  }
}

/// A −100…100 slider on a colour track, from the middle, the number over the knob while it's dragged; VoiceOver steps
/// by 10.
struct ColourSlider: View {
  let title: String
  let value: Double
  let track: [Color]
  let change: (Double, Bool) -> Void
  @State private var dragging = false
  private let knob: CGFloat = 22

  var body: some View {
    GeometryReader { geo in
      let w = geo.size.width - knob
      let x = knob / 2 + w * CGFloat((value + 100) / 200)
      ZStack(alignment: .leading) {
        Capsule().fill(LinearGradient(colors: track, startPoint: .leading, endPoint: .trailing)).frame(height: 3).padding(.horizontal, knob / 2)
        Circle().fill(.white).frame(width: knob, height: knob).offset(x: x - knob / 2)
        if dragging {
          Text("\(Int(value))").font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(.black)
            .padding(.horizontal, 6).padding(.vertical, 2).background(.white, in: Capsule())
            .fixedSize().position(x: x, y: -12)
        }
      }
      .frame(height: geo.size.height)
      .contentShape(Rectangle())
      .gesture(DragGesture(minimumDistance: 0)
        .onChanged { g in dragging = true; change(reading(g.location.x, w), true) }
        // (the reading where the drag ends, not the last one drawn, which can be a step behind)
        .onEnded { g in dragging = false; change(reading(g.location.x, w), false) })
    }
    .frame(height: 28)
    .accessibilityElement()
    .accessibilityLabel(title)
    .accessibilityValue("\(Int(value))")
    .accessibilityAdjustableAction { d in change(min(100, max(-100, value + (d == .increment ? 10 : -10))), false) }
    .accessibilityIdentifier("timeline.slider." + title)
  }

  /// The number under the pointer `x` points across a track `w` wide (the knob's half each side): −100…100 in steps of 1.
  private func reading(_ x: CGFloat, _ w: CGFloat) -> Double { min(100, max(-100, (Double((x - knob / 2) / max(1, w)) * 200 - 100).rounded())) }
}

// MARK: Graphs

struct CurvesScreen: View {
  /// The clip's curves by name: x0, y0, x1, y1…
  let values: [String: [Double]]
  let set: (String, [Double], Bool) -> Void
  @State private var channel = 0
  /// The point being dragged, whether it's off the grid (let go: it goes), and the live points for this drag so rapid
  /// `onChanged` ticks before SwiftUI re-renders never read a stale `values` array (which would overwrite the right
  /// endpoint when inserting a middle point on a single swipe).
  @State private var held: Int?
  @State private var leaving = false
  @State private var draggingPts: [CGPoint]?
  /// A drag on the grid now: false again when it ends or the system cancels it, when onEnded doesn't run, so
  /// the numbers never stay up after it.
  @GestureState private var touching = false
  static let straight: [Double] = [0, 0, 1, 1]
  /// Drawn as Graphs' own curves: marked, or none set yet (the first one set brings the mark, Adjust.setting). Curves
  /// saved before the mark are drawn, and kept, as the tone curves they were.
  private var graphs: Bool { Curve.graphs(values) || !Adjust.curveNames.contains { values[$0] != nil } }
  static let colours: [Color] = [.white, .init(red: 0.9, green: 0.25, blue: 0.25), .init(red: 0.35, green: 0.85, blue: 0.3), .init(red: 0.3, green: 0.52, blue: 0.9)]

  var body: some View {
    let name = Adjust.curveNames[channel]
    let pts = draggingPts ?? Self.points(values[name] ?? Self.straight)
    VStack(spacing: 12) {
      HStack(spacing: 22) {
        ForEach(Adjust.curveNames.indices, id: \.self) { i in
          Button { channel = i } label: {
            Circle().fill(Self.colours[i]).frame(width: 30, height: 30)
              .padding(3).overlay { Circle().stroke(channel == i ? Self.colours[i] : .clear, lineWidth: 2) }
          }
          .buttonStyle(.plain)
          .accessibilityLabel(["Brightness", "Red", "Green", "Blue"][i] + " curve" + (values[Adjust.curveNames[i]] != nil ? ", changed" : ""))
          .accessibilityAddTraits(channel == i ? .isSelected : [])
          .accessibilityIdentifier("timeline.curve." + Adjust.curveNames[i])
        }
      }
      GeometryReader { geo in
        let size = geo.size
        let at = { (p: CGPoint) in CGPoint(x: p.x * size.width, y: (1 - p.y) * size.height) }
        ZStack {
          Path { p in
            for k in 0...4 {
              let x = size.width * CGFloat(k) / 4, y = size.height * CGFloat(k) / 4
              p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: size.height))
              p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: size.width, y: y))
            }
          }
          .stroke(VA.text.opacity(0.12), lineWidth: 1)
          ForEach(Adjust.curveNames.indices.filter { $0 != channel && values[Adjust.curveNames[$0]] != nil }, id: \.self) { other in
            let c = Curve(values[Adjust.curveNames[other]] ?? Self.straight, graphs: graphs)
            Path { p in
              for k in 0...120 {
                let x = Double(k) / 120, pt = at(CGPoint(x: x, y: c.at(x)))
                k == 0 ? p.move(to: pt) : p.addLine(to: pt)
              }
            }
            .stroke(Self.colours[other].opacity(0.4), lineWidth: 1.2)
          }
          let curve = Curve(Self.flat(pts), graphs: graphs)
          Path { p in
            for k in 0...120 {
              let x = Double(k) / 120, pt = at(CGPoint(x: x, y: curve.at(x)))
              k == 0 ? p.move(to: pt) : p.addLine(to: pt)
            }
          }
          .stroke(Self.colours[channel], lineWidth: 1.5)
          ForEach(pts.indices, id: \.self) { i in
            let ptSize: CGFloat = 18
            Circle().fill(Self.colours[channel]).frame(width: ptSize, height: ptSize)
              .opacity(held == i && leaving ? 0.3 : 1)
              .position(at(pts[i]))
              .allowsHitTesting(false)
          }
        }
        .background(Self.tint(channel))
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
          .updating($touching) { _, on, _ in on = true }
          .onChanged { g in drag(g, pts, size, name) }
          .onEnded { g in letGo(g, pts, size, name) })
        .accessibilityElement()
        .accessibilityLabel(["Brightness", "Red", "Green", "Blue"][channel] + " curve")
        .accessibilityValue(pts.map { "\(Self.level($0.x)) to \(Self.level($0.y))" }.joined(separator: ", "))
        .accessibilityIdentifier("timeline.curve")
      }
      .padding(.horizontal, 22)
      Group {
        // the held point's place in 0-255, x then y, under the grid while a drag holds it; the line keeps its room so
        // the grid doesn't move
        if touching, let i = held, pts.indices.contains(i), !leaving {
          Text("(\(Self.level(pts[i].x)), \(Self.level(pts[i].y)))")
            .font(.footnote.monospacedDigit()).foregroundStyle(VA.text)
            .accessibilityIdentifier("timeline.curveReadout")
        } else {
          Text(" ").font(.footnote).accessibilityHidden(true)
        }
      }
      .padding(.bottom, 6)
    }
    .padding(.top, 4)
    // a drag the system cancelled never reached onEnded: drop local drag state once it finishes, and another channel
    // starts afresh
    .onChange(of: touching) { _, on in
      if on && held != nil && !leaving { held = nil; draggingPts = nil }
      else if !on {
        Task { @MainActor in
          if !touching, held != nil { held = nil; leaving = false; draggingPts = nil }
        }
      }
    }
    .onChange(of: channel) { _, _ in held = nil; leaving = false; draggingPts = nil }
    .onDisappear { held = nil; leaving = false; draggingPts = nil }
  }

  /// A share of the grid (0…1) as 0-255.
  static func level(_ v: CGFloat) -> Int { Int((min(1, max(0, v)) * 255).rounded()) }
  /// The grid's ground, tinted: the channel's colour at the top towards the other two at the bottom (red over cyan,
  /// green over magenta, blue over yellow); grey for brightness.
  static func tint(_ channel: Int) -> LinearGradient {
    let top: Color, bottom: Color
    switch channel {
    case 1: (top, bottom) = (Color(red: 1, green: 0, blue: 0), Color(red: 0, green: 1, blue: 1))
    case 2: (top, bottom) = (Color(red: 0, green: 1, blue: 0), Color(red: 1, green: 0, blue: 1))
    case 3: (top, bottom) = (Color(red: 0, green: 0, blue: 1), Color(red: 1, green: 1, blue: 0))
    default: (top, bottom) = (Color(white: 1), Color(white: 0))
    }
    return LinearGradient(colors: [top.opacity(0.16), bottom.opacity(0.16)], startPoint: .top, endPoint: .bottom)
  }

  static func points(_ flat: [Double]) -> [CGPoint] {
    stride(from: 0, to: flat.count - 1, by: 2).map { CGPoint(x: flat[$0], y: flat[$0 + 1]) }
  }
  static func flat(_ pts: [CGPoint]) -> [Double] { pts.flatMap { [Double($0.x), Double($0.y)] } }

  /// Pure drag step shared by `CurvesScreen` and unit tests: uses `draggingPts` across consecutive ticks so inserting a
  /// point on tick 1 never collides with a stale `base` array on tick 2.
  static func dragStep(startLocation: CGPoint, location: CGPoint, size: CGSize, graphs: Bool,
                       base: [CGPoint], draggingPts: inout [CGPoint]?, held: inout Int?, leaving: inout Bool) -> [CGPoint]? {
    guard size.width > 0, size.height > 0 else { return nil }
    var pts = draggingPts ?? base
    let unit = { (p: CGPoint) in CGPoint(x: p.x / size.width, y: 1 - p.y / size.height) }
    if held == nil {
      let start = unit(startLocation)
      if let i = pts.indices.min(by: { hypot((pts[$0].x - start.x) * size.width, (pts[$0].y - start.y) * size.height) < hypot((pts[$1].x - start.x) * size.width, (pts[$1].y - start.y) * size.height) }),
         hypot((pts[i].x - start.x) * size.width, (pts[i].y - start.y) * size.height) < 28 {
        held = i
      } else {
        let x = min(0.98, max(0.02, start.x))
        let i = pts.firstIndex { $0.x > x } ?? pts.count
        pts.insert(CGPoint(x: x, y: Curve(flat(pts), graphs: graphs).at(Double(x))), at: i)
        held = i
      }
    }
    guard let i = held, pts.indices.contains(i) else { return nil }
    let p = unit(location)
    // the ends move only up and down; the others stay between their neighbours
    let lo = i == 0 ? 0 : pts[i - 1].x + 0.02, hi = i == pts.count - 1 ? 1 : pts[i + 1].x - 0.02
    let end = i == 0 || i == pts.count - 1
    leaving = !end && (p.y < -0.15 || p.y > 1.15)
    pts[i] = CGPoint(x: end ? pts[i].x : min(hi, max(lo, p.x)), y: min(1, max(0, p.y)))
    draggingPts = pts
    return pts
  }

  /// Pure drag-end step: removes a point dragged off the grid and clears local drag state.
  static func endStep(base: [CGPoint], draggingPts: inout [CGPoint]?, held: inout Int?, leaving: inout Bool) -> [CGPoint] {
    var pts = draggingPts ?? base
    if let i = held, leaving, pts.indices.contains(i) { pts.remove(at: i) }
    held = nil; leaving = false; draggingPts = nil
    return pts
  }

  /// Pressing near a point picks it up; anywhere else on the grid adds a point on the curve there.
  private func drag(_ g: DragGesture.Value, _ pts: [CGPoint], _ size: CGSize, _ name: String) {
    guard let updated = Self.dragStep(startLocation: g.startLocation, location: g.location, size: size, graphs: graphs,
                                      base: pts, draggingPts: &draggingPts, held: &held, leaving: &leaving) else { return }
    set(name, Self.flat(updated), true)
  }

  private func letGo(_ g: DragGesture.Value, _ pts: [CGPoint], _ size: CGSize, _ name: String) {
    let finished = Self.endStep(base: pts, draggingPts: &draggingPts, held: &held, leaving: &leaving)
    set(name, Self.flat(finished), false)
  }
}

// MARK: Color wheel

struct WheelsScreen: View {
  /// The clip's wheels by name: [x, y, luma].
  let values: [String: [Double]]
  let set: (String, [Double], Bool) -> Void

  var body: some View {
    HStack(alignment: .top, spacing: 8) {
      ForEach(Adjust.wheelNames, id: \.self) { name in
        let v = values[name] ?? [0, 0, 0]
        VStack(spacing: 10) {
          Text(name.capitalized).font(.caption).foregroundStyle(VA.text)
          ColourWheel(name: name, point: CGPoint(x: v[0], y: v[1])) { p, editing in set(name, [p.x, p.y, v[2]], editing) }
          LumaSlider(name: name, value: v[2]) { l, editing in set(name, [v[0], v[1], l], editing) }
          Text(String(format: "%.2f  %.2f  %.2f", v[0], v[1], v[2])).font(.system(size: 9).monospacedDigit()).foregroundStyle(VA.dim)
        }
        .frame(maxWidth: .infinity)
      }
    }
    .padding(.horizontal, 10).padding(.top, 14)
  }
}

/// A hue disc with a dot to drag towards a colour (red at the top, as on a vectorscope); a double tap puts it back.
struct ColourWheel: View {
  let name: String
  let point: CGPoint
  let change: (CGPoint, Bool) -> Void

  var body: some View {
    GeometryReader { geo in
      let r = min(geo.size.width, geo.size.height) / 2
      let centre = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
      ZStack {
        // a colour circle with red at the top, round clockwise through yellow and green (AngularGradient starts at
        // the right and goes clockwise, so it's turned back a quarter)
        Circle().fill(AngularGradient(colors: (0...12).map { Color(hue: Double($0) / 12, saturation: 0.75, brightness: 0.85) }, center: .center))
          .rotationEffect(.degrees(-90))
        Circle().fill(RadialGradient(colors: [Color(white: 0.2), Color(white: 0.2).opacity(0)], center: .center, startRadius: 0, endRadius: r))
        let dot: CGFloat = 12
        Circle().stroke(.white, lineWidth: 2).frame(width: dot, height: dot)
          .position(x: centre.x + point.x * r, y: centre.y - point.y * r)
      }
      .contentShape(Circle())
      .gesture(DragGesture(minimumDistance: 0)
        .onChanged { g in change(unit(g.location, centre, r), true) }
        .onEnded { g in change(unit(g.location, centre, r), false) })
      .onTapGesture(count: 2) { change(.zero, false) }
    }
    .aspectRatio(1, contentMode: .fit)
    .accessibilityElement()
    .accessibilityLabel(name.capitalized + " colour")
    .accessibilityValue(point == .zero ? "none" : String(format: "%.0f%% towards %.0f°", min(1, hypot(point.x, point.y)) * 100, (atan2(point.x, point.y) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)))
    .accessibilityIdentifier("timeline.wheel." + name)
  }

  /// A drag's location as a point in the unit circle, kept inside it, rounded to hundredths.
  private func unit(_ p: CGPoint, _ c: CGPoint, _ r: CGFloat) -> CGPoint {
    var v = CGPoint(x: (p.x - c.x) / r, y: (c.y - p.y) / r)
    let d = hypot(v.x, v.y)
    if d > 1 { v = CGPoint(x: v.x / d, y: v.y / d) }
    return CGPoint(x: (v.x * 100).rounded() / 100, y: (v.y * 100).rounded() / 100)
  }
}

/// A wheel's luma, −1…1 from the middle.
struct LumaSlider: View {
  let name: String
  let value: Double
  let change: (Double, Bool) -> Void

  var body: some View {
    GeometryReader { geo in
      let knob: CGFloat = 14
      let w = geo.size.width - knob
      let reading = { (xPos: CGFloat) in (min(1, max(-1, Double((xPos - knob / 2) / max(1, w)) * 2 - 1)) * 100).rounded() / 100 }
      ZStack(alignment: .leading) {
        Capsule().fill(LinearGradient(colors: [.black, .white], startPoint: .leading, endPoint: .trailing)).frame(height: 3).padding(.horizontal, knob / 2)
        Circle().fill(.white).frame(width: knob, height: knob).offset(x: w * CGFloat((value + 1) / 2))
      }
      .frame(height: geo.size.height)
      .contentShape(Rectangle())
      .gesture(DragGesture(minimumDistance: 0)
        .onChanged { g in change(reading(g.location.x), true) }
        .onEnded { g in change(reading(g.location.x), false) })
    }
    .frame(height: 22)
    .accessibilityElement()
    .accessibilityLabel(name.capitalized + " luma")
    .accessibilityValue(String(format: "%.2f", value))
    .accessibilityAdjustableAction { d in change(min(1, max(-1, value + (d == .increment ? 0.1 : -0.1))), false) }
    .accessibilityIdentifier("timeline.luma." + name)
  }
}
