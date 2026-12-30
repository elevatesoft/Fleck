import AppKit
import FleckCore
import Foundation
import SwiftUI
import Testing

@testable import FleckApp

private let smallScreensCaptureDirectory = ProcessInfo.processInfo.environment[
  "FLECK_SMALL_SCREENS_VISUAL_CAPTURE_DIRECTORY"
]

private struct PanelBoard {
  struct Activity {
    let note: Note
    let agent: String
    let createdAt: Date
    let operation: AgentActivityOperation
    var before = ""
    var after = "Added line"
    var isRead = true
  }

  var folders: [Folder] = []
  var notes: [Note]
  var selected: Note
  var trash: [TrashedNote] = []
  var activity: [Activity] = []
  var query = ""
  var expandsFirstChange = false
  let kind: NotesPanelKind
}

private final class RetinaCaptureWindow: NSWindow {
  var takesKeyFocus = false
  override var backingScaleFactor: CGFloat { 2 }
  override var canBecomeKey: Bool { takesKeyFocus }
}

@MainActor
private func captureOnScreen(_ view: some View, size: NSSize, dark: Bool, file: URL) async throws {
  let host = NSHostingView(
    rootView: view.frame(width: size.width, height: size.height, alignment: .top)
  )
  host.sizingOptions = []
  let window = NSWindow(
    contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
    backing: .buffered, defer: false
  )
  window.isReleasedWhenClosed = false
  window.colorSpace = .sRGB
  window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
  window.contentView = host
  window.setContentSize(size)
  window.orderFrontRegardless()
  defer {
    window.contentView = nil
    window.orderOut(nil)
  }
  for _ in 0..<40 {
    host.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(25))
  }
  let image = try #require(
    CGWindowListCreateImage(
      .null, .optionIncludingWindow, CGWindowID(window.windowNumber),
      [.boundsIgnoreFraming, .nominalResolution]
    ))
  try FileManager.default.createDirectory(
    at: file.deletingLastPathComponent(), withIntermediateDirectories: true
  )
  try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
    .write(to: file, options: .atomic)
}

@MainActor
private func writeSmallScreen(
  _ view: some View, size: NSSize, dark: Bool, increasedContrast: Bool = false, name: String,
  takesKeyFocus: Bool = false, prepare: () -> Void = {}
) async throws {
  let directory = URL(fileURLWithPath: try #require(smallScreensCaptureDirectory), isDirectory: true)
  let file = directory.appendingPathComponent("\(name).png")
  try FileManager.default.createDirectory(
    at: file.deletingLastPathComponent(), withIntermediateDirectories: true
  )
  prepare()
  let host = NSHostingView(
    rootView: view.frame(width: size.width, height: size.height, alignment: .top)
      .environment(\.displayScale, 2)
  )
  host.sizingOptions = []
  let window = RetinaCaptureWindow(
    contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
    backing: .buffered, defer: false
  )
  window.isReleasedWhenClosed = false
  window.takesKeyFocus = takesKeyFocus
  window.appearance = NSAppearance(
    named: increasedContrast
      ? (dark ? .accessibilityHighContrastDarkAqua : .accessibilityHighContrastAqua)
      : (dark ? .darkAqua : .aqua)
  )
  window.contentView = host
  window.setContentSize(size)
  window.orderFrontRegardless()
  defer {
    window.contentView = nil
    window.orderOut(nil)
  }
  if takesKeyFocus {
    NSApplication.shared.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
  }
  for _ in 0..<40 {
    host.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(25))
  }
  if takesKeyFocus { #expect(window.isKeyWindow) }
  let image = try #require(
    NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )
  )
  image.size = size
  host.cacheDisplay(in: host.bounds, to: image)
  let exported = image.converting(to: .sRGB, renderingIntent: .default) ?? image
  try #require(exported.representation(using: .png, properties: [:]))
    .write(to: file, options: .atomic)
  guard name.first?.isNumber == true else { return }
  window.contentView = nil
  window.orderOut(nil)
  prepare()
  try await captureOnScreen(
    view, size: size, dark: dark,
    file: directory.appendingPathComponent("onscreen/\(name).png")
  )
}

