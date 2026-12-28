import XCTest
#if SWIFT_PACKAGE
@testable import EchoCore
#else
@testable import EchoMind
#endif

final class TextRangeTests: XCTestCase {
    func testW01RepeatedSentence() throws {
        let row = try fixture("W01")
        let word = TextRange(start: 22, length: 4)
        let sentence = TextRange(start: 14, length: 13)
        let relative = try XCTUnwrap(word.relative(to: sentence, in: row.input))
        XCTAssertEqual(relative.slice(in: "😀 bank bank."), "bank")
        XCTAssertEqual(word.slice(in: row.input), "bank")
        XCTAssertEqual("UTF16总长\(row.input.utf16.count)|句首\(sentence.start)|词首\(word.start)|词长\(word.length)|句内\(relative.start)", row.expected)
        XCTAssertNil(word.relative(to: TextRange(start: 0, length: 13), in: row.input))
    }

    private func invalid(_ id: String) throws {
        let parts = try fixture(id).input.components(separatedBy: "|")
        let values = try parts.dropFirst().map { try XCTUnwrap(Int($0.split(separator: "=").last ?? "")) }
        XCTAssertEqual(values.count, 2)
        guard values.count == 2 else { return }
        XCTAssertNil(TextRange(start: values[0], length: values[1]).slice(in: parts[0]))
    }

    func testW02Surrogate() throws { try invalid("W02") }
    func testW03Bounds() throws { try invalid("W03") }

    func testClusterAndOverflow() {
        for text in ["e\u{301}", "👩‍💻", "\r\n"] {
            XCTAssertNil(TextRange(start: 0, length: 1).slice(in: text))
            XCTAssertEqual(TextRange(start: 0, length: text.utf16.count).slice(in: text), text)
        }
        for pair in [(-1,1), (0,0), (Int.max,1), (1,Int.max), (0,-1)] {
            XCTAssertNil(TextRange(start: pair.0, length: pair.1).slice(in: "abc"))
        }
    }
}
