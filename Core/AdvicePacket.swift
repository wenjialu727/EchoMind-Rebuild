import Foundation

struct AdvicePacket: Sendable {
    let original: AdviceSnapshot
    let sent: AdviceSnapshot
    let body: Data

    init?(_ input: AdviceSnapshot) {
        func present(_ s: String) -> Bool { s.contains { !$0.isWhitespace } }
        guard UUID(uuidString: input.requestID) != nil, input.source.version > 0,
              input.sentenceStart >= 0, input.source.range.start >= input.sentenceStart,
              input.sentence.count <= 500, present(input.target), !input.candidates.isEmpty,
              Set(input.candidates.map(\.key)).count == input.candidates.count,
              input.candidates.allSatisfy({ present($0.key) && present($0.lemma) && present($0.pos) && present($0.definition) })
        else { return nil }
        let word = TextRange(start: input.source.range.start - input.sentenceStart, length: input.source.range.length)
        guard let slice = word.slice(in: input.sentence), slice.utf8.elementsEqual(input.target.utf8) else { return nil }
        var subset = input
        if input.candidates.count > 20 {
            var groups: [String:[AdviceSnapshot.Candidate]] = [:]
            var order: [String] = []
            for c in input.candidates {
                if groups[c.lemma] == nil { order.append(c.lemma) }
                groups[c.lemma,default: []].append(c)
            }
            subset.candidates = []
            for i in 0..<20 {
                for lemma in order where subset.candidates.count < 20 {
                    if let group = groups[lemma], group.indices.contains(i) { subset.candidates.append(group[i]) }
                }
                if subset.candidates.count == 20 { break }
            }
        }
        while !subset.candidates.isEmpty {
            let choices = subset.candidates.enumerated().map { i,c in
                ["id":"c\(i+1)","lemma":c.lemma,"pos":c.pos,"definition":c.definition]
            }
            let target: [String:Any] = ["text":input.target,"startUTF16":word.start,"lengthUTF16":word.length]
            let object: [String:Any] = ["version":1,"task":"disambiguation","requestId":input.requestID,
                                        "sentence":input.sentence,"target":target,"candidates":choices]
            guard let bytes = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return nil }
            if bytes.count <= 12288 {
                original = input
                sent = subset
                body = bytes
                return
            }
            subset.candidates.removeLast()
        }
        return nil
    }
}

/// Scoped to one open lookup card. Keep request IDs consumed even after a timeout.
struct AdviceGate {
    private var used = Set<UUID>()
    private var active: String?

    mutating func begin(_ input: AdviceSnapshot, approved: Bool) -> AdvicePacket? {
        guard approved, active == nil, let id = UUID(uuidString: input.requestID),
              !used.contains(id), let packet = AdvicePacket(input) else { return nil }
        used.insert(id)
        active = input.requestID
        return packet
    }

    mutating func cancel() { active = nil }

    mutating func finish(_ packet: AdvicePacket, data: Data, current: AdviceSnapshot?) -> AdviceResult {
        guard active == packet.original.requestID else { return .stale }
        cancel()
        guard let current, current == packet.original,
              current.sentence.utf8.elementsEqual(packet.original.sentence.utf8),
              current.target.utf8.elementsEqual(packet.original.target.utf8) else { return .stale }
        return packet.sent.validate(data, current: packet.sent)
    }
}
