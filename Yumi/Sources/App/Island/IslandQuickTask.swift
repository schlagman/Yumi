import SwiftUI
import EventKit

// The quick task (Réglages > Général, ⌥ Espace by default): a single field « Nouvelle tâche »,
// Enter adds it to the destination of the settings: Yumi's own list on this Mac, written here,
// or Reminders and Notion through the agent runtime (the same tool, approval and check as when
// Yumi is asked in words). Under it the list of that destination (the day's for Reminders and
// Notion), each line with a circle to tick. Escape folds the island.

/// One line of the day's list.
struct QuickTaskItem: Identifiable, Equatable {
    let id: String
    var title: String
    /// "15:00", empty for a task of the whole day.
    var time: String
    var late: Bool
    /// When a task of Yumi's own list was written. nil for the others.
    var added: Date? = nil
}

@MainActor
final class QuickTaskBoard: ObservableObject {
    static let shared = QuickTaskBoard()
    /// Yumi's own list, whatever the settings say: the sheet of the to-do module.
    static let todo = QuickTaskBoard(fixed: .local)

    @Published private(set) var items: [QuickTaskItem] = []
    /// What happened to the last task typed, or why the list cannot be read.
    @Published private(set) var note: String?
    @Published private(set) var busy = false
    @Published private(set) var ticking: Set<String> = []

    private let reminders = EKEventStore()
    private var notionTasks: [NotionTask] = []
    var parser = QuickTaskParser()
    private let fixed: QuickTaskDestination?

    init(fixed: QuickTaskDestination? = nil) {
        self.fixed = fixed
    }

    var destination: QuickTaskDestination { fixed ?? QuickTaskDestination.stored() }
    var notionBase: String? { QuickTaskDestination.notionBase(among: NotionBases.load().map(\.name)) }

    /// Where the task goes, in words, for the field's subtitle.
    var destinationLabel: String {
        switch destination {
        case .local: return loc("Dans Yumi")
        case .reminders: return loc("Dans Rappels")
        case .notion: return notionBase.map { loc("Dans Notion, \($0)") } ?? loc("Dans Notion")
        }
    }

    func opened() {
        note = nil
        Task { await reload() }
    }

    // MARK: Adding

    /// Adds the task. True when it was added: the field empties.
    func add(_ text: String) async -> Bool {
        let draft = parser.parse(text)
        guard !draft.title.isEmpty, !busy else { return false }
        let destination = destination
        if destination == .local {
            // The person's own act, and the list stays on the Mac: no approval. The text is kept
            // whole, a day written in it included.
            guard let task = TodoStore.local.add(text) else { note = loc("Pas ajouté."); return false }
            note = loc("Ajouté : \(task)")
            loadLocal()
            NotificationCenter.default.post(name: .todoChanged, object: nil)
            return true
        }
        if destination == .notion, notionBase == nil {
            note = NotionBases.load().isEmpty ? loc("Choisis une base Notion dans les réglages.") : loc("Choisis la base Notion dans Réglages > Général.")
            return false
        }
        guard let agent = AppState.shared.agent else { note = loc("Je ne suis pas encore prêt, réessaie dans un instant."); return false }
        busy = true
        note = nil
        let (plan, request) = QuickTask.plan(draft, to: destination, base: notionBase)
        let result = await agent.execute(plan, for: request)
        busy = false
        // The approval took the island: come back to the field.
        NotificationCenter.default.post(name: .hookExpand, object: IslandView.quickTask)
        if result.status.succeeded {
            note = loc("Ajouté : \(draft.title)")
            await reload()
            return true
        }
        note = result.status == .cancelled ? loc("Pas ajouté.") : (result.error.map { FrenchText.sentenceStart($0.message) } ?? loc("Pas ajouté."))
        return false
    }

    // MARK: The day's list

    func reload() async {
        switch destination {
        case .local: loadLocal()
        case .reminders: await loadReminders()
        case .notion: await loadNotion()
        }
    }

