import Foundation
import Testing

@testable import FleckCore

@Test func WorkspaceSearchIndexMatchesUnindexedSearchThroughWorkspaceChanges() async throws {
  let date = Date(timeIntervalSince1970: 100)
  let duplicateID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000002"))
  let otherID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000001"))
  let duplicate = Note(id: duplicateID, title: "Mango", body: "Mango second, body hit", modifiedAt: date)
  var notes = [
    Note(id: duplicateID, title: "Mango", body: "Mango first, body hit", modifiedAt: date),
    duplicate,
    Note(id: otherID, title: "Mango", body: "same date; lower ID", modifiedAt: date),
    Note(title: "Mango grove", body: "fruit"),
    Note(title: "Green mango", body: "fruit"),
    Note(title: "ASCII limits", body: String(repeating: "0123456789", count: 28) + "\nMANGO\u{B}\u{C}END"),
    Note(title: "ASCII control boundaries", body: "X\r\nMANGO\0END\u{7F}"),
    Note(title: "Crème brûlée", body: "α 👩‍💻 nai\u{308}ve ß ﬃ İ A\u{301}\u{327} 🇫🇷"),
    Note(title: " \n ", body: "\r\n First café line\r\nfullwidth ＭＡＮＧＯ and ς"),
  ]
  let index = WorkspaceSearchIndex()
  let engine = WorkspaceSearchEngine()
  let queries = [
    " mango ", "nosuchquery", "MÁNGO", "MＡNGO", "cafe", "CRÈME", "naïve", "ss", "s", "ffi",
    "α", "👩", "👩‍💻", "i", "σ", "🇫🇷", "MANGO\u{B}", "X\r\nMANGO", "MANGO\0END", "",
    "\n\t ", "\u{0301}", "mango\u{0}", "END\u{7F}", "body hit",
  ]
  func compare(_ queries: [String], limit: Int = 50) async {
    for query in queries {
      let expected = await engine.search(query: query, in: notes, limit: limit)
      let actual = await index.search(query: query, in: notes, limit: limit)
      #expect(actual == expected, "Exact result/rank/range parity for \(query.debugDescription)")
      #expect(actual.map { Array($0.displayTitle.utf8) } == expected.map { Array($0.displayTitle.utf8) })
      #expect(actual.map { Array($0.snippet.utf8) } == expected.map { Array($0.snippet.utf8) })
    }
  }
  _ = await index.search(query: "", in: notes)
  await compare(queries)
  await compare(["mango"], limit: 2)
  await compare(["mango"], limit: 0)

  notes[1].modifiedAt += 100
  notes[3].folderID = UUID()
  notes[3].revision += 1
  notes[4].title = "New title without the keyword"
  notes[5].body = "edited match; same identity and timestamp"
  notes[7].title = "Cre\u{300}me bru\u{302}le\u{301}e"
  notes[7].body = "α 👩‍💻 naïve ß ﬃ İ A\u{301}\u{327} 🇫🇷"
  notes[8].body = "Moved fallback title\nold title removed"
  notes.remove(at: 2)
  notes.insert(Note(title: "Mango picked today", body: "fresh fruit"), at: 0)
  notes.reverse()
  await compare(queries + ["new title", "edited match", "fallback title"])
  notes.removeAll()
  await compare(["mango", "cafe"])
  notes = [duplicate]
  await compare(["mango"])
}

