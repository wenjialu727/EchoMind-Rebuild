import SwiftUI

struct ContextLine: View {
    let context: ReadingContext
    var style:Font.TextStyle = .body
    var body: some View {
        Text(styled).font(.system(style,design:.serif)).lineSpacing(5)
            .frame(maxWidth:.infinity,alignment:.leading)
    }
    private var styled: AttributedString {
        let text = context.sentence
        let word = context.relative
        guard let value = word.slice(in:text),value.utf8.elementsEqual(context.surface.utf8) else {
            return AttributedString(text)
        }
        let source = text as NSString
        var result = AttributedString(source.substring(to:word.start))
        var target = AttributedString(value)
        target.backgroundColor = Theme.highlight
        target.foregroundColor = Theme.highlightText
        result += target
        result += AttributedString(source.substring(from:word.start+word.length))
        return result
    }
}

struct WordList: View {
    let words: [WordPreview]
    @Environment(\.dynamicTypeSize) private var type
    @State private var query = ""
    var body: some View {
        let key = query.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        let filtered = words.filter { key.isEmpty || $0.display_word.lowercased().contains(key) }
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Image(systemName:"magnifyingglass").foregroundStyle(Theme.secondary)
                TextField("搜索英文表达",text:$query).textInputAutocapitalization(.never).autocorrectionDisabled()
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName:"xmark.circle").frame(width:44,height:44) }
                        .accessibilityLabel("清空搜索")
                }
            }.padding(.horizontal,12).frame(minHeight:46).background(Theme.surface,in:RoundedRectangle(cornerRadius:14))
            if filtered.isEmpty { Text("没有匹配的生词").foregroundStyle(Theme.secondary) }
            else {
                Text("\(filtered.count) 个义项 · 按最近收藏排列")
                    .font(.subheadline).foregroundStyle(Theme.secondary)
            }
            LazyVStack(spacing:2) {
                ForEach(filtered) { word in
                    NavigationLink {
                        WordDetail(id:word.id)
                    } label: {
                        HStack {
                            VStack(alignment:.leading,spacing:5) {
                                Text(word.display_word).font(.system(.title2,design:.serif))
                                Text(word.meaning).lineLimit(type.isAccessibilitySize ? nil : 2).foregroundStyle(Theme.secondary)
                            }
                            Spacer()
                            VStack(alignment:.trailing,spacing:6) {
                                Text(word.paused ? "已暂停" : (word.due_day == nil ? "未学" : "学习中"))
                                    .foregroundStyle(word.paused ? Theme.secondary : Theme.blue)
                                    .padding(.horizontal,8).padding(.vertical,4)
                                    .background(Theme.selection,in:Capsule())
                                Text("\(word.origins) 处")
                            }.font(.footnote).foregroundStyle(Theme.secondary)
                            Image(systemName:"chevron.right").font(.caption).foregroundStyle(Theme.secondary)
                        }
                        .padding(14).frame(minHeight:80).background(Theme.surface)
                    }.buttonStyle(.plain).accessibilityIdentifier("word.open")
                }
            }.clipShape(RoundedRectangle(cornerRadius:20))
        }
    }
}

struct WordDetail: View {
    let id: String
    @Environment(\.dismiss) private var dismiss
    @Environment(StudyData.self) private var data
    @State private var selected: WordOrigin?
    @State private var action: String?
    @State private var busy = false
    @State private var warning: String?
    @State private var operation = UUID().uuidString
    @State private var item: CardInfo?
    @State private var versions:[String:Int] = [:]
    @State private var failed = false
    @State private var retry = 0
    var body: some View {
        ScrollView {
            if let item {
                LazyVStack(alignment:.leading,spacing:14) {
                    VStack(alignment:.leading,spacing:10) {
                        Text(item.word).font(.system(.largeTitle,design:.serif).bold())
                        Text(item.meaning).font(.title3)
                        Text(item.kind == "dictionary" ? "本地词典 · WordNet" : "个人释义").foregroundStyle(Theme.secondary)
                        Divider()
                        Text("等级 \(item.level) · " + (item.due.map { "下次复习 \($0)" } ?? "尚未学习"))
                            .font(.subheadline)
                        Button { action = "pause" } label: {
                            Label(item.paused ? "恢复复习" : "暂停复习",systemImage:item.paused ? "play.circle" : "pause.circle")
                                .frame(minHeight:44)
                        }.disabled(busy).accessibilityIdentifier("word.pause")
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(16)
                        .background(Theme.surface,in:RoundedRectangle(cornerRadius:20))
                    Text("原始语境 · \(item.sources.count)").font(.headline)
                    if item.sources.isEmpty { Text("暂无关联出处，学习进度已保留。") }
                    ForEach(Array(item.sources.enumerated()),id:\.element.id) { index,source in
                        sourceCard(source,index:index+1)
                    }
                }.padding(18)
            } else if failed {
                Text("学习卡暂不可用")
                Button("重试") { retry += 1 }
            } else { ProgressView() }
        }
        .paperPage().navigationTitle("学习卡").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let item {
                ToolbarItem(placement:.primaryAction) {
                    Menu {
                        Button("永久删除",role:.destructive) { operation = UUID().uuidString; action = "delete" }
                    } label: { Image(systemName:"ellipsis.circle").frame(width:44,height:44) }
                    .accessibilityLabel("学习卡操作").disabled(busy)
                }
            }
        }
        .confirmationDialog(action == "delete" ? "永久删除学习卡？" : (item?.paused == true ? "恢复复习？":"暂停复习？"),
                            isPresented:Binding(get:{ action != nil },set:{ if !$0 { action = nil } }), titleVisibility:.visible) {
            if let item {
                if action == "delete" {
                    Button("永久删除",role:.destructive) { apply(item,delete:true) }
                    if !item.paused { Button("改为暂停") { apply(item,delete:false) } }
                } else { Button("确认") { apply(item,delete:false) } }
            }
            Button("取消",role:.cancel) {}
        } message: {
            if let item {
                Text("\(item.word) · \(item.meaning) · \(item.sources.count) 处 · 等级 \(item.level)\n" +
                     (action == "delete" ? "将清除该卡、出处关联和复习明细。保留原材料、其他义项和当日用量。无法撤销。" :
                        "保留成绩、出处与原到期时间。暂停会结束当前未完成题。"))
            }
        }
        .alert("未能更新",isPresented:Binding(get:{ warning != nil },set:{ if !$0 { warning = nil } })) {
            Button("重新读取") { retry += 1 }
            Button("取消",role:.cancel) {}
        } message: { Text(warning ?? "") }
        .sheet(item:$selected) { source in
            if let item { MoveSheet(info:item,source:source) { retry += 1 } }
        }
        .task(id:retry) {
            failed = false
            let cardID = id
            do {
                let loaded = try await StudyDatabase.shared.access { store in
                    (try store.card(cardID),try store.sourceVersions(cardID))
                }
                guard !Task.isCancelled else { return }
                versions = loaded.1
                item = loaded.0
            }
            catch { item = nil; failed = true }
        }
    }

