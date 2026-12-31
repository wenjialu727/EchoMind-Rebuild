import Foundation
import AVFoundation
import Speech
import SwiftUI

/// A single protected workspace, separate from the text/photo draft.
struct VoiceWorkspace: Sendable {
    let folder:URL
    var media:URL {
        for name in ["input.mp3","input.wav"] {
            let file = folder.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath:file.path) { return file }
        }
        return folder.appendingPathComponent("input.m4a")
    }
    var note:URL { folder.appendingPathComponent("draft.json") }
    init() throws {
        let manager = FileManager.default
        let base = try manager.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        folder = base.appendingPathComponent("VoiceDraft",isDirectory:true)
        try manager.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.protectionKey:FileProtectionType.complete])
        var url = folder
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try url.setResourceValues(flags)
    }

    func bytes() throws -> Data {
        try Self.read(media)
    }

    private static func read(_ url:URL) throws -> Data {
        let size = try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey])
        guard size.isRegularFile == true,let count = size.fileSize,(1...VoiceTimeline.maxBytes).contains(count)
        else { throw VoiceError.limit }
        let handle = try FileHandle(forReadingFrom:url)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount:VoiceTimeline.maxBytes+1), data.count == count else { throw VoiceError.invalid }
        return data
    }

    func copyInput(_ url:URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard ["m4a","mp3","wav"].contains(url.pathExtension.lowercased()) else { throw VoiceError.invalid }
        let data = try Self.read(url)
        _ = try VoiceAsset.duration(data)
        let destination = folder.appendingPathComponent("input."+url.pathExtension.lowercased())
        try data.write(to:destination,options:[.completeFileProtection,.withoutOverwriting])
    }

    func discard() throws {
        for url in [media,note] where FileManager.default.fileExists(atPath:url.path) {
            try FileManager.default.removeItem(at:url)
        }
    }
}

struct VoiceDraft: Codable, Sendable {
    var id = UUID().uuidString
    var title = ""
    var recorded = false
    var lines:[VoiceLine] = []
    var digest = ""
}

private func speechRows(_ text:SFTranscription) -> [VoiceLine] {
    let full = text.formattedString as NSString
    let tokens = text.segments
    var rows:[VoiceLine] = []
    for (i,part) in tokens.enumerated() {
        let start = part.substringRange.location
        let end = i+1 < tokens.count ? tokens[i+1].substringRange.location : full.length
        guard part.timestamp.isFinite,part.duration.isFinite,part.timestamp >= 0,part.duration > 0,
              part.timestamp + part.duration < 61, start >= 0, start < end,end <= full.length else { return [] }
        let word = full.substring(with:NSRange(location:start,length:end-start))
        rows.append(VoiceLine(word,Int((part.timestamp*1000).rounded()),Int(((part.timestamp+part.duration)*1000).rounded())))
    }
    return rows
}

@MainActor @Observable
final class VoiceCapture {
    enum Phase: Equatable { case starting, idle, requesting, recording, opening, ready, recognizing, saving, damaged }
    var phase:Phase = .starting
    var draft = VoiceDraft()
    var message:String?
    var duration = 0
    var position = 0
    var playing = false
    var elapsed = 0
    var settings = false
    var duplicate:String?
    var isReady:Bool { phase == .ready }
    var timeline:VoiceTimeline? { try? VoiceTimeline(draft.lines,duration:duration) }

    @ObservationIgnored private var workspace:VoiceWorkspace?
    @ObservationIgnored private var recorder:AVAudioRecorder?
    @ObservationIgnored private var recognizer:SFSpeechRecognizer?
    @ObservationIgnored private var recognition:SFSpeechRecognitionTask?
    @ObservationIgnored private var deadline:Task<Void,Never>?
    @ObservationIgnored private var clock:Task<Void,Never>?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private let player = LocalPlayer()
    #if EM_ASR_LAB && targetEnvironment(simulator)
    @ObservationIgnored private var offlineJob: EmbeddedJob?
    #endif

    func open() {
        guard phase == .starting else { return }
        do {
            let path = try VoiceWorkspace()
            workspace = path
            if FileManager.default.fileExists(atPath:path.media.path) {
                try inspect(path,restoring:true)
                message = "已恢复上次的音频草稿。"
            } else { phase = .idle }
        } catch { phase = .damaged; message = "无法读取上次录音。请检查可用空间和设备解锁状态，或放弃草稿。" }
    }

