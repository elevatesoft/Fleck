import Foundation

public enum FleckColorTheme: String, Codable, CaseIterable, Identifiable, Sendable {
  case monochrome
  case capy
  case absolutely
  case oled
  case codex
  case github
  case linear
  case notion

  public var id: Self { self }

  public var title: String {
    switch self {
    case .monochrome: "Fleck Monochrome"
    case .capy: "Capy"
    case .absolutely: "Absolutely"
    case .oled: "OLED"
    case .codex: "Codex"
    case .github: "GitHub"
    case .linear: "Linear"
    case .notion: "Notion"
    }
  }
}

public enum FleckThemeAppearance: String, Codable, CaseIterable, Sendable {
  case light
  case dark
}

public enum FleckThemeColor: String, CaseIterable, Sendable {
  case window
  case sidebar
  case editorOpaque
  case card
  case raised
  case border
  case textPrimary
  case textSecondary
  case caption
  case selectionFill
  case selectionText
  case accent
  case accentText
  case hoverFill
  case focusRing
  case link
  case success
  case warning
  case error
  case capsuleSurface
  case capsuleText
  case capsuleBorder
}

public struct FleckThemePalette: Equatable, Sendable {
  public let family: FleckColorTheme
  public let appearance: FleckThemeAppearance
  private let colors: [FleckThemeColor: String]

  public subscript(_ color: FleckThemeColor) -> String {
    colors[color]!
  }

  package func replacing(_ overrides: [FleckThemeColor: String]) -> Self {
    Self(
      family: family,
      appearance: appearance,
      colors: colors.merging(overrides) { _, replacement in replacement }
    )
  }

