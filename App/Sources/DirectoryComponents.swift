import SwiftUI
import WikiContract

extension View {
    func directorySearch(_ query: Binding<String>, prompt: String) -> some View {
        searchable(text: query, placement: .navigationBarDrawer(displayMode: .always), prompt: Text(prompt))
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
    }
}

struct DirectoryRow: View {
    let title: String
    var subtitle = ""
    var symbol: String?
    var tint: Color = .accentColor
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(alignment: typeSize.isAccessibilitySize ? .top : .center, spacing: 12) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.body.weight(.medium))
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    .foregroundStyle(tint)
                    .frame(width: 38, height: 38)
                    .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.body.weight(.medium)).foregroundStyle(.primary)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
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
            .padding(.vertical, 4)
            .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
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
                HStack(spacing: 12) {
                    DirectoryRow(title: title, subtitle: detail.isEmpty ? host : "\(detail)\n\(host)")
                    Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold))
                        .accessibilityHidden(true)
                }
            }
            .accessibilityHint("在浏览器打开")
        }
    }
}

struct DirectoryField: View {
    let label: String
    let text: String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if !text.isEmpty {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
            layout {
                Text(label).font(.subheadline).foregroundStyle(.secondary)
                    .frame(width: typeSize.isAccessibilitySize ? nil : 90, alignment: .leading)
                Text(text).frame(maxWidth: .infinity, alignment: .leading)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
        }
    }
}

func fileSize(_ bytes: Int64) -> String {
    let formatter = ByteCountFormatter()
    formatter.allowedUnits = [.useKB, .useMB]
    formatter.allowsNonnumericFormatting = false
    formatter.countStyle = .file
    return formatter.string(fromByteCount: bytes)
}
