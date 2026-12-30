#if os(macOS)
  import AppKit
  import SwiftUI
  import FleckCore

  struct NotesConfirmationCard<Actions: View>: View {
    let theme: FleckThemeSnapshot
    let title: String
    let message: String
    var scrollsMessage = false
    var fitsMessage = false
    @ViewBuilder let actions: Actions

    var body: some View {
      let shape = RoundedRectangle(cornerRadius: 12)
      return VStack(spacing: 0) {
        VStack(alignment: .leading, spacing: 22) {
          Text(title)
            .font(.system(size: 17, weight: .medium))
            .tracking(0.3)
            .foregroundStyle(NotesConfirmationStyle.color("#ECEEF1", .textPrimary, theme: theme))
            .accessibilityAddTraits(.isHeader)
          let detail = Text(message)
            .font(.system(size: 14))
            .lineSpacing(3)
            .foregroundStyle(NotesConfirmationStyle.color("#C3C8D0", .textSecondary, theme: theme))
          if scrollsMessage {
            ScrollView { detail.frame(maxWidth: .infinity, alignment: .leading) }
              .padding(.bottom, 8)
          } else {
            detail.padding(.bottom, fitsMessage ? 22 : 0)
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 24)
        .padding(.top, 23)

        Rectangle().fill(NotesConfirmationStyle.color("#464A52", .border, theme: theme))
          .frame(height: 1).accessibilityHidden(true)

        HStack(spacing: 12) {
          actions
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 18)
        .frame(height: 70, alignment: .top)
        .background(NotesConfirmationStyle.color("#25282C", .sidebar, theme: theme))
      }
      .frame(maxWidth: 388)
      .frame(height: fitsMessage ? nil : 196)
      .fixedSize(horizontal: false, vertical: fitsMessage)
      .background(NotesConfirmationStyle.color("#292C31", .card, theme: theme))
      .clipShape(shape)
      .overlay {
        shape.strokeBorder(NotesConfirmationStyle.color("#53575F", .border, theme: theme), lineWidth: 1)
          .allowsHitTesting(false)
      }
      .shadow(color: .black.opacity(119.0 / 255), radius: 20, y: 14)
      .environment(\.fleckThemeSnapshot, theme)
      .accessibilityElement(children: .contain)
    }
  }

  @MainActor
  enum NotesConfirmationStyle {
    static func color(_ dark: String, _ role: FleckThemeColor, theme: FleckThemeSnapshot) -> Color {
      SettingsPaperStyle.color(Color(nsColor: NSColor(hex: dark)!), fallback: role, theme: theme)
    }

    static func neutral(_ theme: FleckThemeSnapshot) -> NotesSolidActionStyle {
      NotesSolidActionStyle(
        width: 164, height: 32, ink: color("#ECEEF1", .textPrimary, theme: theme),
        surface: color("#35383E", .raised, theme: theme),
        outline: color("#464A51", .border, theme: theme)
      )
    }

    static func destructive(_ theme: FleckThemeSnapshot) -> NotesSolidActionStyle {
      let fill = SettingsPaperStyle.usesMonochromeInk(theme)
        ? NSColor(hex: "#B93946")! : theme.nsColor(.error)
      return NotesSolidActionStyle(
        width: 164, height: 32,
        ink: Color(nsColor: FleckColorContrast.accessibleForeground(.white, against: fill)),
        surface: Color(nsColor: fill), outline: color("#D15560", .error, theme: theme)
      )
    }
  }
#endif
