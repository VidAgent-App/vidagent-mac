// The timeline editor's captions and graphics over its preview: the edit's caption items (moved with the cut as it's
// edited, TimelineCut.captionMotion) and its other motion items, its graphics (moved with the cut as their blocks are,
// TimelineCut.graphicsMotion), drawn live by the motion runtime the render uses (MotionOverlay's page, VAScheme), in a
// see-through web view the preview's size, sought to the playhead as it moves.
//
// Single Line captions show the picture behind their words inverted, which a web view can't draw over another view:
// while the captions' In is Single Line, the first page hides them, and a second page, not shown, has them alone, a
// word at a time and white (va-caption-one.js). Each word is taken from it once, as a picture, and the preview's
// frames lay the one showing on with a difference blend (PreviewLook.singleLined), as the saved video does.
import AVFoundation
import SwiftUI
import WebKit
import VideoAgentCore

struct TimelineCaptions: UIViewRepresentable {
  let model: TimelineEditorModel
  let time: Double
  let revision: Int
  var scope: CaptionLayerScope = .all
  /// The caption selected (measured when it changes).
  var selected: String? = nil
  /// The captions' In, Out and Loop — global and per-caption overrides (their animations are put on the page when they change).
  var motions: CaptionEdits.MotionState = .init()
  /// The captions' translations (their second lines are put on the page when they change).
  var translation: CaptionTranslation? = nil
  /// Per-word caption highlights (their font, colour and scale are put on the page when they change).
  var highlights: CaptionHighlights? = nil

  func makeCoordinator() -> Coordinator { Coordinator(model: model, scope: scope) }
  func makeUIView(context: Context) -> UIView { context.coordinator.host }
  func updateUIView(_ v: UIView, context: Context) { context.coordinator.scope = scope; context.coordinator.update(time: time, revision: revision) }
  static func dismantleUIView(_ v: UIView, coordinator: Coordinator) { coordinator.remove() }

  @MainActor final class Coordinator: NSObject {
    let model: TimelineEditorModel
    var scope: CaptionLayerScope
    let host = Host()
    /// Everything (the Single Line captions hidden while there are any).
    private(set) lazy var main = Page(model: model, mode: "hide", scope: scope) { [weak self] in self?.refresh() }
    /// The Single Line captions alone, laid on with a difference blend (while the captions' In is Single Line).
    private var one: Page?
    var web: WKWebView? { main.web }

    init(model: TimelineEditorModel, scope: CaptionLayerScope = .all) {
      self.model = model
      self.scope = scope
      super.init()
      host.isUserInteractionEnabled = false
      host.laidOut = { [weak self] in self?.refresh() }
    }

    final class Host: UIView {
      var laidOut: (() -> Void)?
      override func layoutSubviews() { super.layoutSubviews(); laidOut?() }
    }

    private func refresh() { update(time: model.time, revision: model.captionRevision) }

    func remove() { main.stop(); one?.stop() }

    func update(time: Double, revision: Int) {
      let width = host.bounds.width
      guard width > 0, host.bounds.height > 0 else { return }
      main.scope = scope
      main.update(host: host, width: width, time: time, revision: revision) { [weak self] in
        guard let self, self.scope != .graphicsOnly else { return }
        self.measure()
      }
      // the Single Line page, over the first, while any caption comes in as Single Line
      let singleLine = scope != .graphicsOnly && model.cut.captionEdits.hasSingleLine
      if singleLine, one == nil {
        one = Page(model: model, mode: "only", scope: scope) { [weak self] in self?.refresh() }
      } else if !singleLine, let o = one {
        o.stop(); one = nil                              // (a take still running stops: its words never come back)
        if scope != .graphicsOnly { model.singleLineWordsChanged([]) }
      }
      one?.scope = scope
      one?.update(host: host, width: width, time: time, revision: revision)
      if scope != .graphicsOnly, model.selectedCaption != measured { measured = model.selectedCaption; measure() }
    }