    private func sourceCard(_ source:WordOrigin,index:Int) -> some View {
        let version = versions[source.id]
        let kind = source.source_kind == "reading" ? "阅读" : "听力"
        let label = "第 \(index) 处，\(source.title)，\(source.sentence)"
        let status = source.live_id == nil ? "快照" : version == source.version_no ? "当前版本" : "历史版本"
        return VStack(alignment:.leading,spacing:12) {
            Text(source.title).font(.headline)
            Label("\(kind) · \(status) V\(source.version_no)",
                  systemImage:source.live_id == nil ? "doc.text" : version == source.version_no ? "book" : "clock.arrow.circlepath")
                .font(.footnote.weight(.medium)).foregroundStyle(Theme.blue)
            ContextLine(context:source.context)
            if source.live_id == nil {
                Text("原材料已删除，保留收藏时的原句。").font(.subheadline).foregroundStyle(Theme.secondary)
            }
            VoiceReplay(source:source)
            Divider()
            HStack(spacing:14) {
                if source.live_id != nil {
                    NavigationLink("回看原文") { HistoryPage(source:source) }
                        .frame(minHeight:44).foregroundStyle(Theme.blue)
                        .accessibilityLabel("回看原文，\(label)").accessibilityIdentifier("word.original")
                    Spacer()
                }
                Button("改选这一处") { selected = source }.frame(minHeight:44).disabled(busy)
                    .accessibilityLabel("改选，\(label)").accessibilityIdentifier("word.move")
            }
        }.padding(16).frame(maxWidth:.infinity,alignment:.leading)
            .background(Theme.surface,in:RoundedRectangle(cornerRadius:20))
    }

    private func apply(_ info:CardInfo,delete:Bool) {
        guard !busy else { return }
        busy = true
        let op = operation
        Task {
            defer { busy = false }
            do {
                try await StudyDatabase.shared.access { store in
                    if delete { try store.erase(info,op:op) }
                    else { try store.setPaused(info,!info.paused) }
                }
                if delete { dismiss() } else { retry += 1 }
                await data.refresh()
            } catch { warning = "数据已变化或暂时不可写，请重新核对学习卡。" }
        }
    }
}

struct HistoryPage: View {
    let source: WordOrigin
    @State private var past: PastText?
    @State private var failed = false
    var body: some View {
        VStack {
            if let past {
                Text("只读 · 收藏版本 V\(source.version_no) · 当前 V\(past.current)")
                    .font(.subheadline).frame(maxWidth:.infinity).padding(10).background(Theme.selection)
                HistoricalSurface(index:ReadingIndex(text:past.body,material:source.origin_id,version:source.version_no),word:past.word)
            } else if failed {
                Text("原版本无法核对，仅显示原句快照。")
                ContextLine(context:source.context).padding(20)
            } else { ProgressView() }
        }.paperPage().navigationTitle(source.title).navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden,for:.tabBar)
        .task {
            let origin = source
            do { past = try await StudyDatabase.shared.access { try $0.history(origin) } }
            catch { failed = true }
        }
    }
}

private struct HistoricalSurface: UIViewRepresentable {
    let index: ReadingIndex
    let word: TextRange
    @ScaledMetric(relativeTo:.title3) private var size: CGFloat = 22
    func makeUIView(context:Context) -> ReaderTextView {
        let view = ReaderTextView()
        view.seekHistory = true
        view.accessibilityCustomActions = nil
        return view
    }
    func updateUIView(_ view:ReaderTextView,context:Context) {
        view.anchor = word.start
        view.apply(index:index,saved:[:],selected:word,size:size)
    }
}
