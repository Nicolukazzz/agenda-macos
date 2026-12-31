import Foundation
import Testing
@testable import AgendaCore

private let math: CalendarMath = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/Bogota")!
    return CalendarMath(calendar: calendar)
}()

private func date(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
    // January 2027: the 4th is a Monday, the 3rd and 10th are Sundays.
    math.calendar.date(from: DateComponents(year: 2027, month: 1, day: day, hour: hour, minute: minute))!
}

@Suite struct PhoneCaptureTests {
    let courses = [PhoneCapture.Course(tag: "so", name: "Sistemas Operativos"), .init(tag: "si", name: "Sistemas de la Informacion"),
                   .init(tag: "bd", name: "BD"), .init(tag: "teologia", name: "Teologia")]

    func read(_ text: String, hasDue: Bool = false) -> PhoneCapture.Result {
        PhoneCapture.read(text, hasDue: hasDue, courses: courses, capturedAt: date(4, 10), math: math)
    }

    @Test func explicitTagIsFiled() {
        let result = read("Taller #so viernes !")
        #expect(result == .init(title: "Taller", tag: "so", dueDate: date(8), hasTime: false, priority: 1, needsReview: false))
    }

    @Test func spokenTag() {
        #expect(read("taller hashtag so").tag == "so")
        #expect(read("taller numeral SO mañana").title == "taller")
    }

    @Test func tomorrowCountsFromCapture() {
        #expect(read("Quiz #bd mañana").dueDate == date(5))
    }

    @Test func dateWordsStayWhenSiriSetTheDate() {
        let result = read("Estudiar para el viernes #bd", hasDue: true)
        #expect(result.title == "Estudiar para el viernes")
        #expect(result.dueDate == nil && !result.needsReview)
    }

    @Test func mentionedCourseIsOnlyASuggestion() {
        #expect(read("Taller de sistemas operativos", hasDue: true).tag == "so")
        #expect(read("Leer BD", hasDue: true).needsReview)
        #expect(read("Leer teología", hasDue: true).tag == "teologia")
    }

    @Test func ordinaryWordsAreNotCourses() {
        #expect(read("Si llueve llevar paraguas").tag == nil)
        #expect(read("si puedo, lavar ropa").tag == nil)
        #expect(read("SI PUEDO IR").tag == nil)
    }

    @Test func plainTasksAlwaysWaitForReview() {
        #expect(read("Comprar leche", hasDue: true).needsReview)
        #expect(read("Comprar leche").title == "Comprar leche")
        #expect(read("Comprar leche").needsReview)
        #expect(read("Comprar leche mañana").needsReview)
    }

    @Test func textIsNeverLost() {
        #expect(read("viernes").title == "viernes")
        #expect(read("#so viernes").title == "Sistemas Operativos")
        #expect(read("Ver #serie").title == "Ver #serie")
    }
}

@Suite struct DailyBriefTests {
    let items = [DailyBrief.Item(title: "BD", location: "204", start: date(5, 11), isAllDay: false, isClass: true),
                 .init(title: "Dentist", location: "", start: date(5, 9), isAllDay: false, isClass: false)]
    let dues = [DailyBrief.Due(title: "Lab", due: date(5, 23, 59), hasTime: false), .init(title: "Essay", due: date(2, 23, 59), hasTime: false)]

    func entries(now: Date, brief: Int? = 390, review: Int? = nil) -> [DailyBrief.Entry] {
        DailyBrief.entries(items: items, dues: dues, briefMinutes: brief, reviewMinutes: review, now: now, math: math)
    }

    @Test func countsInTitleNamesInNotes() {
        let result = entries(now: date(4, 12))
        #expect(result.count == 1)
        #expect(result[0].key == "brief/2027-01-05")
        #expect(result[0].title == "Today: 1 class · 1 event · 1 due · 1 overdue")
        #expect(result[0].notes == "9:00  Dentist\n11:00  BD (204)\n\nDue\n• Lab\n\nOverdue\n• Essay")
        #expect(result[0].start == date(5, 6, 30))
    }

    @Test func overdueOnlyInTheNextBrief() {
        let result = entries(now: date(4, 5))
        #expect(result.map(\.title) == ["Today: 1 overdue", "Today: 1 class · 1 event · 1 due"])
    }

    @Test func emptyDaysAndPastTimesAreSkipped() {
        #expect(entries(now: date(5, 7)).map(\.key) == ["brief/2027-01-06"]) // only what is overdue
        #expect(entries(now: date(4, 12), brief: nil).isEmpty)
    }

    @Test func reviewOnSundays() {
        #expect(entries(now: date(4, 12), brief: nil, review: 18 * 60).map(\.key) == ["review/2027-01-10"])
        #expect(entries(now: date(3, 19), brief: nil, review: 18 * 60).isEmpty)
    }

    @Test func classSeriesStartsOnItsFirstRealDay() {
        let rule = EventRepeat(weekdays: [3, 5], until: EventDay(year: 2027, month: 5, day: 28))
        #expect(EventSchedule.firstDay(start: date(4, 7), recurrence: rule, calendar: math.calendar) == EventDay(year: 2027, month: 1, day: 5))
        #expect(EventSchedule.firstDay(start: date(4, 7), recurrence: nil, calendar: math.calendar) == EventDay(year: 2027, month: 1, day: 4))
    }
}
