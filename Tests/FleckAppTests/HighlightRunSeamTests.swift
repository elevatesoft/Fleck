import AppKit
import CoreGraphics
import Testing

@testable import FleckApp

@Test func adjacentHighlightRunsMeetWithoutAGapAtFractionalBoundaries() {
  let retina = CGAffineTransform(scaleX: 2, y: -2).translatedBy(x: 0, y: -400)
  let left = CGRect(x: 10, y: 20.3, width: 37.37, height: 17.6)
  let right = CGRect(x: 47.37, y: 20.3, width: 21.1, height: 17.6)

  let alignedLeft = HighlightRunGeometry.deviceAlignedOutward(left, userToDevice: retina)
  let alignedRight = HighlightRunGeometry.deviceAlignedOutward(right, userToDevice: retina)

  #expect(alignedLeft.contains(left))
  #expect(alignedRight.contains(right))
  #expect(alignedLeft.maxX >= alignedRight.minX)
  for value in [alignedLeft.minX, alignedLeft.maxX, alignedRight.minX, alignedRight.maxX] {
    #expect((value * 2).rounded() == value * 2)
  }
}

@Test func pixelAlignedHighlightRectsAreUnchanged() {
  let standard = CGAffineTransform.identity
  let rect = CGRect(x: 4, y: 8, width: 30, height: 18)

  #expect(HighlightRunGeometry.deviceAlignedOutward(rect, userToDevice: standard) == rect)
}

@Test func emptyHighlightRectsPassThrough() {
  #expect(HighlightRunGeometry.deviceAlignedOutward(.zero, userToDevice: .identity) == .zero)
}

@MainActor
@Test func adjacentHighlightRunsRenderAsOneContinuousFill() throws {
  for scale in [CGFloat(1), 2] {
    #expect(try highlightSeamPixels(NoteEditorLayoutManager(), scale: scale) == 0)
  }
}

@MainActor
private func highlightSeamPixels(_ layout: NSLayoutManager, scale: CGFloat) throws -> Int {
  let font = NSFont.systemFont(ofSize: 13.37)
  let yellow = NSColor(srgbRed: 1, green: 214 / 255, blue: 0, alpha: 1)
  let nextYellow = NSColor(srgbRed: 1, green: 215 / 255, blue: 0, alpha: 1)
  let text = NSMutableAttributedString()
  for _ in 0..<6 {
    text.append(NSAttributedString(string: "   ", attributes: [.font: font, .backgroundColor: yellow]))
    text.append(NSAttributedString(string: " ", attributes: [.font: font, .backgroundColor: nextYellow]))
  }
  let storage = NSTextStorage(attributedString: text)
  storage.addLayoutManager(layout)
  let container = NSTextContainer(size: CGSize(width: 400, height: 100))
  layout.addTextContainer(container)
  let view = NSTextView(frame: CGRect(x: 0, y: 0, width: 400, height: 40), textContainer: container)
  view.textContainerInset = CGSize(width: 3.3, height: 4)
  view.backgroundColor = .black
  view.drawsBackground = true
  view.appearance = NSAppearance(named: .darkAqua)
  let rect = layout.boundingRect(forGlyphRange: layout.glyphRange(for: container), in: container)
  let image = try #require(NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * scale), pixelsHigh: Int(view.bounds.height * scale),
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
  image.size = view.bounds.size
  view.cacheDisplay(in: view.bounds, to: image)
  let y = Int(((rect.midY + 4) * scale).rounded())
  var seams = 0
  for x in Int(((rect.minX + 3.3) * scale).rounded(.up)) + 1..<Int(((rect.maxX + 3.3) * scale).rounded(.down)) - 1 {
    let color = try #require(image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
    if color.redComponent < 0.95 || color.greenComponent < 0.78 { seams += 1 }
  }
  return seams
}

@Test func floatingPointNoiseDoesNotGrowAHighlightByAWholePixel() {
  let retina = CGAffineTransform(scaleX: 2, y: 2)
  let rect = CGRect(x: 10, y: 20, width: 9.9999999, height: 18.0000001)
  let aligned = HighlightRunGeometry.deviceAlignedOutward(rect, userToDevice: retina)
  #expect(aligned == CGRect(x: 10, y: 20, width: 10, height: 18))
}
