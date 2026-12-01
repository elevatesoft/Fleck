#if os(macOS)
  import AppKit

  @testable import FleckApp

  @MainActor
  func withHostedNotesFixture(
    window: NSWindow,
    runtime: DictationRuntime,
    body: @MainActor () async throws -> Void
  ) async throws {
    let result: Result<Void, Error>
    do {
      try await body()
      result = .success(())
    } catch {
      result = .failure(error)
    }
    window.contentView = nil
    window.orderOut(nil)
    await runtime.shutdown()
    try result.get()
  }

  @MainActor
  func waitForHostedNotesState(
    _ view: NSView,
    timeout: Duration = .seconds(2),
    until condition: @MainActor () -> Bool
  ) async throws -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: timeout)
    while true {
      try Task.checkCancellation()
      view.layoutSubtreeIfNeeded()
      if condition() { return true }
      let now = clock.now
      guard now < deadline else { return false }
      try await Task.sleep(for: min(.milliseconds(10), now.duration(to: deadline)))
    }
  }

  @MainActor
  func hostedNotesAccessibilityFrame(
    labeled label: String, role: NSAccessibility.Role? = nil, in root: NSObject
  ) -> NSRect? {
    let frame = NSSelectorFromString("accessibilityFrame")
    let children = NSSelectorFromString("accessibilityChildren")
    var pending = [root]
    var visited: [ObjectIdentifier: NSObject] = [:]
    while let element = pending.popLast() {
      let identifier = ObjectIdentifier(element)
      guard visited[identifier] == nil else { continue }
      visited[identifier] = element
      if (hostedNotesAccessibilityText("accessibilityLabel", of: element) == label
          || hostedNotesAccessibilityText("accessibilityTitle", of: element) == label
          || (role == .staticText && hostedNotesAccessibilityText("accessibilityValue", of: element) == label)),
        role == nil || hostedNotesAccessibilityText("accessibilityRole", of: element) == role?.rawValue,
        element.responds(to: frame),
        let bounds = (element.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue,
        !bounds.isEmpty
      {
        return bounds
      }
      if element.responds(to: children),
        let nodes = element.perform(children)?.takeUnretainedValue() as? [NSObject]
      {
        pending.append(contentsOf: nodes.reversed())
      }
    }
    return nil
  }

  @MainActor
  private func hostedNotesAccessibilityText(_ property: String, of element: NSObject) -> String? {
    let getter = NSSelectorFromString(property)
    guard element.responds(to: getter),
      let value = element.perform(getter)?.takeUnretainedValue()
    else { return nil }
    return value as? String ?? (value as? NSAttributedString)?.string
  }
#endif
