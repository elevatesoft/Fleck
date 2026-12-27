#if os(macOS) && CLEAN_DICTATION_ENHANCED_CANDIDATE
  import CryptoKit
  import FleckCore
  import Foundation

  struct ResumableDownloadMetadata: Codable, Equatable, Sendable {
    let remoteURL: URL
    var validator: String?
    var totalBytes: Int64
  }

  final class ResumableModelDownloader: ModelDownloading, @unchecked Sendable {
    static let staleAfter: TimeInterval = 7 * 24 * 60 * 60

    private let directory: URL
    private let makeConfiguration: @Sendable () -> URLSessionConfiguration
    private let requiresPinnedHost: Bool
    private let writeBlock: @Sendable (FileHandle, Data) throws -> Void

    static let defaultWriteBlock: @Sendable (FileHandle, Data) throws -> Void = {
      try $0.write(contentsOf: $1)
    }

    static func defaultDirectory(fileManager: FileManager = .default) -> URL {
      let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        ?? fileManager.temporaryDirectory
      return support
        .appendingPathComponent(FleckProductPaths.canonicalDirectoryName, isDirectory: true)
        .appendingPathComponent("ModelDownloads", isDirectory: true)
    }

    init(
      directory: URL = ResumableModelDownloader.defaultDirectory(),
      requiresPinnedHost: Bool = true,
      sweepsOnInit: Bool = true,
      makeConfiguration: @escaping @Sendable () -> URLSessionConfiguration = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 60
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return configuration
      },
      writeBlock: @escaping @Sendable (FileHandle, Data) throws -> Void =
        ResumableModelDownloader.defaultWriteBlock
    ) {
      self.directory = directory
      self.requiresPinnedHost = requiresPinnedHost
      self.makeConfiguration = makeConfiguration
      self.writeBlock = writeBlock
      if sweepsOnInit {
        let directory = directory
        Task.detached(priority: .utility) {
          _ = ResumableModelDownloader.sweep(directory: directory, keeping: [])
        }
      }
    }

    func sessionProducedResumeToken(for data: Data, remoteURL: URL) -> ModelResumeToken? { nil }

    func partialURL(for remoteURL: URL) -> URL {
      Self.partialURL(for: remoteURL, in: directory)
    }

    private static func partialURL(for remoteURL: URL, in directory: URL) -> URL {
      let digest = SHA256.hash(data: Data(remoteURL.absoluteString.utf8))
      let name = digest.map { String(format: "%02x", $0) }.joined()
      return directory.appendingPathComponent(name + ".part", isDirectory: false)
    }

    private static func metadataURL(for partial: URL) -> URL {
      partial.appendingPathExtension("json")
    }

    func partialByteCount(for remoteURL: URL) -> Int64 {
      let partial = partialURL(for: remoteURL)
      guard Self.metadata(at: Self.metadataURL(for: partial))?.remoteURL == remoteURL else { return 0 }
      return Self.fileSize(partial)
    }

    @discardableResult
    func removeStalePartials(now: Date = Date(), keeping activeRemoteURLs: Set<URL> = []) -> Int {
      Self.sweep(directory: directory, now: now, keeping: activeRemoteURLs)
    }

    @discardableResult
    static func sweep(
      directory: URL,
      now: Date = Date(),
      keeping activeRemoteURLs: Set<URL> = [],
      fileManager: FileManager = .default
    ) -> Int {
      guard let entries = try? fileManager.contentsOfDirectory(
        at: directory,
        includingPropertiesForKeys: [.contentModificationDateKey],
        options: [.skipsHiddenFiles]
      ) else { return 0 }
      let keptNames = Set(activeRemoteURLs.flatMap { remote -> [String] in
        let partial = partialURL(for: remote, in: directory)
        return [partial.lastPathComponent, metadataURL(for: partial).lastPathComponent]
      })
      var removed = 0
      for entry in entries where !keptNames.contains(entry.lastPathComponent) {
        let name = entry.lastPathComponent
        guard name.hasSuffix(".part") || name.hasSuffix(".part.json") else { continue }
        let modified = (try? entry.resourceValues(forKeys: [.contentModificationDateKey]))?
          .contentModificationDate ?? .distantPast
        let partial = name.hasSuffix(".json") ? entry.deletingPathExtension() : entry
        let orphaned = !fileManager.fileExists(atPath: partial.path)
          || !fileManager.fileExists(atPath: metadataURL(for: partial).path)
        guard orphaned || now.timeIntervalSince(modified) > staleAfter else { continue }
        if !fileManager.fileExists(atPath: partial.path) {
          if (try? fileManager.removeItem(at: entry)) != nil { removed += 1 }
        } else if let handle = try? openLocked(partial, create: false) {
          let metadata = metadataURL(for: partial)
          let deleted = (try? fileManager.removeItem(at: partial)) != nil
          if deleted { try? fileManager.removeItem(at: metadata); removed += 1 }
          try? handle.close()
        }
      }
      return removed
    }

    func download(
      from remoteURL: URL,
      resumeToken: ModelResumeToken?,
      progress: @escaping @Sendable (Int64, Int64) -> Void
    ) async throws -> ModelDownloadResult {
      try await download(from: remoteURL, progress: progress, restartsLeft: 1)
    }

    private func download(
      from remoteURL: URL,
      progress: @escaping @Sendable (Int64, Int64) -> Void,
      restartsLeft: Int
    ) async throws -> ModelDownloadResult {
      if requiresPinnedHost {
        guard remoteURL.scheme?.lowercased() == "https",
          remoteURL.host?.lowercased() == "huggingface.co"
        else { throw ModelDownloadError.redirectRejected }
      }
      let fileManager = FileManager.default
      try Self.prepareDirectory(directory, fileManager: fileManager)
      removeStalePartials(keeping: [remoteURL])
      let partial = partialURL(for: remoteURL)
      let metadataFile = Self.metadataURL(for: partial)

      let handle = try Self.openLocked(partial, create: true)
      var handleOwned = true
      defer { if handleOwned { try? handle.close() } }

      var metadata = Self.metadata(at: metadataFile)
      var offset = Self.fileSize(partial)
      if metadata?.remoteURL != remoteURL {
        try? fileManager.removeItem(at: metadataFile)
        do { try handle.truncate(atOffset: 0) } catch {
          throw ModelDownloadError.failed("Could not reset the download file: \(error.localizedDescription)")
        }
        metadata = nil
        offset = 0
      }
      if let metadata, offset > 0, offset == metadata.totalBytes {
        try? fileManager.removeItem(at: metadataFile)
        handleOwned = false
        try? handle.close()
        progress(offset, offset)
        return ModelDownloadResult(temporaryURL: partial, resumeData: nil)
      }

      let delegate = ResumableDownloadDelegate(
        handle: handle,
        existingBytes: offset,
        storedValidator: metadata?.validator,
        progress: progress,
        writeBlock: writeBlock
      )
      handleOwned = false
      let finished: Bool = try await withTaskCancellationHandler {
        let outcome = try await delegate.run(
          remoteURL: remoteURL,
          configuration: makeConfiguration(),
          resumeOffset: offset,
          validator: metadata?.validator
        )
        switch outcome {
        case .restartFromZero:
          return false
        case .started(let validator, let total):
          do {
            let record = ResumableDownloadMetadata(
              remoteURL: remoteURL, validator: validator, totalBytes: total
            )
            try JSONEncoder().encode(record).write(to: metadataFile, options: .atomic)
          } catch {
            delegate.cancel()
            _ = try? await delegate.waitForCompletion()
            throw error
          }
          try await delegate.waitForCompletion()
          return true
        }
      } onCancel: {
        delegate.cancel()
      }

      guard finished else {
        _ = try? await delegate.waitForCompletion()
        try? fileManager.removeItem(at: partial)
        try? fileManager.removeItem(at: metadataFile)
        guard restartsLeft > 0 else {
          throw ModelDownloadError.failed("The server would not resume the download.")
        }
        return try await download(from: remoteURL, progress: progress, restartsLeft: restartsLeft - 1)
      }
      try? fileManager.removeItem(at: metadataFile)
      return ModelDownloadResult(temporaryURL: partial, resumeData: nil)
    }

    private static func prepareDirectory(_ directory: URL, fileManager: FileManager) throws {
      try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      var mutable = directory
      try? mutable.setResourceValues(values)
    }

    private static func openLocked(_ url: URL, create: Bool) throws -> FileHandle {
      let flags = O_RDWR | O_NOFOLLOW | (create ? O_CREAT : 0)
      let descriptor = open(url.path, flags, 0o600)
      guard descriptor >= 0 else {
        throw ModelDownloadError.failed("Could not open the download file: \(String(cString: strerror(errno))).")
      }
      guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
        close(descriptor)
        throw ModelDownloadError.failed("This model is already downloading.")
      }
      return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }

    private static func metadata(at url: URL) -> ResumableDownloadMetadata? {
      guard let data = try? Data(contentsOf: url) else { return nil }
      return try? JSONDecoder().decode(ResumableDownloadMetadata.self, from: data)
    }

    private static func fileSize(_ url: URL) -> Int64 {
      let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
      return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
    }
  }

  enum ResumableStartOutcome: Sendable {
    case started(validator: String?, totalBytes: Int64)
    case restartFromZero
  }

  private final class ResumableDownloadDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private static let writeBlockSize = 1 << 20
    private static let progressInterval: UInt64 = 250_000_000

    private let lock = NSLock()
    private let progress: @Sendable (Int64, Int64) -> Void
    private let storedValidator: String?
    private let writeBlock: @Sendable (FileHandle, Data) throws -> Void
    private var handle: FileHandle?
    private var buffer = Data(capacity: ResumableDownloadDelegate.writeBlockSize)
    private var written: Int64
    private var durableBytes: Int64
    private var lastReportedBytes: Int64
    private var lastReportedAt: UInt64 = 0
    private var totalBytes: Int64 = 0
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var cancelled = false
    private var startContinuation: CheckedContinuation<ResumableStartOutcome, Error>?
    private var completionContinuation: CheckedContinuation<Void, Error>?
    private var completionResult: Result<Void, Error>?
    private var startDelivered = false
    private var resumeOffset: Int64 = 0

    init(
      handle: FileHandle,
      existingBytes: Int64,
      storedValidator: String?,
      progress: @escaping @Sendable (Int64, Int64) -> Void,
      writeBlock: @escaping @Sendable (FileHandle, Data) throws -> Void
    ) {
      self.handle = handle
      self.written = existingBytes
      self.durableBytes = existingBytes
      self.lastReportedBytes = existingBytes
      self.storedValidator = storedValidator
      self.progress = progress
      self.writeBlock = writeBlock
    }

    func run(
      remoteURL: URL,
      configuration: URLSessionConfiguration,
      resumeOffset: Int64,
      validator: String?
    ) async throws -> ResumableStartOutcome {
      self.resumeOffset = resumeOffset
      return try await withCheckedThrowingContinuation { continuation in
        lock.lock()
        startContinuation = continuation
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        self.session = session
        var request = URLRequest(url: remoteURL)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if resumeOffset > 0 {
          request.setValue("bytes=\(resumeOffset)-", forHTTPHeaderField: "Range")
          if let validator { request.setValue(validator, forHTTPHeaderField: "If-Range") }
        }
        let task = session.dataTask(with: request)
        self.task = task
        let alreadyCancelled = cancelled
        lock.unlock()
        if alreadyCancelled {
          deliverStart(.failure(ModelDownloadError.cancelled(resumeData: nil)))
          complete(.failure(ModelDownloadError.cancelled(resumeData: nil)))
        } else {
          task.resume()
        }
      }
    }

    func waitForCompletion() async throws {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
        lock.lock()
        if let result = completionResult {
          lock.unlock()
          continuation.resume(with: result)
        } else {
          completionContinuation = continuation
          lock.unlock()
        }
      }
    }

    func cancel() {
      lock.lock()
      cancelled = true
      let task = self.task
      lock.unlock()
      task?.cancel()
    }

    private func deliverStart(_ result: Result<ResumableStartOutcome, Error>) {
      lock.lock()
      guard !startDelivered, let continuation = startContinuation else { lock.unlock(); return }
      startDelivered = true
      startContinuation = nil
      lock.unlock()
      continuation.resume(with: result)
    }

    private func complete(_ result: Result<Void, Error>) {
      lock.lock()
      try? flushLocked()
      try? handle?.close()
      handle = nil
      if completionResult == nil { completionResult = result }
      let stored = completionResult!
      let continuation = completionContinuation
      completionContinuation = nil
      let session = self.session
      self.session = nil
      lock.unlock()
      continuation?.resume(with: stored)
      session?.finishTasksAndInvalidate()
    }

    /// Appends received bytes to the write buffer and writes whole blocks, so a
    /// 3 GB transfer costs a few thousand writes instead of one per network chunk.
    private func appendLocked(_ data: Data) throws {
      buffer.append(contentsOf: data)
      guard buffer.count >= Self.writeBlockSize, let handle else { return }
      try writeBufferedLocked(handle)
    }

    private func flushLocked() throws {
      guard !buffer.isEmpty, let handle else { return }
      try writeBufferedLocked(handle)
    }

    /// Writes the buffer whole. A failed or short write discards the buffer and
    /// trims the file back to the last durable byte, so no later flush or retry
    /// can append the same bytes a second time; the `.part` stays a true prefix
    /// of the download and its size is the resume offset.
    private func writeBufferedLocked(_ handle: FileHandle) throws {
      let count = Int64(buffer.count)
      do {
        try writeBlock(handle, buffer)
      } catch {
        buffer.removeAll(keepingCapacity: true)
        if (try? handle.offset()) != UInt64(durableBytes) {
          try? handle.truncate(atOffset: UInt64(durableBytes))
          try? handle.seek(toOffset: UInt64(durableBytes))
        }
        throw error
      }
      durableBytes += count
      buffer.removeAll(keepingCapacity: true)
    }

    /// Progress is reported at most four times a second; the last report always
    /// carries the received byte count so the UI reaches its final value.
    private func claimReportLocked(now: UInt64, force: Bool) -> Bool {
      guard written > lastReportedBytes else { return false }
      guard force || lastReportedAt == 0 || now &- lastReportedAt >= Self.progressInterval else {
        return false
      }
      lastReportedAt = now
      lastReportedBytes = written
      return true
    }

    func urlSession(
      _ session: URLSession,
      task: URLSessionTask,
      willPerformHTTPRedirection response: HTTPURLResponse,
      newRequest request: URLRequest,
      completionHandler: @escaping (URLRequest?) -> Void
    ) {
      guard let url = request.url, URLSessionModelDownloader.isAllowedRedirectURL(url) else {
        completionHandler(nil)
        deliverStart(.failure(ModelDownloadError.redirectRejected))
        return
      }
      var forwarded = request
      for header in ["Range", "If-Range", "Accept-Encoding"] {
        if let value = task.originalRequest?.value(forHTTPHeaderField: header) {
          forwarded.setValue(value, forHTTPHeaderField: header)
        }
      }
      completionHandler(forwarded)
    }

    func urlSession(
      _ session: URLSession,
      dataTask: URLSessionDataTask,
      didReceive response: URLResponse,
      completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
      guard let http = response as? HTTPURLResponse else {
        completionHandler(.cancel)
        deliverStart(.failure(ModelDownloadError.failed("The server sent a non-HTTP response.")))
        return
      }
      let validator = http.value(forHTTPHeaderField: "ETag") ?? http.value(forHTTPHeaderField: "Last-Modified")
      switch http.statusCode {
      case 206:
        guard let range = http.value(forHTTPHeaderField: "Content-Range"),
          let parsed = Self.parseContentRange(range), parsed.start == resumeOffset,
          storedValidator == nil || validator == nil || storedValidator == validator
        else {
          completionHandler(.cancel)
          deliverStart(.success(.restartFromZero))
          return
        }
        totalBytes = parsed.total
        guard prepareHandle(truncatingTo: resumeOffset) else {
          completionHandler(.cancel)
          return
        }
      case 200:
        totalBytes = http.expectedContentLength > 0 ? http.expectedContentLength : 0
        guard prepareHandle(truncatingTo: 0) else {
          completionHandler(.cancel)
          return
        }
      case 416:
        completionHandler(.cancel)
        deliverStart(.success(.restartFromZero))
        return
      default:
        completionHandler(.cancel)
        deliverStart(.failure(ModelDownloadError.failed("The server returned HTTP \(http.statusCode).")))
        return
      }
      deliverStart(.success(.started(validator: validator, totalBytes: totalBytes)))
      completionHandler(.allow)
    }

    private func prepareHandle(truncatingTo offset: Int64) -> Bool {
      lock.lock()
      let current = handle
      lock.unlock()
      do {
        guard let current else { throw ModelDownloadError.failed("The download file is closed.") }
        try current.truncate(atOffset: UInt64(offset))
        try current.seek(toOffset: UInt64(offset))
        lock.lock()
        written = offset
        lastReportedBytes = offset
        durableBytes = offset
        buffer.removeAll(keepingCapacity: true)
        lock.unlock()
        return true
      } catch {
        let failure = ModelDownloadError.failed("Could not prepare the download file: \(error.localizedDescription)")
        deliverStart(.failure(failure))
        complete(.failure(failure))
        return false
      }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
      lock.lock()
      guard handle != nil else {
        lock.unlock()
        dataTask.cancel()
        return
      }
      var failure: Error?
      do {
        try appendLocked(data)
      } catch {
        failure = ModelDownloadError.failed("Could not write the download: \(error.localizedDescription)")
      }
      if failure == nil { written += Int64(data.count) }
      let report = failure == nil && claimReportLocked(now: DispatchTime.now().uptimeNanoseconds, force: false)
      let total = totalBytes, soFar = written
      lock.unlock()
      if let failure {
        complete(.failure(failure))
        dataTask.cancel()
        return
      }
      if report { progress(soFar, total) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
      if let error {
        let isCancel = (error as NSError).code == NSURLErrorCancelled
        let failure: Error = isCancel
          ? ModelDownloadError.cancelled(resumeData: nil)
          : ModelDownloadError.failed(error.localizedDescription)
        deliverStart(.failure(failure))
        complete(.failure(failure))
        return
      }
      lock.lock()
      var flushFailure: Error?
      do { try flushLocked() } catch {
        flushFailure = ModelDownloadError.failed("Could not write the download: \(error.localizedDescription)")
      }
      let total = totalBytes, soFar = written
      let report = flushFailure == nil
        && claimReportLocked(now: DispatchTime.now().uptimeNanoseconds, force: true)
      lock.unlock()
      if let flushFailure {
        complete(.failure(flushFailure))
        return
      }
      if report { progress(soFar, total) }
      if total > 0, soFar != total {
        complete(.failure(ModelDownloadError.failed("The download ended early (\(soFar) of \(total) bytes).")))
      } else {
        complete(.success(()))
      }
    }

    static func parseContentRange(_ value: String) -> (start: Int64, total: Int64)? {
      let parts = value.replacingOccurrences(of: "bytes ", with: "").split(separator: "/")
      guard parts.count == 2, let total = Int64(parts[1]) else { return nil }
      let range = parts[0].split(separator: "-")
      guard range.count == 2, let start = Int64(range[0]) else { return nil }
      return (start, total)
    }
  }
#endif
