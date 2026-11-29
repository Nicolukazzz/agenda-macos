import AgendaCore
import SwiftData
import SwiftUI

/// The calendar's right-hand tab: tasks that are coming up, and the ones without a date.
///
/// Dated tasks keep their date order (overdue first, then the soonest); undated tasks follow
/// in their own card, so a task without a day is never lost just because it has no day.
/// A long list is shortened until the user asks for all of it, keeping the other card within reach.
struct CalendarTasksRail: View {
    let semester: Semester
    let tasks: [TaskItem]
    @Binding var isShown: Bool
    var onOpen: (TaskItem) -> Void
    var onOpenAll: () -> Void

    @Environment(\.now) private var now

    /// How many rows a card shows before "Show N more".
    private static let previewCount = 8

    /// Tasks completed here in the last day. The calendar only queries open tasks, so the rail
    /// keeps these so a finished row fades out like it does on the Tasks page, and can be undone.
    @State private var lingering: [TaskItem] = []
    @State private var showsAllDated = false
    @State private var showsAllUndated = false

    var body: some View {
        let pending = pendingTasks
        let dated = datedTasks(in: pending)
        let undated = undatedTasks(in: pending)

        Group {
            if isShown {
                panel(pending: pending, dated: dated, undated: undated)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            } else {
                tab(pending: pending)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
    }

    // MARK: Data

    /// Open tasks of the active semester, plus the ones finished in the last day.
    private var pendingTasks: [TaskItem] {
        let dayAgo = now.addingTimeInterval(-86_400)
        let known = Set(tasks.map(ObjectIdentifier.init))
        let all = tasks + lingering.filter { !known.contains(ObjectIdentifier($0)) }
        return all.filter { task in
            guard task.area.map({ $0.semester?.isActive == true }) ?? true else { return false }
            return !task.isDone || (task.completedAt ?? .distantPast) > dayAgo
        }
    }

    private func datedTasks(in pending: [TaskItem]) -> [TaskItem] {
        pending
            .filter { $0.dueDate != nil }
            .sorted { a, b in
                if a.isDone != b.isDone { return !a.isDone }
                let left = a.dueDate ?? .distantFuture
                let right = b.dueDate ?? .distantFuture
                if left != right { return left < right }
                if a.priority != b.priority { return a.priority > b.priority }
                return a.createdAt < b.createdAt
            }
    }

    private func undatedTasks(in pending: [TaskItem]) -> [TaskItem] {
        pending
            .filter { $0.dueDate == nil }
            .sorted { a, b in
                if a.isDone != b.isDone { return !a.isDone }
                if a.priority != b.priority { return a.priority > b.priority }
                return a.createdAt < b.createdAt
            }
    }

    private func toggle(_ task: TaskItem) {
        task.toggleDone()
        if task.isDone {
            if !lingering.contains(where: { $0 === task }) { lingering.append(task) }
        } else {
            lingering.removeAll { $0 === task }
        }
    }

    // MARK: Panel

    private func panel(pending: [TaskItem], dated: [TaskItem], undated: [TaskItem]) -> some View {
        VStack(spacing: 0) {
            header(pending: pending)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.l) {
                    QuickAddBar(areas: semester.sortedAreas, placeholder: "Add a task…")
                    datedSection(dated)
                    undatedSection(undated)
                }
                .padding(Theme.Space.l)
            }
        }
        .frame(width: Theme.Size.railWidth)
        .background(.background)
        .overlay(alignment: .leading) {
            Rectangle().fill(Theme.Palette.gridLine).frame(width: 1)
        }
    }

