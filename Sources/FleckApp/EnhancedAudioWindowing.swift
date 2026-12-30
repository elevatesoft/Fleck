import Foundation

struct EnhancedAudioWindowPolicy: Equatable, Sendable {
  enum Mode: Equatable, Sendable {
    case singlePass
    case verifiedOverlapWindows
  }

  let mode: Mode
  let sampleRate: Int
  let windowSampleCount: Int
  let overlapSampleCount: Int
  let singlePassRecoverySampleLimit: Int
  let maximumDecodeAttempts: Int

  init(
    mode: Mode,
    sampleRate: Int = 16_000,
    windowSampleCount: Int = 30 * 16_000,
    overlapSampleCount: Int = 4 * 16_000,
    singlePassRecoverySampleLimit: Int = 300 * 16_000,
    maximumDecodeAttempts: Int = 2
  ) {
    let overlap = max(overlapSampleCount, 0)
    self.mode = mode
    self.sampleRate = max(sampleRate, 1)
    self.overlapSampleCount = overlap
    self.windowSampleCount = max(windowSampleCount, overlap * 2 + 1)
    self.singlePassRecoverySampleLimit = max(singlePassRecoverySampleLimit, 0)
    self.maximumDecodeAttempts = max(maximumDecodeAttempts, 1)
  }

  static let singlePass = Self(mode: .singlePass)
  static let verifiedOverlapWindows = Self(mode: .verifiedOverlapWindows)
  static let `default` = singlePass

  var isWindowed: Bool {
    mode == .verifiedOverlapWindows
  }

  func seconds(_ sampleCount: Int) -> TimeInterval {
    TimeInterval(sampleCount) / TimeInterval(sampleRate)
  }
}

struct EnhancedTimedWord: Equatable, Sendable {
  let text: String
  let start: TimeInterval
  let end: TimeInterval

  var normalized: String {
    text.lowercased().filter { $0.isLetter || $0.isNumber }
  }

  var midpoint: TimeInterval {
    (start + end) / 2
  }

  func shifted(by offset: TimeInterval) -> Self {
    Self(text: text, start: start + offset, end: end + offset)
  }
}

struct EnhancedWindowTranscription: Equatable, Sendable {
  let text: String
  let words: [EnhancedTimedWord]?
}

struct EnhancedWindowPartial: Equatable, Sendable {
  let text: String
  let coveredSampleCount: Int
  let windowCount: Int
}

struct EnhancedWindowTranscriptReport: Equatable, Sendable {
  enum Recovery: Equatable, Sendable {
    case timingsUnavailable
    case unverifiedJoin
    case backgroundBacklog
  }

  enum Path: Equatable, Sendable {
    case singlePass
    case overlapWindows
    case singlePassRecovery(Recovery)
  }

  var path: Path
  var windowCount: Int
  var retryCount: Int
  var unverifiedSeamSeconds: [TimeInterval]
  var isComplete: Bool
  var recoverableText: String?
}

enum EnhancedWordGrouping {
  struct Piece: Equatable, Sendable {
    let text: String
    let start: TimeInterval
    let end: TimeInterval
  }

  private static let boundaryMarker = "\u{2581}"
  private static let boundaryCharacters = CharacterSet(charactersIn: "\u{2581} ")

  static func words(
    from pieces: [Piece],
    transcript: String,
    durationSeconds: TimeInterval
  ) -> [EnhancedTimedWord]? {
    var words: [EnhancedTimedWord] = []
    var current: EnhancedTimedWord?
    var boundaryPending = true
    for piece in pieces {
      guard
        piece.start.isFinite,
        piece.end.isFinite,
        piece.start >= 0,
        piece.end >= piece.start,
        piece.end <= durationSeconds + 1
      else { return nil }
      if piece.text.hasPrefix(boundaryMarker) || piece.text.hasPrefix(" ") {
        boundaryPending = true
      }
      let body = piece.text.trimmingCharacters(in: boundaryCharacters)
      guard !body.isEmpty else { continue }
      if boundaryPending || current == nil {
        if let current { words.append(current) }
        current = EnhancedTimedWord(text: body, start: piece.start, end: piece.end)
        boundaryPending = false
      } else if let existing = current {
        current = EnhancedTimedWord(
          text: existing.text + body,
          start: existing.start,
          end: max(existing.end, piece.end)
        )
      }
    }
    if let current { words.append(current) }
    let joined = words.map(\.text).joined().filter { !$0.isWhitespace }
    guard joined == transcript.filter({ !$0.isWhitespace }) else { return nil }
    return words
  }
}

enum EnhancedWindowJoinVerdict: Equatable, Sendable {
  case contiguous
  case quietSeam
  case anchored(wordCount: Int)
  case unverified
}

enum EnhancedWindowJoiner {
  static let anchorTolerance: TimeInterval = 0.4

  struct Result: Equatable, Sendable {
    let words: [EnhancedTimedWord]
    let verdict: EnhancedWindowJoinVerdict
  }

