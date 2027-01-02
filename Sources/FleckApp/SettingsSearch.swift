#if os(macOS)
  import AppKit
  import FleckCore
  import Foundation
  import SwiftUI

  enum SettingsSearchTarget: Hashable {
    case section(SettingsSection)

    case generalLaunchAtLogin
    case generalAutomaticLists
    case generalConfirmTrash
    case generalAgentUpdateBanners
    case generalAgentPrivacy
    case generalUsageAnalytics

    case appearanceTheme
    case appearanceReduceMotion
    case appearanceColorTheme
    case appearanceCustomColors
    case appearanceChromeAppearance
    case appearanceGlassOpacity
    case appearanceGlassBackground
    case appearanceImageOpacity
    case appearanceImageBlur
    case appearanceImageDimming
    case appearanceImageFade
    case appearanceImageGrain
    case appearanceScrollEdgeBlur
    case appearanceScrollEdgeBlurAmount
    case appearanceWidth
    case appearanceHeight

    case shortcut(Shortcut.Action)

    case dictationStatus
    case dictationModel
    case dictationModifier
    case dictationMicrophone
    case dictationRecognitionLanguage
    #if FLECK_APPLE_DICTATION_ONLY
    case dictationMicrophoneAccess
    case dictationSpeechRecognitionAccess
    #endif
    case dictationStatusCapsule
    case dictationShortcutGuide
    case dictationLocalHistory
    case dictationClearHistory
    case dictationPrivacy

    case vocabularyAdd
    case vocabularySearch
    case vocabularySort
    case vocabularyTransfer
    case vocabularyExportDictionary
    case vocabularyExportCSV
    case vocabularyImportDictionary

    case agentsCursor
    case agentsVisualStudioCode
    case agentsOpenCode
    case agentsAntigravity
    case agentsGitHubCopilot
    case agentIntegration(AgentIntegrationKind)
    case agentsConnectedProfiles
    case agentsSetup

    case aboutProductVersion
    case aboutBuild
    case aboutSource
    case aboutCandidateStatus
    case aboutMetadata
    case aboutCopyBuildInfo

    var identifier: String {
      switch self {
      case .section(let section): "section-\(section.rawValue)"
      case .generalLaunchAtLogin: "general-launch-at-login"
      case .generalAutomaticLists: "general-automatic-lists"
      case .generalConfirmTrash: "general-confirm-trash"
      case .generalAgentUpdateBanners: "general-agent-update-banners"
      case .generalAgentPrivacy: "general-agent-privacy"
      case .generalUsageAnalytics: "general-usage-analytics"
      case .appearanceTheme: "appearance-theme"
      case .appearanceReduceMotion: "appearance-reduce-motion"
      case .appearanceColorTheme: "appearance-color-theme"
      case .appearanceCustomColors: "appearance-custom-colors"
      case .appearanceChromeAppearance: "appearance-chrome-appearance"
      case .appearanceGlassOpacity: "appearance-glass-opacity"
      case .appearanceGlassBackground: "appearance-glass-background"
      case .appearanceImageOpacity: "appearance-image-opacity"
      case .appearanceImageBlur: "appearance-image-blur"
      case .appearanceImageDimming: "appearance-image-dimming"
      case .appearanceImageFade: "appearance-image-fade"
      case .appearanceImageGrain: "appearance-image-grain"
      case .appearanceScrollEdgeBlur: "appearance-scroll-edge-blur"
      case .appearanceScrollEdgeBlurAmount: "appearance-scroll-edge-blur-amount"
      case .appearanceWidth: "appearance-width"
      case .appearanceHeight: "appearance-height"
      case .shortcut(let action): "shortcut-\(action.rawValue)"
      case .dictationStatus: "dictation-status"
      case .dictationModel: "dictation-model"
      case .dictationModifier: "dictation-modifier"
      case .dictationMicrophone: "dictation-microphone"
      case .dictationRecognitionLanguage: "dictation-recognition-language"
      #if FLECK_APPLE_DICTATION_ONLY
      case .dictationMicrophoneAccess: "dictation-microphone-access"
      case .dictationSpeechRecognitionAccess: "dictation-speech-recognition-access"
      #endif
      case .dictationStatusCapsule: "dictation-status-capsule"
      case .dictationShortcutGuide: "dictation-shortcut-guide"
      case .dictationLocalHistory: "dictation-local-history"
      case .dictationClearHistory: "dictation-clear-history"
      case .dictationPrivacy: "dictation-privacy"
      case .vocabularyAdd: "vocabulary-add"
      case .vocabularySearch: "vocabulary-search"
      case .vocabularySort: "vocabulary-sort"
      case .vocabularyTransfer: "vocabulary-transfer"
      case .vocabularyExportDictionary: "vocabulary-export-dictionary"
      case .vocabularyExportCSV: "vocabulary-export-csv"
      case .vocabularyImportDictionary: "vocabulary-import-dictionary"
      case .agentsCursor: "agents-cursor"
      case .agentsVisualStudioCode: "agents-visual-studio-code"
      case .agentsOpenCode: "agents-opencode"
      case .agentsAntigravity: "agents-antigravity"
      case .agentsGitHubCopilot: "agents-github-copilot"
      case .agentIntegration(let integration): "agents-integration-\(integration.rawValue)"
      case .agentsConnectedProfiles: "agents-connected-profiles"
      case .agentsSetup: "agents-setup"
      case .aboutProductVersion: "about-product-version"
      case .aboutBuild: "about-build"
      case .aboutSource: "about-source"
      case .aboutCandidateStatus: "about-candidate-status"
      case .aboutMetadata: "about-metadata"
      case .aboutCopyBuildInfo: "about-copy-build-info"
      }
    }

    var accessibilityIdentifier: String {
      "settings-search-target-\(identifier)"
    }

    var pageScrollAnchor: Self {
      switch self {
      case .vocabularyTransfer, .vocabularyExportDictionary, .vocabularyExportCSV,
        .vocabularyImportDictionary, .vocabularyAdd, .vocabularySearch, .vocabularySort:
        .section(.vocabulary)
      default:
        self
      }
    }

    var opensVocabularyTransferMenu: Bool {
      switch self {
      case .vocabularyTransfer, .vocabularyExportDictionary, .vocabularyExportCSV,
        .vocabularyImportDictionary:
        true
      default:
        false
      }
    }

    var usesVocabularyFocusLifecycle: Bool {
      switch self {
      case .section(.vocabulary), .vocabularyAdd, .vocabularySearch, .vocabularySort,
        .vocabularyTransfer,
        .vocabularyExportDictionary, .vocabularyExportCSV, .vocabularyImportDictionary:
        true
      default:
        false
      }
    }

    var focusLabel: String {
      SettingsSearchIndex.catalog.first { $0.target == self }?.title ?? identifier
    }

    func revealAnchor(isPackaged: Bool) -> Self {
      guard !isPackaged else { return self }
      switch self {
      case .aboutProductVersion, .aboutSource, .aboutCandidateStatus:
        return .aboutMetadata
      default:
        return self
      }
    }
  }

  struct SettingsSearchResult: Equatable, Identifiable {
    let target: SettingsSearchTarget
    let title: String
    let destination: SettingsSection
    let aliases: [String]
    let anchor: SettingsSearchTarget

    var id: SettingsSearchTarget { target }
    var accessibilityLabel: String { "\(title), \(destination.title)" }
  }

  struct SettingsSearchRequest: Equatable, Identifiable {
    let id: UUID
    let target: SettingsSearchTarget
    let anchor: SettingsSearchTarget

    init(
      target: SettingsSearchTarget,
      anchor: SettingsSearchTarget? = nil,
      id: UUID = UUID()
    ) {
      self.id = id
      self.target = target
      self.anchor = anchor ?? target
    }
  }

  struct SettingsSearchQuery {
    let text: String
    let results: [SettingsSearchResult]

    init(_ text: String = "") {
      self.text = text
      results = SettingsSearchIndex.results(for: text)
    }
  }

  struct SettingsKeyboardFocusReturnRequest {
    let id = UUID()
    weak var window: NSWindow?
    let inputID: UUID
  }

  private struct SettingsSearchRequestEnvironmentKey: EnvironmentKey {
    static let defaultValue: SettingsSearchRequest? = nil
  }

  private struct SettingsKeyboardFocusReturnRequestEnvironmentKey: EnvironmentKey {
    static var defaultValue: Binding<SettingsKeyboardFocusReturnRequest?> { .constant(nil) }
  }

  #if DEBUG
  private struct SettingsReadinessReturnObservationSourceEnvironmentKey: EnvironmentKey {
    static var defaultValue: AnyObject? { nil }
  }
  #endif
  extension EnvironmentValues {
    var settingsKeyboardFocusReturnRequest: Binding<SettingsKeyboardFocusReturnRequest?> {
      get { self[SettingsKeyboardFocusReturnRequestEnvironmentKey.self] }
      set { self[SettingsKeyboardFocusReturnRequestEnvironmentKey.self] = newValue }
    }

    @Entry var settingsPageScroll: ScrollViewProxy? = nil

    var settingsSearchRequest: SettingsSearchRequest? {
      get { self[SettingsSearchRequestEnvironmentKey.self] }
      set { self[SettingsSearchRequestEnvironmentKey.self] = newValue }
    }
    #if DEBUG

    var settingsReadinessReturnObservationSource: AnyObject? {
      get { self[SettingsReadinessReturnObservationSourceEnvironmentKey.self] }
      set { self[SettingsReadinessReturnObservationSourceEnvironmentKey.self] = newValue }
    }
    #endif
  }

  enum SettingsSearchMove {
    case up
    case down
  }

  struct SettingsAccentPresentation: Equatable {
    let color: Color
    let selectionColor: Color
    let contrastingColor: Color
    let primaryTextColor: Color
    let secondaryTextColor: Color

    init(theme: FleckThemeSnapshot) {
      color = theme.color(.accent)
      selectionColor = theme.color(.selectionFill)
      contrastingColor = theme.color(.selectionText)
      primaryTextColor = theme.color(.textPrimary)
      secondaryTextColor = theme.color(.caption)
    }
  }

  enum SettingsSearchIndex {
    static let catalog: [SettingsSearchResult] = {
      var results: [SettingsSearchResult] = []

      func add(
        _ target: SettingsSearchTarget,
        _ title: String,
        to destination: SettingsSection,
        aliases: [String] = [],
        anchor: SettingsSearchTarget? = nil
      ) {
        guard SettingsSection.allCases.contains(destination) else { return }
        results.append(
          SettingsSearchResult(
            target: target,
            title: title,
            destination: destination,
            aliases: aliases,
            anchor: anchor ?? target
          )
        )
      }

      func addSection(
        _ section: SettingsSection,
        aliases: [String] = []
      ) {
        add(
          .section(section),
          section.title,
          to: section,
          aliases: [section.rawValue, section.description] + aliases
        )
      }

      addSection(.editing)
      add(
        .generalLaunchAtLogin,
        "Launch at login",
        to: .editing,
        aliases: ["startup", "start automatically", "sign in", "login item"]
      )
      add(
        .generalAutomaticLists,
        "Create lists automatically",
        to: .editing,
        aliases: ["automatic lists", "format bullets", "list-shaped lines"]
      )
      add(
        .generalConfirmTrash,
        "Confirm before moving notes to Trash",
        to: .editing,
        aliases: ["delete confirmation", "confirm trash", "move note to trash"]
      )
      add(.generalAgentUpdateBanners, "Show agent update banners", to: .editing, aliases: ["agent notifications"])
      add(.generalAgentPrivacy, "Agent privacy", to: .editing, aliases: ["global privacy", "private notes", "private folders", "event subscriptions"])
      add(
        .generalUsageAnalytics,
        "Share anonymous usage reports",
        to: .editing,
        aliases: ["privacy", "analytics", "telemetry", "opt out", "usage data"]
      )

      addSection(.appearance)
      add(.appearanceTheme, "Appearance", to: .appearance, aliases: ["light dark system"])
      add(.appearanceReduceMotion, "Reduce motion in Fleck", to: .appearance, aliases: ["animation", "accessibility"])
      add(
        .appearanceColorTheme,
        "Color theme",
        to: .appearance,
        aliases: ["palette", "color palette", "colour theme"]
      )
      add(
        .appearanceCustomColors, "Colors", to: .appearance,
        aliases: ["custom colors", "colours", "accent color", "editor text color", "editor background", "hex", "advanced colors"]
      )
      add(
        .appearanceChromeAppearance,
        "Glass appearance",
        to: .appearance,
        aliases: ["window appearance", "liquid glass", "solid", "surface", "translucency", "material"]
      )
      add(
        .appearanceGlassOpacity,
        "Glass opacity",
        to: .appearance,
        aliases: ["transparency"]
      )
      add(
        .appearanceGlassBackground,
        "Background image",
        to: .appearance,
        aliases: ["glass background", "wallpaper", "photo"]
      )
      add(
        .appearanceImageOpacity,
        "Image opacity",
        to: .appearance,
        aliases: ["background opacity", "wallpaper opacity", "photo strength"]
      )
      add(.appearanceImageBlur, "Image blur", to: .appearance, aliases: ["background blur", "wallpaper blur"])
      add(.appearanceImageDimming, "Image dimming", to: .appearance, aliases: ["background dimming"])
      add(.appearanceImageFade, "Image fade", to: .appearance, aliases: ["background fade"])
      add(
        .appearanceImageGrain, "Image grain", to: .appearance,
        aliases: ["background grain", "dither"]
      )
      add(
        .appearanceScrollEdgeBlur,
        "Scroll edge blur",
        to: .appearance,
        aliases: ["editor blur", "scroll blur", "fade text", "soften text", "transparency"]
      )
      add(
        .appearanceScrollEdgeBlurAmount,
        "Blur amount",
        to: .appearance,
        aliases: ["blur strength", "blur depth", "blur size", "soften amount"]
      )
      add(.appearanceWidth, "Width", to: .appearance, aliases: ["menu panel size"])
      add(.appearanceHeight, "Height", to: .appearance, aliases: ["menu panel size"])

      addSection(.shortcuts)
      for action in Shortcut.Action.allCases {
        add(.shortcut(action), action.title, to: .shortcuts, aliases: ["keyboard shortcut"])
      }

      addSection(.dictation)
      #if !FLECK_APPLE_DICTATION_ONLY
      addSection(.models, aliases: ["model library", "optional local models"])
      add(
        .dictationStatus,
        "Dictation readiness",
        to: .dictation,
        aliases: ["status", "readiness", "permission recovery", "microphone speech permission"]
      )
      add(
        .dictationModel,
        "Dictation model",
        to: .models,
        aliases: ["speech model"],
        anchor: .section(.models)
      )
      add(.dictationModifier, "Modifier key", to: .dictation)
      #endif
      add(.dictationMicrophone, "Microphone", to: .dictation, aliases: ["audio input"])
      add(.dictationRecognitionLanguage, "Recognition language", to: .dictation)
      #if FLECK_APPLE_DICTATION_ONLY
      add(.dictationMicrophoneAccess, "Microphone access", to: .dictation, aliases: ["microphone permission"])
      add(.dictationSpeechRecognitionAccess, "Speech Recognition access", to: .dictation,
        aliases: ["speech recognition permission"])
      #else
      add(.dictationStatusCapsule, "Show status capsule", to: .dictation)
      add(.dictationShortcutGuide, "Show shortcut guide in editor", to: .dictation)
      add(.dictationLocalHistory, "Keep local history for 30 days", to: .dictation)
      add(.dictationClearHistory, "Clear History", to: .dictation, aliases: ["delete history"])
      add(.dictationPrivacy, DictationSettingsGroup.privacy.rawValue, to: .dictation)

      addSection(.vocabulary, aliases: ["dictionary", "suggestions"])
      add(.vocabularyAdd, "Add word", to: .vocabulary,
        aliases: ["add entry", "add new", "new word phrase correction"])
      add(.vocabularySearch, "Search vocabulary", to: .vocabulary)
      add(
        .vocabularySort,
        "Sort",
        to: .vocabulary,
        aliases: ["alphabetical A to Z Z to A", "recently used", "most used"]
      )
      add(.vocabularyTransfer, "Import or export", to: .vocabulary, aliases: ["transfer"])
      add(.vocabularyExportDictionary, "Export Vocabulary Backup", to: .vocabulary,
        aliases: ["export dictionary"])
      add(.vocabularyExportCSV, "Export Visible Entries as CSV", to: .vocabulary,
        aliases: ["export entries (csv)", "export entries csv"])
      add(.vocabularyImportDictionary, "Import Vocabulary", to: .vocabulary,
        aliases: ["import dictionary"])
      #endif

      addSection(.agents)
      add(.agentsCursor, "Cursor", to: .agents, aliases: ["open in cursor"])
      add(.agentsVisualStudioCode, "Visual Studio Code", to: .agents, aliases: ["vs code", "vscode"])
      for integration in AgentIntegrationKind.settingsOptions {
        let target: SettingsSearchTarget = switch integration {
        case .openCode: .agentsOpenCode
        case .antigravity: .agentsAntigravity
        case .githubCopilot: .agentsGitHubCopilot
        default: .agentIntegration(integration)
        }
        let aliases = switch integration {
        case .codex: [integration.description, "Codex CLI"]
        case .openCode: [integration.description, "OpenCode CLI", "opencode.json", "sst"]
        case .antigravity: [integration.description, "Google Antigravity", "Antigravity IDE", "mcp_config.json"]
        case .githubCopilot: [integration.description, "Copilot CLI", "GitHub Copilot CLI", "mcp-config.json"]
        case .genericCLI: [integration.description, integration.displayName, "Kimi", "local MCP", "stdio"]
        default: [integration.description]
        }
        add(
          target,
          integration.settingsTitle,
          to: .agents,
          aliases: aliases
        )
      }
      add(
        .agentsConnectedProfiles,
        "Connected Profiles",
        to: .agents,
        aliases: ["access grants permissions capabilities revoke snippets route"]
      )
      add(.agentsSetup, "Manual setup", to: .agents, aliases: ["set up a local integration"])

      addSection(.about)
      add(.aboutProductVersion, "Product version", to: .about)
      add(.aboutBuild, "Build", to: .about, aliases: ["build number date"])
      add(.aboutSource, "Source", to: .about, aliases: ["revision commit"])
      add(.aboutCandidateStatus, "Candidate status", to: .about, aliases: ["acceptance"])
      add(.aboutMetadata, "Full build metadata", to: .about)
      add(.aboutCopyBuildInfo, "Copy Build Info", to: .about)

      return results
    }()

    private struct IndexedResult {
      let result: SettingsSearchResult
      let title: String
      let destinationTitle: String
      let terms: [String]
    }

    private static let index = catalog.map { result in
      let title = normalize(result.title)
      let destinationTitle = normalize(result.destination.title)
      return IndexedResult(
        result: result, title: title, destinationTitle: destinationTitle,
        terms: [title, destinationTitle] + result.aliases.map(normalize)
      )
    }

    static func prepare() {
      _ = index
    }

    static func results(for query: String) -> [SettingsSearchResult] {
      let normalizedQuery = normalize(query)
      guard !normalizedQuery.isEmpty else { return [] }
      let tokens = normalizedQuery.split(whereSeparator: \.isWhitespace).map(String.init)
      let matches: [(rank: Int, index: Int, result: SettingsSearchResult)] =
        index.enumerated().compactMap { index, candidate in
          guard let rank = matchRank(for: candidate, query: normalizedQuery, tokens: tokens) else {
            return nil
          }
          return (rank: rank, index: index, result: candidate.result)
        }
      return matches.sorted {
        $0.rank == $1.rank ? $0.index < $1.index : $0.rank < $1.rank
      }
      .map(\.result)
    }

    static func movingHighlight(
      _ move: SettingsSearchMove,
      from current: SettingsSearchTarget?,
      in results: [SettingsSearchResult]
    ) -> SettingsSearchTarget? {
      guard !results.isEmpty else { return nil }
      guard let current,
        let currentIndex = results.firstIndex(where: { $0.target == current })
      else {
        return move == .down ? results.first?.target : results.last?.target
      }
      let nextIndex: Int
      switch move {
      case .up: nextIndex = max(results.startIndex, currentIndex - 1)
      case .down: nextIndex = min(results.index(before: results.endIndex), currentIndex + 1)
      }
      return results[nextIndex].target
    }

    private static func matchRank(
      for candidate: IndexedResult,
      query: String,
      tokens: [String]
    ) -> Int? {
      let result = candidate.result
      let title = candidate.title
      if title == query { return 0 }
      if result.target == .section(result.destination),
        candidate.destinationTitle == query
      {
        return 0
      }
      if title.hasPrefix(query) { return 1 }
      if tokens.allSatisfy({ title.contains($0) }) { return 2 }

      return tokens.allSatisfy { token in candidate.terms.contains(where: { $0.contains(token) }) }
        ? 3
        : nil
    }

    private static func normalize(_ value: String) -> String {
      value
        .folding(
          options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
          locale: Locale(identifier: "en_US_POSIX")
        )
        .trimmingCharacters(in: .whitespacesAndNewlines)
    }
  }

  private final class SettingsSearchButtonCell: NSButtonCell {
    override func draw(withFrame cellFrame: NSRect, in controlView: NSView) {}
    override func drawInterior(withFrame cellFrame: NSRect, in controlView: NSView) {}
  }

  private final class SettingsSearchCell: NSSearchFieldCell {
    static let iconInset: CGFloat = 7
    static let textInset: CGFloat = 26
    static let fieldEditorPadding: CGFloat = 2

    var stationaryIcon: NSImage?
    var stationaryPlaceholder = NSAttributedString()

    override func resetSearchButtonCell() {
      super.resetSearchButtonCell()
      silenceSearchButton()
    }

    func silenceSearchButton() {
      guard let native = searchButtonCell, !(native is SettingsSearchButtonCell) else { return }
      let silent = SettingsSearchButtonCell(imageCell: native.image)
      silent.target = native.target
      silent.action = native.action
      silent.isBordered = false
      silent.setAccessibilityElement(false)
      searchButtonCell = silent
    }

    private func isRightToLeft(_ controlView: NSView?) -> Bool {
      (controlView ?? self.controlView)?.userInterfaceLayoutDirection == .rightToLeft
    }

    override func searchTextRect(forBounds rect: NSRect) -> NSRect {
      let native = super.searchTextRect(forBounds: rect)
      if isRightToLeft(nil) {
        let maxX = rect.maxX - Self.textInset
        return NSRect(x: native.minX, y: native.minY,
          width: max(0, maxX - native.minX), height: native.height)
      }
      let minX = rect.minX + Self.textInset
      return NSRect(x: minX, y: native.minY,
        width: max(0, native.maxX - minX), height: native.height)
    }

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView) {
      drawInterior(withFrame: cellFrame, in: controlView)
      let rightToLeft = isRightToLeft(controlView)
      if let icon = stationaryIcon {
        let x = rightToLeft
          ? cellFrame.maxX - Self.iconInset - icon.size.width : cellFrame.minX + Self.iconInset
        icon.draw(in: NSRect(x: x, y: cellFrame.midY - icon.size.height / 2,
          width: icon.size.width, height: icon.size.height),
          from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
      }
      let editor = (controlView as? NSSearchField)?.currentEditor()
      guard (editor?.string ?? stringValue).isEmpty else { return }
      let textRect = searchTextRect(forBounds: cellFrame)
        .insetBy(dx: Self.fieldEditorPadding, dy: 0)
      let height = ceil(stationaryPlaceholder.size().height)
      let width = min(textRect.width, ceil(stationaryPlaceholder.size().width))
      stationaryPlaceholder.draw(in: NSRect(
        x: rightToLeft ? textRect.maxX - width : textRect.minX,
        y: floor(cellFrame.midY - height / 2), width: max(0, width), height: height
      ))
    }
  }

  private final class SettingsNativeSearchField: FleckNativeSearchField {
    var onFocusChange: ((Bool) -> Void)?

    override class var cellClass: AnyClass? {
      get { SettingsSearchCell.self }
      set {}
    }

    override func becomeFirstResponder() -> Bool {
      guard super.becomeFirstResponder() else { return false }
      updateEditorFocus()
      return true
    }

    override func mouseDown(with event: NSEvent) {
      super.mouseDown(with: event)
      updateEditorFocus()
    }

    override func textDidEndEditing(_ notification: Notification) {
      super.textDidEndEditing(notification)
      updateEditorFocus()
    }

    func endEditingForOutsideClick(at location: NSPoint, windowNumber: Int) {
      guard let window, window.windowNumber == windowNumber,
        window.firstResponder === self || currentEditor().map({ window.firstResponder === $0 }) == true,
        !bounds.contains(convert(location, from: nil))
      else { return }
      window.makeFirstResponder(nil)
    }

    private func updateEditorFocus() {
      Task { @MainActor [weak self] in
        guard let self, let window else { return }
        onFocusChange?(window.firstResponder === self
          || currentEditor().map { window.firstResponder === $0 } == true)
      }
    }
  }

  struct SettingsSearchField: NSViewRepresentable {
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckUIFont) private var uiFont
    @Binding var query: String
    var focusRequest: UUID? = nil
    let onMove: (SettingsSearchMove) -> Void
    let onSubmit: () -> Void
    let onBeginEditing: () -> Void
    let onFocusChange: (Bool) -> Void
    var onCancel: (() -> Void)? = nil

    func makeCoordinator() -> Coordinator {
      Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSSearchField {
      let field = SettingsNativeSearchField()
      let coordinator = context.coordinator
      field.delegate = coordinator
      field.onFocusChange = { [weak coordinator] in coordinator?.parent.onFocusChange($0) }
      field.sendsSearchStringImmediately = true
      field.sendsWholeSearchString = false
      context.coordinator.observeInputModality(of: field)
      applyNativeMetrics(to: field)
      field.setAccessibilityLabel("Search settings")
      field.setAccessibilityIdentifier("settings-search-field")
      return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
      context.coordinator.parent = self
      applyNativeMetrics(to: field)
      if field.stringValue != query {
        field.stringValue = query
      }
      guard let focusRequest, context.coordinator.focusRequest != focusRequest else { return }
      context.coordinator.focusRequest = focusRequest
      let coordinator = context.coordinator
      Task { @MainActor [weak field, weak coordinator] in
        await Task.yield()
        guard let field, coordinator?.focusRequest == focusRequest, field.window != nil else {
          return
        }
        if let window = field.window, window.makeFirstResponder(field), field.currentEditor() != nil {
          coordinator?.parent.onFocusChange(true)
        }
      }
    }

    private func applyNativeMetrics(to field: NSSearchField) {
      let pointSize = uiFont.pointSize(13)
      let font = uiFont.fontName.flatMap { NSFont(name: $0, size: pointSize) }
        ?? NSFont.systemFont(ofSize: pointSize)
      if field.controlSize != .large { field.controlSize = .large }
      if field.centersPlaceholder { field.centersPlaceholder = false }
      if field.font != font { field.font = font }
      if field.focusRingType != .none { field.focusRingType = .none }
      if field.drawsBackground { field.drawsBackground = false }
      let ink = theme.nsColor(.textPrimary)
      if field.textColor != ink { field.textColor = ink }
      guard let cell = field.cell as? SettingsSearchCell else { return }
      let secondaryInk = SettingsPaperStyle.usesMonochromeInk(theme)
        ? NSColor(hex: "#B5B5B1")! : theme.nsColor(.textSecondary)
      let placeholder = NSAttributedString(string: "Search settings", attributes: [
        .foregroundColor: secondaryInk,
        .font: font
      ])
      guard cell.stationaryPlaceholder != placeholder else { return }
      cell.stationaryPlaceholder = placeholder
      field.placeholderAttributedString = NSAttributedString(string: placeholder.string, attributes: [
        .foregroundColor: NSColor.clear,
        .font: font
      ])
      let iconSize = cell.searchButtonCell?.image?.size ?? NSSize(width: 15, height: 15)
      cell.silenceSearchButton()
      cell.stationaryIcon = SettingsPaperGlyph.image(
        .search, size: iconSize.width, color: secondaryInk)
      field.needsDisplay = true
    }

    static func dismantleNSView(_ field: NSSearchField, coordinator: Coordinator) {
      let onFocusChange = coordinator.parent.onFocusChange
      coordinator.stopObservingInputModality()
      field.delegate = nil
      Task { @MainActor in
        await Task.yield()
        onFocusChange(false)
      }
    }

    func sizeThatFits(
      _ proposal: ProposedViewSize,
      nsView: NSSearchField,
      context: Context
    ) -> CGSize? {
      CGSize(width: proposal.width ?? nsView.intrinsicContentSize.width,
        height: proposal.height ?? 32)
    }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
      var parent: SettingsSearchField
      var focusRequest: UUID?
      private var inputModalityMonitor: Any?

      init(parent: SettingsSearchField) {
        self.parent = parent
      }

      fileprivate func observeInputModality(of field: SettingsNativeSearchField) {
        guard inputModalityMonitor == nil else { return }
        inputModalityMonitor = NSEvent.addLocalMonitorForEvents(
          matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak field] event in
          let windowNumber = event.windowNumber
          let isKeyboardInput = event.type == .keyDown
          let location = event.locationInWindow
          MainActor.assumeIsolated {
            SettingsSearchInputModality.shared.record(
              isKeyboardInput: isKeyboardInput,
              windowNumber: windowNumber
            )
            if !isKeyboardInput {
              field?.endEditingForOutsideClick(at: location, windowNumber: windowNumber)
            }
          }
          return event
        }
      }

      func stopObservingInputModality() {
        guard let inputModalityMonitor else { return }
        NSEvent.removeMonitor(inputModalityMonitor)
        self.inputModalityMonitor = nil
      }

      func controlTextDidBeginEditing(_ notification: Notification) {
        parent.onFocusChange(true)
        parent.onBeginEditing()
      }

      func controlTextDidEndEditing(_ notification: Notification) {
        parent.onFocusChange(false)
      }

      func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSSearchField else { return }
        parent.query = field.stringValue
      }

      func control(
        _ control: NSControl,
        textView: NSTextView,
        doCommandBy commandSelector: Selector
      ) -> Bool {
        if textView.hasMarkedText(),
          commandSelector == #selector(NSResponder.moveUp(_:))
            || commandSelector == #selector(NSResponder.moveDown(_:))
            || commandSelector == #selector(NSResponder.insertNewline(_:))
            || (parent.onCancel != nil && commandSelector == #selector(NSResponder.cancelOperation(_:)))
        {
          return false
        }
        switch commandSelector {
        case #selector(NSResponder.moveUp(_:)):
          parent.onMove(.up)
        case #selector(NSResponder.moveDown(_:)):
          parent.onMove(.down)
        case #selector(NSResponder.insertNewline(_:)):
          parent.onSubmit()
        case #selector(NSResponder.cancelOperation(_:)):
          if let onCancel = parent.onCancel {
            control.window?.makeFirstResponder(nil)
            onCancel()
          } else if parent.query.isEmpty {
            control.window?.makeFirstResponder(nil)
          } else {
            parent.query = ""
            (control as? NSSearchField)?.stringValue = ""
          }
        default:
          return false
        }
        return true
      }
    }

  }

  struct SettingsSearchResultsView: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckChromeAppearance) private var chromeAppearance
    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.dynamicTypeSize) private var typeSize
    let results: [SettingsSearchResult]
    let highlightedTarget: SettingsSearchTarget?
    let accentPresentation: SettingsAccentPresentation
    let onHighlight: (SettingsSearchTarget) -> Void
    let onActivate: (SettingsSearchResult) -> Void
    let onCancel: () -> Void
    var fromIconRail = false
    var glassDetailInk: Color? = nil

    static func railRowHeight(for typeSize: DynamicTypeSize, font: FleckUIFont) -> CGFloat {
      if typeSize <= .large, font == .system {
        return SettingsPaperStyle.scaled(44, for: typeSize)
      }
      return uniformRowHeight(base: 44, title: 13, detail: 11, spacing: 2, for: typeSize, font: font)
    }

    private static func uniformRowHeight(
      base: CGFloat, title: CGFloat, detail: CGFloat, spacing: CGFloat, for typeSize: DynamicTypeSize,
      font: FleckUIFont
    ) -> CGFloat {
      let titleLine = font.lineHeight("Hg", size: SettingsPaperStyle.scaled(title, for: typeSize))
      let detailLine = font.lineHeight("Hg", size: SettingsPaperStyle.scaled(detail, for: typeSize))
      return max(font.pointSize(SettingsPaperStyle.scaled(base, for: typeSize)),
        2 * titleLine + detailLine + spacing + 1)
    }

    private var rowHeight: CGFloat {
      if fromIconRail { return Self.railRowHeight(for: typeSize, font: uiFont) }
      let darkSolid = SettingsPaperStyle.applies(theme: theme, chromeAppearance: chromeAppearance)
      let height = Self.uniformRowHeight(base: darkSolid ? 48 : 44, title: darkSolid ? 12 : 14,
        detail: 11, spacing: 2, for: typeSize, font: uiFont)
      if darkSolid || uiFont == .system { return height }
      return max(height, Self.uniformRowHeight(base: 44, title: 14, detail: 11,
        spacing: 2, for: typeSize, font: .system))
    }

    var body: some View {
      ZStack(alignment: .topLeading) {
        ScrollViewReader { proxy in
          Group {
            if fromIconRail {
              resultList.listStyle(.plain)
                .contentMargins(.horizontal, 0, for: .scrollContent)
            } else {
              resultList.listStyle(.sidebar)
            }
          }
          .scrollContentBackground(.hidden)
          .contentMargins(.top, fromIconRail ? 0 : nil, for: .scrollContent)
          .accessibilityLabel("Settings search results")
          .background {
            SettingsSearchResultsKeyHandler(
              onSubmit: {
                guard let highlightedTarget,
                  let result = results.first(where: { $0.target == highlightedTarget })
                else { return }
                onActivate(result)
              },
              onCancel: onCancel
            )
            SettingsListSelectionStyleAdapter(
              accessibilityLabel: "Settings search results"
            )
          }
          .onKeyPress(keys: [.return], phases: .down) { press in
            handleReturn(press)
          }
          .onKeyPress(keys: [.escape], phases: .down) { press in
            handleCancel(press)
          }
          .onChange(of: highlightedTarget, initial: true) { _, target in
            guard let target else { return }
            proxy.scrollTo(target, anchor: .center)
          }
        }
        .opacity(results.isEmpty ? 0 : 1)
        .allowsHitTesting(!results.isEmpty)
        .accessibilityHidden(results.isEmpty)

        if results.isEmpty {
          emptyResults
        }
      }
    }

    private var emptyResults: some View {
      SettingsInlineEmptyState(
        symbol: "magnifyingglass",
        title: "No settings found",
        detail: "Try another setting or section name."
      )
      .accessibilityIdentifier("settings-search-empty")
      .background(SettingsSearchProbe(identifier: "settings-search-empty"))
    }

    private var resultList: some View {
      let height = rowHeight
      return List(results, selection: selection) { result in
        SettingsSearchResultRow(
          result: result,
          isSelected: result.target == highlightedTarget,
          fromIconRail: fromIconRail,
          glassDetailInk: glassDetailInk,
          height: height,
          accentPresentation: accentPresentation,
          onActivate: onActivate
        )
        .equatable()
        .tag(result.target)
        .listRowInsets(fromIconRail
          ? EdgeInsets(top: 0, leading: -8.5, bottom: 6, trailing: -8.5)
          : EdgeInsets(top: 0, leading: -16, bottom: 0, trailing: -16))
        .listRowSeparator(fromIconRail ? .hidden : .automatic)
        .listRowBackground(Color.clear)
      }
    }

    private var selection: Binding<SettingsSearchTarget?> {
      Binding(
        get: { highlightedTarget },
        set: { target in
          guard let target,
            let result = results.first(where: { $0.target == target })
          else { return }
          onHighlight(result.target)
        }
      )
    }

    private func handleReturn(_ press: KeyPress) -> KeyPress.Result {
      guard
        press.modifiers.intersection([.command, .option, .control, .shift]).isEmpty,
        let highlightedTarget,
        let result = results.first(where: { $0.target == highlightedTarget })
      else { return .ignored }
      onActivate(result)
      return .handled
    }

    private func handleCancel(_ press: KeyPress) -> KeyPress.Result {
      guard press.modifiers.intersection([.command, .option, .control, .shift]).isEmpty
      else { return .ignored }
      onCancel()
      return .handled
    }
  }

  private struct SettingsSearchResultRow: View, Equatable {
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckChromeAppearance) private var chromeAppearance
    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.dynamicTypeSize) private var typeSize
    let result: SettingsSearchResult
    let isSelected: Bool
    let fromIconRail: Bool
    let glassDetailInk: Color?
    let height: CGFloat
    let accentPresentation: SettingsAccentPresentation
    let onActivate: (SettingsSearchResult) -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
      lhs.result == rhs.result && lhs.isSelected == rhs.isSelected && lhs.fromIconRail == rhs.fromIconRail
        && lhs.glassDetailInk == rhs.glassDetailInk
        && lhs.height == rhs.height && lhs.accentPresentation == rhs.accentPresentation
    }

    private var railTitleSize: CGFloat { SettingsPaperStyle.scaled(13, for: typeSize) }
    private var titleSize: CGFloat { SettingsPaperStyle.scaled(12, for: typeSize) }
    private var detailSize: CGFloat { SettingsPaperStyle.scaled(11, for: typeSize) }

    var body: some View {
      let darkSolid = SettingsPaperStyle.applies(theme: theme, chromeAppearance: chromeAppearance)
      let resultInk = Color(nsColor: NSColor(hex: "#18191B")!)
      let referenceInk = SettingsPaperStyle.usesMonochromeInk(theme)
      let titleInk = !referenceInk ? theme.color(isSelected ? .selectionText : .textPrimary)
        : fromIconRail ? Color(nsColor: NSColor(hex: isSelected ? "#F0F0F1" : "#EAEAEA")!) : darkSolid
        ? (isSelected ? resultInk : Color(nsColor: NSColor(hex: "#ECEDEF")!))
        : (isSelected ? accentPresentation.contrastingColor : accentPresentation.primaryTextColor)
      let defaultDetailInk = !referenceInk ? theme.color(isSelected ? .selectionText : .textSecondary)
        : fromIconRail ? Color(nsColor: NSColor(hex: isSelected ? "#C0C0C2" : "#B8B8BB")!) : darkSolid
        ? (isSelected ? resultInk : Color(nsColor: NSColor(hex: "#96999F")!))
        : (isSelected ? accentPresentation.contrastingColor : accentPresentation.secondaryTextColor)
      let detailInk = isSelected ? defaultDetailInk : glassDetailInk ?? defaultDetailInk
      let fill = !referenceInk ? theme.color(.selectionFill)
        : fromIconRail ? SettingsPaperStyle.selected(theme) : darkSolid
        ? Color(nsColor: NSColor(hex: "#D4D7DA")!) : accentPresentation.selectionColor
      let resultButton = Button {
        onActivate(result)
      } label: {
        HStack(spacing: 8) {
          if !fromIconRail {
            if darkSolid {
              result.destination.paperGlyph
            } else {
              Image(systemName: result.destination.systemImage)
                .accessibilityHidden(true)
            }
          }
          VStack(alignment: .leading, spacing: 2) {
            Text(result.title)
              .font(fromIconRail ? uiFont.font(size: railTitleSize, weight: .semibold)
                : darkSolid ? uiFont.font(size: titleSize, weight: .medium) : nil)
              .lineLimit(2)
              .layoutPriority(1)
              .background {
                if darkSolid {
                  SettingsSearchProbe(identifier: "settings-paper-search-title-\(result.target.identifier)")
                }
              }
            Text(result.destination.title)
              .font(darkSolid ? uiFont.font(size: detailSize,
                weight: fromIconRail ? .medium : .regular) : .caption)
              .lineLimit(1)
              .foregroundStyle(detailInk)
          }
          Spacer(minLength: 0)
          if isSelected {
            Image(systemName: "chevron.right")
              .font(fromIconRail ? .system(size: 9, weight: .medium) : nil)
              .foregroundStyle(fromIconRail ? detailInk : titleInk)
              .frame(width: fromIconRail ? 12 : nil)
              .accessibilityHidden(true)
          }
        }
      }
      return resultButton
      .buttonStyle(.plain)
      .padding(.leading, fromIconRail ? 10 : darkSolid ? 8 : 28)
      .padding(.trailing, fromIconRail ? 15 : darkSolid ? 8 : 28)
      .contentShape(Rectangle())
      .frame(maxWidth: .infinity)
      .frame(height: height)
      .foregroundStyle(titleInk)
      .background(
        isSelected ? fill : Color.clear,
        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
      )
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(result.accessibilityLabel)
      .accessibilityValue(isSelected ? "Selected" : "Result")
      .accessibilityHint("Opens this setting without changing it")
      .accessibilityAction { onActivate(result) }
      .accessibilityIdentifier("settings-search-result-\(result.target.identifier)")
      .background(
        SettingsSearchProbe(
          identifier: "settings-search-result-\(result.target.identifier)"
        )
      )
      .background {
        if isSelected {
          SettingsSearchProbe(
            identifier: "settings-search-highlight-\(result.target.identifier)"
          )
        }
      }
    }
  }

  private struct SettingsSearchResultsKeyHandler: NSViewRepresentable {
    let onSubmit: () -> Void
    let onCancel: () -> Void

    func makeNSView(context: Context) -> KeyHandlerView {
      let view = KeyHandlerView()
      view.onSubmit = onSubmit
      view.onCancel = onCancel
      view.setAccessibilityElement(false)
      return view
    }

    func updateNSView(_ view: KeyHandlerView, context: Context) {
      view.onSubmit = onSubmit
      view.onCancel = onCancel
    }

    static func dismantleNSView(_ view: KeyHandlerView, coordinator: ()) {
      view.removeMonitor()
    }

    final class KeyHandlerView: NSView {
      var onSubmit: (() -> Void)?
      var onCancel: (() -> Void)?
      private var monitor: Any?

      override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        removeMonitor()
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
          guard let self,
            event.window === window,
            event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
            let table = resultsTable(in: window?.contentView),
            window?.firstResponder === table
          else { return event }
          switch event.keyCode {
          case 36, 76:
            onSubmit?()
          case 53:
            onCancel?()
          default:
            return event
          }
          return nil
        }
      }

      func removeMonitor() {
        if let monitor {
          NSEvent.removeMonitor(monitor)
          self.monitor = nil
        }
      }

      private func resultsTable(in view: NSView?) -> NSTableView? {
        guard let view else { return nil }
        if let table = view as? NSTableView,
          table.accessibilityLabel() == "Settings search results"
        {
          return table
        }
        for subview in view.subviews {
          if let table = resultsTable(in: subview) {
            return table
          }
        }
        return nil
      }
    }
  }

  struct SettingsListSelectionStyleAdapter: NSViewRepresentable {
    let accessibilityLabel: String

    func makeNSView(context: Context) -> SelectionStyleView {
      let view = SelectionStyleView()
      view.targetAccessibilityLabel = accessibilityLabel
      view.setAccessibilityElement(false)
      return view
    }

    func updateNSView(_ view: SelectionStyleView, context: Context) {
      view.targetAccessibilityLabel = accessibilityLabel
      view.applySelectionStyle()
    }

    final class SelectionStyleView: NSView {
      var targetAccessibilityLabel = ""

      override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        styledTable = nil
        applySelectionStyle()
        DispatchQueue.main.async { [weak self] in
          self?.applySelectionStyle()
        }
      }

      override func layout() {
        super.layout()
        applySelectionStyle()
      }

      func applySelectionStyle() {
        guard let window else { return }
        if let styledTable, styledTable.window === window {
          if styledTable.selectionHighlightStyle != .none {
            styledTable.selectionHighlightStyle = .none
          }
          return
        }
        guard let table = nearestTable() else { return }
        table.selectionHighlightStyle = .none
        styledTable = table
      }

      private weak var styledTable: NSTableView?

      private func nearestTable() -> NSTableView? {
        var ancestor = superview
        while let candidate = ancestor {
          let tables = descendantTables(in: candidate)
          if tables.count == 1 {
            return tables[0]
          }
          ancestor = candidate.superview
        }
        guard let contentView = window?.contentView else { return nil }
        return matchingTable(in: contentView)
      }

      private func descendantTables(in view: NSView) -> [NSTableView] {
        var tables = view.subviews.compactMap { $0 as? NSTableView }
        for subview in view.subviews {
          tables.append(contentsOf: descendantTables(in: subview))
        }
        return tables
      }

      private func matchingTable(in view: NSView) -> NSTableView? {
        if let table = view as? NSTableView,
          table.accessibilityLabel() == targetAccessibilityLabel
        {
          return table
        }
        for subview in view.subviews {
          if let table = matchingTable(in: subview) {
            return table
          }
        }
        return nil
      }
    }
  }

  @MainActor
  final class SettingsSearchInputModality: ObservableObject {
    static let shared = SettingsSearchInputModality()

    @Published private var lastInput: (windowNumber: Int, isKeyboard: Bool)?
    private(set) var inputID = UUID()
    #if DEBUG
    var readinessReturnObservation: (@MainActor (AnyObject?, String) -> Void)?
    #endif

    var showsKeyboardFocusCue: Bool {
      guard let lastInput else { return false }
      return lastInput.isKeyboard && lastInput.windowNumber == NSApp.keyWindow?.windowNumber
    }

    func record(isKeyboardInput: Bool, windowNumber: Int) {
      inputID = UUID()
      if lastInput?.windowNumber != windowNumber || lastInput?.isKeyboard != isKeyboardInput {
        lastInput = (windowNumber: windowNumber, isKeyboard: isKeyboardInput)
      }
    }
  }

  @MainActor
  final class SettingsKeyboardFocusReturnAttachment: ObservableObject {
    private(set) weak var view: NSView?
    private(set) var generation = UUID()

    func bind(to view: NSView?) {
      self.view = view
      invalidate()
    }

    func invalidate() {
      generation = UUID()
    }

    func publishReturnRequest(
      inputID: UUID,
      to request: Binding<SettingsKeyboardFocusReturnRequest?>
    ) {
      guard let window = view?.window else {
        request.wrappedValue = nil
        return
      }
      request.wrappedValue = SettingsKeyboardFocusReturnRequest(window: window, inputID: inputID)
    }

    func matches(
      _ request: SettingsKeyboardFocusReturnRequest,
      generation: UUID,
      inputID: UUID
    ) -> Bool {
      guard self.generation == generation, request.inputID == inputID,
        let view, let window = request.window
      else { return false }
      return view.window === window
    }
  }

  private struct SettingsSearchAnchorModifier: ViewModifier {
    let target: SettingsSearchTarget
    let request: SettingsSearchRequest?
    @Environment(\.settingsKeyboardFocusReturnRequest) private var keyboardReturnRequest
    #if DEBUG
    @Environment(\.settingsReadinessReturnObservationSource)
      private var readinessReturnObservationSource: AnyObject?
    #endif
    @FocusState private var isKeyboardFocused: Bool
    @AccessibilityFocusState private var isFocused: Bool
    @ObservedObject private var inputModality = SettingsSearchInputModality.shared
    @StateObject private var returnAttachment: SettingsKeyboardFocusReturnAttachment

    init(
      target: SettingsSearchTarget,
      request: SettingsSearchRequest?,
      returnAttachment: SettingsKeyboardFocusReturnAttachment? = nil
    ) {
      self.target = target
      self.request = request
      _returnAttachment = StateObject(
        wrappedValue: returnAttachment ?? SettingsKeyboardFocusReturnAttachment()
      )
    }

    private var isKeyboardFocusCueVisible: Bool {
      isKeyboardFocused && inputModality.showsKeyboardFocusCue
        && !(NSApp.keyWindow?.firstResponder is NSText)
    }

    private var isRevealed: Bool {
      request?.anchor == target
    }

    func body(content: Content) -> some View {
      content
        .id(target)
        .accessibilityIdentifier(target.accessibilityIdentifier)
        .accessibilityLabel(target.focusLabel)
        .focusable()
        .focusEffectDisabled()
        .focused($isKeyboardFocused)
        .accessibilityFocused($isFocused)
        .background {
          SettingsSearchProbe(
            identifier: target.accessibilityIdentifier,
            returnAttachment: returnAttachment
          )
          if isKeyboardFocused {
            SettingsSearchProbe(identifier: "settings-keyboard-focus-\(target.identifier)")
          }
          if isKeyboardFocusCueVisible {
            SettingsSearchProbe(identifier: "settings-keyboard-focus-cue-\(target.identifier)")
          }
        }
        .overlay(alignment: .bottom) {
          if isRevealed {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
              .strokeBorder(
                Color.primary.opacity(0.72),
                style: StrokeStyle(lineWidth: 2, dash: [4, 3])
              )
              .allowsHitTesting(false)
              .accessibilityHidden(true)
          } else if isKeyboardFocusCueVisible {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
              .strokeBorder(Color.primary.opacity(0.72), lineWidth: 1.5)
              .allowsHitTesting(false)
              .accessibilityHidden(true)
          }
        }
        .overlay(alignment: .topTrailing) {
          if isRevealed {
            Image(systemName: "scope")
              .padding(4)
              .background(.regularMaterial, in: Circle())
              .padding(4)
              .allowsHitTesting(false)
              .accessibilityHidden(true)
          }
        }
        .onChange(of: request?.id, initial: true) { _, _ in
          if target.usesVocabularyFocusLifecycle {
            if !isRevealed {
              isKeyboardFocused = false
              isFocused = false
            }
            return
          }
          guard isRevealed else {
            isFocused = false
            return
          }
          Task { @MainActor in
            await Task.yield()
            isKeyboardFocused = true
            isFocused = true
          }
        }
        .task(id: target.usesVocabularyFocusLifecycle ? request?.id : nil) {
          guard target.usesVocabularyFocusLifecycle, isRevealed else { return }
          await Task.yield()
          guard !Task.isCancelled, isRevealed else { return }
          isKeyboardFocused = true
          isFocused = true
        }
        .task(id: keyboardReturnRequest.wrappedValue?.id) { @MainActor in
          #if DEBUG
          if target == .dictationStatus {
            inputModality.readinessReturnObservation?(
              readinessReturnObservationSource,
              "[F93-readiness-return:consumer] requestPresent=\(keyboardReturnRequest.wrappedValue != nil)"
            )
          }
          #endif
          guard let returnRequest = keyboardReturnRequest.wrappedValue else { return }
          let generation = returnAttachment.generation
          await Task.yield()
          #if DEBUG
          if target == .dictationStatus {
            inputModality.readinessReturnObservation?(
              readinessReturnObservationSource,
              "[F93-readiness-return:yield] cancelled=\(Task.isCancelled) sameID=\(keyboardReturnRequest.wrappedValue?.id == returnRequest.id) nativeViewPresent=\(returnAttachment.view != nil) generationMatches=\(returnAttachment.generation == generation) inputMatches=\(returnRequest.inputID == inputModality.inputID) requestWindowPresent=\(returnRequest.window != nil)"
            )
            inputModality.readinessReturnObservation?(
              readinessReturnObservationSource,
              "[F93-readiness-return:yield] attachmentMatchesRequestWindow=\(returnAttachment.view?.window != nil && returnRequest.window != nil && returnAttachment.view?.window === returnRequest.window) appActive=\(NSApp.isActive) keyMatchesRequestWindow=\(NSApp.keyWindow != nil && returnRequest.window != nil && NSApp.keyWindow === returnRequest.window) requestWindowIsKey=\(returnRequest.window?.isKeyWindow == true) requestWindowVisible=\(returnRequest.window?.isVisible == true)"
            )
          }
          #endif
          guard !Task.isCancelled, keyboardReturnRequest.wrappedValue?.id == returnRequest.id else { return }
          keyboardReturnRequest.wrappedValue = nil
          guard NSApp.isActive,
            let window = returnRequest.window,
            returnAttachment.matches(
              returnRequest, generation: generation, inputID: inputModality.inputID
            ),
            NSApp.keyWindow === window,
            window.isKeyWindow, window.isVisible
          else { return }
          #if DEBUG
          if target == .dictationStatus {
            inputModality.readinessReturnObservation?(
              readinessReturnObservationSource,
              "[F93-readiness-return:accepted] accepted=true"
            )
          }
          #endif
          inputModality.record(isKeyboardInput: true, windowNumber: window.windowNumber)
          isKeyboardFocused = true
          isFocused = true
        }
        .onDisappear {
          returnAttachment.invalidate()
          guard target.usesVocabularyFocusLifecycle else { return }
          isKeyboardFocused = false
          isFocused = false
        }
    }
  }

  struct SettingsSearchProbe: NSViewRepresentable {
    let identifier: String
    var returnAttachment: SettingsKeyboardFocusReturnAttachment? = nil

    func makeNSView(context: Context) -> ProbeView {
      let view = ProbeView()
      view.probeIdentifier = identifier
      view.bind(to: returnAttachment)
      view.setAccessibilityElement(false)
      view.setAccessibilityIdentifier(identifier)
      return view
    }

    func updateNSView(_ view: ProbeView, context: Context) {
      view.probeIdentifier = identifier
      view.bind(to: returnAttachment)
      view.setAccessibilityIdentifier(identifier)
    }

    static func dismantleNSView(_ view: ProbeView, coordinator: ()) {
      view.bind(to: nil)
    }

    final class ProbeView: NSView {
      var probeIdentifier = ""
      private weak var returnAttachment: SettingsKeyboardFocusReturnAttachment?

      func bind(to attachment: SettingsKeyboardFocusReturnAttachment?) {
        guard returnAttachment !== attachment else { return }
        if returnAttachment?.view === self {
          returnAttachment?.bind(to: nil)
        }
        returnAttachment = attachment
        attachment?.bind(to: self)
      }

      override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard returnAttachment?.view === self else { return }
        returnAttachment?.invalidate()
      }
    }
  }

  extension View {
    func settingsSearchAnchor(
      _ target: SettingsSearchTarget,
      request: SettingsSearchRequest?
    ) -> some View {
      modifier(SettingsSearchAnchorModifier(target: target, request: request))
    }

    func settingsSearchAnchor(
      _ target: SettingsSearchTarget,
      request: SettingsSearchRequest?,
      returnAttachment: () -> SettingsKeyboardFocusReturnAttachment?
    ) -> some View {
      modifier(
        SettingsSearchAnchorModifier(
          target: target, request: request, returnAttachment: returnAttachment()
        )
      )
    }
  }

#endif
