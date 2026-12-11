// What an AI needs to find its way around footage without watching it: moments (what's seen, the text shown,
// faces, sharpness, every half second, grouped), the best frame in a range for a freeze, a contact sheet of a whole
// clip, words found on a still by their text, and "listen" (splice an edit's audio and re-transcribe it).
import Foundation
import AVFoundation
import CoreGraphics
import CoreText
import Vision

/// A stretch of a clip that looks the same: what's in it, the text on screen, how many faces, and its sharpest time.
public struct Moment: Codable, Sendable {
  public var a: Double, b: Double
  public var best: Double                // sharpest (or most readable) time
  public var labels: [String]            // scene / object labels, most frequent first
  public var text: [String]              // words read on screen
  public var faces: Int
  public var sharpness: Double           // 0…1 within the clip
}

public enum Moments {
  struct Sample { var t: Double; var labels: [String]; var words: [String]; var faces: Int; var sharp: Double }

  /// Samples every `step` seconds and groups neighbours that show the same thing into moments of at most 4 s.
  public static func scan(_ asset: AVAsset, duration: Double, step: Double = 0.5, extraRotation: Int = 0) async -> [Moment] {
    let times = Frames.sampleTimes(from: min(0.25, duration / 2), to: max(duration - 0.05, 0.01), step: step, cap: 400)
    var samples: [Sample] = []
    await Frames.each(Frames.generator(asset, maxSize: 960, tolerance: 0.1), at: times) { t, img in
      samples.append(sample(img, t: t, extraRotation: extraRotation))
    }
    return group(samples.sorted { $0.t < $1.t }, step: times.count > 1 ? times[1] - times[0] : step)
  }

  /// One moment for a photo.
  public static func photo(_ img: CGImage) -> [Moment] {
    let s = sample(img, t: 0, extraRotation: 0)
    return [Moment(a: 0, b: 0, best: 0, labels: s.labels, text: s.words, faces: s.faces, sharpness: 1)]
  }

  static func sample(_ img: CGImage, t: Double, extraRotation: Int) -> Sample {
    let cls = VNClassifyImageRequest()
    let boxes = VNDetectTextRectanglesRequest()
    let face = VNDetectFaceRectanglesRequest()
    let handler = VNImageRequestHandler(cgImage: img, orientation: Orientation.cg(extraRotation), options: [:])
    try? handler.perform([cls, boxes, face])
    let labels = (cls.results ?? []).filter { $0.confidence > 0.3 }.prefix(5).map(\.identifier)
    // read only frames that show text, and read them properly (the fast reader turns labels into noise)
    var words: [String] = []
    if (boxes.results?.count ?? 0) >= 2 {
      let txt = VNRecognizeTextRequest(); txt.recognitionLevel = .accurate; txt.usesLanguageCorrection = true
      try? handler.perform([txt])
      let lines: [String] = (txt.results ?? [])
        .filter { $0.confidence > 0.5 }
        .compactMap { $0.topCandidates(1).first?.string }
      let tokens: [String] = lines.flatMap { line in
        line.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "%" }).map(String.init)
      }
      words = tokens.filter { $0.count > 2 || $0.contains(where: \.isNumber) }
    }
    return Sample(t: t, labels: Array(labels), words: words, faces: face.results?.count ?? 0, sharp: Frames.sharpness(img))
  }

  static func group(_ s: [Sample], step: Double) -> [Moment] {
    guard !s.isEmpty else { return [] }
    let maxSharp = max(s.map(\.sharp).max() ?? 1, 1e-6)
    func jaccard(_ a: [String], _ b: [String]) -> Double {
      let A = Set(a), B = Set(b); if A.isEmpty && B.isEmpty { return 1 }
      return Double(A.intersection(B).count) / Double(max(A.union(B).count, 1))
    }
    var runs: [[Sample]] = [[s[0]]]
    for x in s.dropFirst() {
      let run = runs[runs.count - 1], last = run[run.count - 1]
      let same = jaccard(last.labels, x.labels) >= 0.4 && (last.words.isEmpty == x.words.isEmpty) && (last.faces > 0) == (x.faces > 0)
      if same && x.t - run[0].t < 4 { runs[runs.count - 1].append(x) } else { runs.append([x]) }
    }
    return runs.map { r in
      var count: [String: Int] = [:]; for l in r.flatMap(\.labels) { count[l, default: 0] += 1 }
      var seen = Set<String>(); let words = r.flatMap(\.words).filter { seen.insert($0.uppercased()).inserted }
      // best: sharp, and readable when there's text
      let best = r.max { ($0.sharp / maxSharp + Double($0.words.count) * 0.03) < ($1.sharp / maxSharp + Double($1.words.count) * 0.03) }!
      return Moment(a: max(0, r[0].t - step / 2), b: r[r.count - 1].t + step / 2, best: best.t,
                    labels: count.sorted { $0.value > $1.value }.map(\.key).prefix(6).map { $0 }, text: Array(words.prefix(24)),
                    faces: r.map(\.faces).max() ?? 0, sharpness: (best.sharp / maxSharp * 100).rounded() / 100)
    }
  }
}

