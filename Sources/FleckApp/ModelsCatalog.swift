import Foundation
import SwiftUI

enum ModelLibraryProvider: String, CaseIterable, Identifiable {
  case nvidia = "NVIDIA"
  case google = "Google"
  case fleck = "Fleck"
  case microsoft = "Microsoft"
  case sentenceTransformers = "Sentence Transformers"

  var id: Self { self }
}

enum ModelLibraryTypeFilter: String, CaseIterable, Identifiable {
  case all = "All"
  case voice = "Dictation"
  case cleanup = "Cleanup"
  case filing = "Filing"

  var id: Self { self }
}

@MainActor
protocol ModelLibraryListing {
  var id: String { get }
  var title: String { get }
  var provider: ModelLibraryProvider { get }
  var category: ModelLibraryTypeFilter { get }
  var searchTerms: [String] { get }
}

@MainActor
struct ModelLibraryEntry: Identifiable, ModelLibraryListing {
  nonisolated let id: String
  let descriptor: AdmittedModelDescriptor
  let presentation: AdmittedModelSettingsPresentation
  let viewModel: AdmittedModelSettingsViewModel
  let title: String
  let provider: ModelLibraryProvider
  let distributor: String
  let symbol: String

  init(
    descriptor: AdmittedModelDescriptor,
    presentation: AdmittedModelSettingsPresentation,
    viewModel: AdmittedModelSettingsViewModel,
    title: String,
    provider: ModelLibraryProvider,
    distributor: String,
    symbol: String
  ) {
    id = Self.pinKey(for: descriptor.role, modelID: descriptor.modelID)
    self.descriptor = descriptor
    self.presentation = presentation
    self.viewModel = viewModel
    self.title = title
    self.provider = provider
    self.distributor = distributor
    self.symbol = symbol
  }

  var typeTitle: String {
    switch descriptor.role {
    case .asr: "Voice recognition"
    case .cleanup: "Text cleanup"
    }
  }

  var category: ModelLibraryTypeFilter {
    switch descriptor.role {
    case .asr: .voice
    case .cleanup: .cleanup
    }
  }

  var searchTerms: [String] {
    [title, provider.rawValue, distributor, typeTitle, category.rawValue]
  }

  var isFleckCleanup: Bool {
    descriptor.modelID == ModelLibraryCatalog.fleckCleanupModelID
  }

  var downloadSizeTitle: String {
    isFleckCleanup ? "About 1 GB" : ModelLibraryFormatting.downloadSize(descriptor.presentedDownloadBytes)
  }

  var cardMetadata: String {
    let size = isFleckCleanup ? "about 1 GB" : downloadSizeTitle
    return "\(category.rawValue) · \(provider.rawValue) · \(size)"
  }

  var licenseTitle: String {
    ModelLibraryFormatting.license(descriptor.license)
  }

  var languageTitle: String {
    languageNames.count == 1 ? languageNames[0] : "\(languageNames.count) languages"
  }

  var shortTypeTitle: String {
    switch descriptor.role {
    case .asr: "Voice"
    case .cleanup: "Cleanup"
    }
  }

  var purpose: String {
    switch descriptor.role {
    case .asr:
      "Turns your speech into text on this Mac. If you remove it, Fleck uses Apple Speech instead."
    case .cleanup:
      "Tidies up what you dictate on this Mac: punctuation, filler words and false starts. If you remove it, Fleck uses basic cleanup instead."
    }
  }

  var fallbackName: String {
    switch descriptor.role {
    case .asr: "Apple Speech"
    case .cleanup: "Faithful Local Fallback"
    }
  }

  var revisionURL: URL {
    descriptor.source
      .appendingPathComponent("tree")
      .appendingPathComponent(descriptor.revision)
  }

  var modelCardURL: URL {
    switch provider {
    case .nvidia:
      URL(string: "https://huggingface.co/nvidia/parakeet-tdt-0.6b-v2")!
    case .google:
      URL(string: "https://huggingface.co/google/gemma-3-4b-it")!
    case .fleck, .microsoft, .sentenceTransformers:
      descriptor.source
    }
  }

  var licenseURL: URL? {
    switch descriptor.license {
    case "CC-BY-4.0":
      URL(string: "https://creativecommons.org/licenses/by/4.0/")
    case "Apache-2.0":
      URL(string: "https://www.apache.org/licenses/LICENSE-2.0")
    case "Gemma Terms of Use":
      URL(string: "https://ai.google.dev/gemma/terms")
    default:
      nil
    }
  }

  var languageNames: [String] {
    descriptor.languages.map {
      Locale.current.localizedString(forLanguageCode: $0) ?? $0
    }
  }

