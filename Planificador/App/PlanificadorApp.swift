import AgendaCore
import AppKit
import SwiftData
import SwiftUI

@main
struct PlanificadorApp: App {
    @State private var store = StoreLoader.load()
    @State private var appState = AppState()

    var body: some Scene {
        Window("Agenda", id: "main") {
            switch store {
            case .success(let container):
                RootView()
                    .environment(appState)
                    .modelContainer(container)
            case .failure(let error):
                StoreErrorView(error: error, backup: BackupService.latestBackup(classesRoot: appState.classesRootURL)) { backup in
                    store = StoreLoader.recover(from: backup)
                }
            }
        }
        .defaultSize(width: 1280, height: 820)
        .windowToolbarStyle(.unified)
        .commands { AgendaCommands(appState: appState) }

        Settings {
            if case .success(let container) = store {
                AgendaSettingsView()
                    .environment(appState)
                    .modelContainer(container)
            }
        }
    }
}

/// Menu bar: navigation (⌘1–4), new task/event, backups.
struct AgendaCommands: Commands {
    let appState: AppState

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Task") { appState.pendingCommand = .newTask }
                .keyboardShortcut("n")
            Button("New Event") { appState.pendingCommand = .newEvent }
                .keyboardShortcut("e", modifiers: [.command, .shift])
            Button("New Expense or Income") { appState.pendingCommand = .newMoneyEntry }
                .keyboardShortcut("m", modifiers: [.command, .shift])
        }
        CommandGroup(after: .importExport) {
            Button("Back Up Now") { appState.pendingCommand = .backUpNow }
            Button("Export Backup…") { appState.pendingCommand = .exportBackup }
            Button("Import Backup…") { appState.pendingCommand = .importBackup }
        }
        CommandMenu("Go") {
            Button("Search…") { appState.pendingCommand = .search }.keyboardShortcut("k")
            Divider()
            Button("Today") { appState.selection = .today }.keyboardShortcut("1")
            Button("Calendar") { appState.selection = .calendar }.keyboardShortcut("2")
            Button("Tasks") { appState.selection = .tasks }.keyboardShortcut("3")
            Button("Money") { appState.selection = .money }.keyboardShortcut("4")
            Button("Weekly Review") { appState.selection = .review }.keyboardShortcut("5")
            Divider()
            Button("Go to Today") {
                appState.selection = .calendar
                appState.pendingCommand = .calendarToday
            }
            .keyboardShortcut("t")
            Button("Previous") { step(.calendarPrevious, whileTyping: #selector(NSResponder.moveToBeginningOfLine(_:))) }
                .keyboardShortcut(.leftArrow)
            Button("Next") { step(.calendarNext, whileTyping: #selector(NSResponder.moveToEndOfLine(_:))) }
                .keyboardShortcut(.rightArrow)
            Divider()
            Button("Month") {
                appState.selection = .calendar
                appState.calendarMode = .month
            }
            .keyboardShortcut("m", modifiers: [.command, .control])
            Button("Week") {
                appState.selection = .calendar
                appState.calendarMode = .week
            }
            .keyboardShortcut("w", modifiers: [.command, .control])
        }
    }
}

extension AgendaCommands {
    /// ⌘← and ⌘→ belong to the text cursor while typing (a title, a note); the calendar takes them otherwise.
    @MainActor
    private func step(_ command: AppCommand, whileTyping textAction: Selector) {
        if NSApp.keyWindow?.firstResponder is NSTextView {
            NSApp.sendAction(textAction, to: nil, from: nil)
            return
        }
        appState.selection = .calendar
        appState.pendingCommand = command
    }
}

/// Opens the SwiftData store in Application Support (never in iCloud or in the classes folder).
enum StoreLoader {
    static var storeURL: URL {
        URL.applicationSupportDirectory
            .appending(path: "com.nicolas.agenda", directoryHint: .isDirectory)
            .appending(path: "Agenda.store")
    }

    static func load() -> Result<ModelContainer, Error> {
        // Previews launch the app too; they must never open (or migrate) the real database.
        if AppEnvironment.isPreview { return .success(PreviewData.container) }
        do {
            try FileManager.default.createDirectory(
                at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let schema = Schema(AgendaSchema.models)
            let configuration = ModelConfiguration(schema: schema, url: storeURL, cloudKitDatabase: .none)
            return .success(try ModelContainer(for: schema, configurations: configuration))
        } catch {
            return .failure(error)
        }
    }

    /// Moves the unreadable store aside (kept, never deleted) and rebuilds it from a backup.
    static func recover(from backupURL: URL) -> Result<ModelContainer, Error> {
        do {
            let backup = try AgendaBackup.decode(Data(contentsOf: backupURL))
            let stamp = Date.now.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false)).replacingOccurrences(of: ":", with: "")
            let folder = storeURL.deletingLastPathComponent()
            for suffix in ["", "-shm", "-wal"] {
                let file = folder.appending(path: "Agenda.store\(suffix)")
                if FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) {
                    try FileManager.default.moveItem(at: file, to: folder.appending(path: "Agenda.store\(suffix).broken-\(stamp)"))
                }
            }
            let result = load()
            if case .success(let container) = result {
                try BackupService.restore(backup, into: container.mainContext)
            }
            return result
        } catch {
            return .failure(error)
        }
    }
}

/// Shown instead of an empty app when the database can't be opened, so data loss is never silent.
struct StoreErrorView: View {
    let error: Error
    let backup: URL?
    var onRestore: (URL) -> Void

    var body: some View {
        ContentUnavailableView {
            Label("The database couldn’t be opened", systemImage: "exclamationmark.triangle")
        } description: {
            Text("Your data hasn’t been deleted. File: \(StoreLoader.storeURL.path(percentEncoded: false))\n\n\(error.localizedDescription)")
                .textSelection(.enabled)
        } actions: {
            if let backup {
                Button("Restore \(backup.lastPathComponent)") { onRestore(backup) }
                    .primaryAction()
            }
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([StoreLoader.storeURL])
            }
            .secondaryAction()
        }
        .frame(minWidth: 600, minHeight: 400)
    }
}
