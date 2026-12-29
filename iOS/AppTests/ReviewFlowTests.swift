import XCTest
import GRDB
@testable import EchoMind

final class ReviewFlowTests: XCTestCase {
    private func fixture(_ count:Int = 0) throws -> UserStore {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
        addTeardownBlock { try FileManager.default.removeItem(at:root) }
        let store = try UserStore.installed(in:root)
        try store.queue.write { db in
            for n in 0..<count {
                try db.execute(sql:"""
                    INSERT INTO learning_card(id,kind,display_word,search_key,meaning,created_at,last_saved_at)
                    VALUES(?,'personal','bank','bank','岸',?,?)
                    """,arguments:[String(n),n,n])
            }
        }
        return store
    }

    private let today = ReviewMoment(Date(timeIntervalSince1970:1_767_225_600),zone:.gmt)
    private let tomorrow = ReviewMoment(Date(timeIntervalSince1970:1_767_312_000),zone:.gmt)

    private func runStep(_ store:UserStore, _ action:ReviewAction) throws -> Quiz {
        try XCTUnwrap(store.review(action,at:today).quiz)
    }

    func testReviewSourceAfterDeletion() throws {
        let store = try fixture()
        let money = try XCTUnwrap(OfflineDictionary().lookup("bank").first { $0.meaning == "河岸" })
        let saved = try store.collect(store.openBook(nil),word:TextRange(start:14,length:4),choice:.lex(money),op:"one")
        let first = try runStep(store,.start)
        let picked = try runStep(store,.select(first.token,"bank"))
        let answer = try runStep(store,.answer(picked.token,nil))
        let result = try store.review(.next(answer.token),at:today)
        let wrong = try XCTUnwrap(result.errors.first)
        XCTAssertEqual(wrong.response,"银行")
        XCTAssertEqual(wrong.meaning,"河岸")
        let material = saved.book.doc.id
        _ = try store.revise(store.inspectMaterial(material),body:"A changed bank.",op:"rev")
        let source = try XCTUnwrap(wrong.source)
        XCTAssertEqual(try store.history(source).current,2)
        XCTAssertEqual(source.version_no,1)
        XCTAssertEqual(source.word_start,14)
        try store.eraseMaterial(store.inspectMaterial(material),op:"erase")
        let detached = try XCTUnwrap(store.review(.summary,at:today).errors.first)
        XCTAssertNil(detached.source?.live_id)
        XCTAssertEqual(detached.source?.sentence,"We sat on the bank of the river.")
        XCTAssertEqual(detached.response,"银行")
        try store.setPaused(store.card(saved.cardID),true)
        let paused = try XCTUnwrap(store.review(.summary,at:today).errors.first)
        XCTAssertFalse(paused.enabled)
        XCTAssertEqual(paused.response,"银行")
        try store.erase(store.card(saved.cardID),op:"card")
        let summary = try store.review(.summary,at:today)
        XCTAssertTrue(summary.errors.isEmpty)
        XCTAssertEqual(summary.totals,result.totals)
    }

    func testDueThenFive() throws {
        let store = try fixture(7)
        try store.queue.write { db in
            try db.execute(sql:"UPDATE learning_card SET last_day='2025-12-30', due_day='2025-12-31', rotation=1 WHERE id='6'")
        }
        XCTAssertEqual(try store.review(.summary,at:today).actionTitle,"开始复习")
        var page = try store.review(.start,at:today)
        for card in ["6","0","1","2","3","4"] {
            let q = try XCTUnwrap(page.quiz)
            XCTAssertEqual(q.card,card)
            XCTAssertNil(q.source)
            let reveal = try runStep(store,.reveal(q.token))
            XCTAssertEqual(try store.review(.summary,at:today).actionTitle,"继续自评")
            let scored = try runStep(store,.answer(reveal.token,"known"))
            XCTAssertEqual(try store.review(.summary,at:today).actionTitle,"继续查看反馈")
            page = try store.review(.next(scored.token),at:today)
        }
        XCTAssertNil(page.quiz)
        XCTAssertEqual(page.totals.completed,6)
        XCTAssertEqual(page.totals.selfRated,6)
        XCTAssertEqual(page.totals.used,5)
        XCTAssertEqual(try store.readPage(day:today.day).daily?.fresh,0)
        XCTAssertNil(try store.review(.start,at:today).quiz)
    }

