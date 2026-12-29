import Foundation
import CryptoKit
import GRDB

struct ReadingBook: Sendable {
    let doc: TextDocument
    let revision, anchor: Int
    let state: String
    let marks: [SourcePosition:String]
    var audioKey: String? = nil
    var listening: Bool { audioKey != nil }
    var preview: Bool { doc.id == "D114" || doc.id == "A01" }
    static var audioSample: ReadingBook? {
        let pair = ListeningResource.active
        guard let text = pair?.transcript ?? sample?.doc.body else { return nil }
        let doc = TextDocument(id:"A01",title:"听力体验 · " + ListeningResource.title,body:text,source:"sample",version:1)
        return ReadingBook(doc:doc,revision:0,anchor:0,state:"preview",marks:[:],audioKey:pair?.key ?? "A01-v1")
    }
    static var sample: ReadingBook? {
        guard let sample = ReadingSample.load() else { return nil }
        let doc = TextDocument(id:"D114",title:"河边的一天",body:sample.lines.joined(separator:"\n\n"),source:"sample",version:1)
        return ReadingBook(doc:doc,revision:0,anchor:0,state:"preview",marks:[:])
    }
}

enum WordChoice: Sendable { case lex(DictionaryEntry), personal(String) }
enum LearningFailure: Error { case changed, invalid, otherSense, unavailable }

struct SavedWord: Sendable {
    let cardID: String
    let book: ReadingBook
    let added: Bool
}

struct WordOrigin: FetchableRecord, Decodable, Identifiable, Sendable {
    let id, origin_id, sentence, surface, title, source_kind: String
    let version_no, sentence_start, word_start, word_length: Int
    let live_id: String?
    var word: TextRange { TextRange(start:word_start,length:word_length) }
    var context: ReadingContext {
        ReadingContext(position:SourcePosition(material:origin_id,version:version_no,range:word),
                       start:sentence_start,sentence:sentence,surface:surface)
    }
}

struct CardInfo: Sendable {
    let stamp: CardStamp
    let word, meaning, kind: String
    let level: Int
    let due: String?
    let paused: Bool
    let sources: [WordOrigin]
}
struct PastText: Sendable {
    let body: String
    let current: Int
    let word: TextRange
}

private enum LearningSQL {
    static let checkpoint = """
        UPDATE material SET anchor_u16=:anchor,revision=revision+1,updated_at=:now
        WHERE id=:mid AND current_no=:version AND revision=:rev AND kind='reading' AND state='active'
        """
    static let playback = """
        UPDATE material SET play_ms=:anchor,revision=revision+1,updated_at=:now
        WHERE id=:mid AND current_no=:version AND revision=:rev AND kind='listening' AND state='active'
        """
    static let changeState = """
        UPDATE material SET state=:state,revision=revision+1,updated_at=:now
        WHERE id=:mid AND current_no=:version AND revision=:rev AND state<>:state
        """
    static let occurrence = """
        INSERT INTO occurrence(id,origin_id,version_no,live_id,live_no,source_kind,sentence,
                               sentence_start,word_start,word_length,surface,created_at)
        VALUES (:oid,:mid,:version,:mid,:version,(SELECT kind FROM material WHERE id=:mid),:sentence,:line,:start,:length,:surface,:now)
        """
    static let link = """
        INSERT INTO card_context(card_id,occurrence_id,added_at) VALUES(:card,:oid,:now)
        ON CONFLICT(card_id,occurrence_id) DO NOTHING
        """
    static let collectReceipt = """
        INSERT INTO operation_receipt(operation_id,kind,material_id,card_id,result_no,committed_at)
        VALUES(:op,'collect',:mid,:card,:version,:now)
        """
    static let replay = """
        SELECT card_id,material_id FROM operation_receipt WHERE operation_id=:op AND kind='collect'
        """
    static let sources = """
        SELECT o.*,coalesce(m.title,o.deleted_title,'来源暂不可用') AS title FROM card_context c
        JOIN occurrence o ON o.id=c.occurrence_id LEFT JOIN material m ON m.id=o.live_id
        WHERE c.card_id=:card ORDER BY c.added_at DESC,o.id
        """
    static let original = """
        SELECT v.body,m.current_no FROM occurrence o JOIN material_version v
        ON o.live_id=v.material_id AND o.live_no=v.no JOIN material m ON m.id=o.live_id
        WHERE o.id=:oid AND o.origin_id=:mid AND o.version_no=:version
        """
}

