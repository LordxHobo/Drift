import AVFoundation
import Observation
import SwiftUI
import UIKit

/// The picture for podcast episodes (optional). The sound always comes from the normal player;
/// this silent video just follows it, so speed, skipping, the lock screen and CarPlay keep working.
/// It only loads while a video view is on screen, so it uses no data otherwise.
@Observable @MainActor
final class EpisodeVideo {
    static let shared = EpisodeVideo()

    /// Has a picture to show.
    private(set) var ready = false
    /// YouTube gave no video for this episode (or it didn't load).
    private(set) var unavailable = false
    /// The height playing now, and the ones the episode comes in.
    private(set) var height: Int?
    private(set) var heights: [Int] = []

    @ObservationIgnored let av = AVPlayer()
    @ObservationIgnored private var loader: StreamLoader?
    @ObservationIgnored private var key = ""
    @ObservationIgnored private var viewers = 0
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var statusObserver: NSKeyValueObservation?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var seeking = false
    /// The views showing a video, so they can let go of it in the background (iOS stops a player that's
    /// still on a view there, and the sound should go on).
    @ObservationIgnored private let layers = NSHashTable<AVPlayerLayer>.weakObjects()
    @ObservationIgnored private var inBackground = false

    private init() {
        av.isMuted = true
        av.allowsExternalPlayback = false
        _ = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                // Floating in picture in picture: it goes on.
                if VideoPiP.shared.active { return }
                self?.inBackground = true
                self?.refreshLayers()
                self?.stop()
            }
        }
        _ = NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.inBackground = false
                self?.update()
            }
        }
    }

    /// The highest height to use: the setting, or 360p with Data saver on.
    private var maxHeight: Int { Player.pictureHeight }

    /// The player the views show: the music player itself when its stream has the picture, else the silent copy.
    var shownPlayer: AVPlayer? {
        if inBackground { return nil }
        return Player.shared.picturePlayer ?? av
    }

    func register(_ layer: AVPlayerLayer) {
        layers.add(layer)
        layer.player = shownPlayer
    }

    /// A layer showing the video on screen now (for picture in picture).
    var visibleLayer: AVPlayerLayer? {
        layers.allObjects.first { $0.player != nil && ($0.delegate as? UIView)?.window != nil }
    }

    private func refreshLayers() {
        let p = shownPlayer
        for l in layers.allObjects where l.player !== p { l.player = p }
    }

    /// A video view appeared or went away.
    func attach() {
        viewers += 1
        lingering?.cancel()
        update()
    }

    func detach() {
        viewers = max(0, viewers - 1)
        guard viewers == 0 else { return }
        // Moving between views (the watch page and the floating video): keep it going for a moment,
        // so the next view shows it at once instead of loading it again.
        lingering?.cancel()
        lingering = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, !Task.isCancelled, self.viewers == 0 else { return }
            self.stop()
        }
    }

    @ObservationIgnored private var lingering: Task<Void, Never>?

    /// Loads the right video (or none) for what's playing and the settings.
    func update() {
        refreshLayers()
        // YouTube's own player shows it (YTWebVideo): nothing to load here.
        if Player.shared.webActive {
            stop()
            return
        }
        // The player's own stream has the picture (the YouTube viewer): nothing more to load.
        if Player.shared.showsPicture {
            stop()
            let hs = Player.shared.pictureHeights
            heights = hs
            height = hs.last(where: { $0 <= maxHeight }) ?? hs.first
            unavailable = false
            ready = true
            return
        }
        // Episodes: when video is on. Videos from the YouTube viewer: always.
        guard viewers > 0, let t = Player.shared.current, AppSettings.shared.podcastVideo || t.watch == true,
              t.isEpisode, !t.isFeedEpisode,
              UIApplication.shared.applicationState != .background else {
            stop()
            return
        }
        let max = maxHeight
        let k = "\(t.id)#\(max)"
        guard k != key else { return }
        // Keep the old picture on screen while a new quality loads for the same episode.
        let sameEpisode = key.hasPrefix(t.id + "#")
        key = k
        if !sameEpisode { ready = false }
        unavailable = false
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            let found = await StreamResolver.shared.video(t.id, maxHeight: max)
            guard let self, !Task.isCancelled, self.key == k else { return }
            guard let found else {
                self.unavailable = true
                self.ready = false
                return
            }
            self.height = found.height
            self.heights = found.heights
            // A file: through the loader. The iPhone app's stream: as it is, no sharper than asked.
            let loader = found.hls ? nil : StreamLoader(url: found.url)
            let item = loader.map { AVPlayerItem(asset: $0.asset) } ?? AVPlayerItem(url: found.url)
            if found.hls { item.preferredMaximumResolution = CGSize(width: max * 16 / 9, height: max) }
            item.preferredForwardBufferDuration = 10
            self.statusObserver = item.observe(\.status) { [weak self] item, _ in
                let status = item.status
                Task { @MainActor in
                    guard let self, self.key == k else { return }
                    if status == .readyToPlay {
                        self.ready = true
                        self.sync(force: true)
                    } else if status == .failed {
                        self.unavailable = true
                        self.ready = false
                    }
                }
            }
            self.loader = loader
            self.av.replaceCurrentItem(with: item)
            self.startTimer()
        }
    }

    func stop() {
        loadTask?.cancel()
        key = ""
        ready = false
        timer?.invalidate()
        timer = nil
        statusObserver = nil
        av.replaceCurrentItem(with: nil)
        loader = nil
    }

    /// Pick a quality (the highest choice means "always the sharpest").
    func choose(_ h: Int) {
        AppSettings.shared.videoQuality = h == heights.last ? 4320 : h
        Player.shared.pictureQualityChanged()
        if Player.shared.showsPicture { height = h }
        update()
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sync() }
        }
    }

    /// Keeps the picture in step with the sound.
    private func sync(force: Bool = false) {
        guard ready, !Player.shared.showsPicture, Player.shared.current?.isEpisode == true else { return }
        let clock = Player.shared.audioClock
        let videoTime = av.currentTime().seconds
        if !seeking, force || !videoTime.isFinite || abs(videoTime - clock.time) > 0.35 {
            seeking = true
            av.seek(to: CMTime(seconds: clock.time, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                Task { @MainActor in self?.seeking = false }
            }
        }
        if clock.rate == 0 {
            if av.rate != 0 { av.pause() }
        } else if av.rate != clock.rate {
            av.rate = clock.rate
        }
    }
}

