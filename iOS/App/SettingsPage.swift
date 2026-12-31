import SwiftUI

struct SettingsPage: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                VStack(spacing:9) {
                    Image(systemName:"checkmark.shield.fill")
                        .font(.system(size:31)).foregroundStyle(Theme.blue)
                        .frame(width:62,height:62)
                        .background(Theme.selection,in:RoundedRectangle(cornerRadius:19))
                        .accessibilityHidden(true)
                    Text("隐私与数据").font(.title2.bold())
                    Text("学习资料保存在本机").foregroundStyle(Theme.secondary).font(.subheadline)
                }.frame(maxWidth:.infinity).listRowBackground(Color.clear)
                AdviceSettingsSection()
                    .listRowBackground(Theme.surface)
                Section {
                    NavigationLink { DeviceInformation() } label: {
                        SettingsLabel(title:"本机数据说明",subtitle:"存储、删除与系统权限",icon:"internaldrive")
                    }.accessibilityIdentifier("settings.device")
                    NavigationLink { LicensesPage() } label: {
                        SettingsLabel(title:"关于与许可",subtitle:"课程版 " + LicensesPage.version,icon:"info.circle")
                    }.accessibilityIdentifier("settings.about")
                } footer: {
                    Text("离线阅读、查词与复习无需联网。仅在你主动测试连接或授权后发起辨义时访问DeepSeek 官方平台。")
                }.listRowBackground(Theme.surface)
            }
            .scrollContentBackground(.hidden).paperPage()
            .navigationTitle("设置").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.confirmationAction) {
                    Button("完成") { dismiss() }.accessibilityIdentifier("settings.close")
                }
            }
        }
    }
}

private struct SettingsLabel: View {
    let title, subtitle, icon:String
    var body: some View {
        HStack(spacing:12) {
            Image(systemName:icon).foregroundStyle(Theme.blue).font(.headline)
                .frame(width:36,height:36).background(Theme.selection,in:RoundedRectangle(cornerRadius:11))
                .accessibilityHidden(true)
            VStack(alignment:.leading,spacing:3) {
                Text(title).font(.body)
                Text(subtitle).font(.footnote).foregroundStyle(Theme.secondary)
            }
        }.padding(.vertical,4).frame(minHeight:48)
    }
}

private struct DeviceInformation: View {
    @Environment(StudyData.self) private var data
    var body: some View {
        List {
            if let error = data.error { DataNotice(message:error) }
            Section {
                Label("卸载或更换设备前请注意",systemImage:"exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.listening).font(.headline)
                Text("学习记录保存在这台 iPhone 上，应用内没有备份和跨设备同步。卸载可能永久丢失数据。")
            }.listRowBackground(Theme.listeningSurface)
            Section("保存与恢复") {
                Text("正文、原图、草稿、生词、复习日账和授权记录独立于临时缓存。空间不足时请腾出空间后重试，不要卸载应用。")
            }
            Section("删除的影响") {
                Text("删除材料后保留已收藏的原句和进度。永久删除学习卡会清除该卡明细，当日用量仍保留。")
            }
            Section("图片、录音与权限") {
                Text("系统选择器仅提供你选中的单张图片。文字识别在设备上完成，无需照片库全量权限。")
                Text("仅主动录音时启用麦克风。英语转写需要语音识别权限，只在设备上处理。音频和草稿保存在本机，删除个人听力材料后无法回听原声。")
                Text("点词时仍可单独选择 AI 辨义。该功能可能发送当前句文字，不会发送录音。")
            }
        }.navigationTitle("本机数据说明").navigationBarTitleDisplayMode(.inline)
    }
}

private struct LicensesPage: View {
    static var version:String {
        Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "版本未知"
    }
    var body: some View {
        List {
            Section("EchoMind · 课程版 " + Self.version) {
                Text("离线词典 · WordNet 3.0 与中文开放词网")
                Text("只发送当前原句、选词位置及词典候选，短文可能只有一句。你可以在设置的 AI 与隐私中查看授权状态。")
            }
            Section("资源与开源许可") {
                ForEach(LicenseFile.allCases,id:\.rawValue) { file in
                    NavigationLink(file.title) {
                        ScrollView {
                            Text(verbatim:file.content ?? "许可文件暂不可用")
                                .textSelection(.enabled).padding()
                        }.paperPage().navigationTitle(file.title)
                    }
                }
            }
        }.navigationTitle("关于与许可").navigationBarTitleDisplayMode(.inline)
    }
}
