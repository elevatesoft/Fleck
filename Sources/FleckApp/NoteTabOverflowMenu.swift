#if os(macOS)
  import AppKit
  import FleckCore
  import SwiftUI

  struct NoteTabPalette {
    let theme: FleckThemeSnapshot

    private var matchesPaper: Bool {
      theme.appearance == .dark && theme.colorTheme == .oled
        && theme.notesSolidTheme == nil && !theme.increasedContrast
    }

    var strip: Color { color("#09090B", .window) }
    var inactive: Color { color("#1C1C20", .capsuleSurface) }
    var inactiveInk: Color { color("#D2D3D9", .textPrimary) }
    var outline: Color { color("#303038", .border) }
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

  struct NoteTabOverflowMenu: View {
    struct Entry: Identifiable {
      let id: UUID
      let title: String
    }

    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.fleckThemeSnapshot) private var theme
    @FocusState private var isFocused: Bool
    @State private var focusedIndex: Int?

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
              ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                row(entry, focused: focusedIndex == index, palette: palette)
              }
            }
          }
          .scrollIndicators(entries.count > 8 ? .automatic : .hidden)
          .frame(height: CGFloat(min(entries.count, 8)) * 32 - (entries.isEmpty ? 0 : 2))
          .onChange(of: focusedIndex) { _, index in
            if let index, entries.indices.contains(index) {
              proxy.scrollTo(entries[index].id)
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
        guard let index = focusedIndex ?? entries.firstIndex(where: { $0.id == selectedID }),
          entries.indices.contains(index) else { return .ignored }
        select(entries[index].id)
        return .handled
      }
      .accessibilityIdentifier("note-tab-overflow-menu")
    }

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
      let origin = focusedIndex ?? entries.firstIndex(where: { $0.id == selectedID })
        ?? (offset > 0 ? -1 : entries.count)
      focusedIndex = min(max(origin + offset, 0), entries.count - 1)
      return .handled
    }
  }
#endif
