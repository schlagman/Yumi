import AppKit

/// The coding agents, as a module: every session of every terminal (Claude Code, Codex,
/// Gemini CLI…), the one that needs you first.
@MainActor
final class ClaudeCodeModule: YumiModule {
    let id = "claude-code"

    private var sessions: [Session] = []
    /// The list of the activity view: every session, a finished one for a moment more.
    private var board = SessionBoard()
    /// Wakes the module when a finished session leaves the list.
    private var departure: Task<Void, Never>?
    /// Looks every minute for the sessions the Claude app archived, while one of them is listed.
    private var archiveWatch: Task<Void, Never>?
    private var rowObserver: NSObjectProtocol?
    private var openedObserver: NSObjectProtocol?
    private var closedObserver: NSObjectProtocol?
    private var onChange: (@MainActor () -> Void)?
    /// Shows the sessions in the island (the pending approval if there is one).
    private let onShow: @MainActor () -> Void
    /// Ends a session in the store, as its `SessionEnd` hook would.
    private let onClose: @MainActor (SessionID) -> Void

    /// True when Claude Code is on the Mac but Yumi's hooks are not in its settings: Yumi sees
    /// no session. Read when the module starts and after each install.
    private let hooksMissing: @MainActor () -> Bool
    /// Opens the settings on the hooks, where the change is shown before anything is written.
    private let onInstallHooks: @MainActor () -> Void
    private var missing = false

    init(onShow: @escaping @MainActor () -> Void, onClose: @escaping @MainActor (SessionID) -> Void = { _ in },
         hooksMissing: @escaping @MainActor () -> Bool = { false },
         onInstallHooks: @escaping @MainActor () -> Void = {}) {
        self.onShow = onShow
        self.onClose = onClose
        self.hooksMissing = hooksMissing
        self.onInstallHooks = onInstallHooks
    }

    /// What the chat is doing, while it answers through Claude Code; nil when it is idle.
    private var chat: ChatAnnouncement?

    var snapshot: ModuleSnapshot {
        let journals = ClaudeSessionJournals.shared.journals
        var snapshot = ClaudeSessions.snapshot(sessions, hooksMissing: missing, journals: journals)
        snapshot.rows = board.rows(journals: journals)
        // A session waiting for the user stays ahead of the chat's own activity.
        if snapshot.live == nil, let chat {
            snapshot.live = ModuleLive(text: chat.text,
                                       priority: chat.needsUser ? ModuleLivePriority.attention : ModuleLivePriority.activity)
        }
        // Finished turns not opened yet: above a session at work, below an approval or the chat.
        let toSeePriority = ClaudeSessions.workingPriority + 10
        if board.toSee > 0, (snapshot.live?.priority ?? .min) < toSeePriority {
            snapshot.live = ModuleLive(text: loc("\(FrenchText.count(board.toSee, "session", "sessions")) à voir"),
                                       priority: toSeePriority,
                                       controls: [ModuleControl(id: ModuleAction.primary.rawValue, symbol: "eye.fill", label: loc("Voir"))])
        }
        return snapshot
    }

    /// Tells the folded island what the chat is doing. Pass nil when the answer is complete.
    func announceChat(_ announcement: ChatAnnouncement?) {
        guard announcement != chat else { return }
        chat = announcement
        onChange?()
    }

    func start(onChange: @escaping @MainActor () -> Void) {
        self.onChange = onChange
        missing = hooksMissing()
        ClaudeSessionJournals.shared.onChange = { [weak self] in self?.onChange?() }
        rowObserver = NotificationCenter.default.addObserver(forName: .moduleRowAction, object: nil, queue: .main) { [weak self] note in
            guard note.userInfo?["module"] as? String == "claude-code", let row = note.userInfo?["row"] as? String else { return }
            MainActor.assumeIsolated { _ = self?.open(row) }
        }
        // The pill and the approval card open a session without going through the list.
        openedObserver = NotificationCenter.default.addObserver(forName: Self.sessionOpened, object: nil, queue: .main) { [weak self] note in
            guard let id = note.userInfo?["session"] as? String else { return }
            MainActor.assumeIsolated { self?.seen(id) }
        }
        closedObserver = NotificationCenter.default.addObserver(forName: Self.sessionClosed, object: nil, queue: .main) { [weak self] note in
            guard let id = note.userInfo?["session"] as? String else { return }
            MainActor.assumeIsolated { self?.close(id) }
        }
    }

