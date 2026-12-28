import Foundation

enum AdviceResult: Equatable, Sendable {
    case stale, invalid, noMatch, uncertain
    case recommend(key: String, evidence: String)
}

struct AdviceSnapshot: Equatable, Sendable {
    struct Candidate: Equatable, Sendable {
        let key: String
        let lemma: String
        let pos: String
        let definition: String
    }

    let requestID: String
    let source: SourcePosition
    var sentence: String
    let sentenceStart: Int
    let target: String
    var candidates: [Candidate]
    let opening: Int
    var manualRevision: Int
    var consentRevision: Int

    /// Pass nil after cancellation, closure or revocation. No selection or write capability here.
    func validate(_ data: Data, current: Self?) -> AdviceResult {
        guard let current, current == self, sentence.utf8.elementsEqual(current.sentence.utf8),
              target.utf8.elementsEqual(current.target.utf8) else { return .stale }
        guard data.count <= 4096, UUID(uuidString: requestID) != nil,
              source.version > 0, sentenceStart >= 0, sentence.count <= 500,
              (1...20).contains(candidates.count),
              Set(candidates.map(\.key)).count == candidates.count,
              candidates.allSatisfy({ !$0.key.isEmpty }),
              source.range.start >= sentenceStart else { return .invalid }
        let word = TextRange(start: source.range.start - sentenceStart, length: source.range.length)
        guard let slice = word.slice(in: sentence), slice.utf8.elementsEqual(target.utf8) else {
            return .invalid
        }

        var parser = AdviceEnvelope(data)
        guard let fields = parser.read(), fields["requestId"] == requestID else { return .invalid }
        switch fields["status"] {
        case "no_match" where fields.count == 3: return .noMatch
        case "uncertain" where fields.count == 3: return .uncertain
        case "match" where fields.count == 5:
            guard let id = fields["candidateId"],
                  let index = candidates.indices.first(where: { "c\($0 + 1)" == id }),
                  let evidence = fields["evidence"], validClue(evidence, outside: word)
            else { return .invalid }
            return .recommend(key: candidates[index].key, evidence: evidence)
        default: return .invalid
        }
    }

    private func validClue(_ clue: String, outside word: TextRange) -> Bool {
        let trimmed = clue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, clue.count <= 60,
              trimmed.lowercased() != target.lowercased() else { return false }

        // Start at every grapheme boundary, including those inside an earlier match.
        // Compare bytes because String equality accepts canonically equivalent spellings.
        var unique: Int?
        for start in sentence.indices {
            guard let end = sentence.index(start, offsetBy: clue.count, limitedBy: sentence.endIndex)
            else { break }
            guard sentence[start..<end].utf8.elementsEqual(clue.utf8) else { continue }
            guard unique == nil else { return false }
            unique = start.utf16Offset(in: sentence)
        }
        guard let offset = unique else { return false }
        return offset + clue.utf16.count <= word.start || offset >= word.start + word.length
    }
}

/// The v1 response is a flat object of strings and the integer 1.
/// Decode each quoted token independently so duplicate keys cannot be collapsed by Codable.
private struct AdviceEnvelope {
    private let bytes: [UInt8]
    private var cursor = 0

    init(_ data: Data) { bytes = Array(data) }

    private mutating func take(_ byte: UInt8) -> Bool {
        while cursor < bytes.count, [9, 10, 13, 32].contains(bytes[cursor]) { cursor += 1 }
        guard cursor < bytes.count, bytes[cursor] == byte else { return false }
        cursor += 1
        return true
    }

    private mutating func quoted() -> String? {
        guard take(0x22) else { return nil }
        let start = cursor - 1
        while cursor < bytes.count {
            let byte = bytes[cursor]
            cursor += 1
            if byte == 0x5C { cursor += 1 }
            if byte == 0x22 {
                return try? JSONDecoder().decode(String.self, from: Data(bytes[start..<cursor]))
            }
        }
        return nil
    }

    mutating func read() -> [String: String]? {
        guard take(0x7B) else { return nil } // {
        var fields: [String: String] = [:]
        repeat {
            guard let key = quoted(), fields[key] == nil, take(0x3A) else { return nil }
            switch key {
            case "version":
                guard take(0x31) else { return nil }
                fields[key] = "1"
            case "requestId", "status", "candidateId", "evidence":
                guard let value = quoted() else { return nil }
                fields[key] = value
            default: return nil
            }
        } while take(0x2C)
        guard take(0x7D), fields["version"] != nil,
              bytes[cursor...].allSatisfy({ [9, 10, 13, 32].contains($0) }) else { return nil }
        return fields
    }
}
