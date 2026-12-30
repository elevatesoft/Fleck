import AppKit
import SwiftUI

#if os(macOS)
  struct SettingsPaneHost<Pane: View>: NSViewRepresentable {
    @Environment(\.self) private var environment
    @Environment(\.fleckThemeSnapshot) private var theme

    let section: SettingsSection
    let pane: (SettingsSection) -> Pane

    func makeNSView(context: Context) -> Container {
      Container()
    }

    func updateNSView(_ view: Container, context: Context) {
      let environment = self.environment
      let theme = self.theme
      let pane = self.pane
      view.show(section) { section in
        AnyView(
          pane(section)
            .environment(\.fleckThemeSnapshot, theme)
            .environment(\.colorScheme, theme.colorScheme)
            .environment(\.self, environment)
        )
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

      func show(
        _ section: SettingsSection, makeRoot: @escaping (SettingsSection) -> AnyView
      ) {
        if active == section, let host = hosts[section] {
          host.rootView = makeRoot(section)
          return
        }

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
      }

      func clear() {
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
