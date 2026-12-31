import SwiftUI
import WikiContract
import WikiCore

/// Where today's lessons lie between two whole hours. Times are minutes after midnight.
struct DayTimeline: Equatable {
    struct Span: Equatable, Identifiable {
        let id: String
        let token: String
        let start, end: Int
    }

    let spans: [Span]
    /// Whole hours around the first and last lesson, at least 15 minutes clear of both.
    let first, last: Int

    /// `nil` when no lesson has a clock time.
    init?(_ lessons: [ScheduledLesson]) {
        spans = lessons.compactMap { lesson in
            let ends = lesson.clockRange?.split(separator: "–").compactMap { Self.minutes(String($0)) } ?? []
            guard ends.count == 2 else { return nil }
            return Span(id: lesson.id, token: lesson.course.colorToken, start: ends[0], end: ends[1])
        }
        guard let start = spans.map(\.start).min(), let end = spans.map(\.end).max() else { return nil }
        first = max(0, (start - 15) / 60 * 60)
        last = min(24 * 60, (end + 15 + 59) / 60 * 60)
    }

    /// The position of a time, from 0 at the left end to 1 at the right.
    func position(_ minute: Int) -> CGFloat {
        min(1, max(0, CGFloat(minute - first) / CGFloat(last - first)))
    }

    static func minutes(_ clock: String) -> Int? {
        let parts = clock.split(separator: ":").compactMap { Int($0) }
        return parts.count == 2 ? parts[0] * 60 + parts[1] : nil
    }

    static func minutes(_ date: Date) -> Int {
        let time = CampusCalendar.calendar.dateComponents([.hour, .minute], from: date)
        return (time.hour ?? 0) * 60 + (time.minute ?? 0)
    }

    static func clock(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }
}

/// Which lessons the card shows before 展开.
struct DayDigest {
    let lessons: [ScheduledLesson]
    /// The lesson in progress or the next one. After the last lesson it stays on that one.
    let focus: ScheduledLesson?

    init(_ lessons: [ScheduledLesson]) {
        self.lessons = lessons
        focus = lessons.first { $0.status != .finished } ?? lessons.last
    }

    /// Lessons that start together count once.
    var periods: Int { Set(lessons.map(\.course.startSection)).count }
    var folds: Bool { periods > 2 }
    /// A clash keeps every lesson that shares time with the focus, whichever section it starts at.
    var compact: [ScheduledLesson] {
        guard folds, let focus else { return lessons }
        return lessons.filter { lesson in
            lesson.id == focus.id
                || lesson.course.startSection <= focus.course.endSection && focus.course.startSection <= lesson.course.endSection
                    && (lesson.status != .finished || focus.status == .finished)
        }
    }

    func note(_ lesson: ScheduledLesson) -> LessonNote? {
        let next = lessons.first {
            if case .upcoming = $0.status { return true }
            return false
        }
        return LessonNote(lesson.status, next: lesson.course.startSection == next?.course.startSection)
    }
}

