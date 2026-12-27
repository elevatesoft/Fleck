#if os(macOS)
import AppKit
import FleckCore
import SwiftUI
import Testing

@testable import FleckApp

private func flatShellTheme(
  _ family: FleckColorTheme,
  _ mode: (AppTheme, FleckThemeAppearance),
  reduceTransparency: Bool = false,
  increasedContrast: Bool = false
) -> FleckThemeSnapshot {
  FleckThemeSnapshot.resolve(
    colorTheme: family,
    mode: mode.0,
    systemAppearance: mode.1,
    reduceTransparency: reduceTransparency,
    increasedContrast: increasedContrast
  )
}

@Test @MainActor func FleckErrorSurfaceUsesLightTextOnTheFlatSolidShellInBothAppearances() throws {
  let flatShell = try #require(FleckRailRGB(hex: "#060607"))
  for family in FleckColorTheme.allCases {
    for mode in [(AppTheme.light, FleckThemeAppearance.light), (.dark, .dark)] {
      let solid = FleckRailColors(theme: flatShellTheme(family, mode), usesLiquidGlass: false)
      #expect(solid.errorShellIsLight == (mode.1 == .light), "\(family) \(mode.1)")
      guard mode.1 == .dark else { continue }
      let message = try #require(FleckRailRGB(hex: "#E4E4E8"))
      #expect(solid.errorMessageColor == Color(red: message.red, green: message.green, blue: message.blue))
      #expect(FleckRailColors.contrastRatio(message, against: flatShell) >= 4.5)
      #expect(FleckRailColors.contrastRatio(solid.primaryText, against: flatShell) >= 4.5)
      #expect(FleckRailColors.contrastRatio(solid.secondaryText, against: flatShell) >= 4.5)

      let glass = FleckRailColors(theme: flatShellTheme(family, mode), usesLiquidGlass: true)
      #expect(glass.errorShellIsLight == (mode.1 == .light))
    }
  }
}

