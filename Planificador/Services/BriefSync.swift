import AgendaCore
import AppKit
import EventKit
import Foundation
import OSLog
import SwiftData

/// The morning summary and the Sunday review, as events with an alert in their own "Agenda Brief" calendar,
/// so the iPhone rings even with the Mac asleep. One way: written a week ahead and refreshed on every sync.
/// Only events carrying our `agenda://brief/…` or `agenda://review/…` link are ever touched.
extension CalendarSync {
    private static let briefCalendarKey = "calendar.briefCalendarID"
    private static let briefCalendarTitle = "Agenda Brief"

    func syncBrief() {
        guard let context, let semester, access == .granted else { return }
        do {
            let now = Date.now
            let entries = plan(context, semester: semester, now: now)
            guard let target = try managedCalendar(
                titled: Self.briefCalendarTitle, key: Self.briefCalendarKey, color: .systemOrange, creating: !entries.isEmpty)
            else { return }

            let today = math.startOfDay(now)
            let window = store.predicateForEvents(
                withStart: math.add(days: -30, to: today), end: math.add(days: DailyBrief.horizonDays + 2, to: today), calendars: [target])
            var wanted = Dictionary(uniqueKeysWithValues: entries.map { ($0.key, $0) })
            var changed = false
            for event in store.events(matching: window) {
                guard let key = Self.briefKey(of: event) else { continue }
                if let entry = wanted.removeValue(forKey: key) {
                    let end = entry.start.addingTimeInterval(600)
                    guard event.title != entry.title || (event.notes ?? "") != entry.notes || event.startDate != entry.start || event.endDate != end else { continue }
                    fill(event, with: entry)
                    try store.save(event, span: .thisEvent, commit: false)
                    changed = true
                } else if event.startDate > now || event.startDate < today {
                    // No longer needed, or from a day that's over. This morning's stays readable until midnight.
                    try store.remove(event, span: .thisEvent, commit: false)
                    changed = true
                }
            }
            for entry in entries where wanted[entry.key] != nil {
                let event = EKEvent(eventStore: store)
                event.calendar = target
                event.url = URL(string: "agenda://\(entry.key)")
                fill(event, with: entry)
                try store.save(event, span: .thisEvent, commit: false)
                changed = true
            }
            if changed { try store.commit() }
        } catch {
            store.reset()
            lastError = error.localizedDescription
            Self.log.error("Brief sync failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private static func briefKey(of event: EKEvent) -> String? {
        guard let url = event.url, url.scheme == "agenda", let host = url.host(), ["brief", "review"].contains(host) else { return nil }
        return host + url.path()
    }

    private func fill(_ event: EKEvent, with entry: DailyBrief.Entry) {
        event.title = entry.title
        event.notes = entry.notes.isEmpty ? nil : entry.notes
        event.startDate = entry.start
        event.endDate = entry.start.addingTimeInterval(600)
        event.availability = .free
        event.alarms = [EKAlarm(relativeOffset: 0)]
    }

    private func plan(_ context: ModelContext, semester: Semester, now: Date) -> [DailyBrief.Entry] {
        let brief = PhoneSettings.briefMinutes, review = PhoneSettings.weeklyReviewMinutes
        guard brief != nil || review != nil else { return [] }
        let start = math.startOfDay(now)
        let interval = DateInterval(start: start, end: math.add(days: DailyBrief.horizonDays, to: start))
        let blocks = (try? context.fetch(FetchDescriptor<Block>())) ?? []
        let items = CalendarFeed.items(for: blocks, in: interval, breaks: semester.breaks, math: math).map {
            DailyBrief.Item(title: $0.block.title, location: $0.block.location, start: $0.start, isAllDay: $0.isAllDay, isClass: $0.block.isClassSchedule)
        }
        let open = (try? context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { !$0.isDone }))) ?? []
        let dues = open.compactMap { task -> DailyBrief.Due? in
            // Same rule as the task lists: tasks of archived semesters stay out.
            if let area = task.area, area.semester?.isActive != true { return nil }
            return task.dueDate.map { DailyBrief.Due(title: task.title, due: $0, hasTime: task.dueHasTime) }
        }
        return DailyBrief.entries(items: items, dues: dues, briefMinutes: brief, reviewMinutes: review, now: now, math: math)
    }
}
