#if os(macOS) && CLEAN_DICTATION_ENHANCED_CANDIDATE
  import Combine
  import FleckCleanup
  import FleckCore
  import Foundation
  import SwiftUI
  import os

  struct DictationCleanupAnswer: Sendable {
    /// The text to save exactly as returned, or nil to keep the rules' text.
    let text: String?
    /// How the engine arrived at it, or why it gave up. Logged, so never any of the dictation.
    let path: String
  }

  /// The trained model that rewords a saved dictation. Nothing it does can throw or outlast its deadline.
  protocol DictationCleanupEngine: Sendable {
    func prewarm() async
    func clean(
      dictated: String, rules: String, destination: String?, deadline: ContinuousClock.Instant
    ) async -> DictationCleanupAnswer
    /// Frees the model's memory and ends a clean in progress.
    func unload() async
  }

  struct TrainedCleanupEngine: DictationCleanupEngine {
    private let engine: CleanupEngine

    init(modelDirectory: URL) {
      let contents = Bundle.main.bundleURL.appendingPathComponent("Contents", isDirectory: true)
      engine = CleanupEngine(configuration: .init(
        helperURL: contents.appendingPathComponent("SharedSupport/fleck-cleanup-helper"),
        modelDirectory: modelDirectory,
        adapterDirectory: contents.appendingPathComponent("Resources/CleanupModelSource/adapter", isDirectory: true),
        idleUnload: .seconds(15)
      ))
    }

    func prewarm() async { await engine.prewarm() }
    func unload() async { await engine.unload() }

    func clean(
      dictated: String, rules: String, destination: String?, deadline: ContinuousClock.Instant
    ) async -> DictationCleanupAnswer {
      let result = await engine.clean(.init(raw: dictated, rules: rules, destination: destination), deadline: deadline)
      if let failure = result.failure { return .init(text: nil, path: failure.rawValue) }
      return .init(text: result.text, path: ([result.source.rawValue] + result.issues).joined(separator: ","))
    }
  }

  struct ModelNoteCleaner: NoteCleaning {
    /// The rules' text is already in the note by then, so this only bounds how late it may change.
    static let budget: Duration = .seconds(4)
    private static let log = Logger(subsystem: "com.harryjin.fleck", category: "NoteClean")

    let engine: any DictationCleanupEngine
    let mayLoad: @MainActor @Sendable () -> Bool
    var budget = Self.budget
    var memory: @MainActor @Sendable () -> String = { "" }

    func prewarm() {
      Task {
        if await mayLoad() {
          await engine.prewarm()
        } else {
          let state = await memory()
          Self.log.notice("cleanup prewarm-skipped path=memory-pressure \(state, privacy: .public)")
        }
      }
    }

    private func keepRules(_ path: String) async -> NoteCleanupDecision {
      let state = await memory()
      Self.log.notice("cleanup kept-rules path=\(path, privacy: .public) \(state, privacy: .public)")
      return .rejected
    }

    func clean(_ request: NoteCleanupRequest) async throws -> NoteCleanupDecision {
      guard await mayLoad() else { return await keepRules("memory-pressure") }
      let deadline = ContinuousClock.now.advanced(by: budget)
      let answer = await engine.clean(
        dictated: request.dictatedText, rules: request.rawText, destination: request.destinationTitle,
        deadline: deadline
      )
      try Task.checkCancellation()
      if answer.text == nil, answer.path == CleanupResult.Failure.tooLong.rawValue {
        let text = LongDictationHesitations.clean(
          request.rawText, protectedForms: request.protectedForms, destinationTitle: request.destinationTitle
        )
        guard text != request.rawText, ContinuousClock.now < deadline, await mayLoad(),
              PersonalDictionaryResolver.cleanupPreserves(request.protectedForms, in: text)
        else { return await keepRules(answer.path) }
        return .accepted(text)
      }
      guard let text = answer.text else { return await keepRules(answer.path) }
      guard ContinuousClock.now < deadline, await mayLoad() else { return await keepRules("answered-too-late") }
      guard preservesVocabulary(request, in: text) else {
        return await keepRules("vocabulary-lost")
      }
      let state = await memory()
      Self.log.notice("cleanup answered path=\(answer.path, privacy: .public) \(state, privacy: .public)")
      return .accepted(text)
    }

    private func preservesVocabulary(_ request: NoteCleanupRequest, in text: String) -> Bool {
      let required = request.protectedForms
      if PersonalDictionaryResolver.cleanupPreserves(required, in: text) { return true }
      guard let title = request.destinationTitle, !title.isEmpty,
            let spoken = Self.filedTitle(in: request.rawText, matching: title)
              ?? Self.filedTitle(in: request.dictatedText, matching: title),
            Self.filedTitle(in: text, matching: title, requiresClauseBoundary: false) == nil
      else { return false }
      guard Self.isMultiword(title) else {
        guard required.contains(where: { $0.caseInsensitiveCompare(title) == .orderedSame }),
              let occurrence = required.firstIndex(of: spoken.title)
        else { return false }
        var remaining = required
        remaining.remove(at: occurrence)
        return PersonalDictionaryResolver.cleanupPreserves(remaining, in: text)
      }
      var forgiven: [String] = []
      let remaining = required.filter { form in
        guard !form.isEmpty,
              PersonalDictionaryResolver.cleanupPreserves(forgiven + [form], in: spoken.title)
        else { return true }
        forgiven.append(form)
        return false
      }
      return !forgiven.isEmpty && Self.removedOpening(of: title, from: text, spokenBody: spoken.body)
        && PersonalDictionaryResolver.cleanupPreserves(remaining, in: text)
    }

    private static func pattern(matching title: String) -> String {
      NSRegularExpression.escapedPattern(for: title)
        .replacingOccurrences(of: "’", with: "'")
        .replacingOccurrences(of: "'", with: "['’]")
    }

    private static func isMultiword(_ title: String) -> Bool {
      title.split(whereSeparator: \.isWhitespace).count > 1
    }

    private static func removedOpening(of title: String, from text: String, spokenBody: Substring) -> Bool {
      func words(_ value: some StringProtocol) -> [String] {
        value.lowercased().replacingOccurrences(of: "’", with: "'")
          .split { !($0.isLetter || $0.isNumber || $0 == "_" || $0 == "'") }.map(String.init)
      }
      let title = Set(words(title)), answer = words(text), body = words(spokenBody)
      guard title.allSatisfy({ word in answer.count { $0 == word } <= body.count { $0 == word } }) else { return false }
      let fillers: Set = ["um", "uh", "er", "erm", "so", "well", "okay", "ok", "hey", "right", "and", "now", "then", "actually"]
      let start = answer.drop(while: { fillers.contains($0) })
      let cues = [["for", "the"], ["for"], ["in", "the"], ["in"], ["add", "to"], ["to", "my"]]
      var length = cues.first { start.starts(with: $0) }?.count ?? 0
      length += start.dropFirst(length).prefix(while: { title.contains($0) }).count
      guard length > 0 else { return true }
      let opening = start.prefix(length + 1)
      return body.indices.contains { body[$0...].starts(with: opening) }
    }

    private static func filedTitle(
      in text: String, matching title: String, requiresClauseBoundary: Bool = true
    ) -> (title: String, body: Substring)? {
      let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
      let leadIn = requiresClauseBoundary ? #"^(?:(?:um|uh|erm),?[ \t]+)?"#
        : #"^(?:(?:um|uh|erm|so|well|okay|and|now|then|actually),?[ \t]+)*"#
      let escapedTitle = isMultiword(title) ? pattern(matching: title) : NSRegularExpression.escapedPattern(for: title)
      var forms: [(opening: String, suffix: String, boundary: String)] = [
        (#"for[ \t]+(?:the[ \t]+)?"#, "",
         isMultiword(title) ? #",|(?=[ \t]+(?:I|we)[ \t]+\p{L})"# : #",|[ \t]+(?:I|we)[ \t]+\p{L}"#),
        (#"in[ \t]+(?:the[ \t]+)?"#, "", ","),
        (#"add[ \t]+to[ \t]+"#, "", ":"),
        (#"to[ \t]+my[ \t]+"#, #"[ \t]+note"#, ","),
      ]
      let bare = #"(?:(?:um|uh|er|erm|so|okay|ok|well|hey|right)[, \t]+)*"#
      if requiresClauseBoundary, isMultiword(title) { forms.append((bare, "", #"[ \t]*[,:]"#)) }
      let name = #"\p{Lu}[\p{L}'’-]*(?:[ \t]+\p{Lu}[\p{L}'’-]*)*"#
      for form in forms {
        let boundary = requiresClauseBoundary ? "(?:\(form.boundary))" : #"(?![\p{L}\p{N}_])"#
        let pattern = "\(form.opening == bare ? "^" : leadIn)\(form.opening)(\(escapedTitle))\(requiresClauseBoundary ? form.suffix : "")\(boundary)"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)),
              let titleRange = Range(match.range(at: 1), in: text),
              let matchRange = Range(match.range, in: text)
        else { continue }
        let tail = text[matchRange.upperBound...]
        let found = (title: String(text[titleRange]), body: tail)
        if !requiresClauseBoundary { return found }
        let startsWithNameList = tail.range(
          of: #"^\s*\#(name)(?:[ \t]+(?:and|or)[ \t]+\#(name))*,"#, options: .regularExpression
        ) != nil
        if !startsWithNameList, tail.contains(where: \.isLetter) {
          return found
        }
      }
      return nil
    }
  }

  /// Redraws the Settings row alone as the download moves.
  struct DictationCleanupRow<Row: View>: View {
    @ObservedObject var model: DictationCleanupModel
    @ViewBuilder let row: () -> Row

    var body: some View {
      if model.isOffered { row() }
    }
  }

  /// Whether the cleanup model is wanted, its download, and when it may be used.
  @MainActor
  final class DictationCleanupModel: ObservableObject {
    enum Download: Equatable {
      case absent, receiving(Int64), needsSpace, failed, ready
    }

    @Published private(set) var isOn: Bool
    @Published private(set) var download: Download
    /// The switch belongs with the voice model: this model comes and goes with it.
    @Published private(set) var isOffered = false

    private static let progressStep: Int64 = 10_000_000
    /// Whether a Mac whose owner never touched the switch uses the model, and so downloads it.
    static let startsOn = true
    /// Nil in a build packaged without the engine, which leaves dictation exactly as the rules clean it.
    static let shared: DictationCleanupModel? = bundled { TrainedCleanupEngine(modelDirectory: $0) }

    private let fetcher: FilingModelFetcher
    private let makeEngine: (URL) -> any DictationCleanupEngine
    private let onByDefault: Bool
    private var choice: Bool?
    private var voiceReady = false
    private let wanted = CurrentValueSubject<Bool, Never>(false)
    private var engine: (any DictationCleanupEngine)?
    private var setCleaner: @MainActor ((any NoteCleaning)?) -> Void = { _ in }
    private var mayLoad: @MainActor @Sendable () -> Bool = { true }
    private var memory: @MainActor @Sendable () -> String = { "" }
    private static let log = Logger(subsystem: "com.harryjin.fleck", category: "NoteClean")
    private var voiceSubscription: AnyCancellable?

    init(
      fetcher: FilingModelFetcher,
      onByDefault: Bool = DictationCleanupModel.startsOn,
      makeEngine: @escaping (URL) -> any DictationCleanupEngine
    ) {
      self.fetcher = fetcher
      self.makeEngine = makeEngine
      self.onByDefault = onByDefault
      isOn = onByDefault
      download = fetcher.isVerified ? .ready : .absent
    }

    private static func bundled(makeEngine: @escaping (URL) -> any DictationCleanupEngine) -> DictationCleanupModel? {
      guard let source = Bundle.main.resourceURL?.appendingPathComponent("CleanupModelSource", isDirectory: true),
        let recipe = try? FilingModelRecipe.load(from: source.appendingPathComponent("recipe.json")),
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      else { return nil }
      let root = support
        .appendingPathComponent(FleckProductPaths.canonicalDirectoryName, isDirectory: true)
        .appendingPathComponent("CleanupModel", isDirectory: true)
      return DictationCleanupModel(
        fetcher: FilingModelFetcher(
          store: FilingModelStore(recipe: recipe, skeleton: source, root: root), announcesFiling: false,
          makeEngine: { _ in nil }
        ),
        makeEngine: makeEngine
      )
    }

    var downloadBytes: Int64 { fetcher.downloadBytes }

    func start(
      choice: Bool?, voice: some Publisher<Bool, Never>, isDictationBusy: @escaping @MainActor () -> Bool,
      mayLoad: @escaping @MainActor @Sendable () -> Bool,
      memory: @escaping @MainActor @Sendable () -> String = { "" },
      setCleaner: @escaping @MainActor ((any NoteCleaning)?) -> Void
    ) {
      self.mayLoad = mayLoad
      self.memory = memory
      self.setCleaner = setCleaner
      fetcher.onVerified = { [weak self] in self?.refresh() }
      fetcher.onProgress = { [weak self] in self?.received($0) }
      fetcher.onFailed = { [weak self] error in
        guard let self, isOn else { return }
        download = error as? FilingModelError == .insufficientSpace ? .needsSpace : .failed
      }
      voiceSubscription = voice.removeDuplicates().sink { [weak self] ready in
        MainActor.assumeIsolated {
          self?.voiceReady = ready
          self?.isOffered = ready
          self?.refresh()
        }
      }
      apply(choice)
      fetcher.start(
        voice: wanted,
        isDictationBusy: { [weak self] in isDictationBusy() || self?.wanted.value != true },
        onChange: { [weak self] in self?.refresh() }
      )
    }

    private func apply(_ choice: Bool?) {
      self.choice = choice
      refresh()
      fetcher.setUsesAnyConnection(choice == true)
    }

    /// The person moved the switch. Turning it off stops a download and keeps what has arrived.
    func choose(_ on: Bool) {
      apply(on)
    }

    /// The second line of the Settings row, or nil when there is nothing to add.
    var note: String? {
      let size = Self.megabytes(downloadBytes)
      switch download {
      case .ready: return isOn ? "Downloaded and ready." : "Downloaded."
      case .absent where fetcher.isInstalled: return "Checking the downloaded files."
      case .absent:
        return isOn
          ? "Not downloaded yet. Fleck downloads \(size) MB on Wi-Fi."
          : "Not downloaded. Turning this on downloads \(size) MB."
      case .receiving(let bytes): return "Downloading, \(Self.megabytes(bytes)) MB of \(size) MB"
      case .needsSpace: return "Couldn’t download. Fleck needs 2 GB of free space."
      case .failed: return "Couldn’t download. Fleck will try again later."
      }
    }

    var canRetry: Bool { isOn && (download == .failed || download == .needsSpace) }

    /// The person asked for the download again, so any connection may carry it.
    func retry() {
      download = .receiving(0)
      apply(true)
    }

    private static func megabytes(_ bytes: Int64) -> Int64 { (bytes + 500_000) / 1_000_000 }

    /// Frees the model's memory at critical pressure, at sleep and at quit. It ends a clean in progress.
    func unload(cause: String) async {
      guard let engine else { return }
      logUnload(cause)
      await engine.unload()
    }

    private func logUnload(_ cause: String) {
      Self.log.notice("cleanup unload cause=\(cause, privacy: .public) \(self.memory(), privacy: .public)")
    }

    func remove() async {
      await fetcher.remove()
      refresh()
    }

    private func received(_ bytes: Int64) {
      guard isOn, !fetcher.isVerified else { return }
      if case .receiving(let shown) = download, shown / Self.progressStep == bytes / Self.progressStep { return }
      download = .receiving(bytes)
    }

    private func refresh() {
      isOn = choice ?? onByDefault
      let next = isOn && voiceReady
      if wanted.value != next { wanted.send(next) }
      if fetcher.isVerified {
        download = .ready
      } else if download == .ready || !isOn {
        download = .absent
      }
      if choice == true, voiceReady, download == .absent, !fetcher.isInstalled { download = .receiving(0) }
      if isOn, fetcher.isVerified {
        guard engine == nil else { return }
        let engine = makeEngine(fetcher.store.directory)
        self.engine = engine
        setCleaner(ModelNoteCleaner(engine: engine, mayLoad: mayLoad, memory: memory))
      } else if let engine {
        self.engine = nil
        setCleaner(nil)
        logUnload(isOn ? "files-unverified" : "turned-off")
        Task { await engine.unload() }
      }
    }
  }
#endif
