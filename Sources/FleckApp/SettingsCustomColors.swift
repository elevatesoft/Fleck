#if os(macOS)
  import AppKit
  import FleckCore
  import SwiftUI

  struct SettingsCustomColors: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.layoutDirection) private var layoutDirection
    @FleckReduceMotion private var reduceMotion
    @State private var appearanceChoice: FleckThemeAppearance?
    @State private var expanded = false
    @State private var editing: FleckThemeColor?

    let preferences: AppPreferences
    let update: (FleckThemeColor, FleckThemeAppearance, String?) -> Void

    private var appearance: FleckThemeAppearance { appearanceChoice ?? theme.appearance }

    var body: some View {
      let inherited = inheritedTheme
      let resolved = FleckCustomPalette.applying(preferences.customColors, to: inherited)
      let explicit = FleckCustomPalette.explicit(preferences.customColors, appearance: appearance)
      let contrast = FleckColorContrast.contrastRatio(resolved.nsColor(.textPrimary), against: resolved.nsColor(.editorOpaque))
      let controlLayout = typeSize.isAccessibilitySize
        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
        : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
      VStack(alignment: .leading, spacing: 10) {
        controlLayout {
          VStack(alignment: .leading, spacing: 3) {
            Text("Colors")
              .font(uiFont.font(.callout, weight: .semibold))
              .accessibilityAddTraits(.isHeader)
            Text("Your colors apply on top of \(themeName).")
              .font(uiFont.font(.caption))
              .foregroundStyle(SettingsPaperStyle.secondary(theme))
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          SettingsPaperSegmentPicker(
            title: "Color appearance",
            selection: Binding(get: { appearance }, set: { appearanceChoice = $0 }),
            options: [(.light, "Light", 58), (.dark, "Dark", 58)]
          )
        }
        rows(FleckCustomPalette.primary, resolved: resolved, explicit: explicit, contrast: contrast)
        let expansion: Animation = .easeInOut(duration: AppMotion.revealDuration)
        VStack(alignment: .leading, spacing: 0) {
          Button {
            if expanded, let editing, FleckCustomPalette.advanced.contains(editing) { self.editing = nil }
            expanded.toggle()
          } label: {
            HStack(spacing: 6) {
              Text("Advanced colors")
              Image(systemName: "chevron.forward")
                .font(.system(size: 8, weight: .semibold))
                .frame(width: 10, height: 10)
                .rotationEffect(.degrees(expanded ? (layoutDirection == .leftToRight ? 90 : -90) : 0))
                .animation(reduceMotion ? nil : expansion, value: expanded)
                .accessibilityHidden(true)
            }
            .font(uiFont.font(.caption))
            .foregroundStyle(SettingsPaperStyle.secondary(theme))
          }
          .buttonStyle(.plain)
          .accessibilityValue(expanded ? "Expanded" : "Collapsed")
          SettingsAdvancedColorsReveal(progress: expanded ? 1 : 0, expanded: expanded, reduceMotion: reduceMotion) {
            rows(FleckCustomPalette.advanced, resolved: resolved, explicit: explicit, contrast: contrast)
              .padding(.top, 10)
          }
          .animation(reduceMotion ? .easeOut(duration: AppMotion.stateDuration) : expansion, value: expanded)
        }
      }
      .foregroundStyle(SettingsPaperStyle.title(theme))
      .onChange(of: appearance) { _, _ in editing = nil }
    }

    private var themeName: String {
      preferences.notesSolidTheme?.title ?? (preferences.colorTheme == .monochrome
        ? "Fleck Monochrome" : preferences.colorTheme.title)
    }

    private var inheritedTheme: FleckThemeSnapshot {
      var inherited = FleckThemeSnapshot.resolve(
        colorTheme: preferences.colorTheme, mode: appearance == .dark ? .dark : .light,
        systemAppearance: appearance, reduceTransparency: theme.reduceTransparency,
        increasedContrast: theme.increasedContrast
      )
      inherited.notesSolidTheme = preferences.notesSolidTheme
      if let paint = NotesSolidPaint.resolve(
        family: inherited.notesSolidTheme?.rawValue ?? inherited.colorTheme.rawValue, appearance: appearance
      ) {
        inherited = paint.apply(to: inherited)
      }
      let material: FleckChromeMaterialPolicy = theme.reduceTransparency || theme.increasedContrast ? .opaque : .legacyMaterial
      return FleckGlassSurface.resolve(theme: inherited, appearance: preferences.chromeAppearance, material: material)?
        .notesTheme(inherited, style: preferences.monochromeGlassStyle) ?? inherited
    }

    private func rows(
      _ roles: [FleckThemeColor], resolved: FleckThemeSnapshot, explicit: [FleckThemeColor: String], contrast: Double
    ) -> some View {
      let shape = RoundedRectangle(cornerRadius: 9)
      return VStack(alignment: .leading, spacing: 0) {
        ForEach(roles.indices, id: \.self) { index in
          let role = roles[index]
          if index > 0 { SettingsPaperRowSeparator(preservesLayout: true) }
          row(role, hex: resolved.palette[role], isCustom: explicit[role] != nil,
            contrast: role == .textPrimary && contrast < 4.5
              && (explicit[.textPrimary] != nil || explicit[.editorOpaque] != nil) ? contrast : nil,
            suggestions: [.editorOpaque, .textPrimary, .accent, .focusRing, .selectionFill].map { resolved.palette[$0] }
          )
        }
      }
      .background(SettingsPaperStyle.group(theme), in: shape)
      .overlay { shape.strokeBorder(SettingsPaperStyle.groupEdge(theme)).allowsHitTesting(false) }
    }

    private func row(
      _ role: FleckThemeColor, hex: String, isCustom: Bool, contrast: Double?, suggestions: [String]
    ) -> some View {
      let label = Self.title(role)
      let layout = typeSize.isAccessibilitySize
        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
        : AnyLayout(HStackLayout(alignment: .center, spacing: 8))
      let targetAppearance = appearance
      let updateColor: (String?) -> Void = { update(role, targetAppearance, $0) }
      let isEditing = Binding(get: { editing == role }, set: { opened in
        if opened { editing = role }
        else if editing == role { editing = nil }
      })
      let anchorChrome = NotesSolidChrome(theme: theme, appearance: .solid)
      return layout {
        VStack(alignment: .leading, spacing: 3) {
          Text(label).font(uiFont.font(.body))
          if let contrast {
            Text("Hard to read on this background (\(contrast.formatted(.number.precision(.fractionLength(1)))) : 1)")
              .font(uiFont.font(.caption))
              .foregroundStyle(SettingsPaperStyle.secondary(theme))
          } else if !isCustom, FleckCustomPalette.advanced.contains(role) {
            Text("Automatic")
              .font(uiFont.font(.caption))
              .foregroundStyle(SettingsPaperStyle.secondary(theme))
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        HStack(spacing: 9) {
          if isCustom {
            Button {
              updateColor(nil)
            } label: {
              Image(systemName: "arrow.uturn.backward").font(.system(size: 11))
                .frame(width: 25, height: 27)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Reset \(label) to Automatic")
            .help("Reset to Automatic")
          }
          Button {
            isEditing.wrappedValue.toggle()
          } label: {
            SettingsColorSwatch(hex: hex, size: 18)
              .frame(width: 28, height: 28)
              .background(isEditing.wrappedValue ? SettingsPaperStyle.selected(theme) : .clear, in: RoundedRectangle(cornerRadius: 6))
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Choose \(label) color")
          .accessibilityValue(hex)
          .notesAnchoredPanel(isPresented: isEditing, chrome: anchorChrome, theme: theme, followsThemeAppearance: true) {
            SettingsCustomColorPicker(label: label, hex: hex, recents: recentColors(suggestions), commit: { updateColor($0) })
          }
          SettingsColorHexField(label: label, hex: hex, commit: { updateColor($0) })
            .frame(width: typeSize.isAccessibilitySize ? 132 : 110)
        }
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 9)
      .frame(minHeight: 48)
      .id(targetAppearance.rawValue + role.rawValue)
    }

    private func recentColors(_ suggestions: [String]) -> [String] {
      var seen = Set<String>()
      return Array(((preferences.customColors?.recents ?? []) + suggestions)
        .compactMap(FleckColorHex.normalizedUserInput)
        .filter { seen.insert($0).inserted }.prefix(5))
    }

    private static func title(_ role: FleckThemeColor) -> String {
      switch role {
      case .accent: "Accent"
      case .editorOpaque: "Background"
      case .textPrimary: "Foreground"
      case .textSecondary: "Secondary text"
      case .caption: "Caption text"
      case .accentText: "Text on accent"
      case .sidebar: "Sidebar"
      case .card: "Card"
      case .raised: "Menus and popovers"
      case .border: "Border"
      case .selectionFill: "Selection"
      case .selectionText: "Selected text"
      case .hoverFill: "Hover"
      case .focusRing: "Focus ring"
      case .link: "Link"
      default: role.rawValue
      }
    }
  }

  struct SettingsAdvancedColorsReveal<Content: View>: View, Animatable {
    var progress: CGFloat
    let expanded: Bool
    let reduceMotion: Bool
    @ViewBuilder let content: Content

    nonisolated var animatableData: CGFloat {
      get { progress }
      set { progress = newValue }
    }

    var body: some View {
      let fraction = min(max(progress, 0), 1)
      let interactive = expanded && fraction == 1
      SettingsAdvancedColorsRevealLayout(fraction: reduceMotion ? 1 : fraction) {
        if fraction > 0 {
          content
            .opacity(reduceMotion ? Double(fraction) : 1)
            .allowsHitTesting(interactive)
            .accessibilityHidden(!interactive)
            .transition(.identity)
        }
      }
      .clipped()
      .transaction { $0.animation = nil }
    }
  }

  private struct SettingsAdvancedColorsRevealLayout: Layout {
    let fraction: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
      guard let content = subviews.first else { return .zero }
      let full = content.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
      return CGSize(width: full.width, height: full.height * fraction)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
      subviews.first?.place(
        at: CGPoint(x: bounds.midX, y: bounds.minY), anchor: .top,
        proposal: ProposedViewSize(width: bounds.width, height: nil)
      )
    }
  }

  private struct SettingsColorSwatch: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    let hex: String
    let size: CGFloat

    var body: some View {
      let shape = RoundedRectangle(cornerRadius: 4)
      shape.fill(Color(hex: hex) ?? theme.color(.accent))
        .overlay { shape.strokeBorder(SettingsPaperStyle.groupEdge(theme)) }
        .frame(width: size, height: size)
    }
  }

  private struct SettingsColorHexField: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    @State private var text = ""
    @State private var invalid = false
    @FocusState private var focused: Bool
    let label: String
    let hex: String
    let commit: (String) -> Void

    var body: some View {
      TextField("#RRGGBB", text: $text)
        .font(.system(.callout, design: .monospaced))
        .textFieldStyle(.plain)
        .fleckEditableTextPointer()
        .focused($focused)
        .padding(.horizontal, 8)
        .frame(minHeight: 27)
        .background(SettingsPaperStyle.group(theme), in: RoundedRectangle(cornerRadius: 5))
        .overlay {
          RoundedRectangle(cornerRadius: 5).strokeBorder(
            invalid ? theme.color(.error) : focused ? SettingsPaperStyle.focus(theme) : SettingsPaperStyle.groupEdge(theme)
          )
          .allowsHitTesting(false)
        }
        .accessibilityLabel("\(label) hex color")
        .accessibilityHint(invalid ? "Enter a six-digit color beginning with #." : "Six-digit hexadecimal color")
        .onAppear { text = hex }
        .onChange(of: text) { _, value in
          if invalid, FleckColorHex.normalizedUserInput(value) != nil { invalid = false }
        }
        .onChange(of: hex) { _, value in text = value; invalid = false }
        .onSubmit { submit() }
        .onChange(of: focused) { _, isFocused in
          if !isFocused, text != hex, !submit() {
            text = hex
            invalid = false
          }
        }
    }

    @discardableResult
    private func submit() -> Bool {
      guard let value = FleckColorHex.normalizedUserInput(text) else {
        invalid = true
        return false
      }
      text = value
      invalid = false
      if value != hex { commit(value) }
      return true
    }
  }

  private struct SettingsCustomColorPicker: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckUIFont) private var uiFont
    @State private var draft = FleckColorDraft(hex: nil)
    let label: String
    let hex: String
    let recents: [String]
    let commit: (String) -> Void

    var body: some View {
      VStack(alignment: .leading, spacing: 0) {
        Text(label)
          .font(uiFont.font(.callout))
          .padding(.horizontal, 14)
          .padding(.vertical, 11)
        Divider()
        VStack(spacing: 10) {
          colorSquare
          hueTrack
          HStack(spacing: 9) {
            Text("Hex").font(uiFont.font(.caption))
            SettingsColorHexField(label: label, hex: draft.committedHex ?? hex) { value in
              draft.setHex(value)
              commit(value)
            }
          }
        }
        .padding(14)
        Divider()
        HStack(spacing: 10) {
          ForEach(recents, id: \.self) { value in
            Button {
              draft.setHex(value)
              commit(value)
            } label: {
              SettingsColorSwatch(hex: value, size: 19)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Recent or theme color \(value)")
            .help(value)
          }
        }
        .padding(14)
      }
      .frame(width: 300)
      .onAppear { draft = FleckColorDraft(hex: hex) }
      .onChange(of: hex) { _, value in
        if draft.committedHex != value { draft = FleckColorDraft(hex: value) }
      }
    }

    private var colorSquare: some View {
      GeometryReader { geometry in
        let size = geometry.size
        ZStack {
          Color(hue: draft.hsb.hue, saturation: 1, brightness: 1)
          LinearGradient(colors: [.white, .white.opacity(0)], startPoint: .leading, endPoint: .trailing)
          LinearGradient(colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .bottom)
          indicator.position(x: size.width * draft.hsb.saturation, y: size.height * (1 - draft.hsb.brightness))
        }
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
          .onChanged { sample($0.location, size: size, hueOnly: false) }
          .onEnded { sample($0.location, size: size, hueOnly: false); submit() })
      }
      .frame(height: 164)
      .environment(\.layoutDirection, .leftToRight)
      .accessibilityRepresentation {
        VStack {
          Slider(value: axis(\.saturation), in: 0...1) { Text("Saturation") }
          Slider(value: axis(\.brightness), in: 0...1) { Text("Brightness") }
        }
      }
    }

    private var hueTrack: some View {
      GeometryReader { geometry in
        let size = geometry.size
        LinearGradient(
          colors: (0...6).map { Color(hue: Double($0) / 6, saturation: 1, brightness: 1) },
          startPoint: .leading, endPoint: .trailing
        )
        .clipShape(Capsule())
        .overlay { indicator.position(x: 8 + (size.width - 16) * draft.hsb.hue, y: size.height / 2) }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
          .onChanged { sample($0.location, size: size, hueOnly: true) }
          .onEnded { sample($0.location, size: size, hueOnly: true); submit() })
      }
      .frame(height: 16)
      .environment(\.layoutDirection, .leftToRight)
      .accessibilityRepresentation { Slider(value: axis(\.hue), in: 0...1) { Text("Hue") } }
    }

    private var indicator: some View {
      Circle().strokeBorder(.white, lineWidth: 1.5)
        .frame(width: 15, height: 15)
        .shadow(color: .black.opacity(0.6), radius: 1, y: 0.5)
        .allowsHitTesting(false)
    }

    private func sample(_ point: CGPoint, size: CGSize, hueOnly: Bool) {
      var hsb = draft.hsb
      if hueOnly {
        hsb.hue = (point.x - 8) / max(1, size.width - 16)
      } else {
        hsb.saturation = point.x / max(1, size.width)
        hsb.brightness = 1 - point.y / max(1, size.height)
      }
      draft.setHSB(hsb)
    }

    private func axis(_ keyPath: WritableKeyPath<FleckColorHSB, Double>) -> Binding<Double> {
      Binding(get: { draft.hsb[keyPath: keyPath] }, set: { value in
        var hsb = draft.hsb
        hsb[keyPath: keyPath] = value
        draft.setHSB(hsb)
        submit()
      })
    }

    private func submit() {
      if let value = draft.committedHex { commit(value) }
    }
  }
#endif
