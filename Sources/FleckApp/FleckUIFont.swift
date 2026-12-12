#if os(macOS)
  import AppKit
  import Combine
  import CoreText
  import FleckCore
  import SwiftUI

  struct FleckUIFont: Equatable, Sendable {
    static let system = FleckUIFont(fontName: nil)
    let fontName: String?
    var basePointSize = AppPreferences.defaultUIFontSize

    func pointSize(_ defaultSize: CGFloat) -> CGFloat {
      defaultSize * (basePointSize / AppPreferences.defaultUIFontSize)
    }

    func lineHeight(_ text: String, size: CGFloat) -> CGFloat {
      textMetrics(text, size: size).height
    }

    func textMetrics(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular) -> CGSize {
      textMeasurer(size: size, weight: weight).metrics(text)
    }

    func textMeasurer(size: CGFloat, weight: NSFont.Weight) -> TextMeasurer {
      let scaledSize = pointSize(size)
      let font: NSFont
      if let customFont = fontName.flatMap({ NSFont(name: $0, size: scaledSize) }) {
        if weight != .regular, let family = customFont.familyName {
          let descriptor = NSFontDescriptor(fontAttributes: [
            .family: family, .traits: [NSFontDescriptor.TraitKey.weight: weight.rawValue],
          ])
          if let adjusted = NSFont(descriptor: descriptor, size: scaledSize), adjusted.familyName == family {
            font = adjusted
          } else {
            font = customFont
          }
        } else {
          font = customFont
        }
      } else {
        font = NSFont.systemFont(ofSize: scaledSize, weight: weight)
      }
      return TextMeasurer(font: font)
    }

    struct TextMeasurer {
      fileprivate let font: NSFont

      private func attributed(_ text: String) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: font])
      }

      func metrics(_ text: String) -> CGSize {
        let line = CTLineCreateWithAttributedString(attributed(text))
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let width = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
        return CGSize(width: ceil(width),
          height: ceil(max(font.ascender - font.descender + font.leading, ascent + descent + leading)))
      }

      func tailTruncated(_ text: String, to width: CGFloat) -> String {
        let title = String(text.prefix { !$0.isNewline })
        if title == text, metrics(title).width <= width { return title }
        let ellipsis = "…"
        let ellipsisWidth = metrics(ellipsis).width
        guard width >= ellipsisWidth else { return "" }
        let typesetter = CTTypesetterCreateWithAttributedString(attributed(title))
        let estimate = CTTypesetterSuggestClusterBreak(typesetter, 0, width - ellipsisWidth)
        let estimatedEnd = String.Index(utf16Offset: estimate, in: title)
        var end = title.startIndex
        while end < title.endIndex {
          let next = title.index(after: end)
          if next > estimatedEnd { break }
          end = next
        }
        func label(through end: String.Index) -> String {
          var trimmedEnd = end
          while trimmedEnd > title.startIndex {
            let previous = title.index(before: trimmedEnd)
            guard title[previous].isWhitespace else { break }
            trimmedEnd = previous
          }
          return String(title[..<trimmedEnd]) + ellipsis
        }
        while end > title.startIndex, metrics(label(through: end)).width > width {
          end = title.index(before: end)
        }
        while end < title.endIndex {
          let next = title.index(after: end)
          guard metrics(label(through: next)).width <= width else { break }
          end = next
        }
        return label(through: end)
      }
    }

    func font(_ style: Font.TextStyle, weight: Font.Weight? = nil) -> Font {
      if fontName == nil && basePointSize == AppPreferences.defaultUIFontSize {
        let font = Font.system(style)
        return weight.map { font.weight($0) } ?? font
      }
      let size: CGFloat
      switch style {
      case .largeTitle: size = 26
      case .title: size = 22
      case .title2: size = 17
      case .title3: size = 15
      case .headline, .body: size = 13
      case .subheadline, .callout: size = 12
      case .caption: size = 11
      case .footnote, .caption2: size = 10
      @unknown default: size = 13
      }
      let resolvedWeight = weight ?? (style == .headline ? .semibold : .regular)
      guard let fontName else { return .system(size: pointSize(size), weight: resolvedWeight) }
      return Font.custom(fontName, size: pointSize(size), relativeTo: style).weight(resolvedWeight)
    }

    func font(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design? = nil) -> Font {
      let scaledSize = pointSize(size)
      guard let fontName else { return .system(size: scaledSize, weight: weight, design: design) }
      return .custom(fontName, fixedSize: scaledSize).weight(weight)
    }
  }

  @MainActor
  final class FleckUIFontCatalog: ObservableObject {
    private let installedFamilies: () -> [String]
    private let fontNameForFamily: (String) -> String?
    private var hasResolvedSelection = false
    private var selectedFamily: String?
    private var resolved = FleckUIFont.system

    init(installedFamilies: @escaping () -> [String], fontNameForFamily: @escaping (String) -> String?) {
      self.installedFamilies = installedFamilies
      self.fontNameForFamily = fontNameForFamily
    }

    convenience init() {
      self.init(
        installedFamilies: { NSFontManager.shared.availableFontFamilies },
        fontNameForFamily: {
          NSFontManager.shared.font(withFamily: $0, traits: [], weight: 5, size: 13)?.fontName
        }
      )
    }

    func typography(for family: String?) -> FleckUIFont {
      guard !hasResolvedSelection || selectedFamily != family else { return resolved }
      hasResolvedSelection = true
      selectedFamily = family
      if let family, installedFamilies().contains(family), let name = fontNameForFamily(family) {
        resolved = FleckUIFont(fontName: name)
      } else {
        resolved = .system
      }
      return resolved
    }

    func invalidate() {
      hasResolvedSelection = false
      objectWillChange.send()
    }
  }

  private struct FleckUIFontEnvironmentKey: EnvironmentKey {
    static let defaultValue = FleckUIFont.system
  }

  extension EnvironmentValues {
    var fleckUIFont: FleckUIFont {
      get { self[FleckUIFontEnvironmentKey.self] }
      set { self[FleckUIFontEnvironmentKey.self] = newValue }
    }
  }

  @MainActor
  private struct FleckUIFontRoot: ViewModifier {
    @StateObject private var catalog = FleckUIFontCatalog()
    let family: String?
    let size: Double

    func body(content: Content) -> some View {
      var typography = catalog.typography(for: family)
      typography.basePointSize = size
      return content
        .environment(\.fleckUIFont, typography)
        .transformEnvironment(\.font) { font in
          guard typography != .system else { return }
          font = typography.font(.body)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSFont.fontSetChangedNotification)) { _ in
          catalog.invalidate()
        }
    }
  }

  private struct FleckUIFontStyle: ViewModifier {
    @Environment(\.fleckUIFont) private var typography
    let style: Font.TextStyle
    let weight: Font.Weight?

    func body(content: Content) -> some View {
      content.font(typography.font(style, weight: weight))
    }
  }

  extension View {
    func fleckUIFontFamily(_ family: String?, size: Double = AppPreferences.defaultUIFontSize) -> some View {
      modifier(FleckUIFontRoot(family: family, size: size))
    }

    func fleckUIFont(_ style: Font.TextStyle, weight: Font.Weight? = nil) -> some View {
      modifier(FleckUIFontStyle(style: style, weight: weight))
    }
  }
#endif