private var captureCalendar: Calendar {
  let secondsToday = Int(Date().timeIntervalSince1970) % 86_400
  var offset = 18 * 3_600 - secondsToday
  if offset > 43_200 { offset -= 86_400 }
  if offset < -43_200 { offset += 86_400 }
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = TimeZone(secondsFromGMT: offset / 60 * 60)!
  calendar.locale = Locale(identifier: "en_US")
  return calendar
}

@MainActor
private func renderPanelBoard(
  _ board: PanelBoard, name: String, dark: Bool = true,
  colorTheme: FleckColorTheme = .capy, notesTheme: FleckNotesSolidTheme? = nil,
  increasedContrast: Bool = false, chrome: FleckChromeAppearance = .solid,
  size: NSSize = NSSize(width: 780, height: 560), dynamicTypeSize: DynamicTypeSize = .large
) async throws {
  let root = FileManager.default.temporaryDirectory
    .appendingPathComponent("SmallScreens-\(UUID().uuidString)", isDirectory: true)
  defer { try? FileManager.default.removeItem(at: root) }
  var preferences = AppPreferences()
  preferences.theme = dark ? .dark : .light
  preferences.colorTheme = colorTheme
  preferences.notesSolidTheme = notesTheme
  preferences.chromeAppearance = chrome
  preferences.showAgentUpdateBanners = false
  preferences.dictationCapsuleEnabled = false
  let store = LocalStore(rootURL: root)
  let workspace = Workspace(
    notes: board.notes, selectedNoteID: board.selected.id, folders: board.folders
  )
  try await store.save(workspace: workspace, preferences: preferences)
  for item in board.trash {
    try await LocalStore(rootURL: root, now: { item.deletedAt }).save(
      workspace: workspace, preferences: preferences, trashedNotes: [item.note]
    )
  }
  let activityStore = AgentActivityStore(rootURL: root)
  var changeIDs: [UUID] = []
  for change in board.activity {
    let transaction = PreparedAgentTransaction(
      changeID: UUID(), noteID: change.note.id, noteTitle: change.note.title,
      actor: .integration(profileID: UUID(), displayName: change.agent), operationID: UUID(),
      createdAt: change.createdAt, operation: change.operation,
      patch: AgentTextPatch(
        beforeText: change.before, afterText: change.after,
        range: NSRange(location: 0, length: change.before.utf16.count),
        prefixContext: "", suffixContext: ""
      ),
      previousRevision: 0, resultingRevision: 1, resultingBodySHA256: ""
    )
    try activityStore.prepare(transaction)
    try activityStore.commit(
      changeID: transaction.changeID,
      receipt: AgentWriteReceipt(
        changeID: transaction.changeID, noteID: change.note.id,
        previousRevision: 0, resultingRevision: 1
      )
    )
    changeIDs.append(transaction.changeID)
  }
  let state = AppState(store: store, agentActivityStore: activityStore)
  await state.waitUntilInitialLoad()
  await state.waitForAgentActivityRefresh()
  await state.refreshTrash()
  for (change, id) in zip(board.activity, changeIDs) where change.isRead {
    _ = activityStore.markInboxRecordRead(id: id)
  }
  let runtime = DictationRuntime(appState: state, applicationSupportURL: root)
  let controller = WorkspaceSearchController()
  let present = {
    controller.present(for: board.selected.id, kind: board.kind)
    controller.query = board.query
    if board.expandsFirstChange { controller.expandedRowID = changeIDs.first?.uuidString }
  }
  let snapshot = FleckThemeSnapshot.resolve(
    colorTheme: colorTheme, mode: preferences.theme, systemAppearance: dark ? .dark : .light,
    reduceTransparency: false, increasedContrast: increasedContrast
  )
  try await writeSmallScreen(
    NotesPanel(dictationRuntime: runtime, sizing: .container, searchController: controller)
      .environmentObject(state)
      .fleckTheme(state, snapshot: snapshot)
      .environment(\.calendar, captureCalendar)
      .environment(\.locale, Locale(identifier: "en_US"))
      .environment(\.dynamicTypeSize, dynamicTypeSize),
    size: size, dark: dark, increasedContrast: increasedContrast, name: name, prepare: present
  )
  await runtime.shutdown()
}

