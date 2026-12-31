import SwiftUI
import WikiContract
import WikiCore

/// Sizes of the timetable: a rail for the times, then seven equal columns. One row holds one pair of sections.
struct GridMetrics: Equatable {
    /// Fractions are thirds of a point, whole pixels on the drawn phone.
    static let rail: CGFloat = 122 / 3
    /// Weekdays and dates above the first row.
    static let heading: CGFloat = 54
    static let shortestRow: CGFloat = 112
    /// Below the last row, before the tab bar.
    static let bottom: CGFloat = 29 / 3
    /// Clear space above and below a block.
    private static let lead: CGFloat = 4 / 3
    static let seam: CGFloat = 7 / 3

    let width, column, gap, row: CGFloat
    let rows: Int
    /// Five rows end above the tab bar.
    let fits: Bool

    /// `space` is the width between the page margins and the height that needs no scrolling. Whole pixels
    /// keep the columns equal and sharp, and the gaps take the remainder. A sixth row is added below the
    /// screen and never makes the first five smaller.
    init(space: CGSize, rows: Int, scale: CGFloat) {
        let free = ((space.height - Self.heading - Self.bottom) / 5).rounded(.down)
        width = space.width
        // The rail and six gaps. The small addend keeps an exact pixel count from rounding down by one.
        let fixed = Self.rail + 6 * Self.seam
        column = max(1, ((space.width - fixed) / 7 * scale + 0.01).rounded(.down) / scale)
        gap = max(0, (space.width - Self.rail - column * 7) / 6)
        row = max(Self.shortestRow, free)
        fits = rows <= 5 && free >= Self.shortestRow
        self.rows = rows
    }

    var height: CGFloat { row * CGFloat(rows) }

    func x(_ day: Int) -> CGFloat { Self.rail + CGFloat(day - 1) * (column + gap) }

    /// The place of a block within the grid.
    func frame(day: Int, start: Int, end: Int) -> CGRect {
        CGRect(x: x(day), y: CGFloat(start - 1) / 2 * row + Self.lead,
               width: column, height: CGFloat(end - start + 1) / 2 * row - Self.seam)
    }

    /// The rows a timetable needs: five, or more when a course is taught after section 10.
    static func rows(for courses: [LocalCourse]) -> Int {
        let last = courses.filter { !$0.needsConfirmation }.map(\.endSection).max() ?? 0
        return max(5, (last + 1) / 2)
    }
}

/// One week on the bare page: no card, solid blocks, grey blocks for other weeks.
struct WeekGridView: View {
    let days: [ScheduleDay]
    let times: [[String]]
    let metrics: GridMetrics
    let today: Int?
    let open: @MainActor (ScheduleSlot) -> Void
    /// Touching and holding an empty place asks for a new course on that day, from that section.
    let add: @MainActor (_ day: Int, _ start: Int) -> Void

    @Environment(\.displayScale) private var scale
    @ScaledMetric(relativeTo: .title3) private var dateSize: CGFloat = 19

    private struct EmptyPlace: Identifiable {
        let day, start: Int
        var id: Int { day * 100 + start }
    }

