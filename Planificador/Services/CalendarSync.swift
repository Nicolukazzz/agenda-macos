import AgendaCore
import AppKit
import EventKit
import Foundation
import Observation
import OSLog
import SwiftData

/// Keeps events marked "Add to iPhone Calendar" in step with an "Agenda" calendar in Apple Calendar,
/// which iCloud syncs to the iPhone (where its alerts ring at the event's time).
///
/// - Events with the option on get an event in the "Agenda" calendar, with an alert at the start time.
///   Repeating events go over as one repeating series, not one event per day.
/// - Edits flow both ways (three-way merge against the last synced state, the app wins a tie):
///   title, notes, location, day and time, all day, repetition and its last day.
/// - Deleting one day of a series (either side) skips that day on the other side.
/// - Turning the option off, or deleting the event, removes it from Calendar.
/// - Deleting the event on the iPhone deletes it here.
/// - Events created in the "Agenda" calendar on the iPhone are pulled in as new events.
///
/// - The class timetable goes too when Settings → iPhone says so. Classes belong to the app: deleting a whole
///   class on the iPhone only takes it off the iPhone (cancelling one day still comes back here).
///
/// Runs only while the app is open: on launch, on every save, when Calendar changes and when the app
/// comes to the front.
@Observable
final class CalendarSync {
    enum Access { case notDetermined, granted, denied }

    private(set) var access: Access = CalendarSync.currentAccess()
    private(set) var lastSync: Date?
    var lastError: String?

    // Shared with the brief (`BriefSync.swift`).
    @ObservationIgnored let store = EKEventStore()
    @ObservationIgnored private(set) var context: ModelContext?
    @ObservationIgnored private(set) var semester: Semester?
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var isRunning = false
    @ObservationIgnored private var needsAnotherPass = false

    static let log = Logger(subsystem: "com.nicolas.agenda", category: "Calendar")
    private static let linkedKey = "calendar.linkedIDs"
    private static let removedKey = "calendar.removedIDs"
    private static let calendarKey = "calendar.agendaCalendarID"
    private static let calendarTitle = "Agenda"
    /// How far around today events made on the iPhone are looked for.
    private static let pullWindow: (past: Int, future: Int) = (30, 400)

    let math = CalendarMath()
    private var calendar: Calendar { math.calendar }

