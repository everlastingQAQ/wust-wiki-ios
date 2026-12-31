import SwiftUI
import WikiContract

extension View {
    /// Directories share one title size, so opening a page never makes the title jump.
    func directorySearch(_ query: Binding<String>, prompt: String) -> some View {
        searchable(text: query, placement: .navigationBarDrawer(displayMode: .always), prompt: Text(prompt))
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .navigationBarTitleDisplayMode(.inline)
    }
}

struct DirectoryRow: View {
    let title: String
    var subtitle = ""
    var symbol: String?
    var tint: Color = .accentColor
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HStack(spacing: Metrics.badgeGap) {
            if let symbol { IconBadge(symbol: symbol, tint: tint) }
            VStack(alignment: .leading, spacing: 2) {
                // Named colours stay neutral inside buttons and links, where `.primary` follows the tint.
                Text(title).font(.body.weight(.medium)).foregroundStyle(Color.primary)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.subheadline).foregroundStyle(Color.secondary)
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

struct DirectoryBadge: View {
    let title: String
    var tint: Color = .accentColor

    var body: some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Wash(tint: tint), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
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
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.body.weight(.medium)).foregroundStyle(Color.primary)
                        if !detail.isEmpty {
                            Text(detail).font(.subheadline).foregroundStyle(Color.secondary)
                        }
                        Text(host).font(.footnote).foregroundStyle(Color.secondary)
                    }
                    // Links centre wrapped text. Every line must share the title's left edge.
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    RowChevron(symbol: "arrow.up.right")
                }
                .padding(.vertical, 2)
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
            }
            .accessibilityHint("在浏览器打开")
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
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
            layout {
                Text(label).font(.subheadline).foregroundStyle(Color.secondary)
                    .frame(width: typeSize.isAccessibilitySize ? nil : labelWidth, alignment: .leading)
                Text(text).frame(maxWidth: .infinity, alignment: .leading)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
        }
    }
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
