import SwiftUI
import UIKit

private struct BookSurface: UIViewRepresentable {
    let model: ReaderModel
    let index: ReadingIndex
    let book: ReadingBook
    let obstruction: CGFloat
    @ScaledMetric(relativeTo:.title3) private var size: CGFloat = 22

    final class Coordinator: NSObject, UITextViewDelegate {
        let model: ReaderModel
        var selected: TextRange?
        var speaking: TextRange?
        var height: CGFloat = 0
        var font: CGFloat = 0
        init(_ model:ReaderModel) { self.model = model }
        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate { settled(scrollView) }
        }
        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { settled(scrollView) }
        func scrollViewDidScrollToTop(_ scrollView: UIScrollView) { settled(scrollView) }
        private func settled(_ scroll:UIScrollView) {
            guard let view = scroll as? ReaderTextView else { return }
            let result = view.settled()
            model.moved(result.offset,end:result.end)
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(model) }
    func makeUIView(context:Context) -> ReaderTextView {
        let view = ReaderTextView()
        view.delegate = context.coordinator
        view.contentInsetAdjustmentBehavior = .never
        view.choose = { [weak model] word in model?.pick(word) }
        view.onLayout = { [weak model] long in model?.long = long }
        return view
    }
    func updateUIView(_ view:ReaderTextView,context:Context) {
        let coordinator = context.coordinator
        view.anchor = book.listening ? 0 : model.anchor
        let line = model.current == nil ? model.timeline?.active(model.anchor) : nil
        view.apply(index:index,saved:book.marks,selected:model.current,size:size,speaking:line)
        if coordinator.speaking != line || coordinator.font != size {
            coordinator.speaking = line
            if let line,!view.isDragging,!view.isDecelerating,!UIAccessibility.isVoiceOverRunning {
                view.layoutIfNeeded()
                view.scrollRangeToVisible(NSRange(location:line.start,length:line.length))
            }
        }
        if coordinator.selected != model.current || coordinator.height != obstruction || coordinator.font != size {
            coordinator.selected = model.current
            coordinator.height = obstruction
            coordinator.font = size
            view.layoutIfNeeded()
            view.avoid(model.current,height:obstruction)
        }
    }
}

struct StudyReader: View {
    let id: String?
    let closeID: String
    let close: () -> Void
    @Environment(StudyData.self) private var data
    @Environment(\.scenePhase) private var phase
    @State private var model = ReaderModel()

    var body: some View {
        @Bindable var reader = model
        Group {
            if let index = model.index, let book = model.book {
                GeometryReader { area in
                    let hasFeedback = model.visibleAdvice != nil || model.adviceNote != nil
                    let height = area.size.height * (model.expanded ? 0.85 : hasFeedback ? 0.68 : 0.54)
                    ZStack(alignment:.bottom) {
                        BookSurface(model:model,index:index,book:book,obstruction:model.current == nil ? 0 : height)
                            .safeAreaInset(edge:.bottom) { if book.listening && model.current == nil { Color.clear.frame(height:92) } }
                            .allowsHitTesting(!model.expanded && !model.saving)
                        if let current = model.current {
                            if model.expanded {
                                Color.black.opacity(0.16).onTapGesture { model.pick(nil) }
                            }
                            LookupPanel(model:model,word:current.slice(in:index.text) ?? "")
                                .frame(height:height)
                                .background(Theme.surface,in:UnevenRoundedRectangle(topLeadingRadius:27,topTrailingRadius:27))
                                .shadow(color:.black.opacity(0.09),radius:12,y:-3)
                        } else {
                            footer
                        }
                    }
                }
            } else if let error = model.problem {
                VStack {
                    Text(error)
                    Button("重试") { Task { await model.open(id,data:data) } }
                }
            } else { ProgressView("正在打开正文") }
        }
        .paperPage()
        .navigationTitle(model.book?.doc.title ?? "阅读")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
        .toolbar {
            if let book = model.book {
                ToolbarItem(placement:.principal) {
                    VStack(spacing:1) {
                        Text(book.doc.title).font(.headline).lineLimit(1)
                        Text(sourceLabel(book)).font(.caption2).foregroundStyle(Theme.secondary).lineLimit(1)
                    }.accessibilityElement(children:.combine)
                }
            }
            ToolbarItem(placement:.cancellationAction) {
                Button("关闭") {
                    model.protect { model.stopSound(); model.switchTo(nil); close() }
                }.accessibilityIdentifier(closeID).disabled(model.saving)
            }
            if let book = model.book, !book.preview, model.current == nil {
                ToolbarItem(placement:.primaryAction) {
                    Menu {
                        if let doc = model.book?.doc, doc.source == "image" { OriginalPhotoButton(id:doc.id) }
                        Button(book.state == "done" ? "恢复学习" : "标记完成") { model.askingFinish = true }
                    } label: { Image(systemName:"ellipsis.circle").frame(width:44,height:44) }
                    .disabled(model.saving).accessibilityLabel("阅读操作")
                }
            }
        }
        .task { await model.open(id,data:data) }
        .onChange(of:phase) { _,next in if next == .background { model.stopSound(); model.cancelAdvice(); model.record() } }
        .onDisappear { model.stopSound(); model.cancelAdvice(); model.record() }
        .alert("放弃手填内容？",isPresented:$reader.askingDiscard) {
            Button("继续编辑",role:.cancel) { model.decision(discard:false) }
            Button("放弃",role:.destructive) { model.decision(discard:true) }
        }
        .sheet(isPresented:$reader.askingSeparate) {
            OccurrenceChoiceSheet(model:model)
        }
        .confirmationDialog(model.book?.state == "done" ? "恢复到继续学习？" : "确认完成这份材料？",
                            isPresented:$reader.askingFinish,titleVisibility:.visible) {
            Button("确认") { model.complete() }
            Button("取消",role:.cancel) {}
        }
        .onChange(of:model.detail) { _,next in if next == nil { model.refreshMarks() } }
        .sheet(isPresented:Binding(get:{model.detail != nil},set:{if !$0 { model.detail = nil }})) {
            if let id = model.detail {
                NavigationStack {
                    WordDetail(id:id).toolbar {
                        ToolbarItem(placement:.confirmationAction) { Button("关闭") { model.detail = nil } }
                    }
                }
            }
        }
    }

