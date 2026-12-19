#if os(macOS) && FLECK_APPLE_DICTATION_ONLY
  import AppKit
  import Combine

  @MainActor
  final class AppleToolbarDictation: ObservableObject {
    enum Phase: Equatable {
      case idle, starting, listening, finishing, cancelling
    }

    @MainActor
    private final class Session {
      weak var editor: EditorCommands?
      let activeContext: @MainActor () -> Bool
      let analyticsStart: UsageAnalytics.Measurement?
      var outcomeRecorded = false

      init(
        editor: EditorCommands, analyticsStart: UsageAnalytics.Measurement?,
        activeContext: @escaping @MainActor () -> Bool
      ) {
        self.editor = editor
        self.analyticsStart = analyticsStart
        self.activeContext = activeContext
      }
    }

    @Published private(set) var phase = Phase.idle
    private let engine: any SpeechEngine
    private let usageAnalytics: UsageAnalytics
    private let activeEditor: @MainActor (EditorCommands) -> Bool
    private var session: Session?
    private var startTask: Task<Void, Error>?

    init(
      engine: any SpeechEngine = AppleSpeechCapture(
        liveFeedbackEnabled: false, diagnosticsEnabled: false),
      usageAnalytics: UsageAnalytics = .shared,
      activeEditor: @escaping @MainActor (EditorCommands) -> Bool = { editor in
        guard let textView = editor.textView,
          let window = textView.window, window.isKeyWindow,
          window.firstResponder === textView
        else { return false }
        return textView.isEditable && textView.isSelectable
          && !editor.areBodyCommandsBlocked && !editor.isBodyCommandContextBlocked
          && !editor.isTitleEditing
      }
    ) {
      self.engine = engine
      self.usageAnalytics = usageAnalytics
      self.activeEditor = activeEditor
    }

    var isBusy: Bool { phase != .idle }

    func owns(_ editor: EditorCommands) -> Bool { session?.editor === editor }

    func toggle(
      in editor: EditorCommands, isCurrentNote: @escaping @MainActor () -> Bool = { true }
    ) async -> String? {
      switch phase {
      case .idle:
        guard isCurrentNote(), activeEditor(editor), editor.beginFocusedDictation() else {
          return "Place the cursor in the note body before starting dictation."
        }
        let generation = editor.editorSessionGeneration
        let attempt = Session(
          editor: editor, analyticsStart: usageAnalytics.beginMeasurement()
        ) { [weak self, weak editor] in
          guard let self, let editor else { return false }
          return editor.editorSessionGeneration == generation && isCurrentNote()
            && self.activeEditor(editor)
        }
        session = attempt
        phase = .starting
        usageAnalytics.recordDictationAttemptStarted(during: attempt.analyticsStart)
        let start = Task { [engine] in
          try await engine.start(provisional: { _ in }, level: { _ in })
        }
        startTask = start
        do {
          try await start.value
          startTask = nil
          guard attempt.activeContext(), phase == .starting else {
            editor.cancelFocusedDictation()
            await engine.cancel()
            recordOutcome(.cancelled, for: attempt)
            reset()
            return nil
          }
          phase = .listening
        } catch {
          editor.cancelFocusedDictation()
          await engine.releaseResources()
          let cancelled = phase == .cancelling
          reset()
          if cancelled {
            recordOutcome(.cancelled, for: attempt)
          } else {
            usageAnalytics.recordDictationFailure(.capture, during: attempt.analyticsStart)
            recordOutcome(.captureFailed, for: attempt)
            return Self.message(for: error)
          }
        }
      case .listening:
        guard let attempt = session, attempt.editor === editor else { return nil }
        phase = .finishing
        let measurement = usageAnalytics.beginMeasurement(during: attempt.analyticsStart)
        do {
          let text = try await engine.finish()
          guard phase == .finishing, attempt.activeContext() else {
            editor.cancelFocusedDictation()
            recordOutcome(.cancelled, for: attempt)
            reset()
            return nil
          }
          guard let text, !text.isEmpty else { throw DictationFailure.noSpeech }
          guard let receipt = editor.commitFocusedDictation(text: text) else {
            throw DictationFailure.saveFailed
          }
          editor.finalizeCommittedFocusedDictation(receipt)
          usageAnalytics.complete(
            measurement, feature: .dictationCompleted, metric: .dictationFinalization
          )
          recordOutcome(.inserted, for: attempt)
          reset()
        } catch {
          editor.cancelFocusedDictation()
          await engine.releaseResources()
          let cancelled = phase == .cancelling
          reset()
          if cancelled {
            recordOutcome(.cancelled, for: attempt)
          } else {
            switch error as? DictationFailure {
            case .noSpeech:
              usageAnalytics.record(.dictationNoSpeech, during: attempt.analyticsStart)
              recordOutcome(.noSpeech, for: attempt)
            case .saveFailed:
              usageAnalytics.recordDictationFailure(.save, during: attempt.analyticsStart)
              recordOutcome(.insertionFailed, for: attempt)
            default:
              usageAnalytics.recordDictationFailure(.capture, during: attempt.analyticsStart)
              recordOutcome(.captureFailed, for: attempt)
            }
            return Self.message(for: error)
          }
        }
      case .starting, .finishing, .cancelling:
        break
      }
      return nil
    }

    func cancel(for editor: EditorCommands) async {
      guard let session, session.editor === editor, phase != .cancelling else { return }
      let previousPhase = phase
      let wasListening = previousPhase == .listening
      if wasListening || previousPhase == .finishing {
        usageAnalytics.record(.dictationAbandoned, during: session.analyticsStart)
        recordOutcome(.cancelled, for: session)
      }
      phase = .cancelling
      editor.cancelFocusedDictation()
      startTask?.cancel()
      if wasListening {
        await engine.cancel()
        reset()
      }
    }

    private func recordOutcome(
      _ outcome: UsageAnalytics.Event.DictationOutcome, for attempt: Session
    ) {
      guard !attempt.outcomeRecorded else { return }
      attempt.outcomeRecorded = true
      usageAnalytics.recordDictationOutcome(outcome, during: attempt.analyticsStart)
    }

    private func reset() {
      startTask = nil
      session = nil
      phase = .idle
    }

    private static func message(for error: Error) -> String {
      switch error as? DictationFailure {
      case .permissionDenied:
        "Allow Fleck to use Microphone and Speech Recognition in System Settings to dictate."
      case .unavailable:
        "Apple’s on-device speech recognition is unavailable. You can still type in the note."
      case .noSpeech, .saveFailed, .interrupted, .transcriptionFailed:
        error.localizedDescription
      case nil:
        "Apple’s on-device speech recognition couldn’t complete this dictation."
      }
    }
  }
#endif
