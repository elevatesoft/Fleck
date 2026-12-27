#if os(macOS)
import AppKit
import FleckCore
import SwiftUI
import Testing

@testable import FleckApp

private let paperWaveformReferences: [(FleckColorTheme, FleckThemeAppearance, UInt32, UInt32, UInt32, UInt32)] = [
    (.monochrome, .dark, 0xECECF0, 0xE9F1FF, 0x0D0D10, 0x29292B),
    (.monochrome, .light, 0x303940, 0x52616B, 0xF8F9FB, 0xA2A9B0),
    (.capy, .dark, 0xD4D9ED, 0xE9F1FF, 0x0F0F10, 0x414142),
    (.capy, .light, 0x232944, 0x232944, 0xF5F6FA, 0xB2B2B4),
    (.absolutely, .dark, 0xFFE8DF, 0xE9F1FF, 0x211A17, 0x524742),
    (.absolutely, .light, 0x301F1F, 0x301F1F, 0xFCFAF9, 0xB7B8B9),
    (.oled, .dark, 0xEAEFF7, 0xE9F1FF, 0x050505, 0x39393B),
    (.oled, .light, 0x1C2126, 0x1C2126, 0xF9FAFA, 0xB7B8B9),
    (.codex, .dark, 0xE1F2F9, 0xE9F1FF, 0x162028, 0x465258),
    (.codex, .light, 0x152630, 0x152630, 0xF8FBFC, 0xB7B8B9),
    (.github, .dark, 0xDFEEFC, 0xE9F1FF, 0x11151C, 0x41454C),
    (.github, .light, 0x162635, 0x162635, 0xF8FBFD, 0xB7B8B9),
    (.linear, .dark, 0xEBEAF8, 0xE9F1FF, 0x1C1C1F, 0x4A4A4F),
    (.linear, .light, 0x222135, 0x222135, 0xFAFAFC, 0xB7B8B9),
    (.notion, .dark, 0xE5EFF4, 0xE9F1FF, 0x1A1E1F, 0x474B4C),
    (.notion, .light, 0x1D252D, 0x1D252D, 0xF9FAFB, 0xB7B8B9),
]

private func rgb(_ value: UInt32) -> FleckRailRGB {
  FleckRailRGB(
    red: Double((value >> 16) & 0xFF) / 255,
    green: Double((value >> 8) & 0xFF) / 255,
    blue: Double(value & 0xFF) / 255
  )
}

@Test func FleckPillPaletteMatchesPaperWaveformReferences() {
  #expect(paperWaveformReferences.count == FleckColorTheme.allCases.count * 2)
  for (family, appearance, wave, glintEdge, shellTop, rim) in paperWaveformReferences {
    let palette = FleckPillPalette.resolve(family: family, appearance: appearance)
    #expect(palette.wave == wave, "\(family) \(appearance) wave")
    #expect(palette.glintEdge == glintEdge, "\(family) \(appearance) glint edge")
    #expect(palette.shell.first?.rgb == shellTop, "\(family) \(appearance) shell")
    #expect(palette.rim.first?.rgb == rim, "\(family) \(appearance) rim")
  }
}

@Test func FleckPillPaletteGlintFollowsPaperPairing() {
  for family in FleckColorTheme.allCases {
    let dark = FleckPillPalette.resolve(family: family, appearance: .dark)
    #expect(dark.glintEdge == 0xE9F1FF)
    #expect(dark.glintCore == 0xFBFDFF)
    let light = FleckPillPalette.resolve(family: family, appearance: .light)
    #expect(light.glintCore == 0xFFFFFF)
    #expect(light.glintEdge != light.glintCore)
  }
}

@Test func FleckPillPaletteDarkShellsEndInPureBlackAndKeepOneFlatRim() {
  for family in FleckColorTheme.allCases {
    let dark = FleckPillPalette.resolve(family: family, appearance: .dark)
    #expect(dark.shell.last?.rgb == 0x000000, "\(family) bezel blend")
    #expect(dark.shell.first.map { $0.rgb != 0x000000 } == true)
    #expect(dark.rim.count == 1)
    #expect(dark.rim.first?.alpha == 1)
    let light = FleckPillPalette.resolve(family: family, appearance: .light)
    #expect(light.rim.count == 3)
  }
}

@Test func FleckPillPaletteWaveformKeepsContrastOnItsOwnShell() {
  for family in FleckColorTheme.allCases {
    for appearance in [FleckThemeAppearance.dark, .light] {
      let palette = FleckPillPalette.resolve(family: family, appearance: appearance)
      for index in [0, palette.shell.count - 2] {
        #expect(
          FleckRailColors.contrastRatio(rgb(palette.wave), against: rgb(palette.shell[index].rgb)) >= 7,
          "\(family) \(appearance) \(index)"
        )
      }
    }
  }
}