  public static func resolve(
    family: FleckColorTheme,
    appearance: FleckThemeAppearance
  ) -> Self {
    let isDark = appearance == .dark
    let values: [FleckThemeColor: (String, String)] = [
      .window: ("#FFFFFF", "#18191A"),
      .sidebar: ("#F2F4F6", "#222426"),
      .editorOpaque: ("#FFFFFF", "#191A1B"),
      .card: ("#FFFFFF", "#212224"),
      .raised: ("#FFFFFF", "#2B2D30"),
      .border: ("#767C82", "#888D92"),
      .textPrimary: ("#17191C", "#F2F2F0"),
      .textSecondary: ("#515960", "#BCC0C3"),
      .caption: ("#535B62", "#AEB3B7"),
      .selectionFill: ("#D8DBDE", "#3B3E42"),
      .selectionText: ("#17191C", "#F5F5F2"),
      .accent: ("#42474D", "#D4D7DA"),
      .accentText: ("#FFFFFF", "#202224"),
      .hoverFill: ("#E7EAED", "#2A2C2F"),
      .focusRing: ("#42474D", "#D4D7DA"),
      .link: ("#42474D", "#D4D7DA"),
      .success: ("#216E3A", "#77D99B"),
      .warning: ("#825300", "#FFD166"),
      .error: ("#B42318", "#FF8580"),
      .capsuleSurface: ("#FFFFFF", "#242628"),
      .capsuleText: ("#17191C", "#F2F2F0"),
      .capsuleBorder: ("#767C82", "#888D92"),
    ]
    let colors = values.mapValues { isDark ? $0.1 : $0.0 }

    switch family {
    case .monochrome:
      return Self(family: family, appearance: appearance, colors: colors)
    case .capy:
      return Self(family: family, appearance: appearance, colors: Self.colors(
        window: ("#FFFFFF", "#181818"), sidebar: ("#F4F4F4", "#222222"),
        editorOpaque: ("#FFFFFF", "#191919"), card: ("#FFFFFF", "#242424"),
        raised: ("#FFFFFF", "#2E2E2E"), border: ("#767676", "#909090"),
        textPrimary: ("#191919", "#F2F2F2"), textSecondary: ("#555555", "#C0C0C0"),
        caption: ("#575757", "#B0B0B0"), selectionFill: ("#E4EAFC", "#29324B"),
        selectionText: ("#191919", "#F2F2F2"), accent: ("#3B5DE8", "#456AF6"),
        accentText: ("#FFFFFF", "#FFFFFF"), hoverFill: ("#EAEAEA", "#2D2D2D"),
        focusRing: ("#3B5DE8", "#7699FB"), link: ("#2A44AF", "#7699FB"),
        success: ("#216E3A", "#77D99B"), warning: ("#825300", "#FFD166"),
        error: ("#B42318", "#FF8580"), capsuleSurface: ("#FFFFFF", "#262626"),
        capsuleText: ("#191919", "#F2F2F2"), capsuleBorder: ("#767676", "#909090"),
        isDark: isDark))
    case .absolutely:
      return Self(family: family, appearance: appearance, colors: Self.colors(
        window: ("#FFFFFF", "#191615"), sidebar: ("#F2F4F6", "#211E1D"),
        editorOpaque: ("#FFFFFF", "#1A1716"), card: ("#FFFFFF", "#221F1E"),
        raised: ("#FFFFFF", "#2E2B2A"), border: ("#767C82", "#868280"),
        textPrimary: ("#17191C", "#F9F5F3"), textSecondary: ("#515960", "#C5C1BF"),
        caption: ("#535B62", "#B5B1AF"), selectionFill: ("#E1DDDB", "#4E4948"),
        selectionText: ("#17191C", "#F9F5F3"), accent: ("#A33C2D", "#FF9B7A"),
        accentText: ("#FFFFFF", "#33150E"), hoverFill: ("#E7EAED", "#2A2624"),
        focusRing: ("#A33C2D", "#FF9B7A"), link: ("#A33C2D", "#FF9B7A"),
        success: ("#216E3A", "#77D99B"), warning: ("#825300", "#FFD166"),
        error: ("#B42318", "#FF8580"), capsuleSurface: ("#FFFFFF", "#242120"),
        capsuleText: ("#17191C", "#F9F5F3"), capsuleBorder: ("#767C82", "#868280"),
        isDark: isDark))
    case .oled:
      return Self(family: family, appearance: appearance, colors: Self.colors(
        window: ("#FFFFFF", "#000000"), sidebar: ("#F2F4F6", "#0B0B0C"),
        editorOpaque: ("#FFFFFF", "#000000"), card: ("#FFFFFF", "#000000"),
        raised: ("#FFFFFF", "#151517"), border: ("#767C82", "#777777"),
        textPrimary: ("#17191C", "#F5F5F7"), textSecondary: ("#515960", "#C3C3C8"),
        caption: ("#535B62", "#B1B1B8"), selectionFill: ("#DCE4EF", "#223957"),
        selectionText: ("#182432", "#F4F8FF"), accent: ("#344554", "#A8C7FA"),
        accentText: ("#FFFFFF", "#111A26"), hoverFill: ("#E7EAED", "#151517"),
        focusRing: ("#344554", "#A8C7FA"), link: ("#344554", "#A8C7FA"),
        success: ("#216E3A", "#77D99B"), warning: ("#825300", "#FFD166"),
        error: ("#B42318", "#FF8580"), capsuleSurface: ("#FFFFFF", "#101012"),
        capsuleText: ("#17191C", "#F5F5F7"), capsuleBorder: ("#767C82", "#777777"),
        isDark: isDark))
    case .codex:
      return Self(family: family, appearance: appearance, colors: Self.colors(
        window: ("#FFFFFF", "#16181A"), sidebar: ("#F2F4F6", "#202224"),
        editorOpaque: ("#FFFFFF", "#17191B"), card: ("#FFFFFF", "#222426"),
        raised: ("#FFFFFF", "#323436"), border: ("#767C82", "#8D9193"),
        textPrimary: ("#17191C", "#F2F6F8"), textSecondary: ("#515960", "#C1C5C7"),
        caption: ("#535B62", "#B4B8BA"), selectionFill: ("#DADEE0", "#414547"),
        selectionText: ("#17191C", "#F2F6F8"), accent: ("#0D648B", "#83D1F1"),
        accentText: ("#FFFFFF", "#12303B"), hoverFill: ("#E7EAED", "#323638"),
        focusRing: ("#0D648B", "#83D1F1"), link: ("#0D648B", "#83D1F1"),
        success: ("#216E3A", "#77D99B"), warning: ("#825300", "#FFD166"),
        error: ("#B42318", "#FF8580"), capsuleSurface: ("#FFFFFF", "#222426"),
        capsuleText: ("#17191C", "#F2F6F8"), capsuleBorder: ("#767C82", "#8D9193"),
        isDark: isDark))
    case .github:
      return Self(family: family, appearance: appearance, colors: Self.colors(
        window: ("#FFFFFF", "#0F1113"), sidebar: ("#F2F4F6", "#191B1D"),
        editorOpaque: ("#FFFFFF", "#0F1113"), card: ("#FFFFFF", "#191B1D"),
        raised: ("#FFFFFF", "#242628"), border: ("#767C82", "#909396"),
        textPrimary: ("#17191C", "#F3F6F9"), textSecondary: ("#515960", "#B6B9BC"),
        caption: ("#535B62", "#ABAEB1"), selectionFill: ("#DBDEE1", "#393C3F"),
        selectionText: ("#17191C", "#F3F6F9"), accent: ("#135FA7", "#79C0FF"),
        accentText: ("#FFFFFF", "#10243A"), hoverFill: ("#E7EAED", "#25272B"),
        focusRing: ("#135FA7", "#79C0FF"), link: ("#135FA7", "#79C0FF"),
        success: ("#216E3A", "#77D99B"), warning: ("#825300", "#FFD166"),
        error: ("#B42318", "#FF8580"), capsuleSurface: ("#FFFFFF", "#191B1D"),
        capsuleText: ("#17191C", "#F3F6F9"), capsuleBorder: ("#767C82", "#909396"),
        isDark: isDark))
    case .linear:
      return Self(family: family, appearance: appearance, colors: Self.colors(
        window: ("#FFFFFF", "#161619"), sidebar: ("#F2F4F6", "#1F1F23"),
        editorOpaque: ("#FFFFFF", "#17171A"), card: ("#FFFFFF", "#202024"),
        raised: ("#FFFFFF", "#2D2D31"), border: ("#767C82", "#8C8C92"),
        textPrimary: ("#17191C", "#F2F2F7"), textSecondary: ("#515960", "#C0BFC5"),
        caption: ("#535B62", "#AEADB3"), selectionFill: ("#DEDDE3", "#3F3E44"),
        selectionText: ("#17191C", "#F2F2F7"), accent: ("#5547A5", "#C0B6FF"),
        accentText: ("#FFFFFF", "#231A4E"), hoverFill: ("#E7EAED", "#2A2A30"),
        focusRing: ("#5547A5", "#C0B6FF"), link: ("#5547A5", "#C0B6FF"),
        success: ("#216E3A", "#77D99B"), warning: ("#825300", "#FFD166"),
        error: ("#B42318", "#FF8580"), capsuleSurface: ("#FFFFFF", "#202024"),
        capsuleText: ("#17191C", "#F2F2F7"), capsuleBorder: ("#767C82", "#8C8C92"),
        isDark: isDark))
    case .notion:
      return Self(family: family, appearance: appearance, colors: Self.colors(
        window: ("#FFFFFF", "#16191A"), sidebar: ("#F2F4F6", "#1F2223"),
        editorOpaque: ("#FFFFFF", "#171A1B"), card: ("#FFFFFF", "#1F2223"),
        raised: ("#FFFFFF", "#2B2E2F"), border: ("#767C82", "#8B8F91"),
        textPrimary: ("#17191C", "#F3F5F4"), textSecondary: ("#515960", "#BAC0BE"),
        caption: ("#535B62", "#ABB1AF"), selectionFill: ("#DBDEE1", "#404346"),
        selectionText: ("#17191C", "#F3F5F4"), accent: ("#365978", "#91C8F2"),
        accentText: ("#FFFFFF", "#142536"), hoverFill: ("#E7EAED", "#2A2E30"),
        focusRing: ("#365978", "#91C8F2"), link: ("#365978", "#91C8F2"),
        success: ("#216E3A", "#77D99B"), warning: ("#825300", "#FFD166"),
        error: ("#B42318", "#FF8580"), capsuleSurface: ("#FFFFFF", "#1F2223"),
        capsuleText: ("#17191C", "#F3F5F4"), capsuleBorder: ("#767C82", "#8B8F91"),
        isDark: isDark))
    }
  }

