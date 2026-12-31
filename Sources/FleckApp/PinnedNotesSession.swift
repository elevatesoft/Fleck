import AppKit
import SwiftUI

struct PinnedNotesSnapshot: Codable, Equatable {
  let frame: NSRect
  let displayID: String?
  let noteID: UUID?

  func fittedFrame(in visibleFrame: NSRect, center: Bool) -> NSRect {
    let width = min(frame.width, visibleFrame.width)
    let height = min(frame.height, visibleFrame.height)
    return NSRect(
      x: center ? visibleFrame.midX - width / 2
        : min(max(frame.minX, visibleFrame.minX), visibleFrame.maxX - width),
      y: center ? visibleFrame.midY - height / 2
        : min(max(frame.minY, visibleFrame.minY), visibleFrame.maxY - height),
      width: width, height: height
    )
  }

  var isValid: Bool {
    [frame.origin.x, frame.origin.y, frame.width, frame.height].allSatisfy(\.isFinite)
      && frame.width > 0 && frame.height > 0
  }
}

struct PinnedNotesSnapshotStore {
  let url: URL

  func save(_ snapshot: PinnedNotesSnapshot) throws {
    try JSONEncoder().encode(snapshot).write(to: url, options: .atomic)
  }

  func take() -> PinnedNotesSnapshot? {
    guard let data = try? Data(contentsOf: url),
      (try? FileManager.default.removeItem(at: url)) != nil,
      let snapshot = try? JSONDecoder().decode(PinnedNotesSnapshot.self, from: data),
      snapshot.isValid
    else { return nil }
    return snapshot
  }

  func clear() {
    try? FileManager.default.removeItem(at: url)
  }
}

@MainActor
final class PinnedNotesSession: NSObject {
  private let store: PinnedNotesSnapshotStore
  private weak var window: NSWindow?
  private var restoredWindow: NSWindow?
  private var selectedNoteID: (() -> UUID?)?
  private var lastSaved: PinnedNotesSnapshot?
  private var normalFrame: NSRect?
  private var normalDisplayID: String?
  private var enteringFullScreen = false
  private var interactionMonitor: Any?
  private var pendingSave: Task<Void, Never>?
  private var attempted = false
  private var armed = false
  private var terminating = false

  init(applicationSupportURL: URL) {
    store = PinnedNotesSnapshotStore(url: applicationSupportURL.appendingPathComponent("pinned-notes.json"))
  }

  isolated deinit {
    NotificationCenter.default.removeObserver(self)
    if let interactionMonitor { NSEvent.removeMonitor(interactionMonitor) }
  }

