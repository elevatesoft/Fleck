import AppKit
import Foundation
import QuartzCore
import SwiftUI
import Testing

@testable import FleckApp
import FleckCore

private final class NativePreviewDraggingSessionProbe: NSDraggingSession {}

private final class TabDropTestInfo: NSObject, NSDraggingInfo {
  let draggingDestinationWindow: NSWindow?
  let draggingSourceOperationMask: NSDragOperation = .move
  let draggingLocation: NSPoint
  let draggedImageLocation: NSPoint = .zero
  let draggedImage: NSImage? = nil
  let draggingPasteboard: NSPasteboard
  let draggingSource: Any?
  let draggingSequenceNumber = 1
  var draggingFormation: NSDraggingFormation = .none
  var animatesToDestination = true
  var numberOfValidItemsForDrop = 1
  let springLoadingHighlight: NSSpringLoadingHighlight = .none

  @MainActor
  init(window: NSWindow, location: NSPoint, pasteboard: NSPasteboard, source: NSView) {
    draggingDestinationWindow = window
    draggingLocation = location
    draggingPasteboard = pasteboard
    draggingSource = source
  }

  func slideDraggedImage(to screenPoint: NSPoint) {}
  override func namesOfPromisedFilesDropped(atDestination dropDestination: URL) -> [String]? { nil }
  func enumerateDraggingItems(
    options enumOpts: NSDraggingItemEnumerationOptions, for view: NSView?, classes classArray: [AnyClass],
    searchOptions: [NSPasteboard.ReadingOptionKey: Any],
    using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
  ) {}
  func resetSpringLoading() {}
}

private func nativeTabDragReadableForegroundFraction(in image: NSImage,
  lightForeground: Bool) -> Double {
  guard let bitmap = image.representations.first as? NSBitmapImageRep,
    bitmap.pixelsWide > 8, bitmap.pixelsHigh > 8
  else { return 0 }
  let scale = max(1, CGFloat(bitmap.pixelsHigh) / image.size.height)
  let leadingInset = max(2, Int((20 * scale).rounded(.up)))
  let trailingInset = max(2, Int((4 * scale).rounded(.up)))
  let verticalInset = max(2, Int((4 * scale).rounded(.up)))
  let xs = leadingInset..<(bitmap.pixelsWide - trailingInset)
  let ys = verticalInset..<(bitmap.pixelsHigh - verticalInset)
  let pixelCount = xs.count * ys.count
  let foregroundCount = ys.reduce(0) { count, y in
    count + xs.filter { x in
      guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)
      else { return false }
      let luminance = 0.2126 * color.redComponent
        + 0.7152 * color.greenComponent
        + 0.0722 * color.blueComponent
      let backgroundLuminance: CGFloat = lightForeground ? 0 : 1
      let compositedLuminance = color.alphaComponent * luminance
        + (1 - color.alphaComponent) * backgroundLuminance
      return lightForeground ? compositedLuminance > 0.55 : compositedLuminance < 0.45
    }.count
  }
  return Double(foregroundCount) / Double(pixelCount)
}

private func nativeTabDragForegroundIsLight(_ color: NSColor) -> Bool {
  guard let color = color.usingColorSpace(.sRGB) else { return false }
  return 0.2126 * color.redComponent
    + 0.7152 * color.greenComponent
    + 0.0722 * color.blueComponent > 0.55
}

private func nativeTabDragMaximumPixelComponentDelta(from source: NSImage, to result: NSImage,
  outside excludedRect: NSRect? = nil) -> CGFloat {
  guard let sourceBitmap = source.representations.first as? NSBitmapImageRep,
    let resultBitmap = result.representations.first as? NSBitmapImageRep,
    sourceBitmap.pixelsWide == resultBitmap.pixelsWide,
    sourceBitmap.pixelsHigh == resultBitmap.pixelsHigh
  else { return .infinity }
  let scaleX = CGFloat(sourceBitmap.pixelsWide) / source.size.width
  let scaleY = CGFloat(sourceBitmap.pixelsHigh) / source.size.height
  var maximum: CGFloat = 0
  for y in 0..<sourceBitmap.pixelsHigh {
    for x in 0..<sourceBitmap.pixelsWide {
      let point = NSPoint(x: (CGFloat(x) + 0.5) / scaleX,
        y: source.size.height - (CGFloat(y) + 0.5) / scaleY)
      if excludedRect?.contains(point) == true { continue }
      guard let sourceColor = sourceBitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
        let resultColor = resultBitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)
      else { return .infinity }
      maximum = max(maximum, abs(sourceColor.alphaComponent - resultColor.alphaComponent))
      if sourceColor.alphaComponent > 0.01 || resultColor.alphaComponent > 0.01 {
        maximum = max(maximum, abs(sourceColor.redComponent - resultColor.redComponent))
        maximum = max(maximum, abs(sourceColor.greenComponent - resultColor.greenComponent))
        maximum = max(maximum, abs(sourceColor.blueComponent - resultColor.blueComponent))
      }
    }
  }
  return maximum
}

@Test func noteDropPresentationRejectsSameFolderAndInvalidDragStates() throws {
  let work = try Folder(id: UUID(), name: "Work")
  let other = try Folder(id: UUID(), name: "Other")
  let filed = Note(id: UUID(), title: "Filed", folderID: work.id)
  let unfiled = Note(id: UUID(), title: "Unfiled")
  let notes = [filed, unfiled]
  let folderIDs = Set([work.id, other.id])

  #expect(
    !NoteDropPresentation.isValidTarget(
      draggedSource: NoteDropSource(noteID: filed.id, sourceFolderID: work.id),
      targetFolderID: work.id,
      notes: notes,
      validTargetFolderIDs: folderIDs
    )
  )
  #expect(
    NoteDropPresentation.isValidTarget(
      draggedSource: NoteDropSource(noteID: filed.id, sourceFolderID: work.id),
      targetFolderID: other.id,
      notes: notes,
      validTargetFolderIDs: folderIDs
    )
  )
  #expect(
    !NoteDropPresentation.isValidTarget(
      draggedSource: NoteDropSource(noteID: unfiled.id, sourceFolderID: nil),
      targetFolderID: nil,
      notes: notes,
      validTargetFolderIDs: folderIDs
    )
  )
  #expect(
    NoteDropPresentation.isValidTarget(
      draggedSource: NoteDropSource(noteID: unfiled.id, sourceFolderID: nil),
      targetFolderID: work.id,
      notes: notes,
      validTargetFolderIDs: folderIDs
    )
  )
  #expect(
    !NoteDropPresentation.isValidTarget(
      draggedSource: nil,
      targetFolderID: work.id,
      notes: notes,
      validTargetFolderIDs: folderIDs
    )
  )
  #expect(
    !NoteDropPresentation.isValidTarget(
      draggedSource: NoteDropSource(noteID: UUID(), sourceFolderID: work.id),
      targetFolderID: work.id,
      notes: notes,
      validTargetFolderIDs: folderIDs
    )
  )
  #expect(
    !NoteDropPresentation.isValidTarget(
      draggedSource: NoteDropSource(noteID: filed.id, sourceFolderID: work.id),
      targetFolderID: UUID(),
      notes: notes,
      validTargetFolderIDs: folderIDs
    )
  )
}

@Test func noteDropPresentationFailsClosedWhenLiveNoteMovesAfterDragStarts() throws {
  let sourceFolder = try Folder(id: UUID(), name: "Source")
  let currentFolder = try Folder(id: UUID(), name: "Current")
  let thirdFolder = try Folder(id: UUID(), name: "Third")
  let noteID = UUID()
  let capturedSource = NoteDropSource(noteID: noteID, sourceFolderID: sourceFolder.id)
  let liveNote = Note(id: noteID, title: "Moved", folderID: currentFolder.id)
  let folderIDs = Set([sourceFolder.id, currentFolder.id, thirdFolder.id])

  for targetFolderID in [sourceFolder.id, currentFolder.id, thirdFolder.id] {
    #expect(
      !NoteDropPresentation.isValidTarget(
        draggedSource: capturedSource,
        targetFolderID: targetFolderID,
        notes: [liveNote],
        validTargetFolderIDs: folderIDs
      )
    )
  }
}

@Test func noteDropPresentationAllowsValidUnfiledAndFolderTransfers() throws {
  let folder = try Folder(id: UUID(), name: "Folder")
  let otherFolder = try Folder(id: UUID(), name: "Other")
  let filed = Note(id: UUID(), title: "Filed", folderID: folder.id)
  let unfiled = Note(id: UUID(), title: "Unfiled")
  let folderIDs = Set([folder.id, otherFolder.id])

  #expect(
    NoteDropPresentation.isValidTarget(
      draggedSource: NoteDropSource(noteID: filed.id, sourceFolderID: folder.id),
      targetFolderID: otherFolder.id,
      notes: [filed, unfiled],
      validTargetFolderIDs: folderIDs
    )
  )
  #expect(
    NoteDropPresentation.isValidTarget(
      draggedSource: NoteDropSource(noteID: unfiled.id, sourceFolderID: nil),
      targetFolderID: folder.id,
      notes: [filed, unfiled],
      validTargetFolderIDs: folderIDs
    )
  )
}

@Test func noteDragPayloadIsBoundToOneOriginatingPanelSession() throws {
  let source = try tabNotesPanelSource()
  let payload = try #require(
    source.components(separatedBy: "enum FolderDragPayload").last?
      .components(separatedBy: "enum NoteDropPresentation").first
  )
  let tabStrip = try #require(
    source.components(separatedBy: "private var tabStrip").last?
      .components(separatedBy: "private var motion").first
  )
  let navigator = try #require(
    source.components(separatedBy: "private struct FolderNavigator").last
  )
  let controller = try #require(
    source.range(of: "final class FluidTabDragController").flatMap { start in
      source.range(of: "final class FluidTabDestinationView", range: start.upperBound..<source.endIndex)
        .map { source[start.upperBound..<$0.lowerBound] }
    }
  )

  #expect(payload.contains("let dragSessionID: UUID"))
  #expect(payload.contains("static func noteProvider(source: NoteDropSource)"))
  #expect(payload.contains("loadDataRepresentation(forTypeIdentifier:"))
  #expect(!payload.contains("LocalNoteItemProvider"))
  #expect(tabStrip.contains("dragSessionID: interaction.sessionID"))
  #expect(tabStrip.contains("noteDropSource = source"))
  #expect(tabStrip.contains("noteProvider(source: source)"))
  #expect(tabStrip.contains("reorderDragSession?.cancel()"))
  #expect(controller.contains("session.acceptReorder"))
  #expect(navigator.contains("delegate: noteDropDelegate("))
  #expect(navigator.contains("expectedSource: NoteDropSource"))
  #expect(navigator.contains("dragSession.acceptNoteTransfer"))
  #expect(navigator.contains("draggedSource == expectedSource"))
  #expect(navigator.contains("if oldValue != newValue"))
  #expect(!navigator.contains("isTargeted: noteDropTargetBinding"))
}

@Test @MainActor func noteDragSessionRoundTripsAndRejectsOtherOrMissingSessions() async throws {
  let sessionID = UUID()
  let source = NoteDropSource(
    noteID: UUID(),
    sourceFolderID: UUID(),
    dragSessionID: sessionID
  )
  let encoded = try JSONEncoder().encode(source)

  #expect(FolderDragPayload.noteValue(from: encoded) == source)

  let otherSession = NoteDropSource(
    noteID: source.noteID,
    sourceFolderID: source.sourceFolderID,
    dragSessionID: UUID()
  )
  for providerSource in [otherSession, source] {
    let session = ReorderDropSession(source: source)
    var commits = 0
    let load = try #require(session.acceptDrop(from: [FolderDragPayload.noteProvider(source: providerSource)]) {
      commits += 1
    })
    session.end(operation: .move)
    await load.value
    #expect(commits == (providerSource == source ? 1 : 0))
  }

  let legacyPayload = Data(
    "{\"noteID\":\"\(source.noteID.uuidString)\",\"sourceFolderID\":null}".utf8
  )
  #expect(FolderDragPayload.noteValue(from: legacyPayload) == nil)
  #expect(FolderDragPayload.noteValue(from: Data("not-json".utf8)) == nil)
  #expect(sessionID == source.dragSessionID)
}

