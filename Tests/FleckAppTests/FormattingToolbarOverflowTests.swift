import AppKit
import SwiftUI
import Testing

@testable import FleckApp

private func policyVisible(
  itemWidths: [CGFloat],
  groups: [Int],
  separatorWidths: [CGFloat],
  overflowWidth: CGFloat,
  spacing: CGFloat,
  available: CGFloat,
  overflowTrailingAdjustment: CGFloat = 0
) -> [Int] {
  let visible = FormattingToolbarOverflowPolicy.visibleItems(
    itemWidths: itemWidths, groups: groups, separatorWidths: separatorWidths,
    overflowWidth: overflowWidth, spacing: spacing, available: available,
    overflowTrailingAdjustment: overflowTrailingAdjustment
  )
  return visible.indices.filter { visible[$0] }
}

@Test @MainActor func toolbarOverflowHostedFixtureUsesMeasuredExactAndOnePointBounds() async throws {
  let fixture = HostedToolbarOverflowFixture(itemWidths: [20, 20, 20, 20])
  defer { fixture.close() }
  let expectations: [(width: CGFloat, visibleCount: Int)] = [
    (160, 4), (137, 4), (136, 3),
    (127, 3), (126, 2),
    (103, 2), (102, 1),
    (74, 1), (73, 0), (50, 0),
  ]

  for expectation in expectations {
    let elements = await fixture.elements(at: expectation.width)
    let visibleLabels = (0..<expectation.visibleCount).map { "Item \($0)" }
    let expectedLabels = visibleLabels
      + (expectation.visibleCount == 4 ? [] : ["More formatting"])
      + ["Delete"]
    #expect(elements.map(\.label) == expectedLabels)
    #expect(Set(elements.map(\.label)).count == elements.count)
    #expect((expectation.visibleCount..<4).allSatisfy { hiddenIndex in
      !elements.contains(where: { $0.label == "Item \(hiddenIndex)" })
    })
    #expect(zip(elements, elements.dropFirst()).allSatisfy {
      $0.frame.minX < $1.frame.minX
    })
    let delete = try #require(elements.last)
    #expect(delete.label == "Delete")
    #expect(abs(delete.frame.maxX - fixture.expectedTrailingEdge) <= 0.5)
  }
}

