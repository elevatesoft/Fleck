#if os(macOS)
  import AppKit

  @MainActor
  final class InlineHostRevealGate<Host: InlineCullableHost> {
    private let revealed = NSHashTable<Host>.weakObjects()
    private var deferred: [Host] = []
    private var isScheduled = false
    private weak var scrollView: NSScrollView?
    private let attach: (Host) -> Bool

    init(attach: @escaping (Host) -> Bool) { self.attach = attach }

    @discardableResult
    private func place(_ host: Host) -> Bool {
      if host.superview == nil { _ = attach(host) }
      return host.superview != nil
    }

    func forget(_ host: Host) {
      deferred.removeAll { $0 === host }
    }

    func isDeferred(_ host: Host) -> Bool {
      deferred.contains { $0 === host }
    }

    func attachEntering(_ hosts: [Host], in scrollView: NSScrollView?) {
      for host in hosts where host.superview == nil && host.isLaidOut {
        guard !InlineHostCulling.isCulled(host, frame: host.frame, in: scrollView) else {
          prefetch(host, frame: host.frame, in: scrollView)
          continue
        }
        if !admits(host, frame: host.frame, in: scrollView) {
          host.isLaidOut = false
          host.isHidden = true
        }
      }
    }

    func admits(_ host: Host, frame: NSRect, in scrollView: NSScrollView?, force: Bool = false) -> Bool {
      if force || revealed.contains(host) {
        revealed.add(host)
        place(host)
        return true
      }
      guard let scrollView, scrollView.window != nil, !NSWorkspace.shared.isVoiceOverEnabled,
        NSPrintOperation.current == nil,
        !((scrollView.window?.firstResponder as? NSView)?.isDescendant(of: host) ?? false),
        !scrollView.documentVisibleRect.isEmpty
      else {
        revealed.add(host)
        place(host)
        return true
      }
      if frame.intersects(scrollView.documentVisibleRect) {
        revealed.add(host)
        place(host)
        return true
      }
      self.scrollView = scrollView
      if !deferred.contains(where: { $0 === host }) { deferred.append(host) }
      scheduleReveal()
      return false
    }

    func prefetch(_ host: Host, frame: NSRect, in scrollView: NSScrollView?) {
      guard host.superview == nil, !revealed.contains(host), let scrollView, scrollView.window != nil
      else { return }
      let visible = scrollView.documentVisibleRect
      guard !visible.isEmpty,
        frame.intersects(visible.insetBy(dx: 0, dy: -visible.height * Self.prefetchMargin))
      else { return }
      self.scrollView = scrollView
      if !deferred.contains(where: { $0 === host }) { deferred.append(host) }
      scheduleReveal()
    }

    private static var prefetchMargin: CGFloat { 1.5 }

    private func scheduleReveal() {
      guard !isScheduled else { return }
      isScheduled = true
      DispatchQueue.main.async { [weak self] in self?.revealNearest() }
    }

    func revealAll(_ hosts: [Host]) {
      for host in hosts where place(host) { revealed.add(host) }
      for host in deferred where host.superview != nil {
        host.isLaidOut = true
        host.isHidden = false
      }
      deferred = []
    }

    private func revealNearest() {
      isScheduled = false
      deferred.removeAll { revealed.contains($0) }
      guard let scrollView, scrollView.window != nil else { revealAll(deferred); return }
      let visible = scrollView.documentVisibleRect
      guard let index = deferred.indices.min(by: {
        Self.distance(deferred[$0].frame, to: visible) < Self.distance(deferred[$1].frame, to: visible)
      }) else { return }
      let host = deferred.remove(at: index)
      if place(host) {
        revealed.add(host)
        host.isLaidOut = true
        host.isHidden = InlineHostCulling.isCulled(host, frame: host.frame, in: scrollView)
      }
      if !deferred.isEmpty { scheduleReveal() }
    }

    private static func distance(_ frame: NSRect, to visible: NSRect) -> CGFloat {
      if frame.maxY < visible.minY { return visible.minY - frame.maxY }
      if frame.minY > visible.maxY { return frame.minY - visible.maxY }
      return 0
    }
  }
#endif
