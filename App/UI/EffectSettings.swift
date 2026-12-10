// An effect's settings in plain words: text boxes with one line per line (the effect stores them joined with "|"),
// the look as chips, the color, and number settings as named sliders. Options stay strings, as the renderer reads them.
import SwiftUI
import VideoAgentCore

struct EffectSettings: View {
  let template: CreatorEffects.Template
  @Binding var effect: EditDocument.CreatorEffect
  var editing: FocusState<Bool>.Binding
  /// Its sliders on one line each, as the timeline's effect panel shows them (EffectAdjustPanel): the name on the left,
  /// then the slider, the number in a bubble over the knob while it's dragged.
  var inline = false
  @State private var more = false
  /// The slider being dragged (its bubble shows).
  @State private var dragging: String?

  enum Field: Hashable {
    case text(key: String, label: String, lines: Bool)
    case slider(key: String, label: String, range: ClosedRange<Double>, step: Double)
    case number(key: String, label: String)
    case level(CreatorEffects.Slider)
  }

  // Settings each effect reads beyond its catalog defaults (kept from the earlier settings screen).
  private static let extraKeys: [String: [String]] = [
    "cover-star": ["issue", "lines"], "split-headline": ["pill", "height", "push"], "red-collage": ["lines", "tag"],
    "pastel-word": ["name", "handle"], "profile-wall": ["name", "label", "count"], "tier-list": ["title", "item", "others"],
    "headline-wall": ["total"], "comment-box": ["handle"], "glass-widgets": ["labels"], "liquid-glass-graph": ["suffix", "from", "to"],
    "locked-on": ["zoom"], "headline-box": ["zoom"], "lean-in": ["zoom", "speed"], "slow-push": ["zoom", "blur"],
    "spotlight": ["push"], "led-sign": ["push"], "dot-reveal": ["cell"], "orbit": ["count", "size", "speed"],
    "carousel-spin": ["count", "size", "speed"], "noise": ["size"], "shortcut-rain": ["count"], "countdown-flip": ["from"],
    "rabbit-hole": ["ratio", "speed", "spin"], "reject-stamp": ["angle"], "match-cut": ["speed"],
  ]
  // Effects with an accent color, including ones whose default color is built in.
  private static let colored: Set<String> = ["backdrop-word", "spotlight", "todo", "checklist", "reject-stamp", "cover-star", "scribble",
    "red-collage", "split-headline", "pastel-word", "check-pills", "headline-box", "tier-list", "headline-wall", "glass-widgets",
    "comment-box", "liquid-glass-graph", "match-cut", "apple-toggles", "led-sign"]
  private static let order = ["text", "lines", "title", "item", "others", "total", "issue", "tag", "pill", "name", "handle", "label",
    "labels", "suffix", "from", "to", "count", "zoom", "push", "speed", "size", "spin", "ratio", "angle", "height", "blur", "cell"]

  /// What someone can change, as short words for the intro.
  static func changes(_ template: CreatorEffects.Template) -> [String] {
    var out: [String] = []
    if fields(template).contains(where: { if case .text = $0 { true } else { false } }) { out.append("Text") }
    if !template.looks.isEmpty { out.append("Look") }
    if colored(template) { out.append("Color") }
    if template.images { out.append("Your pictures") }
    for field in fields(template) {
      if case .slider(_, let label, _, _) = field { out.append(label) }
      if case .number(_, let label) = field { out.append(label) }
      if case .level(let s) = field { out.append(s.name) }
    }
    return Array(out.prefix(5))
  }

  /// Whether the effect has a colour to pick: a creator effect's accent, or one of ours whose defaults have a colour.
  static func colored(_ template: CreatorEffects.Template) -> Bool {
    colored.contains(template.id) || (template.sliders != nil && template.defaults["color"] != nil)
  }

  static func fields(_ template: CreatorEffects.Template) -> [Field] {
    if let sliders = template.sliders { return sliders.map { .level($0) } }
    let keys = Set(template.defaults.keys).union(extraKeys[template.id] ?? []).subtracting(["color", "look"])
    return keys.sorted { (order.firstIndex(of: $0) ?? 99, $0) < (order.firstIndex(of: $1) ?? 99, $1) }
      .map { field($0, template) }
  }

