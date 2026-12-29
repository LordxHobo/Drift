import SwiftUI

enum AppTab: Hashable {
    case home, search, podcasts, library
    // The YouTube viewer
    case ytHome, ytSubs, ytLibrary, ytSearch
}

struct RootView: View {
    @State private var tab: AppTab = .home
    /// Pages opened inside each tab; emptied when the tab is tapped again.
    @State private var homePath = NavigationPath()
    @State private var searchPath = NavigationPath()
    @State private var podcastsPath = NavigationPath()
    @State private var libraryPath = NavigationPath()
    @State private var ytHomePath = NavigationPath()
    @State private var ytSubsPath = NavigationPath()
    @State private var ytLibraryPath = NavigationPath()
    @State private var ytSearchPath = NavigationPath()
    @State private var yt = YTViewer.shared
    @State private var ui = UIState.shared
    /// What's new since the last update (shown once).
    @State private var patchNotes = PatchNotes.unseen()
    @State private var social = SocialStore.shared
    @State private var updates = UpdateChecker.shared
    @Environment(\.scenePhase) private var scenePhase
    private var player: Player { .shared }
    private var settings: AppSettings { .shared }

    var body: some View {
        ZStack {
                NavigationStack(path: $homePath) { HomeView().withRoutes() }
                    .environment(\.stackName, "home")
                    .opacity(tab == .home ? 1 : 0)
                    .allowsHitTesting(tab == .home)
                NavigationStack(path: $searchPath) { SearchView().withRoutes() }
                    .environment(\.stackName, "search")
                    .opacity(tab == .search ? 1 : 0)
                    .allowsHitTesting(tab == .search)
                NavigationStack(path: $podcastsPath) { PodcastsView().withRoutes() }
                    .environment(\.stackName, "podcasts")
                    .opacity(tab == .podcasts ? 1 : 0)
                    .allowsHitTesting(tab == .podcasts)
                NavigationStack(path: $libraryPath) { LibraryView().withRoutes() }
                    .environment(\.stackName, "library")
                    .opacity(tab == .library ? 1 : 0)
                    .allowsHitTesting(tab == .library)
                // The YouTube viewer's tabs (only built once it's been turned on).
                if yt.on || tab == .ytHome || tab == .ytSubs || tab == .ytLibrary || tab == .ytSearch {
                    NavigationStack(path: $ytHomePath) { YTHomeView().withRoutes() }
                    .environment(\.stackName, "ytHome")
                        .opacity(tab == .ytHome ? 1 : 0)
                        .allowsHitTesting(tab == .ytHome)
                    NavigationStack(path: $ytSubsPath) { YTSubscriptionsView().withRoutes() }
                    .environment(\.stackName, "ytSubs")
                        .opacity(tab == .ytSubs ? 1 : 0)
                        .allowsHitTesting(tab == .ytSubs)
                    NavigationStack(path: $ytLibraryPath) { YTLibraryView().withRoutes() }
                    .environment(\.stackName, "ytLibrary")
                        .opacity(tab == .ytLibrary ? 1 : 0)
                        .allowsHitTesting(tab == .ytLibrary)
                    // Search opens from the header's magnifier (a page on the current tab), not as a
                    // hidden tab of its own: a hidden one grabbed the keyboard as soon as it loaded.
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .leading) {
                // Swipe in from the left edge to open the drawer (on a tab's first page only,
                // so the iPhone's swipe-back keeps working everywhere else).
                if isAtStart(tab) && !ui.showDrawer {
                    Color.clear
                        .frame(width: 16)
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 10).onEnded { v in
                            if v.translation.width > 40 || v.predictedEndTranslation.width > 120 {
                                ui.showDrawer = true
                            }
                        })
                        .accessibilityHidden(true)
                }
            }
            // Pages scroll behind the bars (visible through them with glass effects on);
            // every page leaves room for them at the bottom (see `withRoutes`).
            .overlay(alignment: .bottom) {
                bottomBars
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { ui.bottomInset = $0 }
            }
            .fullScreenCover(isPresented: $social.showOnboarding) {
                OnboardingView()
            }
        // The YouTube side: a fade behind the clock, so videos scrolling up don't run into it.
        .overlay(alignment: .top) {
            // (Not over a video, which starts right under the clock.)
            if yt.on && !ui.showPlayer && !ui.watchPages.contains(where: { $0.hasPrefix("\(tab)#") && !$0.hasSuffix("#search") }) {
                RTTopFade()
            }
        }
        // The YouTube side hides the home bar line (it comes back with a touch).
        .persistentSystemOverlays(yt.on ? .hidden : .automatic)
        // The iPod theme: its own screen over everything (Settings is in its main menu).
        .overlay {
            if AppSettings.shared.uiStyle == .ipod {
                IPodRoot().transition(.opacity)
            }
        }
        .overlay { pictureInPicture }
        .overlay {
            ProfileDrawer(isOpen: $ui.showDrawer, open: openFromDrawer)
        }
        .background((yt.on ? RT.bg : Theme.bg).ignoresSafeArea())
        .foregroundStyle(Theme.text)
        .tint(settings.accent)
        .fullScreenCover(isPresented: $ui.showPlayer) {
            NowPlayingView()
                .foregroundStyle(Theme.text)
                .environment(\.colorScheme, .dark)
                .preferredColorScheme(.dark)
        }
        .songSheets()
        .sheet(isPresented: $yt.signingIn) { YTSignInSheet() }
        // Into the viewer or back to music: each starts on its Home.
        .onChange(of: yt.on) { _, on in tab = on ? .ytHome : .home }
        .onAppear { if yt.on { tab = .ytHome } }
        .onChange(of: ui.openVideo) { _, id in
            // A video from the viewer opens its watch page (not the music player).
            guard let id else { return }
            ui.openVideo = nil
            openVideoPage(id)
        }
        .sheet(isPresented: $ui.showRemote) { RemotePlayerSheet() }
        .sheet(isPresented: Binding(get: { !patchNotes.isEmpty && !social.showOnboarding },
                                    set: { if !$0 { patchNotes = [] } })) {
            PatchNotesSheet(entries: patchNotes)
        }
        .animation(.easeOut(duration: 0.25), value: player.current?.id)
        .onAppear { settings.applyAppearance() }
        .task { await ArtistStore.shared.check() }
        .task { RemoteControl.shared.start() }
        .task { await UpdateChecker.shared.check() }
        // A new build is out: install it through SideStore.
        .alert(
            "Update available",
            isPresented: Binding(get: { updates.prompt && patchNotes.isEmpty && !social.showOnboarding },
                                 set: { if !$0 { updates.prompt = false } }),
            presenting: updates.available
        ) { _ in
            Button("Open SideStore") { updates.openSideStore() }
            Button("Later", role: .cancel) { updates.later() }
        } message: { u in
            Text("Drift \(u.version) is ready. SideStore installs it with one tap, and your library stays.")
        }
        .onChange(of: ui.openInbox) { _, open in
            // A notification about a song from a friend was tapped.
            guard open else { return }
            ui.openInbox = false
            openFromDrawer(.friends)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                settings.applyAppearance()
                Task { await UpdateChecker.shared.check() }
                Task { await ArtistStore.shared.check() }
                LibrarySync.shared.refresh()
                Library.shared.adoptCopiedDownloads()
                LyricsActivity.shared.appBecameActive()
                JamInvites.shared.appBecameActive()
                Task { await SongInbox.shared.check() }
                PodcastSync.shared.syncNow()
                CollabSync.shared.schedule(after: 0)
            }
            if phase == .background {
                player.savePosition()
                PodcastStore.shared.flush()
                PodcastSync.shared.syncNow()
                PlayHistory.shared.flush()
                LyricsActivity.shared.appWentToBackground(playing: player.isPlaying)
            }
        }
    }
}

