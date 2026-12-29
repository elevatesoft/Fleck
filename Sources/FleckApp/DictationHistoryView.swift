#if os(macOS)
  import AppKit
  import AVFAudio
  import SwiftUI
  import FleckCore
  import UniformTypeIdentifiers

  enum DictationHistoryConfirmation: Equatable {
    case clear
    case delete(UUID)
  }

  @MainActor
  final class DictationHistoryController: ObservableObject {
    typealias LoadOperation = @Sendable () async throws -> [DictationHistoryRecord]
    typealias SaveOperation = @Sendable (DictationHistoryRecord) async throws -> Void
    typealias DeleteOperation = @Sendable (UUID) async throws -> Void
    typealias ClearOperation = @Sendable () async throws -> Void

    @Published private(set) var records: [DictationHistoryRecord]
    @Published private(set) var temporaryRecoveryRecord: DictationHistoryRecord?
    @Published private(set) var pendingRecords: [DictationHistoryRecord] = []
    private(set) var pendingExportReasons: [UUID: PendingDictationExportReason] = [:]
    @Published var errorMessage: String?
    @Published private(set) var generation = 0

    private let loadOperation: LoadOperation
    private let saveOperation: SaveOperation
    private let deleteOperation: DeleteOperation
    private let clearOperation: ClearOperation
    private var writeTail: Task<Void, Never>?
    private var temporaryRecording: UntranscribedDictationRecording?
    private var pendingRecording: (@MainActor (UUID) async -> UntranscribedDictationRecording?)?
    private var pendingRawRecording: (@MainActor (UUID) async -> Data?)?
    private var discardPending: (@MainActor (UUID) async -> Bool)?
    private var discardAllPending: (@MainActor () async -> Void)?

    var visibleRecords: [DictationHistoryRecord] {
      if temporaryRecoveryRecord == nil, pendingRecords.isEmpty { return records }
      let pending = (temporaryRecoveryRecord.map { [$0] } ?? []) + pendingRecords
      let pendingIDs = Set(pending.map(\.id))
      let transcripts = Dictionary(
        records.lazy.filter { pendingIDs.contains($0.id) && !$0.rawTranscript.isEmpty }
          .map { ($0.id, $0) },
        uniquingKeysWith: { first, _ in first }
      )
      return pending.map { transcripts[$0.id] ?? $0 }
        + records.filter { !pendingIDs.contains($0.id) }
    }

    init(
      records: [DictationHistoryRecord] = [],
      load: @escaping LoadOperation,
      save: @escaping SaveOperation,
      delete: @escaping DeleteOperation,
      clear: @escaping ClearOperation
    ) {
      self.records = records
      loadOperation = load
      saveOperation = save
      deleteOperation = delete
      clearOperation = clear
    }

    convenience init(store: DictationHistoryStore) {
      self.init(
        load: { try await store.list() },
        save: { try await store.save($0) },
        delete: { try await store.delete(id: $0) },
        clear: { try await store.clear() }
      )
    }

    func configurePendingRecordings(
      recording: @escaping @MainActor (UUID) async -> UntranscribedDictationRecording?,
      rawRecording: @escaping @MainActor (UUID) async -> Data? = { _ in nil },
      discard: @escaping @MainActor (UUID) async -> Bool,
      discardAll: @escaping @MainActor () async -> Void
    ) {
      pendingRecording = recording
      pendingRawRecording = rawRecording
      discardPending = discard
      discardAllPending = discardAll
    }

    func setPendingDictations(_ entries: [PendingDictation]) {
      pendingExportReasons = Dictionary(uniqueKeysWithValues: entries.compactMap { entry in
        entry.exportReason.map { (entry.id, $0) }
      })
      pendingRecords = entries.reversed().map { entry in
        DictationHistoryRecord(
          id: entry.id,
          mode: entry.automaticallyFiles ? .smartCapture : .focused,
          engine: .enhancedLocal,
          startedAt: entry.capturedAt,
          completedAt: entry.capturedAt,
          rawTranscript: "",
          cleanupOutcome: .failed,
          insertionOutcome: .unsaved
        )
      }
    }

    func canExportRecording(_ id: UUID) -> Bool {
      temporaryRecoveryRecord?.id == id || pendingRecords.contains { $0.id == id }
    }

    func load() async {
      await enqueue {
        do {
          self.records = try await self.loadOperation()
          self.errorMessage = nil
        } catch {
          self.errorMessage = "Could not load dictation history: \(error.localizedDescription)"
        }
      }
    }

    @discardableResult
    func save(_ record: DictationHistoryRecord) async -> Bool {
      var saved = false
      await enqueue {
        let previous = self.records
        self.records.removeAll { $0.id == record.id }
        self.records.append(record)
        self.records.sort { $0.completedAt > $1.completedAt }
        do {
          try await self.saveOperation(record)
          self.errorMessage = nil
          saved = true
        } catch {
          self.records = previous
          self.errorMessage = "Could not update dictation history: \(error.localizedDescription)"
        }
      }
      return saved
    }

    @discardableResult
    func delete(_ id: UUID) async -> Bool {
      if temporaryRecoveryRecord?.id == id {
        discardTemporaryRecording()
        return true
      }
      if pendingRecords.contains(where: { $0.id == id }) {
        guard await discardPending?(id) == true else { return false }
        if !records.contains(where: { $0.id == id }) { return true }
      }
      return await deleteTranscript(id)
    }

    @discardableResult
    func deleteTranscript(_ id: UUID) async -> Bool {
      var deleted = false
      await enqueue {
        let previous = self.records
        self.records.removeAll { $0.id == id }
        do {
          try await self.deleteOperation(id)
          self.errorMessage = nil
          deleted = true
        } catch {
          self.records = previous
          self.errorMessage = "Could not update dictation history: \(error.localizedDescription)"
        }
      }
      return deleted
    }

    func clear() async {
      discardTemporaryRecording()
      if !pendingRecords.isEmpty {
        await discardAllPending?()
      }
      await enqueue {
        let previous = self.records
        self.records.removeAll()
        do {
          try await self.clearOperation()
          self.errorMessage = nil
        } catch {
          self.records = previous
          self.errorMessage = "Could not update dictation history: \(error.localizedDescription)"
        }
      }
    }

    func waitForPendingWrites() async {
      await writeTail?.value
    }

    func recoverRecording(
      _ recording: UntranscribedDictationRecording,
      as record: DictationHistoryRecord
    ) {
      guard temporaryRecoveryRecord == nil else { return }
      temporaryRecording = recording
      temporaryRecoveryRecord = record
    }

    private func discardTemporaryRecording() {
      temporaryRecording = nil
      temporaryRecoveryRecord = nil
    }

    func exportRecording(_ id: UUID) {
      guard canExportRecording(id) else { return }
      let exportsRaw = pendingExportReasons[id] == .unreadable
      let panel = NSSavePanel()
      panel.allowedContentTypes = exportsRaw ? [.data] : [.wav]
      panel.nameFieldStringValue = exportsRaw ? "Dictation Recording.f32" : "Dictation Recording.wav"
      panel.begin { [weak self] response in
        guard response == .OK, let destination = panel.url else { return }
        Task { @MainActor [weak self] in
          guard let self else { return }
          if exportsRaw {
            do {
              guard let data = await pendingRawRecording?(id) else {
                throw CocoaError(.fileReadUnknown)
              }
              try await Task.detached(priority: .utility) { try data.write(to: destination) }.value
              errorMessage = nil
            } catch {
              errorMessage = "Could not export the recording: \(error.localizedDescription)"
            }
            return
          }
          let recording: UntranscribedDictationRecording?
          if temporaryRecoveryRecord?.id == id {
            recording = temporaryRecording
          } else {
            recording = await pendingRecording?(id)
          }
          guard let recording else { return }
          do {
            try await Task.detached(priority: .utility) {
              try Self.writeRecording(recording, to: destination)
            }.value
            if temporaryRecoveryRecord?.id == id { discardTemporaryRecording() }
            errorMessage = nil
          } catch {
            errorMessage = "Could not export the recording: \(error.localizedDescription)"
          }
        }
      }
    }

    private nonisolated static func writeRecording(
      _ recording: UntranscribedDictationRecording, to url: URL
    ) throws {
      guard let format = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: Double(recording.sampleRate),
        channels: 1, interleaved: false
      ), let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_000),
        let channel = buffer.floatChannelData?[0]
      else { throw CocoaError(.fileWriteUnknown) }
      let file = try AVAudioFile(
        forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32,
        interleaved: false
      )
      try recording.samples.withUnsafeBufferPointer { samples in
        guard let source = samples.baseAddress else { return }
        for offset in stride(from: 0, to: samples.count, by: Int(buffer.frameCapacity)) {
          let count = min(Int(buffer.frameCapacity), samples.count - offset)
          buffer.frameLength = AVAudioFrameCount(count)
          channel.update(from: source.advanced(by: offset), count: count)
          try file.write(from: buffer)
        }
      }
    }

    private func enqueue(_ operation: @escaping @MainActor () async -> Void) async {
      let previous = writeTail
      let task = Task { @MainActor in
        await previous?.value
        await operation()
        generation += 1
      }
      writeTail = task
      await task.value
    }
  }

  @MainActor
  final class DictationHistoryViewModel: ObservableObject {
    @Published private(set) var pendingConfirmation: DictationHistoryConfirmation?
    let controller: DictationHistoryController

    init(controller: DictationHistoryController) {
      self.controller = controller
    }

    func requestClear() {
      pendingConfirmation = .clear
    }

    func requestDelete(_ id: UUID) {
      pendingConfirmation = .delete(id)
    }

    func cancelConfirmation() {
      pendingConfirmation = nil
    }

    func confirmRemoval() async {
      guard let removal = pendingConfirmation else { return }
      pendingConfirmation = nil
      switch removal {
      case .clear:
        await controller.clear()
      case .delete(let id):
        await controller.delete(id)
      }
    }
  }

  struct DictationHistoryRowPresentation: Equatable {
    let primaryTitle: String
    let primaryTranscript: String
    let rawTranscript: String?
    let canCopyClean: Bool

    init(record: DictationHistoryRecord) {
      if let cleaned = record.cleanedTranscript, record.cleanupOutcome == .cleaned {
        primaryTitle = "Cleaned"
        primaryTranscript = cleaned
        rawTranscript = record.rawTranscript
        canCopyClean = true
      } else {
        primaryTitle = record.vocabularyUnavailable == true
          ? "Raw fallback · Vocabulary unavailable"
          : "Raw fallback"
        primaryTranscript = record.rawTranscript
        rawTranscript = nil
        canCopyClean = false
      }
    }
  }

  struct DictationHistoryView: View {
    private static let paperHeaderHeight: CGFloat = 83

    @Environment(\.dismiss) private var dismiss
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.timeZone) private var timeZone
    @StateObject private var model: DictationHistoryViewModel
    @ObservedObject private var history: DictationHistoryController
    @FocusState private var headerFocus: HeaderAction?
    private let notesChrome: NotesSolidChrome?
    private let liveNoteIDs: Set<UUID>?
    private let inboxChooser: DictationCapsuleChooser?
    private let onChooseInboxDestination: ((DictationCapsuleChooser, UUID?) -> Void)?
    private let isHostedInNotes: Bool
    private let onDone: (() -> Void)?
    let onOpenDestination: (UUID) -> Void

    private enum HeaderAction: UInt64 { case clear, done, cancelClear, confirmClear, dismissError }

    private var showsInlineConfirmation: Bool {
      switch model.pendingConfirmation {
      case .clear: isHostedInNotes || notesChrome != nil
      case .delete: isHostedInNotes
      case nil: false
      }
    }

    private var showsInlineError: Bool {
      isHostedInNotes && !showsInlineConfirmation && history.errorMessage != nil
    }

    private var showsInlineDialog: Bool { showsInlineConfirmation || showsInlineError }

    private var hostedStartingFocus: HeaderAction {
      if showsInlineConfirmation { return .cancelClear }
      if showsInlineError { return .dismissError }
      return .done
    }

    init(
      history: DictationHistoryController,
      notesChrome: NotesSolidChrome? = nil,
      liveNoteIDs: Set<UUID>? = nil,
      inboxChooser: DictationCapsuleChooser? = nil,
      onChooseInboxDestination: ((DictationCapsuleChooser, UUID?) -> Void)? = nil,
      isHostedInNotes: Bool = false,
      onDone: (() -> Void)? = nil,
      onOpenDestination: @escaping (UUID) -> Void
    ) {
      _model = StateObject(wrappedValue: DictationHistoryViewModel(controller: history))
      _history = ObservedObject(wrappedValue: history)
      self.notesChrome = notesChrome?.isActive == true ? notesChrome : nil
      self.liveNoteIDs = liveNoteIDs
      self.inboxChooser = inboxChooser
      self.onChooseInboxDestination = onChooseInboxDestination
      self.isHostedInNotes = isHostedInNotes
      self.onDone = onDone
      self.onOpenDestination = onOpenDestination
    }

    private var historyContent: some View {
      VStack(spacing: 0) {
        if let notesChrome {
          HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 7) {
              Text("Dictation History")
                .font(.system(size: 20, weight: .medium))
                .tracking(0.35)
                .foregroundStyle(notesChrome.paint?.primaryInk ?? paperInk("#ECEEF1"))
                .lineLimit(1)
                .minimumScaleFactor(isHostedInNotes ? 0.6 : 1)
                .frame(height: 20)
                .accessibilityAddTraits(.isHeader)
              Text("Local transcripts · Kept for 30 days")
                .font(.system(size: 12))
                .foregroundStyle(notesChrome.paint?.secondaryInk ?? paperInk("#B1B6BF"))
                .lineLimit(1)
                .minimumScaleFactor(isHostedInNotes ? 0.6 : 1)
                .frame(height: 20)
                .accessibilityIdentifier("fleck-history-retention")
            }
            .padding(.top, 19)
            Spacer(minLength: 8)
            headerActions
              .padding(.top, 25)
          }
          .padding(.leading, 23)
          .padding(.trailing, 21)
          .frame(height: Self.paperHeaderHeight, alignment: .top)
          .background(notesChrome.historyHeader)
          .overlay(alignment: .bottom) {
            Rectangle().fill(notesChrome.historySeparator).frame(height: 1)
              .allowsHitTesting(false)
              .accessibilityHidden(true)
          }
        } else {
          HStack {
            Text("Dictation History")
              .font(.title2.weight(.semibold))
              .accessibilityAddTraits(.isHeader)
            Spacer()
            headerActions
          }
          .padding(16)
          Divider()
        }

        if history.visibleRecords.isEmpty {
          SettingsInlineEmptyState(
            symbol: "mic",
            title: "No dictation history",
            detail: "Your dictations will appear here."
          )
          .padding(.horizontal, notesChrome == nil ? 16 : 23)
          .padding(.top, 12)
          .frame(maxHeight: .infinity, alignment: .top)
        } else if let notesChrome {
          let dateFormatter = paperDateFormatter
          ScrollView {
            LazyVStack(spacing: 0) {
              ForEach(history.visibleRecords) { record in
                historyRow(record, paperDateFormatter: dateFormatter)
                  .overlay(alignment: .bottom) {
                    if record.id != history.visibleRecords.last?.id {
                      Rectangle().fill(notesChrome.historySeparator).frame(height: 1)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                  }
              }
            }
            .padding(.horizontal, 23)
          }
        } else {
          List(history.visibleRecords) { record in
            historyRow(record)
          }
          .listStyle(.inset)
        }
      }
    }

    private var historySurface: some View {
      historyContent
      .frame(
        minWidth: isHostedInNotes ? 0 : notesChrome == nil ? 640 : 680,
        maxWidth: isHostedInNotes ? .infinity : nil,
        minHeight: isHostedInNotes ? 0 : notesChrome == nil ? 440 : 490,
        maxHeight: isHostedInNotes ? .infinity : nil
      )
      .disabled(showsInlineDialog)
      .accessibilityHidden(showsInlineDialog)
      .background {
        if let notesChrome {
          notesChrome.historySurface
        } else if isHostedInNotes {
          Color(nsColor: .windowBackgroundColor)
        }
      }
      .overlay {
        if let notesChrome {
          RoundedRectangle(cornerRadius: 14)
            .strokeBorder(notesChrome.historyOutline, lineWidth: 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
      }
    }

    var body: some View {
      if isHostedInNotes {
        historyPresentation
          .background(
            NotesPanelFocusHolder(
              focusID: hostedStartingFocus.rawValue,
              onEscape: handleEscape,
              onFocus: { headerFocus = hostedStartingFocus }
            )
            .frame(width: 0, height: 0)
          )
      } else {
        standaloneHistoryPresentation
      }
    }

    @ViewBuilder
    private var inlineDialog: some View {
      if showsInlineDialog {
        ZStack {
          Color.black.opacity(0.6)
            .padding(.top, notesChrome == nil ? 0 : Self.paperHeaderHeight)
            .accessibilityHidden(true)
          Group {
            if showsInlineConfirmation {
              paperConfirmation
            } else {
              paperError
            }
          }
          .offset(y: notesChrome == nil ? 0 : 10)
        }
      }
    }

    private var historyPresentation: some View {
      historySurface
      .overlay { inlineDialog }
      .onChange(of: model.pendingConfirmation) { (previous: DictationHistoryConfirmation?, pending: DictationHistoryConfirmation?) in
        guard !isHostedInNotes else { return }
        if pending != nil && showsInlineConfirmation {
          headerFocus = .cancelClear
        } else if pending == nil && notesChrome != nil && previous == .clear {
          headerFocus = .clear
        }
      }
      .onChange(of: history.visibleRecords.isEmpty) { _, isEmpty in
        if isEmpty && headerFocus == .clear { headerFocus = .done }
      }
      .task {
        await history.load()
      }
    }

    private var standaloneHistoryPresentation: some View {
      historyPresentation
      .confirmationDialog(
        confirmationTitle,
        isPresented: Binding(
          get: { model.pendingConfirmation != nil && !showsInlineConfirmation },
          set: { if !$0 && !showsInlineConfirmation { model.cancelConfirmation() } }
        )
      ) {
        Button(confirmationButtonTitle, role: .destructive) {
          Task { await model.confirmRemoval() }
        }
        Button("Cancel", role: .cancel) {
          model.cancelConfirmation()
        }
      } message: {
        Text(confirmationMessage)
      }
      .alert(
        "Dictation History",
        isPresented: Binding(
          get: { history.errorMessage != nil },
          set: { if !$0 { history.errorMessage = nil } }
        )
      ) {
        Button("OK") {
          history.errorMessage = nil
        }
      } message: {
        Text(history.errorMessage ?? "")
      }
    }

    private func handleEscape() {
      if showsInlineConfirmation {
        model.cancelConfirmation()
      } else if showsInlineError {
        history.errorMessage = nil
      } else {
        closeHistory()
      }
    }

    private func closeHistory() {
      if let onDone { onDone() } else { dismiss() }
    }

    @ViewBuilder
    private func initialFocus<Content: View>(_ content: Content, _ action: HeaderAction) -> some View {
      if isHostedInNotes {
        content
          .focusable()
          .focused($headerFocus, equals: action)
          .onKeyPress(keys: [.escape], phases: .down) { press in
            guard press.modifiers.intersection([.command, .option, .control, .shift]).isEmpty else {
              return .ignored
            }
            handleEscape()
            return .handled
          }
      } else {
        content.focused($headerFocus, equals: action)
      }
    }

    @ViewBuilder
    private var headerActions: some View {
      let isEmpty = history.visibleRecords.isEmpty
      if let notesChrome {
        Button(role: .destructive, action: model.requestClear) { paperActionLabel("Clear History") }
          .buttonStyle(NotesSolidActionStyle(
            width: 116, height: 32,
            ink: isEmpty ? notesChrome.paint?.secondaryInk ?? paperInk("#858B95")
              : notesChrome.paint?.saveErrorInk ?? paperInk("#FF969B")
          ))
          .focused($headerFocus, equals: .clear)
          .fleckNeutralControlOutline(isFocused: headerFocus == .clear, cornerRadius: 6)
          .disabled(isEmpty)
        let primary = SettingsPaperStyle.primaryButtonColors(
          notesChrome.paint?.apply(to: theme) ?? theme, highlighted: false, pressed: false)
        initialFocus(Button(action: closeHistory) { paperActionLabel("Done") }
          .buttonStyle(NotesSolidActionStyle(
            width: 66, height: 32,
            ink: Color(nsColor: primary.ink),
            surface: Color(nsColor: primary.fill), prominent: true
          )), .done)
          .fleckNeutralControlOutline(isFocused: headerFocus == .done, cornerRadius: 6)
          .keyboardShortcut(.defaultAction)
      } else {
        Button("Clear History", role: .destructive, action: model.requestClear)
          .disabled(isEmpty)
        initialFocus(Button("Done", action: closeHistory), .done)
          .keyboardShortcut(.defaultAction)
      }
    }

    private var paperDateFormatter: DateFormatter {
      let formatter = DateFormatter()
      formatter.locale = locale
      formatter.calendar = calendar
      formatter.timeZone = timeZone
      formatter.dateStyle = .short
      formatter.timeStyle = .short
      formatter.doesRelativeDateFormatting = true
      return formatter
    }

    private var dialogTheme: FleckThemeSnapshot {
      notesChrome?.paint?.applyToSettings(theme) ?? theme
    }

    private var paperConfirmation: some View {
      let isDelete = model.pendingConfirmation != .clear
      return NotesConfirmationCard(
        theme: dialogTheme,
        title: confirmationTitle,
        message: isDelete
          ? confirmationMessage
          : "This removes all local transcript records.\nThis cannot be undone."
      ) {
        initialFocus(Button(role: .cancel, action: model.cancelConfirmation) { paperActionLabel("Cancel") }
          .buttonStyle(NotesConfirmationStyle.neutral(dialogTheme)), .cancelClear)
          .fleckNeutralControlOutline(isFocused: headerFocus == .cancelClear, cornerRadius: 6)
          .keyboardShortcut(isHostedInNotes ? nil : .cancelAction)
        Button(role: .destructive) {
          Task { await model.confirmRemoval() }
        } label: {
          paperActionLabel(isDelete ? "Delete" : "Clear History")
        }
        .buttonStyle(NotesConfirmationStyle.destructive(dialogTheme))
        .focused($headerFocus, equals: .confirmClear)
        .fleckNeutralControlOutline(isFocused: headerFocus == .confirmClear, cornerRadius: 6)
      }
    }

    private var paperError: some View {
      NotesConfirmationCard(
        theme: dialogTheme, title: "Dictation History", message: history.errorMessage ?? "",
        scrollsMessage: true
      ) {
        initialFocus(Button { history.errorMessage = nil } label: { paperActionLabel("OK") }
          .buttonStyle(NotesConfirmationStyle.neutral(dialogTheme)), .dismissError)
          .fleckNeutralControlOutline(isFocused: headerFocus == .dismissError, cornerRadius: 6)
      }
    }

    private func paperInk(_ hex: String) -> Color {
      Color(nsColor: NSColor(hex: hex)!)
    }

    private func historyRow(
      _ record: DictationHistoryRecord, paperDateFormatter: DateFormatter? = nil
    ) -> some View {
      HistoryRow(
        record: record, paperDateFormatter: paperDateFormatter, paint: notesChrome?.paint,
        isHostedInNotes: isHostedInNotes,
        liveNoteIDs: liveNoteIDs,
        onOpenDestination: onOpenDestination,
        onExportRecording: history.canExportRecording(record.id)
          ? { history.exportRecording(record.id) } : nil,
        isPendingRecording: history.pendingRecords.contains { $0.id == record.id },
        pendingExportReason: history.pendingExportReasons[record.id],
        onDelete: { model.requestDelete(record.id) },
        inboxChooser: DictationHistoryInboxReview.chooser(inboxChooser, for: record),
        onChooseInboxDestination: onChooseInboxDestination
      )
    }

    private var confirmationTitle: String {
      switch model.pendingConfirmation {
      case .delete:
        "Delete this history item?"
      case .clear:
        "Clear all dictation history?"
      case nil:
        ""
      }
    }

    private var confirmationButtonTitle: String {
      switch model.pendingConfirmation {
      case .delete:
        "Delete"
      case .clear:
        "Clear History"
      case nil:
        ""
      }
    }

    private var confirmationMessage: String {
      switch model.pendingConfirmation {
      case .delete:
        "This removes the local History item and any recording it contains. This cannot be undone."
      case .clear:
        "This removes all local History items and their recordings. This cannot be undone."
      case nil:
        ""
      }
    }
  }

  enum DictationHistoryInboxReview {
    static let chooseNoteTitle = "Choose Note"
    static let chooseNoteIdentifier = "fleck-history-choose-note"

    static func chooser(
      _ chooser: DictationCapsuleChooser?,
      for record: DictationHistoryRecord
    ) -> DictationCapsuleChooser? {
      guard let chooser, chooser.displaysMenu, chooser.captureID == record.id,
        record.requiresInboxReview == true, record.insertionOutcome == .saved
      else { return nil }
      return chooser
    }

    static func items(
      for chooser: DictationCapsuleChooser,
      choose: @escaping (DictationCapsuleChooser, UUID?) -> Void
    ) -> [SettingsDropdownItem] {
      var items = chooser.choices.map { choice in
        let title = choice.isCurrentDestination && !chooser.allowsKeepInInbox
          ? "Retry \(choice.title)" : choice.menuTitle
        return SettingsDropdownItem(title: title) { choose(chooser, choice.id) }
      }
      if chooser.allowsKeepInInbox {
        items.append(SettingsDropdownItem(title: chooser.keepInboxTitle) { choose(chooser, nil) })
      }
      return items
    }
  }

  private struct HistoryRow: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    @State private var chooseNoteAnchor = SettingsDropdownAnchor()
    let record: DictationHistoryRecord
    let paperDateFormatter: DateFormatter?
    let paint: NotesSolidPaint?
    let isHostedInNotes: Bool
    let liveNoteIDs: Set<UUID>?
    let onOpenDestination: (UUID) -> Void
    let onExportRecording: (() -> Void)?
    let isPendingRecording: Bool
    let pendingExportReason: PendingDictationExportReason?
    let onDelete: () -> Void
    var inboxChooser: DictationCapsuleChooser? = nil
    var onChooseInboxDestination: ((DictationCapsuleChooser, UUID?) -> Void)? = nil

    private func presentInboxChooser() {
      guard let inboxChooser, let onChooseInboxDestination else { return }
      let items = DictationHistoryInboxReview.items(for: inboxChooser, choose: onChooseInboxDestination)
      let anchor = chooseNoteAnchor
      DispatchQueue.main.async { anchor.present(items, edge: .leading) }
    }

    @ViewBuilder
    private func chooseNoteButton<Content: View>(
      @ViewBuilder _ button: (Button<Text>) -> Content
    ) -> some View {
      if let inboxChooser, onChooseInboxDestination != nil {
        button(Button(action: presentInboxChooser) { Text(DictationHistoryInboxReview.chooseNoteTitle) })
          .background(SettingsDropdownAnchorView(anchor: chooseNoteAnchor).accessibilityHidden(true))
          .accessibilityIdentifier(DictationHistoryInboxReview.chooseNoteIdentifier)
          .accessibilityHint(inboxChooser.menuAccessibilityHint)
      }
    }

    var body: some View {
      let presentation = DictationHistoryRowPresentation(record: record)
      if let onExportRecording {
        VStack(alignment: .leading, spacing: 8) {
          Text(record.completedAt.formatted(date: .abbreviated, time: .shortened))
            .font(.caption)
          if isPendingRecording {
            Text(pendingRecordingStatus)
            if !record.rawTranscript.isEmpty {
              transcript(presentation.primaryTitle, text: presentation.primaryTranscript)
              if let raw = presentation.rawTranscript {
                transcript("Raw", text: raw)
              }
            }
          } else {
            Text("Not transcribed. Export or delete this recording before starting another dictation. It is only kept while Fleck is open.")
          }
          HStack {
            Button("Export Recording…", action: onExportRecording)
            Button("Delete", role: .destructive, action: onDelete)
          }
        }
        .padding(.vertical, 12)
      } else if let paperDateFormatter {
        paperRow(presentation, dateFormatter: paperDateFormatter)
      } else {
        standardRow(presentation)
      }
    }

    private var pendingRecordingStatus: String {
      switch pendingExportReason {
      case .expired:
        return "Automatic retry expired. You can still export this recording."
      case .noSpeech:
        return "Enhanced did not detect speech. You can still export this recording."
      case .unreadable:
        return "Fleck could not read this recording. You can export the original audio file."
      case .cancelled:
        return "Transcription was cancelled. You can still export this recording."
      case nil:
        return record.mode == .smartCapture
          ? "Pending transcription. Fleck will try again when Enhanced is ready."
          : "The original editor is no longer active. Export this recording to keep it."
      }
    }

    private func standardRow(_ presentation: DictationHistoryRowPresentation) -> some View {
      VStack(alignment: .leading, spacing: 10) {
        HStack(alignment: .firstTextBaseline) {
          Text(record.completedAt.formatted(date: .abbreviated, time: .shortened))
            .font(.headline)
          Spacer()
          Label(destinationTitle, systemImage: destinationSymbol)
            .font(.caption)
            .foregroundStyle(.secondary)
        }

        transcript(presentation.primaryTitle, text: presentation.primaryTranscript)
        if let rawTranscript = presentation.rawTranscript {
          transcript("Raw", text: rawTranscript)
        }

        fittingActions {
          HStack {
            if presentation.canCopyClean {
              Button("Copy Clean") {
                copy(presentation.primaryTranscript)
              }
            }
            Button("Copy Raw") {
              copy(record.rawTranscript)
            }
            Button("Open Destination") {
              guard canOpenDestination, let savedDestination else { return }
              onOpenDestination(savedDestination.noteID)
            }
            .disabled(!canOpenDestination)
            chooseNoteButton { $0.buttonStyle(.borderless) }
            Spacer()
            Button("Delete", role: .destructive, action: onDelete)
          }
          .buttonStyle(.borderless)
        }
      }
      .padding(.vertical, 8)
    }

    private func paperRow(
      _ presentation: DictationHistoryRowPresentation, dateFormatter: DateFormatter
    ) -> some View {
      let metadata = paint?.secondaryInk ?? paperInk("#B9BEC6")
      let showsRawComparison = presentation.rawTranscript != nil
      return VStack(alignment: .leading, spacing: 0) {
        Text(dateFormatter.string(from: record.completedAt))
          .font(.system(size: 12))
          .foregroundStyle(metadata)
          .padding(.bottom, 9)
        paperTranscript(presentation.primaryTitle, text: presentation.primaryTranscript)
        if let rawTranscript = presentation.rawTranscript {
          paperTranscript("Raw", text: rawTranscript, isSecondary: true).padding(.top, 16)
        }
        HStack(spacing: 6) {
          Image(systemName: savedDestination == nil ? "exclamationmark.triangle" : "note.text")
            .font(.system(size: 10))
            .frame(width: 14, height: 14)
            .accessibilityHidden(true)
          if let destinations = record.filedDestinations, destinations.count > 1 {
            Text("Saved to \(destinationTitle)")
              .fixedSize(horizontal: false, vertical: true)
          } else if let savedDestination {
            HStack(spacing: 0) {
              Text("Saved to ")
              if canOpenDestination {
                Button {
                  onOpenDestination(savedDestination.noteID)
                } label: {
                  Text(destinationTitle).underline()
                }
                .buttonStyle(.plain)
                .accessibilityHint("Open the destination note")
              } else {
                Text(destinationTitle)
              }
            }
          } else {
            Text("Not saved to a note")
          }
        }
        .font(.system(size: 13))
        .foregroundStyle(metadata)
        .padding(.top, showsRawComparison ? 14 : 10)
        fittingActions {
          HStack(spacing: 8) {
            if presentation.canCopyClean {
              Button(action: { copy(presentation.primaryTranscript) }) {
                paperActionLabel("Copy Clean")
              }
              .buttonStyle(paperAction(width: 90))
            }
            Button(action: { copy(record.rawTranscript) }) {
              paperActionLabel("Copy Raw")
            }
            .buttonStyle(paperAction(width: presentation.canCopyClean ? 82 : 90))
            Button {
              guard canOpenDestination, let savedDestination else { return }
              onOpenDestination(savedDestination.noteID)
            } label: {
              paperActionLabel("Open Destination")
            }
            .buttonStyle(paperAction(width: 140, disabled: !canOpenDestination))
            .disabled(!canOpenDestination)
            chooseNoteButton { $0.font(.system(size: 13)).buttonStyle(paperAction(width: 104)) }
            Spacer(minLength: 0)
            Button(role: .destructive, action: onDelete) { paperActionLabel("Delete") }
              .buttonStyle(paperAction(width: 70, destructive: true))
          }
        }
        .padding(.top, showsRawComparison ? 11 : 15)
      }
      .padding(.top, 22)
      .padding(.bottom, showsRawComparison ? 19 : 12)
    }

    @ViewBuilder
    private func fittingActions<Content: View>(@ViewBuilder _ actions: () -> Content) -> some View {
      if isHostedInNotes {
        let content = actions()
        ViewThatFits(in: .horizontal) {
          content
          ScrollView(.horizontal) { content }
        }
      } else {
        actions()
      }
    }

    private func paperTranscript(_ title: String, text: String, isSecondary: Bool = false) -> some View {
      VStack(alignment: .leading, spacing: isSecondary ? 5 : 4) {
        Text(title)
          .font(.system(size: 12))
          .foregroundStyle(paint?.secondaryInk ?? paperInk("#B9BEC6"))
        Text(text)
          .font(.system(
            size: isSecondary ? 14 : 16, weight: theme.increasedContrast ? .regular : .light
          ))
          .tracking(0.3)
          .foregroundStyle(isSecondary ? paint?.secondaryInk ?? paperInk("#CDD1D7")
            : paint?.primaryInk ?? paperInk("#ECEEF1"))
          .lineSpacing(4)
          .textSelection(.enabled)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
    }

    private var savedDestination: DictationDestination? {
      record.insertionOutcome == .saved ? record.destination : nil
    }

    private var canOpenDestination: Bool {
      guard let savedDestination else { return false }
      return liveNoteIDs?.contains(savedDestination.noteID) ?? true
    }

    private func paperInk(_ hex: String) -> Color {
      Color(nsColor: NSColor(hex: hex)!)
    }

    private func paperAction(
      width: CGFloat, disabled: Bool = false, destructive: Bool = false
    ) -> NotesSolidActionStyle {
      let red = paint?.saveErrorInk ?? paperInk("#FF969B")
      let ink = disabled ? paint?.secondaryInk : paint?.primaryInk
      return NotesSolidActionStyle(
        width: width, height: 32,
        ink: destructive ? red : ink ?? paperInk(disabled ? "#858B95" : "#ECEEF1"),
        surface: destructive ? red.opacity(13.0 / 255)
          : paint?.toolbarField ?? paperInk(disabled ? "#292C31" : "#35383E"),
        outline: destructive ? red.opacity(40.0 / 255)
          : paint?.outline ?? paperInk(disabled ? "#34373D" : "#464A51")
      )
    }

    private var destinationTitle: String {
      guard record.insertionOutcome == .saved else { return "Unsaved" }
      if let destinations = record.filedDestinations, destinations.count > 1 {
        return destinations.map(\.title).joined(separator: ", ")
      }
      return record.destination?.title ?? "Unsaved"
    }

    private var destinationSymbol: String {
      record.insertionOutcome == .saved ? "note.text" : "exclamationmark.triangle"
    }

    @ViewBuilder
    private func transcript(_ title: String, text: String) -> some View {
      VStack(alignment: .leading, spacing: 3) {
        Text(title)
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
        Text(text)
          .textSelection(.enabled)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
    }

    private func copy(_ text: String) {
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(text, forType: .string)
    }
  }

  private func paperActionLabel(_ title: LocalizedStringKey) -> some View {
    Text(title).font(.system(size: 13))
  }

#endif
