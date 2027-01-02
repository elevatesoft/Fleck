import AppKit
import CoreGraphics
import Foundation
import FleckCore
import os
import SwiftUI
import Testing

@testable import FleckApp

@Test @MainActor
func personalDictionarySettingsLoadsAllEntriesAndSuggestionsInStableOrder() async throws {
  let root = temporarySettingsDictionaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PersonalDictionaryStore(rootURL: root)
  try await store.upsert(settingsEntry(3, "zeta", aliases: ["Last term"]))
  try await store.upsert(settingsEntry(2, "Alpha", enabled: false))
  try await store.upsert(settingsEntry(1, "alpha", aliases: ["First term"]))
  try await store.recordSuggestion(settingsSuggestion(5, "Beta", observed: ["B term"]))
  let viewModel = PersonalDictionarySettingsViewModel(store: store)

  await viewModel.load()

  #expect(viewModel.revision == 4)
  #expect(viewModel.entries.map(\.id) == [settingsUUID(2), settingsUUID(1), settingsUUID(3)])
  #expect(viewModel.suggestions.map(\.preferredForm) == ["Beta"])
  #expect(
    viewModel.visibleEntries.map(\.id) == [settingsUUID(2), settingsUUID(1), settingsUUID(3)]
  )
  #expect(viewModel.visibleEntries.map(\.isEnabled) == [false, true, true])
  #expect(viewModel.visibleSuggestions.isEmpty)

  viewModel.query = "FIRST TERM"
  #expect(viewModel.visibleEntries.map(\.preferredForm) == ["alpha"])

  viewModel.filter = .suggestions
  viewModel.query = "b TERM"
  #expect(viewModel.visibleEntries.isEmpty)
  #expect(viewModel.visibleSuggestions.map(\.preferredForm) == ["Beta"])
  #expect(viewModel.errorMessage == nil)
}

@Test @MainActor
func personalDictionaryVocabularyProjectionKeepsAccentSensitiveSearchAndRefreshesOnLoad() async throws {
  let root = temporarySettingsDictionaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PersonalDictionaryStore(rootURL: root)
  try await store.upsert(settingsEntry(1, "Café"))
  try await store.upsert(settingsEntry(2, "Counter", aliases: ["CAFÉ STOP"]))
  try await store.upsert(settingsEntry(3, "Cafe"))
  try await store.recordSuggestion(settingsSuggestion(4, "Meeting", observed: ["Café table"]))
  let viewModel = PersonalDictionarySettingsViewModel(store: store)
  await viewModel.load()

  viewModel.query = " \n CAFÉ \t"
  #expect(viewModel.visibleEntries.map(\.id) == [settingsUUID(1), settingsUUID(2)])
  #expect(viewModel.visibleSuggestions.isEmpty)

  viewModel.filter = .suggestions
  #expect(viewModel.visibleEntries.isEmpty)
  #expect(viewModel.visibleSuggestions.map(\.id) == [settingsUUID(4)])
  viewModel.query = "cafe"
  #expect(viewModel.visibleSuggestions.isEmpty)

  viewModel.filter = .all
  #expect(viewModel.visibleEntries.map(\.id) == [settingsUUID(3)])
  let revision = viewModel.revision
  try await store.upsert(settingsEntry(3, "Library"))
  await viewModel.load()
  #expect(viewModel.revision > revision)
  #expect(viewModel.visibleEntries.isEmpty)
  viewModel.query = "\n \t"
  #expect(viewModel.visibleEntries == viewModel.entries)
}

@Test @MainActor
func personalDictionarySuggestionsTabSurvivesDismissingItsLastSuggestion() async throws {
  let root = temporarySettingsDictionaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PersonalDictionaryStore(rootURL: root)
  let firstSuggestion = settingsSuggestion(1, "First suggestion")
  let lastSuggestion = settingsSuggestion(2, "Last suggestion")
  try await store.recordSuggestion(firstSuggestion)
  try await store.recordSuggestion(lastSuggestion)
  let viewModel = PersonalDictionarySettingsViewModel(store: store)

  #expect(viewModel.suggestions.isEmpty)
  await viewModel.load()
  #expect(viewModel.suggestions.count == 2)

  await viewModel.dismissSuggestion(
    id: firstSuggestion.id,
    expectedRevision: viewModel.revision
  )
  #expect(viewModel.suggestions.count == 1)

  viewModel.filter = .suggestions
  await viewModel.dismissSuggestion(
    id: lastSuggestion.id,
    expectedRevision: viewModel.revision
  )
  #expect(viewModel.suggestions.isEmpty)
  #expect(viewModel.filter == .suggestions)
  #expect(viewModel.visibleEntries.isEmpty)
}

@Test @MainActor
func personalDictionarySettingsBindsAddEnableAndDeleteToDisplayedRevision() async throws {
  let root = temporarySettingsDictionaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PersonalDictionaryStore(rootURL: root)
  let viewModel = PersonalDictionarySettingsViewModel(store: store)
  await viewModel.load()

  await viewModel.add(
    preferredForm: "  FleckApp \n",
    aliases: " fleck app, Fleck application\n fleck app ",
    expectedRevision: viewModel.revision
  )
  #expect(viewModel.revision == 1)
  #expect(viewModel.entries[0].preferredForm == "FleckApp")
  #expect(viewModel.entries[0].aliases == ["fleck app", "Fleck application"])

  let id = viewModel.entries[0].id
  let enabledRevision = viewModel.revision
  await viewModel.setEnabled(false, id: id, expectedRevision: enabledRevision)
  #expect(viewModel.revision == 2)
  #expect(viewModel.entries[0].isEnabled == false)

  await viewModel.delete(id: id, expectedRevision: viewModel.revision)
  #expect(viewModel.revision == 3)
  #expect(viewModel.entries.isEmpty)
  #expect(viewModel.errorMessage == nil)
}

@Test @MainActor
func personalDictionarySettingsPriorityUsesDisplayedRevisionAndPersists() async throws {
  let root = temporarySettingsDictionaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PersonalDictionaryStore(rootURL: root)
  let entry = settingsEntry(11, "Fleck")
  try await store.upsert(entry)
  let viewModel = PersonalDictionarySettingsViewModel(store: store)
  await viewModel.load()

  await viewModel.setPriority(true, id: entry.id, expectedRevision: viewModel.revision)

  #expect(viewModel.entries.first?.isPriority == true)
  #expect(viewModel.errorMessage == nil)

  let reloadedViewModel = PersonalDictionarySettingsViewModel(store: store)
  await reloadedViewModel.load()
  #expect(reloadedViewModel.entries.first?.isPriority == true)
}

@Test @MainActor
func personalDictionarySettingsDoesNotRebaseConcurrentPriorityChanges() async throws {
  let root = temporarySettingsDictionaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PersonalDictionaryStore(rootURL: root)
  let entry = settingsEntry(12, "Dictionary")
  try await store.upsert(entry)
  let viewModel = PersonalDictionarySettingsViewModel(store: store)
  await viewModel.load()
  let displayedRevision = viewModel.revision

  _ = try await store.mutate(
    expectedRevision: displayedRevision,
    .setPriority(true, id: entry.id)
  )
  await viewModel.setPriority(false, id: entry.id, expectedRevision: displayedRevision)

  #expect(viewModel.revision == displayedRevision + 1)
  #expect(viewModel.entries.first?.isPriority == true)
  #expect(viewModel.errorMessage == "Dictionary changed; try again.")
}

@Test @MainActor
func personalDictionaryRowDeletionWaitsForConfirmationBeforeMutating() async throws {
  let root = temporarySettingsDictionaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PersonalDictionaryStore(rootURL: root)
  let entry = settingsEntry(13, "Remove only after confirmation")
  try await store.upsert(entry)
  let viewModel = PersonalDictionarySettingsViewModel(store: store)
  await viewModel.load()
  let displayedRevision = viewModel.revision

  viewModel.requestEntryDeletion(entry, expectedRevision: displayedRevision)

  #expect(viewModel.pendingEntryDeletion?.id == entry.id)
  #expect(viewModel.pendingEntryDeletion?.expectedRevision == displayedRevision)
  #expect(viewModel.entries.map(\.id) == [entry.id])
  #expect(viewModel.revision == displayedRevision)

  viewModel.cancelEntryDeletion()
  #expect(viewModel.pendingEntryDeletion == nil)
  #expect(viewModel.entries.map(\.id) == [entry.id])
  #expect(viewModel.revision == displayedRevision)

  viewModel.requestEntryDeletion(entry, expectedRevision: displayedRevision)
  await viewModel.confirmEntryDeletion()

  #expect(viewModel.pendingEntryDeletion == nil)
  #expect(!viewModel.isEntryDeletionInFlight)
  #expect(viewModel.entries.isEmpty)
  #expect(viewModel.revision == displayedRevision + 1)
}

@Test @MainActor
func personalDictionaryRowDeletionRejectsAStaleDisplayedRevision() async throws {
  let root = temporarySettingsDictionaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PersonalDictionaryStore(rootURL: root)
  let entry = settingsEntry(14, "Concurrent delete")
  try await store.upsert(entry)
  let viewModel = PersonalDictionarySettingsViewModel(store: store)
  await viewModel.load()
  let displayedRevision = viewModel.revision
  viewModel.requestEntryDeletion(entry, expectedRevision: displayedRevision)

  _ = try await store.mutate(
    expectedRevision: displayedRevision,
    .upsert(settingsEntry(15, "Newer entry"))
  )
  await viewModel.confirmEntryDeletion()

  #expect(viewModel.entries.map(\.id) == [entry.id, settingsUUID(15)])
  #expect(viewModel.revision == displayedRevision + 1)
  #expect(viewModel.errorMessage == "Dictionary changed; try again.")
}

@Test @MainActor
func personalDictionaryNativeConfirmationClaimsDeletionBeforeDismissal() async throws {
  let root = temporarySettingsDictionaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PersonalDictionaryStore(rootURL: root)
  let deletedEntry = settingsEntry(87, "Delete after native confirmation")
  let retainedEntry = settingsEntry(88, "Keep after native confirmation")
  try await store.upsert(deletedEntry)
  try await store.upsert(retainedEntry)
  let gate = PersonalDictionaryEntryMutationGate(store: store)
  let viewModel = PersonalDictionarySettingsViewModel(
    store: store,
    entryMutation: { revision, mutation in
      try await gate.perform(expectedRevision: revision, mutation: mutation)
    }
  )
  var mutationGateCleanupCompleted = false
  defer {
    if !mutationGateCleanupCompleted {
      Task { @MainActor in
        _ = await releaseAndWaitForPersonalDictionaryDeletion(gate, viewModel: viewModel)
      }
    }
  }
  await viewModel.load()
  let displayedRevision = viewModel.revision

  let (window, host) = await hostedPersonalDictionarySettingsSection(
    viewModel: viewModel,
    size: NSSize(width: 540, height: 500)
  )
  window.acceptsMouseMovedEvents = true
  defer {
    window.contentView = nil
    window.orderOut(nil)
  }

  let rowIdentifier = "settings-vocabulary-entry-frame-\(deletedEntry.id.uuidString)"
  let row = try #require(
    personalDictionarySettingsView(
      withAccessibilityIdentifier: rowIdentifier,
      in: host
    )
  )
  let hoverActionID = "settings-vocabulary-entry-copy-\(deletedEntry.id.uuidString)"

  let screenCandidate = window.screen ?? NSScreen.screens.first
  if screenCandidate == nil {
    print(
      personalDictionaryDeleteAdmissionDiagnostic(
        row: row,
        entryID: deletedEntry.id,
        deleteIdentifier: hoverActionID,
        in: host,
        window: window,
        viewModel: viewModel
      )
    )
  }
  let screen = try #require(screenCandidate)
  boundPersonalDictionaryDeleteAdmissionViewport(
    window: window,
    host: host,
    screen: screen,
    contentSize: NSSize(width: 540, height: 620)
  )
  await settlePersonalDictionarySettingsHost(host)

  let application = NSApplication.shared
  application.activate(ignoringOtherApps: true)
  window.makeKeyAndOrderFront(nil)
  await settlePersonalDictionarySettingsHost(host)
  window.displayIfNeeded()
  host.displayIfNeeded()
  let geometryBeforePointer = personalDictionaryDeletePointerState(
    row: row,
    in: host,
    window: window
  )
  let windowIsActiveAndKey =
    application.isActive && window.isKeyWindow && application.keyWindow === window
      && window.isVisible
  let initialGeometryIsVisible = geometryBeforePointer.windowWithinVisibleFrame
    && geometryBeforePointer.rowFullyVisible
  if !windowIsActiveAndKey || !initialGeometryIsVisible {
    print(
      personalDictionaryDeleteAdmissionDiagnostic(
        row: row,
        entryID: deletedEntry.id,
        deleteIdentifier: hoverActionID,
        in: host,
        window: window,
        viewModel: viewModel
      )
    )
  }
  try #require(windowIsActiveAndKey && initialGeometryIsVisible)

  let pointerOutsideRows = NSPoint(
    x: host.visibleRect.minX + 8,
    y: host.isFlipped ? host.visibleRect.minY + 8 : host.visibleRect.maxY - 8
  )
  let outsideRowsScreenPoint = personalDictionaryScreenPoint(
    fromHostPoint: pointerOutsideRows,
    host: host,
    window: window
  )
  let offRowPointIsVisible = host.visibleRect.contains(pointerOutsideRows)
    && screen.visibleFrame.contains(outsideRowsScreenPoint)
    && window.frame.contains(outsideRowsScreenPoint)
  if !offRowPointIsVisible || geometryBeforePointer.rowFrame.contains(pointerOutsideRows) {
    print(
      personalDictionaryDeleteAdmissionDiagnostic(
        row: row,
        entryID: deletedEntry.id,
        deleteIdentifier: hoverActionID,
        in: host,
        window: window,
        viewModel: viewModel
      )
    )
  }
  try #require(
    offRowPointIsVisible && !geometryBeforePointer.rowFrame.contains(pointerOutsideRows)
  )
  try await movePersonalDictionaryDeleteAdmissionPointer(
    to: pointerOutsideRows,
    in: host,
    window: window,
    screen: screen,
    row: row,
    entryID: deletedEntry.id,
    deleteIdentifier: hoverActionID,
    viewModel: viewModel
  )
  await settlePersonalDictionarySettingsHost(host)
  let geometryAfterExit = personalDictionaryDeletePointerState(
    row: row,
    in: host,
    window: window
  )
  let pointerReachedOffRowPoint = personalDictionaryScreenPointsAreNear(
    geometryAfterExit.pointerOnScreen,
    outsideRowsScreenPoint
  )
  let pointerActuallyExitedRow = !geometryAfterExit.rowFrame.contains(geometryAfterExit.pointerInHost)
    && geometryAfterExit.pointerWithinVisibleFrame
    && geometryAfterExit.pointerInsideWindow
    && geometryAfterExit.pointerInsideHost
  if !pointerReachedOffRowPoint || !pointerActuallyExitedRow {
    print(
      personalDictionaryDeleteAdmissionDiagnostic(
        row: row,
        entryID: deletedEntry.id,
        deleteIdentifier: hoverActionID,
        in: host,
        window: window,
        viewModel: viewModel
      )
    )
  }
  try #require(pointerReachedOffRowPoint && pointerActuallyExitedRow)

  let rowCenter = NSPoint(
    x: geometryAfterExit.rowFrame.midX,
    y: geometryAfterExit.rowFrame.midY
  )
  let rowCenterScreenPoint = personalDictionaryScreenPoint(
    fromHostPoint: rowCenter,
    host: host,
    window: window
  )
  if !geometryAfterExit.rowFullyVisible || !screen.visibleFrame.contains(rowCenterScreenPoint) {
    print(
      personalDictionaryDeleteAdmissionDiagnostic(
        row: row,
        entryID: deletedEntry.id,
        deleteIdentifier: hoverActionID,
        in: host,
        window: window,
        viewModel: viewModel
      )
    )
  }
  try #require(
    geometryAfterExit.rowFullyVisible && screen.visibleFrame.contains(rowCenterScreenPoint)
  )
  try await movePersonalDictionaryDeleteAdmissionPointer(
    to: rowCenter,
    in: host,
    window: window,
    screen: screen,
    row: row,
    entryID: deletedEntry.id,
    deleteIdentifier: hoverActionID,
    viewModel: viewModel
  )
  await settlePersonalDictionarySettingsHost(host)
  window.displayIfNeeded()
  host.displayIfNeeded()
  let geometryAfterEntry = personalDictionaryDeletePointerState(
    row: row,
    in: host,
    window: window
  )
  let pointerReachedRowCenter = personalDictionaryScreenPointsAreNear(
    geometryAfterEntry.pointerOnScreen,
    rowCenterScreenPoint
  )
  let pointerEnteredRow = geometryAfterEntry.rowFrame.contains(geometryAfterEntry.pointerInHost)
  let windowRemainsActiveAndKey =
    application.isActive && window.isKeyWindow && application.keyWindow === window
      && window.isVisible
  let entryGeometryIsValid = pointerReachedRowCenter && pointerEnteredRow
    && geometryAfterEntry.pointerHitsOwnedContentSubtree
    && geometryAfterEntry.pointerWithinVisibleFrame
    && geometryAfterEntry.pointerInsideWindow
    && geometryAfterEntry.pointerInsideHost
    && geometryAfterEntry.windowWithinVisibleFrame
    && geometryAfterEntry.rowFullyVisible
  if !entryGeometryIsValid || !windowRemainsActiveAndKey {
    print(
      personalDictionaryDeleteAdmissionDiagnostic(
        row: row,
        entryID: deletedEntry.id,
        deleteIdentifier: hoverActionID,
        in: host,
        window: window,
        viewModel: viewModel
      )
    )
  }
  try #require(entryGeometryIsValid && windowRemainsActiveAndKey)
  try await requirePersonalDictionaryDeleteAccessibilityElement(
    hoverActionID,
    row: row,
    entryID: deletedEntry.id,
    in: host,
    window: window,
    viewModel: viewModel
  )
  try requirePersonalDictionaryDeletePointerAdmission(
    row: row,
    entryID: deletedEntry.id,
    deleteIdentifier: hoverActionID,
    in: host,
    window: window,
    viewModel: viewModel
  )
  let editFrame = try personalDictionaryProbeFrame(
    "settings-vocabulary-edit-frame-\(deletedEntry.id.uuidString)", in: host
  )
  try sendPersonalDictionaryMouseClick(
    at: NSPoint(x: editFrame.midX, y: editFrame.midY), in: host, window: window
  )
  await settlePersonalDictionarySettingsHost(host)
  #expect(viewModel.entryEdit?.id == deletedEntry.id)
  #expect(viewModel.pendingEntryDeletion == nil)
  let deleteID = "settings-vocabulary-editor-delete"
  try clickPersonalDictionaryControlAtPaddedEdge(deleteID, in: host, window: window)
  await settlePersonalDictionarySettingsHost(host)
  #expect(viewModel.pendingEntryDeletion?.id == deletedEntry.id)

  let cancelID = "settings-vocabulary-delete-cancellation"
  let (cancelWindow, cancelHost) = try #require(
    personalDictionarySettingsSheet(
      attachedTo: window,
      containingAccessibilityIdentifier: cancelID
    )
  )
  let cancelFrame = try personalDictionarySettingsAccessibilityFrame(cancelID, in: cancelHost)
  let cancelBounds = personalDictionaryHostFrame(fromScreenFrame: cancelFrame, in: cancelHost)
  try sendPersonalDictionaryMouseClick(
    at: NSPoint(x: cancelBounds.midX, y: cancelBounds.midY),
    in: cancelHost,
    window: cancelWindow
  )

  #expect(viewModel.pendingEntryDeletion == nil)
  #expect(!viewModel.isEntryDeletionInFlight)
  #expect(viewModel.entries.map(\.id) == [deletedEntry.id, retainedEntry.id])
  #expect(viewModel.revision == displayedRevision)
  #expect(await gate.requestCount == 0)
  await settlePersonalDictionarySettingsHost(host)

  #expect(viewModel.entryEdit?.id == deletedEntry.id)
  try clickPersonalDictionaryControlAtPaddedEdge(deleteID, in: host, window: window)
  await settlePersonalDictionarySettingsHost(host)

  let confirmID = "settings-vocabulary-delete-confirmation"
  let (confirmWindow, confirmHost) = try #require(
    personalDictionarySettingsSheet(
      attachedTo: window,
      containingAccessibilityIdentifier: confirmID
    )
  )
  #expect(window.attachedSheet === confirmWindow)
  #expect(confirmWindow.sheetParent === window)
  #expect(cancelWindow !== window.attachedSheet)
  #expect(cancelWindow.sheetParent == nil)
  #expect(cancelWindow.parent == nil)
  let confirmFrame = try personalDictionarySettingsAccessibilityFrame(confirmID, in: confirmHost)
  let confirmBounds = personalDictionaryHostFrame(fromScreenFrame: confirmFrame, in: confirmHost)
  do {
    try sendPersonalDictionaryMouseClick(
      at: NSPoint(x: confirmBounds.midX, y: confirmBounds.midY),
      in: confirmHost,
      window: confirmWindow
    )

    let gateClock = ContinuousClock()
    let gateDeadline = gateClock.now.advanced(by: .seconds(2))
    while gateClock.now < gateDeadline {
      if await gate.requestCount > 0 { break }
      try await gateClock.sleep(
        until: min(gateDeadline, gateClock.now.advanced(by: .milliseconds(10)))
      )
    }
    let mutationRequestCount = await gate.requestCount
    try #require(mutationRequestCount == 1)
    #expect(viewModel.pendingEntryDeletion == nil)
    #expect(viewModel.isEntryDeletionInFlight)
    #expect(viewModel.entries.map(\.id) == [deletedEntry.id, retainedEntry.id])
    #expect(viewModel.revision == displayedRevision)
    #expect(viewModel.claimEntryDeletionConfirmation() == nil)
    viewModel.requestEntryDeletion(retainedEntry, expectedRevision: displayedRevision)
    viewModel.cancelEntryDeletion()
    #expect(viewModel.pendingEntryDeletion == nil)
    #expect(viewModel.isEntryDeletionInFlight)
    #expect(await gate.requestCount == 1)

    let completed = await releaseAndWaitForPersonalDictionaryDeletion(gate, viewModel: viewModel)
    mutationGateCleanupCompleted = true
    #expect(completed)
  } catch {
    let completed = await releaseAndWaitForPersonalDictionaryDeletion(gate, viewModel: viewModel)
    mutationGateCleanupCompleted = true
    #expect(completed)
    throw error
  }

  #expect(await gate.requestCount == 1)
  #expect(!viewModel.isEntryDeletionInFlight)
  #expect(viewModel.entries.map(\.id) == [retainedEntry.id])
  #expect(viewModel.revision == displayedRevision + 1)
  #expect(viewModel.errorMessage == nil)
  #expect(viewModel.entryEdit == nil)
}

