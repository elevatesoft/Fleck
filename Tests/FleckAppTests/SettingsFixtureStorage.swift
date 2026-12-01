import Darwin
import Foundation

func settingsFixtureTemporaryDirectory() -> URL {
  guard let root = getenv("FLECK_TEST_SETTINGS_FIXTURE_TEMP") else {
    return FileManager.default.temporaryDirectory
  }
  return URL(fileURLWithPath: String(cString: root), isDirectory: true)
}
