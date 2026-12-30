#if os(macOS)
  import AppKit
  import FleckCore
  import SwiftUI

  struct ModelsPaint {
    let theme: FleckThemeSnapshot

    private func paint(_ dark: String, _ light: String, _ fallback: FleckThemeColor) -> Color {
      guard SettingsPaperStyle.isMonochrome(theme) else { return theme.color(fallback) }
      return Color(nsColor: NSColor(hex: theme.appearance == .dark ? dark : light)!)
    }

    var title: Color { paint("#ECECEA", "#1D1D1F", .textPrimary) }
    var body: Color { paint("#D8D8D5", "#1D1D1F", .textPrimary) }
    var heading: Color { paint("#C7C7C2", "#3C3C3A", .textPrimary) }
    var secondary: Color { paint("#B8B8B3", "#5A5A57", .textSecondary) }
    var meta: Color { paint("#A5A5A2", "#6B6B68", .caption) }
    var placeholder: Color { paint("#8E8E8A", "#6B6B68", .textSecondary) }
    var searchIcon: Color { paint("#A5A5A2", "#85857F", .textSecondary) }
    var chevron: Color { paint("#8E8E8A", "#9A9A95", .caption) }
    var link: Color { paint("#D8D8D5", "#2E2E2E", .textPrimary) }
    var sourceLink: Color { paint("#C7C7C2", "#2E2E2E", .textPrimary) }
    var card: Color { paint("#2B2B2B", "#F7F7F6", .card) }
    var cardHover: Color { paint("#303030", "#F1F1EF", .hoverFill) }
    var cardEdge: Color { theme.increasedContrast ? theme.color(.border) : paint("#404040", "#E2E2E0", .border) }
    var hairline: Color { theme.increasedContrast ? theme.color(.border) : paint("#3C3C3C", "#E6E6E4", .border) }
    var tile: Color { paint("#333333", "#FFFFFF", .raised) }
    var tileEdge: Color { theme.increasedContrast ? theme.color(.border) : paint("#454545", "#E0E0DE", .border) }
    var control: Color { paint("#3A3A3A", "#FFFFFF", .raised) }
    var controlPressed: Color { paint("#454545", "#EFEFED", .hoverFill) }
    var controlEdge: Color { theme.increasedContrast ? theme.color(.border) : paint("#505050", "#D4D4D1", .border) }
    var selector: Color { paint("#2F2F2F", "#FFFFFF", .raised) }
    var selectorEdge: Color { theme.increasedContrast ? theme.color(.border) : paint("#4A4A4A", "#D4D4D1", .border) }
    var track: Color { paint("#404040", "#E2E2E0", .border) }
    var fill: Color { paint("#ECECEA", "#1D1D1F", .textPrimary) }
    var pausedFill: Color { paint("#8E8E8A", "#85857F", .caption) }
    var idle: Color { paint("#8E8E8A", "#8E8E8A", .textSecondary) }
    var ready: Color { paint("#7FD07A", "#34A853", .success) }
    var warning: Color { paint("#F0A33A", "#C77700", .warning) }
    var failure: Color { paint("#E3958B", "#B3403A", .error) }
  }

  struct ModelStatus: Equatable {
    enum Dot: Equatable { case idle, ready, warning, failure }
    let text: String
    var dot: Dot? = nil
    var progress: Double? = nil
    var isPaused = false
  }

  struct ModelStatusView: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    let status: ModelStatus
    let title: String

    private var statusText: String { status.text }

    var body: some View {
      let paint = ModelsPaint(theme: theme)
      if let progress = status.progress {
        VStack(alignment: .trailing, spacing: 6) {
          label(paint)
          ProgressView(value: progress)
            .progressViewStyle(
              ModelsProgressStyle(track: paint.track, fill: status.isPaused ? paint.pausedFill : paint.fill))
            .accessibilityLabel("\(title) installation progress")
        }
        .frame(width: 112, alignment: .trailing)
      } else {
        HStack(spacing: 7) {
          if let dot = status.dot {
            Circle()
              .fill(color(dot, paint))
              .frame(width: 6, height: 6)
              .accessibilityHidden(true)
          }
          label(paint)
        }
      }
    }

    private func label(_ paint: ModelsPaint) -> some View {
      Text(statusText)
        .font(.system(size: 12))
        .monospacedDigit()
        .foregroundStyle(paint.secondary)
        .lineLimit(2)
        .multilineTextAlignment(.trailing)
        .accessibilityLabel("Installation state")
        .accessibilityValue(statusText)
        .accessibilityIdentifier("models-installation-status")
    }

    private func color(_ dot: ModelStatus.Dot, _ paint: ModelsPaint) -> Color {
      switch dot {
      case .idle: paint.idle
      case .ready: paint.ready
      case .warning: paint.warning
      case .failure: paint.failure
      }
    }
  }

  private struct ModelsProgressStyle: ProgressViewStyle {
    let track: Color
    let fill: Color

    func makeBody(configuration: Configuration) -> some View {
      GeometryReader { geometry in
        ZStack(alignment: .leading) {
          Capsule().fill(track)
          Capsule()
            .fill(fill)
            .frame(width: geometry.size.width * min(max(configuration.fractionCompleted ?? 0, 0), 1))
        }
      }
      .frame(height: 4)
    }
  }

  extension ModelLibraryExternalMetric {
    var headline: (value: String, caption: String, short: String) {
      switch id {
      case "parakeet-v2-overall-rtfx":
        let headlineValue = value.replacingOccurrences(of: " RTFx", with: "")
        return (headlineValue, "Faster than realtime", "\(headlineValue) realtime")
      case "parakeet-v2-mean-per-file-wer":
        return (value, "Word error rate", "\(value) word error")
      default:
        return (value, label, "\(label): \(value)")
      }
    }
  }

  struct ModelDetailStat: Identifiable, Equatable {
    let id: String
    let value: String
    let caption: String
    var accessibilityLabel: String? = nil
    var accessibilityValue: String? = nil
  }

  struct ModelDetailRow: Identifiable, Equatable {
    let label: String
    let value: String
    var id: String { label }
  }

  struct ModelDetailContent {
    let id: String
    let title: String
    let subtitle: String
    let provider: ModelLibraryProvider
    let purpose: String
    var notice: String? = nil
    let stats: [ModelDetailStat]
    let footnote: String
    var evidence: ModelLibraryExternalEvidence? = nil
    var example: (said: String, written: String)? = nil
    let rows: [ModelDetailRow]
  }

  struct ModelsBackLink: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    @FocusState private var focused: Bool
    @State private var hovered = false
    let onBack: () -> Void

    var body: some View {
      let paint = ModelsPaint(theme: theme)
      Button(action: onBack) {
        HStack(spacing: 5) {
          Image(systemName: "chevron.left")
            .font(.system(size: 11, weight: .semibold))
            .accessibilityHidden(true)
          Text("Models")
            .font(.system(size: 13, weight: .medium))
        }
        .foregroundStyle(paint.title)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(minHeight: 28)
        .contentShape(Rectangle())
      }
      .buttonStyle(ModelsBackLinkStyle(paint: paint, hovered: hovered))
      .onHover { hovered = $0 }
      .focused($focused)
      .focusEffectDisabled()
      .fleckNeutralControlOutline(isFocused: focused, cornerRadius: 7)
      .padding(.leading, -6)
      .help("Back to Models")
      .accessibilityLabel("Back to Models")
      .accessibilityIdentifier("models-back")
    }
  }

  private struct ModelsBackLinkStyle: ButtonStyle {
    let paint: ModelsPaint
    let hovered: Bool

    func makeBody(configuration: Configuration) -> some View {
      configuration.label.background(
        configuration.isPressed ? paint.controlPressed
          : hovered ? paint.controlPressed.opacity(0.65) : .clear,
        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
      )
    }
  }

  private struct ModelDetailStatsLayout: Layout {
    func sizeThatFits(
      proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) -> CGSize {
      guard !subviews.isEmpty else { return .zero }
      let count = CGFloat(subviews.count)
      let width: CGFloat
      if let proposedWidth = proposal.width, proposedWidth.isFinite {
        width = proposedWidth
      } else {
        width = (subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0) * count
      }
      let tile = ProposedViewSize(width: width / count, height: nil)
      return CGSize(width: width, height: subviews.map { $0.sizeThatFits(tile).height }.max() ?? 0)
    }

    func placeSubviews(
      in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
      guard !subviews.isEmpty else { return }
      let width = bounds.width / CGFloat(subviews.count)
      let tile = ProposedViewSize(width: width, height: bounds.height)
      for (index, subview) in subviews.enumerated() {
        subview.place(
          at: CGPoint(x: bounds.minX + CGFloat(index) * width, y: bounds.minY),
          anchor: .topLeading, proposal: tile
        )
      }
    }
  }

  struct ModelsCard<Content: View>: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    @ViewBuilder let content: () -> Content

    var body: some View {
      let paint = ModelsPaint(theme: theme)
      let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
      content()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(paint.card, in: shape)
        .clipShape(shape)
        .overlay { shape.strokeBorder(paint.cardEdge, lineWidth: 1).allowsHitTesting(false) }
    }
  }

  struct ModelsDetailRows: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    let rows: [ModelDetailRow]

    var body: some View {
      let paint = ModelsPaint(theme: theme)
      VStack(spacing: 0) {
        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
          if index > 0 {
            Rectangle().fill(paint.hairline).frame(height: 1).accessibilityHidden(true)
          }
          HStack(spacing: 16) {
            Text(row.label)
              .foregroundStyle(paint.body)
            Spacer(minLength: 16)
            Text(row.value)
              .foregroundStyle(paint.meta)
              .multilineTextAlignment(.trailing)
              .textSelection(.enabled)
          }
          .font(.system(size: 13))
          .padding(.horizontal, 16)
          .padding(.vertical, 6)
          .frame(minHeight: 37)
        }
      }
      .padding(.vertical, 1)
    }
  }

  @MainActor
  struct ModelDetailPage<Action: View>: View {
    @Environment(\.fleckThemeSnapshot) private var theme

    let content: ModelDetailContent
    let status: ModelStatus
    let contentWidth: CGFloat
    let onBack: () -> Void
    @ViewBuilder let action: () -> Action

    private var paint: ModelsPaint { ModelsPaint(theme: theme) }

    var body: some View {
      ScrollView {
        VStack(alignment: .leading, spacing: 20) {
          VStack(alignment: .leading, spacing: 12) {
            ModelsBackLink(onBack: onBack)
            header
          }
          descriptionBlock
          glanceSection
          if let example = content.example {
            exampleSection(example)
          }
          detailsSection
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(maxWidth: contentWidth)
        .padding(.horizontal, SettingsPaperStyle.paneInset)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
      }
      .padding(.top, -4)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("models-detail-\(content.id)")
    }

    private var header: some View {
      HStack(alignment: .center, spacing: 14) {
        ModelProviderLogoTile(provider: content.provider, size: 48)
        VStack(alignment: .leading, spacing: 3) {
          Text(content.title)
            .font(.system(size: 20, weight: .semibold))
            .tracking(-0.2)
            .foregroundStyle(paint.title)
            .frame(minHeight: 26)
            .accessibilityIdentifier("models-detail-title")
          Text(content.subtitle)
            .font(.system(size: 13))
            .foregroundStyle(paint.meta)
            .frame(minHeight: 18)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        ModelStatusView(status: status, title: content.title)
          .padding(.trailing, 4)
        action()
      }
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("models-detail-header")
    }

    private var descriptionBlock: some View {
      VStack(alignment: .leading, spacing: 8) {
        Text(content.purpose)
          .foregroundStyle(paint.body)
          .padding(.vertical, 1)
        if let notice = content.notice {
          Text(notice)
            .foregroundStyle(paint.secondary)
            .accessibilityIdentifier("models-detail-notice")
        }
      }
      .font(.system(size: 13))
      .lineSpacing(2)
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: 560, alignment: .leading)
    }

    private var glanceSection: some View {
      ModelsCard {
        VStack(spacing: 0) {
          ModelDetailStatsLayout {
            ForEach(Array(content.stats.enumerated()), id: \.element.id) { index, stat in
              statTile(stat)
                .overlay(alignment: .leading) {
                  if index > 0 {
                    Rectangle().fill(paint.hairline).frame(width: 1).accessibilityHidden(true)
                  }
                }
            }
          }
          .fixedSize(horizontal: false, vertical: true)
          Rectangle().fill(paint.hairline).frame(height: 1).accessibilityHidden(true)
          footer
        }
        .padding(1)
      }
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("models-external-results")
    }

    private func statTile(_ stat: ModelDetailStat) -> some View {
      VStack(alignment: .leading, spacing: 2) {
        Text(stat.value)
          .font(.system(size: 20, weight: .semibold))
          .tracking(-0.2)
          .foregroundStyle(paint.title)
          .frame(height: 27)
        Text(stat.caption)
          .font(.system(size: 12))
          .foregroundStyle(paint.meta)
          .frame(height: 16)
      }
      .lineLimit(1)
      .minimumScaleFactor(0.7)
      .padding(.vertical, 14)
      .padding(.horizontal, 16)
      .frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(stat.accessibilityLabel ?? stat.caption)
      .accessibilityValue(stat.accessibilityValue ?? stat.value)
    }

    private var footer: some View {
      HStack(spacing: 10) {
        footnote
          .frame(minHeight: 14)
        if let evidence = content.evidence {
          ForEach(Array(evidence.sources.enumerated()), id: \.element.id) { index, source in
            Link(destination: source.url) {
              HStack(spacing: 4) {
                Text(index == 0 ? "Source" : source.label)
                  .font(.system(size: 11, weight: .medium))
                Image(systemName: "arrow.up.right")
                  .font(.system(size: 8, weight: .semibold))
                  .accessibilityHidden(true)
              }
              .foregroundStyle(paint.sourceLink)
            }
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityIdentifier("models-external-source-\(content.id)-\(source.id)")
          }
        }
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 10)
    }

    @ViewBuilder
    private var footnote: some View {
      let text = Text(content.footnote)
        .font(.system(size: 11))
        .foregroundStyle(paint.meta)
      if let evidence = content.evidence {
        text
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)
          .help(evidence.context)
          .accessibilityLabel(content.footnote)
          .accessibilityValue(evidence.context)
          .accessibilityIdentifier("models-external-context-\(content.id)")
      } else {
        text
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
    }

    private func exampleSection(_ example: (said: String, written: String)) -> some View {
      VStack(alignment: .leading, spacing: 9) {
        sectionHeading("Example")
        ModelsCard {
          HStack(alignment: .top, spacing: 0) {
            exampleColumn("You say", example.said, paint.meta)
            exampleColumn("Fleck writes", example.written, paint.title)
          }
          .fixedSize(horizontal: false, vertical: true)
          .overlay {
            Rectangle().fill(paint.hairline).frame(width: 1).accessibilityHidden(true)
          }
          .padding(1)
        }
      }
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("models-example")
    }

    private func exampleColumn(_ label: String, _ text: String, _ ink: Color) -> some View {
      VStack(alignment: .leading, spacing: 4) {
        Text(label)
          .font(.system(size: 12))
          .foregroundStyle(paint.meta)
          .frame(minHeight: 16)
        Text(text)
          .font(.system(size: 13))
          .lineSpacing(2)
          .foregroundStyle(ink)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.vertical, 1)
      }
      .padding(.vertical, 14)
      .padding(.horizontal, 16)
      .frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityElement(children: .combine)
    }

    private var detailsSection: some View {
      VStack(alignment: .leading, spacing: 9) {
        sectionHeading("Details")
        ModelsCard {
          ModelsDetailRows(rows: content.rows)
        }
      }
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("models-verified-specifications")
    }

    private func sectionHeading(_ title: String) -> some View {
      Text(title)
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(paint.heading)
        .frame(minHeight: 16)
        .accessibilityAddTraits(.isHeader)
    }
  }

  @MainActor
  struct ModelCreditsPage: View {
    @Environment(\.fleckThemeSnapshot) private var theme

    let items: [ModelLibraryItem]
    let contentWidth: CGFloat
    let onBack: () -> Void
    @State private var expanded: Set<String> = []

    private var paint: ModelsPaint { ModelsPaint(theme: theme) }

    var body: some View {
      ScrollView {
        VStack(alignment: .leading, spacing: 20) {
          VStack(alignment: .leading, spacing: 12) {
            ModelsBackLink(onBack: onBack)
            Text("Credits and licenses")
              .font(.system(size: 20, weight: .semibold))
              .foregroundStyle(paint.title)
              .accessibilityAddTraits(.isHeader)
          }
          Text("These models are third-party material and are not covered by Fleck’s MPL-2.0 license.")
            .font(.system(size: 13))
            .foregroundStyle(paint.body)
            .fixedSize(horizontal: false, vertical: true)
          ForEach(items) { item in
            VStack(alignment: .leading, spacing: 9) {
              Text(item.title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(paint.heading)
                .accessibilityAddTraits(.isHeader)
              ModelsCard {
                switch item {
                case .admitted(let entry): credits(entry)
                case .filing(let model): credits(model)
                }
              }
            }
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(maxWidth: contentWidth)
        .padding(.horizontal, SettingsPaperStyle.paneInset)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
      }
      .padding(.top, -4)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("models-credits")
    }

    private func credits(_ entry: ModelLibraryEntry) -> some View {
      VStack(alignment: .leading, spacing: 0) {
        ModelsDetailRows(rows: [
          ModelDetailRow(label: "Created by", value: entry.provider.rawValue),
          ModelDetailRow(label: "Converted by", value: entry.distributor),
          ModelDetailRow(label: "License", value: entry.licenseTitle),
        ])
        links {
          if let licenseURL = entry.licenseURL {
            Link("License terms", destination: licenseURL)
              .accessibilityIdentifier("models-license-link-\(entry.id)")
          }
          Link("Converted files", destination: entry.revisionURL)
            .accessibilityIdentifier("models-source-link-\(entry.id)")
          Link("Model card", destination: entry.modelCardURL)
            .accessibilityIdentifier("models-model-card-link-\(entry.id)")
          Spacer(minLength: 12)
          Button(expanded.contains(entry.id) ? "Hide notices" : "Show notices") {
            if expanded.remove(entry.id) == nil { expanded.insert(entry.id) }
          }
          .buttonStyle(.plain)
          .foregroundStyle(paint.meta)
          .accessibilityValue(expanded.contains(entry.id) ? "Expanded" : "Collapsed")
          .accessibilityIdentifier("models-attribution-toggle-\(entry.id)")
        }
        if expanded.contains(entry.id) {
          VStack(alignment: .leading, spacing: 0) {
            ModelsDetailRows(rows: [
              ModelDetailRow(label: "Model ID", value: entry.descriptor.modelID),
              ModelDetailRow(label: "Revision", value: entry.descriptor.revision),
              ModelDetailRow(label: "Conversion", value: entry.descriptor.conversion),
              ModelDetailRow(label: "Quantization", value: entry.descriptor.quantization),
              ModelDetailRow(label: "Runtime ABI", value: entry.descriptor.runtimeABI),
            ])
            Text(
              (try? AttributedString(markdown: entry.descriptor.notices))
                ?? AttributedString(entry.descriptor.notices)
            )
            .font(.system(size: 11))
            .foregroundStyle(paint.meta)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
            .padding(16)
          }
          .accessibilityIdentifier("models-attribution-details")
        }
      }
    }

    private func credits(_ model: BundledFilingModel) -> some View {
      VStack(alignment: .leading, spacing: 0) {
        ModelsDetailRows(rows: [
          ModelDetailRow(label: "Created by", value: model.provider.rawValue),
          ModelDetailRow(label: "Converted by", value: "Fleck"),
          ModelDetailRow(label: "License", value: ModelLibraryFormatting.license(model.license)),
        ])
        links {
          Link("License terms", destination: model.licenseURL)
            .accessibilityIdentifier("models-license-link-\(model.id)")
          Link("Model card", destination: model.source)
            .accessibilityIdentifier("models-model-card-link-\(model.id)")
          Spacer(minLength: 0)
        }
      }
    }

    private func links<Content: View>(@ViewBuilder content: () -> Content) -> some View {
      VStack(spacing: 0) {
        Rectangle().fill(paint.hairline).frame(height: 1).accessibilityHidden(true)
        HStack(spacing: 14) { content() }
          .font(.system(size: 12))
          .foregroundStyle(paint.sourceLink)
          .padding(.horizontal, 16)
          .padding(.vertical, 11)
      }
    }
  }
#endif
