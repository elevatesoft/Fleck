#if os(macOS) && DEBUG
import AppKit
import SwiftUI

@MainActor
final class FleckPillQABackdrop {
  static let environmentKey = "FLECK_PILL_QA_BACKDROP"
  static let title = "Fleck QA Backdrop"
  static let size = CGSize(width: 640, height: 120)
  static let isEnabled = ProcessInfo.processInfo.environment[environmentKey] == "1"

  private let window: NSPanel
  private weak var pill: NSWindow?
  private var observers: [NSObjectProtocol] = []

  init(pill: NSWindow) {
    self.pill = pill
    window = NSPanel(
      contentRect: CGRect(origin: .zero, size: Self.size),
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    window.title = Self.title
    window.level = NSWindow.Level(rawValue: pill.level.rawValue - 1)
    window.isOpaque = true
    window.hasShadow = false
    window.ignoresMouseEvents = true
    window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
    window.contentView = NSHostingView(rootView: FleckPillQABackdropPattern())
    for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification, NSWindow.didChangeScreenNotification] {
      observers.append(NotificationCenter.default.addObserver(forName: name, object: pill, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.follow() }
      })
    }
    follow()
    window.orderFrontRegardless()
  }

  private func follow() {
    guard let pill, let screen = pill.screen ?? NSScreen.main else { return }
    let visible = screen.visibleFrame
    window.setFrame(
      CGRect(x: pill.frame.midX - Self.size.width / 2, y: visible.minY, width: Self.size.width, height: Self.size.height),
      display: true
    )
  }
}

private struct FleckPillQABackdropPattern: View {
  var body: some View {
    Canvas { context, size in
      context.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
        Gradient(colors: [Color(red: 0.95, green: 0.42, blue: 0.20), Color(red: 0.16, green: 0.45, blue: 0.95),
                          Color(red: 0.10, green: 0.75, blue: 0.45), Color(red: 0.98, green: 0.92, blue: 0.80)]),
        startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height)
      ))
      var x = -size.height
      var dark = true
      while x < size.width {
        var stripe = Path()
        stripe.move(to: CGPoint(x: x, y: size.height))
        stripe.addLine(to: CGPoint(x: x + 12, y: size.height))
        stripe.addLine(to: CGPoint(x: x + 12 + size.height, y: 0))
        stripe.addLine(to: CGPoint(x: x + size.height, y: 0))
        stripe.closeSubpath()
        context.fill(stripe, with: .color(dark ? .black.opacity(0.55) : .white.opacity(0.55)))
        x += 24
        dark.toggle()
      }
      for (index, line) in ["SYNTHETIC QA BACKDROP", "Fleck glass check 0123456789"].enumerated() {
        context.draw(
          Text(line).font(.system(size: 15, weight: .bold)).foregroundColor(.white),
          at: CGPoint(x: size.width / 2, y: 18 + CGFloat(index) * 20)
        )
      }
    }
    .ignoresSafeArea()
  }
}
#endif