extension RootView {
    @ViewBuilder var bottomBars: some View {
        if yt.on {
            // The YouTube side: the pill dock (hidden while a video or search is open).
            VStack(spacing: 8) {
                if RemoteControl.shared.target != nil {
                    RemoteMiniPlayer { ui.showRemote = true }
                        .foregroundStyle(Theme.text)
                        .environment(\.colorScheme, .dark)
                        .padding(.horizontal, 14)
                }
                if !ui.watchPages.contains(where: { $0.hasPrefix("\(tab)#") }) {
                    RTDock(tab: $tab, reselect: backToStart)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.2), value: ui.watchPages)
        } else {
            musicBars
        }
    }

    @ViewBuilder var musicBars: some View {
        // Glass effects and the Apple Music style both float the bars over the page.
        let floating = DriftGlass.isOn || Theme.isMusic
        VStack(spacing: floating ? 8 : 0) {
            if RemoteControl.shared.target != nil {
                RemoteMiniPlayer { ui.showRemote = true }
                    .foregroundStyle(Theme.text)
                    .environment(\.colorScheme, .dark)
                    .padding(.horizontal, floating ? 14 : 8)
                    .padding(.top, 4)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if player.current != nil && !yt.on {
                // (The YouTube viewer has no bar: its video floats instead, see `pictureInPicture`.)
                Group {
                    if Theme.isMusic {
                        MusicMiniPlayer { openPlayer() }
                            .foregroundStyle(Theme.text)
                    } else {
                        MiniPlayer { openPlayer() }
                            .foregroundStyle(Theme.text)
                            .environment(\.colorScheme, .dark)
                    }
                }
                .padding(.horizontal, floating ? 14 : 8)
                .padding(.top, 4)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            TabBar(tab: $tab, reselect: backToStart)
        }
        .background {
            if !floating { Theme.bg.ignoresSafeArea(edges: .bottom) }
        }
    }

    /// The YouTube viewer: the video playing floats over the pages while its watch page isn't on screen
    /// (swiped down, or another page opened over it). Tap it to go back to the video, X to stop it.
    @ViewBuilder var pictureInPicture: some View {
        if yt.on, let t = player.current, t.watch == true, !ui.watchPages.contains("\(tab)#\(t.id)"), !ui.showPlayer,
           ui.openingVideo != t.id {
            YTPictureInPicture(track: t) { openFromDrawer(.ytWatch(t.id)) }
                .id(t.id)
                .transition(.opacity)
        }
    }

    func isAtStart(_ t: AppTab) -> Bool {
        switch t {
        case .home: homePath.isEmpty
        case .search: searchPath.isEmpty
        case .podcasts: podcastsPath.isEmpty
        case .library: libraryPath.isEmpty
        case .ytHome: ytHomePath.isEmpty
        case .ytSubs: ytSubsPath.isEmpty
        case .ytLibrary: ytLibraryPath.isEmpty
        case .ytSearch: ytSearchPath.isEmpty
        }
    }

    /// The mini player: a video from the viewer opens its watch page; anything else, the player.
    func openPlayer() {
        if let t = player.current, t.watch == true { openFromDrawer(.ytWatch(t.id)) } else { ui.showPlayer = true }
    }

    /// A video's watch page. Over another watch page (a suggestion, or autoplay) it takes that one's place,
    /// so swiping down always goes back to the feed, however many videos in a row.
    func openVideoPage(_ id: String) {
        let watching = ui.watchPages.filter { $0.hasPrefix("\(tab)#") && $0 != "\(tab)#search" }
        guard !watching.isEmpty else { openFromDrawer(.ytWatch(id)); return }
        if watching.contains("\(tab)#\(id)") { return }
        ui.showDrawer = false
        ui.openingVideo = id
        // Straight on top of the tab's feed, so swiping down always goes back to it.
        switch tab {
        case .ytHome: ytHomePath = NavigationPath([Route.ytWatch(id)])
        case .ytSubs: ytSubsPath = NavigationPath([Route.ytWatch(id)])
        case .ytLibrary: ytLibraryPath = NavigationPath([Route.ytWatch(id)])
        default: openFromDrawer(.ytWatch(id))
        }
    }

    /// Pages picked in the drawer open in the tab you're on.
    func openFromDrawer(_ route: Route) {
        ui.showDrawer = false
        switch tab {
        case .home: homePath.append(route)
        case .search: searchPath.append(route)
        case .podcasts: podcastsPath.append(route)
        case .library: libraryPath.append(route)
        case .ytHome: ytHomePath.append(route)
        case .ytSubs: ytSubsPath.append(route)
        case .ytLibrary: ytLibraryPath.append(route)
        case .ytSearch: ytSearchPath.append(route)
        }
    }

    /// Tapping the tab you're already on goes back to its first page (like Spotify).
    func backToStart(_ t: AppTab) {
        switch t {
        case .home: homePath = NavigationPath()
        case .search: searchPath = NavigationPath()
        case .podcasts: podcastsPath = NavigationPath()
        case .library: libraryPath = NavigationPath()
        case .ytHome, .ytSubs:
            // Already at the feed: scroll up, or refresh at the top (the feed does it).
            if (t == .ytHome ? ytHomePath : ytSubsPath).isEmpty {
                ui.ytReselectTab = t
                ui.ytReselectCount += 1
            } else if t == .ytHome { ytHomePath = NavigationPath() } else { ytSubsPath = NavigationPath() }
        case .ytLibrary: ytLibraryPath = NavigationPath()
        case .ytSearch: ytSearchPath = NavigationPath()
        }
    }
}

struct TabBar: View {
    @Binding var tab: AppTab
    var reselect: (AppTab) -> Void = { _ in }

    var body: some View {
        let items = HStack {
            if YTViewer.shared.on {
                item(.ytHome, "Home", "house", "house.fill")
                item(.ytSubs, "Subscriptions", "play.rectangle.on.rectangle", "play.rectangle.on.rectangle.fill")
                item(.ytLibrary, "Library", "rectangle.stack", "rectangle.stack.fill")
                item(.ytSearch, "Search", "magnifyingglass", "magnifyingglass")
            } else {
                item(.home, "Home", "house", "house.fill")
                item(.search, "Search", "magnifyingglass", "magnifyingglass")
                item(.podcasts, "Podcasts", "mic", "mic.fill")
                item(.library, "Library", "books.vertical", "books.vertical.fill")
            }
        }
        if DriftGlass.isOn {
            // Floating glass capsule.
            items
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .driftGlass(in: Capsule())
                .padding(.horizontal, 14)
                .padding(.bottom, 2)
        } else if Theme.isMusic {
            // Apple Music: a floating frosted capsule.
            items
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().stroke(Theme.line.opacity(0.5), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
                .padding(.horizontal, 14)
                .padding(.bottom, 2)
        } else {
            items
                .padding(.top, 8)
                .padding(.bottom, 2)
                .background(Theme.bg.ignoresSafeArea(edges: .bottom))
        }
    }

    private func item(_ t: AppTab, _ title: String, _ icon: String, _ selectedIcon: String) -> some View {
        let selected = tab == t
        return Button {
            if tab == t { reselect(t) } else { tab = t }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: selected ? selectedIcon : icon)
                    .font(.system(size: 21, weight: selected ? .bold : .regular))
                    .frame(height: 24)
                Text(title).font(.system(size: 11, weight: selected ? .bold : .medium))
            }
            .foregroundStyle(selected ? (YTViewer.shared.on ? Color.ytRed : DriftGlass.isOn || Theme.isMusic ? AppSettings.shared.accent : Theme.text)
                                      : (DriftGlass.isOn || Theme.isMusic ? Theme.text2 : Theme.muted))
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Apple Music–style mini player: a frosted capsule with the song, play/pause and next.
struct MusicMiniPlayer: View {
    var open: () -> Void
    private var player: Player { .shared }

    var body: some View {
        if let t = player.current {
            HStack(spacing: 10) {
                Button(action: open) {
                    HStack(spacing: 10) {
                        ArtworkView(url: t.artwork(size: 120), size: 40, corner: 7, seed: t.id)
                        Text(t.title)
                            .font(.system(size: 15, weight: .medium))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open player, \(t.title) by \(t.artist)")

                Button { player.togglePlay() } label: {
                    Group {
                        if player.isBuffering && !player.isPlaying {
                            ProgressView()
                        } else {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 20))
                        }
                    }
                    .frame(width: 40, height: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(player.isPlaying ? "Pause" : "Play")

                Button { if t.isEpisode { player.skip(by: 30) } else { player.next() } } label: {
                    Image(systemName: t.isEpisode ? "goforward.30" : "forward.fill")
                        .font(.system(size: 18))
                        .frame(width: 40, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(t.isEpisode ? "Skip forward 30 seconds" : "Next")
            }
            .padding(.leading, 7)
            .padding(.trailing, 8)
            .frame(height: 56)
            .driftGlass(in: Capsule(), clear: false, interactive: true)
            .background {
                if !DriftGlass.isOn {
                    Capsule().fill(.regularMaterial)
                        .overlay(Capsule().stroke(Theme.line.opacity(0.5), lineWidth: 0.5))
                        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
                }
            }
        }
    }
}

struct MiniPlayer: View {
    var open: () -> Void
    /// Live drag (resets itself even if iOS cancels it) plus the slide after letting go.
    @GestureState private var dragX: CGFloat = 0
    @State private var settle: CGFloat = 0
    private var swipe: CGFloat { dragX + settle }

    /// Current song slides out one side, the new one slides in from the other.
    private func slide(from start: CGFloat, out x: CGFloat, change: @escaping () -> Void) {
        instantly { settle = start }
        withAnimation(.easeIn(duration: 0.15)) { settle = x } completion: {
            change()
            instantly { settle = -x }
            withAnimation(.easeOut(duration: 0.2)) { settle = 0 }
        }
    }

    private func instantly(_ change: () -> Void) {
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx, change)
    }
    private var player: Player { .shared }
    private var accent: Color { AppSettings.shared.accent }

    var body: some View {
        if let t = player.current {
            HStack(spacing: 10) {
                Button(action: open) {
                    HStack(spacing: 10) {
                        ArtworkView(url: t.artwork(size: 120), size: 44, corner: 5, seed: t.id)
                            .offset(x: swipe)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t.title)
                                .font(.system(size: 13, weight: .bold))
                                .lineLimit(1)
                            HStack(spacing: 0) {
                                Text(t.artist).lineLimit(1)
                                if player.isCarRoute || player.routeName != "This iPhone" {
                                    Text(" · ")
                                    Text(player.routeName).foregroundStyle(accent).lineLimit(1)
                                }
                            }
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.muted)
                        }
                        .offset(x: swipe)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                    .clipped()
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open player, \(t.title) by \(t.artist)")

                if t.isEpisode {
                    Button {
                        player.skip(by: 30)
                    } label: {
                        Image(systemName: "goforward.30")
                            .font(.system(size: 19, weight: .semibold))
                            .frame(width: 36, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Skip forward 30 seconds")
                } else {
                    LikeButton(track: t, size: 20, inactive: Theme.text)
                }

                Button {
                    player.togglePlay()
                } label: {
                    Group {
                        if player.isBuffering && !player.isPlaying {
                            ProgressView().tint(Theme.text)
                        } else {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 20))
                        }
                    }
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            }
            .padding(8)
            .driftGlass(in: DriftGlass.isOn ? AnyShape(Capsule()) : AnyShape(RoundedRectangle(cornerRadius: 10, style: .continuous)),
                        clear: false, tint: Theme.miniPlayer.opacity(0.55), interactive: true,
                        fallback: Theme.miniPlayer)
            .overlay(alignment: .bottom) {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(Theme.line)
                        Rectangle().fill(accent).frame(width: g.size.width * player.progress)
                    }
                }
                .frame(height: 2)
                .clipShape(Capsule())
                .padding(.horizontal, DriftGlass.isOn ? 26 : 8)
                .padding(.bottom, DriftGlass.isOn ? 1 : 0)
            }
            .gesture(DragGesture(minimumDistance: 12)
                .updating($dragX) { v, state, _ in
                    if abs(v.translation.width) > abs(v.translation.height) { state = v.translation.width }
                }
                .onEnded { v in
                    let x = v.predictedEndTranslation.width
                    let start = abs(v.translation.width) > abs(v.translation.height) ? v.translation.width : 0
                    if x < -80, player.nextInQueue != nil {
                        slide(from: start, out: -360) { player.next() }
                    } else if x > 80, player.previousInQueue != nil {
                        slide(from: start, out: 360) { player.skipToPrevious() }
                    } else {
                        instantly { settle = start }
                        withAnimation(.spring(duration: 0.3)) { settle = 0 }
                        if v.translation.height < -30 { open() }
                    }
                })
        }
    }
}
