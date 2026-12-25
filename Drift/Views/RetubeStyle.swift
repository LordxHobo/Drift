import AVKit
import SwiftUI

/// The YouTube side's own look (the "ReTube" design): Saira lettering, Drift's red, rounded video cards,
/// a header with the play-bars logo, and a pill dock instead of the tab bar.
enum RT {
    static let bg = Color(red: 15 / 255, green: 15 / 255, blue: 15 / 255)
    static let card = Color(white: 28 / 255)
    static let button = Color(white: 38 / 255)
    static let field = Color(white: 36 / 255)
    static let dock = Color(white: 22 / 255)
    static let red = Color(red: 229 / 255, green: 56 / 255, blue: 59 / 255)
    static let outline = Color(red: 1, green: 0, blue: 0)
    static let grey = Color(white: 170 / 255)
    /// Space at the sides of cards and rows.
    static let margin: CGFloat = 16
    static let corner: CGFloat = 12

    enum Weight: String {
        case regular = "SairaRoman-Regular", medium = "SairaRoman-Medium", semibold = "SairaRoman-SemiBold", bold = "SairaRoman-Bold"
    }

    /// Saira at this size (falls back to the system font if it's missing).
    static func font(_ size: CGFloat, _ weight: Weight = .regular) -> Font {
        .custom(weight.rawValue, size: size)
    }
}

/// Drift's bars, stepped down to the right so they read as a play button.
struct RTLogo: View {
    var height: CGFloat = 23

