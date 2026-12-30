import FleckCore
import Testing

@testable import FleckApp

@Test func legacyCleanupPinAndPendingModelMoveToTheCurrentModel() {
  let preferences = AppPreferences(
    pendingCleanupModelID: "mlx-community/gemma-3-1b-it-qat-4bit",
    pinnedLocalModelKeys: [
      "cleanup:mlx-community/gemma-3-1b-it-qat-4bit",
      "asr:FluidInference/parakeet-tdt-0.6b-v2-coreml",
    ]
  )

  let migrated = preferences.migratingLegacyCleanupModel()

  #expect(migrated.pendingCleanupModelID == "mlx-community/gemma-3-4b-it-qat-4bit")
  #expect(migrated.pinnedLocalModelKeys == [
    "asr:FluidInference/parakeet-tdt-0.6b-v2-coreml",
    "cleanup:mlx-community/gemma-3-4b-it-qat-4bit",
  ])
  #expect(migrated.migratingLegacyCleanupModel() == migrated)
}

@Test func cleanupMigrationLeavesOtherPreferencesAlone() {
  let preferences = AppPreferences(
    pendingCleanupModelID: "mlx-community/gemma-3-1b-it-8bit",
    pinnedLocalModelKeys: ["cleanup:mlx-community/gemma-3-1b-it-8bit"]
  )

  #expect(preferences.migratingLegacyCleanupModel() == preferences)
}
