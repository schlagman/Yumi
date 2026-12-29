import Testing
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

@Suite struct LyricsTests {
    @Test func readsTimedLines() {
        let lrc = "[ar:Halo Nord]\n[00:12.50]Première ligne\n[00:20.00][01:05.00]Refrain\n[00:30.00]\nsans temps"
        #expect(Lyrics.parse(lrc) == [
            Lyrics.Line(time: 12.5, text: "Première ligne"),
            Lyrics.Line(time: 20, text: "Refrain"),
            Lyrics.Line(time: 30, text: ""),
            Lyrics.Line(time: 65, text: "Refrain"),
        ])
        #expect(Lyrics.parse("").isEmpty)
    }

    @Test func showsTheLineSungAndTheNext() {
        let lines = Lyrics.parse("[00:10.00]Un\n[00:20.00]\n[00:30.00]Trois\n[00:40.00]Quatre\n[00:50.00]Cinq")
        #expect(Lyrics.around(5, in: lines).isEmpty)
        #expect(Lyrics.around(10, in: lines) == ["Un", "♪", "Trois", "Quatre"])
        #expect(Lyrics.around(25, in: lines) == ["♪", "Trois", "Quatre", "Cinq"])
        #expect(Lyrics.around(99, in: lines) == ["Cinq"])
    }

    @Test func picksAResultOfTheSameLength() throws {
        let json = """
        [{"duration": 300, "syncedLyrics": "[00:01.00]Live"},
         {"duration": 214, "syncedLyrics": null},
         {"duration": 213, "syncedLyrics": "[00:01.00]Studio"}]
        """
        #expect(try Lyrics.decode(Data(json.utf8), duration: 212).map(\.text) == ["Studio"])
        #expect(try Lyrics.decode(Data(json.utf8), duration: nil).map(\.text) == ["Live"])
        #expect(try Lyrics.decode(Data(json.utf8), duration: 100).isEmpty)
        #expect(try Lyrics.decode(Data("[]".utf8), duration: nil).isEmpty)
    }

    @Test func findsTheSongInAVideoTitle() {
        for title in ["Halo Nord - Lueur (Clip officiel)", "Halo Nord - Lueur [Lyrics] | 4K", "Halo Nord - Lueur"] {
            let song = Lyrics.song(inVideoTitle: title)
            #expect(song?.title == "Lueur")
            #expect(song?.artist == "Halo Nord")
        }
        #expect(Lyrics.song(inVideoTitle: "Recette des crêpes en 5 minutes") == nil)
        #expect(Lyrics.song(inVideoTitle: "Halo Nord - (Live)") == nil)
    }

    @Test func asksLRCLIBForTitleAndArtistOnly() {
        let url = Lyrics.searchURL(title: "Lueur & co", artist: "Halo Nord")
        #expect(url.host == "lrclib.net")
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(items.map(\.name) == ["track_name", "artist_name"])
        #expect(items.first?.value == "Lueur & co")
    }
}

@Suite struct MusicArtworkTests {
    @Test func findsTheVideo() {
        #expect(MusicArtwork.videoID(in: "https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=3") == "dQw4w9WgXcQ")
        #expect(MusicArtwork.videoID(in: "https://music.youtube.com/watch?list=RD&v=a1B2c3D4e5_") == "a1B2c3D4e5_")
        #expect(MusicArtwork.videoID(in: "https://www.youtube.com/shorts/a1B2c3D4e5-") == "a1B2c3D4e5-")
        #expect(MusicArtwork.videoID(in: "https://www.youtube.com/") == nil)
    }

