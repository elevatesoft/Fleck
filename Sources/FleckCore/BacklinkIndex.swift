import Foundation

public struct BacklinkSource: Equatable, Identifiable, Sendable {
  public let sourceNoteID: UUID
  public let sourceDisplayTitle: String
  public let sourceFolderID: UUID?
  public let targetNoteID: UUID
  public let excerpt: String
  public let referenceCount: Int
  public let sourceModifiedAt: Date

  public var id: UUID { sourceNoteID }

  public init(
    sourceNoteID: UUID,
    sourceDisplayTitle: String,
    sourceFolderID: UUID?,
    targetNoteID: UUID,
    excerpt: String,
    referenceCount: Int,
    sourceModifiedAt: Date
  ) {
    self.sourceNoteID = sourceNoteID
    self.sourceDisplayTitle = sourceDisplayTitle
    self.sourceFolderID = sourceFolderID
    self.targetNoteID = targetNoteID
    self.excerpt = excerpt
    self.referenceCount = referenceCount
    self.sourceModifiedAt = sourceModifiedAt
  }
}

public struct BacklinkIndex: Equatable, Sendable {
  private let incomingByTarget: [UUID: [BacklinkSource]]

  public init(incomingByTarget: [UUID: [BacklinkSource]] = [:]) {
    self.incomingByTarget = incomingByTarget
  }

  public var isEmpty: Bool { incomingByTarget.isEmpty }

  public func incoming(to targetNoteID: UUID) -> [BacklinkSource] {
    incomingByTarget[targetNoteID] ?? []
  }
}

public actor BacklinkIndexer {
  private struct CachedSource {
    let revision: UInt64
    let body: String
    let links: [NoteLink]
  }

  private struct Source {
    let title: String
    let folderID: UUID?
    let modifiedAt: Date
    let body: String
    let links: [NoteLink]
  }

  private struct Group {
    let firstLink: NoteLink
    var referenceCount: Int
  }

  private var cache: [UUID: CachedSource] = [:]
  private var lastCompletedIndex = BacklinkIndex()

  public init() {}

  public func build(liveNotes: [Note]) async -> BacklinkIndex {
    guard !Task.isCancelled else { return lastCompletedIndex }

    let liveIDs = Set(liveNotes.lazy.map(\.id))
    if cache.keys.contains(where: { !liveIDs.contains($0) }) {
      cache = cache.filter { liveIDs.contains($0.key) }
    }
    var sourcesByID: [UUID: Source] = [:]
    var groupsByTarget: [UUID: [UUID: Group]] = [:]

    for (index, note) in liveNotes.enumerated() {
      if index.isMultiple(of: 64) {
        guard !Task.isCancelled else { return lastCompletedIndex }
        await Task.yield()
        guard !Task.isCancelled else { return lastCompletedIndex }
      }

      let links: [NoteLink]
      if let cached = cache[note.id], cached.revision == note.revision, cached.body == note.body {
        links = cached.links
      } else {
        links = NoteLinkParser.links(in: note.body)
        cache[note.id] = CachedSource(revision: note.revision, body: note.body, links: links)
      }

      if !links.isEmpty || sourcesByID[note.id] != nil {
        sourcesByID[note.id] = Source(
          title: note.displayTitle, folderID: note.folderID,
          modifiedAt: note.modifiedAt, body: note.body, links: links
        )
      }
      for link in links where link.targetNoteID != note.id {
        groupsByTarget[link.targetNoteID, default: [:]][
          note.id, default: Group(firstLink: link, referenceCount: 0)
        ].referenceCount += 1
      }
    }

    guard !Task.isCancelled else { return lastCompletedIndex }

    var incomingByTarget: [UUID: [BacklinkSource]] = [:]
    for (targetID, sourceGroups) in groupsByTarget {
      guard !Task.isCancelled else { return lastCompletedIndex }
      let sources = sourceGroups.compactMap { sourceID, group -> BacklinkSource? in
        guard let source = sourcesByID[sourceID] else { return nil }
        return BacklinkSource(
          sourceNoteID: sourceID,
          sourceDisplayTitle: source.title,
          sourceFolderID: source.folderID,
          targetNoteID: targetID,
          excerpt: NoteLinkParser.excerpt(
            around: group.firstLink.range,
            in: source.body,
            limit: 160,
            parsedLinks: source.links
          ),
          referenceCount: group.referenceCount,
          sourceModifiedAt: source.modifiedAt
        )
      }.sorted { lhs, rhs in
        if lhs.sourceModifiedAt != rhs.sourceModifiedAt {
          return lhs.sourceModifiedAt > rhs.sourceModifiedAt
        }
        return lhs.sourceNoteID < rhs.sourceNoteID
      }
      incomingByTarget[targetID] = sources
    }

    guard !Task.isCancelled else { return lastCompletedIndex }
    let completed = BacklinkIndex(incomingByTarget: incomingByTarget)
    lastCompletedIndex = completed
    return completed
  }
}