    /// The caption last measured for, so a new selection is measured without waiting for a seek.
    private var measured: String?

    /// Where the selected caption's words are drawn now, in the preview's points; nil when it isn't on screen.
    private func measure() {
      guard let web = main.web, let key = model.selectedCaption else { model.setCaptionBounds(nil); return }
      web.callAsyncJavaScript("""
        const el = document.querySelector('[data-item="' + CSS.escape(id) + '"]');
        if (!el || el.style.display === "none") return null;
        // round its words alone (the boxes they sit in are as wide as the frame)
        const walk = document.createTreeWalker(el.shadowRoot || el, NodeFilter.SHOW_TEXT), range = document.createRange();
        let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity;
        for (let n = walk.nextNode(); n; n = walk.nextNode()) {
          if (!n.textContent.trim() || n.parentElement?.closest("style, script")) continue;
          range.selectNodeContents(n);
          for (const r of range.getClientRects()) {
            if (r.width < 1 || r.height < 1) continue;
            x0 = Math.min(x0, r.left); y0 = Math.min(y0, r.top); x1 = Math.max(x1, r.right); y1 = Math.max(y1, r.bottom);
          }
        }
        return x1 > x0 && y1 > y0 ? [x0, y0, x1 - x0, y1 - y0] : null;
        """, arguments: ["id": "cap:" + key], in: nil, in: .page) { [weak self] result in
        Task { @MainActor in
          guard let self, self.model.selectedCaption == key else { return }
          if case .success(let v) = result, let a = v as? [Double], a.count == 4 {
            self.model.setCaptionBounds((key, CGRect(x: a[0], y: a[1], width: a[2], height: a[3])))
          } else {
            self.model.setCaptionBounds(nil)
          }
        }
      }
    }
  }

  /// One page of the motion runtime in a see-through web view, kept to the cut and the playhead.
  @MainActor final class Page: NSObject, WKNavigationDelegate {
    let model: TimelineEditorModel
    /// va-caption-one.js's mode: "hide" (everything but Single Line captions) or "only" (those alone).
    let mode: String
    var scope: CaptionLayerScope
    private let loaded: () -> Void
    private(set) var web: WKWebView?
    private var ready = false
    private var shown = (revision: -1, width: CGFloat(0), scope: CaptionLayerScope.all)
    private var bootedSize: CGSize = .zero
    private weak var lastHost: UIView?
    private var resizeCommitTask: Task<Void, Never>?
    private var resizeEndObserver: NSObjectProtocol?
    private var seeking = false
    private var lastSoughtTime: Double?
    private var wanted: Double?
    private var afterSeek: (() -> Void)?

    init(model: TimelineEditorModel, mode: String, scope: CaptionLayerScope = .all, loaded: @escaping () -> Void) {
      self.model = model; self.mode = mode; self.scope = scope; self.loaded = loaded
      super.init()
      resizeEndObserver = NotificationCenter.default.addObserver(
        forName: .macLiveResizeDidEnd,
        object: nil,
        queue: .main
      ) { [weak self] _ in
        MainActor.assumeIsolated {
          self?.commitPendingResize()
        }
      }
    }

    private func layoutWebView(_ web: WKWebView, in host: UIView, scaleOnly: Bool) {
      let target = host.bounds.size
      guard target.width > 0, target.height > 0 else { return }
      if mode == "only" {
        if !scaleOnly {
          if abs(web.bounds.width - target.width) > 0.5 || abs(web.bounds.height - target.height) > 0.5 {
            web.transform = .identity
            web.frame = CGRect(x: -target.width - 50, y: 0, width: target.width, height: target.height)
          }
          bootedSize = target
        }
        return
      }
      if scaleOnly, bootedSize.width > 0, bootedSize.height > 0 {
        let sx = target.width / bootedSize.width
        let sy = target.height / bootedSize.height
        web.bounds = CGRect(origin: .zero, size: bootedSize)
        web.center = CGPoint(x: host.bounds.midX, y: host.bounds.midY)
        web.transform = CGAffineTransform(scaleX: sx, y: sy)
      } else {
        web.transform = .identity
        web.bounds = CGRect(origin: .zero, size: target)
        web.center = CGPoint(x: host.bounds.midX, y: host.bounds.midY)
        bootedSize = target
      }
    }

