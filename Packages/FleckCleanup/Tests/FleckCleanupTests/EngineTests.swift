import Foundation
import Testing
@testable @_spi(Helper) import FleckCleanup

private struct Fixture {
    let folder: URL
    let configuration: CleanupEngine.Configuration

    init(_ mode: String, idle: Duration = .seconds(60)) throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("fleck-cleanup-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in ["model.safetensors", "adapters.safetensors"] {
            try Data().write(to: folder.appendingPathComponent(name))
        }
        try Data(mode.utf8).write(to: folder.appendingPathComponent("mode"))
        let helper = folder.appendingPathComponent("helper")
        try Data(Self.script.utf8).write(to: helper)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helper.path)
        configuration = .init(helperURL: helper, modelDirectory: folder, adapterDirectory: folder, idleUnload: idle)
    }

    var launches: Int {
        ((try? String(contentsOf: folder.appendingPathComponent("launches"), encoding: .utf8)) ?? "")
            .split(separator: "\n").count
    }

    func engine() -> CleanupEngine { CleanupEngine(configuration: configuration) }

    func remove() { try? FileManager.default.removeItem(at: folder) }

    static let script = #"""
    #!/usr/bin/python3
    import json, os, sys, threading, time
    folder = sys.argv[2]
    mode = open(folder + "/mode").read()
    launches = folder + "/launches"
    with open(launches, "a") as f: f.write("x\n")
    first = len(open(launches).read()) == 2
    def say(o):
        sys.stdout.write((o if isinstance(o, str) else json.dumps(o)) + "\n"); sys.stdout.flush()
    if mode == "slowload": time.sleep(0.6)
    if mode == "dieload": os._exit(1)
    if mode == "never" or first and mode == "hangload": time.sleep(60)
    say({"ready": True})
    def answer(job):
        return {"id": job["id"], "output": "", "text": "Model: " + job["raw"], "source": "model", "issues": []}
    cancelled = set(); jobs = []; wake = threading.Condition()
    def work():
        while True:
            with wake:
                while not jobs: wake.wait()
                job = jobs.pop(0)
            prompt = job["raw"]
            if first and mode == "crash": os._exit(1)
            if first and mode == "garbage": say("not json"); continue
            if first and mode == "hang": time.sleep(60)
            end = time.time() + (0.5 if "slow" in prompt else 0.01)
            while time.time() < end and (mode == "deaf" or job["id"] not in cancelled): time.sleep(0.005)
            if job["id"] in cancelled and mode != "deaf": say({"id": job["id"], "error": "cancelled"})
            elif mode == "badoutput": say({"id": job["id"], "output": "no"})
            elif mode == "split":
                line = json.dumps(answer(job)) + "\n"
                for part in (line[:9], line[9:]):
                    sys.stdout.write(part); sys.stdout.flush(); time.sleep(0.05)
            else: say(answer(job))
    threading.Thread(target=work, daemon=True).start()
    if first and mode == "crashidle": time.sleep(0.2); os._exit(1)
    for line in sys.stdin:
        o = json.loads(line)
        if "cancel" in o: cancelled.add(o["cancel"])
        else:
            with wake: jobs.append(o); wake.notify()
    os._exit(0)
    """#
}

private func request(_ raw: String) -> CleanupRequest { CleanupRequest(raw: raw, rules: "Rules.", destination: nil) }
private func after(_ time: Duration) -> ContinuousClock.Instant { .now + time }

private func eventually(_ condition: () async -> Bool) async -> Bool {
    for _ in 0..<400 {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return false
}

@Suite struct EngineTests {
    @Test(arguments: ["normal", "split"]) func answers(mode: String) async throws {
        let fixture = try Fixture(mode)
        defer { fixture.remove() }
        let engine = fixture.engine()
        await engine.prewarm()
        for number in 0..<3 {
            let result = await engine.clean(request("note \(number)"), deadline: after(.seconds(10)))
            #expect(result == CleanupResult(text: "Model: note \(number)", source: .model, failure: nil, issues: []))
        }
        #expect(fixture.launches == 1)
        await engine.unload()
    }

    @Test func missingFilesStartNothing() async throws {
        for name in ["model.safetensors", "adapters.safetensors", "helper"] {
            let fixture = try Fixture("normal")
            defer { fixture.remove() }
            try FileManager.default.removeItem(at: fixture.folder.appendingPathComponent(name))
            let engine = fixture.engine()
            await engine.prewarm()
            #expect(await engine.clean(request("note"), deadline: after(.seconds(5))).failure == .notInstalled)
            #expect(fixture.launches == 0)
        }
    }

    @Test func longNotesSkipTheModel() async throws {
        let fixture = try Fixture("normal")
        defer { fixture.remove() }
        let engine = fixture.engine()
        let words = Array(repeating: "word", count: 81)
        let result = await engine.clean(request(words.joined(separator: " ")), deadline: after(.seconds(10)))
        #expect(result.failure == .tooLong && result.text == "Rules.")
        #expect(fixture.launches == 0)
        #expect(await engine.clean(request(words.dropLast().joined(separator: " ")), deadline: after(.seconds(10))).failure == nil)
        await engine.unload()
    }

    @Test func slowLoadFailsThenServesTheNextRequest() async throws {
        let fixture = try Fixture("slowload")
        defer { fixture.remove() }
        let engine = fixture.engine()
        #expect(await engine.clean(request("one"), deadline: after(.milliseconds(50))).failure == .loading)
        #expect(await engine.clean(request("two"), deadline: after(.seconds(10))).text == "Model: two")
        #expect(fixture.launches == 1)
        await engine.unload()
    }

    @Test(arguments: ["crash", "garbage"]) func brokenHelperIsReplaced(mode: String) async throws {
        let fixture = try Fixture(mode)
        defer { fixture.remove() }
        let engine = fixture.engine()
        let failed = await engine.clean(request("one"), deadline: after(.seconds(10)))
        #expect(failed.failure == .helperFailed && failed.text == "Rules.")
        #expect(await engine.clean(request("two"), deadline: after(.seconds(10))).text == "Model: two")
        #expect(fixture.launches == 2)
        await engine.unload()
    }

    @Test func helperThatDiesWhileLoadingFails() async throws {
        let fixture = try Fixture("dieload")
        defer { fixture.remove() }
        #expect(await fixture.engine().clean(request("one"), deadline: after(.seconds(10))).failure == .helperFailed)
    }

    @Test func unusableAnswer() async throws {
        let fixture = try Fixture("badoutput")
        defer { fixture.remove() }
        let engine = fixture.engine()
        #expect(await engine.clean(request("one"), deadline: after(.seconds(10))).failure == .badOutput)
        await engine.unload()
    }

    @Test(arguments: ["normal", "deaf"]) func lateAnswerNeverReachesTheNextRequest(mode: String) async throws {
        let fixture = try Fixture(mode)
        defer { fixture.remove() }
        let engine = fixture.engine()
        _ = await engine.clean(request("warm"), deadline: after(.seconds(10)))
        let start = ContinuousClock.now
        #expect(await engine.clean(request("slow one"), deadline: after(.milliseconds(100))).failure == .timedOut)
        #expect(ContinuousClock.now - start < .milliseconds(400))
        #expect(await engine.clean(request("two"), deadline: after(.seconds(10))).text == "Model: two")
        #expect(fixture.launches == 1)
        await engine.unload()
    }

    @Test func hungHelperIsKilled() async throws {
        let fixture = try Fixture("hang")
        defer { fixture.remove() }
        let engine = fixture.engine()
        await engine.prewarm()
        let process = try #require(await engine.helperProcess)
        #expect(await engine.clean(request("one"), deadline: after(.seconds(2))).failure == .timedOut)
        #expect(await engine.clean(request("two"), deadline: after(.seconds(10))).text == "Model: two")
        #expect(await eventually { !process.isRunning })
        #expect(fixture.launches == 2)
        await engine.unload()
    }

    @Test func overlappingRequestsTakeTurns() async throws {
        let fixture = try Fixture("normal")
        defer { fixture.remove() }
        let engine = fixture.engine()
        _ = await engine.clean(request("warm"), deadline: after(.seconds(10)))
        async let one = engine.clean(request("slow a"), deadline: after(.seconds(10)))
        async let two = engine.clean(request("slow b"), deadline: after(.seconds(10)))
        async let three = engine.clean(request("c"), deadline: after(.milliseconds(100)))
        let results = await [one, two, three]
        #expect(results.prefix(2).map(\.text) == ["Model: slow a", "Model: slow b"])
        #expect(results[2].text == "Model: c" || results[2].failure == .timedOut)
        await engine.unload()
    }

    @Test func cancellationReturnsPromptly() async throws {
        let fixture = try Fixture("deaf")
        defer { fixture.remove() }
        let engine = fixture.engine()
        _ = await engine.clean(request("warm"), deadline: after(.seconds(10)))
        let task = Task { await engine.clean(request("slow"), deadline: after(.seconds(10))) }
        try await Task.sleep(for: .milliseconds(100))
        let start = ContinuousClock.now
        task.cancel()
        #expect(await task.value.failure == .cancelled)
        #expect(ContinuousClock.now - start < .milliseconds(200))
        await engine.unload()
    }

    @Test func unloadEndsTheRequestAndTheProcess() async throws {
        let fixture = try Fixture("normal")
        defer { fixture.remove() }
        let engine = fixture.engine()
        _ = await engine.clean(request("warm"), deadline: after(.seconds(10)))
        let process = try #require(await engine.helperProcess)
        async let running = engine.clean(request("slow"), deadline: after(.seconds(10)))
        try await Task.sleep(for: .milliseconds(100))
        await engine.unload()
        #expect(!process.isRunning)
        #expect(await running.failure == .cancelled)
        #expect(await engine.clean(request("again"), deadline: after(.seconds(10))).text == "Model: again")
        #expect(fixture.launches == 2)
        await engine.unload()
    }

    @Test func idleHelperExits() async throws {
        let fixture = try Fixture("normal", idle: .milliseconds(300))
        defer { fixture.remove() }
        let engine = fixture.engine()
        _ = await engine.clean(request("slow"), deadline: after(.seconds(10)))
        let process = try #require(await engine.helperProcess)
        #expect(process.isRunning)
        #expect(await eventually { !process.isRunning })
        #expect(await engine.helperProcess == nil)
    }

    @Test func recordingKeepsTheHelperPastTheLastAnswer() async throws {
        let fixture = try Fixture("normal", idle: .milliseconds(200))
        defer { fixture.remove() }
        let engine = fixture.engine()
        async let running = engine.clean(request("slow"), deadline: after(.seconds(10)))
        try await Task.sleep(for: .milliseconds(100))
        await engine.prewarm()
        #expect(await running.failure == nil)
        try await Task.sleep(for: .milliseconds(800))
        let process = try #require(await engine.helperProcess)
        #expect(process.isRunning)
        #expect(await engine.clean(request("two"), deadline: after(.seconds(10))).text == "Model: two")
        #expect(await eventually { !process.isRunning })
        #expect(fixture.launches == 1)
    }

    @Test func abandonedRecordingLetsTheHelperGo() async throws {
        let fixture = try Fixture("normal", idle: .milliseconds(100))
        defer { fixture.remove() }
        var configuration = fixture.configuration
        configuration.recordingHold = .milliseconds(600)
        let engine = CleanupEngine(configuration: configuration)
        await engine.prewarm()
        let process = try #require(await engine.helperProcess)
        #expect(await eventually { process.isRunning })
        #expect(await eventually { !process.isRunning })
        #expect(await engine.helperProcess == nil)
    }

    @Test func crashWhileRecordingIsReplacedOnce() async throws {
        let fixture = try Fixture("crashidle")
        defer { fixture.remove() }
        let engine = fixture.engine()
        await engine.prewarm()
        #expect(await eventually { fixture.launches == 2 })
        #expect(await engine.clean(request("one"), deadline: after(.seconds(10))).text == "Model: one")
        await engine.unload()
    }

    @Test func hungLoadIsReplaced() async throws {
        let fixture = try Fixture("hangload")
        defer { fixture.remove() }
        var configuration = fixture.configuration
        configuration.loadLimit = .milliseconds(500)
        let engine = CleanupEngine(configuration: configuration)
        #expect(await engine.clean(request("one"), deadline: after(.seconds(10))).failure == .helperFailed)
        configuration.loadLimit = .seconds(30)
        #expect(await eventually { await engine.clean(request("two"), deadline: after(.seconds(1))).text == "Model: two" })
        #expect(fixture.launches >= 2)
        await engine.unload()
    }

    @Test func unloadRightAfterLaunchLeavesNoProcess() async throws {
        let fixture = try Fixture("normal")
        defer { fixture.remove() }
        let engine = fixture.engine()
        for _ in 0..<5 {
            await engine.prewarm()
            let process = try #require(await engine.helperProcess)
            await engine.unload()
            #expect(process.hasEnded && !process.isRunning)
        }
    }

    @Test func releasedEngineLeavesNoProcess() async throws {
        let fixture = try Fixture("normal")
        defer { fixture.remove() }
        var engine: CleanupEngine? = fixture.engine()
        _ = await engine?.clean(request("warm"), deadline: after(.seconds(10)))
        let process = try #require(await engine?.helperProcess)
        engine = nil
        #expect(await eventually { !process.isRunning })
    }
}

@Suite struct CheckTests {
    @Test(
        arguments: ["no wait", "actually", "sorry, I mean", "scratch that", "no, make that"],
        ["?", ",", ".", "—", "..."]
    )
    func punctuationOnWithdrawnDateDoesNotMoveToTheSurvivingText(cue: String, mark: String) {
        let cases = [
            ("Tuesday\(mark) \(cue), Wednesday at three is when the dentist can see me.",
             "Wednesday at 3 is when the dentist can see me."),
            ("The dentist is on Tuesday\(mark) \(cue), Wednesday at three, so call ahead.",
             "The dentist is on Wednesday at 3, so call ahead."),
            ("The dentist is on Tuesday\(mark) \(cue), Wednesday at three.",
             "The dentist is on Wednesday at 3."),
        ]
        for (raw, proposal) in cases {
            #expect(Checker.final(raw, proposal, raw, nil).text == proposal, "\(raw)")
        }
    }

    @Test func questionsOnKeptWordsAreStillRepairedAroundACorrection() {
        let raw = "Is the clinic open? The dentist is on Tuesday? No, wait, Wednesday at three. Can you drive?"
        let proposal = "Is the clinic open. The dentist is on Wednesday at 3. Can you drive."
        let expected = "Is the clinic open? The dentist is on Wednesday at 3. Can you drive?"
        #expect(Checker.final(raw, proposal, raw, nil).text == expected)
    }

    @Test func correctingTheDateInAQuestionKeepsItsSurvivingQuestionMark() {
        let raw = "Is the dentist on Tuesday? No, wait, Wednesday at three."
        let expected = "Is the dentist on Wednesday at 3?"
        for proposal in [expected, "Is the dentist on Wednesday at 3.", "Is the dentist on? Wednesday at 3."] {
            #expect(Checker.final(raw, proposal, raw, nil).text == expected, "\(proposal)")
        }
    }

    @Test func aQuestionMarkAlreadyMovedByTheRewriteIsRemovedFromAStatement() {
        let raw = "The dentist is on Tuesday? No, wait, Wednesday at three."
        let proposal = "The dentist is on? Wednesday at 3."
        #expect(Checker.final(raw, proposal, raw, nil).text == "The dentist is on Wednesday at 3.")
    }

    @Test func aCorrectedQuestionCanEndBeforeAnotherQuestion() {
        let raw = "Is the dentist on Tuesday? No, wait, Wednesday at three. Can you drive?"
        let proposal = "Is the dentist on Wednesday at 3. Can you drive."
        let expected = "Is the dentist on Wednesday at 3? Can you drive?"
        #expect(Checker.final(raw, proposal, raw, nil).text == expected)
    }

    @Test func correctionWithNothingBetweenTheValues() {
        for raw in ["Car rental for the wedding weekend is 4 days no wait make it 5", "Book 4 no wait make it 5", "4, make it 5."] {
            #expect(!Checker.final(raw, raw, raw, nil).text.isEmpty)
        }
    }

    @Test func cutClampsToTheText() {
        #expect("".cut(-1).isEmpty && "ab".cut(-1) == "ab" && "ab".cut(-3, -1).isEmpty && "ab".cut(1, 9) == "b" && "ab".cut(5).isEmpty)
    }

    @Test func jobChecksTheAnswer() {
        let job = HelperJob(id: "1", request: CleanupRequest(raw: "um buy milk", rules: "Buy milk.", destination: nil))
        let reply = job.reply(to: "{\"text\": \"Buy milk.\"}")
        #expect(reply.text == "Buy milk." && reply.source == .model && reply.issues == [])
        let bad = job.reply(to: "Buy milk.")
        #expect(bad.text == nil && bad.source == nil && bad.output == "Buy milk.")
    }
}

@Suite struct PromptTests {
    @Test func jsonMatchesPython() {
        #expect(CleanupPrompt.quoted("a \"b\" \\ /\n\r\t\u{8}\u{c}\u{1}\u{1f}\u{7f} é 🙂 \u{2028}")
            == "\"a \\\"b\\\" \\\\ /\\n\\r\\t\\b\\f\\u0001\\u001f\u{7f} é 🙂 \u{2028}\"")
    }

    @Test func titles() {
        #expect(CleanupPrompt.text(raw: "x", destination: " \tGarden ").contains("\nFiled in \"Garden\". Remove only"))
        for title in [nil, "", "  ", "a\"b", "a\\b", "a\nb", String(repeating: "a", count: 41)] {
            #expect(!CleanupPrompt.text(raw: "x", destination: title).contains("Filed in"))
        }
    }

    @Test func answers() {
        #expect(CleanupPrompt.parse(" {\"text\": \" Hi, \\\"you\\\" \"}\n") == "Hi, \"you\"")
        for bad in ["", "{}", "[]", "{\"text\": 1}", "{\"text\": \"\"}", "{\"text\": \"a\", \"text\": \"b\"}",
            "{\"text\": \"a\", \"x\": 1}", "{\"note\": \"a\"}", "{\"text\": \"a", "{\"text\": \"a\"} x"] {
            #expect(CleanupPrompt.parse(bad) == nil, "\(bad)")
        }
    }

    @Test func promptsMatchTheReferenceRunner() throws {
        guard let path = ProcessInfo.processInfo.environment["FLECK_CLEANUP_REFERENCE"] else { return }
        struct Row: Decodable { let raw: String; let destination: String?; let plainPrompt: String; let maxResponseTokens: Int }
        let rows = try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n")
            .map { try JSONDecoder().decode(Row.self, from: Data($0.utf8)) }
        #expect(rows.count == 300)
        for row in rows {
            #expect(CleanupPrompt.text(raw: row.raw, destination: row.destination) == row.plainPrompt)
            #expect(CleanupPrompt.maxTokens(row.raw) == row.maxResponseTokens)
        }
    }
}
