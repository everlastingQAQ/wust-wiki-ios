import SwiftUI
import WikiContract
import WikiCore

/// All seven days fit the card. Rows stretch to fill the screen, and scroll only when they would
/// otherwise become too short to read.
struct WeekGridView: View {
    let days: [ScheduleDay]
    let times: [[String]]
    /// The card's width and the height it can use without scrolling.
    let space: CGSize
    let today: Int?
    let open: @MainActor (ScheduleSlot) -> Void

    @Environment(\.displayScale) private var scale
    @ScaledMetric(relativeTo: .footnote) private var shortestRow: CGFloat = 50
    @ScaledMetric(relativeTo: .caption2) private var railText: CGFloat = 35
    @ScaledMetric(relativeTo: .caption2) private var heading: CGFloat = 46
    private let side: CGFloat = 4
    /// Keeps the last row's tiles clear of the card's rounded corners.
    private let bottom: CGFloat = 8
    private let gap: CGFloat = 1.5

    private struct Cells {
        let rows: Int
        let rail, column, row: CGFloat
        var width: CGFloat { rail + column * 7 }
        var height: CGFloat { row * CGFloat(rows) }
        func x(_ day: Int) -> CGFloat { rail + column * CGFloat(day - 1) }
        func y(_ section: Int) -> CGFloat { row * CGFloat(section - 1) }
    }

    /// Whole pixels keep all seven columns equal and every hairline sharp. The rail takes the remainder.
    private var cells: Cells {
        func snapped(_ value: CGFloat) -> CGFloat { (value * scale).rounded(.down) / scale }
        let rows = max(10, days.flatMap(\.slots).map(\.end).max() ?? 10)
        let width = max(0, space.width - side * 2)
        let column = max(1, snapped((width - railText) / 7))
        let fitting = (space.height - heading - bottom) / CGFloat(rows)
        return Cells(rows: rows, rail: max(0, width - column * 7), column: column,
                     row: snapped(min(max(fitting, shortestRow), 68)))
    }

