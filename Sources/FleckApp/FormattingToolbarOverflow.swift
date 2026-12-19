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

    var hasFixedIconWidth: Bool {
      switch self {
      case .undo, .redo, .bold, .italic, .underline, .strikethrough, .checklist,
        .webLink, .noteLink, .insertTable, .editTable, .tableChart, .image, .attachment,
        .divider, .codeBlock, .footnote, .tag, .emoji, .find, .replace, .findNext,
        .findPrevious, .wordCount, .outline:
        true
      default:
        false
      }
    }

    var hasSeparatorBefore: Bool {
      self == .undo || self == .bold || self == .textStyles || self == .text
        || self == .paragraph || self == .webLink || self == .insertTable
        || self == .image || self == .find || self == .wordCount
    }
  }

  enum FormattingToolbarOverflowPolicy {
    /// Greedy fill in toolbar order. When the whole row fits, no overflow button is reserved. Otherwise
    /// the overflow button and its trailing gap are reserved, and each item that fits the remaining
    /// space is shown; an item that does not fit is skipped so later, narrower items can still fill the
    /// row. `groups` is non-decreasing and `separatorWidths[index]` is the width of the separator that
    /// introduces item `index`'s group, so a visible item charges it even when its leader is skipped.
    static func visibleItems(
      itemWidths: [CGFloat],
      groups: [Int],
      separatorWidths: [CGFloat],
      overflowWidth: CGFloat,
      spacing: CGFloat,
      available: CGFloat,
      overflowTrailingAdjustment: CGFloat = 0
    ) -> [Bool] {
      let count = itemWidths.count
      guard groups.count == count, separatorWidths.count == count else {
        return Array(repeating: false, count: count)
      }
      func step(_ index: Int, after previous: Int?) -> CGFloat {
        guard let previous else { return itemWidths[index] }
        let separator = groups[previous] == groups[index] ? 0 : separatorWidths[index] + spacing
        return spacing + separator + itemWidths[index]
      }
      var rowWidth: CGFloat = 0
      var previous: Int?
      for index in 0..<count {
        rowWidth += step(index, after: previous)
        previous = index
      }
      if rowWidth <= available { return Array(repeating: true, count: count) }

      let budget = available - overflowWidth - overflowTrailingAdjustment
      var visible = Array(repeating: false, count: count)
      var used: CGFloat = 0
      previous = nil
      for index in 0..<count {
        let next = used + step(index, after: previous)
        guard next + spacing <= budget else { continue }
        visible[index] = true
        used = next
        previous = index
      }
      return visible
    }
  }

  private struct FormattingToolbarWidths: PreferenceKey {
    static let defaultValue: [Int: CGFloat] = [:]

    static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) {
      value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
  }

  struct FormattingToolbarGrouping {
    let groups: [Int]
    let separatorRepresentatives: [Int]
    let representativeByLeader: [Int: Int]

    init<Style: Hashable>(groups: [Int], separatorStyle: (Int) -> Style) {
      self.groups = groups
      var representativeByStyle: [Style: Int] = [:]
      var representatives: [Int] = []
      var byLeader: [Int: Int] = [:]
      for index in groups.indices.dropFirst() where groups[index] != groups[index - 1] {
        let style = separatorStyle(index)
        if let representative = representativeByStyle[style] {
          byLeader[index] = representative
        } else {
          representativeByStyle[style] = index
          byLeader[index] = index
          representatives.append(index)
        }
      }
      separatorRepresentatives = representatives
      representativeByLeader = byLeader
    }
  }

  struct MeasuredTrailingToolbarOverflow<
    Item: View, Separator: View, Overflow: View, Trailing: View
  >: View {
    let itemCount: Int
    let spacing: CGFloat
    let minimumTrailingSpacing: CGFloat
    let grouping: FormattingToolbarGrouping
    let onVisibleItemsChange: ([Bool]) -> Void
    @ViewBuilder let item: (Int, Bool) -> Item
    @ViewBuilder let separator: (Int, Bool) -> Separator
    @ViewBuilder let overflow: ([Int], Bool) -> Overflow
    @ViewBuilder let trailing: (Bool) -> Trailing
    @State private var widths: [Int: CGFloat] = [:]

    init(
      itemCount: Int,
      spacing: CGFloat,
      minimumTrailingSpacing: CGFloat,
      grouping: FormattingToolbarGrouping,
      onVisibleItemsChange: @escaping ([Bool]) -> Void = { _ in },
      @ViewBuilder item: @escaping (Int, Bool) -> Item,
      @ViewBuilder separator: @escaping (Int, Bool) -> Separator,
      @ViewBuilder overflow: @escaping ([Int], Bool) -> Overflow,
      @ViewBuilder trailing: @escaping (Bool) -> Trailing
    ) {
      self.itemCount = itemCount
      self.spacing = spacing
      self.minimumTrailingSpacing = minimumTrailingSpacing
      self.grouping = grouping
      self.onVisibleItemsChange = onVisibleItemsChange
      self.item = item
      self.separator = separator
      self.overflow = overflow
      self.trailing = trailing
    }

    private struct ShownItem: Identifiable {
      let id: Int
      let separatorLeader: Int?
    }

    private struct ToolbarLayout {
      var visible: [Bool]
      var shown: [ShownItem]
      var hidden: [Int]
    }

    var body: some View {
      GeometryReader { geometry in
        let layout = layout(at: geometry.size.width)
        HStack(spacing: 0) {
          HStack(spacing: spacing) {
            ForEach(layout.shown) { entry in
              HStack(spacing: spacing) {
                if let leader = entry.separatorLeader { separator(leader, false) }
                item(entry.id, false)
              }
            }
          }
          .fixedSize(horizontal: true, vertical: false)
          if !layout.hidden.isEmpty {
            Spacer(minLength: layout.shown.isEmpty ? 0 : spacing)
            overflow(layout.hidden, false)
              .fixedSize(horizontal: true, vertical: false)
            Color.clear.frame(width: spacing, height: 0)
          } else {
            Spacer(minLength: minimumTrailingSpacing)
          }
          trailing(false).fixedSize(horizontal: true, vertical: false)
        }
        .frame(maxHeight: .infinity)
        .onChange(of: layout.visible, initial: true) { _, visible in
          onVisibleItemsChange(visible)
        }
      }
      .background(alignment: .leading) {
        HStack(spacing: 0) {
          ForEach(0..<itemCount, id: \.self) { index in
            measure(index, item(index, true))
          }
          if itemCount > 0 { measure(itemCount, overflow(Array(0..<itemCount), true)) }
          measure(itemCount + 1, trailing(true))
          ForEach(grouping.separatorRepresentatives, id: \.self) { index in
            measure(separatorKey(index), HStack(spacing: 0) { separator(index, true) })
          }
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

    private func separatorKey(_ index: Int) -> Int { itemCount + 2 + index }

    private func layout(at width: CGFloat) -> ToolbarLayout {
      let visible = visibleItems(at: width)
      let groups = grouping.groups
      guard groups.count == itemCount else {
        return ToolbarLayout(visible: visible, shown: [], hidden: Array(0..<itemCount))
      }
      var shown: [ShownItem] = []
      var hidden: [Int] = []
      shown.reserveCapacity(visible.count)
      hidden.reserveCapacity(visible.count)
      var previous: Int?
      var groupStart = 0
      var scannedGroup: Int?
      for index in visible.indices {
        if scannedGroup != groups[index] {
          scannedGroup = groups[index]
          groupStart = index
        }
        guard visible[index] else {
          hidden.append(index)
          continue
        }
        var separatorLeader: Int?
        if let previous, groups[previous] != groups[index] { separatorLeader = groupStart }
        shown.append(ShownItem(id: index, separatorLeader: separatorLeader))
        previous = index
      }
      return ToolbarLayout(visible: visible, shown: shown, hidden: hidden)
    }

    private var unmeasuredLayout: [Bool] { Array(repeating: false, count: itemCount) }

    private func visibleItems(at width: CGFloat) -> [Bool] {
      let groups = grouping.groups
      guard groups.count == itemCount,
        let overflowWidth = widths[itemCount], let trailingWidth = widths[itemCount + 1]
      else { return unmeasuredLayout }
      var itemWidths: [CGFloat] = []
      var separatorWidths: [CGFloat] = []
      itemWidths.reserveCapacity(itemCount)
      separatorWidths.reserveCapacity(itemCount)
      var separatorWidth: CGFloat = 0
      for index in 0..<itemCount {
        guard let itemWidth = widths[index] else { return unmeasuredLayout }
        itemWidths.append(itemWidth)
        if index > 0 && groups[index] != groups[index - 1] {
          guard let representative = grouping.representativeByLeader[index],
            let measured = widths[separatorKey(representative)]
          else { return unmeasuredLayout }
          separatorWidth = measured
        }
        separatorWidths.append(separatorWidth)
      }
      return FormattingToolbarOverflowPolicy.visibleItems(
        itemWidths: itemWidths, groups: groups, separatorWidths: separatorWidths,
        overflowWidth: overflowWidth, spacing: spacing,
        available: width - trailingWidth - minimumTrailingSpacing,
        overflowTrailingAdjustment: spacing - minimumTrailingSpacing
      )
    }
  }
#endif
