#if os(macOS)
  import AppKit
  import SwiftUI
  import FleckCore

  struct NotesSolidChrome {
    let isActive = true
    let increasedContrast: Bool
    let paint: NotesSolidPaint?
    private let accessibleEdge: Color
    private let theme: FleckThemeSnapshot

    init(theme: FleckThemeSnapshot, appearance: FleckChromeAppearance) {
      self.theme = theme
      increasedContrast = theme.increasedContrast
      paint = NotesSolidPaint.resolve(
        family: theme.notesSolidTheme?.rawValue ?? theme.colorTheme.rawValue, appearance: theme.appearance
      )
      accessibleEdge = theme.color(.border)
    }

    var outline: Color {
      if let border = custom(.border) { return border }
      if let paint { return increasedContrast ? accessibleEdge : paint.outline }
      return color(increasedContrast ? "#888D92" : "#404244")
    }

    var separator: Color { custom(.border) ?? (increasedContrast ? outline : paint?.separator ?? color("#3B3D40")) }
    var notesNavigationDivider: Color { custom(.border) ?? (increasedContrast ? outline : paint?.outline ?? color("#343638")) }
    var toolbarSurface: Color { custom(.sidebar) ?? paint?.toolbarSurface ?? color("#222426") }
    var toolbarOutline: Color { custom(.border) ?? (increasedContrast ? outline : paint?.outline ?? color("#303234")) }
    var toolbarField: Color { custom(.raised) ?? paint?.toolbarField ?? (isActive ? color("#2C2E31") : .clear) }
    var toolbarFieldInk: Color {
      guard hasCustomColors([.raised, .textPrimary]) else { return theme.color(.textPrimary) }
      return Color(nsColor: readableInk(.textPrimary, on: toolbarField))
    }
    var popoverSurface: Color { custom(.raised) ?? custom(.card) ?? paint?.popoverSurface ?? color("#282A2D") }
    var popoverOutline: Color { custom(.border) ?? (increasedContrast ? outline : paint?.outline ?? color("#484A4D")) }
    var popoverSeparator: Color { custom(.border) ?? (increasedContrast ? outline : paint?.separator ?? color("#424448")) }
    var popoverSelection: Color { custom(.selectionFill) ?? paint?.selectionFill ?? color("#3C3E42") }
    var needsCustomPopoverInk: Bool {
      hasCustomColors([.raised, .card, .textPrimary, .textSecondary, .caption])
    }
    var popoverInk: Color {
      needsCustomPopoverInk ? Color(nsColor: readableInk(.textPrimary, on: popoverSurface))
        : paint?.primaryInk ?? color(increasedContrast ? "#F2F2F0" : "#FAFAF8")
    }
    var dialogSurface: Color { custom(.card) ?? paint?.popoverSurface ?? color("#202224") }
    var dialogSeparator: Color { custom(.border) ?? (increasedContrast ? outline : paint?.separator ?? color("#333537")) }
    var webLinkSurface: Color { custom(.card) ?? paint?.popoverSurface ?? color("#202123") }
    var webLinkField: Color { custom(.raised) ?? paint?.toolbarField ?? color("#171819") }
    var webLinkFieldOutline: Color { custom(.border) ?? (increasedContrast ? outline : paint?.outline ?? color("#3A3B3C")) }
    var webLinkFocusOutline: Color { custom(.focusRing) ?? paint?.focusInk ?? color(increasedContrast ? "#D4D7DA" : "#8D919A") }
    var webLinkButton: Color { custom(.selectionFill) ?? paint?.selectionFill ?? color("#37393D") }
    var historySurface: Color { paint?.popoverSurface ?? color("#191B1E") }
    var historyHeader: Color { paint?.toolbarSurface ?? color("#202226") }
    var historyOutline: Color { increasedContrast ? outline : paint?.outline ?? color("#42454A") }
    var historySeparator: Color { increasedContrast ? outline : paint?.separator ?? color("#3B3E43") }
    var historyDone: Color { paint?.selectionFill ?? color("#E1E3E7") }

    func hasCustomColors(_ roles: Set<FleckThemeColor>) -> Bool {
      !theme.customColorRoles.isDisjoint(with: roles)
    }

    func customColorsMatch(_ other: Self?) -> Bool {
      guard let other else { return theme.customColorRoles.isEmpty }
      return theme.customColorRoles == other.theme.customColorRoles
        && (theme.customColorRoles.isEmpty || theme.palette == other.theme.palette)
    }

    func customIconInk(on surface: NotesIconSurface) -> NSColor? {
      guard !theme.customColorRoles.isEmpty else { return nil }
      let paper: Color
      let surfaceRoles: Set<FleckThemeColor>
      switch surface {
      case .canvas:
        paper = theme.color(.editorOpaque)
        surfaceRoles = [.editorOpaque]
      case .toolbar:
        paper = toolbarSurface
        surfaceRoles = [.sidebar]
      case .toolbarField:
        paper = toolbarField
        surfaceRoles = [.raised]
      case .popover:
        paper = popoverSurface
        surfaceRoles = [.raised, .card]
      }
      guard hasCustomColors(surfaceRoles.union([.textPrimary, .textSecondary])) else { return nil }
      return readableInk(.textSecondary, on: paper)
    }

    var customSelectedIconInk: Color? {
      guard hasCustomColors([.selectionFill, .selectionText]) else { return nil }
      return Color(nsColor: readableInk(.selectionText, on: theme.color(.selectionFill)))
    }

    func readableInk(_ role: FleckThemeColor, on surface: Color) -> NSColor {
      FleckColorContrast.accessibleForeground(
        theme.nsColor(role), against: NSColor(surface), minimumContrast: increasedContrast ? 7 : 4.5
      )
    }

    func readablePopoverTheme(_ snapshot: FleckThemeSnapshot) -> FleckThemeSnapshot {
      guard needsCustomPopoverInk else { return snapshot }
      var adjusted = snapshot
      var colors: [FleckThemeColor: String] = [:]
      let inkRoles: [FleckThemeColor] = [.textPrimary, .textSecondary, .caption]
      for role in inkRoles {
        colors[role] = FleckColorHex.hex(from: readableInk(role, on: popoverSurface))
      }
      adjusted.palette = snapshot.palette.replacing(colors)
      return adjusted
    }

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

    func custom(_ role: FleckThemeColor) -> Color? {
      theme.customColorRoles.contains(role) ? theme.color(role) : nil
    }
  }

  struct NotesSolidActionStyle: ButtonStyle {
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    let width: CGFloat
    let height: CGFloat
    let ink: Color
    var surface: Color = .clear
    var prominent = false
    var outline: Color = .clear
    var fontSize: CGFloat = 13

    static func prominentColors(
      ink: NSColor, fill: NSColor, pressed: Bool, hovered: Bool, increasedContrast: Bool
    ) -> (ink: NSColor, fill: NSColor) {
      let foreground = FleckColorContrast.accessibleForeground(ink, against: fill)
      let feedback = pressed ? 0.22 : hovered ? (increasedContrast ? 0.18 : 0.08) : 0
      guard feedback > 0 else { return (foreground, fill) }
      let shade: NSColor = FleckColorContrast.contrastRatio(foreground, against: .black)
        > FleckColorContrast.contrastRatio(foreground, against: .white) ? .black : .white
      return (foreground, FleckColorContrast.composite(shade.withAlphaComponent(feedback), over: fill))
    }

    @ViewBuilder func makeBody(configuration: Configuration) -> some View {
      let shape = RoundedRectangle(cornerRadius: 6)
      let colors = prominent ? Self.prominentColors(
        ink: NSColor(ink), fill: NSColor(surface), pressed: isEnabled && configuration.isPressed,
        hovered: isEnabled && isHovered, increasedContrast: theme.increasedContrast
      ) : nil
      let label = configuration.label
        .font(.system(size: fontSize, weight: .medium))
        .foregroundStyle(colors.map { Color(nsColor: $0.ink) } ?? ink)
        .padding(.horizontal, 8)
        .frame(minWidth: width, minHeight: height)
      if let colors {
        label
          .background(Color(nsColor: colors.fill), in: shape)
          .overlay { shape.strokeBorder(outline, lineWidth: 1).allowsHitTesting(false) }
          .onHover { isHovered = $0 }
          .contentShape(Rectangle())
      } else {
        label
          .fleckHoverFill(in: shape)
          .background(surface, in: shape)
          .overlay { shape.strokeBorder(outline, lineWidth: 1).allowsHitTesting(false) }
          .opacity(configuration.isPressed ? 0.78 : 1)
          .contentShape(Rectangle())
      }
    }
  }

#endif
