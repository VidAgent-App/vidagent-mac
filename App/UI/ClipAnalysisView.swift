// Media › ⋯ › View analysis: everything VidAgent read from a clip at import on this device, which is what the editor
// and an AI on this Mac work from (AnalysisBundle.swift). The file's facts and the time each stage took; every word
// said, with its time; where the face is, on the frame at any moment; the text read on screen, boxed where it was read;
// what each stretch shows (labels, text, faces, sharpness); and the sound's loudness with the speech and the pauses
// between. Share data hands out the clip's analysis as JSON.
import SwiftUI
import VideoAgentCore

struct ClipAnalysisView: View {
  let clip: ImportedClip
  let analysis: ClipAnalysis
  @Environment(\.dismiss) private var dismiss
  @State private var section: Section = .summary

  enum Section: String, CaseIterable, Identifiable {
    case summary = "Summary", overview = "Overview", transcript = "Transcript", faces = "Faces", text = "Text on screen", scenes = "Scenes", audio = "Audio"
    var id: String { rawValue }
  }
  private var kind: MediaKind { analysis.kind ?? .video }
  /// The sections this clip has something for (a photo has no words or sound; a sound has no picture).
  private var sections: [Section] {
    Section.allCases.filter {
      switch $0 {
      case .summary: true
      case .overview: true
      case .transcript, .audio: kind != .photo
      case .faces: kind == .video
      case .text, .scenes: kind != .audio
      }
    }
  }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          switch section {
          case .summary: creatorSummary
          case .overview: overview
          case .transcript: transcript
          case .faces: FaceInspector(clip: clip, analysis: analysis)
          case .text: OnScreenText(clip: clip, analysis: analysis)
          case .scenes: scenes
          case .audio: audio
          }
        }
        .padding(16)
      }
      .safeAreaInset(edge: .top) {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 8) {
            ForEach(sections) { s in
              Button { withAnimation(.snappy) { section = s } } label: {
                Text(s.rawValue).font(.footnote.weight(.semibold)).foregroundStyle(section == s ? .black : VA.text)
                  .padding(.horizontal, 14).padding(.vertical, 8).background(section == s ? VA.gold : VA.card, in: Capsule())
              }
              .buttonStyle(.plain).accessibilityIdentifier("analysis-section-\(s.id)")
            }
          }
          .padding(.horizontal, 16)
        }
        .padding(.vertical, 8).background(VA.bg)
      }
      .background(VA.bg.ignoresSafeArea())
      .navigationTitle(clip.file.lastPathComponent).navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() }.tint(VA.accent) }
        ToolbarItem(placement: .primaryAction) {
          Menu {
            Button { shareData() } label: { Label("Developer · Share analysis JSON", systemImage: "curlybraces") }
          } label: {
            Image(systemName: "ellipsis.circle").foregroundStyle(VA.accent)
          }
          .accessibilityLabel("Developer options")
          .accessibilityIdentifier("analysis-share")
        }
      }
    }
  }

  // MARK: creator summary

  private var creatorSummary: some View {
    let m = analysis.media
    let wordCount = analysis.transcript?.words.count ?? 0
    let facePct: Int? = {
      guard let f = analysis.faces, !f.samples.isEmpty else { return nil }
      let seen = f.samples.filter { $0.w != nil }.count
      return Int((Double(seen) / Double(f.samples.count) * 100).rounded())
    }()
    let sceneCount = analysis.moments?.count ?? 0
    let topLabels: [String] = {
      var counts: [String: Int] = [:]
      for mo in analysis.moments ?? [] { for l in mo.labels { counts[l, default: 0] += 1 } }
      return counts.sorted { $0.value > $1.value }.prefix(6).map(\.key)
    }()
    let peakDb: Int? = analysis.envelope?.db.max().map { Int($0.rounded()) }
    return VStack(alignment: .leading, spacing: 14) {
      if kind != .audio {
        ZStack(alignment: .bottomLeading) {
          Color.clear.aspectRatio(CGSize(width: max(1, m.width), height: max(1, m.height)), contentMode: .fit)
            .frame(maxHeight: 240)
            .overlay { MediaThumb(url: clip.file) }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .frame(maxWidth: .infinity)
          HStack(spacing: 6) {
            if kind != .photo {
              summaryBadge(Self.clock(analysis.duration, tenths: true))
            }
            summaryBadge("\(m.width)×\(m.height)")
            if kind == .video { summaryBadge(String(format: "%.0f fps", m.fps)) }
            if m.hdr { summaryBadge("HDR", gold: true) }
          }
          .padding(10)
        }
      }

      LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
        if kind != .photo {
          summaryTile(icon: "text.quote", label: "Spoken words", value: wordCount > 0 ? "\(wordCount)" : "None") {
            withAnimation(.snappy) { section = .transcript }
          }
        }
        if let facePct {
          summaryTile(icon: "person.crop.square", label: "Face on screen", value: "\(facePct)%") {
            withAnimation(.snappy) { section = .faces }
          }
        }
        if kind != .audio {
          summaryTile(icon: "sparkles.rectangle.stack", label: "Scenes", value: sceneCount > 0 ? "\(sceneCount)" : "—") {
            withAnimation(.snappy) { section = .scenes }
          }
        }
        if kind != .photo {
          summaryTile(icon: "waveform", label: "Peak loudness", value: peakDb.map { "\($0) dB" } ?? "—") {
            withAnimation(.snappy) { section = .audio }
          }
        }
      }

      if !topLabels.isEmpty || !(analysis.transcript?.text ?? "").isEmpty {
        card("What VidAgent sees") {
          if let text = analysis.transcript?.text, !text.isEmpty {
            Text("“\(text.prefix(160))\(text.count > 160 ? "…" : "")”")
              .font(.subheadline)
              .foregroundStyle(VA.text.opacity(0.9))
              .padding(.horizontal, 14).padding(.vertical, 6)
          }
          if !topLabels.isEmpty {
            chips(topLabels)
              .padding(.horizontal, 14).padding(.vertical, 6)
          }
        }
      }

      card("Inspect raw tracks") {
        FlowTrackLinks(sections: sections.filter { $0 != .summary }) { picked in
          withAnimation(.snappy) { section = picked }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
      }

      Button { shareData() } label: {
        HStack(spacing: 10) {
          Image(systemName: "curlybraces").font(.subheadline.weight(.semibold)).foregroundStyle(VA.dim)
          VStack(alignment: .leading, spacing: 1) {
            Text("Developer · Share analysis JSON").font(.subheadline.weight(.medium)).foregroundStyle(VA.text)
            Text("Export raw timestamps, faces, and loudness data").font(.caption).foregroundStyle(VA.dim)
          }
          Spacer()
          Image(systemName: "square.and.arrow.up").font(.footnote.weight(.semibold)).foregroundStyle(VA.dim)
        }
        .padding(14)
        .background(VA.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("analysis-share-json")
    }
  }

  private func summaryBadge(_ text: String, gold: Bool = false) -> some View {
    Text(text)
      .font(.caption2.monospacedDigit().weight(.bold))
      .foregroundStyle(gold ? .black : .white)
      .padding(.horizontal, 8).padding(.vertical, 4)
      .background(gold ? VA.gold : .black.opacity(0.72), in: Capsule())
  }

  private func summaryTile(icon: String, label: String, value: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      VStack(alignment: .leading, spacing: 6) {
        HStack {
          Image(systemName: icon).font(.subheadline.weight(.semibold)).foregroundStyle(VA.gold)
          Spacer()
          Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(VA.dim)
        }
        Text(value).font(.title3.weight(.bold).monospacedDigit()).foregroundStyle(VA.text)
        Text(label).font(.caption).foregroundStyle(VA.dim)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(12)
      .background(VA.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
    .buttonStyle(.plain)
  }

  private struct FlowTrackLinks: View {
    let sections: [Section]
    let open: (Section) -> Void
    var body: some View {
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 8)], spacing: 8) {
        ForEach(sections) { s in
          Button { open(s) } label: {
            HStack(spacing: 6) {
              Text(s.rawValue).font(.caption.weight(.semibold)).foregroundStyle(VA.text).lineLimit(1)
              Spacer(minLength: 2)
              Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(VA.dim)
            }
            .padding(.horizontal, 10).frame(height: 36)
            .background(VA.bg, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
          }
          .buttonStyle(.plain)
        }
      }
    }
  }

  // MARK: overview

  private var overview: some View {
    let m = analysis.media
    return VStack(alignment: .leading, spacing: 14) {
      if kind != .audio {
        Color.clear.aspectRatio(CGSize(width: max(1, m.width), height: max(1, m.height)), contentMode: .fit).frame(maxHeight: 260)
          .overlay { MediaThumb(url: clip.file) }.clipShape(RoundedRectangle(cornerRadius: 12)).frame(maxWidth: .infinity)
      }
      card("The file") {
        fact("Type", kind.rawValue.capitalized)
        if kind != .photo { fact("Length", Self.clock(analysis.duration, tenths: true)) }
        if kind != .audio { fact("Size", "\(m.width) × \(m.height)") }
        if kind == .video {
          fact("Frame rate", String(format: "%.2f fps", m.fps))
          fact("HDR", m.hdr ? "Yes (the copies the AI sees are SDR)" : "No")
          fact("Rotation", "\(m.rotationDegrees)°")
        }
        fact("Format", m.codec.uppercased())
        if kind != .photo { fact("Audio channels", "\(m.audioChannels)") }
        if let o = analysis.orientation, o.suspect {
          fact("Orientation", "Turned \(o.suggestedExtraRotation)° (the faces showed the tag was wrong)")
        }
      }
      card("What was found") {
        if !analysis.readyForAI {        // read in the background once every clip is ready to edit (AnalysisRunner)
          fact("Still reading", analysis.pendingForAI.map(Self.readingName).joined(separator: ", "))
        }
        if let t = analysis.transcript { fact("Words", "\(t.words.count) (\(t.locale))") }
        if let f = analysis.faces, !f.samples.isEmpty {
          let seen = f.samples.filter { $0.w != nil }.count
          fact("Face on screen", "\(Int((Double(seen) / Double(f.samples.count) * 100).rounded()))% of the clip")
        }
        if !analysis.labels.isEmpty { fact("Text read", "\(analysis.labels.reduce(0) { $0 + $1.words.count }) words in \(analysis.labels.count) frames") }
        if let s = analysis.moments { fact("Scenes", "\(s.count)") }
        if let p = analysis.pauses { fact("Speech", "\(p.chunks.count) stretches, \(max(0, p.chunks.count - 1)) pauses") }
        fact("Thumbnails", "\(analysis.thumbnails.count)")
      }
      if !analysis.timings.isEmpty {
        card("How long each step took") {
          ForEach(analysis.timings.sorted { $0.value > $1.value }, id: \.key) { k, v in fact(k.capitalized, String(format: "%.1f s", v)) }
        }
      }
    }
  }

  // MARK: transcript

  @ViewBuilder private var transcript: some View {
    if let t = analysis.transcript, !t.words.isEmpty {
      HStack {
        Text("\(t.words.count) words · \(t.engine) · \(t.locale)").font(.footnote).foregroundStyle(VA.dim)
        Spacer()
        Button { UIPasteboard.general.string = t.text } label: { Label("Copy", systemImage: "doc.on.doc") }
          .font(.footnote.weight(.semibold)).tint(VA.accent)
      }
      // by stretch of speech (between real pauses), each with its time; unsure words are dimmed
      ForEach(Array(lines(t).enumerated()), id: \.offset) { _, line in
        HStack(alignment: .firstTextBaseline, spacing: 10) {
          Text(Self.clock(line.a, tenths: true)).font(.caption.monospacedDigit()).foregroundStyle(VA.dim).frame(width: 56, alignment: .leading)
          line.words.reduce(Text("")) { acc, w in
            acc + Text(w.w + " ").foregroundColor((w.conf ?? 1) < 0.5 ? VA.dim : VA.text)
          }
          .font(.subheadline)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading).background(VA.card, in: RoundedRectangle(cornerRadius: 12))
      }
      Text("Dimmer words are ones the transcriber was less sure of.").font(.caption).foregroundStyle(VA.dim)
    } else {
      empty("No words were heard in this clip.")
    }
  }

  private func lines(_ t: Transcript) -> [(a: Double, words: [Word])] {
    if let chunks = analysis.pauses?.chunks, !chunks.isEmpty {
      var out: [(a: Double, words: [Word])] = []
      for c in chunks {
        let ws = t.words.filter { ($0.a + $0.b) / 2 >= c.a && ($0.a + $0.b) / 2 <= c.b }
        if !ws.isEmpty { out.append((c.a, ws)) }
      }
      let used = out.reduce(0) { $0 + $1.words.count }
      if used >= t.words.count * 9 / 10 { return out }
    }
    // no pauses to go by: about a dozen words a line
    return stride(from: 0, to: t.words.count, by: 12).map { i in (t.words[i].a, Array(t.words[i..<min(i + 12, t.words.count)])) }
  }

  // MARK: scenes

  @ViewBuilder private var scenes: some View {
    if let ms = analysis.moments, !ms.isEmpty {
      Text("What each stretch shows, sampled every half second.").font(.footnote).foregroundStyle(VA.dim)
      ForEach(Array(ms.enumerated()), id: \.offset) { _, m in
        VStack(alignment: .leading, spacing: 8) {
          HStack {
            Text(kind == .photo ? "The photo" : "\(Self.clock(m.a, tenths: true)) – \(Self.clock(m.b, tenths: true))")
              .font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(VA.text)
            Spacer()
            if m.faces > 0 { Label("\(m.faces)", systemImage: "person.fill").font(.caption).foregroundStyle(VA.dim) }
            Label("\(Int((m.sharpness * 100).rounded()))%", systemImage: "camera.aperture").font(.caption).foregroundStyle(VA.dim)
          }
          if !m.labels.isEmpty { chips(m.labels) }
          if !m.text.isEmpty { Text("“\(m.text.joined(separator: " "))”").font(.footnote).foregroundStyle(VA.text.opacity(0.85)) }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading).background(VA.card, in: RoundedRectangle(cornerRadius: 12))
      }
      Text("The camera number is how sharp it is, against the rest of the clip.").font(.caption).foregroundStyle(VA.dim)
    } else {
      empty("No scenes were read for this clip.")
    }
  }

  // MARK: audio

  @ViewBuilder private var audio: some View {
    if let env = analysis.envelope, !env.db.isEmpty {
      let p = analysis.pauses, duration = max(analysis.duration, Double(env.db.count) * env.hop)
      Text("Loudness over the clip. Gold is speech; the gaps between are the pauses VidAgent can cut at.").font(.footnote).foregroundStyle(VA.dim)
      Canvas { ctx, size in
        let x = { (t: Double) in CGFloat(t / duration) * size.width }
        for c in p?.chunks ?? [] {
          ctx.fill(Path(CGRect(x: x(c.a), y: 0, width: max(1, x(c.b) - x(c.a)), height: size.height)), with: .color(VA.gold.opacity(0.18)))
        }
        // the level, bucketed to the width (the loudest in each bucket), -60 dB at the middle line
        let n = Int(size.width), per = max(1, env.db.count / max(1, n))
        var path = Path()
        for i in 0..<min(n, env.db.count) {
          let lo = min(env.db.count - 1, i * per), hi = min(env.db.count, lo + per)
          let db = Double(env.db[lo..<hi].max() ?? -60), h = CGFloat(max(0, min(1, (db + 60) / 60))) * size.height
          path.addRect(CGRect(x: CGFloat(i), y: (size.height - h) / 2, width: 1, height: max(1, h)))
        }
        ctx.fill(path, with: .color(VA.text.opacity(0.7)))
        if let th = p?.thresholdDb {
          let y = (1 - CGFloat(max(0, min(1, (Double(th) + 60) / 60)))) * size.height / 2
          ctx.stroke(Path { $0.move(to: CGPoint(x: 0, y: y)); $0.addLine(to: CGPoint(x: size.width, y: y)) }, with: .color(VA.gold), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        }
      }
      .frame(height: 120).padding(10).background(VA.card, in: RoundedRectangle(cornerRadius: 12))
      HStack { Text("0:00"); Spacer(); Text(Self.clock(duration)) }.font(.caption.monospacedDigit()).foregroundStyle(VA.dim)
      if let p {
        card("Speech and pauses") {
          fact("Background level", String(format: "%.0f dB", p.floorDb))
          fact("Counts as speech above", String(format: "%.0f dB (the dashed line)", p.thresholdDb))
          fact("Shortest pause", String(format: "%.2f s", p.minPause))
          fact("Stretches of speech", "\(p.chunks.count)")
          fact("Places to cut mid-sentence", "\(p.dips.count)")
        }
      }
    } else {
      empty("No sound was measured for this clip.")
    }
  }

  // MARK: pieces

  private func card<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(title).font(.headline).foregroundStyle(VA.text).padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 4)
      c()
    }
    .padding(.bottom, 8).frame(maxWidth: .infinity, alignment: .leading).background(VA.card, in: RoundedRectangle(cornerRadius: 16))
  }
  /// A reading for the AI in plain words.
  static func readingName(_ s: Stage) -> String {
    switch s {
    case .transcript: "what's said"
    case .faces: "faces"
    case .labels: "text on screen"
    case .moments: "what's seen"
    default: s.rawValue
    }
  }

  private func fact(_ label: String, _ value: String) -> some View {
    HStack(alignment: .firstTextBaseline) {
      Text(label).foregroundStyle(VA.dim)
      Spacer(minLength: 12)
      Text(value).foregroundStyle(VA.text).multilineTextAlignment(.trailing)
    }
    .font(.subheadline).padding(.horizontal, 14).padding(.vertical, 6)
  }
  private func chips(_ items: [String]) -> some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 6) {
        ForEach(items, id: \.self) { Text($0).font(.caption).foregroundStyle(VA.text).padding(.horizontal, 8).padding(.vertical, 4).background(VA.bg, in: Capsule()) }
      }
    }
  }
  private func empty(_ t: String) -> some View {
    Text(t).font(.subheadline).foregroundStyle(VA.dim).frame(maxWidth: .infinity).padding(.vertical, 40)
  }

  /// The clip's analysis as JSON, to send or save.
  private func shareData() {
    let enc = JSONEncoder()
    enc.outputFormatting = [.prettyPrinted, .sortedKeys]
    enc.dateEncodingStrategy = .iso8601
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(clip.file.deletingPathExtension().lastPathComponent + " analysis.json")
    guard let d = try? enc.encode(analysis), (try? d.write(to: url, options: .atomic)) != nil else { return }
    ShareSheet.present(url)
  }

  /// 1:05, or 1:05.3 with tenths.
  static func clock(_ s: Double, tenths: Bool = false) -> String {
    let m = Int(s) / 60, sec = s - Double(m * 60)
    return tenths ? String(format: "%d:%04.1f", m, sec) : String(format: "%d:%02d", m, Int(sec))
  }
}

