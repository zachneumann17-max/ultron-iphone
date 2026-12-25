import Foundation

/// What he has switched on by voice or in Settings.
final class Mode {
    var persona = true      // false = plain mode
    var attitude = 4        // 1...5
    init(persona: Bool = true, attitude: Int = 4) {
        self.persona = persona
        self.attitude = max(1, min(5, attitude))
    }
}

/// The answer to a built-in command.
struct Reply: Equatable {
    var say = ""
    /// True for "power down": say the line, then stop listening.
    var exit = false
}

/// Built-in commands that are handled directly, without asking the language model.
///
/// These are the things that must work every time and must never be invented:
/// saving a note, writing the job log, running a timer, telling the time,
/// switching modes. Anything that does not match a command here goes to the
/// model as conversation.
final class Skills {
    let mode: Mode
    let notes: NoteStore
    let jobs: DatedLog
    let timers: TimerBook
    let me: SelfModel?
    /// The last thing Ultron said, for "say that again".
    var lastSpoken = ""

    init(mode: Mode, notes: NoteStore, jobs: DatedLog, timers: TimerBook, me: SelfModel? = nil) {
        self.mode = mode
        self.notes = notes
        self.jobs = jobs
        self.timers = timers
        self.me = me
    }

    // MARK: Helpers

    func line(_ key: String, _ values: [String: String] = [:]) -> String {
        guard let entry = Lines.table[key] else { return "" }
        let options = (mode.persona || entry.plain.isEmpty) ? entry.persona : entry.plain
        var text = options.randomElement() ?? ""
        for (name, value) in values {
            text = text.replacingOccurrences(of: "{\(name)}", with: value)
        }
        return text
    }

    /// Speech recognizers like curly apostrophes; the patterns below expect straight ones.
    static func normalize(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: "\u{2018}", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Dispatcher

    /// Returns a Reply if the text was a built-in command, otherwise nil.
    func handle(_ text: String, now: Date = Date()) -> Reply? {
        let said = Skills.normalize(text)
        var low = said.lowercased()
        low = Rx("[.!?,;:]+$").replacing(in: low, with: "")
        // The phone's recognizer adds commas ("hey, set a timer"). They never matter to a command.
        low = low.replacingOccurrences(of: ",", with: " ").squeezed
        low = Rx("^(?:(?:please|okay|ok|hey|so|and|now|ultron(?! mode))\\s+)+").replacing(in: low, with: "")
        low = Rx("\\s+(?:please|ultron)$").replacing(in: low, with: "")
        if low.isEmpty { return Reply() }

        let handlers: [(String, String, Date) -> Reply?] = [
            cancel, power, modes, attitude, status, clock, repeatLast, timerCommands, jobLog, noteCommands,
        ]
        for handler in handlers {
            if let reply = handler(low, said, now) { return reply }
        }
        return nil
    }

    // MARK: Individual commands

    private func cancel(_ low: String, _ said: String, _ now: Date) -> Reply? {
        if Rx("never\\s?mind|cancel|stop|forget it|nothing|shut up|be quiet|quiet", full: true).matches(low) {
            return Reply()      // say nothing, go back to waiting
        }
        return nil
    }

    /// Time and date come from the phone's clock, never from the model.
    private func clock(_ low: String, _ said: String, _ now: Date) -> Reply? {
        let time = "what(?:'s| is)? ?(?:the )?time(?: is it)?(?: now| right now)?|what time(?: is it|'s it)(?: now| right now)?|"
            + "(?:do you have|got|tell me) the time|time check"
        if Rx(time, full: true).matches(low) {
            return Reply(say: "It is \(Stamp.clock(now)).")
        }
        let date = "what(?:'s| is)? ?(?:the |today's |todays )?(?:date|day)(?: is it| is today| today)?|"
            + "what day (?:is it|is today|of the week is it)(?: today)?|what(?:'s| is) today"
        if Rx(date, full: true).matches(low) {
            return Reply(say: "It is \(Stamp.longDate(now)).")
        }
        return nil
    }

    private func power(_ low: String, _ said: String, _ now: Date) -> Reply? {
        if Rx("(?:power down|shut ?down|go to sleep|goodbye|good night)(?: ultron)?", full: true).matches(low) {
            return Reply(say: line("goodbye"), exit: true)
        }
        return nil
    }

    private func modes(_ low: String, _ said: String, _ now: Date) -> Reply? {
        if Rx("(?:(?:go|switch|change) (?:in)?to |enter |use )?(?:plain|normal|serious) mode", full: true).matches(low) {
            mode.persona = false
            return Reply(say: line("plain_on"))
        }
        if Rx("(?:(?:go|switch|change) (?:back )?(?:in)?to |enter |use |back to )?(?:ultron|altron|ultra) mode", full: true).matches(low) {
            mode.persona = true
            return Reply(say: line("persona_on"))
        }
        return nil
    }

    private static let levelWords = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "to": 2, "too": 2, "for": 4]

