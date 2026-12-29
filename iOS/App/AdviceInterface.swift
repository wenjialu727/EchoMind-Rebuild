import SwiftUI

extension ReaderModel {
    func adviceSnapshot(id:String,generation:Int) -> AdviceSnapshot? {
        guard !checking,!personal,!saving,let index,let context,context.verifies(index),
              context.position.range == current,!entries.isEmpty else { return nil }
        return AdviceSnapshot(requestID:id,source:context.position,sentence:context.sentence,
            sentenceStart:context.start,target:context.surface,
            candidates:entries.map { .init(key:$0.key,lemma:$0.lemma,pos:$0.pos,definition:$0.gloss) },
            opening:opening,manualRevision:manualRevision,consentRevision:generation)
    }

    func cancelAdvice() {
        adviceGate.cancel()
        adviceWork?.cancel()
        adviceWork = nil
        advicePreview = nil
        advising = false
        adviceResult = nil
        adviceNote = nil
        if AdviceAccess.shared.reader === self { AdviceAccess.shared.reader = nil }
    }

    private func activeSnapshot(_ snapshot:AdviceSnapshot) -> AdviceSnapshot? {
        let access = AdviceAccess.shared
        guard let site = AdviceDeployment.approved,access.permits(site.notice),
              let generation = access.record?.generation,generation == snapshot.consentRevision,
              access.reader === self else { return nil }
        return adviceSnapshot(id:snapshot.requestID,generation:generation)
    }

    var visibleAdvice: AdviceResult? {
        guard let (snapshot,result) = adviceResult,activeSnapshot(snapshot) == snapshot else { return nil }
        return result
    }

    func previewAdvice() {
        guard !advising else { return }
        cancelAdvice()
        guard let snapshot = adviceSnapshot(id:UUID().uuidString.lowercased(),generation:0),
              let packet = AdvicePacket(snapshot) else {
            adviceNote = "原句过长或无法核对，仍可手动选择。"
            return
        }
        let access = AdviceAccess.shared
        advising = true
        adviceWork = Task {
            await access.reload()
            guard !Task.isCancelled else { return }
            advising = false
            adviceWork = nil
            guard adviceSnapshot(id:snapshot.requestID,generation:0) == snapshot else { return }
            if let site = AdviceDeployment.approved, let record = access.record,
               access.permits(site.notice), site.session() != nil {
                sendAdvice(packet,expected:record)
            } else {
                advicePreview = packet
            }
        }
    }

    func sendAdvice(_ packet:AdvicePacket,expected:AdviceConsent) {
        let access = AdviceAccess.shared
        let id = packet.original.requestID
        guard !advising,let site = AdviceDeployment.approved,site.verified,
              !access.busy,!access.revocationFailed,!access.blockedSession,
              access.record == expected,
              (access.permits(site.notice) || advicePreview?.original == packet.original),
              adviceSnapshot(id:id,generation:0) == packet.original else { return }
        guard site.session() != nil else {
            adviceNote = "无法读取 API Key，请到设置中检查。仍可继续手选。"
            return
        }
        if access.reader !== self { access.reader?.cancelAdvice() }
        access.reader = self
        advising = true
        adviceWork = Task {
            defer {
                if !Task.isCancelled { advising = false; adviceWork = nil }
            }
            if !access.permits(site.notice) {
                await access.grant(site.notice,expected:expected)
            }
            guard !Task.isCancelled else { return }
            guard access.permits(site.notice), let generation = access.record?.generation else {
                adviceNote = "授权未能保存，本次未发送。请核对后重试。"
                return
            }
            guard adviceSnapshot(id:id,generation:0) == packet.original,
                  let snapshot = adviceSnapshot(id:id,generation:generation),
                  activeSnapshot(snapshot) == snapshot,
                  let ready = adviceGate.begin(snapshot,approved:true) else { return }
            advicePreview = nil
            do {
                let data = try await ProxyTransport.submit(ready)
                guard !Task.isCancelled else { return }
                let response = adviceGate.finish(ready,data:data,current:activeSnapshot(snapshot))
                guard response != .stale else { return }
                adviceResult = (snapshot,response)
                if case .recommend(let key,_) = response, !entries.prefix(3).contains(where:{ $0.key == key }) {
                    expanded = true
                }
            } catch {
                guard !Task.isCancelled else { return }
                adviceGate.cancel()
                if case ProxyTransport.Failure.rejected(401,_) = error {
                    access.invalidateSession()
                }
                adviceNote = adviceFailure(error) + (site.replay ? "可继续手选。测试回放不计费。" : "可继续手选。已发请求可能产生费用。")
            }
        }
    }
}