@Test func noteDropHighlightUsesCapturedSourceContextAndClearsAtEnd() throws {
  let source = try tabNotesPanelSource()
  let tabStrip = try #require(
    source.components(separatedBy: "private var tabStrip").last?
      .components(separatedBy: "private var motion").first
  )
  let navigator = try #require(
    source.components(separatedBy: "private struct FolderNavigator").last
  )
  let controller = try #require(
    source.range(of: "final class FluidTabDragController").flatMap { start in
      source.range(of: "final class FluidTabDestinationView", range: start.upperBound..<source.endIndex)
        .map { source[start.upperBound..<$0.lowerBound] }
    }
  )

  #expect(tabStrip.contains("let source = NoteDropSource"))
  #expect(tabStrip.contains("noteDropSource = source"))
  #expect(tabStrip.contains("sourceFolderID: note.folderID"))
  #expect(tabStrip.contains("if noteDropSource == source { noteDropSource = nil }"))
  #expect(controller.contains("func ended(sessionID: UUID, operation: NSDragOperation)"))
  #expect(controller.contains("reset(animated: !committed, keepSourceHidden: settling)"))
  #expect(controller.contains("pendingInteraction = nil"))
  #expect(controller.contains("preview = nil"))
  #expect(navigator.contains("NoteDropPresentation.isValidTarget"))
  #expect(navigator.contains("draggedSource"))
  #expect(navigator.contains(".onChange(of: draggedSource)"))
  #expect(navigator.contains("draggedSource = nil"))
  #expect(navigator.contains("noteDropTarget = nil"))
}

@Test func tabStripCompressesWithinAFixedHeightStripAndReservesTheOverflowTrigger() throws {
  #expect(NoteTabCompression.minimumWidth == 56)
  #expect(NoteTabCompression.minimumActiveWidth == 84)
  #expect(NoteTabCompression.maximumTitleWidth == 160)
  #expect(NoteTabCompression.overflowWidth == 48)
  #expect(NoteTabCompression.spacing == 4)
  #expect(NoteTabCompression.horizontalInset == 10)
  #expect(NoteTabCompression.stripHeight == 44)
  #expect(NoteTabCompression.tabHeight == 28)

  let source = try tabNotesPanelSource()
  let tabStrip = try #require(
    source.components(separatedBy: "private var tabStrip").last?
      .components(separatedBy: "private var motion").first
  )

  #expect(tabStrip.contains(".frame(width: slot.width,"))
  #expect(tabStrip.contains("NoteTabCompression.layout("))
  #expect(tabStrip.contains("NoteTabCompression.horizontalInset"))
  #expect(tabStrip.contains("NoteTabOverflowButton("))
  #expect(tabStrip.contains("if overflowing"))
  #expect(tabStrip.contains(".frame(height: NoteTabCompression.stripHeight)"))
  #expect(tabStrip.contains("NoteTabCompression.tabHeight"))
  #expect(!tabStrip.contains("TabOverflowPresentation"))
  #expect(!tabStrip.contains("TabStripContentWidthObserver"))
  #expect(!tabStrip.contains("ScrollView(.horizontal"))
  #expect(!tabStrip.contains("TabScrollTarget"))
  #expect(!tabStrip.contains("chevron."))
}

@Test @MainActor func tabStripReservesTheNativeCaptionSymbolWidths() {
  let pin = NSHostingView(rootView: Image(systemName: "pin.fill").font(.caption2))
  #expect(abs(pin.fittingSize.width - NoteTabCompression.pinWidth) <= 0.5)
}

@Test func tabStripUsesOneStableOverflowTriggerAndMenu() throws {
  let source = try tabNotesPanelSource()
  let tabStrip = try #require(
    source.components(separatedBy: "private var tabStrip").last?
      .components(separatedBy: "private var motion").first
  )
  let menuSource = try tabAppSource("Sources/FleckApp/NoteTabOverflowMenu.swift")

  #expect(tabStrip.contains("NoteTabOverflowButton("))
  #expect(tabStrip.contains("if overflowing"))
  #expect(!tabStrip.contains("note-tab-overflow-earlier"))
  #expect(!tabStrip.contains("note-tab-overflow-later"))
  #expect(!tabStrip.contains("scrollProxy"))
  #expect(!tabStrip.contains("chevron.left"))
  #expect(!tabStrip.contains("chevron.right"))
  #expect(menuSource.contains("accessibilityIdentifier(\"note-tab-overflow\")"))
  #expect(menuSource.contains("accessibilityLabel(\"Show open notes\")"))
  #expect(menuSource.contains("accessibilityValue(\"\\(hiddenCount) hidden\")"))
  #expect(menuSource.contains("NotesOverflowMenuAnchor(menu: menu)"))
  #expect(menuSource.contains(".onKeyPress(.downArrow)"))
  #expect(!menuSource.contains("NotesAnchoredPanel"))
  #expect(menuSource.contains("hiddenCount"))
  #expect(tabStrip.contains("hiddenCount: layout.hiddenCount"))
  #expect(menuSource.contains("NoteTabCompression.overflowWidth"))
  #expect(menuSource.contains("NoteTabCompression.tabHeight"))
}

@Test func tabStripKeepsAFixedHeightAndDropsStaleGeometryGates() throws {
  let source = try tabNotesPanelSource()
  let tabStrip = try #require(
    source.components(separatedBy: "private var tabStrip").last?
      .components(separatedBy: "private var motion").first
  )

  #expect(tabStrip.contains(".frame(height: NoteTabCompression.stripHeight)"))
  #expect(tabStrip.contains("NoteTabCompression.horizontalInset"))
  #expect(!tabStrip.contains(".padding(.bottom, 9)"))
  #expect(!source.contains("@State private var tabContentLeadingEdge"))
  #expect(!source.contains("@State private var tabContentTrailingEdge"))
  #expect(!tabStrip.contains("hasHiddenLeadingTabs"))
  #expect(!tabStrip.contains("hasHiddenTrailingTabs"))
  #expect(!tabStrip.contains("TabStripContentWidthObserver"))
  #expect(!tabStrip.contains("tabStripContentWidth"))
  #expect(!tabStrip.contains("PreferenceKey"))
  #expect(!tabStrip.contains("tabViewportWidth"))
}

@Test func tabStripRemovesTheWindowBackgroundFade() throws {
  let source = try tabNotesPanelSource()
  let tabStrip = try #require(
    source.components(separatedBy: "private var tabStrip").last?
      .components(separatedBy: "private var motion").first
  )

  #expect(!tabStrip.contains("LinearGradient"))
  #expect(!tabStrip.contains("windowBackgroundColor"))
  #expect(!tabStrip.contains("NoteTabTitleFadeMask"))
  #expect(!tabStrip.contains(".mask {"))
}

@Test func noteTabTitleTruncatesInsideTheCompressedCapsuleWithoutMaskingBadges() throws {
  let source = try tabNotesPanelSource()
  let tabStrip = try #require(
    source.components(separatedBy: "private var tabStrip").last?
      .components(separatedBy: "private var motion").first
  )
  let pinBadge = try #require(tabStrip.range(of: "if note.isPinned"))
  let title = try #require(tabStrip.range(of: "Text(slot.fittedTitle)"))

  #expect(pinBadge.lowerBound < title.lowerBound)
  #expect(!tabStrip.contains("point.3.connected.trianglepath.dotted"))
  #expect(tabStrip.contains(".lineLimit(1)"))
  #expect(tabStrip.contains(".fixedSize(horizontal: true, vertical: false)"))
  #expect(tabStrip.contains("measurer.tailTruncated(title, to: titleWidth)"))
  #expect(tabStrip.contains("fittedTitle: slot.fittedTitle,"))
  #expect(tabStrip.contains(".clipped()"))
  #expect(tabStrip.contains("NoteTabCompression.tabHeight"))
  #expect(!tabStrip.contains("ViewThatFits"))
  #expect(!tabStrip.contains("NoteTabTitleFadeMask"))
  #expect(!source.contains("enum TabTitlePresentation"))
  #expect(tabStrip.contains(".accessibilityValue(shared ? AgentSharingPresentation.sharedBadgeAccessibilityLabel : \"\")"))
  #expect(tabStrip.contains(".contentShape(capsule)"))
  #expect(tabStrip.contains(".modifier(ReorderDragSource(begin:"))
  #expect(tabStrip.contains(".accessibilityIdentifier(\"note-tab-\\(note.id.uuidString)\")"))
  #expect(tabStrip.contains("_ = activateNoteAndScope(note.id)"))
  #expect(tabStrip.contains(".contextMenu {"))
  #expect(tabStrip.contains(".help(title)"))
}

@Test @MainActor
func noteTabLongTitleIsCappedWhileShortTitleAndActivationRemainNatural() async throws {
  let longTitle = String(repeating: "Long title ", count: 20)
  let shortNote = Note(title: "Short")
  let longNote = Note(title: longTitle, isPinned: true)
  let fixture = await NotesPanelTitleFixture(notes: [shortNote, longNote], width: 520)
  defer { fixture.close() }

  let shortIdentifier = "note-tab-\(shortNote.id.uuidString)"
  let longIdentifier = "note-tab-\(longNote.id.uuidString)"
  let shortFrame = try #require(fixture.accessibilityFrame(for: shortIdentifier))
  let longFrame = try #require(fixture.accessibilityFrame(for: longIdentifier))

  #expect(abs(shortFrame.width - 108) <= 0.5)
  let longWidth = NoteTabCompression.intrinsicWidth(
    titleWidth: NoteTabCompression.maximumTitleWidth, pinned: true)
  #expect(abs(longFrame.width - longWidth) <= 0.5)
  #expect(abs(longFrame.height - NoteTabCompression.tabHeight) <= 0.5)
  #expect(fixture.accessibilityLabel(for: longIdentifier)?.contains(longNote.displayTitle) == true)

  fixture.state.workspace.selectedNoteID = shortNote.id
  clickHostedPointer(
    atScreen: NSPoint(x: longFrame.midX, y: longFrame.midY),
    in: fixture.window
  )
  await settleTabStripHost(fixture.host)
  #expect(fixture.state.workspace.selectedNoteID == longNote.id)
}

@Test @MainActor
func selectionCapsuleStartsAndEndsAtLaidOutTabsInBothDirections() async throws {
  let short = Note(title: "QA")
  let long = Note(title: "Preparing for the quarterly design review")
  for reduceMotion in [false, true] {
    for (initial, target) in [(short, long), (long, short)] {
      let fixture = await NotesPanelTitleFixture(notes: [short, long], width: 250,
        selectedID: initial.id, reduceMotion: reduceMotion)
      defer { fixture.close() }
      func findTabStrip(_ view: NSView) -> FluidTabDestinationView? {
        (view as? FluidTabDestinationView) ?? view.subviews.lazy.compactMap(findTabStrip).first
      }
      let host = try #require(findTabStrip(fixture.host))
      let layer = host.selectionHighlightLayer
      layer.speed = 0
      let previousFrame = layer.frame
      fixture.state.select(target.id)
      await settleTabStripHost(fixture.host)
      let source = try #require(host.sourceView(for: target.id))
      let backdrop = try #require(host.dropRegion)
      let targetFrame = backdrop.convert(source.labelCapsuleRect, from: source)
      #expect(previousFrame.midX != targetFrame.midX)
      #expect(previousFrame.width != targetFrame.width)
      #expect(layer.frame == targetFrame)
      let key = "fleck.tab-selection"
      if reduceMotion {
        #expect(layer.animation(forKey: key) == nil)
      } else {
        let group = try #require(layer.animation(forKey: key) as? CAAnimationGroup)
        let animations = try #require(group.animations as? [CABasicAnimation])
        #expect(animations.count == 2)
        let position = try #require(animations.first { $0.keyPath == "position" })
        let bounds = try #require(animations.first { $0.keyPath == "bounds" })
        #expect((position.fromValue as? NSValue)?.pointValue == CGPoint(x: previousFrame.midX, y: previousFrame.midY))
        #expect((position.toValue as? NSValue)?.pointValue == CGPoint(x: targetFrame.midX, y: targetFrame.midY))
        #expect((bounds.fromValue as? NSValue)?.rectValue.size == previousFrame.size)
        #expect((bounds.toValue as? NSValue)?.rectValue.size == targetFrame.size)
        #expect(position.duration == group.duration)
        #expect(bounds.duration == group.duration)
      }
    }
  }
}

@Test @MainActor
func noteTabAccessibilityPressActivatesTheOriginalButtonInLTRAndRTL() async throws {
  for direction in [LayoutDirection.leftToRight, .rightToLeft] {
    let notes = [Note(title: "First verification note"), Note(title: "Second verification note")]
    let fixture = await NotesPanelTitleFixture(notes: notes, width: 520, layoutDirection: direction)
    defer { fixture.close() }

    let element = try #require(hostedPointerElement(
      fixture.host,
      identifier: "note-tab-\(notes[1].id.uuidString)"
    ))
    #expect(element.value(forKey: "accessibilityRole") as? String == NSAccessibility.Role.button.rawValue)
    let selector = NSSelectorFromString("accessibilityPerformPress")
    let method = try #require(class_getInstanceMethod(type(of: element), selector))
    let encoding = try #require(method_getTypeEncoding(method))
    let returnType = String(cString: encoding).first
    try #require(returnType == "B" || returnType == "c")
    let press = unsafeBitCast(
      method_getImplementation(method),
      to: (@convention(c) (AnyObject, Selector) -> Bool).self
    )
    #expect(press(element, selector))
    await settleTabStripHost(fixture.host)
    #expect(fixture.state.workspace.selectedNoteID == notes[1].id)
  }
}

