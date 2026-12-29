import XCTest
#if SWIFT_PACKAGE
@testable import EchoCore
#else
@testable import EchoMind
#endif

final class StoreRulesTests: XCTestCase {
    func testInstallDecision() throws {
        XCTAssertEqual(try StoreLayout.route([]), .create)
        XCTAssertEqual(try StoreLayout.route(["Store"]), .open)
        XCTAssertEqual(try StoreLayout.route(["installed","Store"]), .open)
        for name in ["installed","originals","user.sqlite","user.sqlite-wal","draft","unknown"] {
            XCTAssertThrowsError(try StoreLayout.route([name]))
        }
        XCTAssertThrowsError(try StoreLayout.requireSpace(nil))
        XCTAssertThrowsError(try StoreLayout.requireSpace(0))
        XCTAssertNoThrow(try StoreLayout.requireSpace(128 * 1024 * 1024))
    }

    func testInterruptedInstall() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        let layout = StoreLayout(root: root)
        enum Abort: Error { case fault }
        XCTAssertThrowsError(try layout.prepare(available: { 100_000_000 }) { url in
            try Data([1]).write(to: url)
            throw Abort.fault
        })
        XCTAssertFalse(fm.fileExists(atPath: layout.live.path))
        let file = try layout.prepare(available: { 100_000_000 }) { try Data([2]).write(to: $0) }
        XCTAssertEqual(try Data(contentsOf: file), Data([2]))
        XCTAssertEqual(try layout.prepare(available: { nil }) { _ in XCTFail() }, file)
        try fm.removeItem(at: file)
        XCTAssertThrowsError(try layout.prepare(available: { 100_000_000 }) { _ in XCTFail() })
        XCTAssertFalse(fm.fileExists(atPath: file.path))
    }

    func testSharedDailyCounts() {
        let result = DailySummary(total: 2, due: 0, unseen: 0, completed: 2, used: 2, right: 1, fixed: 1, corrected: 1)
        XCTAssertEqual(result?.fresh, 0)
        XCTAssertEqual(result?.completed, 2)
        XCTAssertEqual(result?.right, 1)
        XCTAssertEqual(result?.corrected, 1)
        XCTAssertEqual(DailySummary(total: 7,due: 1,unseen: 6)?.fresh, 5)
        XCTAssertEqual(DailySummary(total: 0,due: 0,unseen: 0,completed: 5,used: 5)?.completed, 5)
        XCTAssertNil(DailySummary(total: 2,due: 2,unseen: 1))
        XCTAssertNil(DailySummary(total: 1,due: 0,unseen: 1,completed: 1,used: 2))
        XCTAssertNil(DailySummary(total: 1,due: 0,unseen: 0,completed: 1,right: 1,fixed: 1))
    }

    func testLedgerDay() throws {
        let instant = Date(timeIntervalSince1970: 0)
        XCTAssertEqual(StudyDay(instant, zone: try XCTUnwrap(TimeZone(secondsFromGMT: -3600))).ledgerKey,"1969-12-31")
        XCTAssertEqual(StudyDay(instant, zone: .gmt).ledgerKey,"1970-01-01")
    }
}