/// 今日课表. One header that opens 课表, the day as a strip, then the lesson that matters now.
struct DayCard: View {
    let store: AppStore
    let campus: Campus
    let showsClock: Bool
    @Binding var sheet: ScheduleRoute?
    let openSchedule: @MainActor () -> Void
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.everyMinute) { context in
            // The store's clock is fixed in UI tests.
            content(at: store.isUITest ? store.now : max(context.date, store.now))
        }
    }

    private func content(at now: Date) -> some View {
        let agenda = store.agenda(campus: campus, at: now)
        let digest = DayDigest(agenda.lessons)
        let timeline = DayTimeline(agenda.lessons)
        let minute = DayTimeline.minutes(now)
        let status = store.scheduleStatus
        let pending = agenda.unconfirmedCourses.filter { $0.day == agenda.weekday }
        return VStack(spacing: 0) {
            hero(agenda.teachingWeek, spans: timeline?.spans ?? [], minute: minute)
            if status.localUnreadable, status.absence != .unreadable {
                Notice("本机课表暂时无法读取。请在“个人”中查看数据状态。").cardRow(minHeight: 66)
            }
            notice
            if digest.lessons.isEmpty {
                DayMessage(store: store, campus: campus, agenda: agenda, status: status, sheet: $sheet)
            } else {
                VStack(spacing: 0) {
                    if let timeline {
                        DayStrip(timeline: timeline, minute: minute).padding(.bottom, 12)
                    }
                    rows(digest, week: agenda.teachingWeek.number)
                }
                .padding(.top, 18)
                .padding(.horizontal, Metrics.inset)
                .padding(.bottom, 16)
                if !pending.isEmpty {
                    PendingToday(courses: pending, sheet: $sheet).overlay(alignment: .top) { RowDivider() }
                }
                if digest.folds { fold(digest.periods) }
            }
        }
        .card()
    }

    /// A sync that needs a decision or did not work, in one row that leads to 课表.
    @ViewBuilder private var notice: some View {
        let text = store.school.proposal != nil ? "教务课表有变化，等待你确认" : store.scheduleNotice
        if let text, !store.school.busy {
            Button(action: openSchedule) {
                HStack(spacing: Metrics.badgeGap) {
                    Notice(text).frame(maxWidth: .infinity, alignment: .leading)
                    RowArrow()
                }
                .cardRow()
                .overlay(alignment: .bottom) { RowDivider() }
            }
            .buttonStyle(RowButtonStyle())
            .accessibilityHint("打开完整课表")
            .accessibilityIdentifier("today.notice")
        }
    }

    private func hero(_ week: TeachingWeek, spans: [DayTimeline.Span], minute: Int) -> some View {
        let title = week.number.map { "第 \($0) 周" } ?? week.title
        return Button(action: openSchedule) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 7) {
                        Text("今日课表").font(.title.bold())
                        Image(systemName: "chevron.right").font(.headline.bold())
                    }
                    .padding(.leading, -Metrics.titlePull)
                    Text(title).font(.headline).padding(.top, 5)
                    Text("完整课表").font(.subheadline.weight(.semibold)).foregroundStyle(Palette.onHero2)
                        .padding(.top, 2)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(Color.white)
                .frame(maxWidth: .infinity, alignment: .leading)
                if showsClock { DayClock(spans: spans, minute: minute) }
            }
            .frame(minHeight: 88)
            .padding(Metrics.inset)
            .background(Palette.hero)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(Text("今日课表，\(title)，打开完整课表"))
        .accessibilityAction { openSchedule() }
        .accessibilityIdentifier("today.schedule")
    }

    /// Rows repeat every 60 points. The space between two rows belongs to both, so every tap lands.
    private func rows(_ digest: DayDigest, week: Int?) -> some View {
        let examples = store.labelledExamples(digest.lessons.map(\.course))
        return VStack(spacing: 0) {
            ForEach(expanded ? digest.lessons : digest.compact) { lesson in
                Button { sheet = .detail(lesson.course, week: week) } label: {
                    LessonRow(line: line(lesson, examples: examples), note: digest.note(lesson))
                        .padding(.vertical, 9)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("查看课程详情")
                .accessibilityIdentifier(lesson.id == digest.focus?.id ? "today.highlight"
                                                                      : "today.course.\(lesson.course.startSection)")
                .transition(.opacity)
            }
        }
        .padding(.vertical, -9)
    }

    private func line(_ lesson: ScheduledLesson, examples: Set<String>) -> LessonLine {
        var line = LessonLine(lesson)
        line.isExample = examples.contains(line.id)
        return line
    }

    private func fold(_ periods: Int) -> some View {
        Button {
            withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .snappy) { expanded.toggle() }
        } label: {
            CardFooterLabel(title: expanded ? "收起今日课表" : "展开今日全部 \(periods) 个时段",
                            symbol: expanded ? "chevron.up" : "chevron.down")
        }
        .buttonStyle(RowButtonStyle())
        .accessibilityIdentifier("today.expand")
    }
}

// MARK: - States without a lesson

/// Stands in the place of the lesson row and names one next step.
private struct DayMessage: View {
    let store: AppStore
    let campus: Campus
    let agenda: TodayAgenda
    let status: ScheduleStatus
    @Binding var sheet: ScheduleRoute?