  private init(
    family: FleckColorTheme,
    appearance: FleckThemeAppearance,
    colors: [FleckThemeColor: String]
  ) {
    self.family = family
    self.appearance = appearance
    self.colors = colors
  }

  private static func colors(
    window: (String, String), sidebar: (String, String),
    editorOpaque: (String, String), card: (String, String),
    raised: (String, String), border: (String, String),
    textPrimary: (String, String), textSecondary: (String, String),
    caption: (String, String), selectionFill: (String, String),
    selectionText: (String, String), accent: (String, String),
    accentText: (String, String), hoverFill: (String, String),
    focusRing: (String, String), link: (String, String),
    success: (String, String), warning: (String, String), error: (String, String),
    capsuleSurface: (String, String), capsuleText: (String, String),
    capsuleBorder: (String, String), isDark: Bool
  ) -> [FleckThemeColor: String] {
    [
      .window: isDark ? window.1 : window.0,
      .sidebar: isDark ? sidebar.1 : sidebar.0,
      .editorOpaque: isDark ? editorOpaque.1 : editorOpaque.0,
      .card: isDark ? card.1 : card.0,
      .raised: isDark ? raised.1 : raised.0,
      .border: isDark ? border.1 : border.0,
      .textPrimary: isDark ? textPrimary.1 : textPrimary.0,
      .textSecondary: isDark ? textSecondary.1 : textSecondary.0,
      .caption: isDark ? caption.1 : caption.0,
      .selectionFill: isDark ? selectionFill.1 : selectionFill.0,
      .selectionText: isDark ? selectionText.1 : selectionText.0,
      .accent: isDark ? accent.1 : accent.0,
      .accentText: isDark ? accentText.1 : accentText.0,
      .hoverFill: isDark ? hoverFill.1 : hoverFill.0,
      .focusRing: isDark ? focusRing.1 : focusRing.0,
      .link: isDark ? link.1 : link.0,
      .success: isDark ? success.1 : success.0,
      .warning: isDark ? warning.1 : warning.0,
      .error: isDark ? error.1 : error.0,
      .capsuleSurface: isDark ? capsuleSurface.1 : capsuleSurface.0,
      .capsuleText: isDark ? capsuleText.1 : capsuleText.0,
      .capsuleBorder: isDark ? capsuleBorder.1 : capsuleBorder.0,
    ]
  }
}
