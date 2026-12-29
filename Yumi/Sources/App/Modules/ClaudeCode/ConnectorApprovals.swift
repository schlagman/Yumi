import Foundation

/// The connector tools whose approval only the Claude app can give. A connector set to ask before
/// a tool runs ("needs approval" in Claude's connector settings) is asked in the app, which has the
/// request read to the end: Claude Code does not take a hook's answer for it (Claude's logs,
/// checked on 9 December 2026), so the island sends the person there instead of offering buttons that do nothing.
/// The hook does not say which tools these are: the transcript notes each such call with
/// `"ruleSource":"mcpServerPolicy"`, and Yumi remembers the tool until it is accepted another way.
enum ConnectorApprovals {
    static let key = "claude.appOnlyTools"

    /// What the latest decision on each connector tool says, in a piece of a transcript (one JSON object
    /// per line; a line cut at the start of the piece is skipped): true when the connector's own rule sent
    /// the call to the app, false when it was accepted any other way, so that rule no longer applies.
    static func appOnlyTools(inTranscript text: String) -> [String: Bool] {
        var latest: [String: Bool] = [:]
        var names: [String: String] = [:]
        for line in text.split(separator: "\n") {
            guard line.contains(#""permissionDecision""#) || line.contains(#""tool_use""#),
                  let object = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                  let content = (object["message"] as? [String: Any])?["content"] as? [[String: Any]] else { continue }
            for part in content where part["type"] as? String == "tool_use" {
                if let id = part["id"] as? String, let name = part["name"] as? String { names[id] = name }
            }
            guard let decision = object["permissionDecision"] as? [String: Any] else { continue }
            let ruled = decision["ruleSource"] as? String == "mcpServerPolicy"
            // A refusal from elsewhere (a hook, auto mode) says nothing about the connector's rule.
            guard ruled || decision["decision"] as? String == "accept" else { continue }
            for id in content.compactMap({ $0["tool_use_id"] as? String }) {
                if let name = names[id], name.hasPrefix("mcp__") { latest[name] = ruled }
            }
        }
        return latest
    }

    /// Keeps what the end of a session's transcript teaches, and forgets a tool whose connector no longer
    /// asks: its requests can be answered from the island again. Only a regular `.jsonl` file is read:
    /// the path comes from the hook, and a pipe would block.
    static func learn(fromTranscript path: String, defaults: UserDefaults = .standard) {
        guard path.hasSuffix(".jsonl"),
              (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
              let tail = SessionText.readTail(path, bytes: 524_288) else { return }
        let known = Set(defaults.stringArray(forKey: key) ?? [])
        var tools = known
        for (tool, appOnly) in appOnlyTools(inTranscript: tail) {
            if appOnly { tools.insert(tool) } else { tools.remove(tool) }
        }
        guard tools != known else { return }
        defaults.set(tools.sorted(), forKey: key)
    }

    /// True when the app keeps this tool's approval for itself.
    static func isAppOnly(_ tool: String, defaults: UserDefaults = .standard) -> Bool {
        defaults.stringArray(forKey: key)?.contains(tool) == true
    }
}
