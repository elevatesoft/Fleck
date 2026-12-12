import AppKit
import FleckCore
import Foundation
import SwiftUI
import Testing

@testable import FleckApp

// Hosted resize control for ELV-106.
//
// Drives the real `NotesPanel` hierarchy. The folder strip keeps its horizontal
// `ScrollView`; the note strip is a fixed-height compression rail with a
// single `+N` overflow menu, so tab geometry is read from the native
// `FluidTabDestinationView` bounds and its measured source frames rather than
// from scroll-view offsets. It observes only app-owned state (view geometry,
// the panel's own accessibility elements, workspace selection) plus public
// AppKit. No global input, no system accessibility API, no other process
// windows.
//
// Content: long tab titles at the shared preferred width and 5 short folder
// chips by default. The container test measures both overflow crossings from
// the app itself and derives its widths from them. The stored panel narrows
// until both strips overflow and widens within its display budget until both
// fit before release.

private let menuScrollFolderRail: CGFloat = 56

private let menuScrollHostedGeometry = ConditionTrait.enabled(
  "Hosted Notes resize requires at least 800 × 440 visible points"
) {
  await MainActor.run {
    guard let visible = NSScreen.main?.visibleFrame else { return false }
    return visible.width >= 800 && visible.height >= 440
  }
}

@MainActor
private func menuScrollWideNotes(count: Int) -> [Note] {
  (0..<count).map { index in
    Note(
      title: "Synthetic note \(index) " + String(repeating: "wide title ", count: 5),
      body: "Synthetic body \(index)\n" + String(repeating: "A wrapped synthetic line. ", count: 24)
    )
  }
}

@MainActor
private func menuScrollShortFolders(count: Int) throws -> [Folder] {
  try (0..<count).map { index in
    try Folder(name: "Folder \(index)")
  }
}

// MARK: - App-owned accessibility traversal

@MainActor
private func menuScrollElement(_ value: Any?, label: String) -> NSObject? {
  guard let element = value as? NSObject else { return nil }
  let labelSelector = NSSelectorFromString("accessibilityLabel")
  let childrenSelector = NSSelectorFromString("accessibilityChildren")
  let name =
    element.responds(to: labelSelector)
    ? element.perform(labelSelector)?.takeUnretainedValue() as? String : nil
  if name == label { return element }
  let children =
    element.responds(to: childrenSelector)
    ? element.perform(childrenSelector)?.takeUnretainedValue() as? [Any] : nil
  for child in children ?? [] {
    if let found = menuScrollElement(child, label: label) { return found }
  }
  return nil
}

@MainActor
private func menuScrollElement(_ value: Any?, identifier: String) -> NSObject? {
  guard let element = value as? NSObject else { return nil }
  let identifierSelector = NSSelectorFromString("accessibilityIdentifier")
  let childrenSelector = NSSelectorFromString("accessibilityChildren")
  let name =
    element.responds(to: identifierSelector)
    ? element.perform(identifierSelector)?.takeUnretainedValue() as? String : nil
  if name == identifier { return element }
  let children =
    element.responds(to: childrenSelector)
    ? element.perform(childrenSelector)?.takeUnretainedValue() as? [Any] : nil
  for child in children ?? [] {
    if let found = menuScrollElement(child, identifier: identifier) { return found }
  }
  return nil
}

@MainActor
private func menuScrollAccessibilityLabel(_ element: NSObject?) -> String? {
  guard let element else { return nil }
  let selector = NSSelectorFromString("accessibilityLabel")
  guard element.responds(to: selector) else { return nil }
  return element.perform(selector)?.takeUnretainedValue() as? String
}

@MainActor
private func menuScrollPress(_ element: NSObject) -> Bool {
  let selector = NSSelectorFromString("accessibilityPerformPress")
  guard element.responds(to: selector) else { return false }
  _ = element.perform(selector)
  return true
}

// MARK: - View traversal, settling, local events

@MainActor
private func menuScrollDescendants<T: NSView>(in view: NSView, as type: T.Type) -> [T] {
  var matches: [T] = []
  if let match = view as? T { matches.append(match) }
  for child in view.subviews {
    matches.append(contentsOf: menuScrollDescendants(in: child, as: type))
  }
  return matches
}

@MainActor
private func menuScrollTabDestination(in host: NSView) -> FluidTabDestinationView? {
  menuScrollDescendants(in: host, as: FluidTabDestinationView.self).first
}