  private static func field(_ key: String, _ template: CreatorEffects.Template) -> Field {
    let value = template.defaults[key] ?? ""
    switch key {
    case "text": return .text(key: key, label: value.contains("|") ? "Lines" : "Text", lines: value.contains("|"))
    case "lines": return .text(key: key, label: "More lines", lines: true)
    case "others": return .text(key: key, label: "Other picks", lines: true)
    case "labels": return .text(key: key, label: "Labels", lines: true)
    case "issue": return .text(key: key, label: "Issue line", lines: false)
    case "tag": return .text(key: key, label: "Tag", lines: false)
    case "pill": return .text(key: key, label: "Pill", lines: false)
    case "name", "handle", "label", "title", "suffix":
      return .text(key: key, label: ["title": "Title", "name": "Name", "handle": "Handle", "label": "Label", "suffix": "After the number"][key]!, lines: false)
    case "item": return .text(key: key, label: "Your pick", lines: false)
    case "total": return .text(key: key, label: "Total", lines: false)
    case "zoom": return .slider(key: key, label: "Zoom", range: 1...2, step: 0.05)
    case "push": return .slider(key: key, label: "Push in", range: 1...1.5, step: 0.01)
    case "size": return .slider(key: key, label: "Size", range: 0.05...0.8, step: 0.01)
    case "blur": return .slider(key: key, label: "Background blur", range: 0...0.03, step: 0.001)
    case "height": return .slider(key: key, label: "Card height", range: 0.2...0.7, step: 0.01)
    case "cell": return .slider(key: key, label: "Dot size", range: 0.005...0.05, step: 0.001)
    case "ratio": return .slider(key: key, label: "Tunnel depth", range: 0.3...0.9, step: 0.01)
    case "spin": return .slider(key: key, label: "Spin", range: 0...45, step: 1)
    case "angle": return .slider(key: key, label: "Tilt", range: -30...30, step: 1)
    case "speed":
      let base = Double(value) ?? 1.9
      return .slider(key: key, label: "Speed", range: (base < 0.5 ? 0.05 : 0.1)...max(1, base * 3), step: base < 0.5 ? 0.01 : 0.05)
    case "count" where template.id == "profile-wall": return .number(key: key, label: "Counter")
    case "count":
      let base = Double(value) ?? 6
      return .slider(key: key, label: "How many", range: 2...max(16, (base * 2.5).rounded()), step: 1)
    case "from" where template.id == "countdown-flip": return .slider(key: key, label: "Count down from", range: 1...10, step: 1)
    case "from": return .number(key: key, label: "Start value")
    case "to": return .number(key: key, label: "End value")
    default: return .text(key: key, label: key.capitalized, lines: false)
    }
  }

  /// Number settings typed by hand must be numbers.
  static func validate(_ template: CreatorEffects.Template, _ effect: EditDocument.CreatorEffect) throws {
    for case .number(let key, let label) in fields(template) {
      if let value = effect.options[key], !value.isEmpty, Double(value)?.isFinite != true { throw RenderErrorText("Enter a number for \(label).") }
    }
  }

  static let rowHeight: CGFloat = 34, nameWidth: CGFloat = 72
  static func slidersOnly(_ template: CreatorEffects.Template) -> Bool {
    let f = fields(template)
    return !f.isEmpty && template.looks.isEmpty && !colored(template) && f.allSatisfy { if case .level = $0 { true } else { false } }
  }

