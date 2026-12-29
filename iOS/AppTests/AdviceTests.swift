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
        let site = try XCTUnwrap(AdviceDeployment.approved)
        XCTAssertTrue(site.verified)
        XCTAssertEqual(site.notice,"deepseek-byok-v1")
        XCTAssertEqual(site.url.absoluteString,"https://api.deepseek.com/chat/completions")
    }

    #if DEBUG && targetEnvironment(simulator)
    func testDeepSeekLiveIsolation() {
        let live = ["-EchoDeepSeekLive","-EchoUITestStableFrames"]
        XCTAssertTrue(AdviceDeployment.acceptsLive(live,bundle:"app.echomind.course.test"))
        XCTAssertFalse(AdviceDeployment.acceptsLive(live,bundle:"app.echomind.course.dev"))
        XCTAssertFalse(AdviceDeployment.acceptsLive(live + ["-EchoCourseFlow"],bundle:"app.echomind.course.test"))
        XCTAssertFalse(AdviceDeployment.acceptsLive(live + ["-EchoAIError"],bundle:"app.echomind.course.test"))
        XCTAssertFalse(AdviceDeployment.acceptsLive([],bundle:"app.echomind.course.test"))
        XCTAssertFalse(AdviceDeployment.live)
    }

    @MainActor
    func testDeepSeekConsumeOnce() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:root) }
        let path = root.appendingPathComponent("echomind-live.key")
        let synthetic = "sk-" + UUID().uuidString.lowercased()
        try Data((synthetic + "\n").utf8).write(to:path)
        XCTAssertTrue(try AdviceVault.consumeLiveFile(in:root) == synthetic)
        XCTAssertFalse(FileManager.default.fileExists(atPath:path.path))
        XCTAssertNil(try AdviceVault.consumeLiveFile(in:root))
        try Data("invalid".utf8).write(to:path)
        XCTAssertThrowsError(try AdviceVault.consumeLiveFile(in:root))
        XCTAssertFalse(FileManager.default.fileExists(atPath:path.path))
    }
    #endif

    @MainActor
    func testBYOKSystemKeychain() throws {
        let isolated = AdviceVault.system(account:"test-" + UUID().uuidString)
        defer { try? isolated.remove() }
        XCTAssertNil(try isolated.fetch())
        let token = "sk-" + UUID().uuidString.lowercased()
        try isolated.store(token)
        XCTAssertTrue(try isolated.fetch() == token)
        try isolated.store(token + "2")
        XCTAssertTrue(try isolated.fetch() == token + "2")
        try isolated.remove()
        XCTAssertNil(try isolated.fetch())
    }

    @MainActor
    func testBYOKKeychainLifecycle() async throws {
        var saved:String?
        var row = AdviceConsent.empty
        let vault = AdviceVault(fetch:{ saved },store:{ saved = $0 },remove:{ saved = nil })
        let access = AdviceAccess(read:{ row },write:{ old,version,grant in
            row = AdviceConsent(notice:version,granted:grant,generation:old.generation+1)
            return row
        },vault:vault)
        await access.reload()
        XCTAssertFalse(access.hasKey)
        let token = "sk-" + String(repeating:"q",count:24)
        XCTAssertNil(AdviceVault.clean(" \n "))
        XCTAssertNil(AdviceVault.clean(token + "\nHeader"))
        XCTAssertNil(AdviceVault.clean("sk-" + String(repeating:"x",count:1024)))
        await access.saveKey(" \(token)\n")
        XCTAssertEqual(saved,token)
        XCTAssertTrue(access.hasKey)
        XCTAssertFalse(access.permits("deepseek-byok-v1"))
        await access.grant("deepseek-byok-v1",expected:row)
        XCTAssertTrue(access.permits("deepseek-byok-v1"))
        await access.saveKey(token+"2")
        XCTAssertFalse(access.permits("deepseek-byok-v1"))
        XCTAssertEqual(saved,token+"2")
        await access.grant("deepseek-byok-v1",expected:row)
        await access.clearKey()
        XCTAssertNil(saved)
        XCTAssertFalse(access.hasKey)
        XCTAssertFalse(access.permits("deepseek-byok-v1"))
        XCTAssertEqual(row.generation,4)
    }

    @MainActor
    func testBYOKCredentialFailure() async {
        let fail = URLError(.cannotWriteToFile)
        let vault = AdviceVault(fetch:{ throw fail },store:{ _ in throw fail },remove:{ throw fail })
        let access = AdviceAccess(read:{ .empty },write:{ _,_,_ in throw fail },vault:vault)
        await access.reload()
        XCTAssertFalse(access.hasKey)
        await access.saveKey("sk-" + String(repeating:"x",count:30))
        XCTAssertNotNil(access.keyError)
        XCTAssertFalse(access.hasKey)
        await access.clearKey()
        XCTAssertNotNil(access.keyError)
        XCTAssertFalse(access.permits("deepseek-byok-v1"))
    }
}
