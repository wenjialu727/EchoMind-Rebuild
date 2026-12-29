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
                    ListeningButton()
                    HStack {
                    Button { flow.start() } label: {
                        Label("文本输入或粘贴",systemImage:"doc.badge.plus")
                            .frame(maxWidth:.infinity,minHeight:48)
                            .background(Theme.surface,in:RoundedRectangle(cornerRadius:14))
                    }.accessibilityIdentifier("today.import")
                    Button { flow.startImage() } label: {
                        Label("图片识别",systemImage:"photo")
                            .frame(maxWidth:.infinity,minHeight:48)
                            .background(Theme.surface,in:RoundedRectangle(cornerRadius:14))
                    }.accessibilityIdentifier("today.image")
                    }
                    Text("今日复习").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    if let daily = page.daily {
                        if daily.total == 0 && daily.completed == 0 { emptyReview }
                        else { ReviewPanel(value: daily, entry:"today") }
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
    @Environment(StudyData.self) private var data

    var body: some View {
        Button { data.reading = ReaderDestination(material:nil) } label: {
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



private struct SettingsPage: View {
    @Environment(StudyData.self) private var data
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                AdviceSettingsSection()
                Section("本机与隐私") {
                    NavigationLink("本机数据说明") {
                        List {
                            if let error = data.error { DataNotice(message:error) }
                            Section("卸载或更换设备前请注意") {
                                Text("学习记录保存在这台 iPhone 上，应用内没有备份和跨设备同步。卸载可能永久丢失数据。")
                            }
                            Section("保存与删除") {
                                Text("正文、原图、草稿、生词、复习日账和授权记录独立于临时缓存。空间不足时请腾出空间后重试，不要卸载应用。")
                                Text("删除材料后保留已收藏的原句和进度。永久删除学习卡会清除该卡明细，当日用量仍保留。")
                            }
                            Section("图片与权限") {
                                Text("系统选择器仅提供你选中的单张图片。文字识别在设备上完成，无需照片库全量权限。听力体验不使用麦克风。")
                            }
                        }.navigationTitle("本机数据说明")
                    }
                }.listRowBackground(Theme.surface)
                Section("关于与许可") {
                    Text("EchoMind · 课程版 " + (Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "版本未知"))
                    Text("离线词典 · WordNet 3.0 与中文开放词网").font(.subheadline)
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
