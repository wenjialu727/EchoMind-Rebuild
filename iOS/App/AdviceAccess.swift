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

/// A release must explicitly pin the reviewed destination and notice. No user-entered URL.
struct AdviceDeployment: Sendable {
    // A private simulator may reach only a locally trusted HTTPS relay.
    static let course: Self? = URL(string:"https://127.0.0.1:18443/v1/disambiguations").map {
        Self(url:$0,notice:"tj-d114-v1",recipient:"本机代理 → 同济大学人工智能服务平台",
             region:"部署区域待校方确认",retentionAndTraining:"平台留存及训练政策待核实，仅限公开样句。禁止发送私人材料。",
             cost:"消耗同济套餐积分，按模型用量结算。")
    }
    static let approved: Self? = {
        #if DEBUG && targetEnvironment(simulator)
        if AdviceReplay.enabled {
            return URL(string:"https://echo-replay.invalid/v1/disambiguations").map {
                Self(url:$0,notice:"replay-d114-v1",recipient:"测试回放",region:"模拟器本机",
                     retentionAndTraining:"使用已核验的公开样文结果，不连接在线模型。",cost:"不发送数据，不消耗积分。")
            }
        }
        #endif
        #if DEBUG && targetEnvironment(simulator) && ECHO_TONGJI_DEMO
        return course
        #else
        return nil
        #endif
    }()

    var replay:Bool { notice == "replay-d114-v1" }
    let url: URL
    let notice, recipient, region, retentionAndTraining, cost:String

    var verified:Bool {
        url.scheme == "https" && url.host != nil && url.user == nil && url.password == nil &&
        url.query == nil && url.fragment == nil && url.path == "/v1/disambiguations" &&
        [notice,recipient,region,retentionAndTraining,cost].allSatisfy { !$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }
    }

    // Provision only the time-limited, endpoint-scoped token via an approved device channel.
    func session() -> String? {
        #if DEBUG && targetEnvironment(simulator)
        if replay && AdviceReplay.enabled { return "replay-only" }
        #endif
        guard verified,let bundle = Bundle.main.bundleIdentifier else { return nil }
        let query:[String:Any] = [
            kSecClass as String:kSecClassGenericPassword, kSecAttrService as String:bundle + ".disambiguation",
            kSecAttrAccount as String:notice, kSecReturnData as String:true, kSecMatchLimit as String:kSecMatchLimitOne,
            kSecAttrAccessible as String:kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary,&item) == errSecSuccess,
              let data = item as? Data, let token = String(data:data,encoding:.ascii),
              (43...128).contains(token.count),
              token.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }) else { return nil }
        return token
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

    private let read: @MainActor () async throws -> AdviceConsent
    private let write: @MainActor (AdviceConsent,String,Bool) async throws -> AdviceConsent
    private(set) var record: AdviceConsent?
    private(set) var busy = false
    private(set) var revocationFailed = false
    private(set) var blockedSession = false
    @ObservationIgnored weak var reader: ReaderModel?

    init(read:@escaping @MainActor () async throws -> AdviceConsent,
         write:@escaping @MainActor (AdviceConsent,String,Bool) async throws -> AdviceConsent) {
        self.read = read
        self.write = write
    }

    func permits(_ version:String) -> Bool {
        !busy && !revocationFailed && !blockedSession && record?.granted == true && record?.notice == version
    }

    var serviceLabel: String {
        if blockedSession { return "会话已失效" }
        guard AdviceDeployment.approved?.verified == true else { return "未启用" }
        return AdviceDeployment.approved?.replay == true ? "测试回放" : "按需连接"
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
        guard !busy && !revocationFailed else { return }
        busy = true
        defer { busy = false }
        let next = try? await read()
        if record != next { reader?.cancelAdvice() }
        record = next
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
