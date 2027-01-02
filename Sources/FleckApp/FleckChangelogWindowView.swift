#if os(macOS)
import AppKit
import FleckCore
import ImageIO
import SwiftUI

enum FleckChangelogWindow {
  nonisolated static let identifier = "changelog"
}

@MainActor
struct FleckChangelogWindowView: View {
  private static let railWidth: CGFloat = 176
  private static let visibleStableCount = 6
  private static let visiblePreviewCount = 4

  let catalog: FleckChangelog?
  let installedVersion: String?
  let mediaRoot: URL?
  let chromeAppearance: FleckChromeAppearance
  let glassStyle: FleckMonochromeGlassStyle
  let panelOpacity: Double

  @Environment(\.dismissWindow) private var dismissWindow
  @Environment(\.fleckThemeSnapshot) private var theme
  @Environment(\.fleckUIFont) private var uiFont
  @Environment(\.dynamicTypeSize) private var typeSize
  @FleckReduceMotion private var reduceMotion
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.colorSchemeContrast) private var colorSchemeContrast
  @State private var selectedVersion: String?
  @State private var showsEarlierStable = false
  @State private var showsEarlierPreviews = false
  @State private var showsTechnicalDetails = false
  @FocusState private var railFocused: Bool

  init(
    catalog: FleckChangelog? = FleckChangelog.bundled,
    installedVersion: String? = BuildIdentity.current().productVersion,
    mediaRoot: URL? = FleckChangelogWindowView.defaultMediaRoot(),
    chromeAppearance: FleckChromeAppearance = .solid,
    glassStyle: FleckMonochromeGlassStyle = .neutral,
    panelOpacity: Double = 1
  ) {
    self.catalog = catalog
    self.installedVersion = installedVersion
    self.mediaRoot = mediaRoot
    self.chromeAppearance = chromeAppearance
    self.glassStyle = glassStyle
    self.panelOpacity = panelOpacity
    _selectedVersion = State(
      initialValue: catalog?.initialRelease(installedVersion: installedVersion)?.version
    )
  }

  private var palette: FleckChangelogPalette { .resolve(theme) }

  private func railInk(_ role: FleckThemeColor, fallback: Color) -> Color {
    glassSurface?.lightSmokeInk(role, theme: theme, style: glassStyle) ?? fallback
  }

  private var glassSurface: FleckGlassSurface? {
    FleckGlassSurface.resolve(
      theme: theme,
      appearance: chromeAppearance,
      material: FleckChromeMaterialPolicy.current(
        appearance: chromeAppearance,
        reduceTransparency: reduceTransparency || theme.reduceTransparency,
        increasedContrast: theme.increasedContrast || colorSchemeContrast == .increased
      )
    )
  }

  static func defaultMediaRoot() -> URL? {
    Bundle.main.resourceURL?.appendingPathComponent("FleckChangelogMedia", isDirectory: true)
  }

  var body: some View {
    Group {
      if let catalog, let selected = selectedRelease(in: catalog) {
        content(catalog: catalog, selected: selected)
      } else {
        unavailable
      }
    }
    .frame(minWidth: 620, minHeight: 520)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background {
      if let glassSurface {
        glassSurface.panel(style: glassStyle, opacity: panelOpacity, cornerRadius: 0)
          .ignoresSafeArea()
      } else {
        palette.window.ignoresSafeArea()
      }
    }
    .background(
      FleckWindowTheme(usesOpaqueBackground: glassSurface == nil)
        .frame(width: 0, height: 0)
    )
    .foregroundStyle(palette.title)
    .tint(palette.link)
    .environment(\.colorScheme, theme.colorScheme)
    .environment(\.openURL, OpenURLAction { url in
      FleckChangelogLinks.open(url) ? .handled : .discarded
    })
    .onAppear {
      revealSelection()
      railFocused = true
    }
  }

  private func content(catalog: FleckChangelog, selected: FleckChangelogRelease) -> some View {
    HStack(spacing: 0) {
      rail(catalog: catalog)
        .frame(width: Self.railWidth)
      separator(vertical: true)
      VStack(spacing: 0) {
        detail(selected)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
        separator(vertical: false)
        footer(selected)
      }
      .background(palette.window)
    }
    .onChange(of: selected.version) { _, _ in
      showsTechnicalDetails = false
    }
  }

  private func rail(catalog: FleckChangelog) -> some View {
    let stable = visible(catalog.stableReleases, expanded: showsEarlierStable, limit: Self.visibleStableCount)
    let previews = visible(
      catalog.previewReleases, expanded: showsEarlierPreviews, limit: Self.visiblePreviewCount
    )
    return VStack(alignment: .leading, spacing: 0) {
      heading("RELEASES")
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 2) {
          ForEach(stable) { release in
            releaseRow(release)
          }
          if catalog.stableReleases.count > Self.visibleStableCount {
            earlierButton(
              count: catalog.stableReleases.count - Self.visibleStableCount,
              expanded: $showsEarlierStable
            )
          }
          if !catalog.previewReleases.isEmpty {
            separator(vertical: false)
              .padding(.horizontal, 6)
              .padding(.vertical, 10)
            heading("DEVELOPER PREVIEW")
            ForEach(previews) { release in
              releaseRow(release)
            }
            if catalog.previewReleases.count > Self.visiblePreviewCount {
              earlierButton(
                count: catalog.previewReleases.count - Self.visiblePreviewCount,
                expanded: $showsEarlierPreviews
              )
            }
          }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 16)
      }
    }
    .background(glassSurface == nil ? palette.sidebar : .clear)
    .focusEffectDisabled()
    .focusable()
    .focused($railFocused)
    .onMoveCommand(perform: handleMove)
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Releases")
  }

  private func heading(_ title: String) -> some View {
    Text(title)
      .font(uiFont.font(size: scaled(10), weight: .semibold))
      .tracking(0.8)
      .foregroundStyle(railInk(.caption, fallback: palette.label))
      .padding(.horizontal, 14)
      .padding(.top, 16)
      .padding(.bottom, 8)
      .accessibilityAddTraits(.isHeader)
  }

  private func releaseRow(_ release: FleckChangelogRelease) -> some View {
    let isSelected = release.version == selectedVersion
    let label = release.version == installedVersion
      ? release.accessibilityLabel + ", installed"
      : release.accessibilityLabel
    return Button {
      selectedVersion = release.version
    } label: {
      VStack(alignment: .leading, spacing: 2) {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
          Text(release.railVersionLabel)
            .font(uiFont.font(size: scaled(13), weight: isSelected ? .semibold : .regular))
            .foregroundStyle(palette.title)
            .lineLimit(1)
          if release.version == installedVersion {
            Text("INSTALLED")
              .font(uiFont.font(size: scaled(8), weight: .semibold))
              .tracking(0.5)
              .foregroundStyle(railInk(.caption, fallback: palette.label))
              .padding(.horizontal, 5)
              .padding(.vertical, 2)
              .overlay {
                Capsule().strokeBorder(palette.seam, lineWidth: 1)
              }
              .accessibilityHidden(true)
          }
          Spacer(minLength: 0)
        }
        if let date = FleckChangelogDate.short(release.date) {
          Text(date)
            .font(uiFont.font(size: scaled(11)))
            .foregroundStyle(railInk(.textSecondary, fallback: palette.secondary))
            .lineLimit(1)
        }
      }
      .padding(.horizontal, 8)
      .padding(.vertical, 6)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
          .fill(isSelected ? palette.selected : .clear)
      }
      .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
    .buttonStyle(.plain)
    .focusEffectDisabled()
    .onMoveCommand(perform: handleMove)
    .accessibilityLabel(label)
    .accessibilityAddTraits(isSelected ? .isSelected : [])
    .accessibilityHint("Shows this release.")
    .accessibilityIdentifier("changelog-release-\(release.version)")
  }

  private func earlierButton(count: Int, expanded: Binding<Bool>) -> some View {
    Button {
      expanded.wrappedValue.toggle()
    } label: {
      HStack(spacing: 5) {
        Image(systemName: expanded.wrappedValue ? "chevron.up" : "chevron.down")
          .font(.system(size: scaled(9), weight: .semibold))
        Text(expanded.wrappedValue ? "Show fewer" : "Show \(count) earlier")
          .font(uiFont.font(size: scaled(11)))
      }
      .foregroundStyle(railInk(.textSecondary, fallback: palette.secondary))
      .padding(.horizontal, 8)
      .padding(.vertical, 5)
      .frame(maxWidth: .infinity, alignment: .leading)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .focusEffectDisabled()
    .accessibilityIdentifier("changelog-show-earlier")
  }

  private func detail(_ release: FleckChangelogRelease) -> some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        Text(release.metaLine)
          .font(uiFont.font(size: scaled(12)))
          .foregroundStyle(palette.secondary)
          .padding(.bottom, 10)
        if !release.title.isEmpty {
          Text(release.title)
            .font(uiFont.font(size: scaled(22), weight: .semibold))
            .foregroundStyle(palette.title)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, 12)
            .accessibilityAddTraits(.isHeader)
        }
        if !release.intro.isEmpty {
          Text(FleckChangelogMarkdown.attributed(release.intro))
            .font(uiFont.font(size: scaled(13)))
            .lineSpacing(scaled(3))
            .foregroundStyle(palette.title.opacity(0.92))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, 18)
        }
        ForEach(Array(release.sections.enumerated()), id: \.offset) { _, section in
          VStack(alignment: .leading, spacing: 9) {
            if !section.heading.isEmpty {
              Text(section.heading)
                .font(uiFont.font(size: scaled(15), weight: .semibold))
                .foregroundStyle(palette.title)
                .padding(.top, 6)
                .accessibilityAddTraits(.isHeader)
            }
            ForEach(Array(section.items.enumerated()), id: \.offset) { _, item in
              itemView(item)
            }
          }
          .padding(.bottom, 14)
        }
        if !release.technicalDetails.isEmpty {
          technicalDetails(release.technicalDetails)
        }
        if let url = release.compareURLValue {
          compareLink(url)
        }
      }
      .padding(.horizontal, 30)
      .padding(.vertical, 26)
      .frame(maxWidth: 680, alignment: .leading)
      .frame(maxWidth: .infinity, alignment: .leading)
      .textSelection(.enabled)
    }
    .accessibilityIdentifier("changelog-release-detail")
  }

  @ViewBuilder
  private func itemView(_ item: FleckChangelogItem) -> some View {
    switch item.type {
    case .text:
      bullet(item)
    case .image:
      ChangelogMediaView(item: item, mediaRoot: mediaRoot)
    }
  }

  private func bullet(_ item: FleckChangelogItem) -> some View {
    var content = FleckChangelogMarkdown.attributed(item.bodyText)
    if !item.leadText.isEmpty {
      content = FleckChangelogMarkdown.emphasized(item.leadText) + AttributedString(" ") + content
    }
    return HStack(alignment: .firstTextBaseline, spacing: 8) {
      Text("•")
        .font(uiFont.font(size: scaled(13)))
        .foregroundStyle(palette.secondary)
        .accessibilityHidden(true)
      Text(content)
        .font(uiFont.font(size: scaled(13)))
        .lineSpacing(scaled(2.5))
        .foregroundStyle(palette.title.opacity(0.92))
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private func technicalDetails(_ details: [String]) -> some View {
    DisclosureGroup(isExpanded: $showsTechnicalDetails) {
      VStack(alignment: .leading, spacing: 8) {
        ForEach(Array(details.enumerated()), id: \.offset) { _, detail in
          Text(FleckChangelogMarkdown.attributed(detail))
            .font(uiFont.font(size: scaled(12)))
            .foregroundStyle(palette.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      .padding(.top, 8)
      .padding(.leading, 2)
    } label: {
      Text("Technical details")
        .font(uiFont.font(size: scaled(13), weight: .semibold))
        .foregroundStyle(palette.title)
        .textSelection(.disabled)
    }
    .disclosureGroupStyle(SettingsDisclosureGroupStyle())
    .padding(.vertical, 8)
    .transaction { transaction in
      if reduceMotion { transaction.animation = nil }
    }
    .accessibilityIdentifier("changelog-technical-details")
  }

  private func compareLink(_ url: URL) -> some View {
    let label = FleckChangelogDate.compareLabel(for: url)
    return Button {
      _ = FleckChangelogLinks.open(url)
    } label: {
      HStack(spacing: 6) {
        GitHubMark()
          .fill(palette.secondary)
          .frame(width: 13, height: 13)
        Text(label)
          .font(uiFont.font(size: scaled(12), weight: .medium))
          .foregroundStyle(palette.secondary)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .focusEffectDisabled()
    .help("Opens the comparison on GitHub")
    .accessibilityLabel(label)
    .accessibilityHint("Opens the comparison on GitHub")
    .accessibilityIdentifier("changelog-compare")
    .padding(.top, 10)
  }

  private func footer(_ release: FleckChangelogRelease) -> some View {
    HStack(spacing: 12) {
      if let url = release.fullNotesURL {
        Button {
          _ = FleckChangelogLinks.open(url)
        } label: {
          HStack(spacing: 6) {
            GitHubMark()
              .fill(palette.secondary)
              .frame(width: 13, height: 13)
            Text("Full release notes on GitHub")
              .font(uiFont.font(size: scaled(12), weight: .medium))
              .foregroundStyle(palette.secondary)
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .accessibilityHint("Opens the release on GitHub")
        .accessibilityIdentifier("changelog-full-notes")
      }
      Spacer(minLength: 0)
      Button("Done") {
        dismissWindow(id: FleckChangelogWindow.identifier)
      }
      .keyboardShortcut(.defaultAction)
      .buttonStyle(FleckChangelogDoneButtonStyle(palette: palette))
      .accessibilityIdentifier("changelog-done")
    }
    .padding(.horizontal, 20)
    .padding(.vertical, 12)
    .background(palette.sidebar)
  }

  private var unavailable: some View {
    VStack(spacing: 14) {
      GitHubMark()
        .fill(palette.secondary)
        .frame(width: 28, height: 28)
      Text("Changelog unavailable")
        .font(uiFont.font(size: scaled(17), weight: .semibold))
      Text("This build doesn’t include the bundled release history.")
        .font(uiFont.font(size: scaled(12)))
        .foregroundStyle(palette.secondary)
      Button("Done") {
        dismissWindow(id: FleckChangelogWindow.identifier)
      }
      .keyboardShortcut(.defaultAction)
      .buttonStyle(FleckChangelogDoneButtonStyle(palette: palette))
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .padding(40)
  }

  private func separator(vertical: Bool) -> some View {
    Rectangle()
      .fill(palette.seam)
      .frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
      .accessibilityHidden(true)
  }

  private func selectedRelease(in catalog: FleckChangelog) -> FleckChangelogRelease? {
    if let selectedVersion, let selected = catalog.release(version: selectedVersion) {
      return selected
    }
    return catalog.initialRelease(installedVersion: installedVersion)
  }

  private func visible(
    _ releases: [FleckChangelogRelease], expanded: Bool, limit: Int
  ) -> [FleckChangelogRelease] {
    expanded ? releases : Array(releases.prefix(limit))
  }

  private func handleMove(_ direction: MoveCommandDirection) {
    guard let catalog else { return }
    let order = visible(
      catalog.stableReleases, expanded: showsEarlierStable, limit: Self.visibleStableCount
    ) + visible(catalog.previewReleases, expanded: showsEarlierPreviews, limit: Self.visiblePreviewCount)
    guard !order.isEmpty else { return }
    let current = order.firstIndex { $0.version == selectedVersion } ?? 0
    switch direction {
    case .up:
      selectedVersion = order[max(0, current - 1)].version
    case .down:
      selectedVersion = order[min(order.count - 1, current + 1)].version
    default:
      return
    }
  }

  private func revealSelection() {
    guard let catalog, let selected = selectedRelease(in: catalog) else { return }
    if selectedVersion == nil { selectedVersion = selected.version }
    if let index = catalog.stableReleases.firstIndex(where: { $0.version == selected.version }),
      index >= Self.visibleStableCount
    {
      showsEarlierStable = true
    }
    if let index = catalog.previewReleases.firstIndex(where: { $0.version == selected.version }),
      index >= Self.visiblePreviewCount
    {
      showsEarlierPreviews = true
    }
  }

  private func scaled(_ points: CGFloat) -> CGFloat {
    SettingsPaperStyle.scaled(points, for: typeSize)
  }
}

@MainActor
struct ChangelogMediaView: View {
  let item: FleckChangelogItem
  let mediaRoot: URL?

  @Environment(\.fleckThemeSnapshot) private var theme
  @Environment(\.fleckUIFont) private var uiFont
  @Environment(\.dynamicTypeSize) private var typeSize
  @State private var image: CGImage?
  @State private var isMissing = false

  private var palette: FleckChangelogPalette { .resolve(theme) }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      ChangelogMediaArtwork(item: item, image: image, isMissing: isMissing, palette: palette)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.alt ?? "Release image")
        .accessibilityIdentifier(isMissing ? "changelog-media-placeholder" : "changelog-media-image")

      if let credit = item.credit {
        Text(FleckChangelogMarkdown.attributedCredit(credit))
          .font(uiFont.font(size: SettingsPaperStyle.scaled(11, for: typeSize)))
          .foregroundStyle(palette.label)
          .fixedSize(horizontal: false, vertical: true)
          .environment(\.openURL, OpenURLAction { url in
            guard FleckChangelogLinks.isAllowedCredit(url) else { return .discarded }
            return FleckChangelogLinks.open(url) ? .handled : .discarded
          })
      }
    }
    .padding(.vertical, 4)
    .task(id: item.file) {
      await load()
    }
  }

  private func load() async {
    guard let file = item.file, let mediaRoot else {
      isMissing = true
      return
    }
    let url = mediaRoot.appendingPathComponent(file)
    let loaded = await Task.detached(priority: .userInitiated) { () -> CGImage? in
      ChangelogMediaArtwork.decode(at: url)
    }.value
    guard !Task.isCancelled else { return }
    image = loaded
    isMissing = loaded == nil
  }
}

struct ChangelogMediaArtwork: View {
  let item: FleckChangelogItem
  let image: CGImage?
  let isMissing: Bool
  let palette: FleckChangelogPalette
  var fittedAspectRatio: CGFloat? = nil

  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
    let aspectRatio = fittedAspectRatio ?? item.aspectRatio ?? 16 / 9
    Group {
      if let image {
        Image(decorative: image, scale: 1, orientation: .up)
          .resizable()
          .aspectRatio(aspectRatio, contentMode: .fit)
      } else {
        shape.fill(palette.group)
          .aspectRatio(aspectRatio, contentMode: .fit)
          .overlay {
            if isMissing {
              Image(systemName: "photo")
                .font(.system(size: SettingsPaperStyle.scaled(22, for: typeSize)))
                .foregroundStyle(palette.secondary.opacity(0.6))
            }
          }
      }
    }
    .frame(maxWidth: .infinity)
    .clipShape(shape)
    .overlay { shape.strokeBorder(palette.seam, lineWidth: 1) }
  }

  nonisolated static func decode(at url: URL, maximumPixelEdge: Int? = nil) -> CGImage? {
    if let maximumPixelEdge {
      let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
      guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions) else { return nil }
      return CGImageSourceCreateThumbnailAtIndex(source, 0, [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceThumbnailMaxPixelSize: maximumPixelEdge,
      ] as CFDictionary)
    }
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(
      source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
    )
  }
}

struct GitHubMark: Shape {
  func path(in rect: CGRect) -> Path {
    var path = Path()
    path.move(to: CGPoint(x: 12, y: 0.297))
    path.addCurve(to: CGPoint(x: 0, y: 12.297), control1: CGPoint(x: 5.37, y: 0.297), control2: CGPoint(x: 0, y: 5.67))
    path.addCurve(to: CGPoint(x: 8.205, y: 23.682), control1: CGPoint(x: 0, y: 17.6), control2: CGPoint(x: 3.438, y: 22.097))
    path.addCurve(to: CGPoint(x: 9.025, y: 23.105), control1: CGPoint(x: 8.805, y: 23.795), control2: CGPoint(x: 9.025, y: 23.424))
    path.addCurve(to: CGPoint(x: 9.01, y: 21.065), control1: CGPoint(x: 9.025, y: 22.82), control2: CGPoint(x: 9.015, y: 22.065))
    path.addCurve(to: CGPoint(x: 4.968, y: 19.455), control1: CGPoint(x: 5.672, y: 21.789), control2: CGPoint(x: 4.968, y: 19.455))
    path.addCurve(to: CGPoint(x: 3.633, y: 17.7), control1: CGPoint(x: 4.422, y: 18.07), control2: CGPoint(x: 3.633, y: 17.7))
    path.addCurve(to: CGPoint(x: 3.717, y: 16.971), control1: CGPoint(x: 2.546, y: 16.956), control2: CGPoint(x: 3.717, y: 16.971))
    path.addCurve(to: CGPoint(x: 5.555, y: 18.207), control1: CGPoint(x: 4.922, y: 17.055), control2: CGPoint(x: 5.555, y: 18.207))
    path.addCurve(to: CGPoint(x: 9.05, y: 19.205), control1: CGPoint(x: 6.625, y: 20.042), control2: CGPoint(x: 8.364, y: 19.512))
    path.addCurve(to: CGPoint(x: 9.81, y: 17.6), control1: CGPoint(x: 9.158, y: 18.429), control2: CGPoint(x: 9.467, y: 17.9))
    path.addCurve(to: CGPoint(x: 4.344, y: 11.67), control1: CGPoint(x: 7.145, y: 17.3), control2: CGPoint(x: 4.344, y: 16.268))
    path.addCurve(to: CGPoint(x: 5.579, y: 8.45), control1: CGPoint(x: 4.344, y: 10.36), control2: CGPoint(x: 4.809, y: 9.29))
    path.addCurve(to: CGPoint(x: 5.684, y: 5.274), control1: CGPoint(x: 5.444, y: 8.147), control2: CGPoint(x: 5.039, y: 6.927))
    path.addCurve(to: CGPoint(x: 8.984, y: 6.504), control1: CGPoint(x: 5.684, y: 5.274), control2: CGPoint(x: 6.689, y: 4.952))
    path.addCurve(to: CGPoint(x: 11.984, y: 6.099), control1: CGPoint(x: 9.944, y: 6.237), control2: CGPoint(x: 10.964, y: 6.105))
    path.addCurve(to: CGPoint(x: 14.984, y: 6.504), control1: CGPoint(x: 13.004, y: 6.105), control2: CGPoint(x: 14.024, y: 6.237))
    path.addCurve(to: CGPoint(x: 18.269, y: 5.274), control1: CGPoint(x: 17.264, y: 4.952), control2: CGPoint(x: 18.269, y: 5.274))
    path.addCurve(to: CGPoint(x: 18.389, y: 8.45), control1: CGPoint(x: 18.914, y: 6.927), control2: CGPoint(x: 18.509, y: 8.147))
    path.addCurve(to: CGPoint(x: 19.619, y: 11.67), control1: CGPoint(x: 19.154, y: 9.29), control2: CGPoint(x: 19.619, y: 10.36))
    path.addCurve(to: CGPoint(x: 14.144, y: 17.59), control1: CGPoint(x: 19.619, y: 16.28), control2: CGPoint(x: 16.814, y: 17.295))
    path.addCurve(to: CGPoint(x: 14.954, y: 19.81), control1: CGPoint(x: 14.564, y: 17.95), control2: CGPoint(x: 14.954, y: 18.686))
    path.addCurve(to: CGPoint(x: 14.939, y: 23.096), control1: CGPoint(x: 14.954, y: 21.416), control2: CGPoint(x: 14.939, y: 22.706))
    path.addCurve(to: CGPoint(x: 15.764, y: 23.666), control1: CGPoint(x: 14.939, y: 23.411), control2: CGPoint(x: 15.149, y: 23.786))
    path.addCurve(to: CGPoint(x: 24, y: 12.297), control1: CGPoint(x: 20.565, y: 22.092), control2: CGPoint(x: 24, y: 17.592))
    path.addCurve(to: CGPoint(x: 12, y: 0.297), control1: CGPoint(x: 24, y: 5.67), control2: CGPoint(x: 18.627, y: 0.297))
    path.closeSubpath()
    let scale = min(rect.width, rect.height) / 24
    let transform = CGAffineTransform(
      a: scale, b: 0, c: 0, d: scale,
      tx: rect.minX + (rect.width - 24 * scale) / 2,
      ty: rect.minY + (rect.height - 24 * scale) / 2
    )
    return path.applying(transform)
  }
}

/// The Changelog reads as quiet paper in every theme: surfaces and ink keep
/// each theme's lightness but almost none of its hue, so a vivid theme never
/// tints the whole window. The accent survives only as a muted link colour.
struct FleckChangelogPalette: Equatable {
  var window: Color
  var sidebar: Color
  var seam: Color
  var group: Color
  var title: Color
  var secondary: Color
  var label: Color
  var selected: Color
  var buttonFill: Color
  var buttonText: Color
  var link: Color

  static func resolve(_ theme: FleckThemeSnapshot) -> Self {
    let tokens = theme.palette
    let isDark = theme.appearance == .dark
    let accent = AgentsPaperTone(hex: tokens[.accent])
    let link = accent.chroma < 0.02
      ? AgentsPaperTone(lightness: isDark ? 0.81 : 0.52, chroma: 0.08, hue: 258)
      : accent.with(chroma: min(accent.chroma, 0.07))
    if SettingsPaperStyle.usesMonochromeInk(theme) {
      return Self(
        window: SettingsPaperStyle.window(theme),
        sidebar: SettingsPaperStyle.chrome(theme),
        seam: SettingsPaperStyle.seam(theme),
        group: SettingsPaperStyle.group(theme),
        title: SettingsPaperStyle.title(theme),
        secondary: SettingsPaperStyle.secondary(theme),
        label: SettingsPaperStyle.groupLabel(theme),
        selected: SettingsPaperStyle.selected(theme),
        buttonFill: SettingsPaperStyle.title(theme),
        buttonText: SettingsPaperStyle.window(theme),
        link: link.asColor()
      )
    }
    func quiet(_ role: FleckThemeColor) -> AgentsPaperTone {
      let tone = AgentsPaperTone(hex: tokens[role])
      return tone.with(chroma: min(tone.chroma * 0.15, 0.008))
    }
    let sidebar = quiet(.sidebar)
    var selected = quiet(.hoverFill)
    if !SettingsPaperStyle.isMonochrome(theme), theme.colorTheme != .capy,
      selected.contrast(against: sidebar) < 1.15
    {
      selected = selected.with(lightness: sidebar.lightness + (isDark ? 0.08 : -0.055))
    }
    return Self(
      window: quiet(.window).asColor(),
      sidebar: sidebar.asColor(),
      seam: quiet(.border).asColor().opacity(isDark ? 0.45 : 0.35),
      group: quiet(.card).asColor(),
      title: quiet(.textPrimary).asColor(),
      secondary: quiet(.textSecondary).asColor(),
      label: quiet(.caption).asColor(),
      selected: selected.asColor(),
      buttonFill: quiet(.textPrimary).asColor(),
      buttonText: quiet(.window).asColor(),
      link: theme.colorTheme == .capy ? theme.color(.link) : link.asColor()
    )
  }
}

struct FleckChangelogDoneButtonStyle: ButtonStyle {
  @Environment(\.fleckUIFont) private var font
  @Environment(\.isFocused) private var isFocused
  @ScaledMetric(relativeTo: .callout) private var size = 12.0
  let palette: FleckChangelogPalette

  func makeBody(configuration: Configuration) -> some View {
    let shape = RoundedRectangle(cornerRadius: 6)
    configuration.label
      .font(font.font(size: size, weight: .semibold))
      .foregroundStyle(palette.buttonText)
      .padding(.horizontal, 12)
      .padding(.vertical, 3)
      .frame(minHeight: 28)
      .contentShape(Rectangle())
      .background(palette.buttonFill, in: shape)
      .overlay {
        shape.strokeBorder(isFocused ? palette.link : .clear, lineWidth: 2)
          .allowsHitTesting(false)
      }
      .opacity(configuration.isPressed ? 0.8 : 1)
  }
}
#endif