@Test func WorkspaceSearchInputComparesOnlySearchDependenciesAndExactText() {
  let original = Note(title: "Café", body: "naïve")
  var metadata = original
  metadata.richTextRTF = Data([0, 1, 2])
  metadata.revision += 1
  metadata.folderID = UUID()
  metadata.isPinned.toggle()
  metadata.agentAccess.toggle()
  metadata.tabColorHex = "FF0000"
  metadata.titleFontFamily = "Serif"
  #expect(WorkspaceSearchInput([original]) == WorkspaceSearchInput([metadata]))

  var canonicallyEqual = original
  canonicallyEqual.body = "nai\u{308}ve"
  #expect(original == canonicallyEqual)
  #expect(WorkspaceSearchInput([original]) != WorkspaceSearchInput([canonicallyEqual]))
  canonicallyEqual = original
  canonicallyEqual.title = "Cafe\u{301}"
  #expect(WorkspaceSearchInput([original]) != WorkspaceSearchInput([canonicallyEqual]))
  metadata.modifiedAt += 1
  #expect(WorkspaceSearchInput([original]) != WorkspaceSearchInput([metadata]))
  let second = Note()
  #expect(WorkspaceSearchInput([original, second]) != WorkspaceSearchInput([second, original]))
}

@Test func WorkspaceSearchIndexKeepsASCIIByteMatchesAndSnippetBoundaries() async {
  let controls = String(String.UnicodeScalarView((0...127).compactMap { code in
    code == 13 ? nil : UnicodeScalar(code)
  }))
  let notes = [
    Note(title: "Controls", body: "begin" + controls + "finish"),
    Note(title: "Embedded", body: "foo\u{0}bar foobar foo\u{7F}bar"),
    Note(title: "120", body: String(repeating: "x", count: 116) + "TAIL"),
    Note(title: "121", body: String(repeating: "x", count: 117) + "TAIL"),
    Note(title: "Newlines", body: "start\u{B}MID\u{C}end\nDone"),
  ]
  let index = WorkspaceSearchIndex()
  let legacy = WorkspaceSearchEngine()
  for query in [
    "tail", "xxtail", "xt", "foobar", "foo\u{0}bar", "foo\u{7F}bar", "Z[\\", "@aB",
    "\u{9}\u{A}\u{B}\u{C}\u{E}", "start\u{B}mid", "MID\u{C}end", "end\nDONE", "finish",
  ] {
    let expected = await legacy.search(query: query, in: notes)
    let actual = await index.search(query: query, in: notes)
    #expect(actual == expected, "Literal matching and UTF-16 offsets for \(query.debugDescription)")
  }
}

@Test func WorkspaceSearchIndexKeepsRangesAcrossSparseAndCappedUnicodeMaps() async {
  let plain = "Visit café 👩🏽‍💻 appendix ß and ﬃ.\r\n"
  let notes = [
    Note(title: "Sparse", body: "prefix \(plain)" + String(repeating: "ordinary text ", count: 12) + "needle"),
    Note(title: "Capped", body: String(repeating: plain, count: 135) + "needle 🧪\r\nlast"),
  ]
  let index = WorkspaceSearchIndex()
  let legacy = WorkspaceSearchEngine()
  for query in ["cafe", "👩", "ss", "ffi", "appendix", "needle", "🧪", "🧪\r\nlast", "unmatched"] {
    let expected = await legacy.search(query: query, in: notes)
    let actual = await index.search(query: query, in: notes)
    #expect(actual == expected, "Original grapheme bounds and snippets for \(query.debugDescription)")
    #expect(actual.map { Array($0.snippet.utf8) } == expected.map { Array($0.snippet.utf8) })
  }
}

@Test func WorkspaceSearchIndexRejectsCancelledRequestsAndCanStillRefresh() async {
  let index = WorkspaceSearchIndex()
  let initial = Note(title: "Initial mango")
  let fresh = Note(title: "Fresh mango")
  _ = await index.search(query: "mango", in: [initial])
  let cancelled = await Task {
    withUnsafeCurrentTask { $0?.cancel() }
    return await index.search(query: "mango", in: [fresh])
  }.value
  #expect(cancelled.isEmpty)
  let actual = await index.search(query: "mango", in: [fresh])
  let expected = await WorkspaceSearchEngine().search(query: "mango", in: [fresh])
  #expect(actual == expected)
}

