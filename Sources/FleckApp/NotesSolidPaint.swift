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

    var historyCanvas: Color { Self.color(canvas) }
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
      let usesPaletteAccent = accent == theme.palette[.accent]
      let accentText = FleckColorContrast.accessibleForeground(
        usesPaletteAccent ? theme.nsColor(.accentText) : NSColor(hex: primary)!,
        against: NSColor(hex: accent)!
      )
      return FleckThemeSnapshot(
        revision: theme.revision,
        colorTheme: theme.colorTheme,
        mode: theme.mode,
        appearance: theme.appearance,
        palette: theme.palette.replacing([
          .window: canvas,
          .sidebar: toolbarHex,
          .editorOpaque: canvas,
          .card: card,
          .raised: fieldHex,
          .textPrimary: primary,
          .textSecondary: secondary,
          .caption: secondary,
          .selectionFill: selection,
          .selectionText: primary,
          .accent: accent,
          .accentText: FleckColorHex.hex(from: accentText)!,
          .hoverFill: fontSelectionHex,
          .focusRing: usesPaletteAccent ? theme.palette[.focusRing] : accent,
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
          canvas: "#090909", outlineHex: "#2A2A2A", separatorHex: "#2A2A2A",
          toolbarHex: "#121212", fieldHex: "#222222", card: "#1A1A1A",
          primary: "#F2F2F2", secondary: "#B0B0B0", selection: "#29324B",
          accent: "#456AF6", fontSearchBorderHex: "#7699FB", fontSelectionHex: "#343434",
          searchOutlineHex: "#FFFFFF24", saveSurfaceHex: "#090909",
          saveErrorHex: "#FF8580", saveRetryHex: "#C0C0C0",
          bannerSurfaceHex: "#1E1E1E",
          bannerOutlineHex: "#FFFFFF12", bannerInkHex: "#F2F2F2",
          bannerMuteHex: "#BEBEBE", inboxOutlineHex: "#FFFFFF14"
        )
      case ("capy", .light):
        Self(
          canvas: "#FAFAFA", outlineHex: "#EEEEEE", separatorHex: "#F1F1F1",
          toolbarHex: "#FAFAFA", fieldHex: "#FFFFFF", card: "#FFFFFF",
          primary: "#191919", secondary: "#575757", selection: "#E4EAFC",
          accent: "#3B5DE8", fontSearchBorderHex: "#3B5DE8", fontSelectionHex: "#ECECEC",
          searchOutlineHex: "#00000024", saveSurfaceHex: "#FFFFFF",
          saveErrorHex: "#B42318", saveRetryHex: "#575757",
          bannerSurfaceHex: "#ECECEC",
          bannerOutlineHex: "#00000019", bannerInkHex: "#191919",
          bannerMuteHex: "#4B4B4B", inboxOutlineHex: "#0000001A"
        )
      case ("absolutely", .dark):
        Self(
          canvas: "#1A1716", outlineHex: "#4C4846", separatorHex: "#4A4644",
          toolbarHex: "#211E1D", fieldHex: "#2E2B2A", card: "#221F1E",
          primary: "#F9F5F3", secondary: "#C5C1BF", selection: "#4E4948",
          accent: "#FF9B7A", fontSearchBorderHex: "#FF9B7A", fontSelectionHex: "#2A2624",
          searchOutlineHex: "#FFFFFF24", saveSurfaceHex: "#1A1716",
          saveErrorHex: "#FF8580", saveRetryHex: "#D4D7DA",
          bannerSurfaceHex: "#282524",
          bannerOutlineHex: "#FFFFFF12", bannerInkHex: "#F9F5F3",
          bannerMuteHex: "#CBC7C5", inboxOutlineHex: "#FFFFFF14"
        )
      case ("absolutely", .light):
        Self(
          canvas: "#FFFFFF", outlineHex: "#D3D5D7", separatorHex: "#DBDDDE",
          toolbarHex: "#F2F4F6", fieldHex: "#FFFFFF", card: "#FFFFFF",
          primary: "#17191C", secondary: "#494C4F", selection: "#E1DDDB",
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
          canvas: "#17191B", outlineHex: "#4F5255", separatorHex: "#4D5053",
          toolbarHex: "#202224", fieldHex: "#323436", card: "#222426",
          primary: "#F2F6F8", secondary: "#C1C5C7", selection: "#414547",
          accent: "#83D1F1", fontSearchBorderHex: "#83D1F1", fontSelectionHex: "#323638",
          searchOutlineHex: "#FFFFFF24", saveSurfaceHex: "#17191B",
          saveErrorHex: "#FF8580", saveRetryHex: "#D4D7DA",
          bannerSurfaceHex: "#2C2F30",
          bannerOutlineHex: "#FFFFFF12", bannerInkHex: "#F2F6F8",
          bannerMuteHex: "#C6CACC", inboxOutlineHex: "#FFFFFF14"
        )
      case ("codex", .light):
        Self(
          canvas: "#FFFFFF", outlineHex: "#D3D5D7", separatorHex: "#DBDDDE",
          toolbarHex: "#F2F4F6", fieldHex: "#FFFFFF", card: "#FFFFFF",
          primary: "#17191C", secondary: "#494C4F", selection: "#DADEE0",
          accent: "#0D648B", fontSearchBorderHex: "#0D648B", fontSelectionHex: "#E7EAED",
          searchOutlineHex: "#00000024", saveSurfaceHex: "#FFFFFF",
          saveErrorHex: "#B42318", saveRetryHex: "#515960",
          bannerSurfaceHex: "#FFFFFF",
          bannerOutlineHex: "#00000019", bannerInkHex: "#17191C",
          bannerMuteHex: "#4A4C4E", inboxOutlineHex: "#141E281A"
        )
      case ("github", .dark):
        Self(
          canvas: "#0F1113", outlineHex: "#4B4E51", separatorHex: "#494B4F",
          toolbarHex: "#191B1D", fieldHex: "#242628", card: "#191B1D",
          primary: "#F3F6F9", secondary: "#B6B9BC", selection: "#393C3F",
          accent: "#79C0FF", fontSearchBorderHex: "#79C0FF", fontSelectionHex: "#25272B",
          searchOutlineHex: "#FFFFFF24", saveSurfaceHex: "#0F1113",
          saveErrorHex: "#FF8580", saveRetryHex: "#D4D7DA",
          bannerSurfaceHex: "#202124",
          bannerOutlineHex: "#FFFFFF12", bannerInkHex: "#F3F6F9",
          bannerMuteHex: "#C4C7CA", inboxOutlineHex: "#FFFFFF14"
        )
      case ("github", .light):
        Self(
          canvas: "#FFFFFF", outlineHex: "#D3D5D7", separatorHex: "#DBDDDE",
          toolbarHex: "#F2F4F6", fieldHex: "#FFFFFF", card: "#FFFFFF",
          primary: "#17191C", secondary: "#494C4F", selection: "#DBDEE1",
          accent: "#135FA7", fontSearchBorderHex: "#135FA7", fontSelectionHex: "#E7EAED",
          searchOutlineHex: "#00000024", saveSurfaceHex: "#FFFFFF",
          saveErrorHex: "#B42318", saveRetryHex: "#515960",
          bannerSurfaceHex: "#FFFFFF",
          bannerOutlineHex: "#00000019", bannerInkHex: "#17191C",
          bannerMuteHex: "#4A4C4E", inboxOutlineHex: "#141E281A"
        )
      case ("linear", .dark):
        Self(
          canvas: "#17171A", outlineHex: "#4D4D53", separatorHex: "#4B4B51",
          toolbarHex: "#1F1F23", fieldHex: "#2D2D31", card: "#202024",
          primary: "#F2F2F7", secondary: "#C0BFC5", selection: "#3F3E44",
          accent: "#C0B6FF", fontSearchBorderHex: "#C0B6FF", fontSelectionHex: "#2A2A30",
          searchOutlineHex: "#FFFFFF24", saveSurfaceHex: "#17171A",
          saveErrorHex: "#FF8580", saveRetryHex: "#D4D7DA",
          bannerSurfaceHex: "#28282C",
          bannerOutlineHex: "#FFFFFF12", bannerInkHex: "#F2F2F7",
          bannerMuteHex: "#C6C6CB", inboxOutlineHex: "#FFFFFF14"
        )
      case ("linear", .light):
        Self(
          canvas: "#FFFFFF", outlineHex: "#D3D5D7", separatorHex: "#DBDDDE",
          toolbarHex: "#F2F4F6", fieldHex: "#FFFFFF", card: "#FFFFFF",
          primary: "#17191C", secondary: "#494C4F", selection: "#DEDDE3",
          accent: "#5547A5", fontSearchBorderHex: "#5547A5", fontSelectionHex: "#E7EAED",
          searchOutlineHex: "#00000024", saveSurfaceHex: "#FFFFFF",
          saveErrorHex: "#B42318", saveRetryHex: "#515960",
          bannerSurfaceHex: "#FFFFFF",
          bannerOutlineHex: "#00000019", bannerInkHex: "#17191C",
          bannerMuteHex: "#4A4C4E", inboxOutlineHex: "#141E281A"
        )
      case ("notion", .dark):
        Self(
          canvas: "#171A1B", outlineHex: "#4C5052", separatorHex: "#4A4E50",
          toolbarHex: "#1F2223", fieldHex: "#2B2E2F", card: "#1F2223",
          primary: "#F3F5F4", secondary: "#BAC0BE", selection: "#404346",
          accent: "#91C8F2", fontSearchBorderHex: "#91C8F2", fontSelectionHex: "#2A2E30",
          searchOutlineHex: "#FFFFFF24", saveSurfaceHex: "#171A1B",
          saveErrorHex: "#FF8580", saveRetryHex: "#D4D7DA",
          bannerSurfaceHex: "#252829",
          bannerOutlineHex: "#FFFFFF12", bannerInkHex: "#F3F5F4",
          bannerMuteHex: "#C5C8C8", inboxOutlineHex: "#FFFFFF14"
        )
      case ("notion", .light):
        Self(
          canvas: "#FFFFFF", outlineHex: "#D3D5D7", separatorHex: "#DBDDDE",
          toolbarHex: "#F2F4F6", fieldHex: "#FFFFFF", card: "#FFFFFF",
          primary: "#17191C", secondary: "#494C4F", selection: "#DBDEE1",
          accent: "#365978", fontSearchBorderHex: "#365978", fontSelectionHex: "#E7EAED",
          searchOutlineHex: "#00000024", saveSurfaceHex: "#FFFFFF",
          saveErrorHex: "#B42318", saveRetryHex: "#515960",
          bannerSurfaceHex: "#FFFFFF",
          bannerOutlineHex: "#00000019", bannerInkHex: "#17191C",
          bannerMuteHex: "#4A4C4E", inboxOutlineHex: "#141E281A"
        )
      case ("everforest", .dark):
        Self(
          canvas: "#282B2C", outlineHex: "#494F4D", separatorHex: "#484E4C",
          toolbarHex: "#26292A", fieldHex: "#3D4041", card: "#323436",
          primary: "#EDEBE7", secondary: "#DCE0DA", selection: "#494F4B",
          accent: "#A7C080", fontSearchBorderHex: "#494F4D", fontSelectionHex: "#3C4042",
          searchOutlineHex: "#FFFFFF24", saveSurfaceHex: "#323436",
          saveErrorHex: "#FF8580", saveRetryHex: "#D4D7DA",
          bannerSurfaceHex: "#3B3E3F",
          bannerOutlineHex: "#FFFFFF12", bannerInkHex: "#DDDBD7",
          bannerMuteHex: "#D2D0CC", inboxOutlineHex: "#141E281A"
        )
      case ("everforest", .light):
        Self(
          canvas: "#FCFBF8", outlineHex: "#DADAD4", separatorHex: "#DCDCD6",
          toolbarHex: "#EBEAE7", fieldHex: "#FCFBF8", card: "#FCFBF8",
          primary: "#424547", secondary: "#4A4D4F", selection: "#DDDED8",
          accent: "#596A06", fontSearchBorderHex: "#DADAD4", fontSelectionHex: "#EBEAE5",
          searchOutlineHex: "#00000024", saveSurfaceHex: "#FCFBF8",
          saveErrorHex: "#B42318", saveRetryHex: "#4A4D4F",
          bannerSurfaceHex: "#EDECE9",
          bannerOutlineHex: "#00000019", bannerInkHex: "#4A4E50",
          bannerMuteHex: "#494F4F", inboxOutlineHex: "#FFFFFF14"
        )
      case ("evernight", .dark):
        Self(
          canvas: "#000000", outlineHex: "#2F292B", separatorHex: "#2D272A",
          toolbarHex: "#0B0709", fieldHex: "#201C1E", card: "#130F11",
          primary: "#EAE4E6", secondary: "#B6B0B3", selection: "#332D2F",
          accent: "#E27284", fontSearchBorderHex: "#2F292B", fontSelectionHex: "#211B1E",
          searchOutlineHex: "#FFFFFF24", saveSurfaceHex: "#130F11",
          saveErrorHex: "#FF8580", saveRetryHex: "#D4D7DA",
          bannerSurfaceHex: "#1C181A",
          bannerOutlineHex: "#FFFFFF12", bannerInkHex: "#EAE4E6",
          bannerMuteHex: "#BDB7B9", inboxOutlineHex: "#141E281A"
        )
      case ("evernight", .light):
        Self(
          canvas: "#FDF9FA", outlineHex: "#DDD7D9", separatorHex: "#DED8DA",
          toolbarHex: "#E8E4E5", fieldHex: "#FDF9FA", card: "#FDF9FA",
          primary: "#262022", secondary: "#484245", selection: "#D4CED0",
          accent: "#AA194F", fontSearchBorderHex: "#DDD7D9", fontSelectionHex: "#E0DADC",
          searchOutlineHex: "#00000024", saveSurfaceHex: "#FDF9FA",
          saveErrorHex: "#B42318", saveRetryHex: "#5E585B",
          bannerSurfaceHex: "#E3DFE1",
          bannerOutlineHex: "#00000019", bannerInkHex: "#262022",
          bannerMuteHex: "#4B4547", inboxOutlineHex: "#FFFFFF14"
        )
      case ("firecrawl", .dark):
        Self(
          canvas: "#161616", outlineHex: "#3D3937", separatorHex: "#3C3836",
          toolbarHex: "#1D1D1D", fieldHex: "#343130", card: "#262626",
          primary: "#F9F9F9", secondary: "#C3BFBD", selection: "#3D3937",
          accent: "#FF753A", fontSearchBorderHex: "#3D3937", fontSelectionHex: "#35312F",
          searchOutlineHex: "#FFFFFF24", saveSurfaceHex: "#262626",
          saveErrorHex: "#FF8580", saveRetryHex: "#D4D7DA",
          bannerSurfaceHex: "#2E2B2A",
          bannerOutlineHex: "#FFFFFF12", bannerInkHex: "#F9F9F9",
          bannerMuteHex: "#CDCCCB", inboxOutlineHex: "#141E281A"
        )
      case ("firecrawl", .light):
        Self(
          canvas: "#FFFFFF", outlineHex: "#E1DDDB", separatorHex: "#E3DFDD",
          toolbarHex: "#F0EFEE", fieldHex: "#FFFFFF", card: "#FFFFFF",
          primary: "#262626", secondary: "#4C4946", selection: "#DDD9D7",
          accent: "#B83B08", fontSearchBorderHex: "#E1DDDB", fontSelectionHex: "#E8E5E2",
          searchOutlineHex: "#00000024", saveSurfaceHex: "#FFFFFF",
          saveErrorHex: "#B42318", saveRetryHex: "#605D5A",
          bannerSurfaceHex: "#EAE8E6",
          bannerOutlineHex: "#00000019", bannerInkHex: "#262626",
          bannerMuteHex: "#4B4B4A", inboxOutlineHex: "#FFFFFF14"
        )
      case ("tidal", .dark):
        Self(
          canvas: "#1C2020", outlineHex: "#414747", separatorHex: "#3F4545",
          toolbarHex: "#161A1A", fieldHex: "#363A3A", card: "#282C2C",
          primary: "#E6ECEA", secondary: "#C6CCCA", selection: "#414747",
          accent: "#7ECBB9", fontSearchBorderHex: "#414747", fontSelectionHex: "#353B3B",
          searchOutlineHex: "#FFFFFF24", saveSurfaceHex: "#282C2C",
          saveErrorHex: "#FF8580", saveRetryHex: "#D4D7DA",
          bannerSurfaceHex: "#303434",
          bannerOutlineHex: "#FFFFFF12", bannerInkHex: "#E6ECEA",
          bannerMuteHex: "#BDC3C2", inboxOutlineHex: "#141E281A"
        )
      case ("tidal", .light):
        Self(
          canvas: "#FBFDFB", outlineHex: "#D6DCDA", separatorHex: "#D8DEDC",
          toolbarHex: "#EAEEED", fieldHex: "#FBFDFB", card: "#FBFDFB",
          primary: "#323837", secondary: "#474D4C", selection: "#D8DEDC",
          accent: "#14675F", fontSearchBorderHex: "#D6DCDA", fontSelectionHex: "#E4EAE8",
          searchOutlineHex: "#00000024", saveSurfaceHex: "#FBFDFB",
          saveErrorHex: "#B42318", saveRetryHex: "#575D5C",
          bannerSurfaceHex: "#E8ECEA",
          bannerOutlineHex: "#00000019", bannerInkHex: "#323837",
          bannerMuteHex: "#484E4D", inboxOutlineHex: "#FFFFFF14"
        )
      default:
        nil
      }
    }
  }
#endif
