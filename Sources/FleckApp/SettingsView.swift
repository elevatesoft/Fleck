#if os(macOS)
  import AppKit
  import AVFoundation
  import Carbon
  import SwiftUI
  import FleckCore
  import UniformTypeIdentifiers

  enum SettingsPaperStyle {
    static func snapshot(_ base: FleckThemeSnapshot, preferences: AppPreferences) -> FleckThemeSnapshot {
      var theme = base
      theme.notesSolidTheme = preferences.notesSolidTheme
      guard !isMonochrome(theme),
        let paint = NotesSolidPaint.resolve(
          family: theme.notesSolidTheme?.rawValue ?? theme.colorTheme.rawValue,
          appearance: theme.appearance
        )
      else { return theme }
      return paint.applyToSettings(theme)
    }

    static func isMonochrome(_ theme: FleckThemeSnapshot) -> Bool {
      theme.colorTheme == .monochrome && theme.notesSolidTheme == nil
    }

    static func usesMonochromeInk(_ theme: FleckThemeSnapshot) -> Bool {
      isMonochrome(theme) && theme.appearance == .dark
    }

    static func switchTint(_ theme: FleckThemeSnapshot) -> Color {
      guard isMonochrome(theme) else { return theme.color(.accent) }
      return Color(white: theme.increasedContrast && theme.appearance == .dark ? 0.47 : 99.0 / 255)
    }

    static let titleBarHeight: CGFloat = 48
    static let expandedSidebarWidth: CGFloat = 210
    static let railWidth: CGFloat = 56
    static let paneWidth: CGFloat = 626
    static let paneInset: CGFloat = 32
    static let toolbarInset: CGFloat = 78
    static let titleBarCenter: CGFloat = 23.5

    static func applies(
      theme: FleckThemeSnapshot,
      chromeAppearance: FleckChromeAppearance
    ) -> Bool {
      !isMonochrome(theme) || chromeAppearance == .solid
    }

    static func color(_ dark: Color, fallback: FleckThemeColor, theme: FleckThemeSnapshot) -> Color {
      usesMonochromeInk(theme) ? dark : theme.color(fallback)
    }

    static func primaryButtonColors(
      _ theme: FleckThemeSnapshot, highlighted: Bool, pressed: Bool
    ) -> (ink: NSColor, fill: NSColor) {
      let accent = usesMonochromeInk(theme) ? NSColor(hex: "#575757")! : theme.nsColor(.accent)
      let roundingMargin = 0.05
      let minimum = (theme.increasedContrast ? 7.0 : 5.5) + roundingMargin
      let useDarkInk = theme.appearance == .light
        && FleckColorContrast.contrastRatio(.black, against: accent) >= minimum
      let ink: NSColor = useDarkInk ? .black : .white
      let shade: NSColor = ink == .white ? .black : .white
      var fill = accent
      if FleckColorContrast.contrastRatio(ink, against: fill) < minimum {
        var lower = 0.0
        var upper = 1.0
        for _ in 0..<12 {
          let amount = (lower + upper) / 2
          let candidate = FleckColorContrast.composite(shade.withAlphaComponent(amount), over: accent)
          if FleckColorContrast.contrastRatio(ink, against: candidate) >= minimum {
            upper = amount
          } else {
            lower = amount
          }
        }
        fill = FleckColorContrast.composite(shade.withAlphaComponent(upper), over: accent)
      }
      let feedback = pressed ? 0.15 : highlighted ? 0.07 : 0
      return (ink, FleckColorContrast.composite(shade.withAlphaComponent(feedback), over: fill))
    }

    static func scaled(_ points: CGFloat, for size: DynamicTypeSize) -> CGFloat {
      let multiplier: CGFloat = switch size {
      case .xSmall: 0.82
      case .small: 0.88
      case .medium: 0.94
      case .large: 1
      case .xLarge: 1.12
      case .xxLarge: 1.24
      case .xxxLarge: 1.36
      case .accessibility1: 1.48
      case .accessibility2: 1.60
      case .accessibility3: 1.74
      case .accessibility4: 1.88
      case .accessibility5: 2.02
      @unknown default: 1
      }
      return points * multiplier
    }

    static func referenceFont(
      _ uiFont: FleckUIFont, size: CGFloat, weight: Font.Weight = .regular
    ) -> Font {
      uiFont.font(size: size, weight: weight)
    }

    static func window(_ theme: FleckThemeSnapshot) -> Color {
      color(Color(nsColor: NSColor(hex: "#202020")!), fallback: .window, theme: theme)
    }
    static func chrome(_ theme: FleckThemeSnapshot) -> Color {
      color(Color(nsColor: NSColor(hex: "#242424")!), fallback: .sidebar, theme: theme)
    }
    static func seam(_ theme: FleckThemeSnapshot) -> Color {
      color(Color(nsColor: NSColor(hex: "#363636")!), fallback: .border, theme: theme)
    }
    static func group(_ theme: FleckThemeSnapshot) -> Color {
      color(Color(nsColor: NSColor(hex: "#2B2B2B")!), fallback: .card, theme: theme)
    }
    static func groupEdge(_ theme: FleckThemeSnapshot) -> Color {
      color(Color(nsColor: NSColor(hex: "#404040")!), fallback: .border, theme: theme)
    }
    static func title(_ theme: FleckThemeSnapshot) -> Color {
      color(Color(nsColor: NSColor(hex: "#F0F0ED")!), fallback: .textPrimary, theme: theme)
    }
    static func secondary(_ theme: FleckThemeSnapshot) -> Color {
      color(Color(nsColor: NSColor(hex: "#B8B8B3")!), fallback: .textSecondary, theme: theme)
    }
    static func section(_ theme: FleckThemeSnapshot) -> Color {
      color(Color(nsColor: NSColor(hex: "#C7C7C2")!), fallback: .textPrimary, theme: theme)
    }
    static func glyph(_ theme: FleckThemeSnapshot) -> Color {
      color(Color(nsColor: NSColor(hex: "#C4C7CA")!), fallback: .textSecondary, theme: theme)
    }
    static func groupLabel(_ theme: FleckThemeSnapshot) -> Color {
      color(Color(nsColor: NSColor(hex: "#A5A5A2")!), fallback: .caption, theme: theme)
    }
    static func selected(_ theme: FleckThemeSnapshot) -> Color {
      color(Color(nsColor: NSColor(hex: "#3D3D3D")!), fallback: .selectionFill, theme: theme)
    }
    static func hovered(_ theme: FleckThemeSnapshot) -> Color {
      color(Color(nsColor: NSColor(hex: "#313131")!), fallback: .hoverFill, theme: theme)
    }
    static func focus(_ theme: FleckThemeSnapshot) -> Color {
      color(Color(nsColor: NSColor(hex: "#D7E6FD")!), fallback: .focusRing, theme: theme)
    }
    static func search(_ theme: FleckThemeSnapshot) -> Color {
      color(Color(nsColor: NSColor(hex: "#333333")!), fallback: .raised, theme: theme)
    }
    static func searchEdge(_ theme: FleckThemeSnapshot) -> Color {
      color(Color(nsColor: NSColor(hex: "#4B4B4B")!), fallback: .border, theme: theme)
    }
    static func railFocus(_ theme: FleckThemeSnapshot) -> Color {
      color(Color(nsColor: NSColor(hex: "#B6D5F5")!), fallback: .focusRing, theme: theme)
    }
    static func searchPanel(_ theme: FleckThemeSnapshot) -> Color {
      color(Color(nsColor: NSColor(hex: "#252525")!), fallback: .card, theme: theme)
    }
    static func searchPanelField(_ theme: FleckThemeSnapshot) -> Color {
      color(Color(nsColor: NSColor(hex: "#2C2C2C")!), fallback: .raised, theme: theme)
    }
    static func searchPanelEdge(_ theme: FleckThemeSnapshot) -> Color {
      color(Color(nsColor: NSColor(hex: "#424242")!), fallback: .border, theme: theme)
    }
    static func activeSearch(_ theme: FleckThemeSnapshot) -> Color {
      color(Color(nsColor: NSColor(hex: "#191A1C")!), fallback: .raised, theme: theme)
    }
    static func activeSearchEdge(_ theme: FleckThemeSnapshot) -> Color {
      color(Color(nsColor: NSColor(hex: "#8D919A")!), fallback: .focusRing, theme: theme)
    }
  }

  enum SettingsGlassSeam {
    static func title(_ glass: FleckGlassSurface, theme: FleckThemeSnapshot) -> Color {
      guard glass.isMonochrome else { return theme.color(.textPrimary).opacity(0.12) }
      return glass.isDark ? paint("#FFFFFF", 0x14) : paint("#324650", 0x1F)
    }

    static func sidebar(_ glass: FleckGlassSurface, theme: FleckThemeSnapshot) -> Color {
      guard glass.isMonochrome else { return theme.color(.textPrimary).opacity(0.10) }
      return glass.isDark ? paint("#FFFFFF", 0x14) : paint("#000000", 0x0F)
    }

    private static func paint(_ hex: String, _ alpha: UInt8) -> Color {
      Color(nsColor: NSColor(hex: hex)!).opacity(Double(alpha) / 255)
    }
  }

  enum SettingsSection: String, CaseIterable, Identifiable {
    case appearance = "Appearance"
    case editing = "Editing"
    case shortcuts = "Shortcuts"
    case dictation = "Dictation"
    case models = "Models"
    case vocabulary = "Vocabulary"
    case agents = "Agents"
    case about = "About"

    static let fleckCases: [SettingsSection] = [.editing, .appearance, .shortcuts]
    #if FLECK_APPLE_DICTATION_ONLY
      static let voiceAndWritingCases: [SettingsSection] = [.dictation]
    #else
      static let voiceAndWritingCases: [SettingsSection] = [.dictation, .models, .vocabulary]
    #endif

    func paneAppearance(for shellAppearance: FleckChromeAppearance) -> FleckChromeAppearance {
      switch self {
      case .editing, .shortcuts, .dictation, .models, .agents: .solid
      case .appearance, .vocabulary, .about: shellAppearance
      }
    }
    static let connectionCases: [SettingsSection] = [.agents]
    static let informationCases: [SettingsSection] = [.about]
    static let allCases: [SettingsSection] =
      fleckCases + voiceAndWritingCases + connectionCases + informationCases

    var id: Self { self }

    var title: String {
      switch self {
      case .editing:
        "General"
      default:
        rawValue
      }
    }

    var systemImage: String {
      switch self {
      case .editing:
        "gearshape"
      case .appearance:
        "paintbrush"
      case .shortcuts:
        "keyboard"
      case .dictation:
        "waveform"
      case .models:
        "square.stack.3d.up"
      case .vocabulary:
        "character.book.closed"
      case .agents:
        "person.2"
      case .about:
        "info.circle"
      }
    }

    var paperGlyph: SettingsPaperGlyph {
      switch self {
      case .editing: .general
      case .appearance: .appearance
      case .shortcuts: .shortcuts
      case .dictation: .dictation
      case .models: .models
      case .vocabulary: .vocabulary
      case .agents: .agents
      case .about: .about
      }
    }

    var darkSolidDescription: String {
      switch self {
      case .editing: "Set how Fleck starts and handles notes."
      case .appearance: "Choose Fleck’s look and window style."
      case .shortcuts: "Change the keys for common note actions."
      #if FLECK_APPLE_DICTATION_ONLY
      case .dictation: description
      #else
      case .dictation: "Set up your microphone, shortcut, and history."
      #endif
      case .models: "Optional local models for speech and text cleanup."
      case .vocabulary: "Save spellings and corrections Fleck uses when you dictate."
      default: description
      }
    }

    var description: String {
      switch self {
      case .editing:
        "Choose how Fleck edits and organizes your notes."
      case .appearance:
        "Choose Fleck’s appearance mode, color theme, and window surfaces."
      case .shortcuts:
        "Set the keyboard shortcuts you use across Fleck."
      case .dictation:
        #if FLECK_APPLE_DICTATION_ONLY
        "Use the Notes toolbar to dictate with Apple’s on-device speech recognition."
        #else
        "Configure voice capture, microphones, experience, and history."
        #endif
      case .models:
        "Browse and manage optional local recognition and cleanup models."
      case .vocabulary:
        "Manage personal vocabulary and dictation corrections."
      case .agents:
        "Control which local agents can work with your Fleck workspace."
      case .about:
        "View Fleck’s product version, build identity, source, and candidate status."
      }
    }
  }

  enum DictationSettingsGroup: String, CaseIterable, Identifiable {
    case capture = "Capture"
    case experience = "Experience & history"
    case privacy = "Privacy"

    var id: Self { self }
  }

  struct SettingsShortcutRecordingState: Equatable {
    private(set) var action: Shortcut.Action?

    mutating func begin(_ action: Shortcut.Action) {
      self.action = action
    }

    mutating func cancel() {
      action = nil
    }

    mutating func transition(to section: SettingsSection) {
      if section != .shortcuts {
        cancel()
      }
    }
  }

  struct SettingsSectionHistory {
    enum Direction: Int {
      case back = -1
      case forward = 1
    }

    private var sections: [SettingsSection] = [.editing]
    private var position = 0

    var current: SettingsSection { sections[position] }

    mutating func visit(_ section: SettingsSection) {
      guard section != current else { return }
      sections.removeSubrange((position + 1)..<sections.endIndex)
      sections.append(section)
      position += 1
    }

    func canMove(_ direction: Direction) -> Bool {
      sections.indices.contains(position + direction.rawValue)
    }

    mutating func move(_ direction: Direction) -> SettingsSection? {
      guard canMove(direction) else { return nil }
      position += direction.rawValue
      return current
    }
  }

  enum SettingsSidebarGroup: String, CaseIterable, Hashable {
    case workspace = "Workspace"
    case voice = "Voice"
    case intelligence = "Intelligence"

    static let allCases: [Self] = [.workspace, .voice, .intelligence].filter { !$0.sections.isEmpty }

    var sections: [SettingsSection] {
      switch self {
      case .workspace: SettingsSection.fleckCases
      case .voice: SettingsSection.voiceAndWritingCases
      case .intelligence: SettingsSection.connectionCases
      }
    }
  }

  struct SettingsSectionSidebar: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckChromeAppearance) private var chromeAppearance
    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.dynamicTypeSize) private var typeSize
    @FleckReduceMotion private var reduceMotion
    @Binding var selection: SettingsSection
    @Binding var collapsedGroups: Set<SettingsSidebarGroup>
    @FocusState private var focusedGroup: SettingsSidebarGroup?
    @ObservedObject private var inputModality = SettingsSearchInputModality.shared
    @State private var hoveredSection: SettingsSection?
    private let focusSearch: () -> Void
    private let compactRows: Bool
    private var destinationSpacing: CGFloat { compactRows ? 2 : 5 }
    private var groupSpacing: CGFloat { compactRows ? 4 : 9 }
    static func rowHeight(font: FleckUIFont, size: DynamicTypeSize, compact: Bool) -> CGFloat {
      max(compact ? 28 : 34, font.lineHeight("Vocabulary", size: SettingsPaperStyle.scaled(13, for: size)) + 6)
    }
    static func headingHeight(font: FleckUIFont, size: DynamicTypeSize, compact: Bool) -> CGFloat {
      max(compact ? 28 : 35, font.lineHeight("Intelligence", size: SettingsPaperStyle.scaled(11, for: size)) + 6)
    }
    private var rowHeight: CGFloat { Self.rowHeight(font: uiFont, size: typeSize, compact: compactRows) }
    private var headingHeight: CGFloat { Self.headingHeight(font: uiFont, size: typeSize, compact: compactRows) }

    init(
      selection: Binding<SettingsSection>,
      collapsedGroups: Binding<Set<SettingsSidebarGroup>> = .constant([]),
      compactRows: Bool = false,
      focusSearch: @escaping () -> Void = {}
    ) {
      _selection = selection
      _collapsedGroups = collapsedGroups
      self.compactRows = compactRows
      self.focusSearch = focusSearch
    }

    var body: some View {
      if usesSolidShell {
        GeometryReader { geometry in
          sidebar(availableHeight: geometry.size.height)
        }
      } else {
        sidebar(availableHeight: 0)
      }
    }

    private var usesSolidShell: Bool {
      true
    }

    private func shellColor(_ dark: Color, _ fallback: FleckThemeColor) -> Color {
      SettingsPaperStyle.color(dark, fallback: fallback, theme: theme)
    }

    private func sidebar(availableHeight: CGFloat) -> some View {
      Group {
        if usesSolidShell {
          List(selection: paperListSelection) {
            sidebarRows(availableHeight: availableHeight)
          }
        } else {
          List(selection: $selection) {
            sidebarRows(availableHeight: availableHeight)
          }
        }
      }
      .listStyle(.sidebar)
      .scrollDisabled(true)
      .scrollContentBackground(.hidden)
      .background(Color.clear)
      .accessibilityLabel("Settings sections")
      .accessibilityIdentifier("settings-section-sidebar")
    }

    private var paperListSelection: Binding<SettingsSection?> {
      Binding(
        get: {
          collapsedGroups.contains { $0.sections.contains(selection) } ? nil : selection
        },
        set: { section in
          if let section { selection = section }
        }
      )
    }

    @ViewBuilder
    private func sidebarRows(availableHeight: CGFloat) -> some View {
      if usesSolidShell {
        ForEach(SettingsSidebarGroup.allCases, id: \.self) { group in
          disclosureRow(group)
            .background {
              if group == .workspace {
                SettingsSidebarSelectionConfigurator { reverse, outlineFocused, leaveSidebar in
                  focusAdjacentDisclosure(reverse: reverse, outlineFocused: outlineFocused,
                    leaveSidebar: leaveSidebar)
                }
              }
            }
          if !collapsedGroups.contains(group) {
            sectionRows(group.sections)
          }
        }
        let groups = SettingsSidebarGroup.allCases
        let destinationsHeight = groups.filter { !collapsedGroups.contains($0) }.reduce(rowHeight) {
          $0 + CGFloat($1.sections.count) * rowHeight
            + CGFloat($1.sections.count - 1) * destinationSpacing
        }
        let headingsHeight = CGFloat(groups.count) * headingHeight
          + CGFloat(groups.count - 1) * groupSpacing
        let extraSpace = availableHeight - destinationsHeight - headingsHeight - 9
        if extraSpace > 0 {
          Color.clear.frame(height: extraSpace)
            .listRowInsets(EdgeInsets())
            .selectionDisabled()
            .accessibilityHidden(true)
        }
        sectionRows(SettingsSection.informationCases)
      } else {
        Section {
          sectionRows(SettingsSection.fleckCases)
        } header: {
          Text("Fleck")
            .padding(.bottom, 4)
            .background(SettingsSearchProbe(identifier: "settings-fleck-sidebar-heading"))
            .background(SettingsSidebarSelectionConfigurator())
        }
        if !SettingsSection.voiceAndWritingCases.isEmpty {
          sectionGroup("Voice & Writing", sections: SettingsSection.voiceAndWritingCases)
        }
        sectionGroup("Connections", sections: SettingsSection.connectionCases)
        sectionGroup("Information", sections: SettingsSection.informationCases)
      }
    }

    private func sectionRows(_ sections: [SettingsSection]) -> some View {
      ForEach(sections) { section in
        if usesSolidShell {
          let isSelected = selection == section
          HStack(spacing: 10) {
            section.paperGlyph.foregroundStyle(isSelected
              ? shellColor(SettingsPaperStyle.glyph(theme), .selectionText)
              : SettingsPaperStyle.glyph(theme))
            Text(section.title)
              .font(uiFont.font(size: SettingsPaperStyle.scaled(13, for: typeSize),
                weight: isSelected ? .semibold : .regular))
              .background(SettingsSearchProbe(identifier: "settings-paper-navigation-title-\(section.rawValue)"))
          }
          .padding(.horizontal, 10)
          .frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .leading)
          .foregroundStyle(isSelected ? shellColor(.white, .selectionText)
            : shellColor(SettingsPaperStyle.section(theme), .textPrimary))
          .background(
            isSelected ? shellColor(SettingsPaperStyle.selected(theme), .selectionFill)
              : hoveredSection == section ? shellColor(SettingsPaperStyle.hovered(theme), .hoverFill) : .clear,
            in: RoundedRectangle(cornerRadius: 6))
          .contentShape(Rectangle())
          .onHover { hovered in
            if hovered {
              hoveredSection = section
            } else if hoveredSection == section {
              hoveredSection = nil
            }
          }
          .tag(section)
          .background(SettingsSearchProbe(identifier: "settings-sidebar-\(section.rawValue.lowercased())"))
          .padding(.top, section == sections.first ? 0 : destinationSpacing)
          .listRowInsets(EdgeInsets(top: 0, leading: -16, bottom: 0, trailing: -16))
          .listRowBackground(Color.clear)
        } else {
          Label(section.title, systemImage: section.systemImage)
            .tag(section)
            .foregroundStyle(selection == section ? theme.color(.selectionText) : .primary)
            .listRowBackground(
              RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(selection == section ? theme.color(.selectionFill) : Color.clear)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
            )
        }
      }
    }

    private func disclosureRow(_ group: SettingsSidebarGroup) -> some View {
      let expanded = !collapsedGroups.contains(group)
      let title = LocalizedStringKey(group.rawValue)
      return Button {
        toggle(group)
      } label: {
        HStack(spacing: 6) {
          Image(systemName: "chevron.right")
            .font(.system(size: 8, weight: .medium))
            .frame(width: 10, height: 10)
            .rotationEffect(.degrees(expanded ? 90 : 0))
            .accessibilityHidden(true)
          Text(title)
            .font(uiFont.font(size: SettingsPaperStyle.scaled(11, for: typeSize), weight: .semibold))
        }
        .foregroundStyle(shellColor(SettingsPaperStyle.groupLabel(theme), .caption))
        .padding(.leading, 7)
        .frame(maxWidth: .infinity, minHeight: headingHeight, alignment: .leading)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .focusable(interactions: .edit)
      .focused($focusedGroup, equals: group)
      .focusEffectDisabled()
      .overlay {
        RoundedRectangle(cornerRadius: 6)
          .strokeBorder(focusedGroup == group && inputModality.showsKeyboardFocusCue
            ? shellColor(SettingsPaperStyle.title(theme), .textPrimary) : .clear)
          .transaction { $0.animation = nil }
          .allowsHitTesting(false)
      }
      .onKeyPress(keys: [.space, .return], phases: .down) { press in
        guard press.modifiers.intersection([.command, .option, .control, .shift]).isEmpty else {
          return .ignored
        }
        toggle(group)
        return .handled
      }
      .selectionDisabled()
      .listRowInsets(EdgeInsets(top: 0, leading: -16, bottom: 0, trailing: -16))
      .listRowBackground(Color.clear)
      .background {
        SettingsSearchProbe(identifier: "settings-sidebar-disclosure-\(group.rawValue.lowercased())")
          .allowsHitTesting(false)
      }
      .accessibilityElement(children: .ignore)
      .accessibilityAddTraits(.isButton)
      .accessibilityLabel(Text(title))
      .accessibilityValue(expanded ? "Expanded" : "Collapsed")
      .accessibilityAction { toggle(group) }
      .accessibilityIdentifier("settings-sidebar-group-\(group.rawValue.lowercased())")
      .padding(.top, group == .workspace ? 0 : groupSpacing)
    }

    private func toggle(_ group: SettingsSidebarGroup) {
      withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
        if collapsedGroups.remove(group) == nil { collapsedGroups.insert(group) }
      }
    }

    private func focusAdjacentDisclosure(reverse: Bool, outlineFocused: Bool, leaveSidebar: () -> Bool) -> Bool {
      let groups = SettingsSidebarGroup.allCases
      guard let focusedGroup, let index = groups.firstIndex(of: focusedGroup) else {
        guard outlineFocused else { return false }
        focusedGroup = reverse ? groups.last : groups.first
        return true
      }
      let next = index + (reverse ? -1 : 1)
      if reverse && next < 0 {
        self.focusedGroup = nil
        focusSearch()
        return true
      }
      guard groups.indices.contains(next) else {
        guard leaveSidebar() else { return false }
        self.focusedGroup = nil
        return true
      }
      self.focusedGroup = groups[next]
      return true
    }

    @ViewBuilder
    private func sectionGroup(
      _ title: LocalizedStringKey,
      sections: [SettingsSection]
    ) -> some View {
      Section {
        sectionRows(sections)
      } header: {
        Text(title)
          .padding(.bottom, 4)
      }
    }
  }

  private enum SettingsRailItem: Hashable {
    case search
    case section(SettingsSection)
  }

  private struct SettingsIconRail: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    @ObservedObject private var inputModality = SettingsSearchInputModality.shared
    @Binding var selection: SettingsSection
    @FocusState.Binding var focusedItem: SettingsRailItem?
    let searchIsOpen: Bool
    let toggleSearch: () -> Void
    @State private var hoveredItem: SettingsRailItem?

    var body: some View {
      rail
      .frame(width: SettingsPaperStyle.railWidth)
      .frame(maxHeight: .infinity, alignment: .top)
      .accessibilityElement(children: .contain)
      .accessibilityLabel("Settings sections")
      .accessibilityIdentifier("settings-icon-rail")
    }

    private func shellColor(_ dark: Color, _ fallback: FleckThemeColor) -> Color {
      SettingsPaperStyle.color(dark, fallback: fallback, theme: theme)
    }

    private var rail: some View {
      VStack(spacing: 4) {
        button(.search, title: "Search settings", glyph: .search, selected: searchIsOpen) {
          toggleSearch()
        }
        separator
        sectionButtons(SettingsSection.fleckCases)
        if !SettingsSection.voiceAndWritingCases.isEmpty {
          separator
          sectionButtons(SettingsSection.voiceAndWritingCases)
        }
        separator
        sectionButtons(SettingsSection.connectionCases)
        Spacer(minLength: 6)
        sectionButtons(SettingsSection.informationCases)
      }
      .padding(.top, 16)
      .padding(.bottom, 18)
      .frame(width: SettingsPaperStyle.railWidth)
    }

    private var separator: some View {
      Rectangle().fill(shellColor(SettingsPaperStyle.seam(theme), .border))
        .frame(width: 22, height: 1)
        .padding(.vertical, 3)
        .accessibilityHidden(true)
    }

    private func sectionButtons(_ sections: [SettingsSection]) -> some View {
      ForEach(sections) { section in
        button(.section(section), title: section.title, glyph: section.paperGlyph,
          selected: section == selection) {
          selection = section
        }
      }
    }

    private func button(
      _ item: SettingsRailItem, title: String, glyph: SettingsPaperGlyph, selected: Bool,
      action: @escaping () -> Void
    ) -> some View {
      let focused = focusedItem == item && inputModality.showsKeyboardFocusCue
      let hovered = hoveredItem == item
      let shape = RoundedRectangle(cornerRadius: 7)
      let showsTooltip = (hovered || (focused && hoveredItem == nil)) && !searchIsOpen
      return Button(action: action) {
        glyph
          .frame(width: 34, height: 34)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .foregroundStyle(shellColor(SettingsPaperStyle.glyph(theme), .textSecondary))
      .background(shape.fill(selected ? shellColor(SettingsPaperStyle.selected(theme), .selectionFill)
        : hovered ? shellColor(SettingsPaperStyle.hovered(theme), .hoverFill) : .clear))
      .overlay {
        shape.strokeBorder(focused ? shellColor(SettingsPaperStyle.railFocus(theme), .focusRing) : .clear)
          .allowsHitTesting(false)
          .accessibilityHidden(true)
      }
      .background {
        if focused {
          SettingsSearchProbe(identifier: "settings-rail-focus")
        }
      }
      .focusable(interactions: .edit)
      .focused($focusedItem, equals: item)
      .focusEffectDisabled()
      .onKeyPress(keys: [.space, .return], phases: .down) { press in
        guard press.modifiers.intersection([.command, .option, .control, .shift]).isEmpty else {
          return .ignored
        }
        action()
        return .handled
      }
      .onHover { isHovered in
        if isHovered { hoveredItem = item }
        else if hovered { hoveredItem = nil }
      }
      .overlay(alignment: .leading) {
        if showsTooltip {
          Text(title)
            .font(.system(size: 12))
            .foregroundStyle(shellColor(SettingsPaperStyle.title(theme), .textPrimary))
            .padding(.horizontal, 9)
            .frame(height: 27)
            .fixedSize()
            .background(shellColor(SettingsPaperStyle.hovered(theme), .raised),
              in: RoundedRectangle(cornerRadius: 6))
            .overlay {
              RoundedRectangle(cornerRadius: 6)
                .strokeBorder(shellColor(SettingsPaperStyle.searchEdge(theme), .border))
            }
            .background(SettingsSearchProbe(identifier: "settings-rail-tooltip"))
            .offset(x: 54, y: -1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
      }
      .accessibilityLabel(title)
      .accessibilityAddTraits(selected ? .isSelected : [])
      .accessibilityIdentifier(item == .search
        ? "settings-rail-search" : "settings-rail-\(title.lowercased())")
    }
  }

  private struct SettingsSidebarSelectionConfigurator: NSViewRepresentable {
    var focusDisclosure: ((Bool, Bool, () -> Bool) -> Bool)? = nil

    func makeNSView(context: Context) -> SettingsSidebarSelectionView {
      let view = SettingsSidebarSelectionView()
      view.focusDisclosure = focusDisclosure
      return view
    }

    func updateNSView(_ view: SettingsSidebarSelectionView, context: Context) {
      view.focusDisclosure = focusDisclosure
      view.configureSelection()
    }

    static func dismantleNSView(_ view: SettingsSidebarSelectionView, coordinator: ()) {
      view.removeKeyMonitor()
    }
  }

  private final class SettingsSidebarSelectionView: NSView {
    var focusDisclosure: ((Bool, Bool, () -> Bool) -> Bool)? {
      didSet { if focusDisclosure == nil { removeKeyMonitor() } }
    }
    private var keyMonitor: Any?

    func removeKeyMonitor() {
      guard let keyMonitor else { return }
      NSEvent.removeMonitor(keyMonitor)
      self.keyMonitor = nil
    }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      if window == nil { removeKeyMonitor() }
      configureSelection()
    }

    func configureSelection() {
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        var ancestor = superview
        while let view = ancestor {
          if let outline = view as? NSOutlineView {
            outline.selectionHighlightStyle = .none
            if focusDisclosure != nil, keyMonitor == nil, window != nil {
              keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) {
                [weak self, weak outline] event in
                guard let self, let outline, let window, event.window === window,
                  event.keyCode == 48,
                  event.modifierFlags.intersection([.command, .option, .control]).isEmpty
                else { return event }
                let captured = focusDisclosure?(
                  event.modifierFlags.contains(.shift), window.firstResponder === outline
                ) {
                  guard let next = outline.nextValidKeyView, next !== outline,
                    !next.isDescendant(of: outline), next.window === window
                  else { return false }
                  let previous = window.firstResponder
                  DispatchQueue.main.async { [weak window, weak next, weak previous] in
                    guard let window, let next, window.isKeyWindow, next.window === window,
                      next.canBecomeKeyView,
                      window.firstResponder === previous || window.firstResponder === window
                    else { return }
                    window.makeFirstResponder(next)
                  }
                  return true
                } ?? false
                return captured ? nil : event
              }
            }
            return
          }
          ancestor = view.superview
        }
      }
    }
  }

  struct SettingsContainerOutline: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    let cornerRadius: CGFloat

    var body: some View {
      RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        .stroke(
          theme.increasedContrast || colorSchemeContrast == .increased
            ? theme.color(.border) : Color(nsColor: .separatorColor),
          lineWidth: 1
        )
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
  }

  extension View {
    func settingsPaperCard() -> some View {
      modifier(SettingsPaperCard())
    }
  }

  private struct SettingsPaperCard: ViewModifier {
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckChromeAppearance) private var chromeAppearance
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
      if SettingsPaperStyle.applies(theme: theme, chromeAppearance: chromeAppearance) {
        let shape = RoundedRectangle(cornerRadius: 9)
        content
          .background(SettingsPaperStyle.group(theme), in: shape)
          .overlay {
            shape.strokeBorder(theme.increasedContrast || contrast == .increased
              ? theme.color(.border) : SettingsPaperStyle.groupEdge(theme))
              .allowsHitTesting(false)
              .accessibilityHidden(true)
          }
      } else {
        content
      }
    }
  }

  struct SettingsPaperRowSeparator: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckChromeAppearance) private var chromeAppearance
    var preservesLayout = false

    var body: some View {
      if preservesLayout || SettingsPaperStyle.applies(theme: theme, chromeAppearance: chromeAppearance) {
        Rectangle()
          .fill(SettingsPaperStyle.color(SettingsPaperStyle.seam(theme), fallback: .border, theme: theme))
          .frame(height: 1)
          .frame(maxWidth: .infinity)
          .accessibilityHidden(true)
          .allowsHitTesting(false)
      }
    }
  }

  struct SettingsPaperSegmentPicker<Value: Hashable>: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorSchemeContrast) private var contrast
    @FleckReduceMotion private var reduceMotion
    @Environment(\.layoutDirection) private var layoutDirection
    @FocusState private var focusedOption: Value?

    let title: String
    @Binding var selection: Value
    let options: [(value: Value, title: String, width: CGFloat)]

    var body: some View {
      let track = RoundedRectangle(cornerRadius: 6)
      let highContrast = theme.increasedContrast || contrast == .increased
      let pointSize = SettingsPaperStyle.scaled(12, for: typeSize)
      let metrics = options.map { uiFont.textMetrics($0.title, size: pointSize) }
      let widths = options.indices.map {
        max(SettingsPaperStyle.scaled(options[$0].width, for: typeSize), metrics[$0].width + 12)
      }
      let selectedIndex = options.firstIndex(where: { $0.value == selection })
      let height = max(SettingsPaperStyle.scaled(22, for: typeSize),
        (metrics.map(\.height).max() ?? 0) + 4)
      return HStack(spacing: 1) {
        ForEach(options.indices, id: \.self) { index in
          let option = options[index]
          let selected = selection == option.value
          Button { selection = option.value } label: {
            Text(option.title)
              .font(uiFont.font(size: pointSize))
              .foregroundStyle(SettingsPaperStyle.color(
                selected ? SettingsPaperStyle.title(theme) : SettingsPaperStyle.section(theme),
                fallback: selected ? .selectionText : .textSecondary, theme: theme
              ))
              .lineLimit(2)
              .multilineTextAlignment(.center)
              .frame(width: widths[index], height: height)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .focused($focusedOption, equals: option.value)
          .focusEffectDisabled()
          .fleckNeutralControlOutline(isFocused: focusedOption == option.value, cornerRadius: 4)
          .accessibilityAddTraits(selected ? .isSelected : [])
        }
      }
      .background(alignment: .leading) {
        if let selectedIndex {
          let offset = widths.prefix(selectedIndex).reduce(0, +) + CGFloat(selectedIndex)
          RoundedRectangle(cornerRadius: 4)
            .fill(SettingsPaperStyle.color(
              Color(nsColor: NSColor(hex: "#4A4A4A")!), fallback: .selectionFill, theme: theme
            ))
            .frame(width: widths[selectedIndex], height: height)
            .offset(x: layoutDirection == .leftToRight ? offset : -offset)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: selection)
            .allowsHitTesting(false)
        }
      }
      .padding(.horizontal, 2)
      .padding(.vertical, 3)
      .background(SettingsPaperStyle.color(SettingsPaperStyle.window(theme), fallback: .window, theme: theme), in: track)
      .overlay {
        track.strokeBorder(highContrast ? theme.color(.border) : SettingsPaperStyle.color(
          Color(nsColor: NSColor(hex: "#484848")!), fallback: .border, theme: theme
        ))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
      }
      .onMoveCommand { direction in
        guard let focusedOption, let index = options.firstIndex(where: { $0.value == focusedOption })
        else { return }
        let next = direction == .left ? index - 1 : direction == .right ? index + 1 : index
        guard next != index, options.indices.contains(next) else { return }
        selection = options[next].value
        self.focusedOption = selection
      }
      .accessibilityElement(children: .contain)
      .accessibilityLabel(title)
      .accessibilityValue(options.first { $0.value == selection }?.title ?? "")
    }
  }

  struct SettingsSidebarSurface<Content: View>: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    @FleckReduceMotion private var reduceMotion
    private let hasGlassBackdrop: Bool
    private let content: Content

    init(hasGlassBackdrop: Bool = false, @ViewBuilder content: () -> Content) {
      self.hasGlassBackdrop = hasGlassBackdrop
      self.content = content()
    }

    var body: some View {
      content
        .padding(.horizontal, 12)
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
          SettingsPaperStyle.color(SettingsPaperStyle.chrome(theme), fallback: .sidebar, theme: theme)
            .opacity(hasGlassBackdrop ? 0 : 1)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: hasGlassBackdrop)
        }
        .accessibilityIdentifier("settings-sidebar-surface")
    }
  }

  private struct SettingsSidebarSurfaceProbe: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
      let view = NSView()
      view.setAccessibilityIdentifier("settings-sidebar-surface")
      return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
  }

  private struct SettingsPageHeaderProbe: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
      let view = NSView()
      view.setAccessibilityIdentifier("settings-page-header")
      return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
  }

  private struct SettingsTypographyProbe: NSViewRepresentable {
    let identifier: String

    func makeNSView(context: Context) -> NSView {
      let view = NSView()
      view.setAccessibilityElement(false)
      view.setAccessibilityIdentifier(identifier)
      return view
    }

    func updateNSView(_ view: NSView, context: Context) {
      view.setAccessibilityIdentifier(identifier)
    }
  }

  enum SettingsWindowChromeLayout {
    static let minimumTrafficLightInset: CGFloat = 14

    static func trafficLightTopInset(
      sidebarFrame: NSRect,
      searchFrame: NSRect,
      headingFrame: NSRect,
      buttonHeight: CGFloat
    ) -> CGFloat? {
      guard !searchFrame.isEmpty, !headingFrame.isEmpty, buttonHeight > 0,
        sidebarFrame.contains(searchFrame), sidebarFrame.contains(headingFrame),
        searchFrame.minY >= headingFrame.maxY
      else { return nil }
      let lowerGap = searchFrame.minY - headingFrame.maxY
      let buttonBottom = searchFrame.maxY + lowerGap
      let inset = sidebarFrame.maxY - buttonBottom - buttonHeight
      guard inset.isFinite, inset >= minimumTrafficLightInset else { return nil }
      return inset
    }
  }

  private struct SettingsWindowChromeConfigurator: NSViewRepresentable {
    let usesPaperChrome: Bool
    let recordsRailInput: Bool

    func makeNSView(context: Context) -> SettingsWindowChromeView {
      let view = SettingsWindowChromeView()
      view.usesPaperChrome = usesPaperChrome
      view.recordsRailInput = recordsRailInput
      return view
    }

    func updateNSView(_ view: SettingsWindowChromeView, context: Context) {
      view.usesPaperChrome = usesPaperChrome
      view.recordsRailInput = recordsRailInput
      view.scheduleTrafficLightAdjustment()
    }
  }

  private final class SettingsWindowChromeView: NSView {
    var usesPaperChrome = false
    var recordsRailInput = false
    private var railInputMonitor: Any?
    private var addedPaperStyleMask: NSWindow.StyleMask = []
    private var paperToolbar: NSToolbar?
    private var paperToolbarWasVisible = false
    private var adjustmentScheduled = false
    private var isApplyingChrome = false
    private var observedButtons: [NSButton] = []
    private var trafficLightTopInset = SettingsWindowChromeLayout.minimumTrafficLightInset

    deinit {
      NotificationCenter.default.removeObserver(self)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
      usesPaperChrome ? nil : super.hitTest(point)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
      if newWindow !== window {
        if let railInputMonitor {
          NSEvent.removeMonitor(railInputMonitor)
          self.railInputMonitor = nil
        }
        stopObservingTrafficLights()
        trafficLightTopInset = SettingsWindowChromeLayout.minimumTrafficLightInset
        addedPaperStyleMask = []
        paperToolbar = nil
      }
      super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      if window != nil, railInputMonitor == nil {
        railInputMonitor = NSEvent.addLocalMonitorForEvents(
          matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] event in
          MainActor.assumeIsolated {
            if let self, self.recordsRailInput, self.window?.windowNumber == event.windowNumber {
              SettingsSearchInputModality.shared.record(
                isKeyboardInput: event.type == .keyDown, windowNumber: event.windowNumber
              )
            }
          }
          return event
        }
      }
      applyChrome()
      scheduleTrafficLightAdjustment()
    }

    override func layout() {
      super.layout()
      scheduleTrafficLightAdjustment()
    }

    func scheduleTrafficLightAdjustment() {
      guard window != nil, !adjustmentScheduled else { return }
      adjustmentScheduled = true
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        defer { adjustmentScheduled = false }
        applyChrome()
      }
    }

    private func applyChrome() {
      guard let window, !isApplyingChrome else { return }
      isApplyingChrome = true
      defer { isApplyingChrome = false }
      if usesPaperChrome {
        if let toolbar = window.toolbar {
          if toolbar !== paperToolbar {
            paperToolbar = toolbar
            paperToolbarWasVisible = toolbar.isVisible
          }
          if toolbar.isVisible { toolbar.isVisible = false }
          window.toolbar = nil
        }
      } else if let toolbar = paperToolbar {
        paperToolbar = nil
        if window.toolbar == nil { window.toolbar = toolbar }
        if window.toolbar === toolbar, toolbar.isVisible != paperToolbarWasVisible {
          toolbar.isVisible = paperToolbarWasVisible
        }
      }
      var styleMask = window.styleMask
      styleMask.insert(.miniaturizable)
      if usesPaperChrome {
        let paperStyleMask: NSWindow.StyleMask = [.fullSizeContentView, .resizable]
        addedPaperStyleMask.formUnion(paperStyleMask.subtracting(styleMask))
        styleMask.formUnion(paperStyleMask)
      } else {
        styleMask.subtract(addedPaperStyleMask)
        addedPaperStyleMask = []
      }
      if styleMask != window.styleMask { window.styleMask = styleMask }
      if window.level != .normal { window.level = .normal }
      var collectionBehavior = window.collectionBehavior
      collectionBehavior.remove(.fullScreenPrimary)
      collectionBehavior.remove(.fullScreenAuxiliary)
      collectionBehavior.insert(.fullScreenNone)
      if collectionBehavior != window.collectionBehavior {
        window.collectionBehavior = collectionBehavior
      }
      if window.titleVisibility != .hidden { window.titleVisibility = .hidden }
      if window.titlebarSeparatorStyle != .none { window.titlebarSeparatorStyle = .none }
      if !window.titlebarAppearsTransparent { window.titlebarAppearsTransparent = true }
      if let minimize = window.standardWindowButton(.miniaturizeButton) {
        if minimize.isHidden { minimize.isHidden = false }
        if !minimize.isEnabled { minimize.isEnabled = true }
      }
      if let zoom = window.standardWindowButton(.zoomButton), zoom.isHidden == usesPaperChrome {
        zoom.isHidden = !usesPaperChrome
      }
      adjustTrafficLights()
    }

    private func adjustTrafficLights() {
      guard let window, let contentView = window.contentView else { return }

      if usesPaperChrome {
        guard let titleBar = settingsView(identifier: "settings-paper-titlebar", in: contentView)
        else { return }
        let titleFrame = titleBar.convert(titleBar.bounds, to: nil)
        let buttons = zip(
          [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton],
          [CGFloat(24), 44, 64]
        ).compactMap { type, center in
          window.standardWindowButton(type).map { (button: $0, center: center) }
        }
        observeTrafficLights(buttons.map(\.button))
        for (button, center) in buttons {
          let frame = button.convert(button.bounds, to: nil)
          let target = CGPoint(x: titleFrame.minX + center,
            y: titleFrame.maxY - SettingsPaperStyle.titleBarCenter)
          moveTrafficLight(button, frame: frame, by: CGSize(width: target.x - frame.midX,
            height: target.y - frame.midY))
        }
        return
      }

      let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton]
        .compactMap { window.standardWindowButton($0) }
      guard !buttons.isEmpty else { return }
      observeTrafficLights(buttons)

      let buttonFrames = buttons.map { $0.convert($0.bounds, to: nil) }
      guard let buttonHeight = buttonFrames.map(\.height).max() else { return }
      guard let sidebarSurface = settingsView(identifier: "settings-sidebar-surface", in: contentView)
      else { return }
      let sidebarFrame = sidebarSurface.convert(sidebarSurface.bounds, to: nil)
      if let searchField = settingsView(identifier: "settings-search-field", in: contentView)
        as? NSSearchField,
        let heading = settingsView(identifier: "settings-fleck-sidebar-heading", in: contentView),
        heading.visibleRect.contains(heading.bounds)
      {
        let searchFrame = searchField.convert(searchField.bounds, to: nil)
        let headingFrame = heading.convert(heading.bounds, to: nil)
        var ancestor: NSView? = heading
        while let view = ancestor, !(view is NSOutlineView) {
          ancestor = view.superview
        }
        if let outline = ancestor as? NSOutlineView,
          outline.visibleRect.minY <= outline.bounds.minY,
          let inset = SettingsWindowChromeLayout.trafficLightTopInset(
            sidebarFrame: sidebarFrame,
            searchFrame: searchFrame,
            headingFrame: headingFrame,
            buttonHeight: buttonHeight
          )
        {
          trafficLightTopInset = inset
        }
      }
      let targetMinX = sidebarFrame.minX + 14
      let targetMaxY = sidebarFrame.maxY - trafficLightTopInset
      guard let currentMinX = buttonFrames.map(\.minX).min() else { return }
      guard let currentMaxY = buttonFrames.map(\.maxY).max() else { return }
      let offset = CGSize(width: targetMinX - currentMinX, height: targetMaxY - currentMaxY)
      for (button, buttonFrame) in zip(buttons, buttonFrames) {
        moveTrafficLight(button, frame: buttonFrame, by: offset)
      }
    }

    private func moveTrafficLight(_ button: NSButton, frame: NSRect, by offset: CGSize) {
      guard let window, let superview = button.superview else { return }
      let halfPixel = 0.5 / window.backingScaleFactor
      guard abs(offset.width) > halfPixel || abs(offset.height) > halfPixel else { return }
      let target = frame.offsetBy(dx: offset.width, dy: offset.height)
      button.setFrameOrigin(superview.convert(target, from: nil).origin)
    }

    private func observeTrafficLights(_ buttons: [NSButton]) {
      let alreadyObserving = observedButtons.count == buttons.count
        && zip(observedButtons, buttons).allSatisfy { $0.0 === $0.1 }
      guard !alreadyObserving else { return }
      stopObservingTrafficLights()
      observedButtons = buttons
      for button in buttons {
        button.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(
          self,
          selector: #selector(trafficLightFrameDidChange),
          name: NSView.frameDidChangeNotification,
          object: button
        )
      }
    }

    private func stopObservingTrafficLights() {
      NotificationCenter.default.removeObserver(
        self,
        name: NSView.frameDidChangeNotification,
        object: nil
      )
      observedButtons = []
    }

    @objc private func trafficLightFrameDidChange() {
      guard !isApplyingChrome else { return }
      scheduleTrafficLightAdjustment()
    }

    private func settingsView(identifier: String, in view: NSView) -> NSView? {
      if ((view as? SettingsSearchProbe.ProbeView)?.probeIdentifier
        ?? view.accessibilityIdentifier()) == identifier {
        return view
      }
      for subview in view.subviews {
        if let surface = settingsView(identifier: identifier, in: subview) {
          return surface
        }
      }
      return nil
    }
  }

  struct SettingsPageHeader: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckChromeAppearance) private var chromeAppearance
    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .title2) private var generalTitleSize = 20
    @ScaledMetric(relativeTo: .callout) private var descriptionSize = 13
    let section: SettingsSection
    let searchRequest: SettingsSearchRequest?
    let title: String?
    let description: String?
    let titleAccessibilityIdentifier: String?
    let searchAnchorEnabled: Bool
    let accessory: AnyView?
    let titleColor: Color?
    let descriptionColor: Color?

    init(
      section: SettingsSection,
      title: String? = nil,
      description: String? = nil,
      titleAccessibilityIdentifier: String? = nil,
      searchAnchorEnabled: Bool = true,
      searchRequest: SettingsSearchRequest?,
      accessory: AnyView? = nil,
      titleColor: Color? = nil,
      descriptionColor: Color? = nil
    ) {
      self.section = section
      self.title = title
      self.description = description
      self.titleAccessibilityIdentifier = titleAccessibilityIdentifier
      self.searchAnchorEnabled = searchAnchorEnabled
      self.searchRequest = searchRequest
      self.accessory = accessory
      self.titleColor = titleColor
      self.descriptionColor = descriptionColor
    }

    @ViewBuilder
    var body: some View {
      let description = description ?? (usesPaperLayout ? section.darkSolidDescription : nil)
      let titleStack = VStack(alignment: .leading, spacing: usesPaperLayout ? 6 : 4) {
        headerTitle
        if section != .editing || darkSolid {
          Text(description ?? section.description)
            .font(usesPaperReferenceTypeface
              ? SettingsPaperStyle.referenceFont(uiFont, size: descriptionSize)
              : usesPaperLayout ? uiFont.font(size: descriptionSize) : uiFont.font(.callout))
            .foregroundStyle(
              descriptionColor.map(AnyShapeStyle.init)
                ?? (darkSolid
                  ? AnyShapeStyle(SettingsPaperStyle.secondary(theme))
                  : AnyShapeStyle(theme.color(.textSecondary)))
            )
            .fixedSize(horizontal: false, vertical: true)
            .frame(minHeight: usesPaperLayout
              ? SettingsPaperStyle.scaled(section == .about || usesPaperReferenceTypeface ? 18 : 16, for: typeSize)
              : nil, alignment: .leading)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      HStack(alignment: .top, spacing: 12) {
        if searchAnchorEnabled {
          titleStack.accessibilityElement(children: .contain)
            .settingsSearchAnchor(.section(section), request: searchRequest)
        } else {
          titleStack
        }
        if let accessory, !(darkSolid && section == .dictation) { accessory }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var darkSolid: Bool {
      SettingsPaperStyle.applies(theme: theme, chromeAppearance: chromeAppearance)
    }

    private var usesPaperLayout: Bool {
      darkSolid || section == .appearance || section == .agents
    }

    private var usesPaperReferenceTypeface: Bool {
      (darkSolid || section == .agents) && searchAnchorEnabled
        && (section == .agents || section == .models)
    }

    @ViewBuilder
    private var headerTitle: some View {
      let title = darkSolid && section == .vocabulary ? section.title : title
      let titleText = Text(title ?? section.title)
      let font = section == .editing || usesPaperLayout
        ? uiFont.font(size: generalTitleSize, weight: .semibold)
        : uiFont.font(.title2, weight: .semibold)
      let titleView = titleText.font(usesPaperReferenceTypeface && section != .models
        ? SettingsPaperStyle.referenceFont(uiFont, size: generalTitleSize, weight: .semibold)
        : font)
        .foregroundStyle(
          titleColor.map(AnyShapeStyle.init)
            ?? (darkSolid
              ? AnyShapeStyle(SettingsPaperStyle.title(theme))
              : AnyShapeStyle(.primary))
        )
        .frame(minHeight: usesPaperLayout ? SettingsPaperStyle.scaled(25, for: typeSize) : nil,
          alignment: .leading)
        .background(SettingsPageHeaderProbe())
        .background(SettingsSearchProbe(identifier: "settings-page-\(section.rawValue.lowercased())"))
      if let titleAccessibilityIdentifier {
        titleView.accessibilityIdentifier(titleAccessibilityIdentifier)
      } else {
        titleView
      }
    }
  }

  struct SettingsSectionCard<Content: View>: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    private let title: String
    private let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
      self.title = title
      self.content = content()
    }

    var body: some View {
      VStack(alignment: .leading, spacing: 8) {
        Text(title)
          .fleckUIFont(.headline)

        VStack(alignment: .leading, spacing: 12) {
          content
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
          let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
          shape.fill(theme.color(.card))
            .overlay { SettingsContainerOutline(cornerRadius: 12) }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  struct SettingsPreferenceRow<Accessory: View>: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckChromeAppearance) private var chromeAppearance
    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var titleSize = 13
    @ScaledMetric(relativeTo: .callout) private var detailSize = 12
    private let title: String
    private let detail: String
    private let preservesLayout: Bool
    private let detailLineLimit: Int?
    private let accessory: Accessory

    init(
      _ title: String,
      detail: String,
      preservesLayout: Bool = false,
      detailLineLimit: Int? = nil,
      @ViewBuilder accessory: () -> Accessory
    ) {
      self.title = title
      self.detail = detail
      self.preservesLayout = preservesLayout
      self.detailLineLimit = detailLineLimit
      self.accessory = accessory()
    }

    var body: some View {
      let darkSolid = SettingsPaperStyle.applies(theme: theme, chromeAppearance: chromeAppearance)
      let usesPaperLayout = preservesLayout || darkSolid
      let layout = usesPaperLayout && dynamicTypeSize.isAccessibilitySize
        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
        : AnyLayout(HStackLayout(alignment: usesPaperLayout ? .center : .top, spacing: 16))
      return layout {
        VStack(alignment: .leading, spacing: usesPaperLayout ? 4 : 3) {
          Text(title)
            .font(usesPaperLayout ? uiFont.font(size: titleSize) : uiFont.font(.body, weight: .semibold))
            .foregroundStyle(darkSolid ? AnyShapeStyle(SettingsPaperStyle.title(theme)) : AnyShapeStyle(.primary))
          if !detail.isEmpty {
            Text(detail)
              .font(usesPaperLayout ? uiFont.font(size: detailSize) : uiFont.font(.caption))
              .foregroundStyle(darkSolid ? SettingsPaperStyle.secondary(theme) : theme.color(.caption))
              .lineLimit(detailLineLimit)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        accessory
          .controlSize(.small)
      }
      .padding(.horizontal, usesPaperLayout ? 16 : 14)
      .padding(.vertical, 12)
      .frame(maxWidth: .infinity, minHeight: usesPaperLayout ? (detail.isEmpty ? 56 : 60) : nil,
        alignment: .leading)
      .background {
        if !usesPaperLayout {
          let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
          shape.fill(theme.color(.raised))
            .overlay { SettingsContainerOutline(cornerRadius: 14) }
        }
      }
      .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
  }

  private enum SettingsToggleRowStyle {
    case standard
    case general
  }

  private struct SettingsToggleRow: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckChromeAppearance) private var chromeAppearance
    @Environment(\.fleckUIFont) private var uiFont
    @ScaledMetric(relativeTo: .body) private var generalTitleSize = 13
    @ScaledMetric(relativeTo: .callout) private var generalDetailSize = 12
    let title: String
    let detail: String
    @Binding var isOn: Bool
    var style = SettingsToggleRowStyle.standard
    var preservesLayout = false
  var tint: Color? = nil

    private var darkSolid: Bool {
      SettingsPaperStyle.applies(theme: theme, chromeAppearance: chromeAppearance)
    }

    @ViewBuilder
    var body: some View {
      Group {
        if style == .general {
          content
            .padding(.horizontal, darkSolid ? 16 : 14)
            .padding(.vertical, darkSolid ? 13 : 14)
            .frame(minHeight: 64, alignment: .leading)
        } else {
          SettingsPreferenceRow(title, detail: detail, preservesLayout: preservesLayout) {
            settingsToggle
          }
        }
      }
    }

    private var content: some View {
      HStack(alignment: darkSolid ? .center : .top, spacing: darkSolid ? 20 : 16) {
        VStack(alignment: .leading, spacing: 3) {
          Text(title)
            .font(uiFont.font(size: generalTitleSize, weight: darkSolid ? .medium : .regular))
            .background(
              SettingsTypographyProbe(identifier: "settings-general-title-\(title)")
            )
          Text(detail)
            .font(uiFont.font(size: generalDetailSize))
            .foregroundStyle(darkSolid ? SettingsPaperStyle.secondary(theme) : theme.color(.textSecondary))
            .fixedSize(horizontal: false, vertical: true)
            .background(
              SettingsTypographyProbe(identifier: "settings-general-detail-\(title)")
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        settingsToggle
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var settingsToggle: some View {
      if SettingsPaperStyle.isMonochrome(theme) {
        baseToggle.tint(SettingsPaperStyle.switchTint(theme))
      } else if let tint {
        baseToggle.tint(tint)
      } else {
        baseToggle
      }
    }

    private var baseToggle: some View {
      Toggle(isOn: $isOn) { EmptyView() }
        .labelsHidden()
        .toggleStyle(.switch)
        .controlSize(.small)
        .accessibilityLabel(title)
        .accessibilityHint(detail)
        .accessibilityIdentifier(title)
    }
  }

  struct AgentUpdateBannerPreference: View {
    @EnvironmentObject private var appState: AppState
    var inGeneral = false
    var tint: Color?

    var body: some View {
      SettingsToggleRow(
        title: "Show agent update banners",
        detail: "Show banners for future agent changes. Agent Activity stays available when banners are off.",
        isOn: Binding(
          get: { appState.preferences.showAgentUpdateBanners },
          set: { enabled in appState.updatePreferences { $0.showAgentUpdateBanners = enabled } }
        ),
        style: inGeneral ? .general : .standard,
        tint: tint
      )
    }
  }

  struct GeneralSettingsGroup<Content: View>: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckChromeAppearance) private var chromeAppearance
    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .callout) private var titleSize = 12
    let title: String
    let content: Content
    private let preservesLayout: Bool
    private let usesLightGlassPaint: Bool

    init(
      _ title: String, preservesLayout: Bool = false, usesLightGlassPaint: Bool = false,
      @ViewBuilder content: () -> Content
    ) {
      self.title = title
      self.preservesLayout = preservesLayout
      self.usesLightGlassPaint = usesLightGlassPaint
      self.content = content()
    }

    var body: some View {
      let darkSolid = SettingsPaperStyle.applies(theme: theme, chromeAppearance: chromeAppearance)
      let usesPaperLayout = preservesLayout || darkSolid
      return VStack(alignment: .leading, spacing: usesPaperLayout ? 9 : 8) {
        Text(title)
          .font(uiFont.font(size: titleSize, weight: usesPaperLayout ? .semibold : .medium))
          .foregroundStyle(darkSolid
            ? AnyShapeStyle(SettingsPaperStyle.section(theme)) : AnyShapeStyle(.primary))
          .frame(minHeight: usesPaperLayout ? SettingsPaperStyle.scaled(16, for: typeSize) : nil,
            alignment: .leading)
          .background(
            SettingsTypographyProbe(identifier: "settings-general-section-\(title)")
          )
        VStack(alignment: .leading, spacing: 0) {
          content
        }
        .background {
          let shape = RoundedRectangle(cornerRadius: usesPaperLayout ? 9 : 10)
          shape.fill(darkSolid ? SettingsPaperStyle.group(theme) : theme.color(.card))
            .overlay {
              if (darkSolid || usesLightGlassPaint) && !theme.increasedContrast {
                shape.strokeBorder(
                  usesLightGlassPaint ? Color(nsColor: NSColor(hex: "#D2D5D9")!)
                    : SettingsPaperStyle.groupEdge(theme),
                  lineWidth: 1
                )
                  .allowsHitTesting(false)
              } else {
                SettingsContainerOutline(cornerRadius: usesPaperLayout ? 9 : 10)
              }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: usesPaperLayout ? 9 : 10))
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  struct SettingsPaneRows<Content: View>: View {
    let title: String
    let darkSolid: Bool
    var showsDefaultTitle = true
    @ViewBuilder let content: () -> Content

    var body: some View {
      if darkSolid {
        GeneralSettingsGroup(title, preservesLayout: true, content: content)
      } else {
        VStack(alignment: .leading, spacing: 12) {
          if showsDefaultTitle { Text(title).fleckUIFont(.headline) }
          content()
        }
      }
    }
  }

  enum MenuPanelSettingsSizePolicy {
    static func range(
      minimum: Double,
      storedValue: Double,
      usableDisplayDimensions: [CGFloat]
    ) -> ClosedRange<Double> {
      let displayMaximum = usableDisplayDimensions
        .filter { $0.isFinite && $0 > 0 }
        .map(Double.init)
        .max() ?? minimum
      let storedMaximum = storedValue.isFinite ? storedValue : minimum
      return minimum...max(minimum, max(storedMaximum, displayMaximum))
    }

    static func label(for value: Double) -> String {
      let number = value < 1_000_000
        ? value.formatted(.number.precision(.fractionLength(0...2)))
        : value.formatted(.number.notation(.scientific).precision(.significantDigits(4)))
      return "\(number) pt"
    }
  }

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
      Slider(value: stepped, in: 0.55...1, step: 0.01) {
        Text("Glass opacity")
      }
      .modifier(SettingsAppearanceSliderTrack(
        value: stepped, range: 0.55...1, usesPaperStyle: usesPaperTrack
      ))
      .accessibilityLabel("Glass opacity")
      .accessibilityValue(value.formatted(.percent.precision(.fractionLength(0))
        .rounded(rule: .toNearestOrAwayFromZero)))
    }
  }

  private struct NotesBackgroundSliderControl: View {
    @EnvironmentObject private var appState: AppState
    let title: String
    let keyPath: WritableKeyPath<NotesBackgroundStyle, Double>
    @ObservedObject var preview: NotesBackgroundPreview

    var body: some View {
      let committed = NotesBackgroundStyle(preferences: appState.preferences)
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
        Slider(value: value, in: 0...1, step: 0.01) { Text(title) }
        .modifier(SettingsAppearanceSliderTrack(value: value, range: 0...1, usesPaperStyle: true))
        SettingsNumericValue(label: title, value: value, range: 0...1, percent: true, wholePercent: true)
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
                if isFocused || isHighContrast {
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

  struct SettingsColorThemePicker: View {
    @Binding var selection: FleckColorTheme
    let appearance: FleckThemeAppearance

    var body: some View {
      Picker("Color theme", selection: $selection) {
        ForEach(FleckColorTheme.allCases) { theme in
          Label {
            Text(theme.title)
          } icon: {
            Image(nsImage: Self.previewImage(for: theme, appearance: appearance))
              .renderingMode(.original)
          }
          .tag(theme)
        }
      }
      .labelsHidden()
      .pickerStyle(.menu)
    }

    static func previewImage(
      for theme: FleckColorTheme,
      appearance: FleckThemeAppearance
    ) -> NSImage {
      previewImage(palette: FleckThemePalette.resolve(family: theme, appearance: appearance))
    }

    static func previewImage(palette: FleckThemePalette) -> NSImage {
      let size = NSSize(width: 15, height: 15)
      let image = NSImage(size: size)

      for scale in [1, 2] {
        let representation = NSBitmapImageRep(
          bitmapDataPlanes: nil,
          pixelsWide: Int(size.width) * scale,
          pixelsHigh: Int(size.height) * scale,
          bitsPerSample: 8,
          samplesPerPixel: 4,
          hasAlpha: true,
          isPlanar: false,
          colorSpaceName: .deviceRGB,
          bytesPerRow: 0,
          bitsPerPixel: 0
        )!
        representation.size = size
        let context = NSGraphicsContext(bitmapImageRep: representation)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        context.cgContext.clear(NSRect(origin: .zero, size: size))

        func draw(
          _ rect: NSRect,
          radius: CGFloat,
          fill: FleckThemeColor,
          stroke: FleckThemeColor? = nil
        ) {
          let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
          NSColor(hex: palette[fill])!.setFill()
          path.fill()
          if let stroke {
            NSColor(hex: palette[stroke])!.setStroke()
            path.lineWidth = 0.75
            path.stroke()
          }
        }

        draw(
          NSRect(x: 0.4, y: 0.4, width: 14.2, height: 14.2),
          radius: 3,
          fill: .window,
          stroke: .border
        )
        draw(
          NSRect(x: 1.8, y: 1.8, width: 11.4, height: 11.4),
          radius: 2,
          fill: .card,
          stroke: .border
        )
        draw(
          NSRect(x: 3.4, y: 10.4, width: 5.8, height: 0.9),
          radius: 0.45,
          fill: .textPrimary
        )
        draw(
          NSRect(x: 3.4, y: 7.4, width: 8.2, height: 2.0),
          radius: 0.8,
          fill: .accent
        )
        draw(
          NSRect(x: 4.0, y: 8.05, width: 3.1, height: 0.7),
          radius: 0.35,
          fill: .accentText
        )
        draw(
          NSRect(x: 3.4, y: 4.2, width: 8.2, height: 2.0),
          radius: 0.8,
          fill: .selectionFill
        )
        draw(
          NSRect(x: 4.0, y: 4.85, width: 3.1, height: 0.7),
          radius: 0.35,
          fill: .selectionText
        )

        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        image.addRepresentation(representation)
      }

      image.isTemplate = false
      return image
    }
  }

  enum NotesSolidThemeChoice: Hashable {
    case standard(FleckColorTheme)
    case notes(FleckNotesSolidTheme)

    static let all = FleckColorTheme.allCases.map(Self.standard)
      + FleckNotesSolidTheme.allCases.map(Self.notes)

    init(preferences: AppPreferences) {
      self = preferences.notesSolidTheme.map(Self.notes) ?? .standard(preferences.colorTheme)
    }

    func select(in preferences: inout AppPreferences) {
      switch self {
      case .standard(let theme):
        preferences.colorTheme = theme
        preferences.notesSolidTheme = nil
      case .notes(let theme):
        preferences.notesSolidTheme = theme
      }
    }

    var title: String {
      switch self {
      case .standard(let theme): theme.title
      case .notes(let theme): theme.title
      }
    }

    var identifier: String {
      switch self {
      case .standard(let theme): theme.rawValue
      case .notes(let theme): theme.rawValue
      }
    }

    func previewPalette(theme: FleckThemeSnapshot) -> FleckThemePalette {
      switch self {
      case .standard(let family):
        FleckThemePalette.resolve(family: family, appearance: theme.appearance)
      case .notes(let family):
        NotesSolidPaint.resolve(family: family.rawValue, appearance: theme.appearance)?
          .apply(to: theme).palette ?? theme.palette
      }
    }
  }

  struct SettingsPaperPaletteGrid: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.fleckUIFont) private var uiFont
    @Binding var selection: NotesSolidThemeChoice
    let theme: FleckThemeSnapshot

    private var captionSize: CGFloat { SettingsPaperStyle.scaled(12, for: dynamicTypeSize) }
    private var captionHeight: CGFloat { SettingsPaperStyle.scaled(16, for: dynamicTypeSize) }
    private static let headingColor = Color(nsColor: NSColor(hex: "#E9E9E7")!)
    private static let captionColor = Color(nsColor: NSColor(hex: "#E4E4E0")!)
    private static let selectedEdge = Color(nsColor: NSColor(hex: "#E1E1DC")!)
    private static let idleEdge = Color(nsColor: NSColor(hex: "#505050")!)
    private static let paperChoices: [NotesSolidThemeChoice] = {
      var choices = NotesSolidThemeChoice.all
      if let night = choices.firstIndex(of: .notes(.evernight)),
        let forest = choices.firstIndex(of: .notes(.everforest))
      {
        choices.swapAt(night, forest)
      }
      return choices
    }()

    var body: some View {
      VStack(alignment: .leading, spacing: 8) {
        VStack(alignment: .leading, spacing: 3) {
          Text("Color theme")
            .font(uiFont.font(size: SettingsPaperStyle.scaled(13, for: dynamicTypeSize),
              weight: .semibold))
            .foregroundStyle(SettingsPaperStyle.color(Self.headingColor, fallback: .textPrimary, theme: theme))
            .frame(minHeight: captionHeight, alignment: .leading)
            .accessibilityLabel("Color theme")
          Text("\(selection.title) is selected.")
            .font(uiFont.font(size: captionSize))
            .foregroundStyle(SettingsPaperStyle.color(SettingsPaperStyle.secondary(theme),
              fallback: .textSecondary, theme: theme))
            .frame(minHeight: captionHeight, alignment: .leading)
        }
        LazyVGrid(
          columns: [GridItem(.adaptive(minimum: dynamicTypeSize.isAccessibilitySize ? 180 : 126),
            spacing: 12)],
          alignment: .leading, spacing: 8
        ) {
          ForEach(Self.paperChoices, id: \.self) { family in
            let isSelected = family == selection
            let tile = VStack(alignment: .leading, spacing: 6) {
              preview(family, selected: isSelected)
              HStack(spacing: 4) {
                Text(family.title)
                  .font(uiFont.font(size: captionSize, weight: isSelected ? .semibold : .regular))
                  .background(SettingsSearchProbe(identifier: "settings-paper-palette-title-\(family.identifier)"))
                Spacer(minLength: 0)
                if isSelected {
                  Image(systemName: "checkmark")
                    .font(.system(size: SettingsPaperStyle.scaled(9, for: dynamicTypeSize)))
                    .accessibilityHidden(true)
                }
              }
              .foregroundStyle(SettingsPaperStyle.color(Self.captionColor,
                fallback: .textPrimary, theme: theme))
              .frame(minHeight: captionHeight, alignment: .leading)
            }
            Button { selection = family } label: { tile }
              .buttonStyle(.plain)
              .contentShape(Rectangle())
              .accessibilityLabel(family.title)
              .accessibilityAddTraits(isSelected ? .isSelected : [])
              .accessibilityIdentifier("settings-palette-\(family.identifier)")
          }
        }
        .frame(maxWidth: SettingsPaperStyle.paneWidth, alignment: .leading)
      }
      .accessibilityElement(children: .contain)
      .accessibilityLabel("Color theme")
    }

    private func preview(_ family: NotesSolidThemeChoice, selected: Bool) -> some View {
      let palette = family.previewPalette(theme: theme)
      let shape = RoundedRectangle(cornerRadius: 7)
      func color(_ key: FleckThemeColor) -> Color {
        Color(nsColor: NSColor(hex: palette[key])!)
      }
      return HStack(alignment: .top, spacing: 7) {
        RoundedRectangle(cornerRadius: 3)
          .fill(color(.sidebar))
          .frame(width: 21, height: 44)
        VStack(alignment: .leading, spacing: 5) {
          Capsule().fill(color(.textPrimary)).frame(width: 36, height: 3)
          Capsule().fill(color(.textSecondary)).frame(width: 57, height: 2)
          RoundedRectangle(cornerRadius: 4)
            .fill(color(.card))
            .overlay {
              RoundedRectangle(cornerRadius: 4)
                .strokeBorder(color(.border))
            }
            .overlay(alignment: .topTrailing) {
              Circle().fill(color(.accent)).frame(width: 8, height: 8).padding(6)
            }
            .frame(height: 26)
        }
        .frame(maxWidth: 90, alignment: .leading)
        Spacer(minLength: 0)
      }
      .padding(8)
      .frame(height: 60)
      .background(color(.window), in: shape)
      .overlay {
        shape.strokeBorder(selected
          ? SettingsPaperStyle.color(Self.selectedEdge, fallback: .focusRing, theme: theme)
          : SettingsPaperStyle.color(Self.idleEdge, fallback: .border, theme: theme),
          lineWidth: selected ? 2 : 1)
      }
      .accessibilityHidden(true)
    }
  }

  private struct SettingsTitlebarDragSurface: NSViewRepresentable {
    var excludedRect: NSRect

    func makeNSView(context: Context) -> SettingsTitlebarDragView {
      let view = SettingsTitlebarDragView()
      view.setAccessibilityElement(false)
      view.setAccessibilityIdentifier("settings-paper-titlebar-drag")
      return view
    }

    func updateNSView(_ view: SettingsTitlebarDragView, context: Context) {
      view.excludedRect = excludedRect
    }
  }

  private final class SettingsTitlebarDragView: NSView {
    var excludedRect: NSRect = .null

    override var isFlipped: Bool { true }

    override var mouseDownCanMoveWindow: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
      guard let window else { return nil }
      let local = convert(point, from: superview)
      guard bounds.contains(local), !excludedRect.contains(local) else { return nil }
      let contentTop = convert(NSPoint(x: 0, y: window.contentLayoutRect.maxY), from: nil).y
      return local.y >= contentTop ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
      guard event.clickCount <= 1 else {
        super.mouseDown(with: event)
        return
      }
      window?.performDrag(with: event)
    }
  }

  struct SettingsView: View {
    private enum PaperToolbarItem: Hashable {
      case sidebar, back, forward
    }

    @EnvironmentObject private var appState: AppState
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.dynamicTypeSize) private var typeSize
    @FleckReduceMotion private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    #if DEBUG
    @Environment(\.settingsReadinessReturnObservationSource)
      private var readinessReturnObservationSource: AnyObject?
    #endif
    @ObservedObject var runtime: SettingsNavigationRuntime
    @ObservedObject private var usageAnalytics: UsageAnalytics
    #if !FLECK_APPLE_DICTATION_ONLY
    @ObservedObject private var personalDictionarySettingsViewModel:
      PersonalDictionarySettingsViewModel
    @ObservedObject private var historyController: DictationHistoryController
    private let openSystemSettingsAction: @MainActor (DictationSystemSettingsAction) -> Void
    #endif
    private let buildIdentity: BuildIdentity
    private let updateController: AppUpdateController?
    @State private var sectionHistory = SettingsSectionHistory()
    @State private var consecutiveBackSteps = 0
    @State private var collapsedSidebarGroups: Set<SettingsSidebarGroup> = []
    @State private var showsHistoryClearConfirmation = false
    @State private var recoveryActions: [DictationSystemSettingsAction] = []
    @State private var microphones: [DictationMicrophoneOption] = []
    @State private var recordingSelection = SettingsShortcutRecordingState()
    @State private var isSettingsSearchFieldFocused = false
    @State private var searchQuery = ""
    @State private var isReadinessPopoverPresented = false
    @State private var isDictationPrivacyExpanded = false
    @State private var showsAgentPrivacy = false
    @State private var readinessKeyboardReturnRequest: SettingsKeyboardFocusReturnRequest?
    @StateObject private var readinessReturnAttachment = SettingsKeyboardFocusReturnAttachment()
    @State private var searchFocusRequest: UUID?
    @State private var highlightedSearchTarget: SettingsSearchTarget?
    @State private var searchRequest: SettingsSearchRequest?
    @State private var vocabularyPageScrollRequestID: UUID?
    @State private var isUIFontPickerPresented = false
    @State private var uiFontPickerIsSearching = false
    @State private var isNotesGlassBackgroundImporterPresented = false
    @State private var notesGlassBackgroundError: String?
    @State private var notesBackgroundCropRequest: NotesBackgroundCropRequest?
    @State private var shortcutConflictAction: Shortcut.Action?
    @State private var prefersIconRail = false
    @State private var sidebarHeight: CGFloat?
    @State private var isRailSearchPresented = false
    @State private var paperToolbarHitRect: NSRect = .null
    @FocusState private var railFocus: SettingsRailItem?
    @FocusState private var paperToolbarFocus: PaperToolbarItem?

    private var selectedSection: SettingsSection {
      get { sectionHistory.current }
      nonmutating set {
        if newValue != sectionHistory.current { consecutiveBackSteps = 0 }
        sectionHistory.visit(newValue)
      }
    }

    init(
      runtime: SettingsNavigationRuntime,
      buildIdentity: BuildIdentity = .current(),
      updateController: AppUpdateController? = nil,
      usageAnalytics: UsageAnalytics = .shared,
      openSystemSettingsAction: (@MainActor (DictationSystemSettingsAction) -> Void)? = nil
    ) {
      self.runtime = runtime
      self.buildIdentity = buildIdentity
      self.updateController = updateController
      self.usageAnalytics = usageAnalytics
      #if !FLECK_APPLE_DICTATION_ONLY
      self.openSystemSettingsAction = openSystemSettingsAction ?? { action in
        runtime.openSystemSettings(action)
      }
      _personalDictionarySettingsViewModel = ObservedObject(
        wrappedValue: runtime.personalDictionarySettingsViewModel
      )
      _historyController = ObservedObject(wrappedValue: runtime.historyController)
      #endif
    }

    var body: some View {
      VStack(spacing: 0) {
        paperTitleBar.zIndex(1)
        settingsContent
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .ignoresSafeArea(.container, edges: .top)
      .background {
        if let glassSurface {
          glassSurface.panel(
            style: appState.preferences.monochromeGlassStyle,
            opacity: appState.preferences.panelOpacity,
            cornerRadius: 0
          )
          .ignoresSafeArea(.container, edges: .top)
        } else {
          SettingsPaperStyle.window(theme)
        }
      }
      .background(
        FleckWindowTheme(usesOpaqueBackground: glassSurface == nil)
          .frame(width: 0, height: 0)
      )
      .background(SettingsWindowChromeConfigurator(
        usesPaperChrome: true, recordsRailInput: isRailCollapsed && !isRailSearchPresented
      ))
      .environment(\.fleckChromeAppearance, shellAppearance)
      .modifier(AppWhatsNewPresenter(controller: updateController))
      .tint(theme.color(.accent))
      .fileImporter(
        isPresented: $isNotesGlassBackgroundImporterPresented,
        allowedContentTypes: [.image]
      ) { result in
        Task {
          do {
            try await appState.replaceNotesGlassBackground(with: result.get())
          } catch NotesGlassBackgroundStoreError.imageTooLarge {
            notesGlassBackgroundError = "Choose an image file under 100 MB."
          } catch NotesGlassBackgroundStoreError.importFailed {
            notesGlassBackgroundError = "Fleck couldn’t save the background image on this Mac."
          } catch {
            notesGlassBackgroundError = "Fleck couldn’t use that image. Try another image file."
          }
        }
      }
      .sheet(item: $notesBackgroundCropRequest) { request in
        NotesBackgroundCropSheet(
          request: request,
          windowSize: CGSize(width: appState.preferences.panelWidth, height: appState.preferences.panelHeight)
        ) { rect in
          notesBackgroundCropRequest = nil
          Task {
            do {
              try await appState.cropNotesGlassBackground(to: rect)
            } catch {
              notesGlassBackgroundError = "Fleck couldn’t crop the background image."
            }
          }
        } onCancel: {
          notesBackgroundCropRequest = nil
        }
        .environment(\.fleckThemeSnapshot, theme)
      }
      .alert("Background image", isPresented: Binding(
        get: { notesGlassBackgroundError != nil },
        set: { if !$0 { notesGlassBackgroundError = nil } }
      )) {
        Button("OK", role: .cancel) { notesGlassBackgroundError = nil }
      } message: {
        Text(notesGlassBackgroundError ?? "")
      }
      .onChange(of: selectedSection) { _, newSection in
        recordingSelection.transition(to: newSection)
        if newSection != .appearance { isUIFontPickerPresented = false }
        if newSection != .dictation {
          isReadinessPopoverPresented = false
          readinessKeyboardReturnRequest = nil
        }
      }
      .onChange(of: searchQuery) { _, _ in
        recordingSelection.cancel()
        highlightedSearchTarget = searchResults.first?.target
      }
      .onChange(of: searchResults) { _, results in
        if !results.contains(where: { $0.target == highlightedSearchTarget }) {
          highlightedSearchTarget = results.first?.target
        }
      }
      .onAppear {
        consumePendingSettingsRoute()
        usageAnalytics.record(.settingsViewed)
      }
      .onChange(of: usageAnalytics.isEnabled) {
        consecutiveBackSteps = 0
      }
      .onChange(of: isReadinessPopoverPresented) { _, presented in
        if presented { usageAnalytics.record(.dictationHelpViewed) }
      }
      .onChange(of: runtime.pendingSettingsSection) { _, _ in
        consumePendingSettingsRoute()
      }
    }

    private var paneAppearance: FleckChromeAppearance {
      selectedSection.paneAppearance(for: shellAppearance)
    }

    private var usesPaperPane: Bool {
      SettingsPaperStyle.applies(theme: theme, chromeAppearance: paneAppearance)
    }

    private var chromeMaterialPolicy: FleckChromeMaterialPolicy {
      FleckChromeMaterialPolicy.current(
        appearance: appState.preferences.chromeAppearance,
        reduceTransparency: reduceTransparency || theme.reduceTransparency,
        increasedContrast: theme.increasedContrast || colorSchemeContrast == .increased
      )
    }

    private var shellAppearance: FleckChromeAppearance {
      chromeMaterialPolicy == .opaque ? .solid : .glass
    }

    private var glassSurface: FleckGlassSurface? {
      FleckGlassSurface.resolve(
        theme: theme,
        appearance: shellAppearance,
        material: chromeMaterialPolicy
      )
    }

    private func sidebarFits(compact: Bool) -> Bool {
      guard let sidebarHeight else { return true }
      let destinations = SettingsSectionSidebar.rowHeight(font: uiFont, size: typeSize, compact: compact)
      let headings = SettingsSectionSidebar.headingHeight(font: uiFont, size: typeSize, compact: compact)
      return sidebarHeight >= searchHeight + 40 + (compact ? 26 : 50) + destinations * 8 + headings * 3
    }

    private var sidebarRequiresRail: Bool { !sidebarFits(compact: true) }

    private var searchHeight: CGFloat {
      max(32,
        uiFont.lineHeight("Search settings", size: 13) + 10)
    }

    private var isRailCollapsed: Bool { prefersIconRail || sidebarRequiresRail }

    private func shellColor(_ dark: Color, _ fallback: FleckThemeColor) -> Color {
      SettingsPaperStyle.color(dark, fallback: fallback, theme: theme)
    }

    private var titleBarSeam: Color {
      guard let glassSurface else {
        return shellColor(SettingsPaperStyle.seam(theme), .border)
      }
      return SettingsGlassSeam.title(glassSurface, theme: theme)
    }

    private var sidebarSeam: Color {
      guard let glassSurface else {
        return theme.increasedContrast || colorSchemeContrast == .increased
          ? theme.color(.border) : shellColor(SettingsPaperStyle.seam(theme), .border)
      }
      return SettingsGlassSeam.sidebar(glassSurface, theme: theme)
    }

    private var paperTitleBar: some View {
      let shape = RoundedRectangle(cornerRadius: 16)
      let lightGlass = glassSurface?.usesMonochromeLightPaint == true
      return ZStack(alignment: .leading) {
        SettingsTitlebarDragSurface(excludedRect: paperToolbarHitRect)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
        Text("Settings")
          .font(uiFont.font(size: 13, weight: .semibold))
          .foregroundStyle(shellColor(Color(nsColor: NSColor(hex: "#E6E6E6")!), .textPrimary))
          .padding(.leading, 242)
          .accessibilityHidden(true)
          .allowsHitTesting(false)
        HStack(spacing: 0) {
          paperToolbarButton(.sidebar, width: 36,
            title: sidebarRequiresRail ? "Make the window taller to show sidebar labels"
              : isRailCollapsed ? "Show sidebar labels" : "Collapse sidebar to icons",
            identifier: "settings-sidebar-toggle"
          ) {
            searchQuery = ""
            highlightedSearchTarget = nil
            dismissRailSearch()
            searchFocusRequest = nil
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
              prefersIconRail.toggle()
            }
          } label: {
            SettingsPaperGlyph.sidebar
          }
          .disabled(sidebarRequiresRail)
          paperHistoryButton(.back, title: "Back", glyph: .back)
          paperHistoryButton(.forward, title: "Forward", glyph: .forward)
        }
        .foregroundStyle(shellColor(SettingsPaperStyle.glyph(theme), .textSecondary))
        .background(shape.fill(lightGlass ? Color(nsColor: NSColor(hex: "#E8EBEE")!)
          : shellColor(SettingsPaperStyle.search(theme), .raised)))
        .overlay {
          shape.strokeBorder(lightGlass ? Color(nsColor: NSColor(hex: "#D1D5DA")!)
            : shellColor(Color(nsColor: NSColor(hex: "#454545")!), .border))
            .allowsHitTesting(false)
        }
        .onGeometryChange(for: NSRect.self) {
          $0.frame(in: .named("settings-paper-titlebar-region"))
        } action: { paperToolbarHitRect = $0 }
        .padding(.leading, SettingsPaperStyle.toolbarInset)
        .offset(y: SettingsPaperStyle.titleBarCenter - SettingsPaperStyle.titleBarHeight / 2)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .frame(height: SettingsPaperStyle.titleBarHeight)
      .coordinateSpace(name: "settings-paper-titlebar-region")
      .background {
        if glassSurface == nil {
          shellColor(SettingsPaperStyle.chrome(theme), .sidebar)
        }
      }
      .overlay(alignment: .bottom) {
        Rectangle().fill(titleBarSeam).frame(height: 1)
          .allowsHitTesting(false)
      }
      .background(SettingsSearchProbe(identifier: "settings-paper-titlebar"))
    }

    private func paperHistoryButton(
      _ direction: SettingsSectionHistory.Direction, title: String, glyph: SettingsPaperGlyph
    ) -> some View {
      let canMove = sectionHistory.canMove(direction)
      return paperToolbarButton(direction == .back ? .back : .forward,
        width: 27, title: title, identifier: "settings-history-\(title.lowercased())"
      ) {
        guard let section = sectionHistory.move(direction) else { return }
        if usageAnalytics.isEnabled, direction == .back {
          consecutiveBackSteps += 1
          if consecutiveBackSteps == 3 { usageAnalytics.record(.repeatedSettingsBack) }
        } else {
          consecutiveBackSteps = 0
        }
        showSettingsSection(section)
      } label: {
        glyph
          .offset(x: direction == .back ? -3.5 : -4.5)
          .opacity(canMove ? 1 : 0.42)
      }
      .disabled(!canMove)
    }

    private func paperToolbarButton<Label: View>(
      _ item: PaperToolbarItem, width: CGFloat, title: String, identifier: String,
      action: @escaping () -> Void, @ViewBuilder label: () -> Label
    ) -> some View {
      Button(action: action) {
        label()
          .frame(width: width, height: 30)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .focused($paperToolbarFocus, equals: item)
      .focusEffectDisabled()
      .overlay {
        RoundedRectangle(cornerRadius: 15)
          .strokeBorder(paperToolbarFocus == item
            ? shellColor(SettingsPaperStyle.railFocus(theme), .focusRing) : .clear)
          .allowsHitTesting(false)
      }
      .accessibilityLabel(title)
      .accessibilityIdentifier(identifier)
      .help(title)
    }

    private var sidebarSearchField: some View {
      let onCancel: (() -> Void)? = isRailCollapsed ? { cancelSettingsSearch() } : nil
      return SettingsSearchField(
        query: $searchQuery,
        focusRequest: searchFocusRequest,
        onMove: moveSearchHighlight,
        onSubmit: submitHighlightedSearchResult,
        onBeginEditing: { recordingSelection.cancel() },
        onFocusChange: { isSettingsSearchFieldFocused = $0 },
        onCancel: onCancel
      )
      .frame(height: searchHeight)
      .background { paperSearchFieldBackground }
    }

    private var paperSearchFieldBackground: some View {
      let shape = RoundedRectangle(cornerRadius: isRailCollapsed || isSearching ? 7 : 16)
      let isIdleLightGlass = glassSurface?.usesMonochromeLightPaint == true && !isRailCollapsed && !isSearching
        && !isSettingsSearchFieldFocused
      let fill = isRailCollapsed ? SettingsPaperStyle.searchPanelField(theme)
        : (isSearching ? SettingsPaperStyle.activeSearch(theme) : SettingsPaperStyle.search(theme))
      let edge: Color
      if isRailCollapsed {
        edge = isSettingsSearchFieldFocused ? SettingsPaperStyle.railFocus(theme)
          : SettingsPaperStyle.searchPanelEdge(theme)
      } else if isSettingsSearchFieldFocused {
        edge = SettingsPaperStyle.focus(theme)
      } else {
        edge = isSearching ? SettingsPaperStyle.activeSearchEdge(theme) : SettingsPaperStyle.searchEdge(theme)
      }
      return shape.fill(isIdleLightGlass ? Color(nsColor: NSColor(hex: "#E8EBEE")!)
        : shellColor(fill, .raised)).overlay {
        shape.strokeBorder(isIdleLightGlass ? Color(nsColor: NSColor(hex: "#CDD2D7")!)
          : shellColor(edge, isSettingsSearchFieldFocused ? .focusRing : .border),
          lineWidth: !isRailCollapsed && isSettingsSearchFieldFocused ? 2 : 1)
      }
    }

    private var sidebarSearchResults: some View {
      SettingsSearchResultsView(
        results: searchResults,
        highlightedTarget: highlightedSearchTarget,
        accentPresentation: accentPresentation,
        onHighlight: { highlightedSearchTarget = $0 },
        onActivate: activateSearchResult,
        onCancel: cancelSettingsSearch,
        fromIconRail: isRailCollapsed
      )
    }

    private var railSearchPanel: some View {
      let visibleResults = min(searchResults.count, 5)
      return VStack(alignment: .leading, spacing: 9) {
        sidebarSearchField
          .padding(.trailing, 2)
        if !isSearching {
          Text("Search by setting or section name.")
            .font(uiFont.font(size: SettingsPaperStyle.scaled(12, for: typeSize)))
            .foregroundStyle(shellColor(SettingsPaperStyle.secondary(theme), .textSecondary))
            .padding(.top, 5)
            .frame(minHeight: 31, alignment: .topLeading)
        } else {
          sidebarSearchResults
            .frame(height: searchResults.isEmpty ? SettingsPaperStyle.scaled(63, for: typeSize)
              : SettingsPaperStyle.scaled(44, for: typeSize) * CGFloat(visibleResults)
                + CGFloat(visibleResults - 1) * 6 + 1)
        }
      }
      .padding(11)
      .frame(width: 284)
      .background {
        let shape = RoundedRectangle(cornerRadius: 11)
        shape.fill(shellColor(SettingsPaperStyle.searchPanel(theme), .card))
          .overlay { shape.strokeBorder(shellColor(SettingsPaperStyle.searchPanelEdge(theme), .border)) }
          .shadow(color: .black.opacity(0.33), radius: 10, y: 7)
      }
      .background(SettingsSearchProbe(identifier: "settings-rail-search-panel"))
      .accessibilityElement(children: .contain)
      .accessibilityLabel("Settings search")
    }

    private var expandedSettingsSidebar: some View {
      SettingsSidebarSurface(hasGlassBackdrop: glassSurface != nil) {
        VStack(alignment: .leading, spacing: 0) {
          sidebarSearchField
          if isSearching {
            sidebarSearchResults
              .padding(.top, 5)
          } else {
            SettingsSectionSidebar(
              selection: sectionSelection,
              collapsedGroups: $collapsedSidebarGroups,
              compactRows: !sidebarFits(compact: false),
              focusSearch: { searchFocusRequest = UUID() }
            )
          }
        }
      }
    }

    private var settingsSidebar: some View {
      Color.clear
        .frame(width: isRailCollapsed ? SettingsPaperStyle.railWidth
          : SettingsPaperStyle.expandedSidebarWidth, alignment: .leading)
        .frame(maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { sidebarHeight = $0 }
        .overlay(alignment: .topLeading) {
          if !isRailCollapsed {
            expandedSettingsSidebar
              .frame(width: SettingsPaperStyle.expandedSidebarWidth)
              .transition(.opacity)
          }
        }
        .clipped()
        .overlay(alignment: .trailing) {
          Rectangle().fill(sidebarSeam)
            .frame(width: 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .background(SettingsSidebarSurfaceProbe())
        .background {
          if isRailCollapsed {
            SettingsSidebarSurface(hasGlassBackdrop: glassSurface != nil) { Color.clear }
          }
        }
        .overlay(alignment: .topLeading) {
          if isRailCollapsed {
            SettingsIconRail(selection: sectionSelection, focusedItem: $railFocus,
              searchIsOpen: isRailSearchPresented) {
              if isRailSearchPresented {
                dismissRailSearch(returnFocus: true)
              } else {
                isRailSearchPresented = true
                searchFocusRequest = UUID()
              }
            }
            .transition(.opacity)
          }
        }
        .zIndex(1)
    }

    private var settingsContent: some View {
      HStack(alignment: .top, spacing: 0) {
        settingsSidebar
        VStack(spacing: 0) {
          if let updateController {
            AppUpdateBanner(controller: updateController, role: .settingsBanner)
              .frame(maxWidth: SettingsPaperStyle.paneWidth + 2 * SettingsPaperStyle.paneInset)
              .padding(.horizontal, 12)
          }
          if selectedSection == .models {
            #if FLECK_APPLE_DICTATION_ONLY
            EmptyView()
            #else
            modelsBrowser
              .safeAreaPadding(.top, 26)
              .frame(maxWidth: usesPaperPane
                ? SettingsPaperStyle.paneWidth + 2 * SettingsPaperStyle.paneInset : .infinity)
              .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            #endif
          } else {
            ScrollViewReader { proxy in
              ScrollView {
                let keepsSectionSpacing = usesPaperPane || selectedSection == .appearance
                let sectionSpacing: CGFloat = switch (keepsSectionSpacing, selectedSection) {
                case (false, _), (true, .editing): 20
                default: 18
                }
                VStack(alignment: .leading, spacing: sectionSpacing) {
                  if selectedSection != .vocabulary && !(usesPaperPane && selectedSection == .agents) {
                    SettingsPageHeader(
                      section: selectedSection,
                      searchRequest: searchRequest,
                      accessory: settingsHeaderAccessory
                    )
                  }
                  switch selectedSection {
                  case .appearance:
                    appearance
                  case .editing:
                    editing
                  case .shortcuts:
                    shortcuts
                  case .dictation:
                    dictation
                  #if FLECK_APPLE_DICTATION_ONLY
                  case .models, .vocabulary:
                    EmptyView()
                  #else
                  case .models:
                    modelsBrowser
                  case .vocabulary:
                    vocabulary
                  #endif
                  case .agents:
                    AgentSettingsView(glassWindow: glassSurface != nil)
                  case .about:
                    AboutSettingsView(
                      identity: buildIdentity,
                      updateController: updateController
                    )
                  }
                }
                .environment(\.settingsSearchRequest, searchRequest)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(maxWidth: SettingsPaperStyle.paneWidth)
                .padding(.horizontal, SettingsPaperStyle.paneInset)
                .padding(.bottom, 20)
                .frame(maxWidth: .infinity)
              }
              .id(selectedSection)
              .safeAreaPadding(.top, 26)
              .frame(
                minWidth: 0,
                maxWidth: .infinity,
                maxHeight: .infinity,
                alignment: .topLeading
              )
              .onChange(of: searchRequest?.id) { _, _ in
                vocabularyPageScrollRequestID = nil
                guard let searchRequest else { return }
                Task { @MainActor in
                  await Task.yield()
                  await Task.yield()
                  guard self.searchRequest?.id == searchRequest.id else { return }
                  let pageScrollAnchor = searchRequest.anchor.pageScrollAnchor
                  let isTransferFooter = pageScrollAnchor == .vocabularyTransferFooter
                  proxy.scrollTo(pageScrollAnchor, anchor: isTransferFooter ? .bottom : .center)
                  if searchRequest.anchor.usesVocabularyFocusLifecycle {
                    await Task.yield()
                    guard self.searchRequest?.id == searchRequest.id else { return }
                    vocabularyPageScrollRequestID = searchRequest.id
                  }
                }
              }
            }
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
          if glassSurface != nil {
            SettingsPaperStyle.window(theme)
          }
        }
        .environment(\.fleckChromeAppearance, paneAppearance)
      }
      .overlay(alignment: .topLeading) {
        if isRailCollapsed && isRailSearchPresented {
          railSearchPanel
            .padding(.leading, SettingsPaperStyle.railWidth + 9)
            .padding(.top, 16)
        }
      }
      .onDisappear {
        recordingSelection.cancel()
        consecutiveBackSteps = 0
      }
      .task {
        #if !FLECK_APPLE_DICTATION_ONLY
        await runtime.awaitStartupAssessment()
        await personalDictionarySettingsViewModel.load()
        recoveryActions = runtime.permissionRecoveryActions()
        microphones = DictationMicrophoneOption.available()
        runtime.preferencesDidChange()
        #endif
        await appState.refreshAgentProfiles()
        appState.refreshAgentActivity()
      }
      #if !FLECK_APPLE_DICTATION_ONLY
      .confirmationDialog(
        "Clear all dictation history?",
        isPresented: $showsHistoryClearConfirmation
      ) {
        Button("Clear History", role: .destructive) {
          Task {
            await historyController.clear()
          }
        }
        Button("Cancel", role: .cancel) {}
      } message: {
        Text("This deletes all transcripts saved on this Mac. Your notes aren’t affected. You can’t undo this.")
      }
      .alert(
        "Dictation",
        isPresented: Binding(
          get: { historyController.errorMessage != nil },
          set: {
            if !$0 {
              historyController.errorMessage = nil
            }
          }
        )
      ) {
        Button("OK") {
          historyController.errorMessage = nil
        }
      } message: {
        Text(historyController.errorMessage ?? "")
      }
      #endif
    }

    private var settingsHeaderAccessory: AnyView? {
      #if FLECK_APPLE_DICTATION_ONLY
        nil
      #else
        selectedSection == .dictation ? AnyView(dictationReadinessButton) : nil
      #endif
    }

    private func consumePendingSettingsRoute() {
      guard let section = runtime.consumePendingSettingsSection() else { return }
      showSettingsSection(section)
    }

    private func showSettingsSection(_ section: SettingsSection) {
      guard SettingsSection.allCases.contains(section) else { return }
      dismissRailSearch()
      if section == .models {
        openModelsFromSettingsNavigation()
        return
      }
      recordingSelection.cancel()
      searchQuery = ""
      highlightedSearchTarget = nil
      searchRequest = nil
      vocabularyPageScrollRequestID = nil
      selectedSection = section
    }

    private var isSearching: Bool {
      !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var accentPresentation: SettingsAccentPresentation {
      SettingsAccentPresentation(theme: theme)
    }

    private var scrollEdgeBlurAmountLabel: String {
      appState.preferences.scrollEdgeBlurAmount.formatted(
        .percent.precision(.fractionLength(0))
      )
    }

    private func cancelSettingsSearch() {
      if isRailCollapsed {
        dismissRailSearch(returnFocus: true)
        return
      }
      searchQuery = ""
      highlightedSearchTarget = nil
      searchFocusRequest = UUID()
    }

    private func dismissRailSearch(returnFocus: Bool = false) {
      guard isRailSearchPresented else { return }
      isRailSearchPresented = false
      searchQuery = ""
      highlightedSearchTarget = nil
      searchFocusRequest = nil
      guard returnFocus else { return }
      Task { @MainActor in
        await Task.yield()
        guard isRailCollapsed, !isRailSearchPresented else { return }
        railFocus = .search
      }
    }

    private var searchResults: [SettingsSearchResult] {
      SettingsSearchIndex.results(for: searchQuery)
        .filter { usageAnalytics.isAvailable || $0.target != .generalUsageAnalytics }
    }

    private var sectionSelection: Binding<SettingsSection> {
      Binding(
        get: { selectedSection },
        set: { section in
          guard SettingsSection.allCases.contains(section) else { return }
          dismissRailSearch()
          if section == .models {
            openModelsFromSettingsNavigation()
            return
          }
          if selectedSection == section,
            let target = searchRequest?.target,
            SettingsSearchIndex.catalog.first(where: { $0.target == target })?.destination
              == section
          {
            return
          }
          recordingSelection.cancel()
          isReadinessPopoverPresented = false
          searchRequest = nil
          vocabularyPageScrollRequestID = nil
          selectedSection = section
        }
      )
    }

    private func moveSearchHighlight(_ move: SettingsSearchMove) {
      highlightedSearchTarget = SettingsSearchIndex.movingHighlight(
        move,
        from: highlightedSearchTarget,
        in: searchResults
      )
    }

    private func submitHighlightedSearchResult() {
      let results = searchResults
      guard let result = results.first(where: { $0.target == highlightedSearchTarget }) ?? results.first
      else { return }
      activateSearchResult(result)
    }

    private func activateSearchResult(_ result: SettingsSearchResult) {
      guard SettingsSection.allCases.contains(result.destination) else { return }
      dismissRailSearch()
      if result.destination == .models {
        openModelsFromSettingsNavigation()
        return
      }
      recordingSelection.cancel()
      selectedSection = result.destination
      searchQuery = ""
      highlightedSearchTarget = nil
      let anchor = result.anchor.revealAnchor(isPackaged: buildIdentity.isPackaged)
      isReadinessPopoverPresented = result.target == .dictationStatus
      if anchor == .dictationPrivacy { isDictationPrivacyExpanded = true }
      vocabularyPageScrollRequestID = nil
      searchRequest = SettingsSearchRequest(target: result.target, anchor: anchor)
    }

    private func openModelsFromSettingsNavigation() {
      dismissRailSearch()
      recordingSelection.cancel()
      searchQuery = ""
      highlightedSearchTarget = nil
      searchRequest = nil
      vocabularyPageScrollRequestID = nil
      isReadinessPopoverPresented = false
      selectedSection = .models
    }

    private var uiFontDisplayName: String {
      guard let family = appState.preferences.uiFontFamily else { return "System" }
      return uiFont.fontName == nil ? "\(family) (unavailable — using System)" : family
    }

    private var appearance: some View {
      VStack(alignment: .leading, spacing: 18) {
        SettingsPaneRows(title: "Display", darkSolid: true) {
          appearanceMode
          SettingsToggleRow(
            title: "Reduce motion in Fleck",
            detail: "Use fewer animations. Fleck always follows macOS Reduce Motion.",
            isOn: preferenceBinding(\.reduceMotionInFleck),
            preservesLayout: true
          )
          .settingsSearchAnchor(.appearanceReduceMotion, request: searchRequest)
        }
        SettingsPaperPaletteGrid(
          selection: notesSolidThemeSelection,
          theme: theme
        )
        .settingsSearchAnchor(.appearanceColorTheme, request: searchRequest)
        SettingsPaneRows(title: "Window", darkSolid: true) {
          appearanceWindow
        }

        SettingsPaneRows(title: "Editor", darkSolid: true) {
          appearanceEditorControls
        }

        SettingsPaneRows(title: "Interface font", darkSolid: true) {
          appearanceFont
        }

        SettingsPaneRows(title: "Menu size", darkSolid: true) {
          appearanceMenuControls
        }
      }
    }

    private var appearanceMenuControls: some View {
      Group {
        SettingsPreferenceRow(
          "Width",
          detail: "Set the width of the menu bar notes panel.",
          preservesLayout: true
        ) {
          HStack(spacing: 6) {
            SettingsNumericValue(label: "Width", value: preferenceBinding(\.panelWidth),
              range: menuPanelWidthRange)
            Stepper("Width", value: preferenceBinding(\.panelWidth), in: menuPanelWidthRange, step: 20)
              .labelsHidden()
          }
        }
        .settingsSearchAnchor(.appearanceWidth, request: searchRequest)
        SettingsPaperRowSeparator(preservesLayout: true)
        SettingsPreferenceRow(
          "Height",
          detail: "Set the height of the menu bar notes panel.",
          preservesLayout: true
        ) {
          HStack(spacing: 6) {
            SettingsNumericValue(label: "Height", value: preferenceBinding(\.panelHeight),
              range: menuPanelHeightRange)
            Stepper("Height", value: preferenceBinding(\.panelHeight), in: menuPanelHeightRange, step: 20)
              .labelsHidden()
          }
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

    private var appearanceEditorControls: some View {
      Group {
        appearanceScrollEdgeBlur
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
          .disabled(!appState.preferences.showScrollEdgeBlur)
        }
        .accessibilityElement(children: .contain)
        .settingsSearchAnchor(.appearanceScrollEdgeBlurAmount, request: searchRequest)
      }
    }

    @ViewBuilder
    private var appearanceScrollEdgeBlur: some View {
      let detail = "Soften note text as it scrolls under the top edge."
      SettingsPreferenceRow("Scroll edge blur", detail: detail, preservesLayout: true) {
        Toggle("Scroll edge blur", isOn: preferenceBinding(\.showScrollEdgeBlur))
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
        HStack(spacing: 6) {
          Button {
            uiFontPickerIsSearching = false
            isUIFontPickerPresented = true
          } label: {
            HStack(spacing: 5) {
              Text(uiFontDisplayName).lineLimit(1).truncationMode(.tail)
              Spacer(minLength: 4)
              NotesPaperIcon(glyph: .fontDisclosure).accessibilityHidden(true)
            }
            .font(uiFont.font(size: SettingsPaperStyle.scaled(12, for: typeSize)))
            .foregroundStyle(chrome.popoverInk)
            .padding(.horizontal, 8)
            .frame(width: uiFont.pointSize(SettingsPaperStyle.scaled(110, for: typeSize)))
            .frame(minHeight: 28)
            .fleckHoverFill(in: RoundedRectangle(cornerRadius: 5))
            .background(chrome.toolbarField, in: RoundedRectangle(cornerRadius: 5))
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
            range: AppPreferences.uiFontSizeRange,
            toolbarChrome: NotesSolidChrome(theme: theme, appearance: shellAppearance))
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
          .frame(width: 103)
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
      Group {
        notesBackgroundSlider("Image opacity",
          detail: "A light veil keeps text readable, even at 100%.",
          value: \.opacity)
        SettingsPaperRowSeparator(preservesLayout: true)
        notesBackgroundSlider("Image blur", detail: "Soften busy detail behind your notes.",
          value: \.blur)
        SettingsPaperRowSeparator(preservesLayout: true)
        notesBackgroundSlider("Image dimming",
          detail: "Darkens the photo in Dark mode and lightens it in Light mode.",
          value: \.dim)
        SettingsPaperRowSeparator(preservesLayout: true)
        notesBackgroundSlider("Image fade", detail: "Fade the photo out toward the bottom of the window.",
          value: \.fade)
        SettingsPaperRowSeparator(preservesLayout: true)
        notesBackgroundGrainRow
      }
      .settingsSearchAnchor(.appearanceImageOpacity, request: searchRequest)
    }

    private var notesBackgroundAdjustmentsDisabled: Bool {
      hidesBackgroundImageForAccessibility || appState.notesGlassBackgroundImage == nil
        || appState.isUpdatingNotesGlassBackground || appState.isPersistenceBlocked
    }

    private func notesBackgroundSlider(
      _ title: String, detail: String, value keyPath: WritableKeyPath<NotesBackgroundStyle, Double>
    ) -> some View {
      SettingsPreferenceRow(title, detail: detail, preservesLayout: true) {
        NotesBackgroundSliderControl(title: title, keyPath: keyPath, preview: appState.notesBackgroundPreview)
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
      let hasImage = appState.notesGlassBackgroundImage != nil
      let detail = hidesBackgroundImageForAccessibility
        ? "The image is hidden while macOS uses opaque surfaces."
        : "Use a local image in Solid or Liquid Glass."
      return SettingsPreferenceRow("Background image", detail: detail, preservesLayout: true) {
        HStack(spacing: 2) {
          notesBackgroundThumbnail
            .padding(.trailing, 6)
          if hasImage {
            notesBackgroundIconButton("crop", label: "Crop background image") {
              Task {
                guard let source = await appState.notesGlassBackgroundCropSource() else { return }
                notesBackgroundCropRequest = NotesBackgroundCropRequest(image: source.image, crop: source.crop)
              }
            }
          }
          notesBackgroundIconButton(
            "square.and.pencil", label: hasImage ? "Replace background image" : "Choose background image"
          ) {
            isNotesGlassBackgroundImporterPresented = true
          }
          if hasImage {
            notesBackgroundIconButton("trash", label: "Remove background image") {
              Task {
                do {
                  try await appState.removeNotesGlassBackground()
                } catch {
                  notesGlassBackgroundError = "Fleck couldn’t remove the background image."
                }
              }
            }
          }
        }
        .disabled(appState.isUpdatingNotesGlassBackground || appState.isPersistenceBlocked)
      }
      .settingsSearchAnchor(.appearanceGlassBackground, request: searchRequest)
    }

    private var notesBackgroundThumbnail: some View {
      let shape = RoundedRectangle(cornerRadius: 7)
      return Button {
        isNotesGlassBackgroundImporterPresented = true
      } label: {
        ZStack {
          if let image = appState.notesGlassBackgroundImage {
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
      .help(appState.notesGlassBackgroundImage == nil ? "Choose background image" : "Replace background image")
      .accessibilityLabel(appState.notesGlassBackgroundImage == nil ? "Choose background image" : "Replace background image")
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
        usableDisplayDimensions: NSScreen.screens.map { $0.visibleFrame.width }
      )
    }

    private var menuPanelHeightRange: ClosedRange<Double> {
      MenuPanelSettingsSizePolicy.range(
        minimum: 300,
        storedValue: appState.preferences.panelHeight,
        usableDisplayDimensions: NSScreen.screens.map { $0.visibleFrame.height }
      )
    }

    private var editing: some View {
      let launchAtLogin = Group {
        SettingsToggleRow(
          title: "Launch at login",
          detail: "Start Fleck automatically when you sign in.",
          isOn: Binding(
            get: { appState.preferences.launchAtLogin },
            set: { appState.setLaunchAtLogin($0) }
          ),
          style: .general,
          tint: accentPresentation.color
        )
      }
      .settingsSearchAnchor(.generalLaunchAtLogin, request: searchRequest)
      let automaticLists = Group {
        SettingsToggleRow(
          title: "Create lists automatically",
          detail: "Start a list by typing “-”, “1.”, or “[]”, then a space.",
          isOn: preferenceBinding(\.automaticLists),
          style: .general,
          tint: accentPresentation.color
        )
      }
      .settingsSearchAnchor(.generalAutomaticLists, request: searchRequest)
      let trashConfirmation = Group {
        SettingsToggleRow(
          title: "Confirm before moving notes to Trash",
          detail: "Ask before a note is moved to the Trash folder.",
          isOn: preferenceBinding(\.confirmBeforeMovingNotesToTrash),
          style: .general,
          tint: accentPresentation.color
        )
      }
      .settingsSearchAnchor(.generalConfirmTrash, request: searchRequest)

      let usesLightGlassPaint = glassSurface?.usesMonochromeLightPaint == true
      return VStack(alignment: .leading, spacing: 20) {
        GeneralSettingsGroup("Behavior", usesLightGlassPaint: usesLightGlassPaint) {
          VStack(spacing: 0) {
            launchAtLogin
              .overlay(alignment: .bottom) {
                Rectangle()
                  .fill(usesLightGlassPaint ? Color(nsColor: NSColor(hex: "#E1E3E6")!)
                    : shellColor(Color(nsColor: NSColor(hex: "#3C3C3C")!), .border))
                  .frame(height: 1)
                  .allowsHitTesting(false)
                  .accessibilityHidden(true)
              }
            automaticLists
          }
          .padding(1)
        }
        GeneralSettingsGroup("Notifications", usesLightGlassPaint: usesLightGlassPaint) {
          AgentUpdateBannerPreference(inGeneral: true, tint: accentPresentation.color)
            .settingsSearchAnchor(.generalAgentUpdateBanners, request: searchRequest)
        }
        GeneralSettingsGroup("Your workspace", usesLightGlassPaint: usesLightGlassPaint) {
          generalWorkspaceRow
            .padding(1)
        }
        GeneralSettingsGroup("Editing", usesLightGlassPaint: usesLightGlassPaint) {
          trashConfirmation
        }
        GeneralSettingsGroup("Privacy", usesLightGlassPaint: usesLightGlassPaint) {
          VStack(spacing: 0) {
            SettingsPreferenceRow(
              "Agent privacy",
              detail: "Exclude notes or folders from all agents and manage event subscriptions."
            ) {
              Button("Manage…") { showsAgentPrivacy = true }
                .buttonStyle(AgentSettingsPaperButton())
                .settingsSearchAnchor(.generalAgentPrivacy, request: searchRequest)
            }
            if usageAnalytics.isAvailable {
              SettingsPaperRowSeparator()
              SettingsToggleRow(
                title: "Share optional usage reports",
                detail: "Send feature counts, daily activity and editing counts, and grouped save and Apple dictation results to PostHog. No notes, search text, recordings, or persistent IDs. PostHog receives your IP address when the app connects.",
                isOn: Binding(
                  get: { usageAnalytics.isEnabled },
                  set: { usageAnalytics.setEnabled($0) }
                ),
                style: .general,
                tint: accentPresentation.color
              )
              .settingsSearchAnchor(.generalUsageAnalytics, request: searchRequest)
            }
          }
        }
      }
      .sheet(isPresented: $showsAgentPrivacy) {
        AgentAccessSettingsView()
          .environmentObject(appState)
      }
    }

    private var generalWorkspaceRow: some View {
      let buttonShape = RoundedRectangle(cornerRadius: 5, style: .continuous)
      return HStack(spacing: 20) {
        VStack(alignment: .leading, spacing: 3) {
          Text("Stored on this Mac")
            .font(uiFont.font(size: SettingsPaperStyle.scaled(13, for: typeSize), weight: .medium))
            .foregroundStyle(SettingsPaperStyle.title(theme))
            .fixedSize(horizontal: false, vertical: true)
            .frame(minHeight: SettingsPaperStyle.scaled(16, for: typeSize))
          Text("Your notes stay in readable Markdown files.")
            .font(uiFont.font(size: SettingsPaperStyle.scaled(12, for: typeSize)))
            .foregroundStyle(SettingsPaperStyle.secondary(theme))
            .fixedSize(horizontal: false, vertical: true)
            .frame(minHeight: SettingsPaperStyle.scaled(16, for: typeSize))
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        Button {
          appState.revealWorkspaceInFinder()
        } label: {
          Text("Show in Finder")
            .font(uiFont.font(size: SettingsPaperStyle.scaled(12, for: typeSize)))
            .foregroundStyle(shellColor(Color(nsColor: NSColor(hex: "#EFEFEB")!), .textPrimary))
            .fixedSize()
            .padding(.horizontal, 11)
            .padding(.vertical, 4)
            .frame(minWidth: 106, minHeight: 27)
        }
        .buttonStyle(FleckQuietButtonStyle())
        .background(shellColor(Color(nsColor: NSColor(hex: "#3A3A3A")!), .raised), in: buttonShape)
        .overlay {
          buttonShape.strokeBorder(
            theme.increasedContrast ? theme.color(.border)
              : shellColor(Color(nsColor: NSColor(hex: "#505050")!), .border)
          )
          .allowsHitTesting(false)
          .accessibilityHidden(true)
        }
        .accessibilityIdentifier("settings-general-show-in-finder")
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 13)
      .frame(minHeight: 64, alignment: .leading)
    }

    private var shortcuts: some View {
      VStack(alignment: .leading, spacing: usesPaperPane ? 18 : 12) {
        if usesPaperPane {
          VStack(alignment: .leading, spacing: 9) {
            Text("Keyboard shortcuts")
              .font(uiFont.font(size: SettingsPaperStyle.scaled(12, for: typeSize), weight: .semibold))
              .foregroundStyle(SettingsPaperStyle.section(theme))
              .frame(minHeight: SettingsPaperStyle.scaled(17, for: typeSize), alignment: .leading)
              .accessibilityAddTraits(.isHeader)
              .background(
                SettingsTypographyProbe(identifier: "settings-general-section-Keyboard shortcuts")
              )
            VStack(spacing: 0) { shortcutRows }
              .padding(1)
              .settingsPaperCard()
          }
          .padding(.top, 2)

        } else {
          VStack(alignment: .leading, spacing: 12) { shortcutRows }
        }
      }
    }

    private var shortcutRows: some View {
      let conflicts = Shortcut.conflicts(in: appState.preferences.shortcuts)
      return ForEach(Shortcut.Action.allCases, id: \.self) { action in
        let shortcut = appState.preferences.shortcuts.first(where: { $0.action == action })
        let controls = shortcutControls(for: action, shortcut: shortcut)
        let footer = shortcutFooter(
          for: action, shortcut: shortcut, hasConflict: conflicts.contains(action)
        )
        Group {
          if usesPaperPane {
            let layout = typeSize.isAccessibilitySize
              ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
              : AnyLayout(HStackLayout(spacing: 18))
            VStack(alignment: .trailing, spacing: 4) {
              layout {
                Text(action.title)
                  .font(uiFont.font(size: SettingsPaperStyle.scaled(13, for: typeSize)))
                  .foregroundStyle(shellColor(Color(nsColor: NSColor(hex: "#ECECEA")!), .textPrimary))
                  .frame(maxWidth: .infinity, alignment: .leading)
                controls
              }
              .frame(minHeight: 34)
              footer
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .frame(minHeight: 56)
            .overlay(alignment: .bottom) {
              if action != Shortcut.Action.allCases.last {
                Rectangle()
                  .fill(shellColor(Color(nsColor: NSColor(hex: "#3C3C3C")!), .border))
                  .frame(height: 1)
                  .allowsHitTesting(false)
                  .accessibilityHidden(true)
              }
            }
          } else {
            SettingsPreferenceRow(action.title, detail: shortcutDescription(for: action)) {
              VStack(alignment: .trailing, spacing: 4) {
                controls
                footer
              }
            }
          }
        }
        .settingsSearchAnchor(.shortcut(action), request: searchRequest)
      }
    }

    private func shortcutControls(for action: Shortcut.Action, shortcut: Shortcut?) -> some View {
      HStack(spacing: usesPaperPane ? 10 : 8) {
        ShortcutRecorder(
          action: action,
          shortcut: shortcut,
          isRecording: recordingSelection.action == action,
          onBegin: {
            shortcutConflictAction = nil
            recordingSelection.begin(action)
          },
          onCapture: { chord in
            recordShortcut(action, chord: chord)
          },
          onCancel: { recordingSelection.cancel() },
          usesPaperStyle: usesPaperPane
        )
        .background(SettingsSearchProbe(identifier: "settings-shortcut-recorder-\(action.rawValue)"))
        if shortcut?.key != nil {
          let removeShortcutAction = {
            recordingSelection.cancel()
            removeShortcut(action)
          }
          let remove = Button("Remove", action: removeShortcutAction)
          if usesPaperPane {
            remove.modifier(ShortcutSettingsButtonAppearance(kind: .management, action: removeShortcutAction))
              .background(SettingsSearchProbe(identifier: "settings-shortcut-remove-\(action.rawValue)"))
          } else {
            remove
          }
        }
      }
    }

    @ViewBuilder
    private func shortcutFooter(
      for action: Shortcut.Action, shortcut: Shortcut?, hasConflict: Bool
    ) -> some View {
      let warnsAboutTyping = shortcut?.isEnabled == true && shortcut?.modifiers.isEmpty == true
      let canRestore = shortcut != Shortcut.defaults.first(where: { $0.action == action })
      if warnsAboutTyping || canRestore || hasConflict || shortcutConflictAction == action {
        VStack(alignment: .trailing, spacing: 4) {
          if warnsAboutTyping && canRestore && !typeSize.isAccessibilitySize {
            ViewThatFits(in: .horizontal) {
              HStack(alignment: .top, spacing: 10) {
                shortcutTypingWarning(for: action)
                  .frame(maxWidth: uiFont.pointSize(SettingsPaperStyle.scaled(290, for: typeSize)),
                    alignment: .trailing)
                shortcutRestoreButton(for: action)
              }
              VStack(alignment: .trailing, spacing: 6) {
                shortcutTypingWarning(for: action)
                shortcutRestoreButton(for: action)
              }
            }
          } else {
            if warnsAboutTyping { shortcutTypingWarning(for: action) }
            if canRestore { shortcutRestoreButton(for: action) }
          }
          if hasConflict || shortcutConflictAction == action {
            Label("Conflicts with another shortcut", systemImage: "exclamationmark.triangle.fill")
              .fleckUIFont(.caption)
              .foregroundStyle(theme.color(.warning))
              .fixedSize(horizontal: false, vertical: usesPaperPane)
              .background(SettingsSearchProbe(identifier: "settings-shortcut-conflict-\(action.rawValue)"))
          }
        }
      }
    }

    private func shortcutTypingWarning(for action: Shortcut.Action) -> some View {
      Text("This shortcut may replace normal typing or navigation while Fleck is active.")
        .fleckUIFont(.caption)
        .foregroundStyle(theme.color(.caption))
        .multilineTextAlignment(.trailing)
        .fixedSize(horizontal: false, vertical: true)
        .background(SettingsSearchProbe(identifier: "settings-shortcut-typing-warning-\(action.rawValue)"))
    }

    @ViewBuilder
    private func shortcutRestoreButton(for action: Shortcut.Action) -> some View {
      let restoreShortcutAction = { restoreShortcut(action) }
      let restore = Button("Restore to Default", action: restoreShortcutAction)
        .accessibilityLabel("Restore to Default for \(action.title)")
      if usesPaperPane {
        restore.modifier(ShortcutSettingsButtonAppearance(kind: .management, action: restoreShortcutAction))
          .fixedSize(horizontal: true, vertical: false)
          .background(SettingsSearchProbe(identifier: "settings-shortcut-restore-\(action.rawValue)"))
      } else {
        restore.fixedSize(horizontal: true, vertical: false)
      }
    }

    #if FLECK_APPLE_DICTATION_ONLY
    private var dictation: some View {
      dictationRows(.capture) {
        dictationPreferenceRow(
          "Microphone",
          detail: "Dictation uses the input you select in macOS Sound settings."
        ) {
          Link(
            "Open Sound Settings",
            destination: URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension?input")!
          )
          .buttonStyle(.bordered)
          .controlSize(.regular)
          .font(.system(.body))
        }
        .overlay(alignment: .bottom) { if usesPaperPane { dictationPaperDivider } }
        .settingsSearchAnchor(.dictationMicrophone, request: searchRequest)
        dictationPreferenceRow(
          "Recognition language",
          detail: "Language used to recognize your dictation."
        ) {
          Text("English (US)")
            .font(usesPaperPane ? uiFont.font(size: SettingsPaperStyle.scaled(13, for: typeSize)) : nil)
            .foregroundStyle(usesPaperPane ? SettingsPaperStyle.glyph(theme) : theme.color(.textSecondary))
        }
        .overlay(alignment: .bottom) { if usesPaperPane { dictationPaperDivider } }
        .settingsSearchAnchor(.dictationRecognitionLanguage, request: searchRequest)
        dictationPreferenceRow(
          "Microphone access",
          detail: "Allow Fleck to capture audio when you use the Notes toolbar."
        ) {
          Link("Open Microphone Privacy", destination: DictationPrivacyPane.microphone.url)
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .font(.system(.body))
        }
        .overlay(alignment: .bottom) { if usesPaperPane { dictationPaperDivider } }
        .settingsSearchAnchor(.dictationMicrophoneAccess, request: searchRequest)
        dictationPreferenceRow(
          "Speech Recognition access",
          detail: "Allow Fleck to use Apple’s on-device speech recognition."
        ) {
          Link("Open Speech Privacy", destination: DictationPrivacyPane.speechRecognition.url)
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .font(.system(.body))
        }
        .settingsSearchAnchor(.dictationSpeechRecognitionAccess, request: searchRequest)
      }
    }
    #else
    private var dictation: some View {
      VStack(alignment: .leading, spacing: usesPaperPane ? 18 : 12) {
        if usesPaperPane {
          HStack {
            dictationReadinessButton
            Spacer()
            modelsLink.buttonStyle(DictationPaperButtonStyle(minWidth: 97, labelFont: dictationActionFont))
          }
          .padding(.top, 3)
        } else {
          modelsLink.buttonStyle(.link)
        }
        capture
        experienceAndHistory
        DisclosureGroup(isExpanded: $isDictationPrivacyExpanded) {
          Text(
            "Audio stays in memory only and is discarded when capture finishes, is cancelled, is interrupted, or fails. History is local, contains no audio, and expires after 30 days. Turning history off affects future successful captures only."
          )
          .fleckUIFont(.caption)
          .foregroundStyle(theme.color(.caption))
          .padding(.top, 4)
          .accessibilityIdentifier("settings-dictation-privacy-content")
          .background(SettingsSearchProbe(identifier: "settings-dictation-privacy-content"))
        } label: {
          Text(DictationSettingsGroup.privacy.rawValue)
        }
        .disclosureGroupStyle(SettingsDisclosureGroupStyle())
        .settingsSearchAnchor(.dictationPrivacy, request: searchRequest)
      }
    }

    private var dictationReadinessButton: some View {
      let isReady = isDictationReady
      return Group {
        if usesPaperPane {
          dictationReadinessTrigger(isReady: isReady)
            .background {
              SettingsReadinessPanel(
                isPresented: $isReadinessPopoverPresented,
                appearance: theme.appearance == .dark ? .darkAqua : .aqua,
                surface: readinessColor("#2B2B2B", "#FFFFFF"),
                outline: readinessOutline,
                announcement: readinessVerdict,
                onEscape: dismissDictationReadiness
              ) {
                paperDictationReadiness
              }
              .allowsHitTesting(false)
              .accessibilityHidden(true)
            }
        } else {
          dictationReadinessTrigger(isReady: isReady)
            .popover(isPresented: $isReadinessPopoverPresented, arrowEdge: .top) {
              dictationReadinessPopover
                .fleckPopoverTheme(theme)
                .onExitCommand(perform: dismissDictationReadiness)
            }
        }
      }
        .settingsSearchAnchor(.dictationStatus, request: searchRequest) {
          readinessReturnAttachment
        }
        .environment(\.settingsKeyboardFocusReturnRequest, $readinessKeyboardReturnRequest)
        .accessibilityLabel("Dictation readiness")
        .accessibilityValue(isReady ? "Ready" : "Needs attention")
        .accessibilityHint("Show dictation readiness and recovery actions.")
        .accessibilityIdentifier("settings-dictation-readiness-button")
    }

    @ViewBuilder
    private func dictationReadinessTrigger(isReady: Bool) -> some View {
      if usesPaperPane {
        Button("Check readiness…") {
          isReadinessPopoverPresented.toggle()
        }
        .buttonStyle(ReadinessControlStyle(
          font: dictationActionFont,
          ink: readinessInk,
          fill: readinessColor("#444444", "#E8EBEE"),
          outline: readinessOutline,
          minWidth: 126
        ))
      } else {
        Button {
          isReadinessPopoverPresented.toggle()
        } label: {
          Label(
            isReady ? "Ready" : "Needs attention",
            systemImage: isReady ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
          )
          .fleckUIFont(.callout, weight: .medium)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
      }
    }

    private func dismissDictationReadiness() {
      let inputID = SettingsSearchInputModality.shared.inputID
      if selectedSection == .dictation {
        readinessReturnAttachment.publishReturnRequest(
          inputID: inputID, to: $readinessKeyboardReturnRequest
        )
      } else {
        readinessKeyboardReturnRequest = nil
      }
      #if DEBUG
      let returnRequest = readinessKeyboardReturnRequest
      SettingsSearchInputModality.shared.readinessReturnObservation?(
        readinessReturnObservationSource,
        "[F93-readiness-return:exit] pending=\(returnRequest != nil) windowPresent=\(returnRequest?.window != nil) keyMatch=\(returnRequest?.window != nil && NSApp.keyWindow != nil && returnRequest?.window === NSApp.keyWindow) parentMatch=\(returnRequest?.window != nil && NSApp.keyWindow?.parent != nil && returnRequest?.window === NSApp.keyWindow?.parent) inputMatch=\(returnRequest?.inputID == inputID)"
      )
      #endif
      isReadinessPopoverPresented = false
    }

    @ViewBuilder
    private var dictationModifierRecoveryButton: some View {
      if let action = dictationModifierPresentation.recoveryAction {
        switch action {
        case .enableInputMonitoring:
          Button("Enable Input Monitoring") {
            Task { @MainActor in
              guard let settings = await runtime.recoverModifierMonitoring() else { return }
              openSystemSettingsAction(settings)
            }
          }
          .disabled(!dictationModifierPresentation.isPickerEnabled)
        case .retry:
          Button("Retry") {
            Task {
              _ = await runtime.retryModifierMonitoring()
            }
          }
          .disabled(!dictationModifierPresentation.isPickerEnabled)
        }
      }
    }

    private var dictationReadinessPopover: some View {
      legacyDictationReadiness
      .accessibilityIdentifier("settings-dictation-readiness-popover")
      .background {
        SettingsSearchProbe(identifier: "settings-dictation-readiness-popover")
      }
    }

    private var legacyDictationReadiness: some View {
      let isReady = isDictationReady
      return ScrollView(.vertical) {
        VStack(alignment: .leading, spacing: 12) {
          Label(
            isReady ? "Dictation is ready" : "Dictation needs attention",
            systemImage: isReady ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
          )
          .fleckUIFont(.headline)
          .foregroundStyle(theme.color(isReady ? .success : .warning))

          if isReady {
            Text("Your voice is processed on this Mac.")
              .fleckUIFont(.callout)
              .foregroundStyle(theme.color(.textSecondary))
          } else {
            ForEach(availabilityIssues, id: \.title) { issue in
              VStack(alignment: .leading, spacing: 2) {
                Text(issue.title)
                  .fleckUIFont(.callout, weight: .medium)
                Text(issue.detail)
                  .fleckUIFont(.caption)
                  .foregroundStyle(theme.color(.caption))
                  .fixedSize(horizontal: false, vertical: true)
              }
            }

            ForEach(recoveryActions, id: \.pane) { action in
              Button(action.title) {
                openSystemSettingsAction(action)
              }
              .buttonStyle(.bordered)
            }

            if !dictationModifierPresentation.isReady {
              Divider()
              VStack(alignment: .leading, spacing: 6) {
                Text("Modifier key")
                  .fleckUIFont(.callout, weight: .medium)
                Text(dictationModifierPresentation.statusCopy)
                  .fleckUIFont(.caption)
                  .foregroundStyle(theme.color(.caption))
                  .fixedSize(horizontal: false, vertical: true)
                dictationModifierRecoveryButton
              }
            }
          }
        }
        .padding(14)
      }
      .frame(width: 340, height: isReady ? 160 : 300, alignment: .topLeading)
    }

    private var readinessFont: Font {
      uiFont.font(size: SettingsPaperStyle.scaled(13, for: typeSize), weight: .medium)
    }

    private var dictationActionFont: Font {
      uiFont.font(size: SettingsPaperStyle.scaled(12, for: typeSize))
    }

    private func readinessColor(_ dark: String, _ light: String) -> Color {
      Color(nsColor: NSColor(hex: theme.appearance == .dark ? dark : light)!)
    }

    private var readinessInk: Color { readinessColor("#ECECEA", "#17191C") }

    private var readinessOutline: Color {
      theme.increasedContrast ? theme.color(.border) : readinessColor("#505050", "#BEC5CB")
    }

    private var microphoneReadinessAction: DictationSystemSettingsAction? {
      runtime.availability.openSystemSettings.first { $0.pane == .microphone }
    }

    private var readinessVerdict: String {
      if isDictationReady { return "Dictation is ready" }
      return microphoneReadinessAction == nil ? "Dictation needs attention" : "Dictation is blocked"
    }

    private var paperDictationReadiness: some View {
      let availability = runtime.availability
      let microphone = availability.microphonePermission
      let status: String = switch microphone {
      case .authorized: "Allowed"
      case .denied: "Blocked"
      case .restricted: "Restricted"
      case .notDetermined: "Not yet allowed"
      }
      let detail = theme.increasedContrast ? readinessInk : readinessColor("#B8B8B3", "#515960")
      let warning = readinessColor("#DCC19B", "#694815")
      let blocked = microphoneReadinessAction != nil
      let compatibility = DictationCompatibilityPresentation(availability: availability)
      let issues = availabilityIssues.filter {
        $0 != compatibility.appleSpeech || availability.osMajorVersion < 14
          || microphone == .authorized || availability.speechPermission != .authorized
      }
      let evidenceLabel = Text("Microphone access").foregroundStyle(detail)
      let evidenceStatus = Text(status)
        .foregroundStyle(microphone == .authorized ? readinessInk : warning)

      return VStack(alignment: .leading, spacing: 0) {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          Image(systemName: isDictationReady ? "checkmark.circle" : "exclamationmark.circle")
            .font(.system(size: 16))
            .foregroundStyle(isDictationReady ? readinessInk : warning)
            .accessibilityHidden(true)
          Text(readinessVerdict)
            .font(readinessFont)
            .frame(minHeight: 18, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(readinessVerdict)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("settings-dictation-readiness-verdict")
        .padding(.bottom, 8)

        Rectangle().fill(readinessColor("#414141", "#D9DDE0"))
          .frame(height: 1)
          .accessibilityHidden(true)

        ViewThatFits(in: .horizontal) {
          HStack(spacing: 8) {
            evidenceLabel.fixedSize()
            Spacer(minLength: 0)
            evidenceStatus.fixedSize()
          }
          VStack(alignment: .leading, spacing: 3) {
            evidenceLabel
            evidenceStatus
          }
        }
        .accessibilityElement(children: .combine)
        .frame(minHeight: 18)
        .padding(.top, 8)

        if let action = microphoneReadinessAction {
          Text(microphone == .restricted ? "macOS restricts access to the microphone."
            : "Allow Fleck to use your microphone.")
            .foregroundStyle(detail)
            .frame(minHeight: 18)
            .padding(.top, 10)
          Button {
            openSystemSettingsAction(action)
          } label: {
            HStack(spacing: 8) {
              Text(action.title)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
              Image(systemName: "arrow.up.right.square")
                .accessibilityHidden(true)
            }
          }
          .buttonStyle(ReadinessControlStyle(
            font: uiFont.font(size: SettingsPaperStyle.scaled(12, for: typeSize)),
            ink: readinessInk,
            fill: readinessColor("#3A3A3A", "#FFFFFF"),
            outline: readinessOutline
          ))
          .padding(.top, 8)
        } else if microphone == .notDetermined {
          Text("Allow microphone access when macOS asks, then check again.")
            .foregroundStyle(detail)
            .padding(.top, 8)
        }
        if !isDictationReady {
          ForEach(issues, id: \.title) { issue in
            Text("\(issue.title): \(issue.detail)")
              .foregroundStyle(detail)
              .padding(.top, 8)
          }
          if !dictationModifierPresentation.isReady {
            Text("Modifier key: \(dictationModifierPresentation.statusCopy)")
              .foregroundStyle(detail)
              .padding(.top, 8)
          }
        }
      }
      .font(uiFont.font(size: SettingsPaperStyle.scaled(12, for: typeSize)))
      .foregroundStyle(readinessInk)
      .padding(.horizontal, 12)
      .padding(.top, 11)
      .padding(.bottom, blocked ? 13 : 15)
      .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var isDictationReady: Bool {
      let permissionsReady = usesPaperPane
        ? runtime.availability.microphonePermission == .authorized
          && runtime.availability.openSystemSettings.isEmpty
        : recoveryActions.isEmpty
      return availabilityIssues.isEmpty && permissionsReady && dictationModifierPresentation.isReady
    }

    private var capture: some View {
      let modifier = dictationModifierPresentation
      return dictationRows(.capture) {
        Group {
          if usesPaperPane {
            paperDictationModifierRow(modifier)
          } else {
            legacyDictationModifierRow(modifier)
          }
        }
        .overlay(alignment: .bottom) { if usesPaperPane { dictationPaperDivider } }
        .settingsSearchAnchor(.dictationModifier, request: searchRequest)
        dictationPreferenceRow(
          "Microphone",
          detail: usesPaperPane
            ? "Choose which microphone Fleck uses."
            : "Choose which microphone Fleck uses for dictation."
        ) {
          SettingsPaperMenuSelector(
            title: "Microphone",
            selection: dictationMicrophoneBinding,
            options: [(String?.none, "Automatic")] + microphones.map { (Optional($0.id), $0.name) },
            menuEdge: .trailing,
            maximumLabelWidth: 220,
            placeholder: "Unavailable microphone"
          )
        }
        .overlay(alignment: .bottom) { if usesPaperPane { dictationPaperDivider } }
        .settingsSearchAnchor(.dictationMicrophone, request: searchRequest)
        dictationPreferenceRow(
          "Recognition language",
          detail: usesPaperPane
            ? "Language used to recognize your dictation."
            : "Choose the language used to recognize your dictation."
        ) {
          Text("English")
            .font(usesPaperPane ? uiFont.font(size: SettingsPaperStyle.scaled(13, for: typeSize)) : nil)
            .foregroundStyle(usesPaperPane ? SettingsPaperStyle.glyph(theme) : theme.color(.textSecondary))
        }
        .settingsSearchAnchor(.dictationRecognitionLanguage, request: searchRequest)
        if usesPaperPane,
          let action = runtime.availability.openSystemSettings.first(where: { $0.pane == .speechRecognition })
        {
          dictationPreferenceRow("Speech Recognition", detail: "Allow Fleck to use on-device speech recognition.") {
            Button(action.title) { openSystemSettingsAction(action) }
          }
        }
      }
    }

    private func paperDictationModifierRow(
      _ modifier: DictationModifierSettingsPresentation
    ) -> some View {
      dictationPreferenceRow(
        "Modifier key",
        detail: modifier.isReady && modifier.isPickerEnabled
          ? "Hold to dictate; double-tap for hands-free."
          : modifier.statusCopy,
        note: modifier.recoveryAction == nil ? modifier.guidanceCopy : nil
      ) {
        let layout = typeSize.isAccessibilitySize
          ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
          : AnyLayout(HStackLayout(alignment: .center, spacing: 8))
        let options = [DictationModifierKey.rightOption, .leftOption]
        layout {
          if modifier.recoveryAction != nil {
            dictationModifierRecoveryButton
              .buttonStyle(DictationPaperButtonStyle())
              .help(modifier.guidanceCopy ?? "")
              .accessibilityHint(modifier.guidanceCopy ?? "")
          }
          SettingsPaperMenuSelector(
            title: "Modifier key",
            selection: dictationModifierBinding,
            options: (options + DictationModifierKey.allCases.filter { !options.contains($0) }).map {
              ($0, $0.displayName)
            },
            menuEdge: .trailing
          )
          .disabled(!modifier.isPickerEnabled)
        }
      }
    }

    private func legacyDictationModifierRow(
      _ modifier: DictationModifierSettingsPresentation
    ) -> some View {
      Group {
        SettingsPreferenceRow(
          "Modifier key",
          detail: modifier.statusCopy
        ) {
          VStack(alignment: .trailing, spacing: 4) {
            SettingsPaperMenuSelector(
              title: "Modifier key",
              selection: dictationModifierBinding,
              options: modifier.rows.map { ($0.key, $0.title) },
              menuEdge: .trailing
            )
            .disabled(!modifier.isPickerEnabled)
            if let guidance = modifier.guidanceCopy {
              Text(guidance)
                .fleckUIFont(.caption)
                .foregroundStyle(theme.color(.caption))
                .multilineTextAlignment(.trailing)
            }
            dictationModifierRecoveryButton
          }
        }
      }
    }

    private var experienceAndHistory: some View {
      dictationRows(.experience) {
        if usesPaperPane {
          paperDictationHistoryToggles
        } else {
          legacyDictationHistoryToggles
        }
        dictationPreferenceRow(
          "Clear History",
          detail: usesPaperPane
            ? "Delete transcripts saved on this Mac."
            : "Delete all transcripts saved on this Mac."
        ) {
          let clear = Button(usesPaperPane ? "Clear History…" : "Clear History", role: .destructive) {
            showsHistoryClearConfirmation = true
          }
          if usesPaperPane {
            clear.buttonStyle(DictationPaperButtonStyle(minWidth: 105))
          } else {
            clear
          }
        }
        .settingsSearchAnchor(.dictationClearHistory, request: searchRequest)
      }
    }

    private var paperDictationHistoryToggles: some View {
      Group {
        paperDictationToggle(
          "Show status capsule",
          detail: "Show a small status indicator while Fleck listens.",
          isOn: dictationPreferenceBinding(\.dictationCapsuleEnabled)
        )
        .settingsSearchAnchor(.dictationStatusCapsule, request: searchRequest)
        paperDictationToggle(
          "Show shortcut guide in editor",
          detail: "Keep dictation guidance above the editor.",
          isOn: preferenceBinding(\.showDictationShortcutGuide)
        )
        .settingsSearchAnchor(.dictationShortcutGuide, request: searchRequest)
        paperDictationToggle(
          "Keep local history for 30 days",
          detail: "Successful transcripts stay on this Mac.",
          isOn: dictationPreferenceBinding(\.dictationHistoryEnabled)
        )
        .settingsSearchAnchor(.dictationLocalHistory, request: searchRequest)
      }
    }

    private var legacyDictationHistoryToggles: some View {
      Group {
        SettingsToggleRow(
          title: "Show status capsule",
          detail: "Show a small status indicator while Fleck listens.",
          isOn: dictationPreferenceBinding(\.dictationCapsuleEnabled)
        )
        .settingsSearchAnchor(.dictationStatusCapsule, request: searchRequest)
        SettingsToggleRow(
          title: "Show shortcut guide in editor",
          detail: "Show shortcut and Smart Capture guidance above the editor when dictation is ready.",
          isOn: preferenceBinding(\.showDictationShortcutGuide)
        )
        .settingsSearchAnchor(.dictationShortcutGuide, request: searchRequest)
        SettingsToggleRow(
          title: "Keep local history for 30 days",
          detail: "Keep successful transcripts on this Mac for up to 30 days.",
          isOn: dictationPreferenceBinding(\.dictationHistoryEnabled)
        )
        .settingsSearchAnchor(.dictationLocalHistory, request: searchRequest)
      }
    }

    private func paperDictationToggle(_ title: String, detail: String, isOn: Binding<Bool>) -> some View {
      dictationPreferenceRow(title, detail: detail) {
        Toggle(title, isOn: isOn)
          .labelsHidden()
          .toggleStyle(.switch)
          .controlSize(.small)
          .tint(SettingsPaperStyle.switchTint(theme))
          .accessibilityHint(detail)
          .accessibilityIdentifier(title)
      }
      .overlay(alignment: .bottom) { dictationPaperDivider }
    }
    #endif

    @ViewBuilder
    private func dictationPreferenceRow<Control: View>(
      _ title: String,
      detail: String,
      note: String? = nil,
      @ViewBuilder control: () -> Control
    ) -> some View {
      if usesPaperPane {
        let layout = typeSize.isAccessibilitySize
          ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
          : AnyLayout(HStackLayout(alignment: .center, spacing: 18))
        layout {
          VStack(alignment: .leading, spacing: 2) {
            Text(title)
              .font(uiFont.font(
                size: SettingsPaperStyle.scaled(13, for: typeSize),
                weight: .regular
              ))
              .foregroundStyle(shellColor(Color(nsColor: NSColor(hex: "#ECECEA")!), .textPrimary))
              .frame(minHeight: 18, alignment: .leading)
            Text(detail)
              .font(uiFont.font(size: SettingsPaperStyle.scaled(12, for: typeSize)))
              .foregroundStyle(SettingsPaperStyle.secondary(theme))
              .fixedSize(horizontal: false, vertical: true)
              .frame(minHeight: 17, alignment: .leading)
            if let note {
              Text(note)
                .font(uiFont.font(size: SettingsPaperStyle.scaled(12, for: typeSize)))
                .foregroundStyle(SettingsPaperStyle.secondary(theme))
                .fixedSize(horizontal: false, vertical: true)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          control()
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .frame(minHeight: 60)
      } else {
        SettingsPreferenceRow(title, detail: detail, accessory: control)
      }
    }

    private var dictationPaperDivider: some View {
      Rectangle()
        .fill(theme.increasedContrast ? theme.color(.border)
          : shellColor(Color(nsColor: NSColor(hex: "#3C3C3C")!), .border))
        .frame(height: 1)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func dictationRows<Rows: View>(
      _ group: DictationSettingsGroup,
      @ViewBuilder rows: @escaping () -> Rows
    ) -> some View {
      if usesPaperPane {
        VStack(alignment: .leading, spacing: 9) {
          Text(group.rawValue)
            .font(uiFont.font(size: SettingsPaperStyle.scaled(12, for: typeSize), weight: .medium))
            .foregroundStyle(SettingsPaperStyle.section(theme))
            .frame(minHeight: 17)
            .accessibilityAddTraits(.isHeader)
          VStack(spacing: 0, content: rows)
            .padding(.horizontal, 1)
            .settingsPaperCard()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      } else {
        SettingsPaneRows(title: group.rawValue, darkSolid: false, content: rows)
      }
    }

    #if !FLECK_APPLE_DICTATION_ONLY
    private var vocabulary: some View {
      PersonalDictionarySettingsSection(
        viewModel: personalDictionarySettingsViewModel,
        searchRequest: $searchRequest,
        pageScrollReadyRequestID: vocabularyPageScrollRequestID,
        selectedSection: Binding(get: { selectedSection }, set: { selectedSection = $0 })
      )
    }

    private var availabilityIssues: [DictationCompatibilityRow] {
      let compatibility = DictationCompatibilityPresentation(
        availability: runtime.availability
      )
      return [compatibility.appleSpeech, compatibility.cleanup, compatibility.smartCapture]
        .filter { !$0.available }
    }

    private var modelsLink: some View {
      Button("Open Models", action: openModelsFromSettingsNavigation)
        .controlSize(.small)
        .accessibilityIdentifier("settings-dictation-open-models")
    }

    @ViewBuilder
    private var paperRowSeparator: some View {
      SettingsPaperRowSeparator()
    }

    private var modelsBrowser: some View {
      ModelsBrowserView(
        speechViewModel: runtime.admittedModelSettingsViewModel,
        cleanupViewModel: runtime.cleanupAdmittedModelSettingsViewModel,
        pinnedModelKeys: Binding(
          get: { Set(appState.preferences.pinnedLocalModelKeys) },
          set: { keys in
            appState.updatePreferences { $0.pinnedLocalModelKeys = keys.sorted() }
          }
        )
      )
    }

    private var dictationModifierPresentation: DictationModifierSettingsPresentation {
      .init(
        selected: appState.preferences.dictationModifierKey,
        monitorStatus: runtime.modifierMonitorState,
        canChange: runtime.canChangeModifier
      )
    }

    private var dictationModifierBinding: Binding<DictationModifierKey> {
      Binding(
        get: { appState.preferences.dictationModifierKey },
        set: { modifier in
          Task { @MainActor in
            guard await runtime.changeModifier(to: modifier) else { return }
            await runtime.requestPermissionsAfterShortcutSetup()
            recoveryActions = runtime.permissionRecoveryActions()
          }
        }
      )
    }

    private var dictationMicrophoneBinding: Binding<String?> {
      Binding(
        get: { appState.preferences.dictationMicrophoneUID },
        set: { uid in
          appState.updatePreferences { $0.dictationMicrophoneUID = uid }
          runtime.preferencesDidChange()
        }
      )
    }

    private func dictationPreferenceBinding(
      _ keyPath: WritableKeyPath<AppPreferences, Bool>
    ) -> Binding<Bool> {
      Binding(
        get: { appState.preferences[keyPath: keyPath] },
        set: { value in
          appState.updatePreferences { $0[keyPath: keyPath] = value }
          runtime.preferencesDidChange()
        }
      )
    }

    #endif

    private func preferenceBinding<Value>(_ keyPath: WritableKeyPath<AppPreferences, Value>)
      -> Binding<Value>
    {
      Binding(
        get: { appState.preferences[keyPath: keyPath] },
        set: { value in
          appState.updatePreferences { $0[keyPath: keyPath] = value }
        }
      )
    }

    private func restoreShortcut(_ action: Shortcut.Action) {
      recordingSelection.cancel()
      guard let shortcut = Shortcut.defaults.first(where: { $0.action == action }) else { return }
      assignShortcut(shortcut)
    }

    private func removeShortcut(_ action: Shortcut.Action) {
      shortcutConflictAction = nil
      appState.updatePreferences { preferences in
        guard let index = preferences.shortcuts.firstIndex(where: { $0.action == action }) else {
          return
        }
        preferences.shortcuts[index].key = nil
        preferences.shortcuts[index].modifiers = []
      }
    }

    private func shortcutDescription(for action: Shortcut.Action) -> String {
      switch action {
      case .togglePanel:
        "Shortcut for showing or hiding notes."
      case .newNote:
        "Shortcut for creating a new note."
      case .closeNote:
        "Shortcut for closing the current note."
      case .nextNote:
        "Shortcut for moving to the next note."
      case .previousNote:
        "Shortcut for moving to the previous note."
      }
    }

    private func recordShortcut(_ action: Shortcut.Action, chord: ShortcutChord) {
      assignShortcut(Shortcut(action: action, key: chord.key, modifiers: chord.modifiers))
      recordingSelection.cancel()
    }

    private func assignShortcut(_ shortcut: Shortcut) {
      var shortcuts = appState.preferences.shortcuts
      if let index = shortcuts.firstIndex(where: { $0.action == shortcut.action }) {
        shortcuts[index] = shortcut
      } else {
        shortcuts.append(shortcut)
      }
      guard !Shortcut.conflicts(in: shortcuts).contains(shortcut.action) else {
        shortcutConflictAction = shortcut.action
        usageAnalytics.record(.shortcutConflict)
        return
      }
      shortcutConflictAction = nil
      appState.updatePreferences { $0.shortcuts = shortcuts }
    }
  }

  enum SettingsVocabularySortOrder: String, CaseIterable, Identifiable {
    case aToZ = "A–Z"
    case zToA = "Z–A"
    case recentlyUsed = "Recently used"
    case mostUsed = "Most used"

    var id: Self { self }

    var paperTitle: String {
      switch self {
      case .aToZ: "A to Z"
      case .zToA: "Z to A"
      case .recentlyUsed, .mostUsed: rawValue
      }
    }

    var isUsageBased: Bool {
      switch self {
      case .aToZ, .zToA: false
      case .recentlyUsed, .mostUsed: true
      }
    }

    var suggestionSortOrder: Self {
      isUsageBased ? .aToZ : self
    }

    var symbolName: String {
      switch self {
      case .aToZ: "arrow.up"
      case .zToA: "arrow.down"
      case .recentlyUsed: "clock"
      case .mostUsed: "chart.bar"
      }
    }

    func sorted<Element>(
      _ values: [Element],
      by key: (Element) -> String,
      id: (Element) -> UUID,
      priority: ((Element) -> Bool)? = nil,
      usage: ((Element) -> PersonalDictionaryUsage)? = nil
    ) -> [Element] {
      values.sorted { lhs, rhs in
        if let priority, priority(lhs) != priority(rhs) {
          return priority(lhs)
        }
        switch self {
        case .recentlyUsed:
          if let usage {
            let lhsDate = usage(lhs).lastUsedAt
            let rhsDate = usage(rhs).lastUsedAt
            if let lhsDate, let rhsDate, lhsDate != rhsDate {
              return lhsDate > rhsDate
            }
            if lhsDate != nil, rhsDate == nil { return true }
            if lhsDate == nil, rhsDate != nil { return false }
          }
        case .mostUsed:
          if let usage {
            let lhsCount = usage(lhs).useCount
            let rhsCount = usage(rhs).useCount
            if lhsCount != rhsCount { return lhsCount > rhsCount }
          }
        case .aToZ, .zToA:
          break
        }
        let lhsKey = key(lhs).folding(
          options: [.caseInsensitive, .diacriticInsensitive],
          locale: Locale(identifier: "en_US_POSIX")
        )
        let rhsKey = key(rhs).folding(
          options: [.caseInsensitive, .diacriticInsensitive],
          locale: Locale(identifier: "en_US_POSIX")
        )
        if lhsKey != rhsKey {
          return self == .zToA ? lhsKey > rhsKey : lhsKey < rhsKey
        }
        if !isUsageBased, key(lhs) != key(rhs) {
          return key(lhs) < key(rhs)
        }
        let lhsID = id(lhs).uuidString
        let rhsID = id(rhs).uuidString
        return lhsID < rhsID
      }
    }
  }

  struct PersonalDictionarySettingsSection: View {
    @Environment(\.fleckChromeAppearance) private var chromeAppearance
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FleckReduceMotion private var reduceMotion
    @ObservedObject var viewModel: PersonalDictionarySettingsViewModel
    @Binding var searchRequest: SettingsSearchRequest?
    let pageScrollReadyRequestID: UUID?
    @Binding var selectedSection: SettingsSection
    @State private var showsImporter = false
    @State private var showsDictionaryExporter = false
    @State private var showsCSVExporter = false
    @State private var showsSuggestionsReview = false
    @FocusState private var isSearchFocused: Bool
    @FocusState private var isSearchTriggerFocused: Bool
    @FocusState private var isOptionsTriggerFocused: Bool
    @State private var transferMenuAnchor = SettingsDropdownAnchor()
    @State private var isViewPresent = false
    @State private var isSearchExpanded = false
    @State private var searchPresentationSource: AppInteractionSource = .keyboard
    @State private var isOptionsPresented = false
    @State private var activeOptionsRevealID: UUID?
    @State private var focusedOptionsRevealID: UUID?
    @State private var deferredSearchRequest: SettingsSearchRequest?
    @State private var searchPresentationGeneration = 0
    @State private var presentationGeneration = 0
    @State private var pendingOptionsPresentation: (() -> Void)?
    @State private var pendingOptionsPresentationGeneration: Int?
    @State private var pendingOptionsPresentationRequestID: UUID?
    @State private var optionsDismissalGeneration: Int?
    @State private var optionsDismissalRequestID: UUID?
    @State private var returnsFocusAfterOptionsDismissal = false
    @AppStorage("settings.vocabularySortOrder")
    private var sortOrder = SettingsVocabularySortOrder.aToZ
    @FocusState private var isSortFocused: Bool
    @State private var isReloading = false

    private let maximumTransferBytes = 64 * 1024 + 256

    init(
      viewModel: PersonalDictionarySettingsViewModel,
      searchRequest: Binding<SettingsSearchRequest?>,
      pageScrollReadyRequestID: UUID?,
      selectedSection: Binding<SettingsSection>
    ) {
      _viewModel = ObservedObject(wrappedValue: viewModel)
      _searchRequest = searchRequest
      self.pageScrollReadyRequestID = pageScrollReadyRequestID
      _selectedSection = selectedSection
    }

    private var motion: AppMotion {
      AppMotion(reduceMotion: reduceMotion)
    }

    private var darkSolid: Bool {
      true
    }

    var body: some View {
      VStack(alignment: .leading, spacing: darkSolid ? 18 : 14) {
        vocabularyHeader
        dictionaryToolbar
        if darkSolid {
          VStack(alignment: .leading, spacing: 9) {
            Text(listTitle)
              .modifier(DictionaryPaperText(size: 12, lineHeight: 17, weight: .semibold))
              .foregroundStyle(SettingsPaperStyle.section(theme))
              .accessibilityAddTraits(.isHeader)
              .background(SettingsSearchProbe(identifier: "settings-vocabulary-toolbar-divider"))
            if isReloading || viewModel.errorMessage != nil { messages }
            listSurface
          }
        } else {
          Divider()
            .background(SettingsSearchProbe(identifier: "settings-vocabulary-toolbar-divider"))
          messages
          listSurface
        }
        transferFooter
        if darkSolid && !isReloading && viewModel.errorMessage == nil { messages }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .onChange(of: searchRequest?.id, initial: true) { _, _ in
        searchPresentationGeneration += 1
        presentationGeneration += 1
        clearPendingOptionsPresentation()
        optionsDismissalGeneration = nil
        returnsFocusAfterOptionsDismissal = false
        revealSearchTarget()
      }
      .onChange(of: pageScrollReadyRequestID) { _, _ in
        revealSearchTarget()
      }
      .onChange(of: hasModalPresentation) { wasPresented, isPresented in
        presentationGeneration += 1
        if isPresented {
          clearPendingOptionsPresentation()
          optionsDismissalGeneration = nil
          returnsFocusAfterOptionsDismissal = false
        }
        if wasPresented, !isPresented {
          revealDeferredSearchTarget()
        }
      }
      .onChange(of: isOptionsPresented) { _, isPresented in
        guard !isPresented else { return }
        activeOptionsRevealID = nil
        focusedOptionsRevealID = nil
      }
      .onExitCommand {
        guard isSearchExpanded, !isOptionsPresented, !hasModalPresentation else { return }
        closeSearch(source: .keyboard)
      }
      .onAppear {
        isViewPresent = true
        presentationGeneration += 1
        revealSearchTarget()
      }
      .onDisappear {
        isViewPresent = false
        activeOptionsRevealID = nil
        focusedOptionsRevealID = nil
        deferredSearchRequest = nil
        searchPresentationGeneration += 1
        presentationGeneration += 1
        clearPendingOptionsPresentation()
        optionsDismissalGeneration = nil
        returnsFocusAfterOptionsDismissal = false
        isOptionsPresented = false
        showsSuggestionsReview = false
      }
      .onChange(of: darkSolid) { _, applies in
        if !applies { showsSuggestionsReview = false }
      }
      .sheet(
        isPresented: Binding(
          get: { viewModel.entryEdit != nil },
          set: { if !$0 { viewModel.cancelEntryEdit() } }
        )
      ) {
        if let edit = viewModel.entryEdit {
          PersonalDictionaryEntryEditSheet(
            isNew: edit.isNew,
            initialPreferredForm: viewModel.entries.first { $0.id == edit.id }?.preferredForm,
            darkSolid: darkSolid,
            preferredForm: Binding(
              get: { viewModel.entryEditPreferredForm },
              set: { viewModel.entryEditPreferredForm = $0 }
            ),
            aliases: Binding(
              get: { viewModel.entryEditAliases },
              set: { viewModel.entryEditAliases = $0 }
            ),
            usesCorrection: Binding(
              get: { viewModel.entryEditUsesCorrection },
              set: { viewModel.entryEditUsesCorrection = $0 }
            ),
            isEnabled: Binding(
              get: { viewModel.entryEditIsEnabled },
              set: { viewModel.entryEditIsEnabled = $0 }
            ),
            isMutationInFlight: viewModel.isEntryEditMutationInFlight,
            errorMessage: viewModel.errorMessage,
            onCancel: { viewModel.cancelEntryEdit() },
            onSave: {
              Task { @MainActor in await viewModel.submitEntryEdit() }
            },
            onDelete: {
              Task { @MainActor in await viewModel.deleteEntryEdit() }
            }
          )
        }
      }
      .sheet(isPresented: $showsSuggestionsReview) {
        suggestionsReview
          .sheet(isPresented: suggestionEditPresentation) {
            suggestionEditor
          }
      }
      .sheet(
        isPresented: Binding(
          get: { !showsSuggestionsReview && viewModel.suggestionEdit != nil },
          set: { if !$0 { viewModel.cancelSuggestionEdit() } }
        )
      ) {
        suggestionEditor
      }
      .sheet(
        isPresented: Binding(
          get: { viewModel.isImportPreviewPresented },
          set: { if !$0 { viewModel.cancelImportPreview() } }
        )
      ) {
        PersonalDictionaryImportPreviewSheet(viewModel: viewModel)
      }
      .fileImporter(
        isPresented: $showsImporter,
        allowedContentTypes: [.fleckDictionary, .json],
        allowsMultipleSelection: false,
        onCompletion: handleImport
      )
      .fileExporter(
        isPresented: $showsDictionaryExporter,
        document: PersonalDictionaryTransferDocument(data: viewModel.canonicalExportData ?? Data()),
        contentType: .fleckDictionary,
        defaultFilename: "Fleck Personal Dictionary.fleckdict",
        onCompletion: handleFileCompletion
      )
      .fileExporter(
        isPresented: $showsCSVExporter,
        document: PersonalDictionaryTransferDocument(data: viewModel.csvExportData ?? Data()),
        contentType: .commaSeparatedText,
        defaultFilename: "Fleck Personal Dictionary Entries.csv",
        onCompletion: handleFileCompletion
      )
      .confirmationDialog(
        viewModel.pendingEntryDeletion.map { "Delete \($0.preferredForm)?" } ?? "Delete this entry?",
        isPresented: Binding(
          get: { viewModel.pendingEntryDeletion != nil },
          set: { if !$0 { viewModel.cancelEntryDeletion() } }
        ),
        titleVisibility: .visible
      ) {
        Button("Delete", role: .destructive) {
          guard let request = viewModel.claimEntryDeletionConfirmation() else { return }
          Task { @MainActor in await viewModel.confirmEntryDeletion(request) }
        }
        .accessibilityIdentifier("settings-vocabulary-delete-confirmation")
        Button("Cancel", role: .cancel) {
          viewModel.cancelEntryDeletion()
        }
        .accessibilityIdentifier("settings-vocabulary-delete-cancellation")
      } message: {
        Text("Fleck will stop applying this vocabulary entry.")
      }
    }

    @ViewBuilder
    private var vocabularyHeader: some View {
      if darkSolid {
        paperHeader
      } else {
        SettingsPageHeader(
          section: .vocabulary,
          title: "Dictionary",
          searchRequest: visibleSearchRequest
        )
      }
    }

    private var paperHeader: some View {
      VStack(alignment: .leading, spacing: 6) {
        Text(SettingsSection.vocabulary.title)
          .modifier(DictionaryPaperText(size: 20, lineHeight: 25, weight: .semibold))
          .foregroundStyle(DictionaryPaper.ink(theme))
          .accessibilityAddTraits(.isHeader)
          .background(SettingsPageHeaderProbe())
          .background(SettingsSearchProbe(identifier: "settings-page-vocabulary"))

        Text(SettingsSection.vocabulary.darkSolidDescription)
          .modifier(DictionaryPaperText(size: 13, lineHeight: 18))
          .foregroundStyle(SettingsPaperStyle.secondary(theme))
          .fixedSize(horizontal: false, vertical: true)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .settingsSearchAnchor(.section(.vocabulary), request: visibleSearchRequest)
    }

    private var dictionaryToolbar: some View {
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 8) {
          suggestionsHeaderAction
          Spacer(minLength: 8)
          searchActions
          addControl
        }

        VStack(alignment: .leading, spacing: 8) {
          HStack(spacing: 8) {
            suggestionsHeaderAction
            Spacer(minLength: 0)
            addControl
          }
          HStack(spacing: 8) {
            Spacer(minLength: 0)
            searchActions
          }
        }
      }
      .frame(maxWidth: .infinity, minHeight: darkSolid ? 27 : 40, alignment: .leading)
    }

    @ViewBuilder
    private var suggestionsHeaderAction: some View {
        if let title = viewModel.suggestionsHeaderActionTitle ?? (darkSolid ? "Review suggestions" : nil) {
          let opensReview = darkSolid && viewModel.filter == .all
          let count = viewModel.suggestions.count
          Button(opensReview ? (count > 0 ? "Suggestions \(count)" : "Suggestions") : title) {
            if opensReview {
              presentAfterClosingOptions {
                showsSuggestionsReview = true
              }
            } else {
              viewModel.filter = viewModel.filter == .suggestions ? .all : .suggestions
            }
          }
          .modifier(DictionaryPaperButton(darkSolid: darkSolid, fallback: .smallBordered))
          .fixedSize(horizontal: true, vertical: false)
          .accessibilityLabel(title)
          .accessibilityHint(
            viewModel.filter == .suggestions
              ? "Returns to all dictionary entries"
              : "Opens the review queue for pending suggestions"
          )
        }
    }

    private var searchActions: some View {
      HStack(spacing: 8) {
        searchControl
        sortControl
        reloadControl
      }
    }

    private var addControl: some View {
      Button("Add entry") {
        presentAfterClosingOptions {
          viewModel.beginAddingEntry()
        }
      }
      .modifier(DictionaryPaperButton(darkSolid: darkSolid, fallback: .largeProminent, primary: true))
      .fixedSize(horizontal: true, vertical: false)
      .accessibilityLabel("Add a new vocabulary word or phrase")
      .accessibilityHint("Opens the vocabulary word editor")
      .settingsSearchAnchor(.vocabularyAdd, request: visibleSearchRequest)
    }

    private var searchControl: some View {
      HStack(spacing: darkSolid ? 0 : 6) {
        searchTrigger
          .opacity(darkSolid && isSearchExpanded ? 0 : 1)
          .frame(width: darkSolid && isSearchExpanded ? 0 : nil)
          .clipped()
          .allowsHitTesting(!darkSolid || !isSearchExpanded)
          .accessibilityHidden(darkSolid && isSearchExpanded)
        if isSearchExpanded {
          searchSurface
            .layoutPriority(-1)
            .transition(
              motion.allowsSpatialMotion(for: searchPresentationSource)
                ? .move(edge: .trailing).combined(with: .opacity)
                : .opacity
            )
        }
      }
    }

    private var searchTrigger: some View {
      Button {
        let isCommandF = NSEvent.modifierFlags.contains(.command)
        guard !hasModalPresentation,
          !isCommandF || !isSettingsSearchFieldFocused
        else { return }
        presentAfterClosingOptions {
          openSearch(source: isCommandF ? .keyboard : .pointer)
        }
      } label: {
        if darkSolid {
          Text("Search")
            .fixedSize(horizontal: true, vertical: false)
        } else {
          Image(systemName: "magnifyingglass")
            .frame(width: 28, height: 28)
            .padding(6)
            .contentShape(Rectangle())
        }
      }
      .modifier(DictionaryPaperButton(darkSolid: darkSolid, fallback: .quiet, minimumTarget: 40))
      .contentShape(Rectangle())
      .focusEffectDisabled()
      .keyboardShortcut("f", modifiers: .command)
      .focused($isSearchTriggerFocused)
      .background {
        if isSearchTriggerFocused {
          RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(Color(nsColor: .unemphasizedSelectedContentBackgroundColor))
          SettingsSearchProbe(identifier: "settings-keyboard-focus-vocabulary-search-trigger")
        }
      }
      .fleckNeutralControlOutline(isFocused: isSearchTriggerFocused, cornerRadius: darkSolid ? 5 : 7)
      .disabled(hasModalPresentation)
      .help("Search vocabulary (⌘F)")
      .accessibilityLabel("Search vocabulary")
      .accessibilityHint("Focuses the vocabulary search field")
      .accessibilityIdentifier("settings-vocabulary-search-trigger")
    }

    private var transferFooter: some View {
      let size = SettingsPaperStyle.scaled(12, for: dynamicTypeSize)
      let shape = RoundedRectangle(cornerRadius: 5)
      return HStack {
        Button {
          guard !transferMenuAnchor.isPresented else { return transferMenuAnchor.dismiss() }
          transferMenuAnchor.present([
            SettingsDropdownItem(title: "Import Vocabulary…", help: "Preview entries before importing") {
              showsImporter = true
            },
            SettingsDropdownItem(
              title: "Export Vocabulary Backup…", help: "Includes saved entries and pending suggestions"
            ) { exportVocabularyBackup() },
            SettingsDropdownItem(
              title: "Export Visible Entries as CSV…", help: "A CSV can’t restore your full vocabulary"
            ) { exportVocabularyCSV() },
          ], edge: .leading)
        } label: {
          Text("Import or export…")
            .font(uiFont.font(size: size))
            .foregroundStyle(DictionaryPaper.ink(theme))
            .padding(.horizontal, 11)
            .frame(minWidth: 133, minHeight: 27)
            .background(DictionaryPaper.button(theme), in: shape)
            .overlay { shape.strokeBorder(DictionaryPaper.edge(theme)).allowsHitTesting(false) }
            .background(SettingsDropdownAnchorView(anchor: transferMenuAnchor).accessibilityHidden(true))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .focused($isOptionsTriggerFocused)
        .accessibilityIdentifier("settings-vocabulary-options-trigger")
        .accessibilityHint("Imports or exports your personal dictionary")
        .id(SettingsSearchTarget.vocabularyTransferFooter)
        .popover(isPresented: optionsPresentation, arrowEdge: .bottom) {
          optionsPopover
            .fleckPopoverTheme(theme)
            .presentationBackground(darkSolid ? DictionaryPaper.menu(theme) : theme.color(.card))
        }
        Spacer(minLength: 0)
        if darkSolid {
          Text(entryCount)
            .modifier(DictionaryPaperText(size: 12, lineHeight: 17))
            .foregroundStyle(SettingsPaperStyle.secondary(theme))
        }
      }
      .frame(maxWidth: .infinity)
    }

    private func exportVocabularyBackup() {
      Task { @MainActor in
        await viewModel.prepareCanonicalExport()
        showsDictionaryExporter = viewModel.canonicalExportData != nil
      }
    }

    private func exportVocabularyCSV() {
      Task { @MainActor in
        await viewModel.prepareCSVExport()
        showsCSVExporter = viewModel.csvExportData != nil
      }
    }

    private var listTitle: String {
      if !viewModel.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        return "Results"
      }
      return viewModel.filter == .suggestions ? "Suggestions" : "Saved entries"
    }

    private var entryCount: String {
      let isReview = viewModel.filter == .suggestions
      let count = isReview ? viewModel.visibleSuggestions.count : viewModel.visibleEntries.count
      let matching = listTitle == "Results" ? "matching " : ""
      let item = isReview ? (count == 1 ? "suggestion" : "suggestions")
        : (count == 1 ? "entry" : "entries")
      return "\(count) \(matching)\(item)"
    }

    private var optionsPopover: some View {
      let importOption = Button("Import Dictionary") {
        presentAfterClosingOptions {
          showsImporter = true
        }
      }
      .modifier(DictionaryPaperButton(darkSolid: darkSolid, fallback: .automatic, menuRow: true))
      .frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityLabel("Import personal dictionary")
      .accessibilityHint("Selects a Fleck dictionary or compatible JSON file to preview")
      .settingsSearchAnchor(.vocabularyImportDictionary, request: optionsSearchRequest)
      return ScrollViewReader { proxy in
        ScrollView {
          VStack(alignment: .leading, spacing: darkSolid ? 4 : 10) {
            Text("Transfer")
              .font(darkSolid ? uiFont.font(size: 12, weight: .semibold) : uiFont.font(.headline))
              .foregroundStyle(darkSolid ? SettingsPaperStyle.secondary(theme) : theme.color(.textPrimary))
              .padding(.horizontal, darkSolid ? 10 : 0)
              .accessibilityAddTraits(.isHeader)
              .settingsSearchAnchor(.vocabularyTransfer, request: optionsSearchRequest)

            if darkSolid { importOption }

            Button("Export Dictionary") {
              presentAfterClosingOptions {
                exportVocabularyBackup()
              }
            }
            .modifier(DictionaryPaperButton(darkSolid: darkSolid, fallback: .automatic, menuRow: true))
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel("Export complete personal dictionary")
            .accessibilityHint("Exports entries and pending suggestions in a restorable format")
            .settingsSearchAnchor(.vocabularyExportDictionary, request: optionsSearchRequest)

            Button("Export Entries (CSV)") {
              presentAfterClosingOptions {
                exportVocabularyCSV()
              }
            }
            .modifier(DictionaryPaperButton(darkSolid: darkSolid, fallback: .automatic, menuRow: true))
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel("Export visible entries as CSV")
            .accessibilityHint("Exports only the currently visible entries")
            .settingsSearchAnchor(.vocabularyExportCSV, request: optionsSearchRequest)

            Text(
              "CSV excludes pending suggestions and cannot restore a complete personal dictionary."
            )
            .fleckUIFont(.caption)
            .foregroundStyle(theme.color(.caption))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, darkSolid ? 10 : 0)

            if !darkSolid { importOption }
          }
          .padding(darkSolid ? 4 : 14)
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onChange(of: optionsScrollRequest?.id, initial: true) { _, _ in
          guard let request = optionsScrollRequest else { return }
          Task { @MainActor in
            await Task.yield()
            guard optionsScrollRequest?.id == request.id else { return }
            proxy.scrollTo(request.anchor, anchor: .center)
            await Task.yield()
            guard optionsScrollRequest?.id == request.id else { return }
            focusedOptionsRevealID = request.id
          }
        }
      }
      .frame(width: darkSolid ? 164 : 280, height: darkSolid ? 165 : 260)
      .modifier(DictionaryPaperMenuSurface(darkSolid: darkSolid))
      .accessibilityIdentifier("settings-vocabulary-options-content")
      .background(SettingsSearchProbe(identifier: "settings-vocabulary-options-content"))
      .onExitCommand {
        guard isOptionsPresented, !hasModalPresentation else { return }
        beginOptionsDismissal(returnFocus: true)
      }
      .onDisappear {
        optionsPopoverDidDisappear()
      }
    }

    private var sortOrdersForCurrentFilter: [SettingsVocabularySortOrder] {
      viewModel.filter == .suggestions
        ? [.aToZ, .zToA]
        : SettingsVocabularySortOrder.allCases
    }

    private var sortOrderForCurrentFilter: SettingsVocabularySortOrder {
      viewModel.filter == .suggestions ? sortOrder.suggestionSortOrder : sortOrder
    }

    private var sortControl: some View {
      Group {
        SettingsPaperMenuSelector(
          title: "Sort vocabulary",
          selection: Binding(
            get: { sortOrderForCurrentFilter },
            set: { order in
              sortOrder = order
              if isSearchExpanded { isSearchFocused = true }
            }
          ),
          options: sortOrdersForCurrentFilter.map { ($0, darkSolid ? $0.paperTitle : $0.rawValue) },
          menuEdge: .trailing
        )
        .frame(height: 40)
      }
      .menuOrder(.fixed)
      .controlSize(.small)
      .focusEffectDisabled()
      .focused($isSortFocused)
      .fleckNeutralControlOutline(isFocused: isSortFocused, cornerRadius: 7)
      .help("Usage reflects saved data, not live dictation.")
      .accessibilityLabel("Sort vocabulary")
      .accessibilityValue(sortOrderForCurrentFilter.rawValue)
      .background(SettingsSearchProbe(identifier: DictionarySearchOutsideClick.sortFrameIdentifier))
      .settingsSearchAnchor(.vocabularySort, request: visibleSearchRequest)
    }

    private var reloadControl: some View {
      Button(action: reloadVocabulary) {
        if isReloading {
          ProgressView()
            .controlSize(.small)
            .frame(width: darkSolid ? 39 : 28, height: darkSolid ? 17 : 28)
            .padding(darkSolid ? 0 : 6)
            .contentShape(Rectangle())
        } else if darkSolid {
          Text("Reload")
            .fixedSize(horizontal: true, vertical: false)
        } else {
          Image(systemName: "arrow.clockwise")
            .frame(width: 28, height: 28)
            .padding(6)
            .contentShape(Rectangle())
        }
      }
      .modifier(DictionaryPaperButton(darkSolid: darkSolid, fallback: .quiet, minimumTarget: 40))
      .contentShape(Rectangle())
      .disabled(isReloading)
      .help("Reload vocabulary")
      .accessibilityLabel("Reload vocabulary")
      .accessibilityValue(isReloading ? "Reloading" : "Ready")
      .accessibilityHint("Loads the latest local vocabulary entries")
      .settingsSearchAnchor(.vocabularyReload, request: visibleSearchRequest)
    }

    @ViewBuilder
    private var messages: some View {
      if isReloading {
        HStack(spacing: 8) {
          ProgressView()
            .controlSize(.small)
          Text("Reloading vocabulary…")
            .foregroundStyle(theme.color(.caption))
        }
        .fleckUIFont(.caption)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Reloading vocabulary")
      } else if let errorMessage = viewModel.errorMessage {
        Label(errorMessage, systemImage: "exclamationmark.triangle")
          .foregroundStyle(theme.color(.error))
          .fleckUIFont(.caption)
          .accessibilityLabel("Personal dictionary error")
          .accessibilityValue(errorMessage)
      } else if let statusMessage = viewModel.statusMessage {
        Label(statusMessage, systemImage: "checkmark.circle")
          .foregroundStyle(theme.color(.caption))
          .fleckUIFont(.caption)
          .accessibilityLabel("Personal dictionary status")
          .accessibilityValue(statusMessage)
      }
    }

    private var listSurface: some View {
      let card = RoundedRectangle(cornerRadius: darkSolid ? 9 : 12, style: .continuous)
      return VStack(alignment: .leading, spacing: 0) {
        if viewModel.filter == .suggestions {
          if sortedSuggestions.isEmpty {
            emptyState
          } else {
            ForEach(Array(sortedSuggestions.enumerated()), id: \.element.id) { index, suggestion in
              suggestionRow(suggestion, expectedRevision: viewModel.revision)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
              if index < sortedSuggestions.count - 1 {
                Divider().padding(.leading, 12)
              }
            }
          }
        } else if sortedEntries.isEmpty {
          emptyState
        } else {
          ForEach(Array(sortedEntries.enumerated()), id: \.element.id) { index, entry in
            entryRow(entry, expectedRevision: viewModel.revision)
              .overlay(alignment: .bottom) {
                if darkSolid && index < sortedEntries.count - 1 {
                  DictionaryPaper.divider(theme).allowsHitTesting(false)
                }
              }
            if !darkSolid && index < sortedEntries.count - 1 {
              Divider().padding(.leading, 12)
            }
          }
        }
      }
      .padding(.vertical, darkSolid && viewModel.filter == .all ? 1 : 0)
      .frame(maxWidth: .infinity, alignment: .topLeading)
      .background(darkSolid ? SettingsPaperStyle.group(theme) : Color(nsColor: .controlBackgroundColor),
        in: card)
      .overlay {
        card.strokeBorder(darkSolid && !theme.increasedContrast ? SettingsPaperStyle.groupEdge(theme)
          : Color(nsColor: .separatorColor).opacity(0.65), lineWidth: darkSolid ? 1 : 0.8)
          .allowsHitTesting(false)
      }
      .clipShape(card)
    }

    private var sortedEntries: [PersonalDictionaryEntry] {
      sortOrder.sorted(
        viewModel.visibleEntries,
        by: \.preferredForm,
        id: \.id,
        priority: \.isPriority,
        usage: \.usage
      )
    }

    private var sortedSuggestions: [PersonalDictionarySuggestion] {
      sortOrderForCurrentFilter.sorted(
        viewModel.visibleSuggestions,
        by: \.preferredForm,
        id: \.id
      )
    }

    @ViewBuilder
    private var emptyState: some View {
      if darkSolid && viewModel.filter == .all {
        let isSearching = listTitle == "Results"
        VStack(alignment: .leading, spacing: 4) {
          Text(isSearching ? "No matches" : "No saved entries")
            .modifier(DictionaryPaperText(size: 13, lineHeight: 18, weight: .semibold))
            .foregroundStyle(DictionaryPaper.ink(theme))
          Text(isSearching ? "Try another word or clear the search." : "Add a word, phrase, or correction.")
            .modifier(DictionaryPaperText(size: 12, lineHeight: 17))
            .foregroundStyle(SettingsPaperStyle.secondary(theme))
        }
        .padding(.horizontal, 17)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 74, alignment: .leading)
      } else {
        Group {
          if viewModel.filter == .suggestions {
            Text(viewModel.suggestions.isEmpty ? "No suggestions to review"
              : "No suggestions match your search. Clear search to review the queue.")
          } else if viewModel.entries.isEmpty {
            Text("No saved entries. Add a word, phrase, or correction.")
          } else if !viewModel.query.isEmpty {
            Text("No matching entries. Clear search or add an entry.")
          }
        }
        .fleckUIFont(.callout)
        .foregroundStyle(theme.color(.textSecondary))
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
    }

    private func entryRow(
      _ entry: PersonalDictionaryEntry,
      expectedRevision: UInt64
    ) -> some View {
      PersonalDictionaryEntryRow(
        entry: entry,
        title: entryTitle(entry),
        accessibilityValue: entryAccessibilityValue(entry),
        onEdit: { viewModel.beginEditingEntry(entry) },
        onDelete: { viewModel.requestEntryDeletion(entry, expectedRevision: expectedRevision) },
        onPriorityToggle: { priority in
          Task { @MainActor in
            await viewModel.setPriority(
              priority,
              id: entry.id,
              expectedRevision: expectedRevision
            )
          }
        }
      )
    }

    private func entryTitle(_ entry: PersonalDictionaryEntry) -> String {
      entry.aliases.first.map { first in
        let remaining = entry.aliases.count - 1
        let summary = remaining > 0 ? "\(first) +\(remaining) more" : first
        return "\(summary) → \(entry.preferredForm)"
      } ?? entry.preferredForm
    }

    private func entryAccessibilityValue(_ entry: PersonalDictionaryEntry) -> String {
      var values: [String]
      if entry.aliases.isEmpty {
        values = ["Preferred form \(entry.preferredForm)"]
      } else {
        values = [
          "Misheard spellings \(entry.aliases.joined(separator: ", "))",
          "Desired spelling \(entry.preferredForm)",
        ]
      }
      values.append(entry.isEnabled ? "Enabled" : "Disabled")
      if entry.isPriority {
        values.append("Prioritized")
      }
      return values.joined(separator: ", ")
    }

    private var suggestionEditPresentation: Binding<Bool> {
      Binding(
        get: { viewModel.suggestionEdit != nil },
        set: { if !$0 { viewModel.cancelSuggestionEdit() } }
      )
    }

    private var suggestionEditor: some View {
      PersonalDictionarySuggestionEditSheet(
        preferredForm: $viewModel.suggestionEditPreferredForm,
        aliases: $viewModel.suggestionEditAliases,
        errorMessage: viewModel.errorMessage,
        statusMessage: viewModel.statusMessage,
        onCancel: { viewModel.cancelSuggestionEdit() },
        onSubmit: {
          Task { @MainActor in await viewModel.submitSuggestionEdit() }
        }
      )
    }

    private var suggestionsReview: some View {
      let query = viewModel.query.trimmingCharacters(in: .whitespacesAndNewlines)
      let locale = Locale(identifier: "en_US_POSIX")
      let visible = viewModel.suggestions.filter { suggestion in
        query.isEmpty || ([suggestion.preferredForm] + suggestion.observedForms).contains {
          $0.range(of: query, options: .caseInsensitive, locale: locale) != nil
        }
      }
      let suggestions = sortOrder.suggestionSortOrder.sorted(visible, by: \.preferredForm, id: \.id)
      let count = suggestions.count
      let rows = VStack(alignment: .leading, spacing: 0) {
        if suggestions.isEmpty {
          VStack(alignment: .leading, spacing: 4) {
            Text(viewModel.suggestions.isEmpty ? "No suggestions to review" : "No matches")
              .modifier(DictionaryPaperText(size: 13, lineHeight: 18, weight: .semibold))
              .foregroundStyle(DictionaryPaper.ink(theme))
            Text(viewModel.suggestions.isEmpty ? "New suggestions appear here."
              : "Try another word or clear the search.")
              .modifier(DictionaryPaperText(size: 12, lineHeight: 17))
              .foregroundStyle(SettingsPaperStyle.secondary(theme))
          }
          .padding(12)
          .frame(maxWidth: .infinity, minHeight: 78, alignment: .leading)
        } else {
          ForEach(Array(suggestions.enumerated()), id: \.element.id) { index, suggestion in
            suggestionRow(suggestion, expectedRevision: viewModel.revision, inReview: true)
            if index < count - 1 { DictionaryPaper.divider(theme) }
          }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      return DictionaryPaperPanel(
        title: "Review suggestions",
        subtitle: "\(count) \(count == 1 ? "suggestion" : "suggestions")",
        width: 482
      ) {
        messages
        ViewThatFits(in: .vertical) {
          rows
          ScrollView { rows }
        }
        .frame(maxHeight: 320)
        .background(SettingsPaperStyle.chrome(theme), in: RoundedRectangle(cornerRadius: 7))
        .overlay {
          RoundedRectangle(cornerRadius: 7)
            .strokeBorder(SettingsPaperStyle.groupEdge(theme), lineWidth: 1)
            .allowsHitTesting(false)
        }
      } actions: {
        Spacer()
        Button("Done") { showsSuggestionsReview = false }
          .keyboardShortcut(.cancelAction)
          .modifier(DictionaryPaperButton(darkSolid: true, fallback: .automatic, horizontalInset: 13))
      }
    }

    private func suggestionRow(
      _ suggestion: PersonalDictionarySuggestion,
      expectedRevision: UInt64,
      inReview: Bool = false
    ) -> some View {
      let approve: () -> Void = {
        Task { @MainActor in
          await viewModel.approveSuggestion(id: suggestion.id, expectedRevision: expectedRevision)
        }
      }
      let add = Button("Add", action: approve)
        .modifier(DictionaryPaperButton(
          darkSolid: true, fallback: .automatic, primary: true, horizontalInset: 13
        ))
        .accessibilityLabel("Approve \(suggestion.preferredForm)")
        .accessibilityHint("Adds this suggestion to the dictionary")
      let dismiss = Button("Dismiss", role: .destructive) {
        Task { @MainActor in
          await viewModel.dismissSuggestion(id: suggestion.id, expectedRevision: expectedRevision)
        }
      }
      .modifier(DictionaryPaperButton(darkSolid: inReview, fallback: .automatic, horizontalInset: 13))
      .accessibilityLabel("Dismiss \(suggestion.preferredForm)")
      .accessibilityHint("Removes this pending suggestion")
      let edit = Button("Edit and Approve") {
        viewModel.beginEditingSuggestion(suggestion)
      }
      .modifier(DictionaryPaperButton(darkSolid: inReview, fallback: .automatic, horizontalInset: 13))
      .accessibilityLabel("Edit and approve \(suggestion.preferredForm)")
      .accessibilityHint("Reviews the preferred form and aliases before adding")

      return Group {
        if inReview {
          ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
              reviewSuggestionTitle(suggestion)
              Spacer(minLength: 0)
              HStack(spacing: 6) {
                edit
                dismiss
                add
              }
            }
            VStack(alignment: .leading, spacing: 6) {
              reviewSuggestionTitle(suggestion)
              HStack(spacing: 6) {
                Spacer(minLength: 0)
                edit
                dismiss
                add
              }
            }
          }
          .padding(.horizontal, 10)
          .padding(.vertical, 9)
        } else {
          VStack(alignment: .leading, spacing: 6) {
            Text(suggestion.preferredForm)
              .fixedSize(horizontal: false, vertical: true)
            if !suggestion.observedForms.isEmpty {
              Text(suggestion.observedForms.joined(separator: ", "))
                .fleckUIFont(.caption)
                .foregroundStyle(theme.color(.caption))
                .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
              Button("Approve", action: approve)
                .accessibilityLabel("Approve \(suggestion.preferredForm)")
                .accessibilityHint("Adds this suggestion to the dictionary")
              edit
              dismiss
            }
          }
          .padding(.vertical, 8)
        }
      }
      .accessibilityElement(children: .contain)
    }

    private func reviewSuggestionTitle(_ suggestion: PersonalDictionarySuggestion) -> some View {
      VStack(alignment: .leading, spacing: 2) {
        Text(suggestion.preferredForm)
          .modifier(DictionaryPaperText(size: 13, lineHeight: 18, weight: .semibold))
          .foregroundStyle(DictionaryPaper.ink(theme))
        Text(suggestion.observedForms.isEmpty ? "Preferred spelling"
          : "Replaces: \(suggestion.observedForms.joined(separator: ", "))")
          .modifier(DictionaryPaperText(size: 12, lineHeight: 17))
          .foregroundStyle(SettingsPaperStyle.secondary(theme))
      }
      .fixedSize(horizontal: false, vertical: true)
    }

    private var searchSurface: some View {
      let shape = RoundedRectangle(cornerRadius: darkSolid ? 5 : 8, style: .continuous)
      let focusedEdge = theme.increasedContrast ? DictionaryPaper.fieldFocus(theme) : DictionaryPaper.searchFocus(theme)
      let placeholder = Text("Search vocabulary").font(uiFont.font(size: 9))
      return HStack(spacing: 7) {
        Image(systemName: "magnifyingglass")
          .font(.system(size: 11))
          .foregroundStyle(theme.color(.textSecondary))
          .background(SettingsSearchProbe(identifier: "settings-vocabulary-search-magnifier"))
          .accessibilityHidden(true)
        TextField("Search vocabulary", text: $viewModel.query, prompt: placeholder.foregroundStyle(Color.clear))
          .textFieldStyle(.plain)
          .fleckEditableTextPointer()
          .font(darkSolid ? uiFont.font(size: 12) : nil)
          .frame(minWidth: 0, maxWidth: .infinity)
          .overlay(alignment: .leading) {
            if viewModel.query.isEmpty {
              placeholder
                .foregroundStyle(theme.color(.textSecondary))
                .lineLimit(1)
                .background(SettingsSearchProbe(identifier: "settings-vocabulary-search-placeholder"))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
          }
          .focused($isSearchFocused)
          .accessibilityLabel("Search vocabulary")
          .accessibilityValue(viewModel.query.isEmpty ? "No search" : viewModel.query)
          .accessibilityHint("Searches saved words and corrections")
          .settingsSearchAnchor(.vocabularySearch, request: visibleSearchRequest)
          .accessibilityIdentifier("settings-vocabulary-local-search-field")
        Button {
          viewModel.query = ""
          isSearchFocused = true
        } label: {
          Image(systemName: "xmark")
            .font(darkSolid ? .system(size: 10, weight: .semibold) : nil)
            .foregroundStyle(darkSolid ? SettingsPaperStyle.glyph(theme) : Color.primary)
        }
        .buttonStyle(.plain)
        .help("Clear search")
        .accessibilityLabel("Clear vocabulary search")
        .accessibilityHint("Shows all saved entries and keeps search open")
        .opacity(viewModel.query.isEmpty ? 0 : 1)
        .disabled(viewModel.query.isEmpty)
        .accessibilityHidden(viewModel.query.isEmpty)
      }
      .frame(maxWidth: .infinity)
      .padding(.horizontal, 8)
      .modifier(DictionaryPaperSearchSize(darkSolid: darkSolid))
      .background(darkSolid ? DictionaryPaper.menu(theme) : Color(nsColor: .controlBackgroundColor), in: shape)
      .overlay {
        shape.strokeBorder(
          darkSolid ? (isSearchFocused ? focusedEdge : DictionaryPaper.edge(theme))
            : Color(nsColor: .separatorColor).opacity(0.65),
          lineWidth: darkSolid ? 1 : 0.8
        )
        .allowsHitTesting(false)
      }
      .clipped()
      .background(SettingsSearchProbe(identifier: "settings-vocabulary-local-search-field"))
      .background(DictionarySearchOutsideClick().accessibilityHidden(true))
    }

    private var hasModalPresentation: Bool {
      viewModel.entryEdit != nil
        || showsSuggestionsReview
        || viewModel.suggestionEdit != nil
        || viewModel.pendingEntryDeletion != nil
        || viewModel.isEntryDeletionInFlight
        || viewModel.isImportPreviewPresented
        || showsImporter
        || showsDictionaryExporter
        || showsCSVExporter
    }

    private var isSettingsSearchFieldFocused: Bool {
      guard let window = NSApp.keyWindow,
        let searchField = settingsSearchField(in: window.contentView)
      else { return false }
      if window.firstResponder === searchField { return true }
      guard let fieldEditor = searchField.currentEditor() else { return false }
      return window.firstResponder === fieldEditor
    }

    private func settingsSearchField(in view: NSView?) -> NSSearchField? {
      guard let view else { return nil }
      if let searchField = view as? NSSearchField,
        searchField.accessibilityIdentifier() == "settings-search-field"
      {
        return searchField
      }
      for subview in view.subviews {
        if let searchField = settingsSearchField(in: subview) {
          return searchField
        }
      }
      return nil
    }

    private var visibleSearchRequest: SettingsSearchRequest? {
      guard isViewPresent,
        selectedSection == .vocabulary,
        !hasModalPresentation,
        searchRequest?.id == pageScrollReadyRequestID
      else { return nil }
      return searchRequest
    }

    private var optionsSearchRequest: SettingsSearchRequest? {
      guard isViewPresent,
        selectedSection == .vocabulary,
        !hasModalPresentation,
        let request = searchRequest,
        request.id == focusedOptionsRevealID
      else { return nil }
      return request
    }

    private var optionsScrollRequest: SettingsSearchRequest? {
      guard isViewPresent,
        selectedSection == .vocabulary,
        !hasModalPresentation,
        let request = searchRequest,
        request.id == activeOptionsRevealID
      else { return nil }
      return request
    }

    private func revealSearchTarget() {
      guard isViewPresent, selectedSection == .vocabulary else { return }
      guard let request = searchRequest else {
        deferredSearchRequest = nil
        activeOptionsRevealID = nil
        return
      }
      guard request.target.usesVocabularyFocusLifecycle else {
        deferredSearchRequest = nil
        activeOptionsRevealID = nil
        return
      }
      guard pageScrollReadyRequestID == request.id else {
        deferredSearchRequest = request
        activeOptionsRevealID = nil
        focusedOptionsRevealID = nil
        return
      }
      guard !hasModalPresentation else {
        deferredSearchRequest = request
        activeOptionsRevealID = nil
        focusedOptionsRevealID = nil
        return
      }

      deferredSearchRequest = nil
      switch request.anchor {
      case .vocabularySearch:
        presentAfterClosingOptions {
          openSearch(source: .keyboard)
        }
      case .section(.vocabulary), .vocabularyAdd:
        dismissOptionsForNewPresentation()
        isSearchFocused = false
      case .vocabularySort, .vocabularyReload:
        isSearchFocused = false
        dismissOptionsForNewPresentation()
      case .vocabularyTransfer, .vocabularyExportDictionary, .vocabularyExportCSV,
        .vocabularyImportDictionary:
        isSearchFocused = false
        activeOptionsRevealID = request.id
        focusedOptionsRevealID = nil
        isOptionsPresented = true
      default:
        break
      }
    }

    private func revealDeferredSearchTarget() {
      guard let deferredSearchRequest,
        deferredSearchRequest.id == searchRequest?.id
      else {
        deferredSearchRequest = nil
        return
      }
      self.deferredSearchRequest = nil
      revealSearchTarget()
    }

    private func dismissOptionsForNewPresentation() {
      activeOptionsRevealID = nil
      focusedOptionsRevealID = nil
      guard isOptionsPresented else { return }
      beginOptionsDismissal(returnFocus: false)
    }

    private func presentAfterClosingOptions(_ presentation: @escaping () -> Void) {
      guard isOptionsPresented else {
        guard isViewPresent, selectedSection == .vocabulary, !hasModalPresentation else {
          return
        }
        presentation()
        return
      }
      searchPresentationGeneration += 1
      presentationGeneration += 1
      pendingOptionsPresentation = presentation
      pendingOptionsPresentationGeneration = presentationGeneration
      pendingOptionsPresentationRequestID = searchRequest?.id
      beginOptionsDismissal(returnFocus: false)
    }

    private var optionsPresentation: Binding<Bool> {
      Binding(
        get: { isOptionsPresented },
        set: { isPresented in
          guard isPresented != isOptionsPresented else { return }
          if isPresented {
            isOptionsPresented = true
          } else {
            beginOptionsDismissal(returnFocus: false)
          }
        }
      )
    }

    private func beginOptionsDismissal(returnFocus: Bool) {
      optionsDismissalGeneration = presentationGeneration
      optionsDismissalRequestID = searchRequest?.id
      returnsFocusAfterOptionsDismissal = returnFocus
      isOptionsPresented = false
    }

    private func optionsPopoverDidDisappear() {
      let presentation = pendingOptionsPresentation
      let queuedGeneration = pendingOptionsPresentationGeneration
      let queuedRequestID = pendingOptionsPresentationRequestID
      clearPendingOptionsPresentation()

      let dismissalGeneration = optionsDismissalGeneration
      let dismissalRequestID = optionsDismissalRequestID
      let shouldReturnFocus = returnsFocusAfterOptionsDismissal
      optionsDismissalGeneration = nil
      optionsDismissalRequestID = nil
      returnsFocusAfterOptionsDismissal = false

      guard isViewPresent, selectedSection == .vocabulary else { return }
      if let presentation {
        guard queuedGeneration == presentationGeneration,
          queuedRequestID == searchRequest?.id,
          !hasModalPresentation
        else { return }
        presentation()
        return
      }
      guard shouldReturnFocus,
        dismissalGeneration == self.presentationGeneration,
        dismissalRequestID == searchRequest?.id,
        !hasModalPresentation
      else { return }
      isOptionsTriggerFocused = true
    }

    private func clearPendingOptionsPresentation() {
      pendingOptionsPresentation = nil
      pendingOptionsPresentationGeneration = nil
      pendingOptionsPresentationRequestID = nil
    }

    private func openSearch(source: AppInteractionSource) {
      searchPresentationGeneration += 1
      presentationGeneration += 1
      searchPresentationSource = source
      isOptionsTriggerFocused = false
      withAnimation(motion.presentationAnimation(for: source)) {
        isSearchExpanded = true
        isSearchFocused = true
      }
    }

    private func closeSearch(source: AppInteractionSource) {
      searchPresentationGeneration += 1
      searchPresentationSource = source
      withAnimation(motion.presentationAnimation(for: source)) {
        isSearchExpanded = false
        isSearchFocused = false
      }
      isSearchTriggerFocused = true
      clearSearchQueryAfterTeardown()
    }

    private func clearSearchQueryAfterTeardown() {
      let generation = searchPresentationGeneration
      let requestID = searchRequest?.id
      let viewModel = viewModel
      Task { @MainActor in
        await Task.yield()
        guard generation == searchPresentationGeneration,
          requestID == searchRequest?.id,
          isViewPresent,
          selectedSection == .vocabulary,
          !isSearchExpanded
        else { return }
        viewModel.query = ""
      }
    }

    private func reloadVocabulary() {
      guard !isReloading else { return }
      isReloading = true
      Task { @MainActor in
        await viewModel.load()
        isReloading = false
      }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
      switch result {
      case .success(let urls):
        guard let url = urls.first else { return }
        guard url.startAccessingSecurityScopedResource() else {
          viewModel.handleFileOperationFailure(CocoaError(.fileReadNoPermission))
          return
        }
        defer { url.stopAccessingSecurityScopedResource() }
        do {
          let fileSize = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
          guard let fileSize, fileSize <= maximumTransferBytes else {
            throw PersonalDictionaryStoreError.fileTooLarge
          }
          let data = try Data(contentsOf: url, options: .mappedIfSafe)
          guard data.count <= maximumTransferBytes else {
            throw PersonalDictionaryStoreError.fileTooLarge
          }
          Task { @MainActor in await viewModel.previewCanonicalImport(data) }
        } catch {
          viewModel.handleFileOperationFailure(error)
        }
      case .failure(let error):
        viewModel.handleFileOperationFailure(error)
      }
    }

    private func handleFileCompletion(_ result: Result<URL, Error>) {
      if case .failure(let error) = result {
        viewModel.handleFileOperationFailure(error)
      }
    }
  }

  private enum DictionaryPaper {
    static func ink(_ theme: FleckThemeSnapshot) -> Color {
      SettingsPaperStyle.color(Color(nsColor: NSColor(hex: "#ECECEA")!), fallback: .textPrimary, theme: theme)
    }
    static func label(_ theme: FleckThemeSnapshot) -> Color {
      SettingsPaperStyle.color(Color(nsColor: NSColor(hex: "#D8D8D5")!), fallback: .textSecondary, theme: theme)
    }
    static func dividerInk(_ theme: FleckThemeSnapshot) -> Color {
      SettingsPaperStyle.color(Color(nsColor: NSColor(hex: "#3C3C3C")!), fallback: .border, theme: theme)
    }
    static func button(_ theme: FleckThemeSnapshot) -> Color {
      SettingsPaperStyle.color(Color(nsColor: NSColor(hex: "#3A3A3A")!), fallback: .raised, theme: theme)
    }
    static func edge(_ theme: FleckThemeSnapshot) -> Color {
      SettingsPaperStyle.color(Color(nsColor: NSColor(hex: "#505050")!), fallback: .border, theme: theme)
    }
    static func primaryEdge(_ theme: FleckThemeSnapshot) -> Color {
      SettingsPaperStyle.color(Color(nsColor: NSColor(hex: "#777777")!), fallback: .focusRing, theme: theme)
    }
    static func fieldFocus(_ theme: FleckThemeSnapshot) -> Color {
      SettingsPaperStyle.color(Color(nsColor: NSColor(hex: "#898987")!), fallback: .focusRing, theme: theme)
    }
    static func searchFocus(_ theme: FleckThemeSnapshot) -> Color {
      SettingsPaperStyle.color(Color(nsColor: NSColor(hex: "#787878")!), fallback: .focusRing, theme: theme)
    }
    static func menu(_ theme: FleckThemeSnapshot) -> Color {
      SettingsPaperStyle.color(Color(nsColor: NSColor(hex: "#303030")!), fallback: .raised, theme: theme)
    }
    static func menuSelection(_ theme: FleckThemeSnapshot) -> Color {
      SettingsPaperStyle.color(Color(nsColor: NSColor(hex: "#414141")!), fallback: .hoverFill, theme: theme)
    }

    static func divider(_ theme: FleckThemeSnapshot) -> some View {
      Rectangle().fill(dividerInk(theme)).frame(height: 1).accessibilityHidden(true)
    }
  }

  private struct DictionaryPaperText: ViewModifier {
    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let size: CGFloat
    let lineHeight: CGFloat
    var weight: Font.Weight = .regular

    func body(content: Content) -> some View {
      content
        .font(uiFont.font(size: SettingsPaperStyle.scaled(size, for: dynamicTypeSize), weight: weight))
        .frame(minHeight: SettingsPaperStyle.scaled(lineHeight, for: dynamicTypeSize))
    }
  }

  private struct DictionaryPaperButton: ViewModifier {
    enum Fallback {
      case automatic, quiet, smallBordered, largeProminent, prominent
    }

    let darkSolid: Bool
    let fallback: Fallback
    var primary = false
    var horizontalInset: CGFloat = 11
    var menuRow = false
    var minimumTarget: CGFloat? = nil

    @ViewBuilder
    func body(content: Content) -> some View {
      if darkSolid {
        content.buttonStyle(PaperStyle(
          primary: primary, horizontalInset: horizontalInset, menuRow: menuRow,
          minimumTarget: minimumTarget
        ))
      } else {
        switch fallback {
        case .automatic:
          content
        case .quiet:
          content.buttonStyle(FleckQuietButtonStyle(cornerRadius: 7))
        case .smallBordered:
          content.fleckUIFont(.footnote, weight: .medium).buttonStyle(.bordered).controlSize(.small)
        case .largeProminent:
          content.buttonStyle(.borderedProminent).controlSize(.large)
        case .prominent:
          content.buttonStyle(.borderedProminent)
        }
      }
    }

    private struct PaperStyle: ButtonStyle {
      let primary: Bool
      let horizontalInset: CGFloat
      let menuRow: Bool
      let minimumTarget: CGFloat?

      func makeBody(configuration: Configuration) -> some View {
        StyledButton(
          configuration: configuration, primary: primary, horizontalInset: horizontalInset,
          menuRow: menuRow, minimumTarget: minimumTarget
        )
      }
    }

    private struct StyledButton: View {
      @Environment(\.isEnabled) private var isEnabled
      @State private var isHovered = false
      let configuration: ButtonStyleConfiguration
      let primary: Bool
      let horizontalInset: CGFloat
      let menuRow: Bool
      let minimumTarget: CGFloat?

      var body: some View {
        configuration.label
          .modifier(DictionaryPaperButtonLabel(
            primary: primary, horizontalInset: horizontalInset, menuRow: menuRow,
            highlighted: isEnabled && isHovered, pressed: isEnabled && configuration.isPressed
          ))
          .frame(minWidth: minimumTarget, minHeight: minimumTarget)
          .contentShape(Rectangle())
          .opacity(isEnabled ? 1 : 0.55)
          .onHover { isHovered = $0 }
      }
    }
  }

  private struct DictionaryPaperButtonLabel: ViewModifier {
    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let primary: Bool
    let horizontalInset: CGFloat
    let menuRow: Bool
    let highlighted: Bool
    let pressed: Bool

    func body(content: Content) -> some View {
      let shape = RoundedRectangle(cornerRadius: menuRow ? 4 : 5)
      let colors = primary && !menuRow
        ? SettingsPaperStyle.primaryButtonColors(theme, highlighted: highlighted, pressed: pressed)
        : nil
      let fill = colors.map { Color(nsColor: $0.fill) } ?? DictionaryPaper.button(theme)
      let ink = colors.map { Color(nsColor: $0.ink) } ?? DictionaryPaper.ink(theme)
      return content
        .font(uiFont.font(
          size: SettingsPaperStyle.scaled(12, for: dynamicTypeSize),
          weight: primary ? .semibold : .regular
        ))
        .foregroundStyle(ink)
        .padding(.horizontal, menuRow ? 10 : horizontalInset)
        .frame(minHeight: menuRow ? 26 : 27)
        .frame(maxWidth: menuRow ? .infinity : nil, alignment: menuRow ? .leading : .center)
        .background(menuRow ? Color.clear : fill, in: shape)
        .overlay {
          if colors == nil {
            shape.fill(Color.white.opacity(pressed ? 0.15 : highlighted ? 0.07 : 0))
              .allowsHitTesting(false)
          }
          if !menuRow {
            shape.strokeBorder(
              primary || theme.increasedContrast ? DictionaryPaper.primaryEdge(theme) : DictionaryPaper.edge(theme)
            )
            .allowsHitTesting(false)
          }
        }
    }
  }

  private struct DictionaryPaperMenuSurface: ViewModifier {
    @Environment(\.fleckThemeSnapshot) private var theme
    let darkSolid: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
      if darkSolid {
        let shape = RoundedRectangle(cornerRadius: 7)
        content
          .background(DictionaryPaper.menu(theme), in: shape)
          .overlay { shape.strokeBorder(DictionaryPaper.edge(theme)).allowsHitTesting(false) }
      } else {
        content
      }
    }
  }

  private struct DictionaryPaperSearchSize: ViewModifier {
    let darkSolid: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
      if darkSolid {
        content.frame(minWidth: 80, maxWidth: 150, minHeight: 27)
      } else {
        content.frame(minWidth: 64, maxWidth: 164, minHeight: 32, maxHeight: 32)
      }
    }
  }

  private struct DictionarySearchOutsideClick: NSViewRepresentable {
    static let sortFrameIdentifier = "settings-vocabulary-sort-frame"

    func makeNSView(context: Context) -> SearchBoundsView { SearchBoundsView() }

    func updateNSView(_ view: SearchBoundsView, context: Context) {}

    final class SearchBoundsView: NSView {
      @MainActor
      private final class SortFocusReturn {
        enum Phase {
          case pressed
          case tracking(NSMenu)
          case dismissed
        }

        weak var field: NSTextField?
        let selection: NSRange
        let pressTimestamp: TimeInterval
        var phase: Phase = .pressed

        init(field: NSTextField, selection: NSRange, pressTimestamp: TimeInterval) {
          self.field = field
          self.selection = selection
          self.pressTimestamp = pressTimestamp
        }
      }

      private var monitor: Any?
      private var menuObservers: [NSObjectProtocol] = []
      private var sortFocusReturn: SortFocusReturn?

      override func hitTest(_ point: NSPoint) -> NSView? { nil }

      override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let monitor {
          NSEvent.removeMonitor(monitor)
          self.monitor = nil
        }
        let center = NotificationCenter.default
        menuObservers.forEach { center.removeObserver($0) }
        menuObservers.removeAll()
        sortFocusReturn = nil
        guard window != nil else { return }
        menuObservers.append(center.addObserver(
          forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil
        ) { [weak self] notification in
          nonisolated(unsafe) let menu = notification.object as? NSMenu
          MainActor.assumeIsolated {
            guard let self, let menu, let focus = self.sortFocusReturn,
              case .pressed = focus.phase
            else { return }
            focus.phase = .tracking(menu)
          }
        })
        menuObservers.append(center.addObserver(
          forName: NSMenu.didEndTrackingNotification, object: nil, queue: nil
        ) { [weak self] notification in
          nonisolated(unsafe) let menu = notification.object as? NSMenu
          MainActor.assumeIsolated {
            guard let self, let menu, let focus = self.sortFocusReturn,
              case .tracking(let trackedMenu) = focus.phase, menu === trackedMenu
            else { return }
            guard let event = NSApp.currentEvent, event.type == .keyDown,
              event.keyCode == UInt16(kVK_Escape), event.timestamp >= focus.pressTimestamp
            else {
              self.sortFocusReturn = nil
              return
            }
            focus.phase = .dismissed
            RunLoop.main.perform(inModes: [.default]) { [weak self, weak focus] in
              MainActor.assumeIsolated {
                guard let focus else { return }
                self?.restoreEditingAfterSort(focus)
              }
            }
          }
        })
        monitor = NSEvent.addLocalMonitorForEvents(
          matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseUp, .keyDown]
        ) { [weak self] event in
          let type = event.type
          let location = event.locationInWindow
          let windowNumber = event.windowNumber
          let timestamp = event.timestamp
          MainActor.assumeIsolated {
            self?.handleEvent(type, at: location, windowNumber: windowNumber, timestamp: timestamp)
          }
          return event
        }
      }

      private func handleEvent(
        _ type: NSEvent.EventType, at location: NSPoint, windowNumber: Int, timestamp: TimeInterval
      ) {
        if let focus = sortFocusReturn {
          if case .tracking = focus.phase { return }
          if type == .leftMouseUp {
            guard case .pressed = focus.phase else { return }
            if let window, window.windowNumber == windowNumber,
              let contentView = window.contentView, containsSortTarget(at: location, in: contentView)
            {
              return
            }
            sortFocusReturn = nil
            return
          }
          if type == .keyDown, window?.windowNumber == windowNumber {
            restoreEditingAfterSort(focus)
          }
          sortFocusReturn = nil
        }
        guard type != .keyDown, type != .leftMouseUp,
          let window, window.windowNumber == windowNumber,
          !bounds.contains(convert(location, from: nil)),
          let editor = window.firstResponder as? NSTextView, editor.isFieldEditor,
          let field = editor.delegate as? NSTextField, field.currentEditor() === editor,
          field.window === window
        else { return }
        let fieldCenter = NSPoint(x: field.bounds.midX, y: field.bounds.midY)
        guard bounds.contains(convert(fieldCenter, from: field)) else { return }
        if type == .leftMouseDown, window.isKeyWindow,
          let contentView = window.contentView, containsSortTarget(at: location, in: contentView)
        {
          sortFocusReturn = SortFocusReturn(
            field: field, selection: editor.selectedRange(), pressTimestamp: timestamp
          )
        }
        window.makeFirstResponder(nil)
      }

      private func restoreEditingAfterSort(_ focus: SortFocusReturn) {
        guard sortFocusReturn === focus, case .dismissed = focus.phase else { return }
        sortFocusReturn = nil
        guard let window, let field = focus.field, field.window === window, window.isKeyWindow,
          !field.isHiddenOrHasHiddenAncestor
        else { return }
        if let editor = window.firstResponder as? NSTextView, editor.isFieldEditor { return }
        guard window.makeFirstResponder(field),
          let editor = field.currentEditor() as? NSTextView
        else { return }
        if NSMaxRange(focus.selection) <= editor.string.utf16.count {
          editor.setSelectedRange(focus.selection)
        }
      }

      private func containsSortTarget(at location: NSPoint, in view: NSView) -> Bool {
        guard !view.isHidden else { return false }
        if let probe = view as? SettingsSearchProbe.ProbeView,
          probe.probeIdentifier == DictionarySearchOutsideClick.sortFrameIdentifier
        {
          return probe.bounds.contains(probe.convert(location, from: nil))
        }
        return view.subviews.contains { containsSortTarget(at: location, in: $0) }
      }
    }
  }

  private struct DictionaryPaperPanel<Fields: View, Actions: View>: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    let title: String
    let subtitle: String
    let width: CGFloat
    @ViewBuilder let fields: Fields
    @ViewBuilder let actions: Actions

    var body: some View {
      let shape = RoundedRectangle(cornerRadius: 12)
      VStack(alignment: .leading, spacing: 0) {
        VStack(alignment: .leading, spacing: 4) {
          Text(title)
            .modifier(DictionaryPaperText(size: 16, lineHeight: 21, weight: .semibold))
            .foregroundStyle(DictionaryPaper.ink(theme))
            .accessibilityAddTraits(.isHeader)
          Text(subtitle)
            .modifier(DictionaryPaperText(size: 12, lineHeight: 17))
            .foregroundStyle(SettingsPaperStyle.secondary(theme))
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 12)

        DictionaryPaper.divider(theme)
        VStack(alignment: .leading, spacing: 10) { fields }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 20)
          .padding(.vertical, 16)

        DictionaryPaper.divider(theme)
        HStack(spacing: 8) { actions }
          .padding(.horizontal, 20)
          .padding(.vertical, 12)
      }
      .frame(width: width)
      .background(SettingsPaperStyle.group(theme), in: shape)
      .overlay { shape.strokeBorder(DictionaryPaper.edge(theme)).allowsHitTesting(false) }
      .presentationBackground(SettingsPaperStyle.group(theme))
    }
  }

  private struct DictionaryRowActionsBounds: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
      value = value ?? nextValue()
    }
  }

  private struct PersonalDictionaryEntryRow: View {
    @Environment(\.fleckChromeAppearance) private var chromeAppearance
    @Environment(\.fleckThemeSnapshot) private var theme
    private enum Action: Hashable {
      case edit
      case copy
      case delete
      case priority
    }

    let entry: PersonalDictionaryEntry
    let title: String
    let accessibilityValue: String
    let onEdit: () -> Void
    let onDelete: () -> Void
    let onPriorityToggle: (Bool) -> Void
    @State private var isHovered = false
    @State private var copyConfirmation: UUID?
    @FocusState private var focusedAction: Action?
    @AccessibilityFocusState private var accessibilityFocusedAction: Action?

    private var isFocused: Bool {
      focusedAction != nil || accessibilityFocusedAction != nil
    }

    private var showsActions: Bool {
      isHovered || isFocused
    }

    private var darkSolid: Bool {
      true
    }

    private var priorityStarColor: Color {
      let yellow = NSColor.systemYellow
      let visibleYellow = theme.appearance == .light
        ? yellow.blended(withFraction: 0.35, of: .black) ?? yellow
        : yellow
      return Color(nsColor: visibleYellow)
    }

    var body: some View {
      HStack(spacing: darkSolid ? 0 : 10) {
        Button(action: onEdit) {
          HStack(spacing: darkSolid ? 9 : 6) {
            if darkSolid {
              VStack(alignment: .leading, spacing: 2) {
                Text(entry.preferredForm)
                  .underline(focusedAction == .edit || accessibilityFocusedAction == .edit)
                  .modifier(DictionaryPaperText(size: 13, lineHeight: 18))
                  .foregroundStyle(DictionaryPaper.ink(theme))
                Text(entry.aliases.isEmpty ? "Preferred spelling"
                  : "Replaces: \(entry.aliases.joined(separator: ", "))")
                  .modifier(DictionaryPaperText(size: 12, lineHeight: 17))
                  .foregroundStyle(SettingsPaperStyle.secondary(theme))
              }
              .multilineTextAlignment(.leading)
              .fixedSize(horizontal: false, vertical: true)
              Spacer(minLength: 8)
              Color.clear.frame(width: 104, height: 32)
                .anchorPreference(key: DictionaryRowActionsBounds.self, value: .bounds) { $0 }
                .accessibilityHidden(true)
              Text(entry.isEnabled ? "Enabled" : "Disabled")
                .modifier(DictionaryPaperText(size: 11, lineHeight: 16))
                .foregroundStyle(SettingsPaperStyle.secondary(theme))
              Text("Edit…")
                .modifier(DictionaryPaperButtonLabel(
                  primary: false, horizontalInset: 11, menuRow: false,
                  highlighted: showsActions, pressed: false
                ))
                .background(SettingsSearchProbe(identifier: "settings-vocabulary-edit-frame-\(entry.id.uuidString)"))
            } else {
              Text(title)
                .fleckUIFont(.body)
                .underline(focusedAction == .edit || accessibilityFocusedAction == .edit)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
              if !entry.isEnabled {
                Text("Disabled")
                  .fleckUIFont(.caption)
                  .foregroundStyle(theme.color(.textSecondary))
              }
              Spacer(minLength: 8)
            }
          }
          .padding(.vertical, darkSolid ? 11 : 0)
          .frame(maxWidth: .infinity, minHeight: darkSolid ? 60 : 48, alignment: .leading)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .focused($focusedAction, equals: .edit)
        .accessibilityFocused($accessibilityFocusedAction, equals: .edit)
        .help("Edit \(entry.preferredForm)")
        .accessibilityLabel("Edit \(entry.preferredForm)")
        .accessibilityValue(accessibilityValue)
        .accessibilityHint("Opens this dictionary entry for editing")
        .accessibilityIdentifier("settings-vocabulary-entry-\(entry.id.uuidString)")
        if !darkSolid { rowActions }
      }
      .overlayPreferenceValue(DictionaryRowActionsBounds.self) { anchor in
        if let anchor {
          GeometryReader { proxy in
            let frame = proxy[anchor]
            rowActions.position(x: frame.midX, y: frame.midY)
          }
        }
      }
      .padding(.horizontal, darkSolid ? 5 : 0)
      .padding(.horizontal, 12)
      .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
      .background {
        if showsActions {
          Rectangle()
            .fill(darkSolid ? SettingsPaperStyle.hovered(theme)
              : Color(nsColor: .unemphasizedSelectedContentBackgroundColor))
        }
      }
      .onHover { isHovered = $0 }
      .background(
        SettingsSearchProbe(identifier: "settings-vocabulary-entry-frame-\(entry.id.uuidString)")
      )
      .accessibilityElement(children: .contain)
    }

    private var rowActions: some View {
      HStack(spacing: 4) {
        actionButton(
          .delete,
          systemImage: "trash",
          accessibilityLabel: "Delete \(entry.preferredForm)",
          accessibilityHint: "Asks for confirmation before deleting this entry",
          accessibilityIdentifier: "settings-vocabulary-entry-delete-\(entry.id.uuidString)",
          role: .destructive,
          action: onDelete
        )
        .opacity(showsActions ? 1 : 0)
        .allowsHitTesting(showsActions)
        actionButton(
          .priority,
          systemImage: entry.isPriority ? "star.fill" : "star",
          accessibilityLabel: entry.isPriority
            ? "Unstar \(entry.preferredForm)"
            : "Star \(entry.preferredForm)",
          accessibilityValue: entry.isPriority ? "Starred" : "Not starred",
          accessibilityHint: "Pins starred entries to the top of the dictionary",
          accessibilityIdentifier: "settings-vocabulary-entry-priority-\(entry.id.uuidString)",
          isPriority: entry.isPriority,
          action: { onPriorityToggle(!entry.isPriority) }
        )
        .opacity(showsActions || entry.isPriority ? 1 : 0)
        .allowsHitTesting(showsActions || entry.isPriority)
        actionButton(
          .copy,
          systemImage: copyConfirmation == nil ? "document.on.document" : "checkmark",
          accessibilityLabel: "Copy \(entry.preferredForm)",
          accessibilityHint: "Copies the saved spelling",
          accessibilityIdentifier: "settings-vocabulary-entry-copy-\(entry.id.uuidString)",
          action: copyPreferredForm
        )
        .opacity(showsActions || copyConfirmation != nil ? 1 : 0)
        .allowsHitTesting(showsActions)
      }
    }

    private func copyPreferredForm() {
      copyConfirmation = nil
      let pasteboard = NSPasteboard.general
      pasteboard.clearContents()
      guard pasteboard.setString(entry.preferredForm, forType: .string) else { return }
      let confirmation = UUID()
      copyConfirmation = confirmation
      NSAccessibility.post(
        element: NSApplication.shared,
        notification: .announcementRequested,
        userInfo: [.announcement: "Copied \(entry.preferredForm)", .priority: NSAccessibilityPriorityLevel.medium.rawValue]
      )
      Task { @MainActor in
        try? await Task.sleep(for: .seconds(1.5))
        if copyConfirmation == confirmation { copyConfirmation = nil }
      }
    }

    private func actionButton(
      _ action: Action,
      systemImage: String,
      accessibilityLabel: String,
      accessibilityValue: String? = nil,
      accessibilityHint: String,
      accessibilityIdentifier: String,
      role: ButtonRole? = nil,
      isPriority: Bool = false,
      action perform: @escaping () -> Void
    ) -> some View {
      Button(role: role, action: perform) {
        Image(systemName: systemImage)
          .font(.system(size: 13, weight: .medium))
          .foregroundStyle(
            isPriority ? priorityStarColor : theme.color(.textSecondary)
          )
          .frame(width: 24, height: 24)
          .frame(width: 32, height: 32)
          .contentShape(Rectangle())
          .background {
            if focusedAction == action || accessibilityFocusedAction == action {
              RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color(nsColor: .unemphasizedSelectedContentBackgroundColor))
            }
          }
      }
      .buttonStyle(.plain)
      .focusEffectDisabled()
      .focused($focusedAction, equals: action)
      .accessibilityFocused($accessibilityFocusedAction, equals: action)
      .overlay {
        if focusedAction == action || accessibilityFocusedAction == action {
          RoundedRectangle(cornerRadius: 6, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.72), lineWidth: 1.5)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
      }
      .help(accessibilityLabel)
      .accessibilityLabel(accessibilityLabel)
      .accessibilityValue(accessibilityValue ?? "")
      .accessibilityHint(accessibilityHint)
      .accessibilityIdentifier(accessibilityIdentifier)
    }
  }

  private struct PersonalDictionaryEntryEditSheet: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    let isNew: Bool
    let initialPreferredForm: String?
    let darkSolid: Bool
    @Binding var preferredForm: String
    @Binding var aliases: String
    @Binding var usesCorrection: Bool
    @Binding var isEnabled: Bool
    let isMutationInFlight: Bool
    let errorMessage: String?
    let onCancel: () -> Void
    let onSave: () -> Void
    let onDelete: () -> Void
    @State private var showsDeleteConfirmation = false
    @Environment(\.fleckUIFont) private var uiFont
    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
      case preferredForm
      case correction
    }

    var body: some View {
      Group {
        if darkSolid {
          paperEditor
        } else {
          nativeEditor
        }
      }
      .interactiveDismissDisabled(isMutationInFlight)
      .confirmationDialog(
        "Delete this word?",
        isPresented: $showsDeleteConfirmation
      ) {
        Button("Delete Word", role: .destructive, action: onDelete)
        Button("Cancel", role: .cancel) {}
      } message: {
        Text("Fleck will stop applying this vocabulary entry.")
      }
    }

    private var nativeEditor: some View {
      Form {
        Section(isNew ? "Add New" : "Edit Word") {
          TextField("Word or phrase", text: $preferredForm)
            .fleckEditableTextPointer()
            .accessibilityLabel("Word or phrase")
            .accessibilityHint("The spelling Fleck should use")

          Toggle("Correct a misspelling", isOn: $usesCorrection)
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(SettingsPaperStyle.switchTint(theme))
            .accessibilityHint("Shows a field for the spelling Fleck should replace")
          if usesCorrection {
            TextField("Replace this", text: $aliases)
              .fleckEditableTextPointer()
              .accessibilityLabel("Replace this")
              .accessibilityHint("The spelling or phrase Fleck should replace")
            Text("For multiple corrections, separate each one with a comma or new line.")
              .fleckUIFont(.caption)
              .foregroundStyle(theme.color(.caption))
          }

          Toggle("Use in dictation", isOn: $isEnabled)
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(SettingsPaperStyle.switchTint(theme))
            .accessibilityHint("Keeps this vocabulary entry active for dictation")
        }
        .disabled(isMutationInFlight)

        editorError

        Section {
          HStack { editorActions }
        }
      }
      .formStyle(.grouped)
      .frame(width: 420, height: usesCorrection ? 330 : 280)
    }

    private var paperEditor: some View {
      DictionaryPaperPanel(
        title: isNew ? "Add an entry" : usesCorrection ? "Edit correction" : "Edit word",
        subtitle: "\(initialPreferredForm ?? "Word, phrase, or correction")",
        width: 416
      ) {
        VStack(alignment: .leading, spacing: usesCorrection ? 10 : 12) {
          if usesCorrection {
            paperField("Replace this", text: $aliases, field: .correction,
              hint: "The spelling or phrase Fleck should replace")
          }
          paperField(usesCorrection ? "With" : "Word or phrase",
            text: $preferredForm, field: .preferredForm, hint: "The spelling Fleck should use")
          ViewThatFits(in: .horizontal) {
            HStack(spacing: 9) {
              correctionModeControls
              if isNew { Spacer(minLength: 0) }
              enabledControl
            }
            VStack(alignment: .leading, spacing: 8) {
              correctionModeControls
              enabledControl
            }
          }
          if usesCorrection || isNew {
            Text(usesCorrection
              ? "For multiple corrections, separate each one with a comma or new line."
              : "Use this spelling in dictation.")
              .font(uiFont.font(size: 12))
              .foregroundStyle(SettingsPaperStyle.secondary(theme))
              .fixedSize(horizontal: false, vertical: true)
          }
        }
        .disabled(isMutationInFlight)
        editorError
      } actions: {
        editorActions
      }
      .defaultFocus($focusedField, isNew || !usesCorrection ? .preferredForm : .correction)
    }

    private var correctionModeControls: some View {
      HStack(spacing: 6) {
        correctionMode("Preferred spelling", asCorrection: false)
        correctionMode("Replace this", asCorrection: true)
      }
    }

    private var enabledControl: some View {
      Toggle(isEnabled ? "Enabled" : "Disabled", isOn: $isEnabled)
        .toggleStyle(.switch)
        .controlSize(.small)
        .tint(SettingsPaperStyle.switchTint(theme))
        .modifier(DictionaryPaperText(size: 12, lineHeight: 17))
        .foregroundStyle(SettingsPaperStyle.secondary(theme))
        .accessibilityLabel("Use in dictation")
        .accessibilityHint("Keeps this vocabulary entry active for dictation")
        .fixedSize()
    }

    private func paperField(
      _ label: String, text: Binding<String>, field: Field, hint: String
    ) -> some View {
      let shape = RoundedRectangle(cornerRadius: 5)
      return VStack(alignment: .leading, spacing: usesCorrection ? 4 : 5) {
        Text(label)
          .modifier(DictionaryPaperText(size: 12, lineHeight: 17, weight: .semibold))
          .foregroundStyle(DictionaryPaper.label(theme))
          .accessibilityHidden(true)
        TextField(label, text: text)
          .textFieldStyle(.plain)
          .fleckEditableTextPointer()
          .font(uiFont.font(size: 13))
          .foregroundStyle(DictionaryPaper.ink(theme))
          .padding(.horizontal, 9)
          .frame(minHeight: 30)
          .background(SettingsPaperStyle.chrome(theme), in: shape)
          .overlay {
            shape.strokeBorder(
              focusedField == field || theme.increasedContrast
                ? DictionaryPaper.fieldFocus(theme) : DictionaryPaper.edge(theme)
            )
            .allowsHitTesting(false)
          }
          .focused($focusedField, equals: field)
          .accessibilityLabel(label)
          .accessibilityHint(hint)
      }
    }

    private func correctionMode(_ label: String, asCorrection: Bool) -> some View {
      let selected = usesCorrection == asCorrection
      return Button(label) { usesCorrection = asCorrection }
        .modifier(DictionaryPaperButton(
          darkSolid: true, fallback: .automatic, primary: selected, horizontalInset: 13
        ))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private var editorError: some View {
      if let errorMessage {
        Label(errorMessage, systemImage: "exclamationmark.triangle")
          .fleckUIFont(.caption)
          .foregroundStyle(theme.color(.error))
          .accessibilityLabel("Vocabulary editor error")
          .accessibilityValue(errorMessage)
      }
    }

    @ViewBuilder
    private var editorActions: some View {
      if !isNew {
        Button("Delete Word", role: .destructive) {
          showsDeleteConfirmation = true
        }
        .modifier(DictionaryPaperButton(darkSolid: darkSolid, fallback: .automatic, horizontalInset: 13))
        .disabled(isMutationInFlight)
        .accessibilityLabel("Delete vocabulary word")
        .accessibilityHint("Asks for confirmation before deleting this word")
      }
      Spacer()
      if isMutationInFlight {
        ProgressView()
          .controlSize(.small)
          .accessibilityLabel("Saving vocabulary word")
      }
      Button("Cancel", action: onCancel)
        .modifier(DictionaryPaperButton(darkSolid: darkSolid, fallback: .automatic, horizontalInset: 13))
        .disabled(isMutationInFlight)
      Button(isNew ? "Add" : "Save", action: onSave)
        .modifier(DictionaryPaperButton(
          darkSolid: darkSolid, fallback: .prominent, primary: true, horizontalInset: 13
        ))
        .keyboardShortcut(.defaultAction)
        .accessibilityLabel(isNew ? "Add vocabulary word" : "Save vocabulary word")
        .disabled(
          isMutationInFlight
            || preferredForm.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        )
    }
  }

  private struct PersonalDictionarySuggestionEditSheet: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    @Binding var preferredForm: String
    @Binding var aliases: String
    let errorMessage: String?
    let statusMessage: String?
    let onCancel: () -> Void
    let onSubmit: () -> Void

    var body: some View {
      Form {
        TextField("Preferred form", text: $preferredForm)
          .fleckEditableTextPointer()
        TextField("Aliases", text: $aliases)
          .fleckEditableTextPointer()
        Text("Separate aliases with commas or new lines.")
          .fleckUIFont(.caption)
          .foregroundStyle(theme.color(.caption))
        if let errorMessage {
          Label(errorMessage, systemImage: "exclamationmark.triangle")
            .foregroundStyle(theme.color(.error))
            .fleckUIFont(.caption)
            .accessibilityLabel("Suggestion edit error")
            .accessibilityValue(errorMessage)
        } else if let statusMessage {
          Label(statusMessage, systemImage: "info.circle")
            .foregroundStyle(theme.color(.caption))
            .fleckUIFont(.caption)
            .accessibilityLabel("Suggestion edit status")
            .accessibilityValue(statusMessage)
        }
        HStack {
          Spacer()
          Button("Cancel", action: onCancel)
            .accessibilityLabel("Cancel suggestion edit")
          Button("Approve", action: onSubmit)
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(preferredForm.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityLabel("Approve edited suggestion")
        }
      }
      .formStyle(.grouped)
      .frame(width: 440)
      .padding()
    }
  }

  private struct PersonalDictionaryImportPreviewSheet: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    @ObservedObject var viewModel: PersonalDictionarySettingsViewModel
    @State private var omissionPreview: PersonalDictionaryImportPreview?

    var body: some View {
      VStack(alignment: .leading, spacing: 12) {
        Text("Review Dictionary Import")
          .fleckUIFont(.title2, weight: .semibold)
        if let errorMessage = viewModel.errorMessage {
          Label(errorMessage, systemImage: "exclamationmark.triangle")
            .foregroundStyle(theme.color(.error))
            .fleckUIFont(.caption)
            .accessibilityLabel("Dictionary import error")
            .accessibilityValue(errorMessage)
        } else if let statusMessage = viewModel.statusMessage {
          Label(statusMessage, systemImage: "info.circle")
            .foregroundStyle(theme.color(.caption))
            .fleckUIFont(.caption)
            .accessibilityLabel("Dictionary import status")
            .accessibilityValue(statusMessage)
        }
        if let preview = viewModel.importPreview {
          HStack {
            LabeledContent("Source", value: String(preview.sourceRevision))
            LabeledContent("Local", value: String(preview.expectedLocalRevision))
            LabeledContent("Target", value: String(preview.checkedTargetRevision))
          }
          .accessibilityElement(children: .contain)

          List {
            if viewModel.importPreviewRows.isEmpty {
              Text("No dictionary changes.")
                .foregroundStyle(theme.color(.textSecondary))
            } else {
              ForEach(viewModel.importPreviewRows) { row in
                LabeledContent {
                  VStack(alignment: .trailing, spacing: 2) {
                    Text(row.title)
                    if let detail = row.detail {
                      Text(detail).fleckUIFont(.caption).foregroundStyle(theme.color(.caption))
                    }
                  }
                } label: {
                  Text("\(row.action.rawValue) \(row.kind.rawValue)")
                }
                .accessibilityLabel(row.accessibilityImportLabel)
                .accessibilityValue(row.detail ?? "No alternate forms")
                .accessibilityHint("Dictionary import preview row")
              }
            }
            ForEach(viewModel.importConflictRows) { conflict in
              LabeledContent(conflict.code, value: String(conflict.count))
                .accessibilityLabel("Compiler conflict \(conflict.code)")
                .accessibilityValue("\(conflict.count)")
                .accessibilityHint("Existing conflict code and count")
            }
          }
        }

        HStack {
          Spacer()
          Button("Cancel") { viewModel.cancelImportPreview() }
            .focusable()
            .accessibilityLabel("Cancel dictionary import")
            .accessibilityHint("Closes the preview without changing the dictionary")
          Button("Confirm Import") {
            guard let preview = viewModel.importPreview else { return }
            if viewModel.importRequiresOmissionConfirmation {
              omissionPreview = preview
            } else {
              Task { @MainActor in await viewModel.confirmCanonicalImport(preview) }
            }
          }
          .focusable()
          .buttonStyle(.borderedProminent)
          .keyboardShortcut(.defaultAction)
          .disabled(!viewModel.canConfirmImport)
          .accessibilityLabel("Confirm dictionary import")
          .accessibilityValue(viewModel.canConfirmImport ? "Available" : "No changes")
          .accessibilityHint("Applies the reviewed dictionary changes")
        }
      }
      .frame(minWidth: 620, minHeight: 420)
      .padding()
      .confirmationDialog(
        "Import omits local dictionary content",
        isPresented: Binding(
          get: { omissionPreview != nil },
          set: { if !$0 { omissionPreview = nil } }
        ),
        presenting: omissionPreview
      ) { preview in
        Button("Import and Omit", role: .destructive) {
          Task { @MainActor in await viewModel.confirmCanonicalImport(preview) }
        }
        Button("Cancel", role: .cancel) {}
      } message: { _ in
        Text("The reviewed omitted entries and suggestions will be removed.")
      }
    }
  }

  private struct PersonalDictionaryTransferDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.fleckDictionary, .commaSeparatedText] }
    let data: Data

    init(data: Data) {
      self.data = data
    }

    init(configuration: ReadConfiguration) throws {
      data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
      FileWrapper(regularFileWithContents: data)
    }
  }

  private extension UTType {
    static let fleckDictionary =
      UTType(filenameExtension: "fleckdict", conformingTo: .json)
      ?? UTType(
        exportedAs: "com.harryjin.fleck.personal-dictionary",
        conformingTo: .json
      )
  }

  private struct DictationPaperButtonStyle: ButtonStyle {
    var minWidth: CGFloat = 0
    var labelFont: Font? = nil

    func makeBody(configuration: Configuration) -> some View {
      configuration.label.modifier(
        DictationPaperControlSurface(minWidth: minWidth, isPressed: configuration.isPressed, labelFont: labelFont)
      )
    }
  }

  private struct ReadinessControlStyle: ButtonStyle {
    let font: Font
    let ink: Color
    let fill: Color
    let outline: Color
    var minWidth: CGFloat = 0

    func makeBody(configuration: Configuration) -> some View {
      let shape = RoundedRectangle(cornerRadius: 5)
      configuration.label
        .font(font)
        .foregroundStyle(ink)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .frame(minWidth: minWidth, minHeight: 28)
        .fleckHoverFill(in: shape)
        .background(fill, in: shape)
        .overlay { shape.strokeBorder(outline).allowsHitTesting(false).accessibilityHidden(true) }
        .opacity(configuration.isPressed ? 0.8 : 1)
        .contentShape(shape)
    }
  }

  private struct DictationPaperControlSurface: ViewModifier {
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.isEnabled) private var isEnabled
    let minWidth: CGFloat
    var horizontalPadding: CGFloat = 10
    var isPressed = false
    var alignment: Alignment = .center
    var labelFont: Font? = nil

    func body(content: Content) -> some View {
      let shape = RoundedRectangle(cornerRadius: 5)
      return content
        .font(labelFont ?? uiFont.font(
          size: SettingsPaperStyle.scaled(12, for: typeSize),
          weight: theme.increasedContrast ? .regular : .light
        ))
        .foregroundStyle(SettingsPaperStyle.color(Color(nsColor: NSColor(hex: "#ECECEA")!),
          fallback: .textPrimary, theme: theme))
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, 3)
        .frame(minWidth: minWidth, minHeight: 27, alignment: alignment)
        .fleckHoverFill(in: shape)
        .background(SettingsPaperStyle.color(Color(nsColor: NSColor(hex: "#3A3A3A")!),
          fallback: .raised, theme: theme), in: shape)
        .overlay {
          shape.strokeBorder(theme.increasedContrast ? theme.color(.border)
            : SettingsPaperStyle.color(Color(nsColor: NSColor(hex: "#505050")!),
              fallback: .border, theme: theme))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .opacity(!isEnabled ? 0.5 : isPressed ? 0.8 : 1)
        .contentShape(shape)
    }
  }

  private struct DictationMicrophoneOption: Identifiable {
    let id: String
    let name: String

    static func available() -> [Self] {
      AVCaptureDevice.DiscoverySession(
        deviceTypes: [.microphone, .external],
        mediaType: .audio,
        position: .unspecified
      ).devices
        .map { Self(id: $0.uniqueID, name: $0.localizedName) }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
  }

#endif
