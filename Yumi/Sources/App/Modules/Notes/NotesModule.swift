import AppKit
import EventKit

/// The to-do (`TodoStore`), shown in the island, and the reminders of the Reminders app due
/// today or late, read for the agent's day once the user allowed it (not shown here).
@MainActor
final class NotesModule: YumiModule {
    let id = "notes"

    private let store: TodoStore
    private let eventStore = EKEventStore()
    private var tasks: [TodoItem] = []
    private var reminders: [ReminderItem] = []
    private var onChange: (@MainActor () -> Void)?
    private var observers: [NSObjectProtocol] = []
    private var refreshing: Task<Void, Never>?

    init(store: TodoStore = .local) {
        self.store = store
    }

    var snapshot: ModuleSnapshot { NotesSummary.snapshot(tasks: tasks) }

    /// On, but macOS does not let Yumi read the reminders.
    var runsWithoutAccess: Bool { onChange != nil && access != .granted }

    /// Incomplete reminders due today, for whoever needs more than the snapshot. nil while the
    /// module is stopped or the reminders cannot be read.
    func remindersDue(on day: Date, calendar: Calendar = .current) -> [ReminderItem]? {
        guard onChange != nil, access == .granted else { return nil }
        return reminders.filter { $0.due.map { calendar.isDate($0, inSameDayAs: day) } ?? false }
    }

    private var access: PermissionState {
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess:    return .granted
        case .notDetermined: return .notDetermined
        default:             return .denied
        }
    }

    // MARK: Lifecycle

    func start(onChange: @escaping @MainActor () -> Void) {
        self.onChange = onChange
        tasks = store.load()
        observers = [
            NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: eventStore, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.fetchReminders() }
            },
            // A task added or ticked in the island
            NotificationCenter.default.addObserver(forName: .todoChanged, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reloadTasks() }
            },
        ]
        // Reminders become due and days change without any notification, and the file can be
        // edited by hand: look again now and then.
        refreshing = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.tasks = self.store.load()
                self.fetchReminders()
                self.onChange?()
                try? await Task.sleep(for: .seconds(600), tolerance: .seconds(60))
            }
        }
    }

    func stop() {
        onChange = nil
        refreshing?.cancel()
        refreshing = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        reminders = []
    }

    private func reloadTasks() {
        tasks = store.load()
        onChange?()
    }

    // MARK: Actions

    /// The list is written and ticked in the island's sheet; the button opens the file itself.
    func perform(_ action: ModuleAction) {
        guard action == .primary else { return }
        store.ensureFileExists()
        NSWorkspace.shared.open(store.fileURL)
    }

    // MARK: Reminders

    /// Incomplete reminders due on one day, read from Rappels when asked. nil while the module is
    /// stopped or without access.
    func reminders(on day: Date, calendar: Calendar = .current) async -> [ReminderItem]? {
        guard onChange != nil, access == .granted else { return nil }
        let start = calendar.startOfDay(for: day)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return nil }
        let predicate = eventStore.predicateForIncompleteReminders(withDueDateStarting: start, ending: end, calendars: nil)
        return await withCheckedContinuation { continuation in
            // EventKit answers on its own queue: the closure must not be isolated to the main actor.
            eventStore.fetchReminders(matching: predicate) { @Sendable found in
                let items = (found ?? []).map { reminder in
                    let components = reminder.dueDateComponents
                    return ReminderItem(id: reminder.calendarItemIdentifier, title: reminder.title ?? loc("Rappel"),
                                        due: components.flatMap { calendar.date(from: $0) }, hasTime: components?.hour != nil)
                }
                continuation.resume(returning: items)
            }
        }
    }

    /// Reads the incomplete reminders due up to the end of today. Does nothing without the permission.
    private func fetchReminders() {
        guard access == .granted else {
            if !reminders.isEmpty { reminders = []; onChange?() }
            return
        }
        let calendar = Calendar.current
        let endOfToday = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date()))
        let predicate = eventStore.predicateForIncompleteReminders(withDueDateStarting: nil, ending: endOfToday, calendars: nil)
        // EventKit answers on its own queue: the closure must not be isolated to the main actor,
        // or Swift stops the app the moment it runs
        eventStore.fetchReminders(matching: predicate) { @Sendable [weak self] found in
            let items = (found ?? []).map { reminder in
                let components = reminder.dueDateComponents
                return ReminderItem(id: reminder.calendarItemIdentifier,
                                    title: reminder.title ?? loc("Rappel"),
                                    due: components.flatMap { calendar.date(from: $0) },
                                    hasTime: components?.hour != nil)
            }
            Task { @MainActor in
                guard let self, self.onChange != nil, items != self.reminders else { return }
                self.reminders = items
                self.onChange?()
            }
        }
    }
}
