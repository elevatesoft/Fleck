#if os(macOS)
  import FleckCore
  import SwiftUI

  struct NotesSolidPaint: Equatable {
    private let canvas: String
    private let outlineHex: String
    private let separatorHex: String
    private let toolbarHex: String
    private let fieldHex: String
    private let card: String
    private let primary: String
    private let secondary: String
    private let selection: String
    private let accent: String
    private let fontSearchBorderHex: String
    private let fontSelectionHex: String
    private let searchOutlineHex: String
    private let saveSurfaceHex: String
    private let saveErrorHex: String
    private let saveRetryHex: String
    private let bannerSurfaceHex: String
    private let bannerOutlineHex: String
    private let bannerInkHex: String
    private let bannerMuteHex: String
    private let inboxOutlineHex: String

    var outline: Color { Self.color(outlineHex) }
    var separator: Color { Self.color(separatorHex) }
    var toolbarSurface: Color { Self.color(toolbarHex) }
    var toolbarField: Color { Self.color(fieldHex) }
    var popoverSurface: Color { Self.color(card) }
    var primaryInk: Color { Self.color(primary) }
    var secondaryInk: Color { Self.color(secondary) }
    var focusInk: Color { Self.color(accent) }
    var selectionFill: Color { Self.color(selection) }
    var fontSearchSurface: Color { toolbarSurface }
    var fontSearchBorder: Color { Self.color(fontSearchBorderHex) }
    var fontSelection: Color { Self.color(fontSelectionHex) }
    var searchOutline: Color { Self.color(searchOutlineHex) }
    var saveErrorSurface: Color { Self.color(saveSurfaceHex) }
    var saveErrorInk: Color { Self.color(saveErrorHex) }
    var saveRetryInk: Color { Self.color(saveRetryHex) }
    var bannerSurface: Color { Self.color(bannerSurfaceHex) }
    var bannerOutline: Color { Self.color(bannerOutlineHex) }
    var bannerInk: Color { Self.color(bannerInkHex) }
    var bannerMute: Color { Self.color(bannerMuteHex) }
    var inboxSurface: Color { popoverSurface }
    var inboxOutline: Color { Self.color(inboxOutlineHex) }

    static func color(_ hex: String) -> Color {
      let rgb = Color(hex: String(hex.prefix(7)))!
      guard hex.count == 9 else { return rgb }
      return rgb.opacity(Double(UInt8(hex.suffix(2), radix: 16)!) / 255)
    }

    func apply(to theme: FleckThemeSnapshot) -> FleckThemeSnapshot {
      let accentText = FleckColorContrast.accessibleForeground(
        NSColor(hex: primary)!, against: NSColor(hex: accent)!
      )
      return FleckThemeSnapshot(
        revision: theme.revision,
        colorTheme: theme.colorTheme,
        mode: theme.mode,
        appearance: theme.appearance,
        palette: theme.palette.replacing([
          .window: canvas,
          .editorOpaque: canvas,
          .card: card,
          .textPrimary: primary,
          .textSecondary: secondary,
          .caption: secondary,
          .selectionFill: selection,
          .selectionText: primary,
          .accent: accent,
          .accentText: FleckColorHex.hex(from: accentText)!,
          .focusRing: accent,
        ]),
        reduceTransparency: theme.reduceTransparency,
        increasedContrast: theme.increasedContrast,
        notesSolidTheme: theme.notesSolidTheme
      )
    }

    func applyToSettings(_ theme: FleckThemeSnapshot) -> FleckThemeSnapshot {
      let resolved = apply(to: theme)
      let selectedInk = FleckColorContrast.accessibleForeground(
        resolved.nsColor(.textPrimary), against: resolved.nsColor(.selectionFill)
      )
      return FleckThemeSnapshot(
        revision: resolved.revision, colorTheme: resolved.colorTheme, mode: resolved.mode,
        appearance: resolved.appearance,
        palette: resolved.palette.replacing([
          .sidebar: toolbarHex,
          .raised: fieldHex,
          .hoverFill: fontSelectionHex,
          .border: resolved.increasedContrast ? resolved.palette[.border] : outlineHex,
          .selectionText: FleckColorHex.hex(from: selectedInk)!,
          .error: saveErrorHex,
        ]),
        reduceTransparency: resolved.reduceTransparency,
        increasedContrast: resolved.increasedContrast,
        notesSolidTheme: resolved.notesSolidTheme
      )
    }

    static func resolve(family: String, appearance: FleckThemeAppearance) -> Self? {
      switch (family, appearance) {
      case ("monochrome", .light):
        Self(
          canvas: "#FFFFFF", outlineHex: "#D3D5D7", separatorHex: "#DBDDDE",
          toolbarHex: "#F2F4F6", fieldHex: "#FFFFFF", card: "#FFFFFF",
          primary: "#17191C", secondary: "#515960", selection: "#D8DBDE",
          accent: "#42474D", fontSearchBorderHex: "#42474D", fontSelectionHex: "#E7EAED",
          searchOutlineHex: "#00000024", saveSurfaceHex: "#FFFFFF",
          saveErrorHex: "#B42336", saveRetryHex: "#42474D",
          bannerSurfaceHex: "#F0F1F2",
          bannerOutlineHex: "#00000019", bannerInkHex: "#17191C",
          bannerMuteHex: "#54595E", inboxOutlineHex: "#141E281A"
        )
      case ("capy", .dark):
        Self(
          canvas: "#09090A", outlineHex: "#2A2A2B", separatorHex: "#2A2A2B",
          toolbarHex: "#121213", fieldHex: "#222223", card: "#1A1A1B",
          primary: "#EBEBEC", secondary: "#99999A", selection: "#1C294A",
          accent: "#456AF6", fontSearchBorderHex: "#456AF6", fontSelectionHex: "#343435",
          searchOutlineHex: "#FFFFFF24", saveSurfaceHex: "#09090A",
          saveErrorHex: "#FF8580", saveRetryHex: "#D4D7DA",
          bannerSurfaceHex: "#1E1E1F",
          bannerOutlineHex: "#FFFFFF12", bannerInkHex: "#EBEBEC",
          bannerMuteHex: "#BEBEBF", inboxOutlineHex: "#FFFFFF14"
        )
      case ("capy", .light):
        Self(
          canvas: "#FAFAFB", outlineHex: "#EEEEEF", separatorHex: "#F1F1F2",
          toolbarHex: "#FAFAFB", fieldHex: "#FFFFFF", card: "#FFFFFF",
          primary: "#1E1E20", secondary: "#5C5C60", selection: "#DFE4FD",
          accent: "#3B5DE8", fontSearchBorderHex: "#3B5DE8", fontSelectionHex: "#ECECF0",
          searchOutlineHex: "#00000024", saveSurfaceHex: "#FFFFFF",
          saveErrorHex: "#B42318", saveRetryHex: "#5C5C60",
          bannerSurfaceHex: "#EBECEF",
          bannerOutlineHex: "#00000019", bannerInkHex: "#1E1E20",
          bannerMuteHex: "#4B4B4E", inboxOutlineHex: "#141E281A"
        )
      case ("absolutely", .dark):
        Self(
          canvas: "#1C1614", outlineHex: "#524742", separatorHex: "#504540",
          toolbarHex: "#261D1A", fieldHex: "#342923", card: "#261E1A",
          primary: "#FFF4EF", secondary: "#D0BEB5", selection: "#77382B",
          accent: "#FF9B7A", fontSearchBorderHex: "#FF9B7A", fontSelectionHex: "#30241F",
          searchOutlineHex: "#FFFFFF24", saveSurfaceHex: "#1C1614",
          saveErrorHex: "#FF8580", saveRetryHex: "#D4D7DA",
          bannerSurfaceHex: "#2E241F",
          bannerOutlineHex: "#FFFFFF12", bannerInkHex: "#FFF4EF",
          bannerMuteHex: "#D1C6C1", inboxOutlineHex: "#FFFFFF14"
        )
      case ("absolutely", .light):
        Self(
          canvas: "#FFFFFF", outlineHex: "#D3D5D7", separatorHex: "#DBDDDE",
          toolbarHex: "#F2F4F6", fieldHex: "#FFFFFF", card: "#FFFFFF",
          primary: "#17191C", secondary: "#515960", selection: "#FFD7C8",
          accent: "#A33C2D", fontSearchBorderHex: "#A33C2D", fontSelectionHex: "#E7EAED",
          searchOutlineHex: "#00000024", saveSurfaceHex: "#FFFFFF",
          saveErrorHex: "#B42318", saveRetryHex: "#515960",
          bannerSurfaceHex: "#FFFFFF",
          bannerOutlineHex: "#00000019", bannerInkHex: "#17191C",
          bannerMuteHex: "#4A4C4E", inboxOutlineHex: "#141E281A"
        )
      case ("oled", .dark):
        Self(
          canvas: "#000000", outlineHex: "#323232", separatorHex: "#303030",
          toolbarHex: "#0B0B0C", fieldHex: "#151517", card: "#000000",
          primary: "#F5F5F7", secondary: "#C3C3C8", selection: "#223957",
          accent: "#A8C7FA", fontSearchBorderHex: "#A8C7FA", fontSelectionHex: "#151517",
          searchOutlineHex: "#FFFFFF24", saveSurfaceHex: "#000000",
          saveErrorHex: "#FF8580", saveRetryHex: "#D4D7DA",
          bannerSurfaceHex: "#121214",
          bannerOutlineHex: "#FFFFFF12", bannerInkHex: "#F5F5F7",
          bannerMuteHex: "#C3C3C5", inboxOutlineHex: "#FFFFFF14"
        )
      case ("oled", .light):
        Self(
          canvas: "#FFFFFF", outlineHex: "#D3D5D7", separatorHex: "#DBDDDE",
          toolbarHex: "#F2F4F6", fieldHex: "#FFFFFF", card: "#FFFFFF",
          primary: "#17191C", secondary: "#515960", selection: "#DCE4EF",
          accent: "#344554", fontSearchBorderHex: "#344554", fontSelectionHex: "#E7EAED",
          searchOutlineHex: "#00000024", saveSurfaceHex: "#FFFFFF",
          saveErrorHex: "#B42318", saveRetryHex: "#515960",
          bannerSurfaceHex: "#FFFFFF",
          bannerOutlineHex: "#00000019", bannerInkHex: "#17191C",
          bannerMuteHex: "#4A4C4E", inboxOutlineHex: "#141E281A"
        )
      case ("codex", .dark):
        Self(
          canvas: "#111A22", outlineHex: "#47535C", separatorHex: "#45515A",
          toolbarHex: "#18232B", fieldHex: "#28363F", card: "#1B252D",
          primary: "#F0F7FA", secondary: "#B8C7CD", selection: "#1B495C",
          accent: "#83D1F1", fontSearchBorderHex: "#83D1F1", fontSelectionHex: "#273842",
          searchOutlineHex: "#FFFFFF24", saveSurfaceHex: "#111A22",
          saveErrorHex: "#FF8580", saveRetryHex: "#D4D7DA",
          bannerSurfaceHex: "#233037",
          bannerOutlineHex: "#FFFFFF12", bannerInkHex: "#F0F7FA",
          bannerMuteHex: "#C3CBCF", inboxOutlineHex: "#FFFFFF14"
        )
      case ("codex", .light):
        Self(
          canvas: "#FFFFFF", outlineHex: "#D3D5D7", separatorHex: "#DBDDDE",
          toolbarHex: "#F2F4F6", fieldHex: "#FFFFFF", card: "#FFFFFF",
          primary: "#17191C", secondary: "#515960", selection: "#CCEBF6",
          accent: "#0D648B", fontSearchBorderHex: "#0D648B", fontSelectionHex: "#E7EAED",
          searchOutlineHex: "#00000024", saveSurfaceHex: "#FFFFFF",
          saveErrorHex: "#B42318", saveRetryHex: "#515960",
          bannerSurfaceHex: "#FFFFFF",
          bannerOutlineHex: "#00000019", bannerInkHex: "#17191C",
          bannerMuteHex: "#4A4C4E", inboxOutlineHex: "#141E281A"
        )
      case ("github", .dark):
        Self(
          canvas: "#0D1117", outlineHex: "#474E56", separatorHex: "#454B54",
          toolbarHex: "#161B22", fieldHex: "#21262D", card: "#161B22",
          primary: "#F0F6FC", secondary: "#B1BAC4", selection: "#153D69",
          accent: "#79C0FF", fontSearchBorderHex: "#79C0FF", fontSelectionHex: "#202732",
          searchOutlineHex: "#FFFFFF24", saveSurfaceHex: "#0D1117",
          saveErrorHex: "#FF8580", saveRetryHex: "#D4D7DA",
          bannerSurfaceHex: "#1D2128",
          bannerOutlineHex: "#FFFFFF12", bannerInkHex: "#F0F6FC",
          bannerMuteHex: "#C2C7CD", inboxOutlineHex: "#FFFFFF14"
        )
      case ("github", .light):
        Self(
          canvas: "#FFFFFF", outlineHex: "#D3D5D7", separatorHex: "#DBDDDE",
          toolbarHex: "#F2F4F6", fieldHex: "#FFFFFF", card: "#FFFFFF",
          primary: "#17191C", secondary: "#515960", selection: "#CFE5FF",
          accent: "#135FA7", fontSearchBorderHex: "#135FA7", fontSelectionHex: "#E7EAED",
          searchOutlineHex: "#00000024", saveSurfaceHex: "#FFFFFF",
          saveErrorHex: "#B42318", saveRetryHex: "#515960",
          bannerSurfaceHex: "#FFFFFF",
          bannerOutlineHex: "#00000019", bannerInkHex: "#17191C",
          bannerMuteHex: "#4A4C4E", inboxOutlineHex: "#141E281A"
        )
      case ("linear", .dark):
        Self(
          canvas: "#17171A", outlineHex: "#4D4D54", separatorHex: "#4B4B52",
          toolbarHex: "#1F1F23", fieldHex: "#2D2D33", card: "#202024",
          primary: "#F2F2F7", secondary: "#C0BEC9", selection: "#423865",
          accent: "#C0B6FF", fontSearchBorderHex: "#C0B6FF", fontSelectionHex: "#2A2A30",
          searchOutlineHex: "#FFFFFF24", saveSurfaceHex: "#17171A",
          saveErrorHex: "#FF8580", saveRetryHex: "#D4D7DA",
          bannerSurfaceHex: "#28282D",
          bannerOutlineHex: "#FFFFFF12", bannerInkHex: "#F2F2F7",
          bannerMuteHex: "#C6C6CB", inboxOutlineHex: "#FFFFFF14"
        )
      case ("linear", .light):
        Self(
          canvas: "#FFFFFF", outlineHex: "#D3D5D7", separatorHex: "#DBDDDE",
          toolbarHex: "#F2F4F6", fieldHex: "#FFFFFF", card: "#FFFFFF",
          primary: "#17191C", secondary: "#515960", selection: "#E1DCFF",
          accent: "#5547A5", fontSearchBorderHex: "#5547A5", fontSelectionHex: "#E7EAED",
          searchOutlineHex: "#00000024", saveSurfaceHex: "#FFFFFF",
          saveErrorHex: "#B42318", saveRetryHex: "#515960",
          bannerSurfaceHex: "#FFFFFF",
          bannerOutlineHex: "#00000019", bannerInkHex: "#17191C",
          bannerMuteHex: "#4A4C4E", inboxOutlineHex: "#141E281A"
        )
      case ("notion", .dark):
        Self(
          canvas: "#161A1B", outlineHex: "#4B5053", separatorHex: "#494E50",
          toolbarHex: "#1E2224", fieldHex: "#292E30", card: "#1E2224",
          primary: "#F3F5F4", secondary: "#B9C0BE", selection: "#224565",
          accent: "#91C8F2", fontSearchBorderHex: "#91C8F2", fontSelectionHex: "#282E30",
          searchOutlineHex: "#FFFFFF24", saveSurfaceHex: "#161A1B",
          saveErrorHex: "#FF8580", saveRetryHex: "#D4D7DA",
          bannerSurfaceHex: "#24282A",
          bannerOutlineHex: "#FFFFFF12", bannerInkHex: "#F3F5F4",
          bannerMuteHex: "#C5C8C8", inboxOutlineHex: "#FFFFFF14"
        )
      case ("notion", .light):
        Self(
          canvas: "#FFFFFF", outlineHex: "#D3D5D7", separatorHex: "#DBDDDE",
          toolbarHex: "#F2F4F6", fieldHex: "#FFFFFF", card: "#FFFFFF",
          primary: "#17191C", secondary: "#515960", selection: "#D8E6F1",
          accent: "#365978", fontSearchBorderHex: "#365978", fontSelectionHex: "#E7EAED",
          searchOutlineHex: "#00000024", saveSurfaceHex: "#FFFFFF",
          saveErrorHex: "#B42318", saveRetryHex: "#515960",
          bannerSurfaceHex: "#FFFFFF",
          bannerOutlineHex: "#00000019", bannerInkHex: "#17191C",
          bannerMuteHex: "#4A4C4E", inboxOutlineHex: "#141E281A"
        )
      case ("everforest", .dark):
        Self(
          canvas: "#252C30", outlineHex: "#45504C", separatorHex: "#444F4B",
          toolbarHex: "#232A2E", fieldHex: "#3D484D", card: "#2D353B",
          primary: "#D3C6AA", secondary: "#BEC7B8", selection: "#425047",
          accent: "#A7C080", fontSearchBorderHex: "#45504C", fontSelectionHex: "#3D484D",
          searchOutlineHex: "#FFFFFF24", saveSurfaceHex: "#2D353B",
          saveErrorHex: "#FF8580", saveRetryHex: "#D4D7DA",
          bannerSurfaceHex: "#363F44",
          bannerOutlineHex: "#FFFFFF12", bannerInkHex: "#D3C6AA",
          bannerMuteHex: "#CCC6B9", inboxOutlineHex: "#141E281A"
        )
      case ("everforest", .light):
        Self(
          canvas: "#FFFBEF", outlineHex: "#DADBC9", separatorHex: "#DCDDCB",
          toolbarHex: "#EFEBD4", fieldHex: "#FFFBEF", card: "#FFFBEF",
          primary: "#5C6A72", secondary: "#5C6A72", selection: "#EEF1D7",
          accent: "#596A06", fontSearchBorderHex: "#DADBC9", fontSelectionHex: "#EEEAD5",
          searchOutlineHex: "#00000024", saveSurfaceHex: "#FFFBEF",
          saveErrorHex: "#B42318", saveRetryHex: "#5C6A72",
          bannerSurfaceHex: "#F0EDDA",
          bannerOutlineHex: "#00000019", bannerInkHex: "#57656C",
          bannerMuteHex: "#555C5C", inboxOutlineHex: "#FFFFFF14"
        )
      case ("evernight", .dark):
        Self(
          canvas: "#000000", outlineHex: "#37252C", separatorHex: "#36232B",
          toolbarHex: "#0C0709", fieldHex: "#26191F", card: "#170D12",
          primary: "#EDE3E6", secondary: "#BBAEB4", selection: "#442631",
          accent: "#E27284", fontSearchBorderHex: "#37252C", fontSelectionHex: "#26191F",
          searchOutlineHex: "#FFFFFF24", saveSurfaceHex: "#170D12",
          saveErrorHex: "#FF8580", saveRetryHex: "#D4D7DA",
          bannerSurfaceHex: "#21161B",
          bannerOutlineHex: "#FFFFFF12", bannerInkHex: "#EDE3E6",
          bannerMuteHex: "#C0B6B9", inboxOutlineHex: "#141E281A"
        )
      case ("evernight", .light):
        Self(
          canvas: "#FFF9FA", outlineHex: "#E4D4DA", separatorHex: "#E5D6DC",
          toolbarHex: "#EEE2E6", fieldHex: "#FFF9FA", card: "#FFF9FA",
          primary: "#2A1E22", secondary: "#6D525E", selection: "#EACAD6",
          accent: "#AA194F", fontSearchBorderHex: "#E4D4DA", fontSelectionHex: "#E9D7DE",
          searchOutlineHex: "#00000024", saveSurfaceHex: "#FFF9FA",
          saveErrorHex: "#B42318", saveRetryHex: "#6D525E",
          bannerSurfaceHex: "#ECDCE2",
          bannerOutlineHex: "#00000019", bannerInkHex: "#2A1E22",
          bannerMuteHex: "#55484C", inboxOutlineHex: "#FFFFFF14"
        )
      case ("firecrawl", .dark):
        Self(
          canvas: "#161616", outlineHex: "#433833", separatorHex: "#423732",
          toolbarHex: "#1D1D1D", fieldHex: "#35312F", card: "#262626",
          primary: "#F9F9F9", secondary: "#BEB8B4", selection: "#4C2C21",
          accent: "#FA5D19", fontSearchBorderHex: "#433833", fontSelectionHex: "#35312F",
          searchOutlineHex: "#FFFFFF24", saveSurfaceHex: "#262626",
          saveErrorHex: "#FF8580", saveRetryHex: "#D4D7DA",
          bannerSurfaceHex: "#2F2B29",
          bannerOutlineHex: "#FFFFFF12", bannerInkHex: "#F9F9F9",
          bannerMuteHex: "#CDCCCB", inboxOutlineHex: "#141E281A"
        )
      case ("firecrawl", .light):
        Self(
          canvas: "#FFFFFF", outlineHex: "#E5DCD7", separatorHex: "#E6DED9",
          toolbarHex: "#F0EFEE", fieldHex: "#FFFFFF", card: "#FFFFFF",
          primary: "#262626", secondary: "#625D59", selection: "#F9DDCF",
          accent: "#B83B08", fontSearchBorderHex: "#E5DCD7", fontSelectionHex: "#E8E5E2",
          searchOutlineHex: "#00000024", saveSurfaceHex: "#FFFFFF",
          saveErrorHex: "#B42318", saveRetryHex: "#625D59",
          bannerSurfaceHex: "#EBE8E5",
          bannerOutlineHex: "#00000019", bannerInkHex: "#262626",
          bannerMuteHex: "#515150", inboxOutlineHex: "#FFFFFF14"
        )
      case ("tidal", .dark):
        Self(
          canvas: "#0E2224", outlineHex: "#2C4B49", separatorHex: "#2A4948",
          toolbarHex: "#0C1C1E", fieldHex: "#213E40", card: "#142F31",
          primary: "#DFEEEA", secondary: "#B1C8C1", selection: "#254C4B",
          accent: "#7ECBB9", fontSearchBorderHex: "#2C4B49", fontSelectionHex: "#213E40",
          searchOutlineHex: "#FFFFFF24", saveSurfaceHex: "#142F31",
          saveErrorHex: "#FF8580", saveRetryHex: "#D4D7DA",
          bannerSurfaceHex: "#1D3738",
          bannerOutlineHex: "#FFFFFF12", bannerInkHex: "#DFEEEA",
          bannerMuteHex: "#B4C6C3", inboxOutlineHex: "#141E281A"
        )
      case ("tidal", .light):
        Self(
          canvas: "#FBFDFB", outlineHex: "#CEDFD9", separatorHex: "#D1E0DB",
          toolbarHex: "#E6EFEC", fieldHex: "#FBFDFB", card: "#FBFDFB",
          primary: "#193D38", secondary: "#46615C", selection: "#D1E6DF",
          accent: "#14675F", fontSearchBorderHex: "#CEDFD9", fontSelectionHex: "#DFEBE6",
          searchOutlineHex: "#00000024", saveSurfaceHex: "#FBFDFB",
          saveErrorHex: "#B42318", saveRetryHex: "#46615C",
          bannerSurfaceHex: "#E3EDE9",
          bannerOutlineHex: "#00000019", bannerInkHex: "#193D38",
          bannerMuteHex: "#45645F", inboxOutlineHex: "#FFFFFF14"
        )
      default:
        nil
      }
    }
  }
#endif