@Test func WorkspaceSearchRanksExactTitleBeforePrefixSubstringAndBody() async {
  let notes = [
    searchNote(
      "00000000-0000-0000-0000-000000000001",
      title: "  CAFÉ  ",
      body: "unrelated body",
      modifiedAt: 400
    ),
    searchNote(
      "00000000-0000-0000-0000-000000000002",
      title: "Café notes",
      body: "unrelated body",
      modifiedAt: 300
    ),
    searchNote(
      "00000000-0000-0000-0000-000000000003",
      title: "Daily Café notes",
      body: "unrelated body",
      modifiedAt: 200
    ),
    searchNote(
      "00000000-0000-0000-0000-000000000004",
      title: "Other title",
      body: "A café appears in the body.",
      modifiedAt: 500
    ),
  ]

  let results = await WorkspaceSearchEngine().search(query: "cafe", in: notes)

  #expect(results.map(\.noteID) == notes.map(\.id))
  #expect(results.map(\.score) == [4, 3, 2, 1])
  #expect(results.map { $0.match.field } == [.title, .title, .title, .body])
}

@Test func WorkspaceSearchFoldsCaseAndDiacriticsButReportsOriginalUTF16Range() async {
  let note = searchNote(
    "00000000-0000-0000-0000-000000000010",
    title: "Crème brûlée",
    body: "α 👩‍💻 naïve and NAIVE",
    modifiedAt: 100
  )

  let titleResult = await WorkspaceSearchEngine().search(query: "CREME", in: [note])
  let bodyResult = await WorkspaceSearchEngine().search(query: "NAIVE", in: [note])

  #expect(titleResult.first?.match.field == .title)
  #expect(titleResult.first?.match.location == 0)
  #expect(titleResult.first?.match.length == "Crème".utf16.count)
  #expect(bodyResult.first?.match.field == .body)
  #expect(bodyResult.first?.match.location == "α 👩‍💻 ".utf16.count)
  #expect(bodyResult.first?.match.length == "naïve".utf16.count)
  #expect(bodyResult.first?.snippet.contains("naïve") == true)
}

@Test func WorkspaceSearchOrdersSameCategoryByRecencyThenUUIDString() async {
  let sameDate = Date(timeIntervalSince1970: 200)
  let notes = [
    searchNote(
      "00000000-0000-0000-0000-000000000002",
      title: "Duplicate",
      body: "body",
      modifiedAt: sameDate
    ),
    searchNote(
      "00000000-0000-0000-0000-000000000003",
      title: "Duplicate",
      body: "body",
      modifiedAt: 300
    ),
    searchNote(
      "00000000-0000-0000-0000-000000000001",
      title: "Duplicate",
      body: "body",
      modifiedAt: sameDate
    ),
  ]

  let results = await WorkspaceSearchEngine().search(query: "duplicate", in: notes)

  #expect(results.map(\.noteID).map(\.uuidString) == [
    "00000000-0000-0000-0000-000000000003",
    "00000000-0000-0000-0000-000000000001",
    "00000000-0000-0000-0000-000000000002",
  ])
}

@Test func WorkspaceSearchHonorsResultLimitAndRejectsEmptyQueries() async {
  let notes = WorkspaceScaleFixtures.notes(count: 10)
  let engine = WorkspaceSearchEngine()

  let limited = await engine.search(query: "synthetic", in: notes, limit: 2)
  let empty = await engine.search(query: " \n\t", in: notes)
  let zero = await engine.search(query: "synthetic", in: notes, limit: 0)
  let negative = await engine.search(query: "synthetic", in: notes, limit: -1)

  #expect(limited.count == 2)
  #expect(empty.isEmpty)
  #expect(zero.isEmpty)
  #expect(negative.isEmpty)
}

