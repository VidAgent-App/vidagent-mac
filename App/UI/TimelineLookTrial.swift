// Trying a look before adding it: in the desktop editor's browser a click on an effect, transition, filter,
// adjustment or sticker tile plays it on the person's own video in the player ("Previewing — Effects" in its header).
// The look goes into the cut through the same TimelineCut calls the add makes, so the preview draws it as it will be;
// the edit itself (`editCut`) never has it: no undo step, no draft, no live copy, no save. The trial's start and end:
// TimelineEditorModel.tryLook and endLookTrial (the end of TimelineEditor.swift). Its tiles: MacDesktopBrowser.swift
// (MacLookTile).
import SwiftUI
import UIKit
import VideoAgentCore

/// A look being tried: the edit without it, the cut with it, the stretch that plays and where the playhead was.
struct LookTrial {
  /// The tile ("effect:<kind>", "filter:1:<name>", …): the same tile again ends the trial.
  let id: String
  /// The browser's tab, as the player's header names it ("Previewing — Effects"), and the undo step's name if an edit
  /// made over the look some other way keeps it.
  let tab: String
  /// The edit, put back when the trial ends.
  let base: TimelineCut
  /// The cut with the look in, as the trial left it.
  var tried: TimelineCut
  /// What plays, round and round.
  let stretch: ClosedRange<Double>
  /// The playhead before the first tile was tried.
  let back: Double
  /// How many undo steps there were: more when the trial ends means something was edited over the look.
  let undoCount: Int
  var hidden = LookTrialHidden()
}

/// What a look being tried added to the timeline, kept off it while it's tried: new effect and filter blocks (by id),
/// new texts and stickers (by index), and the cut a transition was put on.
struct LookTrialHidden: Equatable {
  var effects: Set<String> = []
  var filters: Set<String> = []
  var texts: Set<Int> = []
  var stickers: Set<Int> = []
  var transition: Int?

  init() {}
  init(base: TimelineCut, tried: TimelineCut) {
    effects = Set(tried.creatorEffects.map(\.id)).subtracting(base.creatorEffects.map(\.id))
    filters = Set(tried.filterBlocks.map(\.id)).subtracting(base.filterBlocks.map(\.id))
    if tried.texts.count > base.texts.count { texts = Set(tried.texts.indices.filter { !base.texts.contains(tried.texts[$0]) }) }
    if tried.overlays.count > base.overlays.count { stickers = Set(tried.overlays.indices.filter { !base.overlays.contains(tried.overlays[$0]) }) }
    if tried.pieces.count == base.pieces.count {
      transition = tried.pieces.indices.first { tried.pieces[$0].transition != base.pieces[$0].transition }
    }
  }
}

extension TimelineEditorModel {
  /// The longest stretch a trial plays round and round: a long clip plays this much of itself, from a second before the
  /// playhead when the playhead is on it.
  static let lookTrialLongest = 5.0

  /// The stretch that plays for a look on `range` of the timeline: all of it up to `lookTrialLongest`, else that much of
  /// it from a second before the playhead `at` (from its start when the playhead isn't on it). Never shorter than
  /// 0.3 s, never past `length`.
  static func lookTrialStretch(_ range: ClosedRange<Double>, at t: Double, length: Double) -> ClosedRange<Double> {
    let lo = max(0, min(range.lowerBound, length)), hi = max(lo, min(range.upperBound, length))
    guard hi - lo > lookTrialLongest else { return lo...max(hi, min(length, lo + 0.3)) }
    let start = t >= lo && t < hi ? min(max(lo, t - 1), hi - lookTrialLongest) : lo
    return start...(start + lookTrialLongest)
  }

  /// An effect tile: a block at the playhead over everything beneath it (the desktop's effects track), as the tile's add
  /// makes, played once its drawer is ready.
  func tryEffect(_ t: CreatorEffects.Template) {
    guard !cut.pieces.isEmpty else { return }
    let at = time
    var full = false
    tryLook("effect:\(t.id)", tab: "Effects") { c in
      guard let m = c.addEffect(t.effect(), at: at, length: t.length ?? TimelineCut.effectLength) else { full = true; return nil }
      c.coverEverything(effect: m)
      let e = c.creatorEffects[m]
      return (Self.lookTrialStretch(e.from...e.to, at: at, length: c.videoLength), e.id)
    }
    if full { show(CreatorEffects.limitMessage, for: 3) }
  }

  /// A filter tile, where its add puts it: on the selected clip or overlay; else into the selected filter block; else a
  /// new filter block over the clip under the playhead.
  func tryFilter(_ name: String, builtIn: Bool) {
    guard !cut.pieces.isEmpty else { return }
    let at = time
    let marked = Self.marksOurs(name, builtIn)
    tryLook("filter:\(builtIn ? 1 : 0):\(name)", tab: "Filters") { c in
      if let j = selectedClipOverlay, c.clipOverlays.indices.contains(j) {
        c.setClipOverlayFilter(j, name, amount: Filters.standardAmount, builtIn: marked)
        let o = c.clipOverlays[j]
        return (Self.lookTrialStretch(o.from...o.to, at: at, length: c.videoLength), nil)
      }
      if let i = selected, c.pieces.indices.contains(i) {
        c.setFilter(i, name, amount: Filters.standardAmount, builtIn: marked)
        let s = c.starts[i]
        return (Self.lookTrialStretch(s...(s + c.pieces[i].length), at: at, length: c.videoLength), nil)
      }
      let j: Int
      if let k = selectedFilterIndex, c.filterBlocks.indices.contains(k), !c.filterBlocks[k].isAdjust {
        j = k
      } else {
        guard let m = c.addFilterBlock(kind: "filter", name: name, grade: .init(), at: at) else { return nil }
        j = m
      }
      var g = c.filterBlocks[j].grade
      g.filter = name
      g.filterBuiltin = builtIn
      g.filterAmount = g.filterAmount ?? 1
      c.setFilterBlockGrade(j, g)
      c.renameFilterBlock(j, name)
      let b = c.filterBlocks[j]
      return (Self.lookTrialStretch(b.from...b.to, at: at, length: c.videoLength), nil)
    }
  }