    /// Posted with the session's id (`"session"`) when Yumi brings a session forward from outside the module.
    static let sessionOpened = Notification.Name("app.yumi.claude-session-opened")
    /// Posted with the session's id (`"session"`) when the person closes a session in the island.
    static let sessionClosed = Notification.Name("app.yumi.claude-session-closed")

    func stop() {
        onChange = nil
        sessions = []
        board = SessionBoard()
        chat = nil
        departure?.cancel()
        departure = nil
        archiveWatch?.cancel()
        archiveWatch = nil
        ClaudeSessionJournals.shared.onChange = nil
        if let rowObserver { NotificationCenter.default.removeObserver(rowObserver) }
        rowObserver = nil
        if let openedObserver { NotificationCenter.default.removeObserver(openedObserver) }
        openedObserver = nil
        if let closedObserver { NotificationCenter.default.removeObserver(closedObserver) }
        closedObserver = nil
    }

    func receive(_ event: YumiEvent, sessions: [SessionID: Session]) {
        let ordered = ClaudeSessions.ordered(sessions)
        guard ordered != self.sessions else { return }
        self.sessions = ordered
        board.update(ordered)
        // A journal lives as long as its session is in the store (its context carries from turn to
        // turn, even once seen) or in the list (a finished one, a moment more)
        ClaudeSessionJournals.shared.keep(only: Set(board.rows().map(\.id) + ordered.map(\.id.value)))
        scheduleDeparture()
        watchArchives()
        onChange?()
    }

    /// The person closed the session in Yumi, or the Claude app archived it: it leaves the list
    /// at once and the store ends it. Its next hook, if it has one, brings it back.
    private func close(_ id: String) {
        board.forget(id)
        onClose(SessionID(id))
        onChange?()
    }

    /// Closing a session in the Claude app sends no hook: its file says so. Checked every minute
    /// while a session of the app is listed, never in filming mode (nothing personal is read).
    private func watchArchives() {
        guard archiveWatch == nil, !StudioMode.isOn, sessions.contains(where: { $0.origin?.hostSessionID.isEmpty == false }) else { return }
        archiveWatch = Task { [weak self] in
            while true {
                try? await Task.sleep(for: .seconds(60), tolerance: .seconds(15))
                guard !Task.isCancelled, let self else { return }
                let hosted = self.sessions.compactMap { session in
                    session.origin.flatMap { $0.hostSessionID.isEmpty ? nil : (session.id.value, $0.hostSessionID) }
                }
                guard !hosted.isEmpty else { return self.archiveWatch = nil }
                for (id, host) in hosted where ClaudeAppCard.isArchived(host) { self.close(id) }
            }
        }
    }

