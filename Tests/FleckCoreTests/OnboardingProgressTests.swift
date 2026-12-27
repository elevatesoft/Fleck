import Foundation
import Testing

@testable import FleckCore

@Test func onboardingProgressRoundTripsEveryStep() throws {
  for step in OnboardingStep.allCases {
    let value = OnboardingProgress(
      flowVersion: OnboardingProgress.currentFlowVersion,
      status: .inProgress(step: step)
    )
    let decoded = try JSONDecoder().decode(
      OnboardingProgress.self,
      from: JSONEncoder().encode(value)
    )
    #expect(decoded == value)
  }
}

private struct FirstFlowProgress: Decodable {
  enum Step: String, Codable { case welcome, firstNote, dictation, permissions, getFleck }
  enum Cursor: String, Codable { case microphone, speechRecognition, inputMonitoring, compatibility }
  enum Status: Codable, Equatable { case inProgress(step: Step), completed, existingUserExempt }

  let flowVersion: Int
  let status: Status
  let permissionCursor: Cursor
}

@Test func earlierBuildsCanReadProgressSavedByThisFlow() throws {
  let expected: [OnboardingStep: FirstFlowProgress.Step] = [
    .welcome: .welcome, .firstNote: .firstNote, .models: .dictation,
    .dictationAccess: .permissions, .dictationKey: .permissions, .dictationTry: .permissions,
    .agents: .getFleck, .finish: .getFleck,
  ]
  func reread(_ status: OnboardingProgress.Status) throws -> FirstFlowProgress {
    var preferences = AppPreferences()
    preferences.onboardingProgress = .init(status: status)
    struct Saved: Decodable { let onboardingProgress: FirstFlowProgress }
    return try JSONDecoder().decode(Saved.self, from: JSONEncoder().encode(preferences))
      .onboardingProgress
  }
  for step in OnboardingStep.allCases {
    let saved = try reread(.inProgress(step: step))
    #expect(saved.status == .inProgress(step: try #require(expected[step])))
    #expect(saved.permissionCursor == .microphone)
  }
  #expect(try reread(.completed).status == .completed)
  #expect(try reread(.existingUserExempt).status == .existingUserExempt)
}

@Test func onboardingProgressHasStableOrderAndVersion() {
  #expect(OnboardingStep.allCases == [
    .welcome, .firstNote, .models, .dictationAccess, .dictationKey, .dictationTry, .agents,
    .finish,
  ])
  #expect(OnboardingProgress.currentFlowVersion == 2)
}

@Test(arguments: [
  ("welcome", OnboardingStep.welcome), ("firstNote", .firstNote),
  ("dictation", .dictationAccess), ("permissions", .dictationAccess), ("getFleck", .finish),
  ("dictationSaved", .agents),
])
func firstFlowProgressResumesAtTheMatchingStep(saved: String, expected: OnboardingStep) throws {
  let json = """
    {"flowVersion":1,"status":{"inProgress":{"step":"\(saved)"}},"permissionCursor":"inputMonitoring"}
    """
  let decoded = try JSONDecoder().decode(OnboardingProgress.self, from: Data(json.utf8))
  #expect(decoded.status == .inProgress(step: expected))
}
