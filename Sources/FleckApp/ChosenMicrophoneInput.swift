import AudioToolbox
@preconcurrency import AVFAudio
import CoreAudio
import Foundation

/// Records one chosen microphone without opening the Mac's own input.
///
/// `start` and `stop` are each called once. `stop` delivers the last audio to
/// `tap` before it returns, so it must not be called from `tap` or `lost`.
protocol ChosenMicrophoneInput: AnyObject, Sendable {
  var format: AVAudioFormat { get }
  func start(tap: @escaping AVAudioNodeTapBlock, lost: @escaping @Sendable () -> Void) throws
  func stop()
}

/// Turns whatever the microphone sends into mono buffers of one sample rate.
///
/// Every channel is mixed in because AVAudioConverter keeps only the first
/// channel of a stereo input and returns silence for three or more.
struct ChosenMicrophoneStream {
  let format: AVAudioFormat
  private let framesPerBuffer: Int
  private var pending: [Float] = []
  private var converter: AVAudioConverter?

  init?(sampleRate: Double) {
    guard sampleRate > 0,
      let format = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false
      )
    else { return nil }
    self.format = format
    framesPerBuffer = max(1, Int(sampleRate / 10))
  }

  mutating func append(
    _ interleaved: [Float],
    channels: Int,
    sampleRate: Double,
    emit: (AVAudioPCMBuffer) -> Void
  ) throws {
    guard channels > 0 else { return }
    let mono = channels == 1
      ? interleaved
      : (0..<interleaved.count / channels).map { frame in
        interleaved[(frame * channels)..<((frame + 1) * channels)].reduce(0, +) / Float(channels)
      }
    pending += try sampleRate == format.sampleRate ? mono : convert(mono, from: sampleRate)
    while pending.count >= framesPerBuffer {
      emit(try Self.buffer(pending[..<framesPerBuffer], format: format))
      pending.removeFirst(framesPerBuffer)
    }
  }

  mutating func flush(emit: (AVAudioPCMBuffer) -> Void) throws {
    guard !pending.isEmpty else { return }
    defer { pending = [] }
    emit(try Self.buffer(pending[...], format: format))
  }

  private mutating func convert(_ mono: [Float], from sampleRate: Double) throws -> [Float] {
    guard !mono.isEmpty else { return [] }
    if converter?.inputFormat.sampleRate != sampleRate {
      guard
        let input = AVAudioFormat(
          commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false
        ), let next = AVAudioConverter(from: input, to: format)
      else { throw AudioBufferTools.BufferError.conversionFailed }
      converter = next
    }
    guard let converter else { throw AudioBufferTools.BufferError.conversionFailed }
    let converted = try AudioBufferTools.convert(
      Self.buffer(mono[...], format: converter.inputFormat), using: converter, to: format
    )
    return Array(
      UnsafeBufferPointer(start: converted.floatChannelData?[0], count: Int(converted.frameLength))
    )
  }

  private static func buffer(
    _ samples: ArraySlice<Float>, format: AVAudioFormat
  ) throws -> AVAudioPCMBuffer {
    guard
      let buffer = AVAudioPCMBuffer(
        pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)
      ), let channel = buffer.floatChannelData?[0]
    else { throw AudioBufferTools.BufferError.allocationFailed }
    buffer.frameLength = AVAudioFrameCount(samples.count)
    samples.withUnsafeBufferPointer { source in
      if let base = source.baseAddress {
        channel.update(from: base, count: source.count)
      }
    }
    return buffer
  }
}

/// An input-only Core Audio unit pinned to one device.
///
/// AVAudioEngine isn't used here because its input node binds to the system
/// input and output as soon as it's created. With a Bluetooth headset as the
/// system input, that switches the headset into call mode and can make the
/// start fail, even when another microphone is chosen.
final class CoreAudioMicrophoneInput: ChosenMicrophoneInput, @unchecked Sendable {
  private struct UnitError: Error {
    let status: OSStatus
  }

