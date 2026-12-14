import AppKit
import Testing

@testable import FleckApp

@Test @MainActor func selectedPhotoDoesNotLeaveNativeHighlightOutsideItsOutline() throws {
  let editor = ListAwareTextView(frame: NSRect(x: 0, y: 0, width: 500, height: 200))
  editor.textContainerInset = NSSize(width: 16, height: 8)
  editor.textContainer?.lineFragmentPadding = 0
  let image = NSImage(size: NSSize(width: 400, height: 14), flipped: false) { rect in
    NSColor.systemTeal.setFill()
    rect.fill()
    return true
  }
  let attachment = InlineNoteImageAttachment(
    sourceReference: "![Image](note-image://selection-fill)",
    image: image,
    originalPixelSize: NSSize(width: 400, height: 14),
    accessibilityLabel: "Synthetic"
  )
  let font = try #require(NSFont(name: "Avenir Next", size: 17))
  let paragraph = EditorTypography.bodyParagraphStyle(family: "Avenir Next", fontSize: 17)
  let content = NSMutableAttributedString(
    string: "Before\n", attributes: [.font: font, .paragraphStyle: paragraph])
  let photo = NSMutableAttributedString(attachment: attachment)
  photo.addAttributes(
    [.font: font, .paragraphStyle: paragraph], range: NSRange(location: 0, length: 1))
  content.append(photo)
  content.append(
    NSAttributedString(string: "\nAfter", attributes: [.font: font, .paragraphStyle: paragraph]))
  editor.textStorage?.setAttributedString(content)
  let window = NSWindow(
    contentRect: editor.frame, styleMask: [.titled], backing: .buffered, defer: false)
  window.contentView = editor
  window.makeFirstResponder(editor)
  editor.selectedTextAttributes = [.backgroundColor: NSColor.systemRed.withAlphaComponent(0.6)]
  editor.setSelectedRange(NSRange(location: 7, length: 1))

  let manager = try #require(editor.layoutManager)
  manager.ensureLayout(for: try #require(editor.textContainer))
  let glyph = manager.glyphIndexForCharacter(at: 7)
  let line = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
  let used = manager.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
  #expect(line.height > 14)

  let bitmap = try #require(editor.bitmapImageRepForCachingDisplay(in: editor.bounds))
  editor.cacheDisplay(in: editor.bounds, to: bitmap)
  let origin = editor.textContainerOrigin
  let scale = CGFloat(bitmap.pixelsWide) / editor.bounds.width
  let probeX = Int((origin.x + used.width / 4) * scale)
  let probeY = Int((origin.y + line.minY + 2) * scale)
  let probe = try #require(bitmap.colorAt(x: probeX, y: probeY)).usingColorSpace(.deviceRGB)
  let canvas = try #require(bitmap.colorAt(x: Int(480 * scale), y: Int(190 * scale))).usingColorSpace(.deviceRGB)
  #expect(probe == canvas)
}
