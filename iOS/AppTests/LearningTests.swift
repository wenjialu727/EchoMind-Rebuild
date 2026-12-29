import XCTest
import GRDB
@testable import EchoMind

final class LearningTests: XCTestCase {
    private func fixture() throws -> UserStore {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:false)
        addTeardownBlock { try FileManager.default.removeItem(at:folder) }
        return try UserStore.installed(in:folder)
    }

    private func prepare(_ store: UserStore) throws -> ReadingBook {
        let draft = try store.persist(TextDraft(),title:"Test",body:"😀 bank bank. Another bank.")
        guard case .saved(let doc) = try store.submit(draft,study:false) else { throw ImportFailure.invalid }
        return try store.openBook(doc.id)
    }

    func testPositionAndUndo() throws {
        let store = try fixture()
        let start = try prepare(store)
        XCTAssertThrowsError(try store.checkpoint(start,anchor:1))
        let moved = try store.checkpoint(start,anchor:8)
        XCTAssertThrowsError(try store.checkpoint(start,anchor:0))
        let done = try store.completion(moved,done:true)
        XCTAssertEqual(try store.readPage(day:"2027-01-01").recent?.count,0)
        XCTAssertThrowsError(try store.checkpoint(done,anchor:0))
        let restored = try store.completion(done,done:false)
        XCTAssertEqual(try store.openBook(restored.doc.id).anchor,8)
        XCTAssertEqual(try store.readPage(day:"2027-01-01").recent?.count,1)
    }

    func testSampleAtomic() throws {
        let store = try fixture()
        let sample = try store.openBook(nil)
        XCTAssertTrue(sample.preview)
        XCTAssertEqual(try store.readPage(day:"2027-01-01").library?.count,0)
        let word = TextRange(start:14,length:4)
        try store.queue.write { try $0.execute(sql:"CREATE TRIGGER fault BEFORE INSERT ON card_context BEGIN SELECT RAISE(ABORT,'fault'); END") }
        XCTAssertThrowsError(try store.collect(sample,word:word,choice:.personal("河岸"),op:"a"))
        let page = try store.readPage(day:"2027-01-01")
        XCTAssertEqual(page.library?.count,0)
        XCTAssertEqual(page.words?.count,0)
        try store.queue.write { try $0.execute(sql:"DROP TRIGGER fault") }
        let first = try store.collect(sample,word:word,choice:.personal("河岸"),op:"a")
        XCTAssertFalse(first.book.preview)
        XCTAssertEqual(try store.collect(sample,word:word,choice:.personal("河岸"),op:"a").cardID,first.cardID)
        XCTAssertEqual(try store.readPage(day:"2027-01-01").library?.count,1)
        XCTAssertEqual(try store.openBook(nil).doc.id,first.book.doc.id)
    }

    func testSensesAndOrigins() throws {
        let store = try fixture()
        let book = try prepare(store)
        let entries = try OfflineDictionary().lookup("bank")
        let shore = try XCTUnwrap(entries.first { $0.meaning == "河岸" })
        let finance = try XCTUnwrap(entries.first { $0.meaning == "银行" })
        let a = TextRange(start:3,length:4), b = TextRange(start:8,length:4)
        let first = try store.collect(book,word:a,choice:.lex(shore),op:"one")
        let repeated = try store.collect(book,word:a,choice:.lex(shore),op:"two")
        XCTAssertEqual(first.cardID,repeated.cardID)
        XCTAssertFalse(repeated.added)
        XCTAssertThrowsError(try store.collect(book,word:a,choice:.lex(finance),op:"three"))
        let another = try store.collect(book,word:a,choice:.lex(finance),op:"three",separate:true)
        XCTAssertNotEqual(first.cardID,another.cardID)
        let next = try store.collect(book,word:b,choice:.lex(shore),op:"four")
        XCTAssertEqual(next.cardID,first.cardID)
        XCTAssertEqual(next.book.marks.count,2)
        XCTAssertEqual(try store.card(first.cardID).sources.count,2)
        XCTAssertEqual(try store.readPage(day:"2027-01-01").words?.count,2)
        XCTAssertEqual(try store.readPage(day:"2027-01-01").daily?.used,0)
    }

    func testFrozenHistory() throws {
        let store = try fixture()
        let book = try prepare(store)
        let b = TextRange(start:8,length:4)
        let first = try store.collect(book,word:b,choice:.personal("我的理解"),op:"a")
        let second = try store.collect(book,word:b,choice:.personal("我的理解"),op:"b",separate:true)
        XCTAssertNotEqual(first.cardID,second.cardID)
        let origin = try XCTUnwrap(store.card(first.cardID).sources.first)
        try store.queue.write { db in
            try db.execute(sql:"INSERT INTO material_version SELECT material_id,2,'bank.', 'x',2 FROM material_version")
            try db.execute(sql:"UPDATE material SET current_no=2,revision=revision+1")
        }
        let history = try store.history(origin)
        XCTAssertEqual(history.body,book.doc.body)
        XCTAssertEqual(history.word,b)
        XCTAssertEqual(history.current,2)
        XCTAssertThrowsError(try store.collect(book,word:b,choice:.personal("old"),op:"c"))
        XCTAssertTrue(try store.openBook(book.doc.id).marks.isEmpty)
    }

    func testDictionaryFailureFallback() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("damaged".utf8).write(to:root)
        defer { try? FileManager.default.removeItem(at:root) }
        XCTAssertThrowsError(try OfflineDictionary(file:root, sidecar: XCTUnwrap(Bundle.main.url(forResource:"lex-rank",withExtension:"json"))))
        let store = try fixture()
        let book = try prepare(store)
        let result = try store.collect(book,word:TextRange(start:3,length:4),choice:.personal("手填"),op:"a")
        XCTAssertEqual(try store.card(result.cardID).meaning,"手填")
    }
}
