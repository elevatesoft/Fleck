import AppKit
import SwiftUI
import Testing

@testable import FleckApp

@Test func OnboardingWindowContentFollowsTheGate() {
  #expect(FleckRootPresentation.menuBar(for: .loading) == .loading)
  #expect(FleckRootPresentation.menuBar(for: .required) == .resumeOnboarding)
  #expect(FleckRootPresentation.menuBar(for: .complete) == .notes)
  #expect(FleckRootPresentation.pinned(for: .required) == .onboarding)
  #expect(FleckRootPresentation.pinned(for: .complete) == .notes)
}

@Test func OnboardingWindowReusesThePinnedIdentifier() {
  #expect(OnboardingWindowPresenter.windowIdentifier == "pinned-notes")
  #expect(OnboardingWindowPresenter.onboardingTitle == "Welcome to Fleck")
  #expect(OnboardingWindowPresenter.completedTitle == "Fleck")
}

@Test func OnboardingWindowDeclaresDefaultAndMinimumResponsiveSizes() {
  #expect(OnboardingWindowPresenter.defaultSize == NSSize(width: 1_280, height: 800))
  #expect(OnboardingWindowPresenter.minimumSize == NSSize(width: 960, height: 600))
}

@Test @MainActor func onboardingWindowFitsTheScreenAndRestoresItsChrome() throws {
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 640, height: 430),
    styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
  )
  let screen = try #require(window.screen ?? NSScreen.main)
  let screenFrame = screen.visibleFrame
  let width = min(1_100, screenFrame.width)
  let height = min(700, screenFrame.height)
  let visibleFrame = NSRect(
    x: screenFrame.midX - width / 2, y: screenFrame.midY - height / 2,
    width: width, height: height
  )
  let coordinator = OnboardingWindowPresenter.Coordinator(visibleFrameProvider: { _ in visibleFrame })
  coordinator.apply(
    gateState: .required, completedSize: NSSize(width: 640, height: 430),
    onCompletedResize: { _ in }, to: window
  )
  defer { window.orderOut(nil) }
  #expect(visibleFrame.contains(window.frame))
  #expect(screenFrame.contains(window.frame))
  #expect(window.styleMask.contains(.fullSizeContentView))
  #expect(window.standardWindowButton(.miniaturizeButton)?.isEnabled == false)
  #expect(window.standardWindowButton(.zoomButton)?.isEnabled == false)

  coordinator.apply(
    gateState: .complete, completedSize: NSSize(width: 640, height: 430),
    onCompletedResize: { _ in }, to: window
  )
  #expect(window.toolbar == nil)
  #expect(window.standardWindowButton(.miniaturizeButton)?.isEnabled == true)
  #expect(window.standardWindowButton(.zoomButton)?.isEnabled == true)
}

@Test @MainActor func pinnedTitlebarIsRestoredForTheSameStateAndWindowLifecycle() async {
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 640, height: 430),
    styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
  )
  var visibleFrameRequests = 0
  var persisted: [NSSize] = []
  let coordinator = OnboardingWindowPresenter.Coordinator(visibleFrameProvider: { _ in
    visibleFrameRequests += 1
    return NSRect(x: 0, y: 0, width: 900, height: 700)
  })
  func apply() {
    coordinator.apply(
      gateState: .complete, completedSize: NSSize(width: 640, height: 430),
      onCompletedResize: { persisted.append($0) }, to: window
    )
  }
  func resetTitlebar() {
    window.styleMask.remove(.fullSizeContentView)
    window.titleVisibility = .visible
    window.titlebarAppearsTransparent = false
    window.titlebarSeparatorStyle = .line
  }
  func expectPinnedTitlebar() {
    #expect(window.styleMask.contains(.fullSizeContentView))
    #expect(window.titleVisibility == .hidden)
    #expect(window.titlebarAppearsTransparent)
    #expect(window.titlebarSeparatorStyle == .none)
  }
  func drainMainQueue() async {
    await withCheckedContinuation { continuation in
      DispatchQueue.main.async { continuation.resume() }
    }
  }
  apply()
  expectPinnedTitlebar()
  let frame = window.frame

  resetTitlebar()
  window.title = "Unchanged by repair"
  window.standardWindowButton(.zoomButton)?.isEnabled = false
  let requests = visibleFrameRequests
  apply()
  expectPinnedTitlebar()

  for name in [
    NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
    NSWindow.didDeminiaturizeNotification, NSWindow.didChangeOcclusionStateNotification,
    NSWindow.didChangeBackingPropertiesNotification,
    NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification,
  ] {
    resetTitlebar()
    NotificationCenter.default.post(name: name, object: window)
    await drainMainQueue()
    expectPinnedTitlebar()
  }

  for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
    resetTitlebar()
    NSWorkspace.shared.notificationCenter.post(name: name, object: NSWorkspace.shared)
    await drainMainQueue()
    expectPinnedTitlebar()
  }

  #expect(window.frame == frame)
  #expect(window.title == "Unchanged by repair")
  #expect(window.standardWindowButton(.zoomButton)?.isEnabled == false)
  #expect(visibleFrameRequests == requests)
  #expect(persisted.isEmpty)
}

