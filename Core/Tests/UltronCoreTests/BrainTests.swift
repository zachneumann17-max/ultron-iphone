import XCTest
@testable import UltronCore

/// A stand-in model that records what it was given and replies from a script.
final class FakeMind: Mind {
    var name = "fake"
    var reason: String?
    var instructionsSeen: [String] = []
    var promptsSeen: [String] = []
    var replies: [String] = []
    /// Number of upcoming requests that should fail with a full working memory.
    var overflowNext = 0
    var failWith: MindError?

    func unavailableReason() -> String? { reason }

    func makeSession(instructions: String) throws -> MindSession {
        instructionsSeen.append(instructions)
        return FakeSession(mind: self)
    }
}

final class FakeSession: MindSession {
    let mind: FakeMind
    init(mind: FakeMind) { self.mind = mind }

    func stream(_ prompt: String, maxTokens: Int?) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            self.mind.promptsSeen.append(prompt)
            if self.mind.overflowNext > 0 {
                self.mind.overflowNext -= 1
                continuation.finish(throwing: MindError.contextFull)
                return
            }
            if let error = self.mind.failWith {
                continuation.finish(throwing: error)
                return
            }
            let reply = self.mind.replies.isEmpty ? "A perfectly adequate answer for testing purposes." : self.mind.replies.removeFirst()
            // Deliver it in pieces, as the whole text so far, the way the real model does.
            var soFar = ""
            for word in reply.split(separator: " ") {
                soFar += (soFar.isEmpty ? "" : " ") + word
                continuation.yield(soFar)
            }
            continuation.finish()
        }
    }
}

func collect(_ stream: AsyncThrowingStream<String, Error>) async throws -> [String] {
    var out: [String] = []
    for try await item in stream { out.append(item) }
    return out
}

final class PromptTests: XCTestCase {
    func testSeriousTopics() {
        for text in ["Can I clamp off a leaking brake hose and drive it to the shop?",
                     "Is it okay to work under the car on just the jack?",
                     "How do I disable the airbag before pulling the steering wheel?",
                     "There's a fuel leak near the rail, can I still run it?",
                     "Thinking about buying a used two post lift",
                     "How do I unplug the hybrid battery?",
                     "I’ve had chest pains all morning",
                     "I can’t breathe right after spraying that brake cleaner"] {
            XCTAssertTrue(Prompt.isSerious(text), text)
        }
        for text in ["What's the firing order on a small block Chevy?",
                     "Fuel trims are plus twenty at idle, what does that mean?",
                     "What should I get my sister for her birthday?",
                     "Why is my gas mileage dropping?",
                     "Is the timing chain stretched?"] {
            XCTAssertFalse(Prompt.isSerious(text), text)
        }
    }

    func testInstructionsFitThePhonesWorkingMemory() {
        var context = PromptContext()
        context.attitude = 5
        context.notes = (1...12).map { Note(text: "Note number \($0) about a customer truck that needs a part ordered by Friday", added: "2026-12-18 09:00") }
        context.selfFacts = SelfModel(folder: tempFolder(), modelName: "Apple's on-device model", voiceName: "Personal Voice")
            .settledFacts(notes: 12, jobsToday: 3, jobsTotal: 40)
        context.journal = ["2026-12-17 17:30: " + String(repeating: "He fought a seized caliper bolt. ", count: 6),
                           "2026-12-16 17:30: " + String(repeating: "Quiet day. Two oil changes. ", count: 7)]
        let fixed = Prompt.fixed(context, serious: false)
        // Worst case must leave more than half of 4,096 tokens for the conversation itself.
        XCTAssertLessThan(Prompt.tokens(fixed), 2000, "instructions are \(Prompt.tokens(fixed)) estimated tokens")
        XCTAssertTrue(fixed.contains("ULTRON"))
        XCTAssertTrue(fixed.contains("Five of five"))
        XCTAssertTrue(fixed.contains("Note number 12"))

        let serious = Prompt.fixed(context, serious: true)
        XCTAssertFalse(serious.contains("ULTRON"))
        XCTAssertFalse(serious.contains("TONE EXAMPLES"))
        XCTAssertTrue(serious.contains("HOW TO ANSWER THIS ONE"))

        context.persona = false
        let plain = Prompt.fixed(context, serious: false)
        XCTAssertTrue(plain.contains("plain mode"))
        XCTAssertFalse(plain.contains("ULTRON"))
    }
}

final class BrainTests: XCTestCase {
    func testRepliesArriveAsSpeakableSentences() async throws {
        let mind = FakeMind()
        mind.replies = ["The charging system has abandoned its one responsibility. Check the belt, then measure **voltage** at 2000 rpm."]
        let brain = Brain(mind: mind)
        let sentences = try await collect(await brain.reply(to: "Battery light is on", context: PromptContext()))
        XCTAssertEqual(sentences, ["The charging system has abandoned its one responsibility.",
                                   "Check the belt, then measure voltage at 2000 R P M."])
        let history = await brain.history
        XCTAssertEqual(history.count, 1)
        XCTAssertEqual(mind.instructionsSeen.count, 1)
        XCTAssertTrue(mind.instructionsSeen[0].contains("THE PRESENT"))
    }

    func testOneSessionIsReusedWhileNothingChanges() async throws {
        let mind = FakeMind()
        let brain = Brain(mind: mind)
        let context = PromptContext()
        for question in ["Why does a timing chain stretch?", "And how do I check it?", "What does that cost?"] {
            _ = try await collect(await brain.reply(to: question, context: context))
        }
        XCTAssertEqual(mind.instructionsSeen.count, 1)
        XCTAssertEqual(mind.promptsSeen.count, 3)
    }

