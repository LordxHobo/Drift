import Foundation
import Observation

/// The broad genres a playlist is split into.
enum BroadGenre: String, CaseIterable, Codable, Identifiable, Hashable {
    case hipHop = "Hip-Hop"
    case pop = "Pop"
    case rock = "Rock"
    case metal = "Metal"
    case alternative = "Alternative"
    case electronic = "Electronic"
    case rnb = "R&B & Soul"
    case jazz = "Jazz"
    case blues = "Blues"
    case classical = "Classical"
    case country = "Country"
    case folk = "Folk & Acoustic"
    case latin = "Latin"
    case reggae = "Reggae"
    case soundtrack = "Soundtrack"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .hipHop: "mic.fill"
        case .pop: "star.fill"
        case .rock: "guitars.fill"
        case .metal: "bolt.fill"
        case .alternative: "waveform"
        case .electronic: "dial.high.fill"
        case .rnb: "heart.fill"
        case .jazz: "music.quarternote.3"
        case .blues: "music.note"
        case .classical: "pianokeys"
        case .country: "sun.horizon.fill"
        case .folk: "leaf.fill"
        case .latin: "flame.fill"
        case .reggae: "sun.max.fill"
        case .soundtrack: "film.fill"
        }
    }

    // MARK: From a genre label (Deezer's or MusicBrainz's) to broad genres

    /// Whole labels with a fixed meaning (checked first).
    private static let exact: [String: [BroadGenre]] = [
        "rap/hip hop": [.hipHop], "r&b": [.rnb], "rnb": [.rnb], "rhythm and blues": [.rnb],
        "soul & funk": [.rnb], "singer & songwriter": [.folk], "films/games": [.soundtrack],
        "dance": [.electronic], "electro": [.electronic], "latin music": [.latin], "kids": [], "asian music": [],
    ]

    /// Words in a label that point at a broad genre (a label can point at more than one: "pop rap").
    private static let words: [(BroadGenre, [String])] = [
        (.hipHop, ["hip hop", "hip-hop", "hiphop", "rap", "trap", "drill", "grime", "boom bap", "phonk", "crunk"]),
        (.metal, ["metal", "metalcore", "deathcore", "djent", "grindcore"]),
        (.rock, ["rock", "punk", "grunge", "emo", "post-hardcore", "shoegaze", "rock and roll"]),
        (.alternative, ["alternative", "indie", "alt"]),
        (.electronic, ["electronic", "electro", "edm", "house", "techno", "trance", "dubstep", "drum and bass",
                       "drum & bass", "dnb", "dance", "synthwave", "synthpop", "synth-pop", "synth", "ambient",
                       "garage", "hardstyle", "breakbeat", "idm", "downtempo", "chillwave", "future bass",
                       "eurodance", "disco", "hyperpop"]),
        (.rnb, ["r&b", "rnb", "soul", "funk", "neo soul", "motown", "new jack swing", "quiet storm"]),
        (.pop, ["pop", "europop", "bubblegum", "afrobeats", "afropop", "amapiano"]),
        (.jazz, ["jazz", "swing", "bebop", "big band"]),
        (.blues, ["blues"]),
        (.classical, ["classical", "orchestral", "orchestra", "baroque", "opera", "symphony", "chamber music", "choral"]),
        (.country, ["country", "americana", "bluegrass", "honky tonk"]),
        (.folk, ["folk", "acoustic", "singer-songwriter", "singer/songwriter"]),
        (.latin, ["latin", "reggaeton", "salsa", "bachata", "cumbia", "bossa nova", "samba", "sertanejo", "corrido",
                  "corridos", "regional mexican", "dembow", "merengue", "urbano", "mpb", "tango", "flamenco"]),
        (.reggae, ["reggae", "dancehall", "ska", "dub"]),
        (.soundtrack, ["soundtrack", "film score", "score", "video game music", "musical", "show tunes", "anime", "ost", "cinematic"]),
    ]

    private static let patterns: [(BroadGenre, NSRegularExpression)] = words.map { genre, list in
        let alternatives = list.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
        // Whole words only ("dub" isn't "dubstep", "dance" isn't "dancehall").
        return (genre, try! NSRegularExpression(pattern: "(?<![a-z0-9])(?:\(alternatives))(?![a-z0-9])"))
    }

    static func from(label: String) -> [BroadGenre] {
        let l = label.lowercased().trimmingCharacters(in: .whitespaces)
        if let e = exact[l] { return e }
        let range = NSRange(l.startIndex..., in: l)
        return patterns.compactMap { genre, re in re.firstMatch(in: l, range: range) != nil ? genre : nil }
    }
}