/// Shows the episode video (an AVPlayerLayer); several can share the one player.
struct EpisodeVideoLayer: UIViewRepresentable {
    final class LayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> LayerView {
        let v = LayerView()
        EpisodeVideo.shared.register(v.playerLayer)
        v.playerLayer.videoGravity = .resizeAspect
        v.backgroundColor = .black
        return v
    }

    func updateUIView(_ uiView: LayerView, context: Context) {}
}

/// The video in the player, with the poster and a spinner until it's ready, plus quality and full screen.
struct EpisodeVideoView: View {
    let track: Track
    var width: CGFloat
    var fullScreen = false
    var onFullScreen: (() -> Void)?
    /// Its own quality and full-screen buttons (off when the YouTube viewer's controls draw them).
    var buttons = true
    private var video: EpisodeVideo { .shared }
    private var web: YTWebPlayer { .shared }
    /// Played by YouTube's own player (the YouTube viewer).
    private var onWeb: Bool { Player.shared.webActive && Player.shared.current?.id == track.id }
    private var ready: Bool { onWeb ? web.ready && !web.ad : video.ready }

    var body: some View {
        ZStack {
            Color.black
            if onWeb {
                YTWebVideo()
            } else if fullScreen || video.ready {
                EpisodeVideoLayer()
            }
            if onWeb && web.ad {
                EpisodeArtwork(url: track.artworkURL ?? track.artwork(size: 800), width: width, corner: 0)
                    .opacity(0.55)
                Label("Skipping ad", systemImage: "forward.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.black.opacity(0.6), in: Capsule())
            } else if !ready {
                EpisodeArtwork(url: track.artworkURL ?? track.artwork(size: 800), width: width, corner: 0)
                    .opacity(0.55)
                if video.unavailable && !onWeb {
                    Text("No video for this episode")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.black.opacity(0.6), in: Capsule())
                } else {
                    ProgressView().tint(.white)
                }
            }
        }
        .frame(width: width, height: width * 9 / 16)
        .clipShape(RoundedRectangle(cornerRadius: fullScreen ? 0 : 8, style: .continuous))
        .overlay(alignment: .topTrailing) {
            if buttons {
            HStack(spacing: 6) {
                VideoQualityMenu(track: track)
                if let onFullScreen {
                    Button(action: onFullScreen) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 13, weight: .bold))
                            .frame(width: 32, height: 32)
                            .background(.black.opacity(0.55), in: Circle())
                    }
                    .accessibilityLabel("Full screen")
                }
            }
            .foregroundStyle(.white)
            .padding(8)
            }
        }
        .onAppear { video.attach() }
        .onDisappear { video.detach() }
        .onChange(of: track.id) { _, _ in video.update() }
    }

    static func label(_ h: Int) -> String {
        h >= 2160 ? "4K" : "\(h)p"
    }
}

