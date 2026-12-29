#if !APPSTORE
import AppKit
import SwiftUI

/// The track playing, on the lock screen: the cover, a card with its buttons, the line sung now.
/// No public API lets an app draw there: the window goes to a space of SkyLight (a private
/// framework) that stays above the lock screen. Found at run time, so on a macOS without it
/// nothing shows and nothing breaks. Never in the App Store build.
@MainActor
final class LockScreenMusic {
    private lazy var space = LockScreenSpace.make()
    private var panel: NSPanel?
    private var observers: [NSObjectProtocol] = []

    func start() {
        let center = DistributedNotificationCenter.default()
        for (name, locked) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            observers.append(center.addObserver(forName: .init(name), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { locked ? self?.show() : self?.hide() }
            })
        }
    }

    private func show() {
        guard let space, let screen = NSScreen.screens.first else { return }
        let panel = self.panel ?? Self.makePanel()
        self.panel = panel
        let size = panel.frame.size
        // Between the clock and the user's picture, a little under the middle
        panel.setFrameOrigin(NSPoint(x: screen.frame.midX - size.width / 2,
                                     y: screen.frame.minY + screen.frame.height * 0.43 - size.height / 2))
        panel.orderFrontRegardless()
        space.add(panel)
    }

    private func hide() {
        panel?.orderOut(nil)
    }

    private static func makePanel() -> NSPanel {
        // The island's panel: a click lands on the bar or a button at once, and the keyboard stays
        // with the password field (only a text field would take it)
        // As wide as a video's thumbnail and its shadow
        let panel = IslandPanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 420),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.becomesKeyOnlyIfNeeded = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        // The shield's own level, where other apps put the lock-screen controls that answer: at the
        // screen saver's level the card showed above the lock screen, but its bar did not answer
        panel.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: LockScreenMusicView(state: .shared))
        return panel
    }
}

/// A SkyLight space drawn above everything, the lock screen included. nil when this macOS no
/// longer has the functions.
private struct LockScreenSpace {
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias SpaceCreate = @convention(c) (Int32, Int32, Int32) -> UInt64
    private typealias SetLevel = @convention(c) (Int32, UInt64, Int32) -> Int32
    private typealias ShowSpaces = @convention(c) (Int32, CFArray) -> Int32
    private typealias AddWindows = @convention(c) (Int32, UInt64, CFArray, Int32) -> Int32

    private let connection: Int32
    private let space: UInt64
    private let addWindows: AddWindows

    static func make() -> LockScreenSpace? {
        guard let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight", RTLD_NOW),
              let main = dlsym(skyLight, "SLSMainConnectionID"), let create = dlsym(skyLight, "SLSSpaceCreate"),
              let level = dlsym(skyLight, "SLSSpaceSetAbsoluteLevel"), let show = dlsym(skyLight, "SLSShowSpaces"),
              let add = dlsym(skyLight, "SLSSpaceAddWindowsAndRemoveFromSpaces") else { return nil }
        let connection = unsafeBitCast(main, to: MainConnection.self)()
        let space = unsafeBitCast(create, to: SpaceCreate.self)(connection, 1, 0)
        guard space != 0 else { return nil }
        // SkyLight's absolute levels: 300 is the lock screen itself (anything lower shows only until
        // it draws), 400 the notifications shown over it
        _ = unsafeBitCast(level, to: SetLevel.self)(connection, space, 400)
        _ = unsafeBitCast(show, to: ShowSpaces.self)(connection, [NSNumber(value: space)] as CFArray)
        return LockScreenSpace(connection: connection, space: space, addWindows: unsafeBitCast(add, to: AddWindows.self))
    }

    @MainActor
    func add(_ window: NSWindow) {
        _ = addWindows(connection, space, [NSNumber(value: window.windowNumber)] as CFArray, 7)
    }
}