@Test @MainActor func FleckRailColorsUseDarkPaperWaveformOnTheAlwaysDarkSolidShell() {
  for family in FleckColorTheme.allCases {
    for mode in [(AppTheme.light, FleckThemeAppearance.light), (.dark, .dark)] {
      let theme = FleckThemeSnapshot.resolve(
        colorTheme: family,
        mode: mode.0,
        systemAppearance: mode.1,
        reduceTransparency: false,
        increasedContrast: false
      )
      let solid = FleckRailColors(theme: theme, usesLiquidGlass: false)
      #expect(solid.livePillPalette == FleckPillPalette.resolve(family: family, appearance: .dark))
      #expect(solid.pillPalette == FleckPillPalette.resolve(family: family, appearance: mode.1))
      let glass = FleckRailColors(theme: theme, usesLiquidGlass: true)
      #expect(glass.livePillPalette == FleckPillPalette.resolve(family: family, appearance: mode.1))
      #expect(glass.waveColor == Color(pillRGB: glass.livePillPalette.wave))
    }
  }
}

@Test @MainActor func FleckRailColorsGlassWaveformFallsBackToSystemInkWithIncreasedContrast() {
  let theme = FleckThemeSnapshot.resolve(
    colorTheme: .codex,
    mode: .dark,
    systemAppearance: .dark,
    reduceTransparency: false,
    increasedContrast: true
  )
  let glass = FleckRailColors(theme: theme, usesLiquidGlass: true)
  #expect(glass.waveColor == .primary)
  #expect(glass.glintEdgeColor == .primary)
  #expect(glass.glintCoreColor == .primary)
  let solid = FleckRailColors(theme: theme, usesLiquidGlass: false)
  #expect(solid.waveColor == Color(pillRGB: solid.livePillPalette.wave))
}

@Test func FleckPillInkFollowsTheThemeAccentWithReadableContrastOnTheBezel() throws {
  for family in FleckColorTheme.allCases {
    for (mode, appearance) in [(AppTheme.light, FleckThemeAppearance.light), (.dark, .dark)] {
      for increasedContrast in [false, true] {
        let theme = FleckThemeSnapshot.resolve(
          colorTheme: family,
          mode: mode,
          systemAppearance: appearance,
          reduceTransparency: false,
          increasedContrast: increasedContrast
        )
        let colors = FleckRailColors(theme: theme)
        let label = "\(family) \(appearance) increasedContrast=\(increasedContrast)"
        let bezel = appearance == .light
          ? FleckRailRGB(red: 1, green: 1, blue: 1)
          : FleckRailRGB(red: 0, green: 0, blue: 0)
        if increasedContrast {
          #expect(colors.pillSignalColor == Color(pillRGB: appearance == .light ? 0x000000 : 0xFFFFFF), "\(label)")
          continue
        }
        if family == .monochrome {
          #expect(colors.pillAccent == nil, "\(label)")
          #expect(colors.pillSignalColor == Color(pillRGB: appearance == .light ? 0x1D1D1F : 0xEDEDEF), "\(label)")
          continue
        }
        let ink = try #require(colors.pillAccent, "\(label)")
        let accent = try #require(FleckRailRGB(hex: theme.palette[.accent]))
        #expect(
          FleckRailColors.contrastRatio(ink, against: bezel) >= FleckRailColors.pillInkContrastMinimum - 1e-6,
          "\(label) \(ink.hex)"
        )
        if FleckRailColors.contrastRatio(accent, against: bezel) >= FleckRailColors.pillInkContrastMinimum {
          #expect(ink == accent, "\(label)")
        }
        #expect(colors.pillSignalColor == Color(red: ink.red, green: ink.green, blue: ink.blue), "\(label)")
      }
    }
  }
}

