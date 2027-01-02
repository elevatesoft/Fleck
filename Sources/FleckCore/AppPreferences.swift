import Foundation

public enum AppTheme: String, Codable, CaseIterable, Sendable {
  case system, light, dark
}

public enum FleckChromeAppearance: String, Codable, CaseIterable, Sendable {
  case solid, glass
}

package enum FleckMonochromeGlassStyle: String, Codable, CaseIterable, Sendable {
  case neutral, smoke, pearl, frosted
}

package enum FleckNotesSolidTheme: String, Codable, CaseIterable, Identifiable, Sendable {
  case everforest, evernight, firecrawl, tidal

  package var id: Self { self }
  package var title: String { rawValue.capitalized }
}

public struct AppPreferences: Codable, Equatable, Sendable {
  public static let currentEditorTypographyVersion = 1
  public static let currentPanelSizingVersion = 2
  public static let defaultAccentHex = "#6B6B70"
  public static let defaultScrollEdgeBlurAmount = 0.35
  public static let defaultUIFontSize: Double = 13
  public static let uiFontSizeRange: ClosedRange<Double> = 10...22
  package static let defaultNotesGlassImageOpacity = 0.60
  package static let defaultNotesBackgroundBlur = 0.25
  package static let defaultNotesBackgroundDim = 0.20
  package static let defaultNotesBackgroundFade = 0.0

  public var fontFamily: String
  public var fontSize: Double
  public var uiFontFamily: String? {
    didSet { uiFontFamily = Self.normalizedUIFontFamily(uiFontFamily) }
  }
  public var uiFontSize: Double {
    didSet { uiFontSize = Self.clampedUIFontSize(uiFontSize) }
  }
  public var editorTypographyVersion: Int
  public var accentHex: String
  public var editorTextHex: String?
  public var editorBackgroundHex: String?
  public var panelOpacity: Double
  public var theme: AppTheme
  public var colorTheme: FleckColorTheme
  package var notesSolidTheme: FleckNotesSolidTheme?
  package var customColors: FleckCustomColors?
  public var chromeAppearance: FleckChromeAppearance
  package var monochromeGlassStyle: FleckMonochromeGlassStyle = .neutral
  package var notesGlassImageOpacity = Self.defaultNotesGlassImageOpacity {
    didSet { notesGlassImageOpacity = Self.clampedNotesGlassImageOpacity(notesGlassImageOpacity) }
  }
  package var notesBackgroundBlur = Self.defaultNotesBackgroundBlur {
    didSet { notesBackgroundBlur = Self.clampedUnit(notesBackgroundBlur, fallback: Self.defaultNotesBackgroundBlur) }
  }
  package var notesBackgroundDim = Self.defaultNotesBackgroundDim {
    didSet { notesBackgroundDim = Self.clampedUnit(notesBackgroundDim, fallback: Self.defaultNotesBackgroundDim) }
  }
  package var notesBackgroundFade = Self.defaultNotesBackgroundFade {
    didSet { notesBackgroundFade = Self.clampedUnit(notesBackgroundFade, fallback: Self.defaultNotesBackgroundFade) }
  }
  package var notesBackgroundGrain = false
  /// Whether the cleanup model rewords dictations. Nil until the person chooses.
  public var improvesDictationWording: Bool?
  public var panelWidth: Double
  public var panelHeight: Double
  public var panelSizingVersion: Int
  public var pinnedPanelWidth: Double
  public var pinnedPanelHeight: Double
  public var showFormattingBar: Bool
  public var reduceMotionInFleck: Bool
  public var showScrollEdgeBlur: Bool
  public var scrollEdgeBlurAmount: Double
  public var showAgentUpdateBanners: Bool
  public var suggestVocabularyFromEdits: Bool
  public var isUnfiledCompact: Bool
  public var confirmBeforeMovingNotesToTrash: Bool
  public var automaticLists: Bool
  public var launchAtLogin: Bool
  public var shortcuts: [Shortcut]
  public var dictationSpeechEngine: DictationSpeechEngine
  private var legacyDictationShortcut: DictationShortcut
  @available(*, deprecated, message: "Use dictationModifierKey")
  public var dictationShortcut: DictationShortcut {
    get { legacyDictationShortcut }
    set { legacyDictationShortcut = newValue }
  }
  public var dictationCapturePreference: DictationCapturePreference
  public var dictationModifierKey: DictationModifierKey
  public var dictationCapsuleDock: DictationCapsuleDock {
    didSet { dictationCapsuleDock = dictationCapsuleDock.supportedPlacement }
  }
  public var dictationHistoryEnabled: Bool
  public var dictationCapsuleEnabled: Bool
  public var showDictationShortcutGuide: Bool
  public var dictationMicrophoneUID: String?
  public var pendingDictationModelID: String?
  public var pendingCleanupModelID: String?
  public var pinnedLocalModelKeys: [String]
  public var onboardingProgress: OnboardingProgress?

