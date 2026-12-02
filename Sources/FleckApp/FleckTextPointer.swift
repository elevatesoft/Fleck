#if os(macOS)
  import AppKit
  import SwiftUI

  extension View {
    func fleckEditableTextPointer() -> some View {
      modifier(FleckEditableTextPointer())
    }
  }

  private struct FleckEditableTextPointer: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
      if #available(macOS 15.0, *) {
        content.pointerStyle(isEnabled ? .horizontalText : nil)
      } else {
        content.background {
          if isEnabled { TextCursorRegion().accessibilityHidden(true) }
        }
      }
    }

    private struct TextCursorRegion: NSViewRepresentable {
      func makeNSView(context: Context) -> CursorView { CursorView() }
      func updateNSView(_ view: CursorView, context: Context) {}

      final class CursorView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func resetCursorRects() {
          let rect = bounds.intersection(visibleRect)
          if !rect.isEmpty { addCursorRect(rect, cursor: .iBeam) }
        }
      }
    }
  }

  class FleckNativeSearchField: NSSearchField {
    private var textCursorArea: NSTrackingArea?

    override func updateTrackingAreas() {
      super.updateTrackingAreas()
      updateTextCursorArea()
    }

    override func textDidChange(_ notification: Notification) {
      super.textDidChange(notification)
      updateTextCursorArea()
    }

    override var stringValue: String {
      didSet { updateTextCursorArea() }
    }

    private func updateTextCursorArea() {
      guard let searchCell = cell as? NSSearchFieldCell else { return }
      let rect = searchCell.searchTextRect(forBounds: bounds).intersection(visibleRect)
      if let textCursorArea, textCursorArea.rect == rect { return }
      if let textCursorArea { removeTrackingArea(textCursorArea) }
      textCursorArea = nil
      guard !rect.isEmpty else { return }
      let area = NSTrackingArea(
        rect: rect, options: [.activeInKeyWindow, .cursorUpdate, .mouseEnteredAndExited],
        owner: self, userInfo: nil
      )
      textCursorArea = area
      addTrackingArea(area)
    }

    override func cursorUpdate(with event: NSEvent) {
      guard event.trackingArea === textCursorArea, isEditable, isEnabled else {
        super.cursorUpdate(with: event)
        return
      }
      NSCursor.iBeam.set()
    }

    override func mouseEntered(with event: NSEvent) {
      super.mouseEntered(with: event)
      if event.trackingArea === textCursorArea, isEditable, isEnabled { NSCursor.iBeam.set() }
    }
  }
#endif