@Test func WorkspaceSearchCreatesSingleLineUnicodeSafeBoundedSnippets() async {
  let before = String(repeating: "👩‍💻", count: 65)
  let after = String(repeating: "🧑🏽‍🚀", count: 65)
  let body = before + "\nCafé\n" + after
  let note = searchNote(
    "00000000-0000-0000-0000-000000000020",
    title: "Snippet fixture",
    body: body,
    modifiedAt: 100
  )

  let result = await WorkspaceSearchEngine().search(query: "CAFE", in: [note]).first

  #expect(result?.snippet.hasPrefix("…") == true)
  #expect(result?.snippet.hasSuffix("…") == true)
  #expect(result?.snippet.contains("Café") == true)
  #expect(result?.snippet.contains("\n") == false)
  #expect(result?.snippet.contains("\r") == false)
  #expect(result?.snippet.count ?? .max <= 120)
  #expect(result?.match.location == before.utf16.count + 1)
  #expect(result?.match.length == "Café".utf16.count)
}

@Test func WorkspaceSearchCancellationReturnsNoStalePartialResults() async {
  let notes = WorkspaceScaleFixtures.notes(count: 1_000)
  let task = Task {
    await Task.yield()
    return await WorkspaceSearchEngine().search(query: "synthetic", in: notes, limit: notes.count)
  }

  task.cancel()
  let results = await task.value

  #expect(results.isEmpty)
}

@Test func WorkspaceSearchIsRepeatableAndDoesNotMutateItsSnapshot() async {
  let notes = WorkspaceScaleFixtures.notes(count: 100)
  let original = notes
  let engine = WorkspaceSearchEngine()

  let first = await engine.search(query: "fixture", in: notes, limit: notes.count)
  let second = await engine.search(query: "fixture", in: notes, limit: notes.count)

  #expect(first == second)
  #expect(notes == original)
}

@Test func WorkspaceScaleFixturesContainExactDeterministicSizesAndRequiredCoverage() {
  for count in WorkspaceScaleFixtures.supportedCounts {
    let first = WorkspaceScaleFixtures.notes(count: count)
    let second = WorkspaceScaleFixtures.notes(count: count)

    #expect(first.count == count)
    #expect(first == second)
    #expect(Set(first.map(\.id)).count == count)
    #expect(first.contains { $0.title.contains("Café") })
    #expect(first.contains { $0.title.contains("NAÏVE") })
    #expect(first.contains { $0.title.contains("/") || $0.body.contains("[brackets]") })
    #expect(first.contains { $0.title.isEmpty })
    #expect(first.contains { $0.title == "Duplicate Fixture" })
    #expect(first.contains { $0.body.contains("\n") || $0.body.contains("\r") })
    #expect(first.contains { $0.richTextRTF != nil })
    #expect(first.allSatisfy { $0.body.contains("Synthetic fixture") })
  }
}

@Test func WorkspaceScaleSearchFindsEverySyntheticRecordDeterministically() async {
  let engine = WorkspaceSearchEngine()

  for count in WorkspaceScaleFixtures.supportedCounts {
    let notes = WorkspaceScaleFixtures.notes(count: count)
    let expectedIDs = notes
      .sorted {
        if $0.modifiedAt != $1.modifiedAt { return $0.modifiedAt > $1.modifiedAt }
        return $0.id.uuidString < $1.id.uuidString
      }
      .map(\.id)

    let first = await engine.search(query: "synthetic", in: notes, limit: count)
    let second = await engine.search(query: "synthetic", in: notes, limit: count)

    #expect(first.count == count)
    #expect(first.map(\.noteID) == expectedIDs)
    #expect(first.allSatisfy { $0.match.field == .body && $0.score == 1 })
    #expect(first == second)
  }
}

private func searchNote(
  _ id: String,
  title: String,
  body: String,
  modifiedAt: TimeInterval
) -> Note {
  searchNote(
    id,
    title: title,
    body: body,
    modifiedAt: Date(timeIntervalSince1970: modifiedAt)
  )
}

private func searchNote(
  _ id: String,
  title: String,
  body: String,
  modifiedAt: Date
) -> Note {
  Note(
    id: UUID(uuidString: id)!,
    title: title,
    body: body,
    createdAt: modifiedAt,
    modifiedAt: modifiedAt
  )
}