@MainActor
private func menuScrollFolderScrollView(in host: NSView) throws -> NSScrollView {
  let trash = try #require(
    menuScrollElement(host, identifier: "folder-trash"),
    "The folder navigator must publish its trash row to the app accessibility tree"
  )
  let trashFrame = try #require(
    trash.value(forKey: "accessibilityFrame") as? NSValue
  ).rectValue
  let hostWindow = try #require(host.window)
  return try #require(
    menuScrollDescendants(in: host, as: NSScrollView.self)
      .filter { scroll in
        let screenFrame = hostWindow.convertToScreen(scroll.convert(scroll.bounds, to: nil))
        return screenFrame.minY <= trashFrame.midY && screenFrame.maxY >= trashFrame.midY
          && screenFrame.height <= 34
      }
      .min { $0.bounds.height < $1.bounds.height },
    "The folder strip must host its horizontal scroll view on the navigator row"
  )
}

@MainActor
private func menuScrollDrainMainQueue() async {
  await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
    DispatchQueue.main.async { continuation.resume() }
  }
}

@MainActor
private func menuScrollSettle(_ host: NSView) async {
  for _ in 0..<40 {
    host.layoutSubtreeIfNeeded()
    await Task.yield()
  }
  await menuScrollDrainMainQueue()
  await menuScrollDrainMainQueue()
  for _ in 0..<8 {
    host.layoutSubtreeIfNeeded()
    await Task.yield()
  }
}

@MainActor
private func menuScrollSendMouse(
  _ type: NSEvent.EventType,
  at location: CGPoint,
  in window: NSWindow,
  number: Int
) {
  guard
    let event = NSEvent.mouseEvent(
      with: type,
      location: location,
      modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      eventNumber: number,
      clickCount: 1,
      pressure: type == .leftMouseUp ? 0 : 1
    )
  else {
    Issue.record("Could not create local \(type) event")
    return
  }
  NSApplication.shared.sendEvent(event)
}

@MainActor
private func menuScrollSendMouse(
  _ type: NSEvent.EventType,
  atScreen location: CGPoint,
  in window: NSWindow,
  number: Int
) {
  menuScrollSendMouse(
    type,
    at: window.convertPoint(fromScreen: location),
    in: window,
    number: number
  )
}

// MARK: - Shared hosted fixture

private enum MenuScrollSizing: Equatable {
  case container
  case storedPreferences
}

@MainActor
private final class MenuNotesScrollFixture {
  let root: URL
  let notes: [Note]
  let folders: [Folder]
  let state: AppState
  let runtime: DictationRuntime
  let host: NSHostingView<AnyView>
  let window: NSWindow
  private var status: MenuScrollStatusButtonFixture?
  private let previousAccessibilityValue: Any?

  init(
    width: CGFloat,
    height: CGFloat = 430,
    sizing: MenuScrollSizing,
    statusButtonFrame: CGRect? = nil,
    panelWidth: CGFloat? = nil,
    panelHeight: CGFloat? = nil,
    noteCount: Int = 3,
    folderCount: Int = 5
  ) async throws {
    let accessibilityAttribute = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    previousAccessibilityValue = NSApplication.shared.accessibilityAttributeValue(
      accessibilityAttribute)
    NSApplication.shared.accessibilitySetValue(true, forAttribute: accessibilityAttribute)
    root = FileManager.default.temporaryDirectory
      .appendingPathComponent("menu-notes-scroll-" + UUID().uuidString, isDirectory: true)
    notes = menuScrollWideNotes(count: noteCount)
    folders = try menuScrollShortFolders(count: folderCount)
    let state = AppState(
      store: LocalStore(rootURL: root),
      saveOperation: { _, _, _, _ in .committed }
    )
    await state.waitUntilInitialLoad()
    state.workspace = Workspace(
      notes: notes,
      selectedNoteID: notes.first?.id,
      folders: folders
    )
    if let panelWidth, let panelHeight {
      state.preferences.panelWidth = Double(panelWidth)
      state.preferences.panelHeight = Double(panelHeight)
    }
    self.state = state

    if sizing == .storedPreferences, statusButtonFrame == nil {
      throw MenuScrollFixtureError.missingStatusFrame
    }
    let statusFixture: MenuScrollStatusButtonFixture?
    if let frame = statusButtonFrame {
      statusFixture = MenuScrollStatusButtonFixture(screenFrame: frame)
    } else {
      statusFixture = nil
    }
    let geometry: MenuPanelGeometryStore?
    if let fixture = statusFixture {
      let store = MenuPanelGeometryStore(windows: { [fixture.window] })
      store.rememberCompletedSide(.right)
      geometry = store
    } else {
      geometry = nil
    }
    runtime = DictationRuntime(appState: state, applicationSupportURL: root)
    status = statusFixture

    let panel = NotesPanel(
      dictationRuntime: runtime,
      sizing: sizing == .container ? .container : .storedPreferences
    )
    .environmentObject(state)
    let styled = geometry.map { AnyView(panel.environment(\.menuPanelGeometryStore, $0)) }
      ?? AnyView(panel)
    host = NSHostingView(
      rootView: sizing == .container
        ? AnyView(styled.frame(maxWidth: .infinity, maxHeight: .infinity))
        : styled
    )
    window = NSWindow(
      contentRect: CGRect(
        x: statusButtonFrame.map { $0.maxX - width } ?? -10_000,
        y: statusButtonFrame.map { $0.minY - height } ?? -10_000,
        width: width,
        height: height
      ),
      styleMask: sizing == .container ? [.titled, .resizable] : .borderless,
      backing: .buffered,
      defer: false
    )
    window.isReleasedWhenClosed = false
    window.contentView = host
    if sizing == .container {
      window.makeKeyAndOrderFront(nil)
    } else {
      window.orderFront(nil)
    }
    await settle()
  }

