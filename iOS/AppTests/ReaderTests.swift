import XCTest
import UIKit
@testable import EchoMind

final class ReaderTests: XCTestCase {
    @MainActor
    func testLongTextReflow() throws {
        let text = String(repeating: "abcd ", count: 9995) + "😀 bank bank.\n😀 bank bank."
        XCTAssertEqual(text.count, 50000)
        let range = TextRange(start: text.utf16.count - 5, length: 4)
        let location = SourcePosition(material: "m", version: 2, range: range)
        let index = ReadingIndex(text: text, material: "m", version: 2)
        let view = ReaderTextView(readerFrame: CGRect(x: 0,y: 0,width: 390,height: 540))
        for width in [390, 320] {
            view.frame.size.width = CGFloat(width)
            view.apply(index: index, saved: [location:"bank"], selected: range, size: width == 390 ? 18 : 30)
            view.layoutIfNeeded()
            let box = try XCTUnwrap(view.box(for: range))
            XCTAssertEqual(view.word(at: CGPoint(x: box.midX, y: box.midY)), range)
            var tapped: TextRange?
            view.choose = { tapped = $0 }
            XCTAssertTrue(view.moveWord(forward: false))
            XCTAssertEqual(tapped?.start, range.start - 5)
            XCTAssertFalse(view.moveWord(forward: true))
            XCTAssertEqual(tapped?.start, range.start - 5)
            XCTAssertNil(view.word(at: CGPoint(x: 2, y: box.midY)))
            XCTAssertNotNil(view.textStorage.attribute(.underlineStyle, at: range.start, effectiveRange: nil))
            XCTAssertNil(view.textStorage.attribute(.underlineStyle, at: range.start - 5, effectiveRange: nil))
            let before = view.contentOffset.y
            view.avoid(range,height:260)
            XCTAssertGreaterThan(view.contentOffset.y,before)
            XCTAssertEqual(view.anchor,0)
            view.avoid(nil,height:0)
            XCTAssertEqual(view.contentOffset.y,before,accuracy:1)
            XCTAssertNotNil(view.textStorage.attribute(.backgroundColor, at: range.start, effectiveRange: nil))
        }
        let other = ReadingIndex(text: text, material: "m", version: 3)
        view.apply(index: other, saved: [location:"bank"], selected: nil, size: 20)
        XCTAssertNil(view.textStorage.attribute(.underlineStyle, at: range.start, effectiveRange: nil))
    }
}
