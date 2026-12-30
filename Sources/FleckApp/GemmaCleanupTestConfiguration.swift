#if os(macOS) && CLEAN_DICTATION_ENHANCED_CANDIDATE
import Foundation

enum GemmaCleanupTestConfigurationError: Error, Equatable {
  case missingResource(String)
  case unreadableResource(String)
  case invalidManifest
  case unexpectedManifestIdentity
  case invalidSourceRepository
}

enum GemmaCleanupTestConfiguration {
  private static let sourceRepositoryString =
    "https://huggingface.co/mlx-community/gemma-3-4b-it-qat-4bit"
  private static let expectedModelID =
    "mlx-community/gemma-3-4b-it-qat-4bit"
  private static let expectedRevision =
    "3d9ef289111449933c22761961f16a5df237ce2a"
  private static let expectedManifestTotal: Int64 = 3_034_685_868
  private static let expectedManifestFileCount = 14
  private static let expectedManifestFiles = [
    EnhancedModelFile(
      path: ".gitattributes",
      byteCount: 1_570,
      sha256: "34448b82c17d60fec9b65b1f093c115ddbaadc04beb1b0140b6bfed2e012a930"
    ),
    EnhancedModelFile(
      path: "README.md",
      byteCount: 923,
      sha256: "b3142b6c863ac30dfe235456932a4f0ae069534429521ddb56b1e5a194affa10"
    ),
    EnhancedModelFile(
      path: "added_tokens.json",
      byteCount: 35,
      sha256: "50b2f405ba56a26d4913fd772089992252d7f942123cc0a034d96424221ba946"
    ),
    EnhancedModelFile(
      path: "chat_template.json",
      byteCount: 1_615,
      sha256: "fe16baf728db49457cde32802cd7efc0ac8a7a9877dbe22fe3322b2d9dc6ccd9"
    ),
    EnhancedModelFile(
      path: "config.json",
      byteCount: 7_237,
      sha256: "ee036bd0fae8bb5791217540f33e0b85f6fd56db37218100ddea01c442fcee24"
    ),
    EnhancedModelFile(
      path: "generation_config.json",
      byteCount: 173,
      sha256: "13da6aad6852a008419f46df754b3452fc96387a4213c25811509d474e5a4776"
    ),
    EnhancedModelFile(
      path: "model.safetensors",
      byteCount: 2_995_351_814,
      sha256: "b4bb1430e6090d163d33822dbad1c3e6cb16276f0c8f55cf27a6a240640bfa61"
    ),
    EnhancedModelFile(
      path: "model.safetensors.index.json",
      byteCount: 90_558,
      sha256: "77f4b67de084c31c7bcd373b039908108eee6c6181607e6d53da730e5f0bc659"
    ),
    EnhancedModelFile(
      path: "preprocessor_config.json",
      byteCount: 570,
      sha256: "f688d6bb20c5017601c4011de7ca656da8485b540b05013efdaf986c0fcc918d"
    ),
    EnhancedModelFile(
      path: "processor_config.json",
      byteCount: 70,
      sha256: "3ffd5f11778dc73e2b69b3c00535e4121e1badf7018136263cd17b5b34fbaa53"
    ),
    EnhancedModelFile(
      path: "special_tokens_map.json",
      byteCount: 662,
      sha256: "2f7b0adf4fb469770bb1490e3e35df87b1dc578246c5e7e6fc76ecf33213a397"
    ),
    EnhancedModelFile(
      path: "tokenizer.json",
      byteCount: 33_384_568,
      sha256: "4667f2089529e8e7657cfb6d1c19910ae71ff5f28aa7ab2ff2763330affad795"
    ),
    EnhancedModelFile(
      path: "tokenizer.model",
      byteCount: 4_689_074,
      sha256: "1299c11d7cf632ef3b4e11937501358ada021bbdf7c47638d13c0ee982f2e79c"
    ),
    EnhancedModelFile(
      path: "tokenizer_config.json",
      byteCount: 1_156_999,
      sha256: "bfe25c2735e395407beb78456ea9a6984a1f00d8c16fa04a8b75f2a614cf53e1"
    ),
  ]