@Test @MainActor
func noteTabLongTitleRemainsCappedAndAccessibleAtRTLAccessibilitySize() async throws {
  let title = String(repeating: "Long title ", count: 24)
  let notes = (0..<3).map { Note(title: "\($0) \(title)") }
  let fixture = await NotesPanelTitleFixture(notes: notes, width: 260)
  defer { fixture.close() }

  let identifier = "note-tab-\(notes[0].id.uuidString)"
  let narrowFrame = try #require(fixture.accessibilityFrame(for: identifier))
  let cappedWidth = NoteTabCompression.intrinsicWidth(
    titleWidth: NoteTabCompression.maximumTitleWidth, pinned: false)
  #expect(narrowFrame.width < cappedWidth)
  #expect(narrowFrame.width >= NoteTabCompression.minimumWidth)
  #expect(abs(narrowFrame.height - NoteTabCompression.tabHeight) <= 0.5)
  #expect(fixture.accessibilityLabel(for: identifier)?.contains(notes[0].displayTitle) == true)

  await fixture.resize(to: 520)
  let wideFrame = try #require(fixture.accessibilityFrame(for: identifier))
  #expect(wideFrame.width > narrowFrame.width)
  #expect(wideFrame.width <= cappedWidth + 0.5)

  await fixture.setEnvironment(layoutDirection: .rightToLeft, dynamicTypeSize: .accessibility2)
  let rtlAccessibilityFrame = try #require(fixture.accessibilityFrame(for: identifier))
  #expect(abs(rtlAccessibilityFrame.width - wideFrame.width) <= 0.5)
  #expect(fixture.accessibilityLabel(for: identifier)?.contains(notes[0].displayTitle) == true)
}

@Test @MainActor
func noteTabLongTitleStaysCappedInBothLayoutDirections() async throws {
  let longTitle = String(repeating: "Long title ", count: 20)
  for direction in [LayoutDirection.leftToRight, .rightToLeft] {
    let shortNote = Note(title: "Short")
    let longNote = Note(title: longTitle)
    let fixture = await NotesPanelTitleFixture(
      notes: [shortNote, longNote],
      width: 520,
      layoutDirection: direction
    )
    defer { fixture.close() }

    let shortIdentifier = "note-tab-\(shortNote.id.uuidString)"
    let longIdentifier = "note-tab-\(longNote.id.uuidString)"
    let shortFrame = try #require(fixture.accessibilityFrame(for: shortIdentifier))
    let longFrame = try #require(fixture.accessibilityFrame(for: longIdentifier))
    #expect(abs(shortFrame.width - 108) <= 0.5)
    let longWidth = NoteTabCompression.intrinsicWidth(
      titleWidth: NoteTabCompression.maximumTitleWidth, pinned: false)
    #expect(abs(longFrame.width - longWidth) <= 0.5)
    #expect(abs(longFrame.height - NoteTabCompression.tabHeight) <= 0.5)
    #expect(
      fixture.accessibilityLabel(for: longIdentifier)?.contains(longNote.displayTitle) == true
    )
  }
}

@Test @MainActor
func hostedNotesPanelOverflowMenuRevealsHiddenNotes() async throws {
  let notes = (0..<12).map { index in
    Note(title: "Note " + String(index) + " " + String(repeating: "Long title ", count: 8))
  }
  let fixture = await NotesPanelTitleFixture(
    notes: notes,
    width: 380,
    origin: NSPoint(x: 40, y: 40)
  )
  defer { fixture.close() }

  #expect(fixture.hasOverflowControls)
  #expect(hostedPointerElement(fixture.host, identifier: "note-tab-overflow-earlier") == nil)
  #expect(hostedPointerElement(fixture.host, identifier: "note-tab-overflow-later") == nil)
  let trigger = try #require(
    hostedPointerElement(fixture.host, identifier: "note-tab-overflow")
  )
  let hiddenValue = try #require(
    trigger.value(forKey: "accessibilityValue") as? String
  )
  #expect(hiddenValue.hasSuffix(" hidden"))

  let nextTab = try #require(fixture.accessibilityFrame(for: "note-tab-\(notes[1].id.uuidString)"))
  let naturalWidth = NoteTabCompression.intrinsicWidth(
    titleWidth: NoteTabCompression.maximumTitleWidth, pinned: false)
  #expect(nextTab.width < naturalWidth)
  clickHostedPointer(atScreen: NSPoint(x: nextTab.minX + 2, y: nextTab.midY), in: fixture.window)
  await settleTabStripHost(fixture.host)
  #expect(fixture.state.workspace.selectedNoteID == notes[1].id)

  let selected = try #require(fixture.state.workspace.selectedNoteID)
  let expected = notes.filter {
    $0.id == selected || fixture.accessibilityFrame(for: "note-tab-\($0.id.uuidString)") == nil
  }
  let menu = try await chooseHostedTabOverflowNote(notes[11], in: fixture, pointerLeadingInset: 2)
  #expect(menu.items.map(\.title) == expected.map(\.displayTitle))
  #expect(menu.items.filter { $0.state == .on }.map(\.title)
    == expected.filter { $0.id == selected }.map(\.displayTitle))

  #expect(fixture.state.workspace.selectedNoteID == notes[11].id)
  #expect(fixture.state.visibleNotes(in: nil).map(\.id) == notes.map(\.id))
  #expect(fixture.accessibilityFrame(for: "note-tab-\(notes[11].id.uuidString)") != nil)
}

@Test(arguments: [0, 1, 3])
@MainActor
func noteTabOverflowControlsStayHiddenWhenShortCollectionsFit(noteCount: Int) async {
  let notes = (0..<noteCount).map { Note(title: "Note \($0)") }
  let fixture = await NotesPanelTitleFixture(notes: notes, width: 520)
  defer { fixture.close() }

  #expect(!fixture.hasOverflowControls)
}

@Test @MainActor
func noteTabOverflowRecalculatesForResizeAndTitleChanges() async {
  let longTitle = String(repeating: "Long title ", count: 4)
  let notes = (0..<8).map { Note(title: "\($0) \(longTitle)") }
  let fixture = await NotesPanelTitleFixture(notes: notes, width: 380)
  defer { fixture.close() }

  #expect(fixture.hasOverflowControls)
  await fixture.resize(to: 1_200)
  #expect(!fixture.hasOverflowControls)
  await fixture.resize(to: 380)
  #expect(fixture.hasOverflowControls)
  await fixture.setNotes((0..<4).map { Note(title: "Note \($0)") })
  #expect(!fixture.hasOverflowControls)
}

@Test @MainActor
func noteTabOverflowTracksDynamicTypeAndKeepsRTLTriggerMenuAccessible() async throws {
  let notes = (0..<6).map {
    Note(title: String(repeating: "i", count: 12) + String($0))
  }
  let fixture = await NotesPanelTitleFixture(
    notes: notes,
    width: 760,
    dynamicTypeSize: .large,
    origin: NSPoint(x: 40, y: 40)
  )
  defer { fixture.close() }

  #expect(!fixture.hasOverflowControls)
  let inactiveTabIdentifier = "note-tab-\(notes[1].id.uuidString)"
  let largeSystemFrame = try #require(fixture.accessibilityFrame(for: inactiveTabIdentifier))
  #expect(largeSystemFrame.width <= NoteTabCompression.maximumTabWidth + 0.5)
  await fixture.setEnvironment(layoutDirection: .rightToLeft, dynamicTypeSize: .accessibility2)
  #expect(!fixture.hasOverflowControls)
  let accessibilitySystemFrame = try #require(
    fixture.accessibilityFrame(for: inactiveTabIdentifier)
  )
  #expect(abs(accessibilitySystemFrame.width - largeSystemFrame.width) <= 1)

  let menloFont = try #require(
    NSFontManager.shared.font(withFamily: "Menlo", traits: [], weight: 5, size: 13)
  )
  #expect(menloFont.familyName == "Menlo")
  let noteIDsBeforeFontChange = fixture.state.workspace.notes.map(\.id)
  let noteTitlesBeforeFontChange = fixture.state.workspace.notes.map(\.title)
  let contentWidthBeforeFontChange = fixture.host.bounds.width
  #expect(contentWidthBeforeFontChange == 760)
  await fixture.setInterfaceFontFamily("Menlo")
  #expect(fixture.state.workspace.notes.map(\.id) == noteIDsBeforeFontChange)
  #expect(fixture.state.workspace.notes.map(\.title) == noteTitlesBeforeFontChange)
  #expect(fixture.host.bounds.width == contentWidthBeforeFontChange)
  let menloFrame = try #require(fixture.accessibilityFrame(for: inactiveTabIdentifier))
  #expect(menloFrame.width > accessibilitySystemFrame.width)
  #expect(!fixture.hasOverflowControls)

  await fixture.resize(to: 300)
  #expect(fixture.hasOverflowControls)
  #expect(fixture.accessibilityLabel(for: "note-tab-overflow") == "Show open notes")
  let visibleTabCount = notes.filter {
    fixture.accessibilityFrame(for: "note-tab-\($0.id.uuidString)") != nil
  }.count
  #expect(visibleTabCount > 0)
  #expect(visibleTabCount < notes.count)
  #expect(fixture.overflowHiddenCount() == notes.count - visibleTabCount)

  let menu = try await chooseHostedTabOverflowNote(notes[0], in: fixture)
  #expect(menu.items.first?.title == notes[0].displayTitle)
  #expect(fixture.state.workspace.selectedNoteID == notes[0].id)

  await fixture.resize(to: 1_400)
  #expect(!fixture.hasOverflowControls)
}

@Test @MainActor
func hostedNotesPanelRTLOverflowMenuSelectsSemanticEnds() async throws {
  let notes = (0..<12).map { index in
    Note(title: "Note " + String(index) + " " + String(repeating: "Long title ", count: 8))
  }
  let fixture = await NotesPanelTitleFixture(
    notes: notes,
    width: 380,
    layoutDirection: .rightToLeft,
    origin: NSPoint(x: 40, y: 40)
  )
  defer { fixture.close() }

  try await assertRTLTabOverflowMenuSelectsSemanticEnds(fixture: fixture, notes: notes)
}

@Test @MainActor
func hostedNotesPanelRTLOverflowMenuSelectsSemanticEndsAtAccessibilitySize() async throws {
  let notes = (0..<12).map { index in
    Note(title: "Note " + String(index) + " " + String(repeating: "Long title ", count: 8))
  }
  let fixture = await NotesPanelTitleFixture(
    notes: notes,
    width: 380,
    layoutDirection: .rightToLeft,
    dynamicTypeSize: .accessibility2,
    origin: NSPoint(x: 40, y: 40)
  )
  defer { fixture.close() }

  try await assertRTLTabOverflowMenuSelectsSemanticEnds(fixture: fixture, notes: notes)
}

@Test @MainActor
func hostedNotesPanelRTLDropCommitsTheSemanticSlotInACompressedSlice() async throws {
  let notes = (0..<12).map { Note(title: "Project note \($0)") }
  let fixture = await NotesPanelTitleFixture(
    notes: notes, width: 380, layoutDirection: .rightToLeft, origin: NSPoint(x: 40, y: 40)
  )
  defer { fixture.close() }
  let sourceIndex = 6
  let sourceID = notes[sourceIndex].id
  fixture.state.workspace.selectedNoteID = sourceID
  await settleTabStripHost(fixture.host)

  func findDestination(in view: NSView) -> FluidTabDestinationView? {
    if let destination = view as? FluidTabDestinationView { return destination }
    return view.subviews.lazy.compactMap { findDestination(in: $0) }.first
  }
  let destination = try #require(findDestination(in: fixture.host))
  let frames = destination.sourceFrames()
  let visibleIndices = notes.indices.filter { frames[notes[$0].id] != nil }
  let firstIndex = try #require(visibleIndices.first)
  let targetIndex = try #require(visibleIndices.last)
  try #require(firstIndex > 0 && targetIndex > sourceIndex && targetIndex < notes.count - 1)
  let sourceFrame = try #require(frames[sourceID])
  let targetFrame = try #require(frames[notes[targetIndex].id])
  try #require(targetFrame.midX < sourceFrame.midX)

  let controller = try #require(destination.controller)
  let source = try #require(destination.sourceView(for: sourceID))
  let begin = try #require(source.onNativeBegin)
  let (_, pasteboardItem, end) = begin()
  defer { controller.cancel() }
  let pasteboard = NSPasteboard.withUniqueName()
  defer { pasteboard.releaseGlobally() }
  try #require(pasteboard.writeObjects([try #require(pasteboardItem)]))

  let origin = destination.convert(NSPoint(x: sourceFrame.midX, y: sourceFrame.midY), to: nil)
  controller.began(at: fixture.window.convertPoint(toScreen: origin))
  let target = destination.convert(NSPoint(x: targetFrame.minX + 2, y: targetFrame.midY), to: nil)
  let info = TabDropTestInfo(window: fixture.window, location: target, pasteboard: pasteboard, source: source)
  let accepted = controller.perform(info)
  end(accepted ? .move : [])
  try #require(accepted)
  await settleTabStripHost(fixture.host)

  var expected = notes.map(\.id)
  let moved = expected.remove(at: sourceIndex)
  expected.insert(moved, at: targetIndex)
  #expect(fixture.state.visibleNotes(in: nil).map(\.id) == expected)
}

