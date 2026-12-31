import SchoolSession
import SwiftUI
import WikiCore

extension SchoolSyncError {
    var schoolLoginMessage: String {
        switch self {
        case .sessionExpired: "未能确认教务会话。请使用学校网页登录，进入教务系统后再轻点“完成”。"
        case .parseFailure, .unsupportedPortalResponse: "暂时无法确认教务登录状态，请在学校网页核对后重试。"
        case .storageFailure: "未能在本机保存教务会话。请解锁设备并检查存储空间后重试。"
        default: schoolMessage
        }
    }

    var schoolMessage: String {
        switch self {
        case .invalidCredentials: "账号或密码未通过验证，请核对后重试。"
        case .challengeRequired: "请使用学校网页登录，完成身份验证。"
        case .challengeCancelled, .cancelled: "已取消本次操作。"
        case .sessionExpired: "会话过期，请重新登录。"
        case .networkFailure: "暂时无法连接学校服务，请稍后重试。"
        case .serviceUnavailable: "学校系统正在维护或暂停服务，请稍后重试。"
        case .parseFailure: "部分教务数据无法读取，请重新同步或前往教务系统核对。"
        case .rateLimited: "学校暂时限制了请求次数，请稍后再试。"
        case .unsupportedPortalResponse: "学校页面或学期选项已变化，请到教务系统核对。"
        case .storageFailure: "本机教务数据处理失败。请解锁设备并检查存储空间后重试。"
        }
    }
}

/// The first card of 个人: a mark, the state of the school login, then its two actions.
struct SchoolAccountView: View {
    let store: AppStore
    let campus: Campus
    @State private var sheet: Sheet?
    /// 切换账号 and 重新登录 close the settings first. The login opens once they are gone.
    @State private var opensLogin = false
    @Environment(\.dynamicTypeSize) private var size

    private enum Sheet: String, Identifiable {
        case login, settings
        var id: String { rawValue }
    }

    private var account: SchoolAccount { store.school }

    private var status: (title: String, detail: String) {
        switch account.state {
        case .signedOut where account.restorePending: return ("教务数据待读取", "解锁设备后可重试，无需重新登录")
        case .signedOut: return ("未登录", "手动课表和绩点无需登录")
        case .authenticating: return ("正在登录", "正在连接学校")
        case .expired:
            return ("请重新登录学校账号", account.hasSavedCourses ? "学校会话已过期，已同步的课表仍可查看" : "学校会话已过期")
        case .authenticated(let scope):
            if let date = account.lastSync, let timetable = account.timetable {
                return ("教务已连接", "\(termFacts(timetable.termId)) · \(syncTime(date, now: store.now)) 同步")
            }
            return ("教务已连接", "\(scope.displayLabel) · 尚未同步课表")
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: "person.fill")
                .font(.system(size: 36))
                .foregroundStyle(Color.white)
                .frame(width: 76, height: 76)
                .background(Palette.hero, in: Circle())
                .accessibilityHidden(true)
            VStack(spacing: 3) {
                Text(status.title).font(.title2.bold()).foregroundStyle(Palette.ink)
                Text(status.detail).font(.subheadline.monospacedDigit()).foregroundStyle(Palette.ink2)
            }
            .multilineTextAlignment(.center)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("school.status")
            .padding(.top, 14)
            if account.busy { ProgressView().padding(.top, 10) }
            if let message = account.failureMessage, account.failure != .sessionExpired || account.state == .signedOut {
                Notice(message).padding(.top, 14)
            }
            if let proposal = account.proposal {
                SchoolProposalNotice(store: store, proposal: proposal).padding(.top, 14)
            }
            buttons.padding(.top, 20)
        }
        .padding(.top, 26)
        .padding([.horizontal, .bottom], Metrics.inset)
        .card()
        .sheet(item: $sheet) {
            if opensLogin {
                opensLogin = false
                sheet = .login
            }
        } content: { destination in
            switch destination {
            case .login:
                SchoolLoginSheet(store: store, campus: campus)
            case .settings:
                SchoolSettingsSheet(store: store, campus: campus) { opensLogin = true }
                    .onAppear { opensLogin = false }
            }
        }
    }

    @ViewBuilder private var buttons: some View {
        // Three buttons do not fit side by side.
        if size.isAccessibilitySize || account.restorePending {
            VStack(spacing: 10) { actions }
        } else {
            HStack(spacing: 10) { actions }
        }
    }

    @ViewBuilder private var actions: some View {
        if account.scope != nil {
            Button("登录设置") { sheet = .settings }
                .buttonStyle(CapsuleButtonStyle())
                .accessibilityIdentifier("school.settings")
        } else {
            Button(account.state == .signedOut ? "学校统一认证" : "重新登录") { sheet = .login }
                .buttonStyle(CapsuleButtonStyle(kind: .filled))
                .disabled(account.busy)
                .accessibilityIdentifier("school.login")
        }
        if account.restorePending {
            Button("重试读取") { Task { await store.retryStorage() } }
                .buttonStyle(CapsuleButtonStyle())
                .disabled(account.busy)
                .accessibilityIdentifier("school.retryRestore")
        }
        // A failed clean-up can be repeated after the login is gone.
        if account.state != .signedOut || account.failure == .storageFailure {
            SchoolRemovalButton(title: "退出学校账号", confirmation: "确认退出并清除") {
                await store.logoutSchool()
            }
            .buttonStyle(CapsuleButtonStyle(kind: .destructive))
            .accessibilityIdentifier("school.logout")
        }
    }
}