extension UserStore {
    private static var instant: Int64 { Int64(Date().timeIntervalSince1970*1000) }

    private static func book(_ id:String, db:Database) throws -> ReadingBook {
        guard let doc = try TextDocument.fetchOne(db,sql:"""
            SELECT m.id,m.title,m.source,v.body,v.no AS version FROM material m
            JOIN material_version v ON m.id=v.material_id AND v.no=m.current_no WHERE m.id=?
            """,arguments:[id]),
              let row = try Row.fetchOne(db,sql:"SELECT state,revision,anchor_u16,play_ms,audio_key FROM material WHERE id=?",arguments:[id])
        else { throw LearningFailure.unavailable }
        let key:String? = row["audio_key"]
        let anchor: Int = row[key == nil ? "anchor_u16":"play_ms"] ?? 0
        guard key != nil || anchor == 0 || ReadingMeter.percent(doc.body,anchor:anchor) != nil else { throw LearningFailure.invalid }
        let occurrences = try Row.fetchAll(db,sql:"""
            SELECT o.word_start,o.word_length,o.surface FROM occurrence o
            WHERE live_id=? AND live_no=? AND EXISTS(SELECT 1 FROM card_context c WHERE c.occurrence_id=o.id)
            """,arguments:[id,doc.version])
        var marks = [SourcePosition:String]()
        for item in occurrences {
            let range = TextRange(start:item["word_start"],length:item["word_length"])
            marks[SourcePosition(material:id,version:doc.version,range:range)] = item["surface"]
        }
        return ReadingBook(doc:doc,revision:row["revision"],anchor:anchor,state:row["state"],marks:marks,audioKey:key)
    }

    func reloadBook(_ id:String) throws -> ReadingBook { try queue.read { try Self.book(id,db:$0) } }

    func openBook(_ requested:String?) throws -> ReadingBook {
        try queue.write { db in
            let audio = requested == "A01"
            let sample = try (audio ? nil : requested) ?? String.fetchOne(db,sql:"SELECT id FROM material WHERE sample_key=?",arguments:[audio ? ListeningResource.sampleKey:"D114"])
            guard let id = sample else {
                guard let preview = (audio ? ReadingBook.audioSample : ReadingBook.sample) else { throw LearningFailure.unavailable }
                return preview
            }
            let current = try Self.book(id,db:db)
            if current.state == "done" { return current }
            let now = Self.instant
            try db.execute(sql:"""
                UPDATE material SET state='active',last_opened_at=?,updated_at=?,revision=revision+1
                WHERE id=? AND revision=? AND current_no=?
                """,arguments:[now,now,id,current.revision,current.doc.version])
            guard db.changesCount == 1 else { throw LearningFailure.changed }
            return try Self.book(id,db:db)
        }
    }

    func checkpoint(_ value:ReadingBook,anchor:Int) throws -> ReadingBook {
        guard value.state == "active", anchor >= 0, value.listening || ReadingMeter.percent(value.doc.body,anchor:anchor) != nil
        else { throw LearningFailure.invalid }
        return try queue.write { db in
            try db.execute(sql:value.listening ? LearningSQL.playback : LearningSQL.checkpoint,arguments:["anchor":anchor,"now":Self.instant,
                "mid":value.doc.id,"version":value.doc.version,"rev":value.revision])
            guard db.changesCount == 1 else { throw LearningFailure.changed }
            return try Self.book(value.doc.id,db:db)
        }
    }