@Test @MainActor func toolbarOverflowPinsMoreBesideDeleteAtTheNormalSpacing() async throws {
  let fixture = HostedToolbarOverflowFixture(itemWidths: [20, 20, 20, 20], spacing: 2, minimumTrailingSpacing: 4)
  defer { fixture.close() }
  var moreToDelete: [CGFloat] = []
  var previousLeadingSlack: [Int: CGFloat] = [:]
  for width in stride(from: CGFloat(48), through: 150, by: 1) {
    let elements = await fixture.elements(at: width)
    let delete = try #require(elements.last)
    #expect(delete.label == "Delete")
    #expect(abs(fixture.expectedTrailingEdge - delete.frame.maxX) <= 0.5, "width \(width): Delete is off the trailing inset")
    #expect(zip(elements, elements.dropFirst()).allSatisfy { $0.frame.maxX <= $1.frame.minX + 0.5 }, "width \(width): items overlap")
    guard let more = elements.first(where: { $0.label == "More formatting" }) else { continue }
    moreToDelete.append(delete.frame.minX - more.frame.maxX)
    let visible = elements.filter { $0.label.hasPrefix("Item ") }
    if let last = visible.last {
      let slack = more.frame.minX - last.frame.maxX
      if let previous = previousLeadingSlack[visible.count] { #expect(slack >= previous - 0.5) }
      previousLeadingSlack[visible.count] = slack
    }
  }
  let spread = (moreToDelete.max() ?? 0) - (moreToDelete.min() ?? 0)
  #expect(!moreToDelete.isEmpty)
  #expect(spread <= 0.5, "More-to-Delete spacing moved by \(spread) pt")
}

@Test @MainActor func toolbarOverflowShowsEveryItemThatFitsAtTheNormalSpacing() async {
  let fixture = HostedToolbarOverflowFixture(itemWidths: [20, 20, 20, 20], spacing: 2, minimumTrailingSpacing: 4)
  defer { fixture.close() }
  let expectations: [(width: CGFloat, visibleCount: Int)] = [
    (131, 4), (127, 4), (126, 3), (117, 3), (116, 2), (95, 2), (94, 1), (70, 1), (69, 0), (50, 0),
  ]
  for expectation in expectations {
    #expect(await fixture.visibleCount(at: expectation.width) == expectation.visibleCount, "width \(expectation.width)")
  }
}

@Test @MainActor func toolbarOverflowSkipsTheWideItemAndKeepsTheNarrowOnesBesideMore() async throws {
  let fixture = HostedToolbarOverflowFixture(
    itemWidths: [20, 60, 20, 20], groups: [0, 1, 1, 1], separatorWidths: [0, 1, 0, 0]
  )
  defer { fixture.close() }
  let elements = await fixture.elements(at: 134)
  #expect(elements.map(\.label) == ["Item 0", "Item 2", "Item 3", "More formatting", "Delete"])
  let frames = toolbarLayoutFrames(for: elements, itemWidths: [20, 60, 20, 20])
  #expect(frames.count == 5)
  guard frames.count == 5 else { return }
  #expect(abs((frames[1].minX - frames[0].maxX) - 9) <= 0.5)
  #expect(abs((frames[2].minX - frames[1].maxX) - 4) <= 0.5)
  #expect((frames[3].minX - frames[2].maxX) >= 3.5)
  #expect(abs(frames[4].minX - frames[3].maxX - 4) <= 0.5)
  #expect(abs(frames[4].maxX - fixture.expectedTrailingEdge) <= 0.5)
}

@Test @MainActor func toolbarOverflowShowsEveryItemAndNoMoreWhenTheWholeRowFits() async throws {
  let fixture = HostedToolbarOverflowFixture(
    itemWidths: [20, 60, 20, 20], groups: [0, 1, 1, 1], separatorWidths: [0, 1, 0, 0]
  )
  defer { fixture.close() }
  let elements = await fixture.elements(at: 171)
  #expect(elements.map(\.label) == ["Item 0", "Item 1", "Item 2", "Item 3", "Delete"])
  let frames = toolbarLayoutFrames(for: elements, itemWidths: [20, 60, 20, 20])
  #expect(frames.count == 5)
  guard frames.count == 5 else { return }
  #expect(abs((frames[1].minX - frames[0].maxX) - 9) <= 0.5)
  #expect(abs((frames[2].minX - frames[1].maxX) - 4) <= 0.5)
  #expect(abs((frames[3].minX - frames[2].maxX) - 4) <= 0.5)
  #expect(abs(frames[4].minX - frames[3].maxX - 4) <= 1)
  #expect(abs(fixture.expectedTrailingEdge - frames[4].maxX) <= 0.5)
}

@Test func toolbarOverflowMeasuresOneRepresentativePerSeparatorStyle() {
  let grouping = FormattingToolbarGrouping(groups: [0, 1, 1, 2, 3, 3, 4]) { $0 % 2 }
  #expect(grouping.separatorRepresentatives == [1, 4])
  #expect(grouping.representativeByLeader == [1: 1, 3: 1, 4: 4, 6: 4])
}

@Test @MainActor func toolbarOverflowSharesAWidthWithoutChangingGroupLeadership() async {
  let widths: [CGFloat] = [20, 60, 20, 20]
  let fixture = HostedToolbarOverflowFixture(
    itemWidths: widths, groups: [0, 1, 1, 2], separatorWidths: [0, 1, 0, 1]
  )
  defer { fixture.close() }
  let elements = await fixture.elements(at: 132)
  #expect(elements.map(\.label) == ["Item 0", "Item 2", "Item 3", "More formatting", "Delete"])
  let frames = toolbarLayoutFrames(for: elements, itemWidths: widths)
  if frames.count == 5 {
    #expect(abs(frames[1].minX - frames[0].maxX - 9) <= 0.5)
    #expect(abs(frames[2].minX - frames[1].maxX - 9) <= 0.5)
  }
  #expect(await fixture.elements(at: 131).map(\.label) == ["Item 0", "Item 2", "More formatting", "Delete"])
}

@Test @MainActor func toolbarOverflowReportsMembershipChangesAtAnUnchangedCount() async {
  let fixture = HostedToolbarOverflowFixture(
    itemWidths: [20, 40, 20, 20], groups: [0, 0, 0, 0], separatorWidths: [0, 0, 0, 0]
  )
  defer { fixture.close() }
  #expect(await fixture.visibleCount(at: 114) == 2)
  let firstReport = fixture.reports.last
  fixture.update(itemWidths: [20, 20, 40, 20])
  #expect(await fixture.visibleCount(at: 114) == 2)
  let secondReport = fixture.reports.last
  #expect(firstReport == [true, false, true, false])
  #expect(secondReport == [true, true, false, false])
}

private func visibleCount(
  itemWidths: [CGFloat], overflowWidth: CGFloat, spacing: CGFloat, available: CGFloat,
  overflowTrailingAdjustment: CGFloat = 0
) -> Int {
  policyVisible(
    itemWidths: itemWidths, groups: Array(repeating: 0, count: itemWidths.count),
    separatorWidths: Array(repeating: 0, count: itemWidths.count),
    overflowWidth: overflowWidth, spacing: spacing, available: available,
    overflowTrailingAdjustment: overflowTrailingAdjustment
  ).count
}

@Test func toolbarFittingDoesNotReserveMoreTrailingSpaceThanTheLayoutUses() {
  for (width, count) in [(66.0, 3), (65.0, 2), (61.0, 2), (60.0, 1), (38.0, 1), (37.0, 0)] {
    #expect(visibleCount(
      itemWidths: [20, 20, 20], overflowWidth: 16, spacing: 3, available: width,
      overflowTrailingAdjustment: -1
    ) == count, "available \(width)")
  }
}