    func testRecallRestoration() throws {
        let store = try fixture(1)
        XCTAssertEqual(try store.review(.summary,at:today).actionTitle,"开始新学")
        let hidden = try runStep(store,.start)
        XCTAssertNil(hidden.meaning)
        XCTAssertThrowsError(try store.review(.answer(hidden.token,"known"),at:today))
        let revealed = try runStep(store,.reveal(hidden.token))
        XCTAssertEqual(try runStep(store,.start).meaning,"岸")
        XCTAssertThrowsError(try store.review(.reveal(hidden.token),at:today))
        XCTAssertEqual(try store.readPage(day:today.day).daily?.used,0)
        let wrong = try runStep(store,.answer(revealed.token,"unknown"))
        let result = try store.review(.next(wrong.token),at:today)
        let item = try XCTUnwrap(result.errors.first)
        XCTAssertEqual(item.response,"不认识")
        XCTAssertNil(item.source)
        let redo = try runStep(store,.correct(item.id,nil))
        XCTAssertNil(redo.meaning)
        XCTAssertTrue(try runStep(store,.start).redo)
        XCTAssertThrowsError(try store.review(.correct(item.id,nil),at:today))
        let resumed = try runStep(store,.reveal(redo.token))
        let fixed = try store.review(.answer(resumed.token,"known"),at:today)
        XCTAssertNil(fixed.quiz)
        XCTAssertEqual(fixed.totals.fixed,1)
        XCTAssertEqual(fixed.totals.right,0)
        XCTAssertEqual(fixed.errors.first?.response,"不认识")
        XCTAssertEqual(fixed.errors.first?.corrected,true)
        XCTAssertEqual(try store.card("0").level,0)
        let archived = try store.card("0")
        try store.erase(archived,op:"delete")
        let summary = try store.review(.summary,at:today)
        XCTAssertTrue(summary.errors.isEmpty)
        XCTAssertEqual(summary.totals,fixed.totals)
        XCTAssertEqual(try store.readPage(day:today.day).daily?.used,1)
    }

    func testCivilBoundary() throws {
        let store = try fixture(1)
        let question = try runStep(store,.start)
        let old = try runStep(store,.reveal(question.token))
        let new = try XCTUnwrap(store.review(.start,at:tomorrow).quiz)
        XCTAssertNotEqual(old.token.id,new.token.id)
        XCTAssertNil(new.meaning)
        XCTAssertThrowsError(try store.review(.answer(old.token,"known"),at:tomorrow))
        let shown = try XCTUnwrap(store.review(.reveal(new.token),at:tomorrow).quiz)
        _ = try store.review(.answer(shown.token,"known"),at:tomorrow)
        let past = try store.review(.start,at:today)
        XCTAssertEqual(past.quiz?.day,tomorrow.day)
        XCTAssertTrue(past.clockWarning)
        XCTAssertEqual(past.totals.completed,0)
        XCTAssertEqual(try store.readPage(day:tomorrow.day).daily?.completed,1)
        let later = ReviewMoment(Date(timeIntervalSince1970:1_767_398_400),zone:.gmt)
        let oldFeedback = try store.review(.start,at:later)
        XCTAssertEqual(oldFeedback.quiz?.day,tomorrow.day)
        XCTAssertEqual(oldFeedback.totals.used,0)
        let token = try XCTUnwrap(oldFeedback.quiz?.token)
        let due = try XCTUnwrap(store.review(.next(token),at:later).quiz)
        XCTAssertFalse(due.fresh)
        let shownDue = try XCTUnwrap(store.review(.reveal(due.token),at:later).quiz)
        let wrong = try XCTUnwrap(store.review(.answer(shownDue.token,"unknown"),at:later).quiz)
        let retry = try XCTUnwrap(store.review(.correct(wrong.token.id,wrong.token),at:later).quiz)
        XCTAssertTrue(retry.redo)
        let future = ReviewMoment(Date(timeIntervalSince1970:1_767_484_800),zone:.gmt)
        let freshSession = try XCTUnwrap(store.review(.start,at:future).quiz)
        XCTAssertFalse(freshSession.redo)
        XCTAssertNotEqual(freshSession.token.id,retry.token.id)
        XCTAssertEqual(try store.readPage(day:later.day).daily?.fixed,0)
    }

    func testSettlementRollback() throws {
        let store = try fixture(1)
        let q = try runStep(store,.start)
        let visible = try runStep(store,.reveal(q.token))
        try store.queue.write { db in
            try db.execute(sql:"CREATE TRIGGER fail BEFORE UPDATE ON study_session BEGIN SELECT RAISE(ABORT,'fault'); END")
        }
        XCTAssertThrowsError(try store.review(.answer(visible.token,"known"),at:today))
        XCTAssertEqual(try store.readPage(day:today.day).daily?.used,0)
        XCTAssertEqual(try store.card("0").level,0)
        try store.queue.write { try $0.execute(sql:"DROP TRIGGER fail") }
        XCTAssertEqual(try runStep(store,.start).token,visible.token)
        _ = try runStep(store,.answer(visible.token,"known"))
        XCTAssertEqual(try store.readPage(day:today.day).daily?.used,1)
        XCTAssertEqual(try store.card("0").level,1)
        try store.queue.write { try $0.execute(sql:"DELETE FROM day_ledger") }
        XCTAssertThrowsError(try store.review(.summary,at:today))
        XCTAssertNil(try store.readPage(day:today.day).daily)
    }

