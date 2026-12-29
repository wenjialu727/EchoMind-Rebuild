import XCTest
#if SWIFT_PACKAGE
@testable import EchoCore
#else
@testable import EchoMind
#endif

final class ContextTests: XCTestCase {
    func testRepeatedContext() throws {
        let sentence = "😀 The bank near the bank."
        let body = sentence + "\n\n" + sentence
        let index = ReadingIndex(text: body, material: "m", version: 4)
        let word = try XCTUnwrap(index.words.last)
        let match = try XCTUnwrap(index.context(word))
        XCTAssertEqual(match.sentence, sentence)
        XCTAssertEqual(match.start, sentence.utf16.count + 2)
        XCTAssertEqual(match.surface,"bank")
        XCTAssertEqual(match.relative.start,sentence.utf16.count - 5)
        XCTAssertNil(index.context(TextRange(start: word.start,length: 3)))
        XCTAssertTrue(match.verifies(index))
        XCTAssertFalse(match.verifies(ReadingIndex(text:body,material:"m",version:5)))
        XCTAssertFalse(match.verifies(ReadingIndex(text:body.replacingOccurrences(of:"near",with:"past"),material:"m",version:4)))
    }

    func testSentenceProtection() throws {
        for (sentence,target) in [
            ("Mr. Brown paid 3.14 dollars.","Brown"),
            ("Visit example.org for help!","help"),
            ("“A U.S. bank?”","bank"),
            ("This is\na single line.","single"),
            ("Here is the last fragment","last")
        ] {
            let index = ReadingIndex(text:"Before.  "+sentence+"\n\nAfter!", material:"t",version:1)
            let word = try XCTUnwrap(index.words.first { $0.slice(in:index.text) == target })
            XCTAssertEqual(index.context(word)?.sentence,sentence)
        }
    }

    func testReadingOffsets() {
        let text = "😀  a\n b c"
        XCTAssertEqual(ReadingMeter.percent(text,anchor:0),0)
        XCTAssertNil(ReadingMeter.percent(text,anchor:1))
        XCTAssertEqual(ReadingMeter.percent(text,anchor:4),25)
        XCTAssertEqual(ReadingMeter.percent(text,anchor:7),50)
        XCTAssertNil(ReadingMeter.percent(text,anchor:Int.max))
        XCTAssertNil(ReadingMeter.percent("   ",anchor:0))
        XCTAssertNil(ReadingMeter.percent("e\u{301} hi",anchor:1))
    }

    func testLookupGuard() {
        let word = TextRange(start:1,length:3)
        XCTAssertTrue(LookupGuard.accepts(start:word,end:word,moved:false))
        XCTAssertFalse(LookupGuard.accepts(start:word,end:word,moved:true))
        XCTAssertFalse(LookupGuard.accepts(start:word,end:nil,moved:false))
        XCTAssertFalse(LookupGuard.accepts(start:nil,end:nil,moved:false))
        XCTAssertNil(LookupGuard.meaning("  "))
        XCTAssertEqual(LookupGuard.meaning(" 河岸 "),"河岸")
        XCTAssertNil(LookupGuard.meaning(String(repeating:"a",count:201)))
        XCTAssertTrue(LookupGuard.protect("未完成"))
        XCTAssertFalse(LookupGuard.protect("  "))
    }
}
