import Foundation
import Testing

@testable import FleckCore

@Test func notePreviewSkipsTheRepeatedTitleAndMarkdownMarks() {
  let body = "## Retry budget\n\nWorking notes for `retry` budget.\n\n- [ ] Draft the first pass\n- [x] Collect 2 - 3 questions\n- Follow up"
  #expect(
    NotePreview.text(of: body, title: "Retry budget")
      == "Working notes for retry budget. Draft the first pass Collect 2 - 3 questions Follow up")
  #expect(NotePreview.text(of: "## Old retry sketch", title: "Old retry sketch") == "")
  #expect(NotePreview.text(of: "#tag and #1", title: "Tags") == "#tag and #1")
  #expect(NotePreview.text(of: "", title: "Untitled") == "")
}

@Test func notePreviewKeepsTheMatchNearTheStart() throws {
  let filler = String(repeating: "Earlier words here. ", count: 40)
  for body in [filler + "Then the needle appears.", "# Title\n" + filler + "\n- [ ] Find the needle now\nEnd", "needle"] {
    let location = (body as NSString).range(of: "needle").location
    let preview = NotePreview.text(of: body, title: "Title", around: location)
    let match = try #require(preview.range(of: "needle"))
    #expect(preview.distance(from: preview.startIndex, to: match.lowerBound) <= 49)
  }
}

@Test func notePreviewShowsLinkTitlesWithoutTheirAddress() throws {
  let id = UUID()
  let link = NoteLinkFormatter.markdown(label: "Webhook retries", targetNoteID: id)
  let body = "# Refunds API\n- Reject refunds older than 180 days\n- Failed refund events use \(link).\n- Done"
  let location = try #require(NoteLinkParser.links(in: body).first).labelRange.location
  let preview = NotePreview.text(of: body, title: "Refunds API", around: location)
  #expect(preview.contains("Failed refund events use Webhook retries. Done"))
  #expect(!preview.contains("fleck://"))
  #expect(preview.hasPrefix("…Failed"))
}

@Test func notePreviewSurvivesAMatchPastTheEndOfAShortenedNote() {
  let body = String(repeating: "word ", count: 100) + "\n"
  let length = (body as NSString).length
  for location in [length, length + 500] {
    #expect(!NotePreview.text(of: body, title: "Title", around: location).contains("\n"))
  }
  #expect(NotePreview.text(of: "", title: "Title", around: 40) == "")
}

@Test func notePreviewDropsALinkCutOffAtTheEnd() {
  for padding in 0..<70 {
    let link = "- " + NoteLinkFormatter.markdown(label: "Plan", targetNoteID: UUID()) + "\n"
    let body = String(repeating: "a", count: padding) + "\n" + String(repeating: link, count: 14)
    let preview = NotePreview.text(of: body, title: "Title")
    #expect(preview.contains("Plan Plan"))
    #expect(!preview.contains("fleck:"))
  }
}
