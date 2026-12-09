import Foundation

/// The connector tools whose approval only the Claude app can give. A connector set to ask before
/// a tool runs ("needs approval" in Claude's connector settings) is asked in the app, which has the
/// request read to the end: Claude Code does not take a hook's answer for it (Claude's logs,
/// checked on 9 December 2026), so the island sends the person there instead of offering buttons that do nothing.
/// The hook does not say which tools these are: the transcript notes each such call with
/// `"ruleSource":"mcpServerPolicy"`, and Yumi remembers the tool from then on.
enum ConnectorApprovals {
    static let key = "claude.appOnlyTools"

    /// The tools of the calls a connector's own rule sent to the app, in a piece of a transcript
    /// (one JSON object per line; a line cut at the start of the piece is skipped).
    static func appOnlyTools(inTranscript text: String) -> Set<String> {
        var gated: Set<String> = []
        var names: [String: String] = [:]
        for line in text.split(separator: "\n") {
            let ruled = line.contains("mcpServerPolicy")
            guard ruled || line.contains(#""tool_use""#),
                  let object = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                  let content = (object["message"] as? [String: Any])?["content"] as? [[String: Any]] else { continue }
            if ruled, (object["permissionDecision"] as? [String: Any])?["ruleSource"] as? String == "mcpServerPolicy" {
                gated.formUnion(content.compactMap { $0["tool_use_id"] as? String })
            }
            for part in content where part["type"] as? String == "tool_use" {
                if let id = part["id"] as? String, let name = part["name"] as? String { names[id] = name }
            }
        }
        return Set(gated.compactMap { names[$0] }.filter { $0.hasPrefix("mcp__") })
    }

    /// Adds what the end of a session's transcript teaches. Only a regular `.jsonl` file is read:
    /// the path comes from the hook, and a pipe would block.
    static func learn(fromTranscript path: String, defaults: UserDefaults = .standard) {
        guard path.hasSuffix(".jsonl"),
              (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
              let tail = SessionText.readTail(path, bytes: 524_288) else { return }
        let found = appOnlyTools(inTranscript: tail)
        let known = Set(defaults.stringArray(forKey: key) ?? [])
        guard !found.isSubset(of: known) else { return }
        defaults.set(Array(known.union(found)).sorted(), forKey: key)
    }

    /// True when the app keeps this tool's approval for itself.
    static func isAppOnly(_ tool: String, defaults: UserDefaults = .standard) -> Bool {
        defaults.stringArray(forKey: key)?.contains(tool) == true
    }
}
