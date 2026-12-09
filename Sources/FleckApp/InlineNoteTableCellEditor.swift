#if os(macOS)
  import AppKit
  import SwiftUI

  @MainActor
  final class InlineTableCellFieldHandle {
    weak var field: InlineTableCellTextField?
    var cell: InlineNoteTableCell?
    var liveText = ""
    var editingCell: InlineNoteTableCell?
    var isCommitting = false

    var currentText: String {
      if let editor = field?.currentEditor() as? NSTextView { return editor.string }
      return field?.stringValue ?? liveText
    }

    func relinquish() {
      cell = nil
      liveText = ""
      editingCell = nil
      field = nil
    }
  }

  final class InlineTableCellTextField: NSTextField {
    var autoFocus = false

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
    let onCommit: (String) -> Void
    let onTab: (Bool) -> Void
    let onReturn: () -> Void
    let onEscape: () -> Void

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
      context.coordinator.parent = self
      field.alignment = alignment
      field.font = font
      field.textColor = ink
      if field.currentEditor() == nil, field.stringValue != text {
        field.stringValue = text
      }
      handle.cell = cell
      context.coordinator.focusIfNeeded()
    }

    static func dismantleNSView(_ field: InlineTableCellTextField, coordinator: Coordinator) {
      field.delegate = nil
      if coordinator.handle.field === field { coordinator.handle.field = nil }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
      var parent: InlineNoteTableCellEditor
      weak var field: InlineTableCellTextField?
      private var hasFocused = false
      private var isEnding = false

      init(parent: InlineNoteTableCellEditor) {
        self.parent = parent
      }

      var handle: InlineTableCellFieldHandle { parent.handle }

      func focusIfNeeded() {
        guard !hasFocused, let field else { return }
        hasFocused = true
        attemptFocus(field, attempts: 12)
      }

      private func attemptFocus(_ field: InlineTableCellTextField, attempts: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { [weak self, weak field] in
          guard let self, let field, field.superview != nil else { return }
          guard let window = field.window else {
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

      func controlTextDidChange(_ notification: Notification) {
        if let editor = notification.userInfo?["NSFieldEditor"] as? NSTextView {
          handle.liveText = editor.string
        }
      }

      func controlTextDidBeginEditing(_ notification: Notification) {
        handle.editingCell = parent.cell
      }

      func controlTextDidEndEditing(_ notification: Notification) {
        guard !isEnding, handle.editingCell == parent.cell else { return }
        let editor = notification.userInfo?["NSFieldEditor"] as? NSTextView
        let text = editor?.string ?? field?.stringValue ?? handle.liveText
        handle.editingCell = nil
        isEnding = true
        parent.onCommit(text)
        isEnding = false
      }

      func control(
        _ control: NSControl, textView: NSTextView, doCommandBy selector: Selector
      ) -> Bool {
        handle.liveText = textView.string
        switch selector {
        case #selector(NSResponder.insertTab(_:)):
          let shift = NSApp.currentEvent?.modifierFlags.contains(.shift) ?? false
          parent.onTab(!shift)
          return true
        case #selector(NSResponder.insertBacktab(_:)):
          parent.onTab(false)
          return true
        case #selector(NSResponder.insertNewline(_:)),
          #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
          parent.onReturn()
          return true
        case #selector(NSResponder.cancelOperation(_:)):
          parent.onEscape()
          return true
        default:
          return false
        }
      }
    }
  }
#endif
