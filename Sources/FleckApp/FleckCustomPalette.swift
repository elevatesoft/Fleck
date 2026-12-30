#if os(macOS)
  import AppKit
  import FleckCore

  enum FleckCustomPalette {
    static let primary: [FleckThemeColor] = [.accent, .editorOpaque, .textPrimary]
    static let advanced: [FleckThemeColor] = [
      .textSecondary, .caption, .accentText, .sidebar, .card, .raised, .border,
      .selectionFill, .selectionText, .hoverFill, .focusRing, .link,
    ]
    private static let settingsRoles: Set<FleckThemeColor> = [
      .accentText, .selectionFill, .selectionText, .focusRing, .link,
    ]
    private struct CacheEntry {
      let raw: [String: String]
      let base: FleckThemeSnapshot
      let resolved: FleckThemeSnapshot
    }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cached: [Bool: CacheEntry] = [:]

    static func explicit(_ overrides: FleckCustomColors?, appearance: FleckThemeAppearance) -> [FleckThemeColor: String] {
      var colors: [FleckThemeColor: String] = [:]
      guard let overrides else { return colors }
      for (key, value) in overrides.values(in: appearance) {
        guard let role = FleckThemeColor(rawValue: key), (primary.contains(role) || advanced.contains(role)),
          let hex = FleckColorHex.normalizedUserInput(value)
        else { continue }
        colors[role] = hex
      }
      return colors
    }

    static func applying(_ overrides: FleckCustomColors?, to base: FleckThemeSnapshot, settings: Bool = false) -> FleckThemeSnapshot {
      guard let overrides else { return base }
      let raw = overrides.values(in: base.appearance)
      guard !raw.isEmpty else { return base }
      if let entry = lock.withLock({ cached[settings] }), entry.base == base, entry.raw == raw {
        return entry.resolved
      }
      let resolved = resolve(overrides, base: base, settings: settings)
      lock.withLock { cached[settings] = CacheEntry(raw: raw, base: base, resolved: resolved) }
      return resolved
    }

    private static func resolve(_ overrides: FleckCustomColors, base: FleckThemeSnapshot, settings: Bool) -> FleckThemeSnapshot {
      let explicit = explicit(overrides, appearance: base.appearance)
      guard !explicit.isEmpty else { return base }
      var colors: [FleckThemeColor: String] = [:]
      let background = (!settings ? explicit[.editorOpaque] : nil).flatMap(FleckColorHex.nsColor(from:))
      let foreground = (!settings ? explicit[.textPrimary] : nil).flatMap(FleckColorHex.nsColor(from:))
      let canvas = background ?? base.nsColor(.editorOpaque)
      let bodyInk = foreground ?? base.nsColor(.textPrimary)
      let controlInk = FleckColorContrast.accessibleForeground(bodyInk, against: canvas)
      let minimum = base.increasedContrast ? 7.0 : 4.5
      func store(_ color: NSColor, as role: FleckThemeColor) {
        if let hex = FleckColorHex.hex(from: color) { colors[role] = hex }
      }
      func tint(_ ink: NSColor, over surface: NSColor, amount: CGFloat) -> NSColor {
        FleckColorContrast.composite(ink.withAlphaComponent(amount), over: surface)
      }
      func resolved(_ role: FleckThemeColor) -> NSColor {
        if let value = colors[role], let color = FleckColorHex.nsColor(from: value) { return color }
        return base.nsColor(role)
      }
      if let background {
        store(background, as: .window)
        store(background, as: .editorOpaque)
        store(tint(controlInk, over: background, amount: 0.045), as: .sidebar)
        store(tint(controlInk, over: background, amount: 0.025), as: .card)
        store(tint(controlInk, over: background, amount: 0.075), as: .raised)
        store(tint(controlInk, over: background, amount: base.increasedContrast ? 0.48 : 0.23), as: .border)
        store(tint(controlInk, over: background, amount: 0.08), as: .hoverFill)
        store(tint(base.nsColor(.accent), over: background, amount: 0.19), as: .selectionFill)
      }
      if let foreground { store(foreground, as: .textPrimary) }
      if foreground != nil || background != nil {
        store(
          FleckColorContrast.accessibleForeground(tint(bodyInk, over: canvas, amount: 0.80), against: canvas, minimumContrast: minimum),
          as: .textSecondary
        )
        store(
          FleckColorContrast.accessibleForeground(tint(bodyInk, over: canvas, amount: 0.65), against: canvas, minimumContrast: minimum),
          as: .caption
        )
      }
      if let hex = explicit[.accent], let accent = FleckColorHex.nsColor(from: hex) {
        colors[.accent] = hex
        colors[.link] = hex
        colors[.focusRing] = hex
        store(tint(accent, over: settings ? base.nsColor(.window) : canvas, amount: 0.19), as: .selectionFill)
        store(FleckColorContrast.accessibleForeground(base.nsColor(.accentText), against: accent, minimumContrast: minimum), as: .accentText)
      }
      for role in advanced where role != .selectionText && (!settings || settingsRoles.contains(role)) {
        guard let hex = explicit[role] else { continue }
        colors[role] = hex
      }
      if colors[.selectionFill] != nil {
        store(FleckColorContrast.accessibleForeground(bodyInk, against: resolved(.selectionFill), minimumContrast: minimum), as: .selectionText)
      }
      if let hex = explicit[.selectionText] { colors[.selectionText] = hex }
      if settings, colors[.selectionText] != nil {
        store(FleckColorContrast.accessibleForeground(resolved(.selectionText), against: resolved(.selectionFill), minimumContrast: minimum), as: .selectionText)
      }
      var theme = base
      theme.palette = base.palette.replacing(colors)
      theme.customColorRoles.formUnion(colors.keys)
      return theme
    }
  }
#endif
