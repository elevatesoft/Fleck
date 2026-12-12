#if os(macOS)
  import SwiftUI

  enum FormattingToolbarItem: Int, CaseIterable, Identifiable {
    case dictation
    case undo
    case redo
    case bold
    case italic
    case underline
    case strikethrough
    case font
    case fontSize
    case fontColor
    case highlight
    case bullets
    case numbers
    case checklist
    case textStyles
    case text
    case paragraph
    case webLink
    case noteLink
    case insertTable
    case editTable
    case tableChart
    case image
    case attachment
    case divider
    case codeBlock
    case callout
    case math
    case footnote
    case dateTime
    case tag
    case emoji
    case find
    case replace
    case findNext
    case findPrevious
    case wordCount
    case outline
    case delete

    var id: Self { self }

    /// Insert, link and find commands, each with its own toolbar button.
    static let toolButtons: [Self] = [
      .webLink, .noteLink, .insertTable, .editTable, .tableChart,
      .image, .attachment, .divider, .codeBlock, .callout, .math, .footnote, .dateTime, .tag, .emoji,
      .find, .replace, .findNext, .findPrevious, .wordCount, .outline,
    ]

    static let barItems: [Self] = allCases.filter { $0 != .delete }

    var isToolButton: Bool { Self.toolButtons.contains(self) }

    var hasSeparatorBefore: Bool {
      self == .undo || self == .bold || self == .textStyles || self == .text
        || self == .paragraph || self == .webLink || self == .insertTable
        || self == .image || self == .find || self == .wordCount
    }
  }

  enum FormattingToolbarOverflowPolicy {
    static func candidateVisibleCounts(itemCount: Int) -> [Int] {
      Array(stride(from: max(itemCount, 0), through: 0, by: -1))
    }

    static func visibleCount(
      itemWidths: [CGFloat],
      overflowWidth: CGFloat,
      spacing: CGFloat,
      available: CGFloat
    ) -> Int {
      var prefixWidths: [CGFloat] = [0]
      for (index, width) in itemWidths.enumerated() {
        prefixWidths.append(prefixWidths[index] + width + (index == 0 ? 0 : spacing))
      }
      return candidateVisibleCounts(itemCount: itemWidths.count).first { count in
        let extras = count == itemWidths.count ? 0 : overflowWidth + (count == 0 ? 0 : spacing)
        return prefixWidths[count] + extras <= available
      } ?? 0
    }
  }

  private struct FormattingToolbarWidths: PreferenceKey {
    static let defaultValue: [Int: CGFloat] = [:]

    static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) {
      value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
  }

  struct MeasuredTrailingToolbarOverflow<Item: View, Overflow: View, Trailing: View>: View {
    let itemCount: Int
    let spacing: CGFloat
    let minimumTrailingSpacing: CGFloat
    let maximumOverflowGap: CGFloat?
    let onVisibleCountChange: (Int) -> Void
    @ViewBuilder let item: (Int, Bool) -> Item
    @ViewBuilder let overflow: (Range<Int>, Bool) -> Overflow
    @ViewBuilder let trailing: (Bool) -> Trailing
    @State private var widths: [Int: CGFloat] = [:]

    init(
      itemCount: Int,
      spacing: CGFloat,
      minimumTrailingSpacing: CGFloat,
      maximumOverflowGap: CGFloat? = nil,
      onVisibleCountChange: @escaping (Int) -> Void = { _ in },
      @ViewBuilder item: @escaping (Int, Bool) -> Item,
      @ViewBuilder overflow: @escaping (Range<Int>, Bool) -> Overflow,
      @ViewBuilder trailing: @escaping (Bool) -> Trailing
    ) {
      self.itemCount = itemCount
      self.spacing = spacing
      self.minimumTrailingSpacing = minimumTrailingSpacing
      self.maximumOverflowGap = maximumOverflowGap
      self.onVisibleCountChange = onVisibleCountChange
      self.item = item
      self.overflow = overflow
      self.trailing = trailing
    }

    var body: some View {
      GeometryReader { geometry in
        let width = geometry.size.width
        let count = visibleCount(at: width)
        let hasOverflow = count < itemCount
        let overflowGapLimit = hasOverflow ? maximumOverflowGap : nil
        HStack(spacing: 0) {
          HStack(spacing: spacing) {
            ForEach(0..<count, id: \.self) { item($0, false) }
            if hasOverflow && overflowGapLimit == nil { overflow(count..<itemCount, false) }
          }
          .fixedSize(horizontal: true, vertical: false)
          if let overflowGapLimit {
            Spacer(minLength: 0).frame(width: min(overflowGapLimit, overflowGap(at: width, count: count)))
            overflow(count..<itemCount, false)
              .fixedSize(horizontal: true, vertical: false)
              .padding(.trailing, spacing)
          } else {
            Spacer(minLength: minimumTrailingSpacing)
          }
          trailing(false).fixedSize(horizontal: true, vertical: false)
          if overflowGapLimit != nil { Spacer(minLength: 0) }
        }
        .frame(maxHeight: .infinity)
        .onChange(of: count, initial: true) { _, count in onVisibleCountChange(count) }
      }
      .background(alignment: .leading) {
        HStack(spacing: 0) {
          ForEach(0..<itemCount, id: \.self) { index in
            measure(index, item(index, true))
          }
          if itemCount > 0 { measure(itemCount, overflow(0..<itemCount, true)) }
          measure(itemCount + 1, trailing(true))
        }
        .fixedSize(horizontal: true, vertical: false)
        .disabled(true)
        .hidden()
        .accessibilityHidden(true)
      }
      .onPreferenceChange(FormattingToolbarWidths.self) { widths = $0 }
    }

    private func measure<Content: View>(_ index: Int, _ content: Content) -> some View {
      content.fixedSize(horizontal: true, vertical: false).background {
        GeometryReader { geometry in
          Color.clear.preference(key: FormattingToolbarWidths.self, value: [index: geometry.size.width])
        }
      }
    }

    private func visibleCount(at width: CGFloat) -> Int {
      let itemWidths = (0..<itemCount).compactMap { widths[$0] }
      guard itemWidths.count == itemCount,
        let overflowWidth = widths[itemCount], let trailingWidth = widths[itemCount + 1]
      else { return 0 }
      return FormattingToolbarOverflowPolicy.visibleCount(
        itemWidths: itemWidths, overflowWidth: overflowWidth, spacing: spacing,
        available: width - trailingWidth - minimumTrailingSpacing
      )
    }

    private func overflowGap(at width: CGFloat, count: Int) -> CGFloat {
      let directWidth = (0..<count).reduce(CGFloat.zero) { $0 + (widths[$1] ?? 0) + spacing }
      let available = width - directWidth - (widths[itemCount] ?? 0) - (widths[itemCount + 1] ?? 0)
      return max(minimumTrailingSpacing, available)
    }
  }
#endif