    var body: some View {
        let s = height / 520
        HStack(alignment: .center, spacing: 36 * s) {
            ForEach([520.0, 384, 248, 120], id: \.self) { h in
                Capsule().fill(RT.red).frame(width: 96 * s, height: h * s)
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// The top of the YouTube side's pages: the logo on the left, search on the right.
struct RTHeader: View {
    var body: some View {
        HStack(spacing: 9) {
            RTLogo(height: 23)
            Text("RETUBE")
                .font(RT.font(19))
                .tracking(1.2)
                .foregroundStyle(.white)
            Spacer()
            NavigationLink(value: Route.ytSearch) {
                RTSearchIcon()
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Search")
        }
        .padding(.leading, 20)
        .padding(.trailing, 8)
        .frame(height: 30)
        // Sits close under the clock, like the design (centred at 200 px on a 3× screen).
        .padding(.top, -7)
        .padding(.bottom, 12)
    }
}

struct RTSearchIcon: View {
    var size: CGFloat = 21
    var body: some View {
        Image(systemName: "magnifyingglass")
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(.white)
    }
}

/// The dock: Subscriptions, Home and You, in a pill with a red outline.
struct RTDock: View {
    @Binding var tab: AppTab
    var reselect: (AppTab) -> Void

    var body: some View {
        HStack(spacing: 0) {
            item(.ytSubs, "Subscriptions") { RTSubscriptionsIcon().frame(width: 46, height: 40) }
            item(.ytHome, "Home") {
                Image(systemName: "house.fill").font(.system(size: 33, weight: .bold)).foregroundStyle(.white)
            }
            item(.ytLibrary, "You") { RTAvatar(url: YTViewer.shared.account?.avatar, name: YTViewer.shared.account?.name ?? "", size: 40) }
        }
        .frame(height: 58)
        .background(RT.dock, in: Capsule())
        .overlay(Capsule().stroke(RT.outline, lineWidth: 0.85))
        .padding(.leading, 16)
        .padding(.trailing, 20)
        // Its bottom edge sits a little into the home bar's strip (the line itself is hidden here).
        .padding(.bottom, -4)
    }

    private func item<Icon: View>(_ t: AppTab, _ label: String, @ViewBuilder _ icon: () -> Icon) -> some View {
        let selected = tab == t
        return Button {
            if selected { reselect(t) } else { tab = t }
        } label: {
            icon()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .bottom) {
                    if selected {
                        Capsule().fill(RT.red).frame(width: 16, height: 2).padding(.bottom, 3)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A rounded screen with a play button cut out, and two lines above it (videos from your channels).
struct RTSubscriptionsIcon: View {
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack(alignment: .top) {
                VStack(spacing: h * 0.06) {
                    Capsule().fill(.white).frame(width: w * 0.62, height: h * 0.05)
                    Capsule().fill(.white).frame(width: w * 0.8, height: h * 0.05)
                }
                Path { p in
                    let r = CGRect(x: 0, y: h * 0.18, width: w, height: h * 0.82)
                    p.addRoundedRect(in: r, cornerSize: CGSize(width: w * 0.18, height: w * 0.18))
                    let cx = w * 0.52, cy = r.midY, s = h * 0.2
                    p.move(to: CGPoint(x: cx - s * 0.75, y: cy - s))
                    p.addLine(to: CGPoint(x: cx + s, y: cy))
                    p.addLine(to: CGPoint(x: cx - s * 0.75, y: cy + s))
                    p.closeSubpath()
                }
                .fill(.white, style: FillStyle(eoFill: true))
            }
        }
        .accessibilityHidden(true)
    }
}

/// A channel's (or your) picture, or its first letter while there's none.
struct RTAvatar: View {
    let url: URL?
    var name: String = ""
    let size: CGFloat

    var body: some View {
        AsyncImage(url: url) { img in
            img.resizable().scaledToFill()
        } placeholder: {
            ZStack {
                RT.button
                Text(name.first.map { String($0).uppercased() } ?? "")
                    .font(RT.font(size * 0.42, .semibold))
                    .foregroundStyle(RT.grey)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }
}

/// A video's picture: rounded, with its length (or LIVE) in the corner.
struct RTThumb: View {
    let video: YTVideo
    var corner: CGFloat = RT.corner
    var small = false

    var body: some View {
        RT.card
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                AsyncImage(url: video.thumbnail) { img in img.resizable().scaledToFill() } placeholder: { Color.clear }
            }
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                if video.live || video.duration != nil {
                    Text(video.live ? "LIVE" : rtTime(video.duration ?? 0))
                        .font(RT.font(small ? 10 : 12, .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, small ? 5 : 6)
                        .frame(height: small ? 13 : 15)
                        .background(video.live ? RT.red : .black.opacity(0.6), in: Capsule())
                        .padding(small ? 6 : 10)
                }
            }
    }
}

func rtTime(_ s: Double) -> String {
    let t = Int(max(0, s))
    return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t % 3600 / 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
}

/// Three dots (a video's menu).
struct RTDots: View {
    var body: some View {
        VStack(spacing: 2.7) {
            ForEach(0..<3, id: \.self) { _ in Circle().fill(.white).frame(width: 5, height: 5) }
        }
        .frame(width: 30, height: 36, alignment: .top)
        .padding(.top, 2)
        .contentShape(Rectangle())
    }
}

/// A video in a feed: the picture, then the channel's picture, title, details and a ⋯ menu.
struct RTVideoCard: View {
    let video: YTVideo
    /// The list it's in (what plays after it).
    var list: [YTVideo] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Button(action: play) { RTThumb(video: video) }
                .buttonStyle(.plain)
            HStack(alignment: .top, spacing: 7) {
                channelPicture
                Button(action: play) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(video.title)
                            .font(RT.font(16, .bold))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text([video.channel, video.views, video.published].filter { !$0.isEmpty }.joined(separator: " • "))
                            .font(RT.font(12))
                            .foregroundStyle(RT.grey)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                RTVideoMenu(video: video) { RTDots() }
            }
        }
        .padding(.horizontal, RT.margin)
        .padding(.bottom, 24)
    }

    @ViewBuilder private var channelPicture: some View {
        let pic = RTAvatar(url: YTViewer.shared.avatar(for: video), name: video.channel, size: 33)
        if let id = video.channelId {
            NavigationLink(value: Route.ytChannel(id)) { pic }.buttonStyle(.plain)
        } else {
            pic
        }
    }

    private func play() {
        playVideo(video, after: Array(list.drop { $0.id != video.id }.dropFirst()))
    }
}

/// What a video's ⋯ offers: Watch later, download, share, its channel.
struct RTVideoMenu<Content: View>: View {
    let video: YTVideo
    @ViewBuilder var label: Content
    @Environment(\.ytListRemoval) private var removal

    var body: some View {
        Menu {
            Button { Task { try? await YTViewer.shared.watchLater(video.id) } } label: {
                Label("Save to Watch later", systemImage: "clock")
            }
            Button { UIState.shared.saveVideo = YTSaveTarget(id: video.id, title: video.title) } label: {
                Label("Save to playlist", systemImage: "text.badge.plus")
            }
            if let removal {
                Button(role: .destructive) { removal.remove(video.id) } label: {
                    Label("Remove from \(removal.title)", systemImage: "minus.circle")
                }
            }
            Button { DownloadManager.shared.download(video.track) } label: {
                Label("Download", systemImage: "arrow.down.circle")
            }
            ShareLink(item: URL(string: "https://www.youtube.com/watch?v=\(video.id)")!) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
            if SocialStore.shared.me != nil {
                Button { UIState.shared.sendTrack = video.track } label: {
                    Label("Send to a friend", systemImage: "paperplane")
                }
            }
        } label: {
            label
        }
        .accessibilityLabel("More for \(video.title)")
    }
}

/// The list a video card is in, when a video can be taken out of it (Watch later, Liked videos).
struct YTListRemoval {
    let title: String
    let remove: @MainActor (String) -> Void
}

private struct YTListRemovalKey: EnvironmentKey {
    static let defaultValue: YTListRemoval? = nil
}

extension EnvironmentValues {
    var ytListRemoval: YTListRemoval? {
        get { self[YTListRemovalKey.self] }
        set { self[YTListRemovalKey.self] = newValue }
    }
}

/// Save to playlists: each of your playlists with a tick when the video is in it (tap to add or take out),
/// and a new playlist.
struct YTSaveSheet: View {
    let video: YTSaveTarget
    @Environment(\.dismiss) private var dismiss
    @State private var options: [YTPlaylistOption]?
    @State private var error: String?
    @State private var busy: Set<String> = []
    @State private var creating = false
    @State private var newTitle = ""
    @State private var newPrivacy = "PRIVATE"
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Save to…").font(RT.font(18, .bold)).foregroundStyle(.white)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 34, height: 34).background(RT.button, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }
            .padding(.horizontal, RT.margin)
            .padding(.top, 18)
            .padding(.bottom, 10)
            ScrollView {
                VStack(spacing: 0) {
                    if let options {
                        ForEach(options) { row($0) }
                    } else if let error {
                        Text(error).font(RT.font(14)).foregroundStyle(RT.grey).padding(30)
                    } else {
                        ProgressView().tint(.white).padding(40)
                    }
                    newPlaylist
                }
            }
        }
        .background(RT.bg)
        .presentationDetents([.medium, .large])
        .presentationBackground(RT.bg)
        .task {
            do { options = try await YTViewer.shared.playlistOptions(for: video.id) }
            catch { self.error = error.localizedDescription }
        }
    }

    private func row(_ p: YTPlaylistOption) -> some View {
        Button { toggle(p) } label: {
            HStack(spacing: 14) {
                Image(systemName: p.saved ? "checkmark.square.fill" : "square")
                    .font(.system(size: 22))
                    .foregroundStyle(p.saved ? RT.red : RT.grey)
                Text(p.title).font(RT.font(15, .semibold)).foregroundStyle(.white).lineLimit(1)
                Spacer()
                if busy.contains(p.id) {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: p.privacy == "PUBLIC" ? "globe" : p.privacy == "UNLISTED" ? "link" : "lock")
                        .font(.system(size: 14)).foregroundStyle(RT.grey)
                }
            }
            .padding(.horizontal, RT.margin)
            .frame(height: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busy.contains(p.id))
    }

    @ViewBuilder private var newPlaylist: some View {
        if creating {
            VStack(alignment: .leading, spacing: 12) {
                TextField("", text: $newTitle, prompt: Text("Playlist name").foregroundColor(RT.grey))
                    .font(RT.font(15))
                    .foregroundStyle(.white)
                    .focused($focused)
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                    .background(RT.field, in: RoundedRectangle(cornerRadius: RT.corner, style: .continuous))
                Picker("Privacy", selection: $newPrivacy) {
                    Text("Private").tag("PRIVATE")
                    Text("Unlisted").tag("UNLISTED")
                    Text("Public").tag("PUBLIC")
                }
                .pickerStyle(.segmented)
                Button { create() } label: {
                    Text("Create")
                        .font(RT.font(15, .bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(RT.red.opacity(newTitle.trimmingCharacters(in: .whitespaces).isEmpty ? 0.4 : 1),
                                    in: RoundedRectangle(cornerRadius: RT.corner, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(newTitle.trimmingCharacters(in: .whitespaces).isEmpty || busy.contains("new"))
            }
            .padding(RT.margin)
        } else {
            Button { creating = true; focused = true } label: {
                HStack(spacing: 14) {
                    Image(systemName: "plus").font(.system(size: 20, weight: .semibold)).foregroundStyle(.white).frame(width: 22)
                    Text("New playlist").font(RT.font(15, .semibold)).foregroundStyle(.white)
                    Spacer()
                }
                .padding(.horizontal, RT.margin)
                .frame(height: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func toggle(_ p: YTPlaylistOption) {
        guard let i = options?.firstIndex(of: p) else { return }
        busy.insert(p.id)
        Task {
            defer { busy.remove(p.id) }
            do {
                try await YTViewer.shared.setSaved(video.id, in: p.id, !p.saved)
                options?[i].saved.toggle()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func create() {
        let title = newTitle.trimmingCharacters(in: .whitespaces)
        busy.insert("new")
        Task {
            defer { busy.remove("new") }
            do {
                try await YTViewer.shared.createPlaylist(title, privacy: newPrivacy, with: video.id)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// A short video tile for sideways rows (History on the You tab).
struct RTSmallTile: View {
    let video: YTVideo
    var list: [YTVideo] = []

    var body: some View {
        Button {
            playVideo(video, after: Array(list.drop { $0.id != video.id }.dropFirst()))
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                RTThumb(video: video, corner: 10, small: true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(video.title)
                        .font(RT.font(12, .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(video.channel)
                        .font(RT.font(11))
                        .foregroundStyle(RT.grey)
                        .lineLimit(1)
                }
            }
            .frame(width: 160, alignment: .topLeading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A row of options to pick one of (Subscriptions' filters).
struct RTChips: View {
    let labels: [String]
    @Binding var selected: Int

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(labels.enumerated()), id: \.offset) { i, label in
                    Button { selected = i } label: {
                        Text(label)
                            .font(RT.font(12, .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .frame(height: 28)
                            .background(selected == i ? RT.red : RT.button, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected == i ? .isSelected : [])
                }
            }
            .padding(.horizontal, RT.margin)
        }
    }
}

/// A soft fade behind the clock and battery, so scrolling videos don't run into them.
struct RTTopFade: View {
    var body: some View {
        // Placed at the top of the safe area and stretched up under the clock.
        LinearGradient(stops: [.init(color: RT.bg, location: 0), .init(color: RT.bg, location: 0.75), .init(color: RT.bg.opacity(0), location: 1)],
                       startPoint: .top, endPoint: .bottom)
            .frame(height: 10)
            .ignoresSafeArea(edges: .top)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// AirPlay: the system's own button (picks a TV or speaker).
struct RTAirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = .white
        v.activeTintColor = UIColor(red: 229 / 255, green: 56 / 255, blue: 59 / 255, alpha: 1)
        v.prioritizesVideoDevices = true
        return v
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

/// YouTube's autoplay switch on the video: on, the next video starts by itself when this one ends.
struct RTAutoplaySwitch: View {
    private var settings: AppSettings { .shared }

    var body: some View {
        let on = settings.autoplayVideos
        Button {
            withAnimation(.easeOut(duration: 0.15)) { settings.autoplayVideos.toggle() }
        } label: {
            ZStack(alignment: on ? .trailing : .leading) {
                Capsule()
                    .fill(Color.white.opacity(on ? 0.55 : 0.3))
                    .frame(width: 34, height: 14)
                Circle()
                    .fill(on ? Color.white : Color(white: 0.85))
                    .frame(width: 20, height: 20)
                    .overlay(
                        Image(systemName: on ? "play.fill" : "pause.fill")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.black)
                    )
                    .shadow(color: .black.opacity(0.3), radius: 2)
            }
            .frame(width: 36, height: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Autoplay")
        .accessibilityValue(on ? "On" : "Off")
    }
}
