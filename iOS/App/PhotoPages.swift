import SwiftUI
import PhotosUI
import UIKit

private struct PhotoZoom: View {
    let image: UIImage
    @State private var zoom = 1.0
    var body: some View {
        GeometryReader { proxy in
            ScrollView([.horizontal,.vertical]) {
                Image(uiImage:image).resizable().scaledToFit()
                    .frame(width:proxy.size.width*zoom)
                    .accessibilityLabel("校对用图片")
            }
        }
        .safeAreaInset(edge:.bottom) {
            HStack {
                Image(systemName:"minus.magnifyingglass")
                Slider(value:$zoom,in:1...5).accessibilityLabel("图片放大倍率")
                Image(systemName:"plus.magnifyingglass")
            }.padding().background(Theme.surface)
        }
    }
}

struct OriginalPhotoButton: View {
    let id:String
    var body: some View {
        NavigationLink { OriginalPhotoPage(id:id) } label: { Label("查看原图",systemImage:"photo") }
    }
}

private struct OriginalPhotoPage: View {
    let id:String
    @State private var image:UIImage?
    @State private var failed = false
    @State private var reload = UUID()
    var body: some View {
        Group {
            if let image { PhotoZoom(image:image) }
            else if failed {
                VStack {
                    Text("原图不可用，正文仍可阅读。")
                    Button("重试") { failed = false; reload = UUID() }
                }
            } else { ProgressView("正在读取原图") }
        }
        .navigationTitle("原图对照")
        .navigationBarTitleDisplayMode(.inline)
        .task(id:reload) {
            do {
                let docID = id
                let source = try await StudyDatabase.shared.access { try $0.materialPhoto(docID) }
                image = try PhotoEditor.display(source)
            } catch { failed = true }
        }
    }
}

struct PhotoComparison: View {
    let flow: TextFlow
    @State private var caret:NSRange?
    @State private var savedOffset:CGPoint = .zero
    @State private var resumeTyping = false
    var body: some View {
        @Bindable var model = flow.photo
        HStack {
            Label("原图对照",systemImage:"photo").font(.headline)
            Spacer()
            Button(model.thumbnail == nil ? "重新选图" : "换图或调整") {
                flow.editor?.resignFirstResponder()
                flow.adjustPhoto()
            }.frame(minHeight:44).disabled(flow.composing)
                .accessibilityHint("可重新选择图片、调整识别范围或重新识别英文")
        }
        if let image = model.thumbnail {
            Button {
                caret = flow.editor?.selectedRange
                savedOffset = flow.editor?.contentOffset ?? .zero
                resumeTyping = flow.editor?.isFirstResponder ?? false
                flow.editor?.resignFirstResponder()
                model.comparing = true
            } label: {
                Image(uiImage:image).resizable().scaledToFit().frame(maxWidth:.infinity).frame(height:148)
                    .background(Theme.surface,in:RoundedRectangle(cornerRadius:16))
                    .overlay(alignment:.bottomTrailing) {
                        Image(systemName:"plus.magnifyingglass").foregroundStyle(Theme.blue)
                            .padding(10).background(.regularMaterial,in:Circle()).padding(6)
                    }
            }
            .disabled(flow.composing).accessibilityLabel("放大查看识别图").accessibilityIdentifier("photo.compare")
            .fullScreenCover(isPresented:$model.comparing,onDismiss:restoreEditor) {
                NavigationStack {
                    PhotoZoom(image:image).navigationTitle("原图对照").navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement:.cancellationAction) {
                                Button("关闭") { model.comparing = false }
                            }
                        }
                }
            }
        } else if !flow.busy {
            Text("原图不可用。校对文字仍保留，重新选图后可以继续保存。")
                .font(.footnote).foregroundStyle(Theme.destructive)
        }
    }

    private func restoreEditor() {
        guard let editor = flow.editor, let caret, NSMaxRange(caret) <= editor.text.utf16.count else { return }
        if resumeTyping { editor.becomeFirstResponder() }
        editor.selectedRange = caret
        editor.setContentOffset(savedOffset,animated:false)
    }
}