    func completion(_ value:ReadingBook,done:Bool) throws -> ReadingBook {
        guard value.state == (done ? "active" : "done") else { throw LearningFailure.changed }
        return try queue.write { db in
            try db.execute(sql:LearningSQL.changeState,arguments:["state":done ? "done":"active","now":Self.instant,
                "mid":value.doc.id,"version":value.doc.version,"rev":value.revision])
            guard db.changesCount == 1 else { throw LearningFailure.changed }
            return try Self.book(value.doc.id,db:db)
        }
    }

    private static func resolve(_ input:ReadingBook, db:Database, now:Int64) throws -> String {
        if !input.preview { return input.doc.id }
        let expected = input.listening ? ReadingBook.audioSample : ReadingBook.sample
        guard expected?.doc == input.doc, expected?.audioKey == input.audioKey else { throw LearningFailure.changed }
        let sampleKey = input.listening ? ListeningResource.sampleKey : input.doc.id
        if let id = try String.fetchOne(db,sql:"SELECT id FROM material WHERE sample_key=?",arguments:[sampleKey]) { return id }
        let id = UUID().uuidString
        let digest = SHA256.hash(data:Data(TextInput(title:"",body:input.doc.body).canonical.utf8))
            .map { String(format:"%02x",$0) }.joined()
        if input.listening {
            try db.execute(sql:"""
                INSERT INTO material(id,kind,source,sample_key,title,current_no,state,audio_key,play_ms,last_opened_at,created_at,updated_at)
                VALUES(?,'listening','sample',?,?,1,'active',?,0,?,?,?)
                """,arguments:[id,sampleKey,input.doc.title,input.audioKey,now,now,now])
        } else {
        try db.execute(sql:"""
            INSERT INTO material(id,kind,source,sample_key,title,current_no,state,anchor_u16,last_opened_at,created_at,updated_at)
            VALUES(?,'reading','sample','D114',?,1,'active',0,?,?,?)
            """,arguments:[id,input.doc.title,now,now,now])
        }
        try db.execute(sql:"INSERT INTO material_version VALUES (?,1,?,?,?)",arguments:[id,input.doc.body,digest,now])
        return id
    }

    static func resolveCard(_ choice:WordChoice,surface:String,now:Int64,db:Database) throws -> String {
        let id = UUID().uuidString
        switch choice {
        case .lex(let entry):
            guard entry.query.utf8.elementsEqual(surface.utf8), !entry.meaning.isEmpty,
                  let lemma = LookupForms.normalized(entry.lemma), !entry.key.isEmpty else { throw LearningFailure.invalid }
            if let existing = try String.fetchOne(db,sql:"""
                SELECT id FROM learning_card WHERE kind='dictionary' AND namespace='wn' AND lemma_key=? AND sense_key=?
                """,arguments:[lemma,entry.key]) { return existing }
            try db.execute(sql:"""
                INSERT INTO learning_card(id,kind,namespace,lemma_key,sense_key,lex_release,display_word,search_key,
                                          pos,meaning,gloss_en,created_at,last_saved_at)
                VALUES (?,'dictionary','wn',?,?,'3.0',?,?,?,?,?,?,?)
                """,arguments:[id,lemma,entry.key,entry.lemma,entry.lemma.lowercased(),entry.pos,entry.meaning,entry.gloss,now,now])
        case .personal(let raw):
            guard let meaning = LookupGuard.meaning(raw) else { throw LearningFailure.invalid }
            try db.execute(sql:"""
                INSERT INTO learning_card(id,kind,display_word,search_key,meaning,created_at,last_saved_at)
                VALUES (?,'personal',?,?,?,?,?)
                """,arguments:[id,surface,surface.lowercased(),meaning,now,now])
        }
        return id
    }

