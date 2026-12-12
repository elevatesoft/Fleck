#if os(macOS)
  import CoreGraphics
  import Testing

  @testable import FleckApp

  private func usedStripWidth(_ result: NoteTabCompression.Result) -> CGFloat {
    let count = result.visibleRange.count
    guard count > 0 else { return 0 }
    let gaps = CGFloat(max(0, count - 1)) * NoteTabCompression.spacing
    let trigger =
      result.hiddenCount > 0
      ? NoteTabCompression.overflowWidth + NoteTabCompression.spacing
      : 0
    return result.tabWidth * CGFloat(count - 1) + result.activeTabWidth + gaps + trigger
      + NoteTabCompression.horizontalInset * 2
  }

  @Test func paperWidthsKeepAllSixTabsVisible() {
    let wide = NoteTabCompression.layout(
      count: 6, selectedIndex: 2, availableWidth: 768)
    #expect(wide.visibleRange == 0..<6)
    #expect(abs(wide.tabWidth - (768 - 20 - 20) / 6.0) < 0.001)
    #expect(wide.activeTabWidth == wide.tabWidth)
    #expect(wide.hiddenCount == 0)

    for width: CGFloat in [568, 416] {
      let layout = NoteTabCompression.layout(
        count: 6, selectedIndex: 2, availableWidth: width)
      #expect(layout.visibleRange == 0..<6)
      #expect(layout.hiddenCount == 0)
      #expect(abs(usedStripWidth(layout) - width) < 0.001)
      #expect(layout.tabWidth >= NoteTabCompression.minimumWidth)
      #expect(layout.tabWidth < NoteTabCompression.preferredWidth)
      if width == 568 {
        #expect(layout.activeTabWidth == layout.tabWidth)
      } else {
        #expect(layout.activeTabWidth == 84)
        #expect(abs(layout.tabWidth - 58.4) < 0.001)
      }
    }
  }

  @Test func narrowPaperWidthCentersThreeTabsOnSelection() {
    let layout = NoteTabCompression.layout(
      count: 8, selectedIndex: 4, availableWidth: 305)
    #expect(layout.visibleRange == 3..<6)
    #expect(layout.hiddenCount == 5)
    #expect(layout.tabWidth == 70.5)
    #expect(layout.activeTabWidth == 84)
    #expect(abs(usedStripWidth(layout) - 305) < 0.001)
  }

  @Test func exactFitHonorsBothMinimumsBeforeOverflowing() {
    let layout = NoteTabCompression.layout(
      count: 3, selectedIndex: 1, availableWidth: 224)
    #expect(layout.visibleRange == 0..<3)
    #expect(layout.tabWidth == 56)
    #expect(layout.activeTabWidth == 84)
    #expect(layout.hiddenCount == 0)
  }

  @Test func naturalWidthsStayWhenRoomAllows() {
    let layout = NoteTabCompression.layout(
      count: 4, selectedIndex: 0, availableWidth: 900)
    #expect(layout.visibleRange == 0..<4)
    #expect(layout.tabWidth == 130)
    #expect(layout.activeTabWidth == layout.tabWidth)
    #expect(usedStripWidth(layout) == 552)
    #expect(layout.hiddenCount == 0)
    let compressed = NoteTabCompression.layout(count: 4, selectedIndex: 0, availableWidth: 551)
    #expect(compressed.tabWidth == 129.75)
    #expect(compressed.activeTabWidth == compressed.tabWidth)
    #expect(compressed.hiddenCount == 0)
  }

  @Test func emptyInputProducesEmptyLayout() {
    let layout = NoteTabCompression.layout(
      count: 0, selectedIndex: nil, availableWidth: 320)
    #expect(layout.visibleRange == 0..<0)
    #expect(layout.tabWidth == 0)
    #expect(layout.hiddenCount == 0)
  }

  @Test func noSelectionUsesLeadingWindow() {
    let layout = NoteTabCompression.layout(
      count: 6, selectedIndex: nil, availableWidth: 320)
    #expect(layout.visibleRange == 0..<4)
    #expect(layout.hiddenCount == 2)
    #expect(layout.tabWidth == 59)
    #expect(abs(usedStripWidth(layout) - 320) < 0.001)
  }

  @Test func outOfBoundsSelectionFallsBackToLeadingWindow() {
    let layout = NoteTabCompression.layout(
      count: 6, selectedIndex: 99, availableWidth: 320)
    #expect(layout.visibleRange == 0..<4)
    #expect(layout.hiddenCount == 2)
    #expect(layout.tabWidth == 59)
  }

  @Test func exactFitBoundaryAvoidsOverflowAtOnePoint() {
    let fitted = NoteTabCompression.layout(
      count: 2, selectedIndex: 0, availableWidth: 164)
    #expect(fitted.visibleRange == 0..<2)
    #expect(fitted.tabWidth == 56)
    #expect(fitted.activeTabWidth == 84)
    #expect(fitted.hiddenCount == 0)

    let overflowing = NoteTabCompression.layout(
      count: 2, selectedIndex: 0, availableWidth: 163)
    #expect(overflowing.visibleRange == 0..<1)
    #expect(overflowing.activeTabWidth == 91)
    #expect(overflowing.hiddenCount == 1)
    #expect(usedStripWidth(overflowing) == 163)
  }

  @Test func triggerReservesOverflowAndGap() {
    let triggerFits = NoteTabCompression.layout(
      count: 2, selectedIndex: 0, availableWidth: 156)
    #expect(triggerFits.visibleRange == 0..<1)
    #expect(triggerFits.activeTabWidth == 84)
    #expect(triggerFits.hiddenCount == 1)
    #expect(abs(usedStripWidth(triggerFits) - 156) < 0.001)

    let noFloorFits = NoteTabCompression.layout(
      count: 2, selectedIndex: 0, availableWidth: 155)
    #expect(noFloorFits.visibleRange == 0..<1)
    #expect(noFloorFits.activeTabWidth == 83)
    #expect(noFloorFits.hiddenCount == 1)
    #expect(abs(usedStripWidth(noFloorFits) - 155) < 0.001)
  }

  @Test func soleTabShrinksWithoutTrigger() {
    for selected: Int? in [0, nil] {
      let layout = NoteTabCompression.layout(
        count: 1, selectedIndex: selected, availableWidth: 100)
      #expect(layout.visibleRange == 0..<1)
      #expect(layout.tabWidth == 80)
      #expect(layout.hiddenCount == 0)
    }
  }

  @Test func narrowEdgeReturnsZeroWidthTabWithinAvailableWidth() {
    let supported = NoteTabCompression.layout(
      count: 6, selectedIndex: 3, availableWidth: 72)
    #expect(supported.visibleRange == 3..<4)
    #expect(supported.tabWidth == 0)
    #expect(supported.hiddenCount == 5)
    #expect(abs(usedStripWidth(supported) - 72) < 0.001)

    let impossible = NoteTabCompression.layout(
      count: 6, selectedIndex: 3, availableWidth: 60)
    #expect(impossible.visibleRange == 3..<4)
    #expect(impossible.tabWidth == 0)
    #expect(impossible.hiddenCount == 5)
  }

  @Test func largeInputKeepsActiveTabAndConsistentCounts() {
    let layout = NoteTabCompression.layout(
      count: 200, selectedIndex: 137, availableWidth: 900)
    #expect(layout.visibleRange == 131..<144)
    #expect(layout.hiddenCount == 187)
    #expect(layout.tabWidth == 58)
    #expect(layout.activeTabWidth == 84)
    #expect(abs(usedStripWidth(layout) - 900) < 0.001)
  }

  @Test func layoutNeverExceedsAvailableWidthAboveTriggerThreshold() {
    for width in stride(from: CGFloat(72), through: 800, by: 7) {
      let layout = NoteTabCompression.layout(
        count: 6, selectedIndex: 2, availableWidth: width)
      #expect(layout.hiddenCount == 6 - layout.visibleRange.count)
      #expect(layout.visibleRange.contains(2))
      #expect(layout.tabWidth >= 0)
      #expect(layout.activeTabWidth >= layout.tabWidth)
      #expect(usedStripWidth(layout) <= width + 0.001)
    }
  }
#endif