    private func scheduleResizeCommit(host: UIView) {
      resizeCommitTask?.cancel()
      resizeCommitTask = nil
      // While AppKit live-resize or a pane divider drag is active, wait for .macLiveResizeDidEnd.
      if MacLiveResize.shared.isResizing { return }
      resizeCommitTask = Task { [weak self, weak host] in
        try? await Task.sleep(for: .milliseconds(140))
        guard let self, let host, !Task.isCancelled, !self.stopped else { return }
        if MacLiveResize.shared.isResizing { return }
        self.commitPendingResize(host: host)
      }
    }

    private func commitPendingResize(host: UIView? = nil) {
      guard !stopped, ready, let host = host ?? lastHost else { return }
      let width = host.bounds.width
      guard width > 0, host.bounds.height > 0 else { return }
      resizeCommitTask?.cancel()
      resizeCommitTask = nil
      let hasScaleTransform = web.map { !$0.transform.isIdentity } ?? false
      let widthDiff = abs(shown.width - width) > 0.5
      let sizeDiff = abs(bootedSize.width - host.bounds.width) > 0.5 || abs(bootedSize.height - host.bounds.height) > 0.5
      if widthDiff || sizeDiff || hasScaleTransform {
        if let web { layoutWebView(web, in: host, scaleOnly: false) }
        if widthDiff || sizeDiff {
          boot(width: width, revision: model.captionRevision)
          if mode == "only" {
            takeWords(width: width, revision: model.captionRevision, time: model.time)
          }
        }
      }
    }

    func update(host: UIView, width: CGFloat, time: Double, revision: Int, afterSeek: (() -> Void)? = nil) {
      self.afterSeek = afterSeek
      self.lastHost = host
      if web == nil { start(host: host, width: width, revision: revision) }
      guard ready else {
        if let web { layoutWebView(web, in: host, scaleOnly: false) }
        return
      }
      let contentChanged = shown.revision != revision || shown.scope != scope
      let widthChanged = abs(shown.width - width) > 0.5
      let heightChanged = bootedSize.height <= 0 || abs(bootedSize.height - host.bounds.height) > 0.5
      let hasScaleTransform = web.map { !$0.transform.isIdentity } ?? false
      if contentChanged {
        resizeCommitTask?.cancel()
        resizeCommitTask = nil
        if let web { layoutWebView(web, in: host, scaleOnly: false) }
        boot(width: width, revision: revision)
      } else if bootedSize.height <= 0 && host.bounds.height > 0 {
        if let web { layoutWebView(web, in: host, scaleOnly: false) }
        if widthChanged { boot(width: width, revision: revision) }
      } else if widthChanged || heightChanged {
        // Defer full DOM teardown + JSONSerialization + JS shell reboot during live resize; GPU-scale existing stage instead.
        if let web { layoutWebView(web, in: host, scaleOnly: true) }
        scheduleResizeCommit(host: host)
      } else if hasScaleTransform && !MacLiveResize.shared.isResizing {
        // Resize ended back within 0.5pt of starting size: clear the live-resize scale transform cleanly.
        resizeCommitTask?.cancel()
        resizeCommitTask = nil
        if let web { layoutWebView(web, in: host, scaleOnly: false) }
      }
      setMoves(revision: revision)
      setSubs(revision: revision)
      setHighlights(revision: revision)
      setOne(revision: revision)
      // the page of Single Line captions isn't shown: its words are taken as pictures when they change, not sought to
      // the playhead
      if mode == "only" {
        if !contentChanged && (widthChanged || MacLiveResize.shared.isResizing) {
          return
        }
        if let web { layoutWebView(web, in: host, scaleOnly: false) }
        takeWords(width: width, revision: revision, time: time)
      } else {
        seek(time)
      }
    }