  static func pinKey(for role: AdmittedModelRole, modelID: String) -> String {
    "\(role.identityComponent):\(modelID)"
  }
}

struct ModelLibraryExternalMetric: Identifiable, Equatable {
  let id: String
  let label: String
  let value: String
}

struct ModelLibraryExternalSource: Identifiable, Equatable {
  let id: String
  let label: String
  let url: URL
}

struct ModelLibraryExternalEvidence: Equatable {
  let role: AdmittedModelRole
  let modelID: String
  let admittedRevision: String
  let metrics: [ModelLibraryExternalMetric]
  let context: String
  let sources: [ModelLibraryExternalSource]
  let unmeasuredCleanupAccuracyContext: String?
}

@MainActor
enum ModelLibraryExternalEvidenceCatalog {
  static let parakeetRevision = "ee09c569f73759e6d44c9bd16766f477b2b36d39"
  static let gemmaRevision = "3d9ef289111449933c22761961f16a5df237ce2a"

  private static let records = [
    ModelLibraryExternalEvidence(
      role: .asr,
      modelID: ModelLibraryCatalog.parakeetModelID,
      admittedRevision: parakeetRevision,
      metrics: [
        ModelLibraryExternalMetric(
          id: "parakeet-v2-overall-rtfx",
          label: "Overall audio throughput",
          value: "145.8× RTFx"
        ),
        ModelLibraryExternalMetric(
          id: "parakeet-v2-mean-per-file-wer",
          label: "Mean per-file WER",
          value: "2.1%"
        ),
      ],
      context: [
        "FluidAudio v2 benchmark runtime reference",
        "LibriSpeech test-clean (2,620 files)",
        "M4 Pro, 48 GB RAM",
        "macOS 26.0",
        "overall audio: 19,452.5 seconds / 133.4 seconds",
        "command: swift run fluidaudiocli asr-benchmark --max-files all --model-version v2",
        "External result; not measured by Fleck or this exact pinned conversion artifact.",
      ].joined(separator: " · "),
      sources: [
        ModelLibraryExternalSource(
          id: "fluidaudio-benchmark",
          label: "FluidAudio v2 benchmark notes",
          url: URL(string: "https://github.com/FluidInference/FluidAudio/blob/87a39dfe4068fef0f1c69bfe704b2b3ef4fbc5bc/Documentation/Benchmarks.md")!
        )
      ],
      unmeasuredCleanupAccuracyContext: nil
    ),
  ]

  static func evidence(
    for descriptor: AdmittedModelDescriptor
  ) -> ModelLibraryExternalEvidence? {
    records.first {
      $0.role == descriptor.role
        && $0.modelID == descriptor.modelID
        && $0.admittedRevision == descriptor.revision
    }
  }
}

struct BundledFilingModel: Identifiable, Equatable {
  let id: String
  let title: String
  let provider: ModelLibraryProvider
  let fileName: String
  let revision: String
  let license: String
  let licenseURL: URL
  let source: URL
  var installedBytes: Int64 = 0

  private static let known = [
    BundledFilingModel(
      id: "filing:e5-small-v2",
      title: "E5 Small v2",
      provider: .microsoft,
      fileName: "e5.mlmodelc",
      revision: "ffb93f3bd4047442299a41ebb6fa998a38507c52",
      license: "MIT",
      licenseURL: URL(string: "https://github.com/microsoft/unilm/blob/master/LICENSE")!,
      source: URL(string: "https://huggingface.co/intfloat/e5-small-v2")!
    ),
    BundledFilingModel(
      id: "filing:ms-marco-MiniLM-L6-v2",
      title: "MiniLM L6 v2",
      provider: .sentenceTransformers,
      fileName: "ce.mlmodelc",
      revision: "233902d25c440f23af6f7d6e94d2946bac0bee0a",
      license: "Apache-2.0",
      licenseURL: URL(string: "https://www.apache.org/licenses/LICENSE-2.0")!,
      source: URL(string: "https://huggingface.co/cross-encoder/ms-marco-MiniLM-L6-v2")!
    ),
  ]

  static func models(in directory: URL?) -> [BundledFilingModel] {
    guard let directory else { return [] }
    return known.compactMap { model in
      let root = directory.appendingPathComponent(model.fileName, isDirectory: true)
      guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey])
      else { return nil }
      var installed = model
      for case let file as URL in files {
        installed.installedBytes += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
      }
      return installed.installedBytes > 0 ? installed : nil
    }
  }
}

@MainActor
enum ModelLibraryItem: Identifiable, ModelLibraryListing {
  case admitted(ModelLibraryEntry)
  case filing(BundledFilingModel)

