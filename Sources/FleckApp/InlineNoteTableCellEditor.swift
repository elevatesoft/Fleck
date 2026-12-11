#if os(macOS)
  import AppKit
  import SwiftUI

  @MainActor
  final class InlineTableCellFieldHandle {
    weak var field: InlineTableCellTextField?
    var cell: InlineNoteTableCell?
    var liveText = ""
    var isCommitting = false

    var currentText: String {
      if let editor = field?.currentEditor() as? NSTextView { return editor.string }
      return field?.stringValue ?? liveText
    }

    func endCell() {
      cell = nil
      liveText = ""
    }

    func relinquish() {
      endCell()
      field = nil
    }
  }

  final class InlineTableCellTextField: NSTextField {
    var autoFocus = false
    var needsEditingSession = false

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      guard autoFocus, let window, window.firstResponder !== currentEditor() else { return }
      window.makeFirstResponder(self)
    }
  }

  struct InlineNoteTableCellEditor: NSViewRepresentable {
    let text: String
    let font: NSFont
    let ink: NSColor
    let alignment: NSTextAlignment
    let handle: InlineTableCellFieldHandle
    let cell: InlineNoteTableCell
    let onRefocus: () -> Void
    let onCommit: (String) -> Void
    let onTab: (Bool) -> Void
    let onReturn: () -> Void
    let onEscape: () -> Void
    let onChange: () -> Void

    func makeCoordinator() -> Coordinator {
      Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> InlineTableCellTextField {
      let field = InlineTableCellTextField()
      field.isBordered = false
      field.isBezeled = false
      field.drawsBackground = false
      field.focusRingType = .none
      field.usesSingleLineMode = true
      field.lineBreakMode = .byTruncatingTail
      field.cell?.wraps = false
      field.cell?.isScrollable = true
      field.cell?.truncatesLastVisibleLine = true
      field.delegate = context.coordinator
      field.autoFocus = true
      field.stringValue = text
      field.alignment = alignment
      field.font = font
      field.textColor = ink
      handle.field = field
      handle.cell = cell
      handle.liveText = text
      context.coordinator.field = field
      return field
    }

    func updateNSView(_ field: InlineTableCellTextField, context: Context) {
      let movedCell = context.coordinator.cell != cell
      context.coordinator.parent = self
      context.coordinator.cell = cell
      field.alignment = alignment
      field.font = font
      field.textColor = ink
      handle.cell = cell
      if movedCell {
        field.needsEditingSession = false
        handle.liveText = text
        if let editor = field.currentEditor() as? NSTextView {
          editor.string = text
          editor.selectedRange = NSRange(location: 0, length: text.utf16.count)
        } else {
          field.stringValue = text
        }
      } else if field.currentEditor() == nil, field.stringValue != text {
        field.stringValue = text
      }
      if movedCell, field.currentEditor() == nil {
        context.coordinator.focusIfNeeded(force: true)
      } else {
        context.coordinator.focusIfNeeded()
      }
    }

    static func dismantleNSView(_ field: InlineTableCellTextField, coordinator: Coordinator) {
      field.delegate = nil
      if coordinator.handle.field === field { coordinator.handle.field = nil }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
      var parent: InlineNoteTableCellEditor
      var cell: InlineNoteTableCell?
      weak var field: InlineTableCellTextField?
      private var hasFocused = false
      private var isEnding = false

      init(parent: InlineNoteTableCellEditor) {
        self.parent = parent
      }

      var handle: InlineTableCellFieldHandle { parent.handle }

      func focusIfNeeded(force: Bool = false) {
        guard force || !hasFocused, let field else { return }
        hasFocused = true
        attemptFocus(field, attempts: 12)
      }

      private func attemptFocus(_ field: InlineTableCellTextField, attempts: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { [weak self, weak field] in
          guard let self, let field else { return }
          guard field.superview != nil, let window = field.window else {
            if attempts > 0 {
              self.attemptFocus(field, attempts: attempts - 1)
            } else {
              self.hasFocused = false
            }
            return
          }
          if let editor = field.currentEditor() as? NSTextView,
            editor === window.firstResponder
          {
            return
          }
          window.makeFirstResponder(field)
          if let editor = field.currentEditor() as? NSTextView {
            editor.selectedRange = NSRange(location: 0, length: editor.string.utf16.count)
          }
          field.scrollToVisible(field.bounds)
          if field.currentEditor() == nil, attempts > 0 {
            self.attemptFocus(field, attempts: attempts - 1)
          }
        }
      }

      private func resumeEditingIfNeeded(_ field: InlineTableCellTextField) {
        guard field.needsEditingSession else { return }
        field.needsEditingSession = false
        parent.onRefocus()
        handle.cell = parent.cell
      }

      func controlTextDidChange(_ notification: Notification) {
        guard let field, handle.field === field else { return }
        resumeEditingIfNeeded(field)
        if let editor = notification.userInfo?["NSFieldEditor"] as? NSTextView {
          handle.liveText = editor.string
        }
        parent.onChange()
      }

      func controlTextDidEndEditing(_ notification: Notification) {
        guard !isEnding, let field, handle.field === field else { return }
        let editor = notification.userInfo?["NSFieldEditor"] as? NSTextView
        let text = editor?.string ?? field.stringValue
        if text != parent.text { resumeEditingIfNeeded(field) }
        field.needsEditingSession = true
        isEnding = true
        parent.onCommit(text)
        isEnding = false
      }

      func control(
        _ control: NSControl, textView: NSTextView, doCommandBy selector: Selector
      ) -> Bool {
        guard let field, field === control, handle.field === field else { return false }
        let command: () -> Void
        switch selector {
        case #selector(NSResponder.insertTab(_:)):
          let shift = NSApp.currentEvent?.modifierFlags.contains(.shift) ?? false
          command = { self.parent.onTab(!shift) }
        case #selector(NSResponder.insertBacktab(_:)):
          command = { self.parent.onTab(false) }
        case #selector(NSResponder.insertNewline(_:)),
          #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
          command = parent.onReturn
        case #selector(NSResponder.cancelOperation(_:)):
          command = parent.onEscape
        default:
          return false
        }
        resumeEditingIfNeeded(field)
        handle.liveText = textView.string
        command()
        return true
      }
    }
  }
#endif