public enum BestFrame {
  public enum Goal: String, Sendable { case sharp, text, face }

  /// The best time in [a, b]: sampled every 1/10 s (at most 40 frames) and scored for the goal.
  public static func find(_ asset: AVAsset, a: Double, b: Double, goal: Goal, extraRotation: Int = 0) async -> (t: Double, score: Double)? {
    let n = max(1, min(40, Int((b - a) * 10)))
    let times = (0..<n).map { a + (b - a) * (Double($0) + 0.5) / Double(n) }
    let frames = await Frames.images(Frames.generator(asset, maxSize: 720, tolerance: 1.0 / 60), at: times)
    var best: (Double, Double)? = nil
    for (t, img) in frames {
      var score = Frames.sharpness(img)
      switch goal {
      case .sharp: break
      case .text:
        let r = VNRecognizeTextRequest(); r.recognitionLevel = .fast; r.usesLanguageCorrection = false
        try? VNImageRequestHandler(cgImage: img, orientation: Orientation.cg(extraRotation), options: [:]).perform([r])
        let readable = (r.results ?? []).reduce(0.0) { $0 + Double($1.confidence) * Double($1.topCandidates(1).first?.string.count ?? 0) }
        score = score * 0.02 + readable
      case .face:
        let r = VNDetectFaceCaptureQualityRequest()
        try? VNImageRequestHandler(cgImage: img, orientation: Orientation.cg(extraRotation), options: [:]).perform([r])
        score = Double(r.results?.compactMap(\.faceCaptureQuality).max() ?? 0) * 1000 + score * 0.01
      }
      if best == nil || score > best!.1 { best = (t, score) }
    }
    return best.map { (t: ($0.0 * 1000).rounded() / 1000, score: $0.1) }
  }
}

