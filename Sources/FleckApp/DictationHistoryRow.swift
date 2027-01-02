#if os(macOS)
  import AppKit
  import FleckCore
  import SwiftUI

  struct DictationHistoryRow: View {
    private enum FocusTarget: Hashable { case row, copy, exact, expand, destination(UUID), export, delete, choose }

    @State private var isHovered = false
    @State private var showsExactWords = false
    @State private var showsAll = false
    @State private var isClipped = false
    @FocusState private var focus: FocusTarget?

    let record: DictationHistoryRecord
    let timestamp: String
    let palette: DictationHistoryPalette
    let liveNoteIDs: Set<UUID>?
    let onOpenDestination: (UUID) -> Void
    let onExportRecording: (() -> Void)?
    let isPendingRecording: Bool
    let pendingExportReason: PendingDictationExportReason?
    let onDelete: () -> Void
    let inboxChooser: DictationCapsuleChooser?
    let onChooseInboxDestination: ((DictationCapsuleChooser, UUID?) -> Void)?

    private var actionsVisible: Bool { isHovered || focus != nil }
    private var exactWordsTitle: LocalizedStringKey {
      showsExactWords ? "Hide exact words" : "Show exact words"
    }

    var body: some View {
      let words = DictationHistoryRowPresentation(record: record)
      let destinations = savedDestinations
      let hasWords = !words.primaryTranscript.isEmpty
      VStack(alignment: .leading, spacing: 0) {
        if let onExportRecording {
          line(timestamp) {
            VStack(alignment: .leading, spacing: 3) {
              Text(recordingStatus)
                .font(.system(size: 15))
                .foregroundStyle(palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
              HStack(spacing: 14) {
                focusableControl(Button("Export Recording…", action: onExportRecording), as: .export)
                focusableControl(Button("Delete…", action: onDelete), as: .delete)
              }
              .buttonStyle(.plain)
              .font(.system(size: 12.5, weight: .medium))
              .foregroundStyle(palette.ink)
            }
          }
        }
        if hasWords || onExportRecording == nil {
          line(onExportRecording == nil ? timestamp : "") { primaryWords(words.primaryTranscript) }
            .padding(.top, onExportRecording == nil ? 0 : 8)
          if showsExactWords, let exactWords = words.rawTranscript {
          line("You said") { transcript(exactWords, size: 14, lineSpacing: 5, ink: palette.secondary) }
              .padding(.top, 12)
          }
          line("") { metadata(words, destinations: destinations) }
            .padding(.top, 3)
        }
      }
      .padding(.trailing, 48)
      .padding(.leading, 12)
      .padding(.top, 10)
      .padding(.bottom, 11)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(palette.ink.opacity(actionsVisible ? 0.06 : 0), in: RoundedRectangle(cornerRadius: 8))
      .overlay(alignment: .topTrailing) {
        if hasWords {
          copyButton(words.primaryTranscript)
            .padding(.top, 10)
            .padding(.trailing, 10)
        }
      }
      .contentShape(Rectangle())
      .onHover { isHovered = $0 }
      .focusable()
      .focused($focus, equals: .row)
      .fleckNeutralControlOutline(isFocused: focus == .row, cornerRadius: 8)
      .onDeleteCommand {
        if focus == .row { onDelete() }
      }
      .onKeyPress(phases: .down) { press in
        guard focus == .row else { return .ignored }
        if press.modifiers == .command, press.characters.lowercased() == "c", hasWords {
          copy(words.primaryTranscript)
          return .handled
        }
        guard press.modifiers.isEmpty else { return .ignored }
        switch press.key {
        case .return, .space:
          guard words.rawTranscript != nil else { return .ignored }
          showsExactWords.toggle()
        default:
          return .ignored
        }
        return .handled
      }
      .contextMenu { menuItems(words, destinations: destinations) }
      .accessibilityElement(children: .contain)
      .accessibilityActions { menuItems(words, destinations: destinations) }
    }

    private func focusableControl<Content: View>(_ content: Content, as target: FocusTarget) -> some View {
      content
        .focused($focus, equals: target)
        .fleckNeutralControlOutline(isFocused: focus == target, cornerRadius: 4)
    }

    private func line<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
      HStack(alignment: .firstTextBaseline, spacing: 0) {
        Text(label)
          .font(.system(size: 12))
          .foregroundStyle(palette.quiet)
          .lineLimit(1)
          .minimumScaleFactor(0.8)
          .accessibilityHidden(label.isEmpty)
          .frame(width: 72, alignment: .leading)
        content()
          .frame(maxWidth: 500, alignment: .leading)
      }
    }

    private func transcript(_ words: String, size: CGFloat, lineSpacing: CGFloat, ink: Color) -> some View {
      Text(words)
        .font(.system(size: size))
        .lineSpacing(lineSpacing)
        .foregroundStyle(ink)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func primaryWords(_ words: String) -> some View {
      transcript(words, size: 15, lineSpacing: 6, ink: palette.ink)
        .lineLimit(showsAll ? nil : 7)
        .frame(maxWidth: .infinity, minHeight: 24, alignment: .topLeading)
        .background {
          if !showsAll {
            GeometryReader { visible in
              let visibleHeight = visible.size.height
              transcript(words, size: 15, lineSpacing: 6, ink: palette.ink)
                .hidden()
                .accessibilityHidden(true)
                .onGeometryChange(for: Bool.self, of: { $0.size.height > visibleHeight + 1 }) {
                  isClipped = $0
                }
            }
          }
        }
    }

    private func metadata(
      _ words: DictationHistoryRowPresentation, destinations: [DictationDestination]
    ) -> some View {
      Group {
        if let inboxChooser, let onChooseInboxDestination {
          VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 10) {
              destinationNames(destinations)
              focusableControl(
                ChooseNoteButton(chooser: inboxChooser, palette: palette, choose: onChooseInboxDestination),
                as: .choose
              )
            }
            metadataActions(words)
          }
        } else {
          ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
              destinationNames(destinations)
              metadataActions(words)
            }
            .fixedSize(horizontal: true, vertical: false)

            VStack(alignment: .leading, spacing: 3) {
              destinationNames(destinations)
              metadataActions(words)
            }
          }
        }
      }
      .font(.system(size: 12.5, weight: .medium))
      .frame(minHeight: 18)
    }

    private func destinationNames(_ destinations: [DictationDestination]) -> some View {
      HStack(spacing: 3) {
        if destinations.isEmpty {
          Text("Not saved to a note")
        } else {
          ForEach(destinations, id: \.noteID) { destination in
            let title = destination.title + (destination.noteID == destinations.last?.noteID ? "" : ",")
            if canOpen(destination) {
              focusableControl(
                Button {
                  onOpenDestination(destination.noteID)
                } label: {
                  Text(verbatim: title)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: destination.title))
                .accessibilityHint("Opens the destination note")
                .help("Open “\(destination.title)”"),
                as: .destination(destination.noteID)
              )
            } else {
              Text(verbatim: title)
                .accessibilityLabel(Text(verbatim: destination.title))
            }
          }
        }
      }
      .foregroundStyle(destinations.isEmpty ? palette.quiet : palette.secondary)
      .lineLimit(1)
    }

    private func metadataActions(_ words: DictationHistoryRowPresentation) -> some View {
      HStack(spacing: 14) {
        if isClipped || showsAll {
          Button(showsAll ? "Show less" : "Show all") { showsAll.toggle() }
            .focused($focus, equals: .expand)
            .fleckNeutralControlOutline(isFocused: focus == .expand, cornerRadius: 4)
        }
        if words.rawTranscript != nil {
          Button(exactWordsTitle) { showsExactWords.toggle() }
            .focused($focus, equals: .exact)
            .fleckNeutralControlOutline(isFocused: focus == .exact, cornerRadius: 4)
            .opacity(actionsVisible || showsExactWords ? 1 : 0)
            .allowsHitTesting(actionsVisible || showsExactWords)
            .accessibilityHidden(!actionsVisible && !showsExactWords)
        } else if onExportRecording == nil && !words.primaryTranscript.isEmpty {
          Text("Cleanup wasn't used")
            .help(record.vocabularyUnavailable == true ? "Vocabulary unavailable" : "")
            .opacity(actionsVisible ? 1 : 0)
            .accessibilityHidden(!actionsVisible)
        }
      }
      .buttonStyle(.plain)
      .foregroundStyle(palette.quiet)
      .lineLimit(1)
    }

    private struct ChooseNoteButton: View {
      @State private var anchor = SettingsDropdownAnchor()
      let chooser: DictationCapsuleChooser
      let palette: DictationHistoryPalette
      let choose: (DictationCapsuleChooser, UUID?) -> Void

      var body: some View {
        Button {
          let anchor = self.anchor
          let items = DictationHistoryInboxReview.items(for: chooser, choose: choose)
          DispatchQueue.main.async { anchor.present(items, edge: .leading, matchesAnchorWidth: true) }
        } label: {
          HStack {
            Text(DictationHistoryInboxReview.chooseNoteTitle)
            Spacer(minLength: 6)
            Image(systemName: "chevron.down")
              .font(.system(size: 8, weight: .semibold))
              .accessibilityHidden(true)
          }
          .padding(.horizontal, 10)
          .frame(width: 150, height: 28)
          .foregroundStyle(palette.fieldInk)
          .background(palette.field, in: RoundedRectangle(cornerRadius: 6))
          .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(palette.outline).allowsHitTesting(false) }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(SettingsDropdownAnchorView(anchor: anchor).accessibilityHidden(true))
        .accessibilityIdentifier(DictationHistoryInboxReview.chooseNoteIdentifier)
        .accessibilityHint(chooser.menuAccessibilityHint)
      }
    }

    private func copyButton(_ words: String) -> some View {
      Button {
        copy(words)
      } label: {
        Image(systemName: "square.on.square")
          .font(.system(size: 15))
          .foregroundStyle(palette.fieldInk)
          .frame(width: 28, height: 28)
          .background(palette.field, in: RoundedRectangle(cornerRadius: 6))
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .focused($focus, equals: .copy)
      .fleckNeutralControlOutline(isFocused: focus == .copy, cornerRadius: 6)
      .opacity(actionsVisible ? 1 : 0)
      .allowsHitTesting(actionsVisible)
      .accessibilityHidden(!actionsVisible)
      .accessibilityLabel("Copy")
      .help("Copy")
    }

    @ViewBuilder
    private func menuItems(
      _ words: DictationHistoryRowPresentation, destinations: [DictationDestination]
    ) -> some View {
      if !words.primaryTranscript.isEmpty {
        Button("Copy") { copy(words.primaryTranscript) }
      }
      if let raw = words.rawTranscript {
        Button("Copy Exact Words") { copy(raw) }
      }
      ForEach(destinations.filter(canOpen), id: \.noteID) { destination in
        Button("Open “\(destination.title)”") { onOpenDestination(destination.noteID) }
      }
      if words.rawTranscript != nil {
        Button(showsExactWords ? "Hide Exact Words" : "Show Exact Words") { showsExactWords.toggle() }
      }
      if let onExportRecording {
        Button("Export Recording…", action: onExportRecording)
      }
      Button("Delete…", role: .destructive, action: onDelete)
    }

    private var savedDestinations: [DictationDestination] {
      guard record.insertionOutcome == .saved else { return [] }
      if let filed = record.filedDestinations, !filed.isEmpty { return filed }
      return record.destination.map { [$0] } ?? []
    }

    private func canOpen(_ destination: DictationDestination) -> Bool {
      liveNoteIDs?.contains(destination.noteID) ?? true
    }

    private var recordingStatus: String {
      guard isPendingRecording else { return "Kept until Fleck quits. Export or delete it to dictate again." }
      switch pendingExportReason {
      case .expired: return "Fleck stopped trying. You can still export the recording."
      case .noSpeech: return "Enhanced did not detect speech. You can still export this recording."
      case .unreadable: return "Fleck could not read this recording. You can export the original audio file."
      case .cancelled: return "Transcription was cancelled. You can still export this recording."
      case nil:
        return record.mode == .smartCapture
          ? "Fleck will try again when Enhanced is ready."
          : "The original editor is no longer active. Export this recording to keep it."
      }
    }

    private func copy(_ text: String) {
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(text, forType: .string)
    }
  }
#endif
