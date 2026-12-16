#if os(macOS)
import AppKit
import Combine
import FleckCore
import SwiftUI

extension AppUpdateInformation: Identifiable {
  var id: String { bundleVersion }
}

private struct AppUpdateControllerKey: EnvironmentKey {
  static let defaultValue: AppUpdateController? = nil
}

extension EnvironmentValues {
  var appUpdateController: AppUpdateController? {
    get { self[AppUpdateControllerKey.self] }
    set { self[AppUpdateControllerKey.self] = newValue }
  }
}

struct UpdateSurfacePalette {
  enum Role { case notesBanner, settingsBanner, sheet }
  let surface: NSColor
  let title: NSColor
  let detail: NSColor
  let border: NSColor
  let focus: NSColor
  let accent: NSColor
  let accentText: NSColor
  let error: NSColor

  init(
    theme: FleckThemeSnapshot,
    appearance: FleckChromeAppearance = .solid,
    role: Role = .notesBanner
  ) {
    let window = theme.nsColor(.window)
    let card = theme.nsColor(.card)
    let monochrome = SettingsPaperStyle.isMonochrome(theme)
    let usesPaperPaint = monochrome && (appearance == .solid || theme.reduceTransparency)
    let edge: NSColor
    if usesPaperPaint && theme.appearance == .dark {
      let paint: (String, String) = switch role {
      case .notesBanner: ("#242526", "#3B3C3D")
      case .settingsBanner: ("#292929", "#404040")
      case .sheet: ("#272728", "#414142")
      }
      surface = NSColor(hex: paint.0)!
      edge = NSColor(hex: paint.1)!
    } else if usesPaperPaint && role == .notesBanner {
      surface = NSColor(hex: "#EDEDEC")!
      edge = NSColor(hex: "#D7D7D5")!
    } else {
      surface = theme.reduceTransparency || theme.increasedContrast
        ? card : (window.blended(withFraction: 0.65, of: card) ?? card)
      edge = surface.blended(withFraction: 0.4, of: theme.nsColor(.border)) ?? theme.nsColor(.border)
    }
    title = FleckColorContrast.accessibleForeground(theme.nsColor(.textPrimary), against: surface)
    detail = FleckColorContrast.accessibleForeground(theme.nsColor(.textSecondary), against: surface)
    border = theme.increasedContrast
      ? FleckColorContrast.accessibleForeground(theme.nsColor(.border), against: surface, minimumContrast: 3)
      : edge
    focus = FleckColorContrast.accessibleForeground(theme.nsColor(.focusRing), against: surface, minimumContrast: 3)
    accent = theme.nsColor(.accent)
    accentText = FleckColorContrast.accessibleForeground(theme.nsColor(.accentText), against: accent)
    error = FleckColorContrast.accessibleForeground(theme.nsColor(.error), against: surface)
  }
}

@MainActor
struct AppUpdateBanner: View {
  private static let spacing: CGFloat = 8

  @ObservedObject var controller: AppUpdateController
  var role: UpdateSurfacePalette.Role = .notesBanner
  @Environment(\.fleckThemeSnapshot) private var theme
  @Environment(\.fleckChromeAppearance) private var appearance
  @Environment(\.fleckUIFont) private var font
  @Environment(\.dynamicTypeSize) private var typeSize
  @ScaledMetric(relativeTo: .callout) private var titleSize = 12.0
  @ScaledMetric(relativeTo: .caption) private var detailSize = 11.0
  @State private var reviewOwner = UUID()
  @State private var review: AppUpdateInformation?

  private var palette: UpdateSurfacePalette {
    UpdateSurfacePalette(theme: theme, appearance: appearance, role: role)
  }