    /// Today's, or all of them while the semester has nothing else.
    private var pending: [LocalCourse] {
        status.pending.count == store.courses.count ? status.pending
            : agenda.unconfirmedCourses.filter { $0.day == agenda.weekday }
    }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if let absence = status.absence {
                    absent(absence)
                } else if agenda.teachingWeek.number == nil {
                    unconfirmedWeek
                    if !pending.isEmpty { PendingToday(courses: pending, sheet: $sheet) }
                } else if !pending.isEmpty {
                    PendingToday(courses: pending, sheet: $sheet)
                } else {
                    DayText("今日无课", "完整课表可查看其他日期。", ink: Palette.ink).accessibilityElement(children: .combine)
                }
            }
            sync
        }
    }

    @ViewBuilder private func absent(_ absence: ScheduleStatus.Absence) -> some View {
        let ink = absence.needsAttention ? Palette.warn : Palette.ink
        switch absence {
        case .otherTerm(let term):
            Button { Task { await store.showSavedSchoolTerm() } } label: {
                DayText(absence.title, "点此显示已同步的 \(termTitle(term))课表", ink: ink, opens: true)
            }
            .buttonStyle(RowButtonStyle())
            .disabled(store.school.busy)
            .accessibilityIdentifier("today.savedTerm")
        case .neverSynced:
            DayText(absence.title, "登录教务系统即可同步，也可以在课表中手动添加。", ink: ink)
                .accessibilityElement(children: .combine)
        case .confirmedEmpty:
            DayText(absence.title, "教务系统在 \(termTitle(status.termId))没有课程。", ink: ink)
                .accessibilityElement(children: .combine)
        case .unreadable:
            DayText(absence.title, "请解锁设备后重试，或在“个人”中查看数据状态。", ink: ink)
                .accessibilityElement(children: .combine)
        }
    }

    private var unconfirmedWeek: some View {
        let before = agenda.teachingWeek == .beforeTerm
        return Button { sheet = .terms } label: {
            DayText(before ? "学期尚未开始" : "当前教学周待确认",
                    agenda.teachingWeek == .outOfRange ? "日期超出学期范围，点此设置本周" : "点此设置本周",
                    ink: Palette.warn, opens: true)
        }
        .buttonStyle(RowButtonStyle())
        .disabled(status.localUnreadable)
        .accessibilityIdentifier("schedule.confirmWeek")
    }

    private var sync: some View {
        Button { syncSchedule(store, campus: campus, route: $sheet) } label: {
            CardFooterLabel(title: store.school.busy ? "正在同步课表…"
                                : store.school.scope == nil ? "登录并同步课表" : "同步课表")
        }
        .buttonStyle(RowButtonStyle())
        .disabled(store.school.busy)
        .accessibilityIdentifier("today.sync")
    }
}

/// Courses of today without a confirmed time. They stand beside the lessons that have one.
private struct PendingToday: View {
    let courses: [LocalCourse]
    @Binding var sheet: ScheduleRoute?

    var body: some View {
        Button { sheet = courses.count == 1 ? .detail(courses[0], week: nil) : .pending(courses) } label: {
            DayText("部分排课时间待确认", courses.map(\.name).joined(separator: "、"), ink: Palette.warn, opens: true)
        }
        .buttonStyle(RowButtonStyle())
        .accessibilityIdentifier("today.pending")
    }
}

private struct DayText: View {
    let title, detail: String
    let ink: Color
    let opens: Bool

    init(_ title: String, _ detail: String, ink: Color, opens: Bool = false) {
        self.title = title
        self.detail = detail
        self.ink = ink
        self.opens = opens
    }

    var body: some View {
        HStack(spacing: Metrics.badgeGap) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.headline).foregroundStyle(ink)
                Text(detail).font(.subheadline).foregroundStyle(Palette.ink2)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            if opens { RowArrow() }
        }
        .cardRow(minHeight: 74, vertical: 16)
    }
}

// MARK: - Strip

/// The day as one bar: lessons in their colours, a marker at the current time. The rows say the same in words.
private struct DayStrip: View {
    let timeline: DayTimeline
    let minute: Int

