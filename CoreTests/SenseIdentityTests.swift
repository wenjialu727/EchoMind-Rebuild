import XCTest
#if SWIFT_PACKAGE
@testable import EchoCore
#else
@testable import EchoMind
#endif

final class SenseIdentityTests: XCTestCase {
    private func add(_ location: String, _ sense: String, to index: inout SenseIndex) throws {
        let parts = location.split(whereSeparator: { "@+".contains($0) })
        let version = try XCTUnwrap(Int(parts[0].dropFirst()))
        let range = TextRange(start: try XCTUnwrap(Int(parts[1])), length: try XCTUnwrap(Int(parts[2])))
        let source = SourcePosition(material: "a", version: version, range: range)
        let identity = try XCTUnwrap(SenseIdentity.dictionary(namespace: "wn", lemma: "bank", key: sense))
        index.attach(source, to: identity)
    }

    func testW04Repeat() throws {
        let row = try fixture("W04")
        let fields = row.input.components(separatedBy: "|")
        var index = SenseIndex()
        for key in fields.dropFirst() { try add(fields[0], key, to: &index) }
        XCTAssertEqual("卡\(index.cardCount)|关联\(index.linkCount)", row.expected)
    }

    func testW05Distinct() throws {
        let row = try fixture("W05")
        var index = SenseIndex()
        for pair in row.input.components(separatedBy: "|") {
            let fields = pair.components(separatedBy: ":")
            try add(fields[0], fields[1], to: &index)
        }
        let river = try XCTUnwrap(SenseIdentity.dictionary(namespace: "wn", lemma: "bank", key: "river"))
        XCTAssertEqual("卡\(index.cardCount)|关联\(index.linkCount)|river出处\(index.sources(for: river).count)", row.expected)
    }

    func testVersionNamespaceAndPersonalIdentity() throws {
        var index = SenseIndex()
        for (material, version) in [("a",1), ("a",2), ("b",1)] {
            let source = SourcePosition(material: material, version: version, range: TextRange(start: 0, length: 4))
            for namespace in ["a","b"] {
                index.attach(source, to: try XCTUnwrap(.dictionary(namespace: namespace, lemma: "bank", key: "river")))
            }
            for id in ["one","two"] { index.attach(source, to: try XCTUnwrap(.personal(id: id))) }
        }
        XCTAssertEqual(index.cardCount, 4)
        XCTAssertEqual(index.linkCount, 12)
        XCTAssertNil(SenseIdentity.dictionary(namespace: "wn", lemma: "bank", key: " "))
        XCTAssertNil(SenseIdentity.personal(id: ""))
    }
}