    private func attitude(_ low: String, _ said: String, _ now: Date) -> Reply? {
        var level: Int
        if let m = Rx("(?:set )?(?:the )?attitude(?: level)?(?: to)? (\\d|one|two|three|four|five|to|too|for)", full: true).first(in: low),
           let raw = m[1] {
            level = Int(raw) ?? Skills.levelWords[raw] ?? mode.attitude
        } else if Rx("more attitude|turn it up|turn up the attitude|be meaner|more sarcasm", full: true).matches(low) {
            level = mode.attitude + 1
        } else if Rx("less attitude|tone it down|turn it down|turn down the attitude|be nicer|less sarcasm", full: true).matches(low) {
            level = mode.attitude - 1
        } else {
            return nil
        }
        level = max(1, min(5, level))
        mode.attitude = level
        if mode.persona { return Reply(say: Lines.attitude[level] ?? "Level \(level).") }
        return Reply(say: "Attitude level \(level). It applies when Ultron mode is on.")
    }

    private func status(_ low: String, _ said: String, _ now: Date) -> Reply? {
        guard let me else { return nil }
        let pattern = "(?:give me (?:a |your )?)?(?:status report|system status|status|report status|self[\\s-]?check)"
            + "|how long have you been (?:awake|on|running|up|online)"
        guard Rx(pattern, full: true).matches(low) else { return nil }
        return Reply(say: me.statusReport(notes: notes.notes.count, jobsToday: jobs.count(on: now),
                                          timers: timers.items.count, now: now))
    }

    private func repeatLast(_ low: String, _ said: String, _ now: Date) -> Reply? {
        guard Rx("(?:say (?:that|it) again|repeat (?:that|it)|come again|what did you (?:just )?say|(?:say|one more) (?:again|time))", full: true).matches(low) else {
            return nil
        }
        return Reply(say: lastSpoken.isEmpty ? "I have not said anything yet." : lastSpoken)
    }

    private func timerCommands(_ low: String, _ said: String, _ now: Date) -> Reply? {
        if Rx("\\b(?:cancel|stop|clear|kill)\\b.*\\btimers?\\b").matches(low) {
            let count = timers.cancelAll()
            if count == 0 { return Reply(say: line("no_timers")) }
            return Reply(say: line("timers_cancelled", ["n": "\(count)", "s": count == 1 ? "" : "s"]))
        }

        if Rx("\\b(?:how much time|how long).*\\b(?:left|remaining|timer)\\b|\\btimer status\\b|\\bany timers\\b").matches(low) {
            let running = timers.running(now: now)
            if running.isEmpty { return Reply(say: line("no_timers")) }
            let parts = running.map { "\(Spoken.duration($0.left)) left" + ($0.label.isEmpty ? "" : " on \($0.label)") }
            return Reply(say: parts.joined(separator: ". ") + ".")
        }

        let isTimer = Rx("\\b(?:set|start|begin|give me|put)\\b.*\\b(?:timer|alarm|countdown)\\b").matches(low)
        let isRemind = Rx("\\bremind me\\b").matches(low)
        guard isTimer || isRemind else { return nil }

        guard let parsed = Spoken.duration(in: low) else { return Reply(say: line("timer_how_long")) }
        let label = Skills.timerLabel(parsed.rest, remind: isRemind)
        timers.start(seconds: parsed.seconds, label: label, now: now)
        let spoken = Spoken.duration(parsed.seconds).capitalizedFirst
        if label.isEmpty { return Reply(say: line("timer_set", ["d": spoken])) }
        return Reply(say: line("timer_set_label", ["d": spoken, "label": label]))
    }

    /// What is left of the sentence once the duration and command words are gone.
    static func timerLabel(_ text: String, remind: Bool) -> String {
        var rest = Rx("\\b(?:can you|could you|would you|please)\\b").replacing(in: text, with: " ")
        if remind {
            rest = Rx("\\bremind me\\b").replacing(in: rest, with: " ")
            rest = Rx("\\b(?:in|after)\\s*$").replacing(in: rest.trimmed(), with: " ")
            rest = Rx("\\b(?:in|after)\\s+(?=to\\b|about\\b|that\\b)").replacing(in: rest, with: " ")
            rest = Rx("^\\s*(?:in|after)\\b").replacing(in: rest, with: " ")
            rest = Rx("^\\s*(?:to|about|that)\\b").replacing(in: rest.trimmed(), with: " ")
        } else {
            rest = Rx("\\b(?:set|start|begin|give me|put)\\b").replacing(in: rest, with: " ")
            rest = Rx("\\b(?:a|an|another|the)?\\s*(?:timer|alarm|countdown)\\b").replacing(in: rest, with: " ")
            rest = Rx("\\b(?:on|of)\\s*$").replacing(in: rest.trimmed(), with: " ")
            rest = Rx("^\\s*(?:for|of|on)\\b").replacing(in: rest.trimmed(), with: " ")
            rest = Rx("^\\s*(?:for|called|named|labeled)\\b").replacing(in: rest.trimmed(), with: " ")
        }
        rest = rest.squeezed.trimmed(" ,.-")
        rest = Rx("^(?:for|to|about)\\s+").replacing(in: rest, with: "")
        return ["for", "to", "in", "and"].contains(rest) ? "" : rest
    }