struct AdviceAction: View {
    let model:ReaderModel

    var body: some View {
        VStack(alignment:.leading,spacing:6) {
            if model.advising {
                HStack {
                    ProgressView("正在辨义")
                    Spacer()
                    Button("取消") { model.cancelAdvice() }.frame(minHeight:44).accessibilityIdentifier("advice.cancel")
                }
            } else {
                Button { model.previewAdvice() } label: {
                    HStack {
                        Label("AI 语境辨义",systemImage:"sparkles")
                        if AdviceDeployment.approved?.replay == true {
                            Text("测试回放").font(.caption).foregroundStyle(Theme.secondary)
                        } else if AdviceDeployment.live {
                            Text("真实联网").font(.caption).foregroundStyle(Theme.blue)
                        }
                    }.frame(minHeight:44).contentShape(Rectangle())
                }.accessibilityIdentifier("lookup.advice")
            }
            if let note = model.adviceNote { Text(note).accessibilityIdentifier("advice.failure") }
            switch model.visibleAdvice {
            case .recommend(let key,let evidence):
                if let i = model.entries.firstIndex(where:{ $0.key == key }) {
                    Text("建议第 \(i+1) 项「\(model.entries[i].meaning)」· 线索「\(evidence)」。请自行确认。")
                        .font(.subheadline)
                        .accessibilityIdentifier("advice.recommend")
                }
            case .invalid: Text("无法核验建议，请手动选择。")
            case .noMatch: Text("候选可能都不合适，可手填释义。")
            case .uncertain: Text("语境不足，请手动选择。")
            default: EmptyView()
            }
        }
        .font(.footnote).foregroundStyle(Theme.blue)
        .sheet(isPresented:Binding(get:{ model.advicePreview != nil },set:{ showing in
            if !showing && model.advicePreview != nil { model.cancelAdvice() }
        })) {
            if let packet = model.advicePreview {
                AdvicePreview(model:model,packet:packet)
            }
        }
    }
}

private func adviceFailure(_ error:Error) -> String {
    switch error {
    case ProxyTransport.Failure.rejected(401,_): return "API Key 无效，请更换。"
    case ProxyTransport.Failure.rejected(403,_): return "访问受限，请检查 API Key 和模型权限。"
    case ProxyTransport.Failure.rejected(429,"budget_exhausted"): return "额度不足，请检查 DeepSeek 账户余额。"
    case ProxyTransport.Failure.rejected(429,_): return "请求频繁，请稍后再试。"
    case URLError.notConnectedToInternet, URLError.networkConnectionLost, URLError.cannotConnectToHost:
        return "网络连接不可用。"
    case URLError.timedOut, ProxyTransport.Failure.rejected(504,_): return "请求超时。"
    default: return "未收到有效结果。"
    }
}

private struct AdviceDisclosure: View {
    let replay:Bool
    var body: some View {
        if replay {
            Label("测试回放 · 不联网，不计费",systemImage:"play.rectangle")
                .foregroundStyle(Theme.blue)
        } else {
            if AdviceDeployment.live {
                Text("真实联网 · DeepSeek 官方接口").font(.headline)
                    .foregroundStyle(Theme.blue).accessibilityIdentifier("advice.live")
            }
            Text("DeepSeek 官方平台 · deepseek-flash")
            Text("使用你的 API Key，按用量计费。平台可见 IP 与请求时间，数据留存、处理地区和训练规则请向平台核实。请勿发送敏感信息。")
        }
        Text("同意后，每次点「AI 语境辨义」即处理当前原句、选词位置和词典候选。不会自动收藏。可在设置撤回，已发内容无法追回。")
    }
}

private struct AdvicePreview: View {
    let model: ReaderModel
    let packet: AdvicePacket
    private let access = AdviceAccess.shared

    private var needsKey:Bool {
        AdviceDeployment.approved?.replay != true && (!access.hasKey || access.blockedSession)
    }

