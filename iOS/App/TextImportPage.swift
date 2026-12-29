import SwiftUI
import UIKit

private struct BodyEditor: UIViewRepresentable {
    let flow: TextFlow

    final class Coordinator: NSObject, UITextViewDelegate {
        let flow: TextFlow
        init(_ flow: TextFlow) { self.flow = flow }
        func textViewDidChange(_ view: UITextView) {
            flow.composing = view.markedTextRange != nil
            guard !flow.composing else { return }
            flow.body = view.text
            flow.selection = view.selectedRange
            flow.change()
        }
        func textViewDidChangeSelection(_ view: UITextView) {
            if view.markedTextRange == nil {
                flow.selection = view.selectedRange
                if flow.composing { textViewDidChange(view) }
            }
        }
        func textViewDidEndEditing(_ view: UITextView) {
            if flow.composing { textViewDidChange(view) }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(flow) }
    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.text = flow.body
        view.backgroundColor = UIColor(Theme.surface)
        view.textColor = UIColor(Theme.ink)
        view.textContainerInset = UIEdgeInsets(top:14,left:10,bottom:14,right:10)
        let font = UIFont.systemFont(ofSize:19)
        let descriptor = font.fontDescriptor.withDesign(.serif) ?? font.fontDescriptor
        view.font = UIFontMetrics.default.scaledFont(for:UIFont(descriptor:descriptor,size:19))
        view.adjustsFontForContentSizeCategory = true
        view.autocorrectionType = .no
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.accessibilityLabel = "正文"
        view.accessibilityIdentifier = "import.body"
        view.selectedRange = flow.selection ?? NSRange(location:flow.body.utf16.count,length:0)
        view.delegate = context.coordinator
        flow.editor = view
        if flow.draft.kind == "text" { Task { @MainActor [weak view] in view?.becomeFirstResponder() } }
        return view
    }
    func updateUIView(_ view: UITextView, context: Context) {
        view.isEditable = !flow.busy
    }
}

struct TextImportPage: View {
    @Environment(StudyData.self) private var data
    @Environment(TextFlow.self) private var flow
    @Environment(\.dynamicTypeSize) private var size
    @State private var exitChoice = false
    @State private var confirmDiscard = false
    @FocusState private var titleFocus: Bool

    var body: some View {
        if flow.screen == .reading, let item = flow.document {
            NavigationStack {
                StudyReader(id:item.id,closeID:"import.close") { flow.presented = false }
            }
        } else { form }
    }

