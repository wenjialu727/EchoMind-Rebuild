import SwiftUI

private enum MaterialAction: String {
    case rename = "修改标题"
    case edit = "编辑正文"
    case toggle = "学习状态"
    case erase = "删除材料"
}

private struct MaterialRequest: Identifiable {
    let id = UUID()
    let material:String
    let action:MaterialAction
}

private struct LibraryOutcome {
    let message:String
    var undo:MaterialInspection?
    var previous:String?
}

struct MaterialLibrary: View {
    let items:[MaterialPreview]
    @Environment(StudyData.self) private var data
    @Environment(TextFlow.self) private var flow
    @Environment(\.dynamicTypeSize) private var typeSize
    private var filter:String { data.libraryRoute.filter }
    @State private var request:MaterialRequest?
    @State private var outcome:LibraryOutcome?
    @State private var saving = false
    private var visible:[MaterialPreview] {
        items.filter { filter == "all" || $0.kind == filter }
    }

    var body: some View {
        let rows = visible
        return VStack(alignment:.leading,spacing:12) {
            Picker("材料类型",selection:Binding(get:{ filter },set:{ data.libraryRoute.select($0) })) {
                Text("全部").tag("all")
                Text("阅读").tag("reading")
                Text("听力").tag("listening")
            }.pickerStyle(.segmented).frame(minHeight:44)
            .accessibilityIdentifier("library.filter")
            if let draft = data.page?.draft {
                if draft { DraftShortcut(title:data.page?.draftTitle) }
            } else { DataNotice(message:"草稿暂时无法读取") }
            if let outcome {
                HStack {
                    Text(outcome.message).font(.subheadline)
                    Spacer()
                    if let marked = outcome.undo, let previous = outcome.previous {
                        Button("撤销") { undo(marked,to:previous) }.frame(minHeight:44)
                    }
                    Button { self.outcome = nil } label: {
                        Image(systemName:"xmark").frame(width:44,height:44)
                    }.accessibilityLabel("关闭提示")
                }.disabled(saving).padding(.leading,12).background(Theme.selection,in:RoundedRectangle(cornerRadius:14))
            }
            if rows.isEmpty {
                if items.isEmpty {
                    Text("点右上角加号导入材料，或先体验下面的内容。")
                        .font(.subheadline).foregroundStyle(Theme.secondary)
                } else {
                    Button("该类型还没有材料，显示全部") { data.libraryRoute.all() }.frame(minHeight:44)
                }
            } else {
                Text("\(rows.count) 份材料").font(.subheadline).foregroundStyle(Theme.secondary)
                LazyVStack(spacing:0) {
                    ForEach(rows) { item in
                        line(item)
                        if item.id != rows.last?.id { Divider().padding(.leading,70) }
                    }
                }.background(Theme.surface,in:RoundedRectangle(cornerRadius:20))
            }
            if filter != "listening" { ReadingCard() }
            if filter != "reading" { ListeningButton() }
        }
        .sheet(item:$request) { job in
            MaterialSheet(job:job) { result in
                if job.action == .erase, flow.notice?.id == job.material { flow.notice = nil }
                outcome = result
                request = nil
            }
        }
    }

