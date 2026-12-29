import Foundation

struct StoreLayout: Sendable {
    enum Route { case open, create }
    enum Failure: Error { case traces, capacity, invalid }
    let root: URL
    private var folder: URL { root.appendingPathComponent("Store",isDirectory: true) }
    var live: URL { folder.appendingPathComponent("user.sqlite") }

    static func route(_ entries: [String]) throws -> Route {
        if entries.contains("Store") { return .open }
        // Staging directories have never been made available for user writes.
        guard entries.allSatisfy({ $0.hasPrefix(".install-") && UUID(uuidString: String($0.dropFirst(9))) != nil })
        else { throw Failure.traces }
        return .create
    }

    static func requireSpace(_ bytes: Int64?) throws {
        guard let bytes, bytes >= 8 * 1024 * 1024 else { throw Failure.capacity }
    }

    /// Run on the sole database owner. The closure must close and verify all connections before returning.
    func prepare(available: () throws -> Int64?, build: (URL) throws -> Void) throws -> URL {
        let fm = FileManager.default
        let names = try fm.contentsOfDirectory(atPath: root.path)
        let marker = root.appendingPathComponent("installed")
        if try Self.route(names) == .create {
            try Self.requireSpace(available())
            let stage = root.appendingPathComponent(".install-" + UUID().uuidString, isDirectory: true)
            try fm.createDirectory(at: stage, withIntermediateDirectories: false)
            let candidate = stage.appendingPathComponent("user.sqlite")
            try build(candidate)
            guard try candidate.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
            else { throw Failure.invalid }
            // Same parent and volume. Never replace an existing destination.
            try fm.moveItem(at: stage, to: folder)
        }
        guard try folder.resourceValues(forKeys: [.isDirectoryKey,.isSymbolicLinkKey]).isDirectory == true,
              try folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true,
              try live.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true,
              try live.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true
        else { throw Failure.traces }
        if !names.contains("installed") {
            try Data("installed".utf8).write(to: marker, options: .withoutOverwriting)
        }
        return live
    }
}

struct DailySummary: Sendable, Equatable {
    let total, due, fresh, completed, used, right, fixed, corrected: Int

    init?(total: Int, due: Int, unseen: Int, completed: Int = 0, used: Int = 0,
          right: Int = 0, fixed: Int = 0, corrected: Int = 0) {
        guard total >= 0, due >= 0, due <= total, unseen >= 0, unseen <= total - due,
              completed >= 0, used >= 0, used <= min(5,completed), right >= 0, right <= completed,
              fixed >= 0, fixed <= completed - right, corrected >= 0, corrected <= fixed else { return nil }
        self.total = total
        self.due = due
        fresh = min(5 - used,unseen)
        self.completed = completed
        self.used = used
        self.right = right
        self.fixed = fixed
        self.corrected = corrected
    }
}
