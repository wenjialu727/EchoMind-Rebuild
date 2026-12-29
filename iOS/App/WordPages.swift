import SwiftUI

struct ContextLine: View {
    let context: ReadingContext
    var body: some View {
        Text(styled).font(.system(.body,design:.serif)).lineSpacing(5)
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
            LazyVStack(spacing:2) {
                ForEach(filtered) { word in
                    NavigationLink {
                        WordDetail(id:word.id)
                    } label: {
                        HStack {
                            VStack(alignment:.leading,spacing:5) {
                                Text(word.display_word).font(.system(.title2,design:.serif))
                                Text(word.meaning).lineLimit(2).foregroundStyle(Theme.secondary)
                            }
                            Spacer()
                            VStack(alignment:.trailing,spacing:6) {
                                Text(word.paused ? "已暂停" : (word.due_day == nil ? "未学" : "学习中"))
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
    @State private var item: CardInfo?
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
                        Text(item.paused ? "已暂停" : "等级 \(item.level) · " + (item.due.map { "下次复习 \($0)" } ?? "尚未学习"))
                            .font(.subheadline)
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(16)
                        .background(Theme.surface,in:RoundedRectangle(cornerRadius:20))
                    Text("原始语境 · \(item.sources.count)").font(.headline)
                    if item.sources.isEmpty { Text("暂无关联出处，学习进度已保留。") }
                    ForEach(item.sources) { source in
                        VStack(alignment:.leading,spacing:12) {
                            Text(source.title).font(.headline)
                            Text((source.source_kind == "reading" ? "阅读" : "听力") + " · V\(source.version_no)")
                                .font(.footnote).foregroundStyle(Theme.secondary)
                            ContextLine(context:source.context)
                            if source.live_id == nil {
                                Text("原材料已删除，保留收藏时的原句。").foregroundStyle(Theme.secondary)
                            } else {
                                NavigationLink("回看原文") { HistoryPage(source:source) }
                                    .frame(minHeight:44).foregroundStyle(Theme.blue).accessibilityIdentifier("word.original")
                            }
                        }.padding(16).background(Theme.surface,in:RoundedRectangle(cornerRadius:20))
                    }
                }.padding(18)
            } else if failed {
                Text("学习卡暂不可用")
                Button("重试") { retry += 1 }
            } else { ProgressView() }
        }
        .paperPage().navigationTitle("学习卡").navigationBarTitleDisplayMode(.inline)
        .task(id:retry) {
            failed = false
            let cardID = id
            do { item = try await StudyDatabase.shared.access { try $0.card(cardID) } }
            catch { failed = true }
        }
    }
}

private struct HistoryPage: View {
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
