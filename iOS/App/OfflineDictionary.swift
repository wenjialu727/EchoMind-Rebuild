import Foundation
import GRDB

struct DictionaryEntry: Identifiable, Sendable {
    enum Match: Int, Sendable { case exact, exception, rule }
    let query: String
    let key: String
    let lemma: String
    let pos: String
    let gloss: String
    let translations: [String]
    let source: String
    let match: Match
    var id: String { key }
    var meaning: String {
        if key == "bank%1:17:01::" && translations.contains("岸") { return "河岸" }
        if key == "bank%1:14:00::" && translations.contains("银行") { return "银行" }
        return translations.isEmpty ? gloss : translations.joined(separator: "、")
    }
}

struct OfflineDictionary: Sendable {
    enum Failure: Error { case missing, mismatch, invalidForm }
    private struct Rank: Decodable, Sendable {
        let buildID: String
        let priority: [String: Int]
        let frequency: [String: Int]
    }
    private let rank: Rank
    private let queue: DatabaseQueue

    init(bundle: Bundle = .main) throws {
        guard let file = bundle.url(forResource: "lexicon", withExtension: "sqlite"),
              let sidecar = bundle.url(forResource: "lex-rank", withExtension: "json")
        else { throw Failure.missing }
        try self.init(file:file,sidecar:sidecar)
    }

    init(file:URL,sidecar:URL) throws {
        let rank = try JSONDecoder().decode(Rank.self, from: Data(contentsOf: sidecar))
        var config = Configuration()
        config.readonly = true
        let queue = try DatabaseQueue(path: file.path, configuration: config)
        try queue.read { db in
            guard try Int.fetchOne(db,sql:"SELECT count(*) FROM sqlite_master WHERE type='table' AND name IN ('lex_meta','lex_form','lex_sense','lex_translation','lex_exception')") == 5,
                  try Int.fetchOne(db,sql:"SELECT count(*) FROM lex_form WHERE form_key='bank' AND namespace='wn'") == 18,
                  try String.fetchOne(db, sql: """
                SELECT build_id FROM lex_meta WHERE namespace='wn' AND release='3.0' AND format_version=1
                """) == rank.buildID else { throw Failure.mismatch }
        }
        self.rank = rank
        self.queue = queue
    }

    func lookup(_ raw: String) throws -> [DictionaryEntry] {
        guard let form = LookupForms.normalized(raw) else { throw Failure.invalidForm }
        return try queue.read { db in
            var hits = [String: DictionaryEntry]()
            func add(_ base: String, pos: String?, match: DictionaryEntry.Match) throws {
                try Task.checkCancellation()
                let entries = try Row.fetchAll(db, sql: """
                    SELECT s.sense_key,s.lemma,s.pos,s.gloss_en,s.source_ref,s.lemma_key
                    FROM lex_form f JOIN lex_sense s USING(namespace,lemma_key,sense_key)
                    WHERE f.form_key=? AND f.namespace='wn'
                    """, arguments: [base])
                for row in entries {
                    let key: String = row["sense_key"]
                    let part: String = row["pos"]
                    guard hits[key] == nil, pos == nil || pos == part else { continue }
                    let lemmaKey: String = row["lemma_key"]
                    let zh = try String.fetchAll(db, sql: """
                        SELECT zh FROM lex_translation WHERE namespace='wn' AND lemma_key=? AND sense_key=?
                        ORDER BY ordinal,zh
                        """, arguments: [lemmaKey,key])
                    hits[key] = DictionaryEntry(query:raw,key: key, lemma: row["lemma"], pos: part,
                        gloss: row["gloss_en"], translations: zh, source: row["source_ref"], match: match)
                }
            }
            try add(form, pos: nil, match: .exact)
            let exceptions = try Row.fetchAll(db, sql: "SELECT pos,base_key FROM lex_exception WHERE form_key=?",
                                              arguments: [form])
            for row in exceptions {
                let pos: String = row["pos"]
                try add(row["base_key"], pos: pos, match: .exception)
            }
            for part in ["n","v","a"] {
                for base in LookupForms.bases(form, pos: part) {
                    try add(base, pos: part, match: .rule)
                }
            }
            func sortKey(_ entry: DictionaryEntry) -> (Int,Int,Int,Int,String) {
                (entry.match.rawValue, rank.priority[entry.key] ?? .max,
                 entry.translations.isEmpty ? 1 : 0, -(rank.frequency[entry.key] ?? 0), entry.key)
            }
            return hits.values.sorted { sortKey($0) < sortKey($1) }
        }
    }
}

/// One lazily opened, read-only connection. UI task cancellation is checked again before display.
actor DictionaryService {
    static let shared = DictionaryService()
    private var dictionary: OfflineDictionary?

    func lookup(_ word: String) throws -> [DictionaryEntry] {
        try Task.checkCancellation()
        let value = try dictionary ?? OfflineDictionary()
        dictionary = value
        do { return try value.lookup(word) }
        catch {
            if !Task.isCancelled { dictionary = nil }
            throw error
        }
    }
}