    private func line(_ item:MaterialPreview) -> some View {
        let listening = item.kind == "listening"
        let meter = item.meter
        let tint = listening ? Theme.listening : Theme.blue
        return HStack(spacing:4) {
            Button { data.reading = ReaderDestination(material:item.id) } label: {
                HStack(spacing:12) {
                    Image(systemName:item.symbol)
                        .font(.title2).foregroundStyle(tint).frame(width:45,height:52)
                        .background(listening ? Theme.listeningSurface : Theme.selection,in:RoundedRectangle(cornerRadius:12))
                    VStack(alignment:.leading,spacing:6) {
                        Text(item.title).font(.headline).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                        Text("\(item.sourceTitle) · \(meter.title)").font(.footnote).foregroundStyle(Theme.secondary)
                        if let value = meter.fraction { ProgressView(value:value).tint(tint) }
                    }
                    Spacer(minLength:0)
                }.multilineTextAlignment(.leading).contentShape(Rectangle()).frame(minHeight:68)
            }.buttonStyle(.plain).accessibilityIdentifier("library.open")
            Menu {
                Button("修改标题") { present(.rename,item) }
                if !listening { Button("编辑正文") { present(.edit,item) } }
                Button(item.state == "done" ? "恢复学习":"标记完成") { present(.toggle,item) }
                Button("删除材料",role:.destructive) { present(.erase,item) }
            } label: {
                Image(systemName:"ellipsis").font(.title3).frame(width:44,height:44)
            }.accessibilityLabel("\(item.title)，更多操作").accessibilityIdentifier("library.more")
        }.padding(.leading,14).padding(.trailing,6).padding(.vertical,9)
    }

    private func present(_ action:MaterialAction,_ item:MaterialPreview) {
        request = MaterialRequest(material:item.id,action:action)
    }

    private func undo(_ marked:MaterialInspection,to state:String) {
        guard !saving else { return }
        saving = true
        Task {
            defer { saving = false }
            do {
                _ = try await StudyDatabase.shared.access { try $0.setMaterialState(marked,to:state) }
                outcome = LibraryOutcome(message:"已撤销")
            } catch { outcome = LibraryOutcome(message:"材料状态可能已变化，请重新核对。") }
            await data.refresh()
        }
    }
}

private struct MaterialSheet: View {
    let job:MaterialRequest
    let complete:(LibraryOutcome) -> Void
    @Environment(StudyData.self) private var data
    @Environment(\.dismiss) private var dismiss
    @State private var base:MaterialInspection?
    @State private var text = ""
    @State private var busy = false
    @State private var problem:String?
    @State private var confirmLeave = false
    @State private var confirmErase = false
    @State private var stale = false
    @State private var operation = UUID().uuidString.lowercased()

