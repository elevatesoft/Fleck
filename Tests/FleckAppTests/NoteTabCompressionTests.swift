#if os(macOS)
  import AppKit
  import CoreGraphics
  import SwiftUI
  import Testing

  @testable import FleckApp

  private func testLayout(
    intrinsicWidths: [CGFloat], selectedIndex: Int?, availableWidth: CGFloat
  ) -> NoteTabCompression.Result {
    NoteTabCompression.layout(count: intrinsicWidths.count, selectedIndex: selectedIndex,
      availableWidth: availableWidth) { intrinsicWidths[$0] }
  }

  private func usedStripWidth(_ result: NoteTabCompression.Result) -> CGFloat {
    let count = result.visibleRange.count
    guard count > 0 else { return 0 }
    let gaps = CGFloat(max(0, count - 1)) * NoteTabCompression.spacing
    let trigger =
      result.hiddenCount > 0
      ? NoteTabCompression.overflowWidth + NoteTabCompression.spacing
      : 0
    return result.widths.reduce(0, +) + gaps + trigger
      + NoteTabCompression.horizontalInset * 2
  }

  @Test func paperWidthsKeepAllSixTabsVisible() {
    let wide = testLayout(
      intrinsicWidths: Array(repeating: 130, count: 6), selectedIndex: 2, availableWidth: 768)
    #expect(wide.visibleRange == 0..<6)
    #expect(wide.widths == [120.75, 120.75, 124.25, 120.75, 120.75, 120.75])
    #expect(wide.hiddenCount == 0)

    for width: CGFloat in [568, 416] {
      let layout = testLayout(
        intrinsicWidths: Array(repeating: 130, count: 6), selectedIndex: 2, availableWidth: width)
      #expect(layout.visibleRange == 0..<6)
      #expect(layout.hiddenCount == 0)
      #expect(abs(usedStripWidth(layout) - width) < 0.001)
      #expect(layout.widths.allSatisfy { $0 >= NoteTabCompression.minimumWidth })
      #expect(layout.widths.allSatisfy { $0 < 130 })
      let scale = (width - 40 - 364) / 416
      #expect(abs(layout.widths[0] - (56 + 74 * scale)) < 0.001)
      #expect(abs(layout.widths[2] - (84 + 46 * scale)) < 0.001)
    }
  }

  @Test func narrowPaperWidthCentersThreeTabsOnSelection() {
    let layout = testLayout(
      intrinsicWidths: Array(repeating: 130, count: 8), selectedIndex: 4, availableWidth: 305)
    #expect(layout.visibleRange == 3..<6)
    #expect(layout.hiddenCount == 5)
    #expect(abs(layout.widths[0] - 67.06186) < 0.001)
    #expect(abs(layout.widths[1] - 90.87629) < 0.001)
    #expect(layout.widths[0] == layout.widths[2])
    #expect(abs(usedStripWidth(layout) - 305) < 0.001)
  }

  @Test func exactFitHonorsBothMinimumsBeforeOverflowing() {
    let layout = testLayout(
      intrinsicWidths: Array(repeating: 130, count: 3), selectedIndex: 1, availableWidth: 224)
    #expect(layout.visibleRange == 0..<3)
    #expect(layout.widths == [56, 84, 56])
    #expect(layout.widths.contains(84))
    #expect(layout.hiddenCount == 0)
  }

  @Test func naturalWidthsStayWhenRoomAllows() {
    let intrinsicWidths: [CGFloat] = [70, 160, 100, 130]
    let layout = testLayout(
      intrinsicWidths: intrinsicWidths, selectedIndex: 0, availableWidth: 900)
    #expect(layout.visibleRange == 0..<4)
    #expect(layout.widths == [84, 160, 100, 130])
    #expect(usedStripWidth(layout) == 506)
    #expect(layout.hiddenCount == 0)

    for width: CGFloat in [496, 456, 296] {
      let compressed = testLayout(
        intrinsicWidths: intrinsicWidths, selectedIndex: 0, availableWidth: width)
      let scale = (width - 32 - 252) / 222
      #expect(compressed.widths == [84, 56 + 104 * scale, 56 + 44 * scale, 56 + 74 * scale])
      #expect(abs(usedStripWidth(compressed) - width) < 0.001)
      #expect(compressed.hiddenCount == 0)
    }
  }

  @Test func intrinsicWidthKeepsShortTabsRoomyAndCapsTheWholePill() {
    #expect(NoteTabCompression.intrinsicWidth(titleWidth: 12, pinned: true, shared: true) == 108)
    #expect(NoteTabCompression.intrinsicWidth(titleWidth: 80, pinned: false, shared: false) == 116)
    #expect(NoteTabCompression.intrinsicWidth(titleWidth: 80, pinned: true, shared: true) == 146)
    #expect(NoteTabCompression.intrinsicWidth(titleWidth: 160, pinned: true, shared: false) == 196)
    #expect(NoteTabCompression.intrinsicWidth(titleWidth: 280, pinned: true, shared: true) == 196)
    #expect(NoteTabCompression.titleWidth(tabWidth: 108, pinned: true, shared: true) == 61)
  }

  @Test func overflowOnlyMeasuresVisibleTabs() {
    var measured: [Int] = []
    let result = NoteTabCompression.layout(count: 200, selectedIndex: 137, availableWidth: 305) {
      measured.append($0)
      return 130
    }
    #expect(result.visibleRange == 136..<139)
    #expect(measured == Array(result.visibleRange))
  }

  @Test @MainActor func compressedTitlesUseTheLongestFittingPrefixAtTheTabFloors() {
    let cases: [(title: String, tabWidth: CGFloat, shared: Bool, active: Bool)] = [
      ("Roadmap", 84, true, true),
      ("Untitled", 56, true, false),
      ("Synthetic tab 5", 56, false, false),
    ]
    let fonts: [FleckUIFont] = [.system, FleckUIFont(fontName: "AvenirNext-Regular"), FleckUIFont(fontName: "Menlo-Regular")]
    for font in fonts {
      for fixture in cases {
        let measurer = font.textMeasurer(size: 13, weight: fixture.active ? .medium : .regular)
        let budget = NoteTabCompression.titleWidth(tabWidth: fixture.tabWidth, pinned: false, shared: fixture.shared)
        let title = measurer.tailTruncated(fixture.title, to: budget)
        #expect(title.hasSuffix("…"))
        #expect(measurer.metrics(title).width <= budget)
        let rendered = NSHostingView(rootView: Text(title)
          .font(font.font(size: 13, weight: fixture.active ? .medium : .regular))
          .fixedSize(horizontal: true, vertical: false))
        #expect(rendered.fittingSize.width <= budget + 0.5)
        let prefix = title.dropLast()
        let remaining = fixture.title.dropFirst(prefix.count)
        if let next = remaining.first(where: { !$0.isWhitespace }) {
          let separator = remaining.first?.isWhitespace == true ? " " : ""
          let oneCharacterMore = String(prefix) + separator + String(next) + "…"
          #expect(measurer.metrics(oneCharacterMore).width > budget)
        }
      }
    }
  }

  @Test @MainActor func selectedTabKeepsItsFullTitleAtThePreferredWidthOfTheRegularWeight() {
    let fonts: [FleckUIFont] = [.system, FleckUIFont(fontName: "AvenirNext-Regular"), FleckUIFont(fontName: "Menlo-Regular")]
    for font in fonts {
      let regular = font.textMeasurer(size: 13, weight: .regular)
      let medium = font.textMeasurer(size: 13, weight: .medium)
      for pinned in [false, true] {
        for shared in [false, true] {
          for length in 1...60 {
            let title = String(repeating: "Mw ", count: length).trimmingCharacters(in: .whitespaces)
            let regularWidth = regular.metrics(title).width
            guard regularWidth <= NoteTabCompression.maximumTitleWidth,
              medium.metrics(title).width <= NoteTabCompression.maximumTitleWidth
            else { continue }
            let preferred = NoteTabCompression.intrinsicWidth(
              titleWidth: regularWidth, pinned: pinned, shared: shared)
            guard preferred < NoteTabCompression.maximumTabWidth else { continue }
            let budget = NoteTabCompression.titleWidth(tabWidth: preferred, pinned: pinned, shared: shared)
            #expect(regular.tailTruncated(title, to: budget) == title)
            #expect(medium.tailTruncated(title, to: budget) == title)
          }
        }
      }
    }
  }

  @Test func fittingATitleKeepsWholeGraphemesAndLeavesFittingTitlesAlone() {
    let measurer = FleckUIFont.system.textMeasurer(size: 13, weight: .regular)
    let prefix = "e\u{301}"
    let budget = measurer.metrics(prefix + "…").width
    #expect(measurer.tailTruncated(prefix + "xample", to: budget) == prefix + "…")
    #expect(measurer.tailTruncated("Short", to: 100) == "Short")
    #expect(measurer.tailTruncated("Short", to: 0).isEmpty)
  }

  @Test func emptyInputProducesEmptyLayout() {
    let layout = testLayout(
      intrinsicWidths: Array(repeating: 130, count: 0), selectedIndex: nil, availableWidth: 320)
    #expect(layout.visibleRange == 0..<0)
    #expect(layout.widths.isEmpty)
    #expect(layout.hiddenCount == 0)
  }

  @Test func noSelectionUsesLeadingWindow() {
    let layout = testLayout(
      intrinsicWidths: Array(repeating: 130, count: 6), selectedIndex: nil, availableWidth: 320)
    #expect(layout.visibleRange == 0..<4)
    #expect(layout.hiddenCount == 2)
    #expect(layout.widths == [59, 59, 59, 59])
    #expect(abs(usedStripWidth(layout) - 320) < 0.001)
  }

  @Test func outOfBoundsSelectionFallsBackToLeadingWindow() {
    let layout = testLayout(
      intrinsicWidths: Array(repeating: 130, count: 6), selectedIndex: 99, availableWidth: 320)
    #expect(layout.visibleRange == 0..<4)
    #expect(layout.hiddenCount == 2)
    #expect(layout.widths == [59, 59, 59, 59])
  }

  @Test func exactFitBoundaryAvoidsOverflowAtOnePoint() {
    let fitted = testLayout(
      intrinsicWidths: Array(repeating: 130, count: 2), selectedIndex: 0, availableWidth: 164)
    #expect(fitted.visibleRange == 0..<2)
    #expect(fitted.widths == [84, 56])
    #expect(fitted.hiddenCount == 0)

    let overflowing = testLayout(
      intrinsicWidths: Array(repeating: 130, count: 2), selectedIndex: 0, availableWidth: 163)
    #expect(overflowing.visibleRange == 0..<1)
    #expect(overflowing.widths == [91])
    #expect(overflowing.hiddenCount == 1)
    #expect(usedStripWidth(overflowing) == 163)
  }

  @Test func triggerReservesOverflowAndGap() {
    let triggerFits = testLayout(
      intrinsicWidths: Array(repeating: 130, count: 2), selectedIndex: 0, availableWidth: 156)
    #expect(triggerFits.visibleRange == 0..<1)
    #expect(triggerFits.widths == [84])
    #expect(triggerFits.hiddenCount == 1)
    #expect(abs(usedStripWidth(triggerFits) - 156) < 0.001)

    let noFloorFits = testLayout(
      intrinsicWidths: Array(repeating: 130, count: 2), selectedIndex: 0, availableWidth: 155)
    #expect(noFloorFits.visibleRange == 0..<1)
    #expect(noFloorFits.widths == [83])
    #expect(noFloorFits.hiddenCount == 1)
    #expect(abs(usedStripWidth(noFloorFits) - 155) < 0.001)
  }

  @Test func soleTabShrinksWithoutTrigger() {
    for selected: Int? in [0, nil] {
      let layout = testLayout(
        intrinsicWidths: Array(repeating: 130, count: 1), selectedIndex: selected, availableWidth: 100)
      #expect(layout.visibleRange == 0..<1)
      #expect(layout.widths == [80])
      #expect(layout.hiddenCount == 0)
    }
  }

  @Test func narrowEdgeReturnsZeroWidthTabWithinAvailableWidth() {
    let supported = testLayout(
      intrinsicWidths: Array(repeating: 130, count: 6), selectedIndex: 3, availableWidth: 72)
    #expect(supported.visibleRange == 3..<4)
    #expect(supported.widths == [0])
    #expect(supported.hiddenCount == 5)
    #expect(abs(usedStripWidth(supported) - 72) < 0.001)

    let impossible = testLayout(
      intrinsicWidths: Array(repeating: 130, count: 6), selectedIndex: 3, availableWidth: 60)
    #expect(impossible.visibleRange == 3..<4)
    #expect(impossible.widths == [0])
    #expect(impossible.hiddenCount == 5)
  }

  @Test func largeInputKeepsActiveTabAndConsistentCounts() {
    let layout = testLayout(
      intrinsicWidths: Array(repeating: 130, count: 200), selectedIndex: 137, availableWidth: 900)
    #expect(layout.visibleRange == 131..<144)
    #expect(layout.hiddenCount == 187)
    #expect(abs(layout.widths[0] - (56 + 74 * (24.0 / 934))) < 0.001)
    #expect(abs(layout.widths[6] - (84 + 46 * (24.0 / 934))) < 0.001)
    #expect(abs(usedStripWidth(layout) - 900) < 0.001)
  }

  @Test func layoutNeverExceedsAvailableWidthAboveTriggerThreshold() {
    for width in stride(from: CGFloat(72), through: 800, by: 7) {
      let layout = testLayout(
        intrinsicWidths: Array(repeating: 130, count: 6), selectedIndex: 2, availableWidth: width)
      #expect(layout.hiddenCount == 6 - layout.visibleRange.count)
      #expect(layout.visibleRange.contains(2))
      #expect(layout.widths.allSatisfy { $0 >= 0 })
      #expect(layout.widths[2 - layout.visibleRange.lowerBound] >= layout.widths[0])
      #expect(usedStripWidth(layout) <= width + 0.001)
    }
  }
#endif
