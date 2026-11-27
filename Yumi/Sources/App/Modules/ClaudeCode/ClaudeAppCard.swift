import Foundation

/// What Yumi reads from the Claude app's file of one session
/// (`~/Library/Application Support/Claude/claude-code-sessions/*/*/local_….json`). That file is not
/// documented: only these fields are read, and a file of another shape gives nil, never a crash.
struct ClaudeAppCard: Equatable, Sendable {
    /// The app's own id of the session, `local_…`: opens it with `claude://claude.ai/epitaxy/<id>`.
    var sessionID: String
    /// The scheduled task that started this session (its folder in `~/.claude/scheduled-tasks/`). Nil for a session started by hand.
    var routine: String?
    var created: Date
    var lastActivity: Date
    /// Turns finished so far: 0 for a run that never got to the end of one.
    var completedTurns: Int
    /// The app's summary of the last turn, nil without one.
    var summary: String?
    /// The app says the session waits for the person.
    var needsAction: Bool

    static let folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Claude/claude-code-sessions")

    static func decode(_ data: Data) -> ClaudeAppCard? {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let id = json["sessionId"] as? String, id.wholeMatch(of: /local_[0-9a-f-]{36}/) != nil,
              let created = json["createdAt"] as? Double, let last = json["lastActivityAt"] as? Double else { return nil }
        let summary = json["postTurnSummary"] as? [String: Any]
        // The task id names a file of Yumi's reports: never a path.
        let routine = (json["scheduledTaskId"] as? String).flatMap { $0.wholeMatch(of: /[A-Za-z0-9_][A-Za-z0-9._-]{0,99}/) != nil ? $0 : nil }
        return ClaudeAppCard(sessionID: id, routine: routine,
                             created: Date(timeIntervalSince1970: created / 1000),
                             lastActivity: Date(timeIntervalSince1970: last / 1000),
                             completedTurns: json["completedTurns"] as? Int ?? 0,
                             summary: (summary?["status_detail"] as? String).flatMap { SessionText.oneLine($0, limit: 140) },
                             needsAction: summary?["needs_action"] as? Bool ?? false)
    }

    /// The person closed the session in the app's list (`isArchived`): the app ends it without a
    /// hook. Reads only the head of the file, where the field sits (within 6 KB in every file seen).
    /// False when the id, the file or the field is not found.
    static func isArchived(_ sessionID: String, in folder: URL = folder) -> Bool {
        guard sessionID.wholeMatch(of: /local_[0-9a-f-]{36}/) != nil else { return false }
        let files = FileManager.default
        for account in (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            for space in (try? files.contentsOfDirectory(at: account, includingPropertiesForKeys: nil)) ?? [] {
                let url = space.appendingPathComponent(sessionID + ".json")
                // A link is never followed, nor anything that is not a file (a pipe would block)
                guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
                      let handle = try? FileHandle(forReadingFrom: url) else { continue }
                defer { try? handle.close() }
                let head = String(decoding: (try? handle.read(upToCount: 16_384)) ?? Data(), as: UTF8.self)
                return head.contains(/"isArchived"\s*:\s*true/)
            }
        }
        return false
    }

    /// A file already looked at: its date, and the run it holds (nil when it holds none).
    struct Seen: Equatable, Sendable {
        var modified: Date
        var card: ClaudeAppCard?
    }

    /// The runs of scheduled tasks, from the app's files. A file whose date has not changed since
    /// `known` is not opened again: the app keeps every session, so the folder only grows.
    /// Files of other sessions are skipped before being parsed, and files over 5 MB are not read
    /// (same limit as the hook script).
    static func scheduledRuns(in folder: URL = folder, known: [String: Seen] = [:]) -> (runs: [ClaudeAppCard], known: [String: Seen]) {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys))
        var seen: [String: Seen] = [:]
        while let url = files?.nextObject() as? URL {
            guard url.pathExtension == "json", url.lastPathComponent.hasPrefix("local_"),
                  // A link is never followed: it could lead to a huge file
                  let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true,
                  let modified = values.contentModificationDate else { continue }
            if let old = known[url.path], old.modified == modified {
                seen[url.path] = old
                continue
            }
            var card: ClaudeAppCard?
            if (values.fileSize ?? .max) <= 5_000_000, let data = try? Data(contentsOf: url),
               data.range(of: Data("scheduledTaskId".utf8)) != nil, let read = decode(data), read.routine != nil {
                card = read
            }
            seen[url.path] = Seen(modified: modified, card: card)
        }
        return (seen.values.compactMap(\.card), seen)
    }
}