@Test @MainActor func FleckErrorShellPaintsTheSameFlatBlackAndMutedRimAsTheLivePill() throws {
  func render(
    layout: FleckErrorLayout,
    colors: FleckRailColors,
    reduceTransparency: Bool
  ) throws -> NSBitmapImageRep {
    let presentation = FleckErrorPresentation(
      kind: .attention,
      sessionID: nil,
      phase: .default,
      dismissal: 0,
      target: .activating,
      sourceFrame: nil,
      messageOverride: nil,
      actionToken: nil,
      isRoutingFailure: layout.isRouting
    )
    let closed = FleckPillArtworkFrame(
      expansion: 0, energy: 0, phase: 0, activationMix: 0, processingMix: 0,
      signalOpacity: 0, glint: 0, glintOpacity: 0
    )
    let renderer = ImageRenderer(content: ZStack {
      Color.black
      FleckErrorCanvas(
        presentation: presentation,
        frame: closed,
        sourceFrame: nil,
        increaseContrast: false,
        reduceTransparency: reduceTransparency,
        colors: colors
      )
    }.frame(width: layout.canvasWidth, height: layout.canvasHeight))
    renderer.scale = 1
    renderer.proposedSize = ProposedViewSize(width: layout.canvasWidth, height: layout.canvasHeight)
    renderer.isOpaque = true
    renderer.colorMode = .nonLinear
    return NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
  }

  for family in FleckColorTheme.allCases {
    for mode in [(AppTheme.light, FleckThemeAppearance.light), (.dark, .dark)] {
      let theme = flatShellTheme(family, mode, reduceTransparency: true)
      let colors = FleckRailColors(theme: theme, usesLiquidGlass: false)
      for layout in [FleckErrorLayout.approved, FleckErrorLayout.routing] {
        let bitmap = try render(layout: layout, colors: colors, reduceTransparency: true)
        let x = Int(layout.canvasWidth / 2)
        let y = Int(layout.topInset + 22 * layout.scale * layout.verticalFactor)
        let sample = try #require(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
        let channels = [sample.redComponent, sample.greenComponent, sample.blueComponent].map { $0 * 255 }
        guard mode.1 == .dark else {
          #expect(channels.allSatisfy { $0 >= 180 }, "\(family) \(mode.1) routing=\(layout.isRouting) \(channels)")
          continue
        }
        for (channel, expected) in zip(channels, [0.0, 0.0, 0.0]) {
          #expect(abs(channel - expected) <= 3, "\(family) \(mode.1) routing=\(layout.isRouting) \(channels)")
        }

        var brightest = 0.0
        for row in 0..<bitmap.pixelsHigh {
          for column in 0..<bitmap.pixelsWide {
            guard let pixel = bitmap.colorAt(x: column, y: row)?.usingColorSpace(.deviceRGB) else { continue }
            brightest = max(brightest, pixel.redComponent, pixel.greenComponent, pixel.blueComponent)
          }
        }
        #expect(brightest * 255 <= 80, "\(family) \(mode.1) routing=\(layout.isRouting) brightest \(brightest * 255)")
      }
    }
  }
}
@Test @MainActor func FleckErrorRepairProgressInkContrastsWithTheErrorShellInEveryAccessibilityMode() throws {
  let layout = FleckErrorLayout.approved
  func render(colors: FleckRailColors, increasedContrast: Bool, reduceTransparency: Bool, repair: Bool) throws
    -> NSBitmapImageRep
  {
    let presentation = FleckErrorPresentation(
      kind: .attention,
      sessionID: nil,
      phase: .default,
      dismissal: 0,
      target: .activating,
      sourceFrame: nil,
      messageOverride: nil,
      actionToken: nil,
      isRoutingFailure: false
    )
    let closed = FleckPillArtworkFrame(
      expansion: 0, energy: 0, phase: 0, activationMix: 0, processingMix: 0,
      signalOpacity: 0, glint: 0, glintOpacity: 0
    )
    let renderer = ImageRenderer(content: ZStack {
      FleckErrorCanvas(
        presentation: presentation,
        frame: closed,
        sourceFrame: nil,
        increaseContrast: increasedContrast,
        reduceTransparency: reduceTransparency,
        colors: colors
      )
      if repair {
        Canvas { context, _ in
          drawFleckErrorRepairProgress(
            FleckErrorRepairSample(glint: 0.61, opacity: 1),
            increaseContrast: increasedContrast,
            reduceTransparency: reduceTransparency,
            colors: colors,
            layout: layout,
            in: context
          )
        }
      }
    }.frame(width: layout.canvasWidth, height: layout.canvasHeight))
    renderer.proposedSize = ProposedViewSize(width: layout.canvasWidth, height: layout.canvasHeight)
    renderer.scale = 2
    renderer.colorMode = .nonLinear
    return NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
  }
  func luma(_ bitmap: NSBitmapImageRep, _ x: Int, _ y: Int) -> CGFloat {
    guard let pixel = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return 0 }
    return (0.2126 * pixel.redComponent + 0.7152 * pixel.greenComponent + 0.0722 * pixel.blueComponent)
      * pixel.alphaComponent
  }

  for mode in [(AppTheme.light, FleckThemeAppearance.light), (.dark, .dark)] {
    for reduceTransparency in [false, true] {
      for increasedContrast in [false, true] {
        let theme = flatShellTheme(
          .capy, mode, reduceTransparency: reduceTransparency, increasedContrast: increasedContrast
        )
        let colors = FleckRailColors(
          theme: theme,
          usesLiquidGlass: FleckPillMaterial.usesLiquidGlass(reduceTransparency: reduceTransparency)
        )
        let label = "\(mode.1) reduceTransparency=\(reduceTransparency) increasedContrast=\(increasedContrast)"
        let shell = try render(
          colors: colors, increasedContrast: increasedContrast, reduceTransparency: reduceTransparency, repair: false
        )
        let repaired = try render(
          colors: colors, increasedContrast: increasedContrast, reduceTransparency: reduceTransparency, repair: true
        )
        var inkPixels = 0
        for y in 0..<repaired.pixelsHigh {
          for x in 0..<repaired.pixelsWide where abs(luma(repaired, x, y) - luma(shell, x, y)) > 0.45 {
            inkPixels += 1
          }
        }
        #expect(inkPixels > 20, "\(label) repair ink pixels \(inkPixels)")
      }
    }
  }
}
#endif