@Test func toolbarGreedyFittingSkipsASingleWideItemAndKeepsTheNarrowOnes() {
  let widths: [CGFloat] = [20, 60, 20, 20]
  let groups = [0, 1, 1, 1]
  let separators: [CGFloat] = [0, 1, 1, 1]
  let expectations: [(available: CGFloat, visible: [Int])] = [
    (140, [0, 1, 2, 3]), (137, [0, 1, 2, 3]), (136, [0, 1, 2]), (132, [0, 1]),
    (93, [0, 2, 3]), (92, [0, 2]), (69, [0, 2]), (68, [0]), (40, [0]), (39, []),
  ]
  for expectation in expectations {
    #expect(policyVisible(
      itemWidths: widths, groups: groups, separatorWidths: separators,
      overflowWidth: 16, spacing: 4, available: expectation.available
    ) == expectation.visible, "available \(expectation.available)")
  }
}

@Test func toolbarGreedyFittingShowsEverythingAndNoOverflowWhenTheRowFits() {
  let widths: [CGFloat] = [20, 60, 20, 20]
  let groups = [0, 1, 1, 1]
  let separators: [CGFloat] = [0, 1, 1, 1]
  #expect(policyVisible(
    itemWidths: widths, groups: groups, separatorWidths: separators,
    overflowWidth: 16, spacing: 4, available: 137
  ) == [0, 1, 2, 3])
  #expect(policyVisible(
    itemWidths: widths, groups: groups, separatorWidths: separators,
    overflowWidth: 400, spacing: 4, available: 137
  ) == [0, 1, 2, 3])
  #expect(policyVisible(
    itemWidths: [30], groups: [0], separatorWidths: [0], overflowWidth: 16, spacing: 4, available: 30
  ) == [0])
  #expect(policyVisible(
    itemWidths: [30], groups: [0], separatorWidths: [0], overflowWidth: 16, spacing: 4, available: 29
  ).isEmpty)
}

