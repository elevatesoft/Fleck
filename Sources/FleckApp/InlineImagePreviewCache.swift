#if os(macOS)
  import CoreGraphics
  import Darwin
  import Foundation

  @MainActor
  final class InlineImagePreviewCache {
    private struct FileVersion: Equatable {
      let device: dev_t
      let inode: ino_t
      let size: off_t
      let modifiedSeconds: Int
      let modifiedNanoseconds: Int
      let changedSeconds: Int
      let changedNanoseconds: Int

      init?(at url: URL) {
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        device = info.st_dev
        inode = info.st_ino
        size = info.st_size
        modifiedSeconds = info.st_mtimespec.tv_sec
        modifiedNanoseconds = info.st_mtimespec.tv_nsec
        changedSeconds = info.st_ctimespec.tv_sec
        changedNanoseconds = info.st_ctimespec.tv_nsec
      }
    }

    private struct Entry {
      let version: FileVersion
      let maximumEdge: Int
      let image: CGImage
      let bytes: Int
    }

    private let pressureSource = DispatchSource.makeMemoryPressureSource(
      eventMask: [.normal, .warning, .critical], queue: .main
    )
    private var underPressure = false
    private let byteLimit: Int
    private var entries: [Entry] = []
    private(set) var bytes = 0

    init(byteLimit: Int = 32 * 1_024 * 1_024) {
      self.byteLimit = byteLimit
      pressureSource.setEventHandler { [weak self] in
        MainActor.assumeIsolated {
          guard let self else { return }
          self.handlePressure(self.pressureSource.data)
        }
      }
      pressureSource.activate()
    }

    isolated deinit {
      pressureSource.cancel()
    }

    func handlePressure(_ event: DispatchSource.MemoryPressureEvent) {
      if !event.isDisjoint(with: [.warning, .critical]) {
        underPressure = true
        entries.removeAll()
        bytes = 0
      } else if event.contains(.normal) {
        underPressure = false
      }
    }

    func image(at url: URL, maximumEdge: Int, decode: () -> CGImage?) -> CGImage? {
      guard let version = FileVersion(at: url) else { return nil }
      guard !underPressure else { return decode() }
      if let index = entries.firstIndex(where: {
        $0.version == version && $0.maximumEdge == maximumEdge
      }) {
        let hit = entries.remove(at: index)
        entries.append(hit)
        return hit.image
      }
      guard let image = decode() else { return nil }
      guard !underPressure, image.height > 0, image.bytesPerRow > 0,
        image.bytesPerRow <= byteLimit / image.height,
        FileVersion(at: url) == version
      else { return image }
      let cost = image.bytesPerRow * image.height
      while bytes > byteLimit - cost || entries.count >= 64 {
        bytes -= entries.removeFirst().bytes
      }
      entries.append(Entry(version: version, maximumEdge: maximumEdge, image: image, bytes: cost))
      bytes += cost
      return image
    }
  }
#endif
