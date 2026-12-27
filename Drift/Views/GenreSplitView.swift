import SwiftUI

/// Split by genre: looks each song up, then a review where songs can move between genres or be left out,
/// then genre playlists in the Genres folder (an earlier split's playlists are updated; nothing else changes).
struct GenreSplitView: View {
    let source: String
    let tracks: [Track]
    @Environment(\.dismiss) private var dismiss
    @State private var splitter = GenreSplitter()
    /// Each song's genre (not in here: left out).
    @State private var assigned: [String: BroadGenre] = [:]
    @State private var made = 0
    private var accent: Color { AppSettings.shared.accent }

    var body: some View {
        NavigationStack {
            Group {
                switch splitter.phase {
                case .idle, .looking: looking
                case .review, .saving: review
                case .done: done
                case .failed(let message): Text(message).foregroundStyle(Theme.muted).padding(30)
                }
            }
            .background(Theme.bg)
            .foregroundStyle(Theme.text)
            .navigationTitle("Split by genre")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Theme.bg, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(splitter.phase == .done ? "Done" : "Cancel") { dismiss() }
                }
            }
        }
        .interactiveDismissDisabled(splitter.phase == .review)
        .task {
            guard splitter.phase == .idle else { return }
            await splitter.lookUp(tracks)
            for t in tracks where !t.isEpisode { assigned[t.id] = splitter.verdicts[t.id]?.winner }
        }
    }

    // MARK: Looking up

    private var looking: some View {
        VStack(spacing: 14) {
            Spacer()
            ProgressView(value: splitter.total > 0 ? Double(splitter.processed) / Double(splitter.total) : 0)
                .tint(accent)
                .frame(maxWidth: 260)
            Text("Looking up genres · \(splitter.processed) of \(splitter.total)")
                .font(.system(size: 15, weight: .semibold))
            Text("Each song is checked in Deezer and MusicBrainz. Songs looked up before are instant.")
                .font(.system(size: 13))
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding(24)
    }

    // MARK: Review

    private struct GenreGroup: Identifiable {
        let genre: BroadGenre
        let songs: [Track]
        var id: BroadGenre { genre }
    }

    private var groups: [GenreGroup] {
        let songs = tracks.filter { !$0.isEpisode }
        return BroadGenre.allCases.compactMap { g -> GenreGroup? in
            let list = songs.filter { assigned[$0.id] == g }
            return list.isEmpty ? nil : GenreGroup(genre: g, songs: list)
        }
        .sorted { $0.songs.count > $1.songs.count }
    }

    private var leftOut: [Track] {
        tracks.filter { !$0.isEpisode && assigned[$0.id] == nil }
    }

    private var review: some View {
        let existing = GenreSplitter.existing(source: source)
        let groups = self.groups
        return List {
            Section {
                Text("Check the genres, move songs with their menu, or leave them out. The playlists go in your **\(GenreSplitter.folderName)** folder; your other playlists aren't changed.")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.muted)
                    .listRowBackground(Color.clear)
            }
            ForEach(groups) { group in
                Section {
                    ForEach(group.songs) { row($0) }
                } header: {
                    header(group.genre, count: group.songs.count, updates: existing[group.genre] != nil)
                }
            }
            if !leftOut.isEmpty {
                Section {
                    ForEach(leftOut) { row($0) }
                } header: {
                    Text("Left out · \(leftOut.count)").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.muted)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .bottom) {
            let updates = groups.filter { existing[$0.genre] != nil }.count
            let creates = groups.count - updates
            Button {
                splitter.phase = .saving
                made = GenreSplitter.save(source: source, groups: Dictionary(uniqueKeysWithValues: groups.map { ($0.genre, $0.songs) }))
                splitter.phase = .done
            } label: {
                Text(buttonTitle(creates: creates, updates: updates))
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Theme.onAccent)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(accent.opacity(groups.isEmpty ? 0.4 : 1), in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(groups.isEmpty || splitter.phase == .saving)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .background(Theme.bg)
        }
    }

    private func buttonTitle(creates: Int, updates: Int) -> String {
        func n(_ k: Int) -> String { k == 1 ? "1 playlist" : "\(k) playlists" }
        switch (creates, updates) {
        case (0, 0): return "Nothing to make"
        case (_, 0): return "Create \(n(creates))"
        case (0, _): return "Update \(n(updates))"
        default: return "Create \(creates), update \(updates)"
        }
    }

    private func header(_ g: BroadGenre, count: Int, updates: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: g.symbol).foregroundStyle(accent)
            Text("\(g.rawValue) · \(count)").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.text)
            if updates {
                Text("updates").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.muted)
            }
            Spacer()
            Menu {
                Button(role: .destructive) {
                    for t in tracks where assigned[t.id] == g { assigned[t.id] = nil }
                } label: { Label("Leave all out", systemImage: "minus.circle") }
            } label: {
                Image(systemName: "ellipsis").foregroundStyle(Theme.muted).frame(width: 30, height: 24)
            }
        }
        .textCase(nil)
    }

    private func row(_ t: Track) -> some View {
        let v = splitter.verdicts[t.id]
        let current = assigned[t.id]
        return Menu {
            Picker("Genre", selection: Binding<BroadGenre?>(get: { current }, set: { assigned[t.id] = $0 })) {
                ForEach(BroadGenre.allCases) { g in Label(g.rawValue, systemImage: g.symbol).tag(Optional(g)) }
                Label("Leave out", systemImage: "minus.circle").tag(BroadGenre?.none)
            }
        } label: {
            HStack(spacing: 12) {
                AsyncImage(url: t.artwork(size: 120)) { $0.resizable().scaledToFill() } placeholder: { Theme.surface2 }
                    .frame(width: 42, height: 42)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.title).font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
                    Text(t.artist).font(.system(size: 13)).foregroundStyle(Theme.muted).lineLimit(1)
                    if let v, v.disputed, let d = v.deezer, let m = v.musicBrainz {
                        Text("Deezer: \(d.rawValue) · MusicBrainz: \(m.rawValue)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.orange)
                            .lineLimit(1)
                    } else if v == nil {
                        Text("Neither source knew this one")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Theme.muted)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 12)).foregroundStyle(Theme.muted)
            }
            .contentShape(Rectangle())
        }
        .listRowBackground(Theme.surface)
    }

    // MARK: Done

    private var done: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "checkmark.circle.fill").font(.system(size: 54)).foregroundStyle(accent)
            Text(made == 1 ? "1 genre playlist ready" : "\(made) genre playlists ready")
                .font(.system(size: 18, weight: .bold))
            Text("They're in your \(GenreSplitter.folderName) folder, named “\(source) · Genre”. Split again any time to update them.")
                .font(.system(size: 14))
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding(24)
    }
}
