import AgendaCore
import AppKit
import Combine
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct RootView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Semester> { $0.isActive }) private var activeSemesters: [Semester]

    var body: some View {
        if let semester = activeSemesters.first {
            MainSplitView(semester: semester)
                .task(id: semester.persistentModelID) {
                    ScheduleImporter.importPending(into: semester, context: context)
                    MoneyCategory.seedDefaults(in: context)
                    appState.reminders.attach(context)
                    appState.calendarSync.attach(context, semester: semester)
                }
                .onReceive(RemindersSync.triggers) { _ in
                    appState.reminders.schedule()
                    appState.calendarSync.schedule()
                }
                // A save, or the display currency / dollar rate changing: the widget follows (no-op when nothing changed).
                // One debounced stream, so a burst of saves or preference writes costs a single refresh.
                .onReceive(Self.widgetTriggers) { _ in
                    MoneyService.refreshWidgets(context)
                    // The timetable or the alert settings may have changed too.
                    ClassAlerts.refresh(context, semester: semester)
                    TodayWidget.refresh(context, semester: semester)
                }
                .onOpenURL { url in
                    guard url.scheme == "agenda" else { return }
                    // The global "new task" hotkey: the same sheet as ⌘N, on whatever page is showing.
                    if url.host() == "task" { appState.pendingCommand = .newTask; return }
                    // The Today widget.
                    if url.host() == "today" { appState.selection = .today; return }
                    // The links in the iPhone summaries, when opened on the Mac.
                    if url.host() == "brief" { appState.selection = .today; return }
                    if url.host() == "review" { appState.selection = .review; return }
                    // Widget buttons: repeat a frequent entry, or open Money ready to type.
                    guard url.host() == "money" else { return }
                    appState.selection = .money
                    if !MoneyService.handle(url, context: context) { appState.pendingCommand = .newMoneyEntry }
                }
                .modifier(CommandHandler(semester: semester))
        } else {
            SetupWizardView()
        }
    }
}

extension RootView {
    fileprivate static var widgetTriggers: some Publisher<Notification, Never> {
        NotificationCenter.default.publisher(for: ModelContext.didSave)
            .merge(with: NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification))
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
    }
}

extension EnvironmentValues {
    /// The current time, ticking every minute. Views that show "now" read it to stay live.
    @Entry var now: Date = .now
}

struct MainSplitView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var context
    @Environment(\.undoManager) private var undoManager
    let semester: Semester

    @State private var now = Date.now

    var body: some View {
        @Bindable var appState = appState
        NavigationSplitView {
            SidebarView(semester: semester)
                .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 320)
        } detail: {
            detail
        }
        .id(appState.today)
        .environment(\.now, now)
        .task { await tick() }
        // Keyed on the day so it runs again after midnight: `.id` above only rebuilds what's inside it.
        .task(id: appState.today) {
            MoneyService.chargeRecurring(context)
            MoneyService.refreshWidgets(context)
            // The app can stay open for weeks: the daily backup can't depend on a relaunch.
            BackupService.runDailyBackup(context, classesRoot: appState.classesRootURL)
            // Each new day pushes the two weeks of class alerts one day further.
            ClassAlerts.refresh(context, semester: semester)
            TodayWidget.refresh(context, semester: semester)
            // ...and the iPhone summaries.
            appState.calendarSync.schedule()
        }
        .onReceive(Self.dayChanges) { _ in
            now = .now
            appState.refreshDay()
        }
        // ⌘Z / ⌘⇧Z undo calendar and task changes.
        .onAppear(perform: attachUndo)
        .onChange(of: undoManager) { attachUndo() }
    }

    /// The app stays open for days: without a cap the undo stack would keep every change ever made.
    private func attachUndo() {
        undoManager?.levelsOfUndo = 100
        context.undoManager = undoManager
    }

    /// Wakes on each minute boundary; the day check also catches midnight.
    private func tick() async {
        while !Task.isCancelled {
            let next = Calendar.autoupdatingCurrent.nextDate(after: .now, matching: DateComponents(second: 0), matchingPolicy: .nextTime)
            try? await Task.sleep(for: .seconds(max(1, next?.timeIntervalSinceNow ?? 60)))
            now = .now
            appState.refreshDay()
        }
    }

    /// Midnight, waking from sleep, or coming back to the app may all mean a new day.
    private static var dayChanges: some Publisher<Notification, Never> {
        Publishers.Merge3(
            NotificationCenter.default.publisher(for: .NSCalendarDayChanged),
            NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification),
            NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
        )
        .receive(on: DispatchQueue.main)
    }

    @ViewBuilder
    private var detail: some View {
        switch appState.selection {
        case .today:
            TodayView(semester: semester)
        case .calendar, .none:
            CalendarView(semester: semester)
        case .tasks:
            TasksPage(semester: semester)
        case .money:
            MoneyPage()
        case .review:
            ReviewPage(semester: semester)
        case .area(let id):
            if let area = context.model(for: id) as? Area, area.semester != nil {
                CourseView(area: area)
                    .id(id)
            } else {
                EmptyState(title: "Course", systemImage: "questionmark.folder", message: "This course no longer exists.")
            }
        }
    }
}

