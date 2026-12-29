import Foundation
import CryptoKit
import GRDB

struct MaterialInspection: Equatable, Sendable {
    let id, kind, source, title, body, state: String
    let version, revision: Int
    let anchor, play: Int?
    let asset: String?
    let origins: [String]
    let cards, questions: [Association]

    struct Association: Decodable, FetchableRecord, Equatable, Sendable {
        let ref, origin: String
    }
}

private enum MaterialSQL {
    static let switchVersion = """
        UPDATE material SET current_no=:version+1,anchor_u16=:anchor,updated_at=:now,revision=revision+1
        WHERE id=:mid AND current_no=:version AND revision=:rev AND kind='reading'
        """
    static let detachOrigins = """
        UPDATE occurrence SET live_id=NULL,live_no=NULL,deleted_title=:title WHERE live_id=:mid
        """
    static let purgeMaterialReceipt = """
        UPDATE operation_receipt SET material_id=NULL,card_id=NULL,second_card_id=NULL,result_no=NULL
        WHERE material_id=:mid
        """
    static let removeMaterial = """
        DELETE FROM material WHERE id=:mid AND current_no=:version AND revision=:rev
        """
}

extension UserStore {
    private static var materialNow: Int64 { Int64(Date().timeIntervalSince1970*1000) }

    private static func inspect(_ id:String,db:Database) throws -> MaterialInspection {
        guard let row = try Row.fetchOne(db,sql:"""
            SELECT m.*,v.body FROM material m JOIN material_version v
              ON m.id=v.material_id AND m.current_no=v.no WHERE m.id=?
            """,arguments:[id]) else { throw ImportFailure.unavailable }
        let current:Int = row["current_no"]
        guard try Int.fetchOne(db,sql:"SELECT count(*) FROM material_version WHERE material_id=? AND no<=?",
                               arguments:[id,current]) == current,
              try Int.fetchOne(db,sql:"SELECT max(no) FROM material_version WHERE material_id=?",
                               arguments:[id]) == current else { throw ImportFailure.invalid }
        let origins = try String.fetchAll(db,sql:"SELECT id FROM occurrence WHERE live_id=? ORDER BY id",arguments:[id])
        let cards = try MaterialInspection.Association.fetchAll(db,sql:"""
            SELECT c.card_id AS ref,o.id AS origin FROM occurrence o JOIN card_context c ON c.occurrence_id=o.id
            WHERE o.live_id=? ORDER BY ref,origin
            """,arguments:[id])
        let questions = try MaterialInspection.Association.fetchAll(db,sql:"""
            SELECT q.id AS ref,o.id AS origin FROM occurrence o JOIN review_question q ON q.occurrence_id=o.id
            WHERE o.live_id=? ORDER BY ref,origin
            """,arguments:[id])
        return MaterialInspection(id:id,kind:row["kind"],source:row["source"],title:row["title"],body:row["body"],
            state:row["state"],version:current,revision:row["revision"],anchor:row["anchor_u16"],play:row["play_ms"],
            asset:row["asset_id"],origins:origins,cards:cards,questions:questions)
    }

    func inspectMaterial(_ id:String) throws -> MaterialInspection {
        try queue.read { try Self.inspect(id,db:$0) }
    }

    func renameMaterial(_ base:MaterialInspection,title:String) throws {
        let trimmed = title.trimmingCharacters(in:.whitespacesAndNewlines)
        guard (1...100).contains(trimmed.count), !trimmed.utf8.elementsEqual(base.title.utf8) else { throw ImportFailure.invalid }
        try queue.write { db in
            try db.execute(sql:"""
                UPDATE material SET title=?,revision=revision+1,updated_at=?
                WHERE id=? AND revision=? AND current_no=?
                """,arguments:[trimmed,Self.materialNow,base.id,base.revision,base.version])
            guard db.changesCount == 1 else { throw ImportFailure.stale }
        }
    }