@Test @MainActor func completedLiveResizeClampsAndPersistsTheContentMinimum() {
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 640, height: 430),
    styleMask: [.titled, .resizable],
    backing: .buffered,
    defer: false
  )
  let coordinator = OnboardingWindowPresenter.Coordinator()
  var persistedSizes: [NSSize] = []
  coordinator.apply(
    gateState: .complete,
    completedSize: NSSize(width: 640, height: 430),
    onCompletedResize: { persistedSizes.append($0) },
    to: window
  )

  window.contentView?.setFrameSize(NSSize(width: 300, height: 227))
  NotificationCenter.default.post(
    name: NSWindow.didEndLiveResizeNotification,
    object: window
  )

  #expect(window.contentView?.bounds.size == OnboardingWindowPresenter.completedMinimumSize)
  #expect(persistedSizes == [OnboardingWindowPresenter.completedMinimumSize])
}

@Test @MainActor func completedWindowMaximumUsesChromeAwareContentBounds() {
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 640, height: 430),
    styleMask: [.titled, .closable, .miniaturizable, .resizable],
    backing: .buffered,
    defer: false
  )
  let visibleFrame = NSRect(x: 0, y: 0, width: 800, height: 600)
  let coordinator = OnboardingWindowPresenter.Coordinator(
    visibleFrameProvider: { _ in visibleFrame }
  )

  coordinator.apply(
    gateState: .complete,
    completedSize: NSSize(width: 1_200, height: 900),
    onCompletedResize: { _ in },
    to: window
  )

  let expected = window.contentRect(forFrameRect: visibleFrame).size
  #expect(window.contentMaxSize == expected)
  #expect(window.contentView?.bounds.size == expected)
  #expect(visibleFrame.contains(window.frame))
}

@Test @MainActor func screenChangeClampsCompletedWindowAndPersistsOnlyOnce() {
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 900, height: 640),
    styleMask: [.titled, .resizable],
    backing: .buffered,
    defer: false
  )
  var visibleFrame = NSRect(x: 0, y: 0, width: 1_200, height: 900)
  var persisted: [NSSize] = []
  let coordinator = OnboardingWindowPresenter.Coordinator(
    visibleFrameProvider: { _ in visibleFrame }
  )
  coordinator.apply(
    gateState: .complete,
    completedSize: NSSize(width: 900, height: 640),
    onCompletedResize: { persisted.append($0) },
    to: window
  )

  visibleFrame = NSRect(x: 0, y: 0, width: 700, height: 500)
  NotificationCenter.default.post(name: NSWindow.didChangeScreenNotification, object: window)
  NotificationCenter.default.post(name: NSWindow.didChangeScreenNotification, object: window)

  let expected = window.contentRect(forFrameRect: visibleFrame).size
  #expect(window.contentMaxSize == expected)
  #expect(window.contentView?.bounds.size == expected)
  #expect(visibleFrame.contains(window.frame))
  #expect(persisted == [expected])
}

