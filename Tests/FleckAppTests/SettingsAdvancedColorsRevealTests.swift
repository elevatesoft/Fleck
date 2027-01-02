import AppKit
import SwiftUI
import Testing

@testable import FleckApp

@MainActor
struct SettingsAdvancedColorsRevealTests {
  @Test(arguments: [0.0, 0.5, 1.0], [false, true])
  func rowsStayInPlaceAndTheFollowingSectionStaysBelowTheReveal(
    progress: Double, expanded: Bool
  ) throws {
    let image = try render(progress: progress, expanded: expanded, reduceMotion: false)
    #expect(image.pixelsHigh == 16 + Int(progress * 44))
    let footer = try pixel(in: image, y: image.pixelsHigh - 4)
    #expect(footer.greenComponent > 0.95 && footer.redComponent < 0.05)
    if progress > 0 {
      let gap = try pixel(in: image, y: 9)
      #expect(gap.redComponent < 0.05)
      let firstRow = try pixel(in: image, y: 15)
      #expect(firstRow.redComponent > 0.95 && firstRow.blueComponent < 0.05)
    }
  }

  @Test(arguments: [0.0, 0.5, 1.0], [false, true])
  func reducedMotionFadesTheFullRowsWithoutTravel(progress: Double, expanded: Bool) throws {
    let image = try render(progress: progress, expanded: expanded, reduceMotion: true)
    #expect(image.pixelsHigh == (progress == 0 ? 16 : 60))
    if progress == 0.5 {
      let firstRow = try pixel(in: image, y: 15)
      let secondRow = try pixel(in: image, y: 45)
      #expect((0.1..<0.9).contains(firstRow.redComponent))
      #expect((0.1..<0.9).contains(secondRow.blueComponent))
      let footer = try pixel(in: image, y: 56)
      #expect(footer.greenComponent > 0.95)
    }
  }

  private func render(progress: Double, expanded: Bool, reduceMotion: Bool) throws -> NSBitmapImageRep {
    let renderer = ImageRenderer(content: VStack(spacing: 0) {
      Color.white.frame(height: 8)
      SettingsAdvancedColorsReveal(
        progress: CGFloat(progress), expanded: expanded, reduceMotion: reduceMotion
      ) {
        VStack(spacing: 0) {
          Color(.sRGB, red: 1, green: 0, blue: 0).frame(height: 24)
          Color(.sRGB, red: 0, green: 0, blue: 1).frame(height: 16)
        }
        .padding(.top, 4)
      }
      .zIndex(1)
      Color(.sRGB, red: 0, green: 1, blue: 0).frame(height: 8)
    }
    .frame(width: 16)
    .background(.black))
    return NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
  }

  private func pixel(in image: NSBitmapImageRep, y: Int) throws -> NSColor {
    try #require(image.colorAt(x: 8, y: y)?.usingColorSpace(.sRGB))
  }
}