@Test(arguments: [
  (["Flex"], ["FFlex", "FlFlex", "FlaFlex", "FlagFlex", "Flag,Flex"], ["Flag", "Flex"]),
  (["Flex", "Flec"], ["Flec", "Flec, Flex"], ["Flec", "Flex"]),
  (["Flex", "Flec"], ["FlexFlec", "  FLEX\nFlec"], ["FLEX", "Flec"]),
])
@MainActor
func personalDictionaryEntryEditorPreservesLearnedAliasProvenance(
  originalAliases: [String], edits: [String], expected: [String]
) async throws {
  let root = temporarySettingsDictionaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PersonalDictionaryStore(rootURL: root)
  let entry = PersonalDictionaryEntry(preferredForm: "Fleck", aliases: originalAliases, origin: .suggested)
  try await store.upsert(entry)
  let flex = VocabularyLearnedSpelling(entryID: entry.id, alias: "Flex")
  let flag = VocabularyLearnedSpelling(entryID: entry.id, alias: "Flag")
  let flec = VocabularyLearnedSpelling(entryID: entry.id, alias: "Flec")
  var state = VocabularyEditLearningState()
  state.learned = [flex]
  let learningFile = store.fileURL.deletingLastPathComponent().appendingPathComponent("vocabulary-learning.json")
  try JSONEncoder().encode(state).write(to: learningFile)
  let learner = VocabularyEditLearner(store: store, isKnownWord: { _ in false })
  let viewModel = PersonalDictionarySettingsViewModel(store: store)
  viewModel.recordAliasChanges = { typed, removed, saved in
    try await learner.recordAliasChanges(typed: typed, removed: removed, entryID: saved.id, origin: saved.origin)
  }
  await viewModel.load()
  viewModel.beginEditingEntry(entry)
  for edit in edits { viewModel.entryEditAliases = edit }
  await viewModel.submitEntryEdit()
  #expect(viewModel.errorMessage == nil)
  let edited = try #require(viewModel.entries.first)
  #expect(edited.aliases == expected)
  state = VocabularyEditLearner.replacementPolicy(store: store)
  #expect(state.learned.contains(flex))
  #expect(!state.typed.contains(flex))
  #expect(!state.typed.contains(flec))
  #expect(state.typed.contains(flag) == expected.contains("Flag"))

  viewModel.beginEditingEntry(edited)
  viewModel.entryEditAliases = expected.filter { $0.lowercased() != "flex" }.joined(separator: ", ")
  await viewModel.submitEntryEdit()
  #expect(viewModel.errorMessage == nil)
  #expect(!VocabularyEditLearner.replacementPolicy(store: store).learned.contains(flex))
  let withoutFlex = try #require(viewModel.entries.first)
  viewModel.beginEditingEntry(withoutFlex)
  viewModel.entryEditAliases = (withoutFlex.aliases + ["Flex"]).joined(separator: ", ")
  await viewModel.submitEntryEdit()
  #expect(viewModel.errorMessage == nil)
  state = VocabularyEditLearner.replacementPolicy(store: store)
  #expect(!state.learned.contains(flex))
  #expect(state.typed.contains(flex))
}

@Test @MainActor
func personalDictionaryEntryEditorPreservesIdentityAndMetadataWhenSavingCorrections() async throws {
  let root = temporarySettingsDictionaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PersonalDictionaryStore(rootURL: root)
  let original = PersonalDictionaryEntry(
    id: settingsUUID(9),
    preferredForm: "Fleck",
    aliases: ["flick"],
    localeIdentifier: "en-GB",
    isPriority: true,
    isEnabled: false,
    origin: .suggested,
    usage: .init(useCount: 12, lastUsedAt: Date(timeIntervalSince1970: 4_200))
  )
  try await store.upsert(original)
  let viewModel = PersonalDictionarySettingsViewModel(store: store)
  await viewModel.load()

  viewModel.beginEditingEntry(original)
  #expect(viewModel.entryEdit?.id == original.id)
  #expect(viewModel.entryEdit?.isNew == false)
  #expect(viewModel.entryEditAliases == "flick")
  viewModel.entryEditPreferredForm = "Fleck App"
  viewModel.entryEditAliases = "flick app, fleck application\nflick app"
  await viewModel.submitEntryEdit()

  let saved = try #require(viewModel.entries.first)
  #expect(saved.id == original.id)
  #expect(saved.preferredForm == "Fleck App")
  #expect(saved.aliases == ["flick app", "fleck application"])
  #expect(saved.localeIdentifier == original.localeIdentifier)
  #expect(saved.isPriority == original.isPriority)
  #expect(saved.isEnabled == original.isEnabled)
  #expect(saved.origin == original.origin)
  #expect(saved.usage == original.usage)
  #expect(viewModel.entryEdit == nil)
}

@Test @MainActor
func personalDictionaryKeepsAnUnsavedEditWhenAnotherWordIsOpened() async throws {
  let root = temporarySettingsDictionaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PersonalDictionaryStore(rootURL: root)
  let first = settingsEntry(1, "Fleck", aliases: ["flick"])
  let second = settingsEntry(2, "Kafka", aliases: ["calf ka"])
  try await store.upsert(first)
  try await store.upsert(second)
  let viewModel = PersonalDictionarySettingsViewModel(store: store)
  await viewModel.load()

  viewModel.beginEditingEntry(first)
  viewModel.beginEditingEntry(second)
  #expect(viewModel.entryEdit?.id == second.id)

  viewModel.entryEditAliases = "calf ka, cough ka"
  viewModel.beginEditingEntry(first)
  viewModel.beginAddingEntry()
  #expect(viewModel.entryEdit?.id == second.id)
  #expect(viewModel.entryEditAliases == "calf ka, cough ka")
  #expect(viewModel.statusMessage == "Save or cancel this change first.")
  #expect(viewModel.unsavedEditReminder == 2)

  viewModel.cancelEntryEdit()
  viewModel.beginAddingEntry()
  #expect(viewModel.entryEdit?.isNew == true)
}

@Test @MainActor
func personalDictionaryExportsWordsFromTheSuggestionsTab() async throws {
  let root = temporarySettingsDictionaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PersonalDictionaryStore(rootURL: root)
  try await store.upsert(settingsEntry(1, "Fleck", aliases: ["flick"]))
  let viewModel = PersonalDictionarySettingsViewModel(store: store)
  await viewModel.load()

  viewModel.filter = .suggestions
  await viewModel.prepareCSVExport()
  let csv = String(decoding: try #require(viewModel.csvExportData), as: UTF8.self)
  #expect(csv.contains("Fleck"))
}

@Test @MainActor
func personalDictionaryEntryEditorSavesEmptyReplacesAsSpellingAndConfirmsDeletion() async throws {
  let root = temporarySettingsDictionaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PersonalDictionaryStore(rootURL: root)
  let original = settingsEntry(7, "Parakeet", aliases: ["parrot key"])
  try await store.upsert(original)
  let viewModel = PersonalDictionarySettingsViewModel(store: store)
  await viewModel.load()

  viewModel.beginEditingEntry(original)
  viewModel.entryEditAliases = "  "
  await viewModel.submitEntryEdit()
  #expect(viewModel.entries.first?.aliases == [])

  let saved = try #require(viewModel.entries.first)
  viewModel.beginEditingEntry(saved)
  viewModel.requestEntryDeletion(saved, expectedRevision: viewModel.revision)
  #expect(viewModel.entries.count == 1)
  await viewModel.confirmEntryDeletion()
  #expect(viewModel.entries.isEmpty)
  #expect(viewModel.entryEdit == nil)
}

@Test @MainActor
func personalDictionaryEntryEditorAddsOneWordThroughTheSharedFlow() async throws {
  let root = temporarySettingsDictionaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let viewModel = PersonalDictionarySettingsViewModel(
    store: PersonalDictionaryStore(rootURL: root)
  )
  await viewModel.load()

  viewModel.beginAddingEntry()
  #expect(viewModel.entryEdit?.isNew == true)
  viewModel.entryEditPreferredForm = "Gemma"
  viewModel.entryEditAliases = "Jemma"
  await viewModel.submitEntryEdit()

  #expect(viewModel.entries.map(\.preferredForm) == ["Gemma"])
  #expect(viewModel.entries.first?.aliases == ["Jemma"])
  #expect(viewModel.entries.first?.origin == .manual)
  #expect(viewModel.entries.first?.isEnabled == true)
}

@Test @MainActor
func personalDictionaryEntryEditorAllowsOnlyOneSaveAndKeepsTheActiveEditStable() async throws {
  let root = temporarySettingsDictionaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PersonalDictionaryStore(rootURL: root)
  let gate = PersonalDictionaryEntryMutationGate(store: store)
  let original = settingsEntry(8, "Original")
  try await store.upsert(original)
  let viewModel = PersonalDictionarySettingsViewModel(
    store: store,
    entryMutation: { revision, mutation in
      try await gate.perform(expectedRevision: revision, mutation: mutation)
    }
  )
  await viewModel.load()
  viewModel.beginEditingEntry(original)
  let sessionID = try #require(viewModel.entryEdit?.sessionID)
  viewModel.entryEditPreferredForm = "Saved once"

  let firstSave = Task { await viewModel.submitEntryEdit() }
  await gate.waitUntilStarted()
  #expect(viewModel.isEntryEditMutationInFlight)

  viewModel.cancelEntryEdit()
  viewModel.beginAddingEntry()
  await viewModel.submitEntryEdit()

  #expect(viewModel.entryEdit?.sessionID == sessionID)
  #expect(await gate.requestCount == 1)
  await gate.release()
  await firstSave.value

  #expect(viewModel.entries.map(\.preferredForm) == ["Saved once"])
  #expect(viewModel.entryEdit == nil)
  #expect(!viewModel.isEntryEditMutationInFlight)
}

@Test @MainActor
func personalDictionaryEntryEditorAllowsOnlyOneDeleteWhileMutationIsInFlight() async throws {
  let root = temporarySettingsDictionaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PersonalDictionaryStore(rootURL: root)
  let gate = PersonalDictionaryEntryMutationGate(store: store)
  let original = settingsEntry(6, "Delete once")
  try await store.upsert(original)
  let viewModel = PersonalDictionarySettingsViewModel(
    store: store,
    entryMutation: { revision, mutation in
      try await gate.perform(expectedRevision: revision, mutation: mutation)
    }
  )
  await viewModel.load()
  viewModel.beginEditingEntry(original)
  viewModel.requestEntryDeletion(original, expectedRevision: viewModel.revision)

  let firstDelete = Task { await viewModel.confirmEntryDeletion() }
  await gate.waitUntilStarted()
  viewModel.requestEntryDeletion(original, expectedRevision: viewModel.revision)
  await viewModel.confirmEntryDeletion()

  #expect(viewModel.isEntryDeletionInFlight)
  #expect(viewModel.pendingEntryDeletion == nil)
  #expect(await gate.requestCount == 1)
  await gate.release()
  await firstDelete.value

  #expect(viewModel.entries.isEmpty)
  #expect(viewModel.entryEdit == nil)
  #expect(!viewModel.isEntryDeletionInFlight)
}

@Test @MainActor
func personalDictionaryReloadNeverLetsAnOpenDraftOverwriteANewerChange() async throws {
  let root = temporarySettingsDictionaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PersonalDictionaryStore(rootURL: root)
  let original = settingsEntry(31, "Original")
  try await store.upsert(original)
  let viewModel = PersonalDictionarySettingsViewModel(store: store)
  await viewModel.load()
  viewModel.beginEditingEntry(original)
  viewModel.entryEditPreferredForm = "Edited"

  try await store.setPriority(true, id: original.id)
  await viewModel.refresh()
  await viewModel.submitEntryEdit()

  #expect(viewModel.errorMessage == "Dictionary changed; try again.")
  #expect(viewModel.entries.map(\.preferredForm) == ["Original"])
  #expect(viewModel.entryEditPreferredForm == "Edited")

  await viewModel.refresh()
  #expect(viewModel.errorMessage == "Dictionary changed; try again.")

  viewModel.entryEditIsPriority = true
  await viewModel.submitEntryEdit()
  #expect(viewModel.entries.map(\.preferredForm) == ["Edited"])
  #expect(viewModel.entries.first?.isPriority == true)
  #expect(viewModel.entryEdit == nil)
}

@Test @MainActor
func personalDictionaryEditorStarsOnSaveAndTheStoreAnnouncesEachWrite() async throws {
  let root = temporarySettingsDictionaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PersonalDictionaryStore(rootURL: root)
  let entry = settingsEntry(32, "Starred on save")
  try await store.upsert(entry)
  let viewModel = PersonalDictionarySettingsViewModel(store: store)
  await viewModel.load()

  let announcements = OSAllocatedUnfairLock(initialState: 0)
  let storeURL = viewModel.storeFileURL
  let observation = NotificationCenter.default.addObserver(
    forName: PersonalDictionaryStore.didChangeNotification, object: nil, queue: nil
  ) { notification in
    guard notification.object as? URL == storeURL else { return }
    announcements.withLock { $0 += 1 }
  }
  defer { NotificationCenter.default.removeObserver(observation) }

  viewModel.beginEditingEntry(entry)
  viewModel.entryEditIsPriority = true
  #expect(viewModel.entries.first?.isPriority == false)
  #expect(announcements.withLock { $0 } == 0)
  await viewModel.submitEntryEdit()

  #expect(viewModel.entries.first?.isPriority == true)
  #expect(announcements.withLock { $0 } == 1)
  await viewModel.refresh()
  #expect(announcements.withLock { $0 } == 1)
}

@Test @MainActor
func personalDictionarySettingsDoesNotRebaseConcurrentAddsOntoAnUndisplayedRevision() async {
  let root = temporarySettingsDictionaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let viewModel = PersonalDictionarySettingsViewModel(
    store: PersonalDictionaryStore(rootURL: root)
  )
  await viewModel.load()

  let displayedRevision = viewModel.revision
  await viewModel.add(
    preferredForm: "First",
    aliases: "",
    expectedRevision: displayedRevision
  )
  await viewModel.add(
    preferredForm: "Second",
    aliases: "",
    expectedRevision: displayedRevision
  )

  #expect(viewModel.entries.count == 1)
  #expect(viewModel.revision == 1)
  #expect(viewModel.errorMessage == "Dictionary changed; try again.")
}

@Test @MainActor
func personalDictionarySettingsRecoversLatestRevisionWithoutRetryingConflictedMutation() async throws {
  let root = temporarySettingsDictionaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PersonalDictionaryStore(rootURL: root)
  let entry = settingsEntry(1, "Visible term")
  try await store.upsert(entry)
  let viewModel = PersonalDictionarySettingsViewModel(store: store)
  await viewModel.load()
  let displayedRevision = viewModel.revision

  _ = try await store.mutate(
    expectedRevision: displayedRevision,
    .upsert(settingsEntry(2, "Concurrent term"))
  )
  await viewModel.setEnabled(false, id: entry.id, expectedRevision: displayedRevision)

  #expect(viewModel.revision == displayedRevision + 1)
  #expect(viewModel.entries.map(\.preferredForm) == ["Concurrent term", "Visible term"])
  #expect(viewModel.entries.first(where: { $0.id == entry.id })?.isEnabled == true)
  #expect(viewModel.errorMessage == "Dictionary changed; try again.")
}

@Test @MainActor
func personalDictionarySettingsApprovesAndDismissesSuggestionsExplicitly() async throws {
  let root = temporarySettingsDictionaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PersonalDictionaryStore(rootURL: root)
  let approved = settingsSuggestion(1, "Approved", observed: ["aproved"], count: 8)
  let dismissed = settingsSuggestion(2, "Dismissed", observed: ["dismised"])
  try await store.recordSuggestion(approved)
  try await store.recordSuggestion(dismissed)
  let viewModel = PersonalDictionarySettingsViewModel(store: store)
  await viewModel.load()

  await viewModel.approveSuggestion(id: approved.id, expectedRevision: viewModel.revision)
  #expect(viewModel.entries.first?.id == approved.id)
  #expect(viewModel.entries.first?.origin == .suggested)
  #expect(viewModel.entries.first?.usage.useCount == 8)
  #expect(viewModel.suggestions.map(\.id) == [dismissed.id])

  await viewModel.dismissSuggestion(id: dismissed.id, expectedRevision: viewModel.revision)
  #expect(viewModel.suggestions.isEmpty)
  #expect(viewModel.errorMessage == nil)
}

@Test @MainActor
func personalDictionarySettingsEditAndApproveIsAtomicAndPreservesSuggestionOnFailure() async throws {
  let root = temporarySettingsDictionaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PersonalDictionaryStore(rootURL: root)
  let suggestion = settingsSuggestion(
    2,
    "Suggested",
    observed: ["sugested"],
    count: 4,
    observedAt: Date(timeIntervalSince1970: 4_000)
  )
  try await store.upsert(settingsEntry(1, "Existing", aliases: ["collision"]))
  try await store.recordSuggestion(suggestion)
  let viewModel = PersonalDictionarySettingsViewModel(store: store)
  await viewModel.load()

  await viewModel.editAndApproveSuggestion(
    id: suggestion.id,
    preferredForm: "Collision",
    aliases: "edited, EDITED\nsecond",
    expectedRevision: viewModel.revision
  )

  let failed = try await store.publishedSnapshot()
  #expect(failed.snapshot.entries.map(\.preferredForm) == ["Existing"])
  #expect(failed.snapshot.suggestions.map(\.id) == [suggestion.id])
  #expect(viewModel.errorMessage == "This change would introduce a dictionary conflict.")

  await viewModel.editAndApproveSuggestion(
    id: suggestion.id,
    preferredForm: "Edited suggestion",
    aliases: "edited, EDITED\nsecond",
    expectedRevision: viewModel.revision
  )
  let entry = viewModel.entries.first(where: { $0.id == suggestion.id })
  #expect(entry?.preferredForm == "Edited suggestion")
  #expect(entry?.aliases == ["edited", "second"])
  #expect(entry?.isEnabled == true)
  #expect(entry?.isPriority == false)
  #expect(entry?.origin == .suggested)
  #expect(entry?.usage == .init(useCount: 4, lastUsedAt: suggestion.lastObservedAt))
  #expect(viewModel.suggestions.isEmpty)
}

@Test @MainActor
func personalDictionarySettingsEditAndApproveRetainsDraftForExplicitConflictRetry() async throws {
  let root = temporarySettingsDictionaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PersonalDictionaryStore(rootURL: root)
  let suggestion = settingsSuggestion(2, "Suggested", observed: ["sugested"], count: 3)
  try await store.recordSuggestion(suggestion)
  let viewModel = PersonalDictionarySettingsViewModel(store: store)
  await viewModel.load()
  viewModel.beginEditingSuggestion(suggestion)
  viewModel.suggestionEditPreferredForm = "Edited suggestion"
  viewModel.suggestionEditAliases = "edited, EDITED\nsecond"
  let displayedRevision = viewModel.revision

  _ = try await store.mutate(
    expectedRevision: displayedRevision,
    .upsert(settingsEntry(1, "Concurrent entry"))
  )
  await viewModel.submitSuggestionEdit()

  #expect(viewModel.revision == displayedRevision + 1)
  #expect(viewModel.suggestionEdit?.preferredForm == "Edited suggestion")
  #expect(viewModel.suggestionEdit?.aliases == "edited, EDITED\nsecond")
  #expect(viewModel.suggestions.map(\.id) == [suggestion.id])
  #expect(viewModel.entries.map(\.preferredForm) == ["Concurrent entry"])
  #expect(viewModel.errorMessage == "Dictionary changed; try again.")

  await viewModel.submitSuggestionEdit()

  #expect(viewModel.revision == displayedRevision + 2)
  #expect(viewModel.suggestionEdit == nil)
  #expect(viewModel.suggestions.isEmpty)
  #expect(viewModel.entries.map(\.preferredForm) == ["Concurrent entry", "Edited suggestion"])
  let approved = try #require(viewModel.entries.first { $0.id == suggestion.id })
  #expect(approved.aliases == ["edited", "second"])
  #expect(approved.origin == .suggested)
  #expect(approved.usage.useCount == 3)
  #expect(viewModel.errorMessage == nil)
}

@Test @MainActor
func personalDictionarySettingsEditAndApproveRejectsIdentifierCollisionAtomically() async throws {
  let root = temporarySettingsDictionaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PersonalDictionaryStore(rootURL: root)
  let sharedID = settingsUUID(1)
  try await store.upsert(settingsEntry(1, "Existing"))
  try await store.recordSuggestion(settingsSuggestion(1, "Suggested"))
  let viewModel = PersonalDictionarySettingsViewModel(store: store)
  await viewModel.load()

  await viewModel.editAndApproveSuggestion(
    id: sharedID,
    preferredForm: "Edited",
    aliases: "alias",
    expectedRevision: viewModel.revision
  )

  let published = try await store.publishedSnapshot()
  #expect(published.snapshot.entries.map(\.preferredForm) == ["Existing"])
  #expect(published.snapshot.suggestions.map(\.preferredForm) == ["Suggested"])
  #expect(viewModel.errorMessage == "Could not apply that dictionary change.")
}

@Test @MainActor
func personalDictionarySettingsExportsCanonicalDictionaryAndVisibleEntriesOnlyCSV() async throws {
  let root = temporarySettingsDictionaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PersonalDictionaryStore(rootURL: root)
  try await store.upsert(settingsEntry(1, "Included"))
  try await store.upsert(settingsEntry(2, "Excluded"))
  try await store.recordSuggestion(settingsSuggestion(3, "Pending suggestion"))
  let viewModel = PersonalDictionarySettingsViewModel(store: store)
  await viewModel.load()
  let exportedAt = Date(timeIntervalSince1970: 10_000)

  await viewModel.prepareCanonicalExport(exportedAt: exportedAt)
  #expect(viewModel.canonicalExportData == (try await store.exportCanonicalTransfer(
    exportedAt: exportedAt
  )))

  viewModel.query = "included"
  await viewModel.prepareCSVExport()
  let csv = String(decoding: viewModel.csvExportData ?? Data(), as: UTF8.self)
  #expect(csv.hasPrefix(PersonalDictionaryCodec.csvHeader.joined(separator: ",")))
  #expect(csv.contains("Included"))
  #expect(!csv.contains("Excluded"))
  #expect(!csv.contains("Pending suggestion"))
  #expect(viewModel.errorMessage == nil)
}

