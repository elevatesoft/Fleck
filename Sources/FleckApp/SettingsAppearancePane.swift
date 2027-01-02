#if os(macOS)
  import AppKit
  import Combine
  import FleckCore
  import SwiftUI

  struct SettingsGlassOpacitySliderMetrics: Equatable {
    let thumbX: CGFloat
    let filledTrackMinX: CGFloat
    let filledTrackWidth: CGFloat

    var filledTrackMidX: CGFloat {
      filledTrackMinX + filledTrackWidth / 2
    }

    static func resolve(
      value: Double,
      width: CGFloat,
      trackInset: CGFloat,
      layoutDirection: LayoutDirection,
      range: ClosedRange<Double> = 0.55...1
    ) -> Self {
      let progress = (value - range.lowerBound) / (range.upperBound - range.lowerBound)
      let fraction = CGFloat(min(max(progress, 0), 1))
      let trackWidth = max(width - trackInset * 2, 0)
      let filledTrackWidth = trackWidth * fraction
      let trackEndX = trackInset + trackWidth
      let isRightToLeft = layoutDirection == .rightToLeft

      return Self(
        thumbX: isRightToLeft ? trackEndX - filledTrackWidth : trackInset + filledTrackWidth,
        filledTrackMinX: isRightToLeft ? trackEndX - filledTrackWidth : trackInset,
        filledTrackWidth: filledTrackWidth
      )
    }
  }

  struct SettingsGlassOpacitySlider: View {
    @Binding var value: Double
    var usesPaperTrack = false

    static func steppedBinding(_ value: Binding<Double>) -> Binding<Double> {
      Binding(
        get: { value.wrappedValue },
        set: { proposed, transaction in
          let snapped = (proposed * 100).rounded() / 100
          guard snapped != value.wrappedValue else { return }
          value.transaction(transaction).wrappedValue = snapped
        }
      )
    }

    var body: some View {
      let stepped = Self.steppedBinding($value)
      SettingsPercentSlider(
        "Glass opacity", value: stepped, range: 0.55...1, usesPaperStyle: usesPaperTrack
      )
    }
  }

  private struct NotesBackgroundSliderControl: View {
    let appState: AppState
    let title: String
    let keyPath: WritableKeyPath<NotesBackgroundStyle, Double>
    let committed: NotesBackgroundStyle
    @ObservedObject var preview: NotesBackgroundPreview

    var body: some View {
      let value = Binding<Double>(
        get: { (preview.style ?? committed)[keyPath: keyPath] },
        set: { proposed in
          let snapped = (proposed * 100).rounded() / 100
          var style = preview.style ?? committed
          guard style[keyPath: keyPath] != snapped else { return }
          style[keyPath: keyPath] = snapped
          preview.propose(style) { [weak appState] pending in
            appState?.updatePreferences { pending.apply(to: &$0) }
          }
        }
      )
      HStack(spacing: 5) {
        SettingsPercentSlider(title, value: value, range: 0...1, usesPaperStyle: true)
        SettingsNumericValue(label: title, value: value, range: 0...1, percent: true, wholePercent: true)
      }
    }
  }

  struct SettingsPercentSlider: View {
    @Binding private var value: Double
    @State private var isFocused = false
    let title: String
    let range: ClosedRange<Double>
    let usesPaperStyle: Bool

    init(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, usesPaperStyle: Bool) {
      self.title = title
      self._value = value
      self.range = range
      self.usesPaperStyle = usesPaperStyle
    }

    static func adjustedValue(_ value: Double, direction: Int, in range: ClosedRange<Double>) -> Double {
      let next = ((value * 100).rounded() + Double(direction)) / 100
      return min(max(next, range.lowerBound), range.upperBound)
    }

    var body: some View {
      SettingsNativePercentSlider(title: title, value: $value, isFocused: $isFocused, range: range)
        .frame(minHeight: 18)
        .modifier(SettingsAppearanceSliderTrack(value: $value, range: range,
          usesPaperStyle: usesPaperStyle, nativeFocus: isFocused))
    }
  }

  private struct SettingsNativePercentSlider: NSViewRepresentable {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.layoutDirection) private var layoutDirection
    let title: String
    @Binding var value: Double
    @Binding var isFocused: Bool
    let range: ClosedRange<Double>

    func makeNSView(context: Context) -> Control {
      let control = Control()
      control.cell = AccessibilityCell()
      control.sliderType = .linear
      control.controlSize = .small
      control.numberOfTickMarks = 0
      control.isContinuous = true
      control.focusRingType = .none
      control.target = control
      control.action = #selector(Control.changeValue)
      return control
    }

    func updateNSView(_ control: Control, context: Context) {
      control.minValue = range.lowerBound
      control.maxValue = range.upperBound
      if control.doubleValue != value { control.doubleValue = value }
      control.isEnabled = isEnabled
      control.isRightToLeft = layoutDirection == .rightToLeft
      control.setAccessibilityLabel(title)
      let binding = $value
      let focus = $isFocused
      control.onChange = { binding.wrappedValue = $0 }
      control.onFocus = { focused in
        Task { @MainActor in focus.wrappedValue = focused }
      }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Control, context: Context) -> CGSize? {
      let width = proposal.width.flatMap { $0.isFinite ? $0 : nil }
      return CGSize(width: width ?? nsView.intrinsicContentSize.width, height: 18)
    }

    private final class AccessibilityCell: NSSliderCell {
      override func accessibilityPerformIncrement() -> Bool {
        (controlView as? Control)?.accessibilityPerformIncrement() ?? false
      }

      override func accessibilityPerformDecrement() -> Bool {
        (controlView as? Control)?.accessibilityPerformDecrement() ?? false
      }

      override func accessibilityValueDescription() -> String? {
        (controlView as? Control)?.accessibilityValueDescription()
      }
    }

    final class Control: NSSlider {
      var onChange: ((Double) -> Void)?
      var onFocus: ((Bool) -> Void)?
      var isRightToLeft = false

      @objc func changeValue() { onChange?(doubleValue) }

      override func accessibilityPerformIncrement() -> Bool { adjust(1) }
      override func accessibilityPerformDecrement() -> Bool { adjust(-1) }

      override func accessibilityValueDescription() -> String? {
        doubleValue.formatted(.percent.precision(.fractionLength(0)))
      }

      override func becomeFirstResponder() -> Bool {
        let focused = super.becomeFirstResponder()
        if focused { onFocus?(true) }
        return focused
      }

      override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { onFocus?(false) }
        return resigned
      }

      override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]) else {
          super.keyDown(with: event)
          return
        }
        switch event.keyCode {
        case 123: _ = adjust(isRightToLeft ? 1 : -1)
        case 124: _ = adjust(isRightToLeft ? -1 : 1)
        case 125: _ = adjust(-1)
        case 126: _ = adjust(1)
        default: super.keyDown(with: event)
        }
      }

      private func adjust(_ direction: Int) -> Bool {
        guard isEnabled else { return false }
        doubleValue = SettingsPercentSlider.adjustedValue(doubleValue, direction: direction, in: minValue...maxValue)
        changeValue()
        return true
      }
    }
  }

  private struct SettingsAppearanceSliderTrack: ViewModifier {
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.layoutDirection) private var layoutDirection
    @FocusState private var isFocused: Bool
    @Binding var value: Double
    let range: ClosedRange<Double>
    let usesPaperStyle: Bool
    var nativeFocus = false

    private static let paperTrack = Color(nsColor: NSColor(hex: "#656561")!)
    private static let paperFill = Color(nsColor: NSColor(hex: "#D8D8D2")!)
    private static let paperThumb = Color(nsColor: NSColor(hex: "#F0F0EB")!)

    func body(content: Content) -> some View {
      content
      .labelsHidden()
      .tint(.clear)
      .focused($isFocused)
      .focusEffectDisabled()
      .opacity(0.001)
      .overlay {
        GeometryReader { geometry in
          let isHighContrast = theme.increasedContrast
          let enabledOpacity = isEnabled ? 1.0 : 0.45
          let trackInset: CGFloat = usesPaperStyle ? 7 : 8
          let trackWidth = max(geometry.size.width - trackInset * 2, 0)
          let trackHeight: CGFloat = isHighContrast ? 4 : 3
          let thumbSize: CGFloat = usesPaperStyle ? 13 : 16
          let usesPaperInk = usesPaperStyle && theme.appearance == .dark && !isHighContrast
          let track = usesPaperInk ? Self.paperTrack
            : Color.primary.opacity(isHighContrast ? 0.5 : 0.32)
          let fill = usesPaperInk ? Self.paperFill
            : Color.primary.opacity(isHighContrast ? 1 : 0.76)
          let thumb = usesPaperInk ? Self.paperThumb : theme.color(.raised)
          let sliderMetrics = SettingsGlassOpacitySliderMetrics.resolve(
            value: value,
            width: geometry.size.width,
            trackInset: trackInset,
            layoutDirection: layoutDirection,
            range: range
          )

          ZStack {
            Capsule()
              .fill(track.opacity(enabledOpacity))
              .frame(width: trackWidth, height: trackHeight)
              .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
            Capsule()
              .fill(fill.opacity(enabledOpacity))
              .frame(width: sliderMetrics.filledTrackWidth, height: trackHeight)
              .position(
                x: sliderMetrics.filledTrackMidX,
                y: geometry.size.height / 2
              )
            Circle()
              .fill(thumb.opacity(enabledOpacity))
              .overlay {
                if isFocused || nativeFocus || isHighContrast {
                  Circle()
                    .strokeBorder(
                      (usesPaperInk ? Color.black : Color.primary)
                        .opacity(enabledOpacity),
                      lineWidth: 2
                    )
                } else if !usesPaperInk {
                  Circle().strokeBorder(Color.primary.opacity(0.55 * enabledOpacity))
                }
              }
              .frame(width: thumbSize, height: thumbSize)
              .position(x: sliderMetrics.thumbX, y: geometry.size.height / 2)
          }
          .frame(width: geometry.size.width, height: geometry.size.height)
          .contentShape(Rectangle())
          .gesture(
            DragGesture(minimumDistance: 0)
              .onChanged { gesture in
                guard isEnabled, trackWidth > 0 else { return }
                let trackProgress = min(max((gesture.location.x - trackInset) / trackWidth, 0), 1)
                let valueProgress = layoutDirection == .rightToLeft
                  ? 1 - trackProgress
                  : trackProgress
                value = range.lowerBound
                  + Double(valueProgress) * (range.upperBound - range.lowerBound)
              }
          )
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
      }
      .frame(width: usesPaperStyle ? 114 : 150)
    }
  }

  struct SettingsAppearanceInputs: Equatable {
    let preferences: AppPreferences
    let hasImage: Bool
    let backgroundIsBusy: Bool
    var image: CGImage? = nil

    var backgroundStyle: NotesBackgroundStyle { .init(preferences: preferences) }

    static func == (lhs: Self, rhs: Self) -> Bool {
      let l = lhs.preferences
      let r = rhs.preferences
      return lhs.hasImage == rhs.hasImage && lhs.backgroundIsBusy == rhs.backgroundIsBusy
        && lhs.image === rhs.image
        && lhs.backgroundStyle == rhs.backgroundStyle
        && l.theme == r.theme && l.colorTheme == r.colorTheme && l.notesSolidTheme == r.notesSolidTheme
        && l.customColors == r.customColors
        && l.chromeAppearance == r.chromeAppearance && l.monochromeGlassStyle == r.monochromeGlassStyle
        && l.panelOpacity == r.panelOpacity && l.scrollEdgeBlurAmount == r.scrollEdgeBlurAmount
        && l.uiFontFamily == r.uiFontFamily && l.uiFontSize == r.uiFontSize
        && l.panelWidth == r.panelWidth && l.panelHeight == r.panelHeight
    }
  }

  private struct SettingsAppearanceToggleValue<Content: View>: View {
    let appState: AppState
    let keyPath: WritableKeyPath<AppPreferences, Bool>
    let content: (Binding<Bool>) -> Content
    @State private var isOn: Bool

    init(
      appState: AppState,
      keyPath: WritableKeyPath<AppPreferences, Bool>,
      @ViewBuilder content: @escaping (Binding<Bool>) -> Content
    ) {
      self.appState = appState
      self.keyPath = keyPath
      self.content = content
      _isOn = State(initialValue: appState.preferences[keyPath: keyPath])
    }

    var body: some View {
      content(Binding(
        get: { isOn },
        set: { proposed in appState.updatePreferences { $0[keyPath: keyPath] = proposed } }
      ))
      .onReceive(appState.$preferences.map { $0[keyPath: keyPath] }.removeDuplicates()) { isOn = $0 }
    }
  }

  struct SettingsAppearancePane: View, Equatable {
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @State private var isUIFontPickerPresented = false
    @State private var uiFontPickerIsSearching = false
    @State private var usableDisplayFrames = NSScreen.screens.map(\.visibleFrame)

    let appState: AppState
    let inputs: SettingsAppearanceInputs
    let glassSurface: FleckGlassSurface?
    let shellAppearance: FleckChromeAppearance
    let searchRequest: SettingsSearchRequest?
    let onChooseBackground: () -> Void
    let onCropBackground: () -> Void
    let onBackgroundRemovalError: () -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
      lhs.appState === rhs.appState && lhs.inputs == rhs.inputs
        && lhs.glassSurface == rhs.glassSurface && lhs.shellAppearance == rhs.shellAppearance
        && lhs.searchRequest == rhs.searchRequest
    }

    private func preferenceBinding<Value>(_ keyPath: WritableKeyPath<AppPreferences, Value>) -> Binding<Value> {
      Binding(
        get: { appState.preferences[keyPath: keyPath] },
        set: { value in appState.updatePreferences { $0[keyPath: keyPath] = value } }
      )
    }

    private var scrollEdgeBlurAmountLabel: String {
      appState.preferences.scrollEdgeBlurAmount.formatted(
        .percent.precision(.fractionLength(0))
      )
    }

    private var uiFontDisplayName: String {
      guard let family = appState.preferences.uiFontFamily else { return "System" }
      return uiFont.fontName == nil ? "\(family) (unavailable — using System)" : family
    }

    var body: some View {
      VStack(alignment: .leading, spacing: 18) {
        SettingsPaneRows(title: "Display", darkSolid: true) {
          appearanceMode
          SettingsPaperRowSeparator(preservesLayout: true)
          SettingsAppearanceToggleValue(appState: appState, keyPath: \.reduceMotionInFleck) { isOn in
            SettingsToggleRow(
              title: "Reduce motion in Fleck",
              detail: "Use fewer animations. Fleck always follows macOS Reduce Motion.",
              isOn: isOn,
              preservesLayout: true
            )
          }
          .settingsSearchAnchor(.appearanceReduceMotion, request: searchRequest)
        }
        SettingsPaperPaletteGrid(
          selection: notesSolidThemeSelection,
          theme: theme
        )
        .settingsSearchAnchor(.appearanceColorTheme, request: searchRequest)
        SettingsCustomColors(preferences: inputs.preferences) { role, appearance, hex in
          appState.updatePreferences {
            var colors = $0.customColors ?? FleckCustomColors()
            colors.set(hex, for: role, in: appearance)
            $0.customColors = colors
          }
        }
        .settingsSearchAnchor(.appearanceCustomColors, request: searchRequest)
        SettingsPaneRows(title: "Window", darkSolid: true) {
          appearanceWindow
        }

        SettingsPaneRows(title: "Editor", darkSolid: true) {
          SettingsAppearanceToggleValue(appState: appState, keyPath: \.showScrollEdgeBlur) { isOn in
            appearanceEditorControls(scrollEdgeBlur: isOn)
          }
        }

        SettingsPaneRows(title: "Interface font", darkSolid: true) {
          appearanceFont
        }

        SettingsPaneRows(title: "Menu size", darkSolid: true) {
          appearanceMenuControls
        }
      }
      .task {
        refreshDisplayFrames()
        for await _ in NotificationCenter.default.notifications(
          named: NSApplication.didChangeScreenParametersNotification
        ).map({ _ in () }) {
          guard !Task.isCancelled else { return }
          refreshDisplayFrames()
        }
      }
      .onDisappear {
        if isUIFontPickerPresented { isUIFontPickerPresented = false }
        if uiFontPickerIsSearching { uiFontPickerIsSearching = false }
      }
    }

    private func refreshDisplayFrames() {
      let frames = NSScreen.screens.map(\.visibleFrame)
      if usableDisplayFrames != frames { usableDisplayFrames = frames }
    }

    private var appearanceMenuControls: some View {
      Group {
        SettingsPreferenceRow(
          "Width",
          detail: "Set the width of the menu bar notes panel.",
          preservesLayout: true
        ) {
          SettingsNumericValue(label: "Width", value: preferenceBinding(\.panelWidth),
            range: menuPanelWidthRange)
        }
        .settingsSearchAnchor(.appearanceWidth, request: searchRequest)
        SettingsPaperRowSeparator(preservesLayout: true)
        SettingsPreferenceRow(
          "Height",
          detail: "Set the height of the menu bar notes panel.",
          preservesLayout: true
        ) {
          SettingsNumericValue(label: "Height", value: preferenceBinding(\.panelHeight),
            range: menuPanelHeightRange)
        }
        .settingsSearchAnchor(.appearanceHeight, request: searchRequest)
      }
    }

    @ViewBuilder
    private var appearanceMode: some View {
      SettingsPreferenceRow("Mode", detail: "Choose light, dark, or follow your Mac.", preservesLayout: true) {
        appearanceModePicker
      }
      .frame(minHeight: 66)
      .accessibilityElement(children: .contain)
      .settingsSearchAnchor(.appearanceTheme, request: searchRequest)
    }

    @ViewBuilder
    private var appearanceModePicker: some View {
      SettingsPaperSegmentPicker(
        title: "Mode", selection: preferenceBinding(\.theme),
        options: AppTheme.allCases.map { ($0, $0.rawValue.capitalized, 60) }
      )
      .background(SettingsSearchProbe(identifier: "settings-appearance-mode-picker"))
    }

    private func appearanceEditorControls(scrollEdgeBlur: Binding<Bool>) -> some View {
      Group {
        appearanceScrollEdgeBlur(isOn: scrollEdgeBlur)
          .settingsSearchAnchor(.appearanceScrollEdgeBlur, request: searchRequest)
        SettingsPaperRowSeparator(preservesLayout: true)
        let blurDetail = "Set how strongly note text softens at the top edge."
        SettingsPreferenceRow(
          "Blur amount",
          detail: blurDetail,
          preservesLayout: true
        ) {
          HStack(spacing: 5) {
            let value = preferenceBinding(\.scrollEdgeBlurAmount)
            let slider = Slider(value: value, in: 0...1) {
              Text("Blur amount")
            }
              .accessibilityValue(scrollEdgeBlurAmountLabel)
              .accessibilityHint(blurDetail)
              .accessibilityIdentifier("settings-scroll-edge-blur-amount")
            slider.modifier(SettingsAppearanceSliderTrack(
              value: value, range: 0...1, usesPaperStyle: true
            ))
            SettingsNumericValue(label: "Blur amount", value: value, range: 0...1, percent: true)
          }
          .disabled(theme.reduceTransparency)
          .disabled(!scrollEdgeBlur.wrappedValue)
        }
        .accessibilityElement(children: .contain)
        .settingsSearchAnchor(.appearanceScrollEdgeBlurAmount, request: searchRequest)
      }
    }

    @ViewBuilder
    private func appearanceScrollEdgeBlur(isOn: Binding<Bool>) -> some View {
      let detail = "Soften note text as it scrolls under the top edge."
      SettingsPreferenceRow("Scroll edge blur", detail: detail, preservesLayout: true) {
        Toggle("Scroll edge blur", isOn: isOn)
          .labelsHidden()
          .toggleStyle(.switch)
          .controlSize(.small)
          .tint(SettingsPaperStyle.switchTint(theme))
          .accessibilityHint(detail)
          .accessibilityIdentifier("Scroll edge blur")
      }
    }

    private var notesSolidThemeSelection: Binding<NotesSolidThemeChoice> {
      Binding(
        get: { NotesSolidThemeChoice(preferences: appState.preferences) },
        set: { choice in appState.updatePreferences { choice.select(in: &$0) } }
      )
    }

    private var appearanceFont: some View {
      SettingsPreferenceRow(
        "Interface font",
        detail: "Use an installed font for Fleck’s interface. Note text and saved formatting stay unchanged.",
        preservesLayout: true
      ) {
        let chrome = NotesSolidChrome(theme: theme, appearance: .solid)
        HStack(spacing: 10) {
          Button {
            uiFontPickerIsSearching = false
            isUIFontPickerPresented = true
          } label: {
            HStack(spacing: 5) {
              Text(uiFontDisplayName).lineLimit(1).truncationMode(.tail)
              Spacer(minLength: 4)
              NotesPaperIcon(glyph: .fontDisclosure).accessibilityHidden(true)
            }
            .font(uiFont.font(size: SettingsPaperStyle.scaled(12.5, for: typeSize)))
            .foregroundStyle(SettingsDropdownStyle.ink(theme))
            .padding(.leading, 11)
            .padding(.trailing, 10)
            .frame(width: uiFont.pointSize(SettingsPaperStyle.scaled(120, for: typeSize)))
            .frame(minHeight: 28)
            .fleckHoverFill(in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .background(
              SettingsDropdownStyle.field(theme), in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay {
              RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(SettingsDropdownStyle.edge(theme))
                .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Interface font")
          .accessibilityValue(uiFontDisplayName)
          .accessibilityHint("Choose an installed interface font or return to System.")
          .accessibilityIdentifier("settings-interface-font-picker")
          .notesAnchoredPanel(
            isPresented: $isUIFontPickerPresented, chrome: chrome, theme: theme,
            glassSurface: glassSurface, followsThemeAppearance: true
          ) {
            FontFamilyPicker(
              currentFamily: appState.preferences.uiFontFamily ?? ".AppleSystemUIFont",
              isMixed: false,
              targetLabel: "Fleck interface",
              notesChrome: chrome,
              settingsTheme: SettingsPaperStyle.usesMonochromeInk(theme) ? nil : theme,
              usesTranslucentSurface: glassSurface != nil,
              onSearchChanged: { uiFontPickerIsSearching = $0 },
              onCommit: { family in
                appState.updatePreferences { $0.uiFontFamily = family }
                isUIFontPickerPresented = false
              },
              onCancel: { isUIFontPickerPresented = false }
            )
            .id(theme.revision)
            .id(theme.notesSolidTheme)
            .id(glassSurface != nil)
            .onAppear { uiFontPickerIsSearching = false }
            .frame(width: 280, height: FontFamilyPickerController.presentationHeight(
              isCompact: true, isMixed: false, isSearching: uiFontPickerIsSearching
            ))
          }
          SettingsNumericValue(label: "Interface font size", value: preferenceBinding(\.uiFontSize),
            range: AppPreferences.uiFontSizeRange, hugsContent: true)
        }
      }
    }

    @ViewBuilder
    private var appearanceWindow: some View {
      SettingsPreferenceRow(
        "Window appearance",
        detail: "Choose a solid or translucent surface.",
        preservesLayout: true
      ) {
        appearanceChromePicker
      }
      .frame(minHeight: 66)
      .accessibilityElement(children: .contain)
      .settingsSearchAnchor(.appearanceChromeAppearance, request: searchRequest)
      SettingsPaperRowSeparator(preservesLayout: true)
      SettingsPreferenceRow(
        "Glass style",
        detail: appState.preferences.monochromeGlassStyle.settingsDescription,
        preservesLayout: true,
        detailLineLimit: 1
      ) {
        SettingsGlassStylePicker(selection: preferenceBinding(\.monochromeGlassStyle))
          .disabled(appState.preferences.chromeAppearance == .solid)
      }
      SettingsPaperRowSeparator(preservesLayout: true)
      SettingsPreferenceRow(
        "Glass opacity",
        detail: "Set how much shows through the glass.",
        preservesLayout: true
      ) {
        HStack(spacing: 5) {
          let opacity = preferenceBinding(\.panelOpacity)
          SettingsGlassOpacitySlider(value: opacity, usesPaperTrack: true)
          SettingsNumericValue(label: "Glass opacity",
            value: SettingsGlassOpacitySlider.steppedBinding(opacity),
            range: 0.55...1, percent: true, wholePercent: true)
        }
        .disabled(appState.preferences.chromeAppearance == .solid)
      }
      .frame(minHeight: 66)
      .settingsSearchAnchor(.appearanceGlassOpacity, request: searchRequest)
      SettingsPaperRowSeparator(preservesLayout: true)
      appearanceNotesGlassBackground
      SettingsPaperRowSeparator(preservesLayout: true)
      notesBackgroundSlider("Image opacity",
        detail: "A light veil keeps text readable, even at 100%.",
        value: \.opacity)
        .settingsSearchAnchor(.appearanceImageOpacity, request: searchRequest)
      SettingsPaperRowSeparator(preservesLayout: true)
      notesBackgroundSlider("Image blur", detail: "Soften busy detail behind your notes.",
        value: \.blur)
        .settingsSearchAnchor(.appearanceImageBlur, request: searchRequest)
      SettingsPaperRowSeparator(preservesLayout: true)
      notesBackgroundSlider("Image dimming",
        detail: "Darkens the photo in Dark mode and lightens it in Light mode.",
        value: \.dim)
        .settingsSearchAnchor(.appearanceImageDimming, request: searchRequest)
      SettingsPaperRowSeparator(preservesLayout: true)
      notesBackgroundSlider("Image fade", detail: "Fade the photo out toward the bottom of the window.",
        value: \.fade)
        .settingsSearchAnchor(.appearanceImageFade, request: searchRequest)
      SettingsPaperRowSeparator(preservesLayout: true)
      notesBackgroundGrainRow
        .settingsSearchAnchor(.appearanceImageGrain, request: searchRequest)
    }

    private var notesBackgroundAdjustmentsDisabled: Bool {
      hidesBackgroundImageForAccessibility || !inputs.hasImage
        || inputs.backgroundIsBusy
    }

    private func notesBackgroundSlider(
      _ title: String, detail: String, value keyPath: WritableKeyPath<NotesBackgroundStyle, Double>
    ) -> some View {
      SettingsPreferenceRow(title, detail: detail, preservesLayout: true) {
        NotesBackgroundSliderControl(appState: appState, title: title, keyPath: keyPath,
          committed: inputs.backgroundStyle, preview: appState.notesBackgroundPreview)
          .disabled(notesBackgroundAdjustmentsDisabled)
      }
      .frame(minHeight: 66)
    }

    private var notesBackgroundGrainRow: some View {
      let detail = "Add fine grain that also smooths banding in heavily blurred photos."
      return SettingsPreferenceRow("Image grain", detail: detail, preservesLayout: true) {
        Toggle("Image grain", isOn: preferenceBinding(\.notesBackgroundGrain))
          .labelsHidden()
          .toggleStyle(.switch)
          .controlSize(.small)
          .tint(SettingsPaperStyle.switchTint(theme))
          .accessibilityHint(detail)
          .accessibilityIdentifier("Image grain")
          .disabled(notesBackgroundAdjustmentsDisabled)
      }
    }

    private var hidesBackgroundImageForAccessibility: Bool {
      reduceTransparency || theme.reduceTransparency
        || colorSchemeContrast == .increased || theme.increasedContrast
    }

    private var appearanceNotesGlassBackground: some View {
      let hasImage = inputs.hasImage
      let detail = hidesBackgroundImageForAccessibility
        ? "The image is hidden while macOS uses opaque surfaces."
        : "Use a local image in Solid or Liquid Glass."
      return SettingsPreferenceRow("Background image", detail: detail, preservesLayout: true) {
        HStack(spacing: 2) {
          notesBackgroundThumbnail
            .padding(.trailing, 6)
          if hasImage {
            notesBackgroundIconButton("crop", label: "Crop background image", action: onCropBackground)
          }
          notesBackgroundIconButton(
            "square.and.pencil", label: hasImage ? "Replace background image" : "Choose background image",
            action: onChooseBackground
          )
          if hasImage {
            notesBackgroundIconButton("trash", label: "Remove background image") {
              Task {
                do {
                  try await appState.removeNotesGlassBackground()
                } catch {
                  onBackgroundRemovalError()
                }
              }
            }
          }
        }
        .disabled(inputs.backgroundIsBusy)
      }
      .settingsSearchAnchor(.appearanceGlassBackground, request: searchRequest)
    }

    private var notesBackgroundThumbnail: some View {
      let shape = RoundedRectangle(cornerRadius: 7)
      let label = inputs.image == nil ? "Choose background image" : "Replace background image"
      return Button(action: onChooseBackground) {
        ZStack {
          if let image = inputs.image {
            Image(decorative: image, scale: 1)
              .resizable()
              .interpolation(.medium)
              .aspectRatio(contentMode: .fill)
          } else {
            SettingsDropdownStyle.highlight(theme)
            Image(systemName: "photo")
              .font(.system(size: 14, weight: .regular))
              .foregroundStyle(SettingsPaperStyle.secondary(theme))
          }
        }
        .frame(width: 56, height: 36)
        .clipShape(shape)
        .overlay { shape.strokeBorder(Color.primary.opacity(0.1)).allowsHitTesting(false) }
        .contentShape(shape)
      }
      .buttonStyle(.plain)
      .help(label)
      .accessibilityLabel(label)
    }

    private func notesBackgroundIconButton(
      _ systemName: String, label: String, action: @escaping () -> Void
    ) -> some View {
      Button(action: action) {
        Image(systemName: systemName)
          .font(.system(size: 13, weight: .regular))
          .foregroundStyle(SettingsPaperStyle.glyph(theme))
          .frame(width: 28, height: 28)
          .fleckHoverFill(in: RoundedRectangle(cornerRadius: 7))
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .help(label)
      .accessibilityLabel(label)
    }

    @ViewBuilder
    private var appearanceChromePicker: some View {
      SettingsPaperSegmentPicker(
        title: "Window appearance", selection: preferenceBinding(\.chromeAppearance),
        options: [(.solid, "Solid", 60), (.glass, "Liquid Glass", 96)]
      )
    }

    private var menuPanelWidthRange: ClosedRange<Double> {
      MenuPanelSettingsSizePolicy.range(
        minimum: 380,
        storedValue: appState.preferences.panelWidth,
        usableDisplayDimensions: usableDisplayFrames.map(\.width)
      )
    }

    private var menuPanelHeightRange: ClosedRange<Double> {
      MenuPanelSettingsSizePolicy.range(
        minimum: 300,
        storedValue: appState.preferences.panelHeight,
        usableDisplayDimensions: usableDisplayFrames.map(\.height)
      )
    }

  }
#endif
