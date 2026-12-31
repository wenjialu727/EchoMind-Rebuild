import SwiftUI
import UIKit

actor StudyDatabase {
    static let shared = StudyDatabase()
    private var connection: UserStore?
    private let supportOverride: URL?

    init(support:URL? = nil) { supportOverride = support }

    func close() { connection = nil }

    func read(day: String) throws -> PageSnapshot {
        try access { try $0.readPage(day: day) }
    }

    func access<T: Sendable>(_ action: @Sendable (UserStore) throws -> T) throws -> T {
        do {
            let fm = FileManager.default
            let support = try supportOverride ?? fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                     appropriateFor: nil, create: true)
            #if DEBUG
            let args = ProcessInfo.processInfo.arguments
            let folder = AdviceDeployment.live ? "EchoMind-DeepSeekLiveTest"
                : args.contains("-EchoAIError") ? "EchoMind-ErrorTest"
                : args.contains("-EchoCourseFlow") ? "EchoMind-CourseTest"
                : args.contains("-EchoPhotoTest") ? "EchoMind-PhotoTest" : "EchoMind"
            #else
            let folder = "EchoMind"
            #endif
            let root = support.appendingPathComponent(folder, isDirectory: true)
            let marker = folder + ".installed"
            let entries = try fm.contentsOfDirectory(atPath: support.path)
            if !entries.contains(folder) {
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
            if connection == nil { store.reclaimPhotos() }
            connection = store
            return try action(store)
        } catch {
            connection = nil
            throw error
        }
    }
}

struct ReaderDestination: Identifiable {
    let id = UUID()
    let material: String?
}

@MainActor
@Observable
final class StudyData {
    var creatingVoice = false
    var pendingVoice:String?
    var libraryRoute = LibraryRoute()
    var reviewing: ReviewRoute?
    var reading: ReaderDestination?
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
        #if DEBUG && targetEnvironment(simulator)
        if AdviceDeployment.live { await AdviceAccess.shared.prepareLiveAccount() }
        #endif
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

extension MaterialPreview {
    var listening:Bool { kind == "listening" }
    var symbol:String { listening ? "headphones" : (source == "image" ? "photo" : "book") }
    var sourceTitle:String {
        if source == "recording" { return "听力 · 录音" }
        if source == "audio" { return "听力 · 音频文件" }
        if listening { return "听力 · 带原文" }
        switch source {
        case "image": return "阅读 · 图片"
        case "sample": return "阅读 · 体验"
        default: return "阅读 · 文本"
        }
    }

    @MainActor var meter:(title:String,fraction:Double?) {
        if state == "new" { return ("未开始",nil) }
        if state == "done" { return ("已完成",nil) }
        if listening {
            let duration:Int
            if let parts = audio_key?.split(separator:":"),parts.count == 3,parts[0] == "voice",
               String(parts[2]) == id,let ms = Int(parts[1]) { duration = ms }
            else if let pair = ListeningResource.active,audio_key == pair.key,let ms = ListeningResource.durationMS { duration = ms }
            else { return ("仅原稿",nil) }
            guard let value = HomePosition.playback(play_ms ?? 0,duration:duration) else { return ("位置不可用",nil) }
            return (value.title,value.fraction)
        }
        if let percent { return ("\(percent)%",Double(percent)/100) }
        if let anchor_u16, anchor_u16 > 0 { return ("位置不可用",nil) }
        return ("正文开头",nil)
    }
}

struct MaterialRow: View {
    let item: MaterialPreview
    @Environment(StudyData.self) private var data
    @Environment(\.dynamicTypeSize) private var size
    var body: some View {
        let tint = item.listening ? Theme.listening : Theme.blue
        let meter = item.meter
        Button { data.reading = ReaderDestination(material:item.id) } label: {
            VStack(alignment:.leading,spacing:10) {
                HStack {
                    Label(item.sourceTitle,systemImage:item.symbol).font(.subheadline.weight(.medium))
                    Spacer()
                    Image(systemName:"chevron.right").font(.footnote.bold())
                        .frame(width:28,height:28).background(Theme.surface.opacity(0.8),in:Circle())
                }.foregroundStyle(tint)
                Text(item.title).font(.title3.bold()).lineLimit(size.isAccessibilitySize ? nil : 1)
                if item.listening {
                    Text(meter.fraction == nil ? "可先阅读英文原稿" : "打开后，点播放开始听").foregroundStyle(Theme.secondary)
                } else {
                    Text(item.excerpt).font(.system(.body,design:.serif)).lineLimit(2,reservesSpace:true)
                        .lineSpacing(3).foregroundStyle(Theme.secondary)
                }
                Spacer(minLength:4)
                HStack {
                    Text("上次位置")
                    Spacer()
                    Text(meter.title).fontWeight(.semibold).monospacedDigit()
                }.font(.footnote).foregroundStyle(tint)
                if let value = meter.fraction { ProgressView(value:value).tint(tint) }
            }.multilineTextAlignment(.leading)
                .padding(.horizontal,18).padding(.vertical,17)
                .frame(maxWidth:.infinity,minHeight:194,alignment:.leading)
                .background(item.listening ? Theme.listeningSurface : Theme.selection,
                            in:RoundedRectangle(cornerRadius:Theme.corner))
        }.buttonStyle(.plain)
            .accessibilityLabel(item.title)
            .accessibilityValue("\(item.sourceTitle)，上次位置 \(meter.title)")
            .accessibilityIdentifier("reading.open")
    }
}

struct DraftShortcut: View {
    @Environment(TextFlow.self) private var flow
    let title:String?
    var body: some View {
        Button { flow.start() } label: {
            HStack(spacing:8) {
                Image(systemName:"square.and.pencil")
                Text("继续编辑草稿").font(.subheadline.weight(.medium))
                if let title, !title.isEmpty { Text(title).font(.footnote).lineLimit(1) }
                Spacer(minLength:0)
                Image(systemName:"chevron.right").font(.caption)
            }.padding(.horizontal,14).frame(minHeight:46)
                .foregroundStyle(Theme.listening)
                .background(Theme.listeningSurface,in:RoundedRectangle(cornerRadius:14))
        }.buttonStyle(.plain).accessibilityIdentifier("draft.resume")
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
                                if let items = page.library {
                                    MaterialLibrary(items:items)
                                } else { DataNotice(message: "材料暂时无法读取") }
                            case .words:
                                if let words = page.words {
                                    WordList(words:words)
                                } else { DataNotice(message: "生词暂时无法读取") }
                            case .review:
                                if let daily = page.daily { ReviewPanel(value: daily) }
                                else { DataNotice(message: "复习任务暂时无法读取") }
                            case .today: EmptyView()
                            }
                        } else { DataNotice(message: "正在读取学习数据") }
                    }.padding(20)
                }.id(section == .library ? data.libraryRoute.top : nil)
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
