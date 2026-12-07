import Foundation
import YouTubeKit

struct ResolvedStream {
    let url: URL
    let label: String   // e.g. "AAC · 128 kbps"
    /// Exact length from YouTube, when known (iOS can misread it from these files).
    var duration: Double? = nil
    /// "quick" or "full" extraction (shown in the player's stream info).
    var source = ""

    /// YouTube puts the exact length in the link itself ("dur=156.13").
    static func lengthFromURL(_ url: URL) -> Double? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .first { $0.name == "dur" }?.value.flatMap(Double.init)
    }
}

struct TimeoutError: Error {}

enum StreamError: LocalizedError {
    case noAudio
    /// YouTube turned the request down (its status and reason, e.g. "LOGIN_REQUIRED: Sign in to confirm your age").
    case unplayable(String)
    /// The iPhone app's answer had no stream.
    case noStream
    var errorDescription: String? {
        switch self {
        case .noAudio: "No playable audio stream for this song."
        case .unplayable(let why): "YouTube said \(why)"
        case .noStream: "YouTube gave no stream for this song."
        }
    }
}

/// Turns a video ID into a direct audio URL, extracted on the phone with YouTubeKit.
actor StreamResolver {
    static let shared = StreamResolver()

    private var cache: [String: (ResolvedStream, Date)] = [:]
    /// Videos whose quick link didn't work: always use the full extraction for these.
    private var quickFailed: Set<String> = []
    private var visitorData: String?
    private var warmUpTask: Task<Void, Never>?

    /// Called at launch: get a YouTube visitor ID so even the first song gets a proper link.
    func warmUp() {
        guard visitorData == nil, warmUpTask == nil else { return }
        warmUpTask = Task {
            // Any public video works; YouTube's very first upload.
            if let r = try? await withTimeout(5, { try await Self.quickResolve("jNQXAC9IVRw", dataSaver: true, visitorData: nil) }) {
                self.setVisitor(r.visitorData)
            }
        }
    }

    private func setVisitor(_ v: String?) {
        if let v { visitorData = v }
    }

    /// `forDownload`: only a real audio file will do (a streaming-only version can play but not be saved).
    func resolve(_ videoID: String, dataSaver: Bool, forDownload: Bool = false) async throws -> ResolvedStream {
        let key = videoID + (dataSaver ? "#low" : "#best") + (forDownload ? "#file" : "")
        if let entry = cache[key], entry.1 > Date() { return entry.0 }
        if visitorData == nil {
            warmUp()
            await warmUpTask?.value
        }

        // Quick path: one request, no web page or decoding (about 0.3 s instead of 1.5–2 s).
        if !quickFailed.contains(videoID),
           let quick = try? await withTimeout(4, { [visitorData] in
               try await Self.quickResolve(videoID, dataSaver: dataSaver, visitorData: visitorData)
           }) {
            if let v = quick.visitorData { visitorData = v }
            if !quick.videos.isEmpty { videoCache[videoID] = (quick.videos, Date().addingTimeInterval(3 * 3600)) }
            var stream = quick.stream
            stream.source = "quick"
            if let d = ResolvedStream.lengthFromURL(stream.url) { stream.duration = d }
            cache[key] = (stream, Date().addingTimeInterval(3 * 3600))
            return stream
        }

        // Last resort (playback only): the streaming version from YouTube's iPhone app. Its direct
        // file links get cut off by YouTube after a minute or so, but its stream keeps working.
        func iPhoneStream() async -> ResolvedStream? {
            guard !forDownload else { return nil }
            let r = try? await withTimeout(5) { [visitorData] in
                try await Self.quickResolve(videoID, dataSaver: dataSaver, visitorData: visitorData, client: .iOS)
            }
            guard let stream = r?.stream, stream.source == "ios-hls" else { return nil }
            cache[key] = (stream, Date().addingTimeInterval(3 * 3600))
            return stream
        }

        // Full extraction; YouTubeKit's remote fallback if YouTube changed something.
        let streams: [YouTubeKit.Stream]
        do {
            streams = try await YouTube(videoID: videoID, methods: [.local, .remote]).streams
        } catch {
            if let hls = await iPhoneStream() { return hls }
            throw error
        }

        // AVPlayer can't play WebM/Opus, so stick to M4A (AAC) audio-only streams.
        let audio = streams.filterAudioOnly().filter { $0.fileExtension == .m4a && $0.isNativelyPlayable }
        let picked: YouTubeKit.Stream?
        if dataSaver {
            picked = audio.min { ($0.bitrate ?? .max) < ($1.bitrate ?? .max) }
        } else {
            picked = audio.highestAudioBitrateStream()
                ?? audio.max { ($0.bitrate ?? 0) < ($1.bitrate ?? 0) }
        }
        // Last resort: a combined audio+video stream (plays fine, audio only is used).
        guard let stream = picked
                ?? streams.filter({ $0.includesAudioTrack && $0.isNativelyPlayable }).highestAudioBitrateStream()
        else {
            if let hls = await iPhoneStream() { return hls }
            throw StreamError.noAudio
        }

        let kbps = (stream.averageBitrate ?? stream.bitrate ?? 0) / 1000
        let label = kbps > 0 ? "AAC · \(kbps) kbps" : "AAC"
        let resolved = ResolvedStream(url: stream.url, label: label,
                                      duration: ResolvedStream.lengthFromURL(stream.url), source: "full")
        // Stream URLs expire after ~6 hours; refresh well before that.
        cache[key] = (resolved, Date().addingTimeInterval(3 * 3600))
        return resolved
    }

    /// Plain-language reason for a failed load.
    nonisolated static func describe(_ error: Error, episode: Bool) -> String {
        switch error as? YouTubeKitError {
        case .videoUnavailable?: return "This video isn't available. It may be a premiere that hasn't started yet."
        case .liveStreamError?: return "Live streams can't be played."
        case .videoAgeRestricted?: return "Age-restricted videos can't be played."
        case .videoPrivate?: return "This video is private."
        case .membersOnly?: return "This video is for channel members only."
        case .videoRegionBlocked?: return "This video isn't available in your country."
        default: break
        }
        if error is StreamError { return "YouTube didn't offer audio the iPhone can play." }
        if let e = error as? URLError, e.code == .notConnectedToInternet { return "No internet connection." }
        if error is TimeoutError { return "The audio didn't start in time." }
        return episode ? "Couldn't load this episode." : "Couldn't load this song."
    }

    // MARK: Quick path

    private struct QuickResult: Sendable {
        let stream: ResolvedStream
        let visitorData: String?
        /// The picture-only versions (for episode video).
        var videos: [VideoFormat] = []
    }

    /// One picture-only version of a video (H.264, which iPhones play natively).
    struct VideoFormat: Sendable {
        let height: Int
        let url: URL
        let rate: Int
    }

    /// Picture-only versions seen with the sound, per video.
    private var videoCache: [String: ([VideoFormat], Date)] = [:]

    /// The iPhone app's stream for an episode (picture with sound, played muted), and its heights.
    private var hlsVideoCache: [String: (URL, [Int], Date)] = [:]
    private var watchCache: [String: (url: URL, heights: [Int], duration: Double?, until: Date)] = [:]

    /// A video from the YouTube viewer, played the way YouTube's own iPhone app (and ProTube) plays it:
    /// one stream with picture and sound together, which AVPlayer adapts to the connection by itself.
    /// nil when YouTube gives none (the sound then plays on its own, with the picture loaded beside it).
    func watchStream(_ videoID: String) async -> (url: URL, heights: [Int], duration: Double?)? {
        if let e = watchCache[videoID], e.until > Date() { return (e.url, e.heights, e.duration) }
        // Shared by the page opening and the player starting (one request, not two).
        if let pending = watchPending[videoID] { return await pending.value }
        let task = Task { () -> (url: URL, heights: [Int], duration: Double?)? in
            if visitorData == nil {
                warmUp()
                await warmUpTask?.value
            }
            // Two tries: YouTube sometimes turns the first one away.
            for _ in 0..<2 {
                if let r = try? await withTimeout(5, { [visitorData] in
                    try await Self.quickResolve(videoID, dataSaver: false, visitorData: visitorData, client: .iOS)
                }), r.stream.source == "ios-hls" {
                    if let v = r.visitorData { visitorData = v }
                    // The heights (for the quality menu) are read after it starts: see `watchHeights`.
                    watchCache[videoID] = (r.stream.url, [], r.stream.duration, Date().addingTimeInterval(3 * 3600))
                    return (r.stream.url, [], r.stream.duration)
                }
            }
            return nil
        }
        watchPending[videoID] = task
        let found = await task.value
        watchPending[videoID] = nil
        return found
    }

    private var watchPending: [String: Task<(url: URL, heights: [Int], duration: Double?)?, Never>] = [:]

    /// The heights a video's stream comes in (read from it once it's playing; for the quality menu).
    func watchHeights(_ videoID: String) async -> [Int] {
        guard let e = watchCache[videoID] else { return [] }
        if !e.heights.isEmpty { return e.heights }
        let heights = await Self.streamHeights(e.url)
        if let now = watchCache[videoID], now.url == e.url { watchCache[videoID] = (now.url, heights, now.duration, now.until) }
        return heights
    }

    /// A song's file looked up with your YouTube sign-in (for age-restricted songs). Not cached: the
    /// link is used for one download straight away.
    func resolveSignedIn(_ videoID: String, cookie: String, sapisid: String) async throws -> ResolvedStream {
        SignedInYouTube.begin(cookie: cookie, sapisid: sapisid)
        defer { SignedInYouTube.end() }
        let streams = try await YouTube(videoID: videoID, methods: [.local]).streams
        let audio = streams.filterAudioOnly().filter { $0.fileExtension == .m4a && $0.isNativelyPlayable }
        guard let stream = audio.highestAudioBitrateStream() ?? audio.max(by: { ($0.bitrate ?? 0) < ($1.bitrate ?? 0) }) else {
            throw StreamError.noAudio
        }
        let kbps = (stream.averageBitrate ?? stream.bitrate ?? 0) / 1000
        return ResolvedStream(url: stream.url, label: kbps > 0 ? "AAC · \(kbps) kbps" : "AAC",
                              duration: ResolvedStream.lengthFromURL(stream.url), source: "signed-in")
    }

    /// The iPhone app's stream for a song (for saving songs YouTube only streams).
    func streamOnly(_ videoID: String) async throws -> URL {
        if visitorData == nil {
            warmUp()
            await warmUpTask?.value
        }
        var problem: Error = StreamError.noStream
        for _ in 0..<2 {
            do {
                let r = try await withTimeout(6, { [visitorData] in
                    try await Self.quickResolve(videoID, dataSaver: false, visitorData: visitorData, client: .iOS)
                })
                if let v = r.visitorData { visitorData = v }
                if r.stream.source == "ios-hls" { return r.stream.url }
            } catch {
                problem = error
            }
        }
        throw problem
    }

    /// The video's stream stopped working: fetch a new one next time.
    func invalidateWatch(_ videoID: String) {
        watchCache[videoID] = nil
    }


    /// The picture for an episode (no sound): the sharpest H.264 version up to `maxHeight`, and every
    /// height it comes in. Tries, in order: the quick links, the full extraction, then the iPhone app's
    /// stream (`hls`: true; AVPlayer picks the version, capped at `maxHeight`). nil when none has video.
    func video(_ videoID: String, maxHeight: Int) async -> (url: URL, height: Int, heights: [Int], hls: Bool)? {
        if !(videoCache[videoID].map { $0.1 > Date() } ?? false) {
            var list: [VideoFormat] = []
            if let quick = try? await withTimeout(4, { [visitorData] in
                try await Self.quickResolve(videoID, dataSaver: false, visitorData: visitorData)
            }) {
                if let v = quick.visitorData { visitorData = v }
                list = quick.videos
            }
            // The quick links had no H.264 picture: the full extraction's.
            if list.isEmpty, let streams = try? await YouTube(videoID: videoID, methods: [.local, .remote]).streams {
                list = streams.filterVideoOnly().compactMap { s in
                    guard s.fileExtension == .mp4, s.isNativelyPlayable, let h = s.videoResolution, h > 0 else { return nil }
                    return VideoFormat(height: h, url: s.url, rate: s.averageBitrate ?? s.bitrate ?? 0)
                }
            }
            if !list.isEmpty { videoCache[videoID] = (list, Date().addingTimeInterval(3 * 3600)) }
        }
        if let list = videoCache[videoID]?.0, let lowest = list.min(by: { $0.height < $1.height }) {
            let heights = Array(Set(list.map(\.height))).sorted()
            let pool = list.filter { $0.height <= maxHeight }
            let pick = (pool.isEmpty ? [lowest] : pool).max { ($0.height, $0.rate) < ($1.height, $1.rate) } ?? lowest
            return (pick.url, pick.height, heights, false)
        }
        // Last: the iPhone app's stream.
        if !(hlsVideoCache[videoID].map { $0.2 > Date() } ?? false) {
            guard let r = try? await withTimeout(5, { [visitorData] in
                try await Self.quickResolve(videoID, dataSaver: false, visitorData: visitorData, client: .iOS)
            }), r.stream.source == "ios-hls" else { return nil }
            let heights = await Self.streamHeights(r.stream.url)
            guard !heights.isEmpty else { return nil }
            hlsVideoCache[videoID] = (r.stream.url, heights, Date().addingTimeInterval(3 * 3600))
        }
        guard let entry = hlsVideoCache[videoID], let lowest = entry.1.first else { return nil }
        return (entry.0, entry.1.last(where: { $0 <= maxHeight }) ?? lowest, entry.1, true)
    }

    /// The picture heights a stream comes in (from its RESOLUTION=WxH lines).
    private static func streamHeights(_ url: URL) async -> [Int] {
        guard let (data, _) = try? await URLSession.shared.data(from: url),
              let text = String(data: data, encoding: .utf8) else { return [] }
        var found = Set<Int>()
        for line in text.split(separator: "\n") {
            guard let r = line.range(of: "RESOLUTION=") else { continue }
            let value = line[r.upperBound...].prefix { $0.isNumber || $0 == "x" }
            if let h = value.split(separator: "x").last.flatMap({ Int($0) }), h > 0 { found.insert(h) }
        }
        return found.sorted()
    }

    /// YouTube's visionOS client hands out direct audio links without the web page or signature
    /// decoding (yt-dlp uses it the same way).
    /// The YouTube apps Drift can ask for audio links.
    enum QuickClient: Sendable {
        case visionOS, iOS
    }

    /// How YouTube's iPhone app introduces itself (its streams' pieces are fetched the same way).
    static let iOSAppAgent = "com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)"

    private static func quickResolve(_ videoID: String, dataSaver: Bool, visitorData: String?,
                                     client kind: QuickClient = .visionOS) async throws -> QuickResult {
        let ua: String, clientNumber: String, version: String
        var client: [String: Any]
        switch kind {
        case .visionOS:
            ua = "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
            clientNumber = "101"
            version = "1.02"
            client = ["clientName": "VISIONOS", "clientVersion": version,
                      "deviceMake": "Apple", "deviceModel": "RealityDevice17,1",
                      "osName": "visionOS", "osVersion": "26.5.23O471"]
        case .iOS:
            version = "20.10.4"
            ua = iOSAppAgent
            clientNumber = "5"
            client = ["clientName": "IOS", "clientVersion": version,
                      "deviceMake": "Apple", "deviceModel": "iPhone16,2",
                      "osName": "iPhone", "osVersion": "18.3.2.22D82"]
        }
        client["userAgent"] = ua
        client["hl"] = "en"
        client["gl"] = "US"
        var req = URLRequest(url: URL(string: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 4
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        req.setValue(clientNumber, forHTTPHeaderField: "X-YouTube-Client-Name")
        req.setValue(version, forHTTPHeaderField: "X-YouTube-Client-Version")
        req.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        if let visitorData { req.setValue(visitorData, forHTTPHeaderField: "X-Goog-Visitor-Id") }
        if let visitorData { client["visitorData"] = visitorData }
        let body: [String: Any] = ["context": ["client": client], "videoId": videoID,
                                   "contentCheckOk": true, "racyCheckOk": true]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: req)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw URLError(.badServerResponse)
        }
        let status = (json["playabilityStatus"] as? [String: Any])?["status"] as? String
        let streaming = json["streamingData"] as? [String: Any]
        guard status == "OK" else {
            let playability = json["playabilityStatus"] as? [String: Any]
            let why = (playability?["reason"] as? String) ?? ""
            throw StreamError.unplayable([status ?? "no status", why].filter { !$0.isEmpty }.joined(separator: ": "))
        }
        guard let details = json["videoDetails"] as? [String: Any],
              (details["videoId"] as? String) == videoID
        else { throw StreamError.noAudio }
        let formats = (streaming?["adaptiveFormats"] as? [[String: Any]]) ?? []
        let visitor = (json["responseContext"] as? [String: Any])?["visitorData"] as? String
        let seconds = (details["lengthSeconds"] as? String).flatMap(Double.init)

        // Direct-link AAC audio in the original language (no dubbed tracks).
        let audio = formats.filter { f in
            guard let mime = f["mimeType"] as? String, mime.hasPrefix("audio/mp4"),
                  f["url"] is String else { return false }
            if let track = f["audioTrack"] as? [String: Any], (track["audioIsDefault"] as? Bool) == false { return false }
            return true
        }
        func rate(_ f: [String: Any]) -> Int {
            (f["averageBitrate"] as? Int) ?? (f["bitrate"] as? Int) ?? 0
        }
        // iPhone app: only its stream is used (its file links stop working partway through a song).
        if kind == .iOS {
            guard let hls = (streaming?["hlsManifestUrl"] as? String).flatMap(URL.init(string:)) else {
                throw StreamError.noStream
            }
            return QuickResult(stream: ResolvedStream(url: hls, label: "Stream", duration: seconds, source: "ios-hls"),
                               visitorData: visitor)
        }
        guard let pick = dataSaver ? audio.min(by: { rate($0) < rate($1) }) : audio.max(by: { rate($0) < rate($1) }),
              let s = pick["url"] as? String, let url = URL(string: s) else {
            throw StreamError.noAudio
        }
        let kbps = rate(pick) / 1000
        var length = (pick["approxDurationMs"] as? String).flatMap(Double.init).map { $0 / 1000 }
        if length == nil, let secs = seconds, secs > 0 { length = secs }
        // Picture-only H.264 versions, for episode video.
        let videos: [VideoFormat] = formats.compactMap { f in
            guard let mime = f["mimeType"] as? String, mime.hasPrefix("video/mp4"), mime.contains("avc1"),
                  let s = f["url"] as? String, let url = URL(string: s),
                  let height = f["height"] as? Int, height > 0 else { return nil }
            return VideoFormat(height: height, url: url, rate: rate(f))
        }
        return QuickResult(stream: ResolvedStream(url: url, label: kbps > 0 ? "AAC · \(kbps) kbps" : "AAC",
                                                  duration: length),
                           visitorData: visitor, videos: videos)
    }

    func invalidate(_ videoID: String) {
        // A link that failed to play: next time use the full extraction for this video.
        quickFailed.insert(videoID)
        cache[videoID + "#low"] = nil
        cache[videoID + "#best"] = nil
    }
}
