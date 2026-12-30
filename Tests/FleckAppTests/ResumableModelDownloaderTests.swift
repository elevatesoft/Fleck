#if os(macOS) && CLEAN_DICTATION_ENHANCED_CANDIDATE
import Foundation
import Testing

@testable import FleckApp

private final class StubProtocol: URLProtocol, @unchecked Sendable {
  struct Reply {
    var status = 200
    var headers: [String: String] = [:]
    var chunks: [Data] = []
    var failAfterChunks = false
  }

  nonisolated(unsafe) static var handler: (@Sendable (URLRequest) -> Reply)?
  nonisolated(unsafe) static var requests: [URLRequest] = []
  private static let lock = NSLock()

  static func reset(_ handler: @escaping @Sendable (URLRequest) -> Reply) {
    lock.withLock {
      Self.handler = handler
      requests = []
    }
  }

  static var recordedRequests: [URLRequest] { lock.withLock { requests } }

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    let reply = Self.lock.withLock { () -> Reply in
      Self.requests.append(request)
      return Self.handler?(request) ?? Reply(status: 500)
    }
    let response = HTTPURLResponse(
      url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers
    )!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    for chunk in reply.chunks { client?.urlProtocol(self, didLoad: chunk) }
    DispatchQueue.global().asyncAfter(deadline: .now() + 0.15) { [self] in
      if reply.failAfterChunks {
        client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
      } else {
        client?.urlProtocolDidFinishLoading(self)
      }
    }
  }

  override func stopLoading() {}
}

/// Delivers chunks one at a time with a small gap so each chunk arrives as its
/// own `didReceive` callback, like a real network body.
private final class PacedStubProtocol: URLProtocol, @unchecked Sendable {
  nonisolated(unsafe) static var chunks: [Data] = []

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    let chunks = Self.chunks
    let total = chunks.reduce(0) { $0 + $1.count }
    let response = HTTPURLResponse(
      url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
      headerFields: ["Content-Length": "\(total)"]
    )!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    let queue = DispatchQueue(label: "paced-stub")
    var index = 0
    func send() {
      guard index < chunks.count else {
        client?.urlProtocolDidFinishLoading(self)
        return
      }
      client?.urlProtocol(self, didLoad: chunks[index])
      index += 1
      queue.asyncAfter(deadline: .now() + 0.004, execute: send)
    }
    queue.asyncAfter(deadline: .now() + 0.004, execute: send)
  }

  override func stopLoading() {}
}

private func makeDownloader(_ directory: URL) -> ResumableModelDownloader {
  ResumableModelDownloader(directory: directory, sweepsOnInit: false, makeConfiguration: {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [StubProtocol.self]
    return configuration
  })
}

private let remote = URL(string: "https://huggingface.co/test/model/resolve/rev/model.safetensors")!
private let payload = Data((0..<3_000).map { UInt8($0 % 251) })

private func range(of request: URLRequest) -> Int64? {
  request.value(forHTTPHeaderField: "Range")
    .flatMap { $0.replacingOccurrences(of: "bytes=", with: "").dropLast().description }
    .flatMap(Int64.init)
}

@Suite(.serialized)
struct ResumableModelDownloaderTests {
  @Test func killedDownloadResumesFromThePartialInTheDownloadFolder() async throws {
    let directory = TestPaths.temporaryDirectory()
    defer { TestPaths.remove(directory) }
    StubProtocol.reset { _ in
      .init(
        status: 200,
        headers: ["ETag": "\"abc\"", "Content-Length": "3000"],
        chunks: [payload.prefix(1_000)],
        failAfterChunks: true
      )
    }

    await #expect(throws: ModelDownloadError.self) {
      _ = try await makeDownloader(directory).download(from: remote, resumeToken: nil) { _, _ in }
    }

    let first = makeDownloader(directory)
    #expect(first.partialByteCount(for: remote) == 1_000)
    #expect(FileManager.default.fileExists(atPath: first.partialURL(for: remote).path))

    StubProtocol.reset { request in
      let start = range(of: request) ?? 0
      return .init(
        status: start > 0 ? 206 : 200,
        headers: [
          "ETag": "\"abc\"",
          "Content-Range": "bytes \(start)-2999/3000",
        ],
        chunks: [payload.suffix(from: Int(start))]
      )
    }
    let seen = ProgressRecorder()
    let result = try await makeDownloader(directory).download(from: remote, resumeToken: nil) { received, total in
      seen.record(received, total)
    }