/// The quality menu for a video (Drift's own picture, or YouTube's player's qualities).
struct VideoQualityMenu: View {
    let track: Track
    private var video: EpisodeVideo { .shared }
    private var web: YTWebPlayer { .shared }
    private var onWeb: Bool { Player.shared.webActive && Player.shared.current?.id == track.id }

    var body: some View {
        if onWeb { webQualityMenu } else { qualityMenu }
    }

    private var qualityMenu: some View {
        Menu {
            Section("Quality") {
                ForEach(video.heights.reversed(), id: \.self) { h in
                    Button {
                        video.choose(h)
                    } label: {
                        if h == video.height {
                            Label(EpisodeVideoView.label(h), systemImage: "checkmark")
                        } else {
                            Text(EpisodeVideoView.label(h))
                        }
                    }
                }
            }
            if AppSettings.shared.dataSaver {
                Text("Data saver keeps video at 360p")
            }
        } label: {
            HStack(spacing: 3) {
                Text(video.height.map(EpisodeVideoView.label) ?? "Video")
                    .font(.system(size: 12, weight: .bold))
                if let h = video.height, h >= 720 {
                    Text("HD")
                        .font(.system(size: 8, weight: .heavy))
                        .padding(.horizontal, 3)
                        .padding(.vertical, 1)
                        .background(.white, in: RoundedRectangle(cornerRadius: 2))
                        .foregroundStyle(.black)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(.black.opacity(0.55), in: Capsule())
        }
        .accessibilityLabel("Video quality \(video.height.map(EpisodeVideoView.label) ?? "")")
    }

    /// YouTube's player: the qualities it offers (Auto picks for the connection).
    private var webQualityMenu: some View {
        let offered = web.heights.isEmpty ? [1080, 720, 480, 360] : web.heights
        return Menu {
            Section("Quality") {
                ForEach(offered.reversed(), id: \.self) { h in
                    Button {
                        web.choose(h)
                    } label: {
                        if h == web.height { Label(EpisodeVideoView.label(h), systemImage: "checkmark") } else { Text(EpisodeVideoView.label(h)) }
                    }
                }
            }
        } label: {
            Text(web.height.map(EpisodeVideoView.label) ?? "Auto")
                .font(.system(size: 12, weight: .bold))
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background(.black.opacity(0.55), in: Capsule())
        }
        .accessibilityLabel("Video quality")
    }
}

/// Full screen: the video turned sideways to fill the phone, with play/pause, quality and close.
struct EpisodeVideoFullScreen: View {
    let track: Track
    @Environment(\.dismiss) private var dismiss
    @State private var controls = true
    private var player: Player { .shared }

    var body: some View {
        GeometryReader { geo in
            // Sideways: the long side of the screen becomes the video's width.
            let long = max(geo.size.width, geo.size.height)
            let short = min(geo.size.width, geo.size.height)
            let width = min(long, short * 16 / 9)
            ZStack {
                Color.black.ignoresSafeArea()
                EpisodeVideoView(track: track, width: width, fullScreen: true)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .onTapGesture { withAnimation(.easeOut(duration: 0.2)) { controls.toggle() } }
                if controls {
                    VStack {
                        HStack {
                            Button { Orientation.leaveFullScreen(); dismiss() } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 16, weight: .bold))
                                    .frame(width: 44, height: 44)
                                    .background(.black.opacity(0.55), in: Circle())
                            }
                            .accessibilityLabel("Close full screen")
                            Spacer()
                        }
                        Spacer()
                        Button { player.togglePlay() } label: {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 26))
                                .frame(width: 64, height: 64)
                                .background(.black.opacity(0.55), in: Circle())
                        }
                        .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
                        Spacer()
                    }
                    .foregroundStyle(.white)
                    .padding(20)
                }
            }
        }
        .ignoresSafeArea()
        .onAppear { Orientation.enterFullScreen() }
        .onDisappear { Orientation.leaveFullScreen() }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
    }
}
