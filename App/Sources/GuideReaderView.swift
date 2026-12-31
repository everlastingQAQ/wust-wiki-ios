import SwiftUI
import WikiContract
import WikiCore

struct GuideReaderView: View {
    let guide: GuideDocument
    @Environment(\.pageMargin) private var margin

    private var sections: [Int] {
        guide.blocks.indices.filter { guide.blocks[$0].kind == .heading && guide.blocks[$0].level == 2 }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(guide.description).font(.headline).foregroundStyle(Palette.ink)
                        Notice(guide.updated.map { "可离线 · 更新于 \($0)" } ?? "可离线",
                               symbol: "checkmark.circle.fill", tint: Palette.tint, font: .footnote)
                            .accessibilityIdentifier("guide.offline")
                    }
                    Divider()
                    ForEach(guide.blocks.indices, id: \.self) { index in
                        GuideBlockView(block: guide.blocks[index]).id(index)
                    }
                    Divider()
                    WebsiteLink(title: "查看原文 · \(guide.sourceTitle)", address: guide.sourceURL)
                    Text("学生整理，办理要求请以学校最新通知为准。")
                        .font(.footnote).foregroundStyle(Palette.ink2)
                }
                .padding(.horizontal, margin)
                .padding(.vertical, 16)
            }
            .background(Palette.paper)
            .navigationTitle(guide.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !sections.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            ForEach(sections, id: \.self) { index in
                                Button(guide.blocks[index].text ?? "") { proxy.scrollTo(index, anchor: .top) }
                            }
                        } label: {
                            Label("本文目录", systemImage: "list.bullet")
                        }
                    }
                }
            }
        }
    }
}

private struct GuideBlockView: View {
    let block: GuideBlock

    private var headingFont: Font {
        switch block.level ?? 2 {
        case 1, 2: .title2.bold()
        case 3: .title3.bold()
        default: .headline
        }
    }

    var body: some View {
        switch block.kind {
        case .heading:
            Text(block.text ?? "")
                .font(headingFont).padding(.top, 6)
                .accessibilityAddTraits(.isHeader)
        case .paragraph:
            Text(block.text ?? "").lineSpacing(5).textSelection(.enabled)
        case .bulletList:
            let items = block.items ?? []
            VStack(alignment: .leading, spacing: 10) {
                ForEach(items.indices, id: \.self) { index in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(block.ordered == true ? "\(index + 1)." : "•")
                            .fontWeight(.semibold).foregroundStyle(Palette.ink2)
                        Text(items[index]).lineSpacing(4).textSelection(.enabled)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        case .callout:
            let warning = block.tone == "warning"
            let tint = warning ? Palette.warn : Palette.tint
            VStack(alignment: .leading, spacing: 8) {
                Notice(block.title ?? (warning ? "注意" : "提示"),
                       symbol: warning ? "exclamationmark.triangle.fill" : "info.circle.fill",
                       tint: tint, font: .headline)
                Text(block.text ?? "").lineSpacing(4).textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Palette.inset, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        case .table:
            GuideTable(columns: block.columns ?? [], rows: block.rows ?? [])
        case .linkCard, .webFallback:
            if let url = block.url, let title = block.title {
                WebsiteLink(title: block.kind == .webFallback ? "网页版 · \(title)" : title,
                            address: url, detail: block.text ?? "")
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Palette.inset, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
    }
}

private struct GuideTable: View {
    let columns: [String]
    let rows: [[String]]
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if typeSize.isAccessibilitySize || columns.count > 3 {
                ForEach(rows.indices, id: \.self) { i in
                    if i > 0 { Divider() }
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(columns.indices, id: \.self) { j in
                            if rows[i].indices.contains(j) {
                                DirectoryField(label: columns[j], text: rows[i][j])
                            }
                        }
                    }
                    .padding(16)
                }
            } else {
                tableRow(columns).fontWeight(.semibold)
                    .background(Palette.fill)
                ForEach(rows.indices, id: \.self) { i in
                    Divider()
                    tableRow(rows[i])
                }
            }
        }
        .font(.subheadline)
        .fixedSize(horizontal: false, vertical: true)
        .background(Palette.inset)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .textSelection(.enabled)
    }

    private func tableRow(_ cells: [String]) -> some View {
        HStack(alignment: .top, spacing: 10) {
            ForEach(cells.indices, id: \.self) { i in
                Text(cells[i]).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }
}
