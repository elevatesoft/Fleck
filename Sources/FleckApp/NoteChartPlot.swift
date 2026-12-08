#if os(macOS)
  import Charts
  import FleckCore
  import SwiftUI

  /// Draws a table-backed chart. Chrome stays in theme neutrals so the plotted
  /// data is the only emphasized element; Signal adds one warm accent.
  struct NoteChartPlot: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    let spec: NoteTableChartSpec
    let data: NoteTableChartData
    var height: CGFloat = 190
    var compactLabels = false

    private struct Mark: Identifiable {
      let id: String
      let row: Int
      let key: String
      let seriesIndex: Int
      let series: String
      let value: Double
    }

    private var marks: [Mark] {
      data.series.enumerated().flatMap { seriesIndex, series in
        series.values.enumerated().compactMap { row, value in
          value.map {
            Mark(
              id: "\(seriesIndex)#\(row)", row: row, key: String(row), seriesIndex: seriesIndex,
              series: series.name, value: $0)
          }
        }
      }
    }

    private var keys: [String] { data.categories.indices.map(String.init) }

    private var ink: Color { theme.color(.textPrimary) }

    private var signal: Color { NoteChartPlot.signal(for: theme.colorScheme) }

    static func signal(for scheme: ColorScheme) -> Color {
      scheme == .dark
        ? Color(red: 0.89, green: 0.647, blue: 0.282)
        : Color(red: 0.722, green: 0.455, blue: 0.102)
    }

    var seriesColors: [Color] {
      NoteChartPlot.colors(
        palette: spec.palette, count: data.series.count, ink: ink, signal: signal)
    }

    static func colors(
      palette: NoteTableChartSpec.Palette, count: Int, ink: Color, signal: Color
    ) -> [Color] {
      let inks = [ink, ink.opacity(0.5), ink.opacity(0.28), ink.opacity(0.75)]
      if palette == .signal && count > 1 { return Array(([signal] + inks).prefix(count)) }
      return Array(inks.prefix(max(count, 1)))
    }

    private func color(_ mark: Mark) -> Color {
      if spec.palette == .signal, data.series.count == 1 {
        return mark.row == data.categories.count - 1 ? signal : ink
      }
      let colors = seriesColors
      return colors[mark.seriesIndex % colors.count]
    }

    private func label(_ row: Int) -> String {
      guard data.categories.indices.contains(row) else { return "" }
      let text = data.categories[row].isEmpty ? "Row \(row + 1)" : data.categories[row]
      return text
    }

    private var labelKeys: [String] {
      let step = max(1, Int(ceil(Double(keys.count) / (compactLabels ? 6 : 8))))
      var result = Array(stride(from: 0, to: keys.count, by: step)).map(String.init)
      if let last = keys.last, result.last != last { result.append(last) }
      return result
    }

    var body: some View {
      Group {
        if spec.kind == .donut {
          donut
        } else {
          cartesian
        }
      }
      .accessibilityElement(children: .contain)
      .accessibilityLabel(NoteChartPlot.summary(spec: spec, data: data))
    }

    private var yDomain: ClosedRange<Double> {
      var values: [Double]
      if spec.kind == .stacked {
        values = data.categories.indices.map { row in
          data.series.reduce(0) { $0 + max(0, $1.values[row] ?? 0) }
        } + data.categories.indices.map { row in
          data.series.reduce(0) { $0 + min(0, $1.values[row] ?? 0) }
        }
      } else {
        values = marks.map(\.value)
      }
      var lower = values.min() ?? 0, upper = values.max() ?? 1
      if spec.startsAtZero { lower = min(lower, 0); upper = max(upper, 0) }
      if lower == upper { return (lower - 1)...(upper + 1) }
      let room = (upper - lower) * (spec.showsValues ? 0.14 : 0.06)
      return (spec.startsAtZero && lower == 0 ? 0 : lower - room)...(upper + room)
    }

    private var cartesian: some View {
      Chart(marks) { mark in
        switch spec.kind {
        case .bar:
          BarMark(
            x: .value("Label", mark.key), y: .value("Value", mark.value),
            width: .ratio(data.series.count > 1 ? 0.8 : 0.55)
          )
            .foregroundStyle(color(mark))
            .position(by: .value("Series", String(mark.seriesIndex)))
            .cornerRadius(3)
            .annotation(position: mark.value < 0 ? .bottom : .top, spacing: 3) {
              if spec.showsValues { valueText(mark.value, color: color(mark)) }
            }
            .accessibilityLabel("\(label(mark.row)), \(mark.series)")
            .accessibilityValue(NoteChartPlot.format(mark.value))
        case .stacked:
          BarMark(
            x: .value("Label", mark.key), y: .value("Value", mark.value), width: .ratio(0.55)
          )
            .foregroundStyle(color(mark))
            .cornerRadius(2)
            .accessibilityLabel("\(label(mark.row)), \(mark.series)")
            .accessibilityValue(NoteChartPlot.format(mark.value))
        case .area:
          AreaMark(
            x: .value("Label", mark.key), y: .value("Value", mark.value),
            series: .value("Series", String(mark.seriesIndex)), stacking: .unstacked
          )
          .foregroundStyle(color(mark).opacity(mark.seriesIndex == 0 ? 0.16 : 0.1))
          .interpolationMethod(.monotone)
          LineMark(
            x: .value("Label", mark.key), y: .value("Value", mark.value),
            series: .value("Series", String(mark.seriesIndex))
          )
          .foregroundStyle(seriesColors[mark.seriesIndex % seriesColors.count])
          .interpolationMethod(.monotone)
          .lineStyle(StrokeStyle(lineWidth: 1.8))
          .accessibilityLabel("\(label(mark.row)), \(mark.series)")
          .accessibilityValue(NoteChartPlot.format(mark.value))
        case .line, .donut:
          LineMark(
            x: .value("Label", mark.key), y: .value("Value", mark.value),
            series: .value("Series", String(mark.seriesIndex))
          )
          .foregroundStyle(seriesColors[mark.seriesIndex % seriesColors.count])
          .interpolationMethod(.monotone)
          .lineStyle(StrokeStyle(lineWidth: mark.seriesIndex == 0 ? 2 : 1.6))
          PointMark(x: .value("Label", mark.key), y: .value("Value", mark.value))
            .foregroundStyle(color(mark))
            .symbolSize(color(mark) == signal ? 48 : 24)
            .annotation(position: .top, spacing: 4) {
              if spec.showsValues { valueText(mark.value, color: color(mark)) }
            }
            .accessibilityLabel("\(label(mark.row)), \(mark.series)")
            .accessibilityValue(NoteChartPlot.format(mark.value))
        }
      }
      .chartLegend(.hidden)
      .chartXScale(domain: keys)
      .chartYScale(domain: yDomain)
      .chartXAxis {
        AxisMarks(values: labelKeys) { value in
          AxisValueLabel {
            Text(label(value.as(String.self).flatMap(Int.init) ?? -1))
              .font(.system(size: 10))
              .foregroundStyle(theme.color(.caption))
          }
        }
      }
      .chartYAxis {
        AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
          AxisGridLine(stroke: StrokeStyle(lineWidth: 1))
            .foregroundStyle(ink.opacity(0.08))
          AxisValueLabel {
            if let number = value.as(Double.self) {
              Text(NoteChartPlot.axisFormat(number))
                .font(.system(size: 10))
                .foregroundStyle(theme.color(.caption))
            }
          }
        }
      }
      .frame(height: height)
    }

    private var donut: some View {
      let values = data.series.first?.values ?? []
      let slices = values.enumerated().compactMap { row, value in
        value.map {
          Mark(id: String(row), row: row, key: String(row), seriesIndex: 0, series: label(row), value: $0)
        }
      }.filter { $0.value > 0 }
      let total = slices.reduce(0) { $0 + $1.value }
      let colors = donutColors(slices.count)
      let size = max(90, height - 10)
      return HStack(alignment: .center, spacing: 18) {
        Chart(Array(slices.enumerated()), id: \.element.id) { index, slice in
          SectorMark(
            angle: .value("Value", slice.value), innerRadius: .ratio(0.64), angularInset: 1.5
          )
          .foregroundStyle(colors[index])
          .accessibilityLabel(label(slice.row))
          .accessibilityValue(NoteChartPlot.percent(slice.value, of: total))
        }
        .chartLegend(.hidden)
        .chartBackground { _ in
          VStack(spacing: 1) {
            Text(NoteChartPlot.axisFormat(total))
              .font(.system(size: 17, weight: .semibold).monospacedDigit())
              .foregroundStyle(ink)
            Text(data.series.first?.name ?? "")
              .font(.system(size: 10))
              .foregroundStyle(theme.color(.caption))
              .lineLimit(1)
          }
          .padding(.horizontal, size * 0.22)
        }
        .frame(width: size, height: size)
        VStack(alignment: .leading, spacing: 7) {
          ForEach(Array(slices.prefix(8).enumerated()), id: \.element.id) { index, slice in
            HStack(spacing: 7) {
              RoundedRectangle(cornerRadius: 2).fill(colors[index]).frame(width: 9, height: 9)
              Text(label(slice.row))
                .font(.system(size: 12))
                .foregroundStyle(ink)
                .lineLimit(1)
              Spacer(minLength: 8)
              Text(NoteChartPlot.percent(slice.value, of: total))
                .font(.system(size: 12).monospacedDigit())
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
      let base = spec.palette == .signal
        ? [signal, ink, ink.opacity(0.62), ink.opacity(0.4), ink.opacity(0.24)]
        : [ink, ink.opacity(0.7), ink.opacity(0.48), ink.opacity(0.3), ink.opacity(0.18)]
      return (0..<max(count, 1)).map { base[$0 % base.count] }
    }

    private func valueText(_ value: Double, color: Color) -> some View {
      Text(NoteChartPlot.axisFormat(value))
        .font(.system(size: 9.5, weight: .medium).monospacedDigit())
        .foregroundStyle(color == signal ? signal : theme.color(.caption))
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

    var body: some View {
      HStack(spacing: 12) {
        ForEach(Array(names.enumerated()), id: \.offset) { index, name in
          HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2)
              .fill(colors.indices.contains(index) ? colors[index] : theme.color(.caption))
              .frame(width: 9, height: 9)
            Text(name)
              .font(.system(size: 11))
              .foregroundStyle(theme.color(.caption))
              .lineLimit(1)
          }
        }
      }
      .accessibilityElement(children: .combine)
      .accessibilityLabel("Legend: " + names.joined(separator: ", "))
    }
  }
#endif