    private func inspect(_ path:VoiceWorkspace,restoring:Bool) throws {
        let bytes = try path.bytes()
        let length = try VoiceAsset.duration(bytes)
        let key = VoiceAsset.digest(bytes)
        if restoring,FileManager.default.fileExists(atPath:path.note.path) {
            let saved = try JSONDecoder().decode(VoiceDraft.self,from:Data(contentsOf:path.note))
            guard key == saved.digest || saved.digest.isEmpty else { throw VoiceError.invalid }
            draft = saved
        }
        draft.digest = key
        if draft.lines.isEmpty { draft.lines = [VoiceLine("",0,length)] }
        guard draft.lines.count <= 256,draft.lines.allSatisfy({ $0.start >= 0 && $0.end <= length && $0.start < $0.end })
        else { throw VoiceError.invalid }
        try player.open(bytes)
        duration = length
        phase = .ready
        persist()
    }

    func persist() {
        guard let path = workspace,phase == .ready || phase == .recognizing || phase == .recording else { return }
        do { try JSONEncoder().encode(draft).write(to:path.note,options:[.atomic,.completeFileProtection]) }
        catch { message = "草稿写入失败。请腾出空间后再试。" }
    }

    func importFile(_ url:URL) {
        guard phase == .idle,let path = workspace else { return }
        message = nil
        settings = false
        phase = .opening
        draft = VoiceDraft(title:String(url.deletingPathExtension().lastPathComponent.prefix(100)))
        Task {
            do {
                try await Task.detached(priority:.userInitiated) { try path.copyInput(url) }.value
                try inspect(path,restoring:false)
            } catch {
                phase = FileManager.default.fileExists(atPath:path.media.path) ? .damaged : .idle
                message = (error as? VoiceError)?.errorDescription ?? "无法打开文件，请先在“文件”中下载到本机。"
            }
        }
    }

