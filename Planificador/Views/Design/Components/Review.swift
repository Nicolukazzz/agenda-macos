import AgendaCore
import SwiftData
import SwiftUI

// Pieces of the review: the inbox of iPhone captures, moving late tasks, and the week at a glance.

/// Tasks captured on the iPhone, waiting for a look: give them a day, a course, or just accept them. Hidden when there are none.
struct ReviewInbox: View {
    @Query(filter: #Predicate<TaskItem> { $0.needsReview && !$0.isDone }, sort: \TaskItem.createdAt) private var tasks: [TaskItem]
    @Environment(\.modelContext) private var context
    let areas: [Area]
    var onOpen: (TaskItem) -> Void

    var body: some View {
        if !tasks.isEmpty {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                SectionHeader("To Review", detail: "\(tasks.count) from your iPhone")
                Card {
                    ForEach(Array(tasks.enumerated()), id: \.element.liveID) { index, task in
                        if index > 0 { CardDivider(inset: Theme.Space.l) }
                        TaskActionRow(task: task, onOpen: onOpen) {
                            RescheduleMenu(task: task, title: "Date")
                            Menu {
                                ForEach(areas) { area in
                                    Button(area.name) { file(task, in: area) }
                                }
                                Divider()
                                Button("No Course") { file(task, in: nil) }
                            } label: {
                                Label("Course", systemImage: "tag")
                            }
                            .fixedSize()
                            .help("File it in a course")
                            IconButton(title: "Looks Right", systemImage: "checkmark") { file(task, in: task.area) }
                        }
                    }
                }
            }
        }
    }

    private func file(_ task: TaskItem, in area: Area?) {
        withAnimation(Theme.Motion.snappy) {
            task.area = area
            task.needsReview = false
        }
        try? context.save()
    }
}

/// A task row with controls at its trailing edge.
struct TaskActionRow<Actions: View>: View {
    let task: TaskItem
    var onOpen: (TaskItem) -> Void
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(spacing: Theme.Space.s) {
            TaskRow(task: task, onOpen: onOpen)
            HStack(spacing: Theme.Space.s) { actions }
                .buttonStyle(.glass)
                .padding(.trailing, Theme.Space.l)
        }
    }
}

/// Menu to give a task another day: today, tomorrow, next Monday, or no date.
struct RescheduleMenu: View {
    @Environment(\.modelContext) private var context
    let task: TaskItem
    var title = "Move"
    private let math = CalendarMath()

    var body: some View {
        Menu {
            Button("Today") { move(to: .now) }
            Button("Tomorrow") { move(to: math.add(days: 1, to: .now)) }
            Button("Next Monday") { move(to: math.add(days: 7, to: math.startOfWeek(containing: .now))) }
            Divider()
            Button("No Date") { move(to: nil) }
        } label: {
            Label(title, systemImage: "calendar")
        }
        .fixedSize()
    }

    private func move(to day: Date?) {
        withAnimation(Theme.Motion.snappy) {
            guard let day else {
                task.dueDate = nil
                task.dueHasTime = false
                return
            }
            let sameTime = task.dueDate.map { math.date(day, keepingTimeOf: $0) }
            if task.dueHasTime, let sameTime, sameTime > .now {
                task.dueDate = sameTime
            } else {
                // Its hour already passed (or it never had one): due by the end of that day.
                task.dueHasTime = false
                task.dueDate = math.date(day, atMinutes: 23 * 60 + 59)
            }
        }
        try? context.save()
    }
}

/// One day of the week ahead: its date, what happens and what is due.
struct DayOutlineRow: View {
    let day: Date
    let items: [CalendarItem]
    let tasks: [TaskItem]
    var onOpen: (Date) -> Void

    /// What happens several times a day takes one line, with all its times.
    private var lines: [(title: String, colorHex: String, times: [String])] {
        var result: [(title: String, colorHex: String, times: [String])] = []
        for item in items {
            let time = item.isAllDay ? "All day" : item.start.agenda(date: .omitted, time: .shortened)
            if let index = result.firstIndex(where: { $0.title == item.block.title }) {
                result[index].times.append(time)
            } else {
                result.append((item.block.title, item.colorHex, [time]))
            }
        }
        return result
    }

    var body: some View {
        CardRow {
            Text(day.agenda(.dateTime.weekday(.abbreviated).day()))
                .font(Theme.Font.rowTitle.weight(.semibold))
                .frame(width: Theme.Size.dayLabelWidth, alignment: .leading)
            VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                if items.isEmpty && tasks.isEmpty {
                    Text("Free").foregroundStyle(.secondary)
                }
                ForEach(lines, id: \.title) { line in
                    HStack(spacing: Theme.Space.s) {
                        AreaDot(hex: line.colorHex)
                        Text(line.title).lineLimit(1)
                        Text(line.times.joined(separator: ", "))
                            .foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                ForEach(tasks, id: \.liveID) { task in
                    Label(task.title, systemImage: "flag").lineLimit(1)
                        .foregroundStyle(Color(hex: task.displayColorHex))
                }
            }
            .font(Theme.Font.rowDetail)
            Spacer()
        }
        .contentShape(Rectangle())
        .hoverHighlight()
        .onTapGesture { onOpen(day) }
        .help("Open this week in the calendar")
    }
}
