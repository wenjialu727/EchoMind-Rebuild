import Foundation

struct VoiceLine: Codable, Equatable, Sendable {
    var text: String
    let start, end: Int
    init(_ text:String,_ start:Int,_ end:Int) {
        self.text = text
        self.start = start
        self.end = end
    }
    func split(at ms:Int) -> [Self]? {
        guard ms > start, ms < end else { return nil }
        return [.init(text,start,ms),.init("",ms,end)]
    }
}

/// Source of truth for playback and saved occurrences. No lookup by spelling.
struct VoiceTimeline: Sendable {
    enum Failure: Error { case invalid }
    static let maxMS = 60_000
    static let maxBytes = 20 * 1024 * 1024
    let lines: [VoiceLine]
    let body: String
    let duration: Int
    private let ranges: [TextRange]

    init(_ rows:[VoiceLine],duration:Int) throws {
        guard (1...Self.maxMS).contains(duration), (1...256).contains(rows.count) else { throw Failure.invalid }
        var text = "", spans = [TextRange](), clean = [VoiceLine]()
        var edge = 0
        for row in rows {
            let s = row.text.trimmingCharacters(in:.whitespacesAndNewlines)
            guard row.start >= edge, row.start < row.end, row.end <= duration,
                  s.utf8.contains(where:{ (65...90).contains($0) || (97...122).contains($0) }),
                  s.rangeOfCharacter(from:.newlines) == nil else { throw Failure.invalid }
            if !text.isEmpty { text += "\n\n" }
            spans.append(TextRange(start:text.utf16.count,length:s.utf16.count))
            clean.append(VoiceLine(s,row.start,row.end))
            text += s
            edge = row.end
        }
        guard TextInput(title:"",body:text).issue == nil else { throw Failure.invalid }
        body = text
        lines = clean
        self.duration = duration
        ranges = spans
    }
    func active(_ ms:Int) -> TextRange? {
        lines.firstIndex { ms >= $0.start && ms < $0.end }.map { ranges[$0] }
    }
    func line(for word:TextRange) -> VoiceLine? {
        ranges.firstIndex { word.relative(to:$0,in:body) != nil }.map { lines[$0] }
    }

    /// Keep real speech boundaries. Normalize sub-frame overlap, never guess missing times.
    static func recognized(_ tokens:[VoiceLine],duration:Int) throws -> Self {
        guard (1...maxMS).contains(duration) else { throw Failure.invalid }
        var result:[VoiceLine] = []
        for token in tokens {
            let s = token.text.trimmingCharacters(in:.whitespacesAndNewlines)
            guard token.start >= 0,token.start < duration,token.end > token.start,
                  token.end <= duration + 150, !s.isEmpty else { throw Failure.invalid }
            let end = min(token.end,duration)
            if let prev = result.last {
                guard token.start >= prev.start, end > prev.end else { throw Failure.invalid }
                if token.start-prev.end < 650 && !".!?".contains(prev.text.last ?? " ") {
                    result[result.count-1] = VoiceLine(prev.text+" "+s,prev.start,end)
                    continue
                }
            }
            result.append(VoiceLine(s,max(token.start,result.last?.end ?? 0),end))
        }
        return try Self(result,duration:duration)
    }
}
