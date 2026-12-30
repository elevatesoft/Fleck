#if os(macOS)
  import Darwin
  import Foundation

  public struct PrivateCredentialStore: Sendable {
    public enum Failure: Error, Equatable {
      case unsafeStorage
      case invalidRecord
      case system(Int32)
    }

    private static let directoryFlags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
    private static let readFlags = O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC
    private static let maximumBytes = 4096
    private let applicationSupportURL: URL

    public init(applicationSupportURL: URL? = nil) {
      self.applicationSupportURL = applicationSupportURL
        ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
          .appendingPathComponent("Fleck", isDirectory: true)
    }

    public func read(_ name: String) throws -> Data? {
      try Self.validateName(name)
      guard let directory = try openDirectory(create: false) else { return nil }
      defer { close(directory) }
      return try Transaction(directory: directory).read(name)
    }

    public func write(_ data: Data, name: String) throws {
      try withLock { try $0.write(data, name: name) }
    }

    public func delete(_ name: String) throws {
      try Self.validateName(name)
      guard let directory = try openDirectory(create: false) else { return }
      defer { close(directory) }
      try Self.lock(directory) { try $0.delete(name) }
    }

    public func withLock<T>(_ body: (borrowing Transaction) throws -> T) throws -> T {
      guard let directory = try openDirectory(create: true) else {
        throw Failure.unsafeStorage
      }
      defer { close(directory) }
      return try Self.lock(directory, body)
    }

    public func discardInterruptedWrites() throws {
      guard let directory = try openDirectory(create: false) else { return }
      defer { close(directory) }
      try Self.lock(directory) { transaction in
        let descriptor = dup(directory)
        guard descriptor >= 0 else { throw Failure.system(errno) }
        guard let entries = fdopendir(descriptor) else {
          let error = errno
          close(descriptor)
          throw Failure.system(error)
        }
        defer { closedir(entries) }
        while let entry = readdir(entries) {
          let name = withUnsafePointer(to: &entry.pointee.d_name) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) }
          }
          guard name.hasPrefix(".stage-"),
            UUID(uuidString: String(name.dropFirst(7))) != nil
          else { continue }
          let staged = openat(transaction.directory, name, Self.readFlags)
          guard staged >= 0 else { continue }
          defer { close(staged) }
          guard (try? Self.validate(staged, directory: false)) != nil else { continue }
          _ = unlinkat(transaction.directory, name, 0)
        }
      }
    }

    public struct Transaction: ~Copyable {
      fileprivate let directory: Int32

      public borrowing func read(_ name: String) throws -> Data? {
        try PrivateCredentialStore.validateName(name)
        let fd = openat(directory, name, PrivateCredentialStore.readFlags)
        if fd == -1, errno == ENOENT { return nil }
        guard fd >= 0 else { throw Failure.system(errno) }
        defer { close(fd) }
        let info = try PrivateCredentialStore.validate(fd, directory: false)
        let count = Int(info.st_size)
        guard 0...PrivateCredentialStore.maximumBytes ~= count else {
          throw Failure.invalidRecord
        }
        var data = Data(count: count)
        try data.withUnsafeMutableBytes { bytes in
          var offset = 0
          while offset < count {
            let result = Darwin.read(fd, bytes.baseAddress!.advanced(by: offset), count - offset)
            if result == -1, errno == EINTR { continue }
            guard result > 0 else {
              throw result == 0 ? Failure.invalidRecord : Failure.system(errno)
            }
            offset += result
          }
        }
        return data
      }

      public borrowing func write(_ data: Data, name: String) throws {
        try PrivateCredentialStore.validateName(name)
        guard data.count <= PrivateCredentialStore.maximumBytes else { throw Failure.invalidRecord }
        try validateExisting(name)
        let temporary = ".stage-\(UUID().uuidString)"
        let fd = openat(
          directory, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600
        )
        guard fd >= 0 else { throw Failure.system(errno) }
        defer {
          close(fd)
          _ = unlinkat(directory, temporary, 0)
        }
        try PrivateCredentialStore.clearInheritedACL(fd)
        _ = try PrivateCredentialStore.validate(fd, directory: false)
        try data.withUnsafeBytes { bytes in
          var offset = 0
          while offset < bytes.count {
            let result = Darwin.write(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
            if result == -1, errno == EINTR { continue }
            guard result > 0 else { throw Failure.system(result == 0 ? EIO : errno) }
            offset += result
          }
        }
        try PrivateCredentialStore.sync(fd)
        guard renameat(directory, temporary, directory, name) == 0 else {
          throw Failure.system(errno)
        }
        try PrivateCredentialStore.sync(directory, isDirectory: true)
      }

      public borrowing func delete(_ name: String) throws {
        try PrivateCredentialStore.validateName(name)
        try validateExisting(name)
        if unlinkat(directory, name, 0) == -1 {
          if errno == ENOENT { return }
          throw Failure.system(errno)
        }
        try PrivateCredentialStore.sync(directory, isDirectory: true)
      }

      private borrowing func validateExisting(_ name: String) throws {
        let fd = openat(directory, name, PrivateCredentialStore.readFlags)
        if fd == -1, errno == ENOENT { return }
        guard fd >= 0 else { throw Failure.system(errno) }
        defer { close(fd) }
        _ = try PrivateCredentialStore.validate(fd, directory: false)
      }
    }

    private func openDirectory(create: Bool) throws -> Int32? {
      var support = applicationSupportURL.pathComponents
      guard support.first == "/", support.count > 1, !support.contains("..") else {
        throw Failure.unsafeStorage
      }
      if support[1] == "var" || support[1] == "tmp" {
        support.insert("private", at: 1)
      }
      var fd = open("/", Self.directoryFlags)
      guard fd >= 0 else { throw Failure.system(errno) }
      defer { if fd >= 0 { close(fd) } }
      let path = Array(support.dropFirst()) + ["PrivateCredentials", "v1"]
      for (index, component) in path.enumerated() {
        var next = openat(fd, component, Self.directoryFlags)
        let isPrivate = index >= path.count - 2
        var created = false
        if next == -1, errno == ENOENT {
          guard isPrivate && create else { return nil }
          if mkdirat(fd, component, 0o700) == 0 {
            created = true
          } else if errno != EEXIST {
            throw Failure.system(errno)
          }
          try Self.sync(fd, isDirectory: true)
          next = openat(fd, component, Self.directoryFlags)
        }
        guard next >= 0 else { throw Failure.system(errno) }
        close(fd)
        fd = next
        if isPrivate {
          if created { try Self.clearInheritedACL(fd) }
          _ = try Self.validate(fd, directory: true)
        } else if index == path.count - 3 {
          var info = stat()
          guard fstat(fd, &info) == 0, info.st_uid == geteuid(), info.st_mode & 0o022 == 0 else {
            throw Failure.unsafeStorage
          }
        }
      }
      if create {
        var privateURL = applicationSupportURL.appendingPathComponent("PrivateCredentials", isDirectory: true)
        if try privateURL.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup != true {
          var values = URLResourceValues()
          values.isExcludedFromBackup = true
          try privateURL.setResourceValues(values)
        }
      }
      let result = fd
      fd = -1
      return result
    }

    private static func lock<T>(
      _ directory: Int32, _ body: (borrowing Transaction) throws -> T
    ) throws -> T {
      let flags = O_RDWR | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC
      var fd = openat(directory, ".lock", flags | O_CREAT | O_EXCL, 0o600)
      let created = fd >= 0
      if !created, errno == EEXIST { fd = openat(directory, ".lock", flags) }
      guard fd >= 0 else { throw Failure.system(errno) }
      defer { close(fd) }
      if created { try clearInheritedACL(fd) }
      _ = try validate(fd, directory: false)
      while flock(fd, LOCK_EX) == -1 {
        guard errno == EINTR else { throw Failure.system(errno) }
      }
      return try body(Transaction(directory: directory))
    }

    private static func validateName(_ name: String) throws {
      let bytes = name.utf8
      guard !bytes.isEmpty, bytes.count <= 120, bytes.allSatisfy({
        (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
          || $0 == 45 || $0 == 46
      }), !name.hasPrefix(".") else {
        throw Failure.invalidRecord
      }
    }

    @discardableResult
    private static func validate(_ fd: Int32, directory: Bool) throws -> stat {
      var info = stat()
      guard fstat(fd, &info) == 0 else { throw Failure.system(errno) }
      let mode = Int32(info.st_mode)
      let validMode = directory ? S_IFDIR | 0o700 : S_IFREG | 0o600
      guard mode == validMode, info.st_uid == geteuid(), directory || info.st_nlink == 1 else {
        throw Failure.unsafeStorage
      }
      guard try !hasACL(fd) else { throw Failure.unsafeStorage }
      return info
    }

    private static func hasACL(_ fd: Int32) throws -> Bool {
      guard let acl = acl_get_fd_np(fd, ACL_TYPE_EXTENDED) else {
        if errno == ENOENT { return false }
        throw Failure.system(errno)
      }
      defer { acl_free(UnsafeMutableRawPointer(acl)) }
      var entry: acl_entry_t?
      let status = acl_get_entry(acl, Int32(ACL_FIRST_ENTRY.rawValue), &entry)
      if status == 0 { return true }
      if errno == EINVAL { return false }
      throw Failure.system(errno)
    }

    private static func clearInheritedACL(_ fd: Int32) throws {
      guard try hasACL(fd) else { return }
      guard let empty = acl_init(0) else { throw Failure.system(errno) }
      defer { acl_free(UnsafeMutableRawPointer(empty)) }
      guard acl_set_fd_np(fd, empty, ACL_TYPE_EXTENDED) == 0 else { throw Failure.system(errno) }
    }

    private static func sync(_ fd: Int32, isDirectory: Bool = false) throws {
      while fsync(fd) == -1 {
        if errno == EINTR { continue }
        if isDirectory, errno == EINVAL || errno == ENOTSUP { return }
        throw Failure.system(errno)
      }
    }
  }

  public struct ProfileCredentialFiles: Sendable {
    public let verifier: String
    public let pendingVerifier: String
    public let bearer: String

    public init(_ id: UUID) {
      verifier = "profile-verifier-\(id.uuidString)"
      pendingVerifier = "profile-pending-\(id.uuidString)"
      bearer = "profile-bearer-\(id.uuidString)"
    }
  }
#endif