  public init(
    fontFamily: String = "Avenir Next", fontSize: Double = 17,
    uiFontFamily: String? = nil, uiFontSize: Double = AppPreferences.defaultUIFontSize,
    editorTypographyVersion: Int = AppPreferences.currentEditorTypographyVersion,
    accentHex: String = AppPreferences.defaultAccentHex, editorTextHex: String? = nil,
    editorBackgroundHex: String? = nil, panelOpacity: Double = 0.82,
    theme: AppTheme = .system,
    colorTheme: FleckColorTheme = .monochrome,
    chromeAppearance: FleckChromeAppearance = .solid,
    panelWidth: Double = 800, panelHeight: Double = 430,
    panelSizingVersion: Int = AppPreferences.currentPanelSizingVersion,
    pinnedPanelWidth: Double = 800, pinnedPanelHeight: Double = 430,
    showFormattingBar: Bool = true, showScrollEdgeBlur: Bool = false,
    reduceMotionInFleck: Bool = false,
    scrollEdgeBlurAmount: Double = AppPreferences.defaultScrollEdgeBlurAmount,
    showAgentUpdateBanners: Bool = true,
    suggestVocabularyFromEdits: Bool = true,
    isUnfiledCompact: Bool = false,
    confirmBeforeMovingNotesToTrash: Bool = true, automaticLists: Bool = true,
    launchAtLogin: Bool = false,
    shortcuts: [Shortcut] = Shortcut.defaults,
    dictationSpeechEngine: DictationSpeechEngine = .standard,
    dictationShortcut: DictationShortcut = DictationShortcut(),
    dictationCapturePreference: DictationCapturePreference = .automatic,
    dictationModifierKey: DictationModifierKey = .rightOption,
    dictationCapsuleDock: DictationCapsuleDock = .bottom,
    dictationHistoryEnabled: Bool = true,
    dictationCapsuleEnabled: Bool = true,
    showDictationShortcutGuide: Bool = true,
    dictationMicrophoneUID: String? = nil,
    pendingDictationModelID: String? = nil,
    pendingCleanupModelID: String? = nil,
    pinnedLocalModelKeys: [String] = [],
    onboardingProgress: OnboardingProgress? = nil
  ) {
    self.fontFamily = fontFamily
    self.fontSize = fontSize
    self.uiFontFamily = Self.normalizedUIFontFamily(uiFontFamily)
    self.uiFontSize = Self.clampedUIFontSize(uiFontSize)
    self.editorTypographyVersion = editorTypographyVersion
    self.accentHex = accentHex
    self.editorTextHex = editorTextHex
    self.editorBackgroundHex = editorBackgroundHex
    self.panelOpacity = panelOpacity
    self.theme = theme
    self.colorTheme = colorTheme
    self.chromeAppearance = chromeAppearance
    self.panelWidth = Self.clampedPanelDimension(panelWidth, minimum: 380)
    self.panelHeight = Self.clampedPanelDimension(panelHeight, minimum: 300)
    self.panelSizingVersion = panelSizingVersion
    self.pinnedPanelWidth = Self.clampedPanelDimension(pinnedPanelWidth, minimum: 480)
    self.pinnedPanelHeight = Self.clampedPanelDimension(pinnedPanelHeight, minimum: 320)
    self.showFormattingBar = showFormattingBar
    self.reduceMotionInFleck = reduceMotionInFleck
    self.showScrollEdgeBlur = showScrollEdgeBlur
    self.scrollEdgeBlurAmount = Self.clampedScrollEdgeBlurAmount(scrollEdgeBlurAmount)
    self.showAgentUpdateBanners = showAgentUpdateBanners
    self.suggestVocabularyFromEdits = suggestVocabularyFromEdits
    self.isUnfiledCompact = isUnfiledCompact
    self.confirmBeforeMovingNotesToTrash = confirmBeforeMovingNotesToTrash
    self.automaticLists = automaticLists
    self.launchAtLogin = launchAtLogin
    self.shortcuts = shortcuts
    self.dictationSpeechEngine =
      CleanDictationFeatures.enhancedLocalCandidateEnabled
      ? dictationSpeechEngine
      : .standard
    self.legacyDictationShortcut = dictationShortcut
    self.dictationCapturePreference = dictationCapturePreference
    self.dictationModifierKey = dictationModifierKey
    self.dictationCapsuleDock = dictationCapsuleDock.supportedPlacement
    self.dictationHistoryEnabled = dictationHistoryEnabled
    self.dictationCapsuleEnabled = dictationCapsuleEnabled
    self.showDictationShortcutGuide = showDictationShortcutGuide
    self.dictationMicrophoneUID = dictationMicrophoneUID
    self.pendingDictationModelID = pendingDictationModelID
    self.pendingCleanupModelID = pendingCleanupModelID
    self.pinnedLocalModelKeys = Array(Set(pinnedLocalModelKeys)).sorted()
    self.onboardingProgress = onboardingProgress
  }