  func settle() async {
    await menuScrollSettle(host)
  }

  func resize(to width: CGFloat, height: CGFloat = 430) async {
    window.setContentSize(NSSize(width: width, height: height))
    await settle()
  }

  /// Public AppKit safe-area input on the hosting view's own window: full-size
  /// content plus a toolbar puts the content under the titlebar, which raises
  /// the hosting view's top safe-area inset.
  func setWindowChromeSafeAreaProbe(_ installed: Bool) {
    if installed {
      window.styleMask.insert(.fullSizeContentView)
      let toolbar = NSToolbar(identifier: "menu-notes-scroll-safe-area-probe")
      toolbar.displayMode = .iconOnly
      window.toolbarStyle = .unified
      window.toolbar = toolbar
    } else {
      window.toolbar = nil
      window.styleMask.remove(.fullSizeContentView)
    }
  }

  var tabDestination: FluidTabDestinationView? { menuScrollTabDestination(in: host) }

  func folderScrollView() throws -> NSScrollView {
    try menuScrollFolderScrollView(in: host)
  }

  var hasTabOverflow: Bool {
    menuScrollElement(host, identifier: "note-tab-overflow") != nil
  }

  var tabOverflowHiddenCount: Int? {
    guard
      let element = menuScrollElement(host, identifier: "note-tab-overflow"),
      element.responds(to: NSSelectorFromString("accessibilityValue")),
      let value = element.perform(NSSelectorFromString("accessibilityValue"))?
        .takeUnretainedValue() as? String
    else { return nil }
    return value.split(separator: " ").first.flatMap { Int($0) }
  }

  var hasFolderOverflow: Bool {
    menuScrollElement(host, label: "Reveal earlier folders") != nil
      && menuScrollElement(host, label: "Reveal later folders") != nil
  }

  var editorString: String? {
    menuScrollDescendants(in: host, as: ListAwareTextView.self).first?.string
  }

  var selectedBody: String? {
    guard let id = state.workspace.selectedNoteID else { return nil }
    return notes.first(where: { $0.id == id })?.body
  }

  func resizeHost() -> MenuPanelResizeHostView? {
    menuScrollDescendants(in: host, as: MenuPanelResizeHostView.self).first
  }

  func close() {
    window.contentView = nil
    window.orderOut(nil)
    window.close()
    status?.close()
    NSApplication.shared.accessibilitySetValue(
      previousAccessibilityValue,
      forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    )
    let runtime = self.runtime
    let root = self.root
    Task {
      await runtime.shutdown()
      try? FileManager.default.removeItem(at: root)
    }
  }
}

private enum MenuScrollFixtureError: Error {
  case missingStatusFrame
}

/// Minimal public-AppKit status button host so `MenuPanelGeometryStore` can
/// resolve a status frame for the resize host without a real menu bar item.
@MainActor
private final class MenuScrollStatusButtonFixture {
  let window: NSWindow

  init(screenFrame: CGRect) {
    let windowFrame = CGRect(
      x: screenFrame.minX - 10,
      y: screenFrame.minY - 6,
      width: max(screenFrame.width + 20, 80),
      height: max(screenFrame.height + 12, 40)
    )
    window = NSWindow(
      contentRect: windowFrame,
      styleMask: .borderless,
      backing: .buffered,
      defer: false
    )
    window.isReleasedWhenClosed = false
    let root = NSView(frame: CGRect(origin: .zero, size: windowFrame.size))
    let container = NSView(frame: root.bounds)
    let button = NSStatusBarButton(
      frame: CGRect(x: 10, y: 6, width: screenFrame.width, height: screenFrame.height)
    )
    container.addSubview(button)
    root.addSubview(container)
    window.contentView = root
  }

  func close() {
    window.orderOut(nil)
    window.contentView = nil
    window.close()
  }
}

// MARK: - Shared strip assertions