    var body: some View {
        VStack(spacing: 4) {
            Canvas { context, size in draw(in: context, width: size.width) }
                .frame(height: 22)
            HStack(spacing: 0) {
                Text(DayTimeline.clock(timeline.first)).frame(maxWidth: .infinity, alignment: .leading)
                Text("现在 \(DayTimeline.clock(minute))")
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.ink)
                    .fixedSize()
                Text(DayTimeline.clock(timeline.last)).frame(maxWidth: .infinity, alignment: .trailing)
            }
            .font(.footnote.monospacedDigit())
            .foregroundStyle(Palette.ink2)
            .lineLimit(1)
        }
        .accessibilityHidden(true)
    }

    private func draw(in context: GraphicsContext, width: CGFloat) {
        func bar(_ rect: CGRect) -> Path { Path(roundedRect: rect, cornerRadius: min(rect.width, rect.height) / 2) }
        context.fill(bar(CGRect(x: 0, y: 8, width: width, height: 6)), with: .color(Palette.track))
        for span in timeline.spans {
            let start = timeline.position(span.start) * width
            let end = timeline.position(span.end) * width
            let color = Palette.mark(span.token).opacity(span.end <= minute ? 0.4 : 1)
            context.fill(bar(CGRect(x: start, y: 6, width: end - start, height: 10)), with: .color(color))
        }
        let now = min(width - 1.5, max(1.5, timeline.position(minute) * width))
        context.fill(bar(CGRect(x: now - 3.5, y: 0, width: 7, height: 22)), with: .color(Palette.card))
        context.fill(bar(CGRect(x: now - 1.5, y: 0, width: 3, height: 22)), with: .color(Palette.ink))
    }
}

// MARK: - Clock

/// A plain white dial with today's lessons on its rim. No second hand.
private struct DayClock: View {
    let spans: [DayTimeline.Span]
    let minute: Int
    private static let ink = Color(red: 11 / 255, green: 12 / 255, blue: 16 / 255)
    private static let faint = Color(red: 154 / 255, green: 155 / 255, blue: 163 / 255)

    var body: some View {
        Canvas { context, size in
            var dial = context
            // Drawn on a field of 100 by 100.
            dial.scaleBy(x: size.width / 100, y: size.height / 100)
            draw(in: dial)
        }
        .frame(width: 88, height: 88)
        // The dial is white in dark mode too, so its rim always uses the light colours.
        .environment(\.colorScheme, .light)
        .accessibilityHidden(true)
    }

    private func draw(in context: GraphicsContext) {
        context.fill(disc(50), with: .color(.white))
        for hour in 0..<12 {
            let quarter = hour.isMultiple(of: 3)
            line(context, angle: Double(hour) * 30, from: 37.5, to: quarter ? 31.5 : 34,
                 width: quarter ? 2.2 : 1.6, color: quarter ? Self.ink : Self.faint)
        }
        for span in spans {
            // Half a degree per minute. The round ends take three degrees on each side.
            let start = Double(span.start) / 2 + 3
            let sweep = Double(span.end - span.start) / 2 - 6
            guard sweep > 0 else { continue }
            let arc = Path { path in
                path.addRelativeArc(center: CGPoint(x: 50, y: 50), radius: 44,
                                    startAngle: .degrees(start - 90), delta: .degrees(sweep))
            }
            context.stroke(arc, with: .color(Palette.mark(span.token)), style: StrokeStyle(lineWidth: 5.4, lineCap: .round))
        }
        hand(context, angle: Double(minute) / 2, length: 25)
        hand(context, angle: Double(minute % 60) * 6, length: 36)
        context.fill(disc(3.3), with: .color(Self.ink))
        context.fill(disc(1.3), with: .color(.white))
    }

    private func disc(_ radius: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: 50 - radius, y: 50 - radius, width: radius * 2, height: radius * 2))
    }

    /// A thin neck at the centre, then the hand itself.
    private func hand(_ context: GraphicsContext, angle: Double, length: CGFloat) {
        line(context, angle: angle, from: 0, to: 10, width: 2.2, color: Self.ink)
        line(context, angle: angle, from: 11, to: length, width: 5, color: Self.ink)
    }

    private func line(_ context: GraphicsContext, angle: Double, from: CGFloat, to: CGFloat, width: CGFloat, color: Color) {
        func point(_ radius: CGFloat) -> CGPoint {
            let turn = angle * Double.pi / 180
            return CGPoint(x: 50 + radius * CGFloat(sin(turn)), y: 50 - radius * CGFloat(cos(turn)))
        }
        let path = Path { path in
            path.move(to: point(from))
            path.addLine(to: point(to))
        }
        context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
    }
}
