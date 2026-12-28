import SwiftUI
import WebKit

extension Color {
    /// The YouTube viewer's color (Drift's own accent stays for music).
    static let ytRed = Color(red: 1, green: 0, blue: 0.2)
}

/// Plays a video (then the ones after it, like YouTube's autoplay) and opens its watch page.
@MainActor func playVideo(_ v: YTVideo, after: [YTVideo] = [], open: Bool = true) {
    let list = [v] + after.filter { $0.id != v.id && !$0.live }
    Player.shared.play(list.map(\.track), startAt: 0, from: v.channel.isEmpty ? "YouTube" : v.channel)
    if open { UIState.shared.openVideo = v.id }
}

private func timeText(_ s: Double) -> String {
    let t = Int(max(0, s))
    return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t % 3600 / 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
}

// MARK: The switch and signing in

/// In the drawer: music or the YouTube viewer (signing in the first time).
struct YTDrawerToggle: View {
    var close: () -> Void
    private var yt: YTViewer { .shared }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "play.rectangle.fill")
                .font(.system(size: 18))
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(Color.ytRed, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text("YouTube viewer").font(.system(size: 15, weight: .bold))
                Text(yt.signedIn ? "Swap Drift to videos" : "Sign in to watch videos")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 0)
            Toggle("YouTube viewer", isOn: Binding(get: { yt.on }, set: { on in
                yt.turn(on)
                if on == yt.on { close() }
            }))
            .labelsHidden()
            .tint(.ytRed)
        }
        .padding(12)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// Google's own sign-in page, presented as Safari (Google refuses apps' web views) with passkeys hidden