@Test @MainActor
func personalDictionarySettingsCanonicalPreviewHasDeterministicTypedRowsAndOmissionGate() async throws {
  let sourceRoot = temporarySettingsDictionaryRoot()
  let targetRoot = temporarySettingsDictionaryRoot()
  defer {
    try? FileManager.default.removeItem(at: sourceRoot)
    try? FileManager.default.removeItem(at: targetRoot)
  }
  let source = PersonalDictionaryStore(rootURL: sourceRoot)
  let target = PersonalDictionaryStore(rootURL: targetRoot)
  try await source.upsert(settingsEntry(1, "Imported update"))
  try await source.upsert(settingsEntry(3, "Imported add"))
  try await source.recordSuggestion(settingsSuggestion(4, "Imported suggestion"))
  try await target.upsert(settingsEntry(1, "Local update"))
  try await target.upsert(settingsEntry(2, "Local omission"))
  try await target.recordSuggestion(settingsSuggestion(5, "Local suggestion omission"))
  let viewModel = PersonalDictionarySettingsViewModel(store: target)
  await viewModel.load()

  let bytes = try await source.exportCanonicalTransfer(exportedAt: Date(timeIntervalSince1970: 1))
  await viewModel.previewCanonicalImport(bytes)

  #expect(viewModel.importPreviewData == bytes)
  #expect(viewModel.importPreviewRows.map(\.action) == [.update, .omit, .add, .add, .omit])
  #expect(viewModel.importPreviewRows.map(\.kind) == [
    .entry, .entry, .entry, .suggestion, .suggestion,
  ])
  #expect(viewModel.importPreviewRows.map(\.title) == [
    "Imported update", "Local omission", "Imported add", "Imported suggestion",
    "Local suggestion omission",
  ])
  #expect(viewModel.importRequiresOmissionConfirmation)
  #expect(viewModel.canConfirmImport)
  #expect(viewModel.errorMessage == nil)
}

@Test @MainActor
func personalDictionarySettingsZeroChangePreviewCannotBeConfirmed() async throws {
  let sourceRoot = temporarySettingsDictionaryRoot()
  let targetRoot = temporarySettingsDictionaryRoot()
  defer {
    try? FileManager.default.removeItem(at: sourceRoot)
    try? FileManager.default.removeItem(at: targetRoot)
  }
  let source = PersonalDictionaryStore(rootURL: sourceRoot)
  let target = PersonalDictionaryStore(rootURL: targetRoot)
  let entry = settingsEntry(1, "Same")
  try await source.upsert(entry)
  try await target.upsert(entry)
  let viewModel = PersonalDictionarySettingsViewModel(store: target)
  await viewModel.load()

  await viewModel.previewCanonicalImport(
    try await source.exportCanonicalTransfer(exportedAt: Date(timeIntervalSince1970: 2))
  )

  #expect(viewModel.importPreviewRows.isEmpty)
  #expect(!viewModel.canConfirmImport)
  #expect(!viewModel.importRequiresOmissionConfirmation)
}

@Test @MainActor
func personalDictionarySettingsStaleConfirmationRepreviewsAndRequiresAnotherConfirmation() async throws {
  let sourceRoot = temporarySettingsDictionaryRoot()
  let targetRoot = temporarySettingsDictionaryRoot()
  defer {
    try? FileManager.default.removeItem(at: sourceRoot)
    try? FileManager.default.removeItem(at: targetRoot)
  }
  let source = PersonalDictionaryStore(rootURL: sourceRoot)
  let target = PersonalDictionaryStore(rootURL: targetRoot)
  try await source.upsert(settingsEntry(1, "Imported"))
  let viewModel = PersonalDictionarySettingsViewModel(store: target)
  await viewModel.load()
  let bytes = try await source.exportCanonicalTransfer(
    exportedAt: Date(timeIntervalSince1970: 3)
  )
  await viewModel.previewCanonicalImport(bytes)
  let displayedPreview = try #require(viewModel.importPreview)
  let staleRevision = displayedPreview.expectedLocalRevision
  #expect(viewModel.isImportPreviewPresented)

  _ = try await target.mutate(
    expectedRevision: viewModel.revision,
    .upsert(settingsEntry(2, "Concurrent local"))
  )
  await viewModel.confirmCanonicalImport(displayedPreview)

  #expect(viewModel.importPreview != nil)
  #expect(viewModel.isImportPreviewPresented)
  #expect(viewModel.importPreviewData == bytes)
  #expect(viewModel.importPreview?.expectedLocalRevision != staleRevision)
  #expect(viewModel.importRequiresOmissionConfirmation)
  #expect(viewModel.statusMessage == "Dictionary changed; review the updated preview.")
  #expect(viewModel.entries.map(\.preferredForm) == ["Concurrent local"])

  let updatedPreview = try #require(viewModel.importPreview)
  await viewModel.confirmCanonicalImport(updatedPreview)
  #expect(viewModel.entries.map(\.preferredForm) == ["Imported"])
  #expect(!viewModel.isImportPreviewPresented)
  #expect(viewModel.importPreview == nil)
  #expect(viewModel.importPreviewData == nil)
  #expect(viewModel.statusMessage == "Dictionary imported.")
}

@Test @MainActor
func personalDictionarySettingsQueuedConfirmationsUseExactDisplayedPreview() async throws {
  let sourceRoot = temporarySettingsDictionaryRoot()
  let targetRoot = temporarySettingsDictionaryRoot()
  defer {
    try? FileManager.default.removeItem(at: sourceRoot)
    try? FileManager.default.removeItem(at: targetRoot)
  }
  let source = PersonalDictionaryStore(rootURL: sourceRoot)
  let target = PersonalDictionaryStore(rootURL: targetRoot)
  try await source.upsert(settingsEntry(1, "Imported"))
  let viewModel = PersonalDictionarySettingsViewModel(store: target)
  await viewModel.load()
  let bytes = try await source.exportCanonicalTransfer(
    exportedAt: Date(timeIntervalSince1970: 3)
  )
  await viewModel.previewCanonicalImport(bytes)
  let displayedPreview = try #require(viewModel.importPreview)
  #expect(!viewModel.importRequiresOmissionConfirmation)

  _ = try await target.mutate(
    expectedRevision: viewModel.revision,
    .upsert(settingsEntry(2, "Concurrent local"))
  )
  await viewModel.confirmCanonicalImport(displayedPreview)
  await viewModel.confirmCanonicalImport(displayedPreview)

  #expect(viewModel.entries.map(\.preferredForm) == ["Concurrent local"])
  #expect(viewModel.importPreviewData == bytes)
  #expect(viewModel.isImportPreviewPresented)
  #expect(viewModel.importPreview != displayedPreview)
  #expect(viewModel.importRequiresOmissionConfirmation)
  #expect(viewModel.statusMessage == "Dictionary changed; review the updated preview.")

  let updatedPreview = try #require(viewModel.importPreview)
  await viewModel.confirmCanonicalImport(updatedPreview)
  #expect(viewModel.entries.map(\.preferredForm) == ["Imported"])
  #expect(!viewModel.isImportPreviewPresented)
  #expect(viewModel.importPreview == nil)
  #expect(viewModel.importPreviewData == nil)
}

@Test @MainActor
func personalDictionarySettingsRejectsIntroducedImportConflictAndRetainsPreview() async throws {
  let sourceRoot = temporarySettingsDictionaryRoot()
  let targetRoot = temporarySettingsDictionaryRoot()
  defer {
    try? FileManager.default.removeItem(at: sourceRoot)
    try? FileManager.default.removeItem(at: targetRoot)
  }
  let source = PersonalDictionaryStore(rootURL: sourceRoot)
  let conflicting = PersonalDictionarySnapshotV2(
    revision: 7,
    entries: [settingsEntry(1, "Conflict"), settingsEntry(2, "conflict")]
  )
  let sourceURL = source.fileURL
  try FileManager.default.createDirectory(
    at: sourceURL.deletingLastPathComponent(),
    withIntermediateDirectories: true
  )
  try PersonalDictionaryCodec.encodeCanonicalJSON(conflicting).write(to: sourceURL)
  let target = PersonalDictionaryStore(rootURL: targetRoot)
  let viewModel = PersonalDictionarySettingsViewModel(store: target)
  await viewModel.load()
  let bytes = try await source.exportCanonicalTransfer(exportedAt: Date(timeIntervalSince1970: 4))
  await viewModel.previewCanonicalImport(bytes)

  #expect(viewModel.importConflictRows.map(\.code) == ["duplicatePreferredOwner"])
  #expect(viewModel.importConflictRows.map(\.count) == [1])
  let preview = try #require(viewModel.importPreview)
  await viewModel.confirmCanonicalImport(preview)

  #expect(viewModel.errorMessage == "This import would introduce a dictionary conflict.")
  #expect(viewModel.importPreview != nil)
  #expect(viewModel.importPreviewData == bytes)
  #expect(viewModel.entries.isEmpty)
}

@Test @MainActor
func personalDictionarySettingsCancellationIsSilentAndErrorsNeverExposeContent() async throws {
  let root = temporarySettingsDictionaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let viewModel = PersonalDictionarySettingsViewModel(
    store: PersonalDictionaryStore(rootURL: root)
  )
  await viewModel.load()
  await viewModel.previewCanonicalImport(Data("/private/path/SecretTerm".utf8))

  #expect(viewModel.errorMessage == "That file is not a valid Fleck dictionary.")
  #expect(!viewModel.errorMessage!.contains("/private/path"))
  #expect(!viewModel.errorMessage!.contains("SecretTerm"))
  let before = viewModel.state

  viewModel.handleFileOperationFailure(CocoaError(.userCancelled))
  #expect(viewModel.state == before)
  #expect(viewModel.errorMessage == "That file is not a valid Fleck dictionary.")

  viewModel.cancelImportPreview()
  #expect(viewModel.importPreview == nil)
  #expect(viewModel.importPreviewData == nil)
  #expect(viewModel.errorMessage == nil)
}

@Test @MainActor
func personalDictionarySettingsMapsRequiredErrorCategoriesToDistinctContentFreeMessages() {
  let cases: [(PersonalDictionaryStoreError, PersonalDictionarySettingsViewModel.Action, String)] = [
    (.invalidTransfer, .previewImport, "That file is not a valid Fleck dictionary."),
    (.revisionConflict, .entry, "Dictionary changed; try again."),
    (.revisionOverflow, .entry, "Personal dictionary cannot accept another change."),
    (.conflictIntroduced, .entry, "This change would introduce a dictionary conflict."),
    (.corruptData, .previewImport, "Dictionary data is corrupted."),
    (.fileTooLarge, .previewImport, "That dictionary file is too large."),
    (.publicationFailed, .entry, "Could not save personal dictionary. Try again."),
    (.invalidEntry, .entry, "Check the preferred form and aliases."),
    (.invalidSuggestion, .suggestion, "Could not update that suggestion."),
  ]

  let messages = cases.map { error, action, expected in
    let message = PersonalDictionarySettingsViewModel.message(for: error, action: action)
    #expect(message == expected)
    #expect(!message.contains("SecretTerm"))
    #expect(!message.contains("/private/path"))
    return message
  }

  #expect(Set(messages).count == messages.count)
}

