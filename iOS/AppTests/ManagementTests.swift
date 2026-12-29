import XCTest
import GRDB
@testable import EchoMind

final class ManagementTests: XCTestCase {
    private func fixture() throws -> UserStore {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:false)
        addTeardownBlock { try FileManager.default.removeItem(at:folder) }
        return try UserStore.installed(in:folder)
    }
    private let bank = TextRange(start:14,length:4)

    private func audioBank(_ sample:ReadingBook) throws -> TextRange {
        let hit = (sample.doc.body as NSString).range(of:"bank")
        guard hit.location != NSNotFound else { throw LearningFailure.invalid }
        return TextRange(start:hit.location,length:hit.length)
    }

    func testOccurrenceMoveChoices() throws {
        let store = try fixture()
        let saved = try store.collect(store.openBook(nil),word:bank,choice:.personal("河岸"),op:"one")
        let second = try store.collect(saved.book,word:bank,choice:.personal("水边"),op:"two",separate:true)
        let word = try XCTUnwrap(OfflineDictionary().lookup("bank").first { $0.meaning == "银行" })
        let choice = WordChoice.lex(word)
        let whereElse = TextRange(start:(saved.book.doc.body as NSString).range(of:"bank",options:.backwards).location,length:4)
        let target = try store.collect(saved.book,word:whereElse,choice:choice,op:"target")
        let rows = try store.moveCandidates(target.book,word:bank,choice:choice)
        XCTAssertEqual(Set(rows.map { $0.plan.from.id }),Set([saved.cardID,second.cardID]))
        let picked = try XCTUnwrap(rows.first { $0.plan.from.id == saved.cardID })
        XCTAssertEqual(picked.plan.target?.id,target.cardID)
        XCTAssertEqual(picked.plan.source.word,bank)
        try store.setPaused(store.card(saved.cardID),true)
        XCTAssertThrowsError(try store.move(picked.plan))
        let next = try store.moveCandidates(target.book,word:bank,choice:choice)
        let confirmed = try XCTUnwrap(next.first { $0.plan.from.id == second.cardID })
        XCTAssertEqual(try store.applyMove(confirmed.plan),target.cardID)
        XCTAssertEqual(try store.applyMove(confirmed.plan),target.cardID)
        XCTAssertEqual(try store.card(target.cardID).sources.count,2)
        XCTAssertEqual(try store.card(saved.cardID).sources.count,1)
        XCTAssertEqual(try store.card(second.cardID).sources.count,0)
        let info = try store.inspectMaterial(target.book.doc.id)
        let stale = try XCTUnwrap(store.moveCandidates(target.book,word:bank,choice:.personal("新义")).first)
        XCTAssertEqual(try store.sourceVersions(target.cardID)[stale.plan.source.id],1)
        _ = try store.revise(info,body:"A different bank.",op:"rev")
        XCTAssertEqual(try store.sourceVersions(target.cardID)[stale.plan.source.id],2)
        XCTAssertThrowsError(try store.applyMove(stale.plan))
        XCTAssertThrowsError(try store.moveCandidates(target.book,word:bank,choice:choice))
    }

    func testMoveSharedOrigin() throws {
        let store = try fixture()
        let original = try store.collect(store.openBook(nil),word:bank,choice:.personal("岸"),op:"a")
        let money = try XCTUnwrap(OfflineDictionary().lookup("bank").first { $0.meaning == "银行" })
        let other = try store.collect(original.book,word:bank,choice:.lex(money),op:"b",separate:true)
        let info = try store.card(original.cardID)
        let proposal = try store.planMove(info,source:XCTUnwrap(info.sources.first),choice:.lex(money))
        XCTAssertEqual(proposal.target?.id,other.cardID)
        try store.move(proposal)
        try store.move(proposal)
        XCTAssertTrue(try store.card(original.cardID).sources.isEmpty)
        XCTAssertEqual(try store.card(other.cardID).sources.count,1)
        try store.queue.write { try $0.execute(sql:"UPDATE learning_card SET last_saved_at=1 WHERE id=?",arguments:[other.cardID]) }
        let listening = try store.openBook("A01")
        let audio = try store.collect(listening,word:audioBank(listening),choice:.personal("岸"),op:"c")
        let audioInfo = try store.card(audio.cardID)
        let second = try store.planMove(audioInfo,source:XCTUnwrap(audioInfo.sources.first),choice:.lex(money))
        try store.move(second)
        let stamp = try store.queue.read { try Int64.fetchOne($0,sql:"SELECT last_saved_at FROM learning_card WHERE id=?",arguments:[other.cardID]) }
        XCTAssertGreaterThan(try XCTUnwrap(stamp),1)
        XCTAssertEqual(try store.card(other.cardID).sources.count,2)
    }

    func testPauseAndErase() throws {
        let store = try fixture()
        let saved = try store.collect(store.openBook(nil),word:bank,choice:.personal("岸"),op:"a")
        let info = try store.card(saved.cardID)
        try store.setPaused(info,true)
        XCTAssertThrowsError(try store.erase(info,op:"stale"))
        try store.setPaused(store.card(saved.cardID),false)
        let latest = try store.card(saved.cardID)
        try store.queue.write { try $0.execute(sql:"CREATE TRIGGER fail BEFORE DELETE ON occurrence BEGIN SELECT RAISE(ABORT,'stop'); END") }
        XCTAssertThrowsError(try store.erase(latest,op:"b"))
        XCTAssertEqual(try store.card(saved.cardID).sources.count,1)
        try store.queue.write { try $0.execute(sql:"DROP TRIGGER fail") }
        try store.erase(latest,op:"b")
        try store.erase(latest,op:"b")
        XCTAssertThrowsError(try store.card(saved.cardID))
        XCTAssertTrue(try store.openBook(nil).marks.isEmpty)
    }

    func testListeningCopy() throws {
        let store = try fixture()
        let sample = try store.openBook("A01")
        XCTAssertTrue(sample.preview && sample.listening)
        let saved = try store.collect(sample,word:audioBank(sample),choice:.personal("岸"),op:"listen")
        XCTAssertEqual(try store.card(saved.cardID).sources.first?.source_kind,"listening")
        _ = try store.checkpoint(saved.book,anchor:1350)
        XCTAssertEqual(try store.openBook("A01").anchor,1350)
        XCTAssertTrue(try store.openBook(nil).preview)
        XCTAssertThrowsError(try store.checkpoint(saved.book,anchor:100))
        let firstID = saved.book.doc.id
        try store.eraseMaterial(store.inspectMaterial(firstID),op:"remove-audio")
        let detached = try XCTUnwrap(store.card(saved.cardID).sources.first)
        XCTAssertNil(detached.live_id)
        XCTAssertEqual(detached.surface,"bank")
        let fresh = try store.openBook("A01")
        XCTAssertTrue(fresh.preview)
        let next = try store.collect(fresh,word:audioBank(fresh),choice:.personal("河岸"),op:"again")
        XCTAssertNotEqual(firstID,next.book.doc.id)
        XCTAssertEqual(next.book.anchor,0)
        XCTAssertThrowsError(try store.history(detached))
    }
}