    var body: some View {
        NavigationStack {
            List {
                if needsKey || access.revocationFailed {
                    Section {
                        NavigationLink {
                            AdvicePreferences()
                        } label: {
                            Label("配置 AI 与隐私",systemImage:"gearshape")
                        }
                        Text("本次尚未发送。请核对授权及DeepSeek API Key，或返回手选。")
                            .font(.footnote).foregroundStyle(Theme.secondary)
                    }
                }
                Section("首次授权") {
                    AdviceDisclosure(replay:AdviceDeployment.approved?.replay == true)
                    if access.record == nil && !access.busy {
                        Button("授权状态不可读，重试读取") { Task { await access.reload() } }
                    }
                }
                Section("当前原句 · 短文可能仅此一句") {
                    Text(packet.sent.sentence)
                    Text("\(packet.sent.target) · UTF-16 起点 \(packet.sent.source.range.start - packet.sent.sentenceStart)，长度 \(packet.sent.source.range.length)")
                }
                Section("仅比较 \(packet.sent.candidates.count)/\(packet.original.candidates.count) 项") {
                    ForEach(packet.sent.candidates.indices,id:\.self) { i in
                        let item = packet.sent.candidates[i]
                        Text("c\(i+1) · \(item.lemma) · \(item.pos)\n\(item.definition)")
                    }
                }
            }
            .safeAreaInset(edge:.bottom) {
                if let site = AdviceDeployment.approved, site.verified, let record = access.record,
                   !needsKey, !access.revocationFailed {
                    VStack(spacing:6) {
                        if let note = model.adviceNote {
                            Text(note).font(.footnote).foregroundStyle(Theme.secondary)
                        }
                        Button {
                            model.sendAdvice(packet,expected:record)
                        } label: {
                            Text(site.replay ? "同意并回放" : "同意并发送").font(.headline)
                                .frame(maxWidth:.infinity,minHeight:50)
                                .foregroundStyle(Theme.onBlue)
                                .background(Theme.blue,in:RoundedRectangle(cornerRadius:15))
                        }
                        .accessibilityIdentifier("advice.send")
                        .disabled(model.advising || access.busy || model.adviceNote != nil)
                    }.padding(.horizontal,20).padding(.vertical,10).background(Theme.paper)
                }
            }
            .navigationTitle("AI 辨义预览").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.cancellationAction) {
                Button("继续本地选择") { model.cancelAdvice() }
            }}
        }
    }
}

private struct AdvicePreferences: View {
    private let access = AdviceAccess.shared
    private let replay = AdviceDeployment.approved?.replay == true
    @Environment(\.scenePhase) private var phase
    @State private var confirming = false
    @State private var clearing = false
    @State private var draft = ""
    @State private var status:String?
    @State private var probe:Task<Void,Never>?

    var body: some View {
        List {
            if AdviceDeployment.live {
                Section("真实联网 · DeepSeek") {
                    if access.hasKey {
                        Button("清除 API Key",role:.destructive) { clearing = true }
                            .disabled(access.busy).accessibilityIdentifier("advice.clear")
                    } else if !access.busy && access.keyError == nil && access.record != nil {
                        Text("模拟器测试密钥已清除或未配置。").accessibilityIdentifier("advice.cleared")
                    } else if let error = access.keyError {
                        Text(error).font(.footnote)
                    }
                }
            } else if !replay { credentials }
            Section("语境辨义") {
                LabeledContent("本机授权",value:access.consentLabel)
                if let record = access.record, !record.granted, record.generation > 0 {
                    Text("授权已撤回，学习卡和复习进度已保留。").font(.footnote)
                        .accessibilityIdentifier("advice.revoked")
                }
                if access.revocationFailed {
                    Text("撤回未保存，请重试。重启后旧授权可能仍在，本次运行继续阻止发送。")
                }
                if access.record?.granted == true {
                    Button(access.revocationFailed ? "重试撤回" : "撤回授权",role:.destructive) {
                        confirming = true
                    }.frame(minHeight:44).disabled(access.busy).accessibilityIdentifier("advice.revoke")
                } else if access.record == nil && !access.busy {
                    Button("重试读取") { Task { await access.reload() } }
                }
                AdviceDisclosure(replay:replay)
                Text("材料标题、手填释义和复习记录留在设备上。短文可能只有一句。")
            }
        }
        .navigationTitle("AI 与隐私")
        .navigationBarTitleDisplayMode(.inline)
        .task { await access.reload() }
        .onDisappear { stopProbe(); draft = "" }
        .onChange(of:phase) { _,next in
            if next == .background { stopProbe(); draft = "" }
        }
        .alert("撤回语境辨义授权？",isPresented:$confirming) {
            Button("取消",role:.cancel) {}
            Button("确认撤回",role:.destructive) {
                stopProbe()
                Task { await access.revoke() }
            }.accessibilityIdentifier("advice.confirmRevoke")
        } message: {
            Text("停止辨义并清除临时建议。保留密钥和学习卡。已发送内容无法追回，取消不保证退款。")
        }
        .alert("清除 API Key？",isPresented:$clearing) {
            Button("取消",role:.cancel) {}
            Button("确认清除",role:.destructive) {
                stopProbe()
                draft = ""
                Task { await access.clearKey() }
            }.accessibilityIdentifier("advice.confirmClear")
        } message: {
            Text("从本机删除密钥并撤回授权。学习数据保留，平台上的密钥仍有效。")
        }
    }

