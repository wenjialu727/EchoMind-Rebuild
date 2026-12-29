import Foundation
import CryptoKit
import GRDB

struct TextDraft: FetchableRecord, Decodable, Sendable {
    let id: String
    let revision: Int
    let title, body, kind: String
    let updated_at: Int64

    init() {
        id = UUID().uuidString
        revision = 0
        title = ""
        body = ""
        kind = "text"
        updated_at = 0
    }
}

struct TextDocument: FetchableRecord, Decodable, Equatable, Identifiable, Sendable {
    let id, title, body, source: String
    let version: Int
}

enum ImportResult: Equatable, Sendable {
    case saved(TextDocument)
    case duplicates([TextDocument])
}

enum ImportFailure: Error { case stale, invalid, unavailable }

private enum ImportSQL {
    static let createDraft = """
        INSERT INTO draft(slot,id,kind,title,body,updated_at)
        SELECT 1,:id,'text',:title,:body,:now
        WHERE NOT EXISTS(SELECT 1 FROM draft)
          AND NOT EXISTS(SELECT 1 FROM operation_receipt WHERE operation_id=:id)
        """
    static let updateDraft = """
        UPDATE draft SET title=:title,body=:body,updated_at=:now,revision=revision+1
        WHERE slot=1 AND kind='text' AND id=:id AND revision=:rev
        """
    static let removeDraft = """
        DELETE FROM draft WHERE slot=1 AND kind='text' AND id=:id AND revision=:rev
        """
    static let receipt = """
        SELECT material_id FROM operation_receipt WHERE operation_id=:id AND kind='import'
        """
    static let matches = """
        SELECT m.id,m.title,m.source,v.body,v.no AS version
        FROM material_version v JOIN material m ON m.id=v.material_id AND m.current_no=v.no
        WHERE m.kind='reading' AND v.match_digest=:digest ORDER BY m.created_at DESC,m.id
        """
    static let insertMaterial = """
        INSERT INTO material(id,kind,source,title,current_no,state,anchor_u16,last_opened_at,created_at,updated_at)
        VALUES (:mid,'reading','text',:title,1,CASE WHEN :active THEN 'active' ELSE 'new' END,
                CASE WHEN :active THEN 0 END,CASE WHEN :active THEN :now END,:now,:now)
        """
    static let insertVersion = """
        INSERT INTO material_version(material_id,no,body,match_digest,created_at) VALUES (:mid,1,:body,:digest,:now)
        """
    static let recordImport = """
        INSERT INTO operation_receipt(operation_id,kind,material_id,result_no,committed_at)
        VALUES (:id,'import',:mid,1,:now)
        """
}

extension UserStore {
    private static func draft(_ db: Database) throws -> TextDraft? {
        try TextDraft.fetchOne(db,sql:"SELECT id,revision,title,body,kind,updated_at FROM draft WHERE slot=1")
    }

    func fetchDraft() throws -> TextDraft? { try queue.read { try Self.draft($0) } }

    func persist(_ base: TextDraft, title: String, body: String) throws -> TextDraft {
        guard base.kind == "text" else { throw ImportFailure.stale }
        let text = TextInput.lines(body)
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        return try queue.write { db in
            if base.revision == 0 {
                try db.execute(sql:ImportSQL.createDraft,arguments:["id":base.id,"title":title,"body":text,"now":now])
            } else {
                try db.execute(sql:ImportSQL.updateDraft,arguments:["id":base.id,"title":title,"body":text,
                                                                    "now":now,"rev":base.revision])
            }
            guard db.changesCount == 1, let value = try Self.draft(db) else { throw ImportFailure.stale }
            return value
        }
    }

    private static func remove(_ draft: TextDraft, db: Database) throws {
        try db.execute(sql:ImportSQL.removeDraft,arguments:["id":draft.id,"rev":draft.revision])
        guard db.changesCount == 1 else { throw ImportFailure.stale }
    }

    func discard(_ draft: TextDraft) throws {
        try queue.write { try Self.remove(draft, db:$0) }
    }

    private static func document(_ id: String, db: Database) throws -> TextDocument {
        guard let current = try TextDocument.fetchOne(db, sql:"""
            SELECT m.id,m.title,m.source,v.body,v.no AS version
            FROM material m JOIN material_version v ON v.material_id=m.id AND m.current_no=v.no
            WHERE m.id=? AND m.kind='reading'
            """, arguments:[id]) else { throw ImportFailure.unavailable }
        return current
    }

    func document(_ id: String) throws -> TextDocument {
        try queue.read { try Self.document(id,db:$0) }
    }

    func submit(_ draft: TextDraft, study: Bool, confirmed: [TextDocument]? = nil) throws -> ImportResult {
        let input = TextInput(title:draft.title,body:draft.body)
        guard draft.kind == "text", draft.revision > 0, input.issue == nil else { throw ImportFailure.invalid }
        let digest = SHA256.hash(data:Data(input.canonical.utf8)).map { String(format:"%02x",$0) }.joined()
        return try queue.write { db in
            if let row = try Row.fetchOne(db,sql:ImportSQL.receipt,arguments:["id":draft.id]) {
                guard let id: String = row["material_id"] else { throw ImportFailure.unavailable }
                return .saved(try Self.document(id,db:db))
            }
            guard let current = try Self.draft(db), current.id == draft.id, current.revision == draft.revision,
                  current.kind == "text", current.body.utf8.elementsEqual(draft.body.utf8),
                  current.title.utf8.elementsEqual(draft.title.utf8) else { throw ImportFailure.stale }
            let found = try TextDocument.fetchAll(db,sql:ImportSQL.matches,arguments:["digest":digest])
                .filter { input.matches($0.body) }
            if let confirmed {
                guard found == confirmed else { return .duplicates(found) }
            } else if !found.isEmpty { return .duplicates(found) }
            let id = UUID().uuidString
            let now = Int64(Date().timeIntervalSince1970 * 1000)
            try db.execute(sql:ImportSQL.insertMaterial,arguments:["mid":id,"title":input.name,"active":study,"now":now])
            try db.execute(sql:ImportSQL.insertVersion,arguments:["mid":id,"body":input.body,"digest":digest,"now":now])
            try db.execute(sql:ImportSQL.recordImport,arguments:["mid":id,"id":draft.id,"now":now])
            try Self.remove(draft,db:db)
            return .saved(try Self.document(id,db:db))
        }
    }
}