@Test
func personalDictionaryRuntimeAndSettingsUseOneStoreAndNativeFormSurface() throws {
  let repository = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let runtimeSource = try String(
    contentsOf: repository.appendingPathComponent("Sources/FleckApp/FleckApp.swift"),
    encoding: .utf8
  )
  let settingsSource = try String(
    contentsOf: repository.appendingPathComponent("Sources/FleckApp/SettingsView.swift"),
    encoding: .utf8
  )
  let pageSource = try String(
    contentsOf: repository.appendingPathComponent("Sources/FleckApp/VocabularySettingsPage.swift"),
    encoding: .utf8
  )
  let viewModelSource = try String(
    contentsOf: repository.appendingPathComponent(
      "Sources/FleckApp/PersonalDictionarySettingsViewModel.swift"
    ),
    encoding: .utf8
  )

  #expect(runtimeSource.contains(
    "let personalDictionaryStore = PersonalDictionaryStore(rootURL: applicationSupportURL)"
  ))
  #expect(runtimeSource.contains(
    "try await personalDictionaryStore.snapshotForCapture()"
  ))
  #expect(runtimeSource.contains(
    "let personalDictionarySettingsViewModel = PersonalDictionarySettingsViewModel("
  ))
  #expect(runtimeSource.contains("store: personalDictionaryStore"))
  #expect(pageSource.contains("let revision = viewModel.revision"))
  #expect(pageSource.contains("entryRow(entry, expectedRevision: revision)"))
  #expect(pageSource.contains("suggestionRow(suggestion, expectedRevision: revision)"))
  #expect(pageSource.contains("expectedRevision: expectedRevision"))
  #expect(settingsSource.contains("case vocabulary = \"Vocabulary\""))
  #expect(pageSource.contains("SettingsSection.vocabulary.title"))
  #expect(pageSource.contains("title: \"Import or export\"") || pageSource.contains(".help(\"Import or export\")"))
  #expect(pageSource.contains("text(\"Add word\""))
  #expect(pageSource.contains("viewModel.beginEditingEntry(entry)"))
  #expect(pageSource.contains("viewModel.requestEntryDeletion("))
  #expect(viewModelSource.contains("func setPriority("))
  #expect(viewModelSource.contains("mutation: .setPriority(priority, id: id)"))
  #expect(viewModelSource.contains("func requestEntryDeletion("))
  #expect(viewModelSource.contains("func confirmEntryDeletion() async"))
  #expect(viewModelSource.contains("expectedRevision: request.expectedRevision"))
  #expect(pageSource.contains("private var entryEditor: some View"))
  #expect(pageSource.contains("private var suggestionEditor: some View"))
  #expect(!pageSource.contains("PersonalDictionaryEntryEditSheet"))
  #expect(!settingsSource.contains("PersonalDictionaryEntryEditSheet"))
  #expect(pageSource.contains("\"Word\", help: \"The spelling Fleck should use\""))
  #expect(pageSource.contains("\"Replaces\", help: \"What Fleck hears, separated by commas\""))
  #expect(pageSource.contains("text(\"Delete\""))
  #expect(pageSource.contains("Image(systemName: \"xmark\")"))
  #expect(!pageSource.contains(".searchable("))
  #expect(pageSource.contains("tab(\"Suggestions\""))
  #expect(pageSource.contains("rowButton(\"Add\""))
  #expect(pageSource.contains("Button(\"Edit and Add\""))
  #expect(pageSource.contains("rowButton(\"Dismiss\""))
  #expect(pageSource.contains("\"Export Vocabulary Backup…\", help: \"Includes saved entries and pending suggestions\""))
  #expect(pageSource.contains("\"Export Visible Entries as CSV…\", help: \"A CSV can’t restore your full vocabulary\""))
  #expect(pageSource.contains("\"Import Vocabulary…\", help: \"Preview entries before importing\""))
  #expect(pageSource.contains(".fileImporter("))
  #expect(pageSource.contains(".fileExporter("))
  #expect(pageSource.contains("filenameExtension: \"fleckdict\""))
  #expect(pageSource.contains(".confirmationDialog("))
  #expect(pageSource.contains(".sheet("))
  #expect(pageSource.contains("get: { viewModel.isImportPreviewPresented }"))
  #expect(pageSource.contains("presenting: omissionPreview"))
  #expect(pageSource.contains("viewModel.confirmCanonicalImport(preview)"))
}

@Test
func personalDictionaryEnableStaysReachableWithoutPageToggles() throws {
  let repository = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let pageSource = try String(
    contentsOf: repository.appendingPathComponent("Sources/FleckApp/VocabularySettingsPage.swift"),
    encoding: .utf8
  )

  #expect(pageSource.components(separatedBy: "Toggle(").count == 2)
  let start = try #require(pageSource.range(of: "private struct VocabularyLearningRows: View {"))
  let end = try #require(pageSource.range(
    of: "private struct VocabularyStar: View {", range: start.upperBound..<pageSource.endIndex
  ))
  let learningRows = pageSource[start.lowerBound..<end.lowerBound]
  #expect(learningRows.contains("Toggle(Self.title,"))
  #expect(learningRows.contains(".toggleStyle(.switch)"))
  #expect(learningRows.contains(".controlSize(.small)"))
  #expect(learningRows.contains(".tint(SettingsPaperStyle.switchTint(theme))"))
  #expect(pageSource.contains("isDimmed: !entry.isEnabled"))
  #expect(pageSource.contains("Button(entry.isEnabled ? \"Disable\" : \"Enable\")"))
  #expect(pageSource.contains("await viewModel.setEnabled("))
}

@Test
func personalDictionaryVocabularyUsesTheTaskFlowAndLocalSortControls() throws {
  let repository = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let pageSource = try String(
    contentsOf: repository.appendingPathComponent("Sources/FleckApp/VocabularySettingsPage.swift"),
    encoding: .utf8
  )
  let settingsSource = try String(
    contentsOf: repository.appendingPathComponent("Sources/FleckApp/SettingsView.swift"),
    encoding: .utf8
  )

  #expect(pageSource.contains("SettingsSection.vocabulary.title"))
  #expect(pageSource.contains("\"Import or export\""))
  #expect(pageSource.contains("text(\"Add word\""))
  #expect(!pageSource.contains("Teach Fleck the words and phrases that matter to you"))
  #expect(pageSource.contains("@AppStorage(\"settings.vocabularySortOrder\")"))
  let sortControlStart = try #require(pageSource.range(of: "private var sortControl: some View"))
  let sortControlEnd = try #require(
    pageSource.range(
      of: "private var messages: some View",
      range: sortControlStart.upperBound..<pageSource.endIndex
    )
  )
  let sortControl = pageSource[sortControlStart.lowerBound..<sortControlEnd.lowerBound]
  #expect(sortControl.contains("SettingsPaperMenuSelector("))
  #expect(sortControl.contains("menuEdge: .trailing"))
  #expect(sortControl.contains(".accessibilityLabel(\"Sort vocabulary\")"))
  #expect(settingsSource.contains("SettingsVocabularySortOrder"))
  #expect(settingsSource.contains("case aToZ"))
  #expect(settingsSource.contains("case zToA"))
  #expect(pageSource.contains(".settingsSearchAnchor(.vocabularySort, request: visibleSearchRequest)"))
  #expect(pageSource.contains("await viewModel.load()"))
  #expect(pageSource.contains("await viewModel.refresh()"))
  #expect(pageSource.contains("PersonalDictionaryStore.didChangeNotification"))
  #expect(pageSource.contains("NSWindow.didBecomeKeyNotification"))
  #expect(!pageSource.contains("Reload"))
  #expect(pageSource.contains(".keyboardShortcut(\"f\", modifiers: .command)"))
  #expect(pageSource.contains("!hasModalPresentation"))
  #expect(pageSource.contains("isSettingsSearchFieldFocused"))
  #expect(!pageSource.contains(".onKeyPress(phases: .down)"))
  #expect(!pageSource.contains("Sync"))
  #expect(!pageSource.contains("Synced"))
}

@Test
func personalDictionaryVocabularySearchUsesResponsiveInlineFieldAndAccessibleDismissal() throws {
  let repository = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let pageSource = try String(
    contentsOf: repository.appendingPathComponent("Sources/FleckApp/VocabularySettingsPage.swift"),
    encoding: .utf8
  )

  let themeSource = try String(
    contentsOf: repository.appendingPathComponent("Sources/FleckApp/FleckThemeSnapshot.swift"),
    encoding: .utf8
  )
  let buttonStart = try #require(themeSource.range(of: "private struct FleckQuietButtonBody: View"))
  let buttonEnd = try #require(
    themeSource.range(of: "extension View {", range: buttonStart.upperBound..<themeSource.endIndex)
  )
  let buttonSource = themeSource[buttonStart.lowerBound..<buttonEnd.lowerBound]
  #expect(buttonSource.contains(".contentShape(Rectangle())"))
  #expect(buttonSource.contains("let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)"))
  #expect(buttonSource.contains("shape.fill("))
  #expect(buttonSource.contains("isEnabled && (isHovered || configuration.isPressed)"))

  #expect(pageSource.contains("private struct VocabularyWrappingRow: Layout"))
  #expect(pageSource.contains(".textFieldStyle(.plain)"))
  let searchStart = try #require(pageSource.range(of: "private var searchField: some View"))
  let searchEnd = try #require(
    pageSource.range(
      of: "private var sortControl: some View",
      range: searchStart.upperBound..<pageSource.endIndex
    )
  )
  let searchSource = pageSource[searchStart.lowerBound..<searchEnd.lowerBound]
  let iconStart = try #require(searchSource.range(of: "NotesPanelGlyph(icon: .search"))
  let fieldStart = try #require(searchSource.range(of: #"TextField("Search vocabulary""#))
  try #require(iconStart.upperBound < fieldStart.lowerBound)
  #expect(searchSource.contains("settings-vocabulary-local-search-field"))
  #expect(searchSource.contains(".onExitCommand { closeSearch() }"))
  #expect(searchSource.contains(".accessibilityLabel(\"Search vocabulary\")"))
  #expect(searchSource.contains("Clear vocabulary search"))
  #expect(searchSource.contains("viewModel.query = \"\""))
}

@Test
func personalDictionarySearchDismissalClearsTheQueryBeforeDroppingFocus() throws {
  let repository = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let pageSource = try String(
    contentsOf: repository.appendingPathComponent("Sources/FleckApp/VocabularySettingsPage.swift"),
    encoding: .utf8
  )

  let dismissStart = try #require(pageSource.range(of: "private func closeSearch()"))
  let dismissEnd = try #require(
    pageSource.range(
      of: "private var hasModalPresentation: Bool",
      range: dismissStart.upperBound..<pageSource.endIndex
    )
  )
  let dismissSource = pageSource[dismissStart.lowerBound..<dismissEnd.lowerBound]
  let emptyCheck = try #require(dismissSource.range(of: "if viewModel.query.isEmpty {"))
  let dropsFocus = try #require(dismissSource.range(of: "focus = nil"))
  let clearsQuery = try #require(dismissSource.range(of: "viewModel.query = \"\""))
  #expect(emptyCheck.upperBound < dropsFocus.lowerBound)
  #expect(dropsFocus.upperBound < clearsQuery.lowerBound)
}

@Test
func personalDictionaryFocusIsNeutralAndKeepsControlsKeyboardAccessible() throws {
  let repository = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let pageSource = try String(
    contentsOf: repository.appendingPathComponent("Sources/FleckApp/VocabularySettingsPage.swift"),
    encoding: .utf8
  )
  let searchSource = try String(
    contentsOf: repository.appendingPathComponent("Sources/FleckApp/SettingsSearch.swift"),
    encoding: .utf8
  )

  #expect(searchSource.contains("field.focusRingType = .none"))
  #expect(searchSource.contains("onFocusChange(true)"))
  #expect(searchSource.contains(".focusEffectDisabled()"))
  #expect(!searchSource.contains("usesNeutralKeyboardFocus"))
  #expect(searchSource.contains("Color.primary.opacity(0.72)"))
  #expect(searchSource.contains(".overlay(alignment: .bottom)"))
  #expect(!searchSource.contains("vocabularyFilter"))
  #expect(!searchSource.contains("usesFilterUnderlineFocusStyle"))
  #expect(pageSource.contains(".focused($focus, equals: .row(id, control))"))
  #expect(pageSource.contains(".focused($focus, equals: .row(id, .row))"))
  #expect(pageSource.contains(".fleckNeutralControlOutline(isFocused: focus == .row(id, control), cornerRadius: 6)"))
  #expect(pageSource.contains("if case .row(id, _) = focus { return true }"))
  #expect(pageSource.contains(".accessibilityHidden(true)"))
  #expect(pageSource.contains("label: \"Edit \\(entry.preferredForm)\""))
  #expect(pageSource.contains("accessibilityAction(named: entry.isPriority ? \"Unstar\" : \"Star\", star)"))
  #expect(!pageSource.contains("Personal dictionary filter"))
  #expect(!pageSource.contains("Color.accentColor"))
}