/// A frame of the clip at a time, with boxes drawn on it in the analysed frame's own pixel space.
private struct FrameWithBoxes: View {
  let clip: ImportedClip
  let t: Double
  let frame: CGSize
  let boxes: [CGRect]
  @State private var image: UIImage?

  var body: some View {
    Color.clear.aspectRatio(CGSize(width: max(1, frame.width), height: max(1, frame.height)), contentMode: .fit)
      .overlay {
        if let image { Image(uiImage: image).resizable().scaledToFill() } else { VA.card.overlay { ProgressView() } }
      }
      .overlay {
        GeometryReader { g in
          let k = g.size.width / max(1, frame.width)
          ForEach(Array(boxes.enumerated()), id: \.offset) { _, b in
            RoundedRectangle(cornerRadius: 3).stroke(VA.gold, lineWidth: 2)
              .frame(width: max(2, b.width * k), height: max(2, b.height * k))
              .position(x: b.midX * k, y: b.midY * k)
          }
        }
      }
      .clipShape(RoundedRectangle(cornerRadius: 12))
      .task(id: t) {
        try? await Task.sleep(for: .milliseconds(120))   // while scrubbing, only where it stops
        guard !Task.isCancelled else { return }
        if MediaKind.of(clip.file) == .photo { image = UIImage(contentsOfFile: clip.file.path) }
        else if let img = await MediaThumb.image(clip.file, maxSide: 900, at: max(0, t)) { image = img }
      }
  }
}