    private var changed:Bool {
        guard let base else { return false }
        switch job.action {
        case .rename: return !base.title.utf8.elementsEqual(text.utf8)
        case .edit: return !base.body.utf8.elementsEqual(TextInput.lines(text).utf8)
        default: return false
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:14) {
                    if let base {
                        Text(base.title).font(.title2.bold())
                        controls(base)
                    }
                    if busy { ProgressView("正在处理") }
                    if let problem {
                        Text(problem).font(.subheadline).foregroundStyle(Theme.destructive)
                        if base == nil { Button("重试") { load() }.frame(minHeight:44) }
                    }
                }.disabled(busy).frame(maxWidth:.infinity,alignment:.leading).padding(20)
            }
            .paperPage().scrollDismissesKeyboard(.interactively)
            .navigationTitle(job.action.rawValue).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button("取消") { if changed { confirmLeave = true } else { dismiss() } }.disabled(busy)
                }
            }
            .alert("放弃未保存的修改？",isPresented:$confirmLeave) {
                Button("继续编辑",role:.cancel) {}
                Button("放弃",role:.destructive) { dismiss() }
            }
            .alert("确认删除这份材料？",isPresented:$confirmErase) {
                Button("取消",role:.cancel) {}
                Button("永久删除",role:.destructive) { if let base { save(base) } }
            } message: { Text("删除后全文和学习位置无法恢复，收藏原句及复习进度保留。") }
            .onAppear { if base == nil && !busy { load() } }
        }
        .interactiveDismissDisabled(changed || busy)
    }

    @ViewBuilder private func controls(_ item:MaterialInspection) -> some View {
        switch job.action {
        case .rename:
            let trimmed = text.trimmingCharacters(in:.whitespacesAndNewlines)
            let valid = (1...100).contains(trimmed.count)
            TextField("标题",text:$text).textFieldStyle(.roundedBorder).submitLabel(.done)
                .accessibilityIdentifier("material.title")
            Text(valid ? "\(trimmed.count) / 100 字":"请输入 1–100 字标题").font(.footnote)
            Button("保存标题") { save(item) }.buttonStyle(.borderedProminent)
                .disabled(!valid || trimmed.utf8.elementsEqual(item.title.utf8) || stale)
        case .edit:
            let input = TextInput(title:"",body:text)
            Text("当前 V\(item.version) · 保存新版本不会改变以前收藏的原句。离开前请先保存。")
                .font(.subheadline).foregroundStyle(Theme.secondary)
            if item.source == "image" { OriginalPhotoButton(id:item.id) }
            TextEditor(text:$text).font(.system(.title3,design:.serif)).lineSpacing(6)
                .frame(height:300).clipShape(RoundedRectangle(cornerRadius:14))
                .autocorrectionDisabled().accessibilityLabel("修订正文").accessibilityIdentifier("material.body")
            Text(input.issue ?? "\(input.count) / 50,000 字").font(.footnote)
            Button("保存新版本") { save(item) }.buttonStyle(.borderedProminent)
                .disabled(!changed || input.issue != nil || stale)
        case .toggle:
            Text(item.state == "done" ? "恢复后将重新进入学习列表，保留上次位置。" : "完成后从首页继续学习中移除，学习位置和生词仍保留。")
            Button(item.state == "done" ? "恢复学习":"标记完成") { save(item) }
                .buttonStyle(.borderedProminent).disabled(stale)
        case .erase:
            Text("将删除 \(item.version) 个正文版本和这份材料的学习进度。")
            if item.asset != nil { Text("应用内的原图也会删除，相册不受影响。") }
            if item.source == "recording" || item.source == "audio" { Text("本机保存的音频及所有原声回听位置也会删除，原文件不受影响。") }
            else if item.kind == "listening" { Text(ListeningResource.available ? "内置音频仍可体验。" : "体验入口仍保留英文原稿，当前没有可用音频。") }
            Text("保留 \(item.origins.count) 处原句快照、生词卡和复习进度。删除后仅可查看快照。")
            Button("删除材料",role:.destructive) { confirmErase = true }
                .buttonStyle(.bordered).disabled(stale)
        }
    }

    private func load() {
        guard !busy else { return }
        busy = true
        problem = nil
        let id = job.material
        Task {
            defer { busy = false }
            do {
                let value = try await StudyDatabase.shared.access { try $0.inspectMaterial(id) }
                base = value
                text = job.action == .rename ? value.title : value.body
            } catch { problem = "无法核对材料及关联内容，未执行修改。请重试。" }
        }
    }

    private func save(_ item:MaterialInspection) {
        guard !busy, !stale else { return }
        busy = true
        problem = nil
        let value = text, op = operation
        Task {
            defer { busy = false }
            do {
                let result: LibraryOutcome
                switch job.action {
                case .rename:
                    try await StudyDatabase.shared.access { try $0.renameMaterial(item,title:value) }
                    result = LibraryOutcome(message:"标题已更新")
                case .edit:
                    let lost = try await StudyDatabase.shared.access { try $0.revise(item,body:value,op:op) }
                    result = LibraryOutcome(message:lost ? "正文已更新，未能定位上次阅读处，将从开头阅读。" : "已保存 V\(item.version+1)")
                case .toggle:
                    let state = item.state == "done" ? "active" : "done"
                    let updated = try await StudyDatabase.shared.access { try $0.setMaterialState(item,to:state) }
                    result = LibraryOutcome(message:state == "done" ? "已完成":"已恢复学习",undo:updated,previous:item.state)
                case .erase:
                    try await StudyDatabase.shared.access { try $0.eraseMaterial(item,op:op) }
                    result = LibraryOutcome(message:"已删除材料，生词与复习进度已保留。")
                }
                await data.refresh()
                complete(result)
            } catch ImportFailure.stale {
                stale = true
                problem = "材料或关联已变化，请复制需保留的修改，关闭后重新核对。"
            } catch {
                problem = "未能确认保存结果。请检查存储后重试，输入仍保留。"
            }
        }
    }
}
