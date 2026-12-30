import SchoolSession
import SwiftUI
import WikiCore

extension SchoolSyncError {
    var schoolMessage: String {
        switch self {
        case .invalidCredentials: "账号或密码未通过验证，请核对后重试。"
        case .challengeRequired: "请使用学校网页登录，完成身份验证。"
        case .challengeCancelled, .cancelled: "已取消本次操作。"
        case .sessionExpired: "会话过期，请重新登录。"
        case .networkFailure: "暂时无法连接学校服务，请稍后重试。"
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
    @State private var removal: Removal?
    @Environment(\.dynamicTypeSize) private var size

    private enum Removal: Identifiable {
        case logout, change
        var id: Self { self }
        var title: String { self == .change ? "清除并切换账号" : "确认退出并清除" }
    }

    private var account: SchoolAccount { store.school }

    private var status: String {
        switch account.state {
        case .signedOut: return "未登录 · 可继续使用离线功能"
        case .authenticating: return "正在登录"
        case .expired: return "会话过期需重新登录"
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
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "building.columns.fill")
                        .font(.title3)
                        .foregroundStyle(.tint)
                        .frame(width: 42, height: 42)
                        .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("武科大教务同步").font(.headline)
                        Text(status).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("school.status")
                    }
                    Spacer(minLength: 0)
                    if account.busy { ProgressView() }
                }
                if let failure = account.failure, failure != .sessionExpired {
                    Label(failure.schoolMessage, systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if account.scope != nil {
                    syncControls
                } else {
                    Button { login = true } label: {
                        Label(account.state == .signedOut ? "登录教务系统" : "重新登录", systemImage: "lock.shield")
                            .frame(maxWidth: .infinity, minHeight: 32)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(account.busy)
                    .accessibilityIdentifier("school.login")
                }
            }
            .padding(.vertical, 5)
            if account.state != .signedOut || account.failure == .storageFailure {
                if account.scope != nil {
                    Button("切换账号") { removal = .change }
                        .disabled(account.busy)
                        .accessibilityIdentifier("school.switch")
                }
                Button("退出并清除教务数据", role: .destructive) { removal = .logout }
                    .accessibilityIdentifier("school.logout")
            }
        }
        .sheet(isPresented: $login) { SchoolLoginSheet(store: store, campus: campus) }
        .confirmationDialog("清除本机教务数据？", isPresented: Binding(
            get: { removal != nil }, set: { if !$0 { removal = nil } }
        ), titleVisibility: .visible, presenting: removal) { action in
            Button(action.title, role: .destructive) {
                Task {
                    let success = await store.logoutSchool()
                    if success && action == .change { login = true }
                }
            }
            Button("取消", role: .cancel) {}
        } message: { _ in
            Text("本机将删除学校会话、同步课表、校历和同步成绩。手动课程、导入课表、手动成绩和自定义教学周都会保留。")
        }
    }

    private var syncControls: some View {
        let layout = size.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 10))
        return VStack(alignment: .leading, spacing: 12) {
            if !account.terms.isEmpty {
                Menu {
                    ForEach(account.terms) { term in
                        Button {
                            Task { await store.refreshSchoolTimetable(termId: term.id, campus: campus) }
                        } label: {
                            if term.id == account.timetable?.termId {
                                Label(term.id, systemImage: "checkmark")
                            } else {
                                Text(term.id)
                            }
                        }
                    }
                } label: {
                    HStack {
                        Text("同步学期").foregroundStyle(.primary)
                        Spacer()
                        Text(account.timetable?.termId ?? "选择学期").monospacedDigit()
                        Image(systemName: "chevron.up.chevron.down").font(.caption)
                    }
                    .frame(minHeight: 44)
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("school.term")
            }
            layout {
                Button {
                    Task { await store.refreshSchoolTimetable(termId: account.timetable?.termId, campus: campus) }
                } label: {
                    Label("刷新课表", systemImage: "calendar").frame(maxWidth: .infinity, minHeight: 32)
                }
                .accessibilityIdentifier("school.refreshSchedule")
                Button {
                    Task { await store.refreshSchoolGrades() }
                } label: {
                    Label("刷新成绩", systemImage: "chart.bar").frame(maxWidth: .infinity, minHeight: 32)
                }
                .accessibilityIdentifier("school.refreshGrades")
            }
            .buttonStyle(.bordered)
            if let grades = account.grades, let date = account.gradeSync {
                Text("成绩 \(grades.entries.count) 条 · \(timestamp(date))\n可在绩点试算中查看，仅保留在内存中。")
                    .accessibilityIdentifier("school.gradeStatus")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Text("同步成绩后可在绩点试算中查看，关闭应用后需重新获取。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .disabled(account.busy)
    }
}
