#if os(macOS)
  import AppKit
  import FleckCore
  import SwiftUI

  extension ListAwareTextView {
    private enum WebLinkMenuAction: String, CaseIterable {
      case open = "Open Link"
      case copy = "Copy Link"
      case edit = "Edit Link…"
      case remove = "Remove Link"
    }

    func appendWebLinkMenuItems(to menu: NSMenu, at location: Int?) {
      let tag = 0xF1F1
      menu.items.filter { $0.tag == tag }.forEach(menu.removeItem)
      guard let location, let target = webLinkTarget(at: location) else { return }
      let linkActions = ["openLink:", "copyLink:", "editLink:", "removeLink:", "changeLink:"]
      menu.items.filter { item in
        item.action.map { linkActions.contains(NSStringFromSelector($0)) } == true
          || WebLinkMenuAction.allCases.contains { $0.rawValue == item.title }
      }.forEach(menu.removeItem)
      let separator = NSMenuItem.separator()
      separator.tag = tag
      menu.addItem(separator)
      for action in WebLinkMenuAction.allCases {
        let item = menu.addItem(withTitle: action.rawValue, action: #selector(performWebLinkMenuAction(_:)), keyEquivalent: "")
        item.tag = tag
        item.target = self
        item.representedObject = (action, target)
      }
    }

    @objc private func performWebLinkMenuAction(_ item: NSMenuItem) {
      guard let (action, target) = item.representedObject as? (WebLinkMenuAction, EditorWebLinkTarget),
        let commands = webLinkCommands, let url = target.existingURL,
        target.isValid(note: webLinkNote?(), isEditorVisible: true, commands: commands)
      else { return }
      switch action {
      case .open: NSWorkspace.shared.open(url)
      case .copy: copyWebLink(url)
      case .edit: presentWebLink(target, mode: .edit)
      case .remove: _ = removeWebLink(target)
      }
    }

    func webLinkTarget(at location: Int) -> EditorWebLinkTarget? {
      guard let note = webLinkNote?(), let commands = webLinkCommands else { return nil }
      return EditorWebLinkTarget(note: note, commands: commands, linkAt: location)
    }

    func pasteWebLink(_ plainText: String) -> Bool {
      guard let url = EditorWebLink.validatedURL(plainText),
        let note = webLinkNote?(),
        let commands = webLinkCommands,
        EditorWebLinkTarget(note: note, commands: commands) != nil,
        let storage = textStorage
      else { return false }
      let selection = selectedRange()
      let source = storage.string
      let range = selection.length == 0 ? selection : trimmingLineEndings(selection, in: source as NSString)
      guard selection.length == 0 || range.length > 0 else { return false }
      guard !NoteMarkdownTable.blocks(in: source).contains(where: { table in
        let body = table.sourceRange
        return range.length == 0
          ? range.location >= body.location && range.location <= NSMaxRange(body)
          : NSIntersectionRange(range, body).length > 0
      }) else { return false }
      if range.length > 0 {
        var effective = NSRange()
        let existing = storage.attribute(
          .link, at: range.location, longestEffectiveRange: &effective,
          in: NSRange(location: 0, length: storage.length)
        )
        if EditorWebLink.url(from: existing) == url, NSIntersectionRange(effective, range) == range {
          return true
        }
      }
      breakUndoCoalescing()
      defer { breakUndoCoalescing() }
      guard commands.applyWebLink(
        url: url, range: range, displayText: selection.length == 0 ? plainText : nil,
        expectedTextView: self, expectedStorage: storage
      ) else { return false }
      if selection.length == 0 {
        finishWebLinkInsertion(at: range.location + plainText.utf16.count)
        if let target = webLinkTarget(at: selection.location) {
          presentWebLink(target, mode: .title)
        }
      }
      return true
    }

    private func trimmingLineEndings(_ range: NSRange, in body: NSString) -> NSRange {
      var start = range.location
      var end = NSMaxRange(range)
      func lineEnding(_ offset: Int) -> Bool {
        guard let scalar = Unicode.Scalar(body.character(at: offset)) else { return false }
        return CharacterSet.newlines.contains(scalar)
      }
      while start < end, lineEnding(start) { start += 1 }
      while end > start, lineEnding(end - 1) { end -= 1 }
      return NSRange(location: start, length: end - start)
    }

    private func finishWebLinkInsertion(at end: Int) {
      setSelectedRange(NSRange(location: end, length: 0))
      var attributes = typingAttributes
      attributes.removeValue(forKey: .link)
      typingAttributes = attributes
    }

    func presentWebLink(_ target: EditorWebLinkTarget, mode: EditorInlineWebLink.Mode) {
      guard let url = target.existingURL, let layoutManager, let textContainer, window != nil,
        target.range.length > 0,
        let storage = textStorage, NSMaxRange(target.range) <= storage.length
      else { return }
      let glyphs = layoutManager.glyphRange(forCharacterRange: target.range, actualCharacterRange: nil)
      guard glyphs.length > 0 else { return }
      let line = layoutManager.lineFragmentUsedRect(forGlyphAt: glyphs.location, effectiveRange: nil)
      var lineGlyphs = NSRange()
      _ = layoutManager.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: &lineGlyphs)
      let firstLine = NSIntersectionRange(glyphs, lineGlyphs)
      let linkRect = layoutManager.boundingRect(forGlyphRange: firstLine, in: textContainer)
      let anchor = linkRect.intersection(line).offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
      guard !anchor.isNull, anchor.intersects(visibleRect) else { return }

      closeWebLinkCard()
      let popover = NSPopover()
      popover.behavior = .transient
      popover.animates = !reduceMotion
      let content = EditorInlineWebLink(
        mode: mode, title: target.existingDisplayText, url: url,
        copy: { [weak self] in self?.copyWebLink(url) },
        save: { [weak self] address, title in
          guard let self, let commands = self.webLinkCommands else { return false }
          self.breakUndoCoalescing()
          defer { self.breakUndoCoalescing() }
          let applied = target.apply(
            urlText: address, displayText: title, note: self.webLinkNote?(),
            isEditorVisible: true, commands: commands
          )
          if applied, mode == .title, let title {
            self.finishWebLinkInsertion(at: target.range.location + title.utf16.count)
          }
          return applied
        },
        remove: { [weak self] in self?.removeWebLink(target) ?? false },
        dismiss: { [weak self] in self?.closeWebLinkCard() }
      )
      .environment(\.fleckThemeSnapshot, webLinkTheme)
      .environment(\.colorScheme, webLinkTheme.colorScheme)
      .onGeometryChange(for: CGSize.self) { $0.size } action: { [weak popover] size in
        guard size.width > 0, size.height > 0, popover?.contentSize != size else { return }
        popover?.contentSize = size
      }
      let controller = NSHostingController(rootView: content)
      popover.contentViewController = controller
      popover.contentSize = controller.view.fittingSize
      webLinkPopover = popover
      popover.show(relativeTo: anchor, of: self, preferredEdge: isFlipped ? .maxY : .minY)
    }

    func closeWebLinkCard() {
      webLinkPopover?.close()
      webLinkPopover = nil
    }

    private func copyWebLink(_ url: URL) {
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(url.absoluteString, forType: .string)
    }

    private func removeWebLink(_ target: EditorWebLinkTarget) -> Bool {
      guard let commands = webLinkCommands else { return false }
      return target.remove(note: webLinkNote?(), isEditorVisible: true, commands: commands)
    }
  }

  struct EditorInlineWebLink: View {
    enum Mode { case card, edit, title }
    @Environment(\.fleckThemeSnapshot) private var theme
    @State private var mode: Mode
    @State private var title: String
    @State private var address: String
    @State private var error: String?
    @FocusState private var titleFocused: Bool
    private let url: URL
    let copy: () -> Void
    let save: (String, String?) -> Bool
    let remove: () -> Bool
    let dismiss: () -> Void

    init(
      mode: Mode, title: String, url: URL, copy: @escaping () -> Void,
      save: @escaping (String, String?) -> Bool, remove: @escaping () -> Bool,
      dismiss: @escaping () -> Void
    ) {
      _mode = State(initialValue: mode)
      _title = State(initialValue: mode == .title ? "" : title)
      _address = State(initialValue: url.absoluteString)
      self.url = url
      self.copy = copy
      self.save = save
      self.remove = remove
      self.dismiss = dismiss
    }

    var body: some View {
      VStack(alignment: .leading, spacing: 8) {
        switch mode {
        case .card:
          HStack(spacing: 10) {
            Button {
              NSWorkspace.shared.open(url)
              dismiss()
            } label: {
              Label(address, systemImage: "globe")
                .lineLimit(1)
                .truncationMode(.middle)
            }
            .help(address)
            Divider().frame(height: 15)
            icon("Copy Link", "doc.on.doc") { copy(); dismiss() }
            icon("Edit Link", "pencil") { mode = .edit; titleFocused = true }
            icon("Remove Link", "xmark.circle", action: removeLink)
          }
          .buttonStyle(.plain)
        case .edit:
          titleField("Title")
          Divider()
          Label {
            TextField("URL", text: $address)
              .textFieldStyle(.plain)
              .onSubmit(saveLink)
          } icon: { Image(systemName: "link") }
          Divider()
          HStack {
            Button("Remove link", action: removeLink)
            Spacer()
            Button("Save", action: saveLink).keyboardShortcut(.defaultAction)
          }
          .buttonStyle(.plain)
        case .title:
          HStack {
            titleField("Add a title")
            icon("Save title", "return", action: saveLink)
            Button("esc", action: dismiss).help("Leave link untitled")
          }
          .buttonStyle(.plain)
        }
        if let error {
          Text(error).foregroundStyle(theme.color(.error))
        }
      }
      .font(.system(size: 12))
      .foregroundStyle(theme.color(.textPrimary))
      .padding(10)
      .frame(width: mode == .card ? 390 : 340)
      .fixedSize(horizontal: true, vertical: true)
      .background(theme.color(.raised))
      .onAppear { titleFocused = mode != .card }
      .onExitCommand(perform: dismiss)
    }

    private func titleField(_ placeholder: String) -> some View {
      Label {
        TextField(placeholder, text: $title)
          .textFieldStyle(.plain)
          .focused($titleFocused)
          .onSubmit(saveLink)
      } icon: { Image(systemName: "textformat") }
    }

    private func icon(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
      Button(action: action) {
        Image(systemName: symbol).frame(width: 19, height: 17)
      }
      .accessibilityLabel(title)
      .help(title)
    }

    private func saveLink() {
      guard let destination = EditorWebLink.validatedURL(address) else {
        error = "Enter an absolute HTTP or HTTPS URL."
        return
      }
      let display = title.trimmingCharacters(in: .whitespacesAndNewlines)
      if display.isEmpty, mode == .title { dismiss(); return }
      if save(address, display.isEmpty ? destination.absoluteString : title) { dismiss() }
      else { error = "The link changed. Open it again." }
    }

    private func removeLink() {
      if remove() { dismiss() }
      else { error = "The link changed. Open it again." }
    }
  }
#endif
