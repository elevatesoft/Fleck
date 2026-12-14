#if os(macOS)
  import AppKit
  import Testing

  @testable import FleckApp

  @MainActor
  struct InlineHostRevealGateTests {
    @MainActor
    private final class Host: NSView, InlineCullableHost {
      var isLaidOut = false
    }

    @MainActor
    private final class AttachLog {
      var order: [Host] = []
      var refused: Set<ObjectIdentifier> = []
    }

    @MainActor
    private struct Fixture {
      let window: NSWindow
      let scrollView: NSScrollView
      let document: NSView
      let gate: InlineHostRevealGate<Host>
      let log = AttachLog()

      init() {
        window = NSWindow(
          contentRect: NSRect(x: 0, y: 0, width: 400, height: 400), styleMask: [.titled],
          backing: .buffered, defer: true)
        scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        document = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 4000))
        scrollView.documentView = document
        window.contentView = scrollView
        let document = document
        let log = log
        gate = InlineHostRevealGate<Host> { host in
          guard !log.refused.contains(ObjectIdentifier(host)) else { return false }
          document.addSubview(host)
          log.order.append(host)
          return true
        }
      }

      func host(atY y: CGFloat) -> Host {
        let host = Host(frame: NSRect(x: 0, y: y, width: 400, height: 100))
        host.isLaidOut = true
        return host
      }

      func scroll(toY y: CGFloat) {
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: y))
        scrollView.reflectScrolledClipView(scrollView.contentView)
      }
    }

    @Test func attachesVisibleHostsAtOnceAndMarginHostsOnePerTurnNearestFirst() async {
      let fixture = Fixture()
      let visible = fixture.host(atY: 100)
      let nearMargin = fixture.host(atY: 450)
      let farMargin = fixture.host(atY: 550)
      #expect(fixture.gate.admits(visible, frame: visible.frame, in: fixture.scrollView))
      #expect(visible.superview === fixture.document)
      #expect(!fixture.gate.admits(farMargin, frame: farMargin.frame, in: fixture.scrollView))
      #expect(!fixture.gate.admits(nearMargin, frame: nearMargin.frame, in: fixture.scrollView))
      #expect(farMargin.superview == nil && nearMargin.superview == nil)

      await Task.yield()
      try? await Task.sleep(for: .milliseconds(30))
      #expect(nearMargin.superview === fixture.document)
      #expect(farMargin.superview === fixture.document)
      #expect(fixture.log.order.map { $0.frame.minY } == [100, 450, 550])
    }

    @Test func neverAttachesAHostTheOwnerRefusesOrForgets() async {
      let fixture = Fixture()
      let removed = fixture.host(atY: 450)
      let forgotten = fixture.host(atY: 500)
      #expect(!fixture.gate.admits(removed, frame: removed.frame, in: fixture.scrollView))
      #expect(!fixture.gate.admits(forgotten, frame: forgotten.frame, in: fixture.scrollView))
      fixture.log.refused.insert(ObjectIdentifier(removed))
      fixture.gate.forget(forgotten)
      #expect(!fixture.gate.isDeferred(forgotten))

      await Task.yield()
      try? await Task.sleep(for: .milliseconds(30))
      #expect(removed.superview == nil)
      #expect(forgotten.superview == nil)
      fixture.gate.revealAll([removed])
      #expect(removed.superview == nil)
    }

    @Test func aDeferredHostScrolledOutBeforeItsTurnStaysManagedByCulling() async {
      let fixture = Fixture()
      let host = fixture.host(atY: 500)
      #expect(!fixture.gate.admits(host, frame: host.frame, in: fixture.scrollView))
      host.isLaidOut = false
      host.isHidden = true
      fixture.scroll(toY: 2000)

      await Task.yield()
      try? await Task.sleep(for: .milliseconds(30))
      #expect(host.superview === fixture.document)
      #expect(host.isLaidOut)
      #expect(host.isHidden)
    }

    @Test func forceAndRevealAllAttachEverythingSynchronously() {
      let fixture = Fixture()
      let forced = fixture.host(atY: 3000)
      #expect(fixture.gate.admits(forced, frame: forced.frame, in: fixture.scrollView, force: true))
      #expect(forced.superview === fixture.document)

      let deferred = fixture.host(atY: 500)
      let far = fixture.host(atY: 3500)
      #expect(!fixture.gate.admits(deferred, frame: deferred.frame, in: fixture.scrollView))
      deferred.isLaidOut = false
      deferred.isHidden = true
      fixture.gate.revealAll([deferred, far])
      #expect(deferred.superview === fixture.document)
      #expect(far.superview === fixture.document)
      #expect(deferred.isLaidOut && !deferred.isHidden)
    }

    @Test func attachesHostsThatScrollIntoTheMargin() async {
      let fixture = Fixture()
      let far = fixture.host(atY: 1500)
      far.isHidden = true
      #expect(far.superview == nil)
      fixture.gate.attachEntering([far], in: fixture.scrollView)
      #expect(far.superview == nil)

      fixture.scroll(toY: 1200)
      fixture.gate.attachEntering([far], in: fixture.scrollView)
      #expect(far.superview === fixture.document)
    }

    @Test func prefetchesHostsWithinTheLookaheadBandWhileIdleAndSkipsFarOnes() async {
      let fixture = Fixture()
      let ahead = fixture.host(atY: 800)
      let far = fixture.host(atY: 3000)
      fixture.gate.prefetch(ahead, frame: ahead.frame, in: fixture.scrollView)
      fixture.gate.prefetch(far, frame: far.frame, in: fixture.scrollView)
      #expect(ahead.superview == nil)

      await Task.yield()
      try? await Task.sleep(for: .milliseconds(30))
      #expect(ahead.superview === fixture.document)
      #expect(far.superview == nil)
    }

    @Test func attachesImmediatelyWithoutAWindow() {
      let fixture = Fixture()
      let host = fixture.host(atY: 3000)
      #expect(fixture.gate.admits(host, frame: host.frame, in: nil))
      #expect(host.superview === fixture.document)
    }
  }
#endif
