import AppKit
import Testing

@testable import FleckApp

struct PinnedNotesSessionTests {
  @Test func snapshotCanOnlyBeConsumedOnce() throws {
    try withStore { store in
      let snapshot = PinnedNotesSnapshot(
        frame: NSRect(x: -600, y: 40, width: 520, height: 380), displayID: "secondary", noteID: UUID())
      #expect(store.take() == nil)
      try store.save(snapshot)
      #expect(store.take() == snapshot)
      #expect(store.take() == nil)
    }
  }

  @Test func invalidSnapshotIsDiscarded() throws {
    try withStore { store in
      try store.save(PinnedNotesSnapshot(frame: .zero, displayID: nil, noteID: nil))
      #expect(store.take() == nil)
      #expect(!FileManager.default.fileExists(atPath: store.url.path))
    }
  }

  @Test func fitsOnExistingScreenWithoutMovingAVisibleFrame() {
    let visible = NSRect(x: -900, y: 30, width: 900, height: 700)
    let frame = NSRect(x: -800, y: 60, width: 700, height: 500)
    let snapshot = PinnedNotesSnapshot(frame: frame, displayID: "secondary", noteID: nil)
    #expect(snapshot.fittedFrame(in: visible, center: false) == frame)
    let smaller = NSRect(x: -650, y: 80, width: 650, height: 460)
    #expect(snapshot.fittedFrame(in: smaller, center: false) == smaller)
  }

  @Test func centersAndShrinksAfterDisplayDisconnect() {
    let visible = NSRect(x: 0, y: 40, width: 800, height: 700)
    let snapshot = PinnedNotesSnapshot(
      frame: NSRect(x: -1500, y: 60, width: 1100, height: 500), displayID: "disconnected", noteID: nil)
    #expect(snapshot.fittedFrame(in: visible, center: true) == NSRect(
      x: 0, y: 140, width: 800, height: 500))
  }

  @Test @MainActor func closingPinnedWindowClearsTheSnapshot() throws {
    try withStore { store in
      _ = NSApplication.shared
      let session = PinnedNotesSession(applicationSupportURL: store.url.deletingLastPathComponent())
      let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 600, height: 480),
        styleMask: [.titled, .closable], backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      session.track(window) { nil }
      #expect(FileManager.default.fileExists(atPath: store.url.path))
      window.close()
      #expect(store.take() == nil)
    }
  }

  @Test @MainActor func windowTeardownAfterTerminationKeepsTheFinalSelection() throws {
    try withStore { store in
      _ = NSApplication.shared
      let session = PinnedNotesSession(applicationSupportURL: store.url.deletingLastPathComponent())
      let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 600, height: 480),
        styleMask: [.titled, .closable], backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      var selection = UUID()
      session.track(window) { selection }
      selection = UUID()
      session.prepareForTermination()
      window.close()
      #expect(store.take()?.noteID == selection)
    }
  }

  private func withStore(_ body: (PinnedNotesSnapshotStore) throws -> Void) throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    try body(PinnedNotesSnapshotStore(url: directory.appendingPathComponent("pinned-notes.json")))
  }
}