  static let localRepositoryName = "gemma-3-4b-it-qat-4bit"
  static let mlxSwiftLMRevision =
    "bd4b7434e6bdb588c7ef55706ff8904cb7fd4c57"
  static let mlxSwiftVersion = "0.31.6"
  static let swiftTransformersVersion = "1.3.0"
  static let runtimeABI =
    "mlx-swift-lm@\(mlxSwiftLMRevision);mlx-swift@\(mlxSwiftVersion);swift-transformers@\(swiftTransformersVersion)"
  static let conversion = "MLX"
  static let quantization = "QAT 4-bit"
  static let license = "Gemma Terms of Use"
  static let languages = ["en"]
  static let architectures = ["arm64"]

  @MainActor
  static func make(
    admittedBaseRoot: URL,
    capacityProvider: @escaping @Sendable () throws -> Int64 = {
      try EnhancedModelManager.liveAvailableCapacity()
    },
    architectureProvider: @escaping @Sendable () -> Bool = {
      EnhancedModelManager.isAppleSilicon()
    },
    modelMutationWillBegin: @escaping @Sendable () async -> Void = {},
    startup: @escaping @MainActor () async throws -> Void,
    calibrate: @escaping @MainActor () async throws -> Void,
    applicationResourceRoot: URL? = Bundle.main.resourceURL,
    moduleBundle: Bundle? = FleckAppResourceBundle.defaultModuleBundle(),
    pendingCleanupModelID: String? = nil,
    qualification: GemmaCleanupModelQualification? = nil
  ) throws -> AdmittedModelSignedConfiguration {
    if pendingCleanupModelID == GemmaCleanup8BitModelSpecification.modelID,
       let qualification,
       let availableBytes = try? capacityProvider()
    {
      let architectureSupported = architectureProvider()
      if let descriptor = GemmaCleanupModelSelection.resolveQualifiedAlternative(
        pendingModelID: pendingCleanupModelID,
        role: .cleanup,
        qualification: qualification,
        architectureSupported: architectureSupported,
        physicalMemoryBytes: ProcessInfo.processInfo.physicalMemory,
        availableDiskBytes: availableBytes
      ) {
        let manifest = GemmaCleanup8BitModelSpecification.manifest
        let artifactIdentity = EnhancedModelArtifactIdentity(
          role: .cleanup,
          sourceRepository: descriptor.source,
          modelID: descriptor.modelID,
          revision: descriptor.revision,
          license: descriptor.license,
          runtimeABI: descriptor.runtimeABI,
          conversion: descriptor.conversion,
          quantization: descriptor.quantization,
          files: descriptor.files,
          downloadBytes: descriptor.downloadBytes,
          installedBytes: descriptor.installedBytes,
          requiredCapacityBytes: descriptor.requiredCapacityBytes
        )
        try AdmittedModelArtifactBinding.validate(
          descriptor: descriptor,
          artifact: artifactIdentity,
          manifest: manifest
        )
        let hardware = AdmittedModelHardwareProfile(
          architecture: "arm64",
          requestedLanguages: Set(descriptor.languages),
          availableBytes: availableBytes
        )
        let manager = try EnhancedModelManager(
          admittedBaseRoot: admittedBaseRoot,
          descriptor: descriptor,
          manifest: manifest,
          artifactIdentity: artifactIdentity,
          trustedManifests: [manifest],
          capacityProvider: capacityProvider,
          architectureProvider: { architectureSupported },
          cleanupWillBegin: modelMutationWillBegin,
          removalWillBegin: modelMutationWillBegin,
          localRepositoryName: GemmaCleanup8BitModelSpecification.localRepositoryName
        )
        return AdmittedModelSignedConfiguration(
          rawDescriptor: GemmaCleanup8BitModelSpecification.rawDescriptor,
          hardware: hardware,
          manager: manager,
          startup: startup,
          calibrate: calibrate
        )
      }
    }

    let manifest = try loadManifest(
      applicationResourceRoot: applicationResourceRoot,
      moduleBundle: moduleBundle
    )
    guard manifest.schemaVersion == 1,
          manifest.modelID == expectedModelID,
          manifest.revision == expectedRevision,
          manifest.totalByteCount == expectedManifestTotal,
          manifest.files.count == expectedManifestFileCount,
          manifest.files == expectedManifestFiles else {
      throw GemmaCleanupTestConfigurationError.unexpectedManifestIdentity
    }
    guard let sourceRepository = URL(string: sourceRepositoryString) else {
      throw GemmaCleanupTestConfigurationError.invalidSourceRepository
    }
    let notices = try loadNotices(
      applicationResourceRoot: applicationResourceRoot,
      moduleBundle: moduleBundle
    )
    let files = manifest.files.map {
      AdmittedModelFile(
        path: $0.path,
        byteCount: $0.byteCount,
        sha256: $0.sha256
      )
    }
    let rawDescriptor = RawAdmittedModelDescriptor(
      role: .cleanup,
      modelID: manifest.modelID,
      revision: manifest.revision,
      runtimeABI: runtimeABI,
      conversion: conversion,
      quantization: quantization,
      license: license,
      notices: notices,
      source: sourceRepository,
      files: files,
      downloadBytes: manifest.totalByteCount,
      installedBytes: manifest.totalByteCount,
      languages: languages,
      architectures: architectures
    )
    let descriptor = try AdmittedModelDescriptor(validating: rawDescriptor)
    let artifactIdentity = EnhancedModelArtifactIdentity(
      role: .cleanup,
      sourceRepository: sourceRepository,
      modelID: descriptor.modelID,
      revision: descriptor.revision,
      license: descriptor.license,
      runtimeABI: descriptor.runtimeABI,
      conversion: descriptor.conversion,
      quantization: descriptor.quantization,
      files: files,
      downloadBytes: manifest.totalByteCount,
      installedBytes: descriptor.installedBytes,
      requiredCapacityBytes: descriptor.requiredCapacityBytes
    )
    try AdmittedModelArtifactBinding.validate(
      descriptor: descriptor,
      artifact: artifactIdentity,
      manifest: manifest
    )

    let architectureSupported = architectureProvider()
    let hardware = AdmittedModelHardwareProfile(
      architecture: architectureSupported ? "arm64" : "x86_64",
      requestedLanguages: Set(languages),
      availableBytes: try capacityProvider()
    )
    let manager = try EnhancedModelManager(
      admittedBaseRoot: admittedBaseRoot,
      descriptor: descriptor,
      manifest: manifest,
      artifactIdentity: artifactIdentity,
      trustedManifests: [manifest],
      capacityProvider: capacityProvider,
      architectureProvider: { architectureSupported },
      cleanupWillBegin: modelMutationWillBegin,
      removalWillBegin: modelMutationWillBegin,
      localRepositoryName: localRepositoryName
    )
    return AdmittedModelSignedConfiguration(
      rawDescriptor: rawDescriptor,
      hardware: hardware,
      manager: manager,
      startup: startup,
      calibrate: {
        try await calibrate()
        _ = await Task.detached(priority: .utility) {
          LegacyCleanupModelRemoval.removeInstalledCopy(in: admittedBaseRoot)
        }.value
      }
    )
  }

