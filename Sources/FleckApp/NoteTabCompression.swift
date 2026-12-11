#if os(macOS)
  import CoreGraphics

  enum NoteTabCompression {
    static let spacing: CGFloat = 4
    static let horizontalInset: CGFloat = 10
    static let minimumInactiveWidth: CGFloat = 56
    static let minimumActiveWidth: CGFloat = 84
    static let overflowWidth: CGFloat = 48
    static let stripHeight: CGFloat = 44
    static let tabHeight: CGFloat = 28

    struct Result: Equatable {
      let visibleRange: Range<Int>
      let widths: [CGFloat]
      let hiddenCount: Int
    }

    static func layout(
      preferredWidths: [CGFloat],
      selectedIndex: Int?,
      availableWidth: CGFloat
    ) -> Result {
      let count = preferredWidths.count
      guard count > 0 else {
        return Result(visibleRange: 0..<0, widths: [], hiddenCount: 0)
      }

      let selected = selectedIndex.flatMap { (0..<count).contains($0) ? $0 : nil }
      let contentWidth = max(0, availableWidth - horizontalInset * 2)
      let firstFloor = selected == nil ? minimumInactiveWidth : minimumActiveWidth
      if count == 1 {
        return Result(
          visibleRange: 0..<1,
          widths: [min(contentWidth, max(firstFloor, preferredWidths[0]))],
          hiddenCount: 0
        )
      }
      let additionalTab = minimumInactiveWidth + spacing
      let showAll = firstFloor + CGFloat(count - 1) * additionalTab <= contentWidth
      let triggerReserve = showAll ? 0 : overflowWidth + spacing
      let tabBudget = contentWidth - triggerReserve
      let visibleCount = showAll ? count
        : min(count - 1, 1 + Int(max(0, tabBudget - firstFloor) / additionalTab))
      let start = min(max((selected ?? 0) - visibleCount / 2, 0), count - visibleCount)
      let range = start..<(start + visibleCount)
      let widthBudget = max(0, tabBudget - CGFloat(visibleCount - 1) * spacing)
      let floorSum = firstFloor + CGFloat(visibleCount - 1) * minimumInactiveWidth
      if widthBudget < floorSum {
        return Result(visibleRange: range, widths: [widthBudget], hiddenCount: count - visibleCount)
      }

      var naturalSum: CGFloat = 0
      for index in range {
        naturalSum += max(preferredWidths[index], minimumWidth(at: index, selected: selected))
      }
      guard naturalSum > widthBudget else {
        return Result(
          visibleRange: range,
          widths: range.map {
            max(preferredWidths[$0], minimumWidth(at: $0, selected: selected))
          },
          hiddenCount: count - visibleCount
        )
      }

      let scale = (widthBudget - floorSum) / (naturalSum - floorSum)
      let widths = range.map { index -> CGFloat in
        let floor = minimumWidth(at: index, selected: selected)
        let natural = max(preferredWidths[index], floor)
        return floor + (natural - floor) * scale
      }
      return Result(visibleRange: range, widths: widths, hiddenCount: count - visibleCount)
    }

    private static func minimumWidth(at index: Int, selected: Int?) -> CGFloat {
      index == selected ? minimumActiveWidth : minimumInactiveWidth
    }

  }
#endif
