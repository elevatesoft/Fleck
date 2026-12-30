import AppKit
import FleckCore
import PDFKit
import Testing

@testable import FleckApp

@Test @MainActor func notePDFPaginatesAndPreservesClickableWebLinks() throws {
  let title = "Sample note"
  let body = "Release documentation\n● Finished\n"
    + (1...140).map { "Paragraph \($0)" }.joined(separator: "\n")
    + "\nEnd of note"
  let attributed = NSMutableAttributedString(string: body)
  let heading = (body as NSString).range(of: "Release documentation")
  attributed.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: 18), range: heading)
  attributed.addAttribute(.link, value: "https://example.com/releases", range: heading)
  let note = Note(title: title, body: body, richTextRTF: try NoteRichTextCodec.encode(attributed))
  let data = try NotePDFExport.data(for: note, layout: .letter, images: nil)
  let doc = try #require(PDFDocument(data: data))
  let first = try #require(doc.page(at: 0))
  let last = try #require(doc.page(at: doc.pageCount - 1))
  #expect(doc.pageCount > 1)
  #expect(first.bounds(for: .mediaBox).size == CGSize(width: 612, height: 792))
  #expect(first.string?.contains(title) == true)
  #expect(first.string?.contains("Finished") == true)
  #expect(last.string?.contains("End of note") == true)
  let link = try #require(first.annotations.first { $0.action is PDFActionURL })
  #expect((link.action as? PDFActionURL)?.url?.absoluteString == "https://example.com/releases")
  #expect(first.bounds(for: .mediaBox).insetBy(dx: 36, dy: 36).contains(link.bounds))
}

@Test @MainActor func notePDFIncludesLocalImageTableCellsAndChart() throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let image = NSImage(size: CGSize(width: 40, height: 28), flipped: false) { bounds in
    NSColor.red.setFill()
    bounds.fill()
    return true
  }
  let file = root.appendingPathComponent("sample.tiff")
  try #require(image.tiffRepresentation).write(to: file)
  let images = InlineNoteImageStore(rootURL: root.appendingPathComponent("attachments"))
  let reference = try images.importImage(at: file).reference
  let chart = NoteTableChartSpec(kind: .bar, title: "Orders", categoryHeader: "Region", valueHeader: "Orders")
  let marker = try #require(chart.markdownMarker())
  let body = "\(reference)\n\n| Region | Orders |\n| --- | ---: |\n| West | 42 |\n\n\(marker)\n"
  let attributed = NSMutableAttributedString(string: body)
  attributed.addAttribute(.link, value: "https://example.com/west", range: (body as NSString).range(of: "West"))
  let note = Note(title: "Sample table", body: body, richTextRTF: try NoteRichTextCodec.encode(attributed))
  let data = try NotePDFExport.data(for: note, layout: .a4, images: images)
  let doc = try #require(PDFDocument(data: data))
  #expect(doc.string?.contains("Region") == true)
  #expect(doc.string?.contains("West") == true)
  #expect(doc.string?.contains("file://") == false)
  #expect(doc.string?.contains(marker) == false)
  let page = try #require(doc.page(at: 0))
  #expect(abs(page.bounds(for: .mediaBox).width - 595.28) < 0.02)
  #expect(page.annotations.contains { ($0.action as? PDFActionURL)?.url?.absoluteString == "https://example.com/west" })
  let pageRef = try #require(page.pageRef)
  let pageDictionary = try #require(pageRef.dictionary)
  var resources: CGPDFDictionaryRef?
  let hasResources = CGPDFDictionaryGetDictionary(pageDictionary, "Resources", &resources)
  try #require(hasResources)
  let resourceDictionary = try #require(resources)
  var objects: CGPDFDictionaryRef?
  let hasObjects = CGPDFDictionaryGetDictionary(resourceDictionary, "XObject", &objects)
  try #require(hasObjects)
  let objectDictionary = try #require(objects)
  #expect(CGPDFDictionaryGetCount(objectDictionary) >= 2)
}

@Test @MainActor func notePDFKeepsOversizedTableContentAndOmitsInternalDestinations() throws {
  let link = NoteLinkFormatter.markdown(label: "Related note", targetNoteID: UUID())
  let missingImage = "![Sample](file:///missing/00000000-0000-0000-0000-000000000099.png)"
  let wideHeaders = (1...64).map { "Column \($0)" }.joined(separator: " | ")
  let line = Array(repeating: "---", count: 64).joined(separator: " | ")
  let longCell = String(repeating: "wrapping words ", count: 250) + "LastTallCell"
  let body = """
    See \(link)

    \(missingImage)

    | \(wideHeaders) |
    | \(line) |

    | Item | Detail |
    | --- | --- |
    | Example | \(longCell) |
    """
  let data = try NotePDFExport.data(for: Note(body: body), layout: .letter, images: nil)
  let doc = try #require(PDFDocument(data: data))
  #expect(doc.string?.contains("Related note") == true)
  #expect(doc.string?.contains("fleck://") == false)
  #expect(doc.string?.contains("Image unavailable") == true)
  #expect(doc.string?.contains("file://") == false)
  #expect(doc.string?.contains("Column 64") == true)
  #expect(doc.string?.contains("LastTallCell") == true)
}

@Test @MainActor func notePDFPreservesWrappedCellsInATableAcrossPageBreaks() throws {
  let detail = String(repeating: "word ", count: 14)
  let rows = (1...60).map { "| Row\($0)X | \(detail)end\($0)X |" }
  let body = (["| Item | Detail |", "| --- | --- |"] + rows).joined(separator: "\n")
  let data = try NotePDFExport.data(for: Note(title: "Inventory", body: body), layout: .letter, images: nil)
  let doc = try #require(PDFDocument(data: data))
  let text = try #require(doc.string)
  #expect(doc.pageCount > 1)
  for index in 1...60 {
    #expect(text.contains("Row\(index)X"))
    #expect(text.contains("end\(index)X"))
  }
}