  private enum CodingKeys: String, CodingKey {
    case fontFamily, fontSize, uiFontFamily, uiFontSize, editorTypographyVersion, accentHex, editorTextHex,
      editorBackgroundHex, panelOpacity, theme, colorTheme, chromeAppearance, panelWidth, panelHeight, panelSizingVersion,
      pinnedPanelWidth, pinnedPanelHeight, showFormattingBar, showScrollEdgeBlur,
      scrollEdgeBlurAmount, showAgentUpdateBanners, suggestVocabularyFromEdits, reduceMotionInFleck,
      isUnfiledCompact, confirmBeforeMovingNotesToTrash, automaticLists,
      launchAtLogin, shortcuts, dictationSpeechEngine,
      legacyDictationShortcut = "dictationShortcut", dictationModifierKey,
      dictationCapturePreference, dictationCapsuleDock, dictationHistoryEnabled, dictationCapsuleEnabled,
      showDictationShortcutGuide, dictationMicrophoneUID,
      pendingDictationModelID, pendingCleanupModelID, pinnedLocalModelKeys,
      onboardingProgress, notesSolidTheme, customColors, monochromeGlassStyle, notesGlassImageOpacity,
      notesBackgroundBlur, notesBackgroundDim, notesBackgroundFade, notesBackgroundGrain,
      improvesDictationWording
  }
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    let decodedChromeAppearance = try c.decodeIfPresent(
      FleckChromeAppearance.self,
      forKey: .chromeAppearance
    )
    let decodedAccentHex = try c.decodeIfPresent(String.self, forKey: .accentHex)
    let decodedFamily =
      try c.decodeIfPresent(String.self, forKey: .fontFamily)
      ?? "Avenir Next"
    let decodedSize =
      try c.decodeIfPresent(Double.self, forKey: .fontSize)
      ?? 17
    let decodedTypographyVersion =
      try c.decodeIfPresent(Int.self, forKey: .editorTypographyVersion)
    let migratesUntouchedTypography =
      decodedTypographyVersion == nil
      && decodedFamily == ".AppleSystemUIFont"
      && decodedSize == 15
    let decodedPanelSizingVersion = Self.decodedSizingField(
      Int?.self,
      from: c,
      forKey: .panelSizingVersion,
      fallback: nil
    )
    let panelWidthFallback: Double
    switch decodedPanelSizingVersion {
    case .some(1):
      panelWidthFallback = 640
    case .some(let version) where version >= Self.currentPanelSizingVersion:
      panelWidthFallback = 800
    default:
      panelWidthFallback = 520
    }
    let decodedPanelWidth = Self.decodedSizingField(
      Double.self,
      from: c,
      forKey: .panelWidth,
      fallback: panelWidthFallback
    )
    let decodedPanelHeight = Self.decodedSizingField(
      Double.self,
      from: c,
      forKey: .panelHeight,
      fallback: 430
    )
    let migratesUntouchedPanelSize =
      decodedPanelSizingVersion == nil
      && decodedPanelWidth == 520
      && decodedPanelHeight == 430
    let migratesPreviousPanelDefault =
      (decodedPanelSizingVersion ?? 0) < Self.currentPanelSizingVersion
      && decodedPanelWidth == 640
      && decodedPanelHeight == 430
    let resolvedPanelWidth = migratesUntouchedPanelSize || migratesPreviousPanelDefault
      ? 800
      : decodedPanelWidth
    let resolvedPanelHeight = decodedPanelHeight
    let decodedPinnedPanelWidth = Self.decodedSizingField(
      Double.self,
      from: c,
      forKey: .pinnedPanelWidth,
      fallback: 800
    )
    let decodedPinnedPanelHeight = Self.decodedSizingField(
      Double.self,
      from: c,
      forKey: .pinnedPanelHeight,
      fallback: 430
    )
    let migratesPreviousPinnedPanelDefault =
      (decodedPanelSizingVersion ?? 0) < Self.currentPanelSizingVersion
      && decodedPinnedPanelWidth == 640
      && decodedPinnedPanelHeight == 430
    self.init(
      fontFamily: migratesUntouchedTypography ? "Avenir Next" : decodedFamily,
      fontSize: migratesUntouchedTypography ? 17 : decodedSize,
      uiFontFamily: try? c.decodeIfPresent(String.self, forKey: .uiFontFamily),
      uiFontSize: (try? c.decodeIfPresent(Double.self, forKey: .uiFontSize)) ?? Self.defaultUIFontSize,
      editorTypographyVersion:
        decodedTypographyVersion ?? Self.currentEditorTypographyVersion,
      accentHex: decodedAccentHex ?? Self.defaultAccentHex,
      editorTextHex: try c.decodeIfPresent(String.self, forKey: .editorTextHex),
      editorBackgroundHex: try c.decodeIfPresent(String.self, forKey: .editorBackgroundHex),
      panelOpacity: try c.decodeIfPresent(Double.self, forKey: .panelOpacity) ?? 0.82,
      theme: try c.decodeIfPresent(AppTheme.self, forKey: .theme) ?? .system,
      colorTheme: try c.decodeIfPresent(FleckColorTheme.self, forKey: .colorTheme) ?? .monochrome,
      chromeAppearance: decodedChromeAppearance ?? .solid,
      panelWidth: resolvedPanelWidth,
      panelHeight: resolvedPanelHeight,
      panelSizingVersion: max(
        decodedPanelSizingVersion ?? Self.currentPanelSizingVersion,
        Self.currentPanelSizingVersion
      ),
      pinnedPanelWidth: migratesPreviousPinnedPanelDefault ? 800 : decodedPinnedPanelWidth,
      pinnedPanelHeight: decodedPinnedPanelHeight,
      showFormattingBar: try c.decodeIfPresent(Bool.self, forKey: .showFormattingBar) ?? true,
      showScrollEdgeBlur: try c.decodeIfPresent(Bool.self, forKey: .showScrollEdgeBlur) ?? false,
      reduceMotionInFleck: try c.decodeIfPresent(Bool.self, forKey: .reduceMotionInFleck) ?? false,
      scrollEdgeBlurAmount: try c.decodeIfPresent(
        Double.self,
        forKey: .scrollEdgeBlurAmount
      ) ?? Self.defaultScrollEdgeBlurAmount,
      showAgentUpdateBanners: try c.decodeIfPresent(
        Bool.self,
        forKey: .showAgentUpdateBanners
      ) ?? true,
      suggestVocabularyFromEdits: try c.decodeIfPresent(
        Bool.self,
        forKey: .suggestVocabularyFromEdits
      ) ?? true,
      isUnfiledCompact: try c.decodeIfPresent(Bool.self, forKey: .isUnfiledCompact) ?? false,
      confirmBeforeMovingNotesToTrash: try c.decodeIfPresent(
        Bool.self,
        forKey: .confirmBeforeMovingNotesToTrash
      ) ?? true,
      automaticLists: try c.decodeIfPresent(Bool.self, forKey: .automaticLists) ?? true,
      launchAtLogin: try c.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? false,
      shortcuts: try c.decodeIfPresent([Shortcut].self, forKey: .shortcuts) ?? Shortcut.defaults,
      dictationSpeechEngine: try c.decodeIfPresent(DictationSpeechEngine.self, forKey: .dictationSpeechEngine) ?? .standard,
      dictationShortcut: try c.decodeIfPresent(
        DictationShortcut.self,
        forKey: .legacyDictationShortcut
      ) ?? DictationShortcut(),
      dictationCapturePreference: (try? c.decodeIfPresent(
        DictationCapturePreference.self, forKey: .dictationCapturePreference
      )) ?? .automatic,
      dictationModifierKey: try c.decodeIfPresent(
        DictationModifierKey.self,
        forKey: .dictationModifierKey
      ) ?? .rightOption,
      dictationCapsuleDock: try c.decodeIfPresent(
        DictationCapsuleDock.self,
        forKey: .dictationCapsuleDock
      ) ?? .bottom,
      dictationHistoryEnabled: try c.decodeIfPresent(Bool.self, forKey: .dictationHistoryEnabled) ?? true,
      dictationCapsuleEnabled: try c.decodeIfPresent(Bool.self, forKey: .dictationCapsuleEnabled) ?? true,
      showDictationShortcutGuide: try c.decodeIfPresent(
        Bool.self,
        forKey: .showDictationShortcutGuide
      ) ?? true,
      dictationMicrophoneUID: try c.decodeIfPresent(String.self, forKey: .dictationMicrophoneUID),
      pendingDictationModelID: try c.decodeIfPresent(
        String.self,
        forKey: .pendingDictationModelID
      ),
      pendingCleanupModelID: try c.decodeIfPresent(
        String.self,
        forKey: .pendingCleanupModelID
      ),
      pinnedLocalModelKeys: try c.decodeIfPresent(
        [String].self,
        forKey: .pinnedLocalModelKeys
      ) ?? [],
      onboardingProgress: try c.decodeIfPresent(
        OnboardingProgress.self,
        forKey: .onboardingProgress
      ))
    notesSolidTheme = try? c.decodeIfPresent(FleckNotesSolidTheme.self, forKey: .notesSolidTheme)
    customColors = try? c.decodeIfPresent(FleckCustomColors.self, forKey: .customColors)
    monochromeGlassStyle = (try? c.decodeIfPresent(FleckMonochromeGlassStyle.self,
      forKey: .monochromeGlassStyle)) ?? .neutral
    notesGlassImageOpacity = Self.clampedNotesGlassImageOpacity(
      (try? c.decodeIfPresent(Double.self, forKey: .notesGlassImageOpacity))
        ?? Self.defaultNotesGlassImageOpacity
    )
    notesBackgroundBlur = Self.clampedUnit(
      (try? c.decodeIfPresent(Double.self, forKey: .notesBackgroundBlur)) ?? Self.defaultNotesBackgroundBlur,
      fallback: Self.defaultNotesBackgroundBlur)
    notesBackgroundDim = Self.clampedUnit(
      (try? c.decodeIfPresent(Double.self, forKey: .notesBackgroundDim)) ?? Self.defaultNotesBackgroundDim,
      fallback: Self.defaultNotesBackgroundDim)
    notesBackgroundFade = Self.clampedUnit(
      (try? c.decodeIfPresent(Double.self, forKey: .notesBackgroundFade)) ?? Self.defaultNotesBackgroundFade,
      fallback: Self.defaultNotesBackgroundFade)
    notesBackgroundGrain = (try? c.decodeIfPresent(Bool.self, forKey: .notesBackgroundGrain)) ?? false
    improvesDictationWording = try? c.decodeIfPresent(Bool.self, forKey: .improvesDictationWording)
  }

  package mutating func resetNotesBackgroundAdjustments() {
    notesGlassImageOpacity = Self.defaultNotesGlassImageOpacity
    notesBackgroundBlur = Self.defaultNotesBackgroundBlur
    notesBackgroundDim = Self.defaultNotesBackgroundDim
    notesBackgroundFade = Self.defaultNotesBackgroundFade
    notesBackgroundGrain = false
  }

  package var hasDefaultNotesBackgroundAdjustments: Bool {
    notesGlassImageOpacity == Self.defaultNotesGlassImageOpacity
      && notesBackgroundBlur == Self.defaultNotesBackgroundBlur
      && notesBackgroundDim == Self.defaultNotesBackgroundDim
      && notesBackgroundFade == Self.defaultNotesBackgroundFade
      && !notesBackgroundGrain
  }

  private static func clampedNotesGlassImageOpacity(_ value: Double) -> Double {
    clampedUnit(value, fallback: defaultNotesGlassImageOpacity)
  }

  private static func clampedUnit(_ value: Double, fallback: Double) -> Double {
    value.isFinite ? min(1, max(0, value)) : fallback
  }

  public static func clampedScrollEdgeBlurAmount(_ value: Double) -> Double {
    guard value.isFinite else { return defaultScrollEdgeBlurAmount }
    return min(1, max(0, value))
  }

  private static func normalizedUIFontFamily(_ value: String?) -> String? {
    guard let family = value?.trimmingCharacters(in: .whitespacesAndNewlines),
      !family.isEmpty, !family.hasPrefix("."),
      !family.contains("/"), !family.contains("\\"),
      family.rangeOfCharacter(from: .controlCharacters) == nil
    else { return nil }
    return family
  }

  private static func clampedUIFontSize(_ size: Double) -> Double {
    guard size.isFinite else { return defaultUIFontSize }
    return min(uiFontSizeRange.upperBound, max(uiFontSizeRange.lowerBound, size))
  }

  private static func clampedPanelDimension(
    _ value: Double,
    minimum: Double
  ) -> Double {
    guard value.isFinite else { return minimum }
    return max(value, minimum)
  }

  private static func decodedSizingField<T: Decodable>(
    _ type: T.Type,
    from container: KeyedDecodingContainer<CodingKeys>,
    forKey key: CodingKeys,
    fallback: T
  ) -> T {
    (try? container.decodeIfPresent(type, forKey: key)) ?? fallback
  }
}