    private static func currentAccess() -> Access {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: .granted
        case .notDetermined: .notDetermined
        default: .denied
        }
    }

    func attach(_ context: ModelContext, semester: Semester) {
        guard !AppEnvironment.isPreview else { return }
        self.context = context
        self.semester = semester
        access = Self.currentAccess()
        schedule(delay: .zero)
    }

    /// Asks macOS for access the first time "Add to iPhone Calendar" is turned on.
    func requestAccess() async {
        guard access == .notDetermined else { return }
        var granted = false
        do {
            granted = try await store.requestFullAccessToEvents()
        } catch {
            Self.log.error("Calendar access request failed: \(error.localizedDescription, privacy: .public)")
        }
        // `authorizationStatus` can lag behind the answer until the app relaunches; trust the answer.
        access = granted ? .granted : Self.currentAccess()
        if access == .granted {
            store.reset()
            schedule(delay: .zero)
        }
    }

    /// Coalesces bursts (typing, autosave, our own writes) into one pass.
    func schedule(delay: Duration = .milliseconds(700)) {
        guard context != nil else { return }
        if access != .granted { access = Self.currentAccess() }
        guard access == .granted else { return }
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await run()
        }
    }

    private func run() async {
        if isRunning {
            needsAnotherPass = true
            return
        }
        isRunning = true
        defer { isRunning = false }
        repeat {
            needsAnotherPass = false
            syncOnce()
            syncBrief()
        } while needsAnotherPass
    }

    // MARK: Pass

    /// Marked by hand, or part of the active timetable while classes go to the iPhone. A class already there
    /// stays after the semester ends; one that ended before is never sent.
    private func belongsInCalendar(_ block: Block) -> Bool {
        if block.addsToCalendar { return true }
        guard PhoneSettings.sendsClasses, block.isClassSchedule, let semester, block.area?.semester === semester,
              let until = block.recurrence?.until else { return false }
        return block.eventID != nil || until >= math.startOfDay(.now)
    }

    private func syncOnce() {
        guard let context, access == .granted else { return }
        let blocks: [Block]
        do {
            blocks = try context.fetch(FetchDescriptor<Block>())
        } catch {
            lastError = error.localizedDescription
            Self.log.error("Calendar sync could not read events: \(error.localizedDescription, privacy: .public)")
            return
        }
        let wantsCalendar = blocks.contains(where: belongsInCalendar)

        let defaults = UserDefaults.standard
        let previouslyLinked = Set(defaults.stringArray(forKey: Self.linkedKey) ?? [])
        var removed = RemovedReminders(defaults.stringArray(forKey: Self.removedKey) ?? [])
        var deletedOnPhone: [Block] = []
        var storeChanged = false

        // Our own pulls must not land on the ⌘Z stack.
        let undo = context.undoManager
        undo?.disableUndoRegistration()
        defer { undo?.enableUndoRegistration() }

        do {
            // The calendar is only created once something needs it.
            let target = try agendaCalendar(creating: wantsCalendar)

            for block in blocks {
                if !belongsInCalendar(block) {
                    // Option turned off: the event goes away.
                    if let id = block.eventID {
                        if let event = event(for: block) {
                            try store.remove(event, span: .futureEvents, commit: false)
                            storeChanged = true
                        }
                        removed.insert(id)
                        block.clearEventLink()
                    }
                    continue
                }

                guard let id = block.eventID else {
                    if let target { try create(for: block, in: target) }
                    continue
                }

                if let event = event(for: block) {
                    if try merge(block, with: event) { storeChanged = true }
                } else if removed.contains(id) {
                    // The app removed it (e.g. the event came back with ⌘Z): make a fresh one.
                    block.clearEventLink()
                    needsAnotherPass = true
                } else if let calendarID = block.eventCalendarID, store.calendar(withIdentifier: calendarID) != nil,
                          block.addsToCalendar || !block.isClassSchedule {
                    deletedOnPhone.append(block)
                }
                // Otherwise its calendar isn't available right now (iCloud signed out?): leave it alone.
            }

            let linkedCount = blocks.count { $0.eventID != nil }
            if !ReminderDeletionGuard.allows(deleting: deletedOnPhone.count, ofLinked: linkedCount) {
                Self.log.error("Skipped deleting \(deletedOnPhone.count) events: too many calendar events missing at once")
                deletedOnPhone = []
            }
            let phoneDeletedIDs = Set(deletedOnPhone.compactMap(\.eventID))
            let deleted = Set(deletedOnPhone.map(ObjectIdentifier.init))
            for block in deletedOnPhone { context.delete(block) }
            let live = blocks.filter { !deleted.contains(ObjectIdentifier($0)) }

            // Events deleted in the app: remove them from Calendar.
            let liveIDs = Set(live.compactMap(\.eventID))
            for id in previouslyLinked.subtracting(liveIDs).subtracting(phoneDeletedIDs) {
                if let event = store.calendarItem(withIdentifier: id) as? EKEvent {
                    try store.remove(event, span: .futureEvents, commit: false)
                    storeChanged = true
                }
                removed.insert(id)
            }

            // Events made on the iPhone in the "Agenda" calendar become events here.
            var pulledIDs: [String] = []
            if let target {
                for event in newRemoteEvents(in: target) {
                    let id = event.calendarItemIdentifier
                    guard !liveIDs.contains(id), !previouslyLinked.contains(id), !removed.contains(id) else { continue }
                    let fields = fields(of: event, base: nil)
                    let block = Block(title: fields.title.isEmpty ? "Event" : fields.title, start: fields.start, end: fields.end)
                    apply(fields, to: block)
                    block.addsToCalendar = true
                    link(block, to: event, fields: fields)
                    context.insert(block)
                    pulledIDs.append(id)
                }
            }

            if storeChanged { try store.commit() }
            if context.hasChanges { try context.save() }

            defaults.set(live.compactMap(\.eventID) + pulledIDs, forKey: Self.linkedKey)
            defaults.set(removed.ids, forKey: Self.removedKey)
            lastSync = .now
            lastError = nil
        } catch {
            store.reset()
            lastError = error.localizedDescription
            Self.log.error("Calendar sync failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: EventKit

    /// The "Agenda" calendar, in the same account as the default calendar (iCloud, so it reaches the iPhone).
    private func agendaCalendar(creating: Bool) throws -> EKCalendar? {
        try managedCalendar(titled: Self.calendarTitle, key: Self.calendarKey, color: .systemIndigo, creating: creating)
    }

    /// One of the app's own calendars, found by its saved identifier or its title, created when asked to.
    func managedCalendar(titled title: String, key: String, color: NSColor, creating: Bool) throws -> EKCalendar? {
        let defaults = UserDefaults.standard
        if let id = defaults.string(forKey: key), let found = store.calendar(withIdentifier: id) {
            return found
        }
        let writable = store.calendars(for: .event).filter(\.allowsContentModifications)
        if let found = writable.first(where: { $0.title == title }) {
            defaults.set(found.calendarIdentifier, forKey: key)
            return found
        }
        guard creating else { return nil }
        // iCloud first (it reaches the iPhone); Google and Exchange accounts refuse new calendars, so each
        // candidate is tried in turn.
        let sources = store.sources
        let iCloud = sources.filter { $0.sourceType == .calDAV && $0.title.lowercased().contains("icloud") }
        let fallback = [store.defaultCalendarForNewEvents?.source].compactMap { $0 }
            + sources.filter { $0.sourceType == .calDAV }
        var tried = Set<String>()
        var lastError: Error?
        for source in iCloud + fallback where tried.insert(source.sourceIdentifier).inserted {
            let created = EKCalendar(for: .event, eventStore: store)
            created.title = title
            created.source = source
            created.cgColor = color.cgColor
            do {
                try store.saveCalendar(created, commit: true)
            } catch {
                lastError = error
                Self.log.error("Could not create the \(title, privacy: .public) calendar in \(source.title, privacy: .public): \(error.localizedDescription, privacy: .public)")
                continue
            }
            defaults.set(created.calendarIdentifier, forKey: key)
            Self.log.info("Created the \(title, privacy: .public) calendar in \(source.title, privacy: .public)")
            return created
        }
        throw lastError ?? CalendarError.noAccount
    }

    enum CalendarError: LocalizedError {
        case noAccount
        var errorDescription: String? { "No calendar account that syncs to the iPhone (sign in to iCloud Calendar)." }
    }

    /// The linked event; for a series, its first occurrence (which stands for the whole series).
    private func event(for block: Block) -> EKEvent? {
        if let id = block.eventID, let event = store.calendarItem(withIdentifier: id) as? EKEvent {
            return event
        }
        // iCloud can re-identify items after a full sync; the external id survives it.
        guard let external = block.eventExternalID else { return nil }
        let event = store.calendarItems(withExternalIdentifier: external).compactMap { $0 as? EKEvent }.first
        if let event { block.eventID = event.calendarItemIdentifier }
        return event
    }

    /// Every occurrence of a series that Calendar still has, from its first day through its last.
    private func occurrences(of event: EKEvent, recurrence: EventRepeat) -> [EKEvent] {
        guard let calendar = event.calendar else { return [] }
        let start = math.startOfDay(event.startDate)
        let last = math.add(days: 1, to: recurrence.until.date(calendar: self.calendar))
        let id = event.calendarItemIdentifier
        var result: [EKEvent] = []
        // EventKit answers at most ~4 years per query; series here are far shorter, but stay safe.
        var from = start
        while from < last {
            let to = min(last, math.add(days: 365, to: from))
            let predicate = store.predicateForEvents(withStart: from, end: to, calendars: [calendar])
            result += store.events(matching: predicate).filter { $0.calendarItemIdentifier == id }
            from = to
        }
        return result
    }

    /// One event per series in the "Agenda" calendar around today.
    private func newRemoteEvents(in target: EKCalendar) -> [EKEvent] {
        let start = math.add(days: -Self.pullWindow.past, to: math.startOfDay(.now))
        let end = math.add(days: Self.pullWindow.future, to: start)
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: [target])
        var seen = Set<String>()
        var result: [EKEvent] = []
        for occurrence in store.events(matching: predicate) where seen.insert(occurrence.calendarItemIdentifier).inserted {
            if let first = store.calendarItem(withIdentifier: occurrence.calendarItemIdentifier) as? EKEvent {
                result.append(first)
            }
        }
        return result
    }

    private func create(for block: Block, in target: EKCalendar) throws {
        let event = EKEvent(eventStore: store)
        event.calendar = target
        let fields = fields(of: block)
        apply(fields, to: event, timesChanged: true, recurrenceChanged: true)
        if block.isClassSchedule {
            // Time to walk there: the same lead as the Mac's class alerts.
            event.alarms = [EKAlarm(relativeOffset: TimeInterval(-ClassAlerts.leadMinutes * 60))]
        }
        // Committed right away so the identifiers are final before they're stored.
        try store.save(event, span: .futureEvents, commit: true)
        if try removeOccurrences(on: fields.exceptions, of: event, recurrence: fields.recurrence) {
            try store.commit()
        }
        link(block, to: event, fields: fields)
    }

    /// Returns true when the event was changed (needs a commit).
    private func merge(_ block: Block, with event: EKEvent) throws -> Bool {
        let base = block.eventFieldsSnapshot
        let remote = fields(of: event, base: base)
        let result = EventMerge.merge(app: fields(of: block), remote: remote, base: base)
        if result.updatesApp { apply(result.fields, to: block) }
        var changed = false
        if result.updatesRemote {
            let timesChanged = result.fields.start != remote.start || result.fields.end != remote.end || result.fields.isAllDay != remote.isAllDay
            let recurrenceChanged = result.fields.recurrence != remote.recurrence
            let core = (result.fields.title, result.fields.notes, result.fields.location) != (remote.title, remote.notes, remote.location)
            if core || timesChanged || recurrenceChanged {
                apply(result.fields, to: event, timesChanged: timesChanged, recurrenceChanged: recurrenceChanged)
                try store.save(event, span: .futureEvents, commit: false)
                changed = true
            }
            // Days skipped in the app disappear from Calendar. (Calendar can't bring back a deleted day.)
            let newlySkipped = Set(result.fields.exceptions).subtracting(remote.exceptions)
            if try removeOccurrences(on: Array(newlySkipped), of: event, recurrence: result.fields.recurrence) { changed = true }
        }
        let synced = result.fields
        if block.eventFieldsSnapshot != synced { block.eventFieldsSnapshot = synced }
        if block.eventCalendarID != event.calendar?.calendarIdentifier { block.eventCalendarID = event.calendar?.calendarIdentifier }
        if block.eventExternalID != event.calendarItemExternalIdentifier { block.eventExternalID = event.calendarItemExternalIdentifier }
        return changed
    }

    /// Deletes single days of a series. Returns true when something was removed.
    private func removeOccurrences(on days: [EventDay], of event: EKEvent, recurrence: EventRepeat?) throws -> Bool {
        guard let recurrence, !days.isEmpty else { return false }
        let wanted = Set(days)
        var removedAny = false
        for occurrence in occurrences(of: event, recurrence: recurrence)
        where wanted.contains(EventDay(occurrence.occurrenceDate ?? occurrence.startDate, calendar: calendar)) {
            try store.remove(occurrence, span: .thisEvent, commit: false)
            removedAny = true
        }
        return removedAny
    }

    private func link(_ block: Block, to event: EKEvent, fields: EventFields) {
        block.eventID = event.calendarItemIdentifier
        block.eventExternalID = event.calendarItemExternalIdentifier
        block.eventCalendarID = event.calendar?.calendarIdentifier
        block.eventFieldsSnapshot = fields
    }

    // MARK: Field mapping

    /// Semester breaks a class skips, as days.
    private func breakDays(for block: Block) -> Set<EventDay> {
        guard block.isClassSchedule, let breaks = semester?.breaks, let rule = block.recurrence else { return [] }
        var days = Set<EventDay>()
        for interval in breaks {
            var day = math.startOfDay(interval.start)
            while day < interval.end, day <= rule.until {
                days.insert(EventDay(day, calendar: calendar))
                day = math.add(days: 1, to: day)
            }
        }
        return days
    }

    private func fields(of block: Block) -> EventFields {
        let recurrence = block.recurrence.map { EventRepeat(weekdays: $0.weekdays, until: EventDay($0.until, calendar: calendar)) }
        var start = block.start
        if block.isClassSchedule {
            let first = EventSchedule.firstDay(start: start, recurrence: recurrence, calendar: calendar)
            start = math.date(first.date(calendar: calendar), keepingTimeOf: start)
        }
        let end = start.addingTimeInterval(block.end.timeIntervalSince(block.start))
        let skipped = block.exceptionDates.map { EventDay($0, calendar: calendar) } + breakDays(for: block)
        return EventFields(
            title: block.title, notes: block.notes, location: block.location,
            start: start, end: end, isAllDay: block.isAllDay, recurrence: recurrence,
            exceptions: EventSchedule.exceptions(skipped, start: start, recurrence: recurrence, calendar: calendar))
    }

    /// `base` stands in for a repetition the app can't hold (monthly, every other week…): that's left as it was.
    private func fields(of event: EKEvent, base: EventFields?) -> EventFields {
        let start: Date = event.startDate
        let end: Date = event.isAllDay
            // Calendar ends all-day events at 23:59:59 of their last day; the app at the next midnight.
            ? math.add(days: 1, to: math.startOfDay(event.endDate))
            : event.endDate
        var recurrence: EventRepeat?
        var exceptions: [EventDay] = []
        if let rule = event.recurrenceRules?.first {
            if let mapped = repeatFrom(rule, start: start) {
                recurrence = mapped
                let present = occurrences(of: event, recurrence: mapped)
                    .map { EventDay($0.occurrenceDate ?? $0.startDate, calendar: calendar) }
                exceptions = EventSchedule.missingDays(start: start, recurrence: mapped, present: present, calendar: calendar)
            } else {
                recurrence = base?.recurrence
                exceptions = base?.exceptions ?? []
            }
        }
        return EventFields(
            title: event.title ?? "", notes: event.notes ?? "", location: event.location ?? "",
            start: start, end: end, isAllDay: event.isAllDay, recurrence: recurrence, exceptions: exceptions)
    }

    /// Calendar's rule in the app's shape: daily, or weekly on some weekdays. Nil when it doesn't fit.
    private func repeatFrom(_ rule: EKRecurrenceRule, start: Date) -> EventRepeat? {
        guard rule.interval == 1 else { return nil }
        let weekdays: [Int]
        switch rule.frequency {
        case .daily:
            guard rule.daysOfTheWeek == nil else { return nil }
            weekdays = Array(1...7)
        case .weekly:
            if let days = rule.daysOfTheWeek, !days.isEmpty {
                guard days.allSatisfy({ $0.weekNumber == 0 }) else { return nil }
                weekdays = days.map(\.dayOfTheWeek.rawValue)
            } else {
                weekdays = [calendar.component(.weekday, from: start)]
            }
        default:
            return nil
        }
        let until: EventDay
        if let endDate = rule.recurrenceEnd?.endDate {
            until = EventDay(endDate, calendar: calendar)
        } else if let count = rule.recurrenceEnd?.occurrenceCount, count > 0 {
            // "After N times": the day of the Nth occurrence.
            let open = EventRepeat(weekdays: weekdays, until: EventDay(math.add(days: count * 7 + 7, to: start), calendar: calendar))
            let days = EventSchedule.days(start: start, recurrence: open, calendar: calendar)
            guard let last = days.prefix(count).last else { return nil }
            until = last
        } else {
            // "Never" ends: the app needs a last day, so a year out.
            until = EventDay(math.add(days: 365, to: start), calendar: calendar)
        }
        return EventRepeat(weekdays: weekdays, until: until)
    }

    private func rule(for recurrence: EventRepeat) -> EKRecurrenceRule {
        let lastMoment = math.add(days: 1, to: recurrence.until.date(calendar: calendar)).addingTimeInterval(-60)
        let end = EKRecurrenceEnd(end: lastMoment)
        if recurrence.isDaily {
            return EKRecurrenceRule(recurrenceWith: .daily, interval: 1, end: end)
        }
        let days = recurrence.weekdays.compactMap(EKWeekday.init(rawValue:)).map { EKRecurrenceDayOfWeek($0) }
        return EKRecurrenceRule(recurrenceWith: .weekly, interval: 1, daysOfTheWeek: days, daysOfTheMonth: nil,
                                monthsOfTheYear: nil, weeksOfTheYear: nil, daysOfTheYear: nil, setPositions: nil, end: end)
    }

    private func apply(_ fields: EventFields, to block: Block) {
        if block.title != fields.title, !fields.title.isEmpty { block.title = fields.title }
        if block.notes != fields.notes { block.notes = fields.notes }
        if block.location != fields.location { block.location = fields.location }
        if block.start != fields.start { block.start = fields.start }
        if block.end != fields.end { block.end = fields.end }
        if block.isAllDay != fields.isAllDay { block.isAllDay = fields.isAllDay }
        let recurrence = fields.recurrence.map { WeeklyRecurrence(weekdays: Set($0.weekdays), until: $0.until.date(calendar: calendar)) }
        if block.recurrence?.weekdays != recurrence?.weekdays
            || block.recurrence.map({ EventDay($0.until, calendar: calendar) }) != fields.recurrence?.until {
            block.recurrence = recurrence
        }
        // Skipped days the app already knows (and breaks) stay; days deleted on the iPhone are added.
        let breaks = breakDays(for: block)
        let known = Set(block.exceptionDates.map { EventDay($0, calendar: calendar) })
        let wanted = Set(fields.exceptions).subtracting(breaks)
        let inSeries = Set(EventSchedule.days(start: fields.start, recurrence: fields.recurrence, calendar: calendar))
        // Days the app skips inside the series that the merged state no longer skips were brought back here.
        let kept = known.filter { !inSeries.contains($0) || wanted.contains($0) }
        let merged = kept.union(wanted)
        if merged != known {
            block.exceptionDates = merged.sorted().map { $0.date(calendar: calendar) }
        }
    }

    private func apply(_ fields: EventFields, to event: EKEvent, timesChanged: Bool, recurrenceChanged: Bool) {
        event.title = fields.title
        event.notes = fields.notes.isEmpty ? nil : fields.notes
        event.location = fields.location.isEmpty ? nil : fields.location
        if timesChanged {
            let wasAllDay = event.isAllDay
            event.isAllDay = fields.isAllDay
            event.startDate = fields.start
            event.endDate = fields.isAllDay ? fields.end.addingTimeInterval(-1) : fields.end
            // An alert at the start time, so the iPhone rings. Set when the event is made or turns into a timed one;
            // otherwise alerts changed on the iPhone are left alone.
            if !fields.isAllDay, wasAllDay || event.alarms?.isEmpty != false {
                event.alarms = [EKAlarm(relativeOffset: 0)]
            } else if fields.isAllDay, !wasAllDay {
                event.alarms = nil
            }
        }
        if recurrenceChanged {
            event.recurrenceRules = fields.recurrence.map { [rule(for: $0)] }
        }
    }
}
