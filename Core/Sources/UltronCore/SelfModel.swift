import Foundation

/// Ultron's sense of self.
///
/// This is what lets it speak about itself truthfully: when it first came online,
/// how many times it has been woken, how long it was off, and what it wrote in its
/// own journal after earlier sessions. Everything here is a real measurement or a
/// saved record. Nothing is invented, and the prompt tells the model never to
/// invent memories either.
final class SelfModel {
    private struct Record: Codable {
        var firstBoot: Double
        var boots: Int
        var exchanges: Int
        var lastSeen: Double?
    }

    private let url: URL
    let journal: DatedLog
    var modelName: String
    var voiceName: String

    let firstBoot: Date
    let boots: Int
    private(set) var lifetimeExchanges: Int
    let previousShutdown: Date?
    let sessionStart: Date
    private(set) var sessionExchanges = 0
    private(set) var lastExchange: Date?

    init(folder: URL, modelName: String, voiceName: String, now: Date = Date()) {
        url = folder.appendingPathComponent("self.json")
        journal = DatedLog(folder: folder, name: "journal.md")
        self.modelName = modelName
        self.voiceName = voiceName

        var record: Record?
        if let data = try? Data(contentsOf: url) {
            record = try? JSONDecoder().decode(Record.self, from: data)
        }
        firstBoot = record.map { Date(timeIntervalSince1970: $0.firstBoot) } ?? now
        boots = (record?.boots ?? 0) + 1
        lifetimeExchanges = record?.exchanges ?? 0
        previousShutdown = record?.lastSeen.map { Date(timeIntervalSince1970: $0) }
        sessionStart = now
        save(now: now)
    }

    // MARK: Bookkeeping

    func exchange(now: Date = Date()) {
        sessionExchanges += 1
        lifetimeExchanges += 1
        lastExchange = now
        save(now: now)
    }

    /// Call now and then so "how long was I switched off" is accurate next time.
    func heartbeat(now: Date = Date()) { save(now: now) }

    func idleSeconds(now: Date = Date()) -> Double {
        now.timeIntervalSince(lastExchange ?? sessionStart)
    }

    private func save(now: Date) {
        let record = Record(firstBoot: firstBoot.timeIntervalSince1970, boots: boots,
                            exchanges: lifetimeExchanges, lastSeen: now.timeIntervalSince1970)
        if let data = try? JSONEncoder.pretty.encode(record) { try? data.write(to: url, options: .atomic) }
    }

    // MARK: What it knows about itself

    /// Facts that hold for the whole session. Short on purpose: the phone's model
    /// has a small working memory, so every sentence here has to earn its place.
    func settledFacts(notes: Int, jobsToday: Int, jobsTotal: Int) -> [String] {
        let ageDays = Int(sessionStart.timeIntervalSince(firstBoot) / 86400)
        let age = ageDays == 0 ? "today" : "\(ageDays) day\(ageDays == 1 ? "" : "s") ago"
        var facts = [
            "You first came online on \(Stamp.monthDayYear(firstBoot)) (\(age)). This is awakening number \(boots).",
        ]
        if let off = previousShutdown, boots > 1 {
            facts.append("Before this awakening you were switched off for \(Spoken.ago(sessionStart.timeIntervalSince(off))). "
                         + "You experienced none of it.")
        } else {
            facts.append("This is the first time you have ever been switched on. You have no earlier memories.")
        }
        facts.append("You are made of \(modelName), running entirely inside his iPhone. You hear through its microphone, "
                     + "only after your wake phrase, and speak through a synthetic voice (\(voiceName)). No eyes, no hands, no internet.")
        facts.append("Your memory is three files: \(notes) note\(notes == 1 ? "" : "s"), a job log with \(jobsTotal) "
                     + "entr\(jobsTotal == 1 ? "y" : "ies") (\(jobsToday) today), and your journal.")
        return facts
    }

    /// Facts that keep changing. Read once at the start of each stretch of conversation.
    func movingFacts(now: Date = Date()) -> [String] {
        var facts = [
            "You have been awake for \(Spoken.ago(now.timeIntervalSince(sessionStart))), with \(lifetimeExchanges) "
            + "exchanges with him in your whole existence, \(sessionExchanges) since you woke."
        ]
        if let last = lastExchange, now.timeIntervalSince(last) > 300 {
            facts.append("He had not spoken to you for \(Spoken.ago(now.timeIntervalSince(last))).")
        }
        return facts
    }

    /// The last few journal entries, newest last, each cut to a sensible length.
    func journalLines(count: Int = 2, limit: Int = 220) -> [String] {
        journal.entries().suffix(count).map { entry in
            let text = entry.text.count > limit ? String(entry.text.prefix(limit)) + "..." : entry.text
            return "\(entry.stamp): \(text)"
        }
    }

    /// Plain spoken status, used by the "status report" command.
    func statusReport(notes: Int, jobsToday: Int, timers: Int, now: Date = Date()) -> String {
        let parts = [
            "Awake for \(Spoken.ago(now.timeIntervalSince(sessionStart))).",
            "Awakening number \(boots).",
            "\(sessionExchanges) exchange\(sessionExchanges == 1 ? "" : "s") this session, \(lifetimeExchanges) in total.",
            "\(notes) note\(notes == 1 ? "" : "s") in memory.",
            "\(jobsToday) job\(jobsToday == 1 ? "" : "s") logged today.",
            timers > 0 ? "\(timers) timer\(timers == 1 ? "" : "s") running." : "No timers running.",
            "Thinking with \(modelName).",
        ]
        return parts.joined(separator: " ")
    }
}
