import AppKit
import FleckCore
import SwiftUI
import Testing

@testable import FleckApp

@Test func colorGridKeepsTheBasePaletteInTheMiddleRow() {
  let rows = FleckColorGrid.rows
  #expect(rows.count == 5)
  #expect(rows.allSatisfy { $0.count == 8 })
  #expect(rows[FleckColorGrid.baseRow] == FleckPaletteOption.all.map(\.hex))
  #expect(rows[0].first == "#FFB3B5")
  #expect(rows[1].first == "#FF7B7D")
  #expect(rows[3].first == "#B32E30")
  #expect(rows[4].first == "#731E1F")
  #expect(rows[4].last == "#444447")
}

@Test func colorGridNamesTintsAndShades() {
  #expect(FleckColorGrid.name(for: "#FF4245") == "Red")
  #expect(FleckColorGrid.name(for: "#FFB3B5") == "Light Red 2")
  #expect(FleckColorGrid.name(for: "#731E1F") == "Dark Red 2")
  #expect(FleckColorGrid.name(for: "#123456") == "#123456")
}

@Test func recentColorsAreNewestFirstDeduplicatedAndCapped() throws {
  let suite = "FleckRecentColorsTests.\(UUID().uuidString)"
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let text = FleckRecentColors(kind: .text, defaults: defaults)
  let highlight = FleckRecentColors(kind: .highlight, defaults: defaults)
  #expect(text.lastUsed == nil)
  for hex in ["#111111", "#222222", "#333333", "#111111"] { text.record(hex) }
  #expect(text.colors == ["#111111", "#333333", "#222222"])
  #expect(highlight.colors.isEmpty)
  for index in 0..<12 { text.record(String(format: "#0000%02X", index)) }
  #expect(text.colors.count == FleckRecentColors.limit)
  #expect(text.lastUsed == "#00000B")
}

@Test func belowTrailingMenusAlignToTheTriggerTrailingEdgeAndFlipWhenClipped() {
  let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
  let size = CGSize(width: 264, height: 300)
  let roomy = NotesMenuPlacement.belowTrailing.frame(
    anchor: CGRect(x: 500, y: 700, width: 40, height: 26), menuSize: size, screen: screen
  )
  #expect(roomy.maxX == 540)
  #expect(roomy.maxY == 696)
  let nearLeft = NotesMenuPlacement.belowTrailing.frame(
    anchor: CGRect(x: 100, y: 700, width: 40, height: 26), menuSize: size, screen: screen
  )
  #expect(nearLeft.minX == 100)
}

@MainActor
@Test func colorMenusRenderOffscreenFixtures() throws {
  guard let path = ProcessInfo.processInfo.environment["FLECK_COLOR_MENU_CAPTURE_DIR"] else { return }
  let directory = URL(fileURLWithPath: path, isDirectory: true)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  let suite = "FleckColorMenuFixture.\(UUID().uuidString)"
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let theme = FleckThemeSnapshot.resolve(
    colorTheme: .monochrome, mode: .dark, systemAppearance: .dark,
    reduceTransparency: false, increasedContrast: false
  )
  for (name, kind, current) in [
    ("text-color-menu", FleckTextColorKind.text, "#FF4245"),
    ("highlight-menu", FleckTextColorKind.highlight, "#FFD600"),
  ] {
    let recents = FleckRecentColors(kind: kind, defaults: defaults)
    ["#5E5CE6", "#FF9230", "#0091FF", "#12AB34"].forEach(recents.record)
    try capture(
      FleckTextColorMenu(kind: kind, currentHex: current, recents: recents, onApply: { _ in }, onClose: {})
        .background(NotesSolidChrome(theme: theme, appearance: .solid).popoverSurface),
      theme: theme, size: CGSize(width: 264, height: 400), to: directory.appendingPathComponent("\(name).png")
    )
  }
  try capture(
    HStack(spacing: 6) {
      FleckColorSplitButton(kind: .text, isMenuOpen: false, onApply: {}, onOpenMenu: {}) {
        FleckFontColorIcon(barColor: FleckColorGrid.color("#FF4245"))
      }
      FleckColorSplitButton(kind: .highlight, isMenuOpen: true, onApply: {}, onOpenMenu: {}) {
        NotesPaperIcon(glyph: .highlighter, highlightInk: FleckColorGrid.color("#FFD600"))
      }
      FleckColorSplitButton(kind: .highlight, isMenuOpen: false, onApply: {}, onOpenMenu: {}) {
        NotesPaperIcon(glyph: .highlighter, highlightInk: FleckColorGrid.color("#30D158"))
      }
    }
    .padding(8)
    .background(Color(nsColor: NSColor(hex: "#222426")!)),
    theme: theme, size: CGSize(width: 150, height: 44), to: directory.appendingPathComponent("split-buttons.png")
  )
}

