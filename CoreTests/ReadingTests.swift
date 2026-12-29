import XCTest
#if SWIFT_PACKAGE
@testable import EchoCore
#else
@testable import EchoMind
#endif

final class ReadingTests: XCTestCase {
    func testLongArticleAndHistoricalMarks() throws {
        let text = String(repeating: "中", count: 50000 - 25) + "😀 bank bank.\n😀 bank bank."
        XCTAssertEqual(text.count, 50000)
        let reading = ReadingIndex(text: text, material: "m", version: 2)
        let final = try XCTUnwrap(reading.words.last)
        XCTAssertEqual(reading.step(from: nil, forward: false), final)
        XCTAssertNil(reading.step(from: final, forward: true))
        let before = try XCTUnwrap(reading.step(from: final, forward: false))
        XCTAssertEqual(before.start + 5, final.start)
        XCTAssertEqual(reading.step(from: before, forward: true), final)
        XCTAssertNil(reading.step(from: TextRange(start: 0, length: 4), forward: true))
        let startTime = ContinuousClock.now
        let document = ReadingIndex(text: text, material: "m", version: 2)
        XCTAssertLessThan(startTime.duration(to: .now), .seconds(2))
        let start = text.utf16.count - 5
        let token = try XCTUnwrap(document.hit(start + 1))
        XCTAssertEqual(token.start, start)
        XCTAssertEqual(token.slice(in: text), "bank")
        let good = SourcePosition(material: "m", version: 2, range: token)
        let old = SourcePosition(material: "m", version: 1, range: token)
        XCTAssertEqual(document.highlights([good:"bank",old:"bank"]), [token])
        XCTAssertEqual(document.highlights([good:"Bank"]), [])
        XCTAssertEqual(document.highlights([old:"bank"]), [])
        XCTAssertNil(document.hit(start + 4))
        XCTAssertNil(document.hit(Int.max))
    }

    func testEnglishBoundaries() throws {
        for word in ["I’m","well-known","re‑read","B2B","café","don't","e\u{301}lan","U.S."] {
            let text = "（" + word + "）"
            let index = ReadingIndex(text: text, material: "a", version: 1)
            for i in 1...word.utf16.count {
                if (text as NSString).character(at: i) == 46 {
                    XCTAssertNil(index.hit(i))
                } else {
                    XCTAssertEqual(index.hit(i)?.slice(in: text), word)
                }
            }
        }
        for input in ["中文", "123", "😎", "https://example.org/a", "hi@example.org"] {
            let doc = ReadingIndex(text: input, material: "a", version: 1)
            XCTAssertTrue(doc.words.isEmpty, input)
        }
        let text = "students’ go—up / well-\nknown 王bank"
        XCTAssertEqual(ReadingIndex(text: text, material: "a", version: 1).words.compactMap { $0.slice(in: text) },
                       ["students","go","up","well","known","bank"])
    }

    func testLookupForms() {
        XCTAssertEqual(LookupForms.normalized("DON’T"), "don't")
        XCTAssertEqual(LookupForms.normalized("Ice Cream"), "ice_cream")
        XCTAssertEqual(LookupForms.normalized("Café"), "café")
        XCTAssertNil(LookupForms.normalized("some\nword"))
        XCTAssertTrue(LookupForms.bases("cities", pos: "n").contains("city"))
        XCTAssertTrue(LookupForms.bases("walked", pos: "v").contains("walk"))
        XCTAssertFalse(LookupForms.bases("walked", pos: "n").contains("walk"))
    }
}
