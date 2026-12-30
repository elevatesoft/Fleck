import Foundation
import FleckCore
import SwiftUI

@MainActor
final class PersonalDictionarySettingsViewModel: ObservableObject {
  typealias EntryMutation = @MainActor (
    UInt64,
    PersonalDictionaryMutation
  ) async throws -> PersonalDictionaryPublishedSnapshot

  enum Filter: Equatable {
    case all
    case suggestions
  }

  struct State: Equatable {
    var revision: UInt64 = 0
    var entries: [PersonalDictionaryEntry] = []
    var suggestions: [PersonalDictionarySuggestion] = []
    var query = ""
    var filter = Filter.all
    var canonicalExportData: Data?
    var csvExportData: Data?
    var entryEdit: EntryEdit?
    var entryEditMutationSessionID: UUID?
    var pendingEntryDeletion: PendingEntryDeletion?
    var isEntryDeletionInFlight = false
    var suggestionEdit: SuggestionEdit?
    var unsavedEditReminder = 0
    var importPreviewData: Data?
    var importPreview: PersonalDictionaryImportPreview?
    var isImportPreviewPresented = false
    var statusMessage: String?
    var errorMessage: String?
  }

  struct EntryEdit: Identifiable, Equatable {
    let id: UUID
    let sessionID: UUID
    let isNew: Bool
    var preferredForm: String
    var aliases: String
    let initialAliasKeys: Set<String>
    let isEnabled: Bool
    let localeIdentifier: String
    var isPriority: Bool
    let origin: PersonalDictionaryOrigin
    let usage: PersonalDictionaryUsage
    var original: PersonalDictionaryEntry?

    init() {
      id = UUID()
      sessionID = UUID()
      isNew = true
      preferredForm = ""
      aliases = ""
      initialAliasKeys = []
      original = nil
      isEnabled = true
      localeIdentifier = "en-US"
      isPriority = false
      origin = .manual
      usage = .init()
    }

    init(entry: PersonalDictionaryEntry) {
      id = entry.id
      sessionID = UUID()
      isNew = false
      preferredForm = entry.preferredForm
      aliases = entry.aliases.joined(separator: ", ")
      initialAliasKeys = Set(entry.aliases.map { VocabularyLearnedSpelling(entryID: entry.id, alias: $0).alias })
      original = entry
      isEnabled = entry.isEnabled
      localeIdentifier = entry.localeIdentifier
      isPriority = entry.isPriority
      origin = entry.origin
      usage = entry.usage
    }
  }

  struct SuggestionEdit: Identifiable, Equatable {
    let id: UUID
    var preferredForm: String
    var aliases: String

    init(suggestion: PersonalDictionarySuggestion) {
      id = suggestion.id
      preferredForm = suggestion.preferredForm
      aliases = suggestion.observedForms.joined(separator: ", ")
    }
  }

  struct PendingEntryDeletion: Equatable {
    let id: UUID
    let preferredForm: String
    let expectedRevision: UInt64
  }

  struct ImportPreviewRow: Identifiable, Equatable {
    enum Action: String, Equatable {
      case add = "Add"
      case update = "Update"
      case omit = "Omit"
    }

    enum Kind: String, Equatable {
      case entry = "Entry"
      case suggestion = "Suggestion"
    }

    let id: String
    let action: Action
    let kind: Kind
    let title: String
    let detail: String?

    var accessibilityImportLabel: String {
      "\(action.rawValue) \(kind.rawValue.lowercased()): \(title)"
    }
  }

  struct ImportConflictRow: Identifiable, Equatable {
    let code: String
    let count: Int
    var id: String { code }
  }

  @Published private(set) var state = State()

  private let store: PersonalDictionaryStore
  private let entryMutation: EntryMutation
  var recordAliasChanges: ((Set<String>, Set<String>, PersonalDictionaryEntry) async throws -> Void)?
  private var mutationTail: Task<Void, Never>?
  private var claimedEntryDeletion: PendingEntryDeletion?

