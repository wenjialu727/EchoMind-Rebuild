import XCTest
import GRDB
import UIKit
@testable import EchoMind

final class MaterialTests: XCTestCase {
    private func fixture() throws -> UserStore {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:url,withIntermediateDirectories:false)
        addTeardownBlock { try FileManager.default.removeItem(at:url) }
        return try UserStore.installed(in:url)
    }

    @MainActor private func photo() -> Data {
        UIGraphicsImageRenderer(size:CGSize(width:64,height:64)).pngData { context in
            context.cgContext.fill(CGRect(x:0,y:0,width:32,height:32))
        }
    }

    @MainActor func testPhotoCommitAndCleanup() throws {
        let store = try fixture()
        let data = photo()
        let base = try store.bindPhoto(TextDraft(),data:data,region:PhotoRegion(turns:1),body:"River bank.")
        XCTAssertEqual(try store.fetchDraft()?.kind,"image")
        let edited = try store.persist(base,title:"Title",body:"River bank.")
        XCTAssertThrowsError(try store.bindPhoto(base,data:data,region:PhotoRegion(),body:"late"))
        XCTAssertEqual(try store.fetchDraft()?.title,"Title")
        guard case .saved(let doc) = try store.submit(edited,study:true) else { return XCTFail() }
        XCTAssertEqual(try store.submit(edited,study:true),.saved(doc))
        XCTAssertEqual(try store.materialPhoto(doc.id).data,data)
        XCTAssertEqual(try store.materialPhoto(doc.id).region.turns,1)
        let draft = try store.persist(TextDraft(),title:"Other",body:" River bank. ")
        XCTAssertEqual(try store.submit(draft,study:false),.duplicates([doc]))
        let info = try store.inspectMaterial(doc.id)
        try store.eraseMaterial(info,op:"drop")
        try store.eraseMaterial(info,op:"drop")
        XCTAssertEqual(try store.queue.read { try Int.fetchOne($0,sql:"SELECT count(*) FROM asset") },0)
        XCTAssertEqual(try store.fetchDraft()?.id,draft.id)
    }

    @MainActor func testPhotoRollbackAndLostSource() throws {
        let store = try fixture()
        let data = photo()
        let draft = try store.bindPhoto(TextDraft(),data:data,region:PhotoRegion(),body:"A bank.")
        try store.queue.write { try $0.execute(sql:"CREATE TRIGGER fail BEFORE DELETE ON draft BEGIN SELECT RAISE(ABORT,'fault'); END") }
        XCTAssertThrowsError(try store.submit(draft,study:false))
        XCTAssertEqual(try store.draftPhoto(draft).data,data)
        try store.queue.write { try $0.execute(sql:"DROP TRIGGER fail") }
        guard case .saved(let doc) = try store.submit(draft,study:false) else { return XCTFail() }
        let file = try store.queue.read { db in
            try XCTUnwrap(String.fetchOne(db,sql:"SELECT relative_path FROM asset WHERE state='ready'"))
        }
        let parent = URL(fileURLWithPath:store.queue.path).deletingLastPathComponent()
        try FileManager.default.removeItem(at:parent.appendingPathComponent(file))
        XCTAssertThrowsError(try store.materialPhoto(doc.id))
        XCTAssertEqual(try store.document(doc.id),doc)
    }

    func testRevisionPreservesContext() throws {
        let store = try fixture()
        let draft = try store.persist(TextDraft(),title:"One",body:"Bank of the river.")
        guard case .saved(let doc) = try store.submit(draft,study:true) else { return XCTFail() }
        let book = try store.openBook(doc.id)
        let stale = try store.inspectMaterial(doc.id)
        let word = try store.collect(book,word:TextRange(start:0,length:4),choice:.personal("岸"),op:"collect")
        XCTAssertThrowsError(try store.eraseMaterial(stale,op:"stale"))
        let old = try store.inspectMaterial(doc.id)
        _ = try store.revise(old,body:"River.",op:"edit")
        _ = try store.revise(old,body:"River.",op:"edit")
        XCTAssertThrowsError(try store.revise(old,body:"Old.",op:"late"))
        let origin = try XCTUnwrap(store.card(word.cardID).sources.first)
        XCTAssertEqual(try store.history(origin).body,doc.body)
        let next = try store.inspectMaterial(doc.id)
        XCTAssertEqual(next.version,2)
        try store.renameMaterial(next,title:"Two")
        XCTAssertThrowsError(try store.eraseMaterial(next,op:"stale2"))
        try store.eraseMaterial(store.inspectMaterial(doc.id),op:"drop")
        let remaining = try store.queue.read { db in
            try Int.fetchOne(db,sql:"""
                SELECT count(*) FROM operation_receipt WHERE material_id IS NOT NULL OR result_no IS NOT NULL
                    OR card_id IS NOT NULL OR second_card_id IS NOT NULL
                """)
        }
        XCTAssertEqual(remaining,0)
        XCTAssertThrowsError(try store.history(origin))
        let saved = try XCTUnwrap(store.card(word.cardID).sources.first)
        XCTAssertNil(saved.live_id)
        XCTAssertEqual(saved.title,"Two")
        XCTAssertEqual(saved.sentence,doc.body)
    }

    func testMaterialCompletionUndo() throws {
        let store = try fixture()
        let draft = try store.persist(TextDraft(),title:"One",body:"Bank.")
        guard case .saved(let doc) = try store.submit(draft,study:false) else { return XCTFail() }
        let before = try store.inspectMaterial(doc.id)
        let marked = try store.setMaterialState(before,to:"done")
        XCTAssertEqual(marked.state,"done")
        XCTAssertThrowsError(try store.setMaterialState(before,to:"active"))
        XCTAssertEqual(try store.setMaterialState(marked,to:before.state).state,"new")
        XCTAssertThrowsError(try store.renameMaterial(before,title:" "))
    }
}