  var body: some View {
    Group {
      if !controller.bannerDismissed, let notice {
        let shape = RoundedRectangle(cornerRadius: 8)
        ViewThatFits(in: .horizontal) {
          if !typeSize.isAccessibilitySize {
            HStack(alignment: .center, spacing: Self.spacing) {
              copy(notice)
              Spacer(minLength: 4)
              actions(notice)
            }
          }
          VStack(alignment: .leading, spacing: 6) {
            copy(notice)
            actions(notice)
          }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .frame(minHeight: 46)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: palette.surface), in: shape)
        .overlay { shape.strokeBorder(Color(nsColor: palette.border)).allowsHitTesting(false) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("app-update-banner")
        .padding(.top, role == .settingsBanner ? Self.spacing : 0)
      }
    }
    .sheet(item: $review, onDismiss: { controller.endReview(owner: reviewOwner, install: false) }) { update in
      AppUpdateReviewSheet(update: update) { install in
        controller.endReview(owner: reviewOwner, install: install)
        review = nil
      }
    }
    .onChange(of: controller.state) { _, state in
      if case .available = state { return }
      review = nil
    }
    .onDisappear { controller.endReview(owner: reviewOwner, install: false) }
  }

  private struct Notice {
    let title: String
    let detail: String
    var progress: Double? = nil
    var action: String? = nil
    var dismissible = false
    var isError = false
  }

  private var notice: Notice? {
    switch controller.state {
    case .available(let update):
      Notice(title: "Fleck \(update.productVersion) is available",
        detail: "Choose when to download and install.", action: "Review update", dismissible: true)
    case .downloading(let progress):
      Notice(title: "Downloading update", detail: [
        controller.availableVersion.map { "Fleck \($0)" },
        progress.map { "\(Int($0 * 100))%" },
      ].compactMap { $0 }.joined(separator: " · "),
        progress: progress, action: controller.canCancelDownload ? "Cancel update" : nil)
    case .verifying:
      Notice(title: "Verifying update", detail: "Checking the downloaded update before installation.")
    case .ready:
      Notice(title: "Update ready", detail: "Installs the next time you quit Fleck.",
        action: "Install and Relaunch", dismissible: true)
    case .installing:
      Notice(title: "Installing update", detail: "Fleck will reopen after the update is installed.")
    case .verificationFailure:
      Notice(title: "Couldn’t verify the update", detail: "Nothing was installed.",
        action: "Try again", dismissible: true, isError: true)
    case .error, .invalidInstallLocation:
      switch controller.failurePhase {
      case .downloading:
        Notice(title: "Couldn’t download the update", detail: "Check your connection, then try again.",
          action: "Try again", dismissible: true, isError: true)
      case .verifying:
        Notice(title: "Couldn’t verify the update", detail: "Nothing was installed.",
          action: "Try again", dismissible: true, isError: true)
      case .installing, .ready:
        Notice(title: "Couldn’t install the update", detail: "Fleck is still running its installed version.",
          action: "Try again", dismissible: true, isError: true)
      default:
        Notice(title: "Couldn’t check for updates", detail: controller.checkFailureDetail,
          action: "Try again", dismissible: true, isError: true)
      }
    default:
      nil
    }
  }

  private func copy(_ notice: Notice) -> some View {
    HStack(alignment: .center, spacing: Self.spacing) {
      Image(systemName: notice.isError ? "exclamationmark.circle" : "arrow.down.to.line")
        .font(.system(size: 13, weight: .medium))
        .frame(width: 16)
        .foregroundStyle(Color(nsColor: notice.isError ? palette.error : palette.detail))
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        Text(notice.title)
          .font(font.font(size: titleSize, weight: .semibold))
          .foregroundStyle(Color(nsColor: notice.isError ? palette.error : palette.title))
        Text(notice.detail)
          .font(font.font(size: detailSize))
          .foregroundStyle(Color(nsColor: palette.detail))
        if case .downloading = controller.state {
          ProgressView(value: notice.progress)
            .progressViewStyle(.linear)
            .tint(Color(nsColor: palette.title))
            .frame(maxWidth: 150)
            .accessibilityLabel("Update download progress")
        }
      }
      .fixedSize(horizontal: false, vertical: true)
      .accessibilityElement(children: .combine)
    }
  }

  private func actions(_ notice: Notice) -> some View {
    HStack(spacing: 5) {
      if let action = notice.action {
        Button(action) {
          switch controller.state {
          case .available:
            review = controller.beginReview(owner: reviewOwner)
          case .downloading:
            controller.cancelUpdateDownload()
          case .ready:
            controller.installAndRelaunch()
          case .error, .invalidInstallLocation, .verificationFailure:
            controller.checkForUpdates()
          default: break
          }
        }
        .disabled(reviewsUnavailable)
        .buttonStyle(UpdateSurfaceButtonStyle(palette: palette, outlined: true))
        .accessibilityIdentifier("app-update-banner-action")
      }
      if notice.dismissible {
        Button {
          controller.dismissBanner()
        } label: {
          Image(systemName: "xmark").font(.system(size: 9, weight: .medium))
        }
        .accessibilityLabel("Dismiss update banner")
        .buttonStyle(UpdateSurfaceButtonStyle(palette: palette))
        .accessibilityIdentifier("app-update-banner-dismiss")
      }
    }
    .fixedSize(horizontal: true, vertical: false)
  }

  private var reviewsUnavailable: Bool {
    if case .available = controller.state { return !controller.canReview }
    return false
  }
}

