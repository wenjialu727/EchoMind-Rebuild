import Foundation
import GRDB
import Observation
import Security

struct AdviceConsent: Equatable, Sendable {
    let notice: String
    let granted: Bool
    let generation: Int
    static let empty = Self(notice:"",granted:false,generation:0)
}

extension UserStore {
    private static let consentSQL = """
        INSERT INTO consent(task,notice_version,decision,generation,updated_at)
        VALUES('disambiguation',?,?,?,?)
        ON CONFLICT(task) DO UPDATE SET
          notice_version=excluded.notice_version, decision=excluded.decision,
          generation=excluded.generation, updated_at=excluded.updated_at
        WHERE consent.generation=?
        """

    private static func consent(_ db:Database) throws -> AdviceConsent {
        guard let row = try Row.fetchOne(db,sql:"SELECT * FROM consent WHERE task='disambiguation'") else {
            return .empty
        }
        let notice:String = row["notice_version"], state:String = row["decision"]
        let generation:Int = row["generation"]
        guard !notice.isEmpty, ["granted","revoked"].contains(state), generation > 0 else {
            throw Failure.invalidSchema
        }
        return AdviceConsent(notice:notice,granted:state == "granted",generation:generation)
    }

    func adviceConsent() throws -> AdviceConsent { try queue.read { try Self.consent($0) } }

    func changeConsent(from prior:AdviceConsent, notice:String, grant:Bool) throws -> AdviceConsent {
        try queue.write { db in
            let current = try Self.consent(db)
            if !grant && !current.granted { return current }
            guard !notice.isEmpty, prior == current, prior.generation < Int.max else { throw Failure.incompatible }
            let next = AdviceConsent(notice:notice,granted:grant,generation:prior.generation + 1)
            try db.execute(sql:Self.consentSQL,arguments:[
                notice,grant ? "granted" : "revoked",next.generation,Int64(Date().timeIntervalSince1970*1000),prior.generation
            ])
            guard db.changesCount == 1, try Self.consent(db) == next else { throw Failure.incompatible }
            return next
        }
    }
}

/// Only the system Keychain contains a saved API key. The database stores consent, never credentials.
@MainActor
struct AdviceVault {
    let fetch: () throws -> String?
    let store: (String) throws -> Void
    let remove: () throws -> Void

    static func clean(_ raw:String) -> String? {
        let value = raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard value.hasPrefix("sk-"), (16...256).contains(value.utf8.count),
              value.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") })
        else { return nil }
        return value
    }

    static let device: AdviceVault = {
        #if DEBUG && targetEnvironment(simulator)
        if AdviceDeployment.live {
            // Bind the test account to this disposable app installation, never to a user account.
            let install = URL(fileURLWithPath:NSHomeDirectory()).lastPathComponent
            return system(account:"deepseek-live-" + install)
        }
        #endif
        return system(account:"deepseek")
    }()

    #if DEBUG && targetEnvironment(simulator)
    static func consumeLiveFile(in support:URL) throws -> String? {
        let file = support.appendingPathComponent("echomind-live.key")
        let fm = FileManager.default
        guard fm.fileExists(atPath:file.path) else { return nil }
        let attrs = try fm.attributesOfItem(atPath:file.path)
        guard attrs[.type] as? FileAttributeType == .typeRegular else { throw Failure.inaccessible }
        let count = (attrs[.size] as? NSNumber)?.intValue ?? 0
        let data = (1...260).contains(count) ? try? Data(contentsOf:file) : nil
        try fm.removeItem(at:file)
        guard let data,let text = String(data:data,encoding:.ascii),
              let token = clean(text) else { throw Failure.inaccessible }
        return token
    }
    #endif

