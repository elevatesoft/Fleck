#if os(macOS)
  import AppKit
  import SwiftUI

  enum FleckRootContent: Equatable {
    case loading
    case resumeOnboarding
    case onboarding
    case notes
    case blocked
  }

  enum FleckRootPresentation {
    static func menuBar(for state: OnboardingGateState) -> FleckRootContent {
      switch state {
      case .loading: .loading
      case .required: .resumeOnboarding
      case .complete: .notes
      case .blocked: .blocked
      }
    }

    static func pinned(for state: OnboardingGateState) -> FleckRootContent {
      switch state {
      case .loading: .loading
      case .required: .onboarding
      case .complete: .notes
      case .blocked: .blocked
      }
    }
  }

  #if !FLECK_APPLE_DICTATION_ONLY
  struct OnboardingLaunch: ViewModifier {
    @Environment(\.openWindow) private var openWindow
    let onboarding: OnboardingCoordinator

    func body(content: Content) -> some View {
      content.task {
        await onboarding.bootstrap()
        guard onboarding.gateState == .required else { return }
        openWindow(id: OnboardingWindowPresenter.windowIdentifier)
      }
    }
  }

  struct FleckMenuBarRoot: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.openWindow) private var openWindow
    @ObservedObject var onboarding: OnboardingCoordinator
    @ObservedObject var dictationRuntime: DictationRuntime
    @State private var openedOnboarding = false

    var body: some View {
      Group {
        switch FleckRootPresentation.menuBar(for: onboarding.gateState) {
        case .loading:
          ProgressView("Opening Fleck…")
            .padding(28)
        case .resumeOnboarding:
          OnboardingResumePanel {
            openWindow(id: OnboardingWindowPresenter.windowIdentifier)
          }
        case .notes:
          NotesPanel(dictationRuntime: dictationRuntime)
        case .blocked:
          NotesPanel(dictationRuntime: dictationRuntime)
        case .onboarding:
          EmptyView()
        }
      }
      .task {
        await onboarding.bootstrap()
        openOnboardingIfNeeded()
      }
      .onChange(of: onboarding.gateState) {
        openOnboardingIfNeeded()
      }
    }

    private func openOnboardingIfNeeded() {
      guard onboarding.gateState == .required, !openedOnboarding else { return }
      openedOnboarding = true
      openWindow(id: OnboardingWindowPresenter.windowIdentifier)
    }
  }
  #endif

  struct FleckPinnedNotesRoot: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.pinnedNotesSession) private var pinnedNotesSession
    var isRestored = false
    #if FLECK_APPLE_DICTATION_ONLY
    @ObservedObject var dictationRuntime: AppleToolbarDictation
    #else
    @ObservedObject var onboarding: OnboardingCoordinator
    @ObservedObject var dictationRuntime: DictationRuntime
    #endif

    var body: some View {
      Group {
        #if FLECK_APPLE_DICTATION_ONLY
        pinnedNotes
        #else
        switch FleckRootPresentation.pinned(for: onboarding.gateState) {
        case .loading:
          ProgressView("Opening Fleck…")
            .frame(width: 520, height: 430)
        case .onboarding:
          OnboardingFlowView(
            coordinator: onboarding,
            dictationRuntime: dictationRuntime
          )
        case .notes:
          pinnedNotes
        case .blocked:
          pinnedNotes
        case .resumeOnboarding:
          EmptyView()
        }
        #endif
      }
      .modifier(PinnedWindowTitlebar())
      .background(
        OnboardingWindowPresenter(
          gateState: gateState,
          completedSize: NSSize(
            width: appState.preferences.pinnedPanelWidth,
            height: appState.preferences.pinnedPanelHeight
          ),
          onCompletedResize: { size in
            guard appState.preferences.pinnedPanelWidth != size.width
              || appState.preferences.pinnedPanelHeight != size.height
            else { return }
            appState.updatePreferences {
              $0.pinnedPanelWidth = size.width
              $0.pinnedPanelHeight = size.height
            }
          },
          isRestored: isRestored,
          onCompletedWindow: { [appState] window in
            pinnedNotesSession?.track(window) { appState.workspace.selectedNoteID }
          }
        )
      )
      .onChange(of: appState.workspace.selectedNoteID) {
        if gateState == .complete { pinnedNotesSession?.selectionChanged() }
      }
      #if !FLECK_APPLE_DICTATION_ONLY
      .task {
        await onboarding.bootstrap()
      }
      #endif
    }

    private var pinnedNotes: some View {
      NotesPanel(dictationRuntime: dictationRuntime, isPinned: true, sizing: .container)
        .ignoresSafeArea(.container, edges: .top)
    }

    private var gateState: OnboardingGateState {
      #if FLECK_APPLE_DICTATION_ONLY
        .complete
      #else
        onboarding.gateState
      #endif
    }
  }

  private struct PinnedWindowTitlebar: ViewModifier {
    func body(content: Content) -> some View {
      let content = content.toolbarBackground(.hidden, for: .windowToolbar)
      if #available(macOS 15, *) {
        content.toolbar(removing: .title)
      } else {
        content
      }
    }
  }

  struct OnboardingResumePanel: View {
    let resume: () -> Void

    var body: some View {
      VStack(alignment: .leading, spacing: 12) {
        Label("Finish setting up Fleck", systemImage: "sparkles")
          .font(.headline)
        Text("Your place is saved. Continue onboarding to use Fleck.")
          .font(.callout)
          .foregroundStyle(.secondary)
        Button("Resume Onboarding", action: resume)
          .buttonStyle(.borderedProminent)
      }
      .padding(20)
      .frame(width: 320, alignment: .leading)
    }
  }

  final class WindowAttachmentView: NSView {
    var onAttach: (() -> Void)?

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      if window != nil { onAttach?() }
    }
  }

  struct OnboardingWindowPresenter: NSViewRepresentable {
    nonisolated static let windowIdentifier = "pinned-notes"
    nonisolated static let onboardingTitle = "Welcome to Fleck"
    nonisolated static let completedTitle = "Fleck"
    nonisolated static let defaultSize = NSSize(width: 1_280, height: 800)
    nonisolated static let minimumSize = NSSize(width: 960, height: 600)
    nonisolated static let completedMinimumSize = NSSize(width: 480, height: 320)

    let gateState: OnboardingGateState
    let completedSize: NSSize
    let onCompletedResize: (NSSize) -> Void
    var isRestored = false
    var onCompletedWindow: (NSWindow) -> Void = { _ in }

    nonisolated static func clampedCompletedSize(
      _ size: NSSize,
      visibleFrame: NSRect
    ) -> NSSize {
      NSSize(
        width: min(max(size.width, completedMinimumSize.width), visibleFrame.width),
        height: min(max(size.height, completedMinimumSize.height), visibleFrame.height)
      )
    }

    @MainActor static func maximumCompletedContentSize(
      for window: NSWindow,
      visibleFrame: NSRect
    ) -> NSSize {
      window.contentRect(forFrameRect: visibleFrame).size
    }

    nonisolated static func clampedCompletedSize(
      _ size: NSSize,
      maximumContentSize: NSSize
    ) -> NSSize {
      NSSize(
        width: min(max(size.width, completedMinimumSize.width), maximumContentSize.width),
        height: min(max(size.height, completedMinimumSize.height), maximumContentSize.height)
      )
    }

    func makeCoordinator() -> Coordinator {
      Coordinator()
    }

    func makeNSView(context _: Context) -> WindowAttachmentView {
      WindowAttachmentView(frame: .zero)
    }

    func updateNSView(_ view: WindowAttachmentView, context: Context) {
      let coordinator = context.coordinator
      let apply = { [weak view] in
        DispatchQueue.main.async {
          coordinator.apply(
            gateState: gateState,
            completedSize: completedSize,
            onCompletedResize: onCompletedResize,
            to: view?.window,
            isRestored: isRestored,
            onCompletedWindow: onCompletedWindow
          )
        }
      }
      view.onAttach = apply
      apply()
    }

    @MainActor
    final class Coordinator: NSObject {
      private let visibleFrameProvider: (NSWindow) -> NSRect
      private var appliedState: OnboardingGateState?
      private weak var observedWindow: NSWindow?
      private var onCompletedResize: ((NSSize) -> Void)?
      private var onCompletedWindow: ((NSWindow) -> Void)?
      private var visibilityObservation: NSKeyValueObservation?
      private var isTitlebarReconcileScheduled = false

      init(
        visibleFrameProvider: @escaping (NSWindow) -> NSRect = { window in
          window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? window.frame
        }
      ) {
        self.visibleFrameProvider = visibleFrameProvider
      }

      isolated deinit {
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
      }

      func apply(
        gateState: OnboardingGateState,
        completedSize: NSSize,
        onCompletedResize: @escaping (NSSize) -> Void,
        to window: NSWindow?,
        isRestored: Bool = false,
        onCompletedWindow: @escaping (NSWindow) -> Void = { _ in }
      ) {
        guard let window else { return }
        window.isRestorable = false
        self.onCompletedWindow = onCompletedWindow
        observe(window: window, onCompletedResize: onCompletedResize)
        guard appliedState != gateState else {
          reconcileTitlebar()
          return
        }
        appliedState = gateState
        if gateState == .complete { window.styleMask.insert(.resizable) }
        reconcileTitlebar()
        switch gateState {
        case .required:
          setOnboardingChrome(for: window, enabled: true)
          window.title = OnboardingWindowPresenter.onboardingTitle
          applyOnboardingBounds(to: window)
          NSApp.activate(ignoringOtherApps: true)
          window.makeKeyAndOrderFront(nil)
        case .complete:
          setOnboardingChrome(for: window, enabled: false)
          window.title = OnboardingWindowPresenter.completedTitle
          window.contentMinSize = OnboardingWindowPresenter.completedMinimumSize
          if isRestored {
            let maximum = OnboardingWindowPresenter.maximumCompletedContentSize(
              for: window, visibleFrame: visibleFrameProvider(window))
            window.contentMaxSize = maximum
            window.contentMinSize = NSSize(
              width: min(window.contentMinSize.width, maximum.width),
              height: min(window.contentMinSize.height, maximum.height))
          } else {
            applyCompletedBounds(to: window, requestedSize: completedSize)
          }
          if window.isVisible { onCompletedWindow(window) }
        case .blocked, .loading:
          break
        }
      }

      private func setOnboardingChrome(for window: NSWindow, enabled: Bool) {
        window.standardWindowButton(.miniaturizeButton)?.isEnabled = !enabled
        window.standardWindowButton(.zoomButton)?.isEnabled = !enabled
      }

      private func applyOnboardingBounds(to window: NSWindow) {
        let visibleFrame = visibleFrameProvider(window)
        let available = visibleFrame.size
        let minimum = OnboardingWindowPresenter.minimumSize
        window.contentMinSize = NSSize(
          width: min(minimum.width, available.width), height: min(minimum.height, available.height)
        )
        let preferred = OnboardingWindowPresenter.defaultSize
        let size = NSSize(
          width: min(preferred.width, available.width), height: min(preferred.height, available.height)
        )
        window.setFrame(
          NSRect(
            x: visibleFrame.midX - size.width / 2, y: visibleFrame.midY - size.height / 2,
            width: size.width, height: size.height
          ),
          display: true
        )
      }

      private func reconcileTitlebar() {
        guard let appliedState, appliedState != .loading, let window = observedWindow
        else { return }
        if !window.styleMask.contains(.fullSizeContentView) {
          window.styleMask.insert(.fullSizeContentView)
        }
        if window.titleVisibility != .hidden { window.titleVisibility = .hidden }
        if !window.titlebarAppearsTransparent { window.titlebarAppearsTransparent = true }
        if window.titlebarSeparatorStyle != .none { window.titlebarSeparatorStyle = .none }
      }

      private func observe(
        window: NSWindow,
        onCompletedResize: @escaping (NSSize) -> Void
      ) {
        self.onCompletedResize = onCompletedResize
        guard observedWindow !== window else { return }
        if let observedWindow {
          NotificationCenter.default.removeObserver(self, name: nil, object: observedWindow)
        }
        let workspaceNotifications = NSWorkspace.shared.notificationCenter
        workspaceNotifications.removeObserver(self)
        observedWindow = window
        appliedState = nil
        for name in [
          NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
          NSWindow.didChangeScreenNotification, NSWindow.didDeminiaturizeNotification,
          NSWindow.didChangeOcclusionStateNotification, NSWindow.didChangeBackingPropertiesNotification,
          NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification,
        ] {
          NotificationCenter.default.addObserver(
            self, selector: #selector(scheduleTitlebarReconcile(_:)), name: name, object: window
          )
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
          workspaceNotifications.addObserver(
            self, selector: #selector(scheduleTitlebarReconcile(_:)), name: name, object: nil
          )
        }
        NotificationCenter.default.addObserver(
          self,
          selector: #selector(handleLiveResize(_:)),
          name: NSWindow.didEndLiveResizeNotification,
          object: window
        )
        NotificationCenter.default.addObserver(
          self,
          selector: #selector(handleScreenChange(_:)),
          name: NSWindow.didChangeScreenNotification,
          object: window
        )
        visibilityObservation = window.observe(\.isVisible) { [weak self] window, _ in
          MainActor.assumeIsolated {
            guard let self, self.appliedState == .complete, window.isVisible else { return }
            self.onCompletedWindow?(window)
          }
        }
      }

      @objc private func scheduleTitlebarReconcile(_: Notification) {
        guard !isTitlebarReconcileScheduled else { return }
        isTitlebarReconcileScheduled = true
        DispatchQueue.main.async { [weak self] in
          guard let self else { return }
          isTitlebarReconcileScheduled = false
          reconcileTitlebar()
        }
      }

      @objc private func handleLiveResize(_ notification: Notification) {
        guard appliedState == .complete,
          let resizedWindow = notification.object as? NSWindow,
          let contentSize = resizedWindow.contentView?.bounds.size
        else { return }
        let clampedSize = applyCompletedBounds(to: resizedWindow, requestedSize: contentSize)
        onCompletedResize?(clampedSize)
      }

      @objc private func handleScreenChange(_ notification: Notification) {
        guard appliedState == .complete,
          let window = notification.object as? NSWindow,
          let contentSize = window.contentView?.bounds.size
        else { return }
        let clampedSize = applyCompletedBounds(to: window, requestedSize: contentSize)
        guard contentSize != clampedSize else { return }
        onCompletedResize?(clampedSize)
      }

      @discardableResult
      private func applyCompletedBounds(
        to window: NSWindow,
        requestedSize: NSSize
      ) -> NSSize {
        let maximumContentSize = OnboardingWindowPresenter.maximumCompletedContentSize(
          for: window,
          visibleFrame: visibleFrameProvider(window)
        )
        let clampedSize = OnboardingWindowPresenter.clampedCompletedSize(
          requestedSize,
          maximumContentSize: maximumContentSize
        )
        window.contentMaxSize = maximumContentSize
        if window.contentView?.bounds.size != clampedSize {
          window.setContentSize(clampedSize)
        }
        fit(window: window, inside: visibleFrameProvider(window))
        return clampedSize
      }

      private func fit(window: NSWindow, inside visibleFrame: NSRect) {
        var frame = window.frame
        frame.origin.x = min(max(frame.origin.x, visibleFrame.minX), visibleFrame.maxX - frame.width)
        frame.origin.y = min(max(frame.origin.y, visibleFrame.minY), visibleFrame.maxY - frame.height)
        window.setFrame(frame, display: true)
      }
    }
  }
#endif