/// Performs menu commands that need the model context: new task, backups.
private struct CommandHandler: ViewModifier {
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var context
    let semester: Semester

    @State private var showingNewTask = false
    @State private var searching = false
    @State private var editingTask: TaskItem?
    @State private var pendingImport: URL?
    @State private var message: String?

    func body(content: Content) -> some View {
        content
            .onChange(of: appState.pendingCommand) { handle() }
            .sheet(isPresented: $showingNewTask) {
                SheetScaffold(eyebrow: "New Task", width: 600) {
                    QuickAddBar(areas: semester.sortedAreas, focusOnAppear: true) { showingNewTask = false }
                    Text("Type a title, then `#course`, a day and a time — e.g. “Lab report #so friday 6pm !”.")
                        .font(Theme.Font.caption)
                        .foregroundStyle(.secondary)
                } footer: {
                    ActionBar(primaryTitle: "Done") { showingNewTask = false }
                }
            }
            .sheet(isPresented: $searching) {
                SearchView(semester: semester, onOpen: open)
            }
            .sheet(item: $editingTask) { TaskEditorView(task: $0, semester: semester) }
            .confirmationDialog(
                "Replace everything with this backup?",
                isPresented: Binding(get: { pendingImport != nil }, set: { if !$0 { pendingImport = nil } })
            ) {
                Button("Replace with Backup", role: .destructive) { importBackup() }
            } message: {
                Text("Your current semesters, events and tasks will be replaced by “\(pendingImport?.lastPathComponent ?? "")”. A backup of the current data is saved first. Notes are files and aren’t affected.")
            }
            .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK") { message = nil }
            }
    }

    private func handle() {
        guard let command = appState.pendingCommand else { return }
        switch command {
        case .newTask:
            appState.pendingCommand = nil
            showingNewTask = true
        case .search:
            appState.pendingCommand = nil
            searching = true
        case .newMoneyEntry:
            // MoneyPage's quick-add bar picks this up and focuses itself.
            appState.selection = .money
        case .newEvent, .calendarPrevious, .calendarNext, .calendarToday:
            // CalendarView picks these up.
            appState.selection = .calendar
        case .backUpNow:
            appState.pendingCommand = nil
            let folder = BackupService.folder(classesRoot: appState.classesRootURL)
            let url = folder.appending(path: BackupRotation.fileName(for: .now))
            do {
                try BackupService.export(context, to: url)
                message = "Backup saved to \(url.path(percentEncoded: false))"
            } catch {
                message = "Backup failed: \(error.localizedDescription)"
            }
        case .exportBackup:
            appState.pendingCommand = nil
            let panel = NSSavePanel()
            panel.nameFieldStringValue = BackupRotation.fileName(for: .now)
            panel.allowedContentTypes = [.json]
            panel.directoryURL = BackupService.folder(classesRoot: appState.classesRootURL)
            if panel.runModal() == .OK, let url = panel.url {
                do { try BackupService.export(context, to: url) } catch { message = "Export failed: \(error.localizedDescription)" }
            }
        case .importBackup:
            appState.pendingCommand = nil
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.json]
            panel.directoryURL = BackupService.folder(classesRoot: appState.classesRootURL)
            if panel.runModal() == .OK { pendingImport = panel.url }
        }
    }

    /// A search result: tasks open their editor; events open their week; notes open in their course.
    private func open(_ target: SearchTarget) {
        switch target {
        case .task(let task):
            editingTask = task
        case .event(let date):
            appState.selection = .calendar
            appState.calendarMode = .week
            appState.calendarAnchor = date
        case .note(let url, let area):
            appState.pendingNote = url
            appState.selection = .area(area.persistentModelID)
        }
    }

    private func importBackup() {
        guard let url = pendingImport else { return }
        pendingImport = nil
        do {
            let backup = try AgendaBackup.decode(Data(contentsOf: url))
            // Safety copy of the current data before replacing it.
            let folder = BackupService.folder(classesRoot: appState.classesRootURL)
            let stamp = Int(Date.now.timeIntervalSince1970)
            try BackupService.export(context, to: folder.appending(path: "before-import-\(stamp).json"))
            try BackupService.restore(backup, into: context)
            appState.selection = .calendar
        } catch {
            message = "Import failed: \(error.localizedDescription)"
        }
    }
}