@Test func toolbarGreedyFittingLeavesHiddenItemsInToolbarOrder() {
  let widths: [CGFloat] = [20, 60, 20, 20, 40, 20]
  let groups = [0, 1, 1, 2, 3, 3]
  let separators: [CGFloat] = [0, 1, 1, 1, 1, 1]
  let spacing: CGFloat = 4
  let overflowWidth: CGFloat = 16

  func occupiedWidth(_ visible: [Int]) -> CGFloat {
    var total: CGFloat = 0
    var previous: Int?
    for index in visible {
      if let previous {
        total += spacing
        if groups[previous] != groups[index] { total += separators[index] + spacing }
      }
      total += widths[index]
      previous = index
    }
    return total
  }

  for available in stride(from: CGFloat(1), through: 260, by: 1) {
    let visible = policyVisible(
      itemWidths: widths, groups: groups, separatorWidths: separators,
      overflowWidth: overflowWidth, spacing: spacing, available: available
    )
    let hidden = widths.indices.filter { !visible.contains($0) }
    let budget = available - overflowWidth
    #expect(occupiedWidth(visible) <= available, "available \(available)")
    if hidden.isEmpty { continue }
    if !visible.isEmpty {
      #expect(occupiedWidth(visible) + spacing <= budget, "available \(available)")
    }
    for index in hidden {
      #expect(
        occupiedWidth((visible + [index]).sorted()) + spacing > budget,
        "available \(available) reinserting hidden item \(index) still fits"
      )
    }
  }

  let mixed = policyVisible(
    itemWidths: widths, groups: groups, separatorWidths: separators,
    overflowWidth: overflowWidth, spacing: spacing, available: 100
  )
  #expect(mixed == [0, 2, 3])
  #expect(widths.indices.filter { !mixed.contains($0) } == [1, 4, 5])
}

@Test func toolbarGreedyFittingChargesTheGroupsOwnSeparatorWidthWhenItsLeaderIsSkipped() {
  let widths: [CGFloat] = [20, 60, 20, 20]
  let groups = [0, 1, 1, 1]
  #expect(policyVisible(
    itemWidths: widths, groups: groups, separatorWidths: [0, 1, 1, 1],
    overflowWidth: 16, spacing: 4, available: 75
  ) == [0, 2])
  #expect(policyVisible(
    itemWidths: widths, groups: groups, separatorWidths: [0, 8, 8, 8],
    overflowWidth: 16, spacing: 4, available: 75
  ) == [0])
  #expect(policyVisible(
    itemWidths: widths, groups: groups, separatorWidths: [0, 8, 8, 8],
    overflowWidth: 16, spacing: 4, available: 76
  ) == [0, 2])
}

@Test func toolbarGreedyFittingHidesEveryItemWhenGroupWidthsAreIncomplete() {
  #expect(policyVisible(
    itemWidths: [20, 20], groups: [0], separatorWidths: [0, 0],
    overflowWidth: 16, spacing: 4, available: 200
  ).isEmpty)
  #expect(policyVisible(
    itemWidths: [20, 20], groups: [0, 1], separatorWidths: [0],
    overflowWidth: 16, spacing: 4, available: 200
  ).isEmpty)
  #expect(policyVisible(
    itemWidths: [], groups: [], separatorWidths: [],
    overflowWidth: 16, spacing: 4, available: 200
  ).isEmpty)
}

@Test @MainActor func toolbarOverflowHostedFixtureRespondsToIntrinsicWidthAndIsMonotonic() async {
  let fixture = HostedToolbarOverflowFixture(itemWidths: [20, 20, 20, 20])
  defer { fixture.close() }

  let normal = await fixture.visibleCount(at: 127)
  fixture.update(itemWidths: [20, 36, 20, 20])
  let widerItem = await fixture.visibleCount(at: 127)
  #expect(normal == 3)
  #expect(widerItem == 2)

  fixture.update(itemWidths: [20, 20, 20, 20])
  var growing: [Int] = []
  for width in stride(from: CGFloat(50), through: 137, by: 1) {
    growing.append(await fixture.visibleCount(at: width))
  }
  #expect(zip(growing, growing.dropFirst()).allSatisfy { $1 >= $0 })
  #expect(Set(growing) == Set(0...4))

  var shrinking: [Int] = []
  for width in stride(from: CGFloat(137), through: 50, by: -1) {
    shrinking.append(await fixture.visibleCount(at: width))
  }
  #expect(zip(shrinking, shrinking.dropFirst()).allSatisfy { $1 <= $0 })
}

