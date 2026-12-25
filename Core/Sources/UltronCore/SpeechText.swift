import Foundation

/// Turns model output into something a voice can read naturally, and cuts a
/// growing reply into sentences so speech can start before the reply is finished.
enum SpeechText {
    private static let digits = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine"]

    private static let spoken: [(Rx, String)] = [
        (Rx("\\bft[\\s.·-]*lbs?\\b"), "foot pounds"),
        (Rx("\\blb[\\s.·-]*ft\\b"), "pound feet"),
        (Rx("\\bin[\\s.·-]*lbs?\\b"), "inch pounds"),
        (Rx("\\bN[\\s·.-]?m\\b", cased: true), "newton meters"),
        (Rx("(?<=\\d)\\s?mm\\b", cased: true), " millimeter"),
        (Rx("\\bpsi\\b"), "P S I"),
        (Rx("\\brpm\\b"), "R P M"),
        (Rx("\\bmph\\b"), "miles per hour"),
        (Rx("\\bmpg\\b"), "miles per gallon"),
        (Rx("\\bOBD[\\s-]?(?:II|2)\\b"), "O B D two"),
        (Rx("(?<=\\d)\\s?°\\s?F\\b", cased: true), " degrees Fahrenheit"),
        (Rx("(?<=\\d)\\s?°\\s?C\\b", cased: true), " degrees Celsius"),
        (Rx("(?<=\\d)\\s?°"), " degrees"),
        (Rx("(?<=\\d)\\s?%"), " percent"),
        (Rx("\\s&\\s"), " and "),
    ]
    private static let troubleCode = Rx("\\b([PBCU])([0-9])([0-9A-F]{3})\\b", cased: true)
    private static let markdown = Rx("[*_#`~>|\\[\\]{}\"\\u201c\\u201d]")
    private static let bullet = Rx("(?m)^\\s*(?:[-•]|\\d+[.)])\\s+")
    private static let emoji = Rx("[\\x{1F000}-\\x{1FAFF}\\x{2600}-\\x{27BF}\\x{FE0F}]")
    private static let sentenceEnd = Rx("(?<=[.!?])[\"')\\]]*\\s+")

    static func clean(_ text: String) -> String {
        var out = emoji.replacing(in: text, with: "")
        out = bullet.replacing(in: out, with: "")
        out = markdown.replacing(in: out, with: "")
        out = out.replacingOccurrences(of: "—", with: ", ")
            .replacingOccurrences(of: "–", with: ", ")
            .replacingOccurrences(of: "…", with: ".")
        // P0300 -> "P zero three zero zero", so the voice does not say "P three hundred".
        out = troubleCode.replacing(in: out) { match in
            let characters = (match[2] ?? "") + (match[3] ?? "")
            let words = characters.map { c -> String in
                if let value = c.wholeNumberValue { return digits[value] }
                return String(c)
            }
            return (match[1] ?? "") + " " + words.joined(separator: " ")
        }
        for (pattern, replacement) in spoken {
            out = pattern.replacing(in: out, with: replacement)
        }
        return out.squeezed
    }

    /// Pulls finished sentences off the front of a growing reply.
    ///
    /// Short fragments ("No.") are held back and joined to the next sentence so the
    /// voice does not sound choppy. Returns the chunks ready to speak and the leftover text.
    static func split(_ buffer: String, minimum: Int = 24) -> (ready: [String], rest: String) {
        var ready: [String] = []
        var start = buffer.startIndex
        for match in sentenceEnd.all(in: buffer) {
            let candidate = buffer[start..<match.range.upperBound].trimmingCharacters(in: .whitespacesAndNewlines)
            if candidate.count >= minimum {
                ready.append(candidate)
                start = match.range.upperBound
            }
        }
        return (ready, String(buffer[start...]))
    }
}

/// Feeds on a reply as it grows and hands back each new sentence once, cleaned for speech.
struct SentenceStream {
    private var consumed = 0
    private var pending = ""

    init() {}

    /// Give it the whole reply so far. Returns sentences that are newly complete.
    mutating func update(_ replySoFar: String) -> [String] {
        let all = Array(replySoFar)
        guard all.count > consumed else { return [] }
        pending += String(all[consumed...])
        consumed = all.count
        let (ready, rest) = SpeechText.split(pending)
        pending = rest
        return ready.map(SentenceStream.polish).filter { !$0.isEmpty }
    }

    /// Call when the reply is complete to get whatever is left.
    mutating func finish() -> [String] {
        let tail = SentenceStream.polish(pending)
        pending = ""
        return tail.isEmpty ? [] : [tail]
    }

    private static func polish(_ chunk: String) -> String {
        SpeechText.clean(chunk.trimmed(" \"\u{201c}\u{201d}\n\t"))
    }
}