struct UpdateSurfaceButtonStyle: ButtonStyle {
  @Environment(\.fleckThemeSnapshot) private var theme
  @Environment(\.fleckChromeAppearance) private var appearance
  @Environment(\.fleckUIFont) private var font
  @Environment(\.isFocused) private var isFocused
  @ScaledMetric(relativeTo: .callout) private var size = 12.0
  var palette: UpdateSurfacePalette? = nil
  var prominent = false
  var outlined = false

  static func primaryFill(_ palette: UpdateSurfacePalette, pressed: Bool) -> NSColor {
    guard pressed else { return palette.accent }
    let shade: NSColor = FleckColorContrast.contrastRatio(.white, against: palette.accentText)
      < FleckColorContrast.contrastRatio(.black, against: palette.accentText) ? .black : .white
    return FleckColorContrast.composite(shade.withAlphaComponent(0.16), over: palette.accent)
  }

  static func primaryForeground(_ palette: UpdateSurfacePalette, against fill: NSColor) -> NSColor {
    let onAccent = palette.accentText
    if FleckColorContrast.contrastRatio(.white, against: onAccent)
      > FleckColorContrast.contrastRatio(.black, against: onAccent),
      FleckColorContrast.contrastRatio(.white, against: fill) >= 4.5
    {
      return .white
    }
    return FleckColorContrast.accessibleForeground(onAccent, against: fill)
  }

  func makeBody(configuration: Configuration) -> some View {
    let palette = palette ?? UpdateSurfacePalette(theme: theme, appearance: appearance, role: .sheet)
    let shape = RoundedRectangle(cornerRadius: 6)
    let fill = Self.primaryFill(palette, pressed: prominent && configuration.isPressed)
    let foreground = prominent ? Self.primaryForeground(palette, against: fill) : palette.title
    configuration.label
      .font(font.font(size: size, weight: .semibold))
      .foregroundStyle(Color(nsColor: foreground))
      .padding(.horizontal, 8)
      .padding(.vertical, 3)
      .frame(minHeight: 28)
      .contentShape(Rectangle())
      .background(
        prominent ? Color(nsColor: fill) : .clear,
        in: shape
      )
      .fleckHoverFill(in: shape, opacity: 0.12)
      .overlay {
        shape.strokeBorder(
          isFocused ? Color(nsColor: palette.focus) : outlined ? Color(nsColor: palette.border) : .clear,
          lineWidth: isFocused ? 2 : 1
        )
          .allowsHitTesting(false)
      }
      .opacity(configuration.isPressed && !prominent ? 0.8 : 1)
  }
}

@MainActor
struct AppUpdateReviewSheet: View {
  let update: AppUpdateInformation
  let decision: (Bool) -> Void

  var body: some View {
    UpdateSummarySheet(
      eyebrow: "Available · \(update.productVersion)", title: "Review update",
      version: update.productVersion, notes: update.notes, width: 452
    ) {
      Text("Install Update downloads and verifies the update, then installs it the next time you quit Fleck. When it’s ready, choose Install and Relaunch to finish sooner.")
    } actions: {
      Button("Not now") { decision(false) }.keyboardShortcut(.cancelAction)
        .buttonStyle(UpdateSurfaceButtonStyle(outlined: true))
      Button("Install Update") { decision(true) }
        .buttonStyle(UpdateSurfaceButtonStyle(prominent: true))
        .accessibilityIdentifier("app-update-confirm-install")
    }
  }
}