  static func join(
    committed: [EnhancedTimedWord],
    incoming: [EnhancedTimedWord],
    overlapStart: TimeInterval,
    overlapEnd: TimeInterval
  ) -> Result {
    guard overlapEnd > overlapStart else {
      return Result(words: committed + incoming, verdict: .contiguous)
    }
    let firstCommitted = committed.firstIndex { $0.end > overlapStart } ?? committed.count
    let incomingCount = (incoming.lastIndex { $0.start < overlapEnd }).map { $0 + 1 } ?? 0
    let tail = Array(committed[firstCommitted...])
    let head = Array(incoming[..<incomingCount])
    guard !tail.isEmpty, !head.isEmpty else {
      return Result(words: committed + incoming, verdict: .quietSeam)
    }

    let anchors = anchorPairs(tail, head)
    guard anchors.count >= min(2, tail.count, head.count) else {
      let seam = (overlapStart + overlapEnd) / 2
      let kept = committed.filter { $0.midpoint < seam }
      let added = incoming.filter { $0.midpoint >= seam }
      return Result(words: kept + added, verdict: .unverified)
    }
    let seam = (overlapStart + overlapEnd) / 2
    let cut = anchors.min {
      abs(tail[$0.tail].midpoint - seam) < abs(tail[$1.tail].midpoint - seam)
    }!
    let kept = Array(committed[...(firstCommitted + cut.tail)])
    let added = Array(incoming[(cut.head + 1)...])
    return Result(words: kept + added, verdict: .anchored(wordCount: anchors.count))
  }

  private static func anchorPairs(
    _ tail: [EnhancedTimedWord],
    _ head: [EnhancedTimedWord]
  ) -> [(tail: Int, head: Int)] {
    func matches(_ lhs: EnhancedTimedWord, _ rhs: EnhancedTimedWord) -> Bool {
      let key = lhs.normalized
      return !key.isEmpty
        && key == rhs.normalized
        && abs(lhs.start - rhs.start) <= anchorTolerance
    }

    var table = Array(
      repeating: Array(repeating: 0, count: head.count + 1),
      count: tail.count + 1
    )
    for row in stride(from: tail.count - 1, through: 0, by: -1) {
      for column in stride(from: head.count - 1, through: 0, by: -1) {
        table[row][column] =
          matches(tail[row], head[column])
          ? table[row + 1][column + 1] + 1
          : max(table[row + 1][column], table[row][column + 1])
      }
    }

    var pairs: [(tail: Int, head: Int)] = []
    var row = 0
    var column = 0
    while row < tail.count, column < head.count {
      if matches(tail[row], head[column]), table[row][column] == table[row + 1][column + 1] + 1 {
        pairs.append((row, column))
        row += 1
        column += 1
      } else if table[row + 1][column] >= table[row][column + 1] {
        row += 1
      } else {
        column += 1
      }
    }
    return pairs
  }
}

struct EnhancedWindowSession: Equatable, Sendable {
  struct Seam: Equatable, Sendable {
    let index: Int
    let atSeconds: TimeInterval
    let verdict: EnhancedWindowJoinVerdict
  }

  enum Acceptance: Equatable, Sendable {
    case accepted
    case timingsUnavailable
  }

  let policy: EnhancedAudioWindowPolicy
  private(set) var words: [EnhancedTimedWord] = []
  private(set) var coveredSampleCount = 0
  private(set) var windowCount = 0
  private(set) var seams: [Seam] = []
  private(set) var timingsUnavailable = false

  init(policy: EnhancedAudioWindowPolicy) {
    self.policy = policy
  }

  var transcript: String {
    words.map(\.text).joined(separator: " ")
  }

  var unverifiedSeams: [Seam] {
    seams.filter { $0.verdict == .unverified }
  }

  func nextRange(recordedSampleCount: Int, isFinal: Bool) -> Range<Int>? {
    let start = windowCount == 0 ? 0 : max(coveredSampleCount - policy.overlapSampleCount, 0)
    if isFinal {
      guard recordedSampleCount > coveredSampleCount else { return nil }
      return start..<min(start + policy.windowSampleCount, recordedSampleCount)
    }
    let end = start + policy.windowSampleCount
    return recordedSampleCount >= end ? start..<end : nil
  }

  mutating func accept(
    _ transcription: EnhancedWindowTranscription,
    range: Range<Int>
  ) -> Acceptance {
    guard let incoming = transcription.words else {
      timingsUnavailable = true
      return .timingsUnavailable
    }
    let offset = policy.seconds(range.lowerBound)
    let shifted = incoming.map { $0.shifted(by: offset) }
    if windowCount == 0 {
      words = shifted
    } else {
      let result = EnhancedWindowJoiner.join(
        committed: words,
        incoming: shifted,
        overlapStart: offset,
        overlapEnd: policy.seconds(coveredSampleCount)
      )
      words = result.words
      seams.append(Seam(index: windowCount, atSeconds: offset, verdict: result.verdict))
    }
    coveredSampleCount = range.upperBound
    windowCount += 1
    return .accepted
  }
}
