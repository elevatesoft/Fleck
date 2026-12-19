import Foundation
import Testing

@testable import FleckApp

@Test func automaticStylesFollowDepth() {
  #expect(EditorListEngine.automaticBullet(depth: 0) == .disc)
  #expect(EditorListEngine.automaticBullet(depth: 1) == .circle)
  #expect(EditorListEngine.automaticBullet(depth: 2) == .square)
  #expect(EditorListEngine.automaticBullet(depth: 3) == .disc)
  #expect(EditorListEngine.automaticNumber(depth: 0) == .decimal)
  #expect(EditorListEngine.automaticNumber(depth: 1) == .alphabetic)
  #expect(EditorListEngine.automaticNumber(depth: 2) == .roman)
}

@Test func toolbarIndentPreservesConcreteStylesAtEveryDepth() {
  #expect(
    EditorListEngine.indentPreservingStyle(
      "i. Roman",
      removing: false,
      preferredNumberStyle: .roman
    ) == "    i. Roman"
  )
  #expect(
    EditorListEngine.indentPreservingStyle(
      "▪ Square",
      removing: false
    ) == "    ▪ Square"
  )
  #expect(
    EditorListEngine.indentPreservingStyle(
      "1. Decimal",
      removing: false,
      preferredNumberStyle: .decimal
    ) == "    1. Decimal"
  )
  #expect(
    EditorListEngine.indentPreservingStyle(
      "● Complete",
      removing: false
    ) == "    ● Complete"
  )
  #expect(EditorListEngine.indentPreservingStyle("- Legacy", removing: false) == "    - Legacy")
  #expect(EditorListEngine.indentPreservingStyle("1) Legacy", removing: false) == "    1) Legacy")
}

@Test func parserRecognizesSupportedMarkers() {
  #expect(EditorListEngine.parse("• Item")?.style == .bullet(.disc))
  #expect(EditorListEngine.parse("    ◦ Child")?.depth == 1)
  #expect(EditorListEngine.parse("▪ Item")?.style == .bullet(.square))
  #expect(EditorListEngine.parse("– Item")?.style == .bullet(.dash))
  #expect(EditorListEngine.parse("2. Item")?.style == .number(.decimal))
  #expect(EditorListEngine.parse("    b. Child")?.style == .number(.alphabetic))
  #expect(EditorListEngine.parse("    i. Ninth")?.style == .number(.alphabetic))
  #expect(EditorListEngine.parse("        i. First")?.style == .number(.roman))
  #expect(EditorListEngine.parse("        ii. Child")?.style == .number(.roman))
  #expect(EditorListEngine.parse("○ Task")?.style == .checklist)
  #expect(EditorListEngine.parse("● Done")?.isChecklistComplete == true)
  #expect(EditorListEngine.parse("not. a list") == nil)
}

@Test func parserAcceptsLegacyMarkers() {
  #expect(EditorListEngine.parse("- Legacy")?.style == .bullet(.disc))
  #expect(EditorListEngine.parse("* Legacy")?.style == .bullet(.disc))
  #expect(EditorListEngine.parse("+ Legacy")?.style == .bullet(.disc))
  #expect(EditorListEngine.parse("1) Legacy")?.style == .number(.decimal))
}

@Test func checklistPrefixProbePreservesParsingAtUTF16ParagraphOffsets() {
  let prefix = "👩🏽‍💻 Lead\r\n"
  let samples = [
    "○ Open 👩🏽‍💻", "    ● Done", "        ○ ", " ○ Not indented",
    "\u{2028}○ After a line separator", "\u{000B}    ● After a vertical tab",
    "●\u{FE0F} Variation", "○ \u{301}Combined space", "○\tTab",
    "- [ ] Markdown", "• Bullet", "1. Number", "Prose ○ within", "        ", "",
  ]
  for sample in samples {
    let text = (prefix + sample + "\r\n") as NSString
    let start = prefix.utf16.count
    let range = text.paragraphRange(for: NSRange(location: start, length: 0))
    #expect(range.location == start)
    let parsed = EditorListEngine.parse(
      text.substring(with: range).trimmingCharacters(in: .newlines)
    )
    if sample.hasPrefix("\u{2028}") || sample.hasPrefix("\u{000B}") {
      #expect(parsed?.style == .checklist)
    }
    let possible = EditorListEngine.mayStartChecklist(in: range, text: text)
    if parsed?.style == .checklist {
      #expect(possible, "Native prefix at UTF-16 offset \(start): \(sample)")
    }
    if sample == "Prose ○ within" || sample == "- [ ] Markdown" {
      #expect(!possible)
    }
  }
}

