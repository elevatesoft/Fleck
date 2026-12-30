#if os(macOS)
  import AppKit
  import FleckCore
  import SwiftUI
  import Testing

  @testable import FleckApp

  @MainActor
  struct InlineNoteTableLayoutTests {
    enum Shape: CaseIterable, Sendable {
      case wholeWidths, fractionalWidths, fractionalShrink, singleMinimumColumn, headerOnly

      var measuredWidths: [CGFloat] {
        switch self {
        case .wholeWidths, .headerOnly: [92, 152]
        case .fractionalWidths: [72.25, 61.5, 40.75]
        case .fractionalShrink: [232, 232, 232]
        case .singleMinimumColumn: [0]
        }
      }

      var availableWidth: CGFloat { self == .fractionalShrink ? 400 : 1_000 }

      var rowCount: Int { self == .headerOnly ? 0 : 3 }
    }

    enum Container: CaseIterable, Sendable {
      case natural, narrowClippedViewport, horizontalScroll
    }

    @Test(arguments: Shape.allCases, Container.allCases)
    func fixedTableLayoutsMatchZeroSpacingStacks(shape: Shape, container: Container) throws {
      _ = NSApplication.shared
      let metrics = Self.metrics(for: shape)

      for direction in [LayoutDirection.leftToRight, .rightToLeft] {
        let original = try Self.frames(in: container, direction: direction, metrics: metrics) {
          stackGrid(metrics: metrics, rowCount: shape.rowCount)
        }
        let fixed = try Self.frames(in: container, direction: direction, metrics: metrics) {
          layoutGrid(metrics: metrics, rowCount: shape.rowCount)
        }

        #expect(Set(fixed.keys) == Set(original.keys), "\(direction)")
        for (name, expected) in original {
          let actual = try #require(fixed[name], "\(name) \(direction)")
          #expect(
            Self.isClose(actual, expected, tolerance: 0.01),
            "\(name) \(direction): \(actual) != \(expected)")
        }

        try Self.expectFixedGeometry(
          fixed, metrics: metrics, rowCount: shape.rowCount, direction: direction)
      }
    }

    private func stackGrid(metrics: InlineNoteTableMetrics, rowCount: Int) -> some View {
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 0) {
          cells(row: 0, metrics: metrics)
        }
        .frame(height: InlineNoteTableLayoutMetrics.headerHeight)
        .background(FrameProbe(name: "row-0"))
        ForEach(0..<rowCount, id: \.self) { row in
          HStack(spacing: 0) {
            cells(row: row + 1, metrics: metrics)
          }
          .frame(height: InlineNoteTableLayoutMetrics.rowHeight)
          .background(FrameProbe(name: "row-\(row + 1)"))
        }
      }
      .frame(width: metrics.tableWidth, alignment: .leading)
    }

    private func layoutGrid(metrics: InlineNoteTableMetrics, rowCount: Int) -> some View {
      InlineNoteTableGridLayout(
        width: metrics.tableWidth, height: Self.gridHeight(rowCount: rowCount)
      ) {
        InlineNoteTableRowLayout(
          metrics: metrics, height: InlineNoteTableLayoutMetrics.headerHeight
        ) {
          cells(row: 0, metrics: metrics)
        }
        .background(FrameProbe(name: "row-0"))
        ForEach(0..<rowCount, id: \.self) { row in
          InlineNoteTableRowLayout(
            metrics: metrics, height: InlineNoteTableLayoutMetrics.rowHeight
          ) {
            cells(row: row + 1, metrics: metrics)
          }
          .background(FrameProbe(name: "row-\(row + 1)"))
        }
      }
    }

    private func cells(row: Int, metrics: InlineNoteTableMetrics) -> some View {
      ForEach(metrics.columnWidths.indices, id: \.self) { column in
        FrameProbe(name: "cell-\(row)-\(column)")
          .frame(
            width: metrics.columnWidths[column],
            height: row == 0
              ? InlineNoteTableLayoutMetrics.headerHeight : InlineNoteTableLayoutMetrics.rowHeight
          )
      }
    }

    private static func metrics(for shape: Shape) -> InlineNoteTableMetrics {
      var cache = InlineNoteTableMetrics.Cache { text, _ in
        CGFloat(Double(text) ?? 0)
      }
      let headers = shape.measuredWidths.map { "\($0)" }
      let table = NoteMarkdownTable(
        headers: headers,
        rows: Array(repeating: headers.map { _ in "0" }, count: shape.rowCount),
        alignments: headers.map { _ in .none })
      return cache.resolve(base: table, draft: nil, availableWidth: shape.availableWidth)
    }

    private static func gridHeight(rowCount: Int) -> CGFloat {
      InlineNoteTableLayoutMetrics.headerHeight
        + CGFloat(rowCount) * InlineNoteTableLayoutMetrics.rowHeight
    }

    private static func frames<Grid: View>(
      in container: Container, direction: LayoutDirection, metrics: InlineNoteTableMetrics,
      @ViewBuilder grid: () -> Grid
    ) throws -> [String: CGRect] {
      let table = VStack(alignment: .leading, spacing: 0) {
        HStack(alignment: .top, spacing: InlineNoteTableLayoutMetrics.railGap) {
          grid()
            .background(FrameProbe(name: "grid"))
          FrameProbe(name: "trailing")
            .frame(
              width: InlineNoteTableLayoutMetrics.addColumnSize,
              height: InlineNoteTableLayoutMetrics.headerHeight)
        }
        FrameProbe(name: "below")
          .frame(width: metrics.tableWidth, height: InlineNoteTableLayoutMetrics.bottomReserve)
      }
      let size = CGSize(width: 900, height: 240)
      let contained = Group {
        switch container {
        case .natural:
          table
        case .narrowClippedViewport:
          table
            .frame(width: 150, alignment: .leading)
            .clipped()
        case .horizontalScroll:
          ScrollView(.horizontal) { table }
            .scrollIndicators(.hidden)
            .frame(width: 150, height: 200, alignment: .leading)
        }
      }
      let host = NSHostingView(
        rootView:
          contained
          .frame(width: size.width, height: size.height, alignment: .topLeading)
          .environment(\.layoutDirection, direction))
      host.sizingOptions = []
      host.frame = CGRect(origin: .zero, size: size)
      let window = NSWindow(
        contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.contentView = host
      defer {
        window.contentView = nil
        window.close()
      }
      host.layoutSubtreeIfNeeded()

      var frames: [String: CGRect] = [:]
      var pending: [NSView] = [host]
      while let view = pending.popLast() {
        if let probe = view as? FrameProbeView {
          try #require(frames[probe.name] == nil, "duplicate probe \(probe.name)")
          var frame = probe.convert(probe.bounds, to: host)
          if !host.isFlipped { frame.origin.y = host.bounds.maxY - frame.maxY }
          frames[probe.name] = frame
        }
        pending.append(contentsOf: view.subviews)
      }
      return frames
    }

    private static func expectFixedGeometry(
      _ frames: [String: CGRect], metrics: InlineNoteTableMetrics, rowCount: Int,
      direction: LayoutDirection
    ) throws {
      let columnCount = metrics.columnWidths.count
      try #require(frames.count == (rowCount + 1) * (columnCount + 1) + 3)

      let grid = try #require(frames["grid"])
      #expect(abs(grid.width - metrics.tableWidth) <= 1)
      #expect(abs(grid.height - gridHeight(rowCount: rowCount)) <= 1)

      for row in 0...rowCount {
        let height =
          row == 0
          ? InlineNoteTableLayoutMetrics.headerHeight : InlineNoteTableLayoutMetrics.rowHeight
        let top = row == 0 ? 0 : gridHeight(rowCount: row - 1)
        for column in 0..<columnCount {
          let cell = try #require(frames["cell-\(row)-\(column)"])
          let preceding = metrics.columnWidths.prefix(column).reduce(0, +)
          let leadingOffset =
            direction == .leftToRight ? cell.minX - grid.minX : grid.maxX - cell.maxX
          #expect(abs(leadingOffset - preceding) <= 1, "cell-\(row)-\(column) \(direction)")
          #expect(abs(cell.minY - grid.minY - top) <= 1, "cell-\(row)-\(column) \(direction)")
          #expect(abs(cell.width - metrics.columnWidths[column]) <= 1)
          #expect(abs(cell.height - height) <= 1)
        }
      }
    }

    private static func isClose(_ lhs: CGRect, _ rhs: CGRect, tolerance: CGFloat) -> Bool {
      abs(lhs.minX - rhs.minX) <= tolerance && abs(lhs.minY - rhs.minY) <= tolerance
        && abs(lhs.width - rhs.width) <= tolerance && abs(lhs.height - rhs.height) <= tolerance
    }
  }

  private struct FrameProbe: NSViewRepresentable {
    let name: String

    func makeNSView(context: Context) -> FrameProbeView {
      FrameProbeView(name: name)
    }

    func updateNSView(_ view: FrameProbeView, context: Context) {
      view.name = name
    }

    func sizeThatFits(
      _ proposal: ProposedViewSize, nsView: FrameProbeView, context: Context
    ) -> CGSize? {
      proposal.replacingUnspecifiedDimensions()
    }
  }

  private final class FrameProbeView: NSView {
    var name: String

    init(name: String) {
      self.name = name
      super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
      fatalError("init(coder:) is not supported")
    }
  }
#endif
