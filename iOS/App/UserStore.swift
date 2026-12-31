import Foundation
import GRDB

/// A caller may opt in to creation only after confirming first install.
/// Never try to repair an existing or newer file by replacing it.
struct UserStore: Sendable {
    enum Failure: Error { case missing, incompatible, invalidSchema, missingResource }
    let queue: DatabaseQueue

    private static let tables: Set<String> = [
        "asset","draft","material","material_version","learning_card","occurrence","card_context",
        "review_question","study_session","first_attempt","correction","day_ledger","consent","operation_receipt"
    ]

    init(file: URL, allowCreation: Bool = false, bundle: Bundle = .main) throws {
        let manager = FileManager.default
        let exists = manager.fileExists(atPath: file.path)
        if !exists {
            let leftovers = ["-wal","-shm","-journal"].contains { manager.fileExists(atPath: file.path + $0) }
            guard allowCreation, !leftovers else { throw Failure.missing }
        }
        guard let path = bundle.url(forResource: "001_initial", withExtension: "sql")
        else { throw Failure.missingResource }
        let sql = try String(contentsOf: path, encoding: .utf8)
        var config = Configuration()
        config.foreignKeysEnabled = true
        config.busyMode = .timeout(5)
        config.prepareDatabase { db in
            guard try Int.fetchOne(db, sql: "PRAGMA foreign_keys") == 1 else { throw Failure.invalidSchema }
        }

        let queue = try DatabaseQueue(path: file.path, configuration: config)
        let name = "001_initial"
        let voice = "002_voice"
        guard let next = bundle.url(forResource:voice,withExtension:"sql") else { throw Failure.missingResource }
        let upgrade = try String(contentsOf:next,encoding:.utf8)
        // Compare exact pre-upgrade metadata before allowing a migration of existing data.
        let reference = try DatabaseQueue()
        try reference.write { try $0.execute(sql:sql) }
        let original = try reference.read { try Self.schema($0) }
        try reference.write { try $0.execute(sql:upgrade) }
        let current = try reference.read { try Self.schema($0) }
        if exists {
            try queue.read { db in
                guard try db.tableExists("grdb_migrations") else { throw Failure.incompatible }
                let history = try String.fetchAll(db,sql:"SELECT identifier FROM grdb_migrations ORDER BY rowid")
                guard history == [name] || history == [name,voice] else { throw Failure.incompatible }
                guard try Self.schema(db) == (history.count == 1 ? original : current) else { throw Failure.invalidSchema }
            }
        }
        var migrator = DatabaseMigrator()
        migrator.registerMigration(name) { db in
            try db.execute(sql:sql)
            try Self.validate(db)
        }
        // GRDB suspends FK actions during the rebuild and checks them before committing.
        migrator.registerMigration(voice, foreignKeyChecks:.deferred) { db in
            try db.execute(sql:upgrade)
            guard try Self.schema(db) == current, try Row.fetchOne(db,sql:"PRAGMA foreign_key_check") == nil else {
                throw Failure.invalidSchema
            }
        }
        try migrator.migrate(queue)
        guard try queue.read({ try Self.schema($0) }) == current else { throw Failure.invalidSchema }
        self.queue = queue
    }

    private static func schema(_ db: Database) throws -> [String] {
        try String.fetchAll(db, sql: """
            SELECT sql FROM sqlite_master WHERE sql IS NOT NULL AND name NOT GLOB 'sqlite_*'
                AND name <> 'grdb_migrations' ORDER BY type, name
            """).map { $0.replacingOccurrences(of: "\r\n", with: "\n") }
    }

    static func installed(in root: URL) throws -> UserStore {
        let layout = StoreLayout(root: root)
        let file = try layout.prepare(available: {
            let attrs = try FileManager.default.attributesOfFileSystem(forPath: root.path)
            return (attrs[.systemFreeSize] as? NSNumber)?.int64Value
        }) { candidate in
            let initial = try UserStore(file: candidate, allowCreation: true)
            try initial.queue.close()
            let verified = try UserStore(file: candidate)
            try verified.queue.read { db in
                guard try String.fetchAll(db, sql: "PRAGMA integrity_check") == ["ok"],
                      try Row.fetchOne(db, sql: "PRAGMA foreign_key_check") == nil else {
                    throw Failure.invalidSchema
                }
            }
            try verified.queue.close()
        }
        return try UserStore(file: file)
    }

    private static func validate(_ db: Database) throws {
        let names = try String.fetchAll(db, sql: """
            SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'
            """)
        guard Set(names).subtracting(["grdb_migrations"]) == tables else { throw Failure.invalidSchema }
    }
}