    private func jobLog(_ low: String, _ said: String, _ now: Date) -> Reply? {
        if Rx("\\b(?:read|what(?:'s| is) in|what did i log|show)\\b.*\\b(?:job ?log|log)\\b").matches(low)
            || Rx("what did i log(?: today)?", full: true).matches(low) {
            let recent = jobs.recent(now: now)
            if recent.entries.isEmpty { return Reply(say: line("log_empty")) }
            let today = recent.label == "today"
            let body = recent.entries.map { entry in
                today ? "At \(entry.stamp.suffix(5)). \(entry.text)" : "On \(entry.stamp). \(entry.text)"
            }.joined(separator: " Next. ")
            return Reply(say: (today ? "Logged today. " : "Most recent entries. ") + body)
        }

        let add = "^(?:job ?log|log (?:this |that |a |the |another )?job|add (?:this |that )?to (?:the |my )?job ?log"
            + "|log this|log that|log entry|new job ?log entry)\\b[\\s,:.\\-]*(.*)$"
        if let m = Rx(add).first(in: said) {
            let entry = (m[1] ?? "").trimmed()
            if entry.count < 3 { return Reply(say: line("log_what")) }
            jobs.add(entry.capitalizedFirst, now: now)
            return Reply(say: line("logged"))
        }
        return nil
    }

    private func noteCommands(_ low: String, _ said: String, _ now: Date) -> Reply? {
        if Rx("forget (?:everything|all (?:of )?(?:it|that|my notes)|all notes)|(?:clear|wipe|erase) (?:your memory|all notes|my notes)", full: true).matches(low) {
            let count = notes.archiveAll(now: now)
            return Reply(say: count > 0 ? line("wiped", ["n": "\(count)"]) : line("nothing_to_forget"))
        }

        if Rx("forget (?:that|the last (?:one|thing|note)|that last (?:one|thing|note)|what i just (?:said|told you))", full: true).matches(low) {
            if let gone = notes.forgetLast() { return Reply(say: line("forgot_last", ["x": gone])) }
            return Reply(say: line("nothing_to_forget"))
        }

        if Rx("what do you remember|what have i told you(?: to remember)?|(?:list|read)(?: me)?(?: back)? (?:my |the |your )?notes|what are my notes", full: true).matches(low) {
            let all = notes.notes
            if all.isEmpty { return Reply(say: line("no_notes")) }
            let count = "\(all.count) thing\(all.count == 1 ? "" : "s")"
            let items = all.suffix(10).map { $0.text.trimmed(" .") + "." }.joined(separator: " Next. ")
            return Reply(say: "You have told me \(count). \(items)")
        }

        let keep = "^(?:please\\s+)?(?:remember|make a note|note|take a note|don't let me forget|do not let me forget)"
            + "(?:\\s+that|\\s+to|\\s*[:,])?\\s+(.+)$"
        let question = "^(?:please\\s+)?remember\\s+(?:when|how|what|who|where|why|the time)\\b"
        // Strip a leading "Hey," or "Ultron," the same way the lowercase copy was stripped.
        let spoken = Rx("^(?:(?:please|okay|ok|hey|so|and|now|ultron)[,\\s]+)+").replacing(in: said, with: "")
        if let m = Rx(keep).first(in: spoken), !Rx(question).matches(spoken) {
            var note = (m[1] ?? "").trimmed().trimmed(" .")
            if note.count >= 3 {
                if Rx("^(?:please\\s+)?(?:remember|don't let me forget|do not let me forget)\\s+to\\b").matches(spoken) {
                    note = "To " + note
                }
                notes.add(note.capitalizedFirst, now: now)
                return Reply(say: line("remembered"))
            }
        }
        return nil
    }

    // MARK: Timer callback text

    func timerFinishedLine(_ label: String) -> String {
        label.isEmpty ? line("timer_done") : line("timer_done_label", ["label": label])
    }
}