    private var emptyPlaces: [EmptyPlace] {
        days.flatMap { day in
            (0..<metrics.rows).map { $0 * 2 + 1 }
                .filter { start in !day.slots.contains { $0.start <= start + 1 && start <= $0.end } }
                .map { EmptyPlace(day: day.id, start: $0) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading
            ZStack(alignment: .topLeading) {
                background
                ForEach(SectionBlock.blocks(count: metrics.rows * 2, times: times)) { rail($0) }
                ForEach(emptyPlaces) { place($0) }
                ForEach(days) { day in
                    ForEach(day.slots) { slot in tile(slot, in: day) }
                }
            }
            .frame(width: metrics.width, height: metrics.height, alignment: .topLeading)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("schedule.grid")
    }

    // MARK: - Weekdays and dates

    private var heading: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(" ").font(.caption)
                Text(days.first?.monthAndDay.map { "\($0.month)月" } ?? "节次")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Palette.ink2)
                    .frame(height: 32)
            }
            .frame(width: GridMetrics.rail, alignment: .leading)
            .accessibilityHidden(true)
            ForEach(days) { day in
                dayHeading(day)
                    .frame(width: metrics.column)
                    .padding(.leading, day.id == 1 ? 0 : metrics.gap)
            }
        }
        .lineLimit(1)
        .frame(height: GridMetrics.heading, alignment: .top)
    }

    private func dayHeading(_ day: ScheduleDay) -> some View {
        let current = day.id == today
        return VStack(spacing: 2) {
            Text(day.title)
                .font(.caption.weight(current ? .semibold : .medium))
                .foregroundStyle(current ? Palette.tint : Palette.ink2)
            if let date = day.monthAndDay {
                Text("\(date.day)")
                    .font(.system(size: dateSize, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(current ? Palette.onTint : Palette.ink)
                    .minimumScaleFactor(0.7)
                    .frame(width: 32, height: 32)
                    .background(current ? Palette.tintFill : Color.clear, in: Circle())
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(day.title + (day.monthAndDay.map { "，\($0.month)月\($0.day)日" } ?? "")
                                 + (current ? "，今天" : "")))
    }

    // MARK: - Grid

    private var background: some View {
        Canvas { context, size in
            if let today {
                context.fill(Path(CGRect(x: metrics.x(today), y: 0, width: metrics.column, height: size.height)),
                             with: .color(Palette.column))
            }
            for row in 0...metrics.rows {
                let y = min(CGFloat(row) * metrics.row, size.height - 1 / scale)
                context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1 / scale)),
                             with: .color(Palette.line))
            }
        }
        .accessibilityHidden(true)
    }

    private func rail(_ block: SectionBlock) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(block.start ?? "").font(.caption.weight(.semibold)).foregroundStyle(Palette.ink)
                .frame(minHeight: 18)
            Text("\(block.first)–\(block.last)").font(.caption2)
                .frame(minHeight: 18)
            Text(block.end ?? "").font(.caption)
                .frame(minHeight: 18)
        }
        .monospacedDigit()
        .foregroundStyle(Palette.ink2)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(width: GridMetrics.rail - 2, height: metrics.row, alignment: .leading)
        .offset(y: CGFloat(block.first - 1) / 2 * metrics.row)
        // Every block announces its own sections, so the rail would only repeat them.
        .accessibilityHidden(true)
    }

    private func place(_ place: EmptyPlace) -> some View {
        let frame = metrics.frame(day: place.day, start: place.start, end: place.start + 1)
        return Color.clear
            .frame(width: frame.width, height: frame.height)
            .contentShape(Rectangle())
            // Simultaneous, so that the page still scrolls under the finger.
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in add(place.day, place.start) })
            .offset(x: frame.minX, y: frame.minY)
            // VoiceOver uses 添加课程 in the header.
            .accessibilityHidden(true)
    }

    private func tile(_ slot: ScheduleSlot, in day: ScheduleDay) -> some View {
        let frame = metrics.frame(day: slot.day, start: slot.start, end: slot.end)
        return Button { open(slot) } label: {
            SlotTile(slot: slot, size: frame.size)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(description(of: slot, in: day)))
        .accessibilityHint(Text(slot.courses.count > 1 ? "查看这段时间的全部课程" : "查看课程详情"))
        .accessibilityIdentifier("schedule.tile.\(slot.day).\(slot.start).0")
        .offset(x: frame.minX, y: frame.minY)
    }

    private func description(of slot: ScheduleSlot, in day: ScheduleDay) -> String {
        var parts = [day.title]
        parts.append(slot.start == slot.end ? "第 \(slot.start) 节" : "第 \(slot.start) 至 \(slot.end) 节")
        if slot.hasConflict { parts.append("时间冲突，共 \(slot.lessons.count) 门") }
        if slot.lessons.isEmpty { parts.append("非本周课程") }
        let shown = slot.lessons.isEmpty ? Array(slot.others.prefix(1)) : slot.lessons.map(\.course)
        for course in shown {
            parts += [course.name, course.location, course.sourceTitle].filter { !$0.isEmpty }
        }
        let more = slot.courses.count - shown.count
        if more > 0 { parts.append("其他周还有 \(more) 门") }
        return parts.joined(separator: "，")
    }
}

