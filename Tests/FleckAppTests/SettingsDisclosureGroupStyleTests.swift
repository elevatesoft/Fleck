import Foundation
import Testing

@testable import FleckApp

@Suite("Settings disclosure group style")
struct SettingsDisclosureGroupStyleTests {
  @Test func styleUsesOneFullWidthButtonAndKeepsContentOutsideIt() throws {
    let style = try source(named: "SettingsDisclosureGroupStyle.swift")

    #expect(style.contains("struct SettingsDisclosureGroupStyle: DisclosureGroupStyle"))
    #expect(style.components(separatedBy: "Button {").count - 1 == 1)
    let buttonStart = try #require(style.range(of: "        Button {"))
    let buttonEnd = try #require(
      style.range(
        of: "\n        }\n        .buttonStyle(.plain)",
        range: buttonStart.upperBound..<style.endIndex
      )
    )
    let button = style[buttonStart.lowerBound..<buttonEnd.upperBound]
    #expect(
      button.hasPrefix(
        "        Button {\n"
          + "          configuration.isExpanded.toggle()\n"
          + "        } label: {"
      ))
    #expect(
      button.contains(
        "          HStack(spacing: 8) {\n"
          + "            Image(systemName: configuration.isExpanded ? \"chevron.down\" : \"chevron.right\")"
      ))
    #expect(button.contains("configuration.label\n            Spacer(minLength: 0)"))
    #expect(
      button.contains(
        "          }\n"
          + "          .padding(.horizontal, 8)\n"
          + "          .padding(.vertical, 6)\n"
          + "          .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)\n"
          + "          .contentShape(Rectangle())"
      ))
    #expect(style.contains(".buttonStyle(.plain)"))
    #expect(style.contains(".accessibilityHidden(true)"))
    #expect(
      style.contains(
        ".accessibilityValue(configuration.isExpanded ? \"Expanded\" : \"Collapsed\")"
      ))

    let contentStart = try #require(
      style.range(
        of: "\n        if configuration.isExpanded {",
        range: buttonStart.upperBound..<style.endIndex
      )
    )
    #expect(
      !style[buttonStart.lowerBound..<contentStart.lowerBound].contains("configuration.content"))
    #expect(style[contentStart.lowerBound...].contains("configuration.content"))
    #expect(!style.contains("onTapGesture"))
    #expect(!style.contains("animation("))
    #expect(!style.contains("background("))
  }

  @Test func settingsRoutesTheSharedStyleOnceAcrossTheRemainingDisclosures() throws {
    let settings = try source(named: "SettingsView.swift")
    let agents = try source(named: "AgentSettingsView.swift")
    let agentControls = try source(named: "AgentSettingsPaperControls.swift")
    let about = try source(named: "AboutSettingsView.swift")
    let modifier = ".disclosureGroupStyle(SettingsDisclosureGroupStyle())"
    let agentModifier = ".agentPaperDisclosure(darkSolid)"

    for text in [settings, about] {
      #expect(text.components(separatedBy: modifier).count - 1 == 1)
    }
    #expect(agentControls.contains("disclosureGroupStyle(SettingsDisclosureGroupStyle())"))
    #expect(agentControls.contains("disclosureGroupStyle(AgentSettingsPaperDisclosure())"))
    #expect(!agents.contains(agentModifier))
    #expect(!agents.contains("DisclosureGroup("))

    for (text, start, end, expectedModifier) in [
      (
        settings, "        DisclosureGroup(isExpanded: $isDictationPrivacyExpanded)",
        "\n    private var dictationReadinessButton:", modifier
      ),
      (
        about, "    private var metadata: some View {",
        "\n    private var metadataDisclosure: some View {", modifier
      ),
    ] {
      let startRange = try #require(text.range(of: start))
      let endRange = try #require(
        text.range(of: end, range: startRange.upperBound..<text.endIndex)
      )
      let disclosure = text[startRange.lowerBound..<endRange.lowerBound]
      #expect(disclosure.components(separatedBy: expectedModifier).count - 1 == 1)
    }
    let vocabulary = try source(named: "VocabularySettingsPage.swift")
    for title in ["Import Vocabulary…", "Export Vocabulary Backup…", "Export Visible Entries as CSV…"] {
      #expect(vocabulary.contains("title: \"\(title)\""))
    }
    #expect(!vocabulary.contains(modifier))
    #expect(!vocabulary.contains("DisclosureGroup("))
  }

  private func source(named name: String) throws -> String {
    let sourceDirectory = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .appendingPathComponent("Sources/FleckApp")
    return try String(contentsOf: sourceDirectory.appendingPathComponent(name), encoding: .utf8)
  }
}