  nonisolated var id: String {
    switch self {
    case .admitted(let entry): entry.id
    case .filing(let model): model.id
    }
  }

  var title: String {
    switch self {
    case .admitted(let entry): entry.title
    case .filing(let model): model.title
    }
  }

  var provider: ModelLibraryProvider {
    switch self {
    case .admitted(let entry): entry.provider
    case .filing(let model): model.provider
    }
  }

  var category: ModelLibraryTypeFilter {
    switch self {
    case .admitted(let entry): entry.category
    case .filing: .filing
    }
  }

  var searchTerms: [String] {
    switch self {
    case .admitted(let entry): entry.searchTerms
    case .filing(let model): [model.title, model.provider.rawValue, ModelLibraryTypeFilter.filing.rawValue]
    }
  }

  var cardMetadata: String {
    switch self {
    case .admitted(let entry):
      entry.cardMetadata
    case .filing(let model):
      "Filing · \(model.provider.rawValue) · \(ModelLibraryFormatting.downloadSize(model.installedBytes))"
    }
  }
}

@MainActor
enum ModelLibraryCatalog {
  static let parakeetModelID = "FluidInference/parakeet-tdt-0.6b-v2-coreml"
  static let gemmaModelID = "mlx-community/gemma-3-4b-it-qat-4bit"
  static let fleckCleanupModelID = "fleck/fleck-cleanup"

  static func entries(
    speechViewModel: AdmittedModelSettingsViewModel,
    cleanupViewModel: AdmittedModelSettingsViewModel? = nil
  ) -> [ModelLibraryEntry] {
    [
      entry(
        for: speechViewModel,
        role: .asr,
        modelID: parakeetModelID,
        provider: .nvidia,
        distributor: "FluidInference",
        symbol: "waveform"
      ),
      cleanupViewModel.flatMap {
        entry(
          for: $0,
          role: .cleanup,
          modelID: fleckCleanupModelID,
          provider: .fleck,
          distributor: "Fleck",
          symbol: "text.alignleft"
        ) ?? entry(
          for: $0,
          role: .cleanup,
          modelID: gemmaModelID,
          provider: .google,
          distributor: "mlx-community",
          symbol: "text.alignleft"
        )
      },
    ].compactMap { $0 }
  }

  static func entry(for viewModel: AdmittedModelSettingsViewModel) -> ModelLibraryEntry? {
    entries(speechViewModel: viewModel, cleanupViewModel: viewModel).first
  }

  static func providers(in entries: [some ModelLibraryListing]) -> [ModelLibraryProvider] {
    Set(entries.map(\.provider)).sorted {
      $0.rawValue.localizedStandardCompare($1.rawValue) == .orderedAscending
    }
  }

  static func requiresTermsReview(
    for action: AdmittedModelSettingsAction,
    descriptor: AdmittedModelDescriptor
  ) -> Bool {
    (action == .install || action == .update || action == .repair)
      && (descriptor.modelID == gemmaModelID || descriptor.license == "Gemma Terms of Use")
  }

  static func filtered<Listing: ModelLibraryListing>(
    _ entries: [Listing],
    searchQuery: String,
    provider: String,
    type: ModelLibraryTypeFilter,
    pins: Set<String>,
    ascending: Bool
  ) -> [Listing] {
    let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    return entries
      .filter { entry in
        (provider == "all" || provider == entry.provider.rawValue)
          && (type == .all || type == entry.category)
          && (query.isEmpty
            || entry.searchTerms.contains { $0.localizedStandardContains(query) })
      }
      .sorted { left, right in
        let leftIsPinned = pins.contains(left.id)
        let rightIsPinned = pins.contains(right.id)
        if leftIsPinned != rightIsPinned {
          return leftIsPinned
        }
        let comparison = left.title.localizedStandardCompare(right.title)
        if comparison == .orderedSame {
          return left.id < right.id
        }
        return ascending
          ? comparison == .orderedAscending
          : comparison == .orderedDescending
      }
  }

  private static func entry(
    for viewModel: AdmittedModelSettingsViewModel,
    role: AdmittedModelRole,
    modelID: String,
    provider: ModelLibraryProvider,
    distributor: String,
    symbol: String
  ) -> ModelLibraryEntry? {
    let presentation = viewModel.presentation
    guard let descriptor = presentation.descriptor,
          descriptor.role == role,
          descriptor.modelID == modelID else {
      return nil
    }
    return ModelLibraryEntry(
      descriptor: descriptor,
      presentation: presentation,
      viewModel: viewModel,
      title: presentation.modelLabel,
      provider: provider,
      distributor: distributor,
      symbol: symbol
    )
  }
}