    static func system(account:String) -> AdviceVault {
        AdviceVault(fetch:{
            var query = try identity(account:account)
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var item:CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary,&item)
            if status == errSecItemNotFound { return nil }
            guard status == errSecSuccess,let data = item as? Data,
                  let text = String(data:data,encoding:.ascii),let token = clean(text) else { throw Failure.inaccessible }
            return token
        },store:{ key in
            let query = try identity(account:account)
            let attrs:[String:Any] = [
                kSecValueData as String:Data(key.utf8),
                kSecAttrAccessible as String:kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            ]
            let status = SecItemUpdate(query as CFDictionary,attrs as CFDictionary)
            if status == errSecItemNotFound {
                let item = query.merging(attrs) { _,new in new }
                guard SecItemAdd(item as CFDictionary,nil) == errSecSuccess else { throw Failure.inaccessible }
            } else if status != errSecSuccess { throw Failure.inaccessible }
        },remove:{
            let query = try identity(account:account)
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure.inaccessible }
        })
    }

    private enum Failure:Error { case inaccessible }
    private static func identity(account:String) throws -> [String:Any] {
        guard let bundle = Bundle.main.bundleIdentifier else { throw Failure.inaccessible }
        return [
            kSecClass as String:kSecClassGenericPassword,
            kSecAttrService as String:bundle + ".deepseek.byok",
            kSecAttrAccount as String:account,
            kSecAttrSynchronizable as String:false
        ]
    }
}

struct AdviceDeployment: Sendable {
    #if DEBUG && targetEnvironment(simulator)
    static func acceptsLive(_ args:[String],bundle:String?) -> Bool {
        bundle == "app.echomind.course.test" && args.contains("-EchoDeepSeekLive")
          && !args.contains("-EchoCourseFlow") && !args.contains("-EchoAIError") && !args.contains("-EchoPhotoTest")
    }
    static let live = acceptsLive(ProcessInfo.processInfo.arguments,bundle:Bundle.main.bundleIdentifier)
    #else
    static let live = false
    #endif

    static let approved: Self? = {
        #if DEBUG && targetEnvironment(simulator)
        if AdviceReplay.enabled {
            return URL(string:"https://echo-replay.invalid/v1/chat/completions").map {
                Self(url:$0,notice:"replay-d114-v1")
            }
        }
        #endif
        return URL(string:"https://api.deepseek.com/chat/completions").map {
            Self(url:$0,notice:"deepseek-byok-v1")
        }
    }()

    var replay:Bool { notice == "replay-d114-v1" }
    let url: URL
    let notice:String
    var verified:Bool {
        #if DEBUG && targetEnvironment(simulator)
        if replay { return AdviceReplay.enabled && url.absoluteString == "https://echo-replay.invalid/v1/chat/completions" }
        #endif
        return notice == "deepseek-byok-v1" && url.absoluteString == "https://api.deepseek.com/chat/completions"
    }

    @MainActor func session() -> String? {
        guard verified else { return nil }
        #if DEBUG && targetEnvironment(simulator)
        if replay { return "replay-only" }
        #endif
        return try? AdviceVault.device.fetch()
    }
}

@MainActor @Observable
final class AdviceAccess {
    static let shared = AdviceAccess(read:readStored,write:writeStored)

    private static func readStored() async throws -> AdviceConsent {
        try await StudyDatabase.shared.access { try $0.adviceConsent() }
    }

    private static func writeStored(_ old:AdviceConsent,_ version:String,_ grant:Bool) async throws -> AdviceConsent {
        try await StudyDatabase.shared.access { try $0.changeConsent(from:old,notice:version,grant:grant) }
    }

    private let vault:AdviceVault
    private(set) var hasKey = false
    private(set) var keyError:String?
    private let read: @MainActor () async throws -> AdviceConsent
    private let write: @MainActor (AdviceConsent,String,Bool) async throws -> AdviceConsent
    private(set) var record: AdviceConsent?
    private(set) var busy = false
    private(set) var revocationFailed = false
    private(set) var blockedSession = false
    @ObservationIgnored weak var reader: ReaderModel?

