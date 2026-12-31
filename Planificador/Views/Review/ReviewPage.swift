import AgendaCore
import SwiftData
import SwiftUI

/// The weekly review: empty the inbox, decide on what's late, look at the week ahead. Ten minutes, top to bottom.
struct ReviewPage: View {
    let semester: Semester

    @Query private var blocks: [Block]
    @Query private var tasks: [TaskItem]
    @Environment(AppState.self) private var appState
    @Environment(\.now) private var now
    /// Seconds since 1970 of the last finished review; 0 when there's none.
    @AppStorage("lastWeeklyReview") private var lastReview = 0.0
    @State private var editing: TaskItem?

    private let math = CalendarMath()

    /// Tasks of the active semester and personal ones, like the task lists.
    private var current: [TaskItem] {
        tasks.filter { $0.area.map { $0.semester?.isActive == true } ?? true }
    }

    private var overdue: [TaskItem] {
        current.filter { !$0.isDone && TaskBucket.bucket(due: $0.dueDate, hasTime: $0.dueHasTime, now: now, math: math) == .overdue }
            .sorted(by: TaskListView.order)
    }

    /// The seven days after today.
    private var days: [Date] { (1...7).map { math.add(days: $0, to: math.startOfDay(now)) } }

    var body: some View {
        let overdue = overdue
        let days = days
        let interval = DateInterval(start: days[0], end: math.add(days: 1, to: days[6]))
        let items = CalendarFeed.items(for: blocks, in: interval, breaks: semester.breaks, math: math)
        let coming = current.filter { task in !task.isDone && task.dueDate.map { $0 >= interval.start && $0 < interval.end } == true }
        let weekAgo = math.add(days: -7, to: now)

        PageContent {
            HStack(spacing: Theme.Space.m) {
                StatTile(title: "Done in 7 Days", systemImage: "checkmark.circle",
                         value: "\(current.count { $0.isDone && ($0.completedAt ?? .distantPast) >= weekAgo })")
                StatTile(title: "Overdue", systemImage: "exclamationmark.circle", value: "\(overdue.count)")
                StatTile(title: "Due Next 7 Days", systemImage: "flag", value: "\(coming.count)")
            }

            ReviewInbox(areas: semester.sortedAreas) { editing = $0 }

            VStack(alignment: .leading, spacing: Theme.Space.s) {
                SectionHeader("Overdue", detail: overdue.isEmpty ? nil : "Do it, move it or drop the date")
                Card {
                    if overdue.isEmpty {
                        CardRow(icon: "checkmark.circle") { Text("Nothing is late.").foregroundStyle(.secondary) }
                    }
                    ForEach(Array(overdue.enumerated()), id: \.element.liveID) { index, task in
                        if index > 0 { CardDivider(inset: Theme.Space.l) }
                        TaskActionRow(task: task) { editing = $0 } actions: { RescheduleMenu(task: task) }
                    }
                }
            }

            VStack(alignment: .leading, spacing: Theme.Space.s) {
                SectionHeader("Next 7 Days")
                Card {
                    ForEach(Array(days.enumerated()), id: \.element) { index, day in
                        if index > 0 { CardDivider(inset: Theme.Space.l) }
                        DayOutlineRow(
                            day: day, items: items.filter { math.isSameDay($0.start, day) },
                            tasks: coming.filter { $0.dueDate.map { math.isSameDay($0, day) } == true }.sorted(by: TaskListView.order)
                        ) { day in
                            appState.calendarMode = .week
                            appState.calendarAnchor = day
                            appState.selection = .calendar
                        }
                    }
                }
            }

            TaskListView(buckets: [.someday], hidesCompleted: true, emptyTitle: "No Date", emptyMessage: "Every task has a date.") { editing = $0 }

            BigButton(title: "Finish Review", systemImage: "checkmark.circle.fill") {
                lastReview = Date.now.timeIntervalSince1970
                appState.selection = .today
            }
        }
        .navigationTitle("Weekly Review")
        .navigationSubtitle(lastReview > 0
            ? "Last review: \(Date(timeIntervalSince1970: lastReview).agenda(.dateTime.weekday(.wide).day().month(.wide)))"
            : "Ten minutes to start the week clear")
        .sheet(item: $editing) { TaskEditorView(task: $0, semester: semester) }
    }
}
