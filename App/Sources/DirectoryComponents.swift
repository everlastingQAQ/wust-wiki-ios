import SwiftUI
import WikiContract

/// Pages that open in the browser, because iOS has no page of its own for them yet.
enum WebPage {
    static let hint = "在浏览器中打开"
    static let average = wiki("/study/course-grade-stats")
    /// Lands on 沁湖一舍寝室查询 inside the article.
    static let dorm = wiki("/campus/accommodation#%E6%B2%81%E6%B9%96%E4%B8%80%E8%88%8D%E5%AF%9D%E5%AE%A4%E6%9F%A5%E8%AF%A2")
    static let library = URL(string: "https://libsys.wust.edu.cn/space/reader/readerHome")!
    /// The school publishes no address for the shuttle itself, only this portal.
    static let shuttle = URL(string: "https://portal.wust.edu.cn/")!
    static let secondClass = URL(string: "https://xg.wust.edu.cn/xsfw/sys/dektapp/*default/index.do")!

    /// `path` is a route of the Wiki and already percent-encoded.
    static func wiki(_ path: String) -> URL { URL(string: "https://wiki.wustacm.com" + path)! }
}

extension View {
    /// Directories share one title size, so opening a page never makes the title jump.
    func directorySearch(_ query: Binding<String>, prompt: String) -> some View {
        searchable(text: query, placement: .navigationBarDrawer(displayMode: .always), prompt: Text(prompt))
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .navigationBarTitleDisplayMode(.inline)
    }
}

/// A row of a system list. Cards use `EntryRow`.
struct DirectoryRow: View {
    let title: String
    var subtitle = ""
    var icon: EntryIcon?
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HStack(spacing: Metrics.badgeGap) {
            if let icon { IconBadge(symbol: icon.symbol, hue: icon.hue) }
            VStack(alignment: .leading, spacing: 1) {
                // Fixed colours stay neutral inside buttons and links, where `.primary` follows the tint.
                Text(title).font(.headline).foregroundStyle(Palette.ink)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.subheadline).foregroundStyle(Palette.ink2)
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
        .opacity(isEnabled ? 1 : 0.5)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// A short class or state, such as a contest's level.
struct DirectoryBadge: View {
    let title: String
    var ink = Palette.tint

    var body: some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(ink)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Palette.fill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

/// Native Link always identifies the destination before leaving the app.
struct WebsiteLink: View {
    let title: String
    let address: String
    var detail = ""

    var body: some View {
        if let url = ContractValidator.safeHTTPSURL(address), let host = url.host {
            Link(destination: url) {
                HStack(spacing: Metrics.badgeGap) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).font(.headline).foregroundStyle(Palette.ink)
                        if !detail.isEmpty {
                            Text(detail).font(.subheadline).foregroundStyle(Palette.ink2)
                        }
                        Text(host).font(.footnote).foregroundStyle(Palette.ink2)
                    }
                    // Links centre wrapped text. Every line must share the title's left edge.
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    RowArrow(kind: .web)
                }
                .padding(.vertical, 2)
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
            }
            .accessibilityHint(WebPage.hint)
        }
    }
}

struct DirectoryField: View {
    let label: String
    let text: String
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .subheadline) private var labelWidth: CGFloat = 80

    var body: some View {
        if !text.isEmpty {
            Group {
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 4) {
                        name
                        value
                    }
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        name.frame(width: labelWidth, alignment: .leading)
                        value
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
        }
    }

    private var name: some View { Text(label).font(.subheadline).foregroundStyle(Palette.ink2) }
    private var value: some View { Text(text).frame(maxWidth: .infinity, alignment: .leading) }
}

struct CatalogUnavailableView: View {
    var body: some View {
        ContentUnavailableView("校园资料加载失败", systemImage: "books.vertical",
                               description: Text("请检查安装包是否完整。"))
    }
}

func fileSize(_ bytes: Int64) -> String {
    let formatter = ByteCountFormatter()
    formatter.allowedUnits = [.useKB, .useMB]
    formatter.allowsNonnumericFormatting = false
    formatter.countStyle = .file
    return formatter.string(fromByteCount: bytes)
}