  private final class RenderSource {
    let unit: AudioUnit
    let channels: Int
    let sampleRate: Double
    let deliver: ([Float]) -> Void

    init(unit: AudioUnit, channels: Int, sampleRate: Double, deliver: @escaping ([Float]) -> Void) {
      self.unit = unit
      self.channels = channels
      self.sampleRate = sampleRate
      self.deliver = deliver
    }

    func render(
      flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
      time: UnsafePointer<AudioTimeStamp>,
      frames: UInt32
    ) -> OSStatus {
      var status = noErr
      let capacity = Int(frames) * channels
      let samples = [Float](unsafeUninitializedCapacity: capacity) { storage, count in
        var list = AudioBufferList(
          mNumberBuffers: 1,
          mBuffers: AudioBuffer(
            mNumberChannels: UInt32(channels),
            mDataByteSize: UInt32(capacity * MemoryLayout<Float>.stride),
            mData: storage.baseAddress
          )
        )
        status = AudioUnitRender(unit, flags, time, 1, frames, &list)
        count = status == noErr
          ? min(capacity, Int(list.mBuffers.mDataByteSize) / MemoryLayout<Float>.stride) : 0
      }
      if !samples.isEmpty { deliver(samples) }
      return status
    }
  }

  let format: AVAudioFormat
  private let deviceID: AudioDeviceID
  private let queue = DispatchQueue(label: "Fleck.ChosenMicrophone", qos: .userInteractive)
  private var stream: ChosenMicrophoneStream
  private var source: RenderSource?
  private var tap: AVAudioNodeTapBlock?
  private var lost: (@Sendable () -> Void)?
  private var deviceListener: AudioObjectPropertyListenerBlock?

  init?(deviceID: AudioDeviceID) {
    guard let sampleRate = CoreAudioMicrophone.sampleRate(of: deviceID),
      let stream = ChosenMicrophoneStream(sampleRate: sampleRate)
    else { return nil }
    self.deviceID = deviceID
    self.stream = stream
    format = stream.format
  }

  deinit {
    stopObservingDevice()
    closeUnit()
  }

  func start(tap: @escaping AVAudioNodeTapBlock, lost: @escaping @Sendable () -> Void) throws {
    try queue.sync {
      self.tap = tap
      self.lost = lost
      observeDevice()
      do {
        try openUnit()
      } catch {
        stopObservingDevice()
        self.tap = nil
        self.lost = nil
        throw error
      }
    }
  }

  func stop() {
    queue.sync {
      lost = nil
      stopObservingDevice()
      closeUnit()
    }
    queue.sync {
      guard let tap else { return }
      self.tap = nil
      try? stream.flush { tap($0, AVAudioTime(hostTime: mach_absolute_time())) }
    }
  }

  private func receive(_ samples: [Float], channels: Int, sampleRate: Double) {
    guard let tap else { return }
    do {
      try stream.append(samples, channels: channels, sampleRate: sampleRate) {
        tap($0, AVAudioTime(hostTime: mach_absolute_time()))
      }
    } catch {
      loseDevice()
    }
  }

  private func deviceChanged() {
    guard let source else { return }
    guard CoreAudioMicrophone.isAlive(deviceID),
      let sampleRate = CoreAudioMicrophone.sampleRate(of: deviceID)
    else { return loseDevice() }
    guard sampleRate != source.sampleRate else { return }
    closeUnit()
    do {
      try openUnit()
    } catch {
      loseDevice()
    }
  }

  /// Delivers everything already heard before reporting the loss, because the
  /// report can close the dictation to further audio.
  private func loseDevice() {
    closeUnit()
    queue.async { [self] in
      guard let lost else { return }
      self.lost = nil
      if let tap {
        try? stream.flush { tap($0, AVAudioTime(hostTime: mach_absolute_time())) }
      }
      lost()
    }
  }

