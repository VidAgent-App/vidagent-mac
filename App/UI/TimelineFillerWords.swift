// Remove filler words, opened from Edit captions' bottom bar: a page of its own whose header has Cancel (Undo after a
// deletion), its title and Done; every caption's words as chips by its time; Auto identify picks the filler words; a tap
// picks or drops any word, picked ones struck through in the accent colour. An "Also cut video footage" toggle says
// whether deleting the words also cuts the footage under them.
import SwiftUI
import VideoAgentCore

struct FillerWordsPage: View {
  let model: TimelineEditorModel
  let close: () -> Void
  @State private var picked: Set<String> = []
  /// What Auto identify picked last (nil: not run, or the picks changed since): the line then says how many it found.
  @State private var identified: Set<String>?
  @State private var asking = false
  /// Inline toggle controlling whether deleting filler words also ripple-cuts the underlying video footage.
  @State private var cutVideo = true
  /// Number of delete operations executed in this sheet (turns Cancel into a working Undo button).
  @State private var deletedSteps = 0

  var body: some View {
    let lines = model.captionLines
    sheetBody(lines)
  }

  private func sheetBody(_ lines: [TimelineCaption]) -> some View {
    VStack(spacing: 0) {
      HStack(spacing: 8) {
        if deletedSteps > 0, model.canUndoState {
          Button {
            model.undoLast()
            deletedSteps = max(0, deletedSteps - 1)
          } label: {
            Label("Undo", systemImage: "arrow.uturn.backward")
              .font(.subheadline.weight(.medium))
              .foregroundStyle(VA.text)
          }
          .buttonStyle(.plain)
          .frame(minHeight: 40)
          .accessibilityIdentifier("timeline.fillersUndo")
        } else {
          Button("Cancel", action: close)
            .font(.subheadline)
            .foregroundStyle(VA.dim)
            .frame(minHeight: 40)
            .accessibilityIdentifier("timeline.fillersCancel")
        }
        Spacer(minLength: 4)
        VStack(spacing: 2) {
          Text("Remove filler words").font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
          Text("On device")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(EditorPalette.sageEdge)
        }
        Spacer(minLength: 4)
        Button("Done", action: close)
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(VA.gold)
          .frame(minHeight: 40)
          .accessibilityIdentifier("timeline.fillersDone")
      }
      .padding(.horizontal, 14).frame(height: 50)
      Rectangle().fill(VA.line).frame(height: 1)

      Text(status).font(.caption).foregroundStyle(VA.dim).frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.vertical, 7)
        .accessibilityIdentifier("timeline.fillersStatus")

      ScrollView {
        LazyVStack(alignment: .leading, spacing: 14) {
          ForEach(Array(lines.enumerated()), id: \.element.key) { i, line in
            HStack(alignment: .firstTextBaseline, spacing: 10) {
              Text(TimelineEditor.clock(line.start)).font(.caption.monospacedDigit()).foregroundStyle(VA.dim)
              WrapLayout(spacing: 6) {
                ForEach(Array(zip(line.wordIDs, line.words.enumerated())).map { (j: $0.1.offset, w: $0.1.element, key: $0.0) }, id: \.key) { e in
                  chip(e.w, id: "timeline.fillerWord.\(i).\(e.j)")
                }
              }
            }
          }
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
      }

      Rectangle().fill(VA.line).frame(height: 1)
      VStack(spacing: 10) {
        Toggle(isOn: $cutVideo) {
          HStack(spacing: 8) {
            Image(systemName: cutVideo ? "scissors" : "captions.bubble")
              .font(.caption.weight(.semibold))
              .foregroundStyle(VA.gold)
            Text("Also cut video footage")
              .font(.footnote.weight(.medium))
              .foregroundStyle(VA.text)
          }
        }
        .tint(VA.gold)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(EditorPalette.starterSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityIdentifier("timeline.fillersCutVideo")

        HStack(spacing: 10) {
          Button { identify() } label: {
            Label("Auto identify", systemImage: "sparkle.magnifyingglass")
              .font(.footnote.weight(.semibold))
              .foregroundStyle(VA.text)
              .padding(.horizontal, 12).frame(height: 44)
              .background(EditorPalette.starterSurface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("timeline.fillersAutoIdentify")

          Button {
            guard !picked.isEmpty else { return }
            if cutVideo {
              model.removeCaptionWords(picked)
            } else {
              model.removeCaptionWordsFromCaptionsOnly(picked)
            }
            picked = []; identified = nil
            deletedSteps += 1
          } label: {
            Text(deleteLabel)
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(.black)
              .frame(maxWidth: .infinity).frame(height: 44)
              .background(VA.gold, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
          }
          .buttonStyle(.plain)
          .disabled(picked.isEmpty).opacity(picked.isEmpty ? 0.4 : 1)
          .accessibilityIdentifier("timeline.fillersDelete")
        }
      }
      .padding(.horizontal, 14).padding(.vertical, 10)
    }
    .background(EditorPalette.sheetSurface)
    .clipShape(EditorPalette.sheetShape)
    .onAppear { if AutoCaptionsOptions.fillers { identify() } }
  }

  private var deleteLabel: String {
    guard !picked.isEmpty else { return "Select words" }
    let w = "\(picked.count) word\(picked.count == 1 ? "" : "s")"
    return cutVideo ? "Cut \(w)" : "Remove \(w)"
  }

  private func legacyBody(_ lines: [TimelineCaption]) -> some View {
    VStack(spacing: 0) {
      ZStack {
        Text("Remove filler words").font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
        HStack {
          Button("Cancel", action: close).foregroundStyle(VA.text).accessibilityIdentifier("timeline.fillersCancel")
          Spacer()
          Button("Done", action: close).foregroundStyle(VA.text).accessibilityIdentifier("timeline.fillersDone")
        }
      }
      .padding(.horizontal, 12).frame(height: 44)
      Rectangle().fill(VA.line).frame(height: 1)
      Text(status).font(.caption).foregroundStyle(VA.dim).frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.vertical, 6)
        .accessibilityIdentifier("timeline.fillersStatus")
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 14) {
          ForEach(Array(lines.enumerated()), id: \.element.key) { i, line in
            HStack(alignment: .firstTextBaseline, spacing: 10) {
              Text(TimelineEditor.clock(line.start)).font(.caption.monospacedDigit()).foregroundStyle(VA.dim)
              WrapLayout(spacing: 6) {
                ForEach(Array(zip(line.wordIDs, line.words.enumerated())).map { (j: $0.1.offset, w: $0.1.element, key: $0.0) }, id: \.key) { e in
                  chip(e.w, id: "timeline.fillerWord.\(i).\(e.j)")
                }
              }
            }
          }
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
      }
      Rectangle().fill(VA.line).frame(height: 1)
      HStack(spacing: 0) {
        bottom("Auto identify", "sparkle.magnifyingglass", id: "timeline.fillersAutoIdentify") { identify() }
        bottom("Delete", "trash", id: "timeline.fillersDelete") { asking = true }
          .disabled(picked.isEmpty).opacity(picked.isEmpty ? 0.4 : 1)
      }
      .padding(.horizontal, 10)
    }
    .background(VA.card)
    .onAppear { if AutoCaptionsOptions.fillers { identify() } }
    .alert("Delete both filler words and corresponding clips?", isPresented: $asking) {
      Button("Delete", role: .destructive) { model.removeCaptionWords(picked); picked = []; identified = nil }
      Button("Cancel", role: .cancel) {}
    }
  }

  /// "2 filler words identified. You can also select manually." after Auto identify, else how many are picked.
  private var status: String {
    if let identified, identified == picked {
      return "\(identified.count) filler word\(identified.count == 1 ? "" : "s") identified. You can also select manually."
    }
    return "\(picked.count) selected"
  }

  private func identify() {
    let found = Set(TimelineCut.fillerKeys(in: model.captionLines))
    picked.formUnion(found)
    identified = picked == found ? found : nil
  }

  private func chip(_ w: TimelineCaption.Word, id: String) -> some View {
    let on = w.key.map(picked.contains) ?? false
    return Button {
      guard let k = w.key else { return }
      picked.formSymmetricDifference([k])
      identified = nil
    } label: {
      Text(w.text).font(.subheadline).strikethrough(on).foregroundStyle(on ? VA.accent : VA.text.opacity(w.key == nil ? 0.4 : 0.85))
        .padding(.horizontal, 6).padding(.vertical, 3)
        .background(on ? VA.gold.opacity(0.18) : VA.ink.opacity(0.07), in: RoundedRectangle(cornerRadius: 4))
    }
    .buttonStyle(.plain)
    .disabled(w.key == nil)
    .accessibilityLabel(w.text)
    .accessibilityAddTraits(on ? .isSelected : [])
    .accessibilityIdentifier(id)
  }

  private func bottom(_ title: String, _ icon: String, id: String, _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
      VStack(spacing: 4) {
        Image(systemName: icon).font(.system(size: 17))
        Text(title).font(.caption2).lineLimit(1)
      }
      .foregroundStyle(VA.text).frame(maxWidth: .infinity).frame(height: 52)
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier(id)
  }
}