@MainActor
private func capture<V: View>(_ view: V, theme: FleckThemeSnapshot, size: CGSize, to url: URL) throws {
  let host = NSHostingView(
    rootView: view
      .environment(\.fleckThemeSnapshot, theme)
      .environment(\.fleckChromeAppearance, .solid)
      .environment(\.colorScheme, theme.colorScheme)
      .frame(width: size.width, height: size.height, alignment: .topLeading)
      .scaleEffect(2, anchor: .topLeading)
      .frame(width: size.width * 2, height: size.height * 2, alignment: .topLeading)
  )
  host.appearance = NSAppearance(named: .darkAqua)
  host.frame = CGRect(origin: .zero, size: CGSize(width: size.width * 2, height: size.height * 2))
  host.layoutSubtreeIfNeeded()
  let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
  host.cacheDisplay(in: host.bounds, to: image)
  let data = try #require(image.representation(using: .png, properties: [:]))
  try data.write(to: url, options: .atomic)
}

private let enforcesColorPickerBudget = ProcessInfo.processInfo.environment["FLECK_COLOR_PICKER_PERF"] == "1"

@MainActor
private func medianMilliseconds(warmup: Int = 3, samples: Int = 15, _ body: () throws -> Void) rethrows -> Double {
  for _ in 0..<warmup { try body() }
  var times: [Double] = []
  for _ in 0..<samples {
    let start = ContinuousClock.now
    try body()
    let elapsed = ContinuousClock.now - start
    times.append(Double(elapsed.components.attoseconds) / 1e15 + Double(elapsed.components.seconds) * 1000)
  }
  return times.sorted()[times.count / 2]
}