@MainActor
private func menuScrollRequireStripStates(
  _ fixture: MenuNotesScrollFixture,
  tabOverflow: Bool,
  folderOverflow: Bool,
  at width: CGFloat
) throws {
  try #require(
    fixture.hasTabOverflow == tabOverflow,
    "Tab overflow at \(width)pt should be \(tabOverflow)"
  )
  try #require(
    fixture.hasFolderOverflow == folderOverflow,
    "Folder overflow at \(width)pt should be \(folderOverflow)"
  )
}

@MainActor
private func menuScrollAssertStrips(
  _ fixture: MenuNotesScrollFixture,
  destination: FluidTabDestinationView,
  folder: NSScrollView,
  folderDocument: NSView,
  selected: UUID,
  body: String,
  tabOverflow: Bool,
  folderOverflow: Bool,
  previous: (width: CGFloat, tab: CGFloat, folder: CGFloat, tabOverflow: Bool, folderOverflow: Bool)
) throws {
  let sameDestination = fixture.tabDestination === destination
  let folderScroll = try? fixture.folderScrollView()
  let sameFolderScroll = folderScroll === folder
  let sameFolderDocument = folder.documentView === folderDocument
  let sameSelection = fixture.state.workspace.selectedNoteID == selected
  let sameBody = fixture.editorString == body
  #expect(sameDestination, "Tab strip rebuilt its native destination view")
  #expect(sameFolderScroll, "Folder strip rebuilt its scroll view")
  #expect(sameFolderDocument, "Folder strip rebuilt its document view")
  #expect(sameSelection, "Selection changed")
  #expect(sameBody, "Editor body changed")

  let frames = destination.sourceFrames()
  #expect(!frames.isEmpty, "The tab strip must publish measured tab frames")
  for frame in frames.values {
    #expect(abs(frame.height - NoteTabCompression.tabHeight) <= 0.5)
    #expect(frame.width >= NoteTabCompression.minimumWidth - 0.5)
    #expect(frame.width <= NoteTabCompression.preferredWidth + 0.5)
    #expect(frame.minX >= -0.5)
    #expect(frame.maxX <= destination.bounds.width + 0.5)
  }
  let orderedFrames = frames.values.sorted { $0.minX < $1.minX }
  for (leading, trailing) in zip(orderedFrames, orderedFrames.dropFirst()) {
    #expect(
      leading.maxX <= trailing.minX + 0.5,
      "Visible tab frames must not overlap inside the strip"
    )
  }
  let selectedFrame = try #require(
    frames[selected],
    "The selected tab must stay visible while the strip compresses"
  )
  let inactiveFrames = frames.filter { $0.key != selected }.values
  if let inactive = inactiveFrames.first {
    #expect(inactiveFrames.allSatisfy { abs($0.width - inactive.width) <= 0.5 })
    #expect(selectedFrame.width >= inactive.width - 0.5)
    if inactive.width < NoteTabCompression.minimumActiveWidth - 0.5 {
      #expect(abs(selectedFrame.width - NoteTabCompression.minimumActiveWidth) <= 0.5)
    } else {
      #expect(abs(selectedFrame.width - inactive.width) <= 0.5)
    }
  }

  let trigger = menuScrollElement(fixture.host, identifier: "note-tab-overflow")
  if tabOverflow {
    let trigger = try #require(trigger, "The +N trigger is missing while the tab strip overflows")
    #expect(menuScrollAccessibilityLabel(trigger) == "Show open notes")
    #expect(fixture.tabOverflowHiddenCount == fixture.notes.count - frames.count)
  } else {
    #expect(trigger == nil, "The +N trigger is shown while the tab strip fits")
    #expect(frames.count == fixture.notes.count, "A fitting strip must show every tab")
  }

  let earlierFolder = menuScrollElement(fixture.host, label: "Reveal earlier folders")
  let laterFolder = menuScrollElement(fixture.host, label: "Reveal later folders")
  if folderOverflow {
    try #require(earlierFolder != nil, "Folder rail is missing while the folder strip overflows")
    try #require(laterFolder != nil, "Folder rail is missing while the folder strip overflows")
    #expect(menuScrollAccessibilityLabel(laterFolder) == "Reveal later folders")
  } else {
    #expect(earlierFolder == nil, "Folder rail is shown while the folder strip fits")
    #expect(laterFolder == nil, "Folder rail is shown while the folder strip fits")
  }

  let deltaWidth = fixture.window.frame.width - previous.width
  let expectedTabDelta = deltaWidth
  let expectedFolderDelta =
    deltaWidth - (folderOverflow ? menuScrollFolderRail : 0)
    + (previous.folderOverflow ? menuScrollFolderRail : 0)
  #expect(
    abs((destination.bounds.width - previous.tab) - expectedTabDelta) <= 2,
    "The full-width tab strip did not track the resize"
  )
  // Below the folder chrome's own width the viewport clamps at zero, so a
  // viewport delta is only meaningful while the band still has room.
  if fixture.window.frame.width >= 320 {
    #expect(
      abs((folder.contentView.bounds.width - previous.folder) - expectedFolderDelta) <= 2,
      "Folder viewport did not track the resize by one rail decision"
    )
  }
}

