import Testing

@testable import FleckApp

struct DictationDeterministicFormatTests {
  @Test(arguments: [
    ("we should not send it", "We should not send it."),
    ("i think we can ship this tomorrow", "I think we can ship this tomorrow."),
    ("i'm ready and i’ll send it", "I'm ready and I’ll send it."),
    ("send it. then call me", "send it. Then call me."),
    ("the plan, i guess i need more time", "The plan, I guess I need more time."),
    ("thanks for waiting", "Thanks for waiting.")
  ])
  func formatsClearEnglishProse(_ pair: (input: String, expected: String)) {
    #expect(format(pair.input) == pair.expected)
  }

  @Test(arguments: [
    "kindly review the draft",
    "the meeting is at noon right",
    "i in range",
    "see https://example.com/a",
    "run npm install --save left-pad",
    "the path is ~/Documents/a_b.txt",
    "version 2.1 is out e.g. the beta",
    "你好 we should go",
    "ok"
  ])
  func leavesAmbiguousCodeAndNonEnglishTextAlone(_ input: String) {
    let result = format(input)
    #expect(result == input || result == input.prefix(1).uppercased() + input.dropFirst())
    #expect(!result.hasSuffix("?") && !result.hasSuffix("!"))
  }

  @Test func leavesEmbeddedAndAmbiguousQuestionsUnterminated() {
    for input in ["we know what to do", "so who is coming", "can the peaches tonight"] {
      #expect(!format(input).hasSuffix("."))
      #expect(!format(input).contains("?"))
    }
  }

  @Test(arguments: [
    ("what time is the meeting", "What time is the meeting?"),
    ("can we move the meeting", "Can we move the meeting?"),
    ("where is the spare key", "Where is the spare key?"),
    ("what color was the cable", "What color was the cable?"),
    ("who is presenting", "Who is presenting?"),
    ("where’s the exit", "Where’s the exit?"),
    ("could you bring the folder", "Could you bring the folder?"),
    ("is the side door locked", "Is the side door locked?"),
    ("did you see the update", "Did you see the update?"),
    ("when does the store close", "When does the store close?"),
    ("we moved the bins. when can we collect them", "We moved the bins. When can we collect them?")
  ])
  func punctuatesClearQuestions(_ pair: (input: String, expected: String)) {
    #expect(format(pair.input) == pair.expected)
  }

  @Test(arguments: [
    "I wonder why the label peeled",
    "What is done is done",
    "What is there is good enough",
    "What matters is the timetable",
    "How the team did it is a mystery",
    "When is fine for me",
    "Do it again",
    "Have it your way",
    "May you live a long life",
    "are we there yet.",
    "where is `config_map`",
    #"she wrote "hello. can you mail it"#,
    "read Dr. who is coming"
  ])
  func doesNotInferAQuestionFromAnAmbiguousOpening(_ input: String) {
    #expect(!format(input).hasSuffix("?"))
  }

  @Test func doesNotInferAQuestionAtAForcedCut() {
    #expect(
      DictationDeterministicFormat.format(
        "can you bring the folder",
        protectedForms: [],
        beginsSentence: false,
        endsSentence: true
      ) == "can you bring the folder"
    )
  }

  @Test func preservesProtectedWordsAndAbbreviationBoundaries() {
    #expect(format("the Dr. smith visit", protectedForms: []) == "The Dr. smith visit")
    #expect(format("please see aster labs", protectedForms: ["please see"]) == "please see aster labs")
    #expect(format("we use e.g. the beta build") == "We use e.g. the beta build")
  }

  @Test func doesNotTerminateOrCapitalizeAMidSentenceCut() {
    #expect(
      DictationDeterministicFormat.format(
        "we should ship the build",
        protectedForms: [],
        beginsSentence: false,
        endsSentence: false
      ) == "we should ship the build"
    )
  }

  @Test(arguments: [
    ("I need the chemistry lab report.", true),
    ("Send it to Priya, then call me.", true),
    ("we need the report.", false),
    ("We need the report", false),
    ("We need the the report.", false),
    ("We met on monday.", false),
    ("The color is red, actually, blue.", false),
    ("I mean, the color is red.", false),
    ("First privacy. Second speed.", false),
    ("Um, we need the report.", false),
    ("i need the report.", false)
  ])
  func completenessSeparatesFinishedTextFromTextTheModelCouldImprove(
    _ pair: (text: String, complete: Bool)
  ) {
    #expect(
      DictationDeterministicFormat.isComplete(pair.text, beginsSentence: true, endsSentence: true)
        == pair.complete
    )
  }

  @Test func aLongUnpunctuatedRunIsNotComplete() {
    let words = Array(repeating: "Steady", count: 40).joined(separator: " ") + "."
    #expect(!DictationDeterministicFormat.isComplete(words, beginsSentence: true, endsSentence: true))
  }

  private func format(_ input: String, protectedForms: [String] = []) -> String {
    DictationDeterministicFormat.format(
      input,
      protectedForms: protectedForms,
      beginsSentence: true,
      endsSentence: true
    )
  }
}
