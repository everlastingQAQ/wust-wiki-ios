import SwiftUI
import SchoolSession
import WikiContract
import WikiCore

/// 个人: the school account, then settings, then information.
struct ProfileView: View {
    let store: AppStore
    @Binding var campus: Campus
    @State private var showingDiagnostics = false
    @State private var showingTerms = false
    @State private var resetFile: LocalPersistence.File?
    @State private var action = LocalAction()
    @Environment(\.pageMargin) private var margin

    private enum Route: Hashable { case downloads, privacy, about }

    private var week: String {
        switch store.teachingWeek {
        case .week(let number): "第 \(number) 周"
        case .beforeTerm: "未开学"
        case .outOfRange: "超出学期"
        case .unconfirmed: "待确认"
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: Metrics.cardSpacing) {
                SchoolAccountView(store: store, campus: campus)
                if !store.local.problems.isEmpty { recovery }
                settings
                information
                Text("学生维护，非学校官方应用")
                    .font(.footnote)
                    .foregroundStyle(Palette.ink2)
                    .frame(maxWidth: .infinity)
                    .padding(.top, -4)
            }
            .padding(.horizontal, margin)
            .padding(.top, 12)
            .padding(.bottom, 20)
        }
        .browsingText()
        .background(Palette.canvas)
        .navigationTitle("个人")
        .toolbarTitleDisplayMode(.inlineLarge)
        .navigationDestination(for: Route.self) { route in
            switch route {
            case .downloads: SavedCurriculaView(store: store)
            case .privacy: PrivacyView()
            case .about: AboutView(store: store)
            }
        }
        .task { await store.refreshSaved() }
        .sheet(isPresented: $showingDiagnostics) { DiagnosticsSheet(store: store) }
        .sheet(isPresented: $showingTerms) { TermSettingsSheet(store: store) }
        .localAction(action)
    }

    private var settings: some View {
        VStack(spacing: 0) {
            Menu {
                Picker("校区", selection: $campus) {
                    ForEach(Campus.allCases, id: \.self) { value in Text(value.title).tag(value) }
                }
                .pickerStyle(.inline)
            } label: {
                EntryRow(icon: EntryIcon("mappin.and.ellipse", .blue), title: "校区", value: campus.title,
                         size: .setting, accessory: .menu)
            }
            .accessibilityIdentifier("settings.campus")
            divider
            Button { showingTerms = true } label: {
                EntryRow(icon: EntryIcon("calendar", .jade), title: "学期与教学周", value: week, size: .setting)
            }
            .buttonStyle(RowButtonStyle())
            .disabled(store.local.problems[.terms] != nil)
            .accessibilityIdentifier("profile.terms")
            divider
            NavigationLink(value: Route.downloads) {
                EntryRow(icon: EntryIcon("arrow.down.circle.fill", .violet), title: "已下载的培养方案",
                         value: store.storageUnavailable ? "无法读取" : "\(store.saved.count) 份", size: .setting)
            }
            .buttonStyle(RowButtonStyle())
            .accessibilityIdentifier("settings.downloads")
        }
        .card()
    }

    private var information: some View {
        VStack(spacing: 0) {
            NavigationLink(value: Route.privacy) {
                EntryRow(icon: EntryIcon("hand.raised.fill", .blue), title: "隐私说明", size: .setting)
            }
            .accessibilityIdentifier("settings.privacy")
            divider
            Button { showingDiagnostics = true } label: {
                EntryRow(icon: EntryIcon("questionmark.circle.fill", .jade), title: "帮助与诊断", size: .setting)
            }
            .accessibilityIdentifier("settings.diagnosticsButton")
            divider
            NavigationLink(value: Route.about) {
                EntryRow(icon: EntryIcon("info.circle.fill", .gray), title: "关于", value: store.version, size: .setting)
            }
            .accessibilityIdentifier("settings.about")
        }
        .buttonStyle(RowButtonStyle())
        .card()
    }

    /// Takes no height, so every row stays 54 points tall.
    private var divider: some View {
        RowDivider(leading: EntryRow.separator(.setting)).frame(height: 0, alignment: .top).zIndex(1)
    }

    /// Damaged files come first, because everything below may be missing data.
    private var recovery: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("本机数据状态").font(.headline).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
            ForEach(LocalPersistence.File.allCases) { file in
                if let problem = store.local.problems[file] { status(of: file, problem) }
            }
            Button("重试读取") { action.perform { await store.retryStorage() } }
                .buttonStyle(CapsuleButtonStyle())
        }
        .padding(Metrics.inset)
        .card()
        .confirmationDialog("永久删除损坏的文件？", isPresented: Binding(
            get: { resetFile != nil }, set: { if !$0 { resetFile = nil } }
        ), titleVisibility: .visible, presenting: resetFile) { file in
            Button("重置\(file.title)", role: .destructive) {
                action.perform { try await store.resetCorruptFile(file) }
            }
            Button("取消", role: .cancel) {}
        }
    }

    @ViewBuilder private func status(of file: LocalPersistence.File, _ problem: LocalPersistence.Problem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Notice(file.title, font: .headline)
            Group {
                switch problem {
                case .corrupt: Text("文件已损坏，原件保留在本机。重置会永久删除此文件。")
                case .newerVersion: Text("文件来自其他版本，已暂停写入。请更新应用后重试。")
                default: Text("暂时无法读取，原文件没有更改。请解锁设备后重试。")
                }
            }
            .font(.subheadline)
            .foregroundStyle(Palette.ink2)
            if problem == .corrupt {
                Button("重置\(file.title)") { resetFile = file }
                    .buttonStyle(CapsuleButtonStyle(kind: .destructive))
            }
        }
    }
}