  init(store: PersonalDictionaryStore, entryMutation: EntryMutation? = nil) {
    self.store = store
    self.entryMutation = entryMutation ?? { expectedRevision, mutation in
      try await store.mutate(expectedRevision: expectedRevision, mutation)
    }
  }

  var revision: UInt64 { state.revision }
  var entries: [PersonalDictionaryEntry] { state.entries }
  var suggestions: [PersonalDictionarySuggestion] { state.suggestions }
  var canonicalExportData: Data? { state.canonicalExportData }
  var csvExportData: Data? { state.csvExportData }
  var entryEdit: EntryEdit? { state.entryEdit }
  var pendingEntryDeletion: PendingEntryDeletion? { state.pendingEntryDeletion }
  var isEntryDeletionInFlight: Bool { state.isEntryDeletionInFlight }
  var suggestionEdit: SuggestionEdit? { state.suggestionEdit }
  var importPreviewData: Data? { state.importPreviewData }
  var importPreview: PersonalDictionaryImportPreview? { state.importPreview }
  var isImportPreviewPresented: Bool { state.isImportPreviewPresented }
  var statusMessage: String? { state.statusMessage }
  var errorMessage: String? { state.errorMessage }
  var isEntryEditMutationInFlight: Bool { state.entryEditMutationSessionID != nil }

  var entryEditPreferredForm: String {
    get { state.entryEdit?.preferredForm ?? "" }
    set { state.entryEdit?.preferredForm = newValue }
  }

  var entryEditAliases: String {
    get { state.entryEdit?.aliases ?? "" }
    set { state.entryEdit?.aliases = newValue }
  }

  var entryEditIsPriority: Bool {
    get { state.entryEdit?.isPriority ?? false }
    set { state.entryEdit?.isPriority = newValue }
  }

  /// The corrections as they will be saved.
  var entryEditSpellings: [String] {
    Self.parseAliases(entryEditAliases)
  }

  func removeEntryEditSpelling(_ spelling: String) {
    entryEditAliases = entryEditSpellings.filter { $0 != spelling }.joined(separator: ", ")
  }

  var suggestionEditPreferredForm: String {
    get { state.suggestionEdit?.preferredForm ?? "" }
    set { state.suggestionEdit?.preferredForm = newValue }
  }

  var suggestionEditAliases: String {
    get { state.suggestionEdit?.aliases ?? "" }
    set { state.suggestionEdit?.aliases = newValue }
  }

  var query: String {
    get { state.query }
    set { state.query = newValue }
  }

  var filter: Filter {
    get { state.filter }
    set { state.filter = newValue }
  }

  var visibleEntries: [PersonalDictionaryEntry] {
    filter == .all ? matchingEntries : []
  }

  private var matchingEntries: [PersonalDictionaryEntry] {
    matchingRows(entries, preferredForm: \.preferredForm, alternatives: \.aliases)
  }

  var visibleSuggestions: [PersonalDictionarySuggestion] {
    guard filter == .suggestions else { return [] }
    return matchingRows(suggestions, preferredForm: \.preferredForm, alternatives: \.observedForms)
  }

  var importPreviewRows: [ImportPreviewRow] {
    importPreview?.changes.map(Self.previewRow) ?? []
  }

  var importConflictRows: [ImportConflictRow] {
    (importPreview?.conflictDiagnostics ?? [])
      .map { ImportConflictRow(code: $0.code.rawValue, count: $0.count) }
      .sorted { $0.code < $1.code }
  }

  var canConfirmImport: Bool {
    importPreview?.changes.isEmpty == false
  }

  var importRequiresOmissionConfirmation: Bool {
    importPreview?.changes.contains { change in
      switch change {
      case .omitEntry, .omitSuggestion: true
      default: false
      }
    } == true
  }

  func load() async {
    await enqueue {
      do {
        self.publish(try await self.store.publishedSnapshot())
        self.clearMessages()
      } catch {
        self.state.errorMessage = Self.message(for: error, action: .load)
      }
    }
  }

  var storeFileURL: URL { store.fileURL }

  func refresh() async {
    await enqueue {
      do {
        self.publish(try await self.store.publishedSnapshot())
      } catch {
        self.state.errorMessage = Self.message(for: error, action: .load)
      }
    }
  }

