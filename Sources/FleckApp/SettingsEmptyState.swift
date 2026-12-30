#if os(macOS)
  import SwiftUI

  struct SettingsEmptyState: View {
    enum Art {
      case symbol(String)
      case correction(heard: String, written: String)
    }

    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var actionFocused: Bool

    let art: Art
    let title: String
    let detail: String
    var detailWidth: CGFloat = 330
    var actionTitle: String? = nil
    var actionID: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
      VStack(spacing: 16) {
        illustration
          .accessibilityHidden(true)
        VStack(spacing: 5) {
          Text(title)
            .font(font(15, weight: .semibold))
            .foregroundStyle(theme.color(.textPrimary))
          Text(detail)
            .font(font(13))
            .foregroundStyle(theme.color(.textSecondary))
            .frame(maxWidth: detailWidth)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)

        if let actionTitle, let action {
          let button = Button(action: action) {
            Text(actionTitle)
              .font(font(12.5))
              .foregroundStyle(theme.color(.textPrimary))
              .padding(.horizontal, 10)
              .padding(.vertical, 3)
              .frame(minHeight: 28)
              .background(theme.color(.raised), in: RoundedRectangle(cornerRadius: 7))
              .overlay {
                RoundedRectangle(cornerRadius: 7)
                  .strokeBorder(theme.increasedContrast ? theme.color(.border) : SettingsPaperStyle.seam(theme))
                  .allowsHitTesting(false)
                  .accessibilityHidden(true)
              }
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .focused($actionFocused)
          .focusEffectDisabled()
          .fleckNeutralControlOutline(isFocused: actionFocused, cornerRadius: 7)
          if let actionID {
            button.accessibilityIdentifier(actionID)
          } else {
            button
          }
        }
      }
      .padding(.horizontal, 16)
      .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var illustration: some View {
      switch art {
      case .symbol(let name):
        Image(systemName: name)
          .font(.system(size: SettingsPaperStyle.scaled(26, for: typeSize)))
          .foregroundStyle(theme.color(.textSecondary))
          .frame(minHeight: 32)
      case .correction(let heard, let written):
        ViewThatFits(in: .horizontal) {
          HStack(spacing: 12) {
            heardWord(heard)
            arrow("arrow.right")
            writtenWord(written)
          }
          .fixedSize(horizontal: true, vertical: false)

          VStack(spacing: 6) {
            heardWord(heard)
            arrow("arrow.down")
            writtenWord(written)
          }
          .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(SettingsPaperStyle.group(theme), in: RoundedRectangle(cornerRadius: 9))
      }
    }

    private func heardWord(_ word: String) -> some View {
      Text(word)
        .font(font(15))
        .strikethrough()
        .foregroundStyle(theme.color(.textSecondary))
    }

    private func writtenWord(_ word: String) -> some View {
      Text(word)
        .font(font(15, weight: .medium))
        .foregroundStyle(theme.color(.textPrimary))
    }

    private func arrow(_ name: String) -> some View {
      Image(systemName: name)
        .font(.system(size: SettingsPaperStyle.scaled(11, for: typeSize), weight: .semibold))
        .foregroundStyle(theme.color(.textSecondary))
    }

    private func font(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
      uiFont.font(size: SettingsPaperStyle.scaled(size, for: typeSize), weight: weight)
    }
  }
#endif
