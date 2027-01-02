#if os(macOS)
  import AppKit
  import SwiftUI
  import FleckCore

  enum AgentPresentation {
    static func visibleNoteIDs(
      in workspace: Workspace,
      activeProfiles: [AgentProfileCapabilities] = []
    ) -> Set<UUID> {
      Set(
        activeProfiles.flatMap {
          AgentCapabilityPolicy.authorizationSnapshot(
            for: $0,
            workspace: workspace
          ).readableNoteIDs
        }
      )
    }

  }

  struct AgentSharingPresentation {
    static let sharedBadgeAccessibilityLabel = "Shared with agents"

    static func isShared(
      noteID: UUID,
      activeProfiles: [AgentProfileCapabilities],
      workspace: Workspace
    ) -> Bool {
      AgentCapabilityPresentation.isShared(
        noteID: noteID,
        activeProfiles: activeProfiles,
        workspace: workspace
      )
    }
  }

  enum AgentActivityClearPresentation {
    static let requiresConfirmation = true
  }

  final class AgentActivityScroller: NSScroller {
    static let visualKnobWidth: CGFloat = 4
    static let visualMinimumKnobLength: CGFloat = 24
    static let visualTrailingInset: CGFloat = 3
    static let visualTrackInset: CGFloat = 3

    private var heldVisualKnobLength: CGFloat?
    private var heldVisualKnobOrigin: (initial: CGFloat, proportional: CGFloat)?
    var knobColor = NSColor.secondaryLabelColor {
      didSet { needsDisplay = true }
    }

    override class var isCompatibleWithOverlayScrollers: Bool { true }

    var visualKnobRect: NSRect {
      visualKnobGeometry.rect
    }

    private var visualKnobGeometry: (rect: NSRect, proportionalY: CGFloat) {
      let width = min(Self.visualKnobWidth, bounds.width)
      let trackInset = min(Self.visualTrackInset, bounds.height / 2)
      let track = bounds.insetBy(dx: 0, dy: trackInset)
      guard width > 0, track.height > 0 else { return (.zero, 0) }

      let proportion = min(max(knobProportion, 0), 1)
      let naturalLength = track.height * proportion
      let length = min(
        track.height,
        heldVisualKnobLength ?? floor(max(Self.visualMinimumKnobLength, naturalLength))
      )
      let position = min(max(CGFloat(doubleValue), 0), 1)
      let travel = track.height - length
      let proportionalY = isFlipped
        ? track.minY + travel * position
        : track.maxY - length - travel * position
      let trailingInset = min(Self.visualTrailingInset, bounds.width - width)
      let x = bounds.maxX - trailingInset - width
      var y = proportionalY

      if let heldOrigin = heldVisualKnobOrigin {
        let translatedY = proportionalY == heldOrigin.proportional
          ? heldOrigin.initial
          : heldOrigin.initial + (proportionalY - heldOrigin.proportional)
        let maximumY = track.maxY - length
        if translatedY.isFinite, track.minY.isFinite, maximumY.isFinite {
          y = min(max(translatedY, track.minY), maximumY)
        }
      } else if heldVisualKnobLength == nil {
        let native = rect(for: .knob)
        let minimumY = max(native.minY, track.minY)
        let maximumY = min(native.maxY - length, track.maxY - length)
        let finiteGeometry = [
          bounds.minX, bounds.minY, bounds.maxX, bounds.maxY, bounds.width, bounds.height,
          track.minY, track.maxY, width, length, knobProportion, CGFloat(doubleValue),
          x, x + width, proportionalY, native.minX, native.minY, native.maxX, native.maxY,
          native.width, native.height, minimumY, maximumY,
        ].allSatisfy { $0.isFinite }
        if finiteGeometry, bounds.width > 0, bounds.height > 0,
          native.width > 0, native.height >= length,
          native.minX <= x, x + width <= native.maxX, minimumY <= maximumY
        {
          let projectedY = min(max(proportionalY, minimumY), maximumY)
          if projectedY != proportionalY {
            y = projectedY
          }
        }
      }

      return (
        NSRect(x: x, y: y, width: width, height: length),
        proportionalY
      )
    }

    override func drawKnob() {
      let rect = visualKnobRect
      guard !rect.isEmpty else { return }
      knobColor.withAlphaComponent(0.7).setFill()
      NSBezierPath(
        roundedRect: rect,
        xRadius: Self.visualKnobWidth / 2,
        yRadius: Self.visualKnobWidth / 2
      ).fill()
    }

    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}

    override func mouseDown(with event: NSEvent) {
      guard testPart(event.locationInWindow) == .knob else {
        super.mouseDown(with: event)
        return
      }

      withHeldVisualKnobGeometry {
        super.mouseDown(with: event)
      }
    }

    func withHeldVisualKnobGeometry(_ body: () -> Void) {
      let initial = visualKnobGeometry
      heldVisualKnobLength = initial.rect.height
      heldVisualKnobOrigin = nil
      if initial.rect.minY.isFinite, initial.proportionalY.isFinite,
        initial.rect.minY != initial.proportionalY
      {
        heldVisualKnobOrigin = (initial.rect.minY, initial.proportionalY)
      }
      defer {
        heldVisualKnobLength = nil
        heldVisualKnobOrigin = nil
        needsDisplay = true
      }
      body()
    }
  }

  struct AgentActivityScrollViewConfigurator: NSViewRepresentable {
    @Environment(\.fleckThemeSnapshot) private var theme

    func makeNSView(context: Context) -> AgentActivityScrollViewConfigurationView {
      let view = AgentActivityScrollViewConfigurationView()
      view.updateKnobColor(theme.nsColor(.textSecondary))
      return view
    }

    func updateNSView(_ view: AgentActivityScrollViewConfigurationView, context: Context) {
      view.updateKnobColor(theme.nsColor(.textSecondary))
    }
  }

  final class AgentActivityScrollViewConfigurationView: NSView {
    private var knobColor = NSColor.secondaryLabelColor

    override func viewDidMoveToSuperview() {
      super.viewDidMoveToSuperview()
      configureScrollView()
    }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      configureScrollView()
    }

    override func layout() {
      super.layout()
      configureScrollView()
    }

    func configureScrollView() {
      guard let scrollView = enclosingScrollView else { return }
      scrollView.drawsBackground = false
      scrollView.hasVerticalScroller = true
      scrollView.autohidesScrollers = true
      scrollView.scrollerStyle = .overlay
      var scrollerInsets = scrollView.scrollerInsets
      scrollerInsets.right = 2
      scrollView.scrollerInsets = scrollerInsets
      if let scroller = scrollView.verticalScroller as? AgentActivityScroller {
        scroller.knobColor = knobColor
      } else {
        let scroller = AgentActivityScroller()
        scroller.knobColor = knobColor
        scrollView.verticalScroller = scroller
        scrollView.reflectScrolledClipView(scrollView.contentView)
      }
    }

    func updateKnobColor(_ color: NSColor) {
      knobColor = color
      configureScrollView()
    }
  }

  struct AgentActivityDiffLine: Equatable {
    enum Kind: Equatable {
      case unchanged
      case removed
      case added
    }

    let kind: Kind
    let text: String

    var marker: String {
      switch kind {
      case .unchanged: " "
      case .removed: "-"
      case .added: "+"
      }
    }

    var accessibilityLabel: String {
      let description =
        switch kind {
        case .unchanged: "Unchanged"
        case .removed: "Removed"
        case .added: "Added"
        }
      return text.isEmpty ? "\(description) empty line" : "\(description): \(text)"
    }
  }

  enum AgentActivityLineDiff {
    private static let maximumLineCount = 400
    private static let maximumUTF8ByteCount = 1024 * 1024

    static func lines(before: String, after: String) -> [AgentActivityDiffLine]? {
      guard before.utf8.count + after.utf8.count <= maximumUTF8ByteCount else {
        return nil
      }
      let beforeLines = splitLines(before)
      let afterLines = splitLines(after)
      guard beforeLines.count + afterLines.count <= maximumLineCount else {
        return nil
      }

      var removals = Set<Int>()
      var insertions = Set<Int>()
      for change in afterLines.difference(from: beforeLines) {
        switch change {
        case .remove(let offset, _, _): removals.insert(offset)
        case .insert(let offset, _, _): insertions.insert(offset)
        }
      }

      var lines: [AgentActivityDiffLine] = []
      var beforeIndex = 0
      var afterIndex = 0
      while beforeIndex < beforeLines.count || afterIndex < afterLines.count {
        if beforeIndex < beforeLines.count, removals.contains(beforeIndex) {
          lines.append(.init(kind: .removed, text: beforeLines[beforeIndex]))
          beforeIndex += 1
        } else if afterIndex < afterLines.count, insertions.contains(afterIndex) {
          lines.append(.init(kind: .added, text: afterLines[afterIndex]))
          afterIndex += 1
        } else if beforeIndex < beforeLines.count, afterIndex < afterLines.count {
          lines.append(.init(kind: .unchanged, text: beforeLines[beforeIndex]))
          beforeIndex += 1
          afterIndex += 1
        } else if beforeIndex < beforeLines.count {
          lines.append(.init(kind: .removed, text: beforeLines[beforeIndex]))
          beforeIndex += 1
        } else {
          lines.append(.init(kind: .added, text: afterLines[afterIndex]))
          afterIndex += 1
        }
      }
      return lines
    }

    private static func splitLines(_ text: String) -> [String] {
      guard !text.isEmpty else { return [] }
      let normalized = text
        .replacingOccurrences(of: "\r\n", with: "\n")
        .replacingOccurrences(of: "\r", with: "\n")
      return normalized.components(separatedBy: "\n")
    }
  }

  struct AgentActivityRowPresentation: Identifiable {
    let record: AgentActivityRecord
    let integrationName: String
    let noteTitle: String
    let operationDescription: String
    let timestamp: Date
    let beforeText: String
    let afterText: String
    let diffLines: [AgentActivityDiffLine]?
    let canUndo: Bool

    var id: UUID { record.changeID }

    init(
      record: AgentActivityRecord,
      activeNote: Note?,
      activeProfileIDs: Set<UUID>
    ) {
      self.record = record
      integrationName = Self.actorName(record.actor)
      noteTitle = record.noteTitle
      operationDescription = Self.operationName(record.operation)
      timestamp = record.createdAt
      beforeText = record.patch.beforeText
      afterText = record.patch.afterText
      diffLines = AgentActivityLineDiff.lines(
        before: record.patch.beforeText,
        after: record.patch.afterText
      )
      canUndo = activeNote.map { AgentUndoEngine.canInvert(record.patch, in: $0.body) } ?? false
    }

    var copiedDetails: String {
      """
      \(integrationName) \(operationDescription.lowercased()) in \(noteTitle)
      \(timestamp.formatted(date: .abbreviated, time: .standard))
      Before: \(beforeText)
      After: \(afterText)
      """
    }

    var timelineOperation: String {
      switch record.operation {
      case .replaceLines:
        let count = diffLines?.count(where: { $0.kind == .removed }) ?? 0
        if count == 1 { return "replaced a line in" }
        return count > 1 ? "replaced \(count) lines in" : "edited"
      case .appendText: return "appended text to"
      case .insertText: return "inserted text into"
      case .addTask: return "added a task to"
      case .renameTask: return "renamed a task in"
      case .setTaskState:
        if let changedTask = diffLines?.first(where: { $0.kind == .added }),
          let task = AgentNoteMutationEngine.tasks(in: changedTask.text).first
        {
          return task.completed ? "checked off a task in" : "unchecked a task in"
        }
        return "updated a task in"
      case .removeTask: return "removed a task from"
      case .undoChange: return "undid a change in"
      }
    }

    static func actorName(_ actor: AgentActivityActor) -> String {
      switch actor {
      case .integration(_, let displayName): displayName
      case .localUser: "Fleck"
      }
    }

    static func operationName(_ operation: AgentActivityOperation) -> String {
      switch operation {
      case .appendText: "Appended text"
      case .insertText: "Inserted text"
      case .replaceLines: "Replaced lines"
      case .addTask: "Added task"
      case .renameTask: "Renamed task"
      case .setTaskState: "Updated task"
      case .removeTask: "Removed task"
      case .undoChange: "Undid change"
      }
    }
  }

  private struct AgentActivityDay: Identifiable {
    let id: Date
    var records: [AgentActivityRecord]

    static func groups(_ records: [AgentActivityRecord], calendar: Calendar) -> [Self] {
      var result: [Self] = []
      var dayInterval: DateInterval?
      for record in records {
        let timestamp = record.createdAt
        if let dayInterval, dayInterval.start <= timestamp, timestamp < dayInterval.end,
           let index = result.indices.last
        {
          result[index].records.append(record)
        } else {
          dayInterval = calendar.dateInterval(of: .day, for: timestamp)
          result.append(Self(id: dayInterval?.start ?? calendar.startOfDay(for: timestamp), records: [record]))
        }
      }
      return result
    }
  }

  struct AgentActivityView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.calendar) private var calendar
    let onOpenNote: (UUID) -> Void
    let onDismiss: () -> Void
    @State private var showsClearConfirmation = false

    var body: some View {
      VStack(alignment: .leading, spacing: 12) {
        HStack {
          Text("Agent Activity").font(.title2.weight(.semibold))
          Spacer()
          Button("Clear Activity", role: .destructive) {
            showsClearConfirmation = true
          }
          .disabled(appState.agentActivity.isEmpty)
          Button("Done", action: onDismiss)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("Close Agent Activity")
        }
        .padding(.horizontal, 18)

        if appState.agentActivity.isEmpty {
          emptyActivity
        } else {
          ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
              ForEach(AgentActivityDay.groups(appState.agentActivity, calendar: calendar)) { day in
                Section {
                  ForEach(day.records, id: \.changeID) { record in
                    AgentActivityEntryView(
                      notesChrome: nil, record: record, onOpenNote: onOpenNote, isTimeline: true
                    )
                  }
                } header: {
                  dayHeading(day.id)
                }
              }
            }
            .background(AgentActivityScrollViewConfigurator())
          }
          .padding(.bottom, 18)
        }
      }
      .padding(.top, 18)
      .task { appState.refreshAgentActivity() }
      .confirmationDialog("Clear Agent Activity?", isPresented: $showsClearConfirmation) {
        Button("Clear Activity", role: .destructive) { appState.clearAgentActivity() }
        Button("Cancel", role: .cancel) {}
      } message: {
        Text(
          "This removes the list of agent changes, so you can't undo them from it anymore. Your notes stay as they are."
        )
      }
    }

    private func dayHeading(_ day: Date) -> some View {
      let title = calendar.isDateInToday(day) ? "Today"
        : calendar.isDateInYesterday(day) ? "Yesterday" : day.formatted(.dateTime.month().day().year())
      return Text(title)
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(theme.color(.caption))
        .accessibilityAddTraits(.isHeader)
        .padding(.horizontal, 18)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    private var emptyActivity: some View {
      VStack(spacing: 6) {
        Image(systemName: "clock.arrow.circlepath")
          .font(.system(size: 18))
          .foregroundStyle(theme.color(.caption))
          .accessibilityHidden(true)
          .padding(.bottom, 4)
        Text("No agent activity yet")
          .font(.system(size: 13, weight: .semibold))
          .accessibilityAddTraits(.isHeader)
        Text("Edits from connected agents show up here, with Undo.")
          .font(.system(size: 12))
          .foregroundStyle(theme.color(.textSecondary))
      }
      .foregroundStyle(theme.color(.textPrimary))
      .multilineTextAlignment(.center)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .padding(.horizontal, 18)
      .padding(.bottom, 18)
    }
  }

  struct AgentActivityInboxView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.fleckThemeSnapshot) private var inheritedTheme
    let chrome: NotesSolidChrome
    let onOpenHistory: () -> Void
    let onOpenNote: (UUID) -> Void
    var onDismiss: (() -> Void)? = nil
    @State private var selectedChangeID: UUID?
    @State private var readIDs: Set<UUID> = []

    private var theme: FleckThemeSnapshot { chrome.readablePopoverTheme(inheritedTheme) }

    private var inboxRecords: [AgentActivityRecord] {
      let noteIDs = Set(appState.workspace.notes.map(\.id))
      return Array(appState.agentActivity.lazy.filter { noteIDs.contains($0.noteID) }.prefix(50))
    }

    var body: some View {
      let records = inboxRecords
      let selectedRecord = records.first { $0.changeID == selectedChangeID }
      let unread = records.filter { !readIDs.contains($0.changeID) }.count
      VStack(alignment: .leading, spacing: 0) {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          if selectedRecord != nil {
            Button {
              selectedChangeID = nil
            } label: {
              Image(systemName: "chevron.left")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(theme.color(.textSecondary))
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back")
          }
          Text("Activity")
            .fleckUIFont(.headline)
            .foregroundStyle(theme.color(.textPrimary))
            .accessibilityAddTraits(.isHeader)
            .accessibilityLabel("Activity Inbox")
          Spacer(minLength: 0)
          if selectedRecord == nil, unread > 0 {
            Text("\(unread) new")
              .fleckUIFont(.caption)
              .monospacedDigit()
              .foregroundStyle(theme.color(.caption))
          }
          if let onDismiss {
            Button("Done", action: onDismiss)
              .keyboardShortcut(.cancelAction)
          }
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .padding(.bottom, 4)

        if let selectedRecord {
          ScrollView {
            AgentActivityEntryView(
              notesChrome: chrome, record: selectedRecord, onOpenNote: onOpenNote
            )
            .padding(.horizontal, 10)
          }
          .frame(height: 230)
          .accessibilityIdentifier("notes-activity-inbox-detail")
          .task(id: selectedRecord.changeID) {
            guard !Task.isCancelled,
              appState.agentActivityStore.markInboxRecordRead(id: selectedRecord.changeID)
            else { return }
            readIDs = appState.agentActivityStore.inboxReadIDs()
          }
        } else if records.isEmpty {
          Text("Changes made by connected apps show up here.")
            .fleckUIFont(.callout)
            .foregroundStyle(theme.color(.textSecondary))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 12)
        } else {
          ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
              ForEach(records, id: \.changeID) { record in
                inboxRow(record)
              }
            }
          }
          .frame(maxHeight: 240)
          .fixedSize(horizontal: false, vertical: records.count <= 4)
        }

        Button(action: onOpenHistory) {
          Text("View all activity")
            .fleckUIFont(.caption, weight: .medium)
            .foregroundStyle(theme.color(.textSecondary))
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fleckHoverFill(in: RoundedRectangle(cornerRadius: 8))
        .accessibilityLabel("Open Agent Activity")
      }
      .padding(6)
      .frame(width: 340)
      .background(chrome.needsCustomPopoverInk ? chrome.popoverSurface : chrome.paint?.inboxSurface ?? chrome.dialogSurface)
      .overlay {
        if let outline = chrome.custom(.border) ?? chrome.paint?.inboxOutline {
          RoundedRectangle(cornerRadius: 10)
            .strokeBorder(outline)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
      }
      .environment(\.fleckThemeSnapshot, theme)
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("notes-activity-inbox")
      .task {
        appState.refreshAgentActivity()
        readIDs = appState.agentActivityStore.inboxReadIDs()
      }
      .onChange(of: selectedRecord?.changeID) { _, changeID in
        if changeID == nil { selectedChangeID = nil }
      }
    }

    private func inboxRow(_ record: AgentActivityRecord) -> some View {
      let isRead = readIDs.contains(record.changeID)
      let actor = AgentActivityRowPresentation.actorName(record.actor)
      let operation = AgentActivityRowPresentation.operationName(record.operation)
      return Button {
        selectedChangeID = record.changeID
      } label: {
        HStack(spacing: 10) {
          Circle()
            .fill(isRead ? .clear : theme.color(.textPrimary))
            .frame(width: 6, height: 6)
            .accessibilityHidden(true)
          VStack(alignment: .leading, spacing: 2) {
            Text(record.noteTitle)
              .fleckUIFont(.callout, weight: isRead ? .medium : .semibold)
              .foregroundStyle(theme.color(.textPrimary))
              .lineLimit(1)
            Text("\(actor) · \(operation)")
              .fleckUIFont(.caption)
              .foregroundStyle(theme.color(.textSecondary))
              .lineLimit(1)
          }
          Spacer(minLength: 4)
          Text(AgentActivityTime.short(record.createdAt))
            .fleckUIFont(.caption)
            .monospacedDigit()
            .foregroundStyle(theme.color(.caption))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .fleckHoverFill(in: RoundedRectangle(cornerRadius: 8))
      .accessibilityIdentifier("notes-activity-inbox-row-\(record.changeID.uuidString)")
      .accessibilityValue(isRead ? "Read" : "Unread")
    }
  }

  enum AgentActivityTime {
    static func short(_ date: Date, now: Date = .now) -> String {
      let seconds = max(0, now.timeIntervalSince(date))
      if seconds < 60 { return "now" }
      if seconds < 3_600 { return "\(Int(seconds / 60))m" }
      if seconds < 86_400 { return "\(Int(seconds / 3_600))h" }
      if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
      return date.formatted(.dateTime.month(.abbreviated).day())
    }
  }

  struct AgentActivityEntryView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.fleckThemeSnapshot) private var theme
    @FocusState private var copyFocused: Bool
    let notesChrome: NotesSolidChrome?
    let record: AgentActivityRecord
    let onOpenNote: (UUID) -> Void
    var isTimeline = false

    var body: some View {
      let activeNote = appState.workspace.notes.first { $0.id == record.noteID }
      let row = AgentActivityRowPresentation(
        record: record,
        activeNote: activeNote,
        activeProfileIDs: []
      )
      activityRow(row, noteExists: activeNote != nil)
    }

    private func activityRow(_ row: AgentActivityRowPresentation, noteExists: Bool) -> some View {
      VStack(alignment: .leading, spacing: isTimeline ? 8 : 10) {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          if isTimeline {
            Text("\(Text(row.integrationName).fontWeight(.semibold).foregroundColor(theme.color(.textPrimary))) \(row.timelineOperation) \(Text(row.noteTitle).fontWeight(.medium).foregroundColor(theme.color(.textPrimary)))")
              .font(.system(size: 13))
              .foregroundStyle(theme.color(.textSecondary))
              .lineLimit(2)
          } else {
            Text(row.noteTitle)
              .fleckUIFont(.callout, weight: .semibold)
              .foregroundStyle(theme.color(.textPrimary))
              .lineLimit(1)
            Text("\(row.integrationName) · \(row.operationDescription)")
              .fleckUIFont(.caption)
              .foregroundStyle(theme.color(.textSecondary))
              .lineLimit(1)
          }
          Spacer(minLength: 8)
          Text(isTimeline ? timelineTime(row.timestamp) : AgentActivityTime.short(row.timestamp))
            .font(.system(size: 11))
            .monospacedDigit()
            .foregroundStyle(theme.color(.caption))
            .lineLimit(1)
            .fixedSize()
        }
        if let lines = row.diffLines {
          diff(lines)
        } else {
          VStack(alignment: .leading, spacing: 8) {
            patch("Before", row.beforeText)
            patch("After", row.afterText)
            Text("This change is too large to display as a line diff.")
              .fleckUIFont(.caption2)
              .foregroundStyle(theme.color(.caption))
          }
          .padding(10)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(diffSurface, in: RoundedRectangle(cornerRadius: 8))
        }
        HStack(spacing: isTimeline ? 16 : 14) {
          quietButton("Open note", label: "Open Note") { onOpenNote(row.record.noteID) }
            .disabled(!noteExists)
          if !isTimeline {
            quietButton("Copy", label: "Copy Details") { copyDetails(row) }
            Spacer()
          }
          if isTimeline && !row.canUndo {
            Text(noteExists
              ? "Undo unavailable · the note changed again here"
              : "Undo unavailable · the note is no longer available")
              .font(.system(size: 11))
              .foregroundStyle(theme.color(.caption))
          } else {
            quietButton("Undo", label: "Undo") {
              Task { await appState.undoAgentChange(row.record) }
            }
            .disabled(!row.canUndo)
          }
          if isTimeline {
            Spacer(minLength: 0)
            Button {
              copyDetails(row)
            } label: {
              Text("Copy details")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.color(.textSecondary))
                .opacity(copyFocused ? 1 : 0)
            }
            .buttonStyle(.plain)
            .focused($copyFocused)
            .fleckNeutralControlOutline(isFocused: copyFocused, cornerRadius: 4)
            .allowsHitTesting(copyFocused)
            .accessibilityLabel("Copy Details")
          }
        }
      }
      .padding(.horizontal, isTimeline ? 18 : 0)
      .padding(.top, isTimeline ? 10 : 14)
      .padding(.bottom, 14)
      .modifier(AgentActivityTimelineActions(enabled: isTimeline) { copyDetails(row) })
      .overlay(alignment: .bottom) {
        if isTimeline {
          Rectangle().fill(notesChrome?.dialogSeparator ?? theme.color(.border))
            .frame(height: 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
      }
    }

    private func timelineTime(_ date: Date) -> String {
      let minutes = max(0, Int(Date.now.timeIntervalSince(date) / 60))
      if minutes < 1 { return "Just now" }
      if minutes < 60 { return "\(minutes) min ago" }
      return date.formatted(date: .omitted, time: .shortened)
    }

    private func copyDetails(_ row: AgentActivityRowPresentation) {
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(row.copiedDetails, forType: .string)
    }

    private var diffSurface: Color {
      theme.color(.textPrimary).opacity(theme.increasedContrast ? 0.1 : 0.045)
    }

    private func quietButton(
      _ title: String, label: String, action: @escaping () -> Void
    ) -> some View {
      Button(action: action) {
        Text(title)
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(theme.color(.textSecondary))
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(label)
    }

    private func diff(_ lines: [AgentActivityDiffLine]) -> some View {
      Group {
        if lines.isEmpty {
          Text("—")
            .font(.system(.caption, design: .monospaced))
            .foregroundStyle(theme.color(.caption))
        } else {
          VStack(alignment: .leading, spacing: 0) {
            ForEach(lines.indices, id: \.self) { index in
              diffLine(lines[index])
            }
          }
          .padding(.vertical, isTimeline ? 3 : 6)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(isTimeline ? Color.clear : diffSurface)
          .clipShape(RoundedRectangle(cornerRadius: isTimeline ? 6 : 8))
          .overlay {
            if isTimeline {
              RoundedRectangle(cornerRadius: 6)
                .strokeBorder(notesChrome?.dialogSeparator ?? theme.color(.border))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
          }
          .textSelection(.enabled)
        }
      }
      .accessibilityLabel("Changes")
    }

    private func diffLine(_ line: AgentActivityDiffLine) -> some View {
      HStack(alignment: .top, spacing: 6) {
        Text(line.marker)
          .font(.system(.caption, design: .monospaced).weight(.semibold))
          .frame(width: 10, alignment: .center)
        Text(line.text.isEmpty ? " " : line.text)
          .font(isTimeline ? .system(size: 12) : .system(.caption, design: .monospaced))
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      .foregroundStyle(diffColor(line.kind))
      .padding(.horizontal, 10)
      .padding(.vertical, isTimeline ? 3 : 1)
      .background(diffBackground(line.kind))
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(line.accessibilityLabel)
    }

    private func diffColor(_ kind: AgentActivityDiffLine.Kind) -> Color {
      switch kind {
      case .unchanged: theme.color(.textSecondary)
      case .removed: theme.color(.error)
      case .added: theme.color(.success)
      }
    }

    private func diffBackground(_ kind: AgentActivityDiffLine.Kind) -> Color {
      let opacity = theme.increasedContrast ? 0.20 : isTimeline ? 0.09 : 0.10
      return switch kind {
      case .unchanged: .clear
      case .removed: theme.color(.error).opacity(opacity)
      case .added: theme.color(.success).opacity(opacity)
      }
    }

    private func patch(_ label: String, _ text: String) -> some View {
      VStack(alignment: .leading, spacing: 2) {
        Text(label)
          .font(.caption.weight(.medium))
          .foregroundStyle(theme.color(.caption))
        Text(text.isEmpty ? "—" : text)
          .font(.system(.caption, design: .monospaced))
          .textSelection(.enabled)
      }
    }
  }

  private struct AgentActivityTimelineActions: ViewModifier {
    let enabled: Bool
    let copy: () -> Void

    func body(content: Content) -> some View {
      if enabled {
        content
          .contextMenu { Button("Copy Details", action: copy) }
      } else {
        content
      }
    }
  }
#endif