#if DEBUG
@Test @MainActor func FleckPillThemeMatrixWritesOffscreenPNGsWhenRequested() throws {
  guard let path = ProcessInfo.processInfo.environment["FLECK_PILL_THEME_CAPTURE_DIRECTORY"] else {
    return
  }
  let directory = URL(fileURLWithPath: path, isDirectory: true)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  let materials = [
    ("solid", false, false, false),
    ("glass", true, false, false),
    ("high-contrast-glass", true, false, true),
    ("reduced-transparency", false, true, true),
  ]
  for family in FleckColorTheme.allCases {
    for appearance in FleckThemeAppearance.allCases {
      for (material, glass, reduced, contrasted) in materials {
        let theme = FleckThemeSnapshot.resolve(
          colorTheme: family, mode: appearance == .dark ? .dark : .light,
          systemAppearance: appearance, reduceTransparency: reduced,
          increasedContrast: contrasted
        )
        let colors = FleckRailColors(theme: theme, usesLiquidGlass: glass)
        let layers = FleckPillCanvasLayers(rim: true, signal: true, halo: true)
        let bezel = Color(white: glass ? 58.0 / 255 : 0)
        for pose in [FleckPillPose.listening, .processing] {
          let artwork = try FleckPillGeometry.pose(named: pose.rawValue).artworkFrame
          let renderer = ImageRenderer(content: ZStack {
            bezel
            FleckPillCanvas(frame: artwork, layers: layers, colors: colors)
          }.frame(width: 180, height: 55)
            .environment(\.colorScheme, appearance == .dark ? .dark : .light))
          renderer.proposedSize = ProposedViewSize(width: 180, height: 55)
          renderer.isOpaque = true
          renderer.colorMode = .nonLinear
          for scale in [1, 2] {
            renderer.scale = CGFloat(scale)
            let image = try #require(renderer.cgImage)
            #expect(image.width == 180 * scale)
            #expect(image.height == 55 * scale)
            let bitmap = NSBitmapImageRep(cgImage: image)
            let name = "\(family.rawValue)-\(appearance.rawValue)-\(material)-\(pose.rawValue)-\(scale)x.png"
            try #require(bitmap.representation(using: .png, properties: [:]))
              .write(to: directory.appendingPathComponent(name), options: .withoutOverwriting)
          }
        }
      }
    }
  }
}

@Test @MainActor func FleckPillSolidBottomEdgeMatchesTheAppearanceBezel() throws {
  for family in FleckColorTheme.allCases {
    for (mode, appearance) in [(AppTheme.light, FleckThemeAppearance.light), (.dark, .dark)] {
      let theme = FleckThemeSnapshot.resolve(
        colorTheme: family,
        mode: mode,
        systemAppearance: appearance,
        reduceTransparency: false,
        increasedContrast: false
      )
      let colors = FleckRailColors(theme: theme, usesLiquidGlass: false)
      let layers = FleckPillCanvasLayers(rim: true, signal: false, halo: false)
      for pose in FleckPillPose.allCases {
        let artwork = try FleckPillGeometry.pose(named: pose.rawValue).artworkFrame
        let renderer = ImageRenderer(content: ZStack {
          Color.black
          FleckPillCanvas(frame: artwork, layers: layers, colors: colors)
        }.frame(width: 180, height: 39))
        renderer.scale = 1
        renderer.proposedSize = ProposedViewSize(width: 180, height: 39)
        renderer.isOpaque = true
        renderer.colorMode = .nonLinear
        let image = try #require(renderer.cgImage)
        let bitmap = NSBitmapImageRep(cgImage: image)
        for y in [bitmap.pixelsHigh - 2, bitmap.pixelsHigh - 1] {
          for x in 82...98 {
            let pixel = try #require(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
            if appearance == .light {
              #expect(
                min(pixel.redComponent, pixel.greenComponent, pixel.blueComponent) >= 0.9,
                "\(family) \(appearance) \(pose) row \(y) column \(x)"
              )
            } else {
              #expect(
                max(pixel.redComponent, pixel.greenComponent, pixel.blueComponent) <= 0.1,
                "\(family) \(appearance) \(pose) row \(y) column \(x)"
              )
            }
          }
        }
      }
    }
  }
}

@Test @MainActor func FleckPillSolidShellHasNoHighlightOrBloomOutsideItsSignal() throws {
  for family in FleckColorTheme.allCases {
    let theme = FleckThemeSnapshot.resolve(
      colorTheme: family, mode: .dark, systemAppearance: .dark,
      reduceTransparency: false, increasedContrast: false
    )
    let colors = FleckRailColors(theme: theme, usesLiquidGlass: false)
    for pose in FleckPillPose.allCases {
      let artwork = try FleckPillGeometry.pose(named: pose.rawValue).artworkFrame
      let layers = FleckPillCanvasLayers(rim: false, signal: false, halo: false)
      let renderer = ImageRenderer(content: ZStack {
        Color.black
        FleckPillCanvas(frame: artwork, layers: layers, colors: colors)
      }.frame(width: 180, height: 39))
      renderer.scale = 2
      renderer.isOpaque = true
      renderer.colorMode = .nonLinear
      let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
      var peak: CGFloat = 0
      for y in 0..<bitmap.pixelsHigh {
        for x in 0..<bitmap.pixelsWide {
          let pixel = try #require(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
          peak = max(peak, pixel.redComponent, pixel.greenComponent, pixel.blueComponent)
        }
      }
      #expect(peak <= 0.004, "\(family) \(pose) pure black bezel body peak \(peak)")
    }
  }
}
#endif
#endif
