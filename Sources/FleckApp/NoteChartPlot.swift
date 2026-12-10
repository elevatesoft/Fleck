#if os(macOS)
  import Charts
  import FleckCore
  import SwiftUI

  /// Draws a table-backed chart. Chrome stays in theme neutrals so the plotted
  /// data is the only emphasized element; Signal adds one warm accent.
  struct NoteChartPlot: View, Equatable {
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

      init(spec: NoteTableChartSpec, data: NoteTableChartData, format: ValueFormat = .plain) {
        self.spec = spec
        self.data = data
        self.format = format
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
        if model.spec.kind == .donut {
          donut
        } else {
          cartesian
        }
      }
      .accessibilityElement(children: .contain)
      .accessibilityLabel(NoteChartPlot.summary(spec: model.spec, data: model.data))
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
      .overlay {
        if model.spec.kind == .line || model.spec.kind == .area {
          NoteChartGuide(model: model)
        }
      }
      .frame(height: height)
    }

    private struct NoteChartGuide: View {
      @Environment(\.fleckThemeSnapshot) private var theme
      let model: Model
      @State private var row: Int?

      private var ink: Color { theme.color(.textPrimary) }

      var body: some View {
        GeometryReader { geometry in
          ZStack(alignment: .top) {
            Color.clear
              .contentShape(Rectangle())
              .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                  let next = row(at: point, in: geometry.size)
                  if next != row { row = next }
                case .ended:
                  if row != nil { row = nil }
                }
              }
            if let row {
              pill(row: row)
                .padding(.top, 2)
            }
          }
        }
        .accessibilityHidden(true)
      }

      private func row(at point: CGPoint, in size: CGSize) -> Int? {
        let count = model.keys.count
        guard count > 0, size.width > 0 else { return nil }
        let leading = min(44, size.width * 0.2)
        let width = size.width - leading - 8
        guard width > 0, point.x >= leading, point.x <= leading + width else { return nil }
        let offset = (point.x - leading) / width * CGFloat(count)
        return min(max(Int(offset), 0), count - 1)
      }

      private func pill(row: Int) -> some View {
        let value = model.data.series.first.flatMap { series in
          series.values.indices.contains(row) ? series.values[row] : nil
        }
        return VStack(alignment: .leading, spacing: 1) {
          Text("\(label(row)) · \(model.data.series.first?.name ?? "")")
            .font(.system(size: 10.5))
            .foregroundStyle(theme.color(.caption))
          if let value {
            Text(model.format.value(value))
              .font(.system(size: 12, weight: .semibold).monospacedDigit())
              .foregroundStyle(ink)
          }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(theme.color(.sidebar), in: RoundedRectangle(cornerRadius: 6))
        .overlay {
          RoundedRectangle(cornerRadius: 6).strokeBorder(ink.opacity(0.06), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.16), radius: 5, y: 2)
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