private struct PanelFixtures {
  let checkout: Folder
  let releases: Folder
  let reading: Folder
  let webhook: Note
  let release: Note
  let onCall: Note
  let refunds: Note
  let queue: Note

  init() throws {
    let checkout = try Folder(name: "Checkout")
    let releases = try Folder(name: "Releases")
    let reading = try Folder(name: "Reading")
    func note(_ title: String, _ body: String, _ folder: Folder, age: TimeInterval) -> Note {
      Note(
        title: title, body: body, modifiedAt: Date().addingTimeInterval(-age),
        revision: 1, folderID: folder.id
      )
    }
    self.checkout = checkout
    self.releases = releases
    self.reading = reading
    webhook = note(
      "Webhook retries",
      "Retry after 30 seconds\nGive up after 3 tries\n\nSome orders are charged twice.",
      checkout, age: 60
    )
    release = note("Release 2.4", "Ship the new checkout.", releases, age: 120)
    onCall = note("On-call notes", "Who to page and when.", checkout, age: 180)
    refunds = note("Refunds API", "How refunds are issued.", checkout, age: 240)
    queue = note("Queue design", "Workers and backoff.", reading, age: 300)
  }

  var folders: [Folder] { [checkout, releases, reading] }

  func board(_ kind: NotesPanelKind, notes: [Note]? = nil, query: String = "") -> PanelBoard {
    PanelBoard(
      folders: folders, notes: notes ?? [webhook, release, onCall, refunds, queue],
      selected: webhook, query: query, kind: kind
    )
  }

  var searchResults: PanelBoard {
    var first = webhook
    first.body = "The queue retries before the first attempt has finished"
    var second = refunds
    second.body = "Safe to retry with the same key for 24 hours"
    second.modifiedAt = Date().addingTimeInterval(-90)
    var third = onCall
    third.body = "Page Priya if retries pass 500 an hour"
    var board = board(.search, notes: [first, second, third], query: "retr")
    board.selected = first
    return board
  }

  var backlinks: PanelBoard {
    func linking(_ note: Note, _ prefix: String, _ suffix: String) -> Note {
      var note = note
      note.body = "\(prefix)[Webhook retries](fleck://note/\(webhook.id.uuidString))\(suffix)"
      return note
    }
    return board(.backlinks, notes: [
      webhook,
      linking(refunds, "Uses the same idempotency key as ", "."),
      linking(release, "Blocked until ", " ships."),
      linking(onCall, "If orders double up, start with ", "."),
      linking(queue, "Backoff numbers came from ", "."),
    ].enumerated().map { index, note in
      var note = note
      note.modifiedAt = Date().addingTimeInterval(-60 * Double(index))
      return note
    })
  }

  var activity: PanelBoard {
    let now = Date()
    let calendar = captureCalendar
    let today = calendar.startOfDay(for: now)
    func yesterday(_ hour: Int, _ minute: Int) -> Date {
      today.addingTimeInterval(-86_400 + Double(hour * 3_600 + minute * 60))
    }
    var board = board(.activity)
    board.activity = [
      .init(
        note: webhook, agent: "Codex", createdAt: now.addingTimeInterval(-4 * 60),
        operation: .replaceLines, before: "Retry after 10 seconds\nGive up after 5 tries",
        after: "Retry after 30 seconds\nGive up after 3 tries", isRead: false
      ),
      .init(
        note: release, agent: "Claude Code", createdAt: now.addingTimeInterval(-26 * 60),
        operation: .addTask, after: "○ Write notes", isRead: false
      ),
      .init(
        note: refunds, agent: "Codex", createdAt: now.addingTimeInterval(-3 * 3_600),
        operation: .appendText
      ),
      .init(
        note: release, agent: "Claude Code", createdAt: yesterday(17, 12),
        operation: .setTaskState, before: "○ Tag the build", after: "● Tag the build"
      ),
      .init(note: onCall, agent: "Codex", createdAt: yesterday(11, 40), operation: .renameTask),
    ]
    return board
  }