    func setMaterialState(_ base:MaterialInspection,to state:String) throws -> MaterialInspection {
        guard (base.state == "done" && ["new","active"].contains(state)) ||
              (base.state != "done" && state == "done") else { throw ImportFailure.invalid }
        return try queue.write { db in
            try db.execute(sql:"""
                UPDATE material SET state=?,revision=revision+1,updated_at=?
                WHERE id=? AND revision=? AND current_no=? AND state=?
                """,arguments:[state,Self.materialNow,base.id,base.revision,base.version,base.state])
            guard db.changesCount == 1 else { throw ImportFailure.stale }
            return try Self.inspect(base.id,db:db)
        }
    }

    /// Returns true only when the old reading position cannot be recovered in the new text.
    func revise(_ base:MaterialInspection,body:String,op:String) throws -> Bool {
        let input = TextInput(title:"",body:body)
        guard base.kind == "reading", input.issue == nil, !base.body.utf8.elementsEqual(input.body.utf8),
              !op.isEmpty, base.version < Int.max else { throw ImportFailure.invalid }
        let anchor = base.anchor.flatMap { MaterialRules.relocate(base.body,anchor:$0,to:input.body) }
        let lost = base.anchor != nil && anchor == nil
        let fallback: Int? = lost ? 0 : anchor
        let digest = SHA256.hash(data:Data(input.canonical.utf8)).map { String(format:"%02x",$0) }.joined()
        let now = Self.materialNow
        return try queue.write { db in
            if let row = try Row.fetchOne(db,sql:"SELECT * FROM operation_receipt WHERE operation_id=?",arguments:[op]) {
                guard (row["material_id"] as String?) == base.id, (row["kind"] as String) == "revise",
                      (row["result_no"] as Int?) == base.version+1,
                      let committed = try String.fetchOne(db,sql:"SELECT body FROM material_version WHERE material_id=? AND no=?",
                                                        arguments:[base.id,base.version+1]),
                      committed.utf8.elementsEqual(input.body.utf8) else { throw ImportFailure.stale }
                return lost
            }
            guard try Int.fetchOne(db,sql:"SELECT revision FROM material WHERE id=? AND current_no=?",
                                   arguments:[base.id,base.version]) == base.revision else { throw ImportFailure.stale }
            try db.execute(sql:"INSERT INTO material_version VALUES (?,?,?,?,?)",
                           arguments:[base.id,base.version+1,input.body,digest,now])
            try db.execute(sql:MaterialSQL.switchVersion,arguments:["mid":base.id,"anchor":fallback,"now":now,
                           "version":base.version,"rev":base.revision])
            guard db.changesCount == 1 else { throw ImportFailure.stale }
            try db.execute(sql:"""
                INSERT INTO operation_receipt(operation_id,kind,material_id,result_no,committed_at)
                VALUES (?,'revise',?,?,?)
                """,arguments:[op,base.id,base.version+1,now])
            return lost
        }
    }

    func eraseMaterial(_ base:MaterialInspection,op:String) throws {
        guard !op.isEmpty else { throw ImportFailure.invalid }
        try queue.write { db in
            if let kind = try String.fetchOne(db,sql:"SELECT kind FROM operation_receipt WHERE operation_id=?",arguments:[op]) {
                guard kind == "delete_material",
                      try Int.fetchOne(db,sql:"SELECT 1 FROM material WHERE id=?",arguments:[base.id]) == nil
                else { throw ImportFailure.stale }
                return
            }
            guard try Self.inspect(base.id,db:db) == base else { throw ImportFailure.stale }
            try db.execute(sql:MaterialSQL.detachOrigins,arguments:["mid":base.id,"title":base.title])
            guard db.changesCount == base.origins.count else { throw ImportFailure.stale }
            try db.execute(sql:MaterialSQL.purgeMaterialReceipt,arguments:["mid":base.id])
            try db.execute(sql:MaterialSQL.removeMaterial,arguments:["mid":base.id,"version":base.version,"rev":base.revision])
            guard db.changesCount == 1 else { throw ImportFailure.stale }
            if let asset = base.asset { try Self.retirePhoto(asset,db:db) }
            try db.execute(sql:"INSERT INTO operation_receipt(operation_id,kind,committed_at) VALUES (?,'delete_material',?)",
                           arguments:[op,Self.materialNow])
        }
        if base.asset != nil { reclaimPhotos() }
    }
}
