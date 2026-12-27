import AppKit
import Foundation
import Testing

@testable import FleckApp

@Test func OnboardingSourceAuditUsesRealFleckSurfaces() throws {
  let source = try String(
    contentsOf: onboardingSourceURL(),
    encoding: .utf8
  )
  let allSources = onboardingSources()
  let notesPanelSource = try String(
    contentsOf: onboardingSourceURL()
      .deletingLastPathComponent()
      .appendingPathComponent("NotesPanel.swift"),
    encoding: .utf8
  )
  for required in [
    "NotesPanel(",
    "ModelLibraryCatalog.entry(",
    "ModelInstallReviewSheet(",
    "AgentSettingsView(showsConnectedProfiles: false)",
    "OnboardingKeyboard(",
    "FleckPillCanvas(",
    "DictationModifierKey",
    "displayName",
  ] {
    #expect(allSources.contains(required), Comment(rawValue: required))
  }
  for forbidden in [
    "$2.99",
    "$4.99",
    "USD",
    "SKTestSession",
    "--onboarding-complete",
    "hasFullAccess = true",
    "UserDefaults.standard.set(true",
    "NativeRichTextEditor(",
    "DictationCoordinator(",
    "DictationCapsulePanel(",
  ] {
    #expect(!allSources.contains(forbidden), Comment(rawValue: forbidden))
  }
  #expect(allSources.contains("sizing: .container"))
  #expect(notesPanelSource.contains("enum NotesPanelSizing"))
  #expect(notesPanelSource.contains("sizing: NotesPanelSizing = .storedPreferences"))
  #expect(source.contains("OnboardingLayout(size:"))
}

@Test func pinnedWindowUsesNativeCompletedSizingAndResizePersistence() throws {
  let source = try String(contentsOf: presenterSourceURL(), encoding: .utf8)

  #expect(source.contains("NotesPanel(dictationRuntime: dictationRuntime)"))
  #expect(
    source.contains(
      "NotesPanel(dictationRuntime: dictationRuntime, isPinned: true, sizing: .container)"
    )
  )
  for required in [
    "pinnedPanelWidth",
    "pinnedPanelHeight",
    "completedMinimumSize = NSSize(width: 480, height: 320)",
    "defaultSize = NSSize(width: 1_280, height: 800)",
    "minimumSize = NSSize(width: 960, height: 600)",
    "NSWindow.didEndLiveResizeNotification",
    "appliedState == .complete",
    "contentMinSize",
    "contentMaxSize",
    "styleMask.insert(.resizable)",
  ] {
    #expect(source.contains(required), Comment(rawValue: required))
  }
  #expect(!source.contains("DragGesture"))

  let visibleFrame = NSRect(x: 0, y: 0, width: 800, height: 600)
  #expect(
    OnboardingWindowPresenter.clampedCompletedSize(
      NSSize(width: 1, height: 2),
      visibleFrame: visibleFrame
    ) == NSSize(width: 480, height: 320)
  )
  #expect(
    OnboardingWindowPresenter.clampedCompletedSize(
      NSSize(width: 1_200, height: 900),
      visibleFrame: visibleFrame
    ) == NSSize(width: 800, height: 600)
  )
}

private func onboardingSourceURL() -> URL {
  URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .appendingPathComponent("Sources/FleckApp/OnboardingView.swift")
}

private func presenterSourceURL() -> URL {
  onboardingSourceURL()
    .deletingLastPathComponent()
    .appendingPathComponent("OnboardingWindowPresenter.swift")
}

private func onboardingSources() -> String {
  let directory = onboardingSourceURL().deletingLastPathComponent()
  return [
    "OnboardingView.swift",
    "OnboardingStage.swift",
    "OnboardingThemeSwitch.swift",
    "OnboardingCoordinator.swift",
    "OnboardingWindowPresenter.swift",
  ]
  .compactMap {
    try? String(
      contentsOf: directory.appendingPathComponent($0),
      encoding: .utf8
    )
  }
  .joined(separator: "\n")
}
