import CryptoKit
import FleckCore
import Foundation

@MainActor
final class DictationLocalCorrections {
  private struct Evidence {
    let historyID: UUID
    let destination: DictationDestination
    let revision: UInt64
    let fingerprint: Set<Data>
    let expires: ContinuousClock.Instant
  }

  private let key = SymmetricKey(size: .bits256)
  private var evidence: [Evidence] = []
  private var expiryTask: Task<Void, Never>?
  private static let capacity = 8
  private static let lifetime = Duration.seconds(1_200)

  func remember(
    _ record: DictationHistoryRecord,
    destination: DictationRoutingCandidate,
    now: ContinuousClock.Instant
  ) {
    guard record.mode == .smartCapture, record.insertionOutcome == .saved,
      record.destination == destination.destination
    else { return }
    let context = fingerprint(record.cleanedTranscript ?? record.rawTranscript)
    guard context.count >= 3 else { return }
    remove(record.id)
    evidence.append(.init(
      historyID: record.id,
      destination: destination.destination,
      revision: destination.contentRevision,
      fingerprint: context,
      expires: now.advanced(by: Self.lifetime)
    ))
    if evidence.count > Self.capacity { evidence.removeFirst() }
    scheduleExpiry(now: now)
  }

  func prioritize(
    _ choices: [DictationRoutingChoice],
    transcript: String,
    candidates: [DictationRoutingCandidate],
    history: [DictationHistoryRecord],
    now: ContinuousClock.Instant
  ) -> [DictationRoutingChoice] {
    purgeDeleted(from: history)
    evidence.removeAll { item in
      item.expires <= now || !candidates.contains {
        $0.destination == item.destination && $0.contentRevision == item.revision
      }
    }
    guard choices.count > 1, !evidence.isEmpty else { return choices }
    let context = fingerprint(transcript)
    let supported = Set(evidence.compactMap { item -> UUID? in
      guard choices.contains(where: { $0.destination == item.destination }) else { return nil }
      let exactPairs = item.fingerprint.intersection(context).count
      guard exactPairs >= 3, exactPairs * 5 >= item.fingerprint.union(context).count * 3
      else { return nil }
      return item.destination.noteID
    })
    guard supported.count == 1, let noteID = supported.first,
      let choice = choices.first(where: { $0.destination.noteID == noteID })
    else { return choices }
    return [choice] + choices.filter { $0.destination.noteID != noteID }
  }

  func remove(_ historyID: UUID) {
    evidence.removeAll { $0.historyID == historyID }
  }

  func purgeDeleted(from history: [DictationHistoryRecord]) {
    evidence.removeAll { item in
      !history.contains {
        $0.id == item.historyID && $0.insertionOutcome == .saved && $0.destination == item.destination
      }
    }
  }

  func removeAll() {
    expiryTask?.cancel()
    expiryTask = nil
    evidence.removeAll()
  }

  private func scheduleExpiry(now: ContinuousClock.Instant) {
    expiryTask?.cancel()
    guard let cutoff = evidence.first?.expires else { return }
    let delay = max(.zero, now.duration(to: cutoff))
    expiryTask = Task { @MainActor [weak self] in
      guard (try? await Task.sleep(for: delay)) != nil, let self else { return }
      self.evidence.removeAll { $0.expires <= cutoff }
      self.scheduleExpiry(now: cutoff)
    }
  }

  private func fingerprint(_ transcript: String) -> Set<Data> {
    guard transcript.utf8.count <= 2_048 else { return [] }
    let words = CleanupLexeme.scan(transcript).filter {
      $0.kind == .word || $0.kind == .han || $0.kind == .number
    }.prefix(32).map(\.canonical)
    return Set(zip(words, words.dropFirst()).map { first, second in
      Data(HMAC<SHA256>.authenticationCode(for: Data("\(first)\u{0}\(second)".utf8), using: key))
    })
  }
}
