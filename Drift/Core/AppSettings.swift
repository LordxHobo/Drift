import SwiftUI
import UIKit
import Observation

/// Overall look: Drift's own (Spotify-like) or Apple Music–like.
/// The home screen icon in the Apple Music style.
enum MusicIcon: String, CaseIterable {
    case pink, white

    var title: String {
        switch self {
        case .pink: "Pink"
        case .white: "White"
        }
    }
}

enum UIStyle: String, CaseIterable {
    case spotify, music, ipod

    var title: String {
        switch self {
        case .spotify: "Spotify"
        case .music: "Apple Music"
        case .ipod: "iPod"
        }
    }
}

/// The iPod theme's ways of browsing (only the click wheel so far).
enum IPodStyle: String, CaseIterable {
    case wheel, summoned, crate, arc

    var title: String {
        switch self {
        case .wheel: "Click wheel"
        case .summoned: "Summoned wheel"
        case .crate: "Record crate"
        case .arc: "Thumb arc"
        }
    }

    var detail: String {
        switch self {
        case .wheel: "Cover Flow and a full click wheel."
        case .summoned: "Touch anywhere for a click wheel under your thumb."
        case .crate: "Flip through sleeves; play on a turntable."
        case .arc: "A dial along the bottom edge."
        }
    }

    var available: Bool { true }
}

enum Appearance: String, CaseIterable {
    case dark, light, system

    var title: String {
        switch self {
        case .dark: "Dark"
        case .light: "Light"
        case .system: "Device"
        }
    }

    var style: UIUserInterfaceStyle {
        switch self {
        case .dark: .dark
        case .light: .light
        case .system: .unspecified
        }
    }
}

@Observable
final class AppSettings {
    static let shared = AppSettings()

    @ObservationIgnored private let defaults = UserDefaults.standard

    var accentIndex: Int { didSet { defaults.set(accentIndex, forKey: "accentIndex") } }
    /// Lowest-bitrate stream instead of the best one.
    var dataSaver: Bool { didSet { defaults.set(dataSaver, forKey: "dataSaver") } }
    /// YouTube viewer: the next video starts by itself when one ends (music always goes on down the list).
    var autoplayVideos: Bool { didSet { defaults.set(autoplayVideos, forKey: "autoplayVideos") } }
    /// Skip intros/outros/talking marked by the SponsorBlock community.
    var skipNonMusic: Bool { didSet { defaults.set(skipNonMusic, forKey: "skipNonMusic") } }
    /// Search YouTube Music "songs" (album audio) instead of all results incl. music videos.
    var preferOfficialAudio: Bool { didSet { defaults.set(preferOfficialAudio, forKey: "preferOfficialAudio") } }
    /// Play the explicit (uncensored) version of a song when there is one.
    var preferExplicit: Bool { didSet { defaults.set(preferExplicit, forKey: "preferExplicit") } }
    var downloadOverCellular: Bool { didSet { defaults.set(downloadOverCellular, forKey: "downloadOverCellular") } }
    /// How much space recently played songs may take (MB, 0 = don't keep them).
    var songCacheMB: Int {
        didSet {
            defaults.set(songCacheMB, forKey: PlayCache.limitKey)
            Task { await PlayCache.shared.limitChanged() }
        }
    }
    /// Current lyric line as a Live Activity (lock screen, Dynamic Island, CarPlay on iOS 26).
    /// Move on when a song ends in a long stretch of silence.
    var skipSilence: Bool { didSet { defaults.set(skipSilence, forKey: "skipSilence") } }
    /// Songs that stream play in YouTube's own player (instant starts); off: Drift's own player.
    var musicInYouTubePlayer: Bool { didSet { defaults.set(musicInYouTubePlayer, forKey: "musicInYouTubePlayer") } }
    /// The equalizer (this phone only): on or off, and the gain of each band in dB.
    var eqEnabled: Bool {
        didSet {
            defaults.set(eqEnabled, forKey: "eqEnabled")
            EqualizerState.shared.set(enabled: eqEnabled, gains: eqGains)
            Task { @MainActor in Player.shared.equalizerChanged() }
        }
    }
    var eqGains: [Double] {
        didSet {
            defaults.set(eqGains, forKey: "eqGains")
            EqualizerState.shared.set(enabled: eqEnabled, gains: eqGains)
        }
    }
    var lyricsLiveActivity: Bool { didSet { defaults.set(lyricsLiveActivity, forKey: "lyricsLiveActivity") } }
    /// Skip sponsor reads, self-promotion and subscribe reminders in podcasts (SponsorBlock).
    var skipSponsors: Bool { didSet { defaults.set(skipSponsors, forKey: "skipSponsors") } }
    var podcastSpeed: Double { didSet { defaults.set(podcastSpeed, forKey: "podcastSpeed") } }
    /// Episodes show their video in the player (the sound stays the same).
    var podcastVideo: Bool { didSet { defaults.set(podcastVideo, forKey: "podcastVideo") } }
    /// Highest video quality (height); 4320 = the sharpest there is.
    var videoQuality: Int { didSet { defaults.set(videoQuality, forKey: "videoQuality") } }
    /// YouTube viewer captions: the language last picked ("" = off), and its translation if any.
    var ytCaptions: String { didSet { defaults.set(ytCaptions, forKey: "ytCaptions") } }
    var ytCaptionsTranslate: String { didSet { defaults.set(ytCaptionsTranslate, forKey: "ytCaptionsTranslate") } }
    /// Liquid Glass tab bar, mini player, drawer and player buttons (iOS 26+).
    var glassEffects: Bool { didSet { defaults.set(glassEffects, forKey: "glassEffects") } }
    /// Current lyric line in the lock screen / CarPlay Now Playing info (in place of the artist).
    var lyricsInNowPlaying: Bool {
        didSet {
            defaults.set(lyricsInNowPlaying, forKey: "lyricsInNowPlaying")
            Task { @MainActor in LyricsActivity.shared.settingChanged() }
        }
    }
    /// Which icon the Apple Music style uses.
    var musicIcon: MusicIcon {
        didSet {
            defaults.set(musicIcon.rawValue, forKey: "musicIcon")
            Task { @MainActor in AppIconSwitcher.match() }
        }
    }
    var uiStyle: UIStyle {
        didSet {
            defaults.set(uiStyle.rawValue, forKey: "uiStyle")
            Task { @MainActor in AppIconSwitcher.match() }
        }
    }
    /// The iPod theme: its style, and whether the wheel ticks (haptics) and clicks (sound).
    var ipodStyle: IPodStyle { didSet { defaults.set(ipodStyle.rawValue, forKey: "ipodStyle") } }
    var ipodHaptics: Bool { didSet { defaults.set(ipodHaptics, forKey: "ipodHaptics") } }
    var ipodClicks: Bool { didSet { defaults.set(ipodClicks, forKey: "ipodClicks") } }
    /// Dark (default), light, or follow the iPhone's setting.
    var appearance: Appearance {
        didSet {
            defaults.set(appearance.rawValue, forKey: "appearance")
            applyAppearance()
        }
    }

