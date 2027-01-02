#if os(macOS) && DEBUG
import AppKit
import QuartzCore

final class FleckPillFrameLog: NSObject, @unchecked Sendable {
  static let environmentKey = "FLECK_PILL_FRAME_LOG"
  static let shared: FleckPillFrameLog? = {
    guard let path = ProcessInfo.processInfo.environment[environmentKey] else { return nil }
    return FleckPillFrameLog(path: path)
  }()

  private let lock = NSLock()
  private let queue = DispatchQueue(label: "fleck.pill.frame-log")
  private let handle: FileHandle
  private var pending: [String] = []
  private var lastFlush = 0.0
  private var link: CADisplayLink?
  private weak var model: FleckPillLivePresentationModel?
  private weak var errorModel: FleckErrorPresentationModel?

  init?(path: String) {
    guard path.hasPrefix("/"), path.hasSuffix(".log"),
      !FileManager.default.fileExists(atPath: path),
      FileManager.default.createFile(atPath: path, contents: nil),
      let handle = FileHandle(forWritingAtPath: path)
    else { return nil }
    self.handle = handle
    super.init()
  }

  @MainActor
  func attach(
    window: NSWindow, model: FleckPillLivePresentationModel, errorModel: FleckErrorPresentationModel
  ) {
    guard link == nil else { return }
    self.model = model
    self.errorModel = errorModel
    let link = window.displayLink(target: self, selector: #selector(vsync(_:)))
    link.add(to: .main, forMode: .common)
    self.link = link
  }

  @MainActor @objc private func vsync(_ link: CADisplayLink) {
    guard let model else { return }
    let showsError = errorModel?.presentation != nil
    guard model.state != .hidden || showsError else { return }
    let schedule = model.schedule
    append(String(
      format: "vsync %.6f %.6f %.6f %@ %d %d",
      link.timestamp, link.targetTimestamp, CACurrentMediaTime(), showsError ? "error" : "\(model.state)",
      schedule.needsAnimation ? 1 : 0, schedule.sweepStart == nil ? 0 : 1
    ))
  }

  func mark(_ label: String) {
    append(String(format: "mark %.6f %@", CACurrentMediaTime(), label))
  }

  func draw(start: CFTimeInterval, end: CFTimeInterval, generation: UInt64) {
    append(String(format: "draw %.6f %.6f %llu", start, end, generation))
  }

  func drawError(start: CFTimeInterval, end: CFTimeInterval, progress: Double) {
    append(String(format: "error-draw %.6f %.6f %.6f", start, end, progress))
  }

  private func append(_ line: String) {
    let now = CACurrentMediaTime()
    lock.lock()
    pending.append(line)
    guard pending.count >= 256 || now - lastFlush >= 0.5 else {
      lock.unlock()
      return
    }
    let batch = pending
    pending.removeAll(keepingCapacity: true)
    lastFlush = now
    lock.unlock()
    queue.async { [handle] in
      handle.write(Data((batch.joined(separator: "\n") + "\n").utf8))
    }
  }
}
#endif
