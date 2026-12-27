#if os(macOS) && CLEAN_DICTATION_ENHANCED_CANDIDATE
import Foundation
import Testing

@testable import FleckApp

@Suite
struct GemmaCleanupModelManifestTests {
  @Test
  func pinnedManifestDecodesWithExactInventory() throws {
    let repositoryRoot = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
    let manifestURL = repositoryRoot.appendingPathComponent(
      "Sources/FleckApp/Resources/GemmaCleanupModelManifest.json"
    )
    let exists = FileManager.default.fileExists(atPath: manifestURL.path)

    #expect(exists)
    guard exists else { return }

    let manifest = try JSONDecoder().decode(
      EnhancedModelManifest.self,
      from: Data(contentsOf: manifestURL)
    )
    let expectedFiles = [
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

    #expect(manifest.schemaVersion == 1)
    #expect(manifest.modelID == "mlx-community/gemma-3-4b-it-qat-4bit")
    #expect(manifest.revision == "3d9ef289111449933c22761961f16a5df237ce2a")
    #expect(manifest.totalByteCount == 3_034_685_868)
    #expect(manifest.files == expectedFiles)
    #expect(manifest.files.reduce(Int64(0)) { $0 + $1.byteCount } == manifest.totalByteCount)
  }

  @Test
  func noticeIdentifiesPinnedModelTermsAndSeparateWeights() throws {
    let repositoryRoot = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
    let noticeURL = repositoryRoot.appendingPathComponent(
      "Sources/FleckApp/Resources/GemmaCleanupNotice.md"
    )
    let notice = try String(contentsOf: noticeURL, encoding: .utf8)

    #expect(notice.contains("mlx-community/gemma-3-4b-it-qat-4bit"))
    #expect(notice.contains("3d9ef289111449933c22761961f16a5df237ce2a"))
    #expect(notice.contains("https://ai.google.dev/gemma/terms"))
    #expect(notice.contains("locally constitutes acceptance"))
    #expect(notice.contains("Model weights are downloaded separately"))
    #expect(notice.contains("not tracked or redistributed"))
  }
}
#endif
