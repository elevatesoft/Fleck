import Foundation

enum DictationDeadlineExceeded: Error {
  case expired
}

struct UntranscribedDictationRecording: Error, Sendable {
  let samples: [Float]
  let sampleRate: Int
}

@MainActor
func runWithinDictationDeadline<Value: Sendable>(
  _ deadline: ContinuousClock.Instant,
  clock: DictationClock,
  operation: @escaping @MainActor () async throws -> Value
) async throws -> Value {
  try Task.checkCancellation()
  let delay = clock.now().duration(to: deadline)
  return try await runWithinDictationDeadline(after: delay, operation: operation)
}

@MainActor
func runWithinDictationDeadline<Value: Sendable>(
  after delay: Duration,
  finishOnCancellation: Bool = false,
  operation: @escaping @MainActor () async throws -> Value
) async throws -> Value {
  try Task.checkCancellation()
  guard delay > .zero else { throw DictationDeadlineExceeded.expired }

  let (replies, reply) = AsyncStream<Result<Value, Error>>.makeStream(
    bufferingPolicy: .bufferingOldest(1)
  )
  let work = Task { @MainActor in
    do {
      let value = try await operation()
      reply.yield(.success(value))
    } catch {
      reply.yield(.failure(error))
    }
  }
  let timer = Task {
    guard (try? await Task.sleep(for: delay)) != nil else { return }
    reply.yield(.failure(DictationDeadlineExceeded.expired))
  }
  defer {
    reply.finish()
    timer.cancel()
    work.cancel()
  }
  let completion = Task {
    var iterator = replies.makeAsyncIterator()
    return await iterator.next()
  }
  let result = await withTaskCancellationHandler {
    await completion.value
  } onCancel: {
    work.cancel()
    if finishOnCancellation { reply.finish() }
  }
  try Task.checkCancellation()
  guard let result else { throw CancellationError() }
  return try result.get()
}

@MainActor
final class DictationAudioRetry {
  private let deadline: ContinuousClock.Instant
  private let clock: DictationClock
  private var samples: [Float]?
  private var expiry: Task<Void, Never>?

  init(samples: [Float], lifetime: Duration = .seconds(45), clock: DictationClock = .live) {
    self.samples = samples
    self.clock = clock
    deadline = clock.now().advanced(by: lifetime)
    expiry = Task { @MainActor [weak self] in
      guard (try? await Task.sleep(for: lifetime)) != nil else { return }
      self?.discard()
    }
  }

  var isAvailable: Bool { samples?.isEmpty == false && clock.now() < deadline }

  func take() -> [Float]? {
    guard isAvailable else { discard(); return nil }
    let retained = samples
    discard()
    return retained
  }

  func discard() {
    samples = nil
    expiry?.cancel()
    expiry = nil
  }
}

@MainActor
struct DictationRecognitionRetry {
  let audio: DictationAudioRetry
  private let isReady: @MainActor () -> Bool
  private let transcribe: @MainActor (DictationAudioRetry) async throws -> String?

  init(
    audio: DictationAudioRetry,
    isReady: @escaping @MainActor () -> Bool = { true },
    transcribe: @escaping @MainActor (DictationAudioRetry) async throws -> String?
  ) {
    self.audio = audio
    self.isReady = isReady
    self.transcribe = transcribe
  }

  var canStart: Bool { isReady() }

  func run() async throws -> String? {
    guard audio.isAvailable else { audio.discard(); return nil }
    guard canStart else { return nil }
    defer { audio.discard() }
    let cutoff = ContinuousClock().now.advanced(by: .seconds(45))
    return try await runWithinDictationDeadline(cutoff, clock: .live) {
      try await transcribe(audio)
    }
  }
}
