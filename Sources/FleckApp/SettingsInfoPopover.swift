#if os(macOS)
  import AppKit
  import FleckCore
  import SwiftUI

  struct SettingsRowInfo: Equatable {
    let headline: String
    let summary: String
    let includedTitle: String
    let included: [String]
    let excludedTitle: String
    let excluded: [String]
    let footnote: String

    var spokenText: String {
      [
        headline + ".", summary,
        "\(includedTitle): \(included.joined(separator: ", ")).",
        "\(excludedTitle): \(excluded.joined(separator: ", ")).",
        footnote,
      ].joined(separator: " ")
    }

    static let usageReports = SettingsRowInfo(
      headline: "Used only to improve Fleck",
      summary: "Reports show where the app goes wrong or runs slowly, and what to fix next. Nothing else.",
      includedTitle: "Sent",
      included: [
        "Feature and activity counts", "How long Fleck is in use", "Speed of launch, search, saves",
        "Freezes and failed saves",
        "Rough install age", "App and macOS version, date",
      ],
      excludedTitle: "Never sent",
      excluded: ["Notes or search text", "File paths", "Recordings or transcripts", "An ID for you or your Mac"],
      footnote: "Each report gets a new random ID. PostHog sees your IP address when Fleck connects; Fleck asks it not to look up a location."
    )
  }

  struct SettingsInfoButton: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckUIFont) private var uiFont
    @ScaledMetric(relativeTo: .callout) private var glyphSize = 12.5
    @ScaledMetric(relativeTo: .body) private var buttonSize = 20
    @State private var isHovering = false
    @State private var isPinned = false
    @FocusState private var isFocused: Bool
    let title: String
    let info: SettingsRowInfo

    var body: some View {
      Button {
        if isPinned {
          isPinned = false
          isHovering = false
        } else {
          isPinned = true
        }
      } label: {
        Image(systemName: "info.circle")
          .font(.system(size: glyphSize, weight: .regular))
          .foregroundStyle(isActive ? SettingsPaperStyle.title(theme) : SettingsPaperStyle.secondary(theme))
          .frame(width: buttonSize, height: buttonSize)
          .background(Circle().fill(isActive ? SettingsPaperStyle.selected(theme) : .clear))
          .contentShape(Circle())
      }
      .buttonStyle(.plain)
      .focused($isFocused)
      .onHover { isHovering = $0 }
      .onChange(of: isFocused) { _, focused in
        if !focused { isPinned = false }
      }
      .background {
        SettingsReadinessPanel(
          isPresented: Binding(
            get: { isActive },
            set: { presented in
              guard !presented else { return }
              isPinned = false
              isHovering = false
            }
          ),
          appearance: theme.appearance == .dark ? .darkAqua : .aqua,
          surface: paper("#303030", fallback: .card),
          outline: theme.increasedContrast ? theme.color(.border) : paper("#4A4A4A", fallback: .border),
          announcement: info.spokenText,
          width: 396,
          takesFocus: false,
          probeIdentifier: "settings-row-info-popover",
          title: "About \(title)",
          onEscape: {
            isPinned = false
            isHovering = false
          }
        ) {
          SettingsInfoPopoverContent(info: info)
            .environment(\.fleckThemeSnapshot, theme)
            .environment(\.fleckUIFont, uiFont)
        }
        .padding(EdgeInsets(top: 0, leading: -12, bottom: -2, trailing: 0))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
      }
      .accessibilityLabel("About \(title)")
      .accessibilityValue(info.spokenText)
    }

    private var isActive: Bool { isHovering || isPinned }

    private func paper(_ hex: String, fallback: FleckThemeColor) -> Color {
      SettingsPaperStyle.color(Color(nsColor: NSColor(hex: hex)!), fallback: fallback, theme: theme)
    }
  }

  struct SettingsInfoPopoverContent: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckUIFont) private var uiFont
    @ScaledMetric(relativeTo: .body) private var headlineSize = 13
    @ScaledMetric(relativeTo: .callout) private var bodySize = 12
    @ScaledMetric(relativeTo: .caption) private var captionSize = 11
    let info: SettingsRowInfo

    var body: some View {
      VStack(alignment: .leading, spacing: 12) {
        VStack(alignment: .leading, spacing: 5) {
          Text(info.headline)
            .font(uiFont.font(size: headlineSize, weight: .semibold))
            .foregroundStyle(SettingsPaperStyle.title(theme))
          Text(info.summary)
            .font(uiFont.font(size: bodySize))
            .foregroundStyle(SettingsPaperStyle.secondary(theme))
            .lineSpacing(2)
        }
        HStack(alignment: .top, spacing: 20) {
          column(info.includedTitle, info.included)
          column(info.excludedTitle, info.excluded)
        }
        Text(info.footnote)
          .font(uiFont.font(size: captionSize))
          .foregroundStyle(caption)
          .lineSpacing(2)
          .padding(.top, 10)
          .frame(maxWidth: .infinity, alignment: .leading)
          .overlay(alignment: .top) {
            Rectangle().fill(divider).frame(height: 1)
          }
      }
      .fixedSize(horizontal: false, vertical: true)
      .padding(EdgeInsets(top: 14, leading: 16, bottom: 12, trailing: 16))
      .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func column(_ heading: String, _ items: [String]) -> some View {
      VStack(alignment: .leading, spacing: 6) {
        Text(heading)
          .font(uiFont.font(size: captionSize, weight: .semibold))
          .foregroundStyle(caption)
        ForEach(items, id: \.self) { item in
          Text(item)
            .font(uiFont.font(size: bodySize))
            .foregroundStyle(SettingsPaperStyle.title(theme))
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var caption: Color {
      SettingsPaperStyle.color(Color(nsColor: NSColor(hex: "#8F8F8A")!), fallback: .caption, theme: theme)
    }

    private var divider: Color {
      SettingsPaperStyle.color(Color(nsColor: NSColor(hex: "#3C3C3C")!), fallback: .border, theme: theme)
    }
  }
#endif
