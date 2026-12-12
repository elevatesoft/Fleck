#if os(macOS)
  import FleckCore
  import SwiftUI

  struct NoteTabOverflowButton: View {
    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var menu = NotesOverflowMenu()

    let hiddenCount: Int
    let theme: FleckThemeSnapshot
    let notes: [Note]
    let visibleRange: Range<Int>
    let selectedID: UUID?
    let select: (UUID) -> Void

    var body: some View {
      let shape = Capsule()
      Button(action: presentMenu) {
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
        .foregroundStyle(theme.color(.textPrimary))
        .padding(.horizontal, 3)
        .frame(width: NoteTabCompression.overflowWidth, height: NoteTabCompression.tabHeight)
        .background(NotesOverflowMenuAnchor(menu: menu).accessibilityHidden(true))
        .contentShape(shape)
      }
      .buttonStyle(.plain)
      .fleckHoverFill(in: shape)
      .onKeyPress(.downArrow) {
        presentMenu()
        return .handled
      }
      .accessibilityLabel("Show open notes")
      .accessibilityValue("\(hiddenCount) hidden")
      .accessibilityHint("Opens a menu of hidden notes")
      .accessibilityIdentifier("note-tab-overflow")
      .help("Show open notes")
    }

    private func presentMenu() {
      menu.present(
        Self.items(for: notes, visibleRange: visibleRange, selectedID: selectedID, select: select),
        title: "Open notes", rightAligned: layoutDirection == .leftToRight, isCurrent: { true }
      )
    }

    static func items(
      for notes: [Note], visibleRange: Range<Int>, selectedID: UUID?, select: @escaping (UUID) -> Void
    ) -> [NotesCascadeItem] {
      notes.enumerated().compactMap { index, note in
        let selected = note.id == selectedID
        guard selected || !visibleRange.contains(index) else { return nil }
        return NotesCascadeItem(note.displayTitle, isSelected: selected) { select(note.id) }
      }
    }
  }
#endif