@Test func toolbarOverflowCandidatesRunFromAllVisibleToEllipsisOnly() {
  let itemWidths: [CGFloat] = [20, 20, 20, 20]
  let groups = [0, 0, 0, 0]
  let separatorWidths: [CGFloat] = [0, 0, 0, 0]
  let expectations: [(available: CGFloat, visibleCount: Int)] = [
    (89, 4), (88, 3), (85, 3), (84, 2), (62, 2), (61, 1), (39, 1), (38, 0),
  ]
  for expectation in expectations {
    #expect(policyVisible(
      itemWidths: itemWidths, groups: groups, separatorWidths: separatorWidths,
      overflowWidth: 16, spacing: 3, available: expectation.available
    ).count == expectation.visibleCount, "available \(expectation.available)")
  }
  var counts = Set<Int>()
  for available in stride(from: CGFloat(89), through: 0, by: -1) {
    counts.insert(policyVisible(
      itemWidths: itemWidths, groups: groups, separatorWidths: separatorWidths,
      overflowWidth: 16, spacing: 3, available: available
    ).count)
  }
  #expect(counts.sorted(by: >) == [4, 3, 2, 1, 0])
  #expect(policyVisible(
    itemWidths: [], groups: [], separatorWidths: [],
    overflowWidth: 16, spacing: 3, available: 100
  ).isEmpty)
}

@Test func toolbarFittingReservesOverflowOnlyWhenAnItemIsHidden() {
  for (width, count) in [(66.0, 3), (65.0, 2), (62.0, 2), (61.0, 1), (39.0, 1), (38.0, 0)] {
    #expect(visibleCount(
      itemWidths: [20, 20, 20], overflowWidth: 16, spacing: 3, available: width
    ) == count)
  }
}

@Test func insertAndFindButtonsFollowParagraphWithNoWrench() throws {
  let items = FormattingToolbarItem.barItems
  let paragraph = try #require(items.firstIndex(of: .paragraph))
  #expect(Array(items[(paragraph + 1)...]) == FormattingToolbarItem.toolButtons)
  #expect(!items.contains(.delete))
  #expect(FormattingToolbarItem.toolButtons.filter(\.hasSeparatorBefore) == [.webLink, .insertTable, .image, .find, .wordCount])
}

private struct HostedToolbarOverflowView: View {
  let itemWidths: [CGFloat]
  var spacing: CGFloat = 4
  var minimumTrailingSpacing: CGFloat = 4
  var groups: [Int] = [0, 1, 1, 2]
  var separatorWidths: [CGFloat] = [0, 1, 0, 2]
  var onVisibleItemsChange: ([Bool]) -> Void = { _ in }

  var body: some View {
    MeasuredTrailingToolbarOverflow(
      itemCount: itemWidths.count,
      spacing: spacing,
      minimumTrailingSpacing: minimumTrailingSpacing,
      grouping: FormattingToolbarGrouping(groups: groups) { separatorWidths[$0] },
      onVisibleItemsChange: onVisibleItemsChange
    ) { index, _ in
      Button("Item \(index)") {}
        .buttonStyle(.plain)
        .frame(width: itemWidths[index], height: 20)
        .accessibilityLabel("Item \(index)")
    } separator: { index, _ in
      Divider().frame(width: separatorWidths[index], height: 12)
    } overflow: { _, _ in
      Button("More formatting") {}
        .buttonStyle(.plain)
        .frame(width: 16, height: 20)
        .accessibilityLabel("More formatting")
    } trailing: { _ in
      Button("Delete") {}
        .buttonStyle(.plain)
        .frame(width: 20, height: 20)
        .accessibilityLabel("Delete")
    }
    .padding(.horizontal, 5)
  }
}

private final class HostedToolbarVisibilityReports {
  private(set) var values: [[Bool]] = []

  func record(_ visible: [Bool]) {
    if values.last != visible { values.append(visible) }
  }
}

/// Accessibility frames report the button label, which is narrower than the laid-out button, so
/// gaps are compared on frames rebuilt from the reported centres and the known widths.
private func toolbarLayoutFrames(
  for elements: [HostedToolbarOverflowFixture.Element],
  itemWidths: [CGFloat],
  moreWidth: CGFloat = 16,
  deleteWidth: CGFloat = 20
) -> [CGRect] {
  elements.map { element in
    let width: CGFloat
    if element.label == "More formatting" {
      width = moreWidth
    } else if element.label == "Delete" {
      width = deleteWidth
    } else {
      width = itemWidths[Int(element.label.dropFirst("Item ".count)) ?? 0]
    }
    return CGRect(
      x: element.frame.midX - width / 2, y: element.frame.minY, width: width,
      height: element.frame.height
    )
  }
}

