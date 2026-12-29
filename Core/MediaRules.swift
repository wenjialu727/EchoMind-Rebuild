import Foundation

struct PageCrop: Sendable {
    let x, y, w, h: Double
    func pixels(_ width: Int, _ height: Int) -> CGRect? {
        guard width > 0, height > 0, [x,y,w,h].allSatisfy(\.isFinite), w > 0, h > 0 else { return nil }
        let left = floor(max(0,x) * Double(width)), top = floor(max(0,y) * Double(height))
        let right = ceil(min(1,x+w) * Double(width)), bottom = ceil(min(1,y+h) * Double(height))
        guard right > left, bottom > top else { return nil }
        return CGRect(x: left,y: top,width: right-left,height: bottom-top)
    }
}

struct ScanDraft {
    private var pending: UUID?
    private(set) var raw = ""
    private(set) var text = ""

    mutating func start() -> UUID {
        let id = UUID()
        pending = id
        return id
    }
    mutating func cancel() { pending = nil }
    mutating func edit(_ value: String) { cancel(); text = value }
    mutating func accept(_ result: String, id: UUID) -> Bool {
        guard id == pending else { return false }
        cancel()
        guard result.utf8.contains(where: { (65...90).contains($0) || (97...122).contains($0) }) else { return false }
        raw = result
        text = result
        return true
    }
}

struct PlaybackClock {
    let duration: Int
    private(set) var position = 0
    private(set) var playing = false
    private(set) var seeking = false
    private var generation = UUID()

    init(duration: Int) { self.duration = max(0,duration) }
    mutating func play() -> UUID {
        generation = UUID()
        if position == duration { position = 0 }
        playing = duration > 0
        seeking = false
        return generation
    }
    mutating func pause() { playing = false; seeking = false }
    mutating func tick(_ ms: Int, id: UUID) {
        guard playing, generation == id else { return }
        position = min(duration,max(0,ms))
        if position == duration { pause() }
    }
    mutating func beginSeek() { pause(); seeking = true }
    mutating func finishSeek(_ ms: Int) {
        guard seeking else { return }
        position = min(duration,max(0,ms))
        seeking = false
    }
}
