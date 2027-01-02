#if os(macOS)
  import AppKit
  import Combine
  import SwiftUI
  import FleckCore
  import UniformTypeIdentifiers

  enum NoteTabInk {
    static let selectedCapsuleOpacity = 0.22
    static let solidCapsuleOutset: CGFloat = 2

    static func selectedCapsuleFill(tabColor: NSColor, surfaceColor: NSColor) -> NSColor {
      FleckColorContrast.composite(
        tabColor.withAlphaComponent(selectedCapsuleOpacity),
        over: surfaceColor
      )
    }

    static func selectedLabelColor(tabColor: NSColor, surfaceColor: NSColor) -> NSColor {
      let fill = selectedCapsuleFill(tabColor: tabColor, surfaceColor: surfaceColor)
      return FleckColorContrast.accessibleForeground(.white, against: fill)
    }
  }

  enum FolderDragPayload {
    static let noteType = UTType(exportedAs: "com.harryjin.fleck.local-note", conformingTo: .data)
    static let folderType = UTType(exportedAs: "com.harryjin.fleck.local-folder", conformingTo: .data)

    struct FolderValue: Codable, Equatable {
      let folderID: UUID
      let sessionID: UUID
    }

    static func noteProvider(source: NoteDropSource) -> NSItemProvider {
      let data = try! JSONEncoder().encode(source)
      let provider = NSItemProvider()
      provider.registerDataRepresentation(forTypeIdentifier: noteType.identifier, visibility: .ownProcess) {
        completion in
        completion(data, nil)
        return nil
      }
      return provider
    }

    static func notePasteboardItem(source: NoteDropSource) -> NSPasteboardItem {
      let item = NSPasteboardItem()
      item.setData(try! JSONEncoder().encode(source), forType: .init(noteType.identifier))
      return item
    }

    static func noteValue(from data: Data) -> NoteDropSource? {
      try? JSONDecoder().decode(NoteDropSource.self, from: data)
    }

    static func folderProvider(folderID: UUID, sessionID: UUID = UUID()) -> NSItemProvider {
      let provider = NSItemProvider()
      let data = try! JSONEncoder().encode(FolderValue(folderID: folderID, sessionID: sessionID))
      provider.registerDataRepresentation(forTypeIdentifier: folderType.identifier, visibility: .ownProcess) {
        completion in
        completion(data, nil)
        return nil
      }
      return provider
    }

    static func folderValue(from data: Data) -> FolderValue? {
      try? JSONDecoder().decode(FolderValue.self, from: data)
    }

    static func folderPasteboardItem(folderID: UUID, sessionID: UUID) -> NSPasteboardItem {
      let item = NSPasteboardItem()
      item.setData(try! JSONEncoder().encode(FolderValue(folderID: folderID, sessionID: sessionID)),
        forType: .init(folderType.identifier))
      return item
    }

  }

  // Keep the accepted transaction alive independently of drag presentation.
  // Payload authentication and native move completion may arrive in either order.
  @MainActor final class ReorderDropSession: ObservableObject {
    let id: UUID
    let type: UTType
    private let sourceID: UUID
    private let noteSource: NoteDropSource?
    private let matches: (Data) -> Bool
    private let onNoteTransferStaged: (() -> Void)?
    private enum Phase { case dragging, ended, cancelled, committed }
    @Published private var phase = Phase.dragging
    private var accepted = false
    private var pendingCommit: (() -> Void)?

    var canAcceptDrop: Bool { phase == .dragging && !accepted }
    var isDragging: Bool { phase == .dragging }

    init(source: NoteDropSource, onNoteTransferStaged: (() -> Void)? = nil) {
      id = source.dragSessionID
      type = FolderDragPayload.noteType
      sourceID = source.noteID
      noteSource = source
      matches = { FolderDragPayload.noteValue(from: $0) == source }
      self.onNoteTransferStaged = onNoteTransferStaged
    }

    init(folder: FolderDragPayload.FolderValue) {
      id = folder.sessionID
      type = FolderDragPayload.folderType
      sourceID = folder.folderID
      noteSource = nil
      matches = { FolderDragPayload.folderValue(from: $0) == folder }
      onNoteTransferStaged = nil
    }

    func acceptDrop(from providers: [NSItemProvider], onStaged: (() -> Void)? = nil,
      commit: @escaping () -> Void) -> Task<Void, Never>? {
      guard canAcceptDrop,
        let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(type.identifier) })
      else { return nil }
      accepted = true
      let results = AsyncStream<Data?> { continuation in
        provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, error in
          continuation.yield(error == nil ? data : nil)
          continuation.finish()
        }
      }
      return Task { @MainActor in
        guard phase != .cancelled else { return }
        for await data in results {
          guard let data else { cancel(); return }
          _ = stage(data: data, onStaged: onStaged, commit: commit)
          return
        }
      }
    }

    func acceptDrop(data: Data, onStaged: (() -> Void)? = nil, commit: @escaping () -> Void) -> Bool {
      guard canAcceptDrop else { return false }
      accepted = true
      return stage(data: data, onStaged: onStaged, commit: commit)
    }

    func acceptReorder(from providers: [NSItemProvider], interaction: ReorderInteraction,
      currentIDs: @escaping () -> [UUID], currentPinnedIDs: @escaping () -> Set<UUID>,
      move: @escaping (UUID, Int) -> Void) -> Task<Void, Never>? {
      guard let commit = reorderCommit(interaction: interaction, currentIDs: currentIDs,
        currentPinnedIDs: currentPinnedIDs, move: move) else { return nil }
      return acceptDrop(from: providers, commit: commit)
    }

    func acceptReorder(data: Data, interaction: ReorderInteraction,
      currentIDs: @escaping () -> [UUID], currentPinnedIDs: @escaping () -> Set<UUID>,
      move: @escaping (UUID, Int) -> Void) -> Bool {
      guard let commit = reorderCommit(interaction: interaction, currentIDs: currentIDs,
        currentPinnedIDs: currentPinnedIDs, move: move) else { return false }
      return acceptDrop(data: data, commit: commit)
    }

    private func reorderCommit(interaction: ReorderInteraction,
      currentIDs: @escaping () -> [UUID], currentPinnedIDs: @escaping () -> Set<UUID>,
      move: @escaping (UUID, Int) -> Void) -> (() -> Void)? {
      var proposal = interaction
      guard proposal.sessionID == id, proposal.sourceID == sourceID, let targetID = proposal.targetID,
        proposal.pinnedIDs.contains(proposal.sourceID) == proposal.pinnedIDs.contains(targetID),
        proposal.pinnedIDs == currentPinnedIDs(),
        let destination = proposal.consume(currentIDs: currentIDs())
      else { return nil }
      return {
        guard proposal.originalIDs == currentIDs(), proposal.pinnedIDs == currentPinnedIDs() else { return }
        move(proposal.sourceID, destination)
      }
    }

    func acceptNoteTransfer(from providers: [NSItemProvider], source: NoteDropSource,
      targetFolderID: UUID?, currentSourceNotes: @escaping () -> [Note],
      validTargetFolderIDs: @escaping () -> Set<UUID>,
      move: @escaping (NoteDropSource, UUID?) -> Bool) -> Task<Void, Never>? {
      guard let commit = noteTransferCommit(source: source, targetFolderID: targetFolderID,
        currentSourceNotes: currentSourceNotes, validTargetFolderIDs: validTargetFolderIDs,
        move: move) else { return nil }
      return acceptDrop(from: providers, onStaged: onNoteTransferStaged) { _ = commit() }
    }

    func acceptNoteTransfer(data: Data, source: NoteDropSource,
      targetFolderID: UUID?, currentSourceNotes: @escaping () -> [Note],
      validTargetFolderIDs: @escaping () -> Set<UUID>,
      move: @escaping (NoteDropSource, UUID?) -> Bool) -> Bool {
      guard let commit = noteTransferCommit(source: source, targetFolderID: targetFolderID,
        currentSourceNotes: currentSourceNotes, validTargetFolderIDs: validTargetFolderIDs,
        move: move) else { return false }
      return acceptDrop(data: data, onStaged: onNoteTransferStaged) { _ = commit() }
    }

    func commitNoteTransferFromDestination(data: Data, source: NoteDropSource,
      targetFolderID: UUID?, currentSourceNotes: @escaping () -> [Note],
      validTargetFolderIDs: @escaping () -> Set<UUID>,
      move: @escaping (NoteDropSource, UUID?) -> Bool) -> Bool {
      guard canAcceptDrop,
        let commit = noteTransferCommit(source: source, targetFolderID: targetFolderID,
          currentSourceNotes: currentSourceNotes, validTargetFolderIDs: validTargetFolderIDs, move: move)
      else { return false }
      guard commitFromDestination(data: data, commit: commit) else { return false }
      onNoteTransferStaged?()
      return true
    }

    func commitFolderReorderFromDestination(data: Data, interaction: ReorderInteraction,
      currentIDs: [UUID], move: (UUID, Int) -> Bool) -> Bool {
      var proposal = interaction
      guard type == FolderDragPayload.folderType, proposal.sessionID == id,
        proposal.sourceID == sourceID, proposal.pinnedIDs.isEmpty,
        let destination = proposal.consume(currentIDs: currentIDs)
      else { return false }
      return commitFromDestination(data: data) { move(proposal.sourceID, destination) }
    }

    private func commitFromDestination(data: Data, commit: () -> Bool) -> Bool {
      guard canAcceptDrop else { return false }
      accepted = true
      guard matches(data) else { cancel(); return false }
      phase = .committed
      guard commit() else {
        phase = .cancelled
        return false
      }
      return true
    }

    private func noteTransferCommit(source: NoteDropSource, targetFolderID: UUID?,
      currentSourceNotes: @escaping () -> [Note],
      validTargetFolderIDs: @escaping () -> Set<UUID>,
      move: @escaping (NoteDropSource, UUID?) -> Bool) -> (() -> Bool)? {
      let originalNotes = currentSourceNotes()
      guard noteSource == source,
        NoteDropPresentation.isValidTarget(draggedSource: source, targetFolderID: targetFolderID,
          notes: originalNotes, validTargetFolderIDs: validTargetFolderIDs())
      else { return nil }
      let originalIDs = originalNotes.map(\.id)
      let originalPins = Set(originalNotes.filter(\.isPinned).map(\.id))
      return {
        let notes = currentSourceNotes()
        guard notes.map(\.id) == originalIDs, Set(notes.filter(\.isPinned).map(\.id)) == originalPins
        else { return false }
        return NoteDropPresentation.performLocalDrop(draggedSource: source, providerSource: source,
          targetFolderID: targetFolderID, notes: notes, validTargetFolderIDs: validTargetFolderIDs(),
          move: move)
      }
    }

    func end(operation: NSDragOperation) {
      guard phase == .dragging else { return }
      guard operation == .move else { cancel(); return }
      phase = .ended
      commitIfReady()
    }

    func cancel() {
      guard phase != .committed else { return }
      phase = .cancelled
      pendingCommit = nil
    }

    private func stage(data: Data, onStaged: (() -> Void)?, commit: @escaping () -> Void) -> Bool {
      guard phase != .cancelled && phase != .committed else { return false }
      guard matches(data) else { cancel(); return false }
      pendingCommit = commit
      onStaged?()
      commitIfReady()
      return true
    }

    private func commitIfReady() {
      guard phase == .ended, let commit = pendingCommit else { return }
      phase = .committed
      pendingCommit = nil
      commit()
    }
  }

  struct NoteDropSource: Codable, Equatable {
    let noteID: UUID
    let sourceFolderID: UUID?
    let dragSessionID: UUID

    init(noteID: UUID, sourceFolderID: UUID?, dragSessionID: UUID = UUID()) {
      self.noteID = noteID
      self.sourceFolderID = sourceFolderID
      self.dragSessionID = dragSessionID
    }
  }

  // The proposal is disposable; only consume on a validated native drop.
  struct ReorderInteraction: Equatable {
    let sourceID: UUID
    let originalIDs: [UUID]
    let sessionID = UUID()
    var pinnedIDs: Set<UUID> = []
    private(set) var targetID: UUID?
    private(set) var after = false
    private(set) var destination: Int?

    mutating func propose(over targetID: UUID, after: Bool, currentIDs: [UUID]) {
      clearTarget()
      guard originalIDs == currentIDs, currentIDs.contains(sourceID), sourceID != targetID,
        let target = currentIDs.filter({ $0 != sourceID }).firstIndex(of: targetID)
      else { return }
      self.targetID = targetID
      self.after = after
      destination = target + (after ? 1 : 0)
    }

    mutating func clearTarget() {
      targetID = nil
      destination = nil
    }

    mutating func consume(currentIDs: [UUID]) -> Int? {
      defer { clearTarget() }
      guard currentIDs == originalIDs, currentIDs.contains(sourceID) else { return nil }
      return destination
    }
  }

  enum NoteDropPresentation {
    static func performLocalDrop(
      draggedSource: NoteDropSource?, providerSource: NoteDropSource?,
      targetFolderID: UUID?, notes: [Note], validTargetFolderIDs: Set<UUID>,
      move: (NoteDropSource, UUID?) -> Bool
    ) -> Bool {
      guard let draggedSource, draggedSource == providerSource,
        isValidTarget(draggedSource: draggedSource, targetFolderID: targetFolderID,
          notes: notes, validTargetFolderIDs: validTargetFolderIDs)
      else { return false }
      return move(draggedSource, targetFolderID)
    }

    static func isValidTarget(
      draggedSource: NoteDropSource?,
      targetFolderID: UUID?,
      notes: [Note],
      validTargetFolderIDs: Set<UUID>
    ) -> Bool {
      guard let draggedSource,
        let note = notes.first(where: { $0.id == draggedSource.noteID }),
        note.folderID == draggedSource.sourceFolderID
      else { return false }
      if let targetFolderID, !validTargetFolderIDs.contains(targetFolderID) {
        return false
      }
      return draggedSource.sourceFolderID != targetFolderID
    }
  }

  @MainActor enum MenuWindowDropGeometry {
    static func targetRect(for view: NSView, in window: NSWindow) -> NSRect? {
      guard view.window === window, !view.bounds.isEmpty, let contentView = window.contentView else {
        return nil
      }
      var rect = view.convert(view.bounds, to: nil)
      var ancestor = view.superview
      while let current = ancestor {
        if let clip = current as? NSClipView {
          rect = rect.intersection(clip.convert(clip.bounds, to: nil))
        }
        ancestor = current.superview
      }
      rect = rect.intersection(contentView.convert(contentView.bounds, to: nil))
      return rect.isNull || rect.isEmpty ? nil : rect
    }
  }

  /// Held outside `NotesPanel`'s own state so that picking up a tab updates only the views
  /// that show the drag, not the editor and the rest of the panel.
  @MainActor final class NoteDragState: ObservableObject {
    @Published var source: NoteDropSource?
    @Published var session: ReorderDropSession?
  }

  struct NoteDragMenuPanelResizeInstaller: View {
    @ObservedObject var noteDrag: NoteDragState
    let controller: MenuPanelResizeController
    let geometryStore: MenuPanelGeometryStore?
    let preferredSize: CGSize
    let canResize: Bool
    let onCommit: (CGSize) -> Void

    private var reorderDragSession: ReorderDropSession? { noteDrag.session }

    var body: some View {
      if let reorderDragSession {
        ReorderAwareMenuPanelResizeInstaller(
          dragSession: reorderDragSession,
          controller: controller,
          geometryStore: geometryStore,
          preferredSize: preferredSize,
          canResize: canResize,
          onCommit: onCommit
        )
      } else {
        MenuPanelResizeInstaller(
          controller: controller,
          geometryStore: geometryStore,
          preferredSize: preferredSize,
          canResize: canResize,
          onCommit: onCommit
        )
      }
    }
  }

  @MainActor final class MenuWindowNoteDropCoordinator: ObservableObject {
    private final class FolderTarget {
      weak var view: NSView?
      let id = UUID()
      let canAccept: (Data) -> Bool
      let perform: (Data) -> Bool
      let setHovered: (Bool) -> Void

      init(view: NSView, canAccept: @escaping (Data) -> Bool,
        perform: @escaping (Data) -> Bool, setHovered: @escaping (Bool) -> Void) {
        self.view = view
        self.canAccept = canAccept
        self.perform = perform
        self.setHovered = setHovered
      }
    }

    private enum Target: Equatable {
      case tab
      case folder(UUID)
    }

    private weak var window: NSWindow?
    private var proxy: MenuWindowDropProxy?
    private var source: NoteDropSource?
    private var session: ReorderDropSession?
    private weak var tabController: FluidTabDragController?
    private var folderTargets: [FolderTarget] = []
    private var target: Target?
    private var performedSequence: Int?

    func activate(source: NoteDropSource, session: ReorderDropSession,
      tabController: FluidTabDragController?) {
      clearTarget()
      self.source = source
      self.session = session
      self.tabController = tabController
      performedSequence = nil
    }

    func deactivate(sessionID: UUID) {
      guard source?.dragSessionID == sessionID else { return }
      clearTarget()
      source = nil
      session = nil
      tabController = nil
      performedSequence = nil
    }

    @discardableResult
    func registerFolderTarget(view: NSView, canAccept: @escaping (Data) -> Bool,
      perform: @escaping (Data) -> Bool, setHovered: @escaping (Bool) -> Void) -> UUID {
      let registration = FolderTarget(view: view, canAccept: canAccept,
        perform: perform, setHovered: setHovered)
      folderTargets.append(registration)
      return registration.id
    }

    func unregisterFolderTarget(_ id: UUID) {
      if target == .folder(id) { transition(to: nil) }
      folderTargets.removeAll { $0.id == id }
    }

    func attach(to window: NSWindow) {
      if self.window === window, window.delegate === proxy { return }
      detach()
      let proxy = MenuWindowDropProxy(originalDelegate: window.delegate, coordinator: self)
      self.window = window
      self.proxy = proxy
      window.registerForDraggedTypes([.init(FolderDragPayload.noteType.identifier)])
      window.delegate = proxy
    }

    func detach() {
      clearTarget()
      if let window, window.delegate === proxy {
        window.delegate = proxy?.originalDelegate
      }
      window = nil
      proxy = nil
    }

    func detach(from window: NSWindow) {
      guard self.window === window else { return }
      detach()
    }

    fileprivate func operation(_ sender: any NSDraggingInfo) -> NSDragOperation {
      guard let data = validData(sender), let window else {
        clearTarget()
        return []
      }
      folderTargets.removeAll { $0.view == nil }
      if let folder = folderTargets.last(where: { registration in
        guard let view = registration.view,
          let rect = MenuWindowDropGeometry.targetRect(for: view, in: window)
        else { return false }
        return rect.contains(sender.draggingLocation) && registration.canAccept(data)
      }) {
        transition(to: .folder(folder.id))
        return .move
      }
      if let tabController, let view = tabController.view,
        let rect = MenuWindowDropGeometry.targetRect(for: view, in: window),
        rect.contains(sender.draggingLocation) {
        transition(to: .tab)
        return tabController.operation(sender)
      }
      clearTarget()
      return []
    }

    fileprivate func prepare(_ sender: any NSDraggingInfo) -> Bool {
      guard operation(sender) == .move else { return false }
      sender.animatesToDestination = false
      return true
    }

    fileprivate func perform(_ sender: any NSDraggingInfo) -> Bool {
      guard performedSequence != sender.draggingSequenceNumber,
        operation(sender) == .move,
        let data = validData(sender)
      else { return false }
      let accepted: Bool
      switch target {
      case .tab:
        accepted = tabController?.perform(sender) ?? false
      case .folder(let id):
        accepted = folderTargets.first(where: { $0.id == id })?.perform(data) ?? false
      case nil:
        accepted = false
      }
      if accepted { performedSequence = sender.draggingSequenceNumber }
      return accepted
    }

    fileprivate func clearTarget() { transition(to: nil) }

    private func validData(_ sender: any NSDraggingInfo) -> Data? {
      guard sender.draggingDestinationWindow === window,
        sender.draggingSource is ReorderNativeSource,
        let source, let session,
        session.id == source.dragSessionID,
        session.canAcceptDrop,
        let data = sender.draggingPasteboard.data(
          forType: .init(FolderDragPayload.noteType.identifier)
        ),
        FolderDragPayload.noteValue(from: data) == source
      else { return nil }
      return data
    }

    private func transition(to next: Target?) {
      guard target != next else { return }
      switch target {
      case .tab:
        tabController?.exited()
      case .folder(let id):
        folderTargets.first(where: { $0.id == id })?.setHovered(false)
      case nil:
        break
      }
      target = next
      if case .folder(let id) = next {
        folderTargets.first(where: { $0.id == id })?.setHovered(true)
      }
    }
  }

  final class MenuWindowDropProxy: NSObject, NSWindowDelegate {
    fileprivate weak var originalDelegate: (any NSWindowDelegate)?
    private unowned let coordinator: MenuWindowNoteDropCoordinator
    private var foreignOperation: (sequence: Int, operation: NSDragOperation)?

    init(originalDelegate: (any NSWindowDelegate)?, coordinator: MenuWindowNoteDropCoordinator) {
      self.originalDelegate = originalDelegate
      self.coordinator = coordinator
    }

    override func responds(to selector: Selector!) -> Bool {
      super.responds(to: selector) || originalDelegate?.responds(to: selector) == true
    }

    override func forwardingTarget(for selector: Selector!) -> Any? {
      if originalDelegate?.responds(to: selector) == true { return originalDelegate }
      return super.forwardingTarget(for: selector)
    }

    @MainActor @objc func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
      guard !isFleckNote(sender) else { return coordinator.operation(sender) }
      let operation = (originalDelegate as AnyObject?)?.draggingEntered?(sender) ?? []
      foreignOperation = (sender.draggingSequenceNumber, operation)
      return operation
    }

    @MainActor @objc func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
      guard !isFleckNote(sender) else { return coordinator.operation(sender) }
      return (originalDelegate as AnyObject?)?.draggingUpdated?(sender)
        ?? (foreignOperation?.sequence == sender.draggingSequenceNumber
          ? foreignOperation?.operation : nil)
        ?? []
    }

    @MainActor @objc func draggingExited(_ sender: (any NSDraggingInfo)?) {
      if let sender {
        if isFleckNote(sender) {
          coordinator.clearTarget()
        } else {
          (originalDelegate as AnyObject?)?.draggingExited?(sender)
        }
      } else {
        coordinator.clearTarget()
        (originalDelegate as AnyObject?)?.draggingExited?(nil)
      }
      foreignOperation = nil
    }

    @MainActor @objc func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
      guard !isFleckNote(sender) else { return coordinator.prepare(sender) }
      return (originalDelegate as AnyObject?)?.prepareForDragOperation?(sender) ?? true
    }

    @MainActor @objc func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
      guard !isFleckNote(sender) else { return coordinator.perform(sender) }
      return (originalDelegate as AnyObject?)?.performDragOperation?(sender) ?? false
    }

    @MainActor @objc func concludeDragOperation(_ sender: (any NSDraggingInfo)?) {
      if let sender {
        if isFleckNote(sender) {
          coordinator.clearTarget()
        } else {
          (originalDelegate as AnyObject?)?.concludeDragOperation?(sender)
        }
      } else {
        coordinator.clearTarget()
        (originalDelegate as AnyObject?)?.concludeDragOperation?(nil)
      }
      foreignOperation = nil
    }

    @MainActor @objc func draggingEnded(_ sender: any NSDraggingInfo) {
      if isFleckNote(sender) {
        coordinator.clearTarget()
      } else {
        (originalDelegate as AnyObject?)?.draggingEnded?(sender)
      }
      foreignOperation = nil
    }

    @MainActor private func isFleckNote(_ sender: any NSDraggingInfo) -> Bool {
      sender.draggingPasteboard.availableType(
        from: [.init(FolderDragPayload.noteType.identifier)]
      ) != nil
    }

  }

  private struct MenuWindowDropInstaller: NSViewRepresentable {
    let coordinator: MenuWindowNoteDropCoordinator

    func makeNSView(context: Context) -> HostView {
      HostView(coordinator: coordinator)
    }

    func updateNSView(_ view: HostView, context: Context) {
      view.installIfNeeded()
    }

    static func dismantleNSView(_ view: HostView, coordinator: ()) {
      view.uninstall()
    }

    final class HostView: NSView {
      private let coordinator: MenuWindowNoteDropCoordinator
      private weak var installedWindow: NSWindow?

      init(coordinator: MenuWindowNoteDropCoordinator) {
        self.coordinator = coordinator
        super.init(frame: .zero)
      }

      required init?(coder: NSCoder) { nil }

      override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        installIfNeeded()
      }

      override func hitTest(_ point: NSPoint) -> NSView? { nil }

      func installIfNeeded() {
        guard installedWindow !== window else {
          if let window { coordinator.attach(to: window) }
          return
        }
        if let installedWindow { coordinator.detach(from: installedWindow) }
        installedWindow = window
        if let window { coordinator.attach(to: window) }
      }

      func uninstall() {
        if let installedWindow { coordinator.detach(from: installedWindow) }
        installedWindow = nil
      }
    }
  }

  private struct MenuWindowDropInstallation: ViewModifier {
    let coordinator: MenuWindowNoteDropCoordinator
    let enabled: Bool

    func body(content: Content) -> some View {
      content.background {
        if enabled {
          MenuWindowDropInstaller(coordinator: coordinator)
            .frame(width: 0, height: 0)
        }
      }
    }
  }

  private struct MenuWindowFolderDropAnchor: NSViewRepresentable {
    let coordinator: MenuWindowNoteDropCoordinator?
    var type = FolderDragPayload.noteType
    let canAccept: (Data, Bool) -> Bool
    let perform: (Data, Bool) -> Bool
    let setHovered: (Bool) -> Void

    func makeNSView(context: Context) -> HostView {
      let view = HostView()
      view.owner = coordinator
      view.type = type
      view.update(canAccept: canAccept, perform: perform, setHovered: setHovered)
      if let coordinator {
        view.registrationID = coordinator.registerFolderTarget(
          view: view,
          canAccept: { [weak view] in view?.canAccept($0, false) ?? false },
          perform: { [weak view] in view?.perform($0, false) ?? false },
          setHovered: { [weak view] in view?.setHovered($0) }
        )
      } else {
        view.registerForDraggedTypes([.init(type.identifier)])
      }
      return view
    }

    func updateNSView(_ view: HostView, context: Context) {
      view.update(canAccept: canAccept, perform: perform, setHovered: setHovered)
    }

    static func dismantleNSView(_ view: HostView, coordinator: ()) {
      guard let owner = view.owner, let registrationID = view.registrationID else { return }
      owner.unregisterFolderTarget(registrationID)
    }

    final class HostView: NSView {
      weak var owner: MenuWindowNoteDropCoordinator?
      var registrationID: UUID?
      var type = FolderDragPayload.noteType
      var canAccept: (Data, Bool) -> Bool = { _, _ in false }
      var perform: (Data, Bool) -> Bool = { _, _ in false }
      var setHovered: (Bool) -> Void = { _ in }

      override func hitTest(_ point: NSPoint) -> NSView? { nil }

      override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        draggingUpdated(sender)
      }

      override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let accepted = validPayload(sender) != nil
        setHovered(accepted)
        return accepted ? .move : []
      }

      override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        setHovered(false)
      }

      override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard validPayload(sender) != nil else { return false }
        sender.animatesToDestination = false
        return true
      }

      override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        defer { setHovered(false) }
        guard let (data, after) = validPayload(sender) else { return false }
        return perform(data, after)
      }

      private func validPayload(_ sender: any NSDraggingInfo) -> (Data, Bool)? {
        guard let window, sender.draggingDestinationWindow === window,
          sender.draggingSource is ReorderNativeSource,
          sender.draggingSourceOperationMask.contains(.move),
          MenuWindowDropGeometry.targetRect(for: self, in: window)?.contains(sender.draggingLocation) == true,
          let data = sender.draggingPasteboard.data(forType: .init(type.identifier))
        else { return nil }
        let after = convert(sender.draggingLocation, from: nil).x >= bounds.midX
        return canAccept(data, after) ? (data, after) : nil
      }

      func update(canAccept: @escaping (Data, Bool) -> Bool,
        perform: @escaping (Data, Bool) -> Bool, setHovered: @escaping (Bool) -> Void) {
        self.canAccept = canAccept
        self.perform = perform
        self.setHovered = setHovered
      }
    }
  }

  enum FolderNavigatorFocus {
    static func nextIndex(
      currentIndex: Int,
      direction: MoveCommandDirection,
      count: Int
    ) -> Int {
      guard count > 0 else { return 0 }
      let offset: Int
      switch direction {
      case .up: offset = -1
      case .down: offset = 1
      default: return currentIndex
      }
      return min(max(currentIndex + offset, 0), count - 1)
    }
  }

  enum TabDragReorder {
    static func partitionLocalDestination(
      draggedID: UUID,
      absoluteDestination: Int,
      visibleNotes: [Note]
    ) -> Int? {
      guard let draggedNote = visibleNotes.first(where: { $0.id == draggedID }) else {
        return nil
      }
      let notesAfterRemoval = visibleNotes.filter { $0.id != draggedID }
      let insertion = min(max(absoluteDestination, 0), notesAfterRemoval.count)
      return notesAfterRemoval.prefix(insertion).reduce(into: 0) { count, note in
        if note.isPinned == draggedNote.isPinned {
          count += 1
        }
      }
    }

  }

  enum FontSizeSubmission {
    static func requestedSize(
      for text: String,
      currentSize: CGFloat?,
      isMixed: Bool
    ) -> CGFloat? {
      guard let size = Double(text), size.isFinite, (1...512).contains(size) else { return nil }
      let requestedSize = CGFloat(size)
      guard isMixed || requestedSize != currentSize else { return nil }
      return requestedSize
    }
  }

  enum NotesPanelSizing: Equatable {
    case storedPreferences
    case container

    static func storedSize(preferred: CGSize, available: CGSize) -> CGSize {
      CGSize(
        width: min(preferred.width, max(available.width, 0)),
        height: min(preferred.height, max(available.height, 0))
      )
    }
  }

  enum FleckChromeMaterialPolicy: Equatable {
    case liquidGlass
    case legacyMaterial
    case opaque

    static func resolve(
      appearance: FleckChromeAppearance,
      supportsLiquidGlass: Bool,
      reduceTransparency: Bool,
      increasedContrast: Bool
    ) -> Self {
      if appearance == .solid || reduceTransparency || increasedContrast { return .opaque }
      return supportsLiquidGlass ? .liquidGlass : .legacyMaterial
    }

    static func current(
      appearance: FleckChromeAppearance,
      reduceTransparency: Bool,
      increasedContrast: Bool
    ) -> Self {
      resolve(
        appearance: appearance,
        supportsLiquidGlass: supportsLiquidGlass,
        reduceTransparency: reduceTransparency,
        increasedContrast: increasedContrast
      )
    }

    private static var supportsLiquidGlass: Bool {
      if #available(macOS 26, *) { true } else { false }
    }
  }

  private struct FleckChromeAppearanceKey: EnvironmentKey {
    static let defaultValue = FleckChromeAppearance.solid
  }

  extension EnvironmentValues {
    var fleckChromeAppearance: FleckChromeAppearance {
      get { self[FleckChromeAppearanceKey.self] }
      set { self[FleckChromeAppearanceKey.self] = newValue }
    }
  }

  enum NotesPanelBannerCategory: Hashable {
    case captureFailure
    case agentChange
  }

  enum NotesPanelBannerOccurrence: Hashable {
    case captureFailure(message: String, actionPanes: [DictationPrivacyPane])
    case agentChange(changeID: UUID, count: Int)

    var category: NotesPanelBannerCategory {
      switch self {
      case .captureFailure: .captureFailure
      case .agentChange: .agentChange
      }
    }
  }

  enum NotesPanelBannerPolicy {
    static func activeOccurrences(
      captureFailure: NotesPanelBannerOccurrence?,
      routineRecoveryAction _: DictationCapsuleAction?,
      agentChange: NotesPanelBannerOccurrence?
    ) -> Set<NotesPanelBannerOccurrence> {
      Set([captureFailure, agentChange].compactMap { $0 })
    }
  }

  struct NotesPanelBannerDismissalState: Equatable {
    private var dismissedOccurrences = Set<NotesPanelBannerOccurrence>()

    mutating func reconcile(
      activeOccurrences: Set<NotesPanelBannerOccurrence>
    ) {
      dismissedOccurrences.formIntersection(activeOccurrences)
    }

    mutating func forgetDismissedOccurrences(
      in category: NotesPanelBannerCategory
    ) {
      dismissedOccurrences = dismissedOccurrences.filter {
        $0.category != category
      }
    }

    mutating func dismiss(_ occurrence: NotesPanelBannerOccurrence) {
      dismissedOccurrences.insert(occurrence)
    }

    func isPresented(_ occurrence: NotesPanelBannerOccurrence) -> Bool {
      !dismissedOccurrences.contains(occurrence)
    }
  }

  struct NotesPanelBannerCloseButton: View {
    let label: String
    let action: () -> Void

    var body: some View {
      Button(action: action) {
        Image(systemName: "xmark")
          .font(.system(size: 10, weight: .semibold))
          .frame(width: 22, height: 22)
      }
      .buttonStyle(.borderless)
      .fleckHoverFill(in: RoundedRectangle(cornerRadius: 5))
      .help("Dismiss \(label)")
      .accessibilityLabel("Dismiss \(label)")
    }
  }

  #if FLECK_APPLE_DICTATION_ONLY
    typealias NotesDictationRuntime = AppleToolbarDictation
  #else
    typealias NotesDictationRuntime = DictationRuntime
  #endif

  struct NotesPanel: View {
    private enum EditorFocus: Hashable {
      case title
      case body
    }

    @EnvironmentObject private var appState: AppState
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.pinnedNotesSession) private var pinnedNotesSession
    @Environment(\.pinnedNotesSceneActions) private var pinnedNotesSceneActions
    @FleckReduceMotion private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.fleckThemeSnapshot) private var appTheme
    @Environment(\.fleckUIFont) private var tabFont
    @Environment(\.appUpdateController) private var updateController
    @Environment(\.menuPanelGeometryStore) private var menuPanelGeometryStore
    @ObservedObject var dictationRuntime: NotesDictationRuntime
    let isPinned: Bool
    private let isEmbedded: Bool
    let sizing: NotesPanelSizing
    @State private var editorCommands: EditorCommands
    @State private var searchController: WorkspaceSearchController
    @State private var presentedPanel: NotesPanelKind?
    @StateObject private var noteLinkPickerController: NoteLinkPickerController
    @StateObject private var backlinkController: BacklinkController
    @State private var isImporting = false
    @State private var isExporting = false
    @State private var isShowingDictationHistory = false
    @State private var whatsNewNotes: BundledReleaseNotes?
    @State private var newFolderRequest: UInt64 = 0
    @State private var notePendingDeletion: Note?
    @State private var folderPendingDeletion: Folder?
    @State private var dontAskAgainForDeletion = false
    @State private var exportDocument: NoteFileDocument?
    @State private var exportRequest = UUID()
    @State private var exportType = NoteFileDocument.markdownContentType
    @State private var exportFilename = "Untitled.md"
    @State private var noteDrag = NoteDragState()
    @StateObject private var fluidTabDrag = FluidTabDragController()
    @StateObject private var menuWindowDrop = MenuWindowNoteDropCoordinator()
    @StateObject private var menuPanelResize = MenuPanelResizeController()
    @State private var tabColorPickerNoteID: UUID?
    @State private var activeFolderID: UUID?
    @State private var scopeProjection = NotesScopeProjection()
    @State private var bannerDismissalState = NotesPanelBannerDismissalState()
    @State private var restoreEditorFocusAfterHide = false
    @State private var searchPointerActivationPending = false
    @State private var pendingNoteLinkTarget: EditorNoteLinkTarget?
    @FocusState private var editorFocus: EditorFocus?
    private let filePicker: NoteFilePicker

    init(
      dictationRuntime: NotesDictationRuntime,
      isPinned: Bool = false,
      isEmbedded: Bool = false,
      sizing: NotesPanelSizing = .storedPreferences,
      editorCommands: EditorCommands? = nil,
      searchController: WorkspaceSearchController? = nil,
      noteLinkPickerController: NoteLinkPickerController? = nil,
      backlinkController: BacklinkController? = nil,
      filePicker: NoteFilePicker = .live
    ) {
      let searchController = searchController ?? WorkspaceSearchController()
      let noteLinkPickerController = noteLinkPickerController ?? NoteLinkPickerController()
      self.dictationRuntime = dictationRuntime
      self.isPinned = isPinned
      self.isEmbedded = isEmbedded
      self.sizing = sizing
      _editorCommands = State(initialValue: editorCommands ?? EditorCommands())
      _searchController = State(initialValue: searchController)
      _presentedPanel = State(initialValue: searchController.isPresented ? searchController.kind : nil)
      _noteLinkPickerController = StateObject(wrappedValue: noteLinkPickerController)
      _backlinkController = StateObject(wrappedValue: backlinkController ?? BacklinkController())
      self.filePicker = filePicker
      noteLinkPickerController.setPresentationGuard { !searchController.isPresented }
    }

    private var noteDropSource: NoteDropSource? {
      get { noteDrag.source }
      nonmutating set { noteDrag.source = newValue }
    }

    private var reorderDragSession: ReorderDropSession? {
      get { noteDrag.session }
      nonmutating set { noteDrag.session = newValue }
    }

    private var chromeMaterialPolicy: FleckChromeMaterialPolicy {
      FleckChromeMaterialPolicy.current(
        appearance: appState.preferences.chromeAppearance,
        reduceTransparency: reduceTransparency || appTheme.reduceTransparency,
        increasedContrast: colorSchemeContrast == .increased || appTheme.increasedContrast
      )
    }

    private var glassSurface: FleckGlassSurface? {
      resolveGlassSurface(for: chromeTheme)
    }

    private func resolveGlassSurface(for resolvedTheme: FleckThemeSnapshot) -> FleckGlassSurface? {
      guard !isEmbedded else { return nil }
      return FleckGlassSurface.resolve(
        theme: resolvedTheme,
        appearance: appState.preferences.chromeAppearance,
        material: chromeMaterialPolicy
      )
    }

    private var backgroundPhoto: NotesBackgroundPhoto? {
      let opacity = appState.preferences.notesGlassImageOpacity
      guard !isEmbedded, opacity > 0,
        !reduceTransparency, !appTheme.reduceTransparency,
        colorSchemeContrast != .increased, !appTheme.increasedContrast,
        let image = appState.notesGlassBackgroundImage
      else { return nil }
      let preferences = appState.preferences
      return NotesBackgroundPhoto(
        image: image, opacity: opacity, cornerRadius: isPinned ? 0 : 16, appearance: theme.appearance,
        blur: preferences.notesBackgroundBlur, dim: preferences.notesBackgroundDim,
        fade: preferences.notesBackgroundFade, grain: preferences.notesBackgroundGrain,
        customContrast: NotesBackgroundPhoto.CustomContrast(theme)
      )
    }

    private var solidChrome: NotesSolidChrome {
      let base = notesBaseTheme
      let custom = appState.preferences.customColors?.values(in: base.appearance).isEmpty == false
      return NotesSolidChrome(theme: custom ? theme : base, appearance: appState.preferences.chromeAppearance)
    }

    private var notesBaseTheme: FleckThemeSnapshot {
      var notesTheme = appTheme
      notesTheme.notesSolidTheme = appState.preferences.notesSolidTheme
      return notesTheme
    }

    private var chromeTheme: FleckThemeSnapshot {
      let base = notesBaseTheme
      let paint = NotesSolidPaint.resolve(family: base.notesSolidTheme?.rawValue ?? base.colorTheme.rawValue, appearance: base.appearance)
      return paint?.apply(to: base) ?? base
    }

    private var theme: FleckThemeSnapshot {
      let base = chromeTheme
      let material = resolveGlassSurface(for: base)?
        .notesTheme(base, style: appState.preferences.monochromeGlassStyle) ?? base
      return FleckCustomPalette.applying(appState.preferences.customColors, to: material)
    }

    private var usesPinnedHeaderPaint: Bool {
      isPinned && notesBaseTheme.appearance == .dark
        && notesBaseTheme.notesSolidTheme == nil && notesBaseTheme.colorTheme == .monochrome
        && appState.preferences.chromeAppearance == .solid
        && !solidChrome.hasCustomColors([.sidebar, .textPrimary, .accent])
        && backgroundPhoto == nil
    }

    private var navigationDivider: some View {
      Group {
        if backgroundPhoto != nil {
          Rectangle().fill(Color.primary.opacity(0.1)).frame(height: 1)
        } else if solidChrome.isActive || solidChrome.paint != nil {
          Rectangle().fill(solidChrome.notesNavigationDivider).frame(height: 1)
        } else {
          Divider().opacity(0.35)
        }
      }
      .accessibilityHidden(true)
    }

    var body: some View {
      let content = ZStack {
        if isPinned && glassSurface == nil && backgroundPhoto == nil {
          PinnedWritingSurface(color: theme.nsColor(.editorOpaque))
            .accessibilityHidden(true)
        }
        VStack(spacing: 0) {
          if let migrationError = appState.startupMigrationError {
            migrationFailure(migrationError)
          } else {
            if isPinned {
              pinnedNavigationChrome
            } else {
              navigationChrome
            }
            editorSurface
          }
        }
        .allowsHitTesting(!isBlockingOverlayPresented)
        .disabled(isBlockingOverlayPresented)
        .accessibilityHidden(isBlockingOverlayPresented)
      }
      .overlay {
        ZStack {
          if let folderPendingDeletion {
            FolderDeleteConfirmationOverlay(
              folder: folderPendingDeletion,
              onCancel: { self.folderPendingDeletion = nil },
              onConfirm: { confirmFolderDeletion(folderPendingDeletion) }
            )
            .transition(
              .opacity.combined(
                with: .scale(scale: reduceMotion ? 1 : 0.985)
              )
            )
          }

          if let notePendingDeletion {
            DeleteConfirmationOverlay(
              note: notePendingDeletion,
              dontAskAgain: $dontAskAgainForDeletion,
              onCancel: {
                self.notePendingDeletion = nil
                self.dontAskAgainForDeletion = false
              },
              onConfirm: { confirmDeletion(notePendingDeletion) }
            )
            .transition(
              .opacity.combined(
                with: .scale(scale: reduceMotion ? 1 : 0.985)
              )
            )
          }

          if let whatsNewNotes {
            AppWhatsNewPanelOverlay(notes: whatsNewNotes, onDone: { self.whatsNewNotes = nil })
              .transition(
                .asymmetric(insertion: reduceMotion ? .identity : .opacity.animation(motion.standard),
                  removal: .identity)
              )
          }
        }
        .animation(motion.standard, value: folderPendingDeletion?.id)
        .animation(motion.standard, value: notePendingDeletion?.id)
      }
      return notesPanelModifiers(content)
    }

    private var editorSurface: some View {
      VStack(spacing: 0) {
        if let updateController {
          AppUpdateBanner(controller: updateController)
            .padding(solidChrome.windowEdgePadding(
              horizontal: 10, after: menuPanelResizePaintInsets
            ))
        }
        if !isEmbedded {
          UsageReportsDefaultOnNotice(
            usageAnalytics: .shared,
            isSolid: solidChrome.isActive,
            canReportPresentation: menuPanelBodyIsPainted && !isBlockingOverlayPresented
              && updateController?.hasPendingWhatsNew != true,
            edgePadding: solidChrome.windowEdgePadding(
              horizontal: 11, after: menuPanelResizePaintInsets
            ),
            openSettings: { presentPersistentWindow { showSettings() } }
          )
        }
        #if !FLECK_APPLE_DICTATION_ONLY
        if let failure = dictationRuntime.captureFailure {
          let occurrence = NotesPanelBannerOccurrence.captureFailure(
            message: failure.message,
            actionPanes: failure.actions.map(\.pane)
          )
          if bannerDismissalState.isPresented(occurrence) {
            if solidChrome.isActive {
              darkSolidCaptureFailure(failure, occurrence: occurrence)
              .padding(solidChrome.windowEdgePadding(
                horizontal: 11, after: menuPanelResizePaintInsets
              ))
              .padding(.vertical, 7)
            } else {
              HStack(spacing: 8) {
                Label(failure.message, systemImage: "exclamationmark.triangle")
                  .fleckUIFont(.caption)
                Spacer()
                ForEach(failure.actions, id: \.pane) { action in
                  Button(action.title) {
                    dictationRuntime.openSystemSettings(action)
                  }
                  .accessibilityLabel(action.title)
                }
                NotesPanelBannerCloseButton(
                  label: "dictation capture failure",
                  action: { dismissBanner(occurrence) }
                )
              }
              .padding(.horizontal, 10)
              .padding(.vertical, 7)
              .foregroundStyle(theme.color(.textPrimary))
              .background(theme.color(.raised))
              .accessibilityElement(children: .contain)
              .accessibilityLabel("Dictation unavailable")
            }
          }
        }
        #endif
        if !solidChrome.isActive || !isEditorVisible {
          agentUpdateBanner
        }
        scopedEditor
          .frame(minHeight: 80)
          .layoutPriority(1)
        vocabularySuggestion
        if let error = visibleSaveError {
          if solidChrome.isActive {
            paperSaveError(error)
          } else {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
              Text("Could not save: \(error)")
                .fleckUIFont(.caption)
                .foregroundStyle(solidChrome.paint?.saveErrorInk ?? theme.color(.error))
                .frame(maxWidth: .infinity, alignment: .leading)
              if appState.canRetryPersistenceSave {
                Button {
                  appState.retryPersistenceSave()
                } label: {
                  Text("Retry").foregroundColor(solidChrome.paint?.saveRetryInk)
                }
                .buttonStyle(.link)
                .controlSize(.small)
                .accessibilityIdentifier("save-error-retry-button")
                .help("Try saving these changes again")
              }
            }
            .padding(8)
            .background(solidChrome.paint?.saveErrorSurface ?? .clear)
          }
        }
        if let error = appState.noteFileReferenceError {
          if solidChrome.isActive {
            NotesBannerNotice(icon: .system("paperclip"), message: error, isError: true)
              .padding(solidChrome.windowEdgePadding(
                horizontal: 11, bottom: 4, after: menuPanelResizePaintInsets
              ))
          } else {
            Text(error)
              .fleckUIFont(.caption)
              .foregroundStyle(theme.color(.error))
              .padding(8)
              .frame(maxWidth: .infinity, alignment: .leading)
          }
        }
      }
    }

    private var visibleSaveError: String? {
      guard !(solidChrome.isActive && isShowingTrash && appState.trashUpdateError != nil)
      else { return nil }
      return appState.saveError
    }

    @ViewBuilder
    private var vocabularySuggestion: some View {
      if let vocabularyLearning = appState.vocabularyLearning {
        VocabularySuggestionBanner(
          monitor: vocabularyLearning,
          commands: editorCommands,
          noteID: visibleSelectedNote?.id,
          revision: visibleSelectedNote?.revision ?? 0,
          blocked: blocksVocabularySuggestion,
          edgePadding: solidChrome.windowEdgePadding(
            horizontal: 11, bottom: 11, after: menuPanelResizePaintInsets
          ),
          onError: { appState.saveError = $0 }
        )
      }
    }

    /// Dictation, save errors and agent updates go before a suggestion.
    private var blocksVocabularySuggestion: Bool {
      #if FLECK_APPLE_DICTATION_ONLY
      if dictationRuntime.phase != .idle { return true }
      #else
      switch dictationRuntime.phase {
      case .idle, .saved, .failed: break
      case .arming, .listening, .finalizing, .cleaning, .routing: return true
      }
      if dictationRuntime.captureFailure != nil { return true }
      #endif
      return isShowingTrash || presentedPanel == .activity || appState.saveError != nil
        || appState.noteFileReferenceError != nil || presentedAgentBannerOccurrence != nil
    }

    #if !FLECK_APPLE_DICTATION_ONLY
    private var dictationHistoryOverlay: some View {
      ZStack {
        Color.black.opacity(0.28)
          .contentShape(Rectangle())
          .accessibilityHidden(true)

        DictationHistoryView(
          history: dictationRuntime.historyController,
          notesChrome: solidChrome,
          liveNoteIDs: Set(appState.workspace.notes.map(\.id)),
          inboxChooser: dictationRuntime.inboxChooser,
          onChooseInboxDestination: { [dictationRuntime] presentedChooser, noteID in
            Task { @MainActor in
              await dictationRuntime.chooseInboxDestination(presentedChooser, noteID: noteID)
            }
          },
          isHostedInNotes: true,
          onDone: { isShowingDictationHistory = false },
          onOpenDestination: openHistoryDestination
        )
        .environment(\.fleckThemeSnapshot, DictationHistoryPalette.resolvedTheme(
          notesBaseTheme, customColors: appState.preferences.customColors))
        .frame(maxWidth: 680, maxHeight: 490)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .shadow(radius: 20, y: 8)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
      }
      .clipShape(RoundedRectangle(cornerRadius: isPinned ? 0 : 16, style: .circular))
      .opacity(menuPanelBodyIsPainted ? 1 : 0)
      .padding(menuPanelResizePaintInsets)
    }

    private func showDictationHistory() {
      editorFocus = nil
      _ = editorCommands.textView?.window?.makeFirstResponder(nil)
      isShowingDictationHistory = true
    }

    private func restoreEditorFocusAfterDictationHistory() {
      DispatchQueue.main.async {
        guard !self.isShowingDictationHistory, !self.isBlockingOverlayPresented,
          self.isEditorVisible,
          let textView = self.editorCommands.textView,
          let window = textView.window
        else { return }
        _ = window.makeFirstResponder(textView)
      }
    }
    #endif

    private var notesQueryOverlay: some View {
      ZStack {
        if searchController.isPresented && !noteLinkPickerController.isPresented {
          notesQueryPanel
            .id(searchController.presentationID)
            .zIndex(2)
            .transition(workspaceSearchPresentationTransition)
        }
      }
    }

    private func notesPanelModifiers<Content: View>(_ content: Content) -> some View {
      let contentWithQueryOverlay = content.overlay { notesQueryOverlay }
      return contentWithQueryOverlay
      .overlay {
        if noteLinkPickerController.isPresented {
          NoteLinkPickerView(
            controller: noteLinkPickerController,
            notes: appState.workspace.notes,
            foldersByID: folderNamesByID,
            currentNoteIDs: { Set(appState.workspace.notes.map(\.id)) },
            currentSource: {
              guard let source = visibleSelectedNote else { return nil }
              return (source.id, source.revision)
            },
            onChoose: insertNoteLink
          )
          .zIndex(3)
        }
      }
      .clipped()
      .contentShape(Rectangle())
      .opacity(menuPanelBodyIsPainted ? 1 : 0)
      .padding(menuPanelResizePaintInsets)
      .frame(
        minWidth: storedPanelSize?.width,
        maxWidth: sizing == .container ? .infinity : storedPanelSize?.width,
        minHeight: storedPanelSize?.height,
        maxHeight: sizing == .container ? .infinity : storedPanelSize?.height
      )
      .background {
        if !isPinned || glassSurface != nil || backgroundPhoto != nil {
          Group {
            if let glassSurface {
              glassSurface.panel(
                style: appState.preferences.monochromeGlassStyle,
                opacity: appState.preferences.panelOpacity,
                cornerRadius: isPinned ? 0 : 16,
                customTint: theme.customColorRoles.contains(.editorOpaque) ? theme.nsColor(.editorOpaque) : nil
              )
            } else {
              switch chromeMaterialPolicy {
              case .liquidGlass:
                Rectangle()
                  .fill(.regularMaterial)
                  .opacity(appState.preferences.panelOpacity)
              case .legacyMaterial:
                Rectangle()
                  .fill(.ultraThinMaterial)
                  .opacity(appState.preferences.panelOpacity)
              case .opaque:
                Rectangle().fill(theme.color(.editorOpaque))
              }
            }
          }
          .overlay {
            if let backgroundPhoto {
              NotesBackgroundLayer(base: backgroundPhoto, preview: appState.notesBackgroundPreview)
            }
          }
          .opacity(menuPanelBodyIsPainted ? 1 : 0)
        }
      }
      .modifier(NotesWindowOutline(
        outline: solidChrome.isActive && !isPinned && menuPanelBodyIsPainted
          ? solidChrome.outline : nil,
        glass: !isPinned && menuPanelBodyIsPainted ? glassSurface : nil,
        glassStyle: appState.preferences.monochromeGlassStyle
      ))
      #if !FLECK_APPLE_DICTATION_ONLY
      .background {
        if solidChrome.isActive, isEditorVisible,
          dictationRuntime.isInputMonitoringNoticeDismissed,
          dictationRuntime.modifierMonitorState == .unauthorized
        {
          NotesModifierAttemptObserver(onPress: dictationRuntime.observeLocalModifierAttempt)
        }
      }
      #endif
      .overlay {
        if !isPinned, sizing == .storedPreferences {
          NoteDragMenuPanelResizeInstaller(
            noteDrag: noteDrag,
            controller: menuPanelResize,
            geometryStore: menuPanelGeometryStore,
            preferredSize: preferredMenuPanelSize,
            canResize: allowsMenuPanelResize,
            onCommit: saveMenuPanelSize
          )
        }
      }
      .background(
        FleckWindowTheme(
          usesOpaqueBackground: (isPinned && glassSurface == nil)
            || (sizing == .container && chromeMaterialPolicy == .opaque)
        )
        .frame(width: 0, height: 0)
      )
      .tint(theme.color(.accent))
      .foregroundStyle(theme.color(.textPrimary))
      .modifier(AppWhatsNewTrigger(controller: updateController, canPresent: !isBlockingOverlayPresented) {
        whatsNewNotes = $0
      })
      .environment(\.fleckThemeSnapshot, theme)
      .environment(\.fleckChromeAppearance, appState.preferences.chromeAppearance)
      .background(
        ShortcutMonitor(
          shortcuts: appState.preferences.shortcuts,
          windowCloseHandling: isPinned ? .closeOwningWindow : .reserved,
          action: performShortcut
        )
          .frame(width: 0, height: 0)
      )
      .background(
        WorkspaceSearchWindowReader(controller: searchController)
          .frame(width: 0, height: 0)
      )
      .background(
        NoteLinkPickerWindowReader(controller: noteLinkPickerController)
          .frame(width: 0, height: 0)
      )
      .modifier(MenuWindowDropInstallation(
        coordinator: menuWindowDrop,
        enabled: !isPinned && !isEmbedded
      ))
      .onChange(of: activeBannerOccurrences, initial: true) { _, occurrences in
        bannerDismissalState.reconcile(activeOccurrences: occurrences)
      }
      .onChange(of: appState.workspace.selectedNoteID, initial: true) { oldValue, newValue in
        if oldValue != newValue {
          #if FLECK_APPLE_DICTATION_ONLY
          Task { await dictationRuntime.cancel(for: editorCommands) }
          #endif
          pendingNoteLinkTarget?.cancel()
          pendingNoteLinkTarget = nil
          editorCommands.invalidateEditorSession()
        }
        appState.refreshSelectedNoteFileReferences()
        editorFocus = nil
        synchronizeBodyCommandGuard()
      }
      .onChange(of: isBlockingOverlayPresented, initial: true) { _, _ in
        synchronizeBodyCommandGuard()
      }
      .onChange(of: editorFocus, initial: true) { _, _ in
        synchronizeBodyCommandGuard()
      }
      #if FLECK_APPLE_DICTATION_ONLY
      .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { event in
        guard dictationRuntime.phase == .listening,
          let window = event.object as? NSWindow, window === editorCommands.textView?.window
        else { return }
        Task { await dictationRuntime.cancel(for: editorCommands) }
      }
      #endif
      .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
        appState.refreshSelectedNoteFileReferences()
      }
      #if !FLECK_APPLE_DICTATION_ONLY
      .onReceive(dictationRuntime.$captureFailure) { failure in
        guard failure == nil else { return }
        bannerDismissalState.forgetDismissedOccurrences(in: .captureFailure)
      }
      #endif
      .fileImporter(
        isPresented: $isImporting,
        allowedContentTypes: [.plainText, NoteFileDocument.markdownContentType],
        allowsMultipleSelection: true,
        onCompletion: importFiles
      )
      .fileExporter(
        isPresented: $isExporting,
        document: exportDocument,
        contentType: exportType,
        defaultFilename: exportFilename
      ) { result in
        if case .failure(let error) = result {
          appState.saveError = "Export failed: \(error.localizedDescription)"
        }
      }
      #if !FLECK_APPLE_DICTATION_ONLY
      .overlay {
        if isShowingDictationHistory {
          dictationHistoryOverlay
        }
      }
      .onChange(of: isShowingDictationHistory) { _, isShowing in
        if !isShowing { restoreEditorFocusAfterDictationHistory() }
      }
      #endif
      .onAppear { UsageAnalytics.shared.record(.notesViewed) }
      #if !FLECK_APPLE_DICTATION_ONLY
      .onAppear {
        dictationRuntime.registerEditor(editorCommands)
      }
      #endif
      .onDisappear {
        editorCommands.cancelNoteLinkFocus()
        fluidTabDrag.cancel()
        if let source = noteDropSource {
          menuWindowDrop.deactivate(sessionID: source.dragSessionID)
          noteDropSource = nil
        }
        #if FLECK_APPLE_DICTATION_ONLY
        Task { await dictationRuntime.cancel(for: editorCommands) }
        #else
        dictationRuntime.unregisterEditor(editorCommands)
        #endif
      }
      .task {
        await appState.waitUntilInitialLoad()
        guard !Task.isCancelled else { return }
        activeFolderID = appState.folderScopeForSelectedNote()
        backlinkController.refresh(liveNotes: appState.workspace.notes)
      }
      .task {
        await appState.waitUntilInitialLoad()
        guard !Task.isCancelled else { return }
        let changes = appState.$workspace.map(\.notes).removeDuplicates()
          .debounce(for: .milliseconds(120), scheduler: RunLoop.main)
        for await notes in changes.values {
          backlinkController.refresh(liveNotes: notes)
        }
      }
      .onReceive(
        searchController.$isPresented.combineLatest(searchController.$kind)
          .map { isPresented, kind in isPresented ? kind : nil }
          .removeDuplicates()
      ) { panel in
        presentedPanel = panel
      }
      .onChange(of: presentedPanel) { _, panel in
        if panel == nil {
          searchPointerActivationPending = false
        }
        if panel != nil, noteLinkPickerController.isPresented {
          dismissWorkspaceSearch()
        }
      }
      .onChange(of: noteLinkPickerController.isPresented) { _, isPresented in
        if isPresented, searchController.isPresented {
          dismissWorkspaceSearch()
        }
      }
      .onChange(of: appState.workspace.folders) { _, folders in
        guard let activeFolderID,
          !folders.contains(where: { $0.id == activeFolderID })
        else { return }
        self.activeFolderID = nil
      }
      .onChange(of: appState.selectedNoteRevealCount) { _, _ in
        activeFolderID = appState.folderScopeForSelectedNote()
      }
      #if !FLECK_APPLE_DICTATION_ONLY
      .onChange(of: appState.historyNoteRevealCount) { _, _ in
        activeFolderID = appState.folderScopeForSelectedNote()
        if isShowingDictationHistory { isShowingDictationHistory = false }
        if noteLinkPickerController.isPresented { noteLinkPickerController.dismiss() }
        dismissWorkspaceSearch()
      }
      #endif
      .onChange(of: appState.workspace.selectedNoteID) { oldID, newID in
        guard isShowingTrash, oldID != newID else { return }
        if let newID {
          activeFolderID = appState.folderID(for: newID)
        } else {
          activeFolderID = nil
        }
      }
    }

    private var pinnedNavigationChrome: some View {
      navigationChrome.modifier(PinnedNavigationChromeSurface(
        showsSeparateSurface: glassSurface == nil && backgroundPhoto == nil
      ))
    }

    private var navigationChrome: some View {
      VStack(spacing: 0) {
        header
        folderNavigator
        tabStrip
        navigationDivider
      }
    }

    #if !FLECK_APPLE_DICTATION_ONLY
    private var modifierShortcutPresentation: DictationModifierSettingsPresentation {
      dictationRuntime.modifierShortcutPresentation
    }

    private var paperModifierShortcutRecovery: some View {
      let presentation = modifierShortcutPresentation
      let actions = presentation.recoveryButtonTitle.map {
        [NotesBannerNotice.Action(title: $0, perform: performShortcutRecovery)]
      } ?? []
      return NotesBannerNotice(
        icon: .system("keyboard"),
        message: presentation.statusCopy,
        detail: presentation.detailCopy,
        actions: actions,
        onDismiss: presentation.recoveryAction == .enableInputMonitoring
          ? .init(title: "Dismiss Input Monitoring notice",
                  perform: dictationRuntime.dismissInputMonitoringNotice)
          : nil
      )
      .accessibilityLabel(presentation.capsuleAccessibilityLabel)
      .padding(solidChrome.windowEdgePadding(horizontal: 11, after: menuPanelResizePaintInsets))
      .padding(.vertical, 7)
    }

    private func performShortcutRecovery() {
      Task { @MainActor in
        await dictationRuntime.performModifierShortcutRecovery {
          dictationRuntime.openSystemSettings($0)
        }
      }
    }

    private var activeBannerOccurrences: Set<NotesPanelBannerOccurrence> {
      let captureFailure = dictationRuntime.captureFailure.map {
        NotesPanelBannerOccurrence.captureFailure(
          message: $0.message,
          actionPanes: $0.actions.map(\.pane)
        )
      }
      return NotesPanelBannerPolicy.activeOccurrences(
        captureFailure: captureFailure,
        routineRecoveryAction: dictationRuntime.recoveryAction,
        agentChange: agentBannerOccurrence
      )
    }
    #else
    private var activeBannerOccurrences: Set<NotesPanelBannerOccurrence> {
      Set([agentBannerOccurrence].compactMap { $0 })
    }
    #endif

    private var agentBannerOccurrence: NotesPanelBannerOccurrence? {
      appState.agentBannerPresentation.map {
        .agentChange(changeID: $0.feedback.changeID, count: $0.count)
      }
    }

    private var presentedAgentBannerOccurrence: NotesPanelBannerOccurrence? {
      guard let occurrence = agentBannerOccurrence,
        bannerDismissalState.isPresented(occurrence)
      else { return nil }
      return occurrence
    }

    private func dismissBanner(_ occurrence: NotesPanelBannerOccurrence) {
      withTransaction(Transaction(animation: nil)) {
        bannerDismissalState.dismiss(occurrence)
      }
    }

    #if !FLECK_APPLE_DICTATION_ONLY
    @ViewBuilder
    private func darkSolidCaptureFailure(
      _ failure: DictationCaptureFailurePresentation, occurrence: NotesPanelBannerOccurrence
    ) -> some View {
      if failure.actions.count == 2,
        let microphone = failure.actions.first(where: { $0.pane == .microphone }),
        let speech = failure.actions.first(where: { $0.pane == .speechRecognition })
      {
        NotesDictationPermissionsBanner(
          openMicrophone: { dictationRuntime.openSystemSettings(microphone) },
          openSpeechRecognition: { dictationRuntime.openSystemSettings(speech) },
          dismiss: { dismissBanner(occurrence) }
        )
      } else {
        NotesBannerNotice(
          icon: .system(captureFailureIcon(failure)),
          message: failure.message,
          actions: failure.actions.map { action in
            .init(title: action.title) { dictationRuntime.openSystemSettings(action) }
          },
          onDismiss: .init(title: "Dismiss dictation capture failure") {
            dismissBanner(occurrence)
          }
        )
        .accessibilityLabel("Dictation unavailable")
      }
    }

    private func captureFailureIcon(_ failure: DictationCaptureFailurePresentation) -> String {
      switch failure.actions.first?.pane {
      case .microphone: "mic"
      case .speechRecognition: "text.bubble"
      case .inputMonitoring, nil: "exclamationmark.triangle"
      }
    }
    #endif

    private func paperSaveError(_ message: String) -> some View {
      let canRetry = appState.canRetryPersistenceSave
      return NotesBannerNotice(
        icon: canRetry ? .save : .system(appState.saveErrorIsUnavailableNoteLink ? "link" : "exclamationmark.triangle"),
        message: "Could not save: \(message)",
        isError: true,
        actions: canRetry ? [
          .init(title: "Retry", identifier: "save-error-retry-button", help: "Try saving these changes again") {
            appState.retryPersistenceSave()
          }
        ] : []
      )
      .padding(solidChrome.windowEdgePadding(
        horizontal: 11, bottom: 4, after: menuPanelResizePaintInsets
      ))
    }

    @ViewBuilder
    private var agentUpdateBanner: some View {
      if let banner = appState.agentBannerPresentation {
        if let occurrence = presentedAgentBannerOccurrence {
          AgentChangeBanner(
            presentation: banner,
            motion: motion,
            usesDarkSolidNotesChrome: solidChrome.isActive,
            onUndo: { Task { await appState.undoLatestAgentChange() } },
            onDoNotShowAgain: {
              appState.updatePreferences { $0.showAgentUpdateBanners = false }
            },
            onDismiss: { dismissBanner(occurrence) }
          )
        }
      }
    }

    private func migrationFailure(
      _ error: FleckProductMigrationError
    ) -> some View {
      VStack(spacing: 12) {
        Image(systemName: "externaldrive.badge.exclamationmark")
          .font(.system(size: 28))
          .foregroundStyle(theme.color(.error))
        Text("Fleck needs your help")
          .fleckUIFont(.headline)
        Text(
          "Fleck found both legacy and current note data. Nothing was changed. "
            + "Close Fleck and resolve the two Application Support folders "
            + "before reopening it."
        )
        .fleckUIFont(.callout)
        .multilineTextAlignment(.center)
        .foregroundStyle(theme.color(.textSecondary))
        Text(String(describing: error))
          .font(.caption2.monospaced())
          .foregroundStyle(theme.color(.caption))
          .textSelection(.enabled)
      }
      .padding(24)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .accessibilityElement(children: .combine)
      .accessibilityLabel("Fleck data migration requires attention")
    }

    private var toolbarHeight: CGFloat {
      isPinned || solidChrome.isActive ? 40 : 50
    }

    private var header: some View {
      let backlinkEntries = backlinkController.incoming(to: appState.workspace.selectedNoteID)
      let usesPinnedHeaderPaint = self.usesPinnedHeaderPaint
      return HStack(spacing: 4) {
        if isPinned {
          HStack(spacing: 18) {
            Color.clear.frame(width: 59, height: 13)
            if case .image(let mark) = FleckMark.load(template: true) {
              Image(nsImage: mark)
                .resizable()
                .frame(width: 18, height: 18)
                .foregroundStyle(usesPinnedHeaderPaint ? PinnedNotesHeaderPaint.brightInk : theme.color(.textPrimary))
            }
          }
          .accessibilityHidden(true)
        } else if solidChrome.isActive {
          if case .image(let mark) = FleckMark.load(template: true) {
            Image(nsImage: mark)
              .frame(width: 18, height: 18)
              .accessibilityHidden(true)
          }
        } else {
          AgentActivityIndicator(presentation: appState.agentActivityIndicator) {
            presentPanel(.activity)
          }
        }
        Spacer()
        SaveFeedbackView(
          presentation: appState.saveFeedback,
          motion: motion,
          usesDarkSolidNotesChrome: solidChrome.isActive,
          paint: solidChrome.paint
        )
        .padding(.trailing, solidChrome.isActive ? 5 : 0)
        .padding(.bottom, solidChrome.isActive ? 2 : 0)
        if solidChrome.isActive {
          agentActivityInboxButton
        }
        Button {
          presentPanel(.backlinks)
        } label: {
          notesHeaderIcon(systemName: "link", paperGlyph: .backlinks)
            .frame(width: 28, height: 28)
        }
        .accessibilityIdentifier("backlinks-toolbar-button")
        .accessibilityLabel("Backlinks")
        .accessibilityValue(
          backlinkEntries.count == 1
            ? "1 backlink"
            : "\(backlinkEntries.count) backlinks"
        )
        .accessibilityHint("Show notes linking here")
        .help("Backlinks")
        Button {
          let pointerActivation = searchPointerActivationPending
          searchPointerActivationPending = false
          guard !pointerActivation else { return }
          Task { @MainActor in
            await Task.yield()
            guard !searchController.isPresented else { return }
            presentPanel(.search, activation: .keyboard)
          }
        } label: {
          notesHeaderIcon(systemName: "magnifyingglass", paperGlyph: .search)
            .frame(width: 28, height: 28)
            .accessibilityHidden(true)
        }
        .keyboardShortcut("f", modifiers: .command)
        .accessibilityLabel("Search notes")
        .accessibilityHint("Search note titles and bodies")
        .help("Search notes (⌘F)")
        .simultaneousGesture(
          TapGesture().onEnded {
            guard !noteLinkPickerController.isPresented else { return }
            searchPointerActivationPending = true
            presentPanel(.search)
          }
        )
        Button {
          appState.addNote(inFolderID: activeFolderID)
        } label: {
          notesHeaderIcon(systemName: "plus", paperGlyph: .plus)
            .frame(width: 28, height: 28)
        }
        .keyboardShortcut("t", modifiers: .command)
        .accessibilityLabel("New note")
        .help("New note")

        if isPinned && solidChrome.isActive {
          Button {
            if pinnedNotesSceneActions != nil {
              _ = pinnedNotesSession?.closeRestoredWindow()
            } else {
              dismissWindow(id: "pinned-notes")
            }
          } label: {
            pinnedPinIcon
              .frame(width: 28, height: 28)
          }
          .accessibilityLabel("Unpin Notes window")
          .accessibilityValue("Pinned")
          .help("Unpin and close this window")
        } else if isPinned {
          pinnedPinIcon
            .frame(width: 28, height: 28)
            .accessibilityHidden(false)
            .accessibilityLabel("Pinned")
            .help("This window stays open until you close it")
        } else {
          Button {
            presentPersistentWindow {
              if pinnedNotesSession?.revealRestoredWindow() != true {
                openWindow(id: "pinned-notes")
              }
            }
          } label: {
            notesHeaderIcon(systemName: "pin", paperGlyph: .pin)
              .frame(width: 28, height: 28)
          }
          .accessibilityLabel("Pin notes on screen")
          .help("Pin notes on screen")
        }

        Button {
          if reduceMotion {
            appState.updatePreferences { $0.showFormattingBar.toggle() }
          } else {
            withAnimation(motion.quick) {
              appState.updatePreferences { $0.showFormattingBar.toggle() }
            }
          }
        } label: {
          notesHeaderIcon(systemName: "chevron.up", paperGlyph: .chevron)
            .frame(width: 28, height: 28)
            .rotationEffect(
              .degrees(appState.preferences.showFormattingBar ? 0 : 180)
            )
            .animation(
              reduceMotion ? nil : motion.quick,
              value: appState.preferences.showFormattingBar
            )
        }
        .accessibilityLabel(
          appState.preferences.showFormattingBar
            ? "Hide Editor toolbar"
            : "Show Editor toolbar"
        )
        .help(
          appState.preferences.showFormattingBar
            ? "Hide Editor toolbar"
            : "Show Editor toolbar"
        )

        notesOptionsMenu

        Button {
          presentPersistentWindow {
            showSettings()
          }
        } label: {
          notesHeaderIcon(systemName: "slider.horizontal.3", paperGlyph: .sliders)
            .frame(width: 28, height: 28)
        }
        .accessibilityLabel("Customize")
        .help("Customize")
      }
      .buttonStyle(FleckQuietButtonStyle(cornerRadius: isPinned ? 5 : 6, usesPinnedHeaderPaint: usesPinnedHeaderPaint))
      .focusEffectDisabled(!solidChrome.isActive)
      .padding(.leading, isPinned ? 12 : solidChrome.isActive ? 15 : 14)
      .padding(.trailing, isPinned ? 16 : solidChrome.isActive ? 15 : 14)
      .padding(.top, isPinned ? 0 : solidChrome.isActive ? 7 : 11)
      .padding(.bottom, isPinned ? 0 : solidChrome.isActive ? 5 : 11)
      .frame(height: toolbarHeight)
      .background {
        if isPinned { PinnedNotesNativeControls().accessibilityHidden(true) }
      }
    }

    private func notesHeaderIcon(systemName: String, paperGlyph: NotesPaperIcon.Glyph) -> some View {
      NotesPaperIcon(glyph: paperGlyph)
        .environment(\.usesPinnedNotesHeaderPaint, usesPinnedHeaderPaint)
    }

    private var pinnedPinIcon: some View {
      Image(systemName: "pin.fill")
        .foregroundStyle(theme.color(.accent))
    }

    private var folderNavigator: some View {
      FolderNavigator(
        appState: appState,
        folders: appState.workspace.folders,
        noteCounts: scopeProjection.counts(for: appState.workspace.notes),
        trashCount: appState.trashedNotes.count,
        isTrashOpen: isShowingTrash,
        isUnfiledCompact: appState.preferences.isUnfiledCompact,
        chromeAppearance: appState.preferences.chromeAppearance,
        glassCountInk: glassSurface?.lightSmokeInk(.caption, theme: theme,
          style: appState.preferences.monochromeGlassStyle),
        noteDrag: noteDrag,
        menuWindowDrop: isPinned || isEmbedded ? nil : menuWindowDrop,
        usesDirectNoteDrop: isPinned || isEmbedded || sizing == .storedPreferences,
        activeFolderID: activeFolderID,
        onSelect: selectFolder,
        onDelete: { folderPendingDeletion = $0 },
        onOpenTrash: { presentPanel(.trash) },
        newFolderRequest: newFolderRequest
      )
      .equatable()
    }

    private func selectFolder(_ folderID: UUID?) {
      guard folderID == nil || appState.workspace.folders.contains(where: { $0.id == folderID })
      else { return }
      activeFolderID = folderID
      let visible = scopeProjection.notes(in: folderID, from: appState.workspace.notes)
      guard !visible.contains(where: { $0.id == appState.workspace.selectedNoteID }),
        let first = visible.first
      else { return }
      _ = activateNoteAndScope(first.id, countsAsOpen: false)
    }

    private func activateNoteAndScope(_ noteID: UUID, countsAsOpen: Bool = true) -> Bool {
      guard appState.workspace.notes.contains(where: { $0.id == noteID }) else {
        return false
      }
      activeFolderID = appState.folderID(for: noteID)
      if appState.workspace.selectedNoteID != noteID {
        appState.select(noteID, countsAsOpen: countsAsOpen)
      }
      return true
    }

    private func deleteFolder(_ folderID: UUID) {
      let currentFolderID = activeFolderID
      if currentFolderID == folderID {
        activeFolderID = nil
      }
      do {
        try appState.deleteFolder(id: folderID, activeFolderID: currentFolderID)
        appState.folderActionSucceeded(folderID: folderID)
      } catch {
        if currentFolderID == folderID {
          activeFolderID = folderID
        }
        appState.folderActionFailed(
          "Could not update folder: \(String(describing: error))",
          folderID: folderID
        )
      }
    }

    private func confirmFolderDeletion(_ folder: Folder) {
      folderPendingDeletion = nil
      deleteFolder(folder.id)
    }

    private struct TabSlot: Identifiable {
      let note: Note
      let shared: Bool
      let width: CGFloat
      let title: String
      let fittedTitle: String
      var id: UUID { note.id }
    }

    private var tabStrip: some View {
      let notes = visibleNotes
      let selectedID = appState.workspace.selectedNoteID
      let selectedIndex = notes.firstIndex { $0.id == selectedID }
      let tabTheme = theme
      let sharedNoteIDs = appState.sharedNoteIDsWithActiveProfiles
      let selectedColor = selectedIndex.map { index in
        Color(nsColor: selectedTabCapsuleFill(for: notes[index]))
      }
      return FluidTabStripHost(
        controller: fluidTabDrag, selectedID: selectedID, selectedColor: selectedColor,
        hoverColor: Color.primary.opacity(tabTheme.increasedContrast ? 0.18 : 0.08),
        reduceMotion: reduceMotion, capsuleOutset: 0
      ) {
        GeometryReader { proxy in
          let medium = tabFont.textMeasurer(size: 13, weight: .medium)
          let regular = tabFont.textMeasurer(size: 13, weight: .regular)
          var titles: [Int: String] = [:]
          let layout = NoteTabCompression.layout(
            count: notes.count, selectedIndex: selectedIndex, availableWidth: proxy.size.width
          ) { index in
            let note = notes[index]
            let title = note.displayTitle
            titles[index] = title
            return NoteTabCompression.intrinsicWidth(
              titleWidth: regular.metrics(title).width, pinned: note.isPinned)
          }
          let overflowing = layout.hiddenCount > 0
          let inset = min(NoteTabCompression.horizontalInset,
            max(0, (proxy.size.width - NoteTabCompression.overflowWidth - NoteTabCompression.spacing) / 2))
          let triggerReserve = overflowing ? NoteTabCompression.overflowWidth + NoteTabCompression.spacing : 0
          let rowWidth = max(0, proxy.size.width - inset * 2 - triggerReserve)
          let slots = zip(layout.visibleRange, layout.widths).map { index, width in
            let note = notes[index]
            let title = titles[index] ?? note.displayTitle
            let titleWidth = NoteTabCompression.titleWidth(tabWidth: width, pinned: note.isPinned)
            let measurer = index == selectedIndex ? medium : regular
            return TabSlot(note: note, shared: sharedNoteIDs.contains(note.id), width: width, title: title,
              fittedTitle: measurer.tailTruncated(title, to: titleWidth))
          }
          HStack(spacing: NoteTabCompression.spacing) {
            HStack(spacing: NoteTabCompression.spacing) {
              ForEach(slots) { slot in
                noteTab(slot, selected: slot.id == selectedID,
                  visibleRange: layout.visibleRange, notesCount: notes.count, theme: tabTheme)
                  .frame(width: slot.width, height: NoteTabCompression.tabHeight)
              }
            }
            .frame(width: rowWidth, height: NoteTabCompression.stripHeight, alignment: .leading)
            .background { NoteTabDropRegion().allowsHitTesting(false).accessibilityHidden(true) }

            if overflowing, proxy.size.width >= NoteTabCompression.overflowWidth {
              NoteTabOverflowButton(
                hiddenCount: layout.hiddenCount, theme: tabTheme, notes: notes,
                visibleRange: layout.visibleRange, selectedID: selectedID,
                select: { _ = activateNoteAndScope($0) }
              )
            }
          }
          .padding(.horizontal, inset)
        }
      }
      .frame(height: NoteTabCompression.stripHeight)
    }

    private func noteTab(
      _ slot: TabSlot, selected: Bool,
      visibleRange: Range<Int>, notesCount: Int, theme: FleckThemeSnapshot
    ) -> some View {
      let capsule = Capsule()
      let note = slot.note
      let title = slot.title
      let shared = slot.shared
      return Button {
        _ = activateNoteAndScope(note.id)
      } label: {
        HStack(spacing: NoteTabCompression.accessorySpacing) {
          if note.isPinned {
            Image(systemName: "pin.fill")
              .font(.caption2)
          }
          Text(slot.fittedTitle)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
        }
        .foregroundStyle(selected ? selectedTabLabelInk(for: note) : theme.color(.textPrimary))
        .font(tabFont.font(size: 13, weight: selected ? .medium : .regular))
        .padding(.horizontal, NoteTabCompression.labelInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: NoteTabCompression.tabHeight)
        .clipped()
        .contentShape(capsule)
        .background {
          if !selected, note.tabColorHex != nil {
            capsule.fill(tabColor(for: note, opacity: 0.10))
          }
        }
      }
      .buttonStyle(.plain)
      .accessibilityLabel(title)
      .accessibilityAddTraits(selected ? .isSelected : [])
      .accessibilityValue(shared ? AgentSharingPresentation.sharedBadgeAccessibilityLabel : "")
      .help(title)
      .accessibilityIdentifier("note-tab-\(note.id.uuidString)")
      .modifier(ReorderDragSource(begin: { [fluidTabDrag] in
        let scopedNotes = { appState.visibleNotes(in: note.folderID) }
        let displayedNotes = { scopedNotes().dropFirst(visibleRange.lowerBound).prefix(visibleRange.count) }
        let displayed = displayedNotes()
        let interaction = ReorderInteraction(sourceID: note.id, originalIDs: displayed.map(\.id),
          pinnedIDs: Set(displayed.lazy.filter(\.isPinned).map(\.id)))
        let source = NoteDropSource(
          noteID: note.id,
          sourceFolderID: note.folderID,
          dragSessionID: interaction.sessionID
        )
        let session = ReorderDropSession(source: source, onNoteTransferStaged: { [weak fluidTabDrag] in
          fluidTabDrag?.finishFolderTransferPreview(sessionID: source.dragSessionID)
        })
        reorderDragSession?.cancel()
        reorderDragSession = session
        noteDropSource = source
        fluidTabDrag.prepare(interaction: interaction, session: session,
          currentIDs: { displayedNotes().map(\.id) },
          currentPins: { Set(displayedNotes().lazy.filter(\.isPinned).map(\.id)) },
          workspaceGeneration: { appState.persistenceGeneration },
          canSettleInFrozenSlot: {
            let current = scopedNotes()
            guard current.count == notesCount else { return false }
            let selected = current.firstIndex { $0.id == appState.workspace.selectedNoteID }
            return NoteTabCompression.centeredRange(
              count: current.count, selectedIndex: selected, visibleCount: visibleRange.count
            ) == visibleRange
          },
          move: { id, destination in
            guard let localDestination = TabDragReorder.partitionLocalDestination(
              draggedID: id, absoluteDestination: destination + visibleRange.lowerBound,
              visibleNotes: scopedNotes()) else { return }
            _ = appState.moveNote(id, inFolderID: note.folderID, toVisibleIndex: localDestination)
          }, finish: { if noteDropSource == source { noteDropSource = nil } },
          spacing: NoteTabCompression.spacing)
        if !isPinned && !isEmbedded {
          menuWindowDrop.activate(
            source: source,
            session: session,
            tabController: fluidTabDrag
          )
        }
        return (FolderDragPayload.noteProvider(source: source),
          FolderDragPayload.notePasteboardItem(source: source), { operation in
          session.end(operation: operation)
          fluidTabDrag.ended(sessionID: session.id, operation: operation)
          if !isPinned && !isEmbedded { menuWindowDrop.deactivate(sessionID: session.id) }
          if noteDropSource == source { noteDropSource = nil }
        })
      }, began: { point in fluidTabDrag.began(at: point) }, moved: { point in fluidTabDrag.moved(to: point) },
        activate: { _ = activateNoteAndScope(note.id) }, noteID: note.id,
        tabLabel: NoteTabLabelState(title: title, fittedTitle: slot.fittedTitle, color: note.tabColorHex, selected: selected,
          pinned: note.isPinned, shared: shared, theme: theme, font: tabFont, reduceMotion: reduceMotion)))
      .contextMenu {
        Button(
          note.isPinned ? "Unpin" : "Pin", systemImage: note.isPinned ? "pin.slash" : "pin"
        ) {
          guard isNoteVisible(note.id) else { return }
          appState.togglePinned(note.id)
        }
        Button("Move Left", systemImage: "arrow.left") {
          move(note, offset: -1)
        }
        Button("Move Right", systemImage: "arrow.right") {
          move(note, offset: 1)
        }
        let moveToFolder: (UUID?) -> Void = { destinationFolderID in
          guard isNoteVisible(note.id),
            let currentNote = appState.workspace.notes.first(where: { $0.id == note.id })
          else { return }
          _ = appState.moveNote(
            note.id,
            fromFolderID: currentNote.folderID,
            toFolderID: destinationFolderID,
            activeFolderID: activeFolderID
          )
        }
        Menu("Move to Folder", systemImage: "folder") {
          Button {
            moveToFolder(nil)
          } label: {
            HStack {
              Text("Unfiled")
              if note.folderID == nil {
                Spacer()
                Image(systemName: "checkmark")
              }
            }
          }
          .disabled(note.folderID == nil)
          ForEach(appState.workspace.folders, id: \.id) { folder in
            Button {
              moveToFolder(folder.id)
            } label: {
              HStack {
                Text(folder.name)
                if note.folderID == folder.id {
                  Spacer()
                  Image(systemName: "checkmark")
                }
              }
            }
            .disabled(note.folderID == folder.id)
          }
        }
        Button("Tab Color...", systemImage: "paintpalette") {
          guard isNoteVisible(note.id) else { return }
          tabColorPickerNoteID = note.id
        }
        .accessibilityValue(tabColorAccessibilityValue(for: note.tabColorHex))
        Divider()
        Button("Move to Trash", systemImage: "trash", role: .destructive) {
          requestDeletion(note)
        }
      }
      .notesAnchoredPanel(
        isPresented: Binding(
          get: { tabColorPickerNoteID == note.id },
          set: { if !$0 { tabColorPickerNoteID = nil } }
        ),
        chrome: solidChrome,
        theme: theme,
        nativeEdge: .bottom
      ) {
        tabColorPicker(noteID: note.id)
      }
    }

    private var motion: AppMotion {
      AppMotion(reduceMotion: reduceMotion)
    }

    private var workspaceSearchPresentationTransition: AnyTransition {
      switch searchController.presentationKind {
      case .inline:
        return .opacity.combined(
          with: .scale(scale: 0.98, anchor: .topTrailing)
        )
      case .crossfade:
        return .opacity
      case .instant:
        return .identity
      }
    }

    private func presentPanel(
      _ kind: NotesPanelKind, activation: WorkspaceSearchActivation = .pointer
    ) {
      guard !noteLinkPickerController.isPresented else { return }
      let presentation = WorkspaceSearchPresentationKind.resolve(
        activation: activation,
        reduceMotion: reduceMotion
      )
      withAnimation(
        motion.presentationAnimation(for: presentation.interactionSource)
      ) {
        searchController.present(
          for: appState.workspace.selectedNoteID,
          presentation: presentation,
          kind: kind
        )
      }
    }

    private func dismissWorkspaceSearch() {
      guard searchController.isPresented else { return }
      // Opening a result has already changed the note in this event. A second animation
      // transaction for the dismissal leaves the panel on screen.
      guard !searchController.hasActivatedCurrentPresentation else {
        searchController.dismiss()
        return
      }
      withAnimation(
        searchController.presentationKind.usesAnimatedDismissal ? motion.quick : nil
      ) {
        searchController.dismiss()
      }
    }

    private func activateWorkspaceSearchResult(_ noteID: UUID) {
      guard activateNoteAndScope(noteID) else { return }
      let result = searchController.results.first { $0.noteID == noteID }
      let query = searchController.query
      searchController.setActivationFocusRestore {
        self.revealWorkspaceSearchMatch(result, query: query, noteID: noteID)
      }
    }

    private func revealWorkspaceSearchMatch(
      _ result: WorkspaceSearchResult?,
      query: String,
      noteID: UUID
    ) -> Bool {
      guard let note = visibleSelectedNote, note.id == noteID,
        let textView = editorCommands.textView,
        let window = textView.window,
        let contentView = window.contentView,
        textView.isDescendant(of: contentView)
      else { return false }
      if let range = result?.bodyMatchRange(in: note.body, query: query) {
        guard editorCommands.isShowingNoteBody(note.body) else { return false }
        editorCommands.revealNoteBodyRange(range, noteBody: note.body)
      }
      if window.firstResponder === textView { return true }
      _ = window.makeFirstResponder(textView)
      return window.firstResponder === textView
    }

    @ViewBuilder
    private var notesQueryPanel: some View {
      let presentationID = searchController.presentationID
      switch searchController.kind {
      case .search:
        WorkspaceSearchView(
          controller: searchController,
          notes: appState.workspace.notes,
          folders: appState.workspace.folders,
          shortcuts: appState.preferences.shortcuts,
          presentationID: presentationID,
          currentNoteIDs: {
            Set(appState.workspace.notes.map(\.id))
          },
          onActivate: activateWorkspaceSearchResult,
          onCommand: runWorkspaceSearchCommand,
          onDismiss: dismissWorkspaceSearch
        )
      case .backlinks:
        BacklinksView(
          controller: searchController,
          noteTitle: appState.workspace.notes
            .first { $0.id == appState.workspace.selectedNoteID }?.displayTitle ?? "this note",
          entries: backlinkController.incoming(to: appState.workspace.selectedNoteID),
          foldersByID: folderNamesByID,
          presentationID: presentationID,
          onOpen: openNoteLink,
          onDismiss: dismissWorkspaceSearch
        )
      case .activity:
        ActivityPanelView(
          controller: searchController,
          presentationID: presentationID,
          onOpenNote: { activateNoteAndScope($0) },
          onDismiss: dismissWorkspaceSearch
        )
        .environmentObject(appState)
      case .trash:
        TrashPanelOverlay(controller: searchController, onDone: dismissWorkspaceSearch)
          .environmentObject(appState)
      }
    }

    private func runWorkspaceSearchCommand(_ command: WorkspaceSearchCommand) -> UUID? {
      switch command {
      case .newNote(let title):
        let noteID = appState.addNote(inFolderID: activeFolderID)
        if let title {
          appState.updateSelected(title: title)
        }
        return noteID
      case .newFolder:
        Task { @MainActor in
          await Task.yield()
          newFolderRequest &+= 1
        }
        return nil
      case .openSettings:
        presentPersistentWindow { showSettings() }
        return nil
      case .openFolder(let folderID):
        selectFolder(folderID)
        return appState.workspace.selectedNoteID
      }
    }

    private func tabColor(for note: Note, opacity: Double) -> Color {
      guard let hex = note.tabColorHex else {
        return theme.color(.accent).opacity(opacity)
      }
      let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
      guard cleaned.count == 6, UInt64(cleaned, radix: 16) != nil else {
        return theme.color(.accent).opacity(opacity)
      }
      return (Color(hex: hex) ?? theme.color(.accent)).opacity(opacity)
    }

    private func selectedTabLabelInk(for note: Note) -> Color {
      if (solidChrome.isActive || solidChrome.paint != nil), note.tabColorHex == nil {
        return theme.color(theme.customColorRoles.contains(.selectionText) ? .selectionText : .textPrimary)
      }
      return Color(
        nsColor: NoteTabInk.selectedLabelColor(
          tabColor: NSColor(hex: note.tabColorHex) ?? theme.nsColor(.accent),
          surfaceColor: theme.nsColor(.window)
        )
      )
    }

    private func selectedTabCapsuleFill(for note: Note) -> NSColor {
      if (solidChrome.isActive || solidChrome.paint != nil), note.tabColorHex == nil {
        return theme.nsColor(.selectionFill)
      }
      return NoteTabInk.selectedCapsuleFill(
        tabColor: NSColor(hex: note.tabColorHex) ?? theme.nsColor(.accent),
        surfaceColor: theme.nsColor(.window)
      )
    }

    @ViewBuilder
    private func tabColorPicker(noteID: UUID) -> some View {
      if let note = appState.workspace.notes.first(where: { $0.id == noteID }) {
        FleckColorPicker(
          currentHex: note.tabColorHex,
          currentLabel: tabColorAccessibilityValue(for: note.tabColorHex),
          resetTitle: "None",
          onCommit: { hex in commitTabColor(hex, for: noteID) },
          onCancel: { tabColorPickerNoteID = nil }
        )
      } else {
        EmptyView()
      }
    }

    private func commitTabColor(_ hex: String?, for noteID: UUID) {
      guard isNoteVisible(noteID), activateNoteAndScope(noteID, countsAsOpen: false) else {
        tabColorPickerNoteID = nil
        return
      }
      appState.setSelectedTabColor(hex)
      tabColorPickerNoteID = nil
    }

    private func tabColorAccessibilityValue(for hex: String?) -> String {
      guard let hex else { return "None" }
      return FleckPaletteOption.paletteName(for: NSColor(hex: hex)) ?? "Custom"
    }

    private func performShortcut(_ action: Shortcut.Action) {
      guard !isBlockingOverlayPresented else { return }
      switch action {
      case .togglePanel:
        NSApp.keyWindow?.orderOut(nil)
      case .newNote:
        appState.addNote(inFolderID: activeFolderID)
      case .closeNote:
        if let note = visibleSelectedNote {
          requestDeletion(note)
        }
      case .nextNote:
        appState.selectAdjacentNote(forward: true, inFolderID: activeFolderID)
      case .previousNote:
        appState.selectAdjacentNote(forward: false, inFolderID: activeFolderID)
      }
    }

    private func requestDeletion(_ note: Note) {
      guard isNoteVisible(note.id) else { return }
      if appState.preferences.confirmBeforeMovingNotesToTrash {
        dontAskAgainForDeletion = false
        notePendingDeletion = note
      } else {
        appState.moveToTrash(note.id, activeFolderID: activeFolderID)
      }
    }

    private func confirmDeletion(_ note: Note) {
      guard isNoteVisible(note.id) else {
        notePendingDeletion = nil
        dontAskAgainForDeletion = false
        return
      }
      let shouldSuppressConfirmation = dontAskAgainForDeletion
      _ = appState.moveToTrash(
        note.id,
        activeFolderID: activeFolderID,
        suppressConfirmation: shouldSuppressConfirmation
      )
      notePendingDeletion = nil
      dontAskAgainForDeletion = false
    }

    private func openHistoryDestination(_ noteID: UUID) {
      if activateNoteAndScope(noteID) {
        isShowingDictationHistory = false
      }
    }

    private func showSettings() {
      (pinnedNotesSceneActions?.openSettings ?? openSettings)()
    }

    private func presentPersistentWindow(_ present: () -> Void) {
      NSApp.activate()
      present()
      DispatchQueue.main.async {
        NSApp.activate()
      }
    }

    private func move(_ note: Note, offset: Int) {
      guard isNoteVisible(note.id) else { return }
      guard let index = visibleNotes.firstIndex(where: { $0.id == note.id }) else {
        return
      }
      guard let localDestination = TabDragReorder.partitionLocalDestination(
        draggedID: note.id,
        absoluteDestination: index + offset,
        visibleNotes: visibleNotes
      ) else { return }
      _ = appState.moveNote(
        note.id,
        inFolderID: activeFolderID,
        toVisibleIndex: localDestination
      )
    }

    private var notesOptionsMenu: some View {
      let actions = notesOptionsActions
      let noteID = visibleSelectedNote?.id
      return Menu {
        ForEach(actions.indices, id: \.self) { index in
          if let action = actions[index] {
            Button {
              guard visibleSelectedNote?.id == noteID else { return }
              action.perform()
            } label: {
              if let symbol = action.symbol {
                Label(action.title, systemImage: symbol)
              } else {
                Text(action.title)
              }
            }
            .disabled(!action.isEnabled)
          } else {
            Divider()
          }
        }
      } label: {
        notesHeaderIcon(systemName: "ellipsis.circle", paperGlyph: .options)
          .frame(width: 28, height: 28)
          .modifier(PinnedNotesHeaderHover(active: usesPinnedHeaderPaint))
          .fleckHoverFill(in: RoundedRectangle(cornerRadius: isPinned ? 5 : 6),
            isAllowed: solidChrome.isActive && !usesPinnedHeaderPaint)
      }
      .menuStyle(.button)
      .menuIndicator(.hidden)
      .accessibilityLabel("Options")
      .help("Options")
    }

    private var notesOptionsActions: [NotesMenuAction?] {
      var actions: [NotesMenuAction?] = []
      if let note = visibleSelectedNote {
        actions += [
          NotesMenuAction(
            title: "Add File Shortcut…", symbol: "paperclip",
            isEnabled: appState.canAddFileReference(noteID: note.id)
          ) { chooseFile(for: note.id) },
          nil,
        ]
      }
      actions += [
        NotesMenuAction(title: "Import Text or Markdown…", symbol: "square.and.arrow.down") { isImporting = true },
        nil,
        NotesMenuAction(title: "Export Markdown…") { startExport(.markdown) },
        NotesMenuAction(title: "Export Plain Text…") { startExport(.plainText) },
        NotesMenuAction(title: "Export Rich Text…") { startExport(.richText) },
        NotesMenuAction(title: "Export PDF…") { startPDFExport() },
        nil,
        NotesMenuAction(title: "Trash…", symbol: "trash") { presentPanel(.trash) },
      ]
      #if !FLECK_APPLE_DICTATION_ONLY
      actions.append(NotesMenuAction(title: "Dictation History", symbol: "waveform") { showDictationHistory() })
      #endif
      actions.append(NotesMenuAction(title: "Agent Activity", symbol: "clock.arrow.circlepath") { presentPanel(.activity) })
      return actions
    }

    private func startExport(_ format: NoteExportFormat) {
      guard let note = visibleSelectedNote else { return }
      let request = UUID()
      exportRequest = request
      if format == .markdown, note.richTextRTF != nil {
        Task {
          let markdown = await Task.detached(priority: .userInitiated) {
            NoteWebLinkProjection.markdown(note)
          }.value
          guard exportRequest == request, visibleSelectedNote?.id == note.id else { return }
          guard visibleSelectedNote?.revision == note.revision else {
            appState.saveError = "The note changed while preparing Markdown. Export it again."
            return
          }
          presentExport(PreparedNoteFileExport(note: note, format: format, projectedMarkdown: markdown))
        }
      } else {
        presentExport(PreparedNoteFileExport(note: note, format: format))
      }
    }

    private func presentExport(_ export: PreparedNoteFileExport) {
      exportDocument = export.document
      exportFilename = export.filename
      exportType = export.type
      isExporting = true
    }

    private func startPDFExport() {
      guard let note = visibleSelectedNote else { return }
      exportRequest = UUID()
      do {
        let layout = NotePDFExport.paperLayout(for: NSPrintInfo.shared.paperSize)
        let data = try NotePDFExport.data(for: note, layout: layout, images: appState.inlineNoteImageStore)
        presentExport(PreparedNoteFileExport(note: note, pdf: data))
      } catch {
        appState.saveError = "PDF export failed: \(error.localizedDescription)"
      }
    }

    private func importFiles(_ result: Result<[URL], Error>) {
      do {
        for url in try result.get() {
          let accessing = url.startAccessingSecurityScopedResource()
          defer { if accessing { url.stopAccessingSecurityScopedResource() } }
          let note = try NoteImport.note(
            from: Data(contentsOf: url),
            filename: url.lastPathComponent
          )
          appState.importNote(note, intoFolderID: activeFolderID)
        }
        appState.saveError = nil
      } catch {
        appState.saveError = "Import failed: \(error.localizedDescription)"
      }
    }

    private func chooseFile(for noteID: UUID) {
      guard appState.canAddFileReference(noteID: noteID) else { return }
      _ = filePicker.chooseFile { result in
        handleFilePickerResult(result) { url in
          Self.completeFileReferenceSelection(url, noteID: noteID, appState: appState)
        }
      }
    }

    private func handleFilePickerResult(
      _ result: NoteFilePicker.Result,
      accepted: (URL) -> Void
    ) {
      switch result {
      case let .accepted(url):
        accepted(url)
      case .cancelled:
        break
      case .aborted:
        appState.fileReferenceActionFailed("The file chooser could not be opened.")
      }
    }

    static func completeFileReferenceSelection(
      _ url: URL?,
      noteID: UUID,
      appState: AppState
    ) {
      guard let url else { return }
      appState.addFileReference(noteID: noteID, url: url)
    }

    private func openFileReference(_ referenceID: UUID) {
      guard let url = appState.resolveFileReference(referenceID: referenceID) else {
        return
      }
      let didAccess = url.startAccessingSecurityScopedResource()
      NSWorkspace.shared.open(
        url,
        configuration: NSWorkspace.OpenConfiguration()
      ) { _, error in
        Task { @MainActor in
          if didAccess {
            url.stopAccessingSecurityScopedResource()
          }
          if error != nil {
            appState.fileReferenceActionFailed("The file could not be opened.")
          }
        }
      }
    }

    private func revealFileReference(_ referenceID: UUID) {
      guard let url = appState.resolveFileReference(referenceID: referenceID) else {
        return
      }
      let didAccess = url.startAccessingSecurityScopedResource()
      NSWorkspace.shared.activateFileViewerSelecting([url])
      if didAccess {
        url.stopAccessingSecurityScopedResource()
      }
    }

    private func locateFileReference(_ referenceID: UUID) {
      _ = filePicker.chooseFile { result in
        handleFilePickerResult(result) { url in
          Self.completeFileReferenceRelink(
            url,
            referenceID: referenceID,
            appState: appState
          )
        }
      }
    }

    static func completeFileReferenceRelink(
      _ url: URL?,
      referenceID: UUID,
      appState: AppState
    ) {
      guard let url else { return }
      appState.relinkFileReference(referenceID: referenceID, url: url)
    }

    static func fileReferenceUndoManager(commands: EditorCommands) -> UndoManager? {
      commands.textView?.undoManager
    }

    private var isBlockingOverlayPresented: Bool {
      noteLinkPickerController.isPresented || isNonPickerBlockingOverlayPresented
    }

    private var isNonPickerBlockingOverlayPresented: Bool {
      searchController.isPresented
        || notePendingDeletion != nil || folderPendingDeletion != nil || whatsNewNotes != nil
        || isShowingDictationHistory
    }

    private var isShowingTrash: Bool { presentedPanel == .trash }

    private var allowsMenuPanelResize: Bool {
      !isBlockingOverlayPresented
        && !isImporting
        && !isExporting
    }

    private var preferredMenuPanelSize: CGSize {
      CGSize(
        width: appState.preferences.panelWidth,
        height: appState.preferences.panelHeight
      )
    }

    private func saveMenuPanelSize(_ size: CGSize) {
      guard size.width.isFinite, size.height.isFinite,
        size.width >= MenuPanelResizeGeometry.minimumContentSize.width,
        size.height >= MenuPanelResizeGeometry.minimumContentSize.height,
        menuPanelResize.initialContentSize != size,
        preferredMenuPanelSize != size
      else { return }
      appState.updatePreferences {
        $0.panelWidth = size.width
        $0.panelHeight = size.height
      }
    }

    private var agentActivityInboxButton: some View {
      AgentActivityIndicator(presentation: appState.agentActivityIndicator, usesBell: true,
        isPinnedHeader: isPinned, usesPinnedHeaderPaint: usesPinnedHeaderPaint,
        isActivityOpen: presentedPanel == .activity) {
        presentPanel(.activity)
      }
    }

    private var folderNamesByID: [UUID: String] {
      Dictionary(uniqueKeysWithValues: appState.workspace.folders.map { ($0.id, $0.name) })
    }

    private func insertNoteLink(targetID: UUID, replacing range: NSRange) {
      let insertionTarget = pendingNoteLinkTarget
      pendingNoteLinkTarget = nil
      guard !noteLinkPickerController.isPresented,
        !isNonPickerBlockingOverlayPresented,
        !isDictationBusy,
        !editorCommands.isFocusedDictationActive,
        editorFocus != .title,
        let insertionTarget,
        insertionTarget.range == range,
        insertionTarget.isValidAfterPickerDismissal(
          note: visibleSelectedNote,
          isEditorVisible: isEditorVisible,
          commands: editorCommands
        ),
        let target = appState.workspace.notes.first(where: { $0.id == targetID }),
        let textView = editorCommands.textView
      else { return }

      synchronizeBodyCommandGuard()
      textView.isEditable = true
      textView.isSelectable = true
      guard editorCommands.canPerformBodyCommand else { return }
      _ = insertionTarget.apply(
        label: target.displayTitle,
        targetNoteID: target.id,
        commands: editorCommands
      )
    }

    private func openNoteLink(_ noteID: UUID) {
      guard appState.workspace.notes.contains(where: { $0.id == noteID }) else {
        appState.reportUnavailableNoteLink()
        return
      }
      guard activateNoteAndScope(noteID) else {
        appState.reportUnavailableNoteLink()
        return
      }
      editorCommands.requestNoteLinkFocus(noteID, workspace: appState.$workspace)
    }

    private var visibleNotes: [Note] {
      scopeProjection.notes(in: activeFolderID, from: appState.workspace.notes)
    }

    private var visibleSelectedNote: Note? {
      guard let selectedID = appState.workspace.selectedNoteID else { return nil }
      return visibleNotes.first(where: { $0.id == selectedID })
    }

    private func isNoteVisible(_ noteID: UUID) -> Bool {
      visibleNotes.contains(where: { $0.id == noteID })
    }

    private var isEditorVisible: Bool {
      visibleSelectedNote != nil
    }

    @ViewBuilder
    private var scopedEditor: some View {
      ZStack {
        editor
          .opacity(isEditorVisible ? 1 : 0)
          .allowsHitTesting(isEditorVisible)
          .accessibilityHidden(!isEditorVisible)

        if visibleNotes.isEmpty {
          VStack(spacing: 10) {
            ContentUnavailableView(
              activeFolderID == nil ? "Unfiled is Empty" : "Folder is Empty",
              systemImage: activeFolderID == nil ? "tray" : "folder",
              description: Text("Create a note here to get started.")
            )
            Button("New note") {
              appState.addNote(inFolderID: activeFolderID)
            }
            .keyboardShortcut("t", modifiers: .command)
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .accessibilityElement(children: .contain)
          .accessibilityLabel(
            activeFolderID == nil ? "Unfiled is empty" : "Folder is empty"
          )
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .clipped()
      .onChange(of: isEditorVisible) { _, isVisible in
        synchronizeBodyCommandGuard()
        if isVisible {
          let restoreBodyFocus = restoreEditorFocusAfterHide
          restoreEditorFocusAfterHide = false
          DispatchQueue.main.async {
            guard self.isEditorVisible,
              let textView = self.editorCommands.textView,
              let window = textView.window
            else { return }
            self.editorCommands.refreshFormattingState()
            if restoreBodyFocus {
              _ = window.makeFirstResponder(textView)
            }
          }
        } else {
          let textView = editorCommands.textView
          restoreEditorFocusAfterHide = textView?.window?.firstResponder === textView
          neutralizeHiddenEditor()
        }
      }
    }

    private var isDictationBusy: Bool {
      #if FLECK_APPLE_DICTATION_ONLY
      dictationRuntime.isBusy
      #else
      dictationRuntime.canCancel
      #endif
    }

    private func neutralizeHiddenEditor() {
      editorCommands.cancelNoteLinkFocus()
      let textView = editorCommands.textView
      #if FLECK_APPLE_DICTATION_ONLY
      Task { await dictationRuntime.cancel(for: editorCommands) }
      #endif
      editorCommands.cancelFocusedDictation()
      if let window = textView?.window {
        _ = window.makeFirstResponder(nil)
      }
      editorCommands.textView = nil
    }

    private func synchronizeBodyCommandGuard() {
      let commandsBlocked = isBlockingOverlayPresented || !isEditorVisible
      if editorCommands.areBodyCommandsBlocked != commandsBlocked {
        editorCommands.areBodyCommandsBlocked = commandsBlocked
      }
      let contextBlocked = editorFocus == .title
      if editorCommands.isBodyCommandContextBlocked != contextBlocked {
        editorCommands.isBodyCommandContextBlocked = contextBlocked
      }
    }

    private var menuPanelResizeAppliesMargin: Bool {
      !isPinned && sizing == .storedPreferences
    }

    private var menuPanelResizePaintInsets: EdgeInsets {
      guard menuPanelResizeAppliesMargin,
        case let .inset(layout) = menuPanelResize.publishedBodyPolicy
      else { return EdgeInsets() }
      return layout.swiftUIBodyInsets
    }

    private var menuPanelBodyIsPainted: Bool {
      guard menuPanelResizeAppliesMargin else { return true }
      if case .inset = menuPanelResize.publishedBodyPolicy { return true }
      return false
    }

    private var storedPanelSize: CGSize? {
      guard sizing == .storedPreferences else { return nil }
      if let effectiveContentSize = menuPanelResize.effectiveContentSize {
        return effectiveContentSize
      }
      let preferred = preferredMenuPanelSize
      let screen = editorCommands.textView?.window?.screen
        ?? menuPanelGeometryStore?.statusLabelFrame.flatMap { statusFrame in
          NSScreen.screens.first {
            $0.frame.contains(CGPoint(x: statusFrame.midX, y: statusFrame.midY))
          }
        }
        ?? NSScreen.main
      guard let available = screen?.visibleFrame.size,
        available.width > 0,
        available.height > 0
      else { return preferred }
      return NotesPanelSizing.storedSize(preferred: preferred, available: available)
    }

    @ViewBuilder
    private var editor: some View {
      if let note = appState.selectedNote {
        let showsFormattingBar = appState.preferences.showFormattingBar
        let fileReferences = appState.selectedNoteFileReferences
        let toolbarDirectlyAboveEditor = showsFormattingBar && isEditorVisible
          && presentedAgentBannerOccurrence == nil && fileReferences.isEmpty
        let editorTopPadding: CGFloat = solidChrome.isActive
          ? (toolbarDirectlyAboveEditor ? 4 : 12) : 10
        let editorBottomPadding: CGFloat = visibleSaveError != nil || appState.noteFileReferenceError != nil
          ? (solidChrome.isActive ? 8 : 10) : 0
        VStack(spacing: 0) {
          #if !FLECK_APPLE_DICTATION_ONLY
          if !isEmbedded, let mode = DictationShortcutHelpMode.resolve(
            isReady: modifierShortcutPresentation.isReady,
            isCaptureActive: dictationRuntime.canCancel,
            showsGuide: appState.preferences.showDictationShortcutGuide
          ) {
            if solidChrome.isActive, mode == .recovery {
              if modifierShortcutPresentation.recoveryAction != .enableInputMonitoring
                || !dictationRuntime.isInputMonitoringNoticeDismissed
              {
                paperModifierShortcutRecovery
              }
            } else {
              DictationShortcutHelpRow(
                mode: mode,
                presentation: modifierShortcutPresentation,
                destinationCopy: dictationRuntime.destinationGuidanceCopy,
                onRecovery: performShortcutRecovery,
                onDismissGuide: {
                  appState.updatePreferences { $0.showDictationShortcutGuide = false }
                }
              )
            }
          }
          #endif
          if showsFormattingBar {
            FormattingBar(
              appState: appState,
              commands: editorCommands,
              dictationRuntime: dictationRuntime,
              isPinned: isPinned && glassSurface == nil,
              glassSurface: glassSurface,
              isEditorVisible: isEditorVisible,
              isTitleFocused: editorFocus == .title,
              windowReserve: menuPanelResizePaintInsets,
              onDelete: {
                if let note = visibleSelectedNote {
                  requestDeletion(note)
                }
              }
            )
            .transition(
              .asymmetric(
                insertion: .move(edge: .top).combined(with: .opacity),
                removal: .move(edge: .top).combined(with: .opacity)
              )
            )
            .animation(reduceMotion ? nil : motion.quick, value: showsFormattingBar)
          }
          if solidChrome.isActive && isEditorVisible {
            agentUpdateBanner.padding(.top, showsFormattingBar ? 12 : 0)
          }
          if !fileReferences.isEmpty {
            NoteFileReferenceView(
              references: fileReferences,
              canAdd: appState.canAddFileReference(noteID: note.id),
              onAdd: { chooseFile(for: note.id) },
              onOpen: openFileReference,
              onReveal: revealFileReference,
              onLocate: locateFileReference,
              onRemove: { referenceID in
                appState.removeFileReference(
                  referenceID: referenceID,
                  undoManager: Self.fileReferenceUndoManager(commands: editorCommands)
                )
              }
            )
          }
          NativeRichTextEditor(
            text: note.body,
            richTextRTF: note.richTextRTF,
            noteID: note.id,
            title: note.title,
            titleFontFamily: note.titleFontFamily ?? appState.preferences.fontFamily,
            isPinned: isPinned,
            usesTranslucentCanvas: glassSurface != nil || backgroundPhoto != nil,
            onTitleChange: { title in
              guard visibleSelectedNote?.id == note.id else { return }
              appState.updateSelected(title: title)
            },
            onTitleFocusChange: { isFocused in
              if isFocused {
                editorFocus = .title
              } else if editorFocus == .title {
                editorFocus = nil
              }
              synchronizeBodyCommandGuard()
            },
            onChange: { body, richTextRTF in
              guard visibleSelectedNote?.id == note.id else { return }
              appState.updateSelected(body: body, richTextRTF: richTextRTF)
            },
            fontFamily: appState.preferences.fontFamily,
            fontSize: appState.preferences.fontSize,
            showScrollEdgeBlur: appState.preferences.showScrollEdgeBlur,
            scrollEdgeBlurAmount: appState.preferences.scrollEdgeBlurAmount,
            reduceMotion: reduceMotion,
            automaticLists: appState.preferences.automaticLists,
            commands: editorCommands,
            isVisible: isEditorVisible,
            liveNoteIDs: Set(appState.workspace.notes.map(\.id)),
            noteLinkTitles: Dictionary(
              uniqueKeysWithValues: appState.workspace.notes.map { ($0.id, $0.displayTitle) }
            ),
            inlineImageStore: appState.inlineNoteImageStore,
            onInlineImageError: appState.inlineNoteImageImportFailed,
            onRequestNoteLink: { range in
              guard !isBlockingOverlayPresented,
                let source = visibleSelectedNote,
                source.id == note.id,
                let insertionTarget = EditorNoteLinkTarget(
                  note: source,
                  range: range,
                  commands: editorCommands
                )
              else { return }
              noteLinkPickerController.present(
                sourceNoteID: source.id,
                replacementRange: range,
                sourceRevision: source.revision
              )
              guard noteLinkPickerController.isPresented else { return }
              pendingNoteLinkTarget = insertionTarget
              synchronizeBodyCommandGuard()
              guard insertionTarget.capturePickerBlock(commands: editorCommands) else {
                pendingNoteLinkTarget = nil
                noteLinkPickerController.dismiss()
                return
              }
            },
            onOpenNoteLink: openNoteLink,
            onUnavailableNoteLink: appState.reportUnavailableNoteLink,
            noteDataContext: {
              guard !isBlockingOverlayPresented, visibleSelectedNote?.id == note.id else { return nil }
              return appState.selectedNote
            }
          )
          .focused($editorFocus, equals: .body)
          .background(
            EditorCommandVisibilityBoundary(
              appState: appState,
              commands: editorCommands,
              isVisible: isEditorVisible
            )
            .frame(width: 0, height: 0)
          )
          .background {
            EditorFindShortcutRouter(commands: editorCommands)
              .frame(width: 0, height: 0)
              .allowsHitTesting(false)
              .accessibilityHidden(true)
          }
          .id(note.id)
          .padding(.leading, solidChrome.isActive ? 1 : 0)
          .padding(.top, editorTopPadding)
          .padding(.bottom, editorBottomPadding)
          .background {
            if backgroundPhoto == nil {
              glassSurface?.editorWash
            }
          }
        }
      }
    }
  }

  private struct EditorCommandVisibilityBoundary: NSViewRepresentable {
    @ObservedObject var appState: AppState
    let commands: EditorCommands
    let isVisible: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
      context.coordinator.isActive = true
      return NSView(frame: .zero)
    }

    func updateNSView(_ nsView: NSView, context: Context) {
      let generation = context.coordinator.beginUpdate(isVisible: isVisible)
      guard !isVisible else { return }
      DispatchQueue.main.async {
        guard context.coordinator.isActive,
          context.coordinator.generation == generation,
          !context.coordinator.isVisible
        else { return }
        let textView = commands.textView
        commands.cancelFocusedDictation()
        if let window = textView?.window {
          _ = window.makeFirstResponder(nil)
        }
        commands.textView = nil
      }
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
      coordinator.isActive = false
      coordinator.generation &+= 1
    }

    final class Coordinator {
      var isVisible = true
      var isActive = true
      var generation: UInt64 = 0

      func beginUpdate(isVisible: Bool) -> UInt64 {
        generation &+= 1
        self.isVisible = isVisible
        return generation
      }
    }
  }

  struct FolderNavigatorOverflowPresentation: Equatable {
    static let railWidth: CGFloat = 56

    let contentWidth: CGFloat
    let referenceWidth: CGFloat

    var overflows: Bool {
      contentWidth > referenceWidth
    }

    var railWidth: CGFloat {
      overflows ? Self.railWidth : 0
    }
  }

  struct FolderNavigatorOcclusionPresentation: Equatable {
    let composerLeadingX: CGFloat

    func covers(_ frame: CGRect?) -> Bool {
      guard let frame else { return true }
      return frame.maxX > composerLeadingX
    }
  }

  struct FolderNavigatorMaskPresentation: Equatable {
    static let preferredComposerWidth: CGFloat = 340
    static let preferredFadeWidth: CGFloat = 12

    let bandWidth: CGFloat

    var composerWidth: CGFloat {
      min(Self.preferredComposerWidth, max(0, bandWidth))
    }

    var leadingWidth: CGFloat {
      max(0, bandWidth - composerWidth)
    }

    var fadeWidth: CGFloat {
      min(Self.preferredFadeWidth, leadingWidth)
    }

    var opaqueWidth: CGFloat {
      leadingWidth - fadeWidth
    }

  }

  @MainActor
  final class NotesScopeProjection {
    private var source: [Note]?
    private var byFolder: [UUID?: [Note]] = [:]
    private var countsByFolder: [UUID?: Int] = [:]

    func notes(in folder: UUID?, from notes: [Note]) -> [Note] {
      update(from: notes)
      return byFolder[folder] ?? []
    }

    func counts(for notes: [Note]) -> [UUID?: Int] {
      update(from: notes)
      return countsByFolder
    }

    private func update(from notes: [Note]) {
      guard source != notes else { return }
      source = notes
      byFolder = Dictionary(grouping: notes, by: \.folderID)
      countsByFolder = byFolder.mapValues(\.count)
    }
  }

  private struct FolderNavigator: View, Equatable {
    private enum FocusedRow: Hashable {
      case unfiled
      case folder(UUID)
      case trash
      case newFolder
    }

    private enum NoteDropTarget: Hashable {
      case unfiled
      case folder(UUID)

      var folderID: UUID? {
        switch self {
        case .unfiled: return nil
        case .folder(let id): return id
        }
      }
    }

    private let appState: AppState
    private let folders: [Folder]
    private let noteCounts: [UUID?: Int]
    private let trashCount: Int
    private let isTrashOpen: Bool
    private let isUnfiledCompact: Bool
    private let chromeAppearance: FleckChromeAppearance
    private let glassCountInk: Color?
    @FleckReduceMotion private var reduceMotion
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.layoutDirection) private var layoutDirection
    @FocusState private var focusedRow: FocusedRow?
    @FocusState private var isUnfiledDisclosureFocused: Bool
    @State private var pointerFocusedRow: FocusedRow?
    @ObservedObject private var noteDrag: NoteDragState
    @State private var editingFolderID: UUID?
    @State private var isCreatingFolder = false
    @State private var folderNameDraft = ""
    @State private var noteDropTarget: NoteDropTarget?
    @StateObject private var folderDrag = FluidTabDragController()
    @State private var isUnfiledHovered = false
    @State private var unfiledInteractionSource: AppInteractionSource = .keyboard
    @State private var folderContentWidth: CGFloat = 0
    @State private var preTrashBandWidth: CGFloat = 0
    @State private var frozenOverflow: Bool?
    @State private var frozenUnfiledDisclosure: Bool?
    @State private var rowFrames: [NoteDropTarget: CGRect] = [:]
    @State private var folderCreationSource: AppInteractionSource = .keyboard
    @State private var isNewFolderTextEditing = false
    @State private var isRenamingFolderTextEditing = false
    @State private var renameFocusRequest: UInt64 = 0
    @State private var focusedRowBeforeComposition: FocusedRow?
    @State private var wasUnfiledDisclosureFocusedBeforeComposition = false
    private var solidChrome: NotesSolidChrome {
      NotesSolidChrome(theme: theme, appearance: chromeAppearance)
    }

    private var folderNavigatorMaxHeight: CGFloat { solidChrome.isActive ? 28 : 32 }

    private enum FolderScrollTarget {
      case leading
      case trailing
    }

    private struct FolderContentWidthKey: PreferenceKey {
      static let defaultValue: CGFloat = 0
      static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
      }
    }

    private struct FolderBandWidthKey: PreferenceKey {
      static let defaultValue: CGFloat = 0
      static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
      }
    }

    private struct FolderRowFrameKey: PreferenceKey {
      static let defaultValue: [NoteDropTarget: CGRect] = [:]
      static func reduce(
        value: inout [NoteDropTarget: CGRect],
        nextValue: () -> [NoteDropTarget: CGRect]
      ) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
      }
    }

    private var draggedSource: NoteDropSource? {
      get { noteDrag.source }
      nonmutating set { noteDrag.source = newValue }
    }

    private var dragSession: ReorderDropSession? {
      get { noteDrag.session }
      nonmutating set { noteDrag.session = newValue }
    }

    let menuWindowDrop: MenuWindowNoteDropCoordinator?
    let usesDirectNoteDrop: Bool
    let activeFolderID: UUID?
    let onSelect: (UUID?) -> Void
    let onDelete: (Folder) -> Void
    let onOpenTrash: () -> Void
    let newFolderRequest: UInt64

    init(
      appState: AppState,
      folders: [Folder],
      noteCounts: [UUID?: Int],
      trashCount: Int,
      isTrashOpen: Bool,
      isUnfiledCompact: Bool,
      chromeAppearance: FleckChromeAppearance,
      glassCountInk: Color?,
      noteDrag: NoteDragState,
      menuWindowDrop: MenuWindowNoteDropCoordinator?,
      usesDirectNoteDrop: Bool,
      activeFolderID: UUID?,
      onSelect: @escaping (UUID?) -> Void,
      onDelete: @escaping (Folder) -> Void,
      onOpenTrash: @escaping () -> Void,
      newFolderRequest: UInt64
    ) {
      self.appState = appState
      self.folders = folders
      self.noteCounts = noteCounts
      self.trashCount = trashCount
      self.isTrashOpen = isTrashOpen
      self.isUnfiledCompact = isUnfiledCompact
      self.chromeAppearance = chromeAppearance
      self.glassCountInk = glassCountInk
      self.noteDrag = noteDrag
      self.menuWindowDrop = menuWindowDrop
      self.usesDirectNoteDrop = usesDirectNoteDrop
      self.activeFolderID = activeFolderID
      self.onSelect = onSelect
      self.onDelete = onDelete
      self.onOpenTrash = onOpenTrash
      self.newFolderRequest = newFolderRequest
    }

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
      lhs.appState === rhs.appState
        && lhs.menuWindowDrop === rhs.menuWindowDrop
        && lhs.folders == rhs.folders
        && lhs.newFolderRequest == rhs.newFolderRequest
        && lhs.noteCounts == rhs.noteCounts
        && lhs.trashCount == rhs.trashCount
        && lhs.isTrashOpen == rhs.isTrashOpen
        && lhs.isUnfiledCompact == rhs.isUnfiledCompact
        && lhs.chromeAppearance == rhs.chromeAppearance
        && lhs.glassCountInk == rhs.glassCountInk
        && lhs.usesDirectNoteDrop == rhs.usesDirectNoteDrop
        && lhs.activeFolderID == rhs.activeFolderID
    }

    var body: some View {
      HStack(spacing: solidChrome.isActive ? 3 : 4) {
        folderNavigationLayer
          .frame(maxWidth: .infinity)
          .frame(height: folderNavigatorMaxHeight)
          .mask(alignment: .leading) {
            GeometryReader { band in
              let width = band.size.width
              let mask = FolderNavigatorMaskPresentation(bandWidth: width)
              HStack(spacing: 0) {
                Color.white.frame(width: isCreatingFolder ? mask.opaqueWidth : width)
                LinearGradient(
                  colors: [.white, .clear],
                  startPoint: .leading,
                  endPoint: .trailing
                )
                .frame(width: isCreatingFolder ? mask.fadeWidth : 0)
              }
              .frame(maxWidth: .infinity, alignment: .leading)
            }
          }
          .overlay(alignment: .trailing) {
            folderComposer
              .frame(
                width: isCreatingFolder ? maskPresentation.composerWidth : 28,
                alignment: solidChrome.isActive && !isCreatingFolder ? .trailing : .leading
              )
          }
          .background {
            GeometryReader { band in
              Color.clear.preference(key: FolderBandWidthKey.self, value: band.size.width)
            }
          }

        if solidChrome.isActive {
          Rectangle()
            .fill(solidChrome.outline)
            .frame(width: 1, height: 24)
            .accessibilityHidden(true)
        } else {
          Divider().frame(height: 20)
        }

        trashRow
          .padding(.leading, solidChrome.isActive ? 1 : 0)
      }
      .coordinateSpace(name: "folder-navigator-band")
      .onPreferenceChange(FolderContentWidthKey.self) { folderContentWidth = $0 }
      .onPreferenceChange(FolderBandWidthKey.self) { preTrashBandWidth = $0 }
      .onPreferenceChange(FolderRowFrameKey.self) {
        rowFrames = $0
        folderDrag.clearFolderDisplacementsAfterLayout()
      }
      .onChange(of: focusedRow) { previous, row in
        if previous == nil, row == .unfiled, NSApp.currentEvent?.type != .keyDown {
          // The window focuses its first control when it opens. Nobody pressed a key.
          pointerFocusedRow = row
        } else if row != pointerFocusedRow {
          pointerFocusedRow = nil
        }
      }
      .onChange(of: isUnfiledCompact) { _, _ in
        if isCreatingFolder { frozenUnfiledDisclosure = nil }
      }
      .onChange(of: isRenamingFolderTextEditing) { wasEditing, isEditing in
        guard let editingFolderID, wasEditing, !isEditing,
          appState.workspace.folders.contains(where: { $0.id == editingFolderID })
        else { return }
        commitFolderEditing(source: currentInteractionSource, preservingFocus: true)
      }
      .animation(
        motion.allowsSpatialMotion(for: unfiledInteractionSource) ? folderMorphAnimation : nil,
        value: isUnfiledCompact
      )
      .onChange(of: draggedSource) { oldValue, newValue in
        if oldValue != newValue {
          noteDropTarget = nil
        }
      }
      .padding(.horizontal, 12)
      .padding(.top, solidChrome.isActive ? 4 : 5)
      .padding(.bottom, solidChrome.isActive ? 3 : 5)
      .onMoveCommand { direction in
        guard !isFolderTextInputActive else { return }
        moveFocus(direction)
      }
      .onDeleteCommand {
        guard !isFolderTextInputActive else { return }
        guard case .folder(let id) = focusedRow,
          !isCovered(.folder(id)),
          let folder = appState.workspace.folders.first(where: { $0.id == id })
        else { return }
        onDelete(folder)
      }
      .onChange(of: folders.map(\.id)) { _, ids in
        if let editingFolderID, !ids.contains(editingFolderID) {
          cancelFolderEditing()
        }
      }
      .onChange(of: newFolderRequest) { _, _ in beginNewFolder(source: .keyboard) }
      .onDisappear { folderDrag.cancel() }
      .onExitCommand {
        guard !isFolderTextInputActive else { return }
        if folderDrag.preview != nil {
          folderDrag.cancel()
        } else {
          cancelFolderEditing()
        }
      }
      .onKeyPress(phases: .down) { press in
        guard !isFolderTextInputActive else { return .ignored }
        let modifiers = press.modifiers.intersection([.command, .option, .control, .shift])
        if modifiers == .option, case .folder(let id) = focusedRow {
          if press.key == .leftArrow {
            return moveFolder(id, offset: leadingFolderOffset) ? .handled : .ignored
          }
          if press.key == .rightArrow {
            return moveFolder(id, offset: -leadingFolderOffset) ? .handled : .ignored
          }
        }
        guard isF2(press), beginRename() else { return .ignored }
        return .handled
      }
      .onKeyPress(keys: [.return, .space], phases: .down) { _ in
        guard !isFolderTextInputActive else { return .ignored }
        pointerFocusedRow = nil
        activateFocusedRow()
        return .handled
      }
    }

    private var folderNavigationLayer: some View {
      let folderIDs = folders.map(\.id)
      let folderIndices = Dictionary(uniqueKeysWithValues: zip(folderIDs, folders.indices))
      return HStack(spacing: 0) {
        rootRow
          .background(rowFrameReader(for: .unfiled))
          .padding(.trailing, 4)

        ScrollViewReader { scrollProxy in
          HStack(spacing: 0) {
            GeometryReader { viewport in
              ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                  Color.clear
                    .frame(width: 0, height: 0)
                    .id(FolderScrollTarget.leading)
                  HStack(spacing: 3) {
                    ForEach(folders, id: \.id) { folder in
                      folderRow(folder, index: folderIndices[folder.id] ?? 0)
                        .background(rowFrameReader(for: .folder(folder.id)))
                    }
                  }
                  .fixedSize(horizontal: true, vertical: false)
                  .background {
                    GeometryReader { content in
                      Color.clear.preference(
                        key: FolderContentWidthKey.self,
                        value: content.size.width
                      )
                    }
                  }
                  Color.clear
                    .frame(width: 0, height: 0)
                    .id(FolderScrollTarget.trailing)
                }
                .frame(minWidth: viewport.size.width, minHeight: viewport.size.height, alignment: .leading)
                .overlay {
                  FolderTabDropRegion(controller: folderDrag, reduceMotion: reduceMotion,
                    folderIDs: folderIDs)
                }
              }
            }
            .frame(maxWidth: .infinity)
            .frame(maxHeight: folderNavigatorMaxHeight)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Folders")

            Group {
              if showsOverflowRail {
                overflowControls(scrollProxy: scrollProxy)
                  .opacity(isCreatingFolder ? 0 : 1)
                  .disabled(isCreatingFolder)
                  .allowsHitTesting(!isCreatingFolder)
                  .accessibilityHidden(isCreatingFolder)
              }
            }
            .frame(width: reservedRailWidth)
          }
          .onChange(of: showsOverflowRail) { wasOverflowing, isOverflowing in
            if wasOverflowing && !isOverflowing {
              scrollProxy.scrollTo(FolderScrollTarget.leading, anchor: .leading)
            }
          }
        }
        .frame(maxWidth: .infinity)

        Color.clear.frame(width: 28, height: 28)
      }
    }

    private func overflowControls(scrollProxy: ScrollViewProxy) -> some View {
      HStack(spacing: 0) {
        Button {
          guard !isCreatingFolder else { return }
          scrollProxy.scrollTo(FolderScrollTarget.leading, anchor: .leading)
        } label: {
          Image(systemName: "chevron.left")
            .font(.caption)
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fleckHoverFill(in: RoundedRectangle(cornerRadius: 5))
        .accessibilityLabel("Reveal earlier folders")
        .help("Show earlier folders")

        Button {
          guard !isCreatingFolder else { return }
          scrollProxy.scrollTo(FolderScrollTarget.trailing, anchor: .trailing)
        } label: {
          Image(systemName: "chevron.right")
            .font(.caption)
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fleckHoverFill(in: RoundedRectangle(cornerRadius: 5))
        .accessibilityLabel("Reveal later folders")
        .help("Show later folders")
      }
    }

    @ViewBuilder
    private var folderComposer: some View {
      HStack(spacing: 5) {
        Button {
          beginNewFolder(source: currentInteractionSource)
        } label: {
          NotesPaperIcon(glyph: .newFolder)
          .frame(width: solidChrome.isActive ? 26 : 28, height: solidChrome.isActive ? 26 : 28)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fleckHoverFill(in: RoundedRectangle(cornerRadius: 5))
        .accessibilityLabel("New folder")
        .accessibilityIdentifier("folder-new")

        if isCreatingFolder {
          HStack(spacing: 5) {
            NativeFolderNameField(
              text: $folderNameDraft,
              isEditing: $isNewFolderTextEditing,
              onSubmit: { commitFolderEditing(source: .keyboard) },
              onCancel: { cancelFolderEditing(source: .keyboard) }
            )
              .overlay(alignment: .bottom) {
                Rectangle().fill(.secondary.opacity(0.7)).frame(height: 1)
              }

            Button {
              commitFolderEditing(source: currentInteractionSource)
            } label: {
              Image(systemName: "checkmark")
                .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .fleckHoverFill(in: RoundedRectangle(cornerRadius: 5))
            .disabled(trimmedFolderName.isEmpty)
            .accessibilityLabel("Create folder")

            Button {
              cancelFolderEditing(source: currentInteractionSource)
            } label: {
              Image(systemName: "xmark")
                .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .fleckHoverFill(in: RoundedRectangle(cornerRadius: 5))
            .accessibilityLabel("Cancel new folder")
          }
          .transition(composerTransition)
        }
      }
    }

    private struct NativeFolderNameField: NSViewRepresentable {
      @Binding var text: String
      @Binding var isEditing: Bool
      var placeholder = "New folder"
      var accessibilityIdentifier = "folder-new-name"
      var focusRequest: UInt64 = 0
      let onSubmit: () -> Void
      let onCancel: () -> Void

      func makeCoordinator() -> Coordinator {
        Coordinator(
          text: $text,
          isEditing: $isEditing,
          onSubmit: onSubmit,
          onCancel: onCancel
        )
      }

      func sizeThatFits(
        _ proposal: ProposedViewSize,
        nsView field: OwnershipReportingTextField,
        context: Context
      ) -> CGSize? {
        let font = field.font ?? NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let currentText = (field.currentEditor() as? NSTextView)?.string ?? text
        let textCell = NSTextFieldCell(textCell: currentText)
        let placeholderCell = NSTextFieldCell(textCell: placeholder)
        for cell in [textCell, placeholderCell] {
          cell.font = font
          cell.isBezeled = field.isBezeled
          cell.isBordered = field.isBordered
          cell.drawsBackground = field.drawsBackground
          cell.controlSize = field.cell?.controlSize ?? .regular
        }
        let textWidth = (currentText as NSString).size(withAttributes: [.font: font]).width
        let placeholderTextWidth = (placeholder as NSString)
          .size(withAttributes: [.font: font]).width
        let caretRoom: CGFloat = 2
        let idealWidth = max(
          max(textWidth, textCell.cellSize.width),
          max(placeholderTextWidth, placeholderCell.cellSize.width)
        ) + caretRoom
        let idealHeight = max(textCell.cellSize.height, placeholderCell.cellSize.height)
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? idealWidth
        return CGSize(width: width, height: idealHeight)
      }

      func makeNSView(context: Context) -> OwnershipReportingTextField {
        let field = OwnershipReportingTextField(string: text)
        field.placeholderString = placeholder
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.setAccessibilityIdentifier(accessibilityIdentifier)
        field.delegate = context.coordinator
        field.onOwnershipChange = { [weak coordinator = context.coordinator] ownsEditor in
          coordinator?.setEditingOwnership(ownsEditor)
        }
        context.coordinator.focusRequest = focusRequest
        context.coordinator.requestFocus(for: field)
        return field
      }

      func updateNSView(_ field: OwnershipReportingTextField, context: Context) {
        context.coordinator.text = $text
        context.coordinator.isEditing = $isEditing
        context.coordinator.onSubmit = onSubmit
        context.coordinator.onCancel = onCancel
        if context.coordinator.focusRequest != focusRequest {
          context.coordinator.focusRequest = focusRequest
          context.coordinator.hasFocused = false
          context.coordinator.focusGeneration &+= 1
          context.coordinator.isRestoringFocus = false
          context.coordinator.remainingRestoreAttempts = 8
        }
        if (field.currentEditor() as? NSTextView)?.hasMarkedText() != true,
          field.stringValue != text
        {
          field.stringValue = text
        }
        context.coordinator.requestFocus(for: field)
      }

      static func dismantleNSView(
        _ field: OwnershipReportingTextField,
        coordinator: Coordinator
      ) {
        coordinator.isActive = false
        coordinator.focusGeneration &+= 1
        field.onOwnershipChange = nil
        field.isHidden = true
      }

      @MainActor
      final class OwnershipReportingTextField: NSTextField {
        var onOwnershipChange: ((Bool) -> Void)?

        override func becomeFirstResponder() -> Bool {
          let becameFirstResponder = super.becomeFirstResponder()
          if becameFirstResponder { reportOwnershipAfterResponderTransition() }
          return becameFirstResponder
        }

        override func resignFirstResponder() -> Bool {
          let resignedFirstResponder = super.resignFirstResponder()
          if resignedFirstResponder { reportOwnershipAfterResponderTransition() }
          return resignedFirstResponder
        }

        var ownsEditor: Bool {
          let editor = currentEditor()
          return editor != nil && window?.firstResponder === editor
        }

        func reportOwnershipAfterResponderTransition() {
          DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            onOwnershipChange?(ownsEditor)
          }
        }
      }

      @MainActor
      final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>
        var isEditing: Binding<Bool>
        var onSubmit: () -> Void
        var onCancel: () -> Void
        var isActive = true
        var hasFocused = false
        var focusRequest: UInt64 = 0
        var focusGeneration: UInt64 = 0
        var isRestoringFocus = false
        var remainingRestoreAttempts: Int?

        init(
          text: Binding<String>,
          isEditing: Binding<Bool>,
          onSubmit: @escaping () -> Void,
          onCancel: @escaping () -> Void
        ) {
          self.text = text
          self.isEditing = isEditing
          self.onSubmit = onSubmit
          self.onCancel = onCancel
        }

        func requestFocus(for field: OwnershipReportingTextField) {
          guard !hasFocused else { return }
          guard !isRestoringFocus, remainingRestoreAttempts != 0 else { return }
          isRestoringFocus = remainingRestoreAttempts != nil
          focusGeneration &+= 1
          let generation = focusGeneration
          DispatchQueue.main.async {
            guard self.isActive, self.focusGeneration == generation, field.window != nil else {
              if self.focusGeneration == generation { self.isRestoringFocus = false }
              return
            }
            if field.ownsEditor {
              self.hasFocused = true
              self.remainingRestoreAttempts = nil
              self.isRestoringFocus = false
              field.reportOwnershipAfterResponderTransition()
              return
            }
            if let remaining = self.remainingRestoreAttempts {
              self.remainingRestoreAttempts = remaining - 1
            }
            self.hasFocused = field.window?.makeFirstResponder(field) == true
            field.reportOwnershipAfterResponderTransition()
            guard self.isRestoringFocus else { return }
            DispatchQueue.main.async {
              guard self.isActive, self.focusGeneration == generation else { return }
              self.isRestoringFocus = false
              self.hasFocused = field.ownsEditor
              if self.hasFocused {
                self.remainingRestoreAttempts = nil
              } else {
                self.requestFocus(for: field)
              }
            }
          }
        }

        func controlTextDidChange(_ notification: Notification) {
          guard let field = notification.object as? NSTextField else { return }
          text.wrappedValue = field.stringValue
        }

        func controlTextDidBeginEditing(_ notification: Notification) {
          setEditingOwnership(true)
        }

        func controlTextDidEndEditing(_ notification: Notification) {
          setEditingOwnership(false)
        }

        func setEditingOwnership(_ ownsEditor: Bool) {
          guard isActive, isEditing.wrappedValue != ownsEditor else { return }
          isEditing.wrappedValue = ownsEditor
        }

        func control(
          _ control: NSControl,
          textView: NSTextView,
          doCommandBy commandSelector: Selector
        ) -> Bool {
          switch commandSelector {
          case #selector(NSResponder.insertNewline(_:)):
            guard !textView.hasMarkedText() else { return false }
            onSubmit()
            return true
          case #selector(NSResponder.cancelOperation(_:)):
            guard !textView.hasMarkedText() else { return false }
            onCancel()
            return true
          default:
            return false
          }
        }
      }
    }

    private var trashRow: some View {
      Button {
        onOpenTrash()
      } label: {
        rowLabel(
          name: "Trash",
          systemImage: "trash",
          paperGlyph: .folderTrash,
          count: trashCount,
          isSelected: isTrashOpen,
          isEmpty: trashCount == 0,
          isFocused: solidChrome.isActive && focusedRow == .trash
        )
        .frame(minHeight: 28)
        .contentShape(RoundedRectangle(cornerRadius: 6))
      }
      .fixedSize(horizontal: true, vertical: false)
      .buttonStyle(.plain)
      .fleckHoverFill(in: RoundedRectangle(cornerRadius: 6), fill: solidChrome.custom(.hoverFill))
      .focused($focusedRow, equals: .trash)
      .focusable()
      .accessibilityLabel("Trash")
      .accessibilityAddTraits(isTrashOpen ? .isSelected : [])
      .accessibilityIdentifier("folder-trash")
      .accessibilityValue(
        trashCount == 0
          ? "Empty"
          : "\(trashCount) notes"
      )
    }

    @ViewBuilder
    private var rootRow: some View {
      let unfiledCount = noteCounts[nil] ?? 0
      let isDisclosurePainted = frozenUnfiledDisclosure ?? showsUnfiledDisclosure
      let row = HStack(spacing: 0) {
        Button {
          selectFolder(nil, source: currentInteractionSource)
        } label: {
          rowLabel(
            name: "Unfiled",
            systemImage: "tray",
            paperGlyph: .inbox,
            count: unfiledCount,
            isSelected: activeFolderID == nil,
            isEmpty: unfiledCount == 0,
            isDropTarget: isNoteDropTarget(.unfiled),
            isFocused: focusedRow == .unfiled && pointerFocusedRow != .unfiled,
            showsName: !isUnfiledCompact,
            revealsName: true
          )
        }
        .buttonStyle(.plain)
        .fleckHoverFill(in: RoundedRectangle(cornerRadius: 6), fill: solidChrome.custom(.hoverFill))
        .focusable()
        .focused($focusedRow, equals: .unfiled)
        .focusEffectDisabled()
        .accessibilityLabel("Unfiled")
        .accessibilityIdentifier("folder-unfiled")
        .accessibilityValue(unfiledAccessibilityValue)
        .accessibilityAddTraits(activeFolderID == nil ? .isSelected : [])
        .accessibilityAction(named: Text("Toggle Unfiled compact mode")) {
          setUnfiledCompact(!isUnfiledCompact)
        }

        Button {
          let isPointer = NSApp.currentEvent.map {
            [.leftMouseDown, .leftMouseUp].contains($0.type)
          } ?? false
          setUnfiledCompact(!isUnfiledCompact, source: isPointer ? .pointer : .keyboard)
        } label: {
          Image(systemName: "chevron.right")
            .rotationEffect(.degrees(isUnfiledCompact ? 0 : 180))
            .font(.caption2)
            .foregroundStyle(.secondary)
            .frame(width: 28, height: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fleckHoverFill(in: RoundedRectangle(cornerRadius: 5), fill: solidChrome.custom(.hoverFill))
        .accessibilityLabel(
          isUnfiledCompact ? "Expand Unfiled" : "Collapse Unfiled"
        )
        .focusable()
        .focused($isUnfiledDisclosureFocused)
        .onKeyPress(keys: [.return, .space], phases: .down) { _ in
          setUnfiledCompact(!isUnfiledCompact)
          return .handled
        }
        .opacity(isDisclosurePainted ? 1 : 0)
        .frame(width: isDisclosurePainted ? 28 : 0, alignment: .leading)
        .clipped()
        .allowsHitTesting(isDisclosurePainted)
        .accessibilityHidden(!isDisclosurePainted)
      }
      .fixedSize(horizontal: true, vertical: false)
      .animation(folderMorphAnimation, value: isDisclosurePainted)
      .onHover { isUnfiledHovered = $0 }
      .contentShape(Rectangle())
      .background(nativeNoteDropAnchor(.unfiled))
      unfiledDropSurface(row)
      .disabled(isCovered(.unfiled))
      .allowsHitTesting(!isCovered(.unfiled))
      .accessibilityHidden(isCovered(.unfiled))
    }

    @ViewBuilder
    private func unfiledDropSurface<Content: View>(_ content: Content) -> some View {
      if usesDirectNoteDrop {
        content.overlay { nativeNoteDropAnchor(.unfiled, direct: true) }
      } else {
        content.onDrop(
          of: [FolderDragPayload.noteType],
          delegate: noteDropDelegate(.unfiled)
        )
      }
    }

    @ViewBuilder
    private func folderRow(_ folder: Folder, index: Int) -> some View {
      let count = noteCounts[folder.id] ?? 0
      if editingFolderID == folder.id {
        folderEditor(
          label: "Folder name",
          accessibilityIdentifier: "folder-rename-\(folder.id.uuidString)"
        )
      } else {
        let isSelected = activeFolderID == folder.id
        let isEmpty = count == 0
        let isDropTarget = isNoteDropTarget(.folder(folder.id))
        let accessibilityParts: [String?] = [
          "\(count) notes",
          isSelected ? "Selected" : nil,
          isEmpty ? "Empty" : nil,
          isDropTarget ? "Drop target" : nil,
          "\(index + 1) of \(folders.count)",
        ]
        let accessibilityValue = accessibilityParts.compactMap { $0 }.joined(separator: ", ")
        Button {
          selectFolder(folder.id, source: currentInteractionSource)
        } label: {
          rowLabel(
            name: folder.name,
            systemImage: "folder",
            paperGlyph: .folder,
            count: count,
            isSelected: activeFolderID == folder.id,
            isEmpty: isEmpty,
            isDropTarget: isDropTarget,
            isFocused: focusedRow == .folder(folder.id) && pointerFocusedRow != .folder(folder.id)
          )
        }
        .buttonStyle(.plain)
        .fleckHoverFill(in: RoundedRectangle(cornerRadius: 6), fill: solidChrome.custom(.hoverFill))
        .background(nativeNoteDropAnchor(.folder(folder.id)))
        .onDrop(of: usesDirectNoteDrop ? [] : [FolderDragPayload.noteType],
          delegate: noteDropDelegate(.folder(folder.id)))
        .modifier(ReorderDragSource(begin: { [folderDrag] in
          guard !isCreatingFolder, editingFolderID == nil, !isCovered(.folder(folder.id)) else {
            return (NSItemProvider(), nil, { _ in })
          }
          let currentIDs = { appState.workspace.folders.map(\.id) }
          let interaction = ReorderInteraction(sourceID: folder.id, originalIDs: currentIDs())
          let value = FolderDragPayload.FolderValue(folderID: folder.id, sessionID: interaction.sessionID)
          let session = ReorderDropSession(folder: value)
          dragSession?.cancel()
          dragSession = session
          folderDrag.prepareFolder(interaction: interaction, session: session, currentIDs: currentIDs,
            workspaceGeneration: { appState.persistenceGeneration },
            move: { commitFolderMove($0, to: $1) },
            finish: { if dragSession === session { dragSession = nil } }, spacing: 3)
          return (FolderDragPayload.folderProvider(folderID: folder.id, sessionID: interaction.sessionID),
            FolderDragPayload.folderPasteboardItem(folderID: folder.id, sessionID: interaction.sessionID), { operation in
            session.end(operation: operation)
            folderDrag.ended(sessionID: session.id, operation: operation)
          })
        }, began: { point in folderDrag.began(at: point) },
          moved: { point in folderDrag.moved(to: point) }, activate: {
          guard !isCovered(.folder(folder.id)) else { return }
          selectFolder(folder.id, source: .pointer)
        }, folderDrag: folderDrag, folderLabel: FolderChipHostState(
          stateOwner: ObjectIdentifier(appState), dropCoordinator: menuWindowDrop.map(ObjectIdentifier.init),
          id: folder.id, name: folder.name,
          count: count, selected: isSelected,
          glassCountInk: glassCountInk,
          focused: focusedRow == .folder(folder.id) && pointerFocusedRow != .folder(folder.id),
          dropTarget: isDropTarget, covered: isCovered(.folder(folder.id)),
          directDrop: usesDirectNoteDrop, theme: theme, font: uiFont, chrome: chromeAppearance,
          activeInteraction: draggedSource != nil || isCreatingFolder || editingFolderID != nil
        )))
        .overlay { nativeNoteDropAnchor(.folder(folder.id), direct: true) }
        .focusable()
        .focused($focusedRow, equals: .folder(folder.id))
        .focusEffectDisabled()
        .contextMenu {
          Button("Move Left", systemImage: "arrow.left") {
            _ = moveFolder(folder.id, offset: leadingFolderOffset)
          }
          Button("Move Right", systemImage: "arrow.right") {
            _ = moveFolder(folder.id, offset: -leadingFolderOffset)
          }
          Button("Rename", systemImage: "pencil") {
            _ = beginRename(folderID: folder.id)
          }
          Button("Delete", systemImage: "trash", role: .destructive) {
            onDelete(folder)
          }
        }
        .accessibilityLabel(folder.name)
        .accessibilityIdentifier("folder-\(folder.id.uuidString)")
        .accessibilityValue(accessibilityValue)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityActions {
          if folders.indices.contains(index + leadingFolderOffset) {
            Button("Move Left") { _ = moveFolder(folder.id, offset: leadingFolderOffset) }
          }
          if folders.indices.contains(index - leadingFolderOffset) {
            Button("Move Right") { _ = moveFolder(folder.id, offset: -leadingFolderOffset) }
          }
        }
        .disabled(isCovered(.folder(folder.id)))
        .allowsHitTesting(!isCovered(.folder(folder.id)))
        .accessibilityHidden(isCovered(.folder(folder.id)))
      }
    }

    private func selectFolder(_ id: UUID?, source: AppInteractionSource) {
      let row = id.map(FocusedRow.folder) ?? .unfiled
      pointerFocusedRow = source == .pointer ? row : nil
      focusedRow = row
      onSelect(id)
    }

    @ViewBuilder
    private func folderEditor(
      label: String,
      accessibilityIdentifier: String
    ) -> some View {
      NativeFolderNameField(
        text: $folderNameDraft,
        isEditing: $isRenamingFolderTextEditing,
        placeholder: label,
        accessibilityIdentifier: accessibilityIdentifier,
        focusRequest: renameFocusRequest,
        onSubmit: { commitFolderEditing() },
        onCancel: { cancelFolderEditing() }
      )
      .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder
    private func rowLabel(
      name: String,
      systemImage: String,
      paperGlyph: NotesPaperIcon.Glyph,
      count: Int,
      isSelected: Bool,
      isEmpty: Bool,
      isDropTarget: Bool = false,
      isFocused: Bool = false,
      showsName: Bool = true,
      revealsName: Bool = false
    ) -> some View {
      let isSolidTrash = solidChrome.isActive && paperGlyph == .folderTrash
      let dropFill = theme.color(.hoverFill)
      let dropInk: Color? = isDropTarget && solidChrome.hasCustomColors([.hoverFill, .textPrimary, .selectionText])
        ? Color(nsColor: solidChrome.readableInk(.textPrimary, on: dropFill)) : nil
      let countInk: Color = if isDropTarget && solidChrome.hasCustomColors([.hoverFill, .caption]) {
        Color(nsColor: solidChrome.readableInk(.caption, on: dropFill))
      } else if isSelected && !isDropTarget && solidChrome.hasCustomColors([.selectionFill, .selectionText]) {
        theme.color(.selectionText)
      } else {
        glassCountInk ?? theme.color(.caption)
      }
      HStack(spacing: 7) {
        NotesPaperIcon(glyph: paperGlyph)
        if !revealsName || showsName {
          Text(name).lineLimit(1)
        }
        if !solidChrome.isActive {
          Spacer(minLength: revealsName && !showsName ? 2 : 4)
        }
        Text(count, format: .number)
          .font(uiFont.font(.caption).monospacedDigit())
          .foregroundStyle(countInk)
      }
      .padding(.leading, isSolidTrash ? 7 : 8)
      .padding(.trailing, 8)
      .padding(.vertical, solidChrome.isActive ? 0 : 5)
      .frame(minHeight: solidChrome.isActive ? 27 : 24)
      .background(
        isDropTarget
          ? dropFill
          : (isSelected ? theme.color(.selectionFill) : .clear),
        in: RoundedRectangle(cornerRadius: 6)
      )
      .foregroundStyle(dropInk ?? (isSelected ? theme.color(.selectionText) : theme.color(.textPrimary)))
      .contentShape(RoundedRectangle(cornerRadius: 6))
      .fleckNeutralControlOutline(
        isFocused: isFocused && (solidChrome.isActive || !isSelected),
        cornerRadius: 6
      )
      .accessibilityHint(isEmpty ? "Empty folder" : "")
    }

    private func noteDropDelegate(_ target: NoteDropTarget) -> NoteDropDelegate {
      NoteDropDelegate(
        target: target,
        draggedSource: $noteDrag.source,
        dropTarget: $noteDropTarget,
        canAccept: { expectedSource, targetFolderID in
          canHighlightNoteDrop(
            expectedSource: expectedSource,
            targetFolderID: targetFolderID
          )
        },
        perform: { providers, targetFolderID, expectedSource in
          handleNoteDrop(
            providers,
            targetFolderID: targetFolderID,
            expectedSource: expectedSource
          )
        }
      )
    }

    @ViewBuilder
    private func nativeNoteDropAnchor(_ target: NoteDropTarget, direct: Bool = false) -> some View {
      if direct ? usesDirectNoteDrop : menuWindowDrop != nil {
        MenuWindowFolderDropAnchor(
          coordinator: direct ? nil : menuWindowDrop,
          canAccept: { data, _ in
            guard let source = FolderDragPayload.noteValue(from: data) else { return false }
            return canHighlightNoteDrop(
              expectedSource: source,
              targetFolderID: target.folderID
            )
          },
          perform: { data, _ in
            guard let source = FolderDragPayload.noteValue(from: data) else { return false }
            return handleNoteDrop(
              data,
              targetFolderID: target.folderID,
              expectedSource: source
            )
          },
          setHovered: { hovered in
            if hovered && !isCovered(target) {
              if noteDropTarget != target { noteDropTarget = target }
            } else if noteDropTarget == target {
              noteDropTarget = nil
            }
          }
        )
      }
    }

    private func isNoteDropTarget(_ target: NoteDropTarget) -> Bool {
      guard let draggedSource else { return false }
      return noteDropTarget == target
        && canHighlightNoteDrop(
          expectedSource: draggedSource,
          targetFolderID: target.folderID
        )
    }

    private func canHighlightNoteDrop(
      expectedSource: NoteDropSource,
      targetFolderID: UUID?
    ) -> Bool {
      let target = targetFolderID.map(NoteDropTarget.folder) ?? .unfiled
      guard !isCovered(target) else { return false }
      guard draggedSource == expectedSource, dragSession?.id == expectedSource.dragSessionID,
        dragSession?.canAcceptDrop == true else { return false }
      return NoteDropPresentation.isValidTarget(
        draggedSource: expectedSource,
        targetFolderID: targetFolderID,
        notes: appState.workspace.notes,
        validTargetFolderIDs: Set(appState.workspace.folders.map(\.id))
      )
    }

    private var unfiledAccessibilityValue: String {
      let count = noteCounts[nil] ?? 0
      var parts = ["\(count) notes"]
      if activeFolderID == nil { parts.append("Selected") }
      if count == 0 { parts.append("Empty") }
      if isUnfiledCompact { parts.append("Compact") }
      if isNoteDropTarget(.unfiled) { parts.append("Drop target") }
      return parts.joined(separator: ", ")
    }

    /// The chevron is painted only while the Unfiled row is under attention —
    /// the pointer is over it, or keyboard focus sits on the row or the chevron.
    /// Its 28pt slot belongs to the chevron: an unpainted slot takes no width, so
    /// the folder chips beside it close the gap instead of leaving dead space, and
    /// the reflow animates so it reads as deliberate rather than a jolt. A name
    /// edit freezes the painted state through `frozenUnfiledDisclosure` so the
    /// chevron does not blink out mid-typing.
    private var showsUnfiledDisclosure: Bool {
      isUnfiledHovered || focusedRow == .unfiled || isUnfiledDisclosureFocused
    }

    private func setUnfiledCompact(
      _ compact: Bool,
      source: AppInteractionSource = .keyboard
    ) {
      unfiledInteractionSource = source
      appState.updatePreferences { $0.isUnfiledCompact = compact }
    }

    private var motion: AppMotion {
      AppMotion(reduceMotion: reduceMotion)
    }

    private var overflowPresentation: FolderNavigatorOverflowPresentation {
      FolderNavigatorOverflowPresentation(
        contentWidth: folderContentWidth,
        referenceWidth: max(preTrashBandWidth - (rowFrames[.unfiled]?.width ?? 0) - 32, 0)
      )
    }

    private var showsOverflowRail: Bool {
      frozenOverflow ?? overflowPresentation.overflows
    }

    private var reservedRailWidth: CGFloat {
      showsOverflowRail ? FolderNavigatorOverflowPresentation.railWidth : 0
    }

    private var trimmedFolderName: String {
      folderNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var maskPresentation: FolderNavigatorMaskPresentation {
      FolderNavigatorMaskPresentation(bandWidth: preTrashBandWidth)
    }

    private var composerLeadingX: CGFloat {
      maskPresentation.leadingWidth
    }

    private var isFolderTextInputActive: Bool {
      if isCreatingFolder { return isNewFolderTextEditing }
      guard editingFolderID != nil else { return false }
      return isRenamingFolderTextEditing
    }

    private var currentInteractionSource: AppInteractionSource {
      guard let event = NSApp.currentEvent,
        [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp].contains(event.type)
      else { return .keyboard }
      return .pointer
    }

    private var composerTransition: AnyTransition {
      guard folderCreationSource == .pointer else { return .identity }
      if reduceMotion { return .opacity.animation(motion.state) }
      return .opacity.combined(with: .offset(x: motion.offset))
    }

    private func folderCreationAnimation(for source: AppInteractionSource) -> Animation? {
      switch source {
      case .keyboard:
        return nil
      case .pointer:
        return reduceMotion ? nil : .smooth(duration: 0.22, extraBounce: 0)
      case .programmatic:
        return reduceMotion ? nil : motion.state
      }
    }

    private var folderMorphAnimation: Animation? {
      reduceMotion ? nil : .smooth(duration: 0.22, extraBounce: 0)
    }

    private func beginNewFolder(source: AppInteractionSource) {
      guard !isCreatingFolder else { return }
      editingFolderID = nil
      isRenamingFolderTextEditing = false
      folderNameDraft = ""
      folderCreationSource = source
      frozenOverflow = overflowPresentation.overflows
      frozenUnfiledDisclosure = showsUnfiledDisclosure
      focusedRowBeforeComposition = focusedRow
      wasUnfiledDisclosureFocusedBeforeComposition = isUnfiledDisclosureFocused
      noteDropTarget = nil
      folderDrag.cancel()
      withAnimation(folderCreationAnimation(for: source)) {
        isCreatingFolder = true
        focusedRow = .newFolder
      }
    }

    private func beginRename(folderID: UUID? = nil) -> Bool {
      let id: UUID?
      if let folderID {
        id = folderID
      } else if case .folder(let focusedID) = focusedRow {
        id = focusedID
      } else {
        id = nil
      }
      guard let id,
        !isCovered(.folder(id)),
        let folder = appState.workspace.folders.first(where: { $0.id == id })
      else { return false }
      folderDrag.cancel()
      isCreatingFolder = false
      isNewFolderTextEditing = false
      frozenOverflow = nil
      frozenUnfiledDisclosure = nil
      focusedRowBeforeComposition = nil
      wasUnfiledDisclosureFocusedBeforeComposition = false
      isRenamingFolderTextEditing = false
      editingFolderID = id
      folderNameDraft = folder.name
      return true
    }

    private func commitFolderEditing(
      source: AppInteractionSource = .keyboard,
      preservingFocus: Bool = false
    ) {
      guard !trimmedFolderName.isEmpty else {
        if preservingFocus, editingFolderID != nil {
          focusedRow = nil
          renameFocusRequest &+= 1
        }
        return
      }
      do {
        var actionFolderID: UUID?
        if isCreatingFolder {
          _ = try appState.createFolder(named: folderNameDraft)
        } else if let editingFolderID {
          try appState.renameFolder(id: editingFolderID, name: folderNameDraft)
          actionFolderID = editingFolderID
        }
        appState.folderActionSucceeded(folderID: actionFolderID)
        if preservingFocus {
          editingFolderID = nil
          isRenamingFolderTextEditing = false
          folderNameDraft = ""
        } else {
          cancelFolderEditing(source: source)
        }
      } catch {
        appState.folderActionFailed(
          "Could not update folder: \(String(describing: error))",
          folderID: isCreatingFolder ? nil : editingFolderID
        )
        if preservingFocus, editingFolderID != nil {
          focusedRow = nil
          renameFocusRequest &+= 1
        }
      }
    }

    private func cancelFolderEditing(source: AppInteractionSource = .keyboard) {
      editingFolderID = nil
      isRenamingFolderTextEditing = false
      guard isCreatingFolder else {
        folderNameDraft = ""
        focusedRow = nil
        return
      }
      folderCreationSource = source
      isNewFolderTextEditing = false
      var transaction = Transaction(animation: folderCreationAnimation(for: source))
      transaction.disablesAnimations = source == .keyboard
      transaction.addAnimationCompletion(criteria: .logicallyComplete) {
        guard !isCreatingFolder else { return }
        frozenOverflow = nil
        frozenUnfiledDisclosure = nil
        focusedRowBeforeComposition = nil
        wasUnfiledDisclosureFocusedBeforeComposition = false
      }
      withTransaction(transaction) {
        isCreatingFolder = false
        folderNameDraft = ""
        focusedRow = focusedRowBeforeComposition
        isUnfiledDisclosureFocused = wasUnfiledDisclosureFocusedBeforeComposition
      }
    }

    private func rowFrameReader(for target: NoteDropTarget) -> some View {
      GeometryReader { row in
        Color.clear.preference(
          key: FolderRowFrameKey.self,
          value: [target: row.frame(in: .named("folder-navigator-band"))]
        )
      }
    }

    private func isCovered(_ target: NoteDropTarget) -> Bool {
      guard isCreatingFolder else { return false }
      return FolderNavigatorOcclusionPresentation(composerLeadingX: composerLeadingX)
        .covers(rowFrames[target])
    }

    private func activateFocusedRow() {
      switch focusedRow {
      case .unfiled:
        guard !isCovered(.unfiled) else { return }
        onSelect(nil)
      case .folder(let id):
        guard !isCovered(.folder(id)) else { return }
        onSelect(id)
      case .trash:
        onOpenTrash()
      case .newFolder, nil:
        break
      }
    }

    private func moveFocus(_ direction: MoveCommandDirection) {
      let rows: [FocusedRow] = ([FocusedRow.unfiled]
        + appState.workspace.folders.map { .folder($0.id) })
        .filter {
          switch $0 {
          case .unfiled: !isCovered(.unfiled)
          case .folder(let id): !isCovered(.folder(id))
          case .trash, .newFolder: true
          }
        } + [.trash]
      guard !rows.isEmpty else { return }
      pointerFocusedRow = nil
      let currentIndex = focusedRow.flatMap { rows.firstIndex(of: $0) } ?? 0
      focusedRow = rows[
        FolderNavigatorFocus.nextIndex(
          currentIndex: currentIndex,
          direction: direction,
          count: rows.count
        )
      ]
    }

    private func isF2(_ press: KeyPress) -> Bool {
      press.characters.unicodeScalars.contains { $0.value == UInt32(NSF2FunctionKey) }
    }

    private func handleNoteDrop(
      _ providers: [NSItemProvider],
      targetFolderID: UUID?,
      expectedSource: NoteDropSource
    ) -> Bool {
      noteDropTarget = nil
      let target = targetFolderID.map(NoteDropTarget.folder) ?? .unfiled
      guard !isCovered(target) else { return false }
      defer { if draggedSource == expectedSource { draggedSource = nil } }
      guard draggedSource == expectedSource, let dragSession,
        dragSession.id == expectedSource.dragSessionID
      else { return false }
      let capturedScope = activeFolderID
      return dragSession.acceptNoteTransfer(from: providers, source: expectedSource,
        targetFolderID: targetFolderID,
        currentSourceNotes: { appState.visibleNotes(in: expectedSource.sourceFolderID) },
        validTargetFolderIDs: { Set(appState.workspace.folders.map(\.id)) }
      ) { source, target in
        appState.moveNote(source.noteID, fromFolderID: source.sourceFolderID,
          toFolderID: target, activeFolderID: capturedScope)
      } != nil
    }

    private func handleNoteDrop(
      _ data: Data,
      targetFolderID: UUID?,
      expectedSource: NoteDropSource
    ) -> Bool {
      noteDropTarget = nil
      let target = targetFolderID.map(NoteDropTarget.folder) ?? .unfiled
      guard !isCovered(target) else { return false }
      defer { if draggedSource == expectedSource { draggedSource = nil } }
      guard draggedSource == expectedSource, let dragSession,
        dragSession.id == expectedSource.dragSessionID
      else { return false }
      let capturedScope = activeFolderID
      return dragSession.commitNoteTransferFromDestination(data: data, source: expectedSource,
        targetFolderID: targetFolderID,
        currentSourceNotes: { appState.visibleNotes(in: expectedSource.sourceFolderID) },
        validTargetFolderIDs: { Set(appState.workspace.folders.map(\.id)) }
      ) { source, target in
        appState.moveNote(source.noteID, fromFolderID: source.sourceFolderID,
          toFolderID: target, activeFolderID: capturedScope)
      }
    }

    private struct NoteDropDelegate: DropDelegate {
      let target: NoteDropTarget
      @Binding var draggedSource: NoteDropSource?
      @Binding var dropTarget: NoteDropTarget?
      let canAccept: (NoteDropSource, UUID?) -> Bool
      let perform: ([NSItemProvider], UUID?, NoteDropSource) -> Bool

      private func matchingSource(_ info: DropInfo) -> NoteDropSource? {
        guard let expectedSource = draggedSource,
          info.hasItemsConforming(to: [FolderDragPayload.noteType]),
          canAccept(expectedSource, target.folderID)
        else { return nil }
        return expectedSource
      }

      func validateDrop(info: DropInfo) -> Bool {
        matchingSource(info) != nil
      }

      func dropEntered(info: DropInfo) {
        if matchingSource(info) != nil {
          dropTarget = target
        } else if dropTarget == target {
          dropTarget = nil
        }
      }

      func dropUpdated(info: DropInfo) -> DropProposal? {
        guard matchingSource(info) != nil else { return nil }
        return DropProposal(operation: .move)
      }

      func dropExited(info: DropInfo) {
        if dropTarget == target { dropTarget = nil }
      }

      func performDrop(info: DropInfo) -> Bool {
        guard let expectedSource = matchingSource(info)
        else {
          if dropTarget == target { dropTarget = nil }
          return false
        }
        guard canAccept(expectedSource, target.folderID) else {
          if draggedSource == expectedSource { draggedSource = nil }
          if dropTarget == target { dropTarget = nil }
          return false
        }
        dropTarget = nil
        let accepted = perform(
          info.itemProviders(for: [FolderDragPayload.noteType]),
          target.folderID,
          expectedSource
        )
        if !accepted && draggedSource == expectedSource { draggedSource = nil }
        return accepted
      }
    }

    private var leadingFolderOffset: Int { layoutDirection == .rightToLeft ? 1 : -1 }

    private func moveFolder(_ id: UUID, offset: Int) -> Bool {
      guard !isFolderTextInputActive, !isCovered(.folder(id)),
        let index = appState.workspace.folders.firstIndex(where: { $0.id == id }),
        appState.workspace.folders.indices.contains(index + offset)
      else { return false }
      folderDrag.cancel()
      guard commitFolderMove(id, to: index + offset) else { return false }
      focusedRow = .folder(id)
      return true
    }

    private func commitFolderMove(_ id: UUID, to index: Int) -> Bool {
      do {
        try appState.reorderFolder(id: id, to: index)
        return true
      } catch {
        return false
      }
    }

  }

  struct TrashPanelOverlay: View {
    var controller: WorkspaceSearchController? = nil
    let onDone: () -> Void
    var now: () -> Date = { Date() }
    @StateObject private var standaloneController = WorkspaceSearchController()

    var body: some View {
      let controller = controller ?? standaloneController
      TrashView(
        controller: controller,
        presentationID: controller.presentationID,
        onDone: onDone,
        now: now
      )
      .onAppear { controller.present(kind: .trash) }
    }
  }

  private struct NotesWindowOutline: ViewModifier {
    let outline: Color?
    let glass: FleckGlassSurface?
    let glassStyle: FleckMonochromeGlassStyle

    func body(content: Content) -> some View {
      let shape = RoundedRectangle(cornerRadius: outline == nil && glass == nil ? 0 : 16, style: .circular)
      content
        .clipShape(shape)
        .overlay {
          if let glass {
            shape.strokeBorder(glass.rim(for: glassStyle), lineWidth: 1)
              .allowsHitTesting(false)
              .accessibilityHidden(true)
          } else if let outline {
            shape.strokeBorder(outline, lineWidth: 1)
              .allowsHitTesting(false)
              .accessibilityHidden(true)
          }
        }
    }
  }

  struct FolderDeleteConfirmationOverlay: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    let folder: Folder
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
      ZStack {
        Color.black.opacity(0.28)
          .ignoresSafeArea()
          .accessibilityHidden(true)

        VStack(alignment: .leading, spacing: 16) {
          VStack(alignment: .leading, spacing: 6) {
            Text("Delete \(folder.name)?")
              .fleckUIFont(.headline)
            Text("Notes in this folder move to Unfiled. No notes are deleted.")
              .fleckUIFont(.callout)
              .foregroundStyle(theme.color(.textSecondary))
          }

          HStack {
            Spacer()
            Button("Cancel", role: .cancel, action: onCancel)
              .keyboardShortcut(.cancelAction)
            Button("Delete Folder", role: .destructive, action: onConfirm)
              .keyboardShortcut(.defaultAction)
          }
        }
        .padding(20)
        .frame(maxWidth: 360)
        .fleckThemedSurface(cornerRadius: 14)
        .shadow(radius: 20, y: 8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Delete folder confirmation")
      }
    }
  }

  private struct DeleteConfirmationOverlay: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    let note: Note
    @Binding var dontAskAgain: Bool
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
      ZStack {
        Color.black.opacity(0.28)
          .ignoresSafeArea()

        VStack(alignment: .leading, spacing: 16) {
          VStack(alignment: .leading, spacing: 6) {
            Text("Move “\(note.displayTitle)” to Trash?")
              .fleckUIFont(.headline)
            Text("This note can be restored from Trash for 30 days.")
              .fleckUIFont(.callout)
              .foregroundStyle(theme.color(.textSecondary))
          }

          Toggle("Don't ask me again", isOn: $dontAskAgain)
            .toggleStyle(.checkbox)

          HStack {
            Spacer()
            Button("Cancel", role: .cancel, action: onCancel)
              .keyboardShortcut(.cancelAction)
            Button("Confirm", role: .destructive, action: onConfirm)
              .keyboardShortcut(.defaultAction)
          }
        }
        .padding(20)
        .frame(maxWidth: 360)
        .fleckThemedSurface(cornerRadius: 14)
        .shadow(radius: 20, y: 8)
      }
    }
  }

  func routeFontFamilyAction(
    family: String,
    isTitleFocused: Bool,
    titleMutation: (String) -> Void,
    bodyMutation: (String) -> Void
  ) {
    if isTitleFocused {
      titleMutation(family)
    } else {
      bodyMutation(family)
    }
  }

  struct DictationShortcutHelpRow: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    static let smartCaptureHelp =
      "Say a specific note title to help Fleck choose. "
      + "If it cannot find a clear match, it saves to Inbox."

    let mode: DictationShortcutHelpMode
    let presentation: DictationModifierSettingsPresentation
    let destinationCopy: String
    let onRecovery: () -> Void
    let onDismissGuide: () -> Void
    @State private var showsSmartCaptureHelp = false

    var body: some View {
      HStack(spacing: 8) {
        Image(systemName: presentation.recoveryAction == nil
          ? "keyboard"
          : "keyboard.badge.ellipsis")
          .foregroundStyle(.secondary)
        VStack(alignment: .leading, spacing: 1) {
          Text(presentation.statusCopy)
            .fleckUIFont(.caption)
            .foregroundStyle(theme.color(.caption))
          if let detail = presentation.detailCopy {
            Text(detail)
              .fleckUIFont(.caption)
              .foregroundStyle(theme.color(.caption))
          }
          if mode != .recovery {
            HStack(spacing: 4) {
              Text(destinationCopy)
              Button {
                showsSmartCaptureHelp.toggle()
              } label: {
                Image(systemName: "questionmark.circle")
              }
              .buttonStyle(.plain)
              .accessibilityLabel("About Smart Capture")
              .popover(isPresented: $showsSmartCaptureHelp, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                  Text("Smart Capture")
                    .fleckUIFont(.headline)
                  Text(Self.smartCaptureHelp)
                  Text("Example: “Travel plans.”")
                    .foregroundStyle(theme.color(.textSecondary))
                }
                .fleckUIFont(.callout)
                .frame(width: 280, alignment: .leading)
                .padding(12)
              }
            }
            .fleckUIFont(.caption)
            .foregroundStyle(theme.color(.caption))
          }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        Spacer(minLength: 8)
        if mode.canDismissGuide {
          Button(action: onDismissGuide) {
            Image(systemName: "xmark")
          }
          .buttonStyle(.plain)
          .help("Dismiss shortcut guide")
          .accessibilityLabel("Dismiss shortcut guide")
        } else if mode == .recovery, let title = presentation.recoveryButtonTitle {
          Button(title, action: onRecovery)
            .accessibilityLabel(title)
        }
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 6)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(.quaternary.opacity(0.35))
      .accessibilityElement(children: .contain)
      .accessibilityLabel(presentation.capsuleAccessibilityLabel)
    }
  }

  private struct FormattingBar: View {
    private static let overflowableItems = FormattingToolbarItem.barItems
    private static let normalGrouping = toolbarGrouping(solid: false)
    private static let solidGrouping = toolbarGrouping(solid: true)
    private static let normalMenuGroups = overflowMenuGroups(solid: false)
    private static let solidMenuGroups = overflowMenuGroups(solid: true)

    private enum SeparatorStyle: Hashable {
      case native
      case compact
      case compactWide
    }

    private static func separatorStyle(for item: FormattingToolbarItem, solid: Bool) -> SeparatorStyle {
      guard solid else { return .native }
      return item.rawValue >= FormattingToolbarItem.textStyles.rawValue && item.hasSeparatorBefore
        ? .compactWide : .compact
    }

    private static func toolbarGrouping(solid: Bool) -> FormattingToolbarGrouping {
      var group = 0
      let groups = overflowableItems.enumerated().map { index, item in
        if index > 0, item.hasSeparatorBefore || (solid && (item == .font || item == .fontColor)) {
          group += 1
        }
        return group
      }
      return FormattingToolbarGrouping(groups: groups) {
        separatorStyle(for: overflowableItems[$0], solid: solid)
      }
    }

    private static func overflowMenuGroups(solid: Bool) -> [Int] {
      var group = 0
      return overflowableItems.enumerated().map { index, item in
        if index > 0, item.hasSeparatorBefore, !solid || item == .webLink { group += 1 }
        return group
      }
    }

    private enum PopoverOwner: Equatable {
      case toolbar
      case more
      case control(FormattingToolbarItem)
    }

    private enum PresentedPopover: Identifiable, Equatable {
      case font
      case fontSize
      case foregroundColor
      case backgroundColor
      case webLink
      case noteData

      var id: Int {
        switch self {
        case .font: 1
        case .fontSize: 2
        case .foregroundColor: 3
        case .backgroundColor: 4
        case .webLink: 5
        case .noteData: 6
        }
      }
    }

    private enum FontSizeField: Hashable {
      case direct
      case overflow(UUID?)
    }

    private struct SolidFontSizeEdit {
      let id = UUID()
      let field: FontSizeField
      let noteID: UUID
      let revision: UInt64
      let editorGeneration: UInt64
      let selection: NSRange
      var text: String?
    }

    private struct NoteDataPresentation {
      enum Content {
        case panel(NoteDataPanel.Mode)
        case guidance(String)
      }

      let id = UUID()
      let target: EditorNoteDataTarget
      let content: Content
    }

    @FleckReduceMotion private var reduceMotion
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.font) private var inheritedFont
    @ObservedObject var appState: AppState
    @ObservedObject var commands: EditorCommands
    @ObservedObject var dictationRuntime: NotesDictationRuntime
    let isPinned: Bool
    let glassSurface: FleckGlassSurface?
    let isEditorVisible: Bool
    let isTitleFocused: Bool
    let windowReserve: EdgeInsets
    let onDelete: () -> Void
    @State private var fontPickerTarget: FontPickerTarget?
    @State private var fontPickerIsSearching = false
    @State private var fontSizeText = ""
    @State private var hasUncommittedFontSizeEdit = false
    @State private var isFontSizeHovered = false
    @FocusState private var focusedFontSizeField: FontSizeField?
    @State private var fontSizePickerNoteID: UUID?
    @State private var solidFontSizeEdit: SolidFontSizeEdit?
    @State private var webLinkTarget: EditorWebLinkTarget?
    @State private var noteDataPresentation: NoteDataPresentation?
    @State private var presentedPopover: PresentedPopover?
    @State private var recentColorRevision = 0
    @State private var popoverOwner: PopoverOwner = .toolbar
    @State private var selectedVisibleItems: [Bool]?
    @State private var nativeOverflow = NotesOverflowMenu()
    @State private var wordCountMenu = NotesOverflowMenu()
    @State private var outlineMenu = NotesOverflowMenu()
    #if FLECK_APPLE_DICTATION_ONLY
    @State private var appleDictationError: String?
    #endif

    private var solidChrome: NotesSolidChrome {
      NotesSolidChrome(theme: theme, appearance: appState.preferences.chromeAppearance)
    }

    private var fontSizeFieldWidth: CGFloat { solidChrome.isActive ? 38 : 48 }
    private var toolbarFieldFill: Color {
      solidChrome.toolbarField.opacity(
        glassSurface?.toolbarFieldOpacity(theme: theme, style: appState.preferences.monochromeGlassStyle) ?? 1
      )
    }

    var body: some View {
      MeasuredTrailingToolbarOverflow(
        itemCount: Self.overflowableItems.count,
        spacing: solidChrome.isActive ? 2 : 8,
        minimumTrailingSpacing: solidChrome.isActive ? 4 : 8,
        grouping: solidChrome.isActive ? Self.solidGrouping : Self.normalGrouping,
        onVisibleItemsChange: { visible in
          guard selectedVisibleItems != visible else { return }
          selectedVisibleItems = visible
          cancelNativeMenus()
          if popoverOwner == .more { presentedPopover = nil }
        }
      ) { index, measuring in
        let item = Self.overflowableItems[index]
        if measuring && item.hasFixedIconWidth {
          Color.clear.frame(width: 28, height: 0)
        } else {
          directItem(item, measuring: measuring)
        }
      } separator: { index, _ in
        toolbarSeparator(for: Self.overflowableItems[index])
      } overflow: { hidden, measuring in
        formattingPopover(
          .more, attachedTo: overflowMenu(indices: hidden, measuring: measuring),
          measuring: measuring
        )
      } trailing: { measuring in
        HStack(spacing: solidChrome.isActive ? 2 : 8) {
          if solidChrome.isActive { compactSeparator.padding(.horizontal, 5) }
          directItem(.delete, measuring: measuring)
        }
      }
      .buttonStyle(CrispToolbarButtonStyle(motion: motion))
      .animation(motion.quick, value: commands.isBold)
      .animation(motion.quick, value: commands.isItalic)
      .animation(motion.quick, value: commands.isUnderlined)
      .padding(.horizontal, solidChrome.isActive ? 9 : 16)
      .padding(.vertical, solidChrome.isActive ? 4 : 9)
      .frame(maxWidth: .infinity, alignment: .leading)
      .frame(height: solidChrome.isActive ? 36 : 44)
      .frame(maxWidth: .infinity)
      .modifier(FormattingBarSurface(isPinned: isPinned))
      .background {
        if let glassSurface, glassSurface.isDark {
          glassSurface.formattingBar
        }
      }
      .padding(solidChrome.isActive
        ? solidChrome.windowEdgePadding(horizontal: 11, after: windowReserve)
        : EdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 10))
      .padding(.top, solidChrome.isActive ? 6 : 8)
      .disabled(!isEditorVisible)
      .focusEffectDisabled(!solidChrome.isActive)
      .accessibilityElement(children: .contain)
      .accessibilityLabel("Editor toolbar")
      .accessibilityHidden(!isEditorVisible)
      #if FLECK_APPLE_DICTATION_ONLY
      .alert("Apple Dictation", isPresented: Binding(
        get: { appleDictationError != nil },
        set: { if !$0 { appleDictationError = nil } }
      )) {
        Button("OK", role: .cancel) {}
      } message: {
        Text(appleDictationError ?? "")
      }
      #endif
      .onAppear(perform: syncFontSizeText)
      .onChange(of: commands.currentFontSize) { _, _ in syncFontSizeText() }
      .onChange(of: commands.isFontSizeMixed) { _, _ in syncFontSizeText() }
      .onChange(of: appState.selectedNote) { oldNote, newNote in
        if oldNote?.id != newNote?.id
          || (oldNote?.revision != newNote?.revision && !appState.isQuietlyAnnounced(newNote))
        {
          cancelNativeMenus()
        }
        if oldNote?.id != newNote?.id {
          presentedPopover = nil
        }
        dismissInvalidFontPicker()
        dismissInvalidFontSizePicker()
        dismissWebLinkEditor()
        dismissStaleNoteDataPanel()
      }
      .onChange(of: isEditorVisible) { _, isVisible in
        if !isVisible { cancelNativeMenus() }
        if !isVisible {
          presentedPopover = nil
        }
        dismissInvalidFontPicker()
        dismissInvalidFontSizePicker()
        dismissWebLinkEditor()
        dismissStaleNoteDataPanel()
      }
      .onChange(of: presentedPopover) { oldPopover, newPopover in
        if oldPopover == .font, newPopover != .font {
          fontPickerTarget = nil
          fontPickerIsSearching = false
        }
        if oldPopover == .fontSize, newPopover != .fontSize { fontSizePickerNoteID = nil }
        if oldPopover == .webLink, newPopover != .webLink { webLinkTarget = nil }
        if oldPopover == .noteData, newPopover != .noteData { noteDataPresentation = nil }
      }
      .onChange(of: commands.areBodyCommandsBlocked) { _, blocked in
        guard blocked else { return }
        if !solidChrome.isActive { focusedFontSizeField = nil }
        webLinkTarget?.cancel()
        if presentedPopover == .webLink { presentedPopover = nil }
        if presentedPopover == .noteData { presentedPopover = nil }
      }
      .onChange(of: bodyCommandDisabled) { _, _ in
        if solidChrome.isActive { dismissInvalidFontSizePicker() }
      }
      .onChange(of: fontSizeIsDirect) { _, _ in
        if solidChrome.isActive { dismissInvalidFontSizePicker() }
      }
      .onChange(of: appState.preferences.chromeAppearance) { _, _ in
        cancelNativeMenus()
        presentedPopover = nil
      }
    }

    @ViewBuilder
    private func toolbarSeparator(for item: FormattingToolbarItem) -> some View {
      switch Self.separatorStyle(for: item, solid: solidChrome.isActive) {
      case .native:
        Divider().frame(height: 15)
      case .compact:
        compactSeparator.padding(.horizontal, 5)
      case .compactWide:
        compactSeparator.padding(.horizontal, 6)
      }
    }

    private var compactSeparator: some View {
      Rectangle()
        .fill(solidChrome.separator)
        .frame(width: 1, height: 16)
        .accessibilityHidden(true)
    }

    private func showPopover(_ popover: PresentedPopover, from owner: PopoverOwner) {
      popoverOwner = owner
      presentedPopover = popover
    }

    private func popoverBinding(for owner: PopoverOwner) -> Binding<PresentedPopover?> {
      Binding {
        popoverOwner == owner ? presentedPopover : nil
      } set: {
        if popoverOwner == owner { presentedPopover = $0 }
      }
    }

    @ViewBuilder
    private func formattingPopover<Trigger: View>(
      _ owner: PopoverOwner, attachedTo trigger: Trigger, measuring: Bool
    ) -> some View {
      if !measuring {
        trigger.background {
          NotesAnchoredPanel(
            item: popoverBinding(for: owner), chrome: solidChrome, theme: theme,
            glassSurface: popoverOwner == owner && presentedPopover == .font ? glassSurface : nil,
            followsThemeAppearance: true
          ) { popover in
            popoverContent(popover)
          }
          .allowsHitTesting(false)
          .accessibilityHidden(true)
        }
        .onDisappear {
          if popoverOwner == owner { presentedPopover = nil }
        }
      } else {
        trigger
      }
    }

    @ViewBuilder
    private func directItem(_ item: FormattingToolbarItem, measuring: Bool) -> some View {
      switch item {
      case .dictation:
        dictationButton
      case .undo:
        Button {
          guard isEditorVisible else { return }
          #if FLECK_APPLE_DICTATION_ONLY
          commands.undo()
          #else
          dictationRuntime.performUndoCommand(from: commands)
          #endif
        } label: {
          ToolbarIconLabel(
            systemImage: "arrow.uturn.backward", paperGlyph: solidChrome.isActive ? .undo : nil
          )
        }
        .accessibilityLabel("Undo")
        .keyboardShortcut(measuring ? nil : KeyboardShortcut("z"))
        .disabled(!commands.canPerformEditorHistoryCommand)
      case .redo:
        Button {
          guard isEditorVisible else { return }
          #if FLECK_APPLE_DICTATION_ONLY
          commands.redo()
          #else
          dictationRuntime.performRedoCommand(from: commands)
          #endif
        } label: {
          ToolbarIconLabel(
            systemImage: "arrow.uturn.forward", paperGlyph: solidChrome.isActive ? .redo : nil
          )
        }
        .accessibilityLabel("Redo")
        .keyboardShortcut(measuring ? nil : KeyboardShortcut("z", modifiers: [.command, .shift]))
        .disabled(!commands.canPerformEditorHistoryCommand)
      case .bold:
        Button {
          guard isEditorVisible else { return }
          commands.toggleBold()
        } label: {
          ToolbarIconLabel(
            systemImage: "bold", isActive: commands.isBold,
            paperGlyph: solidChrome.isActive ? .bold : nil
          )
        }
        .accessibilityLabel("Bold")
        .accessibilityValue(
          formattingStateValue(isOn: commands.isBold, isMixed: commands.isBoldMixed)
        )
        .keyboardShortcut(measuring ? nil : KeyboardShortcut("b"))
        .disabled(bodyCommandDisabled)
      case .italic:
        Button {
          guard isEditorVisible else { return }
          commands.toggleItalic()
        } label: {
          ToolbarIconLabel(
            systemImage: "italic", isActive: commands.isItalic,
            paperGlyph: solidChrome.isActive ? .italic : nil
          )
        }
        .accessibilityLabel("Italic")
        .accessibilityValue(
          formattingStateValue(isOn: commands.isItalic, isMixed: commands.isItalicMixed)
        )
        .keyboardShortcut(measuring ? nil : KeyboardShortcut("i"))
        .disabled(bodyCommandDisabled)
      case .underline:
        Button {
          guard isEditorVisible else { return }
          commands.toggleUnderline()
        } label: {
          ToolbarIconLabel(
            systemImage: "underline", isActive: commands.isUnderlined,
            paperGlyph: solidChrome.isActive ? .underline : nil
          )
        }
        .accessibilityLabel("Underline")
        .accessibilityValue(
          formattingStateValue(isOn: commands.isUnderlined, isMixed: commands.isUnderlineMixed)
        )
        .keyboardShortcut(measuring ? nil : KeyboardShortcut("u"))
        .disabled(bodyCommandDisabled)
      case .strikethrough:
        Button {
          guard isEditorVisible else { return }
          commands.toggleStrikethrough()
        } label: {
          ToolbarIconLabel(
            systemImage: "strikethrough", isActive: commands.isStrikethrough,
            paperGlyph: solidChrome.isActive ? .strikethrough : nil
          )
        }
        .accessibilityLabel("Strikethrough")
        .accessibilityValue(
          formattingStateValue(
            isOn: commands.isStrikethrough,
            isMixed: commands.isStrikethroughMixed
          )
        )
        .disabled(bodyCommandDisabled)
      case .font:
        formattingPopover(.control(.font), attachedTo: fontButton, measuring: measuring)
      case .fontSize:
        if measuring {
          Color.clear.frame(width: fontSizeFieldWidth, height: 0)
        } else {
          fontSizeField().disabled(bodyCommandDisabled)
        }
      case .fontColor:
        formattingPopover(.control(.fontColor), attachedTo: foregroundColorButton, measuring: measuring)
      case .highlight:
        formattingPopover(.control(.highlight), attachedTo: backgroundColorButton, measuring: measuring)
      case .bullets:
        bulletsButton
      case .numbers:
        numbersButton
      case .checklist:
        Button {
          guard isEditorVisible else { return }
          commands.applyList(.checklist)
        } label: {
          ToolbarIconLabel(systemImage: "checklist", paperGlyph: solidChrome.isActive ? .checklist : nil)
        }
        .accessibilityLabel("Checklist")
        .disabled(bodyCommandDisabled)
      case .textStyles, .text, .paragraph:
        directFormattingMenu(item)
      case .webLink:
        formattingPopover(
          .control(.webLink),
          attachedTo: toolButton("Web Link", systemImage: "link", glyph: .webLink) {
            presentWebLinkEditor(from: .control(.webLink))
          },
          measuring: measuring
        )
      case .noteLink:
        toolButton("Link to Note", systemImage: "doc.text", glyph: .noteLink) {
          requestNoteLink(fromOverflow: false)
        }
      case .insertTable, .editTable, .tableChart:
        let (title, systemImage, glyph, action): (String, String, NotesPaperIcon.Glyph, EditorNoteDataTarget.Action) =
          switch item {
          case .insertTable: ("Insert Table", "tablecells", .insertTable, .insert)
          case .editTable: ("Edit Table", "tablecells.badge.ellipsis", .editTable, .edit)
          default: ("Table Chart", "chart.bar", .tableChart, .chart)
          }
        formattingPopover(
          .control(item),
          attachedTo: toolButton(title, systemImage: systemImage, glyph: glyph) {
            presentNoteData(action, afterOverflow: false, from: .control(item))
          },
          measuring: measuring
        )
      case .find:
        toolButton("Find in Note", systemImage: "magnifyingglass", glyph: .find) {
          _ = commands.performFind(.showFind)
        }
      case .replace:
        toolButton("Replace in Note", systemImage: "arrow.left.arrow.right", glyph: .replace) {
          _ = commands.performFind(.showReplace)
        }
      case .findNext:
        toolButton("Find Next", systemImage: "chevron.down", glyph: .findNext) {
          _ = commands.performFind(.nextMatch)
        }
      case .findPrevious:
        toolButton("Find Previous", systemImage: "chevron.up", glyph: .findPrevious) {
          _ = commands.performFind(.previousMatch)
        }
      case .image:
        toolButton("Image", systemImage: "photo", glyph: .image) {
          presentImagePicker(fromOverflow: false)
        }
        .disabled(!commands.canInsertImages)
      case .attachment:
        toolButton("Attachment", systemImage: "paperclip", glyph: .attachment) {
          presentAttachmentPicker(fromOverflow: false)
        }
      case .divider:
        toolButton("Divider", systemImage: "minus", glyph: .divider) { _ = commands.insertDivider() }
      case .codeBlock:
        toolButton("Code Block", systemImage: "chevron.left.forwardslash.chevron.right", glyph: .codeBlock) {
          _ = commands.insertCodeBlock()
        }
      case .callout:
        toolMenu("Callout", systemImage: "exclamationmark.bubble", glyph: .callout,
          items: insertChoices(item, fromOverflow: false))
      case .math:
        toolMenu("Math", systemImage: "sum", glyph: .math, items: insertChoices(item, fromOverflow: false))
      case .footnote:
        toolButton("Footnote", systemImage: "textformat.superscript", glyph: .footnote) {
          _ = commands.insertFootnote()
        }
      case .dateTime:
        toolMenu("Date and Time", systemImage: "calendar", glyph: .dateTime,
          items: insertChoices(item, fromOverflow: false))
      case .tag:
        toolButton("Tag", systemImage: "number", glyph: .tag) { _ = commands.insertTag() }
      case .emoji:
        toolButton("Emoji and Symbols", systemImage: "face.smiling", glyph: .emoji) {
          _ = commands.showEmojiAndSymbols()
        }
      case .wordCount:
        onDemandMenuButton("Word Count", systemImage: "textformat.123", glyph: .wordCount,
          menu: wordCountMenu, measuring: measuring) { wordCountItems() }
      case .outline:
        onDemandMenuButton("Document Outline", systemImage: "list.bullet.indent", glyph: .outline,
          menu: outlineMenu, measuring: measuring) { outlineItems(fromOverflow: false) }
      case .delete:
        Button(role: .destructive) {
          guard isEditorVisible else { return }
          onDelete()
        } label: {
          ToolbarIconLabel(systemImage: "trash", paperGlyph: solidChrome.isActive ? .editorTrash : nil)
        }
        .accessibilityLabel("Delete")
      }
    }

    #if FLECK_APPLE_DICTATION_ONLY
    private var appleDictationLabel: String {
      guard dictationRuntime.owns(commands) else { return "Start Apple Dictation" }
      switch dictationRuntime.phase {
      case .idle: return "Start Apple Dictation"
      case .starting: return "Starting Apple Dictation"
      case .listening: return "Finish Apple Dictation"
      case .finishing: return "Finishing Apple Dictation"
      case .cancelling: return "Cancelling Apple Dictation"
      }
    }

    private var canToggleAppleDictation: Bool {
      isEditorVisible && !isTitleFocused
        && (!dictationRuntime.isBusy
          || dictationRuntime.owns(commands) && dictationRuntime.phase == .listening)
    }

    private var canCancelAppleDictation: Bool {
      dictationRuntime.owns(commands)
        && (dictationRuntime.phase == .starting || dictationRuntime.phase == .listening)
    }
    #endif

    private var dictationButton: some View {
      #if FLECK_APPLE_DICTATION_ONLY
      Button(action: performDictationPrimaryAction) {
        let listening = dictationRuntime.owns(commands) && dictationRuntime.phase == .listening
        ToolbarIconLabel(
          systemImage: listening ? "waveform" : "mic",
          isActive: listening,
          paperGlyph: solidChrome.isActive && !listening ? .microphone : nil
        )
      }
      .disabled(!canToggleAppleDictation && !canCancelAppleDictation)
      .contextMenu {
        if canCancelAppleDictation {
          Button("Cancel Apple Dictation", role: .destructive) {
            Task { await dictationRuntime.cancel(for: commands) }
          }
        }
      }
      .accessibilityLabel(appleDictationLabel)
      .accessibilityIdentifier("notes-apple-dictation")
      .accessibilityAction(named: Text("Cancel Apple Dictation")) {
        guard canCancelAppleDictation else { return }
        Task { await dictationRuntime.cancel(for: commands) }
      }
      .help(appleDictationLabel)
      #else
      Menu {
        Button("Cancel Dictation", role: .destructive) {
          guard isEditorVisible else { return }
          Task { await dictationRuntime.cancel() }
        }
        .disabled(!dictationRuntime.canCancel)
      } label: {
        ToolbarIconLabel(
          systemImage: dictationRuntime.microphoneSymbol,
          isActive: dictationRuntime.isListening,
          paperGlyph: solidChrome.isActive && !dictationRuntime.isListening ? .microphone : nil
        )
      } primaryAction: {
        performDictationPrimaryAction()
      }
      .accessibilityLabel(dictationRuntime.microphoneHelp)
      .accessibilityAction(named: Text("Cancel Dictation")) {
        guard isEditorVisible else { return }
        Task { await dictationRuntime.cancel() }
      }
      .help(dictationRuntime.microphoneHelp)
      #endif
    }

    private var fontButton: some View {
      Button { presentFontPicker(from: .control(.font)) } label: {
        HStack(spacing: 5) {
          Text(fontFamilyDisplay).lineLimit(1).truncationMode(.tail)
          Spacer(minLength: 4)
          NotesPaperIcon(glyph: .fontDisclosure)
        }
        .foregroundStyle(solidChrome.toolbarFieldInk)
        .environment(\.notesIconSurface, .toolbarField)
        .font(solidChrome.isActive ? .system(size: 12) : inheritedFont)
        .padding(.horizontal, solidChrome.isActive ? 8 : 0)
        .frame(width: solidChrome.isActive ? 110 : 112, height: solidChrome.isActive ? 28 : nil)
        .background(
          toolbarFieldFill,
          in: RoundedRectangle(cornerRadius: 5)
        )
        .contentShape(Rectangle())
      }
      .help("Font: \(fontFamilyDisplay)")
      .accessibilityLabel("Font")
      .accessibilityValue(fontFamilyDisplay)
    }

    private var foregroundColorButton: some View {
      colorSplitButton(.text)
    }

    private var backgroundColorButton: some View {
      colorSplitButton(.highlight)
    }

    private func colorSplitButton(_ kind: FleckTextColorKind) -> some View {
      let popover: PresentedPopover = kind == .text ? .foregroundColor : .backgroundColor
      let owner: PopoverOwner = .control(kind == .text ? .fontColor : .highlight)
      let barHex = repeatColorHex(kind)
      let color = kind == .text ? commands.currentForegroundColor : commands.currentBackgroundColor
      let isMixed = kind == .text ? commands.isForegroundColorMixed : commands.isBackgroundColorMixed
      return FleckColorSplitButton(
        kind: kind,
        isMenuOpen: presentedPopover == popover,
        currentValue: colorAccessibilityValue(
          color: color, isMixed: isMixed, emptyName: kind == .text ? "Automatic" : "No Highlight"
        ),
        onApply: {
          guard isEditorVisible else { return }
          applyTextColor(kind, hex: barHex, recordsRecent: true)
        },
        onOpenMenu: {
          guard isEditorVisible else { return }
          showPopover(popover, from: owner)
        }
      ) {
        if kind == .text {
          FleckFontColorIcon(barColor: barHex.map(FleckColorGrid.color))
        } else {
          NotesPaperIcon(glyph: .highlighter, highlightInk: barHex.map(FleckColorGrid.color))
        }
      }
      .accessibilityElement(children: .contain)
      .disabled(bodyCommandDisabled)
    }

    private func repeatColorHex(_ kind: FleckTextColorKind) -> String? {
      _ = recentColorRevision
      return FleckRecentColors(kind: kind).lastUsed ?? kind.fallbackHex
    }

    private func applyTextColor(_ kind: FleckTextColorKind, hex: String?, recordsRecent: Bool) {
      let color = hex.flatMap { FleckColorHex.nsColor(from: $0) }
      if kind == .text {
        commands.applyForegroundColor(color)
      } else {
        commands.applyBackgroundColor(color)
      }
      if recordsRecent, let hex { FleckRecentColors(kind: kind).record(hex) }
      recentColorRevision += 1
    }

    private var bulletsButton: some View {
      Menu {
        NotesNativeMenuItems(items: listMenuItems(.bullets, includeAutomatic: false))
      } label: {
        ToolbarIconLabel(systemImage: "list.bullet", paperGlyph: solidChrome.isActive ? .bullets : nil)
      } primaryAction: {
        guard isEditorVisible else { return }
        commands.applyAutomaticList(.bullets)
      }
      .accessibilityLabel("Bullets")
      .disabled(bodyCommandDisabled)
    }

    private var numbersButton: some View {
      Menu {
        NotesNativeMenuItems(items: listMenuItems(.numbers, includeAutomatic: false))
      } label: {
        ToolbarIconLabel(systemImage: "list.number", paperGlyph: solidChrome.isActive ? .numbers : nil)
      } primaryAction: {
        guard isEditorVisible else { return }
        commands.applyAutomaticList(.numbers)
      }
      .accessibilityLabel("Numbers")
      .disabled(bodyCommandDisabled)
    }

    /// A native menu of fixed insert choices (callout kinds, math kinds, date formats).
    private func toolMenu(
      _ title: String, systemImage: String, glyph: NotesPaperIcon.Glyph, items: [NotesCascadeItem?]
    ) -> some View {
      Menu {
        NotesNativeMenuItems(items: items)
      } label: {
        ToolbarIconLabel(systemImage: systemImage, paperGlyph: solidChrome.isActive ? glyph : nil)
      }
      .menuIndicator(.hidden)
      .accessibilityLabel(title)
      .help(title)
      .disabled(bodyCommandDisabled)
    }

    /// A native menu whose items are computed only when it is clicked, never while typing.
    private func onDemandMenuButton(
      _ title: String, systemImage: String, glyph: NotesPaperIcon.Glyph, menu: NotesOverflowMenu,
      measuring: Bool, items: @escaping () -> [NotesCascadeItem?]
    ) -> some View {
      Button {
        guard !measuring, isEditorVisible, !bodyCommandDisabled, let note = appState.selectedNote else { return }
        presentedPopover = nil
        let editor = commands.textView
        let selection = editor?.selectedRange()
        menu.present(items(), title: title) {
          appState.selectedNote?.id == note.id && appState.selectedNote?.revision == note.revision
            && commands.textView === editor && commands.textView?.selectedRange() == selection
        }
      } label: {
        ToolbarIconLabel(systemImage: systemImage, paperGlyph: solidChrome.isActive ? glyph : nil)
      }
      .background {
        if !measuring {
          NotesOverflowMenuAnchor(menu: menu)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
      }
      .accessibilityLabel(title)
      .help(title)
      .disabled(bodyCommandDisabled)
    }

    private func insertChoices(_ item: FormattingToolbarItem, fromOverflow: Bool) -> [NotesCascadeItem?] {
      let perform = { (command: @escaping () -> Void) in
        if fromOverflow { performOverflowAction(command) } else if isEditorVisible {
          presentedPopover = nil
          command()
        }
      }
      switch item {
      case .callout:
        return EditorCalloutKind.allCases.map { kind in
          NotesCascadeItem(kind.rawValue) { perform { _ = commands.insertCallout(kind) } }
        }
      case .math:
        return EditorMathKind.allCases.map { kind in
          NotesCascadeItem(kind.rawValue) { perform { _ = commands.insertMath(kind) } }
        }
      default:
        return EditorDateTimeFormat.allCases.map { format in
          NotesCascadeItem(format.rawValue) { perform { _ = commands.insertDateTime(format) } }
        }
      }
    }

    private func wordCountItems() -> [NotesCascadeItem?] {
      let count = commands.wordCount()
      let scope = count.isSelection ? " selected" : ""
      func row(_ value: Int, _ one: String, _ many: String) -> NotesCascadeItem {
        NotesCascadeItem("\(value.formatted()) \(value == 1 ? one : many)\(scope)", isEnabled: false) {}
      }
      return [
        row(count.words, "word", "words"),
        row(count.characters, "character", "characters"),
        row(count.charactersExcludingSpaces, "character without spaces", "characters without spaces"),
        row(count.paragraphs, "paragraph", "paragraphs"),
        NotesCascadeItem("\(count.readingMinutes) min read", isEnabled: false) {},
      ]
    }

    private func outlineItems(fromOverflow: Bool) -> [NotesCascadeItem?] {
      let entries = commands.documentOutline()
      guard !entries.isEmpty else { return [NotesCascadeItem("No Headings", isEnabled: false) {}] }
      return entries.map { entry in
        NotesCascadeItem(entry.title.isEmpty ? "Untitled" : entry.title, indentationLevel: max(0, entry.level - 1)) {
          if fromOverflow { performOverflowAction { commands.revealOutlineEntry(entry) } }
          else if isEditorVisible { commands.revealOutlineEntry(entry) }
        }
      }
    }

    private func toolButton(
      _ title: String, systemImage: String, glyph: NotesPaperIcon.Glyph,
      action: @escaping () -> Void
    ) -> some View {
      Button {
        guard isEditorVisible, !bodyCommandDisabled else { return }
        presentedPopover = nil
        action()
      } label: {
        ToolbarIconLabel(systemImage: systemImage, paperGlyph: solidChrome.isActive ? glyph : nil)
      }
      .accessibilityLabel(title)
      .help(title)
      .disabled(bodyCommandDisabled)
    }

    private func overflowMenu(indices: [Int], measuring: Bool) -> some View {
      Button {
        if !measuring { openOverflowMenu(indices) }
      } label: {
        FormattingOverflowLabel()
          .background {
            if solidChrome.isActive && popoverOwner == .more && presentedPopover != nil {
              RoundedRectangle(cornerRadius: 5)
                .fill(solidChrome.popoverSelection)
            }
          }
      }
      .background {
        if !measuring {
          NotesOverflowMenuAnchor(menu: nativeOverflow)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
      }
      .accessibilityLabel("More formatting")
      .onKeyPress(.downArrow) {
        guard !measuring, isEditorVisible else { return .ignored }
        openOverflowMenu(indices)
        return .handled
      }
    }

    private func cancelNativeMenus() {
      nativeOverflow.cancel()
      wordCountMenu.cancel()
      outlineMenu.cancel()
    }

    private func openOverflowMenu(_ indices: [Int]) {
      guard isEditorVisible, let note = appState.selectedNote else { return }
      if popoverOwner == .more, presentedPopover != nil {
        presentedPopover = nil
        return
      }
      presentedPopover = nil
      let visibleItems = selectedVisibleItems
      let editor = commands.textView
      let selection = editor?.selectedRange()
      nativeOverflow.present(overflowItems(indices)) {
        appState.selectedNote?.id == note.id && appState.selectedNote?.revision == note.revision
          && selectedVisibleItems == visibleItems && commands.textView === editor
          && commands.textView?.selectedRange() == selection
      }
    }

    @ViewBuilder
    private func popoverContent(_ popover: PresentedPopover) -> some View {
      switch popover {
      case .font:
        fontPickerContent
      case .fontSize:
        fontSizePickerContent
      case .foregroundColor:
        foregroundColorPickerContent
      case .backgroundColor:
        backgroundColorPickerContent
      case .webLink:
        webLinkPickerContent
      case .noteData:
        noteDataContent
      }
    }

    private func overflowItems(_ indices: [Int]) -> [NotesCascadeItem?] {
      let groups = solidChrome.isActive ? Self.solidMenuGroups : Self.normalMenuGroups
      var items: [NotesCascadeItem?] = []
      items.reserveCapacity(indices.count * 2)
      var previousGroup: Int?
      for index in indices {
        guard groups.indices.contains(index) else { continue }
        if let previousGroup, previousGroup != groups[index] { items.append(nil) }
        previousGroup = groups[index]
        items.append(overflowItem(Self.overflowableItems[index]))
      }
      return items
    }

    private func overflowItem(_ item: FormattingToolbarItem) -> NotesCascadeItem {
      let enabled = !bodyCommandDisabled
      switch item {
      case .dictation:
        #if FLECK_APPLE_DICTATION_ONLY
        return NotesCascadeItem("Apple Dictation", icon: "mic", isEnabled: isEditorVisible, items: [
          NotesCascadeItem(appleDictationLabel, isEnabled: canToggleAppleDictation) {
            presentedPopover = nil
            performDictationPrimaryAction()
          },
          NotesCascadeItem("Cancel Apple Dictation", isEnabled: canCancelAppleDictation, role: .destructive) {
            presentedPopover = nil
            Task { await dictationRuntime.cancel(for: commands) }
          },
        ])
        #else
        return NotesCascadeItem("Dictation", icon: "waveform", isEnabled: isEditorVisible, items: [
          NotesCascadeItem(dictationRuntime.microphoneHelp,
            isEnabled: dictationRuntime.toolbarPresentation.primaryAction != nil) {
            presentedPopover = nil
            performDictationPrimaryAction()
          },
          NotesCascadeItem("Cancel Dictation", isEnabled: dictationRuntime.canCancel, role: .destructive) {
            guard isEditorVisible else { return }
            presentedPopover = nil
            Task { await dictationRuntime.cancel() }
          },
        ])
        #endif
      case .undo:
        return NotesCascadeItem("Undo", shortcut: KeyboardShortcut("z"),
          isEnabled: commands.canPerformEditorHistoryCommand) {
          performOverflowAction {
            #if FLECK_APPLE_DICTATION_ONLY
            commands.undo()
            #else
            dictationRuntime.performUndoCommand(from: commands)
            #endif
          }
        }
      case .redo:
        return NotesCascadeItem("Redo", shortcut: KeyboardShortcut("z", modifiers: [.command, .shift]),
          isEnabled: commands.canPerformEditorHistoryCommand) {
          performOverflowAction {
            #if FLECK_APPLE_DICTATION_ONLY
            commands.redo()
            #else
            dictationRuntime.performRedoCommand(from: commands)
            #endif
          }
        }
      case .bold:
        return NotesCascadeItem("Bold", value: formattingStateValue(isOn: commands.isBold, isMixed: commands.isBoldMixed),
          shortcut: KeyboardShortcut("b"), isEnabled: enabled, isSelected: commands.isBold,
          isMixed: commands.isBoldMixed) {
          performOverflowAction { commands.toggleBold() }
        }
      case .italic:
        return NotesCascadeItem("Italic",
          value: formattingStateValue(isOn: commands.isItalic, isMixed: commands.isItalicMixed),
          shortcut: KeyboardShortcut("i"), isEnabled: enabled, isSelected: commands.isItalic,
          isMixed: commands.isItalicMixed) {
          performOverflowAction { commands.toggleItalic() }
        }
      case .underline:
        return NotesCascadeItem("Underline",
          value: formattingStateValue(isOn: commands.isUnderlined, isMixed: commands.isUnderlineMixed),
          shortcut: KeyboardShortcut("u"), isEnabled: enabled, isSelected: commands.isUnderlined,
          isMixed: commands.isUnderlineMixed) {
          performOverflowAction { commands.toggleUnderline() }
        }
      case .strikethrough:
        return NotesCascadeItem("Strikethrough",
          value: formattingStateValue(isOn: commands.isStrikethrough, isMixed: commands.isStrikethroughMixed),
          isEnabled: enabled, isSelected: commands.isStrikethrough, isMixed: commands.isStrikethroughMixed) {
          performOverflowAction { commands.toggleStrikethrough() }
        }
      case .font:
        return NotesCascadeItem("Font…", accessibilityLabel: "Font", value: fontFamilyDisplay,
          isEnabled: isEditorVisible) {
          presentOverflowPicker { presentFontPicker(from: .more) }
        }
      case .fontSize:
        return NotesCascadeItem("Font Size…", accessibilityLabel: "Font Size",
          value: commands.isFontSizeMixed ? "Mixed" : fontSizeDisplay, isEnabled: enabled,
          perform: presentFontSizePicker)
      case .fontColor:
        return NotesCascadeItem("Font Color…", accessibilityLabel: "Font Color",
          value: colorAccessibilityValue(color: commands.currentForegroundColor,
            isMixed: commands.isForegroundColorMixed, emptyName: "Automatic"),
          isEnabled: enabled) {
          presentOverflowPicker { showPopover(.foregroundColor, from: .more) }
        }
      case .highlight:
        return NotesCascadeItem("Highlight…", accessibilityLabel: "Highlight",
          value: colorAccessibilityValue(color: commands.currentBackgroundColor,
            isMixed: commands.isBackgroundColorMixed, emptyName: "No Highlight"),
          isEnabled: enabled) {
          presentOverflowPicker { showPopover(.backgroundColor, from: .more) }
        }
      case .bullets:
        return NotesCascadeItem("Bullets", icon: "list.bullet", isEnabled: enabled,
          items: listMenuItems(.bullets, includeAutomatic: true))
      case .numbers:
        return NotesCascadeItem("Numbers", icon: "list.number", isEnabled: enabled,
          items: listMenuItems(.numbers, includeAutomatic: true))
      case .checklist:
        return NotesCascadeItem("Checklist", isEnabled: enabled) {
          performOverflowAction { commands.applyList(.checklist) }
        }
      case .textStyles, .text, .paragraph:
        return formattingBranch(item, fromOverflow: true)
      case .webLink, .noteLink, .insertTable, .editTable, .tableChart,
        .image, .attachment, .divider, .codeBlock, .callout, .math, .footnote, .dateTime, .tag, .emoji,
        .find, .replace, .findNext, .findPrevious, .wordCount, .outline:
        return toolOverflowItem(item, isEnabled: enabled)
      case .delete:
        return NotesCascadeItem("Delete", shortcut: nil,
          isEnabled: enabled, role: .destructive) {
          performOverflowAction(onDelete)
        }
      }
    }

    private func listMenuItems(_ family: EditorListFamily, includeAutomatic: Bool) -> [NotesCascadeItem?] {
      let variants: [(String, EditorListStyle)] = family == .bullets
        ? [("Disc (•)", .bullet(.disc)), ("Circle (◦)", .bullet(.circle)),
          ("Square (▪)", .bullet(.square)), ("Dash (–)", .bullet(.dash))]
        : [("Decimal (1.)", .number(.decimal)), ("Alphabetic (a.)", .number(.alphabetic)),
          ("Roman (i.)", .number(.roman))]
      let styles = variants.map { label, style in
        NotesCascadeItem(label) {
          performListAction(fromOverflow: includeAutomatic) { commands.applyList(style) }
        }
      }
      guard includeAutomatic else { return styles.map(Optional.some) }
      return [
        NotesCascadeItem(family == .bullets ? "Bulleted List" : "Numbered List") {
          performListAction(fromOverflow: true) { commands.applyAutomaticList(family) }
        },
        nil,
      ] + styles.map(Optional.some)
    }

    private func directFormattingMenu(_ item: FormattingToolbarItem) -> some View {
      let branch = formattingBranch(item, fromOverflow: false)
      return Menu {
        if case .submenu(let children) = branch.action { NotesNativeMenuItems(items: children) }
      } label: {
        switch item {
        case .textStyles: ToolbarIconLabel(systemImage: "textformat.size")
        case .text: FormattingMenuIconLabel(systemImage: "textformat.alt")
        default: FormattingMenuIconLabel(systemImage: "arrow.up.and.down.text.horizontal")
        }
      }
      .menuIndicator(item == .textStyles ? .automatic : .hidden)
      .disabled(!branch.isEnabled)
      .accessibilityLabel(branch.title)
      .accessibilityValue(branch.value ?? "")
      .help(branch.help ?? "")
    }

    private func formattingBranch(_ item: FormattingToolbarItem, fromOverflow: Bool) -> NotesCascadeItem {
      let perform = { (command: () -> Void) in
        if fromOverflow && solidChrome.isActive { performOverflowAction(command) }
        else { command() }
      }
      switch item {
      case .textStyles:
        return NotesCascadeItem("Text Style", icon: "text.book.closed", help: "Apply durable visual paragraph styling",
          value: commands.currentTextStyle?.rawValue ?? "Mixed or custom", isEnabled: !bodyCommandDisabled,
          items: EditorTextStyle.allCases.flatMap { style -> [NotesCascadeItem?] in
            let item = NotesCascadeItem(style.rawValue, isSelected: commands.currentTextStyle == style) {
              perform { _ = commands.applyTextStyle(style) }
            }
            return style == .title ? [nil, item] : [item]
          })
      case .text:
        return NotesCascadeItem("Text", icon: "bold", help: "Text formatting", isEnabled: !bodyCommandDisabled,
          items: [
            NotesCascadeItem("Clear Text Formatting") { perform { _ = commands.clearTextFormatting() } },
            nil,
            NotesCascadeItem("Copy Formatting",
              help: "Copies the first selected run's visual formatting without using the clipboard.") {
              perform { _ = commands.copyFormatting() }
            },
            NotesCascadeItem("Paste Formatting", isEnabled: commands.canPasteFormatting) {
              perform { _ = commands.pasteFormatting() }
            },
            NotesCascadeItem("Cancel Copied Formatting", isEnabled: commands.canPasteFormatting) {
              perform { commands.cancelCopiedFormatting() }
            },
            nil,
            NotesCascadeItem(commands.currentBaseline == nil ? "Baseline (Mixed)" : "Baseline",
              items: EditorBaseline.allCases.map { baseline in
                NotesCascadeItem(baseline.rawValue, isSelected: commands.currentBaseline == baseline) {
                  perform { _ = commands.setBaseline(baseline) }
                }
              }),
            NotesCascadeItem("Change Case", help: "Uses locale-neutral Unicode case conversion.",
              items: EditorTextCase.allCases.map { textCase in
                NotesCascadeItem(textCase.rawValue, isEnabled: commands.hasSelection) {
                  perform { _ = commands.transformCase(textCase) }
                }
              }),
            nil,
            NotesCascadeItem("Inline Code", help: "Sets the selection in the monospaced code face, or back.") {
              perform { _ = commands.toggleInlineCode() }
            },
            NotesCascadeItem("Character Spacing", items: {
              let current = commands.currentCharacterSpacing
              return EditorCharacterSpacing.allCases.map { spacing in
                NotesCascadeItem(spacing.rawValue, isSelected: current == spacing) {
                  perform { _ = commands.applyCharacterSpacing(spacing) }
                }
              }
            }()),
          ])
      default:
        let alignments: [(String, NSTextAlignment)] = [
          ("Left", .left), ("Center", .center), ("Right", .right), ("Justified", .justified),
        ]
        let spacing = [true, false].map { before in
          let current = before ? commands.currentParagraphSpacingBefore : commands.currentParagraphSpacingAfter
          let title = before ? "Space Before" : "Space After"
          return NotesCascadeItem(current == nil ? title + " (Mixed or Custom)" : title,
            items: stride(from: 0, through: 36, by: 6).map { points in
              NotesCascadeItem("\(points) pt", isSelected: current == CGFloat(points)) {
                perform {
                  if before { _ = commands.applyParagraphSpacingBefore(CGFloat(points)) }
                  else { _ = commands.applyParagraphSpacingAfter(CGFloat(points)) }
                }
              }
            })
        }
        return NotesCascadeItem("Paragraph", icon: "list.bullet", help: "Paragraph formatting",
          isEnabled: !bodyCommandDisabled, items: [
            NotesCascadeItem(commands.isAlignmentMixed ? "Alignment (Mixed)" : "Alignment",
              items: alignments.map { title, alignment in
                NotesCascadeItem(title, isSelected: commands.currentAlignment == alignment) {
                  perform { _ = commands.applyAlignment(alignment) }
                }
              }),
            NotesCascadeItem(commands.currentLineSpacing == nil ? "Line Spacing (Mixed or Custom)" : "Line Spacing",
              items: EditorLineSpacing.allCases.map { lineSpacing in
                NotesCascadeItem(lineSpacing.rawValue, isSelected: commands.currentLineSpacing == lineSpacing) {
                  perform { _ = commands.applyLineSpacing(lineSpacing) }
                }
              }),
            spacing[0], spacing[1], nil,
            NotesCascadeItem("Increase Indent") { perform { _ = commands.increaseIndent() } },
            NotesCascadeItem("Decrease Indent") { perform { _ = commands.decreaseIndent() } },
            nil,
            NotesCascadeItem("Sort Lines", items: [
              NotesCascadeItem("A to Z") { perform { _ = commands.sortSelectedLines(descending: false) } },
              NotesCascadeItem("Z to A") { perform { _ = commands.sortSelectedLines(descending: true) } },
            ]),
          ])
      }
    }

    private func toolOverflowItem(_ item: FormattingToolbarItem, isEnabled: Bool) -> NotesCascadeItem {
      let shortcuts = solidChrome.isActive
      func find(_ title: String, _ action: EditorFindAction, _ shortcut: KeyboardShortcut) -> NotesCascadeItem {
        NotesCascadeItem(title, shortcut: shortcuts ? shortcut : nil, isEnabled: isEnabled) {
          performOverflowAction { _ = commands.performFind(action) }
        }
      }
      switch item {
      case .webLink:
        return NotesCascadeItem("Web Link…", isEnabled: isEnabled) { presentWebLinkEditor(afterOverflow: true) }
      case .noteLink:
        return NotesCascadeItem("Link to Note…", isEnabled: isEnabled) { requestNoteLink(fromOverflow: true) }
      case .insertTable:
        return NotesCascadeItem("Insert Table…", isEnabled: isEnabled) { presentNoteData(.insert, afterOverflow: true) }
      case .editTable:
        return NotesCascadeItem("Edit Table…", isEnabled: isEnabled) { presentNoteData(.edit, afterOverflow: true) }
      case .tableChart:
        return NotesCascadeItem("Table Chart…", isEnabled: isEnabled) { presentNoteData(.chart, afterOverflow: true) }
      case .image:
        return NotesCascadeItem("Image…", isEnabled: isEnabled && commands.canInsertImages) {
          presentImagePicker(fromOverflow: true)
        }
      case .attachment:
        return NotesCascadeItem("Attachment…", isEnabled: isEnabled) { presentAttachmentPicker(fromOverflow: true) }
      case .divider:
        return NotesCascadeItem("Divider", isEnabled: isEnabled) {
          performOverflowAction { _ = commands.insertDivider() }
        }
      case .codeBlock:
        return NotesCascadeItem("Code Block", isEnabled: isEnabled) {
          performOverflowAction { _ = commands.insertCodeBlock() }
        }
      case .callout, .math, .dateTime:
        let title = item == .callout ? "Callout" : item == .math ? "Math" : "Date and Time"
        return NotesCascadeItem(title, isEnabled: isEnabled, items: insertChoices(item, fromOverflow: true))
      case .footnote:
        return NotesCascadeItem("Footnote", isEnabled: isEnabled) {
          performOverflowAction { _ = commands.insertFootnote() }
        }
      case .tag:
        return NotesCascadeItem("Tag", isEnabled: isEnabled) { performOverflowAction { _ = commands.insertTag() } }
      case .emoji:
        return NotesCascadeItem("Emoji and Symbols", isEnabled: isEnabled) {
          performOverflowAction { _ = commands.showEmojiAndSymbols() }
        }
      case .wordCount:
        return NotesCascadeItem(deferred: "Word Count", isEnabled: isEnabled, items: { wordCountItems() })
      case .outline:
        return NotesCascadeItem(deferred: "Document Outline", isEnabled: isEnabled, items: { outlineItems(fromOverflow: true) })
      case .find:
        return find("Find in Note", .showFind, KeyboardShortcut("f", modifiers: [.command, .option]))
      case .replace:
        return find("Replace in Note", .showReplace, KeyboardShortcut("f", modifiers: [.command, .option, .shift]))
      case .findNext:
        return find("Find Next", .nextMatch, KeyboardShortcut("g"))
      default:
        return find("Find Previous", .previousMatch, KeyboardShortcut("g", modifiers: [.command, .shift]))
      }
    }

    private func requestNoteLink(fromOverflow: Bool) {
      guard isEditorVisible, let textView = commands.textView as? ListAwareTextView,
        let note = appState.selectedNote
      else { return }
      let range = textView.selectedRange()
      let request: @MainActor @Sendable () -> Void = { [weak textView] in
        guard let textView, commands.textView === textView,
          appState.selectedNote?.id == note.id, appState.selectedNote?.revision == note.revision
        else { return }
        textView.onRequestNoteLink?(range)
      }
      if fromOverflow {
        presentOverflowPicker(request)
      } else {
        request()
      }
    }

    private func presentAfterMenu(_ action: @escaping @MainActor @Sendable () -> Void) {
      guard !bodyCommandDisabled else { return }
      presentOverflowPicker(action)
    }

    private func presentImagePicker(fromOverflow: Bool) {
      presentAfterMenu {
        guard let window = commands.textView?.window,
          let target = commands.insertionTarget(note: appState.selectedNote)
        else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.prompt = "Insert"
        panel.beginSheetModal(for: window) { response in
          guard response == .OK, target.isCurrent(note: appState.selectedNote, commands: commands)
          else { return }
          _ = commands.insertImageFiles(panel.urls)
        }
      }
    }

    private func presentAttachmentPicker(fromOverflow: Bool) {
      presentAfterMenu {
        guard let window = commands.textView?.window,
          let target = commands.insertionTarget(note: appState.selectedNote)
        else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = "Attach"
        panel.beginSheetModal(for: window) { response in
          guard response == .OK, let url = panel.url,
            target.isCurrent(note: appState.selectedNote, commands: commands)
          else { return }
          _ = commands.insertFileLink(url)
        }
      }
    }

    private var bodyCommandDisabled: Bool {
      !isEditorVisible || isTitleFocused || commands.isTitleEditing
        || !commands.canPerformBodyCommand
    }

    @ViewBuilder
    private var fontPickerContent: some View {
      if let target = fontPickerTarget {
        let isMixed = !target.isTitle && commands.isFontFamilyMixed
        let isCurrentPresentation = {
          !solidChrome.isActive || (presentedPopover == .font && fontPickerTarget === target)
        }
        FontFamilyPicker(
          currentFamily: target.isTitle
            ? target.note.titleFontFamily ?? appState.preferences.fontFamily
            : commands.currentFontFamily,
          isMixed: isMixed,
          targetLabel: target.label,
          notesChrome: solidChrome,
          usesTranslucentSurface: glassSurface != nil,
          onSearchChanged: {
            if isCurrentPresentation() { fontPickerIsSearching = $0 }
          },
          onCommit: { family in
            guard isCurrentPresentation() else { return }
            _ = target.apply(
              family,
              note: appState.selectedNote,
              isEditorVisible: isEditorVisible,
              commands: commands,
              titleMutation: {
                appState.setTitleFontFamily(
                  $0,
                  noteID: target.note.id,
                  undoManager: target.undoManager
                )
              }
            )
            presentedPopover = nil
          },
          onCancel: {
            if isCurrentPresentation() { presentedPopover = nil }
          }
        )
        .id(solidChrome.paint != nil)
        .id(solidChrome.isActive ? ObjectIdentifier(target) : nil)
        .frame(width: 280, height: FontFamilyPickerController.presentationHeight(
          isCompact: solidChrome.isActive, isMixed: isMixed, isSearching: fontPickerIsSearching
        ))
      }
    }

    private var fontSizePickerContent: some View {
      Group {
        if solidChrome.isActive {
          if let edit = solidFontSizeEdit, case .overflow = edit.field {
            SolidOverflowSizeDraft { draft in
              HStack(spacing: 8) {
                fontSizeField(field: edit.field, overflowDraft: draft)
                Button("Done") {
                  submitSolidFontSize(edit.field, dismissPicker: true, overflowDraft: draft.wrappedValue)
                }
              }
              .padding(12)
              .task(id: edit.field) {
                guard solidFontSizeEdit?.id == edit.id, isCurrentSolidFontSizeEdit(edit),
                  presentedPopover == .fontSize
                else { return }
                focusedFontSizeField = edit.field
              }
            }
            .id(edit.field)
          }
        } else if let targetNoteID = fontSizePickerNoteID {
          HStack(spacing: 8) {
            fontSizeField(field: .overflow(nil), targetNoteID: targetNoteID)
            Button("Done") {
              applyFontSizeText(targetNoteID: targetNoteID)
              presentedPopover = nil
            }
          }
          .padding(12)
        }
      }
    }

    private var foregroundColorPickerContent: some View {
      textColorMenu(.text)
    }

    private var backgroundColorPickerContent: some View {
      textColorMenu(.highlight)
    }

    private func textColorMenu(_ kind: FleckTextColorKind) -> some View {
      let color = kind == .text ? commands.currentForegroundColor : commands.currentBackgroundColor
      let isMixed = kind == .text ? commands.isForegroundColorMixed : commands.isBackgroundColorMixed
      return FleckTextColorMenu(
        kind: kind,
        currentHex: isMixed ? nil : FleckColorHex.hex(from: color),
        onApply: { hex in
          guard isEditorVisible else {
            presentedPopover = nil
            return
          }
          applyTextColor(kind, hex: hex, recordsRecent: false)
        },
        onClose: {
          recentColorRevision += 1
          presentedPopover = nil
        },
        beginScreenSample: {
          guard isEditorVisible, let target = EditorColorTarget(note: appState.selectedNote, commands: commands)
          else { return nil }
          return { target.isCurrent(note: appState.selectedNote, commands: commands) }
        }
      )
    }

    @ViewBuilder
    private var webLinkPickerContent: some View {
      if let target = webLinkTarget {
        EditorWebLinkPopover(
          target: target,
          notesChrome: solidChrome,
          onApply: { url, display in
            target.apply(
              urlText: url,
              displayText: display,
              note: appState.selectedNote,
              isEditorVisible: isEditorVisible,
              commands: commands
            )
          },
          onRemove: {
            target.remove(
              note: appState.selectedNote,
              isEditorVisible: isEditorVisible,
              commands: commands
            )
          },
          onCancel: {
            target.cancel()
            presentedPopover = nil
          }
        )
      }
    }

    private func performDictationPrimaryAction() {
      #if FLECK_APPLE_DICTATION_ONLY
      guard canToggleAppleDictation, let noteID = appState.selectedNote?.id else { return }
      Task {
        appleDictationError = await dictationRuntime.toggle(in: commands) { [weak appState] in
          appState?.selectedNote?.id == noteID
        }
      }
      #else
      guard isEditorVisible,
        dictationRuntime.toolbarPresentation.primaryAction != nil
      else { return }
      Task { await dictationRuntime.toggle() }
      #endif
    }

    private func performOverflowAction(_ action: () -> Void) {
      guard isEditorVisible else { return }
      presentedPopover = nil
      action()
    }

    private func performListAction(
      fromOverflow: Bool,
      _ action: () -> Void
    ) {
      if fromOverflow {
        performOverflowAction(action)
      } else if isEditorVisible {
        action()
      }
    }

    private func presentOverflowPicker(
      _ action: @escaping @MainActor @Sendable () -> Void
    ) {
      guard isEditorVisible, let note = appState.selectedNote else { return }
      let visibleItems = selectedVisibleItems
      let appearance = appState.preferences.chromeAppearance
      presentedPopover = nil
      DispatchQueue.main.async {
        guard isEditorVisible, presentedPopover == nil, selectedVisibleItems == visibleItems,
          appState.preferences.chromeAppearance == appearance,
          appState.selectedNote?.id == note.id, appState.selectedNote?.revision == note.revision
        else { return }
        action()
      }
    }

    private func presentFontPicker(from owner: PopoverOwner) {
      guard isEditorVisible, let note = appState.selectedNote else { return }
      if solidChrome.isActive { fontPickerIsSearching = false }
      fontPickerTarget = FontPickerTarget(
        note: note,
        isTitle: isFontTitleTarget,
        commands: commands,
        preservedFamily: solidChrome.isActive && !isFontFamilyMixed ? currentFontFamily : nil
      )
      if fontPickerTarget != nil { showPopover(.font, from: owner) }
    }

    private func presentWebLinkEditor(afterOverflow: Bool = false, from owner: PopoverOwner = .control(.webLink)) {
      guard !bodyCommandDisabled, let note = appState.selectedNote,
        let target = EditorWebLinkTarget(note: note, commands: commands)
      else { return }
      if afterOverflow {
        presentOverflowPicker {
          guard target.isValid(
            note: appState.selectedNote,
            isEditorVisible: isEditorVisible,
            commands: commands
          ) else { return }
          webLinkTarget = target
          showPopover(.webLink, from: .more)
        }
      } else {
        webLinkTarget = target
        showPopover(.webLink, from: owner)
      }
    }

    private func dismissWebLinkEditor() {
      guard let target = webLinkTarget else { return }
      if !target.isValid(
        note: appState.selectedNote,
        isEditorVisible: isEditorVisible,
        commands: commands
      ) {
        target.cancel()
        if presentedPopover == .webLink { presentedPopover = nil }
        webLinkTarget = nil
      }
    }

    private func presentNoteData(
      _ action: EditorNoteDataTarget.Action, afterOverflow: Bool, from owner: PopoverOwner = .more
    ) {
      guard !bodyCommandDisabled, let note = appState.selectedNote,
        let target = EditorNoteDataTarget(action: action, note: note, commands: commands)
      else { return }
      let open: @MainActor @Sendable () -> Void = {
        guard target.isCurrent(note: appState.selectedNote, commands: commands) else { return }
        let content: NoteDataPresentation.Content
        switch (action, target.block) {
        case (.insert, _):
          content = .panel(.insert)
        case (.edit, let block?) where target.canEditTable:
          content = .panel(.edit(block.table))
        case (.edit, _?):
          content = .guidance(target.tableEditGuidance ?? "Edit the Markdown table in the note.")
        case (.chart, let block?):
          if block.chartRange != nil {
            content = .panel(.chart(block.table, block.chart))
          } else {
            content = .panel(.configure(block.table, nil))
          }
        case (_, nil):
          content = .guidance("Place the cursor in a Markdown table, then try again.")
        }
        noteDataPresentation = NoteDataPresentation(target: target, content: content)
        showPopover(.noteData, from: afterOverflow ? .more : owner)
      }
      if afterOverflow {
        presentOverflowPicker(open)
      } else {
        open()
      }
    }

    @ViewBuilder
    private var noteDataContent: some View {
      if let presentation = noteDataPresentation {
        let close = {
          if noteDataPresentation?.id == presentation.id { presentedPopover = nil }
        }
        switch presentation.content {
        case .guidance(let message):
          VStack(alignment: .leading, spacing: 12) {
            Text("Tables and Charts").font(.headline)
            Text(message).fixedSize(horizontal: false, vertical: true)
            Button("Close", action: close).keyboardShortcut(.defaultAction)
          }
          .padding(12)
          .frame(width: 290, alignment: .leading)
          .id(presentation.id)
        case .panel(let mode):
          NoteDataPanel(
            mode: mode, width: noteDataWidth(for: mode),
            onTable: { table in
              guard isEditorVisible, noteDataPresentation?.id == presentation.id else { return false }
              return presentation.target.applyTable(
                table, note: appState.selectedNote, commands: commands, preservesColumnPositions: true
              )
            },
            onChart: { chart in
              guard isEditorVisible, noteDataPresentation?.id == presentation.id,
                presentation.target.applyChart(chart, note: appState.selectedNote, commands: commands)
              else { return false }
              guard let note = appState.selectedNote,
                let next = EditorNoteDataTarget(action: .chart, note: note, commands: commands),
                let block = next.block
              else {
                close()
                return true
              }
              noteDataPresentation = NoteDataPresentation(target: next, content: .panel(.chart(block.table, chart)))
              return true
            },
            onEditTable: {
              guard noteDataPresentation?.id == presentation.id, let block = presentation.target.block
              else { return }
              let content: NoteDataPresentation.Content = presentation.target.canEditTable
                ? .panel(.edit(block.table))
                : .guidance(presentation.target.tableEditGuidance ?? "Edit the Markdown table in the note.")
              noteDataPresentation = NoteDataPresentation(target: presentation.target, content: content)
            },
            onEditChart: {
              guard noteDataPresentation?.id == presentation.id, let block = presentation.target.block
              else { return }
              noteDataPresentation = NoteDataPresentation(
                target: presentation.target,
                content: .panel(.configure(
                  block.table, block.chart,
                  repairing: EditorNoteDataTarget.chartNeedsRepair(block.chart, in: block.table)
                ))
              )
            },
            onRemoveChart: {
              guard isEditorVisible, noteDataPresentation?.id == presentation.id,
                presentation.target.removeChart(note: appState.selectedNote, commands: commands)
              else { return false }
              close()
              return true
            },
            onClose: close
          )
          .id(presentation.id)
        }
      }
    }

    private func noteDataWidth(for mode: NoteDataPanel.Mode) -> CGFloat {
      let available = (commands.textView?.window?.contentLayoutRect.width ?? 436) - 32
      switch mode {
      case .insert: return min(280, available)
      case .configure: return min(680, available)
      case .edit, .chart: return max(280, min(620, available))
      }
    }

    private func dismissStaleNoteDataPanel() {
      guard presentedPopover == .noteData, let presentation = noteDataPresentation,
        !isEditorVisible || !presentation.target.isCurrent(note: appState.selectedNote, commands: commands)
      else { return }
      presentedPopover = nil
    }

    private var motion: AppMotion {
      AppMotion(reduceMotion: reduceMotion)
    }

    private var fontSizeDisplay: String {
      let current = commands.textView == nil ? appState.preferences.fontSize : commands.currentFontSize.map(Double.init)
      guard !commands.isFontSizeMixed, let size = current else { return "" }
      return String(format: "%.2f", size).replacingOccurrences(of: #"\.00$"#, with: "", options: .regularExpression)
    }

    private func fontSizeField(
      field: FontSizeField = .direct, targetNoteID: UUID? = nil,
      overflowDraft: Binding<String?>? = nil
    ) -> some View {
      let isFontSizeFocused = focusedFontSizeField == field
      let handlesEscape = solidChrome.isActive && (isFontSizeFocused || overflowDraft != nil)
      let sizeField = TextField(
        "Size",
        text: Binding(
          get: {
            guard solidChrome.isActive else { return fontSizeText }
            return overflowDraft?.wrappedValue
              ?? (solidFontSizeEdit?.field == field ? solidFontSizeEdit?.text : nil)
              ?? fontSizeDisplay
          },
          set: { value in
            if solidChrome.isActive {
              if let overflowDraft {
                if value != (overflowDraft.wrappedValue ?? fontSizeDisplay) {
                  overflowDraft.wrappedValue = value
                }
                return
              }
              guard focusedFontSizeField == field, let edit = solidFontSizeEdit,
                edit.field == field, isCurrentSolidFontSizeEdit(edit),
                value != (edit.text ?? fontSizeDisplay)
              else { return }
              solidFontSizeEdit?.text = value
              return
            }
            guard value != fontSizeText else { return }
            fontSizeText = value
            hasUncommittedFontSizeEdit = true
          }
        ),
        prompt: Text(commands.isFontSizeMixed ? "Mixed" : "Size")
      )
      return sizeField
        .textFieldStyle(.plain)
        .foregroundStyle(solidChrome.toolbarFieldInk)
        .fleckEditableTextPointer()
        .focusEffectDisabled()
        .multilineTextAlignment(.center)
        .monospacedDigit()
        .font(solidChrome.isActive
          ? .system(size: 12, weight: solidChrome.increasedContrast ? .regular : .light)
          : inheritedFont)
        .frame(width: fontSizeFieldWidth, height: solidChrome.isActive ? 28 : nil)
        .background(
          field == .direct ? toolbarFieldFill : solidChrome.toolbarField,
          in: RoundedRectangle(cornerRadius: 5)
        )
        .focused($focusedFontSizeField, equals: field)
        .overlay(alignment: .bottom) {
          if solidChrome.isActive {
            RoundedRectangle(cornerRadius: 5)
              .strokeBorder(
                isFontSizeFocused ? theme.color(.focusRing).opacity(solidChrome.increasedContrast ? 1 : 0.65)
                  : isFontSizeHovered ? Color.primary.opacity(0.22) : .clear,
                lineWidth: 1
              )
              .allowsHitTesting(false)
          } else {
            Rectangle()
              .fill(
                isFontSizeFocused
                  ? theme.color(.accent)
                  : isFontSizeHovered ? Color.primary.opacity(0.22) : .clear
              )
              .frame(height: isFontSizeFocused ? 1.5 : 1)
              .padding(.horizontal, 4)
          }
        }
        .onHover { isFontSizeHovered = $0 }
        .onExitCommand(perform: handlesEscape ? {
          if overflowDraft != nil || focusedFontSizeField == field { discardSolidFontSize(field) }
        } : nil)
        .onKeyPress(.escape) {
          guard handlesEscape else { return .ignored }
          discardSolidFontSize(field)
          return .handled
        }
        .onChange(of: focusedFontSizeField) { oldField, newField in
          if solidChrome.isActive {
            if newField == field, field == .direct {
              solidFontSizeEdit = makeSolidFontSizeEdit(for: field)
            } else if field == .direct, oldField == field, let edit = solidFontSizeEdit, edit.field == field {
              DispatchQueue.main.async {
                guard focusedFontSizeField != field, solidFontSizeEdit?.id == edit.id else { return }
                submitSolidFontSize(field, dismissPicker: false)
              }
            }
          } else if oldField == field && newField != field {
            applyFontSizeText(targetNoteID: targetNoteID)
          }
        }
        .onSubmit {
          if solidChrome.isActive {
            guard overflowDraft != nil || focusedFontSizeField == field else { return }
            submitSolidFontSize(field, dismissPicker: field != .direct, overflowDraft: overflowDraft?.wrappedValue)
          } else {
            applyFontSizeText(targetNoteID: targetNoteID)
          }
        }
        .onDisappear {
          if solidChrome.isActive {
            discardSolidFontSize(field, dismissPicker: false)
          } else if targetNoteID != nil {
            applyFontSizeText(targetNoteID: targetNoteID)
          }
        }
        .accessibilityLabel("Font size")
        .accessibilityValue(
          overflowDraft?.wrappedValue
            ?? (solidChrome.isActive && solidFontSizeEdit?.field == field ? solidFontSizeEdit?.text : nil)
            ?? (commands.isFontSizeMixed ? "Mixed" : fontSizeDisplay)
        )
        .accessibilityHint("Enter a size from 1 through 512 points.")
    }

    private var isFontTitleTarget: Bool {
      commands.isTitleEditing || isTitleFocused
    }

    private var currentFontFamily: String? {
      if isFontTitleTarget {
        return appState.selectedNote?.titleFontFamily ?? appState.preferences.fontFamily
      }
      if commands.textView == nil { return appState.preferences.fontFamily }
      return commands.currentFontFamily
    }

    private var isFontFamilyMixed: Bool {
      isFontTitleTarget ? false : commands.isFontFamilyMixed
    }

    private var fontFamilyDisplay: String {
      isFontFamilyMixed ? "Mixed fonts" : FontFamilyPickerController.displayName(currentFontFamily ?? ".AppleSystemUIFont")
    }

    private func dismissInvalidFontPicker() {
      guard let target = fontPickerTarget else { return }
      if !target.isValid(note: appState.selectedNote, isEditorVisible: isEditorVisible, commands: commands) {
        presentedPopover = nil
      }
    }

    private func syncFontSizeText() {
      guard focusedFontSizeField == nil else { return }
      fontSizeText = fontSizeDisplay
    }

    private func presentFontSizePicker() {
      if solidChrome.isActive {
        guard !fontSizeIsDirect, let edit = makeSolidFontSizeEdit(for: .overflow(UUID())) else { return }
        solidFontSizeEdit = edit
        presentOverflowPicker {
          guard presentedPopover == nil, solidFontSizeEdit?.id == edit.id,
            isCurrentSolidFontSizeEdit(edit)
          else { return }
          showPopover(.fontSize, from: .more)
        }
      } else {
        presentOverflowPicker {
          guard isEditorVisible, let noteID = appState.selectedNote?.id else { return }
          fontSizePickerNoteID = noteID
          syncFontSizeText()
          showPopover(.fontSize, from: .more)
        }
      }
    }

    private func dismissInvalidFontSizePicker() {
      if solidChrome.isActive {
        if let edit = solidFontSizeEdit, !isCurrentSolidFontSizeEdit(edit) {
          discardSolidFontSize(edit.field)
        }
        return
      }
      guard presentedPopover == .fontSize,
        !isEditorVisible || fontSizePickerNoteID != appState.selectedNote?.id
      else { return }
      focusedFontSizeField = nil
      presentedPopover = nil
    }

    private var fontSizeIsDirect: Bool {
      let index = FormattingToolbarItem.fontSize.rawValue
      guard let visible = selectedVisibleItems, visible.indices.contains(index) else { return false }
      return visible[index]
    }

    private func makeSolidFontSizeEdit(for field: FontSizeField) -> SolidFontSizeEdit? {
      guard !bodyCommandDisabled, let note = appState.selectedNote, let textView = commands.textView
      else { return nil }
      return SolidFontSizeEdit(
        field: field, noteID: note.id, revision: note.revision,
        editorGeneration: commands.editorSessionGeneration, selection: textView.selectedRange()
      )
    }

    private func isCurrentSolidFontSizeEdit(_ edit: SolidFontSizeEdit) -> Bool {
      guard solidChrome.isActive, !bodyCommandDisabled, appState.preferences.showFormattingBar,
        fontSizeIsDirect == (edit.field == .direct), let note = appState.selectedNote,
        note.id == edit.noteID, note.revision == edit.revision
      else { return false }
      return commands.editorSessionGeneration == edit.editorGeneration
        && commands.textView?.selectedRange() == edit.selection
    }

    private func discardSolidFontSize(_ field: FontSizeField, dismissPicker: Bool = true) {
      guard solidFontSizeEdit?.field == field else { return }
      solidFontSizeEdit = nil
      if focusedFontSizeField == field { focusedFontSizeField = nil }
      if dismissPicker, field != .direct, presentedPopover == .fontSize { presentedPopover = nil }
    }

    private func submitSolidFontSize(_ field: FontSizeField, dismissPicker: Bool, overflowDraft: String? = nil) {
      guard let edit = solidFontSizeEdit, edit.field == field else { return }
      guard isCurrentSolidFontSizeEdit(edit), field == .direct || presentedPopover == .fontSize
      else {
        discardSolidFontSize(field)
        return
      }
      solidFontSizeEdit?.text = nil
      if let text = field == .direct ? edit.text : overflowDraft,
        let size = FontSizeSubmission.requestedSize(
          for: text, currentSize: commands.currentFontSize, isMixed: commands.isFontSizeMixed
        )
      {
        _ = commands.applyFontSize(size)
        if !dismissPicker, let nextEdit = makeSolidFontSizeEdit(for: field) {
          solidFontSizeEdit = nextEdit
        }
      }
      if dismissPicker || (field == .direct && focusedFontSizeField != field) {
        discardSolidFontSize(field)
      }
    }

    private func applyFontSizeText(targetNoteID: UUID? = nil) {
      guard isEditorVisible,
        targetNoteID == nil || targetNoteID == appState.selectedNote?.id
      else { return }
      if hasUncommittedFontSizeEdit {
        hasUncommittedFontSizeEdit = false
        if let size = FontSizeSubmission.requestedSize(
          for: fontSizeText,
          currentSize: commands.currentFontSize,
          isMixed: commands.isFontSizeMixed
        ) {
          _ = commands.applyFontSize(size)
        }
      }
      fontSizeText = fontSizeDisplay
    }

    private func colorAccessibilityValue(
      color: NSColor?,
      isMixed: Bool,
      emptyName: String
    ) -> String {
      guard !isMixed else { return "Mixed" }
      guard let color else { return emptyName }
      return FleckPaletteOption.paletteName(for: color) ?? "Custom"
    }

    private func formattingStateValue(isOn: Bool, isMixed: Bool) -> String {
      isMixed ? "Mixed" : isOn ? "On" : "Off"
    }
  }

  private struct EditorFindShortcutRouter: NSViewRepresentable {
    let commands: EditorCommands

    func makeNSView(context: Context) -> EditorFindShortcutRoutingView {
      EditorFindShortcutRoutingView(commands: commands)
    }

    func updateNSView(_ view: EditorFindShortcutRoutingView, context: Context) {
      view.commands = commands
    }
  }

  private final class EditorFindShortcutRoutingView: NSView {
    var commands: EditorCommands

    init(commands: EditorCommands) {
      self.commands = commands
      super.init(frame: .zero)
      setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) {
      nil
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
      guard event.type == .keyDown,
        let key = event.charactersIgnoringModifiers?.lowercased()
      else { return super.performKeyEquivalent(with: event) }
      let modifiers = event.modifierFlags.intersection([.command, .option, .shift, .control])
      let action: EditorFindAction
      if key == "f", modifiers == [.command, .option] {
        action = .showFind
      } else if key == "f", modifiers == [.command, .option, .shift] {
        action = .showReplace
      } else if key == "g", modifiers == [.command] {
        action = .nextMatch
      } else if key == "g", modifiers == [.command, .shift] {
        action = .previousMatch
      } else {
        return super.performKeyEquivalent(with: event)
      }
      return commands.performFind(action)
    }
  }

  private struct PinnedNavigationChromeSurface: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.fleckChromeAppearance) private var appearance
    @Environment(\.fleckThemeSnapshot) private var theme
    let showsSeparateSurface: Bool

    func body(content: Content) -> some View {
      content.background {
        if showsSeparateSurface {
          switch materialPolicy {
          case .liquidGlass:
            if #available(macOS 26, *) {
              Rectangle()
                .fill(.clear)
                .glassEffect(.regular, in: Rectangle())
                .allowsHitTesting(false)
            } else {
              Rectangle().fill(.ultraThinMaterial).ignoresSafeArea()
            }
          case .legacyMaterial:
            Rectangle().fill(.ultraThinMaterial).ignoresSafeArea()
          case .opaque:
            theme.color(.editorOpaque).ignoresSafeArea()
          }
        }
      }
    }

    private var materialPolicy: FleckChromeMaterialPolicy {
      FleckChromeMaterialPolicy.current(
        appearance: appearance,
        reduceTransparency: reduceTransparency,
        increasedContrast: colorSchemeContrast == .increased
      )
    }
  }

  private struct FormattingBarSurface: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.fleckChromeAppearance) private var appearance
    @Environment(\.fleckThemeSnapshot) private var theme

    let isPinned: Bool

    func body(content: Content) -> some View {
      let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
      switch materialPolicy {
      case .liquidGlass:
        if isPinned {
          if #available(macOS 26, *) {
            content.glassEffect(.regular, in: shape)
          } else {
            content
              .background {
                shape.fill(.ultraThinMaterial)
              }
          }
        } else {
          content
        }
      case .legacyMaterial:
        if isPinned {
          content.background { shape.fill(.ultraThinMaterial) }
        } else {
          content
        }
      case .opaque:
        let solidChrome = NotesSolidChrome(theme: theme, appearance: appearance)
        if solidChrome.isActive {
          let compactShape = RoundedRectangle(cornerRadius: 8, style: .circular)
          content.environment(\.notesIconSurface, .toolbar).background {
            compactShape.fill(solidChrome.toolbarSurface)
              .overlay { compactShape.strokeBorder(solidChrome.toolbarOutline, lineWidth: 1) }
          }
        } else if solidChrome.paint != nil {
          content.environment(\.notesIconSurface, .toolbar).background {
            shape.fill(solidChrome.toolbarSurface)
              .overlay {
                shape.strokeBorder(solidChrome.toolbarOutline, lineWidth: 1)
              }
          }
        } else {
          content.background { shape.fill(theme.color(.card)) }
        }
      }
    }

    private var materialPolicy: FleckChromeMaterialPolicy {
      FleckChromeMaterialPolicy.current(
        appearance: appearance,
        reduceTransparency: reduceTransparency,
        increasedContrast: colorSchemeContrast == .increased
      )
    }
  }

  private struct PinnedWritingSurface: NSViewRepresentable {
    let color: NSColor

    func makeNSView(context: Context) -> AdaptiveOpaqueSurfaceView {
      AdaptiveOpaqueSurfaceView(color: color)
    }

    func updateNSView(_ nsView: AdaptiveOpaqueSurfaceView, context: Context) {
      nsView.updateSurfaceColor(color)
    }
  }

  final class AdaptiveOpaqueSurfaceView: NSView {
    private var surfaceColor: NSColor
    override var isOpaque: Bool { true }
    override var wantsUpdateLayer: Bool { true }

    init(color: NSColor = .textBackgroundColor) {
      surfaceColor = color
      super.init(frame: .zero)
      identifier = NSUserInterfaceItemIdentifier("pinnedWritingSurface")
      wantsLayer = true
      updateSurfaceColor(color)
    }

    override init(frame frameRect: NSRect) {
      surfaceColor = .textBackgroundColor
      super.init(frame: frameRect)
      identifier = NSUserInterfaceItemIdentifier("pinnedWritingSurface")
      wantsLayer = true
      updateSurfaceColor()
    }

    required init?(coder: NSCoder) {
      surfaceColor = .textBackgroundColor
      super.init(coder: coder)
      identifier = NSUserInterfaceItemIdentifier("pinnedWritingSurface")
      wantsLayer = true
      updateSurfaceColor()
    }

    override func updateLayer() {
      updateSurfaceColor()
    }

    override func viewDidChangeEffectiveAppearance() {
      super.viewDidChangeEffectiveAppearance()
      needsDisplay = true
    }

    func updateSurfaceColor() {
      effectiveAppearance.performAsCurrentDrawingAppearance {
        layer?.backgroundColor = surfaceColor.cgColor
      }
    }

    func updateSurfaceColor(_ color: NSColor) {
      surfaceColor = color
      updateSurfaceColor()
    }
  }

  private struct SolidOverflowSizeDraft<Content: View>: View {
    @State private var draft: String? = nil
    @ViewBuilder let content: (Binding<String?>) -> Content

    var body: some View { content($draft) }
  }

  private struct CrispToolbarButtonStyle: ButtonStyle {
    let motion: AppMotion

    func makeBody(configuration: Configuration) -> some View {
      CrispToolbarButtonBody(configuration: configuration, motion: motion)
    }
  }

  private struct CrispToolbarButtonBody: View {
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false
    let configuration: ButtonStyleConfiguration
    let motion: AppMotion

    var body: some View {
      configuration.label
        .background(
          isEnabled && isHovered ? Color.primary.opacity(0.10) : .clear,
          in: RoundedRectangle(cornerRadius: 5)
        )
        .scaleEffect(configuration.isPressed ? motion.pressScale : 1)
        .animation(motion.quick, value: configuration.isPressed)
        .onHover { isHovered = $0 }
    }
  }

  // Frames never follow presentation offsets: every slot is measured from the
  // original row, so reversing direction cannot chase an animated hit region.
  struct FluidTabReorder: Equatable {
    var interaction: ReorderInteraction
    let frames: [UUID: CGRect]
    let grabOffset: CGFloat
    let spacing: CGFloat
    private let axis: CGFloat
    private let remaining: [UUID]
    private let remainingIndices: [UUID: Int]
    private let slotPositions: [CGFloat]
    private let allowed: ClosedRange<Int>
    let originalIndex: Int
    private(set) var destination: Int

    init?(interaction: ReorderInteraction, frames: [UUID: CGRect], pointerX: CGFloat, spacing: CGFloat = 6) {
      guard let source = frames[interaction.sourceID], source.width > 0,
        interaction.originalIDs.allSatisfy({ frames[$0] != nil }),
        let firstID = interaction.originalIDs.first, let first = frames[firstID],
        let lastID = interaction.originalIDs.last, let last = frames[lastID],
        let index = interaction.originalIDs.firstIndex(of: interaction.sourceID)
      else { return nil }
      self.interaction = interaction
      self.frames = frames
      self.spacing = spacing
      let direction: CGFloat = first.midX > last.midX ? -1 : 1
      axis = direction
      grabOffset = direction * pointerX - (direction > 0 ? source.minX : -source.maxX)
      let remaining = interaction.originalIDs.filter { $0 != interaction.sourceID }
      self.remaining = remaining
      remainingIndices = Dictionary(uniqueKeysWithValues: remaining.enumerated().map {
        ($0.element, $0.offset)
      })
      var positions = [direction > 0 ? first.minX : -first.maxX]
      for id in remaining { positions.append(positions.last! + frames[id]!.width + spacing) }
      slotPositions = positions
      let pinnedCount = remaining.lazy.filter { interaction.pinnedIDs.contains($0) }.count
      allowed = interaction.pinnedIDs.contains(interaction.sourceID)
        ? 0...pinnedCount : pinnedCount...remaining.count
      originalIndex = index
      destination = index
    }

    private var sourceFrame: CGRect { frames[interaction.sourceID]! }
    private func leadingEdge(of frame: CGRect) -> CGFloat {
      axis > 0 ? frame.minX : -frame.maxX
    }
    var slotFrame: CGRect {
      let leading = slotPositions[destination]
      let x = axis > 0 ? leading : -leading - sourceFrame.width
      return CGRect(x: x, y: sourceFrame.minY, width: sourceFrame.width, height: sourceFrame.height)
    }
    @discardableResult mutating func update(pointerX: CGFloat) -> Bool {
      let leading = axis * pointerX - grabOffset
      var lower = allowed.lowerBound
      var upper = allowed.upperBound
      while lower < upper {
        let midpoint = lower + (upper - lower) / 2
        if leading <= (slotPositions[midpoint] + slotPositions[midpoint + 1]) / 2 {
          upper = midpoint
        } else {
          lower = midpoint + 1
        }
      }
      guard destination != lower else { return false }
      destination = lower
      let pinned = interaction.pinnedIDs.contains(interaction.sourceID)
      interaction.clearTarget()
      if destination < remaining.count,
        interaction.pinnedIDs.contains(remaining[destination]) == pinned {
        interaction.propose(over: remaining[destination], after: false, currentIDs: interaction.originalIDs)
      } else if destination > 0, interaction.pinnedIDs.contains(remaining[destination - 1]) == pinned {
        interaction.propose(over: remaining[destination - 1], after: true, currentIDs: interaction.originalIDs)
      }
      return true
    }
    func offset(for id: UUID) -> CGFloat {
      guard let original = frames[id], let index = remainingIndices[id]
      else { return 0 }
      let newX = slotPositions[index] + (index >= destination ? sourceFrame.width + spacing : 0)
      return axis * (newX - leadingEdge(of: original))
    }
    func isValid(ids: [UUID], pins: Set<UUID>, frames liveFrames: [UUID: CGRect],
      backingScaleFactor: CGFloat = 1) -> Bool {
      let backingPixel = 1 / max(1, backingScaleFactor)
      return ids == interaction.originalIDs && pins == interaction.pinnedIDs
        && hasMatchingFrames(liveFrames, tolerance: backingPixel)
    }
    func hasMatchingFrames(_ liveFrames: [UUID: CGRect], tolerance: CGFloat) -> Bool {
      interaction.originalIDs.allSatisfy { id in
        guard let frozen = frames[id], let live = liveFrames[id] else { return false }
        return abs(frozen.minX - live.minX) <= tolerance
          && abs(frozen.minY - live.minY) <= tolerance
          && abs(frozen.width - live.width) <= tolerance
          && abs(frozen.height - live.height) <= tolerance
      }
    }
    static func scrollDelta(pointerX: CGFloat, viewport: ClosedRange<CGFloat>) -> CGFloat {
      guard viewport.contains(pointerX) else { return 0 }
      let edge: CGFloat = min(32, (viewport.upperBound - viewport.lowerBound) / 3)
      if pointerX < viewport.lowerBound + edge { return -10 * (1 - (pointerX - viewport.lowerBound) / edge) }
      if pointerX > viewport.upperBound - edge { return 10 * (1 - (viewport.upperBound - pointerX) / edge) }
      return 0
    }
  }

  @MainActor protocol FluidTabDragDestination: AnyObject {
    var dropRegion: NSView? { get }
    func reorderSourceViews() -> [UUID: ReorderSourceHostingView]
  }

  @MainActor final class FluidTabDragController: ObservableObject {
    private(set) var preview: FluidTabReorder?
    private(set) var inside = false
    var reduceMotion = false {
      didSet {
        if reduceMotion && !oldValue {
          settlingPreview?.close()
          presentDisplacement(animated: false)
        }
      }
    }
    weak var view: (NSView & FluidTabDragDestination)?
    private var session: ReorderDropSession?
    private var currentIDs: (() -> [UUID])?
    private var currentPins: (() -> Set<UUID>)?
    private var workspaceGeneration: (() -> UInt64)?
    private var validatedGeneration: UInt64?
    private var canSettleInFrozenSlot: (() -> Bool)?
    private enum Commit {
      case note((UUID, Int) -> Void)
      case folder((UUID, Int) -> Bool)
    }
    private var commit: Commit?
    private var finish: (() -> Void)?
    private var timer: Timer?
    private var nativePoint: NSPoint?
    private weak var viewportView: NSView?
    private weak var scrollView: NSScrollView?
    private var viewportSize: NSSize?
    private var geometryDirty = false
    private var validatedScale: CGFloat?
    private var geometryObservers: [AnyCancellable] = []
    private var sources: [UUID: ReorderSourceHostingView] = [:]
    private var spacing: CGFloat = 6
    private var accepted = false
    private weak var sourceView: ReorderSourceHostingView?
    private var acceptedSlot: NSRect?
    private var settlingPreview: ReorderNativePreview?
    private var committedSources: [UUID: ReorderSourceHostingView] = [:]
    private var committedFolderFrames: [UUID: CGRect]?
    private(set) var committedClearTask: Task<Void, Never>?

    private var pendingInteraction: ReorderInteraction?

    func prepare(interaction: ReorderInteraction, session: ReorderDropSession,
      currentIDs: @escaping () -> [UUID], currentPins: @escaping () -> Set<UUID>,
      workspaceGeneration: (() -> UInt64)? = nil,
      canSettleInFrozenSlot: (() -> Bool)? = nil,
      move: @escaping (UUID, Int) -> Void, finish: @escaping () -> Void, spacing: CGFloat = 6) {
      prepare(interaction: interaction, session: session, currentIDs: currentIDs, currentPins: currentPins,
        workspaceGeneration: workspaceGeneration, canSettleInFrozenSlot: canSettleInFrozenSlot,
        commit: .note(move), finish: finish, spacing: spacing)
    }

    func prepareFolder(interaction: ReorderInteraction, session: ReorderDropSession,
      currentIDs: @escaping () -> [UUID], workspaceGeneration: @escaping () -> UInt64,
      move: @escaping (UUID, Int) -> Bool, finish: @escaping () -> Void, spacing: CGFloat) {
      prepare(interaction: interaction, session: session, currentIDs: currentIDs, currentPins: { [] },
        workspaceGeneration: workspaceGeneration, canSettleInFrozenSlot: { true },
        commit: .folder(move), finish: finish, spacing: spacing)
    }

    private func prepare(interaction: ReorderInteraction, session: ReorderDropSession,
      currentIDs: @escaping () -> [UUID], currentPins: @escaping () -> Set<UUID>,
      workspaceGeneration: (() -> UInt64)?, canSettleInFrozenSlot: (() -> Bool)?,
      commit: Commit, finish: @escaping () -> Void, spacing: CGFloat) {
      clearCommittedDisplacements()
      cancel()
      pendingInteraction = interaction
      self.session = session
      self.currentIDs = currentIDs
      self.currentPins = currentPins
      self.workspaceGeneration = workspaceGeneration
      self.canSettleInFrozenSlot = canSettleInFrozenSlot
      self.commit = commit
      self.finish = finish
      self.spacing = spacing
    }

    // Native dragging items already contain the visible tab snapshot here.
    func began(at pointer: NSPoint) {
      guard let interaction = pendingInteraction, let view, let window = view.window else { return }
      let localPointer = view.convert(window.convertPoint(fromScreen: pointer), from: nil)
      let sources = view.reorderSourceViews()
      let frames = sources.mapValues { view.convert($0.bounds, from: $0) }
      guard let initial = FluidTabReorder(
        interaction: interaction, frames: frames, pointerX: localPointer.x, spacing: spacing
      )
      else { cancel(); return }
      guard let sourceView = sources[interaction.sourceID] else { cancel(); return }
      let viewport = viewport(for: view)
      viewportView = viewport
      viewportSize = viewport.bounds.size
      scrollView = view.enclosingScrollView
      self.sources = sources
      geometryDirty = false
      validatedScale = window.backingScaleFactor
      preview = initial
      self.sourceView = sourceView
      guard validate() else { cancel(); return }
      observeSourceGeometry()
      setInside(true)
      nativePoint = pointer
    }

    func sourceGeometryDidChange() {
      geometryDirty = true
      if committedFolderFrames != nil { clearFolderDisplacementsAfterLayout() }
    }

    func clearFolderDisplacementsAfterLayout() {
      guard let frames = committedFolderFrames, let view, let window = view.window else { return }
      let tolerance = 1 / max(1, window.backingScaleFactor)
      guard frames.allSatisfy({ id, expected in
        guard let source = committedSources[id], source.window === window else { return false }
        let actual = view.convert(source.bounds, from: source)
        return abs(actual.minX - expected.minX) <= tolerance
          && abs(actual.minY - expected.minY) <= tolerance
      }) else { return }
      clearCommittedDisplacements()
    }

    private func observeSourceGeometry() {
      for source in sources.values {
        source.postsFrameChangedNotifications = true
        source.postsBoundsChangedNotifications = true
        for name in [NSView.frameDidChangeNotification, NSView.boundsDidChangeNotification] {
          geometryObservers.append(NotificationCenter.default.publisher(for: name, object: source)
            .sink { [weak self] _ in self?.sourceGeometryDidChange() })
        }
      }
    }

    private func validate(force: Bool = false) -> Bool {
      guard let preview, let currentIDs, let currentPins, let view, let window = view.window,
        let viewportView, viewportSize == viewportView.bounds.size else { return false }
      let generation = workspaceGeneration?()
      if force || generation == nil || generation != validatedGeneration {
        guard preview.interaction.originalIDs == currentIDs(),
          preview.interaction.pinnedIDs == currentPins() else { return false }
        validatedGeneration = generation
      }
      let scale = window.backingScaleFactor
      if force || geometryDirty || scale != validatedScale {
        let liveSources = view.reorderSourceViews()
        guard viewportView === viewport(for: view),
          preview.interaction.originalIDs.allSatisfy({ liveSources[$0] === sources[$0] }),
          preview.hasMatchingFrames(liveSources.mapValues { view.convert($0.bounds, from: $0) },
            tolerance: 1 / max(1, scale)) else { return false }
        geometryDirty = false
        validatedScale = scale
      }
      return true
    }

    private func viewport(for view: NSView & FluidTabDragDestination) -> NSView {
      view.dropRegion ?? (view.enclosingScrollView?.contentView as NSView?) ?? view
    }

    func moved(to point: NSPoint) {
      guard let window = view?.window else { return }
      update(at: window.convertPoint(fromScreen: point), screenPoint: point)
    }

    private func update(at windowPoint: NSPoint, screenPoint: NSPoint) {
      guard !accepted, preview != nil else { return }
      guard validate(), let view, let viewportView else { cancel(); return }
      let viewportPoint = viewportView.convert(windowPoint, from: nil)
      nativePoint = screenPoint
      guard viewportView.bounds.contains(viewportPoint) else { exited(); return }
      updateProposal(pointerX: view.convert(windowPoint, from: nil).x)
      setInside(true)
      if let clip = scrollView?.contentView,
        FluidTabReorder.scrollDelta(pointerX: clip.convert(windowPoint, from: nil).x,
          viewport: clip.bounds.minX...clip.bounds.maxX) != 0 {
        startTimer()
      } else {
        stopTimer()
      }
    }

    private func updateProposal(pointerX: CGFloat) {
      if preview?.update(pointerX: pointerX) == true, inside { presentDisplacement(animated: true) }
    }

    private func presentDisplacement(animated: Bool) {
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      for (id, tab) in sources where id != preview?.interaction.sourceID {
        tab.setReorderDisplacement(inside ? preview?.offset(for: id) ?? 0 : 0,
          animated: animated && !reduceMotion)
      }
      CATransaction.commit()
    }

    // A committed drop keeps the neighbours at their dragged offsets until the reordered
    // strip is laid out, so one commit shows the new order instead of the old one first.
    func clearCommittedDisplacements() {
      committedClearTask?.cancel()
      committedClearTask = nil
      if committedFolderFrames != nil {
        committedFolderFrames = nil
        geometryObservers.removeAll()
      }
      guard !committedSources.isEmpty else { return }
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      for tab in committedSources.values { tab.setReorderDisplacement(0, animated: false) }
      CATransaction.commit()
      committedSources.removeAll()
    }

    func operation(_ sender: any NSDraggingInfo) -> NSDragOperation {
      guard let view, let window = view.window else { return [] }
      let location = sender.draggingLocation
      let type = session?.type ?? FolderDragPayload.noteType
      if type == FolderDragPayload.folderType {
        guard sender.draggingDestinationWindow === window,
          sender.draggingSource is ReorderNativeSource,
          sender.draggingSourceOperationMask.contains(.move),
          MenuWindowDropGeometry.targetRect(for: view, in: window)?.contains(location) == true
        else { return [] }
      }
      update(at: location, screenPoint: window.convertPoint(toScreen: location))
      let canAccept = session?.canAcceptDrop == true
      let sourcePresent = sender.draggingSource != nil
      let payloadPresent = sender.draggingPasteboard.availableType(
        from: [.init(type.identifier)]
      ) != nil
      return preview != nil && inside && canAccept && sourcePresent && payloadPresent ? .move : []
    }

    func exited() {
      if !accepted { setInside(false) }
      stopTimer()
    }

    func finishFolderTransferPreview(sessionID: UUID) {
      guard session?.id == sessionID else { return }
      setInside(false)
      accepted = true
      stopTimer()
      sourceView?.closeNativePreview()
    }

    func perform(_ sender: any NSDraggingInfo) -> Bool {
      let requestedOperation = operation(sender)
      guard requestedOperation == .move else { return false }
      guard validate(force: true) else { cancel(); return false }
      guard let preview, let session, let currentIDs,
        let currentPins, let commit,
        let data = sender.draggingPasteboard.data(forType: .init(session.type.identifier))
      else { return false }
      let didAccept: Bool
      if preview.destination == preview.originalIndex {
        didAccept = session.acceptDrop(data: data, commit: {})
      } else {
        switch commit {
        case .note(let move):
          didAccept = session.acceptReorder(data: data, interaction: preview.interaction,
            currentIDs: currentIDs, currentPinnedIDs: currentPins, move: move)
        case .folder(let move):
          didAccept = session.commitFolderReorderFromDestination(data: data, interaction: preview.interaction,
            currentIDs: currentIDs()) { id, destination in
            accepted = true
            stageFolderDisplacements(preview)
            guard move(id, destination) else {
              accepted = false
              clearCommittedDisplacements()
              return false
            }
            clearFolderDisplacementsAfterLayout()
            return true
          }
        }
      }
      guard didAccept else { return false }
      accepted = true
      if let view, let window = view.window {
        acceptedSlot = window.convertToScreen(view.convert(preview.slotFrame, to: nil))
      }
      stopTimer()
      return true
    }

    private func stageFolderDisplacements(_ preview: FluidTabReorder) {
      committedSources = sources.filter { $0.key != preview.interaction.sourceID }
      committedFolderFrames = preview.frames.reduce(into: [:]) { frames, entry in
        let offset = preview.offset(for: entry.key)
        if offset != 0 { frames[entry.key] = entry.value.offsetBy(dx: offset, dy: 0) }
      }
      scheduleCommittedDisplacementClear()
    }

    private func scheduleCommittedDisplacementClear() {
      committedClearTask?.cancel()
      committedClearTask = Task { @MainActor [weak self] in
        try? await Task.sleep(for: .milliseconds(150))
        guard !Task.isCancelled else { return }
        self?.clearCommittedDisplacements()
      }
    }

    func ended(sessionID: UUID, operation: NSDragOperation) {
      guard session?.id == sessionID else { return }
      let committed = accepted && operation == .move
      let settling = committed && !reduceMotion && beginSettlement()
      reset(animated: !committed, keepSourceHidden: settling)
    }
    private func beginSettlement() -> Bool {
      guard canSettleInFrozenSlot?() == true,
        let acceptedSlot, let preview, let sourceView, let window = sourceView.window,
        currentIDs?().firstIndex(of: preview.interaction.sourceID) == preview.destination,
        window.isVisible, let nativePreview = sourceView.takeNativePreview() else { return false }
      settlingPreview = nativePreview
      let started = nativePreview.settle(to: acceptedSlot, in: window) { [weak self, weak sourceView] in
        sourceView?.setDraggingSourceHidden(false)
        self?.settlingPreview = nil
      }
      if !started { settlingPreview = nil }
      return started
    }
    func cancel() {
      settlingPreview?.close()
      session?.cancel()
      reset()
    }
    private func reset(animated: Bool = true, keepSourceHidden: Bool = false) {
      stopTimer()
      sourceView?.closeNativePreview()
      if !keepSourceHidden { sourceView?.setDraggingSourceHidden(false) }
      sourceView = nil
      inside = false
      if animated {
        if committedFolderFrames != nil { clearCommittedDisplacements() }
        presentDisplacement(animated: true)
      } else if session?.type != FolderDragPayload.folderType {
        committedSources = sources.filter { $0.key != preview?.interaction.sourceID }
        scheduleCommittedDisplacementClear()
      } else {
        clearFolderDisplacementsAfterLayout()
      }
      if committedFolderFrames == nil { geometryObservers.removeAll() }
      sources.removeAll()
      let finish = finish
      self.finish = nil
      currentIDs = nil
      currentPins = nil
      workspaceGeneration = nil
      validatedGeneration = nil
      canSettleInFrozenSlot = nil
      commit = nil
      viewportView = nil
      scrollView = nil
      viewportSize = nil
      validatedScale = nil
      geometryDirty = false
      session = nil
      pendingInteraction = nil
      preview = nil
      accepted = false
      acceptedSlot = nil
      nativePoint = nil
      finish?()
    }
    private func setInside(_ value: Bool) {
      guard inside != value else { return }
      inside = value
      sourceView?.setDraggingSourceHidden(value)
      presentDisplacement(animated: true)
    }
    private func startTimer() {
      guard timer == nil else { return }
      let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
        MainActor.assumeIsolated { self?.tick() }
      }
      self.timer = timer
      RunLoop.main.add(timer, forMode: .common)
      RunLoop.main.add(timer, forMode: .eventTracking)
    }
    private func stopTimer() { timer?.invalidate(); timer = nil }
    func tick() {
      guard inside, !accepted, let nativePoint, let view, let window = view.window,
        let scroll = scrollView, let document = scroll.documentView else { stopTimer(); return }
      guard validate() else { cancel(); return }
      let clip = scroll.contentView
      let windowPoint = window.convertPoint(fromScreen: nativePoint)
      let point = clip.convert(windowPoint, from: nil)
      guard clip.bounds.contains(point) else { exited(); return }
      let delta = FluidTabReorder.scrollDelta(pointerX: point.x, viewport: clip.bounds.minX...clip.bounds.maxX)
      if delta != 0 {
        let x = min(max(clip.bounds.minX + delta, 0), max(0, document.bounds.width - clip.bounds.width))
        // Constraining an NSClipView can leave floating-point rounding residue at an edge.
        // Treat only that numerical noise as unchanged while preserving real subpixel scrolling.
        let coordinateMagnitude = max(1, abs(x), abs(clip.bounds.minX))
        let noiseTolerance = CGFloat.ulpOfOne.squareRoot() * coordinateMagnitude
        guard abs(x - clip.bounds.minX) > noiseTolerance else { stopTimer(); return }
        clip.scroll(to: NSPoint(x: x, y: clip.bounds.minY))
        scroll.reflectScrolledClipView(clip)
        updateProposal(pointerX: view.convert(windowPoint, from: nil).x)
      } else {
        stopTimer()
      }
    }
  }

  private struct NoteTabDropRegion: NSViewRepresentable {
    func makeNSView(context: Context) -> Region {
      let region = Region()
      region.wantsLayer = true
      return region
    }
    func updateNSView(_ view: Region, context: Context) {}

    final class Region: NSView {
      override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        sequence(first: superview, next: { $0?.superview })
          .compactMap { $0 as? FluidTabDestinationView }.first?.dropRegion = self
      }

      override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
  }

  private struct FluidTabStripHost<Content: View>: NSViewRepresentable {
    let controller: FluidTabDragController
    let selectedID: UUID?
    let selectedColor: Color?
    let hoverColor: Color?
    let reduceMotion: Bool
    let capsuleOutset: CGFloat
    let content: Content
    init(controller: FluidTabDragController, selectedID: UUID?, selectedColor: Color?, hoverColor: Color?,
      reduceMotion: Bool, capsuleOutset: CGFloat, @ViewBuilder content: () -> Content) {
      self.controller = controller
      self.selectedID = selectedID
      self.selectedColor = selectedColor
      self.hoverColor = hoverColor
      self.reduceMotion = reduceMotion
      self.capsuleOutset = capsuleOutset
      self.content = content()
    }
    func makeNSView(context: Context) -> FluidTabDestinationView {
      let view = FluidTabDestinationView(rootView: AnyView(EmptyView()))
      view.sizingOptions = []
      view.wantsLayer = true
      view.registerForDraggedTypes([.init(FolderDragPayload.noteType.identifier)])
      view.controller = controller
      controller.view = view
      return view
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: FluidTabDestinationView, context: Context) -> CGSize? {
      proposal.width.map { CGSize(width: $0, height: NoteTabCompression.stripHeight) }
    }
    func updateNSView(_ view: FluidTabDestinationView, context: Context) {
      let signposter = FleckPerformanceSignposts.signposter
      let interval = signposter.isEnabled
        ? signposter.beginInterval(FleckPerformanceSignposts.noteTabUpdate, id: signposter.makeSignpostID()) : nil
      defer {
        if let interval { signposter.endInterval(FleckPerformanceSignposts.noteTabUpdate, interval) }
      }
      controller.sourceGeometryDidChange()
      controller.reduceMotion = reduceMotion
      view.rootView = AnyView(content.environment(\.self, context.environment))
      controller.clearCommittedDisplacements()
      view.updateSelection(
        noteID: selectedID,
        color: selectedColor.flatMap {
          NSColor(cgColor: $0.resolve(in: context.environment).cgColor)
        },
        reduceMotion: reduceMotion,
        capsuleOutset: capsuleOutset
      )
      view.updateHoverColor(hoverColor.map { $0.resolve(in: context.environment).cgColor })
    }
  }

  final class FluidTabDestinationView: NSHostingView<AnyView>, FluidTabDragDestination {
    weak var controller: FluidTabDragController?
    weak var dropRegion: NSView? {
      didSet {
        if oldValue !== dropRegion {
          installSelectionLayer()
          keepDropRegionBehindTabs()
          selectionTargetFrame = nil
          if !selectionLayoutPending { syncSelectionFrame(animated: false) }
        }
      }
    }
    let selectionHighlightLayer = CALayer()
    private var selectedID: UUID?
    private var selectedColor: NSColor?
    private weak var selectedSource: ReorderSourceHostingView?
    private var selectionTargetFrame: CGRect?
    private var selectionLayoutPending = false
    private var animatesPendingSelection = false
    private var reduceMotion = false
    private var capsuleOutset: CGFloat = 0
    let hoverHighlightLayer = CALayer()
    private weak var hoveredSource: ReorderSourceHostingView?
    private var hoverMonitor: Any?
    private var hoverExitArea: NSTrackingArea?

    override func viewWillMove(toWindow newWindow: NSWindow?) {
      if newWindow !== window { stopHoverTracking() }
      super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      startHoverTrackingIfNeeded()
    }

    func updateHoverColor(_ color: CGColor?) {
      if color != nil, hoverHighlightLayer.superlayer == nil {
        hoverHighlightLayer.zPosition = 1
        layer?.insertSublayer(hoverHighlightLayer, at: 0)
      }
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      hoverHighlightLayer.backgroundColor = color
      CATransaction.commit()
      if color == nil { stopHoverTracking() } else { startHoverTrackingIfNeeded() }
      syncHoverFrame()
    }

    private func startHoverTrackingIfNeeded() {
      guard let window, hoverHighlightLayer.backgroundColor != nil else { return }
      window.acceptsMouseMovedEvents = true
      guard hoverMonitor == nil else { return }
      let area = NSTrackingArea(
        rect: .zero, options: [.inVisibleRect, .activeAlways, .mouseEnteredAndExited],
        owner: self, userInfo: nil
      )
      addTrackingArea(area)
      hoverExitArea = area
      hoverMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) {
        [weak self] event in
        self?.updateHover(for: event)
        return event
      }
    }

    private func stopHoverTracking() {
      if let hoverMonitor { NSEvent.removeMonitor(hoverMonitor) }
      hoverMonitor = nil
      if let hoverExitArea { removeTrackingArea(hoverExitArea) }
      hoverExitArea = nil
      setHoveredSource(nil)
    }

    override func mouseEntered(with event: NSEvent) {
      if let hoverExitArea, event.trackingArea === hoverExitArea {
        updateHover(for: event)
      } else {
        super.mouseEntered(with: event)
      }
    }

    override func mouseExited(with event: NSEvent) {
      if let hoverExitArea, event.trackingArea === hoverExitArea {
        setHoveredSource(nil)
      } else {
        super.mouseExited(with: event)
      }
    }

    private func updateHover(for event: NSEvent) {
      guard event.type != .leftMouseDragged, let window, window.isVisible, event.window === window,
        let superview, visibleRect.contains(convert(event.locationInWindow, from: nil)),
        let hit = hitTest(superview.convert(event.locationInWindow, from: nil)) else {
        setHoveredSource(nil)
        return
      }
      let source = sequence(first: hit as NSView?, next: { $0?.superview })
        .compactMap { $0 as? ReorderSourceHostingView }.first
      setHoveredSource(source)
    }

    private func setHoveredSource(_ source: ReorderSourceHostingView?) {
      guard hoveredSource !== source || (source == nil && !hoverHighlightLayer.isHidden) else { return }
      hoveredSource = source
      syncHoverFrame()
    }

    private func syncHoverFrame() {
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      defer { CATransaction.commit() }
      guard hoverHighlightLayer.backgroundColor != nil, let source = hoveredSource,
        let window, let noteID = source.noteID, noteID != selectedID, source.window === window,
        source.layer?.opacity != 0 else {
        hoverHighlightLayer.isHidden = true
        return
      }
      let target = convert(source.labelCapsuleRect.insetBy(dx: -capsuleOutset, dy: -capsuleOutset), from: source)
      hoverHighlightLayer.frame = target
      hoverHighlightLayer.cornerRadius = target.height / 2
      hoverHighlightLayer.isHidden = false
    }

    private func installSelectionLayer() {
      let backdrop = dropRegion ?? self
      backdrop.wantsLayer = true
      guard let layer = backdrop.layer, selectionHighlightLayer.superlayer !== layer else { return }
      selectionHighlightLayer.isHidden = true
      selectionHighlightLayer.zPosition = -1
      selectionHighlightLayer.removeFromSuperlayer()
      layer.insertSublayer(selectionHighlightLayer, at: 0)
    }

    private func keepDropRegionBehindTabs() {
      var view = dropRegion
      while let current = view, current !== self {
        if current.layer?.zPosition != -1 { current.layer?.zPosition = -1 }
        view = current.superview
      }
    }

    func updateSelection(noteID: UUID?, color: NSColor?, reduceMotion: Bool, capsuleOutset: CGFloat = 0) {
      installSelectionLayer()
      let changed = selectedID != noteID
      let hadVisibleSelection = !selectionHighlightLayer.isHidden
        && selectionHighlightLayer.opacity != 0 && selectionTargetFrame != nil
      if changed { selectedSource = nil }
      selectedID = noteID
      selectedColor = color
      self.reduceMotion = reduceMotion
      self.capsuleOutset = capsuleOutset
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      selectionHighlightLayer.backgroundColor = color?.cgColor
      CATransaction.commit()
      if reduceMotion {
        selectionHighlightLayer.removeAnimation(forKey: "fleck.tab-selection")
      }
      if changed {
        selectionLayoutPending = true
        animatesPendingSelection = hadVisibleSelection && !reduceMotion && window?.isVisible != false
        needsLayout = true
      } else if !selectionLayoutPending {
        syncSelectionFrame(animated: false)
      }
      syncHoverFrame()
    }

    override func layout() {
      let signposter = FleckPerformanceSignposts.signposter
      let interval = signposter.isEnabled
        ? signposter.beginInterval(FleckPerformanceSignposts.noteTabLayout, id: signposter.makeSignpostID()) : nil
      defer {
        if let interval { signposter.endInterval(FleckPerformanceSignposts.noteTabLayout, interval) }
      }
      super.layout()
      keepDropRegionBehindTabs()
      let animated = selectionLayoutPending && animatesPendingSelection && !reduceMotion
      selectionLayoutPending = false
      syncSelectionFrame(animated: animated)
      if hoveredSource != nil { syncHoverFrame() }
    }

    func selectionSourcePresentationDidChange(_ source: ReorderSourceHostingView, animated: Bool) {
      guard !selectionLayoutPending, source.noteID == selectedID else { return }
      syncSelectionFrame(animated: animated && !reduceMotion)
    }

    func selectedCapsuleColor(for source: ReorderSourceHostingView) -> NSColor? {
      source.noteID == selectedID ? selectedColor : nil
    }

    private func syncSelectionFrame(animated: Bool) {
      if let selectedSource, selectedSource.noteID != selectedID || !selectedSource.isDescendant(of: self) {
        self.selectedSource = nil
      }
      if selectedSource == nil, let selectedID { selectedSource = sourceView(for: selectedID) }
      guard selectedColor != nil, let source = selectedSource else {
        if selectionHighlightLayer.isHidden { return }
        selectionHighlightLayer.removeAnimation(forKey: "fleck.tab-selection")
        selectionTargetFrame = nil
        selectionHighlightLayer.isHidden = true
        return
      }
      var target = (dropRegion ?? self).convert(
        source.labelCapsuleRect.insetBy(dx: -capsuleOutset, dy: -capsuleOutset), from: source
      )
      target.origin.x += source.layer?.transform.m41 ?? 0
      let opacity: Float = source.layer?.opacity == 0 ? 0 : 1
      if target == selectionTargetFrame,
        selectionHighlightLayer.opacity == opacity, !selectionHighlightLayer.isHidden { return }
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      selectionHighlightLayer.isHidden = false
      selectionHighlightLayer.opacity = opacity
      CATransaction.commit()
      guard target != selectionTargetFrame else { return }
      let fromPosition = selectionHighlightLayer.presentation()?.position ?? selectionHighlightLayer.position
      let fromBounds = selectionHighlightLayer.presentation()?.bounds ?? selectionHighlightLayer.bounds
      selectionTargetFrame = target
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      selectionHighlightLayer.position = CGPoint(x: target.midX, y: target.midY)
      selectionHighlightLayer.bounds = CGRect(origin: .zero, size: target.size)
      selectionHighlightLayer.cornerRadius = target.height / 2
      selectionHighlightLayer.removeAnimation(forKey: "fleck.tab-selection")
      if animated {
        let position = CABasicAnimation(keyPath: "position")
        position.fromValue = fromPosition
        position.toValue = selectionHighlightLayer.position
        position.duration = AppMotion.selectionDuration
        let bounds = CABasicAnimation(keyPath: "bounds")
        bounds.fromValue = fromBounds
        bounds.toValue = selectionHighlightLayer.bounds
        bounds.duration = AppMotion.selectionDuration
        let group = CAAnimationGroup()
        group.animations = [position, bounds]
        group.duration = AppMotion.selectionDuration
        group.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        group.beginTime = selectionHighlightLayer.convertTime(CACurrentMediaTime(), from: nil)
        selectionHighlightLayer.add(group, forKey: "fleck.tab-selection")
      }
      CATransaction.commit()
    }

    func sourceFrames() -> [UUID: CGRect] {
      reorderSourceViews().mapValues { convert($0.bounds, from: $0) }
    }

    func reorderSourceViews() -> [UUID: ReorderSourceHostingView] {
      var sources: [UUID: ReorderSourceHostingView] = [:]
      func collect(_ view: NSView) {
        if let source = view as? ReorderSourceHostingView, let noteID = source.noteID {
          sources[noteID] = source
          return
        }
        for child in view.subviews { collect(child) }
      }
      collect(self)
      return sources
    }

    func sourceView(for noteID: UUID) -> ReorderSourceHostingView? {
      func find(_ view: NSView) -> ReorderSourceHostingView? {
        if let source = view as? ReorderSourceHostingView, source.noteID == noteID {
          return source
        }
        return view.subviews.lazy.compactMap(find).first
      }
      return find(self)
    }
    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
      controller?.operation(sender) ?? []
    }
    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
      controller?.operation(sender) ?? []
    }
    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
      controller?.exited()
    }
    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
      let prepared = controller?.operation(sender) == .move
      guard prepared else { return false }
      sender.animatesToDestination = false
      return true
    }
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
      controller?.perform(sender) ?? false
    }
  }

  private struct FolderTabDropRegion: NSViewRepresentable {
    let controller: FluidTabDragController
    let reduceMotion: Bool
    let folderIDs: [UUID]

    func makeNSView(context: Context) -> FolderTabDropRegionView {
      let view = FolderTabDropRegionView()
      view.controller = controller
      view.registerForDraggedTypes([.init(FolderDragPayload.folderType.identifier)])
      controller.view = view
      return view
    }

    func updateNSView(_ view: FolderTabDropRegionView, context: Context) {
      controller.reduceMotion = reduceMotion
      view.setFolderIDs(folderIDs)
    }

    static func dismantleNSView(_ view: FolderTabDropRegionView, coordinator: ()) {
      view.detachController()
    }
  }

  final class FolderTabDropRegionView: NSView, FluidTabDragDestination {
    weak var controller: FluidTabDragController?
    var dropRegion: NSView? { nil }
    private var folderIDs: [UUID] = []

    func setFolderIDs(_ ids: [UUID]) {
      guard folderIDs != ids else { return }
      folderIDs = ids
      controller?.clearFolderDisplacementsAfterLayout()
      needsLayout = true
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
      super.layout()
      controller?.clearFolderDisplacementsAfterLayout()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
      if window != nil, newWindow !== window { detachController() }
      super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      if window != nil { controller?.view = self }
    }

    func detachController() {
      guard let controller, controller.view === self else { return }
      controller.cancel()
      controller.clearCommittedDisplacements()
      controller.view = nil
    }

    func reorderSourceViews() -> [UUID: ReorderSourceHostingView] {
      guard let controller, let document = enclosingScrollView?.documentView else { return [:] }
      var sources: [UUID: ReorderSourceHostingView] = [:]
      func collect(_ view: NSView) {
        if let source = view as? ReorderSourceHostingView,
          source.folderDrag === controller, let id = source.folderLabel?.id {
          sources[id] = source
          return
        }
        for child in view.subviews { collect(child) }
      }
      collect(document)
      return sources
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
      controller?.operation(sender) ?? []
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
      controller?.operation(sender) ?? []
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
      controller?.exited()
    }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
      guard controller?.operation(sender) == .move else { return false }
      sender.animatesToDestination = false
      return true
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
      controller?.perform(sender) ?? false
    }
  }

  struct FolderChipHostState: Equatable {
    let stateOwner: ObjectIdentifier
    let dropCoordinator: ObjectIdentifier?
    let id: UUID
    let name: String
    let count: Int
    let selected: Bool
    var glassCountInk: Color? = nil
    let focused: Bool
    let dropTarget: Bool
    let covered: Bool
    let directDrop: Bool
    let theme: FleckThemeSnapshot
    let font: FleckUIFont
    let chrome: FleckChromeAppearance
    let activeInteraction: Bool
  }

  struct FolderChipHostEnvironment: Equatable {
    let layoutDirection: LayoutDirection
    let locale: Locale
    let dynamicTypeSize: DynamicTypeSize
    let reduceMotion: Bool
    let enabled: Bool
  }

  struct NoteTabLabelState: Equatable {
    let title: String
    let fittedTitle: String
    let color: String?
    let selected: Bool
    let pinned: Bool
    let shared: Bool
    let theme: FleckThemeSnapshot
    let font: FleckUIFont
    let reduceMotion: Bool
  }

  private struct ReorderDragSource: ViewModifier {
    let begin: () -> (NSItemProvider, NSPasteboardWriting?, (NSDragOperation) -> Void)
    var began: ((NSPoint) -> Void)? = nil
    var moved: ((NSPoint) -> Void)? = nil
    var activate: (() -> Void)? = nil
    var noteID: UUID? = nil
    var tabLabel: NoteTabLabelState? = nil
    var folderDrag: FluidTabDragController? = nil
    var folderLabel: FolderChipHostState? = nil

    func body(content: Content) -> some View {
      let host = ReorderDragHost(content: content, begin: begin, began: began, moved: moved,
        activate: activate, noteID: noteID, tabLabel: tabLabel, folderDrag: folderDrag, folderLabel: folderLabel)
      if noteID != nil {
        host.accessibilityRepresentation { content }
      } else {
        host
      }
    }
  }

  private struct ReorderDragHost<Content: View>: NSViewRepresentable {
    let content: Content
    let begin: () -> (NSItemProvider, NSPasteboardWriting?, (NSDragOperation) -> Void)
    let began: ((NSPoint) -> Void)?
    let moved: ((NSPoint) -> Void)?
    let activate: (() -> Void)?
    let noteID: UUID?
    let tabLabel: NoteTabLabelState?
    let folderDrag: FluidTabDragController?
    let folderLabel: FolderChipHostState?

    func makeNSView(context: Context) -> ReorderSourceHostingView {
      let view = ReorderSourceHostingView(rootView: AnyView(EmptyView()))
      view.sizingOptions = tabLabel == nil ? [.intrinsicContentSize] : []
      if tabLabel != nil || folderDrag != nil { view.wantsLayer = true }
      return view
    }

    func sizeThatFits(
      _ proposal: ProposedViewSize, nsView: ReorderSourceHostingView, context: Context
    ) -> CGSize? {
      guard tabLabel != nil, let width = proposal.width else { return nil }
      return CGSize(width: width, height: NoteTabCompression.tabHeight)
    }

    func updateNSView(_ view: ReorderSourceHostingView, context: Context) {
      let changedNote = view.noteID != noteID
      view.noteID = noteID
      view.folderDrag = folderDrag
      view.onBegan = began
      view.onMoved = moved
      view.onNativeBegin = begin
      view.onPrimaryClick = activate
      if noteID == nil {
        let env = context.environment
        let folderEnvironment = FolderChipHostEnvironment(layoutDirection: env.layoutDirection,
          locale: env.locale, dynamicTypeSize: env.dynamicTypeSize, reduceMotion: env.accessibilityReduceMotion,
          enabled: env.isEnabled)
        if view.folderLabel != folderLabel || folderLabel?.activeInteraction != false
          || view.folderEnvironment != folderEnvironment {
          view.folderLabel = folderLabel
          view.folderEnvironment = folderEnvironment
          view.rootView = AnyView(content.environment(\.self, env))
        }
      } else if changedNote || view.tabLabel != tabLabel || view.tabLayoutDirection != context.environment.layoutDirection
        || view.tabEnabled != context.environment.isEnabled {
        view.tabLabel = tabLabel
        view.tabLayoutDirection = context.environment.layoutDirection
        view.tabEnabled = context.environment.isEnabled
        view.rootView = AnyView(content.environment(\.self, context.environment))
      }
    }
  }

  final class ReorderSourceHostingView: NSHostingView<AnyView> {
    var noteID: UUID?
    weak var folderDrag: FluidTabDragController?
    var tabLabel: NoteTabLabelState?
    var tabLayoutDirection: LayoutDirection?
    var tabEnabled: Bool?
    var folderLabel: FolderChipHostState?
    var folderEnvironment: FolderChipHostEnvironment?

    var labelCapsuleRect: CGRect {
      if tabLabel != nil { return bounds }
      let fitting = fittingSize
      guard fitting.width > 0, fitting.height > 0 else { return bounds }
      let size = CGSize(width: min(bounds.width, fitting.width), height: min(bounds.height, fitting.height))
      return CGRect(
        x: bounds.midX - size.width / 2,
        y: bounds.midY - size.height / 2,
        width: size.width,
        height: size.height
      )
    }

    // Keep layout in its original order during hover. AppKit owns the layer
    // transition, including interruption, instead of relying on SwiftUI to
    // animate the frame of a native representable during drag tracking.
    func setReorderDisplacement(_ offset: CGFloat, animated: Bool) {
      wantsLayer = true
      guard let layer else { return }
      let key = "fleck.tab-reorder"
      if layer.transform.m41 == offset {
        if !animated { layer.removeAnimation(forKey: key) }
        return
      }
      let from = layer.presentation()?.transform.m41 ?? layer.transform.m41
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      var transform = layer.transform
      transform.m41 = offset
      layer.transform = transform
      layer.removeAnimation(forKey: key)
      if animated && abs(from - offset) > 0.01 {
        let animation = CABasicAnimation(keyPath: "transform.translation.x")
        animation.fromValue = from
        animation.toValue = offset
        animation.duration = AppMotion.standardDuration
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(animation, forKey: key)
      }
      CATransaction.commit()
      tabDestination?.selectionSourcePresentationDidChange(self, animated: animated)
    }

    func setDraggingSourceHidden(_ hidden: Bool) {
      wantsLayer = true
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      layer?.opacity = hidden ? 0 : 1
      CATransaction.commit()
      tabDestination?.selectionSourcePresentationDidChange(self, animated: false)
    }

    private var tabDestination: FluidTabDestinationView? {
      sequence(first: superview, next: { $0?.superview })
        .compactMap { $0 as? FluidTabDestinationView }.first
    }

    var onEnd: ((NSDragOperation) -> Void)?
    var onBegan: ((NSPoint) -> Void)?
    var onMoved: ((NSPoint) -> Void)?
    var onNativeBegin: (() -> (NSItemProvider, NSPasteboardWriting?, (NSDragOperation) -> Void))?
    var onPrimaryClick: (() -> Void)?
    #if DEBUG
      var interceptNativeDrag: (([NSDraggingItem], ReorderNativeSource, NSEvent) -> Bool)?
    #endif
    private var pointerDown: (event: NSEvent, point: NSPoint)?
    private var sourceProxy: ReorderNativeSource?
    private weak var settlingNativePreview: ReorderNativePreview?

    override func mouseDown(with event: NSEvent) {
      guard onNativeBegin != nil, !event.modifierFlags.contains(.control) else {
        pointerDown = nil
        super.mouseDown(with: event)
        return
      }
      pointerDown = (event, convert(event.locationInWindow, from: nil))
    }

    override func mouseDragged(with event: NSEvent) {
      guard let onNativeBegin else {
        super.mouseDragged(with: event)
        return
      }
      guard let press = pointerDown, sourceProxy == nil else { return }
      let point = convert(event.locationInWindow, from: nil)
      let distance = NSPoint(x: point.x - press.point.x, y: point.y - press.point.y)
      guard distance.x * distance.x + distance.y * distance.y >= 16 else { return }
      pointerDown = nil
      let image = draggingImage()
      let usesOverlay = noteID != nil || folderDrag != nil
      let preview: ReorderNativePreview?
      if !usesOverlay {
        preview = nil
      } else {
        guard let tabPreview = ReorderNativePreview(
          image: image, sourceView: self, grabPoint: press.point
        ) else { return }
        preview = tabPreview
      }
      let (_, pasteboardWriter, end) = onNativeBegin()
      guard let pasteboardWriter else {
        preview?.close()
        end([])
        return
      }
      let item = NSDraggingItem(pasteboardWriter: pasteboardWriter)
      item.setDraggingFrame(bounds, contents: usesOverlay ? nil : image)
      let id = UUID()
      let proxy = ReorderNativeSource(
        id: id, source: nil, began: onBegan, preview: preview
      ) { [weak self] operation in
        end(operation)
        if self?.sourceProxy?.id == id { self?.sourceProxy = nil }
      }
      proxy.moved = onMoved
      proxy.pickupPoint = window?.convertPoint(toScreen: event.locationInWindow)
      sourceProxy = proxy
      #if DEBUG
        if interceptNativeDrag?([item], proxy, press.event) == true {
          proxy.end([])
          return
        }
      #endif
      let session = super.beginDraggingSession(with: [item],
        event: usesOverlay ? press.event : event, source: proxy)
      session.animatesToStartingPositionsOnCancelOrFail = false
    }

    override func mouseUp(with event: NSEvent) {
      guard onNativeBegin != nil else {
        super.mouseUp(with: event)
        return
      }
      guard pointerDown != nil else { return }
      pointerDown = nil
      let point = convert(event.locationInWindow, from: nil)
      if bounds.contains(point) { onPrimaryClick?() }
    }

    override func rightMouseDown(with event: NSEvent) {
      pointerDown = nil
      super.rightMouseDown(with: event)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
      if window !== newWindow {
        sourceProxy?.closePreview()
        settlingNativePreview?.close()
      }
      super.viewWillMove(toWindow: newWindow)
    }

    private func draggingImage() -> NSImage {
      var image = NSImage(size: bounds.size)
      effectiveAppearance.performAsCurrentDrawingAppearance {
        guard let captured = bitmapImageRepForCachingDisplay(in: bounds) else { return }
        cacheDisplay(in: bounds, to: captured)
        image = Self.compositedDraggingImage(
          captured: captured, size: bounds.size, appearance: effectiveAppearance,
          selectedCapsuleColor: tabDestination?.selectedCapsuleColor(for: self),
          selectedCapsuleRect: labelCapsuleRect
        ) ?? image
      }
      return image
    }

    static func compositedDraggingImage(captured: NSBitmapImageRep, size: NSSize,
      appearance: NSAppearance, selectedCapsuleColor: NSColor? = nil,
      selectedCapsuleRect: NSRect? = nil) -> NSImage? {
      let image = NSImage(size: size)
      guard let selectedCapsuleColor else {
        image.addRepresentation(captured)
        return image
      }
      guard let representation = captured.copy() as? NSBitmapImageRep else { return nil }
      representation.size = size
      guard let context = NSGraphicsContext(bitmapImageRep: representation) else { return nil }
      appearance.performAsCurrentDrawingAppearance {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        let rect = NSRect(origin: .zero, size: size)
        context.compositingOperation = .destinationOver
        selectedCapsuleColor.setFill()
        let capsule = selectedCapsuleRect ?? rect
        NSBezierPath(
          roundedRect: capsule, xRadius: capsule.height / 2, yRadius: capsule.height / 2
        ).fill()
        NSGraphicsContext.restoreGraphicsState()
      }
      image.addRepresentation(representation)
      return image
    }

    func closeNativePreview() {
      sourceProxy?.closePreview()
    }

    func takeNativePreview() -> ReorderNativePreview? {
      let preview = sourceProxy?.takePreview()
      settlingNativePreview = preview
      return preview
    }

    override func beginDraggingSession(with items: [NSDraggingItem], event: NSEvent,
      source: any NSDraggingSource) -> NSDraggingSession {
      let id = UUID()
      let began = onBegan
      let end = onEnd
      onEnd = nil
      let proxy = ReorderNativeSource(id: id, source: source, began: began) { [weak self] operation in
        end?(operation)
        if self?.sourceProxy?.id == id { self?.sourceProxy = nil }
      }
      proxy.moved = onMoved
      sourceProxy = proxy
      let session = super.beginDraggingSession(with: items, event: event, source: proxy)
      if began != nil {
        session.animatesToStartingPositionsOnCancelOrFail = false
      }
      return session
    }
  }

  @MainActor final class ReorderNativePreview {
    let image: NSImage
    let panel: NSPanel
    private let initialFrame: NSRect
    private let grabOffset: NSPoint
    private var isClosed = false
    private var settlementObservers: [AnyCancellable] = []
    private var settlementCompletion: (() -> Void)?

    init?(image: NSImage, sourceView: NSView, grabPoint: NSPoint) {
      guard let sourceWindow = sourceView.window else { return nil }
      self.image = image
      initialFrame = sourceWindow.convertToScreen(sourceView.convert(sourceView.bounds, to: nil))
      let grabPointOnScreen = sourceWindow.convertPoint(
        toScreen: sourceView.convert(grabPoint, to: nil)
      )
      grabOffset = NSPoint(
        x: grabPointOnScreen.x - initialFrame.minX,
        y: grabPointOnScreen.y - initialFrame.minY
      )
      panel = NSPanel(
        contentRect: initialFrame,
        styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered,
        defer: false
      )
      panel.isReleasedWhenClosed = false
      panel.backgroundColor = .clear
      panel.isOpaque = false
      panel.hasShadow = false
      panel.ignoresMouseEvents = true
      panel.hidesOnDeactivate = false
      panel.level = NSWindow.Level(rawValue: sourceWindow.level.rawValue + 1)
      let imageView = NSImageView(frame: NSRect(origin: .zero, size: initialFrame.size))
      imageView.image = image
      imageView.imageScaling = .scaleNone
      panel.contentView = imageView
    }

    func show(at point: NSPoint) {
      guard !isClosed else { return }
      panel.setFrameOrigin(NSPoint(x: point.x - grabOffset.x, y: point.y - grabOffset.y))
      panel.orderFrontRegardless()
    }

    func move(to point: NSPoint) {
      guard !isClosed else { return }
      panel.setFrameOrigin(NSPoint(x: point.x - grabOffset.x, y: point.y - grabOffset.y))
    }

    func settle(to target: NSRect, in window: NSWindow, completion: @escaping () -> Void) -> Bool {
      let destination = NSRect(origin: target.origin, size: panel.frame.size)
      guard !isClosed, panel.isVisible, window.isVisible, panel.frame != destination else {
        close()
        return false
      }
      settlementCompletion = completion
      for name in [NSWindow.willCloseNotification, NSWindow.willMiniaturizeNotification] {
        settlementObservers.append(NotificationCenter.default.publisher(for: name, object: window)
          .sink { [weak self] _ in self?.close() })
      }
      settlementObservers.append(
        NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification, object: window)
          .sink { [weak self, weak window] _ in
            if window?.isVisible != true || window?.occlusionState.contains(.visible) != true {
              self?.close()
            }
          })
      window.addChildWindow(panel, ordered: .above)
      guard !isClosed else { return false }
      NSAnimationContext.runAnimationGroup { context in
        context.duration = AppMotion.standardDuration
        context.timingFunction = CAMediaTimingFunction(name: .easeOut)
        panel.animator().setFrame(destination, display: true)
      } completionHandler: { [weak self] in
        MainActor.assumeIsolated { self?.close() }
      }
      return true
    }

    func close() {
      guard !isClosed else { return }
      isClosed = true
      settlementObservers.removeAll()
      panel.parent?.removeChildWindow(panel)
      panel.orderOut(nil)
      panel.close()
      let completion = settlementCompletion
      settlementCompletion = nil
      completion?()
    }

    deinit {
      MainActor.assumeIsolated {
        close()
      }
    }
  }

  @MainActor final class ReorderNativeSource: NSObject, NSDraggingSource {
    let id: UUID
    let source: (any NSDraggingSource)?
    let began: ((NSPoint) -> Void)?
    private(set) var preview: ReorderNativePreview?
    private let endHandler: (NSDragOperation) -> Void
    var moved: ((NSPoint) -> Void)?
    /// Where the pointer was when the drag was recognized. AppKit begins at the original press
    /// and reports the first move later, so the preview would otherwise wait at its old position.
    var pickupPoint: NSPoint?

    init(id: UUID, source: (any NSDraggingSource)?, began: ((NSPoint) -> Void)?,
      preview: ReorderNativePreview? = nil, end: @escaping (NSDragOperation) -> Void) {
      self.id = id
      self.source = source
      self.began = began
      self.preview = preview
      endHandler = end
    }

    func end(_ operation: NSDragOperation) {
      if operation != .move { closePreview() }
      endHandler(operation)
      closePreview()
    }

    func closePreview() {
      preview?.close()
    }

    func takePreview() -> ReorderNativePreview? {
      defer { preview = nil }
      return preview
    }

    func draggingSession(_ session: NSDraggingSession,
      sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
      Self.operationMask(for: context)
    }

    static func operationMask(for context: NSDraggingContext) -> NSDragOperation {
      context == .withinApplication ? .move : []
    }

    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool {
      source?.ignoreModifierKeys?(for: session) ?? false
    }

    func draggingSession(_ session: NSDraggingSession, willBeginAt point: NSPoint) {
      source?.draggingSession?(session, willBeginAt: point)
      preview?.show(at: pickupPoint ?? point)
      began?(point)
    }

    func draggingSession(_ session: NSDraggingSession, movedTo point: NSPoint) {
      preview?.move(to: point)
      moved?(point)
      source?.draggingSession?(session, movedTo: point)
    }

    func draggingSession(_ session: NSDraggingSession, endedAt point: NSPoint,
      operation: NSDragOperation) {
      source?.draggingSession?(session, endedAt: point, operation: operation)
      end(operation)
    }
  }

  struct HighlighterMarkerShape: Shape {
    func path(in rect: CGRect) -> Path {
      let stemMinX = rect.minX + rect.width * 0.20
      let stemMaxX = rect.minX + rect.width * 0.80
      let stemTop = rect.minY + rect.height * 0.08
      let shoulderY = rect.minY + rect.height * 0.43
      let bodyBottom = rect.minY + rect.height * 0.57
      let bodyInset = rect.width * 0.08

      var path = Path()
      path.move(to: CGPoint(x: stemMinX, y: stemTop))
      path.addLine(to: CGPoint(x: stemMinX, y: shoulderY))
      path.addLine(
        to: CGPoint(x: stemMinX + bodyInset, y: bodyBottom)
      )
      path.addLine(
        to: CGPoint(x: stemMaxX - bodyInset, y: bodyBottom)
      )
      path.addLine(to: CGPoint(x: stemMaxX, y: shoulderY))
      path.addLine(to: CGPoint(x: stemMaxX, y: stemTop))
      path.move(to: CGPoint(x: stemMinX, y: shoulderY))
      path.addLine(to: CGPoint(x: stemMaxX, y: shoulderY))
      return path
    }
  }

  struct HighlighterMarkerNibShape: Shape {
    func path(in rect: CGRect) -> Path {
      let inkMinX = rect.minX + rect.width * 0.34
      let inkMaxX = rect.minX + rect.width * 0.70
      let inkTop = rect.minY + rect.height * 0.63
      let inkBottom = rect.minY + rect.height * 0.96
      let taperY = inkTop + (inkBottom - inkTop) * 0.38
      let lowerMinX = inkMinX + rect.width * 0.05

      var path = Path()
      path.move(to: CGPoint(x: inkMinX, y: inkTop))
      path.addLine(to: CGPoint(x: inkMaxX, y: inkTop))
      path.addLine(to: CGPoint(x: inkMaxX, y: taperY))
      path.addLine(to: CGPoint(x: lowerMinX, y: inkBottom))
      path.addLine(to: CGPoint(x: inkMinX, y: inkBottom))
      path.closeSubpath()
      return path
    }
  }

  struct HighlighterMarkerIcon: View {
    let inkColor: NSColor

    init(backgroundColor: NSColor?, isMixed: Bool) {
      self.inkColor = (!isMixed ? backgroundColor : nil)
        ?? FleckColorHex.nsColor(from: "#FFD600")!
    }

    var body: some View {
      ZStack {
        HighlighterMarkerNibShape()
          .fill(Color(nsColor: inkColor))
          .overlay {
            HighlighterMarkerNibShape()
              .stroke(.primary, lineWidth: 1.1)
          }
        HighlighterMarkerShape()
          .stroke(
            .primary,
            style: StrokeStyle(lineWidth: 1.15, lineCap: .butt, lineJoin: .miter)
          )
      }
        .frame(width: 20, height: 18)
        .frame(width: 28, height: 26)
        .background(.clear, in: RoundedRectangle(cornerRadius: 5))
        .contentShape(RoundedRectangle(cornerRadius: 5))
    }
  }

  private struct ToolbarIconLabel: View {
    @Environment(\.fleckChromeAppearance) private var appearance
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.notesIconSurface) private var surface
    let systemImage: String
    var isActive = false
    var paperGlyph: NotesPaperIcon.Glyph? = nil

    var body: some View {
      let chrome = NotesSolidChrome(theme: theme, appearance: appearance)
      let activeInk = isActive ? chrome.customSelectedIconInk : nil
      Group {
        if let paperGlyph {
          NotesPaperIcon(glyph: paperGlyph, strokeInk: activeInk)
            .accessibilityRepresentation { Image(systemName: systemImage) }
        } else {
          Image(systemName: systemImage)
            .foregroundStyle(isActive ? activeInk ?? theme.color(.textPrimary)
              : NotesPaperIcon.ink(theme: theme, appearance: appearance, surface: surface))
        }
      }
      .frame(width: 28, height: NotesSolidChrome(theme: theme, appearance: appearance).isActive ? 28 : 26)
      .background(
        isActive ? theme.color(.selectionFill) : .clear,
        in: RoundedRectangle(cornerRadius: 5)
      )
      .contentShape(RoundedRectangle(cornerRadius: 5))
    }
  }

  private struct FormattingMenuIconLabel: View {
    @Environment(\.fleckChromeAppearance) private var appearance
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.notesIconSurface) private var surface
    let systemImage: String

    var body: some View {
      let solid = NotesSolidChrome(theme: theme, appearance: appearance).isActive
      HStack(spacing: 3) {
        if solid {
          Image(systemName: systemImage).frame(width: 18, height: 28)
        } else {
          ToolbarIconLabel(systemImage: systemImage)
        }
        Image(systemName: "chevron.down")
          .font(.system(size: 8, weight: .semibold))
          .accessibilityHidden(true)
      }
      .foregroundStyle(NotesPaperIcon.ink(theme: theme, appearance: appearance, surface: surface))
      .padding(.horizontal, solid ? 5 : 0)
      .contentShape(Rectangle())
      .fleckHoverFill(in: RoundedRectangle(cornerRadius: 5), isAllowed: solid, opacity: 0.10)
    }
  }

  struct FormattingOverflowLabel: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckChromeAppearance) private var appearance

    var body: some View {
      NotesPaperIcon(glyph: .overflow)
      .frame(width: 28, height: NotesSolidChrome(theme: theme, appearance: appearance).isActive ? 28 : 26)
      .contentShape(RoundedRectangle(cornerRadius: 5))
    }
  }

#endif
