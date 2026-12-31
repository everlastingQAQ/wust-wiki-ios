import SchoolSession
import Observation
import SwiftUI
import WebKit

@MainActor
@Observable
final class InteractiveChallengeHandler: VerificationChallengeHandler {
    struct Prompt: Identifiable {
        let id = UUID()
        let challenge: LoginChallenge
        let url: URL
        let cookies: [SchoolCookie]
        let diagnostics: SchoolLoginDiagnostics?
    }

    private(set) var prompt: Prompt?
    @ObservationIgnored var diagnostics: SchoolLoginDiagnostics?
    @ObservationIgnored private var pending: CheckedContinuation<LoginChallengeResponse, Never>?

    func handle(_ challenge: LoginChallenge, at url: URL,
                cookies: [SchoolCookie]) async throws -> LoginChallengeResponse {
        guard pending == nil, SchoolAuthClient.allowsVerificationNavigation(to: url) else {
            throw SchoolSyncError.challengeRequired
        }
        let next = Prompt(challenge: challenge, url: url, cookies: cookies, diagnostics: diagnostics)
        let id = next.id
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(returning: .cancelled)
                    return
                }
                pending = continuation
                prompt = next
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.resolve(id, with: .cancelled) }
        }
    }

    func resolve(_ id: UUID, with response: LoginChallengeResponse) {
        guard prompt?.id == id, let continuation = pending else { return }
        prompt = nil
        pending = nil
        continuation.resume(returning: response)
    }

    func cancel() {
        if let prompt { resolve(prompt.id, with: .cancelled) }
    }
}

struct InteractiveChallengeSheet: View {
    let handler: InteractiveChallengeHandler
    let prompt: InteractiveChallengeHandler.Prompt
    @StateObject private var browser = VerificationBrowser()
    @State private var completing = false

    private var instruction: String {
        switch prompt.challenge {
        case .slider: "请在学校页面手动完成滑块验证并登录。"
        case .imageCaptcha: "请在学校页面输入图形验证码并登录。"
        case .smsOrSecondFactor: "请在学校页面完成短信或二次验证。"
        case .interactiveWeb: "请在学校页面完成统一身份认证。"
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    Label(browser.host ?? "auth.wust.edu.cn", systemImage: "lock.fill").font(.subheadline.bold())
                    Text(browser.page.hint ?? (instruction + "进入教务系统后，轻点“完成”。"))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
                Divider()
                SchoolBrowserView(webView: browser.webView)
            }
            .navigationTitle("学校验证")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { handler.resolve(prompt.id, with: .cancelled) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        completing = true
                        Task {
                            defer { completing = false }
                            guard let cookies = await browser.sessionCookies(diagnostics: prompt.diagnostics) else { return }
                            handler.resolve(prompt.id, with: .completed(cookies: cookies))
                        }
                    }
                    .disabled(!browser.page.canConfirm || completing)
                }
            }
        }
        .task { await browser.start(prompt) }
        .onDisappear {
            browser.webView.stopLoading()
            handler.resolve(prompt.id, with: .cancelled)
        }
        .interactiveDismissDisabled()
        .schoolPrivacyShield()
    }
}

private struct SchoolBrowserView: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ view: WKWebView, context: Context) {}
}

/// A reload can finish at exactly the same URL while WebKit is enumerating cookies.
struct VerificationPage {
    struct Landing: Equatable {
        let id = UUID()
        let url: URL
    }

    private(set) var landing: Landing?
    private(set) var hint: String?
    var canConfirm: Bool { landing != nil }

    mutating func start() {
        landing = nil
        hint = nil
    }

    mutating func finish(at url: URL?) {
        start()
        guard let url else { return }
        if SchoolAuthClient.canFinishVerification(at: url) {
            landing = Landing(url: url)
        } else if url.host == "bkjx.wust.edu.cn" {
            hint = "请完成学校登录并等待跳转。已登录时，可打开教务系统中的课表页面再轻点“完成”。"
        }
    }

    mutating func fail() {
        landing = nil
        hint = "学校页面未能打开。请取消后重试。"
    }

