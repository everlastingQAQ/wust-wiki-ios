import SchoolSession
import SwiftUI

struct SchoolLoginSheet: View {
    let store: AppStore
    let campus: Campus
    /// Called with the account this login produced, before the sheet closes.
    var completed: @MainActor (SchoolAccountScope) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss
    @State private var username = ""
    @State private var password = ""
    @State private var submitted = false
    @State private var login: Task<Void, Never>?
    /// Waits for the answer to the question about the saved timetable.
    @State private var waiting: Method?
    @State private var closing = false

    private enum Method { case password, web, passkey }

    var body: some View {
        NavigationStack {
            Form {
                if store.school.restorePending || store.school.hasSavedCourses { saved }
                Section {
                    HStack(spacing: Metrics.badgeGap) {
                        IconBadge(symbol: "building.columns.fill")
                        VStack(alignment: .leading, spacing: 2) {
                            Text("本科生教务系统").font(.body.weight(.medium))
                            Text("auth.wust.edu.cn · bkjx.wust.edu.cn")
                                .font(.footnote)
                                .foregroundStyle(Palette.ink2)
                        }
                    }
                    .padding(.vertical, 2)
                    .accessibilityElement(children: .combine)
                } footer: {
                    Text("设备直接连接学校统一身份认证和教务系统。登录后同步校历与课表，成绩在你查询或刷新时获取。")
                }
                Section {
                    TextField("学号", text: $username)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .privacySensitive()
                        .accessibilityIdentifier("school.username")
                    SecureField("统一身份认证密码", text: $password)
                        .textContentType(.password)
                        .privacySensitive()
                        .accessibilityIdentifier("school.password")
                    Button { submit(.password) } label: {
                        Text("登录并同步课表").wideButtonLabel()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Palette.tintFill)
                    .disabled(username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty)
                    .accessibilityIdentifier("school.submit")
                    // Next to the buttons that start a login, so small screens show it without scrolling.
                    if store.school.busy {
                        ProgressView("正在连接学校").frame(maxWidth: .infinity)
                    } else if submitted, store.school.state == .signedOut, let message = store.school.failureMessage {
                        Notice(message).accessibilityIdentifier("school.loginFailure")
                    }
                } footer: {
                    Text("应用不保存账号和密码，只将学校会话保存到本机钥匙串。如需额外验证，请在弹出的学校页面手动完成登录。")
                }
                Section {
                    Button { submit(.web) } label: { Label("使用学校网页登录", systemImage: "globe") }
                        .accessibilityIdentifier("school.web")
                    Button { submit(.passkey) } label: {
                        Label("验证设备身份后前往学校登录", systemImage: "person.badge.key")
                    }
                } footer: {
                    Text("如果学校网页提供通行密钥，请按系统提示操作。设备验证仅用于打开登录页，学校仍需验证你的身份。")
                }
            }
            .disabled(working)
            .navigationTitle("武科大教务同步")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", action: cancel).disabled(closing)
                }
            }
            .confirmationDialog("清除已同步的课表并重新登录？", isPresented: Binding(
                get: { waiting != nil }, set: { if !$0 { waiting = nil } }
            ), titleVisibility: .visible, presenting: waiting) { method in
                Button("清除并登录", role: .destructive) { start(method) }
                Button("取消", role: .cancel) {}
            } message: { _ in
                Text("登录会先移除本机上次同步的教务课表和校历。如果登录或同步失败，将无法恢复。手动课程、导入课表和手动成绩都会保留。")
            }
        }
        .interactiveDismissDisabled(working)
        .sheet(item: Binding(
            get: { store.school.presenter.prompt },
            set: { if $0 == nil { store.school.presenter.cancel() } }
        )) { prompt in
            InteractiveChallengeSheet(handler: store.school.presenter, prompt: prompt)
        }
        .schoolPrivacyShield()
    }

    private var working: Bool { store.school.busy || login != nil }

    @ViewBuilder private var saved: some View {
        Section {
            if store.school.restorePending {
                Notice("本机的教务数据暂时无法读取。解锁设备后可先重试，也许无需重新登录。", symbol: "lock.fill")
                Button("重试读取") { Task { await retry() } }
                    .accessibilityIdentifier("school.retryRestore")
            }
            if let term = store.school.timetable?.termId, store.school.hasSavedCourses {
                Notice("重新登录会清除本机已同步的 \(termTitle(term))课表。")
                    .accessibilityIdentifier("school.loginWarning")
            }
        }
    }

    /// A session that opens again makes the login unnecessary.
    private func retry() async {
        await store.retryStorage()
        guard let scope = store.school.scope else { return }
        completed(scope)
        dismiss()
    }

    private func submit(_ method: Method) {
        guard !working else { return }
        if store.school.hasSavedCourses { waiting = method } else { start(method) }
    }

    /// One login at a time. Its task belongs to this sheet until the school accepts it.
    private func start(_ method: Method) {
        guard !working else { return }
        submitted = true
        let account = method == .password ? username : nil
        let secret = method == .password ? password : nil
        password = ""
        if method != .password { username = "" }
        login = Task {
            let accepted = await store.loginSchool(username: account, password: secret, preferPasskey: method == .passkey)
            login = nil
            guard accepted, !closing, let scope = store.school.scope else { return }
            username = ""
            completed(scope)
            dismiss()
            await store.refreshSchoolTimetable(campus: campus)
        }
    }

    /// Stops the login wherever it is, also while the previous account is still being removed.
    private func cancel() {
        username = ""
        password = ""
        guard let login else {
            dismiss()
            return
        }
        closing = true
        login.cancel()
        Task {
            if store.school.state == .authenticating { await store.logoutSchool() }
            await login.value
            dismiss()
        }
    }
}
