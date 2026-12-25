import Foundation

/// A note he asked Ultron to keep ("remember that ...").
struct Note: Codable, Equatable {
    var text: String
    var added: String
}

/// Notes file. Everything stays on the phone, in the app's Documents folder.
final class NoteStore {
    let url: URL
    private(set) var notes: [Note] = []

    init(folder: URL) {
        url = folder.appendingPathComponent("memory.json")
        guard let data = try? Data(contentsOf: url) else { return }
        if let saved = try? JSONDecoder().decode([Note].self, from: data) {
            notes = saved
        } else {
            // Keep the unreadable file for inspection instead of overwriting it.
            let spare = folder.appendingPathComponent("memory.broken-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: url, to: spare)
        }
    }

    func add(_ text: String, now: Date = Date()) {
        notes.append(Note(text: text, added: Stamp.minute(now)))
        save()
    }

    func forgetLast() -> String? {
        guard let gone = notes.popLast() else { return nil }
        save()
        return gone.text
    }

    /// Clears the notes but keeps a dated copy, so a misheard command is recoverable.
    func archiveAll(now: Date = Date()) -> Int {
        let count = notes.count
        guard count > 0 else { return 0 }
        let backup = url.deletingLastPathComponent().appendingPathComponent("memory-archive-\(Stamp.file(now)).json")
        if let data = try? JSONEncoder.pretty.encode(notes) { try? data.write(to: backup, options: .atomic) }
        notes = []
        save()
        return count
    }

    private func save() {
        if let data = try? JSONEncoder.pretty.encode(notes) { try? data.write(to: url, options: .atomic) }
    }
}

/// A dated text file: used for the job log and for Ultron's own journal.
final class DatedLog {
    let url: URL

    init(folder: URL, name: String) {
        url = folder.appendingPathComponent(name)
    }

    func add(_ text: String, now: Date = Date()) {
        let clean = text.squeezed
        guard !clean.isEmpty else { return }
        let existing = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let updated = existing + "## \(Stamp.minute(now))\n\(clean)\n\n"
        try? updated.data(using: .utf8)?.write(to: url, options: .atomic)
    }

    func entries() -> [(stamp: String, text: String)] {
        guard let all = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        var out: [(String, String)] = []
        for block in all.components(separatedBy: "## ").dropFirst() {
            guard let newline = block.firstIndex(of: "\n") else { continue }
            let stamp = block[..<newline].trimmingCharacters(in: .whitespacesAndNewlines)
            let body = block[newline...].trimmingCharacters(in: .whitespacesAndNewlines)
            out.append((stamp, body))
        }
        return out
    }

    /// Today's entries, or the last three if nothing was written today.
    func recent(now: Date = Date()) -> (label: String, entries: [(stamp: String, text: String)]) {
        let all = entries()
        let today = Stamp.day(now)
        let todays = all.filter { $0.stamp.hasPrefix(today) }
        if !todays.isEmpty { return ("today", todays) }
        return ("recent", Array(all.suffix(3)))
    }

    func count(on day: Date) -> Int {
        let prefix = Stamp.day(day)
        return entries().filter { $0.stamp.hasPrefix(prefix) }.count
    }
}

/// One running countdown.
struct TimerItem: Codable, Equatable {
    let id: String
    let label: String
    let ends: Date
}

/// Countdown timers. Saved to disk so a timer survives the app being closed and reopened.
/// The app checks `popDue` once a second and speaks whatever has finished.
final class TimerBook {
    private(set) var items: [TimerItem] = []
    private let url: URL?

    init(folder: URL?) {
        url = folder?.appendingPathComponent("timers.json")
        if let url, let data = try? Data(contentsOf: url),
           let saved = try? JSONDecoder().decode([TimerItem].self, from: data) {
            items = saved
        }
    }

    @discardableResult
    func start(seconds: Double, label: String, now: Date = Date()) -> TimerItem {
        let item = TimerItem(id: UUID().uuidString, label: label, ends: now.addingTimeInterval(seconds))
        items.append(item)
        save()
        return item
    }

    @discardableResult
    func cancelAll() -> Int {
        let count = items.count
        items = []
        save()
        return count
    }

    func running(now: Date = Date()) -> [(label: String, left: Double)] {
        items.map { ($0.label, max(0, $0.ends.timeIntervalSince(now))) }
    }

    /// Removes and returns the timers that have run out.
    func popDue(now: Date = Date()) -> [TimerItem] {
        let due = items.filter { $0.ends <= now }
        guard !due.isEmpty else { return [] }
        items.removeAll { $0.ends <= now }
        save()
        return due
    }

    private func save() {
        guard let url else { return }
        if let data = try? JSONEncoder.pretty.encode(items) { try? data.write(to: url, options: .atomic) }
    }
}

extension JSONEncoder {
    static var pretty: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}