  var expandedActivity: PanelBoard {
    var board = activity
    board.activity[0].isRead = true
    board.expandsFirstChange = true
    return board
  }

  var activityChange: PanelBoard {
    var board = expandedActivity
    board.activity = Array(board.activity.prefix(3))
    return board
  }

  var trash: PanelBoard {
    func trashed(_ title: String, _ body: String, daysAgo: Double) -> TrashedNote {
      TrashedNote(
        note: Note(title: title, body: body),
        deletedAt: Date().addingTimeInterval(-daysAgo * 86_400 - 60)
      )
    }
    var board = board(.trash)
    board.trash = [
      trashed("Old meeting notes", "Agenda: budget review, hiring plan, offsite dates", daysAgo: 1),
      trashed("Launch email draft", "Hi everyone, the new release is ready to try", daysAgo: 3),
      trashed("Film to pick up", "Two rolls at the lab, ready Thursday", daysAgo: 28),
    ]
    return board
  }
}

private enum VocabularyBoard {
  case list, editing, suggestions, empty, emptySuggestions, noMatches
}

@MainActor
private func renderVocabularyBoard(
  _ board: VocabularyBoard, name: String, dark: Bool = true,
  colorTheme: FleckColorTheme = .capy, notesTheme: FleckNotesSolidTheme? = nil,
  increasedContrast: Bool = false, showsSuggestionSwitch: Bool = true,
  dynamicTypeSize: DynamicTypeSize = .large, suggestsFromEdits: Bool = true,
  takesKeyFocus: Bool = false, editedWord: String = "Priya", learnedSpellings: [String] = [],
  dismissedPairs: [(heard: String, meant: String)] = [], height: CGFloat = 554,
  disabledWord: String? = nil
) async throws {
  let root = FileManager.default.temporaryDirectory
    .appendingPathComponent("SmallScreensVocabulary-\(UUID().uuidString)", isDirectory: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let store = PersonalDictionaryStore(rootURL: root)
  let words: [(String, [String])] = [
    ("Fleck", ["Flex", "fleck"]), ("Idempotency key", ["item potency key"]),
    ("Kubernetes", ["cooper netties"]), ("MCP", ["em see pee"]), ("Priya", ["Pria", "Prea"]),
    ("Supabase", ["super base"]), ("Webhook", ["web hook"]),
  ]
  var entries: [PersonalDictionaryEntry] = []
  if board != .empty {
    for (word, aliases) in words {
      let entry = PersonalDictionaryEntry(
        preferredForm: word, aliases: aliases, isPriority: word == "Fleck", isEnabled: word != disabledWord
      )
      try await store.upsert(entry)
      entries.append(entry)
    }
    if board != .emptySuggestions {
      for (word, heard) in [
        ("Anthropic", "and tropic"), ("Grafana", "graph Anna"), ("Postgres", "post grass"),
      ] {
        try await store.recordSuggestion(
          PersonalDictionarySuggestion(
            id: UUID(), preferredForm: word, observedForms: [heard], observationCount: 3,
            lastObservedAt: Date()
          )
        )
      }
    }
  }
  let viewModel = PersonalDictionarySettingsViewModel(store: store)
  await viewModel.load()
  if board == .editing {
    viewModel.beginEditingEntry(
      try #require(viewModel.entries.first { $0.preferredForm == editedWord })
    )
  }
  if board == .suggestions || board == .emptySuggestions { viewModel.filter = .suggestions }
  if board == .noMatches { viewModel.query = "quartzgarden" }
  var preferences = AppPreferences()
  preferences.theme = dark ? .dark : .light
  preferences.colorTheme = colorTheme
  preferences.notesSolidTheme = notesTheme
  let theme = SettingsPaperStyle.snapshot(
    FleckThemeSnapshot.resolve(
      colorTheme: colorTheme, mode: preferences.theme, systemAppearance: dark ? .dark : .light,
      reduceTransparency: false, increasedContrast: increasedContrast
    ),
    preferences: preferences
  )
  let suite = "SmallScreensVocabulary-\(UUID().uuidString)"
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let hoveredID: UUID? =
    switch board {
    case .list: entries.first { $0.preferredForm == "MCP" }?.id
    case .suggestions: viewModel.suggestions.first { $0.preferredForm == "Anthropic" }?.id
    case .editing, .empty, .emptySuggestions, .noMatches: nil
    }
  let state = AppState(store: LocalStore(rootURL: root.appendingPathComponent("app")))
  await state.waitUntilInitialLoad()
  state.updatePreferences { $0.suggestVocabularyFromEdits = suggestsFromEdits }
  if !learnedSpellings.isEmpty || !dismissedPairs.isEmpty {
    var learning = VocabularyEditLearningState()
    let edited = try #require(entries.first { $0.preferredForm == editedWord })
    learning.learned = Set(
      learnedSpellings.map { VocabularyLearnedSpelling(entryID: edited.id, alias: $0) }
    )
    learning.dismissed = Set(
      dismissedPairs.map { VocabularyEditLearningState.key(heard: $0.heard, meant: $0.meant) }
    )
    try JSONEncoder().encode(learning).write(
      to: store.fileURL.deletingLastPathComponent()
        .appendingPathComponent("vocabulary-learning.json")
    )
    state.vocabularyLearning = VocabularyLearningMonitor(
      learner: VocabularyEditLearner(store: store, isKnownWord: { _ in true })
    )
  }
  try await writeSmallScreen(
    PersonalDictionarySettingsSection(
      viewModel: viewModel, searchRequest: .constant(nil), pageScrollReadyRequestID: nil,
      selectedSection: .constant(.vocabulary),
      appState: showsSuggestionSwitch ? state : nil,
      initialHoveredID: hoveredID
    )
    .defaultAppStorage(defaults)
    .padding(EdgeInsets(top: 26, leading: 32, bottom: 28, trailing: 32))
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(theme.color(.window))
    .environment(\.fleckThemeSnapshot, theme)
    .environment(\.colorScheme, theme.colorScheme)
    .environment(\.dynamicTypeSize, dynamicTypeSize),
    size: NSSize(width: 626, height: height), dark: dark, increasedContrast: increasedContrast,
    name: name, takesKeyFocus: takesKeyFocus
  )
}

@Test(.enabled(if: smallScreensCaptureDirectory != nil)) @MainActor
func smallScreensRenderTheNotesPanelBoards() async throws {
  let fixtures = try PanelFixtures()
  try await renderPanelBoard(fixtures.board(.search), name: "01-search-open")
  try await renderPanelBoard(fixtures.searchResults, name: "02-search-results")
  try await renderPanelBoard(
    fixtures.board(.search, query: "invoice"), name: "03-search-no-results"
  )
  try await renderPanelBoard(fixtures.backlinks, name: "04-backlinks")
  try await renderPanelBoard(fixtures.board(.backlinks), name: "05-backlinks-empty")
  try await renderPanelBoard(fixtures.activity, name: "06-activity")
  try await renderPanelBoard(fixtures.activityChange, name: "07-activity-change")
  try await renderPanelBoard(fixtures.board(.activity), name: "08-activity-empty")
  try await renderPanelBoard(fixtures.trash, name: "09-trash")
  try await renderPanelBoard(fixtures.board(.trash), name: "10-trash-empty")

  try await renderPanelBoard(fixtures.searchResults, name: "light-search", dark: false)
  try await renderPanelBoard(fixtures.backlinks, name: "light-backlinks", dark: false)
  try await renderPanelBoard(fixtures.expandedActivity, name: "light-activity", dark: false)
  try await renderPanelBoard(fixtures.trash, name: "light-trash", dark: false)
  try await renderPanelBoard(
    fixtures.board(.search), name: "narrow-search", size: NSSize(width: 420, height: 400)
  )

  for dark in [true, false] {
    let prefix = dark ? "mono-dark" : "mono-light"
    try await renderPanelBoard(
      fixtures.searchResults, name: "\(prefix)-search-results", dark: dark, colorTheme: .monochrome
    )
    try await renderPanelBoard(
      fixtures.activityChange, name: "\(prefix)-activity-change", dark: dark, colorTheme: .monochrome
    )
    try await renderPanelBoard(
      fixtures.trash, name: "\(prefix)-trash", dark: dark, colorTheme: .monochrome
    )
  }
  try await renderPanelBoard(
    fixtures.searchResults, name: "mono-contrast-search-results", colorTheme: .monochrome,
    increasedContrast: true
  )
}

@Test(.enabled(if: smallScreensCaptureDirectory != nil)) @MainActor
func smallScreensRenderTheVocabularyBoards() async throws {
  try await renderVocabularyBoard(.list, name: "11-vocabulary")
  try await renderVocabularyBoard(.editing, name: "12-vocabulary-editing")
  try await renderVocabularyBoard(.suggestions, name: "13-vocabulary-suggestions")
  try await renderVocabularyBoard(
    .suggestions, name: "compare-13-without-switch", showsSuggestionSwitch: false
  )
  try await renderVocabularyBoard(
    .suggestions, name: "dynamic-type-vocabulary-suggestions", dynamicTypeSize: .accessibility5
  )
  try await renderVocabularyBoard(.empty, name: "14-vocabulary-empty")
  try await renderVocabularyBoard(.list, name: "light-vocabulary", dark: false)

  for dark in [true, false] {
    try await renderVocabularyBoard(
      .editing, name: "\(dark ? "mono-dark" : "mono-light")-vocabulary-editing", dark: dark,
      colorTheme: .monochrome
    )
  }
  try await renderVocabularyBoard(
    .editing, name: "mono-contrast-vocabulary-editing", colorTheme: .monochrome,
    increasedContrast: true
  )
}

@Test(.enabled(if: smallScreensCaptureDirectory != nil)) @MainActor
func smallScreensRenderSettingsPolish() async throws {
  let root = FileManager.default.temporaryDirectory
    .appendingPathComponent("SettingsPolish-\(UUID().uuidString)", isDirectory: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let history = DictationHistoryController(store: DictationHistoryStore(rootURL: root))
  let stats = [
    ModelDetailStat(id: "speed", value: "145.8×", caption: "Faster than realtime"),
    ModelDetailStat(id: "errors", value: "2.1%", caption: "Word error rate"),
    ModelDetailStat(id: "size", value: "464 MB", caption: "Download"),
    ModelDetailStat(id: "language", value: "English", caption: "Language"),
  ]
  for dark in [true, false] {
    let appearance = dark ? "dark" : "light"
    let theme = FleckThemeSnapshot.resolve(
      colorTheme: .capy, mode: dark ? .dark : .light, systemAppearance: dark ? .dark : .light,
      reduceTransparency: false, increasedContrast: false
    )
    for (board, name) in [
      (VocabularyBoard.list, "vocabulary-rows"), (.empty, "vocabulary-empty"),
      (.emptySuggestions, "vocabulary-empty-suggestions"), (.noMatches, "vocabulary-no-matches"),
    ] {
      try await renderVocabularyBoard(
        board, name: "\(appearance)-\(name)", dark: dark, disabledWord: "Webhook"
      )
    }
    let detail = ModelDetailContent(
      id: "parakeet", title: "Parakeet TDT 0.6B v2", subtitle: "Dictation · NVIDIA",
      provider: .nvidia, purpose: "Turns your speech into text on this Mac.", stats: stats,
      footnote: "External benchmark", rows: []
    )
    try await writeSmallScreen(
      ModelDetailPage(
        content: detail, status: .init(text: "Ready · In use", dot: .ready),
        contentWidth: 626, onBack: {}, action: { Button("Remove") {} }
      )
      .padding(.top, 24)
      .background(theme.color(.window))
      .environment(\.fleckThemeSnapshot, theme)
      .environment(\.colorScheme, theme.colorScheme),
      size: NSSize(width: 626, height: 460), dark: dark, name: "\(appearance)-models-detail"
    )
    try await writeSmallScreen(
      ModelCreditsPage(items: [], contentWidth: 626, onBack: {})
        .padding(.top, 24)
        .background(theme.color(.window))
        .environment(\.fleckThemeSnapshot, theme)
        .environment(\.colorScheme, theme.colorScheme),
      size: NSSize(width: 626, height: 320), dark: dark, name: "\(appearance)-models-credits"
    )
    try await writeSmallScreen(
      DictationHistoryView(history: history, onOpenDestination: { _ in })
        .background(theme.color(.window))
        .environment(\.fleckThemeSnapshot, theme)
        .environment(\.colorScheme, theme.colorScheme),
      size: NSSize(width: 626, height: 460), dark: dark, name: "\(appearance)-dictation-history-empty"
    )
  }
}

@Test(.enabled(if: smallScreensCaptureDirectory != nil)) @MainActor
func smallScreensRenderIncreasedContrastAndLargestType() async throws {
  let fixtures = try PanelFixtures()
  let themes: [(name: String, colorTheme: FleckColorTheme, notesTheme: FleckNotesSolidTheme?, dark: Bool)] = [
    ("monochrome", .monochrome, nil, true), ("everforest", .monochrome, .everforest, true),
    ("tidal", .monochrome, .tidal, true), ("capy", .capy, nil, false), ("oled", .oled, nil, false),
  ]
  for theme in themes {
    let prefix = "contrast/\(theme.name)-\(theme.dark ? "dark" : "light")"
    try await renderPanelBoard(
      fixtures.activityChange, name: "\(prefix)-activity-change", dark: theme.dark,
      colorTheme: theme.colorTheme, notesTheme: theme.notesTheme, increasedContrast: true
    )
    try await renderVocabularyBoard(
      .editing, name: "\(prefix)-vocabulary-editing", dark: theme.dark,
      colorTheme: theme.colorTheme, notesTheme: theme.notesTheme, increasedContrast: true
    )
  }
  try await renderPanelBoard(
    fixtures.searchResults, name: "dynamic-type-search-results", dynamicTypeSize: .accessibility5
  )
}

@Test(.enabled(if: smallScreensCaptureDirectory != nil)) @MainActor
func smallScreensRenderTheSuggestionSwitch() async throws {
  let themes: [(name: String, colorTheme: FleckColorTheme, dark: Bool)] = [
    ("monochrome-dark", .monochrome, true), ("monochrome-light", .monochrome, false),
    ("capy-dark", .capy, true), ("capy-light", .capy, false),
  ]
  for theme in themes {
    for isOn in [true, false] {
      try await renderVocabularyBoard(
        .suggestions, name: "switch/\(theme.name)-\(isOn ? "on" : "off")", dark: theme.dark,
        colorTheme: theme.colorTheme, suggestsFromEdits: isOn, takesKeyFocus: true
      )
    }
  }
}

@Test(.enabled(if: smallScreensCaptureDirectory != nil)) @MainActor
func smallScreensRenderTheVocabularyLearningStates() async throws {
  let themes: [(name: String, colorTheme: FleckColorTheme, dark: Bool)] = [
    ("monochrome-dark", .monochrome, true), ("monochrome-light", .monochrome, false),
    ("capy-dark", .capy, true), ("capy-light", .capy, false),
  ]
  let dismissed = [(heard: "cash", meant: "cache"), (heard: "sink", meant: "sync")]
  func render(
    _ prefix: String, colorTheme: FleckColorTheme, dark: Bool,
    dynamicTypeSize: DynamicTypeSize = .large, height: CGFloat = 554
  ) async throws {
    try await renderVocabularyBoard(
      .suggestions, name: "\(prefix)-dismissed-suggestions", dark: dark, colorTheme: colorTheme,
      dynamicTypeSize: dynamicTypeSize, takesKeyFocus: true, dismissedPairs: dismissed,
      height: height
    )
    try await renderVocabularyBoard(
      .editing, name: "\(prefix)-editor-learned-spellings", dark: dark, colorTheme: colorTheme,
      dynamicTypeSize: dynamicTypeSize, learnedSpellings: ["Pria", "Prea"], height: height
    )
    try await renderVocabularyBoard(
      .editing, name: "\(prefix)-editor-ordinary-word", dark: dark, colorTheme: colorTheme,
      dynamicTypeSize: dynamicTypeSize, editedWord: "Supabase", height: height
    )
  }
  for theme in themes {
    try await render("learning/\(theme.name)", colorTheme: theme.colorTheme, dark: theme.dark)
  }
  try await render(
    "learning/capy-dark-largest-text", colorTheme: .capy, dark: true,
    dynamicTypeSize: .accessibility5, height: 1100
  )
}

private struct ThemeFamily {
  static let all = FleckColorTheme.allCases.map {
    ThemeFamily(name: $0.rawValue, colorTheme: $0, notesTheme: nil)
  } + FleckNotesSolidTheme.allCases.map {
    ThemeFamily(name: $0.rawValue, colorTheme: .monochrome, notesTheme: $0)
  }

  let name: String
  let colorTheme: FleckColorTheme
  let notesTheme: FleckNotesSolidTheme?

  func file(dark: Bool, screen: String) -> String {
    "themes/\(name)-\(dark ? "dark" : "light")-\(screen)"
  }
}

@Test(.enabled(if: smallScreensCaptureDirectory != nil)) @MainActor
func smallScreensRenderTheNotesPanelInEveryTheme() async throws {
  let fixtures = try PanelFixtures()
  let screens = [
    ("search-results", fixtures.searchResults), ("backlinks", fixtures.backlinks),
    ("activity-change", fixtures.activityChange), ("trash", fixtures.trash),
  ]
  for family in ThemeFamily.all {
    for dark in [true, false] {
      for (screen, board) in screens {
        try await renderPanelBoard(
          board, name: family.file(dark: dark, screen: screen), dark: dark,
          colorTheme: family.colorTheme, notesTheme: family.notesTheme
        )
      }
    }
  }
  for dark in [true, false] {
    try await renderPanelBoard(
      fixtures.searchResults, name: ThemeFamily.all[0].file(dark: dark, screen: "search-glass"),
      dark: dark, colorTheme: .monochrome, chrome: .glass
    )
  }
}

@Test(.enabled(if: smallScreensCaptureDirectory != nil)) @MainActor
func smallScreensRenderVocabularyInEveryTheme() async throws {
  let screens: [(String, VocabularyBoard)] = [
    ("vocabulary-list", .list), ("vocabulary-editing", .editing),
    ("vocabulary-suggestions", .suggestions),
  ]
  for family in ThemeFamily.all {
    for dark in [true, false] {
      for (screen, board) in screens {
        try await renderVocabularyBoard(
          board, name: family.file(dark: dark, screen: screen), dark: dark,
          colorTheme: family.colorTheme, notesTheme: family.notesTheme
        )
      }
    }
  }
}
