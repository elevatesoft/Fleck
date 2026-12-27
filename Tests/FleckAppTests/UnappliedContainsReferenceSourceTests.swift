import Foundation
import Testing

@Suite
struct UnappliedContainsReferenceSourceTests {
  @Test
  func noSourceFilePassesAnUnappliedContainsReference() throws {
    let sources = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .appendingPathComponent("Sources")
      .resolvingSymlinksInPath()
    var isDirectory: ObjCBool = false
    #expect(FileManager.default.fileExists(atPath: sources.path, isDirectory: &isDirectory) && isDirectory.boolValue)
    let enumerator = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
    let reference = try NSRegularExpression(pattern: #"\.contains\b(?!\s*[(<{])"#)
    var scanned = 0
    var offenders: [String] = []
    for case let file as URL in enumerator where file.pathExtension == "swift" {
      scanned += 1
      let text = try String(contentsOf: file, encoding: .utf8)
      var lineNumber = 0
      text.enumerateLines { line, _ in
        lineNumber += 1
        guard !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") else { return }
        let range = NSRange(line.startIndex..., in: line)
        if reference.firstMatch(in: line, range: range) != nil {
          offenders.append("\(file.lastPathComponent):\(lineNumber)")
        }
      }
    }
    #expect(scanned > 100)
    #expect(
      offenders.isEmpty,
      "Unapplied .contains reference: Release builds return the inverse for CharacterSet. Call it in a closure instead: \(offenders)"
    )
  }
}
