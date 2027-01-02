import AppKit
import FleckCore
import PDFKit
import Testing

@testable import FleckApp

@Test(arguments: [false, true]) @MainActor
func notePDFTableBorderAndSpacing(a4: Bool) throws {
  let detail = String(repeating: "word ", count: 14)
  let fixtures = [
    ("narrow", "| Sample | Count |\n| --- | ---: |\n| Quartz | 12 |\n| Birch | 7 |"),
    ("wide", "| Item | Description | Bin | Count | Price | Total |\n| --- | --- | --- | ---: | ---: | ---: |\n| Quartz | Cut stone | A | 12 | 2 | 24 |"),
    ("paginated", (["| Item | Detail |", "| --- | --- |"] +
      (1...60).map { "| Row\($0)X | \(detail)end\($0)X |" }).joined(separator: "\n")),
    ("heading", "| Sample | Count |\n| --- | ---: |\n| Quartz | 12 |"),
  ]
  for (name, table) in fixtures {
    let preceding = name == "heading" ? "Inventory heading" : "The synthetic inventory follows."
    let body = "\(preceding)\n\(table)\nEnd of inventory."
    let rich = NSMutableAttributedString(string: body)
    if name == "heading" {
      rich.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: 21), range: (body as NSString).range(of: preceding))
    }
    let note = Note(title: "PDF table fixture", body: body, richTextRTF: try NoteRichTextCodec.encode(rich))
    let pdf = try PDFDocument(data: NotePDFExport.data(for: note, layout: a4 ? .a4 : .letter, images: nil))
    let document = try #require(pdf)
    #expect((document.pageCount > 1) == (name == "paginated"), "\(name)")
    #expect(document.string?.contains("End of inventory.") == true, "\(name)")
    for index in 0..<document.pageCount {
      let page = try #require(document.page(at: index))
      let pageRef = try #require(page.pageRef)
      let size = page.bounds(for: .mediaBox).size
      let scale = 2
      let left = 36 * scale
      let right = Int((size.width - 36) * Double(scale))
      let width = Int(ceil(size.width * Double(scale)))
      let height = Int(ceil(size.height * Double(scale)))
      let bitmap = try #require(CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      ))
      bitmap.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
      bitmap.drawPDFPage(pageRef)
      if let path = ProcessInfo.processInfo.environment["FLECK_PDF_TABLE_EVIDENCE"] {
        let image = try #require(bitmap.makeImage())
        let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: path).appendingPathComponent("\(a4 ? "a4" : "letter")-\(name)-\(index + 1).png"))
      }
      let pixels = try #require(bitmap.data).assumingMemoryBound(to: UInt8.self)
      func isInk(_ x: Int, _ y: Int) -> Bool { pixels[y * bitmap.bytesPerRow + x * 4] < 220 }
      let rules = (left..<(height - left)).filter { y in
        stride(from: left + 12, to: right - 20, by: 8).allSatisfy { isInk($0, y) }
      }
      let top = try #require(rules.first, "\(name), page \(index + 1)")
      let bottom = try #require(rules.last)
      let sides = (right - 20..<right).contains { x in
        (top...bottom).filter { isInk(x, $0) }.count * 10 >= (bottom - top + 1) * 9
      }
      #expect(sides, "Right border missing on \(name), page \(index + 1)")
      if index == 0 {
        let above = try #require((left..<top).last { y in (left..<right).contains { isInk($0, y) } })
        #expect(top - above >= 12, "Table touches preceding text in \(name)")
      }
    }
  }
}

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
  let images = InlineNoteImageStore(rootURL: root.appendingPathComponent("attachments", isDirectory: true))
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
  let text = doc.string ?? ""
  #expect(!text.contains("Image unavailable"))
  #expect(!text.contains("Chart unavailable"))
  let width = Int(page.bounds(for: .mediaBox).width)
  let height = Int(page.bounds(for: .mediaBox).height)
  var pixels = [UInt8](repeating: 255, count: width * height * 4)
  let colorSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
  try pixels.withUnsafeMutableBytes { bytes in
    let context = try #require(CGContext(
      data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
      space: colorSpace,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    context.drawPDFPage(pageRef)
  }
  func pixel(_ x: Int, _ y: Int) -> ArraySlice<UInt8> {
    let start = (y * width + x) * 4
    return pixels[start..<start + 3]
  }
  var redPixels = 0
  var darkRuns = [Int](repeating: 0, count: height)
  var barHeight = 0
  for x in 0..<width - 10 {
    var run = 0
    for y in 0..<height {
      let color = Array(pixel(x, y))
      if color[0] > 200, color[1] < 80, color[2] < 80 { redPixels += 1 }
      darkRuns[y] = color.allSatisfy { $0 < 90 } ? darkRuns[y] + 1 : 0
      run = darkRuns[y] >= 10 ? run + 1 : 0
      barHeight = max(barHeight, run)
    }
  }
  #expect(redPixels > 500, "Expected the note image on page 1 of \(doc.pageCount)")
  #expect(barHeight >= 40, "Expected the filled chart bar on page 1 of \(doc.pageCount)")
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
