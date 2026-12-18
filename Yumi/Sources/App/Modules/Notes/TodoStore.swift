import Foundation

/// A task of the to-do: its text, and when Yumi wrote it (nil for a line typed in the file by hand).
struct TodoItem: Equatable, Sendable {
    var text: String
    var added: Date?
}

/// The to-do: one task per line in a plain text file the person can open and edit, a line Yumi
/// writes starting with "[2026-12-18 16:20] ". A ticked task is erased, not kept as done.
/// Nothing leaves the Mac.
struct TodoStore: Sendable {
    static let maxLength = 280
    static var local: TodoStore { TodoStore(fileURL: AppIdentity.supportDirectory.appendingPathComponent("todo.txt")) }

    let fileURL: URL

    /// The tasks in the order they were written.
    func load() -> [TodoItem] { lines().map(Self.item) }

    /// Adds a task at the end. Returns the text kept, or nil when there was nothing to keep
    /// (empty text, a task already on the list) or the file could not be written.
    @discardableResult
    func add(_ text: String, now: Date = Date()) -> String? {
        let task = Self.clean(text)
        let lines = lines()
        guard !task.isEmpty, !lines.contains(where: { Self.item($0).text == task }),
              save(lines + ["[\(Self.stamp.string(from: now))] \(task)"]) else { return nil }
        return task
    }

    /// Erases the task. False when it could not be written (it was gone already counts as done).
    @discardableResult
    func remove(_ task: String) -> Bool {
        var lines = lines()
        guard let index = lines.firstIndex(where: { Self.item($0).text == task }) else { return true }
        lines.remove(at: index)
        return save(lines)
    }

    /// Creates the file if needed, so it can be opened before the first task.
    func ensureFileExists() {
        if !FileManager.default.fileExists(atPath: fileURL.path) { _ = save([]) }
    }

    /// One line, no surrounding space, capped.
    static func clean(_ text: String) -> String {
        let oneLine = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return oneLine.count > maxLength ? String(oneLine.prefix(maxLength - 1)) + "…" : oneLine
    }

    private func lines() -> [String] {
        guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else { return [] }
        return content.split(whereSeparator: \.isNewline).compactMap { String($0).nonEmptyTrimmed }
    }

    private func save(_ lines: [String]) -> Bool {
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        return (try? lines.map { $0 + "\n" }.joined().write(to: fileURL, atomically: true, encoding: .utf8)) != nil
    }

    /// "[2026-12-18 16:20] Appeler Léa": the date is Yumi's. "[urgent] Appeler Léa" is all text.
    private static func item(_ line: String) -> TodoItem {
        guard line.hasPrefix("["), let end = line.firstIndex(of: "]"),
              let date = stamp.date(from: String(line[line.index(after: line.startIndex)..<end])),
              let text = String(line[line.index(after: end)...]).nonEmptyTrimmed else { return TodoItem(text: line, added: nil) }
        return TodoItem(text: text, added: date)
    }

    private static var stamp: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }
}

extension Notification.Name {
    /// Posted when the island added or ticked a task: the module shows the list again.
    static let todoChanged = AppIdentity.notification("todoChanged")
}
