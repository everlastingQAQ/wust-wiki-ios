# SchoolSession

## 接入

Swift 6，iOS 17、macOS 14 和 Linux。生产代码只依赖 Foundation、Linux 的 FoundationNetworking 以及本仓库的 WikiContract、WikiCore。当前支持武科大本科教务系统。每次登录都生成新的随机作用域和递增代次。同一作用域中，相同学期与资源的并发请求共享一次读取。退出时先取消请求、作废作用域并清除本机会话，再尽力通知学校退出。

`SchoolAuthClient` 注入单次 HTTP 请求、人工验证、通行密钥和登录表单加密。统一认证表单的执行参数、隐藏字段、盐值和目标必须匹配。iOS 端通过 CommonCrypto 完成学校所需的 AES-CBC 表单加密。缺少加密器时走可见的网页登录。学校返回的会话必须通过教务端校验。填写学号时，在内存中比对教务端返回的学号，防止人工验证切换账号。只将作用域、白名单内的会话标识与学校路由 Cookie 写入 `CredentialStore`，不保存账号、密码、浏览器偏好或成绩。教务端须有适用于教务页面的 `bzb_jsxsd`、`bzb_njw`、`JSESSIONID` 或 `SESSION`，还须通过学校端校验。教务端 `SERVERID` 与统一认证端 `route` 仅用于路由，不能单独证明已登录。

```swift
public protocol VerificationChallengeHandler: Sendable {
    func handle(_ challenge: LoginChallenge, at url: URL, cookies: [SchoolCookie]) async throws -> LoginChallengeResponse
}

public protocol PasskeyAssertionProvider: Sendable {
    func assertion(for loginURL: URL) async throws -> PasskeyAssertion
}
```

在 `WUSTWikiApp.init()` 创建 `AppStore` 时传入自定义实现即可。调试构建保留原有的 `isUITest` 参数，避免预览连接网络。省略参数时使用应用内的可见验证页和系统设备验证。

```swift
store = AppStore(now: Date(), verification: MyVisibleHandler(), passkeys: MyPasskeyProvider())
```

处理器须向用户展示真实学校页面，让用户手动完成滑块、图片验证码、短信或二次验证。完成后返回 `.completed(cookies: cookies)` 或带学校签发的 `ticket`，取消则返回 `.cancelled`。只在用户主动选择设备验证时调用通行密钥接口。无可用凭证返回 `.unavailable`，让学校网页继续验证可返回 `.interactiveWeb`。仅在学校已接受真实断言后才能返回 `.authenticated(cookies:)`。本机解锁本身不能代表学校验证成功。

浏览器中无效的单个 Cookie 会被跳过。仅当本次登录校验或首次读取确认教务会话失效，且仍有同一次登录的统一认证会话时，才尝试换取一次新票据。换票后重新校验教务会话和已填写的学号，再按需重新读取查询表单。不会重发密码或重复使用票据。恢复本地会话后若教务认证失效，需要重新登录。

`fetchSchedule(termId:campus:on:scope:trace:)` 用一次页面读取、一次校历请求和一次表单提交完成课表同步。学期、模板和周次控件以及防伪字段必须唯一，其余重复的隐藏字段按页面顺序原样提交。返回页必须对应所请求的学期、模板和全部周次。校历只是可选信息，缺失或格式不符时记为警告，会话过期、限流、维护、取消和不受信任的跳转仍会终止同步。返回值说明学期由学校明确标记、仅为推测还是没有标记，由应用决定是否采用。学校不提供所请求的学期时，只返回可选学期，不提交表单。

`SchoolSyncTrace` 记录步骤、原因代码、状态码和各部分的有无，不接受任何文本，可直接写入诊断。

## Integration

The package targets undergraduate WUST CAS and the academic portal. The client accepts one-hop transports, the two protocols above and a CBC encryptor. Supply custom implementations through the `AppStore` initializer in `WUSTWikiApp` as shown. Leave the UI-test flag intact in Debug. The package defaults to requiring human verification and an unavailable passkey provider. The app supplies an ephemeral, visible WKWebView and a device-owner gate. The school handles the actual passkey ceremony.

Complete challenges only through a visible user interaction. Return school-issued cookies or a service ticket, or cancel. Never treat a device unlock as a school assertion. Every successful login is checked against the academic portal. When a student number was supplied, it must match the portal identity before any session is stored. A missing encryptor routes login to the browser.

Invalid browser cookies are skipped individually. During login or its first read, confirmed academic expiry permits one fresh ticket exchange using CAS cookies from that login. The replacement session must pass the academic probe and any required account check before use. A retried query obtains fresh form fields. Passwords and consumed tickets are never replayed. A restored session has no transient account binding, so expiry requires a new visible login.

Each login creates a fresh scope and cookie jar. Pass the captured scope into queries. Duplicate queries share a task, and logout revokes the generation before local deletion and best-effort remote sign-out. Restoration reads only local state. The next explicit refresh checks server expiry. The academic portal must issue a `bzb_jsxsd`, `bzb_njw`, `JSESSIONID` or `SESSION` cookie applicable to academic pages. The protected probe is required even when the cookie is present. Auth-host `SOURCEID_TGC` is a CAS candidate. Academic `SERVERID` and auth `route` retain routing affinity across restore but cannot establish a session. Browser import and persistence use a host- and path-specific allowlist. The browser can visit both `/lyuapServer/` and `/authserver/` on the approved HTTPS auth host. Native renewal accepts the legacy login bridge only for the configured service. Synced timetable and terms have separate protected caches in the app, committed as one generation. Grades stay in memory.

`fetchSchedule(termId:campus:on:scope:trace:)` performs one discovery GET, one calendar request and one POST. Semester, template, week and anti-forgery controls must be unique. Other repeated hidden fields keep their document order. The returned page must echo the requested semester and template and cover all weeks. The calendar is optional, so a missing or malformed label becomes a warning, while expiry, throttling, maintenance, cancellation and untrusted redirects still stop the refresh. The result states whether the portal confirmed the active semester, merely suggested one or named none. A semester that is not offered returns the available choices without submitting. Concurrent readers share one request, and cancelling one reader leaves the others waiting. A cookie rotated by an accepted response is stored even when the page cannot be parsed.

`SchoolSyncTrace` accepts only stages, reason codes, a status code and presence flags, never text.

Run `swift test --package-path Packages/SchoolSession` from the repository root. The fixtures and HTTP transport are synthetic and require no school account or network.
