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
        if exists {
            try queue.read { db in
                guard try db.tableExists("grdb_migrations"),
                      try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations") == [name]
                else { throw Failure.incompatible }
                try Self.validate(db)
            }
        } else {
            var migrator = DatabaseMigrator()
            migrator.registerMigration(name) { db in
                try db.execute(sql: sql)
                try Self.validate(db)
                guard try Row.fetchOne(db, sql: "PRAGMA foreign_key_check") == nil else {
                    throw Failure.invalidSchema
                }
            }
            try migrator.migrate(queue)
        }
        self.queue = queue
    }

    private static func validate(_ db: Database) throws {
        let names = try String.fetchAll(db, sql: """
            SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'
            """)
        guard Set(names).subtracting(["grdb_migrations"]) == tables else { throw Failure.invalidSchema }
    }
}
