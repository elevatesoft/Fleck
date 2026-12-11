#if os(macOS)
  import AppKit
  import FleckCore
  import Foundation
  import Testing

  @testable import FleckApp

  @MainActor @Test func inlineDataIndexKeepsExactSourceCoordinatesAcrossEquivalentUnicode() throws {
    let index = InlineNoteDataIndex()
    let table = "| Week | Total |\n| --- | ---: |\n| North | 40 |"
    let chart = NoteTableChartSpec(
      kind: .bar, title: "Total", categoryHeader: "Week", valueHeader: "Total")
    let marker = try #require(chart.markdownMarker())
    let remainder = "\n\n" + table + "\n\n" + marker + "\n"
    let previous = "\u{00E9}" + remainder
    let current = "e\u{0301}" + remainder
    #expect(previous == current)

    let before = try #require(index.blocks(in: previous).first)
    let after = try #require(index.blocks(in: current).first)
    #expect(before.chart == chart)
    #expect(after.chart == chart)
    #expect(after.sourceRange.location == before.sourceRange.location + 1)
    let beforeChart = try #require(before.chartRange)
    let afterChart = try #require(after.chartRange)
    #expect(afterChart.location == beforeChart.location + 1)
    #expect(index.blocks(in: current) == [after])
  }

  @MainActor @Test func inlineDataIndexUsesSameUtf16RemappingForChartAndTableAnchors() {
    let index = InlineNoteDataIndex()
    let before = "First\n\n| A | B |\n| -- | -- |\n| 1 | 2 |\n"
    let after = "First ⇢ 🧪\n\n| A | B |\n| -- | -- |\n| 1 | 2 |\n"
    let beforeMarker = (before as NSString).range(of: "| 1 | 2 |")
    let afterMarker = (after as NSString).range(of: "| 1 | 2 |")

    let change = index.change(from: before, to: after)
    #expect(change.previousStart(of: afterMarker) == beforeMarker.location)
    #expect(change.remapMarkdownAnchor(beforeMarker.location) == afterMarker.location)
    #expect(index.change(from: "z" + before, to: after).previousStart(of: afterMarker)
      == beforeMarker.location + 1)
    #expect(index.change(from: before, to: after).previousStart(of: afterMarker)
      == beforeMarker.location)
  }

  @MainActor @Test func inlineChartPrefetchReachesAboveAndBelowWithoutWidening() {
    let viewport = NSRect(x: 14, y: 1_000, width: 600, height: 400)
    let approaching = InlineNoteChartLayout.prefetchFrame(for: viewport)
    #expect(approaching == NSRect(x: 14, y: 400, width: 600, height: 1_600))
    #expect(approaching.contains(viewport))
  }

  @MainActor @Test func inlineChartMaterializesOnlyOnce() {
    let viewport = InlineNoteChartViewport()
    #expect(!viewport.isMaterialized)
    #expect(viewport.materialize())
    #expect(viewport.isMaterialized)
    #expect(!viewport.materialize())
  }
#endif