    func tick(_ item: QuickTaskItem) {
        guard !ticking.contains(item.id) else { return }
        switch destination {
        case .local:
            // Ticked is done: the task leaves the list and the file.
            guard TodoStore.local.remove(item.title) else { note = loc("Je n'ai pas pu cocher la tâche."); return }
            withAnimation(.islandSpring(0.35)) { loadLocal() }
            NotificationCenter.default.post(name: .todoChanged, object: nil)
        case .reminders:
            // A click on the circle is the person's own act, as in the Notes module.
            guard let reminder = reminders.calendarItem(withIdentifier: item.id) as? EKReminder else { return }
            reminder.isCompleted = true
            guard (try? reminders.save(reminder, commit: true)) != nil else { note = loc("Rappels n'a pas coché la tâche."); return }
            items.removeAll { $0.id == item.id }
        case .notion:
            // Notion leaves the Mac: through the runtime and its approval, like the module's box.
            guard let task = notionTasks.first(where: { $0.id == item.id }), let agent = AppState.shared.agent else { return }
            ticking.insert(item.id)
            Task {
                let (plan, request) = CompleteNotionTaskTool.plan(for: task)
                _ = await agent.execute(plan, for: request)
                NotificationCenter.default.post(name: .hookExpand, object: IslandView.quickTask)
                await reload()
                ticking.remove(item.id)
            }
        }
    }

    private func loadLocal() {
        // The place in the list keeps two identical lines apart
        items = TodoStore.local.load().enumerated().map { index, task in
            QuickTaskItem(id: "\(index)|\(task.text)", title: task.text, time: "", late: false, added: task.added)
        }
    }

    private func loadReminders() async {
        guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else {
            items = []
            note = note ?? loc("Autorise Yumi à lire tes Rappels pour voir ceux du jour.")
            return
        }
        let calendar = Calendar.current
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date()))
        let predicate = reminders.predicateForIncompleteReminders(withDueDateStarting: nil, ending: end, calendars: nil)
        let found: [QuickTaskItem] = await withCheckedContinuation { continuation in
            // EventKit answers on its own queue: the closure must not be isolated to the main actor.
            reminders.fetchReminders(matching: predicate) { @Sendable list in
                let today = calendar.startOfDay(for: Date())
                let items = (list ?? []).compactMap { reminder -> (Date, QuickTaskItem)? in
                    guard let components = reminder.dueDateComponents, let due = calendar.date(from: components) else { return nil }
                    let time = components.hour == nil ? "" : FrenchText.clock(due)
                    return (due, QuickTaskItem(id: reminder.calendarItemIdentifier, title: reminder.title ?? loc("Rappel"),
                                               time: time, late: due < today))
                }
                continuation.resume(returning: items.sorted { $0.0 < $1.0 }.map(\.1))
            }
        }
        items = found
    }

    private func loadNotion() async {
        guard let name = notionBase, let base = NotionBases.load().first(where: { $0.name == name }) else {
            items = []
            return
        }
        do {
            let tasks = NotionBoard.ordered(try await YumiCore.notionAPI.tasks(in: base, on: Date(), overdue: true))
            notionTasks = tasks
            // The box of a line runs `complete_notion_task`, which only ticks a task it was shown.
            NotionListedTasks.shared.add(tasks)
            let today = Calendar.current.startOfDay(for: Date())
            items = tasks.map { task in
                QuickTaskItem(id: task.id, title: task.title, time: task.hasTime ? (task.due.map { FrenchText.clock($0) } ?? "") : "",
                              late: (task.due ?? today) < today)
            }
        } catch {
            items = []
            note = FrenchText.sentenceStart(error.reason) + "."
        }
    }
}

struct QuickTaskActivity: View {
    @ObservedObject var board = QuickTaskBoard.shared
    @State private var text = ""
    @FocusState private var focused: Bool

