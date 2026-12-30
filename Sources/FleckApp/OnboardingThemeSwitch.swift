#if os(macOS) && !FLECK_APPLE_DICTATION_ONLY
  import AppKit
  import FleckCore
  import SwiftUI

  @MainActor
  final class OnboardingThemeSwitch: ObservableObject {
    static let revealDuration = 0.6
    static let fadeDuration = 0.35

    @Published private(set) var outgoing: NSImage?
    @Published private(set) var progress: CGFloat = 0
    @Published private(set) var fades = false
    weak var window: NSWindow?

    func toggle(appState: AppState, reduceMotion: Bool) {
      guard outgoing == nil else { return }
      let next: AppTheme = appState.themeSnapshot.appearance == .dark ? .light : .dark
      guard let image = snapshot() else {
        appState.updatePreferences { $0.theme = next }
        return
      }
      outgoing = image
      progress = 0
      fades = reduceMotion
      appState.suppressesAppearanceCrossfade = true
      appState.updatePreferences { $0.theme = next }
      appState.suppressesAppearanceCrossfade = false
      Task { @MainActor in
        await Task.yield()
        let animation: Animation = reduceMotion
          ? .easeInOut(duration: Self.fadeDuration)
          : .timingCurve(0.76, 0, 0.24, 1, duration: Self.revealDuration)
        withAnimation(animation) {
          progress = 1
        } completion: {
          self.outgoing = nil
          self.progress = 0
        }
      }
    }

    private func snapshot() -> NSImage? {
      guard let view = window?.contentView, !view.bounds.isEmpty,
        let representation = view.bitmapImageRepForCachingDisplay(in: view.bounds)
      else { return nil }
      view.cacheDisplay(in: view.bounds, to: representation)
      let image = NSImage(size: view.bounds.size)
      image.addRepresentation(representation)
      return image
    }
  }

  struct OnboardingThemeReveal: View {
    @ObservedObject var controller: OnboardingThemeSwitch

    var body: some View {
      if let outgoing = controller.outgoing {
        Image(nsImage: outgoing)
          .resizable()
          .opacity(controller.fades ? 1 - controller.progress : 1)
          .mask {
            OnboardingRevealMask(progress: controller.fades ? 0 : controller.progress)
              .fill(style: FillStyle(eoFill: true))
          }
          .allowsHitTesting(false)
          .accessibilityHidden(true)
      }
    }
  }

  struct OnboardingRevealMask: Shape {
    var progress: CGFloat

    var animatableData: CGFloat {
      get { progress }
      set { progress = newValue }
    }

    static func radius(in size: CGSize) -> CGFloat {
      let center = OnboardingThemeButton.center
      return hypot(max(center.x, size.width - center.x), max(center.y, size.height - center.y)) + 2
    }

    func path(in rect: CGRect) -> Path {
      var path = Path(rect)
      guard progress > 0 else { return path }
      let center = OnboardingThemeButton.center
      let radius = Self.radius(in: rect.size) * progress
      path.addPath(
        Path(ellipseIn: CGRect(
          x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2
        )).intersection(Path(rect))
      )
      return path
    }
  }

  struct OnboardingThemeButton: View {
    nonisolated static let origin = CGPoint(x: 92, y: 14)
    nonisolated static let size: CGFloat = 24
    nonisolated static let center = CGPoint(x: origin.x + size / 2, y: origin.y + size / 2)

    @FleckReduceMotion private var reduceMotion
    @FocusState private var isFocused: Bool
    let isDark: Bool
    let ink: Color
    let action: () -> Void

    var body: some View {
      Button(action: action) {
        ZStack {
          Circle()
            .frame(width: 12.4, height: 12.4)
            .scaleEffect(isDark ? 0.62 : 1)
            .mask {
              ZStack {
                Rectangle()
                Circle()
                  .frame(width: 10, height: 10)
                  .offset(x: isDark ? 13 : 4, y: isDark ? -12.8 : -3.8)
                  .blendMode(.destinationOut)
              }
              .compositingGroup()
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.28), value: isDark)
          OnboardingSunRays()
            .stroke(style: .init(lineWidth: 1.4, lineCap: .round))
            .opacity(isDark ? 1 : 0)
            .animation(
              reduceMotion ? nil : .easeOut(duration: 0.2).delay(isDark ? 0.08 : 0), value: isDark
            )
        }
        .frame(width: 16, height: 16)
        .foregroundStyle(ink)
        .frame(width: Self.size, height: Self.size)
        .contentShape(Rectangle())
      }
      .buttonStyle(FleckQuietButtonStyle(cornerRadius: 6, usesPinnedHeaderPaint: false))
      .background(OnboardingTitlebarClick(action: action))
      .focused($isFocused)
      .fleckNeutralControlOutline(isFocused: isFocused, cornerRadius: 6)
      .accessibilityLabel(isDark ? "Switch to light" : "Switch to dark")
      .help(isDark ? "Switch to light" : "Switch to dark")
      .accessibilityIdentifier("onboarding-theme")
    }
  }

  private struct OnboardingTitlebarClick: NSViewRepresentable {
    let action: () -> Void

    final class Host: NSView {
      var action: () -> Void = {}
      private var monitor: Any?

      override func hitTest(_ point: NSPoint) -> NSView? { nil }

      override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stop()
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
          let location = event.locationInWindow
          let windowNumber = event.windowNumber
          let isHandled = MainActor.assumeIsolated {
            self?.handle(location, windowNumber: windowNumber) ?? false
          }
          return isHandled ? nil : event
        }
      }

      func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
      }

      private func handle(_ location: NSPoint, windowNumber: Int) -> Bool {
        guard let window, window.windowNumber == windowNumber, window.attachedSheet == nil,
          bounds.contains(convert(location, from: nil))
        else { return false }
        action()
        return true
      }
    }

    func makeNSView(context: Context) -> Host {
      let view = Host()
      view.action = action
      return view
    }

    func updateNSView(_ view: Host, context: Context) { view.action = action }

    static func dismantleNSView(_ view: Host, coordinator: Void) { view.stop() }
  }

  private struct OnboardingSunRays: Shape {
    func path(in rect: CGRect) -> Path {
      let unit = rect.width / 16
      let rays: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
        (8, 0.6, 8, 2.2), (8, 13.8, 8, 15.4), (0.6, 8, 2.2, 8), (13.8, 8, 15.4, 8),
        (2.8, 2.8, 3.9, 3.9), (12.1, 12.1, 13.2, 13.2),
        (2.8, 13.2, 3.9, 12.1), (12.1, 3.9, 13.2, 2.8),
      ]
      var path = Path()
      for ray in rays {
        path.move(to: CGPoint(x: ray.0 * unit, y: ray.1 * unit))
        path.addLine(to: CGPoint(x: ray.2 * unit, y: ray.3 * unit))
      }
      return path
    }
  }

  struct OnboardingWindowReader: NSViewRepresentable {
    let onWindow: @MainActor (NSWindow?) -> Void

    final class Host: NSView {
      var onWindow: @MainActor (NSWindow?) -> Void = { _ in }

      override func hitTest(_ point: NSPoint) -> NSView? { nil }

      override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onWindow(window)
      }
    }

    func makeNSView(context: Context) -> Host {
      let view = Host()
      view.onWindow = onWindow
      return view
    }

    func updateNSView(_ view: Host, context: Context) {
      view.onWindow = onWindow
    }
  }
#endif
