import AVFoundation
import Foundation

/// Saves the sound of a stream from YouTube's iPhone app as a normal .m4a file: for songs YouTube only
/// streams (no single audio file to download). The stream's audio comes in short pieces, which are
/// fetched one after another, joined, and wrapped as an M4A without re-encoding.
enum HLSAudio {
    enum Failure: LocalizedError {
        case step(String)
        case cancelled
        var errorDescription: String? {
            switch self {
            case .step(let what): what
            case .cancelled: "cancelled"
            }
        }
    }

    /// `master`: the stream's address. `keepGoing` is asked between pieces (false stops it).
    static func save(_ master: URL, to dest: URL,
                     progress: @escaping @MainActor (Double) -> Void,
                     keepGoing: @escaping @MainActor () -> Bool) async throws {
        let list = try await text(master, "the stream's list")
        // The audio-only versions (best first); otherwise the smallest version with picture (its sound is used).
        let media = mediaPlaylist(in: list, base: master) ?? master
        let playlist = media == master ? list : try await text(media, "the sound's list")
        let (initURL, segments) = parse(playlist, base: media)
        guard !segments.isEmpty else {
            throw Failure.step("the stream listed no pieces (\(playlist.count) characters, starts \"\(playlist.prefix(40))\")")
        }

        var joined = Data()
        if let initURL { joined.append(try await data(initURL, "the first piece")) }
        let isTS = initURL == nil
        var ts = TSAudio()
        for (n, url) in segments.enumerated() {
            guard await keepGoing() else { throw Failure.cancelled }
            let piece = try await data(url, "piece \(n + 1) of \(segments.count)")
            if isTS { joined.append(ts.audio(from: piece)) } else { joined.append(piece) }
            let done = Double(n + 1) / Double(segments.count)
            await progress(done * 0.95)
        }
        guard joined.count > 10_000 else {
            throw Failure.step("no sound found in the pieces (\(joined.count) bytes kept, \(isTS ? "MPEG-TS" : "MP4") pieces)")
        }

        // fMP4 pieces already make an M4A; MPEG-TS pieces give raw AAC (ADTS), which gets wrapped.
        let raw = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + (isTS ? ".aac" : ".m4a"))
        try joined.write(to: raw)
        defer { try? FileManager.default.removeItem(at: raw) }
        try? FileManager.default.removeItem(at: dest)
        try await wrap(raw, to: dest)
        await progress(1)
    }

    /// Rewrites any audio file as an M4A: without re-encoding if possible, else as AAC.
    private static func wrap(_ source: URL, to dest: URL) async throws {
        let asset = AVURLAsset(url: source)
        var why = "no way to convert it"
        for preset in [AVAssetExportPresetPassthrough, AVAssetExportPresetAppleM4A] {
            guard let export = AVAssetExportSession(asset: asset, presetName: preset) else { continue }
            export.outputURL = dest
            export.outputFileType = .m4a
            await export.export()
            if export.status == .completed { return }
            why = export.error?.localizedDescription ?? "status \(export.status.rawValue)"
            try? FileManager.default.removeItem(at: dest)
        }
        throw Failure.step("couldn't turn the sound into a song file (\(why))")
    }

    // MARK: Playlists

    /// The best audio-only rendition (#EXT-X-MEDIA TYPE=AUDIO), or the lowest-bandwidth variant.
    private static func mediaPlaylist(in master: String, base: URL) -> URL? {
        let lines = master.components(separatedBy: .newlines)
        guard lines.contains(where: { $0.hasPrefix("#EXT-X-STREAM-INF") || $0.hasPrefix("#EXT-X-MEDIA") }) else { return nil }
        var audio: [(rate: Int, url: URL)] = []
        for line in lines where line.hasPrefix("#EXT-X-MEDIA:") && line.contains("TYPE=AUDIO") {
            guard let uri = attribute("URI", in: line), let url = URL(string: uri, relativeTo: base)?.absoluteURL else { continue }
            if attribute("DEFAULT", in: line) == "NO", line.contains("dubbed") { continue }
            // YouTube names the group after the format: 234 is 128 kbps AAC, 233 is 48 kbps.
            let group = Int(attribute("GROUP-ID", in: line) ?? "") ?? 0
            audio.append((group == 234 ? 2 : group == 233 ? 1 : 0, url))
        }
        if let best = audio.max(by: { $0.rate < $1.rate }) { return best.url }
        var variants: [(bandwidth: Int, url: URL)] = []
        for (i, line) in lines.enumerated() where line.hasPrefix("#EXT-X-STREAM-INF:") && i + 1 < lines.count {
            let bandwidth = Int(attribute("BANDWIDTH", in: line) ?? "") ?? .max
            if let url = URL(string: lines[i + 1].trimmingCharacters(in: .whitespaces), relativeTo: base)?.absoluteURL {
                variants.append((bandwidth, url))
            }
        }
        return variants.min(by: { $0.bandwidth < $1.bandwidth })?.url
    }

    private static func parse(_ playlist: String, base: URL) -> (initURL: URL?, segments: [URL]) {
        var initURL: URL?
        var segments: [URL] = []
        for raw in playlist.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#EXT-X-MAP:"), let uri = attribute("URI", in: line) {
                initURL = URL(string: uri, relativeTo: base)?.absoluteURL
            } else if !line.isEmpty, !line.hasPrefix("#"), let url = URL(string: line, relativeTo: base)?.absoluteURL {
                segments.append(url)
            }
        }
        return (initURL, segments)
    }

    /// An attribute's value in a tag line (quotes removed).
    private static func attribute(_ name: String, in line: String) -> String? {
        guard let range = line.range(of: name + "=") else { return nil }
        let rest = line[range.upperBound...]
        if rest.hasPrefix("\"") {
            let body = rest.dropFirst()
            return body.firstIndex(of: "\"").map { String(body[..<$0]) }
        }
        return String(rest.prefix { $0 != "," })
    }

    // MARK: Network

    private static func text(_ url: URL, _ what: String) async throws -> String {
        String(decoding: try await data(url, what), as: UTF8.self)
    }

    /// One piece, with two more tries (a piece now and then times out).
    private static func data(_ url: URL, _ what: String) async throws -> Data {
        var last: Error = Failure.step("couldn't load \(what)")
        for attempt in 0..<3 {
            do {
                var req = URLRequest(url: url)
                req.timeoutInterval = 20
                req.allowsCellularAccess = AppSettings.shared.downloadOverCellular
                // As YouTube's iPhone app asks for them (the stream was handed out to that app).
                req.setValue(StreamResolver.iOSAppAgent, forHTTPHeaderField: "User-Agent")
                let (d, response) = try await URLSession.shared.data(for: req)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard (200..<300).contains(code) else {
                    throw Failure.step("YouTube answered \(code) for \(what)")
                }
                return d
            } catch let failure as Failure {
                last = failure
                try? await Task.sleep(for: .milliseconds(500 * (attempt + 1)))
            } catch {
                last = Failure.step("couldn't load \(what): \(error.localizedDescription)")
                try? await Task.sleep(for: .milliseconds(500 * (attempt + 1)))
            }
        }
        throw last
    }
}