/// "今天 09:00", or "9月6日 21:30" for another day.
func syncTime(_ date: Date, now: Date) -> String {
    let calendar = CampusCalendar.calendar
    let parts = calendar.dateComponents([.month, .day, .hour, .minute], from: date)
    let day = calendar.isDate(date, inSameDayAs: now) ? "今天" : "\(parts.month ?? 0)月\(parts.day ?? 0)日"
    return day + String(format: " %02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
}

/// 登录设置: which term syncs, both refresh buttons, and the change to another account.
private struct SchoolSettingsSheet: View {
    let store: AppStore
    let campus: Campus
    /// The login should follow as soon as this sheet is gone.
    let opensLogin: @MainActor () -> Void
    @Environment(\.dismiss) private var dismiss
    /// The semester chosen here while its request runs. The saved one stays what it is.
    @State private var requested: String?
    /// Nothing may close the sheet before the old account is gone and the login is announced.
    @State private var switching = false

    private var account: SchoolAccount { store.school }
    private var live: Bool { account.scope != nil }

    var body: some View {
        NavigationStack {
            List {
                if live { sync } else { ended }
                Section {
                    SchoolRemovalButton(title: "切换账号", confirmation: "清除并切换账号") { await switchAccount() }
                        .disabled(account.busy || switching)
                        .accessibilityIdentifier("school.switch")
                } footer: {
                    Text("应用不保存账号和密码，只将学校会话保存到本机钥匙串。")
                }
            }
            .navigationTitle("登录设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .disabled(switching)
                        .accessibilityIdentifier("school.settings.done")
                }
            }
        }
        .interactiveDismissDisabled(switching)
        .tint(Palette.tint)
        .presentationDetents([.medium, .large])
        .schoolPrivacyShield()
    }

    private func switchAccount() async {
        guard !switching else { return }
        switching = true
        defer { switching = false }
        guard await store.logoutSchool() else { return }
        opensLogin()
        dismiss()
    }

    private var sync: some View {
        Section {
            if account.choices.isEmpty {
                refresh("获取可用学期") { await store.fetchSchoolTerms() }
                    .accessibilityIdentifier("school.fetchTerms")
            } else {
                termPicker
            }
            if let saved = account.timetable?.termId, saved != store.termId {
                LabeledContent("当前显示", value: termTitle(store.termId))
                LabeledContent("上次同步", value: termTitle(saved))
                Button("显示已同步的课表") { Task { await store.showSavedSchoolTerm() } }.disabled(account.busy)
            }
            refresh("刷新课表") {
                await store.refreshSchoolTimetable(termId: account.timetable?.termId, campus: campus)
            }
            .accessibilityIdentifier("school.refreshSchedule")
            refresh("刷新成绩") { await store.refreshSchoolGrades() }
                .accessibilityIdentifier("school.refreshGrades")
            if account.busy { ProgressView("正在连接学校") }
            if let proposal = account.proposal { SchoolProposalNotice(store: store, proposal: proposal) }
            // Each resource reports its own problem.
            ForEach([account.sessionMessage, account.scheduleMessage, account.gradeMessage].compactMap { $0 },
                    id: \.self) { Notice($0) }
        } header: {
            Text("教务同步")
        } footer: {
            grades
        }
    }

    /// The session ended while the sheet was open. Its actions would do nothing.
    private var ended: some View {
        Section {
            Notice(account.sessionMessage ?? "教务会话已结束，请重新登录。", symbol: "lock.fill")
            Button("重新登录") {
                opensLogin()
                dismiss()
            }
            .disabled(account.busy || switching)
            .accessibilityIdentifier("school.settings.login")
        } header: {
            Text("教务同步")
        } footer: {
            if account.hasSavedCourses { Text("已同步的课表仍可查看，重新登录时会清除。") }
        }
    }

    @ViewBuilder private var grades: some View {
        if let grades = account.grades, let date = account.gradeSync {
            Text("成绩 \(grades.entries.count) 条 · \(syncTime(date, now: store.now)) 更新。成绩只保留在内存中，关闭应用后需重新获取。")
                .accessibilityIdentifier("school.gradeStatus")
        } else {
            Text("成绩可在“首页 → 成绩查询”中查看，只保留在内存中。")
        }
    }

    private func refresh(_ title: String, action: @escaping @MainActor () async -> Void) -> some View {
        Button(title) { Task { await action() } }.disabled(account.busy || !live)
    }

    /// Always one of the listed choices, or the placeholder.
    private var shownTerm: String? {
        guard let term = requested ?? account.timetable?.termId, account.choices.contains(term) else { return nil }
        return term
    }

    private var termPicker: some View {
        Picker("同步学期", selection: Binding(
            get: { shownTerm },
            set: { id in
                guard let id, requested == nil, !account.busy else { return }
                requested = id
                Task {
                    defer { requested = nil }
                    await store.refreshSchoolTimetable(termId: id, campus: campus)
                }
            }
        )) {
            if shownTerm == nil { Text("选择学期").tag(String?.none) }
            ForEach(account.choices, id: \.self) { term in Text(termTitle(term)).tag(String?.some(term)) }
        }
        .pickerStyle(.menu)
        .disabled(account.busy)
        .accessibilityIdentifier("school.term")
    }
}

/// Each button owns its confirmation, which iOS 26 and later show next to the button that opened it.
private struct SchoolRemovalButton: View {
    let title: String
    let confirmation: String
    let action: @MainActor () async -> Void
    @State private var confirming = false

    var body: some View {
        Button(title) { confirming = true }
            .confirmationDialog("清除本机教务数据？", isPresented: $confirming, titleVisibility: .visible) {
                Button(confirmation, role: .destructive) { Task { await action() } }
                Button("取消", role: .cancel) {}
            } message: {
                Text("本机将删除学校会话、同步课表、校历和同步成绩。手动课程、导入课表、手动成绩和自定义教学周都会保留。")
            }
    }
}