    private func sourceLabel(_ book:ReadingBook) -> String {
        if book.preview { return "体验稿 · 收藏后加入材料库" }
        let kind = book.listening ? "听力原稿" : book.doc.source == "image" ? "图片识别" : "阅读"
        return "\(kind) · V\(book.doc.version)"
    }

    private var footer: some View {
        VStack(spacing:4) {
            if let error = model.problem {
                HStack {
                    Text(error).font(.footnote)
                    Button("重试") { model.problem = nil; model.record() }
                }
            } else if let result = model.saved {
                HStack {
                    Label(model.movedCard ? "已改选这一处" : result.added ? "已收藏到生词本" : "此处已收藏",
                          systemImage:"checkmark.circle.fill").font(.subheadline).foregroundStyle(Theme.blue)
                    Spacer()
                    Button("查看") { model.detail = result.cardID }.frame(minWidth:44,minHeight:44).accessibilityIdentifier("lookup.detail")
                    Button("收起") { model.saved = nil }.frame(minWidth:44,minHeight:44)
                }
                .padding(.horizontal,16).background(Theme.surface,in:RoundedRectangle(cornerRadius:16))
                .padding(.horizontal,12)
            } else if model.canUndo {
                Button("已完成 · 撤销") { model.complete() }.frame(minHeight:44)
            } else if model.atEnd && model.book?.state == "active" {
                Button("已到末尾 · 标记完成") { model.askingFinish = true }.frame(minHeight:44)
            }
            if model.book?.listening == true { AudioStrip(model:model) }
            else if model.long {
                HStack {
                    ProgressView(value:Double(model.percent),total:100)
                    Text("\(model.percent)%").font(.footnote.monospacedDigit())
                }.padding(.horizontal,20)
            }
        }
        .frame(maxWidth:.infinity).background(Theme.paper).disabled(model.saving)
    }
}

private struct ManualField: UIViewRepresentable {
    let model: ReaderModel
    final class Delegate: NSObject, UITextViewDelegate {
        let model: ReaderModel
        init(_ model:ReaderModel) { self.model = model }
        func textViewDidChange(_ textView: UITextView) {
            model.composing = textView.markedTextRange != nil
            if !model.composing { model.draft = textView.text }
        }
        func textViewDidEndEditing(_ textView: UITextView) { textViewDidChange(textView) }
    }
    func makeCoordinator() -> Delegate { Delegate(model) }
    func makeUIView(context:Context) -> UITextView {
        let field = UITextView()
        field.text = model.draft
        field.delegate = context.coordinator
        field.font = .preferredFont(forTextStyle:.body)
        field.adjustsFontForContentSizeCategory = true
        field.backgroundColor = UIColor(Theme.paper)
        field.textColor = UIColor(Theme.ink)
        field.accessibilityLabel = "个人释义"
        return field
    }
    func updateUIView(_ field:UITextView,context:Context) { field.isEditable = !model.saving }
}

