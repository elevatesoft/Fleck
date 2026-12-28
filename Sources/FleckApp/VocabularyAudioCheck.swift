#if os(macOS) && CLEAN_DICTATION_ENHANCED_CANDIDATE
  import AppKit
  import CoreML
  import CryptoKit
  import FleckCore
  import Foundation

  /// The Parakeet models already loaded for dictation.
  struct VocabularyAudioModels: @unchecked Sendable {
    let preprocessor: MLModel
    let encoder: MLModel
    let decoder: MLModel
    let vocabulary: [Int: String]
  }

  struct VocabularyHeardToken: Equatable, Sendable {
    let id: Int
    let startTime: TimeInterval
    let endTime: TimeInterval
  }

  /// Asks the recognizer how well a saved word explains the audio near what it wrote, and lets the
  /// installed decision judge it. A missing file or failure leaves the transcript as it was; when
  /// time runs out, only the groups already decided are applied.
  actor VocabularyAudioCheck {
    /// The joint of Parakeet TDT 0.6B v2 (NVIDIA, FluidInference; CC BY 4.0), changed by Fleck so
    /// that "logits" returns the values before softmax and log. The weights are unchanged.
    static let jointDirectoryName = "VocabularyJoint"
    static let jointName = "RNNTJointLogits.mlmodelc"
    static let jointHashes = [
      "analytics/coremldata.bin": "f18d0665c71c76eae9ed704875e89feae268c69d52581f673a73101903c29e81",
      "coremldata.bin": "5fe0254d313f1046d438a606112845c7fc89462e0174f6184a746485918db67b",
      "model.mil": "8928d406f75aa88263e9f42dd853e2f9376b24335289f64866e28dd59d2a289f",
      "weights/weight.bin": "863c0b9d0f23533bf3dc20986b917293000bed662f778976b33e1cb0fb3ee1f3",
    ]

    private static let blank = 1024
    private static let tokenCount = 1025
    private static let outputWidth = 1030
    private static let hiddenSize = 640
    private static let windowSamples = 240_000
    private static let samplesPerFrame = 1_280
    private static let secondsPerFrame = 0.08
    /// Words kept on each side of a run.
    private static let context = 2
    private static let batch = 16

    private struct Overrun: Error {}
    private struct Unusable: Error {}

    private let jointURL: URL?
    private let dictionary: @Sendable () async -> PersonalDictionaryPublishedSnapshot?
    private let editLearning: @Sendable () -> VocabularyEditLearningState
    private let isCommon: @Sendable ([String]) async -> Set<String>
    private let budget: @Sendable (Int) -> Duration
    private let skips: Bool
    private let observe: (@Sendable (VocabularyAudioPick.Candidate, VocabularyAudioPick.Evidence, String) -> Void)?
    private var joint: MLModel?
    private var jointFailed = false
    private var settled: (text: String, decision: VocabularyAudioDecision)?

    init(
      jointURL: URL? = Bundle.main.resourceURL?
        .appendingPathComponent(jointDirectoryName, isDirectory: true)
        .appendingPathComponent(jointName, isDirectory: true),
      dictionary: @escaping @Sendable () async -> PersonalDictionaryPublishedSnapshot?,
      editLearning: @escaping @Sendable () -> VocabularyEditLearningState,
      isCommon: @escaping @Sendable ([String]) async -> Set<String> = VocabularyAudioCheck.systemCommon,
      budget: @escaping @Sendable (Int) -> Duration = VocabularyAudioCheck.defaultBudget,
      skips: Bool = true,
      observe: (@Sendable (VocabularyAudioPick.Candidate, VocabularyAudioPick.Evidence, String) -> Void)? = nil
    ) {
      self.jointURL = jointURL
      self.dictionary = dictionary
      self.editLearning = editLearning
      self.isCommon = isCommon
      self.budget = budget
      self.skips = skips
      self.observe = observe
    }

    /// Half a second, or half a second per minute of speech for longer recordings.
    static func defaultBudget(sampleCount: Int) -> Duration {
      .milliseconds(max(500, sampleCount / 1_920))
    }

    /// The words the US English spell checker accepts, whatever language the user has set.
    @MainActor
    static func systemCommon(_ words: [String]) -> Set<String> {
      let checker = NSSpellChecker.shared
      return Set(words.filter { word in
        checker.checkSpelling(
          of: word, startingAt: 0, language: "en_US", wrap: false,
          inSpellDocumentWithTag: 0, wordCount: nil
        ).location == NSNotFound
      })
    }

    /// What the last run settled, if it wrote exactly this text. Asking forgets it.
    func decision(for text: String) -> VocabularyAudioDecision? {
      defer { settled = nil }
      return settled?.text == text ? settled?.decision : nil
    }

    /// The swaps to make, indexing `VocabularyAudioPick.words(in: text)`. `records` keeps what
    /// was settled for `decision(for:)`; a window of a longer recording does not.
    func swaps(
      samples: [Float],
      text: String,
      tokens: [VocabularyHeardToken],
      models: VocabularyAudioModels,
      records: Bool = true
    ) async -> [VocabularyAudioPick.Swap] {
      settled = nil
      let started = ContinuousClock.now
      guard let dictionary = await dictionary() else { return [] }
      let saved = VocabularyAudioPick.terms(from: dictionary.snapshot.entries)
      guard !saved.isEmpty, !jointFailed else { return [] }
      let words = VocabularyAudioPick.words(in: text)
      let raw = text.components(separatedBy: " ")
      let grouped = Self.group(tokens, vocabulary: models.vocabulary)
      // The model's own tokens must spell the text, or swaps could land on the wrong words.
      guard grouped.map({ VocabularyAudioPick.bare($0.surface) })
        == raw.filter({ !$0.isEmpty }).map(VocabularyAudioPick.bare)
      else { return [] }
      let common = await isCommon(Array(Set(words.flatMap(VocabularyAudioPick.lookups))))
      let protected = PersonalDictionaryResolver.explicitReplacementSpans(
        in: text, compiled: dictionary.compiled, editLearning: editLearning()
      )
      let found = VocabularyAudioPick.candidates(text: text, terms: saved) { word in
        VocabularyAudioPick.isNumber(word)
          || VocabularyAudioPick.lookups(for: word).contains(where: { entry in common.contains(entry) })
      }.filter { candidate in
        !protected.contains {
          $0.overlaps(candidate.start...(candidate.start + candidate.count - 1))
        }
      }
      let (candidates, unjudged) = VocabularyAudioPick.divide(found, words: words)
      let terms = Set(saved.map(\.spelling))
      guard !candidates.isEmpty else {
        // A check that could not have run settles nothing.
        if records, !Task.isCancelled, (try? loadJoint()) != nil {
          settled = (text, VocabularyAudioDecision(
            terms: terms, heard: text,
            openWords: VocabularyAudioPick.openWords(unfinished: [], unjudged: unjudged, swaps: [])
          ))
        }
        return []
      }

      // Work is checked between joint batches, so stop short of the allowance.
      let deadline = started + budget(samples.count) * 9 / 10
      var accepted: [(candidate: VocabularyAudioPick.Candidate, margin: Double)] = []
      var unfinished: [[VocabularyAudioPick.Candidate]] = []
      do {
        let scorer = Scorer(
          words: grouped, samples: samples, models: models, joint: try loadJoint(),
          deadline: deadline
        )
        // Token positions skip the empty words a double space leaves.
        let runs = candidates.map { candidate in
          let first = raw[..<candidate.start].filter { !$0.isEmpty }.count
          return first..<first + candidate.count
        }
        scorer.plan(runs)
        // Runs that read most like a saved word go first, and each group is finished before the
        // next is begun, so running out of time keeps whole decisions.
        let priority = candidates.map {
          VocabularyAudioPick.bestMargin($0, language: 0, extraTokens: 0)
        }
        let likeliest = candidates.indices.sorted { priority[$0] > priority[$1] }
        unfinished = VocabularyAudioPick.groups(likeliest.map { candidates[$0] })
        for group in unfinished {
          let indices = group.compactMap(candidates.firstIndex(of:))
          let prepared = try scorer.prepare(indices.map { (runs[$0], candidates[$0].term) })
          var judged: [(candidate: VocabularyAudioPick.Candidate, margin: Double)] = []
          for (candidate, run) in zip(group, prepared) {
            guard let run else { continue }
            // Text alone rules out runs no audio could save.
            if skips, !run.variants.contains(where: {
              VocabularyAudioPick.bestMargin(
                candidate, language: $0.language, extraTokens: $0.extraTokens
              ) >= -1e-9
            }) { continue }
            let found = try autoreleasepool { try scorer.evidence(for: run) }
            observe?(candidate, found.evidence, found.variant)
            judged.append((candidate, VocabularyAudioPick.margin(candidate, found.evidence)))
          }
          accepted += judged
          unfinished.removeFirst()
          scorer.release()
        }
      } catch is Overrun {
      } catch {
        return []
      }
      let swaps = VocabularyAudioPick.swaps(accepted)
      if records, !Task.isCancelled {
        let openWords = VocabularyAudioPick.openWords(
          unfinished: unfinished, unjudged: unjudged, swaps: swaps
        )
        settled = (
          VocabularyAudioPick.apply(swaps, to: text),
          VocabularyAudioDecision(
            terms: terms, heard: text, swaps: swaps, openWords: openWords
          )
        )
      }
      return swaps
    }

    private struct Word {
      var surface: String
      var tokens: [Int]
      var startTime: TimeInterval
      var endTime: TimeInterval
    }

    private static func group(
      _ tokens: [VocabularyHeardToken], vocabulary: [Int: String]
    ) -> [Word] {
      var words: [Word] = []
      for token in tokens {
        guard let piece = vocabulary[token.id] else { return [] }
        let surface = piece.replacingOccurrences(of: "▁", with: "")
        if piece.hasPrefix("▁") || words.isEmpty {
          words.append(Word(surface: "", tokens: [], startTime: token.startTime, endTime: token.endTime))
        }
        words[words.count - 1].surface += surface
        words[words.count - 1].tokens.append(token.id)
        words[words.count - 1].endTime = token.endTime
      }
      return words.filter { !$0.surface.isEmpty }
    }

    private func loadJoint() throws -> MLModel {
      if let joint { return joint }
      do {
        guard let jointURL else { throw Unusable() }
        for (path, expected) in Self.jointHashes {
          let data = try Data(contentsOf: jointURL.appendingPathComponent(path))
          let actual = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
          guard actual == expected else { throw Unusable() }
        }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuOnly
        let loaded = try MLModel(contentsOf: jointURL, configuration: configuration)
        joint = loaded
        return loaded
      } catch {
        jointFailed = true
        throw error
      }
    }

    private static func window(
      around words: ArraySlice<Word>, sampleCount: Int
    ) -> Range<Int> {
      guard sampleCount > windowSamples, let first = words.first, let last = words.last else {
        return 0..<sampleCount
      }
      let middle = Int((first.startTime + last.endTime) / 2 * 16_000)
      let start = max(0, min(middle - windowSamples / 2, sampleCount - windowSamples))
      return start..<start + windowSamples
    }

    /// The fewest model pieces that spell one word, the longest first piece on ties.
    static func tokenize(_ word: String, pieces: [String: Int], longest: Int) -> [Int]? {
      let text = Array(("▁" + word).unicodeScalars)
      var best = [[Int]?](repeating: nil, count: text.count + 1)
      best[text.count] = []
      for i in stride(from: text.count - 1, through: 0, by: -1) {
        for length in stride(from: min(longest, text.count - i), through: 1, by: -1) {
          if let id = pieces[String(String.UnicodeScalarView(text[i..<i + length]))],
            let rest = best[i + length],
            best[i] == nil || rest.count + 1 < best[i]!.count {
            best[i] = [id] + rest
          }
        }
      }
      return best[0]
    }

    private static func frames(
      _ samples: ArraySlice<Float>, models: VocabularyAudioModels
    ) throws -> (MLMultiArray, Int) {
      let audio = try MLMultiArray(shape: [1, NSNumber(value: windowSamples)], dataType: .float32)
      let pointer = audio.dataPointer.bindMemory(to: Float.self, capacity: windowSamples)
      pointer.initialize(repeating: 0, count: windowSamples)
      for (index, value) in samples.prefix(windowSamples).enumerated() { pointer[index] = value }
      let length = try MLMultiArray(shape: [1], dataType: .int32)
      length[0] = NSNumber(value: min(samples.count, windowSamples))
      let mel = try models.preprocessor.prediction(from: MLDictionaryFeatureProvider(
        dictionary: ["audio_signal": audio, "audio_length": length]
      ))
      guard let melValues = mel.featureValue(for: "mel")?.multiArrayValue,
        let melLength = mel.featureValue(for: "mel_length")?.multiArrayValue
      else { throw Unusable() }
      let output = try models.encoder.prediction(from: MLDictionaryFeatureProvider(
        dictionary: ["mel": melValues, "mel_length": melLength]
      ))
      guard let encoded = output.featureValue(for: "encoder")?.multiArrayValue,
        let encodedLength = output.featureValue(for: "encoder_length")?.multiArrayValue,
        encoded.dataType == .float32, encoded.shape.count == 3, encoded.shape[1].intValue == 1024
      else { throw Unusable() }
      let count = min(encodedLength[0].intValue, encoded.shape[2].intValue)
      guard count > 0 else { throw Unusable() }
      let transposed = try MLMultiArray(shape: [1, NSNumber(value: count), 1024], dataType: .float32)
      let from = encoded.strides.map(\.intValue), to = transposed.strides.map(\.intValue)
      let source = encoded.dataPointer.bindMemory(to: Float.self, capacity: encoded.shape[2].intValue * from[2])
      let target = transposed.dataPointer.bindMemory(to: Float.self, capacity: count * to[1])
      for frame in 0..<count {
        for k in 0..<1024 { target[frame * to[1] + k * to[2]] = source[k * from[1] + frame * from[2]] }
      }
      return (transposed, count)
    }

    private struct State {
      let out: [Float]
      let h: MLMultiArray
      let c: MLMultiArray
    }

    /// One call's caches. Encoder frames are made once per 15 seconds of audio; each run is
    /// scored on the frames of a few words around it, and rows are shared between casings.
    private final class Scorer {
      struct Variant {
        let text: String
        let tokens: [Int]
        var language: Double
        let extraTokens: Int
      }

      struct Run {
        fileprivate let window: Window
        fileprivate let prior: [Int]
        fileprivate let heard: [Int]
        var variants: [Variant]
      }

      private struct Chunk {
        let samples: Range<Int>
        let words: Range<Int>
      }

      fileprivate struct Window: Hashable {
        let chunk: Int
        let words: Range<Int>
      }

      private let words: [Word]
      private let samples: [Float]
      private let models: VocabularyAudioModels
      private let joint: MLModel
      private let deadline: ContinuousClock.Instant
      private let pieces: [String: Int]
      private let longestPiece: Int

      private var chunks: [Chunk] = []
      private var chunkOfRun: [Range<Int>: Int] = [:]
      private var encoded: [Int: (frames: MLMultiArray, count: Int)] = [:]
      private var states: [[Int]: State] = [:]
      private var rows: [Window: [[Int]: [Float]]] = [:]
      private var slices: [Window: (frames: MLMultiArray, count: Int)] = [:]
      private var bases: [Window: Double] = [:]
      private var spelling: [[Int]: [Float]] = [:]

      init(
        words: [Word], samples: [Float], models: VocabularyAudioModels, joint: MLModel,
        deadline: ContinuousClock.Instant
      ) {
        self.words = words
        self.samples = samples
        self.models = models
        self.joint = joint
        self.deadline = deadline
        pieces = Dictionary(
          models.vocabulary.filter { $0.key < VocabularyAudioCheck.blank }.map { ($0.value, $0.key) },
          uniquingKeysWith: min
        )
        longestPiece = pieces.keys.map(\.unicodeScalars.count).max() ?? 0
      }

      private func context(of run: Range<Int>) -> Range<Int> {
        max(0, run.lowerBound - VocabularyAudioCheck.context)
          ..< min(words.count, run.upperBound + VocabularyAudioCheck.context)
      }

      /// Fixes each run's 15 seconds in text order, so results do not depend on scoring order.
      func plan(_ runs: [Range<Int>]) {
        for run in runs.sorted(by: { ($0.lowerBound, $0.count) < ($1.lowerBound, $1.count) }) {
          let needed = context(of: run)
          if let last = chunks.indices.last, chunks[last].words.lowerBound <= needed.lowerBound,
            chunks[last].words.upperBound >= needed.upperBound
          {
            chunkOfRun[run] = last
            continue
          }
          let range = VocabularyAudioCheck.window(around: words[run], sampleCount: samples.count)
          var inside = words.indices
          if range.count < samples.count {
            let start = Double(range.lowerBound) / 16_000, end = Double(range.upperBound) / 16_000
            let first = words.firstIndex { $0.startTime >= start } ?? run.lowerBound
            let after = words.lastIndex { $0.endTime <= end }.map { $0 + 1 } ?? needed.upperBound
            inside = min(first, run.lowerBound)..<max(after, run.upperBound)
          }
          chunks.append(Chunk(samples: range, words: inside))
          chunkOfRun[run] = chunks.count - 1
        }
      }

      /// The token sequences of each run's casings and what the recognizer's spelling habits
      /// say of them, which needs no audio. nil when no casing can be written.
      func prepare(_ wanted: [(Range<Int>, String)]) throws -> [Run?] {
        var runs = wanted.map { run, term -> Run? in
          guard let index = chunkOfRun[run] else { return nil }
          let window = Window(chunk: index, words: context(of: run).clamped(to: chunks[index].words))
          let prior = words[chunks[index].words.lowerBound..<window.words.lowerBound]
            .flatMap(\.tokens)
          let heard = words[window.words].flatMap(\.tokens)
          var tail: [Int] = []
          for id in words[run.upperBound - 1].tokens.reversed() {
            guard let piece = models.vocabulary[id], !piece.isEmpty,
              piece.unicodeScalars.allSatisfy({ scalar in VocabularyAudioPick.punctuation.contains(scalar) })
            else { break }
            tail.insert(id, at: 0)
          }
          var variants: [Variant] = []
          var tried = Set<[Int]>()
          for text in VocabularyAudioPick.variants(of: term) {
            let parts = text.split(separator: " ").map {
              VocabularyAudioCheck.tokenize(String($0), pieces: pieces, longest: longestPiece)
            }
            guard !parts.contains(nil) else { continue }
            var tokens = words[window.words.lowerBound..<run.lowerBound].flatMap(\.tokens)
            tokens += parts.flatMap { $0 ?? [] } + tail
            tokens += words[run.upperBound..<window.words.upperBound].flatMap(\.tokens)
            guard tried.insert(tokens).inserted else { continue }
            variants.append(Variant(
              text: text, tokens: tokens, language: 0, extraTokens: tokens.count - heard.count
            ))
          }
          return variants.isEmpty ? nil : Run(
            window: window, prior: prior, heard: heard, variants: variants
          )
        }
        var missing: [[Int]] = []
        var seen = Set<[Int]>()
        for run in runs.compactMap({ $0 }) {
          for tokens in [run.heard] + run.variants.map(\.tokens) {
            for length in 0..<tokens.count {
              let prefix = run.prior + tokens[0..<length]
              if spelling[prefix] == nil, seen.insert(prefix).inserted { missing.append(prefix) }
            }
          }
        }
        let silent = try MLMultiArray(shape: [1, 1, 1024], dataType: .float32)
        silent.dataPointer.bindMemory(to: Float.self, capacity: 1024)
          .initialize(repeating: 0, count: 1024)
        for (prefix, row) in zip(missing, try joined(missing, frames: silent, count: 1)) {
          spelling[prefix] = row
        }
        for i in runs.indices {
          guard var run = runs[i] else { continue }
          let heard = language(run.heard, after: run.prior)
          for v in run.variants.indices {
            run.variants[v].language = language(run.variants[v].tokens, after: run.prior) - heard
          }
          runs[i] = run
        }
        return runs
      }

      /// Drops what only the finished group needed, so memory does not grow with the recording.
      func release() {
        rows.removeAll()
        slices.removeAll()
        bases.removeAll()
        if states.count > 2_000 {
          states.removeAll()
          spelling.removeAll()
        }
      }

      /// The casing the audio likes best, and its difference from what was heard.
      func evidence(
        for run: Run
      ) throws -> (evidence: VocabularyAudioPick.Evidence, variant: String) {
        try check()
        let audio = try slice(run.window)
        // One pass over every new prefix, so the joint's fixed batches are filled.
        try fill(
          [run.heard] + run.variants.map(\.tokens), after: run.prior, window: run.window,
          audio: audio
        )
        let base: Double
        if let found = bases[run.window] {
          base = found
        } else {
          base = try likelihood(run.heard, after: run.prior, window: run.window, audio: audio)
          bases[run.window] = base
        }
        var best = run.variants[0]
        var delta = -Double.infinity
        for variant in run.variants {
          let value = try likelihood(
            variant.tokens, after: run.prior, window: run.window, audio: audio
          ) - base
          if value > delta {
            delta = value
            best = variant
          }
        }
        return (
          .init(delta: delta, language: best.language, extraTokens: best.extraTokens), best.text
        )
      }

      private func check() throws {
        try Task.checkCancellation()
        if ContinuousClock.now > deadline { throw Overrun() }
      }

      /// The encoder frames from the first kept word to the first word left out.
      private func slice(_ window: Window) throws -> (frames: MLMultiArray, count: Int) {
        if let found = slices[window] { return found }
        let chunk = chunks[window.chunk]
        let full: (frames: MLMultiArray, count: Int)
        if let found = encoded[window.chunk] {
          full = found
        } else {
          full = try VocabularyAudioCheck.frames(samples[chunk.samples], models: models)
          encoded[window.chunk] = full
        }
        let offset = Double(chunk.samples.lowerBound) / 16_000
        func frame(_ word: Int) -> Int {
          Int(((words[word].startTime - offset) / VocabularyAudioCheck.secondsPerFrame).rounded())
        }
        let from = window.words.lowerBound <= chunk.words.lowerBound
          ? 0 : min(max(0, frame(window.words.lowerBound)), full.count - 1)
        let to = window.words.upperBound >= chunk.words.upperBound
          ? full.count : min(max(from + 1, frame(window.words.upperBound)), full.count)
        let count = to - from
        let part = try MLMultiArray(shape: [1, NSNumber(value: count), 1024], dataType: .float32)
        let source = full.frames.dataPointer.bindMemory(to: Float.self, capacity: full.frames.count)
        let target = part.dataPointer.bindMemory(to: Float.self, capacity: part.count)
        let sourceRow = full.frames.strides[1].intValue, targetRow = part.strides[1].intValue
        for t in 0..<count {
          (target + t * targetRow).update(from: source + (from + t) * sourceRow, count: 1024)
        }
        slices[window] = (part, count)
        return (part, count)
      }

      private func state(_ prefix: ArraySlice<Int>) throws -> State {
        let key = Array(prefix)
        if let found = states[key] { return found }
        let value: State
        if let last = key.last {
          let previous = try state(prefix.dropLast())
          value = try step(last, h: previous.h, c: previous.c)
        } else {
          let h = try MLMultiArray(shape: [2, 1, 640], dataType: .float32)
          let c = try MLMultiArray(shape: [2, 1, 640], dataType: .float32)
          for i in 0..<h.count { h[i] = 0; c[i] = 0 }
          value = try step(VocabularyAudioCheck.blank, h: h, c: c)
        }
        states[key] = value
        return value
      }

      private func step(_ token: Int, h: MLMultiArray, c: MLMultiArray) throws -> State {
        let target = try MLMultiArray(shape: [1, 1], dataType: .int32)
        target[0] = NSNumber(value: token)
        let length = try MLMultiArray(shape: [1], dataType: .int32)
        length[0] = 1
        let result = try models.decoder.prediction(from: MLDictionaryFeatureProvider(
          dictionary: ["targets": target, "target_length": length, "h_in": h, "c_in": c]
        ))
        guard let out = result.featureValue(for: "decoder")?.multiArrayValue,
          let hOut = result.featureValue(for: "h_out")?.multiArrayValue,
          let cOut = result.featureValue(for: "c_out")?.multiArrayValue
        else { throw Unusable() }
        let values = (0..<VocabularyAudioCheck.hiddenSize).map {
          out[[0, $0 as NSNumber, 0]].floatValue
        }
        return State(out: values, h: hOut, c: cOut)
      }

      /// The joint's output after each prefix over these frames, `count * width` values each.
      private func joined(
        _ prefixes: [[Int]], frames: MLMultiArray, count: Int
      ) throws -> [[Float]] {
        let width = VocabularyAudioCheck.outputWidth, batch = VocabularyAudioCheck.batch
        let hidden = VocabularyAudioCheck.hiddenSize
        let predictions = try MLMultiArray(
          shape: [1, NSNumber(value: batch), NSNumber(value: hidden)], dataType: .float32
        )
        var result: [[Float]] = []
        for base in stride(from: 0, to: prefixes.count, by: batch) {
          try check()
          try autoreleasepool {
            let target = predictions.dataPointer.bindMemory(
              to: Float.self, capacity: predictions.count
            )
            target.initialize(repeating: 0, count: predictions.count)
            let row = predictions.strides[1].intValue, column = predictions.strides[2].intValue
            let used = min(batch, prefixes.count - base)
            for u in 0..<used {
              let out = try state(prefixes[base + u][...]).out
              for k in 0..<hidden { target[u * row + k * column] = out[k] }
            }
            let output = try joint.prediction(from: MLDictionaryFeatureProvider(
              dictionary: ["encoder_outputs": frames, "decoder_outputs": predictions]
            ))
            guard let logits = output.featureValue(for: "logits")?.multiArrayValue,
              logits.shape.last?.intValue == width, logits.dataType == .float32
            else { throw Unusable() }
            let from = logits.strides.map(\.intValue)
            let source = logits.dataPointer.bindMemory(to: Float.self, capacity: from[0])
            for u in 0..<used {
              var values = [Float](repeating: 0, count: count * width)
              for t in 0..<count {
                for k in 0..<width {
                  values[t * width + k] = source[t * from[1] + u * from[2] + k * from[3]]
                }
              }
              result.append(values)
            }
          }
        }
        return result
      }

      private func fill(
        _ sequences: [[Int]], after prior: [Int], window: Window,
        audio: (frames: MLMultiArray, count: Int)
      ) throws {
        var seen = Set<[Int]>()
        var missing: [[Int]] = []
        for tokens in sequences {
          for length in 0...tokens.count {
            let prefix = prior + tokens[0..<length]
            if rows[window]?[prefix] == nil, seen.insert(prefix).inserted { missing.append(prefix) }
          }
        }
        let computed = try joined(missing, frames: audio.frames, count: audio.count)
        for (prefix, row) in zip(missing, computed) { rows[window, default: [:]][prefix] = row }
      }

      /// log P(tokens | these frames) after `prior`, summed over every alignment.
      private func likelihood(
        _ tokens: [Int], after prior: [Int], window: Window,
        audio: (frames: MLMultiArray, count: Int)
      ) throws -> Double {
        let prefixes = (0...tokens.count).map { prior + tokens[0..<$0] }
        try fill([tokens], after: prior, window: window, audio: audio)
        try check()
        return VocabularyAudioCheck.forward(
          tokens, rows: prefixes.map { rows[window]![$0]! }, frameCount: audio.count
        )
      }

      /// log P(tokens) after `prior` with the audio switched off and blank left out.
      private func language(_ tokens: [Int], after prior: [Int]) -> Double {
        tokens.indices.reduce(0) { total, i in
          let row = spelling[prior + tokens[0..<i]]!
          return total + Double(row[tokens[i]])
            - VocabularyAudioCheck.logSum(row, 0, VocabularyAudioCheck.blank)
        }
      }
    }

    private static func logSum(_ values: [Float], _ offset: Int, _ count: Int) -> Double {
      var top = -Float.infinity
      for k in 0..<count { top = max(top, values[offset + k]) }
      var sum = 0.0
      for k in 0..<count { sum += exp(Double(values[offset + k] - top)) }
      return Double(top) + log(sum)
    }

    /// The transducer forward pass; `rows[u]` is the joint over all frames after `u` tokens.
    private static func forward(_ tokens: [Int], rows: [[Float]], frameCount: Int) -> Double {
      let length = tokens.count, width = outputWidth
      func add(_ a: Double, _ b: Double) -> Double {
        let high = max(a, b), low = min(a, b)
        return low == -.infinity ? high : high + log1p(exp(low - high))
      }
      var alpha = [Double](repeating: -.infinity, count: (frameCount + 1) * (length + 1))
      alpha[0] = 0
      for t in 0..<frameCount {
        for u in 0...length {
          let value = alpha[t * (length + 1) + u]
          if value == -.infinity { continue }
          let offset = t * width
          let tokenNorm = logSum(rows[u], offset, tokenCount)
          let durationNorm = logSum(rows[u], offset + tokenCount, 5)
          let blankScore = Double(rows[u][offset + blank]) - tokenNorm
          for d in 0..<5 {
            let duration = Double(rows[u][offset + tokenCount + d]) - durationNorm
            let stay = min(t + max(d, 1), frameCount) * (length + 1) + u
            alpha[stay] = add(alpha[stay], value + blankScore + duration)
            if u < length {
              let score = Double(rows[u][offset + tokens[u]]) - tokenNorm
              let next = min(t + d, frameCount) * (length + 1) + u + 1
              alpha[next] = add(alpha[next], value + score + duration)
            }
          }
        }
      }
      return alpha[frameCount * (length + 1) + length]
    }
  }
#endif