/// Faces: where the largest face is, at any moment (scrub), and when there's one at all (the strip).
private struct FaceInspector: View {
  let clip: ImportedClip
  let analysis: ClipAnalysis
  @State private var t = 0.0

  var body: some View {
    if let f = analysis.faces, !f.samples.isEmpty {
      let s = f.samples.min { abs($0.t - t) < abs($1.t - t) } ?? f.samples[0]
      VStack(alignment: .leading, spacing: 12) {
        Text("The largest face, checked every \(String(format: "%.2g", f.step)) s. VidAgent keeps captions and graphics clear of it and frames crops around it.")
          .font(.footnote).foregroundStyle(VA.dim)
        FrameWithBoxes(clip: clip, t: s.t, frame: CGSize(width: f.frameWidth, height: f.frameHeight),
                       boxes: s.w.map { [CGRect(x: s.x ?? 0, y: s.y ?? 0, width: $0, height: s.h ?? 0)] } ?? [])
          .frame(maxHeight: 420).frame(maxWidth: .infinity)
        Slider(value: $t, in: 0...max(0.01, analysis.duration)).tint(VA.gold).accessibilityIdentifier("analysis-face-time")
        HStack {
          Text(ClipAnalysisView.clock(s.t, tenths: true)).monospacedDigit()
          Spacer()
          Text(s.w == nil ? "No face" : "Face at \(Int(s.x ?? 0)), \(Int(s.y ?? 0)) · \(Int(s.w ?? 0)) × \(Int(s.h ?? 0)) px")
        }
        .font(.footnote).foregroundStyle(VA.dim)
        Canvas { ctx, size in
          let n = f.samples.count
          for (i, x) in f.samples.enumerated() where x.w != nil {
            ctx.fill(Path(CGRect(x: CGFloat(i) / CGFloat(n) * size.width, y: 0, width: max(1, size.width / CGFloat(n)), height: size.height)), with: .color(VA.gold))
          }
          let at = CGFloat(t / max(0.01, analysis.duration)) * size.width
          ctx.fill(Path(CGRect(x: at - 1, y: 0, width: 2, height: size.height)), with: .color(VA.text))
        }
        .frame(height: 14).background(VA.card, in: RoundedRectangle(cornerRadius: 4))
        Text("Gold: a face is on screen.").font(.caption).foregroundStyle(VA.dim)
      }
    } else {
      Text("No faces were tracked in this clip.").font(.subheadline).foregroundStyle(VA.dim).frame(maxWidth: .infinity).padding(.vertical, 40)
    }
  }
}