    /// The page gone (Single Line off, the editor closing): a take running stops and hands nothing over.
    private(set) var stopped = false
    func stop() {
      stopped = true
      resizeCommitTask?.cancel(); resizeCommitTask = nil
      if let obs = resizeEndObserver {
        NotificationCenter.default.removeObserver(obs)
        resizeEndObserver = nil
      }
      taking?.cancel(); taking = nil
      web?.removeFromSuperview()
    }

    /// Each Single Line word as a picture of just its box (white on clear) and when it shows, handed to the preview
    /// (PreviewLook.setWords). A word an Out or a Loop moves is a picture a pose (CaptionAnimations.singleLineSlices; a
    /// pose that comes back reuses its picture). Taken near the playhead as it moves, nearest first, handed over a few at
    /// a time, and let go of far from it, so a long video's words never all sit in memory or wait to be taken; a run of
    /// taking starts again where the playhead has gone. All taken again when what they're drawn from changes (the
    /// captions, their animations or second lines, the preview's size), and the slices are worked out only then.
    private typealias Slice = (id: String, from: Double, to: Double, at: Double, pose: String)
    private var table: (key: String, slices: [Slice])?
    private var pictures: [String: (image: CIImage, box: CGRect, page: CGSize)] = [:]    // by pose
    private var taking: Task<Void, Never>?
    private var takingAround = 0.0, trimmedAt = -Double.infinity
    /// The words to draw, near the playhead, from the pictures taken.
    private func handOver(near time: Double) {
      guard let table else { return }
      let words = table.slices.compactMap { sl -> PreviewLook.Word? in
        guard sl.to > time - 10, sl.from < time + 20, let p = pictures[sl.pose] else { return nil }
        return .init(from: sl.from, to: sl.to, image: p.image, box: p.box, page: p.page)
      }
      model.singleLineWordsChanged(words)
    }
    private func takeWords(width: CGFloat, revision: Int, time: Double) {
      guard !stopped else { return }
      let key = "\(revision)|\(Int(width))|\(String(describing: model.cut.captionEdits))"
      if table?.key != key {
        table = (key, model.previewSingleLineSlices())
        pictures = [:]
        taking?.cancel(); taking = nil
        model.singleLineWordsChanged([])
      }
      guard let table, let web else { return }
      // a run of taking for where the playhead was: started again where it is now
      if taking != nil, abs(time - takingAround) > 1 { taking?.cancel(); taking = nil }
      guard taking == nil else { return }
      // let go of the pictures far from the playhead (now and then, not every tick)
      if abs(time - trimmedAt) > 2 {
        trimmedAt = time
        var keep = Set<String>()
        for sl in table.slices where sl.to > time - 10 && sl.from < time + 20 { keep.insert(sl.pose) }
        if pictures.keys.contains(where: { !keep.contains($0) }) { pictures = pictures.filter { keep.contains($0.key) }; handOver(near: time) }
      }
      // the pictures to take: a second behind the playhead to six ahead (two for a moving word's: many a second), nearest
      // first, each pose once
      var seen = Set<String>(), near: [Slice] = []
      for sl in table.slices {
        let ahead = sl.id.contains("@") ? 2.0 : 6.0
        guard sl.to > time - 1, sl.from < time + ahead, pictures[sl.pose] == nil, !seen.contains(sl.pose) else { continue }
        seen.insert(sl.pose); near.append(sl)
      }
      near.sort { abs(($0.from + $0.to) / 2 - time) < abs(($1.from + $1.to) / 2 - time) }
      guard !near.isEmpty else { return }
      let k = table.key
      takingAround = time
      taking = Task { [weak self] in
        try? await Task.sleep(for: .milliseconds(150))          // (a run of changes: taken once they settle)
        var since = 0
        for w in near {
          guard let self, !Task.isCancelled, !self.stopped, self.table?.key == k else { return }
          // the page at the word's moment (its middle, or a pose's first frame), and where its letters are (the visible
          // captions' text, in the page's points)
          let got = try? await web.callAsyncJavaScript("""
            if (window.__motion) { await window.__motion.ready; await window.__motion.seek(t); }
            let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity;
            const range = document.createRange();
            for (const el of document.querySelectorAll('[data-item^="cap:"]')) {
              if (el.style.display === "none") continue;
              const walk = document.createTreeWalker(el.shadowRoot || el, NodeFilter.SHOW_TEXT);
              for (let n = walk.nextNode(); n; n = walk.nextNode()) {
                if (!n.textContent.trim() || n.parentElement?.closest("style, script")) continue;
                range.selectNodeContents(n);
                for (const r of range.getClientRects()) {
                  if (r.width < 1 || r.height < 1) continue;
                  x0 = Math.min(x0, r.left); y0 = Math.min(y0, r.top); x1 = Math.max(x1, r.right); y1 = Math.max(y1, r.bottom);
                }
              }
            }
            return x1 > x0 && y1 > y0 ? [x0, y0, x1 - x0, y1 - y0] : null;
            """, arguments: ["t": w.at], in: nil, contentWorld: .page)
          guard !Task.isCancelled, !self.stopped, let a = got as? [Double], a.count == 4 else { continue }
          // (a margin for a stroke or shadow round the letters)
          let box = CGRect(x: a[0], y: a[1], width: a[2], height: a[3]).insetBy(dx: -8, dy: -8).intersection(web.bounds)
          guard box.width >= 1, box.height >= 1 else { continue }
          let cfg = WKSnapshotConfiguration()
          cfg.afterScreenUpdates = true
          cfg.rect = box
          guard let shot = try? await web.takeSnapshot(configuration: cfg), let cg = shot.cgImage else { continue }
          self.pictures[w.pose] = (CIImage(cgImage: cg), box, web.bounds.size)
          // (handed over a few at a time: the one showing first, without waiting for the rest)
          since += 1
          if since == 1 || since % 6 == 0 { self.handOver(near: self.model.time) }
        }
        guard let self, !Task.isCancelled, !self.stopped, self.table?.key == k else { return }
        self.taking = nil
        self.handOver(near: self.model.time)
      }
    }