@Test func WorkspaceSearchBodyMatchRangeLocatesTheFoldedMatchInTheNoteBody() async {
  let body = "α 👩‍💻 first line\r\nsecond CAFÉ line"
  let note = searchNote(
    "00000000-0000-0000-0000-000000000030",
    title: "Unrelated title",
    body: body,
    modifiedAt: 100
  )

  let results = await WorkspaceSearchEngine().search(query: "  cafe \n", in: [note])
  let result = results.first

  #expect(results.count == 1)
  #expect(result?.match.field == .body)
  #expect(
    result?.bodyMatchRange(in: body, query: "  cafe \n")
      == NSRange(
        location: "α 👩‍💻 first line\r\nsecond ".utf16.count,
        length: "CAFÉ".utf16.count
      )
  )
}

@Test func WorkspaceSearchBodyMatchRangeRejectsTitleStaleAndUnaddressableMatches() {
  let titleResult = WorkspaceSearchResult(
    noteID: UUID(),
    displayTitle: "Café",
    snippet: "Café",
    match: WorkspaceSearchMatch(field: .title, location: 0, length: "Café".utf16.count),
    score: 4
  )
  #expect(titleResult.bodyMatchRange(in: "Café", query: "cafe") == nil)

  let bodyResult = WorkspaceSearchResult(
    noteID: UUID(),
    displayTitle: "Note",
    snippet: "cafe",
    match: WorkspaceSearchMatch(field: .body, location: 4, length: 4),
    score: 1
  )
  #expect(
    bodyResult.bodyMatchRange(in: "The cafe here", query: " cafe ")
      == NSRange(location: 4, length: 4)
  )
  #expect(bodyResult.bodyMatchRange(in: "The tea here", query: "cafe") == nil)
  #expect(bodyResult.bodyMatchRange(in: "caf", query: "cafe") == nil)
  #expect(bodyResult.bodyMatchRange(in: "The cafe here", query: " \n\t ") == nil)

  let clusterResult = WorkspaceSearchResult(
    noteID: UUID(),
    displayTitle: "Note",
    snippet: "cafe",
    match: WorkspaceSearchMatch(field: .body, location: 1, length: 4),
    score: 1
  )
  #expect(clusterResult.bodyMatchRange(in: "👨‍👩‍👧cafe", query: "cafe") == nil)
}

@Test func WorkspaceSearchBodyMatchRangeKeepsFoldedExpansionSpansAndRejectsStaleSpans() async {
  let body = "A ß line"
  let note = searchNote(
    "00000000-0000-0000-0000-000000000040",
    title: "Unrelated title",
    body: body,
    modifiedAt: 100
  )

  let results = await WorkspaceSearchEngine().search(query: "s", in: [note])
  let result = results.first

  #expect(results.count == 1)
  #expect(result?.match.field == .body)
  #expect(result?.match.location == 2)
  #expect(result?.match.length == "ß".utf16.count)
  #expect(
    result?.bodyMatchRange(in: body, query: "s") == NSRange(location: 2, length: 1)
  )
  #expect(result?.bodyMatchRange(in: "s A ß", query: "s") == nil)
  #expect(result?.bodyMatchRange(in: "A ☕ line", query: "s") == nil)

  let laterSpan = WorkspaceSearchResult(
    noteID: note.id,
    displayTitle: note.displayTitle,
    snippet: "",
    match: WorkspaceSearchMatch(field: .body, location: 5, length: 1),
    score: 1
  )
  #expect(laterSpan.bodyMatchRange(in: body, query: "s") == nil)
}

