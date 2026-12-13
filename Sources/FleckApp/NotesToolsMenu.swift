#if os(macOS)
  import AppKit
  import SwiftUI

  struct NotesCascadeItem {
    enum Action {
      case command(() -> Void)
      case submenu([NotesCascadeItem?])
      case deferredSubmenu(() -> [NotesCascadeItem?])
    }

    let title: String
    let icon: String?
    let help: String?
    let accessibilityLabel: String?
    let value: String?
    let isEnabled: Bool
    let isSelected: Bool
    let isMixed: Bool
    let role: ButtonRole?
    let shortcut: KeyboardShortcut?
    let indentationLevel: Int
    let action: Action

    init(
      _ title: String, help: String? = nil,
      accessibilityLabel: String? = nil, value: String? = nil, shortcut: KeyboardShortcut? = nil,
      isEnabled: Bool = true, isSelected: Bool = false, isMixed: Bool = false, role: ButtonRole? = nil,
      indentationLevel: Int = 0, perform: @escaping () -> Void
    ) {
      self.title = title
      self.indentationLevel = indentationLevel
      icon = nil
      self.help = help
      self.accessibilityLabel = accessibilityLabel
      self.value = value
      self.shortcut = shortcut
      self.isEnabled = isEnabled
      self.isSelected = isSelected
      self.isMixed = isMixed
      self.role = role
      action = .command(perform)
    }

    init(
      _ title: String, icon: String? = nil, help: String? = nil, value: String? = nil,
      isEnabled: Bool = true, items: [NotesCascadeItem?]
    ) {
      self.title = title
      self.icon = icon
      self.help = help
      accessibilityLabel = nil
      self.value = value
      self.isEnabled = isEnabled
      isSelected = false
      isMixed = false
      role = nil
      shortcut = nil
      indentationLevel = 0
      action = .submenu(items)
    }

    /// A submenu whose rows are built only when AppKit is about to show it.
    init(deferred title: String, isEnabled: Bool = true, items deferredItems: @escaping () -> [NotesCascadeItem?]) {
      self.title = title
      icon = nil
      help = nil
      accessibilityLabel = nil
      value = nil
      self.isEnabled = isEnabled
      isSelected = false
      isMixed = false
      role = nil
      shortcut = nil
      indentationLevel = 0
      action = .deferredSubmenu(deferredItems)
    }
  }

  @MainActor
  final class NotesOverflowMenu: NSObject {
    fileprivate weak var anchor: NSView?
    private var pendingPresentation: Task<Void, Never>?
    private var trackingMenu: NSMenu?
    private var pendingCommand: (() -> Void)?
    private var deferredSubmenus: [ObjectIdentifier: (NSMenu, () -> [NotesCascadeItem?])] = [:]

    func present(
      _ items: [NotesCascadeItem?], title: String = "More formatting", rightAligned: Bool = false,
      isCurrent: @escaping @MainActor () -> Bool
    ) {
      guard pendingPresentation == nil, trackingMenu == nil, let anchor, let window = anchor.window
      else { return }
      pendingPresentation = Task { @MainActor [weak self, weak anchor, weak window] in
        guard !Task.isCancelled, let self else { return }
        pendingPresentation = nil
        guard let anchor, let window, self.anchor === anchor, anchor.window === window,
          window.isKeyWindow, !anchor.bounds.isEmpty, isCurrent()
        else { return }
        let menu = makeMenu(items, title: title, showsValues: true)
        trackingMenu = menu
        let x = rightAligned ? anchor.bounds.maxX - menu.size.width : anchor.bounds.minX
        menu.popUp(
          positioning: nil,
          at: NSPoint(x: x, y: anchor.isFlipped ? anchor.bounds.maxY : anchor.bounds.minY),
          in: anchor
        )
        let command = pendingCommand
        pendingCommand = nil
        trackingMenu = nil
        deferredSubmenus.removeAll()
        if self.anchor === anchor, anchor.window === window, window.isKeyWindow, isCurrent() {
          command?()
        }
      }
    }

    func cancel() {
      pendingPresentation?.cancel()
      pendingPresentation = nil
      pendingCommand = nil
      trackingMenu?.cancelTracking()
    }

    func makeMenu(_ items: [NotesCascadeItem?], title: String, showsValues: Bool = false) -> NSMenu {
      let menu = NSMenu(title: title)
      menu.autoenablesItems = false
      for entry in items {
        guard let entry else {
          menu.addItem(.separator())
          continue
        }
        var displayTitle = entry.title
        if showsValues, !entry.isMixed, let value = entry.value,
          !value.isEmpty, value != "On", value != "Off"
        {
          displayTitle += " — " + value
        }
        let item = NSMenuItem(title: displayTitle, action: nil, keyEquivalent: "")
        item.toolTip = entry.help
        item.indentationLevel = min(entry.indentationLevel, 15)
        item.state = entry.isMixed ? .mixed : entry.isSelected ? .on : .off
        switch entry.action {
        case .command(let command):
          item.target = self
          item.action = #selector(choose(_:))
          item.representedObject = command
          if let shortcut = entry.shortcut {
            item.keyEquivalent = String(shortcut.key.character)
            var modifiers: NSEvent.ModifierFlags = []
            if shortcut.modifiers.contains(.command) { modifiers.insert(.command) }
            if shortcut.modifiers.contains(.option) { modifiers.insert(.option) }
            if shortcut.modifiers.contains(.shift) { modifiers.insert(.shift) }
            if shortcut.modifiers.contains(.control) { modifiers.insert(.control) }
            item.keyEquivalentModifierMask = modifiers
          }
        case .submenu(let children):
          if let icon = entry.icon {
            item.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
          }
          item.submenu = makeMenu(children, title: entry.title)
        case .deferredSubmenu(let build):
          let submenu = NSMenu(title: entry.title)
          submenu.autoenablesItems = false
          submenu.delegate = self
          submenu.addItem(NSMenuItem(title: "", action: nil, keyEquivalent: ""))
          deferredSubmenus[ObjectIdentifier(submenu)] = (submenu, build)
          item.submenu = submenu
        }
        item.isEnabled = entry.isEnabled
        menu.addItem(item)
      }
      return menu
    }

    @objc private func choose(_ item: NSMenuItem) {
      pendingCommand = item.representedObject as? () -> Void
    }
  }

  extension NotesOverflowMenu: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
      guard let (_, build) = deferredSubmenus.removeValue(forKey: ObjectIdentifier(menu)) else { return }
      let built = makeMenu(build(), title: menu.title)
      let items = built.items
      built.removeAllItems()
      menu.removeAllItems()
      for item in items { menu.addItem(item) }
    }
  }

  struct NotesOverflowMenuAnchor: NSViewRepresentable {
    let menu: NotesOverflowMenu

    func makeCoordinator() -> NotesOverflowMenu { menu }

    func makeNSView(context: Context) -> NSView {
      let view = NSView()
      view.setAccessibilityElement(false)
      menu.anchor = view
      return view
    }

    func updateNSView(_ view: NSView, context: Context) {}

    static func dismantleNSView(_ view: NSView, coordinator menu: NotesOverflowMenu) {
      guard menu.anchor === view else { return }
      menu.anchor = nil
      menu.cancel()
    }
  }

  struct NotesNativeMenuItems: View {
    let items: [NotesCascadeItem?]

    var body: some View {
      ForEach(items.indices, id: \.self) { index in
        if let item = items[index] {
          NotesNativeMenuItem(item: item)
        } else {
          Divider()
        }
      }
    }
  }

  private struct NotesNativeMenuItem: View {
    let item: NotesCascadeItem

    var body: some View {
      Group {
        switch item.action {
        case .command(let perform):
          Button(role: item.role, action: perform) {
            if item.isSelected { Label(item.title, systemImage: "checkmark") }
            else { Text(item.title) }
          }
          .keyboardShortcut(item.shortcut)
        case .submenu(let children):
          Menu(item.title) { NotesNativeMenuItems(items: children) }
            .menuOrder(.fixed)
        case .deferredSubmenu(let build):
          Menu(item.title) { NotesNativeMenuItems(items: build()) }
            .menuOrder(.fixed)
        }
      }
      .disabled(!item.isEnabled)
      .help(item.help ?? "")
      .accessibilityLabel(item.accessibilityLabel ?? item.title)
      .accessibilityValue(item.value ?? "")
    }
  }
#endif
