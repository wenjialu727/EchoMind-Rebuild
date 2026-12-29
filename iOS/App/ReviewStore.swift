import Foundation
import GRDB

struct ReviewMoment: Sendable {
    let instant: Int64
    let zone, day: String
    let date: StudyDay
    init(_ now:Date = Date(), zone:TimeZone = .current) {
        date = StudyDay(now,zone:zone)
        day = date.ledgerKey
        self.zone = zone.identifier
        instant = Int64(now.timeIntervalSince1970 * 1_000)
    }
}

struct ReviewToken: Sendable, Equatable {
    let id, session, phase, stage: String
    let revision: Int
}

enum ReviewAction: Sendable {
    case summary, start, select(ReviewToken,String), reveal(ReviewToken)
    case answer(ReviewToken,String?), next(ReviewToken), correct(String,ReviewToken?)
}

struct QuizOption: Sendable, Codable, Equatable, Identifiable {
    let id, text: String
    let unknown: Bool
}

struct Quiz: Sendable {
    let token: ReviewToken
    let day, card, word: String
    let fresh: Bool
    let source: WordOrigin?
    let options: [QuizOption]
    let meaning, selected, response, due: String?
    let correct, correction: Bool?
    var redo: Bool { token.phase == "correction" }
}

struct ReviewMistake: Sendable, Identifiable {
    let id, word, meaning: String
    let response:String
    let source:WordOrigin?
    let corrected: Bool?
    let enabled: Bool
}

struct ReviewPage: Sendable {
    let day: String
    let totals: ReviewTotals
    let quiz: Quiz?
    let errors: [ReviewMistake]
    let active, clockWarning: Bool
    let remaining: Int
    let actionTitle: String
    let upcoming: String?
}

enum ReviewFailure: Error { case changed, dayChanged, invalid }

extension UserStore {
    func review(_ action:ReviewAction, entry:String = "review", at fixed:ReviewMoment? = nil) throws -> ReviewPage {
        try queue.write { db in
            let moment = fixed ?? ReviewMoment()
            let tx = ReviewTransaction(db:db,now:moment,entry:entry)
            let page = try tx.apply(action)
            // Recheck the local boundary while still holding the write transaction.
            let end = fixed ?? ReviewMoment()
            guard end.day == moment.day, end.zone == moment.zone else { throw ReviewFailure.dayChanged }
            return page
        }
    }
}

private struct ReviewTransaction {
    let db: Database
    let now: ReviewMoment
    let entry: String

    private static let choices = [
        QuizOption(id:"shore",text:"河岸",unknown:false),
        QuizOption(id:"bank",text:"银行",unknown:false),
        QuizOption(id:"unknown",text:"不知道",unknown:true)
    ]

    // A translation alone does not qualify a sentence as a reviewed question.
    private func verifiedKey(_ source:WordOrigin?, card:Row) -> String? {
        guard let source, source.surface == "bank", source.word_length == 4,
              card["namespace"] as String? == "wn", card["lemma_key"] as String? == "bank",
              card["lex_release"] as String? == "3.0" else { return nil }
        let sense:String? = card["sense_key"]
        let meaning:String = card["meaning"]
        switch (source.sentence,source.context.relative.start,sense,meaning) {
        case ("We sat on the bank of the river.",14,"bank%1:17:01::","河岸"): return "shore"
        case ("Later, I went to the bank to deposit cash.",21,"bank%1:14:00::","银行"): return "bank"
        default: return nil
        }
    }

