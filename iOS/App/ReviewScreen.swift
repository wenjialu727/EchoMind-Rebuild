import SwiftUI
import UIKit

struct ReviewRoute: Identifiable {
    let id = UUID()
    let entry: String
    let results: Bool
}

struct ReviewPanel: View {
    let value: DailySummary
    var entry = "review"
    @Environment(StudyData.self) private var data
    @State private var page: ReviewPage?
    @State private var failed = false
    @State private var refreshID = UUID()

    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            if failed {
                Text("复习任务暂时无法读取")
                Button("重试") { refreshID = UUID(); data.retry() }.frame(minHeight:44)
            } else if let page {
                if page.clockWarning { clockNotice }
                if entry == "review" {
                    let total = value.completed + value.due + value.fresh
                    Text("今日完成").font(.headline)
                    Text("\(value.completed) / \(total)").font(.largeTitle.bold()).monospacedDigit()
                    ProgressView(value:Double(value.completed),total:Double(max(total,1)))
                    HStack(spacing:6) {
                        ForEach(0..<5,id:\.self) { i in
                            Capsule().fill(i < value.used ? Theme.blue : Theme.selection).frame(height:6)
                        }
                    }.accessibilityHidden(true)
                }
                Text("到期 \(value.due) · 可新学 \(value.fresh)").font(.headline)
                Text("已完成 \(value.completed) · 新学已用 \(value.used)/5").foregroundStyle(Theme.secondary)
                if value.completed > 0 {
                    Text("首答正确 \(value.right)/\(value.completed) · " +
                         (value.fixed == 0 ? "订正成功 —" : "订正成功 \(value.corrected)/\(value.fixed)"))
                        .font(.subheadline)
                }
                if page.active || page.remaining > 0 {
                    ReviewButton(title:page.actionTitle,id:"review.start") {
                        data.reviewing = ReviewRoute(entry:entry,results:false)
                    }
                } else {
                    if value.used == 5 { Text("今日新学额度已用完") }
                    if let date = page.upcoming { Text("下次复习 \(date)") }
                    else if value.total > 0 { Text("暂无任务，可在生词页查看已暂停的卡。") }
                }
                if value.completed > 0 {
                    Button("查看今日结果") {
                        data.reviewing = ReviewRoute(entry:entry,results:true)
                    }.frame(maxWidth:.infinity,minHeight:44).accessibilityIdentifier("review.results")
                }
            } else { ProgressView("读取复习任务") }
        }
        .frame(maxWidth:.infinity,alignment:.leading)
        .padding(18).background(Theme.surface,in:RoundedRectangle(cornerRadius:Theme.corner))
        .task(id:refreshID) { await reload() }
        .onChange(of:value) { _,_ in refreshID = UUID() }
        .onChange(of:data.page?.day) { _,_ in refreshID = UUID() }
        .onChange(of:data.reviewing?.id) { _,id in if id == nil { refreshID = UUID() } }
    }

    private func reload() async {
        // The presented session owns its snapshot. Requery hidden tabs when it closes.
        guard data.reviewing == nil else { return }
        failed = false
        do {
            let summary = try await StudyDatabase.shared.access { try $0.review(.summary) }
            if !Task.isCancelled { page = summary }
        } catch { if !Task.isCancelled { failed = true } }
    }
}

@MainActor private var clockNotice: some View {
    Label("有晚于今天的记录，请核对系统日期和时区。",systemImage:"clock.badge.exclamationmark")
        .foregroundStyle(Theme.destructive)
}

private struct ReviewButton: View {
    let title, id:String
    var primary = true
    let action:() -> Void
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Button(action:action) {
            Text(title).font(.headline).multilineTextAlignment(.center)
                .foregroundStyle(primary ? Theme.onBlue : Theme.blue)
                .frame(maxWidth:.infinity,minHeight:52)
                .background(primary ? Theme.blue : Theme.selection,in:RoundedRectangle(cornerRadius:15))
        }
        .buttonStyle(.plain).opacity(enabled ? 1 : 0.55)
        .accessibilityIdentifier(id)
    }
}

struct ReviewScreen: View {
    let route:ReviewRoute
    @Environment(StudyData.self) private var data
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @State private var page:ReviewPage?
    @State private var busy = false
    @State private var failure:String?
    @State private var retry:ReviewAction?
    @State private var pendingRefresh = false
    @State private var locked = false
    @State private var changedDay = false