    /// The captions' animations on the page (va-caption-moves.js), worked out again when the captions or their
    /// animations change.
    private var moves: (revision: Int, motions: CaptionEdits.MotionState, script: String?)?
    private func setMoves(revision: Int) {
      let motions = model.cut.captionEdits.motionState
      guard moves == nil || moves?.revision != revision || moves?.motions != motions else { return }
      let script = model.previewCaptionMoves()
      let changed = moves?.script != script
      moves = (revision, motions, script)
      guard changed else { return }
      run(script ?? "window.__VA_CAPTION_MOVES__ = null;")
    }
    /// The captions' translated second lines on the page (va-caption-subs.js), worked out again when the captions or their
    /// translations change.
    private var subs: (revision: Int, translation: CaptionTranslation?, script: String?)?
    private func setSubs(revision: Int) {
      let t = model.cut.captionEdits.translation
      guard subs == nil || subs?.revision != revision || subs?.translation != t else { return }
      let script = model.previewCaptionSubs()
      let changed = subs?.script != script
      subs = (revision, t, script)
      guard changed else { return }
      run(script ?? "window.__VA_CAPTION_SUBS__ = null;")
    }
    /// Per-word caption highlights on the page (va-caption-highlights.js), worked out again when captions or highlights change.
    private var highlights: (revision: Int, value: CaptionHighlights?, script: String?)?
    private func setHighlights(revision: Int) {
      let h = model.cut.captionEdits.highlights
      guard highlights == nil || highlights?.revision != revision || highlights?.value != h else { return }
      let script = model.previewCaptionHighlights()
      let changed = highlights?.script != script
      highlights = (revision, h, script)
      guard changed else { return }
      run(script ?? "window.__VA_CAPTION_HIGHLIGHTS__ = null;")
    }
    /// Single Line captions' words on the page (va-caption-one.js), worked out again when the captions or their In change.
    private var one: (revision: Int, motions: CaptionEdits.MotionState, script: String?)?
    private func setOne(revision: Int) {
      let motions = model.cut.captionEdits.motionState
      guard one == nil || one?.revision != revision || one?.motions != motions else { return }
      let script = model.previewCaptionOne()
      let changed = one?.script != script
      one = (revision, motions, script)
      guard changed else { return }
      run(script ?? "window.__VA_CAPTION_ONE__ = null;")
    }
    private func run(_ script: String) {
      web?.evaluateJavaScript(script) { [weak self] _, _ in
        Task { @MainActor in self?.seek(self?.model.time ?? 0, force: true) }
      }
    }

