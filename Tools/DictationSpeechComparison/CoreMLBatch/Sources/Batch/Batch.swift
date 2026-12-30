import AVFoundation
import CoreML
import CryptoKit
import Darwin
import FluidAudio
import Foundation

private struct Frozen: Decodable {
  struct Clip: Decodable {
    let id: String
    let wavSHA256: String
    let frames: Int
  }

  let schema: Int
  let clips: [Clip]
}

private struct Receipt: Encodable {
  #if COHERE_NANO
  var arm = "cohere-nano"
  var modelRevision = "e7abe35295a4d6e7cea3d8c81655f7223f10b31f"
  var runtimeRevision = "7e73ea3099706a21cf06e478c4440d1e9cdd0830"
  #elseif TRANSCRIBE_PSY2
  var arm = "transcribepsy2"
  var modelRevision = "be00a1bf4fd43cc1d06683f3c58bbcca62de0a7b"
  var runtimeRevision = "7e73ea3099706a21cf06e478c4440d1e9cdd0830"
  #else
  var arm = "parakeet-v2"
  var modelRevision = "ee09c569f73759e6d44c9bd16766f477b2b36d39"
  var runtimeRevision = "19600a485baa4998812e4654b70d2bab8f2c9949"
  #endif
  let id: String
  let wavSHA256: String
  let status: String
  var raw: String? = nil
  var releaseToFinalMs: Double? = nil
  var peakRSSBytes: Int64? = nil
}

private enum BatchError: Error {
  case invalidArguments
  case invalidManifest
  case invalidPCM
  case invalidModelFolder
}

@main
struct Batch {
  @MainActor
  static func main() async throws {
    let args = CommandLine.arguments
    guard (3...4).contains(args.count) || (args.count == 5 && args[3] == "--warmup")
    else { throw BatchError.invalidArguments }
    let manifest = URL(fileURLWithPath: args[1])
    let modelDir = URL(fileURLWithPath: args[2], isDirectory: true)
    let frozen = try JSONDecoder().decode(Frozen.self, from: Data(contentsOf: manifest))
    let requested = args.count == 4 ? frozen.clips.filter { $0.id == args[3] } : frozen.clips
    guard frozen.schema == 1, !requested.isEmpty, Set(requested.map(\.id)).count == requested.count,
          requested.allSatisfy({ $0.id.range(of: #"^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$"#,
                                             options: .regularExpression) != nil
            && (8_000...2_400_000).contains($0.frames) })
    else { throw BatchError.invalidManifest }

    let clock = ContinuousClock()
    let loadStart = clock.now
    let decode = try await load(modelDir)
    FileHandle.standardError.write(Data("modelReadyMs=\(milliseconds(loadStart.duration(to: clock.now)))\n".utf8))
    if args.count == 5 {
      guard let warmup = requested.first(where: { $0.id == args[4] }) else { throw BatchError.invalidArguments }
      let pcm = try read(warmup, in: manifest.deletingLastPathComponent())
      _ = try await decode(pcm)
    }
    let encoder = JSONEncoder()
    for clip in requested {
      let samples = try read(clip, in: manifest.deletingLastPathComponent())
      let start = clock.now
      let receipt: Receipt
      do {
        let text = try await decode(samples)
        receipt = Receipt(id: clip.id, wavSHA256: clip.wavSHA256,
                          status: text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "empty" : "ok",
                          raw: text, releaseToFinalMs: milliseconds(start.duration(to: clock.now)),
                          peakRSSBytes: peakRSS())
      } catch {
        receipt = Receipt(id: clip.id, wavSHA256: clip.wavSHA256, status: "error", peakRSSBytes: peakRSS())
      }
      FileHandle.standardOutput.write(try encoder.encode(receipt))
      FileHandle.standardOutput.write(Data([0x0A]))
    }
  }

  @MainActor
  private static func load(_ folder: URL) async throws -> @MainActor ([Float]) async throws -> String {
    ModelHub.offlineMode = true
    #if COHERE_NANO
    let models = try await CoherePipeline.loadModels(
      encoderDir: folder, decoderDir: folder, vocabDir: folder, model: .transcribe2Nano,
      decoderVariant: .v5Int8, wordTimestamps: false)
    let pipeline = CoherePipeline()
    return { samples in
      try await pipeline.transcribeLong(audio: samples, models: models, language: .english,
                                        transcriptMode: .verbatim).text
    }
    #else
    #if PARAKEET_V2
    guard folder.lastPathComponent == "parakeet-tdt-0.6b-v2-coreml" else {
      throw BatchError.invalidModelFolder
    }
    let models = try await AsrModels.load(from: folder, configuration: AsrModels.defaultConfiguration(),
                                          version: .v2)
    #else
    let models = try await AsrModels.loadLocal(from: folder, version: .ultra)
    #endif
    let manager = AsrManager(config: .default)
    try await manager.loadModels(models)
    return { samples in
      #if PARAKEET_V2
      let audio = samples.count > ASRConstants.maxModelSamples
        ? samples + Array(repeating: Float.zero, count: ASRConstants.sampleRate)
        : samples
      #else
      let audio = samples
      #endif
      var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
      return try await manager.transcribe(audio, decoderState: &state).text
    }
    #endif
  }

  private static func read(_ clip: Frozen.Clip, in folder: URL) throws -> [Float] {
    let url = folder.appendingPathComponent("\(clip.id).wav")
    let data = try Data(contentsOf: url)
    guard SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == clip.wavSHA256 else {
      throw BatchError.invalidPCM
    }
    let file = try AVAudioFile(forReading: url)
    guard file.processingFormat.sampleRate == 16_000, file.processingFormat.channelCount == 1,
          file.length == Int64(clip.frames),
          let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: UInt32(clip.frames))
    else { throw BatchError.invalidPCM }
    try file.read(into: buffer, frameCount: UInt32(clip.frames))
    guard buffer.frameLength == UInt32(clip.frames), let pointer = buffer.floatChannelData?[0] else {
      throw BatchError.invalidPCM
    }
    return Array(UnsafeBufferPointer(start: pointer, count: clip.frames))
  }

  private static func peakRSS() -> Int64? {
    var usage = rusage()
    guard getrusage(RUSAGE_SELF, &usage) == 0 else { return nil }
    return Int64(usage.ru_maxrss)
  }

  private static func milliseconds(_ duration: Duration) -> Double {
    let parts = duration.components
    return Double(parts.seconds) * 1_000 + Double(parts.attoseconds) / 1e15
  }
}
