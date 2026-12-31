import SchoolSession
import SwiftUI

struct SchoolLoginSheet: View {
    let store: AppStore
    let campus: Campus
    @Environment(\.dismiss) private var dismiss
    @State private var username = ""
    @State private var password = ""
    @State private var submitted = false

    var body: some View {
        NavigationStack {
            Form {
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
                    Button { submit(web: false) } label: {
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
                    Button { submit(web: true) } label: { Label("使用学校网页登录", systemImage: "globe") }
                        .accessibilityIdentifier("school.web")
                    Button { submit(web: true, preferPasskey: true) } label: {
                        Label("验证设备身份后前往学校登录", systemImage: "person.badge.key")
                    }
                } footer: {
                    Text("如果学校网页提供通行密钥，请按系统提示操作。设备验证仅用于打开登录页，学校仍需验证你的身份。")
                }
            }
            .disabled(store.school.busy)
            .navigationTitle("武科大教务同步")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        username = ""
                        password = ""
                        if store.school.state == .authenticating {
                            Task { await store.logoutSchool() }
                        }
                        dismiss()
                    }
                }
            }
        }
        .interactiveDismissDisabled(store.school.busy)
        .sheet(item: Binding(
            get: { store.school.presenter.prompt },
            set: { if $0 == nil { store.school.presenter.cancel() } }
        )) { prompt in
            InteractiveChallengeSheet(handler: store.school.presenter, prompt: prompt)
        }
        .schoolPrivacyShield()
    }

    private func submit(web: Bool, preferPasskey: Bool = false) {
        guard !store.school.busy else { return }
        submitted = true
        let account = web ? nil : username
        let secret = web ? nil : password
        password = ""
        if web { username = "" }
        Task {
            if await store.loginSchool(username: account, password: secret, preferPasskey: preferPasskey) {
                username = ""
                dismiss()
                await store.refreshSchoolTimetable(campus: campus)
            }
        }
    }
}
