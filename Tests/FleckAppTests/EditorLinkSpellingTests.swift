import AppKit
import FleckCore
import Testing

@testable import FleckApp

@Test @MainActor func editorSpellingMarksExcludeNoteAndWebLinks() throws {
  let noteID = UUID()
  let source = "plain \(NoteLinkFormatter.markdown(label: "Qznotelink", targetNoteID: noteID)) Qzweblink tail"
  let editor = ListAwareTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 150))
  let storage = try #require(editor.textStorage)
  let layout = try #require(editor.layoutManager)
  let text = source as NSString
  let note = try #require(NoteLinkParser.links(in: source).first)
  let web = text.range(of: "Qzweblink")
  storage.setAttributedString(NSAttributedString(string: source))
  storage.addAttribute(.link, value: try #require(URL(string: "https://example.com")), range: web)
  editor.refreshNoteLinks(accentColorHex: "#809AC9", liveNoteIDs: [noteID], ensuringLayout: false)
  let spelling = NSAttributedString.SpellingState.spelling.rawValue
  let grammar = NSAttributedString.SpellingState.grammar.rawValue
  let fullRange = NSRange(location: 0, length: text.length)

  func state(at location: Int) -> Int {
    layout.temporaryAttribute(.spellingState, atCharacterIndex: location, effectiveRange: nil)
      as? Int ?? 0
  }

  editor.setSpellingState(spelling | grammar, range: fullRange)
  #expect(state(at: 0) == spelling | grammar)
  #expect(state(at: note.labelRange.location) == grammar)
  #expect(state(at: note.destinationRange.location) == grammar)
  #expect(state(at: web.location) == grammar)
  #expect(state(at: text.range(of: "tail").location) == spelling | grammar)

  editor.setSpellingState(0, range: fullRange)
  #expect(state(at: 0) == 0)
  #expect(state(at: web.location) == 0)
}
