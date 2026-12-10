import SwiftUI

// The parts of the editor's screen that follow the playhead. Each reads the playhead (`model.time`) itself, so a move of
// it (a scroll, a scrub, a frame played) works out only these small views, not the whole editor with its preview, its
// Inspector and the timeline.

/// Captions over the preview, checking `model.cut.captionEdits.layer` inside a leaf view so `TimelineEditor.body`
/// doesn't subscribe to `model.cut` on every drag or trim step.
struct PreviewCaptionsOverlay: View {
  let model: TimelineEditorModel
  var body: some View {
    if model.drawnRuns != nil && model.cut.captionEdits.layer != nil {
      if model.hasPreviewNonCaptionGraphics {
        CaptionsLayer(model: model, scope: .graphicsOnly).allowsHitTesting(false)
      }
    } else {
      CaptionsLayer(model: model).allowsHitTesting(false)
    }
  }
}

/// The photo under the playhead, drawn as the render draws it with what's round it (TimelinePreview.drawnPhoto); it
/// pushes in here. It changes as the playhead crosses into and out of a photo, and on every tick of one moving.
struct PreviewPhoto: View {
  let model: TimelineEditorModel
  var body: some View {
    if let photo = model.photoNow {
      Image(uiImage: photo)
        .allowedDynamicRange(model.previewUsesHDR ? .high : .standard)
        .resizable()
        .scaledToFit()
        .scaleEffect(model.photoScale)
    }
  }
}

enum CaptionLayerScope: Hashable { case all, captionsOnly, graphicsOnly }

/// The captions and graphics drawn over the preview at the playhead (TimelineCaptions).
struct CaptionsLayer: View {
  let model: TimelineEditorModel
  var scope: CaptionLayerScope = .all
  var body: some View {
    let c = model.cut.captionEdits
    TimelineCaptions(model: model, time: model.time, revision: model.captionRevision, scope: scope,
                     selected: scope == .graphicsOnly ? nil : model.selectedCaption,
                     motions: c.motionState, translation: c.translation, highlights: c.highlights)
  }
}

/// Past the last clip, while an overlay runs on: the edit's background, whatever frame the player holds there.
struct PastMainTrackGround: View {
  let model: TimelineEditorModel
  var body: some View {
    if model.pastMainTrack { model.ground.allowsHitTesting(false) }
  }
}

/// A crop of another shape than the video's sits in it with bars (Framing): the player can't clip its layer, so they're
/// drawn over it, for the piece under the playhead.
struct CropBars: View {
  let model: TimelineEditorModel
  var body: some View {
    if let r = model.shownNow, r != TimelineEditor.whole {
      GeometryReader { g in
        Path { p in p.addRect(CGRect(origin: .zero, size: g.size)); p.addRect(TimelineEditor.scaled(r, g.size)) }
          .fill(model.ground, style: FillStyle(eoFill: true))
      }
      .allowsHitTesting(false)
    }
  }
}

/// Isolated observable box for the preview row's measured size so `TimelineEditor.body` never invalidates on window or
/// pane resize; only `MacMainClipCanvasHandles` reads `.size`, while it shows.
@MainActor @Observable
final class PreviewRowBox {
  /// The preview row's coordinate space, which the selected clip's handles are cut off against.
  nonisolated static let rowSpace = "previewRow"
  var size: CGSize = .zero
}

/// The selected clip's preview accessibility hit region (`timeline.clipPlace`), matching `ClipPlacePreviewFingers`:
/// active while the playhead is on the selected clip and the open panel allows its keyframe diamond (`panelAllows`), or
/// on Aspect ratio's row for the clip under the playhead. Not while the colour picker is `sampling`.
struct ClipPlaceLayer: View {
  let model: TimelineEditorModel
  let panelAllows: Bool
  let sampling: Bool
  static func isActive(model: TimelineEditorModel, panelAllows: Bool, sampling: Bool) -> Bool {
    !sampling && ((panelAllows && model.selected != nil && model.keyframeButtonShows) || model.ratio != nil)
  }
  var body: some View {
    if Self.isActive(model: model, panelAllows: panelAllows, sampling: sampling) {
      Color.clear.allowsHitTesting(false)
        .accessibilityElement()
        .accessibilityLabel("Selected clip on the preview")
        .accessibilityHint("Drag to move it, pinch to resize it, turn with two fingers")
        .accessibilityIdentifier("timeline.clipPlace")
    }
  }
}

/// The add-keyframe diamond beside Undo, and Graphs' button left of it, lit once there are two keyframes, so a stretch
/// between them. They show while the playhead is on the selected item and the open panel allows it (`panelAllows`); the
/// diamond turns to a minus on a keyframe.
struct KeyframeButtons: View {
  let model: TimelineEditorModel
  let panelAllows: Bool
  var buttonSize: CGFloat = 40

  var body: some View {
    let shows = panelAllows && model.keyframeButtonShows
    if shows && model.graphButtonShows || model.graphs != nil {
      Button { model.openGraphs() } label: { GraphButtonIcon(lit: model.graphButtonLit, size: buttonSize) }
        .disabled(!model.graphButtonLit)
        .accessibilityLabel("Graphs")
        .accessibilityIdentifier("timeline.graphs")
    }
    if shows || model.graphs != nil {
      Button { model.toggleKeyframe() } label: { KeyframeButtonIcon(minus: model.onKeyframe, size: buttonSize) }
        .accessibilityLabel(model.onKeyframe ? "Delete keyframe" : "Add keyframe")
        .accessibilityIdentifier("timeline.keyframe")
    }
  }
}
