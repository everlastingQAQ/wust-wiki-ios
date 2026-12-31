import SwiftUI

/// Shared sizes. Custom cards copy the system's inset grouped lists, so the card screens
/// (首页, 课表) line up with the list screens (校园, 个人).
enum Metrics {
    static let badge: CGFloat = 36
    static let badgeGap: CGFloat = 12
    static let target: CGFloat = 44
    static let cardSpacing: CGFloat = 12

    static var cardRadius: CGFloat {
        if #available(iOS 26, *) { return 26 }
        return 10
    }

    /// Lists use a 20-point margin on phones at least 414 points wide and 16 points below that.
    static func margin(for width: CGFloat) -> CGFloat { width >= 414 ? 20 : 16 }
}

private struct PageMarginKey: EnvironmentKey {
    static let defaultValue: CGFloat = 20
}

extension EnvironmentValues {
    /// Distance from the screen edge to a card, and from the card edge to its content.
    var pageMargin: CGFloat {
        get { self[PageMarginKey.self] }
        set { self[PageMarginKey.self] = newValue }
    }
}

/// A tinted fill that stays quiet on white cards and visible on dark ones.
struct Wash: ShapeStyle {
    let tint: Color
    var light = 0.12
    var dark = 0.24

    func resolve(in environment: EnvironmentValues) -> some ShapeStyle {
        tint.opacity(environment.colorScheme == .dark ? dark : light)
    }
}

// MARK: - Dynamic Type

extension View {
    /// For toolbar text, icon captions and grid tiles. Touching and holding shows the item enlarged.
    func chromeText() -> some View {
        dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .accessibilityShowsLargeContentViewer()
    }

    /// For screens made of titles and rows, where unlimited growth would make every line look like a
    /// headline. Each row opens a page or sheet without this limit. Apply it before attaching sheets.
    func browsingText() -> some View {
        dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}

// MARK: - Cards

extension View {
    func card() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
    }

    /// Standard insets for one row of a card. The fill reaches the card's edges.
    func cardRow(vertical: CGFloat = 12, fill: Wash? = nil) -> some View {
        modifier(CardRow(vertical: vertical, fill: fill))
    }
}

private struct CardRow: ViewModifier {
    let vertical: CGFloat
    let fill: Wash?
    @Environment(\.pageMargin) private var margin

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, margin)
            .padding(.vertical, vertical)
            .frame(maxWidth: .infinity, minHeight: Metrics.target, alignment: .leading)
            .background { if let fill { Rectangle().fill(fill) } }
            .contentShape(Rectangle())
    }
}

/// Hairline between two rows of a card. It starts at the content edge, whatever the rows begin with.
struct RowDivider: View {
    @Environment(\.pageMargin) private var margin

    var body: some View { Divider().padding(.leading, margin) }
}

/// The rows of a card, separated by hairlines.
struct CardRows<Data: RandomAccessCollection, Row: View>: View where Data.Element: Identifiable {
    let data: Data
    let row: (Data.Element) -> Row

    init(_ data: Data, @ViewBuilder row: @escaping (Data.Element) -> Row) {
        self.data = data
        self.row = row
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(data) { item in
                if item.id != data.first?.id { RowDivider() }
                row(item)
            }
        }
    }
}

/// The heading above a card, with the position and weight of a system list header.
struct SectionTitle<Accessory: View>: View {
    let text: String
    let accessory: Accessory
    @Environment(\.pageMargin) private var margin

    init(_ text: String, @ViewBuilder accessory: () -> Accessory) {
        self.text = text
        self.accessory = accessory()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(text).font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
            accessory.font(.subheadline)
        }
        .foregroundStyle(Color.secondary)
        .padding(.horizontal, margin)
        .padding(.vertical, 8)
        .frame(minHeight: Metrics.target)
        .contentShape(Rectangle())
    }
}

extension SectionTitle where Accessory == EmptyView {
    init(_ text: String) { self.init(text) { EmptyView() } }
}

// MARK: - Small parts

/// The only icon tile in the app, so titles in every list start at the same position.
struct IconBadge: View {
    let symbol: String
    var tint: Color = .accentColor
    var side = Metrics.badge

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: side * 0.46, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: side, height: side)
            .background(Wash(tint: tint), in: RoundedRectangle(cornerRadius: side * 0.28, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// List reserves a wide column for a Label's icon and tints it. Short notes need neither.
struct NoteLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            configuration.icon
            configuration.title.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// One appearance for warnings: a coloured symbol and readable text aligned with the row above.
struct Notice: View {
    let text: String
    let symbol: String
    let tint: Color
    let font: Font

    init(_ text: String, symbol: String = "exclamationmark.triangle.fill", tint: Color = .orange,
         font: Font = .subheadline) {
        self.text = text
        self.symbol = symbol
        self.tint = tint
        self.font = font
    }

    var body: some View {
        Label {
            Text(text).foregroundStyle(Color.primary)
        } icon: {
            Image(systemName: symbol).foregroundStyle(tint).accessibilityHidden(true)
        }
        .labelStyle(NoteLabelStyle())
        .font(font)
        .multilineTextAlignment(.leading)
        .separatorAtContentEdge()
        .accessibilityElement(children: .combine)
    }
}

struct RowChevron: View {
    var symbol = "chevron.right"

    var body: some View {
        Image(systemName: symbol)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Color(uiColor: .tertiaryLabel))
            .accessibilityHidden(true)
    }
}

extension View {
    /// List starts a separator at the first text it finds. Rows that begin with a badge or symbol
    /// would otherwise move that line sideways from row to row.
    func separatorAtContentEdge() -> some View {
        alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
    }

    /// Full-width button labels, centred by construction and as tall as a system control.
    func wideButtonLabel() -> some View {
        frame(maxWidth: .infinity, minHeight: 32)
    }
}