@Test @MainActor
func personalDictionaryCommandFRoutesFromSidebarAndContentWithoutBreakingSearchOrSheets()
  async throws
{
  let root = temporarySettingsDictionaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  try await PersonalDictionaryStore(rootURL: root).upsert(settingsEntry(77, "Synthetic phrase"))
  let appState = AppState(
    store: LocalStore(rootURL: root),
    saveOperation: { _, _, _, _ in .committed }
  )
  await appState.waitUntilInitialLoad()
  appState.preferences.dictationCapsuleEnabled = false
  let runtime = DictationRuntime(appState: appState, applicationSupportURL: root)
  runtime.requestSettings(.vocabulary)

  let host = NSHostingView(
    rootView: SettingsView(runtime: runtime)
      .environmentObject(appState)
  )
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 840, height: 600),
    styleMask: [.titled],
    backing: .buffered,
    defer: false
  )
  window.contentView = host
  window.makeKeyAndOrderFront(nil)
  await settlePersonalDictionarySettingsHost(host)

  let settingsSearchField = try #require(
    personalDictionarySettingsView(
      withAccessibilityIdentifier: "settings-search-field",
      in: host
    ) as? NSSearchField
  )
  let sidebarList = try #require(personalDictionarySettingsTableView(in: host))
  #expect(runtime.pendingSettingsSection == nil)
  let localSearchField = try #require(personalDictionaryLocalSearchTextField(in: host))
  #expect(!personalDictionarySettingsFieldIsFocused(localSearchField, in: window))

  #expect(window.makeFirstResponder(sidebarList))
  #expect(window.firstResponder === sidebarList)
  window.sendEvent(try #require(personalDictionaryCommandFEvent(for: window)))
  await settlePersonalDictionarySettingsHost(host)
  #expect(personalDictionarySettingsFieldIsFocused(localSearchField, in: window))

  window.sendEvent(try #require(personalDictionaryEscapeEvent(for: window)))
  await settlePersonalDictionarySettingsHost(host)
  #expect(!personalDictionarySettingsFieldIsFocused(localSearchField, in: window))
  #expect(personalDictionaryLocalSearchTextField(in: host) != nil)

  #expect(window.makeFirstResponder(settingsSearchField))
  await settlePersonalDictionarySettingsHost(host)
  #expect(personalDictionarySettingsFieldIsFocused(settingsSearchField, in: window))
  window.sendEvent(try #require(personalDictionaryCommandFEvent(for: window)))
  await settlePersonalDictionarySettingsHost(host)
  #expect(personalDictionarySettingsFieldIsFocused(settingsSearchField, in: window))
  #expect(settingsSearchField.stringValue.isEmpty)
  #expect(!personalDictionarySettingsFieldIsFocused(localSearchField, in: window))

  #expect(window.makeFirstResponder(host))
  #expect(window.firstResponder === host)
  window.sendEvent(try #require(personalDictionaryCommandFEvent(for: window)))
  await settlePersonalDictionarySettingsHost(host)
  #expect(personalDictionarySettingsFieldIsFocused(localSearchField, in: window))

  window.sendEvent(try #require(personalDictionaryEscapeEvent(for: window)))
  await settlePersonalDictionarySettingsHost(host)
  #expect(!personalDictionarySettingsFieldIsFocused(localSearchField, in: window))
  let viewModel = runtime.personalDictionarySettingsViewModel
  viewModel.beginAddingEntry()
  await settlePersonalDictionarySettingsHost(host)
  #expect(window.attachedSheet == nil)
  viewModel.entryEditPreferredForm = "Draft"
  let draft = try #require(viewModel.entryEdit?.sessionID)
  let findFromEditor = try #require(personalDictionaryCommandFEvent(for: window))
  if !window.performKeyEquivalent(with: findFromEditor) { window.sendEvent(findFromEditor) }
  await settlePersonalDictionarySettingsHost(host)
  #expect(personalDictionarySettingsFieldIsFocused(localSearchField, in: window))
  #expect(viewModel.entryEdit?.sessionID == draft)
  #expect(viewModel.entryEditPreferredForm == "Draft")
  viewModel.cancelEntryEdit()
  window.sendEvent(try #require(personalDictionaryEscapeEvent(for: window)))
  await settlePersonalDictionarySettingsHost(host)

  viewModel.requestEntryDeletion(try #require(viewModel.entries.first), expectedRevision: viewModel.revision)
  await settlePersonalDictionarySettingsHost(host)
  let sheet = try #require(window.attachedSheet)
  sheet.sendEvent(try #require(personalDictionaryCommandFEvent(for: sheet)))
  await settlePersonalDictionarySettingsHost(host)
  #expect(!personalDictionarySettingsFieldIsFocused(localSearchField, in: window))

  viewModel.cancelEntryDeletion()
  await settlePersonalDictionarySettingsHost(host)
  window.contentView = nil
  window.orderOut(nil)
  await runtime.shutdown()
}

@Test @MainActor
func personalDictionaryToolbarKeepsLabelsOnOneLineAtLargerTextSizes() async throws {
  let root = temporarySettingsDictionaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PersonalDictionaryStore(rootURL: root)
  try await store.upsert(settingsEntry(74, "Synthetic phrase"))
  let viewModel = PersonalDictionarySettingsViewModel(store: store)
  await viewModel.load()

  for width: CGFloat in [360, 580] {
    let (window, host) = await hostedPersonalDictionarySettingsSection(
      viewModel: viewModel, size: NSSize(width: width, height: 440),
      dynamicTypeSize: .accessibility1, appearance: .dark, reduceMotion: true
    )
    defer {
      window.contentView = nil
      window.orderOut(nil)
    }
    for identifier in [
      "settings-search-target-vocabulary-add", "settings-search-target-vocabulary-transfer",
      "settings-vocabulary-tab-words", "settings-vocabulary-tab-suggestions",
      "settings-search-target-vocabulary-sort",
    ] {
      let frame = personalDictionaryHostFrame(
        fromScreenFrame: try personalDictionarySettingsAccessibilityFrame(identifier, in: host),
        in: host
      )
      #expect(frame.height > 0 && frame.height <= 44, "\(identifier) is \(frame.height) pt tall")
      #expect(frame.minX >= host.bounds.minX - 0.5 && frame.maxX <= host.bounds.maxX + 0.5, "\(identifier) escapes")
    }
    let search = try personalDictionaryProbeFrame("settings-vocabulary-search-box", in: host)
    #expect(search.minX >= host.bounds.minX && search.maxX <= host.bounds.maxX)
  }
}

@Test @MainActor
func personalDictionarySortFieldMatchesSearchFieldHeight() async throws {
  for appearance in [FleckThemeAppearance.light, .dark] {
    let root = temporarySettingsDictionaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = PersonalDictionaryStore(rootURL: root)
    try await store.upsert(settingsEntry(76, "Synthetic phrase"))
    let viewModel = PersonalDictionarySettingsViewModel(store: store)
    await viewModel.load()

    let (window, host) = await hostedPersonalDictionarySettingsSection(
      viewModel: viewModel, size: NSSize(width: 620, height: 420),
      dynamicTypeSize: .large, appearance: appearance, reduceMotion: true,
      centersWindow: true
    )
    defer {
      window.contentView = nil
      window.orderOut(nil)
    }
    await settlePersonalDictionarySettingsHost(host)

    let search = try personalDictionaryProbeFrame("settings-vocabulary-search-box", in: host)
    let sort = try personalDictionaryProbeFrame("settings-vocabulary-sort-box", in: host)
    _ = try capturePersonalDictionaryHost(host, name: "vocabulary-sort-height-\(appearance)")
    #expect(abs(search.height - 28) <= 0.5, "Search is \(search.height) pt")
    #expect(abs(sort.height - 28) <= 0.5, "Sort is \(sort.height) pt")
    #expect(abs(sort.midY - search.midY) <= 0.5)
    #expect(!sort.intersects(search))
  }
}

@Test @MainActor
func personalDictionaryNarrowLayoutKeepsEditLabelOnOneLineAndSearchPlaceholderWhole() async throws {
  for (appearance, showsSuggestions) in [
    (FleckThemeAppearance.light, false), (.dark, false), (.light, true), (.dark, true),
  ] {
    let root = temporarySettingsDictionaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = PersonalDictionaryStore(rootURL: root)
    try await store.upsert(settingsEntry(8, "Disabled term", aliases: ["off"], enabled: false))
    try await store.recordSuggestion(settingsSuggestion(5, "Kubernetes", observed: ["cooper nettys"], count: 4))
    let viewModel = PersonalDictionarySettingsViewModel(store: store)
    await viewModel.load()
    if showsSuggestions { viewModel.filter = .suggestions }

    let (window, host) = await hostedPersonalDictionarySettingsSection(
      viewModel: viewModel, size: NSSize(width: 360, height: 520),
      dynamicTypeSize: .large, appearance: appearance, reduceMotion: true,
      centersWindow: true, initialHoveredID: settingsUUID(8)
    )
    defer {
      window.contentView = nil
      window.orderOut(nil)
    }
    await settlePersonalDictionarySettingsHost(host)

    if showsSuggestions {
      let element = try #require(personalDictionaryAccessibilityElement(labelled: "Approve Kubernetes", in: host))
      let frame = try personalDictionaryAccessibilityElementFrame(element)
      #expect(frame.height > 0 && frame.height <= 30, "Add label wraps: \(frame.height) pt tall")
    } else {
      let edit = try personalDictionaryProbeFrame(
        "settings-vocabulary-edit-frame-\(settingsUUID(8).uuidString)", in: host
      )
      #expect(edit.height > 0 && edit.height <= 30, "Edit label wraps: \(edit.height) pt tall")
      let placeholder = try personalDictionaryProbeFrame("settings-vocabulary-search-placeholder", in: host)
      let natural = ("Search" as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13)]).width
      #expect(placeholder.width >= natural - 0.5, "Search placeholder is truncated")
    }
  }
}

@Test @MainActor
func personalDictionaryInPageSuggestionActionsUseTheDrawnButtonHeights() async throws {
  let root = temporarySettingsDictionaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PersonalDictionaryStore(rootURL: root)
  try await store.recordSuggestion(settingsSuggestion(5, "Kubernetes", observed: ["cooper nettys"], count: 4))
  let viewModel = PersonalDictionarySettingsViewModel(store: store)
  await viewModel.load()
  viewModel.filter = .suggestions

  let (window, host) = await hostedPersonalDictionarySettingsSection(
    viewModel: viewModel, size: NSSize(width: 620, height: 420),
    dynamicTypeSize: .large, appearance: .dark, reduceMotion: true, centersWindow: true
  )
  defer {
    window.contentView = nil
    window.orderOut(nil)
  }
  await settlePersonalDictionarySettingsHost(host)

  for (label, height) in [
    ("Approve Kubernetes", 24.0), ("Dismiss Kubernetes", 26.0),
    ("Edit and approve Kubernetes", 38.0),
  ] {
    let element = try #require(personalDictionaryAccessibilityElement(labelled: label, in: host))
    let frame = try personalDictionaryAccessibilityElementFrame(element)
    #expect(abs(frame.height - height) <= 0.5, "\(label) is \(frame.height) pt tall")
  }
}

@Test @MainActor
func personalDictionaryEntryRowKeepsItsTextWideAndShowsHoverActionsBesideEdit() async throws {
  let previousPointer = try #require(CGEvent(source: nil)).location
  defer { _ = CGWarpMouseCursorPosition(previousPointer) }
  for appearance in [FleckThemeAppearance.light, .dark] {
    let root = temporarySettingsDictionaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = PersonalDictionaryStore(rootURL: root)
    let disabled = settingsEntry(91, "Disabled term", aliases: ["off"], enabled: false)
    let plain = settingsEntry(92, "Hover target", aliases: ["hover"])
    let starred = PersonalDictionaryEntry(
      id: settingsUUID(93), preferredForm: "Starred term", aliases: ["star"], isPriority: true
    )
    let long = settingsEntry(
      94, "Supercalifragilistic-organisation-name-that-keeps-going-and-going-beyond-the-row",
      aliases: ["a very long alias phrase one", "another long alias phrase two"]
    )
    for entry in [disabled, plain, starred, long] { try await store.upsert(entry) }
    let viewModel = PersonalDictionarySettingsViewModel(store: store)
    await viewModel.load()

    let (window, host) = await hostedPersonalDictionarySettingsSection(
      viewModel: viewModel, size: NSSize(width: 360, height: 440),
      dynamicTypeSize: .large, appearance: appearance, reduceMotion: true,
      centersWindow: true, pinsViewport: true
    )
    window.acceptsMouseMovedEvents = true
    defer {
      window.contentView = nil
      window.orderOut(nil)
    }
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
    await settlePersonalDictionarySettingsHost(host)
    let screen = try #require(window.screen)

    func row(_ entry: PersonalDictionaryEntry) throws -> CGRect {
      try personalDictionaryProbeFrame("settings-vocabulary-entry-frame-\(entry.id.uuidString)", in: host)
    }
    func hover(_ point: NSPoint) async throws {
      try await movePersonalDictionaryOwnedPointer(to: point, in: host, window: window, screen: screen)
      await settlePersonalDictionarySettingsHost(host)
    }
    for entry in [disabled, plain, starred, long] {
      let height = try row(entry).height
      #expect(abs(height - 38) <= 0.5, "\(entry.preferredForm) row is \(height) pt tall")
    }

    let plainRow = try row(plain)
    let copyID = "settings-vocabulary-entry-copy-\(plain.id.uuidString)"
    let starID = "settings-vocabulary-entry-star-\(plain.id.uuidString)"
    let outsideRows = NSPoint(
      x: host.visibleRect.minX + 8,
      y: host.isFlipped ? host.visibleRect.minY + 8 : host.visibleRect.maxY - 8
    )
    try await hover(outsideRows)
    try #require(!plainRow.contains(host.convert(window.mouseLocationOutsideOfEventStream, from: nil)))
    #expect(personalDictionarySettingsAccessibilityElement(withAccessibilityIdentifier: copyID, in: host) == nil)
    try await hover(NSPoint(x: plainRow.midX, y: plainRow.midY))
    let copyFrame: CGRect
    do {
      try #require(plainRow.contains(host.convert(window.mouseLocationOutsideOfEventStream, from: nil)))
      let copyReady = try await waitForPersonalDictionaryOwnedAccessibilityElement(
        copyID, in: host, window: window
      )
      try #require(copyReady, "Copy never became accessible after the AppKit hover entered the row")
      copyFrame = try personalDictionarySettingsAccessibilityFrame(copyID, in: host)
    } catch {
      recordPersonalDictionaryFailure(
        in: host, name: "hover-copy-\(appearance)",
        detail: "copyID=\(copyID) pointerInHost=\(host.convert(window.mouseLocationOutsideOfEventStream, from: nil)) rowInHost=\(plainRow)"
      )
      throw error
    }
    _ = try capturePersonalDictionaryHost(host, name: "vocabulary-row-hover-\(appearance)")
    #expect(abs(try row(plain).height - plainRow.height) < 0.5, "Row height changes on hover")
    let copy = personalDictionaryHostFrame(fromScreenFrame: copyFrame, in: host)
    let edit = try personalDictionaryProbeFrame(
      "settings-vocabulary-edit-frame-\(plain.id.uuidString)", in: host
    )
    let outlinedStar = try personalDictionaryProbeFrame(starID, in: host)
    for action in [copy, edit] {
      #expect(plainRow.insetBy(dx: -0.5, dy: -0.5).contains(action), "An action leaves the row")
    }
    #expect(copy.maxX <= edit.minX - 1, "Copy overlaps Edit")
    #expect(abs(copy.midY - edit.midY) <= 1)
    #expect(outlinedStar.maxX < copy.minX, "Star is not to the left of Copy")

    let longRow = try row(long)
    try await hover(NSPoint(x: longRow.midX, y: longRow.midY))
    _ = try capturePersonalDictionaryHost(host, name: "vocabulary-row-hover-long-\(appearance)")
    let longEdit = try personalDictionaryProbeFrame(
      "settings-vocabulary-edit-frame-\(long.id.uuidString)", in: host
    )
    #expect(longRow.insetBy(dx: -0.5, dy: -0.5).contains(longEdit), "Long text pushes Edit out of the row")

    try await hover(outsideRows)
    let star = try personalDictionaryProbeFrame(
      "settings-vocabulary-entry-star-\(starred.id.uuidString)", in: host
    )
    #expect(try row(starred).insetBy(dx: -0.5, dy: -0.5).contains(star), "Star leaves the row")
    #expect(abs(star.midX - outlinedStar.midX) <= 0.5, "The star shifts between active and resting rows")
    #expect(
      personalDictionarySettingsView(
        withAccessibilityIdentifier: "settings-vocabulary-entry-star-\(plain.id.uuidString)", in: host
      ) == nil
    )
    _ = try capturePersonalDictionaryHost(host, name: "vocabulary-row-actions-\(appearance)")

    try await hover(NSPoint(x: plainRow.midX, y: plainRow.midY))
    try sendPersonalDictionaryMouseClick(
      at: NSPoint(x: outlinedStar.midX, y: outlinedStar.midY), in: host, window: window
    )
    let deadline = ContinuousClock.now + .seconds(2)
    while !viewModel.entries.contains(where: { $0.id == plain.id && $0.isPriority }),
      ContinuousClock.now < deadline
    {
      try await Task.sleep(for: .milliseconds(25))
    }
    #expect(viewModel.entries.contains { $0.id == plain.id && $0.isPriority })
    #expect(viewModel.entryEdit == nil)
  }
}

@Test @MainActor
func personalDictionaryTransferOpensTheNativeMenuWithThreeCommands() async throws {
  let root = temporarySettingsDictionaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let viewModel = PersonalDictionarySettingsViewModel(store: PersonalDictionaryStore(rootURL: root))
  let (window, host) = await hostedPersonalDictionarySettingsSection(
    viewModel: viewModel, size: NSSize(width: 540, height: 500), centersWindow: true
  )
  defer {
    window.contentView = nil
    window.orderOut(nil)
  }
  NSApp.activate(ignoringOtherApps: true)
  window.makeKeyAndOrderFront(nil)
  await settlePersonalDictionarySettingsHost(host)
  try #require(window.isKeyWindow)

  let menu = try await MonochromeSolidNotesTests.trackNativeNotesMenu(
    "Import or export", matchingItem: "Import Vocabulary…", in: host, owner: window,
    openWithAccessibility: true
  )
  #expect(menu.items.map(\.title) == [
    "Import Vocabulary…", "Export Vocabulary Backup…", "Export Visible Entries as CSV…",
  ])
  #expect(menu.items.compactMap(\.toolTip) == [
    "Preview entries before importing",
    "Includes saved entries and pending suggestions",
    "A CSV can’t restore your full vocabulary",
  ])
  #expect(window.isKeyWindow)
  #expect(window.childWindows?.isEmpty != false)
}

@Test @MainActor
func personalDictionaryToolbarStacksControlsWhenTheRowIsTooNarrow() async throws {
  let root = temporarySettingsDictionaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PersonalDictionaryStore(rootURL: root)
  try await store.upsert(settingsEntry(73, "Synthetic phrase"))
  let viewModel = PersonalDictionarySettingsViewModel(store: store)
  await viewModel.load()

  let (window, host) = await hostedPersonalDictionarySettingsSection(
    viewModel: viewModel, size: NSSize(width: 210, height: 700),
    dynamicTypeSize: .accessibility3, appearance: .dark, reduceMotion: true
  )
  defer {
    window.contentView = nil
    window.orderOut(nil)
  }
  await settlePersonalDictionarySettingsHost(host)
  #expect(abs(host.bounds.width - 210) < 0.5)

  var controls: [(String, CGRect)] = try [
    "settings-search-target-vocabulary-add", "settings-search-target-vocabulary-transfer",
    "settings-vocabulary-tab-words", "settings-vocabulary-tab-suggestions",
  ].map { identifier in
    (identifier, personalDictionaryHostFrame(
      fromScreenFrame: try personalDictionarySettingsAccessibilityFrame(identifier, in: host),
      in: host
    ))
  }
  for identifier in ["settings-vocabulary-search-box", "settings-vocabulary-sort-box"] {
    controls.append((identifier, try personalDictionaryProbeFrame(identifier, in: host)))
  }
  for (name, frame) in controls {
    #expect(frame.width > 0 && frame.height > 0, "\(name) is not visible")
    #expect(frame.minX >= host.bounds.minX - 0.5, "\(name) escapes the leading edge")
    #expect(frame.maxX <= host.bounds.maxX + 0.5, "\(name) escapes the trailing edge")
  }
  for first in controls.indices {
    for second in controls.indices where second > first {
      #expect(
        !controls[first].1.insetBy(dx: 0.5, dy: 0.5).intersects(controls[second].1),
        "\(controls[first].0) overlaps \(controls[second].0)"
      )
    }
  }
}

