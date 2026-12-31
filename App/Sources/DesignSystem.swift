import SwiftUI

// MARK: - Colours

/// Every colour of the app. The asset catalog holds four values for each: light, dark, and both again
/// with Increase Contrast.
enum Palette {
    /// The page behind 首页, 校园, 个人 and every list.
    static let canvas = Color("WikiCanvas")
    /// The page behind 课表 and the article reader.
    static let paper = Color("WikiPaper")
    static let card = Color("WikiCard")
    /// Week chips and notices on `paper`.
    static let inset = Color("WikiInset")

    static let ink = Color("WikiInk")
    static let ink2 = Color("WikiInk2")
    /// Arrows and empty check circles. Too faint for text.
    static let ink3 = Color("WikiInk3")
    static let warn = Color("WikiWarn")
    static let red = Color("WikiRed")

    static let hair = Color("WikiHair")
    static let track = Color("WikiTrack")
    static let fill = Color("WikiFill")
    static let segment = Color("WikiSegment")
    static let thumb = Color("WikiThumb")

    static let tint = Color("WikiTint")
    static let tintFill = Color("WikiTintFill")
    static let onTint = Color("WikiOnTint")
    static let hero = Color("WikiHero")
    static let onHero2 = Color("WikiOnHero2")

    static let column = Color("WikiColumn")
    static let line = Color("WikiLine")
    static let other = Color("WikiOther")
    static let otherInk = Color("WikiOtherInk")

    /// A solid timetable block. The text on it is always white.
    static func course(_ token: String) -> Color { Color("WikiCourse" + suffix(token)) }
    /// The same hue without text on it: the day strip, the clock rim and the bar beside a lesson.
    static func mark(_ token: String) -> Color { Color("WikiMark" + suffix(token)) }

    /// `token` is one of the six names stored with a course.
    private static func suffix(_ token: String) -> String {
        switch token {
        case "indigo": "Indigo"
        case "teal": "Teal"
        case "orange": "Orange"
        case "pink": "Pink"
        case "purple": "Purple"
        default: "Blue"
        }
    }
}

/// The four badge hues, and grey for 关于.
enum Hue: CaseIterable {
    case blue, jade, apricot, violet, gray

    var color: Color {
        switch self {
        case .blue: Color("WikiBadgeBlue")
        case .jade: Color("WikiBadgeJade")
        case .apricot: Color("WikiBadgeApricot")
        case .violet: Color("WikiBadgeViolet")
        case .gray: Color("WikiBadgeGray")
        }
    }
}

// MARK: - Sizes

enum Metrics {
    static let target: CGFloat = 44
    /// Everything inside a card starts and ends this far from its edges.
    static let inset: CGFloat = 20
    /// From a badge to the text beside it.
    static let badgeGap: CGFloat = 14
    /// Between two cards of one group.
    static let cardSpacing: CGFloat = 20
    /// Glyphs carry blank space on their left. Large titles move back by it, so that their first stroke
    /// stands on the same line as the cards below.
    static let largeTitlePull: CGFloat = 1.33
    static let titlePull: CGFloat = 1

    /// Before iOS 26 the system's own lists use smaller corners.
    static var cardRadius: CGFloat {
        if #available(iOS 26, *) { return 26 }
        return 10
    }
    static var tileRadius: CGFloat {
        if #available(iOS 26, *) { return 20 }
        return 10
    }

    /// Lists use a 20-point margin on phones at least 414 points wide and 16 points below that.
    static func margin(for width: CGFloat) -> CGFloat { width >= 414 ? 20 : 16 }
}

private struct PageMarginKey: EnvironmentKey {
    static let defaultValue: CGFloat = 20
}

extension EnvironmentValues {
    /// Distance from the screen edge to titles and cards.
    var pageMargin: CGFloat {
        get { self[PageMarginKey.self] }
        set { self[PageMarginKey.self] = newValue }
    }
}

// MARK: - Dynamic Type

extension View {
    /// For toolbar text and grid tiles. Touching and holding shows the item enlarged.
    func chromeText() -> some View {
        dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .accessibilityShowsLargeContentViewer()
    }

    /// For screens made of titles and rows, where unlimited growth would make every line look like a
    /// headline. Each row opens a page or sheet without this limit. Apply it before attaching sheets.
    func browsingText() -> some View {
        dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    func pageTitle() -> some View {
        font(.largeTitle.bold())
            .foregroundStyle(Palette.ink)
            .padding(.leading, -Metrics.largeTitlePull)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Control layer

/// Glass belongs to controls that float above the page. Content never uses it.
private struct ControlSurface<S: Shape>: ViewModifier {
    let shape: S
    let fallback: Color

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26, *) {
            content.glassEffect(.regular.interactive(), in: shape)
        } else {
            content.background(fallback, in: shape)
        }
        #else
        content.background(fallback, in: shape)
        #endif
    }
}

extension View {
    /// Liquid Glass from iOS 26. Earlier systems get a flat `fallback` of the same shape.
    func controlSurface(_ shape: some Shape, fallback: Color) -> some View {
        modifier(ControlSurface(shape: shape, fallback: fallback))
    }

