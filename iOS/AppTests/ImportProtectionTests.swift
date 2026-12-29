import XCTest
import GRDB
import UIKit
@testable import EchoMind

final class ImportProtectionTests: XCTestCase {
    private func fixture() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:false)
        addTeardownBlock { try FileManager.default.removeItem(at:folder) }
        return folder
    }

    @MainActor private func image(_ line:String) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size:CGSize(width:1600,height:280),format:format).pngData { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x:0,y:0,width:1600,height:280))
            (line as NSString).draw(at:CGPoint(x:80,y:75),withAttributes:[
                .font:UIFont.systemFont(ofSize:78),.foregroundColor:UIColor.black
            ])
        }
    }

    @MainActor func testDraftClearRollbackAndDiscard() async throws {
        let db = StudyDatabase(support:try fixture())
        let flow = TextFlow(database:db)
        flow.edit(TextDraft())
        flow.body = "Keep me."
        let first = await flow.flush()
        XCTAssertTrue(first)
        let original = flow.draft
        try await db.access { store in
            try store.queue.write { db in
                try db.execute(sql:"CREATE TEMP TRIGGER fail BEFORE DELETE ON main.draft BEGIN SELECT RAISE(ABORT,'full'); END")
            }
        }
        flow.body = ""
        let failed = await flow.flush()
        XCTAssertFalse(failed)
        XCTAssertEqual(flow.body,"")
        XCTAssertNotNil(flow.problem)
        let retained = try await db.access { try $0.fetchDraft() }
        XCTAssertEqual(retained?.body,"Keep me.")
        try await db.access { store in try store.queue.write { try $0.execute(sql:"DROP TRIGGER IF EXISTS fail") } }
        let cleared = await flow.flush()
        XCTAssertTrue(cleared)
        XCTAssertEqual(flow.status,"已清空文本草稿")
        XCTAssertNotEqual(flow.draft.id,original.id)
        await db.close()
        let after = try await db.access { try $0.fetchDraft() }
        XCTAssertNil(after)
        let next = try await db.access { try $0.persist(TextDraft(),title:"",body:"Another draft.") }
        try await db.access { try $0.discard(next) }
        let discarded = try await db.access { try $0.fetchDraft() }
        XCTAssertNil(discarded)
    }

    @MainActor func testImageEditorToVisionToReopen() async throws {
        let db = StudyDatabase(support:try fixture())
        let flow = TextFlow(database:db)
        flow.screen = .adjusting
        let line = "We sat on the bank of the river."
        let data = image(line)
        try await flow.photo.receive(data,flow:flow)
        let scan = try XCTUnwrap(flow.photo.scan(flow:flow))
        await scan.value
        XCTAssertEqual(flow.body,line)
        XCTAssertTrue(flow.screen == .editing)
        flow.body += "\nLater, I went to the bank to deposit cash."
        let saved = await flow.flush()
        XCTAssertTrue(saved)
        let draft = flow.draft
        let result = try await db.access { try $0.submit(draft,study:false) }
        guard case .saved(let doc) = result else { return XCTFail() }
        await db.close()
        let reopened = try await db.access { try $0.document(doc.id) }
        let original = try await db.access { try $0.materialPhoto(doc.id) }
        XCTAssertEqual(reopened.body,flow.body)
        XCTAssertEqual(original.data,data)
        XCTAssertEqual(reopened.source,"image")
        let page = try await db.read(day:"2027-01-01")
        XCTAssertEqual(page.library?.first?.source,"image")
        XCTAssertEqual(page.draft,false)
    }

    @MainActor func testPhotoReplacementAfterMissingFile() async throws {
        let db = StudyDatabase(support:try fixture())
        let flow = TextFlow(database:db)
        flow.screen = .adjusting
        try await flow.photo.receive(image("First."),flow:flow)
        let old = flow.draft
        try await db.access { store in
            let file = try store.queue.read { db in
                try XCTUnwrap(String.fetchOne(db,sql:"SELECT relative_path FROM asset WHERE state='ready'"))
            }
            let folder = URL(fileURLWithPath:store.queue.path).deletingLastPathComponent()
            try FileManager.default.removeItem(at:folder.appendingPathComponent(file))
        }
        let recovered = TextFlow(database:db)
        recovered.edit(old)
        recovered.body = "My corrections."
        recovered.title = "Keep title"
        let saved = await recovered.flush()
        XCTAssertTrue(saved)
        recovered.screen = .adjusting
        let second = image("Second.")
        try await recovered.photo.receive(second,flow:recovered)
        let before = try await db.access { try $0.fetchDraft() }
        XCTAssertEqual(before?.asset_id,old.asset_id)
        await recovered.photo.apply(recovered.body,flow:recovered)
        let after = try await db.access { try $0.fetchDraft() }
        XCTAssertEqual(after?.body,"My corrections.")
        XCTAssertEqual(after?.title,"Keep title")
        XCTAssertNotEqual(after?.asset_id,old.asset_id)
        let fresh = try XCTUnwrap(after)
        let source = try await db.access { try $0.draftPhoto(fresh) }
        XCTAssertEqual(source.data,second)
    }

    @MainActor func testCancelledScanCannotOverwriteReopenedDraft() async throws {
        let db = StudyDatabase(support:try fixture())
        let flow = TextFlow(database:db)
        flow.screen = .adjusting
        try await flow.photo.receive(image("English."),flow:flow)
        let scan = try XCTUnwrap(flow.photo.scan(flow:flow))
        flow.photo.begin()
        flow.edit(flow.draft)
        flow.body = "Manual."
        flow.screen = .adjusting
        await scan.value
        XCTAssertEqual(flow.body,"Manual.")
        XCTAssertNil(flow.photo.proposed)
        XCTAssertNil(flow.photo.problem)
        XCTAssertFalse(flow.photo.scanning)
    }

    func testLibraryProjectionUsesCurrentVersion() throws {
        let store = try UserStore.installed(in:fixture())
        let input = try store.persist(TextDraft(),title:"",body:"😀 a b c")
        guard case .saved(let doc) = try store.submit(input,study:true) else { return XCTFail() }
        let book = try store.openBook(doc.id)
        _ = try store.checkpoint(book,anchor:5)
        let page = try store.readPage(day:"2027-01-01")
        XCTAssertEqual(page.recent?.first?.source,"text")
        XCTAssertEqual(page.library?.first?.percent,50)
        let old = try store.inspectMaterial(doc.id)
        _ = try store.revise(old,body:"Changed.",op:"edit")
        let revised = try store.readPage(day:"2027-01-01")
        XCTAssertEqual(revised.recent?.first?.excerpt,"Changed.")
        XCTAssertNil(revised.recent?.first?.percent)
        XCTAssertNil(revised.library?.first?.percent)
    }
}