    private func scale(_ width: CGFloat) -> Double { Double(width) / Double(max(1, model.format.width)) }

    /// The page with the captions and graphics as they are now; nothing drawn without either, or without a runtime.
    private func start(host: UIView, width: CGFloat, revision: Int) {
      let f = model.format
      let json = model.previewMotion(scope: scope).flatMap { try? JSONSerialization.data(withJSONObject: $0) }.map { String(decoding: $0, as: UTF8.self) } ?? #"{"v":1,"items":[]}"#
      guard MotionFiles.available,
            let html = MotionOverlay.page(json: json, width: f.width, height: f.height, fps: f.fps, layer: .all, scale: scale(width),
                                          captionMovesLater: true, captionSubsLater: true, captionHighlightsLater: true, captionOneLater: mode) else { return }
      let cfg = WKWebViewConfiguration()
      cfg.websiteDataStore = .nonPersistent()
      cfg.setURLSchemeHandler(model.captionScheme(html: html), forURLScheme: "va")
      let web = WKWebView(frame: host.bounds, configuration: cfg)
      web.isOpaque = false
      web.backgroundColor = .clear
      web.scrollView.backgroundColor = .clear
      web.scrollView.isScrollEnabled = false
      web.scrollView.contentInsetAdjustmentBehavior = .never
      web.isUserInteractionEnabled = false
      web.navigationDelegate = self
      web.accessibilityElementsHidden = true
      // (Single Line's page: not shown, its words taken as pictures; off the screen to the left in the window, where a
      // web view still paints, as the saved video's capture views sit: a see-through one painted nothing)
      // (none until the preview's in a window: never inside the preview, where its words would show white, unblended)
      if mode == "only", host.window == nil { return }
      if mode == "only", let window = host.window {
        web.frame = CGRect(x: -host.bounds.width - 50, y: 0, width: host.bounds.width, height: host.bounds.height)
        window.addSubview(web)
      } else {
        host.addSubview(web)
      }
      self.web = web
      bootedSize = host.bounds.size
      shown = (revision, width, scope)
      web.load(URLRequest(url: URL(string: "va://page/index.html")!))
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
      Task { @MainActor in self.ready = true; self.loaded() }
    }

    /// The captions and graphics of the cut now, at the preview's size, without reloading the page.
    private func boot(width: CGFloat, revision: Int) {
      shown = (revision, width, scope)
      let doc = model.previewMotion(scope: scope) ?? ["v": 1, "items": []]
      guard let d = try? JSONSerialization.data(withJSONObject: doc) else { return }
      let js = """
        window.__MOTION_BOOT__ = {doc: \(String(decoding: d, as: UTF8.self)), mode: "render", device: true, scale: \(scale(width))};
        OCMotion.shell(document.getElementById("stage"));
        """
      web?.evaluateJavaScript(js) { [weak self] _, _ in Task { @MainActor in self?.seek(self?.model.time ?? 0, force: true) } }
    }

