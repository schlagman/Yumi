import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The cover of a track: the picture Music gives, the address Spotify gives, the thumbnail of
/// the video for YouTube and YouTube Music (found from the address of their browser tab).
enum MusicArtwork {
    /// AppleScript that answers the address of the YouTube tab showing `title`, or "". nil for
    /// browsers that do not show their tabs to AppleScript (Firefox).
    static func tabScript(browser: String, title: String) -> String? {
        // An installed web app (YouTube Music) is a window of Chrome itself
        let id = browser.hasPrefix("com.google.Chrome.app.") ? "com.google.Chrome" : browser
        let name: String
        switch id {
        case "com.apple.Safari": name = "name"
        case "com.google.Chrome", "com.microsoft.edgemac", "com.brave.Browser", "company.thebrowser.Browser", "company.thebrowser.dia",
             "com.vivaldi.Vivaldi":
            name = "title"
        default: return nil
        }
        let quoted = title.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return """
        tell application id "\(id)"
            repeat with w in windows
                repeat with t in tabs of w
                    if (URL of t) contains "youtube.com/" and (\(name) of t) contains "\(quoted)" then return URL of t
                end repeat
            end repeat
        end tell
        return ""
        """
    }

    /// Where to download the cover, from what the player or the browser answered: the first
    /// address that has it.
    static func imageURLs(from answer: String, player: MusicPlayer) -> [URL] {
        switch player {
        case .spotify:
            var address = URLComponents(string: answer.trimmingCharacters(in: .whitespacesAndNewlines))
            address?.scheme = "https"
            return address?.host == nil ? [] : address?.url.map { [$0] } ?? []
        case .youtube, .youtubeMusic:
            // 16:9 without black bands: 1280 × 720 for a video uploaded in HD, else 320 × 180
            guard let id = videoID(in: answer) else { return [] }
            return ["maxresdefault", "mqdefault"].compactMap { URL(string: "https://i.ytimg.com/vi/\(id)/\($0).jpg") }
        default:
            return []
        }
    }

    /// The first of `urls` that answers with a picture: a size YouTube lacks answers 404, with a grey one.
    static func download(_ urls: [URL]) async -> Data? {
        for url in urls {
            guard let (data, response) = try? await URLSession.shared.data(from: url) else { return nil }
            if (response as? HTTPURLResponse)?.statusCode == 200 { return data }
        }
        return nil
    }

    /// The setting that lets Yumi look a YouTube Music song's cover up in Apple's catalog, off until turned on.
    static let catalogKey = "musicCatalogCovers"

    /// Apple's public catalog (iTunes Search, no account) asked for `artist` and `title`: its first songs.
    static func catalogSearch(artist: String, title: String) -> URL? {
        var address = URLComponents(string: "https://itunes.apple.com/search")
        address?.queryItems = [URLQueryItem(name: "term", value: "\(artist) \(title)"), URLQueryItem(name: "entity", value: "song"),
                               URLQueryItem(name: "limit", value: "5"),
                               URLQueryItem(name: "country", value: Locale.current.region?.identifier ?? "US")]
        return address?.url
    }

    /// The covers in what `catalogSearch` answered, 600 pixels wide instead of the 100 its addresses name.
    static func catalogCovers(in answer: Data) -> [URL] {
        struct Answer: Decodable {
            struct Song: Decodable { var artworkUrl100: String? }
            var results: [Song]
        }
        let songs = (try? JSONDecoder().decode(Answer.self, from: answer))?.results ?? []
        return songs.compactMap { $0.artworkUrl100.flatMap { URL(string: $0.replacingOccurrences(of: "100x100bb", with: "600x600bb")) } }
    }

    /// The first cover of the catalog's answer that is the picture `cover` shows, made small; nil when
    /// none is (a song missing from the catalog, or whose cover is a frame of its video).
    static func catalogCover(artist: String, title: String, like cover: Data) async -> Data? {
        guard let search = catalogSearch(artist: artist, title: title),
              let (answer, _) = try? await URLSession.shared.data(from: search) else { return nil }
        for url in catalogCovers(in: answer) {
            guard let (data, _) = try? await URLSession.shared.data(from: url), let large = thumbnail(data) else { continue }
            if looksAlike(large, cover) { return large }
        }
        return nil
    }

