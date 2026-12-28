import SwiftUI
import UIKit
import WebKit

/// Videos from the YouTube viewer, played by YouTube's own mobile player (like ProTube does), in a web view
/// signed in as you: it starts at once, picks the quality itself and gets past YouTube's checks. Drift's own
/// controls, timeline, SponsorBlock and queue sit on top; the page shows only the video, with ads taken out
/// of YouTube's answers (and any left skipped) and ad servers blocked.
@Observable @MainActor
final class YTWebPlayer {
    static let shared = YTWebPlayer()

    /// The video loaded, and where it is.
    private(set) var videoID: String?
    private(set) var time: Double = 0
    private(set) var duration: Double = 0
    private(set) var playing = false
    private(set) var buffering = false
    /// Has a picture (the first frame came).
    private(set) var ready = false
    /// An ad is being skipped.
    private(set) var ad = false
    /// A song (sound only matters: the smallest picture, and Drift's equalizer and silence meter in the page).
    private(set) var music = false
    /// The page's sound processing is running (the equalizer and silence meter work).
    private(set) var soundProcessing = false
    /// The loudest moment since the last check (nil: not measured).
    @ObservationIgnored private var loudest: Float?
    /// The page's sound processing went quiet once on this phone: not tried again (remembered, so a song
    /// never starts over for it again).
    @ObservationIgnored private var processingBroken = UserDefaults.standard.bool(forKey: "ytSoundProcessingBroken") {
        didSet { UserDefaults.standard.set(processingBroken, forKey: "ytSoundProcessingBroken") }
    }
    @ObservationIgnored private var soundSent = false

    /// The qualities YouTube offers for it (heights), and the one asked for.
    private(set) var heights: [Int] = []
    /// The video's captions as YouTube's player offers them (nil until read).
    private(set) var captions: YTCaptions?
    private(set) var height: Int?

    /// What the player hears: new state, the end, or a video YouTube's player couldn't play.
    @ObservationIgnored var onState: (() -> Void)?
    @ObservationIgnored var onEnded: (() -> Void)?
    @ObservationIgnored var onError: ((String) -> Void)?

    @ObservationIgnored let web: WKWebView
    @ObservationIgnored private let bridge = Bridge()
    @ObservationIgnored private var endedReported = false
    @ObservationIgnored private var loadedAt = Date()
    @ObservationIgnored private var qualitySet = false
    @ObservationIgnored private var rate: Float = 1
    @ObservationIgnored private var errorReported = false
    @ObservationIgnored private var stallCheck: Task<Void, Never>?

