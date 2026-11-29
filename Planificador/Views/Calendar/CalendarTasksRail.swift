import AgendaCore
import SwiftData
import SwiftUI

/// The calendar's right-hand tab: tasks that are coming up, and the ones without a date.
///
/// Dated tasks keep their date order (overdue first, then the soonest); undated tasks follow
/// in their own card, so a task without a day is never lost just because it has no day.
/// A long list of dated tasks is shortened until the user asks for all of them, keeping the
/// undated card within reach.
struct CalendarTasksRail: View {
    let semester: Semester
    let tasks: [TaskItem]
    @Binding var isShown: Bool
    var onOpen: (TaskItem) -> Void
    var onOpenAll: () -> Void

    /// How many dated tasks are shown before "Show all".
    private static let datedPreview = 8

    @State private var showsAllDated = false

    private var pending: [TaskItem] {
        tasks.filter { task in
            guard !task.isDone else { return false }
            return task.area.map { $0.semester?.isActive == true } ?? true
        }
    }

    private var dated: [TaskItem] {
        pending
            .filter { $0.dueDate != nil }
            .sorted { a, b in
                let left = a.dueDate ?? .distantFuture
                let right = b.dueDate ?? .distantFuture
                if left != right { return left < right }
                if a.priority != b.priority { return a.priority > b.priority }
                return a.createdAt < b.createdAt
            }
    }

    private var undated: [TaskItem] {
        pending
            .filter { $0.dueDate == nil }
            .sorted { a, b in
                if a.priority != b.priority { return a.priority > b.priority }
                return a.createdAt < b.createdAt
            }
    }

    private var shownDated: [TaskItem] {
        showsAllDated ? dated : Array(dated.prefix(Self.datedPreview))
    }

    var body: some View {
        if isShown {
            panel
                .transition(.move(edge: .trailing).combined(with: .opacity))
        } else {
            tab
                .transition(.move(edge: .trailing).combined(with: .opacity))
        }
    }

    // MARK: Panel

    private var panel: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.l) {
                    QuickAddBar(areas: semester.sortedAreas, placeholder: "Add a task…")
                    datedSection
                    undatedSection
                }
                .padding(Theme.Space.l)
            }
        }
        .frame(width: 320)
        .background(.background)
        .overlay(alignment: .leading) {
            Rectangle().fill(Theme.Palette.gridLine).frame(width: 1)
        }
    }

    private var header: some View {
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

    private var datedSection: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            SectionHeader("Upcoming", detail: dated.isEmpty ? nil : "\(dated.count)")
            Card {
                if shownDated.isEmpty {
                    CardRow {
                        Text("Nothing due. The week is clear.")
                            .font(Theme.Font.rowDetail)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    ForEach(Array(shownDated.enumerated()), id: \.element.liveID) { index, task in
                        if index > 0 { CardDivider() }
                        RailTaskRow(task: task, onOpen: onOpen)
                    }
                    if dated.count > Self.datedPreview {
                        CardDivider()
                        Button(showsAllDated ? "Show less" : "Show \(dated.count - Self.datedPreview) more") {
                            withAnimation(Theme.Motion.snappy) { showsAllDated.toggle() }
                        }
                        .buttonStyle(.plain)
                        .font(Theme.Font.rowDetail.weight(.semibold))
                        .foregroundStyle(.tint)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, Theme.Space.m)
                        .padding(.vertical, Theme.Space.s)
                    }
                }
            }
        }
    }

    private var undatedSection: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            SectionHeader("No Date", detail: undated.isEmpty ? nil : "\(undated.count)")
            Card {
                if undated.isEmpty {
                    CardRow {
                        Text("Every task has a day.")
                            .font(Theme.Font.rowDetail)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    ForEach(Array(undated.enumerated()), id: \.element.liveID) { index, task in
                        if index > 0 { CardDivider() }
                        RailTaskRow(task: task, onOpen: onOpen)
                    }
                }
            }
        }
    }

    // MARK: Collapsed tab

    private var tab: some View {
        Button {
            withAnimation(Theme.Motion.standard) { isShown = true }
        } label: {
            VStack(spacing: Theme.Space.s - 2) {
                Image(systemName: "checklist")
                    .font(.system(size: 13, weight: .semibold))
                if !pending.isEmpty {
                    Text("\(pending.count)")
                        .font(Theme.Font.caption.monospacedDigit().weight(.semibold))
                }
                Image(systemName: "chevron.left")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.tertiary)
            }
            .foregroundStyle(.secondary)
            .padding(.vertical, Theme.Space.m)
            .frame(width: 34, height: 132)
            .background(
                UnevenRoundedRectangle(
                    topLeadingRadius: Theme.Radius.control + 2,
                    bottomLeadingRadius: Theme.Radius.control + 2
                )
                .fill(Theme.Palette.cardFill)
                .shadow(color: .black.opacity(0.12), radius: 4, y: 1)
            )
            .overlay(alignment: .leading) {
                UnevenRoundedRectangle(
                    topLeadingRadius: Theme.Radius.control + 2,
                    bottomLeadingRadius: Theme.Radius.control + 2
                )
                .strokeBorder(Theme.Palette.gridLine, lineWidth: 1)
            }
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

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Space.s) {
            CheckCircle(isOn: task.isDone, colorHex: task.displayColorHex, size: 18) { task.toggleDone() }
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                HStack(spacing: Theme.Space.xs) {
                    PriorityMark(priority: task.priority)
                    Text(task.title)
                        .font(Theme.Font.rowTitle)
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
                }
                .font(Theme.Font.caption)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.Space.m)
        .padding(.vertical, Theme.Space.s + 1)
        .frame(minHeight: 48)
        .contentShape(Rectangle())
        .hoverHighlight()
        .onTapGesture { onOpen(task) }
        .draggable(CalendarDragPayload.task(task)) {
            Text(task.title)
                .font(Theme.Font.chip)
                .padding(Theme.Space.xs)
                .background(Theme.Palette.eventFill(task.displayColorHex), in: RoundedRectangle(cornerRadius: Theme.Radius.chip))
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isButton)
    }
}
