import AppKit
import Combine
import CoreGraphics
import Foundation
import FleckCore
import ObjectiveC.runtime
import os
import SwiftUI
import Testing

@testable import FleckApp

@MainActor
@Test func settingsRendersUsageConsentOnlyWhenConfigured() async throws {
  _ = NSApplication.shared
  let fixture = try await RuntimeFixture(finalText: nil)
  await fixture.appState.waitUntilInitialLoad()
  let suite = "FleckSettingsAnalyticsFixture-\(UUID())"
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let target = SettingsSearchTarget.generalUsageAnalytics.accessibilityIdentifier
  for configured in [false, true] {
    let upload: UsageAnalytics.Upload? = configured ? { @Sendable _, _ in } : nil
    let analytics = UsageAnalytics(defaults: defaults, upload: upload)
    let host = NSHostingView(rootView: SettingsView(runtime: fixture.runtime, usageAnalytics: analytics)
      .environmentObject(fixture.appState)
      .fleckTheme(fixture.appState))
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 840, height: 660),
      styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false
    )
    window.contentView = host
    defer { window.contentView = nil }
    await settleSettingsHost(host)
    #expect((settingsSearchProbe(target, in: host) != nil) == configured)
    #expect(!analytics.isEnabled)
    if configured, let directory = ProcessInfo.processInfo.environment["FLECK_SETTINGS_WINDOW_CAPTURE_DIR"] {
      try settingsCapture(host, named: "fleck-analytics-consent.png", in: directory)
    }
  }
}

@Test func settingsSourceUsesCompactModelsRowsAndRemovesTechnicalMetadata() throws {
  let repository = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let source = try String(
    contentsOf: repository.appendingPathComponent("Sources/FleckApp/SettingsView.swift"),
    encoding: .utf8
  )
  let appearance = try String(
    contentsOf: repository.appendingPathComponent("Sources/FleckApp/SettingsAppearancePane.swift"),
    encoding: .utf8
  )
  let runtimeSource = try String(
    contentsOf: repository.appendingPathComponent("Sources/FleckApp/FleckApp.swift"),
    encoding: .utf8
  )
  let modelsViewSource = try String(
    contentsOf: repository.appendingPathComponent("Sources/FleckApp/ModelsView.swift"),
    encoding: .utf8
  ) + String(
    contentsOf: repository.appendingPathComponent("Sources/FleckApp/ModelDetailPage.swift"),
    encoding: .utf8
  )

  #expect(!source.contains("@ObservedObject private var speechViewModel"))
  #expect(!source.contains("@ObservedObject private var cleanupViewModel"))
  #expect(!source.contains("AdmittedModelSettingsPresentation"))
  #expect(!source.contains("SettingsPreferenceRow(\n          \"Dictation model\""))
  #expect(!source.contains("SettingsPreferenceRow(\n          \"Cleanup model\""))
  #expect(!source.contains(#"Section("Speech Engine")"#))
  #expect(!source.contains(#"Text("Active engine:"#))
  #expect(source.contains("private var dictationReadinessButton: some View"))
  #expect(source.contains(
    "Button(\"Check readiness…\") {\n          isReadinessPopoverPresented.toggle()\n        }\n        .buttonStyle(DictationPaperButtonStyle(minWidth: 126))"
  ))
  #expect(source.contains("private var dictationReadinessPopover: some View"))
  #expect(source.contains(".popover(isPresented: $isReadinessPopoverPresented"))
  #expect(source.contains(".settingsSearchAnchor(.dictationStatus, request: searchRequest)"))
  #expect(source.contains(".accessibilityIdentifier(\"settings-dictation-readiness-button\")"))
  #expect(source.contains(".accessibilityIdentifier(\"settings-dictation-readiness-popover\")"))
  #expect(source.contains("accessibilityValue(isReady ? \"Ready\" : \"Needs attention\")"))
  #expect(source.contains(".accessibilityHint(\"Show dictation readiness and recovery actions.\")"))
  #expect(source.contains("if !dictationModifierPresentation.isReady"))
  #expect(source.contains("ForEach(availabilityIssues, id: \\.title)"))
  #expect(source.contains("ForEach(recoveryActions, id: \\.pane)"))
  #expect(source.contains("runtime.openSystemSettings(action)"))
  #expect(source.contains("case .enableInputMonitoring"))
  #expect(source.contains("Button(\"Enable Input Monitoring\")"))
  #expect(source.contains("case .retry"))
  #expect(source.contains("Button(\"Retry\")"))
  #expect(source.contains("Button(\"Open Models\", action: openModelsFromSettingsNavigation)"))
  #expect(source.contains("private var modelsLink: some View"))
  #expect(source.contains(".buttonStyle(.link)"))
  #expect(source.contains("private var modelsBrowser: some View"))
  #expect(source.contains("ModelsBrowserView("))
  #expect(source.contains("if selectedSection == .models"))
  #expect(source.contains("if result.destination == .models"))
  #expect(source.contains("showSettingsSection(.models)"))
  #expect(!source.contains("ModelLibraryLayout.windowIdentifier"))
  #expect(appearance.contains(".settingsSearchAnchor(.appearanceTheme, request: searchRequest)"))
  #expect(appearance.contains(".settingsSearchAnchor(.appearanceColorTheme, request: searchRequest)"))
  #expect(appearance.contains("SettingsPreferenceRow(\n          \"Width\""))
  #expect(source.contains("ScrollView"))
  #expect(runtimeSource.contains(".defaultSize(width: 840, height: 600)"))
  #expect(runtimeSource.contains(".windowResizability(.contentMinSize)"))
  #expect(source.contains(".accessibilityElement(children: .contain)"))
  #expect(modelsViewSource.contains(".accessibilityLabel(\"Installation state\")"))
  #expect(modelsViewSource.contains(".accessibilityValue(statusText)"))
  #expect(modelsViewSource.contains("sectionHeading(\"Details\")"))
  #expect(modelsViewSource.contains("ModelLibraryExternalEvidenceCatalog.evidence(for: entry.descriptor)"))
  #expect(!modelsViewSource.contains("≈110× RTF"))
  #expect(!modelsViewSource.contains("2.01% WER"))
  #expect(!modelsViewSource.contains("≈212 decode tok/s"))
  #expect(modelsViewSource.contains("Cleanup accuracy"))
  #expect(!modelsViewSource.contains("Text(\"Benchmarks\")"))
  #expect(!modelsViewSource.contains("ratingSlots"))
  #expect(modelsViewSource.contains("await speechViewModel.refresh()"))
  #expect(modelsViewSource.contains("await cleanupViewModel.refresh()"))
  #expect(modelsViewSource.contains("entry.viewModel.perform(action)"))
  #expect(modelsViewSource.contains("ProgressView(value: progress)"))
  #expect(modelsViewSource.contains(#".accessibilityLabel("\(title) installation progress")"#))
  #expect(modelsViewSource.contains(".focused($focusedModelID, equals: item.id)"))
  #expect(modelsViewSource.contains(#".accessibilityIdentifier("models-action-\(entry.id)")"#))
  #expect(modelsViewSource.contains("Button(role: action == .remove ? .destructive : nil)"))
  #expect(!runtimeSource.contains("Window(\"Models\", id:"))
  #expect(runtimeSource.contains("Self.settingsSceneContent(runtime: settingsRuntime, appState: appState,"))
  #expect(runtimeSource.range(of:
    #"private var settingsRuntime: SettingsNavigationRuntime \{\s*#if FLECK_APPLE_DICTATION_ONLY\s*settingsNavigation\s*#else\s*dictationRuntime\s*#endif\s*\}"#,
    options: .regularExpression
  ) != nil)
  #expect(runtimeSource.contains("SettingsView(runtime: runtime, updateController: updateController)"))
  #expect(runtimeSource.contains(".windowResizability(.contentMinSize)"))
  #expect(!source.contains("cleanupModelLabel"))
  #expect(!source.contains("runtime.availability.foundationModelAvailability"))
  #expect(!source.contains(#"LabeledContent("Cleanup", value:"#))
  #expect(!source.contains("private func perform(_ action: AdmittedModelSettingsAction)"))
  #expect(!source.contains("Button(label) { perform(action) }"))
  #expect(!source.contains("License"))
  #expect(!source.contains("Checksums"))
  #expect(!source.contains("Supported architectures"))
  #expect(!source.contains("Supported languages"))
  #expect(!source.contains("Download size"))
  #expect(!source.contains("Installed size"))
  #expect(!source.contains("Admitted model installation progress"))
  #expect(!source.contains("Picker(\"Engine\""))
  #expect(!source.contains("ModelConsentView"))
  #expect(!source.contains("DictationModelConsentPresentation"))
  #expect(!source.contains("Download Enhanced Model"))
  #expect(!source.contains("Loading"))
  #expect(!source.contains("modelError"))
  #expect(!source.contains("clearModelError"))
  #expect(!runtimeSource.contains("modelError"))
  #expect(!runtimeSource.contains("clearModelError"))
#if CLEAN_DICTATION_ENHANCED_CANDIDATE
  #expect(runtimeSource.contains(
    "let destinationRouter: any DestinationRouting = TopicAwareDictationRouter(adjudicator: nil)"
  ))
  #expect(runtimeSource.contains("offersInboxReview: false"))
  #expect(runtimeSource.contains(
    "localRoutingModelReady: localRoutingModelReady(cleanupPresentation)"
  ))
#endif
}

@Test func admittedModelSourcesUseNeutralUserFacingCopy() throws {
  let repository = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()

  let sourcePaths = [
    "Sources/FleckApp/AdmittedModelSettingsPresentation.swift",
    "Sources/FleckApp/ModelsView.swift",
    "Sources/FleckApp/ParakeetTDTTestActivation.swift",
  ]
  let sources = try sourcePaths.map { path in
    (
      path,
      try String(contentsOf: repository.appendingPathComponent(path), encoding: .utf8)
    )
  }
  var offendingQuotedCopy: [String] = []
  for (path, source) in sources {
    offendingQuotedCopy.append(contentsOf: source.split(whereSeparator: \.isNewline).filter { line in
      let lowercasedLine = line.lowercased()
      return lowercasedLine.contains("\"") && (
        lowercasedLine.contains("admitted model") ||
        lowercasedLine.contains("admitted local model")
      )
    }.map { "\(path): \($0)" })
  }

  #expect(offendingQuotedCopy.isEmpty)
  #expect(sources[0].1.contains(
    "Enhanced local dictation failed:"
  ))
  let models = sources[1].1
  #expect(models.contains("ModelStatusView(status: status, title: item.title)"))
  #expect(models.contains("progress: presentation.progress"))
  let detail = try String(
    contentsOf: repository.appendingPathComponent("Sources/FleckApp/ModelDetailPage.swift"),
    encoding: .utf8
  )
  #expect(detail.contains("ModelStatusView(status: status, title: content.title)"))
  #expect(detail.contains(#".accessibilityLabel("\(title) installation progress")"#))
  #expect(sources[2].1.contains(
    "Repair the experimental enhanced local model candidate in Dictation Settings"
  ))
}

#if CLEAN_DICTATION_ENHANCED_CANDIDATE
@Test
func candidateStartupUsesActivatedConfigurationAndRefreshesItsInstaller() throws {
  let repository = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let runtimeSource = try String(
    contentsOf: repository.appendingPathComponent("Sources/FleckApp/FleckApp.swift"),
    encoding: .utf8
  )

  #expect(runtimeSource.contains("ParakeetTDTTestActivation"))
  #expect(!runtimeSource.contains(
    "let signedConfiguration: AdmittedModelSignedConfiguration? = nil"
  ))
  #expect(runtimeSource.contains("await admittedModelSettingsViewModel.refresh()"))
}
#endif

@Test func DictationSettingsExposesNativeSidebarGroupsAndMetadata() {
  #expect(SettingsSection.fleckCases == [.editing, .appearance, .shortcuts])
  #expect(SettingsSection.voiceAndWritingCases == [.dictation, .models, .vocabulary])
  #expect(SettingsSection.connectionCases == [.agents])
  #expect(SettingsSection.informationCases == [.about])
  #expect(SettingsSection.editing.title == "General")
  #expect(SettingsSection.editing.description ==
    "Choose how Fleck edits and organizes your notes.")
  #expect(!SettingsSection.editing.systemImage.isEmpty)
}

@Test @MainActor
func DictationSettingsSidebarFitsMinimumWindowAtAccessibilitySizes() async throws {
  let previousAccessibility = enableSettingsAccessibility()
  defer { restoreSettingsAccessibility(previousAccessibility) }
  let fixture = try await RuntimeFixture(finalText: nil, capsuleEnabled: false)
  let size = NSSize(width: 760, height: 520)
  for typeSize in [DynamicTypeSize.large, .accessibility3, .accessibility5] {
    let host = NSHostingView(rootView: SettingsView(runtime: fixture.runtime)
      .environmentObject(fixture.appState)
      .environment(\.dynamicTypeSize, typeSize))
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
      styleMask: [.titled, .resizable, .closable, .miniaturizable], backing: .buffered, defer: false)
    window.contentView = host
    window.makeKeyAndOrderFront(nil)
    defer {
      window.contentView = nil
      window.orderOut(nil)
    }
    try #require(await activateSettingsTestApplication(NSApp, keyWindow: window))
    await settleSettingsHost(host)
    let (titlebar, _) = try settingsTitlebarAndNativeButtons(in: host, window: window)
    let surface = try #require(settingsSidebarSurface(of: host))
    let frame = surface.convert(surface.bounds, to: nil)
    let isRail = abs(frame.width - 56) <= 1
    let compactRow = SettingsSectionSidebar.rowHeight(font: .system, size: typeSize, compact: true)
    let compactHeading = SettingsSectionSidebar.headingHeight(font: .system, size: typeSize, compact: true)
    let searchHeight = max(32, FleckUIFont.system.lineHeight("Search settings", size: 13) + 10)
    #expect(isRail == (frame.height < searchHeight + 66 + compactRow * 8 + compactHeading * 3))
    #expect(abs(frame.maxY - titlebar.minY) <= 1)
    #expect(host.convert(host.bounds, to: nil).insetBy(dx: -1, dy: -1).contains(frame))

    if isRail {
      try #require(await waitForSettingsAppKitState {
        !settingsAccessibilityElements(in: host, identifier: "settings-rail-vocabulary").isEmpty
      })
      let vocabulary = try #require(
        settingsAccessibilityElements(in: host, identifier: "settings-rail-vocabulary").first
      )
      let button = try #require(settingsAccessibilityFrame(vocabulary))
      #expect(window.convertToScreen(frame).contains(button))
      try #require(performSettingsAccessibilityPress(vocabulary))
    } else {
      #expect(abs(frame.width - 210) <= 1)
      let outline = try #require(settingsSidebarTableView(of: host) as? NSOutlineView)
      let row = try #require(settingsSidebarRow(.vocabulary, in: outline))
      let rowFrame = outline.convert(outline.rect(ofRow: row), to: nil)
      #expect(frame.insetBy(dx: -1, dy: -1).contains(rowFrame))
      outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
      NotificationCenter.default.post(name: NSTableView.selectionDidChangeNotification, object: outline)
    }
    try #require(await waitForSettingsAppKitState {
      settingsView(withAccessibilityIdentifier: "settings-page-vocabulary", in: host) != nil
    })
  }
}

@Test @MainActor
func SettingsPaperSidebarPaletteAndSearchTextGrowAtAccessibilitySizes() async throws {
  let theme = FleckThemeSnapshot.resolve(
    colorTheme: .monochrome, mode: .dark, systemAppearance: .dark,
    reduceTransparency: false, increasedContrast: false)
  let results = SettingsSearchIndex.results(for: "glass")
  let result = try #require(results.first)
  func content(_ size: DynamicTypeSize) -> some View {
    HStack(alignment: .top, spacing: 12) {
      SettingsSectionSidebar(selection: .constant(.editing)).frame(width: 210)
      SettingsSearchResultsView(
        results: results, highlightedTarget: result.target,
        accentPresentation: SettingsAccentPresentation(theme: theme),
        onHighlight: { _ in }, onActivate: { _ in }, onCancel: {}
      )
      .frame(width: 255)
      ScrollView {
        SettingsPaperPaletteGrid(selection: .constant(.standard(.monochrome)), theme: theme)
      }
      .frame(width: 390, height: 700)
    }
    .padding(12)
    .environment(\.fleckThemeSnapshot, theme)
    .environment(\.fleckChromeAppearance, .solid)
    .environment(\.dynamicTypeSize, size)
    .environment(\.colorScheme, .dark)
  }
  let host = NSHostingView(rootView: content(.large))
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 900, height: 760), styleMask: [.titled, .closable],
    backing: .buffered, defer: false
  )
  defer {
    window.orderOut(nil)
    window.contentView = nil
  }
  window.contentView = host
  window.orderFrontRegardless()
  func textHeights() throws -> [CGFloat] {
    try [
      "settings-paper-navigation-title-Editing",
      "settings-paper-search-title-\(result.target.identifier)",
      "settings-paper-palette-title-monochrome",
    ].map {
      let text = try #require(settingsView(withAccessibilityIdentifier: $0, in: host), "Missing \($0)")
      return text.bounds.height
    }
  }
  await settleSettingsHost(host)
  let regular = try textHeights()
  host.rootView = content(.accessibility2)
  await settleSettingsHost(host)
  let accessibility = try textHeights()
  for (standard, enlarged) in zip(regular, accessibility) {
    #expect(standard > 0 && enlarged > standard)
  }
}

@Test @MainActor
func SettingsPaperIconRailKeepsSelectionAndNativeSearchFocus() async throws {
  let previousAccessibility = enableSettingsAccessibility()
  defer { restoreSettingsAccessibility(previousAccessibility) }
  let fixture = try await RuntimeFixture(finalText: nil, capsuleEnabled: false)
  fixture.appState.updatePreferences {
    $0.colorTheme = .monochrome
    $0.theme = .dark
    $0.chromeAppearance = .solid
  }
  let host = NSHostingView(
    rootView: SettingsView(runtime: fixture.runtime)
      .environmentObject(fixture.appState)
      .fleckTheme(fixture.appState)
  )
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 900, height: 760),
    styleMask: [.titled, .fullSizeContentView, .resizable, .closable, .miniaturizable],
    backing: .buffered,
    defer: false
  )
  defer {
    window.orderOut(nil)
    window.contentView = nil
  }
  window.contentView = host
  NSApp.activate(ignoringOtherApps: true)
  window.makeKeyAndOrderFront(nil)
  await settleSettingsHost(host)
  try #require(
    await waitForSettingsAppKitState { NSApp.keyWindow === window && window.isKeyWindow }
  )
  func button(_ id: String) throws -> NSObject {
    try #require(settingsAccessibilityElements(in: host, identifier: id).first)
  }
  func press(_ id: String) async throws {
    #expect(performSettingsAccessibilityPress(try button(id)), "Could not press \(id)")
    await settleSettingsHost(host)
  }
  func probe(_ id: String) -> NSView? {
    settingsView(withAccessibilityIdentifier: id, in: host)
  }
  func capture(_ state: String) throws {
    guard let directory = ProcessInfo.processInfo.environment["FLECK_SETTINGS_WINDOW_CAPTURE_DIR"] else {
      return
    }
    try settingsCapture(host.superview ?? host, named: "paper-native-rail-\(state).png", in: directory)
  }
  func query(_ text: String, through field: NSSearchField) async throws {
    let editor = try #require(field.currentEditor() as? NSTextView)
    editor.selectAll(nil)
    editor.insertText(text, replacementRange: editor.selectedRange())
    await settleSettingsHost(host)
  }
  let toolbarFrame = try #require(settingsAccessibilityFrame(try button("settings-sidebar-toggle")))
  let close = try #require(window.standardWindowButton(.closeButton))
  let minimize = try #require(window.standardWindowButton(.miniaturizeButton))
  let closeFrame = close.convert(close.bounds, to: nil)
  #expect(!close.isHidden && !minimize.isHidden && close.isEnabled && minimize.isEnabled)

  try await press("settings-sidebar-toggle")
  #expect(await waitForSettingsAppKitState { probe("settings-sidebar-surface")?.bounds.width == 56 })
  #expect(probe("settings-page-editing") != nil)
  #expect(settingsAccessibilityFrame(try button("settings-sidebar-toggle")) == toolbarFrame)
  let titleBar = try #require(probe("settings-paper-titlebar"))
  #expect(titleBar.convert(titleBar.bounds, to: nil).contains(closeFrame))
  #expect(close.convert(close.bounds, to: nil) == closeFrame)
  try capture("collapsed")
  let searchButton = try button("settings-rail-search")
  #expect(settingsAccessibilityAttribute(searchButton, "accessibilityLabel") as? String == "Search settings")
  for section in SettingsSection.allCases {
    let destination = try button("settings-rail-\(section.title.lowercased())")
    #expect(settingsAccessibilityAttribute(destination, "accessibilityLabel") as? String == section.title)
    #expect(settingsAccessibilityFrame(destination)?.size == NSSize(width: 34, height: 34))
  }
  if ProcessInfo.processInfo.environment["FLECK_SETTINGS_WINDOW_CAPTURE_DIR"] != nil {
    let appearance = try #require(settingsAccessibilityFrame(try button("settings-rail-appearance")))
    let position = try #require(CGEvent(source: nil)).location
    defer { _ = CGWarpMouseCursorPosition(position) }
    let display = try #require(window.screen)
    let displayID = try #require(
      display.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
    )
    let windowBounds = window.convertToScreen(host.convert(host.bounds, to: nil))
    let hoverPoint = appearance.center
    let leavePoint = windowBounds.center
    for point in [hoverPoint, leavePoint] {
      try #require(windowBounds.contains(point) && display.frame.contains(point))
      let screenBounds = CGDisplayBounds(displayID.uint32Value)
      try #require(CGDisplayMoveCursorToPoint(displayID.uint32Value, CGPoint(
        x: (point.x - display.frame.minX) * screenBounds.width / display.frame.width,
        y: (display.frame.maxY - point.y) * screenBounds.height / display.frame.height
      )) == .success)
      window.acceptsMouseMovedEvents = true
      let event = try #require(NSEvent.mouseEvent(
        with: .mouseMoved, location: window.convertPoint(fromScreen: point), modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, eventNumber: 0, clickCount: 0, pressure: 0
      ))
      NSApp.postEvent(event, atStart: false)
      await settleSettingsHost(host)
      try #require(await waitForSettingsAppKitState {
        (probe("settings-rail-tooltip") != nil) == (point == hoverPoint)
      })
      #expect(probe("settings-page-editing") != nil)
      if point == hoverPoint { try capture("hover") }
    }
  }

  try await press("settings-rail-search")
  let panel = try #require(probe("settings-rail-search-panel"))
  let field = try #require(probe("settings-search-field") as? NSSearchField)
  #expect(panel.bounds.width == 284 && field.bounds.size == NSSize(width: 260, height: 32))
  #expect(field.isBezeled)
  let railEditor = try #require(field.currentEditor() as? NSTextView)
  #expect(railEditor.convert(railEditor.bounds, to: field).minX >= 23)
  #expect(field.currentEditor() != nil && window.firstResponder === field.currentEditor())
  #expect(probe("settings-page-editing") != nil)
  try capture("search-focused")
  let unmatchedQuery = "no-such-setting-9f2e4d"
  try #require(SettingsSearchIndex.results(for: unmatchedQuery).isEmpty)
  try await query(unmatchedQuery, through: field)
  #expect(probe("settings-search-empty") != nil)
  #expect(window.firstResponder === field.currentEditor())
  try capture("no-matches")
  let background = host.convert(NSPoint(x: host.bounds.maxX - 16, y: host.bounds.midY), to: nil)
  try postSettingsClick(at: background, in: window)
  try #require(await waitForSettingsAppKitState { field.currentEditor() == nil })
  #expect(probe("settings-rail-search-panel") != nil)
  #expect(field.stringValue == unmatchedQuery && window.isKeyWindow)
  try capture("outside-background")
  try postSettingsClick(at: field.convert(field.bounds, to: nil).center, in: window)
  try #require(await waitForSettingsAppKitState { field.currentEditor() != nil })
  #expect(field.stringValue == unmatchedQuery)
  try sendSettingsKey(53, characters: "\u{1B}", ownedWindows: [window])
  await settleSettingsHost(host)
  #expect(probe("settings-rail-search-panel") == nil)
  #expect(probe("settings-rail-focus") != nil)
  try capture("keyboard-focus")
  let modality = SettingsSearchInputModality.shared
  modality.record(isKeyboardInput: false, windowNumber: window.windowNumber)
  try #require(await waitForSettingsAppKitState { probe("settings-rail-focus") == nil })
  modality.record(isKeyboardInput: true, windowNumber: window.windowNumber)
  try #require(await waitForSettingsAppKitState { probe("settings-rail-focus") != nil })

  try sendSettingsKey(49, characters: " ", ownedWindows: [window])
  await settleSettingsHost(host)
  let reopenedField = try #require(probe("settings-search-field") as? NSSearchField)
  try await query("glass", through: reopenedField)
  let results = SettingsSearchIndex.results(for: "glass")
  let first = try #require(results.first)
  let second = try #require(results.dropFirst().first)
  let highlight = try #require(probe("settings-search-highlight-\(first.target.identifier)"))
  #expect(highlight.bounds.size == NSSize(width: 262, height: 44))
  try capture("results")
  try sendSettingsKey(125, characters: "\u{F701}", ownedWindows: [window])
  await settleSettingsHost(host)
  #expect(probe("settings-search-highlight-\(second.target.identifier)") != nil)
  try sendSettingsKey(126, characters: "\u{F700}", ownedWindows: [window])
  await settleSettingsHost(host)
  #expect(probe("settings-search-highlight-\(first.target.identifier)") != nil)
  try sendSettingsKey(36, characters: "\r", ownedWindows: [window])
  await settleSettingsHost(host)
  #expect(probe("settings-rail-search-panel") == nil)
  #expect(probe("settings-sidebar-surface")?.bounds.width == 56)
  #expect(probe("settings-page-appearance") != nil)

  window.setContentSize(NSSize(width: 760, height: 520))
  await settleSettingsHost(host)
  #expect(host.bounds.size == NSSize(width: 760, height: 520))
  let aboutButton = try button("settings-rail-about")
  let aboutFrame = try #require(settingsAccessibilityFrame(aboutButton))
  #expect(window.frame.contains(aboutFrame))
  try await press("settings-rail-about")
  #expect(probe("settings-page-about") != nil)
  try await press("settings-rail-appearance")

  window.setContentSize(NSSize(width: 900, height: 760))
  await settleSettingsHost(host)
  try await press("settings-sidebar-toggle")
  #expect(await waitForSettingsAppKitState { probe("settings-sidebar-surface")?.bounds.width == 210 })
  #expect(probe("settings-page-appearance") != nil)
  #expect(settingsAccessibilityFrame(try button("settings-sidebar-toggle")) == toolbarFrame)
  #expect(close.convert(close.bounds, to: nil) == closeFrame)
}

@Test @MainActor
func DictationSettingsHostedSidebarSelectionUsesPaletteInKeyWindow() async throws {
  let application = NSApplication.shared
  try await withSettingsTestApplicationActivationState(application) {
    for family in [FleckColorTheme.monochrome, .capy] {
      let theme = FleckThemeSnapshot.resolve(
        colorTheme: family,
        mode: .dark,
        systemAppearance: .dark,
        reduceTransparency: false,
        increasedContrast: false
      )
      let host = NSHostingView(
        rootView: SettingsSidebarThemeTestHost()
          .environment(\.fleckThemeSnapshot, theme)
          .environment(\.colorScheme, .dark)
          .frame(width: 220, height: 520)
          .background(theme.color(.sidebar))
      )
      let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 220, height: 520),
        styleMask: [.titled, .closable],
        backing: .buffered,
        defer: false
      )
      window.appearance = NSAppearance(named: .darkAqua)
      window.contentView = host
      defer {
        window.contentView = nil
        window.orderOut(nil)
      }
      window.makeKeyAndOrderFront(nil)
      try #require(await activateSettingsTestApplication(application, keyWindow: window))
      await settleSettingsHost(host)
      try #require(
        await waitForSettingsAppKitState {
          application.isActive && application.keyWindow === window && window.isKeyWindow
        }
      )

      let outline = try #require(settingsSidebarTableView(of: host) as? NSOutlineView)
      let row = try #require(settingsSidebarRow(.appearance, in: outline))

      #expect(window.isKeyWindow)
      #expect(outline.selectedRow == row)
      #expect(outline.accessibilitySelectedRows()?.count == 1)
      #expect(outline.selectionHighlightStyle == .none)
      let rowView = try #require(outline.rowView(atRow: row, makeIfNecessary: true))
      let image = try #require(rowView.bitmapImageRepForCachingDisplay(in: rowView.bounds))
      rowView.cacheDisplay(in: rowView.bounds, to: image)
      let fill = try #require(
        image.colorAt(
          x: Int(CGFloat(image.pixelsWide) * 0.85),
          y: image.pixelsHigh / 2
        ))
      let expectedFill = theme.nsColor(.selectionFill)
      #expect(abs(fill.redComponent - expectedFill.redComponent) < 0.12)
      #expect(abs(fill.greenComponent - expectedFill.greenComponent) < 0.12)
      #expect(abs(fill.blueComponent - expectedFill.blueComponent) < 0.12)
      #expect(fill.blueComponent < 0.5)
      let expectedInk = theme.nsColor(.selectionText)
      func hasSelectedInk(_ image: NSBitmapImageRep) -> Bool {
        (0..<image.pixelsHigh).contains { y in
          (20..<Int(CGFloat(image.pixelsWide) * 0.65)).contains { x in
            guard let pixel = image.colorAt(x: x, y: y) else { return false }
            return abs(pixel.redComponent - expectedInk.redComponent) < 0.05
              && abs(pixel.greenComponent - expectedInk.greenComponent) < 0.05
              && abs(pixel.blueComponent - expectedInk.blueComponent) < 0.05
          }
        }
      }
      #expect(hasSelectedInk(image))
      if family == .monochrome {
        #expect(abs(fill.redComponent - fill.greenComponent) < 0.04)
      } else {
        #expect(theme.palette[.selectionFill] == "#29324B")
        #expect(fill.blueComponent > fill.greenComponent)
        #expect(FleckColorContrast.contrastRatio(expectedInk, against: fill) >= 4.5)
      }

      if let captureDirectory = ProcessInfo.processInfo.environment[
        "FLECK_SETTINGS_SIDEBAR_CAPTURE_DIR"
      ] {
        let directory = URL(fileURLWithPath: captureDirectory, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let screenshot = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: screenshot)
        let png = try #require(screenshot.representation(using: .png, properties: [:]))
        try png.write(
          to: directory.appendingPathComponent("settings-sidebar-\(family.rawValue).png"))
      }

      let otherWindow = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 180, height: 120),
        styleMask: [.titled],
        backing: .buffered,
        defer: false
      )
      defer { otherWindow.orderOut(nil) }
      otherWindow.makeKeyAndOrderFront(nil)
      await settleSettingsHost(host)
      try #require(
        await waitForSettingsAppKitState {
          application.isActive
            && application.keyWindow === otherWindow
            && otherWindow.isKeyWindow
            && !window.isKeyWindow
        }
      )
      #expect(!window.isKeyWindow)
      #expect(outline.selectedRow == row)
      #expect(outline.accessibilitySelectedRows()?.count == 1)
      let inactiveImage = try #require(rowView.bitmapImageRepForCachingDisplay(in: rowView.bounds))
      rowView.cacheDisplay(in: rowView.bounds, to: inactiveImage)
      let inactiveFill = try #require(
        inactiveImage.colorAt(
          x: Int(CGFloat(inactiveImage.pixelsWide) * 0.85),
          y: inactiveImage.pixelsHigh / 2
        ))
      #expect(abs(inactiveFill.redComponent - fill.redComponent) < 0.04)
      #expect(abs(inactiveFill.greenComponent - fill.greenComponent) < 0.04)
      #expect(abs(inactiveFill.blueComponent - fill.blueComponent) < 0.04)
      #expect(hasSelectedInk(inactiveImage))
    }
  }
}

private struct SettingsSidebarThemeTestHost: View {
  @State private var selection = SettingsSection.appearance

  var body: some View {
    SettingsSectionSidebar(selection: $selection)
  }
}

@Test func DictationSettingsUsesNativeSidebarAccessibilityAndSelectionContracts() throws {
  let repository = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let source = try String(
    contentsOf: repository.appendingPathComponent("Sources/FleckApp/SettingsView.swift"),
    encoding: .utf8
  )

  #expect(source.contains("struct SettingsSectionSidebar: View"))
  #expect(source.contains("List(selection: paperListSelection)"))
  #expect(source.contains(".listStyle(.sidebar)"))
  #expect(source.contains(".tag(section)"))
  #expect(source.contains(".accessibilityLabel(\"Settings sections\")"))
  #expect(source.contains("SettingsSidebarSurface"))
  #expect(source.contains("SettingsPageHeaderProbe"))
  #expect(source.contains("settings-page-header"))
  #expect(source.contains("Toggle(isOn: $isOn)"))
  #expect(!source.contains("Toggle(\"\", isOn: $isOn)"))
  #expect(source.contains(".accessibilityLabel(title)"))
  #expect(source.contains(".accessibilityHint(detail)"))
  #expect(source.contains(".accessibilityIdentifier(title)"))
  #expect(source.contains("case .editing:\n        \"gearshape\""))
  #expect(source.contains("settings-sidebar-disclosure-"))
  #expect(source.contains("if !collapsedGroups.contains(group)"))
  #expect(source.contains("sectionRows(group.sections)"))
  #expect(!source.contains(".padding(.leading, 58)"))
  let disclosureStart = try #require(source.range(of: "private func disclosureRow("))
  let toggleStart = try #require(
    source.range(
      of: "private func toggle(_ group:",
      range: disclosureStart.upperBound..<source.endIndex
    )
  )
  let disclosureSource = source[disclosureStart.lowerBound..<toggleStart.lowerBound]
  #expect(disclosureSource.contains(".onKeyPress(keys: [.space, .return]"))
  #expect(disclosureSource.contains(".accessibilityValue(expanded ? \"Expanded\" : \"Collapsed\")"))
  #expect(disclosureSource.contains(".accessibilityAction { toggle(group) }"))
  #expect(source.contains("Create lists automatically"))
  #expect(source.contains("Start a list by typing “-”, “1.”, or “[]”, then a space."))
  #expect(source.contains("Confirm before moving notes to Trash"))
  #expect(source.contains("Ask before a note is moved to the Trash folder."))
  #expect(source.contains("Launch at login"))
  #expect(source.contains("Start Fleck automatically when you sign in."))
  #expect(!source.contains("NavigationSplitView"))
  #expect(!source.contains("NavigationSplitViewVisibility"))
  #expect(!source.contains("navigationSplitViewColumnWidth"))
  #expect(!source.contains("SettingsSectionSelector"))
  #expect(!source.contains("matchedGeometryEffect"))
  #expect(!source.contains("Picker(\"Settings section\""))
  #expect(source.contains("dictationRows(.capture)"))
  #expect(source.contains(".accessibilityAddTraits(.isHeader)"))
  #expect(source.contains("DisclosureGroup(isExpanded: $isDictationPrivacyExpanded)"))
}

@Test func SettingsSectionHistoryDropsForwardRoutesOnlyOnANewDestination() {
  var history = SettingsSectionHistory()
  #expect(history.current == .editing)
  #expect(history.move(.back) == nil)
  #expect(history.move(.forward) == nil)
  history.visit(.appearance)
  history.visit(.models)
  #expect(history.move(.back) == .appearance)
  history.visit(.appearance)
  #expect(history.move(.forward) == .models)
  #expect(history.move(.back) == .appearance)
  history.visit(.dictation)
  #expect(history.move(.forward) == nil)
  #expect(history.move(.back) == .appearance)
  #expect(history.move(.back) == .editing)
  #expect(history.move(.back) == nil)
}


@Test @MainActor
func SettingsColorThemeCatalogIsTheOnlySelector() async throws {
  let previousAccessibility = enableSettingsAccessibility()
  defer { restoreSettingsAccessibility(previousAccessibility) }
  let fixture = try await RuntimeFixture(finalText: nil, capsuleEnabled: false)
  let state = fixture.appState
  await state.waitUntilInitialLoad()
  state.updatePreferences {
    $0.colorTheme = .capy
    $0.theme = .light
    $0.chromeAppearance = .solid
  }

  let host = NSHostingView(rootView: SettingsColorThemeCatalogFixture(
    state: state, runtime: fixture.runtime
  ))
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 900, height: 760),
    styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false
  )
  window.contentView = host
  window.orderFrontRegardless()
  defer {
    window.orderOut(nil)
    window.contentView = nil
  }
  await settleSettingsHost(host)
  fixture.runtime.requestSettings(.appearance)
  await settleSettingsHost(host)

  func select(_ choice: NotesSolidThemeChoice) async throws {
    let tile = try #require(
      settingsAccessibilityElements(in: host, identifier: "settings-palette-\(choice.identifier)").first
    )
    #expect(settingsAccessibilityRole(tile) == NSAccessibility.Role.button.rawValue)
    try #require(performSettingsAccessibilityPress(tile))
    await settleSettingsHost(host)
    #expect(NotesSolidThemeChoice(preferences: state.preferences) == choice)
  }

  for appearance in [AppTheme.light, .dark] {
    for chrome in [FleckChromeAppearance.solid, .glass] {
      state.updatePreferences {
        $0.theme = appearance
        $0.chromeAppearance = chrome
      }
      await settleSettingsHost(host)
      let themeControls = settingsAccessibilityElements(
        in: host, identifier: "Color theme", attribute: "accessibilityLabel"
      )
      #expect(!themeControls.isEmpty)
      #expect(!themeControls.contains { settingsAccessibilityRole($0) == NSAccessibility.Role.popUpButton.rawValue })
      try await select(.standard(.monochrome))
      try await select(.standard(.capy))
    }
  }
}

private struct SettingsColorThemeCatalogFixture: View {
  @ObservedObject var state: AppState
  let runtime: DictationRuntime

  var body: some View {
    FleckApp.settingsSceneContent(runtime: runtime, appState: state)
  }
}

@Test func AppearanceMenuSizeRowsUseEditableValuesWithoutSteppers() throws {
  let repository = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
  let appearance = try String(
    contentsOf: repository.appendingPathComponent("Sources/FleckApp/SettingsAppearancePane.swift"),
    encoding: .utf8
  )
  #expect(!appearance.contains("Stepper("))
  #expect(!appearance.contains("animatesSelection: false"))
  #expect(appearance.contains("hugsContent: true"))
}

@Test @MainActor
func SettingsAppearanceFontRowKeepsSizeValueBesideTheFontPicker() async throws {
  let previousAccessibility = enableSettingsAccessibility()
  defer { restoreSettingsAccessibility(previousAccessibility) }
  let fixture = try await RuntimeFixture(finalText: nil, capsuleEnabled: false)
  let state = fixture.appState
  await state.waitUntilInitialLoad()
  state.updatePreferences {
    $0.colorTheme = .monochrome
    $0.theme = .dark
    $0.chromeAppearance = .solid
  }
  let host = NSHostingView(rootView: SettingsColorThemeCatalogFixture(
    state: state, runtime: fixture.runtime
  ))
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 900, height: 760),
    styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false
  )
  window.contentView = host
  window.orderFrontRegardless()
  defer {
    window.orderOut(nil)
    window.contentView = nil
  }
  await settleSettingsHost(host)
  fixture.runtime.requestSettings(.appearance)
  await settleSettingsHost(host)

  let modePicker = try #require(settingsSearchProbe("settings-appearance-mode-picker", in: host))
  let scroll = try #require(settingsScrollViewAncestor(of: modePicker))
  let clip = scroll.contentView
  if let document = scroll.documentView {
    let bottom = max(0, document.frame.height - clip.bounds.height)
    clip.scroll(to: NSPoint(x: clip.bounds.minX, y: document.isFlipped ? bottom : 0))
    scroll.reflectScrolledClipView(clip)
  }
  await settleSettingsHost(host)

  let picker = try #require(
    settingsAccessibilityElements(in: host, identifier: "settings-interface-font-picker").first
  )
  let size = try #require(
    settingsAccessibilityElements(
      in: host, identifier: "Interface font size", attribute: "accessibilityLabel"
    ).first
  )
  let pickerFrame = try #require(settingsAccessibilityFrame(picker))
  let sizeFrame = try #require(settingsAccessibilityFrame(size))
  let gap = sizeFrame.minX - pickerFrame.maxX
  #expect(gap >= 8 && gap <= 14, "Interface font size sits \(gap) pt from the font picker")
  #expect(
    sizeFrame.width < 80,
    "Interface font size hugs its value instead of stretching to the row edge (\(sizeFrame.width) pt)"
  )
  #expect(
    settingsAccessibilityElements(
      in: host, identifier: "Width", attribute: "accessibilityLabel"
    ).count == 1
  )
  #expect(
    settingsAccessibilityElements(
      in: host, identifier: "Height", attribute: "accessibilityLabel"
    ).count == 1
  )
}

@MainActor
private final class SettingsNumericValueProbe: ObservableObject {
  @Published var value: Double = 865
}

private struct SettingsNumericValueFixture: View {
  @ObservedObject var probe: SettingsNumericValueProbe

  var body: some View {
    SettingsNumericValue(
      label: "Width",
      value: Binding(get: { probe.value }, set: { probe.value = $0 }),
      range: 380...1000
    )
    .padding(24)
    .frame(width: 240, height: 80)
  }
}

@Test @MainActor
func SettingsNumericValueCommitsAndExitsWhenClickingOutside() async throws {
  let previousAccessibility = enableSettingsAccessibility()
  defer { restoreSettingsAccessibility(previousAccessibility) }
  let application = NSApplication.shared
  let previousActivationPolicy = application.activationPolicy()
  if previousActivationPolicy != .regular {
    #expect(application.setActivationPolicy(.regular))
  }
  defer { _ = application.setActivationPolicy(previousActivationPolicy) }

  let probe = SettingsNumericValueProbe()
  let host = NSHostingView(rootView: SettingsNumericValueFixture(probe: probe))
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 240, height: 80),
    styleMask: [.titled],
    backing: .buffered,
    defer: false
  )
  window.contentView = host
  NSApp.activate(ignoringOtherApps: true)
  window.makeKeyAndOrderFront(nil)
  defer {
    window.contentView = nil
    window.orderOut(nil)
  }
  await settleSettingsHost(host)
  try #require(await waitForSettingsAppKitState { window.isKeyWindow })

  func textField(in view: NSView) -> NSTextField? {
    if let field = view as? NSTextField { return field }
    for subview in view.subviews {
      if let field = textField(in: subview) { return field }
    }
    return nil
  }

  func beginEditing() async throws -> NSTextView {
    let element = try #require(
      settingsAccessibilityElements(
        in: host, identifier: "Width", attribute: "accessibilityLabel"
      ).first
    )
    let frame = try #require(settingsAccessibilityFrame(element))
    let point = window.convertPoint(fromScreen: NSPoint(x: frame.midX, y: frame.midY))
    try postSettingsClick(at: point, in: window)
    try #require(await waitForSettingsAppKitState { textField(in: host) != nil })
    let field = try #require(textField(in: host))
    if field.currentEditor() == nil {
      window.makeFirstResponder(field)
    }
    try #require(await waitForSettingsAppKitState {
      (window.firstResponder as? NSTextView)?.isFieldEditor == true
    })
    return try #require(window.firstResponder as? NSTextView)
  }

  func replaceText(_ text: String, in editor: NSTextView) async {
    editor.selectAll(nil)
    editor.insertText(text, replacementRange: editor.selectedRange())
    await settleSettingsHost(host)
  }

  let outsidePoint = NSPoint(x: 8, y: 8)

  let firstEditor = try await beginEditing()
  let fieldFrame = firstEditor.convert(firstEditor.bounds, to: nil)
  try postSettingsClick(at: NSPoint(x: fieldFrame.midX, y: fieldFrame.midY), in: window)
  await settleSettingsHost(host)
  #expect(window.firstResponder === firstEditor)

  await replaceText("900", in: firstEditor)
  try postSettingsClick(at: outsidePoint, in: window)
  try #require(await waitForSettingsAppKitState {
    probe.value == 900 && window.firstResponder !== firstEditor
  })
  #expect(probe.value == 900)
  #expect(window.firstResponder !== firstEditor)

  let secondEditor = try await beginEditing()
  await replaceText("50", in: secondEditor)
  try postSettingsClick(at: outsidePoint, in: window)
  try #require(await waitForSettingsAppKitState {
    window.firstResponder !== secondEditor
  })
  #expect(probe.value == 900)
}

@Test @MainActor
func SettingsPaperWindowKeepsItsTitlebarAndIndependentSidebarDisclosures() async throws {
  let previousAccessibility = enableSettingsAccessibility()
  defer { restoreSettingsAccessibility(previousAccessibility) }
  let fixture = try await RuntimeFixture(finalText: nil, capsuleEnabled: false)
  fixture.appState.updatePreferences {
    $0.theme = .dark
    $0.colorTheme = .monochrome
    $0.chromeAppearance = .solid
    $0.reduceMotionInFleck = true
  }
  let host = NSHostingView(
    rootView: SettingsView(runtime: fixture.runtime)
      .environmentObject(fixture.appState)
      .fleckTheme(fixture.appState)
  )
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 840, height: 600),
    styleMask: [.titled, .closable, .miniaturizable],
    backing: .buffered,
    defer: false
  )
  let toolbar = NSToolbar(identifier: "settings-paper-window-disclosure-toolbar")
  window.toolbar = toolbar
  window.toolbarStyle = .unifiedCompact
  window.contentView = host
  NSApp.activate(ignoringOtherApps: true)
  window.makeKeyAndOrderFront(nil)
  defer {
    window.orderOut(nil)
    window.contentView = nil
  }
  await settleSettingsHost(host)
  try #require(await waitForSettingsAppKitState { window.isKeyWindow })

  func press(_ identifier: String) async throws {
    let element = try #require(
      settingsAccessibilityElements(in: host, identifier: identifier).first,
      "Missing Settings accessibility control: \(identifier)"
    )
    #expect(performSettingsAccessibilityPress(element), "Could not press \(identifier)")
    await settleSettingsHost(host)
  }

  func probe(_ identifier: String) -> NSView? {
    settingsView(withAccessibilityIdentifier: identifier, in: host)
  }

  func clickDisclosure(_ group: SettingsSidebarGroup) async throws {
    let outline = try #require(settingsSidebarTableView(of: host) as? NSOutlineView)
    let rowsBefore = outline.numberOfRows
    let view = try #require(probe("settings-sidebar-disclosure-\(group.rawValue.lowercased())"))
    let location = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
    try #require(window.isKeyWindow && NSApp.keyWindow === window && view.visibleRect.contains(
      NSPoint(x: view.bounds.midX, y: view.bounds.midY)
    ))
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
      let event = try #require(NSEvent.mouseEvent(
        with: type, location: location, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0
      ))
      NSApp.postEvent(event, atStart: false)
    }
    try #require(await waitForSettingsAppKitState {
      outline.numberOfRows != rowsBefore
    })
    await settleSettingsHost(host)
  }

  func row(_ section: SettingsSection, in outline: NSOutlineView) -> Int? {
    let identifier = "settings-sidebar-\(section.rawValue.lowercased())"
    return (0..<outline.numberOfRows).first { index in
      guard let view = outline.view(atColumn: 0, row: index, makeIfNecessary: true) else {
        return false
      }
      return settingsView(withAccessibilityIdentifier: identifier, in: view) != nil
    }
  }

  for size in [NSSize(width: 840, height: 600), NSSize(width: 900, height: 760)] {
    window.setContentSize(size)
    await settleSettingsHost(host)
    let title = try #require(probe("settings-paper-titlebar"))
    let titleFrame = title.convert(title.bounds, to: nil)
    let contentFrame = host.convert(host.bounds, to: nil)
    let zoom = try #require(window.standardWindowButton(.zoomButton))
    let toggle = try #require(settingsAccessibilityElements(in: host,
      identifier: "settings-sidebar-toggle").first)
    let toggleFrame = try #require(settingsAccessibilityFrame(toggle))
    #expect(window.styleMask.contains(.fullSizeContentView))
    #expect(window.styleMask.contains(.resizable))
    #expect(!toolbar.isVisible)
    #expect(abs(titleFrame.maxY - contentFrame.maxY) <= 1)
    #expect(titleFrame.height == 48)
    #expect(abs(toggleFrame.minX - window.convertToScreen(titleFrame).minX - 78) <= 1)
    #expect(!zoom.isHidden && zoom.isEnabled)
    #expect(titleFrame.contains(zoom.convert(zoom.bounds, to: nil)))
  }

  fixture.runtime.requestSettings(.appearance)
  await settleSettingsHost(host)
  let outline = try #require(settingsSidebarTableView(of: host) as? NSOutlineView)
  try await clickDisclosure(.workspace)
  #expect(row(.appearance, in: outline) == nil)
  #expect(outline.selectedRow == -1)
  #expect(row(.dictation, in: outline) != nil)
  #expect(probe("settings-page-appearance") != nil)
  try await clickDisclosure(.voice)
  #expect(row(.dictation, in: outline) == nil)
  #expect(row(.agents, in: outline) != nil)
  try await clickDisclosure(.intelligence)
  #expect(row(.agents, in: outline) == nil)
  #expect(row(.about, in: outline) != nil)
  try await press("settings-sidebar-toggle")
  #expect(await waitForSettingsAppKitState { probe("settings-sidebar-surface")?.bounds.width == 56 })
  for section in SettingsSection.allCases {
    #expect(!settingsAccessibilityElements(in: host,
      identifier: "settings-rail-\(section.title.lowercased())").isEmpty)
  }
  try await press("settings-rail-search")
  let field = try #require(probe("settings-search-field") as? NSSearchField)
  let coordinator = try #require(field.delegate as? SettingsSearchField.Coordinator)
  field.stringValue = "glass"
  coordinator.controlTextDidChange(
    Notification(name: NSControl.textDidChangeNotification, object: field)
  )
  await settleSettingsHost(host)
  let firstMatch = try #require(SettingsSearchIndex.results(for: "glass").first)
  #expect(probe("settings-search-highlight-\(firstMatch.target.identifier)") != nil)
  #expect(probe("settings-page-appearance") != nil)
  try await press("settings-history-back")
  #expect(probe("settings-rail-search-panel") == nil)
  #expect(probe("settings-page-editing") != nil)
  try await press("settings-rail-search")
  let reopenedField = try #require(probe("settings-search-field") as? NSSearchField)
  #expect(reopenedField.stringValue.isEmpty)
  try await press("settings-history-forward")
  #expect(probe("settings-rail-search-panel") == nil)
  #expect(probe("settings-page-appearance") != nil)
  try await press("settings-sidebar-toggle")
  try #require(await waitForSettingsAppKitState { probe("settings-sidebar-surface")?.bounds.width == 210 })
  let restoredOutline = try #require(settingsSidebarTableView(of: host) as? NSOutlineView)
  #expect(row(.appearance, in: restoredOutline) == nil)
  #expect(row(.dictation, in: restoredOutline) == nil)
  #expect(row(.agents, in: restoredOutline) == nil)
  try await clickDisclosure(.workspace)
  let appearanceRow = try #require(row(.appearance, in: restoredOutline))
  #expect(restoredOutline.selectedRow == appearanceRow)
  #expect(row(.dictation, in: restoredOutline) == nil)
  try await clickDisclosure(.voice)
  #expect(row(.dictation, in: restoredOutline) != nil)
  #expect(row(.agents, in: restoredOutline) == nil)
  try await clickDisclosure(.intelligence)
  #expect(row(.agents, in: restoredOutline) != nil)

  let stableTitle = try #require(probe("settings-paper-titlebar"))
  let stableSearch = try #require(probe("settings-search-field"))
  let lights: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
  let frames = lights.compactMap { window.standardWindowButton($0) }.map { $0.convert($0.bounds, to: nil) }
  let titleFrame = stableTitle.convert(stableTitle.bounds, to: nil)
  let searchFrame = stableSearch.convert(stableSearch.bounds, to: nil)
  #expect(frames.count == 3)
  for appearance in [FleckChromeAppearance.glass, .solid] {
    fixture.appState.updatePreferences { $0.chromeAppearance = appearance }
    await settleSettingsHost(host)
    #expect(window.styleMask.contains(.resizable))
    #expect(window.styleMask.contains(.fullSizeContentView))
    #expect(!toolbar.isVisible)
    #expect(window.titleVisibility == .hidden)
    #expect(probe("settings-paper-titlebar") === stableTitle)
    #expect(probe("settings-search-field") === stableSearch)
    #expect(approximatelyEqual(stableTitle.convert(stableTitle.bounds, to: nil), titleFrame))
    #expect(approximatelyEqual(stableSearch.convert(stableSearch.bounds, to: nil), searchFrame))
    #expect(lights.compactMap { window.standardWindowButton($0) }.map { $0.convert($0.bounds, to: nil) } == frames)
  }
}


@Test func SettingsSidebarUsesTransparentListAndVocabularyKeepsOneTeachingHeadline() throws {
  let repository = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let source = try String(
    contentsOf: repository.appendingPathComponent("Sources/FleckApp/SettingsView.swift"),
    encoding: .utf8
  )

  #expect(source.contains(".scrollContentBackground(.hidden)"))
  #expect(source.contains(".background(Color.clear)"))
  #expect(SettingsSection.vocabulary.description ==
    "Manage personal vocabulary and dictation corrections.")
  #expect(SettingsSection.vocabulary.description !=
    "Teach Fleck the words and spellings that matter to you.")
  #expect(SettingsSection.vocabulary.darkSolidDescription ==
    "Names and terms Fleck should spell your way.")
}

@Test func SettingsPresentationUsesNativeSwitchesAndConsumerPreferenceRows() throws {
  let repository = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let settingsSource = try String(
    contentsOf: repository.appendingPathComponent("Sources/FleckApp/SettingsView.swift"),
    encoding: .utf8
  )
  let appearanceSource = try String(
    contentsOf: repository.appendingPathComponent("Sources/FleckApp/SettingsAppearancePane.swift"),
    encoding: .utf8
  )
  let agentSource = try String(
    contentsOf: repository.appendingPathComponent("Sources/FleckApp/AgentSettingsView.swift"),
    encoding: .utf8
  )

  #expect(settingsSource.contains("struct SettingsPreferenceRow"))
  #expect(settingsSource.contains(".toggleStyle(.switch)"))
  #expect(settingsSource.contains(".controlSize(.small)"))
  #expect(settingsSource.contains("SettingsToggleRow(\n          title: \"Create lists automatically\""))
  #expect(settingsSource.contains("SettingsToggleRow(\n          title: \"Confirm before moving notes to Trash\""))
  #expect(settingsSource.contains("SettingsToggleRow(\n          title: \"Launch at login\""))
  #expect(appearanceSource.contains("SettingsPreferenceRow(\"Mode\", detail:"))
  #expect(appearanceSource.contains(".settingsSearchAnchor(.appearanceChromeAppearance, request: searchRequest)"))
  #expect(settingsSource.contains("SettingsPreferenceRow(\n          \"Modifier key\""))
  #expect(settingsSource.contains("SettingsToggleRow(\n          title: \"Show status capsule\""))
  #expect(appearanceSource.contains("SettingsPreferenceRow(\n          \"Blur amount\""))
  #expect(appearanceSource.contains("SettingsAppearanceToggleValue(appState: appState, keyPath: \\.showScrollEdgeBlur)"))
  #expect(appearanceSource.contains(".disabled(!scrollEdgeBlur.wrappedValue)"))
  #expect(!settingsSource.contains("SettingsSectionCard(\"Behavior\")"))
  #expect(!settingsSource.contains("JSON workspace manifest"))
  #expect(agentSource.contains("paperProviderRow("))
  #expect(agentSource.contains("paperManageRow(\"Profile\")"))
  #expect(agentSource.contains("AgentProfilesPresentation.title(profile)"))
}

@Test func DictationSettingsUsesFleckNeutralGlassContractWithAdaptiveFallback() throws {
  let repository = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let source = try String(
    contentsOf: repository.appendingPathComponent("Sources/FleckApp/SettingsView.swift"),
    encoding: .utf8
  )
  let glassSource = try String(
    contentsOf: repository.appendingPathComponent("Sources/FleckApp/FleckGlassSurface.swift"),
    encoding: .utf8
  )

  #expect(!glassSource.contains("Glass.regular.tint(Color.primary.opacity"))
  #expect(!glassSource.contains("Color.primary.opacity(0.04)"))
  #expect(source.contains("FleckGlassSurface.resolve("))
  #expect(glassSource.contains(".fill(material)"))
  #expect(glassSource.contains("guard appearance == .glass, material != .opaque else { return nil }"))
  #expect(source.contains("FleckChromeMaterialPolicy.current("))
  #expect(source.contains("reduceTransparency: reduceTransparency || theme.reduceTransparency"))
  #expect(source.contains("increasedContrast: theme.increasedContrast || colorSchemeContrast == .increased"))
  #expect(source.contains("FleckWindowTheme(usesOpaqueBackground: glassSurface == nil)"))
  #expect(source.contains("SettingsPaperStyle.window(theme)"))
  #expect(source.contains("fallback: .sidebar, theme: theme"))
}

@Test func DictationSettingsUsesReadinessCaptureAndHistoryGroups() throws {
  let repository = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let source = try String(
    contentsOf: repository.appendingPathComponent("Sources/FleckApp/SettingsView.swift"),
    encoding: .utf8
  )

  #expect(DictationSettingsGroup.allCases.map(\.rawValue) == [
    "Capture",
    "Experience & history",
    "Privacy",
  ])
  #expect(source.contains("private var dictationReadinessButton: some View"))
  #expect(source.contains("private var dictationReadinessPopover: some View"))
  #expect(source.contains("private var dictationModifierRecoveryButton: some View"))
  #expect(source.contains(".settingsSearchAnchor(.dictationStatus, request: searchRequest)"))
  #expect(source.contains(".accessibilityLabel(\"Dictation readiness\")"))
  #expect(source.contains(".accessibilityValue(isReady ? \"Ready\" : \"Needs attention\")"))
  #expect(source.contains(
    ".accessibilityHint(\"Show dictation readiness and recovery actions.\")"
  ))
  #expect(source.contains(".accessibilityIdentifier(\"settings-dictation-readiness-button\")"))
  #expect(source.contains("dictationRows(.capture)"))
  #expect(source.contains(
    "dictationRows(.experience)"
  ))
  #expect(source.contains("isReady ? \"Ready\" : \"Needs attention\""))
  #expect(source.contains("private var modelsLink: some View"))
  #expect(source.contains("Button(\"Open Models\", action: openModelsFromSettingsNavigation)"))
  #expect(source.contains("DisclosureGroup(isExpanded: $isDictationPrivacyExpanded)"))
  #expect(source.contains(".settingsSearchAnchor(.dictationPrivacy, request: searchRequest)"))
  #expect(!source.contains("Text(DictationSettingsGroup.models.rawValue)"))
  #expect(!source.contains("SettingsSectionCard(\"Controls\")"))

  let captureStart = try #require(source.range(of: "private var capture: some View {"))
  let experienceStart = try #require(source.range(
    of: "private var experienceAndHistory: some View {",
    range: captureStart.upperBound..<source.endIndex
  ))
  let captureSource = source[captureStart.lowerBound..<experienceStart.lowerBound]
  #expect(captureSource.contains("dictationModifierRecoveryButton"))

  let readinessPopoverStart = try #require(
    source.range(of: "private var dictationReadinessPopover: some View {")
  )
  let readinessEnd = try #require(source.range(
    of: "private var isDictationReady:",
    range: readinessPopoverStart.upperBound..<source.endIndex
  ))
  let readinessPopoverSource = source[readinessPopoverStart.lowerBound..<readinessEnd.lowerBound]
  #expect(readinessPopoverSource.contains("ScrollView(.vertical)"))
  #expect(readinessPopoverSource.contains(
    ".frame(width: 340, height: isReady ? 160 : 300, alignment: .topLeading)"
  ))
}

@Test func DictationSettingsRendersItsDestinationGroupsInReadingOrder() throws {
  let repository = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let source = try String(
    contentsOf: repository.appendingPathComponent("Sources/FleckApp/SettingsView.swift"),
    encoding: .utf8
  )
  let dictationStart = try #require(source.range(of: "private var dictation: some View"))
  let vocabularyStart = try #require(
    source.range(of: "private var vocabulary:", range: dictationStart.upperBound..<source.endIndex)
  )
  let dictationSource = source[dictationStart.lowerBound..<vocabularyStart.lowerBound]
  let markers = [
    "        modelsLink",
    "        capture",
    "        experienceAndHistory",
    "        DisclosureGroup(isExpanded: $isDictationPrivacyExpanded)",
  ]
  var cursor = dictationSource.startIndex
  for marker in markers {
    let next = try #require(dictationSource.range(of: marker, range: cursor..<dictationSource.endIndex))
    cursor = next.upperBound
  }
}

@Test @MainActor
func DictationSettingsHostedWindowPlacesPaperChromeInFullSizeContent()
  async throws
{
  let fixture = try await RuntimeFixture(finalText: nil, capsuleEnabled: false)
  let host = NSHostingView(
    rootView: SettingsView(runtime: fixture.runtime)
      .environmentObject(fixture.appState)
  )
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 840, height: 600),
    styleMask: [.titled, .resizable, .closable],
    backing: .buffered,
    defer: false
  )
  window.contentView = host
  window.makeKeyAndOrderFront(nil)
  await settleSettingsHost(host)

  #expect(window.styleMask.contains(.fullSizeContentView))
  _ = try settingsTitlebarAndNativeButtons(in: host, window: window)

  window.contentView = nil
  window.orderOut(nil)
}

@Test @MainActor
func DictationSettingsModelsPaneKeepsSidebarAndFitsRequestedSizes() async throws {
  let previousAccessibility = enableSettingsAccessibility()
  defer { restoreSettingsAccessibility(previousAccessibility) }
  let modelViewModels = try fixtureModelViewModels()
  let fixture = try await RuntimeFixture(
    finalText: nil,
    capsuleEnabled: false,
    speechModelViewModel: modelViewModels.speech,
    cleanupModelViewModel: modelViewModels.cleanup
  )
  await fixture.appState.waitUntilInitialLoad()
  fixture.appState.updatePreferences { $0.theme = .light; $0.chromeAppearance = .solid }
  let sizes = [NSSize(width: 840, height: 600), NSSize(width: 760, height: 520)]
  let speechID = ModelLibraryEntry.pinKey(
    for: .asr,
    modelID: ModelLibraryCatalog.parakeetModelID
  )
  let cleanupID = ModelLibraryEntry.pinKey(
    for: .cleanup,
    modelID: ModelLibraryCatalog.gemmaModelID
  )

  for size in sizes {
    let host = NSHostingView(
      rootView: SettingsView(runtime: fixture.runtime)
        .environmentObject(fixture.appState)
        .fleckTheme(fixture.appState)
    )
    let window = NSWindow(
      contentRect: NSRect(origin: .zero, size: size),
      styleMask: [.titled, .resizable, .closable],
      backing: .buffered,
      defer: false
    )
    window.title = "Settings"
    window.contentView = host
    window.setContentSize(size)
    window.makeKeyAndOrderFront(nil)
    await settleSettingsHost(host)

    let outline = try #require(settingsSidebarTableView(of: host) as? NSOutlineView)
    let modelsRow = try #require(settingsSidebarRow(.models, in: outline))
    outline.selectRowIndexes(IndexSet(integer: modelsRow), byExtendingSelection: false)
    NotificationCenter.default.post(
      name: NSTableView.selectionDidChangeNotification,
      object: outline
    )
    await settleSettingsHost(host)

    let sidebarFrame = outline.convert(outline.bounds, to: nil)
    let browser = try #require(settingsView(withAccessibilityIdentifier: "models-browser", in: host))
    let browserFrame = browser.convert(browser.bounds, to: nil)
    #expect(outline.selectedRow == modelsRow)
    #expect(!outline.isHidden)
    #expect(!sidebarFrame.isEmpty)
    #expect(!browserFrame.isEmpty)
    #expect(settingsAccessibilityElements(in: host, identifier: "models-provider-filter").count == 1)
    #expect(settingsAccessibilityElements(in: host, identifier: "models-type-filter").count == 1)
    #expect(
      settingsAccessibilityElements(in: host, identifier: "models-row-\(speechID)").count == 1
    )
    #expect(
      settingsAccessibilityElements(in: host, identifier: "models-row-\(cleanupID)").count == 1
    )
    let speechRow = try #require(
      settingsAccessibilityElements(in: host, identifier: "models-row-\(speechID)").first
    )
    let speechValue = try #require(settingsAccessibilityValue(speechRow))
    #expect(speechValue.contains("Overall audio throughput: 145.8× RTFx"))
    #expect(speechValue.contains("Mean per-file WER: 2.1%"))
    #expect(speechValue.contains("External benchmark on M4 Pro"))
    #expect(!speechValue.contains("LibriSpeech test-clean"))
    #expect(!speechValue.contains("asr-benchmark"))
    let cleanupRow = try #require(
      settingsAccessibilityElements(in: host, identifier: "models-row-\(cleanupID)").first
    )
    let cleanupValue = try #require(settingsAccessibilityValue(cleanupRow))
    #expect(
      settingsAccessibilityElements(in: host, identifier: "models-action-\(speechID)").isEmpty
    )

    #expect(settingsAccessibilityElements(in: host, identifier: "models-sort-name").isEmpty)

    if let captureDirectory = ProcessInfo.processInfo.environment[
      "FLECK_SETTINGS_MODELS_CAPTURE_DIR"
    ] {
      let directory = URL(fileURLWithPath: captureDirectory, isDirectory: true)
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
      host.cacheDisplay(in: host.bounds, to: image)
      let png = try #require(image.representation(using: .png, properties: [:]))
      try png.write(
        to: directory.appendingPathComponent(
          "settings-models-\(Int(size.width))x\(Int(size.height)).png"
        )
      )
    }

    window.contentView = nil
    window.orderOut(nil)
  }
}

@Test @MainActor
func DictationSettingsOpenModelsAndSearchNavigateIntoTheSamePane() async throws {
  let previousAccessibility = enableSettingsAccessibility()
  defer { restoreSettingsAccessibility(previousAccessibility) }
  let modelViewModels = try fixtureModelViewModels()
  let fixture = try await RuntimeFixture(
    finalText: nil,
    capsuleEnabled: false,
    speechModelViewModel: modelViewModels.speech,
    cleanupModelViewModel: modelViewModels.cleanup
  )
  let host = NSHostingView(
    rootView: SettingsView(runtime: fixture.runtime)
      .environmentObject(fixture.appState)
  )
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 840, height: 600),
    styleMask: [.titled, .resizable, .closable],
    backing: .buffered,
    defer: false
  )
  window.title = "Settings"
  window.contentView = host
  window.makeKeyAndOrderFront(nil)
  defer {
    window.contentView = nil
    window.orderOut(nil)
  }
  await settleSettingsHost(host)

  let outline = try #require(settingsSidebarTableView(of: host) as? NSOutlineView)
  let dictationRow = try #require(settingsSidebarRow(.dictation, in: outline))
  outline.selectRowIndexes(IndexSet(integer: dictationRow), byExtendingSelection: false)
  NotificationCenter.default.post(
    name: NSTableView.selectionDidChangeNotification,
    object: outline
  )
  await settleSettingsHost(host)

  let openModels = try #require(
    settingsAccessibilityElements(in: host, identifier: "settings-dictation-open-models").first
  )
  #expect(performSettingsAccessibilityPress(openModels))
  await settleSettingsHost(host)

  let modelsRow = try #require(settingsSidebarRow(.models, in: outline))
  #expect(outline.selectedRow == modelsRow)
  #expect(settingsView(withAccessibilityIdentifier: "models-browser", in: host) != nil)

  let searchField = try #require(
    settingsView(withAccessibilityIdentifier: "settings-search-field", in: host) as? NSSearchField
  )
  searchField.stringValue = "Dictation model"
  let searchCoordinator = try #require(searchField.delegate as? SettingsSearchField.Coordinator)
  searchCoordinator.controlTextDidChange(
    Notification(name: NSControl.textDidChangeNotification, object: searchField)
  )
  await settleSettingsHost(host)
  #expect(
    SettingsSearchIndex.results(for: searchField.stringValue).first?.target
      == .dictationModel
  )
  #expect(searchCoordinator.control(
    searchField,
    textView: NSTextView(),
    doCommandBy: #selector(NSResponder.insertNewline(_:))
  ))
  await settleSettingsHost(host)

  #expect(outline.selectedRow == modelsRow)
  #expect(searchField.stringValue.isEmpty)
  #expect(settingsView(withAccessibilityIdentifier: "models-browser", in: host) != nil)
}

@Test @MainActor
func DictationSettingsHostedWindowUsesNormalMinimizableChromeWithoutFullScreen()
  async throws
{
  let fixture = try await RuntimeFixture(finalText: nil, capsuleEnabled: false)
  let host = NSHostingView(
    rootView: SettingsView(runtime: fixture.runtime)
      .environmentObject(fixture.appState)
  )
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 840, height: 600),
    styleMask: [.titled, .resizable, .closable],
    backing: .buffered,
    defer: false
  )
  window.level = .floating
  window.collectionBehavior = [.fullScreenPrimary]
  window.contentView = host
  window.makeKeyAndOrderFront(nil)
  await settleSettingsHost(host)

  #expect(window.level == .normal)
  #expect(window.isResizable)
  #expect(window.styleMask.contains(.miniaturizable))
  let minimizeButton = try #require(window.standardWindowButton(.miniaturizeButton))
  #expect(!minimizeButton.isHidden)
  #expect(minimizeButton.isEnabled)
  #expect(minimizeButton.target === window)
  #expect(minimizeButton.action == #selector(NSWindow.miniaturize(_:)))
  _ = try settingsTitlebarAndNativeButtons(in: host, window: window)
  #expect(window.collectionBehavior.contains(.fullScreenNone))
  #expect(!window.collectionBehavior.contains(.fullScreenPrimary))
  #expect(!window.collectionBehavior.contains(.fullScreenAuxiliary))

  window.contentView = nil
  window.orderOut(nil)
}

@Test @MainActor
func DictationSettingsHostedWindowKeepsNativeChromeStableAcrossDestinations()
  async throws
{
  let application = NSApplication.shared
  try requireSettingsTestApplicationBaseline(application)
  let previousAccessibility = enableSettingsAccessibility()
  defer { restoreSettingsAccessibility(previousAccessibility) }
  let fixture = try await RuntimeFixture(finalText: nil, capsuleEnabled: false)
  let sizes = [
    NSSize(width: 840, height: 600),
    NSSize(width: 760, height: 520),
  ]
  let destinations = SettingsSection.allCases

  for size in sizes {
    let host = NSHostingView(
      rootView: SettingsView(runtime: fixture.runtime)
        .environmentObject(fixture.appState)
        .fleckTheme(fixture.appState)
        .environment(\.dynamicTypeSize, .large)
    )
    let window = NSWindow(
      contentRect: NSRect(origin: .zero, size: size),
      styleMask: [.titled, .resizable, .closable, .fullSizeContentView],
      backing: .buffered,
      defer: false
    )
    window.title = "Settings"
    let toolbar = NSToolbar(identifier: "settings-hosted-test-toolbar-\(Int(size.width))")
    window.toolbar = toolbar
    window.toolbarStyle = .unifiedCompact
    #expect(window.toolbar === toolbar)
    #expect(window.toolbarStyle == .unifiedCompact)
    window.contentView = host
    window.setContentSize(size)
    window.makeKeyAndOrderFront(nil)
    application.activate(ignoringOtherApps: true)
    await settleSettingsHost(host)
    window.displayIfNeeded()
    host.displayIfNeeded()
    await settleSettingsHost(host)
    #expect(application.isActive, "Expected NSApp to be active for the hosted Settings window")
    #expect(window.isKeyWindow, "Expected the hosted Settings window to be key")

    #expect(window.standardWindowButton(.closeButton)?.isHidden == false)
    #expect(window.standardWindowButton(.miniaturizeButton)?.isHidden == false)
    let (titlebarFrame, trafficLightFrames) = try settingsTitlebarAndNativeButtons(in: host, window: window)
    #expect(window.toolbar == nil && !toolbar.isVisible)
    let contentView = try #require(window.contentView)
    #expect(settingsNativeSplitViewController(of: contentView) == nil)
    let toolbarItemIdentifiers = toolbar.items.map(\.itemIdentifier)
    #expect(!toolbarItemIdentifiers.contains(.toggleSidebar))
    #expect(!toolbarItemIdentifiers.contains(.sidebarTrackingSeparator))
    let sidebar = try #require(settingsSidebarTableView(of: host))
    let outline = try #require(sidebar as? NSOutlineView)
    let sidebarScroll = try #require(settingsScrollViewAncestor(of: sidebar))
    let sidebarSurface = try #require(settingsSidebarSurface(of: host))
    let baselineContentFrame = contentView.convert(contentView.bounds, to: nil)
    let baselineLayoutRect = window.contentLayoutRect
    let baselineSidebarFrame = sidebar.convert(sidebar.bounds, to: nil)
    let baselineSidebarSurfaceFrame = sidebarScroll.convert(sidebarScroll.bounds, to: nil)
    let outerSidebarSurfaceFrame = sidebarSurface.convert(sidebarSurface.bounds, to: nil)

    #expect(window.isResizable)
    #expect(!baselineContentFrame.isEmpty)
    #expect(!baselineLayoutRect.isEmpty)
    #expect(!baselineSidebarFrame.isEmpty)
    #expect(!outerSidebarSurfaceFrame.isEmpty)
    #expect(abs(outerSidebarSurfaceFrame.minX - baselineContentFrame.minX) <= 1)
    #expect(abs(outerSidebarSurfaceFrame.maxY - titlebarFrame.minY) <= 1)
    #expect(outerSidebarSurfaceFrame.maxX <= baselineContentFrame.maxX - 8)
    #expect(trafficLightFrames.allSatisfy { !$0.intersects(baselineSidebarFrame) })

    for destination in destinations {
      let row = try #require(settingsSidebarRow(destination, in: outline))
      outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
      NotificationCenter.default.post(
        name: NSTableView.selectionDidChangeNotification,
        object: outline
      )
      await settleSettingsHost(host)
      window.displayIfNeeded()
      host.displayIfNeeded()
      await settleSettingsHost(host)

      #expect(outline.selectedRow == row)

      let contentFrame = contentView.convert(contentView.bounds, to: nil)
      #expect(approximatelyEqual(contentFrame, baselineContentFrame))
      #expect(approximatelyEqual(window.contentLayoutRect, baselineLayoutRect))

      let sidebarFrame = sidebar.convert(sidebar.bounds, to: nil)
      let sidebarSurfaceFrame = sidebarScroll.convert(sidebarScroll.bounds, to: nil)
      #expect(!sidebar.isHidden)
      #expect(sidebar.alphaValue > 0)
      #expect(baselineLayoutRect.contains(sidebarFrame.center))
      #expect(approximatelyEqual(sidebarFrame, baselineSidebarFrame))
      #expect(approximatelyEqual(sidebarSurfaceFrame, baselineSidebarSurfaceFrame))
      #expect(approximatelyEqual(
        sidebarSurface.convert(sidebarSurface.bounds, to: nil),
        outerSidebarSurfaceFrame
      ))
      let (_, currentTrafficLightFrames) = try settingsTitlebarAndNativeButtons(in: host, window: window)
      #expect(currentTrafficLightFrames.allSatisfy { !$0.intersects(sidebarFrame) })

      if destination == .models {
        let modelsBrowser = try #require(
          settingsView(withAccessibilityIdentifier: "models-browser", in: host)
        )
        let modelsBrowserFrame = modelsBrowser.convert(modelsBrowser.bounds, to: nil)
        #expect(!modelsBrowserFrame.isEmpty)
        #expect(baselineLayoutRect.contains(modelsBrowserFrame.center))
        #expect(modelsBrowserFrame.minX >= baselineLayoutRect.minX - 1)
        #expect(modelsBrowserFrame.maxX <= baselineLayoutRect.maxX + 1)
        #expect(modelsBrowserFrame.minY >= baselineLayoutRect.minY - 1)
        #expect(modelsBrowserFrame.maxY <= baselineLayoutRect.maxY + 1)
        #expect(modelsBrowserFrame.width >= 400)
        #expect(
          settingsAccessibilityElements(in: host, identifier: "models-provider-filter").count
            == 1
        )
        #expect(
          settingsAccessibilityElements(in: host, identifier: "models-type-filter").count == 1
        )
        continue
      }

      let detailScroll = settingsHostedScrollViews(of: host)
        .first { $0 !== sidebarScroll }
      #expect(detailScroll != nil)
      guard let detailScroll else { continue }
      #expect(detailScroll !== sidebarScroll)
      let detailDocument = try #require(detailScroll.documentView)
      #expect(!detailDocument.bounds.isEmpty)
      #expect(!detailScroll.contentView.bounds.isEmpty)

      let detailFrame = detailScroll.convert(detailScroll.bounds, to: nil)
      #expect(!detailFrame.isEmpty)
      #expect(baselineLayoutRect.contains(detailFrame.center))
      let detailDocumentFrame = detailDocument.convert(detailDocument.bounds, to: nil)
      #expect(detailDocumentFrame.minX >= baselineLayoutRect.minX - 1)
      #expect(detailDocumentFrame.maxX <= baselineLayoutRect.maxX + 1)
      #expect(detailDocumentFrame.maxY <= baselineLayoutRect.maxY + 1)
      #expect(detailDocumentFrame.intersects(baselineLayoutRect))
      #expect(abs(titlebarFrame.minY - detailDocumentFrame.maxY - 26) <= 1)
      let pageTitleName = destination.rawValue
      let pageTitleProbes = settingsSidebarDescendants(of: detailDocument).filter {
        String(reflecting: type(of: $0)).contains("SettingsPageHeaderProbe")
      }
      #expect(pageTitleProbes.count == 1, "Expected visible \(pageTitleName) page title")
      guard let pageTitle = pageTitleProbes.first else { continue }
      #expect(pageTitle.isDescendant(of: detailDocument))
      #expect(settingsScrollViewAncestor(of: pageTitle) === detailScroll)
      let pageTitleFrame = pageTitle.convert(pageTitle.bounds, to: nil)
      #expect(!pageTitleFrame.isEmpty)
      #expect(detailFrame.contains(pageTitleFrame.center))
      #expect(pageTitleFrame.minX >= detailDocumentFrame.minX - 1)
      #expect(pageTitleFrame.maxX <= detailDocumentFrame.maxX + 1)
      let titleInset: CGFloat = destination == .vocabulary ? 28 : 26
      #expect(abs(titlebarFrame.minY - pageTitleFrame.maxY - titleInset) <= 1)

    }

    let detailScrollViews = settingsHostedScrollViews(of: host)
      .filter { $0 !== sidebarScroll }
    #expect(!detailScrollViews.isEmpty)
    window.contentView = nil
    window.orderOut(nil)
  }
}

@Test func DictationSettingsReadinessPanelFitsOnEitherSideOfItsTrigger() {
  let screen = CGRect(x: -1280, y: 34, width: 1280, height: 760)
  let size = CGSize(width: 264, height: 141)
  let trigger = CGRect(x: -1000, y: 500, width: 130, height: 28)
  let normal = SettingsReadinessPanelPlacement.frame(anchor: trigger, fittingSize: size, visibleFrame: screen)
  #expect(normal.minX == trigger.minX)
  #expect(normal.maxY == trigger.minY - 5)
  #expect(normal.size == size)

  let edgeTrigger = CGRect(x: -155, y: 44, width: 130, height: 28)
  let flipped = SettingsReadinessPanelPlacement.frame(anchor: edgeTrigger, fittingSize: size, visibleFrame: screen)
  #expect(flipped.maxX == screen.maxX)
  #expect(flipped.minY == edgeTrigger.maxY + 5)
  #expect(flipped.size == size)

  let tall = SettingsReadinessPanelPlacement.frame(
    anchor: trigger, fittingSize: CGSize(width: 264, height: 900), visibleFrame: screen
  )
  #expect(tall.minY == screen.minY)
  #expect(tall.maxY == trigger.minY - 5)
  #expect(screen.contains(tall))
}

@Test(arguments: [false, true]) @MainActor
func DictationSettingsReadinessPopoverIsAccessibleAtMinimumWindowSize(expectsReady: Bool) async throws {
  let application = NSApplication.shared
  try await withSettingsTestApplicationActivationState(application) {
    let previousAccessibility = enableSettingsAccessibility()
    defer { restoreSettingsAccessibility(previousAccessibility) }
    let permission: DictationPermissionStatus = expectsReady ? .authorized : .denied
    let fixture = try await RuntimeFixture(
      finalText: nil,
      capsuleEnabled: false,
      monitorAccessGranted: expectsReady,
      monitorRequestAccessResult: false,
      permissionController: DictationPermissionController(
        microphoneStatus: { permission },
        speechStatus: { permission }
      ),
      availability: .evaluate(
        .init(
          osMajorVersion: 26,
          architecture: .appleSilicon,
          microphonePermission: permission,
          speechPermission: permission,
          appleOnDeviceRecognitionSupported: true,
          enhancedModelReady: false,
          foundationModelAvailable: true
        ))
    )
    await fixture.runtime.awaitStartupAssessment()
    fixture.runtime.preferencesDidChange()
    #expect((fixture.runtime.modifierMonitorState == .unauthorized) == !expectsReady)

    var openedSettings: [DictationSystemSettingsAction] = []
    let style = FleckThemeSnapshot.resolve(
      colorTheme: .monochrome, mode: expectsReady ? .dark : .light,
      systemAppearance: .light, reduceTransparency: false, increasedContrast: false
    )
    #if DEBUG
    let host = NSHostingView(
      rootView: SettingsView(
        runtime: fixture.runtime,
        openSystemSettingsAction: { openedSettings.append($0) }
      )
        .environmentObject(fixture.appState)
        .environment(\.dynamicTypeSize, expectsReady ? .large : .accessibility5)
        .environment(\.fleckThemeSnapshot, style)
        .environment(\.colorScheme, style.colorScheme)
        .environment(\.settingsReadinessReturnObservationSource, fixture.runtime)
    )
    #else
    let host = NSHostingView(
      rootView: SettingsView(
        runtime: fixture.runtime,
        openSystemSettingsAction: { openedSettings.append($0) }
      )
        .environmentObject(fixture.appState)
        .environment(\.dynamicTypeSize, expectsReady ? .large : .accessibility5)
        .environment(\.fleckThemeSnapshot, style)
        .environment(\.colorScheme, style.colorScheme)
    )
    #endif
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 840, height: 600),
      styleMask: [.titled, .resizable, .closable],
      backing: .buffered,
      defer: false
    )
    window.title = "Settings"
    window.appearance = NSAppearance(named: expectsReady ? .darkAqua : .aqua)
    window.contentView = host
    window.center()
    defer {
      window.contentView = nil
      window.orderOut(nil)
    }
    window.makeKeyAndOrderFront(nil)
    try #require(
      await activateSettingsTestApplication(application, keyWindow: window)
    )
    await settleSettingsHost(host)

    let sidebar = try #require(settingsSidebarTableView(of: host) as? NSOutlineView)
    let dictationRow = try #require(settingsSidebarRow(.dictation, in: sidebar))
    sidebar.selectRowIndexes(IndexSet(integer: dictationRow), byExtendingSelection: false)
    NotificationCenter.default.post(
      name: NSTableView.selectionDidChangeNotification,
      object: sidebar
    )
    await settleSettingsHost(host)

    let readinessAnchor = try #require(
      settingsView(
        withAccessibilityIdentifier: "settings-search-target-dictation-status",
        in: host
      )
    )
    let readinessCenter = readinessAnchor.convert(
      NSPoint(x: readinessAnchor.bounds.midX, y: readinessAnchor.bounds.midY),
      to: nil
    )
    if expectsReady, let directory = ProcessInfo.processInfo.environment["FLECK_SETTINGS_WINDOW_CAPTURE_DIR"] {
      try settingsCapture(host.superview ?? host, named: "dictation-actions-resting.png", in: directory)
    }
    try #require(
      await waitForSettingsAppKitState {
        application.isActive && application.keyWindow === window && window.isKeyWindow
      }
    )
    let mouseDown = try #require(
      NSEvent.mouseEvent(
        with: .leftMouseDown,
        location: readinessCenter,
        modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: window.windowNumber,
        context: nil,
        eventNumber: 1,
        clickCount: 1,
        pressure: 1
      ))
    let mouseUp = try #require(
      NSEvent.mouseEvent(
        with: .leftMouseUp,
        location: readinessCenter,
        modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime + 0.01,
        windowNumber: window.windowNumber,
        context: nil,
        eventNumber: 2,
        clickCount: 1,
        pressure: 0
      ))
    NSApp.sendEvent(mouseDown)
    NSApp.sendEvent(mouseUp)
    await settleSettingsHost(host)

    #expect(
      settingsView(
        withAccessibilityIdentifier: "settings-keyboard-focus-cue-dictation-status",
        in: host
      ) == nil
    )

    let popoverWindow = try #require(
      NSApplication.shared.windows.first {
        $0 !== window
          && $0.contentView.map {
            settingsView(
              withAccessibilityIdentifier: "settings-dictation-readiness-popover",
              in: $0
            ) != nil
          } == true
      }
    )
    defer { popoverWindow.orderOut(nil) }
    let popover = try #require(popoverWindow.contentView)
    await settleSettingsHost(popover)
    popoverWindow.displayIfNeeded()
    #expect(popoverWindow is NSPanel)
    #expect(popoverWindow.parent === window)
    let screen = try #require(window.screen)
    let anchorFrame = window.convertToScreen(readinessAnchor.convert(readinessAnchor.bounds, to: nil))
    #expect(screen.visibleFrame.contains(popoverWindow.frame))
    #expect(abs(popoverWindow.frame.minX - anchorFrame.minX) < 1)
    #expect(abs(popoverWindow.frame.maxY - (anchorFrame.minY - 5)) < 1
      || abs(popoverWindow.frame.minY - (anchorFrame.maxY + 5)) < 1)
    #expect(abs(popoverWindow.frame.width - 264) < 1)
    if let scrollView = settingsHostedScrollViews(of: popover).first {
      let documentView = try #require(scrollView.documentView)
      #expect(documentView.frame.height > scrollView.contentView.bounds.height)
    }
    let verdict = settingsAccessibilityElements(in: popover, identifier: "settings-dictation-readiness-verdict")
    #expect(verdict.count == 1)
    #expect(verdict.first?.value(forKey: "accessibilityLabel") as? String
      == (expectsReady ? "Dictation is ready" : "Dictation is blocked"))

    let captureDirectory = ProcessInfo.processInfo.environment[
      "FLECK_SETTINGS_WINDOW_CAPTURE_DIR"
    ]
    if let captureDirectory {
      let directory = URL(fileURLWithPath: captureDirectory, isDirectory: true)
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      let scenario = expectsReady ? "ready-dark" : "blocked-light-large"
      for (name, captureWindow) in [
        ("settings-dictation-840x600-\(scenario)", window),
        ("settings-dictation-readiness-\(scenario)", popoverWindow),
      ] {
        let cgImage = try #require(
          CGWindowListCreateImage(
            .null,
            .optionIncludingWindow,
            CGWindowID(captureWindow.windowNumber),
            .bestResolution
          ))
        if captureWindow === window {
          #expect(cgImage.width >= 840)
          #expect(cgImage.height >= 600)
        } else {
          #expect(cgImage.width >= Int(popoverWindow.frame.width))
          #expect(cgImage.height >= Int(popoverWindow.frame.height))
        }
        let image = NSBitmapImageRep(cgImage: cgImage)
        let png = try #require(image.representation(using: .png, properties: [:]))
        try png.write(to: directory.appendingPathComponent("\(name).png"))
      }
    }
    #expect(
      settingsView(
        withAccessibilityIdentifier: "settings-dictation-readiness-popover",
        in: popover
      ) != nil
    )

    let actionTitle = "Open Microphone Settings"
    for label in ["Open Speech Recognition Settings", "Enable Input Monitoring", "Done"] {
      #expect(settingsAccessibilityElements(in: popover, identifier: label, attribute: "accessibilityLabel").isEmpty)
    }
    let actions = settingsAccessibilityElements(in: popover, identifier: actionTitle, attribute: "accessibilityLabel")
    #expect(actions.count == (expectsReady ? 0 : 1))
    let keyboardWindows = [window, popoverWindow]
    let usesFullKeyboardAccess = application.isFullKeyboardAccessEnabled
    if !expectsReady {
      let action = try #require(actions.first)
      if usesFullKeyboardAccess {
        try #require(action.responds(to: NSSelectorFromString("isAccessibilityFocused")))
        if action.value(forKey: "accessibilityFocused") as? Bool != true {
          try sendSettingsKey(48, characters: "\t", ownedWindows: keyboardWindows)
          await settleSettingsHost(popover)
        }
        try #require(action.value(forKey: "accessibilityFocused") as? Bool == true)
        try sendSettingsKey(49, characters: " ", ownedWindows: keyboardWindows)
      } else {
        try #require(performSettingsAccessibilityPress(action))
      }
      await settleSettingsHost(popover)
    }
    #expect(openedSettings.map(\.pane) == (expectsReady ? [] : [.microphone]))
    #expect(fixture.monitor.requestCount == 0)

    #if DEBUG
      let observationModality = SettingsSearchInputModality.shared
      let previousReadinessReturnObservation = observationModality.readinessReturnObservation
      var readinessReturnObservationCount = 0
      var readinessReturnObservationBytes = 0
      var readinessReturnObservationLimited = false
      observationModality.readinessReturnObservation = { source, record in
        guard source === fixture.runtime else { return }
        let scopedRecord = record + " sourceOwned=true hostOwned=\(host.window === window)"
        let bytes = scopedRecord.utf8.count + 1
        guard readinessReturnObservationCount < 7,
          readinessReturnObservationBytes + bytes <= 1920
        else {
          readinessReturnObservationLimited = true
          return
        }
        readinessReturnObservationCount += 1
        readinessReturnObservationBytes += bytes
        print(scopedRecord)
      }
      defer {
        observationModality.readinessReturnObservation = previousReadinessReturnObservation
        print(
          "[F93-readiness-return:limit] records=\(readinessReturnObservationCount)"
            + " bytes=\(readinessReturnObservationBytes) limited=\(readinessReturnObservationLimited)"
        )
      }
    #endif
    print(
      "[F93-readiness-escape:before] active=\(application.isActive)"
        + " keyOriginal=\(application.keyWindow === window)"
        + " keyPopover=\(application.keyWindow === popoverWindow)"
        + " keyNil=\(application.keyWindow == nil)"
        + " parentOriginal=\(application.keyWindow?.parent === window)"
        + " originalKey=\(window.isKeyWindow) originalVisible=\(window.isVisible)"
        + " popoverKey=\(popoverWindow.isKeyWindow) popoverVisible=\(popoverWindow.isVisible)"
        + " hostOriginal=\(host.window === window)"
        + " triggerOriginal=\(readinessAnchor.window === window)"
        + " popoverContentOwned=\(popover.window === popoverWindow)"
    )
    try sendSettingsKey(53, characters: "\u{1b}", ownedWindows: keyboardWindows)
    await settleSettingsHost(host)
    print(
      "[F93-readiness-escape:after] active=\(application.isActive)"
        + " keyOriginal=\(application.keyWindow === window)"
        + " keyPopover=\(application.keyWindow === popoverWindow)"
        + " keyNil=\(application.keyWindow == nil)"
        + " parentOriginal=\(application.keyWindow?.parent === window)"
        + " originalKey=\(window.isKeyWindow) originalVisible=\(window.isVisible)"
        + " popoverKey=\(popoverWindow.isKeyWindow) popoverVisible=\(popoverWindow.isVisible)"
        + " hostOriginal=\(host.window === window)"
        + " triggerOriginal=\(readinessAnchor.window === window)"
        + " popoverContentOwned=\(popover.window === popoverWindow)"
    )
    try #require(!popoverWindow.isVisible)
    try #require(application.keyWindow === window)
    #expect(
      settingsView(
        withAccessibilityIdentifier: "settings-keyboard-focus-dictation-status", in: host
      ) != nil
    )
    let triggers = settingsAccessibilityElements(
      in: host, identifier: "settings-dictation-readiness-button"
    )
    func focusedAXTarget() -> String {
      let focusSelector = NSSelectorFromString("accessibilityFocusedUIElement")
      let windowSelector = NSSelectorFromString("accessibilityWindow")
      let identifierSelector = NSSelectorFromString("accessibilityIdentifier")
      guard window.responds(to: focusSelector),
        let focused = window.perform(focusSelector)?.takeUnretainedValue() as? NSObject,
        focused !== window,
        focused.responds(to: windowSelector),
        let focusedWindow = focused.perform(windowSelector)?.takeUnretainedValue() as? NSWindow,
        focusedWindow === window,
        focused.responds(to: identifierSelector),
        let identifier = focused.perform(identifierSelector)?.takeUnretainedValue() as? String
      else { return "unavailable" }
      switch identifier {
      case "settings-dictation-readiness-button": return "readiness-trigger"
      case "settings-search-field": return "other"
      default: return "unavailable"
      }
    }
    print("[F93-readiness-focused-ax] target=\(focusedAXTarget())")
    try #require(triggers.count == 1)
    let trigger = try #require(triggers.first)
    let focusCue = settingsView(
      withAccessibilityIdentifier: "settings-keyboard-focus-cue-dictation-status", in: host
    )
    #expect(focusedAXTarget() == "readiness-trigger")
    #expect(focusCue != nil)
    if expectsReady, let directory = ProcessInfo.processInfo.environment["FLECK_SETTINGS_WINDOW_CAPTURE_DIR"] {
      try settingsCapture(host.superview ?? host, named: "dictation-actions-keyboard-focus.png", in: directory)
    }
    if usesFullKeyboardAccess {
      try sendSettingsKey(49, characters: " ", ownedWindows: [window])
    } else {
      try #require(performSettingsAccessibilityPress(trigger))
    }
    await settleSettingsHost(host)
    let reopenedWindow = try #require(
      application.windows.first {
        $0 !== window && $0.isVisible
          && $0.contentView.map {
            settingsView(
              withAccessibilityIdentifier: "settings-dictation-readiness-popover", in: $0
            ) != nil
          } == true
      }
    )
    defer { reopenedWindow.orderOut(nil) }
    try sendSettingsKey(53, characters: "\u{1b}", ownedWindows: [window, reopenedWindow])
    await settleSettingsHost(host)
    #expect(!reopenedWindow.isVisible)
    #expect(application.keyWindow === window)
    let returnedTriggers = settingsAccessibilityElements(
      in: host, identifier: "settings-dictation-readiness-button"
    )
    try #require(returnedTriggers.count == 1)
    let returnedFocusCue = settingsView(
      withAccessibilityIdentifier: "settings-keyboard-focus-cue-dictation-status", in: host
    )
    #expect(focusedAXTarget() == "readiness-trigger")
    #expect(returnedFocusCue != nil)

    try #require(performSettingsAccessibilityPress(try #require(returnedTriggers.first)))
    await settleSettingsHost(host)
    let outsideWindow = try #require(window.childWindows?.first { $0.isVisible && $0 is NSPanel })
    let content = window.contentLayoutRect.insetBy(dx: 12, dy: 12)
    let corners = [NSPoint(x: content.minX, y: content.minY), NSPoint(x: content.maxX, y: content.minY),
      NSPoint(x: content.minX, y: content.maxY), NSPoint(x: content.maxX, y: content.maxY)]
    let outside = try #require(corners.first {
      !outsideWindow.frame.contains(window.convertPoint(toScreen: $0))
    })
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
      let event = try #require(NSEvent.mouseEvent(
        with: type, location: outside, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0
      ))
      NSApp.sendEvent(event)
    }
    await settleSettingsHost(host)
    #expect(!outsideWindow.isVisible)
  }
}

@Test @MainActor
func DictationSettingsHostedWindowAlignsSidebarAndContainsTrafficLights()
  async throws
{
  let fixture = try await RuntimeFixture(finalText: nil, capsuleEnabled: false)
  let size = NSSize(width: 840, height: 600)
  let host = NSHostingView(
    rootView: SettingsView(runtime: fixture.runtime)
      .environmentObject(fixture.appState)
      .environment(\.dynamicTypeSize, .large)
  )
  let window = NSWindow(
    contentRect: NSRect(origin: .zero, size: size),
    styleMask: [.titled, .resizable, .closable, .fullSizeContentView],
    backing: .buffered,
    defer: false
  )
  window.title = "Settings"
  let toolbar = NSToolbar(identifier: "settings-hosted-inset-sidebar-toolbar")
  window.toolbar = toolbar
  window.toolbarStyle = .unifiedCompact
  window.contentView = host
  window.setContentSize(size)
  window.makeKeyAndOrderFront(nil)
  await settleSettingsHost(host)

  let contentView = try #require(window.contentView)
  let outline = try #require(settingsSidebarTableView(of: host) as? NSOutlineView)
  let sidebar = try #require(settingsSidebarTableView(of: host))
  let sidebarScroll = try #require(settingsScrollViewAncestor(of: sidebar))
  let sidebarSurface = try #require(settingsSidebarSurface(of: host))
  let contentFrame = contentView.convert(contentView.bounds, to: nil)
  let surfaceFrame = sidebarSurface.convert(sidebarSurface.bounds, to: nil)
  let (titlebarFrame, trafficLightFrames) = try settingsTitlebarAndNativeButtons(in: host, window: window)
  #expect(abs(surfaceFrame.minX - contentFrame.minX) <= 1)
  #expect(abs(surfaceFrame.maxY - titlebarFrame.minY) <= 1)
  #expect(abs(surfaceFrame.minY - contentFrame.minY) <= 1)
  #expect(window.titleVisibility == .hidden)
  #expect(window.titlebarSeparatorStyle == .none)
  #expect(window.titlebarAppearsTransparent)

  #expect(trafficLightFrames.allSatisfy { !$0.intersects(surfaceFrame) })

  for destination in SettingsSection.allCases where destination != .models {
    let row = try #require(settingsSidebarRow(destination, in: outline))
    outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    NotificationCenter.default.post(
      name: NSTableView.selectionDidChangeNotification,
      object: outline
    )
    await settleSettingsHost(host)

    #expect(outline.selectedRow == row)
    let currentSurfaceFrame = sidebarSurface.convert(sidebarSurface.bounds, to: nil)
    #expect(approximatelyEqual(currentSurfaceFrame, surfaceFrame))
    let sidebarFrame = sidebar.convert(sidebar.bounds, to: nil)
    #expect(!sidebar.isHidden)
    #expect(!sidebarFrame.isEmpty)
    let (_, currentTrafficLightFrames) = try settingsTitlebarAndNativeButtons(in: host, window: window)
    #expect(currentTrafficLightFrames.allSatisfy { !$0.intersects(sidebarFrame) })

    let detailScroll = try #require(
      settingsHostedScrollViews(of: host).first { $0 !== sidebarScroll }
    )
    let detailFrame = detailScroll.convert(detailScroll.bounds, to: nil)
    #expect(!detailFrame.isEmpty)
    #expect(currentTrafficLightFrames.allSatisfy { !$0.intersects(detailFrame) })
  }

  window.contentView = nil
  window.orderOut(nil)
}

@Test @MainActor
func DictationSettingsHostedSidebarSearchStaysReachableAtMinimumSizes()
  async throws
{
  let fixture = try await RuntimeFixture(finalText: nil, capsuleEnabled: false)
  let sizes = [NSSize(width: 760, height: 520), NSSize(width: 840, height: 600)]
  let dynamicTypeSizes: [DynamicTypeSize] = [.large, .accessibility3]
  var windowIndex = 0

  for size in sizes {
    for dynamicTypeSize in dynamicTypeSizes {
      let host = NSHostingView(
        rootView: SettingsView(runtime: fixture.runtime)
          .environmentObject(fixture.appState)
          .environment(\.dynamicTypeSize, dynamicTypeSize)
      )
      let window = NSWindow(
        contentRect: NSRect(origin: .zero, size: size),
        styleMask: [.titled, .resizable, .closable, .fullSizeContentView],
        backing: .buffered,
        defer: false
      )
      window.toolbar = NSToolbar(
        identifier: "settings-hosted-header-row-\(windowIndex)"
      )
      windowIndex += 1
      window.toolbarStyle = .unifiedCompact
      window.contentView = host
      window.setContentSize(size)
      window.makeKeyAndOrderFront(nil)
      defer {
        window.contentView = nil
        window.orderOut(nil)
      }
      await settleSettingsHost(host)

      let (titlebar, _) = try settingsTitlebarAndNativeButtons(in: host, window: window)
      let sidebarSurface = try #require(settingsSidebarSurface(of: host))
      let sidebarSurfaceFrame = sidebarSurface.convert(sidebarSurface.bounds, to: nil)
      if abs(sidebarSurfaceFrame.width - 56) <= 1 {
        let search = try #require(settingsAccessibilityElements(in: host, identifier: "settings-rail-search").first)
        try #require(performSettingsAccessibilityPress(search))
        await settleSettingsHost(host)
        let searchField = try #require(
          settingsView(withAccessibilityIdentifier: "settings-search-field", in: host) as? NSSearchField
        )
        #expect(searchField.currentEditor() != nil)
        #expect(!titlebar.intersects(searchField.convert(searchField.bounds, to: nil)))
        continue
      }

      let closeButton = try #require(window.standardWindowButton(.closeButton))
      let minimizeButton = try #require(window.standardWindowButton(.miniaturizeButton))
      let trafficLightFrames = [closeButton, minimizeButton].map {
        $0.convert($0.bounds, to: nil)
      }
      let sidebar = try #require(settingsSidebarTableView(of: host) as? NSOutlineView)
      let fleckHeading = try #require(
        settingsView(
          withAccessibilityIdentifier: "settings-sidebar-disclosure-workspace",
          in: sidebar
        )
      )
      let searchField = try #require(
        settingsView(withAccessibilityIdentifier: "settings-search-field", in: host)
          as? NSSearchField
      )
      let fleckHeadingFrame = fleckHeading.convert(fleckHeading.bounds, to: nil)
      let searchFieldFrame = searchField.convert(searchField.bounds, to: nil)
      let pageHeader = try #require(
        settingsView(withAccessibilityIdentifier: "settings-page-header", in: host)
      )
      let pageHeaderFrame = pageHeader.convert(pageHeader.bounds, to: nil)
      let generalRow = try #require(settingsSidebarRow(.editing, in: sidebar))
      let generalRowView = try #require(sidebar.rowView(atRow: generalRow, makeIfNecessary: true))
      let generalRowFrame = generalRowView.convert(generalRowView.bounds, to: nil)
      let trafficLightsBottom = try #require(trafficLightFrames.map(\.minY).min())
      let fleckHeaderTop = fleckHeadingFrame.maxY
      let gapAboveSearch = trafficLightsBottom - searchFieldFrame.maxY
      let gapBelowSearch = searchFieldFrame.minY - fleckHeaderTop
      let fleckHeaders = settingsSidebarDescendants(of: host)
        .filter { $0.accessibilityIdentifier() == "settings-sidebar-disclosure-workspace" }

      #expect(!fleckHeadingFrame.isEmpty)
      #expect(!searchFieldFrame.isEmpty)
      #expect(searchFieldFrame.width > 100)
      #expect(fleckHeading.isDescendant(of: sidebar))
      #expect(fleckHeadingFrame.minY > generalRowFrame.midY)
      #expect(fleckHeaders.count == 1)
      #expect(sidebarSurfaceFrame.contains(searchFieldFrame))
      #expect(searchFieldFrame.maxY <= trafficLightsBottom + 1)
      #expect(searchFieldFrame.minY >= fleckHeaderTop - 1)
      #expect(gapAboveSearch >= 0)
      #expect(gapBelowSearch >= 0)
      #expect(abs(titlebar.minY - searchFieldFrame.maxY - 20) <= 1)
      #expect(abs(trafficLightFrames[0].midY - trafficLightFrames[1].midY) <= 1)
      #expect(trafficLightFrames.allSatisfy { !$0.intersects(fleckHeadingFrame) })
      #expect(trafficLightFrames.allSatisfy { !$0.intersects(searchFieldFrame) })
      #expect(!fleckHeadingFrame.intersects(searchFieldFrame))
      #expect(!searchFieldFrame.intersects(pageHeaderFrame))

      let searchCenter = NSPoint(x: searchFieldFrame.midX, y: searchFieldFrame.midY)
      let searchHit = host.hitTest(searchCenter)
      #expect(searchHit === searchField || searchHit?.isDescendant(of: searchField) == true)

      searchField.stringValue = "definitely-not-a-setting"
      let searchCoordinator = try #require(
        searchField.delegate as? SettingsSearchField.Coordinator
      )
      searchCoordinator.controlTextDidChange(
        Notification(name: NSControl.textDidChangeNotification, object: searchField)
      )
      await settleSettingsHost(host)

      let emptyResults = try #require(
        settingsView(withAccessibilityIdentifier: "settings-search-empty", in: host)
      )
      let emptyResultsFrame = emptyResults.convert(emptyResults.bounds, to: nil)
      #expect(!emptyResultsFrame.isEmpty)
      #expect(!searchFieldFrame.intersects(emptyResultsFrame))
      #expect(emptyResultsFrame.maxY <= searchFieldFrame.minY)
      #expect(sidebarSurfaceFrame.contains(emptyResultsFrame))
      #expect(window.standardWindowButton(.closeButton) === closeButton)
      #expect(window.standardWindowButton(.miniaturizeButton) === minimizeButton)
      #expect(approximatelyEqual(closeButton.convert(closeButton.bounds, to: nil), trafficLightFrames[0]))
      #expect(approximatelyEqual(minimizeButton.convert(minimizeButton.bounds, to: nil), trafficLightFrames[1]))

      searchField.stringValue = ""
      searchCoordinator.controlTextDidChange(
        Notification(name: NSControl.textDidChangeNotification, object: searchField)
      )
      await settleSettingsHost(host)

      #expect(approximatelyEqual(closeButton.convert(closeButton.bounds, to: nil), trafficLightFrames[0]))
      #expect(approximatelyEqual(minimizeButton.convert(minimizeButton.bounds, to: nil), trafficLightFrames[1]))
      for button in [closeButton, minimizeButton] {
        let superview = try #require(button.superview)
        let centerInSuperview = button.convert(
          NSPoint(x: button.bounds.midX, y: button.bounds.midY),
          to: superview
        )
        let hit = superview.hitTest(centerInSuperview)
        #expect(hit === button || hit?.isDescendant(of: button) == true)
      }

      let activeSidebar = try #require(settingsSidebarTableView(of: host) as? NSOutlineView)
      #expect(activeSidebar.isDescendant(of: host))
      let appearanceRow = try #require(settingsSidebarRow(.appearance, in: activeSidebar))
      #expect(window.makeFirstResponder(searchField))
      await settleSettingsHost(host)
      #expect(
        window.firstResponder === searchField
          || window.firstResponder === searchField.currentEditor()
      )
      activeSidebar.selectRowIndexes(IndexSet(integer: appearanceRow), byExtendingSelection: false)
      NotificationCenter.default.post(
        name: NSTableView.selectionDidChangeNotification,
        object: activeSidebar
      )
      await settleSettingsHost(host)

      #expect(activeSidebar.selectedRow == appearanceRow)
      let activeSidebarScroll = try #require(settingsScrollViewAncestor(of: activeSidebar))
      let detailScroll = try #require(
        settingsHostedScrollViews(of: host).first { $0 !== activeSidebarScroll }
      )
      let detailDocument = try #require(detailScroll.documentView)
      let appearanceHeader = try #require(
        settingsView(withAccessibilityIdentifier: "settings-page-header", in: detailDocument)
      )
      let appearanceThemeContent = try #require(
        settingsView(
          withAccessibilityIdentifier: "settings-search-target-appearance-theme",
          in: detailDocument
        )
      )
      let appearanceHeaderFrame = appearanceHeader.convert(appearanceHeader.bounds, to: nil)
      let appearanceThemeFrame = appearanceThemeContent.convert(
        appearanceThemeContent.bounds,
        to: nil
      )
      let detailFrame = detailScroll.convert(detailScroll.bounds, to: nil)
      let searchFieldAfterSwitch = try #require(
        settingsView(withAccessibilityIdentifier: "settings-search-field", in: host)
          as? NSSearchField
      )
      let searchFieldFrameAfterSwitch = searchFieldAfterSwitch.convert(
        searchFieldAfterSwitch.bounds,
        to: nil
      )
      #expect(!appearanceHeaderFrame.isEmpty)
      #expect(appearanceHeader.isDescendant(of: detailDocument))
      #expect(!appearanceThemeFrame.isEmpty)
      #expect(appearanceThemeContent.isDescendant(of: detailDocument))
      #expect(detailFrame.contains(appearanceThemeFrame.center))
      #expect(sidebarSurfaceFrame.contains(searchFieldFrameAfterSwitch))
      #expect(!searchFieldFrameAfterSwitch.intersects(appearanceHeaderFrame))
      #expect(searchFieldAfterSwitch === searchField)
      await settleSettingsHost(host)
      #expect(
        window.firstResponder === searchFieldAfterSwitch
          || window.firstResponder === searchFieldAfterSwitch.currentEditor()
      )

    }
  }
}

@Test
func DictationSettingsChromeBalancesSearchAgainstMeasuredNativeHeaderGeometry() throws {
  for height in [CGFloat(520), 600] {
    let sidebar = NSRect(x: 8, y: 8, width: 220, height: height - 16)
    let search = NSRect(x: 20, y: height - 80, width: 196, height: 28)
    for (headingTop, expectedInset) in [(height - 94.5, CGFloat(15.5)), (height - 92.5, 17.5)] {
      let heading = NSRect(x: 34, y: headingTop - 18, width: 29.5, height: 18)
      let inset = try #require(
        SettingsWindowChromeLayout.trafficLightTopInset(
          sidebarFrame: sidebar,
          searchFrame: search,
          headingFrame: heading,
          buttonHeight: 14
        )
      )
      let buttonBottom = sidebar.maxY - inset - 14
      #expect(buttonBottom - search.maxY == search.minY - heading.maxY)
      #expect(inset >= SettingsWindowChromeLayout.minimumTrafficLightInset)
      #expect(inset == expectedInset)
    }
  }

  #expect(
    SettingsWindowChromeLayout.trafficLightTopInset(
      sidebarFrame: NSRect(x: 8, y: 8, width: 220, height: 504),
      searchFrame: NSRect(x: 20, y: 440, width: 196, height: 28),
      headingFrame: NSRect(x: 34, y: 405.5, width: 29.5, height: 18),
      buttonHeight: 14
    ) == nil
  )
  #expect(
    SettingsWindowChromeLayout.trafficLightTopInset(
      sidebarFrame: NSRect(x: 8, y: 8, width: 220, height: 504),
      searchFrame: .zero,
      headingFrame: .zero,
      buttonHeight: 14
    ) == nil
  )
}

@Test @MainActor
func DictationSettingsTrafficLightsRecoverAfterNativeTitlebarReset() async throws {
  let fixture = try await RuntimeFixture(finalText: nil, capsuleEnabled: false)
  let host = NSHostingView(
    rootView: SettingsView(runtime: fixture.runtime)
      .environmentObject(fixture.appState)
      .environment(\.dynamicTypeSize, .large)
  )
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 840, height: 600),
    styleMask: [.titled, .resizable, .closable, .fullSizeContentView],
    backing: .buffered,
    defer: false
  )
  window.toolbar = NSToolbar(identifier: "settings-native-titlebar-reset-toolbar")
  window.toolbarStyle = .unifiedCompact
  let buttons = [
    window.standardWindowButton(.closeButton),
    window.standardWindowButton(.miniaturizeButton),
  ].compactMap { $0 }
  let nativeOrigins = buttons.map(\.frame.origin)

  window.contentView = host
  window.makeKeyAndOrderFront(nil)
  await settleSettingsHost(host)

  let (titlebar, baselineFrames) = try settingsTitlebarAndNativeButtons(in: host, window: window)

  for (button, origin) in zip(buttons, nativeOrigins) {
    button.setFrameOrigin(origin)
  }
  for _ in 0..<10 { await Task.yield() }

  let (restoredTitlebar, restoredFrames) = try settingsTitlebarAndNativeButtons(in: host, window: window)
  #expect(approximatelyEqual(restoredTitlebar, titlebar))
  #expect(zip(restoredFrames, baselineFrames).allSatisfy { approximatelyEqual($0.0, $0.1) })

  window.contentView = nil
  window.orderOut(nil)
}

@Test @MainActor
func DictationSettingsHostedWindowResetsDetailScrollWhenSwitchingDestinations()
  async throws
{
  let fixture = try await RuntimeFixture(finalText: nil, capsuleEnabled: false)
  let size = NSSize(width: 840, height: 600)
  let host = NSHostingView(
    rootView: SettingsView(runtime: fixture.runtime)
      .environmentObject(fixture.appState)
      .environment(\.dynamicTypeSize, .large)
  )
  let window = NSWindow(
    contentRect: NSRect(origin: .zero, size: size),
    styleMask: [.titled, .resizable, .closable, .fullSizeContentView],
    backing: .buffered,
    defer: false
  )
  window.title = "Settings"
  window.toolbar = NSToolbar(identifier: "settings-hosted-scroll-reset-toolbar")
  window.toolbarStyle = .unifiedCompact
  window.contentView = host
  window.setContentSize(size)
  window.makeKeyAndOrderFront(nil)
  await settleSettingsHost(host)

  let (titlebarFrame, _) = try settingsTitlebarAndNativeButtons(in: host, window: window)
  let outline = try #require(settingsSidebarTableView(of: host) as? NSOutlineView)
  let sidebarTable = try #require(settingsSidebarTableView(of: host))
  let sidebarScroll = try #require(settingsScrollViewAncestor(of: sidebarTable))

  func select(_ destination: SettingsSection) async throws {
    let row = try #require(settingsSidebarRow(destination, in: outline))
    outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    NotificationCenter.default.post(
      name: NSTableView.selectionDidChangeNotification,
      object: outline
    )
    await settleSettingsHost(host)
  }

  try await select(.dictation)
  let initialDetailScroll = try #require(
    settingsHostedScrollViews(of: host).first { $0 !== sidebarScroll }
  )
  let initialDocument = try #require(initialDetailScroll.documentView)
  let initialBounds = initialDetailScroll.contentView.bounds
  let initialDocumentFrame = initialDocument.frame
  #expect(initialDocumentFrame.height > initialBounds.height + 1)

  let maximumOriginY = max(
    initialDocumentFrame.minY,
    initialDocumentFrame.maxY - initialBounds.height
  )
  initialDetailScroll.contentView.scroll(
    to: NSPoint(x: initialBounds.origin.x, y: maximumOriginY)
  )
  initialDetailScroll.reflectScrolledClipView(initialDetailScroll.contentView)
  await settleSettingsHost(host)
  #expect(
    initialDetailScroll.contentView.bounds.origin.y > initialBounds.origin.y + 1
  )

  for destination in SettingsSection.allCases where destination != .models {
    try await select(destination)

    let detailScroll = try #require(
      settingsHostedScrollViews(of: host).first { $0 !== sidebarScroll }
    )
    let detailDocument = try #require(detailScroll.documentView)
    let pageTitle = try #require(
      settingsView(withAccessibilityIdentifier: "settings-page-header", in: detailDocument)
    )
    let pageTitleFrame = pageTitle.convert(pageTitle.bounds, to: nil)
    #expect(!pageTitleFrame.isEmpty)
    let titleInset: CGFloat = destination == .vocabulary ? 28 : 26
    #expect(abs(titlebarFrame.minY - pageTitleFrame.maxY - titleInset) <= 1)
  }

  try await select(.appearance)
  let appearanceScroll = try #require(
    settingsHostedScrollViews(of: host).first { $0 !== sidebarScroll }
  )
  let appearanceDocument = try #require(appearanceScroll.documentView)
  let appearanceTop = appearanceScroll.contentView.bounds.origin
  let appearanceBottom = max(
    appearanceDocument.frame.minY,
    appearanceDocument.frame.maxY - appearanceScroll.contentView.bounds.height
  )
  try #require(appearanceBottom > appearanceTop.y + 1)
  appearanceScroll.contentView.scroll(to: NSPoint(x: appearanceTop.x, y: appearanceBottom))
  appearanceScroll.reflectScrolledClipView(appearanceScroll.contentView)
  await settleSettingsHost(host)
  #expect(appearanceScroll.contentView.bounds.origin.y > appearanceTop.y + 1)

  try await select(.editing)
  #expect(appearanceScroll.window == nil)
  try await select(.appearance)
  let returnedScroll = try #require(
    settingsHostedScrollViews(of: host).first { $0 !== sidebarScroll }
  )
  #expect(abs(returnedScroll.contentView.bounds.origin.y - appearanceTop.y) <= 1)
  let returnedDocument = try #require(returnedScroll.documentView)
  let appearanceTheme = try #require(
    settingsView(withAccessibilityIdentifier: "settings-search-target-appearance-theme", in: returnedDocument)
  )
  #expect(appearanceTheme.window === window)

  window.contentView = nil
  window.orderOut(nil)
}

@Test @MainActor
func DictationSettingsReduceTransparencyKeepsHostedSurfacesDistinctInLightAndDark()
  async throws
{
  for (appearanceName, appearanceLabel) in [
    (NSAppearance.Name.aqua, "light"),
    (.darkAqua, "dark"),
  ] {
    let host = NSHostingView(
      rootView: ZStack {
        Color(nsColor: .windowBackgroundColor)
        HStack(spacing: 24) {
          SettingsSidebarSurface {
            Color.clear
              .frame(width: 180, height: 200)
          }
          .frame(width: 220, height: 260)

          SettingsSectionCard("Card") {
            Color.clear
              .frame(maxWidth: .infinity, minHeight: 200)
          }
          .frame(width: 220)
        }
        .padding(20)
      }
      .environment(\._accessibilityReduceTransparency, true)
      .frame(width: 520, height: 320)
    )
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 520, height: 320),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false
    )
    window.appearance = NSAppearance(named: appearanceName)
    window.contentView = host
    window.orderFront(nil)
    await settleSettingsHost(host)

    let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: image)
    let scaleX = CGFloat(image.pixelsWide) / host.bounds.width
    let scaleY = CGFloat(image.pixelsHigh) / host.bounds.height
    func color(at point: NSPoint) throws -> NSColor {
      let x = min(image.pixelsWide - 1, max(0, Int(point.x * scaleX)))
      let y = min(image.pixelsHigh - 1, max(0, Int(point.y * scaleY)))
      return try #require(image.colorAt(x: x, y: y))
    }

    let rootColor = try color(at: NSPoint(x: 500, y: 160))
    let sidebarColor = try color(at: NSPoint(x: 130, y: 160))
    let cardColor = try color(at: NSPoint(x: 374, y: 160))
    #expect(settingsColorDistance(rootColor, sidebarColor) > 0.01)
    #expect(settingsColorDistance(sidebarColor, cardColor) > 0.01)

    if let captureDirectory = ProcessInfo.processInfo.environment[
      "FLECK_SETTINGS_REDUCE_TRANSPARENCY_CAPTURE_DIR"
    ] {
      let directory = URL(fileURLWithPath: captureDirectory, isDirectory: true)
      try FileManager.default.createDirectory(
        at: directory,
        withIntermediateDirectories: true
      )
      let captureURL = directory.appendingPathComponent(
        "settings-reduce-transparency-" + appearanceLabel + ".png"
      )
      let pngData = try #require(
        image.representation(using: .png, properties: [:])
      )
      try pngData.write(to: captureURL)
    }

    window.contentView = nil
    window.orderOut(nil)
  }
}

@Test @MainActor
func DictationSettingsHostedWindowKeepsChromeAfterSameWindowResize() async throws {
  let fixture = try await RuntimeFixture(finalText: nil, capsuleEnabled: false)
  let host = NSHostingView(
    rootView: SettingsView(runtime: fixture.runtime)
      .environmentObject(fixture.appState)
      .environment(\.dynamicTypeSize, .large)
  )
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 840, height: 600),
    styleMask: [.titled, .resizable, .closable, .fullSizeContentView],
    backing: .buffered,
    defer: false
  )
  window.title = "Settings"
  let toolbar = NSToolbar(identifier: "settings-hosted-resize-toolbar")
  window.toolbar = toolbar
  window.toolbarStyle = .unifiedCompact
  window.contentView = host
  window.setContentSize(NSSize(width: 840, height: 600))
  window.makeKeyAndOrderFront(nil)
  await settleSettingsHost(host)

  for size in [
    NSSize(width: 840, height: 600),
    NSSize(width: 760, height: 520),
    NSSize(width: 840, height: 600),
  ] {
    window.setContentSize(size)
    await settleSettingsHost(host)

    let contentView = try #require(window.contentView)
    let contentFrame = contentView.convert(contentView.bounds, to: nil)
    let layoutRect = window.contentLayoutRect
    let sidebar = try #require(settingsSidebarTableView(of: host))
    let outline = try #require(sidebar as? NSOutlineView)
    let sidebarScroll = try #require(settingsScrollViewAncestor(of: sidebar))
    let sidebarSurface = try #require(settingsSidebarSurface(of: host))
    let sidebarSurfaceFrame = sidebarSurface.convert(sidebarSurface.bounds, to: nil)
    let (titlebarFrame, trafficLightFrames) = try settingsTitlebarAndNativeButtons(in: host, window: window)

    #expect(!contentFrame.isEmpty)
    #expect(!layoutRect.isEmpty)
    #expect(abs(sidebarSurfaceFrame.minX - contentFrame.minX) <= 1)
    #expect(sidebarSurfaceFrame.maxX <= contentFrame.maxX - 8)
    #expect(abs(sidebarSurfaceFrame.maxY - titlebarFrame.minY) <= 1)
    #expect(abs(sidebarSurfaceFrame.minY - contentFrame.minY) <= 1)
    #expect(window.toolbar == nil && !toolbar.isVisible)
    let toolbarItemIdentifiers = toolbar.items.map(\.itemIdentifier)
    #expect(!toolbarItemIdentifiers.contains(.toggleSidebar))
    #expect(!toolbarItemIdentifiers.contains(.sidebarTrackingSeparator))


    let sidebarFrame = sidebar.convert(sidebar.bounds, to: nil)
    #expect(!sidebar.isHidden)
    #expect(!sidebarFrame.isEmpty)
    #expect(layoutRect.contains(sidebarFrame.center))
    #expect(trafficLightFrames.allSatisfy { !$0.intersects(sidebarFrame) })

    let detailScroll = try #require(
      settingsHostedScrollViews(of: host).first { $0 !== sidebarScroll }
    )
    let detailFrame = detailScroll.convert(detailScroll.bounds, to: nil)
    #expect(!detailFrame.isEmpty)
    #expect(layoutRect.contains(detailFrame.center))
    #expect(trafficLightFrames.allSatisfy { !$0.intersects(detailFrame) })

    let detailDocument = try #require(detailScroll.documentView)
    let pageTitle = try #require(
      settingsView(withAccessibilityIdentifier: "settings-page-header", in: detailDocument)
    )
    let pageTitleFrame = pageTitle.convert(pageTitle.bounds, to: nil)
    #expect(!pageTitleFrame.isEmpty)
    #expect(abs(titlebarFrame.minY - pageTitleFrame.maxY - 26) <= 1)
    #expect(outline.numberOfRows > 0)
  }

  window.contentView = nil
  window.orderOut(nil)
}

@MainActor
private func settingsTitlebarAndNativeButtons(
  in host: NSView, window: NSWindow
) throws -> (NSRect, [NSRect]) {
  let titleBar = try #require(settingsView(withAccessibilityIdentifier: "settings-paper-titlebar", in: host))
  let frame = titleBar.convert(titleBar.bounds, to: nil)
  #expect(abs(frame.maxY - host.convert(host.bounds, to: nil).maxY) <= 1)
  #expect(abs(frame.height - 48) <= 1)
  let trafficLights: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
  let buttons = try zip(trafficLights, [CGFloat(24), 44, 64]).map { type, center in
    let button = try #require(window.standardWindowButton(type))
    let buttonFrame = button.convert(button.bounds, to: nil)
    #expect(!button.isHidden && button.isEnabled)
    #expect(frame.contains(buttonFrame))
    #expect(abs(buttonFrame.midX - frame.minX - center) <= 1)
    #expect(abs(frame.maxY - buttonFrame.midY - 23.5) <= 1)
    return buttonFrame
  }
  return (frame, buttons)
}

@MainActor
private func settingsSidebarDescendants(of view: NSView) -> [NSView] {
  view.subviews + view.subviews.flatMap(settingsSidebarDescendants)
}

@MainActor
private func settingsSidebarTableView(of view: NSView) -> NSTableView? {
  settingsSidebarDescendants(of: view).compactMap { $0 as? NSTableView }.first
}

@MainActor
private func settingsNativeSplitViewController(of view: NSView) -> NSSplitViewController? {
  var responder: NSResponder? = view
  while let current = responder {
    if let controller = current as? NSSplitViewController {
      return controller
    }
    responder = current.nextResponder
  }

  for subview in view.subviews {
    if let controller = settingsNativeSplitViewController(of: subview) {
      return controller
    }
  }
  return nil
}

@MainActor
private func settingsSidebarSurface(of view: NSView) -> NSView? {
  if view.accessibilityIdentifier() == "settings-sidebar-surface" {
    return view
  }
  return settingsSidebarDescendants(of: view)
    .first { $0.accessibilityIdentifier() == "settings-sidebar-surface" }
}

@MainActor
private func settingsView(withAccessibilityIdentifier identifier: String, in view: NSView)
  -> NSView?
{
  if ((view as? SettingsSearchProbe.ProbeView)?.probeIdentifier
    ?? view.accessibilityIdentifier()) == identifier
  {
    return view
  }
  return settingsSidebarDescendants(of: view)
    .first {
      (($0 as? SettingsSearchProbe.ProbeView)?.probeIdentifier
        ?? $0.accessibilityIdentifier()) == identifier
    }
}

@Test @MainActor
func SettingsSearchProbeKeepsPrivateIdentityWhenAccessibilityIdentifierChanges() async throws {
  let host = NSHostingView(
    rootView: SettingsSearchProbe(identifier: "private-settings-probe")
      .frame(width: 40, height: 20)
  )
  host.setFrameSize(NSSize(width: 40, height: 20))
  await settleSettingsHost(host)
  let probes = settingsSidebarDescendants(of: host).compactMap {
    $0 as? SettingsSearchProbe.ProbeView
  }
  try #require(probes.count == 1)
  let probe = try #require(probes.first)
  probe.setAccessibilityIdentifier("public-ancestor")
  #expect(probe.accessibilityIdentifier() == "public-ancestor")
  #expect(settingsView(withAccessibilityIdentifier: "private-settings-probe", in: host) === probe)
  #expect(settingsView(withAccessibilityIdentifier: "public-ancestor", in: host) == nil)
}

@MainActor
private func settingsAccessibilityElements(
  in value: Any?, identifier: String, attribute: String = "accessibilityIdentifier"
) -> [NSObject] {
  guard let element = value as? NSObject else { return [] }
  let identifierSelector = NSSelectorFromString(attribute)
  let matchesIdentifier = element.responds(to: identifierSelector)
    && element.perform(identifierSelector)?.takeUnretainedValue() as? String == identifier
  var matches = matchesIdentifier ? [element] : []
  let childrenSelector = NSSelectorFromString("accessibilityChildren")
  let rawChildren = element.responds(to: childrenSelector)
    ? element.perform(childrenSelector)?.takeUnretainedValue() as? [Any] : nil
  for child in NSAccessibility.unignoredChildren(from: rawChildren ?? []) {
    matches.append(contentsOf: settingsAccessibilityElements(
      in: child, identifier: identifier, attribute: attribute
    ))
  }
  return matches
}

@MainActor
private func sendSettingsKey(
  _ keyCode: UInt16,
  characters: String,
  modifierFlags: NSEvent.ModifierFlags = [],
  ownedWindows: [NSWindow],
  queued: Bool = false
) throws {
  let window = try #require(NSApp.keyWindow)
  try #require(ownedWindows.contains { $0 === window })
  for type in [NSEvent.EventType.keyDown, .keyUp] {
    let event = try #require(
      NSEvent.keyEvent(
        with: type,
        location: .zero,
        modifierFlags: modifierFlags,
        timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: window.windowNumber,
        context: nil,
        characters: type == .keyDown ? characters : "",
        charactersIgnoringModifiers: type == .keyDown ? characters : "",
        isARepeat: false,
        keyCode: keyCode
      )
    )
    if queued { NSApp.postEvent(event, atStart: false) }
    else { NSApp.sendEvent(event) }
  }
}

@MainActor
private func postSettingsClick(at point: NSPoint, in window: NSWindow) throws {
  try #require(window.isKeyWindow && NSApp.keyWindow === window)
  let host = try #require(window.contentView)
  try #require(host.convert(host.bounds, to: nil).contains(point))
  for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
    let event = try #require(NSEvent.mouseEvent(
      with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
      pressure: type == .leftMouseDown ? 1 : 0
    ))
    NSApp.postEvent(event, atStart: false)
  }
}

@MainActor
private func settingsAccessibilityValue(_ element: NSObject) -> String? {
  let selector = NSSelectorFromString("accessibilityValue")
  guard element.responds(to: selector) else { return nil }
  return element.perform(selector)?.takeUnretainedValue() as? String
}

@MainActor
private func enableSettingsAccessibility() -> Any? {
  let application = NSApplication.shared
  let attribute = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
  let previousValue = application.accessibilityAttributeValue(attribute)
  application.accessibilitySetValue(true, forAttribute: attribute)
  return previousValue
}

@MainActor
private func restoreSettingsAccessibility(_ value: Any?) {
  NSApplication.shared.accessibilitySetValue(
    value,
    forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
  )
}

@MainActor
func performSettingsAccessibilityPress(_ element: NSObject) -> Bool {
  let selector = NSSelectorFromString("accessibilityPerformPress")
  guard let method = class_getInstanceMethod(type(of: element), selector),
    let typeEncoding = method_getTypeEncoding(method)
  else {
    return false
  }
  let returnType = String(cString: typeEncoding).first
  guard returnType == "B" || returnType == "c" else { return false }
  let press = unsafeBitCast(
    method_getImplementation(method),
    to: (@convention(c) (AnyObject, Selector) -> Bool).self
  )
  if press(element, selector) { return true }
  if let cell = element as? NSCell {
    cell.performClick(nil)
    return true
  }
  return false
}

@MainActor
private func settingsSidebarRow(_ section: SettingsSection, in outline: NSOutlineView) -> Int? {
  if settingsView(withAccessibilityIdentifier: "settings-sidebar-disclosure-workspace", in: outline) != nil {
    let identifier = "settings-sidebar-\(section.rawValue.lowercased())"
    return (0..<outline.numberOfRows).first { row in
      guard let view = outline.view(atColumn: 0, row: row, makeIfNecessary: true) else { return false }
      return settingsView(withAccessibilityIdentifier: identifier, in: view) != nil
    }
  }
  let selectableRows = (0..<outline.numberOfRows).filter { row in
    guard let item = outline.item(atRow: row) else { return false }
    return !(outline.delegate?.outlineView?(outline, isGroupItem: item) ?? false)
  }
  guard let sectionIndex = SettingsSection.allCases.firstIndex(of: section),
    selectableRows.indices.contains(sectionIndex)
  else {
    return nil
  }
  return selectableRows[sectionIndex]
}

@MainActor
private func settingsHostedScrollViews(of view: NSView) -> [NSScrollView] {
  var scrollViews: [NSScrollView] = []
  if let scrollView = view as? NSScrollView {
    scrollViews.append(scrollView)
  }
  for subview in view.subviews {
    scrollViews.append(contentsOf: settingsHostedScrollViews(of: subview))
  }
  return scrollViews
}

@MainActor
private func settingsScrollViewAncestor(of view: NSView) -> NSScrollView? {
  var current = view.superview
  while let candidate = current {
    if let scrollView = candidate as? NSScrollView {
      return scrollView
    }
    current = candidate.superview
  }
  return nil
}

@MainActor
private func settingsSearchProbe(
  _ identifier: String,
  in host: NSView
) -> SettingsSearchProbe.ProbeView? {
  settingsSidebarDescendants(of: host)
    .compactMap { $0 as? SettingsSearchProbe.ProbeView }
    .first { $0.probeIdentifier == identifier }
}

@MainActor
private func settingsAccessibilityAttribute(_ element: NSObject, _ name: String) -> Any? {
  let selector = NSSelectorFromString(name)
  guard element.responds(to: selector) else { return nil }
  return element.perform(selector)?.takeUnretainedValue()
}

@MainActor
private func settingsAccessibilityPercent(
  _ element: NSObject,
  attribute: String = "accessibilityValue"
) -> Double? {
  switch settingsAccessibilityAttribute(element, attribute) {
  case let number as NSNumber:
    let value = number.doubleValue
    return value <= 1 ? value * 100 : value
  case let text as String:
    let number = text
      .replacingOccurrences(of: "\u{00A0}", with: " ")
      .replacingOccurrences(of: "%", with: "")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    return Double(number)
  default:
    return nil
  }
}

@MainActor
private func settingsAccessibilityEnabled(_ element: NSObject?) -> Bool? {
  guard let element else { return nil }
  if let accessibility = element as? NSAccessibilityProtocol {
    return accessibility.isAccessibilityEnabled()
  }
  let selector = NSSelectorFromString("isAccessibilityEnabled")
  guard element.responds(to: selector) else { return nil }
  return (element.value(forKey: "accessibilityEnabled") as? NSNumber)?.boolValue
}

@MainActor
private func settingsAccessibilitySlider(in host: NSView) -> NSObject? {
  let identifier = "settings-scroll-edge-blur-amount"
  let roots = [host, host.window?.contentView].compactMap { $0 }
  for root in roots {
    if let slider = settingsAccessibilityElements(in: root, identifier: identifier).first {
      return slider
    }
  }
  for root in roots {
    let sliders = settingsAccessibilityElements(
      in: root, identifier: "AXSlider", attribute: "accessibilityRole")
    if let labelled = sliders.first(where: {
      settingsAccessibilityAttribute($0, "accessibilityLabel") as? String == "Blur amount"
    }) {
      return labelled
    }
  }
  return nil
}

@MainActor
private func settingsAccessibilityIncrement(_ element: NSObject) -> Bool {
  (element as? NSAccessibilityProtocol)?.accessibilityPerformIncrement() ?? false
}

@MainActor
private func settingsAccessibilityRole(_ element: NSObject) -> String? {
  if let role = (element as? NSAccessibilityProtocol)?.accessibilityRole()?.rawValue {
    return role
  }
  return settingsAccessibilityAttribute(element, "accessibilityRole") as? String
}

@MainActor
private func settingsAccessibilityWindow(_ element: NSObject) -> NSWindow? {
  if let window = (element as? NSAccessibilityProtocol)?.accessibilityWindow() as? NSWindow {
    return window
  }
  return settingsAccessibilityAttribute(element, "accessibilityWindow") as? NSWindow
}

@MainActor
private func settingsAccessibilityFrame(_ element: NSObject) -> NSRect? {
  if let accessibility = element as? NSAccessibilityProtocol {
    let frame = accessibility.accessibilityFrame()
    if !frame.isEmpty { return frame }
  }
  guard element.responds(to: NSSelectorFromString("accessibilityFrame")),
    let value = element.value(forKey: "accessibilityFrame") as? NSValue
  else { return nil }
  let frame = value.rectValue
  return frame.isEmpty ? nil : frame
}

@MainActor
private func settingsAccessibilityChildren(of element: NSObject) -> [Any] {
  if let accessibility = element as? NSAccessibilityProtocol,
    let children = accessibility.accessibilityChildren()
  {
    return children
  }
  let selector = NSSelectorFromString("accessibilityChildren")
  guard element.responds(to: selector) else { return [] }
  return element.perform(selector)?.takeUnretainedValue() as? [Any] ?? []
}

@MainActor
private func settingsAccessibilitySlider(
  owningWindow window: NSWindow,
  amountRow: NSView,
  in host: NSView
) -> NSObject? {
  let rowScreenFrame = window.convertToScreen(amountRow.convert(amountRow.bounds, to: nil))
  var visited: Set<ObjectIdentifier> = []
  var matches: [NSObject] = []

  func walk(_ element: NSObject) {
    guard matches.count < 2, visited.insert(ObjectIdentifier(element)).inserted else { return }
    if settingsAccessibilityRole(element) == "AXSlider",
      settingsAccessibilityWindow(element) === window,
      let frame = settingsAccessibilityFrame(element),
      rowScreenFrame.contains(frame)
    {
      matches.append(element)
    }
    for child in NSAccessibility.unignoredChildren(
      from: settingsAccessibilityChildren(of: element)
    ) {
      if let child = child as? NSObject {
        walk(child)
      }
    }
  }

  walk(host)
  return matches.count == 1 ? matches[0] : nil
}

@MainActor
private func settingsScrollEdgeBlurReadinessWait(
  in host: NSView,
  until condition: () -> Bool
) async {
  let clock = ContinuousClock()
  let deadline = clock.now.advanced(by: .seconds(1))
  while clock.now < deadline {
    host.layoutSubtreeIfNeeded()
    if condition() { return }
    try? await Task.sleep(for: .milliseconds(20))
  }
}

@MainActor
private func settingsCapture(_ view: NSView, named name: String, in directory: String) throws {
  let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
  view.cacheDisplay(in: view.bounds, to: bitmap)
  try #require(bitmap.representation(using: .png, properties: [:])).write(
    to: URL(fileURLWithPath: directory).appendingPathComponent(name)
  )
}

private extension NSRect {
  var center: NSPoint {
    NSPoint(x: midX, y: midY)
  }
}

private func approximatelyEqual(_ lhs: NSRect, _ rhs: NSRect, tolerance: CGFloat = 1) -> Bool {
  abs(lhs.minX - rhs.minX) <= tolerance
    && abs(lhs.minY - rhs.minY) <= tolerance
    && abs(lhs.width - rhs.width) <= tolerance
    && abs(lhs.height - rhs.height) <= tolerance
}

private func settingsColorDistance(_ lhs: NSColor, _ rhs: NSColor) -> CGFloat {
  guard let lhs = lhs.usingColorSpace(.sRGB), let rhs = rhs.usingColorSpace(.sRGB) else {
    return 0
  }
  let red = lhs.redComponent - rhs.redComponent
  let green = lhs.greenComponent - rhs.greenComponent
  let blue = lhs.blueComponent - rhs.blueComponent
  return (red * red + green * green + blue * blue).squareRoot()
}

@Test func DictationSettingsSeparatesVocabularyAndOnlySurfacesAvailabilityProblems() throws {
  let repository = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let source = try String(
    contentsOf: repository.appendingPathComponent("Sources/FleckApp/SettingsView.swift"),
    encoding: .utf8
  )

  #expect(source.contains("case vocabulary = \"Vocabulary\""))
  #expect(source.contains("case .vocabulary:"))
  #expect(source.contains("PersonalDictionarySettingsSection("))
  #expect(source.contains("private var availabilityIssues"))
  #expect(source.contains(".filter { !$0.available }"))
  #expect(source.contains("isReady ? \"Ready\" : \"Needs attention\""))
  #expect(!source.contains("Section(\"Availability\")"))

  let dictationStart = try #require(source.range(of: "private var dictation:"))
  let vocabularyStart = try #require(
    source.range(of: "private var vocabulary:", range: dictationStart.upperBound..<source.endIndex)
  )
  let dictationSource = source[dictationStart.lowerBound..<vocabularyStart.lowerBound]
  #expect(!dictationSource.contains("PersonalDictionarySettingsSection"))
}

@Test func SettingsSearchConnectsGlobalResultsToExistingControlAnchors() throws {
  let repository = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let settings = try String(
    contentsOf: repository.appendingPathComponent("Sources/FleckApp/SettingsView.swift"),
    encoding: .utf8
  )
  let appearance = try String(
    contentsOf: repository.appendingPathComponent("Sources/FleckApp/SettingsAppearancePane.swift"),
    encoding: .utf8
  )
  let agents = try String(
    contentsOf: repository.appendingPathComponent("Sources/FleckApp/AgentSettingsView.swift"),
    encoding: .utf8
  )
  let about = try String(
    contentsOf: repository.appendingPathComponent("Sources/FleckApp/AboutSettingsView.swift"),
    encoding: .utf8
  )

  #expect(settings.contains("SettingsSearchField("))
  #expect(settings.contains("SettingsSearchResultsView("))
  #expect(settings.contains("@State private var search = SettingsSearchQuery()"))
  #expect(settings.contains("let next = SettingsSearchQuery(searchInput.text)"))
  #expect(settings.contains("search = next"))
  #expect(settings.contains("highlightedSearchTarget = next.results.first(where: isSearchResultAvailable)?.target"))
  #expect(settings.contains("search.results"))
  #expect(settings.contains("onSubmit: submitHighlightedSearchResult"))
  #expect(settings.contains("searchRequest = SettingsSearchRequest(target: result.target, anchor: anchor)"))
  #expect(settings.contains("if result.destination == .models"))
  #expect(settings.contains("if selectedSection == .models"))
  #expect(settings.contains("private func openModelsFromSettingsNavigation()"))
  #expect(settings.contains("showSettingsSection(.models)"))
  #expect(settings.contains("ModelsBrowserView("))
  #expect(!settings.contains("openWindow(id: ModelLibraryLayout.windowIdentifier)"))
  #expect(!settings.contains("private var modelLibraryDestination: some View"))
  #expect(settings.contains(".settingsSearchAnchor(.dictationStatus, request: searchRequest)"))
  #expect(settings.contains("isReadinessPopoverPresented = result.target == .dictationStatus"))
  #expect(settings.contains("proxy.scrollTo(pageScrollAnchor, anchor: .center)"))
  let vocabularyPage = try String(
    contentsOf: repository.appendingPathComponent("Sources/FleckApp/VocabularySettingsPage.swift"),
    encoding: .utf8
  )
  #expect(settings.contains("if searchRequest.anchor.usesVocabularyFocusLifecycle"))
  #expect(settings.contains("let request = section == selectedSection ? searchRequest : nil"))
  #expect(settings.contains(".environment(\\.settingsSearchRequest, request)"))
  #expect(appearance.contains(".settingsSearchAnchor(.appearanceTheme, request: searchRequest)"))
  #expect(settings.contains(".settingsSearchAnchor(.dictationPrivacy, request: searchRequest)"))
  #expect(vocabularyPage.contains("text(SettingsSection.vocabulary.title"))
  #expect(vocabularyPage.contains(".background(SettingsPageHeaderProbe())"))
  #expect(vocabularyPage.contains(".settingsSearchAnchor(.section(.vocabulary), request: visibleSearchRequest)"))

  let sharedHeaderStart = try #require(settings.range(of: "struct SettingsPageHeader: View"))
  let sharedHeaderEnd = try #require(
    settings.range(
      of: "struct SettingsSectionCard<Content: View>",
      range: sharedHeaderStart.upperBound..<settings.endIndex
    )
  )
  let sharedHeaderSource = settings[sharedHeaderStart.lowerBound..<sharedHeaderEnd.lowerBound]
  #expect(
    sharedHeaderSource.components(
      separatedBy: ".settingsSearchAnchor(.section(section), request: searchRequest)"
    ).count == 2
  )
  #expect(
    settings.range(
      of: #"if section == \.vocabulary \{[\s\S]*?\} else \{\s*VStack\(alignment: \.leading, spacing: sectionSpacing\) \{\s*if section != \.agents\s*\{\s*SettingsPageHeader\(\s*section: section,\s*searchRequest: request,\s*accessory: section == selectedSection \? settingsHeaderAccessory : nil\s*\)\s*\}"#,
      options: .regularExpression
    ) != nil
  )
  #expect(
    settings.range(
      of: #"private var settingsHeaderAccessory: AnyView\? \{\s*#if FLECK_APPLE_DICTATION_ONLY\s*nil\s*#else\s*selectedSection == \.dictation \? AnyView\(dictationReadinessButton\) : nil\s*#endif\s*\}"#,
      options: .regularExpression
    ) != nil
  )
  #expect(!settings.contains("vocabularyFilter"))
  #expect(vocabularyPage.contains(".settingsSearchAnchor(.vocabularySort, request: visibleSearchRequest)"))
  #expect(vocabularyPage.contains(".settingsSearchAnchor(transferSearchTarget, request: visibleSearchRequest)"))
  #expect(settings.contains("searchRequest: $searchRequest"))
  #expect(settings.contains("pageScrollReadyRequestID: vocabularyPageScrollRequestID"))
  #expect(settings.contains(".settingsSearchAnchor(.generalAgentUpdateBanners, request: searchRequest)"))
  #expect(settings.contains(".settingsSearchAnchor(.generalAgentPrivacy, request: searchRequest)"))
  #expect(!agents.contains(".agentsActivity"))
  #expect(!agents.contains(".agentsAccess"))
  #expect(about.contains(".settingsSearchAnchor(.aboutMetadata, request: searchRequest)"))
  #expect(about.contains("isMetadataExpanded = true"))
}

@Test @MainActor func DictationSettingsPendingRouteIsDurableAndConsumedOnce() async throws {
  let fixture = try await RuntimeFixture(finalText: nil, capsuleEnabled: false)
  let startingRevision = fixture.runtime.settingsRouteRevision
  fixture.runtime.requestSettings(.dictation)
  #expect(fixture.runtime.pendingSettingsSection == .dictation)
  #expect(fixture.runtime.settingsRouteRevision == startingRevision &+ 1)
  #expect(fixture.runtime.consumePendingSettingsSection() == .dictation)
  #expect(fixture.runtime.consumePendingSettingsSection() == nil)
  #expect(fixture.runtime.settingsRouteRevision == startingRevision &+ 1)
  fixture.runtime.requestSettings(.dictation)
  #expect(fixture.runtime.settingsRouteRevision == startingRevision &+ 2)
  #expect(fixture.runtime.consumePendingSettingsSection() == .dictation)
}

@Test @MainActor func DictationSettingsBridgeLifecycleOpensOnceAndSettingsViewConsumesRoute()
  async throws
{
  let fixture = try await RuntimeFixture(finalText: nil, capsuleEnabled: false)
  var openSettingsCalls = 0

  fixture.runtime.requestSettings(.dictation)
  #expect(fixture.runtime.pendingSettingsSection == .dictation)
  #expect(openSettingsCalls == 0)

  let bridge = DictationSettingsEnvironmentBridge(
    runtime: fixture.runtime,
    openSettingsAction: { openSettingsCalls += 1 }
  ) {
    Text("Resident bridge")
  }
  let bridgeHost = NSHostingView(rootView: bridge)
  let bridgeWindow = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 120, height: 40),
    styleMask: [.borderless],
    backing: .buffered,
    defer: false
  )
  bridgeWindow.contentView = bridgeHost
  bridgeWindow.makeKeyAndOrderFront(nil)
  await settleSettingsHost(bridgeHost)

  #expect(openSettingsCalls == 1)
  #expect(fixture.runtime.pendingSettingsSection == .dictation)

  let settingsHost = NSHostingView(
    rootView: SettingsView(runtime: fixture.runtime)
      .environmentObject(fixture.appState)
  )
  let settingsWindow = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 640, height: 520),
    styleMask: [.titled],
    backing: .buffered,
    defer: false
  )
  settingsWindow.contentView = settingsHost
  settingsWindow.makeKeyAndOrderFront(nil)
  await settleSettingsHost(settingsHost)

  #expect(fixture.runtime.pendingSettingsSection == nil)
  #expect(openSettingsCalls == 1)

  settingsWindow.contentView = nil
  settingsWindow.orderOut(nil)
  bridgeWindow.contentView = nil
  bridgeWindow.orderOut(nil)
}

@MainActor
private func settleSettingsHost(_ view: NSView) async {
  for _ in 0..<40 {
    view.layoutSubtreeIfNeeded()
    await Task.yield()
  }
}

@MainActor
private struct SettingsTestApplicationActivationState {
  private let activationPolicy: NSApplication.ActivationPolicy
  private let wasActive: Bool

  init(_ application: NSApplication) {
    activationPolicy = application.activationPolicy()
    wasActive = application.isActive
  }

  func restore(_ application: NSApplication) async {
    defer {
      #expect(application.activationPolicy() == activationPolicy)
      #expect(application.isActive == wasActive)
    }

    if application.activationPolicy() != activationPolicy {
      Issue.record("NSApp's activation policy changed during the test; host policy was not reset")
      return
    }

    if wasActive && !application.isActive {
      application.activate(ignoringOtherApps: true)
      guard
        await waitForSettingsAppKitState(condition: {
          application.activationPolicy() == activationPolicy && application.isActive
        })
      else {
        Issue.record("Failed to restore NSApp's active state")
        return
      }
    }
  }
}

@MainActor
private func withSettingsTestApplicationActivationState(
  _ application: NSApplication,
  operation: @MainActor () async throws -> Void
) async throws {
  try requireSettingsTestApplicationBaseline(application)
  let activationState = SettingsTestApplicationActivationState(application)
  do {
    try await operation()
    await Task { @MainActor in
      await activationState.restore(application)
    }.value
  } catch {
    await Task { @MainActor in
      await activationState.restore(application)
    }.value
    throw error
  }
}

@MainActor
private func requireSettingsTestApplicationBaseline(_ application: NSApplication) throws {
  try #require(
    application.activationPolicy() == .regular,
    "Expected the test host's declared .regular activation policy"
  )
  try #require(application.isActive, "Expected the test host's active application baseline")
}

@MainActor
private func activateSettingsTestApplication(
  _ application: NSApplication,
  keyWindow: NSWindow
) async -> Bool {
  guard application.activationPolicy() == .regular else { return false }
  application.activate(ignoringOtherApps: true)
  return await waitForSettingsAppKitState {
    application.isActive && application.keyWindow === keyWindow && keyWindow.isKeyWindow
  }
}

@MainActor
private func waitForSettingsAppKitState(
  timeout: TimeInterval = 2,
  condition: @MainActor () -> Bool
) async -> Bool {
  let clock = ContinuousClock()
  let deadline = clock.now.advanced(by: .milliseconds(Int64(timeout * 1_000)))
  while true {
    guard !Task.isCancelled else { return false }
    if condition() { return true }
    let remaining = clock.now.duration(to: deadline)
    guard remaining > .zero else { return false }
    do {
      try await Task.sleep(for: min(.milliseconds(10), remaining))
    } catch {
      return false
    }
  }
}

@Test @MainActor func DictationRuntimeUpdatesRailAccentWithoutRewritingPreference() async throws {
  let fixture = try await RuntimeFixture(finalText: "saved", capsuleEnabled: true)
  await fixture.runtime.awaitStartupAssessment()

  let legacyAccentHex = "#E64A19"
  fixture.appState.updatePreferences {
    $0.accentHex = legacyAccentHex
    $0.colorTheme = .capy
  }
  fixture.runtime.preferencesDidChange()

  #expect(
    fixture.runtime.capsuleController.presentationModel.colors.accentHex
      == fixture.appState.themeSnapshot.palette[.accent]
  )
  #expect(fixture.appState.preferences.accentHex == legacyAccentHex)
}

@Test @MainActor func DictationRuntimeMapsTheRealSaveBoundaryToSaving() {
  let id = UUID(uuidString: "7EF3CE15-48DD-42E2-9A58-4F0C0A5A0783")!
  let event = DictationCoordinatorEvent(
    phase: .routing,
    terminal: nil,
    context: DictationCoordinatorContext(
      sessionID: id,
      mode: .smartCapture,
      pipelineStage: .save,
      cleanupOutcome: .cleaned,
      failureStage: nil
    )
  )

  let context = DictationRuntime.capsuleContext(for: event)
  #expect(context.status == .saving)
  #expect(context.status.presentation.visibleText == "Saving")
  #expect(context.pipelineStage == .save)
}

@MainActor
private final class RuntimeSystemEventSpy: DictationSystemEventObserving {
  private var handler: (@MainActor @Sendable (DictationSystemEvent) -> Void)?
  private(set) var stopCount = 0

  func start(_ handler: @escaping @MainActor @Sendable (DictationSystemEvent) -> Void) {
    self.handler = handler
  }

  func stop() {
    stopCount += 1
    handler = nil
  }

  func emit(_ event: DictationSystemEvent) {
    handler?(event)
  }
}

@Test(arguments: [DictationSystemEvent.willSleep, .audioInputInterrupted]) @MainActor
func DictationRuntimeSystemInterruptionFinishesAToolbarStartedCapture(
  event: DictationSystemEvent
) async throws {
  let fixture = try await RuntimeFixture(finalText: "saved")
  await fixture.runtime.awaitStartupAssessment()
  let finishGate = DictationTestGate()
  fixture.engine.finishGate = finishGate

  await fixture.runtime.toggle()
  #expect(await waitForRuntimeCondition {
    if case .listening = fixture.runtime.phase { return true }
    return false
  })
  #expect(fixture.runtime.shortcutController.activeOwnership == nil)

  fixture.systemEvents.emit(event)

  #expect(await waitForRuntimeCondition { fixture.engine.finishCount == 1 })
  #expect(fixture.engine.cancelCount == 0)
  #expect(fixture.engine.releaseCount == 0)
  await finishGate.open()
  #expect(await waitForRuntimeCondition {
    if case .saved = fixture.runtime.phase { return true }
    return false
  })
  #expect(fixture.engine.finishCount == 1)
  #expect(fixture.engine.cancelCount == 1)
  #expect(fixture.engine.releaseCount == 1)
}

@Test @MainActor func DictationRuntimeSystemInterruptionLeavesShortcutOwnedCapturesToTheShortcut()
  async throws
{
  let fixture = try await RuntimeFixture(finalText: "saved")
  await fixture.runtime.awaitStartupAssessment()

  #expect(fixture.runtime.shortcutController.startPointerHandsFree())
  #expect(await waitForRuntimeCondition {
    if case .listening = fixture.runtime.phase { return true }
    return false
  })

  fixture.systemEvents.emit(.audioInputInterrupted)
  for _ in 0..<50 { await Task.yield() }

  #expect(fixture.engine.finishCount == 0)
  await fixture.runtime.shortcutController.cancelOwnedSession()
  await fixture.runtime.shortcutController.waitForTerminalObservation()
}

@Test @MainActor func DictationRuntimePointerStartPublishesOwnerContextImmediately() async throws {
  let fixture = try await RuntimeFixture(finalText: "saved", capsuleEnabled: true)
  await fixture.runtime.awaitStartupAssessment()

  #expect(fixture.runtime.shortcutController.startPointerHandsFree())
  for _ in 0..<100 {
    if fixture.runtime.capsuleController.currentContext.sessionID != nil { break }
    await Task.yield()
  }

  let context = fixture.runtime.capsuleController.currentContext
  #expect(context.status == .arming || context.status == .listening)
  #expect(context.sessionID != nil)
  #expect(context.trigger == .pointer)
  #expect(context.mode == .smartCapture)
  #expect(context.isHandsFree)

  await fixture.runtime.shortcutController.cancelOwnedSession()
  await fixture.runtime.shortcutController.waitForTerminalObservation()
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
}

@Test @MainActor func DictationRuntimeActionBearingFailureDoesNotScheduleReturnTimer() async throws {
  let sleeper = RuntimeCapsuleSleeper()
  let saver = RuntimeSaving(error: DictationFailure.saveFailed)
  let fixture = try await RuntimeFixture(
    finalText: "saved",
    capsuleEnabled: true,
    saving: saver,
    capsuleSleeper: { duration in await sleeper.sleep(duration) }
  )
  await fixture.runtime.awaitStartupAssessment()

  await fixture.runtime.toggle()
  await fixture.runtime.toggle()
  for _ in 0..<100 {
    if fixture.runtime.phase == .failed("Unable to save dictation.") { break }
    await Task.yield()
  }

  #expect(fixture.runtime.phase == .failed("Unable to save dictation."))
  #expect(fixture.runtime.recoveryAction == .openHistory)
  #expect(await sleeper.requestedDurations.isEmpty)
  await fixture.runtime.shortcutController.waitForTerminalObservation()
  #expect(fixture.runtime.currentCapsuleStatus == .failed("Unable to save dictation."))
  let error = try #require(fixture.runtime.capsuleController.errorPresentationModel.presentation)
  #expect(error.kind == .save)
  #expect(error.actionTitle == "Copy")
  #expect(fixture.runtime.recoveryCommand.title == "Open Dictation History")
  await fixture.runtime.cancel()
}

@Test @MainActor func DictationRuntimeNoSpeechReturnsToStandbyAfterTheFailureInterval()
  async throws
{
  let sleeper = RuntimeCapsuleSleeper()
  let fixture = try await RuntimeFixture(
    finalText: nil,
    capsuleEnabled: true,
    capsuleSleeper: { duration in await sleeper.sleep(duration) }
  )
  let controller = fixture.runtime.capsuleController
  controller.setReduceMotionOverrideForTesting(false)
  await fixture.runtime.awaitStartupAssessment()

  await fixture.runtime.toggle()
  await fixture.runtime.toggle()
  #expect(await waitForRuntimeCondition {
    fixture.runtime.currentCapsuleStatus == .noSpeech
  })
  try #require(await sleeper.waitForRegisteredContinuation())
  let returnTask = try #require(fixture.runtime.capsuleReturnTaskForTesting())
  let requestedDurations = await sleeper.requestedDurations
  #expect(requestedDurations == [DictationRuntime.failureCapsuleDuration])
  let context = controller.currentContext
  #expect(context.status == .noSpeech)
  #expect(controller.errorPresentationModel.presentation?.kind == .noSpeech)
  #expect(controller.errorPresentationModel.presentation?.actionTitle == "Try again")
  #expect(controller.presentationModel.action == nil)
  #expect(FleckRailAccessibility.actions(for: context) == [.dismiss])

  await sleeper.resumeAll()
  await returnTask.value
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(controller.currentContext.status == .idle)
  if let returning = controller.errorPresentationModel.presentation {
    #expect(returning.target == .standby)
    #expect(returning.sessionID == nil)
  }
  #expect(await waitForRuntimeCondition { controller.errorPresentationModel.presentation == nil })
  #expect(controller.fleckPillModel.state == .standby)
  #expect(controller.presentationModel.action == nil)
  #expect(controller.panel.isVisible)
  #expect(await sleeper.requestedDurations == requestedDurations)
  await fixture.runtime.shutdown()
}

@Test @MainActor func DictationRuntimeRefreshesPaperPermissionActionWhenReturningFromSettings() async throws {
  func availability(
    microphone: DictationPermissionStatus,
    speech: DictationPermissionStatus
  ) -> DictationAvailability {
    .evaluate(.init(
      osMajorVersion: 26,
      architecture: .appleSilicon,
      microphonePermission: microphone,
      speechPermission: speech,
      appleOnDeviceRecognitionSupported: true,
      enhancedModelReady: false,
      foundationModelAvailable: true
    ))
  }

  let permissions = RuntimeAvailabilityBox(availability(microphone: .denied, speech: .denied))
  let fixture = try await RuntimeFixture(
    finalText: nil, capsuleEnabled: true, availabilityProvider: { permissions.value }
  )
  fixture.runtime.capsuleController.setReduceMotionOverrideForTesting(true)
  await fixture.runtime.awaitStartupAssessment()
  await fixture.runtime.toggle()
  let model = fixture.runtime.capsuleController.errorPresentationModel
  #expect(model.presentation?.kind == .microphone)

  permissions.value = availability(microphone: .authorized, speech: .denied)
  fixture.runtime.applicationDidBecomeActive()
  #expect(model.presentation?.kind == .speechRecognition)

  permissions.value = availability(microphone: .authorized, speech: .authorized)
  fixture.runtime.applicationDidBecomeActive()
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(model.presentation == nil)
  #expect(fixture.provider.requestCount == 0)
  await fixture.runtime.shutdown()
}

@Test(arguments: [true, false]) @MainActor
func DictationRuntimeRefreshesChangedCapturePermissionOnceAfterSaveAndBeforeEveryCapture(
  revokesMicrophone: Bool
) async throws {
  func availability(
    microphone: DictationPermissionStatus = .authorized,
    speech: DictationPermissionStatus = .authorized
  ) -> DictationAvailability {
    .evaluate(.init(
      osMajorVersion: 26,
      architecture: .appleSilicon,
      microphonePermission: microphone,
      speechPermission: speech,
      appleOnDeviceRecognitionSupported: true,
      enhancedModelReady: false,
      foundationModelAvailable: true
    ))
  }

  let granted = availability()
  let denied = revokesMicrophone
    ? availability(microphone: .denied)
    : availability(speech: .denied)
  let deniedCopy = try #require(denied.standardFailureCopy)
  let permissions = RuntimeAvailabilityBox(granted)
  var queryCount = 0
  var queryCountAtCompletion: Int?
  var revokesAtCompletion = true
  let fixture = try await RuntimeFixture(
    finalText: "saved",
    capsuleEnabled: true,
    availabilityProvider: {
      queryCount += 1
      return permissions.value
    }
  )
  await fixture.runtime.awaitStartupAssessment()
  let completion = fixture.runtime.savedDestinations.sink { _ in
    if revokesAtCompletion { permissions.value = denied }
    queryCountAtCompletion = queryCount
  }
  defer { completion.cancel() }

  await fixture.runtime.toggle()
  #expect(fixture.runtime.currentCapsuleStatus == .listening)
  await fixture.runtime.toggle()
  await fixture.runtime.waitForTerminalSynchronization()

  let firstCompletion = try #require(queryCountAtCompletion)
  #expect(queryCount - firstCompletion == 1)
  #expect(!fixture.runtime.availability.standardAvailable)
  #expect(fixture.runtime.currentCapsuleStatus == .idle)

  await fixture.runtime.toggle()
  #expect(fixture.runtime.currentCapsuleStatus == .failed(deniedCopy))
  #expect(fixture.provider.requestCount == 1)

  permissions.value = granted
  revokesAtCompletion = false
  queryCountAtCompletion = nil
  await fixture.runtime.toggle()
  #expect(fixture.runtime.currentCapsuleStatus == .listening)
  #expect(fixture.provider.requestCount == 2)
  await fixture.runtime.toggle()
  await fixture.runtime.waitForTerminalSynchronization()

  let secondCompletion = try #require(queryCountAtCompletion)
  #expect(queryCount - secondCompletion == 1)
  #expect(fixture.runtime.availability.standardAvailable)
  #expect(fixture.runtime.currentCapsuleStatus == .idle)

  permissions.value = denied
  await fixture.runtime.toggle()
  #expect(fixture.runtime.currentCapsuleStatus == .failed(deniedCopy))
  #expect(fixture.provider.requestCount == 2)
  await fixture.runtime.shutdown()
}

@Test @MainActor
func DictationRuntimeRecoversModifierAfterInputMonitoringIsRevokedWhileRunning() async throws {
  let fixture = try await RuntimeFixture(finalText: nil, capsuleEnabled: true)
  let runtime = try #require(fixture.runtime)
  await runtime.awaitStartupAssessment()
  await runtime.shortcutController.drainEvents()
  #expect(runtime.actualModifier == .rightOption)

  fixture.monitor.accessGranted = false
  fixture.monitor.publish(.unauthorized)
  await runtime.shortcutController.drainEvents()
  fixture.appState.updatePreferences { $0.dictationModifierKey = .leftOption }
  runtime.preferencesDidChange()
  #expect(runtime.modifierMonitorState == .unauthorized)
  #expect(runtime.actualModifier == nil)

  fixture.monitor.accessGranted = true
  runtime.applicationDidBecomeActive()
  await runtime.shortcutController.drainEvents()
  #expect(runtime.modifierMonitorState == .running)
  #expect(runtime.actualModifier == .leftOption)

  fixture.monitor.accessGranted = false
  fixture.monitor.publish(.unauthorized)
  await runtime.shortcutController.drainEvents()
  #expect(runtime.actualModifier == nil)

  fixture.monitor.accessGranted = true
  #expect(await runtime.retryModifierMonitoring())
  #expect(runtime.actualModifier == .leftOption)

  fixture.monitor.emit(.pressed(.leftOption))
  await runtime.shortcutController.drainEvents()
  let listening = await waitForRuntimeCondition { runtime.currentCapsuleStatus == .listening }
  #expect(listening)
  #expect(runtime.shortcutController.activeOwnership?.trigger == .hold)
  await runtime.cancel()
  fixture.monitor.emit(.released(.leftOption))
  await runtime.shortcutController.drainEvents()
  await runtime.shortcutController.waitForTerminalObservation()
  await runtime.shutdown()
}

@Test(arguments: [false, true]) @MainActor
func DictationRuntimeAppliesPostSavePermissionReadUnlessSuperseded(superseded: Bool)
  async throws
{
  func availability(microphone: DictationPermissionStatus) -> DictationAvailability {
    .evaluate(.init(
      osMajorVersion: 26,
      architecture: .appleSilicon,
      microphonePermission: microphone,
      speechPermission: .authorized,
      appleOnDeviceRecognitionSupported: true,
      enhancedModelReady: false,
      foundationModelAvailable: true
    ))
  }

  let permissions = RuntimeAvailabilityBox(availability(microphone: .authorized))
  let read = DictationTestGate()
  var reading = false
  var queryCount = 0
  let fixture = try await RuntimeFixture(
    finalText: "saved",
    capsuleEnabled: true,
    availabilityProvider: {
      queryCount += 1
      return permissions.value
    },
    readPermissionStatuses: {
      reading = true
      await read.wait()
      return .init(microphone: superseded ? .authorized : .denied, speech: .authorized)
    }
  )
  await fixture.runtime.awaitStartupAssessment()
  await fixture.runtime.toggle()
  await fixture.runtime.toggle()
  let started = await waitForRuntimeCondition { reading }
  #expect(started)

  permissions.value = availability(microphone: .denied)
  if superseded {
    fixture.runtime.applicationDidBecomeActive()
    permissions.value = availability(microphone: .authorized)
  }
  let countBeforeResume = queryCount
  await read.open()
  await fixture.runtime.waitForTerminalSynchronization()

  #expect(queryCount == countBeforeResume + (superseded ? 0 : 1))
  #expect(fixture.runtime.availability.microphonePermission == .denied)
  await fixture.runtime.shutdown()
}

@Test @MainActor func DictationRuntimeUsesSuppliedPermissionStatusesWithoutPolling() {
  var microphoneReads = 0
  var speechReads = 0
  let permissions = DictationPermissionController(
    microphoneStatus: {
      microphoneReads += 1
      return .authorized
    },
    speechStatus: {
      speechReads += 1
      return .authorized
    },
    requestMicrophone: { false },
    requestSpeech: { false }
  )

  let availability = DictationAvailability.current(
    permissions: permissions,
    enhancedModelReady: false,
    usesCleanupRules: true,
    permissionStatuses: .init(microphone: .denied, speech: .restricted)
  )

  #expect(microphoneReads == 0)
  #expect(speechReads == 0)
  #expect(availability.microphonePermission == .denied)
  #expect(availability.speechPermission == .restricted)
}

@Test @MainActor func DictationRuntimeNoSpeechReturnTimerCannotEndANewerNoSpeechResult()
  async throws
{
  let sleeper = RuntimeCapsuleSleeper()
  let fixture = try await RuntimeFixture(
    finalText: nil,
    capsuleEnabled: true,
    capsuleSleeper: { duration in await sleeper.sleep(duration) }
  )
  let controller = fixture.runtime.capsuleController
  await fixture.runtime.awaitStartupAssessment()

  await fixture.runtime.toggle()
  await fixture.runtime.toggle()
  #expect(await waitForRuntimeCondition {
    fixture.runtime.currentCapsuleStatus == .noSpeech
  })
  let firstSessionID = try #require(controller.currentContext.sessionID)
  try #require(await sleeper.waitForRegisteredContinuation())
  let staleReturnTask = try #require(
    fixture.runtime.capsuleReturnTaskForTesting()
  )
  let firstDurations = await sleeper.requestedDurations
  #expect(firstDurations == [DictationRuntime.failureCapsuleDuration])

  await fixture.runtime.toggle()
  await fixture.runtime.toggle()
  #expect(await waitForRuntimeCondition {
    fixture.runtime.currentCapsuleStatus == .noSpeech
      && controller.currentContext.sessionID != firstSessionID
  })
  let secondSessionID = try #require(controller.currentContext.sessionID)
  #expect(secondSessionID != firstSessionID)
  try #require(await sleeper.waitForRegisteredContinuation(count: 2))
  let secondReturnTask = try #require(
    fixture.runtime.capsuleReturnTaskForTesting()
  )
  let secondDurations = await sleeper.requestedDurations
  #expect(secondDurations == [
    DictationRuntime.failureCapsuleDuration, DictationRuntime.failureCapsuleDuration,
  ])

  await sleeper.resumeNext()
  await staleReturnTask.value
  #expect(fixture.runtime.currentCapsuleStatus == .noSpeech)
  #expect(controller.currentContext.sessionID == secondSessionID)
  #expect(controller.errorPresentationModel.presentation?.kind == .noSpeech)

  await sleeper.resumeAll()
  await secondReturnTask.value
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(controller.currentContext.status == .idle)
  await fixture.runtime.shutdown()
}

@Test @MainActor
func DictationRuntimeSuccessfulRawFallbackReturnsToStandbyWithoutLosingRecovery() async throws {
  let sleeper = RuntimeCapsuleSleeper()
  let fixture = try await RuntimeFixture(
    finalText: "Raw but saved",
    capsuleEnabled: true,
    ambiguousRouting: true,
    cleanupFails: true,
    capsuleSleeper: { duration in await sleeper.sleep(duration) }
  )
  await fixture.runtime.awaitStartupAssessment()

  await fixture.runtime.toggle()
  await fixture.runtime.toggle()
  await fixture.runtime.shortcutController.waitForTerminalObservation()

  let ambiguity = try #require(fixture.runtime.coordinator.routingAmbiguity)
  let receipt = try #require(fixture.runtime.coordinator.recoveryReceipt)
  let inbox = try #require(fixture.appState.workspace.notes.first(where: {
    $0.title.caseInsensitiveCompare("Inbox") == .orderedSame
  }))
  #expect(fixture.runtime.coordinator.recoveryAction == .undo)
  #expect(fixture.runtime.coordinator.latestProcessingResult == nil)
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentContext.status == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(fixture.runtime.capsuleController.presentationModel.chooser == nil)
  #expect(fixture.runtime.capsuleController.presentationModel.action == nil)
  #expect(fixture.runtime.capsuleController.errorPresentationModel.presentation == nil)
  let menuItems = fixture.runtime.capsuleController.panel.contentView?.menu?.items ?? []
  #expect(!menuItems.contains(where: { $0.title == DictationCapsuleAction.undo.title }))
  #expect(!menuItems.contains(where: { $0.title == "Choose note" }))
  #expect(receipt.captureID == ambiguity.captureID)
  #expect(receipt.noteID == inbox.id)
  #expect(inbox.body.contains("Raw but saved"))
  #expect(await sleeper.requestedDurations.isEmpty)

  fixture.appState.updatePreferences { $0.dictationCapsuleEnabled = false }
  fixture.runtime.preferencesDidChange()
  #expect(fixture.runtime.currentCapsuleStatus == nil)
  fixture.appState.updatePreferences { $0.dictationCapsuleEnabled = true }
  fixture.runtime.preferencesDidChange()
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(fixture.runtime.coordinator.recoveryReceipt?.captureID == receipt.captureID)
  #expect(await sleeper.requestedDurations.isEmpty)
  await fixture.runtime.shutdown()
}

@Test @MainActor func DictationRuntimeUnambiguousSaveReturnsToStandbyImmediately() async throws {
  let sleeper = RuntimeCapsuleSleeper()
  let fixture = try await RuntimeFixture(
    finalText: "Saved without ambiguity",
    capsuleEnabled: true,
    capsuleSleeper: { duration in await sleeper.sleep(duration) }
  )
  await fixture.runtime.awaitStartupAssessment()

  await fixture.runtime.toggle()
  await fixture.runtime.toggle()
  await fixture.runtime.shortcutController.waitForTerminalObservation()

  #expect(fixture.runtime.coordinator.routingAmbiguity == nil)
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentContext.status == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(fixture.runtime.capsuleController.presentationModel.chooser == nil)
  #expect(fixture.runtime.capsuleController.presentationModel.action == nil)
  let menuItems = fixture.runtime.capsuleController.panel.contentView?.menu?.items ?? []
  #expect(!menuItems.contains(where: { $0.title == DictationCapsuleAction.undo.title }))
  #expect(await sleeper.requestedDurations.isEmpty)
  #expect(fixture.runtime.coordinator.recoveryReceipt?.captureID != nil)
  await fixture.runtime.shutdown()
}

@Test @MainActor
func DictationRuntimeSuccessfulSaveDoesNotReplayAfterPreferenceToggle() async throws {
  let sleeper = RuntimeCapsuleSleeper()
  let project = Note(title: "Projects", body: "Roadmap")
  let personal = Note(title: "Personal", body: "Weekend")
  let text = "Saved without a chooser toast"
  let fixture = try await RuntimeFixture(
    finalText: text,
    capsuleEnabled: true,
    routingNotes: [project, personal],
    ambiguousRouting: true,
    capsuleSleeper: { duration in await sleeper.sleep(duration) }
  )
  await fixture.runtime.awaitStartupAssessment()
  await fixture.runtime.toggle()
  await fixture.runtime.toggle()
  await fixture.runtime.shortcutController.waitForTerminalObservation()

  let captureID = try #require(fixture.runtime.coordinator.routingAmbiguity?.captureID)
  let receipt = try #require(fixture.runtime.coordinator.recoveryReceipt)
  let inbox = try #require(fixture.appState.workspace.notes.first(where: {
    $0.title.caseInsensitiveCompare("Inbox") == .orderedSame
  }))
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentContext.status == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(fixture.runtime.capsuleController.presentationModel.chooser == nil)
  #expect(fixture.runtime.capsuleController.presentationModel.action == nil)
  #expect(fixture.runtime.capsuleController.errorPresentationModel.presentation == nil)
  #expect(fixture.runtime.coordinator.recoveryAction == .undo)
  #expect(fixture.runtime.coordinator.routingAmbiguity?.captureID == captureID)
  #expect(receipt.captureID == captureID)
  #expect(receipt.noteID == inbox.id)
  #expect(inbox.body.components(separatedBy: text).count == 2)
  let menuItems = fixture.runtime.capsuleController.panel.contentView?.menu?.items ?? []
  #expect(!menuItems.contains(where: { $0.title == DictationCapsuleAction.undo.title }))
  #expect(!menuItems.contains(where: { $0.title == "Choose note" }))
  #expect(!menuItems.contains(where: { $0.title == "Dismiss" }))
  #expect(await sleeper.requestedDurations.isEmpty)

  fixture.appState.updatePreferences { $0.dictationCapsuleEnabled = false }
  fixture.runtime.preferencesDidChange()
  #expect(fixture.runtime.currentCapsuleStatus == nil)
  fixture.appState.updatePreferences { $0.dictationCapsuleEnabled = true }
  fixture.runtime.preferencesDidChange()
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(fixture.runtime.capsuleController.presentationModel.action == nil)
  #expect(fixture.runtime.coordinator.routingAmbiguity?.captureID == captureID)
  #expect(fixture.runtime.coordinator.recoveryReceipt?.captureID == receipt.captureID)
  #expect(fixture.appState.workspace.notes.first(where: {
    $0.title.caseInsensitiveCompare("Inbox") == .orderedSame
  })?.body.components(separatedBy: text).count == 2)
  #expect(await sleeper.requestedDurations.isEmpty)
  await fixture.runtime.shutdown()
}

@Test @MainActor
func DictationRuntimeNewSuccessfulSaveReplacesPriorSessionWithoutToast() async throws {
  let sleeper = RuntimeCapsuleSleeper()
  let project = Note(title: "Projects", body: "Roadmap")
  let personal = Note(title: "Personal", body: "Weekend")
  let text = "Repeated capture remains saved"
  let fixture = try await RuntimeFixture(
    finalText: text,
    capsuleEnabled: true,
    routingNotes: [project, personal],
    ambiguousRouting: true,
    capsuleSleeper: { duration in await sleeper.sleep(duration) }
  )
  await fixture.runtime.awaitStartupAssessment()
  await fixture.runtime.toggle()
  await fixture.runtime.toggle()
  await fixture.runtime.shortcutController.waitForTerminalObservation()

  let firstCaptureID = try #require(fixture.runtime.coordinator.routingAmbiguity?.captureID)
  let firstReceipt = try #require(fixture.runtime.coordinator.recoveryReceipt)
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(await sleeper.requestedDurations.isEmpty)

  await fixture.runtime.toggle()
  #expect(fixture.runtime.currentCapsuleStatus == .listening)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(fixture.runtime.coordinator.routingAmbiguity == nil)
  await fixture.runtime.toggle()
  await fixture.runtime.shortcutController.waitForTerminalObservation()

  let secondCaptureID = try #require(fixture.runtime.coordinator.routingAmbiguity?.captureID)
  let secondReceipt = try #require(fixture.runtime.coordinator.recoveryReceipt)
  #expect(secondCaptureID != firstCaptureID)
  #expect(secondReceipt.captureID == secondCaptureID)
  #expect(secondReceipt.noteID == firstReceipt.noteID)
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentContext.status == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(fixture.runtime.capsuleController.presentationModel.action == nil)
  #expect(fixture.runtime.coordinator.routingAmbiguity?.captureID == secondCaptureID)
  #expect(fixture.appState.workspace.notes.first(where: {
    $0.title.caseInsensitiveCompare("Inbox") == .orderedSame
  })?.body.components(separatedBy: text).count == 3)
  #expect(await sleeper.requestedDurations.isEmpty)
  await fixture.runtime.shutdown()
}

@Test @MainActor func DictationSettingsHistoryClearRequiresConfirmation() {
  let record = DictationHistoryRecord(
    id: UUID(),
    mode: .smartCapture,
    engine: .standard,
    startedAt: Date(timeIntervalSince1970: 1),
    completedAt: Date(timeIntervalSince1970: 2),
    rawTranscript: "raw",
    cleanedTranscript: "clean",
    cleanupOutcome: .cleaned,
    insertionOutcome: .unsaved
  )
  let controller = DictationHistoryController(
    records: [record],
    load: { [record] },
    save: { _ in },
    delete: { _ in },
    clear: {}
  )
  let model = DictationHistoryViewModel(controller: controller)

  model.requestClear()

  #expect(model.pendingConfirmation == .clear)
  #expect(controller.records == [record])
}

@Test @MainActor func DictationSettingsHistoryRollsBackOptimisticClearAndDelete() async {
  let first = DictationHistoryRecord(
    id: UUID(),
    mode: .smartCapture,
    engine: .standard,
    startedAt: Date(timeIntervalSince1970: 1),
    completedAt: Date(timeIntervalSince1970: 2),
    rawTranscript: "first",
    cleanupOutcome: .usedRaw,
    insertionOutcome: .unsaved
  )
  let second = DictationHistoryRecord(
    id: UUID(),
    mode: .focused,
    engine: .enhancedLocal,
    startedAt: Date(timeIntervalSince1970: 3),
    completedAt: Date(timeIntervalSince1970: 4),
    rawTranscript: "second",
    cleanedTranscript: "Second.",
    cleanupOutcome: .cleaned,
    insertionOutcome: .saved
  )
  let deleteGate = DictationTestGate()
  let clearGate = DictationTestGate()
  let controller = DictationHistoryController(
    records: [second, first],
    load: { [second, first] },
    save: { _ in },
    delete: { _ in
      await deleteGate.wait()
      throw DictationSettingsTestError.failed
    },
    clear: {
      await clearGate.wait()
      throw DictationSettingsTestError.failed
    }
  )
  let model = DictationHistoryViewModel(controller: controller)

  model.requestDelete(first.id)
  let deletion = Task { await model.confirmRemoval() }
  await deleteGate.waitUntilWaiting()
  #expect(controller.records == [second])
  await deleteGate.open()
  await deletion.value
  #expect(controller.records == [second, first])

  model.requestClear()
  let clearing = Task { await model.confirmRemoval() }
  await clearGate.waitUntilWaiting()
  #expect(controller.records.isEmpty)
  await clearGate.open()
  await clearing.value
  #expect(controller.records == [second, first])
}

@Test func DictationToolbarMakesProcessingPrimaryActionsInertButKeepsCancel() {
  let expected: [(DictationPhase, String)] = [
    (.finalizing, "Finalizing Dictation"),
    (.cleaning, "Cleaning Dictation"),
    (.routing, "Routing Dictation"),
  ]

  for (phase, label) in expected {
    let presentation = DictationToolbarPresentation(phase: phase)
    #expect(presentation.primaryLabel == label)
    #expect(presentation.primaryAction == nil)
    #expect(presentation.canCancel)
  }
}

@Test @MainActor func DictationCapsuleMapsTerminalModeCleanupDestinationAndFailures() {
  let destination = DictationDestination(noteID: UUID(), title: "Ideas")
  #expect(DictationRuntime.capsuleStatus(for: .init(
    phase: .saved(destination),
    terminal: .saved(mode: .smartCapture, cleanup: .cleaned, destination: destination)
  )) == .saved(destination: "Ideas"))
  let usedRawTerminal = DictationTerminalOutcome.saved(
    mode: .focused,
    cleanup: .usedRaw,
    destination: nil
  )
  #expect(DictationRuntime.capsuleStatus(for: .init(
    phase: .idle,
    terminal: usedRawTerminal
  )) == .saved(destination: "current note"))
  let serviceFallbackContext = DictationCoordinatorContext(
    sessionID: UUID(),
    mode: .focused,
    pipelineStage: .save,
    cleanupOutcome: .usedRaw,
    cleanupFallbackProvenance: .serviceFallback,
    failureStage: nil
  )
  #expect(DictationRuntime.capsuleStatus(for: .init(
    phase: .idle,
    terminal: usedRawTerminal,
    context: serviceFallbackContext
  )) == .savedWithoutCleanup(destination: "current note"))
  #expect(DictationRuntime.capsuleStatus(for: .init(
    phase: .failed("No speech"),
    terminal: .failed("No speech")
  )) == .failed("No speech"))
  #expect(DictationRuntime.capsuleStatus(for: .init(
    phase: .finalizing,
    terminal: nil
  )) == .finalizing)
  #expect(DictationRuntime.capsuleStatus(for: .init(
    phase: .cleaning,
    terminal: nil
  )) == .cleaning)
  #expect(DictationRuntime.capsuleStatus(for: .init(
    phase: .routing,
    terminal: nil
  )) == .routing)
  #expect(DictationRuntime.capsuleStatus(for: .init(
    phase: .idle,
    terminal: .cancelled
  )) == .idle)
}

@Test func DictationHistoryRowDoesNotMislabelOrDuplicateRawFallback() {
  let raw = historyRecord(raw: "raw", cleaned: nil, cleanup: .usedRaw)
  let rawPresentation = DictationHistoryRowPresentation(record: raw)
  #expect(rawPresentation.primaryTitle == "Raw fallback")
  #expect(rawPresentation.primaryTranscript == "raw")
  #expect(rawPresentation.rawTranscript == nil)
  #expect(!rawPresentation.canCopyClean)

  let cleaned = historyRecord(raw: "raw", cleaned: "Clean.", cleanup: .cleaned)
  let cleanPresentation = DictationHistoryRowPresentation(record: cleaned)
  #expect(cleanPresentation.primaryTitle == "Cleaned")
  #expect(cleanPresentation.primaryTranscript == "Clean.")
  #expect(cleanPresentation.rawTranscript == "raw")
  #expect(cleanPresentation.canCopyClean)
}

@Test func dictationModifierSettingsShowsAllPhysicalKeysAndItsRunningStatus() {
  let presentation = DictationModifierSettingsPresentation(
    selected: .rightOption,
    monitorStatus: .running,
    canChange: true
  )

  #expect(presentation.rows.count == 7)
  #expect(presentation.recommended == .rightOption)
  #expect(presentation.statusCopy == "Hold Right Option to dictate.")
  #expect(presentation.detailCopy == "Double-tap for hands-free.")
  #expect(
    presentation.capsuleAccessibilityLabel
      == "Fleck dictation ready. Hold Right Option to dictate. Double-tap for hands-free."
  )
  #expect(presentation.isPickerEnabled)
  #expect(presentation.recoveryAction == nil)
}

@Test func dictationModifierSettingsShowsDeniedUnavailableRetryAndActiveCaptureCopy() {
  let denied = DictationModifierSettingsPresentation(
    selected: .rightOption,
    monitorStatus: .unauthorized,
    canChange: true
  )
  #expect(denied.statusCopy == "Enable Input Monitoring to use Right Option.")
  #expect(denied.recoveryAction == .enableInputMonitoring)
  #expect(denied.recoveryButtonTitle == "Open Input Monitoring")
  #expect(denied.guidanceCopy == "Turn on Fleck, then return here.")
  #expect(denied.detailCopy == "Turn on Fleck, then return here.")
  #expect(!denied.capsuleAccessibilityLabel.contains("ready"))

  let unavailable = DictationModifierSettingsPresentation(
    selected: .rightOption,
    monitorStatus: .stopped,
    canChange: true
  )
  #expect(unavailable.statusCopy.contains("unavailable"))
  #expect(!unavailable.capsuleAccessibilityLabel.contains("ready"))

  let failed = DictationModifierSettingsPresentation(
    selected: .rightOption,
    monitorStatus: .failed,
    canChange: true
  )
  #expect(failed.statusCopy == "Right Option shortcut could not start.")
  #expect(failed.recoveryAction == .retry)
  #expect(failed.recoveryButtonTitle == "Retry")
  #expect(!failed.capsuleAccessibilityLabel.contains("ready"))

  let activeCapture = DictationModifierSettingsPresentation(
    selected: .rightOption,
    monitorStatus: .running,
    canChange: false
  )
  #expect(!activeCapture.isPickerEnabled)
  #expect(activeCapture.statusCopy.contains("finish"))
  #expect(activeCapture.recoveryButtonTitle == nil)

  let deniedDuringCapture = DictationModifierSettingsPresentation(
    selected: .rightOption,
    monitorStatus: .unauthorized,
    canChange: false
  )
  #expect(deniedDuringCapture.recoveryButtonTitle == nil)
}

@Test func dictationModifierSettingsUsesEveryConfiguredKeyInShortcutCopy() {
  for key in DictationModifierKey.allCases {
    let presentation = DictationModifierSettingsPresentation(
      selected: key,
      monitorStatus: .running,
      canChange: true
    )
    #expect(presentation.statusCopy == "Hold \(key.displayName) to dictate.")
    #expect(presentation.capsuleAccessibilityLabel.contains(key.displayName))
  }
}

@Test func dictationShortcutHelpModeDismissesOnlyTheHealthyIdleGuide() {
  #expect(DictationShortcutHelpMode.readyTutorial.canDismissGuide)
  #expect(!DictationShortcutHelpMode.recovery.canDismissGuide)
  #expect(
    DictationShortcutHelpMode.resolve(
      isReady: true,
      isCaptureActive: false,
      showsGuide: true
    ) == .readyTutorial
  )
  #expect(
    DictationShortcutHelpMode.resolve(
      isReady: true,
      isCaptureActive: false,
      showsGuide: false
    ) == nil
  )
  #expect(
    DictationShortcutHelpMode.resolve(
      isReady: false,
      isCaptureActive: false,
      showsGuide: false
    ) == .recovery
  )
  #expect(
    DictationShortcutHelpMode.resolve(
      isReady: true,
      isCaptureActive: true,
      showsGuide: false
    ) == nil
  )
}

@Test func dictationShortcutHelpModeOmitsEveryActiveCaptureGuide() {
  for isReady in [false, true] {
    for showsGuide in [false, true] {
      #expect(
        DictationShortcutHelpMode.resolve(
          isReady: isReady,
          isCaptureActive: true,
          showsGuide: showsGuide
        ) == nil
      )
    }
  }
}

@Test @MainActor
func hostedNotesPanelOmitsActiveDestinationGuideForFocusedAndSmartCapture()
  async throws
{
  let note = Note(title: "Example note")
  let fixture = try await RuntimeFixture(finalText: nil, routingNotes: [note])
  await fixture.runtime.awaitStartupAssessment()
  let editorCommands = EditorCommands()
  let size = NSSize(width: 720, height: 480)
  let host = NSHostingView(
    rootView: NotesPanel(
      dictationRuntime: fixture.runtime,
      sizing: .container,
      editorCommands: editorCommands
    )
    .environmentObject(fixture.appState)
    .frame(width: size.width, height: size.height)
  )
  let window = DictationKeyWindowProbe(
    contentRect: NSRect(origin: .zero, size: size),
    styleMask: [.borderless],
    backing: .buffered,
    defer: false
  )
  window.isReleasedWhenClosed = false
  window.contentView = host
  await settleSettingsHost(host)
  defer {
    window.contentView = nil
    window.close()
  }

  func capture(_ name: String) throws -> Data {
    let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: image)
    let pngData = try #require(image.representation(using: .png, properties: [:]))
    #expect(!pngData.isEmpty)
    if let captureDirectory = ProcessInfo.processInfo.environment[
      "FLECK_DICTATION_BANNER_CAPTURE_DIR"
    ] {
      let directory = URL(fileURLWithPath: captureDirectory, isDirectory: true)
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      try pngData.write(to: directory.appendingPathComponent(name + ".png"))
    }
    return pngData
  }

  #expect(fixture.appState.preferences.showDictationShortcutGuide)
  #expect(
    DictationShortcutHelpMode.resolve(
      isReady: fixture.runtime.modifierShortcutPresentation.isReady,
      isCaptureActive: fixture.runtime.canCancel,
      showsGuide: fixture.appState.preferences.showDictationShortcutGuide
    ) == .readyTutorial
  )
  let idleImage = try capture("notes-panel-idle-guide")

  let textView = try #require(editorCommands.textView)
  window.reportsKey = true
  #expect(window.makeFirstResponder(textView))
  await fixture.runtime.toggle()
  #expect(fixture.runtime.canCancel)
  #expect(fixture.runtime.destinationGuidanceCopy == "Dictating into Example note")
  #expect(
    DictationShortcutHelpMode.resolve(
      isReady: fixture.runtime.modifierShortcutPresentation.isReady,
      isCaptureActive: fixture.runtime.canCancel,
      showsGuide: fixture.appState.preferences.showDictationShortcutGuide
    ) == nil
  )
  await settleSettingsHost(host)
  let focusedImage = try capture("notes-panel-active-focused")
  #expect(focusedImage != idleImage)
  await fixture.runtime.cancel()

  _ = window.makeFirstResponder(nil)
  window.reportsKey = false
  await fixture.runtime.toggle()
  #expect(fixture.runtime.canCancel)
  #expect(fixture.runtime.destinationGuidanceCopy == "Smart Capture")
  #expect(
    DictationShortcutHelpMode.resolve(
      isReady: fixture.runtime.modifierShortcutPresentation.isReady,
      isCaptureActive: fixture.runtime.canCancel,
      showsGuide: fixture.appState.preferences.showDictationShortcutGuide
    ) == nil
  )
  await settleSettingsHost(host)
  let smartCaptureImage = try capture("notes-panel-active-smart-capture")
  #expect(smartCaptureImage != idleImage)
  await fixture.runtime.cancel()
}

@Test func notesPanelExposesModifierMonitoringRecoveryBesideTheEditor() throws {
  let testsDirectory = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let source = try String(
    contentsOf: testsDirectory.appendingPathComponent("Sources/FleckApp/NotesPanel.swift")
  )

  #expect(source.contains("DictationShortcutHelpRow"))
  #expect(source.contains("modifierShortcutPresentation"))
  #expect(source.contains("destinationCopy: dictationRuntime.destinationGuidanceCopy"))
  #expect(source.contains("Say a specific note title to help Fleck choose."))
  #expect(source.contains("Example: “Travel plans.”"))
  #expect(source.contains("await dictationRuntime.performModifierShortcutRecovery"))
}

@Test @MainActor
func darkNotesInputMonitoringDismissalDoesNotTreatRefreshOrReleaseAsAnotherAttempt() async throws {
  let fixture = try await RuntimeFixture(
    finalText: nil, monitorAccessGranted: false, monitorRequestAccessResult: false
  )
  let runtime = try #require(fixture.runtime)
  await runtime.awaitStartupAssessment()
  await runtime.shortcutController.drainEvents()
  let requests = fixture.monitor.requestCount
  let selected = fixture.appState.preferences.dictationModifierKey
  #expect(selected == .rightOption)
  #expect(runtime.modifierMonitorState == .unauthorized)
  #expect(!runtime.isInputMonitoringNoticeDismissed)

  runtime.dismissInputMonitoringNotice()
  runtime.preferencesDidChange()
  fixture.monitor.publish(.stopped)
  fixture.monitor.publish(.unauthorized)
  await runtime.shortcutController.drainEvents()
  #expect(runtime.isInputMonitoringNoticeDismissed)
  runtime.observeLocalModifierAttempt(.leftOption)
  #expect(runtime.isInputMonitoringNoticeDismissed)

  let decode = NotesModifierAttemptObserver.ModifierEventView.pressedModifier
  #expect(decode(0x3D, .option) == nil)
  #expect(decode(0x3D, .init(rawValue: NSEvent.ModifierFlags.option.rawValue | 0x20)) == nil)
  let press = try #require(decode(0x3D, .init(rawValue: NSEvent.ModifierFlags.option.rawValue | 0x40)))
  runtime.observeLocalModifierAttempt(press)
  #expect(!runtime.isInputMonitoringNoticeDismissed)
  #expect(runtime.modifierMonitorState == .unauthorized)
  #expect(fixture.monitor.requestCount == requests)
  #expect(fixture.appState.preferences.dictationModifierKey == selected)
  #expect(runtime.captureFailure == nil)
  await runtime.shutdown()
}

@Test func notesPanelBannerPolicyOmitsRoutineUndoWhileKeepingFailures() {
  let captureFailure = NotesPanelBannerOccurrence.captureFailure(
    message: "Microphone permission is required",
    actionPanes: [.microphone]
  )
  let agentChange = NotesPanelBannerOccurrence.agentChange(changeID: UUID(), count: 1)

  let active = NotesPanelBannerPolicy.activeOccurrences(
    captureFailure: captureFailure,
    routineRecoveryAction: .undo,
    agentChange: agentChange
  )

  #expect(active == [captureFailure, agentChange])
}

@Test func notesPanelBannerDismissalInitiallyPresentsAllActiveOccurrences() {
  let captureFailure = NotesPanelBannerOccurrence.captureFailure(
    message: "Microphone permission is required",
    actionPanes: [.microphone]
  )
  let agentChange = NotesPanelBannerOccurrence.agentChange(changeID: UUID(), count: 1)
  var state = NotesPanelBannerDismissalState()
  state.reconcile(activeOccurrences: [captureFailure, agentChange])

  #expect(state.isPresented(captureFailure))
  #expect(state.isPresented(agentChange))
}

@Test func notesPanelBannerDismissalHidesOnlyTheExactActiveIdentity() {
  let captureFailure = NotesPanelBannerOccurrence.captureFailure(
    message: "Microphone permission is required",
    actionPanes: [.microphone]
  )
  let changedFailure = NotesPanelBannerOccurrence.captureFailure(
    message: "Speech Recognition permission is required",
    actionPanes: [.speechRecognition]
  )
  let agentChange = NotesPanelBannerOccurrence.agentChange(changeID: UUID(), count: 1)
  var state = NotesPanelBannerDismissalState()
  state.reconcile(activeOccurrences: [captureFailure, changedFailure, agentChange])
  state.dismiss(captureFailure)

  #expect(!state.isPresented(captureFailure))
  #expect(state.isPresented(changedFailure))
  #expect(state.isPresented(agentChange))
}

@Test func notesPanelBannerDismissalForgetsIdentityAfterDisappearanceBeforeRecurrence() {
  let occurrence = NotesPanelBannerOccurrence.captureFailure(
    message: "Microphone permission is required",
    actionPanes: [.microphone]
  )
  var state = NotesPanelBannerDismissalState()
  state.reconcile(activeOccurrences: [occurrence])
  state.dismiss(occurrence)
  #expect(!state.isPresented(occurrence))

  state.reconcile(activeOccurrences: [])
  state.reconcile(activeOccurrences: [occurrence])

  #expect(state.isPresented(occurrence))
}

@Test func notesPanelBannerDismissalPresentsIdenticalCaptureFailureAfterSynchronousClearAndReemit() {
  let occurrence = NotesPanelBannerOccurrence.captureFailure(
    message: "Microphone permission is required",
    actionPanes: [.microphone]
  )
  var state = NotesPanelBannerDismissalState()
  state.reconcile(activeOccurrences: [occurrence])
  state.dismiss(occurrence)
  #expect(!state.isPresented(occurrence))

  // The source emitted nil and re-emitted this same failure before a render.
  state.forgetDismissedOccurrences(in: .captureFailure)
  state.reconcile(activeOccurrences: [occurrence])

  #expect(state.isPresented(occurrence))
}

@Test func notesPanelBannerDismissalForgetsAgentChangesWithoutClearingCaptureFailure() {
  let captureFailure = NotesPanelBannerOccurrence.captureFailure(
    message: "Microphone permission is required",
    actionPanes: [.microphone]
  )
  let agentChange = NotesPanelBannerOccurrence.agentChange(changeID: UUID(), count: 1)
  var state = NotesPanelBannerDismissalState()
  state.reconcile(activeOccurrences: [captureFailure, agentChange])
  state.dismiss(captureFailure)
  state.dismiss(agentChange)
  #expect(!state.isPresented(captureFailure))
  #expect(!state.isPresented(agentChange))

  state.forgetDismissedOccurrences(in: .agentChange)

  #expect(!state.isPresented(captureFailure))
  #expect(state.isPresented(agentChange))
}

@Test func dictationModifierSettingsExplainsFnAndConflictProneKeys() {
  let function = DictationModifierSettingsPresentation(
    selected: .function,
    monitorStatus: .running,
    canChange: true
  )
  #expect(function.guidanceCopy?.contains("best-effort") == true)

  for key in [
    DictationModifierKey.leftCommand,
    .rightCommand,
    .leftOption,
    .leftControl,
    .rightControl,
  ] {
    let presentation = DictationModifierSettingsPresentation(
      selected: key,
      monitorStatus: .running,
      canChange: true
    )
    #expect(presentation.guidanceCopy?.contains("conflict") == true)
  }
}

@Test func settingsSourceDoesNotInstantiateTheLegacyShortcutRecorder() throws {
  let testsDirectory = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
  let source = try String(
    contentsOf: testsDirectory.appendingPathComponent("Sources/FleckApp/SettingsView.swift")
  )

  #expect(!source.contains("DictationShortcutRecorder("))
  #expect(source.contains("Button(\"Enable Input Monitoring\")"))
  #expect(source.contains("await runtime.recoverModifierMonitoring()"))
  #expect(source.contains("openSystemSettingsAction(settings)"))
  #expect(source.contains("runtime.openSystemSettings(action)"))
}

@Test @MainActor func DictationEditorRegistryUsesOnlyTheActualFirstResponder() {
  let registry = DictationEditorRegistry()
  let body = EditorCommands()
  let bodyView = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 80))
  let titleView = NSTextField(frame: NSRect(x: 0, y: 90, width: 200, height: 24))
  let otherView = NSTextField(frame: NSRect(x: 0, y: 115, width: 80, height: 24))
  let window = DictationKeyWindowProbe(
    contentRect: NSRect(x: 0, y: 0, width: 220, height: 140),
    styleMask: [.titled],
    backing: .buffered,
    defer: false
  )
  let content = NSView(frame: window.contentView?.bounds ?? .zero)
  content.addSubview(bodyView)
  content.addSubview(titleView)
  content.addSubview(otherView)
  window.contentView = content
  window.reportsKey = true
  body.textView = bodyView
  registry.register(body)

  window.makeFirstResponder(titleView)
  #expect(registry.focusedEditor() == nil)
  window.makeFirstResponder(bodyView)
  #expect(registry.focusedEditor() === body)
  window.makeFirstResponder(otherView)
  #expect(registry.focusedEditor() == nil)
}

@Test @MainActor func DictationEditorRegistryRejectsRetainedResponderInNonKeyWindow() {
  let registry = DictationEditorRegistry()
  let body = EditorCommands()
  let bodyView = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 80))
  let window = DictationKeyWindowProbe(
    contentRect: NSRect(x: 0, y: 0, width: 220, height: 100),
    styleMask: [.titled],
    backing: .buffered,
    defer: false
  )
  window.contentView = bodyView
  window.reportsKey = false
  body.textView = bodyView
  registry.register(body)

  #expect(window.makeFirstResponder(bodyView))
  #expect(!window.isKeyWindow)
  #expect(window.firstResponder === bodyView)
  #expect(registry.focusedEditor() == nil)
}

private final class DictationKeyWindowProbe: NSWindow {
  var reportsKey = false

  override var isKeyWindow: Bool { reportsKey }
}

@Test @MainActor func DictationHistoryControllerSharesWritesAcrossPresentationsAndSettingsClear()
  async
{
  let record = historyRecord(raw: "raw", cleaned: "Clean.", cleanup: .cleaned)
  let controller = DictationHistoryController(
    records: [record],
    load: { [record] },
    save: { _ in },
    delete: { _ in },
    clear: {}
  )
  let first = DictationHistoryViewModel(controller: controller)
  let second = DictationHistoryViewModel(controller: controller)

  first.requestDelete(record.id)
  await first.confirmRemoval()
  #expect(controller.records.isEmpty)
  #expect(second.controller.records.isEmpty)

  await controller.save(record)
  await controller.clear()
  #expect(first.controller.records.isEmpty)
  #expect(second.controller.records.isEmpty)
}

@Test @MainActor func DictationHistoryControllerSerializesOverlappingMutationsAndRollsBackOnlyFailure()
  async
{
  let first = historyRecord(raw: "first", cleaned: nil, cleanup: .usedRaw)
  let second = historyRecord(raw: "second", cleaned: nil, cleanup: .usedRaw)
  let gate = DictationTestGate()
  let log = DictationOperationLog()
  let controller = DictationHistoryController(
    records: [first, second],
    load: { [first, second] },
    save: { _ in },
    delete: { id in
      await log.append("delete-\(id)")
      await gate.wait()
      throw DictationSettingsTestError.failed
    },
    clear: {
      await log.append("clear")
    }
  )

  let deletion = Task { await controller.delete(first.id) }
  await gate.waitUntilWaiting()
  let clear = Task { await controller.clear() }
  await Task.yield()
  #expect(await log.values.count == 1)
  await gate.open()
  _ = await deletion.value
  await clear.value

  #expect(await log.values == ["delete-\(first.id)", "clear"])
  #expect(controller.records.isEmpty)
  #expect(controller.errorMessage == nil)
}

@Test @MainActor func DictationHistoryControllerSharesFailureAndRestoresOnlyFailedOperation()
  async
{
  let first = historyRecord(raw: "first", cleaned: nil, cleanup: .usedRaw)
  let second = historyRecord(raw: "second", cleaned: nil, cleanup: .usedRaw)
  let controller = DictationHistoryController(
    records: [first, second],
    load: { [first, second] },
    save: { _ in },
    delete: { _ in throw DictationSettingsTestError.failed },
    clear: {}
  )
  let otherPresentation = DictationHistoryViewModel(controller: controller)

  await controller.delete(first.id)

  #expect(controller.records == [first, second])
  #expect(controller.errorMessage?.contains("Could not update") == true)
  #expect(otherPresentation.controller.errorMessage == controller.errorMessage)
}

@Test @MainActor func DictationHistoryDelayedLoadCannotResurrectClearedRowsAcrossScenes() async {
  let record = historyRecord(raw: "private", cleaned: nil, cleanup: .usedRaw)
  let loadGate = DictationTestGate()
  let controller = DictationHistoryController(
    records: [record],
    load: {
      await loadGate.wait()
      return [record]
    },
    save: { _ in },
    delete: { _ in },
    clear: {}
  )
  let otherScene = DictationHistoryViewModel(controller: controller)

  let loading = Task { await controller.load() }
  await loadGate.waitUntilWaiting()
  let clearing = Task { await controller.clear() }
  await Task.yield()
  await loadGate.open()
  await loading.value
  await clearing.value

  #expect(controller.records.isEmpty)
  #expect(otherScene.controller.records.isEmpty)
}

@Test @MainActor func DictationHistoryDelayedLoadCannotResurrectDeletedRowsAcrossScenes() async {
  let first = historyRecord(raw: "first", cleaned: nil, cleanup: .usedRaw)
  let second = historyRecord(raw: "second", cleaned: nil, cleanup: .usedRaw)
  let loadGate = DictationTestGate()
  let controller = DictationHistoryController(
    records: [first, second],
    load: {
      await loadGate.wait()
      return [first, second]
    },
    save: { _ in },
    delete: { _ in },
    clear: {}
  )
  let otherScene = DictationHistoryViewModel(controller: controller)

  let loading = Task { await controller.load() }
  await loadGate.waitUntilWaiting()
  let deleting = Task { await controller.delete(first.id) }
  await Task.yield()
  await loadGate.open()
  await loading.value
  _ = await deleting.value

  #expect(controller.records == [second])
  #expect(otherScene.controller.records == [second])
}

@Test @MainActor func DictationRuntimeAssessesOnceBeforeAuthoritativeEnhancedDowngrade() async throws {
  let fixture = try await RuntimeFixture(finalText: "saved", startupBlocked: true)
  fixture.appState.preferences.dictationSpeechEngine = .enhancedLocal

  #expect(fixture.appState.preferences.dictationSpeechEngine == .enhancedLocal)
  await fixture.startupGate.waitUntilWaiting()
  #expect(await fixture.startupLog.value == 1)
  let firstWaiter = Task { await fixture.runtime.awaitStartupAssessment() }
  let secondWaiter = Task { await fixture.runtime.awaitStartupAssessment() }
  await fixture.startupGate.open()
  await firstWaiter.value
  await secondWaiter.value

  #expect(fixture.appState.preferences.dictationSpeechEngine == .standard)
  #expect(await fixture.startupLog.value == 1)
}

#if CLEAN_DICTATION_ENHANCED_CANDIDATE
@Test @MainActor
func DictationRuntimeAutomaticallySelectsInstalledRecommendationOverStalePreference() {
  let descriptor = TestDescriptors.tinyAdmittedASR
  let installed = AdmittedModelSettingsPresentation(snapshot: .init(
    recommendation: .recommended(descriptor),
    phase: .installed,
    lastError: nil
  ))
  let notInstalled = AdmittedModelSettingsPresentation(snapshot: .init(
    recommendation: .recommended(descriptor),
    phase: .ready,
    lastError: nil
  ))

  #expect(
    DictationRuntime.effectiveEngine(
      preference: .standard,
      presentation: installed
    ) == .enhancedLocal
  )
  #expect(
    DictationRuntime.effectiveEngine(
      preference: .enhancedLocal,
      presentation: notInstalled
    ) == .standard
  )
}
#endif

@Test @MainActor
func DictationRuntimeRoutesStaleEnhancedPreferenceToAppleSpeechWhenAdmittedInstallerIsBuiltIn()
  async throws
{
  let speechRequests = RuntimeCounter()
  let permissionController = DictationPermissionController(
    microphoneStatus: { .authorized },
    speechStatus: { .notDetermined },
    requestMicrophone: { true },
    requestSpeech: {
      await speechRequests.increment()
      return true
    }
  )
  let fixture = try await RuntimeFixture(
    finalText: "saved",
    permissionController: permissionController
  )

  fixture.appState.updatePreferences { $0.dictationSpeechEngine = .enhancedLocal }
  await fixture.runtime.requestPermissionsAfterShortcutSetup()
  #expect(await speechRequests.value == 1)

  await fixture.runtime.toggle()
  #expect(fixture.provider.requestedKinds == [.standard])
  await fixture.runtime.cancel()
}

@Test @MainActor func DictationRuntimeWaitsForLoadedModifierWithoutRequestingAccess()
  async throws
{
  let fixture = try await RuntimeFixture(
    finalText: "saved",
    preferredModifier: .leftCommand,
    waitForInitialLoadBeforeRuntime: false
  )

  #expect(fixture.runtime.actualModifier == nil)
  #expect(fixture.monitor.requestCount == 0)

  await fixture.appState.waitUntilInitialLoad()
  await fixture.runtime.awaitStartupAssessment()

  #expect(fixture.runtime.actualModifier == .leftCommand)
  #expect(fixture.monitor.requestCount == 0)
}

@Test @MainActor func DictationRuntimeLoadsCapsuleVisibilityAndDockBeforeFirstPresentation()
  async throws
{
  let fixture = try await RuntimeFixture(
    finalText: "saved",
    capsuleEnabled: false,
    preferredDock: .left,
    waitForInitialLoadBeforeRuntime: false,
    injectCapsuleController: false
  )

  #expect(fixture.runtime.currentCapsuleStatus == nil)
  #expect(fixture.runtime.presentedCapsule == nil)

  await fixture.appState.waitUntilInitialLoad()
  await fixture.runtime.awaitStartupAssessment()

  #expect(fixture.runtime.currentCapsuleStatus == nil)
  #expect(fixture.runtime.presentedCapsule == nil)

  fixture.appState.updatePreferences { $0.dictationCapsuleEnabled = true }
  fixture.runtime.preferencesDidChange()
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  let capsule = try #require(fixture.runtime.presentedCapsule)
  #expect(capsule.currentDock == .bottom)
  #expect(capsule.panel.isVisible)

  fixture.appState.updatePreferences { $0.dictationCapsuleEnabled = false }
  fixture.runtime.preferencesDidChange()
  #expect(fixture.runtime.currentCapsuleStatus == nil)
  #expect(!capsule.panel.isVisible)

  fixture.appState.updatePreferences { $0.dictationCapsuleEnabled = true }
  fixture.runtime.preferencesDidChange()
  #expect(fixture.runtime.presentedCapsule === capsule)
  #expect(capsule.panel.isVisible)
  await fixture.runtime.shutdown()
  #expect(!capsule.panel.isVisible)
}

@Test @MainActor func DictationRuntimeKeepsListeningWhenRepairCompletesAcrossCapsuleReenable()
  async throws
{
  let installer = RuntimeRepairInstallerProbe()
  let fixture = try await RuntimeFixture(
    finalText: "Captured words",
    capsuleEnabled: true,
    installer: installer
  )
  await fixture.runtime.awaitStartupAssessment()

  fixture.admittedModelSettingsViewModel.perform(.repair)
  #expect(await waitForRuntimeCondition { installer.repairStarted })
  #expect(await waitForRuntimeCondition {
    fixture.admittedModelSettingsViewModel.isRepairOperationActive
  })
  #expect(installer.snapshot.activeOperation == .repair)
  #expect(fixture.runtime.currentCapsuleStatus == .idle)

  await fixture.runtime.toggle()
  #expect(await waitForRuntimeCondition {
    fixture.runtime.phase == .listening(mode: .smartCapture, engine: .standard)
  })
  #expect(fixture.runtime.currentCapsuleStatus == .listening)

  fixture.appState.updatePreferences { $0.dictationCapsuleEnabled = false }
  fixture.runtime.preferencesDidChange()
  #expect(fixture.runtime.currentCapsuleStatus == nil)

  fixture.appState.updatePreferences { $0.dictationCapsuleEnabled = true }
  fixture.runtime.preferencesDidChange()
  #expect(fixture.runtime.currentCapsuleStatus == .listening)

  await installer.finishRepair()
  #expect(await waitForRuntimeCondition { installer.repairCompleted })
  #expect(await waitForRuntimeCondition {
    !fixture.admittedModelSettingsViewModel.isRepairOperationActive
  })
  #expect(fixture.runtime.currentCapsuleStatus == .listening)

  await fixture.runtime.cancel()
  await fixture.runtime.shutdown()
}

@Test @MainActor func DictationRuntimeKeepsHiddenListeningWhenRepairArrivesDuringCapsuleDisable()
  async throws
{
  let installer = RuntimeRepairInstallerProbe()
  let fixture = try await RuntimeFixture(
    finalText: "Captured words",
    capsuleEnabled: true,
    installer: installer
  )
  await fixture.runtime.awaitStartupAssessment()
  await fixture.runtime.toggle()
  #expect(await waitForRuntimeCondition {
    fixture.runtime.phase == .listening(mode: .smartCapture, engine: .standard)
  })
  #expect(fixture.runtime.currentCapsuleStatus == .listening)

  fixture.appState.updatePreferences { $0.dictationCapsuleEnabled = false }
  fixture.runtime.preferencesDidChange()
  #expect(fixture.runtime.currentCapsuleStatus == nil)

  fixture.admittedModelSettingsViewModel.perform(.repair)
  #expect(await waitForRuntimeCondition { installer.repairStarted })
  #expect(await waitForRuntimeCondition {
    fixture.admittedModelSettingsViewModel.isRepairOperationActive
  })
  #expect(installer.snapshot.activeOperation == .repair)
  #expect(fixture.runtime.currentCapsuleStatus == nil)

  fixture.appState.updatePreferences { $0.dictationCapsuleEnabled = true }
  fixture.runtime.preferencesDidChange()
  #expect(fixture.runtime.currentCapsuleStatus == .listening)

  await installer.finishRepair()
  #expect(await waitForRuntimeCondition { installer.repairCompleted })
  #expect(await waitForRuntimeCondition {
    !fixture.admittedModelSettingsViewModel.isRepairOperationActive
  })
  #expect(fixture.runtime.currentCapsuleStatus == .listening)

  await fixture.runtime.cancel()
  await fixture.runtime.shutdown()
}

@Test @MainActor func DictationRuntimeKeepsIdleDuringRepairAndReturnsToIdleOnCompletion()
  async throws
{
  let installer = RuntimeRepairInstallerProbe()
  let fixture = try await RuntimeFixture(
    finalText: "Captured words",
    capsuleEnabled: false,
    installer: installer
  )
  await fixture.runtime.awaitStartupAssessment()

  fixture.admittedModelSettingsViewModel.perform(.repair)
  #expect(await waitForRuntimeCondition { installer.repairStarted })
  #expect(await waitForRuntimeCondition {
    fixture.admittedModelSettingsViewModel.isRepairOperationActive
  })
  #expect(installer.snapshot.activeOperation == .repair)
  #expect(fixture.runtime.currentCapsuleStatus == nil)

  fixture.appState.updatePreferences { $0.dictationCapsuleEnabled = true }
  fixture.runtime.preferencesDidChange()
  #expect(fixture.runtime.currentCapsuleStatus == .idle)

  await installer.finishRepair()
  #expect(await waitForRuntimeCondition { installer.repairCompleted })
  #expect(await waitForRuntimeCondition {
    !fixture.admittedModelSettingsViewModel.isRepairOperationActive
  })
  #expect(fixture.runtime.currentCapsuleStatus == .idle)

  await fixture.runtime.shutdown()
}

@Test @MainActor func DictationRuntimeRepairSnapshotsCannotReopenCapsuleAfterShutdown()
  async throws
{
  let installer = RuntimeRepairInstallerProbe()
  let fixture = try await RuntimeFixture(
    finalText: "Captured words",
    capsuleEnabled: true,
    installer: installer
  )
  await fixture.runtime.awaitStartupAssessment()
  await fixture.runtime.shutdown()
  #expect(fixture.runtime.currentCapsuleStatus == nil)
  #expect(!fixture.runtime.capsuleController.panel.isVisible)

  fixture.admittedModelSettingsViewModel.perform(.repair)
  #expect(await waitForRuntimeCondition { installer.repairStarted })
  #expect(await waitForRuntimeCondition {
    fixture.admittedModelSettingsViewModel.isRepairOperationActive
  })
  #expect(fixture.runtime.currentCapsuleStatus == nil)
  #expect(!fixture.runtime.capsuleController.panel.isVisible)

  await installer.finishRepair()
  #expect(await waitForRuntimeCondition { installer.repairCompleted })
  #expect(await waitForRuntimeCondition {
    !fixture.admittedModelSettingsViewModel.isRepairOperationActive
  })
  #expect(fixture.runtime.currentCapsuleStatus == nil)
  #expect(!fixture.runtime.capsuleController.panel.isVisible)
}

@Test @MainActor func DictationRuntimePreservesFinalizingPhaseAcrossRepairAndCapsuleReenable()
  async throws
{
  let installer = RuntimeRepairInstallerProbe()
  let fixture = try await RuntimeFixture(
    finalText: "Captured words",
    capsuleEnabled: true,
    installer: installer
  )
  await fixture.runtime.awaitStartupAssessment()

  fixture.admittedModelSettingsViewModel.perform(.repair)
  #expect(await waitForRuntimeCondition {
    fixture.admittedModelSettingsViewModel.isRepairOperationActive
  })
  #expect(installer.snapshot.activeOperation == .repair)
  await fixture.runtime.toggle()
  #expect(await waitForRuntimeCondition {
    fixture.runtime.phase == .listening(mode: .smartCapture, engine: .standard)
  })

  let finishGate = DictationTestGate()
  fixture.engine.finishGate = finishGate
  let finishing = Task { await fixture.runtime.toggle() }
  #expect(await waitForRuntimeCondition { fixture.runtime.phase == .finalizing })
  #expect(fixture.runtime.currentCapsuleStatus == .finalizing)

  fixture.appState.updatePreferences { $0.dictationCapsuleEnabled = false }
  fixture.runtime.preferencesDidChange()
  #expect(fixture.runtime.currentCapsuleStatus == nil)
  fixture.appState.updatePreferences { $0.dictationCapsuleEnabled = true }
  fixture.runtime.preferencesDidChange()
  #expect(fixture.runtime.currentCapsuleStatus == .finalizing)

  await installer.finishRepair()
  #expect(await waitForRuntimeCondition { installer.repairCompleted })
  #expect(await waitForRuntimeCondition {
    !fixture.admittedModelSettingsViewModel.isRepairOperationActive
  })
  #expect(fixture.runtime.currentCapsuleStatus == .finalizing)

  await finishGate.open()
  await finishing.value
  await fixture.runtime.shutdown()
}

@Test @MainActor func DictationRuntimeSyncsCapsuleWhenModifierMonitorFailsToStart()
  async throws
{
  let fixture = try await RuntimeFixture(
    finalText: "saved",
    capsuleEnabled: true,
    preferredModifier: .leftCommand,
    waitForInitialLoadBeforeRuntime: false,
    blockInitialLoad: true
  )
  let blocker = try #require(fixture.initialLoadBlocker)
  fixture.monitor.startError = DictationSettingsTestError.failed

  blocker.release()
  await fixture.appState.waitUntilInitialLoad()
  await fixture.runtime.awaitStartupAssessment()

  #expect(fixture.runtime.modifierMonitorState == .failed)
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.panel.isVisible)

  fixture.appState.updatePreferences { $0.dictationCapsuleEnabled = false }
  fixture.runtime.preferencesDidChange()
  #expect(fixture.runtime.currentCapsuleStatus == nil)
  #expect(!fixture.runtime.capsuleController.panel.isVisible)

  fixture.appState.updatePreferences { $0.dictationCapsuleEnabled = true }
  fixture.runtime.preferencesDidChange()
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.panel.isVisible)
}

@Test @MainActor func DictationRuntimeBuffersCapsuleEventsUntilLoadedPreferencesAreApplied()
  async throws
{
  for capsuleEnabled in [false, true] {
    let fixture = try await RuntimeFixture(
      finalText: "saved",
      capsuleEnabled: capsuleEnabled,
      preferredDock: .left,
      waitForInitialLoadBeforeRuntime: false,
      blockInitialLoad: true
    )
    guard let loadBlocker = fixture.initialLoadBlocker else {
      Issue.record("Expected a deterministic initial-load blocker")
      continue
    }
    defer { loadBlocker.release() }
    for _ in 0..<1_000 {
      if loadBlocker.hasBlocked { break }
      await Task.yield()
    }
    guard loadBlocker.hasBlocked else {
      Issue.record("Initial load did not reach the deterministic blocker")
      continue
    }
    let orderProbe = RuntimeCapsuleOrderProbe(panel: fixture.runtime.capsuleController.panel)
    defer { orderProbe.stop() }

    await fixture.runtime.toggle()

    #expect(fixture.runtime.phase == .listening(mode: .smartCapture, engine: .standard))
    #expect(fixture.runtime.currentCapsuleStatus == nil)
    #expect(!fixture.runtime.capsuleController.panel.isVisible)
    #expect(orderProbe.count == 0)

    loadBlocker.release()
    await fixture.appState.waitUntilInitialLoad()
    await fixture.runtime.awaitStartupAssessment()

    #expect(fixture.runtime.capsuleController.currentDock == .bottom)
    if capsuleEnabled {
      #expect(fixture.runtime.currentCapsuleStatus == .listening)
      #expect(fixture.runtime.capsuleController.panel.isVisible)
      #expect(orderProbe.count == 1)
    } else {
      #expect(fixture.runtime.currentCapsuleStatus == nil)
      #expect(!fixture.runtime.capsuleController.panel.isVisible)
      #expect(orderProbe.count == 0)

      fixture.appState.updatePreferences { $0.dictationCapsuleEnabled = true }
      fixture.runtime.preferencesDidChange()
      #expect(fixture.runtime.currentCapsuleStatus == .listening)
      #expect(fixture.runtime.capsuleController.panel.isVisible)
      #expect(orderProbe.count == 1)
    }

    await fixture.runtime.cancel()
  }
}

@Test @MainActor func DictationRuntimeRawFallbackReturnsToStandbyBeforeNextCapture()
  async throws
{
  let sleeper = RuntimeCapsuleSleeper()
  let fixture = try await RuntimeFixture(
    finalText: nil,
    capsuleEnabled: true,
    processing: RuntimeFallbackProcessing(rawTranscript: "Original words"),
    capsuleSleeper: { duration in await sleeper.sleep(duration) }
  )
  await fixture.runtime.awaitStartupAssessment()

  await fixture.runtime.toggle()
  await fixture.runtime.toggle()
  await fixture.runtime.shortcutController.waitForTerminalObservation()

  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentContext.status == .idle)
  #expect(fixture.runtime.capsuleController.errorPresentationModel.presentation == nil)
  #expect(fixture.runtime.capsuleController.presentationModel.action == nil)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(await sleeper.requestedDurations.isEmpty)
  #expect(fixture.appState.workspace.notes.first(where: {
    $0.title.caseInsensitiveCompare("Inbox") == .orderedSame
  })?.body.contains("Original words") == true)

  await fixture.runtime.toggle()
  #expect(fixture.runtime.currentCapsuleStatus == .listening)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)

  await fixture.runtime.cancel()
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(await sleeper.requestedDurations.isEmpty)
  await fixture.runtime.shutdown()
}

@Test @MainActor func DictationRuntimeKeepsAmbiguousSuccessfulSaveInStandby()
  async throws
{
  let sleeper = RuntimeCapsuleSleeper()
  let project = Note(title: "Projects", body: "Roadmap and milestones")
  let personal = Note(title: "Personal", body: "Weekend plans")
  let fixture = try await RuntimeFixture(
    finalText: "Plan the launch",
    capsuleEnabled: true,
    routingNotes: [project, personal],
    ambiguousRouting: true,
    capsuleSleeper: { duration in await sleeper.sleep(duration) }
  )
  await fixture.runtime.awaitStartupAssessment()

  await fixture.runtime.toggle()
  await fixture.runtime.toggle()
  await fixture.runtime.shortcutController.waitForTerminalObservation()

  let ambiguity = try #require(fixture.runtime.coordinator.routingAmbiguity)
  let receipt = try #require(fixture.runtime.coordinator.recoveryReceipt)
  let inbox = try #require(fixture.appState.workspace.notes.first(where: {
    $0.title.caseInsensitiveCompare("Inbox") == .orderedSame
  }))
  #expect(ambiguity.choices.count == 2)
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentContext.status == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(fixture.runtime.capsuleController.presentationModel.chooser == nil)
  #expect(fixture.runtime.capsuleController.presentationModel.action == nil)
  #expect(fixture.runtime.capsuleController.errorPresentationModel.presentation == nil)
  #expect(fixture.runtime.coordinator.recoveryAction == .undo)
  #expect(ambiguity.captureID == receipt.captureID)
  #expect(receipt.noteID == inbox.id)
  #expect(inbox.body.components(separatedBy: "Plan the launch").count == 2)
  #expect(fixture.appState.workspace.notes.first(where: { $0.id == project.id })?.body == "Roadmap and milestones")
  let menuItems = fixture.runtime.capsuleController.panel.contentView?.menu?.items ?? []
  #expect(!menuItems.contains(where: { $0.title == DictationCapsuleAction.undo.title }))
  #expect(!menuItems.contains(where: { $0.title == "Choose note" }))
  #expect(await sleeper.requestedDurations.isEmpty)
  await fixture.runtime.shutdown()
}

@Test @MainActor func DictationRuntimeDoesNotReplaySuccessfulSaveAcrossPreferencesOrCapture()
  async throws
{
  let project = Note(title: "Projects", body: "Roadmap")
  let personal = Note(title: "Personal", body: "Weekend")
  let fixture = try await RuntimeFixture(
    finalText: "First capture",
    capsuleEnabled: true,
    routingNotes: [project, personal],
    ambiguousRouting: true
  )
  await fixture.runtime.awaitStartupAssessment()
  await fixture.runtime.toggle()
  await fixture.runtime.toggle()
  await fixture.runtime.shortcutController.waitForTerminalObservation()
  let firstCaptureID = try #require(fixture.runtime.coordinator.routingAmbiguity?.captureID)
  let firstReceipt = try #require(fixture.runtime.coordinator.recoveryReceipt)
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(fixture.runtime.capsuleController.presentationModel.chooser == nil)
  #expect(firstReceipt.captureID == firstCaptureID)

  fixture.appState.updatePreferences { $0.dictationCapsuleEnabled = false }
  fixture.runtime.preferencesDidChange()
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(fixture.runtime.coordinator.routingAmbiguity?.captureID == firstCaptureID)

  fixture.appState.updatePreferences { $0.dictationCapsuleEnabled = true }
  fixture.runtime.preferencesDidChange()
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(fixture.runtime.coordinator.routingAmbiguity?.captureID == firstCaptureID)
  #expect(fixture.runtime.capsuleController.errorPresentationModel.presentation == nil)
  #expect(fixture.runtime.coordinator.recoveryReceipt?.captureID == firstReceipt.captureID)

  await fixture.runtime.toggle()
  #expect(fixture.runtime.currentCapsuleStatus == .listening)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(fixture.runtime.coordinator.routingAmbiguity == nil)
  #expect(
    fixture.runtime.capsuleController.panel.contentView?.menu?.items.contains(where: {
      $0.title == "Choose note"
    }) == false
  )
  #expect(fixture.runtime.phase == .listening(mode: .smartCapture, engine: .standard))
  await fixture.runtime.cancel()
}

@Test @MainActor func DictationRuntimeRawFallbackDoesNotReplayChooserAfterPreferencesChange()
  async throws
{
  let sleeper = RuntimeCapsuleSleeper()
  let project = Note(title: "Projects", body: "Roadmap")
  let personal = Note(title: "Personal", body: "Weekend")
  let fixture = try await RuntimeFixture(
    finalText: nil,
    capsuleEnabled: true,
    routingNotes: [project, personal],
    ambiguousRouting: true,
    processing: RuntimeFallbackProcessing(rawTranscript: "Raw fallback capture"),
    capsuleSleeper: { duration in await sleeper.sleep(duration) }
  )
  await fixture.runtime.awaitStartupAssessment()
  await fixture.runtime.toggle()
  await fixture.runtime.toggle()
  await fixture.runtime.shortcutController.waitForTerminalObservation()
  let captureID = try #require(fixture.runtime.coordinator.routingAmbiguity?.captureID)
  let receipt = try #require(fixture.runtime.coordinator.recoveryReceipt)
  let inbox = try #require(fixture.appState.workspace.notes.first(where: {
    $0.title.caseInsensitiveCompare("Inbox") == .orderedSame
  }))
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentContext.status == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(fixture.runtime.capsuleController.presentationModel.action == nil)
  #expect(fixture.runtime.capsuleController.errorPresentationModel.presentation == nil)
  #expect(fixture.runtime.coordinator.recoveryAction == .undo)
  #expect(receipt.captureID == captureID)
  #expect(receipt.noteID == inbox.id)
  #expect(inbox.body.components(separatedBy: "Raw fallback capture").count == 2)
  let menuItems = fixture.runtime.capsuleController.panel.contentView?.menu?.items ?? []
  #expect(!menuItems.contains(where: { $0.title == DictationCapsuleAction.undo.title }))
  #expect(!menuItems.contains(where: { $0.title == "Choose note" }))
  #expect(await sleeper.requestedDurations.isEmpty)

  fixture.appState.updatePreferences { $0.dictationCapsuleEnabled = false }
  fixture.runtime.preferencesDidChange()
  #expect(fixture.runtime.currentCapsuleStatus == nil)
  #expect(fixture.runtime.coordinator.routingAmbiguity?.captureID == captureID)

  fixture.appState.updatePreferences { $0.dictationCapsuleEnabled = true }
  fixture.runtime.preferencesDidChange()
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(fixture.runtime.capsuleController.presentationModel.action == nil)
  #expect(fixture.runtime.capsuleController.errorPresentationModel.presentation == nil)
  #expect(fixture.runtime.coordinator.routingAmbiguity?.captureID == captureID)
  #expect(fixture.runtime.coordinator.recoveryReceipt?.captureID == receipt.captureID)
  #expect(await sleeper.requestedDurations.isEmpty)
  await fixture.runtime.shutdown()
}

@Test @MainActor func DictationRuntimeDoesNotOfferKeepInboxAfterSuccessfulSave()
  async throws
{
  let sleeper = RuntimeCapsuleSleeper()
  let project = Note(title: "Projects", body: "Roadmap")
  let personal = Note(title: "Personal", body: "Weekend")
  let fixture = try await RuntimeFixture(
    finalText: "Leave this here",
    capsuleEnabled: true,
    routingNotes: [project, personal],
    ambiguousRouting: true,
    capsuleSleeper: { duration in await sleeper.sleep(duration) }
  )
  await fixture.runtime.awaitStartupAssessment()
  await fixture.runtime.toggle()
  await fixture.runtime.toggle()
  await fixture.runtime.shortcutController.waitForTerminalObservation()
  let captureID = try #require(fixture.runtime.coordinator.routingAmbiguity?.captureID)
  let receipt = try #require(fixture.runtime.coordinator.recoveryReceipt)
  let inbox = try #require(fixture.appState.workspace.notes.first(where: {
    $0.title.caseInsensitiveCompare("Inbox") == .orderedSame
  }))
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(fixture.runtime.capsuleController.presentationModel.chooser == nil)
  #expect(receipt.captureID == captureID)
  #expect(receipt.noteID == inbox.id)

  fixture.runtime.capsuleController.selectRoutingChoice(captureID: captureID, noteID: nil)
  #expect(fixture.runtime.coordinator.routingAmbiguity?.captureID == captureID)
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(inbox.body.components(separatedBy: "Leave this here").count == 2)
  #expect(fixture.appState.workspace.notes.first(where: { $0.id == project.id })?.body == "Roadmap")
  #expect(await sleeper.requestedDurations.isEmpty)
  await fixture.runtime.shutdown()
}

@Test @MainActor func DictationRuntimeDeletedDestinationFailureKeepsSavedCaptureInStandby()
  async throws
{
  let project = Note(title: "Projects", body: "Roadmap")
  let personal = Note(title: "Personal", body: "Weekend")
  let fixture = try await RuntimeFixture(
    finalText: "Still in Inbox",
    capsuleEnabled: true,
    routingNotes: [project, personal],
    ambiguousRouting: true
  )
  await fixture.runtime.awaitStartupAssessment()
  await fixture.runtime.toggle()
  await fixture.runtime.toggle()
  await fixture.runtime.shortcutController.waitForTerminalObservation()
  let captureID = try #require(fixture.runtime.coordinator.routingAmbiguity?.captureID)
  let receipt = try #require(fixture.runtime.coordinator.recoveryReceipt)
  let inbox = try #require(fixture.appState.workspace.notes.first(where: {
    $0.title.caseInsensitiveCompare("Inbox") == .orderedSame
  }))
  fixture.appState.workspace.notes.removeAll { $0.id == project.id }
  let result = await fixture.runtime.coordinator.chooseDestination(
    captureID: captureID,
    noteID: project.id
  )

  #expect(result == .failed(
    status: "Inbox saved · retry",
    message: "Still saved to Inbox. Projects is no longer available. Choose another note or keep this dictation in Inbox."
  ))
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentContext.status == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(fixture.runtime.capsuleController.presentationModel.chooser == nil)
  #expect(fixture.runtime.coordinator.routingAmbiguity?.captureID == captureID)
  #expect(fixture.runtime.coordinator.recoveryReceipt?.captureID == receipt.captureID)
  #expect(fixture.runtime.coordinator.recoveryReceipt?.noteID == receipt.noteID)
  #expect(inbox.body.components(separatedBy: "Still in Inbox").count == 2)
  #expect(fixture.appState.workspace.notes.first(where: { $0.id == personal.id })?.body == "Weekend")
  await fixture.runtime.shutdown()
}

@Test @MainActor func DictationRuntimeHistoryFailureKeepsMovedDestinationTruthfulAndRetryable()
  async throws
{
  let project = Note(title: "Projects", body: "Roadmap")
  let personal = Note(title: "Personal", body: "Weekend")
  let fixture = try await RuntimeFixture(
    finalText: "Moved before history failed",
    capsuleEnabled: true,
    routingNotes: [project, personal],
    ambiguousRouting: true,
    historySaveFailureAttempt: 3,
    processing: RuntimeFallbackProcessing(rawTranscript: "Moved before history failed")
  )
  await fixture.runtime.awaitStartupAssessment()
  await fixture.runtime.toggle()
  await fixture.runtime.toggle()
  await fixture.runtime.shortcutController.waitForTerminalObservation()
  let captureID = try #require(fixture.runtime.coordinator.routingAmbiguity?.captureID)
  let initialReceipt = try #require(fixture.runtime.coordinator.recoveryReceipt)
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(initialReceipt.noteID != project.id)

  let failure = await fixture.runtime.coordinator.chooseDestination(
    captureID: captureID,
    noteID: project.id
  )

  #expect(fixture.history.errorMessage != nil)
  #expect(fixture.runtime.coordinator.routingAmbiguity?.captureID == captureID)
  #expect(failure == .failed(
    status: "Projects saved raw · retry",
    message: "Still saved to Projects without cleanup. Dictation History could not be updated. Retry Projects in Dictation History."
  ))
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(fixture.runtime.capsuleController.presentationModel.action == nil)
  #expect(fixture.runtime.coordinator.recoveryReceipt?.noteID == project.id)

  let retry = await fixture.runtime.coordinator.chooseDestination(
    captureID: captureID,
    noteID: project.id
  )
  #expect(retry == .completed)
  #expect(fixture.runtime.coordinator.routingAmbiguity == nil)
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(fixture.appState.workspace.notes.first(where: { $0.id == project.id })?.body.components(separatedBy: "Moved before history failed").count == 2)
  #expect(fixture.appState.workspace.notes.first(where: {
    $0.title.caseInsensitiveCompare("Inbox") == .orderedSame
  })?.body.contains("Moved before history failed") == false)
  await fixture.runtime.shutdown()
}

@Test @MainActor func DictationCapsuleDoesNotRenderKeepInboxWhenNoNoteChoicesRemain() throws {
  let captureID = UUID()
  let panel = DictationCapsulePanel()
  let controller = DictationCapsuleController(panel: panel)
  var selectedNoteID: UUID??
  let chooser = DictationCapsuleChooser(
    ambiguity: .init(captureID: captureID, choices: []),
    allowsKeepInInbox: true
  )

  controller.render(
    DictationCapsuleContext(
      status: .routingFailure(
        status: "Inbox saved · keep/undo",
        message: "Still saved to Inbox. No destination remains. Keep this dictation in Inbox or use Undo."
      ),
      sessionID: captureID,
      cleanupOutcome: .usedRaw,
      cleanupFallbackProvenance: .serviceFallback
    ),
    chooser: chooser,
    onChoice: { _, noteID in selectedNoteID = noteID }
  )

  #expect(controller.currentContext == .init(status: .idle, sessionID: captureID))
  #expect(controller.currentChooser == nil)
  #expect(!panel.allowsActions)
  let host = try #require(panel.contentView)
  host.layoutSubtreeIfNeeded()
  func containsChooser(_ view: NSView) -> Bool {
    view.identifier?.rawValue == "fleck-rail-chooser"
      || view.subviews.contains(where: containsChooser)
  }
  #expect(!containsChooser(host))
  let chooseNoteItem = panel.contentView?.menu?.items.first {
    $0.title == chooser.menuTitle
  }
  #expect(chooseNoteItem == nil)
  controller.selectRoutingChoice(captureID: captureID, noteID: nil)
  #expect(selectedNoteID == nil)
}

@Test @MainActor func DictationCapsuleNativeChooserMenuRejectsStaleCaptureAndSuccessActions()
  async throws
{
  let sleeper = RuntimeCapsuleSleeper()
  let (fixture, notes, captureID) = try await makeInboxReviewRuntime(sleeper: sleeper)
  func body(_ title: String) -> String? {
    fixture.appState.workspace.notes.first { $0.title == title }?.body
  }
  let firstRecord = try #require(fixture.history.records.first { $0.id == captureID })
  let firstChooser = try #require(
    DictationHistoryInboxReview.chooser(fixture.runtime.inboxChooser, for: firstRecord)
  )
  #expect(firstChooser.captureID == captureID)
  #expect(firstChooser.reviewPresentationID != nil)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  let pillMenuTitles =
    fixture.runtime.capsuleController.panel.contentView?.menu?.items.map(\.title) ?? []
  #expect(!pillMenuTitles.contains(firstChooser.menuTitle))
  let school = try #require(firstChooser.choices.first { $0.title == "School" })
  let firstChoice = try #require(historyInboxChoice(for: firstChooser, titled: school.menuTitle))
  #expect(firstChoice.chooser == firstChooser)
  #expect(firstChoice.noteID == school.id)

  await fixture.runtime.chooseInboxDestination(firstChoice.chooser, noteID: firstChoice.noteID)
  #expect(fixture.runtime.inboxChooser == nil)
  #expect(fixture.history.records.first { $0.id == captureID }?.requiresInboxReview == nil)
  #expect(body("Inbox") == notes[2].body)
  #expect(body("School")?.hasPrefix(notes[1].body) == true)

  await fixture.runtime.toggle()
  await fixture.runtime.toggle()
  await fixture.runtime.shortcutController.waitForTerminalObservation()
  let secondCaptureID = try #require(fixture.runtime.inboxChooser?.captureID)
  #expect(secondCaptureID != captureID)
  let schoolAfterFirstReview = try #require(body("School"))
  let staleBodies = fixture.appState.workspace.notes.map(\.body)
  let staleRecordCount = fixture.history.records.count

  await fixture.runtime.chooseInboxDestination(firstChoice.chooser, noteID: firstChoice.noteID)
  #expect(fixture.appState.workspace.notes.map(\.body) == staleBodies)
  #expect(fixture.history.records.count == staleRecordCount)
  #expect(fixture.runtime.inboxChooser?.captureID == secondCaptureID)
  #expect(body("School") == schoolAfterFirstReview)

  let secondRecord = try #require(fixture.history.records.first { $0.id == secondCaptureID })
  let secondChooser = try #require(
    DictationHistoryInboxReview.chooser(fixture.runtime.inboxChooser, for: secondRecord)
  )
  let secondSchool = try #require(secondChooser.choices.first { $0.title == "School" })
  let secondChoice = try #require(
    historyInboxChoice(for: secondChooser, titled: secondSchool.menuTitle)
  )
  #expect(secondChoice.chooser.reviewPresentationID != firstChooser.reviewPresentationID)
  await fixture.runtime.chooseInboxDestination(secondChoice.chooser, noteID: secondChoice.noteID)
  #expect(fixture.runtime.inboxChooser == nil)
  #expect(fixture.history.records.first { $0.id == secondCaptureID }?.requiresInboxReview == nil)
  let schoolAfterSecondReview = try #require(body("School"))
  #expect(schoolAfterSecondReview != schoolAfterFirstReview)
  #expect(schoolAfterSecondReview.hasPrefix(schoolAfterFirstReview))

  let settledBodies = fixture.appState.workspace.notes.map(\.body)
  let settledRecordCount = fixture.history.records.count
  await fixture.runtime.chooseInboxDestination(secondChoice.chooser, noteID: secondChoice.noteID)
  #expect(fixture.appState.workspace.notes.map(\.body) == settledBodies)
  #expect(fixture.history.records.count == settledRecordCount)
  #expect(fixture.runtime.inboxChooser == nil)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  await sleeper.resumeAll()
  await fixture.runtime.shutdown()
}

@Test @MainActor func DictationCapsuleNativeChooserMenuRejectsRetiredChoiceInSameCapture()
  async throws
{
  let sleeper = RuntimeCapsuleSleeper()
  let (fixture, notes, captureID) = try await makeInboxReviewRuntime(
    sleeper: sleeper,
    historySaveFailureAttempt: 3
  )
  func body(_ title: String) -> String? {
    fixture.appState.workspace.notes.first { $0.title == title }?.body
  }
  let record = try #require(fixture.history.records.first { $0.id == captureID })
  let chooser = try #require(
    DictationHistoryInboxReview.chooser(fixture.runtime.inboxChooser, for: record)
  )
  let fleck = try #require(chooser.choices.first { $0.title == "Fleck" })
  let school = try #require(chooser.choices.first { $0.title == "School" })
  let move = try #require(historyInboxChoice(for: chooser, titled: school.menuTitle))
  await fixture.runtime.chooseInboxDestination(move.chooser, noteID: move.noteID)

  let retryChooser = try #require(fixture.runtime.inboxChooser)
  #expect(retryChooser.captureID == captureID)
  #expect(retryChooser.choices.map(\.id) == [school.id])
  #expect(!retryChooser.allowsKeepInInbox)
  #expect(retryChooser.reviewPresentationID != chooser.reviewPresentationID)
  let movedSchoolBody = try #require(body("School"))
  #expect(movedSchoolBody.hasPrefix(notes[1].body))
  #expect(body("Inbox") == notes[2].body)

  await fixture.runtime.chooseInboxDestination(chooser, noteID: fleck.id)
  #expect(body("School") == movedSchoolBody)
  #expect(body("Inbox") == notes[2].body)
  #expect(fixture.runtime.inboxChooser?.captureID == captureID)

  await fixture.runtime.chooseInboxDestination(retryChooser, noteID: fleck.id)
  #expect(body("School") == movedSchoolBody)
  #expect(fixture.runtime.inboxChooser?.choices.map(\.id) == [school.id])

  await fixture.runtime.chooseInboxDestination(retryChooser, noteID: nil)
  #expect(body("School") == movedSchoolBody)
  #expect(fixture.runtime.inboxChooser?.choices.map(\.id) == [school.id])

  let retryRecord = try #require(fixture.history.records.first { $0.id == captureID })
  let retryHistoryChooser = try #require(
    DictationHistoryInboxReview.chooser(fixture.runtime.inboxChooser, for: retryRecord)
  )
  let retryItems = DictationHistoryInboxReview.items(for: retryHistoryChooser) { _, _ in }
  #expect(retryItems.map(\.title) == ["Retry School"])
  let retryItem = try #require(
    historyInboxChoice(for: retryHistoryChooser, titled: "Retry School")
  )
  #expect(retryItem.noteID == school.id)
  await fixture.runtime.chooseInboxDestination(retryItem.chooser, noteID: retryItem.noteID)
  #expect(fixture.runtime.inboxChooser == nil)
  #expect(body("School") == movedSchoolBody)
  let cleared = try #require(fixture.history.records.first { $0.id == captureID })
  #expect(cleared.requiresInboxReview == nil)
  #expect(cleared.destination?.noteID == school.id)
  #expect(fixture.history.records.filter { $0.id == captureID }.count == 1)
  await sleeper.resumeAll()
  await fixture.runtime.shutdown()
}

@Test @MainActor func DictationCapsuleNativeChooserMenuRejectsStaleGenerationForUnchangedChooser()
  async throws
{
  let sleeper = RuntimeCapsuleSleeper()
  let (fixture, notes, captureID) = try await makeInboxReviewRuntime(sleeper: sleeper)
  func body(_ title: String) -> String? {
    fixture.appState.workspace.notes.first { $0.title == title }?.body
  }
  let record = try #require(fixture.history.records.first { $0.id == captureID })
  let chooser = try #require(
    DictationHistoryInboxReview.chooser(fixture.runtime.inboxChooser, for: record)
  )
  let stalePresentationID = try #require(chooser.reviewPresentationID)
  let school = try #require(chooser.choices.first { $0.title == "School" })
  let staleChoice = try #require(historyInboxChoice(for: chooser, titled: school.menuTitle))
  let bodiesBefore = fixture.appState.workspace.notes.map(\.body)

  let coordinator = fixture.runtime.coordinator
  let shortcut = try #require(coordinator.beginShortcut(editor: nil))
  #expect(fixture.runtime.inboxChooser == nil)
  await coordinator.cancelShortcut(shortcut)
  let restored = try #require(
    DictationHistoryInboxReview.chooser(fixture.runtime.inboxChooser, for: record)
  )
  let livePresentationID = try #require(restored.reviewPresentationID)
  #expect(restored.captureID == chooser.captureID)
  #expect(restored.choices == chooser.choices)
  #expect(restored.allowsKeepInInbox == chooser.allowsKeepInInbox)
  #expect(livePresentationID != stalePresentationID)
  let liveChoice = try #require(historyInboxChoice(for: restored, titled: school.menuTitle))

  await fixture.runtime.chooseInboxDestination(staleChoice.chooser, noteID: staleChoice.noteID)
  #expect(fixture.appState.workspace.notes.map(\.body) == bodiesBefore)
  #expect(fixture.runtime.inboxChooser?.captureID == captureID)
  #expect(
    DictationHistoryInboxReview.chooser(fixture.runtime.inboxChooser, for: record)?
      .reviewPresentationID == livePresentationID
  )

  await fixture.runtime.chooseInboxDestination(liveChoice.chooser, noteID: liveChoice.noteID)
  #expect(fixture.runtime.inboxChooser == nil)
  #expect(body("School")?.hasPrefix(notes[1].body) == true)
  #expect(body("Inbox") == notes[2].body)
  let settled = try #require(fixture.history.records.first { $0.id == captureID })
  #expect(settled.requiresInboxReview == nil)
  #expect(settled.destination?.noteID == school.id)

  let settledBodies = fixture.appState.workspace.notes.map(\.body)
  await fixture.runtime.chooseInboxDestination(liveChoice.chooser, noteID: liveChoice.noteID)
  #expect(fixture.appState.workspace.notes.map(\.body) == settledBodies)
  await sleeper.resumeAll()
  await fixture.runtime.shutdown()
}

@Test @MainActor func DictationCapsuleChooserEligibilityMatchesPresentationContext() async throws {
  let sleeper = RuntimeCapsuleSleeper()
  let (fixture, notes, captureID) = try await makeInboxReviewRuntime(sleeper: sleeper)
  let record = try #require(fixture.history.records.first { $0.id == captureID })
  let chooser = try #require(
    DictationHistoryInboxReview.chooser(fixture.runtime.inboxChooser, for: record)
  )
  #expect(chooser.allowsKeepInInbox)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(fixture.runtime.capsuleController.presentationModel.chooser == nil)
  #expect(!fixture.runtime.capsuleController.panel.allowsActions)
  let bodiesBefore = fixture.appState.workspace.notes.map(\.body)

  await fixture.runtime.chooseInboxDestination(chooser, noteID: UUID())
  #expect(fixture.appState.workspace.notes.map(\.body) == bodiesBefore)
  #expect(fixture.runtime.inboxChooser?.captureID == captureID)

  var untokened = chooser
  untokened.reviewPresentationID = nil
  await fixture.runtime.chooseInboxDestination(untokened, noteID: nil)
  #expect(fixture.appState.workspace.notes.map(\.body) == bodiesBefore)
  #expect(fixture.runtime.inboxChooser?.captureID == captureID)

  let routingFailure = DictationCapsuleStatus.routingFailure(
    status: "Needs attention",
    message: "Synthetic routing failure"
  )
  let eligibleContext = DictationCapsuleContext(status: routingFailure, sessionID: captureID)
  let emptyChooser = DictationCapsuleChooser(
    ambiguity: .init(captureID: captureID, choices: []),
    allowsKeepInInbox: false
  )
  #expect(!emptyChooser.displaysMenu)
  #expect(eligibleContext.displayableChooser(chooser) == chooser)
  #expect(eligibleContext.displayableChooser(emptyChooser) == nil)
  #expect(DictationHistoryInboxReview.chooser(emptyChooser, for: record) == nil)
  #expect(
    DictationCapsuleContext(status: .idle, sessionID: captureID).displayableChooser(chooser) == nil
  )
  #expect(
    DictationCapsuleContext(status: .failed("Synthetic"), sessionID: captureID)
      .displayableChooser(chooser) == nil
  )
  #expect(
    DictationCapsuleContext(status: routingFailure, sessionID: UUID())
      .displayableChooser(chooser) == nil
  )
  let ambiguity = try #require(fixture.runtime.coordinator.inboxDestinationMenuSnapshot()?.ambiguity)
  let mismatchedCapture = DictationCapsuleChooser(
    ambiguity: .init(captureID: UUID(), choices: ambiguity.choices)
  )
  #expect(DictationHistoryInboxReview.chooser(mismatchedCapture, for: record) == nil)

  await fixture.runtime.chooseInboxDestination(chooser, noteID: nil)
  #expect(fixture.runtime.inboxChooser == nil)
  #expect(fixture.appState.workspace.notes.map(\.body) == bodiesBefore)
  let kept = try #require(fixture.history.records.first { $0.id == captureID })
  #expect(kept.requiresInboxReview == nil)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  let settledPillMenuTitles =
    fixture.runtime.capsuleController.panel.contentView?.menu?.items.map(\.title) ?? []
  #expect(!settledPillMenuTitles.contains(chooser.keepInboxTitle))
  #expect(notes[0].body != fixture.appState.workspace.notes.first { $0.title == "Fleck" }?.body)
  await sleeper.resumeAll()
  await fixture.runtime.shutdown()
}

@Test func DictationCapsuleChooserKeepsEveryManualChoiceAndDisambiguatesFolders() throws {
  let captureID = UUID()
  let choices = (0..<6).map { index in
    DictationRoutingChoice(
      destination: .init(noteID: UUID(), title: index < 2 ? "Travel plans" : "Note \(index)"),
      contextHint: index == 0 ? "Work" : index == 1 ? "Home" : ""
    )
  }

  let chooser = DictationCapsuleChooser(
    ambiguity: .init(captureID: captureID, choices: choices)
  )

  #expect(chooser.choices.count == 6)
  #expect(chooser.choices[0].menuTitle == "Travel plans — Work")
  #expect(chooser.choices[1].menuTitle == "Travel plans — Home")
  #expect(chooser.choices[2].menuTitle == "Note 2")
}

@Test func DictationCapsuleNormalizesSavedStatusToStandbyWithoutSuccessCopy() {
  let presentation = DictationCapsulePresentation(
    status: .saved(destination: "Inbox"),
    context: .init(status: .saved(destination: "Inbox"))
  )

  #expect(presentation.visualMode == .idle)
  #expect(presentation.visibleText == nil)
  #expect(presentation.secondaryVisibleText == nil)
  #expect(presentation.voiceOverText == "Fleck dictation ready")
}

@Test @MainActor func DictationRuntimeNormalInboxFallbackDoesNotOfferDestinationChoices()
  async throws
{
  let sleeper = RuntimeCapsuleSleeper()
  let notes = (0..<6).map { Note(title: $0 == 0 ? "Note" : "Note \($0 + 1)") }
  let fixture = try await RuntimeFixture(
    finalText: "Move this saved capture",
    capsuleEnabled: true,
    routingNotes: notes,
    ambiguousRouting: true,
    capsuleSleeper: { duration in await sleeper.sleep(duration) }
  )
  await fixture.runtime.awaitStartupAssessment()

  await fixture.runtime.toggle()
  await fixture.runtime.toggle()
  await fixture.runtime.shortcutController.waitForTerminalObservation()

  let ambiguity = try #require(fixture.runtime.coordinator.routingAmbiguity)
  let captureID = ambiguity.captureID
  let receipt = try #require(fixture.runtime.coordinator.recoveryReceipt)
  let inbox = try #require(fixture.appState.workspace.notes.first(where: {
    $0.title.caseInsensitiveCompare("Inbox") == .orderedSame
  }))
  #expect(ambiguity.choices.count == 6)
  #expect(ambiguity.choices.map(\.destination.noteID) == notes.map(\.id))
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(fixture.runtime.capsuleController.presentationModel.chooser == nil)
  #expect(fixture.runtime.capsuleController.errorPresentationModel.presentation == nil)
  #expect(fixture.runtime.capsuleController.currentContext.detailText == nil)
  #expect(receipt.captureID == captureID)
  #expect(receipt.noteID == inbox.id)
  #expect(inbox.body.components(separatedBy: "Move this saved capture").count == 2)
  #expect(
    fixture.runtime.capsuleController.panel.contentView?.menu?.items.contains(where: {
      $0.title == "Choose note"
    }) == false
  )
  #expect(await sleeper.requestedDurations.isEmpty)
  await fixture.runtime.shutdown()
}

@Test @MainActor func DictationRuntimeKeepsSuccessfulSaveInStandbyWhenChoicesAreDeleted()
  async throws
{
  let project = Note(title: "Projects", body: "Roadmap")
  let personal = Note(title: "Personal", body: "Weekend")
  let fixture = try await RuntimeFixture(
    finalText: "Keep after every choice disappears",
    capsuleEnabled: true,
    routingNotes: [project, personal],
    ambiguousRouting: true
  )
  await fixture.runtime.awaitStartupAssessment()
  await fixture.runtime.toggle()
  await fixture.runtime.toggle()
  await fixture.runtime.shortcutController.waitForTerminalObservation()
  let captureID = try #require(fixture.runtime.coordinator.routingAmbiguity?.captureID)
  let inbox = try #require(fixture.appState.workspace.notes.first(where: {
    $0.title.caseInsensitiveCompare("Inbox") == .orderedSame
  }))
  fixture.appState.workspace.notes.removeAll { $0.id == project.id || $0.id == personal.id }

  let failure = await fixture.runtime.coordinator.chooseDestination(
    captureID: captureID,
    noteID: project.id
  )
  #expect(failure == .failed(
    status: "Inbox saved · keep/undo",
    message: "Still saved to Inbox. Projects is no longer available. Keep this dictation in Inbox or use Undo."
  ))
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(fixture.runtime.coordinator.routingAmbiguity?.captureID == captureID)
  #expect(inbox.body.components(separatedBy: "Keep after every choice disappears").count == 2)

  let keepInbox = await fixture.runtime.coordinator.chooseDestination(
    captureID: captureID,
    noteID: nil
  )
  #expect(keepInbox == .completed)
  #expect(fixture.runtime.coordinator.routingAmbiguity == nil)
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(inbox.body.components(separatedBy: "Keep after every choice disappears").count == 2)
  await fixture.runtime.shutdown()
}

@Test @MainActor func DictationRuntimeKeepsStandbyWhileAlternateMoveIsPending()
  async throws
{
  let project = Note(title: "Projects", body: "Roadmap")
  let personal = Note(title: "Personal", body: "Weekend")
  let fixture = try await RuntimeFixture(
    finalText: "Move after retry failure",
    capsuleEnabled: true,
    routingNotes: [project, personal],
    ambiguousRouting: true,
    historySaveFailureAttempt: 3,
    historySaveBlockingAttempt: 4,
    processing: RuntimeFallbackProcessing(rawTranscript: "Move after retry failure")
  )
  await fixture.runtime.awaitStartupAssessment()
  await fixture.runtime.toggle()
  await fixture.runtime.toggle()
  await fixture.runtime.shortcutController.waitForTerminalObservation()
  let captureID = try #require(fixture.runtime.coordinator.routingAmbiguity?.captureID)

  #expect(await fixture.runtime.coordinator.chooseDestination(
    captureID: captureID,
    noteID: project.id
  ) == .failed(
    status: "Projects saved raw · retry",
    message: "Still saved to Projects without cleanup. Dictation History could not be updated. Retry Projects in Dictation History."
  ))
  let retry = Task {
    await fixture.runtime.coordinator.chooseDestination(
      captureID: captureID,
      noteID: project.id
    )
  }
  await fixture.historySaveGate.waitUntilWaiting()

  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(fixture.runtime.capsuleController.presentationModel.action == nil)
  #expect(fixture.runtime.coordinator.recoveryReceipt?.noteID == project.id)
  #expect(fixture.appState.workspace.notes.first(where: { $0.id == personal.id })?.body == "Weekend")

  await fixture.historySaveGate.open()
  #expect(await retry.value == .completed)
  #expect(fixture.runtime.coordinator.routingAmbiguity == nil)
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
}

@Test @MainActor func DictationRuntimeDoesNotReplayInFlightSuccessfulMoveAfterPreferencesChange()
  async throws
{
  let sleeper = RuntimeCapsuleSleeper()
  let project = Note(title: "Projects", body: "Roadmap")
  let personal = Note(title: "Personal", body: "Weekend")
  let fixture = try await RuntimeFixture(
    finalText: "Move while capsule is hidden",
    capsuleEnabled: true,
    routingNotes: [project, personal],
    ambiguousRouting: true,
    historySaveBlockingAttempt: 3,
    capsuleSleeper: { duration in await sleeper.sleep(duration) }
  )
  await fixture.runtime.awaitStartupAssessment()
  await fixture.runtime.toggle()
  await fixture.runtime.toggle()
  await fixture.runtime.shortcutController.waitForTerminalObservation()
  let captureID = try #require(fixture.runtime.coordinator.routingAmbiguity?.captureID)
  let move = Task {
    await fixture.runtime.coordinator.chooseDestination(
      captureID: captureID,
      noteID: project.id
    )
  }
  await fixture.historySaveGate.waitUntilWaiting()
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(fixture.runtime.coordinator.recoveryReceipt?.noteID == project.id)
  #expect(await sleeper.requestedDurations.isEmpty)

  fixture.appState.updatePreferences { $0.dictationCapsuleEnabled = false }
  fixture.runtime.preferencesDidChange()
  #expect(fixture.runtime.capsuleController.currentChooser == nil)

  fixture.appState.updatePreferences { $0.dictationCapsuleEnabled = true }
  fixture.runtime.preferencesDidChange()
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(fixture.runtime.capsuleController.presentationModel.action == nil)
  #expect(fixture.runtime.coordinator.routingAmbiguity?.captureID == captureID)
  #expect(fixture.runtime.coordinator.recoveryReceipt?.noteID == project.id)

  await fixture.historySaveGate.open()
  #expect(await move.value == .completed)
  #expect(fixture.runtime.coordinator.routingAmbiguity == nil)
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(fixture.appState.workspace.notes.first(where: { $0.id == project.id })?.body.contains("Move while capsule is hidden") == true)
  #expect(fixture.appState.workspace.notes.first(where: {
    $0.title.caseInsensitiveCompare("Inbox") == .orderedSame
  })?.body.contains("Move while capsule is hidden") == false)
  #expect(await sleeper.requestedDurations.isEmpty)
  await fixture.runtime.shutdown()
}

@Test @MainActor func DictationRuntimeDoesNotReplayTerminalUpdatesReceivedWhileDisabled()
  async throws
{
  for finalText in ["saved", nil] as [String?] {
    let sleeper = RuntimeCapsuleSleeper()
    let fixture = try await RuntimeFixture(
      finalText: finalText,
      capsuleEnabled: false,
      ambiguousRouting: true,
      capsuleSleeper: { duration in await sleeper.sleep(duration) }
    )
    await fixture.runtime.awaitStartupAssessment()

    await fixture.runtime.toggle()
    await fixture.runtime.toggle()
    await Task.yield()
    #expect(fixture.runtime.currentCapsuleStatus == nil)
    #expect(await sleeper.requestedDurations.isEmpty)
    if finalText != nil {
      let captureID = try #require(fixture.runtime.coordinator.routingAmbiguity?.captureID)
      #expect(
        await fixture.runtime.coordinator.chooseDestination(
          captureID: captureID,
          noteID: nil
        ) == .completed
      )
      #expect(fixture.runtime.coordinator.routingAmbiguity == nil)
    }

    fixture.appState.updatePreferences { $0.dictationCapsuleEnabled = true }
    fixture.runtime.preferencesDidChange()
    #expect(fixture.runtime.currentCapsuleStatus == .idle)
    #expect(await sleeper.requestedDurations.isEmpty)
    await sleeper.resumeAll()
  }

  let availability = DictationAvailability.evaluate(.init(
    osMajorVersion: 26,
    architecture: .appleSilicon,
    microphonePermission: .denied,
    speechPermission: .authorized,
    appleOnDeviceRecognitionSupported: true,
    enhancedModelReady: false,
    foundationModelAvailable: true
  ))
  let preflight = try await RuntimeFixture(
    finalText: nil,
    capsuleEnabled: false,
    availability: availability
  )
  await preflight.runtime.awaitStartupAssessment()
  await preflight.runtime.toggle()
  preflight.appState.updatePreferences { $0.dictationCapsuleEnabled = true }
  preflight.runtime.preferencesDidChange()
  #expect(preflight.runtime.currentCapsuleStatus == .idle)
}

@Test @MainActor func DictationRuntimeClearsVisibleTerminalReplayWhenDisabled()
  async throws
{
  let savedSleeper = RuntimeCapsuleSleeper()
  let fixture = try await RuntimeFixture(
    finalText: "saved",
    capsuleEnabled: true,
    ambiguousRouting: true,
    capsuleSleeper: { duration in await savedSleeper.sleep(duration) }
  )
  await fixture.runtime.awaitStartupAssessment()

  await fixture.runtime.toggle()
  await fixture.runtime.toggle()
  let captureID = try #require(fixture.runtime.coordinator.routingAmbiguity?.captureID)
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(await savedSleeper.requestedDurations.isEmpty)
  #expect(await fixture.runtime.coordinator.chooseDestination(
    captureID: captureID,
    noteID: nil
  ) == .completed)

  fixture.appState.updatePreferences { $0.dictationCapsuleEnabled = false }
  fixture.runtime.preferencesDidChange()
  fixture.appState.updatePreferences { $0.dictationCapsuleEnabled = true }
  fixture.runtime.preferencesDidChange()

  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.errorPresentationModel.presentation == nil)
  #expect(await savedSleeper.requestedDurations.isEmpty)
  await fixture.runtime.shutdown()

  let noSpeechSleeper = RuntimeCapsuleSleeper()
  let noSpeechFixture = try await RuntimeFixture(
    finalText: nil,
    capsuleEnabled: true,
    capsuleSleeper: { duration in await noSpeechSleeper.sleep(duration) }
  )
  await noSpeechFixture.runtime.awaitStartupAssessment()
  await noSpeechFixture.runtime.toggle()
  await noSpeechFixture.runtime.toggle()
  #expect(noSpeechFixture.runtime.currentCapsuleStatus == .noSpeech)
  try #require(await noSpeechSleeper.waitForRegisteredContinuation())
  let returnTask = try #require(
    noSpeechFixture.runtime.capsuleReturnTaskForTesting()
  )
  let requestedDurations = await noSpeechSleeper.requestedDurations
  #expect(requestedDurations == [DictationRuntime.failureCapsuleDuration])

  noSpeechFixture.appState.updatePreferences { $0.dictationCapsuleEnabled = false }
  noSpeechFixture.runtime.preferencesDidChange()
  noSpeechFixture.appState.updatePreferences { $0.dictationCapsuleEnabled = true }
  noSpeechFixture.runtime.preferencesDidChange()
  #expect(noSpeechFixture.runtime.currentCapsuleStatus == .idle)
  await noSpeechSleeper.resumeAll()
  await returnTask.value
  #expect(noSpeechFixture.runtime.currentCapsuleStatus == .idle)
  #expect(await noSpeechSleeper.requestedDurations == requestedDurations)
  await noSpeechFixture.runtime.shutdown()
}

@Test @MainActor func DictationRuntimeReplaysLiveDictationWhenReenabled() async throws {
  let fixture = try await RuntimeFixture(finalText: "saved", capsuleEnabled: false)
  await fixture.runtime.awaitStartupAssessment()

  await fixture.runtime.toggle()
  #expect(fixture.runtime.currentCapsuleStatus == nil)

  fixture.appState.updatePreferences { $0.dictationCapsuleEnabled = true }
  fixture.runtime.preferencesDidChange()
  #expect(fixture.runtime.currentCapsuleStatus == .listening)

  await fixture.runtime.cancel()
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
}

@Test @MainActor
func DictationRuntimeDoesNotReplayBuiltInRepairNoOpWhenCapsuleIsReenabled() async throws {
  let fixture = try await RuntimeFixture(finalText: "saved", capsuleEnabled: false)
  await fixture.runtime.awaitStartupAssessment()
  fixture.admittedModelSettingsViewModel.perform(.repair)
  #expect(!fixture.admittedModelSettingsViewModel.isRepairOperationActive)

  fixture.appState.updatePreferences { $0.dictationCapsuleEnabled = true }
  fixture.runtime.preferencesDidChange()

  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.panel.isVisible)
  #expect(!fixture.admittedModelSettingsViewModel.isRepairOperationActive)
  await fixture.runtime.shutdown()
}

@Test @MainActor func DictationRuntimeForwardsLevelsOnlyToAnActiveVisibleCapsule() async throws {
  let fixture = try await RuntimeFixture(finalText: "saved", capsuleEnabled: false)
  await fixture.runtime.awaitStartupAssessment()

  await fixture.runtime.toggle()
  fixture.engine.emitLevel(0.8)
  #expect(fixture.runtime.capsuleController.waveformModel.energy == 0)

  fixture.appState.updatePreferences { $0.dictationCapsuleEnabled = true }
  fixture.runtime.preferencesDidChange()
  fixture.engine.emitLevel(0.8)
  #expect(fixture.runtime.capsuleController.waveformModel.energy > 0)

  await fixture.runtime.cancel()
  #expect(fixture.runtime.capsuleController.waveformModel.energy == 0)
  fixture.engine.emitLevel(1)
  #expect(fixture.runtime.capsuleController.waveformModel.energy == 0)
}

@Test @MainActor
func DictationRuntimeCaptureFeedbackRendersEarlyLevelAfterListening() async throws {
  let fixture = try await RuntimeFixture(finalText: "saved", capsuleEnabled: true)
  await fixture.runtime.awaitStartupAssessment()
  let startGate = DictationTestGate()
  fixture.engine.startGate = startGate

  let toggle = Task { await fixture.runtime.toggle() }
  await startGate.waitUntilWaiting()

  #expect(fixture.runtime.currentCapsuleStatus == .arming)
  #expect(fixture.runtime.capsuleController.waveformModel.energy == 0)

  fixture.engine.emitLevel(0.8)

  #expect(fixture.runtime.currentCapsuleStatus == .listening)
  #expect(fixture.runtime.capsuleController.waveformModel.energy > 0)

  await startGate.open()
  await toggle.value
  #expect(fixture.runtime.currentCapsuleStatus == .listening)
  #expect(fixture.runtime.capsuleController.waveformModel.energy > 0)
  await fixture.runtime.cancel()
}

@Test(.timeLimit(.minutes(1))) @MainActor
func DictationRuntimeKeepsStandbyUntilTheModifierHoldIsAccepted() async throws {
  let holdGate = DictationTestGate()
  let providerGate = DictationTestGate()
  let fixture = try await RuntimeFixture(
    finalText: "saved", capsuleEnabled: true,
    holdThreshold: .milliseconds(180), holdSleeper: { _ in await holdGate.wait() }
  )
  await fixture.runtime.awaitStartupAssessment()
  fixture.provider.gate = providerGate
  fixture.monitor.emit(.pressed(.rightOption))
  await fixture.runtime.shortcutController.drainEvents()
  await fixture.provider.waitUntilRequested()

  #expect(fixture.runtime.phase == .arming)
  #expect(fixture.runtime.currentCapsuleStatus == .idle)

  await holdGate.open()
  #expect(await waitForRuntimeCondition { fixture.runtime.currentCapsuleStatus == .arming })

  await providerGate.open()
  await fixture.runtime.shutdown()
}

@Test @MainActor
func DictationRuntimeCaptureFeedbackZeroLevelShowsQuietListening() async throws {
  let fixture = try await RuntimeFixture(finalText: "saved", capsuleEnabled: true)
  await fixture.runtime.awaitStartupAssessment()
  let startGate = DictationTestGate()
  fixture.engine.startGate = startGate

  let toggle = Task { await fixture.runtime.toggle() }
  await startGate.waitUntilWaiting()
  fixture.engine.emitLevel(0)

  #expect(fixture.runtime.currentCapsuleStatus == .listening)
  #expect(fixture.runtime.capsuleController.waveformModel.energy == 0)

  await startGate.open()
  await toggle.value
  await fixture.runtime.cancel()
}

@Test @MainActor
func DictationRuntimeCaptureFeedbackRespectsHiddenPreference() async throws {
  let fixture = try await RuntimeFixture(finalText: "saved", capsuleEnabled: false)
  await fixture.runtime.awaitStartupAssessment()
  let startGate = DictationTestGate()
  fixture.engine.startGate = startGate

  let toggle = Task { await fixture.runtime.toggle() }
  await startGate.waitUntilWaiting()
  #expect(fixture.runtime.currentCapsuleStatus == nil)

  fixture.engine.emitLevel(0.8)

  #expect(fixture.runtime.currentCapsuleStatus == nil)
  #expect(fixture.runtime.capsuleController.waveformModel.energy == 0)

  await startGate.open()
  await toggle.value
  #expect(fixture.runtime.currentCapsuleStatus == nil)
  #expect(fixture.runtime.capsuleController.waveformModel.energy == 0)
  await fixture.runtime.cancel()
}

@Test @MainActor
func DictationRuntimeCaptureFeedbackCancellationRejectsLateEnergyDuringSuspendedStart()
  async throws
{
  let fixture = try await RuntimeFixture(finalText: "saved", capsuleEnabled: true)
  await fixture.runtime.awaitStartupAssessment()
  let startGate = DictationTestGate()
  fixture.engine.startGate = startGate

  let toggle = Task { await fixture.runtime.toggle() }
  await startGate.waitUntilWaiting()
  fixture.engine.emitLevel(0.8)
  #expect(fixture.runtime.capsuleController.waveformModel.energy > 0)

  await fixture.runtime.cancel()
  let energyAfterCancellation = fixture.runtime.capsuleController.waveformModel.energy

  fixture.engine.emitLevel(1)
  #expect(fixture.runtime.capsuleController.waveformModel.energy == energyAfterCancellation)
  #expect(fixture.runtime.capsuleController.waveformModel.barHeights(
    at: Date().addingTimeInterval(1),
    reduceMotion: false
  ) == Array(
    repeating: DictationWaveformModel.minimumHeight,
    count: DictationWaveformModel.barCount
  ))

  await startGate.open()
  await toggle.value
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.waveformModel.energy == 0)
}

@Test @MainActor func DictationRuntimeIgnoresAStaleEngineCallbackAfterANewCapture() async throws {
  let fixture = try await RuntimeFixture(finalText: "saved", capsuleEnabled: true)
  await fixture.runtime.awaitStartupAssessment()

  await fixture.runtime.toggle()
  for _ in 0..<100 {
    if fixture.engine.captureCallbackCount == 1 { break }
    await Task.yield()
  }
  #expect(fixture.engine.captureCallbackCount == 1)
  fixture.engine.emitLevel(0.8)
  #expect(fixture.runtime.capsuleController.waveformModel.energy > 0)

  await fixture.runtime.toggle()
  await fixture.runtime.toggle()
  for _ in 0..<100 {
    if fixture.engine.captureCallbackCount == 2 { break }
    await Task.yield()
  }
  #expect(fixture.engine.captureCallbackCount == 2)
  #expect(fixture.runtime.capsuleController.currentContext.status == .listening)
  #expect(fixture.runtime.capsuleController.waveformModel.energy == 0)

  fixture.engine.emitLevel(fromCaptureAt: 0, value: 0.8)
  #expect(fixture.runtime.capsuleController.waveformModel.energy == 0)
  fixture.engine.emitLevel(fromCaptureAt: 1, value: 0.8)
  #expect(fixture.runtime.capsuleController.waveformModel.energy > 0)

  await fixture.runtime.cancel()
}

@Test @MainActor func DictationRuntimeUsesCoordinatorEventsAndAppliesModifierAfterTerminal() async throws {
  let fixture = try await RuntimeFixture(finalText: "saved")
  let replacement = DictationModifierKey.leftCommand
  await fixture.runtime.awaitStartupAssessment()
  #expect(!DictationRuntime.usesPeriodicObservation)

  await fixture.runtime.toggle()
  #expect(fixture.runtime.phase == .listening(mode: .smartCapture, engine: .standard))
  fixture.appState.preferences.dictationModifierKey = replacement
  fixture.runtime.preferencesDidChange()
  #expect(fixture.runtime.actualModifier != replacement)

  await fixture.runtime.toggle()
  await fixture.runtime.waitForTerminalSynchronization()
  #expect(fixture.runtime.actualModifier == replacement)
  #expect(fixture.runtime.phase != .finalizing)
}

@Test @MainActor func DictationRuntimeFocusedToolbarPersistsTheSelectedNoteDestination()
  async throws
{
  let fixture = try await RuntimeFixture(finalText: "Focused")
  let commands = EditorCommands()
  let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 80))
  let window = DictationKeyWindowProbe(
    contentRect: NSRect(x: 0, y: 0, width: 220, height: 100),
    styleMask: [.titled],
    backing: .buffered,
    defer: false
  )
  window.contentView = textView
  window.reportsKey = true
  commands.textView = textView
  fixture.editorRegistry.register(commands)
  window.makeFirstResponder(textView)
  let selected = try #require(fixture.appState.selectedNote)

  await fixture.runtime.toggle()
  await fixture.runtime.toggle()

  let record = try #require(fixture.history.records.first)
  #expect(record.mode == .focused)
  #expect(record.destination == .init(noteID: selected.id, title: selected.displayTitle))
  #expect(record.insertionOutcome == .saved)
}

@Test @MainActor func DictationRuntimeKeepsFocusedDestinationGuidanceStableAcrossSelectionChanges()
  async throws
{
  let travel = Note(title: "Travel plans")
  let shopping = Note(title: "Shopping")
  let fixture = try await RuntimeFixture(
    finalText: "Focused",
    capsuleEnabled: true,
    routingNotes: [travel, shopping]
  )
  let commands = EditorCommands()
  let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 80))
  let window = DictationKeyWindowProbe(
    contentRect: NSRect(x: 0, y: 0, width: 220, height: 100),
    styleMask: [.titled],
    backing: .buffered,
    defer: false
  )
  window.contentView = textView
  window.reportsKey = true
  commands.textView = textView
  fixture.editorRegistry.register(commands)
  window.makeFirstResponder(textView)
  await fixture.runtime.awaitStartupAssessment()

  #expect(fixture.runtime.destinationGuidanceCopy == "Click in this note to dictate here.")
  await fixture.runtime.toggle()
  #expect(fixture.runtime.destinationGuidanceCopy == "Dictating into Travel plans")
  #expect(
    fixture.runtime.capsuleController.currentContext.detailText
      == "Dictating into Travel plans"
  )
  #expect(fixture.runtime.capsuleController.currentContext.compactDetailText == "Travel plans")
  #expect(
    DictationCapsulePresentation(
      status: fixture.runtime.capsuleController.currentContext.status,
      context: fixture.runtime.capsuleController.currentContext
    ).voiceOverText
      == "Dictation listening. Dictating into Travel plans"
  )

  fixture.appState.select(shopping.id)
  #expect(fixture.runtime.destinationGuidanceCopy == "Dictating into Travel plans")
  #expect(
    fixture.runtime.capsuleController.currentContext.detailText
      == "Dictating into Travel plans"
  )

  await fixture.runtime.cancel()
  #expect(fixture.runtime.destinationGuidanceCopy == "Click in this note to dictate here.")
}

@Test @MainActor func DictationRuntimeLabelsGlobalCaptureAsSmartCapture() async throws {
  let fixture = try await RuntimeFixture(finalText: "Global", capsuleEnabled: true)
  await fixture.runtime.awaitStartupAssessment()

  await fixture.runtime.toggle()

  #expect(fixture.runtime.destinationGuidanceCopy == "Smart Capture")
  #expect(fixture.runtime.capsuleController.currentContext.detailText == "Smart Capture")
  #expect(fixture.runtime.capsuleController.currentContext.compactDetailText == "Smart Capture")
  await fixture.runtime.cancel()
}

@Test @MainActor func DictationRuntimeFocusedGlobalShortcutPersistsTheSelectedNoteDestination()
  async throws
{
  let fixture = try await RuntimeFixture(finalText: "Focused")
  let commands = EditorCommands()
  let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 80))
  let window = DictationKeyWindowProbe(
    contentRect: NSRect(x: 0, y: 0, width: 220, height: 100),
    styleMask: [.titled],
    backing: .buffered,
    defer: false
  )
  window.contentView = textView
  window.reportsKey = true
  commands.textView = textView
  fixture.editorRegistry.register(commands)
  window.makeFirstResponder(textView)
  let selected = try #require(fixture.appState.selectedNote)
  await fixture.runtime.awaitStartupAssessment()

  fixture.monitor.emit(.pressed(.rightOption))
  await fixture.runtime.shortcutController.drainEvents()
  for _ in 0..<20 {
    if case .listening = fixture.runtime.phase { break }
    await Task.yield()
  }
  fixture.monitor.emit(.released(.rightOption))
  await fixture.runtime.shortcutController.drainEvents()
  await fixture.runtime.waitForTerminalSynchronization()

  let record = try #require(fixture.history.records.first)
  #expect(record.mode == .focused)
  #expect(record.destination == .init(noteID: selected.id, title: selected.displayTitle))
  #expect(record.insertionOutcome == .saved)
}

@Test @MainActor func DictationRuntimeAppliesPendingModifierAfterSavedAndFailedSessions()
  async throws
{
  for finalText in ["saved", nil] as [String?] {
    let fixture = try await RuntimeFixture(finalText: finalText)
    await fixture.runtime.awaitStartupAssessment()
    let replacement = DictationModifierKey.leftCommand

    fixture.monitor.emit(.pressed(.rightOption))
    await fixture.runtime.shortcutController.drainEvents()
    for _ in 0..<20 {
      if case .listening = fixture.runtime.phase { break }
      await Task.yield()
    }
    if case .listening = fixture.runtime.phase {
      // Capture is active, not merely arming.
    } else {
      Issue.record("Expected listening phase, got \(fixture.runtime.phase)")
    }

    fixture.appState.updatePreferences { $0.dictationModifierKey = replacement }
    fixture.runtime.preferencesDidChange()
    fixture.monitor.emit(.released(.rightOption))
    await fixture.runtime.shortcutController.drainEvents()
    await fixture.runtime.waitForTerminalSynchronization()

    #expect(fixture.runtime.actualModifier == replacement)
    if finalText == nil {
      #expect(fixture.runtime.phase == .failed("No speech detected."))
    } else {
      guard case .saved(let destination) = fixture.runtime.phase else {
        Issue.record("Expected saved Inbox phase, got \(fixture.runtime.phase)")
        continue
      }
      #expect(destination.title == "Inbox")
    }
  }
}

@Test @MainActor func DictationRuntimeDeniedModifierChangePreservesActiveAndStoredModifier()
  async throws
{
  let fixture = try await RuntimeFixture(finalText: "saved")
  await fixture.runtime.awaitStartupAssessment()
  let old = fixture.appState.preferences.dictationModifierKey
  fixture.monitor.accessGranted = false
  fixture.monitor.requestAccessResult = false

  let changed = await fixture.runtime.changeModifier(to: .leftCommand)

  #expect(!changed)
  #expect(fixture.runtime.actualModifier == old)
  #expect(fixture.appState.preferences.dictationModifierKey == old)
  #expect(fixture.monitor.stopCount == 0)
}

@Test @MainActor func DictationRuntimeEnablesStoredModifierAfterAccessIsGranted()
  async throws
{
  let fixture = try await RuntimeFixture(
    finalText: "saved",
    preferredModifier: .leftCommand,
    monitorAccessGranted: false,
    monitorRequestAccessResult: false
  )
  await fixture.runtime.awaitStartupAssessment()

  #expect(fixture.monitor.requestCount == 0)
  #expect(fixture.runtime.modifierMonitorState == .unauthorized)
  #expect(fixture.runtime.actualModifier == nil)
  #expect(fixture.appState.preferences.dictationModifierKey == .leftCommand)

  fixture.monitor.accessGranted = true
  fixture.runtime.applicationDidBecomeActive()
  #expect(fixture.runtime.modifierMonitorState == .running)
  #expect(fixture.runtime.actualModifier == .leftCommand)
  #expect(fixture.appState.preferences.dictationModifierKey == .leftCommand)
}

@Test @MainActor func DictationRuntimeKeepsIdleCapsuleShortcutReadinessTruthfulOnActivation()
  async throws
{
  let fixture = try await RuntimeFixture(
    finalText: "saved",
    capsuleEnabled: true,
    preferredModifier: .leftCommand,
    monitorAccessGranted: false,
    monitorRequestAccessResult: false
  )
  await fixture.runtime.awaitStartupAssessment()

  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(
    fixture.runtime.capsuleController.presentationModel.voiceOverLabel
      == "Fleck global shortcut unavailable. Enable Input Monitoring to use Left Command. "
        + "Turn on Fleck, then return here."
  )

  fixture.monitor.accessGranted = true
  fixture.runtime.applicationDidBecomeActive()

  #expect(fixture.runtime.modifierMonitorState == .running)
  #expect(
    fixture.runtime.capsuleController.presentationModel.voiceOverLabel
      == "Fleck dictation ready. Hold Left Command to dictate. Double-tap for hands-free."
  )

  fixture.appState.preferences.dictationModifierKey = .rightControl
  fixture.runtime.preferencesDidChange()

  #expect(fixture.runtime.actualModifier == .rightControl)
  #expect(
    fixture.runtime.capsuleController.presentationModel.voiceOverLabel
      == "Fleck dictation ready. Hold Right Control to dictate. Double-tap for hands-free."
  )
}

@Test @MainActor func DictationRuntimeRefreshesIdleCapsuleAfterSettingsModifierChange()
  async throws
{
  let fixture = try await RuntimeFixture(
    finalText: "saved",
    capsuleEnabled: true,
    preferredModifier: .leftCommand
  )
  await fixture.runtime.awaitStartupAssessment()

  let changed = await fixture.runtime.changeModifier(to: .rightControl)

  #expect(changed)
  #expect(fixture.runtime.actualModifier == .rightControl)
  #expect(
    fixture.runtime.capsuleController.presentationModel.voiceOverLabel
      == "Fleck dictation ready. Hold Right Control to dictate. Double-tap for hands-free."
  )
}

@Test @MainActor func DictationRuntimeModifierRecoveryReturnsSettingsOnlyWhenAccessIsDenied()
  async throws
{
  let denied = try await RuntimeFixture(
    finalText: "saved",
    monitorAccessGranted: false,
    monitorRequestAccessResult: false
  )
  await denied.runtime.awaitStartupAssessment()

  let recovery = await denied.runtime.recoverModifierMonitoring()

  #expect(recovery?.pane == .inputMonitoring)
  #expect(denied.monitor.requestCount == 1)
  #expect(denied.runtime.modifierMonitorState == .unauthorized)
  #expect(denied.runtime.actualModifier == nil)

  let granted = try await RuntimeFixture(
    finalText: "saved",
    monitorAccessGranted: false,
    monitorRequestAccessResult: true
  )
  await granted.runtime.awaitStartupAssessment()

  let noRecovery = await granted.runtime.recoverModifierMonitoring()

  #expect(noRecovery == nil)
  #expect(granted.monitor.requestCount == 1)
  #expect(granted.runtime.modifierMonitorState == .running)
  #expect(granted.runtime.actualModifier == .rightOption)
}

@Test @MainActor func DictationRuntimeShortcutHelpActionRequestsThenOpensOrRetriesAsNeeded()
  async throws
{
  let denied = try await RuntimeFixture(
    finalText: "saved",
    monitorAccessGranted: false,
    monitorRequestAccessResult: false
  )
  await denied.runtime.awaitStartupAssessment()
  var deniedSettings: [DictationSystemSettingsAction] = []

  await denied.runtime.performModifierShortcutRecovery {
    deniedSettings.append($0)
  }

  #expect(denied.monitor.requestCount == 1)
  #expect(deniedSettings.map(\.pane) == [.inputMonitoring])
  #expect(
    deniedSettings.first?.url.absoluteString
      == "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
  )
  #expect(denied.runtime.modifierMonitorState == .unauthorized)

  let firstRequestGranted = try await RuntimeFixture(
    finalText: "saved",
    monitorAccessGranted: false,
    monitorRequestAccessResult: true
  )
  await firstRequestGranted.runtime.awaitStartupAssessment()
  var grantedSettings: [DictationSystemSettingsAction] = []

  await firstRequestGranted.runtime.performModifierShortcutRecovery {
    grantedSettings.append($0)
  }

  #expect(firstRequestGranted.monitor.requestCount == 1)
  #expect(grantedSettings.isEmpty)
  #expect(firstRequestGranted.runtime.modifierMonitorState == .running)
  await firstRequestGranted.runtime.performModifierShortcutRecovery {
    grantedSettings.append($0)
  }
  #expect(firstRequestGranted.monitor.requestCount == 1)
  #expect(grantedSettings.isEmpty)

  let failed = try await RuntimeFixture(finalText: "saved")
  await failed.runtime.awaitStartupAssessment()
  failed.monitor.publish(.failed)
  await failed.runtime.shortcutController.drainEvents()
  var failedSettings: [DictationSystemSettingsAction] = []

  await failed.runtime.performModifierShortcutRecovery {
    failedSettings.append($0)
  }

  #expect(failedSettings.isEmpty)
  #expect(failed.monitor.requestCount == 0)
  #expect(failed.runtime.modifierMonitorState == .running)
}

@Test @MainActor func DictationRuntimeNeverRequestsModifierMonitoringAtStartup() async throws {
  let fixture = try await RuntimeFixture(
    finalText: "saved",
    monitorAccessGranted: false,
    monitorRequestAccessResult: true
  )

  await fixture.runtime.awaitStartupAssessment()
  fixture.runtime.preferencesDidChange()

  #expect(fixture.monitor.requestCount == 0)
  #expect(fixture.runtime.modifierMonitorState == .unauthorized)
  #expect(fixture.runtime.actualModifier == nil)
}

@Test @MainActor func DictationRuntimeRunningMonitorChangesWithoutRestart()
  async throws
{
  let fixture = try await RuntimeFixture(finalText: "saved")
  await fixture.runtime.awaitStartupAssessment()
  fixture.monitor.startError = DictationSettingsTestError.failed

  let changed = await fixture.runtime.changeModifier(to: .leftCommand)

  #expect(changed)
  #expect(fixture.runtime.actualModifier == .leftCommand)
  #expect(fixture.appState.preferences.dictationModifierKey == .leftCommand)
  #expect(fixture.monitor.startCount == 1)
  #expect(fixture.monitor.stopCount == 0)
}

@Test @MainActor func DictationRuntimeFailedRestartPreservesStoredSemanticModifier()
  async throws
{
  let fixture = try await RuntimeFixture(finalText: "saved")
  await fixture.runtime.awaitStartupAssessment()
  let old = fixture.appState.preferences.dictationModifierKey
  fixture.monitor.publish(.failed)
  await fixture.runtime.shortcutController.drainEvents()
  fixture.monitor.startError = DictationSettingsTestError.failed

  let changed = await fixture.runtime.changeModifier(to: .leftCommand)

  #expect(!changed)
  #expect(fixture.appState.preferences.dictationModifierKey == old)
  #expect(fixture.runtime.shortcutController.registeredModifier == old)
  #expect(fixture.runtime.actualModifier == nil)
}

@Test @MainActor func DictationRecoveryRemainsReachableWhenCapsuleIsDisabled()
  async throws
{
  let fixture = try await RuntimeFixture(finalText: "recoverable", capsuleEnabled: false)

  await fixture.runtime.toggle()
  await fixture.runtime.toggle()

  #expect(fixture.runtime.currentCapsuleStatus == nil)
  #expect(fixture.runtime.recoveryAction == .undo)
  #expect(fixture.runtime.recoveryCommand == .init(title: "Undo", isEnabled: true))

  await fixture.runtime.performRecoveryAction()

  #expect(fixture.runtime.recoveryAction == nil)
  #expect(!fixture.runtime.recoveryCommand.isEnabled)
}

@Test @MainActor func DictationRecoveryCommandDisablesWhileShortcutIsArmed()
  async throws
{
  let fixture = try await RuntimeFixture(finalText: "recoverable")

  await fixture.runtime.toggle()
  await fixture.runtime.toggle()
  let session = try #require(fixture.runtime.coordinator.beginShortcut(editor: nil))

  #expect(!fixture.runtime.recoveryCommand.isEnabled)

  await fixture.runtime.coordinator.cancelShortcut(session)
  #expect(fixture.runtime.recoveryCommand.isEnabled)
}

@Test @MainActor func DictationRuntimePreflightsDeniedMicrophoneAndSpeechPermissions()
  async throws
{
  for (microphone, speech, expectedPane, expectedTitle) in [
    (
      DictationPermissionStatus.denied,
      DictationPermissionStatus.authorized,
      DictationPrivacyPane.microphone,
      "Open Microphone Settings"
    ),
    (
      DictationPermissionStatus.authorized,
      DictationPermissionStatus.denied,
      DictationPrivacyPane.speechRecognition,
      "Open Speech Recognition Settings"
    ),
  ] {
    let availability = DictationAvailability.evaluate(.init(
      osMajorVersion: 26,
      architecture: .appleSilicon,
      microphonePermission: microphone,
      speechPermission: speech,
      appleOnDeviceRecognitionSupported: true,
      enhancedModelReady: false,
      foundationModelAvailable: true
    ))
    let fixture = try await RuntimeFixture(
      finalText: nil,
      capsuleEnabled: true,
      availability: availability
    )
    fixture.runtime.capsuleController.setReduceMotionOverrideForTesting(true)
    await fixture.runtime.awaitStartupAssessment()

    await fixture.runtime.toggle()

    guard case .failed(let message) = fixture.runtime.phase else {
      Issue.record("Expected permission preflight failure")
      continue
    }
    #expect(message == availability.standardFailureCopy)
    #expect(fixture.runtime.permissionRecoveryActions().map(\.pane) == [expectedPane])
    #expect(fixture.runtime.captureFailure?.message == message)
    #expect(fixture.runtime.captureFailure?.actions.map(\.title) == [expectedTitle])
    #expect(fixture.provider.requestCount == 0)
    let presentation = try #require(
      fixture.runtime.capsuleController.errorPresentationModel.presentation
    )
    #expect(presentation.kind == (expectedPane == .microphone ? .microphone : .speechRecognition))
    #expect(presentation.message == (expectedPane == .microphone
      ? "Microphone blocked" : "Speech access blocked"))
    #expect(presentation.actionTitle == "Settings")
    let systemPaneURL = DictationSystemSettingsAction(pane: expectedPane).url
    var openedURL: URL?
    fixture.runtime.installSystemSettingsURLOpenerForTesting { url in
      openedURL = url
      return true
    }
    var settingsOpened = false
    fixture.runtime.installOpenSettingsBridge { settingsOpened = true }
    try clickRuntimeRetryThroughNativeHitTest(fixture.runtime, eventNumber: 800)
    #expect(await waitForRuntimeCondition { openedURL == systemPaneURL })
    #expect(!settingsOpened)
    #expect(fixture.runtime.consumePendingSettingsSection() == nil)
    #expect(fixture.provider.requestCount == 0)
    await fixture.runtime.shutdown()
  }
}

@Test @MainActor func DictationRuntimePreflightsUnavailableOnDeviceRecognizer()
  async throws
{
  let availability = DictationAvailability.evaluate(.init(
    osMajorVersion: 26,
    architecture: .appleSilicon,
    microphonePermission: .authorized,
    speechPermission: .authorized,
    appleOnDeviceRecognitionSupported: false,
    enhancedModelReady: false,
    foundationModelAvailable: true
  ))
  let fixture = try await RuntimeFixture(finalText: nil, availability: availability)

  await fixture.runtime.toggle()

  #expect(
    fixture.runtime.phase
      == .failed(
        "Standard — Apple Speech is unavailable because on-device English recognition is not installed or supported."
      )
  )
  #expect(fixture.runtime.permissionRecoveryActions().isEmpty)
  #expect(
    fixture.runtime.captureFailure?.message
      == "Standard — Apple Speech is unavailable because on-device English recognition is not installed or supported."
  )
  #expect(fixture.runtime.captureFailure?.actions.isEmpty == true)
  #expect(fixture.provider.requestCount == 0)
}

@Test @MainActor func DictationRuntimePreflightFailureUsesProtectedCapsuleReturnTimer()
  async throws
{
  let availability = RuntimeAvailabilityBox(.evaluate(.init(
    osMajorVersion: 26,
    architecture: .appleSilicon,
    microphonePermission: .denied,
    speechPermission: .authorized,
    appleOnDeviceRecognitionSupported: true,
    enhancedModelReady: false,
    foundationModelAvailable: true
  )))
  let sleeper = RuntimeCapsuleSleeper()
  let fixture = try await RuntimeFixture(
    finalText: "Saved",
    capsuleEnabled: true,
    availabilityProvider: { availability.value },
    capsuleSleeper: { duration in await sleeper.sleep(duration) }
  )
  await fixture.runtime.awaitStartupAssessment()

  await fixture.runtime.toggle()

  guard
    fixture.runtime.currentCapsuleStatus
      == .failed(availability.value.standardFailureCopy ?? "")
  else {
    Issue.record("Expected preflight failure capsule")
    return
  }
  #expect(
    fixture.runtime.capsuleController.errorPresentationModel.presentation?.kind == .microphone
  )
  #expect(
    fixture.runtime.capsuleController.errorPresentationModel.presentation?.actionTitle == "Settings"
  )
  #expect(await sleeper.requestedDurations.isEmpty)

  availability.value = .evaluate(.init(
    osMajorVersion: 26,
    architecture: .appleSilicon,
    microphonePermission: .authorized,
    speechPermission: .authorized,
    appleOnDeviceRecognitionSupported: true,
    enhancedModelReady: false,
    foundationModelAvailable: true
  ))
  await fixture.runtime.toggle()
  #expect(fixture.runtime.currentCapsuleStatus == .listening)
  #expect(await sleeper.requestedDurations.isEmpty)

  await sleeper.resumeAll()
  await Task.yield()
  #expect(fixture.runtime.currentCapsuleStatus == .listening)
  await fixture.runtime.cancel()
}

@Test @MainActor func DictationRuntimeClearsVisiblePreflightFailureOnRetryAndSuccess()
  async throws
{
  let availability = RuntimeAvailabilityBox(.evaluate(.init(
    osMajorVersion: 26,
    architecture: .appleSilicon,
    microphonePermission: .denied,
    speechPermission: .authorized,
    appleOnDeviceRecognitionSupported: true,
    enhancedModelReady: false,
    foundationModelAvailable: true
  )))
  let fixture = try await RuntimeFixture(
    finalText: "Saved",
    availabilityProvider: { availability.value }
  )

  await fixture.runtime.toggle()
  #expect(fixture.runtime.captureFailure != nil)

  availability.value = .evaluate(.init(
    osMajorVersion: 26,
    architecture: .appleSilicon,
    microphonePermission: .authorized,
    speechPermission: .authorized,
    appleOnDeviceRecognitionSupported: true,
    enhancedModelReady: false,
    foundationModelAvailable: true
  ))
  await fixture.runtime.toggle()

  #expect(fixture.runtime.captureFailure == nil)
  #expect(fixture.runtime.phase == .listening(mode: .smartCapture, engine: .standard))

  await fixture.runtime.toggle()
  #expect(fixture.runtime.captureFailure == nil)
}

@Test @MainActor func DictationRuntimePublishesGlobalPermissionFailureInNotesPanel()
  async throws
{
  let availability = DictationAvailability.evaluate(.init(
    osMajorVersion: 26,
    architecture: .appleSilicon,
    microphonePermission: .denied,
    speechPermission: .authorized,
    appleOnDeviceRecognitionSupported: true,
    enhancedModelReady: false,
    foundationModelAvailable: true
  ))
  let fixture = try await RuntimeFixture(finalText: nil, availability: availability)
  fixture.provider.error = DictationFailure.permissionDenied
  await fixture.runtime.awaitStartupAssessment()

  fixture.monitor.emit(.pressed(.rightOption))
  await fixture.runtime.shortcutController.drainEvents()
  for _ in 0..<20 {
    if fixture.runtime.captureFailure != nil { break }
    await Task.yield()
  }

  #expect(fixture.runtime.captureFailure?.message == availability.standardFailureCopy)
  #expect(
    fixture.runtime.captureFailure?.actions.map(\.title)
      == ["Open Microphone Settings"]
  )
}

@Test @MainActor func DictationRuntimeShutdownAwaitsCancelledStartupAssessment() async throws {
  let fixture = try await RuntimeFixture(finalText: "saved", startupBlocked: true)
  await fixture.startupGate.waitUntilWaiting()
  let completed = RuntimeCompletionProbe()

  let shutdown = Task {
    await fixture.runtime.shutdown()
    await completed.complete()
  }
  await Task.yield()
  #expect(!(await completed.isComplete))

  await fixture.startupGate.open()
  await shutdown.value
  #expect(await completed.isComplete)
}

@Test @MainActor func DictationRuntimeShutdownAwaitsSuspendedProviderAndLateRelease() async throws {
  let fixture = try await RuntimeFixture(finalText: "saved")
  let providerGate = DictationTestGate()
  let releaseGate = DictationTestGate()
  fixture.provider.gate = providerGate
  fixture.engine.releaseGate = releaseGate
  let starting = Task { await fixture.runtime.toggle() }
  await fixture.provider.waitUntilRequested()
  let completed = RuntimeCompletionProbe()

  let shutdown = Task {
    await fixture.runtime.shutdown()
    await completed.complete()
  }
  await Task.yield()
  #expect(!(await completed.isComplete))

  await providerGate.open()
  await releaseGate.waitUntilWaiting()
  #expect(!(await completed.isComplete))
  await releaseGate.open()
  await starting.value
  await shutdown.value
  #expect(fixture.engine.releaseCount == 1)
}

@Test @MainActor func DictationRuntimeShutdownAwaitsSuspendedFinishAndLateRelease() async throws {
  let fixture = try await RuntimeFixture(finalText: "saved")
  let finishGate = DictationTestGate()
  let releaseGate = DictationTestGate()
  fixture.engine.finishGate = finishGate
  fixture.engine.releaseGate = releaseGate
  await fixture.runtime.toggle()
  let finishing = Task { await fixture.runtime.toggle() }
  await finishGate.waitUntilWaiting()
  let completed = RuntimeCompletionProbe()

  let shutdown = Task {
    await fixture.runtime.shutdown()
    await completed.complete()
  }
  await Task.yield()
  #expect(!(await completed.isComplete))

  await finishGate.open()
  await releaseGate.waitUntilWaiting()
  #expect(!(await completed.isComplete))
  await releaseGate.open()
  await finishing.value
  await shutdown.value
  #expect(fixture.engine.releaseCount == 1)
}

@Test @MainActor func DictationRuntimeShutdownIsIdempotentAndDoesNotRetainRuntime() async throws {
  let fixture = try await RuntimeFixture(finalText: "saved")
  var runtime: DictationRuntime? = fixture.runtime
  weak let weakRuntime = runtime
  await runtime?.shutdown()
  await runtime?.shutdown()
  #expect(runtime?.shutdownCount == 1)
  runtime = nil
  fixture.releaseRuntime()
  await Task.yield()
  #expect(weakRuntime == nil)
}

@Test @MainActor
func DictationRuntimeStopsResourceMonitoringBeforeDrainAndCoolsAfterDrain() async throws {
  let lifecycle = RuntimeResourceLifecycleProbe()
  let fixture = try await RuntimeFixture(
    finalText: "saved",
    resourceLifecycle: lifecycle
  )
  await fixture.runtime.toggle()

  let releaseGate = DictationTestGate()
  fixture.engine.releaseGate = releaseGate
  let shutdown = Task { await fixture.runtime.shutdown() }
  await releaseGate.waitUntilWaiting()

  #expect(lifecycle.events == [.monitorStarted, .monitorStopped])

  await releaseGate.open()
  await shutdown.value

  #expect(lifecycle.events == [
    .monitorStarted,
    .monitorStopped,
    .engineReleased,
    .forceCold,
  ])

  await fixture.runtime.shutdown()
  #expect(lifecycle.events == [
    .monitorStarted,
    .monitorStopped,
    .engineReleased,
    .forceCold,
  ])
}

@Test @MainActor
func DictationRuntimeDeinitDrainsStartupBeforeCoolingWithoutRetainingRuntime()
  async throws
{
  let lifecycle = RuntimeResourceLifecycleProbe()
  let fixture = try await RuntimeFixture(
    finalText: "saved",
    startupBlocked: true,
    resourceLifecycle: lifecycle
  )
  await fixture.startupGate.waitUntilWaiting()

  var runtime: DictationRuntime? = fixture.runtime
  weak let weakRuntime = runtime
  fixture.releaseRuntime()
  runtime = nil

  await lifecycle.monitorStoppedGate.wait()
  #expect(weakRuntime == nil)
  #expect(lifecycle.events == [.monitorStarted, .monitorStopped])

  await Task.yield()
  #expect(lifecycle.events == [.monitorStarted, .monitorStopped])

  await fixture.startupGate.open()
  await lifecycle.forceColdGate.wait()
  #expect(lifecycle.events == [
    .monitorStarted,
    .monitorStopped,
    .forceCold,
  ])

  await Task.yield()
  await Task.yield()
  #expect(lifecycle.events == [
    .monitorStarted,
    .monitorStopped,
    .forceCold,
  ])
}

@Test @MainActor
func DictationRuntimeDeinitStopsAndCoolsWhenFinalReleaseHappensOffMainActor()
  async throws
{
  let lifecycle = RuntimeResourceLifecycleProbe()
  let fixture = try await RuntimeFixture(
    finalText: "saved",
    startupBlocked: true,
    resourceLifecycle: lifecycle
  )
  await fixture.startupGate.waitUntilWaiting()

  weak let weakRuntime = fixture.runtime
  let releaseBox = RuntimeOffActorReleaseBox(runtime: fixture.runtime)
  fixture.releaseRuntime()
  let release = Task.detached {
    releaseBox.release()
  }

  await lifecycle.monitorStoppedGate.wait()
  await release.value
  #expect(weakRuntime == nil)
  #expect(lifecycle.events == [.monitorStarted, .monitorStopped])

  await Task.yield()
  #expect(lifecycle.events == [.monitorStarted, .monitorStopped])

  await fixture.startupGate.open()
  await lifecycle.forceColdGate.wait()
  #expect(lifecycle.events == [
    .monitorStarted,
    .monitorStopped,
    .forceCold,
  ])

  await Task.yield()
  await Task.yield()
  #expect(lifecycle.events == [
    .monitorStarted,
    .monitorStopped,
    .forceCold,
  ])
}

@Test @MainActor func DictationRuntimeRegistersEscapeDuringSuspendedCaptureStartup()
  async throws
{
  let fixture = try await RuntimeFixture(finalText: "saved")
  let providerGate = DictationTestGate()
  fixture.provider.gate = providerGate
  let starting = Task { await fixture.runtime.toggle() }
  await fixture.provider.waitUntilRequested()

  #expect(fixture.runtime.phase == .arming)
  #expect(fixture.escapeRegistrar.registerCount == 1)
  #expect(fixture.escapeRegistrar.isRegistered)

  fixture.escapeRegistrar.emit()
  await providerGate.open()
  await starting.value
  for _ in 0..<100 where fixture.runtime.phase != .idle {
    await Task.yield()
  }
  #expect(fixture.runtime.phase == .idle)
  #expect(fixture.engine.cancelCount == 1)
  #expect(fixture.escapeRegistrar.unregisterCount == 1)
}

@Test @MainActor func DictationRuntimeEscapeIsOnceOnlyAndInactiveOutsideCapture() async throws {
  let fixture = try await RuntimeFixture(finalText: "saved")
  fixture.escapeRegistrar.emit()
  #expect(fixture.engine.cancelCount == 0)

  await fixture.runtime.toggle()
  fixture.escapeRegistrar.emit()
  fixture.escapeRegistrar.emit()
  for _ in 0..<100 where fixture.runtime.phase != .idle {
    await Task.yield()
  }

  #expect(fixture.runtime.phase == .idle)
  #expect(fixture.engine.cancelCount == 1)
  #expect(fixture.escapeRegistrar.registerCount == 1)
  #expect(fixture.escapeRegistrar.unregisterCount == 1)
  fixture.escapeRegistrar.emit()
  await Task.yield()
  #expect(fixture.engine.cancelCount == 1)
}

@Test @MainActor func DictationRuntimeQueuedEscapeCannotCancelNextCapture() async throws {
  let queue = RuntimeEscapeOperationQueue()
  let fixture = try await RuntimeFixture(
    finalText: "saved",
    scheduleEscapeCancellation: { operation in queue.append(operation) }
  )
  await fixture.runtime.toggle()
  fixture.escapeRegistrar.emit()
  fixture.escapeRegistrar.emit()
  #expect(queue.count == 1)

  await fixture.runtime.cancel()
  await fixture.runtime.toggle()
  #expect(fixture.runtime.phase == .listening(mode: .smartCapture, engine: .standard))

  await queue.runFirst()
  #expect(fixture.runtime.phase == .listening(mode: .smartCapture, engine: .standard))

  fixture.escapeRegistrar.emit()
  await queue.runFirst()
  #expect(fixture.runtime.phase == .idle)
}

@Test @MainActor func DictationRuntimePinsEffectiveModifierForEscapeCapture() async throws {
  let fixture = try await RuntimeFixture(
    finalText: "saved",
    preferredModifier: .rightOption
  )
  await fixture.runtime.awaitStartupAssessment()
  #expect(fixture.runtime.actualModifier == .rightOption)

  await fixture.runtime.toggle()
  fixture.appState.preferences.dictationModifierKey = .leftControl

  #expect(fixture.escapeRegistrar.registeredModifiers == [.rightOption])
  await fixture.runtime.cancel()
  #expect(fixture.escapeRegistrar.unregisterCount == 1)
}

@Test @MainActor func DictationRuntimeEscapeRegistrationFailureWarnsWithoutStoppingCapture()
  async throws
{
  let fixture = try await RuntimeFixture(
    finalText: "saved",
    escapeRegisterError: GlobalHoldShortcut.RegistrationError.system(-70)
  )

  await fixture.runtime.toggle()

  #expect(fixture.runtime.phase == .listening(mode: .smartCapture, engine: .standard))
  #expect(fixture.escapeRegistrar.registerCount == 1)
  #expect(fixture.engine.finishCount == 0)
  #expect(fixture.engine.cancelCount == 0)
  #expect(fixture.history.records.isEmpty)
  #expect(fixture.appState.saveError
    == "Escape cancellation could not be enabled for this recording. Use Cancel Dictation.")

  fixture.escapeRegistrar.emit()
  await Task.yield()
  #expect(fixture.engine.cancelCount == 0)
  await fixture.runtime.cancel()
  #expect(fixture.engine.cancelCount == 1)
  #expect(fixture.escapeRegistrar.registerCount == 1)
}

@Test @MainActor func DictationRuntimeShutdownCleansRuntimeOwnedEscapeOnce() async throws {
  let fixture = try await RuntimeFixture(finalText: "saved")
  await fixture.runtime.toggle()

  await fixture.runtime.shutdown()
  await fixture.runtime.shutdown()

  #expect(fixture.escapeRegistrar.unregisterCount == 1)
  #expect(fixture.escapeRegistrar.eventHandler == nil)
}

@Test @MainActor func DictationRuntimeReportsEscapeCleanupFailureAndRetriesAtShutdown()
  async throws
{
  let fixture = try await RuntimeFixture(finalText: "saved")
  await fixture.runtime.toggle()
  fixture.escapeRegistrar.unregisterError =
    GlobalHoldShortcut.RegistrationError.system(-71)

  await fixture.runtime.cancel()

  #expect(fixture.escapeRegistrar.unregisterCount == 1)
  #expect(fixture.appState.saveError
    == "Escape cancellation could not be disabled. The shortcut may remain reserved until Fleck quits.")

  fixture.escapeRegistrar.unregisterError = nil
  await fixture.runtime.shutdown()
  #expect(fixture.escapeRegistrar.unregisterCount == 2)
  #expect(!fixture.escapeRegistrar.isRegistered)
}

private func historyRecord(
  raw: String,
  cleaned: String?,
  cleanup: DictationCleanupOutcome
) -> DictationHistoryRecord {
  DictationHistoryRecord(
    id: UUID(),
    mode: .smartCapture,
    engine: .standard,
    startedAt: Date(timeIntervalSince1970: 1),
    completedAt: Date(timeIntervalSince1970: 2),
    rawTranscript: raw,
    cleanedTranscript: cleaned,
    cleanupOutcome: cleanup,
    insertionOutcome: .saved
  )
}

private enum DictationSettingsTestError: Error {
  case failed
}

@MainActor
private func focusRuntimeEditor(
  _ fixture: RuntimeFixture
) -> (commands: EditorCommands, window: NSWindow) {
  let commands = EditorCommands()
  let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 80))
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 220, height: 100),
    styleMask: [.titled],
    backing: .buffered,
    defer: false
  )
  window.contentView = textView
  commands.textView = textView
  fixture.editorRegistry.register(commands)
  window.makeFirstResponder(textView)
  return (commands, window)
}

private actor DictationTestGate {
  private var openState = false
  private var waiters: [CheckedContinuation<Void, Never>] = []
  private var observers: [CheckedContinuation<Void, Never>] = []

  func wait() async {
    guard !openState else { return }
    let current = observers
    observers.removeAll()
    current.forEach { $0.resume() }
    await withCheckedContinuation { waiters.append($0) }
  }

  func waitUntilWaiting() async {
    guard waiters.isEmpty else { return }
    await withCheckedContinuation { observers.append($0) }
  }

  func open() {
    openState = true
    let current = waiters
    waiters.removeAll()
    current.forEach { $0.resume() }
  }
}

private actor DictationOperationLog {
  private(set) var values: [String] = []

  func append(_ value: String) {
    values.append(value)
  }
}

private enum RuntimeResourceLifecycleEvent: Equatable {
  case monitorStarted
  case monitorStopped
  case engineReleased
  case forceCold
}

@MainActor
private final class RuntimeResourceLifecycleProbe {
  private(set) var events: [RuntimeResourceLifecycleEvent] = []
  let monitorStoppedGate = DictationTestGate()
  let forceColdGate = DictationTestGate()

  func append(_ event: RuntimeResourceLifecycleEvent) {
    events.append(event)
    switch event {
    case .monitorStopped:
      Task { await monitorStoppedGate.open() }
    case .forceCold:
      Task { await forceColdGate.open() }
    case .monitorStarted, .engineReleased:
      break
    }
  }
}

private final class RuntimeOffActorReleaseBox: @unchecked Sendable {
  private var runtime: DictationRuntime?

  init(runtime: DictationRuntime) {
    self.runtime = runtime
  }

  func release() {
    runtime = nil
  }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["FLECK_CONTROL_FOCUS_CAPTURE_DIR"] != nil))
@MainActor
func settingsScrollEdgeBlurRendersOffByDefaultWhenRequested() async throws {
  let previousAccessibility = enableSettingsAccessibility()
  defer { restoreSettingsAccessibility(previousAccessibility) }
  let directory = try #require(
    ProcessInfo.processInfo.environment["FLECK_CONTROL_FOCUS_CAPTURE_DIR"]
  )
  try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
  for (name, appearance, size) in [
    ("light", NSAppearance.Name.aqua, DynamicTypeSize.large),
    ("dark", NSAppearance.Name.darkAqua, .large),
    ("larger-text", NSAppearance.Name.aqua, .accessibility5),
  ] {
    let fixture = try await RuntimeFixture(
      finalText: nil,
      monitorAccessGranted: false,
      monitorRequestAccessResult: false,
      permissionController: DictationPermissionController(
        microphoneStatus: { .denied },
        speechStatus: { .denied }
      )
    )
    defer { fixture.releaseRuntime() }
    let host = NSHostingView(
      rootView: SettingsView(runtime: fixture.runtime)
        .environmentObject(fixture.appState)
        .environment(\.dynamicTypeSize, size)
        .environment(\.colorScheme, appearance == .darkAqua ? .dark : .light)
        .environment(\.fleckThemeSnapshot, .resolve(
          colorTheme: .monochrome,
          mode: appearance == .darkAqua ? .dark : .light,
          systemAppearance: appearance == .darkAqua ? .dark : .light,
          reduceTransparency: false,
          increasedContrast: false
        ))
    )
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 840, height: 600),
      styleMask: [.titled], backing: .buffered, defer: false
    )
    window.appearance = NSAppearance(named: appearance)
    window.contentView = host
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
    defer {
      window.contentView = nil
      window.orderOut(nil)
    }
    await settleSettingsHost(host)
    let sidebar = try #require(settingsSidebarTableView(of: host) as? NSOutlineView)
    let row = try #require(settingsSidebarRow(.appearance, in: sidebar))
    sidebar.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    NotificationCenter.default.post(name: NSTableView.selectionDidChangeNotification, object: sidebar)
    await settleSettingsHost(host)
    #expect(!fixture.appState.preferences.showScrollEdgeBlur)
    #expect(
      fixture.appState.preferences.scrollEdgeBlurAmount
        == AppPreferences.defaultScrollEdgeBlurAmount
    )
    let toggleProbe = try #require(
      settingsSearchProbe("settings-search-target-appearance-scroll-edge-blur", in: host)
    )
    let amountProbe = try #require(
      settingsSearchProbe("settings-search-target-appearance-scroll-edge-blur-amount", in: host)
    )
    _ = amountProbe.scrollToVisible(amountProbe.bounds.insetBy(dx: 0, dy: -12))
    await settleSettingsHost(host)
    let sidebarScroll = try #require(settingsScrollViewAncestor(of: sidebar))
    let detailScroll = try #require(
      settingsHostedScrollViews(of: host).first { $0 !== sidebarScroll }
    )
    let detailFrame = detailScroll.convert(detailScroll.bounds, to: nil)
    let toggleFrame = toggleProbe.convert(toggleProbe.bounds, to: nil)
    let amountFrame = amountProbe.convert(amountProbe.bounds, to: nil)
    #expect(!toggleFrame.isEmpty && !amountFrame.isEmpty)
    #expect(detailFrame.contains(toggleFrame))
    #expect(detailFrame.contains(amountFrame))
    func currentSlider() -> NSObject? {
      settingsAccessibilitySlider(owningWindow: window, amountRow: amountProbe, in: host)
        ?? settingsAccessibilitySlider(in: host)
    }
    await settingsScrollEdgeBlurReadinessWait(in: host) {
      window.isKeyWindow && window.isVisible && host.window === window
        && currentSlider() != nil
    }
    let slider = try #require(currentSlider())
    #expect(settingsAccessibilityAttribute(slider, "accessibilityRole") as? String == "AXSlider")
    #expect(
      settingsAccessibilityAttribute(slider, "accessibilityIdentifier") as? String
        == "settings-scroll-edge-blur-amount"
    )
    #expect(
      settingsAccessibilityAttribute(slider, "accessibilityLabel") as? String == "Blur amount"
    )
    let initialPercent = try #require(settingsAccessibilityPercent(slider))
    #expect(abs(initialPercent - AppPreferences.defaultScrollEdgeBlurAmount * 100) < 0.5)
    #expect(settingsAccessibilityEnabled(slider) == false)
    let minimumPercent = try #require(
      settingsAccessibilityPercent(slider, attribute: "accessibilityMinValue")
    )
    let maximumPercent = try #require(
      settingsAccessibilityPercent(slider, attribute: "accessibilityMaxValue")
    )
    #expect(minimumPercent == 0)
    #expect(maximumPercent == 100)
    try settingsCapture(
      host,
      named: "scroll-edge-blur-settings-\(name)-disabled-default.png",
      in: directory
    )
    fixture.appState.updatePreferences { $0.showScrollEdgeBlur = true }
    await settingsScrollEdgeBlurReadinessWait(in: host) {
      settingsAccessibilityEnabled(currentSlider()) == true
    }
    #expect(fixture.appState.preferences.showScrollEdgeBlur)
    #expect(settingsAccessibilityEnabled(currentSlider()) == true)
    var increments = 0
    while abs(fixture.appState.preferences.scrollEdgeBlurAmount - 1) > 0.001
      && increments < 200
    {
      guard let current = currentSlider(),
        settingsAccessibilityIncrement(current)
      else { break }
      await settleSettingsHost(host)
      increments += 1
    }
    if abs(fixture.appState.preferences.scrollEdgeBlurAmount - 1) > 0.001,
      let current = currentSlider()
    {
      _ = current.perform(
        NSSelectorFromString("setAccessibilityValue:"),
        with: NSNumber(value: 1)
      )
      await settleSettingsHost(host)
    }
    #expect(abs(fixture.appState.preferences.scrollEdgeBlurAmount - 1) < 0.001)
    let changedSlider = try #require(currentSlider())
    #expect(settingsAccessibilityPercent(changedSlider) == 100)
    #expect(settingsAccessibilityEnabled(changedSlider) == true)
    let restored = try JSONDecoder().decode(
      AppPreferences.self,
      from: JSONEncoder().encode(fixture.appState.preferences)
    )
    #expect(abs(restored.scrollEdgeBlurAmount - 1) < 0.001)
    #expect(restored.showScrollEdgeBlur)
    try await Task.sleep(for: .milliseconds(250))
    window.displayIfNeeded()
    try settingsCapture(
      host,
      named: "scroll-edge-blur-settings-\(name)-enabled-changed.png",
      in: directory
    )
  }
}

@MainActor
private final class RuntimeFixture {
  let appState: AppState
  let monitor = RuntimeModifierMonitor()
  let escapeRegistrar = RuntimeEscapeRegistrar()
  let systemEvents = RuntimeSystemEventSpy()
  let startupGate = DictationTestGate()
  let startupLog = RuntimeCounter()
  let engine: RuntimeSpeechEngine
  let provider: RuntimeEngineProvider
  let history: DictationHistoryController
  let historySaveGate = DictationTestGate()
  let editorRegistry = DictationEditorRegistry()
  let initialLoadBlocker: RuntimeBlockingFileManager?
  let admittedModelSettingsViewModel: AdmittedModelSettingsViewModel
  var runtime: DictationRuntime!

  init(
    finalText: String?,
    startupBlocked: Bool = false,
    capsuleEnabled: Bool = false,
    preferredEngine: DictationSpeechEngine = .standard,
    preferredModifier: DictationModifierKey = .rightOption,
    preferredDock: DictationCapsuleDock = .bottom,
    waitForInitialLoadBeforeRuntime: Bool = true,
    injectCapsuleController: Bool = true,
    blockInitialLoad: Bool = false,
    monitorAccessGranted: Bool = true,
    monitorRequestAccessResult: Bool = true,
    permissionController: DictationPermissionController = .init(),
    resourceLifecycle: RuntimeResourceLifecycleProbe? = nil,
    availability: DictationAvailability = .evaluate(.init(
      osMajorVersion: 26,
      architecture: .appleSilicon,
      microphonePermission: .authorized,
      speechPermission: .authorized,
      appleOnDeviceRecognitionSupported: true,
      enhancedModelReady: true,
      foundationModelAvailable: true
    )),
    availabilityProvider: (@MainActor () -> DictationAvailability)? = nil,
    readPermissionStatuses: (@MainActor () async -> DictationPermissionStatuses)? = nil,
    installer: (any AdmittedModelInstalling)? = nil,
    speechModelViewModel: AdmittedModelSettingsViewModel? = nil,
    cleanupModelViewModel: AdmittedModelSettingsViewModel? = nil,
    makeAppState: ((LocalStore) -> AppState)? = nil,
    routingNotes: [Note] = [],
    ambiguousRouting: Bool = false,
    resolvedDestinationID: UUID? = nil,
    cleanupFails: Bool = false,
    historySaveFailureAttempt: Int? = nil,
    historySaveBlockingAttempt: Int? = nil,
    escapeRegisterError: Error? = nil,
    saving: (any DictationSaving)? = nil,
    processing: (any DictationProcessing)? = nil,
    router: (any DestinationRouting)? = nil,
    holdThreshold: Duration = .zero,
    holdSleeper: @escaping @Sendable (Duration) async -> Void = { _ in },
    capsuleSleeper: @escaping @MainActor (Duration) async -> Void = { duration in
      try? await Task.sleep(for: duration)
    },
    scheduleEscapeCancellation: @escaping @MainActor (
      @escaping @MainActor () async -> Void
    ) -> Void = { operation in
      _ = Task { @MainActor in await operation() }
    },
    pendingDictations: PendingDictationQueue? = nil
  ) async throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("runtime-\(UUID().uuidString)", isDirectory: true)
    initialLoadBlocker = blockInitialLoad ? RuntimeBlockingFileManager() : nil
    let store: LocalStore
    if let initialLoadBlocker {
      nonisolated(unsafe) let fileManager: FileManager = initialLoadBlocker
      store = LocalStore(rootURL: root, fileManager: fileManager)
    } else {
      store = LocalStore(rootURL: root)
    }
    let preferences = AppPreferences(
      dictationSpeechEngine: preferredEngine,
      dictationModifierKey: preferredModifier,
      dictationCapsuleDock: preferredDock,
      dictationCapsuleEnabled: capsuleEnabled
    )
    var workspace = Workspace(
      notes: routingNotes,
      selectedNoteID: routingNotes.first?.id
    )
    workspace.ensureNoteExists()
    let persistedSelectedNoteID = workspace.selectedNoteID
    try await store.save(
      workspace: workspace,
      preferences: preferences,
      trashedNotes: []
    )
    initialLoadBlocker?.beginBlocking()
    appState = makeAppState?(store) ?? AppState(store: store, saveOperation: { _, _, _ in })
    if waitForInitialLoadBeforeRuntime {
      for _ in 0..<100 {
        if appState.selectedNote?.id == persistedSelectedNoteID { break }
        try await Task.sleep(for: .milliseconds(1))
      }
      guard appState.selectedNote?.id == persistedSelectedNoteID else {
        throw DictationSettingsTestError.failed
      }
      appState.preferences = preferences
    }
    monitor.accessGranted = monitorAccessGranted
    monitor.requestAccessResult = monitorRequestAccessResult
    escapeRegistrar.registerError = escapeRegisterError
    engine = RuntimeSpeechEngine(
      finalText: finalText,
      kind: preferredEngine,
      onRelease: { resourceLifecycle?.append(.engineReleased) }
    )
    provider = RuntimeEngineProvider(engine: engine)
    let historySaveProbe = RuntimeHistorySaveProbe(
      failureAttempt: historySaveFailureAttempt,
      blockingAttempt: historySaveBlockingAttempt,
      gate: historySaveGate
    )
    history = DictationHistoryController(
      load: { [] },
      save: { _ in try await historySaveProbe.save() },
      delete: { _ in },
      clear: {}
    )
    let admittedModelSettingsViewModel = speechModelViewModel
      ?? AdmittedModelSettingsViewModel(installer: installer ?? makeAdmittedModelInstaller())
    self.admittedModelSettingsViewModel = admittedModelSettingsViewModel
    let captureContextProvider: DictationCoordinator.CaptureContextProvider?
    if processing == nil {
      captureContextProvider = nil
    } else {
      captureContextProvider = { @MainActor @Sendable captureID, generation, engine in
        try runtimeCaptureContext(
          captureID: captureID,
          generation: generation,
          engine: engine
        )
      }
    }
    let coordinator = DictationCoordinator(
      engineProvider: provider,
      preferredEngine: { [weak appState, admittedModelSettingsViewModel] in
        DictationRuntime.effectiveEngine(
          preference: appState?.preferences.dictationSpeechEngine,
          presentation: admittedModelSettingsViewModel.presentation
        )
      },
      cleaner: RuntimeCleaner(fails: cleanupFails),
      router: router ?? RuntimeRouter(
        returnsAmbiguity: ambiguousRouting,
        resolvedDestinationID: resolvedDestinationID
      ),
      saver: saving ?? appState,
      historyController: history,
      historyEnabled: { true },
      processing: processing,
      captureContextProvider: captureContextProvider,
      holdThreshold: holdThreshold,
      holdSleeper: holdSleeper
    )
    let shortcut = GlobalHoldShortcut(
      handler: coordinator,
      editorProvider: { [editorRegistry] in editorRegistry.focusedEditor() },
      destinationProvider: { [weak appState] in
        appState?.selectedNote.map {
          DictationDestination(noteID: $0.id, title: $0.displayTitle)
        }
      },
      monitor: monitor,
      escapeRegistrar: escapeRegistrar
    )
    let modelRoot = root.appendingPathComponent("model", isDirectory: true)
    #if CLEAN_DICTATION_ENHANCED_CANDIDATE
      let modelManager = DictationModelCapability(
        modelRootURL: modelRoot,
        candidateEnabled: true,
        architectureProvider: { true }
      )
    #else
      let modelManager = DictationModelCapability()
    #endif
    let gate = startupGate
    let log = startupLog
    runtime = DictationRuntime(
      appState: appState,
      modelManager: modelManager,
      engineProvider: provider,
      coordinator: coordinator,
      shortcutController: shortcut,
      capsuleController: injectCapsuleController ? DictationCapsuleController() : nil,
      historyController: history,
      permissionController: permissionController,
      editorRegistry: editorRegistry,
      startupAssessment: {
        await log.increment()
        if startupBlocked { await gate.wait() }
      },
      admittedModelSettingsViewModel: admittedModelSettingsViewModel,
      cleanupAdmittedModelSettingsViewModel: cleanupModelViewModel,
      availabilityProvider: availabilityProvider ?? { availability },
      readPermissionStatuses: readPermissionStatuses,
      capsuleSleeper: capsuleSleeper,
      scheduleEscapeCancellation: scheduleEscapeCancellation,
      startResourceMonitoring: {
        resourceLifecycle?.append(.monitorStarted)
      },
      stopResourceMonitoring: {
        resourceLifecycle?.append(.monitorStopped)
      },
      forceEnhancedInferenceCold: {
        resourceLifecycle?.append(.forceCold)
      },
      systemEvents: systemEvents,
      pendingDictations: pendingDictations
    )
  }

  func releaseRuntime() {
    runtime = nil
  }
}

@MainActor
private final class RuntimeRepairInstallerProbe: AdmittedModelInstalling {
  private static let recommendation = AdmittedModelRecommendation.recommended(
    try! AdmittedModelDescriptor(validating: RawAdmittedModelDescriptor(
      role: .asr,
      modelID: "example/runtime-repair",
      revision: "fixture",
      runtimeABI: "test",
      conversion: "test",
      quantization: "test",
      license: "test",
      notices: "test",
      source: URL(string: "https://example.invalid/repository")!,
      files: [
        .init(
          path: "model.bin",
          byteCount: Int64(TestFixtures.tinyBytes.count),
          sha256: TestFixtures.tinySHA256
        )
      ],
      downloadBytes: Int64(TestFixtures.tinyBytes.count),
      installedBytes: 16,
      languages: ["en-US"],
      architectures: ["arm64"]
    ))
  )
  private let repairGate = DictationTestGate()
  private let continuation: AsyncStream<AdmittedModelInstallationSnapshot>.Continuation

  private(set) var snapshot: AdmittedModelInstallationSnapshot
  let updates: AsyncStream<AdmittedModelInstallationSnapshot>
  private(set) var repairStarted = false
  private(set) var repairCompleted = false

  init() {
    var continuation: AsyncStream<AdmittedModelInstallationSnapshot>.Continuation!
    updates = AsyncStream { continuation = $0 }
    self.continuation = continuation
    snapshot = .init(
      recommendation: Self.recommendation,
      phase: .repairRequired(message: "repair required"),
      lastError: nil
    )
    continuation.yield(snapshot)
  }

  func refresh() async {}
  func install() async {}
  func cancel() {
    Task { await repairGate.open() }
  }

  func repair() async {
    repairStarted = true
    publish(phase: .calibrating, activeOperation: .repair)
    await repairGate.wait()
    publish(phase: .installed, activeOperation: nil)
    repairCompleted = true
  }

  func update() async {}
  func remove() async {}

  func finishRepair() async {
    await repairGate.open()
  }

  private func publish(
    phase: AdmittedModelInstallPhase,
    activeOperation: AdmittedModelInstallationOperation?
  ) {
    snapshot = .init(
      recommendation: Self.recommendation,
      phase: phase,
      lastError: nil,
      activeOperation: activeOperation
    )
    continuation.yield(snapshot)
  }
}

@MainActor
private func waitForRuntimeCondition(
  timeout: Duration = .seconds(1),
  _ condition: @MainActor () -> Bool
) async -> Bool {
  let clock = ContinuousClock()
  let deadline = clock.now.advanced(by: timeout)
  while clock.now < deadline {
    if condition() { return true }
    try? await Task.sleep(for: .milliseconds(5))
  }
  return condition()
}

@MainActor
private final class RuntimeModifierMonitor: ModifierKeyMonitoring {
  var transitionHandler: ((ModifierKeyTransition) -> Void)?
  var stateHandler: ((ModifierMonitorState) -> Void)?
  var accessGranted = true
  var requestAccessResult = true
  var startError: Error?
  private(set) var startCount = 0
  private(set) var stopCount = 0
  private(set) var requestCount = 0

  func start() throws {
    startCount += 1
    if let startError { throw startError }
    stateHandler?(.running)
  }

  func stop() {
    stopCount += 1
    stateHandler?(.stopped)
  }

  func requestAccess() -> Bool {
    requestCount += 1
    accessGranted = requestAccessResult
    return requestAccessResult
  }

  func emit(_ transition: ModifierKeyTransition) {
    transitionHandler?(transition)
  }

  func publish(_ state: ModifierMonitorState) {
    stateHandler?(state)
  }
}

@MainActor
private final class RuntimeEscapeRegistrar: EscapeHotKeyRegistering {
  var eventHandler: (() -> Void)?
  var registerError: Error?
  var unregisterError: Error?
  private(set) var registerCount = 0
  private(set) var unregisterCount = 0
  private(set) var registeredModifiers: [DictationModifierKey?] = []
  private(set) var isRegistered = false

  func register() throws {
    try register(modifier: nil)
  }

  func register(modifier: DictationModifierKey?) throws {
    registerCount += 1
    registeredModifiers.append(modifier)
    if let registerError { throw registerError }
    isRegistered = true
  }

  func unregister() throws {
    guard isRegistered else { return }
    unregisterCount += 1
    if let unregisterError { throw unregisterError }
    isRegistered = false
  }

  func emit() {
    guard isRegistered else { return }
    eventHandler?()
  }
}

@MainActor
private final class RuntimeEscapeOperationQueue {
  private var operations: [@MainActor () async -> Void] = []
  var count: Int { operations.count }

  func append(_ operation: @escaping @MainActor () async -> Void) {
    operations.append(operation)
  }

  func runFirst() async {
    guard !operations.isEmpty else { return }
    await operations.removeFirst()()
  }
}

@MainActor
private final class RuntimeEngineProvider: SpeechEngineProviding {
  let engine: RuntimeSpeechEngine
  var gate: DictationTestGate?
  var error: Error?
  private(set) var requestedKinds: [DictationSpeechEngine] = []
  private var requestWaiters: [CheckedContinuation<Void, Never>] = []
  private(set) var requestCount = 0

  init(engine: RuntimeSpeechEngine) {
    self.engine = engine
  }

  func engineForCapture(preferred: DictationSpeechEngine) async throws -> any SpeechEngine {
    requestCount += 1
    requestedKinds.append(preferred)
    let waiters = requestWaiters
    requestWaiters.removeAll()
    waiters.forEach { $0.resume() }
    if let gate { await gate.wait() }
    if let error { throw error }
    return engine
  }

  func waitUntilRequested() async {
    guard requestCount == 0 else { return }
    await withCheckedContinuation { requestWaiters.append($0) }
  }
}

@MainActor
private final class RuntimeSpeechEngine: SpeechEngine {
  let kind: DictationSpeechEngine
  let finalText: String?
  var startGate: DictationTestGate?
  var finishGate: DictationTestGate?
  var releaseGate: DictationTestGate?
  private(set) var finishCount = 0
  private(set) var cancelCount = 0
  private(set) var releaseCount = 0
  private var level: (@MainActor (Float) -> Void)?
  private var failure: (@MainActor @Sendable (Error) -> Void)?
  private var failureCallbacks: [@MainActor @Sendable (Error) -> Void] = []
  private var levelCallbacks: [@MainActor (Float) -> Void] = []

  var captureCallbackCount: Int { levelCallbacks.count }

  init(
    finalText: String?,
    kind: DictationSpeechEngine = .standard,
    onRelease: (() -> Void)? = nil
  ) {
    self.finalText = finalText
    self.kind = kind
    self.onRelease = onRelease
  }

  private let onRelease: (() -> Void)?

  func start(
    provisional: @escaping @MainActor (String) -> Void,
    level: @escaping @MainActor (Float) -> Void
  ) async throws {
    self.level = level
    levelCallbacks.append(level)
    if let startGate { await startGate.wait() }
  }

  func finish() async throws -> String? {
    finishCount += 1
    if let finishGate { await finishGate.wait() }
    return finalText
  }

  func start(
    provisional: @escaping @MainActor @Sendable (String) -> Void,
    level: @escaping @MainActor @Sendable (Float) -> Void,
    failure: @escaping @MainActor @Sendable (Error) -> Void
  ) async throws {
    self.failure = failure
    failureCallbacks.append(failure)
    try await start(provisional: provisional, level: level)
  }

  func cancel() async { cancelCount += 1 }
  func emitLevel(_ value: Float) { level?(value) }
  func emitFailure(_ error: Error) { failure?(error) }
  func emitFailure(fromCaptureAt index: Int, error: Error) { failureCallbacks[index](error) }
  func emitLevel(fromCaptureAt index: Int, value: Float) {
    levelCallbacks[index](value)
  }
  func releaseResources() async {
    releaseCount += 1
    if let releaseGate { await releaseGate.wait() }
    onRelease?()
  }
}

private struct RuntimeCleaner: TranscriptCleaning {
  let fails: Bool

  init(fails: Bool = false) {
    self.fails = fails
  }

  func clean(_ transcript: String) async throws -> String {
    if fails { throw DictationSettingsTestError.failed }
    return transcript
  }
}

@MainActor
private final class RuntimeFallbackProcessing: DictationProcessing {
  let rawTranscript: String

  init(rawTranscript: String) {
    self.rawTranscript = rawTranscript
  }

  func prepare(for intent: DictationPreparationIntent) async {
    _ = intent
  }

  func begin(
    configuration: DictationProcessingConfiguration,
    level: @escaping @MainActor @Sendable (Float) -> Void
  ) async throws -> any DictationProcessingSession {
    _ = level
    guard let captureContext = configuration.captureContext else {
      throw StreamingDictationProcessorError.captureContextMismatch
    }
    let result = DictationProcessingResult(
      rawTranscript: rawTranscript,
      dictionaryBaseline: rawTranscript,
      cleanedTranscript: nil,
      insertedText: rawTranscript,
      cleanupOutcome: .usedRaw,
      cleanupFallbackProvenance: .serviceFallback,
      measurements: .empty,
      captureContext: captureContext,
      recognitionContextAcknowledgement: .unsupported(captureContext)
    )
    return RuntimeFallbackProcessingSession(result: result)
  }

  func handle(_ signal: DictationRuntimeSignal) async {
    _ = signal
  }
}

@MainActor
private final class RuntimeFallbackProcessingSession: DictationProcessingSession {
  let updates = AsyncThrowingStream<DictationTextUpdate, Error> { $0.finish() }
  private let result: DictationProcessingResult

  init(result: DictationProcessingResult) {
    self.result = result
  }

  func finish(stopOrigin: DictationStopOrigin) async throws -> DictationProcessingResult {
    _ = stopOrigin
    return result
  }

  func cancel() async {}
}

private func runtimeCaptureContext(
  captureID: UUID,
  generation: UInt64,
  engine: DictationSpeechEngine
) throws -> LocalWritingCaptureContext {
  let snapshot = PersonalDictionarySnapshotV2(revision: 1, entries: [])
  return try LocalWritingCaptureContext(
    captureID: captureID,
    generation: generation,
    localeIdentifier: "en-US",
    speechEngine: engine,
    snapshot: snapshot,
    compiledDictionary: CompiledPersonalDictionary.compile(snapshot)
  )
}

@MainActor
private final class RuntimeSaving: DictationSaving {
  let error: Error?
  let destination = DictationDestination(noteID: UUID(), title: "Inbox")

  init(error: Error? = nil) {
    self.error = error
  }

  func activeDestinations() -> [DictationRoutingCandidate] {
    [DictationRoutingCandidate(destination: destination, semanticContext: "")]
  }

  func saveSmartCapture(
    text: String,
    captureID: UUID,
    destinationID: UUID?
  ) async throws -> DictationInsertionReceipt {
    if let error { throw error }
    return DictationInsertionReceipt(
      captureID: captureID,
      noteID: destination.noteID,
      insertedSuffix: text
    )
  }

  func undoSmartCapture(_ receipt: DictationInsertionReceipt) async -> Bool {
    true
  }

  func flushFocusedDictationSave(
    captureID: UUID
  ) async throws -> FocusedDictationPersistenceReceipt {
    FocusedDictationPersistenceReceipt(captureID: captureID)
  }

  func compensateFocusedDictationSave(
    _ receipt: FocusedDictationPersistenceReceipt
  ) async -> Bool {
    true
  }
}

private struct RuntimeRouter: DestinationRouting {
  let returnsAmbiguity: Bool
  let resolvedDestinationID: UUID?

  init(returnsAmbiguity: Bool = false, resolvedDestinationID: UUID? = nil) {
    self.returnsAmbiguity = returnsAmbiguity
    self.resolvedDestinationID = resolvedDestinationID
  }

  func route(
    transcript: String,
    candidates: [DictationRoutingCandidate],
    inboxID: UUID?
  ) async -> DictationRoutingDecision {
    if let resolvedDestinationID { return .resolved(resolvedDestinationID) }
    if returnsAmbiguity {
      return .ambiguous(candidates.prefix(4).map {
        DictationRoutingChoice(
          destination: $0.destination,
          contextHint: DictationRoutingChoice.boundedContextHint(from: $0.semanticContext)
        )
      })
    }
    return .inbox
  }
}

private actor RuntimeCounter {
  private(set) var value = 0

  func increment() {
    value += 1
  }
}

private actor RuntimeHistorySaveProbe {
  let failureAttempt: Int?
  let blockingAttempt: Int?
  let gate: DictationTestGate
  private var attempts = 0

  init(
    failureAttempt: Int?,
    blockingAttempt: Int?,
    gate: DictationTestGate
  ) {
    self.failureAttempt = failureAttempt
    self.blockingAttempt = blockingAttempt
    self.gate = gate
  }

  func save() async throws {
    attempts += 1
    if attempts == blockingAttempt {
      await gate.wait()
    }
    if attempts == failureAttempt {
      throw DictationSettingsTestError.failed
    }
  }
}

private actor RuntimeCapsuleSleeper {
  private(set) var requestedDurations: [Duration] = []
  private var continuations: [CheckedContinuation<Void, Never>] = []

  func sleep(_ duration: Duration) async {
    requestedDurations.append(duration)
    await withCheckedContinuation { continuations.append($0) }
  }

  func waitForRegisteredContinuation(
    count: Int = 1,
    timeout: Duration = .seconds(2)
  ) async -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: timeout)
    while continuations.count < count {
      guard clock.now < deadline else { return false }
      try? await Task.sleep(for: .milliseconds(2))
    }
    return true
  }

  func resumeNext() {
    guard !continuations.isEmpty else { return }
    continuations.removeFirst().resume()
  }

  func resumeAll() {
    let pending = continuations
    continuations.removeAll()
    pending.forEach { $0.resume() }
  }
}

private final class RuntimeBlockingFileManager: FileManager, @unchecked Sendable {
  private let lock = NSLock()
  private let releaseSemaphore = DispatchSemaphore(value: 0)
  private var isBlocking = false
  private var didBlock = false

  var hasBlocked: Bool {
    lock.withLock { didBlock }
  }

  func beginBlocking() {
    lock.withLock {
      isBlocking = true
      didBlock = false
    }
  }

  func release() {
    let shouldSignal = lock.withLock {
      let shouldSignal = isBlocking
      isBlocking = false
      return shouldSignal
    }
    if shouldSignal {
      releaseSemaphore.signal()
    }
  }

  override func createDirectory(
    at url: URL,
    withIntermediateDirectories createIntermediates: Bool,
    attributes: [FileAttributeKey: Any]? = nil
  ) throws {
    try super.createDirectory(
      at: url,
      withIntermediateDirectories: createIntermediates,
      attributes: attributes
    )
    let shouldBlock = lock.withLock {
      guard isBlocking else { return false }
      didBlock = true
      return true
    }
    if shouldBlock {
      releaseSemaphore.wait()
    }
  }
}

@MainActor
private final class RuntimeCapsuleOrderProbe: NSObject {
  private(set) var count = 0
  private let panel: NSPanel

  init(panel: NSPanel) {
    self.panel = panel
    super.init()
    panel.addObserver(
      self,
      forKeyPath: "visible",
      options: [.new],
      context: nil
    )
  }

  func stop() {
    panel.removeObserver(self, forKeyPath: "visible")
  }

  override nonisolated func observeValue(
    forKeyPath keyPath: String?,
    of object: Any?,
    change: [NSKeyValueChangeKey: Any]?,
    context: UnsafeMutableRawPointer?
  ) {
    guard
      keyPath == "visible",
      change?[.newKey] as? Bool == true
    else { return }
    MainActor.assumeIsolated {
      count += 1
    }
  }
}

@MainActor
private final class RuntimeBool {
  var value = false
}

@MainActor
private final class RuntimeAvailabilityBox {
  var value: DictationAvailability

  init(_ value: DictationAvailability) {
    self.value = value
  }
}

private actor RuntimeCompletionProbe {
  private(set) var isComplete = false

  func complete() {
    isComplete = true
  }
}

@MainActor
private func clickRuntimeRetryThroughNativeHitTest(_ runtime: DictationRuntime, eventNumber: Int) throws {
  let panel = runtime.capsuleController.panel
  let host = try #require(panel.contentView)
  host.layoutSubtreeIfNeeded()
  func find(_ view: NSView) -> NSView? {
    if view.identifier?.rawValue == "fleck-rail-recovery" { return view }
    return view.subviews.lazy.compactMap { find($0) }.first
  }
  let probe = try #require(find(host))
  let frame = probe.convert(probe.bounds, to: host)
  #expect(host.bounds.contains(frame))
  let point = NSPoint(x: frame.midX, y: frame.midY)
  let target = try #require(host.hitTest(host.convert(point, to: host.superview)))
  #expect(target === host.subviews.first)
  let location = host.convert(point, to: nil)
  for (index, type) in [NSEvent.EventType.leftMouseDown, .leftMouseUp].enumerated() {
    let event = try #require(NSEvent.mouseEvent(with: type, location: location,
      modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: panel.windowNumber, context: nil, eventNumber: eventNumber + index,
      clickCount: 1, pressure: 0))
    if type == .leftMouseDown { target.mouseDown(with: event) }
    else { target.mouseUp(with: event) }
  }
}

@Test @MainActor func DictationRuntimeSuccessfulRenderTraceNeverEmitsSavedTextOrChoiceUI() async throws {
  for cleanupFails in [false, true] {
    let fixture = try await RuntimeFixture(finalText: "Synthetic saved once", capsuleEnabled: true,
      routingNotes: [Note(title: "Projects", body: "Synthetic roadmap")],
      ambiguousRouting: true, cleanupFails: cleanupFails)
    let controller = fixture.runtime.capsuleController
    controller.setPanelVisibilitySuppressedForTesting(true)
    await fixture.runtime.awaitStartupAssessment()
    var contexts: [DictationCapsuleContext] = []
    let subscription = controller.presentationModel.$context.sink { contexts.append($0) }
    defer { subscription.cancel() }
    await fixture.runtime.toggle()
    await fixture.runtime.toggle()
    await fixture.runtime.shortcutController.waitForTerminalObservation()
    #expect(contexts.contains(where: { $0.status == .listening }))
    #expect(contexts.last?.status == .idle)
    for context in contexts {
      switch context.status {
      case .saved, .savedWithoutCleanup:
        Issue.record("A successful result must never become a rendered success phase")
      default:
        break
      }
      let text = DictationCapsulePresentation(status: context.status, context: context).visibleText
      #expect(text?.hasPrefix("Saved") != true)
    }
    #expect(controller.currentChooser == nil)
    #expect(controller.presentationModel.chooser == nil)
    #expect(controller.presentationModel.action == nil)
    #expect(fixture.runtime.coordinator.recoveryReceipt != nil)
    #expect(fixture.runtime.coordinator.recoveryAction == .undo)
    #expect(fixture.appState.workspace.notes.first(where: {
      $0.title.caseInsensitiveCompare("Inbox") == .orderedSame
    })?.body.components(separatedBy: "Synthetic saved once").count == 2)
    if let directory = ProcessInfo.processInfo.environment["FLECK_PILL_PLACEMENT_CAPTURE_DIR"] {
      let output = URL(fileURLWithPath: directory, isDirectory: true)
      try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
      let trace = contexts.map { context in
        ["status": String(describing: context.status),
          "text": DictationCapsulePresentation(status: context.status, context: context).visibleText ?? "none"]
      }
      try JSONSerialization.data(withJSONObject: trace, options: [.prettyPrinted, .sortedKeys])
        .write(to: output.appendingPathComponent("success-render-trace-\(cleanupFails ? "raw" : "clean").json"))
    }
    await fixture.runtime.shutdown()
  }
}

@Test @MainActor func DictationRuntimeNativeRetryWaitsForFailedSourceDrainAndStartsExactlyOnce() async throws {
  let fixture = try await RuntimeFixture(finalText: "Recovered synthetic words", capsuleEnabled: true)
  let controller = fixture.runtime.capsuleController
  controller.setReduceMotionOverrideForTesting(true)
  controller.setPanelVisibilitySuppressedForTesting(true)
  await fixture.runtime.awaitStartupAssessment()
  await fixture.runtime.toggle()
  let release = DictationTestGate()
  fixture.engine.releaseGate = release
  fixture.engine.emitFailure(DictationSettingsTestError.failed)
  await release.waitUntilWaiting()
  #expect(fixture.provider.requestedKinds.count == 1)
  #expect(controller.errorPresentationModel.presentation?.kind == .transcription)
  let failedSession = controller.currentContext.sessionID
  var trace: [[String: Any]] = []
  func record(_ step: String) {
    trace.append(["step": step, "uptime": ProcessInfo.processInfo.systemUptime,
      "status": String(describing: fixture.runtime.currentCapsuleStatus),
      "session": controller.currentContext.sessionID?.uuidString ?? "none",
      "engineRequests": fixture.provider.requestedKinds.count,
      "captureStarts": fixture.engine.captureCallbackCount,
      "errorPhase": String(describing: controller.errorPresentationModel.presentation?.phase)])
  }
  record("source-failed-drain-pending")
  try clickRuntimeRetryThroughNativeHitTest(fixture.runtime, eventNumber: 800)
  try clickRuntimeRetryThroughNativeHitTest(fixture.runtime, eventNumber: 802)
  for _ in 0..<20 { await Task.yield() }
  #expect(!controller.errorPresentationModel.canBeginAction)
  #expect(fixture.provider.requestedKinds.count == 1)
  record("native-click-accepted-once-waiting-for-drain")
  fixture.engine.releaseGate = nil
  await release.open()
  #expect(await waitForRuntimeCondition { fixture.runtime.currentCapsuleStatus == .listening })
  #expect(fixture.provider.requestedKinds.count == 2)
  #expect(fixture.runtime.currentCapsuleStatus == .listening)
  #expect(controller.currentContext.sessionID != failedSession)
  record("fresh-retry-listening")
  let retriedSession = controller.currentContext.sessionID
  fixture.engine.emitFailure(fromCaptureAt: 0, error: DictationSettingsTestError.failed)
  for _ in 0..<20 { await Task.yield() }
  #expect(fixture.runtime.currentCapsuleStatus == .listening)
  #expect(controller.currentContext.sessionID == retriedSession)
  fixture.engine.emitFailure(DictationSettingsTestError.failed)
  await fixture.runtime.coordinator.waitForTerminal()
  #expect(controller.errorPresentationModel.presentation?.kind == .transcription)
  try clickRuntimeRetryThroughNativeHitTest(fixture.runtime, eventNumber: 804)
  try clickRuntimeRetryThroughNativeHitTest(fixture.runtime, eventNumber: 806)
  #expect(await waitForRuntimeCondition { fixture.runtime.currentCapsuleStatus == .listening })
  #expect(fixture.provider.requestedKinds.count == 3)
  #expect(fixture.runtime.currentCapsuleStatus == .listening)
  #expect(fixture.engine.captureCallbackCount == 3)
  record("repeated-failure-retry-listening")
  await fixture.runtime.toggle()
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(controller.presentationModel.action == nil)
  #expect(controller.presentationModel.chooser == nil)
  #expect(fixture.runtime.coordinator.recoveryReceipt != nil)
  record("persisted-directly-to-standby")
  #expect(trace.compactMap { $0["step"] as? String } == ["source-failed-drain-pending", "native-click-accepted-once-waiting-for-drain",
    "fresh-retry-listening", "repeated-failure-retry-listening", "persisted-directly-to-standby"])
  if let directory = ProcessInfo.processInfo.environment["FLECK_PILL_PLACEMENT_CAPTURE_DIR"] {
    let url = URL(fileURLWithPath: directory, isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    try JSONSerialization.data(withJSONObject: trace, options: [.prettyPrinted])
      .write(to: url.appendingPathComponent("native-retry-result-trace.json"))
  }
  await fixture.runtime.shutdown()
}

@Test @MainActor func DictationRuntimeDismissedPendingNativeRetryCannotRestartOverANewSession() async throws {
  let fixture = try await RuntimeFixture(finalText: "Synthetic", capsuleEnabled: true)
  let controller = fixture.runtime.capsuleController
  controller.setReduceMotionOverrideForTesting(true)
  controller.setPanelVisibilitySuppressedForTesting(true)
  await fixture.runtime.awaitStartupAssessment()
  await fixture.runtime.toggle()
  let release = DictationTestGate()
  fixture.engine.releaseGate = release
  fixture.engine.emitFailure(DictationSettingsTestError.failed)
  await release.waitUntilWaiting()
  try clickRuntimeRetryThroughNativeHitTest(fixture.runtime, eventNumber: 810)
  #expect(await waitForRuntimeCondition { !controller.errorPresentationModel.canBeginAction })
  controller.presentationModel.dismissHandler()
  fixture.engine.releaseGate = nil
  await release.open()
  await fixture.runtime.coordinator.waitForTerminal()
  for _ in 0..<100 { await Task.yield() }
  #expect(fixture.provider.requestedKinds.count == 1)
  await fixture.runtime.toggle()
  #expect(fixture.provider.requestedKinds.count == 2)
  #expect(fixture.runtime.currentCapsuleStatus == .listening)
  for _ in 0..<100 { await Task.yield() }
  #expect(fixture.provider.requestedKinds.count == 2)
  #expect(fixture.runtime.currentCapsuleStatus == .listening)
  await fixture.runtime.cancel()
  await fixture.runtime.shutdown()
}


@Test @MainActor func DictationRuntimeSavedResultsReachStandbyWithoutReturnTimers()
  async throws
{
  for cleanupFails in [false, true] {
    let sleeper = RuntimeCapsuleSleeper()
    let destination = Note(title: "Projects", body: "Roadmap")
    let fixture = try await RuntimeFixture(
      finalText: "saved",
      capsuleEnabled: true,
      routingNotes: [destination],
      resolvedDestinationID: destination.id,
      cleanupFails: cleanupFails,
      capsuleSleeper: { duration in await sleeper.sleep(duration) }
    )
    await fixture.runtime.awaitStartupAssessment()

    await fixture.runtime.toggle()
    await fixture.runtime.toggle()
    #expect(fixture.runtime.coordinator.routingAmbiguity == nil)
    #expect(fixture.runtime.currentCapsuleStatus == .idle)
    #expect(fixture.runtime.capsuleController.currentContext.status == .idle)
    #expect(fixture.runtime.capsuleController.presentationModel.action == nil)
    #expect(fixture.runtime.capsuleController.currentChooser == nil)
    #expect(!fixture.runtime.capsuleController.panel.allowsActions)
    #expect(fixture.runtime.recoveryAction == .undo)
    #expect(await sleeper.requestedDurations.isEmpty)
    #expect(fixture.appState.workspace.notes.contains { $0.body.contains("saved") })
    let record = try #require(fixture.history.records.first)
    #expect(record.insertionOutcome == .saved)
    #expect(record.destination?.noteID == destination.id)
    #expect(record.cleanupOutcome == (cleanupFails ? .usedRaw : .cleaned))

    await fixture.runtime.toggle()
    #expect(fixture.runtime.currentCapsuleStatus == .listening)
    await sleeper.resumeAll()
    await Task.yield()
    #expect(fixture.runtime.currentCapsuleStatus == .listening)

    await fixture.runtime.cancel()
    #expect(fixture.runtime.currentCapsuleStatus == .idle)
  }
}

@Test @MainActor func DictationRuntimeReturnTimersCannotReplaceNewerListeningState()
  async throws
{
  let sleeper = RuntimeCapsuleSleeper()
  let fixture = try await RuntimeFixture(
    finalText: nil,
    capsuleEnabled: true,
    capsuleSleeper: { duration in await sleeper.sleep(duration) }
  )
  await fixture.runtime.awaitStartupAssessment()

  await fixture.runtime.toggle()
  await fixture.runtime.toggle()
  await fixture.runtime.shortcutController.waitForTerminalObservation()
  #expect(fixture.runtime.currentCapsuleStatus == .noSpeech)
  try #require(await sleeper.waitForRegisteredContinuation())
  let staleReturnTask = try #require(
    fixture.runtime.capsuleReturnTaskForTesting()
  )
  let requestedDurations = await sleeper.requestedDurations
  #expect(requestedDurations == [DictationRuntime.failureCapsuleDuration])

  await fixture.runtime.toggle()
  #expect(fixture.runtime.currentCapsuleStatus == .listening)
  await sleeper.resumeAll()
  await staleReturnTask.value
  #expect(fixture.runtime.currentCapsuleStatus == .listening)

  await fixture.runtime.cancel()
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
}

@Test @MainActor func DictationRuntimeKeepsAmbiguousCaptureVisibleUntilExactChoiceCompletes()
  async throws
{
  let sleeper = RuntimeCapsuleSleeper()
  let project = Note(title: "Projects", body: "Roadmap and milestones")
  let personal = Note(title: "Personal", body: "Weekend plans")
  let fixture = try await RuntimeFixture(
    finalText: "Plan the launch",
    capsuleEnabled: true,
    routingNotes: [project, personal],
    ambiguousRouting: true,
    capsuleSleeper: { duration in await sleeper.sleep(duration) }
  )
  await fixture.runtime.awaitStartupAssessment()

  await fixture.runtime.toggle()
  await fixture.runtime.toggle()

  let ambiguity = try #require(fixture.runtime.coordinator.routingAmbiguity)
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentContext.status == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(fixture.runtime.capsuleController.presentationModel.action == nil)
  #expect(!fixture.runtime.capsuleController.panel.allowsActions)
  #expect(fixture.runtime.recoveryAction == .undo)
  #expect(await sleeper.requestedDurations.isEmpty)

  #expect(
    await fixture.runtime.coordinator.chooseDestination(
      captureID: ambiguity.captureID,
      noteID: project.id
    ) == .completed
  )

  #expect(fixture.runtime.coordinator.routingAmbiguity == nil)
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(!fixture.runtime.capsuleController.panel.allowsActions)
  #expect(fixture.appState.workspace.notes.first(where: { $0.id == project.id })?.body.contains("Plan the launch") == true)
  #expect(fixture.appState.workspace.notes.first(where: {
    $0.title.caseInsensitiveCompare("Inbox") == .orderedSame
  })?.body.contains("Plan the launch") == false)
  #expect(await sleeper.requestedDurations.isEmpty)
  let record = try #require(fixture.history.records.first)
  #expect(record.destination?.noteID == project.id)
  #expect(record.insertionOutcome == .saved)
  #expect(record.cleanupOutcome == .cleaned)
}

@Test @MainActor func DictationRuntimeReplaysValidChooserAndInvalidatesItForNewCapture()
  async throws
{
  let project = Note(title: "Projects", body: "Roadmap")
  let personal = Note(title: "Personal", body: "Weekend")
  let fixture = try await RuntimeFixture(
    finalText: "First capture",
    capsuleEnabled: true,
    routingNotes: [project, personal],
    ambiguousRouting: true
  )
  await fixture.runtime.awaitStartupAssessment()
  await fixture.runtime.toggle()
  await fixture.runtime.toggle()
  let firstCaptureID = try #require(fixture.runtime.coordinator.routingAmbiguity?.captureID)
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentContext.status == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(fixture.runtime.recoveryAction == .undo)
  let savedRecord = try #require(fixture.history.records.first)
  #expect(savedRecord.id == firstCaptureID)
  #expect(savedRecord.destination?.title == "Inbox")
  #expect(savedRecord.insertionOutcome == .saved)

  fixture.appState.updatePreferences { $0.dictationCapsuleEnabled = false }
  fixture.runtime.preferencesDidChange()
  #expect(fixture.runtime.currentCapsuleStatus == nil)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(fixture.runtime.coordinator.routingAmbiguity?.captureID == firstCaptureID)

  fixture.appState.updatePreferences { $0.dictationCapsuleEnabled = true }
  fixture.runtime.preferencesDidChange()
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentContext.status == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(fixture.runtime.coordinator.routingAmbiguity?.captureID == firstCaptureID)

  await fixture.runtime.toggle()
  #expect(fixture.runtime.currentCapsuleStatus == .listening)
  #expect(fixture.runtime.coordinator.routingAmbiguity == nil)
  #expect(
    await fixture.runtime.coordinator.chooseDestination(
      captureID: firstCaptureID,
      noteID: project.id
    ) == nil
  )
  #expect(fixture.runtime.phase == .listening(mode: .smartCapture, engine: .standard))
  await fixture.runtime.cancel()
}

@Test @MainActor func DictationRuntimeReplaysRawFallbackChooserAfterDisableAndReenable()
  async throws
{
  let sleeper = RuntimeCapsuleSleeper()
  let project = Note(title: "Projects", body: "Roadmap")
  let personal = Note(title: "Personal", body: "Weekend")
  let fixture = try await RuntimeFixture(
    finalText: "Raw fallback capture",
    capsuleEnabled: true,
    routingNotes: [project, personal],
    ambiguousRouting: true,
    cleanupFails: true,
    capsuleSleeper: { duration in await sleeper.sleep(duration) }
  )
  await fixture.runtime.awaitStartupAssessment()
  await fixture.runtime.toggle()
  await fixture.runtime.toggle()
  let captureID = try #require(fixture.runtime.coordinator.routingAmbiguity?.captureID)
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentContext.status == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(fixture.runtime.recoveryAction == .undo)
  let initialRecord = try #require(fixture.history.records.first)
  #expect(initialRecord.insertionOutcome == .saved)
  #expect(initialRecord.cleanupOutcome == .usedRaw)
  #expect(initialRecord.destination?.title == "Inbox")
  #expect(fixture.appState.workspace.notes.first(where: {
    $0.title.caseInsensitiveCompare("Inbox") == .orderedSame
  })?.body.contains("Raw fallback capture") == true)

  fixture.appState.updatePreferences { $0.dictationCapsuleEnabled = false }
  fixture.runtime.preferencesDidChange()
  #expect(fixture.runtime.currentCapsuleStatus == nil)

  fixture.appState.updatePreferences { $0.dictationCapsuleEnabled = true }
  fixture.runtime.preferencesDidChange()
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentContext.status == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(fixture.runtime.coordinator.routingAmbiguity?.captureID == captureID)

  #expect(
    await fixture.runtime.coordinator.chooseDestination(
      captureID: captureID,
      noteID: project.id
    ) == .completed
  )
  #expect(fixture.runtime.coordinator.routingAmbiguity == nil)
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(fixture.appState.workspace.notes.first(where: { $0.id == project.id })?.body.contains("Raw fallback capture") == true)
  #expect(fixture.appState.workspace.notes.first(where: {
    $0.title.caseInsensitiveCompare("Inbox") == .orderedSame
  })?.body.contains("Raw fallback capture") == false)
  let record = try #require(fixture.history.records.first)
  #expect(record.destination?.noteID == project.id)
  #expect(record.cleanupOutcome == .usedRaw)
  #expect(await sleeper.requestedDurations.isEmpty)
}

@Test @MainActor func DictationRuntimeKeepInboxCompletesChooserWithoutMovingCapture()
  async throws
{
  let sleeper = RuntimeCapsuleSleeper()
  let project = Note(title: "Projects", body: "Roadmap")
  let personal = Note(title: "Personal", body: "Weekend")
  let fixture = try await RuntimeFixture(
    finalText: "Leave this here",
    capsuleEnabled: true,
    routingNotes: [project, personal],
    ambiguousRouting: true,
    capsuleSleeper: { duration in await sleeper.sleep(duration) }
  )
  await fixture.runtime.awaitStartupAssessment()
  await fixture.runtime.toggle()
  await fixture.runtime.toggle()
  let captureID = try #require(fixture.runtime.coordinator.routingAmbiguity?.captureID)
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentContext.status == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(!fixture.runtime.capsuleController.panel.allowsActions)
  #expect(fixture.runtime.recoveryAction == .undo)

  #expect(
    await fixture.runtime.coordinator.chooseDestination(
      captureID: captureID,
      noteID: nil
    ) == .completed
  )

  #expect(fixture.runtime.coordinator.routingAmbiguity == nil)
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(!fixture.runtime.capsuleController.panel.allowsActions)
  #expect(fixture.appState.workspace.notes.first(where: {
    $0.title.caseInsensitiveCompare("Inbox") == .orderedSame
  })?.body.contains("Leave this here") == true)
  #expect(fixture.appState.workspace.notes.first(where: { $0.id == project.id })?.body == "Roadmap")
  #expect(await sleeper.requestedDurations.isEmpty)
  let record = try #require(fixture.history.records.first)
  #expect(record.destination?.title == "Inbox")
  #expect(record.insertionOutcome == .saved)
}

@Test @MainActor
func AgentsSettingsHostsRealSetupRowsAndGrantDerivedControls() async throws {
  let previousAccessibility = enableSettingsAccessibility()
  defer { restoreSettingsAccessibility(previousAccessibility) }
  let readable = Note(title: "Synthetic reading note")
  let editable = Note(title: "Synthetic editing note")
  var opens: [AgentInstallClient] = []
  let fixture = try await RuntimeFixture(
    finalText: nil,
    makeAppState: { store in
      AppState(
        store: store,
        agentProfileStore: AgentProfileStore(
          profilesURL: store.rootURL.appendingPathComponent("test-profiles.json"),
          secretStore: EventIPCSecretStore()
        ),
        provisionAgentProfile: { _, _ in },
        disconnectAgentProfile: { _ in },
        prepareAgentInstallConnector: { URL(fileURLWithPath: "/tmp/Synthetic Fleck/fleck") },
        openAgentInstallPrompt: { client, _ in
          opens.append(client)
          return client == .visualStudioCode
        }
      )
    },
    routingNotes: [readable, editable]
  )
  let state = fixture.appState
  await state.waitUntilInitialLoad()
  state.updatePreferences {
    $0.theme = .dark
    $0.colorTheme = .monochrome
    $0.chromeAppearance = .solid
    $0.reduceMotionInFleck = true
  }
  state.refreshThemeSnapshot()
  let host = NSHostingView(rootView: FleckApp.settingsSceneContent(
    runtime: fixture.runtime, appState: state
  ).environment(\.dynamicTypeSize, .large))
  let size = NSSize(width: 900, height: 760)
  let window = NSWindow(
    contentRect: NSRect(origin: .zero, size: size),
    styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
    backing: .buffered,
    defer: false
  )
  window.toolbar = NSToolbar(identifier: "settings-agents-native-fixture")
  window.toolbarStyle = .unifiedCompact
  window.contentView = host
  window.setContentSize(size)
  window.orderFrontRegardless()
  defer {
    window.orderOut(nil)
    window.contentView = nil
  }
  await settleSettingsHost(host)
  fixture.runtime.requestSettings(.agents)
  await settleSettingsHost(host)
  window.makeFirstResponder(nil)
  await settleSettingsHost(host)

  func elements(_ value: String, attribute: String = "accessibilityIdentifier") -> [NSObject] {
    settingsAccessibilityElements(in: host, identifier: value, attribute: attribute)
  }
  func press(_ value: String, attribute: String = "accessibilityIdentifier") async throws {
    let element = try #require(elements(value, attribute: attribute).first, "Missing \(value)")
    try #require(performSettingsAccessibilityPress(element), "Could not press \(value)")
    await settleSettingsHost(host)
  }
  func capture(_ name: String) throws {
    guard let dir = ProcessInfo.processInfo.environment["FLECK_SETTINGS_WINDOW_CAPTURE_DIR"] else {
      return
    }
    try settingsCapture(host.superview ?? host, named: "settings-agents-\(name).png", in: dir)
  }
  func scopeIsVisible(_ scope: String) -> Bool {
    let matchingLabels = elements(scope, attribute: "accessibilityLabel")
    return elements("settings-agents-note-scope").contains { element in
      settingsAccessibilityValue(element) == scope || matchingLabels.contains { $0 === element }
    }
  }

  try #require(state.isAgentWorkspaceAvailable)
  try #require(state.agentProfiles.isEmpty)
  try #require(!elements("Set up Other agents", attribute: "accessibilityLabel").isEmpty)
  #expect(elements("Install Agent Connector", attribute: "accessibilityLabel").isEmpty)
  for removedMenu in ["Event subscriptions", "Global privacy", "Activity", "Access"] {
    #expect(elements(removedMenu, attribute: "accessibilityLabel").isEmpty)
  }
  let bannerTitle = "Show agent update banners"
  #expect(elements(bannerTitle, attribute: "accessibilityLabel").isEmpty)
  try capture("default")
  try #require(settingsView(
    withAccessibilityIdentifier: SettingsSearchTarget.agentsVisualStudioCode.accessibilityIdentifier,
    in: host
  ) != nil)
  #expect(elements("settings-agents-open-vscode").isEmpty)
  #expect(opens.isEmpty)
  for (client, name) in [("Claude Code", "claude"), ("Codex", "codex"), ("Other agents", "other-agents")] {
    try await press("Set up \(client)", attribute: "accessibilityLabel")
    try #require(!elements("Hide \(client)", attribute: "accessibilityLabel").isEmpty)
    try capture(name)
  }
  #expect(elements("Hide Codex", attribute: "accessibilityLabel").isEmpty)
  #expect(state.agentProfiles.isEmpty)
  try await press("Hide Other agents", attribute: "accessibilityLabel")
  #expect(elements("Hide Other agents", attribute: "accessibilityLabel").isEmpty)

  try await press("Set up Visual Studio Code", attribute: "accessibilityLabel")
  try #require(!elements("settings-agents-open-vscode").isEmpty)
  try await press("settings-agents-open-vscode")
  try #require(await waitForSettingsAppKitState { state.visualStudioCodeSetupStatus == .requestSent })
  await settleSettingsHost(host)
  let visualStudioCode = try #require(state.agentProfiles.first)
  let initialScope = try #require(state.capabilityProfile(visualStudioCode.id))
  #expect(initialScope.grants.isEmpty && initialScope.allowedCapabilities.isEmpty)
  #expect(visualStudioCode.lastConnectedAt == nil && opens == [.visualStudioCode])
  try #require(!elements("Hide Visual Studio Code", attribute: "accessibilityLabel").isEmpty)
  try capture("vscode-request")

  try await press("Set up Cursor", attribute: "accessibilityLabel")
  try #require(!elements("settings-agents-open-cursor").isEmpty)
  try capture("cursor-setup")
  try await press("settings-agents-open-cursor")
  try #require(await waitForSettingsAppKitState { state.cursorSetupStatus == .manualFallback })
  await settleSettingsHost(host)
  let cursor = try #require(state.agentProfiles.first { $0.displayName == "Cursor" })
  #expect(state.capabilityProfile(cursor.id)?.grants.isEmpty == true)
  #expect(opens == [.visualStudioCode, .cursor])
  try #require(!elements("Copy manual config", attribute: "accessibilityLabel").isEmpty)
  try capture("cursor-fallback")
  try await press("Copy manual config", attribute: "accessibilityLabel")
  try #require(!elements("settings-agents-cursor-manual-instructions").isEmpty)
  try capture("cursor-manual")

  try await press("Manage Visual Studio Code", attribute: "accessibilityLabel")
  try #require(!elements("Hide Visual Studio Code", attribute: "accessibilityLabel").isEmpty)
  let granted = AgentProfileCapabilities(
    profileID: visualStudioCode.id,
    grantRevision: initialScope.grantRevision + 1,
    allowedCapabilities: [.readNotes, .writeNotes],
    grants: [
      .init(scope: .note(noteID: readable.id), authority: .read),
      .init(scope: .note(noteID: editable.id), authority: .write),
    ]
  )
  await state.updateAgentCapabilities(granted, expectedGrantRevision: initialScope.grantRevision)
  try #require(state.capabilityProfile(visualStudioCode.id) == granted)
  await settleSettingsHost(host)
  try #require(scopeIsVisible("Read + write · 2 notes"))
  await state.setAgentNotePrivate(noteID: editable.id, isPrivate: true)
  await settleSettingsHost(host)
  try #require(scopeIsVisible("Read only · 1 note"))
  let afterPrivacy = try #require(state.capabilityProfile(visualStudioCode.id))
  #expect(afterPrivacy.grants == granted.grants)
  #expect(afterPrivacy.allowedCapabilities == granted.allowedCapabilities)
  #expect(afterPrivacy.grantRevision > granted.grantRevision)
  try capture("profile-scope")

  await state.setUpVisualStudioCode(profileID: visualStudioCode.id, expectedCapabilities: granted)
  #expect(state.visualStudioCodeSetupStatus == .profileScopeChanged)
  #expect(opens == [.visualStudioCode, .cursor])
  await state.setUpVisualStudioCode(profileID: visualStudioCode.id, expectedCapabilities: afterPrivacy)
  #expect(state.visualStudioCodeSetupStatus == .requestSent)
  #expect(opens == [.visualStudioCode, .cursor, .visualStudioCode])
  #expect(state.capabilityProfile(visualStudioCode.id) == afterPrivacy)

  await settleSettingsHost(host)
  try await press("settings-agents-edit-capabilities")
  try #require(await waitForSettingsAppKitState { window.attachedSheet != nil })
  let sheet = try #require(window.attachedSheet)
  let cancel = try #require(settingsAccessibilityElements(
    in: sheet, identifier: "Cancel", attribute: "accessibilityLabel"
  ).first)
  try #require(performSettingsAccessibilityPress(cancel))
  try #require(await waitForSettingsAppKitState { window.attachedSheet == nil })
  #expect(state.capabilityProfile(visualStudioCode.id) == afterPrivacy)

  let generic = try #require(await state.addAgentProfile(named: AgentIntegrationKind.genericCLI.rawValue))
  let genericGrants = try #require(state.capabilityProfile(generic.id))
  state.publishAuthenticatedAgentContact(generic.recordingContact(at: Date()))
  await settleSettingsHost(host)
  try await press("Manage Other agents", attribute: "accessibilityLabel")
  try #require(!elements("Hide Other agents", attribute: "accessibilityLabel").isEmpty)
  #expect(state.agentProfiles.filter { $0.displayName == generic.displayName }.map(\.id) == [generic.id])
  #expect(state.agentProfiles.first { $0.id == generic.id }?.lastConnectedAt != nil)
  #expect(state.capabilityProfile(generic.id) == genericGrants)
  try capture("others-connected")
  try await press("Hide Other agents", attribute: "accessibilityLabel")

  try await press("Manage Visual Studio Code", attribute: "accessibilityLabel")
  host.rootView = FleckApp.settingsSceneContent(runtime: fixture.runtime, appState: state)
    .environment(\.dynamicTypeSize, .accessibility1)
  window.setContentSize(NSSize(width: 840, height: 600))
  await settleSettingsHost(host)
  try #require(!elements("settings-agents-edit-capabilities").isEmpty)
  try capture("accessibility")

  host.rootView = FleckApp.settingsSceneContent(runtime: fixture.runtime, appState: state)
    .environment(\.dynamicTypeSize, .large)
  window.setContentSize(size)
  fixture.runtime.requestSettings(.editing)
  await settleSettingsHost(host)
  let generalBannerID = SettingsSearchTarget.generalAgentUpdateBanners.accessibilityIdentifier
  try #require(await waitForSettingsAppKitState {
    settingsView(withAccessibilityIdentifier: generalBannerID, in: host) != nil
  })
  let generalBannerPreference = state.preferences.showAgentUpdateBanners
  try await press(bannerTitle, attribute: "accessibilityLabel")
  #expect(state.preferences.showAgentUpdateBanners == !generalBannerPreference)
  try await press(bannerTitle, attribute: "accessibilityLabel")
  #expect(state.preferences.showAgentUpdateBanners == generalBannerPreference)
  try capture("general-banners")
  let managePrivacyID = SettingsSearchTarget.generalAgentPrivacy.accessibilityIdentifier
  try #require(await waitForSettingsAppKitState {
    !elements(managePrivacyID).isEmpty
  })
  try await press(managePrivacyID)
  try #require(await waitForSettingsAppKitState { window.attachedSheet != nil })
  let privacySheet = try #require(window.attachedSheet)
  try #require(await waitForSettingsAppKitState {
    !settingsAccessibilityElements(in: privacySheet, identifier: "settings-agent-refresh-subscriptions").isEmpty
  })
  #expect(!settingsAccessibilityElements(in: privacySheet,
    identifier: "settings-agent-exclude-note-\(editable.id.uuidString)").isEmpty)
  #expect(state.agentPrivateNoteIDs.contains(editable.id))
  if let dir = ProcessInfo.processInfo.environment["FLECK_SETTINGS_WINDOW_CAPTURE_DIR"],
    let content = privacySheet.contentView
  {
    try settingsCapture(content, named: "settings-agent-privacy.png", in: dir)
  }
}

@Test @MainActor
func AgentsSettingsPaperParityRendersMonochromeStates() async throws {
  let previousAccessibility = enableSettingsAccessibility()
  defer { restoreSettingsAccessibility(previousAccessibility) }
  let readable = Note(title: "Field notes")
  let editable = Note(title: "Q1 plan")
  let fixture = try await RuntimeFixture(
    finalText: nil,
    makeAppState: { store in
      AppState(
        store: store,
        agentProfileStore: AgentProfileStore(
          profilesURL: store.rootURL.appendingPathComponent("paper-profiles.json"),
          secretStore: EventIPCSecretStore()
        ),
        provisionAgentProfile: { _, _ in },
        disconnectAgentProfile: { _ in },
        prepareAgentInstallConnector: { URL(fileURLWithPath: "/tmp/Synthetic Fleck/fleck") },
        prepareAgentConnector: { URL(fileURLWithPath: "/tmp/Synthetic Fleck/fleck") },
        openAgentInstallPrompt: { _, _ in true }
      )
    },
    routingNotes: [readable, editable]
  )
  let state = fixture.appState
  await state.waitUntilInitialLoad()
  await state.prepareAgentConnector(force: true)
  #expect(state.isAgentConnectorInstalled)
  state.updatePreferences {
    $0.theme = .dark
    $0.colorTheme = .monochrome
    $0.chromeAppearance = .solid
    $0.reduceMotionInFleck = true
  }
  state.refreshThemeSnapshot()
  let host = NSHostingView(rootView: FleckApp.settingsSceneContent(
    runtime: fixture.runtime, appState: state
  ).environment(\.dynamicTypeSize, .large))
  let size = NSSize(width: 900, height: 760)
  let window = NSWindow(
    contentRect: NSRect(origin: .zero, size: size),
    styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
    backing: .buffered,
    defer: false
  )
  window.toolbar = NSToolbar(identifier: "settings-agents-paper-parity")
  window.toolbarStyle = .unifiedCompact
  window.contentView = host
  window.setContentSize(size)
  window.orderFrontRegardless()
  defer {
    window.orderOut(nil)
    window.contentView = nil
  }
  await settleSettingsHost(host)
  fixture.runtime.requestSettings(.agents)
  await settleSettingsHost(host)
  window.makeFirstResponder(nil)
  await settleSettingsHost(host)

  func elements(_ value: String, attribute: String = "accessibilityIdentifier") -> [NSObject] {
    settingsAccessibilityElements(in: host, identifier: value, attribute: attribute)
  }
  func press(_ value: String, attribute: String = "accessibilityLabel") async throws {
    let element = try #require(elements(value, attribute: attribute).first, "Missing \(value)")
    try #require(performSettingsAccessibilityPress(element), "Could not press \(value)")
    await settleSettingsHost(host)
  }
  func capture(_ theme: String, _ name: String) throws {
    guard
      let directory = ProcessInfo.processInfo.environment["FLECK_AGENTS_P1_CAPTURE_DIR"]
    else { return }
    try settingsCapture(
      host.superview ?? host,
      named: "p1-\(theme)-\(name).png",
      in: directory
    )
  }

  let claude = try #require(
    await state.addAgentProfile(named: AgentIntegrationKind.claudeCode.displayName)
  )
  let grants = AgentProfileCapabilities(
    profileID: claude.id,
    grantRevision: (state.capabilityProfile(claude.id)?.grantRevision ?? 0) + 1,
    allowedCapabilities: [.readNotes, .writeNotes],
    grants: [
      .init(scope: .note(noteID: readable.id), authority: .read),
      .init(scope: .note(noteID: editable.id), authority: .write),
    ]
  )
  await state.updateAgentCapabilities(
    grants,
    expectedGrantRevision: state.capabilityProfile(claude.id)?.grantRevision ?? 0
  )
  state.publishAuthenticatedAgentContact(claude.recordingContact(at: Date()))
  _ = try #require(await state.addAgentProfile(named: AgentInstallClient.cursor.rawValue))
  await settleSettingsHost(host)

  for (appearance, name) in [(AppTheme.dark, "dark"), (AppTheme.light, "light")] {
    state.updatePreferences {
      $0.theme = appearance
      $0.colorTheme = .monochrome
      $0.chromeAppearance = .solid
      $0.reduceMotionInFleck = true
    }
    state.refreshThemeSnapshot()
    host.rootView = FleckApp.settingsSceneContent(
      runtime: fixture.runtime, appState: state
    ).environment(\.dynamicTypeSize, .large)
    await settleSettingsHost(host)
    window.makeFirstResponder(nil)
    await settleSettingsHost(host)

    try capture(name, "collapsed")

    try await press("Manage Claude Code")
    try #require(!elements("Hide Claude Code", attribute: "accessibilityLabel").isEmpty)
    try await press("Show setup steps")
    try #require(elements("Create Claude Code profile", attribute: "accessibilityLabel").isEmpty)
    try capture(name, "claude-expanded")

    try await press("Hide Claude Code")
    try await press("Set up OpenCode")
    try capture(name, "opencode-no-profile")

    try await press("Hide OpenCode")
    try await press("Manage Cursor")
    try await press("Show setup steps")
    try capture(name, "cursor-expanded")

    try await press("Hide Cursor")
    try await press("Manage Claude Code")
    try #require(!elements("settings-agents-edit-capabilities").isEmpty)
    try capture(name, "connected-manage")

    try await press("settings-agents-rename-profile", attribute: "accessibilityIdentifier")
    try #require(!elements("settings-agents-rename-field").isEmpty)
    try capture(name, "rename")
    try await press("settings-agents-cancel-rename", attribute: "accessibilityIdentifier")
    try await press("Hide Claude Code")
  }

  if let directory = ProcessInfo.processInfo.environment["FLECK_AGENTS_P2_CAPTURE_DIR"] {
    for choice in NotesSolidThemeChoice.all {
      for (appearance, name) in [(AppTheme.dark, "dark"), (AppTheme.light, "light")] {
        state.updatePreferences { preferences in
          preferences.theme = appearance
          preferences.chromeAppearance = .solid
          preferences.reduceMotionInFleck = true
          choice.select(in: &preferences)
        }
        state.refreshThemeSnapshot()
        host.rootView = FleckApp.settingsSceneContent(
          runtime: fixture.runtime, appState: state
        ).environment(\.dynamicTypeSize, .large)
        await settleSettingsHost(host)
        window.makeFirstResponder(nil)
        await settleSettingsHost(host)

        try await press("Manage Claude Code")
        try await press("Show setup steps")
        try settingsCapture(
          host.superview ?? host,
          named: "\(choice.identifier)-\(name).png",
          in: directory
        )
        try await press("Hide Claude Code")
      }
    }
    state.updatePreferences { preferences in
      preferences.theme = .dark
      preferences.colorTheme = .monochrome
      preferences.notesSolidTheme = nil
    }
    state.refreshThemeSnapshot()
  }

  #expect(window.contentView === host)
  #expect(state.agentProfiles.count == 2)
}

@Test @MainActor func DictationRuntimeDeletedChoiceShowsActionableFailureWithOnlyValidChoices()
  async throws
{
  let sleeper = RuntimeCapsuleSleeper()
  let project = Note(title: "Projects", body: "Roadmap")
  let personal = Note(title: "Personal", body: "Weekend")
  let fixture = try await RuntimeFixture(
    finalText: "Still in Inbox",
    capsuleEnabled: true,
    routingNotes: [project, personal],
    ambiguousRouting: true,
    capsuleSleeper: { duration in await sleeper.sleep(duration) }
  )
  await fixture.runtime.awaitStartupAssessment()
  await fixture.runtime.toggle()
  await fixture.runtime.toggle()
  let captureID = try #require(fixture.runtime.coordinator.routingAmbiguity?.captureID)
  fixture.appState.workspace.notes.removeAll { $0.id == project.id }

  #expect(
    await fixture.runtime.coordinator.chooseDestination(
      captureID: captureID,
      noteID: project.id
    ) == .failed(
      status: "Inbox saved · retry",
      message: "Still saved to Inbox. Projects is no longer available. Choose another note or keep this dictation in Inbox."
    )
  )
  #expect(fixture.runtime.coordinator.routingAmbiguity?.captureID == captureID)
  #expect(fixture.runtime.coordinator.routingAmbiguity?.choices.map(\.destination.noteID) == [personal.id])
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentContext.status == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(fixture.runtime.capsuleController.presentationModel.action == nil)
  #expect(!fixture.runtime.capsuleController.panel.allowsActions)
  #expect(fixture.runtime.recoveryAction == .undo)
  #expect(await sleeper.requestedDurations.isEmpty)
  #expect(fixture.appState.workspace.notes.first(where: {
    $0.title.caseInsensitiveCompare("Inbox") == .orderedSame
  })?.body.contains("Still in Inbox") == true)

  fixture.appState.updatePreferences { $0.dictationCapsuleEnabled = false }
  fixture.runtime.preferencesDidChange()
  fixture.appState.updatePreferences { $0.dictationCapsuleEnabled = true }
  fixture.runtime.preferencesDidChange()
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(fixture.runtime.coordinator.routingAmbiguity?.captureID == captureID)
  #expect(fixture.runtime.coordinator.routingAmbiguity?.choices.map(\.destination.noteID) == [personal.id])

  #expect(
    await fixture.runtime.coordinator.chooseDestination(
      captureID: captureID,
      noteID: personal.id
    ) == .completed
  )

  #expect(fixture.runtime.coordinator.routingAmbiguity == nil)
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(!fixture.runtime.capsuleController.panel.allowsActions)
  #expect(fixture.appState.workspace.notes.first(where: { $0.id == personal.id })?.body.contains("Still in Inbox") == true)
  #expect(fixture.appState.workspace.notes.first(where: {
    $0.title.caseInsensitiveCompare("Inbox") == .orderedSame
  })?.body.contains("Still in Inbox") == false)
  let record = try #require(fixture.history.records.first)
  #expect(record.destination?.noteID == personal.id)
  #expect(record.insertionOutcome == .saved)
  #expect(await sleeper.requestedDurations.isEmpty)
}

@Test func DictationCapsuleShowsInboxFallbackReasonWithoutReplacingSavedStatus() {
  let presentation = DictationCapsulePresentation(
    status: .routing,
    context: .init(
      status: .routing,
      detailText: "No clear destination"
    )
  )

  #expect(presentation.visibleText == "Organizing")
  #expect(presentation.secondaryVisibleText == "No clear destination")
  #expect(presentation.voiceOverText == "Organizing dictation. No clear destination")
}

@Test @MainActor func DictationRuntimeNormalInboxFallbackOffersAllNotesThenMovesOnce()
  async throws
{
  let sleeper = RuntimeCapsuleSleeper()
  let notes = (0..<6).map { Note(title: $0 == 0 ? "Note" : "Note \($0 + 1)") }
  let fixture = try await RuntimeFixture(
    finalText: "Move this saved capture",
    capsuleEnabled: true,
    routingNotes: notes,
    ambiguousRouting: true,
    capsuleSleeper: { duration in await sleeper.sleep(duration) }
  )
  await fixture.runtime.awaitStartupAssessment()

  await fixture.runtime.toggle()
  await fixture.runtime.toggle()

  let captureID = try #require(fixture.runtime.coordinator.routingAmbiguity?.captureID)
  #expect(fixture.runtime.coordinator.routingAmbiguity?.choices.count == 6)
  #expect(fixture.runtime.coordinator.routingAmbiguity?.choices.map(\.destination.noteID) == notes.map(\.id))
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentContext.status == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(!fixture.runtime.capsuleController.panel.allowsActions)
  #expect(fixture.runtime.recoveryAction == .undo)
  #expect(await sleeper.requestedDurations.isEmpty)
  let initialRecord = try #require(fixture.history.records.first)
  #expect(initialRecord.destination?.title == "Inbox")
  #expect(initialRecord.insertionOutcome == .saved)

  #expect(
    await fixture.runtime.coordinator.chooseDestination(
      captureID: captureID,
      noteID: notes[0].id
    ) == .completed
  )

  #expect(fixture.runtime.coordinator.routingAmbiguity == nil)
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentContext.status == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(!fixture.runtime.capsuleController.panel.allowsActions)
  #expect(await sleeper.requestedDurations.isEmpty)
  #expect(fixture.appState.workspace.notes.first(where: { $0.id == notes[0].id })?
    .body.contains("Move this saved capture") == true)
  #expect(fixture.appState.workspace.notes.first(where: {
    $0.title.caseInsensitiveCompare("Inbox") == .orderedSame
  })?.body.contains("Move this saved capture") == false)
  let record = try #require(fixture.history.records.first)
  #expect(record.destination?.noteID == notes[0].id)
  #expect(record.insertionOutcome == .saved)
}

@Test @MainActor func DictationRuntimeKeepsInboxActionWhenEveryChoiceWasDeleted()
  async throws
{
  let sleeper = RuntimeCapsuleSleeper()
  let project = Note(title: "Projects", body: "Roadmap")
  let personal = Note(title: "Personal", body: "Weekend")
  let fixture = try await RuntimeFixture(
    finalText: "Keep after every choice disappears",
    capsuleEnabled: true,
    routingNotes: [project, personal],
    ambiguousRouting: true,
    capsuleSleeper: { duration in await sleeper.sleep(duration) }
  )
  await fixture.runtime.awaitStartupAssessment()
  await fixture.runtime.toggle()
  await fixture.runtime.toggle()
  let captureID = try #require(fixture.runtime.coordinator.routingAmbiguity?.captureID)
  fixture.appState.workspace.notes.removeAll { $0.id == project.id || $0.id == personal.id }

  #expect(
    await fixture.runtime.coordinator.chooseDestination(
      captureID: captureID,
      noteID: project.id
    ) == .failed(
      status: "Inbox saved · keep/undo",
      message: "Still saved to Inbox. Projects is no longer available. Keep this dictation in Inbox or use Undo."
    )
  )
  #expect(fixture.runtime.coordinator.routingAmbiguity?.captureID == captureID)
  #expect(fixture.runtime.coordinator.routingAmbiguity?.choices.isEmpty == true)
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(!fixture.runtime.capsuleController.panel.allowsActions)
  #expect(fixture.runtime.recoveryAction == .undo)
  #expect(await sleeper.requestedDurations.isEmpty)
  #expect(fixture.appState.workspace.notes.first(where: {
    $0.title.caseInsensitiveCompare("Inbox") == .orderedSame
  })?.body.contains("Keep after every choice disappears") == true)

  #expect(
    await fixture.runtime.coordinator.chooseDestination(
      captureID: captureID,
      noteID: nil
    ) == .completed
  )
  #expect(fixture.runtime.coordinator.routingAmbiguity == nil)
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(await sleeper.requestedDurations.isEmpty)
  let record = try #require(fixture.history.records.first)
  #expect(record.destination?.title == "Inbox")
  #expect(record.insertionOutcome == .saved)
}

@Test @MainActor func DictationRuntimeClearsOldFailureWhenAlternateMoveIsPending()
  async throws
{
  let project = Note(title: "Projects", body: "Roadmap")
  let personal = Note(title: "Personal", body: "Weekend")
  let fixture = try await RuntimeFixture(
    finalText: "Move after retry failure",
    capsuleEnabled: true,
    routingNotes: [project, personal],
    ambiguousRouting: true,
    cleanupFails: true,
    historySaveFailureAttempt: 3,
    historySaveBlockingAttempt: 4
  )
  await fixture.runtime.awaitStartupAssessment()
  await fixture.runtime.toggle()
  await fixture.runtime.toggle()
  let captureID = try #require(fixture.runtime.coordinator.routingAmbiguity?.captureID)

  #expect(
    await fixture.runtime.coordinator.chooseDestination(
      captureID: captureID,
      noteID: project.id
    ) == .failed(
      status: "Projects saved raw · retry",
      message: "Still saved to Projects without cleanup. Dictation History could not be updated. Retry Projects in Dictation History."
    )
  )
  #expect(fixture.history.errorMessage != nil)
  #expect(fixture.runtime.coordinator.routingAmbiguity?.captureID == captureID)
  let retry = Task {
    await fixture.runtime.coordinator.chooseDestination(
      captureID: captureID,
      noteID: project.id
    )
  }
  await fixture.historySaveGate.waitUntilWaiting()

  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentContext.status == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(fixture.runtime.capsuleController.presentationModel.action == nil)
  #expect(!fixture.runtime.capsuleController.panel.allowsActions)
  #expect(fixture.runtime.coordinator.routingAmbiguity?.captureID == captureID)

  await fixture.historySaveGate.open()
  #expect(await retry.value == .completed)
  #expect(fixture.runtime.coordinator.routingAmbiguity == nil)
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(fixture.appState.workspace.notes.first(where: { $0.id == personal.id })?
    .body.contains("Move after retry failure") == false)
  #expect(fixture.appState.workspace.notes.first(where: { $0.id == project.id })?
    .body.contains("Move after retry failure") == true)
  #expect(fixture.appState.workspace.notes.first(where: {
    $0.title.caseInsensitiveCompare("Inbox") == .orderedSame
  })?.body.contains("Move after retry failure") == false)
  let record = try #require(fixture.history.records.first)
  #expect(record.destination?.noteID == project.id)
  #expect(record.cleanupOutcome == .usedRaw)
}

@Test @MainActor func DictationRuntimeCompletesChoiceReplayedDuringInFlightDisableAndReenable()
  async throws
{
  let sleeper = RuntimeCapsuleSleeper()
  let project = Note(title: "Projects", body: "Roadmap")
  let personal = Note(title: "Personal", body: "Weekend")
  let fixture = try await RuntimeFixture(
    finalText: "Move while capsule is hidden",
    capsuleEnabled: true,
    routingNotes: [project, personal],
    ambiguousRouting: true,
    historySaveBlockingAttempt: 3,
    capsuleSleeper: { duration in await sleeper.sleep(duration) }
  )
  await fixture.runtime.awaitStartupAssessment()
  await fixture.runtime.toggle()
  await fixture.runtime.toggle()
  let captureID = try #require(fixture.runtime.coordinator.routingAmbiguity?.captureID)

  let move = Task {
    await fixture.runtime.coordinator.chooseDestination(
      captureID: captureID,
      noteID: project.id
    )
  }
  await fixture.historySaveGate.waitUntilWaiting()
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentContext.status == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(!fixture.runtime.capsuleController.panel.allowsActions)
  #expect(fixture.runtime.coordinator.routingAmbiguity?.captureID == captureID)

  fixture.appState.updatePreferences { $0.dictationCapsuleEnabled = false }
  fixture.runtime.preferencesDidChange()
  #expect(fixture.runtime.currentCapsuleStatus == nil)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)

  fixture.appState.updatePreferences { $0.dictationCapsuleEnabled = true }
  fixture.runtime.preferencesDidChange()
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(fixture.runtime.coordinator.routingAmbiguity?.captureID == captureID)

  await fixture.historySaveGate.open()
  #expect(await move.value == .completed)

  #expect(fixture.runtime.coordinator.routingAmbiguity == nil)
  #expect(fixture.runtime.currentCapsuleStatus == .idle)
  #expect(fixture.runtime.capsuleController.currentChooser == nil)
  #expect(await sleeper.requestedDurations.isEmpty)
  #expect(fixture.appState.workspace.notes.first(where: { $0.id == project.id })?
    .body.contains("Move while capsule is hidden") == true)
  #expect(fixture.appState.workspace.notes.first(where: {
    $0.title.caseInsensitiveCompare("Inbox") == .orderedSame
  })?.body.contains("Move while capsule is hidden") == false)
  let record = try #require(fixture.history.records.first)
  #expect(record.destination?.noteID == project.id)
  #expect(record.insertionOutcome == .saved)
}

private func inboxReviewRoutingNotes() -> [Note] {
  [
    Note(title: "Fleck", body: "Fleck development and audio recording fixes"),
    Note(title: "School", body: "Class schedules and study plans"),
    Note(title: "Inbox", body: "Existing Inbox thought"),
  ]
}

@MainActor
private func makeInboxReviewRuntime(
  sleeper: RuntimeCapsuleSleeper,
  historySaveFailureAttempt: Int? = nil
) async throws -> (RuntimeFixture, notes: [Note], captureID: UUID) {
  let notes = inboxReviewRoutingNotes()
  let fixture = try await RuntimeFixture(
    finalText: "For Fleck, fix recording and for botany, press leaves",
    capsuleEnabled: true,
    routingNotes: notes,
    historySaveFailureAttempt: historySaveFailureAttempt,
    router: TopicAwareDictationRouter(),
    capsuleSleeper: { duration in await sleeper.sleep(duration) }
  )
  await fixture.runtime.awaitStartupAssessment()
  await fixture.runtime.toggle()
  await fixture.runtime.toggle()
  await fixture.runtime.shortcutController.waitForTerminalObservation()
  let captureID = try #require(
    fixture.runtime.coordinator.inboxDestinationMenuSnapshot()?.ambiguity.captureID
  )
  return (fixture, notes, captureID)
}

@MainActor
private func historyInboxChoice(
  for chooser: DictationCapsuleChooser,
  titled title: String
) -> (chooser: DictationCapsuleChooser, noteID: UUID?)? {
  var presented: (chooser: DictationCapsuleChooser, noteID: UUID?)?
  let items = DictationHistoryInboxReview.items(for: chooser) { presentedChooser, noteID in
    presented = (presentedChooser, noteID)
  }
  guard let item = items.first(where: { $0.title == title }) else { return nil }
  item.action()
  return presented
}

@Suite(.serialized) @MainActor struct DictationRuntimePartialFilingHistoryChooserTests {
  enum Completion: CaseIterable {
    case move, keep, metadataRetry
  }

  @Test(arguments: Completion.allCases)
  func DictationRuntimeInboxReviewDoesNotHoldDeferredReplay(
    _ completion: Completion
  ) async throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("review-wake-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = PendingDictationStore(rootURL: root)
    let replayer = InboxChoiceReplayProbe()
    let queue = PendingDictationQueue(
      store: store,
      isFiled: { _ in false },
      canReplay: { replayer.canReplay() },
      canRequestModelLoad: { false },
      publish: { _ in }
    )
    queue.replayer = replayer
    let notes = inboxReviewRoutingNotes()
    let fixture = try await RuntimeFixture(
      finalText: "For Fleck, fix recording and for botany, press leaves",
      capsuleEnabled: false,
      routingNotes: notes,
      historySaveFailureAttempt: completion == .metadataRetry ? 3 : nil,
      router: TopicAwareDictationRouter(),
      pendingDictations: queue
    )
    defer { fixture.releaseRuntime() }
    let runtime = try #require(fixture.runtime)
    let coordinator = runtime.coordinator
    coordinator.setPendingDictationQueue(queue)
    replayer.canReplay = { [weak coordinator] in
      coordinator?.canConfigureShortcut ?? false
    }

    await runtime.awaitStartupAssessment()
    await runtime.toggle()
    await runtime.toggle()
    await runtime.shortcutController.waitForTerminalObservation()
    let choice = try #require(runtime.inboxChooser)
    let school = try #require(notes.first { $0.title == "School" })
    let secondCapture = UUID()
    try store.persist(id: secondCapture, samples: [0.25], sampleRate: 16_000, capturedAt: Date())
    await queue.refresh()
    await queue.drain()
    #expect(replayer.captures == [secondCapture])
    #expect(!queue.hasPending)
    #expect(store.pending().isEmpty)
    #expect(runtime.inboxChooser?.captureID == choice.captureID)

    var presented = try #require(runtime.inboxChooser)
    if completion == .metadataRetry {
      await runtime.chooseInboxDestination(presented, noteID: school.id)
      let retry = try #require(runtime.inboxChooser)
      #expect(retry.choices.map(\.id) == [school.id])
      #expect(!retry.allowsKeepInInbox)
      presented = retry
    }

    await runtime.chooseInboxDestination(
      presented, noteID: completion == .keep ? nil : school.id
    )
    #expect(runtime.inboxChooser == nil)
    #expect(replayer.captures == [secondCapture])
    #expect(store.pending().isEmpty)
    await runtime.shutdown()
  }

  @Test
  func DictationRuntimeInboxChoiceCompletingAfterShutdownDoesNotWakeReplay() async throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("review-quit-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let enumerations = OSAllocatedUnfairLock(initialState: 0)
    let store = PendingDictationStore(rootURL: root, now: {
      enumerations.withLock { $0 += 1 }
      return Date()
    })
    weak var appState: AppState?
    var publishes = 0
    let queue = PendingDictationQueue(
      store: store,
      isFiled: { id in
        appState?.workspace.dictationFilingLedger.commits.contains {
          $0.captureID == id
        } ?? false
      },
      canReplay: { false },
      canRequestModelLoad: { false },
      publish: { _ in publishes += 1 }
    )
    let fixture = try await RuntimeFixture(
      finalText: "For Fleck, fix recording and for botany, press leaves",
      routingNotes: inboxReviewRoutingNotes(),
      historySaveBlockingAttempt: 3,
      router: TopicAwareDictationRouter(),
      pendingDictations: queue
    )
    defer { fixture.releaseRuntime() }
    appState = fixture.appState
    let runtime = try #require(fixture.runtime)
    let coordinator = runtime.coordinator
    coordinator.setPendingDictationQueue(queue)
    queue.replayer = coordinator
    await runtime.awaitStartupAssessment()
    await runtime.toggle()
    await runtime.toggle()
    await runtime.shortcutController.waitForTerminalObservation()
    let choice = try #require(runtime.inboxChooser)
    try #require(choice.allowsKeepInInbox)
    try #require(fixture.appState.workspace.dictationFilingLedger.commits.contains {
      $0.captureID == choice.captureID
    })

    try store.persist(id: choice.captureID, samples: [0.25], sampleRate: 16_000, capturedAt: Date())
    let raw = try store.rawAudio(for: choice.captureID)
    await queue.refresh()
    try #require(queue.hasPending)

    let keep = Task { @MainActor in
      await runtime.chooseInboxDestination(choice, noteID: nil)
    }
    await fixture.historySaveGate.waitUntilWaiting()
    #expect(coordinator.recoveryOperationInFlight)
    await runtime.shutdown()
    #expect(queue.replayer == nil)
    let priorEnumerations = enumerations.withLock { $0 }
    let priorPublishes = publishes
    await fixture.historySaveGate.open()
    await keep.value

    #expect(runtime.inboxChooser == nil)
    #expect(!coordinator.recoveryOperationInFlight)
    let record = try #require(fixture.history.records.first { $0.id == choice.captureID })
    #expect(record.requiresInboxReview == nil)
    let unexpectedDrain = await waitForRuntimeCondition(timeout: .milliseconds(100)) {
      enumerations.withLock { $0 } != priorEnumerations || publishes != priorPublishes
    }
    #expect(!unexpectedDrain)
    if unexpectedDrain {
      _ = await waitForRuntimeCondition { !queue.hasPending }
    }
    #expect(publishes == priorPublishes)
    #expect(queue.hasPending)
    #expect((try? store.rawAudio(for: choice.captureID)) == raw)
    #expect(store.pending().map(\.id) == [choice.captureID])
  }

  @Test @MainActor func DictationRuntimePartialFilingReturnsToStandbyAndKeepsChooserForHistory()
    async throws
  {
    let sleeper = RuntimeCapsuleSleeper()
    let (fixture, _, captureID) = try await makeInboxReviewRuntime(sleeper: sleeper)
    let controller = fixture.runtime.capsuleController
    #expect(fixture.runtime.currentCapsuleStatus == .idle)
    #expect(controller.currentContext.status == .idle)
    #expect(controller.currentChooser == nil)
    #expect(controller.errorPresentationModel.presentation == nil)
    #expect(await sleeper.requestedDurations.isEmpty)
    let chooser = try #require(fixture.runtime.inboxChooser)
    #expect(chooser.captureID == captureID)
    #expect(Set(chooser.choices.map(\.title)).isSuperset(of: ["School"]))
    let record = try #require(fixture.history.records.first { $0.id == captureID })
    #expect(record.requiresInboxReview == true)
    #expect(DictationHistoryInboxReview.chooser(fixture.runtime.inboxChooser, for: record) == chooser)
    await fixture.runtime.shutdown()
  }

  @Test @MainActor func DictationRuntimeInboxReviewMovesOnlyTheInboxPortionAndOneUndoRestoresNotes()
    async throws
  {
    let sleeper = RuntimeCapsuleSleeper()
    let (fixture, notes, captureID) = try await makeInboxReviewRuntime(sleeper: sleeper)
    func body(_ title: String) -> String? {
      fixture.appState.workspace.notes.first { $0.title == title }?.body
    }
    let fleckAfterSave = try #require(body("Fleck"))
    let inboxAfterSave = try #require(body("Inbox"))
    #expect(fleckAfterSave != notes[0].body)
    #expect(inboxAfterSave.hasPrefix(notes[2].body))
    #expect(inboxAfterSave != notes[2].body)
    #expect(body("School") == notes[1].body)

    let chooser = try #require(fixture.runtime.inboxChooser)
    #expect(chooser.captureID == captureID)
    let school = try #require(chooser.choices.first { $0.title == "School" })
    await fixture.runtime.chooseInboxDestination(chooser, noteID: school.id)
    #expect(fixture.runtime.currentCapsuleStatus == .idle)
    #expect(body("Fleck") == fleckAfterSave)
    #expect(body("Inbox") == notes[2].body)
    #expect(body("School") != notes[1].body)
    #expect(body("School")?.hasPrefix(notes[1].body) == true)
    #expect(fixture.runtime.coordinator.inboxDestinationMenuSnapshot() == nil)
    #expect(fixture.runtime.coordinator.recoveryAction == .undo)

    await fixture.runtime.performRecoveryAction()
    #expect(body("Fleck") == notes[0].body)
    #expect(body("School") == notes[1].body)
    #expect(body("Inbox") == notes[2].body)
    #expect(fixture.runtime.coordinator.recoveryReceipt == nil)
    await sleeper.resumeAll()
    await fixture.runtime.shutdown()
  }

  @Test @MainActor func DictationRuntimeInboxReviewKeepLeavesNotesAndReturnsToStandby() async throws {
    let sleeper = RuntimeCapsuleSleeper()
    let (fixture, notes, captureID) = try await makeInboxReviewRuntime(sleeper: sleeper)
    let bodies = fixture.appState.workspace.notes.map(\.body)
    let chooser = try #require(fixture.runtime.inboxChooser)
    #expect(chooser.captureID == captureID)
    await fixture.runtime.chooseInboxDestination(chooser, noteID: nil)
    #expect(fixture.runtime.currentCapsuleStatus == .idle)
    #expect(fixture.appState.workspace.notes.map(\.body) == bodies)
    #expect(fixture.runtime.coordinator.inboxDestinationMenuSnapshot() == nil)
    await fixture.runtime.performRecoveryAction()
    #expect(fixture.appState.workspace.notes.first { $0.title == "Inbox" }?.body == notes[2].body)
    #expect(fixture.appState.workspace.notes.first { $0.title == "Fleck" }?.body == notes[0].body)
    await sleeper.resumeAll()
    await fixture.runtime.shutdown()
  }

  @Test @MainActor func DictationRuntimeInboxReviewMovesIntoTheMatchedNoteAndOneUndoRestoresNotes()
    async throws
  {
    let sleeper = RuntimeCapsuleSleeper()
    let (fixture, notes, captureID) = try await makeInboxReviewRuntime(sleeper: sleeper)
    func body(_ title: String) -> String? {
      fixture.appState.workspace.notes.first { $0.title == title }?.body
    }
    let fleckAfterSave = try #require(body("Fleck"))
    let chooser = try #require(fixture.runtime.inboxChooser)
    #expect(chooser.captureID == captureID)
    let fleck = try #require(chooser.choices.first { $0.title == "Fleck" })
    await fixture.runtime.chooseInboxDestination(chooser, noteID: fleck.id)
    #expect(fixture.runtime.currentCapsuleStatus == .idle)
    #expect(body("Inbox") == notes[2].body)
    #expect(body("School") == notes[1].body)
    let fleckAfterMove = try #require(body("Fleck"))
    #expect(fleckAfterMove.hasPrefix(fleckAfterSave))
    #expect(fleckAfterMove != fleckAfterSave)

    await fixture.runtime.performRecoveryAction()
    #expect(body("Fleck") == notes[0].body)
    #expect(body("School") == notes[1].body)
    #expect(body("Inbox") == notes[2].body)
    await sleeper.resumeAll()
    await fixture.runtime.shutdown()
  }
}

@MainActor
private final class InboxChoiceReplayProbe: PendingDictationReplaying {
  var canReplay: () -> Bool = { false }
  var onReplay: () -> Void = {}
  private(set) var captures: [UUID] = []

  func replayPendingDictation(id: UUID, audioDuration: Duration) async -> PendingDictationReplayResult {
    captures.append(id)
    onReplay()
    return .finished(.saved(mode: .smartCapture, cleanup: .cleaned, destination: nil))
  }
}

@MainActor
private final class ParkedPillFixture {
  let root = FileManager.default.temporaryDirectory
    .appendingPathComponent("parked-pill-\(UUID().uuidString)", isDirectory: true)
  let store: PendingDictationStore
  let replayer = ParkedPillReplayProbe()
  let queue: PendingDictationQueue
  let fixture: RuntimeFixture

  init(replayable: Bool, carriedOverID: UUID? = nil, finalText: String? = "Parked pill capture") async throws {
    store = PendingDictationStore(rootURL: root)
    if let carriedOverID {
      try store.persist(id: carriedOverID, samples: [0.25], sampleRate: 16_000, capturedAt: Date())
    }
    let replayer = replayer
    queue = PendingDictationQueue(
      store: store,
      isFiled: { _ in false },
      canReplay: { replayer.canReplay },
      canRequestModelLoad: { true },
      waitForResources: { try await Task.sleep(for: .seconds(3_600)) },
      publish: { _ in }
    )
    queue.replayer = replayer
    replayer.canReplay = replayable
    fixture = try await RuntimeFixture(
      finalText: finalText,
      capsuleEnabled: true,
      pendingDictations: queue
    )
    fixture.runtime.coordinator.setPendingDictationQueue(queue)
    await fixture.runtime.awaitStartupAssessment()
  }

  var status: DictationCapsuleStatus? { fixture.runtime.currentCapsuleStatus }

  func park() async throws -> UUID {
    let id = UUID()
    try #require(await queue.persist(
      UntranscribedDictationRecording(samples: [0.25], sampleRate: 16_000),
      id: id, capturedAt: Date(), automaticallyFiles: true
    ))
    return id
  }

  func tearDown() async {
    queue.stop()
    await fixture.runtime.shutdown()
    fixture.releaseRuntime()
    try? FileManager.default.removeItem(at: root)
  }
}

@MainActor
private final class ParkedPillReplayProbe: PendingDictationReplaying {
  var canReplay = false
  var result: PendingDictationReplayResult = .finished(
    .saved(mode: .smartCapture, cleanup: .cleaned, destination: nil)
  )
  private(set) var replayed: [UUID] = []

  func replayPendingDictation(id: UUID, audioDuration: Duration) async -> PendingDictationReplayResult {
    replayed.append(id)
    return result
  }
}

@Suite(.serialized) @MainActor struct DictationParkedPillTests {
  @Test func aCarriedOverRecordingDoesNotRaiseAPillOnStartupOrAtReplayCompletion() async throws {
    let id = UUID()
    let pill = try await ParkedPillFixture(replayable: false, carriedOverID: id, finalText: nil)
    await pill.queue.refresh()
    #expect(pill.queue.hasPending)
    #expect(pill.status == .idle)

    let outcome = await pill.fixture.runtime.coordinator.replayPendingDictation(
      id: id, audioDuration: .seconds(1)
    )
    if case .finished(.noSpeech) = outcome {} else {
      Issue.record("Expected the replay to reach a no-speech terminal")
    }
    #expect(pill.status == .idle)
    await pill.tearDown()
  }

  @Test func aParkedCaptureHoldsTheProcessingPill() async throws {
    let pill = try await ParkedPillFixture(replayable: false)
    #expect(pill.status != .finalizing)
    _ = try await pill.park()
    #expect(pill.status == .finalizing)
    await pill.tearDown()
  }

  @Test func aPressDuringParkedWorkListensAndReturnsToProcessing() async throws {
    let pill = try await ParkedPillFixture(replayable: false)
    _ = try await pill.park()
    #expect(pill.status == .finalizing)

    await pill.fixture.runtime.toggle()
    #expect(pill.status == .arming || pill.status == .listening)

    await pill.fixture.runtime.toggle()
    await pill.fixture.runtime.shortcutController.waitForTerminalObservation()
    #expect(pill.status == .finalizing)
    await pill.tearDown()
  }

  @Test func theLastFiledParkedCaptureReturnsThePillToIdle() async throws {
    let pill = try await ParkedPillFixture(replayable: true)
    _ = try await pill.park()
    #expect(pill.status == .finalizing)
    await pill.queue.drain()
    #expect(pill.replayer.replayed.count == 1)
    #expect(pill.store.pending().isEmpty)
    #expect(pill.status == .idle)
    await pill.tearDown()
  }

  @Test func aCaptureThatKeepsFailingStopsHoldingTheProcessingPill() async throws {
    let pill = try await ParkedPillFixture(replayable: true)
    pill.replayer.result = .finished(.failed("engine"))
    let id = try await pill.park()
    for _ in 0..<2 {
      await pill.queue.drain()
      #expect(pill.status == .finalizing)
    }
    await pill.queue.drain()
    #expect(pill.replayer.replayed.filter { $0 == id }.count == 3)
    #expect(pill.status == .idle)
    #expect(pill.store.pending().map(\.id) == [id])
    await pill.tearDown()
  }
}

@Test @MainActor
func DictationSettingsOpensDictationHistoryFromTheRowAboveClearHistory() async throws {
  let previousAccessibility = enableSettingsAccessibility()
  defer { restoreSettingsAccessibility(previousAccessibility) }
  for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
    let fixture = try await RuntimeFixture(finalText: nil, capsuleEnabled: false)
    defer { fixture.releaseRuntime() }
    fixture.appState.updatePreferences {
      $0.theme = appearance == .darkAqua ? .dark : .light
      $0.chromeAppearance = .solid
    }
    let snapshot = FleckThemeSnapshot.resolve(
      colorTheme: .monochrome,
      mode: appearance == .darkAqua ? .dark : .light,
      systemAppearance: appearance == .darkAqua ? .dark : .light,
      reduceTransparency: false,
      increasedContrast: false
    )
    let host = NSHostingView(
      rootView: SettingsView(runtime: fixture.runtime)
        .environmentObject(fixture.appState)
        .fleckTheme(fixture.appState, snapshot: snapshot)
    )
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 840, height: 600),
      styleMask: [.titled, .resizable, .closable],
      backing: .buffered,
      defer: false
    )
    window.title = "Settings"
    window.appearance = NSAppearance(named: appearance)
    window.contentView = host
    window.makeKeyAndOrderFront(nil)
    defer {
      window.contentView = nil
      window.orderOut(nil)
    }
    await settleSettingsHost(host)
    let sidebar = try #require(settingsSidebarTableView(of: host) as? NSOutlineView)
    let row = try #require(settingsSidebarRow(.dictation, in: sidebar))
    sidebar.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    NotificationCenter.default.post(name: NSTableView.selectionDidChangeNotification, object: sidebar)
    await settleSettingsHost(host)

    let captureFrames = try ["Modifier key", "Shortcut behavior", "Microphone"].map { label in
      let picker = try #require(settingsAccessibilityElements(
        in: host, identifier: label, attribute: "accessibilityLabel"
      ).first { settingsAccessibilityRole($0) == "AXButton" })
      return try #require(settingsAccessibilityFrame(picker))
    }
    for frame in captureFrames {
      #expect(abs(frame.width - captureFrames[0].width) < 0.5)
      #expect(abs(frame.maxX - captureFrames[0].maxX) < 0.5)
    }
    let captureDirectory = ProcessInfo.processInfo.environment["FLECK_SETTINGS_WINDOW_CAPTURE_DIR"]
    if let directory = captureDirectory {
      try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
      try settingsCapture(host, named: "dictation-controls-\(name).png", in: directory)
    }

    let clearProbe = try #require(
      settingsSearchProbe(SettingsSearchTarget.dictationClearHistory.accessibilityIdentifier, in: host)
    )
    _ = clearProbe.scrollToVisible(clearProbe.bounds.insetBy(dx: 0, dy: -90))
    await settleSettingsHost(host)
    func findOpen() -> NSObject? {
      settingsAccessibilityElements(in: host, identifier: "fleck-settings-open-dictation-history").first
    }
    let deadline = ContinuousClock.now + .seconds(3)
    while findOpen() == nil, ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(50))
      await settleSettingsHost(host)
    }
    let open = try #require(findOpen())
    #expect(settingsAccessibilityAttribute(open, "accessibilityLabel") as? String == "Open Dictation History")
    let openFrame = try #require(settingsAccessibilityFrame(open))
    let clearLabels = ["Clear History…", SettingsSearchTarget.dictationClearHistory.focusLabel]
    let clear = try #require(clearLabels.flatMap {
      settingsAccessibilityElements(in: host, identifier: $0, attribute: "accessibilityLabel")
    }.first { settingsAccessibilityRole($0) == "AXButton" })
    let clearButtonFrame = try #require(settingsAccessibilityFrame(clear))
    #expect(abs(openFrame.width - clearButtonFrame.width) < 0.5)
    #expect(abs(openFrame.maxX - clearButtonFrame.maxX) < 0.5)
    let clearFrame = window.convertToScreen(clearProbe.convert(clearProbe.bounds, to: nil))
    #expect(openFrame.minY > clearFrame.midY)
    #expect(openFrame.minY - clearFrame.maxY < 80)

    let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: bitmap)
    let background = try #require(
      bitmap.colorAt(x: bitmap.pixelsWide * 98 / 100, y: bitmap.pixelsHigh / 2)?
        .usingColorSpace(.sRGB)
    )
    #expect((background.redComponent > 0.5) == (appearance == .aqua))
    if let directory = captureDirectory {
      try #require(bitmap.representation(using: .png, properties: [:])).write(
        to: URL(fileURLWithPath: directory).appendingPathComponent("dictation-open-history-\(name).png")
      )
    }

    let existingWindows = Set(NSApp.windows.map(ObjectIdentifier.init))
    #expect(performSettingsAccessibilityPress(open))
    await settleSettingsHost(host)
    let history = try #require(NSApp.windows.first {
      $0.isVisible && $0.title == "Dictation History" && !existingWindows.contains(ObjectIdentifier($0))
    })
    defer { history.close() }
    let historyContent = try #require(history.contentView)
    #expect(history.titleVisibility == .hidden)
    #expect(history.contentMinSize == NSSize(width: 680, height: 490))
    #expect(historyContent.bounds.size == NSSize(width: 680, height: 640))
    #expect(await waitForSettingsAppKitState {
      settingsAccessibilityElements(in: historyContent, identifier: "fleck-history-title").count == 1
    })
    if let directory = ProcessInfo.processInfo.environment["FLECK_DICTATION_HISTORY_CAPTURE_DIR"] {
      let reference = Calendar.current.startOfDay(for: Date())
      let samples: [(String, String, Int)] = [
        ("Ask Priya whether refunds share the same queue.", "Webhook retries", 16),
        ("The onboarding call went well. They liked the import step, but two people got stuck choosing a folder. Send the new flow to Marcus before Thursday and ask him to try it on an empty account.", "Onboarding", 14),
        ("Buy oat milk and coffee filters.", "Errands", 11),
        ("Call the dentist about moving Tuesday’s appointment.", "Errands", -6),
        ("Chapter four is really about attention, not memory. The example with the train station says it better than the summary does.", "Reading notes", -9),
      ]
      for (words, note, hour) in samples {
        let time = reference.addingTimeInterval(Double(hour) * 3600)
        try #require(await fixture.history.save(DictationHistoryRecord(
          id: UUID(), mode: .smartCapture, engine: .standard,
          startedAt: time, completedAt: time, rawTranscript: words,
          cleanupOutcome: .usedRaw, destination: .init(noteID: UUID(), title: note),
          insertionOutcome: .saved
        )))
      }
      await settleSettingsHost(historyContent)
      let historyBitmap = try #require(historyContent.bitmapImageRepForCachingDisplay(in: historyContent.bounds))
      historyContent.cacheDisplay(in: historyContent.bounds, to: historyBitmap)
      try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
      try #require(historyBitmap.representation(using: .png, properties: [:])).write(
        to: URL(fileURLWithPath: directory).appendingPathComponent("history-\(name).png")
      )
    }
  }
}

@Test @MainActor
func DictationHistoryDisablesOpenWhenTheOnlyNoteIsReplacedBeforeTrashPersists() async throws {
  let previousAccessibility = enableSettingsAccessibility()
  defer { restoreSettingsAccessibility(previousAccessibility) }
  let note = Note(title: "School", body: "Synthetic contents")
  let fixture = try await RuntimeFixture(finalText: nil, capsuleEnabled: false, routingNotes: [note])
  defer { fixture.releaseRuntime() }
  fixture.appState.updatePreferences { $0.chromeAppearance = .solid }

  let existingWindows = Set(NSApp.windows.map(ObjectIdentifier.init))
  fixture.runtime.openDictationHistory()
  let history = try #require(NSApp.windows.first {
    $0.isVisible && $0.title == "Dictation History" && !existingWindows.contains(ObjectIdentifier($0))
  })
  defer { history.close() }
  let content = try #require(history.contentView)
  await settleSettingsHost(content)
  let record = DictationHistoryRecord(
    id: UUID(), mode: .smartCapture, engine: .standard,
    startedAt: Date(), completedAt: Date(), rawTranscript: "Synthetic dictation",
    cleanupOutcome: .usedRaw, destination: .init(noteID: note.id, title: note.title),
    insertionOutcome: .saved
  )
  try #require(await fixture.history.save(record))

  func openDestination() -> NSObject? {
    settingsAccessibilityElements(in: content, identifier: note.title, attribute: "accessibilityLabel")
      .first { settingsAccessibilityAttribute($0, "accessibilityRole") as? String == NSAccessibility.Role.button.rawValue }
  }
  try #require(await waitForSettingsAppKitState { settingsAccessibilityEnabled(openDestination()) == true })

  fixture.appState.workspace.deleteNote(id: note.id)
  #expect(fixture.appState.workspace.notes.count == 1)
  #expect(fixture.appState.workspace.notes.first?.id != note.id)
  #expect(fixture.appState.trashedNotes.isEmpty)
  #expect(await waitForSettingsAppKitState {
    guard openDestination() == nil else { return false }
    return ["accessibilityLabel", "accessibilityValue"].contains { attribute in
      settingsAccessibilityElements(in: content, identifier: note.title, attribute: attribute)
        .contains { settingsAccessibilityAttribute($0, "accessibilityRole") as? String == NSAccessibility.Role.staticText.rawValue }
    }
  })
}

@Test @MainActor
func DictationHistoryOpensEachLiveDestinationThroughNotes() async throws {
  let previousAccessibility = enableSettingsAccessibility()
  defer { restoreSettingsAccessibility(previousAccessibility) }
  let first = Note(title: "Synthetic first destination")
  let second = Note(title: "Synthetic second destination")
  let fixture = try await RuntimeFixture(finalText: nil, routingNotes: [first, second])
  defer { fixture.releaseRuntime() }

  var shownNoteIDs: [UUID] = []
  fixture.runtime.installOpenNotesBridge { [state = fixture.appState] in
    if let id = state.workspace.selectedNoteID {
      shownNoteIDs.append(id)
    }
  }
  let initialRevealCount = fixture.appState.historyNoteRevealCount
  let existingWindows = Set(NSApp.windows.map(ObjectIdentifier.init))
  fixture.runtime.openDictationHistory()
  let window = try #require(NSApp.windows.first {
    $0.isVisible && $0.title == "Dictation History" && !existingWindows.contains(ObjectIdentifier($0))
  })
  defer { window.close() }
  let content = try #require(window.contentView)
  try #require(await waitForSettingsAppKitState { fixture.history.generation > 0 })
  let now = Date()
  var record = DictationHistoryRecord(
    id: UUID(), mode: .smartCapture, engine: .standard,
    startedAt: now, completedAt: now, rawTranscript: "Synthetic words",
    cleanupOutcome: .usedRaw, destination: .init(noteID: first.id, title: first.title),
    insertionOutcome: .saved
  )
  record.filedDestinations = [first, second].map { .init(noteID: $0.id, title: $0.title) }
  try #require(await fixture.history.save(record))

  for note in [second, first] {
    func destination() -> NSObject? {
      settingsAccessibilityElements(in: content, identifier: note.title, attribute: "accessibilityLabel")
        .first { settingsAccessibilityAttribute($0, "accessibilityRole") as? String == NSAccessibility.Role.button.rawValue }
    }
    try #require(await waitForSettingsAppKitState { settingsAccessibilityEnabled(destination()) == true })
    let link = try #require(destination())
    #expect(performSettingsAccessibilityPress(link))
    #expect(await waitForSettingsAppKitState { shownNoteIDs.last == note.id })
  }
  #expect(shownNoteIDs == [second.id, first.id])
  #expect(fixture.appState.historyNoteRevealCount == initialRevealCount + 2)
}