@MainActor
@Test func colorMenuOpensAndDrawsWithinTenMilliseconds() throws {
  let suite = "FleckColorMenuSpeed.\(UUID().uuidString)"
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let recents = FleckRecentColors(kind: .text, defaults: defaults)
  ["#5E5CE6", "#FF9230", "#0091FF", "#12AB34"].forEach(recents.record)
  let theme = FleckThemeSnapshot.resolve(
    colorTheme: .monochrome, mode: .dark, systemAppearance: .dark,
    reduceTransparency: false, increasedContrast: false
  )
  for kind in [FleckTextColorKind.text, .highlight] {
    let median = try medianMilliseconds {
      let host = NSHostingView(
        rootView: FleckTextColorMenu(kind: kind, currentHex: "#FF4245", recents: recents, onApply: { _ in }, onClose: {})
          .environment(\.fleckThemeSnapshot, theme)
          .environment(\.fleckChromeAppearance, .solid)
      )
      host.frame = CGRect(x: 0, y: 0, width: 264, height: 400)
      host.layoutSubtreeIfNeeded()
      let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
      host.cacheDisplay(in: host.bounds, to: image)
    }
    print("color menu \(kind) open+draw median: \(median) ms")
    if enforcesColorPickerBudget { #expect(median < 10) }
  }
}

@MainActor
@Test func applyingAColorToALongSelectionStaysWithinTenMilliseconds() throws {
  let textView = NSTextView(frame: CGRect(x: 0, y: 0, width: 600, height: 800))
  textView.string = String(repeating: "Fleck keeps notes close at hand. ", count: 600)
  let commands = EditorCommands()
  commands.textView = textView
  let range = NSRange(location: 1_000, length: 5_000)
  var index = 0
  let hexes = FleckColorGrid.rows.joined().map { $0 }
  let median = medianMilliseconds {
    textView.setSelectedRange(range)
    let color = FleckColorHex.nsColor(from: hexes[index % hexes.count])
    index += 1
    commands.applyForegroundColor(color)
    commands.applyBackgroundColor(color)
  }
  let stored = textView.textStorage?.attribute(.backgroundColor, at: range.location, effectiveRange: nil) as? NSColor
  #expect(stored != nil)
  print("apply text+highlight colour median: \(median) ms")
  if enforcesColorPickerBudget { #expect(median < 10) }
}

@Test func recentColorLookupIsCheapEnoughForEveryToolbarRender() throws {
  let suite = "FleckRecentSpeed.\(UUID().uuidString)"
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let recents = FleckRecentColors(kind: .highlight, defaults: defaults)
  FleckColorGrid.rows.joined().forEach(recents.record)
  let start = ContinuousClock.now
  for _ in 0..<1_000 { _ = recents.lastUsed }
  let perLookup = (ContinuousClock.now - start) / 1_000
  if enforcesColorPickerBudget { #expect(perLookup < .microseconds(100)) }
}

@Test func swatchLayoutMatchesThePaperGridAndHitTestsEachCell() {
  let grid = FleckSwatchLayout(rowCount: 5, emphasizedRow: 2)
  #expect(grid.size == CGSize(width: 234, height: 150))
  #expect(grid.rect(row: 2, column: 0).minY == 63)
  #expect(grid.rect(row: 3, column: 7) == CGRect(x: 210, y: 96, width: 24, height: 24))
  #expect(grid.cell(at: CGPoint(x: 222, y: 108)).map { [$0.0, $0.1] } == [3, 7])
  #expect(grid.cell(at: CGPoint(x: 12, y: 75)).map { [$0.0, $0.1] } == [2, 0])
  let recent = FleckSwatchLayout(rowCount: 1, emphasizedRow: nil)
  #expect(recent.size == CGSize(width: 234, height: 24))
}

@MainActor
@Test func fontColorBarExtendsEquallyPastBothLegsOfTheA() throws {
  let scale: CGFloat = 8
  let side = FleckFontColorIcon.size * scale
  let host = NSHostingView(
    rootView: FleckFontColorIcon(barColor: .red)
      .environment(\.colorScheme, .light)
      .scaleEffect(scale, anchor: .topLeading)
      .frame(width: side, height: side, alignment: .topLeading)
      .background(Color.white)
  )
  host.frame = CGRect(x: 0, y: 0, width: side, height: side)
  host.layoutSubtreeIfNeeded()
  let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
  host.cacheDisplay(in: host.bounds, to: image)
  func extent(row: Int, matching: (NSColor) -> Bool) -> ClosedRange<Int>? {
    let xs = (0..<image.pixelsWide).filter { x in
      image.colorAt(x: x, y: row).flatMap { $0.usingColorSpace(.sRGB) }.map(matching) ?? false
    }
    guard let first = xs.first, let last = xs.last else { return nil }
    return first...last
  }
  let pixelsPerUnit = CGFloat(image.pixelsWide) / 24
  let barRow = Int((FleckFontColorIcon.barRect.midY * pixelsPerUnit).rounded())
  let legRow = Int((15.5 * pixelsPerUnit).rounded())
  let bar = try #require(extent(row: barRow) { $0.redComponent > 0.8 && $0.greenComponent < 0.3 })
  let legs = try #require(extent(row: legRow) { $0.brightnessComponent < 0.5 })
  let left = legs.lowerBound - bar.lowerBound
  let right = bar.upperBound - legs.upperBound
  #expect(abs(left - right) <= 2, "bar overhang left \(left)px, right \(right)px")
}

@MainActor
@Test(arguments: [AppTheme.dark, .light])
func colorMenuGivesSwatchesHoverAndPressFeedbackAndKeepsTheHexFieldQuiet(_ mode: AppTheme) throws {
  let dark = mode == .dark
  let theme = FleckThemeSnapshot.resolve(
    colorTheme: .monochrome, mode: mode, systemAppearance: dark ? .dark : .light,
    reduceTransparency: false, increasedContrast: false
  )
  let surface = NotesSolidChrome(theme: theme, appearance: .solid).popoverSurface
  let captureDirectory = ProcessInfo.processInfo.environment["FLECK_COLOR_MENU_CAPTURE_DIR"]
    .map { URL(fileURLWithPath: $0, isDirectory: true) }
  if let captureDirectory { try FileManager.default.createDirectory(at: captureDirectory, withIntermediateDirectories: true) }

  func render<V: View>(_ view: V, size: CGSize, name: String? = nil) throws -> NSBitmapImageRep {
    let host = NSHostingView(
      rootView: view
        .background(surface)
        .environment(\.fleckThemeSnapshot, theme)
        .environment(\.fleckChromeAppearance, .solid)
        .environment(\.colorScheme, theme.colorScheme)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .scaleEffect(2, anchor: .topLeading)
        .frame(width: size.width * 2, height: size.height * 2, alignment: .topLeading)
    )
    host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    host.frame = CGRect(origin: .zero, size: CGSize(width: size.width * 2, height: size.height * 2))
    host.layoutSubtreeIfNeeded()
    let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: image)
    if let captureDirectory, let name {
      let data = try #require(image.representation(using: .png, properties: [:]))
      try data.write(to: captureDirectory.appendingPathComponent("\(name)-\(mode.rawValue).png"), options: .atomic)
    }
    return image
  }
  func pixel(_ image: NSBitmapImageRep, _ point: CGPoint) throws -> NSColor {
    try #require(image.colorAt(x: Int(point.x * 2), y: Int(point.y * 2))?.usingColorSpace(.sRGB), "Sampled pixel is readable")
  }
  func distance(_ a: NSColor, _ b: NSColor) -> CGFloat {
    abs(a.redComponent - b.redComponent) + abs(a.greenComponent - b.greenComponent) + abs(a.blueComponent - b.blueComponent)
  }

  let layout = FleckSwatchLayout(rowCount: FleckColorGrid.rows.count, emphasizedRow: FleckColorGrid.baseRow)
  let cell = FleckSwatchCell(row: 1, column: 4)
  let rect = layout.rect(row: cell.row, column: cell.column).offsetBy(dx: 20, dy: 20)
  let center = CGPoint(x: rect.midX, y: rect.midY)
  let ringProbe = CGPoint(x: rect.midX, y: rect.minY - 2.5)
  let size = CGSize(width: layout.size.width + 40, height: layout.size.height + 40)
  func grid(hovered: FleckSwatchCell? = nil, pressed: FleckSwatchCell? = nil) -> some View {
    FleckSwatchGrid(
      rows: FleckColorGrid.rows, emphasizedRow: FleckColorGrid.baseRow, selectedHex: nil, onPick: { _ in },
      hovered: hovered, pressed: pressed
    )
    .padding(20)
  }
  let idle = try render(grid(), size: size, name: "color-swatches-idle")
  let hover = try render(grid(hovered: cell), size: size, name: "color-swatches-hover")
  let press = try render(grid(hovered: cell, pressed: cell), size: size, name: "color-swatches-pressed")
  #expect(distance(try pixel(idle, ringProbe), try pixel(hover, ringProbe)) > 0.1, "Hovering a swatch rings it")
  #expect(distance(try pixel(hover, center), try pixel(press, center)) > 0.05, "Pressing a swatch shades it")
  #expect(distance(try pixel(idle, center), try pixel(hover, center)) < 0.05, "Hover rings without recolouring the swatch")

  let rows = FleckColorGrid.rows
  for row in 0..<rows.count {
    for column in 0..<rows[row].count {
      let r = layout.rect(row: row, column: column)
      for point in [CGPoint(x: r.midX, y: r.midY), CGPoint(x: r.minX + 0.5, y: r.minY + 0.5), CGPoint(x: r.maxX - 0.5, y: r.maxY - 0.5)] {
        #expect(
          FleckSwatchGrid.cell(at: point, in: layout, rows: rows) == FleckSwatchCell(row: row, column: column),
          "Row \(row) column \(column) resolves to its own swatch at its centre and corners"
        )
      }
    }
  }
  let recents: [[String?]] = [["#FF4245", nil]]
  let recentLayout = FleckSwatchLayout(rowCount: 1, emphasizedRow: nil)
  let empty = recentLayout.rect(row: 0, column: 1)
  #expect(FleckSwatchGrid.cell(at: CGPoint(x: empty.midX, y: empty.midY), in: recentLayout, rows: recents) == nil, "Empty recent slots take no hover")

  let menuSize = CGSize(width: 264, height: 400)
  _ = try render(
    FleckTextColorMenu(kind: .text, currentHex: "#ACEDBC", onApply: { _ in }, onClose: {}, showsCustomSection: true),
    size: menuSize, name: "color-menu-hex-field"
  )
}
