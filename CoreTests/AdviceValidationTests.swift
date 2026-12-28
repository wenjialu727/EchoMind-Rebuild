import XCTest
#if SWIFT_PACKAGE
@testable import EchoCore
#else
@testable import EchoMind
#endif

final class AdviceValidationTests: XCTestCase {
    private let request = AdviceSnapshot(
        requestID: "d21946c7-0c4b-418b-9923-962e77aa31bc",
        source: SourcePosition(material: "demo", version: 1, range: TextRange(start: 14, length: 4)),
        sentence: "We sat on the bank of the river.", sentenceStart: 0, target: "bank",
        candidates: [
            .init(key: "finance", lemma: "bank", pos: "n", definition: "A financial institution that takes deposits."),
            .init(key: "river", lemma: "bank", pos: "n", definition: "The land along the edge of a river.")
        ],
        opening: 1, manualRevision: 0, consentRevision: 1
    )

    private func body(_ id: String = "c2", _ clue: String = "river") -> String {
        #"{"version":1,"requestId":"\#(request.requestID)","status":"match","candidateId":"\#(id)","evidence":"\#(clue)"}"#
    }

    private func response(_ id: String) throws -> AdviceResult {
        let fields = try fixture(id).input.components(separatedBy: "|")
        return request.validate(Data(body(fields[1], fields[2]).utf8), current: request)
    }

    func testW13RecommendationOnly() throws {
        XCTAssertEqual(try response("W13"), .recommend(key: "river", evidence: "river"))
    }

    func testW14OutsideSet() throws {
        XCTAssertEqual(try response("W14"), .invalid)
    }

    func testW15RepeatedClue() throws {
        XCTAssertEqual(try response("W15"), .invalid)
    }

    func testW16Revocation() throws {
        let row = try fixture("W16")
        var newer = request
        newer.consentRevision = try XCTUnwrap(Int(row.input.components(separatedBy: "|")[2].suffix(1)))
        let bytes = Data(body().utf8)
        XCTAssertEqual(request.validate(bytes, current: nil), .stale)
        XCTAssertEqual(request.validate(bytes, current: newer), .stale)
        newer = request
        newer.manualRevision += 1
        XCTAssertEqual(request.validate(bytes, current: newer), .stale)
        newer = request
        newer.candidates.reverse()
        XCTAssertEqual(request.validate(bytes, current: newer), .stale)
    }

    func testStrictEnvelopeAndEvidence() {
        let suffix = String(body().dropLast())
        for bad in [
            body("c2","bank of"), body("c2","ocean"), body("c2"," "), body("c02"),
            suffix + #","score":1}"#, suffix + #","evid\u0065nce":"river"}"#,
            body().replacingOccurrences(of: "match", with: "uncertain"),
            body().replacingOccurrences(of: request.requestID, with: "wrong"),
            body().replacingOccurrences(of: ":1,", with: ":true,"),
            body().replacingOccurrences(of: ":1,", with: ":1.0,"),
            body() + "{}", suffix + ",}", body() + String(repeating: " ", count: 4096)
        ] {
            XCTAssertEqual(request.validate(Data(bad.utf8), current: request), .invalid, bad)
        }
        for status in ["uncertain","no_match"] {
            let json = #"{"version":1, "requestId":"\#(request.requestID)", "status":"\#(status)"}"#
            XCTAssertEqual(request.validate(Data(json.utf8), current: request),
                           status == "uncertain" ? .uncertain : .noMatch)
        }
    }

    func testLiteralCluesAndOverlaps() {
        var sample = request
        for (tail, clue) in [("aaa", "aa"), ("bank", "bank"), ("e\u{301}", "e"), ("é", "e\u{301}")] {
            sample.sentence = "We sat on the bank " + tail
            XCTAssertEqual(sample.validate(Data(body("c2", clue).utf8), current: sample), .invalid)
        }
        sample.sentence = "We sat on the bank 😀"
        XCTAssertEqual(sample.validate(Data(body("c2", "😀").utf8), current: sample),
                       .recommend(key: "river", evidence: "😀"))
    }
}
