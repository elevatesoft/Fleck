import CoreGraphics
import FleckCore
import Foundation
import Testing

@testable import FleckApp

@Test func onboardingLayoutMatchesTheDesignAtItsOwnSize() {
  let layout = OnboardingLayout(size: CGSize(width: 1_280, height: 800), clockWidth: 112)
  #expect(layout.contentTop == 190)
  #expect(layout.stageSize == CGSize(width: 832, height: 776))
  #expect(layout.notesSize(for: .firstNote) == CGSize(width: 638, height: 461))
  #expect(layout.notesOrigin(for: .firstNote) == CGPoint(x: 97, y: 157.5))
  #expect(layout.notesOrigin(for: .dictationTry) == CGPoint(x: 97, y: 130.5))
  #expect(layout.notesOrigin(for: .finish) == CGPoint(x: 12.5, y: 32))
  #expect(layout.notesSize(for: .finish) == CGSize(width: 638, height: 461))
}

@Test func onboardingLayoutKeepsEverythingInsideTheStageAtTheMinimumSize() {
  let size = OnboardingWindowPresenter.minimumSize
  let layout = OnboardingLayout(size: size)
  #expect(layout.contentTop == 72)
  for step in OnboardingStep.allCases {
    let frame = CGRect(origin: layout.notesOrigin(for: step), size: layout.notesSize(for: step))
    #expect(CGRect(origin: .zero, size: layout.stageSize).contains(frame), "\(step)")
  }
}

@Test(arguments: [CGFloat(112), 150, 36, 60])
func onboardingNotesHangFromTheFleckMenuBarItem(clockWidth: CGFloat) {
  let size = clockWidth > 100 ? CGSize(width: 1_280, height: 800) : OnboardingWindowPresenter.minimumSize
  let layout = OnboardingLayout(size: size, clockWidth: clockWidth)
  let frame = CGRect(origin: layout.notesOrigin(for: .finish), size: layout.notesSize(for: .finish))
  #expect(frame.maxX == layout.fleckItemMaxX - 2)
  #expect(frame.minX >= 8)
}

@Test func onboardingScreensUseTheDesignedCopy() {
  let headings = OnboardingStep.allCases.map {
    let screen = OnboardingScreenPresentation(step: $0)
    return [screen.title, screen.subtitle ?? "", screen.primaryTitle, screen.skipTitle ?? ""]
  }
  #expect(headings == [
    ["Welcome to Fleck", "Notes in your menu bar", "Get started", ""],
    ["Write your first note", "Just start typing", "Continue", ""],
    ["Talk instead of type", "Dictation is optional", "Continue", "Skip dictation"],
    ["Let Fleck hear you", "Allow three things, once", "Continue", "Skip dictation"],
    ["Pick your talk key", "Hold it to talk, in any app", "Continue", "Skip dictation"],
    ["Try it", "Hold Right Option to talk", "Continue", "Skip"],
    ["Connect an AI app", "Optional, for coding tools", "Continue", ""],
    ["You're all set", "Fleck lives in your menu bar", "Open Fleck", ""],
  ])
  #expect(!OnboardingScreenPresentation(step: .welcome).showsBack)
  #expect(!OnboardingScreenPresentation(step: .finish).showsBack)
}

@Test func onboardingCopyFollowsTheRealKeyFolderAndModels() {
  #expect(
    OnboardingScreenPresentation(step: .dictationTry, modifier: .leftCommand).subtitle
      == "Hold Left Command to talk"
  )
  let saved = OnboardingScreenPresentation(step: .dictationTry, savedNoteTitle: "Inbox")
  #expect(saved.subtitle == "Saved to Inbox")
  #expect(saved.skipTitle == nil)
  let speechOnly = OnboardingScreenPresentation(step: .models, modelCount: 1)
  #expect(speechOnly.body.hasSuffix("You can keep going while it downloads."))
  let installed = OnboardingScreenPresentation(step: .models, isVoiceModelInstalled: true)
  #expect(!installed.body.contains("downloads"))
  let withoutDictation = OnboardingScreenPresentation(step: .finish, isDictationReady: false)
  #expect(!withoutDictation.body.contains("talk"))
  #expect(
    OnboardingScreenPresentation(step: .dictationAccess, modelCount: 0).subtitle
      == "Dictation is optional"
  )
}

@Test func onboardingShowsTheNotesWindowOnlyWhereItIsTheSubject() {
  #expect(
    OnboardingStep.allCases.filter(OnboardingLayout.showsNotes) == [
      .welcome, .firstNote, .dictationAccess, .dictationTry, .finish,
    ]
  )
}

@Test func themeRevealCoversTheFarthestCorner() {
  let radius = OnboardingRevealMask.radius(in: CGSize(width: 1_280, height: 800))
  #expect(abs(radius - (hypot(1_280 - 104, 800 - 26) + 2)) < 0.001)
}

@Test(arguments: [
  ("en_US", "Tue Dec 22  7:05 PM"), ("en_GB", "Tue 22 Dec  19:05"), ("de_DE", "Di. 22. Dez.  19:05"),
])
func onboardingMenuBarClockFollowsTheRegion(identifier: String, expected: String) throws {
  let date = try #require(
    Calendar.current.date(
      from: DateComponents(year: 2026, month: 12, day: 22, hour: 19, minute: 5)
    )
  )
  let clock = OnboardingMenuBar.clock(date, locale: Locale(identifier: identifier))
  #expect(clock.replacingOccurrences(of: "\u{202F}", with: " ") == expected)
}
