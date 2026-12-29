import Foundation

/// One index per immutable revision. Layout changes never change the offsets.
struct ReadingIndex: Sendable {
    let text: String
    let material: String
    let version: Int
    let words: [TextRange]
    private let dots: Set<Int>

    // The address alternative consumes the whole address before the word alternative can run.
    private static let pattern: NSRegularExpression? = {
        let address = #"(?<![\w.+%-])(?:(?:https?://|www\.)[^\s<>]+|[\w.+%-]+@[\w.-]+\.[a-z]{2,}|(?:[a-z0-9-]+\.)+(?:com|net|org|edu|gov|cn|io)(?![a-z])(?:/[^\s<>]*)?)"#
        let abbreviation = #"(?:\p{Latin}\.)+\p{Latin}(?![\p{Latin}\d])\.?"#
        let letters = #"[\p{Latin}\p{M}0-9]"#
        let join = #"(?<=[\p{Latin}\p{M}])['’‐‑-](?=\p{Latin})"#
        let word = #"(?<![0-9])[0-9]*+\p{Latin}(?:"# + letters + "|" + join + ")*"
        return try? NSRegularExpression(pattern: address + "|(" + abbreviation + "|" + word + ")",
                                        options: .caseInsensitive)
    }()

    init(text: String, material: String, version: Int) {
        self.text = text
        self.material = material
        self.version = version
        var ranges = [TextRange]()
        var punctuation = Set<Int>()
        let original = text as NSString
        let full = NSRange(location: 0, length: original.length)
        Self.pattern?.enumerateMatches(in: text, range: full) { match, _, _ in
            guard let range = match?.range(at: 1), range.location != NSNotFound else { return }
            ranges.append(TextRange(start: range.location, length: range.length))
            for i in range.location..<NSMaxRange(range) where original.character(at: i) == 46 {
                punctuation.insert(i)
            }
        }
        words = ranges
        dots = punctuation
    }

    func hit(_ offset: Int) -> TextRange? {
        guard offset >= 0, !dots.contains(offset) else { return nil }
        var low = 0, high = words.count
        while low < high {
            let middle = low + (high - low) / 2
            let candidate = words[middle]
            if offset < candidate.start { high = middle }
            else if offset - candidate.start >= candidate.length { low = middle + 1 }
            else { return candidate }
        }
        return nil
    }

    func step(from current: TextRange?, forward: Bool) -> TextRange? {
        guard let current else { return forward ? words.first : words.last }
        var low = 0, high = words.count
        while low < high {
            let mid = low + (high - low) / 2
            if words[mid].start < current.start { low = mid + 1 } else { high = mid }
        }
        guard words.indices.contains(low), words[low] == current else { return nil }
        let next = low + (forward ? 1 : -1)
        return words.indices.contains(next) ? words[next] : nil
    }

    func highlights(_ snapshots: [SourcePosition: String]) -> [TextRange] {
        snapshots.compactMap { position, surface -> TextRange? in
            guard position.material == material, position.version == version,
                  hit(position.range.start) == position.range,
                  let actual = position.range.slice(in: text),
                  actual.utf8.elementsEqual(surface.utf8) else { return nil }
            return position.range
        }.sorted { $0.start < $1.start }
    }
}

enum LookupForms {
    static func normalized(_ input: String) -> String? {
        guard !input.contains(where: \.isNewline) else { return nil }
        let key = input.precomposedStringWithCanonicalMapping.lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "‐", with: "-")
            .replacingOccurrences(of: "‑", with: "-")
            .split(whereSeparator: \.isWhitespace).joined(separator: "_")
        return key.isEmpty ? nil : key
    }

    // Single pass only. Each candidate must resolve in the same part of speech.
    static func bases(_ input: String, pos: String) -> [String] {
        let suffixes: [(String,String)]
        switch pos {
        case "n":
            suffixes = [("'s",""),("s",""),("ses","s"),("ves","f"),("xes","x"),
                        ("zes","z"),("ches","ch"),("shes","sh"),("men","man"),("ies","y")]
        case "v":
            suffixes = [("s",""),("ies","y"),("es","e"),("es",""),("ed","e"),
                        ("ed",""),("ing","e"),("ing","")]
        case "a":
            suffixes = [("er",""),("est",""),("er","e"),("est","e")]
        default: return []
        }
        return suffixes.compactMap { suffix, replacement in
            guard input.hasSuffix(suffix), input.count > suffix.count else { return nil }
            return String(input.dropLast(suffix.count)) + replacement
        }
    }
}
