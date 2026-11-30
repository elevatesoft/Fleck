#if os(macOS)
  import AppKit

  @MainActor
  func hostedNotesAccessibilityFrame(labeled label: String, in root: NSObject) -> NSRect? {
    let children = NSSelectorFromString("accessibilityChildren")
    let frame = NSSelectorFromString("accessibilityFrame")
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
      if hasLabel, element.responds(to: frame),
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