    /// Seeks to `t`, one seek at a time: while one runs, the latest time asked for waits for it.
    private func seek(_ t: Double, force: Bool = false) {
      guard let web else { return }
      if !force, let last = lastSoughtTime, abs(last - t) < 0.0005, !seeking, wanted == nil {
        afterSeek?()
        return
      }
      if seeking && !force { wanted = t; return }
      seeking = true
      lastSoughtTime = t
      web.callAsyncJavaScript("if (window.__motion) { await window.__motion.ready; await window.__motion.seek(t); } return true;",
                              arguments: ["t": t], in: nil, in: .page) { [weak self] _ in
        Task { @MainActor in
          guard let self else { return }
          self.seeking = false
          if let next = self.wanted { self.wanted = nil; self.seek(next, force: true) } else { self.afterSeek?() }
        }
      }
    }
  }
}

#if DEBUG
/// UI tests only (-uiTestInvertedProbe): how many of the preview's pixels at the playhead a Single Line word changed,
/// drawn through the playing preview's own composition (a still, a cover, has no word). Read again each second, in an
/// invisible element's value, with the words handed over and the playhead.
struct InvertedProbe: View {
  let model: TimelineEditorModel
  @State private var value = "-"
  static let on = ProcessInfo.processInfo.arguments.contains("-uiTestInvertedProbe")

  var body: some View {
    Color.clear.frame(width: 1, height: 1)
      .accessibilityElement()
      .accessibilityLabel("Inverted")
      .accessibilityValue(value)
      .accessibilityIdentifier("timeline.invertedProbe")
      .task {
        while !Task.isCancelled {
          // (against the same frame as a still, which never has the word: the pixels the word changed, whatever the
          // picture's colours or the word's opacity under an Out or a Loop)
          if let img = await model.previewPlayingFrame(size: CGSize(width: 180, height: 320)),
             let plain = await model.previewStill(size: CGSize(width: 180, height: 320)) {
            let w = model.look.wordTimes
            value = "\(Self.changed(img, plain)) inv=\(Self.changed(img, plain, inverted: true)) words=\(w.count) t=\(String(format: "%.2f", model.time)) at=\(w.contains { model.time >= $0.0 && model.time < $0.1 })"
          }
          try? await Task.sleep(for: .seconds(1))
        }
      }
  }

  /// How many pixels differ between two frames by more than 24 in a colour; `inverted`: of those, how many are the
  /// other frame's colours inverted (within 40 in every colour: a whole word, not a soft edge or a faded one).
  static func changed(_ a: CGImage, _ b: CGImage, inverted: Bool = false) -> Int {
    func pixels(_ img: CGImage) -> [UInt8] {
      var px = [UInt8](repeating: 0, count: 180 * 320 * 4)
      let ctx = CGContext(data: &px, width: 180, height: 320, bitsPerComponent: 8, bytesPerRow: 180 * 4, space: CGColorSpaceCreateDeviceRGB(),
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      ctx?.draw(img, in: CGRect(x: 0, y: 0, width: 180, height: 320))
      return px
    }
    let x = pixels(a), y = pixels(b)
    var n = 0
    for i in stride(from: 0, to: x.count, by: 4) {
      var differs = false
      for c in 0..<3 {
        if abs(Int(x[i + c]) - Int(y[i + c])) > 24 { differs = true; break }
      }
      guard differs else { continue }
      if !inverted {
        n += 1
      } else {
        var allInv = true
        for c in 0..<3 {
          if abs(Int(x[i + c]) - (255 - Int(y[i + c]))) > 40 { allInv = false; break }
        }
        if allInv { n += 1 }
      }
    }
    return n
  }
}
#endif

#if DEBUG
extension TimelineEditorModel {
  /// The playing preview's frame at the playhead, through its own composition (UI tests' probes).
  func previewPlayingFrame(size: CGSize) async -> CGImage? {
    guard let built = await TimelinePreview.build(cut: cut, media: store.media, doc: doc, look: look, size: size) else { return nil }
    let g = AVAssetImageGenerator(asset: built.item.asset)
    g.videoComposition = built.videoComposition
    g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = .zero
    return try? await g.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
  }
}
#endif