/// What the lookups said about one song.
struct GenreVerdict: Codable, Hashable {
    /// Votes per broad genre (Deezer and MusicBrainz count the same).
    var scores: [String: Double]
    /// Each source's own pick (shown when they disagree).
    var deezer: BroadGenre?
    var musicBrainz: BroadGenre?
    var checked = Date()

    var winner: BroadGenre? {
        let best = scores.max { a, b in a.value < b.value || (a.value == b.value && BroadGenre(rawValue: a.key) != deezer) }
        guard let best, best.value > 0 else { return nil }
        return BroadGenre(rawValue: best.key)
    }

    /// The two sources picked different genres.
    var disputed: Bool {
        guard let deezer, let musicBrainz else { return false }
        return deezer != musicBrainz
    }
}

/// Splitting a playlist by genre: each song is looked up in Deezer (its album's genre) and MusicBrainz (its
/// artist's genres, weighted by votes), and the two vote. Results are kept, so splitting again is quick.
@Observable @MainActor
final class GenreSplitter {
    enum Phase: Equatable { case idle, looking, review, saving, done, failed(String) }

    var phase = Phase.idle
    var processed = 0
    var total = 0
    /// Each song's verdict (nil: neither source knew it).
    var verdicts: [String: GenreVerdict] = [:]

    private static let cacheURL = AppFiles.data.appending(path: "genre-cache.json")
    private static var cache: [String: GenreVerdict] = {
        guard let data = try? Data(contentsOf: cacheURL) else { return [:] }
        return (try? JSONDecoder().decode([String: GenreVerdict].self, from: data)) ?? [:]
    }()

    func lookUp(_ tracks: [Track]) async {
        let songs = tracks.filter { !$0.isEpisode }
        phase = .looking
        total = songs.count
        processed = 0
        verdicts = [:]
        let lookups = GenreLookups()
        let known = Self.cache
        // A few at a time (Deezer is quick; MusicBrainz paces itself to one request a second).
        await withTaskGroup(of: (String, GenreVerdict?).self) { group in
            var next = 0
            func add() {
                guard next < songs.count else { return }
                let t = songs[next]
                next += 1
                if let cached = known[t.id], cached.checked > Date().addingTimeInterval(-60 * 86400) {
                    group.addTask { (t.id, cached) }
                } else {
                    group.addTask { (t.id, await lookups.verdict(title: t.title, artist: t.artist, duration: t.duration)) }
                }
            }
            for _ in 0..<4 { add() }
            for await (id, v) in group {
                if let v {
                    verdicts[id] = v
                    Self.cache[id] = v
                }
                processed += 1
                add()
            }
        }
        if let data = try? JSONEncoder().encode(Self.cache) { try? data.write(to: Self.cacheURL, options: .atomic) }
        phase = .review
    }

    // MARK: Making the playlists

    static let folderName = "Genres"

    static func playlistName(source: String, genre: BroadGenre) -> String { "\(source) · \(genre.rawValue)" }

    /// The genre playlists a split of this playlist already made (the ones a new split updates).
    static func existing(source: String) -> [BroadGenre: Playlist] {
        let library = Library.shared
        guard let folder = library.folders.first(where: { $0.name == folderName }) else { return [:] }
        var out: [BroadGenre: Playlist] = [:]
        for p in library.playlists(in: folder.id) {
            for g in BroadGenre.allCases where p.name == playlistName(source: source, genre: g) { out[g] = p }
        }
        return out
    }

    /// Creates the genre playlists (or updates the ones an earlier split made) in the Genres folder. Nothing
    /// else is touched.
    static func save(source: String, groups: [BroadGenre: [Track]]) -> Int {
        let library = Library.shared
        let folder = library.folders.first(where: { $0.name == folderName }) ?? library.createFolder(folderName)
        let made = existing(source: source)
        var count = 0
        for g in BroadGenre.allCases {
            guard let tracks = groups[g], !tracks.isEmpty else { continue }
            if let p = made[g] {
                library.setTracks(tracks, in: p.id)
            } else {
                let p = library.createPlaylist(playlistName(source: source, genre: g), tracks: tracks)
                library.move(p.id, toFolder: folder.id)
            }
            count += 1
        }
        return count
    }
}

