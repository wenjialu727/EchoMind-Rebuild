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
        advicePreview = packet
    }

    func sendAdvice(_ packet:AdvicePacket,expected:AdviceConsent) {
        let access = AdviceAccess.shared
        let id = packet.original.requestID
        guard !advising,let site = AdviceDeployment.approved,site.verified,
              !access.busy,!access.revocationFailed,!access.blockedSession,
              access.record == expected,advicePreview?.original == packet.original,
              adviceSnapshot(id:id,generation:0) == packet.original else { return }
        access.reader?.cancelAdvice()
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
            guard advicePreview?.original == packet.original,
                  adviceSnapshot(id:id,generation:0) == packet.original,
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
                let message:String
                switch error {
                case ProxyTransport.Failure.rejected(401,_), ProxyTransport.Failure.rejected(403,_):
                    access.invalidateSession()
                    message = "会话或授权说明已失效。"
                case ProxyTransport.Failure.rejected(409,_): message = "请求已受理，请勿重复发送。"
                case ProxyTransport.Failure.rejected(429,"budget_exhausted"): message = "服务额度已用完。"
                case ProxyTransport.Failure.rejected(429,_): message = "请求频繁，请稍后再试。"
                case URLError.notConnectedToInternet: message = "网络离线。"
                case URLError.timedOut, ProxyTransport.Failure.rejected(504,_): message = "请求超时。"
                default: message = "结果不可用。"
                }
                adviceNote = message + "可继续手选。已发请求可能产生费用。"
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
                    Button("取消") { model.cancelAdvice() }.frame(minHeight:44)
                }
            } else {
                Button { model.previewAdvice() } label: {
                    Label("AI 语境辨义",systemImage:"sparkles").frame(minHeight:44)
                }.accessibilityIdentifier("lookup.advice")
            }
            if let note = model.adviceNote { Text(note) }
            switch model.visibleAdvice {
            case .recommend(let key,let evidence):
                if let i = model.entries.firstIndex(where:{ $0.key == key }) {
                    Text("建议第 \(i+1) 项「\(model.entries[i].meaning)」· 线索「\(evidence)」。请自行确认。")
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

private struct AdvicePreview: View {
    let model: ReaderModel
    let packet: AdvicePacket
    private let access = AdviceAccess.shared

    var body: some View {
        NavigationStack {
            List {
                Section("仅辨义，不自动选择或收藏") {
                    if let site = AdviceDeployment.approved, site.verified {
                        Text("\(site.recipient) → DeepSeek · \(site.region) · \(site.notice)")
                        Text(site.retentionAndTraining)
                        Text(site.cost)
                        Text("接收方可见来源 IP、时间与请求头。可在设置中撤回，已发送的内容无法追回，取消不保证退款。")
                        if access.blockedSession || access.revocationFailed {
                            Text("发送已阻止，请到设置核对授权。")
                        } else if let record = access.record {
                            Button(access.permits(site.notice) ? "发送本次请求" : "同意并发送本次请求") {
                                model.sendAdvice(packet,expected:record)
                            }.disabled(model.advising || access.busy)
                        } else if !access.busy {
                            Button("授权状态不可读，重试读取") { Task { await access.reload() } }
                        }
                    } else {
                        Text("服务尚未启用。以下仅为本机预览，不会发送。可返回手动选择或填写。")
                    }
                    if let note = model.adviceNote { Text(note) }
                }
                Section("原句与目标位置 · 短文可能仅此一句") {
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
            .navigationTitle("AI 辨义预览").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.cancellationAction) {
                Button("继续本地选择") { model.cancelAdvice() }
            }}
            .task { await access.reload() }
        }
    }
}

struct AdviceSettingsSection: View {
    private let access = AdviceAccess.shared
    @State private var confirming = false

    private var status:String {
        if access.revocationFailed { return "撤回未保存" }
        if access.busy { return "正在核对" }
        guard let row = access.record else { return "状态不可读取" }
        if !row.granted { return row.generation > 0 ? "已撤回" : "未授权" }
        return AdviceDeployment.approved?.notice == row.notice ? "已授权" : "需重新确认"
    }

    var body: some View {
        Section {
            NavigationLink {
                List {
                    Section("语境辨义 · \(status)") {
                        if let row = access.record,!row.notice.isEmpty { Text("告知版本 \(row.notice)") }
                        if AdviceDeployment.approved == nil || access.blockedSession { Text("服务未启用，仍可离线查词。") }
                        Text("仅从查词卡主动发起。发送单句、目标词与位置及公开词典候选。手填、材料标题和复习记录保留在本机。")
                        if access.revocationFailed { Text("撤回未保存，请重试，重启后请重新核对。旧授权可能仍在本机，本次运行继续阻止发送。") }
                        if access.record?.granted == true {
                            Button(access.revocationFailed ? "重试撤回" : "撤回授权",role:.destructive) {
                                confirming = true
                            }.frame(minHeight:50).disabled(access.busy)
                        } else if access.record == nil && !access.busy {
                            Button("重试读取") { Task { await access.reload() } }
                        }
                    }
                }
                .navigationTitle("AI 与隐私")
                .alert("撤回语境辨义授权？",isPresented:$confirming) {
                    Button("取消",role:.cancel) {}
                    Button("确认撤回",role:.destructive) { Task { await access.revoke() } }
                } message: {
                    Text("停止新请求并清除临时建议，保留学习卡。已发送内容无法追回，取消不保证退款。")
                }
            } label: { LabeledContent("AI 与隐私",value:status) }
            .task { await access.reload() }
        }
    }
}
