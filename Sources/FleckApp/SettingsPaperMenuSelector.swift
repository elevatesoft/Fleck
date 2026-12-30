#if os(macOS)
  import AppKit
  import FleckCore
  import SwiftUI

  struct SettingsDropdownItem {
    let title: String
    var isSelected = false
    var isEnabled = true
    var help: String? = nil
    let action: () -> Void
  }

  enum SettingsDropdownEdge {
    case leading, trailing
  }

  enum SettingsDropdownMetrics {
    static let rowSpacing: CGFloat = 2
    static let contentPadding: CGFloat = 5

    static func rowMinimumHeight(_ typeSize: DynamicTypeSize) -> CGFloat {
      SettingsPaperStyle.scaled(30, for: typeSize)
    }

    static func stackMinimumHeight(count: Int, typeSize: DynamicTypeSize) -> CGFloat {
      guard count > 0 else { return 0 }
      return CGFloat(count) * rowMinimumHeight(typeSize)
        + CGFloat(count - 1) * rowSpacing + 2 * contentPadding
    }
  }

  @MainActor
  final class SettingsDropdownAnchor {
    fileprivate weak var view: NSView?
    fileprivate var theme = EnvironmentValues().fleckThemeSnapshot
    fileprivate var uiFont = FleckUIFont.system
    fileprivate var typeSize = DynamicTypeSize.large
    private var panel: SettingsDropdownPanel?
    private weak var previousResponder: NSResponder?
    private var previousFieldSelection: NSRange?
    private weak var pressedField: NSTextField?
    private var pressedSelection: NSRange?
    private var eventMonitor: Any?
    private var observations: [NSObjectProtocol] = []
    var onDismiss: (() -> Void)?

    var isPresented: Bool { panel != nil }

    func rememberFieldForPress(_ field: NSTextField?, selection: NSRange? = nil) {
      pressedField = field
      pressedSelection = selection
    }

    func present(
      _ items: [SettingsDropdownItem], edge: SettingsDropdownEdge, matchesAnchorWidth: Bool = false
    ) {
      dismiss()
      let pressedField = self.pressedField
      let pressedSelection = self.pressedSelection
      rememberFieldForPress(nil)
      guard let view, let owner = view.window, let screen = owner.screen, !items.isEmpty else { return }
      let anchorRect = owner.convertToScreen(view.convert(view.bounds, to: nil))
      let gap: CGFloat = 4
      let screenMargin: CGFloat = 8
      let visible = screen.visibleFrame
      let roomBelow = anchorRect.minY - gap - screenMargin - visible.minY
      let roomAbove = visible.maxY - screenMargin - gap - anchorRect.maxY
      let largestRoom = max(roomBelow, roomAbove)
      guard largestRoom > 0 else {
        if owner.isKeyWindow, let pressedField {
          restoreFocus(to: pressedField, selection: pressedSelection, in: owner)
        }
        return
      }
      let selectedIndex = items.firstIndex { $0.isSelected }
      let reveal = SettingsDropdownReveal()
      func makeHost(maxHeight: CGFloat?, exactWidth: CGFloat?) -> NSHostingController<AnyView> {
        let list = SettingsDropdownList(
          items: items, minWidth: anchorRect.width,
          exactWidth: exactWidth ?? (matchesAnchorWidth ? anchorRect.width : nil),
          maxHeight: maxHeight, selectedIndex: selectedIndex, reveal: reveal
        ) { [weak self] item in
          self?.dismiss(restoringFocus: true)
          item.action()
        }
        .environment(\.fleckThemeSnapshot, theme)
        .environment(\.fleckUIFont, uiFont)
        .environment(\.dynamicTypeSize, typeSize)
        .environment(\.colorScheme, theme.colorScheme)
        return NSHostingController(rootView: AnyView(list))
      }
      let pinnedWidth = matchesAnchorWidth && anchorRect.width > 0 ? anchorRect.width : nil
      var host: NSHostingController<AnyView>
      var size: NSSize
      var isCapped = false
      let opensAbove: Bool
      if let pinnedWidth,
        SettingsDropdownMetrics.stackMinimumHeight(count: items.count, typeSize: typeSize)
          > largestRoom
      {
        opensAbove = roomAbove > roomBelow
        host = makeHost(maxHeight: largestRoom, exactWidth: pinnedWidth)
        size = NSSize(width: pinnedWidth, height: largestRoom)
        isCapped = true
      } else {
        host = makeHost(maxHeight: nil, exactWidth: nil)
        size = host.view.fittingSize
        guard size.width > 0, size.height > 0 else { return }
        opensAbove = size.height > roomBelow && roomAbove > roomBelow
        if size.height > largestRoom {
          host = makeHost(maxHeight: largestRoom, exactWidth: size.width)
          size.height = largestRoom
          isCapped = true
        }
      }
      let panel = SettingsDropdownPanel(
        contentRect: NSRect(origin: .zero, size: size),
        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
      )
      panel.isReleasedWhenClosed = false
      panel.isOpaque = false
      panel.backgroundColor = .clear
      panel.hasShadow = true
      panel.animationBehavior = .none
      panel.isExcludedFromWindowsMenu = true
      panel.level = NSWindow.Level(rawValue: owner.level.rawValue + 1)
      panel.appearance = NSAppearance(named: theme.appearance == .light ? .aqua : .darkAqua)
      panel.contentViewController = host
      panel.onCancel = { [weak self] in self?.dismiss(restoringFocus: true) }

      var x = edge == .trailing ? anchorRect.maxX - size.width : anchorRect.minX
      x = min(max(x, visible.minX), visible.maxX - size.width)
      let y = opensAbove ? anchorRect.maxY + gap : anchorRect.minY - gap - size.height
      panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
      if let field = pressedField, field.window === owner, !field.isHiddenOrHasHiddenAncestor {
        previousResponder = field
        previousFieldSelection = pressedSelection
      } else if let editor = owner.firstResponder as? NSTextView, editor.isFieldEditor,
        let field = editor.delegate as? NSTextField
      {
        previousResponder = field
        previousFieldSelection = editor.selectedRange()
      } else {
        previousResponder = owner.firstResponder
      }
      owner.addChildWindow(panel, ordered: .above)
      panel.makeKeyAndOrderFront(nil)
      self.panel = panel
      if isCapped, selectedIndex != nil {
        panel.contentView?.layoutSubtreeIfNeeded()
        reveal.reveal()
      }
      track(owner, anchor: view)
    }

    func dismiss(restoringFocus: Bool = false) {
      guard let panel else { return }
      self.panel = nil
      if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
      eventMonitor = nil
      for observation in observations { NotificationCenter.default.removeObserver(observation) }
      observations.removeAll()
      let owner = panel.parent
      let wasKey = panel.isKeyWindow
      let responder = previousResponder
      let fieldSelection = previousFieldSelection
      previousResponder = nil
      previousFieldSelection = nil
      owner?.removeChildWindow(panel)
      panel.orderOut(nil)
      panel.contentViewController = nil
      panel.close()
      if wasKey, let owner, owner.isVisible {
        owner.makeKey()
        if restoringFocus {
          restoreFocus(to: responder, selection: fieldSelection, in: owner)
        }
      }
      onDismiss?()
    }

    private func restoreFocus(
      to responder: NSResponder?, selection: NSRange?, in owner: NSWindow
    ) {
      guard let view = responder as? NSView, view.window === owner,
        !view.isHiddenOrHasHiddenAncestor, owner.makeFirstResponder(view)
      else { return }
      if let selection, let field = view as? NSTextField,
        let editor = field.currentEditor() as? NSTextView,
        NSMaxRange(selection) <= editor.string.utf16.count
      {
        editor.setSelectedRange(selection)
      }
    }

    private func track(_ owner: NSWindow, anchor: NSView) {
      let center = NotificationCenter.default
      for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification, NSWindow.willCloseNotification] {
        observations.append(center.addObserver(forName: name, object: owner, queue: .main) { [weak self] _ in
          MainActor.assumeIsolated { self?.dismiss() }
        })
      }
      observations.append(center.addObserver(
        forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
      ) { [weak self] _ in
        MainActor.assumeIsolated { self?.dismiss() }
      })
      var scrollView = anchor.enclosingScrollView
      while let enclosing = scrollView {
        let clip = enclosing.contentView
        clip.postsBoundsChangedNotifications = true
        observations.append(center.addObserver(
          forName: NSView.boundsDidChangeNotification, object: clip, queue: .main
        ) { [weak self] _ in
          MainActor.assumeIsolated { self?.dismiss() }
        })
        scrollView = enclosing.enclosingScrollView
      }
      eventMonitor = NSEvent.addLocalMonitorForEvents(
        matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
      ) { [weak self] event in
        guard let self, let panel, event.window !== panel else { return event }
        if event.type == .scrollWheel {
          dismiss()
          return event
        }
        let hitAnchor = view.map { anchor in
          event.window === anchor.window && anchor.bounds.contains(anchor.convert(event.locationInWindow, from: nil))
        } ?? false
        dismiss()
        return hitAnchor ? nil : event
      }
    }
  }

  private final class SettingsDropdownPanel: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
  }

  struct SettingsDropdownAnchorView: NSViewRepresentable {
    let anchor: SettingsDropdownAnchor

    func makeNSView(context: Context) -> NSView {
      let view = NSView()
      update(view, context: context)
      return view
    }

    func updateNSView(_ view: NSView, context: Context) {
      update(view, context: context)
    }

    private func update(_ view: NSView, context: Context) {
      anchor.view = view
      anchor.theme = context.environment.fleckThemeSnapshot
      anchor.uiFont = context.environment.fleckUIFont
      anchor.typeSize = context.environment.dynamicTypeSize
    }

    static func dismantleNSView(_ view: NSView, coordinator: ()) {}
  }

  @MainActor
  private final class SettingsDropdownReveal {
    private weak var selectedRow: NSView?

    func register(_ row: NSView) {
      selectedRow = row
    }

    func reveal() {
      guard let row = selectedRow, let scroll = row.enclosingScrollView,
        let document = scroll.documentView
      else { return }
      let clip = scroll.contentView
      guard row.bounds.height > 0, clip.bounds.height > 0,
        document.bounds.height > clip.bounds.height
      else { return }
      let rowMidY = clip.convert(CGPoint(x: 0, y: row.bounds.midY), from: row).y
      let proposed = NSRect(
        origin: CGPoint(
          x: clip.bounds.origin.x,
          y: clip.bounds.origin.y + rowMidY - clip.bounds.midY
        ),
        size: clip.bounds.size
      )
      clip.scroll(to: clip.constrainBoundsRect(proposed).origin)
      scroll.reflectScrolledClipView(clip)
    }
  }

  private struct SettingsDropdownRevealView: NSViewRepresentable {
    let reveal: SettingsDropdownReveal

    func makeNSView(context: Context) -> NSView {
      let view = HitlessDropdownView()
      reveal.register(view)
      return view
    }

    func updateNSView(_ view: NSView, context: Context) {
      reveal.register(view)
    }

    final class HitlessDropdownView: NSView {
      override var isOpaque: Bool { false }

      override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
  }

  private struct SettingsDropdownList: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.dynamicTypeSize) private var typeSize
    let items: [SettingsDropdownItem]
    let minWidth: CGFloat
    var exactWidth: CGFloat? = nil
    var maxHeight: CGFloat? = nil
    let selectedIndex: Int?
    let reveal: SettingsDropdownReveal
    let onSelect: (SettingsDropdownItem) -> Void
    @State private var highlighted: Int?
    @State private var keyboardTarget: Int?
    @FocusState private var isFocused: Bool

    var body: some View {
      let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
      let rows = VStack(alignment: .leading, spacing: SettingsDropdownMetrics.rowSpacing) {
        ForEach(items.indices, id: \.self) { index in
          row(index)
            .id(index)
            .background {
              if maxHeight != nil, index == selectedIndex {
                SettingsDropdownRevealView(reveal: reveal).accessibilityHidden(true)
              }
            }
        }
      }
      .padding(SettingsDropdownMetrics.contentPadding)
      Group {
        if let maxHeight {
          ScrollViewReader { proxy in
            ScrollView(.vertical) { rows }
              .frame(height: maxHeight)
              .onChange(of: keyboardTarget) { _, index in
                guard let index else { return }
                proxy.scrollTo(index)
                keyboardTarget = nil
              }
          }
        } else {
          rows
        }
      }
      .frame(width: exactWidth, alignment: .leading)
      .frame(minWidth: exactWidth == nil ? max(minWidth, 150) : nil, alignment: .leading)
      .fixedSize()
      .background(SettingsDropdownStyle.panel(theme), in: shape)
      .overlay { shape.strokeBorder(SettingsDropdownStyle.edge(theme)).allowsHitTesting(false) }
      .clipShape(shape)
      .focusable()
      .focusEffectDisabled()
      .focused($isFocused)
      .onAppear {
        highlighted = selectedIndex
        isFocused = true
      }
      .onKeyPress(.upArrow) { move(-1); return .handled }
      .onKeyPress(.downArrow) { move(1); return .handled }
      .onKeyPress(.return) { commit(); return .handled }
      .onKeyPress(.space) { commit(); return .handled }
      .onKeyPress(phases: .down) { press in
        guard press.modifiers.isEmpty, let typed = press.characters.lowercased().first,
          typed.isLetter || typed.isNumber,
          let match = items.indices.first(where: {
            items[$0].isEnabled && items[$0].title.lowercased().first == typed
          })
        else { return .ignored }
        highlighted = match
        keyboardTarget = match
        return .handled
      }
      .accessibilityElement(children: .contain)
    }

    private func row(_ index: Int) -> some View {
      let item = items[index]
      let isActive = index == highlighted || (highlighted == nil && item.isSelected)
      let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
      return Button {
        onSelect(item)
      } label: {
        HStack(spacing: 18) {
          Text(item.title)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
          Image(systemName: "checkmark")
            .font(.system(size: SettingsPaperStyle.scaled(11, for: typeSize), weight: .medium))
            .opacity(item.isSelected ? 1 : 0)
            .accessibilityHidden(true)
        }
        .font(uiFont.font(size: SettingsPaperStyle.scaled(13, for: typeSize)))
        .foregroundStyle(SettingsDropdownStyle.ink(theme))
        .padding(.horizontal, 10)
        .frame(minHeight: SettingsDropdownMetrics.rowMinimumHeight(typeSize))
        .background(isActive ? SettingsDropdownStyle.highlight(theme) : .clear, in: shape)
        .contentShape(shape)
      }
      .buttonStyle(.plain)
      .disabled(!item.isEnabled)
      .opacity(item.isEnabled ? 1 : 0.4)
      .help(item.help ?? "")
      .onHover { inside in if inside, item.isEnabled { highlighted = index } }
      .accessibilityLabel(item.title)
      .accessibilityAddTraits(item.isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private func move(_ offset: Int) {
      let enabled = items.indices.filter { items[$0].isEnabled }
      guard !enabled.isEmpty else { return }
      let current = highlighted.flatMap { enabled.firstIndex(of: $0) } ?? (offset > 0 ? -1 : enabled.count)
      highlighted = enabled[min(max(current + offset, 0), enabled.count - 1)]
      keyboardTarget = highlighted
    }

    private func commit() {
      guard let highlighted, items.indices.contains(highlighted), items[highlighted].isEnabled else { return }
      onSelect(items[highlighted])
    }
  }

  enum SettingsDropdownStyle {
    private static func paper(_ hex: String, _ fallback: FleckThemeColor, _ theme: FleckThemeSnapshot) -> Color {
      SettingsPaperStyle.color(Color(nsColor: NSColor(hex: hex)!), fallback: fallback, theme: theme)
    }
    static func ink(_ theme: FleckThemeSnapshot) -> Color { paper("#ECECEA", .textPrimary, theme) }
    static func secondaryInk(_ theme: FleckThemeSnapshot) -> Color { paper("#8E8E8E", .textSecondary, theme) }
    static func field(_ theme: FleckThemeSnapshot) -> Color { paper("#262626", .raised, theme) }
    static func fieldHover(_ theme: FleckThemeSnapshot) -> Color { paper("#2C2C2C", .hoverFill, theme) }
    static func panel(_ theme: FleckThemeSnapshot) -> Color { paper("#262626", .card, theme) }
    static func highlight(_ theme: FleckThemeSnapshot) -> Color { paper("#383838", .selectionFill, theme) }
    static func edge(_ theme: FleckThemeSnapshot) -> Color {
      if theme.increasedContrast { return theme.color(.border) }
      return SettingsPaperStyle.usesMonochromeInk(theme)
        ? Color(nsColor: NSColor(hex: "#3C3C3C")!) : theme.color(.border).opacity(0.45)
    }
  }

  private struct SettingsDropdownLabelWidth: ViewModifier {
    let width: CGFloat
    let compresses: Bool

    func body(content: Content) -> some View {
      if compresses {
        content.frame(minWidth: 0, idealWidth: width, maxWidth: width, alignment: .leading)
      } else {
        content.frame(width: width, alignment: .leading)
      }
    }
  }

  struct SettingsPaperMenuSelectorStyle {
    let ink: Color
    let chevronInk: Color
    let outline: Color
    let hover: Color
    let cornerRadius: CGFloat
    let pointSize: CGFloat
    let horizontalPadding: CGFloat
  }

  struct SettingsPaperMenuSelector<Value: Hashable>: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.isEnabled) private var isEnabled
    @FleckReduceMotion private var reduceMotion
    @FocusState private var isFocused: Bool
    @State private var isHovered = false
    @State private var isOpen = false
    @State private var localAnchor = SettingsDropdownAnchor()

    let title: String
    @Binding var selection: Value
    let options: [(value: Value, title: String)]
    var disabledValues: Set<Value> = []
    var menuEdge: SettingsDropdownEdge = .leading
    var maximumLabelWidth: CGFloat? = nil
    var placeholder: String = ""
    var minWidth: CGFloat = 0
    var minimumHeight: CGFloat = 0
    var minimumTargetHeight: CGFloat = 0
    var sharedAnchor: SettingsDropdownAnchor? = nil
    var compressesWhenNarrow = false
    var contentSpacing: CGFloat = 30
    var style: SettingsPaperMenuSelectorStyle? = nil

    private var anchor: SettingsDropdownAnchor { sharedAnchor ?? localAnchor }

    var body: some View {
      let shape = RoundedRectangle(
        cornerRadius: style?.cornerRadius ?? 8, style: style == nil ? .continuous : .circular
      )
      let pointSize = SettingsPaperStyle.scaled(style?.pointSize ?? 12.5, for: typeSize)
      let current = options.first { $0.value == selection }?.title ?? placeholder
      let labelWidth = measuredLabelWidth
      let textHeight = uiFont.textMetrics(current, size: pointSize).height
      let height = minimumHeight > 0
        ? max(minimumHeight, textHeight + 4)
        : max(SettingsPaperStyle.scaled(28, for: typeSize), textHeight + 10)
      return Button(action: toggle) {
        HStack(spacing: contentSpacing) {
          Text(current)
            .font(uiFont.font(size: pointSize))
            .foregroundStyle(style?.ink ?? SettingsDropdownStyle.ink(theme))
            .lineLimit(1)
            .truncationMode(.tail)
            .modifier(SettingsDropdownLabelWidth(width: labelWidth, compresses: compressesWhenNarrow))
          Spacer(minLength: 0)
          chevron
            .rotationEffect(.degrees(isOpen ? 180 : 0))
            .accessibilityHidden(true)
        }
        .padding(.leading, style?.horizontalPadding ?? 11)
        .padding(.trailing, style?.horizontalPadding ?? 10)
        .frame(minWidth: minWidth, minHeight: height)
        .background(fieldFill, in: shape)
        .overlay {
          shape.strokeBorder(style?.outline ?? SettingsDropdownStyle.edge(theme))
            .allowsHitTesting(false)
        }
        .background(SettingsDropdownAnchorView(anchor: anchor).accessibilityHidden(true))
        .frame(minHeight: minimumTargetHeight > 0 ? minimumTargetHeight : nil)
        .contentShape(Rectangle())
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isOpen)
      }
      .buttonStyle(.plain)
      .fixedSize(horizontal: !compressesWhenNarrow, vertical: true)
      .opacity(isEnabled ? 1 : 0.5)
      .onHover { isHovered = $0 }
      .focusEffectDisabled()
      .focused($isFocused)
      .fleckNeutralControlOutline(isFocused: isFocused && !isOpen, cornerRadius: 8)
      .onDisappear { anchor.dismiss() }
      .help(compressesWhenNarrow ? current : "")
      .accessibilityLabel(title)
      .accessibilityValue(current)
      .accessibilityHint("Opens a menu of choices")
    }

    @ViewBuilder
    private var chevron: some View {
      if let style {
        Path { path in
          path.move(to: CGPoint(x: 3, y: 4.5))
          path.addLine(to: CGPoint(x: 6, y: 7.5))
          path.addLine(to: CGPoint(x: 9, y: 4.5))
        }
        .stroke(style.chevronInk, style: StrokeStyle(lineWidth: 1.1, lineCap: .round, lineJoin: .round))
        .frame(width: 12, height: 12)
      } else {
        Image(systemName: "chevron.down")
          .font(.system(size: SettingsPaperStyle.scaled(9, for: typeSize), weight: .semibold))
          .foregroundStyle(SettingsDropdownStyle.secondaryInk(theme))
      }
    }

    private var fieldFill: Color {
      let highlighted = isEnabled && (isHovered || isOpen)
      if let style { return highlighted ? style.hover : .clear }
      return highlighted ? SettingsDropdownStyle.fieldHover(theme) : SettingsDropdownStyle.field(theme)
    }

    private var measuredLabelWidth: CGFloat {
      if style != nil, let current = options.first(where: { $0.value == selection }) {
        let measurer = uiFont.textMeasurer(
          size: SettingsPaperStyle.scaled(13, for: typeSize), weight: .regular
        )
        return ceil(measurer.metrics(current.title).width) + 1
      }
      if compressesWhenNarrow, let maximumLabelWidth { return maximumLabelWidth }
      let limit = maximumLabelWidth ?? .greatestFiniteMagnitude
      let measurer = uiFont.textMeasurer(
        size: SettingsPaperStyle.scaled(13, for: typeSize), weight: .regular
      )
      var width = ceil(measurer.metrics(placeholder).width) + 1
      for option in options {
        if width >= limit { return limit }
        width = max(width, ceil(measurer.metrics(option.title).width) + 1)
      }
      return min(width, limit)
    }

    private func toggle() {
      guard !anchor.isPresented else {
        anchor.dismiss()
        return
      }
      let binding = $selection
      let items = options.map { option in
        SettingsDropdownItem(
          title: option.title,
          isSelected: option.value == selection,
          isEnabled: !disabledValues.contains(option.value),
          help: compressesWhenNarrow ? option.title : nil,
          action: { binding.wrappedValue = option.value }
        )
      }
      anchor.onDismiss = { isOpen = false }
      isOpen = true
      isHovered = false
      anchor.present(items, edge: menuEdge, matchesAnchorWidth: style == nil)
      if !anchor.isPresented { isOpen = false }
    }
  }
#endif
