#if os(macOS)
  import AppKit
  import Combine
  import FleckCore
  import SwiftUI
  import UniformTypeIdentifiers

  struct VocabularyPalette {
    let shared: NotesPanelPalette
    let accent: Color
    let accentInk: Color
    let accentEdge: Color

    @MainActor private static var cached: (theme: FleckThemeSnapshot, palette: Self)?

    var selection: Color { shared.pageSelection }
    var editorSurface: Color { shared.editorSurface }
    var fieldSurface: Color { shared.fieldSurface }
    var fieldOutline: Color { shared.fieldOutline }
    var fieldFocus: Color { shared.fieldFocus }

    @MainActor
    static func resolve(_ theme: FleckThemeSnapshot) -> Self {
      if let cached, cached.theme == theme { return cached.palette }
      let palette = derived(from: theme)
      cached = (theme, palette)
      return palette
    }

    private static func derived(from theme: FleckThemeSnapshot) -> Self {
      let shared = NotesPanelPalette.resolve(theme)
      let primary = SettingsPaperStyle.primaryButtonColors(theme, highlighted: false, pressed: false)
      let accent = Color(nsColor: primary.fill)
      let accentInk = Color(nsColor: primary.ink)
      let edged = SettingsPaperStyle.usesMonochromeInk(theme) || theme.increasedContrast
      let accentEdge = edged
        ? SettingsPaperStyle.color(
          NotesSolidPaint.color("#777777"), fallback: .focusRing, theme: theme)
        : accent
      return Self(shared: shared, accent: accent, accentInk: accentInk, accentEdge: accentEdge)
    }
  }

  struct PersonalDictionarySettingsSection: View {
    private enum Control: Hashable {
      case star, copy, primary, secondary, row
    }

    private enum Focus: Hashable {
      case search, word, replaces
      case row(UUID, Control)
    }

    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.settingsPageScroll) private var pageScroll
    @ObservedObject var viewModel: PersonalDictionarySettingsViewModel
    @Binding var searchRequest: SettingsSearchRequest?
    let pageScrollReadyRequestID: UUID?
    @Binding var selectedSection: SettingsSection
    @AppStorage("settings.vocabularySortOrder")
    private var sortOrder = SettingsVocabularySortOrder.aToZ
    @FocusState private var focus: Focus?
    @State private var hoveredID: UUID?
    @State private var hostWindow = VocabularyHostWindow()
    @State private var copiedID: UUID?
    @State private var showsImporter = false
    @State private var showsDictionaryExporter = false
    @State private var showsCSVExporter = false
    @State private var transferMenu = NotesOverflowMenu()
    @State private var sortMenuAnchor = SettingsDropdownAnchor()
    @FocusState private var isSortFocused: Bool
    @State private var isTransferHovered = false
    @State private var isViewPresent = false
    @State private var learnedSpellings: Set<VocabularyLearnedSpelling> = []
    @State private var typedSpellings: Set<VocabularyLearnedSpelling> = []
    @State private var dismissedCount = 0
    private let appState: AppState?

    private let maximumTransferBytes = 64 * 1024 + 256
    private static let wordColumnWidth: CGFloat = 200
    private static let editorScrollID = "settings-vocabulary-editor"

    init(
      viewModel: PersonalDictionarySettingsViewModel,
      searchRequest: Binding<SettingsSearchRequest?>,
      pageScrollReadyRequestID: UUID?,
      selectedSection: Binding<SettingsSection>,
      appState: AppState? = nil,
      initialHoveredID: UUID? = nil
    ) {
      self.appState = appState
      _viewModel = ObservedObject(wrappedValue: viewModel)
      _searchRequest = searchRequest
      self.pageScrollReadyRequestID = pageScrollReadyRequestID
      _selectedSection = selectedSection
      _hoveredID = State(initialValue: initialHoveredID)
    }

    private var palette: VocabularyPalette { VocabularyPalette.resolve(theme) }
    private var ink: NotesPanelPalette { palette.shared }

    var body: some View {
      VStack(alignment: .leading, spacing: 0) {
        header
        views
          .padding(.top, 22)
          .padding(.bottom, 12)
        messages
        if viewModel.filter == .suggestions {
          suggestionList
        } else {
          wordList
        }
      }
      .padding(.top, 2)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(searchShortcut)
      .background(
        VocabularyWindowKeyObserver(hostWindow: hostWindow, onBecomeKey: refresh)
          .accessibilityHidden(true)
      )
      .task { await viewModel.load() }
      .task { await refreshLearning() }
      .onReceive(learningChanges) { _ in
        Task { @MainActor in
          await refreshLearning()
          if viewModel.entryEdit == nil { await viewModel.refresh() }
        }
      }
      .onReceive(
        NotificationCenter.default.publisher(for: PersonalDictionaryStore.didChangeNotification)
          .receive(on: DispatchQueue.main)
      ) { notification in
        guard notification.object as? URL == viewModel.storeFileURL else { return }
        refresh()
      }
      .onChange(of: searchRequest?.id, initial: true) { _, _ in revealSearchTarget() }
      .onChange(of: pageScrollReadyRequestID) { _, _ in revealSearchTarget() }
      .onChange(of: hasModalPresentation) { wasPresented, isPresented in
        if wasPresented, !isPresented { revealSearchTarget() }
      }
      .onChange(of: viewModel.entryEdit?.sessionID, initial: true) { _, sessionID in
        guard sessionID != nil, let edit = viewModel.entryEdit else { return }
        focusEditor(edit.isNew ? .word : .replaces)
      }
      .onChange(of: viewModel.suggestionEdit?.id, initial: true) { _, id in
        if id != nil { focusEditor(.replaces) }
      }
      .onChange(of: viewModel.unsavedEditReminder) { focusEditor(.replaces) }
      .onAppear {
        isViewPresent = true
        revealSearchTarget()
      }
      .onDisappear {
        isViewPresent = false
        transferMenu.cancel()
      }
      .sheet(
        isPresented: Binding(
          get: { viewModel.isImportPreviewPresented },
          set: { if !$0 { viewModel.cancelImportPreview() } }
        )
      ) {
        PersonalDictionaryImportPreviewSheet(viewModel: viewModel)
      }
      .fileImporter(
        isPresented: $showsImporter,
        allowedContentTypes: [.fleckDictionary, .json],
        allowsMultipleSelection: false,
        onCompletion: handleImport
      )
      .fileExporter(
        isPresented: $showsDictionaryExporter,
        document: PersonalDictionaryTransferDocument(data: viewModel.canonicalExportData ?? Data()),
        contentType: .fleckDictionary,
        defaultFilename: "Fleck Personal Dictionary.fleckdict",
        onCompletion: handleFileCompletion
      )
      .fileExporter(
        isPresented: $showsCSVExporter,
        document: PersonalDictionaryTransferDocument(data: viewModel.csvExportData ?? Data()),
        contentType: .commaSeparatedText,
        defaultFilename: "Fleck Personal Dictionary Entries.csv",
        onCompletion: handleFileCompletion
      )
      .confirmationDialog(
        viewModel.pendingEntryDeletion.map { "Delete \($0.preferredForm)?" } ?? "Delete this entry?",
        isPresented: Binding(
          get: { viewModel.pendingEntryDeletion != nil },
          set: { if !$0 { viewModel.cancelEntryDeletion() } }
        ),
        titleVisibility: .visible
      ) {
        Button("Delete", role: .destructive) {
          guard let request = viewModel.claimEntryDeletionConfirmation() else { return }
          Task { @MainActor in await viewModel.confirmEntryDeletion(request) }
        }
        .accessibilityIdentifier("settings-vocabulary-delete-confirmation")
        Button("Cancel", role: .cancel) {
          viewModel.cancelEntryDeletion()
        }
        .accessibilityIdentifier("settings-vocabulary-delete-cancellation")
      } message: {
        Text("Fleck will stop applying this vocabulary entry.")
      }
    }

    private var header: some View {
      VocabularyWrappingRow(spacing: 12, alignsTop: true, spreads: true) {
        titleBlock
        headerActions
      }
    }

    private var titleBlock: some View {
      VStack(alignment: .leading, spacing: 4) {
        text(SettingsSection.vocabulary.title, size: 22, lineHeight: 30, weight: .semibold)
          .tracking(-0.33)
          .foregroundStyle(ink.primary)
          .accessibilityAddTraits(.isHeader)
          .background(SettingsPageHeaderProbe())
          .background(SettingsSearchProbe(identifier: "settings-page-vocabulary"))
        text(SettingsSection.vocabulary.darkSolidDescription, size: 13, lineHeight: 20)
          .foregroundStyle(ink.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .settingsSearchAnchor(.section(.vocabulary), request: visibleSearchRequest)
    }

    private var headerActions: some View {
      HStack(spacing: 4) {
        transferButton
        addButton
      }
    }

    private var transferButton: some View {
      Button(action: presentTransferMenu) {
        Path { path in
          for x in [5.0, 12.0, 19.0] {
            path.move(to: CGPoint(x: x, y: 12))
            path.addLine(to: CGPoint(x: x + 0.01, y: 12))
          }
        }
        .applying(CGAffineTransform(scaleX: 16.0 / 24, y: 16.0 / 24))
        .stroke(ink.secondary, style: StrokeStyle(lineWidth: 2.6 * 16 / 24, lineCap: .round))
        .frame(width: 16, height: 16)
        .frame(width: 30, height: 30)
        .background(isTransferHovered ? ink.buttonFill : .clear, in: rounded(7))
        .background(NotesOverflowMenuAnchor(menu: transferMenu).accessibilityHidden(true))
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .onHover { isTransferHovered = $0 }
      .help("Import or export")
      .accessibilityLabel("Import or export")
      .accessibilityHint("Imports or exports your personal dictionary")
      .accessibilityIdentifier("settings-vocabulary-options-trigger")
      .settingsSearchAnchor(transferSearchTarget, request: visibleSearchRequest)
    }

    private var addButton: some View {
      Button(action: beginAdding) {
        text("Add word", size: 13, lineHeight: 18, weight: .medium)
          .foregroundStyle(palette.accentInk)
          .lineLimit(1)
          .fixedSize()
          .padding(.horizontal, 12)
          .frame(minHeight: 30)
          .background(palette.accent, in: rounded(7))
          .overlay { rounded(7).strokeBorder(palette.accentEdge).allowsHitTesting(false) }
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Add a new vocabulary word or phrase")
      .accessibilityHint("Opens the vocabulary word editor")
      .accessibilityIdentifier("settings-vocabulary-add")
      .settingsSearchAnchor(.vocabularyAdd, request: visibleSearchRequest)
    }

    private var views: some View {
      VocabularyWrappingRow(spacing: 16, spreads: true) {
        tabs
        find
      }
    }

    private var tabs: some View {
      VocabularyWrappingRow(spacing: 2, lineSpacing: 2) { tabButtons }
    }

    @ViewBuilder
    private var tabButtons: some View {
      tab("Words", count: viewModel.entries.count, filter: .all)
      tab("Suggestions", count: viewModel.suggestions.count, filter: .suggestions)
    }

    private func tab(
      _ title: String, count: Int, filter: PersonalDictionarySettingsViewModel.Filter
    ) -> some View {
      let selected = viewModel.filter == filter
      return Button {
        guard viewModel.filter != filter else { return }
        viewModel.query = ""
        if !viewModel.hasUnsavedSuggestionEdit { viewModel.cancelSuggestionEdit() }
        viewModel.filter = filter
      } label: {
        HStack(spacing: 7) {
          text(title, size: 13, lineHeight: 18, weight: selected ? .medium : .regular)
            .foregroundStyle(selected ? ink.selectedPrimary : ink.secondary)
          if count > 0 {
            text("\(count)", size: 12, lineHeight: 18)
              .foregroundStyle(selected ? ink.selectedCaption : ink.caption)
          }
        }
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 10)
        .frame(minHeight: 28)
        .background(selected ? palette.selection : .clear, in: rounded(7))
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(title)
      .accessibilityValue("\(count)")
      .accessibilityAddTraits(selected ? .isSelected : [])
      .accessibilityIdentifier("settings-vocabulary-tab-\(title.lowercased())")
    }

    @ViewBuilder
    private var find: some View {
      if showsFind {
        VocabularyWrappingRow(spacing: 8) {
          searchField
          sortControl
        }
      }
    }

    private var showsFind: Bool {
      viewModel.filter == .all && !viewModel.entries.isEmpty
    }

    private var searchField: some View {
      HStack(spacing: 8) {
        NotesPanelGlyph(icon: .search, size: 13, ink: ink.secondary)
          .background(SettingsSearchProbe(identifier: "settings-vocabulary-search-magnifier"))
        TextField("Search vocabulary", text: $viewModel.query, prompt: Text(""))
          .textFieldStyle(.plain)
          .labelsHidden()
          .font(font(13))
          .foregroundStyle(ink.primary)
          .fleckEditableTextPointer()
          .overlay(alignment: .leading) {
            if viewModel.query.isEmpty {
              text("Search", size: 13, lineHeight: 18)
                .foregroundStyle(ink.caption)
                .lineLimit(1)
                .background(SettingsSearchProbe(identifier: "settings-vocabulary-search-placeholder"))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
          }
          .focused($focus, equals: .search)
          .onExitCommand { closeSearch() }
          .accessibilityLabel("Search vocabulary")
          .accessibilityValue(viewModel.query.isEmpty ? "No search" : viewModel.query)
          .accessibilityHint("Searches saved words and corrections")
          .settingsSearchAnchor(.vocabularySearch, request: visibleSearchRequest)
          .accessibilityIdentifier("settings-vocabulary-local-search-field")
        if !viewModel.query.isEmpty {
          Button {
            viewModel.query = ""
            focus = .search
          } label: {
            Image(systemName: "xmark")
              .font(.system(size: 10, weight: .semibold))
              .foregroundStyle(ink.secondary)
          }
          .buttonStyle(.plain)
          .help("Clear search")
          .accessibilityLabel("Clear vocabulary search")
          .accessibilityHint("Shows all saved entries")
        }
      }
      .padding(.horizontal, 10)
      .frame(width: 168)
      .frame(minHeight: 28)
      .overlay {
        rounded(7)
          .strokeBorder(focus == .search ? palette.fieldFocus : ink.outline, lineWidth: 1)
          .allowsHitTesting(false)
          .accessibilityHidden(true)
      }
      .background(SettingsSearchProbe(identifier: "settings-vocabulary-search-box"))
    }

    private var sortControl: some View {
      SettingsPaperMenuSelector(
        title: "Sort vocabulary",
        selection: $sortOrder,
        options: SettingsVocabularySortOrder.allCases.map { ($0, $0.paperTitle) },
        menuEdge: .trailing,
        minWidth: 92,
        minimumHeight: 28,
        sharedAnchor: sortMenuAnchor,
        contentSpacing: 6,
        style: SettingsPaperMenuSelectorStyle(
          ink: ink.rowTitle, chevronInk: ink.secondary, outline: ink.outline,
          hover: ink.buttonFill, cornerRadius: 7, pointSize: 13, horizontalPadding: 10
        )
      )
      .focusEffectDisabled()
      .focused($isSortFocused)
      .fleckNeutralControlOutline(isFocused: isSortFocused, cornerRadius: 7)
      .help("Usage reflects saved data, not live dictation.")
      .accessibilityLabel("Sort vocabulary")
      .accessibilityValue(sortOrder.rawValue)
      .background(VocabularySortPressReader(anchor: sortMenuAnchor).accessibilityHidden(true))
      .settingsSearchAnchor(.vocabularySort, request: visibleSearchRequest)
      .background(SettingsSearchProbe(identifier: "settings-vocabulary-sort-box"))
    }

    @ViewBuilder
    private var messages: some View {
      let editing = viewModel.filter == .suggestions
        ? viewModel.suggestionEdit != nil : viewModel.entryEdit != nil
      if let errorMessage = viewModel.errorMessage, !editing {
        text(errorMessage, size: 12, lineHeight: 17)
          .foregroundStyle(ink.removed)
          .padding(.horizontal, 10)
          .padding(.bottom, 8)
          .accessibilityLabel("Personal dictionary error")
          .accessibilityValue(errorMessage)
      } else if let statusMessage = viewModel.statusMessage, !editing {
        text(statusMessage, size: 12, lineHeight: 17)
          .foregroundStyle(ink.caption)
          .padding(.horizontal, 10)
          .padding(.bottom, 8)
          .accessibilityLabel("Personal dictionary status")
          .accessibilityValue(statusMessage)
      }
    }

    private var sortedEntries: [PersonalDictionaryEntry] {
      sortOrder.sorted(
        viewModel.visibleEntries,
        by: \.preferredForm,
        id: \.id,
        priority: \.isPriority,
        usage: \.usage
      )
    }

    private var sortedSuggestions: [PersonalDictionarySuggestion] {
      sortOrder.suggestionSortOrder.sorted(
        viewModel.visibleSuggestions, by: \.preferredForm, id: \.id
      )
    }

    @ViewBuilder
    private var wordList: some View {
      let entries = sortedEntries
      let edit = viewModel.entryEdit
      let editsAtTop = edit.map { edit in edit.isNew || !entries.contains { $0.id == edit.id } } ?? false
      let revision = viewModel.revision
      if entries.isEmpty, edit == nil {
        if viewModel.entries.isEmpty {
          SettingsEmptyState(
            art: .correction(heard: "cooper netties", written: "Kubernetes"),
            title: "No words yet",
            detail: "Add a name or term that dictation keeps getting wrong.",
            detailWidth: 250
          )
          .padding(.vertical, 56)
        } else {
          SettingsEmptyState(
            art: .symbol("magnifyingglass"), title: "No matches",
            detail: "Nothing for “\(viewModel.query.trimmingCharacters(in: .whitespacesAndNewlines))”.",
            actionTitle: "Clear search", actionID: "settings-vocabulary-clear-search"
          ) {
            viewModel.query = ""
            focusEditor(.search)
          }
          .padding(.vertical, 56)
        }
      } else {
        columnLabels
        LazyVStack(alignment: .leading, spacing: 0) {
          if editsAtTop { entryEditor }
          ForEach(entries) { entry in
            if edit?.id == entry.id {
              entryEditor
            } else {
              entryRow(entry, expectedRevision: revision)
            }
          }
        }
      }
    }

    @ViewBuilder
    private var suggestionList: some View {
      let suggestions = sortedSuggestions
      let revision = viewModel.revision
      if let appState {
        VocabularyLearningRows(
          appState: appState, palette: palette, dismissedCount: dismissedCount,
          reset: {
            Task { @MainActor in
              await appState.vocabularyLearning?.clearDismissed()
              await refreshLearning()
            }
          }
        )
      }
      if suggestions.isEmpty {
        SettingsEmptyState(
          art: .symbol("text.badge.checkmark"), title: "No suggestions to review",
          detail: "New suggestions appear here."
        )
        .padding(.vertical, 56)
      } else {
        columnLabels
        LazyVStack(alignment: .leading, spacing: 0) {
          ForEach(suggestions) { suggestion in
            if viewModel.suggestionEdit?.id == suggestion.id {
              suggestionEditor
            } else {
              suggestionRow(suggestion, expectedRevision: revision)
            }
          }
        }
      }
    }

    private var columnLabels: some View {
      HStack(spacing: 0) {
        text("Word", size: 12, lineHeight: 16)
          .frame(minWidth: 0, maxWidth: Self.wordColumnWidth, alignment: .leading)
        text("Replaces", size: 12, lineHeight: 16)
        Spacer(minLength: 0)
      }
      .foregroundStyle(ink.caption)
      .padding(.horizontal, 10)
      .frame(minHeight: 28)
      .accessibilityHidden(true)
    }

    private func isHoveredOrFocused(_ id: UUID) -> Bool {
      if hoveredID == id { return true }
      if case .row(id, _) = focus { return true }
      return false
    }

    private func wordRow<Actions: View>(
      id: UUID, word: String, replaces: String, isDimmed: Bool,
      highlighted: Bool, label: String, value: String, hint: String,
      open: @escaping () -> Void, @ViewBuilder actions: () -> Actions
    ) -> some View {
      let dimmed = highlighted ? ink.selectedCaption : ink.caption
      return HStack(spacing: 0) {
        Button(action: open) {
          HStack(spacing: 0) {
            text(word, size: 13.5, lineHeight: 20, weight: .medium)
              .foregroundStyle(isDimmed ? dimmed : highlighted ? ink.selectedPrimary : ink.primary)
              .lineLimit(1)
              .padding(.trailing, 8)
              .frame(minWidth: 0, maxWidth: Self.wordColumnWidth, alignment: .leading)
              .layoutPriority(1)
            text(replaces, size: 13, lineHeight: 18)
              .foregroundStyle(isDimmed ? dimmed : highlighted ? ink.selectedSecondary : ink.secondary)
              .lineLimit(1)
              .frame(maxWidth: .infinity, alignment: .leading)
          }
          .frame(maxWidth: .infinity, minHeight: 38)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .focused($focus, equals: .row(id, .row))
        .accessibilityLabel(label)
        .accessibilityValue(value)
        .accessibilityHint(hint)
        .accessibilityIdentifier("settings-vocabulary-entry-\(id.uuidString)")
        HStack(spacing: 2) { actions() }
          .fixedSize()
      }
      .padding(.horizontal, 10)
      .background(highlighted ? palette.selection : .clear, in: rounded(7))
      .contentShape(Rectangle())
      .onHover { hovering in
        if hovering {
          hoveredID = id
        } else if hoveredID == id {
          hoveredID = nil
        }
      }
      .background(SettingsSearchProbe(identifier: "settings-vocabulary-entry-frame-\(id.uuidString)"))
      .accessibilityElement(children: .contain)
    }

    private func rowButton(
      _ title: String, id: UUID, control: Control, isPrimary: Bool, reserveTitle: String? = nil,
      action: @escaping () -> Void
    ) -> some View {
      Button(action: action) {
        ZStack {
          if let reserveTitle {
            text(reserveTitle, size: 12.5, lineHeight: 18).hidden()
          }
          text(title, size: 12.5, lineHeight: 18, weight: isPrimary ? .medium : .regular)
        }
        .foregroundStyle(isPrimary ? ink.primary : ink.secondary)
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 9)
        .frame(minHeight: isPrimary ? 24 : 26)
        .background(isPrimary ? ink.buttonFill : .clear, in: rounded(6))
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .focusEffectDisabled()
      .focused($focus, equals: .row(id, control))
      .fleckNeutralControlOutline(isFocused: focus == .row(id, control), cornerRadius: 6)
    }

    private func entryRow(
      _ entry: PersonalDictionaryEntry, expectedRevision: UInt64
    ) -> some View {
      let hoveredOrFocused = isHoveredOrFocused(entry.id)
      let showsActions = hoveredOrFocused || copiedID == entry.id
      var value = entry.aliases.isEmpty
        ? ["Preferred form \(entry.preferredForm)"]
        : [
          "Misheard spellings \(entry.aliases.joined(separator: ", "))",
          "Desired spelling \(entry.preferredForm)",
        ]
      value.append(entry.isEnabled ? "Enabled" : "Disabled")
      if entry.isPriority { value.append("Starred") }
      var replaces = entry.aliases.joined(separator: ", ")
      if entry.aliases.contains(where: { learnedSpellings.contains(.init(entryID: entry.id, alias: $0)) }) {
        value.append("Learned from your edits")
        replaces += " · Learned from your edits"
      }
      let edit = { viewModel.beginEditingEntry(entry) }
      let copy = { self.copy(entry) }
      let star = {
        _ = Task { @MainActor in
          await viewModel.setPriority(
            !entry.isPriority, id: entry.id, expectedRevision: expectedRevision
          )
        }
      }
      let toggle = {
        _ = Task { @MainActor in
          await viewModel.setEnabled(
            !entry.isEnabled, id: entry.id, expectedRevision: expectedRevision
          )
        }
      }
      return wordRow(
        id: entry.id, word: entry.preferredForm,
        replaces: replaces,
        isDimmed: !entry.isEnabled, highlighted: showsActions,
        label: "Edit \(entry.preferredForm)", value: value.joined(separator: ", "),
        hint: "Opens this dictionary entry for editing",
        open: edit
      ) {
        entryStar(entry, isVisible: entry.isPriority || hoveredOrFocused, highlighted: showsActions, action: star)
        HStack(spacing: 2) {
          rowButton(
            copiedID == entry.id ? "Copied" : "Copy", id: entry.id, control: .copy,
            isPrimary: false, reserveTitle: "Copied", action: copy
          )
          .accessibilityLabel("Copy \(entry.preferredForm)")
          .accessibilityHint("Copies the saved spelling")
          .accessibilityIdentifier("settings-vocabulary-entry-copy-\(entry.id.uuidString)")
          rowButton("Edit", id: entry.id, control: .primary, isPrimary: true, action: edit)
            .accessibilityLabel("Edit \(entry.preferredForm)")
            .background(SettingsSearchProbe(identifier: "settings-vocabulary-edit-frame-\(entry.id.uuidString)"))
        }
        .opacity(showsActions ? 1 : 0)
        .allowsHitTesting(showsActions)
        .disabled(!showsActions)
        .accessibilityHidden(!showsActions)
      }
      .contextMenu {
        Button(entry.isPriority ? "Unstar" : "Star", action: star)
        Button("Copy", action: copy)
        Button(entry.isEnabled ? "Disable" : "Enable") { toggle() }
        Button("Edit", action: edit)
        Button("Delete", role: .destructive) {
          viewModel.requestEntryDeletion(entry, expectedRevision: expectedRevision)
        }
      }
      .accessibilityAction(named: entry.isPriority ? "Unstar" : "Star", star)
      .accessibilityAction(named: entry.isEnabled ? "Disable" : "Enable", toggle)
    }

    private func entryStar(
      _ entry: PersonalDictionaryEntry, isVisible: Bool, highlighted: Bool, action: @escaping () -> Void
    ) -> some View {
      let target = Focus.row(entry.id, .star)
      let title = entry.isPriority ? "Unstar" : "Star"
      return ZStack {
        if isVisible {
          Button(action: action) {
            VocabularyStar(isFilled: entry.isPriority, size: 12, ink: starInk(
              filled: entry.isPriority, on: highlighted ? palette.selection : SettingsPaperStyle.window(theme),
              fallback: highlighted && theme.customColorRoles.contains(.selectionText) ? ink.selectedSecondary : ink.secondary))
              .background(SettingsSearchProbe(identifier: "settings-vocabulary-entry-star-\(entry.id.uuidString)"))
              .frame(width: 28, height: 28)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .focusEffectDisabled()
          .focused($focus, equals: target)
          .fleckNeutralControlOutline(isFocused: focus == target, cornerRadius: 6)
          .help(title)
          .accessibilityLabel("\(title) \(entry.preferredForm)")
        }
      }
      .frame(width: 28, height: 28)
    }

    private func starInk(filled: Bool, on surface: Color, fallback: Color) -> Color {
      guard filled, theme.customColorRoles.contains(.accent) else { return fallback }
      return Color(nsColor: FleckColorContrast.accessibleForeground(
        theme.nsColor(.accent), against: NSColor(surface), minimumContrast: theme.increasedContrast ? 7 : 4.5
      ))
    }

    private func suggestionRow(
      _ suggestion: PersonalDictionarySuggestion, expectedRevision: UInt64
    ) -> some View {
      let add = {
        _ = Task { @MainActor in
          await viewModel.approveSuggestion(id: suggestion.id, expectedRevision: expectedRevision)
        }
      }
      let dismiss = {
        _ = Task { @MainActor in
          await viewModel.dismissSuggestion(id: suggestion.id, expectedRevision: expectedRevision)
        }
      }
      let edit = { viewModel.beginEditingSuggestion(suggestion) }
      let replaces = suggestion.observedForms.joined(separator: ", ")
      return wordRow(
        id: suggestion.id, word: suggestion.preferredForm, replaces: replaces,
        isDimmed: false, highlighted: isHoveredOrFocused(suggestion.id),
        label: "Edit and approve \(suggestion.preferredForm)",
        value: replaces.isEmpty ? "Preferred spelling" : "Replaces \(replaces)",
        hint: "Reviews the preferred form and aliases before adding",
        open: edit
      ) {
        rowButton("Dismiss", id: suggestion.id, control: .secondary, isPrimary: false, action: dismiss)
          .accessibilityLabel("Dismiss \(suggestion.preferredForm)")
          .accessibilityHint("Removes this pending suggestion")
        rowButton("Add", id: suggestion.id, control: .primary, isPrimary: true, action: add)
          .accessibilityLabel("Approve \(suggestion.preferredForm)")
          .accessibilityHint("Adds this suggestion to the dictionary")
      }
      .contextMenu {
        Button("Add", action: add)
        Button("Edit and Add", action: edit)
        Button("Dismiss", role: .destructive, action: dismiss)
      }
    }

    @ViewBuilder
    private var entryEditor: some View {
      if let edit = viewModel.entryEdit {
        editor(
          word: Binding(
            get: { viewModel.entryEditPreferredForm },
            set: { viewModel.entryEditPreferredForm = $0 }
          ),
          replaces: Binding(
            get: { viewModel.entryEditAliases },
            set: { viewModel.entryEditAliases = $0 }
          ),
          saveTitle: "Save",
          messageName: "Word edit",
          isBusy: viewModel.isEntryEditMutationInFlight,
          cancel: { viewModel.cancelEntryEdit() },
          save: { Task { @MainActor in await viewModel.submitEntryEdit() } },
          details: { correctionDetails(entryID: edit.id) }
        ) {
          Button {
            viewModel.entryEditIsPriority.toggle()
          } label: {
            HStack(spacing: 7) {
              VocabularyStar(isFilled: edit.isPriority, size: 14, ink: starInk(
                filled: edit.isPriority, on: palette.editorSurface, fallback: ink.secondary))
              text(edit.isPriority ? "Unstar" : "Star", size: 12.5, lineHeight: 18)
                .foregroundStyle(ink.secondary)
            }
            .fixedSize()
            .padding(.trailing, 10)
            .frame(minHeight: 26)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("settings-vocabulary-editor-star")
          if !edit.isNew, let entry = viewModel.entries.first(where: { $0.id == edit.id }) {
            Button {
              viewModel.requestEntryDeletion(entry, expectedRevision: viewModel.revision)
            } label: {
              text("Delete", size: 12.5, lineHeight: 18)
                .foregroundStyle(ink.removed)
                .fixedSize()
                .frame(minHeight: 26)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Delete \(entry.preferredForm)")
            .accessibilityHint("Asks for confirmation before deleting this entry")
            .accessibilityIdentifier("settings-vocabulary-editor-delete")
          }
        }
      }
    }

    private var suggestionEditor: some View {
      editor(
        word: Binding(
          get: { viewModel.suggestionEditPreferredForm },
          set: { viewModel.suggestionEditPreferredForm = $0 }
        ),
        replaces: Binding(
          get: { viewModel.suggestionEditAliases },
          set: { viewModel.suggestionEditAliases = $0 }
        ),
        saveTitle: "Add",
        messageName: "Suggestion edit",
        isBusy: false,
        cancel: { viewModel.cancelSuggestionEdit() },
        save: { Task { @MainActor in await viewModel.submitSuggestionEdit() } },
        details: { EmptyView() }
      ) {
        EmptyView()
      }
    }

    @ViewBuilder
    private func correctionDetails(entryID: UUID) -> some View {
      let spellings = viewModel.entryEditSpellings
      let edit = viewModel.entryEdit
      let cautious = spellings.filter { spelling in
        let key = VocabularyLearnedSpelling(entryID: entryID, alias: spelling)
        return edit?.initialAliasKeys.contains(key.alias) == true
          && (learnedSpellings.contains(key) || (edit?.origin == .suggested && !typedSpellings.contains(key)))
      }
      if !spellings.isEmpty {
        let caption = cautious.isEmpty
          ? "Fleck always changes these to your word, even if they're real words."
          : cautious.count == spellings.count
            ? "Learned suggestions may be left unchanged."
            : "Fleck always changes the replacements you type. Learned suggestions may be left unchanged."
        text(caption, size: 12, lineHeight: 16)
        .foregroundStyle(ink.caption)
        .fixedSize(horizontal: false, vertical: true)
      }
      let learned = cautious.filter { learnedSpellings.contains(.init(entryID: entryID, alias: $0)) }
      if !learned.isEmpty {
        VStack(spacing: 6) {
          ForEach(learned, id: \.self) { spelling in
            HStack(spacing: 8) {
              VStack(alignment: .leading, spacing: 2) {
                text(spelling, size: 13, lineHeight: 18)
                  .foregroundStyle(ink.primary)
                text("Learned from your edit", size: 12, lineHeight: 16)
                  .foregroundStyle(ink.secondary)
              }
              .fixedSize(horizontal: false, vertical: true)
              Spacer(minLength: 0)
              VocabularyQuietButton(title: "Remove", palette: palette) {
                viewModel.removeEntryEditSpelling(spelling)
              }
              .accessibilityLabel("Remove \(spelling)")
              .accessibilityHint("Keeps the word and stops replacing this spelling")
            }
          }
        }
      }
    }

    private func editor<Details: View, Leading: View>(
      word: Binding<String>, replaces: Binding<String>, saveTitle: String, messageName: String,
      isBusy: Bool,
      cancel: @escaping () -> Void, save: @escaping () -> Void,
      @ViewBuilder details: () -> Details,
      @ViewBuilder leading: () -> Leading
    ) -> some View {
      let canSave = !isBusy
        && !word.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      let submit = { if canSave { save() } }
      return VStack(alignment: .leading, spacing: 14) {
        HStack(alignment: .top, spacing: 12) {
          editorField(
            "Word", help: "The spelling Fleck should use", text: word, focused: .word,
            submit: submit, cancel: cancel
          )
          .frame(width: 186)
          editorField(
            "Replaces", help: "What Fleck hears, separated by commas", text: replaces,
            focused: .replaces, submit: submit, cancel: cancel
          )
        }
        details()
        if let message = viewModel.errorMessage ?? viewModel.statusMessage {
          text(message, size: 12, lineHeight: 16)
            .foregroundStyle(viewModel.errorMessage == nil ? ink.caption : ink.removed)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel("\(messageName) \(viewModel.errorMessage == nil ? "status" : "error")")
            .accessibilityValue(message)
            .accessibilityIdentifier("settings-vocabulary-editor-message")
        }
        HStack(spacing: 4) {
          HStack(spacing: 4) { leading() }
          Spacer(minLength: 0)
          Button(action: cancel) {
            text("Cancel", size: 12.5, lineHeight: 18)
              .foregroundStyle(ink.secondary)
              .fixedSize()
              .padding(.horizontal, 9)
              .frame(minHeight: 26)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .disabled(isBusy)
          .accessibilityIdentifier("settings-vocabulary-editor-cancel")
          Button(action: submit) {
            text(saveTitle, size: 12.5, lineHeight: 18, weight: .medium)
              .foregroundStyle(palette.accentInk)
              .fixedSize()
              .padding(.horizontal, 11)
              .frame(minHeight: 26)
              .background(palette.accent, in: rounded(6))
              .overlay { rounded(6).strokeBorder(palette.accentEdge).allowsHitTesting(false) }
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .disabled(!canSave)
          .opacity(canSave ? 1 : 0.55)
          .accessibilityIdentifier("settings-vocabulary-editor-save")
        }
      }
      .padding(EdgeInsets(top: 14, leading: 12, bottom: 12, trailing: 12))
      .background(palette.editorSurface, in: rounded(9))
      .onExitCommand(perform: cancel)
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("settings-vocabulary-editor")
      .id(Self.editorScrollID)
    }

    private func editorField(
      _ title: String, help: String, text value: Binding<String>, focused: Focus,
      submit: @escaping () -> Void, cancel: @escaping () -> Void
    ) -> some View {
      VStack(alignment: .leading, spacing: 6) {
        text(title, size: 12.5, lineHeight: 16)
          .foregroundStyle(ink.secondary)
          .accessibilityHidden(true)
        TextField(title, text: value, prompt: Text(""))
          .textFieldStyle(.plain)
          .labelsHidden()
          .font(font(13.5))
          .foregroundStyle(ink.primary)
          .fleckEditableTextPointer()
          .focused($focus, equals: focused)
          .onSubmit(submit)
          .onExitCommand(perform: cancel)
          .accessibilityLabel(title)
          .accessibilityHint(help)
          .accessibilityIdentifier("settings-vocabulary-editor-\(title.lowercased())")
          .padding(.horizontal, 11)
          .frame(minHeight: 32)
          .background(palette.fieldSurface, in: rounded(7))
          .overlay {
            rounded(7)
              .strokeBorder(focus == focused ? palette.fieldFocus : palette.fieldOutline, lineWidth: 1)
              .allowsHitTesting(false)
              .accessibilityHidden(true)
          }
        text(help, size: 12, lineHeight: 16)
          .foregroundStyle(ink.caption)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityHidden(true)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func rounded(_ radius: CGFloat) -> RoundedRectangle {
      RoundedRectangle(cornerRadius: radius, style: .circular)
    }

    private func font(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
      uiFont.font(size: SettingsPaperStyle.scaled(size, for: dynamicTypeSize), weight: weight)
    }

    private func text(
      _ value: String, size: CGFloat, lineHeight: CGFloat, weight: Font.Weight = .regular
    ) -> some View {
      Text(value)
        .font(font(size, weight: weight))
        .frame(minHeight: SettingsPaperStyle.scaled(lineHeight, for: dynamicTypeSize))
        .raisedSmallText(size <= 12.5)
    }

    private var learningChanges: AnyPublisher<Void, Never> {
      appState?.vocabularyLearning?.objectWillChange.eraseToAnyPublisher()
        ?? Empty().eraseToAnyPublisher()
    }

    private func refreshLearning() async {
      guard let learning = appState?.vocabularyLearning else { return }
      dismissedCount = await learning.dismissedCount()
      let policy = await learning.replacementPolicy()
      learnedSpellings = policy.learned
      typedSpellings = policy.typed
    }

    private func beginAdding() {
      guard !viewModel.hasUnsavedSuggestionEdit else {
        viewModel.filter = .suggestions
        viewModel.query = ""
        return viewModel.remindAboutUnsavedEdit()
      }
      viewModel.cancelSuggestionEdit()
      viewModel.filter = .all
      viewModel.query = ""
      viewModel.beginAddingEntry()
    }

    private func focusEditor(_ target: Focus) {
      Task { @MainActor in
        await Task.yield()
        focus = target
        try? await Task.sleep(for: .milliseconds(50))
        pageScroll?.scrollTo(Self.editorScrollID)
        guard focus == target,
          let editor = hostWindow.window?.firstResponder as? NSTextView, editor.isFieldEditor
        else { return }
        editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
      }
    }

    private func copy(_ entry: PersonalDictionaryEntry) {
      let pasteboard = NSPasteboard.general
      pasteboard.clearContents()
      guard pasteboard.setString(entry.preferredForm, forType: .string) else { return }
      copiedID = entry.id
      NSAccessibility.post(
        element: NSApplication.shared,
        notification: .announcementRequested,
        userInfo: [
          .announcement: "Copied \(entry.preferredForm)",
          .priority: NSAccessibilityPriorityLevel.medium.rawValue,
        ]
      )
      Task { @MainActor in
        try? await Task.sleep(for: .seconds(1.5))
        if copiedID == entry.id { copiedID = nil }
      }
    }

    private func refresh() {
      Task { @MainActor in await viewModel.refresh() }
    }

    private var searchShortcut: some View {
      Button("Search vocabulary") {
        guard !hasModalPresentation, showsFind, !isSettingsSearchFieldFocused else { return }
        focus = .search
      }
      .keyboardShortcut("f", modifiers: .command)
      .opacity(0)
      .frame(width: 0, height: 0)
      .accessibilityHidden(true)
    }

    private func closeSearch() {
      if viewModel.query.isEmpty {
        focus = nil
      } else {
        viewModel.query = ""
      }
    }

    private var hasModalPresentation: Bool {
      viewModel.pendingEntryDeletion != nil
        || viewModel.isEntryDeletionInFlight
        || viewModel.isImportPreviewPresented
        || showsImporter
        || showsDictionaryExporter
        || showsCSVExporter
    }

    private var isSettingsSearchFieldFocused: Bool {
      guard let window = NSApp.keyWindow,
        let searchField = settingsSearchField(in: window.contentView)
      else { return false }
      if window.firstResponder === searchField { return true }
      guard let fieldEditor = searchField.currentEditor() else { return false }
      return window.firstResponder === fieldEditor
    }

    private func settingsSearchField(in view: NSView?) -> NSSearchField? {
      guard let view else { return nil }
      if let searchField = view as? NSSearchField,
        searchField.accessibilityIdentifier() == "settings-search-field"
      {
        return searchField
      }
      for subview in view.subviews {
        if let searchField = settingsSearchField(in: subview) {
          return searchField
        }
      }
      return nil
    }

    private var visibleSearchRequest: SettingsSearchRequest? {
      guard isViewPresent,
        selectedSection == .vocabulary,
        !hasModalPresentation,
        searchRequest?.id == pageScrollReadyRequestID
      else { return nil }
      return searchRequest
    }

    private var transferSearchTarget: SettingsSearchTarget {
      guard let anchor = searchRequest?.anchor, anchor.opensVocabularyTransferMenu else {
        return .vocabularyTransfer
      }
      return anchor
    }

    private func revealSearchTarget() {
      guard let request = visibleSearchRequest else { return }
      switch request.anchor {
      case .vocabularySearch, .vocabularySort:
        viewModel.query = ""
        viewModel.filter = .all
        if request.anchor == .vocabularySearch, showsFind { focusEditor(.search) }
      case _ where request.anchor.opensVocabularyTransferMenu:
        presentTransferMenu()
      default:
        break
      }
    }

    private func presentTransferMenu() {
      guard isViewPresent, selectedSection == .vocabulary, !hasModalPresentation else { return }
      let items = [
        NotesCascadeItem(
          "Import Vocabulary…", help: "Preview entries before importing"
        ) {
          showsImporter = true
        },
        NotesCascadeItem(
          "Export Vocabulary Backup…", help: "Includes saved entries and pending suggestions"
        ) {
          exportVocabularyBackup()
        },
        NotesCascadeItem(
          "Export Visible Entries as CSV…", help: "A CSV can’t restore your full vocabulary"
        ) {
          exportVocabularyCSV()
        },
      ]
      transferMenu.present(items, title: "Import or export", rightAligned: true) {
        isViewPresent && selectedSection == .vocabulary && !hasModalPresentation
      }
    }

    private func exportVocabularyBackup() {
      Task { @MainActor in
        await viewModel.prepareCanonicalExport()
        showsDictionaryExporter = viewModel.canonicalExportData != nil
      }
    }

    private func exportVocabularyCSV() {
      Task { @MainActor in
        await viewModel.prepareCSVExport()
        showsCSVExporter = viewModel.csvExportData != nil
      }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
      switch result {
      case .success(let urls):
        guard let url = urls.first else { return }
        guard url.startAccessingSecurityScopedResource() else {
          viewModel.handleFileOperationFailure(CocoaError(.fileReadNoPermission))
          return
        }
        defer { url.stopAccessingSecurityScopedResource() }
        do {
          let fileSize = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
          guard let fileSize, fileSize <= maximumTransferBytes else {
            throw PersonalDictionaryStoreError.fileTooLarge
          }
          let data = try Data(contentsOf: url, options: .mappedIfSafe)
          guard data.count <= maximumTransferBytes else {
            throw PersonalDictionaryStoreError.fileTooLarge
          }
          Task { @MainActor in await viewModel.previewCanonicalImport(data) }
        } catch {
          viewModel.handleFileOperationFailure(error)
        }
      case .failure(let error):
        viewModel.handleFileOperationFailure(error)
      }
    }

    private func handleFileCompletion(_ result: Result<URL, Error>) {
      if case .failure(let error) = result {
        viewModel.handleFileOperationFailure(error)
      }
    }
  }

  private struct VocabularyQuietButton: View {
    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let title: String
    let palette: VocabularyPalette
    let action: () -> Void

    var body: some View {
      Button(action: action) {
        Text(title)
          .font(uiFont.font(size: SettingsPaperStyle.scaled(12.5, for: dynamicTypeSize), weight: .medium))
          .raisedSmallText()
          .foregroundStyle(palette.shared.primary)
          .lineLimit(1)
          .fixedSize()
          .padding(.horizontal, 9)
          .frame(minHeight: 24)
          .background(palette.shared.buttonFill, in: RoundedRectangle(cornerRadius: 6, style: .circular))
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
    }
  }

  private struct VocabularyLearningRows: View {
    @ObservedObject var appState: AppState
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let palette: VocabularyPalette
    let dismissedCount: Int
    let reset: () -> Void

    private static let title = "Suggest words from my edits"

    var body: some View {
      let isOn = appState.preferences.suggestVocabularyFromEdits
      VStack(spacing: 0) {
        row(
          Self.title,
          detail: isOn
            ? "When you fix a dictated word, Fleck asks to add it. Stays on this Mac."
            : "Fleck stops looking for fixes. Words you added stay."
        ) {
          Toggle(Self.title, isOn: Binding(
            get: { appState.preferences.suggestVocabularyFromEdits },
            set: { value in appState.updatePreferences { $0.suggestVocabularyFromEdits = value } }
          ))
          .labelsHidden()
          .toggleStyle(.switch)
          .controlSize(.small)
          .tint(SettingsPaperStyle.switchTint(theme))
          .accessibilityIdentifier("settings-vocabulary-suggestions-switch")
        }
        if dismissedCount > 0 {
          row(
            "Dismissed suggestions",
            detail: "Fleck won’t ask about \(dismissedCount) \(dismissedCount == 1 ? "pair" : "pairs")."
          ) {
            VocabularyQuietButton(title: "Reset all", palette: palette, action: reset)
              .accessibilityLabel("Reset all dismissed suggestions")
          }
        }
      }
      .padding(.bottom, 6)
    }

    private func row(
      _ title: String, detail: String, @ViewBuilder control: () -> some View
    ) -> some View {
      HStack(spacing: 16) {
        VStack(alignment: .leading, spacing: 2) {
          line(title, size: 13.5, lineHeight: 20, weight: .medium)
            .foregroundStyle(palette.shared.primary)
          line(detail, size: 12.5, lineHeight: 16)
            .foregroundStyle(palette.shared.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 0)
        control()
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 8)
    }

    private func line(
      _ value: String, size: CGFloat, lineHeight: CGFloat, weight: Font.Weight = .regular
    ) -> some View {
      Text(value)
        .font(uiFont.font(size: SettingsPaperStyle.scaled(size, for: dynamicTypeSize), weight: weight))
        .frame(minHeight: SettingsPaperStyle.scaled(lineHeight, for: dynamicTypeSize))
        .raisedSmallText(size <= 12.5)
    }
  }

  private struct VocabularyStar: View {
    let isFilled: Bool
    let size: CGFloat
    let ink: Color

    private static let outline: Path = {
      var path = Path()
      let points = [
        (12, 2.5), (14.9, 8.5), (21.5, 9.4), (16.7, 14), (17.9, 20.5), (12, 17.4),
        (6.1, 20.5), (7.3, 14), (2.5, 9.4), (9.1, 8.5),
      ]
      path.move(to: CGPoint(x: points[0].0, y: points[0].1))
      for point in points.dropFirst() { path.addLine(to: CGPoint(x: point.0, y: point.1)) }
      path.closeSubpath()
      return path
    }()

    var body: some View {
      let shape = Self.outline.applying(CGAffineTransform(scaleX: size / 24, y: size / 24))
      shape
        .stroke(ink, style: StrokeStyle(lineWidth: 1.8 * size / 24, lineCap: .round, lineJoin: .round))
        .background { if isFilled { shape.fill(ink) } }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
  }

  private struct VocabularyWrappingRow: Layout {
    let spacing: CGFloat
    var lineSpacing: CGFloat = 8
    var alignsTop = false
    var spreads = false

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
      let content = frames(width: proposal.width, subviews: subviews)
        .reduce(CGRect.zero) { $0.union($1) }
      let proposed = proposal.width.flatMap { $0.isFinite ? $0 : nil }
      return CGSize(width: spreads ? proposed ?? content.width : content.width, height: content.height)
    }

    func placeSubviews(
      in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
      for (subview, frame) in zip(subviews, frames(width: bounds.width, subviews: subviews)) {
        subview.place(
          at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
          proposal: ProposedViewSize(frame.size)
        )
      }
    }

    private func frames(width: CGFloat?, subviews: Subviews) -> [CGRect] {
      let ideal = subviews.map { $0.sizeThatFits(.unspecified) }
      let needed = ideal.map(\.width).reduce(0, +) + spacing * CGFloat(max(0, ideal.count - 1))
      let available = width.flatMap { $0.isFinite ? $0 : nil } ?? needed
      var offset: CGFloat = 0
      guard needed <= available + 0.5 else {
        return subviews.map { subview in
          let size = subview.sizeThatFits(ProposedViewSize(width: available, height: nil))
          defer { offset += size.height + lineSpacing }
          return CGRect(origin: CGPoint(x: 0, y: offset), size: size)
        }
      }
      let height = ideal.map(\.height).max() ?? 0
      return ideal.enumerated().map { index, size in
        var size = size
        if spreads, index == 0 { size.width += available - needed }
        let isTrailing = spreads && index > 0 && index == ideal.count - 1
        let origin = CGPoint(
          x: isTrailing ? available - size.width : offset,
          y: alignsTop ? 0 : (height - size.height) / 2
        )
        offset += size.width + spacing
        return CGRect(origin: origin, size: size)
      }
    }
  }

  private struct VocabularySortPressReader: NSViewRepresentable {
    let anchor: SettingsDropdownAnchor

    final class Reader: NSView {
      weak var anchor: SettingsDropdownAnchor?
      private var monitor: Any?

      override func hitTest(_ point: NSPoint) -> NSView? { nil }

      override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let monitor {
          NSEvent.removeMonitor(monitor)
          self.monitor = nil
        }
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
          let location = event.locationInWindow
          let windowNumber = event.windowNumber
          MainActor.assumeIsolated { self?.remember(at: location, windowNumber: windowNumber) }
          return event
        }
      }

      private func remember(at location: NSPoint, windowNumber: Int) {
        guard let window, window.windowNumber == windowNumber else { return }
        anchor?.rememberFieldForPress(nil)
        guard bounds.contains(convert(location, from: nil)),
          let editor = window.firstResponder as? NSTextView, editor.isFieldEditor,
          let field = editor.delegate as? NSTextField, field.currentEditor() === editor
        else { return }
        anchor?.rememberFieldForPress(field, selection: editor.selectedRange())
      }
    }

    func makeNSView(context: Context) -> Reader {
      let view = Reader()
      view.anchor = anchor
      return view
    }

    func updateNSView(_ view: Reader, context: Context) {
      view.anchor = anchor
    }
  }

  private final class VocabularyHostWindow {
    weak var window: NSWindow?
  }

  private struct VocabularyWindowKeyObserver: NSViewRepresentable {
    let hostWindow: VocabularyHostWindow
    let onBecomeKey: () -> Void

    final class Observer: NSView {
      var onBecomeKey: () -> Void = {}
      var hostWindow: VocabularyHostWindow?
      private var observation: NSObjectProtocol?

      override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        hostWindow?.window = window
        if let observation { NotificationCenter.default.removeObserver(observation) }
        observation = window.map { window in
          NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main
          ) { [weak self] _ in
            MainActor.assumeIsolated { self?.onBecomeKey() }
          }
        }
      }

      override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Observer {
      let view = Observer()
      view.onBecomeKey = onBecomeKey
      view.hostWindow = hostWindow
      return view
    }

    func updateNSView(_ view: Observer, context: Context) {
      view.onBecomeKey = onBecomeKey
    }
  }

  private struct PersonalDictionaryImportPreviewSheet: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    @ObservedObject var viewModel: PersonalDictionarySettingsViewModel
    @State private var omissionPreview: PersonalDictionaryImportPreview?

    var body: some View {
      VStack(alignment: .leading, spacing: 12) {
        Text("Review Dictionary Import")
          .fleckUIFont(.title2, weight: .semibold)
        if let errorMessage = viewModel.errorMessage {
          Label(errorMessage, systemImage: "exclamationmark.triangle")
            .foregroundStyle(theme.color(.error))
            .fleckUIFont(.caption)
            .accessibilityLabel("Dictionary import error")
            .accessibilityValue(errorMessage)
        } else if let statusMessage = viewModel.statusMessage {
          Label(statusMessage, systemImage: "info.circle")
            .foregroundStyle(theme.color(.caption))
            .fleckUIFont(.caption)
            .accessibilityLabel("Dictionary import status")
            .accessibilityValue(statusMessage)
        }
        if let preview = viewModel.importPreview {
          HStack {
            LabeledContent("Source", value: String(preview.sourceRevision))
            LabeledContent("Local", value: String(preview.expectedLocalRevision))
            LabeledContent("Target", value: String(preview.checkedTargetRevision))
          }
          .accessibilityElement(children: .contain)

          List {
            if viewModel.importPreviewRows.isEmpty {
              Text("No dictionary changes.")
                .foregroundStyle(theme.color(.textSecondary))
            } else {
              ForEach(viewModel.importPreviewRows) { row in
                LabeledContent {
                  VStack(alignment: .trailing, spacing: 2) {
                    Text(row.title)
                    if let detail = row.detail {
                      Text(detail).fleckUIFont(.caption).foregroundStyle(theme.color(.caption))
                    }
                  }
                } label: {
                  Text("\(row.action.rawValue) \(row.kind.rawValue)")
                }
                .accessibilityLabel(row.accessibilityImportLabel)
                .accessibilityValue(row.detail ?? "No alternate forms")
                .accessibilityHint("Dictionary import preview row")
              }
            }
            ForEach(viewModel.importConflictRows) { conflict in
              LabeledContent(conflict.code, value: String(conflict.count))
                .accessibilityLabel("Compiler conflict \(conflict.code)")
                .accessibilityValue("\(conflict.count)")
                .accessibilityHint("Existing conflict code and count")
            }
          }
        }

        HStack {
          Spacer()
          Button("Cancel") { viewModel.cancelImportPreview() }
            .focusable()
            .accessibilityLabel("Cancel dictionary import")
            .accessibilityHint("Closes the preview without changing the dictionary")
          Button("Confirm Import") {
            guard let preview = viewModel.importPreview else { return }
            if viewModel.importRequiresOmissionConfirmation {
              omissionPreview = preview
            } else {
              Task { @MainActor in await viewModel.confirmCanonicalImport(preview) }
            }
          }
          .focusable()
          .buttonStyle(.borderedProminent)
          .keyboardShortcut(.defaultAction)
          .disabled(!viewModel.canConfirmImport)
          .accessibilityLabel("Confirm dictionary import")
          .accessibilityValue(viewModel.canConfirmImport ? "Available" : "No changes")
          .accessibilityHint("Applies the reviewed dictionary changes")
        }
      }
      .frame(minWidth: 620, minHeight: 420)
      .padding()
      .confirmationDialog(
        "Import omits local dictionary content",
        isPresented: Binding(
          get: { omissionPreview != nil },
          set: { if !$0 { omissionPreview = nil } }
        ),
        presenting: omissionPreview
      ) { preview in
        Button("Import and Omit", role: .destructive) {
          Task { @MainActor in await viewModel.confirmCanonicalImport(preview) }
        }
        Button("Cancel", role: .cancel) {}
      } message: { _ in
        Text("The reviewed omitted entries and suggestions will be removed.")
      }
    }
  }

  private struct PersonalDictionaryTransferDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.fleckDictionary, .commaSeparatedText] }
    let data: Data

    init(data: Data) {
      self.data = data
    }

    init(configuration: ReadConfiguration) throws {
      data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
      FileWrapper(regularFileWithContents: data)
    }
  }

  private extension UTType {
    static let fleckDictionary =
      UTType(filenameExtension: "fleckdict", conformingTo: .json)
      ?? UTType(
        exportedAs: "com.harryjin.fleck.personal-dictionary",
        conformingTo: .json
      )
  }
#endif
