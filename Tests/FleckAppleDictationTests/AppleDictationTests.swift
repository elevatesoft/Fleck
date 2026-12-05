import AppKit
import FleckCore
import SwiftUI
import Testing
@testable import FleckApp

@MainActor
@Suite(.serialized)
struct AppleDictationTests {
  @Test
  func menuAndPinnedToolbarRouteSyntheticSpeechToTheFocusedBody() async throws {
    let home = try #require(ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"])
    let support = try #require(FileManager.default.urls(
      for: .applicationSupportDirectory, in: .userDomainMask
    ).first?.resolvingSymlinksInPath())
    try #require(support.path == home + "/Library/Application Support")
    let root = support.appendingPathComponent("Apple-toolbar-" + UUID().uuidString)
    let store = LocalStore(rootURL: root)
    let note = Note(title: "Synthetic note", body: "Start here")
    let neighbor = Note(title: "Other note", body: "Leave untouched")
    var preferences = AppPreferences()
    preferences.showFormattingBar = true
    preferences.theme = .dark
    preferences.chromeAppearance = .solid
    try await store.save(
      workspace: Workspace(notes: [note, neighbor], selectedNoteID: note.id, folders: []),
      preferences: preferences
    )
    let state = AppState(store: store, agentProfileStore: AgentProfileStore(
      profilesURL: root.appendingPathComponent("profiles.json"), secretStore: MemorySecrets()
    ))
    await state.waitUntilInitialLoad()

    for pinned in [false, true] {
      let commands = EditorCommands()
      let speech = SyntheticSpeech()
      let window = NSWindow(
        contentRect: NSRect(x: -10_000, y: -10_000, width: 780, height: 450),
        styleMask: [.titled], backing: .buffered, defer: false
      )
      let runtime = AppleToolbarDictation(engine: speech, activeEditor: { [weak window] editor in
        guard let window, let view = editor.textView, view.window === window,
          window.firstResponder === view
        else { return false }
        return view.isEditable && view.isSelectable && !editor.areBodyCommandsBlocked
          && !editor.isBodyCommandContextBlocked && !editor.isTitleEditing
      })
      let host = NSHostingView(rootView:
        NotesPanel(dictationRuntime: runtime, isPinned: pinned, sizing: .container, editorCommands: commands)
          .environmentObject(state)
          .fleckTheme(state)
      )
      window.isReleasedWhenClosed = false
      window.contentView = host
      defer {
        window.contentView = nil
        window.close()
      }
      let enhanced = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
      let previousAX = NSApp.accessibilityAttributeValue(enhanced)
      NSApp.accessibilitySetValue(true, forAttribute: enhanced)
      defer { NSApp.accessibilitySetValue(previousAX, forAttribute: enhanced) }

      window.orderBack(nil)
      try await settle {
        host.layoutSubtreeIfNeeded()
        return commands.textView?.window === window
      }
      let editor = try #require(commands.textView)
      try #require(window.makeFirstResponder(editor))
      let original = editor.string
      editor.setSelectedRange(NSRange(location: (original as NSString).length, length: 0))
      try capture(host, to: support.appendingPathComponent(pinned ? "pinned-toolbar.png" : "menu-toolbar.png"))
      try pressToolbar(in: host)
      try await settle { runtime.phase == .listening }
      try pressToolbar(in: host)
      try await settle { runtime.phase == .idle }
      #expect(speech.starts == 1)
      #expect(speech.finishes == 1)
      #expect(editor.string == original + "synthetic")
      #expect(state.workspace.notes.first { $0.id == neighbor.id }?.body == "Leave untouched")
    }
  }

  @Test
  func insertsAtSelectionOnlyInTheOwningEditor() async {
    let menu = NSTextView()
    menu.string = "menu original"
    menu.setSelectedRange(NSRange(location: 5, length: 8))
    let pinned = NSTextView()
    pinned.string = "pinned original"
    pinned.setSelectedRange(NSRange(location: 7, length: 8))
    let menuCommands = EditorCommands()
    let pinnedCommands = EditorCommands()
    menuCommands.textView = menu
    pinnedCommands.textView = pinned
    let speech = SyntheticSpeech()
    let focus = SyntheticEditorContext()
    focus.editor = menuCommands
    let dictation = AppleToolbarDictation(engine: speech, activeEditor: { $0 === focus.editor })

    #expect(await dictation.toggle(in: menuCommands) == nil)
    #expect(dictation.phase == .listening)
    #expect(await dictation.toggle(in: pinnedCommands) == nil)
    #expect(menu.string == "menu original")
    #expect(pinned.string == "pinned original")
    #expect(await dictation.toggle(in: menuCommands) == nil)
    #expect(menu.string == "menu synthetic")
    #expect(pinned.string == "pinned original")

    focus.editor = pinnedCommands
    #expect(await dictation.toggle(in: pinnedCommands) == nil)
    #expect(await dictation.toggle(in: pinnedCommands) == nil)
    #expect(menu.string == "menu synthetic")
    #expect(pinned.string == "pinned synthetic")
    #expect(speech.starts == 2)
    #expect(speech.finishes == 2)
  }

  @Test
  func refusingUnfocusedOrUnavailableSpeechNeverChangesText() async {
    let editor = NSTextView()
    editor.string = "original"
    editor.setSelectedRange(NSRange(location: 0, length: 8))
    let commands = EditorCommands()
    commands.textView = editor
    let speech = SyntheticSpeech()
    speech.startError = .unavailable
    let focus = SyntheticEditorContext()
    let dictation = AppleToolbarDictation(engine: speech, activeEditor: { $0 === focus.editor })

    let noFocus = await dictation.toggle(in: commands)
    #expect(noFocus?.contains("cursor") == true)
    #expect(speech.starts == 0)
    focus.editor = commands
    let unavailable = await dictation.toggle(in: commands)
    #expect(unavailable?.contains("on-device speech recognition is unavailable") == true)
    #expect(speech.starts == 1)
    #expect(speech.finishes == 0)
    #expect(editor.string == "original")
    #expect(editor.selectedRange() == NSRange(location: 0, length: 8))
    #expect(!commands.isFocusedDictationActive)
    #expect(dictation.phase == .idle)
  }

  @Test
  func changingNoteDuringCaptureDiscardsTheTranscript() async {
    let editor = NSTextView()
    editor.string = "original"
    let commands = EditorCommands()
    commands.textView = editor
    let speech = SyntheticSpeech()
    let dictation = AppleToolbarDictation(engine: speech, activeEditor: { _ in true })
    let note = SyntheticEditorContext()
    note.selected = true

    #expect(await dictation.toggle(in: commands, isCurrentNote: { note.selected }) == nil)
    note.selected = false
    #expect(await dictation.toggle(in: commands) == nil)
    #expect(dictation.phase == .idle)
    #expect(editor.string == "original")
    #expect(!commands.isFocusedDictationActive)
  }

  @Test
  func dictationReportsOutcomesOnlyForAttemptsUnderTheCurrentConsent() async throws {
    let suite = "FleckAppleDictationAnalytics-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let (reports, sink) = AsyncStream.makeStream(of: [UsageAnalytics.Event].self)
    let analytics = UsageAnalytics(defaults: defaults, upload: { _, events in sink.yield(events) })
    defer { analytics.setEnabled(false) }
    let editor = NSTextView()
    let commands = EditorCommands()
    commands.textView = editor
    let speech = SyntheticSpeech()
    let dictation = AppleToolbarDictation(engine: speech, usageAnalytics: analytics, activeEditor: { _ in true })

    #expect(await dictation.toggle(in: commands) == nil)
    #expect(await dictation.toggle(in: commands) == nil)
    #expect(analytics.flush() == nil)

    #expect(await dictation.toggle(in: commands) == nil)
    analytics.setEnabled(true)
    #expect(await dictation.toggle(in: commands) == nil)
    #expect(analytics.flush() == nil)

    #expect(await dictation.toggle(in: commands) == nil)
    analytics.setEnabled(false)
    analytics.setEnabled(true)
    #expect(await dictation.toggle(in: commands) == nil)
    #expect(analytics.flush() == nil)

    #expect(await dictation.toggle(in: commands) == nil)
    #expect(await dictation.toggle(in: commands) == nil)
    speech.finalText = nil
    #expect(await dictation.toggle(in: commands) == nil)
    #expect(await dictation.toggle(in: commands) != nil)
    let upload = try #require(analytics.flush())
    await upload.value
    sink.finish()
    var iterator = reports.makeAsyncIterator()
    let events = try #require(await iterator.next())
    #expect(events.count == 3)
    #expect(events.contains(.feature(.dictationCompleted, count: 1)))
    #expect(events.contains(.feature(.dictationNoSpeech, count: 1)))
    #expect(events.contains { event in
      if case .performance(.dictationFinalization, let buckets) = event { return buckets.count == 1 }
      return false
    })
    #expect(await iterator.next() == nil)
  }

  @Test
  func settingsNavigationAndSearchShareTheSameAllowlist() {
    let visible: [SettingsSection] = [.editing, .appearance, .shortcuts, .dictation, .agents, .about]
    #expect(SettingsSection.allCases == visible)
    #expect(SettingsSidebarGroup.allCases == [.workspace, .voice, .intelligence])
    #expect(SettingsSidebarGroup.voice.sections == [.dictation])
    #expect(Set(SettingsSearchIndex.catalog.map(\.destination)) == Set(visible))
    let dictationTargets: [SettingsSearchTarget] = [
      .section(.dictation), .dictationMicrophone, .dictationRecognitionLanguage,
      .dictationMicrophoneAccess, .dictationSpeechRecognitionAccess
    ]
    let dictationResults = SettingsSearchIndex.catalog.filter { $0.destination == .dictation }
    #expect(dictationResults.map(\.target) == dictationTargets)
    for (query, target) in zip(
      ["dictation", "microphone", "recognition language", "microphone permission", "speech recognition permission"],
      dictationTargets
    ) {
      let result = SettingsSearchIndex.results(for: query).first
      #expect(result?.target == target)
      #expect(result?.anchor == target)
    }
    for query in [
      "vocabulary", "speech model", "status capsule", "modifier key", "shortcut guide", "clear history"
    ] {
      #expect(SettingsSearchIndex.results(for: query).isEmpty)
    }
    let navigation = SettingsNavigationRuntime()
    var opens = 0
    navigation.installOpenSettingsBridge { opens += 1 }
    for destination in [SettingsSection.models, .vocabulary] {
      navigation.requestSettings(destination)
    }
    #expect(navigation.consumePendingSettingsSection() == nil)
    #expect(opens == 0)
    navigation.requestSettings(.dictation)
    #expect(navigation.consumePendingSettingsSection() == .dictation)
    navigation.requestSettings(.about)
    #expect(navigation.consumePendingSettingsSection() == .about)
    #expect(opens == 2)
  }

  @Test(arguments: [false, true])
  func settingsOpensDictationAndRevealsItsMicrophoneRow(largerText: Bool) async throws {
    let home = try #require(ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"])
    let support = try #require(FileManager.default.urls(
      for: .applicationSupportDirectory, in: .userDomainMask
    ).first?.resolvingSymlinksInPath())
    try #require(support.path == home + "/Library/Application Support")
    let root = support.appendingPathComponent("Apple-dictation-settings-" + UUID().uuidString)
    let store = LocalStore(rootURL: root)
    var preferences = AppPreferences()
    preferences.theme = .dark
    preferences.colorTheme = .monochrome
    preferences.chromeAppearance = .solid
    try await store.save(workspace: Workspace(), preferences: preferences)
    let state = AppState(store: store, agentProfileStore: AgentProfileStore(
      profilesURL: root.appendingPathComponent("profiles.json"), secretStore: MemorySecrets()
    ))
    await state.waitUntilInitialLoad()

    let runtime = SettingsNavigationRuntime()
    let host = NSHostingView(rootView: FleckApp.settingsSceneContent(runtime: runtime, appState: state)
      .dynamicTypeSize(largerText ? .accessibility1 : .large))
    let window = NSWindow(
      contentRect: NSRect(x: -10_000, y: -10_000, width: largerText ? 840 : 900, height: largerText ? 600 : 760),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false
    )
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: .darkAqua)
    window.contentView = host
    runtime.requestSettings(.dictation)
    window.orderBack(nil)
    defer {
      window.contentView = nil
      window.close()
    }

    func nativeView(in view: NSView, identifiedBy id: String) -> NSView? {
      if view.accessibilityIdentifier() == id { return view }
      return view.subviews.lazy.compactMap { nativeView(in: $0, identifiedBy: id) }.first
    }

    let microphone = SettingsSearchTarget.dictationMicrophone
    try await settle {
      host.layoutSubtreeIfNeeded()
      return nativeView(in: host, identifiedBy: microphone.accessibilityIdentifier) != nil
    }
    for target: SettingsSearchTarget in [
      .dictationRecognitionLanguage, .dictationMicrophoneAccess, .dictationSpeechRecognitionAccess
    ] {
      #expect(nativeView(in: host, identifiedBy: target.accessibilityIdentifier) != nil)
    }
    try #require(nativeView(in: host, identifiedBy: "settings-paper-navigation-title-Dictation") != nil)
    for identifier in [
      "settings-paper-navigation-title-Models",
      "settings-paper-navigation-title-Vocabulary",
      SettingsSearchTarget.dictationModifier.accessibilityIdentifier,
      SettingsSearchTarget.dictationStatusCapsule.accessibilityIdentifier,
    ] {
      #expect(nativeView(in: host, identifiedBy: identifier) == nil)
    }
    let captureName = largerText ? "apple-dictation-settings-large-text.png" : "apple-dictation-settings.png"
    try capture(host, to: support.appendingPathComponent(captureName))

    runtime.requestSettings(.editing)
    try await settle {
      host.layoutSubtreeIfNeeded()
      return nativeView(in: host, identifiedBy: microphone.accessibilityIdentifier) == nil
    }
    let field = try #require(nativeView(in: host, identifiedBy: "settings-search-field") as? NSSearchField)
    let delegate = try #require(field.delegate as? SettingsSearchField.Coordinator)
    field.stringValue = "microphone"
    delegate.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
    try await settle {
      host.layoutSubtreeIfNeeded()
      return nativeView(in: host, identifiedBy: "settings-search-result-\(microphone.identifier)") != nil
    }
    #expect(delegate.control(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:))))
    try await settle {
      host.layoutSubtreeIfNeeded()
      return nativeView(in: host, identifiedBy: microphone.accessibilityIdentifier) != nil
    }
  }

  private func settle(_ ready: () -> Bool) async throws {
    for _ in 0..<80 {
      if ready() { return }
      try await Task.sleep(for: .milliseconds(25))
    }
    try #require(ready(), "Fixture did not reach its expected native state")
  }

  private func capture(_ view: NSView, to destination: URL) throws {
    let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: bitmap)
    let png = try #require(bitmap.representation(using: .png, properties: [:]))
    try png.write(to: destination, options: .withoutOverwriting)
  }

  private func pressToolbar(in root: NSObject) throws {
    let children = NSSelectorFromString("accessibilityChildren")
    let identifier = NSSelectorFromString("accessibilityIdentifier")
    let action = NSSelectorFromString("accessibilityPerformPress")
    var seen: Set<ObjectIdentifier> = []
    func find(_ item: NSObject) -> NSObject? {
      guard seen.insert(ObjectIdentifier(item)).inserted else { return nil }
      if item.responds(to: identifier),
        item.perform(identifier)?.takeUnretainedValue() as? String == "notes-apple-dictation"
      { return item }
      guard item.responds(to: children),
        let subitems = item.perform(children)?.takeUnretainedValue() as? [NSObject]
      else { return nil }
      for child in subitems {
        if let match = find(child) { return match }
      }
      return nil
    }
    let button = try #require(find(root))
    try #require(button.responds(to: action))
    _ = button.perform(action)
  }
}

@MainActor
private final class SyntheticEditorContext {
  var editor: EditorCommands?
  var selected = false
}

private final class MemorySecrets: AgentSecretStoring, @unchecked Sendable {
  private let lock = NSLock()
  private var values: [String: [String: Data]] = [:]

  func read(service: String, account: String) throws -> Data? {
    lock.withLock { values[service]?[account] }
  }

  func write(_ data: Data, service: String, account: String) throws {
    lock.withLock { values[service, default: [:]][account] = data }
  }

  func delete(service: String, account: String) throws {
    lock.withLock { values[service]?[account] = nil }
  }
}

@MainActor
private final class SyntheticSpeech: SpeechEngine {
  let kind: DictationSpeechEngine = .standard
  var startError: DictationFailure?
  var finalText: String? = "synthetic"
  private(set) var starts = 0
  private(set) var finishes = 0

  func start(
    provisional: @escaping @MainActor @Sendable (String) -> Void,
    level: @escaping @MainActor @Sendable (Float) -> Void
  ) async throws {
    starts += 1
    if let startError { throw startError }
  }

  func finish() async throws -> String? {
    finishes += 1
    return finalText
  }

  func cancel() async {}
  func releaseResources() async {}
}
