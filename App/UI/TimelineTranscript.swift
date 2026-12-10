// Transcript: at the end of a clip's tools, a screen in the timeline's place with the video's words as paragraphs (a
// pause of half a second or more on a line of its own, "[...0.7s]"), the word being said picked out as it plays, and a
// row of Edit · Identify filler · Captions. Opened the first time, it offers Remove filler words straight away: the
// filler words and pauses struck through in grey boxes, a click striking or keeping any word, and cutting their footage
// out of the video and closing the gaps in one undo step ("Deleted"; Undo says "Undo: Remove"). Read & Cut,
// Fillers, and adjustable Cut Silences live inside one single-header 24pt sheet with spoken-word search, a silence
// preview, pause and word labels, and top padding for Edit's handles. All on the device, from the clips' own words.
import SwiftUI
import VideoAgentCore

struct TranscriptPanel: View {
  let model: TimelineEditorModel
  let close: () -> Void
  /// Captions in the row: Auto captions, or Edit captions once the video has some (the editor's own).
  let captions: () -> Void
  /// Whether this is the first time it's opened in this editor (it offers Remove filler words then).
  let first: Bool
  /// Open directly onto the Silences tab (e.g. from Audio clean › Cut silences).
  var startOnSilences: Bool = false
  /// Open directly onto the Fillers tab (e.g. from Quick Finder › Remove Filler Words or Auto Captions).
  var startOnFillers: Bool = false

  enum Sheet: Equatable { case fillers(skip: Bool), edit, silences }
  @State private var sheet: Sheet?
  /// The picked items, by id (Remove filler words).
  @State private var picked: Set<String> = []
  /// Edit's selection: its first and last items, by id (so it stays on its words when an undo or a cut moves them).
  @State private var selFrom: String?
  @State private var selTo: String?
  /// Toast message shown briefly when Fillers opens with detected items.
  @State private var foundMessage: String?
  /// Word search query & active match index in Read & Cut.
  @State private var searchQuery = ""
  @State private var matchCursor = 0
  /// Adjustable Cut Silences controls.
  @State private var minSilence = 0.5
  @State private var keepBreath = 0.15
  @State private var silenceCutsDone = 0

  var body: some View {
    let items = model.transcript
    sheetBody(items)
  }

  // MARK: - Unified 3-tab Editor Sheet

