import XCTest
#if SWIFT_PACKAGE
@testable import EchoCore
#else
@testable import EchoMind
#endif

final class VoiceTimelineTests: XCTestCase {
    func testRepeatAndCorrectionUseExactOffsets() throws {
        var rows = [VoiceLine("We sat on the bank.",100,1600),VoiceLine("At the bank.",2000,3000)]
        rows[0].text = "🛶 We sat on the bank."
        let map = try VoiceTimeline(rows,duration:3100)
        XCTAssertEqual(map.body,"🛶 We sat on the bank.\n\nAt the bank.")
        let first = TextRange(start:("🛶 We sat on the ").utf16.count,length:4)
        let second = TextRange(start:rows[0].text.utf16.count+9,length:4)
        XCTAssertEqual(first.slice(in:map.body),"bank")
        XCTAssertEqual(second.slice(in:map.body),"bank")
        XCTAssertEqual(map.line(for:first)?.start,100)
        XCTAssertEqual(map.line(for:second)?.start,2000)
        XCTAssertNil(map.line(for:TextRange(start:first.start,length:12)))
        XCTAssertNil(map.line(for:TextRange(start:1,length:1)))
        XCTAssertNil(map.line(for:TextRange(start:Int.max,length:1)))
    }
    func testSeekSilenceBoundaries() throws {
        let timeline = try VoiceTimeline([.init("one",100,500),.init("two",900,1100)],duration:1200)
        XCTAssertNil(timeline.active(99))
        XCTAssertEqual(timeline.active(100)?.slice(in:timeline.body),"one")
        XCTAssertNil(timeline.active(500))
        XCTAssertEqual(timeline.active(900)?.slice(in:timeline.body),"two")
        XCTAssertNil(timeline.active(1100))
    }
    func testRejectInvalidAndEmptyLines() {
        for row in [VoiceLine("",0,200),.init("42",0,150),.init("a",-1,500),.init("a",400,300),.init("word",1,1201)] {
            XCTAssertThrowsError(try VoiceTimeline([row],duration:1200))
        }
        XCTAssertThrowsError(try VoiceTimeline([],duration:100))
        XCTAssertThrowsError(try VoiceTimeline([.init("a",0,500),.init("b",450,700)],duration:800))
        XCTAssertThrowsError(try VoiceTimeline([.init("ok",0,100)],duration:60001))
    }
    func testSpeechSegmentsSplitAtPauseAndPunctuation() throws {
        let map = try VoiceTimeline.recognized([.init("A",100,200),.init("bank.",220,500),.init("More",510,800),.init("cash",1700,2100)],duration:2200)
        XCTAssertEqual(map.body,"A bank.\n\nMore\n\ncash")
        XCTAssertEqual(map.lines.map(\.start),[100,510,1700])
        XCTAssertEqual(map.lines.map(\.end),[500,800,2100])
    }
    func testManualSplitPreservesTime() throws {
        let v = VoiceLine("A bank",0,2200)
        XCTAssertNil(v.split(at:0))
        XCTAssertNil(v.split(at:2200))
        let pair = try XCTUnwrap(v.split(at:900))
        XCTAssertEqual(pair[0],VoiceLine("A bank",0,900))
        XCTAssertEqual(pair[1],VoiceLine("",900,2200))
    }
}