    @Test func downloadsCoversOnlyFromWhatThePlayerSaid() {
        #expect(MusicArtwork.imageURLs(from: "https://www.youtube.com/watch?v=dQw4w9WgXcQ", player: .youtube).map(\.absoluteString)
                == ["https://i.ytimg.com/vi/dQw4w9WgXcQ/maxresdefault.jpg", "https://i.ytimg.com/vi/dQw4w9WgXcQ/mqdefault.jpg"])
        #expect(MusicArtwork.imageURLs(from: "http://i.scdn.co/image/ab67\n", player: .spotify).map(\.absoluteString) == ["https://i.scdn.co/image/ab67"])
        #expect(MusicArtwork.imageURLs(from: "", player: .spotify).isEmpty)
        #expect(MusicArtwork.imageURLs(from: "", player: .youtubeMusic).isEmpty)
        #expect(MusicArtwork.imageURLs(from: "https://example.com/a.jpg", player: .music).isEmpty)
    }

    @Test func asksOnlyBrowsersThatShowTheirTabs() {
        let script = MusicArtwork.tabScript(browser: "com.google.Chrome.app.cinhimbnkkaeohfgghhklpknlkffjgod", title: "Le \"vrai\" titre")
        #expect(script?.contains("tell application id \"com.google.Chrome\"") == true)
        #expect(script?.contains("contains \"Le \\\"vrai\\\" titre\"") == true)
        #expect(MusicArtwork.tabScript(browser: "com.apple.Safari", title: "x")?.contains("(name of t)") == true)
        #expect(MusicArtwork.tabScript(browser: "company.thebrowser.dia", title: "x")?.contains("(title of t)") == true)
        #expect(MusicArtwork.tabScript(browser: "org.mozilla.firefox", title: "x") == nil)
    }

    @Test func makesTheCoverSmall() throws {
        // A video's 16:9 thumbnail
        let context = try #require(CGContext(data: nil, width: 1600, height: 900, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red: 0.96, green: 0.54, blue: 0.85, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 1600, height: 900))
        let png = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))

        let size = { (data: Data?) throws -> [Int] in
            let data = try #require(data)
            let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
            let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            return [image.width, image.height]
        }
        #expect(try size(MusicArtwork.thumbnail(png as Data)) == [720, 405])
        #expect(try size(MusicArtwork.thumbnail(png as Data, square: true)) == [405, 405])
        #expect(MusicArtwork.thumbnail(Data("pas une image".utf8)) == nil)
    }

    /// A PNG painted with one colour per vertical band, from the left.
    private func cover(_ bands: [(Double, Double, Double)]) throws -> Data {
        let context = try #require(CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let width = 64.0 / Double(bands.count)
        for (i, band) in bands.enumerated() {
            context.setFillColor(red: band.0, green: band.1, blue: band.2, alpha: 1)
            context.fill(CGRect(x: Double(i) * width, y: 0, width: width, height: 64))
        }
        let png = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))
        return png as Data
    }

    private func rgb(_ hex: String) -> [Int] {
        [1, 3, 5].map { Int(hex.dropFirst($0).prefix(2), radix: 16) ?? -1 }
    }

    @Test func readsTheColoursOfTheCover() throws {
        // Red and blue: one of each, both light enough to read
        let both = MusicArtwork.colors(try cover([(1, 0, 0), (0, 0, 1)])).map(rgb)
        #expect(both.count == 2)
        #expect(both.contains { $0[0] > 240 && $0[2] < 110 })
        #expect(both.contains { $0[2] > 240 && $0[0] < 110 })
        // One colour only: itself, then a paler shade of it
        let orange = MusicArtwork.colors(try cover([(1, 0.5, 0)])).map(rgb)
        #expect(orange.count == 2)
        #expect(orange[0][2] < orange[1][2])
        // A grey cover gives none: the line stays white
        #expect(MusicArtwork.colors(try cover([(0.5, 0.5, 0.5), (0.1, 0.1, 0.1)])).isEmpty)
        #expect(MusicArtwork.colors(Data("pas une image".utf8)).isEmpty)
    }

    @Test func tellsTheSameCoverFromAnother() throws {
        let picture = try cover([(1, 0.5, 0.8), (0.1, 0.1, 0.2), (0.4, 0.6, 1)])
        // The same picture smaller and as JPEG, as macOS and YouTube give it
        let small = try #require(MusicArtwork.thumbnail(picture, side: 32))
        #expect(MusicArtwork.looksAlike(picture, small))
        // Its bands the other way round, a flat picture and no picture are not it
        #expect(!MusicArtwork.looksAlike(picture, try cover([(0.4, 0.6, 1), (0.1, 0.1, 0.2), (1, 0.5, 0.8)])))
        #expect(!MusicArtwork.looksAlike(picture, try cover([(0.5, 0.5, 0.5)])))
        #expect(!MusicArtwork.looksAlike(picture, Data("pas une image".utf8)))
    }

    @Test func looksTheCoverUpInApplesCatalog() throws {
        let search = try #require(MusicArtwork.catalogSearch(artist: "Major Axis", title: "And So, Goodbye"))
        let items = try #require(URLComponents(url: search, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(search.host == "itunes.apple.com" && search.path == "/search")
        #expect(items.first { $0.name == "term" }?.value == "Major Axis And So, Goodbye")
        #expect(items.first { $0.name == "entity" }?.value == "song" && items.first { $0.name == "limit" }?.value == "5")
        // Its covers 600 pixels wide, in its order; a song without one is skipped
        let answer = Data("""
            {"resultCount": 3, "results": [
              {"trackName": "And So, Goodbye", "artworkUrl100": "https://is1-ssl.mzstatic.com/image/thumb/a/b.jpg/100x100bb.jpg"},
              {"trackName": "Sans pochette"},
              {"trackName": "Autre", "artworkUrl100": "https://is1-ssl.mzstatic.com/image/thumb/c/d.jpg/100x100bb.jpg"}]}
            """.utf8)
        #expect(MusicArtwork.catalogCovers(in: answer).map(\.absoluteString) == ["https://is1-ssl.mzstatic.com/image/thumb/a/b.jpg/600x600bb.jpg",
                                                                                 "https://is1-ssl.mzstatic.com/image/thumb/c/d.jpg/600x600bb.jpg"])
        #expect(MusicArtwork.catalogCovers(in: Data("pas du JSON".utf8)).isEmpty)
    }
}

@Suite struct MusicSnapshotExtrasTests {
    private let lueur = NowPlaying(player: .spotify, title: "Lueur", artist: "Halo Nord", album: "", isPlaying: true, duration: 200)

    @Test func carriesTheCoverAndTheLinesOfThePosition() {
        let lines = Lyrics.parse("[00:10.00]Un\n[00:20.00]Deux")
        let snapshot = MusicSummary.snapshot(lueur, canControl: true, position: 12, artwork: Data([1, 2]), lyrics: lines)
        #expect(snapshot.artwork == Data([1, 2]))
        #expect(snapshot.lyrics == ["Un", "Deux"])
        // Without a position, no line: they would be out of step
        #expect(MusicSummary.snapshot(lueur, canControl: true, artwork: nil, lyrics: lines).lyrics.isEmpty)
        // Nothing playing: nothing left from the last track
        #expect(MusicSummary.snapshot(nil, canControl: true, position: 12, artwork: Data([1]), lyrics: lines).artwork == nil)
    }
}
