#if os(macOS)
  import AppKit
  import FleckCore

  enum NoteWebLinkProjection {
    static func links(in note: Note, pageRange: NSRange? = nil) -> [AgentNoteWebLink] {
      guard let rtf = note.richTextRTF,
        let snapshot = try? NoteRichTextCodec.decode(rtf),
        snapshot.string.utf16.elementsEqual(note.body.utf16)
      else { return [] }

      let body = note.body as NSString
      let fullRange = NSRange(location: 0, length: body.length)
      let page = pageRange ?? fullRange
      guard page.length > 0, page.location >= 0, NSMaxRange(page) <= body.length
      else { return [] }

      var links: [AgentNoteWebLink] = []
      snapshot.enumerateAttribute(.link, in: page) { value, range, _ in
        guard let destination = EditorWebLink.url(from: value), range.length > 0 else { return }
        var fullLink = NSRange()
        _ = snapshot.attribute(.link, at: range.location, longestEffectiveRange: &fullLink, in: fullRange)
        var cursor = fullLink.location
        while cursor < NSMaxRange(fullLink) {
          var lineEnd = 0
          var textEnd = 0
          body.getLineStart(nil, end: &lineEnd, contentsEnd: &textEnd, for: NSRange(location: cursor, length: 0))
          let end = min(textEnd, NSMaxRange(fullLink))
          if cursor >= page.location, end <= NSMaxRange(page), end > cursor {
            let segment = NSRange(location: cursor, length: end - cursor)
            links.append(AgentNoteWebLink(
              title: body.substring(with: segment), destination: destination.absoluteString,
              utf16Start: cursor - page.location, utf16Length: segment.length
            ))
          }
          guard lineEnd > cursor else { break }
          cursor = lineEnd
        }
      }
      return links
    }

    static func markdown(_ note: Note) -> String {
      let links = links(in: note)
      guard !links.isEmpty else { return note.body }
      let body = note.body as NSString
      var cursor = 0
      var output = ""
      for link in links {
        let end = link.utf16Start + link.utf16Length
        guard EditorWebLink.validatedURL(link.title)?.absoluteString != link.destination,
          !isMarkdownDestination(in: body, start: link.utf16Start, end: end)
        else { continue }
        output += body.substring(with: NSRange(location: cursor, length: link.utf16Start - cursor))
        let title = escape(link.title, characters: #"&*<>[\]_`~"#)
        let destination = escape(link.destination, characters: "&\\")
        output += "[\(title)](<\(destination)>)"
        cursor = end
      }
      output += body.substring(from: cursor)
      return output
    }

    private static func isMarkdownDestination(in body: NSString, start: Int, end: Int) -> Bool {
      if start >= 2, end < body.length,
        body.substring(with: NSRange(location: start - 2, length: 2)) == "](",
        body.character(at: end) == 41
      { return true }
      return start >= 3 && end + 1 < body.length
        && body.substring(with: NSRange(location: start - 3, length: 3)) == "](<"
        && body.substring(with: NSRange(location: end, length: 2)) == ">)"
    }

    private static func escape(_ value: String, characters: String) -> String {
      let escaped = Set(characters.unicodeScalars)
      var output = ""
      for scalar in value.unicodeScalars {
        if escaped.contains(scalar) { output.append("\\") }
        output.unicodeScalars.append(scalar)
      }
      return output
    }
  }
#endif
