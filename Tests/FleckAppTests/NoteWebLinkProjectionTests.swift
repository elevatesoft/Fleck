import AppKit
import FleckCore
import Testing

@testable import FleckApp

@Test func projectsOnlyMatchingRTFWebLinksIntoMarkdown() throws {
  let attributed = NSMutableAttributedString(string: "Read [café]\nSame body")
  attributed.addAttribute(.link, value: "https://example.com/a_(b)?a=1&b=2", range: NSRange(location: 5, length: 6))
  let note = Note(title: "Sample", body: attributed.string, richTextRTF: try NoteRichTextCodec.encode(attributed))
  #expect(NoteWebLinkProjection.markdown(note) == "Read [\\[café\\]](<https://example.com/a_(b)?a=1\\&b=2>)\nSame body")
  #expect(NoteExport(note: note, format: .plainText).data == Data(note.body.utf8))
  #expect(NoteExport(note: note, format: .richText).data == note.richTextRTF)

  var mismatched = note
  mismatched.body = "Read [cafe\u{301}]\nSame body"
  #expect(NoteWebLinkProjection.markdown(mismatched) == mismatched.body)
  #expect(NoteWebLinkProjection.links(in: mismatched).isEmpty)
  mismatched.richTextRTF = Data("not an RTF document".utf8)
  #expect(NoteWebLinkProjection.links(in: mismatched).isEmpty)
}

@Test func webLinkPageRangesAreUTF16AndIgnoreOtherDestinations() throws {
  let attributed = NSMutableAttributedString(string: "Outside\n🚀 Link\nLocal")
  let body = attributed.string as NSString
  attributed.addAttribute(.link, value: "https://other.example", range: body.range(of: "Outside"))
  attributed.addAttribute(.link, value: "https://example.com", range: body.range(of: "Link"))
  attributed.addAttribute(.link, value: "fleck://note/example", range: body.range(of: "Local"))
  let note = Note(title: "Sample", body: attributed.string, richTextRTF: try NoteRichTextCodec.encode(attributed))

  #expect(NoteWebLinkProjection.links(in: note, pageRange: body.range(of: "🚀 Link")) == [
    AgentNoteWebLink(title: "Link", destination: "https://example.com", utf16Start: 3, utf16Length: 4)
  ])
  #expect(NoteWebLinkProjection.links(in: note, pageRange: body.range(of: "ink")).isEmpty)
  #expect(NoteWebLinkProjection.links(in: note, pageRange: body.range(of: "Local")).isEmpty)
}

@Test func markdownProjectionKeepsExistingDestinationsAndPreservesLineBreaks() throws {
  let address = "https://example.com"
  let attributed = NSMutableAttributedString(string: "[Docs](\(address))\nFirst\nSecond")
  let source = attributed.string as NSString
  for range in [source.range(of: address), source.range(of: "First\nSecond")] {
    attributed.addAttribute(.link, value: address, range: range)
  }
  let note = Note(title: "Sample", body: attributed.string, richTextRTF: try NoteRichTextCodec.encode(attributed))
  #expect(NoteWebLinkProjection.markdown(note) == "[Docs](\(address))\n[First](<\(address)>)\n[Second](<\(address)>)")
  #expect(NoteWebLinkProjection.links(in: note, pageRange: source.range(of: "Second")) == [
    AgentNoteWebLink(title: "Second", destination: address, utf16Start: 0, utf16Length: 6)
  ])
}

@Test func markdownProjectsLinksWithinCompactCellsWithoutWrappingTableSyntax() throws {
  let body = """
    Inventory
    | Location | Site |
    | --- | --- |
    | West | Documentation |
    | East | More information |
    Follow up.
    """
  let attributed = NSMutableAttributedString(string: body)
  let source = body as NSString
  for (text, path) in [
    ("---", "separator"),
    ("Documentation", "docs"),
    ("East | More information", "shared"),
  ] {
    attributed.addAttribute(.link, value: "https://example.com/\(path)", range: source.range(of: text))
  }
  let note = Note(body: body, richTextRTF: try NoteRichTextCodec.encode(attributed))
  let projected = NoteWebLinkProjection.markdown(note)

  #expect(projected == body.replacingOccurrences(
    of: "Documentation", with: "[Documentation](<https://example.com/docs>)"
  ))
  #expect(NoteMarkdownTable.blocks(in: projected).first?.table.rows.count == 2)
  #expect(NoteWebLinkProjection.links(in: note).map(\.title) == ["---", "Documentation", "East | More information"])
}
