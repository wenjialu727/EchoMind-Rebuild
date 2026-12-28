import Foundation

struct ReadingSample {
    let lines: [String]
    let targets: [String]

    // D114 is a fixed teaching sample. Reject modified text instead of guessing offsets.
    static func load(bundle: Bundle = .main) -> Self? {
        guard let url = bundle.url(forResource: "D114", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let lines = text.split(whereSeparator: \.isNewline).map(String.init)
        let targets = zip(lines, [14, 21]).compactMap { line, start in
            TextRange(start: start, length: 4).slice(in: line)
        }
        guard lines.count == 2, targets == ["bank", "bank"] else { return nil }
        return Self(lines: lines, targets: targets)
    }
}

enum LicenseFile: String, CaseIterable {
    case wordnet = "WordNet-3.0-LICENSE"
    case chinese = "COW-LICENSE"
    case citation = "COW-citation"
    case database = "GRDB-LICENSE"

    var title: String {
        switch self {
        case .wordnet: "WordNet 3.0"
        case .chinese: "Chinese Open WordNet"
        case .citation: "中文词典引用"
        case .database: "GRDB 7.12.1"
        }
    }

    var content: String? {
        guard let url = Bundle.main.url(forResource: rawValue, withExtension: self == .citation ? "bib" : "txt")
        else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }
}