@MainActor
private func menuScrollMeasureThreshold(
  _ fixture: MenuNotesScrollFixture,
  from high: CGFloat,
  to low: CGFloat,
  isOverflowing: (MenuNotesScrollFixture) -> Bool
) async throws -> CGFloat {
  var fitted = high
  var overflowing: CGFloat?
  var width = high
  while width > low {
    width -= 20
    await fixture.resize(to: width)
    if isOverflowing(fixture) {
      overflowing = width
      break
    }
    fitted = width
  }
  var lower = try #require(
    overflowing, "No overflow crossing between \(high)pt and \(low)pt")
  var upper = fitted
  while upper - lower > 1 {
    let midpoint = (upper + lower) / 2
    await fixture.resize(to: midpoint)
    if isOverflowing(fixture) {
      lower = midpoint
    } else {
      upper = midpoint
    }
  }
  return (upper + lower) / 2
}

// MARK: - Tests

@Test @MainActor
func hostedStripsCrossOverflowOneAtATimeAndSurviveASafeAreaChange() async throws {
  let fixture = try await MenuNotesScrollFixture(
    width: 1_100, sizing: .container, noteCount: 6
  )
  defer { fixture.close() }

  let destination = try #require(
    fixture.tabDestination,
    "The tab strip must host its native destination view"
  )
  let folder = try fixture.folderScrollView()
  let folderDocument = try #require(folder.documentView)
  let selected = try #require(fixture.state.workspace.selectedNoteID)
  let body = try #require(fixture.selectedBody)

  // Calibrate the app's own crossings, then derive every test width from them.
  let folderThreshold = try await menuScrollMeasureThreshold(
    fixture, from: 1_100, to: 560
  ) { $0.hasFolderOverflow }
  let tabThreshold = try await menuScrollMeasureThreshold(
    fixture, from: 520, to: 300
  ) { $0.hasTabOverflow }
  let bothFit = max(folderThreshold, tabThreshold) + 60
  let folderOnly = folderThreshold - 40
  let bothOverflow = tabThreshold - 40
  try #require(
    folderOnly > tabThreshold + 20,
    "Folder threshold \(folderThreshold) does not clear tab threshold \(tabThreshold)"
  )
  try #require(
    bothOverflow < folderThreshold - 20,
    "Tab threshold \(tabThreshold) does not clear the folder threshold \(folderThreshold)"
  )

  var previous = (
    width: fixture.window.frame.width,
    tab: destination.bounds.width,
    folder: folder.contentView.bounds.width,
    tabOverflow: fixture.hasTabOverflow,
    folderOverflow: fixture.hasFolderOverflow
  )
  let states: [(width: CGFloat, tabOverflow: Bool, folderOverflow: Bool)] = [
    (bothFit, false, false),
    (folderOnly, false, true),
    (bothOverflow, true, true),
    (bothFit, false, false),
  ]
  for state in states {
    await fixture.resize(to: state.width)
    try menuScrollRequireStripStates(
      fixture,
      tabOverflow: state.tabOverflow,
      folderOverflow: state.folderOverflow,
      at: state.width
    )
    try menuScrollAssertStrips(
      fixture,
      destination: destination,
      folder: folder,
      folderDocument: folderDocument,
      selected: selected,
      body: body,
      tabOverflow: state.tabOverflow,
      folderOverflow: state.folderOverflow,
      previous: previous
    )
    previous = (
      width: fixture.window.frame.width,
      tab: destination.bounds.width,
      folder: folder.contentView.bounds.width,
      tabOverflow: state.tabOverflow,
      folderOverflow: state.folderOverflow
    )
  }

  // The folder rail's own scroll action must still work through local presses
  // while the folder strip overflows and its band still has room.
  await fixture.resize(to: folderOnly)
  try menuScrollRequireStripStates(
    fixture, tabOverflow: false, folderOverflow: true, at: folderOnly)
  #expect(abs(folder.contentView.bounds.minX) <= 0.5)
  let later = try #require(menuScrollElement(fixture.host, label: "Reveal later folders"))
  #expect(menuScrollPress(later))
  await fixture.settle()
  let trailing = folder.contentView.bounds.minX
  #expect(trailing > 0, "Reveal later folders did not scroll the strip")
  let earlier = try #require(menuScrollElement(fixture.host, label: "Reveal earlier folders"))
  #expect(menuScrollPress(earlier))
  await fixture.settle()
  #expect(folder.contentView.bounds.minX < trailing - 1)

  await fixture.resize(to: bothOverflow)
  try menuScrollRequireStripStates(
    fixture, tabOverflow: true, folderOverflow: true, at: bothOverflow)

  // Public AppKit safe-area change on the hosting view's window. The premise is
  // required: if the hosting view does not observe the inset, this control is
  // not exercising a safe-area change and must fail.
  let insetsBefore = fixture.host.safeAreaInsets.top
  let tabViewport = destination.bounds.size
  let folderViewport = folder.contentView.bounds.size
  let folderOffset = folder.contentView.bounds.minX
  fixture.setWindowChromeSafeAreaProbe(true)
  await fixture.settle()
  let insetsAfter = fixture.host.safeAreaInsets.top
  try #require(
    insetsAfter > insetsBefore,
    "The hosting view must observe the window's public AppKit safe-area inset"
  )
  try menuScrollRequireStripStates(
    fixture, tabOverflow: true, folderOverflow: true, at: bothOverflow)
  let sameDestination = fixture.tabDestination === destination
  let folderScroll = try? fixture.folderScrollView()
  let sameFolderScroll = folderScroll === folder
  let sameFolderDocument = folder.documentView === folderDocument
  #expect(sameDestination, "Tab strip rebuilt its destination view across a safe-area change")
  #expect(sameFolderScroll, "Folder strip rebuilt its scroll view across a safe-area change")
  #expect(sameFolderDocument, "Folder strip rebuilt its document view across a safe-area change")
  #expect(abs(destination.bounds.width - tabViewport.width) <= 0.5)
  #expect(abs(folder.contentView.bounds.width - folderViewport.width) <= 0.5)
  #expect(abs(folder.contentView.bounds.minX - folderOffset) <= 0.5)
  #expect(fixture.state.workspace.selectedNoteID == selected)
  #expect(fixture.editorString == body)

  fixture.setWindowChromeSafeAreaProbe(false)
  await fixture.settle()
  try menuScrollRequireStripStates(
    fixture, tabOverflow: true, folderOverflow: true, at: bothOverflow)
  #expect(abs(destination.bounds.width - tabViewport.width) <= 0.5)
  #expect(abs(folder.contentView.bounds.width - folderViewport.width) <= 0.5)
  await fixture.state.quiescePersistenceForTesting()
}

