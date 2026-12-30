#if os(macOS)
  import AppKit
  import FleckCore
  import SwiftUI

  private struct ModelsAccessibilityProbe: NSViewRepresentable {
    let identifier: String

    func makeNSView(context: Context) -> NSView {
      let view = NSView()
      view.setAccessibilityElement(false)
      view.setAccessibilityIdentifier(identifier)
      return view
    }

    func updateNSView(_ view: NSView, context: Context) {
      view.setAccessibilityIdentifier(identifier)
    }
  }

  private extension NSTextField {
    var isModelsSearchField: Bool {
      (placeholderString ?? placeholderAttributedString?.string) == "Search models"
    }
  }

  private struct ModelsMonitoredEvent: @unchecked Sendable {
    let event: NSEvent
  }

  @MainActor
  private struct ModelsSearchFocusResigner: NSViewRepresentable {
    let isFocused: Bool
    let hasDetails: Bool
    let isModalPresented: Bool
    let onFocusLoss: () -> Void
    let onCloseDetails: () -> Void

    func makeCoordinator() -> Coordinator {
      Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
      let view = NSView()
      view.setAccessibilityElement(false)
      return view
    }

    func updateNSView(_ view: NSView, context: Context) {
      context.coordinator.update(
        view,
        isFocused: isFocused,
        hasDetails: hasDetails,
        isModalPresented: isModalPresented,
        onFocusLoss: onFocusLoss,
        onCloseDetails: onCloseDetails
      )
    }

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
      coordinator.stopMonitoring()
    }

    @MainActor
    final class Coordinator {
      private weak var window: NSWindow?
      private var eventMonitor: Any?
      private var isFocused = false
      private var hasDetails = false
      private var isModalPresented = false
      private var onFocusLoss: () -> Void = {}
      private var onCloseDetails: () -> Void = {}

      func update(
        _ view: NSView,
        isFocused: Bool,
        hasDetails: Bool,
        isModalPresented: Bool,
        onFocusLoss: @escaping () -> Void,
        onCloseDetails: @escaping () -> Void
      ) {
        self.onFocusLoss = onFocusLoss
        self.onCloseDetails = onCloseDetails

        if window !== view.window {
          stopMonitoring()
          window = view.window
        }

        let didLoseFocus = self.isFocused && !isFocused
        self.isFocused = isFocused
        self.hasDetails = hasDetails
        self.isModalPresented = isModalPresented
        if didLoseFocus {
          resignSearchField(in: view.window)
        }

        guard isFocused || (hasDetails && !isModalPresented), window != nil else {
          stopMonitoring()
          return
        }

        guard eventMonitor == nil else { return }
        eventMonitor = NSEvent.addLocalMonitorForEvents(
          matching: [.leftMouseDown, .keyDown]
        ) { [weak self] event in
          guard let self else { return event }
          let monitoredEvent = ModelsMonitoredEvent(event: event)
          let shouldConsume = MainActor.assumeIsolated { self.handle(monitoredEvent.event) }
          return shouldConsume ? nil : event
        }
      }

      func stopMonitoring() {
        if let eventMonitor {
          NSEvent.removeMonitor(eventMonitor)
          self.eventMonitor = nil
        }
      }

      private func handle(_ event: NSEvent) -> Bool {
        guard let window, event.window === window else { return false }

        if event.type == .keyDown, event.keyCode == 53, !isModalPresented {
          if let editor = window.firstResponder as? NSTextView, editor.isFieldEditor {
            guard let field = activeTextField(in: window),
              field.isModelsSearchField
            else {
              return false
            }
            onFocusLoss()
            isFocused = false
            resignSearchField(in: window)
            if !hasDetails { stopMonitoring() }
            return true
          }
          if hasDetails {
            onCloseDetails()
            hasDetails = false
            stopMonitoring()
            return true
          }
          return false
        }

        guard event.type == .leftMouseDown,
          let field = activeTextField(in: window),
          field.isModelsSearchField,
          !field.convert(field.bounds, to: nil).contains(event.locationInWindow)
        else {
          return false
        }

        onFocusLoss()
        isFocused = false
        if !hasDetails { stopMonitoring() }
        Task { @MainActor [weak self, weak window] in
          await Task.yield()
          guard let self, let window,
            self.activeTextField(in: window) === field
          else {
            return
          }
          self.resignSearchField(in: window)
        }
        return false
      }

      private func resignSearchField(in window: NSWindow?) {
        guard let window,
          let field = activeTextField(in: window),
          field.isModelsSearchField
        else {
          return
        }
        window.makeFirstResponder(nil)
      }

      private func activeTextField(in window: NSWindow) -> NSTextField? {
        guard let editor = window.firstResponder as? NSTextView,
          editor.isFieldEditor,
          let field = editor.delegate as? NSTextField,
          field.currentEditor() === editor
        else {
          return nil
        }
        return field
      }
    }
  }

  @MainActor
  struct ModelsBrowserView: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FleckReduceMotion private var reduceMotion
    @ObservedObject private var speechViewModel: AdmittedModelSettingsViewModel
    @ObservedObject private var cleanupViewModel: AdmittedModelSettingsViewModel
    private let includesCleanupModels: Bool
    @Binding private var pinnedModelKeys: Set<String>
    private let contentWidth: CGFloat
    @SceneStorage("models.search") private var storedSearchQuery = ""
    @SceneStorage("models.provider") private var providerFilter = "all"
    @SceneStorage("models.type") private var modelTypeFilter = ModelLibraryTypeFilter.all.rawValue
    @SceneStorage("models.selectedID") private var sceneSelectedModelID: String?
    private let selectedModelIDOverride: Binding<String?>?
    @SceneStorage("models.visibleID") private var visibleModelID: String?
    @FocusState private var focusedModelID: String?
    @FocusState private var searchIsFocused: Bool
    @State private var hoveredModelID: String?
    @State private var pendingRemoval: ModelLibraryEntry?
    @State private var pendingInstallReview: PendingModelInstallReview?
    @State private var filingModels: [BundledFilingModel] = []
    private let filingModelsDirectory: URL?
    private static let creditsID = "credits"
    private let searchQueryOverride: Binding<String>?
    private let typeFilterOverride: Binding<ModelLibraryTypeFilter>?

    init(
      speechViewModel: AdmittedModelSettingsViewModel,
      cleanupViewModel: AdmittedModelSettingsViewModel? = nil,
      pinnedModelKeys: Binding<Set<String>>,
      contentWidth: CGFloat = .infinity,
      selectedModelID: Binding<String?>? = nil,
      searchQuery: Binding<String>? = nil,
      typeFilter: Binding<ModelLibraryTypeFilter>? = nil,
      filingModelsDirectory: URL? = nil
    ) {
      self.filingModelsDirectory = filingModelsDirectory
      _speechViewModel = ObservedObject(wrappedValue: speechViewModel)
      _cleanupViewModel = ObservedObject(wrappedValue: cleanupViewModel ?? speechViewModel)
      includesCleanupModels = cleanupViewModel != nil
      _pinnedModelKeys = pinnedModelKeys
      self.contentWidth = contentWidth
      selectedModelIDOverride = selectedModelID
      searchQueryOverride = searchQuery
      typeFilterOverride = typeFilter
    }

    private var searchQuery: String {
      get { searchQueryOverride?.wrappedValue ?? storedSearchQuery }
      nonmutating set {
        if let searchQueryOverride {
          searchQueryOverride.wrappedValue = newValue
        } else {
          storedSearchQuery = newValue
        }
      }
    }

    private var searchQueryBinding: Binding<String> {
      searchQueryOverride ?? $storedSearchQuery
    }

    private var modelTypeFilterBinding: Binding<ModelLibraryTypeFilter> {
      Binding(
        get: {
          let type = typeFilterOverride?.wrappedValue
            ?? ModelLibraryTypeFilter(rawValue: modelTypeFilter)
            ?? .all
          return type
        },
        set: { value in
          if let typeFilterOverride {
            typeFilterOverride.wrappedValue = value
          } else {
            modelTypeFilter = value.rawValue
          }
        }
      )
    }

    private func providerBinding(_ providers: [ModelLibraryProvider]) -> Binding<String> {
      Binding(
        get: { providers.contains { $0.rawValue == providerFilter } ? providerFilter : "all" },
        set: { providerFilter = $0 }
      )
    }

    private var selectedModelID: String? {
      if let selectedModelIDOverride {
        return selectedModelIDOverride.wrappedValue
      }
      return sceneSelectedModelID
    }

    private func setSelectedModelID(_ modelID: String?) {
      if let selectedModelIDOverride {
        selectedModelIDOverride.wrappedValue = modelID
      } else {
        sceneSelectedModelID = modelID
      }
    }

    private var unavailableDetails: [String] {
      (includesCleanupModels
        ? [speechViewModel.presentation, cleanupViewModel.presentation]
        : [speechViewModel.presentation])
        .filter { $0.descriptor == nil && $0.showsDetail }
        .map(\.detail)
    }

    private var removalDialogIsPresented: Binding<Bool> {
      Binding(
        get: { pendingRemoval != nil },
        set: { if !$0 { pendingRemoval = nil } }
      )
    }

    private var removalDialogTitle: String {
      pendingRemoval.map { "Remove \($0.title)?" } ?? "Remove model?"
    }

    var body: some View {
      let admitted = ModelLibraryCatalog.entries(
        speechViewModel: speechViewModel,
        cleanupViewModel: includesCleanupModels ? cleanupViewModel : nil
      )
      let items = admitted.map(ModelLibraryItem.admitted) + filingModels.map(ModelLibraryItem.filing)
      let providers = ModelLibraryCatalog.providers(in: items)
      let filtered = ModelLibraryCatalog.filtered(
        items,
        searchQuery: searchQuery,
        provider: providerBinding(providers).wrappedValue,
        type: modelTypeFilterBinding.wrappedValue,
        pins: pinnedModelKeys,
        ascending: true
      )
      let grouped = [ModelLibraryTypeFilter.voice, .cleanup, .filing].flatMap { category in
        filtered.filter { $0.category == category }
      }
      let visibleItems = grouped.filter { pinnedModelKeys.contains($0.id) }
        + grouped.filter { !pinnedModelKeys.contains($0.id) }
      let selectedItem = selectedModelID.flatMap { id in visibleItems.first { $0.id == id } }
      let showsCredits = selectedModelID == Self.creditsID
      return Group {
        if showsCredits {
          ModelCreditsPage(items: items, contentWidth: contentWidth, onBack: closeDetails)
        } else if let selectedItem {
          detailView(selectedItem)
        } else {
          VStack(alignment: .leading, spacing: 18) {
            header
            filters(providers: providers)
            content(hasEntries: !items.isEmpty, visibleItems: visibleItems)
          }
          .frame(maxWidth: contentWidth)
          .padding(.horizontal, SettingsPaperStyle.paneInset)
        }
      }
      .padding(.bottom, 20)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
      .background(
        ModelsSearchFocusResigner(
          isFocused: searchIsFocused,
          hasDetails: selectedItem != nil || showsCredits,
          isModalPresented: pendingRemoval != nil || pendingInstallReview != nil,
          onFocusLoss: { searchIsFocused = false },
          onCloseDetails: closeDetails
        )
      )
      .background(ModelsAccessibilityProbe(identifier: "models-browser"))
      .accessibilityIdentifier("models-browser")
      .onChange(of: items.map(\.id)) { _, availableIDs in
        guard let selectedModelID, selectedModelID != Self.creditsID,
          !availableIDs.contains(selectedModelID)
        else { return }
        setSelectedModelID(nil)
        focusedModelID = nil
      }
      .onChange(of: visibleItems.map(\.id)) { _, matchingIDs in
        guard let selectedModelID, selectedModelID != Self.creditsID,
          !matchingIDs.contains(selectedModelID)
        else { return }
        setSelectedModelID(nil)
      }
      .onReceive(NotificationCenter.default.publisher(for: .fleckFilingModelsChanged)) { _ in
        filingModels = BundledFilingModel.models(in: filingModelsDirectory)
      }
      .task {
        filingModels = BundledFilingModel.models(in: filingModelsDirectory)
        if !includesCleanupModels {
          if modelTypeFilter == ModelLibraryTypeFilter.cleanup.rawValue {
            modelTypeFilter = ModelLibraryTypeFilter.all.rawValue
          }
          if providerFilter == ModelLibraryProvider.google.rawValue { providerFilter = "all" }
          if selectedModelID?.hasPrefix("cleanup:") == true { setSelectedModelID(nil) }
          if visibleModelID?.hasPrefix("cleanup:") == true { visibleModelID = nil }
          let search = storedSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
          if search == "gemma" || search.hasPrefix("gemma ")
            || ["google", "mlx-community", "cleanup", "text cleanup", "cleanup model"].contains(search) {
            storedSearchQuery = ""
          }
        }
        await speechViewModel.refresh()
        if includesCleanupModels { await cleanupViewModel.refresh() }
      }
      .confirmationDialog(
        removalDialogTitle,
        isPresented: removalDialogIsPresented,
        titleVisibility: .visible
      ) {
        if let pendingRemoval {
          Button("Remove Model", role: .destructive) {
            pendingRemoval.viewModel.perform(.remove)
            self.pendingRemoval = nil
          }
          .accessibilityIdentifier("models-confirm-removal")
        }
        Button("Cancel", role: .cancel) { pendingRemoval = nil }
      } message: {
        if let pendingRemoval {
          Text(
            "Fleck will remove \(pendingRemoval.descriptor.filingCompanion == nil ? "this model" : "this model and the two filing models") from this Mac and return to \(pendingRemoval.fallbackName). Pinning and viewing a model never change which engine is used."
          )
        }
      }
      .sheet(item: $pendingInstallReview) { review in
        ModelInstallReviewSheet(
          entry: review.entry,
          action: review.action,
          requiresTermsAcceptance: review.requiresTermsAcceptance
        ) {
          review.entry.viewModel.perform(review.action)
        }
      }
    }

    private var header: some View {
      let paint = ModelsPaint(theme: theme)
      return SettingsPageHeader(
        section: .models,
        title: "Models",
        description: "Models run on this Mac. If you remove one, Fleck uses what’s built in instead.",
        searchRequest: nil,
        titleColor: paint.title,
        descriptionColor: paint.secondary
      )
    }

    private var searchField: some View {
      let paint = ModelsPaint(theme: theme)
      let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
      return HStack(spacing: 7) {
        Image(systemName: "magnifyingglass")
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(paint.searchIcon)
          .frame(width: 13)
          .accessibilityHidden(true)

        TextField(
          "Search models", text: searchQueryBinding,
          prompt: Text("Search models").foregroundStyle(paint.placeholder)
        )
          .textFieldStyle(.plain)
          .foregroundStyle(paint.title)
          .focused($searchIsFocused)
          .accessibilityLabel("Search models")
          .accessibilityValue(searchQuery.isEmpty ? "No search" : searchQuery)
          .accessibilityHint("Filters the available optional models.")
          .accessibilityIdentifier("models-search-field")
      }
      .font(.system(size: 12))
      .frame(maxWidth: .infinity)
      .padding(.horizontal, 10)
      .frame(minHeight: 28, maxHeight: 28)
      .background(paint.card, in: shape)
      .overlay { shape.strokeBorder(paint.cardEdge, lineWidth: 1) }
      .fleckNeutralControlOutline(isFocused: searchIsFocused, cornerRadius: 6)
      .accessibilityElement(children: .contain)
    }

    private func filters(providers: [ModelLibraryProvider]) -> some View {
      HStack(spacing: 8) {
        searchField
        SettingsPaperSegmentPicker(
          title: "Model type",
          selection: modelTypeFilterBinding,
          options: ModelLibraryTypeFilter.allCases.map {
            let width: CGFloat = switch $0 {
            case .all: 54
            case .voice: 68
            case .cleanup: 62
            case .filing: 56
            }
            return ($0, $0.rawValue, width)
          },
          raisesSelection: true
        )
        .fixedSize()
        .accessibilityIdentifier("models-type-filter")

        ModelsProviderSelector(
          selection: providerBinding(providers),
          options: [("all", "All providers")] + providers.map { ($0.rawValue, $0.rawValue) }
        )
        .fixedSize()
        .accessibilityIdentifier("models-provider-filter")
      }
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("models-filters")
    }

    @ViewBuilder
    private func content(hasEntries: Bool, visibleItems: [ModelLibraryItem]) -> some View {
      if !hasEntries {
        emptyState(unavailableDetails)
      } else {
        VStack(alignment: .leading, spacing: 12) {
          if !unavailableDetails.isEmpty {
            unavailableDetailsView(unavailableDetails, centered: false)
          }
          if visibleItems.isEmpty {
            noMatchesState
              .transition(filterTransition)
          } else {
            modelList(visibleItems)
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(
          reduceMotion ? nil : .easeInOut(duration: AppMotion.surfaceDuration),
          value: [modelTypeFilterBinding.wrappedValue.rawValue, providerFilter]
        )
      }
    }

    private var filterTransition: AnyTransition {
      reduceMotion ? .identity : .asymmetric(
        insertion: .opacity.combined(with: .offset(y: 6))
          .animation(.easeOut(duration: AppMotion.revealDuration).delay(0.06)),
        removal: .opacity.animation(.easeOut(duration: AppMotion.pressDuration))
      )
    }

    private func emptyState(_ unavailableDetails: [String]) -> some View {
      ScrollView {
        VStack(spacing: 12) {
          Image(systemName: "waveform")
            .font(.system(size: 28))
            .foregroundStyle(theme.color(.textSecondary))
            .accessibilityHidden(true)
          Text(
            "No optional local models are available in this build. Dictation still uses its built-in local paths."
          )
          .font(.headline)
          .multilineTextAlignment(.center)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("models-empty-state")
          if !unavailableDetails.isEmpty {
            unavailableDetailsView(unavailableDetails, centered: true)
          }
        }
        .frame(maxWidth: 560)
        .padding(28)
        .frame(maxWidth: .infinity, minHeight: 260)
      }
    }

    private func unavailableDetailsView(_ unavailableDetails: [String], centered: Bool) -> some View {
      VStack(alignment: centered ? .center : .leading, spacing: 6) {
        ForEach(Array(unavailableDetails.enumerated()), id: \.offset) { index, detail in
          Text(detail)
            .font(.callout)
            .foregroundStyle(theme.color(.textSecondary))
            .multilineTextAlignment(centered ? .center : .leading)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("models-unavailable-role-detail-\(index)")
        }
      }
      .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
      .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var noMatchesState: some View {
      if !includesCleanupModels && modelTypeFilterBinding.wrappedValue == .cleanup
        && searchQuery.isEmpty
      {
        SettingsInlineEmptyState(
          symbol: "checkmark.circle",
          title: "Cleanup is built in",
          detail: "Fleck tidies your dictation with its own rules. There’s no model to download."
        )
        .accessibilityIdentifier("models-empty-cleanup")
      } else {
        SettingsEmptyState(
          art: .symbol("magnifyingglass"),
          title: "No models match",
          detail: noMatchesDetail,
          actionTitle: "Clear filters",
          actionID: "models-clear-filters",
          action: clearFilters
        )
        .padding(.vertical, 56)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("models-empty-filter-results")
      }
    }

    private var noMatchesDetail: String {
      let scope = [
        modelTypeFilterBinding.wrappedValue != .all
          ? "in \(modelTypeFilterBinding.wrappedValue.rawValue)" : nil,
        providerFilter != "all" ? "from \(providerFilter)" : nil,
      ].compactMap { $0 }
      let qualifier = scope.isEmpty ? "" : " " + scope.joined(separator: " ")
      let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
      return query.isEmpty ? "No models\(qualifier)." : "Nothing for “\(query)”\(qualifier)."
    }

    private func modelList(_ items: [ModelLibraryItem]) -> some View {
      ScrollViewReader { proxy in
        ScrollView {
          VStack(alignment: .leading, spacing: 18) {
            VStack(spacing: 9) {
              ForEach(items) { item in
                modelRow(item)
                  .id(item.id)
                  .transition(filterTransition)
              }
            }
            .scrollTargetLayout()
            creditsLink
          }
        }
        .scrollPosition(id: $visibleModelID, anchor: .top)
        .onMoveCommand { direction in
          moveRowFocus(direction, in: items, proxy: proxy)
        }
        .accessibilityIdentifier("models-table")
      }
    }

    private var creditsLink: some View {
      let paint = ModelsPaint(theme: theme)
      return Button {
        setSelectedModelID(Self.creditsID)
      } label: {
        HStack(spacing: 3) {
          Text("Credits and licenses")
            .font(.system(size: 11, weight: .medium))
          Image(systemName: "chevron.right")
            .font(.system(size: 8, weight: .semibold))
            .frame(width: 10)
            .accessibilityHidden(true)
        }
        .foregroundStyle(paint.link)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .frame(maxWidth: .infinity, alignment: .trailing)
      .padding(.top, 2)
      .accessibilityIdentifier("models-credits-link")
    }

    private func modelRow(_ item: ModelLibraryItem) -> some View {
      let paint = ModelsPaint(theme: theme)
      let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
      let status = status(item, inDetail: false)
      let isPinned = pinnedModelKeys.contains(item.id)
      let togglePin = {
        if isPinned {
          pinnedModelKeys.remove(item.id)
        } else {
          pinnedModelKeys.insert(item.id)
        }
      }
      return Button {
        openDetails(item.id)
      } label: {
        HStack(alignment: .center, spacing: 12) {
          ModelProviderLogoTile(provider: item.provider, size: 36)
          VStack(alignment: .leading, spacing: 3) {
            Text(item.title)
              .font(.system(size: 13, weight: .semibold))
              .foregroundStyle(paint.title)
              .frame(minHeight: 18)
            Text(item.cardMetadata)
              .font(.system(size: 12))
              .foregroundStyle(paint.meta)
              .frame(minHeight: 16)
          }
          .lineLimit(1)
          .frame(maxWidth: .infinity, alignment: .leading)
          ModelStatusView(status: status, title: item.title)
            .frame(minWidth: 92, alignment: .trailing)
          Image(systemName: "chevron.right")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(paint.chevron)
            .frame(width: 12)
            .accessibilityHidden(true)
        }
        .padding(.leading, 17)
        .padding(.trailing, 15)
        .padding(.vertical, 15)
        .background(hoveredModelID == item.id ? paint.cardHover : paint.card, in: shape)
        .overlay { shape.strokeBorder(paint.cardEdge, lineWidth: 1) }
        .contentShape(shape)
      }
      .buttonStyle(.plain)
      .focused($focusedModelID, equals: item.id)
      .focusEffectDisabled()
      .overlay(rowFocusRing(item.id).allowsHitTesting(false))
      .onHover { updateHover(item.id, inside: $0) }
      .contextMenu {
        Button(isPinned ? "Unpin" : "Pin to Top", action: togglePin)
      }
      .accessibilityAction(named: isPinned ? "Unpin" : "Pin to Top", togglePin)
      .accessibilityLabel(item.title)
      .accessibilityValue(rowAccessibilityValue(item, status: status))
      .accessibilityHint("Opens model details. This does not change which model Fleck uses.")
      .accessibilityIdentifier("models-row-\(item.id)")
    }

    private func status(_ item: ModelLibraryItem, inDetail: Bool) -> ModelStatus {
      let ready = ModelStatus(text: inDetail ? "Ready · In use" : "Ready", dot: .ready)
      guard case .admitted(let entry) = item else { return ready }
      let presentation = entry.presentation
      let downloadBytes = entry.descriptor.presentedDownloadBytes
      switch presentation.phase {
      case .installed:
        return ready
      case .downloading(let receivedBytes, let totalBytes) where totalBytes > 0:
        return ModelStatus(
          text: "\(ModelLibraryFormatting.wholeMegabytes(receivedBytes, unit: false)) of \(ModelLibraryFormatting.wholeMegabytes(totalBytes))",
          progress: presentation.progress
        )
      case .cancelled, .notInstalled:
        guard let paused = entry.viewModel.pausedBytes, downloadBytes > 0 else { break }
        return ModelStatus(
          text: "Paused at \(ModelLibraryFormatting.wholeMegabytes(paused))",
          progress: Double(paused) / Double(downloadBytes),
          isPaused: true
        )
      case .builtIn:
        break
      case .updateAvailable:
        return ModelStatus(text: "Update available", dot: .warning)
      case .repairRequired:
        return ModelStatus(text: "Needs repair", dot: .warning)
      case .failed(let message):
        guard message.hasPrefix(AdmittedModelSettingsPresentation.insufficientSpacePrefix) else {
          return ModelStatus(text: "Action failed", dot: .failure)
        }
        let needed = ModelLibraryFormatting.downloadSize(entry.descriptor.requiredCapacityBytes)
        return ModelStatus(text: "Needs \(needed) free", dot: .warning)
      case .unsupported(let summary, _):
        return ModelStatus(text: summary, dot: .warning)
      case .downloading, .verifying, .installing, .ready, .starting, .calibrating, .removing:
        return ModelStatus(text: presentation.compactStatus)
      }
      return ModelStatus(text: "Not installed", dot: .idle)
    }

    @ViewBuilder
    private func actionButton(_ entry: ModelLibraryEntry, isPaused: Bool) -> some View {
      if let action = entry.presentation.primaryAction {
        Button(role: action == .remove ? .destructive : nil) {
          if isPaused {
            entry.viewModel.perform(action)
          } else {
            perform(action, for: entry)
          }
        } label: {
          Text(actionTitle(action, for: entry, isPaused: isPaused))
            .frame(minWidth: 48)
        }
        .buttonStyle(ModelsPaperButtonStyle())
        .accessibilityHint(actionHint(action, model: entry))
        .accessibilityIdentifier("models-action-\(entry.id)")
      }
    }

    private func actionTitle(
      _ action: AdmittedModelSettingsAction, for entry: ModelLibraryEntry, isPaused: Bool
    ) -> String {
      if isPaused { return "Resume" }
      if action == .cancel, entry.presentation.progress != nil { return "Pause" }
      return entry.actionTitle(action, installLabel: "Install")
    }

    private func detailView(_ item: ModelLibraryItem) -> some View {
      let status = status(item, inDetail: true)
      return ModelDetailPage(
        content: detailContent(item),
        status: status,
        contentWidth: contentWidth,
        onBack: closeDetails,
        action: {
          if case .admitted(let entry) = item {
            actionButton(entry, isPaused: status.isPaused)
          }
        }
      )
    }

    private func detailContent(_ item: ModelLibraryItem) -> ModelDetailContent {
      switch item {
      case .admitted(let entry): detailContent(entry)
      case .filing(let model): detailContent(model)
      }
    }

    private func detailContent(_ entry: ModelLibraryEntry) -> ModelDetailContent {
      let evidence = ModelLibraryExternalEvidenceCatalog.evidence(for: entry.descriptor)
      let download = ModelDetailStat(id: "download", value: entry.downloadSizeTitle, caption: "Download")
      let language = ModelDetailStat(id: "language", value: entry.languageTitle, caption: "Language")
      var stats = [download, language]
      var footnote = "No speed or accuracy figures yet."
      var rows = [ModelDetailRow(label: "Runs", value: "On this Mac, offline")]
      if entry.isFleckCleanup {
        stats.append(ModelDetailStat(id: "base", value: "Qwen3 1.7B", caption: "Based on"))
        footnote = "The size is an estimate until Fleck Cleanup is final. No speed or accuracy figures yet."
        rows.append(ModelDetailRow(label: "License", value: entry.licenseTitle))
      } else {
        let runtime = entry.descriptor.role == .asr ? "Core ML" : "MLX"
        rows += [
          ModelDetailRow(
            label: "Format",
            value: "\(runtime) · \(entry.descriptor.architectures.joined(separator: ", "))"
          ),
          ModelDetailRow(label: "License", value: entry.licenseTitle),
          ModelDetailRow(label: "Revision", value: String(entry.descriptor.revision.prefix(7))),
        ]
      }
      if let evidence {
        stats = evidence.metrics.map { metric in
          ModelDetailStat(
            id: metric.id,
            value: metric.headline.value,
            caption: metric.headline.caption,
            accessibilityLabel: metric.label,
            accessibilityValue: metric.value
          )
        } + stats
        footnote = "Speed and errors measured by FluidAudio on a 2024 MacBook Pro, M4 Pro. Not by Fleck."
      }
      var notice: String?
      if case .cancelled = entry.presentation.phase {
      } else if case .failed(let message) = entry.presentation.phase,
        message.hasPrefix(AdmittedModelSettingsPresentation.insufficientSpacePrefix)
      {
      } else if entry.presentation.showsDetail {
        notice = entry.presentation.detail
      }
      return ModelDetailContent(
        id: entry.id,
        title: entry.title,
        subtitle: entry.presentation.phase == .notInstalled && entry.viewModel.pausedBytes == nil
          ? "\(entry.category.rawValue) · \(entry.provider.rawValue) · \(entry.downloadSizeTitle)"
          : "\(entry.category.rawValue) · \(entry.provider.rawValue)",
        provider: entry.provider,
        purpose: entry.purpose,
        notice: notice,
        stats: stats,
        footnote: footnote,
        evidence: evidence,
        example: entry.descriptor.role == .cleanup
          ? (
            said: "um so can we move the the review to friday no wait thursday",
            written: "Can we move the review to Thursday?"
          ) : nil,
        rows: rows
      )
    }

    private var filingAvailability: String {
      #if CLEAN_DICTATION_ENHANCED_CANDIDATE
        if FilingModelFetcher.shared != nil { return "It downloads and is removed with the voice model." }
      #endif
      return "It comes with Fleck, so there’s nothing to install or remove."
    }

    private func detailContent(_ model: BundledFilingModel) -> ModelDetailContent {
      ModelDetailContent(
        id: model.id,
        title: model.title,
        subtitle: "Filing · \(model.provider.rawValue)",
        provider: model.provider,
        purpose: "Helps Fleck pick which note your dictation belongs in, on this Mac. " + filingAvailability,
        stats: [
          ModelDetailStat(
            id: "size", value: ModelLibraryFormatting.downloadSize(model.installedBytes),
            caption: "On disk"
          ),
          ModelDetailStat(id: "language", value: "English", caption: "Language"),
        ],
        footnote: "No speed or accuracy figures yet.",
        rows: [
          ModelDetailRow(label: "Runs", value: "On this Mac, offline"),
          ModelDetailRow(label: "Format", value: "Core ML"),
          ModelDetailRow(label: "License", value: ModelLibraryFormatting.license(model.license)),
          ModelDetailRow(label: "Revision", value: String(model.revision.prefix(7))),
        ]
      )
    }

    private func rowFocusRing(_ id: String) -> some View {
      RoundedRectangle(cornerRadius: 9, style: .continuous)
        .strokeBorder(
          focusedModelID == id ? theme.color(.focusRing) : .clear,
          lineWidth: focusedModelID == id ? 2 : 0
        )
    }

    private func rowAccessibilityValue(_ item: ModelLibraryItem, status: ModelStatus) -> String {
      guard case .admitted(let entry) = item else {
        return "\(item.cardMetadata), \(status.text)"
      }
      let evidence = ModelLibraryExternalEvidenceCatalog.evidence(for: entry.descriptor)
      let externalResults: String
      if let evidence {
        let metrics = evidence.metrics
          .map { "\($0.label): \(compactExternalMetricValue($0.value))" }
          .joined(separator: "; ")
        let hardware = externalHardwareQualifier(for: evidence)
          .map { " on \($0)" } ?? ""
        let accuracy = evidence.unmeasuredCleanupAccuracyContext == nil
          ? ""
          : "; Cleanup accuracy: Not measured"
        externalResults = "External benchmark\(hardware): \(metrics)\(accuracy)"
      } else {
        externalResults = "No external results supplied"
      }
      let hasFailed = if case .failed = entry.presentation.phase { true } else { false }
      let state = entry.presentation.progress == nil && !status.isPaused && !hasFailed
        ? entry.presentation.compactStatus : status.text
      let identity = "\(entry.provider.rawValue), \(entry.typeTitle), \(state)"
      let downloadSize = ModelLibraryFormatting.megabytes(entry.descriptor.presentedDownloadBytes)
      return "\(identity), download size \(downloadSize), \(externalResults)"
    }

    private func compactExternalMetricValue(_ value: String) -> String {
      value.replacingOccurrences(of: "tokens/s", with: "tok/s")
    }

    private func externalHardwareQualifier(
      for evidence: ModelLibraryExternalEvidence
    ) -> String? {
      ["M4 Pro", "M4 Max"].first { evidence.context.contains($0) }
    }

    private func actionHint(
      _ action: AdmittedModelSettingsAction,
      model: ModelLibraryEntry
    ) -> String {
      switch action {
      case .install:
        "Downloads \(model.title). Fleck uses it automatically only while it is installed and healthy."
      case .cancel:
        "Cancels the current installation."
      case .repair:
        "Repairs the local installation before Fleck can use it."
      case .update:
        "Updates the local model. Fleck continues to choose its runtime automatically."
      case .remove:
        "Asks before removal and explains the local fallback."
      }
    }

    private func perform(_ action: AdmittedModelSettingsAction, for entry: ModelLibraryEntry) {
      switch action {
      case .remove:
        pendingRemoval = entry
      case .install, .repair, .update:
        pendingInstallReview = PendingModelInstallReview(entry: entry, action: action)
      case .cancel:
        entry.viewModel.perform(action)
      }
    }

    private func openDetails(_ id: String) {
      setSelectedModelID(id)
      focusedModelID = nil
    }

    private func closeDetails() {
      guard let selectedModelID else { return }
      let window = NSApp.keyWindow
      setSelectedModelID(nil)
      Task { @MainActor in
        await Task.yield()
        focusedModelID = selectedModelID
        await Task.yield()
        if let window, let editor = window.firstResponder as? NSTextView, editor.isFieldEditor,
          (editor.delegate as? NSTextField)?.isModelsSearchField != true
        {
          window.makeFirstResponder(nil)
        }
      }
    }

    private func clearFilters() {
      searchQuery = ""
      providerFilter = "all"
      modelTypeFilterBinding.wrappedValue = .all
      searchIsFocused = true
    }

    private func updateHover(_ id: String, inside: Bool) {
      if inside {
        hoveredModelID = id
      } else if hoveredModelID == id {
        hoveredModelID = nil
      }
    }

    private func moveRowFocus(
      _ direction: MoveCommandDirection,
      in entries: [ModelLibraryItem],
      proxy: ScrollViewProxy
    ) {
      guard let focusedModelID,
            let index = entries.firstIndex(where: { $0.id == focusedModelID }) else {
        return
      }
      let destination: Int
      switch direction {
      case .up:
        destination = index - 1
      case .down:
        destination = index + 1
      default:
        return
      }
      guard entries.indices.contains(destination) else { return }
      let nextID = entries[destination].id
      self.focusedModelID = nextID
      proxy.scrollTo(nextID, anchor: .center)
    }
  }

  private struct ModelsProviderSelector: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    @State private var anchor = SettingsDropdownAnchor()
    @Binding var selection: String
    let options: [(value: String, title: String)]

    var body: some View {
      let paint = ModelsPaint(theme: theme)
      let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
      let current = options.first { $0.value == selection }?.title ?? "All providers"
      return Button(action: toggle) {
        HStack(spacing: 7) {
          Text(current)
            .font(.system(size: 12))
            .foregroundStyle(paint.title)
            .lineLimit(1)
          Image(systemName: "chevron.up.chevron.down")
            .font(.system(size: 8, weight: .semibold))
            .foregroundStyle(paint.secondary)
            .frame(width: 9)
            .accessibilityHidden(true)
        }
        .padding(.leading, 11)
        .padding(.trailing, 9)
        .frame(height: 28)
        .background(paint.selector, in: shape)
        .overlay { shape.strokeBorder(paint.selectorEdge).allowsHitTesting(false) }
        .background(SettingsDropdownAnchorView(anchor: anchor).accessibilityHidden(true))
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .onDisappear { anchor.dismiss() }
      .accessibilityLabel("Provider")
      .accessibilityValue(current)
      .accessibilityHint("Opens a menu of choices")
    }

    private func toggle() {
      guard !anchor.isPresented else {
        anchor.dismiss()
        return
      }
      let binding = $selection
      let items = options.map { option in
        SettingsDropdownItem(
          title: option.title,
          isSelected: option.value == selection,
          action: { binding.wrappedValue = option.value }
        )
      }
      anchor.present(items, edge: .trailing)
    }
  }

  @MainActor
  struct PendingModelInstallReview: Identifiable {
    let entry: ModelLibraryEntry
    let action: AdmittedModelSettingsAction
    nonisolated let id: String

    var requiresTermsAcceptance: Bool {
      ModelLibraryCatalog.requiresTermsReview(for: action, descriptor: entry.descriptor)
    }

    init(entry: ModelLibraryEntry, action: AdmittedModelSettingsAction) {
      self.entry = entry
      self.action = action
      id = entry.id
    }
  }

  private struct ModelsSurfaceButtonStyle: ButtonStyle {
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.isEnabled) private var isEnabled
    let isFilled: Bool
    let height: CGFloat
    let width: CGFloat?
    let horizontalPadding: CGFloat

    func makeBody(configuration: Configuration) -> some View {
      let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
      return configuration.label
        .font(.system(size: 12, weight: .medium))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .foregroundStyle(inkColor())
        .padding(.horizontal, horizontalPadding)
        .frame(width: width, height: height)
        .background(fillColor(), in: shape)
        .overlay {
          if !isFilled {
            shape.strokeBorder(
              SettingsPaperStyle.color(
                Color(nsColor: NSColor(hex: "#404040")!), fallback: .border, theme: theme
              )
            )
          }
        }
        .opacity(isEnabled ? 1 : 0.5)
        .contentShape(shape)
    }

    private func fillColor() -> Color {
      guard isFilled else {
        return SettingsPaperStyle.color(
          Color(nsColor: NSColor(hex: "#303030")!), fallback: .raised, theme: theme
        )
      }
      guard !SettingsPaperStyle.usesMonochromeInk(theme) else {
        return Color(nsColor: NSColor(hex: "#E8E8E4")!)
      }
      return Color(nsColor: primaryColors.fill)
    }

    private func inkColor() -> Color {
      guard isFilled else {
        return SettingsPaperStyle.color(
          Color(nsColor: NSColor(hex: "#DCDCD8")!), fallback: .textPrimary, theme: theme
        )
      }
      guard !SettingsPaperStyle.usesMonochromeInk(theme) else {
        return Color(nsColor: NSColor(hex: "#1C1C1C")!)
      }
      return Color(nsColor: primaryColors.ink)
    }

    private var primaryColors: (ink: NSColor, fill: NSColor) {
      SettingsPaperStyle.primaryButtonColors(theme, highlighted: false, pressed: false)
    }
  }

  private struct ModelInstallVolume: Equatable, Sendable {
    let freeBytes: Int64
    let totalBytes: Int64
    let name: String

    static func resolve() -> ModelInstallVolume? {
      let home = URL(fileURLWithPath: NSHomeDirectory())
      guard
        let values = try? home.resourceValues(forKeys: [
          .volumeAvailableCapacityForImportantUsageKey,
          .volumeTotalCapacityKey,
          .volumeNameKey,
        ])
      else { return nil }
      let free = values.volumeAvailableCapacityForImportantUsage ?? 0
      let total = Int64(values.volumeTotalCapacity ?? 0)
      guard values.volumeAvailableCapacityForImportantUsage != nil,
        free >= 0, total > 0, free <= total else { return nil }
      return ModelInstallVolume(
        freeBytes: free,
        totalBytes: total,
        name: values.volumeName ?? "this Mac"
      )
    }

    var usedFraction: Double {
      Double(totalBytes - freeBytes) / Double(totalBytes)
    }

    var freeDescription: String {
      let formatter = ByteCountFormatter()
      formatter.allowedUnits = [.useGB]
      formatter.countStyle = .decimal
      formatter.includesActualByteCount = false
      return "\(formatter.string(fromByteCount: freeBytes)) free on \(name)"
    }
  }

  struct ModelInstallReviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.fleckThemeSnapshot) private var theme
    @State private var volume: ModelInstallVolume?
    let entry: ModelLibraryEntry
    let action: AdmittedModelSettingsAction
    let requiresTermsAcceptance: Bool
    let onContinue: () -> Void

    private func c(_ hex: String, _ fallback: FleckThemeColor) -> Color {
      guard let color = NSColor(hex: hex) else { return theme.color(fallback) }
      return SettingsPaperStyle.color(Color(nsColor: color), fallback: fallback, theme: theme)
    }

    private var title: String {
      if requiresTermsAcceptance {
        return "Review Gemma Terms of Use"
      }
      switch action {
      case .install:
        return "Review model download"
      case .update:
        return "Review model update"
      case .repair:
        return "Review model repair"
      case .cancel, .remove:
        return "Review model action"
      }
    }

    private var summary: String {
      if requiresTermsAcceptance {
        return "Gemma is custom-licensed third-party material and is not covered by Fleck’s MPL-2.0 license. Installing or using this model locally constitutes acceptance of its terms."
      }
      return "Review the exact converted model, its license, and the storage required on this Mac before continuing."
    }

    private var continueTitle: String {
      let verb: String
      switch action {
      case .install:
        verb = "Download"
      case .update:
        verb = "Update"
      case .repair:
        verb = "Repair"
      case .cancel, .remove:
        verb = "Continue"
      }
      return requiresTermsAcceptance ? "Accept and \(verb)" : "\(verb) Model"
    }

    var body: some View {
      Group {
        if requiresTermsAcceptance {
          termsReview
        } else {
          paperReview
        }
      }
    }

    private var termsReview: some View {
      VStack(alignment: .leading, spacing: 16) {
        Text(title)
          .font(.title2.weight(.semibold))
        Text(summary)
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
        ScrollView {
          VStack(alignment: .leading, spacing: 10) {
            LabeledContent("Upstream creator", value: entry.provider.rawValue)
            LabeledContent("Converted and distributed by", value: entry.distributor)
            LabeledContent("License", value: entry.descriptor.license)
              .accessibilityIdentifier("models-install-review-license")
            LabeledContent(
              "Download size",
              value: ModelLibraryFormatting.megabytes(entry.descriptor.presentedDownloadBytes)
            )
            LabeledContent(
              "Installed footprint",
              value: ModelLibraryFormatting.megabytes(entry.descriptor.presentedInstalledBytes)
            )
            LabeledContent(
              "Space required during install",
              value: ModelLibraryFormatting.megabytes(entry.descriptor.requiredCapacityBytes)
            )
            .accessibilityIdentifier("models-install-review-required-capacity")
            Link("Open exact converted artifact", destination: entry.revisionURL)
              .accessibilityIdentifier("models-install-review-source")
            Link("Open upstream model card", destination: entry.modelCardURL)
            if let licenseURL = entry.licenseURL {
              Link("Open license terms", destination: licenseURL)
                .accessibilityIdentifier("models-install-review-license-link")
            }
            Text(formattedNotice(entry.descriptor.notices))
              .font(.callout)
              .frame(maxWidth: .infinity, alignment: .leading)
              .textSelection(.enabled)
              .accessibilityIdentifier("models-install-review-notice")
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(theme.color(.window))
        .accessibilityIdentifier("models-install-review-details")
        HStack {
          Button("Cancel", role: .cancel) { dismiss() }
            .keyboardShortcut(.cancelAction)
            .accessibilityIdentifier("models-install-review-cancel")
          Spacer()
          Button(continueTitle) {
            onContinue()
            dismiss()
          }
          .keyboardShortcut(.defaultAction)
          .accessibilityIdentifier("models-install-review-continue")
        }
      }
      .padding(24)
      .frame(minWidth: 520, idealWidth: 600, minHeight: 460, idealHeight: 540)
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("models-install-review")
    }

    private var paperReview: some View {
      VStack(spacing: 0) {
        paperHeader
        ScrollView {
          VStack(alignment: .leading, spacing: 14) {
            storageSection
            sourceSection
            noticesFootnote
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 22)
          .padding(.bottom, 20)
        }
        .scrollIndicators(.visible)
        .accessibilityIdentifier("models-install-review-details")
        paperFooter
      }
      .frame(width: 600, height: 581)
      .background(c("#242424", .card))
      .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .strokeBorder(c("#404040", .border), lineWidth: 1)
      }
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("models-install-review")
      .task {
        guard volume == nil else { return }
        volume = await Task.detached(priority: .utility) { ModelInstallVolume.resolve() }.value
      }
    }

    private var paperHeader: some View {
      VStack(alignment: .leading, spacing: 4) {
        Text(entry.descriptor.role == .asr ? "Voice model" : "Cleanup model")
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(c("#9A9A95", .caption))
        Text(reviewTitle)
          .font(.system(size: 18, weight: .semibold))
          .foregroundStyle(c("#F0F0ED", .textPrimary))
          .fixedSize(horizontal: false, vertical: true)
        Text(caveat)
          .font(.system(size: 12))
          .lineSpacing(2)
          .foregroundStyle(c("#B8B8B3", .textSecondary))
          .frame(maxWidth: 500, alignment: .leading)
          .fixedSize(horizontal: false, vertical: true)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 22)
      .padding(.top, 22)
      .padding(.bottom, 18)
    }

    private var reviewTitle: String {
      let verb: String
      switch action {
      case .install:
        verb = "Download"
      case .update:
        verb = "Update"
      case .repair:
        verb = "Repair"
      case .cancel, .remove:
        verb = "Review"
      }
      return "\(verb) \(entry.title)"
    }

    private var caveat: String {
      let lead = entry.descriptor.role == .asr ? "Recognizes speech" : "Cleans up text"
      let includes = entry.descriptor.filingCompanion == nil ? "" : " The download includes the two filing models."
      return "\(lead) locally on this Mac. While it is installed and healthy, Fleck uses it instead of \(entry.fallbackName).\(includes)"
    }

    private var storageSection: some View {
      let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
      return VStack(spacing: 0) {
        HStack(spacing: 0) {
          storageCell(
            "Download",
            ModelLibraryFormatting.wholeMegabytes(entry.descriptor.presentedDownloadBytes),
            identifier: nil
          )
          verticalSeam
          storageCell(
            "On disk",
            ModelLibraryFormatting.wholeMegabytes(entry.descriptor.presentedInstalledBytes),
            identifier: nil
          )
          verticalSeam
          storageCell(
            "Needed while installing",
            ModelLibraryFormatting.wholeMegabytes(entry.descriptor.requiredCapacityBytes),
            identifier: "models-install-review-required-capacity"
          )
        }
        .overlay(alignment: .bottom) { seam }
        if let volume {
          VStack(alignment: .leading, spacing: 7) {
            storageBar(volume)
            Text(volume.freeDescription)
              .font(.system(size: 11))
              .foregroundStyle(c("#9A9A95", .caption))
              .lineLimit(1)
              .frame(maxWidth: .infinity, alignment: .leading)
              .accessibilityIdentifier("models-install-review-volume")
          }
          .padding(.horizontal, 14)
          .padding(.vertical, 12)
        }
      }
      .background(c("#2A2A2A", .card), in: shape)
      .overlay { shape.strokeBorder(c("#363636", .border), lineWidth: 1) }
      .clipShape(shape)
    }

    @ViewBuilder
    private func storageCell(_ label: String, _ value: String, identifier: String?) -> some View {
      let cell = VStack(alignment: .leading, spacing: 3) {
        Text(label)
          .font(.system(size: 11))
          .foregroundStyle(c("#9A9A95", .caption))
          .lineLimit(1)
          .minimumScaleFactor(0.85)
        Text(value)
          .font(.system(size: 15, weight: .medium))
          .foregroundStyle(c("#F0F0ED", .textPrimary))
          .lineLimit(1)
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 12)
      .frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(label)
      .accessibilityValue(value)
      if let identifier {
        cell.accessibilityIdentifier(identifier)
      } else {
        cell
      }
    }

    private func storageBar(_ volume: ModelInstallVolume) -> some View {
      GeometryReader { barGeometry in
        HStack(spacing: 0) {
          Rectangle()
            .fill(c("#6E6E6B", .border))
            .frame(width: barGeometry.size.width * volume.usedFraction)
          Rectangle()
            .fill(c("#424242", .border))
            .overlay(alignment: .leading) {
              let needed = min(entry.descriptor.requiredCapacityBytes, volume.freeBytes)
              Rectangle()
                .fill(c("#E8E8E4", .textPrimary))
                .frame(width: barGeometry.size.width * Double(needed) / Double(volume.totalBytes))
            }
        }
      }
      .frame(height: 3)
      .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
      .background(c("#424242", .border), in: RoundedRectangle(cornerRadius: 2, style: .continuous))
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("Storage on \(volume.name)")
      .accessibilityValue(volume.freeDescription)
    }

    private var sourceSection: some View {
      let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
      return VStack(alignment: .leading, spacing: 8) {
        Text("Source and license")
          .font(.system(size: 12, weight: .semibold))
          .foregroundStyle(c("#B8B8B3", .textSecondary))
          .padding(.horizontal, 2)
        VStack(spacing: 0) {
          VStack(spacing: 6) {
            metadataRow("Created by", entry.provider.rawValue)
            metadataRow("Converted by", entry.distributor)
            metadataRow("License", entry.descriptor.license)
              .accessibilityIdentifier("models-install-review-license")
          }
          .padding(.horizontal, 14)
          .padding(.vertical, 12)
          .overlay(alignment: .bottom) { seam }
          sourceLink(
            "Exact converted artifact",
            entry.revisionURL,
            identifier: "models-install-review-source"
          )
          seam
          sourceLink(
            "Upstream model card",
            entry.modelCardURL,
            identifier: "models-install-review-model-card"
          )
          if let licenseURL = entry.licenseURL {
            seam
            sourceLink(
              "License terms",
              licenseURL,
              identifier: "models-install-review-license-link"
            )
          }
        }
        .background(c("#2A2A2A", .card), in: shape)
        .overlay { shape.strokeBorder(c("#363636", .border), lineWidth: 1) }
        .clipShape(shape)
      }
    }

    private func metadataRow(_ label: String, _ value: String) -> some View {
      HStack(spacing: 12) {
        Text(label)
          .font(.system(size: 12))
          .foregroundStyle(c("#9A9A95", .caption))
        Spacer(minLength: 12)
        Text(value)
          .font(.system(size: 12))
          .foregroundStyle(c("#DCDCD8", .textPrimary))
          .multilineTextAlignment(.trailing)
          .textSelection(.enabled)
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(label)
      .accessibilityValue(value)
    }

    private func sourceLink(_ title: String, _ url: URL, identifier: String) -> some View {
      let domain = url.host(percentEncoded: false) ?? url.absoluteString
      return Link(destination: url) {
        HStack(spacing: 10) {
          Image(systemName: "link")
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(c("#9C9C98", .caption))
            .accessibilityHidden(true)
          Text(title)
            .font(.system(size: 12))
            .foregroundStyle(c("#DCDCD8", .textPrimary))
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
          Text(domain)
            .font(.system(size: 11))
            .foregroundStyle(c("#9A9A95", .caption))
            .lineLimit(1)
          Image(systemName: "chevron.right")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(c("#8E8E8A", .caption))
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(title)
      .accessibilityValue(domain)
      .accessibilityHint("Opens \(url.absoluteString) in the browser.")
      .accessibilityIdentifier(identifier)
    }

    private var noticesFootnote: some View {
      let verb: String = action == .update ? "updating" : action == .repair ? "repairing" : "downloading"
      return VStack(alignment: .leading, spacing: 6) {
        Text("Third-party model, not covered by Fleck’s MPL-2.0 license. Review its terms before \(verb).")
          .font(.system(size: 11))
          .lineSpacing(1)
          .foregroundStyle(c("#9A9A95", .caption))
          .fixedSize(horizontal: false, vertical: true)
        if !entry.descriptor.notices.isEmpty {
          DisclosureGroup {
            Text(formattedNotice(entry.descriptor.notices))
              .fixedSize(horizontal: false, vertical: true)
              .textSelection(.enabled)
              .padding(.top, 6)
          } label: {
            Text("Read third-party notices")
          }
          .font(.system(size: 11))
          .foregroundStyle(c("#9A9A95", .caption))
          .accessibilityIdentifier("models-install-review-notice")
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 2)
      .accessibilityElement(children: .contain)
    }

    private var paperFooter: some View {
      HStack(spacing: 8) {
        Spacer(minLength: 0)
        Button("Cancel", role: .cancel) { dismiss() }
          .buttonStyle(
            ModelsSurfaceButtonStyle(
              isFilled: false, height: 28, width: nil, horizontalPadding: 12
            )
          )
          .keyboardShortcut(.cancelAction)
          .accessibilityIdentifier("models-install-review-cancel")
        Button(action == .install ? "Download model" : continueTitle) {
          onContinue()
          dismiss()
        }
        .buttonStyle(
          ModelsSurfaceButtonStyle(isFilled: true, height: 28, width: nil, horizontalPadding: 12)
        )
        .keyboardShortcut(.defaultAction)
        .accessibilityLabel(continueTitle)
        .accessibilityIdentifier("models-install-review-continue")
      }
      .padding(.horizontal, 22)
      .padding(.vertical, 14)
      .frame(maxWidth: .infinity, alignment: .trailing)
      .background(c("#2A2A2A", .card))
      .overlay(alignment: .top) { seam }
    }

    private var seam: some View {
      Rectangle()
        .fill(c("#363636", .border))
        .frame(height: 1)
        .accessibilityHidden(true)
    }

    private var verticalSeam: some View {
      Rectangle()
        .fill(c("#363636", .border))
        .frame(width: 1)
        .accessibilityHidden(true)
    }
  }

  extension ModelLibraryEntry {
    var libraryMetadata: String {
      var parts = [provider.rawValue, shortTypeTitle]
      if presentation.phase == .installed {
        parts.append("\(ModelLibraryFormatting.wholeMegabytes(descriptor.presentedInstalledBytes)) on disk")
      } else {
        parts.append(ModelLibraryFormatting.wholeMegabytes(descriptor.presentedDownloadBytes))
      }
      return parts.joined(separator: " · ")
    }

    var libraryStatus: String {
      let fallback = "Not installed · \(fallbackName) in use"
      return switch presentation.phase {
      case .downloading(let receivedBytes, let totalBytes) where totalBytes > 0:
        "Downloading · \(ModelLibraryFormatting.wholeMegabytes(receivedBytes, unit: false)) of \(ModelLibraryFormatting.wholeMegabytes(totalBytes))"
      case .downloading:
        "Downloading…"
      case .verifying:
        "Verifying checksum…"
      case .installing:
        "Installing…"
      case .ready:
        "Prepared to start"
      case .starting:
        "Starting…"
      case .calibrating:
        "Calibrating…"
      case .installed:
        descriptor.role == .asr
          ? "Installed · in use for dictation" : "Installed · in use for cleanup"
      case .updateAvailable:
        "Update available"
      case .repairRequired:
        "Needs repair"
      case .removing:
        "Removing…"
      case .cancelled:
        fallback
      case .failed:
        "Action failed"
      case .notInstalled, .builtIn:
        fallback
      case .unsupported(let summary, _):
        summary
      }
    }

    func actionTitle(_ action: AdmittedModelSettingsAction, installLabel: String) -> String {
      if presentation.primaryActionLabel == "Retry" { return "Retry" }
      return switch action {
      case .install: installLabel
      case .cancel: "Cancel"
      case .repair: "Repair"
      case .update: "Update"
      case .remove: "Remove"
      }
    }
  }

  enum ModelLibraryFormatting {
    static func downloadSize(_ bytes: Int64) -> String {
      guard bytes >= 1_000_000_000 else { return wholeMegabytes(bytes) }
      let gigabytes = (Double(bytes) / 1_000_000_000).formatted(.number.precision(.fractionLength(0...1)))
      return "\(gigabytes) GB"
    }

    static func license(_ identifier: String) -> String {
      switch identifier {
      case "CC-BY-4.0": "CC BY 4.0"
      case "Apache-2.0": "Apache 2.0"
      default: identifier
      }
    }

    static func megabytes(_ bytes: Int64) -> String {
      let formatter = ByteCountFormatter()
      formatter.allowedUnits = [.useMB]
      formatter.countStyle = .decimal
      formatter.includesActualByteCount = false
      return formatter.string(fromByteCount: bytes)
    }

    static func wholeMegabytes(_ bytes: Int64, unit: Bool = true) -> String {
      let value = Int((Double(bytes) / 1_000_000).rounded())
      let number = value.formatted(.number.grouping(.automatic))
      return unit ? "\(number) MB" : number
    }
  }

  private func formattedNotice(_ text: String) -> AttributedString {
    var result = AttributedString()
    for block in text.components(separatedBy: "\n\n") where !block.isEmpty {
      if !result.characters.isEmpty { result.append(AttributedString("\n\n")) }
      result.append((try? AttributedString(markdown: block)) ?? AttributedString(block))
    }
    return result
  }
#endif
