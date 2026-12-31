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

struct SchoolAccountView: View {
    let store: AppStore
    let campus: Campus
    @State private var login = false

    private var account: SchoolAccount { store.school }

    private var status: String {
        switch account.state {
        case .signedOut: return "未登录 · 可继续使用离线功能"
        case .authenticating: return "正在登录"
        case .expired: return "会话过期，需重新登录"
        case .authenticated(let scope):
            if let date = account.lastSync, let timetable = account.timetable {
                return "\(timetable.termId) · \(timetable.courses.count) 门次\n上次同步 \(timestamp(date))"
            }
            return "\(scope.displayLabel) · 尚未同步课表"
        }
    }

    private func timestamp(_ date: Date) -> String {
        let time = CampusCalendar.calendar.dateComponents([.hour, .minute], from: date)
        return CampusCalendar.dayString(date) + String(format: " %02d:%02d", time.hour ?? 0, time.minute ?? 0)
    }

    var body: some View {
        Section {
            HStack(spacing: Metrics.badgeGap) {
                IconBadge(symbol: "building.columns.fill")
                VStack(alignment: .leading, spacing: 2) {
                    Text("武科大教务同步").font(.body.weight(.medium))
                    Text(status)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("school.status")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if account.busy { ProgressView() }
            }
            .padding(.vertical, 2)
            .separatorAtContentEdge()
            .sheet(isPresented: $login) { SchoolLoginSheet(store: store, campus: campus) }
            if let message = account.failureMessage, account.failure != .sessionExpired || account.state == .signedOut {
                Notice(message, font: .footnote)
            }
            if account.scope != nil {
                if !account.terms.isEmpty { termPicker }
                refreshButtons
            } else {
                Button { login = true } label: {
                    Text(account.state == .signedOut ? "登录教务系统" : "重新登录").wideButtonLabel()
                }
                .buttonStyle(.borderedProminent)
                .disabled(account.busy)
                .accessibilityIdentifier("school.login")
            }
        } footer: {
            footer
        }
        if account.state != .signedOut || account.failure == .storageFailure {
            Section {
                if account.scope != nil {
                    SchoolRemovalButton(title: "切换账号", confirmation: "清除并切换账号") {
                        if await store.logoutSchool() { login = true }
                    }
                    .disabled(account.busy)
                    .accessibilityIdentifier("school.switch")
                }
                SchoolRemovalButton(title: "退出并清除教务数据", confirmation: "确认退出并清除", role: .destructive) {
                    await store.logoutSchool()
                }
                .accessibilityIdentifier("school.logout")
            }
        }
    }

    @ViewBuilder private var footer: some View {
        if account.scope == nil {
            Text("手动课表和绩点无需登录。应用不保存学校密码。")
        } else if let grades = account.grades, let date = account.gradeSync {
            Text("成绩 \(grades.entries.count) 条 · 更新于 \(timestamp(date))。成绩只保留在内存中，关闭应用后需重新获取。")
                .accessibilityIdentifier("school.gradeStatus")
        } else {
            Text("成绩可在“首页 → 成绩查询”中查看，只保留在内存中。")
        }
    }

    private var termPicker: some View {
        Picker("同步学期", selection: Binding(
            get: { account.timetable?.termId },
            set: { id in
                guard let id else { return }
                Task { await store.refreshSchoolTimetable(termId: id, campus: campus) }
            }
        )) {
            if account.timetable == nil { Text("选择学期").tag(String?.none) }
            ForEach(account.terms) { term in Text(term.id).tag(String?.some(term.id)) }
        }
        .pickerStyle(.menu)
        .disabled(account.busy)
        .accessibilityIdentifier("school.term")
    }

    /// Two flexible labels without icons share the row, so both buttons are always the same size.
    private var refreshButtons: some View {
        HStack(spacing: 10) {
            Button {
                Task { await store.refreshSchoolTimetable(termId: account.timetable?.termId, campus: campus) }
            } label: {
                Text("刷新课表").wideButtonLabel()
            }
            .accessibilityIdentifier("school.refreshSchedule")
            Button {
                Task { await store.refreshSchoolGrades() }
            } label: {
                Text("刷新成绩").wideButtonLabel()
            }
            .accessibilityIdentifier("school.refreshGrades")
        }
        .buttonStyle(.bordered)
        .disabled(account.busy)
    }
}

/// Each button owns its confirmation, which iOS 26 and later show next to the button that opened it.
private struct SchoolRemovalButton: View {
    let title: String
    let confirmation: String
    var role: ButtonRole?
    let action: @MainActor () async -> Void
    @State private var confirming = false

    var body: some View {
        Button(title, role: role) { confirming = true }
            .confirmationDialog("清除本机教务数据？", isPresented: $confirming, titleVisibility: .visible) {
                Button(confirmation, role: .destructive) { Task { await action() } }
                Button("取消", role: .cancel) {}
            } message: {
                Text("本机将删除学校会话、同步课表、校历和同步成绩。手动课程、导入课表、手动成绩和自定义教学周都会保留。")
            }
    }
}
