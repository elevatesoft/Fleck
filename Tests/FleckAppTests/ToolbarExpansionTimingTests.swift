import AppKit
import FleckCore
import Foundation
import Testing

@testable import FleckApp

/// Opt-in timing for the toolbar expansion commands on a long synthetic note.
/// Run with FLECK_TOOLBAR_PERF=1. Prints median and worst per operation in milliseconds.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["FLECK_TOOLBAR_PERF"] == "1"))
@MainActor
struct ToolbarExpansionTimingTests {
  private static let paragraphs = 4_000

  private func makeEditor() -> (NSWindow, ListAwareTextView, EditorCommands) {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 720, height: 900),
      styleMask: [.titled], backing: .buffered, defer: false
    )
    window.isReleasedWhenClosed = false
    let scroll = NSScrollView(frame: window.contentView?.bounds ?? .zero)
    let textView = ListAwareTextView(frame: scroll.bounds)
    textView.isEditable = true
    textView.isSelectable = true
    textView.allowsUndo = true
    textView.isRichText = true
    scroll.documentView = textView
    window.contentView = scroll
    let commands = EditorCommands()
    commands.configureBodyDefaults(family: ".AppleSystemUIFont", size: 16)
    commands.textView = textView
    let body = NSMutableAttributedString()
    let attributes = EditorTypography.defaultAttributes(family: ".AppleSystemUIFont", size: 16)
    for index in 0..<Self.paragraphs {
      let line = index % 40 == 0
        ? "Section \(index / 40)\n"
        : "Paragraph \(index) carries a realistic sentence with several words, a comma, and a full stop.\n"
      body.append(NSAttributedString(string: line, attributes: attributes))
    }
    textView.textStorage?.setAttributedString(body)
    let ns = textView.string as NSString
    var location = 0
    var index = 0
    while location < ns.length {
      let range = ns.paragraphRange(for: NSRange(location: location, length: 0))
      if index % 40 == 0 {
        textView.setSelectedRange(NSRange(location: range.location, length: 0))
        _ = commands.applyTextStyle(index % 80 == 0 ? .heading1 : .heading4)
      }
      location = NSMaxRange(range)
      index += 1
    }
    textView.layoutManager?.ensureLayout(for: textView.textContainer!)
    return (window, textView, commands)
  }

  private func measure(_ name: String, runs: Int = 25, _ body: () -> Void) -> Double {
    measure(name, runs: runs, flushing: nil, body)
  }

  /// Times the command through to a drawn frame: layout of the visible rect and a display pass.
  private func measure(
    _ name: String, runs: Int = 25, flushing textView: NSTextView?, _ body: () -> Void
  ) -> Double {
    var samples: [Double] = []
    for _ in 0..<runs {
      let start = DispatchTime.now().uptimeNanoseconds
      body()
      if let textView, let container = textView.textContainer {
        textView.layoutManager?.ensureLayout(forBoundingRect: textView.visibleRect, in: container)
        textView.window?.displayIfNeeded()
      }
      samples.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
    }
    let p95 = samples.sorted()[min(samples.count - 1, Int(Double(samples.count) * 0.95))]
    print("TOOLBAR_P95 \(name) p95=\(String(format: "%.3f", p95))ms")
    let first = samples.first ?? 0
    let rest = Array(samples.dropFirst()).sorted()
    samples.sort()
    let median = samples[samples.count / 2]
    let worst = samples.last ?? 0
    let worstAfterFirst = rest.last ?? 0
    print("TOOLBAR_TIMING \(name) median=\(String(format: "%.3f", median))ms worst=\(String(format: "%.3f", worst))ms first=\(String(format: "%.3f", first))ms worstAfterFirst=\(String(format: "%.3f", worstAfterFirst))ms")
    return worst
  }

  @Test func timings() throws {
    let (window, textView, commands) = makeEditor()
    defer { closeEditorTestWindow(window) }
    let length = (textView.string as NSString).length
    var caret = 200
    _ = measure("selectionChange.caret", runs: 200) {
      caret = (caret + 997) % (length - 1)
      textView.setSelectedRange(NSRange(location: caret, length: 0))
      commands.refreshFormattingState()
    }
    _ = measure("selectionChange.paragraphRange", runs: 200) {
      caret = (caret + 997) % (length - 400)
      textView.setSelectedRange(NSRange(location: caret, length: 300))
      commands.refreshFormattingState()
    }
    _ = measure("wordCount.note") { _ = commands.wordCount() }
    _ = measure("documentOutline") { _ = commands.documentOutline() }
    _ = measure("nextFootnoteNumber") { _ = EditorCommands.nextFootnoteNumber(in: textView.string) }
    _ = measure("baseline.typeReturn+undo", runs: 15) {
      textView.setSelectedRange(NSRange(location: 500, length: 0))
      textView.insertText("\n", replacementRange: textView.selectedRange())
      textView.undoManager?.undo()
    }
    _ = measure("baseline.typeCharacter+undo", runs: 15) {
      textView.setSelectedRange(NSRange(location: 500, length: 0))
      textView.insertText("x", replacementRange: textView.selectedRange())
      textView.undoManager?.undo()
    }
    _ = measure("insertDivider+undo", runs: 15) {
      textView.setSelectedRange(NSRange(location: 500, length: 0))
      _ = commands.insertDivider()
      textView.undoManager?.undo()
    }
    _ = measure("insertDateTime+undo", runs: 15) {
      textView.setSelectedRange(NSRange(location: 500, length: 0))
      _ = commands.insertDateTime(.date)
      textView.undoManager?.undo()
    }
    _ = measure("baseline.editThenJumpToEnd", runs: 15) {
      textView.setSelectedRange(NSRange(location: 500, length: 0))
      textView.insertText("x", replacementRange: textView.selectedRange())
      textView.undoManager?.undo()
      let end = NSRange(location: (textView.string as NSString).length, length: 0)
      textView.setSelectedRange(end)
      textView.scrollRangeToVisible(end)
    }
    _ = measure("insertFootnote+undo", runs: 15) {
      textView.setSelectedRange(NSRange(location: 500, length: 0))
      _ = commands.insertFootnote()
      textView.undoManager?.undo()
    }
    _ = measure("toggleInlineCode+undo", runs: 15) {
      textView.setSelectedRange(NSRange(location: 500, length: 20))
      _ = commands.toggleInlineCode()
      textView.undoManager?.undo()
    }
    _ = measure("sortLines20+undo", runs: 15) {
      textView.setSelectedRange(NSRange(location: 2_000, length: 1_800))
      _ = commands.sortSelectedLines(descending: true)
      textView.undoManager?.undo()
    }
    _ = measure("menuState.characterSpacing", runs: 200) { _ = commands.currentCharacterSpacing }
  }

  /// Visible-response timings on a realistic long note: mixed headings, lists and prose,
  /// with each sample including visible-rect layout and a display pass.
  @Test func visibleTimings() throws {
    let (window, textView, commands) = makeEditor()
    defer { closeEditorTestWindow(window) }
    let storage = try #require(textView.textStorage)
    let ns = { textView.string as NSString }
    textView.setSelectedRange(NSRange(location: 0, length: 0))
    textView.scrollRangeToVisible(NSRange(location: 0, length: 0))
    window.displayIfNeeded()
    _ = measure("visible.warmEdit", runs: 3, flushing: textView) {
      textView.insertText("\n", replacementRange: textView.selectedRange())
      textView.undoManager?.undo()
    }
    var caret = 300
    _ = measure("visible.keystroke+state", runs: 200, flushing: textView) {
      textView.setSelectedRange(NSRange(location: caret, length: 0))
      textView.insertText("a", replacementRange: textView.selectedRange())
      commands.refreshFormattingState()
      caret += 1
    }
    _ = measure("visible.arrowMove+state", runs: 200, flushing: textView) {
      caret = max(1, (caret + 37) % 3_000)
      textView.setSelectedRange(NSRange(location: caret, length: 0))
      commands.refreshFormattingState()
    }
    _ = measure("visible.wordCount", runs: 50, flushing: textView) { _ = commands.wordCount() }
    _ = measure("visible.outline", runs: 50, flushing: textView) { _ = commands.documentOutline() }
    #expect(!commands.documentOutline().isEmpty)
    _ = measure("visible.outlineReveal", runs: 30, flushing: textView) {
      let entries = commands.documentOutline()
      guard !entries.isEmpty else { return }
      commands.revealOutlineEntry(entries[entries.count / 2])
      commands.revealOutlineEntry(entries[0])
    }
    let commandsToRepeat: [(String, () -> Bool)] = [
      ("divider", { commands.insertDivider() }),
      ("codeBlock", { commands.insertCodeBlock() }),
      ("callout", { commands.insertCallout(.note) }),
      ("mathInline", { commands.insertMath(.inline) }),
      ("dateTime", { commands.insertDateTime(.dateAndTime) }),
      ("tag", { commands.insertTag() }),
      ("footnote", { commands.insertFootnote() }),
    ]
    for (name, run) in commandsToRepeat {
      textView.setSelectedRange(NSRange(location: 400, length: 0))
      textView.scrollRangeToVisible(textView.selectedRange())
      _ = measure("visible.repeat.\(name)", runs: 30, flushing: textView) {
        _ = run()
        if name == "footnote" {
          textView.setSelectedRange(NSRange(location: 400, length: 0))
          textView.scrollRangeToVisible(textView.selectedRange())
        }
      }
      for _ in 0..<30 { textView.undoManager?.undo() }
    }
    _ = measure("visible.inlineCode", runs: 30, flushing: textView) {
      textView.setSelectedRange(NSRange(location: 600, length: 24))
      _ = commands.toggleInlineCode()
    }
    _ = measure("visible.sortLines", runs: 20, flushing: textView) {
      textView.setSelectedRange(NSRange(location: 2_000, length: 1_800))
      _ = commands.sortSelectedLines(descending: true)
      textView.undoManager?.undo()
    }
    #expect(storage.length == ns().length)
  }
}
