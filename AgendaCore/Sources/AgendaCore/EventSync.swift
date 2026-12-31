import Foundation

/// A calendar day without a time, so days compare the same across time zones and seconds.
public struct EventDay: Codable, Hashable, Comparable, Sendable {
    public var year: Int
    public var month: Int
    public var day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year; self.month = month; self.day = day
    }

    public init(_ date: Date, calendar: Calendar = .current) {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        self.init(year: parts.year ?? 0, month: parts.month ?? 1, day: parts.day ?? 1)
    }

    /// Midnight at the start of the day.
    public func date(calendar: Calendar = .current) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day)) ?? .distantPast
    }

    public static func < (lhs: EventDay, rhs: EventDay) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }
}

/// How an event repeats, in the shape both the app and Calendar can hold:
/// every week on some weekdays (all seven means every day), up to and including a last day.
public struct EventRepeat: Codable, Hashable, Sendable {
    /// `Calendar` weekday numbers, sorted: 1 = Sunday … 7 = Saturday.
    public var weekdays: [Int]
    public var until: EventDay

    public init(weekdays: some Sequence<Int>, until: EventDay) {
        self.weekdays = Array(Set(weekdays)).sorted()
        self.until = until
    }

    public var isDaily: Bool { weekdays.count == 7 }
}

/// The fields kept in step between a calendar block and its Calendar event.
public struct EventFields: Codable, Equatable, Sendable {
    public var title: String
    public var notes: String
    public var location: String
    /// Start of the event (of the first occurrence for a series), rounded to the minute.
    public var start: Date
    /// End of that occurrence. All-day events end at the next midnight.
    public var end: Date
    public var isAllDay: Bool
    public var recurrence: EventRepeat?
    /// Days of the series that don't happen, sorted. Only days the series would otherwise hit.
    public var exceptions: [EventDay]

    public init(title: String, notes: String, location: String, start: Date, end: Date, isAllDay: Bool,
                recurrence: EventRepeat?, exceptions: some Sequence<EventDay>) {
        self.title = title; self.notes = notes; self.location = location
        self.start = Self.minute(start); self.end = Self.minute(end)
        self.isAllDay = isAllDay
        self.recurrence = recurrence
        self.exceptions = Array(Set(exceptions)).sorted()
    }

    /// Calendar keeps whole seconds; the app may carry fractions. Minutes are what matter.
    public static func minute(_ date: Date) -> Date {
        Date(timeIntervalSinceReferenceDate: (date.timeIntervalSinceReferenceDate / 60).rounded() * 60)
    }
}

/// Three-way merge between the block (app), the event (remote) and the last synced state (base).
/// Per field: whichever side changed since the last sync wins; when both changed, the app wins.
/// Without a base (first link) the app wins everything.
public enum EventMerge {
    public struct Result: Equatable, Sendable {
        public var fields: EventFields
        public var updatesApp: Bool
        public var updatesRemote: Bool
    }

    public static func merge(app: EventFields, remote: EventFields, base: EventFields?) -> Result {
        guard let base else {
            return Result(fields: app, updatesApp: false, updatesRemote: app != remote)
        }
        func pick<Value: Equatable>(_ key: KeyPath<EventFields, Value>) -> Value {
            app[keyPath: key] != base[keyPath: key] ? app[keyPath: key] : remote[keyPath: key]
        }
        // Start and end move together: a moved event keeps its length from the side that moved it.
        let timesChanged = app.start != base.start || app.end != base.end || app.isAllDay != base.isAllDay
        let times = timesChanged ? (app.start, app.end, app.isAllDay) : (remote.start, remote.end, remote.isAllDay)
        let fields = EventFields(
            title: pick(\.title), notes: pick(\.notes), location: pick(\.location),
            start: times.0, end: times.1, isAllDay: times.2,
            recurrence: pick(\.recurrence), exceptions: pick(\.exceptions))
        return Result(fields: fields, updatesApp: fields != app, updatesRemote: fields != remote)
    }
}

public enum EventSchedule {
    /// Every day a series hits, from its first day through `until`. A one-off event has none.
    /// Capped at `limit` days so a mistyped year can't loop for long.
    public static func days(start: Date, recurrence: EventRepeat?, calendar: Calendar = .current, limit: Int = 3 * 366) -> [EventDay] {
        guard let recurrence else { return [] }
        let weekdays = Set(recurrence.weekdays)
        let last = recurrence.until.date(calendar: calendar)
        var day = calendar.startOfDay(for: start)
        var result: [EventDay] = []
        var steps = 0
        while day <= last, steps < limit {
            if weekdays.contains(calendar.component(.weekday, from: day)) { result.append(EventDay(day, calendar: calendar)) }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
            steps += 1
        }
        return result
    }

    /// The first day a series really happens. Classes are anchored on the semester's first day, which is often
    /// not one of their weekdays; Calendar would show an extra class there.
    public static func firstDay(start: Date, recurrence: EventRepeat?, calendar: Calendar = .current) -> EventDay {
        days(start: start, recurrence: recurrence, calendar: calendar, limit: 7).first ?? EventDay(start, calendar: calendar)
    }

    /// Exceptions that matter: only days the series would actually hit.
    public static func exceptions(_ days: some Sequence<EventDay>, start: Date, recurrence: EventRepeat?, calendar: Calendar = .current) -> [EventDay] {
        let hits = Set(self.days(start: start, recurrence: recurrence, calendar: calendar))
        return Set(days).intersection(hits).sorted()
    }

    /// Days of a series with no occurrence in Calendar: occurrences deleted there (or by the app).
    /// `present` are the days Calendar returned occurrences for, over the whole series.
    public static func missingDays(start: Date, recurrence: EventRepeat?, present: some Sequence<EventDay>, calendar: Calendar = .current) -> [EventDay] {
        let present = Set(present)
        return days(start: start, recurrence: recurrence, calendar: calendar).filter { !present.contains($0) }
    }
}
