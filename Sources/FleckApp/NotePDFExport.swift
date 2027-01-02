#if os(macOS)
  import AppKit
  import FleckCore
  import FleckNext
  import SwiftUI

  @MainActor
  enum NotePDFExport {
    static func paperLayout(for size: CGSize) -> PDFPageLayout {
      let width = min(size.width, size.height)
      let height = max(size.width, size.height)
      func distance(_ layout: PDFPageLayout) -> CGFloat {
        abs(layout.pageRect.width - width) + abs(layout.pageRect.height - height)
      }
      return distance(.a4) < distance(.letter) ? .a4 : .letter
    }

    static func data(for note: Note, layout: PDFPageLayout, images: InlineNoteImageStore?) throws -> Data {
      let content = layout.contentRect
      let storage = NSTextStorage(attributedString: printContent(note, size: content.size, images: images))
      let manager = NSLayoutManager()
      storage.addLayoutManager(manager)

      let pdf = NSMutableData()
      var page = layout.pageRect
      guard let consumer = CGDataConsumer(data: pdf as CFMutableData),
        let context = CGContext(consumer: consumer, mediaBox: &page, [
          kCGPDFContextTitle as String: note.displayTitle,
        ] as CFDictionary)
      else { throw CocoaError(.fileWriteUnknown) }
      try writePages(storage, manager: manager, page: page, content: content, context: context)
      return pdf as Data
    }

    private static func writePages(
      _ storage: NSTextStorage, manager: NSLayoutManager, page: CGRect, content: CGRect, context: CGContext
    ) throws {
      defer { context.closePDF() }
      let total = manager.numberOfGlyphs
      var next = 0
      repeat {
        let container = NSTextContainer(size: content.size)
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        let glyphs = manager.glyphRange(for: container)
        guard total == 0 || (glyphs.location == next && glyphs.length > 0) else {
          throw CocoaError(.fileWriteUnknown)
        }
        context.beginPDFPage(nil)
        context.setFillColor(NSColor.white.cgColor)
        context.fill(page)
        context.saveGState()
        context.clip(to: content)
        context.translateBy(x: content.minX, y: content.maxY)
        context.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        manager.drawBackground(forGlyphRange: glyphs, at: .zero)
        manager.drawGlyphs(forGlyphRange: glyphs, at: .zero)
        NSGraphicsContext.restoreGraphicsState()
        context.restoreGState()
        annotateLinks(storage, manager: manager, container: container, glyphs: glyphs, content: content, context: context)
        context.endPDFPage()
        next = NSMaxRange(glyphs)
      } while next < total
    }

    private static func annotateLinks(
      _ storage: NSTextStorage, manager: NSLayoutManager, container: NSTextContainer,
      glyphs: NSRange, content: CGRect, context: CGContext
    ) {
      guard glyphs.length > 0 else { return }
      let characters = manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
      storage.enumerateAttribute(.link, in: characters) { value, range, _ in
        guard let url = EditorWebLink.url(from: value) else { return }
        let linked = NSIntersectionRange(glyphs, manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil))
        guard linked.length > 0 else { return }
        manager.enumerateLineFragments(forGlyphRange: linked) { _, _, _, line, _ in
          let bounds = manager.boundingRect(forGlyphRange: NSIntersectionRange(line, linked), in: container)
          let rect = CGRect(
            x: bounds.minX + content.minX, y: content.maxY - bounds.maxY,
            width: bounds.width, height: bounds.height
          ).intersection(content)
          if !rect.isEmpty { context.setURL(url as CFURL, for: rect) }
        }
      }
    }

    private static func printContent(_ note: Note, size: CGSize, images: InlineNoteImageStore?) -> NSAttributedString {
      let snapshot = note.richTextRTF.flatMap { try? NoteRichTextCodec.decode($0) }
      let source = snapshot.flatMap { $0.string.utf16.elementsEqual(note.body.utf16) ? $0 : nil }
        ?? NSAttributedString(string: note.body)
      let body = NSMutableAttributedString(attributedString: source)
      let range = NSRange(location: 0, length: body.length)
      body.addAttribute(.foregroundColor, value: NSColor.black, range: range)
      body.removeAttribute(.backgroundColor, range: range)
      body.removeAttribute(.underlineColor, range: range)
      body.removeAttribute(.strikethroughColor, range: range)
      body.removeAttribute(.strokeColor, range: range)
      body.removeAttribute(.shadow, range: range)
      body.enumerateAttribute(.font, in: range) { value, run, _ in
        if value == nil { body.addAttribute(.font, value: NSFont.systemFont(ofSize: 12), range: run) }
      }
      body.enumerateAttribute(.link, in: range) { value, run, _ in
        if EditorWebLink.url(from: value) != nil {
          body.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: run)
        } else if value != nil {
          body.removeAttribute(.link, range: run)
        }
      }

      let markdown = note.body as NSString
      for block in NoteMarkdownTable.blocks(in: note.body).reversed() {
        if let range = block.chartRange {
          let chart = block.chart.flatMap { chartAttachment(for: block.table, spec: $0, size: size) }
            ?? NSAttributedString(string: "Chart unavailable", attributes: [.font: NSFont.systemFont(ofSize: 11)])
          body.replaceCharacters(in: range, with: chart)
        }
        let source = body.attributedSubstring(from: block.sourceRange)
        body.replaceCharacters(in: block.sourceRange, with: printableTable(block.table, source: source, size: size))
        let start = block.sourceRange.location
        if start > 0 {
          let preceding = markdown.lineRange(for: NSRange(location: start - 1, length: 0))
          if !markdown.substring(with: preceding).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            body.insert(NSAttributedString(string: "\n", attributes: [
              .font: NSFont.systemFont(ofSize: 6), .paragraphStyle: NSParagraphStyle.default,
            ]), at: start)
          }
        }
      }
      for link in NoteLinkParser.links(in: body.string).reversed() {
        var attributes = body.attributes(at: link.labelRange.location, effectiveRange: nil)
        attributes.removeValue(forKey: .link)
        body.replaceCharacters(in: link.range, with: NSAttributedString(string: link.label, attributes: attributes))
      }
      for match in InlineNoteImageReference.matches(in: body.string).reversed() {
        let reference = body.attributedSubstring(from: match.range)
        var attributes = reference.attributes(at: 0, effectiveRange: nil)
        attributes.removeValue(forKey: .link)
        let replacement = images?.projectedAttachment(for: reference)
          ?? NSAttributedString(string: "Image unavailable", attributes: attributes)
        body.replaceCharacters(in: match.range, with: replacement)
      }
      body.enumerateAttribute(.attachment, in: NSRange(location: 0, length: body.length)) { value, run, _ in
        guard let attachment = value as? InlineNoteImageAttachment, let image = attachment.image else { return }
        let sourceSize = attachment.displayTransform?.rotatedSize ?? attachment.originalPixelSize
        let limit = attachment.displayTransform == nil ? 320 : size.height - 36
        guard let replacement = imageAttachment(image, naturalSize: sourceSize, pageSize: size, heightLimit: limit)
        else { return }
        body.addAttribute(.attachment, value: replacement, range: run)
      }

      guard !note.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        return body.length > 0 ? body : NSAttributedString(string: "Untitled")
      }
      let content = NSMutableAttributedString(string: note.title + "\n\n", attributes: [
        .font: NSFont.systemFont(ofSize: 21, weight: .semibold),
        .foregroundColor: NSColor.black,
      ])
      content.append(body)
      return content
    }

    private static func printableTable(
      _ model: NoteMarkdownTable, source: NSAttributedString, size: CGSize
    ) -> NSAttributedString {
      let text = NSMutableAttributedString()
      let table = NSTextTable()
      table.numberOfColumns = model.headers.count
      table.layoutAlgorithm = .fixedLayoutAlgorithm
      table.collapsesBorders = true
      let widthPerColumn = size.width / CGFloat(table.numberOfColumns)
      let cellWidth = max(1, floor((size.width - 1) / CGFloat(table.numberOfColumns)) - 9)
      let raw = source.string as NSString
      var lineStart = 0
      let rows = ([model.headers] + model.rows).enumerated().map { row, cells in
        if row == 1 {
          raw.getLineStart(nil, end: &lineStart, contentsEnd: nil, for: NSRange(location: lineStart, length: 0))
        }
        var end = 0
        var contentsEnd = 0
        raw.getLineStart(nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: lineStart, length: 0))
        var start = lineStart
        lineStart = end
        return cells.map { cell -> NSMutableAttributedString in
          let range = cell.isEmpty ? NSRange(location: NSNotFound, length: 0) : raw.range(
            of: cell, options: .literal, range: NSRange(location: start, length: contentsEnd - start)
          )
          let content: NSMutableAttributedString
          if range.location != NSNotFound {
            content = NSMutableAttributedString(attributedString: source.attributedSubstring(from: range))
            start = NSMaxRange(range)
          } else {
            content = NSMutableAttributedString(string: cell)
          }
          let whole = NSRange(location: 0, length: content.length)
          let body = NSFont.systemFont(ofSize: 10, weight: row == 0 ? .semibold : .regular)
          content.removeAttribute(.paragraphStyle, range: whole)
          content.enumerateAttribute(.font, in: whole) { value, span, _ in
            let font = (value as? NSFont).map { NSFontManager.shared.convert($0, toSize: 10) } ?? body
            let cellFont = row == 0 ? NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) : font
            content.addAttribute(.font, value: cellFont, range: span)
          }
          content.append(NSAttributedString(string: "\n", attributes: [.font: body]))
          return content
        }
      }
      let fits = widthPerColumn >= 30 && InlineNoteImageReference.matches(in: source.string).isEmpty && rows.allSatisfy { row in
        row.allSatisfy {
          $0.boundingRect(
            with: CGSize(width: cellWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
          ).height < size.height - 42
        }
      }
      for (row, cells) in rows.enumerated() {
        for (column, cell) in cells.enumerated() {
          guard fits else {
            if row > 0 {
              text.append(NSAttributedString(string: model.headers[column] + ": ", attributes: [
                .font: NSFont.systemFont(ofSize: 10, weight: .semibold),
              ]))
            }
            text.append(cell)
            continue
          }
          let block = NSTextTableBlock(table: table, startingRow: row, rowSpan: 1, startingColumn: column, columnSpan: 1)
          block.setValue(cellWidth, type: .absoluteValueType, for: .width)
          block.setWidth(4, type: .absoluteValueType, for: .padding)
          block.setWidth(0.5, type: .absoluteValueType, for: .border)
          block.setBorderColor(NSColor(white: 0.72, alpha: 1))
          if row == 0 { block.backgroundColor = NSColor(white: 0.93, alpha: 1) }
          let style = NSMutableParagraphStyle()
          style.textBlocks = [block]
          switch model.alignments[column] {
          case .none, .leading: style.alignment = .left
          case .center: style.alignment = .center
          case .trailing: style.alignment = .right
          }
          cell.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: cell.length))
          text.append(cell)
        }
        if !fits {
          text.append(NSAttributedString(string: "\n"))
        }
      }
      return text
    }

    private static func chartAttachment(for table: NoteMarkdownTable, spec: NoteTableChartSpec, size: CGSize) -> NSAttributedString? {
      guard case .success(let data) = spec.data(in: table) else { return nil }
      var inkSpec = spec
      inkSpec.palette = .ink
      let width = size.width
      let theme = FleckThemeSnapshot.resolve(
        colorTheme: .monochrome, mode: .light, systemAppearance: .light,
        reduceTransparency: true, increasedContrast: true
      )
      let view = VStack(alignment: .leading, spacing: 10) {
        Text(inkSpec.title.isEmpty ? inkSpec.kind.title : inkSpec.title)
          .font(.system(size: 12, weight: .semibold))
          .foregroundStyle(.black)
        if inkSpec.showsLegend, inkSpec.kind != .donut, data.series.count > 1 {
          NoteChartLegend(
            names: data.series.map(\.name),
            colors: NoteChartPlot.colors(palette: .ink, count: data.series.count, ink: .black, signal: .black),
            lineSeries: inkSpec.kind == .line || inkSpec.kind == .area
          )
        }
        NoteChartPlot(model: .init(spec: inkSpec, data: data, table: table), height: 180, plotWidth: width)
      }
      .frame(width: width, alignment: .leading)
      .environment(\.fleckThemeSnapshot, theme)
      .environment(\.colorScheme, .light)
      let renderer = ImageRenderer(content: view)
      renderer.scale = 2
      guard let image = renderer.nsImage,
        let attachment = imageAttachment(image, naturalSize: image.size, pageSize: size)
      else { return nil }
      return NSAttributedString(attachment: attachment)
    }

    private static func imageAttachment(
      _ source: NSImage, naturalSize: CGSize, pageSize: CGSize, heightLimit: CGFloat? = nil
    ) -> NSTextAttachment? {
      guard naturalSize.width > 0, naturalSize.height > 0,
        naturalSize.width.isFinite, naturalSize.height.isFinite,
        let image = source.copy() as? NSImage
      else { return nil }
      let scale = min(1, pageSize.width / naturalSize.width, (heightLimit ?? pageSize.height - 36) / naturalSize.height)
      image.size = CGSize(width: naturalSize.width * scale, height: naturalSize.height * scale)
      let attachment = NSTextAttachment(data: nil, ofType: nil)
      attachment.attachmentCell = NSTextAttachmentCell(imageCell: image)
      return attachment
    }
  }
#endif
