import Foundation
import Testing

@Suite
struct UnappliedContainsReferenceSourceTests {
  @Test
  func listedSourceFilesOnlyCallContainsThroughAClosure() throws {
    let packageRoot = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
    let listedPaths = [
      "Sources/FleckApp/AppState.swift",
      "Sources/FleckApp/EditorNoteDataTarget.swift",
      "Sources/FleckApp/NativeRichTextEditor.swift",
      "Sources/FleckApp/NoteDataPanel.swift",
      "Sources/FleckApp/SettingsNumericValue.swift",
      "Sources/FleckApp/SettingsSearch.swift",
      "Sources/FleckApp/ShellArgument.swift",
      "Sources/FleckApp/FaithfulCleanupValidator.swift",
      "Sources/FleckApp/DictationSectionInsertion.swift",
      "Sources/FleckCore/LocalWritingCorpus.swift",
    ]
    let reference = try NSRegularExpression(pattern: #"\.contains\b(?!\s*[(<{])"#)
    var scanned = 0
    var missing: [String] = []
    var offenders: [String] = []
    for path in listedPaths {
      let file = packageRoot.appendingPathComponent(path)
      var isDirectory: ObjCBool = false
      guard FileManager.default.fileExists(atPath: file.path, isDirectory: &isDirectory),
        !isDirectory.boolValue
      else {
        missing.append(path)
        continue
      }
      scanned += 1
      let text = try String(contentsOf: file, encoding: .utf8)
      var lineNumber = 0
      text.enumerateLines { line, _ in
        lineNumber += 1
        guard !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") else { return }
        let range = NSRange(line.startIndex..., in: line)
        if reference.firstMatch(in: line, range: range) != nil {
          offenders.append("\(path):\(lineNumber)")
        }
      }
    }
    #expect(listedPaths.count == 10)
    #expect(scanned == listedPaths.count, "Unscanned source files: \(missing)")
    #expect(
      offenders.isEmpty,
      "Unapplied .contains reference: Release builds can miscompile unapplied CharacterSet and Set method references. Call it in a closure instead: \(offenders)"
    )
  }
}
