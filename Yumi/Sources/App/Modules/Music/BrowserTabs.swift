import Foundation
import SQLite3

/// A YouTube tab, asked to the browser through AppleScript: its title and address. It tells
/// YouTube from YouTube Music for the track macOS says the browser plays, and gives the video
/// whose thumbnail is the cover. (Dia runs no JavaScript sent with Apple Events unless started
/// with a developer flag, so nothing more is asked.)
struct BrowserTab: Equatable, Sendable {
    var title: String
    var address: String

    /// shortcut: Dia only, the browser whose window titles are cut; add a browser here to read its tabs too.
    static let browsers: Set<String> = ["company.thebrowser.dia"]

    /// AppleScript answering one line per YouTube tab, title and address separated by a tab.
    /// nil for a browser not in `browsers`.
    static func script(browser: String) -> String? {
        guard browsers.contains(browser) else { return nil }
        // The tab character is named outside the browser's block: inside it, `tab` is the browser's tab class.
        // The tabs of every profile (Dia's spaces): a window's own are only those of the profile it shows,
        // and a tab keeps playing while the window shows another.
        return """
        set separator to tab
        with timeout of 5 seconds
            tell application id "\(browser)"
                set out to ""
                repeat with w in windows
                    repeat with p in profiles of w
                        repeat with t in tabs of p
                            if (URL of t) contains "youtube.com/" then set out to out & (title of t) & separator & (URL of t) & linefeed
                        end repeat
                    end repeat
                end repeat
                return out
            end tell
        end timeout
        """
    }

    /// The tabs in what `script` answered.
    static func parse(_ answer: String) -> [BrowserTab] {
        answer.split(whereSeparator: \.isNewline).compactMap { line in
            let fields = line.split(separator: "\t", maxSplits: 1).map(String.init)
            return fields.count == 2 ? BrowserTab(title: fields[0], address: fields[1]) : nil
        }
    }

    /// The tab playing `title`: a YouTube video named so, or else the YouTube Music tab, on a song
    /// first (its title stays « YouTube Music »). nil when no tab is a match.
    static func playing(_ title: String, among tabs: [BrowserTab]) -> BrowserTab? {
        tabs.first { !$0.isMusic && !title.isEmpty && $0.title.localizedCaseInsensitiveContains(title) }
            ?? tabs.first { $0.isMusic && MusicArtwork.videoID(in: $0.address) != nil }
            ?? tabs.first(where: \.isMusic)
    }

    var isMusic: Bool { address.contains("music.youtube.com") }

    /// The folder of the browser's profiles, each with its history. nil for a browser not in `browsers`.
    static func userData(of browser: String) -> URL? {
        guard browsers.contains(browser) else { return nil }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Dia/User Data")
    }

    /// The address of the YouTube video titled `title` last visited, in the histories of the
    /// profiles in `userData`: a pinned tab of Dia answers AppleScript with its pinned address
    /// (youtube.com/), never the video it plays. Read on the Mac only, for this title only.
    static func historyVideo(titled title: String, userData: URL) -> String? {
        guard !title.isEmpty, let profiles = try? FileManager.default.contentsOfDirectory(atPath: userData.path) else { return nil }
        let visits = profiles.compactMap { latestVideo(titled: title, in: userData.appendingPathComponent("\($0)/History")) }
        return visits.max { $0.time < $1.time }?.address
    }

    /// shortcut: read without the lock the browser holds (immutable), so a visit it has not written
    /// yet (it does every few seconds) is found at a later look.
    private static func latestVideo(titled title: String, in file: URL) -> (address: String, time: Int64)? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        guard sqlite3_open_v2(file.absoluteString + "?immutable=1", &database, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK
        else { return nil }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        let query = """
            SELECT url, last_visit_time FROM urls
            WHERE (url LIKE 'https://www.youtube.com/watch?%' OR url LIKE 'https://www.youtube.com/shorts/%') AND instr(title, ?1) > 0
            ORDER BY last_visit_time DESC LIMIT 1
            """
        // SQLITE_TRANSIENT: SQLite copies the title, the Swift string is gone once the call returns
        guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK,
              sqlite3_bind_text(statement, 1, title, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK,
              sqlite3_step(statement) == SQLITE_ROW, let address = sqlite3_column_text(statement, 0) else { return nil }
        return (String(cString: address), sqlite3_column_int64(statement, 1))
    }
}
