#if os(macOS)
  import AppKit
  import SwiftUI

  enum SettingsReadinessPanelPlacement {
    static func frame(anchor: CGRect, fittingSize: CGSize, visibleFrame: CGRect) -> CGRect {
      let gap: CGFloat = 5
      let width = min(fittingSize.width, visibleFrame.width)
      let below = max(0, min(anchor.minY - gap, visibleFrame.maxY) - visibleFrame.minY)
      let above = max(0, visibleFrame.maxY - max(anchor.maxY + gap, visibleFrame.minY))
      let useBelow = fittingSize.height <= below || below >= above
      let height = min(fittingSize.height, useBelow ? below : above)
      return CGRect(
        x: min(max(anchor.minX, visibleFrame.minX), visibleFrame.maxX - width),
        y: useBelow ? max(visibleFrame.minY, min(anchor.minY - gap, visibleFrame.maxY) - height)
          : min(visibleFrame.maxY, max(anchor.maxY + gap, visibleFrame.minY)),
        width: width,
        height: height
      )
    }
  }

  struct SettingsReadinessPanel<Content: View>: NSViewRepresentable {
    @Binding var isPresented: Bool
    let appearance: NSAppearance.Name
    let surface: Color
    let outline: Color
    let announcement: String
    var width: CGFloat = 264
    var takesFocus = true
    var probeIdentifier = "settings-dictation-readiness-popover"
    var title = "Dictation readiness"
    let onEscape: () -> Void
    @ViewBuilder let content: () -> Content

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> Anchor {
      let anchor = Anchor()
      let coordinator = context.coordinator
      coordinator.anchor = anchor
      anchor.onGeometryChange = { [weak coordinator] in coordinator?.schedule() }
      return anchor
    }

    func updateNSView(_ view: Anchor, context: Context) {
      context.coordinator.source = self
      context.coordinator.schedule(updateContent: true)
    }

    static func dismantleNSView(_ view: Anchor, coordinator: Coordinator) {
      view.onGeometryChange = nil
      coordinator.source = nil
      coordinator.dismiss()
    }

    final class Anchor: NSView {
      var onGeometryChange: (() -> Void)?

      override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onGeometryChange?()
      }

      override func layout() {
        super.layout()
        onGeometryChange?()
      }

      override func setFrameOrigin(_ newOrigin: NSPoint) {
        super.setFrameOrigin(newOrigin)
        onGeometryChange?()
      }
    }

    @MainActor final class Coordinator {
      weak var anchor: Anchor?
      var source: SettingsReadinessPanel?
      private var panel: Panel?
      private var host: NSHostingController<Surface>?
      private var eventMonitor: Any?
      private var observations: [NSObjectProtocol] = []
      private var scheduled = false
      private var needsContentUpdate = true
      private var fittingSize = CGSize.zero
      private var heightLimit: CGFloat?
      private var lastAnnouncement: String?

      func schedule(updateContent: Bool = false) {
        needsContentUpdate = needsContentUpdate || updateContent
        guard !scheduled, source?.isPresented == true || panel != nil else { return }
        scheduled = true
        DispatchQueue.main.async { [weak self] in
          guard let self else { return }
          scheduled = false
          reconcile()
        }
      }

      private func reconcile() {
        guard let source, source.isPresented else {
          dismiss()
          return
        }
        guard let anchor, let owner = anchor.window, owner.isVisible else {
          if panel != nil { dismiss(updateBinding: true) }
          return
        }
        guard !anchor.bounds.isEmpty, !anchor.visibleRect.isEmpty else {
          if panel != nil { dismiss(updateBinding: true) }
          return
        }
        if panel != nil, panel?.parent !== owner {
          dismiss(updateBinding: true)
          return
        }
        let rect = owner.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        let screen = NSScreen.screens.first { $0.frame.contains(CGPoint(x: rect.midX, y: rect.midY)) }
          ?? owner.screen
        guard let visibleFrame = screen?.visibleFrame else { return }

        let width = min(source.width, visibleFrame.width)
        let updateContent = needsContentUpdate || fittingSize.width != width
        if updateContent {
          let measurement = NSHostingController(rootView: surface(source, width: width))
          let size = measurement.sizeThatFits(in: CGSize(width: width, height: visibleFrame.height))
          fittingSize = CGSize(width: width, height: ceil(size.height))
          needsContentUpdate = false
        }
        let frame = SettingsReadinessPanelPlacement.frame(
          anchor: rect, fittingSize: fittingSize, visibleFrame: visibleFrame
        )
        guard frame.width > 0, frame.height > 0 else {
          dismiss(updateBinding: true)
          return
        }
        let limit = frame.height < fittingSize.height ? frame.height : nil
        if let panel, let host {
          if updateContent || limit != heightLimit {
            host.rootView = surface(source, width: width, heightLimit: limit)
            panel.appearance = NSAppearance(named: source.appearance)
          }
          if panel.frame != frame { panel.setFrame(frame, display: true) }
        } else {
          guard NSApp.isActive, owner.isKeyWindow else {
            dismiss(updateBinding: true)
            return
          }
          let host = NSHostingController(rootView: surface(source, width: width, heightLimit: limit))
          host.sizingOptions = []
          let panel = Panel(
            contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
          )
          panel.isReleasedWhenClosed = false
          panel.title = source.title
          panel.isOpaque = false
          panel.backgroundColor = .clear
          panel.hasShadow = true
          panel.animationBehavior = .none
          panel.isExcludedFromWindowsMenu = true
          panel.appearance = NSAppearance(named: source.appearance)
          panel.onEscape = { [weak self] in
            guard let self, let source = self.source else { return }
            self.dismiss(restoreOwner: true)
            source.onEscape()
          }
          panel.contentViewController = host
          self.panel = panel
          self.host = host
          owner.addChildWindow(panel, ordered: .above)
          panel.setFrame(frame, display: false)
          if source.takesFocus {
            panel.makeKeyAndOrderFront(nil)
          } else {
            panel.orderFront(nil)
          }
          track(owner, anchor: anchor, takesFocus: source.takesFocus)
        }
        heightLimit = limit
        if let panel, source.takesFocus, lastAnnouncement != source.announcement {
          lastAnnouncement = source.announcement
          NSAccessibility.post(
            element: panel, notification: .announcementRequested,
            userInfo: [.announcement: source.announcement, .priority: NSAccessibilityPriorityLevel.high.rawValue]
          )
        }
      }

      private func surface(
        _ source: SettingsReadinessPanel, width: CGFloat, heightLimit: CGFloat? = nil
      ) -> Surface {
        Surface(
          content: source.content(), width: width, heightLimit: heightLimit,
          fill: source.surface, outline: source.outline, probeIdentifier: source.probeIdentifier
        )
      }

      private func track(_ owner: NSWindow, anchor: Anchor, takesFocus: Bool) {
        let center = NotificationCenter.default
        let geometryNotifications: [(Notification.Name, AnyObject?)] = [
          (NSWindow.didMoveNotification, owner),
          (NSWindow.didResizeNotification, owner),
          (NSWindow.didChangeScreenNotification, owner),
          (NSApplication.didChangeScreenParametersNotification, nil),
        ]
        for (name, object) in geometryNotifications {
          observations.append(center.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.schedule() }
          })
        }
        if let clip = anchor.enclosingScrollView?.contentView {
          observations.append(center.addObserver(
            forName: NSView.boundsDidChangeNotification, object: clip, queue: .main
          ) { [weak self] _ in
            MainActor.assumeIsolated { self?.schedule() }
          })
        }
        for (name, object) in [
          (NSWindow.willCloseNotification, owner as AnyObject?),
          (NSApplication.didResignActiveNotification, nil),
        ] {
          observations.append(center.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismiss(updateBinding: true) }
          })
        }
        observations.append(center.addObserver(
          forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main
        ) { [weak self] _ in
          MainActor.assumeIsolated {
            guard let self, let panel = self.panel, NSApp.keyWindow !== panel else { return }
            self.dismiss(updateBinding: true)
          }
        })
        eventMonitor = NSEvent.addLocalMonitorForEvents(
          matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]
        ) { [weak self] event in
          guard let self, let panel, event.window !== panel else { return event }
          if event.type == .keyDown {
            guard !takesFocus, event.keyCode == 53 else { return event }
            dismiss(updateBinding: true)
            return nil
          }
          let hitTrigger = event.type == .leftMouseDown && anchor.window === event.window
            && anchor.bounds.contains(anchor.convert(event.locationInWindow, from: nil))
          if hitTrigger, !takesFocus { return event }
          dismiss(updateBinding: true, restoreOwner: hitTrigger)
          return hitTrigger ? nil : event
        }
      }

      func dismiss(updateBinding: Bool = false, restoreOwner: Bool = false) {
        let closingPanel = panel
        if let closingPanel {
          let owner = closingPanel.parent
          let wasKey = closingPanel.isKeyWindow
          panel = nil
          if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
          }
          for observer in observations { NotificationCenter.default.removeObserver(observer) }
          observations.removeAll()
          owner?.removeChildWindow(closingPanel)
          closingPanel.orderOut(nil)
          closingPanel.contentViewController = nil
          closingPanel.close()
          host = nil
          needsContentUpdate = true
          lastAnnouncement = nil
          if restoreOwner, wasKey, let owner, NSApp.isActive, owner.isVisible { owner.makeKey() }
        }
        if updateBinding, let source, source.isPresented { source.isPresented = false }
      }
    }

    private final class Panel: NSPanel {
      var onEscape: (() -> Void)?
      override var canBecomeKey: Bool { true }
      override var canBecomeMain: Bool { false }

      override func cancelOperation(_ sender: Any?) { onEscape?() }

      override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == 53 {
          cancelOperation(nil)
        } else {
          super.sendEvent(event)
        }
      }
    }

    private struct Surface: View {
      let content: Content
      let width: CGFloat
      let heightLimit: CGFloat?
      let fill: Color
      let outline: Color
      let probeIdentifier: String

      var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10)
        Group {
          if let heightLimit {
            ScrollView {
              content.fixedSize(horizontal: false, vertical: true)
            }
            .frame(height: heightLimit)
          } else {
            content.fixedSize(horizontal: false, vertical: true)
          }
        }
        .frame(width: width)
        .background(fill, in: shape)
        .clipShape(shape)
        .overlay { shape.strokeBorder(outline).allowsHitTesting(false).accessibilityHidden(true) }
        .background(SettingsSearchProbe(identifier: probeIdentifier))
      }
    }
  }
#endif