    /// 首页 and 课表 draw their own header, because a toolbar squeezes a large title.
    @ViewBuilder func navigationBar(_ visibility: Visibility) -> some View {
        if #available(iOS 18, *) {
            toolbarVisibility(visibility, for: .navigationBar)
        } else {
            toolbar(visibility, for: .navigationBar)
        }
    }

    /// The page colour for system lists that fill a whole screen. Sheets keep the system's colour.
    func wikiListCanvas() -> some View {
        listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Palette.canvas)
    }
}

// MARK: - Cards

/// One flat colour. Increase Contrast adds an outline, so that the edge no longer relies on tone alone.
private struct FlatSurface: ViewModifier {
    let fill: Color
    let radius: CGFloat
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(fill)
            .clipShape(shape)
            .overlay {
                if contrast == .increased { shape.strokeBorder(Palette.hair, lineWidth: 1) }
            }
    }
}

extension View {
    func card(_ fill: Color = Palette.card) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .modifier(FlatSurface(fill: fill, radius: Metrics.cardRadius))
    }

    func tile() -> some View { modifier(FlatSurface(fill: Palette.card, radius: Metrics.tileRadius)) }

    /// Standard insets for one row of a card.
    func cardRow(minHeight: CGFloat = 54, vertical: CGFloat = 8) -> some View {
        padding(.horizontal, Metrics.inset)
            .padding(.vertical, vertical)
            .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
            .contentShape(Rectangle())
    }
}

/// Hairline between two rows of a card. It starts under the row's text and ends at the content edge.
struct RowDivider: View {
    var leading = Metrics.inset

    var body: some View {
        Rectangle()
            .fill(Palette.hair)
            .frame(height: 1)
            .padding(.leading, leading)
            .padding(.trailing, Metrics.inset)
            .accessibilityHidden(true)
    }
}

/// The rows of a card, separated by hairlines. A hairline takes no height of its own.
struct CardRows<Data: RandomAccessCollection, Row: View>: View where Data.Element: Identifiable {
    let data: Data
    let separator: CGFloat
    let row: (Data.Element) -> Row

    init(_ data: Data, separator: CGFloat = Metrics.inset, @ViewBuilder row: @escaping (Data.Element) -> Row) {
        self.data = data
        self.separator = separator
        self.row = row
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(data) { item in
                row(item).overlay(alignment: .top) {
                    if item.id != data.first?.id { RowDivider(leading: separator) }
                }
            }
        }
    }
}

/// The heading above a card. It stands on the page margin, in line with the card's edge.
struct SectionTitle: View {
    let text: String
    var top: CGFloat = 28

    init(_ text: String, top: CGFloat = 28) {
        self.text = text
        self.top = top
    }

    var body: some View {
        Text(text)
            .font(.title2.bold())
            .foregroundStyle(Palette.ink)
            .padding(.leading, -Metrics.titlePull)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, top)
            .padding(.bottom, 10)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Badges

/// The three badge sizes of the app, and the larger one on the 绩点计算 card.
enum BadgeSize {
    case row, tile, article, setting, summary

    var side: CGFloat {
        switch self {
        case .row: 40
        case .tile, .article: 34
        case .setting: 30
        case .summary: 56
        }
    }

