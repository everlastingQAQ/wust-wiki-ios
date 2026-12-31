import Foundation
import SchoolSession

struct AppSchoolVerification: VerificationChallengeHandler {
    var handoff = [SchoolCookie(name: "JSESSIONID", value: "demo", host: "bkjx.wust.edu.cn")]

    func handle(_ challenge: LoginChallenge, at url: URL, cookies: [SchoolCookie]) async throws -> LoginChallengeResponse {
        .completed(cookies: handoff)
    }
}

struct FailingCredentialCleanup: CredentialStore {
    let memory = InMemoryCredentialStore()
    func load(for scope: SchoolAccountScope) -> Data? { memory.load(for: scope) }
    func save(_ session: Data, for scope: SchoolAccountScope) { memory.save(session, for: scope) }
    func clear(for scope: SchoolAccountScope) throws { throw SchoolSyncError.storageFailure }
}

actor AppSchoolTransport: HTTPTransport {
    private var expired = false
    private var broken = false
    private var empty = false
    private var shouldPause = false
    private var received: CheckedContinuation<Void, Never>?
    private var paused: CheckedContinuation<Void, Never>?
    func breakSchedule() { broken = true }
    func expire() { expired = true }
    func emptySchedule() { empty = true }
    func holdSchedule() { shouldPause = true }
    func waitForSchedule() async {
        if paused == nil { await withCheckedContinuation { received = $0 } }
    }
    func resumeSchedule() {
        paused?.resume()
        paused = nil
    }

    func send(_ request: SchoolHTTPRequest) async throws -> SchoolHTTPResponse {
        if expired { return SchoolHTTPResponse(status: 401) }
        let text: String
        switch request.url.lastPathComponent {
        case "blankPage.jsp": text = ""
        case "xskb_list.do" where request.method == "GET":
            text = """
            <form id="Form1" method="post"><select name="xnxq01id"><option value="2026-2027-1" selected>秋</option></select>
            <input type="hidden" name="kbjcmsid" value="demo"><input type="hidden" name="zc" value=""></form>
            """
        case "main_index_loadkb.jsp": text = "<li id='li_showWeek'>第 2 周 / 20 周</li>"
        case "xskb_list.do":
            if shouldPause {
                shouldPause = false
                received?.resume()
                received = nil
                await withCheckedContinuation { paused = $0 }
            }
            if broken {
                text = "<table>"
            } else {
                let row = empty ? "" : #"{"day":1,"name":"合成教务课程","weeks":"1-8","sections":"2-3"}"#
                text = """
                {"provider":"wust-local","schoolYear":"2026-2027","semester":1,"lessons":[\(row)]}
                """
            }
        case "cjcx_query":
            text = """
            <form id="kscjQueryForm" method="post" action="/jsxsd/kscj/cjcx_list">
            <select name="kksj"><option value="">全部</option></select>
            <select name="kcxz"><option value="">全部</option></select><input name="kcmc">
            <select name="xsfs"><option value="all">全部</option></select>
            <input type="checkbox" name="sfxsbcxq" value="1"></form>
            """
        case "cjcx_list":
            text = """
            {"courses":[{"term":"2026-2027-1","name":"合成成绩","code":"DEMO","score":"合格","credit":"0","point":""}]}
            """
        default: throw SchoolSyncError.unsupportedPortalResponse
        }
        return SchoolHTTPResponse(body: Data(text.utf8))
    }
}