public enum ContactSheet {
  /// A grid of frames, each stamped with its time; `cols` across, each `cell` px wide.
  public static func make(_ frames: [(t: Double, image: CGImage)], cols: Int = 5, cell: Int = 240) -> CGImage? {
    guard let first = frames.first?.image else { return nil }
    let ch = Int(Double(cell) * Double(first.height) / Double(first.width)), rows = (frames.count + cols - 1) / cols
    let W = cols * cell + (cols + 1) * 4, H = rows * ch + (rows + 1) * 4
    guard let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
    ctx.setFillColor(CGColor(gray: 0.1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
    let font = CTFontCreateWithName("Helvetica-Bold" as CFString, CGFloat(cell) / 9, nil)
    for (i, f) in frames.enumerated() {
      let x = 4 + (i % cols) * (cell + 4), y = H - (4 + (i / cols + 1) * (ch + 4)) + 4
      ctx.draw(f.image, in: CGRect(x: x, y: y, width: cell, height: ch))
      let label = String(format: "%.1fs", f.t)
      let line = CTLineCreateWithAttributedString(NSAttributedString(string: label, attributes: [
        NSAttributedString.Key(kCTFontAttributeName as String): font,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1)]))
      let w = CTLineGetTypographicBounds(line, nil, nil, nil)
      ctx.setFillColor(CGColor(gray: 0, alpha: 0.6))
      ctx.fill(CGRect(x: CGFloat(x), y: CGFloat(y), width: CGFloat(w) + 10, height: CGFloat(cell) / 7))
      ctx.textPosition = CGPoint(x: CGFloat(x) + 5, y: CGFloat(y) + CGFloat(cell) / 30)
      CTLineDraw(line, ctx)
    }
    return ctx.makeImage()
  }
}

extension LabelReader {
  /// Where a phrase is printed on a read frame: the box around its words (consecutive, case and punctuation
  /// ignored; the best partial run when the whole phrase isn't there). nil if nothing matches.
  public static func box(of phrase: String, in frame: LabelFrame) -> [Double]? { boxes(of: phrase, in: frame).first }

  /// Every place a phrase is printed on a read frame, in reading order.
  public static func boxes(of phrase: String, in frame: LabelFrame) -> [[Double]] {
    func norm(_ s: String) -> String { s.uppercased().filter { $0.isLetter || $0.isNumber || $0 == "%" } }
    let want = phrase.split(whereSeparator: { $0 == " " }).map { norm(String($0)) }.filter { !$0.isEmpty }
    guard !want.isEmpty else { return [] }
    let words = frame.words
    func matches(_ w: OCRWord, _ k: Int) -> Bool { norm(w.w) == want[k] || (want[k].count >= 4 && norm(w.w).hasPrefix(want[k])) }
    var runs: [[OCRWord]] = [], best = 0
    var i = 0
    while i < words.count {
      var k = 0, run: [OCRWord] = []
      while i + k < words.count, k < want.count, matches(words[i + k], k) { run.append(words[i + k]); k += 1 }
      if !run.isEmpty { runs.append(run); best = max(best, run.count); i += run.count } else { i += 1 }
    }
    // a one-word phrase may be glued into a longer token ("FRIED" in "FRIED-IN")
    if runs.isEmpty, want.count == 1, want[0].count >= 4 { runs = words.filter { norm($0.w).contains(want[0]) }.map { [$0] }; best = 1 }
    guard best > 0, Double(best) >= Double(want.count) * 0.6 else { return [] }
    return runs.filter { $0.count == best }.map { run in
      let xs = run.flatMap { [$0.tl[0], $0.tr[0], $0.bl[0], $0.br[0]] }, ys = run.flatMap { [$0.tl[1], $0.tr[1], $0.bl[1], $0.br[1]] }
      return [xs.min()!, ys.min()!, xs.max()!, ys.max()!]
    }
  }
}

public enum Listen {
  public struct Result: Sendable { public var transcript: Transcript; public var joins: [Double]; public var duration: Double }

  /// What's heard at one moment of the timeline: the item (`pieces[3]`, `clipOverlays[0]`), its clip and the clip's second.
  public struct Heard: Sendable, Equatable { public var item: String; public var clip: String; public var source: Double }

  /// Whether a main-track piece is heard: not muted (-60 dB and below is the edit format's mute, as VoiceBuilder has it),
  /// not deactivated, clip sound not muted for the whole edit, and not a photo.
  static func heard(_ p: EditDocument.Piece, _ doc: EditDocument, media: [String: URL]) -> Bool {
    func audible(_ g: Double?) -> Bool { (g ?? 0) > -60 }
    guard doc.audio.muteClips != true, p.disabled != true, !isPhoto(p.clip, media) else { return false }
    return audible(p.gainDb) || p.keyframes?.contains { audible($0.volume ?? -96) } == true
  }
  static func heard(_ o: EditDocument.ClipOverlay, media: [String: URL]) -> Bool {
    o.valid && o.disabled != true && o.audible && !isPhoto(o.clip, media)
  }
  private static func isPhoto(_ clip: String, _ media: [String: URL]) -> Bool { media[clip].map { MediaKind.of($0) == .photo } ?? false }