  func add(preferredForm: String, aliases: String, expectedRevision: UInt64) async {
    await enqueue {
      let preferredForm = preferredForm.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !preferredForm.isEmpty else {
        self.state.errorMessage = "Enter a preferred form before adding the entry."
        return
      }
      let existing = self.entries.first {
        Self.normalized($0.preferredForm) == Self.normalized(preferredForm)
      }
      let entry = PersonalDictionaryEntry(
        id: existing?.id ?? UUID(),
        preferredForm: preferredForm,
        aliases: Self.parseAliases(aliases),
        localeIdentifier: existing?.localeIdentifier ?? "en-US",
        isPriority: existing?.isPriority ?? false,
        isEnabled: existing?.isEnabled ?? true,
        origin: existing?.origin ?? .manual,
        usage: existing?.usage ?? .init()
      )
      await self.mutate(
        expectedRevision: expectedRevision,
        mutation: .upsert(entry),
        action: .entry
      )
      await self.recordSavedAliases(Set(entry.aliases), entry: entry)
    }
  }

  func setEnabled(_ enabled: Bool, id: UUID, expectedRevision: UInt64) async {
    await enqueue {
      await self.mutate(
        expectedRevision: expectedRevision,
        mutation: .setEnabled(enabled, id: id),
        action: .entry
      )
    }
  }

  func delete(id: UUID, expectedRevision: UInt64) async {
    await enqueue {
      await self.mutate(
        expectedRevision: expectedRevision,
        mutation: .delete(id: id),
        action: .entry
      )
    }
  }

  func setPriority(_ priority: Bool, id: UUID, expectedRevision: UInt64) async {
    await enqueue {
      await self.mutate(
        expectedRevision: expectedRevision,
        mutation: .setPriority(priority, id: id),
        action: .entry
      )
    }
  }

  func requestEntryDeletion(
    _ entry: PersonalDictionaryEntry,
    expectedRevision: UInt64
  ) {
    guard !isEntryDeletionInFlight, claimedEntryDeletion == nil else { return }
    state.pendingEntryDeletion = PendingEntryDeletion(
      id: entry.id,
      preferredForm: entry.preferredForm,
      expectedRevision: expectedRevision
    )
    clearMessages()
  }

  func cancelEntryDeletion() {
    guard !isEntryDeletionInFlight, claimedEntryDeletion == nil else { return }
    state.pendingEntryDeletion = nil
  }

  func claimEntryDeletionConfirmation() -> PendingEntryDeletion? {
    guard let request = state.pendingEntryDeletion,
      !isEntryDeletionInFlight,
      claimedEntryDeletion == nil
    else {
      return nil
    }
    claimedEntryDeletion = request
    var updatedState = state
    updatedState.pendingEntryDeletion = nil
    updatedState.isEntryDeletionInFlight = true
    state = updatedState
    return request
  }

  func confirmEntryDeletion(_ request: PendingEntryDeletion) async {
    guard isEntryDeletionInFlight, claimedEntryDeletion == request else { return }
    claimedEntryDeletion = nil
    await enqueue {
      await self.applyMutation(
        expectedRevision: request.expectedRevision,
        mutation: .delete(id: request.id),
        action: .entry,
        operation: self.entryMutation
      )
    }
    if state.entryEdit?.id == request.id, !entries.contains(where: { $0.id == request.id }) {
      state.entryEdit = nil
    }
    state.isEntryDeletionInFlight = false
  }

  func confirmEntryDeletion() async {
    guard let request = claimEntryDeletionConfirmation() else { return }
    await confirmEntryDeletion(request)
  }

  var hasUnsavedEntryEdit: Bool {
    guard let edit = state.entryEdit else { return false }
    let saved = edit.original.map(EntryEdit.init(entry:)) ?? EntryEdit()
    return edit.preferredForm != saved.preferredForm || edit.aliases != saved.aliases
      || edit.isPriority != saved.isPriority
  }

