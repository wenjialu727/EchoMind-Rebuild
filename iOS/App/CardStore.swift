import Foundation
import GRDB

struct CardStamp: Sendable, Equatable {
    let id: String
    let revision, level: Int
    let origins, questions: [String]
}

struct MovePlan: Sendable, Identifiable {
    let id = UUID().uuidString
    let from: CardStamp
    let source: WordOrigin
    let choice: WordChoice
    let target: CardStamp?
    var requiresLatest = false
}

struct MoveCandidate: Sendable, Identifiable {
    let meaning:String
    let plan:MovePlan
    var id:String { plan.from.id }
}

private enum ManagementSQL {
    static let invalidate = """
        UPDATE review_question SET invalidated=1 WHERE card_id=:card AND invalidated=0
        """
    static let pause = """
        UPDATE learning_card SET paused=:paused,revision=revision+1
        WHERE id=:card AND revision=:revision AND paused<>:paused
        """
    static let purge = """
        DELETE FROM occurrence WHERE id=:oid AND NOT EXISTS
        (SELECT 1 FROM card_context WHERE occurrence_id=:oid) AND NOT EXISTS
        (SELECT 1 FROM review_question WHERE occurrence_id=:oid)
        """
}

extension UserStore {
    static func cardStamp(_ id:String,_ db:Database) throws -> CardStamp {
        guard let row = try Row.fetchOne(db,sql:"SELECT revision,level FROM learning_card WHERE id=? AND kind IN ('personal','dictionary')",arguments:[id])
        else { throw LearningFailure.changed }
        let links = try String.fetchAll(db,sql:"SELECT occurrence_id FROM card_context WHERE card_id=? ORDER BY occurrence_id",arguments:[id])
        let questions = try String.fetchAll(db,sql:"SELECT id FROM review_question WHERE card_id=? ORDER BY id",arguments:[id])
        return CardStamp(id:id,revision:row["revision"],level:row["level"],origins:links,questions:questions)
    }

    private static func retire(_ card:String,_ db:Database) throws {
        try db.execute(sql:"DELETE FROM study_session WHERE question_id IN (SELECT id FROM review_question WHERE card_id=?)",arguments:[card])
        try db.execute(sql:ManagementSQL.invalidate,arguments:["card":card])
    }

    func setPaused(_ info:CardInfo,_ paused:Bool) throws {
        try queue.write { db in
            let id = info.stamp.id
            if try Bool.fetchOne(db,sql:"SELECT paused FROM learning_card WHERE id=?",arguments:[id]) == paused { return }
            try db.execute(sql:ManagementSQL.pause,arguments:["paused":paused,"card":id,"revision":info.stamp.revision])
            guard db.changesCount == 1 else { throw LearningFailure.changed }
            if paused { try Self.retire(id,db) }
        }
    }

    private static func validate(_ stamp:CardStamp,_ origin:WordOrigin,_ db:Database) throws {
        guard try cardStamp(stamp.id,db) == stamp, stamp.origins.contains(origin.id),
              let row = try Row.fetchOne(db,sql:"SELECT live_id,sentence,surface,word_start,word_length,sentence_start FROM occurrence WHERE id=?",arguments:[origin.id]),
              (row["live_id"] as String?) == origin.live_id,
              (row["sentence"] as String).utf8.elementsEqual(origin.sentence.utf8),
              (row["surface"] as String).utf8.elementsEqual(origin.surface.utf8),
              (row["word_start"] as Int) == origin.word_start, (row["word_length"] as Int) == origin.word_length,
              (row["sentence_start"] as Int) == origin.sentence_start,
              origin.context.relative.slice(in:origin.sentence)?.utf8.elementsEqual(origin.surface.utf8) == true
        else { throw LearningFailure.changed }
        if let live = origin.live_id {
            guard let body = try String.fetchOne(db,sql:"SELECT body FROM material_version WHERE material_id=? AND no=?",arguments:[live,origin.version_no]),
                  origin.context.verifies(ReadingIndex(text:body,material:live,version:origin.version_no))
            else { throw LearningFailure.changed }
        }
    }

    private static func destination(_ choice:WordChoice,_ db:Database) throws -> CardStamp? {
        guard case .lex(let entry) = choice,let lemma = LookupForms.normalized(entry.lemma),
              let id = try String.fetchOne(db,sql:"SELECT id FROM learning_card WHERE namespace='wn' AND lemma_key=? AND sense_key=?",arguments:[lemma,entry.key])
        else { return nil }
        return try cardStamp(id,db)
    }

    func planMove(_ info:CardInfo,source:WordOrigin,choice:WordChoice) throws -> MovePlan {
        try queue.read { db in
            try Self.validate(info.stamp,source,db)
            let target = try Self.destination(choice,db)
            return MovePlan(from:info.stamp,source:source,choice:choice,target:target)
        }
    }

    func move(_ plan:MovePlan) throws {
        _ = try applyMove(plan)
    }