    private func header(pending: [TaskItem]) -> some View {
        HStack(spacing: Theme.Space.s) {
            Label("Tasks", systemImage: "checklist")
                .font(Theme.Font.sectionTitle)
            Text("\(pending.count)")
                .font(Theme.Font.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(Theme.Palette.neutralFill, in: Capsule())
                .accessibilityLabel("\(pending.count) pending tasks")
            Spacer(minLength: Theme.Space.s)
            IconButton(title: "Open Tasks", systemImage: "arrow.up.forward", action: onOpenAll)
            IconButton(title: "Hide Tasks Panel", systemImage: "chevron.right") {
                withAnimation(Theme.Motion.standard) { isShown = false }
            }
        }
        .padding(.horizontal, Theme.Space.l)
        .padding(.vertical, Theme.Space.m)
    }

    private func datedSection(_ dated: [TaskItem]) -> some View {
        let shown = showsAllDated ? dated : Array(dated.prefix(Self.previewCount))
        return VStack(alignment: .leading, spacing: Theme.Space.s) {
            SectionHeader("Upcoming", detail: dated.isEmpty ? nil : "\(dated.count)")
            Card {
                if shown.isEmpty {
                    CardRow {
                        Text("Nothing due. The week is clear.")
                            .font(Theme.Font.rowDetail)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    ForEach(Array(shown.enumerated()), id: \.element.liveID) { index, task in
                        if index > 0 { CardDivider(inset: Theme.Space.m) }
                        RailTaskRow(task: task, onOpen: onOpen, onToggle: { toggle(task) })
                    }
                    if dated.count > Self.previewCount {
                        CardDivider(inset: Theme.Space.m)
                        ShowMoreButton(title: showsAllDated ? "Show less" : "Show \(dated.count - Self.previewCount) more") {
                            showsAllDated.toggle()
                        }
                    }
                }
            }
        }
    }

    private func undatedSection(_ undated: [TaskItem]) -> some View {
        let shown = showsAllUndated ? undated : Array(undated.prefix(Self.previewCount))
        return VStack(alignment: .leading, spacing: Theme.Space.s) {
            SectionHeader("No Date", detail: undated.isEmpty ? nil : "\(undated.count)")
            Card {
                if shown.isEmpty {
                    CardRow {
                        Text("Every task has a day.")
                            .font(Theme.Font.rowDetail)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    ForEach(Array(shown.enumerated()), id: \.element.liveID) { index, task in
                        if index > 0 { CardDivider(inset: Theme.Space.m) }
                        RailTaskRow(task: task, onOpen: onOpen, onToggle: { toggle(task) })
                    }
                    if undated.count > Self.previewCount {
                        CardDivider(inset: Theme.Space.m)
                        ShowMoreButton(title: showsAllUndated ? "Show less" : "Show \(undated.count - Self.previewCount) more") {
                            showsAllUndated.toggle()
                        }
                    }
                }
            }
        }
    }

    // MARK: Collapsed tab

    private func tab(pending: [TaskItem]) -> some View {
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: Theme.Radius.control + 2,
            bottomLeadingRadius: Theme.Radius.control + 2)
        return Button {
            withAnimation(Theme.Motion.standard) { isShown = true }
        } label: {
            VStack(spacing: Theme.Space.s - 2) {
                Image(systemName: "checklist")
                    .font(Theme.Font.rowDetail.weight(.semibold))
                if !pending.isEmpty {
                    Text("\(pending.count)")
                        .font(Theme.Font.caption.monospacedDigit().weight(.semibold))
                }
                Image(systemName: "chevron.left")
                    .font(Theme.Font.caption.weight(.bold))
                    .foregroundStyle(.tertiary)
            }
            .foregroundStyle(.secondary)
            .padding(.vertical, Theme.Space.m)
            .frame(width: Theme.Size.railTabWidth, height: Theme.Size.railTabHeight)
            .background(
                shape
                    .fill(Theme.Palette.cardFill)
                    .shadow(color: .black.opacity(0.12), radius: 4, y: 1)
            )
            .overlay(alignment: .leading) { shape.strokeBorder(Theme.Palette.gridLine, lineWidth: 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxHeight: .infinity)
        .help("Show tasks")
        .accessibilityLabel("Show tasks panel")
    }
}

/// One task in the rail: the same completion circle and details as everywhere else, in a denser row.
private struct RailTaskRow: View {
    @Bindable var task: TaskItem
    var onOpen: (TaskItem) -> Void
    var onToggle: () -> Void

    var body: some View {
        // The check sits outside the draggable, tappable part, like in `TaskChip`: a click on it
        // never starts a drag or opens the editor.
        HStack(alignment: .top, spacing: Theme.Space.s) {
            CheckCircle(isOn: task.isDone, colorHex: task.displayColorHex, size: 18, action: onToggle)
                .padding(.top, 2)
                .zIndex(1)
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                HStack(spacing: Theme.Space.xs) {
                    PriorityMark(priority: task.priority)
                    Text(task.title)
                        .font(Theme.Font.rowTitle)
                        .strikethrough(task.isDone)
                        .foregroundStyle(task.isDone ? .secondary : .primary)
                        .lineLimit(2)
                }
                HStack(spacing: Theme.Space.s) {
                    if let area = task.area {
                        TagPill(tag: area.tag, colorHex: area.colorHex, compact: true)
                    }
                    if task.dueDate != nil {
                        DueLabel(task: task)
                    } else {
                        Label("No date", systemImage: "calendar.badge.exclamationmark")
                            .foregroundStyle(.tertiary)
                    }
                    if !task.subtasks.isEmpty {
                        Label("\(task.subtasks.filter(\.isDone).count)/\(task.subtasks.count)", systemImage: "checklist")
                            .foregroundStyle(.secondary)
                    }
                    if !task.scheduledBlocks.isEmpty {
                        Image(systemName: "calendar.badge.clock")
                            .foregroundStyle(.secondary)
                            .help("Scheduled in the calendar")
                    }
                }
                .font(Theme.Font.caption)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { onOpen(task) }
            .draggable(CalendarDragPayload.task(task)) {
                Text(task.title)
                    .font(Theme.Font.chip)
                    .padding(Theme.Space.xs)
                    .background(Theme.Palette.eventFill(task.displayColorHex), in: RoundedRectangle(cornerRadius: Theme.Radius.chip))
            }
        }
        .padding(.horizontal, Theme.Space.m)
        .padding(.vertical, Theme.Space.s + 1)
        .frame(minHeight: 48)
        .hoverHighlight()
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onOpen(task) }
    }
}
