import Foundation

/// A small wrapper around NSRegularExpression so command patterns read like the
/// ones in the laptop version. Patterns are compiled once and kept.
struct Rx {
    struct Match {
        let range: Range<String.Index>
        let groups: [String?]
        /// Group 0 is the whole match.
        subscript(_ index: Int) -> String? { index < groups.count ? groups[index] : nil }
        var text: String { groups[0] ?? "" }
    }

    private let regex: NSRegularExpression

    private static var cache: [String: NSRegularExpression] = [:]
    private static let lock = NSLock()

    /// - Parameters:
    ///   - full: the pattern must match the whole string, not just part of it.
    ///   - cased: match upper and lower case exactly (default ignores case).
    init(_ pattern: String, full: Bool = false, cased: Bool = false) {
        let source = full ? "\\A(?:\(pattern))\\z" : pattern
        let key = (cased ? "C" : "i") + source
        Rx.lock.lock()
        defer { Rx.lock.unlock() }
        if let known = Rx.cache[key] {
            regex = known
            return
        }
        var options: NSRegularExpression.Options = [.dotMatchesLineSeparators]
        if !cased { options.insert(.caseInsensitive) }
        // A pattern that fails to compile is a programming mistake caught by the tests.
        regex = try! NSRegularExpression(pattern: source, options: options)
        Rx.cache[key] = regex
    }

    func first(in text: String) -> Match? {
        let whole = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let found = regex.firstMatch(in: text, options: [], range: whole) else { return nil }
        return Rx.convert(found, in: text)
    }

    func all(in text: String) -> [Match] {
        let whole = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, options: [], range: whole).compactMap { Rx.convert($0, in: text) }
    }

    func matches(_ text: String) -> Bool { first(in: text) != nil }

    /// Replaces every match with plain text (no $1 substitution).
    func replacing(in text: String, with replacement: String) -> String {
        let whole = NSRange(text.startIndex..<text.endIndex, in: text)
        let template = NSRegularExpression.escapedTemplate(for: replacement)
        return regex.stringByReplacingMatches(in: text, options: [], range: whole, withTemplate: template)
    }

    /// Replaces every match using a function of the match.
    func replacing(in text: String, using transform: (Match) -> String) -> String {
        var out = ""
        var cursor = text.startIndex
        for match in all(in: text) {
            out += text[cursor..<match.range.lowerBound]
            out += transform(match)
            cursor = match.range.upperBound
        }
        out += text[cursor...]
        return out
    }

    private static func convert(_ result: NSTextCheckingResult, in text: String) -> Match? {
        guard let range = Range(result.range, in: text) else { return nil }
        var groups: [String?] = []
        for index in 0..<result.numberOfRanges {
            let ns = result.range(at: index)
            if ns.location == NSNotFound {
                groups.append(nil)
            } else if let r = Range(ns, in: text) {
                groups.append(String(text[r]))
            } else {
                groups.append(nil)
            }
        }
        return Match(range: range, groups: groups)
    }
}

extension String {
    /// Collapses runs of spaces and trims the ends.
    var squeezed: String {
        Rx("\\s+").replacing(in: self, with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func trimmed(_ characters: String = " \n\t") -> String {
        trimmingCharacters(in: CharacterSet(charactersIn: characters))
    }

    var capitalizedFirst: String {
        guard let first = self.first else { return self }
        return String(first).uppercased() + dropFirst()
    }

    /// Replaces the first occurrence only.
    func replacingFirst(_ target: String, with replacement: String) -> String {
        guard let range = range(of: target) else { return self }
        return replacingCharacters(in: range, with: replacement)
    }
}