    private func totals() throws -> ReviewTotals {
        let rows = try Row.fetchOne(db,sql:"""
            SELECT count(*) n, count(CASE WHEN q.category='fresh' THEN 1 END) used,
              count(CASE WHEN a.correct THEN 1 END) good, count(c.question_id) fixed,
              count(CASE WHEN c.correct THEN 1 END) ok, count(CASE WHEN mode='recall' THEN 1 END) rated
            FROM first_attempt a JOIN review_question q ON q.id=a.question_id
            LEFT JOIN correction c ON c.question_id=a.question_id WHERE a.day=?
            """,arguments:[now.day])
        guard let rows else { throw ReviewFailure.invalid }
        let ledger = try Row.fetchOne(db,sql:"SELECT * FROM day_ledger WHERE day=?",arguments:[now.day])
        let result = ReviewTotals(completed:ledger?["completed"] ?? 0,used:ledger?["fresh_used"] ?? 0,
            right:ledger?["first_correct"] ?? 0,fixed:ledger?["correction_ok"] ?? 0,
            corrected:ledger?["corrected"] ?? 0,selfRated:ledger?["self_rated"] ?? 0)
        guard result.completed >= rows["n"], result.used >= rows["used"], result.right >= rows["good"],
              result.corrected >= rows["fixed"], result.fixed >= rows["ok"], result.selfRated >= rows["rated"]
        else { throw ReviewFailure.invalid }
        return result
    }

    private func token() throws -> ReviewToken? {
        guard let r = try Row.fetchOne(db,sql:"SELECT * FROM study_session WHERE slot=1") else { return nil }
        return ReviewToken(id:r["question_id"],session:r["id"],phase:r["phase"],stage:r["stage"],revision:r["revision"])
    }

    private func first(_ id:String) throws -> Row? {
        try Row.fetchOne(db,sql:"SELECT * FROM first_attempt WHERE question_id=?",arguments:[id])
    }

    private func correction(_ id:String) throws -> Bool? {
        try Bool.fetchOne(db,sql:"SELECT correct FROM correction WHERE question_id=?",arguments:[id])
    }

    private func change(_ sql:String, _ arguments:StatementArguments) throws {
        try db.execute(sql:sql,arguments:arguments)
        guard db.changesCount == 1 else { throw ReviewFailure.changed }
    }

    private func stage(_ name:String, selected:String? = nil) throws {
        try change("""
            UPDATE study_session SET stage=?,selected_key=?,revision=revision+1,updated_at=?
            WHERE slot=1
            """,[name,selected,now.instant])
    }

    private func endCorrection() throws {
        let target = try String.fetchOne(db,sql:"SELECT return_to FROM study_session WHERE slot=1")
        if target == "result" {
            try change("DELETE FROM study_session WHERE slot=1",[])
        } else {
            guard target == "feedback" else { throw ReviewFailure.invalid }
            try change("""
                UPDATE study_session SET phase='first',stage='feedback',selected_key=NULL,return_to='root',
                    revision=revision+1,updated_at=? WHERE slot=1
                """,[now.instant])
        }
    }

    private func restore() throws {
        guard let t = try token() else { return }
        guard let q = try Row.fetchOne(db,sql:"""
            SELECT q.*,c.paused FROM review_question q JOIN learning_card c ON c.id=q.card_id
            WHERE q.id=?
            """,arguments:[t.id]) else { throw ReviewFailure.invalid }
        let attempt = try first(t.id)
        let expired = q["issued_day"] as String != now.day
        if q["invalidated"] as Bool || q["paused"] as Bool || (expired && (attempt == nil || t.phase == "correction")) {
            try change("DELETE FROM study_session WHERE slot=1",[])
            if attempt == nil {
                try change("DELETE FROM review_question WHERE id=?",[t.id])
            }
        } else if t.phase == "correction" {
            guard attempt != nil else { throw ReviewFailure.invalid }
            if try correction(t.id) != nil { try endCorrection() }
        } else if attempt != nil && t.stage != "feedback" {
            try stage("feedback")
        } else if t.stage == "feedback" && attempt == nil { throw ReviewFailure.invalid }
    }

    private func schedule(_ used:Int) throws -> (Row?,Int) {
        let args:StatementArguments = ["day":now.day]
        let counts = try Row.fetchOne(db,sql:"""
            SELECT count(due_day) due,count(*)-count(due_day) unseen FROM learning_card
            WHERE paused=0 AND (last_day IS NULL OR due_day<=:day)
            """,arguments:args)
        guard let counts else { throw ReviewFailure.invalid }
        let due:Int = counts["due"], unseen:Int = counts["unseen"]
        let remaining = due + min(5-used,unseen)
        if remaining == 0 { return (nil,0) }
        let next = try Row.fetchOne(db,sql:"""
            SELECT * FROM learning_card WHERE paused=0 AND (last_day IS NULL OR due_day<=:day)
            ORDER BY due_day IS NULL,due_day,created_at,rowid LIMIT 1
            """,arguments:args)
        return (next,remaining)
    }