    private init() {
        Self.made = true
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.allowsPictureInPictureMediaPlayback = true   // Drift's PiP button (VideoPiP)
        config.allowsAirPlayForMediaPlayback = true
        config.websiteDataStore = .default()   // signed in (YTSignInSheet signs in here)
        let content = WKUserContentController()
        content.addUserScript(WKUserScript(source: Self.script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        content.add(bridge, name: "drift")
        config.userContentController = content
        web = YTPlayerWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 180), configuration: config)
        // The page never makes room for the notch or home bar: the video fills its box wherever it is.
        web.setMinimumViewportInset(.zero, maximumViewportInset: .zero)
        web.customUserAgent = YTViewer.signInUA
        web.isOpaque = false
        web.backgroundColor = .black
        web.scrollView.backgroundColor = .black
        web.scrollView.isScrollEnabled = false
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.isUserInteractionEnabled = false   // Drift's controls take the taps
        web.navigationDelegate = bridge
        bridge.owner = self
        Self.blockAds(in: content)
        // In the background iOS may pause it: ask it to go on (the page keeps it going after that).
        _ = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { YTWebPlayer.shared.keepPlaying() }
        }
    }

    // MARK: Playing

    /// A YouTube page with its player is loaded (the next video can switch in it, without a new page).
    @ObservationIgnored private var pageReady = false

    /// `fresh`: a new page even if the one loaded could switch (after its sound processing went quiet).
    func load(_ id: String, at: Double, autoplay: Bool, music: Bool = false, fresh: Bool = false) {
        PlaybackLog.add("web: load \(id) at \(Int(at))s autoplay=\(autoplay) music=\(music) fresh=\(fresh)")
        videoID = id
        self.music = music
        soundProcessing = false
        soundSent = false
        loudest = nil
        time = at
        duration = 0
        playing = false
        buffering = true
        ready = false
        ad = false
        heights = []
        endedReported = false
        errorReported = false
        errorSince = nil
        qualitySet = false
        captions = nil
        loadedAt = Date()
        // The quality is set before it starts (changing it while playing makes YouTube's player start over).
        let h = music ? 144 : AppSettings.shared.dataSaver ? 360 : min(AppSettings.shared.videoQuality, 2160)
        height = h
        let full = { [weak self] in
            guard let self, self.videoID == id else { return }
            self.pageReady = false
            var hash = "drift-at=\(Int(at))&drift-q=\(h)"
            if !autoplay { hash += "&drift-paused" }
            if self.processingBroken { hash += "&drift-nofx" }
            guard let url = URL(string: "https://m.youtube.com/watch?v=\(id)&ra=m#\(hash)") else { return }
            // The one playing stops now, not when the new page is in.
            self.run("__drift.pause()")
            self.web.load(URLRequest(url: url))
        }
        // (Switching videos inside the page already loaded turned out slower on YouTube's real page: a fresh one.)
        full()
        YTWebHost.ensureParked()
        // Nothing playing 15 s in (page didn't load, or YouTube's player gave up): let the player fall back.
        stallCheck?.cancel()
        stallCheck = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            guard let self, !Task.isCancelled, self.videoID == id, self.duration == 0, !self.ad, autoplay else { return }
            self.reportError("YouTube's player didn't start")
        }
    }

    func play() { run("__drift.play()") }
    func pause() { run("__drift.pause()") }
    func seek(to t: Double) {
        time = t
        endedReported = false
        run("__drift.seek(\(t))")
    }
    func setRate(_ r: Float) {
        rate = r
        run("__drift.rate(\(r))")
    }

    /// A quality (height), from the menu: remembered for the next videos too.
    func choose(_ h: Int) {
        AppSettings.shared.videoQuality = h
        height = h
        run("__drift.quality('\(Self.label(h))')")
    }

    /// Made yet (it's only made for the first video or song played in it).
    private static var made = false

    /// The equalizer or silence skipping changed in Settings.
    static func soundSettingsChanged() {
        if made { shared.sendSound() }
    }

    /// Drift's equalizer and silence meter, in the page (songs only).
    private func sendSound() {
        let s = AppSettings.shared
        // iOS doesn't pass YouTube's player's sound to the page's audio processing (the equalizer did
        // nothing there), so it isn't tried on iPhone: songs move to Drift's own player when the equalizer is on.
        let wanted = false
        let gains = s.eqGains.map { String(format: "%.2f", $0) }.joined(separator: ",")
        run("__drift.fx(\(wanted), \(s.eqEnabled), [\(gains)])")
    }

    /// The loudest moment since the last call (0 = silence), then starts over. nil = not measured.
    func takeLoudest() -> Float? {
        let l = loudest
        loudest = nil
        return l
    }

    /// Unloads it, if it was ever used.
    static func stopIfUsed() {
        if made { shared.stop() }
    }

    /// Unloads it (music plays, or the video was closed).
    func stop() {
        guard videoID != nil else { return }
        videoID = nil
        playing = false
        ready = false
        stallCheck?.cancel()
        pageReady = false
        web.load(URLRequest(url: URL(string: "about:blank")!))
    }

    /// Into or out of the system's picture in picture (from Drift's button: it counts as a tap).
    func togglePictureInPicture() {
        web.evaluateJavaScript("window.__drift ? __drift.pip() : 'none'") { result, _ in
            if let r = result as? String, r != "ok" { print("PiP:", r) }
        }
    }

    private func keepPlaying() {
        guard videoID != nil, playing || buffering else { return }
        for delay in [0.3, 1.0, 2.5] {
            Task {
                try? await Task.sleep(for: .seconds(delay))
                self.run("__drift.play()")
            }
        }
    }

    private func run(_ js: String) {
        web.evaluateJavaScript("window.__drift && \(js)", completionHandler: nil)
    }

    @ObservationIgnored private var errorSince: Date?

    private func reportError(_ text: String) {
        PlaybackLog.add("web: error \"\(text)\" (already reported: \(errorReported))")
        guard !errorReported else { return }
        errorReported = true
        // Kept for Stream info, so a switch to Drift's own player can be explained.
        UserDefaults.standard.set("\(Date().formatted(date: .abbreviated, time: .standard)): \(text)", forKey: "ytLastFallback")
        onError?(text)
    }

    fileprivate func received(_ m: [String: Any]) {
        // The page's sound processing isn't getting the sound: the song again without it.
        if (m["k"] as? String) == "fxdead", let id = videoID, (m["v"] as? String) == id {
            processingBroken = true
            load(id, at: m["t"] as? Double ?? time, autoplay: true, music: music, fresh: true)
            return
        }
        if (m["k"] as? String) == "log" {
            PlaybackLog.add("page: \(m["m"] as? String ?? "")")
            return
        }
        if (m["k"] as? String) == "remote" {
            // The lock screen or the floating video: play, pause, next, previous.
            let p = Player.shared
            switch m["a"] as? String {
            case "pause": if p.isPlaying { p.pause() }
            case "play": if !p.isPlaying { p.resume() }
            case "next": p.next()
            case "previous": p.skipToPrevious()
            default: break
            }
            return
        }
        if (m["k"] as? String) == "pip" {
            VideoPiP.shared.webChanged(m["on"] as? Bool ?? false)
            return
        }
        guard (m["k"] as? String) == "state", let id = videoID else { return }
        if !soundSent {
            soundSent = true
            sendSound()
        }
        soundProcessing = m["fx"] as? Bool ?? false
        if let level = m["level"] as? Double, level >= 0 {
            loudest = max(loudest ?? 0, Float(level))
        }
        // YouTube went on to another video by itself: Drift picks what's next.
        if let v = m["v"] as? String, !v.isEmpty, v != id {
            // (Not right after asking for another one: the page is still switching.)
            if Date().timeIntervalSince(loadedAt) > 4 { run("__drift.pause()") }
            return
        }
        pageReady = true
        let isAd = m["ad"] as? Bool ?? false
        ad = isAd
        let t = m["t"] as? Double ?? 0
        let d = m["d"] as? Double ?? 0
        if !isAd, t >= 0 { time = t }
        if !isAd, d > 0 {
            duration = d
            if !ready {
                ready = true
                PlaybackLog.add("web: started, \(Int(d))s long, at \(String(format: "%.1f", t))s")
            }
            stallCheck?.cancel()
        }
        playing = m["playing"] as? Bool ?? false
        buffering = m["buffering"] as? Bool ?? false
        if playing, !qualitySet {
            qualitySet = true
            if rate != 1 { setRate(rate) }
            readQualities()
            readCaptions(apply: true)
        }
        // An error message that stays up (2 s) before the video got going: YouTube's player can't play it.
        if let e = m["error"] as? String, !e.isEmpty, errorSince == nil { PlaybackLog.add("page shows an error: \(e)") }
        if let e = m["error"] as? String, !e.isEmpty, duration == 0 {
            if let since = errorSince, Date().timeIntervalSince(since) >= 2 { reportError(e) } else if errorSince == nil { errorSince = Date() }
        } else {
            errorSince = nil
        }
        if (m["ended"] as? Bool) == true, !endedReported {
            endedReported = true
            onEnded?()
        }
        onState?()
    }

    /// Reads the captions on offer (they appear a moment after the captions part of YouTube's player loads),
    /// and puts the remembered language on when `apply`.
    func readCaptions(apply: Bool = false, attempt: Int = 0) {
        let id = videoID
        web.evaluateJavaScript("window.__drift ? __drift.captions() : ''") { [weak self] result, _ in
            Task { @MainActor in
                guard let self, self.videoID == id else { return }
                let info = (result as? String).flatMap { $0.data(using: .utf8) }.flatMap { try? JSONDecoder().decode(YTCaptions.self, from: $0) }
                if let info, !info.tracks.isEmpty {
                    self.captions = info
                    let want = AppSettings.shared.ytCaptions
                    if apply, !want.isEmpty, info.tracks.contains(where: { $0.code == want }) {
                        self.setCaptions(info.tracks.first { $0.code == want && $0.kind != "asr" } ?? info.tracks.first { $0.code == want },
                                         translate: AppSettings.shared.ytCaptionsTranslate, remember: false)
                    }
                } else if attempt < 4 {
                    self.captions = info ?? YTCaptions(tracks: [], current: "", translated: "", translations: [])
                    try? await Task.sleep(for: .seconds(1.5))
                    self.readCaptions(apply: apply, attempt: attempt + 1)
                }
            }
        }
    }

    /// Captions on in a language (nil: off), translated when `translate` names a language. Remembered for the
    /// next videos when picked from the menu.
    func setCaptions(_ track: YTCaptions.Track?, translate: String = "", remember: Bool = true) {
        func js(_ s: String) -> String { "'" + s.replacingOccurrences(of: "\\", with: "").replacingOccurrences(of: "'", with: "") + "'" }
        run("__drift.setCaptions(\(js(track?.code ?? "")), \(js(track?.kind ?? "")), \(js(translate)))")
        if remember {
            AppSettings.shared.ytCaptions = track?.code ?? ""
            AppSettings.shared.ytCaptionsTranslate = track == nil ? "" : translate
        }
        captions?.current = track?.code ?? ""
        captions?.translated = track == nil ? "" : translate
    }

    private func readQualities() {
        web.evaluateJavaScript("window.__drift ? __drift.qualities() : []") { [weak self] result, _ in
            let labels = result as? [String] ?? []
            Task { @MainActor in
                guard let self else { return }
                self.heights = labels.compactMap(Self.height(of:)).sorted()
            }
        }
    }

    /// YouTube's names for the qualities.
    static func label(_ h: Int) -> String {
        switch h {
        case 2160...: "hd2160"
        case 1440...: "hd1440"
        case 1080...: "hd1080"
        case 720...: "hd720"
        case 480...: "large"
        case 360...: "medium"
        case 240...: "small"
        default: "tiny"
        }
    }

    static func height(of label: String) -> Int? {
        ["hd2160": 2160, "hd1440": 1440, "hd1080": 1080, "hd720": 720, "large": 480, "medium": 360, "small": 240, "tiny": 144][label]
    }

    // MARK: Ad servers

    private static func blockAds(in content: WKUserContentController) {
        let filters = [
            "^https?://[^/]*doubleclick[.]net/",
            "^https?://[^/]*googlesyndication[.]com/",
            "^https?://[^/]*googleadservices[.]com/",
            "^https?://[^/]*google-analytics[.]com/",
            "^https?://[^/]*youtube[.]com/pagead/",
            "^https?://[^/]*youtube[.]com/api/stats/ads",
            "^https?://[^/]*youtube[.]com/ptracking",
            "^https?://[^/]*youtube[.]com/get_midroll_",
            "^https?://[^/]*youtube[.]com/pcs/activeview",
        ]
        let rules = filters.map { #"{"trigger":{"url-filter":"\#($0)"},"action":{"type":"block"}}"# }
        let list = "[" + rules.joined(separator: ",") + "]"
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "drift-ads", encodedContentRuleList: list) { compiled, _ in
            guard let compiled else { return }
            Task { @MainActor in content.add(compiled) }
        }
    }

    // MARK: The page script

    static let script = #"""