public struct Shortcut: Identifiable, Codable, Equatable, Sendable {
  public enum Action: String, Codable, CaseIterable, Sendable {
    case togglePanel, newNote, closeNote, nextNote, previousNote
    public var title: String {
      switch self {
      case .togglePanel: "Show or hide notes"
      case .newNote: "New note"
      case .closeNote: "Close note"
      case .nextNote: "Next note"
      case .previousNote: "Previous note"
      }
    }
  }
  public enum Modifier: String, Codable, CaseIterable, Sendable {
    case command, shift, control, option
  }
  public var id: Action { action }
  public var action: Action
  public var key: String?
  public var modifiers: [String]

  public init(action: Action, key: String?, modifiers: [String]) {
    self.action = action
    let normalized = key?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    self.key = normalized?.isEmpty == false ? normalized : nil
    self.modifiers = Self.normalizedModifiers(modifiers)
  }
  public var isEnabled: Bool { key != nil }
  public var isValid: Bool {
    guard let key else { return modifiers.isEmpty }
    return !key.isEmpty
  }
  public static func normalizedModifiers(_ values: [String]) -> [String] {
    Modifier.allCases.map(\.rawValue).filter { values.contains($0) }
  }
  public static func conflicts(in shortcuts: [Shortcut]) -> Set<Action> {
    var seen: [String: Action] = [:]
    var result = Set<Action>()
    for shortcut in shortcuts where shortcut.isEnabled {
      let signature = shortcut.modifiers.joined(separator: "+") + ":" + (shortcut.key ?? "")
      if let prior = seen[signature] {
        result.insert(prior)
        result.insert(shortcut.action)
      } else {
        seen[signature] = shortcut.action
      }
    }
    return result
  }
  public static let defaults = [
    Shortcut(action: .togglePanel, key: "n", modifiers: ["command", "shift"]),
    Shortcut(action: .newNote, key: "t", modifiers: ["command"]),
    Shortcut(action: .closeNote, key: "w", modifiers: ["command"]),
    Shortcut(action: .nextNote, key: "tab", modifiers: ["control"]),
    Shortcut(action: .previousNote, key: "tab", modifiers: ["control", "shift"]),
  ]
}
