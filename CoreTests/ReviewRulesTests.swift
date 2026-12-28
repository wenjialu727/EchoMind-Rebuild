import XCTest
#if SWIFT_PACKAGE
@testable import EchoCore
#else
@testable import EchoMind
#endif

final class ReviewRulesTests: XCTestCase {
    private func date(_ day: String = "2027-01-01") throws -> StudyDay {
        let instant = try XCTUnwrap(ISO8601DateFormatter().date(from: day + "T00:00:00Z"))
        return StudyDay(instant, zone: try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai")))
    }

    func testW06DueFirst() throws {
        let day = try date()
        var state = ReviewState(day: day)
        for n in (1...6).reversed() { state.cards["n\(n)"] = ReviewCard(order: n) }
        state.cards["old"] = ReviewCard(order: 9, last: try date("2026-12-31"), due: day, rotation: 1)
        let queue = state.queue
        XCTAssertEqual(queue, ["old","n1","n2","n3","n4","n5"])
        let due = queue.prefix(while: { $0 == "old" }).count
        XCTAssertEqual("先到期\(due)|再新\(queue.count-due)|剩新\(state.cards.count-queue.count)", try fixture("W06").expected)
    }

    func testW07LastSlot() throws {
        let day = try date()
        var state = ReviewState(day: day, totals: ReviewTotals(completed: 4, used: 4))
        state.cards = ["A": ReviewCard(order: 0), "B": ReviewCard(order: 1)]
        XCTAssertEqual(state.answer("q1", card: "A", on: day, correct: false), .applied)
        let before = state
        let decision = state.answer("q2", card: "B", on: day, correct: true)
        XCTAssertEqual("已用\(state.totals.used)|\(decision == .blocked ? "拒绝" : "接受")B", try fixture("W07").expected)
        XCTAssertEqual(state, before)
    }

    func testW08Correction() throws {
        let day = try date()
        var state = ReviewState(day: day)
        state.cards = ["river": ReviewCard(order: 1), "finance": ReviewCard(order: 2)]
        XCTAssertEqual(state.answer("q1", card: "river", on: day, correct: false), .applied)
        let original = state.cards["river"]
        XCTAssertEqual(state.correct("q1", on: day, success: true), .applied)
        XCTAssertEqual(state.correct("q1", on: day, success: false), .replay)
        XCTAssertEqual(state.cards["river"], original)
        XCTAssertEqual(original?.level, 0)
        XCTAssertEqual(original?.due, try date("2027-01-02"))
        XCTAssertEqual(state.answer("q2", card: "finance", on: day, correct: true), .applied)
        XCTAssertEqual(state.correct("q2", on: day, success: true), .blocked)
        let t = state.totals
        XCTAssertEqual("完成\(t.completed)|首答正确\(t.right)|订正成功\(t.fixed)|已用\(t.used)|可新学\(state.queue.count)", try fixture("W08").expected)
    }

    func testW09Duplicate() throws {
        let day = try date()
        var state = ReviewState(day: day)
        state.cards["a"] = ReviewCard(order: 0)
        XCTAssertEqual(state.answer("q", card: "a", on: day, correct: true), .applied)
        let committed = state
        XCTAssertEqual(state.answer("q", card: "a", on: day, correct: false), .replay)
        XCTAssertEqual(state.answer("other", card: "a", on: day, correct: true), .blocked)
        XCTAssertEqual(state, committed)
        let a = try XCTUnwrap(state.cards["a"])
        let timing = a.due == (try date("2027-01-02")) ? "次日到期" : "错误"
        XCTAssertEqual("等级\(a.level)|\(timing)|已用\(state.totals.used)|轮换\(a.rotation)", try fixture("W09").expected)
    }

    func testW10Midnight() throws {
        let fields = try fixture("W10").input.components(separatedBy: "|")
        let zone = try XCTUnwrap(TimeZone(identifier: fields[0]))
        let days = try fields.dropFirst().map {
            StudyDay(try XCTUnwrap(ISO8601DateFormatter().date(from: $0 + "+08:00")), zone: zone)
        }
        XCTAssertNotEqual(days[0], days[1])
        var state = ReviewState(day: days[0])
        state.cards["a"] = ReviewCard(order: 0)
        let before = state
        XCTAssertEqual(state.resume("q", on: days[1]), .expired)
        XCTAssertEqual(state.answer("q", card: "a", on: days[1], correct: true), .blocked)
        XCTAssertEqual(state, before)
    }

    func testW11YesterdayFeedback() throws {
        let row = try fixture("W11")
        let dates = row.input.components(separatedBy: "|").dropFirst().map { String($0.prefix(10)) }
        let old = try date(dates[0]), now = try date(dates[1])
        var state = ReviewState(day: old)
        state.cards["a"] = ReviewCard(order: 0)
        XCTAssertEqual(state.answer("q", card: "a", on: old, correct: false), .applied)
        let before = state
        XCTAssertEqual(state.resume("q", on: now), .readOnly)
        XCTAssertEqual(state.correct("q", on: now, success: true), .blocked)
        XCTAssertEqual(state.answer("q", card: "a", on: now, correct: true), .replay)
        XCTAssertEqual(state, before)
        XCTAssertEqual(ReviewState(day: now).totals.used, 0)
    }

    func testW12Ceiling() throws {
        let row = try fixture("W12")
        let day = try date(String(row.input.prefix(10)))
        var state = ReviewState(day: day)
        state.cards["a"] = ReviewCard(order: 0, level: 5, last: try date("2026-12-02"), due: day, rotation: 5)
        XCTAssertEqual(state.answer("q", card: "a", on: day, correct: true), .applied)
        XCTAssertEqual(state.cards["a"]?.due, try date(String(row.expected.split(separator: "|")[1].prefix(10))))
        XCTAssertEqual(state.cards["a"]?.level, 5)
        XCTAssertEqual(state.totals.used, 0)
    }

    func testInvalidRotationDoesNotEnterQueue() throws {
        let day = try date()
        var state = ReviewState(day: day)
        state.cards["old"] = ReviewCard(order: 1, last: try date("2026-12-20"), due: day, rotation: 0)
        state.cards["new"] = ReviewCard(order: 2, rotation: 1)
        XCTAssertTrue(state.queue.isEmpty)
        XCTAssertEqual(state.answer("q", card: "old", on: day, correct: true), .blocked)
    }

    func testUnsuccessfulCorrectionAndSelfRating() throws {
        let day = try date()
        var state = ReviewState(day: day)
        state.cards["a"] = ReviewCard(order: 1)
        XCTAssertEqual(state.answer("q", card: "a", on: day, correct: false, mode: .hiddenRecall), .blocked)
        XCTAssertEqual(state.answer("q", card: "a", on: day, correct: false, mode: .revealedRecall), .applied)
        XCTAssertEqual(state.correct("q", on: day, success: false), .applied)
        XCTAssertEqual(state.correct("q", on: day, success: true), .replay)
        XCTAssertEqual(state.totals.corrected, 1)
        XCTAssertEqual(state.totals.fixed, 0)
        XCTAssertEqual(state.totals.selfRated, 1)
        XCTAssertEqual(state.totals.used, 1)
    }

    func testRestoredInvalidatedQuestion() throws {
        let day = try date()
        var state = ReviewState(day: day, totals: ReviewTotals(completed: 1, used: 1),
                                attempts: ["q": .init(card: "a", correct: false, invalidated: true)])
        state.cards["a"] = ReviewCard(order: 0, last: day, due: try date("2027-01-02"), rotation: 1)
        XCTAssertEqual(state.correct("q", on: day, success: true), .blocked)
        XCTAssertEqual(state.resume("q", on: day), .readOnly)
    }

    func testDSTCivilDay() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let iso = ISO8601DateFormatter()
        let a = StudyDay(try XCTUnwrap(iso.date(from: "2027-03-14T05:00:00Z")), zone: zone)
        let b = StudyDay(try XCTUnwrap(iso.date(from: "2027-03-15T04:00:00Z")), zone: zone)
        XCTAssertEqual(a.adding(days: 1), b)
    }

    func testAllIntervalsAndClockRollback() throws {
        let day = try date()
        for (level, next) in ["02","04","08","15","31"].enumerated() {
            var state = ReviewState(day: day, totals: ReviewTotals(completed: 5, used: 5))
            state.cards["a"] = ReviewCard(order: 0, level: level, last: try date("2026-12-01"), due: day, rotation: 6)
            XCTAssertEqual(state.answer("q", card: "a", on: day, correct: true), .applied)
            XCTAssertEqual(state.cards["a"]?.due, try date("2027-01-" + next))
            XCTAssertEqual(state.totals.used, 5)
        }
        var state = ReviewState(day: day)
        state.cards["a"] = ReviewCard(order: 0, last: try date("2027-01-02"), due: day)
        state.cards["b"] = ReviewCard(order: 1, paused: true)
        XCTAssertTrue(state.queue.isEmpty)
        XCTAssertEqual(state.answer("q", card: "a", on: day, correct: true), .blocked)
    }
}
