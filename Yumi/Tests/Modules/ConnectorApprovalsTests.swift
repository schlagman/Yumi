import Testing
import Foundation

@Suite struct ConnectorApprovalsTests {
    private static func use(_ id: String, _ name: String) -> String {
        #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"\#(id)","name":"\#(name)","input":{}}]}}"#
    }

    private static func result(_ id: String, _ decision: String) -> String {
        #"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"\#(id)","content":"ok"}]},"permissionDecision":\#(decision)}"#
    }

    private static let transcript = [
        #"ion":{"ruleSource":"mcpServerPolicy"}}"#,  // cut by the read of the tail
        use("t1", "mcp__sheets__update_values"),
        result("t1", #"{"decision":"accept","source":"user_temporary","ruleSource":"mcpServerPolicy","grantScope":"once"}"#),
        use("t2", "mcp__sheets__get_values"),
        result("t2", #"{"decision":"accept","source":"config"}"#),
        #"{"type":"assistant","message":{"content":[{"type":"text","text":"ruleSource mcpServerPolicy"}]}}"#,
    ].joined(separator: "\n")

    @Test func onlyTheCallsTheConnectorRuleSentToTheApp() {
        #expect(ConnectorApprovals.appOnlyTools(inTranscript: Self.transcript) == ["mcp__sheets__update_values": true, "mcp__sheets__get_values": false])
        #expect(ConnectorApprovals.appOnlyTools(inTranscript: "").isEmpty)
    }

    @Test func remembersWhatATranscriptTaught() throws {
        let defaults = try #require(UserDefaults(suiteName: "ConnectorApprovalsTests"))
        defaults.removePersistentDomain(forName: "ConnectorApprovalsTests")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("yumi-\(UUID().uuidString).jsonl")
        try Self.transcript.write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }

        #expect(!ConnectorApprovals.isAppOnly("mcp__sheets__update_values", defaults: defaults))
        ConnectorApprovals.learn(fromTranscript: file.path, defaults: defaults)
        #expect(ConnectorApprovals.isAppOnly("mcp__sheets__update_values", defaults: defaults))
        #expect(!ConnectorApprovals.isAppOnly("mcp__sheets__get_values", defaults: defaults))
        // Only a transcript file is read
        ConnectorApprovals.learn(fromTranscript: "/dev/stdin", defaults: defaults)
        #expect(defaults.stringArray(forKey: ConnectorApprovals.key) == ["mcp__sheets__update_values"])
    }
    @Test func theLatestDecisionWins() {
        let ruled = #"{"decision":"accept","source":"user_temporary","ruleSource":"mcpServerPolicy"}"#
        func verdict(_ decisions: String...) -> Bool? {
            let lines = decisions.enumerated().flatMap { [Self.use("t\($0)", "mcp__figma__upload_assets"), Self.result("t\($0)", $1)] }
            return ConnectorApprovals.appOnlyTools(inTranscript: lines.joined(separator: "\n"))["mcp__figma__upload_assets"]
        }
        // Set to "always allow" since: plan mode asks, and Yumi may answer
        #expect(verdict(ruled, #"{"decision":"accept","source":"user_temporary","reasonCode":"mode:plan"}"#) == false)
        #expect(verdict(#"{"decision":"accept","source":"config"}"#, ruled) == true)
        // A refusal from elsewhere teaches nothing
        #expect(verdict(ruled, #"{"decision":"reject","reasonType":"hook","source":"hook"}"#) == true)
        #expect(verdict(#"{"decision":"reject","reasonType":"classifier","source":"config"}"#) == nil)
    }

    @Test func forgetsAToolTheConnectorNoLongerAsksFor() throws {
        let suite = "ConnectorApprovalsTests.forgets"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["mcp__figma__upload_assets", "mcp__sheets__get_values"], forKey: ConnectorApprovals.key)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("yumi-\(UUID().uuidString).jsonl")
        try Self.transcript.write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }

        ConnectorApprovals.learn(fromTranscript: file.path, defaults: defaults)
        #expect(defaults.stringArray(forKey: ConnectorApprovals.key) == ["mcp__figma__upload_assets", "mcp__sheets__update_values"])
    }
}