@Test @MainActor
func personalDictionaryToolbarKeepsInlineSearchSortMenuAndKeyboardDismissal() async throws {
  var diagnosticReopenedRecorded = false
  let layouts: [(
    name: String,
    width: CGFloat,
    height: CGFloat,
    dynamicTypeSize: DynamicTypeSize,
    appearance: FleckThemeAppearance,
    reduceMotion: Bool
  )] = [
    ("wide-light", 620, 420, .large, .light, false),
    ("narrow-dark", 360, 440, .large, .dark, false),
    ("narrow-accessibility", 360, 500, .accessibility1, .light, true),
  ]

  for layout in layouts {
    let root = temporarySettingsDictionaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = PersonalDictionaryStore(rootURL: root)
    try await store.upsert(settingsEntry(75, "Synthetic phrase"))
    let viewModel = PersonalDictionarySettingsViewModel(store: store)
    await viewModel.load()

    let (window, host) = await hostedPersonalDictionarySettingsSection(
      viewModel: viewModel,
      size: NSSize(width: layout.width, height: layout.height),
      dynamicTypeSize: layout.dynamicTypeSize,
      appearance: layout.appearance,
      reduceMotion: layout.reduceMotion,
      centersWindow: true, pinsViewport: true
    )
    defer {
      window.contentView = nil
      window.orderOut(nil)
    }
    await settlePersonalDictionarySettingsHost(host)

    let searchBox = try personalDictionaryProbeFrame("settings-vocabulary-search-box", in: host)
    let sortBox = try personalDictionaryProbeFrame("settings-vocabulary-sort-box", in: host)
    #expect(!searchBox.intersects(sortBox))
    for frame in [searchBox, sortBox] {
      #expect(frame.height >= 27.5)
      #expect(host.bounds.contains(frame))
    }

    _ = try capturePersonalDictionaryHost(host, name: "dictionary-toolbar-\(layout.name)")

    let localSearchFields = {
      personalDictionarySettingsViews(in: host)
        .compactMap { $0 as? NSTextField }
        .filter { !($0 is NSSearchField) && $0.isEditable }
    }
    #expect(localSearchFields().count == 1)
    window.sendEvent(try #require(personalDictionaryCommandFEvent(for: window)))
    try await Task.sleep(for: .milliseconds(250))
    await settlePersonalDictionarySettingsHost(host)

    #expect(localSearchFields().count == 1)
    let searchField = try #require(
      personalDictionaryLocalSearchTextField(in: host)
    )
    #expect(!(searchField is NSSearchField))
    let editor = try #require(searchField.currentEditor() as? NSTextView)
    #expect(window.firstResponder === editor)
    #expect(editor.selectedRange().length == 0)
    _ = try personalDictionarySettingsAccessibilityFrame(
      "settings-vocabulary-local-search-field", in: host
    )

    viewModel.query = "Direct"
    #expect(viewModel.query == "Direct")
    window.sendEvent(try #require(personalDictionaryEscapeEvent(for: window)))
    await settlePersonalDictionarySettingsHost(host)
    #expect(viewModel.query.isEmpty)
    #expect(searchField.currentEditor() != nil)
    window.sendEvent(try #require(personalDictionaryEscapeEvent(for: window)))
    await settlePersonalDictionarySettingsHost(host)
    try await Task.sleep(for: .milliseconds(250))
    await settlePersonalDictionarySettingsHost(host)
    #expect(localSearchFields().count == 1)
    #expect(searchField.currentEditor() == nil)

    let closedSearchHostFrame = try personalDictionaryProbeFrame(
      "settings-vocabulary-search-box", in: host
    )
    let closedSearchImage = try capturePersonalDictionaryHost(
      host,
      name: "dictionary-search-after-direct-escape-\(layout.name)"
    )
    #expect(
      personalDictionaryAccentPixelCount(
        in: closedSearchImage,
        host: host,
        frame: closedSearchHostFrame.insetBy(dx: -3, dy: -3),
        accent: .keyboardFocusIndicatorColor,
        matchingTolerance: 0.18
      ) == 0
    )

    window.sendEvent(try #require(personalDictionaryCommandFEvent(for: window)))
    try await Task.sleep(for: .milliseconds(250))
    await settlePersonalDictionarySettingsHost(host)
    #expect(localSearchFields().count == 1)
    let reopenedSearchField = try #require(
      personalDictionaryLocalSearchTextField(in: host)
    )
    #expect(!(reopenedSearchField is NSSearchField))
    let diagnosticReopenedEditor = reopenedSearchField.currentEditor()
    if !(diagnosticReopenedEditor is NSTextView), !diagnosticReopenedRecorded {
      diagnosticReopenedRecorded = true
      let diagnosticResponderEditor = window.firstResponder as? NSTextView
      let diagnostic = "[F93-6178:reopened-editor] width=\(layout.width) height=\(layout.height)"
        + " dark=\(layout.appearance == .dark) active=\(NSApp.isActive)"
        + " key=\(window.isKeyWindow) keyOwned=\(NSApp.keyWindow === window) visible=\(window.isVisible)"
        + " hostOwned=\(host.window === window) fieldOwned=\(reopenedSearchField.window === window)"
        + " hidden=\(reopenedSearchField.isHiddenOrHasHiddenAncestor) bounds=\(reopenedSearchField.bounds)"
        + " editorPresent=\(diagnosticReopenedEditor != nil) responderIsEditor=\(diagnosticResponderEditor != nil)"
        + " responderIsField=\(window.firstResponder === reopenedSearchField)"
        + " responderOwnsField=\((diagnosticResponderEditor?.delegate as AnyObject?) === reopenedSearchField)"
      print(String(decoding: diagnostic.utf8.prefix(1000), as: UTF8.self) + " truncated=\(diagnostic.utf8.count > 1000)")
    }
    let reopenedEditor = try #require(reopenedSearchField.currentEditor() as? NSTextView)
    #expect(window.firstResponder === reopenedEditor)

    reopenedEditor.insertText("Synthetic", replacementRange: reopenedEditor.selectedRange())
    await settlePersonalDictionarySettingsHost(host)
    #expect(viewModel.query == "Synthetic")
    let sortElement = try #require(
      personalDictionarySettingsAccessibilityElement(
        withAccessibilityIdentifier: "settings-search-target-vocabulary-sort", in: host
      )
    )
    let sortValueBeforeMenu = personalDictionaryAccessibilityString(
      sortElement, attribute: "accessibilityValue"
    )
    #expect(sortValueBeforeMenu != nil)
    try #require(window.isKeyWindow)
    let searchFieldBeforeSort = try #require(personalDictionaryLocalSearchTextField(in: host))
    let searchEditorBeforeSort = try #require(searchFieldBeforeSort.currentEditor() as? NSTextView)
    #expect(searchFieldBeforeSort === reopenedSearchField)
    #expect(searchEditorBeforeSort === reopenedEditor)
    try #require(window.firstResponder === searchEditorBeforeSort)
    try #require(searchEditorBeforeSort.string == "Synthetic")
    if layout.name == "wide-light" {
      try await expectPersonalDictionarySortAbovePreservesEditorOnEscape(
        in: host, window: window, query: { viewModel.query },
        field: searchFieldBeforeSort, editor: searchEditorBeforeSort
      )
      await settlePersonalDictionarySettingsHost(host)
    }
    searchEditorBeforeSort.setSelectedRange(NSRange(location: "Synthetic".utf16.count, length: 0))
    let visibleFrame = try #require(window.screen ?? NSScreen.main).visibleFrame
    let sortFrameBeforeFirstClick = try personalDictionarySettingsAccessibilityFrame(
      "settings-search-target-vocabulary-sort", in: host
    )
    let minimumMenuHeight = max(60, SettingsDropdownMetrics.stackMinimumHeight(
      count: 1, typeSize: layout.dynamicTypeSize
    ))
    let roomBelowSort = sortFrameBeforeFirstClick.minY - visibleFrame.minY
    if roomBelowSort < 12 + minimumMenuHeight {
      recordPersonalDictionaryFailure(
        in: host, name: "sort-panel-\(layout.name)",
        detail: "sortFrame=\(sortFrameBeforeFirstClick) visibleFrame=\(visibleFrame) requiredBelow=\(12 + minimumMenuHeight)"
      )
    }
    try #require(roomBelowSort >= 12 + minimumMenuHeight)
    #expect(sortFrameBeforeFirstClick.maxY <= visibleFrame.maxY)
    #expect(
      sortFrameBeforeFirstClick.minX >= visibleFrame.minX
        && sortFrameBeforeFirstClick.maxX <= visibleFrame.maxX
    )
    try clickPersonalDictionaryControlAtPaddedEdge(
      "settings-search-target-vocabulary-sort",
      in: host,
      window: window,
      dispatch: NSApp.sendEvent
    )
    for _ in 0..<40 where window.childWindows?.isEmpty != false {
      try await Task.sleep(for: .milliseconds(50))
    }
    let openedSortPanel = window.childWindows?.first as? NSPanel
    if openedSortPanel == nil {
      recordPersonalDictionaryFailure(
        in: host, name: "sort-panel-\(layout.name)",
        detail: "sortFrame=\(sortFrameBeforeFirstClick) visibleFrame=\(visibleFrame) childCount=\(window.childWindows?.count ?? 0)"
      )
    }
    let sortPanel = try #require(openedSortPanel)
    #expect(window.childWindows?.count == 1)
    #expect(sortPanel.isKeyWindow)
    #expect(sortPanel.frame.height >= 60)
    sortPanel.sendEvent(try #require(personalDictionaryEscapeEvent(for: sortPanel)))
    await settlePersonalDictionaryHostAfterMenu(host)
    #expect((window.childWindows ?? []).isEmpty)
    #expect(localSearchFields().count == 1)
    #expect(viewModel.query == "Synthetic")
    let sortElementAfterMenu = try #require(
      personalDictionarySettingsAccessibilityElement(
        withAccessibilityIdentifier: "settings-search-target-vocabulary-sort", in: host
      )
    )
    #expect(
      personalDictionaryAccessibilityString(sortElementAfterMenu, attribute: "accessibilityValue")
        == sortValueBeforeMenu
    )
    let searchFieldAfterSortMenu = try #require(personalDictionaryLocalSearchTextField(in: host))
    let searchEditorAfterSort = searchFieldAfterSortMenu.currentEditor() as? NSTextView
    #expect(searchFieldAfterSortMenu === searchFieldBeforeSort)
    #expect(searchEditorAfterSort != nil && window.firstResponder === searchEditorAfterSort)
    window.sendEvent(try #require(NSEvent.keyEvent(
      with: .keyDown,
      location: .zero,
      modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      characters: "s",
      charactersIgnoringModifiers: "s",
      isARepeat: false,
      keyCode: 1
    )))
    await settlePersonalDictionarySettingsHost(host)
    #expect(viewModel.query == "Synthetics")

    window.sendEvent(try #require(personalDictionaryEscapeEvent(for: window)))
    await settlePersonalDictionarySettingsHost(host)
    #expect(viewModel.query.isEmpty)
    window.sendEvent(try #require(personalDictionaryEscapeEvent(for: window)))
    await settlePersonalDictionarySettingsHost(host)
    try await Task.sleep(for: .milliseconds(80))
    #expect(localSearchFields().count == 1)
    #expect(reopenedSearchField.currentEditor() == nil)

    #expect(window.makeFirstResponder(host))
    #expect(window.firstResponder === host)
    window.sendEvent(try #require(personalDictionaryCommandFEvent(for: window)))
    try await Task.sleep(for: .milliseconds(250))
    await settlePersonalDictionarySettingsHost(host)
    #expect(localSearchFields().count == 1)
    let commandFSearchField = try #require(
      personalDictionaryLocalSearchTextField(in: host)
    )
    #expect(!(commandFSearchField is NSSearchField))
    let commandFEditor = try #require(commandFSearchField.currentEditor() as? NSTextView)
    #expect(window.firstResponder === commandFEditor)

    window.sendEvent(try #require(personalDictionaryEscapeEvent(for: window)))
    await settlePersonalDictionarySettingsHost(host)
    try await Task.sleep(for: .milliseconds(80))
    #expect(localSearchFields().count == 1)
    #expect(commandFSearchField.currentEditor() == nil)
    #expect(viewModel.query.isEmpty)

    let revisionBeforeExternalUpdate = viewModel.revision
    try await store.upsert(settingsEntry(76, "Refresh edge target"))
    let reloadClock = ContinuousClock()
    let reloadDeadline = reloadClock.now.advanced(by: .seconds(2))
    let didReload = {
      viewModel.revision == revisionBeforeExternalUpdate + 1
        && viewModel.entries.contains { $0.id == settingsUUID(76) }
    }
    while !didReload(), reloadClock.now < reloadDeadline {
      try await reloadClock.sleep(
        until: min(reloadDeadline, reloadClock.now.advanced(by: .milliseconds(10)))
      )
    }
    try #require(
      didReload(),
      "Dictionary did not refresh after a store change; error: \(viewModel.errorMessage ?? "none")"
    )
    #expect(viewModel.revision == revisionBeforeExternalUpdate + 1)
    #expect(viewModel.entries.contains { $0.id == settingsUUID(76) })

    if layout.name == "wide-light" {
      window.sendEvent(try #require(personalDictionaryCommandFEvent(for: window)))
      try await Task.sleep(for: .milliseconds(250))
      await settlePersonalDictionarySettingsHost(host)
      let field = try #require(personalDictionaryLocalSearchTextField(in: host))
      let editor = try #require(field.currentEditor() as? NSTextView)
      try #require(window.firstResponder === editor)

      let clickAway = NSPoint(
        x: host.bounds.minX + 12,
        y: host.isFlipped ? host.bounds.maxY - 12 : host.bounds.minY + 12
      )
      try clickPersonalDictionaryControlAtPaddedEdge(
        "settings-search-target-vocabulary-sort", in: host, window: window,
        dispatch: NSApp.sendEvent
      )
      try #require(window.childWindows?.first is NSPanel)
      let events = try personalDictionaryMouseClickEvents(at: clickAway, in: host, window: window)
      try #require(!events.isEmpty)
      events.forEach { NSApp.postEvent($0, atStart: false) }
      for _ in 0..<40 where window.childWindows?.isEmpty == false {
        try await Task.sleep(for: .milliseconds(50))
      }
      await settlePersonalDictionaryHostAfterMenu(host)
      #expect((window.childWindows ?? []).isEmpty)
    }
  }
}

@Test @MainActor
func personalDictionaryPriorityStarStaysVisibleWithoutHoverAndDeleteRemainsHidden() async throws {
  for appearance in [FleckThemeAppearance.light, .dark] {
    let root = temporarySettingsDictionaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = PersonalDictionaryStore(rootURL: root)
    let starredEntry = PersonalDictionaryEntry(
      id: settingsUUID(81),
      preferredForm: "Persistent star",
      isPriority: true
    )
    let unstarredEntry = settingsEntry(82, "Hover target")
    try await store.upsert(starredEntry)
    try await store.upsert(unstarredEntry)
    let viewModel = PersonalDictionarySettingsViewModel(store: store)
    await viewModel.load()

    let (window, host) = await hostedPersonalDictionarySettingsSection(
      viewModel: viewModel,
      size: NSSize(width: 540, height: 500),
      appearance: appearance
    )
    defer {
      window.contentView = nil
      window.orderOut(nil)
    }
    await settlePersonalDictionarySettingsHost(host)
    try movePersonalDictionaryPointer(
      to: NSPoint(x: host.bounds.minX + 8, y: host.isFlipped ? host.bounds.maxY - 8 : host.bounds.minY + 8),
      in: host, window: window
    )
    await settlePersonalDictionarySettingsHost(host)
    try await Task.sleep(for: .milliseconds(120))

    let starredRow = try personalDictionaryProbeFrame(
      "settings-vocabulary-entry-frame-\(starredEntry.id.uuidString)", in: host
    )
    let star = try personalDictionaryProbeFrame(
      "settings-vocabulary-entry-star-\(starredEntry.id.uuidString)", in: host
    )
    #expect(starredRow.contains(star))
    let screenshot = try capturePersonalDictionaryHost(
      host, name: "dictionary-priority-star-\(appearance == .dark ? "dark" : "light")"
    )
    let theme = FleckThemeSnapshot.resolve(
      colorTheme: .capy, mode: appearance == .dark ? .dark : .light,
      systemAppearance: appearance, reduceTransparency: false, increasedContrast: false
    )
    let ink = NSColor(VocabularyPalette.resolve(theme).shared.secondary)
    #expect(
      personalDictionaryAccentPixelCount(
        in: screenshot, host: host, frame: star, accent: ink, matchingTolerance: 0.18
      ) > 0,
      "The starred word draws no star"
    )
    #expect(personalDictionaryColorContrast(ink, theme.nsColor(.window)) > 3)
    #expect(
      personalDictionarySettingsView(
        withAccessibilityIdentifier: "settings-vocabulary-entry-star-\(unstarredEntry.id.uuidString)",
        in: host
      ) == nil
    )
    for entry in [starredEntry, unstarredEntry] {
      #expect(
        personalDictionaryAccessibilityElement(labelled: "Delete \(entry.preferredForm)", in: host) == nil
      )
      #expect(
        personalDictionarySettingsAccessibilityElement(
          withAccessibilityIdentifier: "settings-vocabulary-entry-copy-\(entry.id.uuidString)", in: host
        ) == nil
      )
    }
    let row = try #require(
      personalDictionarySettingsAccessibilityElement(
        withAccessibilityIdentifier: "settings-vocabulary-entry-\(starredEntry.id.uuidString)", in: host
      )
    )
    #expect(
      personalDictionaryAccessibilityString(row, attribute: "accessibilityValue")?.contains("Starred") == true
    )
  }
}

@Test
func personalDictionaryUsesSharedHeaderAndResponsiveToolbarAndRetainsSuggestionReviewSurfaces()
  throws
{
  let repository = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let pageSource = try String(
    contentsOf: repository.appendingPathComponent("Sources/FleckApp/VocabularySettingsPage.swift"),
    encoding: .utf8
  )

  #expect(pageSource.contains(".background(SettingsPageHeaderProbe())"))
  #expect(pageSource.contains(".settingsSearchAnchor(.section(.vocabulary), request: visibleSearchRequest)"))
  #expect(pageSource.contains("private var tabs: some View"))
  #expect(pageSource.contains("tab(\"Words\", count: viewModel.entries.count, filter: .all)"))
  #expect(pageSource.contains("tab(\"Suggestions\", count: viewModel.suggestions.count, filter: .suggestions)"))
  #expect(pageSource.contains(".accessibilityAddTraits(selected ? .isSelected : [])"))
  #expect(pageSource.contains(".accessibilityHint("))
  #expect(pageSource.contains("searchField"))
  #expect(pageSource.contains("sortControl"))
  #expect(!pageSource.contains("reloadControl"))
  #expect(!pageSource.contains("vocabularyFilter"))
  #expect(!pageSource.contains(".popover("))
  #expect(pageSource.contains("NotesOverflowMenuAnchor(menu: transferMenu)"))
  #expect(pageSource.contains("transferMenu.present(items, title: \"Import or export\", rightAligned: true)"))
  #expect(pageSource.contains("private var wordList: some View"))
  #expect(pageSource.contains("private var suggestionList: some View"))
  #expect(pageSource.contains("Button(\"Delete\", role: .destructive)"))
  #expect(pageSource.contains("viewModel.claimEntryDeletionConfirmation()"))
  #expect(pageSource.contains("viewModel.confirmEntryDeletion(request)"))
  #expect(pageSource.contains("Button(entry.isPriority ? \"Unstar\" : \"Star\", action: star)"))
  #expect(pageSource.contains("entry.isPriority || hoveredOrFocused"))
  #expect(pageSource.contains(".onHover"))
  #expect(pageSource.contains(".opacity(showsActions ? 1 : 0)"))
  #expect(pageSource.contains(".allowsHitTesting(showsActions)"))
}

@Test
func personalDictionaryVocabularySortOrdersEntriesInBothDirections() {
  let entries = [
    settingsEntry(1, "zulu"),
    settingsEntry(2, "Alpha"),
    settingsEntry(3, "bravo"),
    PersonalDictionaryEntry(
      id: settingsUUID(4),
      preferredForm: "Beta",
      isPriority: true
    ),
  ]

  #expect(
    SettingsVocabularySortOrder.aToZ
      .sorted(entries, by: \.preferredForm, id: \.id, priority: \.isPriority)
      .map(\.preferredForm) == ["Beta", "Alpha", "bravo", "zulu"]
  )
  #expect(
    SettingsVocabularySortOrder.zToA
      .sorted(entries, by: \.preferredForm, id: \.id, priority: \.isPriority)
      .map(\.preferredForm) == ["Beta", "zulu", "bravo", "Alpha"]
  )

  let ties = [settingsEntry(5, "same"), settingsEntry(6, "Same")]
  let ascendingTies = SettingsVocabularySortOrder.aToZ
    .sorted(ties, by: \.preferredForm, id: \.id)
    .map(\.id)
  let descendingTies = SettingsVocabularySortOrder.zToA
    .sorted(ties, by: \.preferredForm, id: \.id)
    .map(\.id)
  #expect(ascendingTies == [settingsUUID(6), settingsUUID(5)])
  #expect(descendingTies == ascendingTies)
}

@Test
func personalDictionaryVocabularySortProjectsKeysOnceAndKeepsAccentTieBreaks() {
  let used = Date(timeIntervalSince1970: 200)
  let recent = Date(timeIntervalSince1970: 300)
  let entries = [
    PersonalDictionaryEntry(
      id: settingsUUID(1), preferredForm: "Café", usage: .init(useCount: 3, lastUsedAt: used)
    ),
    PersonalDictionaryEntry(
      id: settingsUUID(2), preferredForm: "CAFE", usage: .init(useCount: 3, lastUsedAt: used)
    ),
    PersonalDictionaryEntry(
      id: settingsUUID(3), preferredForm: "CAFE", usage: .init(useCount: 3, lastUsedAt: used)
    ),
    PersonalDictionaryEntry(id: settingsUUID(4), preferredForm: "Zulu", usage: .init(useCount: 7)),
    PersonalDictionaryEntry(
      id: settingsUUID(5), preferredForm: "Alpha", usage: .init(useCount: 3, lastUsedAt: recent)
    ),
    PersonalDictionaryEntry(id: settingsUUID(6), preferredForm: "Pinned", isPriority: true),
  ]
  let expected: [(SettingsVocabularySortOrder, [UInt8])] = [
    (.aToZ, [6, 5, 2, 3, 1, 4]),
    (.zToA, [6, 4, 2, 3, 1, 5]),
    (.recentlyUsed, [6, 5, 1, 2, 3, 4]),
    (.mostUsed, [6, 4, 5, 1, 2, 3]),
  ]

  for (mode, order) in expected {
    var keyReads = 0
    let result = mode.sorted(Array(entries.reversed()), by: {
      keyReads += 1
      return $0.preferredForm
    }, id: \.id, priority: \.isPriority, usage: \.usage)
    #expect(result.map(\.id) == order.map(settingsUUID))
    #expect(keyReads == entries.count)
  }
}

@Test
func personalDictionaryVocabularyUsageSortOrdersPinEntriesAndBreakTiesDeterministically() {
  let latestUse = Date(timeIntervalSince1970: 300)
  let earlierUse = Date(timeIntervalSince1970: 200)
  let entries = [
    PersonalDictionaryEntry(
      id: settingsUUID(1),
      preferredForm: "Zulu",
      usage: .init(useCount: 5, lastUsedAt: earlierUse)
    ),
    PersonalDictionaryEntry(
      id: settingsUUID(2),
      preferredForm: "Alpha",
      usage: .init(useCount: 8, lastUsedAt: latestUse)
    ),
    PersonalDictionaryEntry(
      id: settingsUUID(3),
      preferredForm: "alpha",
      usage: .init(useCount: 8, lastUsedAt: latestUse)
    ),
    PersonalDictionaryEntry(
      id: settingsUUID(4),
      preferredForm: "Beta",
      usage: .init(useCount: 12)
    ),
    PersonalDictionaryEntry(
      id: settingsUUID(5),
      preferredForm: "Pinned",
      isPriority: true,
      usage: .init(useCount: 0)
    ),
    PersonalDictionaryEntry(
      id: settingsUUID(6),
      preferredForm: "Bravo",
      usage: .init(useCount: 8, lastUsedAt: latestUse)
    ),
  ]

  let recentlyUsed = SettingsVocabularySortOrder.recentlyUsed
    .sorted(entries, by: \.preferredForm, id: \.id, priority: \.isPriority, usage: \.usage)
    .map(\.id)
  let mostUsed = SettingsVocabularySortOrder.mostUsed
    .sorted(entries, by: \.preferredForm, id: \.id, priority: \.isPriority, usage: \.usage)
    .map(\.id)

  #expect(
    recentlyUsed == [
      settingsUUID(5), settingsUUID(2), settingsUUID(3), settingsUUID(6), settingsUUID(1),
      settingsUUID(4),
    ]
  )
  #expect(
    mostUsed == [
      settingsUUID(5), settingsUUID(4), settingsUUID(2), settingsUUID(3), settingsUUID(6),
      settingsUUID(1),
    ]
  )
  #expect(SettingsVocabularySortOrder.recentlyUsed.suggestionSortOrder == .aToZ)
  #expect(SettingsVocabularySortOrder.mostUsed.suggestionSortOrder == .aToZ)
  #expect(SettingsVocabularySortOrder.zToA.suggestionSortOrder == .zToA)
  #expect(SettingsVocabularySortOrder(rawValue: "A–Z") == .aToZ)
  #expect(SettingsVocabularySortOrder(rawValue: "Z–A") == .zToA)
}

@Test
func personalDictionaryEntryListSortPassesUsageMetadata() throws {
  let repository = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let settingsSource = try String(
    contentsOf: repository.appendingPathComponent("Sources/FleckApp/VocabularySettingsPage.swift"),
    encoding: .utf8
  )
  let sortStart = try #require(
    settingsSource.range(of: "private var sortedEntries: [PersonalDictionaryEntry]")
  )
  let suggestionsStart = try #require(
    settingsSource.range(
      of: "private var sortedSuggestions: [PersonalDictionarySuggestion]",
      range: sortStart.upperBound..<settingsSource.endIndex
    )
  )
  let sortedEntriesSource = settingsSource[sortStart.lowerBound..<suggestionsStart.lowerBound]

  #expect(sortedEntriesSource.contains("sortOrder.sorted("))
  #expect(sortedEntriesSource.contains("priority: \\.isPriority"))
  #expect(sortedEntriesSource.contains("usage: \\.usage"))
}