private struct RegionEditor: View {
    let image:UIImage
    @Binding var region:PhotoRegion

    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            Text("在正向原图上拖动框选文字").font(.subheadline).foregroundStyle(Theme.secondary)
            Image(uiImage:image).resizable().scaledToFit()
                .overlay {
                    GeometryReader { proxy in
                        let width = proxy.size.width, height = proxy.size.height
                        let box = CGRect(x:width*region.x,y:height*region.y,width:width*region.w,height:height*region.h)
                        Path { p in
                            p.addRect(CGRect(origin:.zero,size:proxy.size))
                            p.addRect(box)
                        }.fill(Color.black.opacity(0.42),style:FillStyle(eoFill:true))
                        Path { $0.addRect(box) }.stroke(Theme.blue,lineWidth:2)
                    }
                }
                .contentShape(Rectangle())
                .overlay {
                    GeometryReader { proxy in
                        Color.clear.contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance:3).onChanged { value in
                                let start = value.startLocation, end = value.location
                                let w = max(1,proxy.size.width), h = max(1,proxy.size.height)
                                let left = max(0,min(start.x,end.x)/w), top = max(0,min(start.y,end.y)/h)
                                let right = min(1,max(start.x,end.x)/w), bottom = min(1,max(start.y,end.y)/h)
                                guard right-left >= 0.01, bottom-top >= 0.01 else { return }
                                region = PhotoRegion(x:left,y:top,w:right-left,h:bottom-top,turns:region.turns)
                            })
                    }
                }
                .frame(maxHeight:300)
                .accessibilityLabel("识别范围，默认整张图片")
            HStack {
                Button("全图") { region = PhotoRegion(turns:region.turns) }
                Spacer()
                Button { region.turns = (region.turns+1)%4 } label: {
                    Label("顺时针 \(region.turns*90)°",systemImage:"rotate.right")
                }.accessibilityLabel("顺时针转 90 度，当前 \(region.turns*90) 度")
            }.frame(minHeight:44)
            if let source = image.cgImage, let area = region.crop.pixels(source.width,source.height),
               let clipped = source.cropping(to:area) {
                let turns:[UIImage.Orientation] = [.up,.right,.down,.left]
                Text("识别预览").font(.caption).foregroundStyle(Theme.secondary)
                Image(uiImage:UIImage(cgImage:clipped,scale:1,orientation:turns[region.turns]))
                    .resizable().scaledToFit().frame(maxWidth:.infinity).frame(height:110)
                    .background(Theme.surface,in:RoundedRectangle(cornerRadius:12))
            }
        }
    }
}

struct PhotoAdjustment: View {
    let flow:TextFlow
    @State private var replaceManually = false
    var body: some View {
        @Bindable var model = flow.photo
        ScrollView {
            VStack(alignment:.leading,spacing:12) {
                if let proposed = model.proposed {
                    Text("核对后再替换").font(.headline)
                    Text("采用后将替换原图、选区和正文，保留手填标题。").font(.subheadline)
                    ScrollView { Text(proposed).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading) }
                        .frame(height:240).padding().background(Theme.surface,in:RoundedRectangle(cornerRadius:16))
                    Button("采用新结果") { model.save(proposed,flow:flow) }.buttonStyle(.borderedProminent)
                    Button("保留旧稿") { model.begin(); flow.edit(flow.draft) }.frame(minHeight:44)
                } else {
                    Text("图片仅在本机处理，适合单栏英文印刷体。").font(.subheadline).foregroundStyle(Theme.secondary)
                    Button(model.upright == nil ? "选择一张图片":"换一张图片") { model.picking = true }
                        .frame(minHeight:44).disabled(model.scanning).accessibilityIdentifier("photo.pick")
                    if let image = model.upright {
                        RegionEditor(image:image,region:$model.region).disabled(model.scanning)
                        if model.scanning {
                            HStack {
                                ProgressView("正在识别英文")
                                Spacer()
                                Button("取消识别") { model.cancel() }.frame(minHeight:44)
                            }
                        } else {
                            Button { model.scan(flow:flow) } label: {
                                Text("识别英文").frame(maxWidth:.infinity,minHeight:44)
                            }.buttonStyle(.borderedProminent).accessibilityIdentifier("photo.read")
                            Button("手动校对") {
                                if model.changedImage { replaceManually = true }
                                else { flow.edit(flow.draft) }
                            }.frame(minHeight:44)
                        }
                    }
                }
                if flow.busy { ProgressView("正在准备图片") }
                if let message = model.problem {
                    Text(message).foregroundStyle(Theme.destructive).font(.subheadline)
                }
            }.disabled(flow.busy).padding(20).frame(maxWidth:.infinity,alignment:.leading)
        }
        .photosPicker(isPresented:$model.picking,selection:$model.selection,matching:.images)
        .onAppear { if model.upright == nil { model.picking = true } }
        .onChange(of:model.selection) { _, item in if let item { model.choose(item,flow:flow) } }
        .alert("替换旧图和取区？",isPresented:$replaceManually) {
            Button("取消",role:.cancel) {}
            Button("替换图片，保留文字") { model.save(flow.body,flow:flow) }
        } message: { Text("原标题和正文将保留，请重新核对。") }
    }
}