private struct LookupPanel: View {
    let model: ReaderModel
    let word: String
    var body: some View {
        VStack(spacing:5) {
            Capsule().fill(Theme.secondary.opacity(0.4)).frame(width:38,height:5)
                .frame(maxWidth:.infinity,minHeight:20).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance:8).onEnded { event in
                    if event.translation.height < -15 { model.expanded = true }
                    if event.translation.height > 15 {
                        if model.expanded { model.expanded = false } else { model.pick(nil) }
                    }
                })
            HStack {
                Text(word).font(.system(.title2,design:.serif).bold()).lineLimit(1)
                Spacer()
                Button(model.expanded ? "收起" : "展开") { model.expanded.toggle() }.frame(minWidth:44,minHeight:44)
                Button { model.pick(nil) } label: { Image(systemName:"xmark.circle.fill").frame(width:44,height:44) }
                    .accessibilityLabel("关闭查词")
            }
            ScrollView {
                VStack(alignment:.leading,spacing:10) {
                    if let context = model.context {
                        Button { model.expanded = true } label: {
                            ContextLine(context:context).lineLimit(model.expanded ? nil : 2)
                                .frame(minHeight:44).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityHint("展开完整原句和所有义项")
                    } else { Text("无法核对原句，请重新点词。") }
                    if model.personal {
                        ManualField(model:model).frame(height:104).clipShape(RoundedRectangle(cornerRadius:12))
                        HStack {
                            Text("\(model.draft.trimmingCharacters(in:.whitespacesAndNewlines).count) / 200")
                            Spacer()
                            Button("返回候选") {
                                model.protect { model.personal = false; model.draft = ""; model.composing = false }
                            }.frame(minHeight:44)
                        }.font(.footnote)
                    } else {
                        if model.checking { ProgressView("正在查词") }
                        else if model.unavailable {
                            Text("离线词典暂不可用，可以手填。")
                            Button("重试查词") { model.lookup() }
                        } else if model.entries.isEmpty { Text("离线词典未收录") }
                        HStack(alignment:.top,spacing:12) {
                            if !model.entries.isEmpty { AdviceAction(model:model) }
                            Spacer(minLength:0)
                            Button { model.personal = true; model.expanded = true; model.selected = nil } label: {
                                Label("手填释义",systemImage:"square.and.pencil").font(.footnote).frame(minHeight:44)
                            }.accessibilityIdentifier("lookup.manual")
                        }
                        ForEach(model.expanded ? model.entries : Array(model.entries.prefix(3))) { entry in
                            candidate(entry)
                        }
                        if model.entries.count > 3 && !model.expanded {
                            Button("全部 \(model.entries.count) 个义项") { model.expanded = true }.frame(minHeight:44)
                        }
                        if !model.entries.isEmpty {
                            Text("WordNet 3.0 · Chinese Open WordNet").font(.caption).foregroundStyle(Theme.secondary)
                        }
                    }
                    if let error = model.problem { Text(error).foregroundStyle(Theme.destructive) }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }.id(model.current).scrollDismissesKeyboard(.interactively)
            Button { model.confirm() } label: {
                Text(model.saving ? "正在收藏…" : "确认收藏").font(.headline)
                    .frame(maxWidth:.infinity,minHeight:52)
                    .foregroundStyle(Theme.onBlue).background(Theme.blue,in:RoundedRectangle(cornerRadius:15))
            }
            .disabled(model.choice == nil || model.context == nil)
            .opacity(model.choice == nil || model.context == nil ? 0.45 : 1)
            .accessibilityIdentifier("lookup.confirm")
        }
        .padding(.horizontal,20).padding(.bottom,8).disabled(model.saving)
    }

    private func candidate(_ entry:DictionaryEntry) -> some View {
        let picked = model.selected?.key == entry.key
        return Button { model.selected = entry } label: {
            HStack {
                Image(systemName:picked ? "checkmark.circle.fill":"circle").foregroundStyle(Theme.blue)
                VStack(alignment:.leading,spacing:3) {
                    if case .recommend(let key,_) = model.visibleAdvice, key == entry.key {
                        Label("AI 建议",systemImage:"sparkles")
                            .font(.footnote).foregroundStyle(Theme.blue)
                    }
                    Text("\(entry.lemma) · \(entry.pos)  \(entry.meaning)").foregroundStyle(Theme.ink)
                    if !entry.translations.isEmpty {
                        Text(entry.gloss).font(.footnote).foregroundStyle(Theme.secondary).lineLimit(model.expanded ? nil : 1)
                    }
                }
                Spacer(minLength:0)
                if picked {
                    Text("已选").font(.caption.bold()).foregroundStyle(Theme.blue)
                        .fixedSize(horizontal:true,vertical:false)
                }
            }
            .padding(10).frame(minHeight:44)
            .background(picked ? Theme.selection:Theme.paper,in:RoundedRectangle(cornerRadius:14))
            .overlay { RoundedRectangle(cornerRadius:14).stroke(Theme.blue,lineWidth:picked ? 1.5 : 0) }
        }.buttonStyle(.plain).accessibilityAddTraits(picked ? .isSelected : [])
            .accessibilityIdentifier("sense."+entry.key)
    }
}