  private var fields: [Field] { Self.fields(template) }
  private var tuning: [Field] { fields.filter { if case .text = $0 { false } else { true } } }
  private var words: [Field] { fields.filter { if case .text = $0 { true } else { false } } }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      ForEach(words, id: \.self) { row($0) }
      if !template.looks.isEmpty { looks }
      if Self.colored(template) {
        ColorPicker(selection: Binding(get: { Color(css: effect.options["color"] ?? template.defaults["color"]) ?? .yellow }, set: { effect.options["color"] = $0.hex }),
                    supportsOpacity: false) { Text("Color").font(.subheadline.weight(.medium)).foregroundStyle(VA.text) }
          .padding(10).background(VA.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
          .accessibilityIdentifier("effect-color")
      }
      if !tuning.isEmpty {
        // With words to write, the fine-tuning waits under More settings; a camera effect shows it straight away
        if words.isEmpty { VStack(alignment: .leading, spacing: inline ? 0 : 16) { ForEach(tuning, id: \.self) { row($0) } } }
        else {
          DisclosureGroup(isExpanded: $more) {
            VStack(alignment: .leading, spacing: 14) { ForEach(tuning, id: \.self) { row($0) } }.padding(.top, 10)
          } label: { Text("More settings").font(.subheadline.weight(.semibold)).foregroundStyle(VA.text) }
            .tint(VA.accent).accessibilityIdentifier("effect-more-settings")
        }
      }
    }
  }

  private var looks: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Look").font(.subheadline.weight(.medium)).foregroundStyle(VA.text)
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 8) {
          ForEach([""] + template.looks, id: \.self) { look in
            let on = (effect.options["look"] ?? "") == look
            Button { effect.options["look"] = look.isEmpty ? nil : look } label: {
              Text(look.isEmpty ? "Original" : look.capitalized).font(.footnote.weight(.semibold))
                .foregroundStyle(on ? .black : VA.text).padding(.horizontal, 14).padding(.vertical, 8)
                .background(on ? VA.gold : VA.card, in: Capsule())
            }.buttonStyle(.plain).accessibilityIdentifier("effect-look-\(look.isEmpty ? "original" : look)")
          }
        }
      }
    }
    .accessibilityElement(children: .contain).accessibilityIdentifier("effect-look")
  }

  @ViewBuilder private func row(_ field: Field) -> some View {
    switch field {
    case .text(let key, let label, let lines):
      VStack(alignment: .leading, spacing: 6) {
        Text(lines ? "\(label) · one per line" : label).font(.subheadline.weight(.medium)).foregroundStyle(VA.text)
        // lines are stored joined with "|"; here each one gets its own line
        TextField(label, text: Binding(
          get: { (effect.options[key] ?? template.defaults[key] ?? "").replacingOccurrences(of: "|", with: lines ? "\n" : "|") },
          set: { effect.options[key] = lines ? $0.split(separator: "\n", omittingEmptySubsequences: false).joined(separator: "|") : $0 }),
          axis: lines ? .vertical : .horizontal)
          .lineLimit(lines ? 2...8 : 1...1).focused(editing).padding(10)
          .background(VA.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
          .accessibilityIdentifier(key == "text" ? "effect-text" : "effect-\(key)")
      }
    case .slider(let key, let label, let range, let step):
      let value = Binding<Double>(
        get: { min(range.upperBound, max(range.lowerBound, Double(effect.options[key] ?? template.defaults[key] ?? "") ?? range.lowerBound)) },
        set: { effect.options[key] = step >= 1 ? String(Int($0.rounded())) : String(format: "%g", ($0 / step).rounded() * step) })
      VStack(alignment: .leading, spacing: 4) {
        HStack {
          Text(label).font(.subheadline.weight(.medium)).foregroundStyle(VA.text)
          Spacer()
          Text(step >= 1 ? "\(Int(value.wrappedValue.rounded()))" : String(format: step < 0.01 ? "%.3f" : "%.2f", value.wrappedValue))
            .font(.footnote.monospacedDigit()).foregroundStyle(VA.dim)
        }
        Slider(value: value, in: range, step: step).tint(VA.gold).accessibilityLabel(label).accessibilityIdentifier("effect-\(key)")
      }
    case .level(let s):
      let kept = Double(effect.options[s.key] ?? template.defaults[s.key] ?? "") ?? s.low
      let value = Binding<Double>(
        get: { kept.isFinite ? min(100, max(0, s.shown(kept))) : 0 },
        set: { effect.options[s.key] = String(format: "%g", s.value($0.rounded())) })
      if inline {
        HStack(spacing: 12) {
          Text(s.name).font(.footnote.weight(.medium)).foregroundStyle(VA.text)
            .lineLimit(1).minimumScaleFactor(0.8).frame(width: Self.nameWidth, alignment: .leading)
          Slider(value: value, in: 0...100, step: 1, onEditingChanged: { dragging = $0 ? s.key : (dragging == s.key ? nil : dragging) })
            .tint(VA.gold).accessibilityLabel(s.name).accessibilityIdentifier("effect-\(s.key)")
            .overlay(alignment: .leading) {
              if dragging == s.key {
                GeometryReader { geo in
                  // (over the knob: a system slider's knob is 28 pt, its middle travels the track less that)
                  let knob: CGFloat = 28, x = knob / 2 + (geo.size.width - knob) * CGFloat(value.wrappedValue / 100)
                  Text("\(Int(value.wrappedValue.rounded()))").font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(.black)
                    .padding(.horizontal, 6).padding(.vertical, 2).background(.white, in: Capsule())
                    .fixedSize().position(x: x, y: -12)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
              }
            }
        }
        .frame(height: Self.rowHeight)
      } else {
        VStack(alignment: .leading, spacing: 4) {
          HStack {
            Text(s.name).font(.subheadline.weight(.medium)).foregroundStyle(VA.text)
            Spacer()
            Text("\(Int(value.wrappedValue.rounded()))").font(.footnote.monospacedDigit()).foregroundStyle(VA.dim)
          }
          Slider(value: value, in: 0...100, step: 1).tint(VA.gold).accessibilityLabel(s.name).accessibilityIdentifier("effect-\(s.key)")
        }
      }
    case .number(let key, let label):
      HStack {
        Text(label).font(.subheadline.weight(.medium)).foregroundStyle(VA.text)
        Spacer()
        TextField(label, text: Binding(get: { effect.options[key] ?? template.defaults[key] ?? "" }, set: { effect.options[key] = $0 }))
          .multilineTextAlignment(.trailing).frame(width: 120).focused(editing)
          .padding(8).background(VA.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
          .accessibilityIdentifier("effect-\(key)")
      }
    }
  }
}
