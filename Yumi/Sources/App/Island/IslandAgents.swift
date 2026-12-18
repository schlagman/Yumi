import SwiftUI

// MARK: - The agents' sheet (the Agents page of estebanbaigts/Yumi, in this island's sheet)
//
// Every session is a card: the project and its branch, the agent and its model, what it does
// and since when. They are grouped in those working, those waiting for the person, and the
// others. A click shows one in full (SessionLive), with its buttons.

struct AgentsSheet: View {
    let rows: [ModuleRow]
    /// The session shown in full. Nil: the cards.
    @State private var opened: String?
    @State private var listHeight: CGFloat = 0

    private let blue = Color(hex: "#5B8CFF")
    /// Past this, the cards scroll: the island stays under `IslandConst.openHeightMax`.
    private static let listLimit: CGFloat = 250

    var body: some View {
        if let row = rows.first(where: { $0.id == opened }) {
            detail(row)
        } else {
            HStack(alignment: .top, spacing: 14) {
                YumiSlot(width: 52)
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 10) {
                        group(rows.filter { $0.state == .busy }, title: loc("Travaillent"), color: blue)
                        group(rows.filter { $0.state == .waiting }, title: loc("T'attendent"), color: IslandTheme.amber)
                        group(rows.filter { $0.state != .busy && $0.state != .waiting }, title: loc("Terminés"), color: IslandTheme.muted)
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
                }
                .frame(height: min(max(listHeight, 1), Self.listLimit))
            }
        }
    }

    @ViewBuilder private func group(_ rows: [ModuleRow], title: String, color: Color) -> some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: "\(title.uppercased()) · \(rows.count)")
                    .font(IslandTheme.text(10.5, .bold)).tracking(0.8)
                    .foregroundStyle(color)
                ForEach(rows) { card($0, color: color) }
            }
        }
    }

    /// One session in full: back to the cards, close it, open it where it runs.
    private func detail(_ row: ModuleRow) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Button { withAnimation(.islandSpring(0.4)) { opened = nil } } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(.system(size: 11, weight: .bold))
                        Text(loc("Tous les agents")).font(IslandTheme.text(12, .semibold))
                    }
                    .foregroundStyle(blue)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Spacer(minLength: 8)
                // A session done with leaves Yumi; it comes back if it does something else
                TextButton(label: loc("Fermer")) {
                    NotificationCenter.default.post(name: ClaudeCodeModule.sessionClosed, object: nil, userInfo: ["session": row.id])
                    withAnimation(.islandSpring(0.4)) { opened = nil }
                    IslandActions.tap()
                }
                .fixedSize()
                if let action = row.action {
                    TextButton(label: row.actionLabel ?? loc("Ouvrir le terminal")) { IslandActions.row(IslandModel.agentModuleID, action) }
                        .fixedSize()
                }
            }
            HStack(alignment: .top, spacing: 14) {
                YumiSlot(width: 70)
                SessionLive(row: row, journal: ClaudeSessionJournals.shared.journal(row.id))
            }
        }
        .transition(.opacity)
    }

    /// The project and its branch on top, the agent and its model under it, what it does on the right.
    private func card(_ row: ModuleRow, color: Color) -> some View {
        let waits = row.state == .waiting
        let done = row.state != .busy && !waits
        return Button {
            // A request to allow is answered on the approval; a question is read in full here
            if waits, HookServer.shared.showsApproval(of: row.id) { IslandActions.go(.approval) }
            else { withAnimation(.islandSpring(0.4)) { opened = row.id } }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: done ? (row.state == .failure ? "exclamationmark" : "checkmark") : "terminal.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(color)
                    .frame(width: 34, height: 34)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(color.opacity(0.15)))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        // A folder that is not a repository is often the Claude app's scratch one: its title says more
                        Text(row.isRepository ? (row.place ?? row.title) : row.title).font(IslandTheme.text(13.5, .bold)).lineLimit(1)
                        if let branch = row.branch {
                            Text(verbatim: "⎇ \(branch)").font(.system(size: 11, design: .monospaced)).foregroundStyle(IslandTheme.muted).lineLimit(1)
                        } else if !row.isRepository, row.place != nil {
                            Text(loc("dossier local")).font(IslandTheme.text(11)).foregroundStyle(IslandTheme.muted)
                        }
                    }
                    Text([row.agent, row.model].compactMap { $0 }.joined(separator: " · "))
                        .font(IslandTheme.text(11.5)).foregroundStyle(Color(hex: "#B9BCC8")).lineLimit(1)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(row.detail).font(IslandTheme.text(12)).foregroundStyle(done ? Color(hex: "#B9BCC8") : color).lineLimit(1)
                    if let date = row.date {
                        Text(done ? date.formatted(.dateTime.hour().minute()) : date.formatted(.relative(presentation: .named, unitsStyle: .abbreviated)))
                            .font(IslandTheme.text(11).monospacedDigit()).foregroundStyle(IslandTheme.muted)
                    }
                }
                .frame(maxWidth: 300, alignment: .trailing)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(waits ? IslandTheme.amber.opacity(0.1) : Color.white.opacity(done ? 0.035 : 0.05)))
            .overlay { if waits { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(IslandTheme.amber.opacity(0.33)) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
