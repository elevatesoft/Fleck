#if os(macOS)
  import CoreGraphics
  import Testing

  @testable import FleckApp

  private let sixTabWidths: [CGFloat] = [124, 96, 148, 92, 112, 104]

  private func usedStripWidth(_ result: NoteTabCompression.Result) -> CGFloat {
    let gaps = CGFloat(max(0, result.widths.count - 1)) * NoteTabCompression.spacing
    let trigger =
      result.hiddenCount > 0
      ? NoteTabCompression.overflowWidth + NoteTabCompression.spacing
      : 0
    return result.widths.reduce(0, +) + gaps + trigger
      + NoteTabCompression.horizontalInset * 2
  }

  @Test func paperWidthsKeepAllSixTabsVisible() {
    let wide = NoteTabCompression.layout(
      preferredWidths: sixTabWidths, selectedIndex: 2, availableWidth: 768)
    #expect(wide.visibleRange == 0..<6)
    #expect(wide.widths == sixTabWidths)
    #expect(wide.hiddenCount == 0)

    for width: CGFloat in [568, 416] {
      let layout = NoteTabCompression.layout(
        preferredWidths: sixTabWidths, selectedIndex: 2, availableWidth: width)
      #expect(layout.visibleRange == 0..<6)
      #expect(layout.hiddenCount == 0)
      #expect(layout.widths.count == 6)
      #expect(abs(usedStripWidth(layout) - width) < 0.001)
      for (index, tabWidth) in layout.widths.enumerated() {
        let floor =
          index == 2
          ? NoteTabCompression.minimumActiveWidth
          : NoteTabCompression.minimumInactiveWidth
        #expect(tabWidth >= floor)
        #expect(tabWidth <= sixTabWidths[index])
      }
    }
  }

  @Test func narrowPaperWidthCentersThreeTabsOnSelection() {
    let layout = NoteTabCompression.layout(
      preferredWidths: sixTabWidths, selectedIndex: 2, availableWidth: 320)
    #expect(layout.visibleRange == 1..<4)
    #expect(layout.hiddenCount == 3)
    let expected: [CGFloat] = [68.571428571, 104.114285714, 67.314285714]
    for (width, target) in zip(layout.widths, expected) {
      #expect(abs(width - target) < 0.001)
    }
    #expect(abs(usedStripWidth(layout) - 320) < 0.001)
  }

  @Test func preferredWidthsClampUpToRoleFloors() {
    let layout = NoteTabCompression.layout(
      preferredWidths: [40, 40, 40], selectedIndex: 1, availableWidth: 300)
    #expect(layout.visibleRange == 0..<3)
    #expect(layout.widths == [56, 84, 56])
    #expect(layout.hiddenCount == 0)
  }

  @Test func naturalWidthsStayWhenRoomAllows() {
    let layout = NoteTabCompression.layout(
      preferredWidths: [140, 90], selectedIndex: 0, availableWidth: 400)
    #expect(layout.visibleRange == 0..<2)
    #expect(layout.widths == [140, 90])
    #expect(layout.hiddenCount == 0)
  }

  @Test func emptyInputProducesEmptyLayout() {
    let layout = NoteTabCompression.layout(
      preferredWidths: [], selectedIndex: nil, availableWidth: 320)
    #expect(layout.visibleRange == 0..<0)
    #expect(layout.widths.isEmpty)
    #expect(layout.hiddenCount == 0)
  }

  @Test func noSelectionUsesLeadingWindow() {
    let layout = NoteTabCompression.layout(
      preferredWidths: sixTabWidths, selectedIndex: nil, availableWidth: 320)
    #expect(layout.visibleRange == 0..<4)
    #expect(layout.hiddenCount == 2)
    #expect(layout.widths.count == 4)
    for (index, width) in layout.widths.enumerated() {
      #expect(width >= NoteTabCompression.minimumInactiveWidth)
      #expect(width <= sixTabWidths[index])
    }
    #expect(abs(usedStripWidth(layout) - 320) < 0.001)
  }

  @Test func outOfBoundsSelectionFallsBackToLeadingWindow() {
    let layout = NoteTabCompression.layout(
      preferredWidths: sixTabWidths, selectedIndex: 99, availableWidth: 320)
    #expect(layout.visibleRange == 0..<4)
    #expect(layout.hiddenCount == 2)
    #expect(layout.widths.count == 4)
    #expect(layout.widths.allSatisfy { $0 >= NoteTabCompression.minimumInactiveWidth })
  }

  @Test func exactFitBoundaryAvoidsOverflowAtOnePoint() {
    let fitted = NoteTabCompression.layout(
      preferredWidths: [84, 56], selectedIndex: 0, availableWidth: 164)
    #expect(fitted.visibleRange == 0..<2)
    #expect(fitted.widths == [84, 56])
    #expect(fitted.hiddenCount == 0)

    let overflowing = NoteTabCompression.layout(
      preferredWidths: [84, 56], selectedIndex: 0, availableWidth: 163)
    #expect(overflowing.visibleRange == 0..<1)
    #expect(overflowing.widths == [84])
    #expect(overflowing.hiddenCount == 1)
  }

  @Test func triggerReservesOverflowAndGap() {
    let triggerFits = NoteTabCompression.layout(
      preferredWidths: [84, 56], selectedIndex: 0, availableWidth: 156)
    #expect(triggerFits.visibleRange == 0..<1)
    #expect(triggerFits.widths == [84])
    #expect(triggerFits.hiddenCount == 1)
    #expect(abs(usedStripWidth(triggerFits) - 156) < 0.001)

    let noFloorFits = NoteTabCompression.layout(
      preferredWidths: [84, 56], selectedIndex: 0, availableWidth: 155)
    #expect(noFloorFits.visibleRange == 0..<1)
    #expect(noFloorFits.widths == [83])
    #expect(noFloorFits.hiddenCount == 1)
    #expect(abs(usedStripWidth(noFloorFits) - 155) < 0.001)
  }

  @Test func soleTabShrinksWithoutTrigger() {
    for selected: Int? in [0, nil] {
      let layout = NoteTabCompression.layout(
        preferredWidths: [120], selectedIndex: selected, availableWidth: 100)
      #expect(layout.visibleRange == 0..<1)
      #expect(layout.widths == [80])
      #expect(layout.hiddenCount == 0)
    }
  }

  @Test func narrowEdgeReturnsZeroWidthTabWithinAvailableWidth() {
    let supported = NoteTabCompression.layout(
      preferredWidths: sixTabWidths, selectedIndex: 3, availableWidth: 72)
    #expect(supported.visibleRange == 3..<4)
    #expect(supported.widths == [0])
    #expect(supported.hiddenCount == 5)
    #expect(abs(usedStripWidth(supported) - 72) < 0.001)

    let impossible = NoteTabCompression.layout(
      preferredWidths: sixTabWidths, selectedIndex: 3, availableWidth: 60)
    #expect(impossible.visibleRange == 3..<4)
    #expect(impossible.widths == [0])
    #expect(impossible.hiddenCount == 5)
    #expect(impossible.widths.allSatisfy { $0 >= 0 })
  }

  @Test func largeInputKeepsActiveTabAndConsistentCounts() {
    let widths = (0..<200).map { 40 + CGFloat(($0 % 7) * 10) }
    let layout = NoteTabCompression.layout(
      preferredWidths: widths, selectedIndex: 137, availableWidth: 900)
    #expect(layout.visibleRange == 131..<144)
    #expect(layout.widths.count == 13)
    #expect(layout.hiddenCount == 187)
    #expect(layout.widths[6] == NoteTabCompression.minimumActiveWidth)
    for (offset, tabIndex) in layout.visibleRange.enumerated() where tabIndex != 137 {
      let natural = max(widths[tabIndex], NoteTabCompression.minimumInactiveWidth)
      #expect(layout.widths[offset] >= NoteTabCompression.minimumInactiveWidth)
      #expect(layout.widths[offset] <= natural)
    }
    #expect(abs(usedStripWidth(layout) - 900) < 0.001)
  }

  @Test func layoutNeverExceedsAvailableWidthAboveTriggerThreshold() {
    for width in stride(from: CGFloat(72), through: 800, by: 7) {
      let layout = NoteTabCompression.layout(
        preferredWidths: sixTabWidths, selectedIndex: 2, availableWidth: width)
      #expect(layout.widths.count == layout.visibleRange.count)
      #expect(layout.hiddenCount == sixTabWidths.count - layout.visibleRange.count)
      #expect(layout.visibleRange.contains(2))
      #expect(layout.widths.allSatisfy { $0 >= 0 })
      #expect(usedStripWidth(layout) <= width + 0.001)
    }
  }
#endif
