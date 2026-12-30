#if os(macOS)
  import SwiftUI

  struct SettingsInlineEmptyState: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var actionFocused: Bool
    let symbol: String
    let title: String
    let detail: String
    var actionTitle: String? = nil
    var actionID: String? = nil
    var drawsCard = true
    var action: (() -> Void)? = nil

    var body: some View {
      let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
      HStack(spacing: 12) {
        Image(systemName: symbol)
          .font(.system(size: 16, weight: .medium))
          .foregroundStyle(theme.color(.textSecondary))
          .frame(width: 16)
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 2) {
          Text(title)
            .font(uiFont.font(size: SettingsPaperStyle.scaled(13, for: typeSize), weight: .medium))
            .foregroundStyle(theme.color(.textPrimary))
          Text(detail)
            .font(uiFont.font(size: SettingsPaperStyle.scaled(11, for: typeSize)))
            .foregroundStyle(theme.color(.textSecondary))
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        if let actionTitle, let action {
          let button = Button(action: action) {
            Text(actionTitle)
              .font(uiFont.font(size: SettingsPaperStyle.scaled(12, for: typeSize)))
              .foregroundStyle(theme.color(.textPrimary))
              .padding(.horizontal, 10)
              .frame(minHeight: 24)
              .background(theme.color(.raised), in: RoundedRectangle(cornerRadius: 6))
              .overlay {
                RoundedRectangle(cornerRadius: 6)
                  .strokeBorder(theme.increasedContrast ? theme.color(.border) : SettingsPaperStyle.seam(theme))
                  .allowsHitTesting(false)
              }
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .fixedSize(horizontal: true, vertical: false)
          .focused($actionFocused)
          .fleckNeutralControlOutline(isFocused: actionFocused, cornerRadius: 6)
          if let actionID {
            button.accessibilityIdentifier(actionID)
          } else {
            button
          }
        }
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 12)
      .frame(maxWidth: .infinity, minHeight: 62, alignment: .leading)
      .background(drawsCard ? SettingsPaperStyle.group(theme) : .clear, in: shape)
      .overlay {
        if drawsCard {
          shape.strokeBorder(SettingsPaperStyle.usesMonochromeInk(theme)
            ? SettingsPaperStyle.seam(theme) : SettingsDropdownStyle.edge(theme))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
      }
    }
  }
#endif