    @State private var listHeight: CGFloat = 0
    /// Past this, the cards scroll: the island stays under `IslandConst.openHeightMax`.
    private static let listLimit: CGFloat = 200

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                TextField("", text: $text, prompt: Text("Écris une tâche…").foregroundStyle(IslandTheme.faint))
                    .textFieldStyle(.plain)
                    .font(IslandTheme.text(13, .regular))
                    .foregroundStyle(IslandTheme.fg)
                    .focused($focused)
                    .onSubmit(add)
                    .disabled(board.busy)
                RoundButton(style: .white, symbol: "arrow.up", label: loc("Ajouter"), small: true, action: add)
            }
            .padding(.leading, 14)
            .padding(.trailing, 4)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 19).fill(Color.white.opacity(0.1)))
            .riseIn(0)

            if let hint { ActSub(text: hint).riseIn(1) }

            if board.items.isEmpty {
                ActSub(text: board.destination == .local ? loc("Rien à faire pour l'instant.") : loc("Rien pour aujourd'hui.")).riseIn(2)
            } else {
                // The cards of the agents' sheet (IslandAgents.swift): a group title, then one card a task
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: "\(loc("Mes tâches").uppercased()) · \(board.items.count)")
                        .font(IslandTheme.text(10.5, .bold)).tracking(0.8)
                        .foregroundStyle(Color(hex: "#F2C744"))
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(board.items) { card($0) }
                        }
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
                    }
                    .frame(height: min(max(listHeight, 1), Self.listLimit))
                }
                .riseIn(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear {
            focused = true
            board.opened()
        }
    }

    /// What was read in the text, where it goes, or what happened to the last task. Nothing
    /// for Yumi's own list, unless something happened.
    private var hint: String? {
        if let note = board.note, text.isEmpty { return note }
        if board.destination == .local { return nil }
        let draft = board.parser.parse(text)
        guard draft.day != nil else { return board.destinationLabel }
        return "\(board.destinationLabel) · \(when(draft))"
    }

    private func when(_ draft: QuickTaskDraft) -> String {
        guard let date = draft.day.flatMap({ Calendar.current.date(from: $0) }) else { return "" }
        var text: String
        if Calendar.current.isDateInToday(date) {
            text = loc("aujourd'hui")
        } else if Calendar.current.isDateInTomorrow(date) {
            text = loc("demain")
        } else {
            text = date.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(AppLanguage.locale))
        }
        if let time = draft.timeArgument, board.destination == .reminders { text += " " + loc("à \(time)") }
        return text
    }

    /// A task as an agent's card: the circle to tick, the task, when it is due or was written.
    private func card(_ item: QuickTaskItem) -> some View {
        let when = item.time.isEmpty ? item.added?.formatted(.relative(presentation: .named, unitsStyle: .abbreviated)) : item.time
        return HStack(spacing: 12) {
            Button { board.tick(item) } label: {
                Image(systemName: board.ticking.contains(item.id) ? "circle.dotted" : "circle")
                    .font(.system(size: 17))
                    .foregroundStyle(item.late ? IslandTheme.amber : IslandTheme.muted)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(loc("Marquer comme terminée"))
            .accessibilityLabel(loc("Marquer « \(item.title) » comme terminée"))
            Text(item.title)
                .font(IslandTheme.text(13.5, .bold))
                .foregroundStyle(IslandTheme.fg)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let when {
                Text(when)
                    .font(IslandTheme.text(11).monospacedDigit())
                    .foregroundStyle(item.late ? IslandTheme.amber : IslandTheme.muted)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.05)))
        .transition(.opacity.combined(with: .move(edge: .leading)))
    }

    private func add() {
        let typed = text
        guard typed.nonEmptyTrimmed != nil else { return }
        Task {
            if await board.add(typed) { text = "" }
            focused = true
        }
    }
}
