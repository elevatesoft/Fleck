#if os(macOS)
  import AppKit

  @MainActor
  final class InlineHostRevealGate<Host: InlineCullableHost> {
    private static var lookaheadViewports: CGFloat { 1.5 }

    private var owners: Set<ObjectIdentifier> = []
    private var deferred: [Host] = []
    private var isScheduled = false
    private weak var scrollView: NSScrollView?
    private let attach: (Host) -> Bool

    init(attach: @escaping (Host) -> Bool) { self.attach = attach }

    func register(_ host: Host) {
      owners.insert(ObjectIdentifier(host))
    }

    func unregister(_ host: Host) {
      owners.remove(ObjectIdentifier(host))
      forget(host)
    }

    func forget(_ host: Host) {
      deferred.removeAll { $0 === host }
    }

    func isDeferred(_ host: Host) -> Bool {
      deferred.contains { $0 === host }
    }

    func place(
      _ host: Host, frame: NSRect, context: InlineHostCulling.Context?, in scrollView: NSScrollView?
    ) {
      guard owners.contains(ObjectIdentifier(host)), host.isLaidOut else { return }
      if host.superview != nil {
        setHidden(isCulled(host, frame: frame, context: context), for: host)
        return
      }
      guard !revealsImmediately(host, frame: frame, context: context) else {
        forget(host)
        show(host)
        return
      }
      setHidden(true, for: host)
      queue(host, frame: frame, context: context, in: scrollView)
    }

    @discardableResult
    func forceReveal(_ host: Host) -> Bool {
      guard owners.contains(ObjectIdentifier(host)), host.isLaidOut else { return false }
      forget(host)
      return reveal(host)
    }

    func revealAll<Hosts: Sequence>(_ hosts: Hosts) where Hosts.Element == Host {
      for host in hosts where owners.contains(ObjectIdentifier(host)) {
        forget(host)
        if host.isLaidOut {
          reveal(host)
        } else {
          setHidden(true, for: host)
          _ = attachIfNeeded(host)
        }
      }
    }

    private func queue(
      _ host: Host, frame: NSRect, context: InlineHostCulling.Context?, in scrollView: NSScrollView?
    ) {
      guard let context, !context.visible.isEmpty,
        frame.intersects(
          context.visible.insetBy(dx: 0, dy: -context.visible.height * Self.lookaheadViewports)),
        !isDeferred(host)
      else { return }
      self.scrollView = scrollView
      deferred.append(host)
      scheduleReveal()
    }

    private func revealsImmediately(
      _ host: Host, frame: NSRect, context: InlineHostCulling.Context?
    ) -> Bool {
      guard let context else { return true }
      guard !context.voiceOver, !context.printing, !context.visible.isEmpty else { return true }
      if (context.firstResponder as? NSView)?.isDescendant(of: host) == true { return true }
      return frame.intersects(context.visible)
    }

    private func isCulled(_ host: Host, frame: NSRect, context: InlineHostCulling.Context?) -> Bool {
      guard let context else { return false }
      return InlineHostCulling.isCulled(host, frame: frame, context: context)
    }

    private func setHidden(_ hidden: Bool, for host: Host) {
      if host.isHidden != hidden { host.isHidden = hidden }
    }

    @discardableResult
    private func reveal(_ host: Host) -> Bool {
      let needsLayout = host.superview == nil || host.isHidden
      guard show(host) else { return false }
      if needsLayout { host.layoutSubtreeIfNeeded() }
      return true
    }

    @discardableResult
    private func show(_ host: Host) -> Bool {
      guard attachIfNeeded(host) else { return false }
      setHidden(false, for: host)
      return true
    }

    @discardableResult
    private func attachIfNeeded(_ host: Host) -> Bool {
      if host.superview == nil { _ = attach(host) }
      return host.superview != nil
    }

    private func scheduleReveal() {
      guard !isScheduled else { return }
      isScheduled = true
      DispatchQueue.main.async { [weak self] in self?.revealNearest() }
    }

    private func revealNearest() {
      isScheduled = false
      guard let scrollView, scrollView.window != nil,
        !scrollView.documentVisibleRect.isEmpty
      else {
        revealQueued()
        return
      }
      let visible = scrollView.documentVisibleRect
      while let host = takeNearest(in: visible) {
        guard owners.contains(ObjectIdentifier(host)), host.isLaidOut, host.superview == nil
        else { continue }
        if attachIfNeeded(host), !InlineHostCulling.isCulled(host, frame: host.frame, in: scrollView) {
          show(host)
        } else {
          setHidden(true, for: host)
        }
        break
      }
      if !deferred.isEmpty { scheduleReveal() }
    }

    private func takeNearest(in visible: NSRect) -> Host? {
      guard
        let index = deferred.indices.min(by: {
          Self.distance(deferred[$0].frame, to: visible)
            < Self.distance(deferred[$1].frame, to: visible)
        })
      else { return nil }
      return deferred.remove(at: index)
    }

    private func revealQueued() {
      let queued = deferred
      deferred = []
      for host in queued where owners.contains(ObjectIdentifier(host)) && host.isLaidOut {
        reveal(host)
      }
    }

    private static func distance(_ frame: NSRect, to visible: NSRect) -> CGFloat {
      if frame.maxY < visible.minY { return visible.minY - frame.maxY }
      if frame.minY > visible.maxY { return frame.minY - visible.maxY }
      return 0
    }
  }
#endif