  /// Where what's heard is cut: the joins between main-track pieces where either side is heard, and the starts and ends
  /// of the overlay lane's videos that are heard. A voice on cut-out overlays over muted pieces is cut at the overlays,
  /// not at the pieces under it. Sorted; joins within 50 ms of each other count once.
  public static func audibleJoins(_ doc: EditDocument, media: [String: URL] = [:]) -> [Double] {
    var times: [Double] = []
    let starts = doc.pieceStarts
    for i in doc.pieces.indices.dropFirst() where heard(doc.pieces[i - 1], doc, media: media) || heard(doc.pieces[i], doc, media: media) {
      times.append(starts[i])
    }
    let end = doc.duration
    for o in doc.clipOverlays where heard(o, media: media) {
      if o.from > 0.05 { times.append(o.from) }
      if o.to < end - 0.05 { times.append(o.to) }
    }
    var out: [Double] = []
    for t in times.sorted() where out.last.map({ t - $0 > 0.05 }) ?? true { out.append(t) }
    return out
  }

  /// What's heard at timeline second t: the overlay lane's heard videos showing then, then the main-track piece if it's
  /// heard (the overlays first: they carry the voice when the pieces under them are muted).
  public static func heard(_ doc: EditDocument, at t: Double, media: [String: URL] = [:]) -> [Heard] {
    var out: [Heard] = []
    for (j, o) in doc.clipOverlays.enumerated() where heard(o, media: media) && t >= o.from && t < o.to {
      out.append(Heard(item: "clipOverlays[\(j)]", clip: o.clip, source: o.source(at: t)))
    }
    let starts = doc.pieceStarts
    if let i = doc.pieces.indices.last(where: { starts[$0] <= t }), t < starts[i] + doc.pieces[i].length, heard(doc.pieces[i], doc, media: media) {
      out.append(Heard(item: "pieces[\(i)]", clip: doc.pieces[i].clip, source: doc.pieces[i].source(at: t - starts[i])))
    }
    return out
  }

  /// The edit's audio between from and to (timeline seconds), re-transcribed, with the times of the joins in what's heard
  /// (`audibleJoins`, or `joins` when given), so a clipped or doubled word at a cut shows up next to its join.
  public static func edit(_ doc: EditDocument, media: [String: URL], from: Double = 0, to: Double? = nil, joins: [Double]? = nil) async throws -> Result {
    let r = Renderer(doc, media: media)
    let voice = try await r.voiceSamples()
    let sr = 48_000.0, a = max(0, Int(from * sr)), b = min(voice.count, Int((to ?? doc.duration) * sr))
    guard b > a else { throw RenderError("nothing to listen to between \(from) and \(to ?? doc.duration)") }
    // 48 kHz → 16 kHz for the recogniser (average of 3), with 1 s of silence after so the last word isn't lost
    var mono = [Float](); mono.reserveCapacity((b - a) / 3 + 16_000)
    var i = a; while i + 2 < b { mono.append((voice[i] + voice[i + 1] + voice[i + 2]) / 3); i += 3 }
    mono += [Float](repeating: 0, count: 16_000)
    let wav = FileManager.default.temporaryDirectory.appendingPathComponent("listen-\(UUID().uuidString).wav")
    defer { try? FileManager.default.removeItem(at: wav) }
    try AudioDecoder.writeWAV(MonoAudio(sampleRate: 16_000, samples: mono), to: wav)
    let tr = try await Transcriber.transcribe(wav, offset: from)
    let cuts = (joins ?? audibleJoins(doc, media: media)).filter { $0 > from && $0 < (to ?? doc.duration) }
    return Result(transcript: tr, joins: cuts, duration: (to ?? doc.duration) - from)
  }
}
