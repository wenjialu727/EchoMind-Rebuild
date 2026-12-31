import SwiftUI
import UniformTypeIdentifiers
import AVFoundation

struct VoiceImport: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @State private var session = VoiceCapture()
    @State private var picker = false
    @State private var dropping = false
    @State private var replacing = false
    let saved:@MainActor @Sendable (String)->Void

    private static func time(_ ms:Int) -> String {
        String(format:"%d:%02d.%d",ms/60000,(ms/1000)%60,(ms/100)%10)
    }

    var body:some View {
        NavigationStack {
            List {
                switch session.phase {
                case .starting,.opening: ProgressView("正在检查音频")
                case .requesting: ProgressView("等待麦克风授权")
                case .idle: start
                case .recording:
                    Section {
                        Text(Self.time(session.elapsed)).font(.largeTitle.monospacedDigit())
                        Button("停止并保留录音",systemImage:"stop.circle.fill") { session.finishRecording() }
                            .foregroundStyle(.red).accessibilityIdentifier("voice.stop")
                    } footer: { Text("最长 60 秒。进入后台或发生中断时会停止录音。") }
                case .recognizing:
                    ProgressView("正在本机识别英语")
                    Button("取消转写，保留草稿") { session.cancelSpeech() }
                case .ready: editor
                case .saving: ProgressView("正在保存听力材料")
                case .damaged: EmptyView()
                }
                if let tip = session.message {
                    Section {
                        Text(tip).font(.callout).accessibilityIdentifier("voice.notice")
                        if session.settings {
                            Button("打开系统设置") {
                                if let url = URL(string:UIApplication.openSettingsURLString) { openURL(url) }
                            }
                        }
                        if let id = session.duplicate {
                            Button("查看已有材料，保留本次草稿") { session.stop(); saved(id) }
                        }
                    }
                }
                if session.isReady || session.phase == .damaged {
                    Button("放弃这份音频草稿",role:.destructive) { dropping = true }
                }
            }
            .navigationTitle("新建听力").navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .interactiveDismissDisabled()
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button(session.isReady ? "留作草稿" : "关闭") { session.interrupt(); dismiss() }
                        .disabled([.recording,.requesting,.opening,.saving].contains(session.phase))
                }
                if session.isReady {
                    ToolbarItem(placement:.confirmationAction) {
                        Button("保存并学习") { session.save(saved) }
                            .disabled(session.timeline == nil || session.draft.title.trimmingCharacters(in:.whitespacesAndNewlines).count > 100)
                            .accessibilityIdentifier("voice.save")
                    }
                }
            }
            .fileImporter(isPresented:$picker,allowedContentTypes:[.mpeg4Audio,.wav,.mp3]) { result in
                Task { @MainActor in
                    switch result {
                    case .success(let url): session.importFile(url)
                    case .failure(let error):
                        if (error as? CocoaError)?.code != .userCancelled { session.message = "文件未打开，请重试。" }
                    }
                }
            }
            .alert("删除本次音频和校对内容？",isPresented:$dropping) {
                Button("保留",role:.cancel) {}
                Button("删除草稿",role:.destructive) { session.discard() }
            } message: { Text("导入前的原文件和已入库材料不受影响。") }
            .alert("重新识别这段录音？",isPresented:$replacing) {
                Button("取消",role:.cancel) {}
                Button("重新识别",role:.destructive) { session.transcribe() }
            } message: { Text("识别成功后将替换当前分句与校对内容。失败时保留原稿。") }
        }
        .task { session.open() }
        .onChange(of:session.draft.lines) { _,_ in session.persist() }
        .onChange(of:session.draft.title) { _,_ in session.persist() }
        .onChange(of:phase) { _,next in if next == .background { session.interrupt() } }
        .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.interruptionNotification)) { note in
            if note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue {
                session.interrupt()
            }
        }
        .onDisappear { session.interrupt() }
    }

    private var start:some View {
        Section {
            Button("开始录音",systemImage:"mic.fill") { session.record() }
                .accessibilityIdentifier("voice.record")
            Button("导入音频文件",systemImage:"folder") { picker = true }
                .accessibilityIdentifier("voice.file")
            #if EM_ASR_LAB && targetEnvironment(simulator)
            Button("导入示例音频（仅验证版）",systemImage:"waveform") {
                if let file = Bundle.main.url(forResource:"Speech",withExtension:"wav") {
                    session.importFile(file)
                }
            }
            .accessibilityIdentifier("voice.example")
            .onAppear {
                if let file = Bundle.main.url(forResource:"Speech",withExtension:"wav") {
                    let target = URL.documentsDirectory.appendingPathComponent("Speech.wav")
                    if !FileManager.default.fileExists(atPath:target.path) {
                        try? FileManager.default.copyItem(at:file,to:target)
                    }
                }
            }
            #endif
        } header: { Text("英文短音频") } footer: {
            Text("支持 M4A、WAV、MP3，最长 60 秒，最大 20 MB。只在开始录音时启用麦克风。请选择有权使用的内容。")
        }
    }

    @ViewBuilder private var editor:some View {
        @Bindable var state = session
        Section {
            TextField("标题，留空使用首句",text:$state.draft.title)
            if session.draft.title.count > 100 { Text("标题最多 100 字").foregroundStyle(.red) }
            HStack {
                Button { session.listen() } label: {
                    Image(systemName:session.playing ? "pause.fill":"play.fill").frame(width:44,height:44)
                }.buttonStyle(.borderless).accessibilityLabel(session.playing ? "暂停":"播放")
                Slider(value:Binding(get:{ Double(session.position) },set:{ session.seek(Int($0)) }),
                       in:0...Double(max(1,session.duration))).accessibilityLabel("试听位置")
                Text(Self.time(session.position)).monospacedDigit().font(.footnote)
            }
            Button("在本机转写英语",systemImage:"waveform") {
                if session.draft.lines.contains(where:{ !$0.text.isEmpty }) { replacing = true }
                else { session.transcribe() }
            }.accessibilityIdentifier("voice.transcribe")
        } footer: {
            #if EM_ASR_LAB && targetEnvironment(simulator)
            Text("验证版使用本地 Whisper 英语模型。音频在模拟器内处理，转写后请核对原文和分句。")
            #else
            Text("仅用设备上的英语语音识别，不上传音频。可以手动填写。试听到句尾时暂停，点“在此分句”。")
            #endif
        }

        Section {
            ForEach(session.draft.lines.indices,id:\.self) { i in line(i) }
        } header: { Text("原文校对 · \(session.draft.lines.count) 句") }
        footer: {
            if session.timeline == nil { Text("每一段至少填写一个英文单词，如需新增句子，请先标记分句。") }
            else { Text("保存后，点词收藏会自动记住该句的原声位置。") }
        }
    }

    @ViewBuilder private func line(_ i:Int) -> some View {
        if session.draft.lines.indices.contains(i) {
            let row = session.draft.lines[i]
            VStack(alignment:.leading,spacing:6) {
                HStack {
                    Button { session.seek(row.start); session.listen(until:row.end) } label: {
                        Label(Self.time(row.start)+" – "+Self.time(row.end),systemImage:"play.circle")
                            .font(.footnote.monospacedDigit()).frame(minHeight:44)
                    }
                    Spacer()
                    if i+1 < session.draft.lines.count {
                        Button("合并下句") {
                            session.stop()
                            let next = session.draft.lines[i+1]
                            let text = [row.text,next.text].filter{ !$0.isEmpty }.joined(separator:" ")
                            session.draft.lines.replaceSubrange(i...i+1,with:[VoiceLine(text,row.start,next.end)])
                        }.font(.footnote)
                    }
                }.buttonStyle(.borderless)
                TextField("第 \(i+1) 句英文",text:Binding(get:{
                    session.draft.lines.indices.contains(i) ? session.draft.lines[i].text : ""
                },set:{ text in
                    if session.draft.lines.indices.contains(i) { session.draft.lines[i].text = text.replacingOccurrences(of:"\n",with:" ") }
                }),axis:.vertical).font(.body).lineLimit(1...6)
                if session.position > row.start && session.position < row.end && session.draft.lines.count < 256 {
                    Button("在此分句") {
                        session.stop()
                        if let split = row.split(at:session.position) { session.draft.lines.replaceSubrange(i...i,with:split) }
                    }.buttonStyle(.borderless).font(.footnote).frame(minHeight:40)
                }
            }
        }
    }
}