  var hasUnsavedSuggestionEdit: Bool {
    guard let edit = state.suggestionEdit,
      let suggestion = suggestions.first(where: { $0.id == edit.id })
    else { return false }
    return edit != SuggestionEdit(suggestion: suggestion)
  }

  var unsavedEditReminder: Int { state.unsavedEditReminder }

  func remindAboutUnsavedEdit() {
    clearMessages()
    state.statusMessage = "Save or cancel this change first."
    state.unsavedEditReminder += 1
  }

  func beginAddingEntry() {
    guard !isEntryEditMutationInFlight else { return }
    guard !hasUnsavedEntryEdit else { return remindAboutUnsavedEdit() }
    state.entryEdit = EntryEdit()
    clearMessages()
  }

  func beginEditingEntry(_ entry: PersonalDictionaryEntry) {
    guard !isEntryEditMutationInFlight else { return }
    guard !hasUnsavedEntryEdit else { return remindAboutUnsavedEdit() }
    state.entryEdit = EntryEdit(entry: entry)
    clearMessages()
  }

  func cancelEntryEdit() {
    guard !isEntryEditMutationInFlight else { return }
    state.entryEdit = nil
    clearMessages()
  }

  func submitEntryEdit() async {
    guard let edit = entryEdit else { return }
    guard !isEntryEditMutationInFlight else { return }
    let preferredForm = edit.preferredForm.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !preferredForm.isEmpty else {
      state.errorMessage = "Enter a word or phrase before saving."
      return
    }
    let current = entries.first { $0.id == edit.id }
    if let original = edit.original {
      guard let current else {
        state.errorMessage = "That entry is no longer available."
        return
      }
      guard current.preferredForm == original.preferredForm, current.aliases == original.aliases,
        current.isEnabled == original.isEnabled, current.isPriority == original.isPriority
      else {
        state.entryEdit?.original = current
        state.errorMessage = "Dictionary changed; try again."
        return
      }
    }
    let entry = PersonalDictionaryEntry(
      id: edit.id,
      preferredForm: preferredForm,
      aliases: Self.parseAliases(edit.aliases),
      localeIdentifier: edit.localeIdentifier,
      isPriority: edit.isPriority,
      isEnabled: current?.isEnabled ?? edit.isEnabled,
      origin: current?.origin ?? edit.origin,
      usage: current?.usage ?? edit.usage
    )
    let savedAliases = Set(entry.aliases.map(Self.normalized))
    let typedAliases = savedAliases.subtracting(edit.initialAliasKeys)
    let removedAliases = edit.initialAliasKeys
      .union((edit.original?.aliases ?? []).map(Self.normalized))
      .subtracting(savedAliases)
    let expectedRevision = revision
    state.entryEditMutationSessionID = edit.sessionID
    await enqueue {
      await self.mutateEntryEditor(
        expectedRevision: expectedRevision,
        mutation: .upsert(entry),
        action: .entry
      )
      await self.recordSavedAliases(typedAliases, removed: removedAliases, entry: entry)
    }
    state.entryEditMutationSessionID = nil
    if errorMessage == nil, state.entryEdit?.sessionID == edit.sessionID {
      state.entryEdit = nil
    }
  }

  func approveSuggestion(id: UUID, expectedRevision: UInt64) async {
    await enqueue {
      await self.mutate(
        expectedRevision: expectedRevision,
        mutation: .approveSuggestion(id: id),
        action: .suggestion
      )
    }
  }

  func dismissSuggestion(id: UUID, expectedRevision: UInt64) async {
    await enqueue {
      await self.mutate(
        expectedRevision: expectedRevision,
        mutation: .dismissSuggestion(id: id),
        action: .suggestion
      )
    }
  }

  func beginEditingSuggestion(_ suggestion: PersonalDictionarySuggestion) {
    guard !hasUnsavedSuggestionEdit else { return remindAboutUnsavedEdit() }
    clearMessages()
    state.suggestionEdit = SuggestionEdit(suggestion: suggestion)
  }

  func cancelSuggestionEdit() {
    if state.suggestionEdit != nil { clearMessages() }
    state.suggestionEdit = nil
  }