    #expect(try Data(contentsOf: result.temporaryURL) == payload)
    #expect(range(of: StubProtocol.recordedRequests[0]) == 1_000)
    #expect(StubProtocol.recordedRequests[0].value(forHTTPHeaderField: "If-Range") == "\"abc\"")
    #expect(seen.firstReceived >= 1_000)
    #expect(!FileManager.default.fileExists(
      atPath: result.temporaryURL.appendingPathExtension("json").path
    ))
  }

  @Test func serverIgnoringRangeRestartsFromZero() async throws {
    let directory = TestPaths.temporaryDirectory()
    defer { TestPaths.remove(directory) }
    StubProtocol.reset { _ in
      .init(status: 200, headers: ["ETag": "\"abc\"", "Content-Length": "3000"], chunks: [payload.prefix(500)], failAfterChunks: true)
    }
    _ = try? await makeDownloader(directory).download(from: remote, resumeToken: nil) { _, _ in }
    StubProtocol.reset { _ in
      .init(status: 200, headers: ["ETag": "\"abc\"", "Content-Length": "3000"], chunks: [payload])
    }

    let result = try await makeDownloader(directory).download(from: remote, resumeToken: nil) { _, _ in }

    #expect(try Data(contentsOf: result.temporaryURL) == payload)
  }

  @Test func unsatisfiableRangeDiscardsThePartialAndRestarts() async throws {
    let directory = TestPaths.temporaryDirectory()
    defer { TestPaths.remove(directory) }
    StubProtocol.reset { _ in
      .init(status: 200, headers: ["ETag": "\"abc\"", "Content-Length": "3000"], chunks: [payload.prefix(700)], failAfterChunks: true)
    }
    _ = try? await makeDownloader(directory).download(from: remote, resumeToken: nil) { _, _ in }
    StubProtocol.reset { request in
      request.value(forHTTPHeaderField: "Range") != nil
        ? .init(status: 416)
        : .init(status: 200, headers: ["Content-Length": "3000"], chunks: [payload])
    }

    let result = try await makeDownloader(directory).download(from: remote, resumeToken: nil) { _, _ in }

    #expect(try Data(contentsOf: result.temporaryURL) == payload)
  }

  @Test func shortBodyIsNotReturnedAsComplete() async throws {
    let directory = TestPaths.temporaryDirectory()
    defer { TestPaths.remove(directory) }
    StubProtocol.reset { _ in
      .init(status: 200, headers: ["Content-Length": "3000"], chunks: [payload.prefix(1_200)])
    }

    await #expect(throws: ModelDownloadError.self) {
      _ = try await makeDownloader(directory).download(from: remote, resumeToken: nil) { _, _ in }
    }
    #expect(makeDownloader(directory).partialByteCount(for: remote) == 1_200)
  }

  @Test func orphansAndStalePartialsAreRemovedAndFreshOnesKept() throws {
    let directory = TestPaths.temporaryDirectory()
    defer { TestPaths.remove(directory) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let downloader = makeDownloader(directory)
    let orphan = directory.appendingPathComponent("orphan.part")
    try Data([1]).write(to: orphan)
    let stale = directory.appendingPathComponent("stale.part")
    try Data([1]).write(to: stale)
    try Data("{}".utf8).write(to: stale.appendingPathExtension("json"))
    let old = Date().addingTimeInterval(-ResumableModelDownloader.staleAfter - 60)
    try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: stale.path)
    try FileManager.default.setAttributes(
      [.modificationDate: old], ofItemAtPath: stale.appendingPathExtension("json").path
    )
    let fresh = directory.appendingPathComponent("fresh.part")
    try Data([1]).write(to: fresh)
    try Data("{}".utf8).write(to: fresh.appendingPathExtension("json"))

    downloader.removeStalePartials()

    #expect(!FileManager.default.fileExists(atPath: orphan.path))
    #expect(!FileManager.default.fileExists(atPath: stale.path))
    #expect(FileManager.default.fileExists(atPath: fresh.path))
  }

  @Test func partialForADifferentURLIsNotReused() async throws {
    let directory = TestPaths.temporaryDirectory()
    defer { TestPaths.remove(directory) }
    let other = URL(string: "https://huggingface.co/test/model/resolve/rev/other.bin")!
    StubProtocol.reset { _ in
      .init(status: 200, headers: ["Content-Length": "3000"], chunks: [payload.prefix(900)], failAfterChunks: true)
    }
    _ = try? await makeDownloader(directory).download(from: other, resumeToken: nil) { _, _ in }

    #expect(makeDownloader(directory).partialByteCount(for: remote) == 0)
    #expect(makeDownloader(directory).partialByteCount(for: other) == 900)
  }

  @Test func completePartialIsReturnedWithoutANetworkCall() async throws {
    let directory = TestPaths.temporaryDirectory()
    defer { TestPaths.remove(directory) }
    StubProtocol.reset { _ in
      .init(status: 200, headers: ["ETag": "\"abc\"", "Content-Length": "3000"], chunks: [payload], failAfterChunks: true)
    }
    _ = try? await makeDownloader(directory).download(from: remote, resumeToken: nil) { _, _ in }
    StubProtocol.reset { _ in .init(status: 500) }

    let result = try await makeDownloader(directory).download(from: remote, resumeToken: nil) { _, _ in }

    #expect(try Data(contentsOf: result.temporaryURL) == payload)
    #expect(StubProtocol.recordedRequests.isEmpty)
  }

  @Test func secondWriterOnTheSamePartialIsRefused() async throws {
    let directory = TestPaths.temporaryDirectory()
    defer { TestPaths.remove(directory) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let downloader = makeDownloader(directory)
    let descriptor = open(downloader.partialURL(for: remote).path, O_RDWR | O_CREAT, 0o600)
    #expect(flock(descriptor, LOCK_EX | LOCK_NB) == 0)
    defer { close(descriptor) }
    StubProtocol.reset { _ in .init(status: 200, headers: ["Content-Length": "3000"], chunks: [payload]) }

    await #expect(throws: ModelDownloadError.failed("This model is already downloading.")) {
      _ = try await downloader.download(from: remote, resumeToken: nil) { _, _ in }
    }
  }

  @Test func changedValidatorOnResumeRestartsFromZero() async throws {
    let directory = TestPaths.temporaryDirectory()
    defer { TestPaths.remove(directory) }
    StubProtocol.reset { _ in
      .init(status: 200, headers: ["ETag": "\"old\"", "Content-Length": "3000"], chunks: [payload.prefix(800)], failAfterChunks: true)
    }
    _ = try? await makeDownloader(directory).download(from: remote, resumeToken: nil) { _, _ in }
    StubProtocol.reset { request in
      let start = range(of: request) ?? 0
      return start > 0
        ? .init(status: 206, headers: ["ETag": "\"new\"", "Content-Range": "bytes \(start)-2999/3000"], chunks: [payload.suffix(from: Int(start))])
        : .init(status: 200, headers: ["ETag": "\"new\"", "Content-Length": "3000"], chunks: [payload])
    }

    let result = try await makeDownloader(directory).download(from: remote, resumeToken: nil) { _, _ in }

    #expect(try Data(contentsOf: result.temporaryURL) == payload)
  }

  @Test func plantedSymlinkIsNotFollowedOrTruncated() async throws {
    let directory = TestPaths.temporaryDirectory()
    defer { TestPaths.remove(directory) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let victim = directory.appendingPathComponent("victim.txt")
    try Data("keep".utf8).write(to: victim)
    let downloader = makeDownloader(directory)
    try FileManager.default.createSymbolicLink(at: downloader.partialURL(for: remote), withDestinationURL: victim)
    StubProtocol.reset { _ in .init(status: 200, headers: ["Content-Length": "3000"], chunks: [payload]) }

    _ = try? await downloader.download(from: remote, resumeToken: nil) { _, _ in }

    #expect(try String(contentsOf: victim, encoding: .utf8) == "keep")
  }

  @Test func progressIsThrottledAndFinishesAtTheTotalBytes() async throws {
    let directory = TestPaths.temporaryDirectory()
    defer { TestPaths.remove(directory) }
    let large = Data((0..<(1 << 20)).map { UInt8($0 % 251) })
    let chunkSize = 16_384
    let chunks = stride(from: 0, to: large.count, by: chunkSize).map {
      large.subdata(in: $0..<min($0 + chunkSize, large.count))
    }
    PacedStubProtocol.chunks = chunks
    let downloader = ResumableModelDownloader(
      directory: directory, sweepsOnInit: false,
      makeConfiguration: {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PacedStubProtocol.self]
        return configuration
      }
    )
    let seen = ProgressLog()

    let result = try await downloader.download(from: remote, resumeToken: nil) { received, total in
      seen.record(received, total)
    }

    #expect(try Data(contentsOf: result.temporaryURL) == large)
    let reports = seen.reports
    #expect(reports.count <= 8, "64 paced chunks must not report 64 times")
    #expect(reports.count >= 1)
    #expect(reports.last == Int64(large.count))
    #expect(zip(reports, reports.dropFirst()).allSatisfy { $0 <= $1 })
  }

  @Test func bufferedWritesKeepASmallPartialDurableAfterAFailure() async throws {
    let directory = TestPaths.temporaryDirectory()
    defer { TestPaths.remove(directory) }
    let body = Data((0..<900_000).map { UInt8($0 % 253) })
    let chunks = stride(from: 0, to: body.count, by: 100_000).map {
      body.subdata(in: $0..<min($0 + 100_000, body.count))
    }
    StubProtocol.reset { _ in
      .init(
        status: 200,
        headers: ["Content-Length": "1200000"],
        chunks: chunks,
        failAfterChunks: true
      )
    }

    await #expect(throws: ModelDownloadError.self) {
      _ = try await makeDownloader(directory).download(from: remote, resumeToken: nil) { _, _ in }
    }

    #expect(makeDownloader(directory).partialByteCount(for: remote) == 900_000)
  }

  @Test func failedBlockWriteDiscardsTheBufferAndLeavesAResumablePartial() async throws {
    let directory = TestPaths.temporaryDirectory()
    defer { TestPaths.remove(directory) }
    let blockSize = 1 << 20
    let body = Data((0..<(3 * blockSize)).map { UInt8($0 % 251) })
    let chunks = stride(from: 0, to: body.count, by: 65_536).map {
      body.subdata(in: $0..<min($0 + 65_536, body.count))
    }
    PacedStubProtocol.chunks = chunks
    let attempts = WriteAttempts(failingAfter: 123_456)
    let downloader = ResumableModelDownloader(
      directory: directory, sweepsOnInit: false,
      makeConfiguration: {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PacedStubProtocol.self]
        return configuration
      },
      writeBlock: attempts.write
    )

    await #expect(throws: ModelDownloadError.self) {
      _ = try await downloader.download(from: remote, resumeToken: nil) { _, _ in }
    }

    #expect(attempts.writes == 2, "the second block write must fail part-way")
    let partURL = makeDownloader(directory).partialURL(for: remote)
    let partial = try Data(contentsOf: partURL)
    #expect(partial.count == blockSize, "the partial must end at the last durable byte")
    #expect(partial == body.prefix(blockSize), "no byte may be written into the partial twice")

    StubProtocol.reset { request in
      let start = range(of: request) ?? 0
      return .init(
        status: start > 0 ? 206 : 200,
        headers: [
          "ETag": "\"v1\"",
          "Content-Length": "\(body.count)",
          "Content-Range": "bytes \(start)-\(body.count - 1)/\(body.count)",
        ],
        chunks: [body.suffix(from: Int(start))]
      )
    }
    let result = try await makeDownloader(directory).download(from: remote, resumeToken: nil) { _, _ in }

    #expect(range(of: StubProtocol.recordedRequests[0]) == Int64(blockSize))
    #expect(try Data(contentsOf: result.temporaryURL) == body)
  }
}

