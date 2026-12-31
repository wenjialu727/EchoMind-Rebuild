import SwiftUI

struct TodayPage: View {
    @ScaledMetric(relativeTo: .title2) private var wordmark: CGFloat = 26
    @Environment(TextFlow.self) private var flow
    @Environment(StudyData.self) private var data
    @State private var settings = false
    @AppStorage("today.hideGuide") private var hideGuide = false
    @Environment(\.dynamicTypeSize) private var size
    let openLibrary: () -> Void
    let openReview: () -> Void

    private var columns:AnyLayout {
        size >= .xxLarge ? AnyLayout(VStackLayout(spacing:12)) : AnyLayout(HStackLayout(spacing:12))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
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
                    Text("继续学习").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button(action: openLibrary) {
                        HStack(spacing: 4) {
                            Text("全部")
                            Image(systemName: "chevron.right")
                        }.font(.subheadline).frame(minWidth: 52, minHeight: Theme.tap)
                    }
                    .foregroundStyle(Theme.blue).accessibilityIdentifier("today.all")
                }
                if let page = data.page {
                    if let recent = page.recent {
                        if !recent.isEmpty { RecentMaterials(items:recent) }
                        else if page.library == nil { DataNotice(message:"材料暂时无法读取") }
                        else if page.library?.isEmpty == true && !hideGuide {
                            columns {
                                SampleCard(audio:false)
                                SampleCard(audio:true)
                            }
                            HStack {
                                Text("先体验，收藏时才保存").foregroundStyle(Theme.secondary)
                                Spacer(minLength:4)
                                Button("关闭引导") { hideGuide = true }
                                    .frame(minHeight:44).foregroundStyle(Theme.blue)
                            }.font(.footnote)
                        } else {
                            Button(action:openLibrary) {
                                Label(page.library?.isEmpty == true ? "从材料库打开体验材料":"去材料库选择一份内容",
                                      systemImage:"books.vertical")
                                    .frame(maxWidth:.infinity,minHeight:64)
                                    .background(Theme.surface,in:RoundedRectangle(cornerRadius:18))
                            }.foregroundStyle(Theme.blue)
                        }
                    } else { DataNotice(message:"最近材料暂时无法读取") }
                    Text("快速导入").font(.title3.weight(.semibold)).frame(minHeight:44)
                        .accessibilityAddTraits(.isHeader)
                    if page.draft == true { DraftShortcut(title:page.draftTitle) }
                    else if page.draft == nil { DataNotice(message:"草稿暂时无法读取") }
                    columns {
                        shortcut("文本",icon:"textformat",id:"today.import") { flow.start() }
                        shortcut("图片",icon:"photo",id:"today.image") { flow.startImage() }
                        shortcut("音频",icon:"mic",id:"today.voice") { data.creatingVoice = true }
                    }
                    Button(action:openReview) {
                        HStack {
                            Text("今日复习").font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
                            Spacer()
                            Text("查看").font(.subheadline)
                            Image(systemName:"chevron.right").font(.subheadline)
                        }.frame(minHeight:44).foregroundStyle(Theme.blue)
                    }.accessibilityLabel("查看今日复习").accessibilityIdentifier("today.review.all")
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

    private func shortcut(_ title:String,icon:String,id:String,action:@escaping () -> Void) -> some View {
        Button(action:action) {
            HStack(spacing:5) {
                Image(systemName:icon).font(.title3).foregroundStyle(Theme.blue)
                    .frame(width:36,height:36).background(Theme.selection,in:RoundedRectangle(cornerRadius:11))
                Text(title).font(.headline).minimumScaleFactor(0.8).lineLimit(1)
                Spacer(minLength:0)
            }.padding(.horizontal,8).frame(maxWidth:.infinity,minHeight:64)
                .background(Theme.surface,in:RoundedRectangle(cornerRadius:18))
        }.buttonStyle(.plain).accessibilityIdentifier(id)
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

private struct RecentMaterials: View {
    let items:[MaterialPreview]
    @State private var selected:String?
    @State private var removed = false
    var body: some View {
        let ids = items.map(\.id)
        let current = selected ?? ids.first
        VStack(spacing:10) {
            ScrollView(.horizontal,showsIndicators:false) {
                LazyHStack(spacing:12) {
                    ForEach(items) { item in
                        MaterialRow(item:item)
                            .containerRelativeFrame(.horizontal) { width,_ in
                                items.count == 1 ? width : max(1,width-26)
                            }
                            .id(item.id)
                    }
                }.scrollTargetLayout()
            }.scrollTargetBehavior(.viewAligned(limitBehavior:.always))
                .scrollPosition(id:$selected,anchor:.leading)
                .scrollClipDisabled()
            if ids.count > 1 {
                HStack(spacing:6) {
                    ForEach(ids,id:\.self) { id in
                        Capsule().fill(id == current ? Theme.blue : Theme.blue.opacity(0.25))
                            .frame(width:id == current ? 16:6,height:6)
                    }
                }
                .accessibilityElement(children:.ignore)
                .accessibilityLabel("最近材料，第 \((ids.firstIndex(of:current ?? "") ?? 0)+1) 份，共 \(ids.count) 份")
            }
            if removed { Text("原材料已移出继续学习。").font(.footnote).foregroundStyle(Theme.secondary) }
        }.onChange(of:ids,initial:true) { old,next in
            removed = selected.map { old.contains($0) && !next.contains($0) } ?? false
            selected = RecentSelection.resolve(selected,previous:old,current:next)
        }
        .task(id:removed) {
            if removed {
                try? await Task.sleep(for:.seconds(4))
                if !Task.isCancelled { removed = false }
            }
        }
    }
}

struct ReadingCard: View {
    var body: some View { SampleCard(audio:false) }
}

private struct SampleCard: View {
    let audio:Bool
    @Environment(StudyData.self) private var data
    private var title:String { audio ? "听力体验" : "阅读体验" }
    private var detail:String {
        guard audio else { return "英语短文 · 2 句" }
        if let duration = ListeningResource.durationMS { return HomePosition.time(duration) + " · 带原文" }
        return "仅原稿 · 暂无音频"
    }
    var body: some View {
        let tint = audio ? Theme.listening : Theme.blue
        Button { data.reading = ReaderDestination(material:audio ? "A01" : nil) } label: {
            VStack(alignment:.leading,spacing:0) {
                VStack(alignment:.leading,spacing:7) {
                    Label(title,systemImage:audio ? "headphones" : "book")
                        .font(.footnote.weight(.semibold)).foregroundStyle(tint)
                        .padding(.horizontal,9).padding(.vertical,5).background(Theme.surface.opacity(0.84),in:Capsule())
                    Text(audio ? ListeningResource.title : "河边的一天").font(.headline).foregroundStyle(Theme.ink)
                    Text(detail).font(.footnote).foregroundStyle(Theme.secondary)
                }.padding(.horizontal,14).padding(.top,14)
                Spacer(minLength:0)
                RiverScene(warm:audio).frame(height:84)
            }.multilineTextAlignment(.leading)
                .frame(maxWidth:.infinity,minHeight:181,alignment:.leading)
                .background(audio ? Theme.listeningSurface : Theme.selection)
                .clipShape(RoundedRectangle(cornerRadius:Theme.corner))
        }.buttonStyle(.plain)
            .accessibilityLabel("\(title)，\(audio ? ListeningResource.title : "河边的一天")，\(detail)")
            .accessibilityIdentifier(audio ? "sample.listen":"sample.read")
    }
}

private struct RiverScene: View {
    let warm:Bool
    var body: some View {
        Canvas { context,size in
            let w = size.width, h = size.height
            func pt(_ x:CGFloat,_ y:CGFloat) -> CGPoint { CGPoint(x:w*x,y:h*y) }
            let sun = warm ? Color(red:1,green:0.69,blue:0.37) : Color(red:1,green:0.91,blue:0.66)
            let far = warm ? Color(red:0.95,green:0.69,blue:0.46) : Color(red:0.56,green:0.76,blue:0.97)
            let near = warm ? Color(red:0.72,green:0.38,blue:0.22) : Color(red:0.14,green:0.42,blue:0.77)
            let pine = warm ? Color(red:0.43,green:0.23,blue:0.17) : Color(red:0.09,green:0.23,blue:0.48)
            let water = warm ? Color(red:1,green:0.87,blue:0.62) : Color(red:0.79,green:0.91,blue:1)
            let x = warm ? 0.72 : 0.30
            context.fill(Path(ellipseIn:CGRect(x:w*x-17,y:4,width:34,height:34)),with:.color(sun))
            for i in 0...2 {
                var hill = Path()
                let y = CGFloat(i)*0.15
                hill.move(to:pt(0,0.31+y))
                hill.addCurve(to:pt(0.5,0.45+y),control1:pt(0.16,0.05+y),control2:pt(0.25,0.60+y))
                hill.addCurve(to:pt(1,0.30+y),control1:pt(0.73,0.32+y),control2:pt(0.82,0.21+y))
                hill.addLine(to:pt(1,1))
                hill.addLine(to:pt(0,1))
                hill.closeSubpath()
                context.fill(hill,with:.color(i == 0 ? far : i == 1 ? near.opacity(0.78) : near))
            }
            var stream = Path()
            stream.move(to:pt(0.51,0.49))
            stream.addCurve(to:pt(0.38,1),control1:pt(0.19,0.64),control2:pt(1.03,0.68))
            stream.addLine(to:pt(0.69,1))
            stream.addCurve(to:pt(0.51,0.49),control1:pt(1.08,0.68),control2:pt(0.27,0.63))
            context.fill(stream,with:.color(water))
            for (x,y) in [(0.06,0.48),(0.15,0.32),(0.24,0.63),(0.87,0.65),(0.96,0.37)] as [(CGFloat,CGFloat)] {
                var tree = Path()
                tree.move(to:pt(x,y))
                tree.addLine(to:pt(x-0.085,1))
                tree.addLine(to:pt(x+0.085,1))
                tree.closeSubpath()
                context.fill(tree,with:.color(pine))
            }
        }.accessibilityHidden(true)
    }
}