  func restore<Content: View>(
    gateState: OnboardingGateState,
    selectNote: (UUID) -> Void,
    selectedNoteID: @escaping () -> UUID?,
    content: () -> Content
  ) {
    guard !attempted, gateState != .loading else { return }
    attempted = true
    guard gateState == .complete, window == nil,
      let mainScreen = NSScreen.screens.first, let snapshot = store.take()
    else { return }
    let matchingScreen = snapshot.displayID.flatMap { id in
      NSScreen.screens.first { Self.displayID(for: $0) == id }
    }
    let frame = snapshot.fittedFrame(
      in: (matchingScreen ?? mainScreen).visibleFrame, center: matchingScreen == nil)
    if let noteID = snapshot.noteID { selectNote(noteID) }

    let window = NSWindow(
      contentRect: frame,
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
      backing: .buffered, defer: false
    )
    window.isReleasedWhenClosed = false
    window.isRestorable = false
    window.identifier = NSUserInterfaceItemIdentifier(OnboardingWindowPresenter.windowIdentifier)
    window.title = OnboardingWindowPresenter.completedTitle
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    window.level = .floating
    window.hidesOnDeactivate = false
    let host = NSHostingController(rootView: content())
    host.sizingOptions = []
    window.contentViewController = host
    window.setFrame(frame, display: false)
    restoredWindow = window
    track(window, selectedNoteID: selectedNoteID)
    interactionMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) {
      [weak self, weak window] event in
      MainActor.assumeIsolated {
        if let self, let window, event.window === window { self.armRestoredWindow() }
      }
      return event
    }
    window.orderFrontRegardless()
  }

  func track(_ window: NSWindow, selectedNoteID: @escaping () -> UUID?) {
    guard self.window !== window else { return }
    if let restoredWindow, restoredWindow !== window { restoredWindow.close() }
    let notifications = NotificationCenter.default
    notifications.removeObserver(self)
    self.window = window
    self.selectedNoteID = selectedNoteID
    armed = window !== restoredWindow
    recordGeometry(window)
    for (name, action) in [
      (NSWindow.didMoveNotification, #selector(saveGeometry)),
      (NSWindow.didEndLiveResizeNotification, #selector(saveGeometry)),
      (NSWindow.willEnterFullScreenNotification, #selector(willEnterFullScreen)),
      (NSWindow.didExitFullScreenNotification, #selector(didExitFullScreen)),
      (NSWindow.willCloseNotification, #selector(close)),
    ] {
      notifications.addObserver(self, selector: action, name: name, object: window)
    }
    notifications.addObserver(
      self, selector: #selector(terminate), name: NSApplication.willTerminateNotification, object: nil)
    save()
  }

  func selectionChanged() {
    scheduleSave()
  }

  func revealRestoredWindow() -> Bool {
    guard let restoredWindow else { return false }
    armRestoredWindow()
    NSApp.activate(ignoringOtherApps: true)
    restoredWindow.makeKeyAndOrderFront(nil)
    return true
  }

  func closeRestoredWindow() -> Bool {
    guard let restoredWindow else { return false }
    restoredWindow.performClose(nil)
    return true
  }

  @objc private func saveGeometry(_ notification: Notification) {
    guard let window, !enteringFullScreen, !window.styleMask.contains(.fullScreen),
      !window.inLiveResize || notification.name == NSWindow.didEndLiveResizeNotification
    else { return }
    recordGeometry(window)
    scheduleSave()
  }

  @objc private func willEnterFullScreen(_: Notification) {
    enteringFullScreen = true
  }

  @objc private func didExitFullScreen(_ notification: Notification) {
    enteringFullScreen = false
    saveGeometry(notification)
  }

  private func recordGeometry(_ window: NSWindow) {
    normalFrame = window.frame
    let screen = window.screen ?? NSScreen.screens.first { $0.visibleFrame.contains(window.frame) }
    normalDisplayID = screen.flatMap(Self.displayID)
  }

  private func armRestoredWindow() {
    removeInteractionMonitor()
    armed = true
    save()
  }

  private func removeInteractionMonitor() {
    if let interactionMonitor {
      NSEvent.removeMonitor(interactionMonitor)
      self.interactionMonitor = nil
    }
  }

  @objc private func close(_: Notification) {
    NotificationCenter.default.removeObserver(self)
    removeInteractionMonitor()
    pendingSave?.cancel()
    pendingSave = nil
    window = nil
    restoredWindow = nil
    selectedNoteID = nil
    lastSaved = nil
    normalFrame = nil
    enteringFullScreen = false
    if !terminating { store.clear() }
  }

  @objc private func terminate(_: Notification) {
    terminating = true
    if let window, !enteringFullScreen, !window.styleMask.contains(.fullScreen) {
      recordGeometry(window)
    }
    armed = true
    save()
  }

  private func scheduleSave() {
    guard armed, pendingSave == nil else { return }
    pendingSave = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(180))
      guard !Task.isCancelled, let self else { return }
      pendingSave = nil
      save()
    }
  }

  private func save() {
    guard armed, let normalFrame else { return }
    let snapshot = PinnedNotesSnapshot(
      frame: normalFrame, displayID: normalDisplayID, noteID: selectedNoteID?())
    guard snapshot != lastSaved, (try? store.save(snapshot)) != nil else { return }
    lastSaved = snapshot
  }

  private static func displayID(for screen: NSScreen) -> String? {
    guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
      let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue()
    else { return nil }
    return CFUUIDCreateString(nil, uuid) as String?
  }
}

extension EnvironmentValues {
  @Entry var pinnedNotesSession: PinnedNotesSession? = nil
  @Entry var pinnedNotesSceneActions: PinnedNotesSceneActions? = nil
}

struct PinnedNotesSceneActions {
  let openSettings: OpenSettingsAction
  let openWindow: OpenWindowAction
}

struct PinnedNotesLaunch: ViewModifier {
  @Environment(\.openSettings) private var openSettings
  @Environment(\.openWindow) private var openWindow
  let gateState: OnboardingGateState
  let restore: (PinnedNotesSceneActions) async -> Void

  func body(content: Content) -> some View {
    content.task(id: gateState) {
      await restore(PinnedNotesSceneActions(openSettings: openSettings, openWindow: openWindow))
    }
  }
}
