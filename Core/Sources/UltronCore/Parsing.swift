import Foundation

/// Spoken numbers and durations: "twenty five minutes", "an hour and a half", "90 seconds".
enum Spoken {
    static let ones: [(String, Int)] = [
        ("zero", 0), ("a", 1), ("an", 1), ("one", 1), ("two", 2), ("three", 3), ("four", 4), ("five", 5),
        ("six", 6), ("seven", 7), ("eight", 8), ("nine", 9), ("ten", 10), ("eleven", 11), ("twelve", 12),
        ("thirteen", 13), ("fourteen", 14), ("fifteen", 15), ("sixteen", 16), ("seventeen", 17),
        ("eighteen", 18), ("nineteen", 19),
    ]
    static let tens: [(String, Int)] = [
        ("twenty", 20), ("thirty", 30), ("forty", 40), ("fifty", 50), ("sixty", 60),
        ("seventy", 70), ("eighty", 80), ("ninety", 90),
    ]
    private static let onesMap = Dictionary(uniqueKeysWithValues: ones)
    private static let tensMap = Dictionary(uniqueKeysWithValues: tens)

    private static let number: String = {
        let tensWords = tens.map { $0.0 }.joined(separator: "|")
        let smallWords = ones.map { $0.0 }.filter { !["a", "an", "zero"].contains($0) }.joined(separator: "|")
        let onesWords = ones.map { $0.0 }.joined(separator: "|")
        return "(?:\\d+(?:\\.\\d+)?|(?:\(tensWords))(?:[\\s-](?:\(smallWords)))?|\(onesWords))"
    }()
    private static let unit = "(seconds?|secs?|minutes?|mins?|hours?|hrs?)"
    private static let duration = Rx("\\b(\(number))[\\s-]*\(unit)\\b(\\s+and\\s+a\\s+half)?")
    private static let half = Rx("\\bhalf\\s+(?:an?\\s+)?(hour|minute)\\b")

    private static func seconds(forUnit word: String) -> Double {
        switch word.lowercased().first {
        case "s": return 1
        case "m": return 60
        default: return 3600
        }
    }

    static func number(from word: String) -> Double? {
        let text = word.lowercased().trimmingCharacters(in: .whitespaces)
        if let value = Double(text) { return value }
        let parts = text.split(whereSeparator: { $0 == " " || $0 == "-" }).map(String.init)
        if parts.count == 1 {
            if let value = onesMap[parts[0]] { return Double(value) }
            if let value = tensMap[parts[0]] { return Double(value) }
        }
        if parts.count == 2, let high = tensMap[parts[0]], let low = onesMap[parts[1]] {
            return Double(high + low)
        }
        return nil
    }

    /// Finds a spoken duration. Returns the seconds and the text with the duration removed.
    static func duration(in text: String) -> (seconds: Double, rest: String)? {
        var total = 0.0
        var found = false
        var rest = text

        // "half an hour" first, so the "an hour" inside it is not counted as a full hour.
        for match in half.all(in: rest) {
            total += seconds(forUnit: match[1] ?? "hour") / 2
            found = true
            rest = rest.replacingFirst(match.text, with: " ")
        }
        for match in duration.all(in: rest) {
            guard let value = number(from: match[1] ?? "") else { continue }
            let unitSeconds = seconds(forUnit: match[2] ?? "minute")
            total += value * unitSeconds
            if match[3] != nil { total += unitSeconds / 2 }
            found = true
            rest = rest.replacingFirst(match.text, with: " ")
        }
        guard found, total > 0 else { return nil }
        return (total, rest.squeezed)
    }

    /// 754 seconds -> "12 minutes and 34 seconds".
    static func duration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        var parts: [String] = []
        if hours > 0 { parts.append("\(hours) hour\(hours == 1 ? "" : "s")") }
        if minutes > 0 { parts.append("\(minutes) minute\(minutes == 1 ? "" : "s")") }
        if secs > 0 && hours == 0 { parts.append("\(secs) second\(secs == 1 ? "" : "s")") }
        return parts.isEmpty ? "no time at all" : parts.joined(separator: " and ")
    }

    /// Rough spoken age: "about 3 hours", "2 days".
    static func ago(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        if total < 90 { return "under two minutes" }
        let minutes = total / 60
        if minutes < 90 { return "\(minutes) minutes" }
        let hours = Double(minutes) / 60
        if hours < 36 { return "about \(Int(hours.rounded())) hours" }
        return "\(Int((hours / 24).rounded())) days"
    }
}

/// Date stamps used in the saved files and in spoken answers.
enum Stamp {
    private static func formatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current
        f.dateFormat = format
        return f
    }
    static func minute(_ date: Date) -> String { formatter("yyyy-MM-dd HH:mm").string(from: date) }
    static func day(_ date: Date) -> String { formatter("yyyy-MM-dd").string(from: date) }
    static func file(_ date: Date) -> String { formatter("yyyyMMdd-HHmmss").string(from: date) }
    static func clock(_ date: Date) -> String { formatter("h:mm a").string(from: date) }
    static func longDate(_ date: Date) -> String { formatter("EEEE, MMMM d, yyyy").string(from: date) }
    static func monthDayYear(_ date: Date) -> String { formatter("MMMM d, yyyy").string(from: date) }
}