@Test
func personalDictionarySortSettingsSearchAliasesFindSortByUsage() {
  for query in ["recently used", "most used"] {
    #expect(
      SettingsSearchIndex.results(for: query).contains { $0.target == .vocabularySort }
    )
  }
}

@Test
func personalDictionarySortPopoverKeepsSearchAndKeyboardInteractionsAccessible() throws {
  let repository = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let pageSource = try String(
    contentsOf: repository.appendingPathComponent("Sources/FleckApp/VocabularySettingsPage.swift"),
    encoding: .utf8
  )

  let sortStart = try #require(pageSource.range(of: "private var sortControl: some View"))
  let sortEnd = try #require(
    pageSource.range(
      of: "private var messages: some View",
      range: sortStart.upperBound..<pageSource.endIndex
    )
  )
  let sortSource = pageSource[sortStart.lowerBound..<sortEnd.lowerBound]

  #expect(sortSource.contains("SettingsPaperMenuSelector("))
  #expect(sortSource.contains("title: \"Sort vocabulary\""))
  #expect(sortSource.contains("selection: $sortOrder"))
  #expect(sortSource.contains("SettingsVocabularySortOrder.allCases.map"))
  #expect(sortSource.contains(".help(\"Usage reflects saved data, not live dictation.\")"))
  #expect(sortSource.contains(".accessibilityLabel(\"Sort vocabulary\")"))
  #expect(sortSource.contains(".accessibilityValue(sortOrder.rawValue)"))
  #expect(sortSource.contains(".settingsSearchAnchor(.vocabularySort, request: visibleSearchRequest)"))
  #expect(!sortSource.contains(".popover("))
  #expect(pageSource.contains("sortOrder.suggestionSortOrder.sorted("))
  #expect(pageSource.contains(".onChange(of: searchRequest?.id, initial: true)"))
  #expect(pageSource.contains(".onChange(of: hasModalPresentation)"))
}

private func settingsEntry(
  _ number: UInt8,
  _ preferredForm: String,
  aliases: [String] = [],
  enabled: Bool = true
) -> PersonalDictionaryEntry {
  PersonalDictionaryEntry(
    id: settingsUUID(number),
    preferredForm: preferredForm,
    aliases: aliases,
    isEnabled: enabled
  )
}

private func settingsSuggestion(
  _ number: UInt8,
  _ preferredForm: String,
  observed: [String] = [],
  count: Int = 1,
  observedAt: Date = Date(timeIntervalSince1970: 1_000)
) -> PersonalDictionarySuggestion {
  PersonalDictionarySuggestion(
    id: settingsUUID(number),
    preferredForm: preferredForm,
    observedForms: observed,
    observationCount: count,
    lastObservedAt: observedAt
  )
}

private actor PersonalDictionaryEntryMutationGate {
  let store: PersonalDictionaryStore
  private(set) var requestCount = 0
  private var startedWaiters: [CheckedContinuation<Void, Never>] = []
  private var releaseContinuations: [CheckedContinuation<Void, Never>] = []
  private var isReleased = false

  init(store: PersonalDictionaryStore) {
    self.store = store
  }

  func perform(
    expectedRevision: UInt64,
    mutation: PersonalDictionaryMutation
  ) async throws -> PersonalDictionaryPublishedSnapshot {
    requestCount += 1
    startedWaiters.forEach { $0.resume() }
    startedWaiters.removeAll()
    if !isReleased {
      await withCheckedContinuation { releaseContinuations.append($0) }
    }
    return try await store.mutate(expectedRevision: expectedRevision, mutation)
  }

  func waitUntilStarted() async {
    guard requestCount == 0 else { return }
    await withCheckedContinuation { startedWaiters.append($0) }
  }

  func release() {
    isReleased = true
    releaseContinuations.forEach { $0.resume() }
    releaseContinuations.removeAll()
  }
}

@MainActor
private func releaseAndWaitForPersonalDictionaryDeletion(
  _ gate: PersonalDictionaryEntryMutationGate,
  viewModel: PersonalDictionarySettingsViewModel
) async -> Bool {
  await Task { @MainActor in
    await gate.release()
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: .seconds(2))
    while viewModel.isEntryDeletionInFlight, clock.now < deadline {
      try? await clock.sleep(until: min(deadline, clock.now.advanced(by: .milliseconds(10))))
    }
    return !viewModel.isEntryDeletionInFlight
  }.value
}

private func settingsUUID(_ number: UInt8) -> UUID {
  UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, number))
}

private func temporarySettingsDictionaryRoot() -> URL {
  settingsFixtureTemporaryDirectory()
    .appendingPathComponent("FleckSettingsTests-\(UUID().uuidString)", isDirectory: true)
}

@MainActor
private func personalDictionarySettingsView(
  withAccessibilityIdentifier identifier: String,
  in view: NSView
) -> NSView? {
  if view.accessibilityIdentifier() == identifier {
    return view
  }
  for subview in view.subviews {
    if let match = personalDictionarySettingsView(
      withAccessibilityIdentifier: identifier,
      in: subview
    ) {
      return match
    }
  }
  return nil
}

@MainActor
private func personalDictionarySettingsSheet(
  attachedTo fixtureWindow: NSWindow,
  containingAccessibilityIdentifier identifier: String
) -> (NSWindow, NSView)? {
  guard let sheetWindow = fixtureWindow.attachedSheet,
    sheetWindow.sheetParent === fixtureWindow,
    let contentView = sheetWindow.contentView,
    personalDictionarySettingsAccessibilityElement(
      withAccessibilityIdentifier: identifier,
      in: contentView
    ) != nil
  else {
    return nil
  }
  return (sheetWindow, contentView)
}

@MainActor
private func requirePersonalDictionaryDeleteAccessibilityElement(
  _ identifier: String,
  row: NSView,
  entryID: UUID,
  in host: NSView,
  window: NSWindow,
  viewModel: PersonalDictionarySettingsViewModel
) async throws {
  do {
    let elementReady = try await waitForPersonalDictionaryOwnedAccessibilityElement(
      identifier, in: host, window: window
    )
    try #require(elementReady)
  } catch {
    print(
      personalDictionaryDeleteAdmissionDiagnostic(
        row: row,
        entryID: entryID,
        deleteIdentifier: identifier,
        in: host,
        window: window,
        viewModel: viewModel
      )
    )
    throw error
  }
}

@MainActor
private func waitForPersonalDictionaryOwnedAccessibilityElement(
  _ identifier: String, in host: NSView, window: NSWindow
) async throws -> Bool {
  let application = NSApplication.shared
  let clock = ContinuousClock()
  let deadline = clock.now.advanced(by: .seconds(2))
  while clock.now < deadline {
    try Task.checkCancellation()
    host.layoutSubtreeIfNeeded()
    host.displayIfNeeded()
    window.displayIfNeeded()
    try Task.checkCancellation()
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      DispatchQueue.main.async {
        continuation.resume()
      }
    }
    try Task.checkCancellation()
    guard clock.now < deadline else { break }
    let elementReady = application.isActive
      && window.isKeyWindow
      && application.keyWindow === window
      && window.isVisible
      && personalDictionarySettingsAccessibilityElement(
        withAccessibilityIdentifier: identifier,
        in: host
      ) != nil
    try Task.checkCancellation()
    guard clock.now < deadline else { break }
    if elementReady { return true }
    try await clock.sleep(until: min(deadline, clock.now.advanced(by: .milliseconds(10))))
  }
  try Task.checkCancellation()
  return false
}

@MainActor
private func requirePersonalDictionaryDeletePointerAdmission(
  row: NSView,
  entryID: UUID,
  deleteIdentifier: String,
  in host: NSView,
  window: NSWindow,
  viewModel: PersonalDictionarySettingsViewModel
) throws {
  let pointerState = personalDictionaryDeletePointerState(row: row, in: host, window: window)
  let application = NSApplication.shared
  let pointerRemainsAdmitted = pointerState.rowFrame.contains(pointerState.pointerInHost)
    && pointerState.pointerHitsOwnedContentSubtree
    && pointerState.pointerWithinVisibleFrame
    && pointerState.pointerInsideWindow
    && pointerState.pointerInsideHost
    && pointerState.windowWithinVisibleFrame
    && pointerState.rowFullyVisible
    && application.isActive
    && window.isKeyWindow
    && application.keyWindow === window
    && window.isVisible
  if !pointerRemainsAdmitted {
    print(
      personalDictionaryDeleteAdmissionDiagnostic(
        row: row,
        entryID: entryID,
        deleteIdentifier: deleteIdentifier,
        in: host,
        window: window,
        viewModel: viewModel
      )
    )
  }
  try #require(pointerRemainsAdmitted)
}

@MainActor
private struct PersonalDictionaryDeletePointerState {
  let pointerOnScreen: NSPoint
  let pointerInWindow: NSPoint
  let pointerInHost: NSPoint
  let rowFrame: NSRect
  let rowVisibleFrame: NSRect
  let rowFrameOnScreen: NSRect
  let screenVisibleFrame: NSRect
  let windowWithinVisibleFrame: Bool
  let pointerWithinVisibleFrame: Bool
  let pointerInsideWindow: Bool
  let pointerInsideHost: Bool
  let rowFullyVisible: Bool
  let pointerHitsOwnedContentSubtree: Bool
}

@MainActor
private func boundPersonalDictionaryDeleteAdmissionViewport(
  window: NSWindow,
  host: NSHostingView<AnyView>,
  screen: NSScreen,
  contentSize: NSSize
) {
  let availableFrame = screen.visibleFrame.insetBy(dx: 12, dy: 12)
  host.sizingOptions = []
  window.setContentSize(contentSize)
  let windowInsets = NSSize(
    width: max(window.frame.width - host.frame.width, 0),
    height: max(window.frame.height - host.frame.height, 0)
  )
  let maximumContentSize = NSSize(
    width: max(1, availableFrame.width - windowInsets.width),
    height: max(1, availableFrame.height - windowInsets.height)
  )
  let viewportSize = NSSize(
    width: min(contentSize.width, maximumContentSize.width),
    height: min(contentSize.height, maximumContentSize.height)
  )
  window.setContentSize(viewportSize)
  host.autoresizingMask = [.width, .height]
  host.setFrameOrigin(.zero)
  host.setFrameSize(viewportSize)
  host.layoutSubtreeIfNeeded()
  window.displayIfNeeded()
  let frame = window.frame
  window.setFrameOrigin(
    NSPoint(
      x: availableFrame.midX - frame.width / 2,
      y: availableFrame.midY - frame.height / 2
    )
  )
  window.displayIfNeeded()
  host.layoutSubtreeIfNeeded()
}

@MainActor
private func personalDictionaryScreenPoint(
  fromHostPoint point: NSPoint,
  host: NSView,
  window: NSWindow
) -> NSPoint {
  window.convertToScreen(NSRect(origin: host.convert(point, to: nil), size: .zero)).origin
}

private func personalDictionaryScreenPointsAreNear(_ lhs: NSPoint, _ rhs: NSPoint) -> Bool {
  abs(lhs.x - rhs.x) <= 1 && abs(lhs.y - rhs.y) <= 1
}

@MainActor
private func personalDictionaryDeletePointerState(
  row: NSView,
  in host: NSView,
  window: NSWindow
) -> PersonalDictionaryDeletePointerState {
  let pointerOnScreen = NSEvent.mouseLocation
  let pointerInWindow = window.convertFromScreen(NSRect(origin: pointerOnScreen, size: .zero)).origin
  let pointerInHost = host.convert(pointerInWindow, from: nil)
  let rowFrame = host.convert(row.bounds, from: row)
  let rowVisibleFrame = host.convert(row.visibleRect, from: row)
  let rowFrameOnScreen = window.convertToScreen(host.convert(rowFrame, to: nil))
  let visibleRowFrameOnScreen = window.convertToScreen(host.convert(rowVisibleFrame, to: nil))
  let screenVisibleFrame = window.screen?.visibleFrame ?? .zero
  var hitView: NSView?
  if let contentView = window.contentView,
    contentView === host,
    let hitTestSuperview = contentView.superview
  {
    let pointInSuperview = hitTestSuperview.convert(pointerInWindow, from: nil)
    hitView = contentView.hitTest(pointInSuperview)
  }
  var pointerHitsOwnedContentSubtree = false
  while let view = hitView {
    if view === host {
      pointerHitsOwnedContentSubtree = true
      break
    }
    hitView = view.superview
  }
  return PersonalDictionaryDeletePointerState(
    pointerOnScreen: pointerOnScreen,
    pointerInWindow: pointerInWindow,
    pointerInHost: pointerInHost,
    rowFrame: rowFrame,
    rowVisibleFrame: rowVisibleFrame,
    rowFrameOnScreen: rowFrameOnScreen,
    screenVisibleFrame: screenVisibleFrame,
    windowWithinVisibleFrame: screenVisibleFrame.contains(window.frame),
    pointerWithinVisibleFrame: screenVisibleFrame.contains(pointerOnScreen),
    pointerInsideWindow: window.frame.contains(pointerOnScreen),
    pointerInsideHost: host.visibleRect.contains(pointerInHost),
    rowFullyVisible: host.visibleRect.contains(rowFrame)
      && rowVisibleFrame.contains(rowFrame)
      && screenVisibleFrame.contains(rowFrameOnScreen)
      && screenVisibleFrame.contains(visibleRowFrameOnScreen),
    pointerHitsOwnedContentSubtree: pointerHitsOwnedContentSubtree
  )
}

@MainActor
private enum PersonalDictionaryDeleteAdmissionEventSequence {
  static var nextEventNumber = 30_000
}

@MainActor
private func movePersonalDictionaryDeleteAdmissionPointer(
  to point: NSPoint,
  in host: NSView,
  window: NSWindow,
  screen: NSScreen,
  row: NSView,
  entryID: UUID,
  deleteIdentifier: String,
  viewModel: PersonalDictionarySettingsViewModel
) async throws {
  do {
    try await movePersonalDictionaryOwnedPointer(to: point, in: host, window: window, screen: screen)
  } catch {
    print(
      personalDictionaryDeleteAdmissionDiagnostic(
        row: row,
        entryID: entryID,
        deleteIdentifier: deleteIdentifier,
        in: host,
        window: window,
        viewModel: viewModel
      )
    )
    throw error
  }
}

@MainActor
private func movePersonalDictionaryOwnedPointer(
  to point: NSPoint,
  in host: NSView,
  window: NSWindow,
  screen: NSScreen
) async throws {
  let pointOnScreen = personalDictionaryScreenPoint(fromHostPoint: point, host: host, window: window)
  try #require(
    NSApp.isActive && NSApp.keyWindow === window && window.isKeyWindow && window.isVisible
      && host.window === window && host.visibleRect.contains(point)
      && window.frame.contains(pointOnScreen) && screen.visibleFrame.contains(pointOnScreen)
  )
  let screenFrame = screen.frame
  let displayNumber = try #require(
    screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
  )
  let displayID = CGDirectDisplayID(displayNumber.uint32Value)
  let displayBounds = CGDisplayBounds(displayID)
  try #require(
    screenFrame.width > 0 && screenFrame.height > 0
      && displayBounds.width > 0 && displayBounds.height > 0
  )
  let pointInDisplay = CGPoint(
    x: (pointOnScreen.x - screenFrame.minX) * displayBounds.width / screenFrame.width,
    y: (screenFrame.maxY - pointOnScreen.y) * displayBounds.height / screenFrame.height
  )
  try #require(CGDisplayMoveCursorToPoint(displayID, pointInDisplay) == .success)
  let pointerOnScreen = NSEvent.mouseLocation
  try #require(personalDictionaryScreenPointsAreNear(pointerOnScreen, pointOnScreen))
  let pointerInWindow = window.convertFromScreen(NSRect(origin: pointerOnScreen, size: .zero)).origin
  let eventNumber = PersonalDictionaryDeleteAdmissionEventSequence.nextEventNumber
  PersonalDictionaryDeleteAdmissionEventSequence.nextEventNumber += 1
  let event = try #require(
    NSEvent.mouseEvent(
      with: .mouseMoved,
      location: pointerInWindow,
      modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      eventNumber: eventNumber,
      clickCount: 0,
      pressure: 0
    )
  )
  var wasDeliveredToOwnedWindow = false
  let monitor = try #require(
    NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { observedEvent in
      let observedEventNumber = observedEvent.eventNumber
      let observedWindowNumber = observedEvent.windowNumber
      MainActor.assumeIsolated {
        if observedEventNumber == eventNumber && observedWindowNumber == window.windowNumber {
          wasDeliveredToOwnedWindow = true
        }
      }
      return observedEvent
    }
  )
  defer { NSEvent.removeMonitor(monitor) }
  NSApp.postEvent(event, atStart: false)
  let clock = ContinuousClock()
  let deadline = clock.now.advanced(by: .seconds(2))
  while !wasDeliveredToOwnedWindow && clock.now < deadline {
    try Task.checkCancellation()
    try await Task.sleep(for: .milliseconds(5))
  }
  try #require(wasDeliveredToOwnedWindow, "Owned mouse-moved event must reach AppKit dispatch")
}

@MainActor
private func personalDictionaryDeleteAdmissionDiagnostic(
  row: NSView,
  entryID: UUID,
  deleteIdentifier: String,
  in host: NSView,
  window: NSWindow,
  viewModel: PersonalDictionarySettingsViewModel
) -> String {
  let pointerState = personalDictionaryDeletePointerState(row: row, in: host, window: window)
  let expectedIdentifiers = [
    "settings-vocabulary-entry-frame-\(entryID.uuidString)",
    "settings-vocabulary-entry-\(entryID.uuidString)",
    deleteIdentifier,
    "settings-vocabulary-entry-priority-\(entryID.uuidString)",
    "settings-vocabulary-delete-cancellation",
    "settings-vocabulary-delete-confirmation",
  ]
  let actualIdentifiers = expectedIdentifiers.filter {
    personalDictionarySettingsAccessibilityElement(
      withAccessibilityIdentifier: $0,
      in: host
    ) != nil
  }
  return """
  [passive synthetic failure-only Dictionary Delete admission diagnostic]
  rowID=settings-vocabulary-entry-frame-\(entryID.uuidString)
  pointerScreen=\(pointerState.pointerOnScreen) pointerWindow=\(pointerState.pointerInWindow)
  pointerLocal=\(pointerState.pointerInHost)
  hostBounds=\(host.bounds) hostVisibleRect=\(host.visibleRect)
  rowBounds=\(row.bounds) rowFrame=\(pointerState.rowFrame)
  rowVisibleRect=\(row.visibleRect) rowVisibleFrame=\(pointerState.rowVisibleFrame)
  rowScreenFrame=\(pointerState.rowFrameOnScreen)
  screenVisibleFrame=\(pointerState.screenVisibleFrame)
  windowWithinVisibleFrame=\(pointerState.windowWithinVisibleFrame)
  rowFullyVisible=\(pointerState.rowFullyVisible)
  pointerWithinVisibleFrame=\(pointerState.pointerWithinVisibleFrame)
  pointerInsideWindow=\(pointerState.pointerInsideWindow)
  pointerInsideHost=\(pointerState.pointerInsideHost)
  pointerHitsOwnedContentSubtree=\(pointerState.pointerHitsOwnedContentSubtree)
  rowHidden=\(row.isHiddenOrHasHiddenAncestor) rowAlpha=\(row.alphaValue)
  windowFrame=\(window.frame) windowVisible=\(window.isVisible) windowIsKey=\(window.isKeyWindow)
  appActive=\(NSApplication.shared.isActive) appKeyWindowMatches=\(NSApplication.shared.keyWindow === window)
  actualAXIdentifiers=\(actualIdentifiers)
  pendingRequest=\(String(describing: viewModel.pendingEntryDeletion))
  """
}