@Test func WorkspaceSearchASCIIBodyFindsFirstCaseFoldedHitAcrossLineBreaks() async {
  let engine = WorkspaceSearchEngine()
  let body = "Alpha beta\nGamma needle alpha"
  let note = searchNote(
    "00000000-0000-0000-0000-000000000050",
    title: "Unrelated title",
    body: body,
    modifiedAt: 100
  )

  let start = await engine.search(query: "ALPHA", in: [note])
  #expect(start.count == 1)
  #expect(start.first?.match.field == .body)
  #expect(start.first?.match.location == 0)
  #expect(start.first?.match.length == "Alpha".utf16.count)
  #expect(start.first?.score == 1)
  #expect(start.first?.snippet == "Alpha beta Gamma needle alpha")

  let acrossLines = await engine.search(query: "beta\nGAMMA", in: [note])
  #expect(acrossLines.first?.match.location == "Alpha ".utf16.count)
  #expect(acrossLines.first?.match.length == "beta\nGamma".utf16.count)
  #expect(acrossLines.first?.snippet == "Alpha beta Gamma needle alpha")

  let end = await engine.search(query: "needle", in: [note])
  #expect(end.first?.match.location == "Alpha beta\nGamma ".utf16.count)
  #expect(end.first?.match.length == "needle".utf16.count)
  #expect(
    end.first?.bodyMatchRange(in: body, query: "needle")
      == NSRange(location: "Alpha beta\nGamma ".utf16.count, length: "needle".utf16.count)
  )

  let miss = await engine.search(query: "absent", in: [note])
  #expect(miss.isEmpty)
}

@Test func WorkspaceSearchASCIIBodyPreflightRejectsNonmatchingAndEmptyBodies() async {
  let engine = WorkspaceSearchEngine()
  let empty = searchNote(
    "00000000-0000-0000-0000-000000000051",
    title: "Empty body",
    body: "",
    modifiedAt: 100
  )
  let noHit = searchNote(
    "00000000-0000-0000-0000-000000000052",
    title: "No hit",
    body: "alpha beta gamma",
    modifiedAt: 200
  )
  let endHit = searchNote(
    "00000000-0000-0000-0000-000000000053",
    title: "End hit",
    body: "alpha beta gamma ZETA",
    modifiedAt: 300
  )
  let largeMiss = searchNote(
    "00000000-0000-0000-0000-000000000054",
    title: "Large ASCII",
    body: String(repeating: "alpha beta gamma delta\n", count: 500),
    modifiedAt: 400
  )
  let notes = [empty, noHit, endHit]

  let miss = await engine.search(query: "delta", in: notes)
  let largeMissResult = await engine.search(query: "needle", in: [largeMiss])
  #expect(miss.isEmpty)
  #expect(largeMissResult.isEmpty)

  let hits = await engine.search(query: "zeta", in: notes)
  #expect(hits.map(\.noteID) == [endHit.id])
  #expect(hits.first?.match.location == "alpha beta gamma ".utf16.count)
  #expect(hits.first?.match.length == "ZETA".utf16.count)
}

@Test func WorkspaceSearchASCIIBodyMatchesFoldedNonASCIIQuery() async {
  let engine = WorkspaceSearchEngine()
  let body = "ASCII cafe line"
  let note = searchNote(
    "00000000-0000-0000-0000-000000000055",
    title: "Unrelated title",
    body: body,
    modifiedAt: 100
  )
  let missNote = searchNote(
    "00000000-0000-0000-0000-000000000056",
    title: "Unrelated title",
    body: "ASCII tea line",
    modifiedAt: 100
  )

  let accent = await engine.search(query: "CAFÉ", in: [note])
  #expect(accent.count == 1)
  #expect(accent.first?.match.field == .body)
  #expect(accent.first?.match.location == "ASCII ".utf16.count)
  #expect(accent.first?.match.length == "cafe".utf16.count)
  #expect(accent.first?.snippet == body)
  #expect(
    accent.first?.bodyMatchRange(in: body, query: "CAFÉ")
      == NSRange(location: "ASCII ".utf16.count, length: "cafe".utf16.count)
  )

  let miss = await engine.search(query: "CAFÉ", in: [missNote])
  #expect(miss.isEmpty)
}

