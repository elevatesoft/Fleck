import AppKit
import CoreGraphics

@main
struct PointerControl {
  @MainActor
  static func main() {
    let application = NSApplication.shared
    let delegate = PointerControlDelegate()
    application.delegate = delegate
    application.setActivationPolicy(.regular)
    withExtendedLifetime(delegate) {
      application.run()
    }
  }
}

@MainActor
private final class PointerControlDelegate: NSObject, NSApplicationDelegate {
  private let state = NSTextField(labelWithString: "Pointer control: Off")
  private var window: NSWindow?

  func applicationDidFinishLaunching(_ notification: Notification) {
    guard let session = CGSessionCopyCurrentDictionary() as? [String: Any],
      session[kCGSessionOnConsoleKey as String] as? Bool == true,
      session[kCGSessionLoginDoneKey as String] as? Bool == true
    else {
      NSApp.terminate(nil)
      return
    }

    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 350, height: 180),
      styleMask: [.titled, .closable],
      backing: .buffered,
      defer: false
    )
    let button = NSButton(title: "Pointer input control", target: self, action: #selector(toggle))
    button.setAccessibilityIdentifier("pointer-input-control")
    button.frame = NSRect(x: 35, y: 94, width: 240, height: 32)
    state.frame = NSRect(x: 35, y: 48, width: 240, height: 28)
    let content = NSView(frame: NSRect(x: 0, y: 0, width: 350, height: 180))
    content.addSubview(button)
    content.addSubview(state)
    window.title = "Fleck Pointer Control"
    window.contentView = content
    window.center()
    window.makeKeyAndOrderFront(nil)
    self.window = window
    NSApp.activate(ignoringOtherApps: true)
  }

  @objc private func toggle() {
    state.stringValue = state.stringValue == "Pointer control: Off"
      ? "Pointer control: On" : "Pointer control: Off"
  }
}
