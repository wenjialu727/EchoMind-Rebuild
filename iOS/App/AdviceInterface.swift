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
        if site.notice == "tj-d114-v1" && (packet.original.target != "bank" ||
            !["We sat on the bank of the river.", "Later, I went to the bank to deposit cash."].contains(packet.original.sentence)) {
            adviceNote = "本次联调仅支持阅读体验中的 bank，当前内容未发送。"
            return
        }
        guard site.session() != nil else {
            adviceNote = "没有可用会话，本次未发送。仍可继续本地选择。"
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
                case ProxyTransport.Failure.rejected(503,"upstream_network"):
                    message = "模型网关不支持当前网络，请检查代理所在设备的校园网连接。"
                case ProxyTransport.Failure.rejected(409,_): message = "请求已受理，请勿重复发送。"
                case ProxyTransport.Failure.rejected(429,"budget_exhausted"): message = "服务额度已用完。"
                case ProxyTransport.Failure.rejected(429,_): message = "请求频繁，请稍后再试。"
                case URLError.notConnectedToInternet, URLError.networkConnectionLost, URLError.cannotConnectToHost:
                    message = "网络连接不可用。"
                case URLError.timedOut, ProxyTransport.Failure.rejected(504,_): message = "请求超时。"
                default: message = "结果不可用。"
                }
                adviceNote = message + (site.replay ? "可继续手选。测试回放不计费。" : "可继续手选。已发请求可能产生费用。")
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
                        } else if AdviceDeployment.approved == nil {
                            Text("仅预览").font(.caption).foregroundStyle(Theme.secondary)
                        }
                    }.frame(minHeight:44).contentShape(Rectangle())
                }.accessibilityIdentifier("lookup.advice")
            }
            if let note = model.adviceNote { Text(note).accessibilityIdentifier("advice.failure") }
            switch model.visibleAdvice {
            case .recommend(let key,let evidence):
                if let i = model.entries.firstIndex(where:{ $0.key == key }) {
                    Text("建议第 \(i+1) 项「\(model.entries[i].meaning)」· 线索「\(evidence)」。请自行确认。")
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
                        if !site.replay { Text("接收方可见来源 IP、时间与请求头。可在设置中撤回，已发送的内容无法追回，取消不保证退款。") }
                        if access.blockedSession || access.revocationFailed {
                            Text("发送已阻止，请到设置核对授权。")
                        } else if access.record == nil && !access.busy {
                            Button("授权状态不可读，重试读取") { Task { await access.reload() } }
                        }
                    } else {
                        Label("仅在本机预览",systemImage:"lock.fill")
                            .font(.headline).foregroundStyle(Theme.blue)
                        Text("服务未启用，不会发送。你可以返回查词卡手动选择或填写释义。")
                    }
                    if access.blockedSession || access.revocationFailed, let note = model.adviceNote { Text(note) }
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
            .safeAreaInset(edge:.bottom) {
                if let site = AdviceDeployment.approved, site.verified, let record = access.record,
                   !access.blockedSession, !access.revocationFailed {
                    let granted = access.permits(site.notice)
                    let title = site.replay ? (granted ? "回放本次结果":"同意并回放本次结果")
                        : (granted ? "发送本次请求":"同意并发送本次请求")
                    VStack(spacing:6) {
                        if let note = model.adviceNote {
                            Text(note).font(.footnote).foregroundStyle(Theme.secondary)
                        }
                        Button {
                            model.sendAdvice(packet,expected:record)
                        } label: {
                            Text(title).font(.headline).frame(maxWidth:.infinity,minHeight:50)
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
            .task { await access.reload() }
        }
    }
}

struct AdviceSettingsSection: View {
    private let access = AdviceAccess.shared
    @State private var confirming = false

    var body: some View {
        Section {
            NavigationLink {
                List {
                    Section("语境辨义") {
                        LabeledContent("本机授权",value:access.consentLabel)
                        if let record = access.record, !record.granted, record.generation > 0 {
                            Text("授权已撤回，学习卡和复习进度已保留。").font(.footnote)
                                .accessibilityIdentifier("advice.revoked")
                        }
                        if let row = access.record,!row.notice.isEmpty { LabeledContent("告知版本",value:row.notice) }
                        LabeledContent("在线服务",value:access.serviceLabel)
                        if AdviceDeployment.approved == nil || access.blockedSession {
                            Text("仍可离线查词和手动选择。恢复网络后不会自动发送。")
                                .font(.footnote).foregroundStyle(Theme.secondary)
                        }
                        if access.revocationFailed { Text("撤回未保存，请重试，重启后请重新核对。旧授权可能仍在本机，本次运行继续阻止发送。") }
                        if access.record?.granted == true {
                            Button(access.revocationFailed ? "重试撤回" : "撤回授权",role:.destructive) {
                                confirming = true
                            }.frame(minHeight:50).disabled(access.busy).accessibilityIdentifier("advice.revoke")
                        } else if access.record == nil && !access.busy {
                            Button("重试读取") { Task { await access.reload() } }
                        }
                    }
                    Section("何时使用 AI") {
                        Text("从查词卡主动发起，核对内容并授权后才会发送。建议只帮你辨别词义，由你决定收藏哪一项。")
                    }
                    Section("发送与保留") {
                        Text("每次只发送单句、目标词及位置、公开词典候选。短文可能只有这一句。材料标题、手填内容和复习记录保留在本机。")
                        if let site = AdviceDeployment.approved, site.verified {
                            Text("\(site.recipient) → DeepSeek · \(site.region) · \(site.notice)")
                            Text(site.retentionAndTraining)
                            Text(site.cost)
                            Text("接收方可见来源 IP、时间及请求头。撤回不能收回已发内容或保证退款。")
                        }
                    }
                }
                .navigationTitle("AI 与隐私")
                .alert("撤回语境辨义授权？",isPresented:$confirming) {
                    Button("取消",role:.cancel) {}
                    Button("确认撤回",role:.destructive) { Task { await access.revoke() } }
                        .accessibilityIdentifier("advice.confirmRevoke")
                } message: {
                    Text("停止新请求并清除临时建议，保留学习卡。已发送内容无法追回，取消不保证退款。")
                }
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