(() => {
  if (window.__drift) return;
  const D = window.__drift = {};
  const post = (m) => {
    try { window.webkit.messageHandlers.drift.postMessage(m) } catch (e) {}
    try { window.DriftAndroid.post(JSON.stringify(m)) } catch (e) {}
  };
  const hash = location.hash || '';
  const startMatch = hash.match(/drift-at=([0-9.]+)/);
  let startAt = startMatch ? parseFloat(startMatch[1]) : 0;
  let loadedAt = Date.now();
  // Right after switching videos in the page: the element still has the old one for a moment.
  let oldSrc = null;

  // The quality, picked before YouTube's player starts (switching it while playing makes it start over).
  const preferQuality = (q) => {
    try {
      const now = Date.now();
      localStorage.setItem('yt-player-quality', JSON.stringify({
        data: JSON.stringify({ quality: q, previousQuality: q }), expiration: now + 30 * 86400000, creation: now,
      }));
    } catch (e) {}
  };
  const qualityMatch = hash.match(/drift-q=([0-9]+)/);
  if (qualityMatch) preferQuality(parseInt(qualityMatch[1], 10));
  let want = hash.indexOf('drift-paused') < 0;
  let rate = 1;
  let started = false;
  let adNow = false;

  // Always "on screen", so the video keeps playing while the app is in the background (like ProTube).
  try {
    Object.defineProperty(Document.prototype, 'hidden', { get: () => false, configurable: true });
    Object.defineProperty(Document.prototype, 'visibilityState', { get: () => 'visible', configurable: true });
    Object.defineProperty(Document.prototype, 'webkitHidden', { get: () => false, configurable: true });
    Object.defineProperty(Document.prototype, 'webkitVisibilityState', { get: () => 'visible', configurable: true });
  } catch (e) {}
  for (const type of ['visibilitychange', 'webkitvisibilitychange', 'pagehide', 'freeze']) {
    window.addEventListener(type, (e) => e.stopImmediatePropagation(), true);
    document.addEventListener(type, (e) => e.stopImmediatePropagation(), true);
  }

  // Ads, step 1: taken out of YouTube's answers before its player reads them.
  const AD_KEYS = ['adPlacements', 'adSlots', 'playerAds', 'adBreakHeartbeatParams', 'adBreakParams'];
  const prune = (o, depth) => {
    depth = depth || 0;
    if (!o || typeof o !== 'object' || depth > 4) return o;
    for (const k of AD_KEYS) if (k in o) { try { delete o[k] } catch (e) {} }
    if (o.playerResponse) prune(o.playerResponse, depth + 1);
    if (Array.isArray(o)) for (const x of o) prune(x, depth + 1);
    return o;
  };
  const parse = JSON.parse;
  JSON.parse = function () { return prune(parse.apply(this, arguments)) };
  const json = Response.prototype.json;
  Response.prototype.json = function () { return json.call(this).then((o) => prune(o)) };
  let initial;
  try {
    Object.defineProperty(window, 'ytInitialPlayerResponse', {
      configurable: true, get: () => initial, set: (v) => { initial = prune(v) },
    });
  } catch (e) {}

  // Only the video, filling the page (Drift draws its own controls over it).
  const css = `
    html, body { background: #000 !important; overflow: hidden !important; }
    body * { visibility: hidden !important; }
    #player-container-id, #player-container-id *, #player, #player *, .html5-video-player, .html5-video-player * { visibility: visible !important; }
    #player-container-id, #player { position: fixed !important; inset: 0 !important; width: 100vw !important; height: 100vh !important; max-height: none !important; margin: 0 !important; padding: 0 !important; z-index: 2147483647 !important; background: #000 !important; transform: none !important; }
    .html5-video-player, .html5-video-container { position: absolute !important; inset: 0 !important; width: 100% !important; height: 100% !important; }
    video { position: absolute !important; left: 0 !important; top: 0 !important; width: 100% !important; height: 100% !important; object-fit: contain !important; }
    .ytp-chrome-top, .ytp-chrome-bottom, .player-controls-content, .player-controls-background, .player-controls-top, .player-controls-middle, .player-controls-bottom, .ytp-unmute, .ytp-ce-element, .ytp-cards-teaser, .ytp-pause-overlay, .ytp-spinner, .ytp-gradient-top, .ytp-gradient-bottom, .ytm-autonav-bar, .ytp-paid-content-overlay, .ytp-endscreen-content, .videowall-endscreen, .ytp-ad-module, .ytp-suggested-action, .ytp-watermark, ytm-custom-control, .player-overlays { display: none !important; }
    html:not(.drift-cc) .ytp-caption-window-container { display: none !important; }
  `;
  const addStyle = () => {
    const root = document.head || document.documentElement;
    if (!root || document.getElementById('drift-style')) return;
    const s = document.createElement('style');
    s.id = 'drift-style';
    s.textContent = css;
    root.appendChild(s);
  };
  addStyle();
  document.addEventListener('DOMContentLoaded', addStyle);

  const video = () => document.querySelector('#player-container-id video, .html5-video-player video, video');
  const api = () => document.getElementById('movie_player') || document.querySelector('.html5-video-player');
  const id = () => {
    try { const p = api(); const d = p && p.getVideoData && p.getVideoData(); if (d && d.video_id) return d.video_id } catch (e) {}
    try { return new URL(location.href).searchParams.get('v') || '' } catch (e) { return '' }
  };

  // Commands from Drift.
  // Another video in this same page (no new page to load: the switch is almost instant). false: not possible.
  D.load = (vid, start, autoplay, q) => {
    const p = api();
    if (!p || !p.loadVideoById || !p.cueVideoById) return false;
    try {
      if (q) {
        preferQuality(q);
        const names = { 144: 'tiny', 240: 'small', 360: 'medium', 480: 'large', 720: 'hd720', 1080: 'hd1080', 1440: 'hd1440', 2160: 'hd2160' };
        const name = names[q];
        if (name && p.setPlaybackQualityRange) p.setPlaybackQualityRange(name, name);
      }
      want = autoplay;
      startAt = start;
      started = start <= 1;
      loadedAt = Date.now();
      const v = video();
      oldSrc = v ? v.currentSrc : null;
      if (autoplay) p.loadVideoById({ videoId: vid, startSeconds: start });
      else p.cueVideoById({ videoId: vid, startSeconds: start });
      return true;
    } catch (e) { return false }
  };
  // Picture in picture: the pause and play buttons on the floating video count (the loop below would
  // otherwise start it again), and Drift hears when it goes in or out.
  // Only Drift's button starts it: YouTube's page (or WebKit) going into picture in picture by itself is
  // turned back at once.
  let pipWanted = false;
  const VP = HTMLVideoElement.prototype;
  const setMode = VP.webkitSetPresentationMode;
  try {
    if (setMode) VP.webkitSetPresentationMode = function (m) { if (m === 'picture-in-picture' && !pipWanted) return; return setMode.call(this, m) };
    if (VP.requestPictureInPicture) VP.requestPictureInPicture = function () { return Promise.reject(new Error('Drift starts picture in picture')) };
    Object.defineProperty(VP, 'autoPictureInPicture', { get: () => false, set: () => {}, configurable: true });
  } catch (e) {}
  // Every video is marked "no picture in picture" until Drift's button asks for it, so iOS never switches
  // one over by itself (turning it back afterwards restarted the video).
  const lockPiP = (e) => { const v = e.target; if (v && v.tagName === 'VIDEO' && !pipWanted) { try { v.disablePictureInPicture = true } catch (err) {} } };
  ['loadstart', 'loadedmetadata', 'play', 'playing'].forEach((t) => document.addEventListener(t, lockPiP, true));
  document.addEventListener('webkitpresentationmodechanged', (e) => {
    const v = e.target;
    if (!v || !v.webkitPresentationMode) return;
    if (v.webkitPresentationMode === 'picture-in-picture' && !pipWanted && setMode) { try { setMode.call(v, 'inline') } catch (err) {} }
  }, true);
  // No captions in the floating video: iOS shows the page's caption tracks there, with no way to turn them
  // off (YouTube's own captions button is in the page, not in the floating window).
  const noCaptions = (v) => {
    try { for (const t of Array.from(v.textTracks || [])) if (t.mode !== 'disabled') t.mode = 'disabled' } catch (e) {}
  };
  const watchPiP = (v) => {
    if (!v || v.__driftPiP) return;
    v.__driftPiP = true;
    const inPiP = () => v.webkitPresentationMode === 'picture-in-picture';
    try {
      if (v.textTracks) {
        v.textTracks.addEventListener('addtrack', () => { if (inPiP()) noCaptions(v) });
        v.textTracks.addEventListener('change', () => { if (inPiP()) noCaptions(v) });
      }
    } catch (e) {}
    v.addEventListener('webkitpresentationmodechanged', () => {
      if (!inPiP()) { pipWanted = false; try { v.disablePictureInPicture = true } catch (err) {} }
      post({ k: 'pip', on: inPiP() && pipWanted });
    });
    v.addEventListener('pause', () => { if (inPiP() && !adNow && !v.ended) want = false });
    v.addEventListener('play', () => { if (inPiP()) want = true });
  };
  D.pip = () => {
    const v = video();
    if (!v) return 'no video';
    watchPiP(v);
    try {
      v.disablePictureInPicture = false;
      v.removeAttribute('disablepictureinpicture');
      if (setMode && v.webkitSupportsPresentationMode && v.webkitSupportsPresentationMode('picture-in-picture')) {
        const into = v.webkitPresentationMode !== 'picture-in-picture';
        pipWanted = into;
        if (into) noCaptions(v);
        setMode.call(v, into ? 'picture-in-picture' : 'inline');
        return 'ok';
      }
    } catch (e) { return String(e) }
    return 'unsupported';
  };
  D.play = () => { want = true; const v = video(); if (v) v.play().catch(() => {}) };
  D.pause = () => { want = false; const v = video(); if (v) v.pause() };
  D.seek = (t) => { const v = video(); if (v) v.currentTime = t; started = true };
  D.rate = (r) => { rate = r; const v = video(); if (v && !adNow) v.playbackRate = r };
  D.quality = (q) => {
    try {
      const p = api();
      if (p && p.setPlaybackQualityRange) p.setPlaybackQualityRange(q, q);
      if (p && p.setPlaybackQuality) p.setPlaybackQuality(q);
    } catch (e) {}
  };
  // Sound: Drift's equaliser and its silence meter, done with the browser's own audio processing. The sound
  // only goes through it once that's running (so it can never leave the song silent), and not at all when
  // Drift asks for no processing (#drift-nofx, after it went quiet once).
  const BANDS = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000];
  const noFx = hash.indexOf('drift-nofx') >= 0;
  let fxWanted = false, fxGains = null, fxOn = false;
  let ctx = null, src = null, pre = null, filters = [], meter = null, graphVideo = null, buf = null;
  let loudest = -1, zeroSince = 0, heard = false;
  const applyFx = () => {
    if (!pre) return;
    const g = fxOn && fxGains ? fxGains : BANDS.map(() => 0);
    filters.forEach((f, i) => { f.gain.value = g[i] || 0 });
    const top = Math.max(0, ...g);
    pre.gain.value = Math.pow(10, (-top * 0.8) / 20);
  };
  const graph = () => {
    if (noFx || !fxWanted) return;
    const v = video();
    if (!v) return;
    if (graphVideo === v) {
      if (ctx.state !== 'running') ctx.resume().catch(() => {});
      return;
    }
    if (graphVideo) return;
    try {
      if (!ctx) ctx = new (window.AudioContext || window.webkitAudioContext)();
      if (ctx.state !== 'running') { ctx.resume().catch(() => {}); return }
      src = ctx.createMediaElementSource(v);
      graphVideo = v;
      pre = ctx.createGain();
      filters = BANDS.map((f, i) => {
        const b = ctx.createBiquadFilter();
        b.type = i === 0 ? 'lowshelf' : i === BANDS.length - 1 ? 'highshelf' : 'peaking';
        b.frequency.value = f;
        b.Q.value = 1.41;
        b.gain.value = 0;
        return b;
      });
      meter = ctx.createAnalyser();
      meter.fftSize = 2048;
      buf = new Float32Array(meter.fftSize);
      let node = src;
      node.connect(pre); node = pre;
      for (const f of filters) { node.connect(f); node = f }
      node.connect(meter);
      meter.connect(ctx.destination);
      applyFx();
    } catch (e) { fxWanted = false }
  };
  D.fx = (wanted, on, gains) => { fxWanted = wanted; fxOn = on; fxGains = gains; graph(); applyFx() };
  // The loudest moment since the last report (-1: not measured).
  const measure = () => {
    if (!meter || !ctx || ctx.state !== 'running') return;
    meter.getFloatTimeDomainData(buf);
    let peak = 0;
    for (let i = 0; i < buf.length; i++) { const a = Math.abs(buf[i]); if (a > peak) peak = a }
    if (peak > loudest) loudest = peak;
    return peak;
  };

  // Captions: YouTube's player's own (its tracks, a translation of one, or none).
  D.captions = () => {
    try {
      const p = api();
      if (!p || !p.getOption) return '';
      try { p.loadModule('captions') } catch (e) {}
      const list = p.getOption('captions', 'tracklist') || [];
      const cur = p.getOption('captions', 'track') || {};
      const tl = p.getOption('captions', 'translationLanguages') || [];
      return JSON.stringify({
        tracks: list.map((t) => ({ code: t.languageCode || '', name: t.displayName || t.languageName || t.languageCode || '', kind: t.kind || '' })),
        current: document.documentElement.classList.contains('drift-cc') ? (cur.languageCode || '') : '',
        translated: (cur.translationLanguage && cur.translationLanguage.languageCode) || '',
        translations: tl.map((t) => ({ code: t.languageCode || '', name: t.languageName || t.languageCode || '' })),
      });
    } catch (e) { return '' }
  };
  D.setCaptions = (code, kind, translate) => {
    try {
      const p = api();
      if (!p || !p.setOption) return false;
      if (!code) {
        document.documentElement.classList.remove('drift-cc');
        try { p.setOption('captions', 'track', {}) } catch (e) {}
        return true;
      }
      try { p.loadModule('captions') } catch (e) {}
      const list = p.getOption('captions', 'tracklist') || [];
      const t = list.find((x) => x.languageCode === code && (x.kind || '') === (kind || '')) || list.find((x) => x.languageCode === code);
      if (!t) return false;
      const track = Object.assign({}, t);
      if (translate) track.translationLanguage = { languageCode: translate };
      p.setOption('captions', 'track', track);
      document.documentElement.classList.add('drift-cc');
      return true;
    } catch (e) { return false }
  };
  D.qualities = () => { try { const p = api(); return (p && p.getAvailableQualityLevels && p.getAvailableQualityLevels()) || [] } catch (e) { return [] } };

  // Ads, step 2: any that still play are skipped (sped through, muted, skip button pressed).
  const isAd = () => {
    const p = api();
    return !!((p && (p.classList.contains('ad-showing') || p.classList.contains('ad-interrupting'))) ||
      document.querySelector('.ytp-ad-player-overlay, .ytp-ad-player-overlay-layout'));
  };
  const skipButtons = '.ytp-ad-skip-button, .ytp-ad-skip-button-modern, .ytp-skip-ad-button, .ytp-ad-skip-button-slot button, .ytp-ad-overlay-close-button';

  let lastT = -1;
  // YouTube's page now rewrites its own address a moment after the video starts (adding its own parameters)
  // and reloads its player, which started the video over. So the video waits, paused and silent, until the
  // page has settled: that rewrite has happened, or 2 s went by after the video loaded without one.
  const pageAt = location.pathname + location.search;
  let firstLoad = 0;
  let settled = false;
  document.addEventListener('loadstart', (e) => { if (e.target && e.target.tagName === 'VIDEO' && !firstLoad) firstLoad = Date.now() }, true);
  const isSettled = () => {
    if (settled) return true;
    if (location.pathname + location.search !== pageAt) settled = true;
    else if (firstLoad && Date.now() - firstLoad > 2000) settled = true;
    if (settled) post({ k: 'log', m: 'page settled' + (location.pathname + location.search !== pageAt ? ' (address rewritten)' : '') });
    return settled;
  };
  const tick = () => {
    addStyle();
    const v = video();
    const ad = isAd();
    graph();
    const peak = measure();
    // Playing, moving on, and yet nothing at all comes out of the processing: it isn't getting the sound.
    // (Only before anything was heard: songs can have real silence in them.)
    if (peak > 0) heard = true;
    if (v && graphVideo && !heard && !ad && !v.paused && v.currentTime !== lastT && peak === 0) {
      if (!zeroSince) zeroSince = Date.now();
      else if (Date.now() - zeroSince > 4000) { zeroSince = 0; heard = true; post({ k: 'fxdead', v: id(), t: v.currentTime }) }
    }
    if (v) lastT = v.currentTime;
    if (ad) {
      document.querySelectorAll(skipButtons).forEach((b) => { try { b.click() } catch (e) {} });
      if (v) {
        v.muted = true;
        v.playbackRate = 16;
        if (isFinite(v.duration) && v.duration > 0) v.currentTime = v.duration;
        if (v.paused) v.play().catch(() => {});
      }
    } else if (adNow && v) {
      v.muted = false;
      v.playbackRate = rate;
    }
    adNow = ad;
    if (!v) { post({ k: 'state', v: id(), t: 0, d: 0, playing: false, buffering: true, ended: false, ad: ad, error: '' }); return }
    if (!ad && !isSettled()) {
      // Waiting for the page to settle (above): loading, not playing yet.
      if (!v.paused) v.pause();
      v.muted = true;
      post({ k: 'state', v: id(), t: -1, d: 0, playing: false, buffering: true, ended: false, ad: false, error: '', level: -1, fx: false });
      return;
    }
    if (!ad) {
      if (v.muted) v.muted = false;
      if (v.playbackRate !== rate) v.playbackRate = rate;
      if (!started && oldSrc === null && v.readyState >= 1) {
        if (startAt > 1 && v.currentTime < startAt - 2) v.currentTime = startAt;
        started = true;
      }
      // Wanted playing: keep it playing (also when the system paused it in the background).
      if (want && v.paused && !v.ended) v.play().catch(() => {});
      if (!want && !v.paused) v.pause();
    }
    // A real error message on show. YouTube keeps an empty, hidden error box in its page: that isn't one (it
    // used to read as "error", and Drift switched to its own player a second in: the video started over).
    const err = Array.from(document.querySelectorAll('.ytp-error, ytm-player-error-message-renderer'))
      .find((e) => e.offsetParent !== null && (e.innerText || '').trim().length > 0);
    if (oldSrc !== null && (v.currentSrc !== oldSrc || Date.now() - loadedAt > 3000)) oldSrc = null;
    if (oldSrc !== null) {
      post({ k: 'state', v: id(), t: -1, d: 0, playing: false, buffering: true, ended: false, ad: ad, error: '', level: -1, fx: false });
      return;
    }
    post({
      k: 'state', v: id(),
      t: ad ? -1 : v.currentTime,
      d: ad ? 0 : (isFinite(v.duration) ? v.duration : 0),
      playing: !v.paused && !ad,
      buffering: ad || (!v.paused && v.readyState < 3),
      ended: !ad && v.ended && Date.now() - loadedAt > 1500,
      ad: ad,
      error: err && !(v.currentTime > 1) ? err.innerText.trim().slice(0, 200) : '',
      level: loudest,
      fx: !!graphVideo && !!ctx && ctx.state === 'running',
    });
    loudest = -1;
  };
  setInterval(tick, 250);
  // If YouTube's page reloads its player partway through (it rewrites the page's address now and then), the
  // video goes back to where it was instead of starting over.
  let lastGood = 0;
  let resumeAt = 0;
  setInterval(() => { const v = video(); if (v && !isAd() && !v.paused && v.currentTime > 0) lastGood = v.currentTime }, 500);
  document.addEventListener('emptied', (e) => { if (e.target && e.target.tagName === 'VIDEO' && lastGood > 3) resumeAt = lastGood }, true);
  document.addEventListener('loadedmetadata', (e) => {
    const v = e.target;
    if (!v || v.tagName !== 'VIDEO' || resumeAt <= 0 || isAd()) return;
    try { v.currentTime = resumeAt } catch (err) {}
    resumeAt = 0;
  }, true);
  // For Drift's Playback log: the video element starting over, changing source, or failing; the page moving.
  const plog = (m) => post({ k: 'log', m: m });
  plog('script in ' + location.pathname + location.search.slice(0, 20));
  let lastSrc = '';
  ['loadstart', 'emptied', 'abort', 'error', 'stalled'].forEach((t) => document.addEventListener(t, (e) => {
    const v = e.target;
    if (!v || v.tagName !== 'VIDEO') return;
    const src = (v.currentSrc || '').slice(0, 40);
    plog(t + ' at ' + (v.currentTime || 0).toFixed(1) + 's' + (src !== lastSrc ? ' src=' + src : '') + (isAd() ? ' (ad)' : '') + (t === 'error' && v.error ? ' code ' + v.error.code : ''));
    lastSrc = src;
  }, true));
  let lastHref = location.href;
  setInterval(() => { if (location.href !== lastHref) { plog('page moved to ' + location.href.slice(0, 80)); lastHref = location.href } }, 500);
  // The lock screen's and the floating video's play, pause, next and previous go to Drift. iOS sends them to
  // the page; YouTube's page answered them itself, and Drift's "keep it playing" then started it again.
  // (Put back every 2 s: YouTube's page sets its own.)
  const remote = (a) => post({ k: 'remote', a: a });
  const setRemote = () => {
    const ms = navigator.mediaSession;
    if (!ms || !ms.setActionHandler) return;
    try {
      ms.setActionHandler('play', () => { want = true; const v = video(); if (v) v.play().catch(() => {}); remote('play') });
      ms.setActionHandler('pause', () => { want = false; const v = video(); if (v) v.pause(); remote('pause') });
      ms.setActionHandler('nexttrack', () => remote('next'));
      ms.setActionHandler('previoustrack', () => remote('previous'));
    } catch (e) {}
  };
  setRemote();
  setInterval(setRemote, 2000);
  // Pausing from the floating video counts for every video (not only one put there by Drift's button).
  setInterval(() => { const v = video(); if (v) watchPiP(v) }, 1000);
  document.addEventListener('ended', (e) => { if (e.target && e.target.tagName === 'VIDEO' && !isAd()) { want = false; tick() } }, true);
  document.addEventListener('playing', () => tick(), true);
  document.addEventListener('pause', () => tick(), true);
})();
"""#

    private final class Bridge: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        weak var owner: YTWebPlayer?

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any] else { return }
            MainActor.assumeIsolated { owner?.received(body) }
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            let u = webView.url?.absoluteString ?? ""
            MainActor.assumeIsolated { PlaybackLog.add("nav: start \(u.prefix(90))") }
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            let u = webView.url?.absoluteString ?? ""
            MainActor.assumeIsolated { PlaybackLog.add("nav: commit \(u.prefix(90))") }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            MainActor.assumeIsolated { PlaybackLog.add("nav: finished") }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            let e0 = error as NSError
            MainActor.assumeIsolated { PlaybackLog.add("nav: failed \(e0.domain) \(e0.code) \(e0.localizedDescription)") }
            // A page load cut short by the next one (or by the page itself) isn't the video failing.
            let e = error as NSError
            guard e.code != NSURLErrorCancelled, !(e.domain == "WebKitErrorDomain" && e.code == 102) else { return }
            MainActor.assumeIsolated {
                guard let owner, owner.duration == 0 else { return }
                owner.reportError(error.localizedDescription)
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            let e0 = error as NSError
            MainActor.assumeIsolated { PlaybackLog.add("nav: failed early \(e0.domain) \(e0.code) \(e0.localizedDescription)") }
            let e = error as NSError
            guard e.code != NSURLErrorCancelled, !(e.domain == "WebKitErrorDomain" && e.code == 102) else { return }
            MainActor.assumeIsolated { owner?.reportError(error.localizedDescription) }
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            MainActor.assumeIsolated { PlaybackLog.add("web: the page's process ended") }
            MainActor.assumeIsolated { owner?.reportError("The video stopped") }
        }
    }
}

/// What happened while videos loaded and played (the gear's Playback log), to find out why one misbehaves.
@Observable @MainActor
final class PlaybackLog {
    static let shared = PlaybackLog()
    private(set) var lines: [String] = []
    private let start = Date()
    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    static func add(_ s: String) {
        shared.lines.append("\(clock.string(from: Date()))  \(s)")
        if shared.lines.count > 300 { shared.lines.removeFirst(shared.lines.count - 300) }
    }

    var text: String { lines.joined(separator: "\n") }
}

/// A video's captions, as YouTube's player offers them.
struct YTCaptions: Codable, Equatable {
    struct Track: Codable, Equatable, Hashable {
        let code: String
        let name: String
        /// "asr": made automatically by YouTube.
        let kind: String
    }
    struct Language: Codable, Equatable, Hashable {
        let code: String
        let name: String
    }
    var tracks: [Track]
    var current: String
    var translated: String
    var translations: [Language]
}

/// The player's web view, with no safe area of its own: otherwise, as the floating video moved near the top
/// or bottom of the screen, the page shifted the video inside its box (and lagged behind while dragging).
final class YTPlayerWebView: WKWebView {
    override var safeAreaInsets: UIEdgeInsets { .zero }
}

/// Where the video is shown: the watch page, the floating video or full screen take it in turns (the last
/// one shown has it); with none on screen it waits, playing, in a tiny view behind the app.
final class YTWebHost: UIView {
    private static var hosts: [Weak] = []
    private static weak var parking: UIView?
    private struct Weak { weak var view: YTWebHost? }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        clipsToBounds = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        MainActor.assumeIsolated {
            if window != nil { Self.show(self) } else { Self.hide(self) }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        MainActor.assumeIsolated {
            let web = YTWebPlayer.shared.web
            if web.superview === self { web.frame = bounds }
        }
    }

    @MainActor private static func show(_ host: YTWebHost) {
        hosts.removeAll { $0.view == nil || $0.view === host }
        hosts.append(Weak(view: host))
        move(to: host)
    }

    @MainActor private static func hide(_ host: YTWebHost) {
        hosts.removeAll { $0.view == nil || $0.view === host }
        guard YTWebPlayer.shared.web.superview === host else { return }
        if let next = hosts.last(where: { $0.view?.window != nil })?.view { move(to: next) } else { park() }
    }

    @MainActor private static func move(to host: UIView) {
        let web = YTWebPlayer.shared.web
        guard web.superview !== host else { return }
        web.removeFromSuperview()
        web.frame = host.bounds
        web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.addSubview(web)
    }

    /// Out of sight but still in the window (so it keeps playing).
    @MainActor static func park() {
        let web = YTWebPlayer.shared.web
        if parking == nil || parking?.window == nil {
            guard let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return }
            let v = UIView(frame: CGRect(x: 0, y: 0, width: 160, height: 90))
            v.isUserInteractionEnabled = false
            v.alpha = 0.01
            window.insertSubview(v, at: 0)
            parking = v
        }
        guard let parking, web.superview !== parking else { return }
        web.removeFromSuperview()
        web.frame = parking.bounds
        parking.addSubview(web)
    }

    @MainActor static func ensureParked() {
        if YTWebPlayer.shared.web.superview == nil { park() }
    }
}

/// The video, for SwiftUI.
struct YTWebVideo: UIViewRepresentable {
    func makeUIView(context: Context) -> YTWebHost { YTWebHost(frame: .zero) }
    func updateUIView(_ uiView: YTWebHost, context: Context) {}
}
