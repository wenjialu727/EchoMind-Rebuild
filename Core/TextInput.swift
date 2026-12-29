import Foundation

struct TextInput: Sendable {
    let title, body: String
    var count: Int { body.count }
    private var manual: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    var name: String {
        if !manual.isEmpty { return manual }
        for line in body.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return String(trimmed.prefix(24)) }
        }
        return ""
    }
    var issue: String? {
        if manual.count > 100 { return "标题超过 100 字，请调整" }
        if count > 50000 { return "正文超出 \(count - 50000) 字，请删减后保存" }
        if canonical.isEmpty { return "请输入正文" }
        if !body.utf8.contains(where: Self.letter) { return "正文中至少需要一个英文字母" }
        return nil
    }
    var canonical: String { body.trimmingCharacters(in: .whitespacesAndNewlines) }

    init(title: String, body: String) {
        self.title = title
        self.body = Self.lines(body)
    }

    static func lines(_ text: String) -> String {
        text.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n")
    }

    func matches(_ other: String) -> Bool {
        canonical.utf8.elementsEqual(TextInput(title:"",body:other).canonical.utf8)
    }

    static func inserting(_ raw: String, in original: String, at selection: NSRange?) -> String? {
        guard !raw.isEmpty else { return nil }
        guard let selection else { return original + lines(raw) }
        // A platform bridge may round a split surrogate down to the preceding index.
        // Accept only exact UTF-16 offsets reached by advancing whole Characters.
        guard selection.location >= 0, selection.length >= 0,
              selection.location <= original.utf16.count,
              selection.length <= original.utf16.count - selection.location else { return nil }
        let end = selection.location + selection.length
        var offset = 0
        var cursor = original.startIndex
        var lower: String.Index?
        while offset <= end {
            if offset == selection.location { lower = cursor }
            if offset == end, let lower {
                return original.replacingCharacters(in:lower..<cursor,with:lines(raw))
            }
            guard cursor < original.endIndex else { break }
            let next = original.index(after:cursor)
            offset += original[cursor..<next].utf16.count
            cursor = next
        }
        return nil
    }

    private static func letter(_ b: UInt8) -> Bool { (65...90).contains(b) || (97...122).contains(b) }

    var words: Int {
        var count = 0
        var inside = false
        var join = false
        for scalar in body.unicodeScalars {
            if scalar.isASCII, Self.letter(UInt8(scalar.value)) {
                if !inside && !join { count += 1 }
                inside = true
                join = false
            } else {
                join = inside && (scalar == "'" || scalar == "’" || scalar == "-")
                inside = false
            }
        }
        return count
    }
}
