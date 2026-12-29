import SwiftUI

// The past conversations, in the chat: a click resumes one, the trash forgets it.

struct ChatHistoryList: View {
    @ObservedObject private var store = ChatArchiveStore.shared
    let close: () -> Void

    var body: some View {
        if store.past.isEmpty {
            ActSub(text: loc("Tes conversations passées s'afficheront ici."))
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(store.past) { chat in
                        HistoryRow(chat: chat) {
                            IslandActions.resume(chat)
                            close()
                        } remove: {
                            store.remove(chat.id)
                        }
                    }
                }
            }
            .frame(maxHeight: 170)
        }
    }
}

private struct HistoryRow: View {
    let chat: SavedChat
    let open: () -> Void
    let remove: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 8) {
            Button(action: open) {
                HStack(spacing: 8) {
                    Text(chat.title)
                        .font(IslandTheme.text(12.5, .medium))
                        .foregroundStyle(IslandTheme.fg)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    Text(chat.date.formatted(.relative(presentation: .named).locale(AppLanguage.locale)))
                        .font(IslandTheme.text(11, .regular))
                        .foregroundStyle(IslandTheme.muted)
                        .lineLimit(1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(loc("Reprendre : \(chat.title)"))
            Button(action: remove) {
                Image(systemName: "trash").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(IslandTheme.muted)
            }
            .buttonStyle(.plain)
            .opacity(hover ? 1 : 0)
            .help(loc("Oublier cette conversation"))
            .accessibilityLabel(loc("Oublier cette conversation"))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(hover ? 0.08 : 0)))
        .onHover { hover = $0 }
    }
}