    private init() {
        let d = UserDefaults.standard
        accentIndex = d.object(forKey: "accentIndex") as? Int ?? 0
        dataSaver = d.bool(forKey: "dataSaver")
        autoplayVideos = d.object(forKey: "autoplayVideos") as? Bool ?? true
        skipNonMusic = d.object(forKey: "skipNonMusic") as? Bool ?? true
        skipSilence = d.object(forKey: "skipSilence") as? Bool ?? true
        musicInYouTubePlayer = d.object(forKey: "musicInYouTubePlayer") as? Bool ?? true
        preferOfficialAudio = d.object(forKey: "preferOfficialAudio") as? Bool ?? true
        preferExplicit = d.object(forKey: "preferExplicit") as? Bool ?? true
        downloadOverCellular = d.bool(forKey: "downloadOverCellular")
        songCacheMB = d.object(forKey: PlayCache.limitKey) as? Int ?? PlayCache.defaultLimitMB
        lyricsLiveActivity = d.object(forKey: "lyricsLiveActivity") as? Bool ?? true
        let eqOn = d.bool(forKey: "eqEnabled")
        let saved = d.array(forKey: "eqGains") as? [Double] ?? []
        let gains = saved.count == Equalizer.bands.count ? saved : [Double](repeating: 0, count: Equalizer.bands.count)
        eqEnabled = eqOn
        eqGains = gains
        EqualizerState.shared.set(enabled: eqOn, gains: gains)
        skipSponsors = d.object(forKey: "skipSponsors") as? Bool ?? true
        podcastSpeed = d.object(forKey: "podcastSpeed") as? Double ?? 1
        podcastVideo = d.bool(forKey: "podcastVideo")
        videoQuality = d.object(forKey: "videoQuality") as? Int ?? 720
        ytCaptions = d.string(forKey: "ytCaptions") ?? ""
        ytCaptionsTranslate = d.string(forKey: "ytCaptionsTranslate") ?? ""
        glassEffects = d.bool(forKey: "glassEffects")
        lyricsInNowPlaying = d.object(forKey: "lyricsInNowPlaying") as? Bool ?? false
        uiStyle = d.string(forKey: "uiStyle").flatMap(UIStyle.init(rawValue:)) ?? .spotify
        ipodStyle = d.string(forKey: "ipodStyle").flatMap(IPodStyle.init(rawValue:)) ?? .wheel
        ipodHaptics = d.object(forKey: "ipodHaptics") as? Bool ?? true
        ipodClicks = d.bool(forKey: "ipodClicks")
        musicIcon = d.string(forKey: "musicIcon").flatMap(MusicIcon.init(rawValue:)) ?? .pink
        appearance = d.string(forKey: "appearance").flatMap(Appearance.init(rawValue:)) ?? .dark
    }

    var accentHex: UInt32 {
        if uiStyle == .music { return Theme.musicRed }
        return Theme.accents[min(max(accentIndex, 0), Theme.accents.count - 1)]
    }
    /// A little darker in light mode so it stays readable on white.
    var accent: Color {
        if uiStyle == .music { return Color(hex: Theme.musicRed) }
        let h = accentHex
        func dim(_ shift: UInt32) -> UInt32 { UInt32(Double((h >> shift) & 0xFF) * 0.78) << shift }
        return Theme.dynamic(dark: h, light: dim(16) | dim(8) | dim(0))
    }

    /// Sets the look on every window (more reliable than SwiftUI's preferredColorScheme when going back to "Device").
    func applyAppearance() {
        let style = appearance.style
        Task { @MainActor in Self.apply(style) }
    }

    @MainActor private static func apply(_ style: UIUserInterfaceStyle) {
        for scene in UIApplication.shared.connectedScenes {
            guard let ws = scene as? UIWindowScene else { continue }
            for w in ws.windows { w.overrideUserInterfaceStyle = style }
        }
    }
}
