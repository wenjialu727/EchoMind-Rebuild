/// Construct after verifying the immutable version and exact source slice.
struct SourcePosition: Hashable, Sendable {
    let material: String
    let version: Int
    let range: TextRange
}

struct SenseIdentity: Hashable, Sendable {
    private enum Kind: Hashable, Sendable {
        case dictionary(namespace: String, lemma: String, key: String)
        case personal(String)
    }
    private let kind: Kind

    // The dictionary adapter supplies its canonical lemma, never the surface form.
    static func dictionary(namespace: String, lemma: String, key: String) -> Self? {
        guard [namespace, lemma, key].allSatisfy({ $0.contains { !$0.isWhitespace } })
        else { return nil }
        return Self(kind: .dictionary(namespace: namespace, lemma: lemma, key: key))
    }

    static func personal(id: String) -> Self? {
        guard id.contains(where: { !$0.isWhitespace }) else { return nil }
        return Self(kind: .personal(id))
    }
}

/// Pure projection of confirmed links. It never moves another card's association.
struct SenseIndex: Sendable {
    private var links: [SenseIdentity: Set<SourcePosition>] = [:]
    var cardCount: Int { links.count }
    private(set) var linkCount = 0

    func sources(for identity: SenseIdentity) -> Set<SourcePosition> {
        links[identity] ?? []
    }

    @discardableResult
    mutating func attach(_ source: SourcePosition, to identity: SenseIdentity) -> Bool {
        guard source.version > 0, !source.material.isEmpty, source.range.start >= 0,
              source.range.length > 0, source.range.length <= Int.max - source.range.start,
              links[identity, default: []].insert(source).inserted else { return false }
        linkCount += 1
        return true
    }
}
