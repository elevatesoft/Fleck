import FleckCore
import Foundation

extension AppPreferences {
  static let legacyCleanupModelID = "mlx-community/gemma-3-1b-it-qat-4bit"
  static let currentCleanupModelID = "mlx-community/gemma-3-4b-it-qat-4bit"

  func migratingLegacyCleanupModel() -> AppPreferences {
    var migrated = self
    let legacyPin = "cleanup:" + Self.legacyCleanupModelID
    if migrated.pinnedLocalModelKeys.contains(legacyPin) {
      var keys = Set(migrated.pinnedLocalModelKeys)
      keys.remove(legacyPin)
      keys.insert("cleanup:" + Self.currentCleanupModelID)
      migrated.pinnedLocalModelKeys = keys.sorted()
    }
    if migrated.pendingCleanupModelID == Self.legacyCleanupModelID {
      migrated.pendingCleanupModelID = Self.currentCleanupModelID
    }
    return migrated
  }
}