  private func openUnit() throws {
    var description = AudioComponentDescription(
      componentType: kAudioUnitType_Output,
      componentSubType: kAudioUnitSubType_HALOutput,
      componentManufacturer: kAudioUnitManufacturer_Apple,
      componentFlags: 0,
      componentFlagsMask: 0
    )
    var created: AudioUnit?
    guard let component = AudioComponentFindNext(nil, &description) else {
      throw UnitError(status: kAudioUnitErr_FailedInitialization)
    }
    try Self.check(AudioComponentInstanceNew(component, &created))
    guard let unit = created else {
      throw UnitError(status: kAudioUnitErr_FailedInitialization)
    }
    do {
      try Self.set(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, UInt32(1))
      try Self.set(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, UInt32(0))
      try Self.set(
        unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, deviceID
      )
      var hardware = AudioStreamBasicDescription()
      var byteCount = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
      try Self.check(
        AudioUnitGetProperty(
          unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 1, &hardware, &byteCount
        )
      )
      let channels = Int(hardware.mChannelsPerFrame)
      let sampleRate = hardware.mSampleRate
      guard channels > 0, sampleRate > 0 else {
        throw UnitError(status: kAudioUnitErr_FormatNotSupported)
      }
      let bytesPerFrame = UInt32(channels * MemoryLayout<Float>.stride)
      try Self.set(
        unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1,
        AudioStreamBasicDescription(
          mSampleRate: sampleRate,
          mFormatID: kAudioFormatLinearPCM,
          mFormatFlags: kAudioFormatFlagsNativeFloatPacked,
          mBytesPerPacket: bytesPerFrame,
          mFramesPerPacket: 1,
          mBytesPerFrame: bytesPerFrame,
          mChannelsPerFrame: UInt32(channels),
          mBitsPerChannel: 32,
          mReserved: 0
        )
      )
      let source = RenderSource(unit: unit, channels: channels, sampleRate: sampleRate) {
        [weak self, queue] samples in
        queue.async { [weak self] in
          self?.receive(samples, channels: channels, sampleRate: sampleRate)
        }
      }
      try Self.set(
        unit, kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 0,
        AURenderCallbackStruct(
          inputProc: { context, flags, time, _, frames, _ in
            Unmanaged<RenderSource>.fromOpaque(context).takeUnretainedValue()
              .render(flags: flags, time: time, frames: frames)
          },
          inputProcRefCon: Unmanaged.passUnretained(source).toOpaque()
        )
      )
      try Self.check(AudioUnitInitialize(unit))
      self.source = source
      try Self.check(AudioOutputUnitStart(unit))
    } catch {
      if source == nil {
        AudioComponentInstanceDispose(unit)
      } else {
        closeUnit()
      }
      throw error
    }
  }

  private func closeUnit() {
    guard let source else { return }
    AudioOutputUnitStop(source.unit)
    AudioUnitUninitialize(source.unit)
    AudioComponentInstanceDispose(source.unit)
    self.source = nil
  }

  private func observeDevice() {
    let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.deviceChanged() }
    deviceListener = listener
    for var address in CoreAudioMicrophone.changeAddresses {
      AudioObjectAddPropertyListenerBlock(deviceID, &address, queue, listener)
    }
  }

  private func stopObservingDevice() {
    guard let deviceListener else { return }
    self.deviceListener = nil
    for var address in CoreAudioMicrophone.changeAddresses {
      AudioObjectRemovePropertyListenerBlock(deviceID, &address, queue, deviceListener)
    }
  }

  private static func set<Value>(
    _ unit: AudioUnit,
    _ property: AudioUnitPropertyID,
    _ scope: AudioUnitScope,
    _ element: AudioUnitElement,
    _ value: Value
  ) throws {
    try withUnsafePointer(to: value) {
      try check(
        AudioUnitSetProperty(
          unit, property, scope, element, $0, UInt32(MemoryLayout<Value>.size)
        )
      )
    }
  }

  private static func check(_ status: OSStatus) throws {
    guard status == noErr else { throw UnitError(status: status) }
  }
}
