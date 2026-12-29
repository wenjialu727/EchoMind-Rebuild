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
        try queue.write { db in
            let old = plan.from.id
            if let row = try Row.fetchOne(db,sql:"SELECT kind,card_id,second_card_id FROM operation_receipt WHERE operation_id=?",arguments:[plan.id]) {
                guard (row["kind"] as String) == "move",(row["card_id"] as String?) == old,
                      let target:String = row["second_card_id"],plan.target == nil || plan.target?.id == target else { throw LearningFailure.changed }
                return
            }
            try Self.validate(plan.from,plan.source,db)
            guard try Self.destination(plan.choice,db) == plan.target else { throw LearningFailure.changed }
            if plan.target?.id == old { return }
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
