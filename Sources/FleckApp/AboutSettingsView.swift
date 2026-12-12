#if os(macOS)
  import AppKit
  import FleckCore
  import SwiftUI

  @MainActor
  struct AboutSettingsView: View {
    let identity: BuildIdentity
    @ObservedObject private var updateController: AppUpdateController
    @Environment(\.settingsSearchRequest) private var searchRequest
    @Environment(\.fleckChromeAppearance) private var chromeAppearance
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.openWindow) private var openWindow
    @ScaledMetric(relativeTo: .body) private var titleSize = 13
    @ScaledMetric(relativeTo: .callout) private var detailSize = 12
    @State private var copyConfirmation: String?
    @State private var isMetadataExpanded = false
    @State private var reviewOwner = UUID()
    @State private var review: AppUpdateInformation?
    @State private var whatsNew: BundledReleaseNotes?

    init(
      identity: BuildIdentity = .current(),
      updateController: AppUpdateController? = nil
    ) {
      self.identity = identity
      self.updateController = updateController ?? AppUpdateController()
    }

    private var darkSolid: Bool {
      SettingsPaperStyle.applies(theme: theme, chromeAppearance: chromeAppearance)
    }

    var body: some View {
      VStack(alignment: .leading, spacing: darkSolid ? 18 : 12) {
        paneRows("Build information") {
          buildInformation
        }
        paneRows("Updates") {
          updateRow
        }

        if case .unavailable = updateController.state {
          EmptyView()
        } else {
          Text("Checking for updates doesn’t authorize an installation.")
            .font(uiFont.font(size: detailSize))
            .foregroundStyle(darkSolid ? AnyShapeStyle(SettingsPaperStyle.secondary(theme))
              : AnyShapeStyle(.secondary))
            .frame(minHeight: darkSolid ? 17 : nil, alignment: .leading)
            .fixedSize(horizontal: false, vertical: darkSolid)
        }

        paneRows("Contact") {
          preferenceRow("Help with Fleck", detail: "Ask a setup question or report a problem.") {
            contactLink("Contact Support", destination: Self.supportURL, id: "settings-contact-support")
          }
          buildRowSeparator
          preferenceRow("Product feedback", detail: "Share an idea or tell us what could work better.") {
            contactLink("Send Feedback", destination: Self.feedbackURL, id: "settings-send-feedback")
          }
        }

        metadata
        copyActions
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .sheet(item: $review, onDismiss: { updateController.endReview(owner: reviewOwner, install: false) }) { update in
        AppUpdateReviewSheet(update: update) { install in
          updateController.endReview(owner: reviewOwner, install: install)
          review = nil
        }
      }
      .sheet(item: $whatsNew) { notes in
        AppWhatsNewSheet(
          notes: notes,
          onShowChangelog: {
            whatsNew = nil
            openWindow(id: FleckChangelogWindow.identifier)
          },
          onDone: { whatsNew = nil }
        )
      }
      .onChange(of: updateController.state) { _, state in
        if case .available = state { return }
        review = nil
      }
      .onDisappear { updateController.endReview(owner: reviewOwner, install: false) }
      .onChange(of: searchRequest?.id, initial: true) { _, _ in
        if searchRequest?.anchor == .aboutMetadata {
          isMetadataExpanded = true
        }
      }
    }

    static let supportURL = URL(string: "mailto:support@tryfleck.app")!
    static let feedbackURL = URL(string: "mailto:feedback@tryfleck.app")!

    @ViewBuilder
    private func contactLink(_ title: String, destination: URL, id: String) -> some View {
      let link = Link(title, destination: destination)
        .accessibilityHint("Opens a new message in your email app")
        .accessibilityIdentifier(id)
      if darkSolid { link.buttonStyle(AboutPaperButtonStyle()) }
      else { link }
    }

    @ViewBuilder
    private func paneRows<Content: View>(
      _ title: String,
      @ViewBuilder content: () -> Content
    ) -> some View {
      if darkSolid {
        VStack(alignment: .leading, spacing: 9) {
          Text(title)
            .font(uiFont.font(size: detailSize, weight: increasedContrast ? .semibold : .medium))
            .foregroundStyle(SettingsPaperStyle.section(theme))
            .frame(minHeight: 17)
          VStack(alignment: .leading, spacing: 0, content: content)
            .padding(1)
            .settingsPaperCard()
        }
      } else {
        VStack(alignment: .leading, spacing: 12, content: content)
      }
    }

    @ViewBuilder
    private func preferenceRow<Accessory: View>(
      _ title: String,
      detail: String,
      detailColor: Color? = nil,
      minHeight: CGFloat = 56,
      @ViewBuilder accessory: () -> Accessory
    ) -> some View {
      if darkSolid {
        AboutPaperRow(
          title: title, detail: detail, detailColor: detailColor ?? SettingsPaperStyle.secondary(theme), minHeight: minHeight,
          accessory: accessory()
        )
      } else {
        SettingsPreferenceRow(title, detail: detail, accessory: accessory)
      }
    }

    @ViewBuilder
    private var buildInformation: some View {
      if identity.isPackaged {
        preferenceRow(
          "Product version",
          detail: darkSolid ? "Version of the running Fleck build." : "The version of this Fleck build."
        ) {
          AboutSelectableText(
            text: identity.productVersion ?? "Unavailable", label: "Product version"
          )
        }
        .settingsSearchAnchor(.aboutProductVersion, request: searchRequest)
        buildRowSeparator
        preferenceRow(
          "Build",
          detail: identity.readableBuildDate ?? identity.buildDate ?? "Date unavailable"
        ) {
          AboutSelectableText(text: "#\(identity.buildNumber ?? "Unavailable")", label: "Build")
            .monospacedDigit()
        }
        .settingsSearchAnchor(.aboutBuild, request: searchRequest)
        buildRowSeparator
        preferenceRow(
          "Source",
          detail: darkSolid
            ? "Exact revision captured before packaging."
            : "Exact source revision captured before packaging."
        ) {
          AboutSelectableText(text: identity.shortSourceCommit ?? "Unavailable", label: "Source")
            .font(uiFont.font(size: titleSize))
        }
        .settingsSearchAnchor(.aboutSource, request: searchRequest)
        buildRowSeparator
        preferenceRow(
          "Candidate status",
          detail: "Packaging identity is separate from acceptance."
        ) {
          let value = AboutSelectableText(
            text: identity.candidateStatus ?? "Unavailable", label: "Candidate status"
          )
          if darkSolid {
            value
              .font(uiFont.font(size: detailSize))
              .foregroundStyle(SettingsPaperStyle.color(AboutPaperStyle.ink("#BCC0C3"), fallback: .textSecondary, theme: theme))
          } else {
            value.multilineTextAlignment(.trailing)
          }
        }
        .settingsSearchAnchor(.aboutCandidateStatus, request: searchRequest)
      } else {
        preferenceRow(
          "Build",
          detail: "This build has no packaged version information."
        ) {
          AboutSelectableText(text: "Unpackaged development build", label: "Build")
            .foregroundStyle(.secondary)
        }
        .settingsSearchAnchor(.aboutBuild, request: searchRequest)
      }
    }

    @ViewBuilder
    private var buildRowSeparator: some View {
      if darkSolid {
        Rectangle()
          .fill(SettingsPaperStyle.seam(theme))
          .frame(height: 1)
          .allowsHitTesting(false)
          .accessibilityHidden(true)
      }
    }

    @ViewBuilder
    private var updateRow: some View {
      preferenceRow(
        "Software update",
        detail: darkSolid ? paperUpdateDetail : updateController.statusText,
        detailColor: paperUpdateDetailColor,
        minHeight: 62
      ) {
        if darkSolid {
          checkForUpdates.buttonStyle(AboutPaperButtonStyle())
        } else {
          checkForUpdates
        }
      }
      if let notes = updateController.installedNotes {
        buildRowSeparator
        preferenceRow("What’s New", detail: "See what changed in the installed version.") {
          let button = Button("Read What’s New") { whatsNew = notes }
            .accessibilityIdentifier("settings-about-whats-new")
          if darkSolid { button.buttonStyle(AboutPaperButtonStyle()) }
          else { button }
        }
      }
      buildRowSeparator
      preferenceRow("Changelog", detail: "Browse release notes for every Fleck version.") {
        let button = Button("Open Changelog") {
          openWindow(id: FleckChangelogWindow.identifier)
        }
        .accessibilityIdentifier("settings-about-changelog")
        if darkSolid { button.buttonStyle(AboutPaperButtonStyle()) }
        else { button }
      }
    }

    private var checkForUpdates: some View {
      Button(paperUpdateAction) {
        switch updateController.state {
        case .available: review = updateController.beginReview(owner: reviewOwner)
        case .ready: updateController.installAndRelaunch()
        default: updateController.checkForUpdates()
        }
      }
      .disabled(!updateController.canCheckForUpdates && !updateController.canReview
        && updateController.state != .ready)
      .accessibilityIdentifier("settings-about-check-for-updates")
    }

    private var paperUpdateAction: String {
      switch updateController.state {
      case .checking: "Checking…"
      case .available: "Review Update"
      case .downloading: "Downloading…"
      case .verifying: "Verifying…"
      case .ready: "Install and Relaunch"
      case .installing: "Installing…"
      case .current, .completed, .error, .invalidInstallLocation, .verificationFailure, .cancelled: "Check Again"
      case .unavailable, .idle: "Check for Updates…"
      }
    }

    private var paperUpdateDetail: String {
      switch updateController.state {
      case .error where updateController.canCheckForUpdates: "Couldn’t complete the update. Try again."
      default: updateController.statusText
      }
    }

    private var paperUpdateDetailColor: Color {
      switch updateController.state {
      case .current: SettingsPaperStyle.secondary(theme)
      case .error, .invalidInstallLocation, .verificationFailure: theme.color(.error)
      default: SettingsPaperStyle.secondary(theme)
      }
    }

    private var increasedContrast: Bool {
      theme.increasedContrast || contrast == .increased
    }

    @ViewBuilder
    private var metadata: some View {
      Group {
        if darkSolid {
          metadataDisclosure.disclosureGroupStyle(AboutPaperDisclosureStyle())
        } else {
          metadataDisclosure.disclosureGroupStyle(SettingsDisclosureGroupStyle())
        }
      }
      .settingsSearchAnchor(.aboutMetadata, request: searchRequest)
    }

    private var metadataDisclosure: some View {
      DisclosureGroup("Full build metadata", isExpanded: $isMetadataExpanded) {
        Group {
          let metadata = identity.copyText
          if darkSolid {
            let shape = RoundedRectangle(cornerRadius: 6)
            AboutSelectableText(text: metadata, label: "Full build metadata",
              styledText: AboutPaperStyle.metadataText(metadata, theme: theme))
              .font(uiFont.font(size: detailSize))
              .foregroundStyle(AboutPaperStyle.text(theme))
              .lineSpacing(2)
              .fixedSize(horizontal: false, vertical: true)
              .padding(.horizontal, 10)
              .padding(.vertical, 8)
              .frame(maxWidth: .infinity, alignment: .leading)
              .padding(1)
              .background(SettingsPaperStyle.group(theme), in: shape)
              .overlay {
                shape.strokeBorder(increasedContrast
                  ? theme.color(.border) : SettingsPaperStyle.groupEdge(theme))
                  .allowsHitTesting(false)
                  .accessibilityHidden(true)
              }
          } else {
            AboutSelectableText(text: metadata, label: "Full build metadata")
              .font(uiFont.font(size: detailSize))
              .foregroundStyle(.secondary)
              .padding(.top, 6)
          }
        }
        .accessibilityIdentifier("settings-about-metadata-content")
        .background(SettingsSearchProbe(identifier: "settings-about-metadata-content"))
      }
    }

    private var copyActions: some View {
      HStack(spacing: darkSolid ? 12 : 10) {
        if darkSolid {
          copyButton
            .labelStyle(.titleOnly)
            .buttonStyle(AboutPaperButtonStyle())
        } else {
          copyButton
        }

        if darkSolid {
          Text(copyConfirmation == nil ? "⌘ ⇧ C" : "Copied")
            .font(uiFont.font(size: detailSize))
            .foregroundStyle(theme.color(copyConfirmation == nil ? .caption : .success))
            .accessibilityLabel(copyConfirmation ?? "Command Shift C")
        } else if let copyConfirmation {
          Label(copyConfirmation, systemImage: "checkmark.circle.fill")
            .font(.caption)
            .foregroundStyle(.secondary)
            .accessibilityLabel(copyConfirmation)
        }
      }
    }

    private var copyButton: some View {
      Button("Copy Build Info", systemImage: "doc.on.doc") {
        copyBuildInfo()
      }
      .keyboardShortcut("c", modifiers: [.command, .shift])
      .accessibilityLabel("Copy build information")
      .accessibilityHint("Copies complete build metadata without local paths or personal data")
      .settingsSearchAnchor(.aboutCopyBuildInfo, request: searchRequest)
    }

    private func copyBuildInfo() {
      NSPasteboard.general.clearContents()
      copyConfirmation = NSPasteboard.general.setString(identity.copyText, forType: .string)
        ? "Build info copied" : nil
    }
  }

  private enum AboutPaperStyle {
    static func text(_ theme: FleckThemeSnapshot) -> Color {
      SettingsPaperStyle.color(ink("#ECECEA"), fallback: .textPrimary, theme: theme)
    }

    static func metadataText(_ metadata: String, theme: FleckThemeSnapshot) -> AttributedString {
      var text = AttributedString()
      for (index, line) in metadata.components(separatedBy: "\n").enumerated() {
        if index > 0 {
          text += AttributedString("\n")
        }
        guard let separator = line.range(of: ": ") else {
          text += AttributedString(line)
          continue
        }
        var label = AttributedString(String(line[..<separator.upperBound]))
        label.swiftUI.foregroundColor = SettingsPaperStyle.secondary(theme)
        text += label
        text += AttributedString(String(line[separator.upperBound...]))
      }
      return text
    }

    static func ink(_ hex: String) -> Color {
      Color(nsColor: NSColor(hex: hex)!)
    }
  }

  private struct AboutPaperRow<Accessory: View>: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var titleSize = 13
    @ScaledMetric(relativeTo: .callout) private var detailSize = 12
    let title: String
    let detail: String
    let detailColor: Color
    let minHeight: CGFloat
    let accessory: Accessory

    var body: some View {
      let layout = typeSize.isAccessibilitySize
        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
        : AnyLayout(HStackLayout(alignment: .center, spacing: 18))
      layout {
        VStack(alignment: .leading, spacing: 2) {
          Text(title)
            .font(uiFont.font(size: titleSize))
            .frame(minHeight: 18)
            .background(SettingsSearchProbe(identifier: "settings-about-title-\(title)"))
          Text(detail)
            .font(uiFont.font(size: detailSize))
            .foregroundStyle(detailColor)
            .frame(minHeight: 17, alignment: .leading)
            .background(SettingsSearchProbe(identifier: "settings-about-detail-\(title)"))
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)

        accessory
          .font(uiFont.font(size: titleSize))
          .multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing)
          .fixedSize(horizontal: false, vertical: true)
      }
      .foregroundStyle(AboutPaperStyle.text(theme))
      .padding(.horizontal, 16)
      .padding(.vertical, 11)
      .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
    }
  }

  private struct AboutPaperButtonStyle: ButtonStyle {
    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var isFocused
    @ScaledMetric(relativeTo: .callout) private var detailSize = 12

    func makeBody(configuration: Configuration) -> some View {
      let shape = RoundedRectangle(cornerRadius: 5)
      let increasedContrast = theme.increasedContrast || contrast == .increased
      let border = increasedContrast
        ? theme.color(.border) : SettingsPaperStyle.color(AboutPaperStyle.ink("#505050"), fallback: .border, theme: theme)
      configuration.label
        .font(uiFont.font(size: detailSize, weight: .regular))
        .foregroundStyle(AboutPaperStyle.text(theme))
        .multilineTextAlignment(.center)
        .padding(.horizontal, 11)
        .padding(.vertical, 3)
        .frame(minHeight: 27)
        .background(SettingsPaperStyle.color(AboutPaperStyle.ink(configuration.isPressed ? "#313131" : "#3A3A3A"), fallback: configuration.isPressed ? .hoverFill : .raised, theme: theme), in: shape)
        .overlay {
          shape.strokeBorder(isFocused ? SettingsPaperStyle.focus(theme) : border)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .opacity(isEnabled ? 1 : 0.65)
    }
  }

  private struct AboutPaperDisclosureStyle: DisclosureGroupStyle {
    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.colorSchemeContrast) private var contrast
    @ScaledMetric(relativeTo: .body) private var titleSize = 13

    func makeBody(configuration: Configuration) -> some View {
      VStack(alignment: .leading, spacing: 6) {
        Button {
          configuration.isExpanded.toggle()
        } label: {
          HStack(spacing: 8) {
            Image(systemName: configuration.isExpanded ? "chevron.down" : "chevron.right")
              .font(.system(size: 9, weight: .semibold))
              .foregroundStyle(SettingsPaperStyle.glyph(theme))
              .frame(width: 12)
              .accessibilityHidden(true)
            configuration.label
              .font(uiFont.font(size: titleSize, weight:
                theme.increasedContrast || contrast == .increased ? .medium : .regular))
              .foregroundStyle(SettingsPaperStyle.section(theme))
          }
          .frame(maxWidth: .infinity, minHeight: configuration.isExpanded ? 18 : 32, alignment: .leading)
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

  private struct AboutSelectableText: View {
    let text: String
    let label: String
    var styledText: AttributedString? = nil

    var body: some View {
      (styledText.map { Text($0) } ?? Text(text))
        .textSelection(.enabled)
        .accessibilityRepresentation {
          Text(text)
            .textSelection(.disabled)
            .accessibilityLabel(label)
            .accessibilityValue(text)
        }
    }
  }
#endif
