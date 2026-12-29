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
    }

    private(set) var prompt: Prompt?
    @ObservationIgnored private var pending: CheckedContinuation<LoginChallengeResponse, Never>?

    func handle(_ challenge: LoginChallenge, at url: URL,
                cookies: [SchoolCookie]) async throws -> LoginChallengeResponse {
        guard pending == nil, SchoolAuthClient.allowsVerificationNavigation(to: url) else {
            throw SchoolSyncError.challengeRequired
        }
        let next = Prompt(challenge: challenge, url: url, cookies: cookies)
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
                    Text(browser.failed ? "学校页面未能打开。请取消后重试。" : instruction + "进入教务系统后，轻点“完成”。")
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
                            let cookies = await browser.sessionCookies()
                            handler.resolve(prompt.id, with: .completed(cookies: cookies))
                        }
                    }
                    .disabled(!browser.canConfirm || completing)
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

@MainActor
private final class VerificationBrowser: NSObject, ObservableObject, WKNavigationDelegate {
    let webView: WKWebView
    @Published private(set) var host: String?
    @Published private(set) var canConfirm = false
    @Published private(set) var failed = false

    override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = WKWebsiteDataStore.nonPersistent()
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.navigationDelegate = self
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
        webView.load(URLRequest(url: prompt.url, cachePolicy: .reloadIgnoringLocalCacheData))
    }

    func sessionCookies() async -> [SchoolCookie] {
        guard canConfirm, webView.url?.host == "bkjx.wust.edu.cn" else { return [] }
        return await withCheckedContinuation { continuation in
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { items in
                let cookies: [SchoolCookie] = items.compactMap { item in
                    let host = item.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
                    guard ["auth.wust.edu.cn", "bkjx.wust.edu.cn"].contains(host) else { return nil }
                    return SchoolCookie(name: item.name, value: item.value, host: host,
                                        path: item.path, expires: item.expiresDate)
                }
                continuation.resume(returning: cookies)
            }
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url, SchoolAuthClient.allowsVerificationNavigation(to: url) else {
            if navigationAction.targetFrame?.isMainFrame == true { failed = true }
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        canConfirm = false
        failed = false
        host = webView.url?.host
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        host = webView.url?.host
        canConfirm = host == "bkjx.wust.edu.cn"
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        failed = true
        canConfirm = false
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
