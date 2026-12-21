#if os(macOS)
  import AppKit
  import FleckCore
  import SwiftUI

  struct ShortcutChord: Equatable {
    let key: String
    let modifiers: [String]
  }

  enum ShortcutCaptureGate {
    private static let state = State()

    static var isActive: Bool { state.isActive }

    static func begin() -> UUID { state.begin() }

    static func end(_ owner: UUID) {
      state.end(owner)
    }

    static func owns(_ owner: UUID) -> Bool {
      state.owns(owner)
    }

    static func markConsumed(_ event: NSEvent, owner: UUID) {
      state.markConsumed(event, owner: owner)
    }

    static func wasConsumed(_ event: NSEvent) -> Bool {
      state.wasConsumed(event)
    }

    private final class State: @unchecked Sendable {
      private let lock = NSLock()
      private var owner: UUID?
      private var consumedEventID: ObjectIdentifier?

      var isActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return owner != nil
      }

      func begin() -> UUID {
        let newOwner = UUID()
        lock.lock()
        owner = newOwner
        consumedEventID = nil
        lock.unlock()
        return newOwner
      }

      func end(_ owner: UUID) {
        lock.lock()
        if self.owner == owner {
          self.owner = nil
        }
        lock.unlock()
      }

      func owns(_ owner: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return self.owner == owner
      }

      func markConsumed(_ event: NSEvent, owner: UUID) {
        lock.lock()
        guard self.owner == owner else {
          lock.unlock()
          return
        }
        consumedEventID = ObjectIdentifier(event)
        lock.unlock()

        let eventID = ObjectIdentifier(event)
        DispatchQueue.main.async { [weak self] in
          self?.clearConsumed(eventID)
        }
      }

      func wasConsumed(_ event: NSEvent) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return consumedEventID == ObjectIdentifier(event)
      }

      private func clearConsumed(_ eventID: ObjectIdentifier) {
        lock.lock()
        if consumedEventID == eventID {
          consumedEventID = nil
        }
        lock.unlock()
      }
    }
  }

  enum ShortcutEventNormalizer {
    private static let specialKeys: [UInt16: (key: String, display: String)] = [
      48: ("tab", "⇥"),
      51: ("backspace", "⌫"),
      117: ("forwarddelete", "⌦"),
      53: ("escape", "Esc"),
      36: ("return", "Return"),
      76: ("enter", "Enter"),
      49: ("space", "Space"),
      123: ("left", "←"),
      124: ("right", "→"),
      126: ("up", "↑"),
      125: ("down", "↓"),
      115: ("home", "Home"),
      119: ("end", "End"),
      116: ("pageup", "Page Up"),
      121: ("pagedown", "Page Down"),
    ]

    private static let functionKeys: [UInt16: String] = [
      122: "f1",
      120: "f2",
      99: "f3",
      118: "f4",
      96: "f5",
      97: "f6",
      98: "f7",
      100: "f8",
      101: "f9",
      109: "f10",
      103: "f11",
      111: "f12",
      105: "f13",
      107: "f14",
      113: "f15",
      106: "f16",
      64: "f17",
      79: "f18",
      80: "f19",
      90: "f20",
    ]

    static func chord(for event: NSEvent) -> ShortcutChord? {
      guard let key = key(for: event) else { return nil }
      let modifiers = Shortcut.normalizedModifiers([
        event.modifierFlags.contains(.command) ? "command" : nil,
        event.modifierFlags.contains(.shift) ? "shift" : nil,
        event.modifierFlags.contains(.control) ? "control" : nil,
        event.modifierFlags.contains(.option) ? "option" : nil,
      ].compactMap { $0 })
      return ShortcutChord(key: key, modifiers: modifiers)
    }

    static func displayLabel(for shortcut: Shortcut?, paperStyle: Bool = false) -> String {
      guard let shortcut, let key = shortcut.key else { return "Not set" }
      let order = paperStyle
        ? ["command", "control", "option", "shift"].filter { shortcut.modifiers.contains($0) }
        : Shortcut.normalizedModifiers(shortcut.modifiers)
      let modifiers = order.map { modifier in
        switch modifier {
        case "command": "⌘"
        case "shift": "⇧"
        case "control": "⌃"
        case "option": "⌥"
        default: modifier.uppercased()
        }
      }
      let displayKey = specialKeys.first { $0.value.key == key }?.value.display
        ?? functionKeys.first { $0.value == key }?.value.uppercased()
        ?? key.uppercased()
      let keyLabel = paperStyle && key == "tab" ? "Tab" : displayKey
      return (modifiers + [keyLabel]).joined(separator: paperStyle ? " " : "")
    }

    private static func key(for event: NSEvent) -> String? {
      if let special = specialKeys[event.keyCode] {
        return special.key
      }
      if let functionKey = functionKeys[event.keyCode] {
        return functionKey
      }
      let key = event.charactersIgnoringModifiers?
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .lowercased() ?? ""
      return key.isEmpty ? nil : key
    }
  }

  struct ShortcutSettingsButtonAppearance: ViewModifier {
    enum Kind {
      case recorder
      case management
    }

    let kind: Kind
    let isRecording: Bool
    let action: () -> Void
    @FocusState private var isFocused: Bool
    @State private var isHovered = false

    init(kind: Kind, isRecording: Bool = false, action: @escaping () -> Void) {
      self.kind = kind
      self.isRecording = isRecording
      self.action = action
    }

    func body(content: Content) -> some View {
      content
        .buttonStyle(Style(kind: kind, isFocused: isFocused, isRecording: isRecording, isHovered: isHovered))
        .focusable(interactions: .edit)
        .focused($isFocused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.space, .return], phases: .down) { press in
          guard !isRecording,
            press.modifiers.intersection([.command, .option, .control, .shift]).isEmpty
          else { return .ignored }
          action()
          return .handled
        }
        .onHover { isHovered = $0 }
    }

    private struct Style: ButtonStyle {
      @Environment(\.fleckThemeSnapshot) private var theme
      @Environment(\.fleckUIFont) private var uiFont
      @Environment(\.dynamicTypeSize) private var typeSize
      @Environment(\.colorSchemeContrast) private var contrast
      let kind: Kind
      let isFocused: Bool
      let isRecording: Bool
      let isHovered: Bool

      func makeBody(configuration: Configuration) -> some View {
        let isRecorder = kind == .recorder
        let highContrast = theme.increasedContrast || contrast == .increased
        let shape = RoundedRectangle(cornerRadius: 5)
        let isLight = theme.appearance == .light
        let fill = isLight ? theme.color(.raised)
          : Color(nsColor: NSColor(hex: isRecorder ? "#343434" : "#3A3A3A")!)
        let edge = isLight ? theme.color(.border)
          : Color(nsColor: NSColor(hex: isRecorder ? "#575757" : "#505050")!)
        let ink = isLight ? theme.color(.textPrimary) : Color(nsColor: NSColor(hex: "#ECECEA")!)
        let feedback = isLight ? theme.color(.textPrimary) : Color.white
        return configuration.label
          .font(uiFont.font(size: SettingsPaperStyle.scaled(12, for: typeSize)))
          .foregroundStyle(ink)
          .padding(.horizontal, 10)
          .padding(.vertical, 4)
          .frame(width: isRecorder ? SettingsPaperStyle.scaled(122, for: typeSize) : nil)
          .frame(minWidth: isRecorder ? nil : 67, minHeight: isRecorder ? 28 : 27)
          .background {
            shape
              .fill(fill)
              .overlay {
                if isHovered || configuration.isPressed {
                  shape.fill(feedback.opacity(configuration.isPressed ? 0.12 : 0.06))
                }
              }
          }
          .overlay {
            shape.strokeBorder(
              isFocused ? (isLight ? theme.color(.focusRing) : Color.white.opacity(0.75))
                : isRecording ? feedback.opacity(0.48)
                : highContrast ? theme.color(.border) : edge,
              lineWidth: isFocused || highContrast ? 2 : 1
            )
            .allowsHitTesting(false)
            .accessibilityHidden(true)
          }
          .contentShape(shape)
          .background {
            #if DEBUG
              if isFocused {
                SettingsSearchProbe(identifier: "settings-shortcut-focused")
              }
            #endif
          }
      }
    }
  }

  struct ShortcutRecorder: View {
    let action: Shortcut.Action
    let shortcut: Shortcut?
    let isRecording: Bool
    let onBegin: () -> Void
    let onCapture: (ShortcutChord) -> Void
    let onCancel: () -> Void
    var usesPaperStyle = false

    var body: some View {
      let label = isRecording
        ? "Press shortcut…"
        : ShortcutEventNormalizer.displayLabel(for: shortcut, paperStyle: usesPaperStyle)
      let button = Button(action: onBegin) {
        if usesPaperStyle {
          Text(label)
        } else {
          Text(label)
            .frame(minWidth: 112, alignment: .center)
        }
      }
      .accessibilityLabel("Record shortcut for \(action.title)")
      .accessibilityValue(
        isRecording
          ? "Press shortcut"
          : ShortcutEventNormalizer.displayLabel(for: shortcut)
      )

      return ZStack {
        if usesPaperStyle {
          button.modifier(ShortcutSettingsButtonAppearance(kind: .recorder,
            isRecording: isRecording, action: onBegin))
        } else {
          button.buttonStyle(.bordered)
        }

        if isRecording {
          CaptureBridge(onCapture: onCapture, onCancel: onCancel)
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
        }
      }
    }

    struct CaptureBridge: NSViewRepresentable {
      let onCapture: (ShortcutChord) -> Void
      let onCancel: () -> Void

      func makeCoordinator() -> Coordinator {
        Coordinator(onCapture: onCapture, onCancel: onCancel)
      }

      func makeNSView(context: Context) -> NSView {
        context.coordinator.start()
        return NSView(frame: .zero)
      }

      func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.onCapture = onCapture
        context.coordinator.onCancel = onCancel
        context.coordinator.start()
      }

      static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        coordinator.stop()
      }

      // NSViewRepresentable callbacks, NSEvent local-monitor callbacks, and NotificationCenter observers (queue: .main) are main-thread confined.
      final class Coordinator: @unchecked Sendable {
        var onCapture: (ShortcutChord) -> Void
        var onCancel: () -> Void
        private let notificationCenter: NotificationCenter
        private var monitor: Any?
        private var captureOwner: UUID?
        private var lifecycleObservers: [NSObjectProtocol] = []

        var isMonitoring: Bool { monitor != nil }
        var lifecycleObserverCount: Int { lifecycleObservers.count }

        init(
          onCapture: @escaping (ShortcutChord) -> Void,
          onCancel: @escaping () -> Void,
          notificationCenter: NotificationCenter = .default
        ) {
          self.onCapture = onCapture
          self.onCancel = onCancel
          self.notificationCenter = notificationCenter
        }

        func start() {
          guard monitor == nil else { return }
          let owner = ShortcutCaptureGate.begin()
          captureOwner = owner
          lifecycleObservers = [
            notificationCenter.addObserver(
              forName: NSApplication.didResignActiveNotification,
              object: nil,
              queue: .main
            ) { [weak self] _ in
              self?.cancel()
            },
            notificationCenter.addObserver(
              forName: NSWindow.didResignKeyNotification,
              object: nil,
              queue: .main
            ) { [weak self] _ in
              self?.cancel()
            },
          ]
          monitor = NSEvent.addLocalMonitorForEvents(
            matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
          ) { [weak self] event in
            self?.handle(event) ?? event
          }
        }

        func stop() {
          if let monitor {
            NSEvent.removeMonitor(monitor)
          }
          monitor = nil
          for observer in lifecycleObservers {
            notificationCenter.removeObserver(observer)
          }
          lifecycleObservers.removeAll()
          if let captureOwner {
            ShortcutCaptureGate.end(captureOwner)
          }
          captureOwner = nil
        }

        func cancel() {
          guard isMonitoring else { return }
          let shouldNotify = captureOwner.map(ShortcutCaptureGate.owns) ?? false
          stop()
          if shouldNotify {
            onCancel()
          }
        }

        @discardableResult
        func handle(_ event: NSEvent) -> NSEvent? {
          guard isMonitoring else { return event }
          guard let captureOwner, ShortcutCaptureGate.owns(captureOwner) else {
            stop()
            return event
          }
          switch event.type {
          case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            cancel()
            return event
          case .keyDown:
            guard !event.isARepeat else { return nil }
            guard let chord = ShortcutEventNormalizer.chord(for: event) else { return nil }
            ShortcutCaptureGate.markConsumed(event, owner: captureOwner)
            stop()
            onCapture(chord)
            return nil
          default:
            return event
          }
        }

        deinit {
          stop()
        }
      }
    }
  }
#endif
