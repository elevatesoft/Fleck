#if os(macOS)
  import AppKit
  import FleckCore
  import SwiftUI

  enum PinnedNotesHeaderPaint {
    static let surface = Color(nsColor: NSColor(hex: "#0A0B09")!)
    static let hoverFill = Color(nsColor: NSColor(hex: "#26282A")!)
    static let ink = Color(nsColor: NSColor(hex: "#BCC0C3")!)
    static let brightInk = Color(nsColor: NSColor(hex: "#F2F2F0")!)
    static let pinInk = Color(nsColor: NSColor(hex: "#4A6EED")!)
  }

  extension EnvironmentValues {
    @Entry var usesPinnedNotesHeaderPaint = false
    @Entry var pinnedNotesHeaderHighlighted = false
  }

  struct PinnedNotesHeaderHover: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hovered = false
    let active: Bool
    var pressed = false

    func body(content: Content) -> some View {
      if active {
        let highlighted = isEnabled && (hovered || pressed)
        content
          .environment(\.pinnedNotesHeaderHighlighted, highlighted)
          .contentShape(Rectangle())
          .background {
            if highlighted {
              RoundedRectangle(cornerRadius: 5)
                .fill(contrast == .increased ? Color.white.opacity(0.24) : PinnedNotesHeaderPaint.hoverFill)
            }
          }
          .onHover { hovered = $0 }
      } else {
        content
      }
    }
  }

  struct PinnedNotesNativeControls: NSViewRepresentable {
    func makeNSView(context: Context) -> Anchor {
      Anchor()
    }

    func updateNSView(_ view: Anchor, context: Context) {
      view.scheduleAlignment()
    }

    final class Anchor: NSView {
      private var alignmentScheduled = false

      override func hitTest(_ point: NSPoint) -> NSView? { nil }

      override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self)
        guard let window else { return }
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
                     NSWindow.didResizeNotification, NSWindow.didExitFullScreenNotification] {
          NotificationCenter.default.addObserver(
            self, selector: #selector(windowGeometryChanged(_:)), name: name, object: window
          )
        }
        scheduleAlignment()
      }

      override func layout() {
        super.layout()
        scheduleAlignment()
      }

      @objc private func windowGeometryChanged(_: Notification) {
        scheduleAlignment()
      }

      func scheduleAlignment() {
        guard !alignmentScheduled else { return }
        alignmentScheduled = true
        DispatchQueue.main.async { [weak self] in
          guard let self else { return }
          self.alignmentScheduled = false
          self.alignTrafficLights()
        }
      }

      private func alignTrafficLights() {
        guard let window, window.styleMask.contains(.fullSizeContentView),
          !window.styleMask.contains(.fullScreen), !bounds.isEmpty
        else { return }
        let header = convert(bounds, to: nil)
        let buttons: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        for (index, type) in buttons.enumerated() {
          guard let button = window.standardWindowButton(type), let container = button.superview
          else { continue }
          let center = NSPoint(x: header.minX + 18.5 + CGFloat(index) * 23, y: header.midY)
          let localCenter = container.convert(center, from: nil)
          let origin = NSPoint(
            x: localCenter.x - button.frame.width / 2, y: localCenter.y - button.frame.height / 2
          )
          if button.frame.origin != origin { button.setFrameOrigin(origin) }
        }
      }
    }
  }
#endif