@MainActor
struct AppWhatsNewSheet: View {
  let notes: BundledReleaseNotes
  var width: CGFloat? = 500
  var onShowChangelog: (() -> Void)? = nil
  var changelogURL = Bundle.main.url(forResource: "FleckChangelog", withExtension: "json")
  var mediaRoot = FleckChangelogWindowView.defaultMediaRoot()
  let onDone: () -> Void
  @State private var media: [FleckChangelogItem] = []

  var body: some View {
    Group {
      if width == nil {
        ViewThatFits(in: .vertical) {
          sheet.fixedSize(horizontal: false, vertical: true)
          sheet
        }
      } else {
        sheet
      }
    }
    .task(id: notes.version) {
      guard let changelogURL, mediaRoot != nil, onShowChangelog != nil else { return }
      let items = await Self.releaseMedia(at: changelogURL, version: notes.version)
      guard !Task.isCancelled else { return }
      media = items
    }
  }

  private var sheet: some View {
    UpdateSummarySheet(eyebrow: "Installed · \(notes.version)", title: "What’s new in Fleck",
      version: notes.version, notes: notes, width: width, onShowChangelog: onShowChangelog,
      media: media, mediaRoot: mediaRoot) {
      EmptyView()
    } actions: {
      Button("Done", action: onDone).keyboardShortcut(.defaultAction)
        .buttonStyle(UpdateSurfaceButtonStyle(prominent: true))
    }
  }

  @concurrent nonisolated private static func releaseMedia(
    at url: URL, version: String
  ) async -> [FleckChangelogItem] {
    guard !Task.isCancelled,
      let release = FleckChangelog.load(contentsOf: url)?.release(version: version)
    else { return [] }
    return release.sections.flatMap(\.items).filter { $0.type == .image }
  }
}

@MainActor
struct AppWhatsNewPanelOverlay: View {
  let notes: BundledReleaseNotes
  let onDone: () -> Void
  @Environment(\.openWindow) private var openWindow

  var body: some View {
    ZStack {
      Color.black.opacity(0.28)
        .ignoresSafeArea()
        .accessibilityHidden(true)
      AppWhatsNewSheet(notes: notes, width: nil, onShowChangelog: showChangelog, onDone: onDone)
      .frame(maxWidth: 500)
      .clipShape(RoundedRectangle(cornerRadius: 14))
      .shadow(radius: 20, y: 8)
      .accessibilityElement(children: .contain)
      .padding(8)
      Button("Close What’s New", action: onDone)
        .keyboardShortcut(.cancelAction)
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }
  }

  private func showChangelog() {
    onDone()
    openWindow(id: FleckChangelogWindow.identifier)
  }
}

@MainActor
private struct UpdateSummarySheet<Detail: View, Actions: View>: View {
  let eyebrow: String
  let title: String
  let version: String
  let notes: BundledReleaseNotes?
  let width: CGFloat?
  var onShowChangelog: (() -> Void)? = nil
  var media: [FleckChangelogItem] = []
  var mediaRoot: URL? = nil
  @ViewBuilder let detail: () -> Detail
  @ViewBuilder let actions: () -> Actions
  @Environment(\.fleckThemeSnapshot) private var theme
  @Environment(\.fleckChromeAppearance) private var appearance
  @Environment(\.fleckUIFont) private var font
  @ScaledMetric(relativeTo: .title2) private var titleSize = 23.0
  @ScaledMetric(relativeTo: .callout) private var bodySize = 13.0

