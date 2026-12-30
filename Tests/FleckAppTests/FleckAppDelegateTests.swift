import AppKit
import Testing

@testable import FleckApp

@MainActor
private final class QuitGate {
  var continuation: CheckedContinuation<Void, Never>?
  var replies = 0
}

@Suite(.serialized) @MainActor
struct FleckAppDelegateTests {
  @Test func idleFleckQuitsImmediately() {
    FleckAppDelegate.unsavedDictation = { nil }
    defer { FleckAppDelegate.unsavedDictation = nil }

    #expect(FleckAppDelegate().applicationShouldTerminate(NSApplication.shared) == .terminateNow)
  }

  @Test func quitWaitsForTheDictationToBeSavedAndRepliesOnce() async {
    let gate = QuitGate()
    FleckAppDelegate.unsavedDictation = {
      { await withCheckedContinuation { gate.continuation = $0 } }
    }
    defer { FleckAppDelegate.unsavedDictation = nil }
    let delegate = FleckAppDelegate()
    delegate.reply = { _ in gate.replies += 1 }

    #expect(delegate.applicationShouldTerminate(NSApplication.shared) == .terminateLater)
    #expect(delegate.applicationShouldTerminate(NSApplication.shared) == .terminateLater)
    while gate.continuation == nil { await Task.yield() }
    #expect(gate.replies == 0)
    gate.continuation?.resume()
    while gate.replies == 0 { await Task.yield() }
    #expect(gate.replies == 1)
  }

  @Test func quitNeverHangsOnASaveThatDoesNotFinish() {
    let gate = QuitGate()
    FleckAppDelegate.unsavedDictation = {
      { await withCheckedContinuation { gate.continuation = $0 } }
    }
    defer { FleckAppDelegate.unsavedDictation = nil }
    let delegate = FleckAppDelegate()
    delegate.limit = 0.05
    delegate.reply = { _ in gate.replies += 1 }

    #expect(delegate.applicationShouldTerminate(NSApplication.shared) == .terminateLater)
    let deadline = Date().addingTimeInterval(2)
    while gate.replies == 0, Date() < deadline {
      RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
    }
    #expect(gate.replies == 1)
    gate.continuation?.resume()
  }
}
