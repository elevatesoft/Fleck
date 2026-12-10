import CoreGraphics
import FleckCore
import Foundation
import Testing

@testable import FleckApp

@MainActor
@Test func hoverResolvesThePointNearestThePointer() {
  let positions: [CGFloat?] = [30, 90, 150, 210, 270, 330]
  let plot = CGRect(x: 52, y: 8, width: 360, height: 150)
  func resolved(_ x: CGFloat, y: CGFloat = 80) -> Int? {
    NoteChartPlot.hoverIndex(
      at: CGPoint(x: x, y: y), plot: plot, positions: positions)
  }

  #expect(resolved(382) == 5)
  #expect(resolved(411.5) == 5)
  #expect(resolved(52.5) == 0)
  #expect(resolved(52 + 270) == 4)
  #expect(resolved(51) == nil)
  #expect(resolved(52, y: 4) == nil)
  #expect(
    NoteChartPlot.hoverIndex(
      at: CGPoint(x: 52, y: 80), plot: plot, positions: [nil, nil]) == nil)
}

@MainActor
@Test(arguments: [3, 6, 12, 60])
func trailingPointHoverSelectsTheLastKey(count: Int) {
  let plot = CGRect(x: 40, y: 10, width: 360, height: 150)
  let band = plot.width / CGFloat(count)
  let positions: [CGFloat?] = (0..<count).map { band * (CGFloat($0) + 0.5) }
  func resolved(_ x: CGFloat) -> Int? {
    NoteChartPlot.hoverIndex(at: CGPoint(x: x, y: 90), plot: plot, positions: positions)
  }

  #expect(resolved(plot.minX + band * (CGFloat(count) - 0.5)) == count - 1)
  #expect(resolved(plot.maxX - 0.5) == count - 1)
  #expect(resolved(plot.minX + band / 2) == 0)
  for key in 0..<count {
    let inside = plot.minX + band * (CGFloat(key) + 0.75)
    #expect(
      NoteChartPlot.hoverIndex(
        at: CGPoint(x: inside, y: 90), plot: plot, positions: positions) == key)
  }
}

@MainActor
private func trailingMonthModel(kind: NoteTableChartSpec.Kind) throws -> NoteChartPlot.Model {
  let table = NoteMarkdownTable(
    headers: ["Month", "Revenue"],
    rows: [
      ["Jul", "1720"], ["Aug", "2400"], ["Sep", "2210"],
      ["Oct", "3120"], ["Nov", "4100"], ["Dec", "5530"],
    ],
    alignments: [.leading, .trailing])
  let spec = NoteTableChartSpec(
    kind: kind, title: "Revenue by month", categoryHeader: "Month",
    valueHeaders: ["Revenue"])
  let data = try spec.data(in: table).get()
  return NoteChartPlot.Model(spec: spec, data: data, format: .currency("$"))
}

@MainActor
@Test(arguments: [NoteTableChartSpec.Kind.line, .area])
func lineAndAreaChartsResolveHoverAtTheTrailingMonth(
  kind: NoteTableChartSpec.Kind
) throws {
  let model = try trailingMonthModel(kind: kind)
  #expect(model.keys.count == 6)
  let values = try #require(model.data.series.first).values
  #expect(values.count == 6)
  #expect(values[5] == 5530)
  #expect(model.data.categories[5] == "Dec")

  let plot = CGRect(x: 44, y: 12, width: 360, height: 148)
  let band = plot.width / CGFloat(model.keys.count)
  let positions: [CGFloat?] = model.keys.indices.map { band * (CGFloat($0) + 0.5) }
  let trailing = CGPoint(x: plot.minX + band * 5.5, y: plot.midY)

  #expect(NoteChartPlot.hoverIndex(at: trailing, plot: plot, positions: positions) == 5)
  #expect(
    NoteChartPlot.hoverIndex(
      at: CGPoint(x: plot.maxX - 0.5, y: plot.midY), plot: plot,
      positions: positions) == 5)
}

@MainActor
@Test func tooltipAnchorsToThePointAndStaysInsideThePlot() {
  let plot = CGRect(x: 40, y: 10, width: 360, height: 150)
  let size = CGSize(width: 96, height: 36)

  let interior = NoteChartPlot.tooltipCenter(
    anchor: CGPoint(x: 180, y: 100), tooltipSize: size, plot: plot)
  #expect(interior == CGPoint(x: 180, y: 100 - 10 - 18))

  let nearTop = NoteChartPlot.tooltipCenter(
    anchor: CGPoint(x: 180, y: 22), tooltipSize: size, plot: plot)
  #expect(nearTop.y == CGFloat(50))

  let trailing = NoteChartPlot.tooltipCenter(
    anchor: CGPoint(x: 396, y: 100), tooltipSize: size, plot: plot)
  #expect(trailing.x == plot.maxX - 6 - size.width / 2)

  for x in stride(from: plot.minX, through: plot.maxX, by: 24) {
    for y in stride(from: plot.minY, through: plot.maxY, by: 24) {
      let center = NoteChartPlot.tooltipCenter(
        anchor: CGPoint(x: x, y: y), tooltipSize: size, plot: plot)
      #expect(center.x - size.width / 2 >= plot.minX)
      #expect(center.x + size.width / 2 <= plot.maxX)
      #expect(center.y - size.height / 2 >= plot.minY)
      #expect(center.y + size.height / 2 <= plot.maxY)
    }
  }
}

@MainActor
@Test func oversizedTooltipCentersInThePlot() {
  let plot = CGRect(x: 0, y: 0, width: 200, height: 120)

  let wide = NoteChartPlot.tooltipCenter(
    anchor: CGPoint(x: 10, y: 60), tooltipSize: CGSize(width: 240, height: 30),
    plot: plot)
  #expect(wide.x == plot.midX)

  let tall = NoteChartPlot.tooltipCenter(
    anchor: CGPoint(x: 100, y: 60), tooltipSize: CGSize(width: 80, height: 150),
    plot: plot)
  #expect(tall.y == plot.midY)

  let unmeasured = NoteChartPlot.tooltipCenter(
    anchor: CGPoint(x: 30, y: 40), tooltipSize: .zero, plot: plot)
  #expect(unmeasured == CGPoint(x: 30, y: 40))
}

@MainActor
@Test func tooltipValuesUseTheFormatOfEachSeries() throws {
  let table = NoteMarkdownTable(
    headers: ["Month", "Revenue", "Margin"],
    rows: [["Jul", "$100", "20%"], ["Aug", "", "30%"]],
    alignments: [.none, .trailing, .trailing]
  )
  let spec = NoteTableChartSpec(
    kind: .line, title: "Performance", categoryHeader: "Month", valueHeaders: ["Revenue", "Margin"]
  )
  let model = NoteChartPlot.Model(spec: spec, data: try spec.data(in: table).get(), table: table)
  #expect(model.formattedValue(100, series: 0) == "$100")
  #expect(model.formattedValue(20, series: 1) == "20%")
  #expect(model.formattedValue(30, series: 1) == "30%")
}
