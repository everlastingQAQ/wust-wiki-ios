import SwiftUI
import WikiContract

struct SettingsView: View {
    let store: AppStore
    @Binding var campus: Campus
    @State private var showingDiagnostics = false
    @State private var taps = 0

    var body: some View {
        List {
            Section("校园") {
                Picker("校区", selection: $campus) {
                    ForEach(Campus.allCases, id: \.self) { value in Text(value.title).tag(value) }
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("settings.campus")
                Label(store.terms == nil || store.catalog == nil ? "离线资料加载失败" : "校历与手册可离线",
                      systemImage: "internaldrive")
                    .accessibilityIdentifier("settings.offline")
            }
            Section("离线培养方案管理") {
                NavigationLink {
                    SavedCurriculaView(store: store)
                } label: {
                    DirectoryRow(title: "已下载文件", subtitle: store.storageSummary, symbol: "folder.fill")
                }
                .accessibilityIdentifier("settings.downloads")
            }
            Section("应用信息") {
                #if PREVIEW_DIAGNOSTICS
                Button {
                    taps += 1
                    if taps == 5 {
                        taps = 0
                        showingDiagnostics = true
                    }
                } label: { version }
                .foregroundStyle(.primary)
                .accessibilityIdentifier("settings.version")
                .accessibilityHint("连续轻点五次打开诊断")
                #if DEBUG
                if store.isUITest {
                    diagnosticsButton
                }
                #endif
                #else
                version.accessibilityIdentifier("settings.version")
                diagnosticsButton
                #endif
                NavigationLink("关于") {
                    List {
                        Text("武科大 Wiki").font(.title2.bold())
                        Text("学生维护 · 非学校官方应用")
                        Text("校园生活指南 · M1。今日页的课程和绩点为虚构示例。")
                        WebsiteLink(title: "武科大 Wiki", address: "https://wiki.wustacm.com/")
                        Text("校园资料来自获授权的武科大 Wiki。办理要求请以学校最新通知为准。")
                    }.navigationTitle("关于")
                }
                .accessibilityIdentifier("settings.about")
            }
            Section("隐私") {
                Text("手册与搜索在本机运行，培养方案按需下载。食堂仅匿名读取，无需登录，不跟踪用户。校区偏好保存在本机，诊断只在内存中保留，由你主动复制或分享。")
                    .accessibilityIdentifier("settings.privacy")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("设置")
        .task { await store.refreshSaved() }
        .sheet(isPresented: $showingDiagnostics) { DiagnosticsSheet(store: store) }
    }

    private var version: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("版本 \(store.version) (\(store.build))")
            Text(store.channel.rawValue).font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var diagnosticsButton: some View {
        Button("帮助与诊断") { showingDiagnostics = true }
            .accessibilityIdentifier("settings.diagnosticsButton")
    }
}
