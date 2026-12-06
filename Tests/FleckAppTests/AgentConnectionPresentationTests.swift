import AppKit
import FleckCore
import Foundation
import SwiftUI
import Testing

@testable import FleckApp

@Suite(.serialized)
struct AgentConnectionPresentationTests {
  @Test(arguments: [false, true]) @MainActor
  func setupPromptsAreAvailableBeforeConnectorInstallation(increasedContrast: Bool) async throws {
    let root = settingsFixtureTemporaryDirectory().appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let state = AppState(
      store: LocalStore(rootURL: root),
      provisionAgentProfile: { _, _ in Issue.record("A layout fixture must not provision a connector") },
      disconnectAgentProfile: { _ in Issue.record("A layout fixture must not disconnect a connector") }
    )
    await state.waitUntilInitialLoad()
    let previousAppearance = NSApp.appearance
    defer { NSApp.appearance = previousAppearance }
    let theme = FleckThemeSnapshot.resolve(
      colorTheme: .monochrome,
      mode: increasedContrast ? .dark : .light,
      systemAppearance: increasedContrast ? .dark : .light,
      reduceTransparency: increasedContrast,
      increasedContrast: increasedContrast
    )
    let width: CGFloat = increasedContrast ? 440 : 640
    let host = NSHostingView(
      rootView: ScrollView {
        AgentSettingsView()
          .environmentObject(state)
          .padding(20)
      }
      .environment(\.fleckThemeSnapshot, theme)
      .environment(\.colorScheme, theme.colorScheme)
      .frame(width: width, height: 800)
      .background(theme.color(.window))
    )
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: width, height: 800),
      styleMask: [.titled, .closable], backing: .buffered, defer: false
    )
    window.title = "Synthetic Fleck agent setup"
    window.appearance = NSAppearance(named: increasedContrast ? .accessibilityHighContrastDarkAqua : .aqua)
    window.contentView = host
    window.orderFrontRegardless()
    let attribute = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let previous = NSApp.accessibilityAttributeValue(attribute)
    NSApp.accessibilitySetValue(true, forAttribute: attribute)
    defer {
      NSApp.accessibilitySetValue(previous, forAttribute: attribute)
      window.orderOut(nil)
      window.contentView = nil
    }
    func waitForButtons(_ labels: [String]) async throws -> [String: AgentSetupButton] {
      let clock = ContinuousClock()
      let deadline = clock.now.advanced(by: .seconds(2))
      var buttons: [String: AgentSetupButton] = [:]
      repeat {
        host.layoutSubtreeIfNeeded()
        buttons = try agentSetupButtons(in: host)
        if labels.allSatisfy({ buttons[$0]?.enabled == true }) { break }
        try await Task.sleep(for: .milliseconds(25))
      } while clock.now < deadline
      for label in labels {
        #expect(buttons[label]?.enabled == true,
          "Expected enabled setup action: \(label); observed \(buttons.mapValues { $0.enabled })")
      }
      return buttons
    }
    let showOthers = "Set up Other agents"
    let collapsed = try await waitForButtons([
      "Set up Cursor", "Set up Visual Studio Code", "Set up Claude Code", "Set up Codex", showOthers,
    ])
    #expect(collapsed["Copy setup prompt"] == nil)
    #expect(collapsed["Open in Cursor"] == nil)
    #expect(collapsed["Open in VS Code"] == nil)
    let showButton = try #require(collapsed[showOthers])
    try #require(performSettingsAccessibilityPress(showButton.element))
    let expanded = try await waitForButtons(["Hide Other agents", "Copy setup prompt"])
    #expect(expanded["Copy Kimi setup prompt"] == nil)
    #expect(expanded["Create Other agents profile"] != nil)
    #expect(state.agentProfiles.isEmpty)
    #expect(state.agentCapabilityState.profiles.isEmpty)
    #expect(state.agentConnectionPromptStatus == .idle)

    if let path = ProcessInfo.processInfo.environment["FLECK_MCP_SETUP_CAPTURE_DIR"] {
      let directory = URL(fileURLWithPath: path, isDirectory: true)
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
      host.cacheDisplay(in: host.bounds, to: image)
      let data = try #require(image.representation(using: .png, properties: [:]))
      try data.write(to: directory.appendingPathComponent(
        increasedContrast ? "agent-setup-narrow-dark-contrast.png" : "agent-setup-wide-light.png"
      ), options: .atomic)
    }
  }
}

private typealias AgentSetupButton = (element: NSObject, enabled: Bool)

@MainActor
private func agentSetupButtons(in root: NSObject) throws -> [String: AgentSetupButton] {
  var pending = [root]
  var visited: Set<ObjectIdentifier> = []
  var buttons: [String: AgentSetupButton] = [:]
  while let object = pending.popLast() {
    guard visited.insert(ObjectIdentifier(object)).inserted else { continue }
    try #require(visited.count < 1024)
    func value(_ name: String) -> Any? {
      let selector = NSSelectorFromString(name)
      guard object.responds(to: selector) else { return nil }
      return object.perform(selector)?.takeUnretainedValue()
    }
    if value("accessibilityRole") as? String == "AXButton",
      let label = value("accessibilityLabel") as? String
    {
      if let accessibility = object as? NSAccessibilityProtocol {
        buttons[label] = (object, accessibility.isAccessibilityEnabled())
      } else if object.responds(to: NSSelectorFromString("isAccessibilityEnabled")),
        let enabled = object.value(forKey: "accessibilityEnabled") as? NSNumber
      {
        buttons[label] = (object, enabled.boolValue)
      }
    }
    if let children = value("accessibilityChildren") as? [Any] {
      pending.append(contentsOf: NSAccessibility.unignoredChildren(from: children).compactMap {
        $0 as? NSObject
      })
    }
  }
  return buttons
}
