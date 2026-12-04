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
    case configuration, command, arguments, terminal(AgentIntegrationKind)
    case terminalExample(AgentIntegrationKind)
    case exampleCommand, exampleArguments, exampleConfiguration
    case cursorConfiguration(UUID), visualStudioCodeConfiguration(UUID)
    case profileSnippet(UUID)
    case prompt(AgentIntegrationKind, UUID?, manual: Bool)

    var title: String {
      switch self {
      case .configuration: "Copy configuration"
      case .command, .terminal: "Copy command"
      case .terminalExample, .exampleCommand: "Copy example"
      case .exampleArguments: "Copy example arguments"
      case .exampleConfiguration: "Copy example JSON"
      case .arguments: "Copy arguments"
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
