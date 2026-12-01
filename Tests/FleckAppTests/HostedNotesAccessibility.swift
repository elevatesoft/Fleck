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
    labeled label: String, role: NSAccessibility.Role? = nil, in root: NSObject,
    includingListRows: Bool = false
  ) -> NSRect? {
    let frame = NSSelectorFromString("accessibilityFrame")
    return visitHostedNotesAccessibility(in: root, includingListRows: includingListRows) { element in
      guard hostedNotesAccessibilityText("accessibilityLabel", of: element) == label
          || hostedNotesAccessibilityText("accessibilityTitle", of: element) == label,
        role == nil || hostedNotesAccessibilityText("accessibilityRole", of: element) == role?.rawValue,
        element.responds(to: frame),
        let bounds = (element.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue,
        !bounds.isEmpty
      else { return nil }
      return bounds
    }
  }

  @MainActor
  func hostedGlassTrashAccessibilityDescription(in root: NSObject) -> String {
    var nodes: [String] = []
    let actions = NSSelectorFromString("accessibilityActionNames")
    let customActions = NSSelectorFromString("accessibilityCustomActions")
    let press = NSSelectorFromString("accessibilityPerformPress")
    let _: Void? = visitHostedNotesAccessibility(in: root, includingListRows: true) { element in
      let role = hostedNotesAccessibilityText("accessibilityRole", of: element) ?? "-"
      let label = hostedNotesAccessibilityText("accessibilityLabel", of: element) ?? "-"
      let title = hostedNotesAccessibilityText("accessibilityTitle", of: element) ?? "-"
      let names = element.responds(to: actions)
        ? element.perform(actions)?.takeUnretainedValue() as? [String] ?? [] : []
      let custom = element.responds(to: customActions)
        ? element.perform(customActions)?.takeUnretainedValue() as? [NSAccessibilityCustomAction] ?? [] : []
      nodes.append("\(role) label=\(label) title=\(title) actions=\(names) "
        + "custom=\(custom.map(\.name)) press=\(element.responds(to: press))")
      return nodes.count >= 40 ? () : nil
    }
    return nodes.joined(separator: "\n")
  }

  @MainActor
  private func hostedNotesAccessibilityText(_ property: String, of element: NSObject) -> String? {
    let getter = NSSelectorFromString(property)
    guard element.responds(to: getter),
      let value = element.perform(getter)?.takeUnretainedValue()
    else { return nil }
    return value as? String ?? (value as? NSAttributedString)?.string
  }

  @MainActor
  private func visitHostedNotesAccessibility<T>(
    in root: NSObject, includingListRows: Bool, visit: (NSObject) -> T?
  ) -> T? {
    let childProperties = (includingListRows
      ? ["accessibilityChildren", "accessibilityRows", "accessibilityVisibleRows", "accessibilityVisibleChildren"]
      : ["accessibilityChildren"]).map(NSSelectorFromString)
    var pending = [root]
    var visited: [ObjectIdentifier: NSObject] = [:]
    while let element = pending.popLast() {
      let identifier = ObjectIdentifier(element)
      guard visited[identifier] == nil else { continue }
      visited[identifier] = element
      if let result = visit(element) { return result }
      if includingListRows, visited.count >= 512 { return nil }
      for children in childProperties.reversed() where element.responds(to: children) {
        if let nodes = element.perform(children)?.takeUnretainedValue() as? [NSObject] {
          pending.append(contentsOf: nodes.reversed())
        }
      }
    }
    return nil
  }
#endif
