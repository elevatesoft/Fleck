#if os(macOS)
  import AppKit
  import FleckCore
  import SwiftUI

  enum NotesPanelKind: Equatable {
    case search, backlinks, activity, trash
  }

  private struct DisplayScaledOffset: ViewModifier {
    @Environment(\.displayScale) private var displayScale
    let retina: CGFloat
    let standard: CGFloat

    func body(content: Content) -> some View {
      content.offset(y: displayScale >= 2 ? retina : standard)
    }
  }

  extension View {
    func raisedSmallText(_ raised: Bool = true) -> some View {
      modifier(DisplayScaledOffset(retina: raised ? -0.5 : 0, standard: raised ? -1 : 0))
    }

    fileprivate func loweredFooterLabel() -> some View {
      modifier(DisplayScaledOffset(retina: 0.5, standard: 0))
    }
  }

  struct NotesPanelPalette {
    let surface: Color
    let outline: Color
    let separator: Color
    let selection: Color
    let pageSelection: Color
    let primary: Color
    let selectedPrimary: Color
    let rowTitle: Color
    let secondary: Color
    let caption: Color
    let selectedSecondary: Color
    let selectedCaption: Color
    let keyFill: Color
    let buttonFill: Color
    let warning: Color
    let selectedWarning: Color
    let removed: Color
    let removedFill: Color
    let added: Color
    let addedFill: Color
    let scrim: Color
    let shadow: Color
    let editorSurface: Color
    let fieldSurface: Color
    let fieldOutline: Color
    let fieldFocus: Color

    @MainActor private static var cached: (theme: FleckThemeSnapshot, palette: Self)?

    @MainActor
    static func current(_ theme: FleckThemeSnapshot) -> Self {
      if let cached, cached.theme == theme { return cached.palette }
      let palette = resolve(theme)
      cached = (theme, palette)
      return palette
    }

    static func resolve(_ snapshot: FleckThemeSnapshot) -> Self {
      let paint = NotesSolidPaint.resolve(
        family: snapshot.notesSolidTheme?.rawValue ?? snapshot.colorTheme.rawValue,
        appearance: snapshot.appearance
      )
      let theme = snapshot.customColorRoles.isEmpty ? (paint?.apply(to: snapshot) ?? snapshot) : snapshot
      let dark = theme.appearance == .dark
      let high = theme.increasedContrast
      typealias Tone = NotesPanelTone

      let window = theme.nsColor(.window)
      let card = theme.nsColor(.card)
      let text = theme.nsColor(.textPrimary)
      let border = theme.nsColor(.border)
      let surface = !theme.customColorRoles.contains(.card) && dark && Tone.contrast(card, window) < 1.1
        ? Tone.mix(window, text, until: 1.1, against: window) : card
      let editor = Tone.quiet(text, over: window, contrast: 1.15)
      let selection = theme.customColorRoles.contains(.selectionFill) ? theme.nsColor(.selectionFill) : Tone.quiet(
        theme.nsColor(.selectionFill), over: surface, fallback: text, contrast: high ? 1.5 : 1.2
      )
      let pageSelection = theme.customColorRoles.contains(.selectionFill) ? theme.nsColor(.selectionFill) : Tone.quiet(
        theme.nsColor(.selectionFill), over: window, fallback: text, contrast: high ? 1.6 : 1.3
      )
      let keyFill = text.withAlphaComponent(0.08)
      let buttonFill = text.withAlphaComponent(0.1)
      let backgrounds = [surface, window, editor, FleckColorContrast.composite(keyFill, over: surface)]
      let customSelection = theme.customColorRoles.contains(.selectionFill)
      let unselectedBackgrounds = customSelection ? backgrounds : backgrounds + [selection, pageSelection]

      let primary = Tone.readable(text, on: unselectedBackgrounds, minimum: high ? 13 : 11)
      let primaryContrast = Tone.contrast(primary, surface)
      let secondaryToken = theme.nsColor(.textSecondary)
      let secondaryContrast = min(
        max(Tone.contrast(secondaryToken, surface), high ? 9 : 6.8),
        primaryContrast * (high ? 0.7 : 0.62)
      )
      let secondary = Tone.readable(
        Tone.ink(secondaryToken, toward: primary, on: surface, contrast: secondaryContrast),
        on: unselectedBackgrounds, minimum: high ? 7 : 4.6
      )
      let captionContrast = high
        ? max(7, secondaryContrast * 0.78) : max(4.8, secondaryContrast * 0.7)
      let caption = Tone.readable(
        Tone.mix(surface, secondary, until: captionContrast, against: surface),
        on: backgrounds, minimum: high ? 7 : 4.6
      )
      let minimum = high ? 7.0 : 4.6
      let selectedPrimary = theme.customColorRoles.contains(.selectionText) ? theme.nsColor(.selectionText) : primary
      func line(_ token: NSColor?, contrast: Double) -> NSColor {
        high ? Tone.readable(border, on: [surface, editor], minimum: 3)
          : Tone.quiet(token ?? border, over: surface, fallback: text, contrast: contrast)
      }
      let warning = theme.nsColor(.warning)
      let error = theme.nsColor(.error)
      let success = theme.nsColor(.success)
      let removedFill = error.withAlphaComponent(0.12)
      let addedFill = success.withAlphaComponent(0.12)
      func tinted(_ fill: NSColor) -> [NSColor] {
        (customSelection ? [surface] : [surface, selection]).map { FleckColorContrast.composite(fill, over: $0) }
      }
      let fieldOutline = high
        ? Tone.readable(border, on: [window, editor], minimum: 3)
        : Tone.quiet(border, over: editor, fallback: text, contrast: 1.45)
      func color(_ value: NSColor) -> Color { Color(nsColor: value) }

      return Self(
        surface: color(surface),
        outline: color(theme.customColorRoles.contains(.border) ? border : line(paint.map { NSColor($0.outline) }, contrast: 1.4)),
        separator: color(theme.customColorRoles.contains(.border) ? border : line(paint.map { NSColor($0.separator) }, contrast: dark ? 1.22 : 1.18)),
        selection: color(selection),
        pageSelection: color(pageSelection),
        primary: color(primary),
        selectedPrimary: color(customSelection || theme.customColorRoles.contains(.selectionText)
          ? Tone.readable(selectedPrimary, on: [selection, pageSelection], minimum: minimum) : selectedPrimary),
        rowTitle: color(Tone.mix(surface, primary, until: max(4.8, primaryContrast * 0.82), against: surface)),
        secondary: color(secondary),
        caption: color(caption),
        selectedSecondary: color(Tone.readable(secondary, on: [selection, pageSelection], minimum: minimum)),
        selectedCaption: color(Tone.readable(caption, on: [selection, pageSelection], minimum: minimum)),
        keyFill: color(keyFill),
        buttonFill: color(buttonFill),
        warning: color(Tone.readable(warning, on: [surface], minimum: minimum)),
        selectedWarning: color(Tone.readable(warning, on: [selection], minimum: minimum)),
        removed: color(Tone.readable(
          Tone.readable(error, on: [surface, editor], minimum: minimum),
          on: tinted(removedFill), minimum: 4.6
        )),
        removedFill: color(removedFill),
        added: color(Tone.readable(
          Tone.readable(success, on: [surface], minimum: minimum),
          on: tinted(addedFill), minimum: 4.6
        )),
        addedFill: color(addedFill),
        scrim: Color.black.opacity(dark ? 0.6 : 0.25),
        shadow: Color.black.opacity(dark ? 0.65 : 0.22),
        editorSurface: color(editor),
        fieldSurface: color(window),
        fieldOutline: color(fieldOutline),
        fieldFocus: color(theme.customColorRoles.contains(.focusRing)
          ? theme.nsColor(.focusRing) : Tone.readable(theme.nsColor(.focusRing), on: [window, editor, surface], minimum: 3))
      )
    }
  }

  enum NotesPanelTone {
    static func contrast(_ ink: NSColor, _ background: NSColor) -> Double {
      FleckColorContrast.contrastRatio(
        FleckColorContrast.composite(ink, over: background), against: background
      )
    }

    static func mix(
      _ from: NSColor, _ to: NSColor, until target: Double, against background: NSColor
    ) -> NSColor {
      func blend(_ amount: Double) -> NSColor {
        FleckColorContrast.composite(to.withAlphaComponent(amount), over: from)
      }
      var lower = 0.0
      var upper = 1.0
      for _ in 0..<12 {
        let amount = (lower + upper) / 2
        if contrast(blend(amount), background) >= target {
          upper = amount
        } else {
          lower = amount
        }
      }
      return blend(upper)
    }

    static func quiet(
      _ token: NSColor, over base: NSColor, fallback: NSColor? = nil, contrast target: Double
    ) -> NSColor {
      guard contrast(token, base) < target else {
        return mix(base, token, until: target, against: base)
      }
      return mix(
        FleckColorContrast.composite(token, over: base), fallback ?? token,
        until: target, against: base
      )
    }

    static func ink(
      _ token: NSColor, toward strong: NSColor, on background: NSColor, contrast target: Double
    ) -> NSColor {
      contrast(token, background) >= target
        ? mix(background, token, until: target, against: background)
        : mix(token, strong, until: target, against: background)
    }

    static func readable(_ ink: NSColor, on backgrounds: [NSColor], minimum: Double) -> NSColor {
      func worst(_ color: NSColor) -> Double {
        backgrounds.map { contrast(color, $0) }.min() ?? 21
      }
      guard worst(ink) < minimum else { return ink }
      let end: NSColor = worst(.white) >= worst(.black) ? .white : .black
      var lower = 0.0
      var upper = 1.0
      for _ in 0..<12 {
        let amount = (lower + upper) / 2
        if worst(FleckColorContrast.composite(end.withAlphaComponent(amount), over: ink)) >= minimum {
          upper = amount
        } else {
          lower = amount
        }
      }
      return FleckColorContrast.composite(end.withAlphaComponent(upper), over: ink)
    }
  }

  enum NotesPanelIcon: Equatable {
    case search, note, folder, plus, sliders, link, bell, trash
    case unread(Bool)

    fileprivate var artwork: (outline: Path, viewBox: CGFloat)? {
      switch self {
      case .search: (SettingsPaperGlyph.search.outline, 24)
      case .folder: (NotesPaperIcon.Glyph.folder.outline, 24)
      case .plus: (NotesPaperIcon.Glyph.plus.outline, 24)
      case .sliders: (NotesPaperIcon.Glyph.sliders.outline, 24)
      case .link: (NotesPaperIcon.Glyph.backlinks.outline, 24)
      case .bell: (NotesPaperIcon.Glyph.bell.outline, NotesPaperIcon.Glyph.bell.viewBox)
      case .trash: (NotesPaperIcon.Glyph.folderTrash.outline, 24)
      case .note: (Self.noteOutline, 24)
      case .unread: nil
      }
    }

    private static let noteOutline: Path = {
      var path = Path()
      path.move(to: CGPoint(x: 15, y: 2))
      path.addLine(to: CGPoint(x: 6, y: 2))
      path.addQuadCurve(to: CGPoint(x: 4, y: 4), control: CGPoint(x: 4, y: 2))
      path.addLine(to: CGPoint(x: 4, y: 20))
      path.addQuadCurve(to: CGPoint(x: 6, y: 22), control: CGPoint(x: 4, y: 22))
      path.addLine(to: CGPoint(x: 18, y: 22))
      path.addQuadCurve(to: CGPoint(x: 20, y: 20), control: CGPoint(x: 20, y: 22))
      path.addLine(to: CGPoint(x: 20, y: 7))
      path.closeSubpath()
      path.move(to: CGPoint(x: 14, y: 2))
      path.addLine(to: CGPoint(x: 14, y: 6))
      path.addQuadCurve(to: CGPoint(x: 16, y: 8), control: CGPoint(x: 14, y: 8))
      path.addLine(to: CGPoint(x: 20, y: 8))
      path.move(to: CGPoint(x: 16, y: 13))
      path.addLine(to: CGPoint(x: 8, y: 13))
      path.move(to: CGPoint(x: 13, y: 17))
      path.addLine(to: CGPoint(x: 8, y: 17))
      return path
    }()
  }

  struct NotesPanelGlyph: View {
    let icon: NotesPanelIcon
    let size: CGFloat
    let ink: Color

    var body: some View {
      Group {
        if let artwork = icon.artwork {
          artwork.outline
            .applying(CGAffineTransform(scaleX: size / artwork.viewBox, y: size / artwork.viewBox))
            .stroke(ink, style: StrokeStyle(lineWidth: 1.8 * size / 24, lineCap: .round, lineJoin: .round))
        }
      }
      .frame(width: size, height: size)
      .accessibilityHidden(true)
    }
  }

  struct NotesPanelRow: Identifiable {
    enum Layout { case line, result }

    enum Trailing: Equatable {
      case none
      case text(String)
      case warning(String)
      case key(String)
    }

    struct Change {
      var lines: [AgentActivityDiffLine]?
      var before = ""
      var after = ""
      var canOpen = true
      var canUndo = true
      var undoUnavailable: String?
    }

    struct MenuItem: Identifiable {
      let title: String
      let action: () -> Void
      var id: String { title }
    }

    let id: String
    var layout = Layout.line
    var icon = NotesPanelIcon.note
    var title: String
    var detail: String? = nil
    var snippet: String? = nil
    var isUnread = false
    var highlightsTitle = true
    var trailing = Trailing.none
    var buttonTitle: String? = nil
    var change: Change? = nil
    var accessibilityLabel: String
    var accessibilityValue: String? = nil
    var accessibilityIdentifier: String? = nil
    var menu: [MenuItem] = []
    /// The results list keeps drawing the old row when only its layout changes under the same ID.
    var viewID: String { layout == .result ? "result-" + id : id }
  }

  struct NotesPanelSection: Identifiable {
    var title: String?
    var rows: [NotesPanelRow]
    var id: String { title ?? "" }
  }

  struct NotesPanelCategory: Identifiable, Equatable {
    static let allID = "all"
    static let all = Self(id: allID, title: "All")

    let id: String
    let title: String
  }

  struct NotesPanelMessage: Equatable {
    let title: String
    var detail: String? = nil
  }

  struct NotesPanelHint: Equatable {
    let keys: [String]
    let label: String

    static let category = Self(keys: ["←", "→"], label: "Category")
    static let move = Self(keys: ["↑", "↓"], label: "Move")
    static func activate(_ label: String) -> Self { Self(keys: ["↵"], label: label) }
  }

  struct NotesPanelContent {
    struct Field: Equatable {
      let placeholder: String
      let label: String
      let hint: String
    }

    var icon: NotesPanelIcon
    var title: String
    var field: Field?
    var closeLabel: String
    var categories: [NotesPanelCategory] = []
    var trailingAction: String? = nil
    var sections: [NotesPanelSection] = []
    var empty: NotesPanelMessage? = nil
    var noResults: NotesPanelMessage? = nil
    var footerLeading = ""
    var footerAccessibility: (label: String, value: String)? = nil
    var hints: [NotesPanelHint] = []
    var error: (message: String, identifier: String)? = nil
    var isUpdating = false
    var highlight = ""
    var highlightsTitles = true
    var identifier: String? = nil

    var rowIDs: [String] { sections.flatMap { $0.rows.map(\.id) } }

    func viewID(for rowID: String) -> String? {
      for section in sections {
        if let row = section.rows.first(where: { $0.id == rowID }) { return row.viewID }
      }
      return nil
    }
  }

  enum NotesPanelKey: Equatable {
    case up, down, left, right, escape, undo
    case activate(isInitialPress: Bool)
  }

  struct NotesSearchPanel: View {
    static let width: CGFloat = 560
    static let topInset: CGFloat = 56
    private static let cornerRadius: CGFloat = 10
    private static let compactWidth: CGFloat = 400
    private static let activityWidth: CGFloat = 440

    @Environment(\.fleckThemeSnapshot) private var theme
    @ObservedObject var controller: WorkspaceSearchController
    let content: NotesPanelContent
    let presentationID: UInt64
    var focusRequest: UInt64 = 0
    var onKey: (NotesPanelKey) -> Bool = { _ in false }
    var onActivate: (String) -> Void
    var onClick: ((String) -> Void)? = nil
    var onRowButton: (String) -> Void = { _ in }
    var onUndo: (String) -> Void = { _ in }
    var onTrailingAction: () -> Void = {}
    let onDismiss: () -> Void
    @State private var resultsHeight: CGFloat?
    @State private var pointerLocation = NSEvent.mouseLocation

    private var compact: Bool { controller.kind == .backlinks || controller.kind == .activity }
    private var contentInset: CGFloat { compact ? 14 : 18 }

    var body: some View {
      let palette = NotesPanelPalette.current(theme)
      let selectedID = controller.selection(in: content.rowIDs)
      let width = switch controller.kind {
      case .activity: Self.activityWidth
      case .backlinks: Self.compactWidth
      case .search, .trash: Self.width
      }
      GeometryReader { geometry in
        ZStack(alignment: .top) {
          palette.scrim
            .contentShape(Rectangle())
            .onTapGesture { onDismiss() }
            .accessibilityHidden(true)
          panel(palette, selectedID: selectedID)
            .frame(width: max(0, min(width, geometry.size.width - 32)))
            .frame(maxHeight: max(0, geometry.size.height - Self.topInset - 16), alignment: .top)
            .padding(.top, Self.topInset)
        }
        .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
      }
      .background(
        WorkspaceSearchAttachmentReader(controller: controller, presentationID: presentationID)
          .frame(width: 0, height: 0)
      )
      .onExitCommand { onDismiss() }
      .onDisappear { controller.dismiss(ifPresentationID: presentationID) }
    }

    private func panel(_ palette: NotesPanelPalette, selectedID: String?) -> some View {
      let shape = RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
      return VStack(spacing: 0) {
        header(palette, selectedID: selectedID)
        if let empty = content.empty {
          message(empty, palette: palette)
            .padding(EdgeInsets(top: 12, leading: contentInset, bottom: 14, trailing: contentInset))
          errorLine(palette)
        } else {
          if !content.categories.isEmpty { categoryRow(palette) }
          results(palette, selectedID: selectedID)
          errorLine(palette)
          if !content.footerLeading.isEmpty || !content.hints.isEmpty { footer(palette) }
        }
      }
      .background(palette.surface)
      .clipShape(shape)
      .overlay {
        shape.strokeBorder(palette.outline, lineWidth: 1)
          .allowsHitTesting(false)
          .accessibilityHidden(true)
      }
      .background {
        shape.fill(palette.surface).shadow(
          color: palette.shadow, radius: compact ? 20 : 32, y: compact ? 12 : 24
        )
      }
      .contentShape(shape)
      .onTapGesture {}
      .accessibilityElement(children: .contain)
      .accessibilityLabel(content.title)
      .modifier(NotesPanelIdentifier(identifier: content.identifier))
    }

    private func header(_ palette: NotesPanelPalette, selectedID: String?) -> some View {
      HStack(spacing: 11) {
        NotesPanelGlyph(icon: content.icon, size: 16, ink: palette.fieldFocus)
        if content.empty == nil, let field = content.field {
          NotesPanelQueryField(
            text: $controller.query,
            field: field,
            textColor: NSColor(palette.primary),
            placeholderColor: NSColor(palette.caption),
            focusID: presentationID &+ focusRequest,
            onKey: { handle($0, selectedID: selectedID) }
          )
          .frame(height: 22)
          .frame(maxWidth: .infinity)
          .padding(.bottom, 2)
        } else {
          Text(content.title)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(palette.primary)
            .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
            .padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
            .background(NotesPanelFocusHolder(focusID: presentationID).frame(width: 0, height: 0))
        }
        Button(action: onDismiss) {
          NotesPanelKeyCap(key: "esc", palette: palette)
            .frame(minWidth: 24, minHeight: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(content.empty == nil && content.field != nil ? nil : .cancelAction)
        .accessibilityLabel(content.closeLabel)
        .help(content.closeLabel)
        .focusable(interactions: .edit)
        .onKeyPress(keys: [.space, .return], phases: .down) { press in
          guard press.modifiers.isEmpty else { return .ignored }
          onDismiss()
          return .handled
        }
        .onKeyPress(.escape) {
          onDismiss()
          return .handled
        }
      }
      .padding(.horizontal, contentInset)
      .frame(height: compact ? 38 : 50)
      .overlay(alignment: .bottom) { separator(palette) }
    }

    private func separator(_ palette: NotesPanelPalette) -> some View {
      palette.separator
        .frame(height: 1)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func categoryRow(_ palette: NotesPanelPalette) -> some View {
      HStack(spacing: 2) {
        ForEach(content.categories) { category in
          let selected = controller.category == category.id
          Button {
            controller.selectCategory(category.id)
          } label: {
            Text(category.title)
              .font(.system(size: 12.5, weight: selected ? .medium : .regular))
              .raisedSmallText()
              .foregroundStyle(selected ? palette.selectedPrimary : palette.secondary)
              .lineLimit(1)
              .padding(.horizontal, 10)
              .frame(height: 26)
              .background {
                if selected { RoundedRectangle(cornerRadius: 5, style: .continuous).fill(palette.selection) }
              }
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(selected ? .isSelected : [])
        }
        Spacer(minLength: 0)
        if let title = content.trailingAction {
          Button(action: onTrailingAction) {
            Text(title)
              .font(.system(size: 12.5))
              .raisedSmallText()
              .foregroundStyle(palette.secondary)
              .lineLimit(1)
              .padding(.horizontal, 10)
              .frame(height: 26)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .fixedSize()
        }
      }
      .padding(.horizontal, 8)
      .padding(.top, 8)
      .padding(.bottom, 2)
    }

    private func results(_ palette: NotesPanelPalette, selectedID: String?) -> some View {
      ScrollViewReader { proxy in
        ScrollView(.vertical) {
          LazyVStack(alignment: .leading, spacing: 0) {
            if let noResults = content.noResults {
              message(noResults, palette: palette)
                .padding(EdgeInsets(top: 10, leading: contentInset - 8, bottom: 10, trailing: contentInset - 8))
            }
            ForEach(content.sections) { section in
              if let title = section.title {
                Text(title)
                  .font(.system(size: 12))
                  .raisedSmallText()
                  .foregroundStyle(palette.caption)
                  .lineLimit(1)
                  .frame(height: 16)
                  .padding(EdgeInsets(top: 10, leading: 10, bottom: 5, trailing: 10))
                  .accessibilityAddTraits(.isHeader)
              }
              ForEach(section.rows, id: \.viewID) { row in
                rowView(row, selected: row.id == selectedID, palette: palette)
              }
            }
          }
          .padding(.horizontal, 8)
          .padding(.bottom, 8)
          .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { resultsHeight = $0 }
        }
        .frame(maxHeight: resultsHeight)
        .onChange(of: controller.highlightedRowID) { _, id in
          if let id = id.flatMap(content.viewID) { proxy.scrollTo(id) }
        }
        .onChange(of: content.rowIDs) {
          guard let id = controller.expandedRowID else { return }
          Task { @MainActor in
            await Task.yield()
            guard controller.expandedRowID == id else { return }
            proxy.scrollTo(content.viewID(for: id) ?? id)
          }
        }
        .onChange(of: controller.expandedRowID) { _, id in
          guard let id else { return }
          Task { @MainActor in
            await Task.yield()
            guard controller.expandedRowID == id else { return }
            proxy.scrollTo(content.viewID(for: id) ?? id)
          }
        }
      }
    }

    private func rowView(_ row: NotesPanelRow, selected: Bool, palette: NotesPanelPalette) -> some View {
      VStack(alignment: .leading, spacing: 0) {
        Button {
          controller.highlight(row: row.id)
          if let onClick { onClick(row.id) } else { onActivate(row.id) }
        } label: {
          rowLabel(row, selected: selected, palette: palette)
        }
        .buttonStyle(.plain)
        .disabled(content.isUpdating && row.layout == .result)
        .accessibilityLabel(row.accessibilityLabel)
        .accessibilityValue(row.accessibilityValue ?? (selected ? "Selected" : "Not selected"))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(content.isUpdating && row.layout == .result ? "Updating search results" : "")
        .modifier(NotesPanelIdentifier(identifier: row.accessibilityIdentifier))
        .overlay(alignment: .topTrailing) {
          if selected, let title = row.buttonTitle {
            panelButton(title, palette: palette) { onRowButton(row.id) }
              .accessibilityLabel("\(title) \(row.title)")
              .padding(.top, 6)
              .padding(.trailing, 10)
          }
        }
        if let change = row.change {
          changeView(change, row: row, palette: palette)
        }
      }
      .background {
        if selected || row.change != nil {
          RoundedRectangle(cornerRadius: 6, style: .continuous).fill(palette.selection)
        }
      }
      .onContinuousHover { phase in
        guard case .active = phase else { return }
        let location = NSEvent.mouseLocation
        guard location != pointerLocation else { return }
        pointerLocation = location
        controller.highlight(row: row.id)
      }
      .contextMenu {
        ForEach(row.menu) { item in
          Button(item.title, action: item.action)
        }
      }
    }

    private func rowLabel(_ row: NotesPanelRow, selected: Bool, palette: NotesPanelPalette) -> some View {
      let emphasized = selected || row.change != nil
      let highlighted = emphasized || row.isUnread
      let titleInk = emphasized ? palette.selectedPrimary : highlighted ? palette.primary : palette.rowTitle
      let secondary = emphasized ? palette.selectedSecondary : palette.secondary
      let caption = emphasized ? palette.selectedCaption : palette.caption
      let query = content.highlight
      return HStack(alignment: row.layout == .result ? .top : .center, spacing: 11) {
        ZStack {
          if case .unread(let unread) = row.icon {
            Circle().fill(unread ? palette.primary : .clear).frame(width: 6, height: 6)
              .accessibilityHidden(true)
          } else {
            NotesPanelGlyph(icon: row.icon, size: 15, ink: secondary)
          }
        }
        .frame(width: 16, height: row.layout == .result ? 20 : nil)
        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 11) {
            NotesPanelHighlightedText(
              text: row.title, query: content.highlightsTitles && row.highlightsTitle ? query : "", ink: emphasized ? palette.selectedPrimary : palette.primary,
              size: 13.5, weight: .semibold, underlines: theme.increasedContrast
            )
            .equatable()
            .font(.system(size: 13.5, weight: highlighted ? .medium : .regular))
            .foregroundStyle(titleInk)
            .lineLimit(1)
            .layoutPriority(1)
            if let detail = row.detail {
              Text(detail)
                .font(.system(size: 12.5))
                .raisedSmallText()
                .foregroundStyle(secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 0)
            trailing(row, selected: selected, palette: palette, caption: caption)
          }
          .frame(height: 20)
          if row.layout == .result {
            NotesPanelHighlightedText(
              text: row.snippet ?? "", query: query,
              ink: emphasized ? palette.selectedPrimary : palette.primary,
              size: 12.5, weight: .medium, underlines: theme.increasedContrast
            )
            .equatable()
            .font(.system(size: 12.5))
            .raisedSmallText()
            .foregroundStyle(secondary)
            .lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: 18, maxHeight: 18, alignment: .leading)
          }
        }
      }
      .padding(.horizontal, 10)
      .padding(.vertical, row.layout == .result ? 8 : 0)
      .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
      .contentShape(Rectangle())
    }

    @ViewBuilder
    private func trailing(
      _ row: NotesPanelRow, selected: Bool, palette: NotesPanelPalette, caption: Color
    ) -> some View {
      if selected, let title = row.buttonTitle {
        panelButtonLabel(title, palette: palette)
          .hidden()
          .accessibilityHidden(true)
      } else {
        switch row.trailing {
        case .none:
          EmptyView()
        case .text(let text):
          Text(text).font(.system(size: 12.5)).foregroundStyle(caption).lineLimit(1).fixedSize()
            .raisedSmallText()
        case .warning(let text):
          Text(text).font(.system(size: 12.5)).raisedSmallText()
            .foregroundStyle(selected ? palette.selectedWarning : palette.warning)
            .lineLimit(1).fixedSize()
        case .key(let key):
          NotesPanelKeyCap(key: key, palette: palette)
        }
      }
    }

    private func panelButtonLabel(_ title: String, palette: NotesPanelPalette) -> some View {
      Text(title)
        .font(.system(size: 12.5, weight: .medium))
        .raisedSmallText()
        .foregroundStyle(palette.primary)
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 9)
        .frame(height: 24)
    }

    private func panelButton(
      _ title: String, palette: NotesPanelPalette, action: @escaping () -> Void
    ) -> some View {
      Button(action: action) {
        panelButtonLabel(title, palette: palette)
          .background(palette.buttonFill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
    }

    private func changeView(
      _ change: NotesPanelRow.Change, row: NotesPanelRow, palette: NotesPanelPalette
    ) -> some View {
      VStack(alignment: .leading, spacing: 10) {
        VStack(alignment: .leading, spacing: 0) {
          if let lines = change.lines {
            if lines.isEmpty {
              diffLine(marker: " ", text: "—", ink: palette.caption, fill: .clear, label: "No changed lines")
            } else {
              ForEach(lines.indices, id: \.self) { index in
                let line = lines[index]
                diffLine(
                  marker: line.kind == .removed ? "−" : line.marker, text: line.text,
                  ink: line.kind == .removed ? palette.removed
                    : line.kind == .added ? palette.added : palette.secondary,
                  fill: line.kind == .removed ? palette.removedFill
                    : line.kind == .added ? palette.addedFill : .clear,
                  label: line.accessibilityLabel
                )
              }
            }
          } else {
            VStack(alignment: .leading, spacing: 6) {
              patch("Before", change.before, palette: palette)
              patch("After", change.after, palette: palette)
              Text("This change is too large to display as a line diff.")
                .font(.system(size: 11))
                .raisedSmallText()
                .foregroundStyle(palette.caption)
            }
            .padding(10)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.surface)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .textSelection(.enabled)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Changes")
        HStack(spacing: 6) {
          panelButton("Open note", palette: palette) { onRowButton(row.id) }
            .disabled(!change.canOpen)
            .opacity(change.canOpen ? 1 : 0.5)
            .accessibilityLabel("Open Note")
          if let unavailable = change.undoUnavailable {
            Text(unavailable)
              .font(.system(size: 11))
              .raisedSmallText()
              .foregroundStyle(palette.selectedCaption)
              .lineLimit(2)
          } else {
            panelButton("Undo", palette: palette) { onUndo(row.id) }
              .disabled(!change.canUndo)
          }
        }
      }
      .padding(EdgeInsets(top: 2, leading: 37, bottom: 10, trailing: 10))
    }

    private func diffLine(marker: String, text: String, ink: Color, fill: Color, label: String) -> some View {
      HStack(spacing: 10) {
        Text(marker)
          .font(.system(size: 12.5, weight: .medium))
          .raisedSmallText()
          .frame(width: 8)
        Text(text.isEmpty ? " " : text)
          .font(.system(size: 12.5))
          .raisedSmallText()
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      .foregroundStyle(ink)
      .padding(.horizontal, 10)
      .padding(.vertical, 3)
      .frame(minHeight: 24)
      .background(fill)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(label)
    }

    private func patch(_ label: String, _ text: String, palette: NotesPanelPalette) -> some View {
      VStack(alignment: .leading, spacing: 2) {
        Text(label)
          .font(.system(size: 11, weight: .medium))
          .raisedSmallText()
          .foregroundStyle(palette.caption)
        Text(text.isEmpty ? "—" : text)
          .font(.system(size: 12, design: .monospaced))
          .raisedSmallText()
          .foregroundStyle(palette.primary)
          .lineLimit(8)
      }
    }

    private func message(_ message: NotesPanelMessage, palette: NotesPanelPalette) -> some View {
      VStack(alignment: .leading, spacing: 3) {
        Text(message.title)
          .font(.system(size: 13.5, weight: .medium))
          .foregroundStyle(palette.primary)
          .frame(minHeight: 20)
        if let detail = message.detail {
          Text(detail)
            .font(.system(size: 12.5))
            .raisedSmallText()
            .foregroundStyle(palette.secondary)
            .frame(minHeight: 18)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func errorLine(_ palette: NotesPanelPalette) -> some View {
      if let error = content.error {
        Text(error.message)
          .font(.system(size: 12))
          .raisedSmallText()
          .foregroundStyle(palette.removed)
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, contentInset)
          .padding(.vertical, 8)
          .accessibilityIdentifier(error.identifier)
      }
    }

    private func footer(_ palette: NotesPanelPalette) -> some View {
      HStack(spacing: 14) {
        Text(content.footerLeading)
          .font(.system(size: 12))
          .loweredFooterLabel()
          .foregroundStyle(palette.caption)
          .lineLimit(1)
          .frame(maxWidth: .infinity, minHeight: 17, alignment: .leading)
          .accessibilityLabel(content.footerAccessibility?.label ?? content.footerLeading)
          .accessibilityValue(content.footerAccessibility?.value ?? "")
        ForEach(content.hints, id: \.label) { hint in
          HStack(spacing: 6) {
            ForEach(hint.keys, id: \.self) { NotesPanelKeyCap(key: $0, palette: palette).offset(y: 1) }
            Text(hint.label)
              .font(.system(size: 12))
              .loweredFooterLabel()
              .foregroundStyle(palette.secondary)
          }
          .fixedSize()
          .accessibilityElement(children: .combine)
        }
      }
      .padding(.leading, 18)
      .padding(.trailing, 14)
      .frame(height: 38)
      .overlay(alignment: .top) { separator(palette) }
    }

    @discardableResult
    private func handle(_ key: NotesPanelKey, selectedID: String?) -> Bool {
      if onKey(key) { return true }
      let rows = content.rowIDs
      switch key {
      case .up:
        controller.moveHighlight(.up, in: rows)
      case .down:
        controller.moveHighlight(.down, in: rows)
      case .left:
        controller.moveCategory(by: -1, in: content.categories.map(\.id))
      case .right:
        controller.moveCategory(by: 1, in: content.categories.map(\.id))
      case .activate:
        if let selectedID { onActivate(selectedID) }
      case .escape:
        onDismiss()
      case .undo:
        return false
      }
      return true
    }
  }

  private struct NotesPanelIdentifier: ViewModifier {
    let identifier: String?

    func body(content: Content) -> some View {
      if let identifier {
        content.accessibilityIdentifier(identifier)
      } else {
        content
      }
    }
  }

  struct NotesPanelKeyCap: View {
    let key: String
    let palette: NotesPanelPalette

    var body: some View {
      Text(key)
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(palette.secondary)
        .lineLimit(1)
        .fixedSize()
        .offset(y: key == "↵" ? 1 : 0)
        .padding(.horizontal, 5)
        .frame(minWidth: 18, minHeight: 18, maxHeight: 18)
        .background(palette.keyFill, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
  }

  struct NotesPanelHighlightedText: View, Equatable {
    let text: String
    let query: String
    let ink: Color
    let size: CGFloat
    let weight: Font.Weight
    let underlines: Bool

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
      lhs.query == rhs.query && lhs.ink == rhs.ink && lhs.underlines == rhs.underlines
        && lhs.size == rhs.size && lhs.weight == rhs.weight
        && WorkspaceSearchInput.sameText(lhs.text, rhs.text)
    }

    var body: some View {
      Text(workspaceSearchHighlightedAttributedString(
        text, query: query, accent: ink, underlineMatches: underlines,
        matchFont: .system(size: size, weight: weight)
      ))
    }
  }

  final class NotesPanelTextField: NSTextField {
    var onUndo: () -> Bool = { false }
    var onAttach: () -> Void = {}
    var hasEditedSinceFocus = false

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      if window != nil { onAttach() }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
      if event.type == .keyDown,
        event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
        event.charactersIgnoringModifiers == "z",
        let editor = currentEditor() as? NSTextView, window?.firstResponder === editor,
        !editor.hasMarkedText(), editor.string.isEmpty || !hasEditedSinceFocus
      {
        // The field shares its undo history with the note behind the panel.
        _ = onUndo()
        return true
      }
      return super.performKeyEquivalent(with: event)
    }
  }

  struct NotesPanelQueryField: NSViewRepresentable {
    static let identifier = NSUserInterfaceItemIdentifier("notes-panel-query")

    @Binding var text: String
    let field: NotesPanelContent.Field
    let textColor: NSColor
    let placeholderColor: NSColor
    let focusID: UInt64
    let onKey: (NotesPanelKey) -> Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NotesPanelTextField {
      let view = NotesPanelTextField()
      view.identifier = Self.identifier
      view.isBordered = false
      view.isBezeled = false
      view.drawsBackground = false
      view.focusRingType = .none
      view.font = .systemFont(ofSize: 15)
      view.usesSingleLineMode = true
      view.cell?.wraps = false
      view.cell?.isScrollable = true
      view.delegate = context.coordinator
      view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
      view.setContentHuggingPriority(.defaultLow, for: .horizontal)
      return view
    }

    func updateNSView(_ view: NotesPanelTextField, context: Context) {
      context.coordinator.parent = self
      if view.stringValue != text, (view.currentEditor() as? NSTextView)?.hasMarkedText() != true {
        view.stringValue = text
      }
      if view.textColor != textColor {
        view.textColor = textColor
        (view.currentEditor() as? NSTextView)?.insertionPointColor = textColor
      }
      let placeholder = NSAttributedString(
        string: field.placeholder,
        attributes: [.foregroundColor: placeholderColor, .font: NSFont.systemFont(ofSize: 15)]
      )
      if view.placeholderAttributedString != placeholder { view.placeholderAttributedString = placeholder }
      view.setAccessibilityLabel(field.label)
      view.setAccessibilityHelp(field.hint)
      view.onUndo = { [weak coordinator = context.coordinator] in
        coordinator?.parent.onKey(.undo) ?? false
      }
      view.onAttach = { [weak view, weak coordinator = context.coordinator] in
        guard let view else { return }
        coordinator?.focus(view)
      }
      context.coordinator.focus(view)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
      var parent: NotesPanelQueryField
      private var focusedID: UInt64?

      init(_ parent: NotesPanelQueryField) { self.parent = parent }

      func focus(_ view: NotesPanelTextField) {
        guard focusedID != parent.focusID, view.window != nil else { return }
        focusedID = parent.focusID
        let color = parent.textColor
        Task { @MainActor [weak view] in
          await Task.yield()
          guard let view, let window = view.window, window.makeFirstResponder(view) else { return }
          view.hasEditedSinceFocus = false
          let editor = view.currentEditor() as? NSTextView
          editor?.insertionPointColor = color
          editor?.setSelectedRange(NSRange(location: view.stringValue.utf16.count, length: 0))
        }
      }

      func controlTextDidChange(_ notification: Notification) {
        guard let view = notification.object as? NotesPanelTextField else { return }
        view.hasEditedSinceFocus = true
        parent.text = view.stringValue
      }

      func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        let caret = textView.selectedRange()
        let length = textView.string.utf16.count
        switch selector {
        case #selector(NSResponder.moveUp(_:)):
          return parent.onKey(.up)
        case #selector(NSResponder.moveDown(_:)):
          return parent.onKey(.down)
        case #selector(NSResponder.moveLeft(_:)):
          return caret.length == 0 && caret.location == 0 && parent.onKey(.left)
        case #selector(NSResponder.moveRight(_:)):
          return caret.length == 0 && caret.location == length && parent.onKey(.right)
        case #selector(NSResponder.insertNewline(_:)):
          let event = NSApp.currentEvent
          return parent.onKey(.activate(isInitialPress: !(event?.type == .keyDown && event?.isARepeat == true)))
        case #selector(NSResponder.cancelOperation(_:)):
          return parent.onKey(.escape)
        default:
          return false
        }
      }
    }
  }

  struct NotesPanelFocusHolder: NSViewRepresentable {
    let focusID: UInt64
    var onEscape: (() -> Void)? = nil
    var onFocus: (() -> Void)? = nil

    final class Holder: NSView {
      var focusedID: UInt64?
      var focusID: UInt64 = 0
      var onEscape: (() -> Void)?
      var onFocus: (() -> Void)?
      private var escapeMonitor: Any?

      override var acceptsFirstResponder: Bool { true }

      override func keyDown(with event: NSEvent) {
        if !handleEscape(event) { super.keyDown(with: event) }
      }

      override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateEscapeMonitor()
        focus()
      }

      func updateEscapeMonitor() {
        guard onEscape != nil, window != nil else {
          removeEscapeMonitor()
          return
        }
        guard escapeMonitor == nil else { return }
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
          guard let self, let window = self.window, window.isVisible,
            (event.window ?? NSApp.keyWindow) === window,
            self.handleEscape(event)
          else { return event }
          return nil
        }
      }

      func removeEscapeMonitor() {
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        escapeMonitor = nil
      }

      private func handleEscape(_ event: NSEvent) -> Bool {
        guard event.keyCode == 53, let onEscape,
          event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
        else { return false }
        if !event.isARepeat { onEscape() }
        return true
      }

      func focus() {
        guard window != nil, focusedID != focusID else { return }
        let requestedID = focusID
        focusedID = focusID
        Task { @MainActor [weak self] in
          await Task.yield()
          guard let self, self.focusID == requestedID, let window = self.window,
            window.makeFirstResponder(self)
          else { return }
          self.onFocus?()
        }
      }
    }

    func makeNSView(context: Context) -> Holder {
      let view = Holder()
      view.focusID = focusID
      view.onEscape = onEscape
      view.onFocus = onFocus
      if onEscape != nil { view.setAccessibilityElement(false) }
      return view
    }

    func updateNSView(_ view: Holder, context: Context) {
      view.focusID = focusID
      view.onEscape = onEscape
      view.onFocus = onFocus
      view.updateEscapeMonitor()
      view.focus()
    }

    static func dismantleNSView(_ view: Holder, coordinator: ()) {
      view.removeEscapeMonitor()
    }
  }
#endif