  func submitSuggestionEdit() async {
    guard let edit = suggestionEdit else { return }
    let expectedRevision = revision
    await editAndApproveSuggestion(
      id: edit.id,
      preferredForm: edit.preferredForm,
      aliases: edit.aliases,
      expectedRevision: expectedRevision
    )
    if errorMessage == nil {
      state.suggestionEdit = nil
    }
  }

  func editAndApproveSuggestion(
    id: UUID,
    preferredForm: String,
    aliases: String,
    expectedRevision: UInt64
  ) async {
    await enqueue {
      guard let suggestion = self.suggestions.first(where: { $0.id == id }) else {
        self.state.errorMessage = "That suggestion is no longer available."
        return
      }
      let preferredForm = preferredForm.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !preferredForm.isEmpty else {
        self.state.errorMessage = "Enter a preferred form before approving the suggestion."
        return
      }
      let entry = PersonalDictionaryEntry(
        id: suggestion.id,
        preferredForm: preferredForm,
        aliases: Self.parseAliases(aliases),
        localeIdentifier: suggestion.localeIdentifier,
        isPriority: false,
        isEnabled: true,
        origin: .suggested,
        usage: .init(
          useCount: suggestion.observationCount,
          lastUsedAt: suggestion.lastObservedAt
        )
      )
      let replacement = PersonalDictionarySnapshot(
        entries: self.entries + [entry],
        suggestions: self.suggestions.filter { $0.id != id }
      )
      await self.mutate(
        expectedRevision: expectedRevision,
        mutation: .replace(replacement),
        action: .suggestion
      )
      await self.recordSavedAliases(Set(entry.aliases).subtracting(suggestion.observedForms), entry: entry)
    }
  }

  func prepareCanonicalExport(exportedAt: Date = Date()) async {
    await enqueue {
      do {
        self.state.canonicalExportData = try await self.store.exportCanonicalTransfer(
          exportedAt: exportedAt
        )
        self.clearMessages()
      } catch {
        self.state.canonicalExportData = nil
        self.state.errorMessage = Self.message(for: error, action: .exportDictionary)
      }
    }
  }

  func prepareCSVExport() async {
    do {
      state.csvExportData = Data(try PersonalDictionaryCodec.exportCSV(matchingEntries).utf8)
      clearMessages()
    } catch {
      state.csvExportData = nil
      state.errorMessage = "Could not export visible dictionary entries."
    }
  }

  func previewCanonicalImport(_ data: Data) async {
    await enqueue {
      self.state.importPreviewData = data
      self.state.importPreview = nil
      self.state.isImportPreviewPresented = false
      self.clearMessages()
      do {
        self.state.importPreview = try await self.store.previewCanonicalImport(data)
        self.state.isImportPreviewPresented = true
      } catch {
        self.state.errorMessage = Self.message(for: error, action: .previewImport)
      }
    }
  }

  func confirmCanonicalImport(_ preview: PersonalDictionaryImportPreview) async {
    await enqueue {
      guard !preview.changes.isEmpty else { return }
      do {
        self.publish(try await self.store.confirmCanonicalImport(preview))
        self.state.importPreviewData = nil
        self.state.importPreview = nil
        self.state.isImportPreviewPresented = false
        self.state.errorMessage = nil
        self.state.statusMessage = "Dictionary imported."
      } catch PersonalDictionaryStoreError.revisionConflict {
        await self.repreviewAfterRevisionConflict()
      } catch PersonalDictionaryStoreError.conflictIntroduced {
        self.state.statusMessage = nil
        self.state.errorMessage = "This import would introduce a dictionary conflict."
      } catch {
        self.state.statusMessage = nil
        self.state.errorMessage = Self.message(for: error, action: .confirmImport)
      }
    }
  }

  func cancelImportPreview() {
    state.importPreviewData = nil
    state.importPreview = nil
    state.isImportPreviewPresented = false
    clearMessages()
  }

