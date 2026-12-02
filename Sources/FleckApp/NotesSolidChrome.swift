#if os(macOS)
  import AppKit
  import SwiftUI
  import FleckCore

  struct NotesSolidChrome {
    let isActive: Bool
    let increasedContrast: Bool
    let paint: NotesSolidPaint?
    private let accessibleEdge: Color

    init(theme: FleckThemeSnapshot, appearance: FleckChromeAppearance) {
      isActive = appearance == .solid
      increasedContrast = theme.increasedContrast
      paint = appearance == .solid
        ? NotesSolidPaint.resolve(
          family: theme.notesSolidTheme?.rawValue ?? theme.colorTheme.rawValue, appearance: theme.appearance
        )
        : nil
      accessibleEdge = theme.color(.border)
    }

    var outline: Color {
      if let paint { return increasedContrast ? accessibleEdge : paint.outline }
      return color(increasedContrast ? "#888D92" : "#404244")
    }

    var separator: Color {
      increasedContrast ? outline : paint?.separator ?? color("#3B3D40")
    }

    var notesNavigationDivider: Color { increasedContrast ? outline : paint?.outline ?? color("#343638") }

    var toolbarSurface: Color { paint?.toolbarSurface ?? color("#222426") }
    var toolbarOutline: Color { increasedContrast ? outline : paint?.outline ?? color("#303234") }
    var toolbarField: Color { paint?.toolbarField ?? (isActive ? color("#2C2E31") : .clear) }
    var popoverSurface: Color { paint?.popoverSurface ?? color("#282A2D") }
    var popoverOutline: Color { increasedContrast ? outline : paint?.outline ?? color("#484A4D") }
    var popoverSeparator: Color { increasedContrast ? outline : paint?.separator ?? color("#424448") }
    var popoverSelection: Color { paint?.selectionFill ?? color("#3C3E42") }
    var popoverInk: Color { paint?.primaryInk ?? color(increasedContrast ? "#F2F2F0" : "#FAFAF8") }
    var dialogSurface: Color { paint?.popoverSurface ?? color("#202224") }
    var dialogHeader: Color { paint?.toolbarSurface ?? color("#242628") }
    var dialogSeparator: Color { increasedContrast ? outline : paint?.separator ?? color("#333537") }
    var webLinkSurface: Color { paint?.popoverSurface ?? color("#202123") }
    var webLinkField: Color { paint?.toolbarField ?? color("#171819") }
    var webLinkFieldOutline: Color { increasedContrast ? outline : paint?.outline ?? color("#3A3B3C") }
    var webLinkFocusOutline: Color { paint?.focusInk ?? color(increasedContrast ? "#D4D7DA" : "#8D919A") }
    var webLinkButton: Color { paint?.selectionFill ?? color("#37393D") }
    var historySurface: Color { paint?.popoverSurface ?? color("#191B1E") }
    var historyHeader: Color { paint?.toolbarSurface ?? color("#202226") }
    var historyOutline: Color { increasedContrast ? outline : paint?.outline ?? color("#42454A") }
    var historySeparator: Color { increasedContrast ? outline : paint?.separator ?? color("#3B3E43") }
    var historyDone: Color { paint?.selectionFill ?? color("#E1E3E7") }

    func windowEdgePadding(
      horizontal: CGFloat, bottom: CGFloat = 0, after reserve: EdgeInsets
    ) -> EdgeInsets {
      EdgeInsets(
        top: 0,
        leading: max(0, horizontal - reserve.leading),
        bottom: max(0, bottom - reserve.bottom),
        trailing: max(0, horizontal - reserve.trailing)
      )
    }

    private func color(_ hex: String) -> Color {
      Color(nsColor: NSColor(hex: hex)!)
    }
  }

  struct NotesSolidActionStyle: ButtonStyle {
    let width: CGFloat
    let height: CGFloat
    let ink: Color
    var surface: Color = .clear
    var outline: Color = .clear
    var fontSize: CGFloat = 13

    func makeBody(configuration: Configuration) -> some View {
      let shape = RoundedRectangle(cornerRadius: 6)
      configuration.label
        .font(.system(size: fontSize, weight: .medium))
        .foregroundStyle(ink)
        .padding(.horizontal, 8)
        .frame(minWidth: width, minHeight: height)
        .fleckHoverFill(in: shape)
        .background(surface, in: shape)
        .overlay { shape.strokeBorder(outline, lineWidth: 1).allowsHitTesting(false) }
        .opacity(configuration.isPressed ? 0.78 : 1)
        .contentShape(Rectangle())
    }
  }

#endif
