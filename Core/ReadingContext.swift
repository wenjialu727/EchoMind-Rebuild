import Foundation

enum LookupGuard {
    static func accepts(start:TextRange?, end:TextRange?, moved:Bool) -> Bool {
        !moved && start != nil && start == end
    }
    static func meaning(_ raw:String) -> String? {
        let trimmed = raw.trimmingCharacters(in:.whitespacesAndNewlines)
        return (1...200).contains(trimmed.count) ? trimmed : nil
    }
    static func protect(_ value:String) -> Bool { value.contains { !$0.isWhitespace } }
}

enum ReadingMeter {
    static func percent(_ text:String, anchor:Int) -> Int? {
        guard anchor >= 0, anchor < text.utf16.count else { return nil }
        var before = 0, total = 0, offset = 0, found = false
        for character in text {
            if offset == anchor { found = true; before = total }
            if !character.isWhitespace { total += 1 }
            offset += character.utf16.count
        }
        return found && total > 0 ? before * 100 / total : nil
    }
}

struct ReadingContext: Sendable {
    let position: SourcePosition
    let start: Int
    let sentence, surface: String
    var relative: TextRange {
        TextRange(start:position.range.start-start,length:position.range.length)
    }
    func verifies(_ index: ReadingIndex) -> Bool {
        guard index.material == position.material, index.version == position.version,
              index.hit(position.range.start) == position.range,
              let source = TextRange(start:start,length:sentence.utf16.count).slice(in:index.text),
              source.utf8.elementsEqual(sentence.utf8),
              let selected = relative.slice(in:source) else { return false }
        return selected.utf8.elementsEqual(surface.utf8)
    }
}

extension ReadingIndex {
    // Boundaries in original UTF-16 coordinates; never search the body for a repeated word.
    private static let delimiter = try? NSRegularExpression(pattern:
        #"(?:(?:\r?\n)[ \t]*){2,}|(?:[.!?…]+[”’"'»)\]]*(?=\s|$)|[。！？]+[”’」』）】]*)"#)
    func context(_ word:TextRange) -> ReadingContext? {
        guard hit(word.start) == word, let surface = word.slice(in:text),
              let delimiter = Self.delimiter else { return nil }
        let raw = text as NSString
        var start = 0, end = raw.length
        for candidate in delimiter.matches(in:text,range:NSRange(location:0,length:raw.length)) {
            let r = candidate.range
            if raw.character(at:r.location) == 46 && r.length == 1 {
                let lower = max(0,r.location-8)
                let prefix = raw.substring(with:NSRange(location:lower,length:r.location-lower)).lowercased()
                if prefix.range(of:#"\b(mr|mrs|ms|dr|prof|sr|jr|st|e\.g|i\.e)$"#,options:.regularExpression) != nil {
                    continue
                }
                if prefix.range(of:#"(?:[a-z]\.)+[a-z]$"#,options:.regularExpression) != nil {
                    let suffix = raw.substring(with:NSRange(location:NSMaxRange(r),length:min(20,raw.length-NSMaxRange(r))))
                    if suffix.first(where:{ !$0.isWhitespace })?.isUppercase != true { continue }
                }
            }
            if NSMaxRange(r) <= word.start { start = NSMaxRange(r) }
            else { end = NSMaxRange(r); break }
        }
        let untrimmed = raw.substring(with:NSRange(location:start,length:end-start))
        let sentence = untrimmed.trimmingCharacters(in:.whitespacesAndNewlines)
        start += untrimmed.prefix(while:{ $0.isWhitespace }).utf16.count
        let result = ReadingContext(position:SourcePosition(material:material,version:version,range:word),
                                    start:start,sentence:sentence,surface:surface)
        return result.verifies(self) ? result : nil
    }
}