/// (or it asks for a security key first). Done once YouTube's cookies are there.
struct YTSignInSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var web = false

    var body: some View {
        NavigationStack {
            Group {
                if web {
                    YTSignInWeb { dismiss() }
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            Image(systemName: "play.rectangle.fill")
                                .font(.system(size: 32))
                                .foregroundStyle(.white)
                                .frame(width: 60, height: 60)
                                .background(Color.ytRed, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            Text("Sign in to watch YouTube").font(.system(size: 24, weight: .heavy))
                            Text("The viewer uses your own YouTube account, so YouTube sees a signed-in viewer, and your subscriptions, Watch later and history come with it.")
                                .font(.system(size: 15))
                                .foregroundStyle(Theme.text2)
                            Label("Use an account you don't mind Drift using. Each phone or computer signs in on its own.", systemImage: "info.circle")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.muted)
                                .padding(12)
                                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12))
                            Button { web = true } label: {
                                Text("Sign in with Google")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(.black)
                                    .frame(maxWidth: .infinity, minHeight: 52)
                                    .background(.white, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            Button("Not now") { dismiss() }
                                .frame(maxWidth: .infinity)
                                .foregroundStyle(Theme.muted)
                        }
                        .padding(22)
                    }
                }
            }
            .background(Theme.bg)
            .navigationTitle(web ? "Sign in" : "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}

private struct YTSignInWeb: UIViewRepresentable {
    var done: () -> Void

    static let hideScript = """
    (() => {
      try { Object.defineProperty(window, 'PublicKeyCredential', { value: undefined, configurable: true }) } catch (e) {}
      try {
        const refuse = () => Promise.reject(new DOMException('Not supported here', 'NotSupportedError'))
        if (navigator.credentials) {
          Object.defineProperty(navigator.credentials, 'get', { value: refuse, configurable: true })
          Object.defineProperty(navigator.credentials, 'create', { value: refuse, configurable: true })
        }
      } catch (e) {}
    })()
    """

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.userContentController.addUserScript(WKUserScript(source: Self.hideScript, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        let view = WKWebView(frame: .zero, configuration: config)
        view.customUserAgent = YTViewer.signInUA
        view.navigationDelegate = context.coordinator
        view.load(URLRequest(url: URL(string: "https://accounts.google.com/ServiceLogin?service=youtube&continue=https%3A%2F%2Fwww.youtube.com%2F")!))
        return view
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        let done: () -> Void
        private var finished = false
        init(done: @escaping () -> Void) { self.done = done }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard !finished, let host = webView.url?.host, host.hasSuffix("youtube.com") else { return }
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { cookies in
                Task { @MainActor in
                    guard !self.finished, YTViewer.shared.signedIn(with: cookies) else { return }
                    self.finished = true
                    YTViewer.shared.turn(true)
                    self.done()
                }
            }
        }
    }
}

// MARK: Pieces

private struct Round: View {
    let url: URL?
    let size: CGFloat
    var body: some View {
        AsyncImage(url: url) { img in img.resizable().scaledToFill() } placeholder: { Theme.surface2 }
            .frame(width: size, height: size)
            .clipShape(Circle())
    }
}

/// Loads something from YouTube: the value, why it failed, and a way to try again.
@MainActor @Observable
private final class YTLoad<T> {
    var value: T?
    var error: String?
    private let load: () async throws -> T
    init(_ load: @escaping () async throws -> T) { self.load = load }
    func run() async {
        error = nil
        do { value = try await load() } catch { self.error = error.localizedDescription }
    }
}

/// A page of video cards (after an optional header), with loading, failure and empty states.
private struct RTVideoList<Header: View>: View {
    let videos: [YTVideo]?
    let error: String?
    let empty: String
    var reload: () async -> Void
    /// The dock tab whose second tap scrolls this list up (or refreshes it at the top).
    var tab: AppTab? = nil
    @ViewBuilder var header: Header
    @State private var atTop = true
    @State private var refreshing = false

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            // Where the top is (scrolled back to, and watched to know when the list is at the top). Outside the
            // lazy stack, so it's always there however far down the list is.
            Color.clear.frame(height: 1).id("rt-top")
                .background(GeometryReader { g in
                    Color.clear.preference(key: RTTopOffset.self, value: g.frame(in: .named("rt-list")).minY)
                })
            LazyVStack(alignment: .leading, spacing: 0) {
                header
                if refreshing {
                    ProgressView().tint(.white).frame(maxWidth: .infinity).padding(.vertical, 10)
                }
                if let videos {
                    if videos.isEmpty {
                        Text(empty)
                            .font(RT.font(14))
                            .foregroundStyle(RT.grey)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .padding(30)
                    }
                    ForEach(videos) { RTVideoCard(video: $0, list: videos) }
                } else if let error {
                    VStack(spacing: 12) {
                        Text(error).font(RT.font(14)).foregroundStyle(RT.grey).multilineTextAlignment(.center)
                        Button { Task { await reload() } } label: {
                            Text("Try again")
                                .font(RT.font(13, .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 16)
                                .frame(height: 32)
                                .background(RT.button, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(30)
                } else {
                    ProgressView().tint(.white).frame(maxWidth: .infinity).padding(40)
                }
            }
        }
        .coordinateSpace(name: "rt-list")
        .modifier(RTTopWatch(atTop: $atTop))
        .refreshable { await reload() }
        .onChange(of: UIState.shared.ytReselectCount) {
            guard let tab, UIState.shared.ytReselectTab == tab else { return }
            if atTop {
                guard !refreshing else { return }
                refreshing = true
                Task {
                    await reload()
                    refreshing = false
                }
            } else {
                withAnimation(.easeOut(duration: 0.35)) { proxy.scrollTo("rt-top", anchor: .top) }
            }
        }
        }
        .background(RT.bg)
    }
}

/// Keeps `atTop` true while a video list is scrolled all the way up.
private struct RTTopWatch: ViewModifier {
    @Binding var atTop: Bool

    func body(content: Content) -> some View {
        if #available(iOS 18, *) {
            content.onScrollGeometryChange(for: Bool.self) { g in
                g.contentOffset.y + g.contentInsets.top < 8
            } action: { _, top in
                atTop = top
            }
        } else {
            content.onPreferenceChange(RTTopOffset.self) { y in atTop = y > -8 }
        }
    }
}

/// How far the top of a video list is from the top of its scroll view.
private struct RTTopOffset: PreferenceKey {
    static let defaultValue: CGFloat = -1000
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// Pages opened from the YouTube side keep a plain dark bar with a back button.
private extension View {
    func rtPageBar(_ title: String) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(RT.bg, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
    }
}

// MARK: Tabs

/// Home: what YouTube recommends for you (your subscriptions when it has nothing).
struct YTHomeView: View {
    @State private var load = YTLoad {
        let list = try await YTViewer.shared.feed(.home)
        if list.isEmpty { return try await YTViewer.shared.feed(.subscriptions) }
        return list
    }

    var body: some View {
        RTVideoList(videos: load.value, error: load.error,
                    empty: "Nothing to show yet. Watch a few videos and YouTube fills this in.", reload: load.run, tab: .ytHome) {
            RTHeader()
        }
        .toolbar(.hidden, for: .navigationBar)
        .task { if load.value == nil { await load.run() } }
        .task { _ = await YTViewer.shared.loadAccount() }
    }
}

struct YTFeedView: View {
    let feed: YTFeed

    /// Watch later and Liked videos: "Remove from …" in each video's menu.
    private var removal: YTListRemoval? {
        guard feed == .watchLater || feed == .liked else { return nil }
        let load = self.load
        let feed = self.feed
        return YTListRemoval(title: feed.title) { id in
            load.value?.removeAll { $0.id == id }
            Task {
                if feed == .liked { try? await YTViewer.shared.removeLike(id) }
                else { try? await YTViewer.shared.setSaved(id, in: "WL", false) }
            }
        }
    }
    @State private var load: YTLoad<[YTVideo]>
    init(feed: YTFeed) {
        self.feed = feed
        _load = State(initialValue: YTLoad { try await YTViewer.shared.feed(feed) })
    }
    var body: some View {
        RTVideoList(videos: load.value, error: load.error, empty: "Nothing here yet.", reload: load.run) { Color.clear.frame(height: 8) }
            .environment(\.ytListRemoval, removal)
            .rtPageBar(feed.title)
            .task { if load.value == nil { await load.run() } }
    }
}

/// Search: the field at the top (back arrow on its left), what you searched before and YouTube's
/// suggestions while you type, then the videos once you search.
struct YTSearchView: View {
    @State private var q = ""
    @State private var results: [YTVideo]?
    @State private var error: String?
    @State private var searched = false
    @State private var suggestions: [String] = []
    @State private var recent: [String] = UserDefaults.standard.stringArray(forKey: "yt.recentSearches") ?? []
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.stackName) private var stack

    var body: some View {
        VStack(spacing: 0) {
            bar
            if searched && !focused {
                RTVideoList(videos: results, error: error, empty: "No videos found.", reload: { await search(q) }) {
                    Color.clear.frame(height: 4)
                }
            } else {
                suggestionList
            }
        }
        .background(RT.bg)
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            UIState.shared.watchPages.insert("\(stack)#search")
            if !searched { focused = true }
        }
        .onDisappear { UIState.shared.watchPages.remove("\(stack)#search") }
        .task(id: q) {
            let text = q.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { suggestions = []; return }
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            suggestions = await YTViewer.shared.suggestions(text)
        }
    }

    private var bar: some View {
        HStack(spacing: 10) {
            Button { dismiss() } label: {
                Image(systemName: "arrow.left")
                    .font(.system(size: 21, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back")
            HStack(spacing: 8) {
                TextField("", text: $q, prompt: Text("Search YouTube").foregroundStyle(RT.grey))
                    .font(RT.font(15))
                    .foregroundStyle(.white)
                    .tint(RT.red)
                    .focused($focused)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .onSubmit { submit(q) }
                if focused && !q.isEmpty {
                    Button { q = "" } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 15)).foregroundStyle(RT.grey)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear")
                }
                Button { submit(q) } label: { RTSearchIcon(size: 19) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Search")
            }
            .padding(.leading, 16)
            .padding(.trailing, 13)
            .frame(height: 30)
            .background(RT.field, in: Capsule())
        }
        .padding(.leading, 14)
        .padding(.trailing, 5)
        .frame(height: 30)
        .padding(.top, -7)
        .padding(.bottom, 12)
    }

    private var suggestionList: some View {
        let typed = !q.trimmingCharacters(in: .whitespaces).isEmpty
        let items = typed ? suggestions : recent
        return ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(items, id: \.self) { item in
                    HStack(spacing: 14) {
                        Image(systemName: typed ? "magnifyingglass" : "clock.arrow.circlepath")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(RT.grey)
                            .frame(width: 24)
                        Text(item)
                            .font(RT.font(15, .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Button { q = item } label: {
                            Image(systemName: "arrow.up.left")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(RT.grey)
                                .frame(width: 36, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Put \(item) in the search")
                    }
                    .padding(.leading, RT.margin)
                    .padding(.trailing, 6)
                    .frame(height: 48)
                    .contentShape(Rectangle())
                    .onTapGesture { submit(item) }
                    .contextMenu {
                        if !typed {
                            Button(role: .destructive) { forget(item) } label: { Label("Remove from history", systemImage: "trash") }
                        }
                    }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func submit(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        q = t
        recent = Array(([t] + recent.filter { $0.caseInsensitiveCompare(t) != .orderedSame }).prefix(15))
        UserDefaults.standard.set(recent, forKey: "yt.recentSearches")
        focused = false
        searched = true
        Task { await search(t) }
    }

    private func forget(_ item: String) {
        recent.removeAll { $0 == item }
        UserDefaults.standard.set(recent, forKey: "yt.recentSearches")
    }

    private func search(_ text: String) async {
        results = nil
        error = nil
        do { results = try await YTViewer.shared.search(text) } catch { self.error = error.localizedDescription }
    }
}

/// Subscriptions: your channels in a sideways row (a red ring when they have something new), filters,
/// then the newest videos from them.
struct YTSubscriptionsView: View {
    @State private var channels = YTLoad { try await YTViewer.shared.channels() }
    @State private var load = YTLoad { try await YTViewer.shared.feed(.subscriptions) }
    @State private var chip = 0

    var body: some View {
        RTVideoList(videos: load.value?.filter(keep), error: load.error,
                    empty: chip == 0 ? "Nothing new from your subscriptions." : "Nothing here right now.",
                    reload: { await load.run(); await channels.run() }, tab: .ytSubs) {
            RTHeader()
            channelRow
            RTChips(labels: ["All", "Today", "Videos", "Live"], selected: $chip)
                .padding(.vertical, 16)
        }
        .toolbar(.hidden, for: .navigationBar)
        .task { if load.value == nil { await load.run() } }
        .task { if channels.value == nil { await channels.run() } }
    }

    private func keep(_ v: YTVideo) -> Bool {
        switch chip {
        case 1:
            let p = v.published.lowercased()
            return v.live || ["second", "minute", "hour"].contains { p.contains($0) }
        case 2: return !v.live
        case 3: return v.live
        default: return true
        }
    }

    @ViewBuilder private var channelRow: some View {
        if let list = channels.value, !list.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(list) { c in
                        NavigationLink(value: Route.ytChannel(c.id)) {
                            VStack(spacing: 8) {
                                RTAvatar(url: c.avatar, name: c.name, size: 46)
                                    .padding(3)
                                    .overlay(Circle().stroke(c.fresh ? RT.red : .clear, lineWidth: 2.3))
                                Text(c.name)
                                    .font(RT.font(11, .medium))
                                    .foregroundStyle(c.fresh ? Color(white: 0.87) : RT.grey)
                                    .lineLimit(1)
                                    .frame(width: 60)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(c.fresh ? "\(c.name), new videos" : c.name)
                    }
                }
                .padding(.horizontal, RT.margin)
            }
        } else if channels.value == nil && channels.error == nil {
            ProgressView().tint(.white).frame(maxWidth: .infinity).frame(height: 70)
        }
    }
}

/// You: your account, history, playlists, downloads, the way back to music, and settings.
struct YTLibraryView: View {
    @State private var history = YTLoad { try await YTViewer.shared.feed(.history) }
    @State private var later = YTLoad { try await YTViewer.shared.feed(.watchLater) }
    @State private var liked = YTLoad { try await YTViewer.shared.feed(.liked) }
    private var yt: YTViewer { .shared }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                RTHeader()
                profile
                    .padding(.horizontal, RT.margin)
                    .padding(.top, 2)
                section("History", .ytFeed(.history))
                    .padding(.top, 24)
                historyRow
                section("Playlists", nil)
                    .padding(.top, 22)
                HStack(alignment: .top, spacing: 10) {
                    playlistTile("Watch later", .watchLater, later.value, RT.card)
                    playlistTile("Liked videos", .liked, liked.value, RT.card)
                }
                .padding(.horizontal, RT.margin)
                VStack(spacing: 0) {
                    NavigationLink(value: Route.downloads) {
                        row("Downloads", "Songs and videos saved on this iPhone") {
                            Image(systemName: "arrow.down.to.line").font(.system(size: 20, weight: .bold)).foregroundStyle(.white)
                        }
                    }
                    .buttonStyle(.plain)
                    Button { yt.turn(false) } label: {
                        row("Switch to Drift Music", "Your songs, playlists and podcasts") { DriftBarsIcon() }
                    }
                    .buttonStyle(.plain)
                    NavigationLink(value: Route.settings) {
                        row("Settings", nil) {
                            Image(systemName: "gearshape.fill").font(.system(size: 20)).foregroundStyle(.white)
                        }
                    }
                    .buttonStyle(.plain)
                    Button(role: .destructive) { yt.signOut() } label: {
                        Text("Sign out of YouTube")
                            .font(RT.font(14, .semibold))
                            .foregroundStyle(RT.red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, RT.margin)
                            .frame(height: 48)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 18)
            }
            .padding(.bottom, 20)
        }
        .background(RT.bg)
        .toolbar(.hidden, for: .navigationBar)
        .refreshable {
            await history.run()
            await later.run()
            await liked.run()
        }
        .task { _ = await yt.loadAccount() }
        .task { if history.value == nil { await history.run() } }
        .task { if later.value == nil { await later.run() } }
        .task { if liked.value == nil { await liked.run() } }
    }

    private var profile: some View {
        HStack(spacing: 12) {
            RTAvatar(url: yt.account?.avatar, name: yt.account?.name ?? "", size: 56)
            VStack(alignment: .leading, spacing: 3) {
                Text(yt.account?.name ?? "YouTube")
                    .font(RT.font(18, .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                let handle = yt.account?.handle ?? ""
                if let id = yt.account?.channelId {
                    NavigationLink(value: Route.ytChannel(id)) {
                        Text((handle.isEmpty ? "" : handle + " • ") + "View channel ›")
                            .font(RT.font(12))
                            .foregroundStyle(RT.grey)
                    }
                    .buttonStyle(.plain)
                } else if !handle.isEmpty {
                    Text(handle).font(RT.font(12)).foregroundStyle(RT.grey)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func section(_ title: String, _ route: Route?) -> some View {
        HStack {
            Text(title).font(RT.font(16, .bold)).foregroundStyle(.white)
            Spacer()
            if let route {
                NavigationLink(value: route) {
                    Text("View all").font(RT.font(12, .medium)).foregroundStyle(RT.grey)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, RT.margin)
        .padding(.bottom, 12)
    }

    @ViewBuilder private var historyRow: some View {
        if let list = history.value {
            if list.isEmpty {
                Text("Videos you watch show up here.")
                    .font(RT.font(13))
                    .foregroundStyle(RT.grey)
                    .padding(.horizontal, RT.margin)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 10) {
                        let shown = Array(list.prefix(15))
                        ForEach(shown) { RTSmallTile(video: $0, list: shown) }
                    }
                    .padding(.horizontal, RT.margin)
                }
            }
        } else if let e = history.error {
            Text(e).font(RT.font(13)).foregroundStyle(RT.grey).padding(.horizontal, RT.margin)
        } else {
            ProgressView().tint(.white).frame(maxWidth: .infinity).frame(height: 90)
        }
    }

    private func playlistTile(_ title: String, _ feed: YTFeed, _ videos: [YTVideo]?, _ color: Color) -> some View {
        NavigationLink(value: Route.ytFeed(feed)) {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .top) {
                    // A second edge behind it, so it reads as a playlist.
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(white: 0.25))
                        .padding(.horizontal, 12)
                        .frame(height: 12)
                        .offset(y: -5)
                    RT.card
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .overlay {
                            AsyncImage(url: videos?.first?.thumbnail) { img in img.resizable().scaledToFill() } placeholder: { Color.clear }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: feed == .liked ? "hand.thumbsup.fill" : "clock.fill")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 26, height: 18)
                                .background(.black.opacity(0.6), in: Capsule())
                                .padding(6)
                        }
                }
                Text(title).font(RT.font(12, .semibold)).foregroundStyle(.white)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
    }

    private func row<Icon: View>(_ title: String, _ subtitle: String?, @ViewBuilder icon: () -> Icon) -> some View {
        HStack(spacing: 14) {
            icon().frame(width: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(RT.font(15, .semibold)).foregroundStyle(.white)
                if let subtitle { Text(subtitle).font(RT.font(11)).foregroundStyle(RT.grey) }
            }
            Spacer()
            Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(RT.grey)
        }
        .padding(.horizontal, RT.margin)
        .frame(height: 48)
        .contentShape(Rectangle())
    }
}

/// Drift's four green bars (the way back to music).
private struct DriftBarsIcon: View {
    var body: some View {
        HStack(alignment: .center, spacing: 2.4) {
            ForEach([(14.0, 0.0), (9, 1), (18, -1), (11, 1)], id: \.0) { h, dy in
                Capsule().fill(Color(red: 0.12, green: 0.84, blue: 0.38)).frame(width: 3.6, height: h).offset(y: dy)
            }
        }
        .frame(height: 22)
    }
}

struct YTChannelView: View {
    let id: String
    @State private var load: YTLoad<(YTChannel, [YTVideo])>
    @State private var subscribed: Bool?
    init(id: String) {
        self.id = id
        _load = State(initialValue: YTLoad { try await YTViewer.shared.channel(id) })
    }
    var body: some View {
        RTVideoList(videos: load.value?.1, error: load.error, empty: "No videos.", reload: load.run) {
            if let c = load.value?.0 {
                HStack(spacing: 12) {
                    RTAvatar(url: c.avatar, name: c.name, size: 56)
                    Text(c.name).font(RT.font(18, .bold)).foregroundStyle(.white).lineLimit(2)
                    Spacer()
                    if YTViewer.shared.account?.channelId == id {
                        Text("Your channel").font(RT.font(12)).foregroundStyle(RT.grey)
                    } else {
                        SubscribeButton(channelId: id, subscribed: subscribed ?? false) { subscribed = $0 }
                    }
                }
                .padding(.horizontal, RT.margin)
                .padding(.vertical, 16)
            }
        }
        .rtPageBar(load.value?.0.name ?? "")
        .task { if load.value == nil { await load.run() } }
    }
}

private struct SubscribeButton: View {
    let channelId: String
    let subscribed: Bool
    var changed: (Bool) -> Void
    @State private var busy = false
    var body: some View {
        Button {
            busy = true
            Task {
                if (try? await YTViewer.shared.subscribe(channelId, !subscribed)) != nil { changed(!subscribed) }
                busy = false
            }
        } label: {
            Text(subscribed ? "Subscribed" : "Subscribe")
                .font(RT.font(13, .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .frame(height: 32)
                .background(subscribed ? RT.button : RT.red, in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(busy || channelId.isEmpty)
    }
}

// MARK: Watching

struct YTWatchView: View {
    let id: String
    @State private var details: YTVideoDetails?
    @State private var subscribed: Bool?
    @State private var more = false
    @State private var fullScreen = false

    /// Full screen on or off without the sliding sheet animation: the turn to landscape (or back) is the
    /// transition.
    private func setFullScreen(_ on: Bool) {
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { fullScreen = on }
    }
    @State private var notice: String?
    @State private var showComments = false
    @State private var firstComment: YTComment?
    @State private var rating: Int = 0
    @Environment(\.dismiss) private var dismiss
    @Environment(\.stackName) private var stack
    private var player: Player { .shared }
    private var settings: AppSettings { .shared }

    var body: some View {
        let t = player.current?.id == id ? player.current : nil
        VStack(spacing: 0) {
            GeometryReader { geo in
                if let t {
                    YTPlayerView(track: t, width: geo.size.width, onFullScreen: { setFullScreen(true) }, onSwipeDown: { dismiss() })
                        .id(t.id)
                } else {
                    ZStack { Color.black; ProgressView().tint(.white) }
                }
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(details?.title ?? t?.title ?? "")
                        .font(RT.font(18, .bold))
                        .foregroundStyle(.white)
                        .lineLimit(more ? nil : 2)
                        .padding(.top, 12)
                    if let d = details {
                        stats(d).padding(.top, 8)
                        if more {
                            if t != nil, !player.qualityLabel.isEmpty {
                                Text(player.webActive ? "Playing in YouTube's player" : player.showsPicture ? "Playing as one stream" : "Playing: \(player.qualityLabel) + separate picture")
                                    .font(RT.font(11))
                                    .foregroundStyle(RT.grey)
                                    .padding(.top, 8)
                            }
                            if !d.description.isEmpty {
                                Text(d.description)
                                    .font(RT.font(13))
                                    .foregroundStyle(Color(white: 0.85))
                                    .textSelection(.enabled)
                                    .padding(.top, 8)
                            }
                        }
                        channelRow(d, t).padding(.top, 14)
                        commentsCard(d).padding(.top, 16)
                    }
                }
                .padding(.horizontal, RT.margin)
                LazyVStack(spacing: 0) {
                    let related = Array((details?.related ?? []).prefix(20))
                    ForEach(related) { RTVideoCard(video: $0, list: related) }
                }
                .padding(.top, 24)
            }
            .background(RT.bg)
        }
        .background(RT.bg)
        .toolbar(.hidden, for: .navigationBar)
        .overlay(alignment: .bottom) {
            if let notice {
                Text(notice)
                    .font(RT.font(14, .semibold))
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.black.opacity(0.85), in: Capsule())
                    .foregroundStyle(.white)
                    .padding(.bottom, 40)
                    .task {
                        try? await Task.sleep(for: .seconds(2))
                        self.notice = nil
                    }
            }
        }
        .sheet(isPresented: $showComments) {
            YTCommentsSheet(videoId: id, start: details?.commentsToken, count: details?.commentCount ?? "")
        }
        .fullScreenCover(isPresented: $fullScreen) {
            if let t = player.current {
                YTFullScreen(track: t) {
                    // Back to portrait first, then the full screen view goes (no slide down while sideways).
                    Orientation.leaveFullScreen()
                    Task {
                        try? await Task.sleep(for: .milliseconds(380))
                        setFullScreen(false)
                    }
                }
            }
        }
        .onAppear {
            UIState.shared.watchPages.insert("\(stack)#\(id)")
            if UIState.shared.openingVideo == id { UIState.shared.openingVideo = nil }
        }
        .onDisappear { UIState.shared.watchPages.remove("\(stack)#\(id)") }
        .onChange(of: id) { old, new in
            UIState.shared.watchPages.remove("\(stack)#\(old)")
            UIState.shared.watchPages.insert("\(stack)#\(new)")
        }
        .onChange(of: player.current?.id) { old, new in
            // This one ended and the next video started (autoplay): follow it, like YouTube.
            guard old == id, let new, new != id, player.current?.watch == true,
                  let ended = player.lastNaturalEnd, Date().timeIntervalSince(ended) < 3 else { return }
            UIState.shared.openVideo = new
        }
        .task(id: id) {
            details = try? await YTViewer.shared.video(id)
            if let token = details?.commentsToken {
                Task { firstComment = try? await YTViewer.shared.comments(token).comments.first }
            }
            // Opened some other way while something else plays: start this one (even if its details didn't load).
            guard player.current?.id != id else { return }
            let d = details
            playVideo(YTVideo(id: id, title: d?.title ?? "YouTube video", channel: d?.channel.name ?? "", channelId: d?.channel.id,
                              thumbnail: URL(string: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg"), duration: nil,
                              views: d?.views ?? "", published: d?.published ?? "", live: false),
                      after: d?.related ?? [], open: false)
        }
    }

    /// "Channel • 1.2M views • 3 days ago  more": tap for the description.
    private func stats(_ d: YTVideoDetails) -> some View {
        Button { withAnimation(.easeOut(duration: 0.2)) { more.toggle() } } label: {
            (Text([d.channel.name, d.views, d.published].filter { !$0.isEmpty }.joined(separator: " • "))
                .foregroundColor(RT.grey)
             + Text(more ? "  less" : "  more").font(RT.font(12, .semibold)).foregroundColor(.white))
                .font(RT.font(12))
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
    }

    /// The channel's picture and Subscribe on the left; like/dislike, share and more on the right.
    private func channelRow(_ d: YTVideoDetails, _ t: Track?) -> some View {
        HStack(spacing: 8) {
            NavigationLink(value: Route.ytChannel(d.channel.id)) {
                RTAvatar(url: d.channel.avatar, name: d.channel.name, size: 32)
            }
            .buttonStyle(.plain)
            .disabled(d.channel.id.isEmpty)
            .accessibilityLabel(d.channel.name)
            if YTViewer.shared.account?.channelId != d.channel.id {
                SubscribeButton(channelId: d.channel.id, subscribed: subscribed ?? d.subscribed) { subscribed = $0 }
            }
            Spacer(minLength: 4)
            HStack(spacing: 0) {
                Button { rate(1) } label: {
                    HStack(spacing: 5) {
                        Image(systemName: rating == 1 ? "hand.thumbsup.fill" : "hand.thumbsup")
                            .font(.system(size: 15, weight: .semibold))
                        if !d.likes.isEmpty { Text(d.likes).font(RT.font(12, .semibold)) }
                    }
                    .padding(.leading, 12)
                    .padding(.trailing, 10)
                    .frame(height: 32)
                }
                .accessibilityLabel("Like")
                Rectangle().fill(Color(white: 0.3)).frame(width: 1, height: 18)
                Button { rate(-1) } label: {
                    Image(systemName: rating == -1 ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                        .font(.system(size: 15, weight: .semibold))
                        .padding(.horizontal, 11)
                        .frame(height: 32)
                }
                .accessibilityLabel("Dislike")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .background(RT.button, in: Capsule())
            ShareLink(item: URL(string: "https://www.youtube.com/watch?v=\(id)")!) {
                roundIcon("arrowshape.turn.up.right")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Share")
            Menu {
                Button { act({ try await YTViewer.shared.watchLater(id) }, "Saved to Watch later") } label: {
                    Label("Save to Watch later", systemImage: "clock")
                }
                Button { UIState.shared.saveVideo = YTSaveTarget(id: id, title: details?.title ?? t?.title ?? "") } label: {
                    Label("Save to playlist", systemImage: "text.badge.plus")
                }
                if let t {
                    Button { DownloadManager.shared.download(t); notice = "Downloading" } label: {
                        Label("Download", systemImage: "arrow.down.circle")
                    }
                    if SocialStore.shared.me != nil {
                        Button { UIState.shared.sendTrack = t } label: { Label("Send to a friend", systemImage: "paperplane") }
                    }
                }
                Button { settings.skipSponsors.toggle() } label: {
                    Label(settings.skipSponsors ? "SponsorBlock: on" : "SponsorBlock: off",
                          systemImage: settings.skipSponsors ? "checkmark.shield.fill" : "shield.slash")
                }
            } label: {
                roundIcon("ellipsis")
            }
            .accessibilityLabel("More")
        }
    }

    private func roundIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 32, height: 32)
            .background(RT.button, in: Circle())
    }

    /// "Comments 1.2K" and the first one; tap to read them all.
    private func commentsCard(_ d: YTVideoDetails) -> some View {
        Button { showComments = true } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("Comments").font(RT.font(14, .bold)).foregroundStyle(.white)
                    Text(d.commentCount).font(RT.font(12)).foregroundStyle(RT.grey)
                    Spacer()
                }
                if let c = firstComment {
                    HStack(spacing: 8) {
                        RTAvatar(url: c.authorAvatar, name: c.author, size: 20)
                        Text(c.text)
                            .font(RT.font(12))
                            .foregroundStyle(Color(white: 0.87))
                            .lineLimit(1)
                    }
                } else {
                    Text(d.commentsToken == nil ? "Comments are off for this video." : "Tap to read the comments.")
                        .font(RT.font(12))
                        .foregroundStyle(RT.grey)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RT.card, in: RoundedRectangle(cornerRadius: RT.corner, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(d.commentsToken == nil)
    }

    private func rate(_ r: Int) {
        let was = rating
        rating = rating == r ? 0 : r
        Task {
            do {
                if rating == 1 { try await YTViewer.shared.like(id); notice = "Liked" }
                else if rating == -1 { try await YTViewer.shared.dislike(id); notice = "Disliked" }
            } catch {
                rating = was
                notice = error.localizedDescription
            }
        }
    }

    private func act(_ run: @escaping () async throws -> Void, _ done: String) {
        Task {
            do { try await run(); notice = done } catch { notice = error.localizedDescription }
        }
    }
}

/// All the comments, in a sheet over the video.
private struct YTCommentsSheet: View {
    let videoId: String
    let start: String?
    let count: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                YTCommentsSection(videoId: videoId, start: start, loaded: true)
                    .padding(RT.margin)
            }
            .background(RT.bg)
            .navigationTitle(count.isEmpty ? "Comments" : "Comments · \(count)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(RT.bg, for: .navigationBar)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.tint(.white) } }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(RT.bg)
        .environment(\.colorScheme, .dark)
    }
}

/// The video with YouTube-style controls: tap to show them (and the timeline), double-tap a side to jump 10 s
/// (keep tapping that side for 20, 30, …), back and ahead 10 s buttons, quality and full screen. All of it
/// hides again after a few seconds of playing. Full screen uses the same, sideways, with X at the top right.
private struct YTPlayerView: View {
    let track: Track
    let width: CGFloat
    var onFullScreen: () -> Void
    /// Swiped down on the video: back to browsing, with the video floating over the app.
    var onSwipeDown: () -> Void = {}
    /// Full screen: the area to fill (the video sits in the middle of it), and how to close it.
    var area: CGSize? = nil
    var onClose: (() -> Void)? = nil
    @State private var controls = true
    @State private var drag: Double?
    /// Bumped by anything done on the controls, so they stay up a while longer.
    @State private var poke = 0
    // Double-tap jumps: the tap before, and a run of jumps on one side.
    @State private var lastTap: (time: Date, right: Bool)?
    @State private var streak: (right: Bool, total: Int, base: Double, until: Date)?
    @State private var pendingToggle: Task<Void, Never>?
    private var player: Player { .shared }
    private var fullScreen: Bool { area != nil }

    var body: some View {
        let size = area ?? CGSize(width: width, height: width * 9 / 16)
        ZStack {
            Color.black
            EpisodeVideoView(track: track, width: width, fullScreen: fullScreen, buttons: false)
            // Taps and swipes anywhere on it.
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(coordinateSpace: .local) { p in tapped(at: p, width: size.width) }
                .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { v in
                    if v.translation.height > 70 || v.predictedEndTranslation.height > 200, abs(v.translation.width) < v.translation.height {
                        if let onClose { onClose() } else { onSwipeDown() }
                    }
                })
            if let s = streak {
                jumpBubble(right: s.right, seconds: s.total, size: size)
            }
            if controls {
                Color.black.opacity(0.5).allowsHitTesting(false)
                // Previous, play/pause, next (double-tap a side still jumps 10 s).
                HStack(spacing: fullScreen ? 96 : 64) {
                    iconButton("backward.end.fill", fullScreen ? 28 : 24) { player.skipToPrevious(); poke += 1 }
                        .accessibilityLabel("Previous")
                    iconButton(player.isPlaying ? "pause.fill" : "play.fill", fullScreen ? 46 : 40) {
                        player.togglePlay()
                        poke += 1
                    }
                    .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
                    iconButton("forward.end.fill", fullScreen ? 28 : 24) { player.next(); poke += 1 }
                        .accessibilityLabel("Next")
                }
                VStack(spacing: 0) {
                    HStack(spacing: 18) {
                        iconButton(fullScreen ? "xmark" : "chevron.down", 20) {
                            if let onClose { onClose() } else { onSwipeDown() }
                        }
                        .accessibilityLabel(fullScreen ? "Close full screen" : "Minimise")
                        Spacer()
                        RTAutoplaySwitch()
                            .simultaneousGesture(TapGesture().onEnded { poke += 1 })
                        RTAirPlayButton()
                            .frame(width: 30, height: 30)
                            .accessibilityLabel("AirPlay")
                        if VideoPiP.supported {
                            iconButton(VideoPiP.shared.active ? "pip.exit" : "pip.enter", 19) {
                                VideoPiP.shared.toggle()
                                poke += 1
                            }
                            .accessibilityLabel(VideoPiP.shared.active ? "Stop picture in picture" : "Picture in picture")
                        }
                        if player.webActive {
                            YTVideoSettingsMenu()
                                .simultaneousGesture(TapGesture().onEnded { poke += 1 })
                        } else {
                            VideoQualityMenu(track: track)
                                .simultaneousGesture(TapGesture().onEnded { poke += 1 })
                        }
                    }
                    .padding(.horizontal, fullScreen ? 28 : 14)
                    .padding(.top, fullScreen ? 16 : 8)
                    Spacer()
                    HStack {
                        (Text(timeText(drag ?? player.currentTime)).font(RT.font(fullScreen ? 15 : 13, .semibold))
                         + Text(" / \(timeText(player.duration))").font(RT.font(fullScreen ? 15 : 13)).foregroundColor(Color(white: 0.8)))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                        Spacer()
                        iconButton(fullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", 17) {
                            if let onClose { onClose() } else { onFullScreen() }
                        }
                        .accessibilityLabel(fullScreen ? "Exit full screen" : "Full screen")
                    }
                    .padding(.horizontal, fullScreen ? 28 : 14)
                    timeline(thin: false)
                        .padding(.horizontal, fullScreen ? 28 : 16)
                        .padding(.bottom, fullScreen ? 14 : 6)
                }
                .transition(.opacity)
            } else {
                VStack { Spacer(); timeline(thin: true) }
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .task(id: "\(controls)|\(player.isPlaying)|\(poke)|\(drag == nil)") {
            guard controls, player.isPlaying, drag == nil else { return }
            try? await Task.sleep(for: .seconds(3.5))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) { controls = false }
        }
    }

    /// One tap: the controls (a moment later, in case it's a double tap). Two quick taps on one side: jump
    /// 10 s that way; each tap on that side right after jumps 10 s more.
    private func tapped(at p: CGPoint, width: CGFloat) {
        let right = p.x > width / 2
        let now = Date()
        if let s = streak, s.right == right, now < s.until {
            step()
            return
        }
        if let l = lastTap, l.right == right, now.timeIntervalSince(l.time) < 0.3 {
            pendingToggle?.cancel()
            lastTap = nil
            streak = (right, 0, player.currentTime, now)
            step()
            return
        }
        lastTap = (now, right)
        pendingToggle?.cancel()
        pendingToggle = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { controls.toggle() }
        }
    }

    private func step() {
        guard var s = streak else { return }
        s.total += 10
        s.until = Date().addingTimeInterval(0.8)
        streak = s
        let target = s.right ? s.base + Double(s.total) : max(0, s.base - Double(s.total))
        player.seek(to: target, precise: false)
        let total = s.total
        Task {
            try? await Task.sleep(for: .seconds(0.85))
            if streak?.total == total { withAnimation(.easeOut(duration: 0.2)) { streak = nil } }
        }
    }

    private func jump(_ by: Double) {
        player.seek(to: max(0, player.currentTime + by), precise: false)
        poke += 1
    }

    /// "+30 s" on the side being tapped.
    private func jumpBubble(right: Bool, seconds: Int, size: CGSize) -> some View {
        HStack {
            if right { Spacer() }
            VStack(spacing: 4) {
                Image(systemName: right ? "forward.fill" : "backward.fill")
                    .font(.system(size: 18, weight: .bold))
                Text("\(right ? "+" : "−")\(seconds) s")
                    .font(.system(size: 14, weight: .bold).monospacedDigit())
            }
            .foregroundStyle(.white)
            .frame(width: size.width * 0.32, height: size.height)
            .background(.white.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: size.height / 2))
            if !right { Spacer() }
        }
        .allowsHitTesting(false)
        .transition(.opacity)
    }

    private func iconButton(_ icon: String, _ size: CGFloat, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: icon)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.35), radius: 4)
                .frame(minWidth: 36, minHeight: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// The SponsorBlock extension's colors, so the parts look the same everywhere.
    private func color(_ category: String) -> Color {
        switch category {
        case "sponsor": Color(red: 0, green: 0.83, blue: 0)
        case "selfpromo": Color(red: 1, green: 1, blue: 0)
        case "interaction": Color(red: 0.8, green: 0, blue: 1)
        case "intro": Color(red: 0, green: 1, blue: 1)
        case "outro": Color(red: 0.01, green: 0.01, blue: 0.93)
        default: Color(red: 1, green: 0.6, blue: 0)
        }
    }

    private func timeline(thin: Bool) -> some View {
        GeometryReader { geo in
            let w = geo.size.width
            let d = max(player.duration, 1)
            let fraction = min(1, max(0, (drag ?? player.currentTime) / d))
            let h: CGFloat = 3
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.3)).frame(height: h)
                Capsule().fill(RT.red).frame(width: w * fraction, height: h)
                if AppSettings.shared.skipSponsors {
                    ForEach(Array(player.shownSegments.enumerated()), id: \.offset) { _, s in
                        Rectangle()
                            .fill(color(s.category).opacity(0.9))
                            .frame(width: max(2, w * (min(s.range.upperBound, d) - s.range.lowerBound) / d), height: h)
                            .offset(x: w * s.range.lowerBound / d)
                    }
                }
                if !thin {
                    Circle().fill(RT.red).frame(width: 13, height: 13).offset(x: w * fraction - 6.5)
                }
            }
            .frame(height: geo.size.height)
            .contentShape(Rectangle())
            // While scrubbing: the frame at that moment above the finger.
            .overlay(alignment: .bottomLeading) {
                if let t = drag, !thin {
                    let pw: CGFloat = fullScreen ? 200 : 160
                    RTScrubPreview(videoId: track.id, time: t, duration: d, width: pw)
                        .offset(x: min(max(0, w * fraction - pw / 2), max(0, w - pw)), y: -(geo.size.height + 14))
                        .allowsHitTesting(false)
                }
            }
            // Its frames are fetched as the video opens, ready for the first scrub.
            .task(id: thin ? "" : track.id) { if !thin { await StoryboardCache.load(track.id) } }
            // Held still for a moment: the video itself jumps there, showing the exact frame.
            .task(id: drag) {
                guard let t = drag, !thin else { return }
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                player.seek(to: t)
            }
            .gesture(thin ? nil : DragGesture(minimumDistance: 0)
                .onChanged { v in drag = min(d, max(0, v.location.x / w * d)) }
                .onEnded { v in
                    player.seek(to: min(d, max(0, v.location.x / w * d)))
                    drag = nil
                    poke += 1
                })
        }
        .frame(height: thin ? 3 : 22)
        .accessibilityElement()
        .accessibilityLabel("Video position")
        .accessibilityValue("\(timeText(player.currentTime)) of \(timeText(player.duration))")
    }
}

/// The frame at a moment of the video (from YouTube's storyboard), shown above the timeline while scrubbing.
private struct RTScrubPreview: View {
    let videoId: String
    let time: Double
    let duration: Double
    var width: CGFloat
    @State private var image: CGImage?
    @State private var loaded: YTStoryboard?

    var body: some View {
        let board = loaded ?? (StoryboardCache.boards[videoId] ?? nil)
        let ratio = board.map { CGFloat($0.height) / CGFloat($0.width) } ?? 9 / 16
        let frame = board?.frame(at: time, duration: duration)
        ZStack {
            Color.black.opacity(0.7)
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
            }
        }
        .frame(width: width, height: width * ratio)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(.white, lineWidth: 1.5))
        .overlay(alignment: .bottom) {
            Text(timeText(time))
                .font(RT.font(13, .bold))
                .monospacedDigit()
                .foregroundStyle(.white)
                .shadow(color: .black, radius: 3)
                .padding(.bottom, 4)
        }
        .task(id: videoId) {
            await StoryboardCache.load(videoId)
            loaded = StoryboardCache.boards[videoId] ?? nil
        }
        .task(id: frame.map { "\($0.url)|\($0.rect.minX)|\($0.rect.minY)" } ?? "") {
            guard let frame, let sheet = await StoryboardCache.sheet(frame.url) else { return }
            // Kept until the next one is ready (no flicker while moving).
            if let cut = sheet.cropping(to: frame.rect) { image = cut }
        }
    }
}

/// Storyboards and their sheets, kept while the app runs.
@MainActor
private enum StoryboardCache {
    /// nil inside: asked, and YouTube has none.
    static var boards: [String: YTStoryboard?] = [:]
    private static var sheets: [URL: CGImage] = [:]
    private static var order: [URL] = []

    static func load(_ id: String) async {
        guard boards[id] == nil else { return }
        boards[id] = .some(nil)
        let board = await YTViewer.shared.storyboard(id)
        // Stopped halfway: asked again next time.
        if Task.isCancelled && board == nil { boards[id] = nil; return }
        boards[id] = .some(board)
    }

    static func sheet(_ url: URL) async -> CGImage? {
        if let s = sheets[url] { return s }
        guard let (data, _) = try? await URLSession.shared.data(from: url),
              let image = UIImage(data: data)?.cgImage else { return nil }
        sheets[url] = image
        order.append(url)
        if order.count > 24 { sheets[order.removeFirst()] = nil }
        return image
    }
}

// MARK: Comments

private struct YTCommentsSection: View {
    let videoId: String
    let start: String?
    let loaded: Bool
    @State private var newest = false
    @State private var newestToken: String?
    @State private var postParams: String?
    @State private var list: [YTComment]?
    @State private var more: String?
    @State private var error: String?
    @State private var draft = ""
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                sortChip("Top", !newest) { newest = false }
                if newestToken != nil { sortChip("Newest", newest) { newest = true } }
            }
            if postParams != nil {
                HStack {
                    TextField("Add a comment…", text: $draft, axis: .vertical)
                        .lineLimit(1...4)
                        .textFieldStyle(.roundedBorder)
                    if !draft.trimmingCharacters(in: .whitespaces).isEmpty {
                        Button { post() } label: { Image(systemName: "paperplane.fill").foregroundStyle(Color.ytRed) }
                            .disabled(busy)
                            .accessibilityLabel("Comment")
                    }
                }
            }
            if let list {
                if list.isEmpty { Text(error ?? "No comments.").font(.system(size: 13)).foregroundStyle(Theme.muted) }
                ForEach(list) { CommentRow(comment: $0) }
                if let more, !list.isEmpty {
                    Button("More comments") { Task { await loadMore(more) } }
                        .font(.system(size: 13, weight: .semibold))
                }
            } else if loaded {
                ProgressView()
            }
        }
        .task(id: "\(start ?? "")|\(newest)") { await load() }
    }

    private func sortChip(_ label: String, _ on: Bool, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(label)
                .font(RT.font(12, .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(height: 28)
                .background(on ? RT.red : RT.button, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func load() async {
        guard let token = newest ? newestToken : start else {
            if loaded { list = [] }
            return
        }
        list = nil
        do {
            let page = try await YTViewer.shared.comments(token)
            list = page.comments
            more = page.more
            if let n = page.newest { newestToken = n }
            if let p = page.postParams { postParams = p }
        } catch {
            self.error = error.localizedDescription
            list = []
        }
    }

    private func loadMore(_ token: String) async {
        guard let page = try? await YTViewer.shared.comments(token) else { return }
        list = (list ?? []) + page.comments
        more = page.more
    }

    private func post() {
        guard let params = postParams else { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        busy = true
        Task {
            if (try? await YTViewer.shared.postComment(params: params, text: text)) != nil {
                let a = YTViewer.shared.account
                list = [YTComment(id: "mine-\(Date().timeIntervalSince1970)", author: (a?.handle.isEmpty == false ? a?.handle : a?.name) ?? "You",
                                  authorAvatar: a?.avatar, authorChannelId: a?.channelId, text: text, published: "just now",
                                  likes: "", replies: 0, pinned: false, byCreator: false)] + (list ?? [])
                draft = ""
            }
            busy = false
        }
    }
}

private struct CommentRow: View {
    let comment: YTComment
    var isReply = false
    @State private var replies: [YTComment]?
    @State private var more: String?
    @State private var open = false
    @State private var loading = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            RTAvatar(url: comment.authorAvatar, name: comment.author, size: isReply ? 24 : 32)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if comment.pinned { Text("Pinned").font(RT.font(11, .bold)).foregroundStyle(RT.grey) }
                    Text(comment.author)
                        .font(RT.font(12, .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, comment.byCreator ? 6 : 0)
                        .background(comment.byCreator ? RT.button : .clear, in: Capsule())
                    Text(comment.published).font(RT.font(11)).foregroundStyle(RT.grey)
                }
                Text(comment.text).font(RT.font(14)).foregroundStyle(.white).textSelection(.enabled)
                HStack(spacing: 5) {
                    Image(systemName: "hand.thumbsup").font(.system(size: 11))
                    Text(comment.likes).font(RT.font(11))
                }
                .foregroundStyle(RT.grey)
                if !isReply, comment.replies > 0, comment.repliesToken != nil {
                    Button { toggle() } label: {
                        HStack(spacing: 5) {
                            Image(systemName: open ? "chevron.up" : "chevron.down").font(.system(size: 11, weight: .bold))
                            Text(open ? "Hide replies" : comment.replies == 1 ? "1 reply" : "\(comment.replies) replies")
                                .font(RT.font(13, .semibold))
                        }
                        .foregroundStyle(RT.red)
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                }
                if open {
                    VStack(alignment: .leading, spacing: 12) {
                        if let replies {
                            ForEach(replies) { CommentRow(comment: $0, isReply: true) }
                        }
                        if loading {
                            ProgressView().tint(.white)
                        } else if let more {
                            Button { Task { await load(more) } } label: {
                                Text("More replies").font(RT.font(13, .semibold)).foregroundStyle(RT.red)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.top, 6)
                }
            }
        }
    }

    private func toggle() {
        withAnimation(.easeOut(duration: 0.2)) { open.toggle() }
        if open, replies == nil, let token = comment.repliesToken { Task { await load(token) } }
    }

    private func load(_ token: String) async {
        loading = true
        defer { loading = false }
        guard let page = try? await YTViewer.shared.comments(token) else { return }
        replies = (replies ?? []) + page.comments
        more = page.more
    }
}

// MARK: The floating video

private struct StackNameKey: EnvironmentKey { static let defaultValue = "" }

extension EnvironmentValues {
    /// Which tab's pages these are (the watch page tells the app it's on screen, per tab).
    var stackName: String {
        get { self[StackNameKey.self] }
        set { self[StackNameKey.self] = newValue }
    }
}

/// The video playing, floating over the app while browsing (like YouTube's mini player): drag it anywhere,
/// pinch it or drag its corner to resize (from half the screen's width to all of it), tap it to go back to
/// the video, X to stop it.
struct YTPictureInPicture: View {
    let track: Track
    var open: () -> Void
    /// The corner it sits in (it snaps to the nearest one when let go).
    @State private var corner = Corner.bottomRight
    @State private var drag: CGSize = .zero
    @State private var width: CGFloat?
    @State private var resize: CGFloat = 0
    @State private var pinch: CGFloat = 1
    private var player: Player { .shared }
    private var ui: UIState { .shared }
    private var pictureReady: Bool {
        player.webActive ? YTWebPlayer.shared.ready && !YTWebPlayer.shared.ad : EpisodeVideo.shared.ready
    }

    var body: some View {
        GeometryReader { geo in
            let margin: CGFloat = 10
            let minW = geo.size.width * 0.5
            let maxW = geo.size.width - margin * 2
            let base = width ?? geo.size.width * 0.62
            let w = min(maxW, max(minW, (base - resize) * pinch))
            let h = w * 9 / 16
            let top = margin + h / 2
            let bottom = geo.size.height - ui.bottomInset - margin - h / 2
            let left = margin + w / 2
            let right = geo.size.width - margin - w / 2
            let home = CGPoint(x: corner.right ? right : left, y: corner.bottom ? bottom : top)
            let clamp = { (p: CGPoint) in
                CGPoint(x: min(geo.size.width - margin - w / 2, max(margin + w / 2, p.x)), y: min(bottom, max(top, p.y)))
            }
            let at = clamp(CGPoint(x: home.x + drag.width, y: home.y + drag.height))

            ZStack {
                Color.black
                PiPVideo()
                // Until the picture is there: its thumbnail and a spinner (not a black box).
                if !pictureReady || player.isLoading {
                    AsyncImage(url: track.artworkURL) { $0.resizable().scaledToFill() } placeholder: { Color.black }
                        .opacity(0.6)
                        .allowsHitTesting(false)
                }
                if player.isBuffering || player.isLoading || !pictureReady { ProgressView().tint(.white) }
            }
            .frame(width: w, height: h)
            .contentShape(Rectangle())
            .onTapGesture(perform: open)
            .overlay(alignment: .topTrailing) {
                Button { withAnimation(.easeOut(duration: 0.2)) { player.close() } } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(.black.opacity(0.6), in: Circle())
                }
                .buttonStyle(.plain)
                .padding(6)
                .accessibilityLabel("Close video")
            }
            .overlay(alignment: .bottomLeading) {
                Button { player.togglePlay() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 32, height: 32)
                        .background(.black.opacity(0.6), in: Circle())
                }
                .buttonStyle(.plain)
                .padding(6)
                .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            }
            .overlay(alignment: .topLeading) {
                // Drag the corner to make it bigger or smaller.
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(.black.opacity(0.6), in: Circle())
                    .padding(6)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(coordinateSpace: .global)
                        .onChanged { v in resize = (v.translation.width + v.translation.height) / 2 }
                        .onEnded { _ in
                            width = w
                            resize = 0
                        })
                    .accessibilityLabel("Resize")
            }
            .overlay(alignment: .bottom) {
                GeometryReader { bar in
                    Rectangle().fill(Color.ytRed)
                        .frame(width: bar.size.width * min(1, max(0, player.currentTime / max(player.duration, 1))))
                }
                .frame(height: 2)
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .shadow(color: .black.opacity(0.5), radius: 14, y: 6)
            .gesture(DragGesture()
                .onChanged { v in drag = v.translation }
                .onEnded { v in
                    // Where it was heading (a flick carries it), then the nearest corner.
                    let end = CGPoint(x: home.x + v.predictedEndTranslation.width, y: home.y + v.predictedEndTranslation.height)
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                        corner = Corner(right: end.x > geo.size.width / 2, bottom: end.y > (top + bottom) / 2)
                        drag = .zero
                    }
                })
            .simultaneousGesture(MagnifyGesture()
                .onChanged { v in pinch = v.magnification }
                .onEnded { _ in
                    width = w
                    pinch = 1
                })
            .position(at)
        }
        .ignoresSafeArea(.keyboard)
    }
}

/// The four corners the floating video snaps to.
private struct Corner: Equatable {
    var right: Bool
    var bottom: Bool
    static let bottomRight = Corner(right: true, bottom: true)
}

/// The picture itself (the same player as the watch page, nothing loads twice).
private struct PiPVideo: View {
    var body: some View {
        if Player.shared.webActive {
            YTWebVideo()
        } else {
            EpisodeVideoLayer()
                .onAppear { EpisodeVideo.shared.attach() }
                .onDisappear { EpisodeVideo.shared.detach() }
        }
    }
}

/// Full screen: the video and its controls turned sideways to fill the phone (X at the top right).
private struct YTFullScreen: View {
    let track: Track
    var close: () -> Void

    var body: some View {
        GeometryReader { geo in
            // The app turns to landscape for it (Orientation). Laid out for the screen as it is, so while it turns
            // the video grows from the phone's width to the full screen with the rotation.
            ZStack {
                Color.black
                YTPlayerView(track: track, width: min(geo.size.width, geo.size.height * 16 / 9), onFullScreen: {},
                             area: geo.size, onClose: close)
                    .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .ignoresSafeArea()
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onAppear { Orientation.enterFullScreen() }
        .onDisappear { Orientation.leaveFullScreen() }
    }
}


/// The video's settings, like YouTube's gear: quality, captions (a language, a translation, or off) and speed.
struct YTVideoSettingsMenu: View {
    @State private var showLog = false
    private var web: YTWebPlayer { .shared }
    private var player: Player { .shared }
    private static let speeds: [Double] = [0.25, 0.5, 0.75, 1, 1.25, 1.5, 1.75, 2]

    var body: some View {
        Menu {
            Menu {
                let offered = web.heights.isEmpty ? [1080, 720, 480, 360] : web.heights
                ForEach(offered.reversed(), id: \.self) { h in
                    Button { web.choose(h) } label: {
                        if h == web.height { Label(EpisodeVideoView.label(h), systemImage: "checkmark") } else { Text(EpisodeVideoView.label(h)) }
                    }
                }
            } label: {
                Label("Quality · \(web.height.map(EpisodeVideoView.label) ?? "Auto")", systemImage: "slider.horizontal.3")
            }
            captionsMenu
            Button { showLog = true } label: { Label("Playback log", systemImage: "list.bullet.rectangle") }
            Menu {
                ForEach(Self.speeds, id: \.self) { s in
                    Button { player.setVideoSpeed(s) } label: {
                        if s == player.videoSpeed { Label(Self.speedName(s), systemImage: "checkmark") } else { Text(Self.speedName(s)) }
                    }
                }
            } label: {
                Label("Playback speed · \(Self.speedName(player.videoSpeed))", systemImage: "gauge.with.dots.needle.50percent")
            }
        } label: {
            Image(systemName: "gearshape.fill")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.35), radius: 4)
                .frame(minWidth: 36, minHeight: 36)
                .contentShape(Rectangle())
        }
        .onAppear { if web.captions == nil || web.captions?.tracks.isEmpty == true { web.readCaptions() } }
        .accessibilityLabel("Video settings")
        .sheet(isPresented: $showLog) { PlaybackLogSheet() }
    }

    @ViewBuilder private var captionsMenu: some View {
        let c = web.captions
        Menu {
            Button { web.setCaptions(nil) } label: {
                if (c?.current ?? "").isEmpty { Label("Off", systemImage: "checkmark") } else { Text("Off") }
            }
            if let c, !c.tracks.isEmpty {
                ForEach(c.tracks, id: \.self) { t in
                    Button { web.setCaptions(t) } label: {
                        let name = t.kind == "asr" ? "\(t.name) (auto-generated)" : t.name
                        if c.current == t.code && c.translated.isEmpty { Label(name, systemImage: "checkmark") } else { Text(name) }
                    }
                }
                if !c.translations.isEmpty, let source = c.tracks.first(where: { $0.code == c.current }) ?? c.tracks.first(where: { $0.kind != "asr" }) ?? c.tracks.first {
                    Menu {
                        ForEach(c.translations, id: \.self) { l in
                            Button { web.setCaptions(source, translate: l.code) } label: {
                                if c.translated == l.code { Label(l.name, systemImage: "checkmark") } else { Text(l.name) }
                            }
                        }
                    } label: {
                        Label(c.translated.isEmpty ? "Auto-translate" : "Auto-translate · \(c.translations.first { $0.code == c.translated }?.name ?? c.translated)",
                              systemImage: "globe")
                    }
                }
            } else {
                Text(c == nil ? "Looking for captions…" : "No captions for this video")
            }
        } label: {
            Label("Captions · \(captionName(c))", systemImage: "captions.bubble")
        }
    }

    private func captionName(_ c: YTCaptions?) -> String {
        guard let c, !c.current.isEmpty else { return "Off" }
        if !c.translated.isEmpty { return c.translations.first { $0.code == c.translated }?.name ?? c.translated }
        return c.tracks.first { $0.code == c.current }?.name ?? c.current
    }

    private static func speedName(_ s: Double) -> String {
        s == 1 ? "Normal" : (s == s.rounded() ? String(format: "%.0f×", s) : String(format: "%g×", s))
    }
}


/// The Playback log: what happened while videos loaded and played, to copy and send.
struct PlaybackLogSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false
    private var log: PlaybackLog { .shared }

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(log.lines.isEmpty ? "Nothing yet. Play a video, then come back here." : log.text)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.white)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
            }
            .defaultScrollAnchor(.bottom)
            .background(RT.bg)
            .navigationTitle("Playback log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(copied ? "Copied" : "Copy") {
                        UIPasteboard.general.string = (Player.shared.streamInfo.map { "\($0.0): \($0.1)" } + ["", log.text]).joined(separator: "\n")
                        copied = true
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
