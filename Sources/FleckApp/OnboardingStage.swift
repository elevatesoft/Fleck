#if os(macOS) && !FLECK_APPLE_DICTATION_ONLY
  import AppKit
  import FleckCore
  import SwiftUI

  struct OnboardingStage: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject var coordinator: OnboardingCoordinator
    @ObservedObject var dictationRuntime: DictationRuntime
    @StateObject private var sample = OnboardingSampleLibrary()
    @FleckReduceMotion private var reduceMotion
    let layout: OnboardingLayout
    let palette: OnboardingPalette

    private var step: OnboardingStep { coordinator.visibleStep }

    var body: some View {
      let origin = layout.notesOrigin(for: step)
      ZStack(alignment: .topLeading) {
        Color.clear
        Group {
          if step == .welcome {
            if let sampleState = sample.appState {
              notes
                .environmentObject(sampleState)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .transition(.opacity)
            }
          } else if OnboardingLayout.showsNotes(for: step) {
            notes
              .id(coordinator.revealedNoteID)
              .transition(.opacity)
          }
        }
        .offset(x: origin.x, y: origin.y)

        switch step {
        case .models:
          OnboardingPanel(width: 600, layout: layout, palette: palette) {
            OnboardingModelsPanel(dictationRuntime: dictationRuntime, palette: palette)
          }
        case .dictationKey:
          OnboardingKeyboard(
            width: layout.fitted(CGSize(width: 740, height: 0)).width,
            selection: appState.preferences.dictationModifierKey,
            isPressed: dictationRuntime.isListening,
            palette: palette
          ) { modifier in
            Task { await coordinator.selectModifier(modifier) }
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .transition(.opacity)
        case .dictationTry:
          OnboardingStagePill(model: dictationRuntime.presentedCapsule?.fleckPillModel)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .transition(.opacity)
        case .agents:
          ScrollViewReader { proxy in
            OnboardingPanel(width: 600, height: 540, layout: layout, palette: palette) {
              AgentSettingsView(showsConnectedProfiles: false) { row in
                Task { @MainActor in
                  try? await Task.sleep(for: .milliseconds(60))
                  withAnimation(reduceMotion ? nil : .easeOut(duration: 0.28)) {
                    proxy.scrollTo(row, anchor: .top)
                  }
                }
              }
              .padding(.horizontal, 28)
              .padding(.top, 8)
              .padding(.bottom, 26)
            }
            .contentMargins(.top, 12, for: .scrollContent)
          }
        case .finish:
          OnboardingMenuBar(width: layout.stageSize.width, clockWidth: layout.clockWidth, palette: palette)
            .transition(.opacity)
        case .welcome, .firstNote, .dictationAccess:
          EmptyView()
        }
      }
      .task(id: step == .welcome) {
        if step == .welcome {
          await sample.load(
            theme: appState.preferences.theme,
            colorTheme: appState.preferences.colorTheme,
            notesSolidTheme: appState.preferences.notesSolidTheme
          )
        }
      }
    }

    private var notes: some View {
      let size = layout.notesSize(for: step)
      return NotesPanel(
        dictationRuntime: dictationRuntime,
        isEmbedded: true,
        sizing: .container
      )
      .frame(width: size.width, height: size.height)
      .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
      .background {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
          .fill(palette.window)
          .shadow(color: palette.contactShadow, radius: 1.5, y: 1)
          .shadow(color: palette.shadow, radius: 30, y: 24)
      }
    }
  }

  private struct OnboardingPanel<Content: View>: View {
    @EnvironmentObject private var appState: AppState
    @State private var contentHeight: CGFloat = 0
    @State private var contentTop: CGFloat = 0
    let width: CGFloat
    var height: CGFloat?
    let layout: OnboardingLayout
    let palette: OnboardingPalette
    @ViewBuilder let content: Content

    var body: some View {
      let theme = SettingsPaperStyle.snapshot(
        appState.themeSnapshot, preferences: appState.preferences
      )
      let size = layout.fitted(CGSize(width: width, height: height ?? contentHeight))
      let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
      ScrollView {
        content
          .frame(width: size.width)
          .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
          .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.space)).minY } action: {
            contentTop = $0
          }
      }
      .coordinateSpace(.named(Self.space))
      .scrollBounceBehavior(.basedOnSize)
      .frame(width: size.width, height: size.height)
      .overlay(alignment: .top) { edgeFade(from: .top, height: 12, isVisible: contentTop < -1) }
      .overlay(alignment: .bottom) {
        edgeFade(from: .bottom, height: 24, isVisible: contentTop + contentHeight > size.height + 1)
      }
      .fleckTheme(appState, snapshot: theme)
      .clipShape(shape)
      .background {
        shape.fill(palette.window)
          .shadow(color: palette.contactShadow, radius: 1.5, y: 1)
          .shadow(color: palette.shadow, radius: 30, y: 24)
      }
      .overlay {
        shape.strokeBorder(palette.panelEdge, lineWidth: 1)
          .allowsHitTesting(false)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .transition(.opacity)
    }

    private static var space: String { "onboarding-panel" }

    private func edgeFade(from edge: UnitPoint, height: CGFloat, isVisible: Bool) -> some View {
      LinearGradient(
        colors: [palette.window, palette.window.opacity(0)],
        startPoint: edge, endPoint: edge == .top ? .bottom : .top
      )
      .frame(height: height)
      .opacity(isVisible ? 1 : 0)
      .allowsHitTesting(false)
      .accessibilityHidden(true)
    }
  }

  @MainActor
  final class OnboardingSampleLibrary: ObservableObject {
    @Published private(set) var appState: AppState?
    private let rootURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("fleck-onboarding-sample-\(UUID().uuidString)", isDirectory: true)

    deinit {
      try? FileManager.default.removeItem(at: rootURL)
    }

    func load(theme: AppTheme, colorTheme: FleckColorTheme, notesSolidTheme: FleckNotesSolidTheme?) async {
      guard appState == nil, let workspace = try? Self.workspace() else { return }
      var preferences = AppPreferences()
      preferences.theme = theme
      preferences.colorTheme = colorTheme
      preferences.notesSolidTheme = notesSolidTheme
      let store = LocalStore(rootURL: rootURL)
      try? await store.save(workspace: workspace, preferences: preferences)
      let state = AppState(store: store)
      await state.waitUntilInitialLoad()
      appState = state
    }

    static func workspace() throws -> Workspace {
      let work = try Folder(name: "Work")
      let personal = try Folder(name: "Personal")
      let done = ["Send the supplier the new order sheet", "Book the dentist for Thursday"]
      let body = (["Two done, one to go."] + done.map { "● \($0)" }
        + ["○ Look up train times for Saturday"]).joined(separator: "\n")
      let text = NSMutableAttributedString(
        string: body,
        attributes: [.font: NSFont(name: "Avenir Next", size: 17) ?? .systemFont(ofSize: 17)]
      )
      for item in done {
        text.addAttribute(
          .strikethroughStyle, value: NSUnderlineStyle.single.rawValue,
          range: (body as NSString).range(of: item)
        )
      }
      let review = Note(
        title: "Weekly review",
        body: body,
        richTextRTF: try text.data(
          from: NSRange(location: 0, length: text.length),
          documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        ),
        folderID: personal.id
      )
      let personalNotes = ["Groceries", "Trip ideas"].map { Note(title: $0, folderID: personal.id) }
      let inboxNotes = ["Weekend", "Store run"].map { Note(title: $0) }
      let workNotes = ["Roadmap", "Interviews", "Standup", "Budget"].map {
        Note(title: $0, folderID: work.id)
      }
      return Workspace(
        notes: [review] + personalNotes + inboxNotes + workNotes,
        selectedNoteID: review.id,
        folders: [work, personal]
      )
    }
  }

  private struct OnboardingModelsPanel: View {
    let dictationRuntime: DictationRuntime
    let palette: OnboardingPalette

    var body: some View {
      VStack(spacing: 0) {
        OnboardingModelRow(
          viewModel: dictationRuntime.admittedModelSettingsViewModel, palette: palette
        )
        if let cleanup = dictationRuntime.cleanupAdmittedModelSettingsViewModel {
          Rectangle().fill(palette.separator).frame(height: 1).accessibilityHidden(true)
          OnboardingModelRow(viewModel: cleanup, palette: palette)
        }
      }
      .padding(.horizontal, 28)
      .padding(.vertical, 4)
    }
  }

  private struct OnboardingModelRow: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    @ObservedObject var viewModel: AdmittedModelSettingsViewModel
    @State private var review: PendingModelInstallReview?
    let palette: OnboardingPalette

    var body: some View {
      Group {
        if let entry = ModelLibraryCatalog.entry(for: viewModel) {
          row(entry)
        }
      }
      .task { await viewModel.refresh() }
      .sheet(item: $review) { review in
        ModelInstallReviewSheet(
          entry: review.entry,
          action: review.action,
          requiresTermsAcceptance: review.requiresTermsAcceptance
        ) {
          viewModel.perform(review.action)
        }
      }
    }

    private func row(_ entry: ModelLibraryEntry) -> some View {
      let presentation = entry.presentation
      return VStack(alignment: .leading, spacing: 20) {
        HStack(alignment: .center, spacing: 16) {
          ModelProviderLogoTile(provider: entry.provider, size: 44)
          VStack(alignment: .leading, spacing: 4) {
            Text(entry.title)
              .font(.system(size: 16, weight: .semibold))
              .foregroundStyle(palette.ink)
            Text(entry.libraryMetadata)
              .font(.system(size: 13))
              .foregroundStyle(palette.detail)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          action(entry)
            .frame(width: 96, alignment: .trailing)
        }
        VStack(alignment: .leading, spacing: 8) {
          Text(status(entry))
            .font(.system(size: 13, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(palette.ink)
          if let progress = presentation.progress {
            OnboardingProgressBar(progress: progress, palette: palette)
          } else if presentation.showsDetail, presentation.phase != .cancelled {
            Text(problem(entry))
              .font(.system(size: 13))
              .foregroundStyle(theme.color(.error))
          }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.leading, 60)
      }
      .padding(.vertical, 26)
      .accessibilityElement(children: .contain)
    }

    private func status(_ entry: ModelLibraryEntry) -> String {
      switch entry.presentation.phase {
      case .notInstalled, .cancelled: "Not installed"
      case .failed: "Couldn't install"
      default: entry.libraryStatus
      }
    }

    private func problem(_ entry: ModelLibraryEntry) -> String {
      switch entry.presentation.phase {
      case .failed(let message) where entry.descriptor.role == .asr,
        .repairRequired(let message) where entry.descriptor.role == .asr:
        "\(message) Try again, or skip dictation for now."
      default: entry.presentation.detail
      }
    }

    @ViewBuilder
    private func action(_ entry: ModelLibraryEntry) -> some View {
      if entry.presentation.phase == .installed {
        OnboardingCheck()
          .stroke(palette.body, style: .init(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
          .frame(width: 16, height: 16)
          .accessibilityHidden(true)
      } else if let action = entry.presentation.primaryAction, action != .remove {
        let title = entry.actionTitle(action, installLabel: "Download")
        OnboardingButton(
          title: title,
          kind: entry.descriptor.role == .asr && action != .cancel ? .primary : .secondary,
          palette: palette
        ) {
          if action == .cancel {
            viewModel.perform(.cancel)
          } else {
            review = PendingModelInstallReview(entry: entry, action: action)
          }
        }
        .accessibilityLabel("\(title) \(entry.title)")
        .accessibilityIdentifier("onboarding-model-\(entry.id)")
      }
    }
  }

  struct OnboardingKeyCap: View {
    enum Style {
      case plain, hovered, raised, pressed, selected, selectedPressed
    }

    let style: Style
    let radius: CGFloat
    let palette: OnboardingPalette

    var body: some View {
      let isDown = style == .pressed || style == .selectedPressed
      let isSelected = style == .selected || style == .selectedPressed
      let depth: CGFloat = isDown ? 0.5 : 1.5
      let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
      let face = RoundedRectangle(cornerRadius: radius - 0.5, style: .continuous)
      ZStack {
        shape.fill(edge)
        face
          .fill(fill(isSelected: isSelected))
          .overlay {
            face.strokeBorder(
              LinearGradient(
                colors: [palette.capHighlight, palette.capHighlight.opacity(0)],
                startPoint: .top, endPoint: .center
              ),
              lineWidth: 1
            )
            .opacity(isSelected ? 0 : 1)
          }
          .padding(EdgeInsets(top: isDown ? 1.5 : 0.5, leading: 0.5, bottom: depth, trailing: 0.5))
      }
      .shadow(color: palette.contactShadow.opacity(isDown ? 0.3 : 0.8), radius: 1, y: isDown ? 0 : 1)
      .opacity(style == .selectedPressed ? 0.8 : 1)
    }

    private var edge: Color {
      switch style {
      case .plain, .hovered: palette.capEdge
      case .raised: palette.keyEdge
      case .pressed: palette.keyPressedEdge
      case .selected, .selectedPressed: palette.primary.opacity(0.55)
      }
    }

    private func fill(isSelected: Bool) -> AnyShapeStyle {
      if isSelected { return AnyShapeStyle(palette.primary) }
      switch style {
      case .hovered, .pressed: return AnyShapeStyle(palette.keyPressed)
      case .raised: return AnyShapeStyle(palette.key)
      default:
        return AnyShapeStyle(
          LinearGradient(
            colors: [palette.capTop, palette.capBottom], startPoint: .top, endPoint: .bottom
          )
        )
      }
    }
  }

  struct OnboardingKeyLegend: View {
    let key: OnboardingKeyPresentation
    let symbolSize: CGFloat
    let labelSize: CGFloat?

    var body: some View {
      if let labelSize, key.image == "globe" {
        VStack(spacing: 0) {
          Text(key.label).font(.system(size: labelSize)).lineLimit(1).fixedSize()
            .frame(maxWidth: .infinity, alignment: .trailing)
          Spacer(minLength: 0)
          symbol.frame(maxWidth: .infinity, alignment: .leading)
        }
      } else if let labelSize {
        let edge: HorizontalAlignment = key.isTrailing ? .leading : .trailing
        VStack(alignment: edge, spacing: 0) {
          symbol
          Spacer(minLength: 0)
          Text(key.label).font(.system(size: labelSize)).lineLimit(1).fixedSize()
        }
        .frame(maxWidth: .infinity, alignment: key.isTrailing ? .leading : .trailing)
      } else {
        symbol
      }
    }

    private var symbol: some View {
      Image(systemName: key.image).font(.system(size: symbolSize, weight: .medium))
        .frame(height: symbolSize)
    }
  }

  struct OnboardingKeyboard: View {
    let width: CGFloat
    let selection: DictationModifierKey
    let isPressed: Bool
    let palette: OnboardingPalette
    let select: (DictationModifierKey) -> Void
    @State private var hovered: DictationModifierKey?
    @FocusState private var focused: DictationModifierKey?

    private struct Key {
      let label: String
      var upper: String?
      var units: CGFloat = 1
      var alignment = Alignment.center
    }

    private static let unitsPerRow: CGFloat = 14.5
    private static let gap: CGFloat = 5
    private static let inset: CGFloat = 14
    private static let rows: [[Key]] = [
      zip("`1234567890-=", "~!@#$%^&*()_+").map { Key(label: String($0), upper: String($1)) }
        + [Key(label: "delete", units: 1.5, alignment: .bottomTrailing)],
      [Key(label: "tab", units: 1.5, alignment: .bottomLeading)]
        + "QWERTYUIOP".map { Key(label: String($0)) }
        + [Key(label: "[", upper: "{"), Key(label: "]", upper: "}"), Key(label: "\\", upper: "|")],
      [Key(label: "caps lock", units: 1.75, alignment: .bottomLeading)]
        + "ASDFGHJKL".map { Key(label: String($0)) }
        + [
          Key(label: ";", upper: ":"), Key(label: "'", upper: "\""),
          Key(label: "return", units: 1.75, alignment: .bottomTrailing),
        ],
      [Key(label: "shift", units: 2.25, alignment: .bottomLeading)]
        + "ZXCVBNM".map { Key(label: String($0)) }
        + [
          Key(label: ",", upper: "<"), Key(label: ".", upper: ">"), Key(label: "/", upper: "?"),
          Key(label: "shift", units: 2.25, alignment: .bottomTrailing),
        ],
    ]
    private static let leadingModifiers: [(DictationModifierKey, CGFloat)] = [
      (.function, 1), (.leftControl, 1.15), (.leftOption, 1.15), (.leftCommand, 1.45),
    ]
    private static let trailingModifiers: [(DictationModifierKey, CGFloat)] = [
      (.rightCommand, 1.45), (.rightOption, 1.15), (.rightControl, 1.15),
    ]

    private var unit: CGFloat { (width - 2 * Self.inset + Self.gap) / Self.unitsPerRow }
    private var keyHeight: CGFloat { max(30, unit - Self.gap) }
    private var showsNames: Bool { unit >= 44 }
    private var radius: CGFloat { showsNames ? 7 : 5 }

    var body: some View {
      let deck = RoundedRectangle(cornerRadius: 18, style: .continuous)
      VStack(spacing: 24) {
        VStack(spacing: Self.gap) {
          ForEach(Self.rows.indices, id: \.self) { row in
            HStack(spacing: Self.gap) {
              ForEach(Self.rows[row].indices, id: \.self) { plainKey(Self.rows[row][$0]) }
            }
          }
          .accessibilityHidden(true)
          HStack(spacing: Self.gap) {
            ForEach(Self.leadingModifiers, id: \.0) { modifierKey($0.0, units: $0.1) }
            plainKey(Key(label: "", units: 6)).accessibilityHidden(true)
            ForEach(Self.trailingModifiers, id: \.0) { modifierKey($0.0, units: $0.1) }
          }
        }
        .padding(Self.inset)
        .background {
          deck
            .fill(
              LinearGradient(
                colors: [palette.deckTop, palette.deckBottom], startPoint: .top, endPoint: .bottom
              )
            )
            .overlay { deck.strokeBorder(palette.deckEdge, lineWidth: 1) }
            .shadow(color: palette.contactShadow, radius: 1.5, y: 1)
            .shadow(color: palette.shadow, radius: 30, y: 24)
        }
        (Text(selection.displayName).fontWeight(.semibold).foregroundStyle(palette.ink)
          + Text(" is your talk key").foregroundStyle(palette.body))
          .font(.system(size: 15))
      }
    }

    private func keyWidth(_ units: CGFloat) -> CGFloat { units * unit - Self.gap }

    @ViewBuilder
    private func plainKey(_ key: Key) -> some View {
      let isWord = key.label.count > 1
      Group {
        if isWord {
          Text(key.label)
            .font(.system(size: showsNames ? 11 : 8))
            .padding(.horizontal, showsNames ? 8 : 4)
            .padding(.vertical, showsNames ? 6 : 4)
        } else if let upper = key.upper {
          VStack(spacing: showsNames ? 3 : 0) {
            Text(upper)
            Text(key.label)
          }
          .font(.system(size: showsNames ? 13 : 9))
        } else {
          Text(key.label).font(.system(size: showsNames ? 16 : 12))
        }
      }
      .foregroundStyle(palette.legend)
      .lineLimit(1)
      .frame(width: keyWidth(key.units), height: keyHeight, alignment: key.alignment)
      .background { OnboardingKeyCap(style: .plain, radius: radius, palette: palette) }
    }

    private func modifierKey(_ modifier: DictationModifierKey, units: CGFloat) -> some View {
      let isSelected = modifier == selection
      let style: OnboardingKeyCap.Style =
        isSelected ? (isPressed ? .selectedPressed : .selected)
        : modifier == hovered ? .hovered : .plain
      return Button {
        select(modifier)
      } label: {
        OnboardingKeyLegend(
          key: OnboardingKeyPresentation(modifier), symbolSize: showsNames ? 13 : 12,
          labelSize: showsNames ? 11 : nil
        )
        .foregroundStyle(isSelected ? palette.primaryInk : palette.ink)
        .padding(.horizontal, showsNames ? 6 : 0)
        .padding(.vertical, showsNames ? 7 : 0)
        .frame(width: keyWidth(units), height: keyHeight)
        .background { OnboardingKeyCap(style: style, radius: radius, palette: palette) }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .onHover { inside in
        if inside { hovered = modifier } else if hovered == modifier { hovered = nil }
      }
      .focused($focused, equals: modifier)
      .fleckNeutralControlOutline(isFocused: focused == modifier, cornerRadius: radius)
      .help("Use \(modifier.displayName)")
      .accessibilityLabel(modifier.displayName)
      .accessibilityAddTraits(isSelected ? .isSelected : [])
      .accessibilityIdentifier("onboarding-key-\(modifier.rawValue)")
    }
  }

  private struct OnboardingStagePill: View {
    let model: FleckPillLivePresentationModel?

    private static let scale: CGFloat = 1.5

    var body: some View {
      Group {
        if let model {
          Live(model: model)
        } else {
          Pill(frame: Self.standby)
        }
      }
      .allowsHitTesting(false)
    }

    private static let standby = FleckPillArtworkFrame(
      expansion: 0, energy: 0, phase: 0, activationMix: 0, processingMix: 0, signalOpacity: 0,
      glint: 0, glintOpacity: 0
    )

    private struct Live: View {
      @FleckReduceMotion private var reduceMotion
      @ObservedObject var model: FleckPillLivePresentationModel

      var body: some View {
        if model.isVisible {
          Frames(frames: model.frames, sweepStart: reduceMotion ? nil : model.schedule.sweepStart)
        } else {
          Pill(frame: standby)
        }
      }
    }

    private struct Frames: View {
      @ObservedObject var frames: FleckPillFrameStore
      let sweepStart: TimeInterval?

      var body: some View { Pill(frame: frames.frame, sweepStart: sweepStart) }
    }

    private struct Pill: View {
      @Environment(\.fleckThemeSnapshot) private var theme
      let frame: FleckPillArtworkFrame
      var sweepStart: TimeInterval?

      var body: some View {
        let colors = FleckRailColors(theme: theme, usesLiquidGlass: true)
        let edge = theme.appearance == .dark ? Color.white.opacity(0.22) : .black.opacity(0.18)
        FleckPillCanvas(frame: frame, sweepStart: sweepStart, scale: scale, colors: colors)
        .overlay {
          DictationPillShape.live(expansion: frame.expansion)
            .stroke(edge, lineWidth: 1 / scale)
            .frame(
              width: FleckPillGeometry.canvasSize.width, height: FleckPillGeometry.canvasSize.height
            )
            .offset(y: colors.paperPillYOffset)
            .scaleEffect(scale)
        }
        .shadow(color: .black.opacity(0.28), radius: 5)
      }
    }
  }

  struct OnboardingMenuBar: View {
    nonisolated static let height: CGFloat = 30
    nonisolated static let itemWidth: CGFloat = 36
    nonisolated static let clockLeading: CGFloat = 11.5
    nonisolated static let clockTrailing: CGFloat = 20
    nonisolated static let panelInset: CGFloat = 2
    let width: CGFloat
    let clockWidth: CGFloat
    let palette: OnboardingPalette

    private var isCompact: Bool { Self.isCompact(width: width) }

    nonisolated static func isCompact(width: CGFloat) -> Bool { width < 760 }

    nonisolated static func widthAfterFleck(clockWidth: CGFloat) -> CGFloat {
      itemWidth + clockLeading + clockWidth + clockTrailing
    }

    nonisolated static func clockWidth(showsDate: Bool, date: Date = .now) -> CGFloat {
      let font = NSFont.systemFont(ofSize: 13, weight: .medium)
      return (clock(date, showsDate: showsDate) as NSString).size(withAttributes: [.font: font]).width.rounded(.up)
    }

    var body: some View {
      HStack(spacing: 0) {
        symbol("apple.logo", size: 16)
          .frame(width: 13)
          .offset(y: -1.5)
          .padding(.leading, 20.5)
          .padding(.trailing, 19.5)
        HStack(spacing: 18.75) {
          Text("Finder").fontWeight(.bold)
          ForEach(isCompact ? ["File", "Edit"] : ["File", "Edit", "View", "Go", "Window", "Help"], id: \.self) {
            Text($0)
          }
        }
        .offset(y: -1)
        Spacer(minLength: 0)
        if !isCompact { symbol("battery.100percent", size: 17).frame(width: 45) }
        symbol("wifi", size: 14).offset(y: -1).frame(width: Self.itemWidth)
        symbol("magnifyingglass", size: 13.5).frame(width: Self.itemWidth)
        fleck
        symbol("switch.2", size: 14).frame(width: Self.itemWidth)
        TimelineView(.everyMinute) { context in
          Text(Self.clock(context.date, showsDate: !isCompact)).fixedSize()
        }
        .frame(width: clockWidth, alignment: .trailing)
        .offset(y: -1)
        .padding(.leading, Self.clockLeading)
        .padding(.trailing, Self.clockTrailing)
      }
      .font(.system(size: 13, weight: .medium))
      .lineLimit(1)
      .fixedSize(horizontal: false, vertical: true)
      .foregroundStyle(palette.menuBarInk)
      .frame(width: width, height: Self.height)
      .accessibilityHidden(true)
    }

    private var fleck: some View {
      Group {
        if case .image(let mark) = FleckMark.load(template: true) {
          Image(nsImage: mark).resizable().scaledToFit()
        }
      }
      .frame(width: 19, height: 19)
      .frame(width: Self.itemWidth, height: 24)
      .background(palette.menuBarSelection, in: Capsule())
    }

    private func symbol(_ name: String, size: CGFloat) -> some View {
      Image(systemName: name).font(.system(size: size, weight: .medium))
    }

    nonisolated static func clock(_ date: Date, showsDate: Bool = true, locale: Locale = .current) -> String {
      let day = DateFormatter()
      day.locale = locale
      day.setLocalizedDateFormatFromTemplate("EEEMMMd")
      let time = DateFormatter()
      time.locale = locale
      time.timeStyle = .short
      guard showsDate else { return time.string(from: date) }
      return "\(day.string(from: date).replacingOccurrences(of: ",", with: ""))  \(time.string(from: date))"
    }
  }
#endif