    func testD114Correction() throws {
        let store = try fixture()
        let book = try store.openBook(nil)
        let entries = try OfflineDictionary().lookup("bank")
        let shore = try XCTUnwrap(entries.first { $0.meaning == "河岸" })
        let bank = try XCTUnwrap(entries.first { $0.meaning == "银行" })
        let a = try store.collect(book,word:TextRange(start:14,length:4),choice:.lex(shore),op:"a")
        let second = (book.doc.body as NSString).range(of:"bank",options:.backwards)
        let b = try store.collect(a.book,word:TextRange(start:second.location,length:4),choice:.lex(bank),op:"b")
        let first = try runStep(store,.start)
        XCTAssertEqual(first.card,a.cardID)
        XCTAssertEqual(first.options.map(\.text),["河岸","银行","不知道"])
        XCTAssertThrowsError(try store.review(.select(first.token,"invalid"),at:today))
        let picked = try runStep(store,.select(first.token,"bank"))
        XCTAssertEqual(try runStep(store,.start).selected,"bank")
        let wrong = try runStep(store,.answer(picked.token,nil))
        XCTAssertEqual(wrong.correct,false)
        let retry = try runStep(store,.correct(wrong.token.id,wrong.token))
        XCTAssertNil(retry.selected)
        let pick = try runStep(store,.select(retry.token,"shore"))
        let fixed = try runStep(store,.answer(pick.token,nil))
        XCTAssertEqual(fixed.correction,true)
        XCTAssertEqual(try runStep(store,.answer(pick.token,nil)).correction,true)
        XCTAssertEqual(try store.card(a.cardID).level,0)
        let question = try runStep(store,.next(fixed.token))
        XCTAssertEqual(question.card,b.cardID)
        let right = try runStep(store,.select(question.token,"bank"))
        let end = try runStep(store,.answer(right.token,nil))
        let final = try store.review(.next(end.token),at:today)
        XCTAssertEqual(final.totals,ReviewTotals(completed:2,used:2,right:1,fixed:1,corrected:1))
        XCTAssertEqual(final.errors.count,1)
        XCTAssertEqual(final.errors.first?.source?.word_start,14)
        XCTAssertEqual(final.errors.first?.response,"银行")
        XCTAssertEqual(final.errors.first?.meaning,"河岸")
        XCTAssertEqual(final.errors.first?.corrected,true)
        XCTAssertEqual(try store.readPage(day:today.day).daily?.fresh,0)
        XCTAssertThrowsError(try store.review(.correct(wrong.token.id,nil),at:today))
        let root = URL(fileURLWithPath:store.queue.path).deletingLastPathComponent().deletingLastPathComponent()
        let reopened = try UserStore.installed(in:root)
        XCTAssertEqual(try reopened.review(.summary,at:today).totals,final.totals)
        XCTAssertEqual(try reopened.readPage(day:today.day).daily?.used,2)
        let original = try XCTUnwrap(reopened.card(b.cardID).sources.first)
        let material = try reopened.inspectMaterial(a.book.doc.id)
        _ = try reopened.revise(material,body:"Only the river remains.",op:"revise")
        XCTAssertEqual(try reopened.history(original).body,book.doc.body)
        try reopened.eraseMaterial(reopened.inspectMaterial(material.id),op:"drop")
        XCTAssertNil(try reopened.card(b.cardID).sources.first?.live_id)
        XCTAssertEqual(try reopened.card(b.cardID).level,1)
        XCTAssertEqual(try reopened.review(.summary,at:today).totals,final.totals)
        let mixed = try fixture()
        _ = try mixed.collect(mixed.openBook(nil),word:TextRange(start:14,length:4),choice:.lex(bank),op:"mismatch")
        XCTAssertTrue(try runStep(mixed,.start).options.isEmpty)
        let manual = try fixture()
        _ = try manual.collect(manual.openBook(nil),word:TextRange(start:14,length:4),choice:.personal("河岸"),op:"manual")
        XCTAssertTrue(try runStep(manual,.start).options.isEmpty)
    }

    func testLastSlot() throws {
        let store = try fixture(2)
        try store.queue.write { try $0.execute(sql:"INSERT INTO day_ledger(day,completed,fresh_used) VALUES(?,4,4)",arguments:[today.day]) }
        let q = try runStep(store,.start)
        let visible = try runStep(store,.reveal(q.token))
        let now = today
        DispatchQueue.concurrentPerform(iterations:4) { _ in
            do { _ = try store.review(.answer(visible.token,"known"),at:now) }
            catch { XCTFail("A committed answer must replay") }
        }
        let resumed = try runStep(store,.start)
        XCTAssertNil(try store.review(.next(resumed.token),at:today).quiz)
        XCTAssertEqual(try store.readPage(day:today.day).daily?.used,5)
        XCTAssertEqual(try store.readPage(day:today.day).daily?.completed,5)
    }
}
