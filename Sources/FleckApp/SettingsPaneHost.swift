import AppKit
import SwiftUI

#if os(macOS)
  struct SettingsPaneHost<Pane: View>: NSViewRepresentable {
    @Environment(\.self) private var environment

    let section: SettingsSection
    let prewarm: [SettingsSection]
    let pane: (SettingsSection) -> Pane

    func makeNSView(context: Context) -> Container {
      Container()
    }

    func updateNSView(_ view: Container, context: Context) {
      let environment = self.environment
      let pane = self.pane
      view.show(section, prewarm: prewarm) { section in
        AnyView(pane(section).environment(\.self, environment))
      }
    }

    static func dismantleNSView(_ view: Container, coordinator: ()) {
      view.clear()
    }

    @MainActor
    final class Container: NSView {
      private var hosts: [SettingsSection: NSHostingView<AnyView>] = [:]
      private var mostRecent: [SettingsSection] = []
      private var active: SettingsSection?
      private var prewarmTask: Task<Void, Never>?
      private var attemptedPrewarm = false

      private static var requiredIdleSeconds: CFTimeInterval { 0.75 }
      private static var maximumIdleChecks: Int { 40 }

      private static func userHasBeenIdle(for seconds: CFTimeInterval) -> Bool {
        let anyInput = CGEventType(rawValue: ~0)!
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput) >= seconds
      }

      func show(
        _ section: SettingsSection, prewarm: [SettingsSection],
        makeRoot: @escaping (SettingsSection) -> AnyView
      ) {
        if active == section, let host = hosts[section] {
          host.rootView = makeRoot(section)
          if !attemptedPrewarm { schedulePrewarm(prewarm, makeRoot: makeRoot) }
          return
        }

        prewarmTask?.cancel()
        prewarmTask = nil
        if let active, let host = hosts[active] {
          if let window, let responder = window.firstResponder,
            (responder as? NSView)?.isDescendant(of: host) == true
              || ((responder as? NSTextView)?.delegate as? NSView)?.isDescendant(of: host) == true
          {
            window.makeFirstResponder(nil)
          }
          resetScroll(in: host)
          host.removeFromSuperview()
        }

        let host: NSHostingView<AnyView>
        if let cached = hosts[section] {
          host = cached
          host.rootView = makeRoot(section)
          host.frame = bounds
        } else {
          host = makeHost(for: section, root: makeRoot(section))
        }
        active = section
        markRecent(section)
        addSubview(host)
        if !attemptedPrewarm { schedulePrewarm(prewarm, makeRoot: makeRoot) }
      }

      func clear() {
        prewarmTask?.cancel()
        prewarmTask = nil
        hosts.removeAll()
        subviews.forEach { $0.removeFromSuperview() }
      }

      private func makeHost(
        for section: SettingsSection, root: AnyView
      ) -> NSHostingView<AnyView> {
        let host = NSHostingView(rootView: root)
        host.sizingOptions = []
        host.frame = bounds
        host.autoresizingMask = [.width, .height]
        hosts[section] = host
        return host
      }

      private func markRecent(_ section: SettingsSection) {
        mostRecent.removeAll { $0 == section }
        mostRecent.append(section)
        if mostRecent.count > 2 {
          hosts.removeValue(forKey: mostRecent.removeFirst())
        }
      }

      private func schedulePrewarm(
        _ sections: [SettingsSection], makeRoot: @escaping (SettingsSection) -> AnyView
      ) {
        guard prewarmTask == nil, !sections.isEmpty else { return }
        prewarmTask = Task(priority: .background) { @MainActor [weak self] in
          try? await Task.sleep(for: .seconds(1))
          var idleChecks = 0
          while !Task.isCancelled, !Self.userHasBeenIdle(for: Self.requiredIdleSeconds), idleChecks < Self.maximumIdleChecks {
            idleChecks += 1
            try? await Task.sleep(for: .milliseconds(250))
          }
          guard let self, !Task.isCancelled, window?.isVisible == true, !bounds.isEmpty,
            Self.userHasBeenIdle(for: Self.requiredIdleSeconds)
          else {
            self?.prewarmTask = nil
            return
          }
          attemptedPrewarm = true
          for section in sections where hosts[section] == nil {
            let host = makeHost(for: section, root: makeRoot(section))
            _ = host.fittingSize
            host.layoutSubtreeIfNeeded()
            if let active {
              markRecent(section)
              markRecent(active)
            }
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
          }
        }
      }

      private func resetScroll(in host: NSView) {
        var views = host.subviews
        while !views.isEmpty {
          let view = views.removeFirst()
          if let scroll = view as? NSScrollView, let document = scroll.documentView {
            let clip = scroll.contentView
            var bounds = clip.bounds
            bounds.origin.y = document.isFlipped
              ? document.frame.minY - scroll.contentInsets.top
              : document.frame.maxY + scroll.contentInsets.top - bounds.height
            clip.scroll(to: clip.constrainBoundsRect(bounds).origin)
            scroll.reflectScrolledClipView(clip)
            return
          }
          views.append(contentsOf: view.subviews)
        }
      }
    }
  }
#endif