@Test func WorkspaceSearchUnicodeBodyKeepsPerGraphemeSpansForExpansionsAndClusters() async {
  let engine = WorkspaceSearchEngine()

  let sharpS = searchNote(
    "00000000-0000-0000-0000-000000000060",
    title: "Unrelated title",
    body: "A Straße end",
    modifiedAt: 100
  )
  let expansion = await engine.search(query: "ss", in: [sharpS])
  #expect(expansion.first?.match.field == .body)
  #expect(expansion.first?.match.location == "A Stra".utf16.count)
  #expect(expansion.first?.match.length == "ß".utf16.count)

  let decomposedBody = "x cafe\u{301} needle"
  let decomposed = searchNote(
    "00000000-0000-0000-0000-000000000061",
    title: "Unrelated title",
    body: decomposedBody,
    modifiedAt: 100
  )
  let accent = await engine.search(query: "CAFÉ", in: [decomposed])
  #expect(accent.first?.match.location == 2)
  #expect(accent.first?.match.length == "cafe\u{301}".utf16.count)
  #expect(accent.first?.snippet == decomposedBody)

  let clusterBody = "👩‍💻 🧑🏽‍🚀 needlé tail"
  let cluster = searchNote(
    "00000000-0000-0000-0000-000000000062",
    title: "Unrelated title",
    body: clusterBody,
    modifiedAt: 100
  )
  let clusterHit = await engine.search(query: "needle", in: [cluster])
  #expect(clusterHit.first?.match.location == "👩‍💻 🧑🏽‍🚀 ".utf16.count)
  #expect(clusterHit.first?.match.length == "needlé".utf16.count)
  #expect(
    clusterHit.first?.bodyMatchRange(in: clusterBody, query: "needle")
      == NSRange(
        location: "👩‍💻 🧑🏽‍🚀 ".utf16.count,
        length: "needlé".utf16.count
      )
  )

  let longUnicode = searchNote(
    "00000000-0000-0000-0000-000000000063",
    title: "Long Unicode",
    body: String(repeating: "αβγ δεζ\n", count: 600),
    modifiedAt: 100
  )
  let longUnicodeMiss = await engine.search(query: "needle", in: [longUnicode])
  #expect(longUnicodeMiss.isEmpty)
}

@Test func WorkspaceSearchReadsCurrentContentForReusedUUIDAndTimestamp() async {
  let engine = WorkspaceSearchEngine()
  let id = "00000000-0000-0000-0000-000000000070"
  let timestamp = Date(timeIntervalSince1970: 1_000)

  let initial = searchNote(
    id,
    title: "First title",
    body: "prefix needle suffix",
    modifiedAt: timestamp
  )
  let found = await engine.search(query: "needle", in: [initial])
  #expect(found.map(\.noteID) == [initial.id])
  #expect(found.first?.match.field == .body)
  #expect(found.first?.match.location == "prefix ".utf16.count)

  let moved = searchNote(
    id,
    title: "First title",
    body: "moved later needle",
    modifiedAt: timestamp
  )
  let movedResult = await engine.search(query: "needle", in: [moved])
  #expect(movedResult.map(\.noteID) == [initial.id])
  #expect(movedResult.first?.match.location == "moved later ".utf16.count)

  let removed = searchNote(
    id,
    title: "First title",
    body: "prefix suffix",
    modifiedAt: timestamp
  )
  let removedResult = await engine.search(query: "needle", in: [removed])
  #expect(removedResult.isEmpty)

  let titleChanged = searchNote(
    id,
    title: "Needle now",
    body: "needle in body",
    modifiedAt: timestamp
  )
  let titleResult = await engine.search(query: "NEEDLE", in: [titleChanged])
  #expect(titleResult.first?.match.field == .title)
  #expect(titleResult.first?.match.location == 0)
  #expect(titleResult.first?.match.length == "Needle".utf16.count)
  #expect(titleResult.first?.score == 3)

  let exactTitle = searchNote(
    id,
    title: "needle",
    body: "body has needle",
    modifiedAt: timestamp
  )
  let exactResult = await engine.search(query: "needle", in: [exactTitle])
  #expect(exactResult.first?.match.field == .title)
  #expect(exactResult.first?.match.location == 0)
  #expect(exactResult.first?.score == 4)
}