@Test @MainActor
func hostedNotesPanelOverflowMenuKeepsTheSameNativeCommandAfterReorder() async throws {
  let notes = (0..<12).map { Note(title: "Project note \($0)") }
  let fixture = await NotesPanelTitleFixture(notes: notes, width: 380, origin: NSPoint(x: 40, y: 40))
  defer { fixture.close() }
  let target = notes[10]
  var reordered = notes
  let moved = reordered.remove(at: 10)
  reordered.insert(moved, at: 6)
  _ = try await chooseHostedTabOverflowNote(target, in: fixture) { _ in
    fixture.state.workspace.notes = reordered
  }
  #expect(fixture.state.workspace.selectedNoteID == target.id)
  #expect(fixture.state.visibleNotes(in: nil).map(\.id) == reordered.map(\.id))
}

@MainActor
private func assertRTLTabOverflowMenuSelectsSemanticEnds(
  fixture: NotesPanelTitleFixture,
  notes: [Note]
) async throws {
  #expect(fixture.hasOverflowControls)
  #expect(fixture.accessibilityLabel(for: "note-tab-overflow") == "Show open notes")

  let lastMenu = try await chooseHostedTabOverflowNote(notes[11], in: fixture)
  #expect(lastMenu.items.last?.title == notes[11].displayTitle)
  #expect(fixture.state.workspace.selectedNoteID == notes[11].id)

  let firstMenu = try await chooseHostedTabOverflowNote(notes[0], in: fixture)
  #expect(firstMenu.items.first?.title == notes[0].displayTitle)
  #expect(fixture.state.workspace.selectedNoteID == notes[0].id)
  #expect(fixture.state.visibleNotes(in: nil).map(\.id) == notes.map(\.id))
}

@Test func tabContextMenuExposesCurrentFolderMoveDestinations() throws {
  let source = try tabNotesPanelSource()
  let tabStrip = try #require(
    source.components(separatedBy: "private var tabStrip").last?
      .components(separatedBy: "private var motion").first
  )

  #expect(tabStrip.contains("Move to Folder"))
  #expect(tabStrip.contains("Unfiled"))
  #expect(tabStrip.contains("appState.workspace.folders"))
  #expect(tabStrip.contains("fromFolderID"))
  #expect(tabStrip.contains("toFolderID"))
  #expect(tabStrip.contains(".disabled"))
  #expect(tabStrip.contains("checkmark"))
}

@Test @MainActor
func contextMovesUsePartitionLocalMapperInUnfiledAndNamedFolderScopes() async throws {
  let folder = try Folder(id: UUID(), name: "Work")
  try await assertContextMoves(folderID: nil, folders: [])
  try await assertContextMoves(folderID: folder.id, folders: [folder])
}

@MainActor
private func assertContextMoves(folderID: UUID?, folders: [Folder]) async throws {
  let root = FileManager.default.temporaryDirectory
    .appendingPathComponent("tab-reorder-context-" + UUID().uuidString, isDirectory: true)
  defer { try? FileManager.default.removeItem(at: root) }

  let pinned = Note(title: "Pinned", isPinned: true, folderID: folderID)
  let first = Note(title: "A", folderID: folderID)
  let second = Note(title: "B", folderID: folderID)
  let third = Note(title: "C", folderID: folderID)
  let state = AppState(
    store: LocalStore(rootURL: root),
    saveOperation: { _, _, _, _ in .committed }
  )
  await state.waitUntilInitialLoad()
  state.workspace = Workspace(
    notes: [pinned, first, second, third],
    selectedNoteID: first.id,
    folders: folders
  )

  func contextMove(_ noteID: UUID, offset: Int) -> Bool {
    let visibleNotes = state.visibleNotes(in: folderID)
    guard let index = visibleNotes.firstIndex(where: { $0.id == noteID }),
      let localDestination = TabDragReorder.partitionLocalDestination(
        draggedID: noteID,
        absoluteDestination: index + offset,
        visibleNotes: visibleNotes
      )
    else { return false }
    return state.moveNote(
      noteID,
      inFolderID: folderID,
      toVisibleIndex: localDestination
    )
  }

  #expect(contextMove(first.id, offset: 1))
  #expect(state.visibleNotes(in: folderID).map(\.title) == ["Pinned", "B", "A", "C"])
  #expect(contextMove(first.id, offset: 1))
  #expect(state.visibleNotes(in: folderID).map(\.title) == ["Pinned", "B", "C", "A"])
  #expect(contextMove(first.id, offset: -1))
  #expect(state.visibleNotes(in: folderID).map(\.title) == ["Pinned", "B", "A", "C"])
  #expect(contextMove(first.id, offset: -1))
  #expect(state.visibleNotes(in: folderID).map(\.title) == ["Pinned", "A", "B", "C"])
  #expect(!contextMove(pinned.id, offset: 1))
  #expect(state.visibleNotes(in: folderID).map(\.title) == ["Pinned", "A", "B", "C"])
}

@Test func tabReorderUsesOnePartitionLocalMapperForDragAndContextMoves() throws {
  let source = try tabNotesPanelSource()
  let reorder = try #require(
    source.components(separatedBy: "enum TabDragReorder").last?
      .components(separatedBy: "enum FontSizeSubmission").first
  )
  let moveFunction = try #require(
    source.components(separatedBy: "private func move(_ note: Note, offset: Int)").last?
      .components(separatedBy: "private func startExport").first
  )

  #expect(reorder.contains("partitionLocalDestination"))
  #expect(source.contains("absoluteDestination: destination + visibleRange.lowerBound,"))
  #expect(source.contains("visibleNotes: scopedNotes())"))
  #expect(source.contains("appState.moveNote(id, inFolderID: note.folderID, toVisibleIndex: localDestination)"))
  #expect(moveFunction.contains("TabDragReorder.partitionLocalDestination"))
  #expect(moveFunction.contains("absoluteDestination: index + offset"))
  #expect(!moveFunction.contains("toVisibleIndex: index + offset"))
}

@Test @MainActor func reorderInteractionRejectsInvalidStaleAndCrossFolderTargets() async throws {
  let folder = try Folder(name: "Work")
  let first = Note(title: "A", folderID: folder.id)
  let second = Note(title: "B", folderID: folder.id)
  let ids = [first.id, second.id]
  var interaction = ReorderInteraction(sourceID: first.id, originalIDs: ids)
  interaction.propose(over: second.id, after: true, currentIDs: ids)
  let source = NoteDropSource(noteID: first.id, sourceFolderID: folder.id, dragSessionID: interaction.sessionID)
  let session = ReorderDropSession(source: source)
  var commits = 0
  #expect(session.acceptReorder(from: [FolderDragPayload.noteProvider(source: source)],
    interaction: interaction, currentIDs: { [first.id] }, currentPinnedIDs: { [] },
    move: { _, _ in commits += 1 }) == nil)
  var invalidSource = ReorderInteraction(sourceID: UUID(), originalIDs: ids)
  invalidSource.propose(over: second.id, after: true, currentIDs: ids)
  #expect(invalidSource.destination == nil)
  let otherScope = NoteDropSource(noteID: source.noteID, sourceFolderID: nil, dragSessionID: source.dragSessionID)
  let load = try #require(session.acceptReorder(from: [FolderDragPayload.noteProvider(source: otherScope)],
    interaction: interaction, currentIDs: { ids }, currentPinnedIDs: { [] },
    move: { _, _ in commits += 1 }))
  session.end(operation: .move)
  await load.value
  #expect(commits == 0)
}

@Test func TabDragReorderFolderScopePreservesGlobalOrder() throws {
  let folder = try Folder(name: "Visible")
  let other = try Folder(name: "Other")
  let pinnedA = Note(title: "A", isPinned: true, folderID: folder.id)
  let pinnedHidden = Note(title: "H1", isPinned: true, folderID: other.id)
  let pinnedB = Note(title: "B", isPinned: true, folderID: folder.id)
  let pinnedHiddenTwo = Note(title: "H2", isPinned: true, folderID: other.id)
  let pinnedC = Note(title: "C", isPinned: true, folderID: folder.id)
  var workspace = Workspace(
    notes: [pinnedA, pinnedHidden, pinnedB, pinnedHiddenTwo, pinnedC],
    selectedNoteID: pinnedA.id,
    folders: [folder, other]
  )

  try workspace.reorderNote(id: pinnedA.id, inFolderID: folder.id, toVisibleIndex: 1)
  #expect(workspace.notes.map(\.id) == [pinnedHidden.id, pinnedB.id, pinnedHiddenTwo.id, pinnedA.id, pinnedC.id])
  #expect(workspace.notes(inFolderID: folder.id).map(\.id) == [pinnedB.id, pinnedA.id, pinnedC.id])

  var movedToFront = Workspace(
    notes: [pinnedA, pinnedHidden, pinnedB, pinnedHiddenTwo, pinnedC],
    selectedNoteID: pinnedA.id,
    folders: [folder, other]
  )
  try movedToFront.reorderNote(id: pinnedC.id, inFolderID: folder.id, toVisibleIndex: 0)
  #expect(movedToFront.notes.map(\.id) == [pinnedC.id, pinnedA.id, pinnedHidden.id, pinnedB.id, pinnedHiddenTwo.id])
}

@Test func TabDragReorderFolderOrderUsesPostRemovalInsertionIndex() throws {
  let folders = try ["A", "B", "C", "D"].map { try Folder(name: $0) }
  var workspace = Workspace(folders: folders)

  try workspace.reorderFolder(id: folders[2].id, to: 0)
  #expect(workspace.folders.map(\.name) == ["C", "A", "B", "D"])
  try workspace.reorderFolder(id: workspace.folders[2].id, to: 2)
  #expect(workspace.folders.map(\.name) == ["C", "A", "B", "D"])
  try workspace.reorderFolder(id: workspace.folders[2].id, to: 3)
  #expect(workspace.folders.map(\.name) == ["C", "A", "D", "B"])
  try workspace.reorderFolder(id: UUID(), to: 0)
  #expect(workspace.folders.map(\.name) == ["C", "A", "D", "B"])
}

@Test func TabDragReorderFolderNavigatorUsesLocalPayloadsAndKeyboardContracts() throws {
  let source = try tabNotesPanelSource()
  let navigator = try #require(
    source.components(separatedBy: "private struct FolderNavigator").last?
      .components(separatedBy: "private struct DeleteConfirmationOverlay").first
  )
  let body = try #require(
    navigator.components(separatedBy: "var body: some View").dropFirst().first?
      .components(separatedBy: "private var folderNavigationLayer").first
  )
  let navigationLayer = try #require(
    navigator.components(separatedBy: "private var folderNavigationLayer").last?
      .components(separatedBy: "private func overflowControls").first
  )
  let preservesComposedOrder: (String, String) -> Bool = { body, navigationLayer in
    guard let layer = body.range(of: "folderNavigationLayer"),
      let divider = body.range(of: "Divider()"),
      let trash = body.range(of: "trashRow"),
      let root = navigationLayer.range(of: "rootRow"),
      let scroll = navigationLayer.range(of: "ScrollViewReader")
    else { return false }
    return layer.lowerBound < divider.lowerBound
      && divider.lowerBound < trash.lowerBound
      && root.lowerBound < scroll.lowerBound
  }
  let reversedBody = body
    .replacingOccurrences(of: "folderNavigationLayer", with: "__folderNavigationLayer__")
    .replacingOccurrences(of: "trashRow", with: "folderNavigationLayer")
    .replacingOccurrences(of: "__folderNavigationLayer__", with: "trashRow")
  let reversedNavigationLayer = navigationLayer
    .replacingOccurrences(of: "rootRow", with: "__rootRow__")
    .replacingOccurrences(of: "ScrollViewReader", with: "rootRow")
    .replacingOccurrences(of: "__rootRow__", with: "ScrollViewReader")

  #expect(source.contains("com.harryjin.fleck.local-note"))
  #expect(source.contains("com.harryjin.fleck.local-folder"))
  #expect(navigator.contains("dragSession.acceptNoteTransfer"))
  #expect(navigator.contains("onDrop"))
  #expect(navigator.contains(".modifier(ReorderDragSource("))
  #expect(navigator.contains("onMoveCommand"))
  #expect(navigator.contains("onDeleteCommand"))
  #expect(navigator.contains("onExitCommand"))
  #expect(navigator.contains("NSF2FunctionKey"))
  #expect(navigator.contains("name: \"Unfiled\""))
  #expect(navigator.contains("name: \"Trash\""))
  #expect(preservesComposedOrder(body, navigationLayer))
  #expect(!preservesComposedOrder(reversedBody, navigationLayer))
  #expect(!preservesComposedOrder(body, reversedNavigationLayer))
  #expect(!navigator.contains("All Notes"))
  #expect(!navigator.contains("Inbox"))
}

