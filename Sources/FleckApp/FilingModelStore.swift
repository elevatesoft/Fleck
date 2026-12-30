#if os(macOS) && CLEAN_DICTATION_ENHANCED_CANDIDATE
  import CryptoKit
  import Foundation

  /// The publishers' downloads and how the nine filing files come out of them. The repositories and
  /// revisions are named only here, in the packaged `recipe.json`.
  struct FilingModelRecipe: Decodable, Sendable {
    struct Source: Decodable, Sendable {
      let url: URL
      let bytes: Int64
      let sha256: String
    }

    /// Either bytes of ours (graph layout around the tensors) or a range of the publisher's file.
    enum Segment: Decodable, Sendable {
      case literal(Data)
      case copy(offset: Int, length: Int)

      init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let literal = try? value.decode(Data.self) {
          self = .literal(literal)
          return
        }
        let range = try value.decode([Int].self)
        guard range.count == 2, range[0] >= 0, range[1] >= 0 else {
          throw DecodingError.dataCorruptedError(in: value, debugDescription: "invalid range")
        }
        self = .copy(offset: range[0], length: range[1])
      }
    }

    struct File: Decodable, Sendable {
      let path: String
      let bytes: Int64
      let sha256: String
      /// The index of the download this file is assembled from. Without one it ships in the app.
      var source: Int?
      var segments: [Segment]?
    }

    let sources: [Source]
    let files: [File]

    var downloadBytes: Int64 { sources.reduce(0) { $0 + $1.bytes } }
    var installedBytes: Int64 { files.reduce(0) { $0 + $1.bytes } }

    /// Changes whenever any installed file does, so a new model never reuses an old directory.
    var identifier: String {
      let digest = SHA256.hash(data: Data(files.map { "\($0.path):\($0.sha256)" }.joined(separator: "\n").utf8))
      return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    static func load(from url: URL) throws -> FilingModelRecipe {
      let recipe = try JSONDecoder().decode(FilingModelRecipe.self, from: Data(contentsOf: url))
      let safe = recipe.files.allSatisfy { file in
        !file.path.hasPrefix("/") && !file.path.split(separator: "/").contains("..")
          && (file.source.map { recipe.sources.indices.contains($0) } ?? true)
          && (file.source == nil) == (file.segments == nil)
      }
      guard safe else { throw FilingModelError.invalidRecipe }
      return recipe
    }
  }

  enum FilingModelError: Error, Equatable {
    case invalidRecipe
    case mismatch(String)
    case insufficientSpace
  }

  /// Downloads, assembles and removes the filing models. Nothing reaches `directory` unless every
  /// file matches its pinned size and SHA-256.
  actor FilingModelStore {
    nonisolated let recipe: FilingModelRecipe
    nonisolated let directory: URL
    private let root: URL
    private let skeleton: URL
    private let transport: @Sendable (_ quiet: Bool) -> any ModelDownloading
    private let capacity: @Sendable () throws -> Int64
    private var current: Task<Void, any Error>?

    init(
      recipe: FilingModelRecipe,
      skeleton: URL,
      root: URL,
      capacity: @escaping @Sendable () throws -> Int64 = { try EnhancedModelManager.liveAvailableCapacity() },
      transport: @escaping @Sendable (_ quiet: Bool) -> any ModelDownloading = FilingModelStore.liveTransport
    ) {
      self.recipe = recipe
      self.skeleton = skeleton
      self.root = root
      self.capacity = capacity
      self.transport = transport
      directory = root.appendingPathComponent(recipe.identifier, isDirectory: true)
    }

    /// A quiet download is refused by the system on metered and Low Data Mode connections.
    static func liveTransport(quiet: Bool) -> any ModelDownloading {
      ResumableModelDownloader(sweepsOnInit: false) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 60
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.allowsExpensiveNetworkAccess = !quiet
        configuration.allowsConstrainedNetworkAccess = !quiet
        return configuration
      }
    }

    /// Every file is present at its size. Contents are checked by `verifyInstalled`.
    nonisolated var isInstalled: Bool {
      recipe.files.allSatisfy { Self.size(directory.appendingPathComponent($0.path)) == $0.bytes }
    }

    /// Hashes the installed files and deletes a damaged installation so it can be fetched again.
    func verifyInstalled() -> Bool {
      guard FileManager.default.fileExists(atPath: directory.path) else { return false }
      if recipe.files.allSatisfy({ Self.matches($0, in: directory) }) { return true }
      try? FileManager.default.removeItem(at: directory)
      return false
    }

    /// - Parameter reserve: space to leave free for whatever is installed next.
    func install(
      quiet: Bool, reserve: Int64 = 0, progress: @escaping @Sendable (Int64) -> Void
    ) async throws {
      await stop()
      let task = Task {
        try await self.fetch(quiet: quiet, reserve: reserve, progress: progress)
      }
      current = task
      try await withTaskCancellationHandler {
        try await task.value
      } onCancel: {
        task.cancel()
      }
    }

    func remove() async {
      await stop()
      let downloader = transport(false) as? ResumableModelDownloader
      for source in recipe.sources {
        guard let partial = downloader?.partialURL(for: source.url) else { continue }
        try? FileManager.default.removeItem(at: partial)
        try? FileManager.default.removeItem(at: partial.appendingPathExtension("json"))
      }
      try? FileManager.default.removeItem(at: root)
    }

    private func stop() async {
      while let task = current {
        task.cancel()
        _ = await task.result
        if current == task { current = nil }
      }
    }

    private func fetch(quiet: Bool, reserve: Int64, progress: @escaping @Sendable (Int64) -> Void) async throws {
      if verifyInstalled() {
        progress(recipe.downloadBytes)
        return
      }
      let files = FileManager.default
      let staging = root.appendingPathComponent("staging-" + recipe.identifier, isDirectory: true)
      try files.createDirectory(at: staging, withIntermediateDirectories: true)
      var excluded = root
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      try? excluded.setResourceValues(values)
      guard try capacity() >= recipe.downloadBytes + recipe.installedBytes + reserve else {
        throw FilingModelError.insufficientSpace
      }

      var done: Int64 = 0
      for (index, source) in recipe.sources.enumerated() {
        let assembled = recipe.files.filter { $0.source == index }
        // Verified output from an earlier attempt is kept, so its download is not repeated.
        if !assembled.allSatisfy({ Self.matches($0, in: staging) }) {
          let before = done
          let download: ModelDownloadResult
          do {
            download = try await transport(quiet).download(from: source.url, resumeToken: nil) { received, _ in
              progress(before + min(max(received, 0), source.bytes))
            }
          } catch ModelDownloadError.cancelled {
            throw CancellationError()
          }
          defer { try? files.removeItem(at: download.temporaryURL) }
          try Task.checkCancellation()
          guard Self.size(download.temporaryURL) == source.bytes,
            Self.hash(download.temporaryURL) == source.sha256
          else { throw FilingModelError.mismatch(source.url.path) }
          let data = try Data(contentsOf: download.temporaryURL, options: .alwaysMapped)
          for file in assembled {
            try Self.assemble(file, from: data, into: staging.appendingPathComponent(file.path))
          }
        }
        done += source.bytes
        progress(done)
      }

      for file in recipe.files where file.source == nil {
        let target = staging.appendingPathComponent(file.path)
        try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? files.removeItem(at: target)
        try files.copyItem(at: skeleton.appendingPathComponent(file.path), to: target)
      }
      for file in recipe.files where !Self.matches(file, in: staging) {
        try? files.removeItem(at: staging.appendingPathComponent(file.path))
        throw FilingModelError.mismatch(file.path)
      }
      try Task.checkCancellation()
      try? files.removeItem(at: directory)
      try files.moveItem(at: staging, to: directory)
      for other in (try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
      where other.lastPathComponent != directory.lastPathComponent {
        try? files.removeItem(at: other)
      }
    }

    private static func assemble(_ file: FilingModelRecipe.File, from source: Data, into target: URL) throws {
      let files = FileManager.default
      try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
      guard files.createFile(atPath: target.path, contents: nil) else {
        throw CocoaError(.fileWriteUnknown)
      }
      let output = try FileHandle(forWritingTo: target)
      defer { try? output.close() }
      for segment in file.segments ?? [] {
        try Task.checkCancellation()
        switch segment {
        case .literal(let bytes):
          try output.write(contentsOf: bytes)
        case .copy(let offset, let length):
          guard offset <= source.count, length <= source.count - offset else {
            throw FilingModelError.invalidRecipe
          }
          let start = source.startIndex + offset
          try output.write(contentsOf: source[start..<start + length])
        }
      }
    }

    private static func matches(_ file: FilingModelRecipe.File, in root: URL) -> Bool {
      let url = root.appendingPathComponent(file.path)
      return size(url) == file.bytes && hash(url) == file.sha256
    }

    private static func size(_ url: URL) -> Int64? {
      let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
      return (attributes?[.size] as? NSNumber)?.int64Value
    }

    private static func hash(_ url: URL) -> String? {
      guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
      defer { try? file.close() }
      var digest = SHA256()
      while true {
        let done = autoreleasepool { () -> Bool in
          guard let chunk = try? file.read(upToCount: 1 << 20), !chunk.isEmpty else { return true }
          digest.update(data: chunk)
          return false
        }
        if done { break }
      }
      return digest.finalize().map { String(format: "%02x", $0) }.joined()
    }
  }
#endif
