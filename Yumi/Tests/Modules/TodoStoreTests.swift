import Testing
import Foundation

@Suite struct TodoStoreTests {
    private func makeStore() -> TodoStore {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("yumi-todo-\(UUID().uuidString)")
        return TodoStore(fileURL: folder.appendingPathComponent("todo.txt"))
    }

    private let noon = Date(timeIntervalSince1970: 1_797_000_000)

    @Test func tasksAreKeptInOrderWithTheirDateAndATickedOneIsGone() {
        let store = makeStore()
        defer { try? FileManager.default.removeItem(at: store.fileURL.deletingLastPathComponent()) }
        #expect(store.load().isEmpty)
        #expect(store.add("  Appeler\nLéa demain ", now: noon) == "Appeler Léa demain")
        #expect(store.add("Acheter du pain", now: noon) == "Acheter du pain")
        #expect(store.load().map(\.text) == ["Appeler Léa demain", "Acheter du pain"])
        // Kept to the minute
        #expect(store.load().first?.added.map { abs($0.timeIntervalSince(noon)) < 60 } == true)

        #expect(store.remove("Appeler Léa demain"))
        #expect(store.load().map(\.text) == ["Acheter du pain"])
        // Ticked twice, or erased by hand meanwhile: nothing to do, nothing wrong
        #expect(store.remove("Appeler Léa demain"))
        #expect(store.remove("Acheter du pain"))
        #expect(store.load().isEmpty)
    }

    @Test func emptyTextAndATaskAlreadyListedAreRefused() {
        let store = makeStore()
        defer { try? FileManager.default.removeItem(at: store.fileURL.deletingLastPathComponent()) }
        #expect(store.add(" \n ") == nil)
        #expect(store.add("Payer le loyer") != nil)
        #expect(store.add("Répondre à Paul") != nil)
        #expect(store.add("Payer le loyer") == nil)
        #expect(store.load().map(\.text) == ["Payer le loyer", "Répondre à Paul"])
    }

    @Test func linesWrittenByHandAreRead() throws {
        let store = makeStore()
        defer { try? FileManager.default.removeItem(at: store.fileURL.deletingLastPathComponent()) }
        store.ensureFileExists()
        #expect(store.load().isEmpty)
        try "un\n\n  [urgent] deux  \n[2026-12-18 16:20] trois\nun".write(to: store.fileURL, atomically: true, encoding: .utf8)
        #expect(store.load().map(\.text) == ["un", "[urgent] deux", "trois", "un"])
        #expect(store.load().map { $0.added != nil } == [false, false, true, false])
        // Two identical lines: one tick erases one of them
        #expect(store.remove("un"))
        #expect(store.remove("trois"))
        #expect(store.load().map(\.text) == ["[urgent] deux", "un"])
    }

    @Test func longTextIsCut() {
        let cleaned = TodoStore.clean(String(repeating: "a", count: 500))
        #expect(cleaned.count == TodoStore.maxLength)
        #expect(cleaned.hasSuffix("…"))
    }
}

@Suite struct ToDoSummaryTests {
    @Test func nothingYet() {
        let snapshot = NotesSummary.snapshot(tasks: [])
        #expect(snapshot.name == "À faire")
        #expect(snapshot.status == "")
        #expect(snapshot.title == "Rien à faire pour l'instant.")
        #expect(snapshot.rows.isEmpty)
    }

    @Test func everyTaskIsALineInItsOrder() {
        let snapshot = NotesSummary.snapshot(tasks: [TodoItem(text: "Appeler Léa", added: nil), TodoItem(text: "Appeler Léa", added: nil),
                                                     TodoItem(text: "Courses", added: nil)])
        #expect(snapshot.status == "3")
        #expect(snapshot.title == "3 tâches à faire.")
        #expect(snapshot.subtitle == "Appeler Léa")
        #expect(snapshot.rows.map(\.title) == ["Appeler Léa", "Appeler Léa", "Courses"])
        // Two identical tasks stay two lines
        #expect(Set(snapshot.rows.map(\.id)).count == 3)
        #expect(NotesSummary.snapshot(tasks: [TodoItem(text: "Courses", added: nil)]).title == "Une tâche à faire.")
    }
}
