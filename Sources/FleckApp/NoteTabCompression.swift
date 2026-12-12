#if os(macOS)
  import CoreGraphics

  enum NoteTabCompression {
    static let spacing: CGFloat = 4
    static let horizontalInset: CGFloat = 10
    static let preferredWidth: CGFloat = 130
    static let minimumWidth: CGFloat = 56
    static let minimumActiveWidth: CGFloat = 84
    static let overflowWidth: CGFloat = 48
    static let stripHeight: CGFloat = 44
    static let tabHeight: CGFloat = 28

    struct Result: Equatable {
      let visibleRange: Range<Int>
      let tabWidth: CGFloat
      let activeTabWidth: CGFloat
      let hiddenCount: Int
    }

    static func layout(
      count: Int,
      selectedIndex: Int?,
      availableWidth: CGFloat
    ) -> Result {
      guard count > 0 else {
        return Result(visibleRange: 0..<0, tabWidth: 0, activeTabWidth: 0, hiddenCount: 0)
      }

      let selected = selectedIndex.flatMap { (0..<count).contains($0) ? $0 : nil }
      let contentWidth = max(0, availableWidth - horizontalInset * 2)
      if count == 1 {
        let width = min(contentWidth, preferredWidth)
        return Result(visibleRange: 0..<1, tabWidth: width, activeTabWidth: width, hiddenCount: 0)
      }
      let firstMinimum = selected == nil ? minimumWidth : minimumActiveWidth
      let tabWithGap = minimumWidth + spacing
      let showAll = firstMinimum + CGFloat(count - 1) * tabWithGap <= contentWidth
      let triggerReserve = showAll ? 0 : overflowWidth + spacing
      let tabBudget = contentWidth - triggerReserve
      let visibleCount = showAll ? count
        : min(count - 1, 1 + Int(max(0, tabBudget - firstMinimum) / tabWithGap))
      let start = min(max((selected ?? 0) - visibleCount / 2, 0), count - visibleCount)
      let range = start..<(start + visibleCount)
      let widthBudget = max(0, tabBudget - CGFloat(visibleCount - 1) * spacing)
      let equalWidth = min(preferredWidth, widthBudget / CGFloat(visibleCount))
      let activeWidth = selected == nil ? equalWidth : min(widthBudget, max(equalWidth, minimumActiveWidth))
      return Result(
        visibleRange: range,
        tabWidth: visibleCount == 1 ? activeWidth
          : min(equalWidth, (widthBudget - activeWidth) / CGFloat(visibleCount - 1)),
        activeTabWidth: activeWidth,
        hiddenCount: count - visibleCount
      )
    }
  }
#endif