  /// An adjustment tile (a preset of the Adjustment tab): a new adjustment layer over the clip under the playhead, set up
  /// by `configure`, as its add makes.
  func tryAdjustment(_ id: String, _ configure: (inout EditDocument.Grade) -> Void) {
    guard !cut.pieces.isEmpty else { return }
    let at = time
    tryLook("adjust:\(id)", tab: "Adjustment") { c in
      guard let m = c.addFilterBlock(kind: "adjust", name: c.nextAdjustName, grade: .init(), at: at) else { return nil }
      var g = c.filterBlocks[m].grade
      configure(&g)
      c.setFilterBlockGrade(m, g)
      let b = c.filterBlocks[m]
      return (Self.lookTrialStretch(b.from...b.to, at: at, length: c.videoLength), nil)
    }
  }

  /// A transition tile on cut `i` (the clip it leads into), at its standard length: played from a little before the cut
  /// to a little after.
  func tryTransition(_ kind: String, at i: Int) {
    tryLook("transition:\(kind)", tab: "Transitions") { c in
      guard i >= 1, i < c.pieces.count else { return nil }
      c.setTransition(i, .init(kind: kind, dur: min(TimelineCut.defaultLength(kind), c.transitionCap(i))))
      guard c.pieces[i].transition != nil else { return nil }
      let at = c.starts[i], dur = c.transitionLength(i) ?? 0
      return (max(0, at - 1 - dur / 2)...min(c.videoLength, at + dur / 2 + 1), nil)
    }
  }

  /// Whether `id` is the tile being tried (its tile shows it).
  func isTrying(_ id: String) -> Bool { lookTrial?.id == id }
}

/// Ends a look's trial when a click lands anywhere outside the view it's the background of (the desktop
/// browser) and outside the player: on the timeline, the inspector or the top bar, whatever it does next is done to
/// the edit, not to the look being tried. Watches the window without taking part, as
/// EditPilotComposer's outside click does: the click goes on to whatever it landed on.
struct LookTrialClickWatch: UIViewRepresentable {
  let model: TimelineEditorModel
  /// The views a click on doesn't end the trial (the player's).
  @MainActor static let keep = NSHashTable<UIView>.weakObjects()

  func makeUIView(context: Context) -> WatchView {
    let v = WatchView()
    v.model = model
    v.isUserInteractionEnabled = false
    return v
  }
  func updateUIView(_ v: WatchView, context: Context) { v.model = model }

  final class WatchView: UIView {
    weak var model: TimelineEditorModel?
    private var watch: Watch?

    override func didMoveToWindow() {
      super.didMoveToWindow()
      if let watch, watch.view !== window {
        watch.view?.removeGestureRecognizer(watch)
        self.watch = nil
      }
      guard let window, watch == nil else { return }
      let w = Watch(box: self)
      window.addGestureRecognizer(w)
      watch = w
    }
  }

  final class Watch: UIGestureRecognizer, UIGestureRecognizerDelegate {
    weak var box: WatchView?

    init(box: WatchView) {
      self.box = box
      super.init(target: nil, action: nil)
      cancelsTouchesInView = false
      delaysTouchesBegan = false
      delaysTouchesEnded = false
      delegate = self
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
      defer { state = .failed }
      guard let box, let model = box.model, model.lookTrial != nil, let touch = touches.first else { return }
      if box.bounds.contains(touch.location(in: box)) { return }
      if LookTrialClickWatch.keep.allObjects.contains(where: { $0.window != nil && $0.bounds.contains(touch.location(in: $0)) }) { return }
      model.endLookTrial()
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
  }
}

/// Marks the view it's the background of (the desktop player) as a place where a click doesn't end a look being tried
/// (LookTrialClickWatch).
struct LookTrialKeepZone: UIViewRepresentable {
  func makeUIView(context: Context) -> KeepView {
    let v = KeepView()
    v.isUserInteractionEnabled = false
    return v
  }
  func updateUIView(_ v: KeepView, context: Context) {}

  final class KeepView: UIView {
    override func didMoveToWindow() {
      super.didMoveToWindow()
      if window != nil { LookTrialClickWatch.keep.add(self) } else { LookTrialClickWatch.keep.remove(self) }
    }
  }
}

extension TimelineCut.CompoundMembers {
  /// These, with a look trial's new texts and stickers too (kept off the timeline while they're tried).
  func hiding(_ h: LookTrialHidden) -> Self {
    var m = self
    m.texts.formUnion(h.texts)
    m.stickers.formUnion(h.stickers)
    return m
  }
}
