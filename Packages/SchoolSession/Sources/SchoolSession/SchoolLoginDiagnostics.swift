import WikiContract

/// One attempt, including its browser handoff and any bounded ticket exchange.
/// The actor only receives enum cases and two flags. It never stores the jar.
public actor SchoolLoginDiagnostics {
    private var reasons: [DiagnosticsEntry.SchoolLogin.Reason] = []
    private var names = Set<SchoolCookieName>()
    private var academic = false
    private var auth = false

    public init() {}

    private func append(_ reason: DiagnosticsEntry.SchoolLogin.Reason?, names: Set<SchoolCookieName>,
                        academic: Bool, auth: Bool) {
        if let reason, !reasons.contains(reason) { reasons.append(reason) }
        self.names.formUnion(names)
        self.academic = self.academic || academic
        self.auth = self.auth || auth
    }

    nonisolated func record(_ reason: DiagnosticsEntry.SchoolLogin.Reason? = nil, in jar: SchoolCookieJar) async {
        let cookies = jar.cookies.filter { $0.retainedName != nil }
        await append(reason, names: Set(cookies.compactMap(\.retainedName)),
                     academic: cookies.contains { $0.host == SchoolEndpoints.academicHost },
                     auth: cookies.contains { $0.host == SchoolEndpoints.authHost })
    }

    /// An incomplete tap leaves WebKit visible. Keep this evidence even when
    /// the person subsequently cancels or retries in the same sheet.
    public nonisolated func incompleteHandoff(_ cookies: [SchoolCookie]) async {
        let jar = (try? SchoolCookieJar.browserSnapshot(cookies)) ?? SchoolCookieJar()
        guard !jar.hasLoginCandidate else { return }
        await record(.noAcademicCookie, in: jar)
    }

    public func summary(failure: SchoolSyncError? = nil) -> DiagnosticsEntry.SchoolLogin {
        var steps = reasons
        if let failure {
            let reason: DiagnosticsEntry.SchoolLogin.Reason = switch failure {
            case .invalidCredentials: .credentialsRejected
            case .challengeRequired: .challengeRequired
            case .cancelled, .challengeCancelled: .cancelled
            case .sessionExpired: .expired
            case .serviceUnavailable: .unavailable
            case .rateLimited: .rateLimited
            case .networkFailure: .networkFailure
            case .parseFailure, .unsupportedPortalResponse: .unsupportedResponse
            case .storageFailure: .storageFailure
            }
            steps.append(reason)
        }
        return DiagnosticsEntry.SchoolLogin(reasons: steps, hostCount: (academic ? 1 : 0) + (auth ? 1 : 0),
                                            cookieNames: names)
    }
}