  var body: some View {
    let palette = UpdateSurfacePalette(theme: theme, appearance: appearance, role: .sheet)
    VStack(alignment: .leading, spacing: 12) {
      Text(eyebrow).font(font.font(size: bodySize))
        .foregroundStyle(Color(nsColor: palette.detail))
      Text(title).font(font.font(size: titleSize, weight: .semibold))
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityAddTraits(.isHeader)
      ViewThatFits(in: .vertical) {
        summary.fixedSize(horizontal: false, vertical: true)
        ScrollView { summary }.frame(minHeight: width == nil ? 0 : 110)
      }
      .frame(maxHeight: media.isEmpty ? 270 : 290)
      Divider().accessibilityHidden(true)
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 8) {
          fullNotes
          Spacer(minLength: 5)
          actions()
        }
        VStack(alignment: .trailing, spacing: 5) {
          fullNotes
          actions()
        }
      }
    }
    .padding(20)
    .frame(width: width)
    .foregroundStyle(Color(nsColor: palette.title))
    .background(Color(nsColor: palette.surface))
  }

  private var summary: some View {
    VStack(alignment: .leading, spacing: 5) {
      if let hero = media.first, let mediaRoot, let onShowChangelog {
        WhatsNewMediaPreview(items: [hero], root: mediaRoot, onOpen: onShowChangelog, isBanner: true)
      }
      if let notes {
        Text(notes.title).font(font.font(size: bodySize, weight: .semibold))
        ForEach(Array(notes.bullets.enumerated()), id: \.offset) { _, bullet in
          Text("• \(bullet)")
        }
      }
      detail().padding(.top, notes == nil ? 0 : 6)
      if media.count > 1, let mediaRoot, let onShowChangelog {
        WhatsNewMediaPreview(items: Array(media.dropFirst()), root: mediaRoot, onOpen: onShowChangelog)
      }
    }
    .font(font.font(size: bodySize))
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  @ViewBuilder
  private var fullNotes: some View {
    if let onShowChangelog {
      Button("See full changelog", action: onShowChangelog)
        .buttonStyle(UpdateSurfaceButtonStyle())
        .accessibilityHint("Opens the changelog in Fleck")
        .accessibilityIdentifier("app-whats-new-changelog")
    } else if let url = BundledReleaseNotes.fullNotesURL(for: version) {
      Link(destination: url) {
        Label("Full release notes", systemImage: "arrow.up.right").labelStyle(.titleAndIcon)
      }
      .buttonStyle(UpdateSurfaceButtonStyle())
      .accessibilityHint("Opens the release notes in your browser")
    }
  }
}

private struct WhatsNewMediaPreview: View {
  let items: [FleckChangelogItem]
  let root: URL
  let onOpen: () -> Void
  var isBanner = false
  private var rowHeight: CGFloat { isBanner ? 140 : 96 }

  var body: some View {
    GeometryReader { geometry in
      if items.count == 1, let item = items.first {
        tile(item, availableWidth: geometry.size.width)
      } else {
        ScrollView(.horizontal) {
          LazyHStack(alignment: .top, spacing: 8) {
            ForEach(items.indices, id: \.self) { index in
              tile(items[index], availableWidth: geometry.size.width)
            }
          }
        }
      }
    }
    .frame(height: rowHeight)
  }

  @ViewBuilder
  private func tile(_ item: FleckChangelogItem, availableWidth: CGFloat) -> some View {
    if let file = item.file, let ratio = item.aspectRatio, availableWidth > 0 {
      let width = isBanner ? availableWidth : min(availableWidth, rowHeight * ratio)
      WhatsNewMediaTile(
        item: item, url: root.appendingPathComponent(file),
        size: CGSize(width: width, height: isBanner ? rowHeight : width / ratio),
        onOpen: onOpen, isBanner: isBanner
      )
    }
  }
}

private struct WhatsNewMediaTile: View {
  let item: FleckChangelogItem
  let url: URL
  let size: CGSize
  let onOpen: () -> Void
  let isBanner: Bool
  @Environment(\.displayScale) private var displayScale
  @Environment(\.fleckThemeSnapshot) private var theme
  @State private var image: CGImage?
  @State private var isMissing = false

