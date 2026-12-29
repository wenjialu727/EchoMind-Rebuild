import Foundation

struct PhotoRegion: Codable, Equatable, Sendable {
    var version = 1
    var x = 0.0, y = 0.0, w = 1.0, h = 1.0
    var turns = 0

    var crop: PageCrop { PageCrop(x:x,y:y,w:w,h:h) }
    private enum Invalid: Error { case format }
    private func validate() throws {
        guard version == 1, (0...3).contains(turns), x >= 0, y >= 0, w > 0, h > 0,
              x+w <= 1, y+h <= 1 else { throw Invalid.format }
    }
    func encoded() throws -> String {
        try validate()
        return String(decoding:try JSONEncoder().encode(self),as:UTF8.self)
    }
    static func decode(_ value:String?) throws -> Self {
        guard let value else { return Self() }
        let region = try JSONDecoder().decode(Self.self,from:Data(value.utf8))
        try region.validate()
        return region
    }
}

struct PhotoScanToken: Equatable, Sendable {
    private let request = UUID()
    let draft: String
    let revision: Int
    let asset: String
    let region: PhotoRegion

    func matches(_ active:Self?,draft:String,revision:Int,asset:String,region:PhotoRegion) -> Bool {
        self == active && self.draft == draft && self.revision == revision &&
            self.asset == asset && self.region == region
    }
}

enum MaterialRules {
    /// Only a unique exact sentence with the original boundaries may move a reading anchor.
    static func relocate(_ old:String,anchor:Int,to new:String) -> Int? {
        guard ReadingMeter.percent(old,anchor:anchor) != nil else { return nil }
        let index = ReadingIndex(text:old,material:"",version:1)
        let match = index.words.first { $0.start+$0.length > anchor } ?? index.words.last
        guard let match, let context = index.context(match),
              anchor >= context.start, anchor-context.start < context.sentence.utf16.count else { return nil }
        let target = new as NSString
        let hit = target.range(of:context.sentence,options:.literal)
        guard hit.location != NSNotFound else { return nil }
        let next = hit.location+1
        guard target.range(of:context.sentence,options:.literal,
                           range:NSRange(location:next,length:target.length-next)).location == NSNotFound else { return nil }
        let updated = ReadingIndex(text:new,material:"",version:2)
        guard let word = updated.hit(hit.location+match.start-context.start), let verified = updated.context(word),
              verified.start == hit.location, verified.sentence.utf8.elementsEqual(context.sentence.utf8) else { return nil }
        return hit.location+anchor-context.start
    }
}
