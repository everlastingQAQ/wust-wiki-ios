import SwiftUI
import SchoolSession
import WikiContract
import WikiCore

struct ProfileView: View {
    let store: AppStore
    @Binding var campus: Campus
    @State private var showingDiagnostics = false
    @State private var showingTerms = false
    @State private var taps = 0
    @State private var resetFile: LocalPersistence.File?
    @State private var action = LocalAction()

    private enum Route: Hashable { case downloads, privacy, about }

    var body: some View {
        List {
            SchoolAccountView(store: store, campus: campus)
            if !store.local.problems.isEmpty { recovery }
            Section("校区与学期") {
                Picker(selection: $campus) {
                    ForEach(Campus.allCases, id: \.self) { value in Text(value.title).tag(value) }
                } label: {
                    HStack(spacing: Metrics.badgeGap) {
                        IconBadge(symbol: "mappin.and.ellipse", tint: .gray)
                        Text("校区").font(.body.weight(.medium))
                    }
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("settings.campus")
                Button { showingTerms = true } label: {
                    HStack(spacing: Metrics.badgeGap) {
                        DirectoryRow(title: "学期与教学周", subtitle: "\(termTitle(store.termId)) · \(store.teachingWeek.title)",
                                     symbol: "calendar", tint: .gray)
                        RowChevron()
                    }
                }
                .disabled(store.local.problems[.terms] != nil)
                .accessibilityIdentifier("profile.terms")
            }
            Section {
                NavigationLink(value: Route.downloads) {
                    DirectoryRow(title: "已下载的培养方案", subtitle: store.storageSummary, symbol: "folder.fill", tint: .gray)
                }
                .accessibilityIdentifier("settings.downloads")
            } header: {
                Text("离线文件")
            } footer: {
                Text(store.terms == nil || store.catalog == nil ? "离线资料加载失败" : "校历与手册已内置，无需下载。")
                    .accessibilityIdentifier("settings.offline")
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
                .accessibilityIdentifier("settings.version")
                .accessibilityHint("连续轻点五次打开诊断")
                #if DEBUG
                if store.isUITest { diagnosticsButton }
                #endif
                #else
                version.accessibilityIdentifier("settings.version")
                diagnosticsButton
                #endif
                NavigationLink(value: Route.privacy) {
                    DirectoryRow(title: "隐私说明", symbol: "hand.raised.fill", tint: .gray)
                }
                .accessibilityIdentifier("settings.privacy")
                NavigationLink(value: Route.about) {
                    DirectoryRow(title: "关于", symbol: "book.closed.fill", tint: .gray)
                }
                .accessibilityIdentifier("settings.about")
            }
        }
        .listStyle(.insetGrouped)
        .browsingText()
        .navigationTitle("个人")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: Route.self) { route in
            switch route {
            case .downloads: SavedCurriculaView(store: store)
            case .privacy: PrivacyView()
            case .about: AboutView()
            }
        }
        .task { await store.refreshSaved() }
        .sheet(isPresented: $showingDiagnostics) { DiagnosticsSheet(store: store) }
        .sheet(isPresented: $showingTerms) { TermSettingsSheet(store: store) }
        .localAction(action)
    }

    private var recovery: some View {
        Section {
            ForEach(LocalPersistence.File.allCases) { file in
                if let problem = store.local.problems[file] {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(file.title).font(.headline)
                        switch problem {
                        case .corrupt:
                            Text("文件已损坏，原件保留在本机。重置会永久删除此文件。")
                            Button("重置\(file.title)", role: .destructive) { resetFile = file }
                                .buttonStyle(.borderless)
                        case .newerVersion:
                            Text("文件来自其他版本，已暂停写入。请更新应用后重试。")
                        default:
                            Text("暂时无法读取，原文件没有更改。请解锁设备后重试。")
                        }
                    }
                }
            }
            Button("重试读取") { action.perform { await store.loadLocalData() } }
        } header: {
            Text("本机数据状态")
        }
        .confirmationDialog("永久删除损坏的文件？", isPresented: Binding(
            get: { resetFile != nil }, set: { if !$0 { resetFile = nil } }
        ), titleVisibility: .visible, presenting: resetFile) { file in
            Button("重置\(file.title)", role: .destructive) {
                action.perform { try await store.resetCorruptFile(file) }
            }
            Button("取消", role: .cancel) {}
        }
    }

    private var version: some View {
        DirectoryRow(title: "版本 \(store.version) (\(store.build))", subtitle: store.channel.rawValue,
                     symbol: "info.circle.fill", tint: .gray)
    }

    private var diagnosticsButton: some View {
        Button { showingDiagnostics = true } label: {
            HStack(spacing: Metrics.badgeGap) {
                DirectoryRow(title: "帮助与诊断", symbol: "stethoscope", tint: .gray)
                RowChevron()
            }
        }
        .accessibilityIdentifier("settings.diagnosticsButton")
    }
}

private struct PrivacyView: View {
    var body: some View {
        List {
            Section("课表与成绩") {
                Text("手动课表和绩点无需登录。教务同步由本机直连学校，应用不保存密码。同步成绩只留在内存。")
                Text("导出只包含手动和导入的课程，分享前请核对教师、地点和备注。")
            }
            Section("手册与服务") {
                Text("手册与搜索在本机运行，培养方案按需下载。食堂仅匿名读取，不跟踪用户。")
                Text("诊断仅保留在内存中，不含课表和成绩，由你主动复制或分享。")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("隐私说明")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct AboutView: View {
    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text("武科大 Wiki").font(.title3.bold())
                    Text("校园生活指南、本机课表与绩点计算").font(.subheadline).foregroundStyle(Color.secondary)
                }
                .padding(.vertical, 2)
                WebsiteLink(title: "武科大 Wiki 网页版", address: "https://wiki.wustacm.com/")
            } footer: {
                Text("学生维护，非学校官方应用。校园资料来自获授权的武科大 Wiki。校历、成绩和办理要求请以学校最新通知及教务系统为准。")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("关于")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private extension LocalPersistence.File {
    var title: String {
        switch self {
        case .courses: "本机课表"
        case .grades: "本机成绩"
        case .terms: "学期设置"
        }
    }
}