@Test func folderNoteDropsUseTypeSpecificTransientAccentTargets() throws {
  let source = try tabNotesPanelSource()
  let navigator = try #require(
    source.components(separatedBy: "private struct FolderNavigator").last?
      .components(separatedBy: "private struct DeleteConfirmationOverlay").first
  )

  #expect(navigator.contains("private enum NoteDropTarget"))
  #expect(navigator.contains("@State private var noteDropTarget"))
  #expect(navigator.contains("private struct NoteDropDelegate: DropDelegate"))
  #expect(navigator.contains("delegate: noteDropDelegate("))
  #expect(navigator.contains("dragSession.id == expectedSource.dragSessionID"))
  #expect(navigator.contains("theme.color(.hoverFill)"))
  #expect(navigator.contains("noteDropTarget = nil"))
  #expect(navigator.contains("sourceFolderID"))
  #expect(navigator.contains("targetFolderID"))
  #expect(navigator.contains("validTargetFolderIDs: { Set(appState.workspace.folders.map"))
  #expect(navigator.contains("of: [FolderDragPayload.noteType]"))
  #expect(navigator.contains("FolderDragPayload.folderPasteboardItem(folderID: folder.id, sessionID: interaction.sessionID)"))
  let folderDestination = try #require(
    source.components(separatedBy: "private struct FolderTabDropRegion").last?
      .components(separatedBy: "final class FolderTabDropRegionView").first
  )
  #expect(folderDestination.contains("registerForDraggedTypes([.init(FolderDragPayload.folderType.identifier)])"))
  #expect(!folderDestination.contains("FolderDragPayload.noteType"))
  #expect(!navigator.contains("of: [FolderDragPayload.noteType, FolderDragPayload.folderType]"))
}

@Test @MainActor func tabStripKeepsManualOrderAndPinnedPartitionWithoutRecencySorting() async throws {
  let notes = [
    Note(title: "Zulu pinned", modifiedAt: Date(timeIntervalSince1970: 1), isPinned: true),
    Note(title: "Alpha pinned", modifiedAt: Date(timeIntervalSince1970: 4), isPinned: true),
    Note(title: "Zulu loose", modifiedAt: Date(timeIntervalSince1970: 2)),
    Note(title: "Alpha loose", modifiedAt: Date(timeIntervalSince1970: 3)),
  ]
  let fixture = await NotesPanelTitleFixture(notes: notes, width: 800)
  defer { fixture.close() }

  let frames = try notes.map { note in
    try #require(fixture.accessibilityFrame(for: "note-tab-\(note.id.uuidString)"))
  }
  for (leading, trailing) in zip(frames, frames.dropFirst()) {
    #expect(leading.maxX <= trailing.minX)
  }
}

@Test func FolderNavigatorFocusMovesOnlyVertically() {
  #expect(
    FolderNavigatorFocus.nextIndex(
      currentIndex: 1,
      direction: .up,
      count: 4
    ) == 0
  )
  #expect(
    FolderNavigatorFocus.nextIndex(
      currentIndex: 1,
      direction: .down,
      count: 4
    ) == 2
  )
  #expect(
    FolderNavigatorFocus.nextIndex(
      currentIndex: 1,
      direction: .left,
      count: 4
    ) == 1
  )
  #expect(
    FolderNavigatorFocus.nextIndex(
      currentIndex: 1,
      direction: .right,
      count: 4
    ) == 1
  )
  #expect(
    FolderNavigatorFocus.nextIndex(
      currentIndex: 0,
      direction: .up,
      count: 4
    ) == 0
  )
  #expect(
    FolderNavigatorFocus.nextIndex(
      currentIndex: 3,
      direction: .down,
      count: 4
    ) == 3
  )
}

private func tabAppSourceRoot() -> URL {
  URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
}

private func tabAppSource(_ relativePath: String) throws -> String {
  try String(
    contentsOf: tabAppSourceRoot().appendingPathComponent(relativePath),
    encoding: .utf8
  )
}

private func tabNotesPanelSource() throws -> String {
  try tabAppSource("Sources/FleckApp/NotesPanel.swift")
}

@MainActor
private func clickHostedPointer(atScreen point: NSPoint, in window: NSWindow) {
  let location = window.convertPoint(fromScreen: point)
  for eventType in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
    guard let event = NSEvent.mouseEvent(
      with: eventType,
      location: location,
      modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime,
      windowNumber: window.windowNumber,
      context: nil,
      eventNumber: 0,
      clickCount: 1,
      pressure: eventType == .leftMouseDown ? 1 : 0
    ) else { continue }
    window.sendEvent(event)
  }
}

@MainActor
private final class NotesPanelTitleFixture {
  let root: URL
  let state: AppState
  let runtime: DictationRuntime
  let host: NSHostingView<AnyView>
  let window: NSWindow
  private let previousAccessibilityValue: Any?
  private var layoutDirection: LayoutDirection
  private var dynamicTypeSize: DynamicTypeSize
  private var interfaceFontFamily: String?
  private let reduceMotion: Bool

  init(
    notes: [Note],
    width: CGFloat,
    selectedID: UUID? = nil,
    layoutDirection: LayoutDirection = .leftToRight,
    dynamicTypeSize: DynamicTypeSize = .large,
    interfaceFontFamily: String? = nil,
    reduceMotion: Bool = false,
    origin: NSPoint = NSPoint(x: -10_000, y: -10_000)
  ) async {
    let application = NSApplication.shared
    let accessibilityAttribute = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    previousAccessibilityValue = application.accessibilityAttributeValue(accessibilityAttribute)
    application.accessibilitySetValue(true, forAttribute: accessibilityAttribute)
    root = FileManager.default.temporaryDirectory
      .appendingPathComponent("note-tab-title-" + UUID().uuidString, isDirectory: true)
    state = AppState(
      store: LocalStore(rootURL: root),
      saveOperation: { _, _, _, _ in .committed }
    )
    await state.waitUntilInitialLoad()
    state.workspace = Workspace(notes: notes, selectedNoteID: selectedID ?? notes.first?.id)
    runtime = DictationRuntime(appState: state, applicationSupportURL: root)
    self.layoutDirection = layoutDirection
    self.dynamicTypeSize = dynamicTypeSize
    self.interfaceFontFamily = interfaceFontFamily
    self.reduceMotion = reduceMotion
    let rootView = NotesPanel(dictationRuntime: runtime, sizing: .container)
      .environmentObject(state)
      .environment(\.layoutDirection, layoutDirection)
      .environment(\.dynamicTypeSize, dynamicTypeSize)
      .environment(\._accessibilityReduceMotion, reduceMotion)
      .fleckUIFontFamily(interfaceFontFamily)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    host = NSHostingView(rootView: AnyView(rootView))
    window = NSWindow(
      contentRect: NSRect(origin: origin, size: NSSize(width: width, height: 430)),
      styleMask: [.titled, .resizable],
      backing: .buffered,
      defer: false
    )
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.makeKeyAndOrderFront(nil)
    await settle()
  }

  func resize(to width: CGFloat) async {
    window.setContentSize(NSSize(width: width, height: 430))
    host.frame = NSRect(origin: .zero, size: NSSize(width: width, height: 430))
    await settle()
  }

  func setEnvironment(
    layoutDirection: LayoutDirection,
    dynamicTypeSize: DynamicTypeSize
  ) async {
    self.layoutDirection = layoutDirection
    self.dynamicTypeSize = dynamicTypeSize
    host.rootView = makeRootView()
    await settle()
  }

  func setInterfaceFontFamily(_ family: String?) async {
    interfaceFontFamily = family
    host.rootView = makeRootView()
    await settle()
  }

  func setNotes(_ notes: [Note]) async {
    state.workspace = Workspace(notes: notes, selectedNoteID: notes.first?.id)
    await settle()
  }

  var hasOverflowControls: Bool {
    hostedPointerElement(host, identifier: "note-tab-overflow") != nil
  }

  func overflowHiddenCount() -> Int? {
    guard let element = hostedPointerElement(host, identifier: "note-tab-overflow") else {
      return nil
    }
    let selector = NSSelectorFromString("accessibilityValue")
    guard element.responds(to: selector),
      let value = element.perform(selector)?.takeUnretainedValue() as? String
    else { return nil }
    return value.split(separator: " ").first.flatMap { Int($0) }
  }

  func accessibilityLabel(for identifier: String) -> String? {
    guard let element = hostedPointerElement(host, identifier: identifier) else { return nil }
    let selector = NSSelectorFromString("accessibilityLabel")
    guard element.responds(to: selector) else { return nil }
    return element.perform(selector)?.takeUnretainedValue() as? String
  }

  func accessibilityFrame(for identifier: String) -> NSRect? {
    guard let element = hostedPointerElement(host, identifier: identifier),
      let frame = (element.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue,
      !frame.isEmpty
    else { return nil }
    return frame
  }

  func close() {
    window.contentView = nil
    window.orderOut(nil)
    window.close()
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

  private func makeRootView() -> AnyView {
    AnyView(
      NotesPanel(dictationRuntime: runtime, sizing: .container)
        .environmentObject(state)
        .environment(\.layoutDirection, layoutDirection)
        .environment(\.dynamicTypeSize, dynamicTypeSize)
        .environment(\._accessibilityReduceMotion, reduceMotion)
        .fleckUIFontFamily(interfaceFontFamily)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    )
  }

  private func settle() async {
    await settleTabStripHost(host)
  }
}

@MainActor
private func hostedPointerElement(_ value: Any?, identifier: String) -> NSObject? {
  guard let element = value as? NSObject else { return nil }
  let identifierSelector = NSSelectorFromString("accessibilityIdentifier")
  let childrenSelector = NSSelectorFromString("accessibilityChildren")
  let value = element.responds(to: identifierSelector)
    ? element.perform(identifierSelector)?.takeUnretainedValue() as? String : nil
  if value == identifier { return element }
  let children = element.responds(to: childrenSelector)
    ? element.perform(childrenSelector)?.takeUnretainedValue() as? [Any] : nil
  for child in children ?? [] {
    if let found = hostedPointerElement(child, identifier: identifier) { return found }
  }
  return nil
}

@MainActor
private func hostedPress(_ element: NSObject) -> Bool {
  let selector = NSSelectorFromString("accessibilityPerformPress")
  guard element.responds(to: selector) else { return false }
  _ = element.perform(selector)
  return true
}

@MainActor
private func chooseHostedTabOverflowNote(
  _ note: Note, in fixture: NotesPanelTitleFixture, pointerLeadingInset: CGFloat? = nil,
  duringTracking: ((NSMenu) throws -> Void)? = nil
) async throws -> NSMenu {
  let menu = try await MonochromeSolidNotesTests.trackNativeNotesMenu(
    "Show open notes", matchingItem: note.displayTitle, in: fixture.host, owner: fixture.window,
    choosing: note.displayTitle, openWithAccessibility: pointerLeadingInset == nil,
    pointerLeadingInset: pointerLeadingInset, duringTracking: duringTracking
  )
  #expect(menu.title == "Open notes")
  await settleTabStripHost(fixture.host)
  return menu
}

@MainActor
private func settleTabStripHost(_ view: NSView) async {
  for _ in 0..<40 {
    view.layoutSubtreeIfNeeded()
    await Task.yield()
  }
}

@MainActor
private func advanceTabStripHostEventBoundary(_ view: NSView) async {
  await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
    RunLoop.main.perform {
      MainActor.assumeIsolated {
        view.layoutSubtreeIfNeeded()
        continuation.resume()
      }
    }
  }
}

private struct HostedTabReorderAnimationDetails {
  let from: Double?
  let to: Double?
  let duration: TimeInterval
}

private func hostedTabReorderDiagnosticNumber(_ value: Double?) -> String {
  guard let value else { return "nil" }
  return String(format: "%.6f", value)
}

@Test func tabOverflowTriggerStaysEnabledForVisibleNotes() throws {
  let source = try tabNotesPanelSource()
  let tabStrip = try #require(
    source.components(separatedBy: "private var tabStrip").last?
      .components(separatedBy: "private var motion").first
  )

