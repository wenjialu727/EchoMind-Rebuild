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
    @State private var data = StudyData()
    @State private var selected = SectionID.today

    var body: some View {
        TabView(selection: $selected) {
            ForEach(SectionID.allCases, id: \.self) { section in
                NavigationStack {
                    switch section {
                    case .today:
                        TodayPage { selected = .library }
                    case .library, .words, .review:
                        CollectionPage(section: section) { selected = .library }
                    }
                }
                .tabItem {
                    Label(section.title, systemImage: selected == section ? section.symbol + ".fill" : section.symbol)
                        .environment(\.symbolVariants, .none)
                }
                .tag(section)
            }
        }
        .environment(data)
        .task { await data.refresh() }
        .onChange(of: phase) { _, next in
            if next == .active { data.retry() }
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
