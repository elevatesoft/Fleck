#if os(macOS)
  import AppKit
  import SwiftUI

  struct SettingsNumericValue: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var percent = false
    var wholePercent = false
    var hugsContent = false

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.isEnabled) private var isEnabled
    @FocusState private var isFocused: Bool
    @State private var draft = ""
    @State private var isEditing = false
    @State private var isInvalid = false

    var body: some View {
      sizedValue
        .font(uiFont.font(size: SettingsPaperStyle.scaled(12, for: typeSize)).monospacedDigit())
        .opacity(isEnabled ? 1 : 0.45)
        .background(NumericFieldOutsideClickMonitor(isActive: isEditing) {
          finishEditing(commit: true)
        })
    }

    @ViewBuilder
    private var sizedValue: some View {
      if hugsContent {
        editableValue.frame(minHeight: 22)
      } else {
        editableValue
          .frame(width: uiFont.pointSize(SettingsPaperStyle.scaled(percent ? 50 : 68, for: typeSize)))
          .frame(minHeight: 22)
      }
    }

    private var editableValue: some View {
      Group {
        if isEditing {
          HStack(spacing: 0) {
            Spacer(minLength: 0)
            Text(draft.isEmpty ? "0" : draft)
              .padding(.horizontal, 1)
              .hidden()
              .overlay(alignment: .trailing) {
                TextField(label, text: $draft)
                  .textFieldStyle(.plain)
                  .fleckEditableTextPointer()
                  .focused($isFocused)
                  .focusEffectDisabled()
                  .onAppear { isFocused = true }
                  .onSubmit { submit() }
                  .onExitCommand { finishEditing(commit: false) }
                  .onChange(of: isFocused) { _, focused in
                    if !focused { finishEditing(commit: true) }
                  }
                  .onChange(of: draft) { isInvalid = false }
                  .multilineTextAlignment(.trailing)
                  .foregroundStyle(isInvalid ? Color.red : Color.primary)
                  .accessibilityHint(
                    isInvalid ? allowedRange : "Press Return to apply or Escape to cancel.")
                  .help(allowedRange)
              }
              .fixedSize()
            suffixText
          }
          .frame(minWidth: hugsContent ? displayWidth : nil)
        } else {
          Button {
            draft = number(value)
            isEditing = true
          } label: {
            HStack(spacing: 0) {
              if !hugsContent { Spacer(minLength: 0) }
              Text(number(value))
              suffixText
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityLabel(label)
          .accessibilityValue(number(value) + (percent ? "%" : " points"))
          .accessibilityHint("Edit the value.")
        }
      }
    }

    private var displayWidth: CGFloat {
      let suffix = percent ? "%" : " pt"
      return uiFont.textMetrics(
        number(value) + suffix, size: SettingsPaperStyle.scaled(12, for: typeSize)
      ).width + 2
    }

    private var suffixText: some View {
      Text(percent ? "%" : " pt")
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }

    private var allowedRange: String {
      "Enter a value from \(number(range.lowerBound)) to \(number(range.upperBound))."
    }

    private func number(_ value: Double) -> String {
      let displayed = value * (percent ? 100 : 1)
      if wholePercent {
        return displayed.rounded().formatted(.number.grouping(.never).precision(.fractionLength(0)))
      }
      return displayed.formatted(.number.grouping(.never).precision(.fractionLength(0...2)))
    }

    private func submit() {
      guard Self.parse(draft, range: range, percent: percent) != nil else {
        isInvalid = true
        return
      }
      finishEditing(commit: true)
    }

    private func finishEditing(commit: Bool) {
      guard isEditing else { return }
      if commit, let next = Self.parse(draft, range: range, percent: percent) {
        value = next
      }
      isEditing = false
      isInvalid = false
      isFocused = false
    }

    static func parse(
      _ input: String, range: ClosedRange<Double>, percent: Bool, locale: Locale = .current
    ) -> Double? {
      let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
      let parts = text.components(separatedBy: locale.decimalSeparator ?? ".")
      guard (1...2).contains(parts.count),
        parts.contains(where: { !$0.isEmpty }),
        parts.allSatisfy({ $0.unicodeScalars.allSatisfy({ CharacterSet.decimalDigits.contains($0) }) }),
        let displayed = try? Double(text, format: .number.locale(locale)),
        displayed.isFinite
      else { return nil }
      let value = displayed / (percent ? 100 : 1)
      return range.contains(value) ? value : nil
    }
  }

  @MainActor
  private struct NumericFieldOutsideClickMonitor: NSViewRepresentable {
    let isActive: Bool
    let onOutsideClick: () -> Void

    func makeNSView(context: Context) -> MonitorView {
      let view = MonitorView()
      view.onOutsideClick = onOutsideClick
      view.isActive = isActive
      return view
    }

    func updateNSView(_ view: MonitorView, context: Context) {
      view.onOutsideClick = onOutsideClick
      view.isActive = isActive
    }

    static func dismantleNSView(_ view: MonitorView, coordinator: ()) {
      view.stop()
    }

    @MainActor
    final class MonitorView: NSView {
      var isActive = false {
        didSet { if isActive != oldValue { updateMonitor() } }
      }
      var onOutsideClick: (() -> Void)?
      private var monitor: Any?
      private var resignObserver: NSObjectProtocol?

      override func hitTest(_ point: NSPoint) -> NSView? { nil }

      override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateMonitor()
      }

      func stop() {
        if let monitor {
          NSEvent.removeMonitor(monitor)
          self.monitor = nil
        }
        if let resignObserver {
          NotificationCenter.default.removeObserver(resignObserver)
          self.resignObserver = nil
        }
      }

      private func updateMonitor() {
        guard isActive, window != nil else {
          stop()
          return
        }
        if monitor == nil {
          monitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
          ) { [weak self] event in
            MainActor.assumeIsolated {
              self?.handleMouseDown(event)
            }
            return event
          }
        }
        if resignObserver == nil, let window {
          resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: window, queue: .main
          ) { [weak self] _ in
            MainActor.assumeIsolated {
              self?.onOutsideClick?()
            }
          }
        }
      }

      private func handleMouseDown(_ event: NSEvent) {
        guard isActive, let window, event.window === window else { return }
        if convert(bounds, to: nil).contains(event.locationInWindow) { return }
        if let editor = window.firstResponder as? NSTextView, editor.isFieldEditor,
          let field = editor.delegate as? NSTextField, field.currentEditor() === editor,
          field.convert(field.bounds, to: nil).contains(event.locationInWindow)
        {
          return
        }
        onOutsideClick?()
        window.makeFirstResponder(nil)
      }
    }
  }
#endif
