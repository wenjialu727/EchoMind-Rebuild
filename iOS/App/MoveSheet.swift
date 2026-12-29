import SwiftUI

struct MoveSheet: View {
    let info: CardInfo
    let source: WordOrigin
    let changed: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(StudyData.self) private var data
    @State private var entries: [DictionaryEntry] = []
    @State private var draft = ""
    @State private var plan: MovePlan?
    @State private var problem: String?
    @State private var busy = false
    @State private var discard = false

    var body: some View {
        NavigationStack {
            List {
                Section("原义 · " + info.meaning) { ContextLine(context:source.context) }
                if let problem { Text(problem).foregroundStyle(.red) }
                if let plan {
                    Section("确认改选") {
                        switch plan.choice {
                        case .lex(let entry): Text(entry.meaning)
                        case .personal(let meaning): Text(meaning)
                        }
                        Text("原卡剩余 \(info.sources.count - 1) 处 · 等级 \(info.level)")
                        Text(plan.target.map { "复用已有卡 · 等级 \($0.level)" } ?? "新建学习卡 · 未学")
                        Text("仅移动这条出处。两卡独立保留进度，原卡未完成题失效。")
                        Button("确认移动") { submit(plan) }
                        Button("重新选择") { self.plan = nil; problem = nil }
                    }
                } else {
                    Section("新个人义项") {
                        TextField("输入 1–200 字",text:$draft,axis:.vertical)
                        Button("预览移动") {
                            if let text = LookupGuard.meaning(draft) { prepare(.personal(text)) }
                        }.disabled(LookupGuard.meaning(draft) == nil)
                    }
                    Section("词典义项") {
                        ForEach(entries) { entry in
                            Button(entry.meaning) { prepare(.lex(entry)) }.frame(minHeight:44)
                        }
                    }
                }
            }
            .disabled(busy)
            .navigationTitle("改选这一处").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button("取消") { if LookupGuard.protect(draft) { discard = true } else { dismiss() } }.disabled(busy)
                }
            }
            .alert("放弃手填内容？",isPresented:$discard) {
                Button("继续编辑",role:.cancel) {}
                Button("放弃",role:.destructive) { dismiss() }
            }
            .interactiveDismissDisabled(busy || LookupGuard.protect(draft))
            .task {
                do { entries = try await DictionaryService.shared.lookup(source.surface) }
                catch { problem = "离线词典暂不可用，可手填释义。" }
            }
        }
    }
    private func prepare(_ choice:WordChoice) {
        busy = true
        let card = info, origin = source
        Task {
            defer { busy = false }
            do {
                let result = try await StudyDatabase.shared.access { try $0.planMove(card,source:origin,choice:choice) }
                guard result.target?.id != card.stamp.id else { problem = "已经是当前义项。"; return }
                problem = nil
                plan = result
            } catch { problem = "无法确认原句或学习卡已变化，请重新核对。" }
        }
    }
    private func submit(_ value:MovePlan) {
        busy = true
        Task {
            defer { busy = false }
            do {
                try await StudyDatabase.shared.access { try $0.move(value) }
                await data.refresh()
                changed()
                dismiss()
            } catch { problem = "移动未完成。请重试或重新选择，核对最新状态。" }
        }
    }
}