@Test @MainActor func completedResizeObserverReplacesTheObservedWindowAndFiltersOtherStates() {
  let first = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 640, height: 430),
    styleMask: [.titled, .resizable], backing: .buffered, defer: false
  )
  let second = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 640, height: 430),
    styleMask: [.titled, .resizable], backing: .buffered, defer: false
  )
  var persisted: [NSSize] = []
  let coordinator = OnboardingWindowPresenter.Coordinator(
    visibleFrameProvider: { _ in NSRect(x: 0, y: 0, width: 900, height: 700) }
  )
  coordinator.apply(
    gateState: .complete,
    completedSize: NSSize(width: 640, height: 430),
    onCompletedResize: { persisted.append($0) },
    to: first
  )
  coordinator.apply(
    gateState: .required,
    completedSize: NSSize(width: 640, height: 430),
    onCompletedResize: { persisted.append($0) },
    to: second
  )

  NotificationCenter.default.post(name: NSWindow.didEndLiveResizeNotification, object: first)
  NotificationCenter.default.post(name: NSWindow.didEndLiveResizeNotification, object: second)

  #expect(persisted.isEmpty)
}

@Test @MainActor func completedWindowIsReportedWheneverItIsShown() {
  _ = NSApplication.shared
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 640, height: 430),
    styleMask: [.titled, .closable], backing: .buffered, defer: false)
  window.isReleasedWhenClosed = false
  window.alphaValue = 0
  defer { window.close() }
  var shown = 0
  let coordinator = OnboardingWindowPresenter.Coordinator(
    visibleFrameProvider: { _ in NSRect(x: 0, y: 0, width: 900, height: 700) })
  coordinator.apply(
    gateState: .complete, completedSize: NSSize(width: 640, height: 430),
    onCompletedResize: { _ in }, to: window, onCompletedWindow: { _ in shown += 1 })
  #expect(shown == 0)

  window.orderFrontRegardless()
  #expect(shown == 1)
  window.close()
  #expect(shown == 1)
  window.orderFrontRegardless()
  #expect(shown == 2)
}

@Test @MainActor func presenterViewReportsAttachmentToAWindow() {
  _ = NSApplication.shared
  let view = WindowAttachmentView(frame: .zero)
  var attached = 0
  view.onAttach = { attached += 1 }
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 640, height: 430),
    styleMask: [.titled], backing: .buffered, defer: false)
  window.isReleasedWhenClosed = false
  window.contentView?.addSubview(view)
  #expect(attached == 1)
  view.removeFromSuperview()
  #expect(attached == 1)
}

@Test @MainActor func pinnedWindowFloatsWhenItsViewAttachesLate() async throws {
  _ = NSApplication.shared
  let host = NSHostingView(rootView: FloatingWindowConfigurator(isFloating: true))
  host.frame = NSRect(x: 0, y: 0, width: 100, height: 100)
  host.layoutSubtreeIfNeeded()
  await drainMainQueue()
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 640, height: 430),
    styleMask: [.titled], backing: .buffered, defer: false)
  window.isReleasedWhenClosed = false
  window.contentView?.addSubview(host)
  await drainMainQueue()
  #expect(window.level == .floating)
  #expect(!window.isKeyWindow)

  host.rootView = FloatingWindowConfigurator(isFloating: false)
  host.layoutSubtreeIfNeeded()
  await drainMainQueue()
  #expect(window.level == .normal)
}

@MainActor private func drainMainQueue() async {
  await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
}

@Test func OnboardingWindowSourceHasOneExistingScene() throws {
  let source = try String(
    contentsOf: appSourceURL(),
    encoding: .utf8
  )
  #expect(
    source.components(separatedBy: #"Window("Fleck", id: "pinned-notes")"#).count - 1
      == 1
  )
  #expect(!source.contains(#"Window("Onboarding""#))
}

private func appSourceURL() -> URL {
  URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .appendingPathComponent("Sources/FleckApp/FleckApp.swift")
}