/// Text on screen: each frame text was read on, its words, and a box round each word on the frame.
private struct OnScreenText: View {
  let clip: ImportedClip
  let analysis: ClipAnalysis
  @State private var picked = 0

  var body: some View {
    let frames = analysis.labels.filter { !$0.words.isEmpty }
    if frames.isEmpty {
      Text("No text was read on screen.").font(.subheadline).foregroundStyle(VA.dim).frame(maxWidth: .infinity).padding(.vertical, 40)
    } else {
      let f = frames[min(picked, frames.count - 1)]
      VStack(alignment: .leading, spacing: 12) {
        Text("Words read on screen (the AI uses them for highlights and zooms). Click a time to see where.").font(.footnote).foregroundStyle(VA.dim)
        FrameWithBoxes(clip: clip, t: f.t, frame: CGSize(width: f.width, height: f.height), boxes: f.words.map(box))
          .frame(maxHeight: 420).frame(maxWidth: .infinity)
        ForEach(Array(frames.enumerated()), id: \.offset) { i, fr in
          Button { picked = i } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
              Text(analysis.kind == .photo ? "Photo" : ClipAnalysisView.clock(fr.t, tenths: true)).font(.caption.monospacedDigit())
                .foregroundStyle(i == picked ? VA.accent : VA.dim).frame(width: 56, alignment: .leading)
              Text(lines(fr)).font(.subheadline).foregroundStyle(VA.text).multilineTextAlignment(.leading)
              Spacer(minLength: 0)
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(VA.card, in: RoundedRectangle(cornerRadius: 12))
            .overlay { if i == picked { RoundedRectangle(cornerRadius: 12).strokeBorder(VA.gold, lineWidth: 1.5) } }
          }
          .buttonStyle(.plain)
        }
      }
    }
  }
  private func lines(_ f: LabelFrame) -> String {
    Dictionary(grouping: f.words, by: \.line).sorted { $0.key < $1.key }.map { $0.value.map(\.w).joined(separator: " ") }.joined(separator: "\n")
  }
  private func box(_ w: OCRWord) -> CGRect {
    let pts = [w.tl, w.tr, w.bl, w.br].filter { $0.count > 1 }
    guard let x0 = pts.map({ $0[0] }).min(), let x1 = pts.map({ $0[0] }).max(), let y0 = pts.map({ $0[1] }).min(), let y1 = pts.map({ $0[1] }).max() else { return .zero }
    return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
  }
}
