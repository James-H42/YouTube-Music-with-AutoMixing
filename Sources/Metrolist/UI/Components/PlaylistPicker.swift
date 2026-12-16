import SwiftUI

enum PlaylistPicker {
    /// The listener's playlists with those already holding all of `songs` first (each group in
    /// its own order), as Metrolist's picker lists them.
    static func ordered(_ playlists: [LocalPlaylist], for songs: [Song]) -> [LocalPlaylist] {
        let ids = songs.map(\.id)
        let holding = playlists.filter { playlist in !ids.isEmpty && ids.allSatisfy(playlist.songIds.contains) }
        let holdingIds = Set(holding.map(\.id))
        return holding + playlists.filter { !holdingIds.contains($0.id) }
    }

    /// Playlists whose name contains the search text (all when it is empty).
    static func matching(_ playlists: [LocalPlaylist], _ text: String) -> [LocalPlaylist] {
        let query = text.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return playlists }
        return playlists.filter { $0.name.localizedStandardContains(query) }
    }
}

/// Choosing a playlist for one or more songs, with a search field. Playlists that already
/// hold the songs come first, marked; choosing one adds only what it doesn't have yet.
struct PlaylistPickerSheet: View {
    let songs: [Song]
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @ViewState private var search = ""
    @FocusState private var searching: Bool

    var body: some View {
        let playlists = PlaylistPicker.matching(PlaylistPicker.ordered(model.library.playlists, for: songs), search)
        VStack(alignment: .leading, spacing: 12) {
            Text(songs.count == 1 ? "Add “\(songs[0].title)” to a Playlist" : "Add \(songs.count) Songs to a Playlist")
                .font(.title3.bold())
                .lineLimit(2)
            TextField("Search Playlists", text: $search)
                .textFieldStyle(.roundedBorder)
                .focused($searching)
            List {
                Button {
                    let playlist = model.library.createPlaylist(name: search.isEmpty ? (songs.first?.title ?? "New Playlist") : search, songs: songs)
                    model.sidebar = .localPlaylist(playlist.id)
                    dismiss()
                } label: {
                    Label(search.isEmpty ? "New Playlist" : "New Playlist “\(search)”", systemImage: "plus")
                }
                ForEach(playlists) { playlist in
                    let holds = songs.allSatisfy { playlist.songIds.contains($0.id) }
                    Button {
                        model.library.add(songs, toPlaylist: playlist.id)
                        dismiss()
                    } label: {
                        HStack {
                            Label(playlist.name, systemImage: "music.note.list")
                            Spacer()
                            if holds {
                                Label("Added", systemImage: "checkmark").labelStyle(.titleAndIcon).foregroundStyle(.secondary).font(.callout)
                            } else {
                                Text("\(playlist.songIds.count) songs").foregroundStyle(.secondary).font(.callout)
                            }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(minHeight: 260)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 420, height: 460)
        .onAppear { searching = true }
    }
}