    private var form: some View {
        NavigationStack {
            Group {
                switch flow.screen {
                case .checking:
                    if flow.busy { ProgressView("正在检查草稿") }
                    else {
                        VStack { warning; Button("重试") { flow.load() } }
                    }
                case .resume: resume
                case .adjusting: PhotoAdjustment(flow:flow)
                case .editing: editing
                case .duplicates: duplicate
                case .reading, .preview:
                    if let item = flow.document {
                        ScrollView {
                            Text(item.body).font(.system(.title3,design:.serif)).lineSpacing(7)
                                .frame(maxWidth:.infinity,alignment:.leading).padding(20)
                        }
                    }
                }
            }
            .paperPage()
            .navigationBarTitleDisplayMode(.inline)
            .navigationTitle(heading)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button(flow.screen == .preview || flow.screen == .duplicates || flow.screen == .adjusting ? "返回" : "关闭") {
                        switch flow.screen {
                        case .preview: flow.screen = .duplicates
                        case .duplicates: flow.screen = .editing
                        case .adjusting:
                            flow.photo.begin()
                            if flow.draft.revision > 0 { flow.edit(flow.draft) }
                            else { flow.presented = false }
                        case .editing:
                            hideKeyboard()
                            if flow.draft.revision == 0 && flow.title.isEmpty && flow.body.isEmpty {
                                flow.exit(discard:false,data:data)
                            } else { exitChoice = true }
                        default: flow.presented = false
                        }
                    }.disabled(flow.busy).accessibilityIdentifier("import.close")
                }
                if flow.screen == .editing {
                    ToolbarItem(placement:.confirmationAction) {
                        Button("收起键盘") { hideKeyboard() }
                    }
                }
            }
            .confirmationDialog("退出编辑？",isPresented:$exitChoice,titleVisibility:.visible) {
                Button("保留草稿") { flow.exit(discard:false,data:data) }
                Button("放弃编辑",role:.destructive) { confirmDiscard = true }
                Button("继续编辑",role:.cancel) {}
            }
            .alert("放弃这份草稿？",isPresented:$confirmDiscard) {
                Button("取消",role:.cancel) {}
                Button("确认放弃",role:.destructive) {
                    flow.exit(discard:true,restart:flow.screen == .resume,data:data)
                }
            } message: { Text("放弃后无法恢复，已保存的材料不受影响。") }
        }.interactiveDismissDisabled()
    }

    private var heading: String {
        switch flow.screen {
        case .adjusting: "图片识别"
        case .checking: "新建材料"
        case .editing: flow.draft.kind == "image" ? "图片校对" : "文本导入"
        case .resume: "发现未完成的草稿"
        case .duplicates: "正文重复"
        case .preview: "只读预览"
        case .reading: flow.document?.title ?? "阅读"
        }
    }

    private func hideKeyboard() {
        titleFocus = false
        flow.editor?.resignFirstResponder()
    }

    @ViewBuilder private var warning: some View {
        if let message = flow.problem {
            Text(message).font(.footnote).foregroundStyle(Theme.destructive)
        }
    }

    private var resume: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:18) {
                let value = flow.draft
                Text(value.kind == "text" ? "文本草稿" : "图片草稿").foregroundStyle(Theme.secondary)
                let name = TextInput(title:value.title,body:value.body).name
                Text(name.isEmpty ? "未命名草稿" : name).font(.title2.bold())
                Text(Date(timeIntervalSince1970:Double(value.updated_at)/1000),format:.dateTime.year().month().day().hour().minute())
                    .font(.subheadline)
                Button("继续编辑") { flow.resume() }.buttonStyle(.borderedProminent)
                Button("放弃草稿并新建",role:.destructive) { confirmDiscard = true }
                warning
            }.disabled(flow.busy).frame(maxWidth:.infinity,alignment:.leading).padding(20)
        }
    }

    private var editing: some View {
        let input = flow.input
        let missingPhoto = flow.draft.kind == "image" && flow.photo.thumbnail == nil
        let blocked = flow.busy || flow.composing || input.issue != nil || missingPhoto
        return ScrollView {
            VStack(alignment:.leading,spacing:10) {
                TextField("标题（选填）",text:Binding(get:{ flow.title },set:{ flow.title = $0; flow.change() }))
                    .focused($titleFocus).autocorrectionDisabled().submitLabel(.done)
                    .padding(14).background(Theme.surface,in:RoundedRectangle(cornerRadius:14))
                    .accessibilityIdentifier("import.title")
                if flow.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                    Text(input.name.isEmpty ? "将使用正文首个非空行的前 24 字" : "自动标题 · \(input.name)")
                        .font(.footnote).foregroundStyle(Theme.secondary)
                }
                if flow.draft.kind == "image" { PhotoComparison(flow:flow) }
                HStack {
                    Text(flow.draft.kind == "image" ? "校对正文" : "正文").font(.headline)
                    Spacer()
                    Button("粘贴正文") { flow.paste() }.frame(minHeight:44).disabled(flow.composing)
                }
                BodyEditor(flow:flow).frame(height:flow.draft.kind == "image" ? 176:260).clipShape(RoundedRectangle(cornerRadius:16))
                Text("\(input.count) / 50,000 字 · \(flow.words) 词").font(.footnote).foregroundStyle(Theme.secondary)
                if flow.draft.kind == "text" && flow.draft.revision > 0 {
                    Text("清空标题和正文会同时移除这份草稿。").font(.footnote).foregroundStyle(Theme.secondary)
                }
            }.padding(.horizontal,20).padding(.vertical,12).disabled(flow.busy)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge:.bottom) {
            VStack(alignment:.leading,spacing:6) {
                warning
                if let issue = input.issue, !flow.composing, !input.body.isEmpty || !input.title.isEmpty {
                    Text(issue).font(.footnote).foregroundStyle(Theme.destructive)
                }
                HStack {
                    Text(flow.status).font(.footnote).foregroundStyle(Theme.secondary)
                    if flow.status == "草稿尚未保存" {
                        Button("重试") { flow.background() }.frame(minHeight:44)
                    }
                }
                let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout(spacing:10))
                layout {
                    Button { hideKeyboard(); flow.submit(study:false,data:data) } label: {
                        Text("仅保存到材料库").frame(maxWidth:.infinity,minHeight:44)
                    }.accessibilityIdentifier("import.save")
                    Button { hideKeyboard(); flow.submit(study:true,data:data) } label: {
                        Text("保存并学习").font(.headline).frame(maxWidth:.infinity,minHeight:50)
                            .foregroundStyle(Theme.onBlue)
                            .background(Theme.blue,in:RoundedRectangle(cornerRadius:15))
                    }.accessibilityIdentifier("import.study")
                }.disabled(blocked)
                    .opacity(blocked ? 0.5 : 1)
            }.padding(.horizontal,20).padding(.vertical,8).background(Theme.paper)
        }
    }

    private var duplicate: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:18) {
                if let item = flow.matches.first {
                    Text("已有 \(flow.matches.count) 份材料的正文相同").font(.title2.bold())
                    Text("最近导入 · \(item.title)")
                    Text(item.source == "text" ? "文本" : item.source == "image" ? "图片" : "阅读体验")
                        .foregroundStyle(Theme.secondary)
                    Button("查看已有材料") { flow.previewMatch() }
                    Button("仍保存为新材料") { flow.submit(study:flow.study,confirming:true,data:data) }
                        .buttonStyle(.borderedProminent)
                    Button("返回编辑") { flow.problem = nil; flow.screen = .editing }
                    warning
                }
            }.disabled(flow.busy).frame(maxWidth:.infinity,alignment:.leading).padding(20)
        }
    }
}