@Test func togglingListsReplacesOrRemovesMarkers() {
  #expect(
    EditorListEngine.toggle(style: .bullet(.square), in: "One\nTwo")
      == "▪ One\n▪ Two"
  )
  #expect(
    EditorListEngine.toggle(style: .bullet(.square), in: "▪ One\n▪ Two")
      == "One\nTwo"
  )
  #expect(
    EditorListEngine.toggle(style: .number(.alphabetic), in: "• One\n• Two")
      == "a. One\nb. Two"
  )
  #expect(
    EditorListEngine.toggle(style: .checklist, in: "One\n\nTwo")
      == "○ One\n\n○ Two"
  )
}

@Test func emptyParagraphTogglesCreateAndRemoveRealMarkers() {
  #expect(EditorListEngine.toggle(style: .bullet(.disc), in: "") == "• ")
  #expect(EditorListEngine.toggle(style: .number(.decimal), in: "") == "1. ")
  #expect(EditorListEngine.toggle(style: .checklist, in: "") == "○ ")
  #expect(EditorListEngine.toggle(style: .bullet(.disc), in: "• ") == "")
  #expect(EditorListEngine.toggle(style: .number(.decimal), in: "1. ") == "")
  #expect(EditorListEngine.toggle(style: .checklist, in: "○ ") == "")
}

@Test func emptyParagraphAutomaticTogglesPreserveTerminator() {
  #expect(EditorListEngine.toggleAutomatic(family: .bullets, in: "") == "• ")
  #expect(EditorListEngine.toggleAutomatic(family: .numbers, in: "") == "1. ")
  #expect(EditorListEngine.toggle(style: .checklist, in: "\n") == "○ \n")
  #expect(EditorListEngine.toggleAutomatic(family: .bullets, in: "\n") == "• \n")
  #expect(EditorListEngine.toggleAutomatic(family: .numbers, in: "\n") == "1. \n")
  #expect(EditorListEngine.toggle(style: .checklist, in: "○ \n") == "\n")
}

@Test func emptyInternalParagraphsRemainBlankWhenSelectionIsMultiline() {
  #expect(
    EditorListEngine.toggle(style: .bullet(.disc), in: "One\n\nTwo")
      == "• One\n\n• Two"
  )
}

@Test func automaticListsUseEachParagraphDepth() {
  let plain = "Parent\n    Child\n        Grandchild"
  let bullets = "• Parent\n    ◦ Child\n        ▪ Grandchild"
  let numbers = "1. Parent\n    a. Child\n        i. Grandchild"

  #expect(EditorListEngine.toggleAutomatic(family: .bullets, in: plain) == bullets)
  #expect(EditorListEngine.toggleAutomatic(family: .bullets, in: bullets) == plain)
  #expect(EditorListEngine.toggleAutomatic(family: .numbers, in: plain) == numbers)
}

