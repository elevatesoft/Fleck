#if os(macOS) && !FLECK_APPLE_DICTATION_ONLY
  import AppKit
  import FleckCore
  import SwiftUI

  struct OnboardingLayout: Equatable {
    static let contentWidth: CGFloat = 436
    static let stageInset: CGFloat = 12
    static let designHeight: CGFloat = 800
    static let designContentTop: CGFloat = 190

    let contentTop: CGFloat
    let stageSize: CGSize
    let clockWidth: CGFloat

    init(size: CGSize, clockWidth: CGFloat? = nil) {
      contentTop = max(72, Self.designContentTop - max(0, Self.designHeight - size.height))
      stageSize = CGSize(
        width: max(0, size.width - Self.contentWidth - Self.stageInset),
        height: max(0, size.height - 2 * Self.stageInset)
      )
      self.clockWidth = clockWidth
        ?? OnboardingMenuBar.clockWidth(showsDate: !OnboardingMenuBar.isCompact(width: stageSize.width))
    }

    var fleckItemMaxX: CGFloat {
      stageSize.width - OnboardingMenuBar.widthAfterFleck(clockWidth: clockWidth)
    }

    func notesSize(for step: OnboardingStep) -> CGSize {
      var size = fitted(CGSize(width: 638, height: 461))
      if step == .finish {
        size.width = min(size.width, max(0, fleckItemMaxX - OnboardingMenuBar.panelInset - 8))
      }
      return size
    }

    func fitted(_ size: CGSize) -> CGSize {
      CGSize(
        width: min(size.width, max(0, stageSize.width - 32)),
        height: min(size.height, max(0, stageSize.height - 48))
      )
    }

    func notesOrigin(for step: OnboardingStep) -> CGPoint {
      let size = notesSize(for: step)
      let centered = CGPoint(
        x: (stageSize.width - size.width) / 2,
        y: (stageSize.height - size.height) / 2
      )
      switch step {
      case .dictationTry:
        return CGPoint(x: centered.x, y: max(16, centered.y - 27))
      case .finish:
        return CGPoint(
          x: fleckItemMaxX - OnboardingMenuBar.panelInset - size.width,
          y: OnboardingMenuBar.height + 2
        )
      default:
        return centered
      }
    }

    static func showsNotes(for step: OnboardingStep) -> Bool {
      switch step {
      case .welcome, .firstNote, .dictationAccess, .dictationTry, .finish: true
      case .models, .dictationKey, .agents: false
      }
    }
  }

  struct OnboardingPalette {
    let window: Color
    let stage: Color
    let ink: Color
    let subtitle: Color
    let body: Color
    let detail: Color
    let skip: Color
    let icon: Color
    let separator: Color
    let primary: Color
    let primaryInk: Color
    let secondary: Color
    let secondaryEdge: Color
    let panel: Color
    let panelEdge: Color
    let key: Color
    let keyPressed: Color
    let keyEdge: Color
    let keyPressedEdge: Color
    let deckTop: Color
    let deckBottom: Color
    let deckEdge: Color
    let capTop: Color
    let capBottom: Color
    let capEdge: Color
    let capHighlight: Color
    let legend: Color
    let menuBarInk: Color
    let menuBarSelection: Color
    let shadow: Color
    let contactShadow: Color

    init(theme: FleckThemeSnapshot) {
      func hex(_ value: String) -> Color { Color(nsColor: NSColor(hex: value)!) }
      let strong = theme.increasedContrast
      if !SettingsPaperStyle.isMonochrome(theme) {
        let button = SettingsPaperStyle.primaryButtonColors(theme, highlighted: false, pressed: false)
        window = theme.color(.window)
        stage = theme.color(.sidebar)
        ink = theme.color(.textPrimary)
        subtitle = theme.color(.textSecondary)
        body = theme.color(.textSecondary)
        detail = theme.color(.textSecondary)
        skip = theme.color(.textSecondary)
        icon = theme.color(.textPrimary)
        separator = theme.color(.border)
        primary = Color(nsColor: button.fill)
        primaryInk = Color(nsColor: button.ink)
        secondary = theme.color(.raised)
        secondaryEdge = theme.color(.border)
        panel = theme.color(.card)
        panelEdge = theme.color(.border)
        key = theme.color(.raised)
        keyPressed = theme.color(.selectionFill)
        keyEdge = theme.color(.border)
        keyPressedEdge = theme.color(.focusRing)
        deckTop = theme.color(.raised)
        deckBottom = theme.color(.sidebar)
        deckEdge = theme.color(.border)
        capTop = theme.color(.card)
        capBottom = theme.color(.raised)
        capEdge = theme.color(.border)
        capHighlight = .white.opacity(theme.appearance == .dark ? 0.07 : 0.3)
        legend = theme.color(.textPrimary)
        menuBarInk = theme.color(.textPrimary).opacity(0.93)
        menuBarSelection = theme.color(.selectionFill)
        shadow = .black.opacity(theme.appearance == .dark ? 0.45 : 0.10)
        contactShadow = .black.opacity(theme.appearance == .dark ? 0.35 : 0.08)
      } else if theme.appearance == .dark {
        window = hex("#18191A")
        stage = hex("#222426")
        ink = hex("#F2F2F0")
        subtitle = hex(strong ? "#BCC0C3" : "#9BA0A5")
        body = hex("#BCC0C3")
        detail = hex("#AEB3B7")
        skip = hex(strong ? "#BCC0C3" : "#A4A9AD")
        icon = hex("#BCC0C3")
        separator = hex("#3A3D40")
        primary = hex("#E8E9EA")
        primaryInk = hex("#18191A")
        secondary = hex("#2B2D30")
        secondaryEdge = hex("#45484C")
        panel = hex("#222426")
        panelEdge = hex("#3A3D40")
        key = hex("#2B2D30")
        keyPressed = hex("#3B3E42")
        keyEdge = hex("#45484C")
        keyPressedEdge = hex("#5A5E63")
        deckTop = hex("#303336")
        deckBottom = hex("#282A2D")
        deckEdge = hex("#45484C")
        capTop = hex("#1D1E20")
        capBottom = hex("#17181A")
        capEdge = hex("#0B0C0D")
        capHighlight = .white.opacity(0.07)
        legend = hex(strong ? "#BCC0C3" : "#8D9297")
        menuBarInk = .white.opacity(0.93)
        menuBarSelection = .white.opacity(0.09)
        shadow = .black.opacity(0.45)
        contactShadow = .black.opacity(0.35)
      } else {
        window = hex("#FFFFFF")
        stage = hex("#F2F4F6")
        ink = hex("#17191C")
        subtitle = hex(strong ? "#515960" : "#6B737B")
        body = hex("#515960")
        detail = hex("#616971")
        skip = hex(strong ? "#515960" : "#616971")
        icon = hex("#424A50")
        separator = hex("#E0E3E6")
        primary = hex("#17191C")
        primaryInk = hex("#FFFFFF")
        secondary = hex("#FFFFFF")
        secondaryEdge = hex("#D3D5D7")
        panel = hex("#FFFFFF")
        panelEdge = hex("#D1D5DA")
        key = hex("#FFFFFF")
        keyPressed = hex("#E4E6E9")
        keyEdge = hex("#D3D5D7")
        keyPressedEdge = hex("#B9BDC2")
        deckTop = hex("#E4E6E9")
        deckBottom = hex("#D9DCE0")
        deckEdge = hex("#C6CACF")
        capTop = hex("#FFFFFF")
        capBottom = hex("#FAFBFC")
        capEdge = hex("#B4B9BF")
        capHighlight = .white
        legend = hex(strong ? "#515960" : "#6B737B")
        menuBarInk = .black.opacity(0.88)
        menuBarSelection = .black.opacity(0.09)
        shadow = hex("#17191C").opacity(0.10)
        contactShadow = hex("#17191C").opacity(0.08)
      }
    }
  }

  struct OnboardingKeyPresentation: Equatable {
    let name: String
    let symbol: String
    let image: String
    let label: String
    let position: String
    let isTrailing: Bool

    init(_ modifier: DictationModifierKey) {
      name = modifier.displayName
      image = switch modifier {
      case .function: "globe"
      case .leftCommand, .rightCommand: "command"
      case .leftOption, .rightOption: "option"
      case .leftControl, .rightControl: "control"
      }
      isTrailing = switch modifier {
      case .rightCommand, .rightOption, .rightControl: true
      default: false
      }
      switch modifier {
      case .function:
        (symbol, label) = ("🌐\u{FE0E}", "fn")
      case .leftCommand, .rightCommand:
        (symbol, label) = ("⌘", "command")
      case .leftOption, .rightOption:
        (symbol, label) = ("⌥", "option")
      case .leftControl, .rightControl:
        (symbol, label) = ("⌃", "control")
      }
      position = switch modifier {
      case .function: "Bottom left of the keyboard"
      case .leftCommand, .leftOption, .leftControl: "Left of the space bar"
      case .rightCommand, .rightOption, .rightControl: "Right of the space bar"
      }
    }
  }

  struct OnboardingScreenPresentation: Equatable {
    let title: String
    let subtitle: String?
    let body: String
    var primaryTitle = "Continue"
    var showsBack = true
    var skipTitle: String?

    init(
      step: OnboardingStep,
      modifier: DictationModifierKey = .rightOption,
      savedNoteTitle: String? = nil,
      isDictationReady: Bool = true,
      modelCount: Int = 2,
      isVoiceModelInstalled: Bool = false
    ) {
      switch step {
      case .welcome:
        title = "Welcome to Fleck"
        subtitle = "Notes in your menu bar"
        body = "Jot something down the moment you think of it, then get back to what you were doing. "
          + "Your notes stay on this Mac. No account needed."
        primaryTitle = "Get started"
        showsBack = false
      case .firstNote:
        title = "Write your first note"
        subtitle = "Just start typing"
        body = "Type a few words to continue. Each note opens in its own tab, "
          + "so you can keep a few going."
      case .models:
        title = "Talk instead of type"
        subtitle = "Dictation is optional"
        body = "Hold a key in any app, say something, and Fleck adds it to your notes. "
          + "The voice model runs on this Mac, so your voice never leaves it."
          + (isVoiceModelInstalled
            ? "" : "\nYou can keep going while \(modelCount > 1 ? "models download" : "it downloads").")
        skipTitle = "Skip dictation"
      case .dictationAccess:
        title = modelCount > 0 ? "Let Fleck hear you" : "Talk instead of type"
        subtitle = modelCount > 0 ? "Allow three things, once" : "Dictation is optional"
        body = "macOS asks before Fleck can listen or notice the key you hold. "
          + "Speech turns into text on this Mac, and your voice never leaves it."
        skipTitle = "Skip dictation"
      case .dictationKey:
        title = "Pick your talk key"
        subtitle = "Hold it to talk, in any app"
        body = "The highlighted key starts dictation. Click another key in the bottom row to change it."
        skipTitle = "Skip dictation"
      case .dictationTry:
        title = savedNoteTitle == nil ? "Try it" : "That's it"
        if let savedNoteTitle {
          subtitle = "Saved to \(savedNoteTitle)"
          body = "Fleck wrote down what you said and put it in your notes. "
            + "Hold the key to add more."
        } else {
          subtitle = "Hold \(modifier.displayName) to talk"
          body = "Say anything, like what you need from the store. "
            + "The pill at the bottom opens while Fleck listens. Let go, and it's in your notes."
          skipTitle = "Skip"
        }
      case .agents:
        title = "Connect an AI app"
        subtitle = "Optional, for coding tools"
        body = "Let Claude Code, Cursor or Codex read and write your notes. "
          + "A new connection can't see any notes until you choose them."
      case .finish:
        title = "You're all set"
        subtitle = "Fleck lives in your menu bar"
        body = "Click the Fleck icon at the top of your screen to open your notes."
          + (isDictationReady ? " To talk, hold your key." : "")
        primaryTitle = "Open Fleck"
        showsBack = false
      }
    }
  }

  struct OnboardingFlowView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.fleckThemeSnapshot) private var theme
    @FleckReduceMotion private var reduceMotion
    @ObservedObject var coordinator: OnboardingCoordinator
    @ObservedObject var dictationRuntime: DictationRuntime
    @StateObject private var themeSwitch = OnboardingThemeSwitch()

    static let stepDuration = 0.28

    var body: some View {
      let theme = SettingsPaperStyle.snapshot(self.theme, preferences: appState.preferences)
      let palette = OnboardingPalette(theme: theme)
      GeometryReader { geometry in
        let layout = OnboardingLayout(size: geometry.size)
        HStack(spacing: 0) {
          ZStack {
            content(layout: layout, palette: palette)
              .id(coordinator.visibleStep)
              .transition(contentTransition)
          }
          .frame(width: OnboardingLayout.contentWidth)
          OnboardingStage(
            coordinator: coordinator,
            dictationRuntime: dictationRuntime,
            layout: layout,
            palette: palette
          )
          .frame(width: layout.stageSize.width, height: layout.stageSize.height)
          .background(palette.stage)
          .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
          .padding(.vertical, OnboardingLayout.stageInset)
          .padding(.trailing, OnboardingLayout.stageInset)
        }
        .animation(.easeOut(duration: Self.stepDuration), value: coordinator.visibleStep)
        .overlay(alignment: .topLeading) {
          OnboardingThemeButton(isDark: theme.appearance == .dark, ink: palette.icon) {
            themeSwitch.toggle(appState: appState, reduceMotion: reduceMotion)
          }
          .padding(.leading, OnboardingThemeButton.origin.x)
          .padding(.top, OnboardingThemeButton.origin.y)
        }
        .overlay(alignment: .topLeading) {
          PinnedNotesNativeControls()
            .frame(width: 72, height: OnboardingThemeButton.size)
            .offset(x: 7.5, y: OnboardingThemeButton.origin.y)
            .accessibilityHidden(true)
        }
        .background(palette.window)
        .overlay { OnboardingThemeReveal(controller: themeSwitch) }
      }
      .frame(
        minWidth: OnboardingWindowPresenter.minimumSize.width,
        idealWidth: OnboardingWindowPresenter.defaultSize.width,
        maxWidth: .infinity,
        minHeight: OnboardingWindowPresenter.minimumSize.height,
        idealHeight: OnboardingWindowPresenter.defaultSize.height,
        maxHeight: .infinity
      )
      .environment(\.fleckThemeSnapshot, theme)
      .tint(theme.color(.accent))
      .ignoresSafeArea()
      .modifier(OnboardingTitlebar())
      .background(FleckWindowTheme())
      .background(OnboardingWindowReader { window in
        themeSwitch.window = window
        focus(for: coordinator.visibleStep)
      })
      .onChange(of: coordinator.visibleStep, initial: true) { _, step in
        focus(for: step)
        dictationRuntime.setCapsulePresentedInline(step == .dictationTry)
        announce(step)
      }
      .onDisappear { dictationRuntime.setCapsulePresentedInline(false) }
    }

    private func announce(_ step: OnboardingStep) {
      let screen = presentation(of: step)
      let heading = [screen.title, screen.subtitle].compactMap { $0 }.joined(separator: ". ")
      AccessibilityNotification.ScreenChanged().post()
      AccessibilityNotification.Announcement(heading).post()
    }

    private func presentation(of step: OnboardingStep) -> OnboardingScreenPresentation {
      OnboardingScreenPresentation(
        step: step,
        modifier: appState.preferences.dictationModifierKey,
        savedNoteTitle: savedNoteTitle,
        isDictationReady: coordinator.dictationAccess.isReady,
        modelCount: coordinator.modelCount,
        isVoiceModelInstalled: coordinator.voiceModelPhase == .installed
      )
    }

    private func focus(for step: OnboardingStep) {
      Task { @MainActor in
        try? await Task.sleep(for: .seconds(Self.stepDuration))
        guard step == coordinator.visibleStep, let window = themeSwitch.window else { return }
        let editor = step == .firstNote ? window.contentView.flatMap(Self.noteEditor) : nil
        window.makeFirstResponder(editor)
      }
    }

    private static func noteEditor(in view: NSView) -> NSTextView? {
      if let editor = view as? ListAwareTextView { return editor }
      return view.subviews.lazy.compactMap(noteEditor).first
    }

    private var contentTransition: AnyTransition {
      guard !reduceMotion else { return .opacity }
      return .asymmetric(
        insertion: .offset(y: 6).combined(with: .opacity),
        removal: .offset(y: -6).combined(with: .opacity)
      )
    }

    private var savedNoteTitle: String? {
      coordinator.savedNoteID.flatMap { id in
        appState.workspace.notes.first { $0.id == id }?.title
      }
    }

    private func content(layout: OnboardingLayout, palette: OnboardingPalette) -> some View {
      let step = coordinator.visibleStep
      let modifier = appState.preferences.dictationModifierKey
      let screen = presentation(of: step)
      return VStack(alignment: .leading, spacing: 0) {
        VStack(alignment: .leading, spacing: 0) {
          Text(screen.title)
            .frame(minHeight: 32)
            .foregroundStyle(palette.ink)
            .accessibilityHeading(.h1)
          if let subtitle = screen.subtitle {
            Text(subtitle).frame(minHeight: 32).foregroundStyle(palette.subtitle)
          }
        }
        .font(.system(size: 26, weight: .semibold))
        .tracking(-0.26)
        .fixedSize(horizontal: false, vertical: true)
        ScrollView(.vertical) {
          VStack(alignment: .leading, spacing: 16) {
            Text(screen.body)
              .font(.system(size: 15))
              .lineSpacing(4)
              .foregroundStyle(palette.body)
              .fixedSize(horizontal: false, vertical: true)
              .padding(.vertical, 2)
            detail(for: step, modifier: modifier, palette: palette)
          }
          .padding(.top, 24)
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.automatic)
        if let message = coordinator.message {
          Text(message)
            .font(.system(size: 12))
            .foregroundStyle(theme.color(.error))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, 12)
        }
        actions(for: screen, palette: palette)
      }
      .padding(.top, layout.contentTop)
      .padding(.leading, 64)
      .padding(.trailing, 40)
      .padding(.bottom, 48)
      .frame(maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private func detail(
      for step: OnboardingStep, modifier: DictationModifierKey, palette: OnboardingPalette
    ) -> some View {
      switch step {
      case .dictationAccess:
        OnboardingPermissionList(
          access: coordinator.dictationAccess, palette: palette
        ) { permission in
          Task { await coordinator.allow(permission) }
        }
        .padding(.top, 8)
      case .dictationKey:
        OnboardingGestureList(palette: palette)
          .padding(.top, 8)
      case .dictationTry:
        VStack(alignment: .leading, spacing: 20) {
          OnboardingKeyRow(
            key: .init(modifier),
            status: dictationRuntime.phase == .idle && dictationRuntime.parkedPillHeld
              ? Self.tryStatus(for: .finalizing, key: .init(modifier))
              : Self.tryStatus(for: dictationRuntime.phase, key: .init(modifier)),
            isPressed: dictationRuntime.isListening,
            palette: palette
          )
          if coordinator.modelCount > 0, coordinator.voiceModelPhase != .installed {
            OnboardingVoiceModelStatus(
              presentation: dictationRuntime.admittedModelSettingsViewModel.presentation,
              palette: palette
            ) { action in
              dictationRuntime.admittedModelSettingsViewModel.perform(action)
            }
          }
        }
        .padding(.top, 8)
      case .finish where coordinator.dictationAccess.isReady:
        OnboardingKeyRow(
          key: .init(modifier), status: "Hold to talk, in any app", isPressed: false, palette: palette
        )
        .padding(.top, 8)
      default:
        EmptyView()
      }
    }

    static func tryStatus(for phase: DictationPhase, key: OnboardingKeyPresentation) -> String {
      switch phase {
      case .idle, .saved: key.position
      case .arming, .listening: "Listening"
      case .finalizing, .cleaning, .routing: "Turning speech into text"
      case .failed(let message): message
      }
    }

    private static func continuesOnReturn(_ step: OnboardingStep) -> Bool {
      switch step {
      case .welcome, .models, .dictationKey: true
      case .firstNote, .dictationAccess, .dictationTry, .agents, .finish: false
      }
    }

    private func actions(
      for screen: OnboardingScreenPresentation, palette: OnboardingPalette
    ) -> some View {
      HStack(spacing: 8) {
        OnboardingButton(title: screen.primaryTitle, kind: .primary, palette: palette) {
          Task { await coordinator.continueFromCurrentStep() }
        }
        .disabled(!coordinator.canContinue)
        .keyboardShortcut(Self.continuesOnReturn(coordinator.visibleStep) ? .defaultAction : nil)
        .accessibilityIdentifier("onboarding-continue")
        if screen.showsBack {
          OnboardingButton(title: "Back", kind: .plain, palette: palette) { coordinator.goBack() }
            .accessibilityIdentifier("onboarding-back")
        }
        if let skipTitle = screen.skipTitle {
          Spacer(minLength: 0)
          OnboardingButton(title: skipTitle, kind: .skip, palette: palette) {
            Task { await coordinator.skipCurrentStep() }
          }
          .accessibilityIdentifier("onboarding-skip")
        }
      }
    }
  }

  private struct OnboardingTitlebar: ViewModifier {
    func body(content: Content) -> some View {
      let content = content.toolbarBackground(.hidden, for: .windowToolbar)
      if #available(macOS 15, *) {
        content.toolbar(removing: .title)
      } else {
        content
      }
    }
  }

  struct OnboardingButton: View {
    enum Kind {
      case primary, secondary, plain, skip
    }

    @Environment(\.isEnabled) private var isEnabled
    @FocusState private var isFocused: Bool
    let title: String
    let kind: Kind
    var isSmall = false
    let palette: OnboardingPalette
    let action: () -> Void

    var body: some View {
      Button(action: action) {
        Text(title)
          .font(.system(size: isSmall ? 12 : 13, weight: .medium))
          .foregroundStyle(ink)
          .lineLimit(1)
          .fixedSize()
          .padding(.horizontal, kind == .skip ? 0 : isSmall ? 11 : 17)
          .frame(height: isSmall ? 26 : 32)
          .background(fill, in: shape)
          .overlay {
            if kind == .secondary || !isEnabled { shape.strokeBorder(palette.secondaryEdge, lineWidth: 1) }
          }
          .contentShape(shape)
      }
      .buttonStyle(OnboardingPressStyle())
      .focused($isFocused)
      .fleckNeutralControlOutline(isFocused: isFocused, cornerRadius: isSmall ? 7 : 8)
          }

    private var shape: RoundedRectangle {
      RoundedRectangle(cornerRadius: isSmall ? 7 : 8, style: .continuous)
    }

    private var fill: Color {
      switch kind {
      case .primary: isEnabled ? palette.primary : palette.key
      case .secondary: palette.secondary
      case .plain, .skip: .clear
      }
    }

    private var ink: Color {
      switch kind {
      case .primary: isEnabled ? palette.primaryInk : palette.subtitle
      case .secondary: palette.ink
      case .plain: palette.body
      case .skip: palette.skip
      }
    }
  }

  private struct OnboardingPressStyle: ButtonStyle {
    @FleckReduceMotion private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
      configuration.label
        .opacity(configuration.isPressed ? 0.75 : 1)
        .animation(AppMotion(reduceMotion: reduceMotion).press, value: configuration.isPressed)
    }
  }

  private struct OnboardingPermissionList: View {
    let access: OnboardingDictationAccess
    let palette: OnboardingPalette
    let allow: (OnboardingDictationAccess.Permission) -> Void

    var body: some View {
      VStack(spacing: 0) {
        ForEach(OnboardingDictationAccess.Permission.allCases, id: \.self) { permission in
          row(permission)
          if permission != OnboardingDictationAccess.Permission.allCases.last {
            Rectangle().fill(palette.separator).frame(height: 1).accessibilityHidden(true)
          }
        }
      }
    }

    private func row(_ permission: OnboardingDictationAccess.Permission) -> some View {
      HStack(spacing: 12) {
        VStack(alignment: .leading, spacing: 3) {
          Text(permission.title)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(palette.ink)
          Text(permission.detail)
            .font(.system(size: 13))
            .foregroundStyle(palette.detail)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if access.isAllowed(permission) {
          HStack(spacing: 5) {
            OnboardingCheck()
              .stroke(palette.body, style: .init(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
              .frame(width: 14, height: 14)
              .accessibilityHidden(true)
            Text("Allowed")
              .font(.system(size: 12))
              .foregroundStyle(palette.body)
          }
        } else {
          OnboardingButton(
            title: access.needsSystemSettings(permission) ? "Open Settings" : "Allow", kind: permission == access.nextPermission ? .primary : .secondary,
            isSmall: true, palette: palette
          ) { allow(permission) }
          .accessibilityLabel(
            access.needsSystemSettings(permission)
              ? "Open Settings for \(permission.title)" : "Allow \(permission.title)"
          )
        }
      }
      .frame(minHeight: 36)
      .padding(.vertical, 12)
    }
  }

  extension OnboardingDictationAccess.Permission {
    var title: String {
      switch self {
      case .microphone: "Microphone"
      case .speechRecognition: "Speech Recognition"
      case .inputMonitoring: "Input Monitoring"
      }
    }

    var detail: String {
      switch self {
      case .microphone: "Only while you dictate"
      case .speechRecognition: "Turns speech into text on this Mac"
      case .inputMonitoring: "Sees only the key you hold"
      }
    }
  }

  struct OnboardingCheck: Shape {
    func path(in rect: CGRect) -> Path {
      let unit = rect.width / 24
      var path = Path()
      path.move(to: CGPoint(x: 20 * unit, y: 6 * unit))
      path.addLine(to: CGPoint(x: 9 * unit, y: 17 * unit))
      path.addLine(to: CGPoint(x: 4 * unit, y: 12 * unit))
      return path
    }
  }

  private struct OnboardingGestureList: View {
    let palette: OnboardingPalette

    var body: some View {
      VStack(spacing: 0) {
        row("Hold", "Talk while it's down. Let go to save.")
        Rectangle().fill(palette.separator).frame(height: 1).accessibilityHidden(true)
        row("Double-tap", "Talk hands-free. Press again to save.")
      }
    }

    private func row(_ gesture: String, _ result: String) -> some View {
      VStack(alignment: .leading, spacing: 3) {
        Text(gesture)
          .font(.system(size: 14, weight: .medium))
          .foregroundStyle(palette.ink)
        Text(result)
          .font(.system(size: 13))
          .foregroundStyle(palette.detail)
          .fixedSize(horizontal: false, vertical: true)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.vertical, 12)
      .accessibilityElement(children: .combine)
    }
  }

  private struct OnboardingVoiceModelStatus: View {
    let presentation: AdmittedModelSettingsPresentation
    let palette: OnboardingPalette
    let perform: (AdmittedModelSettingsAction) -> Void

    var body: some View {
      VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 12) {
          Text(Self.message(for: presentation))
            .font(.system(size: 13))
            .foregroundStyle(palette.body)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
          if let action = Self.recovery(for: presentation.phase) {
            OnboardingButton(
              title: action == .repair ? "Try again" : "Download", kind: .secondary, isSmall: true, palette: palette) {
              perform(action)
            }
          }
        }
        if let progress = presentation.progress {
          OnboardingProgressBar(progress: progress, palette: palette)
        }
      }
    }

    static func message(for presentation: AdmittedModelSettingsPresentation) -> String {
      switch presentation.phase {
      case .downloading: "Voice model still downloading. Until it's done, Fleck uses Apple Speech."
      case .verifying, .installing, .ready, .starting, .calibrating:
        "Voice model almost ready. Until then, Fleck uses Apple Speech."
      case .failed, .repairRequired: "The voice model didn't install, so Fleck uses Apple Speech."
      default: "Without the voice model, Fleck uses Apple Speech."
      }
    }

    static func recovery(
      for phase: AdmittedModelInstallPhase
    ) -> AdmittedModelSettingsAction? {
      switch phase {
      case .failed, .repairRequired: .repair
      case .notInstalled, .cancelled: .install
      default: nil
      }
    }
  }

  struct OnboardingProgressBar: View {
    let progress: Double
    let palette: OnboardingPalette

    var body: some View {
      GeometryReader { geometry in
        Capsule().fill(palette.separator)
        Capsule().fill(palette.ink)
          .frame(width: geometry.size.width * min(max(progress, 0), 1))
      }
      .frame(height: 4)
      .accessibilityElement()
      .accessibilityLabel("Download progress")
      .accessibilityValue(progress.formatted(.percent.precision(.fractionLength(0))))
    }
  }

  private struct OnboardingKeyRow: View {
    let key: OnboardingKeyPresentation
    let status: String
    let isPressed: Bool
    let palette: OnboardingPalette

    var body: some View {
      HStack(spacing: 12) {
        OnboardingKeyLegend(key: key, symbolSize: 15, labelSize: 11)
          .foregroundStyle(palette.ink)
          .padding(.horizontal, 11)
          .padding(.vertical, 10)
          .frame(width: 92, height: 64)
          .background {
            OnboardingKeyCap(style: isPressed ? .pressed : .raised, radius: 10, palette: palette)
          }
        .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 3) {
          Text(key.name)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(palette.ink)
          Text(status)
            .font(.system(size: 13))
            .foregroundStyle(palette.body)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      .accessibilityElement(children: .combine)
    }
  }
#endif
