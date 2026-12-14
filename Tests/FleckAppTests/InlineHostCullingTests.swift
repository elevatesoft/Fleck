#if os(macOS)
  import AppKit
  import Testing

  @testable import FleckApp

  @MainActor
  struct InlineHostCullingTests {
    private let visible = NSRect(x: 0, y: 1000, width: 400, height: 400)

    private func cull(
      frame: NSRect, firstResponder: Bool = false, voiceOver: Bool = false, printing: Bool = false,
      visible: NSRect? = nil
    ) -> Bool {
      InlineHostCulling.shouldCull(
        frame: frame, visible: visible ?? self.visible, holdsFirstResponder: firstResponder,
        voiceOver: voiceOver, printing: printing
      )
    }

    @Test func keepsHostsInsideTheViewportAndHalfAViewportAround() {
      #expect(!cull(frame: NSRect(x: 0, y: 1100, width: 400, height: 100)))
      #expect(!cull(frame: NSRect(x: 0, y: 1550, width: 400, height: 100)))
      #expect(!cull(frame: NSRect(x: 0, y: 700, width: 400, height: 200)))
    }

    @Test func culledOnlyBeyondTheMargin() {
      #expect(cull(frame: NSRect(x: 0, y: 1700, width: 400, height: 100)))
      #expect(cull(frame: NSRect(x: 0, y: 100, width: 400, height: 100)))
    }

    @Test func neverCullsForVoiceOverPrintFocusOrAnEmptyViewport() {
      let far = NSRect(x: 0, y: 5000, width: 400, height: 100)
      #expect(cull(frame: far))
      #expect(!cull(frame: far, voiceOver: true))
      #expect(!cull(frame: far, printing: true))
      #expect(!cull(frame: far, firstResponder: true))
      #expect(!cull(frame: far, visible: .zero))
    }
  }
#endif
