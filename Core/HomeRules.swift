import Foundation

/// Explicit routes reset position. Ordinary tab selection leaves the current library state intact.
struct LibraryRoute: Sendable {
    private(set) var filter = "all"
    private(set) var top = UUID()
    mutating func select(_ kind:String) {
        guard ["reading","listening","all"].contains(kind), filter != kind else { return }
        filter = kind
        top = UUID()
    }
    mutating func all() {
        filter = "all"
        top = UUID()
    }
    mutating func showImported(kind:String) {
        if filter != "all", filter != kind { all() }
    }
}

enum RecentSelection {
    static func resolve(_ id:String?,previous:[String],current:[String]) -> String? {
        guard let id, !current.isEmpty else { return current.first }
        if current.contains(id) { return id }
        let index = previous.firstIndex(of:id) ?? 0
        return current[min(index,current.count-1)]
    }
}

enum HomePosition {
    static func reading(_ text:String,anchor:Int?) -> Int? {
        // An unopened or single-screen page has no observed scroll beyond its start.
        guard let anchor, anchor > 0 else { return nil }
        return ReadingMeter.percent(text,anchor:anchor)
    }
    static func time(_ ms:Int) -> String {
        String(format:"%02d:%02d",ms/60000,ms/1000%60)
    }
    static func playback(_ ms:Int?,duration:Int?) -> (title:String,fraction:Double)? {
        guard let ms, let duration, duration > 0, (0...duration).contains(ms) else { return nil }
        return ("\(time(ms)) / \(time(duration))",Double(ms)/Double(duration))
    }
}
