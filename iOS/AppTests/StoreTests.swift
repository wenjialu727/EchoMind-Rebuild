import XCTest
import GRDB
@testable import EchoMind

final class StoreTests: XCTestCase {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    func testPublishedStoreReopen() throws {
        let root = try folder()
        do {
            let store = try UserStore.installed(in: root)
            let empty = try store.readPage(day: "2027-01-01")
            XCTAssertEqual(empty.library?.count, 0)
            XCTAssertEqual(empty.daily?.total, 0)
            try store.queue.write { db in
                try db.execute(sql: """
                    INSERT INTO material(id,kind,source,title,current_no,state,created_at,updated_at)
                    VALUES ('m','reading','text','River',1,'active',1,1);
                    INSERT INTO material_version VALUES ('m',1,'bank river','x',1);
                    INSERT INTO day_ledger VALUES ('2027-01-01',2,2,1,0,1,1);
                    """)
            }
        }
        let reopened = try UserStore.installed(in: root)
        let page = try reopened.readPage(day: "2027-01-01")
        XCTAssertEqual(page.library?.first?.id,"m")
        XCTAssertEqual(page.recent?.first?.title,"River")
        XCTAssertEqual(page.daily?.completed,2)
        XCTAssertEqual(page.daily?.corrected,1)
        XCTAssertEqual(try reopened.readPage(day: "2027-01-02").daily?.completed,0)
    }

    func testPartialReadRecovery() throws {
        let store = try UserStore.installed(in: folder())
        try store.queue.write { db in
            try db.execute(sql: "INSERT INTO day_ledger(day,completed) VALUES ('2027-01-01',1)")
            try db.execute(sql: "ALTER TABLE day_ledger RENAME TO blocked_ledger")
        }
        let page = try store.readPage(day: "2027-01-01")
        XCTAssertNil(page.daily)
        XCTAssertEqual(page.library?.count,0)
        XCTAssertEqual(page.words?.count,0)
        try store.queue.write { try $0.execute(sql: "ALTER TABLE blocked_ledger RENAME TO day_ledger") }
        XCTAssertEqual(try store.readPage(day: "2027-01-01").daily?.completed,1)
    }

    func testDamagedSchemaPreserved() throws {
        let root = try folder()
        do {
            let store = try UserStore.installed(in: root)
            try store.queue.write { db in
                try db.execute(sql: "INSERT INTO day_ledger(day,completed) VALUES ('2027-01-01',1)")
                try db.execute(sql: "DROP INDEX one_sense")
            }
        }
        XCTAssertThrowsError(try UserStore.installed(in: root))
        let queue = try DatabaseQueue(path: StoreLayout(root: root).live.path)
        let n = try queue.read { try Int.fetchOne($0, sql: "SELECT completed FROM day_ledger") }
        XCTAssertEqual(n,1)
    }
}