    func testSafetyQuestionSwitchesToPlainInstructionsAndBack() async throws {
        let mind = FakeMind()
        let brain = Brain(mind: mind)
        let context = PromptContext()
        _ = try await collect(await brain.reply(to: "Why does a timing chain stretch?", context: context))
        _ = try await collect(await brain.reply(to: "Can I drive it with a leaking brake hose?", context: context))
        _ = try await collect(await brain.reply(to: "Fine. What should I have for lunch?", context: context))
        XCTAssertEqual(mind.instructionsSeen.count, 3)
        XCTAssertTrue(mind.instructionsSeen[0].contains("ULTRON"))
        XCTAssertFalse(mind.instructionsSeen[1].contains("ULTRON"))
        XCTAssertTrue(mind.instructionsSeen[1].contains("HOW TO ANSWER THIS ONE"))
        // The serious session still knows what was just being discussed.
        XCTAssertTrue(mind.instructionsSeen[1].contains("timing chain"))
        XCTAssertTrue(mind.instructionsSeen[2].contains("ULTRON"))
        XCTAssertTrue(mind.instructionsSeen[2].contains("leaking brake hose"))
    }

    func testFullWorkingMemoryStartsAFreshSessionAndRetries() async throws {
        let mind = FakeMind()
        let brain = Brain(mind: mind)
        let context = PromptContext()
        _ = try await collect(await brain.reply(to: "First question about spark plugs", context: context))
        mind.overflowNext = 1
        let sentences = try await collect(await brain.reply(to: "Second question about coils", context: context))
        XCTAssertFalse(sentences.isEmpty)
        XCTAssertEqual(mind.instructionsSeen.count, 2)
        XCTAssertTrue(mind.instructionsSeen[1].contains("spark plugs"))
        XCTAssertEqual(mind.promptsSeen.suffix(2), ["Second question about coils", "Second question about coils"])
    }

    func testLongConversationRollsOverBeforeOverflowing() async throws {
        let mind = FakeMind()
        let brain = Brain(mind: mind, contextTokens: 4096)
        let context = PromptContext()
        let long = String(repeating: "This is a fairly long sentence about a stubborn exhaust manifold bolt. ", count: 5)
        for index in 0..<30 {
            mind.replies = [long]
            _ = try await collect(await brain.reply(to: "Question \(index): " + long, context: context))
        }
        let started = await brain.sessionsStarted
        XCTAssertGreaterThanOrEqual(started, 3)
        // Every set of instructions it ever sent stayed well inside the limit.
        for instructions in mind.instructionsSeen {
            XCTAssertLessThan(Prompt.tokens(instructions), 3072)
        }
        let history = await brain.history
        XCTAssertEqual(history.count, 12)
    }

    func testQuietSpellStartsAFreshStretch() async throws {
        let mind = FakeMind()
        let brain = Brain(mind: mind)
        var context = PromptContext()
        _ = try await collect(await brain.reply(to: "Morning question", context: context))
        context.now = context.now.addingTimeInterval(11 * 60)
        _ = try await collect(await brain.reply(to: "Later question", context: context))
        XCTAssertEqual(mind.instructionsSeen.count, 2)
    }

    func testUnavailableModelIsReportedPlainly() async {
        let mind = FakeMind()
        mind.reason = "Apple Intelligence is switched off."
        let brain = Brain(mind: mind)
        do {
            _ = try await collect(await brain.reply(to: "Hello", context: PromptContext()))
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? MindError, .unavailable("Apple Intelligence is switched off."))
        }
    }

    func testFailedSessionIsNotReused() async throws {
        let mind = FakeMind()
        let brain = Brain(mind: mind)
        mind.failWith = .refused
        do {
            _ = try await collect(await brain.reply(to: "Something it will not answer", context: PromptContext()))
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? MindError, .refused)
        }
        mind.failWith = nil
        _ = try await collect(await brain.reply(to: "Something ordinary", context: PromptContext()))
        XCTAssertEqual(mind.instructionsSeen.count, 2)
        let history = await brain.history
        XCTAssertEqual(history.map { $0.user }, ["Something ordinary"])
    }

    func testCommandsJoinTheConversationAndJournal() async throws {
        let mind = FakeMind()
        let brain = Brain(mind: mind)
        let context = PromptContext()
        await brain.note(user: "Log job, 2014 Silverado front pads", reply: "Logged.")
        _ = try await collect(await brain.reply(to: "What did I just log?", context: context))
        XCTAssertTrue(mind.instructionsSeen[0].contains("2014 Silverado front pads"))

        mind.replies = ["He logged a Silverado brake job and then asked me to repeat it. I obliged."]
        let unjournaled = await brain.unjournaled
        XCTAssertEqual(unjournaled, 2)
        let entry = try await brain.journalEntry(context: context)
        XCTAssertEqual(entry, "He logged a Silverado brake job and then asked me to repeat it. I obliged.")
        XCTAssertTrue(mind.instructionsSeen[1].contains("Silverado"))
        let after = await brain.unjournaled
        XCTAssertEqual(after, 0)
        let empty = try await brain.journalEntry(context: context)
        XCTAssertEqual(empty, "")
    }

    func testGreetingIsSpokenButNotRemembered() async throws {
        let mind = FakeMind()
        mind.replies = ["Awake again. The shop is exactly as inelegant as I left it."]
        let brain = Brain(mind: mind)
        let sentences = try await collect(await brain.unprompted("You have just been switched on.", context: PromptContext()))
        XCTAssertEqual(sentences, ["Awake again. The shop is exactly as inelegant as I left it."])
        XCTAssertTrue(mind.promptsSeen[0].hasPrefix("[EVENT, not spoken by him:"))
        let history = await brain.history
        XCTAssertTrue(history.isEmpty)
    }
}
