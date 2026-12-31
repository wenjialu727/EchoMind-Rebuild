import SwiftUI
import UIKit

@main
struct EchoMindApp: App {
    #if DEBUG
    init() {
        if ProcessInfo.processInfo.arguments.contains("-EchoUITestStableFrames") {
            UIView.setAnimationsEnabled(false)
        }
    }
    #endif

    var body: some Scene {
        WindowGroup {
            RootTabs().tint(Theme.blue)
        }
    }
}

enum SectionID: String, CaseIterable, Hashable {
    case today, library, words, review

    var title: String {
        switch self {
        case .today: "今天"
        case .library: "材料"
        case .words: "生词"
        case .review: "复习"
        }
    }

    var symbol: String {
        switch self {
        case .today: "house"
        case .library: "books.vertical"
        case .words: "bookmark"
        case .review: "arrow.clockwise.circle"
        }
    }
}

private struct RootTabs: View {
    @Environment(\.scenePhase) private var phase
    @State private var flow = TextFlow()
    @State private var data = StudyData()
    @State private var selected = SectionID.today

    var body: some View {
        TabView(selection: $selected) {
            ForEach(SectionID.allCases, id: \.self) { section in
                NavigationStack {
                    switch section {
                    case .today:
                        TodayPage(openLibrary: {
                            data.libraryRoute.all()
                            selected = .library
                        }, openReview: { selected = .review })
                    case .library, .words, .review:
                        CollectionPage(section: section) {
                            data.libraryRoute.all()
                            selected = .library
                        }
                    }
                }
                .tabItem {
                    Label(section.title, systemImage: selected == section ? section.symbol + ".fill" : section.symbol)
                        .environment(\.symbolVariants, .none)
                }
                .tag(section)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let saved = flow.notice {
                HStack {
                    Text("已保存到材料库")
                    Button("查看") { flow.show(saved) }.frame(minHeight:44)
                    Button { flow.notice = nil } label: {
                        Image(systemName:"xmark").frame(width:44,height:44)
                    }.accessibilityLabel("关闭提示")
                }
                .padding(.leading,16).background(Theme.surface,in:Capsule())
                .task(id:saved.id) {
                    try? await Task.sleep(for:.seconds(5))
                    if !Task.isCancelled, flow.notice?.id == saved.id { flow.notice = nil }
                }
            }
        }
        .fullScreenCover(item:$data.reviewing) { route in ReviewScreen(route:route) }
        .fullScreenCover(item:$data.reading) { destination in
            NavigationStack {
                StudyReader(id:destination.material,closeID:destination.material == nil ? "sample.close":"reading.close") {
                    data.reading = nil
                }
            }
        }
        .fullScreenCover(isPresented:$data.creatingVoice,onDismiss:{
            if let id = data.pendingVoice {
                data.pendingVoice = nil
                data.retry()
                data.reading = ReaderDestination(material:id)
            }
        }) {
            VoiceImport { id in
                data.pendingVoice = id
                data.creatingVoice = false
            }
        }
        .fullScreenCover(isPresented:$flow.presented) { TextImportPage() }
        .confirmationDialog("新建材料",isPresented:$flow.menu,titleVisibility:.visible) {
            Button("文本输入或粘贴") { flow.start() }
            Button("图片识别") { flow.startImage() }
            Button("录音或导入音频") { data.creatingVoice = true }
            Button("取消",role:.cancel) {}
        }
        .environment(flow)
        .environment(data)
        .task { await data.refresh() }
        .onChange(of: phase) { _, next in
            if next == .active { data.retry() }
            if next == .background { flow.background() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataWillBecomeUnavailableNotification)) { _ in
            data.lock()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
            data.retry()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            data.retry()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            data.retry()
        }
    }
}