  #expect(tabStrip.contains("hiddenCount: layout.hiddenCount"))
  #expect(tabStrip.contains("NoteTabOverflowButton("))
  #expect(!tabStrip.contains(".disabled(visibleNotes.isEmpty)"))
  #expect(!tabStrip.contains("note-tab-overflow-earlier"))
  #expect(!tabStrip.contains("note-tab-overflow-later"))
}

@Test func reorderInteractionPreviewCancelsWithoutMutatingAndDropConsumesOnce() {
  let ids = [UUID(), UUID(), UUID()]
  var drag = ReorderInteraction(sourceID: ids[0], originalIDs: ids)
  drag.propose(over: ids[2], after: true, currentIDs: ids)
  drag.propose(over: ids[2], after: true, currentIDs: ids)
  #expect(drag.destination == 2)
  let cancelled = drag
  drag.clearTarget()
  #expect(drag.consume(currentIDs: ids) == nil)
  drag = cancelled
  #expect(drag.consume(currentIDs: ids) == 2)
  #expect(drag.consume(currentIDs: ids) == nil)
}

@Test @MainActor func reorderInteractionRejectsChangedOrderMissingItemsAndPinBoundary() {
  let pinned = Note(title: "Pinned", isPinned: true)
  let first = Note(title: "First")
  let last = Note(title: "Last")
  let notes = [pinned, first, last]
  var drag = ReorderInteraction(sourceID: first.id, originalIDs: notes.map(\.id), pinnedIDs: [pinned.id])
  let source = NoteDropSource(noteID: first.id, sourceFolderID: nil, dragSessionID: drag.sessionID)
  let session = ReorderDropSession(source: source)
  drag.propose(over: pinned.id, after: false, currentIDs: notes.map(\.id))
  #expect(session.acceptReorder(from: [FolderDragPayload.noteProvider(source: source)],
    interaction: drag, currentIDs: { notes.map(\.id) }, currentPinnedIDs: { [pinned.id] },
    move: { _, _ in Issue.record("A note must not cross the pinned partition") }) == nil)
  drag.propose(over: last.id, after: true, currentIDs: notes.map(\.id))
  #expect(drag.consume(currentIDs: [pinned.id, last.id]) == nil)
  drag.propose(over: last.id, after: true, currentIDs: [pinned.id, last.id, first.id])
  #expect(drag.destination == nil)
}


@Test @MainActor func hostedNotesPanelTabOverflowNativeDestinationMeasuresRealUnequalSourcesAndBlankTail() async throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: root) }
  let notes = [Note(title: "One"), Note(title: "A substantially wider second title")]
  let state = AppState(store: LocalStore(rootURL: root), saveOperation: { _, _, _, _ in .committed })
  await state.waitUntilInitialLoad()
  state.workspace = Workspace(notes: notes, selectedNoteID: notes[0].id)
  let runtime = DictationRuntime(appState: state, applicationSupportURL: root)
  let host = NSHostingView(
    rootView: NotesPanel(dictationRuntime: runtime, sizing: .container)
      .environmentObject(state)
      .environment(\._accessibilityReduceMotion, false)
  )
  let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 430),
    styleMask: [.titled], backing: .buffered, defer: false)
  window.isReleasedWhenClosed = false
  window.contentView = host
  window.makeKeyAndOrderFront(nil)
  await settleTabStripHost(host)
  func find(_ view: NSView) -> FluidTabDestinationView? {
    if let destination = view as? FluidTabDestinationView { return destination }
    return view.subviews.lazy.compactMap { find($0) }.first
  }
  let destination = try #require(find(host))
  let controller = try #require(destination.controller)
  let destinationWidth = destination.bounds.width
  #expect(destinationWidth > 0)
  #expect(destinationWidth <= host.bounds.width)
  #expect(abs(destination.bounds.height - NoteTabCompression.stripHeight) <= 1)
  let interaction = ReorderInteraction(sourceID: notes[0].id, originalIDs: notes.map(\.id))
  let session = ReorderDropSession(source: .init(noteID: notes[0].id, sourceFolderID: nil,
    dragSessionID: interaction.sessionID))
  controller.prepare(interaction: interaction, session: session, currentIDs: { notes.map(\.id) },
    currentPins: { [] }, move: { _, _ in Issue.record("Measuring a native row must not move notes") },
    finish: {}, spacing: NoteTabCompression.spacing)
  controller.began(at: window.convertPoint(toScreen: destination.convert(NSPoint(x: 25, y: 15), to: nil)))
  let preview = try #require(controller.preview)
  let first = try #require(preview.frames[notes[0].id])
  let second = try #require(preview.frames[notes[1].id])
  #expect(first.width > 20)
  #expect(second.width > first.width + 50)
  #expect(abs(second.minX - first.maxX - NoteTabCompression.spacing) < 1)
  #expect(first.minX >= 0)
  #expect(destination.bounds.maxX - second.maxX > 30)
  try await Task.sleep(for: .milliseconds(120))
  #expect(controller.preview?.frames == preview.frames)
  func sourceView(_ view: NSView) -> ReorderSourceHostingView? {
    if let source = view as? ReorderSourceHostingView, source.noteID == notes[1].id { return source }
    return view.subviews.lazy.compactMap { sourceView($0) }.first
  }
  let sibling = try #require(sourceView(destination))
  var positions: [CGFloat] = []
  if let presentation = sibling.layer?.presentation(), let root = destination.layer?.presentation() {
    positions.append(presentation.convert(presentation.bounds, to: root).minX)
  }
  let animationRequestUptime = ProcessInfo.processInfo.systemUptime
  let captureMotionFrames = ProcessInfo.processInfo.environment["FLECK_TAB_REORDER_MOTION"] == "1"
  let intermediateRange = (first.minX + 1)..<(second.minX - 1)
  let motionLayer = try #require(sibling.layer)
  motionLayer.speed = 0
  motionLayer.timeOffset = 0
  controller.moved(to: window.convertPoint(toScreen:
    destination.convert(NSPoint(x: second.maxX, y: 15), to: nil)))
  CATransaction.flush()
  await advanceTabStripHostEventBoundary(host)
  let reorderAnimation = try #require(
    motionLayer.animation(forKey: "fleck.tab-reorder") as? CABasicAnimation,
    "Moving a tab must attach its reorder animation to the tab layer")
  let details = HostedTabReorderAnimationDetails(
    from: (reorderAnimation.fromValue as? NSNumber)?.doubleValue,
    to: (reorderAnimation.toValue as? NSNumber)?.doubleValue,
    duration: reorderAnimation.duration)
  #expect(reorderAnimation.keyPath == "transform.translation.x")
  #expect(details.from == 0)
  #expect(details.to == Double(first.minX - second.minX))
  #expect(details.duration == AppMotion.standardDuration)
  CATransaction.flush()

  let presentedRoot = try #require(destination.layer?.presentation())
  var frozenPositions: [CGFloat] = []
  func frozenTabPosition(atProgress progress: Double) throws -> CGFloat {
    motionLayer.timeOffset = AppMotion.standardDuration * progress
    CATransaction.flush()
    let presented = try #require(motionLayer.presentation())
    let position = presented.convert(presented.bounds, to: presentedRoot).minX
    frozenPositions.append(position)
    return position
  }
  let thirdPosition = try frozenTabPosition(atProgress: 1.0 / 3.0)
  #expect(intermediateRange.contains(thirdPosition),
    "A third of the way through the reorder animation the rendered tab must sit between its origin and its target")
  let twoThirdsPosition = try frozenTabPosition(atProgress: 2.0 / 3.0)
  #expect(intermediateRange.contains(twoThirdsPosition),
    "Two thirds of the way through the reorder animation the rendered tab must still sit between its origin and its target")
  let landedPosition = try frozenTabPosition(atProgress: 1)
  #expect(abs(landedPosition - first.minX) < 1)

  if captureMotionFrames {
    print("[TAB-REORDER-MOTION] request=\(hostedTabReorderDiagnosticNumber(animationRequestUptime)) "
      + "from=\(hostedTabReorderDiagnosticNumber(details.from)) "
      + "to=\(hostedTabReorderDiagnosticNumber(details.to)) "
      + "duration=\(hostedTabReorderDiagnosticNumber(details.duration)) "
      + "range=\(intermediateRange) "
      + "frozen=\(frozenPositions.map { hostedTabReorderDiagnosticNumber(Double($0)) }.joined(separator: ","))")
  }

  motionLayer.speed = 1
  motionLayer.timeOffset = 0
  CATransaction.flush()
  let removalDeadline = ProcessInfo.processInfo.systemUptime + 2
  while sibling.layer?.animation(forKey: "fleck.tab-reorder") != nil,
    ProcessInfo.processInfo.systemUptime < removalDeadline {
    await advanceTabStripHostEventBoundary(host)
  }
  #expect(sibling.layer?.animation(forKey: "fleck.tab-reorder") == nil)
  let finalLayer = try #require(sibling.layer)
  let finalRoot = try #require(destination.layer)
  if let presentation = finalLayer.presentation(), let root = finalRoot.presentation() {
    positions.append(presentation.convert(presentation.bounds, to: root).minX)
  } else {
    positions.append(finalLayer.convert(finalLayer.bounds, to: finalRoot).minX)
  }
  let finalPosition = try #require(positions.last)
  #expect(abs(finalPosition - first.minX) < 1)
  #expect(controller.preview?.frames[notes[1].id] == second)
  controller.cancel()
  window.contentView = nil
  window.orderOut(nil)
  await runtime.shutdown()
}

@Test @MainActor
func hostedNotesPanelPointerHitMapsIncludeNoteAndFolderPaddedInteriors() async throws {
  NSApplication.shared.accessibilitySetValue(
    true,
    forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
  )
  let root = FileManager.default.temporaryDirectory
    .appendingPathComponent("pointer-hit-maps-" + UUID().uuidString, isDirectory: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let firstFolder = try Folder(name: "First folder")
  let secondFolder = try Folder(name: "Second folder")
  let firstNote = Note(title: "First note with a deliberately long title", folderID: firstFolder.id)
  let selectedNote = Note(title: "Selected note with a deliberately long title", folderID: firstFolder.id)
  let secondFolderNote = Note(title: "Second folder note", folderID: secondFolder.id)
  let state = AppState(
    store: LocalStore(rootURL: root),
    saveOperation: { _, _, _, _ in .committed }
  )
  await state.waitUntilInitialLoad()
  state.workspace = Workspace(
    notes: [firstNote, selectedNote, secondFolderNote],
    selectedNoteID: selectedNote.id,
    folders: [firstFolder, secondFolder]
  )
  let runtime = DictationRuntime(appState: state, applicationSupportURL: root)
  let host = NSHostingView(
    rootView: NotesPanel(dictationRuntime: runtime, sizing: .container)
      .environmentObject(state)
  )
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 330, height: 430),
    styleMask: [.titled], backing: .buffered, defer: false
  )
  window.isReleasedWhenClosed = false
  window.contentView = host
  window.makeKeyAndOrderFront(nil)
  await settleTabStripHost(host)

  func findDestination(_ view: NSView) -> FluidTabDestinationView? {
    if let destination = view as? FluidTabDestinationView { return destination }
    return view.subviews.lazy.compactMap { findDestination($0) }.first
  }
  let destination = try #require(findDestination(host))
  let initialFirstFrame = try #require(destination.sourceFrames()[firstNote.id])
  let initialSecondFrame = try #require(destination.sourceFrames()[selectedNote.id])
  #expect(initialFirstFrame.width > 20)
  #expect(initialSecondFrame.width > 20)

  func click(identifier: String, x: (NSRect) -> CGFloat) async throws {
    let element = try #require(hostedPointerElement(host, identifier: identifier))
    let frame = try #require(element.value(forKey: "accessibilityFrame") as? NSValue).rectValue
    clickHostedPointer(
      atScreen: NSPoint(x: x(frame), y: frame.midY), in: window
    )
    await settleTabStripHost(host)
  }
  func clickNote(_ noteID: UUID, x: (NSRect) -> CGFloat) async throws {
    let frame = try #require(destination.sourceFrames()[noteID])
    let screenFrame = window.convertToScreen(destination.convert(frame, to: nil))
    clickHostedPointer(
      atScreen: NSPoint(x: x(screenFrame), y: screenFrame.midY), in: window
    )
    await settleTabStripHost(host)
  }

  try await clickNote(firstNote.id, x: { $0.midX })
  #expect(state.workspace.selectedNoteID == firstNote.id)
  let currentFirstFrame = try #require(destination.sourceFrames()[firstNote.id])
  let currentSecondFrame = try #require(destination.sourceFrames()[selectedNote.id])
  #expect(currentFirstFrame.width > initialFirstFrame.width)
  #expect(currentFirstFrame.maxX <= currentSecondFrame.minX)
  #expect(initialSecondFrame.minX + 2 < currentSecondFrame.minX)
  try await clickNote(selectedNote.id, x: { $0.minX + 2 })
  #expect(state.workspace.selectedNoteID == selectedNote.id)
  try await clickNote(selectedNote.id, x: { $0.midX })
  #expect(state.workspace.selectedNoteID == selectedNote.id)
  try await clickNote(firstNote.id, x: { $0.maxX - 2 })
  #expect(state.workspace.selectedNoteID == firstNote.id)

  window.setContentSize(NSSize(width: 800, height: 430))
  await settleTabStripHost(host)
  let secondFolderID = "folder-\(secondFolder.id.uuidString)"
  let firstFolderID = "folder-\(firstFolder.id.uuidString)"
  try await click(identifier: secondFolderID, x: { $0.midX })
  #expect(state.workspace.selectedNoteID == secondFolderNote.id)
  try await click(identifier: firstFolderID, x: { $0.minX + 2 })
  #expect(state.workspace.selectedNoteID == firstNote.id)
  try await click(identifier: secondFolderID, x: { $0.maxX - 2 })
  #expect(state.workspace.selectedNoteID == secondFolderNote.id)

  window.contentView = nil
  window.orderOut(nil)
  await runtime.shutdown()
}

