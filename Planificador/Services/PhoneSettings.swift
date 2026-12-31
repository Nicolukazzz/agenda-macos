import Foundation

/// What goes to the iPhone without asking each time (Settings → iPhone). All of it travels through the
/// user's own iCloud, in Reminders and Calendar.
enum PhoneSettings {
    static let tasksKey = "phone.sendsNewTasks"
    static let eventsKey = "phone.sendsNewEvents"
    static let classesKey = "phone.sendsClasses"
    static let briefKey = "phone.morningBrief"
    static let briefMinutesKey = "phone.morningBriefMinutes"
    static let reviewKey = "phone.weeklyReview"

    static let defaultBriefMinutes = 6 * 60 + 30
    static let reviewMinutes = 18 * 60

    /// New tasks start with "Create reminder" on.
    static var sendsTasks: Bool { flag(tasksKey) }
    /// New events and work blocks start with "Add to iPhone Calendar" on.
    static var sendsEvents: Bool { flag(eventsKey) }
    /// The class timetable shows in the iPhone's calendar.
    static var sendsClasses: Bool { flag(classesKey) }
    /// Time of the morning summary, in minutes; nil when it's off.
    static var briefMinutes: Int? {
        flag(briefKey) ? (UserDefaults.standard.object(forKey: briefMinutesKey) as? Int ?? defaultBriefMinutes) : nil
    }
    static var weeklyReviewMinutes: Int? { flag(reviewKey) ? reviewMinutes : nil }

    private static func flag(_ key: String) -> Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
}