    private func source(_ id:String?) throws -> WordOrigin? {
        guard let id else { return nil }
        let origin = try WordOrigin.fetchOne(db,sql:"""
            SELECT o.*,coalesce(m.title,o.deleted_title,'来源暂不可用') title FROM occurrence o
            LEFT JOIN material m ON m.id=o.live_id WHERE o.id=?
            """,arguments:[id])
        guard let origin, origin.context.relative.slice(in:origin.sentence)?.utf8.elementsEqual(origin.surface.utf8) == true
        else { return nil }
        return origin
    }

    private func open(_ question:String, returning:String) throws {
        let phase = returning == "root" ? "first" : "correction"
        try change("""
            INSERT INTO study_session(slot,id,question_id,phase,stage,entry,return_to,updated_at)
            VALUES(1,?,?,?,'answering',?,?,?)
            """,[UUID().uuidString,question,phase,entry,returning,now.instant])
    }

    private func issue() throws {
        guard let card = try schedule(totals().used).0 else { return }
        let id:String = card["id"], rotation:Int = card["rotation"]
        let origins = try String.fetchAll(db,sql:"""
            SELECT occurrence_id FROM card_context WHERE card_id=? ORDER BY added_at,occurrence_id
            """,arguments:[id])
        let origin = try source(origins.isEmpty ? nil : origins[rotation % origins.count])
        let key = verifiedKey(origin,card:card)
        let json = key == nil ? nil : String(decoding:try JSONEncoder().encode(Self.choices),as:UTF8.self)
        let question = UUID().uuidString
        let category = card["last_day"] as String? == nil ? "fresh" : "due"
        let word:String = card["display_word"], meaning:String = card["meaning"]
        try change("""
            INSERT INTO review_question(id,card_id,occurrence_id,issued_day,issued_at,zone,category,mode,
              word,meaning,options,correct_key,rule_version) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,1)
            """,[question,id,origin?.id,now.day,now.instant,now.zone,category,
                 key == nil ? "recall" : "choice",word,meaning,json,key])
        try open(question,returning:"root")
    }

    private func question(_ id:String) throws -> (Row,Row,WordOrigin?) {
        guard let q = try Row.fetchOne(db,sql:"SELECT * FROM review_question WHERE id=? AND invalidated=0",arguments:[id]),
              q["rule_version"] as Int == 1,
              let c = try Row.fetchOne(db,sql:"SELECT * FROM learning_card WHERE id=? AND paused=0",arguments:[q["card_id"] as String]),
              c["meaning"] as String == q["meaning"] as String,
              c["display_word"] as String == q["word"] as String,
              !(q["meaning"] as String).trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
        else { throw ReviewFailure.changed }
        let origin = try source(q["occurrence_id"])
        if q["mode"] as String == "choice" {
            guard let json:String = q["options"],
                  try JSONDecoder().decode([QuizOption].self,from:Data(json.utf8)) == Self.choices,
                  let key = verifiedKey(origin,card:c), key == q["correct_key"] as String
            else { throw ReviewFailure.invalid }
        }
        return (q,c,origin)
    }

