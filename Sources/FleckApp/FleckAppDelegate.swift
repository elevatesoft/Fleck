import AppKit

/// Holds Quit, logout, restart and update relaunch until a dictation in progress is safe.
@MainActor
final class FleckAppDelegate: NSObject, NSApplicationDelegate {
  static var unsavedDictation: (@MainActor () -> (@MainActor () async -> Void)?)?

  var limit: TimeInterval = 3
  var reply: @MainActor (NSApplication) -> Void = { $0.reply(toApplicationShouldTerminate: true) }
  var prepareNotesForTermination: (() -> Void)?
  private var waiting: NSApplication?

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if waiting != nil { return .terminateLater }
    guard let save = Self.unsavedDictation?() else {
      prepareNotesForTermination?()
      return .terminateNow
    }
    waiting = sender
    // A run loop timer still fires if main actor work cannot run while AppKit waits for the reply.
    let timeout = Timer(timeInterval: limit, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated { self?.finishQuitting() }
    }
    RunLoop.main.add(timeout, forMode: .common)
    Task {
      await save()
      finishQuitting()
    }
    return .terminateLater
  }

  private func finishQuitting() {
    guard let sender = waiting else { return }
    waiting = nil
    prepareNotesForTermination?()
    reply(sender)
  }
}
