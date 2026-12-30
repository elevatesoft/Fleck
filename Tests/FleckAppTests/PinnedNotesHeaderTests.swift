import AppKit
import FleckCore
import SwiftUI
import Testing

@testable import FleckApp

@Test(arguments: [CGFloat(480), CGFloat(720)])
@MainActor func pinnedNotesHeaderAlignsNativeControlsAtBothDesignWidths(width: CGFloat) async throws {
  _ = NSApplication.shared
  let size = NSSize(width: width, height: 430)
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  let state = AppState(store: LocalStore(rootURL: root), saveOperation: { _, _, _, _ in .committed })
  await state.waitUntilInitialLoad()
  let note = Note(title: "Pinned header", body: "Synthetic note for header layout.", folderID: nil)
  state.workspace = Workspace(notes: [note], selectedNoteID: note.id, folders: [])
  state.updatePreferences {
    $0.theme = .dark
    $0.colorTheme = .monochrome
    $0.chromeAppearance = .solid
  }
  let runtime = DictationRuntime(appState: state, applicationSupportURL: root)
  let window = NSWindow(
    contentRect: NSRect(origin: .zero, size: size),
    styleMask: [.titled, .closable, .miniaturizable, .resizable],
    backing: .buffered,
    defer: false
  )
  window.appearance = NSAppearance(named: .darkAqua)
  let host = NSHostingView(rootView: FleckThemeTestRoot(state: state) {
    NotesPanel(dictationRuntime: runtime, isPinned: true, sizing: .container)
      .ignoresSafeArea(.container, edges: .top)
  })
  window.contentView = host
  let presenter = OnboardingWindowPresenter.Coordinator(
    visibleFrameProvider: { _ in NSRect(x: 0, y: 0, width: 1000, height: 800) }
  )
  presenter.apply(gateState: .complete, completedSize: size, onCompletedResize: { _ in }, to: window)
  for _ in 0..<5 {
    host.layoutSubtreeIfNeeded()
    await Task.yield()
  }

  #expect(host.bounds.size == size)
  #expect(window.titleVisibility == .hidden)
  #expect(window.titlebarAppearsTransparent)
  let controls: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
  let contentFrame = host.convert(host.bounds, to: nil)
  for (type, x) in zip(controls, [CGFloat(18.5), 41.5, 64.5]) {
    let control = try #require(window.standardWindowButton(type))
    #expect(!control.isHidden)
    let frame = control.convert(control.bounds, to: nil)
    #expect(abs(frame.midX - (contentFrame.minX + x)) < 0.51)
    #expect(abs(frame.midY - (contentFrame.maxY - 20)) < 0.51)
  }
  await runtime.shutdown()

  if let path = ProcessInfo.processInfo.environment["FLECK_PINNED_HEADER_CAPTURE_DIR"] {
    let close = try #require(window.standardWindowButton(.closeButton))
    var ancestor = host.superview
    while let view = ancestor, !close.isDescendant(of: view) { ancestor = view.superview }
    let surface = try #require(ancestor)
    let rect = surface.convert(
      NSRect(x: contentFrame.minX, y: contentFrame.maxY - 40, width: width, height: 40),
      from: nil
    )
    surface.displayIfNeeded()
    let image = try #require(surface.bitmapImageRepForCachingDisplay(in: rect))
    surface.cacheDisplay(in: rect, to: image)
    try #require(image.representation(using: .png, properties: [:]))
      .write(to: URL(fileURLWithPath: path).appendingPathComponent("pinned-header-\(Int(width)).png"))
  }
}

@Test(arguments: [false, true])
@MainActor func pinnedMonochromeHeaderMatchesNavigationBackground(customBackground: Bool) async throws {
  let image = try await pinnedNotesHeaderImage(customBackground: customBackground)
  let strip = try #require(image.colorAt(x: image.pixelsWide / 2, y: image.pixelsHigh / 6))
  let navigation = try #require(image.colorAt(x: image.pixelsWide / 2, y: image.pixelsHigh * 5 / 6))
  let stripHex = try #require(FleckColorHex.hex(from: strip))
  #expect(stripHex == FleckColorHex.hex(from: navigation))
  #expect(stripHex == (customBackground ? "#323044" : "#191A1B"))
}

@MainActor private func pinnedNotesHeaderImage(
  customBackground: Bool
) async throws -> NSBitmapImageRep {
  _ = NSApplication.shared
  let size = NSSize(width: 720, height: 430)
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  let state = AppState(store: LocalStore(rootURL: root), saveOperation: { _, _, _, _ in .committed })
  await state.waitUntilInitialLoad()
  let note = Note(title: "Pinned header", body: "Synthetic note for header colors.", folderID: nil)
  state.workspace = Workspace(notes: [note], selectedNoteID: note.id, folders: [])
  state.updatePreferences {
    $0.theme = .dark
    $0.colorTheme = .monochrome
    $0.chromeAppearance = .solid
    if customBackground {
      var colors = FleckCustomColors()
      colors.set("#323044", for: .editorOpaque, in: .dark)
      $0.customColors = colors
    }
  }
  let runtime = DictationRuntime(appState: state, applicationSupportURL: root)
  let window = NSWindow(
    contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false
  )
  window.appearance = NSAppearance(named: .darkAqua)
  let host = NSHostingView(rootView: FleckThemeTestRoot(state: state) {
    NotesPanel(dictationRuntime: runtime, isPinned: true, sizing: .container)
  })
  window.contentView = host
  window.setContentSize(size)
  defer { window.contentView = nil }
  for _ in 0..<5 {
    host.layoutSubtreeIfNeeded()
    await Task.yield()
  }
  do {
    let rect = NSRect(x: 0, y: host.isFlipped ? 0 : host.bounds.height - 60, width: host.bounds.width, height: 60)
    let image = try #require(host.bitmapImageRepForCachingDisplay(in: rect))
    host.cacheDisplay(in: rect, to: image)
    await runtime.shutdown()
    return image
  } catch {
    await runtime.shutdown()
    throw error
  }
}
