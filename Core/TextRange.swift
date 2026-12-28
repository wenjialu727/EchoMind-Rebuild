/// Positive, half-open UTF-16 coordinates in the original, unnormalized text.
struct TextRange: Hashable, Sendable {
    let start: Int
    let length: Int

    private func bounds(in text: String) -> Range<String.Index>? {
        let units = text.utf16
        guard start >= 0, length > 0, start <= units.count, length <= units.count - start,
              let a = units.index(units.startIndex, offsetBy: start, limitedBy: units.endIndex),
              let b = units.index(a, offsetBy: length, limitedBy: units.endIndex),
              let lower = a.samePosition(in: text),
              let upper = b.samePosition(in: text) else { return nil }
        return lower..<upper
    }

    func slice(in text: String) -> String? {
        bounds(in: text).map { String(text[$0]) }
    }

    func relative(to sentence: TextRange, in text: String) -> TextRange? {
        guard let word = bounds(in: text), let line = sentence.bounds(in: text),
              line.lowerBound <= word.lowerBound, word.upperBound <= line.upperBound
        else { return nil }
        return TextRange(start: start - sentence.start, length: length)
    }
}