private final class ProgressRecorder: @unchecked Sendable {
  private let lock = NSLock()
  private var first: Int64?

  func record(_ received: Int64, _ total: Int64) {
    lock.withLock { if first == nil { first = received } }
  }

  var firstReceived: Int64 { lock.withLock { first ?? 0 } }
}

private final class ProgressLog: @unchecked Sendable {
  private let lock = NSLock()
  private var recorded: [Int64] = []

  func record(_ received: Int64, _ total: Int64) {
    lock.withLock { recorded.append(received) }
  }

  var reports: [Int64] { lock.withLock { recorded } }
}

/// Writes the first block, then a short write that throws mid-block, like a
/// `FileHandle` write that runs out of space part-way through the buffer.
private final class WriteAttempts: @unchecked Sendable {
  private let lock = NSLock()
  private let failingAfter: Int
  private var count = 0

  init(failingAfter: Int) { self.failingAfter = failingAfter }

  var writes: Int { lock.withLock { count } }

  func write(_ handle: FileHandle, _ data: Data) throws {
    let attempt = lock.withLock { () -> Int in
      count += 1
      return count
    }
    guard attempt > 1 else {
      try handle.write(contentsOf: data)
      return
    }
    try handle.write(contentsOf: data.prefix(failingAfter))
    throw CocoaError(.fileWriteOutOfSpace)
  }
}
#endif