  private static func loadManifest(
    applicationResourceRoot: URL?,
    moduleBundle: Bundle?
  ) throws -> EnhancedModelManifest {
    let url = try resourceURL(
      name: "GemmaCleanupModelManifest",
      fileExtension: "json",
      applicationResourceRoot: applicationResourceRoot,
      moduleBundle: moduleBundle
    )
    do {
      return try JSONDecoder().decode(
        EnhancedModelManifest.self,
        from: Data(contentsOf: url)
      )
    } catch is DecodingError {
      throw GemmaCleanupTestConfigurationError.invalidManifest
    } catch {
      throw GemmaCleanupTestConfigurationError.unreadableResource(
        url.lastPathComponent
      )
    }
  }

  private static func loadNotices(
    applicationResourceRoot: URL?,
    moduleBundle: Bundle?
  ) throws -> String {
    let url = try resourceURL(
      name: "GemmaCleanupNotice",
      fileExtension: "md",
      applicationResourceRoot: applicationResourceRoot,
      moduleBundle: moduleBundle
    )
    do {
      return try String(contentsOf: url, encoding: .utf8)
    } catch {
      throw GemmaCleanupTestConfigurationError.unreadableResource(
        url.lastPathComponent
      )
    }
  }

  private static func resourceURL(
    name: String,
    fileExtension: String,
    applicationResourceRoot: URL?,
    moduleBundle: Bundle?
  ) throws -> URL {
    do {
      return try FleckAppResourceBundle.url(
        forResource: name,
        withExtension: fileExtension,
        applicationResourceRoot: applicationResourceRoot,
        moduleBundle: moduleBundle
      )
    } catch FleckAppResourceBundleError.missingResource(let resource) {
      throw GemmaCleanupTestConfigurationError.missingResource(resource)
    } catch {
      throw GemmaCleanupTestConfigurationError.unreadableResource(
        "\(name).\(fileExtension)"
      )
    }
  }
}
#endif