    private var credentials:some View {
        Section {
            LabeledContent("DeepSeek 官方平台",value:access.serviceLabel)
            Text("deepseek-flash").font(.subheadline).foregroundStyle(Theme.secondary)
            SecureField(access.hasKey ? "输入新 API Key 以更换" : "输入DeepSeek API Key",text:$draft)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
                .privacySensitive().frame(minHeight:44)
                .disabled(access.busy || probe != nil)
                .accessibilityIdentifier("advice.key")
                .onChange(of:draft) { _,_ in status = nil }
            Button(access.hasKey ? "更换 API Key" : "保存 API Key") {
                Task {
                    await access.saveKey(draft)
                    if access.keyError == nil { draft = "" }
                }
            }.disabled(draft.isEmpty || access.busy || probe != nil || access.record == nil)
                .accessibilityIdentifier("advice.save")
            if let error = access.keyError {
                Text(error).font(.footnote)
                Button("重新读取") { Task { await access.reload() } }
            }
            if probe != nil {
                Button("取消测试") { stopProbe() }
            } else {
                Button("测试连接") { test() }
                    .disabled(!draft.isEmpty || !access.hasKey || access.busy || access.blockedSession)
                    .accessibilityIdentifier("advice.test")
            }
            if let status { Text(status).font(.footnote).accessibilityIdentifier("advice.connection") }
            if access.hasKey || access.keyError != nil {
                Button("清除 API Key",role:.destructive) { clearing = true }
                    .disabled(access.busy).accessibilityIdentifier("advice.clear")
            }
        } footer: {
            Text("密钥仅保存在本机钥匙串。更换后需重新授权。测试连接会用已保存的密钥向 DeepSeek 发送固定短消息，按用量计费，不发送学习内容。")
        }
    }

    private func stopProbe() {
        probe?.cancel()
        probe = nil
        status = nil
    }

    private func test() {
        guard !replay, probe == nil, let key = AdviceDeployment.approved?.session() else {
            status = "无法读取 API Key。请解锁或重新配置。"
            return
        }
        status = "正在连接…"
        probe = Task {
            do {
                try await ProxyTransport.testConnection(key:key)
                guard !Task.isCancelled else { return }
                status = "连接成功。首次辨义时请确认授权。"
            } catch {
                guard !Task.isCancelled else { return }
                if case ProxyTransport.Failure.rejected(401,_) = error { access.invalidateSession() }
                status = adviceFailure(error)
            }
            probe = nil
        }
    }
}

struct AdviceSettingsSection: View {
    private let access = AdviceAccess.shared

    var body: some View {
        Section {
            NavigationLink {
                AdvicePreferences()
            } label: {
                VStack(alignment:.leading,spacing:4) {
                    Text("AI 与隐私")
                    Text("服务\(access.serviceLabel) · \(access.consentLabel)")
                        .font(.footnote).foregroundStyle(Theme.secondary)
                }.frame(minHeight:50)
            }
            .accessibilityIdentifier("advice.settings")
            .task { await access.reload() }
        }
    }
}