    // Only offer cards bound to this exact live occurrence in the current text.
    func moveCandidates(_ book:ReadingBook,word:TextRange,choice:WordChoice) throws -> [MoveCandidate] {
        try queue.read { db in
            let doc = book.doc
            guard !book.preview,
                  let source = try WordOrigin.fetchOne(db,sql:"""
                    SELECT o.*,m.title FROM occurrence o JOIN material m ON m.id=o.live_id
                    WHERE o.live_id=? AND o.live_no=? AND m.current_no=o.live_no
                      AND o.word_start=? AND o.word_length=?
                    """,arguments:[doc.id,doc.version,word.start,word.length]),
                  source.context.verifies(ReadingIndex(text:doc.body,material:doc.id,version:doc.version))
            else { throw LearningFailure.changed }
            let options = try Row.fetchAll(db,sql:"""
                SELECT l.id,l.meaning FROM card_context c JOIN learning_card l ON l.id=c.card_id
                WHERE c.occurrence_id=? ORDER BY c.added_at,c.rowid
                """,arguments:[source.id])
            let target = try Self.destination(choice,db)
            return try options.compactMap { row -> MoveCandidate? in
                let id:String = row["id"]
                guard target?.id != id else { return nil }
                let from = try Self.cardStamp(id,db)
                return MoveCandidate(meaning:row["meaning"],plan:MovePlan(
                    from:from,source:source,choice:choice,target:target,requiresLatest:true))
            }
        }
    }

    func applyMove(_ plan:MovePlan) throws -> String {
        try queue.write { db in
            let old = plan.from.id
            if let row = try Row.fetchOne(db,sql:"SELECT kind,card_id,second_card_id FROM operation_receipt WHERE operation_id=?",arguments:[plan.id]) {
                guard (row["kind"] as String) == "move",(row["card_id"] as String?) == old,
                      let target:String = row["second_card_id"],plan.target == nil || plan.target?.id == target else { throw LearningFailure.changed }
                return target
            }
            try Self.validate(plan.from,plan.source,db)
            if plan.requiresLatest {
                guard let live = plan.source.live_id,
                      try Int.fetchOne(db,sql:"SELECT current_no FROM material WHERE id=?",arguments:[live]) == plan.source.version_no
                else { throw LearningFailure.changed }
            }
            guard try Self.destination(plan.choice,db) == plan.target else { throw LearningFailure.changed }
            if plan.target?.id == old { return old }
            let now = Int64(Date().timeIntervalSince1970*1000)
            let next = try Self.resolveCard(plan.choice,surface:plan.source.surface,now:now,db:db)
            try db.execute(sql:"INSERT INTO card_context VALUES (?,?,?) ON CONFLICT(card_id,occurrence_id) DO NOTHING",arguments:[next,plan.source.id,now])
            if db.changesCount == 1 {
                try db.execute(sql:"UPDATE learning_card SET last_saved_at=? WHERE id=?",arguments:[now,next])
            }
            try db.execute(sql:"DELETE FROM card_context WHERE card_id=? AND occurrence_id=?",arguments:[old,plan.source.id])
            guard db.changesCount == 1 else { throw LearningFailure.changed }
            try Self.retire(old,db)
            try db.execute(sql:"UPDATE learning_card SET revision=revision+1 WHERE id IN (?,?)",arguments:[old,next])
            try db.execute(sql:"INSERT INTO operation_receipt(operation_id,kind,card_id,second_card_id,committed_at) VALUES(?,'move',?,?,?)",arguments:[plan.id,old,next,now])
            return next
        }
    }

    func sourceVersions(_ card:String) throws -> [String:Int] {
        try queue.read { db in
            let versions = try Row.fetchAll(db,sql:"""
                SELECT o.id,m.current_no FROM card_context c JOIN occurrence o ON o.id=c.occurrence_id
                JOIN material m ON m.id=o.live_id WHERE c.card_id=?
                """,arguments:[card])
            var result:[String:Int] = [:]
            for row in versions { result[row["id"] as String] = row["current_no"] as Int }
            return result
        }
    }

    func erase(_ info:CardInfo,op:String) throws {
        try queue.write { db in
            let id = info.stamp.id
            if let kind = try String.fetchOne(db,sql:"SELECT kind FROM operation_receipt WHERE operation_id=?",arguments:[op]) {
                guard kind == "delete_card",try Bool.fetchOne(db,sql:"SELECT EXISTS(SELECT 1 FROM learning_card WHERE id=?)",arguments:[id]) == false else { throw LearningFailure.changed }
                return
            }
            guard try Self.cardStamp(id,db) == info.stamp,
                  try Row.fetchAll(db,sql:"PRAGMA foreign_key_check").isEmpty else { throw LearningFailure.changed }
            let references = try String.fetchAll(db,sql:"SELECT occurrence_id FROM review_question WHERE card_id=? AND occurrence_id IS NOT NULL",arguments:[id])
            try db.execute(sql:"UPDATE operation_receipt SET card_id=NULL,second_card_id=NULL,material_id=NULL,result_no=NULL WHERE card_id=? OR second_card_id=?",arguments:[id,id])
            try db.execute(sql:"DELETE FROM learning_card WHERE id=?",arguments:[id])
            guard db.changesCount == 1 else { throw LearningFailure.changed }
            for oid in Set(references + info.stamp.origins) {
                try db.execute(sql:ManagementSQL.purge,arguments:["oid":oid])
            }
            try db.execute(sql:"INSERT INTO operation_receipt(operation_id,kind,committed_at) VALUES(?,'delete_card',?)",arguments:[op,Int64(Date().timeIntervalSince1970*1000)])
        }
    }
}
