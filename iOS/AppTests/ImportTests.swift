import XCTest
import GRDB
@testable import EchoMind

final class ImportTests: XCTestCase {
    func fixture() throws -> UserStore {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return try UserStore.installed(in: url)
    }

    func testImportReplay() throws {
        let store = try fixture()
        let draft = try store.persist(TextDraft(), title: "", body: "  River\r\nbank")
        XCTAssertEqual(try store.fetchDraft()?.body,"  River\nbank")
        let result = try store.submit(draft, study: true)
        XCTAssertEqual(try store.submit(draft, study: true),result)
        XCTAssertThrowsError(try store.persist(draft,title:"",body:"late"))
        XCTAssertNil(try store.fetchDraft())
        let page = try store.readPage(day:"2027-01-01")
        XCTAssertEqual(page.recent?.first?.title,"River")
        XCTAssertEqual(page.library?.count,1)
        XCTAssertEqual(page.draft,false)
    }

    func testDraftConflict() throws {
        let store = try fixture()
        let one = try store.persist(TextDraft(),title:"",body:"中文")
        XCTAssertThrowsError(try store.submit(one,study:false))
        let two = try store.persist(one,title:"Title",body:"English")
        XCTAssertThrowsError(try store.discard(one))
        XCTAssertThrowsError(try store.persist(one,title:"stale",body:"old"))
        XCTAssertThrowsError(try store.persist(TextDraft(),title:"other",body:"other"))
        XCTAssertEqual(try store.fetchDraft()?.title,"Title")
        try store.discard(two)
        XCTAssertNil(try store.fetchDraft())
        XCTAssertThrowsError(try store.persist(two,title:"",body:"late"))
    }

    func testDuplicateConfirmation() throws {
        let store = try fixture()
        let first = try store.persist(TextDraft(),title:"One",body:" river\r\nbank ")
        _ = try store.submit(first,study:false)
        let next = try store.persist(TextDraft(),title:"Two",body:"river\nbank")
        guard case .duplicates(let matches) = try store.submit(next,study:true) else { return XCTFail() }
        XCTAssertEqual(matches.count,1)
        XCTAssertEqual(try store.readPage(day:"2027-01-01").recent?.count,0)
        try store.queue.write { db in
            try db.execute(sql: """
                INSERT INTO material_version SELECT material_id,2,body,match_digest,created_at FROM material_version;
                UPDATE material SET current_no=2
                """)
        }
        guard case .duplicates(let fresh) = try store.submit(next,study:true,confirmed:matches)
        else { return XCTFail() }
        XCTAssertNotEqual(matches,fresh)
        _ = try store.submit(next,study:true,confirmed:fresh)
        let page = try store.readPage(day:"2027-01-01")
        XCTAssertEqual(page.recent?.count,1)
        XCTAssertEqual(page.library?.count,2)
    }

    func testImportFailureRecovery() throws {
        let store = try fixture()
        let draft = try store.persist(TextDraft(),title:"Name",body:"bank")
        try store.queue.write { db in
            try db.execute(sql:"CREATE TRIGGER fail BEFORE DELETE ON draft BEGIN SELECT RAISE(ABORT,'failure'); END")
        }
        XCTAssertThrowsError(try store.submit(draft,study:false))
        XCTAssertEqual(try store.fetchDraft()?.body,"bank")
        XCTAssertEqual(try store.readPage(day:"2027-01-01").library?.count,0)
        try store.queue.write { try $0.execute(sql:"DROP TRIGGER fail") }
        _ = try store.submit(draft,study:false)
        XCTAssertNil(try store.fetchDraft())
        XCTAssertEqual(try store.readPage(day:"2027-01-01").library?.count,1)
    }
}