    mutating func confirm(_ expected: Landing, at url: URL?, cookies: [SchoolCookie]) -> [SchoolCookie]? {
        guard landing == expected else { return nil }
        guard url == expected.url else {
            start()
            return nil
        }
        guard let valid = SchoolAuthClient.verificationCookies(cookies) else {
            hint = "尚未收到学校登录会话。请在本页完成登录，等教务系统加载后再轻点“完成”。"
            return nil
        }
        start()
        return valid
    }
}

@MainActor
final class VerificationBrowser: NSObject, ObservableObject, WKNavigationDelegate {
    let webView: WKWebView
    @Published private(set) var host: String?
    @Published private(set) var page = VerificationPage()
    private var activeNavigation: WKNavigation?

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = WKWebsiteDataStore.nonPersistent()
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.navigationDelegate = self
        webView.customUserAgent = SchoolHTTPIdentity.userAgent
        webView.allowsLinkPreview = false
    }

    func start(_ prompt: InteractiveChallengeHandler.Prompt) async {
        let storage = webView.configuration.websiteDataStore.httpCookieStore
        for cookie in prompt.cookies where cookie.host == prompt.url.host {
            var properties: [HTTPCookiePropertyKey: Any] = [
                .name: cookie.name, .value: cookie.value, .domain: cookie.host,
                .path: cookie.path, .secure: "TRUE", HTTPCookiePropertyKey(rawValue: "HttpOnly"): "TRUE"
            ]
            if let expiry = cookie.expires { properties[.expires] = expiry }
            if let value = HTTPCookie(properties: properties) { await storage.setCookie(value) }
        }
        guard !Task.isCancelled else { return }
        webView.load(Self.loginRequest(prompt.url))
    }

    static func loginRequest(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue(SchoolHTTPIdentity.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(SchoolHTTPIdentity.acceptLanguage, forHTTPHeaderField: "Accept-Language")
        return request
    }

    func sessionCookies(diagnostics: SchoolLoginDiagnostics?) async -> [SchoolCookie]? {
        guard let landing = page.landing else { return nil }
        guard landing.url == webView.url else {
            page.start()
            return nil
        }
        let cookies = await cookieSnapshot()
        guard !Task.isCancelled else { return nil }
        let confirmed = page.confirm(landing, at: webView.url, cookies: cookies)
        if confirmed == nil, page.landing == landing { await diagnostics?.incompleteHandoff(cookies) }
        return confirmed
    }

    func cookieSnapshot() async -> [SchoolCookie] {
        await withCheckedContinuation { continuation in
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { items in
                let cookies = items.map { item in
                    let host = item.domain.hasPrefix(".") ? String(item.domain.dropFirst()) : item.domain
                    return SchoolCookie(name: item.name, value: item.value, host: host,
                                        path: item.path, expires: item.expiresDate)
                }
                continuation.resume(returning: cookies)
            }
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url, SchoolAuthClient.allowsVerificationNavigation(to: url) else {
            if navigationAction.targetFrame?.isMainFrame == true { navigationFailed() }
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        guard navigationResponse.isForMainFrame else { return .allow }
        guard let response = navigationResponse.response as? HTTPURLResponse, response.statusCode == 200,
              let url = response.url, SchoolAuthClient.allowsVerificationNavigation(to: url) else {
            navigationFailed()
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        activeNavigation = navigation
        page.start()
        host = webView.url?.host
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let navigation, navigation === activeNavigation else { return }
        activeNavigation = nil
        host = webView.url?.host
        page.finish(at: webView.url)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        if activeNavigation == nil || navigation === activeNavigation { navigationFailed() }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        if activeNavigation == nil || navigation === activeNavigation { navigationFailed() }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        navigationFailed()
    }

    private func navigationFailed() {
        activeNavigation = nil
        page.fail()
    }
}

private struct SchoolPrivacyShield: ViewModifier {
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content
            .accessibilityHidden(phase != .active)
            .overlay {
                if phase != .active {
                    ZStack {
                        Color(uiColor: .systemBackground)
                        Rectangle().fill(.regularMaterial)
                        Label("武科大 Wiki", systemImage: "lock.fill")
                            .font(.headline).foregroundStyle(.secondary)
                    }
                    .ignoresSafeArea()
                }
            }
    }
}

extension View {
    func schoolPrivacyShield() -> some View { modifier(SchoolPrivacyShield()) }
}
