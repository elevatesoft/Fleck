#if os(macOS)
  import Charts
  import FleckCore
  import SwiftUI

  /// Draws a table-backed chart. Chrome stays in theme neutrals so the plotted
  /// data is the only emphasized element; Signal adds one warm accent.
  @MainActor
  final class InlineNoteChartViewport: ObservableObject {
    @Published private(set) var isMaterialized = false

    @discardableResult
    func materialize() -> Bool {
      guard !isMaterialized else { return false }
      isMaterialized = true
      return true
    }
  }

  private enum InlineNoteChartViewportKey: EnvironmentKey {
    static let defaultValue: InlineNoteChartViewport? = nil
  }

  extension EnvironmentValues {
    var inlineNoteChartViewport: InlineNoteChartViewport? {
      get { self[InlineNoteChartViewportKey.self] }
      set { self[InlineNoteChartViewportKey.self] = newValue }
    }
  }

  private struct ViewportChartPlot<Plot: View>: View {
    @ObservedObject var viewport: InlineNoteChartViewport
    let height: CGFloat
    @ViewBuilder let plot: () -> Plot

    var body: some View {
      if viewport.isMaterialized {
        plot()
      } else {
        Color.clear
          .frame(height: height)
          .allowsHitTesting(false)
          .accessibilityHidden(true)
      }
    }
  }

  struct NoteChartPlot: View, Equatable {
    @Environment(\.inlineNoteChartViewport) private var viewport
    @Environment(\.fleckThemeSnapshot) private var theme
    let model: Model
    var height: CGFloat = 200
    var compactLabels = false
    var plotWidth: CGFloat = 420

    struct Mark: Identifiable, Equatable {
      let id: String
      let row: Int
      let key: String
      let seriesIndex: Int
      let series: String
      let value: Double
    }

    enum ValueFormat: Equatable {
      case plain
      case currency(String)
      case percent

      func value(_ number: Double) -> String {
        switch self {
        case .percent: return compact(number) + "%"
        case .currency(let symbol): return symbol + compact(number)
        case .plain: return compact(number)
        }
      }

      func axis(_ number: Double) -> String {
        switch self {
        case .percent: return compact(number) + "%"
        case .currency(let symbol): return symbol + compact(number)
        case .plain: return compact(number)
        }
      }

      private func compact(_ number: Double) -> String {
        let magnitude = abs(number)
        if magnitude >= 1_000_000_000 { return trimmed(number / 1_000_000_000) + "b" }
        if magnitude >= 1_000_000 { return trimmed(number / 1_000_000) + "m" }
        if magnitude >= 1_000 { return trimmed(number / 1_000) + "k" }
        return number.formatted(.number.precision(.fractionLength(0...2)))
      }

      private func trimmed(_ number: Double) -> String {
        number.formatted(.number.precision(.fractionLength(0...1)))
      }
    }

    struct Model: Equatable {
      let spec: NoteTableChartSpec
      let data: NoteTableChartData
      let marks: [Mark]
      let keys: [String]
      let format: ValueFormat
      let seriesFormats: [ValueFormat]

      init(
        spec: NoteTableChartSpec, data: NoteTableChartData, format: ValueFormat = .plain,
        seriesFormats: [ValueFormat] = []
      ) {
        self.spec = spec
        self.data = data
        self.format = format
        self.seriesFormats = seriesFormats
        keys = data.categories.indices.map(String.init)
        marks = data.series.enumerated().flatMap { seriesIndex, series in
          series.values.enumerated().compactMap { row, value in
            value.map {
              Mark(
                id: "\(seriesIndex)#\(row)", row: row, key: String(row),
                seriesIndex: seriesIndex, series: series.name, value: $0)
            }
          }
        }
      }

      init(spec: NoteTableChartSpec, data: NoteTableChartData, table: NoteMarkdownTable) {
        let formats = data.series.map { NoteChartPlot.valueFormat(in: table, header: $0.name) }
        self.init(spec: spec, data: data, format: formats.first ?? .plain, seriesFormats: formats)
      }

      func formattedValue(_ value: Double, series: Int) -> String {
        (seriesFormats.indices.contains(series) ? seriesFormats[series] : format).value(value)
      }
    }

    init(
      spec: NoteTableChartSpec, data: NoteTableChartData, height: CGFloat = 200,
      compactLabels: Bool = false, plotWidth: CGFloat = 420
    ) {
      self.init(
        model: Model(spec: spec, data: data), height: height, compactLabels: compactLabels,
        plotWidth: plotWidth)
    }

    init(model: Model, height: CGFloat = 200, compactLabels: Bool = false, plotWidth: CGFloat = 420) {
      self.model = model
      self.height = height
      self.compactLabels = compactLabels
      self.plotWidth = plotWidth
    }

    nonisolated static func == (left: NoteChartPlot, right: NoteChartPlot) -> Bool {
      left.model == right.model && left.height == right.height
        && left.compactLabels == right.compactLabels && left.plotWidth == right.plotWidth
    }

    nonisolated static func valueFormat(in table: NoteMarkdownTable, header: String) -> ValueFormat {
      guard let column = table.headers.firstIndex(of: header) else { return .plain }
      for row in table.rows.prefix(30) where row.indices.contains(column) {
        let text = row[column].trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { continue }
        if let first = text.first, "$€£¥".contains(first) { return .currency(String(first)) }
        if text.hasSuffix("%") { return .percent }
      }
      return .plain
    }

    private var ink: Color { theme.color(.textPrimary) }

    private var secondary: Color { ink.opacity(0.45) }

    private var signal: Color { NoteChartPlot.signal(for: theme.colorScheme) }

    private var background: Color { theme.color(.editorOpaque) }

    static func signal(for scheme: ColorScheme) -> Color {
      scheme == .dark
        ? Color(red: 0.89, green: 0.647, blue: 0.282)
        : Color(red: 0.722, green: 0.455, blue: 0.102)
    }

    var seriesColors: [Color] {
      NoteChartPlot.colors(
        palette: model.spec.palette, count: model.data.series.count, ink: ink, signal: signal)
    }

    static func colors(
      palette: NoteTableChartSpec.Palette, count: Int, ink: Color, signal: Color
    ) -> [Color] {
      let inks = [ink, ink.opacity(0.45), ink.opacity(0.3), ink.opacity(0.62)]
      if palette == .signal && count > 1 { return Array(([signal] + inks).prefix(count)) }
      return Array(inks.prefix(max(count, 1)))
    }

    private func seriesColor(_ index: Int) -> Color {
      let colors = seriesColors
      return colors[index % colors.count]
    }

    private func color(_ mark: Mark) -> Color {
      if model.spec.kind == .stacked {
        return mark.seriesIndex == model.data.series.count - 1 ? ink : secondary
      }
      if model.spec.palette == .signal, model.data.series.count == 1 {
        return mark.row == model.data.categories.count - 1 ? signal : ink
      }
      return seriesColor(mark.seriesIndex)
    }

    private func label(_ row: Int) -> String {
      guard model.data.categories.indices.contains(row) else { return "" }
      let text = model.data.categories[row]
      return text.isEmpty ? "Row \(row + 1)" : text
    }

    private func axisLabel(_ row: Int) -> String {
      let text = label(row)
      guard compactLabels, let first = text.first, NoteChartPlot.isMonthLike(text) else {
        return text
      }
      return String(first)
    }

    static func isMonthLike(_ text: String) -> Bool {
      let first = text.lowercased()
        .split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "/" || $0 == "." })
        .first.map(String.init) ?? text.lowercased()
      return [
        "jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "sept", "oct", "nov",
        "dec", "january", "february", "march", "april", "june", "july", "august", "september",
        "october", "november", "december",
      ].contains(first)
    }

    private var labelKeys: [String] {
      let count = model.keys.count
      guard count > 0 else { return [] }
      let maximum = max(1, Int(plotWidth / 54))
      let step = max(1, Int(ceil(Double(count) / Double(maximum))))
      var result = Array(stride(from: 0, to: count, by: step)).map(String.init)
      if let last = model.keys.last, result.last != last {
        if let previous = result.last.flatMap(Int.init), count - 1 - previous < max(1, step / 2) {
          result.removeLast()
        }
        result.append(model.keys[count - 1])
      }
      return result
    }

    private var bandWidth: CGFloat {
      let usable = max(120, plotWidth - 44)
      return usable / CGFloat(max(model.keys.count, 1))
    }

    private var barWidth: CGFloat {
      let series = model.data.series.count
      if model.spec.kind == .stacked || series == 1 {
        return min(28, max(4, bandWidth * 0.55))
      }
      let count = CGFloat(series)
      let perBar = (bandWidth * 0.9 - 4 * (count - 1)) / count
      return min(28, max(3, perBar))
    }

    var body: some View {
      Group {
        if let viewport {
          ViewportChartPlot(viewport: viewport, height: height) { plot }
        } else {
          plot
        }
      }
      .accessibilityElement(children: .contain)
      .accessibilityLabel(NoteChartPlot.summary(spec: model.spec, data: model.data))
    }

    @ViewBuilder
    private var plot: some View {
      if model.spec.kind == .donut {
        donut
      } else {
        cartesian
      }
    }

    private var yValues: [Double] {
      if model.spec.kind == .stacked {
        return model.data.categories.indices.map { row in
          model.data.series.reduce(0) { $0 + max(0, $1.values[row] ?? 0) }
        } + model.data.categories.indices.map { row in
          model.data.series.reduce(0) { $0 + min(0, $1.values[row] ?? 0) }
        }
      }
      return model.marks.map(\.value)
    }

    private var yTicks: [Double] {
      let values = yValues
      guard !values.isEmpty else { return [0, 1, 2, 3, 4] }
      var lower = values.min() ?? 0
      var upper = values.max() ?? 1
      if model.spec.startsAtZero {
        lower = min(lower, 0)
        upper = max(upper, 0)
      }
      if lower == upper { upper = lower + 1 }
      var step = NoteChartPlot.niceStep((upper - lower) / 4)
      for _ in 0..<6 {
        let low = floor(lower / step) * step
        let high = low + step * 4
        if high >= upper { return (0...4).map { low + Double($0) * step } }
        step = NoteChartPlot.niceStep(step * 1.5)
      }
      let fallback = (upper - lower) / 4
      return (0...4).map { lower + Double($0) * fallback }
    }

    private var yDomain: ClosedRange<Double> {
      (yTicks.first ?? 0)...(yTicks.last ?? 1)
    }

    static func niceStep(_ raw: Double) -> Double {
      guard raw.isFinite, raw > 0 else { return 1 }
      let base = pow(10, floor(log10(raw)))
      for multiplier in [1.0, 1.5, 2.0, 2.5, 3.0, 4.0, 5.0, 6.0, 8.0, 10.0]
      where raw <= multiplier * base {
        return multiplier * base
      }
      return 10 * base
    }

    private func valuePosition(_ mark: Mark) -> AnnotationPosition {
      mark.value < 0 ? .bottom : .top
    }

    private func showsValue(_ mark: Mark) -> Bool {
      guard model.spec.showsValues else { return false }
      switch model.spec.kind {
      case .bar: return true
      case .stacked: return mark.seriesIndex == model.data.series.count - 1
      case .line: return true
      case .area, .donut: return false
      }
    }

    private func valueText(_ mark: Mark) -> some View {
      let highlighted = model.spec.palette == .signal && model.data.series.count == 1
        && mark.row == model.data.categories.count - 1
      return Text(model.format.value(mark.value))
        .font(.system(size: 10, weight: .medium).monospacedDigit())
        .foregroundStyle(highlighted ? signal : theme.color(.textSecondary))
        .accessibilityHidden(true)
    }

    private var cartesian: some View {
      Chart {
        if model.spec.kind == .area {
          ForEach(model.marks) { mark in
            AreaMark(
              x: .value("Label", mark.key), y: .value("Value", mark.value),
              series: .value("Series", mark.series), stacking: .unstacked
            )
            .foregroundStyle(seriesColor(mark.seriesIndex).opacity(0.18))
            .interpolationMethod(.catmullRom)
            .accessibilityHidden(true)
          }
        }
        ForEach(model.marks) { mark in
          switch model.spec.kind {
          case .bar:
            if model.data.series.count > 1 {
              BarMark(
                x: .value("Label", mark.key), y: .value("Value", mark.value),
                width: .fixed(barWidth)
              )
              .foregroundStyle(color(mark))
              .position(by: .value("Series", String(mark.seriesIndex)))
              .cornerRadius(3)
              .accessibilityLabel("\(label(mark.row)), \(mark.series)")
              .accessibilityValue(NoteChartPlot.format(mark.value))
            } else {
              BarMark(
                x: .value("Label", mark.key), y: .value("Value", mark.value),
                width: .fixed(barWidth)
              )
              .foregroundStyle(color(mark))
              .cornerRadius(3)
              .annotation(position: valuePosition(mark), spacing: 6) {
                if showsValue(mark) { valueText(mark) }
              }
              .accessibilityLabel("\(label(mark.row)), \(mark.series)")
              .accessibilityValue(NoteChartPlot.format(mark.value))
            }
          case .stacked:
            BarMark(
              x: .value("Label", mark.key), y: .value("Value", mark.value),
              width: .fixed(barWidth)
            )
            .foregroundStyle(color(mark))
            .cornerRadius(3)
            .annotation(position: .top, spacing: 6) {
              if showsValue(mark) { valueText(mark) }
            }
            .accessibilityLabel("\(label(mark.row)), \(mark.series)")
            .accessibilityValue(NoteChartPlot.format(mark.value))
          case .area, .line, .donut:
            LineMark(
              x: .value("Label", mark.key), y: .value("Value", mark.value),
              series: .value("Series", mark.series)
            )
            .foregroundStyle(seriesColor(mark.seriesIndex))
            .interpolationMethod(.catmullRom)
            .lineStyle(
              StrokeStyle(
                lineWidth: 2, dash: mark.seriesIndex == 0 ? [] : [4, 3]))
            .accessibilityLabel("\(label(mark.row)), \(mark.series)")
            .accessibilityValue(NoteChartPlot.format(mark.value))
          }
        }
        if model.spec.kind == .line {
          ForEach(model.marks) { mark in
            PointMark(x: .value("Label", mark.key), y: .value("Value", mark.value))
              .symbol(Circle())
              .symbolSize(52)
              .foregroundStyle(background)
              .accessibilityHidden(true)
            PointMark(x: .value("Label", mark.key), y: .value("Value", mark.value))
              .symbol(Circle().strokeBorder(lineWidth: 1.5))
              .symbolSize(52)
              .foregroundStyle(seriesColor(mark.seriesIndex))
              .accessibilityHidden(true)
            if model.spec.kind == .line, showsValue(mark) {
              PointMark(x: .value("Label", mark.key), y: .value("Value", mark.value))
                .symbolSize(0)
                .annotation(position: .top, spacing: 4) { valueText(mark) }
                .accessibilityHidden(true)
            }
          }
        }
      }
      .chartLegend(.hidden)
      .chartXScale(domain: model.keys)
      .chartYScale(domain: yDomain)
      .chartXAxis {
        AxisMarks(values: labelKeys) { value in
          AxisValueLabel(anchor: .top) {
            if let key = value.as(String.self).flatMap(Int.init) {
              Text(axisLabel(key))
                .font(.system(size: 10.5))
                .foregroundStyle(theme.color(.caption))
            }
          }
        }
      }
      .chartYAxis {
        AxisMarks(position: .leading, values: yTicks) { value in
          AxisGridLine(stroke: StrokeStyle(lineWidth: 1))
            .foregroundStyle(ink.opacity(0.05))
          AxisValueLabel(anchor: .trailing) {
            if let number = value.as(Double.self) {
              Text(model.format.axis(number))
                .font(.system(size: 10))
                .foregroundStyle(theme.color(.caption))
            }
          }
        }
      }
      .chartOverlay { proxy in
        if model.spec.kind == .line || model.spec.kind == .area {
          NoteChartGuide(model: model, colors: seriesColors, proxy: proxy)
        }
      }
      .frame(height: height)
    }

    /// Resolves a pointer position against the plot's real key positions. The
    /// returned index is the key whose plotted point is nearest the pointer.
    static func hoverIndex(at point: CGPoint, plot: CGRect, positions: [CGFloat?]) -> Int? {
      guard plot.width > 0, plot.contains(point) else { return nil }
      var best: (index: Int, distance: CGFloat)?
      for (index, position) in positions.enumerated() {
        guard let position else { continue }
        let distance = abs(position - (point.x - plot.minX))
        if best.map({ distance < $0.distance }) ?? true { best = (index, distance) }
      }
      return best?.index
    }

    /// Places the tooltip above the anchored point, below it when the plot's top
    /// leaves no room, and horizontally inside the plot's quiet margin.
    nonisolated static func tooltipCenter(
      anchor: CGPoint, tooltipSize: CGSize, plot: CGRect, inset: CGFloat = 6, gap: CGFloat = 10
    ) -> CGPoint {
      guard plot.width > 0, plot.height > 0, tooltipSize.width > 0, tooltipSize.height > 0 else {
        return anchor
      }
      let x: CGFloat
      if tooltipSize.width + inset * 2 >= plot.width {
        x = plot.midX
      } else {
        x = min(
          max(anchor.x, plot.minX + inset + tooltipSize.width / 2),
          plot.maxX - inset - tooltipSize.width / 2)
      }
      let y: CGFloat
      if tooltipSize.height + inset * 2 >= plot.height {
        y = plot.midY
      } else if anchor.y - gap - tooltipSize.height >= plot.minY + inset {
        y = anchor.y - gap - tooltipSize.height / 2
      } else if anchor.y + gap + tooltipSize.height <= plot.maxY - inset {
        y = anchor.y + gap + tooltipSize.height / 2
      } else {
        y = min(
          max(anchor.y, plot.minY + inset + tooltipSize.height / 2),
          plot.maxY - inset - tooltipSize.height / 2)
      }
      return CGPoint(x: x, y: y)
    }

    private struct TooltipPlacement: Layout {
      let anchor: CGPoint
      let plot: CGRect

      func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
      }

      func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let tooltip = subviews.first else { return }
        let ideal = tooltip.sizeThatFits(.unspecified)
        let width = min(ideal.width, max(0, plot.width - 12))
        let size = tooltip.sizeThatFits(ProposedViewSize(width: width, height: nil))
        let center = NoteChartPlot.tooltipCenter(anchor: anchor, tooltipSize: size, plot: plot)
        tooltip.place(
          at: CGPoint(x: bounds.minX + center.x, y: bounds.minY + center.y),
          anchor: .center, proposal: ProposedViewSize(size))
      }
    }

    private struct NoteChartGuide: View {
      @Environment(\.fleckThemeSnapshot) private var theme
      let model: Model
      let colors: [Color]
      let proxy: ChartProxy
      @State private var selection: Selection?

      struct Selection: Equatable {
        var row: Int
        var series: Int
      }

      private var ink: Color { theme.color(.textPrimary) }

      var body: some View {
        GeometryReader { geometry in
          let plot = plotFrame(in: geometry)
          let positions = model.keys.map { proxy.position(forX: $0) }
          ZStack(alignment: .topLeading) {
            Rectangle()
              .fill(.clear)
              .contentShape(Rectangle())
              .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                  let next = hoverSelection(at: point, positions: positions, in: plot)
                  if next != selection { selection = next }
                case .ended:
                  if selection != nil { selection = nil }
                }
              }
            if let selection, let anchorPoint = anchor(for: selection, in: plot) {
              Rectangle()
                .fill(ink.opacity(0.1))
                .frame(width: 1, height: plot.height)
                .position(x: anchorPoint.x, y: plot.midY)
                .allowsHitTesting(false)
              TooltipPlacement(anchor: anchorPoint, plot: plot) {
                tooltip(row: selection.row)
              }
              .allowsHitTesting(false)
            }
          }
        }
        .accessibilityHidden(true)
      }

      private func plotFrame(in geometry: GeometryProxy) -> CGRect {
        proxy.plotFrame.map { geometry[$0] } ?? .zero
      }

      private func hoverSelection(
        at point: CGPoint, positions: [CGFloat?], in plot: CGRect
      ) -> Selection? {
        guard let row = NoteChartPlot.hoverIndex(at: point, plot: plot, positions: positions)
        else { return nil }
        let target = point.y - plot.minY
        var nearest: (series: Int, distance: CGFloat)?
        for (index, series) in model.data.series.enumerated() {
          guard series.values.indices.contains(row), let value = series.values[row],
            let y = proxy.position(forY: value)
          else { continue }
          let distance = abs(y - target)
          if nearest.map({ distance < $0.distance }) ?? true {
            nearest = (index, distance)
          }
        }
        return Selection(row: row, series: nearest?.series ?? 0)
      }

      private func anchor(for selection: Selection, in plot: CGRect) -> CGPoint? {
        guard plot.width > 0, model.keys.indices.contains(selection.row),
          let x = proxy.position(forX: model.keys[selection.row])
        else { return nil }
        var value: Double?
        if model.data.series.indices.contains(selection.series) {
          let values = model.data.series[selection.series].values
          if values.indices.contains(selection.row) { value = values[selection.row] }
        }
        if value == nil {
          value = model.data.series.lazy.compactMap {
            $0.values.indices.contains(selection.row) ? $0.values[selection.row] : nil
          }.first
        }
        guard let value, let y = proxy.position(forY: value) else { return nil }
        return CGPoint(x: plot.minX + x, y: plot.minY + y)
      }

      private struct TooltipEntry: Identifiable {
        let id: Int
        let name: String
        let value: Double
      }

      private func tooltip(row: Int) -> some View {
        let entries: [TooltipEntry] = model.data.series.enumerated().compactMap {
          index, series in
          guard series.values.indices.contains(row), let value = series.values[row] else {
            return nil
          }
          return TooltipEntry(id: index, name: series.name, value: value)
        }
        let showsSeriesNames = model.data.series.count > 1
        return VStack(alignment: .leading, spacing: showsSeriesNames ? 3 : 1) {
          Text(label(row))
            .font(.system(size: 10.5))
            .foregroundStyle(theme.color(.caption))
            .lineLimit(1)
          if showsSeriesNames {
            ForEach(entries) { entry in
              HStack(spacing: 6) {
                Capsule()
                  .fill(colors[entry.id % colors.count])
                  .frame(width: 8, height: 2)
                Text(entry.name)
                  .font(.system(size: 10.5))
                  .foregroundStyle(theme.color(.textSecondary))
                  .lineLimit(1)
                  .frame(maxWidth: 130, alignment: .leading)
                Text(model.formattedValue(entry.value, series: entry.id))
                  .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                  .foregroundStyle(ink)
                  .lineLimit(1)
              }
            }
          } else if let entry = entries.first {
            Text(model.formattedValue(entry.value, series: entry.id))
              .font(.system(size: 12, weight: .semibold).monospacedDigit())
              .foregroundStyle(ink)
              .lineLimit(1)
          }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(theme.color(.raised), in: RoundedRectangle(cornerRadius: 6))
        .overlay {
          RoundedRectangle(cornerRadius: 6).strokeBorder(ink.opacity(0.08), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.13), radius: 6, y: 2)
      }

      private func label(_ row: Int) -> String {
        guard model.data.categories.indices.contains(row) else { return "" }
        let text = model.data.categories[row]
        return text.isEmpty ? "Row \(row + 1)" : text
      }
    }

    private var donut: some View {
      let values = model.data.series.first?.values ?? []
      let slices = values.enumerated().compactMap { row, value in
        value.map {
          Mark(
            id: String(row), row: row, key: String(row), seriesIndex: 0,
            series: label(row), value: $0)
        }
      }.filter { $0.value > 0 }
      let total = slices.reduce(0) { $0 + $1.value }
      let colors = donutColors(slices.count)
      let size = min(170, max(120, height))
      let thickness = 1 - 56 / size
      return HStack(alignment: .center, spacing: 18) {
        Chart(Array(slices.enumerated()), id: \.element.id) { index, slice in
          SectorMark(
            angle: .value("Value", slice.value), innerRadius: .ratio(thickness),
            angularInset: 1.35
          )
          .foregroundStyle(colors[index])
          .accessibilityLabel(label(slice.row))
          .accessibilityValue(NoteChartPlot.percent(slice.value, of: total))
        }
        .chartLegend(.hidden)
        .chartBackground { _ in
          VStack(spacing: 1) {
            Text(model.format.axis(total))
              .font(.system(size: 22, weight: .semibold).monospacedDigit())
              .foregroundStyle(ink)
            Text(model.data.series.first?.name ?? "")
              .font(.system(size: 10.5))
              .foregroundStyle(theme.color(.caption))
              .lineLimit(1)
          }
          .padding(.horizontal, size * 0.22)
        }
        .frame(width: size, height: size)
        VStack(alignment: .leading, spacing: 7) {
          ForEach(Array(slices.prefix(8).enumerated()), id: \.element.id) { index, slice in
            HStack(spacing: 7) {
              RoundedRectangle(cornerRadius: 2).fill(colors[index]).frame(width: 8, height: 8)
              Text(label(slice.row))
                .font(.system(size: 12.5))
                .foregroundStyle(ink)
                .lineLimit(1)
              Spacer(minLength: 8)
              Text(NoteChartPlot.percent(slice.value, of: total))
                .font(.system(size: 11.5).monospacedDigit())
                .foregroundStyle(theme.color(.caption))
            }
          }
          if slices.count > 8 {
            Text("\(slices.count - 8) more")
              .font(.system(size: 11))
              .foregroundStyle(theme.color(.caption))
          }
        }
        .frame(maxWidth: 220)
        .accessibilityHidden(true)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .frame(height: height)
    }

    private func donutColors(_ count: Int) -> [Color] {
      let base = model.spec.palette == .signal
        ? [signal, ink, ink.opacity(0.55), ink.opacity(0.32), ink.opacity(0.2)]
        : [ink, ink.opacity(0.7), ink.opacity(0.5), ink.opacity(0.32), ink.opacity(0.18)]
      return (0..<max(count, 1)).map { base[$0 % base.count] }
    }

    static func format(_ value: Double) -> String {
      if abs(value) >= 1e8 || (value != 0 && abs(value) < 0.01) {
        return value.formatted(.number.notation(.scientific).precision(.significantDigits(1...4)))
      }
      return value.formatted(.number.precision(.fractionLength(0...2)))
    }

    static func axisFormat(_ value: Double) -> String {
      value.formatted(.number.notation(.compactName).precision(.significantDigits(1...3)))
    }

    static func percent(_ value: Double, of total: Double) -> String {
      guard total > 0 else { return "0%" }
      return (value / total).formatted(.percent.precision(.fractionLength(0)))
    }

    /// One sentence a screen reader can speak instead of walking every mark.
    static func summary(spec: NoteTableChartSpec, data: NoteTableChartData) -> String {
      let count = data.categories.count
      let unit = switch spec.kind {
      case .donut: "slices"
      case .bar, .stacked: "bars"
      case .line, .area: "points"
      }
      var parts = ["\(spec.title), \(spec.kind.title.lowercased()) chart, \(count) \(unit)"]
      if let first = data.series.first {
        let pairs = first.values.enumerated().compactMap { row, value in
          value.map { (data.categories[row].isEmpty ? "Row \(row + 1)" : data.categories[row], $0) }
        }
        if pairs.count > 1, let high = pairs.max(by: { $0.1 < $1.1 }),
          let low = pairs.min(by: { $0.1 < $1.1 })
        {
          parts.append("Highest \(high.0), \(format(high.1))")
          parts.append("Lowest \(low.0), \(format(low.1))")
        }
      }
      if data.series.count > 1 {
        parts.append("Series: " + data.series.map(\.name).joined(separator: ", "))
      }
      return parts.joined(separator: ". ") + "."
    }
  }

  /// Legend chips for multi-series charts.
  struct NoteChartLegend: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    let names: [String]
    let colors: [Color]
    var lineSeries = false

    var body: some View {
      HStack(spacing: 12) {
        ForEach(Array(names.enumerated()), id: \.offset) { index, name in
          HStack(spacing: 5) {
            if lineSeries {
              Capsule()
                .fill(colors.indices.contains(index) ? colors[index] : theme.color(.caption))
                .frame(width: 10, height: 2)
            } else {
              RoundedRectangle(cornerRadius: 2)
                .fill(colors.indices.contains(index) ? colors[index] : theme.color(.caption))
                .frame(width: 8, height: 8)
            }
            Text(name)
              .font(.system(size: 11.5))
              .foregroundStyle(theme.color(.textSecondary))
              .lineLimit(1)
          }
        }
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("Legend: " + names.joined(separator: ", "))
    }
  }
#endif