    init(read:@escaping @MainActor () async throws -> AdviceConsent,
         write:@escaping @MainActor (AdviceConsent,String,Bool) async throws -> AdviceConsent,
         vault:AdviceVault = .device) {
        self.vault = vault
        self.read = read
        self.write = write
    }

    func permits(_ version:String) -> Bool {
        !busy && !revocationFailed && !blockedSession && record?.granted == true && record?.notice == version
    }

    var serviceLabel: String {
        if blockedSession { return "请更换 API Key" }
        guard AdviceDeployment.approved?.verified == true else { return "未启用" }
        return AdviceDeployment.approved?.replay == true ? "测试回放" : (hasKey ? "已配置" : "未配置")
    }

    var consentLabel: String {
        if revocationFailed { return "撤回未保存" }
        if busy { return "正在核对" }
        guard let record else { return "状态不可读取" }
        guard record.granted else { return record.generation > 0 ? "已撤回" : "未授权" }
        guard let site = AdviceDeployment.approved, site.verified else { return "有历史授权" }
        return site.notice == record.notice ? "已授权" : "需重新确认"
    }

    func invalidateSession() {
        blockedSession = true
        reader?.cancelAdvice()
    }

    func reload() async {
        guard !busy && (!revocationFailed || record == nil) else { return }
        busy = true
        defer { busy = false }
        let next = try? await read()
        if record != next { reader?.cancelAdvice() }
        record = next
        if next?.granted == false { revocationFailed = false }
        refreshKey()
    }

    private func refreshKey() {
        guard AdviceDeployment.approved?.replay != true else { return }
        do {
            hasKey = try vault.fetch() != nil
            keyError = nil
        } catch {
            hasKey = false
            keyError = "无法读取钥匙串，请解锁设备后重试。"
        }
    }

    func saveKey(_ raw:String) async {
        guard let key = AdviceVault.clean(raw) else {
            keyError = "请检查 API Key 的长度、前缀和空格。"
            return
        }
        await changeKey(key)
    }

    func clearKey() async { await changeKey(nil) }

    #if DEBUG && targetEnvironment(simulator)
    private var startedLive = false
    func prepareLiveAccount() async {
        guard AdviceDeployment.live,!startedLive else { return }
        startedLive = true
        do {
            let support = try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,
                                                      appropriateFor:nil,create:true)
            guard let token = try AdviceVault.consumeLiveFile(in:support) else { return }
            await reload()
            await saveKey(token)
            if keyError != nil { invalidateSession() }
        } catch {
            invalidateSession()
        }
    }
    #endif

    private func changeKey(_ token:String?) async {
        guard !busy,AdviceDeployment.approved?.replay != true else { return }
        busy = true
        defer { busy = false }
        reader?.cancelAdvice()
        // A crash between operations must never let a replacement credential inherit consent.
        do {
            guard let old = record else { throw URLError(.cannotOpenFile) }
            if old.granted {
                record = try await write(old,old.notice,false)
            }
            revocationFailed = false
        } catch {
            revocationFailed = true
            keyError = "授权记录更新失败，请重试。"
            if token != nil { return }
        }
        do {
            if let token { try vault.store(token) } else { try vault.remove() }
            guard try vault.fetch() == token else { throw URLError(.cannotWriteToFile) }
            hasKey = token != nil
            blockedSession = false
            if !revocationFailed { keyError = nil }
        } catch {
            refreshKey()
            keyError = token == nil ? "未能确认清除，请重试。" : "保存失败，请检查设备钥匙串。"
        }
    }

    func grant(_ version:String,expected:AdviceConsent) async {
        guard !busy, !revocationFailed, !blockedSession, expected == record, !permits(version) else { return }
        busy = true
        defer { busy = false }
        record = try? await write(expected,version,true)
    }

    func revoke() async {
        guard !busy,let old = record,old.granted else { return }
        busy = true
        reader?.cancelAdvice()
        defer { busy = false }
        do {
            record = try await write(old,old.notice,false)
            revocationFailed = false
        } catch {
            revocationFailed = true
        }
    }
}