    var body: some View {
        let cells = cells
        VStack(alignment: .leading, spacing: 0) {
            header(cells)
            ZStack(alignment: .topLeading) {
                ForEach(SectionBlock.blocks(count: cells.rows, times: times)) { block in
                    rail(block, cells)
                }
                ForEach(days) { day in
                    ForEach(day.slots) { slot in
                        tile(slot, in: day, cells)
                    }
                }
            }
            .frame(width: cells.width, height: cells.height, alignment: .topLeading)
        }
        .background(alignment: .topLeading) {
            if let today {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Wash(tint: .accentColor, light: 0.06, dark: 0.12))
                    .frame(width: cells.column)
                    .padding(.top, side)
                    .offset(x: cells.x(today))
            }
        }
        .padding(.horizontal, side)
        .padding(.bottom, bottom)
        .card()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("schedule.grid")
    }

    private func header(_ cells: Cells) -> some View {
        HStack(spacing: 0) {
            Text(days.first?.monthAndDay.map { "\($0.month)月" } ?? "节次")
                .font(.caption2)
                .foregroundStyle(Color.secondary)
                .frame(width: cells.rail)
                .accessibilityHidden(true)
            ForEach(days) { day in
                let current = day.id == today
                VStack(spacing: 2) {
                    Text(day.title)
                        .font(.caption.weight(current ? .bold : .medium))
                        .foregroundStyle(current ? Color.accentColor : Color.primary)
                    if let date = day.monthAndDay {
                        Text("\(date.month)/\(date.day)")
                            .font(.caption2.weight(current ? .semibold : .regular).monospacedDigit())
                            .foregroundStyle(current ? Color.accentColor : Color.secondary)
                    }
                }
                .lineLimit(1)
                .frame(width: cells.column)
                .accessibilityElement(children: .combine)
            }
        }
        .frame(height: heading)
    }

    private func rail(_ block: SectionBlock, _ cells: Cells) -> some View {
        VStack(spacing: 4) {
            if let start = block.start { Text(start) }
            Text(block.first == block.last ? "\(block.first)" : "\(block.first)–\(block.last)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.primary)
            if let end = block.end { Text(end) }
        }
        .font(.caption2)
        .monospacedDigit()
        .foregroundStyle(Color.secondary)
        .lineLimit(1)
        .frame(width: cells.rail, height: cells.row * CGFloat(block.last - block.first + 1))
        .frame(width: cells.width, alignment: .leading)
        .overlay(alignment: .top) {
            Rectangle().fill(Color(uiColor: .separator)).frame(height: 1 / scale)
        }
        .offset(y: cells.y(block.first))
        // Every tile announces its own sections, so the rail would only repeat them.
        .accessibilityHidden(true)
    }

    private func tile(_ slot: ScheduleSlot, in day: ScheduleDay, _ cells: Cells) -> some View {
        let size = CGSize(width: cells.column - gap * 2,
                          height: cells.row * CGFloat(slot.end - slot.start + 1) - gap * 2)
        return Button { open(slot) } label: {
            SlotTile(slot: slot, size: size)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(description(of: slot, in: day)))
        .accessibilityHint(slot.courses.count > 1 ? "查看这段时间的全部课程" : "查看课程详情")
        .accessibilityIdentifier("schedule.tile.\(slot.day).\(slot.start).0")
        .offset(x: cells.x(slot.day) + gap, y: cells.y(slot.start) + gap)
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

private struct SlotTile: View {
    let slot: ScheduleSlot
    let size: CGSize
    @ScaledMetric(relativeTo: .footnote) private var nameSize: CGFloat = 13
    @ScaledMetric(relativeTo: .caption2) private var placeSize: CGFloat = 11

    private var textWidth: CGFloat { max(1, size.width - (size.width < nameSize * 5 ? 3 : 12)) }

    private func width(of text: String, glyph: CGFloat) -> CGFloat {
        breaksAfterTwo(text, capacity: textWidth / glyph) ? min(textWidth, glyph * 2.8) : textWidth
    }

    var body: some View {
        VStack(spacing: 2) {
            if let first = slot.lessons.first?.course {
                part(first, fill: Wash(tint: first.color, light: 0.16, dark: 0.28),
                     seam: slot.hasConflict ? .bottom : [])
                if slot.lessons.count == 2 {
                    let second = slot.lessons[1].course
                    part(second, fill: Wash(tint: second.color, light: 0.16, dark: 0.28), seam: .top)
                } else if slot.lessons.count > 2 {
                    Text("另有 \(slot.lessons.count - 1) 门")
                        .font(.caption2.weight(.medium))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Wash(tint: .orange, light: 0.16, dark: 0.28))
                }
            } else if let other = slot.others.first {
                part(other, fill: Wash(tint: .gray, light: 0.10, dark: 0.18), muted: true)
            }
        }
        .frame(width: size.width, height: size.height)
        // An opaque base stops grid lines and the today column from tinting the course colour.
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .overlay { if slot.hasConflict { conflictMark } }
        .overlay(alignment: .bottomTrailing) { if slot.hasMore { CornerFold() } }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(Rectangle())
    }

    private var conflictMark: some View {
        Image(systemName: "exclamationmark.circle.fill")
            .font(.system(size: 15, weight: .semibold))
            .symbolRenderingMode(.palette)
            .foregroundStyle(Color.white, Color.orange)
    }

    /// `seam` is the edge shared with a clashing course. The text there stays clear of the conflict mark.
    private func part(_ course: LocalCourse, fill: Wash, muted: Bool = false, seam: Edge.Set = []) -> some View {
        ViewThatFits(in: .vertical) {
            text(course, name: nil, place: nil, muted: muted)
            text(course, name: 4, place: 2, muted: muted)
            text(course, name: 3, place: 2, muted: muted)
            text(course, name: 4, place: 0, muted: muted)
            text(course, name: 2, place: 0, muted: muted)
            text(course, name: 1, place: 0, muted: muted)
        }
        .frame(width: textWidth)
        .padding(.vertical, 2)
        .padding(seam, 7)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(fill)
    }

    /// `nil` shows every line and 0 leaves the place out.
    private func text(_ course: LocalCourse, name: Int?, place: Int?, muted: Bool) -> some View {
        VStack(spacing: 3) {
            Text(course.name)
                .font(.footnote.weight(muted ? .regular : .semibold))
                .foregroundStyle(muted ? Color.secondary : Color.primary)
                .lineLimit(name)
                .frame(width: width(of: course.name, glyph: nameSize))
            if place != 0, !course.location.isEmpty {
                Text(course.location)
                    .font(.caption2)
                    // The secondary colour is too faint for text this small on a tint.
                    .foregroundStyle(muted ? Color.secondary : Color.primary.opacity(0.7))
                    .lineLimit(place)
                    .frame(width: width(of: course.location, glyph: placeSize))
            }
        }
        .multilineTextAlignment(.center)
    }
}

/// Marks a place that also has a course in other weeks.
private struct CornerFold: View {
    var body: some View {
        Path { path in
            path.move(to: CGPoint(x: 11, y: 0))
            path.addLine(to: CGPoint(x: 11, y: 11))
            path.addLine(to: CGPoint(x: 0, y: 11))
            path.closeSubpath()
        }
        .fill(Color.secondary)
        .frame(width: 11, height: 11)
    }
}
