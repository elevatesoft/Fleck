#if os(macOS)
  import SwiftUI

  struct SettingsNumericValue: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var percent = false
    var wholePercent = false
    var toolbarChrome: NotesSolidChrome? = nil

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.fleckThemeSnapshot) private var theme
    @FocusState private var isFocused: Bool
    @State private var draft = ""
    @State private var toolbarDraft: String?
    @State private var isEditing = false
    @State private var isInvalid = false

    var body: some View {
      Group {
        if let toolbarChrome {
          toolbarField(toolbarChrome)
        } else {
          editableValue
        }
      }
      .font(uiFont.font(size: SettingsPaperStyle.scaled(12, for: typeSize)).monospacedDigit())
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
                  .onExitCommand { cancel() }
                  .onChange(of: isFocused) { _, focused in if !focused { cancel() } }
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
        } else {
          Button {
            draft = number(value)
            isEditing = true
          } label: {
            HStack(spacing: 0) {
              Spacer(minLength: 0)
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
      .frame(width: uiFont.pointSize(SettingsPaperStyle.scaled(percent ? 50 : 68, for: typeSize)))
      .frame(minHeight: 22)
    }

    private var suffixText: some View {
      Text(percent ? "%" : " pt")
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }

    private func toolbarField(_ chrome: NotesSolidChrome) -> some View {
      let shape = RoundedRectangle(cornerRadius: 5)
      return TextField(label, text: Binding(
        get: { toolbarDraft ?? number(value) },
        set: { toolbarDraft = $0; isInvalid = false }
      ))
      .textFieldStyle(.plain)
      .fleckEditableTextPointer()
      .focused($isFocused)
      .focusEffectDisabled()
      .multilineTextAlignment(.center)
      .padding(.horizontal, 3)
      .frame(width: uiFont.pointSize(SettingsPaperStyle.scaled(40, for: typeSize)))
      .frame(minHeight: 28)
      .background(chrome.toolbarField, in: shape)
      .overlay {
        shape.strokeBorder(isInvalid ? theme.color(.error)
          : isFocused ? theme.color(.focusRing) : chrome.toolbarOutline)
          .allowsHitTesting(false)
      }
      .help(allowedRange)
      .accessibilityHint(isInvalid ? allowedRange : "Press Return to apply or Escape to cancel.")
      .onSubmit { commitToolbarDraft() }
      .onChange(of: isFocused) { _, focused in
        if !focused {
          commitToolbarDraft()
          toolbarDraft = nil
          isInvalid = false
        }
      }
      .onExitCommand { if isFocused { cancelToolbarDraft() } }
      .onKeyPress(.escape) {
        guard isFocused else { return .ignored }
        cancelToolbarDraft()
        return .handled
      }
    }

    private func commitToolbarDraft() {
      guard let toolbarDraft else { return }
      guard let next = Self.parse(toolbarDraft, range: range, percent: percent) else {
        isInvalid = true
        return
      }
      value = next
      self.toolbarDraft = nil
      isInvalid = false
    }

    private func cancelToolbarDraft() {
      toolbarDraft = nil
      isInvalid = false
      isFocused = false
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
      guard let next = Self.parse(draft, range: range, percent: percent) else {
        isInvalid = true
        return
      }
      value = next
      cancel()
    }

    static func parse(
      _ input: String, range: ClosedRange<Double>, percent: Bool, locale: Locale = .current
    ) -> Double? {
      let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
      let parts = text.components(separatedBy: locale.decimalSeparator ?? ".")
      guard (1...2).contains(parts.count),
        parts.contains(where: { !$0.isEmpty }),
        parts.allSatisfy({ $0.unicodeScalars.allSatisfy(CharacterSet.decimalDigits.contains) }),
        let displayed = try? Double(text, format: .number.locale(locale)),
        displayed.isFinite
      else { return nil }
      let value = displayed / (percent ? 100 : 1)
      return range.contains(value) ? value : nil
    }

    private func cancel() {
      isEditing = false
      isInvalid = false
    }
  }
#endif
