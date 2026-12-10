#if os(macOS)
  import AppKit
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

  @MainActor
  final class SettingsDropdownAnchor {
    fileprivate weak var view: NSView?

    func present(_ items: [SettingsDropdownItem], edge: SettingsDropdownEdge) {
      guard let view, view.window != nil else { return }
      let menu = NSMenu()
      menu.autoenablesItems = false
      for item in items {
        let target = SettingsDropdownTarget(action: item.action)
        let menuItem = NSMenuItem(
          title: item.title, action: #selector(SettingsDropdownTarget.invoke), keyEquivalent: ""
        )
        menuItem.target = target
        menuItem.representedObject = target
        menuItem.state = item.isSelected ? .on : .off
        menuItem.isEnabled = item.isEnabled
        menuItem.toolTip = item.help
        menu.addItem(menuItem)
      }
      menu.minimumWidth = view.bounds.width
      let width = max(menu.size.width, view.bounds.width)
      let x = edge == .trailing ? view.bounds.width - width : 0
      let y = view.isFlipped ? view.bounds.height + 4 : -4
      menu.popUp(positioning: nil, at: NSPoint(x: x, y: y), in: view)
    }
  }

  private final class SettingsDropdownTarget: NSObject {
    let action: () -> Void

    init(action: @escaping () -> Void) {
      self.action = action
    }

    @objc func invoke() {
      action()
    }
  }

  struct SettingsDropdownAnchorView: NSViewRepresentable {
    let anchor: SettingsDropdownAnchor

    func makeNSView(context: Context) -> NSView {
      let view = NSView()
      anchor.view = view
      return view
    }

    func updateNSView(_ view: NSView, context: Context) {
      anchor.view = view
    }
  }

  struct SettingsPaperMenuSelector<Value: Hashable>: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isEnabled) private var isEnabled
    @FleckReduceMotion private var reduceMotion
    @FocusState private var isFocused: Bool
    @State private var isHovered = false
    @State private var anchor = SettingsDropdownAnchor()

    let title: String
    @Binding var selection: Value
    let options: [(value: Value, title: String)]
    var disabledValues: Set<Value> = []
    var menuEdge: SettingsDropdownEdge = .leading
    var maximumLabelWidth: CGFloat? = nil

    var body: some View {
      let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
      let highContrast = theme.increasedContrast || contrast == .increased
      let pointSize = SettingsPaperStyle.scaled(12, for: typeSize)
      let current = options.first { $0.value == selection }?.title ?? ""
      let height = max(
        SettingsPaperStyle.scaled(26, for: typeSize),
        uiFont.textMetrics(current, size: pointSize).height + 8
      )
      let fill = isEnabled && isHovered
        ? SettingsPaperStyle.color(Color(nsColor: NSColor(hex: "#3A3A3A")!), fallback: .hoverFill, theme: theme)
        : SettingsPaperStyle.color(Color(nsColor: NSColor(hex: "#2F2F2F")!), fallback: .raised, theme: theme)
      let edge = highContrast ? theme.color(.border)
        : SettingsPaperStyle.color(Color(nsColor: NSColor(hex: "#4A4A4A")!), fallback: .border, theme: theme)
      return Button(action: presentMenu) {
        HStack(spacing: 7) {
          Text(current)
            .font(uiFont.font(size: pointSize))
            .foregroundStyle(SettingsPaperStyle.title(theme))
            .lineLimit(1)
            .frame(maxWidth: maximumLabelWidth, alignment: .leading)
          Image(systemName: "chevron.up.chevron.down")
            .font(.system(size: SettingsPaperStyle.scaled(8, for: typeSize), weight: .semibold))
            .foregroundStyle(SettingsPaperStyle.secondary(theme))
            .accessibilityHidden(true)
        }
        .padding(.leading, 10)
        .padding(.trailing, 8)
        .frame(height: height)
        .background(fill, in: shape)
        .overlay { shape.strokeBorder(edge).allowsHitTesting(false) }
        .background(SettingsDropdownAnchorView(anchor: anchor).accessibilityHidden(true))
        .contentShape(shape)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
      }
      .buttonStyle(.plain)
      .fixedSize()
      .opacity(isEnabled ? 1 : 0.5)
      .onHover { isHovered = $0 }
      .focusEffectDisabled()
      .focused($isFocused)
      .fleckNeutralControlOutline(isFocused: isFocused, cornerRadius: 6)
      .accessibilityLabel(title)
      .accessibilityValue(current)
      .accessibilityHint("Opens a menu of choices")
    }

    private func presentMenu() {
      let binding = $selection
      let items = options.map { option in
        SettingsDropdownItem(
          title: option.title,
          isSelected: option.value == selection,
          isEnabled: !disabledValues.contains(option.value),
          action: { binding.wrappedValue = option.value }
        )
      }
      let anchor = anchor
      let edge = menuEdge
      DispatchQueue.main.async {
        anchor.present(items, edge: edge)
        isHovered = false
      }
    }
  }
#endif
