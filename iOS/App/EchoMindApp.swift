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
    @State private var selected = SectionID.today

    var body: some View {
        TabView(selection: $selected) {
            ForEach(SectionID.allCases, id: \.self) { section in
                NavigationStack {
                    switch section {
                    case .today:
                        TodayPage { selected = .library }
                    case .library:
                        ScrollView {
                            ReadingCard().padding(20)
                        }
                        .paperPage()
                        .navigationTitle(section.title)
                    case .words:
                        EmptyPage(section: section, title: "还没有生词",
                                  detail: "收藏的词义和原句会在这里一起显示。", action: "去材料") {
                            selected = .library
                        }
                    case .review:
                        EmptyPage(section: section, title: "从第一个词义开始",
                                  detail: "有了学习卡，就能结合原句复习。", action: "去阅读") {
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
    }
}
