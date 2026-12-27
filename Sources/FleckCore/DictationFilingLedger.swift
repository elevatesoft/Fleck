import CryptoKit
import Foundation

public struct DictationFilingInsertion: Codable, Equatable, Sendable {
  public let noteID: UUID
  public let noteRevision: UInt64
  public let location: Int
  public let length: Int
  public let digest: String

  public init(noteID: UUID, noteRevision: UInt64, location: Int, length: Int, digest: String) {
    self.noteID = noteID
    self.noteRevision = noteRevision
    self.location = location
    self.length = length
    self.digest = digest
  }
}

public struct DictationFilingCommit: Codable, Equatable, Sendable {
  public enum State: String, Codable, Sendable {
    case committed
    case undone
  }

  public struct Review: Codable, Equatable, Sendable {
    public let textLength: Int
    public let textDigest: String

    public init(textLength: Int, textDigest: String) {
      self.textLength = textLength
      self.textDigest = textDigest
    }
  }

  public let captureID: UUID
  public var state: State
  public let inputDigest: String
  public let review: Review?
  fileprivate let originalInsertions: [DictationFilingInsertion]
  fileprivate var reviewMove: DictationFilingInsertion?

  private enum CodingKeys: String, CodingKey {
    case captureID, state, inputDigest, review, reviewMove
    case originalInsertions = "insertions"
  }

  public init(
    captureID: UUID,
    state: State = .committed,
    inputDigest: String,
    insertions: [DictationFilingInsertion],
    review: Review? = nil
  ) {
    self.captureID = captureID
    self.state = state
    self.inputDigest = inputDigest
    self.originalInsertions = insertions
    self.review = review
  }

  public var insertions: [DictationFilingInsertion] {
    guard let reviewMove else { return originalInsertions }
    return [reviewMove] + originalInsertions.dropFirst().map { insertion in
      guard insertion.noteID == reviewMove.noteID else { return insertion }
      return DictationFilingInsertion(
        noteID: insertion.noteID, noteRevision: reviewMove.noteRevision,
        location: insertion.location, length: insertion.length, digest: insertion.digest
      )
    }
  }

  public var canMoveReview: Bool {
    state == .committed && review != nil && reviewMove == nil
  }

  public func movingReview(to insertion: DictationFilingInsertion) -> Self? {
    guard canMoveReview else { return nil }
    var moved = self
    moved.reviewMove = insertion
    return moved
  }
}

public struct DictationFilingLedger: Codable, Equatable, Sendable {
  public let version: Int
  public var commits: [DictationFilingCommit]

  public init(commits: [DictationFilingCommit] = []) {
    version = 1
    self.commits = commits
  }

  public var isValid: Bool {
    guard version == 1, Set(commits.map(\.captureID)).count == commits.count else {
      return false
    }
    return commits.allSatisfy { commit in
      let original = commit.originalInsertions
      guard Self.isDigest(commit.inputDigest), (1...8).contains(original.count),
        Self.validInsertions(original), let first = original.first
      else { return false }
      guard let review = commit.review else { return commit.reviewMove == nil }
      guard original.count > 1, Self.isDigest(review.textDigest),
        Self.validReviewInsertion(first, textLength: review.textLength),
        !original.dropFirst().contains(where: { $0.noteID == first.noteID })
      else { return false }
      guard let move = commit.reviewMove else { return true }
      guard move.noteID != first.noteID, move.noteRevision > 0,
        Self.validReviewInsertion(move, textLength: review.textLength),
        Self.validInsertions(commit.insertions)
      else { return false }
      return original.dropFirst().filter { $0.noteID == move.noteID }.allSatisfy {
        $0.noteRevision == move.noteRevision - 1 && $0.location + $0.length <= move.location
      }
    }
  }

  private static func validReviewInsertion(
    _ insertion: DictationFilingInsertion, textLength: Int
  ) -> Bool {
    textLength > 0 && textLength <= insertion.length && insertion.length - textLength <= 2
  }

  private static func validInsertions(_ insertions: [DictationFilingInsertion]) -> Bool {
    let grouped = Dictionary(grouping: insertions, by: \.noteID)
    return grouped.values.allSatisfy { insertions in
      let ordered = insertions.sorted { $0.location < $1.location }
      var end = 0
      return ordered.allSatisfy { insertion in
        guard insertion.location >= end, insertion.length > 0,
          insertion.location <= Int.max - insertion.length,
          insertion.noteRevision == ordered.first?.noteRevision,
          isDigest(insertion.digest)
        else { return false }
        end = insertion.location + insertion.length
        return true
      }
    }
  }

  public static func digest(_ text: String) -> String {
    SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
  }

  public func preserves(_ previous: DictationFilingLedger) -> Bool {
    guard isValid, previous.isValid else { return false }
    let current = Dictionary(uniqueKeysWithValues: commits.map { ($0.captureID, $0) })
    return previous.commits.allSatisfy { prior in
      guard let next = current[prior.captureID],
        next.inputDigest == prior.inputDigest,
        next.originalInsertions == prior.originalInsertions,
        next.review == prior.review,
        prior.reviewMove == nil || next.reviewMove == prior.reviewMove
      else { return false }
      return prior.state == .committed || next == prior
    }
  }

  public func canonicalData() throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return try encoder.encode(self)
  }

  private static func isDigest(_ value: String) -> Bool {
    value.utf8.count == 64 && value.utf8.allSatisfy {
      (48...57).contains($0) || (97...102).contains($0)
    }
  }
}
