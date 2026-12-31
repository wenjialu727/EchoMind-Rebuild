import Foundation
import GRDB
import CryptoKit
import AVFoundation

struct VoiceAsset: Sendable {
    let media: Data
    let timeline: VoiceTimeline
    static func digest(_ data:Data) -> String {
        SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined()
    }

    static func duration(_ data:Data) throws -> Int {
        guard (1...VoiceTimeline.maxBytes).contains(data.count) else { throw VoiceError.limit }
        let player = try AVAudioPlayer(data:data)
        guard player.duration.isFinite, player.duration > 0,
              player.duration <= Double(VoiceTimeline.maxMS)/1000 + 0.0004,
              player.prepareToPlay() else { throw VoiceError.limit }
        let ms = Int((1000*player.duration).rounded())
        guard ms > 0 else { throw VoiceError.invalid }
        return ms
    }
}

enum VoiceError: LocalizedError, Sendable {
    case duplicate(String), invalid, limit, microphone, speech, notAvailable, failed, storage
    var errorDescription:String? {
        switch self {
        case .duplicate: return "这段音频已在材料库中。"
        case .invalid: return "音频无法读取或内容不完整，请检查文件。"
        case .limit: return "请选择 60 秒以内、不超过 20 MB 的有效音频。"
        case .microphone: return "麦克风权限未开启。可前往系统设置允许，或改用音频文件。"
        case .speech: return "语音识别未授权。可前往系统设置允许，或手动填写原文。"
        case .notAvailable: return "设备暂不支持本机英语转写。可手动输入并标记分句。"
        case .failed: return "没有得到完整的英语转写。可重试或手动填写。"
        case .storage: return "写入失败。请检查可用空间和设备解锁状态。"
        }
    }
}

extension UserStore {
    func saveVoice(id:String,title:String,recorded:Bool,media:Data,timeline:VoiceTimeline) throws {
        let input = TextInput(title:title,body:timeline.body)
        guard UUID(uuidString:id) != nil, input.issue == nil,
              try VoiceAsset.duration(media) == timeline.duration else { throw VoiceError.invalid }
        let fingerprint = VoiceAsset.digest(media)
        let content = VoiceAsset.digest(Data(input.canonical.utf8))
        let key = "voice:\(timeline.duration):\(id)"
        let source = recorded ? "recording":"audio"
        let lines = try JSONEncoder().encode(timeline.lines)
        try queue.write { db in
            if let match = try String.fetchOne(db,sql:"SELECT material_id FROM voice_asset WHERE digest=?",arguments:[fingerprint]) {
                if match == id { return }
                throw VoiceError.duplicate(match)
            }
            let now = Int64(Date().timeIntervalSince1970*1000)
            try db.execute(sql:"""
                INSERT INTO material(id,kind,source,title,current_no,state,audio_key,play_ms,created_at,updated_at)
                VALUES (?,'listening',?,?,1,'new',?,0,?,?)
                """,arguments:[id,source,input.name,key,now,now])
            try db.execute(sql:"INSERT INTO material_version VALUES (?,1,?,?,?)",
                           arguments:[id,input.body,content,now])
            try db.execute(sql:"""
                INSERT INTO voice_asset(material_id,version,duration_ms,media,lines,digest)
                VALUES (?,1,?,?,?,?)
                """,arguments:[id,timeline.duration,media,lines,fingerprint])
        }
    }

    func hasVoice(_ id:String,version:Int) throws -> Bool {
        try queue.read { db in
            try Int.fetchOne(db,sql:"SELECT 1 FROM voice_asset WHERE material_id=? AND version=?",arguments:[id,version]) == 1
        }
    }

    func voice(_ id:String,version:Int) throws -> VoiceAsset {
        try queue.read { db in
            guard let row = try Row.fetchOne(db,sql:"""
                SELECT a.*,v.body FROM voice_asset a JOIN material_version v
                ON a.material_id=v.material_id AND a.version=v.no
                WHERE a.material_id=? AND a.version=?
                """,arguments:[id,version]) else { throw VoiceError.invalid }
            let media:Data = row["media"]
            let body:String = row["body"]
            let digest:String = row["digest"]
            let payload:Data = row["lines"]
            let lines = try JSONDecoder().decode([VoiceLine].self,from:payload)
            let timeline = try VoiceTimeline(lines,duration:row["duration_ms"])
            guard timeline.body.utf8.elementsEqual(body.utf8),VoiceAsset.digest(media) == digest else { throw VoiceError.invalid }
            return VoiceAsset(media:media,timeline:timeline)
        }
    }

    func voiceReplay(_ origin:WordOrigin) throws -> (media:Data,line:VoiceLine) {
        guard let id = origin.live_id, id == origin.origin_id, origin.source_kind == "listening" else { throw VoiceError.invalid }
        let asset = try voice(id,version:origin.version_no)
        guard let hit = origin.word.slice(in:asset.timeline.body), hit.utf8.elementsEqual(origin.surface.utf8),
              let line = asset.timeline.line(for:origin.word) else { throw VoiceError.invalid }
        return (asset.media,line)
    }
}
