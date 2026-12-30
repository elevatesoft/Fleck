#if os(macOS)
  import AppKit
  import FleckCore
  import SwiftUI

  struct NotesPaperIcon: View {
    enum Glyph {
      case highlighter, bullets, numbers, checklist, overflow
      case search, plus, chevron, options, sliders, backlinks, pin, bell, newFolder
      case bold, italic, underline, strikethrough
      case folder, inbox, folderTrash, editorTrash, undo, redo, palette, fontDisclosure
      case microphone, toolsDocument, toolsReplace
      case webLink, noteLink, embedNote, insertTable, editTable, tableChart
      case image, attachment, divider, codeBlock, callout, math, footnote, dateTime, tag, emoji
      case find, replace, findNext, findPrevious, wordCount, outline

      var size: CGFloat {
        switch self {
        case .search, .plus, .chevron, .options, .sliders, .backlinks, .pin, .bell, .newFolder: 18
        case .folder, .inbox, .folderTrash: 18
        case .editorTrash, .undo, .redo, .palette, .microphone: 17
        case .fontDisclosure: 10
        case .toolsDocument, .toolsReplace: 15
        case .highlighter, .bullets, .numbers, .checklist, .overflow, .bold, .italic, .underline, .strikethrough: 17
        case .webLink, .noteLink, .embedNote, .insertTable, .editTable, .tableChart: 17
        case .image, .attachment, .divider, .codeBlock, .callout, .math, .footnote, .dateTime, .tag, .emoji: 17
        case .find, .replace, .findNext, .findPrevious, .wordCount, .outline: 17
        }
      }

      var viewBox: CGFloat { self == .bell ? 20 : 24 }
      var strokeWidth: CGFloat { self == .bell ? 1.3 : 2 }
      var ink: String { "#C4C7CA" }

      var outline: Path {
        var path = Path()
        func move(_ x: CGFloat, _ y: CGFloat) { path.move(to: CGPoint(x: x, y: y)) }
        func line(_ x: CGFloat, _ y: CGFloat) { path.addLine(to: CGPoint(x: x, y: y)) }
        func line(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat) {
          move(x1, y1)
          line(x2, y2)
        }
        func curve(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat, _ x: CGFloat, _ y: CGFloat) {
          path.addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: x1, y: y1), control2: CGPoint(x: x2, y: y2))
        }
        func circle(_ x: CGFloat, _ y: CGFloat, radius: CGFloat) {
          path.addEllipse(in: CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius))
        }
        func rect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, radius: CGFloat) {
          path.addRoundedRect(
            in: CGRect(x: x, y: y, width: width, height: height),
            cornerSize: CGSize(width: radius, height: radius)
          )
        }
        func polyline(_ points: (CGFloat, CGFloat)...) {
          guard let first = points.first else { return }
          move(first.0, first.1)
          for point in points.dropFirst() { line(point.0, point.1) }
        }
        func note() {
          move(13.5, 3)
          line(6.75, 3)
          arc(2.25, 4.5, 5.25, clockwise: false)
          line(4.5, 18.75)
          arc(2.25, 6.75, 21, clockwise: false)
          line(17.25, 21)
          arc(2.25, 19.5, 18.75, clockwise: false)
          line(19.5, 9)
          path.closeSubpath()
          polyline((13.5, 3), (13.5, 9), (19.5, 9))
        }
        func findLens() {
          circle(9, 9, radius: 5.25)
          line(12.75, 12.75, 14.7, 14.7)
        }
        // The editable Paper SVGs use short, circular endpoint arcs. Preserve their
        // centerlines instead of substituting a similarly named symbol font.
        func arc(_ radius: CGFloat, _ x: CGFloat, _ y: CGFloat, clockwise: Bool) {
          guard let start = path.currentPoint else { return }
          let dx = (x - start.x) / 2
          let dy = (y - start.y) / 2
          let distance = dx * dx + dy * dy
          guard distance > 0 else { return }
          let correctedRadius = max(radius, sqrt(distance))
          let factor = sqrt(max(0, correctedRadius * correctedRadius - distance) / distance)
            * (clockwise ? 1 : -1)
          let cx = (start.x + x) / 2 - dy * factor
          let cy = (start.y + y) / 2 + dx * factor
          let angle = atan2(start.y - cy, start.x - cx)
          let span = 2 * asin(min(1, sqrt(distance) / correctedRadius))
          path.addRelativeArc(
            center: CGPoint(x: cx, y: cy), radius: correctedRadius,
            startAngle: .radians(Double(angle)), delta: .radians(Double(clockwise ? span : -span))
          )
        }
        switch self {
        case .folder, .newFolder:
          if self == .newFolder {
            line(12, 10, 12, 16)
            line(9, 13, 15, 13)
          }
          move(20, 20)
          arc(2, 22, 18, clockwise: false)
          line(22, 8)
          arc(2, 20, 6, clockwise: false)
          line(12.1, 6)
          arc(2, 10.41, 5.1, clockwise: true)
          line(9.6, 3.9)
          arc(2, 7.93, 3, clockwise: false)
          line(4, 3)
          arc(2, 2, 5, clockwise: false)
          line(2, 18)
          arc(2, 4, 20, clockwise: false)
          path.closeSubpath()
        case .inbox:
          move(22, 12)
          line(16, 12)
          line(14, 15)
          line(10, 15)
          line(8, 12)
          line(2, 12)
          move(5.45, 5.11)
          line(2, 12)
          line(2, 18)
          arc(2, 4, 20, clockwise: false)
          line(20, 20)
          arc(2, 22, 18, clockwise: false)
          line(22, 12)
          line(18.55, 5.11)
          arc(2, 16.76, 4, clockwise: false)
          line(7.24, 4)
          arc(2, 5.45, 5.11, clockwise: false)
          path.closeSubpath()
        case .folderTrash, .editorTrash:
          line(3, 6, 21, 6)
          move(19, 6)
          line(19, 20)
          curve(19, 21, 18, 22, 17, 22)
          line(7, 22)
          curve(6, 22, 5, 21, 5, 20)
          line(5, 6)
          move(8, 6)
          line(8, 4)
          curve(8, 3, 9, 2, 10, 2)
          line(14, 2)
          curve(15, 2, 16, 3, 16, 4)
          line(16, 6)
          line(10, 11, 10, 17)
          line(14, 11, 14, 17)
        case .undo, .redo:
          move(9, 14)
          line(4, 9)
          line(9, 4)
          move(4, 9)
          line(14.5, 9)
          arc(5.5, 20, 14.5, clockwise: true)
          arc(5.5, 14.5, 20, clockwise: true)
          line(11, 20)
          if self == .redo {
            path = path.applying(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: 24, ty: 0))
          }
        case .palette:
          circle(13.5, 6.5, radius: 0.5)
          circle(17.5, 10.5, radius: 0.5)
          circle(8.5, 7.5, radius: 0.5)
          circle(6.5, 12.5, radius: 0.5)
          move(12, 2)
          curve(6.5, 2, 2, 6.5, 2, 12)
          curve(2, 17.5, 6.5, 22, 12, 22)
          curve(12.926, 22, 13.648, 21.254, 13.648, 20.312)
          curve(13.648, 19.875, 13.468, 19.477, 13.211, 19.187)
          curve(12.921, 18.898, 12.773, 18.535, 12.773, 18.062)
          arc(1.64, 14.441, 16.394, clockwise: true)
          line(16.437, 16.394)
          curve(19.488, 16.394, 21.992, 13.891, 21.992, 10.84)
          curve(21.965, 6.012, 17.461, 2, 12, 2)
          path.closeSubpath()
        case .fontDisclosure:
          move(6, 9)
          line(12, 15)
          line(18, 9)
        case .toolsDocument:
          move(15, 2)
          line(6, 2)
          arc(2, 4, 4, clockwise: false)
          line(4, 20)
          arc(2, 6, 22, clockwise: false)
          line(18, 22)
          arc(2, 20, 20, clockwise: false)
          line(20, 7)
          path.closeSubpath()
          move(14, 2)
          line(14, 6)
          arc(2, 16, 8, clockwise: false)
          line(20, 8)
          line(10, 9, 8, 9)
          line(16, 13, 8, 13)
          line(16, 17, 8, 17)
        case .toolsReplace:
          move(21, 16)
          line(17, 20)
          line(13, 16)
          line(17, 20, 17, 4)
          move(3, 8)
          line(7, 4)
          line(11, 8)
          line(7, 4, 7, 20)
        case .microphone:
          move(12, 2)
          arc(3, 9, 5, clockwise: false)
          line(9, 12)
          arc(3, 15, 12, clockwise: false)
          line(15, 5)
          arc(3, 12, 2, clockwise: false)
          path.closeSubpath()
          move(19, 10)
          line(19, 12)
          arc(7, 5, 12, clockwise: true)
          line(5, 10)
          line(12, 19, 12, 22)
        case .bold: // Paper 7A2-0.
          move(6, 12)
          line(15, 12)
          arc(4, 15, 20, clockwise: true)
          line(7, 20)
          arc(1, 6, 19, clockwise: true)
          line(6, 5)
          arc(1, 7, 4, clockwise: true)
          line(14, 4)
          arc(4, 14, 12, clockwise: true)
        case .italic: // Paper 7A6-0.
          line(19, 4, 10, 4)
          line(14, 20, 5, 20)
          line(15, 4, 9, 20)
        case .underline: // Paper 7AC-0.
          move(6, 4)
          line(6, 10)
          arc(6, 18, 10, clockwise: false)
          line(18, 4)
          line(4, 20, 20, 20)
        case .strikethrough: // Paper 7AH-0.
          move(16, 4)
          line(9, 4)
          arc(3, 6.17, 8, clockwise: false)
          move(14, 12)
          arc(4, 14, 20, clockwise: true)
          line(6, 20)
          line(4, 12, 20, 12)
        case .bell: // Paper 76Y-0.
          move(5, 8)
          arc(5, 15, 8, clockwise: true)
          line(15, 12)
          line(17, 14)
          line(3, 14)
          line(5, 12)
          path.closeSubpath()
          line(8, 17, 12, 17)
        case .backlinks: // Paper 772-0.
          move(10, 13)
          arc(5, 17.54, 13.54, clockwise: false)
          line(20.54, 10.54)
          arc(5, 13.47, 3.47, clockwise: false)
          line(11.75, 5.18)
          move(14, 11)
          arc(5, 6.46, 10.46, clockwise: false)
          line(3.46, 13.46)
          arc(5, 10.53, 20.53, clockwise: false)
          line(12.24, 18.82)
        case .pin: // Paper 77H-0, the unpinned trigger only.
          line(12, 17, 12, 22)
          move(9, 10.76)
          arc(2, 7.89, 12.55, clockwise: true)
          line(6.11, 13.45)
          arc(2, 5, 15.24, clockwise: false)
          line(5, 16)
          arc(1, 6, 17, clockwise: false)
          line(18, 17)
          arc(1, 19, 16, clockwise: false)
          line(19, 15.24)
          arc(2, 17.89, 13.45, clockwise: false)
          line(16.11, 12.55)
          arc(2, 15, 10.76, clockwise: true)
          line(15, 7)
          arc(1, 16, 6, clockwise: true)
          arc(2, 16, 2, clockwise: false)
          line(8, 2)
          arc(2, 8, 6, clockwise: false)
          arc(1, 9, 7, clockwise: true)
          path.closeSubpath()
        case .highlighter:
          move(9, 11)
          line(3, 17)
          line(3, 20)
          line(12, 20)
          line(15, 17)
          move(22, 12)
          line(17.4, 16.6)
          curve(16.622, 17.362, 15.378, 17.362, 14.6, 16.6)
          line(9.4, 11.4)
          curve(8.638, 10.622, 8.638, 9.378, 9.4, 8.6)
          line(14, 4)
        case .bullets:
          for y: CGFloat in [6, 12, 18] {
            line(3, y, 3.01, y)
            line(8, y, 21, y)
          }
        case .numbers:
          for y: CGFloat in [6, 12, 18] { line(10, y, 21, y) }
          line(4, 10, 6, 10)
          move(4, 6)
          line(5, 6)
          line(5, 10)
          move(6, 18)
          line(4, 18)
          curve(4, 17, 6, 16, 6, 15)
          curve(6, 14, 5, 13.5, 4, 14)
        case .checklist:
          for y: CGFloat in [7, 17] {
            move(3, y)
            line(5, y + 2)
            line(9, y - 2)
          }
          for y: CGFloat in [6, 12, 18] { line(13, y, 21, y) }
        case .overflow:
          for x: CGFloat in [5, 12, 19] { circle(x, 12, radius: 1) }
        case .search:
          circle(11, 11, radius: 8)
          line(21, 21, 16.7, 16.7)
        case .plus:
          line(5, 12, 19, 12)
          line(12, 5, 12, 19)
        case .chevron:
          move(18, 15)
          line(12, 9)
          line(6, 15)
        case .options:
          circle(12, 12, radius: 10)
          for x: CGFloat in [7, 12, 17] { line(x, 12, x + 0.01, 12) }
        // Paper "Wrench tool icons" (Pa4): 16 pt drawings at 1.4 pt, scaled to this 24 pt grid.
        case .webLink:
          line(9.9, 14.1, 14.1, 9.9)
          move(11.1, 7.2)
          line(12.45, 5.85)
          arc(4.05, 18.15, 11.55, clockwise: true)
          line(16.8, 12.9)
          move(12.9, 16.8)
          line(11.55, 18.15)
          arc(4.05, 5.85, 12.45, clockwise: true)
          line(7.2, 11.1)
        case .noteLink:
          note()
          line(9, 16.8, 14.1, 11.7)
          polyline((9.9, 11.7), (14.1, 11.7), (14.1, 15.9))
        case .embedNote:
          note()
          rect(8.4, 12.6, 7.2, 5.1, radius: 1.2)
        case .insertTable:
          rect(3.75, 4.5, 16.5, 15, radius: 2.25)
          line(3.75, 9.75, 20.25, 9.75)
          line(3.75, 14.625, 20.25, 14.625)
          line(9.75, 9.75, 9.75, 19.5)
        case .editTable:
          rect(3, 3.75, 13.5, 12, radius: 1.95)
          line(3, 8.25, 16.5, 8.25)
          line(8.25, 8.25, 8.25, 15.75)
          move(14.4, 20.7)
          line(15, 18)
          line(19.5, 13.5)
          arc(1.5, 21.6, 15.6, clockwise: true)
          line(17.1, 20.1)
          path.closeSubpath()
        case .tableChart:
          line(3.75, 20.25, 20.25, 20.25)
          line(7.125, 16.5, 7.125, 12.75)
          line(12, 16.5, 12, 6.75)
          line(16.875, 16.5, 16.875, 9.75)
        case .image:
          rect(3, 4.5, 18, 15, radius: 2.25)
          circle(8.4, 9.6, radius: 0.5)
          polyline((3.75, 17.25), (8.55, 12.45), (12.75, 16.65), (15.15, 14.25), (20.25, 18.9))
        case .attachment:
          move(18.9, 11.4)
          line(11.55, 18.75)
          arc(4.2, 5.55, 12.75, clockwise: true)
          line(13.65, 4.65)
          arc(2.85, 17.7, 8.7, clockwise: true)
          line(9.75, 16.5)
          arc(1.35, 7.8, 14.55, clockwise: true)
          line(14.85, 7.5)
        case .divider:
          line(3.75, 12, 20.25, 12)
          polyline((8.25, 7.5), (12, 3.75), (15.75, 7.5))
          polyline((15.75, 16.5), (12, 20.25), (8.25, 16.5))
        case .codeBlock:
          rect(3, 4.5, 18, 15, radius: 3)
          polyline((9.3, 9.6), (6.9, 12), (9.3, 14.4))
          polyline((14.7, 9.6), (17.1, 12), (14.7, 14.4))
          line(12.9, 8.7, 11.1, 15.3)
        case .callout:
          move(5.25, 4.2)
          line(18.75, 4.2)
          arc(2.25, 21, 6.45, clockwise: true)
          line(21, 15.3)
          arc(2.25, 18.75, 17.55, clockwise: true)
          line(10.8, 17.55)
          line(6.6, 21)
          line(6.6, 17.55)
          line(5.25, 17.55)
          arc(2.25, 3, 15.3, clockwise: true)
          line(3, 6.45)
          arc(2.25, 5.25, 4.2, clockwise: true)
          path.closeSubpath()
          line(12, 7.95, 12, 11.85)
          line(12, 14.85, 12, 14.86)
        case .math:
          polyline((18, 5.25), (6.75, 5.25), (12.9, 12), (6.75, 18.75), (18, 18.75))
        case .footnote:
          line(3.75, 9.75, 13.5, 9.75)
          line(3.75, 14.625, 17.25, 14.625)
          line(3.75, 19.5, 12.75, 19.5)
          polyline((17.1, 4.65), (19.2, 3.3), (19.2, 9.75))
        case .dateTime:
          rect(3.75, 5.25, 16.5, 15, radius: 2.25)
          line(3.75, 10.2, 20.25, 10.2)
          line(8.25, 3, 8.25, 7.2)
          line(15.75, 3, 15.75, 7.2)
          for x: CGFloat in [8.25, 12, 15.75] { circle(x, 14.1, radius: 0.5) }
          circle(8.25, 17.4, radius: 0.5)
        case .tag:
          line(9.6, 3.75, 7.5, 20.25)
          line(16.5, 3.75, 14.4, 20.25)
          line(4.5, 9, 20.25, 9)
          line(3.75, 15, 19.5, 15)
        case .emoji:
          circle(12, 12, radius: 8.7)
          move(8.55, 14.1)
          arc(4.05, 15.45, 14.1, clockwise: false)
          circle(9, 9.9, radius: 0.5)
          circle(15, 9.9, radius: 0.5)
        case .find:
          circle(10.5, 10.5, radius: 6.45)
          line(15.3, 15.3, 20.25, 20.25)
        case .replace:
          line(3.75, 8.25, 19.5, 8.25)
          polyline((15.75, 4.5), (19.5, 8.25), (15.75, 12))
          line(20.25, 15.75, 4.5, 15.75)
          polyline((8.25, 12), (4.5, 15.75), (8.25, 19.5))
        case .findNext:
          findLens()
          line(18.75, 12.75, 18.75, 20.25)
          polyline((15.75, 17.25), (18.75, 20.25), (21.75, 17.25))
        case .findPrevious:
          findLens()
          line(18.75, 20.25, 18.75, 12.75)
          polyline((15.75, 15.75), (18.75, 12.75), (21.75, 15.75))
        case .wordCount:
          line(3.75, 5.25, 20.25, 5.25)
          line(3.75, 10.5, 20.25, 10.5)
          line(3.75, 15.75, 9.75, 15.75)
          for x: CGFloat in [14.25, 16.875, 19.5] { line(x, 14.25, x, 20.25) }
          line(12.9, 19.2, 20.85, 15.3)
        case .outline:
          line(3.75, 4.5, 14.25, 4.5)
          line(6, 6.9, 6, 18)
          line(6, 12, 9.3, 12)
          line(6, 18, 9.3, 18)
          line(12.3, 12, 20.25, 12)
          line(12.3, 18, 20.25, 18)
        case .sliders:
          line(21, 4, 14, 4)
          line(10, 4, 3, 4)
          line(21, 12, 12, 12)
          line(8, 12, 3, 12)
          line(21, 20, 16, 20)
          line(12, 20, 3, 20)
          line(14, 2, 14, 6)
          line(8, 10, 8, 14)
          line(16, 18, 16, 22)
        }
        return path
      }
    }

    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.notesIconSurface) private var surface
    @Environment(\.fleckChromeAppearance) private var appearance
    @Environment(\.usesPinnedNotesHeaderPaint) private var usesPinnedHeaderPaint
    @Environment(\.pinnedNotesHeaderHighlighted) private var pinnedHeaderHighlighted
    let glyph: Glyph
    var highlightInk: Color? = nil
    var drawSize: CGFloat? = nil
    var strokeInk: Color? = nil

    static func ink(
      theme: FleckThemeSnapshot, appearance: FleckChromeAppearance, surface: NotesIconSurface
    ) -> Color {
      let chrome = NotesSolidChrome(theme: theme, appearance: appearance)
      return ink(theme: theme, chrome: chrome, custom: chrome.customIconInk(on: surface))
    }

    private static func ink(theme: FleckThemeSnapshot, chrome: NotesSolidChrome, custom: NSColor?) -> Color {
      if let custom { return Color(nsColor: custom) }
      guard chrome.paint != nil else {
        return Color(nsColor: NSColor(hex: theme.increasedContrast ? "#F2F2F0" : Glyph.bold.ink)!)
      }
      return theme.increasedContrast ? theme.color(.textPrimary) : glyphInk(theme)
    }

    static func glyphInk(_ theme: FleckThemeSnapshot) -> Color {
      let secondary = theme.nsColor(.textSecondary)
      return Color(nsColor: secondary.blended(withFraction: 0.35, of: theme.nsColor(.textPrimary)) ?? secondary)
    }

    static func crispLineWidth(_ width: CGFloat) -> CGFloat {
      (width * 2).rounded(.up) / 2
    }

    var body: some View {
      let size = drawSize ?? glyph.size
      let scale = size / glyph.viewBox
      let transform = CGAffineTransform(scaleX: scale, y: scale)
      let outline = glyph.outline.applying(transform)
      let chrome = NotesSolidChrome(theme: theme, appearance: appearance)
      let customInk = chrome.customIconInk(on: surface)
      let referenceInk = Color(nsColor: NSColor(hex: "#F2F2F0")!)
      let ink = usesPinnedHeaderPaint && !theme.increasedContrast
        ? pinnedHeaderHighlighted ? PinnedNotesHeaderPaint.brightInk : PinnedNotesHeaderPaint.ink
        : Self.ink(theme: theme, chrome: chrome, custom: customInk)
      let lineWidth = glyph.strokeWidth * scale
      let stroke = StrokeStyle(
        lineWidth: usesPinnedHeaderPaint ? lineWidth : Self.crispLineWidth(lineWidth),
        lineCap: glyph == .bell && !usesPinnedHeaderPaint ? .butt : .round,
        lineJoin: glyph == .bell && !usesPinnedHeaderPaint ? .miter : .round
      )
      ZStack {
        if let highlightInk {
          Path { path in
            path.move(to: CGPoint(x: 9, y: 11))
            path.addLine(to: CGPoint(x: 3, y: 17))
            path.addLine(to: CGPoint(x: 3, y: 20))
            path.addLine(to: CGPoint(x: 12, y: 20))
            path.addLine(to: CGPoint(x: 15, y: 17))
            path.closeSubpath()
          }
          .applying(transform)
          .fill(highlightInk)
        }
        outline
          .stroke(strokeInk ?? ink, style: stroke)
          .overlay {
            if glyph == .options && !theme.increasedContrast && chrome.paint == nil && !usesPinnedHeaderPaint && customInk == nil {
              outline.stroke(referenceInk, style: stroke)
                .mask { Rectangle().frame(width: 14 * scale, height: 4 * scale) }
            }
          }
      }
      .frame(width: size, height: size)
      .accessibilityHidden(true)
    }
  }

  enum NotesIconSurface: Sendable {
    case canvas, toolbar, toolbarField, popover
  }

  private struct NotesIconSurfaceKey: EnvironmentKey {
    static let defaultValue = NotesIconSurface.canvas
  }

  extension EnvironmentValues {
    var notesIconSurface: NotesIconSurface {
      get { self[NotesIconSurfaceKey.self] }
      set { self[NotesIconSurfaceKey.self] = newValue }
    }
  }
#endif
