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
    until condition: @MainActor () -> Bool
  ) async throws -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: .seconds(2))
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
    let children = NSSelectorFromString("accessibilityChildren")
    let frame = NSSelectorFromString("accessibilityFrame")
    let roleGetter = NSSelectorFromString("accessibilityRole")
    var pending = [root]
    var visited: Set<ObjectIdentifier> = []
    while let element = pending.popLast() {
      guard visited.insert(ObjectIdentifier(element)).inserted else { continue }
      let hasLabel = ["accessibilityLabel", "accessibilityTitle"].contains { property in
        let getter = NSSelectorFromString(property)
        guard element.responds(to: getter),
          let value = element.perform(getter)?.takeUnretainedValue()
        else { return false }
        return (value as? String ?? (value as? NSAttributedString)?.string) == label
      }
      let matchesRole = role.map { expectedRole in
        element.responds(to: roleGetter)
          && (element.perform(roleGetter)?.takeUnretainedValue() as? String) == expectedRole.rawValue
      } ?? true
      if hasLabel, matchesRole, element.responds(to: frame),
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
#endif
