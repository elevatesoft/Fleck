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
    var onAttach: (() -> Void)?
    var needsEditingSession = false
    private let editingHistory = UndoManager()

    override var undoManager: UndoManager? { editingHistory }

    override func textDidEndEditing(_ notification: Notification) {
      editingHistory.removeAllActions()
      super.textDidEndEditing(notification)
    }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      if window != nil { onAttach?() }
    }
  }

  struct InlineNoteTableCellEditor: NSViewRepresentable {
    let text: String
    let font: NSFont
    let ink: NSColor
    let alignment: NSTextAlignment
    let handle: InlineTableCellFieldHandle
    let cell: InlineNoteTableCell
    let isActive: () -> Bool
    let onRefocus: () -> Bool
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
      field.stringValue = text
      field.alignment = alignment
      field.font = font
      field.textColor = ink
      field.setAccessibilityIdentifier("\(cell.accessibilityIdentifier).editor")
      handle.field = field
      handle.cell = cell
      handle.liveText = text
      context.coordinator.field = field
      field.onAttach = { [weak coordinator = context.coordinator] in
        coordinator?.focusIfNeeded(onAttach: true)
      }
      return field
    }

    func updateNSView(_ field: InlineTableCellTextField, context: Context) {
      if context.coordinator.cell != cell, handle.cell == cell {
        context.coordinator.follow(cell)
        field.setAccessibilityIdentifier("\(cell.accessibilityIdentifier).editor")
      }
      let movedCell = context.coordinator.cell != cell
      let previousText = context.coordinator.parent.text
      context.coordinator.parent = self
      if field.alignment != alignment { field.alignment = alignment }
      if field.font != font { field.font = font }
      if field.textColor != ink { field.textColor = ink }
      handle.cell = cell
      if movedCell {
        context.coordinator.moveFocus(to: cell)
        field.needsEditingSession = false
        field.setAccessibilityIdentifier("\(cell.accessibilityIdentifier).editor")
        handle.liveText = text
        if let editor = field.currentEditor() as? NSTextView {
          editor.string = text
          editor.selectedRange = NSRange(location: 0, length: text.utf16.count)
        } else {
          field.stringValue = text
        }
      } else if let editor = field.currentEditor() as? NSTextView {
        if text != previousText, editor.string == previousText {
          editor.string = text
          handle.liveText = text
        }
      } else if field.stringValue != text {
        field.stringValue = text
      }
      context.coordinator.focusIfNeeded()
    }

    static func dismantleNSView(_ field: InlineTableCellTextField, coordinator: Coordinator) {
      field.onAttach = nil
      field.delegate = nil
      if coordinator.handle.field === field { coordinator.handle.field = nil }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
      var parent: InlineNoteTableCellEditor
      private(set) var cell: InlineNoteTableCell
      weak var field: InlineTableCellTextField?
      private var awaitingFocus = true
      private var focusGeneration = 0
      private var isEnding = false

      init(parent: InlineNoteTableCellEditor) {
        self.parent = parent
        cell = parent.cell
      }

      var handle: InlineTableCellFieldHandle { parent.handle }

      func follow(_ cell: InlineNoteTableCell) {
        self.cell = cell
      }

      func moveFocus(to cell: InlineNoteTableCell) {
        self.cell = cell
        focusGeneration += 1
        awaitingFocus = true
      }

      func focusIfNeeded(onAttach: Bool = false) {
        guard awaitingFocus, let field, field.window != nil, field.superview != nil else { return }
        awaitingFocus = false
        let generation = focusGeneration
        if onAttach {
          attemptFocus(generation: generation, retries: 2)
          return
        }
        DispatchQueue.main.async { [weak self] in
          self?.attemptFocus(generation: generation, retries: 2)
        }
      }

      private func attemptFocus(generation: Int, retries: Int) {
        guard generation == focusGeneration, let field, handle.field === field,
          handle.cell == cell, parent.isActive()
        else { return }
        guard field.superview != nil, let window = field.window else {
          awaitingFocus = true
          return
        }
        if let editor = field.currentEditor(), editor === window.firstResponder {
          field.scrollToVisible(field.bounds)
          return
        }
        window.makeFirstResponder(field)
        guard handle.field === field, handle.cell == cell, parent.isActive() else { return }
        if let editor = field.currentEditor() as? NSTextView, editor === window.firstResponder {
          if !editor.hasMarkedText() {
            editor.selectedRange = NSRange(location: 0, length: editor.string.utf16.count)
          }
          field.scrollToVisible(field.bounds)
        } else if retries > 0 {
          let responder = window.firstResponder
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) {
            [weak self, weak window, weak responder] in
            guard let window, window.firstResponder === responder else { return }
            self?.attemptFocus(generation: generation, retries: retries - 1)
          }
        }
      }

      private func resumeEditingIfNeeded(_ field: InlineTableCellTextField) {
        guard field.needsEditingSession, parent.onRefocus() else { return }
        field.needsEditingSession = false
        handle.cell = parent.cell
      }

      func controlTextDidBeginEditing(_ notification: Notification) {
        guard !isEnding, let field, handle.field === field else { return }
        resumeEditingIfNeeded(field)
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
        guard let field, field === control, handle.field === field, !textView.hasMarkedText()
        else { return false }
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
