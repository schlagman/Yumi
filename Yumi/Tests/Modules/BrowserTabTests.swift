import Testing
import Foundation
import SQLite3

@Suite struct BrowserTabTests {
    @Test func asksDiaOnlyForItsYouTubeTabs() throws {
        let script = try #require(BrowserTab.script(browser: "company.thebrowser.dia"))
        #expect(script.contains("tell application id \"company.thebrowser.dia\"") && script.contains("contains \"youtube.com/\""))
        // Every profile's tabs, not only those of the profile a window shows
        #expect(script.contains("tabs of p") && script.contains("profiles of w") && !script.contains("tabs of w"))
        // Inside the browser's block, `tab` is its tab class, not the character: named before it
        let block = try #require(script.range(of: "tell application"))
        #expect(script[..<block.lowerBound].contains("set separator to tab"))
        #expect(!script[block.lowerBound...].contains("& tab &"))
        #expect(BrowserTab.script(browser: "com.google.Chrome") == nil)
    }

    @Test func findsTheTabOfWhatPlays() {
        let tabs = BrowserTab.parse("""
        Accueil - YouTube\thttps://www.youtube.com/
        (2) Lueur (clip officiel) - YouTube\thttps://www.youtube.com/watch?v=aaaaaaaaaaa
        YouTube Music\thttps://music.youtube.com/watch?v=dQw4w9WgXcQ&list=RD
        sans adresse
        """)
        #expect(tabs.count == 3)
        // A video is found by its title
        #expect(BrowserTab.playing("Lueur (clip officiel)", among: tabs)?.address == "https://www.youtube.com/watch?v=aaaaaaaaaaa")
        // A song of YouTube Music by its tab, whose title never names it
        #expect(BrowserTab.playing("Halo", among: tabs)?.isMusic == true)
        // YouTube Music away from its player page still tells the site, without a video for the cover
        let browsing = [BrowserTab(title: "YouTube Music", address: "https://music.youtube.com/library")]
        #expect(BrowserTab.playing("Halo", among: browsing)?.isMusic == true)
        #expect(BrowserTab.playing("Halo", among: [tabs[0]]) == nil)
    }

    @Test func findsAPinnedTabsVideoInTheHistory() throws {
        let userData = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: userData) }
        // Two profiles, as Chromium keeps them: the latest visit of the video wins
        try history(in: userData, profile: "Default", """
            ('https://www.youtube.com/watch?v=aaaaaaaaaaa', '(2) Lueur (clip officiel) - YouTube', 100),
            ('https://www.youtube.com/results?search_query=lueur', 'Lueur (clip officiel) - YouTube', 900),
            ('https://www.notyoutube.com/watch?v=ccccccccccc', 'Lueur (clip officiel)', 950)
            """)
        try history(in: userData, profile: "Profile 2", "('https://www.youtube.com/watch?v=bbbbbbbbbbb&t=4', 'Lueur (clip officiel) - YouTube', 200)")
        #expect(BrowserTab.historyVideo(titled: "Lueur (clip officiel)", userData: userData) == "https://www.youtube.com/watch?v=bbbbbbbbbbb&t=4")
        // Another title, no title and no history find nothing
        #expect(BrowserTab.historyVideo(titled: "Halo", userData: userData) == nil)
        #expect(BrowserTab.historyVideo(titled: "", userData: userData) == nil)
        #expect(BrowserTab.historyVideo(titled: "Lueur", userData: userData.appendingPathComponent("absent")) == nil)
    }

    /// A History file of Chromium's shape in `userData/profile`, with `rows` (url, title, last_visit_time).
    private func history(in userData: URL, profile: String, _ rows: String) throws {
        let folder = userData.appendingPathComponent(profile)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        try #require(sqlite3_open(folder.appendingPathComponent("History").path, &database) == SQLITE_OK)
        let sql = "CREATE TABLE urls (id INTEGER PRIMARY KEY, url LONGVARCHAR, title LONGVARCHAR, last_visit_time INTEGER); "
            + "INSERT INTO urls (url, title, last_visit_time) VALUES \(rows);"
        try #require(sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK)
    }
}