@Test(menuScrollHostedGeometry, arguments: [800, 1_150]) @MainActor
func hostedMenuResizeReleaseAcrossBothThresholdsKeepsScrollGeometry(widthBudget: Int) async throws {
  let screen = try #require(NSScreen.main)
  let visible = screen.visibleFrame
  let rightMargin: CGFloat = 12
  let buttonFrame = CGRect(
    x: visible.maxX - rightMargin - 34, y: visible.maxY + 2, width: 34, height: 22)
  let wideWidth = min(1_040, min(visible.width, CGFloat(widthBudget)) - rightMargin)
  let fixture = try await MenuNotesScrollFixture(
    width: 720,
    height: 415,
    sizing: .storedPreferences,
    statusButtonFrame: buttonFrame,
    panelWidth: 720,
    panelHeight: 415,
    noteCount: 8,
    folderCount: wideWidth < 1_040 ? 4 : 5
  )
  defer { fixture.close() }

  let tab = try #require(fixture.tabDestination)
  let folder = try fixture.folderScrollView()
  let folderDocument = try #require(folder.documentView)
  let selected = try #require(fixture.state.workspace.selectedNoteID)
  let body = try #require(fixture.selectedBody)
  let resizeHosts = menuScrollDescendants(in: fixture.host, as: MenuPanelResizeHostView.self)
  try #require(resizeHosts.count == 1, "The stored-preferences panel must install one resize host")
  let resizeHost = try #require(resizeHosts.first)
  let start = resizeHost.convert(
    CGPoint(x: resizeHost.bounds.minX + 1, y: resizeHost.bounds.midY),
    to: nil
  )
  let admitted = await menuScrollResizeBeginReadiness(
    resizeHost, at: start, in: fixture.window)
  try #require(admitted, "Resize admission refused, so the release path was not exercised")

  let screenStart = fixture.window.convertPoint(toScreen: start)
  let startWidth = fixture.window.frame.width
  var last = screenStart
  var eventNumber = 300
  menuScrollSendMouse(.leftMouseDown, at: start, in: fixture.window, number: eventNumber)

  func drag(to width: CGFloat) async throws {
    let from = fixture.window.frame.width
    for step in 1...40 {
      let next = from + (width - from) * CGFloat(step) / 40
      last = CGPoint(x: screenStart.x + startWidth - next, y: screenStart.y)
      eventNumber += 1
      menuScrollSendMouse(
        .leftMouseDragged, atScreen: last, in: fixture.window, number: eventNumber)
      try await Task.sleep(for: .milliseconds(12))
    }
    await fixture.settle()
    #expect(abs(fixture.window.frame.width - width) <= 2)
  }

  var previous = (
    width: fixture.window.frame.width,
    tab: tab.bounds.width,
    folder: folder.contentView.bounds.width,
    tabOverflow: fixture.hasTabOverflow,
    folderOverflow: fixture.hasFolderOverflow
  )

  // Narrow until both strips must overflow, then widen until both must fit
  // again. The release must not change either state or either viewport.
  try await drag(to: 480)
  try menuScrollRequireStripStates(fixture, tabOverflow: true, folderOverflow: true, at: 480)
  try menuScrollAssertStrips(
    fixture,
    destination: tab,
    folder: folder,
    folderDocument: folderDocument,
    selected: selected,
    body: body,
    tabOverflow: true,
    folderOverflow: true,
    previous: previous
  )
  previous = (
    width: fixture.window.frame.width,
    tab: tab.bounds.width,
    folder: folder.contentView.bounds.width,
    tabOverflow: true,
    folderOverflow: true
  )

  try await drag(to: wideWidth)
  try menuScrollRequireStripStates(fixture, tabOverflow: false, folderOverflow: false, at: wideWidth)
  try menuScrollAssertStrips(
    fixture,
    destination: tab,
    folder: folder,
    folderDocument: folderDocument,
    selected: selected,
    body: body,
    tabOverflow: false,
    folderOverflow: false,
    previous: previous
  )
  let releasedTabViewport = tab.bounds.width
  let releasedFolderViewport = folder.contentView.bounds.width

  menuScrollSendMouse(
    .leftMouseUp, atScreen: last, in: fixture.window, number: eventNumber + 1)
  try await Task.sleep(for: .milliseconds(300))
  await fixture.settle()

  try menuScrollRequireStripStates(fixture, tabOverflow: false, folderOverflow: false, at: wideWidth)
  let sameTabDestination = fixture.tabDestination === tab
  let folderScroll = try? fixture.folderScrollView()
  let sameFolderScroll = folderScroll === folder
  let sameFolderDocument = folder.documentView === folderDocument
  let tabViewport = tab.bounds.width
  let folderViewport = folder.contentView.bounds.width
  #expect(sameTabDestination, "A release must not rebuild the tab destination view")
  #expect(sameFolderScroll, "A release must not rebuild the folder scroll view")
  #expect(sameFolderDocument, "A release must not rebuild the folder document view")
  #expect(abs(tabViewport - releasedTabViewport) <= 0.5)
  #expect(abs(folderViewport - releasedFolderViewport) <= 0.5)
  #expect(fixture.state.workspace.selectedNoteID == selected)
  #expect(fixture.editorString == body)
  #expect(abs(CGFloat(fixture.state.preferences.panelWidth) - fixture.window.frame.width) <= 2)
  await fixture.state.quiescePersistenceForTesting()
}