@Test @MainActor
func nativeTabDragImageFillsBothHalvesAtRetinaScale() throws {
  let captured = try #require(NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: 200,
    pixelsHigh: 74,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .calibratedRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
  ))
  captured.size = NSSize(width: 100, height: 37)
  let contentColor = NSColor(calibratedRed: 0.1, green: 0.45, blue: 0.95, alpha: 0.75)
  for y in 28..<46 {
    for x in 20..<80 { captured.setColor(contentColor, atX: x, y: y) }
    for x in 120..<180 { captured.setColor(contentColor, atX: x, y: y) }
  }
  let image = try #require(ReorderSourceHostingView.compositedDraggingImage(
    captured: captured,
    size: captured.size,
    appearance: NSAppearance(named: .darkAqua) ?? NSAppearance.currentDrawing()
  ))
  let representation = try #require(image.representations.first as? NSBitmapImageRep)

  #expect(representation === captured)
  #expect(representation.colorSpace == captured.colorSpace)
  #expect(representation.pixelsWide == 200)
  #expect(representation.pixelsHigh == 74)
  #expect(image.size == NSSize(width: 100, height: 37))
  for point in [(30, 36), (70, 36), (130, 36), (170, 36)] {
    let source = try #require(captured.colorAt(x: point.0, y: point.1)?.usingColorSpace(.sRGB))
    let result = try #require(
      representation.colorAt(x: point.0, y: point.1)?.usingColorSpace(.sRGB)
    )
    #expect(abs(result.redComponent - source.redComponent) < 0.02)
    #expect(abs(result.greenComponent - source.greenComponent) < 0.02)
    #expect(abs(result.blueComponent - source.blueComponent) < 0.02)
    #expect(abs(result.alphaComponent - source.alphaComponent) < 0.02)
  }
  #expect((representation.colorAt(x: 4, y: 4)?.alphaComponent ?? 1) < 0.02)
}

@Test @MainActor
func nativeTabDragPreviewFollowsPointerAndClosesOnEveryFinishPath() throws {
  let window = NSWindow(
    contentRect: NSRect(x: 200, y: 200, width: 300, height: 120),
    styleMask: [.titled], backing: .buffered, defer: false
  )
  window.isReleasedWhenClosed = false
  let root = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 120))
  let sourceView = NSView(frame: NSRect(x: 30, y: 40, width: 100, height: 37))
  root.addSubview(sourceView)
  window.contentView = root
  window.makeKeyAndOrderFront(nil)
  defer {
    window.contentView = nil
    window.orderOut(nil)
    window.close()
  }
  let image = NSImage(size: sourceView.bounds.size)
  let initialFrame = window.convertToScreen(sourceView.convert(sourceView.bounds, to: nil))
  let grabPoint = NSPoint(x: 23, y: 11)
  let grabPointOnScreen = window.convertPoint(toScreen: sourceView.convert(grabPoint, to: nil))
  let beginPoint = NSPoint(x: grabPointOnScreen.x + 8, y: grabPointOnScreen.y + 4)
  let movedPoint = NSPoint(x: grabPointOnScreen.x + 80, y: grabPointOnScreen.y - 25)
  let preview = try #require(ReorderNativePreview(
    image: image, sourceView: sourceView, grabPoint: grabPoint
  ))
  var operations: [NSDragOperation] = []
  let nativeSource = ReorderNativeSource(
    id: UUID(), source: nil, began: nil, preview: preview,
    end: { operations.append($0) }
  )
  let session = NativePreviewDraggingSessionProbe()

  #expect(preview.panel.ignoresMouseEvents)
  #expect(preview.panel.styleMask.contains(.nonactivatingPanel))
  #expect(!preview.panel.isOpaque)
  #expect(preview.panel.level.rawValue == window.level.rawValue + 1)
  #expect(!preview.panel.isVisible)
  nativeSource.draggingSession(session, willBeginAt: beginPoint)
  let visibleWindowNumber = preview.panel.windowNumber
  #expect(preview.panel.isVisible)
  #expect(!preview.panel.isKeyWindow)
  #expect(preview.panel.frame.origin == NSPoint(
    x: initialFrame.minX + 8, y: initialFrame.minY + 4
  ))
  nativeSource.draggingSession(session, willBeginAt: beginPoint)
  #expect(preview.panel.windowNumber == visibleWindowNumber)
  nativeSource.draggingSession(session, movedTo: movedPoint)
  #expect(preview.panel.frame.origin == NSPoint(
    x: initialFrame.minX + 80, y: initialFrame.minY - 25
  ))
  nativeSource.draggingSession(session, endedAt: movedPoint, operation: .move)
  #expect(!preview.panel.isVisible)
  #expect(operations == [.move])

  let abortedPreview = try #require(ReorderNativePreview(
    image: image, sourceView: sourceView, grabPoint: grabPoint
  ))
  let abortedSource = ReorderNativeSource(
    id: UUID(), source: nil, began: nil, preview: abortedPreview,
    end: { operations.append($0) }
  )
  abortedSource.draggingSession(session, willBeginAt: beginPoint)
  #expect(abortedPreview.panel.isVisible)
  abortedSource.end([])
  #expect(!abortedPreview.panel.isVisible)
  #expect(operations == [.move, []])

  let invalidatedPreview = try #require(ReorderNativePreview(
    image: image, sourceView: sourceView, grabPoint: grabPoint
  ))
  let invalidatedSource = ReorderNativeSource(
    id: UUID(), source: nil, began: nil, preview: invalidatedPreview,
    end: { operations.append($0) }
  )
  invalidatedSource.draggingSession(session, willBeginAt: beginPoint)
  #expect(invalidatedPreview.panel.isVisible)
  invalidatedSource.closePreview()
  #expect(!invalidatedPreview.panel.isVisible)
  #expect(operations == [.move, []])
}

@Test @MainActor
func acceptedTabPreviewCanSettleAndClosesWithItsSourceWindow() throws {
  let window = NSWindow(
    contentRect: NSRect(x: 220, y: 240, width: 300, height: 120),
    styleMask: [.titled], backing: .buffered, defer: false
  )
  window.isReleasedWhenClosed = false
  let root = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 120))
  let tab = NSView(frame: NSRect(x: 30, y: 40, width: 100, height: 37))
  root.addSubview(tab)
  window.contentView = root
  window.makeKeyAndOrderFront(nil)
  defer { window.close() }

  let preview = try #require(ReorderNativePreview(
    image: NSImage(size: tab.bounds.size), sourceView: tab, grabPoint: NSPoint(x: 23, y: 11)
  ))
  let start = window.convertPoint(toScreen: tab.convert(NSPoint(x: 23, y: 11), to: nil))
  weak var sourceDuringEnd: ReorderNativeSource?
  var taken: ReorderNativePreview?
  let source = ReorderNativeSource(id: UUID(), source: nil, began: nil, preview: preview) { operation in
    #expect(operation == .move)
    taken = sourceDuringEnd?.takePreview()
  }
  sourceDuringEnd = source
  source.draggingSession(NativePreviewDraggingSessionProbe(), willBeginAt: start)
  source.end(.move)
  #expect(taken === preview)
  #expect(source.preview == nil)
  #expect(preview.panel.isVisible)

  var completions = 0
  let target = preview.panel.frame.offsetBy(dx: 60, dy: 0)
  #expect(preview.settle(to: target, in: window) { completions += 1 })
  #expect(preview.panel.parent === window)
  window.close()
  #expect(preview.panel.parent == nil)
  #expect(!preview.panel.isVisible)
  #expect(completions == 1)
  preview.close()
  #expect(completions == 1)
}

@Test @MainActor
func nativeTabDragReadabilityCompositesTranslucentForeground() throws {
  for (lightForeground, foreground, oppositeForeground) in [
    (true, NSColor(deviceRed: 1, green: 1, blue: 1, alpha: 0.75),
      NSColor(deviceRed: 0, green: 0, blue: 0, alpha: 0.75)),
    (false, NSColor(deviceRed: 0, green: 0, blue: 0, alpha: 0.75),
      NSColor(deviceRed: 1, green: 1, blue: 1, alpha: 0.75)),
  ] {
    let bitmap = try #require(NSBitmapImageRep(
      bitmapDataPlanes: nil,
      pixelsWide: 68,
      pixelsHigh: 37,
      bitsPerSample: 8,
      samplesPerPixel: 4,
      hasAlpha: true,
      isPlanar: false,
      colorSpaceName: .deviceRGB,
      bytesPerRow: 0,
      bitsPerPixel: 0
    ))
    bitmap.size = NSSize(width: 68, height: 37)
    for y in 0..<bitmap.pixelsHigh {
      for x in 0..<bitmap.pixelsWide { bitmap.setColor(foreground, atX: x, y: y) }
    }
    let image = NSImage(size: bitmap.size)
    image.addRepresentation(bitmap)
    #expect(nativeTabDragReadableForegroundFraction(
      in: image, lightForeground: lightForeground
    ) == 1)

    for y in 0..<bitmap.pixelsHigh {
      for x in 0..<bitmap.pixelsWide { bitmap.setColor(oppositeForeground, atX: x, y: y) }
    }
    #expect(nativeTabDragReadableForegroundFraction(
      in: image, lightForeground: lightForeground
    ) == 0)

    for y in 0..<bitmap.pixelsHigh {
      for x in 0..<bitmap.pixelsWide {
        bitmap.setColor(NSColor(deviceRed: 0, green: 0, blue: 0, alpha: 0), atX: x, y: y)
      }
    }
    #expect(nativeTabDragReadableForegroundFraction(
      in: image, lightForeground: lightForeground
    ) == 0)
  }
}