  func handleFileOperationFailure(_ error: Error) {
    let cocoaError = error as NSError
    if cocoaError.domain == NSCocoaErrorDomain,
      cocoaError.code == CocoaError.Code.userCancelled.rawValue
    {
      return
    }
    state.statusMessage = nil
    state.errorMessage = if error as? PersonalDictionaryStoreError == .fileTooLarge {
      "That dictionary file is too large."
    } else {
      "Could not complete the dictionary file operation."
    }
  }

  private func mutate(
    expectedRevision: UInt64,
    mutation: PersonalDictionaryMutation,
    action: Action
  ) async {
    await applyMutation(
      expectedRevision: expectedRevision,
      mutation: mutation,
      action: action,
      operation: { expectedRevision, mutation in
        try await self.store.mutate(expectedRevision: expectedRevision, mutation)
      }
    )
  }

  private func recordSavedAliases(
    _ typed: Set<String>, removed: Set<String> = [], entry: PersonalDictionaryEntry
  ) async {
    guard errorMessage == nil, !typed.isEmpty || !removed.isEmpty else { return }
    do {
      try await recordAliasChanges?(typed, removed, entry)
    } catch {
      state.errorMessage = "Word saved, but Fleck could not save replacement settings."
    }
  }

  private func mutateEntryEditor(
    expectedRevision: UInt64,
    mutation: PersonalDictionaryMutation,
    action: Action
  ) async {
    await applyMutation(
      expectedRevision: expectedRevision,
      mutation: mutation,
      action: action,
      operation: entryMutation
    )
  }

  private func applyMutation(
    expectedRevision: UInt64,
    mutation: PersonalDictionaryMutation,
    action: Action,
    operation: EntryMutation
  ) async {
    do {
      publish(try await operation(expectedRevision, mutation))
      clearMessages()
    } catch PersonalDictionaryStoreError.revisionConflict {
      do {
        publish(try await store.publishedSnapshot())
        state.statusMessage = nil
        state.errorMessage = "Dictionary changed; try again."
      } catch {
        state.statusMessage = nil
        state.errorMessage = Self.message(for: error, action: .load)
      }
    } catch {
      state.statusMessage = nil
      state.errorMessage = Self.message(for: error, action: action)
    }
  }

  private func repreviewAfterRevisionConflict() async {
    guard let data = importPreviewData else {
      state.importPreview = nil
      state.isImportPreviewPresented = false
      state.statusMessage = nil
      state.errorMessage = "Dictionary changed; import it again."
      return
    }
    state.importPreview = nil
    do {
      publish(try await store.publishedSnapshot())
      state.importPreview = try await store.previewCanonicalImport(data)
      state.errorMessage = nil
      state.statusMessage = "Dictionary changed; review the updated preview."
    } catch {
      state.errorMessage = Self.message(for: error, action: .previewImport)
      state.statusMessage = nil
    }
  }

  private func publish(_ published: PersonalDictionaryPublishedSnapshot) {
    state.revision = published.snapshot.revision
    state.entries = Self.sorted(published.snapshot.entries)
    state.suggestions = Self.sorted(published.snapshot.suggestions)
  }

  private func clearMessages() {
    state.errorMessage = nil
    state.statusMessage = nil
  }

  private func matchingRows<Row>(
    _ rows: [Row],
    preferredForm: KeyPath<Row, String>,
    alternatives: KeyPath<Row, [String]>
  ) -> [Row] {
    let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !query.isEmpty else { return rows }
    let foldedQuery = Self.normalized(query)
    func matches(_ value: String) -> Bool { Self.normalized(value).contains(foldedQuery) }
    return rows.filter {
      matches($0[keyPath: preferredForm]) || $0[keyPath: alternatives].contains(where: matches)
    }
  }

  private func enqueue(_ operation: @escaping @MainActor () async -> Void) async {
    let previous = mutationTail
    let task = Task { @MainActor in
      await previous?.value
      await operation()
    }
    mutationTail = task
    await task.value
  }