// MARK: - Blocks

/// A lesson fills its place. Two lessons at once share it as two half blocks.
private struct SlotTile: View {
    let slot: ScheduleSlot
    let size: CGSize

    private var half: CGSize { CGSize(width: size.width, height: (size.height - GridMetrics.seam) / 2) }

    var body: some View {
        VStack(spacing: GridMetrics.seam) {
            if slot.hasConflict {
                block(slot.lessons[0].course, half)
                if slot.lessons.count == 2 {
                    block(slot.lessons[1].course, half, folded: slot.hasMore)
                } else {
                    CourseBlock(name: "另有 \(slot.lessons.count - 1) 门", place: "", fill: Palette.other,
                                muted: true, folded: slot.hasMore, size: half)
                }
            } else if let lesson = slot.lessons.first {
                block(lesson.course, size, showsPlace: true, folded: slot.hasMore)
            } else if let other = slot.others.first {
                CourseBlock(name: other.name, place: other.location, fill: Palette.other,
                            muted: true, folded: slot.hasMore, size: size)
            }
        }
        .contentShape(Rectangle())
    }

    private func block(_ course: LocalCourse, _ size: CGSize, showsPlace: Bool = false,
                       folded: Bool = false) -> some View {
        CourseBlock(name: course.name, place: showsPlace ? course.location : "",
                    fill: Palette.course(course.colorToken), muted: false, folded: folded, size: size)
    }
}

private struct CourseBlock: View {
    let name, place: String
    let fill: Color
    /// Taught in other weeks.
    let muted: Bool
    let folded: Bool
    let size: CGSize
    @ScaledMetric(relativeTo: .footnote) private var preferredName: CGFloat = 14
    @ScaledMetric(relativeTo: .caption) private var placeSize: CGFloat = 12

    private var textWidth: CGFloat { max(1, size.width - 3) }
    /// Three Chinese characters always fit on one line, also on the narrowest phone.
    private var nameSize: CGFloat { min(preferredName, textWidth / 3.01) }
    private var ink: Color { muted ? Palette.otherInk : .white }

    var body: some View {
        ViewThatFits(in: .vertical) {
            text(nameLines: nil, placeLines: nil)
            text(nameLines: 4, placeLines: 2)
            text(nameLines: 3, placeLines: 2)
            text(nameLines: 4, placeLines: 0)
            text(nameLines: 2, placeLines: 0)
            text(nameLines: 1, placeLines: 0)
        }
        .foregroundStyle(ink)
        .multilineTextAlignment(.center)
        .frame(width: size.width, height: size.height)
        .background(fill)
        .overlay(alignment: .bottomTrailing) {
            if folded {
                CornerFold()
                    .fill(muted ? Palette.otherInk.opacity(0.45) : Color.white.opacity(0.72))
                    .frame(width: 11, height: 11)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    /// `nil` shows every line and 0 leaves the place out.
    private func text(nameLines: Int?, placeLines: Int?) -> some View {
        VStack(spacing: 4) {
            Text(name)
                .font(.system(size: nameSize, weight: muted ? .medium : .semibold))
                .lineLimit(nameLines)
                .frame(width: width(of: name, glyph: nameSize))
            if placeLines != 0, !place.isEmpty {
                Text(place)
                    .font(.system(size: placeSize))
                    .lineLimit(placeLines)
                    .frame(width: width(of: place, glyph: placeSize))
            }
        }
    }

    private func width(of text: String, glyph: CGFloat) -> CGFloat {
        breaksAfterTwo(text, capacity: textWidth / glyph) ? min(textWidth, glyph * 2.8) : textWidth
    }
}

/// Another course uses this place in other weeks.
private struct CornerFold: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.closeSubpath()
        }
    }
}