    func collect(_ input:ReadingBook,word:TextRange,choice:WordChoice,op:String,separate:Bool = false) throws -> SavedWord {
        let doc = input.doc
        let index = ReadingIndex(text:doc.body,material:doc.id,version:doc.version)
        guard !op.isEmpty,let context = index.context(word) else { throw LearningFailure.invalid }
        return try queue.write { db in
            if let row = try Row.fetchOne(db,sql:LearningSQL.replay,arguments:["op":op]) {
                guard let card:String = row["card_id"],let mid:String = row["material_id"] else { throw LearningFailure.changed }
                return SavedWord(cardID:card,book:try Self.book(mid,db:db),added:false)
            }
            let now = Self.instant
            let id = try Self.resolve(input,db:db,now:now)
            let actual = try Self.book(id,db:db).doc
            guard actual.version == doc.version, actual.body.utf8.elementsEqual(doc.body.utf8) else { throw LearningFailure.changed }
            let card = try Self.resolveCard(choice,surface:context.surface,now:now,db:db)
            let oid: String
            if let row = try Row.fetchOne(db,sql:"""
                SELECT * FROM occurrence WHERE origin_id=? AND version_no=? AND word_start=? AND word_length=?
                """,arguments:[id,doc.version,word.start,word.length]) {
                let stored:String = row["sentence"]
                let form:String = row["surface"]
                let line:Int = row["sentence_start"]
                let live:String? = row["live_id"]
                guard live == id, line == context.start,stored.utf8.elementsEqual(context.sentence.utf8),
                      form.utf8.elementsEqual(context.surface.utf8) else { throw LearningFailure.changed }
                oid = row["id"]
                let cards = try String.fetchAll(db,sql:"SELECT card_id FROM card_context WHERE occurrence_id=?",arguments:[oid])
                if !cards.isEmpty && !cards.contains(card) && !separate { throw LearningFailure.otherSense }
            } else {
                oid = UUID().uuidString
                try db.execute(sql:LearningSQL.occurrence,arguments:["oid":oid,"mid":id,"version":doc.version,
                    "sentence":context.sentence,"line":context.start,"start":word.start,"length":word.length,
                    "surface":context.surface,"now":now])
            }
            try db.execute(sql:LearningSQL.link,arguments:["card":card,"oid":oid,"now":now])
            let added = db.changesCount == 1
            if added {
                try db.execute(sql:"UPDATE learning_card SET last_saved_at=?,revision=revision+1 WHERE id=?",arguments:[now,card])
            }
            try db.execute(sql:LearningSQL.collectReceipt,arguments:["op":op,"mid":id,"card":card,"version":doc.version,"now":now])
            return SavedWord(cardID:card,book:try Self.book(id,db:db),added:added)
        }
    }

    func card(_ id:String) throws -> CardInfo {
        try queue.read { db in
            guard let row = try Row.fetchOne(db,sql:"SELECT * FROM learning_card WHERE id=?",arguments:[id])
            else { throw LearningFailure.unavailable }
            let sources = try WordOrigin.fetchAll(db,sql:LearningSQL.sources,arguments:["card":id])
            return CardInfo(stamp:try Self.cardStamp(id,db),word:row["display_word"],meaning:row["meaning"],kind:row["kind"],level:row["level"],
                            due:row["due_day"],paused:row["paused"],sources:sources)
        }
    }

    func history(_ origin:WordOrigin) throws -> PastText {
        try queue.read { db in
            guard origin.live_id == origin.origin_id,
                  let row = try Row.fetchOne(db,sql:LearningSQL.original,arguments:["oid":origin.id,
                    "mid":origin.origin_id,"version":origin.version_no]) else { throw LearningFailure.unavailable }
            let body:String = row["body"]
            let index = ReadingIndex(text:body,material:origin.origin_id,version:origin.version_no)
            guard origin.context.verifies(index) else { throw LearningFailure.changed }
            return PastText(body:body,current:row["current_no"],word:origin.word)
        }
    }
}
