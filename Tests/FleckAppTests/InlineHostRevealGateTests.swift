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
        gate.register(host)
        return host
      }

      var context: InlineHostCulling.Context? {
        InlineHostCulling.Context(scrollView: scrollView)
      }

      func place(_ host: Host) {
        gate.place(host, frame: host.frame, context: context, in: scrollView)
      }

      func scroll(toY y: CGFloat) {
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: y))
        scrollView.reflectScrolledClipView(scrollView.contentView)
      }
    }

    private func drainQueue() async {
      await Task.yield()
      try? await Task.sleep(for: .milliseconds(30))
    }

    @Test func attachesVisibleHostsAtOnceAndMarginHostsOnePerTurnNearestFirst() async {
      let fixture = Fixture()
      let visible = fixture.host(atY: 100)
      let nearMargin = fixture.host(atY: 450)
      let farMargin = fixture.host(atY: 550)
      fixture.place(visible)
      #expect(visible.superview === fixture.document)
      #expect(!visible.isHidden)
      fixture.place(farMargin)
      fixture.place(nearMargin)
      #expect(farMargin.superview == nil && nearMargin.superview == nil)
      #expect(farMargin.isHidden && nearMargin.isHidden)

      await drainQueue()
      #expect(nearMargin.superview === fixture.document)
      #expect(farMargin.superview === fixture.document)
      #expect(!nearMargin.isHidden && !farMargin.isHidden)
      #expect(fixture.log.order.map { $0.frame.minY } == [100, 450, 550])
    }

    @Test func neverAttachesAHostTheOwnerRefuses() async {
      let fixture = Fixture()
      let refused = fixture.host(atY: 450)
      fixture.log.refused.insert(ObjectIdentifier(refused))
      fixture.place(refused)
      #expect(fixture.gate.isDeferred(refused))

      await drainQueue()
      #expect(refused.superview == nil)
      fixture.gate.revealAll([refused])
      #expect(refused.superview == nil)
    }

    @Test func removedOrInvalidatedHostsAreNotReattached() async {
      let fixture = Fixture()
      let removed = fixture.host(atY: 450)
      let invalidated = fixture.host(atY: 500)
      let stale = fixture.host(atY: 550)
      fixture.place(removed)
      fixture.place(invalidated)
      fixture.place(stale)
      #expect(fixture.gate.isDeferred(removed) && fixture.gate.isDeferred(invalidated))
      fixture.gate.unregister(removed)
      #expect(!fixture.gate.isDeferred(removed))
      invalidated.isLaidOut = false
      fixture.gate.forget(invalidated)
      fixture.place(removed)
      stale.isLaidOut = false
      #expect(removed.superview == nil)

      await drainQueue()
      #expect(removed.superview == nil)
      #expect(invalidated.superview == nil)
      #expect(stale.superview == nil)
      #expect(!fixture.gate.forceReveal(removed))
      fixture.gate.revealAll([removed])
      #expect(removed.superview == nil)
    }

    @Test func aDeferredHostScrolledOutBeforeItsTurnStaysManagedByCulling() async {
      let fixture = Fixture()
      let host = fixture.host(atY: 500)
      fixture.place(host)
      #expect(fixture.gate.isDeferred(host))
      fixture.scroll(toY: 2000)

      await drainQueue()
      #expect(host.superview === fixture.document)
      #expect(host.isLaidOut)
      #expect(host.isHidden)
    }

    @Test func forceRevealAttachesAQueuedHostBeforeAndAfterItsTurn() async {
      let fixture = Fixture()
      let first = fixture.host(atY: 450)
      let queued = fixture.host(atY: 550)
      fixture.place(first)
      fixture.place(queued)
      #expect(fixture.gate.isDeferred(first) && fixture.gate.isDeferred(queued))

      #expect(fixture.gate.forceReveal(queued))
      #expect(queued.superview === fixture.document)
      #expect(!queued.isHidden && queued.isLaidOut)
      #expect(!fixture.gate.isDeferred(queued))

      await drainQueue()
      #expect(first.superview === fixture.document)
      #expect(queued.superview === fixture.document && !queued.isHidden)

      #expect(fixture.gate.forceReveal(first))
      #expect(!first.isHidden)
    }

    @Test func twoSynchronousScrollPassesShowAHostBeforeTheQueueDrains() async {
      let fixture = Fixture()
      let host = fixture.host(atY: 700)
      fixture.place(host)
      #expect(host.superview == nil && fixture.gate.isDeferred(host))

      fixture.scroll(toY: 200)
      fixture.place(host)
      #expect(host.superview == nil)
      #expect(host.isHidden)
      #expect(host.isLaidOut)
      #expect(fixture.gate.isDeferred(host))

      fixture.scroll(toY: 500)
      fixture.place(host)
      #expect(host.superview === fixture.document)
      #expect(!host.isHidden)

      await drainQueue()
      #expect(host.superview === fixture.document && !host.isHidden)
    }

    @Test func attachesHostsThatScrollIntoTheMargin() {
      let fixture = Fixture()
      let far = fixture.host(atY: 1500)
      fixture.place(far)
      #expect(far.superview == nil)
      #expect(far.isHidden)
      #expect(!fixture.gate.isDeferred(far))

      fixture.scroll(toY: 1200)
      fixture.place(far)
      #expect(far.superview === fixture.document)
      #expect(!far.isHidden)
    }

    @Test func queuesOnlyTheLookaheadBandWhileIdle() async {
      let fixture = Fixture()
      let ahead = fixture.host(atY: 800)
      let far = fixture.host(atY: 3000)
      fixture.place(ahead)
      fixture.place(far)
      #expect(ahead.superview == nil && fixture.gate.isDeferred(ahead))
      #expect(!fixture.gate.isDeferred(far))

      await drainQueue()
      #expect(ahead.superview === fixture.document)
      #expect(ahead.isHidden)
      #expect(far.superview == nil)
    }

    @Test func attachesImmediatelyWithoutAWindow() {
      let fixture = Fixture()
      let host = fixture.host(atY: 3000)
      fixture.gate.place(host, frame: host.frame, context: nil, in: nil)
      #expect(host.superview === fixture.document)
      #expect(!host.isHidden)
      #expect(!fixture.gate.isDeferred(host))
    }

    @Test func outputRevealAttachesEveryOwnedHostAndOnlyShowsPositionedOnes() {
      let fixture = Fixture()
      let positioned = fixture.host(atY: 3000)
      let unpositioned = Host(frame: .zero)
      fixture.gate.register(unpositioned)
      #expect(!unpositioned.isHidden)
      fixture.place(positioned)
      #expect(positioned.superview == nil)

      fixture.gate.revealAll([positioned, unpositioned])
      #expect(positioned.superview === fixture.document)
      #expect(!positioned.isHidden)
      #expect(unpositioned.superview === fixture.document)
      #expect(unpositioned.isHidden)
      #expect(!fixture.gate.forceReveal(unpositioned))
    }

    @Test func anUnpositionedHostStaysDetachedAndUnqueuedEvenWhenItsFrameIsVisible() async {
      let fixture = Fixture()
      let stale = fixture.host(atY: 100)
      stale.isLaidOut = false
      stale.isHidden = true
      fixture.place(stale)
      #expect(stale.superview == nil)
      #expect(stale.isHidden)
      #expect(!fixture.gate.isDeferred(stale))

      await drainQueue()
      #expect(stale.superview == nil)
      #expect(stale.isHidden)
      #expect(!fixture.gate.forceReveal(stale))
    }
  }
#endif
