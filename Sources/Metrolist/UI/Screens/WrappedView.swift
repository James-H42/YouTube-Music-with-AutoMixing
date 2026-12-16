import SwiftUI

/// "Your 2027 in Music": the year's listening on this Mac, plus what the account's YouTube
/// Music sources add when signed in (marked "From YouTube Music"). It draws only what
/// `Wrapped.figures`, `Wrapped.rankings` and `WrappedAccount` produce: to change what is shown,
/// change those, not this view.
struct WrappedView: View {
    let year: Int
    @Environment(AppModel.self) private var model
    @ViewState private var account = WrappedAccountData()
    @ViewState private var loadingAccount = false

    var body: some View {
        let wrapped = Wrapped.make(year: year, log: ListeningLog.shared.year(year), song: { model.library.song($0) }, account: account)
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Your \(String(year)) in Music").font(.largeTitle.bold())
                    Text("Worked out on this Mac from what you played in Metrolist+. Nothing is sent anywhere.")
                        .foregroundStyle(.secondary)
                }
                if wrapped.isEmpty && !loadingAccount {
                    ContentUnavailableView("Nothing Played Yet", systemImage: "chart.bar", description: Text("Songs you play this year appear here."))
                } else {
                    figures(wrapped.figures)
                    ForEach(wrapped.rankings) { list($0) }
                    if !wrapped.fromAccount.isEmpty { accountSection(wrapped.fromAccount) }
                }
            }
            .padding(24)
            .frame(maxWidth: 820, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Wrapped \(String(year))")
        .task {
            guard model.account.isSignedIn, account.isEmpty else { return }
            loadingAccount = true
            account = await WrappedAccount.load(year: year)
            loadingAccount = false
        }
    }

    private func figures(_ figures: [Wrapped.Figure]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 12)], spacing: 12) {
            ForEach(figures) { figure($0) }
        }
    }

    private func figure(_ figure: Wrapped.Figure) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: figure.symbol).font(.title3).foregroundStyle(.tint)
            Text(figure.value).font(.title.bold()).lineLimit(1).minimumScaleFactor(0.6)
            Text(figure.caption).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            if figure.source == .youTubeMusic { Text("From YouTube Music").font(.caption).foregroundStyle(.tertiary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 14))
    }

    private func list(_ ranking: Wrapped.Ranking) -> some View {
        let entries = ranking.entries, songs = ranking.playable
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(ranking.title).font(.title2.bold())
                if ranking.source == .youTubeMusic { Text("From YouTube Music").foregroundStyle(.secondary) }
            }
            ForEach(Array(entries.enumerated()), id: \.element.id) { rank, entry in
                HStack(spacing: 12) {
                    Text("\(rank + 1)").font(.title3.bold().monospacedDigit()).foregroundStyle(.secondary).frame(width: 28, alignment: .trailing)
                    ArtworkView(url: entry.thumbnail, size: 44, cornerRadius: songs ? 6 : 6)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.title).font(.body.weight(.medium)).lineLimit(1)
                        if !entry.subtitle.isEmpty { Text(entry.subtitle).font(.callout).foregroundStyle(.secondary).lineLimit(1) }
                    }
                    Spacer()
                    if entry.plays > 0 {
                        Text("\(entry.plays) \(entry.plays == 1 ? "play" : "plays") · \(entry.minutes) min").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                .contentShape(.rect)
                .onTapGesture(count: 2) {
                    if songs, let song = entry.song { model.player.play([song], startAt: 0) }
                }
            }
            if songs {
                let playable = entries.compactMap(\.song)
                if !playable.isEmpty {
                    Button("Play Top Songs", systemImage: "play.fill") { model.player.play(playable, startAt: 0) }
                        .buttonStyle(.glassProminent)
                        .padding(.top, 4)
                }
            }
        }
    }

    private func accountSection(_ songs: [Song]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("From YouTube Music").font(.title2.bold())
                Text("\(songs.count) more \(songs.count == 1 ? "song" : "songs") in your account's history").foregroundStyle(.secondary)
            }
            Text("Played on other devices or before you used Metrolist+. YouTube Music doesn't say how often or exactly when, so these aren't counted in the figures above.")
                .font(.callout).foregroundStyle(.secondary)
            ScrollView(.horizontal) {
                LazyHStack(spacing: 12) {
                    ForEach(songs.prefix(30)) { song in
                        VStack(alignment: .leading, spacing: 4) {
                            ArtworkView(url: song.thumbnail, size: 120, cornerRadius: 8)
                            Text(song.title).font(.callout.weight(.medium)).lineLimit(1)
                            Text(song.artistText).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .frame(width: 120)
                        .onTapGesture(count: 2) { model.player.play([song], startAt: 0) }
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }

}

/// The Home banner, in `WrappedSchedule.homeMonths`.
struct WrappedBanner: View {
    let year: Int
    @Environment(AppModel.self) private var model

    var body: some View {
        Button { model.push(.wrapped(year)) } label: {
            HStack(spacing: 14) {
                Image(systemName: "sparkles").font(.title)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Your \(String(year)) in Music").font(.title3.bold())
                    Text("Your top songs, artists and albums of the year").foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
            }
            .padding(16)
            .background(.tint.opacity(0.15), in: .rect(cornerRadius: 16))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
        .padding(.top, 16)
    }
}
