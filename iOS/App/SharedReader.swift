import Foundation
import GRDB

struct MaterialPreview: Identifiable, FetchableRecord, Sendable {
    let id, title, kind, state, excerpt: String
    let anchor_u16, play_ms, percent:Int?
    let source:String
    let audio_key:String?

    init(row:Row) {
        id = row["id"]
        title = row["title"]
        kind = row["kind"]
        state = row["state"]
        source = row["source"]
        audio_key = row["audio_key"]
        excerpt = row["excerpt"]
        anchor_u16 = row["anchor_u16"]
        play_ms = row["play_ms"]
        let current:String? = row["anchored_body"]
        if let current { percent = HomePosition.reading(current,anchor:anchor_u16) }
        else { percent = nil }
    }
}

struct WordPreview: Identifiable, Decodable, FetchableRecord, Sendable {
    let id, display_word, meaning: String
    let paused: Bool
    let due_day: String?
    let origins: Int
}

struct PageSnapshot: Sendable {
    let day: String
    let library, recent: [MaterialPreview]?
    let words: [WordPreview]?
    let draft: Bool?
    let draftTitle: String?
    let daily: DailySummary?
}

private struct LedgerRead: Decodable, FetchableRecord {
    let total, due, unseen, completed, used, rightCount, fixed, corrected: Int
}

private enum ReadSQL {
    static let broken = """
        SELECT 1 FROM material m WHERE NOT EXISTS
        (SELECT 1 FROM material_version v WHERE v.material_id=m.id AND v.no=m.current_no)
        OR NOT EXISTS (SELECT 1 FROM material_version v WHERE v.material_id=m.id AND v.no=1)
        LIMIT 1
        """
    static let library = """
        SELECT m.id,m.title,m.kind,m.state,substr(v.body,1,120) AS excerpt,m.anchor_u16,m.play_ms,
               m.source,m.audio_key,
               CASE WHEN m.state='active' AND m.anchor_u16>0 THEN v.body END AS anchored_body
        FROM material m JOIN material_version v ON v.material_id=m.id AND v.no=m.current_no
        ORDER BY m.created_at DESC,m.id
        """
    static let recent = """
        SELECT m.id,m.title,m.kind,m.state,substr(v.body,1,120) AS excerpt,m.anchor_u16,m.play_ms,
               m.source,m.audio_key,
               CASE WHEN m.state='active' AND m.anchor_u16>0 THEN v.body END AS anchored_body
        FROM material m JOIN material_version v ON v.material_id=m.id AND v.no=m.current_no
        WHERE m.state='active' ORDER BY m.last_opened_at DESC,m.id LIMIT 5
        """
    static let words = """
        SELECT id,display_word,meaning,paused,due_day,
            (SELECT count(*) FROM card_context c WHERE c.card_id=learning_card.id) AS origins
        FROM learning_card ORDER BY last_saved_at DESC,id
        """
    static let daily = """
        SELECT c.total,c.due,c.unseen,coalesce(l.completed,0) AS completed,coalesce(l.fresh_used,0) AS used,
               coalesce(l.first_correct,0) AS rightCount,coalesce(l.corrected,0) AS fixed,
               coalesce(l.correction_ok,0) AS corrected
        FROM (SELECT count(*) AS total,
                     count(CASE WHEN paused=0 AND due_day<=:day THEN 1 END) AS due,
                     count(CASE WHEN paused=0 AND last_day IS NULL THEN 1 END) AS unseen
              FROM learning_card) c LEFT JOIN day_ledger l ON l.day=:day
        WHERE coalesce(l.completed,0) >= (SELECT count(*) FROM first_attempt WHERE day=:day)
          AND coalesce(l.fresh_used,0) >= (SELECT count(*) FROM first_attempt a JOIN review_question q
              ON q.id=a.question_id WHERE a.day=:day AND q.category='fresh')
        """
}

extension UserStore {
    /// GRDB read holds one isolated snapshot across the four tabs. A failed region stays nil.
    func readPage(day: String) throws -> PageSnapshot {
        try queue.read { db in
            let sound = (try? Int.fetchAll(db, sql: ReadSQL.broken).isEmpty) == true
            let materials = sound ? try? MaterialPreview.fetchAll(db, sql: ReadSQL.library) : nil
            let recent = sound ? try? MaterialPreview.fetchAll(db, sql: ReadSQL.recent) : nil
            let words = try? WordPreview.fetchAll(db, sql: ReadSQL.words)
            let draft = try? String.fetchAll(db,sql:"SELECT title FROM draft WHERE slot=1")
            let row = try? LedgerRead.fetchOne(db, sql: ReadSQL.daily, arguments: ["day":day])
            let daily = row.flatMap {
                DailySummary(total: $0.total, due: $0.due, unseen: $0.unseen, completed: $0.completed,
                             used: $0.used, right: $0.rightCount, fixed: $0.fixed, corrected: $0.corrected)
            }
            return PageSnapshot(day: day, library: materials, recent: recent, words: words, draft: draft.map { !$0.isEmpty },
                                draftTitle: draft?.first, daily: daily)
        }
    }
}
