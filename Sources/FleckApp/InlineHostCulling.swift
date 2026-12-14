#if os(macOS)
  import AppKit

  @MainActor
  protocol InlineCullableHost: NSView {
    var isLaidOut: Bool { get set }
  }

  @MainActor
  enum InlineHostCulling {
    static let marginInViewports: CGFloat = 0.5

    struct Context {
      let visible: NSRect
      let voiceOver: Bool
      let printing: Bool
      let firstResponder: NSResponder?

      init?(scrollView: NSScrollView) {
        guard scrollView.window != nil else { return nil }
        visible = scrollView.documentVisibleRect
        voiceOver = NSWorkspace.shared.isVoiceOverEnabled
        printing = NSPrintOperation.current != nil
        firstResponder = scrollView.window?.firstResponder
      }
    }

    static func shouldCull(
      frame: NSRect, visible: NSRect, holdsFirstResponder: Bool, voiceOver: Bool, printing: Bool
    ) -> Bool {
      guard !voiceOver, !printing, !holdsFirstResponder, !visible.isEmpty else { return false }
      return !visible.insetBy(dx: 0, dy: -visible.height * marginInViewports).intersects(frame)
    }

    static func isCulled(_ host: NSView, frame: NSRect, in scrollView: NSScrollView?) -> Bool {
      guard let scrollView, let context = Context(scrollView: scrollView) else { return false }
      return isCulled(host, frame: frame, context: context)
    }

    static func isCulled(_ host: NSView, frame: NSRect, context: Context) -> Bool {
      let holdsFirstResponder = (context.firstResponder as? NSView)?.isDescendant(of: host) == true
      return shouldCull(
        frame: frame, visible: context.visible, holdsFirstResponder: holdsFirstResponder,
        voiceOver: context.voiceOver, printing: context.printing
      )
    }

    static func update<Hosts: Sequence>(_ hosts: Hosts, in scrollView: NSScrollView?)
    where Hosts.Element: InlineCullableHost {
      guard let scrollView, let context = Context(scrollView: scrollView) else { return }
      for host in hosts where host.isLaidOut {
        let hidden = isCulled(host, frame: host.frame, context: context)
        if host.isHidden != hidden { host.isHidden = hidden }
      }
    }

    static func revealAll<Hosts: Sequence>(_ hosts: Hosts)
    where Hosts.Element: InlineCullableHost {
      for host in hosts where host.isLaidOut && host.isHidden {
        host.isHidden = false
        host.layoutSubtreeIfNeeded()
      }
    }
  }
#endif
