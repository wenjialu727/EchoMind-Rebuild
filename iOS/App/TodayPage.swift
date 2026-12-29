import SwiftUI

struct TodayPage: View {
    @ScaledMetric(relativeTo: .title2) private var wordmark: CGFloat = 26
    @Environment(TextFlow.self) private var flow
    @Environment(StudyData.self) private var data
    @State private var settings = false
    let openLibrary: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 8) {
                    Image(systemName: "waveform")
                        .foregroundStyle(Theme.onBlue)
                        .frame(width: 34, height: 34)
                        .background(Theme.blue, in: RoundedRectangle(cornerRadius: 11))
                        .accessibilityHidden(true)
                    Text("EchoMind")
                        .font(.system(size: wordmark, weight: .bold, design: .serif))
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    Button { settings = true } label: {
                        Image(systemName: "gearshape")
                            .font(.title2)
                            .frame(width: Theme.tap, height: Theme.tap)
                            .background(Theme.surface, in: Circle())
                    }
                    .accessibilityLabel("设置")
                    .accessibilityIdentifier("settings.open")
                }
                HStack {
                    Text("继续学习").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button(action: openLibrary) {
                        HStack(spacing: 4) {
                            Text("全部")
                            Image(systemName: "chevron.right")
                        }.font(.subheadline).frame(minWidth: 52, minHeight: Theme.tap)
                    }
                    .foregroundStyle(Theme.blue)
                }
                if let page = data.page {
                    if page.draft == true {
                        Button { flow.start() } label: { Label("继续编辑草稿", systemImage: "doc.text") }.frame(minHeight:44)
                    } else if page.draft == nil { DataNotice(message: "草稿暂时无法读取") }
                    if let recent = page.recent {
                        if recent.isEmpty {
                            if page.library?.isEmpty == true { ReadingCard() }
                            else if page.library == nil { DataNotice(message: "材料暂时无法读取") }
                            else { Text("暂无学习中的材料").foregroundStyle(Theme.secondary) }
                        } else {
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(spacing: 12) {
                                    ForEach(recent) { MaterialRow(item: $0).frame(width: 280) }
                                }
                            }
                        }
                    } else { DataNotice(message: "最近材料暂时无法读取") }
                    Button { flow.start() } label: {
                        Label("文本输入或粘贴",systemImage:"doc.badge.plus")
                            .frame(maxWidth:.infinity,minHeight:48)
                            .background(Theme.surface,in:RoundedRectangle(cornerRadius:14))
                    }.accessibilityIdentifier("today.import")
                    Text("今日复习").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    if let daily = page.daily {
                        if daily.total == 0 && daily.completed == 0 { emptyReview }
                        else { DailyCard(value: daily) }
                    } else { DataNotice(message: "复习任务暂时无法读取") }
                } else {
                    DataNotice(message: "正在读取学习数据")
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .paperPage()
        .refreshable { await data.refresh() }
        .toolbar(.hidden, for: .navigationBar)
        .fullScreenCover(isPresented: $settings) { SettingsPage() }
    }

    private var emptyReview: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: "bookmark")
                    .font(.title3).foregroundStyle(Theme.blue)
                    .frame(width: 42, height: 42)
                    .background(Theme.selection, in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("从第一个词义开始").font(.headline)
                    Text("收藏后，就能结合原句复习。").font(.subheadline)
                        .foregroundStyle(Theme.secondary)
                }
            }
            Button(action: openLibrary) {
                Text("去材料")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .foregroundStyle(Theme.onBlue)
                    .background(Theme.blue, in: RoundedRectangle(cornerRadius: 15))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("today.library")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.corner))
    }
}

struct ReadingCard: View {
    @State private var reading = false

    var body: some View {
        Button { reading = true } label: {
            VStack(alignment: .leading, spacing: 12) {
                ZStack(alignment: .bottomLeading) {
                    Landscape().frame(height: 112)
                    Label("阅读体验", systemImage: "book")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Theme.surface, in: Capsule())
                        .padding(12)
                }
                HStack {
                    Text("河边的一天").font(.title3.bold())
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(Theme.blue)
                }
                .padding(.horizontal, 18)
                Text("We sat on the bank of the river.")
                    .font(.system(.body, design: .serif))
                    .foregroundStyle(Theme.secondary).multilineTextAlignment(.leading)
                    .padding(.horizontal, 18).padding(.bottom, 18)
            }
            .foregroundStyle(Theme.ink)
            .background(Theme.surface)
            .clipShape(RoundedRectangle(cornerRadius: Theme.corner))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("阅读体验，河边的一天")
        .accessibilityIdentifier("sample.read")
        .fullScreenCover(isPresented: $reading) { SamplePage() }
    }
}

private struct Landscape: View {
    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            let rect = CGRect(origin: .zero, size: size)
            context.fill(Path(rect), with: .linearGradient(
                Gradient(colors: [Color(red: 0.61, green: 0.8, blue: 1), Color.white]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))
            context.fill(Path(ellipseIn: CGRect(x: w * 0.68, y: 15, width: 37, height: 37)),
                         with: .color(Color(red: 1, green: 0.92, blue: 0.73)))
            for i in 0..<3 {
                let y = h * (0.34 + CGFloat(i) * 0.18)
                var hill = Path()
                hill.move(to: CGPoint(x: 0, y: y))
                hill.addCurve(to: CGPoint(x: w, y: y - 8),
                              control1: CGPoint(x: w * 0.38, y: y - 42),
                              control2: CGPoint(x: w * 0.52, y: y + 83))
                hill.addLine(to: CGPoint(x: w, y: h))
                hill.addLine(to: CGPoint(x: 0, y: h))
                hill.closeSubpath()
                context.fill(hill, with: .color(Color(red: 0.10, green: 0.37, blue: 0.72)
                    .opacity(0.28 + Double(i) * 0.16)))
            }
        }.accessibilityHidden(true)
    }
}

private struct SamplePage: View {
    @Environment(\.dismiss) private var dismiss
    private let sample = ReadingSample.load()

    var body: some View {
        NavigationStack {
            Group {
                if let sample {
                    InteractiveReader(text: sample.lines.joined(separator: "\n\n"))
                } else {
                    Text("体验正文暂不可用").padding()
                }
            }
            .paperPage()
            .navigationTitle("河边的一天")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }.accessibilityIdentifier("sample.close")
                }
            }
        }
    }
}

private struct SettingsPage: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("关于与许可") {
                    ForEach(LicenseFile.allCases, id: \.rawValue) { file in
                        NavigationLink(file.title) {
                            ScrollView {
                                Text(verbatim: file.content ?? "许可文件暂不可用")
                                    .textSelection(.enabled).padding()
                            }
                            .paperPage().navigationTitle(file.title)
                        }
                    }
                }
                .listRowBackground(Theme.surface)
            }
            .scrollContentBackground(.hidden)
            .paperPage()
            .navigationTitle("设置")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }.accessibilityIdentifier("settings.close")
                }
            }
        }
    }
}