  private func sheetBody(_ items: [TranscriptItem]) -> some View {
    let fillerItems = items.filter(\.filler)
    let matches = searchMatches(in: items)
    let activeMatch: TranscriptItem? = matches.isEmpty ? nil : matches[matchCursor % matches.count]
    return VStack(spacing: 0) {
      if sheet == .edit {
        sheetHeader(items)
      }
      if sheet != .edit {
        modeTabs(items, fillerCount: fillerItems.count)
          .padding(.top, 8)
      }
      TranscriptProgress(model: model).frame(height: 2)
      if model.captionsAudioEditedSinceSync {
        HStack(spacing: 8) {
          Image(systemName: "waveform.badge.exclamationmark")
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(VA.gold)
          Text("Audio edited — Re-sync Captions")
            .font(.caption.weight(.medium))
            .foregroundStyle(VA.text)
            .lineLimit(1)
          Spacer(minLength: 4)
          Button("Re-sync") {
            Task { _ = await model.resyncCaptions() }
          }
          .font(.caption.weight(.semibold))
          .foregroundStyle(.black)
          .padding(.horizontal, 9).padding(.vertical, 4)
          .background(VA.gold, in: Capsule())
          .buttonStyle(.plain)
          Button {
            model.dismissCaptionResyncBanner()
          } label: {
            Image(systemName: "xmark")
              .font(.system(size: 10, weight: .semibold))
              .foregroundStyle(VA.dim)
              .frame(width: 20, height: 20)
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Dismiss re-sync notice")
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(VA.gold.opacity(0.12))
        .overlay(alignment: .bottom) { Rectangle().fill(VA.line).frame(height: 1) }
      }
      Group {
        switch sheet {
        case nil:
          readTab(items, matches: matches, activeMatch: activeMatch)
        case .fillers:
          fillersTab(items)
        case .silences:
          silencesTab(items)
        case .edit:
          editTab(items)
        }
      }
      .frame(maxHeight: .infinity)
    }
    .background(MacTheme.panelBg)
    .clipShape(UnevenRoundedRectangle())
    .overlay(alignment: .top) {
      if let foundMessage {
        Text(foundMessage).font(.footnote.weight(.medium)).foregroundStyle(.white)
          .padding(.horizontal, 12).padding(.vertical, 7)
          .background(.black.opacity(0.84), in: Capsule())
          .offset(y: 6)
          .accessibilityIdentifier("timeline.transcriptFound")
          .allowsHitTesting(false)
      }
    }
    .overlay(alignment: .topTrailing) {
      if Self.uiTesting {
        Text("\(model.transcriptDerivations)").font(.system(size: 1)).opacity(0.02).frame(width: 2, height: 2)
          .accessibilityIdentifier("timeline.transcriptDerivations")
      }
    }
    .onAppear {
      model.pause()
      if startOnSilences {
        sheet = .silences
      } else if startOnFillers {
        openFillers(items, skip: false)
      } else if first, items.contains(where: \.filler) {
        openFillers(items, skip: true)
      }
    }
  }

  private func sheetHeader(_ items: [TranscriptItem]) -> some View {
    let editRange = sheet == .edit ? selection(items) : nil
    return HStack(spacing: 8) {
      if sheet == .edit {
        Text("Edit").font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
        if let r = editRange {
          let chosen = Array(items[r])
          Text(Self.selectionSummary(chosen))
            .font(.caption2.weight(.semibold))
            .foregroundStyle(VA.gold)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(VA.gold.opacity(0.15), in: Capsule())
        }
      } else {
        Text("Transcript").font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
        Text("On device")
          .font(.caption2.weight(.semibold))
          .foregroundStyle(EditorPalette.sageEdge)
          .padding(.horizontal, 8).padding(.vertical, 3)
          .background(EditorPalette.sageFill, in: Capsule())
      }
      Spacer(minLength: 4)
      if sheet == .fillers(skip: true) {
        Button("Skip") { dismiss() }
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(VA.text)
          .frame(minWidth: 44, minHeight: 40)
          .accessibilityIdentifier("timeline.transcriptSkip")
      } else if sheet == .edit || sheet == .fillers(skip: false) {
        Button(action: dismiss) {
          Image(systemName: "xmark")
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(VA.text)
            .frame(width: 40, height: 40)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close")
        .accessibilityIdentifier("timeline.transcriptSheetClose")
      } else {
        Button(action: close) {
          Image(systemName: "chevron.down")
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(VA.text)
            .frame(width: 40, height: 40)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close transcript")
        .accessibilityIdentifier("timeline.transcriptClose")
      }
    }
    .padding(.leading, 16).padding(.trailing, 8)
    .frame(height: 46)
  }

  private func modeTabs(_ items: [TranscriptItem], fillerCount: Int) -> some View {
    let pauseCount = items.filter { $0.isPause && $0.filler }.count
    return HStack(spacing: 6) {
      modePill("Read & Cut", active: sheet == nil, badge: nil, id: "timeline.transcriptTabRead") {
        dismiss()
      }
      modePill("Fillers", active: isFillersSheet, badge: fillerCount > 0 ? fillerCount : nil, id: "timeline.transcriptTabFillers") {
        if !isFillersSheet { openFillers(items, skip: false) }
      }
      modePill("Silences", active: sheet == .silences, badge: pauseCount > 0 ? pauseCount : nil, id: "timeline.transcriptTabSilences") {
        model.pause()
        withAnimation(.easeOut(duration: 0.18)) { sheet = .silences }
      }
    }
    .padding(.horizontal, 14).padding(.bottom, 10)
  }

  private var isFillersSheet: Bool {
    if case .fillers = sheet { return true }
    return false
  }

  private func modePill(_ title: String, active: Bool, badge: Int?, id: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(spacing: 5) {
        Text(title).font(.caption.weight(.semibold)).lineLimit(1)
        if let badge {
          Text("\(badge)")
            .font(.caption2.monospacedDigit().weight(.bold))
            .foregroundStyle(active ? .black : VA.dim)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(active ? VA.gold.opacity(0.35) : VA.ink.opacity(0.12), in: Capsule())
        }
      }
      .foregroundStyle(active ? .black : VA.text.opacity(0.85))
      .frame(maxWidth: .infinity)
      .frame(height: 32)
      .background(active ? VA.gold : EditorPalette.starterSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier(id)
  }

  private func readTab(_ items: [TranscriptItem], matches: [TranscriptItem], activeMatch: TranscriptItem?) -> some View {
    VStack(spacing: 0) {
      if !items.isEmpty {
        HStack(spacing: 8) {
          Image(systemName: "magnifyingglass").font(.caption).foregroundStyle(VA.dim)
          TextField("Search spoken words…", text: $searchQuery)
            .font(.subheadline)
            .foregroundStyle(VA.text)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .onChange(of: searchQuery) {
              matchCursor = 0
              if let first = searchMatches(in: items).first { model.scrub(to: first.start) }
            }
            .accessibilityIdentifier("timeline.transcriptSearch")
          if !searchQuery.isEmpty {
            if !matches.isEmpty {
              Text("\((matchCursor % matches.count) + 1)/\(matches.count)")
                .font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(VA.gold)
              Button {
                matchCursor = (matchCursor - 1 + matches.count) % matches.count
                model.scrub(to: matches[matchCursor].start)
              } label: {
                Image(systemName: "chevron.up").font(.caption2.weight(.bold)).foregroundStyle(VA.text).frame(width: 26, height: 26)
              }
              .buttonStyle(.plain)
              Button {
                matchCursor = (matchCursor + 1) % matches.count
                model.scrub(to: matches[matchCursor].start)
              } label: {
                Image(systemName: "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(VA.text).frame(width: 26, height: 26)
              }
              .buttonStyle(.plain)
            } else {
              Text("0").font(.caption2.monospacedDigit()).foregroundStyle(VA.dim)
            }
            Button { searchQuery = ""; matchCursor = 0 } label: {
              Image(systemName: "xmark.circle.fill").font(.caption).foregroundStyle(VA.dim)
            }
            .buttonStyle(.plain)
          }
        }
        .padding(.horizontal, 10).frame(height: 36)
        .background(EditorPalette.starterSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 4)
      }
      TranscriptText(model: model, items: items, style: .read, picked: $picked,
                     highlighted: Set(matches.map(\.id)), focusedID: activeMatch?.id)
      Rectangle().fill(VA.line).frame(height: 1)
      HStack(spacing: 0) {
        bottom("Edit", "pencil", id: "timeline.transcriptEdit") { openEdit(items) }
        bottom("Identify filler", "text.badge.xmark", id: "timeline.transcriptIdentify") { openFillers(items, skip: false) }
        bottom("Captions", "captions.bubble", id: "timeline.transcriptCaptions") { captions() }
      }
      .padding(.horizontal, 10)
    }
  }

  private func fillersTab(_ items: [TranscriptItem]) -> some View {
    let chosen = items.filter { picked.contains($0.id) }
    let fillerWords = items.filter { $0.filler && !$0.isPause }
    let fillerPauses = items.filter { $0.filler && $0.isPause }
    return VStack(spacing: 0) {
      if !items.isEmpty {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 6) {
            filterChip("All (\(fillerWords.count + fillerPauses.count))", active: !picked.isEmpty && picked == Set(items.filter(\.filler).map(\.id))) {
              picked = Set(items.filter(\.filler).map(\.id))
            }
            if !fillerWords.isEmpty {
              filterChip("Words (\(fillerWords.count))", active: picked == Set(fillerWords.map(\.id))) {
                picked = Set(fillerWords.map(\.id))
              }
            }
            if !fillerPauses.isEmpty {
              filterChip("Pauses (\(fillerPauses.count))", active: picked == Set(fillerPauses.map(\.id))) {
                picked = Set(fillerPauses.map(\.id))
              }
            }
            if !picked.isEmpty {
              filterChip("Clear", active: false) { picked = [] }
            }
          }
          .padding(.horizontal, 14).padding(.vertical, 8)
        }
      }
      words(items, picking: true)
      Button {
        let spans = chosen.map(\.span)
        model.removeWords(spans)
        dismiss()
      } label: {
        Text(Self.deleteLabel(for: chosen))
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(.black)
          .frame(maxWidth: .infinity).frame(height: 46)
          .background(VA.gold, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
      }
      .buttonStyle(.plain)
      .disabled(chosen.isEmpty).opacity(chosen.isEmpty ? 0.4 : 1)
      .padding(.horizontal, 14).padding(.vertical, 10)
      .accessibilityIdentifier("timeline.transcriptDelete")
    }
  }

  private func filterChip(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(title)
        .font(.caption2.weight(.semibold))
        .foregroundStyle(active ? .black : VA.text.opacity(0.85))
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(active ? VA.gold : EditorPalette.starterSurface, in: Capsule())
    }
    .buttonStyle(.plain)
  }

  private func editTab(_ items: [TranscriptItem]) -> some View {
    let range = selection(items)
    let chosen = range.map { Array(items[$0]) } ?? []
    return VStack(spacing: 0) {
      TranscriptSelection(model: model, items: items, range: range) { lo, hi, seek in
        selFrom = items[lo].id; selTo = items[hi].id
        if seek { model.scrub(to: items[lo].start) }
      }
      Rectangle().fill(VA.line).frame(height: 1)
      HStack(spacing: 10) {
        if model.canUndoState {
          Button { model.undoLast() } label: {
            Image(systemName: "arrow.uturn.backward")
              .font(.system(size: 16, weight: .semibold))
              .foregroundStyle(VA.text)
              .frame(width: 46, height: 44)
              .background(EditorPalette.starterSurface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Undo")
        }
        Button { remove(items, range) } label: {
          HStack(spacing: 6) {
            Image(systemName: "trash").font(.system(size: 15, weight: .semibold))
            Text(chosen.isEmpty ? "Remove" : Self.removeLabel(for: chosen))
              .font(.subheadline.weight(.semibold))
          }
          .foregroundStyle(.black)
          .frame(maxWidth: .infinity).frame(height: 44)
          .background(VA.gold, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(range == nil).opacity(range == nil ? 0.4 : 1)
        .accessibilityIdentifier("timeline.transcriptRemove")
      }
      .padding(.horizontal, 14).padding(.vertical, 10)
    }
  }

  private func silencesTab(_ items: [TranscriptItem]) -> some View {
    let candidates = model.silenceCandidates(minDuration: minSilence, breath: keepBreath)
    let total = max(0.01, model.cut.duration)
    let saved = candidates.reduce(0.0) { $0 + $1.saved }
    let trimmed = max(0, total - saved)
    return VStack(spacing: 0) {
      ScrollView(.vertical, showsIndicators: false) {
        VStack(alignment: .leading, spacing: 14) {
          if items.isEmpty && model.transcriptReading {
            HStack(spacing: 10) {
              ProgressView()
              Text("Reading speech to find silences…").font(.subheadline).foregroundStyle(VA.dim)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 24)
            .task { await model.readTranscriptsFirst() }
          } else {
            // Visual silence preview strip across timeline duration
            VStack(alignment: .leading, spacing: 6) {
              HStack {
                Text("Detected silences").font(.caption.weight(.semibold)).foregroundStyle(VA.dim)
                Spacer()
                Text("\(TimelineEditor.clock(total)) → \(TimelineEditor.clock(trimmed))")
                  .font(.caption.monospacedDigit().weight(.semibold))
                  .foregroundStyle(saved > 0.05 ? VA.gold : VA.dim)
              }
              GeometryReader { g in
                let w = max(1, g.size.width)
                ZStack(alignment: .leading) {
                  RoundedRectangle(cornerRadius: 6, style: .continuous).fill(EditorPalette.starterSurface)
                  // Speech rhythm ticks
                  HStack(spacing: 2) {
                    ForEach(0..<36, id: \.self) { idx in
                      let frac = Double(idx) / 36.0
                      let h: CGFloat = 10 + CGFloat((idx * 17 + 7) % 18)
                      let inSilence = candidates.contains { frac * total >= $0.start && frac * total <= $0.end }
                      Capsule()
                        .fill(inSilence ? Color.red.opacity(0.25) : VA.gold.opacity(0.45))
                        .frame(maxWidth: .infinity).frame(height: inSilence ? 5 : h)
                    }
                  }
                  .padding(.horizontal, 6)
                  // Highlighted crimson silence spans
                  ForEach(candidates) { c in
                    let x = CGFloat(min(1, max(0, c.start / total))) * w
                    let spanW = max(3, CGFloat(min(1, max(0, (c.end - c.start) / total))) * w)
                    RoundedRectangle(cornerRadius: 3)
                      .fill(Color.red.opacity(0.65))
                      .frame(width: min(spanW, max(0, w - x)), height: 34)
                      .offset(x: x)
                  }
                }
              }
              .frame(height: 36)
              .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .padding(12)
            .background(VA.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            // Minimum silence slider (0.3s – 2.0s)
            VStack(spacing: 4) {
              HStack {
                Text("Minimum silence").font(.subheadline.weight(.medium)).foregroundStyle(VA.text)
                Spacer()
                Text(String(format: "%.1fs", minSilence))
                  .font(.subheadline.monospacedDigit().weight(.semibold))
                  .foregroundStyle(VA.gold)
              }
              Slider(value: $minSilence, in: 0.3...2.0, step: 0.1)
                .tint(VA.gold)
                .accessibilityIdentifier("timeline.silencesMinSlider")
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(EditorPalette.starterSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            // Keep natural breath buffer (0.0s – 0.3s)
            VStack(spacing: 4) {
              HStack {
                Text("Keep natural breath").font(.subheadline.weight(.medium)).foregroundStyle(VA.text)
                Spacer()
                Text(String(format: "%.2fs", keepBreath))
                  .font(.subheadline.monospacedDigit().weight(.semibold))
                  .foregroundStyle(VA.gold)
              }
              Slider(value: $keepBreath, in: 0.0...0.3, step: 0.05)
                .tint(VA.gold)
                .accessibilityIdentifier("timeline.silencesBreathSlider")
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(EditorPalette.starterSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            HStack(spacing: 6) {
              Image(systemName: "captions.bubble").font(.caption).foregroundStyle(EditorPalette.sageEdge)
              Text("Captions tighten automatically · 1-step Undo")
                .font(.caption).foregroundStyle(VA.dim)
            }
            .padding(.horizontal, 4)
          }
        }
        .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 10)
      }
      Rectangle().fill(VA.line).frame(height: 1)
      HStack(spacing: 10) {
        if silenceCutsDone > 0, model.canUndoState {
          Button {
            model.undoLast()
            silenceCutsDone = max(0, silenceCutsDone - 1)
          } label: {
            Label("Undo", systemImage: "arrow.uturn.backward")
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(VA.text)
              .padding(.horizontal, 14).frame(height: 46)
              .background(EditorPalette.starterSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("timeline.silencesUndo")
        }
        Button {
          guard !candidates.isEmpty else { return }
          model.removeWords(candidates.map(\.span))
          silenceCutsDone += 1
        } label: {
          Text(candidates.isEmpty
               ? "No silences ≥ \(String(format: "%.1f", minSilence))s"
               : "Cut \(candidates.count) silence\(candidates.count == 1 ? "" : "s") (-\(Self.formatSaved(saved)))")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.black)
            .frame(maxWidth: .infinity).frame(height: 46)
            .background(VA.gold, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(candidates.isEmpty).opacity(candidates.isEmpty ? 0.4 : 1)
        .accessibilityIdentifier("timeline.silencesCut")
      }
      .padding(.horizontal, 14).padding(.vertical, 10)
    }
  }

  private func searchMatches(in items: [TranscriptItem]) -> [TranscriptItem] {
    let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !q.isEmpty else { return [] }
    return items.filter { !$0.isPause && $0.text.lowercased().contains(q) }
  }

  // MARK: - Classic layout (legacyBody)

  private func legacyBody(_ items: [TranscriptItem]) -> some View {
    VStack(spacing: 0) {
      HStack {
        Button(action: close) {
          Image(systemName: "chevron.down").font(.system(size: 17, weight: .semibold)).foregroundStyle(VA.text).frame(width: 44, height: 40)
        }
        .accessibilityLabel("Close transcript")
        .accessibilityIdentifier("timeline.transcriptClose")
        Spacer()
      }
      .padding(.horizontal, 4)
      TranscriptProgress(model: model).frame(height: 2)
      if model.captionsAudioEditedSinceSync {
        HStack(spacing: 8) {
          Image(systemName: "waveform.badge.exclamationmark")
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(VA.gold)
          Text("Audio edited — Re-sync Captions")
            .font(.caption.weight(.medium))
            .foregroundStyle(VA.text)
            .lineLimit(1)
          Spacer(minLength: 4)
          Button("Re-sync") {
            Task { _ = await model.resyncCaptions() }
          }
          .font(.caption.weight(.semibold))
          .foregroundStyle(.black)
          .padding(.horizontal, 9).padding(.vertical, 4)
          .background(VA.gold, in: Capsule())
          .buttonStyle(.plain)
          Button {
            model.dismissCaptionResyncBanner()
          } label: {
            Image(systemName: "xmark")
              .font(.system(size: 10, weight: .semibold))
              .foregroundStyle(VA.dim)
              .frame(width: 20, height: 20)
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Dismiss re-sync notice")
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(VA.gold.opacity(0.12))
        .overlay(alignment: .bottom) { Rectangle().fill(VA.line).frame(height: 1) }
      }
      ZStack {
        words(items, picking: false)
        if let sheet { sheetView(items, sheet).transition(.move(edge: .bottom)) }
      }
      .frame(maxHeight: .infinity)
      if sheet == nil {
        Rectangle().fill(VA.line).frame(height: 1)
        HStack(spacing: 0) {
          bottom("Edit", "pencil", id: "timeline.transcriptEdit") { openEdit(items) }
          bottom("Identify filler", "text.badge.xmark", id: "timeline.transcriptIdentify") { openFillers(items, skip: false) }
          bottom("Captions", "captions.bubble", id: "timeline.transcriptCaptions") { captions() }
        }
        .padding(.horizontal, 10)
      }
    }
    .background(VA.card)
    .overlay(alignment: .top) {
      if let foundMessage {
        Text(foundMessage).font(.footnote).foregroundStyle(.white)
          .padding(.horizontal, 12).padding(.vertical, 7).background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 8))
          .offset(y: -54)
          .accessibilityIdentifier("timeline.transcriptFound")
          .allowsHitTesting(false)
      }
    }
    .overlay(alignment: .topTrailing) {
      if Self.uiTesting {
        Text("\(model.transcriptDerivations)").font(.system(size: 1)).opacity(0.02).frame(width: 2, height: 2)
          .accessibilityIdentifier("timeline.transcriptDerivations")
      }
    }
    .onAppear {
      model.pause()
      if first, items.contains(where: \.filler) { openFillers(items, skip: true) }
    }
  }

  private static let uiTesting = ProcessInfo.processInfo.arguments.contains("-uiPreview")

  private func openFillers(_ items: [TranscriptItem], skip: Bool) {
    model.pause()
    let fillers = items.filter(\.filler)
    picked = Set(fillers.map(\.id))
    withAnimation(.easeOut(duration: 0.2)) { sheet = .fillers(skip: skip) }
    foundMessage = "\(fillers.count) filler word\(fillers.count == 1 ? "" : "s") found"
    Task { try? await Task.sleep(for: .seconds(ProcessInfo.processInfo.arguments.contains("-uiPreview") ? 5 : 2)); foundMessage = nil }
  }

  private func words(_ items: [TranscriptItem], picking: Bool) -> some View {
    TranscriptText(model: model, items: items, style: picking ? .pick : .read, picked: $picked)
  }

  @ViewBuilder private func sheetView(_ items: [TranscriptItem], _ s: Sheet) -> some View {
    if s == .edit { editSheet(items) } else { fillersSheet(items, s) }
  }

  /// Edit: the word under the playhead selected (nil between words: the next word, or the last).
  private func openEdit(_ items: [TranscriptItem]) {
    model.pause()
    let t = model.time
    let at = TranscriptItem.said(items, at: t).map { items[$0] } ?? items.first { !$0.isPause && $0.start >= t } ?? items.last { !$0.isPause } ?? items.first
    selFrom = at?.id; selTo = at?.id
    withAnimation(.easeOut(duration: 0.2)) { sheet = .edit }
  }

  /// Edit's selection as places in the list now: from its first to its last item (one of them gone, the other alone).
  private func selection(_ items: [TranscriptItem]) -> ClosedRange<Int>? {
    let a = selFrom.flatMap { id in items.firstIndex { $0.id == id } }, b = selTo.flatMap { id in items.firstIndex { $0.id == id } }
    guard let lo = a ?? b, let hi = b ?? a else { return nil }
    return min(lo, hi)...max(lo, hi)
  }

  /// The Edit sheet (classic layout): its title and ✕, the words with the selection and its two handles, and its one tool,
  /// Remove.
  private func editSheet(_ items: [TranscriptItem]) -> some View {
    let range = selection(items)
    return VStack(spacing: 0) {
      ZStack {
        Text("Edit").font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
        HStack {
          Spacer()
          Button(action: dismiss) { Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(VA.text).frame(width: 40, height: 40) }
            .accessibilityLabel("Close").accessibilityIdentifier("timeline.transcriptSheetClose")
        }
      }
      .padding(.horizontal, 12).frame(height: 44)
      Rectangle().fill(VA.line).frame(height: 1)
      TranscriptSelection(model: model, items: items, range: range) { lo, hi, seek in
        selFrom = items[lo].id; selTo = items[hi].id
        if seek { model.scrub(to: items[lo].start) }
      }
      Rectangle().fill(VA.line).frame(height: 1)
      Button { remove(items, range) } label: {
        VStack(spacing: 4) {
          Image(systemName: "trash").font(.system(size: 17))
          Text("Remove").font(.caption2)
        }
        .foregroundStyle(VA.text).frame(width: 72, height: 52)
      }
      .buttonStyle(.plain)
      .disabled(range == nil).opacity(range == nil ? 0.4 : 1)
      .frame(maxWidth: .infinity)
      .accessibilityIdentifier("timeline.transcriptRemove")
    }
    .background(VA.card)
  }

  /// Remove: what's selected cut (TimelineEditorModel.removeWords: its footage out and the gap closed, one "Remove"
  /// step), the sheet left open with the word before selected (the first word left when there's none).
  private func remove(_ items: [TranscriptItem], _ range: ClosedRange<Int>?) {
    guard let range else { return }
    let chosen = Array(items[range])
    let before = items[..<range.lowerBound].last { !$0.isPause } ?? items[..<range.lowerBound].last
    model.removeWords(chosen.map(\.span))
    let now = model.transcript, ids = Set(chosen.map(\.id))
    guard !now.contains(where: { ids.contains($0.id) }) else { return }   // nothing was cut
    let next = before.flatMap { b in now.first { $0.id == b.id } } ?? now.first { !$0.isPause } ?? now.first
    selFrom = next?.id; selTo = next?.id
  }

  /// The Remove filler words sheet (classic layout).
  private func fillersSheet(_ items: [TranscriptItem], _ s: Sheet) -> some View {
    let chosen = items.filter { picked.contains($0.id) }
    return VStack(spacing: 0) {
      ZStack {
        Text("Remove filler words").font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
        HStack {
          Spacer()
          if s == .fillers(skip: true) {
            Button("Skip") { dismiss() }.foregroundStyle(VA.text).accessibilityIdentifier("timeline.transcriptSkip")
          } else {
            Button(action: dismiss) { Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(VA.text).frame(width: 40, height: 40) }
              .accessibilityLabel("Close").accessibilityIdentifier("timeline.transcriptSheetClose")
          }
        }
      }
      .padding(.horizontal, 12).frame(height: 44)
      Rectangle().fill(VA.line).frame(height: 1)
      words(items, picking: true)
      Button {
        let spans = chosen.map(\.span)
        model.removeWords(spans)
        dismiss()
      } label: {
        Text(Self.deleteLabel(for: chosen)).font(.body.weight(.semibold)).foregroundStyle(.black)
          .frame(maxWidth: .infinity).frame(height: 46).background(VA.gold, in: RoundedRectangle(cornerRadius: 8))
      }
      .buttonStyle(.plain)
      .disabled(chosen.isEmpty).opacity(chosen.isEmpty ? 0.4 : 1)
      .padding(.horizontal, 14).padding(.vertical, 10)
      .accessibilityIdentifier("timeline.transcriptDelete")
    }
    .background(VA.card)
  }

  private func dismiss() {
    withAnimation(.easeOut(duration: 0.2)) { sheet = nil }
    picked = []
    selFrom = nil; selTo = nil
    foundMessage = nil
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

  // MARK: - Smart Labels & Saved Duration

  private static func savedDuration(_ chosen: [TranscriptItem]) -> Double {
    var byClip: [String: [(Double, Double)]] = [:]
    for item in chosen where item.span.b > item.span.a {
      byClip[item.span.clip, default: []].append((item.span.a, item.span.b))
    }
    var total = 0.0
    for list in byClip.values {
      var merged: [(Double, Double)] = []
      for s in list.sorted(by: { $0.0 < $1.0 }) {
        if let last = merged.last, s.0 <= last.1 + 1e-6 {
          merged[merged.count - 1].1 = max(last.1, s.1)
        } else {
          merged.append(s)
        }
      }
      total += merged.reduce(0.0) { $0 + max(0, $1.1 - $1.0) }
    }
    return total
  }

  private static func formatSaved(_ seconds: Double) -> String {
    seconds < 10 ? String(format: "%.1fs", seconds) : String(format: "%.0fs", seconds)
  }

  private static func deleteLabel(for chosen: [TranscriptItem]) -> String {
    guard !chosen.isEmpty else { return "Select words or pauses to delete" }
    let words = chosen.filter { !$0.isPause }.count
    let pauses = chosen.filter(\.isPause).count
    let saved = savedDuration(chosen)
    let suffix = saved >= 0.05 ? " (-\(formatSaved(saved)))" : ""
    if pauses == 0 {
      return "Delete \(words) word\(words == 1 ? "" : "s")\(suffix)"
    }
    if words == 0 {
      return "Delete \(pauses) pause\(pauses == 1 ? "" : "s")\(suffix)"
    }
    return "Cut \(chosen.count) items\(suffix)"
  }

  private static func removeLabel(for chosen: [TranscriptItem]) -> String {
    let words = chosen.filter { !$0.isPause }.count
    let pauses = chosen.filter(\.isPause).count
    let saved = savedDuration(chosen)
    let suffix = saved >= 0.05 ? " (-\(formatSaved(saved)))" : ""
    if pauses == 0 { return "Remove \(words) word\(words == 1 ? "" : "s")\(suffix)" }
    if words == 0 { return "Remove \(pauses) pause\(pauses == 1 ? "" : "s")\(suffix)" }
    return "Remove \(chosen.count) items\(suffix)"
  }

  private static func selectionSummary(_ chosen: [TranscriptItem]) -> String {
    let words = chosen.filter { !$0.isPause }.count
    let pauses = chosen.filter(\.isPause).count
    let saved = savedDuration(chosen)
    let time = saved >= 0.05 ? " · -\(formatSaved(saved))" : ""
    if pauses == 0 { return "\(words) word\(words == 1 ? "" : "s")\(time)" }
    if words == 0 { return "\(pauses) pause\(pauses == 1 ? "" : "s")\(time)" }
    return "\(chosen.count) items\(time)"
  }
}

/// The transcript as paragraphs: words wrapping, each pause on a line of its own. Picking: a tap strikes or keeps a word;
/// otherwise a tap takes the playhead to it, and the word being said is picked out. While playing, each frame finds the word
/// said (a binary search), and each paragraph is an equatable view told only whether it holds that word, so only the
/// paragraph holding it (and in it only the two words whose look changes) is drawn again; the paragraphs themselves are
/// made once with the list (TranscriptCache).
struct TranscriptText: View {
  let model: TimelineEditorModel
  let items: [TranscriptItem]
  let style: TranscriptWord.Style
  @Binding var picked: Set<String>
  var highlighted: Set<String> = []
  var focusedID: String? = nil
  private var picking: Bool { style == .pick }

  var body: some View {
    let now = picking ? nil : TranscriptItem.said(items, at: model.time)
    let revision = model.transcriptDerivations, paragraphs = model.transcriptParagraphs.filter { $0.upperBound <= items.count }
    ScrollViewReader { proxy in
      ScrollView {
        if items.isEmpty, model.transcriptReading {
          VStack(spacing: 10) {
            ProgressView()
            Text("Getting the words in your video…").font(.subheadline).foregroundStyle(VA.dim)
          }
          .frame(maxWidth: .infinity).padding(.top, 40)
          .accessibilityElement(children: .combine)
          .accessibilityIdentifier("timeline.transcriptReading")
          .task { await model.readTranscriptsFirst() }
        } else if items.isEmpty {
          Text("No speech found in this video").font(.subheadline).foregroundStyle(VA.dim).frame(maxWidth: .infinity).padding(.top, 40)
            .accessibilityIdentifier("timeline.transcriptEmpty")
        }
        LazyVStack(alignment: .leading, spacing: 18) {
          ForEach(paragraphs.map { (id: items[$0.lowerBound].id, range: $0) }, id: \.id) { para in
            let paraHits = highlighted.isEmpty ? Set<String>() : highlighted.filter { id in items[para.range].contains { $0.id == id } }
            let paraFocused = focusedID.flatMap { fid in items[para.range].contains { $0.id == fid } ? fid : nil }
            TranscriptParagraph(items: items, range: para.range, revision: revision, style: style,
                                picked: picking ? picked.filter { id in items[para.range].contains { $0.id == id } } : [],
                                highlighted: paraHits, focusedID: paraFocused,
                                now: now.flatMap { para.range.contains($0) ? $0 : nil }) { item in
              if picking { picked.formSymmetricDifference([item.id]) } else { model.scrub(to: item.start) }
            }
            .equatable()
          }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
      }
      .onChange(of: focusedID) { _, fid in
        guard let fid, let para = paragraphs.first(where: { items[$0].contains { $0.id == fid } }) else { return }
        withAnimation(.easeOut(duration: 0.2)) {
          proxy.scrollTo(items[para.lowerBound].id, anchor: .center)
        }
      }
    }
  }
}

/// A paragraph of the Transcript: drawn again only when its list (the cache's revision), its place, its picks, picking or
/// the word said in it change; everything its body and its taps use.
struct TranscriptParagraph: View, Equatable {
  let items: [TranscriptItem], range: Range<Int>, revision: Int, style: TranscriptWord.Style, picked: Set<String>
  var highlighted: Set<String> = []
  var focusedID: String? = nil
  let now: Int?
  let tap: (TranscriptItem) -> Void
  static func == (x: Self, y: Self) -> Bool {
    x.revision == y.revision && x.range == y.range && x.style == y.style && x.picked == y.picked
      && x.highlighted == y.highlighted && x.focusedID == y.focusedID && x.now == y.now && x.items.count == y.items.count
  }

  var body: some View {
    WrapLayout(spacing: 2) {
      ForEach(range.map { (n: $0, item: items[$0]) }, id: \.item.id) { w in
        TranscriptWord(text: w.item.text, label: "timeline.transcript\(style.label).\(w.n)", item: w.item.id, start: w.item.start,
                       style: style, on: picked.contains(w.item.id), now: w.n == now,
                       matched: highlighted.contains(w.item.id), focused: focusedID == w.item.id) { tap(w.item) }
          .equatable()
          .anchorPreference(key: TranscriptWordFrames.self, value: .bounds) { style == .select ? [w.n: $0] : [:] }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

/// One word or pause of the Transcript: drawn again only when something its body or its tap uses changes.
struct TranscriptWord: View, Equatable {
  enum Style: Equatable {
    case read, pick, select
    var label: String { switch self { case .read: "Word"; case .pick: "Pick"; case .select: "Select" } }
  }
  let text: String, label: String, item: String, start: Double, style: Style, on: Bool, now: Bool
  var matched: Bool = false
  var focused: Bool = false
  let tap: () -> Void
  static func == (x: Self, y: Self) -> Bool {
    x.text == y.text && x.label == y.label && x.item == y.item && x.start == y.start && x.style == y.style
      && x.on == y.on && x.now == y.now && x.matched == y.matched && x.focused == y.focused
  }

  var body: some View {
    let struck = on && style == .pick, lit = on && style == .select
    let bg: Color = {
      if lit { return VA.gold.opacity(0.35) }
      if focused { return VA.gold.opacity(0.42) }
      if matched { return VA.gold.opacity(0.22) }
      if struck { return VA.ink.opacity(0.16) }
      if now { return VA.ink.opacity(0.2) }
      return .clear
    }()
    let fg: Color = {
      if struck { return VA.dim }
      if focused { return VA.gold }
      return VA.text.opacity(0.92)
    }()
    Button(action: tap) {
      Text(text).font(.body).strikethrough(struck).foregroundStyle(fg)
        .padding(.horizontal, 4).padding(.vertical, 2)
        .background(bg, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
        .overlay {
          if focused {
            RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(VA.gold, lineWidth: 1)
          }
        }
    }
    .buttonStyle(.plain)
    .accessibilityLabel(text)
    .accessibilityAddTraits(on ? .isSelected : [])
    .accessibilityIdentifier(label)
  }
}

/// Where each word of Edit's list is (by its place in the list), for the selection's handles.
struct TranscriptWordFrames: PreferenceKey {
  static let defaultValue: [Int: Anchor<CGRect>] = [:]
  static func reduce(value: inout [Int: Anchor<CGRect>], nextValue: () -> [Int: Anchor<CGRect>]) { value.merge(nextValue()) { $1 } }
}

/// Edit's words: the selected run lit, a handle at its start and one at its end to drag to another word (widening or
/// narrowing it; neither passes the other), a tap selecting one word. `select` gets the new first and last places and
/// whether to take the playhead to the first (a tap, or a handle let go).
struct TranscriptSelection: View {
  let model: TimelineEditorModel
  let items: [TranscriptItem]
  let range: ClosedRange<Int>?
  let select: (Int, Int, Bool) -> Void
  @GestureState private var dragging: ClosedRange<Int>?
  @State private var revealing = 0
  @State private var refined = 0

  var body: some View {
    let shown = (dragging ?? range).flatMap { $0.upperBound < items.count ? $0 : nil }
    let revision = model.transcriptDerivations, paragraphs = model.transcriptParagraphs.filter { $0.upperBound <= items.count }
    ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 18) {
          ForEach(paragraphs.map { (id: Self.paragraphID(items[$0.lowerBound].id), range: $0) }, id: \.id) { para in
            TranscriptParagraph(items: items, range: para.range, revision: revision, style: .select,
                                picked: Self.picked(items, para.range, shown), now: nil) { item in
              if let n = items.firstIndex(where: { $0.id == item.id }) { select(n, n, true) }
            }
            .equatable()
          }
        }
        // Safe top/bottom inset so the 11pt gold handle knobs above/below first/last line never clip the header or footer.
        .padding(.horizontal, 16).padding(.top, 24).padding(.bottom, 26)
        .overlayPreferenceValue(TranscriptWordFrames.self) { anchors in
          GeometryReader { g in
            let frames = anchors.mapValues { g[$0] }
            if let r = shown, let a = frames[r.lowerBound] { handle(start: true, at: a, frames: frames, range: r) }
            if let r = shown, let b = frames[r.upperBound] { handle(start: false, at: b, frames: frames, range: r) }
            if revealing != refined, dragging == nil, let r = range, let para = paragraphs.first(where: { $0.contains(r.lowerBound) }),
               let f = Self.place(of: r.lowerBound, in: para, frames: frames), items.indices.contains(para.lowerBound) {
              Color.clear.task(id: revealing) {
                refined = revealing
                var still = Transaction(); still.disablesAnimations = true
                withTransaction(still) { proxy.scrollTo(Self.paragraphID(items[para.lowerBound].id), anchor: UnitPoint(x: 0.5, y: f)) }
              }
            }
          }
        }
        .coordinateSpace(name: Self.space)
      }
      .onAppear { reveal(proxy, paragraphs) }
      .onChange(of: revision) { reveal(proxy, paragraphs) }
    }
  }

  private static let space = "transcriptSelection"

  static func picked(_ items: [TranscriptItem], _ para: Range<Int>, _ sel: ClosedRange<Int>?) -> Set<String> {
    guard let sel else { return [] }
    let lo = max(para.lowerBound, sel.lowerBound), hi = min(para.upperBound, sel.upperBound + 1)
    return lo < hi ? Set(items[lo..<hi].map(\.id)) : []
  }

  private func reveal(_ proxy: ScrollViewProxy, _ paragraphs: [Range<Int>]) {
    guard let r = range, let para = paragraphs.first(where: { $0.contains(r.lowerBound) }), items.indices.contains(para.lowerBound) else { return }
    revealing += 1
    let asked = revealing
    Task { @MainActor in
      try? await Task.sleep(for: .seconds(1))
      if refined < asked { refined = asked }
    }
    let f = para.count > 1 ? Double(r.lowerBound - para.lowerBound) / Double(para.count - 1) : 0
    var still = Transaction(); still.disablesAnimations = true
    withTransaction(still) { proxy.scrollTo(Self.paragraphID(items[para.lowerBound].id), anchor: UnitPoint(x: 0.5, y: f)) }
  }

  static func paragraphID(_ first: String) -> String { "paragraph:" + first }

  static func place(of n: Int, in para: Range<Int>, frames: [Int: CGRect]) -> Double? {
    guard let w = frames[n], let top = frames[para.lowerBound]?.minY, let bottom = frames[para.upperBound - 1]?.maxY,
          bottom - top > w.height * 1.5 else { return nil }
    return min(1, max(0, (w.minY - top) / (bottom - top - w.height)))
  }

  private static func dragged(_ v: DragGesture.Value, start: Bool, range r: ClosedRange<Int>, frames: [Int: CGRect]) -> ClosedRange<Int>? {
    guard hypot(v.translation.width, v.translation.height) > 4, let n = word(at: v.location, in: frames) else { return nil }
    return start ? min(n, r.upperBound)...r.upperBound : r.lowerBound...max(n, r.lowerBound)
  }

  private func handle(start: Bool, at f: CGRect, frames: [Int: CGRect], range r: ClosedRange<Int>) -> some View {
    VStack(spacing: 0) {
      if start { Circle().fill(VA.gold).frame(width: 11, height: 11) }
      Rectangle().fill(VA.gold).frame(width: 2.5, height: f.height + 2)
      if !start { Circle().fill(VA.gold).frame(width: 11, height: 11) }
    }
    .frame(width: 32, height: f.height + 30)
    .contentShape(Rectangle())
    .position(x: start ? f.minX : f.maxX, y: f.midY + (start ? -5.5 : 5.5))
    .highPriorityGesture(
      DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
        .updating($dragging) { v, state, _ in
          if let d = Self.dragged(v, start: start, range: r, frames: frames) { state = d }
        }
        .onEnded { v in
          if let d = Self.dragged(v, start: start, range: r, frames: frames) { select(d.lowerBound, d.upperBound, true) }
          else if let n = Self.word(at: v.location, in: frames) { select(n, n, true) }
        }
    )
    .accessibilityElement()
    .accessibilityLabel(start ? "Selection start" : "Selection end")
    .accessibilityHint("Drag to another word, or swipe up or down to widen or narrow the selection")
    .accessibilityIdentifier(start ? "timeline.transcriptHandleStart" : "timeline.transcriptHandleEnd")
    .accessibilityAdjustableAction { dir in
      let wider = dir == .increment
      if start {
        let lo = wider ? max(0, r.lowerBound - 1) : min(r.upperBound, r.lowerBound + 1)
        select(lo, r.upperBound, false)
      } else {
        let hi = wider ? min(items.count - 1, r.upperBound + 1) : max(r.lowerBound, r.upperBound - 1)
        select(r.lowerBound, hi, false)
      }
    }
  }

  static func word(at p: CGPoint, in frames: [Int: CGRect]) -> Int? {
    let hits = frames.filter { $0.value.insetBy(dx: -1, dy: -3).contains(p) }
    if let hit = hits.min(by: { hypot($0.value.midX - p.x, $0.value.midY - p.y) < hypot($1.value.midX - p.x, $1.value.midY - p.y) }) { return hit.key }
    func dx(_ f: CGRect) -> CGFloat { p.x < f.minX ? f.minX - p.x : p.x > f.maxX ? p.x - f.maxX : 0 }
    func dy(_ f: CGRect) -> CGFloat { p.y < f.minY ? f.minY - p.y : p.y > f.maxY ? p.y - f.maxY : 0 }
    return frames.min { a, b in dy(a.value) != dy(b.value) ? dy(a.value) < dy(b.value) : dx(a.value) < dx(b.value) }?.key
  }
}

/// The line showing how far through the video the playhead is.
struct TranscriptProgress: View {
  let model: TimelineEditorModel
  var body: some View {
    GeometryReader { g in
      Rectangle().fill(VA.line).overlay(alignment: .leading) {
        Rectangle().fill(VA.text.opacity(0.8))
          .frame(width: g.size.width * min(1, max(0, model.time / max(0.01, model.cut.duration))))
      }
    }
    .overlay(alignment: .trailing) {
      if Self.uiTesting {
        Text(String(format: "%.3f", model.time)).font(.system(size: 1)).opacity(0.02).frame(width: 2, height: 2)
          .accessibilityIdentifier("timeline.transcriptPlayhead")
      }
    }
  }
  private static let uiTesting = ProcessInfo.processInfo.arguments.contains("-uiPreview")
}
