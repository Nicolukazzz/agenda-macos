import Foundation

/// Plans the summaries that ring on the iPhone: one each morning with something in it, and the Sunday review.
/// Titles only carry counts, since they show on the lock screen; the names are in the notes.
public enum DailyBrief {
    public static let horizonDays = 7

    public struct Item: Equatable, Sendable {
        public var title: String
        public var location: String
        public var start: Date
        public var isAllDay: Bool
        public var isClass: Bool
        public init(title: String, location: String, start: Date, isAllDay: Bool, isClass: Bool) {
            self.title = title; self.location = location; self.start = start; self.isAllDay = isAllDay; self.isClass = isClass
        }
    }

    public struct Due: Equatable, Sendable {
        public var title: String
        public var due: Date
        public var hasTime: Bool
        public init(title: String, due: Date, hasTime: Bool) { self.title = title; self.due = due; self.hasTime = hasTime }
    }

    public struct Entry: Equatable, Sendable {
        /// Stable per kind and day: `brief/2027-01-04`, `review/2027-01-03`.
        public var key: String
        public var title: String
        public var notes: String
        public var start: Date
    }

    /// `briefMinutes` / `reviewMinutes`: time of day in minutes, nil when that one is off. Past moments are left out.
    public static func entries(items: [Item], dues: [Due], briefMinutes: Int?, reviewMinutes: Int?, now: Date, math: CalendarMath = CalendarMath()) -> [Entry] {
        let today = math.startOfDay(now)
        let overdue = dues.filter { TaskBucket.bucket(due: $0.due, hasTime: $0.hasTime, now: now, math: math) == .overdue }.sorted { $0.due < $1.due }
        // What is late today may be done by Thursday, so only the next brief mentions it.
        var pendingOverdue = overdue
        var result: [Entry] = []
        for offset in 0..<horizonDays {
            let day = math.add(days: offset, to: today)
            if let briefMinutes {
                let start = math.date(day, atMinutes: briefMinutes)
                if start > now {
                    let dayItems = items.filter { math.isSameDay($0.start, day) }
                        .sorted { ($0.isAllDay ? 0 : 1, $0.start, $0.title) < ($1.isAllDay ? 0 : 1, $1.start, $1.title) }
                    let dayDues = dues.filter { math.isSameDay($0.due, day) && !overdue.contains($0) }.sorted { ($0.due, $0.title) < ($1.due, $1.title) }
                    if let entry = brief(day: day, start: start, items: dayItems, dues: dayDues, overdue: pendingOverdue, math: math) { result.append(entry) }
                    pendingOverdue = []
                }
            }
            if let reviewMinutes, math.calendar.component(.weekday, from: day) == 1 {
                let start = math.date(day, atMinutes: reviewMinutes)
                if start > now {
                    result.append(Entry(key: "review/\(stamp(day, math))", title: "Weekly review · 10 min",
                                        notes: "Open Agenda on the Mac → Review.", start: start))
                }
            }
        }
        return result
    }

    private static func brief(day: Date, start: Date, items: [Item], dues: [Due], overdue: [Due], math: CalendarMath) -> Entry? {
        let classes = items.filter(\.isClass)
        let events = items.filter { !$0.isClass }
        var counts: [String] = []
        if !classes.isEmpty { counts.append(classes.count == 1 ? "1 class" : "\(classes.count) classes") }
        if !events.isEmpty { counts.append(events.count == 1 ? "1 event" : "\(events.count) events") }
        if !dues.isEmpty { counts.append("\(dues.count) due") }
        if !overdue.isEmpty { counts.append("\(overdue.count) overdue") }
        guard !counts.isEmpty else { return nil }

        func clock(_ date: Date) -> String {
            let minutes = math.minutesIntoDay(date)
            return String(format: "%d:%02d", minutes / 60, minutes % 60)
        }
        var sections: [String] = []
        if !items.isEmpty {
            sections.append(items.map { item in
                let line = item.isAllDay ? "All day  \(item.title)" : "\(clock(item.start))  \(item.title)"
                return item.location.isEmpty ? line : "\(line) (\(item.location))"
            }.joined(separator: "\n"))
        }
        if !dues.isEmpty {
            sections.append("Due\n" + dues.map { "• \($0.title)" + ($0.hasTime ? " (\(clock($0.due)))" : "") }.joined(separator: "\n"))
        }
        if !overdue.isEmpty {
            sections.append("Overdue\n" + overdue.map { "• \($0.title)" }.joined(separator: "\n"))
        }
        return Entry(key: "brief/\(stamp(day, math))", title: "Today: " + counts.joined(separator: " · "),
                     notes: sections.joined(separator: "\n\n"), start: start)
    }

    private static func stamp(_ day: Date, _ math: CalendarMath) -> String {
        let parts = EventDay(day, calendar: math.calendar)
        return String(format: "%04d-%02d-%02d", parts.year, parts.month, parts.day)
    }
}
