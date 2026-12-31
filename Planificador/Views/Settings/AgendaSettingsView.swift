import AgendaCore
import AppKit
import KeyboardShortcuts
import SwiftData
import SwiftUI

/// App settings (⌘,): classes folder, week view hours, backups.
struct AgendaSettingsView: View {
    @Environment(AppState.self) private var appState
    @AppStorage("weekFirstHour") private var firstHour = 6
    @AppStorage("weekLastHour") private var lastHour = 23
    @AppStorage(MoneySettings.rateKey) private var copPerUSD = MoneySettings.defaultRate
    @AppStorage(ClassAlerts.enabledKey) private var classAlerts = false
    @AppStorage(ClassAlerts.leadKey) private var classAlertLead = ClassAlerts.defaultLead
    @AppStorage(PhoneSettings.tasksKey) private var phoneTasks = true
    @AppStorage(PhoneSettings.eventsKey) private var phoneEvents = true
    @AppStorage(PhoneSettings.classesKey) private var phoneClasses = true
    @AppStorage(PhoneSettings.briefKey) private var phoneBrief = true
    @AppStorage(PhoneSettings.briefMinutesKey) private var phoneBriefMinutes = PhoneSettings.defaultBriefMinutes
    @AppStorage(PhoneSettings.reviewKey) private var phoneReview = true
    @State private var classAlertsDenied = false

