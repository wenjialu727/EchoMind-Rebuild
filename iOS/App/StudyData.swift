import SwiftUI
import UIKit

actor StudyDatabase {
    static let shared = StudyDatabase()
    private var connection: UserStore?

    func close() { connection = nil }

    func read(day: String) throws -> PageSnapshot {
        try access { try $0.readPage(day: day) }
    }

    func access<T: Sendable>(_ action: @Sendable (UserStore) throws -> T) throws -> T {
        do {
            let fm = FileManager.default
            let support = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                     appropriateFor: nil, create: true)
            let root = support.appendingPathComponent("EchoMind", isDirectory: true)
            let marker = "EchoMind.installed"
            let entries = try fm.contentsOfDirectory(atPath: support.path)
            if !entries.contains("EchoMind") {
                guard !entries.contains(marker), connection == nil else { throw UserStore.Failure.missing }
                try fm.createDirectory(at: root, withIntermediateDirectories: false,
                                       attributes: [.protectionKey: FileProtectionType.complete])
            }
            if entries.contains(marker) {
                guard try fm.contentsOfDirectory(atPath: root.path).contains("Store") else {
                    throw UserStore.Failure.missing
                }
            }
            let store = try connection ?? UserStore.installed(in: root)
            if !entries.contains(marker) {
                try Data("installed".utf8).write(to: support.appendingPathComponent(marker),
                                                options: [.withoutOverwriting, .completeFileProtection])
            }
            let file = StoreLayout(root: root).live
            guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw UserStore.Failure.missing
            }
            connection = store
            return try action(store)
        } catch {
            connection = nil
            throw error
        }
    }
}

@MainActor
@Observable
final class StudyData {
    private(set) var page: PageSnapshot?
    private(set) var error: String?
    private(set) var loading = true
    private var generation = UUID()

    private func day() -> String { StudyDay(Date(), zone: .current).ledgerKey }

    func lock() {
        generation = UUID()
        page = nil
        loading = false
        error = "请解锁 iPhone 后重试。"
        Task { await StudyDatabase.shared.close() }
    }

    func retry() { Task { await refresh() } }

    func refresh() async {
        guard UIApplication.shared.isProtectedDataAvailable else { lock(); return }
        let id = UUID()
        generation = id
        let key = day()
        if page?.day != key { page = nil }
        loading = true
        error = nil
        do {
            let result = try await StudyDatabase.shared.read(day: key)
            guard generation == id else { return }
            guard UIApplication.shared.isProtectedDataAvailable else { lock(); return }
            guard key == day() else { page = nil; retry(); return }
            page = result
        } catch {
            guard generation == id else { return }
            page = nil
            switch error {
            case StoreLayout.Failure.capacity:
                self.error = "无法确认可用空间或空间不足，请检查存储后重试。"
            case UserStore.Failure.incompatible:
                self.error = "学习数据库版本不兼容，请使用匹配的应用版本。"
            default:
                self.error = "学习数据暂不可用。请解锁设备、检查存储后重试。请勿卸载应用。"
            }
        }
        loading = false
    }
}

struct DataNotice: View {
    @Environment(StudyData.self) private var data
    let message: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if data.loading {
                ProgressView("正在读取学习数据")
            } else {
                Label(data.error ?? message, systemImage: "exclamationmark.circle")
                    .foregroundStyle(Theme.secondary)
                Button("重试") { data.retry() }.frame(minHeight: Theme.tap)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding().background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.corner))
    }
}

struct MaterialRow: View {
    let item: MaterialPreview
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(item.title, systemImage: item.kind == "listening" ? "headphones" : "book")
                .font(.headline).lineLimit(2)
            Text(item.excerpt).font(.system(.body, design: .serif)).lineLimit(3)
            if item.state == "done" {
                Text("已完成").foregroundStyle(Theme.secondary)
            } else if let ms = item.play_ms {
                Text("上次播放至 \(ms / 1000) 秒").foregroundStyle(Theme.secondary)
            } else if item.anchor_u16 != nil {
                Text("阅读中").foregroundStyle(Theme.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(18)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.corner))
    }
}

struct DailyCard: View {
    let value: DailySummary
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("到期 \(value.due) · 可新学 \(value.fresh)").font(.headline)
            Text("已完成 \(value.completed) · 新学已用 \(value.used)/5").foregroundStyle(Theme.secondary)
            if value.completed > 0 {
                Text("首答正确 \(value.right)/\(value.completed) · 订正成功 \(value.corrected)/\(value.fixed)")
                    .font(.subheadline)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(18)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.corner))
    }
}

struct CollectionPage: View {
    @Environment(TextFlow.self) private var flow
    @Environment(StudyData.self) private var data
    let section: SectionID
    let openLibrary: () -> Void

    var body: some View {
        Group {
            if section == .words, data.page?.words?.isEmpty == true {
                EmptyPage(section: section, title: "还没有生词", detail: "收藏的词义和原句会在这里一起显示。",
                          action: "去材料", perform: openLibrary)
            } else if section == .review, let summary = data.page?.daily,
                      summary.total == 0 && summary.completed == 0 {
                EmptyPage(section: section, title: "从第一个词义开始", detail: "有了学习卡，就能结合原句复习。",
                          action: "去阅读", perform: openLibrary)
            } else {
                ScrollView {
                    LazyVStack(spacing: 16) {
                        if let page = data.page {
                            switch section {
                            case .library:
                                if let draft = page.draft {
                                    if draft { Button { flow.start() } label: { Label("继续编辑草稿",systemImage:"doc.text") }.frame(minHeight:44) }
                                } else { DataNotice(message: "草稿暂时无法读取") }
                                if let items = page.library {
                                    if items.isEmpty { ReadingCard() }
                                    ForEach(items) { MaterialRow(item: $0) }
                                } else { DataNotice(message: "材料暂时无法读取") }
                            case .words:
                                if let words = page.words {
                                    ForEach(words) { word in
                                        VStack(alignment: .leading, spacing: 6) {
                                            Text(word.display_word).font(.headline)
                                            Text(word.meaning)
                                            if word.paused { Text("已暂停").foregroundStyle(Theme.secondary) }
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading).padding()
                                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.corner))
                                    }
                                } else { DataNotice(message: "生词暂时无法读取") }
                            case .review:
                                if let daily = page.daily { DailyCard(value: daily) }
                                else { DataNotice(message: "复习任务暂时无法读取") }
                            case .today: EmptyView()
                            }
                        } else { DataNotice(message: "正在读取学习数据") }
                    }.padding(20)
                }
            }
        }
        .paperPage().navigationTitle(section.title)
        .toolbar {
            if section == .library {
                ToolbarItem(placement:.topBarTrailing) {
                    Button { flow.menu = true } label: {
                        Image(systemName:"plus").frame(width:44,height:44)
                    }.accessibilityLabel("新建材料").accessibilityIdentifier("library.new")
                }
            }
        }
        .refreshable { await data.refresh() }
    }
}
