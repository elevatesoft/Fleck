#if os(macOS)
  import AppKit
  import FleckCore
  import SwiftUI

  enum FleckTextColorKind: String {
    case text
    case highlight

    var title: String { self == .text ? "Text color" : "Highlight" }
    var resetTitle: String { self == .text ? "Automatic" : "No Color" }
    var fallbackHex: String { self == .text ? "#FF4245" : "#FFD600" }
  }

  enum FleckColorGrid {
    static let rowCount = 5
    static let baseRow = 2

    static let rows: [[String]] = {
      let bases = FleckPaletteOption.all.map(\.hex)
      return [
        bases.compactMap { mix($0, toward: 255, amount: 0.6) },
        bases.compactMap { mix($0, toward: 255, amount: 0.3) },
        bases,
        bases.compactMap { mix($0, toward: 0, amount: 0.3) },
        bases.compactMap { mix($0, toward: 0, amount: 0.55) },
      ]
    }()

    private static let names: [String: String] = {
      let palette = FleckPaletteOption.all
      var names: [String: String] = [:]
      for (rowIndex, row) in rows.enumerated() {
        for (column, hex) in row.enumerated() where column < palette.count && names[hex] == nil {
          let name = palette[column].name
          switch rowIndex {
          case 0: names[hex] = "Light \(name) 2"
          case 1: names[hex] = "Light \(name) 1"
          case 3: names[hex] = "Dark \(name) 1"
          case 4: names[hex] = "Dark \(name) 2"
          default: names[hex] = name
          }
        }
      }
      return names
    }()

    private static let colors: [String: Color] = Dictionary(
      rows.joined().map { hex in
        (hex, FleckColorHex.nsColor(from: hex).map { Color(nsColor: $0) } ?? .clear)
      },
      uniquingKeysWith: { first, _ in first }
    )

    static func mix(_ hex: String, toward target: Double, amount: Double) -> String? {
      guard let normalized = FleckColorHex.normalized(hex),
        let value = UInt32(normalized.dropFirst(), radix: 16)
      else { return nil }
      let channels = [(value >> 16) & 0xFF, (value >> 8) & 0xFF, value & 0xFF].map { channel in
        Int((Double(channel) + (target - Double(channel)) * amount).rounded())
      }
      return String(format: "#%02X%02X%02X", channels[0], channels[1], channels[2])
    }

    static func color(_ hex: String) -> Color {
      colors[hex] ?? FleckColorHex.nsColor(from: hex).map { Color(nsColor: $0) } ?? .clear
    }

    static func name(for hex: String) -> String {
      names[hex] ?? hex
    }
  }

  struct FleckSwatchLayout {
    static let side: CGFloat = 24
    static let gap: CGFloat = 6
    static let columns = 8
    let rowCount: Int
    let emphasizedRow: Int?

    var size: CGSize {
      let extra: CGFloat = emphasizedRow == nil ? 0 : 6
      return CGSize(
        width: CGFloat(Self.columns) * Self.side + CGFloat(Self.columns - 1) * Self.gap,
        height: CGFloat(rowCount) * Self.side + CGFloat(max(rowCount - 1, 0)) * Self.gap + extra)
    }

    func rect(row: Int, column: Int) -> CGRect {
      var y = CGFloat(row) * (Self.side + Self.gap)
      if let emphasizedRow {
        if row == emphasizedRow { y += 3 } else if row > emphasizedRow { y += 6 }
      }
      return CGRect(x: CGFloat(column) * (Self.side + Self.gap), y: y, width: Self.side, height: Self.side)
    }

    func cell(at point: CGPoint) -> (Int, Int)? {
      for row in 0..<rowCount {
        for column in 0..<Self.columns where rect(row: row, column: column).insetBy(dx: -3, dy: -3).contains(point) {
          return (row, column)
        }
      }
      return nil
    }
  }

  struct FleckRecentColors {
    static let limit = 8
    let kind: FleckTextColorKind
    var defaults: UserDefaults = .standard

    private var key: String { "FleckRecent\(kind == .text ? "Text" : "Highlight")Colors" }

    var colors: [String] {
      (defaults.stringArray(forKey: key) ?? []).compactMap(FleckColorHex.normalized)
    }

    var lastUsed: String? { colors.first }

    func record(_ hex: String) {
      guard let hex = FleckColorHex.normalized(hex) else { return }
      let next = [hex] + colors.filter { $0 != hex }
      defaults.set(Array(next.prefix(Self.limit)), forKey: key)
    }
  }

  struct FleckFontColorIcon: View {
    @Environment(\.fleckChromeAppearance) private var appearance
    @Environment(\.fleckThemeSnapshot) private var theme
    let barColor: Color?

    static let size: CGFloat = 17
    static let barRect = CGRect(x: 3.5, y: 19, width: 17, height: 3.5)

    static let glyph: Path = {
      var path = Path()
      path.move(to: CGPoint(x: 6.5, y: 16))
      path.addLine(to: CGPoint(x: 12, y: 3.5))
      path.addLine(to: CGPoint(x: 17.5, y: 16))
      path.move(to: CGPoint(x: 8.6, y: 11.2))
      path.addLine(to: CGPoint(x: 15.4, y: 11.2))
      return path
    }()

    var body: some View {
      let ink = self.ink(NotesSolidChrome(theme: theme, appearance: appearance))
      let secondary = theme.color(.textSecondary)
      Canvas { context, _ in
        context.scaleBy(x: Self.size / 24, y: Self.size / 24)
        context.stroke(Self.glyph, with: .color(ink), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        let bar = Path(roundedRect: Self.barRect, cornerRadius: 1.2)
        if let barColor {
          context.fill(bar, with: .color(barColor))
        } else {
          context.stroke(bar, with: .color(secondary), lineWidth: 1)
        }
      }
      .frame(width: Self.size, height: Self.size)
      .accessibilityHidden(true)
    }

    private func ink(_ chrome: NotesSolidChrome) -> Color {
      guard chrome.isActive else { return .primary }
      if chrome.paint != nil {
        return theme.color(theme.increasedContrast ? .textPrimary : .textSecondary)
      }
      return Color(nsColor: NSColor(hex: theme.increasedContrast ? "#F2F2F0" : "#C4C7CA")!)
    }
  }

  struct FleckColorSplitButton<Icon: View>: View {
    @Environment(\.fleckChromeAppearance) private var appearance
    @Environment(\.fleckThemeSnapshot) private var theme
    let kind: FleckTextColorKind
    let isMenuOpen: Bool
    var currentValue = ""
    let onApply: () -> Void
    let onOpenMenu: () -> Void
    @ViewBuilder let icon: () -> Icon
    @State private var hoveredHalf: Int?

    var body: some View {
      let chrome = NotesSolidChrome(theme: theme, appearance: appearance)
      let pressed = chrome.isActive ? chrome.toolbarField : theme.color(.selectionFill)
      HStack(spacing: 0) {
        Button(action: onApply) {
          icon()
            .frame(width: 28, height: chrome.isActive ? 28 : 26)
            .background(
              hoveredHalf == 0 ? pressed.opacity(0.7) : .clear,
              in: UnevenRoundedRectangle(topLeadingRadius: 5, bottomLeadingRadius: 5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hoveredHalf = $0 ? 0 : (hoveredHalf == 0 ? nil : hoveredHalf) }
        .help(kind == .text ? "Apply text color" : "Apply highlight")
        .accessibilityLabel(kind == .text ? "Font Color" : "Highlight")
        .accessibilityValue(currentValue)
        .accessibilityHint(kind == .text ? "Applies the last used text color" : "Applies the last used highlight")
        Button(action: onOpenMenu) {
          FleckSplitChevron.path
            .stroke(FleckSplitChevron.ink(chrome, theme: theme), style: StrokeStyle(lineWidth: 2.6 * 9 / 24, lineCap: .round, lineJoin: .round))
            .frame(width: 9, height: 9)
            .frame(width: 12, height: chrome.isActive ? 28 : 26)
            .background(
              isMenuOpen ? pressed : (hoveredHalf == 1 ? pressed.opacity(0.7) : .clear),
              in: UnevenRoundedRectangle(bottomTrailingRadius: 5, topTrailingRadius: 5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hoveredHalf = $0 ? 1 : (hoveredHalf == 1 ? nil : hoveredHalf) }
        .help(kind == .text ? "Text color options" : "Highlight options")
        .accessibilityLabel(kind == .text ? "Font Color options" : "Highlight options")
      }
    }
  }

  enum FleckSplitChevron {
    static let path: Path = {
      var path = Path()
      path.move(to: CGPoint(x: 6, y: 9))
      path.addLine(to: CGPoint(x: 12, y: 15))
      path.addLine(to: CGPoint(x: 18, y: 9))
      return path.applying(CGAffineTransform(scaleX: 9.0 / 24, y: 9.0 / 24))
    }()

    static func ink(_ chrome: NotesSolidChrome, theme: FleckThemeSnapshot) -> Color {
      guard chrome.isActive else { return .primary }
      if chrome.paint != nil {
        return theme.color(theme.increasedContrast ? .textPrimary : .textSecondary)
      }
      return Color(nsColor: NSColor(hex: theme.increasedContrast ? "#F2F2F0" : "#C4C7CA")!)
    }
  }

  /// The note, editor session and selection a screen sample was started for.
  /// The sampled colour applies only while all of them are still current.
  @MainActor
  struct EditorColorTarget {
    let noteID: UUID
    let revision: UInt64
    let generation: UInt64
    weak var editor: NSTextView?
    weak var storage: NSTextStorage?
    let selection: NSRange

    init?(note: Note?, commands: EditorCommands) {
      guard commands.canPerformBodyCommand, let note, let editor = commands.textView,
        let storage = editor.textStorage, !editor.hasMarkedText()
      else { return nil }
      noteID = note.id
      revision = note.revision
      generation = commands.editorSessionGeneration
      self.editor = editor
      self.storage = storage
      selection = editor.selectedRange()
    }

    func isCurrent(note: Note?, commands: EditorCommands) -> Bool {
      guard note?.id == noteID, note?.revision == revision,
        commands.canPerformBodyCommand, commands.editorSessionGeneration == generation,
        let editor, commands.textView === editor, let storage, editor.textStorage === storage,
        !editor.hasMarkedText(), editor.selectedRange() == selection
      else { return false }
      return true
    }
  }

  struct FleckSwatchCell: Hashable {
    let row: Int
    let column: Int
  }

  struct FleckSwatchGrid: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    let rows: [[String?]]
    let emphasizedRow: Int?
    let selectedHex: String?
    let onPick: (String) -> Void
    @State private var hovered: FleckSwatchCell?
    @GestureState private var dragCell: FleckSwatchCell?
    private let injectedPressed: FleckSwatchCell?

    private static let inset: CGFloat = 4

    init(
      rows: [[String?]], emphasizedRow: Int?, selectedHex: String?, onPick: @escaping (String) -> Void,
      hovered: FleckSwatchCell? = nil, pressed: FleckSwatchCell? = nil
    ) {
      self.rows = rows
      self.emphasizedRow = emphasizedRow
      self.selectedHex = selectedHex
      self.onPick = onPick
      _hovered = State(initialValue: hovered)
      injectedPressed = pressed
    }

    var body: some View {
      let layout = FleckSwatchLayout(rowCount: rows.count, emphasizedRow: emphasizedRow)
      let ink = theme.color(.textPrimary)
      let emptyStroke = theme.color(.textSecondary).opacity(0.25)
      let hoverRing = ink.opacity(theme.increasedContrast ? 0.6 : 0.5)
      let hovered = hovered
      let pressed = dragCell ?? injectedPressed
      return Canvas { context, _ in
        context.translateBy(x: Self.inset, y: Self.inset)
        for (rowIndex, row) in rows.enumerated() {
          for (column, hex) in row.enumerated() {
            let rect = layout.rect(row: rowIndex, column: column)
            guard let hex else {
              context.stroke(Path(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 5.5), with: .color(emptyStroke))
              continue
            }
            let cell = FleckSwatchCell(row: rowIndex, column: column)
            let shape = Path(roundedRect: rect, cornerRadius: 6)
            context.fill(shape, with: .color(FleckColorGrid.color(hex)))
            if cell == pressed {
              context.fill(shape, with: .color(Self.pressShade(for: hex)))
            }
            context.stroke(
              Path(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 5.5),
              with: .color(.white.opacity(0.08)))
            if hex == selectedHex {
              context.stroke(
                Path(roundedRect: rect.insetBy(dx: -3, dy: -3), cornerRadius: 9), with: .color(ink), lineWidth: 2)
            } else if cell == hovered || cell == pressed {
              context.stroke(
                Path(roundedRect: rect.insetBy(dx: -2.5, dy: -2.5), cornerRadius: 8.5), with: .color(hoverRing),
                lineWidth: 1.5)
            }
          }
        }
      }
      .frame(width: layout.size.width + Self.inset * 2, height: layout.size.height + Self.inset * 2)
      .padding(-Self.inset)
      .contentShape(Rectangle())
      .onContinuousHover { phase in
        switch phase {
        case .active(let location): setHovered(cell(at: location, in: layout))
        case .ended: setHovered(nil)
        }
      }
      .gesture(
        DragGesture(minimumDistance: 0)
          .updating($dragCell) { value, state, _ in
            let start = cell(at: value.startLocation, in: layout)
            state = start == cell(at: value.location, in: layout) ? start : nil
          }
          .onEnded { value in
            let start = cell(at: value.startLocation, in: layout)
            guard let start, start == cell(at: value.location, in: layout),
              let hex = rows[start.row][start.column]
            else { return }
            onPick(hex)
          }
      )
      .accessibilityElement(children: .contain)
      .accessibilityChildren {
        HStack {
          ForEach(Array(rows.joined().compactMap { $0 }.enumerated()), id: \.offset) { _, hex in
            Button(FleckColorGrid.name(for: hex)) { onPick(hex) }
              .accessibilityValue(hex == selectedHex ? "Selected" : "")
          }
        }
      }
    }

    private func setHovered(_ cell: FleckSwatchCell?) {
      if cell != hovered { hovered = cell }
    }

    private func cell(at location: CGPoint, in layout: FleckSwatchLayout) -> FleckSwatchCell? {
      Self.cell(at: location, in: layout, rows: rows)
    }

    static func cell(at location: CGPoint, in layout: FleckSwatchLayout, rows: [[String?]]) -> FleckSwatchCell? {
      guard let (row, column) = layout.cell(at: location), column < rows[row].count, rows[row][column] != nil
      else { return nil }
      return FleckSwatchCell(row: row, column: column)
    }

    static func pressShade(for hex: String) -> Color {
      let color = FleckColorHex.nsColor(from: hex)?.usingColorSpace(.sRGB)
      let luminance = color.map { 0.2126 * $0.redComponent + 0.7152 * $0.greenComponent + 0.0722 * $0.blueComponent } ?? 0.5
      return luminance > 0.5 ? .black.opacity(0.18) : .white.opacity(0.22)
    }
  }

  struct FleckTextColorMenu: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    let kind: FleckTextColorKind
    let currentHex: String?
    let onApply: (String?) -> Void
    let onClose: () -> Void
    let beginScreenSample: () -> (@MainActor @Sendable () -> Bool)?
    var recents: FleckRecentColors
    @State private var isCustomExpanded = false
    @State private var pendingCustomHex: String?
    @State private var draft: FleckColorDraft
    @State private var recentColors: [String]
    @FocusState private var isHexFocused: Bool

    init(
      kind: FleckTextColorKind, currentHex: String?, recents: FleckRecentColors? = nil,
      onApply: @escaping (String?) -> Void, onClose: @escaping () -> Void,
      beginScreenSample: @escaping () -> (@MainActor @Sendable () -> Bool)? = { { true } },
      showsCustomSection: Bool = false
    ) {
      _isCustomExpanded = State(initialValue: showsCustomSection)
      self.kind = kind
      self.currentHex = currentHex.flatMap(FleckColorHex.normalized)
      self.onApply = onApply
      self.onClose = onClose
      self.beginScreenSample = beginScreenSample
      let store = recents ?? FleckRecentColors(kind: kind)
      self.recents = store
      _draft = State(initialValue: FleckColorDraft(hex: currentHex, fallbackHex: kind.fallbackHex))
      _recentColors = State(initialValue: store.colors)
    }

    var body: some View {
      VStack(alignment: .leading, spacing: 12) {
        if isCustomExpanded { customSection } else { mainSection }
      }
      .padding(12)
      .frame(width: 264)
      .onDisappear(perform: recordPendingCustom)
    }

    private var mainSection: some View {
      VStack(alignment: .leading, spacing: 12) {
        HStack {
          Text(kind.title).font(.system(size: 13, weight: .semibold))
          Spacer()
        }
        .padding(.horizontal, 6)
        Button { pick(nil) } label: {
          HStack(spacing: 8) {
            resetSwatch
            Text(kind.resetTitle).font(.system(size: 13))
            Spacer()
            if kind == .text {
              Text("⌥⌘0").font(.system(size: 11)).foregroundStyle(theme.color(.textSecondary))
            }
          }
          .padding(.horizontal, 6)
          .frame(height: 28)
          .contentShape(Rectangle())
        }
        .buttonStyle(FleckQuietButtonStyle(cornerRadius: 6))
        .keyboardShortcut("0", modifiers: [.option, .command])
        .accessibilityLabel(kind.resetTitle)
        VStack(alignment: .leading, spacing: 6) {
          sectionLabel("FLECK PALETTE", trailing: currentHex.map(FleckColorGrid.name(for:)))
          FleckSwatchGrid(
            rows: FleckColorGrid.rows, emphasizedRow: FleckColorGrid.baseRow, selectedHex: currentHex, onPick: pick)
        }
        VStack(alignment: .leading, spacing: 6) {
          sectionLabel("RECENT", trailing: nil)
          FleckSwatchGrid(
            rows: [(0..<FleckRecentColors.limit).map { $0 < recentColors.count ? recentColors[$0] : nil }],
            emphasizedRow: nil, selectedHex: currentHex, onPick: pick
          )
        }
        VStack(spacing: 4) {
          menuRow(title: "Custom color…", trailing: draft.hexText) {
            Circle()
              .fill(AngularGradient(
                colors: ["#FF4245", "#FFD600", "#30D158", "#0091FF", "#DB34F2", "#FF4245"].map(FleckColorGrid.color),
                center: .center, angle: .degrees(-90)
              ))
              .frame(width: 16, height: 16)
          } action: { isCustomExpanded = true }
          menuRow(title: "Pick from screen", trailing: nil) {
            Self.eyedropper.stroke(theme.color(.textSecondary), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
              .frame(width: 16, height: 16)
          } action: { pickFromScreen() }
        }
        .padding(.top, 8)
        .overlay(alignment: .top) { Divider() }
      }
    }

    private var customSection: some View {
      VStack(alignment: .leading, spacing: 12) {
        Button {
          recordPendingCustom()
          isCustomExpanded = false
        } label: {
          HStack(spacing: 6) {
            Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
            Text("Custom color").font(.system(size: 13, weight: .semibold))
          }
          .padding(.horizontal, 6)
          .frame(height: 24)
          .contentShape(Rectangle())
        }
        .buttonStyle(FleckQuietButtonStyle(cornerRadius: 6))
        .padding(.leading, -6)
        HStack(spacing: 10) {
          RoundedRectangle(cornerRadius: 8).fill(draft.color).frame(width: 40, height: 40)
          VStack(alignment: .leading, spacing: 2) {
            Text("Was \(currentHex.map(FleckColorGrid.name(for:)) ?? kind.resetTitle)")
              .font(.system(size: 12)).foregroundStyle(theme.color(.textSecondary))
            Text(draft.hexText).font(.system(size: 13, weight: .semibold))
          }
        }
        slider("Hue", \.hue)
        slider("Saturation", \.saturation)
        slider("Brightness", \.brightness)
        TextField("#RRGGBB", text: Binding(get: { draft.hexText }, set: { value in
          draft.setHex(value)
          if let hex = draft.committedHex { apply(hex, closing: false) }
        }))
        .textFieldStyle(.plain)
        .fleckEditableTextPointer()
        .focusEffectDisabled()
        .focused($isHexFocused)
        .padding(.horizontal, 8)
        .frame(height: 26)
        .background(hexFieldShape.fill(Color.primary.opacity(theme.increasedContrast ? 0.12 : 0.06)))
        .overlay {
          if isHexFocused || theme.increasedContrast {
            hexFieldShape
              .strokeBorder(Color.primary.opacity(theme.increasedContrast ? (isHexFocused ? 0.9 : 0.4) : 0.45), lineWidth: 1)
              .allowsHitTesting(false)
              .accessibilityHidden(true)
          }
        }
        .accessibilityLabel("Hex color")
        .accessibilityValue(draft.isHexInvalid ? "Invalid" : draft.hexText)
        if draft.isHexInvalid {
          Text("Enter a six-digit #RRGGBB value.").font(.caption).foregroundStyle(theme.color(.error))
        }
      }
      .onExitCommand(perform: onClose)
    }

    private var hexFieldShape: RoundedRectangle { RoundedRectangle(cornerRadius: 6, style: .continuous) }

    static var eyedropper: Path {
      var path = Path()
      path.move(to: CGPoint(x: 10.5, y: 2.5))
      path.addLine(to: CGPoint(x: 13.5, y: 5.5))
      path.addLine(to: CGPoint(x: 12, y: 7))
      path.addLine(to: CGPoint(x: 9, y: 4))
      path.closeSubpath()
      path.move(to: CGPoint(x: 9, y: 4))
      path.addLine(to: CGPoint(x: 12, y: 7))
      path.addLine(to: CGPoint(x: 6, y: 13))
      path.addLine(to: CGPoint(x: 3, y: 13))
      path.addLine(to: CGPoint(x: 3, y: 10))
      path.closeSubpath()
      return path
    }

    private var resetSwatch: some View {
      Group {
        if kind == .text {
          RoundedRectangle(cornerRadius: 4).fill(theme.color(.textPrimary))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(theme.color(.textSecondary).opacity(0.4)))
        } else {
          RoundedRectangle(cornerRadius: 4).strokeBorder(theme.color(.textSecondary).opacity(0.6))
            .overlay(Rectangle().fill(FleckColorGrid.color("#FF6B6E")).frame(width: 22, height: 1.5).rotationEffect(.degrees(-45)))
            .clipShape(RoundedRectangle(cornerRadius: 4))
        }
      }
      .frame(width: 16, height: 16)
    }

    private func sectionLabel(_ title: String, trailing: String?) -> some View {
      HStack {
        Text(title).font(.system(size: 11, weight: .semibold)).tracking(0.4)
        Spacer()
        if let trailing { Text(trailing).font(.system(size: 11)) }
      }
      .foregroundStyle(theme.color(.textSecondary))
    }

    private func menuRow<Icon: View>(
      title: String, trailing: String?, @ViewBuilder icon: () -> Icon, action: @escaping () -> Void
    ) -> some View {
      Button(action: action) {
        HStack(spacing: 8) {
          icon().frame(width: 16)
          Text(title).font(.system(size: 13))
          Spacer()
          if let trailing {
            Text(trailing).font(.system(size: 12)).foregroundStyle(theme.color(.textSecondary))
          }
        }
        .padding(.horizontal, 6)
        .frame(height: 28)
        .contentShape(Rectangle())
      }
      .buttonStyle(FleckQuietButtonStyle(cornerRadius: 6))
      .accessibilityLabel(title)
      .accessibilityValue(trailing ?? "")
    }

    private func slider(_ title: String, _ keyPath: WritableKeyPath<FleckColorHSB, Double>) -> some View {
      VStack(alignment: .leading, spacing: 4) {
        HStack {
          Text(title)
          Spacer()
          Text(String(format: "%.2f", draft.hsb[keyPath: keyPath])).foregroundStyle(theme.color(.textSecondary))
        }
        .font(.system(size: 12))
        Slider(
          value: Binding(get: { draft.hsb[keyPath: keyPath] }, set: { value in
            var next = draft.hsb
            next[keyPath: keyPath] = value
            draft.setHSB(next)
          }),
          in: 0...1
        ) { editing in
          if !editing, let hex = draft.committedHex { apply(hex, closing: false) }
        }
        .labelsHidden()
        .accessibilityLabel(title)
      }
    }

    private func pick(_ hex: String?) {
      pendingCustomHex = nil
      if let hex { record(hex) }
      onApply(hex)
      onClose()
    }

    private func apply(_ hex: String?, closing: Bool) {
      if closing {
        pick(hex)
      } else {
        pendingCustomHex = hex
        onApply(hex)
      }
    }

    private func record(_ hex: String) {
      recents.record(hex)
      recentColors = recents.colors
    }

    private func recordPendingCustom() {
      guard let hex = pendingCustomHex else { return }
      pendingCustomHex = nil
      record(hex)
    }

    @MainActor static var screenSamplerOverride: ((@escaping (NSColor?) -> Void) -> Void)?

    private func pickFromScreen() {
      guard let isTargetCurrent = beginScreenSample() else { return }
      if let override = Self.screenSamplerOverride {
        override { color in finishScreenSample(color, isTargetCurrent: isTargetCurrent) }
        return
      }
      NSColorSampler().show { color in
        MainActor.assumeIsolated { finishScreenSample(color, isTargetCurrent: isTargetCurrent) }
      }
    }

    private func finishScreenSample(_ color: NSColor?, isTargetCurrent: @MainActor @Sendable () -> Bool) {
      guard isTargetCurrent(), let hex = FleckColorHex.hex(from: color?.withAlphaComponent(1)) else { return }
      pick(hex)
    }
  }
#endif