    /// "https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=3" → "dQw4w9WgXcQ"; Shorts too.
    static func videoID(in address: String) -> String? {
        guard let range = address.range(of: #"([?&]v=|/shorts/)[A-Za-z0-9_-]{11}"#, options: .regularExpression) else { return nil }
        return String(address[range].suffix(11))
    }

    /// The picture made small, as JPEG: the lock screen draws it 280 points wide at most, and
    /// the snapshot carrying it is compared every second while a track plays. `square` keeps its
    /// middle, for a song whose video thumbnail is 16:9 (YouTube Music).
    static func thumbnail(_ data: Data, side: Int = 720, square: Bool = false) -> Data? {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              var image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        if square {
            let edge = min(image.width, image.height)
            image = image.cropping(to: CGRect(x: (image.width - edge) / 2, y: (image.height - edge) / 2, width: edge, height: edge)) ?? image
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }

    /// Two colours of a cover as "#RRGGBB", for the line sung on the lock screen: its most present
    /// vivid colour, then the next one at least 60° away on the colour wheel, or a paler shade of
    /// the first. Both made light enough to read on any wallpaper. Empty for a grey cover.
    static func colors(_ data: Data) -> [String] {
        let side = 16
        guard let pixels = pixels(data, side: side) else { return [] }
        // Twelve slices of 30° of hue: how much vivid colour each holds, and its weighted sum
        var weight = [Double](repeating: 0, count: 12)
        var sum = [[Double]](repeating: [0, 0, 0], count: 12)
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let rgb = [Double(pixels[i]), Double(pixels[i + 1]), Double(pixels[i + 2])].map { $0 / 255 }
            let (hue, saturation, value) = hsv(rgb)
            guard saturation > 0.3, value > 0.25 else { continue }
            let slice = Int(hue * 12) % 12
            weight[slice] += saturation * value
            for c in 0..<3 { sum[slice][c] += rgb[c] * saturation * value }
        }
        // A few vivid pixels are a detail, not the cover's colour
        let ranked = (0..<12).filter { weight[$0] >= Double(side * side) * 0.02 }.sorted { weight[$0] > weight[$1] }
        guard let first = ranked.first else { return [] }
        let color = { (slice: Int) in sum[slice].map { $0 / weight[slice] } }
        if let second = ranked.first(where: { min(abs($0 - first), 12 - abs($0 - first)) >= 2 }) {
            return [hex(color(first)), hex(color(second))]
        }
        return [hex(color(first)), hex(color(first), paler: true)]
    }

    /// True when two covers show the same picture, whatever their size and compression: a YouTube
    /// Music tab's address may still be the song before, whose thumbnail is not the cover macOS gave.
    static func looksAlike(_ a: Data, _ b: Data) -> Bool {
        guard let x = pixels(a, side: 16), let y = pixels(b, side: 16) else { return false }
        // Their red, green and blue, each less its picture's mean, move together: a correlation, not
        // a difference, for two dark covers differ little on average (Discovery and Random Access Memories)
        let channels = x.indices.filter { $0 % 4 != 3 }
        let mean = { (p: [UInt8]) in channels.reduce(0.0) { $0 + Double(p[$1]) } / Double(channels.count) }
        let (mx, my) = (mean(x), mean(y))
        var (xy, xx, yy) = (0.0, 0.0, 0.0)
        for i in channels {
            let (dx, dy) = (Double(x[i]) - mx, Double(y[i]) - my)
            xy += dx * dy
            xx += dx * dx
            yy += dy * dy
        }
        // The same cover from macOS and from YouTube reaches 0.98, two different ones stayed under 0.6
        return xx > 0 && yy > 0 && xy / (xx * yy).squareRoot() > 0.9
    }

    /// `data` drawn on `side` × `side` pixels: red, green, blue and an unused byte each.
    private static func pixels(_ data: Data, side: Int) -> [UInt8]? {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drawn ? pixels : nil
    }

    /// Hue, saturation and value, each 0 to 1, of `rgb` (0 to 1).
    private static func hsv(_ rgb: [Double]) -> (Double, Double, Double) {
        let high = rgb.max() ?? 0, low = rgb.min() ?? 0, delta = high - low
        guard delta > 0 else { return (0, 0, high) }
        let (r, g, b) = (rgb[0], rgb[1], rgb[2])
        var hue = high == r ? (g - b) / delta : high == g ? 2 + (b - r) / delta : 4 + (r - g) / delta
        hue /= 6
        if hue < 0 { hue += 1 }
        return (hue, delta / high, high)
    }

    /// `rgb` lightened for white-on-wallpaper text (value 0.95 at least, saturation 0.75 at most,
    /// a third of that when `paler`), as "#RRGGBB".
    private static func hex(_ rgb: [Double], paler: Bool = false) -> String {
        let (hue, saturation, value) = hsv(rgb)
        let s = min(saturation, 0.75) * (paler ? 0.35 : 1), v = max(value, 0.95)
        // Back from hue, saturation and value to red, green and blue
        let channel = { (n: Double) -> Double in
            let k = (n + hue * 6).truncatingRemainder(dividingBy: 6)
            return v - v * s * max(0, min(k, 4 - k, 1))
        }
        return String(format: "#%02X%02X%02X", Int((channel(5) * 255).rounded()), Int((channel(3) * 255).rounded()),
                      Int((channel(1) * 255).rounded()))
    }
}
