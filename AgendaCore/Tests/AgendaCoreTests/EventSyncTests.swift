import Foundation
import Testing
@testable import AgendaCore

struct EventSyncTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Bogota")!
        return calendar
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func fields(title: String = "Pill", start: Date? = nil, end: Date? = nil, recurrence: EventRepeat? = nil, exceptions: [EventDay] = []) -> EventFields {
        let start = start ?? date(2026, 12, 18, 8)
        return EventFields(title: title, notes: "", location: "", start: start, end: end ?? start.addingTimeInterval(900),
                           isAllDay: false, recurrence: recurrence, exceptions: exceptions)
    }

    private let daily = EventRepeat(weekdays: 1...7, until: EventDay(year: 2027, month: 1, day: 6))

    @Test func firstLinkPushesApp() {
        let app = fields(recurrence: daily)
        let result = EventMerge.merge(app: app, remote: fields(title: ""), base: nil)
        #expect(result.fields == app)
        #expect(!result.updatesApp)
        #expect(result.updatesRemote)
    }

    @Test func timeMovedOnPhonePullsIntoApp() {
        let base = fields(recurrence: daily)
        let remote = fields(start: date(2026, 12, 18, 9), recurrence: daily)
        let result = EventMerge.merge(app: base, remote: remote, base: base)
        #expect(result.fields.start == date(2026, 12, 18, 9))
        #expect(result.fields.end == date(2026, 12, 18, 9, 15))
        #expect(result.updatesApp)
        #expect(!result.updatesRemote)
    }

    @Test func editsOnBothSidesMergePerField() {
        let base = fields(recurrence: daily)
        let app = fields(title: "Sertraline", recurrence: daily)
        let remote = fields(recurrence: daily, exceptions: [EventDay(year: 2026, month: 12, day: 25)])
        let result = EventMerge.merge(app: app, remote: remote, base: base)
        #expect(result.fields.title == "Sertraline")
        #expect(result.fields.exceptions == [EventDay(year: 2026, month: 12, day: 25)])
        #expect(result.updatesApp)
        #expect(result.updatesRemote)
    }

    @Test func appWinsWhenBothMoveTheTime() {
        let base = fields()
        let app = fields(start: date(2026, 12, 18, 10))
        let remote = fields(start: date(2026, 12, 18, 7))
        let result = EventMerge.merge(app: app, remote: remote, base: base)
        #expect(result.fields.start == date(2026, 12, 18, 10))
        #expect(!result.updatesApp)
        #expect(result.updatesRemote)
    }

    @Test func secondsDoNotCountAsChanges() {
        let a = fields(start: date(2026, 12, 18, 8).addingTimeInterval(0.4))
        let b = fields(start: date(2026, 12, 18, 8))
        #expect(a == b)
    }

    @Test func dailySeriesHitsEveryDayThroughUntil() {
        let days = EventSchedule.days(start: date(2026, 12, 18, 8), recurrence: daily, calendar: calendar)
        #expect(days.count == 20)
        #expect(days.first == EventDay(year: 2026, month: 12, day: 18))
        #expect(days.last == EventDay(year: 2027, month: 1, day: 6))
    }

    @Test func weeklySeriesHitsOnlyItsWeekdays() {
        // Mondays and Wednesdays (2, 4) from Friday Dec 18 through Dec 31.
        let rule = EventRepeat(weekdays: [4, 2], until: EventDay(year: 2026, month: 12, day: 31))
        let days = EventSchedule.days(start: date(2026, 12, 18, 8), recurrence: rule, calendar: calendar)
        #expect(days.map(\.day) == [21, 23, 28, 30])
        #expect(rule.weekdays == [2, 4])
        #expect(!rule.isDaily)
    }

    @Test func oneOffEventHasNoDays() {
        #expect(EventSchedule.days(start: date(2026, 12, 18), recurrence: nil, calendar: calendar).isEmpty)
    }

    @Test func missingDaysAreTheDeletedOccurrences() {
        let rule = EventRepeat(weekdays: 1...7, until: EventDay(year: 2026, month: 12, day: 21))
        let present = [18, 19, 21].map { EventDay(year: 2026, month: 12, day: $0) }
        let missing = EventSchedule.missingDays(start: date(2026, 12, 18, 8), recurrence: rule, present: present, calendar: calendar)
        #expect(missing == [EventDay(year: 2026, month: 12, day: 20)])
    }

    @Test func exceptionsOutsideTheSeriesAreDropped() {
        let rule = EventRepeat(weekdays: [2], until: EventDay(year: 2026, month: 12, day: 31))
        let kept = EventSchedule.exceptions(
            [EventDay(year: 2026, month: 12, day: 21), EventDay(year: 2026, month: 12, day: 22), EventDay(year: 2027, month: 1, day: 4)],
            start: date(2026, 12, 18, 8), recurrence: rule, calendar: calendar)
        #expect(kept == [EventDay(year: 2026, month: 12, day: 21)])
    }

    @Test func dayRoundTripsThroughDate() {
        let day = EventDay(year: 2027, month: 1, day: 6)
        #expect(EventDay(day.date(calendar: calendar), calendar: calendar) == day)
        #expect(EventDay(year: 2026, month: 12, day: 31) < day)
    }
}