  var body: some View {
    let pixelSize = CGSize(
      width: max(1, ceil(size.width * displayScale)), height: max(1, ceil(size.height * displayScale))
    )
    Button(action: onOpen) {
      ChangelogMediaArtwork(
        item: item, image: image, isMissing: isMissing, palette: .resolve(theme),
        fittedAspectRatio: isBanner ? size.width / size.height : nil
      )
      .frame(width: size.width, height: size.height)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(item.alt ?? "Release image")
    .accessibilityHint("Opens the changelog in Fleck")
    .accessibilityIdentifier(image == nil ? "app-whats-new-media-placeholder" : "app-whats-new-media")
    .task(id: Request(url: url, pixelSize: pixelSize)) {
      let loaded = await Self.thumbnail(at: url, pixelSize: pixelSize,
        bannerAspectRatio: isBanner ? item.aspectRatio : nil)
      guard !Task.isCancelled else { return }
      image = loaded
      isMissing = loaded == nil
    }
  }

  private struct Request: Equatable {
    let url: URL
    let pixelSize: CGSize
  }

  @concurrent nonisolated private static func thumbnail(
    at url: URL, pixelSize: CGSize, bannerAspectRatio: CGFloat?
  ) async -> CGImage? {
    guard !Task.isCancelled else { return nil }
    if let bannerAspectRatio {
      return WhatsNewBannerImage.decode(at: url, pixelSize: pixelSize, sourceAspectRatio: bannerAspectRatio)
    }
    return ChangelogMediaArtwork.decode(at: url, maximumPixelEdge: Int(max(pixelSize.width, pixelSize.height)))
  }
}

enum WhatsNewBannerImage {
  static func decode(at url: URL, pixelSize: CGSize, sourceAspectRatio: CGFloat) -> CGImage? {
    let width = max(pixelSize.width, pixelSize.height * sourceAspectRatio)
    let edge = min(2048, Int(ceil(max(width, width / sourceAspectRatio))))
    guard let thumbnail = ChangelogMediaArtwork.decode(at: url, maximumPixelEdge: edge) else { return nil }
    let scale = max(pixelSize.width / CGFloat(thumbnail.width), pixelSize.height / CGFloat(thumbnail.height))
    let cropWidth = floor(pixelSize.width / scale)
    let cropHeight = floor(pixelSize.height / scale)
    let verticalFocus: CGFloat = url.lastPathComponent == "1500f57b791e2b02.jpg" ? 0.735 : 0.5
    let crop = CGRect(
      x: floor((CGFloat(thumbnail.width) - cropWidth) / 2),
      y: floor(min(CGFloat(thumbnail.height) - cropHeight,
        max(0, CGFloat(thumbnail.height) * verticalFocus - cropHeight / 2))),
      width: cropWidth, height: cropHeight
    )
    guard let cropped = thumbnail.cropping(to: crop),
      let context = CGContext(
        data: nil, width: Int(pixelSize.width), height: Int(pixelSize.height), bitsPerComponent: 8,
        bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
      )
    else { return nil }
    context.draw(cropped, in: CGRect(origin: .zero, size: pixelSize))
    return context.makeImage()
  }
}

@MainActor
struct AppWhatsNewTrigger: ViewModifier {
  let controller: AppUpdateController?
  var canPresent = true
  let present: (BundledReleaseNotes) -> Void

  func body(content: Content) -> some View {
    content.background {
      if canPresent, controller?.hasPendingWhatsNew == true {
        UpdateKeyWindowProbe {
          if let pending = controller?.claimWhatsNew() { present(pending) }
        }
        .frame(width: 0, height: 0)
      }
    }
  }
}

@MainActor
struct AppWhatsNewPresenter: ViewModifier {
  let controller: AppUpdateController?
  @Environment(\.openWindow) private var openWindow
  @State private var notes: BundledReleaseNotes?

  func body(content: Content) -> some View {
    content
      .modifier(AppWhatsNewTrigger(controller: controller) { notes = $0 })
      .sheet(item: $notes) { notes in
        AppWhatsNewSheet(
          notes: notes,
          onShowChangelog: {
            self.notes = nil
            openWindow(id: FleckChangelogWindow.identifier)
          },
          onDone: { self.notes = nil }
        )
      }
  }
}

private struct UpdateKeyWindowProbe: NSViewRepresentable {
  let onKeyWindow: @MainActor () -> Void

  func makeNSView(context: Context) -> Probe { Probe() }

  func updateNSView(_ nsView: Probe, context: Context) {
    nsView.onKeyWindow = onKeyWindow
    nsView.checkWindow()
  }

  final class Probe: NSView {
    var onKeyWindow: (@MainActor () -> Void)?
    private var observation: AnyCancellable?

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      observation = nil
      guard let window else { return }
      observation = NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification, object: window)
        .sink { [weak self] _ in DispatchQueue.main.async { self?.checkWindow() } }
      checkWindow()
    }

    func checkWindow() {
      DispatchQueue.main.async { [weak self] in
        guard let self, let window = self.window,
          window.isVisible, window.isKeyWindow, window.attachedSheet == nil
        else { return }
        self.onKeyWindow?()
      }
    }
  }
}

extension BundledReleaseNotes: Identifiable {
  var id: String { version }
}
#endif