    /// A finished session leaves the list on its own, without waiting for another event.
    private func scheduleDeparture() {
        departure?.cancel()
        guard let next = board.nextDeparture() else { return departure = nil }
        departure = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(1, next.timeIntervalSinceNow)), tolerance: .seconds(5))
            guard !Task.isCancelled, let self else { return }
            self.board.update(self.sessions)
            self.scheduleDeparture()
            self.onChange?()
        }
    }

    /// Brings forward the application a session runs in (a line, "Voir" or "Ouvrir"), and a
    /// finished turn counts as seen. Returns false when the host is unknown.
    private func open(_ id: String?) -> Bool {
        // A turn already seen has left the list but is still in the store.
        let session = id.flatMap { id in board.session(id) ?? sessions.first { $0.id.value == id } }
        guard let id, Self.bringToFront(session?.origin) else { return false }
        seen(id)
        return true
    }

    /// A finished turn the person opened leaves the list.
    private func seen(_ id: String) {
        guard board.toSee > 0 else { return }
        board.markSeen(id)
        onChange?()
    }

    func perform(_ action: ModuleAction) {
        switch action {
        case .primary where missing && sessions.isEmpty:
            onInstallHooks()
            missing = hooksMissing()
        case .primary:
            // A pending approval is answered in the island. Otherwise "Voir" goes where the
            // conversation at the head of the list is (a question, then the turn finished longest
            // ago): the application the session runs in, whichever it is.
            let approvalPending = sessions.contains {
                if case .requestingPermission = $0.activity { return true }
                return false
            }
            if approvalPending || !open(board.head ?? sessions.first?.id.value) { onShow() }
        case .secondary:
            _ = open(sessions.first?.id.value)
        case .previous:
            break
        }
    }

    /// How a file reached a session.
    enum HandOff: Equatable, Sendable {
        /// Its path is typed at the session's prompt: the person adds a word and presses Return.
        case typed
        /// Its path is in the clipboard and the session is in front: the person pastes it.
        case copied
    }

    /// Gives a file to a session: its path, quoted for the shell, typed at the prompt where the
    /// terminal allows it (iTerm2), otherwise copied to the clipboard. Nothing is sent: Return
    /// stays the person's. Nil when the session's host is unknown.
    @MainActor
    static func hand(_ file: URL, to origin: SessionOrigin?) async -> HandOff? {
        guard let origin, let bundleID = SessionHost.bundleID(for: origin) else { return nil }
        let path = TerminalTab.shellQuoted(file.path) + " "
        bringToFront(origin)
        let typed = await Task.detached { TerminalTab.type(path, into: origin, bundleID: bundleID) }.value
        if typed { return .typed }
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(path, forType: .string)
        return .copied
    }

    /// Brings the application a session runs in to the front. The Claude app opens the session
    /// itself from its link; an editor reopens the project folder, which focuses the right window
    /// when several are open; Terminal and iTerm2 select the session's tab. Returns false when the
    /// host is unknown.
    @discardableResult
    static func bringToFront(_ origin: SessionOrigin?) -> Bool {
        if let link = SessionHost.deepLink(for: origin), NSWorkspace.shared.open(link) { return true }
        guard let origin, let bundleID = SessionHost.bundleID(for: origin) else { return false }
        let workspace = NSWorkspace.shared
        if SessionHost.isEditor(origin), !origin.workingDirectory.isEmpty,
           let application = workspace.urlForApplication(withBundleIdentifier: bundleID) {
            workspace.open([URL(fileURLWithPath: origin.workingDirectory)], withApplicationAt: application,
                           configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
        } else if let running = workspace.runningApplications.first(where: { $0.bundleIdentifier == bundleID }) {
            running.activate()
            // Then, where the terminal can say so, the tab the session runs in.
            TerminalTab.select(origin, bundleID: bundleID)
        } else if let application = workspace.urlForApplication(withBundleIdentifier: bundleID) {
            workspace.openApplication(at: application, configuration: NSWorkspace.OpenConfiguration(),
                                      completionHandler: nil)
        } else {
            return false
        }
        return true
    }
}

/// One line about the chat's answer in progress, for the folded island.
struct ChatAnnouncement: Equatable, Sendable {
    /// "Écrit bonjour.txt", "Lance swift test", "Yumi répond".
    var text: String
    /// True while the chat waits for a permission.
    var needsUser = false

    init?(_ live: ChatLive?) {
        guard let live else { return nil }
        text = ChatLiveTracker.headline(live)
        needsUser = live.activity?.kind == .waiting
    }
}