    var body: some View {
        PageContent(maxWidth: 560) {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                SectionHeader("Classes Folder")
                Card {
                    CardRow(icon: "folder.fill", iconColor: .accentColor) {
                        Text(appState.classesRootPath).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button("Change…") {
                            if let url = chooseFolder(startingAt: appState.classesRootURL, prompt: "Use This Folder") {
                                appState.classesRootPath = url.path(percentEncoded: false)
                            }
                        }
                        .buttonStyle(.glass)
                    }
                    CardNote(text: "Holds one folder per semester (2026-1, 2026-2…), each with a folder per course.")
                }
            }

            phoneSection

            VStack(alignment: .leading, spacing: Theme.Space.s) {
                SectionHeader("Week View")
                Card {
                    CardRow(icon: "sunrise") {
                        Text("Day starts")
                        Spacer()
                        Stepper("\(firstHour):00", value: $firstHour, in: 0...(lastHour - 4))
                            .monospacedDigit()
                    }
                    CardDivider()
                    CardRow(icon: "moon") {
                        Text("Day ends")
                        Spacer()
                        Stepper("\(lastHour):00", value: $lastHour, in: (firstHour + 4)...24)
                            .monospacedDigit()
                    }
                }
            }

            VStack(alignment: .leading, spacing: Theme.Space.s) {
                SectionHeader("Class Alerts")
                Card {
                    CardRow(icon: "bell.badge", iconColor: classAlerts ? .accentColor : .secondary) {
                        CardToggle(title: "Notify me before each class", isOn: $classAlerts)
                    }
                    if classAlerts {
                        CardDivider()
                        CardRow(icon: "timer") {
                            Text("How early")
                            Spacer()
                            Stepper("\(classAlertLead) min", value: $classAlertLead, in: 5...60, step: 5)
                                .monospacedDigit()
                        }
                    }
                    CardNote(text: classAlertsDenied
                        ? "macOS isn’t letting Agenda notify. Allow it in System Settings → Notifications → Agenda, then turn this on again."
                        : "A notification with the course, the time and the room, from your timetable. Open Agenda at least every two weeks to keep them coming.")
                }
            }
            .onChange(of: classAlerts) {
                guard classAlerts else { return }
                Task {
                    classAlertsDenied = await !ClassAlerts.requestPermission()
                    if classAlertsDenied { classAlerts = false }
                }
            }

            VStack(alignment: .leading, spacing: Theme.Space.s) {
                SectionHeader("Tasks")
                Card {
                    CardRow(icon: "keyboard") {
                        Text("New task from anywhere")
                        Spacer()
                        KeyboardShortcuts.Recorder(for: .newTask)
                    }
                    CardNote(text: "Press it in any app to open Agenda's one-line New Task. Pick a combination nothing else uses, like ⌃⌥T.")
                }
            }

            VStack(alignment: .leading, spacing: Theme.Space.s) {
                SectionHeader("Money")
                Card {
                    CardRow(icon: "dollarsign.arrow.circlepath") {
                        Text("Pesos per dollar")
                        Spacer()
                        TextField("4000", value: $copPerUSD, format: .number.precision(.fractionLength(0...2)))
                            .multilineTextAlignment(.trailing)
                            .monospacedDigit()
                            .frame(width: 120)
                    }
                    CardNote(text: "Agenda is offline, so update this when the dollar moves. New entries save the rate of their day; past months keep theirs.")
                    CardDivider()
                    CardRow(icon: "keyboard") {
                        Text("Log expense from anywhere")
                        Spacer()
                        KeyboardShortcuts.Recorder(for: .logMoney)
                    }
                    CardNote(text: "Press it in any app to open Agenda's Add Expense form. Pick a combination nothing else uses, like ⌃⌥M.")
                }
            }

            VStack(alignment: .leading, spacing: Theme.Space.s) {
                SectionHeader("Reminders")
                Card {
                    CardRow(icon: "checklist", iconColor: appState.reminders.access == .granted ? .accentColor : .secondary) {
                        VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                            Text(remindersTitle)
                            Text(remindersDetail).font(Theme.Font.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        switch appState.reminders.access {
                        case .notDetermined:
                            Button("Allow Access") { Task { await appState.reminders.requestAccess() } }
                                .buttonStyle(.glass)
                        case .granted:
                            Button("Sync Now") { appState.reminders.schedule(delay: .zero) }
                                .buttonStyle(.glass)
                        case .denied:
                            Button("Open Settings") {
                                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                            .buttonStyle(.glass)
                        }
                    }
                    CardNote(text: "Tasks with “Create reminder” on go to your Reminders list and sync both ways. Open reminders made on the iPhone come in as tasks; deleting one there deletes the task here.")
                }
            }

            VStack(alignment: .leading, spacing: Theme.Space.s) {
                SectionHeader("Calendar")
                Card {
                    CardRow(icon: "iphone", iconColor: appState.calendarSync.access == .granted ? .accentColor : .secondary) {
                        VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                            Text(title(for: appState.calendarSync.access == .granted, denied: appState.calendarSync.access == .denied))
                            Text(detail(error: appState.calendarSync.lastError, last: appState.calendarSync.lastSync, denied: appState.calendarSync.access == .denied))
                                .font(Theme.Font.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        switch appState.calendarSync.access {
                        case .notDetermined:
                            Button("Allow Access") { Task { await appState.calendarSync.requestAccess() } }
                                .buttonStyle(.glass)
                        case .granted:
                            Button("Sync Now") { appState.calendarSync.schedule(delay: .zero) }
                                .buttonStyle(.glass)
                        case .denied:
                            Button("Open Settings") {
                                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                            .buttonStyle(.glass)
                        }
                    }
                    CardNote(text: "Events with “Add to iPhone Calendar” on go to an Agenda calendar in iCloud, with an alert at their start time, and sync both ways. Events added to that calendar on the iPhone come in here; deleting one there deletes it here.")
                }
            }

            VStack(alignment: .leading, spacing: Theme.Space.s) {
                SectionHeader("Backups")
                Card {
                    CardRow(icon: "clock.arrow.circlepath") {
                        VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                            Text("Daily, last 14 kept")
                            Text(latestText).font(Theme.Font.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Back Up Now") { appState.pendingCommand = .backUpNow }
                            .buttonStyle(.glass)
                        IconButton(title: "Show Backups in Finder", systemImage: "folder") {
                            let folder = BackupService.folder(classesRoot: appState.classesRootURL)
                            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                            NSWorkspace.shared.open(folder)
                        }
                    }
                    CardNote(text: "Saved in \(BackupService.folder(classesRoot: appState.classesRootURL).path(percentEncoded: false)). Notes are Markdown files in your course folders and aren’t part of backups.")
                }
            }
        }
        .frame(width: 600, height: 660)
    }

    private var phoneSection: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            SectionHeader("iPhone")
            Card {
                CardRow(icon: "checklist") { CardToggle(title: "Send new tasks to Reminders", isOn: $phoneTasks) }
                CardDivider()
                CardRow(icon: "calendar") { CardToggle(title: "Send new events to Calendar", isOn: $phoneEvents) }
                CardNote(text: "Each one can still be turned off in its own form.")
                CardDivider()
                CardRow(icon: "graduationcap") { CardToggle(title: "Show my classes in Calendar", isOn: $phoneClasses) }
                CardDivider()
                CardRow(icon: "sunrise") { CardToggle(title: "Morning summary", isOn: $phoneBrief) }
                if phoneBrief {
                    CardDivider()
                    CardRow(icon: "clock") {
                        Text("Summary time")
                        Spacer()
                        TimePill(time: briefTime, showsIcon: false)
                    }
                }
                CardDivider()
                CardRow(icon: "tray.full") { CardToggle(title: "Weekly review, Sundays at 18:00", isOn: $phoneReview) }
                CardNote(text: "Summaries are written a week ahead and ring on the iPhone even with the Mac off. Open Agenda now and then to keep them current.")
            }
        }
        .onChange(of: [phoneClasses, phoneBrief, phoneReview]) { appState.calendarSync.schedule() }
        .onChange(of: phoneBriefMinutes) { appState.calendarSync.schedule() }
    }

    private var briefTime: Binding<Date> {
        let math = CalendarMath()
        return Binding(get: { math.date(.now, atMinutes: phoneBriefMinutes) }, set: { phoneBriefMinutes = math.minutesIntoDay($0) })
    }

    private var remindersTitle: String {
        title(for: appState.reminders.access == .granted, denied: appState.reminders.access == .denied)
    }

    private var remindersDetail: String {
        detail(error: appState.reminders.lastError, last: appState.reminders.lastSync, denied: appState.reminders.access == .denied)
    }

    /// Shared by the Reminders and Calendar cards.
    private func title(for granted: Bool, denied: Bool) -> String {
        granted ? "Connected" : (denied ? "No access" : "Not connected")
    }

    private func detail(error: String?, last: Date?, denied: Bool) -> String {
        if let error { return "Last sync failed: \(error)" }
        if let last { return "Last sync: \(last.agenda(date: .omitted, time: .shortened))" }
        return denied ? "Allow Agenda in Privacy & Security" : "Syncs while Agenda is open"
    }

    private var latestText: String {
        guard let url = BackupService.latestBackup(classesRoot: appState.classesRootURL) else { return "No backups yet" }
        let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .now
        return "Last: \(date.agenda(date: .abbreviated, time: .shortened))"
    }
}