/// Pulls the AAC sound (ADTS frames) out of MPEG-TS pieces.
private struct TSAudio {
    private var pmtPID: Int?
    private var audioPID: Int?

    mutating func audio(from ts: Data) -> Data {
        let bytes = [UInt8](ts)
        var out = Data()
        var start = 0
        // Find the first packet boundary.
        while start < bytes.count, bytes[start] != 0x47 { start += 1 }
        var i = start
        while i + 188 <= bytes.count {
            defer { i += 188 }
            guard bytes[i] == 0x47 else { continue }
            let pusi = bytes[i + 1] & 0x40 != 0
            let pid = (Int(bytes[i + 1] & 0x1F) << 8) | Int(bytes[i + 2])
            let control = (bytes[i + 3] >> 4) & 0x3
            guard control & 0x1 != 0 else { continue }
            var p = i + 4
            if control & 0x2 != 0 { p += 1 + Int(bytes[i + 4]) }
            let end = i + 188
            guard p < end else { continue }
            if pid == 0 {
                if pusi { readPAT(bytes, from: p, end: end) }
            } else if pid == pmtPID {
                if pusi { readPMT(bytes, from: p, end: end) }
            } else if pid == audioPID {
                if pusi {
                    // PES header: 00 00 01, stream id, length (2), flags (2), header length, then the header.
                    guard p + 9 <= end, bytes[p] == 0, bytes[p + 1] == 0, bytes[p + 2] == 1 else { continue }
                    p += 9 + Int(bytes[p + 8])
                }
                if p < end { out.append(contentsOf: bytes[p..<end]) }
            }
        }
        return out
    }

    private mutating func readPAT(_ b: [UInt8], from start: Int, end: Int) {
        let t = start + 1 + Int(b[start])
        guard t + 8 <= end else { return }
        let length = (Int(b[t + 1] & 0x0F) << 8) | Int(b[t + 2])
        var i = t + 8
        let stop = min(end, t + 3 + length - 4)
        while i + 4 <= stop {
            let program = (Int(b[i]) << 8) | Int(b[i + 1])
            if program != 0 { pmtPID = (Int(b[i + 2] & 0x1F) << 8) | Int(b[i + 3]); return }
            i += 4
        }
    }

    private mutating func readPMT(_ b: [UInt8], from start: Int, end: Int) {
        let t = start + 1 + Int(b[start])
        guard t + 12 <= end else { return }
        let length = (Int(b[t + 1] & 0x0F) << 8) | Int(b[t + 2])
        let info = (Int(b[t + 10] & 0x0F) << 8) | Int(b[t + 11])
        var i = t + 12 + info
        let stop = min(end, t + 3 + length - 4)
        while i + 5 <= stop {
            let type = b[i]
            let pid = (Int(b[i + 1] & 0x1F) << 8) | Int(b[i + 2])
            let esInfo = (Int(b[i + 3] & 0x0F) << 8) | Int(b[i + 4])
            // 0x0F: AAC in ADTS frames.
            if type == 0x0F { audioPID = pid; return }
            i += 5 + esInfo
        }
    }
}
