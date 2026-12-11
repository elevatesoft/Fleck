import Combine
import FleckCore
import Foundation
import Testing

@testable import FleckApp

@Suite @MainActor
struct AppStatePresentationProjectionTests {
  @Test func sharedBadgesFollowExactPolicyAsMembershipAndProfilesChange() async throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = LocalStore(rootURL: root)
    let profiles = AgentProfileStore(
      profilesURL: root.appendingPathComponent("profiles.json"),
      secretStore: ProjectionTestSecretStore()
    )
    let folder = try Folder(name: "Shared folder")
    let filed = Note(title: "Filed", folderID: folder.id)
    let explicit = Note(title: "Explicit")
    let unshared = Note(title: "Unshared")
    let workspace = Workspace(
      notes: [filed, explicit, unshared],
      selectedNoteID: explicit.id,
      folders: [folder]
    )
    try await store.save(workspace: workspace, preferences: .init())
    let folderProfile = try await profiles.create(name: "Folder reader").profile
    let explicitProfile = try await profiles.create(name: "Note reader").profile
    let state = AppState(store: store, agentProfileStore: profiles)
    await state.waitUntilInitialLoad()

    func expectShared(_ expected: Set<UUID>, sourceLocation: SourceLocation = #_sourceLocation) {
      #expect(state.sharedNoteIDsWithActiveProfiles == expected, sourceLocation: sourceLocation)
      for id in [filed.id, explicit.id, unshared.id] {
        let exactPolicy = !state.profilesWithReadAccess(to: id).isEmpty
        #expect(state.isSharedWithAnyActiveProfile(id) == exactPolicy, sourceLocation: sourceLocation)
      }
    }

    expectShared([])
    let folderGrant = AgentResourceGrant(
      scope: .folderIncludingFutureNotes(folderID: folder.id), authority: .propose
    )
    let explicitGrant = AgentResourceGrant(
      scope: .note(noteID: explicit.id), authority: .read
    )
    for (profile, grant) in [(folderProfile, folderGrant), (explicitProfile, explicitGrant)] {
      let revision = try #require(state.capabilityProfile(profile.id)).grantRevision
      let replacement = AgentProfileCapabilities(
        profileID: profile.id,
        grantRevision: revision + 1,
        allowedCapabilities: [.readNotes],
        grants: [grant]
      )
      #expect(
        await state.updateAgentCapabilities(replacement, expectedGrantRevision: revision) == .succeeded
      )
    }
    expectShared([filed.id, explicit.id])

    state.workspace.selectedNoteID = filed.id
    state.workspace.notes[0].body = "Edited"
    expectShared([filed.id, explicit.id])

    state.workspace.notes[0].folderID = nil
    state.workspace.notes[2].folderID = folder.id
    expectShared([explicit.id, unshared.id])

    state.workspace.folders.removeAll()
    expectShared([explicit.id])
    state.workspace.folders.append(folder)
    expectShared([explicit.id, unshared.id])

    state.workspace.notes.remove(at: 1)
    expectShared([unshared.id])
    state.workspace.notes.append(explicit)
    expectShared([explicit.id, unshared.id])

    try await profiles.revoke(profileID: explicitProfile.id)
    #expect(await state.refreshAgentProfiles())
    #expect(state.capabilityProfile(explicitProfile.id) != nil)
    expectShared([unshared.id])

    let revision = try #require(state.capabilityProfile(folderProfile.id)).grantRevision
    let empty = AgentProfileCapabilities(
      profileID: folderProfile.id, grantRevision: revision + 1, allowedCapabilities: [], grants: []
    )
    #expect(
      await state.updateAgentCapabilities(empty, expectedGrantRevision: revision) == .succeeded
    )
    expectShared([])
  }

  @Test func selectionRetriesFailedSaveAndDeduplicatesWorkspacePublication() async throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = LocalStore(rootURL: root)
    let first = Note(title: "First")
    let second = Note(title: "Second")
    try await store.save(
      workspace: Workspace(notes: [first, second], selectedNoteID: first.id),
      preferences: .init()
    )
    let recorder = SelectionSaveRecorder()
    let state = AppState(store: store, saveOperation: { workspace, preferences, trash, generation in
      try await recorder.record(workspace.selectedNoteID)
      return try await store.save(
        workspace: workspace, preferences: preferences, trashedNotes: trash, generation: generation
      )
    })
    await state.waitUntilInitialLoad()

    var statuses: [AppState.SaveStatus] = []
    let statusSubscription = state.$saveStatus.sink { statuses.append($0) }
    var selections: [UUID?] = []
    let workspaceSubscription = state.$workspace.sink { selections.append($0.selectedNoteID) }
    defer {
      statusSubscription.cancel()
      workspaceSubscription.cancel()
    }

    state.select(second.id)
    state.select(second.id)
    #expect(selections == [first.id, second.id])
    #expect(statuses == [.idle, .saving])
    try await waitForSaveStatus(.idle, in: state)
    #expect(state.saveError != nil)
    #expect(try await store.loadSnapshot().workspace.selectedNoteID == first.id)

    state.select(second.id)
    try await waitForSaveStatus(.saved, in: state)
    #expect(state.saveError == nil)
    #expect(try await store.loadSnapshot().workspace.selectedNoteID == second.id)
    #expect(statuses == [.idle, .saving, .idle, .saving, .saved])

    state.select(second.id)
    #expect(selections == [first.id, second.id])
    #expect(statuses == [.idle, .saving, .idle, .saving, .saved, .saving])
    try await state.flushPendingPersistenceForAgentWrite()
    #expect(statuses == [.idle, .saving, .idle, .saving, .saved, .saving, .saved])
    await state.quiescePersistenceForTesting()
    #expect(await recorder.selections == [second.id, second.id])
  }

  @Test func overlappingSavesPublishEachTransitionOnce() async throws {
    let root = temporaryRoot()
    defer { try? FileManager.default.removeItem(at: root) }
    let state = AppState(store: LocalStore(rootURL: root), saveOperation: { _, _, _, _ in .committed })
    await state.waitUntilInitialLoad()
    var statuses: [AppState.SaveStatus] = []
    let subscription = state.$saveStatus.sink { statuses.append($0) }
    defer { subscription.cancel() }

    let first = state.saveNow()
    let second = state.saveNow()
    try await first.value
    try await second.value
    await state.quiescePersistenceForTesting()
    await state.quiescePersistenceForTesting()

    #expect(statuses == [.idle, .saving, .saved, .idle])
  }

  private func temporaryRoot() -> URL {
    FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
  }

  private func waitForSaveStatus(_ expected: AppState.SaveStatus, in state: AppState) async throws {
    let deadline = ContinuousClock.now + .seconds(3)
    while state.saveStatus != expected, ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(20))
    }
    try #require(state.saveStatus == expected)
  }
}

private struct ProjectionTestSecretStore: AgentSecretStoring {
  func read(service: String, account: String) throws -> Data? { nil }
  func write(_ data: Data, service: String, account: String) throws {}
  func delete(service: String, account: String) throws {}
}

private actor SelectionSaveRecorder {
  enum SaveError: Error { case failed }
  private(set) var selections: [UUID?] = []

  func record(_ selection: UUID?) throws {
    selections.append(selection)
    if selections.count == 1 { throw SaveError.failed }
  }
}
