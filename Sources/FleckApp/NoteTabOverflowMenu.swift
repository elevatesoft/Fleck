#if os(macOS)
  import AppKit
  import FleckCore
  import SwiftUI

  @MainActor
  final class NoteTabTitleWidths {
    private var font: FleckUIFont?
    private var widths: [String: CGFloat] = [:]

    func width(for title: String, font: FleckUIFont) -> CGFloat {
      if self.font != font {
        self.font = font
        widths.removeAll(keepingCapacity: true)
      }
      if let width = widths[title] { return width }
      if widths.count >= 4_096 { widths.removeAll(keepingCapacity: true) }
      let width = font.textMetrics(title, size: 13).width
      widths[title] = width
      return width
    }
  }

  struct NoteTabPalette {
    let theme: FleckThemeSnapshot
    var opaqueStrip = true

    private var matchesPaper: Bool {
      theme.appearance == .dark && theme.colorTheme == .oled
        && theme.notesSolidTheme == nil && !theme.increasedContrast
    }

    var strip: Color { opaqueStrip ? color("#09090B", .window) : .clear }
    var inactive: Color { color("#1C1C20", .capsuleSurface) }
    var inactiveInk: Color { color("#D2D3D9", .textPrimary) }
    var outline: Color {
      color("#303038", .border).opacity(matchesPaper || theme.increasedContrast ? 1 : 0.45)
    }
    var selection: Color { color("#203252", .selectionFill) }
    var selectedInk: Color { color("#EAF1FF", .selectionText) }
    var menuSurface: Color { color("#1C1C20", .raised) }
    var menuOutline: Color { color("#3B3C45", .border) }
    var menuInk: Color { color("#F4F4F6", .textPrimary) }
    var caption: Color { color("#B6B7C0", .textSecondary) }
    var checkmark: Color { color("#D6E4FF", .selectionText) }
    var trigger: Color { color("#17171B", .capsuleSurface) }
    var pressedTrigger: Color { color("#353640", .hoverFill) }
    var pressedOutline: Color { color("#50525F", .border) }

    private func color(_ hex: String, _ role: FleckThemeColor) -> Color {
      matchesPaper ? Color(nsColor: NSColor(hex: hex)!) : theme.color(role)
    }
  }

  struct NoteTabOverflowButton: View {
    @Environment(\.fleckUIFont) private var uiFont
    @State private var presented: Bool?

    let hiddenCount: Int
    let chrome: NotesSolidChrome
    let palette: NoteTabPalette
    let selectedID: UUID?
    let entries: () -> [NoteTabOverflowMenu.Entry]
    let select: (UUID) -> Void

    var body: some View {
      let shape = RoundedRectangle(cornerRadius: 6)
      let open = presented != nil
      Button {
        presented = open ? nil : true
      } label: {
        HStack(spacing: 5) {
          Text("+\(hiddenCount)")
            .font(uiFont.font(size: 12, weight: .semibold))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.75)
          Image(systemName: "chevron.down")
            .font(.system(size: 9, weight: .semibold))
            .accessibilityHidden(true)
        }
        .foregroundStyle(palette.menuInk)
        .padding(.horizontal, 3)
        .frame(width: NoteTabCompression.overflowWidth, height: NoteTabCompression.tabHeight)
        .background(open ? palette.pressedTrigger : palette.trigger, in: shape)
        .overlay { shape.strokeBorder(open ? palette.pressedOutline : palette.outline).allowsHitTesting(false) }
        .contentShape(shape)
      }
      .buttonStyle(.plain)
      .fleckHoverFill(in: shape, isAllowed: !open)
      .background {
        if open {
          NotesAnchoredPanel(
            item: $presented, chrome: chrome, theme: palette.theme,
            followsThemeAppearance: true, surfaceColor: palette.menuSurface,
            outlineColor: palette.menuOutline, placementGap: 18
          ) { _ in
            NoteTabOverflowMenu(entries: entries(), selectedID: selectedID) { id in
              presented = nil
              select(id)
            }
          }
          .allowsHitTesting(false)
          .accessibilityHidden(true)
        }
      }
      .onKeyPress(.downArrow) {
        presented = true
        return .handled
      }
      .accessibilityLabel("Show open notes")
      .accessibilityValue("\(hiddenCount) hidden")
      .accessibilityIdentifier("note-tab-overflow")
      .help("Show open notes")
    }
  }

  struct NoteTabMenuFocus: Equatable {
    var focusedID: UUID?

    func index(in ids: [UUID]) -> Int? {
      guard let focusedID else { return nil }
      return ids.firstIndex(of: focusedID)
    }

    func activationTarget(in ids: [UUID], selectedID: UUID?) -> UUID? {
      if let focusedID, ids.contains(focusedID) { return focusedID }
      if let selectedID, ids.contains(selectedID) { return selectedID }
      return nil
    }

    mutating func move(by offset: Int, in ids: [UUID], selectedID: UUID?) {
      guard !ids.isEmpty else { return }
      let origin: Int
      if let index = index(in: ids) {
        origin = index
      } else if let selectedID, let index = ids.firstIndex(of: selectedID) {
        origin = index
      } else {
        origin = offset > 0 ? -1 : ids.count
      }
      focusedID = ids[min(max(origin + offset, 0), ids.count - 1)]
    }

    mutating func reconcile(in ids: [UUID], selectedID: UUID?) {
      guard let focusedID, !ids.contains(focusedID) else { return }
      if let selectedID, ids.contains(selectedID) {
        self.focusedID = selectedID
      } else {
        self.focusedID = nil
      }
    }
  }

  struct NoteTabOverflowMenu: View {
    struct Entry: Identifiable {
      let id: UUID
      let title: String
    }

    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.fleckThemeSnapshot) private var theme
    @FocusState private var isFocused: Bool
    @State private var focus = NoteTabMenuFocus()

    let entries: [Entry]
    let selectedID: UUID?
    let select: (UUID) -> Void

    var body: some View {
      let palette = NoteTabPalette(theme: theme)
      VStack(spacing: 2) {
        HStack {
          Text("Open notes")
          Spacer(minLength: 8)
          Text(entries.count, format: .number)
            .monospacedDigit()
            .accessibilityLabel("\(entries.count) open notes")
        }
        .font(uiFont.font(size: 12, weight: .medium))
        .foregroundStyle(palette.caption)
        .padding(.horizontal, 9)
        .padding(.top, 3)
        .padding(.bottom, 6)

        ScrollViewReader { proxy in
          ScrollView {
            LazyVStack(spacing: 2) {
              ForEach(entries) { entry in
                row(entry, focused: focus.focusedID == entry.id, palette: palette)
              }
            }
          }
          .scrollIndicators(entries.count > 8 ? .automatic : .hidden)
          .frame(height: CGFloat(min(entries.count, 8)) * 32 - (entries.isEmpty ? 0 : 2))
          .onAppear {
            if entries.count > 8, let id = focus.focusedID ?? selectedID {
              proxy.scrollTo(id)
            }
          }
          .onChange(of: focus.focusedID) { _, id in
            if let id, entries.contains(where: { $0.id == id }) {
              proxy.scrollTo(id)
            }
          }
          .onChange(of: entryIDs) { _, ids in
            focus.reconcile(in: ids, selectedID: selectedID)
            if let id = focus.focusedID ?? selectedID, ids.contains(id) {
              proxy.scrollTo(id)
            }
          }
        }
      }
      .padding(8)
      .frame(width: 278)
      .focusable()
      .focusEffectDisabled()
      .focused($isFocused)
      .defaultFocus($isFocused, true)
      .onKeyPress(.upArrow) { moveFocus(by: -1) }
      .onKeyPress(.downArrow) { moveFocus(by: 1) }
      .onKeyPress(.return) {
        guard let id = focus.activationTarget(in: entryIDs, selectedID: selectedID) else {
          return .ignored
        }
        select(id)
        return .handled
      }
      .accessibilityIdentifier("note-tab-overflow-menu")
    }

    private var entryIDs: [UUID] { entries.map(\.id) }

    private func row(_ entry: Entry, focused: Bool, palette: NoteTabPalette) -> some View {
      let selected = entry.id == selectedID
      let shape = RoundedRectangle(cornerRadius: 5)
      return Button {
        select(entry.id)
      } label: {
        HStack(spacing: 8) {
          Image(systemName: "checkmark")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(palette.checkmark)
            .frame(width: 16, height: 16)
            .opacity(selected ? 1 : 0)
            .accessibilityHidden(true)
          Text(entry.title)
            .font(uiFont.font(size: 13, weight: selected ? .medium : .regular))
            .foregroundStyle(selected ? palette.selectedInk : palette.menuInk)
              .lineLimit(1)
              .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 9)
        .frame(height: 30)
        .background(selected ? palette.selection : .clear, in: shape)
        .contentShape(shape)
        .overlay {
          if focused {
            shape.strokeBorder(theme.color(.focusRing), lineWidth: 2)
              .allowsHitTesting(false)
          }
        }
      }
      .buttonStyle(.plain)
      .fleckHoverFill(in: shape, isAllowed: !selected)
      .accessibilityLabel(entry.title)
      .accessibilityAddTraits(selected ? .isSelected : [])
      .accessibilityIdentifier("note-tab-overflow-item-\(entry.id.uuidString)")
      .help(entry.title)
    }

    private func moveFocus(by offset: Int) -> KeyPress.Result {
      guard !entries.isEmpty else { return .ignored }
      focus.move(by: offset, in: entryIDs, selectedID: selectedID)
      return .handled
    }
  }
#endif
