import SwiftUI

private struct MoveImpact: View {
    let plan:MovePlan
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            Label("原卡剩余 \(plan.from.origins.count-1) 处 · 等级 \(plan.from.level)",systemImage:"bookmark")
            Label(plan.target.map { "复用已有卡 · 等级 \($0.level)" } ?? "新建学习卡 · 未学",
                  systemImage:"arrow.turn.down.right")
            Text("只移动这一处。保留两卡的学习进度，原卡未完成题和订正资格失效。")
                .font(.subheadline).foregroundStyle(Theme.secondary)
        }.padding(.vertical,6)
    }
}

struct OccurrenceChoiceSheet: View {
    let model:ReaderModel
    @State private var selected:MoveCandidate?

    var body: some View {
        NavigationStack {
            List {
                if let source = model.moveOptions.first?.plan {
                    Section("此处已收藏其他义项") {
                        ContextLine(context:source.source.context)
                        switch source.choice {
                        case .lex(let entry): Text("新义项 · \(entry.meaning)").font(.headline)
                        case .personal(let value): Text("手填义项 · \(value)").font(.headline)
                        }
                    }
                }
                if let problem = model.problem { Text(problem).foregroundStyle(Theme.destructive) }
                if let selected {
                    Section("从「\(selected.meaning)」改选") {
                        MoveImpact(plan:selected.plan)
                        Button("确认移动") { model.confirmMove(selected.plan) }
                            .frame(minHeight:44).accessibilityIdentifier("lookup.move.confirm")
                        Button("重新选择") { self.selected = nil; model.problem = nil }.frame(minHeight:44)
                    }
                } else {
                    Section("保留现有收藏，添加新义项") {
                        Button("另存义项") { model.confirm(separate:true) }
                            .frame(minHeight:44).accessibilityIdentifier("lookup.separate")
                    }
                    Section("改选这一处 · 选择要移出的原卡") {
                        ForEach(Array(model.moveOptions.enumerated()),id:\.element.id) { index,option in
                            Button { selected = option } label: {
                                HStack {
                                    VStack(alignment:.leading,spacing:5) {
                                        Text("\(index + 1) · \(option.meaning)").font(.headline)
                                        Text("\(option.plan.from.origins.count) 处 · 等级 \(option.plan.from.level)")
                                            .font(.subheadline).foregroundStyle(Theme.secondary)
                                    }
                                    Spacer()
                                    Image(systemName:"chevron.right")
                                }.frame(minHeight:48)
                            }
                            .accessibilityLabel("改选第 \(index + 1) 张卡，\(option.meaning)，\(option.plan.from.origins.count) 处，等级 \(option.plan.from.level)")
                            .accessibilityIdentifier("lookup.move")
                        }
                    }
                }
            }
            .disabled(model.saving)
            .navigationTitle("处理已有收藏").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button("取消") { model.askingSeparate = false }.disabled(model.saving)
                }
                if model.saving { ToolbarItem(placement:.confirmationAction) { ProgressView() } }
            }
        }.interactiveDismissDisabled(model.saving)
    }
}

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
                        MoveImpact(plan:plan)
                        if case .lex = plan.choice, LookupGuard.protect(draft) {
                            Text("确认后未采用的手填文字将被舍弃。").foregroundStyle(Theme.destructive)
                        }
                        Button("确认移动") { submit(plan) }.frame(minHeight:44)
                        Button("重新选择") { self.plan = nil; problem = nil }.frame(minHeight:44)
                    }
                } else {
                    Section("新个人义项") {
                        TextField("输入 1–200 字",text:$draft,axis:.vertical)
                        Button("预览移动") {
                            if let text = LookupGuard.meaning(draft) { prepare(.personal(text)) }
                        }.frame(minHeight:44).disabled(LookupGuard.meaning(draft) == nil)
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