    func record() {
        guard phase == .idle,let path = workspace else { return }
        settings = false
        message = nil
        phase = .requesting
        let token = UUID()
        generation = token
        Task {
            let allowed = await AVAudioApplication.requestRecordPermission()
            guard phase == .requesting,generation == token else { return }
            guard allowed else {
                settings = true; phase = .idle; message = VoiceError.microphone.errorDescription; return
            }
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.record,mode:.default)
                try session.setActive(true)
                let config:[String:Any] = [AVFormatIDKey:kAudioFormatMPEG4AAC,AVSampleRateKey:44100,
                                          AVNumberOfChannelsKey:1,AVEncoderBitRateKey:96000]
                let device = try AVAudioRecorder(url:path.media,settings:config)
                guard device.prepareToRecord(), device.record(forDuration:59.8) else { throw VoiceError.invalid }
                recorder = device
                draft = VoiceDraft(recorded:true)
                elapsed = 0
                phase = .recording
                persist()
                clock = Task { [weak self] in
                    while !Task.isCancelled {
                        try? await Task.sleep(for:.milliseconds(100))
                        guard !Task.isCancelled,let self,self.phase == .recording else { return }
                        elapsed = Int(device.currentTime*1000)
                        if !device.isRecording { finishRecording(); return }
                    }
                }
            } catch {
                releaseMic()
                phase = FileManager.default.fileExists(atPath:path.media.path) ? .damaged : .idle
                message = "录音未能开始。请检查麦克风和存储空间。"
            }
        }
    }

    private func releaseMic() {
        recorder?.stop()
        recorder = nil
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false,options:.notifyOthersOnDeactivation)
        try? session.setCategory(.playback,mode:.default)
    }

    func finishRecording() {
        guard phase == .recording,let path = workspace else { return }
        clock?.cancel()
        releaseMic()
        do { try inspect(path,restoring:false) }
        catch { phase = .damaged; message = "录音不完整。请放弃本次草稿后重新录制。" }
    }

    func stop() {
        clock?.cancel()
        player.pause()
        playing = false
        position = player.clock.position
    }

    func seek(_ ms:Int) {
        stop()
        player.beginSeek()
        player.finishSeek(ms)
        position = player.clock.position
    }

    func listen(until end:Int? = nil) {
        guard isReady else { return }
        if playing { stop(); return }
        do {
            let token = try player.play()
            playing = true
            clock = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for:.milliseconds(40))
                    guard !Task.isCancelled,let self else { return }
                    player.refresh(token)
                    position = player.clock.position
                    if !player.clock.playing || position >= (end ?? duration) { stop(); return }
                }
            }
        } catch { message = "暂时无法播放，请检查音频输出。" }
    }

    func transcribe() {
        guard isReady,let url = workspace?.media else { return }
        stop()
        message = nil
        settings = false
        phase = .recognizing
        let token = UUID()
        generation = token
        #if EM_ASR_LAB && targetEnvironment(simulator)
        guard let model = Bundle.main.url(forResource:"tiny-en",withExtension:"bin"),
              let job = EmbeddedJob() else { cancelSpeech(.notAvailable); return }
        offlineJob = job
        let length = duration
        let digest = draft.digest
        deadline = Task { [weak self] in
            try? await Task.sleep(for:.seconds(90))
            guard !Task.isCancelled,let self,self.generation == token else { return }
            self.cancelSpeech(.failed)
        }
        let work = Task.detached(priority:.userInitiated) {
            job.decode(model:model,file:url,duration:length)
        }
        Task { @MainActor [weak self] in
            let result = await work.value
            guard let self,self.phase == .recognizing,self.generation == token,
                  self.offlineJob === job else { return }
            guard self.draft.digest == digest,let plan = result else {
                self.cancelSpeech(.failed)
                return
            }
            self.cancelSpeech()
            self.draft.lines = plan.lines
            self.message = "离线识别完成，请逐句试听校对。"
            self.persist()
        }
        #else
        SFSpeechRecognizer.requestAuthorization { @Sendable [weak self] status in
            let allowed = status == .authorized
            Task { @MainActor in self?.beginSpeech(allowed,url:url,id:token) }
        }
        #endif
    }

    private func beginSpeech(_ allowed:Bool,url:URL,id:UUID) {
        guard generation == id,phase == .recognizing else { return }
        guard allowed else { settings = true; cancelSpeech(.speech); return }
        guard let service = SFSpeechRecognizer(locale:Locale(identifier:"en-US")),
              service.supportsOnDeviceRecognition,service.isAvailable else { cancelSpeech(.notAvailable); return }
        let request = SFSpeechURLRecognitionRequest(url:url)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        recognizer = service
        recognition = service.recognitionTask(with:request) { @Sendable [weak self] result,error in
            guard error != nil || result?.isFinal == true else { return }
            let rows = error == nil ? result.map { speechRows($0.bestTranscription) } ?? [] : []
            Task { @MainActor in
                guard let self,self.generation == id,self.phase == .recognizing else { return }
                guard let plan = try? VoiceTimeline.recognized(rows,duration:self.duration)
                else { self.cancelSpeech(.failed); return }
                self.cancelSpeech()
                self.draft.lines = plan.lines
                self.persist()
                self.message = "识别完成，请逐句试听校对。"
            }
        }
        deadline = Task { [weak self] in
            try? await Task.sleep(for:.seconds(90))
            guard !Task.isCancelled,let self,self.generation == id else { return }
            cancelSpeech(.failed)
        }
    }

    func cancelSpeech(_ failure:VoiceError? = nil) {
        guard phase == .recognizing else { return }
        generation = UUID()
        #if EM_ASR_LAB && targetEnvironment(simulator)
        offlineJob?.cancel()
        offlineJob = nil
        #endif
        deadline?.cancel()
        recognition?.cancel()
        recognition = nil
        recognizer = nil
        phase = .ready
        message = failure?.errorDescription
    }

    func interrupt() {
        if phase == .recording { finishRecording() }
        if phase == .requesting { generation = UUID(); phase = .idle }
        if phase == .recognizing { cancelSpeech(.failed) }
        if phase == .ready { stop(); persist() }
    }

    func discard() {
        guard isReady || phase == .damaged,let path = workspace else { return }
        stop()
        do {
            try path.discard()
            player.unload()
            phase = .idle
            draft = VoiceDraft()
            duration = 0
            position = 0
            settings = false
            duplicate = nil
            message = nil
        } catch { message = VoiceError.storage.errorDescription }
    }

    func save(_ done:@escaping @MainActor @Sendable (String)->Void) {
        guard isReady,let timeline,let workspace else { return }
        stop()
        persist()
        phase = .saving
        let copy = draft
        Task {
            do {
                try await StudyDatabase.shared.access { store in
                    let bytes = try workspace.bytes()
                    guard VoiceAsset.digest(bytes) == copy.digest else { throw VoiceError.invalid }
                    try store.saveVoice(id:copy.id,title:copy.title,recorded:copy.recorded,media:bytes,timeline:timeline)
                }
                player.unload()
                do {
                    try workspace.discard()
                    done(copy.id)
                } catch {
                    phase = .ready
                    duplicate = copy.id
                    message = "材料已入库，未能清除草稿。可打开已有材料，或稍后放弃草稿。"
                }
            } catch VoiceError.duplicate(let existing) {
                phase = .ready
                duplicate = existing
                message = VoiceError.duplicate(existing).errorDescription
            } catch {
                phase = .ready
                message = "保存未完成，草稿仍保留。请检查存储空间后重试。"
            }
        }
    }
}
