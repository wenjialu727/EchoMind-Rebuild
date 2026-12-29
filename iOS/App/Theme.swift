import SwiftUI
import UIKit

enum Theme {
    static let paper = pair(0xF6F8FC, 0x101927)
    static let surface = pair(0xFFFFFF, 0x1B293E)
    static let ink = pair(0x172942, 0xEEF5FF)
    static let secondary = pair(0x526681, 0xB1C3DD)
    static let blue = pair(0x185FC3, 0x9CC6FF)
    static let onBlue = pair(0xFFFFFF, 0x0C2B54)
    static let selection = pair(0xE4EFFF, 0x233F66)
    static let highlight = pair(0xFFE29C, 0x745321)
    static let highlightText = pair(0x49340D, 0xFFF3CE)
    static let destructive = pair(0xAA3129, 0xFFB4A9)
    static let listening = pair(0x8A4817, 0xFFCD97)
    static let listeningSurface = pair(0xFFF1DF, 0x3A291F)
    static let corner: CGFloat = 22
    static let tap: CGFloat = 44

    private static func pair(_ day: Int, _ night: Int) -> Color {
        Color(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? night : day
            return UIColor(red: CGFloat(rgb >> 16) / 255,
                           green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }
}

extension View {
    func paperPage() -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(Theme.ink)
            .background(Theme.paper.ignoresSafeArea())
    }
}

struct EmptyPage: View {
    let section: SectionID
    let title: String
    let detail: String
    let action: String
    let perform: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Image(systemName: section.symbol)
                    .font(.largeTitle).foregroundStyle(Theme.blue)
                    .frame(width: 76, height: 76)
                    .background(Theme.selection, in: Circle()).accessibilityHidden(true)
                Text(title).font(.title2.bold())
                Text(detail).foregroundStyle(Theme.secondary)
                Button(action, action: perform)
                    .foregroundStyle(Theme.blue)
                    .frame(minHeight: Theme.tap).font(.headline)
            }
            .multilineTextAlignment(.center)
            .padding(24).padding(.top, 64)
        }
        .paperPage()
        .navigationTitle(section.title)
    }
}