@MainActor
private func personalDictionarySettingsTableView(in view: NSView) -> NSTableView? {
  if let tableView = view as? NSTableView {
    return tableView
  }
  for subview in view.subviews {
    if let tableView = personalDictionarySettingsTableView(in: subview) {
      return tableView
    }
  }
  return nil
}

@MainActor
private func personalDictionarySettingsFieldIsFocused(
  _ field: NSTextField,
  in window: NSWindow
) -> Bool {
  if window.firstResponder === field { return true }
  guard let fieldEditor = field.currentEditor() else { return false }
  return window.firstResponder === fieldEditor
}

@MainActor
private func hostedPersonalDictionarySettingsSection(
  viewModel: PersonalDictionarySettingsViewModel,
  size: NSSize,
  dynamicTypeSize: DynamicTypeSize = .large,
  appearance: FleckThemeAppearance = .light,
  reduceMotion: Bool = false,
  centersWindow: Bool = false,
  initialHoveredID: UUID? = nil,
  pinsViewport: Bool = false
) async -> (NSWindow, NSHostingView<AnyView>) {
  NSApplication.shared.accessibilitySetValue(
    true,
    forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
  )
  let theme = FleckThemeSnapshot.resolve(
    colorTheme: .capy,
    mode: appearance == .dark ? .dark : .light,
    systemAppearance: appearance,
    reduceTransparency: false,
    increasedContrast: false
  )
  let rootView = AnyView(
    PersonalDictionarySettingsSection(
      viewModel: viewModel,
      searchRequest: .constant(nil),
      pageScrollReadyRequestID: nil,
      selectedSection: .constant(.vocabulary),
      initialHoveredID: initialHoveredID
    )
    .environment(\.fleckThemeSnapshot, theme)
    .environment(\.colorScheme, theme.colorScheme)
    .environment(\.dynamicTypeSize, dynamicTypeSize)
    .environment(\._accessibilityReduceMotion, reduceMotion)
    .padding(12)
    .background(theme.color(.window))
  )
  let host = NSHostingView(rootView: rootView)
  let style: NSWindow.StyleMask = [.titled]
  var contentSize = size
  if pinsViewport {
    host.sizingOptions = []
    if let visible = NSScreen.main?.visibleFrame, visible.height > 40 {
      let available = NSWindow.contentRect(forFrameRect: visible.insetBy(dx: 0, dy: 20), styleMask: style)
      contentSize.height = min(size.height, available.height)
    }
  }
  let window = NSWindow(
    contentRect: NSRect(origin: .zero, size: contentSize),
    styleMask: style,
    backing: .buffered,
    defer: false
  )
  window.appearance = NSAppearance(named: appearance == .dark ? .darkAqua : .aqua)
  window.contentView = host
  window.makeKeyAndOrderFront(nil)
  await settlePersonalDictionarySettingsHost(host)
  if centersWindow, let visible = (window.screen ?? NSScreen.main)?.visibleFrame {
    centerPersonalDictionaryTestWindow(window, in: visible)
    await settlePersonalDictionarySettingsHost(host)
  }
  return (window, host)
}

@MainActor
private func centerPersonalDictionaryTestWindow(_ window: NSWindow, in visible: NSRect) {
  let frame = window.frame
  let top =
    frame.height > visible.height - 40
    ? visible.maxY - 40
    : visible.minY + (visible.height + frame.height) / 2
  window.setFrame(
    NSRect(
      x: visible.midX - frame.width / 2, y: top - frame.height,
      width: frame.width, height: frame.height
    ),
    display: false
  )
}

@MainActor
private func personalDictionarySettingsViews(in view: NSView) -> [NSView] {
  [view] + view.subviews.flatMap(personalDictionarySettingsViews(in:))
}

@MainActor
private func personalDictionaryProbeFrame(_ identifier: String, in host: NSView) throws -> CGRect {
  let probe = try #require(personalDictionarySettingsView(withAccessibilityIdentifier: identifier, in: host))
  return host.convert(probe.bounds, from: probe)
}

@MainActor
private func personalDictionaryLocalSearchTextField(in view: NSView) -> NSTextField? {
  guard let box = try? personalDictionaryProbeFrame("settings-vocabulary-search-box", in: view) else {
    return nil
  }
  return personalDictionarySettingsViews(in: view)
    .compactMap { $0 as? NSTextField }
    .first { field in
      !(field is NSSearchField) && field.isEditable
        && box.contains(view.convert(NSPoint(x: field.bounds.midX, y: field.bounds.midY), from: field))
    }
}

@MainActor
private func personalDictionarySettingsAccessibilityFrame(
  _ identifier: String,
  in host: NSView
) throws -> CGRect {
  let element = try #require(
    personalDictionarySettingsAccessibilityElement(
      withAccessibilityIdentifier: identifier,
      in: host
    )
  )
  let frame = try #require(element.value(forKey: "accessibilityFrame") as? NSValue)
  return frame.rectValue
}

@MainActor
private func personalDictionaryAccessibilityElementFrame(_ element: NSObject) throws -> CGRect {
  let frame = try #require(element.value(forKey: "accessibilityFrame") as? NSValue)
  return frame.rectValue
}

@MainActor
private func personalDictionaryAccessibilityElement(
  labelled label: String,
  in view: NSView
) -> NSObject? {
  var visited: Set<ObjectIdentifier> = []
  return personalDictionaryAccessibilityElement(
    matching: { personalDictionaryAccessibilityString($0, attribute: "accessibilityLabel") == label },
    in: view,
    visited: &visited,
    depth: 0
  )
}

@MainActor
private func personalDictionarySettingsAccessibilityElement(
  withAccessibilityIdentifier identifier: String,
  in view: NSView
) -> NSObject? {
  var visited: Set<ObjectIdentifier> = []
  return personalDictionaryAccessibilityElement(
    matching: {
      personalDictionaryAccessibilityString($0, attribute: "accessibilityIdentifier") == identifier
    },
    in: view,
    visited: &visited,
    depth: 0
  )
}

@MainActor
private func personalDictionaryAccessibilityElement(
  matching predicate: @MainActor (NSObject) -> Bool,
  in value: Any,
  visited: inout Set<ObjectIdentifier>,
  depth: Int
) -> NSObject? {
  guard depth < 48, let element = value as? NSObject,
    visited.insert(ObjectIdentifier(element)).inserted
  else {
    return nil
  }

  if predicate(element) { return element }

  for child in personalDictionaryAccessibilityChildren(element) {
    if let match = personalDictionaryAccessibilityElement(
      matching: predicate,
      in: child,
      visited: &visited,
      depth: depth + 1
    ) {
      return match
    }
  }
  return nil
}

@MainActor
private func personalDictionaryAccessibilityChildren(_ element: NSObject) -> [Any] {
  let selector = NSSelectorFromString("accessibilityChildren")
  guard element.responds(to: selector) else { return [] }
  return element.perform(selector)?.takeUnretainedValue() as? [Any] ?? []
}

@MainActor
private func personalDictionaryAccessibilityString(
  _ element: NSObject,
  attribute: String
) -> String? {
  let selector = NSSelectorFromString(attribute)
  guard element.responds(to: selector) else { return nil }
  return element.perform(selector)?.takeUnretainedValue() as? String
}

@MainActor
private func personalDictionaryHostFrame(
  fromScreenFrame frame: CGRect,
  in host: NSView
) -> CGRect {
  guard let window = host.window else { return .zero }
  return host.convert(window.convertFromScreen(frame), from: nil)
}

@MainActor
private func expectPersonalDictionarySortAbovePreservesEditorOnEscape(
  in host: NSView, window: NSWindow, query: () -> String,
  field: NSTextField, editor: NSTextView
) async throws {
  let screen = try #require(window.screen)
  let visible = screen.visibleFrame
  let original = window.frame
  let identifier = "settings-search-target-vocabulary-sort"
  let originalSort = try personalDictionarySettingsAccessibilityFrame(identifier, in: host)
  let originalQuery = query()
  let selection = NSRange(location: 2, length: 3)
  defer { window.setFrameOrigin(original.origin) }
  for room in [CGFloat(1), -4] {
    let requested = original.offsetBy(dx: 0, dy: visible.minY + 12 + room - originalSort.minY)
    window.setFrame(window.constrainFrameRect(requested, to: screen), display: false)
    await settlePersonalDictionarySettingsHost(host)
    let sort = try personalDictionarySettingsAccessibilityFrame(identifier, in: host)
    try #require(visible.contains(sort) && abs(sort.minY - visible.minY - 12 - room) < 0.5)
    try #require(window.firstResponder === editor)
    editor.setSelectedRange(selection)
    try clickPersonalDictionaryControlAtPaddedEdge(identifier, in: host, window: window, dispatch: NSApp.sendEvent)
    await settlePersonalDictionaryHostAfterMenu(host)
    let panel = try #require(window.childWindows?.first, "Sort must open with \(room) pt below")
    #expect(panel.frame.minY > sort.midY)
    #expect(panel.isKeyWindow)
    panel.sendEvent(try #require(personalDictionaryEscapeEvent(for: panel)))
    await settlePersonalDictionaryHostAfterMenu(host)
    try #require((window.childWindows ?? []).isEmpty, "Escape must dismiss Sort")
    let current = try #require(personalDictionaryLocalSearchTextField(in: host))
    #expect(current === field)
    #expect(current.currentEditor() === editor)
    #expect(window.firstResponder === editor)
    #expect(editor.string == originalQuery)
    #expect(query() == originalQuery)
    #expect(editor.selectedRange() == selection)
  }
}

@MainActor
private func clickPersonalDictionaryControlAtPaddedEdge(
  _ identifier: String,
  in host: NSView,
  window: NSWindow,
  dispatch: (@MainActor (NSEvent) -> Void)? = nil
) throws {
  let frame = personalDictionaryHostFrame(
    fromScreenFrame: try personalDictionarySettingsAccessibilityFrame(identifier, in: host),
    in: host
  )
  let point = NSPoint(
    x: frame.minX + 1,
    y: host.isFlipped ? frame.minY + 1 : frame.maxY - 1
  )
  try sendPersonalDictionaryMouseClick(at: point, in: host, window: window, dispatch: dispatch)
}

@MainActor
private func sendPersonalDictionaryMouseClick(
  at point: NSPoint,
  in host: NSView,
  window: NSWindow,
  dispatch: (@MainActor (NSEvent) -> Void)? = nil
) throws {
  for event in try personalDictionaryMouseClickEvents(at: point, in: host, window: window) {
    (dispatch ?? window.sendEvent)(event)
  }
}

@MainActor
private func personalDictionaryMouseClickEvents(
  at point: NSPoint, in host: NSView, window: NSWindow
) throws -> [NSEvent] {
  let location = host.convert(point, to: nil)
  return try [
    (NSEvent.EventType.leftMouseDown, 1, 1.0),
    (NSEvent.EventType.leftMouseUp, 2, 0.0),
  ].map { eventType, eventNumber, pressure in
    try #require(
      NSEvent.mouseEvent(
        with: eventType,
        location: location,
        modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: window.windowNumber,
        context: nil,
        eventNumber: eventNumber,
        clickCount: 1,
        pressure: Float(pressure)
      )
    )
  }
}

@MainActor
private func movePersonalDictionaryPointer(
  to point: NSPoint,
  in host: NSView,
  window: NSWindow
) throws {
  let pointInWindow = host.convert(point, to: nil)
  let pointOnScreen = window.convertToScreen(NSRect(origin: pointInWindow, size: .zero)).origin
  let pointer = NSEvent.mouseLocation
  window.setFrameOrigin(
    NSPoint(
      x: pointer.x - (pointOnScreen.x - window.frame.minX),
      y: pointer.y - (pointOnScreen.y - window.frame.minY)
    )
  )
  host.updateTrackingAreas()
  window.displayIfNeeded()
  let event = try #require(
    NSEvent.mouseEvent(
      with: .mouseMoved,
      location: window.convertFromScreen(NSRect(origin: pointer, size: .zero)).origin,
      modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      eventNumber: 1,
      clickCount: 0,
      pressure: 0
    )
  )
  window.sendEvent(event)
}

@MainActor
private func recordPersonalDictionaryFailure(in host: NSView, name: String, detail: String) {
  guard let path = ProcessInfo.processInfo.environment["FLECK_DICTIONARY_SETTINGS_FAILURE_DIR"],
    !path.isEmpty
  else { return }

  let directory = URL(fileURLWithPath: path, isDirectory: true)
  let window = host.window
  var lines = [
    detail,
    "appActive=\(NSApp.isActive) keyWindow=\(window?.isKeyWindow ?? false) firstResponder=\(window?.firstResponder is NSTextView ? "text view" : "other")",
    "windowFrame=\(window?.frame ?? .zero) hostBounds=\(host.bounds) visibleFrame=\(window?.screen?.visibleFrame ?? .zero)",
  ]
  var visited = Set<ObjectIdentifier>()
  func append(_ element: NSObject, depth: Int) {
    guard depth < 48, visited.count < 256,
      visited.insert(ObjectIdentifier(element)).inserted
    else { return }
    let role = personalDictionaryAccessibilityString(element, attribute: "accessibilityRole") ?? "-"
    let identifier = personalDictionaryAccessibilityString(element, attribute: "accessibilityIdentifier") ?? "-"
    lines.append("\(String(repeating: " ", count: depth))\(role) \(identifier.prefix(160))")
    for child in personalDictionaryAccessibilityChildren(element) {
      if let child = child as? NSObject { append(child, depth: depth + 1) }
    }
  }
  append(host, depth: 0)
  do {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try lines.joined(separator: "\n").write(
      to: directory.appendingPathComponent("\(name)-ax.txt"), atomically: true, encoding: .utf8
    )
  } catch {
    print("Failed to write Vocabulary accessibility diagnostics for \(name)")
  }
  do {
    _ = try capturePersonalDictionaryHost(host, name: name, directory: directory)
  } catch {
    print("Failed to write Vocabulary host capture for \(name)")
  }
}

@MainActor
private func capturePersonalDictionaryHost(
  _ host: NSView,
  name: String,
  directory: URL? = ProcessInfo.processInfo.environment["FLECK_DICTIONARY_SETTINGS_CAPTURE_DIR"]
    .map { URL(fileURLWithPath: $0, isDirectory: true) }
) throws -> NSBitmapImageRep {
  host.layoutSubtreeIfNeeded()
  host.displayIfNeeded()
  host.window?.displayIfNeeded()
  let scale = host.window?.backingScaleFactor ?? 1
  let image = try #require(
    NSBitmapImageRep(
      bitmapDataPlanes: nil,
      pixelsWide: max(Int((host.bounds.width * scale).rounded(.up)), 1),
      pixelsHigh: max(Int((host.bounds.height * scale).rounded(.up)), 1),
      bitsPerSample: 8,
      samplesPerPixel: 4,
      hasAlpha: true,
      isPlanar: false,
      colorSpaceName: .deviceRGB,
      bytesPerRow: 0,
      bitsPerPixel: 0
    )
  )
  image.size = host.bounds.size
  host.cacheDisplay(in: host.bounds, to: image)

  if let directory {
    try FileManager.default.createDirectory(
      at: directory,
      withIntermediateDirectories: true
    )
    let data = try #require(image.representation(using: .png, properties: [:]))
    try data.write(
      to: directory.appendingPathComponent("\(name).png"),
      options: .atomic
    )
  }

  return image
}

@MainActor
private func personalDictionaryAccentPixelCount(
  in image: NSBitmapImageRep,
  host: NSView,
  frame: CGRect,
  accent: NSColor,
  matchingTolerance: CGFloat = 0.45
) -> Int {
  guard
    let target = accent.usingColorSpace(.deviceRGB),
    host.bounds.width > 0,
    host.bounds.height > 0
  else {
    return 0
  }

  let scaleX = CGFloat(image.pixelsWide) / host.bounds.width
  let scaleY = CGFloat(image.pixelsHigh) / host.bounds.height
  let minX = max(Int(((frame.minX - host.bounds.minX) * scaleX).rounded(.down)), 0)
  let maxX = min(Int(((frame.maxX - host.bounds.minX) * scaleX).rounded(.up)), image.pixelsWide)
  let originY = host.isFlipped ? frame.minY - host.bounds.minY : host.bounds.maxY - frame.maxY
  let minY = max(Int((originY * scaleY).rounded(.down)), 0)
  let maxY = min(Int(((originY + frame.height) * scaleY).rounded(.up)), image.pixelsHigh)
  var matchingPixels = 0

  for y in minY..<maxY {
    for x in minX..<maxX {
      guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
      let distance = abs(color.redComponent - target.redComponent)
        + abs(color.greenComponent - target.greenComponent)
        + abs(color.blueComponent - target.blueComponent)
      if color.alphaComponent > 0.5 && distance < matchingTolerance {
        matchingPixels += 1
      }
    }
  }
  return matchingPixels
}

@MainActor
private func personalDictionaryColorContrast(_ first: NSColor, _ second: NSColor) -> CGFloat {
  func luminance(_ source: NSColor) -> CGFloat {
    guard let color = source.usingColorSpace(.deviceRGB) else { return 0 }
    func linearized(_ component: CGFloat) -> CGFloat {
      component <= 0.04045
        ? component / 12.92
        : pow((component + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * linearized(color.redComponent)
      + 0.7152 * linearized(color.greenComponent)
      + 0.0722 * linearized(color.blueComponent)
  }

  let firstLuminance = luminance(first)
  let secondLuminance = luminance(second)
  return (max(firstLuminance, secondLuminance) + 0.05)
    / (min(firstLuminance, secondLuminance) + 0.05)
}

@MainActor
private func personalDictionaryCommandFEvent(for window: NSWindow) -> NSEvent? {
  NSEvent.keyEvent(
    with: .keyDown,
    location: .zero,
    modifierFlags: [.command],
    timestamp: ProcessInfo.processInfo.systemUptime,
    windowNumber: window.windowNumber,
    context: nil,
    characters: "f",
    charactersIgnoringModifiers: "f",
    isARepeat: false,
    keyCode: 3
  )
}

@MainActor
private func personalDictionaryEscapeEvent(for window: NSWindow?) -> NSEvent? {
  NSEvent.keyEvent(
    with: .keyDown,
    location: .zero,
    modifierFlags: [],
    timestamp: ProcessInfo.processInfo.systemUptime,
    windowNumber: window?.windowNumber ?? 0,
    context: nil,
    characters: "\u{1b}",
    charactersIgnoringModifiers: "\u{1b}",
    isARepeat: false,
    keyCode: 53
  )
}

@MainActor
private func settlePersonalDictionaryHostAfterMenu(_ view: NSView) async {
  await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
    RunLoop.main.perform(inModes: [.default]) { continuation.resume() }
  }
  await settlePersonalDictionarySettingsHost(view)
}

@MainActor
private func settlePersonalDictionarySettingsHost(_ view: NSView) async {
  for _ in 0..<40 {
    view.layoutSubtreeIfNeeded()
    await Task.yield()
  }
}