@MainActor
@Test(menuScrollHostedGeometry, arguments: [800, 1_150])
func hostedMenuResizeRepeatedReversalsAndCrossingsPreserveScrollGeometry(widthBudget: Int)
  async throws
{
  let screen = try #require(NSScreen.main)
  let visible = screen.visibleFrame
  let button = CGRect(x: visible.midX - 17, y: visible.maxY + 2, width: 34, height: 22)
  let budget = min(visible.width, CGFloat(widthBudget))
  let widest = min(540, (budget / 2 + button.width / 2 - 8).rounded(.down))
  let floor: CGFloat = 380
  let room = widest - floor
  let narrow = floor + (room * 0.3125).rounded(.down)
  let initial = floor + (room * 0.8125).rounded(.down)
  let alternate = floor + (room * 0.5625).rounded(.down)
  let fixture = try await MenuNotesScrollFixture(
    width: initial,
    height: 415,
    sizing: .storedPreferences,
    statusButtonFrame: button,
    panelWidth: initial,
    panelHeight: 415,
    noteCount: 8
  )
  defer { fixture.close() }

  let resizeHost = try #require(fixture.resizeHost())
  let tab = try #require(fixture.tabDestination)
  let folder = try fixture.folderScrollView()
  let folderDocument = try #require(folder.documentView)
  let selected = try #require(fixture.state.workspace.selectedNoteID)
  let body = try #require(fixture.selectedBody)
  let top = fixture.window.frame.maxY
  let height = fixture.window.frame.height
  var eventNumber = 500

  func checkFrame(side: MenuPanelFixedSide, width: CGFloat) throws {
    let frame = fixture.window.frame
    try #require(abs(frame.width - width) <= 0.5)
    #expect(frame.maxY == top)
    #expect(frame.height == height)
    #expect(visible.contains(frame))
    if side == .right {
      #expect(frame.maxX == button.maxX)
    } else {
      #expect(frame.minX == button.minX)
    }
  }

  func checkHostedViews() throws {
    let currentFolder = try fixture.folderScrollView()
    #expect(fixture.resizeHost() === resizeHost)
    #expect(fixture.tabDestination === tab)
    #expect(currentFolder === folder)
    #expect(folder.documentView === folderDocument)
    #expect(tab.bounds.width > 0)
    #expect(folder.contentView.bounds.width > 0)
    #expect(tab.bounds.width <= fixture.window.frame.width)
    #expect(folder.contentView.bounds.width <= fixture.window.frame.width)
    let frames = tab.sourceFrames()
    #expect(!frames.isEmpty)
    #expect(frames[selected] != nil)
    #expect(fixture.state.workspace.selectedNoteID == selected)
    #expect(fixture.editorString == body)
  }

  var expectedWidth = initial
  for cycle in 0..<8 {
    let startsOnRight = cycle.isMultiple(of: 2)
    let startSide: MenuPanelFixedSide = startsOnRight ? .right : .left
    let otherSide: MenuPanelFixedSide = startsOnRight ? .left : .right
    try checkFrame(side: startSide, width: expectedWidth)
    let bounds = resizeHost.bounds
    let start = resizeHost.convert(
      CGPoint(x: startsOnRight ? bounds.minX + 1 : bounds.maxX - 1, y: bounds.midY),
      to: nil
    )
    let admitted = await menuScrollResizeBeginReadiness(resizeHost, at: start, in: fixture.window)
    try #require(admitted, "Gesture \(cycle + 1) never reached the resize handler")
    let y = fixture.window.convertPoint(toScreen: start).y
    let storedWidth = fixture.state.preferences.panelWidth
    eventNumber += 1
    menuScrollSendMouse(.leftMouseDown, at: start, in: fixture.window, number: eventNumber)

    func drag(to x: CGFloat, side: MenuPanelFixedSide, width: CGFloat) async throws {
      eventNumber += 1
      menuScrollSendMouse(
        .leftMouseDragged, atScreen: CGPoint(x: x, y: y), in: fixture.window,
        number: eventNumber)
      try checkFrame(side: side, width: width)
      await fixture.settle()
      try checkFrame(side: side, width: width)
      try checkHostedViews()
      #expect(fixture.state.preferences.panelWidth == storedWidth)
    }

    let startEdge = startsOnRight ? button.maxX : button.minX
    let releaseEdge = startsOnRight ? button.minX : button.maxX
    let direction: CGFloat = startsOnRight ? 1 : -1
    try await drag(to: startEdge - direction * (narrow - 1), side: startSide, width: narrow)
    try await drag(to: startEdge - direction * (widest - 1), side: startSide, width: widest)
    try await drag(to: button.midX + direction * 6, side: otherSide, width: floor)
    try await drag(to: button.midX - direction * 6, side: startSide, width: floor)
    try await drag(to: button.midX + direction * 6, side: otherSide, width: floor)

    expectedWidth = cycle.isMultiple(of: 2) ? alternate : initial
    let releaseX = releaseEdge + direction * (expectedWidth - 1)
    try await drag(to: releaseX, side: otherSide, width: expectedWidth)
    let releasedFrame = fixture.window.frame
    let tabViewport = tab.bounds
    let folderViewport = folder.contentView.bounds
    eventNumber += 1
    menuScrollSendMouse(
      .leftMouseUp, atScreen: CGPoint(x: releaseX, y: y), in: fixture.window, number: eventNumber)
    #expect(fixture.window.frame == releasedFrame)
    await fixture.settle()
    try checkFrame(side: otherSide, width: expectedWidth)
    try checkHostedViews()
    #expect(fixture.window.frame == releasedFrame)
    #expect(tab.bounds == tabViewport)
    #expect(folder.contentView.bounds == folderViewport)
    #expect(abs(CGFloat(fixture.state.preferences.panelWidth) - expectedWidth) <= 0.5)
  }
  await fixture.state.quiescePersistenceForTesting()
}

@MainActor
private func menuScrollResizeBeginReadiness(
  _ host: MenuPanelResizeHostView,
  at locationInWindow: CGPoint,
  in window: NSWindow
) async -> Bool {
  let deadline = ContinuousClock.now + .seconds(5)
  var readiness = host.beginReadiness(at: locationInWindow, in: window)
  while case .reconciling = readiness, ContinuousClock.now < deadline {
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      DispatchQueue.main.async { continuation.resume() }
    }
    readiness = host.beginReadiness(at: locationInWindow, in: window)
  }
  guard ContinuousClock.now < deadline else { return false }
  if case .ready = readiness { return true }
  return false
}
