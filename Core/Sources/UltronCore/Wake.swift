import Foundation

/// Finds the wake phrase in what the phone's speech recognizer has written so far.
///
/// On the phone there is no separate wake-word detector. The recognizer runs while
/// the app is open, and this looks for "Hey Ultron" in its running text. Speech
/// recognizers do not know the name, so the near-misses they tend to write
/// ("hey ultra", "hey all tron", "hey altron") count as well.
enum Wake {
    private static let openers: Set<String> = ["hey", "hay", "hi", "a", "ok", "okay", "yo", "eh", "he", "they", "say"]
    private static let names: Set<String> = [
        "ultron", "ultrons", "ultron's", "altron", "ultran", "ultrawn", "ultronn", "oltron", "eltron",
        "voltron", "ultra", "ultrine", "ultrion", "ultrón", "altran", "ultram", "ultrun", "ultrone",
    ]
    /// Two-word spellings of the name: "ultra on", "all tron", "ul tron".
    private static let splitNames: Set<String> = [
        "ultra on", "ultra an", "ultra un", "all tron", "al tron", "ul tron", "ol tron", "all trawn",
        "all drawn", "ultra n", "ultra in", "old tron", "ultra tron", "all tron's", "ult ron",
    ]

    struct Hit: Equatable {
        /// Index of the first word after the wake phrase.
        let nextWord: Int
        /// What was said after the wake phrase, with the recognizer's own spelling and punctuation.
        let remainder: String
    }

    static func words(_ transcript: String) -> [String] {
        transcript.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" }).map(String.init)
    }

    private static func bare(_ word: String) -> String {
        word.lowercased()
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .trimmingCharacters(in: CharacterSet(charactersIn: ".,!?;:\"-"))
    }

    /// Looks for the last "hey ultron" in the transcript, at or after `from`.
    /// - Parameter nameAlone: also accept the name with no "hey" in front.
    static func find(in transcript: String, from: Int = 0, nameAlone: Bool = false) -> Hit? {
        let original = words(transcript)
        let clean = original.map(bare)
        var best: Int?
        var index = max(0, from)
        while index < clean.count {
            var cursor = index
            var hadOpener = false
            if openers.contains(clean[cursor]) {
                hadOpener = true
                cursor += 1
            }
            var end: Int?
            if cursor < clean.count {
                // Two-word spellings first, so "ultra on" is not read as "ultra" followed by "on".
                if cursor + 1 < clean.count, splitNames.contains(clean[cursor] + " " + clean[cursor + 1]) {
                    end = cursor + 2
                } else if names.contains(clean[cursor]) {
                    end = cursor + 1
                }
            }
            if let end, hadOpener || nameAlone {
                best = end
                index = end
            } else {
                index += 1
            }
        }
        guard let next = best else { return nil }
        return Hit(nextWord: next, remainder: remainder(of: original, from: next))
    }

    /// The words from `from` on, tidied: leading punctuation and a stray "please" kept, commas trimmed.
    static func remainder(of words: [String], from: Int) -> String {
        guard from < words.count else { return "" }
        return words[from...].joined(separator: " ").trimmed(" ,.;:-")
    }

    static func remainder(of transcript: String, from: Int) -> String {
        let all = words(transcript)
        guard from < all.count else { return "" }
        let text = all[from...].joined(separator: " ")
        return text.trimmingCharacters(in: CharacterSet(charactersIn: " ,;:-"))
    }

    /// Names worth telling the recognizer to expect.
    static let vocabulary = [
        "Ultron", "Hey Ultron", "torque", "caliper", "rotor", "lug nut", "serpentine belt", "misfire",
        "O2 sensor", "catalytic converter", "Silverado", "F-150", "Camry", "foot pounds", "OBD",
        "job log", "log job", "plain mode", "Ultron mode", "attitude level", "status report", "power down",
    ]
}
