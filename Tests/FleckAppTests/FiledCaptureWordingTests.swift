import Testing

@testable import FleckApp

@Test(arguments: [
  ("Garden", "Uh garden cover the lettuce before lunch.", "Cover the lettuce before lunch."),
  ("Cedar website", "Cedar website the footer needs their opening hours.", "The footer needs their opening hours."),
  ("Recipes", "Add this to Recipes. Roast the carrots at 425.", "Roast the carrots at 425."),
  ("Garden", "Garden cover the lettuce—", "Cover the lettuce—"),
  ("Garden", "Garden hoses are on sale.", "Garden hoses are on sale."),
  ("Biology", "Biology is chapter nine on the midterm, right?", "Biology is chapter nine on the midterm, right?"),
  ("Biology", "Biology is the hardest class this term, isn't it?", "Biology is the hardest class this term, isn't it?"),
  ("Biology", "Biology: is chapter nine on the midterm?", "Is chapter nine on the midterm?"),
  ("Biology", "Biology is it on the midterm?", "Is it on the midterm?"),
  ("Hiring", "Hiring is slow.", "Hiring is slow."),
  ("Course readings", "Add the article on urban planning to the course readings.",
    "Add the article on urban planning to the course readings."),
])
func filedCaptureWordingUsesSharedOpeningProof(title: String, spoken: String, expected: String) {
  let request = NoteCleanupRequest(rawText: spoken, protectedForms: [], destinationTitle: title)
  #expect(FiledCaptureWording.finalText(spoken, request: request) == expected)
}

@Test func filedCaptureWordingRequiresBothViewsAndProtectsTheBody() {
  let raw = "Cedar site they want to keep Cedar in the header."
  let request = NoteCleanupRequest(rawText: raw, protectedForms: ["Cedar", "Cedar"], destinationTitle: "Cedar site")
  #expect(FiledCaptureWording.finalText(raw, request: request) == "They want to keep Cedar in the header.")
  let missing = "Cedar site they want to keep the logo in the header."
  #expect(FiledCaptureWording.finalText(missing, request: request) == missing)
  let contradicted = NoteCleanupRequest(
    rawText: raw, protectedForms: [], destinationTitle: "Cedar site",
    dictatedText: "They want to keep Cedar in the header."
  )
  #expect(FiledCaptureWording.finalText(raw, request: contradicted) == raw)
  let inbox = NoteCleanupRequest(rawText: raw, protectedForms: [])
  #expect(FiledCaptureWording.finalText(raw, request: inbox) == raw)
}

@Test(arguments: [
  ("Please ask um ask the manager.", "Please ask ask the manager.", "Please ask the manager."),
  ("We need to uh to check the build.", "We need to to check the build.", "We need to check the build."),
  ("I said ask um ask the manager. I heard ask ask earlier.", "Please ask ask the manager.", "Please ask ask the manager."),
  ("Ask um ask Noah, then ask uh ask Josie.", "Ask ask Noah, then let Josie know.", "Ask ask Noah, then let Josie know."),
  ("Ask um ask Noah.", "Ask ask Noah. Ask ask Josie.", "Ask ask Noah. Ask ask Josie."),
  ("Ask um ask Noah.", "Call or ask ask Josie.", "Call or ask ask Josie."),
  ("It was work we had had before; I knew that that mattered.", "We had had that time.", "We had had that time."),
  ("She wrote 'please ask um ask the manager now'.", "She wrote 'please ask ask the manager now'.", "She wrote 'please ask ask the manager now'."),
  ("We need to um to call.", "We need to call.", "We need to call."),
  ("I said um to day.", "To-day.", "To-day."),
])
func filedCaptureWordingOnlyCollapsesAUniqueProvenStutter(heard: String, saved: String, expected: String) {
  let request = NoteCleanupRequest(rawText: saved, protectedForms: [], dictatedText: heard)
  #expect(FiledCaptureWording.finalText(saved, request: request) == expected)
}

@Test func filedCaptureWordingDoesNotCollapseAProtectedRepeat() {
  let saved = "Please ask ask the manager."
  let request = NoteCleanupRequest(rawText: saved, protectedForms: ["ask", "ask"], dictatedText: "Please ask um ask the manager.")
  #expect(FiledCaptureWording.finalText(saved, request: request) == saved)
}