@MainActor
private final class HostedToolbarOverflowFixture {
  struct Element {
    let label: String
    let frame: CGRect
  }

  private let window: NSWindow
  private let host: NSHostingView<HostedToolbarOverflowView>
  private let spacing: CGFloat
  private let minimumTrailingSpacing: CGFloat
  private let groups: [Int]
  private let separatorWidths: [CGFloat]
  private let reportStore: HostedToolbarVisibilityReports

  var reports: [[Bool]] { reportStore.values }

  var expectedTrailingEdge: CGFloat {
    window.convertToScreen(window.contentView?.bounds ?? .zero).maxX - 5
  }

  var expectedLeadingEdge: CGFloat {
    window.convertToScreen(window.contentView?.bounds ?? .zero).minX + 5
  }

  init(
    itemWidths: [CGFloat],
    spacing: CGFloat = 4,
    minimumTrailingSpacing: CGFloat = 4,
    groups: [Int]? = nil,
    separatorWidths: [CGFloat]? = nil
  ) {
    NSApplication.shared.accessibilitySetValue(
      true,
      forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    )
    let store = HostedToolbarVisibilityReports()
    let resolvedGroups = groups ?? [0, 1, 1, 2]
    let resolvedSeparators = separatorWidths ?? [0, 1, 0, 2]
    self.spacing = spacing
    self.minimumTrailingSpacing = minimumTrailingSpacing
    self.groups = resolvedGroups
    self.separatorWidths = resolvedSeparators
    self.reportStore = store
    host = NSHostingView(rootView: HostedToolbarOverflowView(
      itemWidths: itemWidths,
      spacing: spacing,
      minimumTrailingSpacing: minimumTrailingSpacing,
      groups: resolvedGroups,
      separatorWidths: resolvedSeparators,
      onVisibleItemsChange: { store.record($0) }
    ))
    window = NSWindow(
      contentRect: CGRect(x: 100, y: 100, width: 200, height: 40),
      styleMask: .borderless,
      backing: .buffered,
      defer: false
    )
    window.contentView = host
    window.orderFront(nil)
  }

  func update(itemWidths: [CGFloat]) {
    host.rootView = HostedToolbarOverflowView(
      itemWidths: itemWidths,
      spacing: spacing,
      minimumTrailingSpacing: minimumTrailingSpacing,
      groups: groups,
      separatorWidths: separatorWidths,
      onVisibleItemsChange: { [reportStore] visible in reportStore.record(visible) }
    )
  }

  func elements(at width: CGFloat) async -> [Element] {
    window.setContentSize(CGSize(width: width, height: 40))
    for _ in 0..<4 {
      host.layoutSubtreeIfNeeded()
      await Task.yield()
    }
    let labels = (0..<4).map { "Item \($0)" } + ["More formatting", "Delete"]
    return labels.compactMap { label in
      guard let object = accessibilityElement(in: host, label: label),
        let frame = object.value(forKey: "accessibilityFrame") as? NSValue
      else { return nil }
      return Element(label: label, frame: frame.rectValue)
    }.sorted { $0.frame.minX < $1.frame.minX }
  }

  func visibleCount(at width: CGFloat) async -> Int {
    await elements(at: width).filter { $0.label.hasPrefix("Item ") }.count
  }

  func close() {
    window.contentView = nil
    window.orderOut(nil)
  }

  private func accessibilityElement(in value: Any, label: String) -> NSObject? {
    guard let element = value as? NSObject else { return nil }
    let labelSelector = NSSelectorFromString("accessibilityLabel")
    let childrenSelector = NSSelectorFromString("accessibilityChildren")
    let name = element.responds(to: labelSelector)
      ? element.perform(labelSelector)?.takeUnretainedValue() as? String : nil
    if name == label { return element }
    let children = element.responds(to: childrenSelector)
      ? element.perform(childrenSelector)?.takeUnretainedValue() as? [Any] : nil
    for child in children ?? [] {
      if let match = accessibilityElement(in: child, label: label) { return match }
    }
    return nil
  }
}