    var body: some View {
        NavigationStack {
            Group {
                if locked { Text("请解锁 iPhone 后继续。") }
                else if let page {
                    if let q = page.quiz { question(q,page) }
                    else { results(page) }
                } else if failure == nil { ProgressView("正在读取复习任务") }
                else { Color.clear }
            }
            .disabled(busy || failure != nil)
            .paperPage()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button("退出") { dismiss() }.disabled(busy).accessibilityIdentifier("review.dismiss")
                }
            }
            .overlay(alignment:.topTrailing) {
                if busy && page != nil { ProgressView().padding(10).accessibilityLabel("正在更新") }
            }
            .safeAreaInset(edge:.bottom) {
                if let failure {
                    VStack(alignment:.leading,spacing:6) {
                        Text(failure).foregroundStyle(Theme.destructive)
                        Button(retry == nil ? "重新读取" : "重试") {
                            perform(retry ?? resumeAction)
                        }.frame(minHeight:44)
                    }.padding().frame(maxWidth:.infinity).background(Theme.surface)
                }
            }
        }
        .interactiveDismissDisabled()
        .onAppear { if page == nil && !busy { perform(resumeAction) } }
        .onChange(of:phase) { _,next in if next == .active { refresh() } }
        .onReceive(NotificationCenter.default.publisher(for:UIApplication.significantTimeChangeNotification)) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for:.NSCalendarDayChanged)) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for:.NSSystemTimeZoneDidChange)) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for:UIApplication.protectedDataWillBecomeUnavailableNotification)) { _ in
            locked = true
        }
        .onReceive(NotificationCenter.default.publisher(for:UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in refresh() }
        .onDisappear { data.retry() }
    }

    private var title:String {
        guard let q = page?.quiz else { return page == nil ? "今日复习" : "今日结果" }
        if q.correct != nil { return "首答反馈" }
        return q.redo ? "再练一次" : q.options.isEmpty ? "回忆自评" : "原句辨义"
    }

    private var resumeAction:ReviewAction {
        if let page { return page.quiz == nil ? .summary : .start }
        return route.results ? .summary : .start
    }

    private func refresh() {
        guard UIApplication.shared.isProtectedDataAvailable else { locked = true; return }
        if busy { pendingRefresh = true; return }
        locked = false
        if retry != nil, page?.day == ReviewMoment().day { return }
        perform(resumeAction)
    }

    private func perform(_ action:ReviewAction) {
        guard !busy else { return }
        busy = true
        failure = nil
        retry = nil
        let entry = route.entry
        Task {
            defer {
                busy = false
                if pendingRefresh { pendingRefresh = false; refresh() }
            }
            do {
                let next = try await StudyDatabase.shared.access { try $0.review(action,entry:entry) }
                let prior = page?.quiz
                let previousDay = page?.day
                page = next
                changedDay = prior != nil && prior?.correct == nil && previousDay != next.day
                guard UIAccessibility.isVoiceOverRunning else { return }
                if case .answer = action {
                    let text = next.quiz?.correction.map { $0 ? "订正正确" : "订正未通过" }
                        ?? next.quiz?.correct.map { $0 ? "首答正确" : "首答错误" } ?? "已返回今日结果"
                    UIAccessibility.post(notification:.announcement,argument:text)
                } else if let prior,prior.day != next.day, prior.correct == nil {
                    UIAccessibility.post(notification:.announcement,argument:"日期已更改，未提交的旧答案已失效。")
                }
            } catch ReviewFailure.dayChanged {
                failure = "日期或时区已变化，请重新读取今天的任务。"
            } catch ReviewFailure.changed {
                failure = "这道题的状态已变化，请重新读取。"
            } catch {
                failure = "无法确认操作已保存。请留在此页，解锁设备并检查存储后重试。"
                retry = action
            }
        }
    }

    private func question(_ q:Quiz,_ page:ReviewPage) -> some View {
        // Keep the scroll container and footer mounted across answer, retry and next.
        VStack(spacing:0) {
            questionBody(q,page)
            footer(q,page).padding(16).background(Theme.paper)
        }
    }

    private func questionBody(_ q:Quiz,_ page:ReviewPage) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment:.leading,spacing:16) {
                    if page.clockWarning { clockNotice }
                    if changedDay {
                        Label("日期已更改，未提交的旧答案已失效。",systemImage:"calendar")
                            .foregroundStyle(Theme.secondary)
                    }
                    if q.day != page.day {
                        Text("\(q.day) · 只读反馈").font(.headline)
                    } else {
                        Text((q.fresh ? "新学" : "到期") + " · 今日已完成 \(page.totals.completed)/\(page.totals.completed + page.remaining)")
                            .foregroundStyle(Theme.secondary)
                    }
                    if q.redo { Text("订正仅一次，不改变首答和复习日期。").font(.subheadline) }
                    VStack(alignment:.leading,spacing:12) {
                        Text(q.word).font(.system(.largeTitle,design:.serif).bold())
                        if let origin = q.source {
                            ContextLine(context:origin.context,style:.title2)
                                .accessibilityLabel("原句 \(origin.sentence)，目标 \(origin.surface)")
                        }
                    }
                    .frame(maxWidth:.infinity,alignment:.leading).padding(18)
                    .background(Theme.surface,in:RoundedRectangle(cornerRadius:20))
                    if let correct = q.correct {
                        feedback(q,correct,page).id("feedback")
                    } else if !q.options.isEmpty {
                        ForEach(q.options.indices,id:\.self) { index in
                            option(q,index).id(q.options[index].id)
                        }
                    } else if let meaning = q.meaning {
                        Text("目标词义").foregroundStyle(Theme.secondary)
                        Text(meaning).font(.title2.bold()).id("meaning")
                    } else {
                        Text("先想一想这个词的意思，再查看答案。").foregroundStyle(Theme.secondary)
                    }
                }.padding(19).id("question-start")
            }
            .task(id:q.token) { @MainActor in
                // Wait for the new target to be laid out. A superseded question must not scroll it.
                await Task.yield()
                guard !Task.isCancelled else { return }
                if q.correct != nil { proxy.scrollTo("feedback",anchor:.bottom) }
                else if let key = q.selected { proxy.scrollTo(key) }
                else if q.meaning != nil { proxy.scrollTo("meaning") }
                else { proxy.scrollTo("question-start",anchor:.top) }
            }
        }
    }

    private func option(_ q:Quiz,_ index:Int) -> some View {
        let item = q.options[index]
        let chosen = item.id == q.selected
        return Button { perform(.select(q.token,item.id)) } label: {
            HStack {
                Text(item.text).font(.headline)
                Spacer()
                Image(systemName:chosen ? "checkmark.circle.fill" : "circle").foregroundStyle(Theme.blue)
            }
            .padding(.horizontal,16).frame(minHeight:62)
            .background(chosen ? Theme.selection : Theme.surface,in:RoundedRectangle(cornerRadius:15))
            .overlay { RoundedRectangle(cornerRadius:15).stroke(Theme.blue,lineWidth:chosen ? 2 : 0) }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? [.isSelected] : [])
        .accessibilityIdentifier("review.option.\(index)")
    }

    @ViewBuilder private func feedback(_ q:Quiz,_ good:Bool,_ page:ReviewPage) -> some View {
        VStack(alignment:.leading,spacing:12) {
            Label(good ? "首答正确" : "首答错误",systemImage:good ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.title2.bold()).foregroundStyle(good ? Theme.blue : Theme.destructive)
            Text("目标词义 · \(q.meaning ?? "")").font(.headline)
            Text("你的回答 · \(q.response ?? "")")
            if let due = q.due { Text("下次复习 \(due)").foregroundStyle(Theme.secondary) }
            if let fixed = q.correction {
                Text(fixed ? "订正正确" : "订正仍有误").font(.headline).foregroundStyle(Theme.blue)
                    .accessibilityIdentifier("review.corrected")
            }
            else if !good && q.day == page.day {
                Button("再练一次") { perform(.correct(q.token.id,q.token)) }
                    .frame(minHeight:44).accessibilityIdentifier("review.retry")
            }
            if let origin = q.source {
                if origin.live_id != nil {
                    VoiceReplay(source:origin)
                    NavigationLink("回看原文") { HistoryPage(source:origin) }
                        .frame(minHeight:44).accessibilityIdentifier("review.original")
                } else { Text("材料已删除，保留原句快照。") }
            }
        }.frame(maxWidth:.infinity,alignment:.leading).padding(16)
            .background(Theme.surface,in:RoundedRectangle(cornerRadius:20))
    }

    @ViewBuilder private func footer(_ q:Quiz,_ page:ReviewPage) -> some View {
        if q.correct != nil {
            ReviewButton(title:q.day != page.day ? "进入今天" : page.remaining > 0 ? "下一题" : "查看结果",id:"review.next") {
                perform(.next(q.token))
            }
        } else if !q.options.isEmpty {
            ReviewButton(title:"确认答案",id:"review.submit") { perform(.answer(q.token,nil)) }
                .disabled(q.selected == nil)
        } else if q.meaning == nil {
            ReviewButton(title:"查看答案",id:"review.reveal") { perform(.reveal(q.token)) }
        } else {
            HStack {
                ReviewButton(title:"不认识",id:"review.unknown",primary:false) { perform(.answer(q.token,"unknown")) }
                ReviewButton(title:"认识",id:"review.known") { perform(.answer(q.token,"known")) }
            }
        }
    }

    private func mistake(_ item:ReviewMistake) -> some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text(item.word).font(.system(.title2,design:.serif).bold())
                Spacer()
                if let fixed = item.corrected {
                    Label(fixed ? "订正正确" : "订正仍有误",systemImage:fixed ? "checkmark.circle" : "xmark.circle")
                        .font(.footnote.weight(.medium)).foregroundStyle(fixed ? Theme.blue : Theme.destructive)
                }
            }
            if let source = item.source { ContextLine(context:source.context) }
            Text("首答 · \(item.response)").foregroundStyle(Theme.secondary)
            Text("目标义 · \(item.meaning)").font(.headline)
            if let origin = item.source {
                if origin.live_id == nil {
                    Text("\(origin.title) · 原材料已删除，仅保留原句快照")
                        .font(.footnote).foregroundStyle(Theme.secondary)
                } else {
                    VoiceReplay(source:origin)
                    NavigationLink { HistoryPage(source:origin) } label: {
                        Label("回看原文 · \(origin.title) V\(origin.version_no)",systemImage:"book")
                            .frame(minHeight:44)
                    }.accessibilityIdentifier("review.original")
                        .accessibilityLabel("回看原文，\(origin.title)，\(origin.sentence)")
                }
            }
            if item.enabled {
                Button("再练一次") { perform(.correct(item.id,nil)) }
                    .frame(minHeight:44).accessibilityIdentifier("review.retry")
                    .accessibilityLabel("再练一次，\(item.word)，\(item.meaning)")
            } else if item.corrected == nil { Text("暂不可订正").foregroundStyle(Theme.secondary) }
        }.frame(maxWidth:.infinity,alignment:.leading).padding(16)
            .background(Theme.surface,in:RoundedRectangle(cornerRadius:18))
    }

    private func results(_ page:ReviewPage) -> some View {
        let t = page.totals
        return ScrollView {
            LazyVStack(alignment:.leading,spacing:14) {
                if page.clockWarning { clockNotice }
                Text(page.day).foregroundStyle(Theme.secondary)
                if t.completed > 0 {
                    VStack(alignment:.leading,spacing:10) {
                        Text("首答正确").font(.headline)
                        Text(verbatim:"\(t.right) / \(t.completed)").font(.largeTitle.bold()).monospacedDigit()
                            .foregroundStyle(Theme.blue)
                            .accessibilityIdentifier("review.score")
                        Text("到期 \(t.completed - t.used) · 新学 \(t.used) · 自评 \(t.selfRated)")
                        Text(t.corrected == 0 ? "订正成功 —" : "订正成功 \(t.fixed) / \(t.corrected)")
                        Divider()
                        Text("新学已用 \(t.used)/5 · 剩余任务 \(page.remaining)")
                            .font(.subheadline).foregroundStyle(Theme.secondary)
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(18)
                        .background(Theme.surface,in:RoundedRectangle(cornerRadius:20))
                    if !page.errors.isEmpty { Text("首答错题").font(.headline) }
                    ForEach(page.errors) { item in mistake(item) }
                    if t.completed - t.right > page.errors.count {
                        Text("已删除的学习卡仅保留匿名统计。").foregroundStyle(Theme.secondary)
                    }
                } else { Text("今天还没有完成的题目。") }
            }.padding(19)
        }
        .safeAreaInset(edge:.bottom) {
            Group {
                if page.active || page.remaining > 0 {
                    ReviewButton(title:page.actionTitle,id:"review.start") { perform(.start) }
                } else {
                    ReviewButton(title:"完成",id:"review.done") { dismiss() }
                }
            }.padding(16).background(Theme.paper)
        }
    }
}
