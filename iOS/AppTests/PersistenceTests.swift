import XCTest
import GRDB
@testable import EchoMind

final class PersistenceTests: XCTestCase {
    private func databaseURL() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: dir) }
        return dir.appendingPathComponent("test.sqlite")
    }

    func testMigrationRejectsUnknownHistory() throws {
        let file = try databaseURL()
        do {
            let store = try UserStore(file: file, allowCreation: true)
            try store.queue.write { db in
                try db.execute(sql: "INSERT INTO day_ledger(day) VALUES ('2027-01-01')")
                try db.execute(sql: "INSERT INTO grdb_migrations(identifier) VALUES ('999_unknown')")
            }
        }
        XCTAssertThrowsError(try UserStore(file: file, allowCreation: true))
        let db = try DatabaseQueue(path: file.path)
        let count = try db.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM day_ledger") }
        XCTAssertEqual(count, 1)
    }

    func testMissingOrCorruptStoreIsNotReset() throws {
        let file = try databaseURL()
        XCTAssertThrowsError(try UserStore(file: file))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        let bytes = Data(repeating: 0x5a, count: 1024)
        try bytes.write(to: file)
        XCTAssertThrowsError(try UserStore(file: file, allowCreation: true))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    func testFailedMigrationPreservesOriginal() throws {
        let file = try databaseURL()
        let store = try UserStore(file: file, allowCreation: true)
        try store.queue.write { db in
            try db.execute(sql: "INSERT INTO day_ledger(day) VALUES ('2027-01-01')")
        }
        var bad = DatabaseMigrator()
        bad.registerMigration("001_initial") { _ in }
        bad.registerMigration("002_fault") { db in
            try db.execute(sql: "DELETE FROM day_ledger")
            try db.execute(sql: "INSERT INTO day_ledger(day,completed) VALUES ('2027-01-02',-1)")
        }
        XCTAssertThrowsError(try bad.migrate(store.queue))
        let reopened = try UserStore(file: file)
        let day = try reopened.queue.read { try String.fetchOne($0, sql: "SELECT day FROM day_ledger") }
        XCTAssertEqual(day, "2027-01-01")
    }

    func testLastSlotAndRollback() throws {
        let file = try databaseURL()
        let first = try UserStore(file: file, allowCreation: true)
        let second = try UserStore(file: file)
        try first.queue.write { db in
            try db.execute(sql: "INSERT INTO day_ledger(day,completed,fresh_used) VALUES ('2027-01-01',4,4)")
        }
        XCTAssertThrowsError(try first.queue.write { db in
            try db.execute(sql: "UPDATE day_ledger SET completed=5,fresh_used=5")
            try db.execute(sql: "UPDATE day_ledger SET fresh_used=6")
        })
        let queues = [first.queue, second.queue]
        let winner = expectation(description: "exactly one last slot")
        winner.assertForOverFulfill = true
        DispatchQueue.concurrentPerform(iterations: 2) { i in
            do {
                let n = try queues[i].write { db in
                    try db.execute(sql: "UPDATE day_ledger SET completed=completed+1, fresh_used=fresh_used+1 WHERE fresh_used<5")
                    return db.changesCount
                }
                if n == 1 { winner.fulfill() }
            } catch { XCTFail("unexpected write failure: \(error)") }
        }
        wait(for: [winner], timeout: 2)
        let result = try first.queue.read { try Int.fetchOne($0, sql: "SELECT completed FROM day_ledger") }
        XCTAssertEqual(result, 5)
    }

    func testRealDictionary() throws {
        let dictionary = try OfflineDictionary()
        let result = try dictionary.lookup("Bank")
        XCTAssertEqual(result.count, 18)
        XCTAssertEqual(result.filter { !$0.translations.isEmpty }.count, 11)
        XCTAssertTrue(result.contains { $0.key == "bank%1:14:00::" && $0.translations.contains("银行") })
        XCTAssertTrue(result.contains { $0.key == "bank%1:17:01::" && $0.translations.contains("岸") })
        for (input, lemma) in [("went","go"), ("children","child"), ("running","run"), ("cities","city")] {
            XCTAssertTrue(try dictionary.lookup(input).contains { $0.lemma == lemma }, input)
        }
        XCTAssertTrue(try dictionary.lookup("zzznosuchword").isEmpty)
        XCTAssertTrue(try dictionary.lookup("bank' OR 1=1 --").isEmpty)
        XCTAssertThrowsError(try dictionary.lookup("some\nthing"))
    }
}
