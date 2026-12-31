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
  private var attempted = false
  private var armed = false
  private var terminating = false

  init(applicationSupportURL: URL) {
    store = PinnedNotesSnapshotStore(url: applicationSupportURL.appendingPathComponent("pinned-notes.json"))
  }

  isolated deinit {
    NotificationCenter.default.removeObserver(self)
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
    window.orderFrontRegardless()
  }

  func track(_ window: NSWindow, selectedNoteID: @escaping () -> UUID?) {
    guard self.window !== window else { return }
    let notifications = NotificationCenter.default
    notifications.removeObserver(self)
    self.window = window
    self.selectedNoteID = selectedNoteID
    armed = window !== restoredWindow
    for (name, action) in [
      (NSWindow.didMoveNotification, #selector(saveGeometry)),
      (NSWindow.didEndLiveResizeNotification, #selector(saveGeometry)),
      (NSWindow.willCloseNotification, #selector(close)),
    ] {
      notifications.addObserver(self, selector: action, name: name, object: window)
    }
    notifications.addObserver(
      self, selector: #selector(terminate), name: NSApplication.willTerminateNotification, object: nil)
    save()
  }

  func selectionChanged() {
    save()
  }

  func revealRestoredWindow() -> Bool {
    guard let restoredWindow else { return false }
    armed = true
    save()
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
    guard window?.inLiveResize == false || notification.name == NSWindow.didEndLiveResizeNotification
    else { return }
    save()
  }

  @objc private func close(_: Notification) {
    NotificationCenter.default.removeObserver(self)
    window = nil
    restoredWindow = nil
    selectedNoteID = nil
    lastSaved = nil
    if !terminating { store.clear() }
  }

  @objc private func terminate(_: Notification) {
    terminating = true
    armed = true
    save()
  }

  private func save() {
    guard armed, let window, !window.styleMask.contains(.fullScreen) else { return }
    let snapshot = PinnedNotesSnapshot(
      frame: window.frame, displayID: window.screen.flatMap(Self.displayID), noteID: selectedNoteID?())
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
  @Entry var pinnedNotesOpenSettings: OpenSettingsAction? = nil
}

struct PinnedNotesLaunch: ViewModifier {
  @Environment(\.openSettings) private var openSettings
  let gateState: OnboardingGateState
  let restore: (OpenSettingsAction) -> Void

  func body(content: Content) -> some View {
    content.task(id: gateState) {
      restore(openSettings)
    }
  }
}