    private func localDate(_ key:String?) throws -> StudyDay? {
        guard let key else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate]
        formatter.timeZone = .gmt
        guard let date = formatter.date(from:key), StudyDay(date,zone:.gmt).ledgerKey == key
        else { throw ReviewFailure.invalid }
        return StudyDay(date,zone:.gmt)
    }

    private func settle(_ token:ReviewToken,_ rating:String?) throws {
        let redo = token.phase == "correction"
        let previous = try first(token.id)
        if redo {
            if try correction(token.id) != nil { return }
        } else if previous != nil { return }
        guard token == (try self.token()), token.stage != "feedback" else { throw ReviewFailure.changed }
        let (q,c,_) = try question(token.id)
        guard q["issued_day"] as String == now.day else { throw ReviewFailure.dayChanged }
        let choice = q["mode"] as String == "choice"
        let answer:String, good:Bool
        if choice {
            guard rating == nil, token.stage == "answering",
                  let key = try String.fetchOne(db,sql:"SELECT selected_key FROM study_session WHERE slot=1"),
                  Self.choices.contains(where:{ $0.id == key }) else { throw ReviewFailure.changed }
            answer = key
            good = key == q["correct_key"] as String
        } else {
            guard let rating, ["known","unknown"].contains(rating), token.stage == "revealed"
            else { throw ReviewFailure.changed }
            answer = rating
            good = rating == "known"
        }
        let id:String = c["id"]
        let last = try localDate(c["last_day"])
        let stats = try totals()
        var facts = [String:ReviewState.Attempt]()
        if let previous {
            facts[token.id] = ReviewState.Attempt(card:id,correct:previous["correct"])
        }
        var rules = ReviewState(day:now.date,totals:stats,attempts:facts)
        rules.cards[id] = ReviewCard(order:0,level:c["level"],last:last,due:try localDate(c["due_day"]),rotation:c["rotation"])
        if redo {
            guard rules.correct(token.id,on:now.date,success:good) == .applied else { throw ReviewFailure.changed }
            try change("INSERT INTO correction(question_id,answer,correct,answered_at,zone) VALUES(?,?,?,?,?)",
                       [token.id,answer,good,now.instant,now.zone])
            try change("UPDATE day_ledger SET corrected=corrected+1,correction_ok=correction_ok+? WHERE day=?",
                       [good,now.day])
            try endCorrection()
        } else {
            let fresh = q["category"] as String == "fresh"
            guard fresh == (last == nil),
                  rules.answer(token.id,card:id,on:now.date,correct:good,mode:choice ? .choice : .revealedRecall) == .applied,
                  let card = rules.cards[id], let due = card.due?.ledgerKey else { throw ReviewFailure.changed }
            try change("""
                INSERT INTO first_attempt(question_id,card_id,day,answered_at,zone,answer,correct,level_after,due_after,schedule_version)
                VALUES(?,?,?,?,?,?,?,?,?,1)
                """,[token.id,id,now.day,now.instant,now.zone,answer,good,card.level,due])
            try change("""
                UPDATE learning_card SET last_day=?,due_day=?,level=?,rotation=?,revision=revision+1
                WHERE id=? AND paused=0 AND revision=?
                """,[now.day,due,card.level,card.rotation,id,c["revision"] as Int])
            try db.execute(sql:"INSERT INTO day_ledger(day) VALUES(?) ON CONFLICT(day) DO NOTHING",arguments:[now.day])
            try change("""
                UPDATE day_ledger SET completed=completed+1,first_correct=first_correct+?,
                    fresh_used=fresh_used+?,self_rated=self_rated+? WHERE day=? AND (?=0 OR fresh_used<5)
                """,[good,fresh,!choice,now.day,fresh])
            try stage("feedback")
        }
    }

    private func quiz(_ t:ReviewToken) throws -> Quiz {
        let (q,c,origin) = try question(t.id)
        let options = q["mode"] as String == "choice" ? Self.choices : []
        let selected = try String.fetchOne(db,sql:"SELECT selected_key FROM study_session WHERE slot=1")
        let fact = t.stage == "feedback" ? try first(t.id) : nil
        let answer:String? = fact?["answer"]
        let response = answer.flatMap { key in
            options.isEmpty ? (key == "known" ? "认识" : "不认识") : options.first { $0.id == key }?.text
        }
        return Quiz(token:t,day:q["issued_day"],card:c["id"],word:q["word"],fresh:q["category"] as String == "fresh",
                    source:origin,options:options,meaning:t.stage == "answering" ? nil : q["meaning"],
                    selected:selected,response:response,due:fact?["due_after"],correct:fact?["correct"],
                    correction:fact == nil ? nil : try correction(t.id))
    }

    private func page(summary:Bool) throws -> ReviewPage {
        let stats = try totals()
        let current = try token()
        let active = current != nil
        let visible = summary ? nil : try current.map(quiz)
        let errors:[ReviewMistake]
        if visible == nil {
            let rows = try Row.fetchAll(db,sql:"""
                SELECT q.id,q.word,q.meaning,c.correct,q.mode,q.options,q.occurrence_id,a.answer,
                    (q.invalidated=0 AND l.paused=0 AND c.question_id IS NULL AND l.last_day=a.day) enabled
                FROM first_attempt a JOIN review_question q ON a.question_id=q.id
                JOIN learning_card l ON q.card_id=l.id LEFT JOIN correction c ON c.question_id=q.id
                WHERE a.day=? AND a.correct=0 ORDER BY a.answered_at,a.rowid
                """,arguments:[now.day])
            errors = try rows.map { row in
                // The current card may be paused or the origin moved. Read the immutable question.
                let key:String = row["answer"]
                let response:String
                if row["mode"] as String == "choice" {
                    guard let raw:String = row["options"],
                          let options = try? JSONDecoder().decode([QuizOption].self,from:Data(raw.utf8)),
                          options == Self.choices, let text = options.first(where:{ $0.id == key })?.text
                    else { throw ReviewFailure.invalid }
                    response = text
                } else {
                    guard key == "unknown" else { throw ReviewFailure.invalid }
                    response = "不认识"
                }
                return ReviewMistake(id:row["id"],word:row["word"],meaning:row["meaning"],
                    response:response,source:try source(row["occurrence_id"]),
                    corrected:row["correct"],enabled:!active && row["enabled"] as Bool)
            }
        } else { errors = [] }
        let warning = try Bool.fetchOne(db,sql:"SELECT EXISTS(SELECT 1 FROM learning_card WHERE last_day>?)",arguments:[now.day])
        let upcoming = try String.fetchOne(db,sql:"SELECT min(due_day) FROM learning_card WHERE paused=0 AND due_day>?",arguments:[now.day])
        let (next, remaining) = try schedule(stats.used)
        let last:String? = next?["last_day"]
        let actionTitle:String
        if let current {
            if current.stage == "feedback" { actionTitle = "继续查看反馈" }
            else if current.phase == "correction" { actionTitle = "继续订正" }
            else if current.stage == "revealed" { actionTitle = "继续自评" }
            else { actionTitle = "继续学习" }
        } else {
            actionTitle = last == nil ? "开始新学" : "开始复习"
        }
        return ReviewPage(day:now.day,totals:stats,quiz:visible,errors:errors,active:active,clockWarning:warning == true,
                          remaining:remaining,actionTitle:actionTitle,upcoming:upcoming)
    }

    func apply(_ action:ReviewAction) throws -> ReviewPage {
        switch action {
        case .summary:
            try restore()
            return try page(summary:true)
        case .start:
            try restore()
            if try token() == nil { try issue() }
        case .select(let t,let key):
            guard try token() == t, t.stage == "answering", Self.choices.contains(where:{ $0.id == key })
            else { throw ReviewFailure.changed }
            let (q,_,_) = try question(t.id)
            guard q["issued_day"] as String == now.day, q["mode"] as String == "choice" else { throw ReviewFailure.dayChanged }
            try stage("answering",selected:key)
        case .reveal(let t):
            guard try token() == t, t.stage == "answering" else { throw ReviewFailure.changed }
            let (q,_,_) = try question(t.id)
            guard q["issued_day"] as String == now.day, q["mode"] as String == "recall" else { throw ReviewFailure.dayChanged }
            try stage("revealed")
        case .answer(let t,let rating):
            try settle(t,rating)
        case .next(let t):
            guard try token() == t, t.stage == "feedback", try first(t.id) != nil else { throw ReviewFailure.changed }
            try change("DELETE FROM study_session WHERE slot=1",[])
            try issue()
        case .correct(let id,let t):
            guard try token() == t, t == nil || (t?.id == id && t?.stage == "feedback"),
                  let fact = try first(id), fact["day"] as String == now.day,
                  !(fact["correct"] as Bool), try correction(id) == nil else { throw ReviewFailure.changed }
            let (_,card,_) = try question(id)
            guard card["last_day"] as String? == now.day else { throw ReviewFailure.changed }
            if t != nil { try change("DELETE FROM study_session WHERE slot=1",[]) }
            try open(id,returning:t == nil ? "result" : "feedback")
        }
        return try page(summary:false)
    }
}
