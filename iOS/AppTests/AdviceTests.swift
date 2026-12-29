import XCTest
import GRDB
@testable import EchoMind

final class AdviceTests: XCTestCase {
    func testConsentPersistence() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:root) }
        let store = try UserStore.installed(in:root)
        XCTAssertEqual(try store.adviceConsent(), .empty)
        let first = try store.changeConsent(from:.empty,notice:"v1",grant:true)
        XCTAssertEqual(first.generation,1)
        let timestamp = try store.queue.read { try Int64.fetchOne($0,sql:"SELECT updated_at FROM consent") }
        XCTAssertGreaterThan(try XCTUnwrap(timestamp),1_000_000_000_000)
        XCTAssertThrowsError(try store.changeConsent(from:.empty,notice:"v1",grant:true))
        try store.queue.write { try $0.execute(sql:"CREATE TRIGGER fault BEFORE UPDATE ON consent BEGIN SELECT RAISE(ABORT,'fault'); END") }
        XCTAssertThrowsError(try store.changeConsent(from:first,notice:"v1",grant:false))
        XCTAssertEqual(try store.adviceConsent(),first)
        try store.queue.write { try $0.execute(sql:"DROP TRIGGER fault") }
        let revoked = try store.changeConsent(from:first,notice:"v1",grant:false)
        XCTAssertEqual(try store.changeConsent(from:first,notice:"v1",grant:false),revoked)
        let again = try store.changeConsent(from:revoked,notice:"v2",grant:true)
        XCTAssertEqual(again.generation,3)
        XCTAssertThrowsError(try store.changeConsent(from:first,notice:"v1",grant:false))
        XCTAssertEqual(try UserStore.installed(in:root).adviceConsent(),again)
    }

    @MainActor
    func testRevokeFailureStopsSending() async {
        let initial = AdviceConsent(notice:"v1",granted:true,generation:1)
        let access = AdviceAccess(read:{ initial },write:{ _,_,_ in throw URLError(.cannotWriteToFile) })
        await access.reload()
        XCTAssertTrue(access.permits("v1"))
        XCTAssertFalse(access.permits("v2"))
        await access.revoke()
        XCTAssertTrue(access.revocationFailed)
        XCTAssertFalse(access.permits("v1"))
        await access.reload()
        XCTAssertFalse(access.permits("v1"))
        await access.grant("v1",expected:initial)
        XCTAssertFalse(access.permits("v1"))
    }

    @MainActor
    func testAdviceCardIsolation() throws {
        let model = ReaderModel()
        let index = ReadingIndex(text:"bank by river. Other sentence.",material:"doc",version:1)
        model.index = index
        model.current = TextRange(start:0,length:4)
        model.context = index.context(TextRange(start:0,length:4))
        let entry = DictionaryEntry(query:"bank",key:"private",lemma:"bank",pos:"n",
                                    gloss:"shore",translations:[],source:"test",match:.exact)
        model.entries = [entry]
        let snapshot = try XCTUnwrap(model.adviceSnapshot(id:UUID().uuidString,generation:1))
        XCTAssertEqual(snapshot.sentence,"bank by river.")
        let packet = try XCTUnwrap(AdvicePacket(snapshot))
        XCTAssertFalse(String(decoding:packet.body,as:UTF8.self).contains("private"))
        model.selected = entry
        XCTAssertNotEqual(model.adviceSnapshot(id:snapshot.requestID,generation:1),snapshot)
        XCTAssertNotNil(model.choice)
        model.switchTo(nil)
        XCTAssertNil(model.adviceSnapshot(id:snapshot.requestID,generation:1))
        let course = AdviceDeployment.course
        XCTAssertTrue(course?.verified == true)
        XCTAssertEqual(course?.notice,"tj-d114-v1")
        XCTAssertEqual(course?.url.absoluteString,"https://127.0.0.1:18443/v1/disambiguations")
        #if DEBUG && targetEnvironment(simulator) && ECHO_TONGJI_DEMO
        XCTAssertEqual(AdviceDeployment.approved?.notice,course?.notice)
        #else
        XCTAssertNil(AdviceDeployment.approved)
        #endif
    }
}