/// The two lookups. MusicBrainz asks for one request a second at most: its requests wait their turn.
actor GenreLookups {
    private var lastMusicBrainz = Date.distantPast
    /// Artist (MusicBrainz id) → its genres with their vote counts.
    private var artistGenres: [String: [(String, Int)]] = [:]
    /// Deezer album id → its genres.
    private var albumGenres: [Int: [String]] = [:]
    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 20
        return URLSession(configuration: c)
    }()

    func verdict(title rawTitle: String, artist rawArtist: String, duration: Double?) async -> GenreVerdict? {
        let title = Self.cleanTitle(rawTitle)
        let artist = Self.mainArtist(rawArtist)
        var scores: [String: Double] = [:]
        var deezerPick: BroadGenre?
        var mbPick: BroadGenre?

        // Deezer: the song's album genres (2 votes, shared between them).
        if let labels = await deezerGenres(title: title, artist: artist, duration: duration), !labels.isEmpty {
            var mine: [String: Double] = [:]
            for label in labels {
                let gs = BroadGenre.from(label: label)
                for g in gs { mine[g.rawValue, default: 0] += 2 / Double(labels.count) / Double(gs.count) }
            }
            for (k, v) in mine { scores[k, default: 0] += v }
            deezerPick = mine.max { $0.value < $1.value }.flatMap { BroadGenre(rawValue: $0.key) }
        }
        // MusicBrainz: the artist's genres, by how many people voted for each (2 votes in all).
        if let genres = await musicBrainzGenres(title: title, artist: artist, duration: duration), !genres.isEmpty {
            let totalVotes = Double(genres.reduce(0) { $0 + max($1.1, 1) })
            var mine: [String: Double] = [:]
            for (label, n) in genres {
                let gs = BroadGenre.from(label: label)
                for g in gs { mine[g.rawValue, default: 0] += 2 * Double(max(n, 1)) / totalVotes / Double(gs.count) }
            }
            for (k, v) in mine { scores[k, default: 0] += v }
            mbPick = mine.max { $0.value < $1.value }.flatMap { BroadGenre(rawValue: $0.key) }
        }
        guard !scores.isEmpty else { return nil }
        return GenreVerdict(scores: scores, deezer: deezerPick, musicBrainz: mbPick)
    }

    // MARK: Deezer

    private func deezerGenres(title: String, artist: String, duration: Double?) async -> [String]? {
        var c = URLComponents(string: "https://api.deezer.com/search")!
        c.queryItems = [URLQueryItem(name: "q", value: "\(artist) \(title)"), URLQueryItem(name: "limit", value: "10")]
        guard let url = c.url, let json = await getJSON(url) as? [String: Any],
              let data = json["data"] as? [[String: Any]] else { return nil }
        // The same song by the same artist (and about as long, when Drift knows how long it is).
        let match = data.first { item in
            guard let name = (item["artist"] as? [String: Any])?["name"] as? String,
                  let t = item["title"] as? String, Self.sameArtist(name, artist), Self.sameTitle(t, title) else { return false }
            if let duration, let d = item["duration"] as? Double, d > 0 { return abs(d - duration) <= 10 }
            return true
        }
        guard let album = (match?["album"] as? [String: Any])?["id"] as? Int else { return nil }
        if let known = albumGenres[album] { return known }
        guard let a = await getJSON(URL(string: "https://api.deezer.com/album/\(album)")!) as? [String: Any] else { return nil }
        let names = ((a["genres"] as? [String: Any])?["data"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        albumGenres[album] = names
        return names
    }

    // MARK: MusicBrainz

    private func musicBrainzGenres(title: String, artist: String, duration: Double?) async -> [(String, Int)]? {
        func quoted(_ s: String) -> String {
            "\"" + s.replacingOccurrences(of: "\\", with: "").replacingOccurrences(of: "\"", with: "") + "\""
        }
        var c = URLComponents(string: "https://musicbrainz.org/ws/2/recording/")!
        c.queryItems = [URLQueryItem(name: "query", value: "recording:\(quoted(title)) AND artist:\(quoted(artist))"),
                        URLQueryItem(name: "fmt", value: "json"), URLQueryItem(name: "limit", value: "8")]
        guard let url = c.url, let json = await musicBrainz(url) as? [String: Any],
              let recs = json["recordings"] as? [[String: Any]] else { return nil }
        // The best match by that artist (and about as long, when known).
        let match = recs.first { r in
            guard (r["score"] as? Int ?? 0) >= 80, let credit = (r["artist-credit"] as? [[String: Any]])?.first,
                  let name = credit["name"] as? String, Self.sameArtist(name, artist) else { return false }
            if let duration, let ms = r["length"] as? Double, ms > 0 { return abs(ms / 1000 - duration) <= 10 }
            return true
        }
        guard let credit = (match?["artist-credit"] as? [[String: Any]])?.first,
              let id = (credit["artist"] as? [String: Any])?["id"] as? String else { return nil }
        if let known = artistGenres[id] { return known }
        guard let a = await musicBrainz(URL(string: "https://musicbrainz.org/ws/2/artist/\(id)?inc=genres&fmt=json")!) as? [String: Any]
        else { return nil }
        let genres = (a["genres"] as? [[String: Any]] ?? []).compactMap { g -> (String, Int)? in
            guard let name = g["name"] as? String else { return nil }
            return (name, g["count"] as? Int ?? 1)
        }
        artistGenres[id] = genres
        return genres
    }

    /// One request a second, with a short wait and another try when it's busy.
    private func musicBrainz(_ url: URL) async -> Any? {
        for attempt in 0..<3 {
            // Its turn is taken before waiting, so lookups running side by side don't go at once.
            let slot = max(Date(), lastMusicBrainz.addingTimeInterval(1.1))
            lastMusicBrainz = slot
            let wait = slot.timeIntervalSinceNow
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            var req = URLRequest(url: url)
            req.setValue("Drift/1.0 (https://github.com/LordxHobo/Drift)", forHTTPHeaderField: "User-Agent")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            guard let (data, response) = try? await session.data(for: req) else { return nil }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if code == 503 || code == 429 {
                try? await Task.sleep(for: .seconds(2 + Double(attempt) * 2))
                continue
            }
            guard code == 200 else { return nil }
            return try? JSONSerialization.jsonObject(with: data)
        }
        return nil
    }

    private func getJSON(_ url: URL) async -> Any? {
        guard let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }

    // MARK: Matching names

    /// The title without "(Official Video)", "[Lyrics]", "feat. …" and the like.
    static func cleanTitle(_ s: String) -> String {
        var t = s
        let noise = "official|video|audio|lyric|lyrics|visuali[sz]er|remaster(ed)?|hd|4k|explicit|clean|music video|mv|live"
        t = t.replacingOccurrences(of: "\\s*[\\(\\[][^\\)\\]]*(\(noise))[^\\)\\]]*[\\)\\]]", with: "",
                                   options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: "\\s*[\\(\\[]?\\b(feat\\.?|ft\\.?|featuring)\\s[^\\)\\]]*[\\)\\]]?", with: "",
                                   options: [.regularExpression, .caseInsensitive])
        return t.trimmingCharacters(in: .whitespaces)
    }

    /// The first artist of "A, B & C feat. D".
    static func mainArtist(_ s: String) -> String {
        let parts = s.components(separatedBy: CharacterSet(charactersIn: ",&"))
        var a = parts.first ?? s
        for sep in [" feat. ", " feat ", " ft. ", " x ", " X ", " with "] {
            if let r = a.range(of: sep) { a = String(a[..<r.lowerBound]) }
        }
        a = a.replacingOccurrences(of: " - Topic", with: "")
        return a.trimmingCharacters(in: .whitespaces)
    }

    static func simple(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .lowercased()
            .filter { $0.isLetter || $0.isNumber }
    }

    static func sameArtist(_ a: String, _ b: String) -> Bool {
        let x = simple(a), y = simple(b)
        guard !x.isEmpty, !y.isEmpty else { return false }
        return x == y || x.hasPrefix(y) || y.hasPrefix(x)
    }

    static func sameTitle(_ a: String, _ b: String) -> Bool {
        let x = simple(cleanTitle(a)), y = simple(b)
        guard !x.isEmpty, !y.isEmpty else { return false }
        return x == y || x.contains(y) || y.contains(x)
    }
}
