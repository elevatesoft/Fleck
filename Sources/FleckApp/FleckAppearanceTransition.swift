#if os(macOS)
  import AppKit
  import QuartzCore

  @MainActor
  enum FleckAppearanceTransition {
    static let duration: TimeInterval = 0.16

    static func crossfade(
      reduceMotion: Bool,
      windows: [NSWindow]? = nil,
      duration: TimeInterval = FleckAppearanceTransition.duration,
      change: (() -> Void)? = nil
    ) {
      guard !reduceMotion else {
        change?()
        return
      }
      let overlays = (windows ?? NSApp?.windows ?? []).compactMap(AppearanceSnapshotOverlay.install)
      change?()
      guard !overlays.isEmpty else { return }
      DispatchQueue.main.async {
        NSAnimationContext.runAnimationGroup { context in
          context.duration = duration
          context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
          for overlay in overlays {
            overlay.view.animator().alphaValue = 0
          }
        } completionHandler: {
          MainActor.assumeIsolated {
            for overlay in overlays {
              overlay.remove()
            }
          }
        }
      }
    }
  }

  @MainActor
  final class AppearanceSnapshotOverlay {
    let view: AppearanceSnapshotView
    private weak var host: NSView?

    private init(view: AppearanceSnapshotView, host: NSView) {
      self.view = view
      self.host = host
    }

    static func install(on window: NSWindow) -> AppearanceSnapshotOverlay? {
      guard window.isVisible, window.alphaValue > 0 else { return nil }
      guard let contentView = window.contentView,
        contentView.bounds.width > 1, contentView.bounds.height > 1
      else { return nil }
      let host = contentView.superview ?? contentView
      guard let snapshot = snapshot(of: contentView) else { return nil }
      let overlay = AppearanceSnapshotView(
        frame: host.convert(contentView.bounds, from: contentView)
      )
      overlay.image = snapshot
      overlay.imageScaling = .scaleAxesIndependently
      overlay.wantsLayer = true
      overlay.layer?.backgroundColor = window.backgroundColor.cgColor
      overlay.setAccessibilityElement(false)
      if host === contentView {
        host.addSubview(overlay, positioned: .above, relativeTo: nil)
      } else {
        host.addSubview(overlay, positioned: .above, relativeTo: contentView)
      }
      return AppearanceSnapshotOverlay(view: overlay, host: host)
    }

    func remove() {
      view.removeFromSuperview()
    }

    private static func snapshot(of view: NSView) -> NSImage? {
      guard let representation = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
        return nil
      }
      view.cacheDisplay(in: view.bounds, to: representation)
      let image = NSImage(size: view.bounds.size)
      image.addRepresentation(representation)
      return image
    }
  }

  final class AppearanceSnapshotView: NSImageView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
  }
#endif