/// What the lock screen shows: the music module's snapshot, nothing when no track is playing or
/// paused a moment ago. Its buttons press the same actions as the island's.
private struct LockScreenMusicView: View {
    @ObservedObject var state: AppState
    /// Where the finger is on the playback bar, while it moves it.
    @State private var dragging: Double?
    /// The cover's colours the line sung is painted with; white for a grey cover or none.
    @State private var lyricColors: [Color] = [.white]

    var body: some View {
        VStack(spacing: 14) {
            if let music = state.modules.first(where: { $0.id == "music" }), let live = music.live {
                cover(music)
                    // A track skipped, the next one loading
                    .opacity(music.leaving ? 0.45 : 1)
                    .animation(.islandEase(0.25), value: music.leaving)
                    // Read again only when the cover changes, not at each second of the track
                    .task(id: music.artwork) {
                        let colors = music.artwork.map(MusicArtwork.colors) ?? []
                        lyricColors = colors.isEmpty ? [.white] : colors.map { Color(hex: $0) }
                    }
                card(music, live: live)
                if let line = music.lyrics.first {
                    Text(verbatim: line)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(LinearGradient(colors: lyricColors, startPoint: .leading, endPoint: .trailing))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .shadow(color: .black.opacity(0.45), radius: 6)
                        .frame(width: 320)
                }
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func cover(_ music: ModuleSnapshot) -> some View {
        let image = music.artwork.flatMap(NSImage.init(data:))
        let ratio = image?.coverRatio ?? 1
        // 200 points tall, a video's thumbnail too: 356 points wide in 16:9, wider than the card
        let width = 200 * ratio
        return ZStack {
            Color.white.opacity(0.12)
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "music.note").font(.system(size: 54)).foregroundStyle(Color.white.opacity(0.7))
            }
        }
        .frame(width: width, height: width / ratio)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(0.35), radius: 16, y: 6)
    }

    private func card(_ music: ModuleSnapshot, live: ModuleLive) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: music.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    Text(verbatim: music.subtitle).font(.system(size: 13)).opacity(0.65).lineLimit(1)
                }
                .opacity(music.leaving ? 0.45 : 1)
                .animation(.islandEase(0.25), value: music.leaving)
                Spacer(minLength: 0)
                Image(systemName: "waveform")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color(hex: music.colorHex))
                    .opacity(live.priority >= ModuleLivePriority.activity ? 1 : 0.35)
            }
            if let progress = music.progress {
                VStack(spacing: 4) {
                    GlassBar(fraction: dragging ?? progress.fraction, knob: progress.length != nil, dragging: dragging != nil, height: 5)
                        .frame(height: 16)
                    HStack {
                        Text(verbatim: progress.leading(dragging: dragging))
                        Spacer()
                        Text(verbatim: progress.trailing)
                    }
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .opacity(0.65)
                }
                // A click or a drag along the bar or its times moves in the track, once the finger is lifted
                .seeking(progress, dragging: $dragging)
            }
            // No controls: Yumi cannot drive this player, so no buttons either
            if !live.controls.isEmpty {
                HStack(spacing: 30) {
                    button("backward.fill", label: loc("Précédent"), action: ModuleAction.previous.rawValue)
                    ForEach(live.controls) { control in
                        button(control.symbol, label: control.label, action: control.id)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(14)
        .frame(width: 280)
        // Glass like the lock screen's own widgets, a little dark for the white text
        .glass(RoundedRectangle(cornerRadius: 20, style: .continuous), tint: .black.opacity(0.2), fallback: .black.opacity(0.35))
        .overlay {
            // Liquid Glass draws its own edge
            if #available(macOS 26, *) {} else {
                RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.white.opacity(0.18))
            }
        }
    }

    private func button(_ symbol: String, label: String, action: String) -> some View {
        Button {
            NotificationCenter.default.post(name: .moduleAction, object: nil, userInfo: ["module": "music", "action": action])
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .semibold))
                .frame(width: 36, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
#endif