    var radius: CGFloat {
        switch self {
        case .row: 10.8
        case .tile: 9
        case .article: 9.2
        case .setting: 7.5
        case .summary: 15
        }
    }
}

/// One white symbol on one solid square.
struct IconBadge: View {
    let symbol: String
    var hue = Hue.blue
    var size = BadgeSize.row

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size.side * 0.45, weight: .semibold))
            .foregroundStyle(Color.white)
            .frame(width: size.side, height: size.side)
            .background(hue.color, in: RoundedRectangle(cornerRadius: size.radius, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// A destination keeps its symbol and hue on every page.
struct EntryIcon {
    let symbol: String
    let hue: Hue

    init(_ symbol: String, _ hue: Hue) {
        self.symbol = symbol
        self.hue = hue
    }

    static let gpa = EntryIcon("plus.forwardslash.minus", .violet)
    static let grades = EntryIcon("chart.bar.fill", .blue)
    static let average = EntryIcon("chart.line.uptrend.xyaxis", .blue)
    static let curricula = EntryIcon("graduationcap.fill", .jade)
    static let contests = EntryIcon("trophy.fill", .apricot)
    static let times = EntryIcon("clock.fill", .violet)
    static let secondClass = EntryIcon("heart.fill", .violet)
    static let library = EntryIcon("books.vertical.fill", .jade)
    static let dorm = EntryIcon("building.2.fill", .jade)
    static let shuttle = EntryIcon("bus.fill", .violet)
    static let food = EntryIcon("fork.knife", .apricot)
    static let delivery = EntryIcon("shippingbox.fill", .blue)
    static let places = EntryIcon("mappin.and.ellipse", .violet)
    static let accommodation = EntryIcon("bed.double.fill", .jade)
}

// MARK: - Rows

enum RowAccessory {
    /// Opens inside the app.
    case page
    /// Opens the web page.
    case web
    /// Opens a menu in place.
    case menu
}

struct RowArrow: View {
    var kind = RowAccessory.page

    private var symbol: String {
        switch kind {
        case .page: "chevron.right"
        case .web: "arrow.up.right"
        case .menu: "chevron.up.chevron.down"
        }
    }

    var body: some View {
        Image(systemName: symbol)
            .font(kind == .page ? .footnote.weight(.bold) : .caption.weight(.bold))
            .foregroundStyle(Palette.ink3)
            .accessibilityHidden(true)
    }
}

/// A badge, a name with an optional description, an optional value, and an arrow.
struct EntryRow: View {
    let icon: EntryIcon
    let title: String
    var subtitle = ""
    var value = ""
    var size = BadgeSize.row
    var accessory = RowAccessory.page

    /// 校园 66, 更多文章 56, 个人 54.
    private var height: CGFloat {
        switch size {
        case .row, .summary: 66
        case .tile, .article: 56
        case .setting: 54
        }
    }

    static func separator(_ size: BadgeSize) -> CGFloat { Metrics.inset + size.side + Metrics.badgeGap }

    var body: some View {
        HStack(spacing: Metrics.badgeGap) {
            IconBadge(symbol: icon.symbol, hue: icon.hue, size: size)
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(size == .setting ? .body : .headline)
                    .foregroundStyle(Palette.ink)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.subheadline).foregroundStyle(Palette.ink2)
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                if !value.isEmpty {
                    Text(value).font(.body.monospacedDigit()).foregroundStyle(Palette.ink2)
                }
                RowArrow(kind: accessory).frame(width: 12, alignment: .trailing)
            }
        }
        .cardRow(minHeight: height)
        .accessibilityElement(children: .combine)
    }
}

/// Darkens the row under the finger, as system lists do.
struct RowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Palette.fill : Color.clear)
    }
}

/// Buttons inside a card: 44-point capsules of equal width.
struct CapsuleButtonStyle: ButtonStyle {
    enum Kind { case filled, plain, destructive }
    var kind = Kind.plain
    /// Behind plain and destructive buttons.
    var fill = Palette.fill

    func makeBody(configuration: Configuration) -> some View {
        CapsuleButtonBody(kind: kind, fill: fill, pressed: configuration.isPressed, label: configuration.label)
    }
}

private struct CapsuleButtonBody<Content: View>: View {
    let kind: CapsuleButtonStyle.Kind
    let fill: Color
    let pressed: Bool
    let label: Content
    @Environment(\.isEnabled) private var enabled

    private var ink: Color {
        switch kind {
        case .filled: Palette.onTint
        case .plain: Palette.ink
        case .destructive: Palette.red
        }
    }

    var body: some View {
        label
            .font(.headline)
            .foregroundStyle(ink)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: Metrics.target)
            .background(kind == .filled ? Palette.tintFill : fill, in: Capsule())
            .contentShape(Capsule())
            .opacity(enabled ? (pressed ? 0.7 : 1) : 0.45)
    }
}

/// The last row of a card: one centred action below a hairline.
struct CardFooterLabel: View {
    let title: String
    var symbol: String?

    var body: some View {
        HStack(spacing: 5) {
            Text(title)
            if let symbol {
                Image(systemName: symbol).font(.caption2.weight(.bold)).accessibilityHidden(true)
            }
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(Palette.tint)
        .frame(maxWidth: .infinity, minHeight: Metrics.target)
        .overlay(alignment: .top) { RowDivider() }
        .contentShape(Rectangle())
    }
}

// MARK: - Small parts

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

    init(_ text: String, symbol: String = "exclamationmark.triangle.fill", tint: Color = Palette.warn,
         font: Font = .subheadline) {
        self.text = text
        self.symbol = symbol
        self.tint = tint
        self.font = font
    }

    var body: some View {
        Label {
            Text(text).foregroundStyle(Palette.ink)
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