@Test @MainActor func pickingUpANoteTabFollowsThePointerWithoutRedrawingTheNotesPanel() async throws {
  func sources(in view: NSView) -> [UUID: ReorderSourceHostingView] {
    if let source = view as? ReorderSourceHostingView, let noteID = source.noteID { return [noteID: source] }
    return view.subviews.reduce(into: [:]) { $0.merge(sources(in: $1)) { first, _ in first } }
  }

  let root = FileManager.default.temporaryDirectory
    .appendingPathComponent("tab-pickup-" + UUID().uuidString, isDirectory: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let dragged = Note(title: "Dragged")
  let other = Note(title: "Other")
  let state = AppState(store: LocalStore(rootURL: root), saveOperation: { _, _, _, _ in .committed })
  await state.waitUntilInitialLoad()
  while state.isUpdatingNotesGlassBackground { await Task.yield() }
  state.workspace = Workspace(notes: [dragged, other], selectedNoteID: other.id)
  let runtime = DictationRuntime(appState: state, applicationSupportURL: root)
  await runtime.awaitStartupAssessment()
  let host = NSHostingView(
    rootView: FleckThemeTestRoot(state: state) {
      NotesPanel(dictationRuntime: runtime, isPinned: true, sizing: .container)
    }
  )
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 800, height: 430),
    styleMask: [.titled], backing: .buffered, defer: false
  )
  window.isReleasedWhenClosed = false
  window.contentView = host
  window.orderFront(nil)
  defer {
    window.contentView = nil
    window.close()
  }
  func settlePanel() async {
    await advanceTabStripHostEventBoundary(host)
    await settleTabStripHost(host)
  }
  await settlePanel()

  let mounted = sources(in: host)
  let source = try #require(mounted[dragged.id])
  let neighbor = try #require(mounted[other.id])
  func markHandler() -> () -> Bool {
    let marker = NSItemProvider()
    neighbor.onNativeBegin = { (marker, nil, { _ in }) }
    return { [weak marker] in marker != nil }
  }
  let retainsHandler = markHandler()
  await settlePanel()
  try #require(retainsHandler(), "The idle panel overwrote the marker before pickup")
  let settled = sources(in: host)
  try #require(settled[dragged.id] === source && settled[other.id] === neighbor,
    "The idle panel replaced a tab before pickup")

  var nativeSource: ReorderNativeSource?
  var previewWasVisible = false
  source.interceptNativeDrag = { _, native, _ in
    nativeSource = native
    let press = source.convert(NSPoint(x: source.bounds.midX, y: source.bounds.midY), to: nil)
    native.draggingSession(NativePreviewDraggingSessionProbe(), willBeginAt: window.convertPoint(toScreen: press))
    previewWasVisible = native.preview?.panel.isVisible == true
    return true
  }
  defer { source.interceptNativeDrag = nil }
  let restingFrame = window.convertToScreen(source.convert(source.bounds, to: nil))
  let center = source.convert(NSPoint(x: source.bounds.midX, y: source.bounds.midY), to: nil)
  func event(_ type: NSEvent.EventType, x: CGFloat) throws -> NSEvent {
    try #require(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: center.y), modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
      eventNumber: 0, clickCount: 1, pressure: 1))
  }
  source.mouseDown(with: try event(.leftMouseDown, x: center.x))
  source.mouseDragged(with: try event(.leftMouseDragged, x: center.x + 8))
  let preview = try #require(nativeSource?.preview)
  #expect(previewWasVisible)
  #expect(preview.panel.frame.minX == restingFrame.minX + 8)
  #expect(preview.panel.frame.minY == restingFrame.minY)
  await settlePanel()
  #expect(sources(in: host)[other.id] === neighbor, "Pickup must not replace a neighboring tab")
  #expect(retainsHandler(), "Pickup must not overwrite the neighboring tab's handler")

  state.workspace.notes[0].title = "Renamed"
  await settlePanel()
  #expect(!retainsHandler(), "The marker must detect a real panel redraw")
}

@Test @MainActor
func hostedUnselectedTabBuildsVisibleDragItemBeforeNativeWillBegin() async throws {
  func visiblePixels(in image: NSImage) -> Int {
    guard let data = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: data)
    else { return 0 }
    return (0..<bitmap.pixelsHigh).reduce(0) { count, y in
      count + (0..<bitmap.pixelsWide).filter {
        bitmap.colorAt(x: $0, y: y)?.alphaComponent ?? 0 > 0.01
      }.count
    }
  }
  func renderedImage(of view: NSView) throws -> NSImage {
    let bounds = view.bounds
    let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: bounds))
    view.cacheDisplay(in: bounds, to: bitmap)
    let image = NSImage(size: bounds.size)
    image.addRepresentation(bitmap)
    return image
  }
  func findDestination(_ view: NSView) -> FluidTabDestinationView? {
    if let destination = view as? FluidTabDestinationView { return destination }
    return view.subviews.lazy.compactMap { findDestination($0) }.first
  }
  func findSource(_ noteID: UUID, in view: NSView) -> ReorderSourceHostingView? {
    if let source = view as? ReorderSourceHostingView, source.noteID == noteID { return source }
    return view.subviews.lazy.compactMap { findSource(noteID, in: $0) }.first
  }

  let root = FileManager.default.temporaryDirectory
    .appendingPathComponent("visible-tab-preview-" + UUID().uuidString, isDirectory: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let dragged = Note(title: "Preview")
  let selected = Note(title: "Preview")
  let state = AppState(store: LocalStore(rootURL: root), saveOperation: { _, _, _, _ in .committed })
  await state.waitUntilInitialLoad()
  state.workspace = Workspace(notes: [dragged, selected], selectedNoteID: selected.id)
  let runtime = DictationRuntime(appState: state, applicationSupportURL: root)
  let host = NSHostingView(
    rootView: FleckThemeTestRoot(state: state) {
      NotesPanel(dictationRuntime: runtime, sizing: .container)
    }
  )
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 800, height: 430),
    styleMask: [.titled], backing: .buffered, defer: false
  )
  window.isReleasedWhenClosed = false
  window.contentView = host
  NSApp.activate()
  window.makeKeyAndOrderFront(nil)
  defer {
    window.contentView = nil
    window.orderOut(nil)
    window.close()
  }
  for _ in 0..<60 where !NSApp.isActive || !window.isKeyWindow {
    try await Task.sleep(for: .milliseconds(20))
  }
  try #require(NSApp.isActive && window.isKeyWindow)
  await settleTabStripHost(host)

  var endOperations: [NSDragOperation] = []
  var completedCaptures = 0
  var previewDataByAppearance: [String: [Bool: Data]] = [:]
  let captureCases: [(appearance: NSAppearance.Name, ambient: NSAppearance.Name,
    dark: Bool, noteID: UUID, selected: Bool)] = [
      (.vibrantDark, .aqua, true, dragged.id, false),
      (.vibrantDark, .aqua, true, selected.id, true),
      (.vibrantLight, .darkAqua, false, dragged.id, false),
      (.vibrantLight, .darkAqua, false, selected.id, true),
  ]
  for captureCase in captureCases {
    state.updatePreferences { $0.theme = captureCase.dark ? .dark : .light }
    window.appearance = NSAppearance(named: captureCase.appearance)
    await settleTabStripHost(host)
    let laidOutDestination = try #require(findDestination(host))
    let laidOutSource = try #require(findSource(captureCase.noteID, in: laidOutDestination))
    let start = laidOutSource.convert(
      NSPoint(x: laidOutSource.bounds.midX, y: laidOutSource.bounds.midY), to: nil
    )
    let parent = try #require(host.superview)
    let hit = host.hitTest(parent.convert(start, from: nil))
    let hitSource = sequence(first: hit, next: { $0?.superview })
      .compactMap { $0 as? ReorderSourceHostingView }.first
    let source = try #require(hitSource)
    try #require(source.noteID == captureCase.noteID)
    let hitDestination = sequence(first: source.superview, next: { $0?.superview })
      .compactMap { $0 as? FluidTabDestinationView }.first
    let destination = try #require(hitDestination)
    let sourceCenter = NSPoint(x: source.bounds.midX, y: source.bounds.midY)
    #expect(source.convert(sourceCenter, to: nil) == start)
    let preEventSource = try renderedImage(of: source)
    #expect(visiblePixels(in: preEventSource) > 0)
    let originalBegin = try #require(source.onNativeBegin)
    var pasteboardWriterCreated = false
    source.onNativeBegin = {
      let (provider, pasteboardWriter, end) = originalBegin()
      pasteboardWriterCreated = pasteboardWriter != nil
      return (provider, pasteboardWriter, { operation in
        endOperations.append(operation)
        end(operation)
      })
    }
    var draggingItems: [NSDraggingItem] = []
    var capturedSource: ReorderNativeSource?
    var capturedEvent: NSEvent?
    var sourceImageAtDrag: NSImage?
    source.interceptNativeDrag = { items, nativeSource, event in
      draggingItems = items
      capturedSource = nativeSource
      capturedEvent = event
      source.effectiveAppearance.performAsCurrentDrawingAppearance {
        sourceImageAtDrag = try? renderedImage(of: source)
      }
      return true
    }
    let ambientAppearance = try #require(NSAppearance(named: captureCase.ambient))
    ambientAppearance.performAsCurrentDrawingAppearance {
      for (sequence, event) in [
        NSEvent.EventType.leftMouseDown,
        NSEvent.EventType.leftMouseDragged,
      ].enumerated() {
        let point = event == .leftMouseDragged ? NSPoint(x: start.x + 8, y: start.y) : start
        let mouseEvent = NSEvent.mouseEvent(
          with: event,
          location: point,
          modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime + Double(sequence) * 0.01,
          windowNumber: window.windowNumber,
          context: nil,
          eventNumber: sequence,
          clickCount: 1,
          pressure: 1
        )
        if let mouseEvent { window.sendEvent(mouseEvent) }
      }
    }
    await settleTabStripHost(host)

    let item = try #require(
      draggingItems.first,
      "appearance=\(captureCase.appearance.rawValue) selected=\(captureCase.selected) key=\(window.isKeyWindow) active=\(NSApp.isActive) writer=\(pasteboardWriterCreated) start=\(start)"
    )
    let preview = try #require(capturedSource?.preview)
    let previewImage = preview.image
    let renderedSource = try #require(sourceImageAtDrag)
    let sourceRepresentation = try #require(
      renderedSource.representations.first as? NSBitmapImageRep
    )
    let previewRepresentation = try #require(
      previewImage.representations.first as? NSBitmapImageRep
    )
    #expect(previewImage.size == source.bounds.size)
    #expect(previewRepresentation.pixelsWide == sourceRepresentation.pixelsWide)
    #expect(previewRepresentation.pixelsHigh == sourceRepresentation.pixelsHigh)
    #expect(previewRepresentation.colorSpace == sourceRepresentation.colorSpace)
    #expect(item.draggingFrame == source.bounds)
    #expect(item.imageComponents?.contains(where: { $0.contents != nil }) != true)
    #expect(!preview.panel.isVisible)
    #expect(capturedEvent?.locationInWindow == start)
    #expect(visiblePixels(in: previewImage) > 0)
    if captureCase.selected {
      let capsuleRect = source.labelCapsuleRect
      #expect(abs(capsuleRect.minY - source.bounds.minY) <= 0.5)
      #expect(abs(capsuleRect.height - NoteTabCompression.tabHeight) <= 0.5)
      #expect(abs(capsuleRect.midY - source.bounds.midY) <= 0.5)
      #expect(nativeTabDragMaximumPixelComponentDelta(
        from: renderedSource, to: previewImage, outside: capsuleRect.insetBy(dx: -1, dy: -1)
      ) < 0.02)
      let scale = CGFloat(previewRepresentation.pixelsHigh) / previewImage.size.height
      let sourceTransparentInsideCapsule = (0..<previewRepresentation.pixelsHigh).contains { y in
        (0..<previewRepresentation.pixelsWide).contains { x in
          let point = NSPoint(x: (CGFloat(x) + 0.5) / scale,
            y: previewImage.size.height - (CGFloat(y) + 0.5) / scale)
          guard capsuleRect.insetBy(dx: 4, dy: 4).contains(point),
            let sourceColor = sourceRepresentation.colorAt(x: x, y: y),
            let previewColor = previewRepresentation.colorAt(x: x, y: y)
          else { return false }
          return sourceColor.alphaComponent < 0.1
            && previewColor.alphaComponent > sourceColor.alphaComponent + 0.1
        }
      }
      #expect(sourceTransparentInsideCapsule)
    } else {
      #expect(nativeTabDragMaximumPixelComponentDelta(
        from: renderedSource, to: previewImage
      ) < 0.02)
    }
    let expectedForeground = captureCase.selected
      ? NoteTabInk.selectedLabelColor(
        tabColor: state.themeSnapshot.nsColor(.accent),
        surfaceColor: state.themeSnapshot.nsColor(.window)
      )
      : state.themeSnapshot.nsColor(.textPrimary)
    let expectedLightForeground = nativeTabDragForegroundIsLight(expectedForeground)
    #expect(nativeTabDragReadableForegroundFraction(
      in: previewImage, lightForeground: expectedLightForeground
    ) > 0.01,
      "appearance=\(captureCase.appearance.rawValue) selected=\(captureCase.selected)")
    #expect(capturedSource?.began != nil)
    #expect(capturedSource?.moved != nil)
    completedCaptures += 1
    #expect(endOperations.count == completedCaptures)
    #expect(destination.controller?.inside == false)
    #expect(destination.controller?.preview == nil)
    #expect(source.layer?.opacity == 1)
    #expect(state.workspace.selectedNoteID == selected.id)
    let data = try #require(previewImage.tiffRepresentation)
    previewDataByAppearance[captureCase.appearance.rawValue, default: [:]][captureCase.selected] = data
  }
  for images in previewDataByAppearance.values {
    #expect(images[false] != images[true])
  }
  #expect(endOperations.count == captureCases.count)

  findDestination(host)?.controller?.cancel()
  await runtime.shutdown()
}