private struct PrivacyView: View {
    var body: some View {
        List {
            Section("课表与成绩") {
                Text("手动课表和绩点无需登录。教务同步由本机直连学校，应用不保存密码。同步成绩只留在内存。")
                Text("本机只保存一个学期的教务课表，替换前会先询问。会话过期后仍可查看，重新登录或退出时删除。")
                Text("导出只包含手动和导入的课程，分享前请核对教师、地点和备注。")
            }
            Section("手册与服务") {
                Text("手册与搜索在本机运行，培养方案按需下载。食堂仅匿名读取，不跟踪用户。")
                Text("诊断仅保留在内存中，只记录步骤和原因代码，不含课表、成绩、学期和网页内容，由你主动复制或分享。")
            }
        }
        .wikiListCanvas()
        .navigationTitle("隐私说明")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct AboutView: View {
    let store: AppStore
    @State private var showingDiagnostics = false
    @State private var taps = 0

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text("武科大 Wiki").font(.title2.bold()).foregroundStyle(Palette.ink)
                    Text("校园生活指南、本机课表与绩点计算").font(.subheadline).foregroundStyle(Palette.ink2)
                }
                .padding(.vertical, 2)
                WebsiteLink(title: "武科大 Wiki 网页版", address: "https://wiki.wustacm.com/")
            } footer: {
                Text("学生维护，非学校官方应用。校园资料来自获授权的武科大 Wiki。校历、成绩和办理要求请以学校最新通知及教务系统为准。")
            }
            Section {
                version
            } footer: {
                Text(store.terms == nil || store.catalog == nil ? "离线资料加载失败" : "校历与手册已内置，无需下载。")
                    .accessibilityIdentifier("settings.offline")
            }
        }
        .wikiListCanvas()
        .navigationTitle("关于")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingDiagnostics) { DiagnosticsSheet(store: store) }
    }

    @ViewBuilder private var version: some View {
        let row = DirectoryRow(title: "版本 \(store.version) (\(store.build))", subtitle: store.channel.rawValue)
        #if PREVIEW_DIAGNOSTICS
        Button {
            taps += 1
            if taps == 5 {
                taps = 0
                showingDiagnostics = true
            }
        } label: { row }
        .accessibilityIdentifier("settings.version")
        .accessibilityHint("连续轻点五次打开诊断")
        #else
        row.accessibilityIdentifier("settings.version")
        #endif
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
