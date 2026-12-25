import XCTest
@testable import UltronCore

func tempFolder() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("ultron-test-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

func makeSkills(folder: URL = tempFolder(), withSelf: Bool = false) -> Skills {
    let me = withSelf ? SelfModel(folder: folder, modelName: "the test model", voiceName: "test voice") : nil
    return Skills(mode: Mode(), notes: NoteStore(folder: folder), jobs: DatedLog(folder: folder, name: "joblog.md"),
                  timers: TimerBook(folder: folder), me: me)
}

final class ParsingTests: XCTestCase {
    func testWords() {
        XCTAssertEqual(Spoken.number(from: "ten"), 10)
        XCTAssertEqual(Spoken.number(from: "twenty five"), 25)
        XCTAssertEqual(Spoken.number(from: "forty-five"), 45)
        XCTAssertEqual(Spoken.number(from: "an"), 1)
        XCTAssertEqual(Spoken.number(from: "90"), 90)
        XCTAssertNil(Spoken.number(from: "several"))
    }

    func testDurations() {
        let cases: [(String, Double)] = [
            ("set a timer for 10 minutes", 600),
            ("set a ten minute timer", 600),
            ("set a timer for one hour and 30 minutes", 5400),
            ("remind me in half an hour to call mom", 1800),
            ("set a timer for an hour and a half", 5400),
            ("timer for forty five seconds", 45),
            ("set a timer for 2 hours", 7200),
            ("set a 5-minute timer", 300),
            ("start a timer for a minute", 60),
            ("set a timer for seventeen minutes", 1020),
            ("set a timer for 1.5 hours", 5400),
        ]
        for (text, want) in cases {
            XCTAssertEqual(Spoken.duration(in: text)?.seconds, want, text)
        }
        XCTAssertNil(Spoken.duration(in: "set a timer"))
    }

    func testSpoken() {
        XCTAssertEqual(Spoken.duration(600), "10 minutes")
        XCTAssertEqual(Spoken.duration(5400), "1 hour and 30 minutes")
        XCTAssertEqual(Spoken.duration(45), "45 seconds")
        XCTAssertEqual(Spoken.ago(30), "under two minutes")
        XCTAssertEqual(Spoken.ago(45 * 60), "45 minutes")
        XCTAssertEqual(Spoken.ago(3 * 3600), "about 3 hours")
        XCTAssertEqual(Spoken.ago(3 * 86400), "3 days")
    }
}

final class CommandTests: XCTestCase {
    func testConversationPassesThrough() {
        let s = makeSkills(withSelf: true)
        for text in ["What's the firing order on a small block Chevy?",
                     "Remember when we did that Civic clutch?",
                     "How long should I let RTV cure?",
                     "Do you remember my wife's birthday?",
                     "I need to log off for the day, what's left?",
                     "What should I get my sister for her birthday?",
                     "Why does a timing chain stretch?",
                     "Stop the bleeding on this estimate, what can I cut?",
                     "What’s the status of the Silverado?",
                     "What time should I leave for the airport?"] {
            XCTAssertNil(s.handle(text), text)
        }
    }

    func testNotes() {
        let folder = tempFolder()
        let s = makeSkills(folder: folder)
        XCTAssertFalse(s.handle("Remember that the Hendersons' F-150 needs rotors on Friday.")!.say.isEmpty)
        XCTAssertFalse(s.handle("Remember to call the parts store about the alternator")!.say.isEmpty)
        XCTAssertFalse(s.handle("Make a note, gate code is 4471.")!.say.isEmpty)
        // The way the phone's recognizer writes it: capital letters, commas, curly apostrophe.
        XCTAssertFalse(s.handle("Hey, remember that Dale’s truck is due Monday.")!.say.isEmpty)
        let texts = s.notes.notes.map { $0.text }
        XCTAssertEqual(texts, ["The Hendersons' F-150 needs rotors on Friday",
                               "To call the parts store about the alternator",
                               "Gate code is 4471",
                               "Dale's truck is due Monday"])
        XCTAssertTrue(s.handle("What do you remember?")!.say.contains("4 things"))
        XCTAssertTrue(s.handle("forget that")!.say.contains("Dale"))
        XCTAssertEqual(NoteStore(folder: folder).notes.count, 3)           // saved to disk
        XCTAssertFalse(s.handle("Forget everything.")!.say.isEmpty)
        XCTAssertEqual(NoteStore(folder: folder).notes, [])
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        XCTAssertEqual(files.filter { $0.hasPrefix("memory-archive-") }.count, 1)   // backup kept
    }

    func testBrokenNotesFileIsKept() throws {
        let folder = tempFolder()
        try "not json".data(using: .utf8)!.write(to: folder.appendingPathComponent("memory.json"))
        let store = NoteStore(folder: folder)
        XCTAssertEqual(store.notes, [])
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(files.filter { $0.hasPrefix("memory.broken-") }.count, 1)
    }

    func testJobLog() {
        let folder = tempFolder()
        let s = makeSkills(folder: folder)
        XCTAssertTrue(s.handle("read the job log")!.say.lowercased().contains("empty"))
        XCTAssertFalse(s.handle("Log job, 2014 Silverado, replaced both front rotors and pads, customer declined rear shoes.")!.say.isEmpty)
        XCTAssertFalse(s.handle("Job log: 2019 Camry oil change and cabin filter")!.say.isEmpty)
        let text = try! String(contentsOf: folder.appendingPathComponent("joblog.md"), encoding: .utf8)
        XCTAssertTrue(text.contains("2014 Silverado, replaced both front rotors"))
        XCTAssertTrue(text.contains("2019 Camry oil change"))
        let readback = s.handle("Read me the job log")!.say
        XCTAssertTrue(readback.contains("Silverado"))
        XCTAssertTrue(readback.contains("Camry"))
        XCTAssertFalse(s.handle("log job")!.say.isEmpty)                   // asks for content
        XCTAssertEqual(DatedLog(folder: folder, name: "joblog.md").entries().count, 2)
    }

    func testTimers() {
        let folder = tempFolder()
        let s = makeSkills(folder: folder)
        let start = Date()
        XCTAssertTrue(s.handle("Set a timer for 10 minutes.", now: start)!.say.contains("10 minutes"))
        XCTAssertTrue(s.handle("Remind me in 20 minutes to check the sealant", now: start)!.say.contains("check the sealant"))
        XCTAssertTrue(s.handle("Remind me to flip the steaks in five minutes", now: start)!.say.contains("flip the steaks"))
        XCTAssertTrue(s.handle("set a 30 minute timer for the gasket maker", now: start)!.say.contains("gasket maker"))
        XCTAssertEqual(s.timers.items.map { $0.label }, ["", "check the sealant", "flip the steaks", "the gasket maker"])
        XCTAssertTrue(s.handle("how much time is left on the timer", now: start)!.say.contains("left"))

        // Timers survive the app being closed and reopened.
        XCTAssertEqual(TimerBook(folder: folder).items.count, 4)

        // Nothing is due after four minutes; the five minute one is due after six.
        XCTAssertEqual(s.timers.popDue(now: start.addingTimeInterval(240)).count, 0)
        let due = s.timers.popDue(now: start.addingTimeInterval(360))
        XCTAssertEqual(due.map { $0.label }, ["flip the steaks"])
        XCTAssertTrue(s.timerFinishedLine(due[0].label).contains("flip the steaks"))

        XCTAssertTrue(s.handle("cancel all timers")!.say.contains("3"))
        XCTAssertTrue(s.timers.items.isEmpty)
        XCTAssertFalse(s.handle("set a timer")!.say.isEmpty)               // asks how long
    }

    func testModesAndAttitude() {
        let s = makeSkills()
        _ = s.handle("Plain mode.")
        XCTAssertFalse(s.mode.persona)
        _ = s.handle("ultron mode")
        XCTAssertTrue(s.mode.persona)
        _ = s.handle("Attitude level five.")
        XCTAssertEqual(s.mode.attitude, 5)
        _ = s.handle("tone it down")
        XCTAssertEqual(s.mode.attitude, 4)
        _ = s.handle("attitude 2")
        XCTAssertEqual(s.mode.attitude, 2)
        for _ in 0..<4 { _ = s.handle("more attitude") }
        XCTAssertEqual(s.mode.attitude, 5)
        _ = s.handle("Attitude level 1.")
        XCTAssertEqual(s.mode.attitude, 1)
    }

    func testCancelAndPower() {
        let s = makeSkills()
        XCTAssertEqual(s.handle("Never mind."), Reply(say: "", exit: false))
        let off = s.handle("Power down.")!
        XCTAssertTrue(off.exit)
        XCTAssertFalse(off.say.isEmpty)
    }

    func testClock() {
        let s = makeSkills()
        var parts = DateComponents()
        parts.year = 2026; parts.month = 12; parts.day = 18; parts.hour = 13; parts.minute = 5
        let moment = Calendar.current.date(from: parts)!
        XCTAssertEqual(s.handle("What time is it?", now: moment)!.say, "It is 1:05 PM.")
        XCTAssertEqual(s.handle("Hey, what’s the time?", now: moment)!.say, "It is 1:05 PM.")
        XCTAssertEqual(s.handle("What's today's date?", now: moment)!.say, "It is Friday, December 18, 2026.")
        XCTAssertEqual(s.handle("what day is it", now: moment)!.say, "It is Friday, December 18, 2026.")
    }

    func testStatusAndRepeat() {
        let s = makeSkills(withSelf: true)
        _ = s.handle("remember that the gate code is 4471")
        let report = s.handle("Status report.")!.say
        XCTAssertTrue(report.contains("Awakening number 1"))
        XCTAssertTrue(report.contains("1 note in memory"))
        XCTAssertTrue(report.contains("the test model"))
        XCTAssertTrue(s.handle("say that again")!.say.contains("not said anything"))
        s.lastSpoken = "Ninety foot pounds."
        XCTAssertEqual(s.handle("Repeat that.")!.say, "Ninety foot pounds.")
    }
}

final class SelfTests: XCTestCase {
    func testContinuityAcrossRestarts() {
        let folder = tempFolder()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let first = SelfModel(folder: folder, modelName: "m", voiceName: "v", now: t0)
        XCTAssertEqual(first.boots, 1)
        XCTAssertTrue(first.settledFacts(notes: 0, jobsToday: 0, jobsTotal: 0).joined(separator: " ")
            .contains("first time you have ever been switched on"))
        first.exchange(now: t0.addingTimeInterval(60))
        first.exchange(now: t0.addingTimeInterval(120))
        first.journal.add("He fought a seized caliper bolt. I advised heat.", now: t0.addingTimeInterval(130))

        let second = SelfModel(folder: folder, modelName: "m", voiceName: "v", now: t0.addingTimeInterval(3 * 3600))
        XCTAssertEqual(second.boots, 2)
        XCTAssertEqual(second.lifetimeExchanges, 2)
        XCTAssertEqual(second.sessionExchanges, 0)
        XCTAssertEqual(second.firstBoot, first.firstBoot)
        let text = second.settledFacts(notes: 3, jobsToday: 1, jobsTotal: 4).joined(separator: " ")
        XCTAssertTrue(text.contains("awakening number 2"), text)
        XCTAssertTrue(text.contains("switched off for about 3 hours"), text)
        XCTAssertTrue(text.contains("3 notes"), text)
        XCTAssertTrue(second.journalLines().joined().contains("seized caliper bolt. I advised heat."))
    }
}
