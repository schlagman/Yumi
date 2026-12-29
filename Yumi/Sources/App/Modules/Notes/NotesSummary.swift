import Foundation

/// A reminder from the Reminders app that is due today or late.
struct ReminderItem: Equatable, Sendable {
    let id: String
    var title: String
    var due: Date?
    /// False when the reminder is due on a day, without a time.
    var hasTime: Bool
}

enum NotesSummary {
    /// Reminders due first, the most overdue on top; reminders without a date last.
    static func ordered(_ reminders: [ReminderItem]) -> [ReminderItem] {
        reminders.sorted { a, b in
            switch (a.due, b.due) {
            case let (x?, y?): return x != y ? x < y : a.title < b.title
            case (_?, nil):    return true
            case (nil, _?):    return false
            case (nil, nil):   return a.title < b.title
            }
        }
    }

    /// The to-do, as the island shows it: how many tasks, the first one, and one line per task.
    static func snapshot(tasks: [TodoItem]) -> ModuleSnapshot {
        let title = switch tasks.count {
        case 0: loc("Rien à faire pour l'instant.")
        case 1: loc("Une tâche à faire.")
        default: loc("\(tasks.count) tâches à faire.")
        }
        var snapshot = ModuleSnapshot(id: "notes", name: loc("À faire"), colorHex: "#F2C744",
                                      status: tasks.isEmpty ? "" : "\(tasks.count)", title: title,
                                      subtitle: tasks.first?.text ?? loc("Écris ta première tâche."),
                                      primaryAction: loc("Ouvrir"))
        // The place in the list keeps two identical lines apart
        snapshot.rows = tasks.enumerated().map { index, task in
            ModuleRow(id: "\(index)|\(task.text)", title: task.text, detail: "", state: .neutral, label: "", date: task.added)
        }
        return snapshot.withSymbols("checklist")
    }
}
