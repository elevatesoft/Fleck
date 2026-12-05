#if os(macOS)
  import AppKit
  import Foundation
  import SwiftUI

  enum AgentSettingsPaper {
    static func button(_ theme: FleckThemeSnapshot) -> Color {
      SettingsPaperStyle.color(Color(nsColor: NSColor(hex: "#3A3A3A")!), fallback: .raised, theme: theme)
    }
    static func buttonEdge(_ theme: FleckThemeSnapshot) -> Color {
      SettingsPaperStyle.color(Color(nsColor: NSColor(hex: "#505050")!), fallback: .border, theme: theme)
    }
    static func primary(_ theme: FleckThemeSnapshot) -> Color {
      SettingsPaperStyle.color(Color(nsColor: NSColor(hex: "#DEDEDC")!), fallback: .accent, theme: theme)
    }
    static func codeFill(_ theme: FleckThemeSnapshot) -> Color {
      SettingsPaperStyle.color(Color(nsColor: NSColor(hex: "#202020")!), fallback: .window, theme: theme)
    }
    static func codeEdge(_ theme: FleckThemeSnapshot) -> Color {
      SettingsPaperStyle.color(Color(nsColor: NSColor(hex: "#3C3C3C")!), fallback: .border, theme: theme)
    }
    static func sheetFill(_ theme: FleckThemeSnapshot) -> Color {
      SettingsPaperStyle.color(Color(nsColor: NSColor(hex: "#252525")!), fallback: .card, theme: theme)
    }
    static func sheetFooter(_ theme: FleckThemeSnapshot) -> Color {
      SettingsPaperStyle.color(Color(nsColor: NSColor(hex: "#282828")!), fallback: .sidebar, theme: theme)
    }
  }

  enum AgentSettingsPaperProviderMark: View {
    case cursor, visualStudioCode, claude, codex

    var body: some View {
      switch self {
      case .cursor:
        Self.cursorPath.applying(.init(scaleX: 25.0 / 24, y: 25.0 / 24))
          .fill(Color(white: 244.0 / 255), style: FillStyle(eoFill: true))
          .frame(width: 25, height: 25)
      case .visualStudioCode:
        ZStack {
          Path { path in
            path.addLines([
              CGPoint(x: 1, y: 17), CGPoint(x: 18, y: 2), CGPoint(x: 22, y: 5),
              CGPoint(x: 4, y: 20), CGPoint(x: 1, y: 18),
            ])
            path.closeSubpath()
          }
          .fill(Color(nsColor: NSColor(hex: "#0065A9")!))
          Path { path in
            path.addLines([
              CGPoint(x: 1, y: 7), CGPoint(x: 4, y: 5), CGPoint(x: 22, y: 20),
              CGPoint(x: 18, y: 23), CGPoint(x: 1, y: 8),
            ])
            path.closeSubpath()
          }
          .fill(Color(nsColor: NSColor(hex: "#007ACC")!))
          Path { path in
            path.addLines([
              CGPoint(x: 18, y: 2), CGPoint(x: 24, y: 5), CGPoint(x: 24, y: 20),
              CGPoint(x: 18, y: 23),
            ])
            path.closeSubpath()
          }
          .fill(Color(nsColor: NSColor(hex: "#1F9CF0")!))
        }
        .frame(width: 25, height: 25)
      case .claude:
        Self.claudePath.applying(.init(scaleX: 26.0 / 24, y: 26.0 / 24))
          .fill(Color(nsColor: NSColor(hex: "#D97757")!), style: FillStyle(eoFill: true))
          .frame(width: 26, height: 26)
      case .codex:
        Self.codexPath.applying(.init(scaleX: 22.0 / 24, y: 22.0 / 24))
          .fill(
            LinearGradient(
              colors: ["#B1A7FF", "#7A9DFF", "#3941FF"].map { Color(nsColor: NSColor(hex: $0)!) },
              startPoint: UnitPoint(x: 0.5, y: 0.125),
              endPoint: UnitPoint(x: 0.5, y: 0.875)
            ),
            style: FillStyle(eoFill: true)
          )
          .frame(width: 22, height: 22)
          .background(.white, in: RoundedRectangle(cornerRadius: 4))
      }
    }

    private static let cursorPath = Path { p in
      p.move(to: CGPoint(x: 22.106, y: 5.68))
      p.addLine(to: CGPoint(x: 12.5, y: 0.135))
      p.addCurve(to: CGPoint(x: 11.502, y: 0.135), control1: CGPoint(x: 12.191, y: -0.043), control2: CGPoint(x: 11.811, y: -0.043))
      p.addLine(to: CGPoint(x: 1.893, y: 5.68))
      p.addCurve(to: CGPoint(x: 1.474, y: 6.406), control1: CGPoint(x: 1.634, y: 5.83), control2: CGPoint(x: 1.474, y: 6.107))
      p.addLine(to: CGPoint(x: 1.474, y: 17.592))
      p.addCurve(to: CGPoint(x: 1.894, y: 18.319), control1: CGPoint(x: 1.474, y: 17.892), control2: CGPoint(x: 1.634, y: 18.169))
      p.addLine(to: CGPoint(x: 11.501, y: 23.866))
      p.addCurve(to: CGPoint(x: 12.499, y: 23.866), control1: CGPoint(x: 11.81, y: 24.044), control2: CGPoint(x: 12.19, y: 24.044))
      p.addLine(to: CGPoint(x: 22.107, y: 18.319))
      p.addCurve(to: CGPoint(x: 22.527, y: 17.592), control1: CGPoint(x: 22.367, y: 18.169), control2: CGPoint(x: 22.527, y: 17.892))
      p.addLine(to: CGPoint(x: 22.527, y: 6.407))
      p.addCurve(to: CGPoint(x: 22.107, y: 5.681), control1: CGPoint(x: 22.526, y: 6.107), control2: CGPoint(x: 22.366, y: 5.831))
      p.closeSubpath()
      p.move(to: CGPoint(x: 21.503, y: 6.856))
      p.addLine(to: CGPoint(x: 12.228, y: 22.92))
      p.addCurve(to: CGPoint(x: 12, y: 22.859), control1: CGPoint(x: 12.165, y: 23.028), control2: CGPoint(x: 12, y: 22.984))
      p.addLine(to: CGPoint(x: 12, y: 12.34))
      p.addCurve(to: CGPoint(x: 11.705, y: 11.83), control1: CGPoint(x: 12, y: 12.13), control2: CGPoint(x: 11.887, y: 11.935))
      p.addLine(to: CGPoint(x: 2.595, y: 6.57))
      p.addCurve(to: CGPoint(x: 2.657, y: 6.342), control1: CGPoint(x: 2.488, y: 6.508), control2: CGPoint(x: 2.532, y: 6.342))
      p.addLine(to: CGPoint(x: 21.207, y: 6.342))
      p.addCurve(to: CGPoint(x: 21.503, y: 6.856), control1: CGPoint(x: 21.471, y: 6.342), control2: CGPoint(x: 21.635, y: 6.628))
      p.closeSubpath()
    }

    private static let claudePath = Path { p in
      p.move(to: CGPoint(x: 20.998, y: 10.949))
      p.addLine(to: CGPoint(x: 24, y: 10.949))
      p.addLine(to: CGPoint(x: 24, y: 14.051))
      p.addLine(to: CGPoint(x: 21, y: 14.051))
      p.addLine(to: CGPoint(x: 21, y: 17.079))
      p.addLine(to: CGPoint(x: 19.513, y: 17.079))
      p.addLine(to: CGPoint(x: 19.513, y: 20))
      p.addLine(to: CGPoint(x: 18, y: 20))
      p.addLine(to: CGPoint(x: 18, y: 17.079))
      p.addLine(to: CGPoint(x: 16.513, y: 17.079))
      p.addLine(to: CGPoint(x: 16.513, y: 20))
      p.addLine(to: CGPoint(x: 15, y: 20))
      p.addLine(to: CGPoint(x: 15, y: 17.079))
      p.addLine(to: CGPoint(x: 9, y: 17.079))
      p.addLine(to: CGPoint(x: 9, y: 20))
      p.addLine(to: CGPoint(x: 7.488, y: 20))
      p.addLine(to: CGPoint(x: 7.488, y: 17.079))
      p.addLine(to: CGPoint(x: 6, y: 17.079))
      p.addLine(to: CGPoint(x: 6, y: 20))
      p.addLine(to: CGPoint(x: 4.487, y: 20))
      p.addLine(to: CGPoint(x: 4.487, y: 17.079))
      p.addLine(to: CGPoint(x: 3, y: 17.079))
      p.addLine(to: CGPoint(x: 3, y: 14.05))
      p.addLine(to: CGPoint(x: 0, y: 14.05))
      p.addLine(to: CGPoint(x: 0, y: 10.95))
      p.addLine(to: CGPoint(x: 3, y: 10.95))
      p.addLine(to: CGPoint(x: 3, y: 5))
      p.addLine(to: CGPoint(x: 20.998, y: 5))
      p.addLine(to: CGPoint(x: 20.998, y: 10.949))
      p.closeSubpath()
      p.move(to: CGPoint(x: 6, y: 10.949))
      p.addLine(to: CGPoint(x: 7.488, y: 10.949))
      p.addLine(to: CGPoint(x: 7.488, y: 8.102))
      p.addLine(to: CGPoint(x: 6, y: 8.102))
      p.addLine(to: CGPoint(x: 6, y: 10.949))
      p.closeSubpath()
      p.move(to: CGPoint(x: 16.51, y: 10.949))
      p.addLine(to: CGPoint(x: 18, y: 10.949))
      p.addLine(to: CGPoint(x: 18, y: 8.102))
      p.addLine(to: CGPoint(x: 16.51, y: 8.102))
      p.addLine(to: CGPoint(x: 16.51, y: 10.949))
      p.closeSubpath()
    }

    private static let codexPath = Path { p in
      p.move(to: CGPoint(x: 9.064, y: 3.344))
      p.addCurve(to: CGPoint(x: 11.349, y: 3.032), control1: CGPoint(x: 9.787, y: 3.047), control2: CGPoint(x: 10.573, y: 2.939))
      p.addCurve(to: CGPoint(x: 14.022, y: 4.307), control1: CGPoint(x: 12.349, y: 3.147), control2: CGPoint(x: 13.24, y: 3.572))
      p.addCurve(to: CGPoint(x: 14.059, y: 4.328), control1: CGPoint(x: 14.032, y: 4.317), control2: CGPoint(x: 14.046, y: 4.324))
      p.addCurve(to: CGPoint(x: 14.102, y: 4.328), control1: CGPoint(x: 14.073, y: 4.331), control2: CGPoint(x: 14.088, y: 4.331))
      p.addCurve(to: CGPoint(x: 17.148, y: 4.603), control1: CGPoint(x: 15.119, y: 4.065), control2: CGPoint(x: 16.195, y: 4.163))
      p.addLine(to: CGPoint(x: 17.195, y: 4.625))
      p.addLine(to: CGPoint(x: 17.311, y: 4.682))
      p.addCurve(to: CGPoint(x: 19.499, y: 7.081), control1: CGPoint(x: 18.309, y: 5.188), control2: CGPoint(x: 19.087, y: 6.041))
      p.addCurve(to: CGPoint(x: 19.814, y: 8.676), control1: CGPoint(x: 19.708, y: 7.591), control2: CGPoint(x: 19.812, y: 8.122))
      p.addCurve(to: CGPoint(x: 19.68, y: 9.899), control1: CGPoint(x: 19.829, y: 9.088), control2: CGPoint(x: 19.784, y: 9.5))
      p.addCurve(to: CGPoint(x: 19.71, y: 10.014), control1: CGPoint(x: 19.67, y: 9.94), control2: CGPoint(x: 19.681, y: 9.983))
      p.addCurve(to: CGPoint(x: 20.893, y: 12.184), control1: CGPoint(x: 20.304, y: 10.621), control2: CGPoint(x: 20.698, y: 11.344))
      p.addCurve(to: CGPoint(x: 20.006, y: 16.038), control1: CGPoint(x: 21.182, y: 13.609), control2: CGPoint(x: 20.886, y: 14.894))
      p.addLine(to: CGPoint(x: 19.87, y: 16.204))
      p.addCurve(to: CGPoint(x: 17.669, y: 17.592), control1: CGPoint(x: 19.287, y: 16.871), control2: CGPoint(x: 18.522, y: 17.354))
      p.addCurve(to: CGPoint(x: 17.588, y: 17.668), control1: CGPoint(x: 17.631, y: 17.603), control2: CGPoint(x: 17.601, y: 17.631))
      p.addCurve(to: CGPoint(x: 16.848, y: 19.162), control1: CGPoint(x: 17.397, y: 18.219), control2: CGPoint(x: 17.205, y: 18.691))
      p.addCurve(to: CGPoint(x: 13.137, y: 21), control1: CGPoint(x: 15.948, y: 20.349), control2: CGPoint(x: 14.626, y: 21.008))
      p.addCurve(to: CGPoint(x: 9.98, y: 19.698), control1: CGPoint(x: 11.95, y: 20.994), control2: CGPoint(x: 10.898, y: 20.56))
      p.addCurve(to: CGPoint(x: 9.875, y: 19.674), control1: CGPoint(x: 9.952, y: 19.672), control2: CGPoint(x: 9.912, y: 19.663))
      p.addCurve(to: CGPoint(x: 8.671, y: 19.812), control1: CGPoint(x: 9.487, y: 19.799), control2: CGPoint(x: 9.095, y: 19.817))
      p.addCurve(to: CGPoint(x: 6.726, y: 19.346), control1: CGPoint(x: 7.996, y: 19.807), control2: CGPoint(x: 7.33, y: 19.647))
      p.addCurve(to: CGPoint(x: 5.116, y: 18.011), control1: CGPoint(x: 6.093, y: 19.032), control2: CGPoint(x: 5.542, y: 18.575))
      p.addCurve(to: CGPoint(x: 4.702, y: 17.394), control1: CGPoint(x: 4.964, y: 17.809), control2: CGPoint(x: 4.813, y: 17.619))
      p.addCurve(to: CGPoint(x: 4.332, y: 16.433), control1: CGPoint(x: 4.55, y: 17.085), control2: CGPoint(x: 4.427, y: 16.764))
      p.addCurve(to: CGPoint(x: 4.318, y: 14.135), control1: CGPoint(x: 4.132, y: 15.681), control2: CGPoint(x: 4.127, y: 14.89))
      p.addCurve(to: CGPoint(x: 4.324, y: 14.079), control1: CGPoint(x: 4.324, y: 14.117), control2: CGPoint(x: 4.326, y: 14.098))
      p.addCurve(to: CGPoint(x: 4.297, y: 14.031), control1: CGPoint(x: 4.321, y: 14.06), control2: CGPoint(x: 4.311, y: 14.044))
      p.addCurve(to: CGPoint(x: 3.263, y: 12.38), control1: CGPoint(x: 3.835, y: 13.563), control2: CGPoint(x: 3.482, y: 13))
      p.addCurve(to: CGPoint(x: 3.012, y: 11.188), control1: CGPoint(x: 3.117, y: 11.998), control2: CGPoint(x: 3.033, y: 11.596))
      p.addCurve(to: CGPoint(x: 3.153, y: 9.588), control1: CGPoint(x: 2.976, y: 10.651), control2: CGPoint(x: 3.023, y: 10.111))
      p.addCurve(to: CGPoint(x: 5.086, y: 6.97), control1: CGPoint(x: 3.49, y: 8.476), control2: CGPoint(x: 4.135, y: 7.603))
      p.addCurve(to: CGPoint(x: 5.687, y: 6.64), control1: CGPoint(x: 5.298, y: 6.829), control2: CGPoint(x: 5.499, y: 6.719))
      p.addCurve(to: CGPoint(x: 6.333, y: 6.413), control1: CGPoint(x: 5.902, y: 6.551), control2: CGPoint(x: 6.117, y: 6.476))
      p.addCurve(to: CGPoint(x: 6.398, y: 6.347), control1: CGPoint(x: 6.364, y: 6.403), control2: CGPoint(x: 6.389, y: 6.378))
      p.addCurve(to: CGPoint(x: 7.227, y: 4.732), control1: CGPoint(x: 6.562, y: 5.758), control2: CGPoint(x: 6.844, y: 5.209))
      p.addCurve(to: CGPoint(x: 9.064, y: 3.344), control1: CGPoint(x: 7.71, y: 4.119), control2: CGPoint(x: 8.342, y: 3.641))
      p.closeSubpath()
      p.move(to: CGPoint(x: 12.546, y: 13.909))
      p.addCurve(to: CGPoint(x: 11.945, y: 14.545), control1: CGPoint(x: 12.209, y: 13.928), control2: CGPoint(x: 11.945, y: 14.207))
      p.addCurve(to: CGPoint(x: 12.546, y: 15.181), control1: CGPoint(x: 11.945, y: 14.883), control2: CGPoint(x: 12.209, y: 15.162))
      p.addLine(to: CGPoint(x: 16.182, y: 15.181))
      p.addCurve(to: CGPoint(x: 16.763, y: 14.874), control1: CGPoint(x: 16.418, y: 15.194), control2: CGPoint(x: 16.641, y: 15.076))
      p.addCurve(to: CGPoint(x: 16.763, y: 14.216), control1: CGPoint(x: 16.885, y: 14.672), control2: CGPoint(x: 16.885, y: 14.418))
      p.addCurve(to: CGPoint(x: 16.182, y: 13.909), control1: CGPoint(x: 16.641, y: 14.014), control2: CGPoint(x: 16.418, y: 13.896))
      p.addLine(to: CGPoint(x: 12.546, y: 13.909))
      p.closeSubpath()
      p.move(to: CGPoint(x: 8.462, y: 9.23))
      p.addCurve(to: CGPoint(x: 7.603, y: 9.01), control1: CGPoint(x: 8.282, y: 8.937), control2: CGPoint(x: 7.902, y: 8.84))
      p.addCurve(to: CGPoint(x: 7.356, y: 9.861), control1: CGPoint(x: 7.305, y: 9.18), control2: CGPoint(x: 7.195, y: 9.557))
      p.addLine(to: CGPoint(x: 8.628, y: 12.085))
      p.addLine(to: CGPoint(x: 7.362, y: 14.221))
      p.addCurve(to: CGPoint(x: 7.585, y: 15.093), control1: CGPoint(x: 7.183, y: 14.523), control2: CGPoint(x: 7.283, y: 14.914))
      p.addCurve(to: CGPoint(x: 8.457, y: 14.87), control1: CGPoint(x: 7.887, y: 15.272), control2: CGPoint(x: 8.278, y: 15.172))
      p.addLine(to: CGPoint(x: 9.911, y: 12.415))
      p.addCurve(to: CGPoint(x: 9.916, y: 11.775), control1: CGPoint(x: 10.028, y: 12.218), control2: CGPoint(x: 10.03, y: 11.974))
      p.addLine(to: CGPoint(x: 8.462, y: 9.23))
      p.closeSubpath()
    }
  }

  struct AgentSettingsPaperButton: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var isHovered = false

    var height: CGFloat = 30
    var width: CGFloat = 0
    var primary = false

    func makeBody(configuration: Configuration) -> some View {
      let shape = RoundedRectangle(cornerRadius: height == 27 ? 5 : 6)
      let fill = primary ? AgentSettingsPaper.primary(theme)
        : configuration.isPressed ? AgentSettingsPaper.primary(theme)
        : isHovered ? SettingsPaperStyle.selected(theme) : AgentSettingsPaper.button(theme)
      configuration.label
        .font(uiFont.font(size: SettingsPaperStyle.scaled(12, for: typeSize), weight: primary ? .semibold : .regular))
        .foregroundStyle(primary || configuration.isPressed ? SettingsPaperStyle.window(theme)
          : configuration.role == .destructive ? theme.color(.error) : SettingsPaperStyle.title(theme))
        .multilineTextAlignment(.center)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .frame(minWidth: typeSize.isAccessibilitySize ? 0 : width, minHeight: height)
        .background(fill, in: shape)
        .overlay {
          shape.strokeBorder(theme.increasedContrast ? SettingsPaperStyle.title(theme) : AgentSettingsPaper.buttonEdge(theme))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .contentShape(shape)
        .opacity(isEnabled ? (primary && configuration.isPressed ? 0.85 : 1) : 0.45)
        .onHover { isHovered = $0 }
    }
  }

  struct AgentPaperManualSetupButton: NSViewRepresentable {
    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.fleckThemeSnapshot) private var theme
    let isExpanded: Bool
    let onActivate: () -> Void

    func makeNSView(context: Context) -> SetupButton {
      let view = SetupButton()
      view.title = "Manual setup"
      view.isBordered = false
      view.setButtonType(.momentaryPushIn)
      view.focusRingType = .none
      view.target = view
      view.action = #selector(SetupButton.activate)
      view.setAccessibilityElement(true)
      view.setAccessibilityRole(.button)
      view.setAccessibilityLabel(view.title)
      view.setAccessibilityIdentifier("settings-agents-cursor-manual-setup")
      return view
    }

    func updateNSView(_ view: SetupButton, context: Context) {
      let size = uiFont.pointSize(SettingsPaperStyle.scaled(12, for: typeSize))
      view.font = uiFont.fontName.flatMap { NSFont(name: $0, size: size) } ?? .systemFont(ofSize: size)
      view.onActivate = onActivate
      view.increasedContrast = theme.increasedContrast
      view.setAccessibilityValue(isExpanded ? "Expanded" : "Collapsed")
      view.invalidateIntrinsicContentSize()
      view.needsDisplay = true
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: SetupButton, context: Context) -> CGSize? {
      let size = nsView.intrinsicContentSize
      return CGSize(width: max(typeSize.isAccessibilitySize ? 0 : 132, size.width + 20),
        height: max(30, size.height + 8))
    }

    final class SetupButton: NSButton {
      var onActivate: (() -> Void)?
      var increasedContrast = false
      private var isTrackingPointer = false

      override var acceptsFirstResponder: Bool { isEnabled }
      override var canBecomeKeyView: Bool { isEnabled && !isHiddenOrHasHiddenAncestor }

      override func becomeFirstResponder() -> Bool {
        needsDisplay = true
        return super.becomeFirstResponder()
      }

      override func resignFirstResponder() -> Bool {
        needsDisplay = true
        return super.resignFirstResponder()
      }

      override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
          event.keyCode == 49 || event.keyCode == 36
        else { return super.keyDown(with: event) }
        if !event.isARepeat { performClick(nil) }
      }

      override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        isTrackingPointer = true
        highlight(true)
      }

      override func mouseDragged(with event: NSEvent) {
        if isTrackingPointer { highlight(bounds.contains(convert(event.locationInWindow, from: nil))) }
      }

      override func mouseUp(with event: NSEvent) {
        guard isTrackingPointer else { return }
        isTrackingPointer = false
        highlight(false)
        if isEnabled && bounds.contains(convert(event.locationInWindow, from: nil)) {
          sendAction(action, to: target)
        }
      }

      @objc func activate() { onActivate?() }

      override func draw(_ dirtyRect: NSRect) {
        let pressed = cell?.isHighlighted == true
        let focused = window?.firstResponder === self
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
        NSColor(hex: pressed ? "#DEDEDC" : "#3A3A3A")!.setFill()
        shape.fill()
        NSColor(hex: focused || increasedContrast ? "#E6E6E6" : "#505050")!.setStroke()
        shape.stroke()
        let attributes: [NSAttributedString.Key: Any] = [
          .font: font ?? NSFont.systemFont(ofSize: 12),
          .foregroundColor: NSColor(hex: pressed ? "#202020" : "#E6E6E6")!,
        ]
        let label = title as NSString
        let size = label.size(withAttributes: attributes)
        label.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2),
          withAttributes: attributes)
      }
    }
  }

  struct AgentSettingsPaperDisclosure: DisclosureGroupStyle {
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.dynamicTypeSize) private var typeSize

    var minHeight: CGFloat = 27
    var contentSpacing: CGFloat = 4

    func makeBody(configuration: Configuration) -> some View {
      VStack(alignment: .leading, spacing: contentSpacing) {
        Button {
          configuration.isExpanded.toggle()
        } label: {
          HStack(spacing: 8) {
            Image(systemName: configuration.isExpanded ? "chevron.down" : "chevron.right")
              .font(.system(size: 9, weight: .medium))
              .frame(width: 10)
              .accessibilityHidden(true)
            configuration.label
              .font(uiFont.font(size: SettingsPaperStyle.scaled(13, for: typeSize)))
            Spacer(minLength: 0)
          }
          .foregroundStyle(SettingsPaperStyle.section(theme))
          .padding(.horizontal, 2)
          .padding(.vertical, 4)
          .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(configuration.isExpanded ? "Expanded" : "Collapsed")

        if configuration.isExpanded {
          configuration.content
        }
      }
    }
  }

  extension View {
    @ViewBuilder
    func agentPaperDisclosure(_ enabled: Bool, useDefaultStyle: Bool = false) -> some View {
      if enabled {
        disclosureGroupStyle(AgentSettingsPaperDisclosure())
      } else if useDefaultStyle {
        self
      } else {
        disclosureGroupStyle(SettingsDisclosureGroupStyle())
      }
    }
  }

  enum AgentManualSetupFormat: Hashable {
    case json, command
  }

  enum AgentSetupCopy: Hashable {
    case configuration(UUID), terminal(AgentIntegrationKind)
    case terminalExample(AgentIntegrationKind)
    case exampleCommand, exampleArguments, exampleConfiguration
    case cursorConfiguration(UUID), visualStudioCodeConfiguration(UUID)
    case profileSnippet(UUID)
    case prompt(AgentIntegrationKind, UUID?, manual: Bool)

    var title: String {
      switch self {
      case .configuration: "Copy configuration"
      case .terminal: "Copy command"
      case .terminalExample, .exampleCommand: "Copy example"
      case .exampleArguments: "Copy example arguments"
      case .exampleConfiguration: "Copy example JSON"
      case .cursorConfiguration: "Copy Cursor JSON"
      case .visualStudioCodeConfiguration: "Copy VS Code JSON"
      case .profileSnippet: "Copy local setup"
      case .prompt: "Copy setup prompt"
      }
    }
  }

  struct AgentPaperSetupValues {
    private struct Stdio: Codable {
      let command: String
      let args: [String]
    }

    let command: String
    let arguments: [String]
    let serverName: String
    let configuration: String

    init?(setup: AgentClientSetup) {
      guard let stdio = try? JSONDecoder().decode(Stdio.self, from: Data(setup.genericConfiguration.utf8))
      else { return nil }
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
      let serverName = setup.connectionServerName
      guard let data = try? encoder.encode(["mcpServers": [serverName: stdio]]) else { return nil }
      self.command = stdio.command
      self.arguments = stdio.args
      self.serverName = serverName
      self.configuration = String(decoding: data, as: UTF8.self)
    }

    func terminalCommand(for integration: AgentIntegrationKind) -> String? {
      let base: String
      switch integration {
      case .codex: base = "codex mcp add"
      case .claudeCode: base = AgentClientSetup.claudeCodeCommandPrefix
      case .genericCLI, .kimi: return nil
      }
      return "\(base) \(ShellArgument.encode(serverName)) -- \(([command] + arguments).map(ShellArgument.encode).joined(separator: " "))"
    }

    static let exampleConfiguration = """
      {
        "mcpServers": {
          "fleck-example": {
            "command": "/path/to/fleck",
            "args": ["mcp", "--profile", "<profile-id>"]
          }
        }
      }
      """
  }
#endif
