#if os(macOS)
  import CoreGraphics

  enum NoteTabCompression {
    static let spacing: CGFloat = 4
    static let horizontalInset: CGFloat = 10
    static let maximumTitleWidth: CGFloat = 160
    static let labelInset: CGFloat = 7
    static let accessorySpacing: CGFloat = 4
    static let pinWidth: CGFloat = 12
    static let sharedBadgeWidth: CGFloat = 13
    static let maximumTabWidth = maximumTitleWidth + labelInset * 2
      + pinWidth + sharedBadgeWidth + accessorySpacing * 2
    static let minimumWidth: CGFloat = 56
    static let minimumActiveWidth: CGFloat = 84
    static let overflowWidth: CGFloat = 48
    static let stripHeight: CGFloat = 44
    static let tabHeight: CGFloat = 28

    struct Result: Equatable {
      let visibleRange: Range<Int>
      let widths: [CGFloat]
      let hiddenCount: Int
    }

    static func intrinsicWidth(titleWidth: CGFloat, pinned: Bool, shared: Bool) -> CGFloat {
      min(titleWidth, maximumTitleWidth) + accessoryWidth(pinned: pinned, shared: shared)
    }

    static func titleWidth(tabWidth: CGFloat, pinned: Bool, shared: Bool) -> CGFloat {
      min(maximumTitleWidth, max(0, tabWidth - accessoryWidth(pinned: pinned, shared: shared)))
    }

    private static func accessoryWidth(pinned: Bool, shared: Bool) -> CGFloat {
      labelInset * 2
        + (pinned ? pinWidth + accessorySpacing : 0)
        + (shared ? sharedBadgeWidth + accessorySpacing : 0)
    }

    static func layout(
      count: Int,
      selectedIndex: Int?,
      availableWidth: CGFloat,
      intrinsicWidth: (Int) -> CGFloat
    ) -> Result {
      guard count > 0 else { return Result(visibleRange: 0..<0, widths: [], hiddenCount: 0) }

      let selected = selectedIndex.flatMap { (0..<count).contains($0) ? $0 : nil }
      let contentWidth = max(0, availableWidth - horizontalInset * 2)
      let firstMinimum = selected == nil ? minimumWidth : minimumActiveWidth
      if count == 1 {
        let width = min(contentWidth, max(firstMinimum, intrinsicWidth(0)))
        return Result(visibleRange: 0..<1, widths: [width], hiddenCount: 0)
      }
      let tabWithGap = minimumWidth + spacing
      let showAll = firstMinimum + CGFloat(count - 1) * tabWithGap <= contentWidth
      let triggerReserve = showAll ? 0 : overflowWidth + spacing
      let tabBudget = contentWidth - triggerReserve
      let visibleCount = showAll ? count
        : min(count - 1, 1 + Int(max(0, tabBudget - firstMinimum) / tabWithGap))
      let start = min(max((selected ?? 0) - visibleCount / 2, 0), count - visibleCount)
      let range = start..<(start + visibleCount)
      let widthBudget = max(0, tabBudget - CGFloat(visibleCount - 1) * spacing)
      let floors = range.map { $0 == selected ? minimumActiveWidth : minimumWidth }
      let preferred = zip(range, floors).map { max(intrinsicWidth($0), $1) }
      let widths: [CGFloat]
      if visibleCount == 1 {
        widths = [min(widthBudget, preferred[0])]
      } else if preferred.reduce(0, +) <= widthBudget {
        widths = preferred
      } else {
        let cap = compressionCap(preferred: preferred, floors: floors, budget: widthBudget)
        widths = zip(preferred, floors).map { max($1, min($0, cap)) }
      }
      return Result(visibleRange: range, widths: widths, hiddenCount: count - visibleCount)
    }

    private static func compressionCap(preferred: [CGFloat], floors: [CGFloat], budget: CGFloat) -> CGFloat {
      var events: [(width: CGFloat, growth: Int)] = []
      for (width, floor) in zip(preferred, floors) where width > floor {
        events.append((floor, 1))
        events.append((width, -1))
      }
      events.sort { $0.width < $1.width }
      var cap = minimumWidth
      var growing = 0
      var remaining = max(0, budget - floors.reduce(0, +))
      for event in events {
        let cost = (event.width - cap) * CGFloat(growing)
        if remaining < cost { return cap + remaining / CGFloat(growing) }
        remaining -= cost
        cap = event.width
        growing += event.growth
      }
      return cap
    }
  }
#endif