  private static func previewRow(_ change: PersonalDictionaryImportChange)
    -> ImportPreviewRow
  {
    switch change {
    case .addEntry(let entry):
      row(action: .add, entry: entry)
    case .updateEntry(_, let imported):
      row(action: .update, entry: imported)
    case .omitEntry(let entry):
      row(action: .omit, entry: entry)
    case .addSuggestion(let suggestion):
      row(action: .add, suggestion: suggestion)
    case .updateSuggestion(_, let imported):
      row(action: .update, suggestion: imported)
    case .omitSuggestion(let suggestion):
      row(action: .omit, suggestion: suggestion)
    }
  }

  private static func row(
    action: ImportPreviewRow.Action,
    entry: PersonalDictionaryEntry
  ) -> ImportPreviewRow {
    ImportPreviewRow(
      id: "entry-\(action.rawValue)-\(entry.id.uuidString)",
      action: action,
      kind: .entry,
      title: entry.preferredForm,
      detail: entry.aliases.isEmpty ? nil : entry.aliases.joined(separator: ", ")
    )
  }

  private static func row(
    action: ImportPreviewRow.Action,
    suggestion: PersonalDictionarySuggestion
  ) -> ImportPreviewRow {
    ImportPreviewRow(
      id: "suggestion-\(action.rawValue)-\(suggestion.id.uuidString)",
      action: action,
      kind: .suggestion,
      title: suggestion.preferredForm,
      detail: suggestion.observedForms.isEmpty
        ? nil
        : suggestion.observedForms.joined(separator: ", ")
    )
  }

  private static func parseAliases(_ text: String) -> [String] {
    var seen = Set<String>()
    return text
      .components(separatedBy: CharacterSet(charactersIn: ",\n"))
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
      .filter { seen.insert(normalized($0)).inserted }
  }

  private static func sorted(_ entries: [PersonalDictionaryEntry])
    -> [PersonalDictionaryEntry]
  {
    entries.sorted { lhs, rhs in
      stableLess(lhs.preferredForm, lhs.id, rhs.preferredForm, rhs.id)
    }
  }

  private static func sorted(_ suggestions: [PersonalDictionarySuggestion])
    -> [PersonalDictionarySuggestion]
  {
    suggestions.sorted { lhs, rhs in
      stableLess(lhs.preferredForm, lhs.id, rhs.preferredForm, rhs.id)
    }
  }

  private static func stableLess(
    _ lhs: String,
    _ lhsID: UUID,
    _ rhs: String,
    _ rhsID: UUID
  ) -> Bool {
    let left = normalized(lhs)
    let right = normalized(rhs)
    if left != right { return left < right }
    if lhs != rhs { return lhs < rhs }
    return lhsID.uuidString < rhsID.uuidString
  }

  private static let normalizationLocale = Locale(identifier: "en_US_POSIX")

  private static func normalized(_ value: String) -> String {
    value.folding(options: [.caseInsensitive], locale: normalizationLocale)
  }

  enum Action {
    case load
    case entry
    case suggestion
    case exportDictionary
    case previewImport
    case confirmImport
  }

  static func message(for error: Error, action: Action) -> String {
    switch error as? PersonalDictionaryStoreError {
    case .invalidTransfer:
      "That file is not a valid Fleck dictionary."
    case .revisionConflict:
      "Dictionary changed; try again."
    case .revisionOverflow:
      "Personal dictionary cannot accept another change."
    case .conflictIntroduced:
      "This change would introduce a dictionary conflict."
    case .invalidEntry:
      "Check the preferred form and aliases."
    case .invalidSuggestion:
      "Could not update that suggestion."
    case .invalidSnapshot, .unsupportedSchemaVersion:
      "Could not apply that dictionary change."
    case .missingEntry:
      "That entry is no longer available."
    case .missingSuggestion:
      "That suggestion is no longer available."
    case .corruptData:
      "Dictionary data is corrupted."
    case .fileTooLarge:
      "That dictionary file is too large."
    case .publicationFailed:
      action == .exportDictionary
        ? "Could not export the personal dictionary."
        : "Could not save personal dictionary. Try again."
    case nil:
      switch action {
      case .previewImport, .confirmImport: "Could not read that dictionary file."
      case .exportDictionary: "Could not export the personal dictionary."
      default: "Could not update personal dictionary. Try again."
      }
    }
  }
}