@Test func returnAndIndentUseListHierarchy() {
  #expect(EditorListEngine.continuation(after: "1. Parent") == "2. ")
  #expect(EditorListEngine.continuation(after: "    i. Ninth") == "    j. ")
  #expect(EditorListEngine.continuation(after: "        i. First") == "        ii. ")
  #expect(
    EditorListEngine.continuation(
      after: "    i. First",
      preferredNumberStyle: .roman
    ) == "    ii. "
  )
  #expect(EditorListEngine.continuation(after: "● Done") == "○ ")
  #expect(EditorListEngine.continuation(after: "○ ") == nil)
  #expect(EditorListEngine.indent("• Child", removing: false) == "    ◦ Child")
  #expect(EditorListEngine.indent("    a. Child", removing: true) == "1. Child")
  #expect(
    EditorListEngine.indent("1. First\n2. Second", removing: false)
      == "    a. First\n    b. Second"
  )
  #expect(EditorListEngine.indent("Plain", removing: false) == "    Plain")
  #expect(EditorListEngine.indent("Plain", removing: true) == "Plain")
  #expect(EditorListEngine.indent("5. Unchanged", removing: true) == "5. Unchanged")
}

@Test func numberingRecomputesContiguousSiblingBlocks() {
  #expect(
    EditorListEngine.renumber(
      "1. Parent\n    a. Child\n1. Sibling\nPlain\n8. Separate"
    )
      == "1. Parent\n    a. Child\n2. Sibling\nPlain\n1. Separate"
  )
}

@Test func typedPrefixesAndChecklistsNormalize() {
  #expect(EditorListEngine.normalizeTypedPrefix("- ") == "• ")
  #expect(EditorListEngine.normalizeTypedPrefix("* ") == "• ")
  #expect(EditorListEngine.normalizeTypedPrefix("+ ") == "• ")
  #expect(EditorListEngine.normalizeTypedPrefix("1) ") == "1. ")
  #expect(EditorListEngine.normalizeTypedPrefix("[] ") == "○ ")
  #expect(EditorListEngine.normalizeTypedPrefix("[ ] ") == "○ ")
  #expect(EditorListEngine.normalizeTypedPrefix("word ") == nil)
  #expect(EditorListEngine.toggleChecklist("○ Task") == "● Task")
  #expect(EditorListEngine.toggleChecklist("● Task") == "○ Task")
  #expect(EditorListEngine.toggleChecklist("• Not a task") == "• Not a task")
}

@Test func listFastRejectNeverHidesAParsableLine() {
  let samples = [
    "", " ", "a", "ab", "word", "word more", "    word", "   word", "- item", "-- item", "* x", "+ x",
    "• x", "◦ x", "▪ x", "– x", "○ x", "● x", "1. x", "12. x", "1) x", "a. x", "ab. x", "iv. x", "i. x",
    "1.5 x", "v1 x", "1.) x", "...", "x. y", "word\tmore", "word\u{A0}more", "wörd more", "e\u{301}x more",
    "ab\u{301} more", "ab\u{301}", "    - nested", "      odd", "\t- tab", "word)", "word.", "10) x",
    "[ ] x", "[x] x", "-> x", "** x", ">> x", "1] x", "--- x", "+- x", "-\u{301} x", "ab😀 x", "a\u{200D}b x", "Hello world. This is prose.", "2026-12-13 notes", "TODO: later",
  ]
  for line in samples {
    let ns = line as NSString
    if EditorListEngine.cannotStartListItem(in: NSRange(location: 0, length: ns.length), text: ns) {
      #expect(EditorListEngine.parse(line) == nil, "\(line.debugDescription)")
    }
  }
  let document = "Intro line\nword more\n- item\n1. first\nab) x\n    nested text\nlast paragraph" as NSString
  var location = 0
  while location < document.length {
    let range = document.paragraphRange(for: NSRange(location: location, length: 0))
    let paragraph = document.substring(with: range).trimmingCharacters(in: .newlines)
    if EditorListEngine.cannotStartListItem(in: range, text: document) {
      #expect(EditorListEngine.parse(paragraph) == nil, "\(paragraph.debugDescription)")
    }
    location = NSMaxRange(range)
  }
  let prose = "Plain prose paragraph" as NSString
  #expect(
    EditorListEngine.cannotStartListItem(in: NSRange(location: 0, length: prose.length), text: prose))
}
