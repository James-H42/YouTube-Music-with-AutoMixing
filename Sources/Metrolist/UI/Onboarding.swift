import SwiftUI

/// Which first-run sheet to show: Welcome on a new install, What's New after a major or
/// minor update (unless turned off), nothing otherwise.
enum Onboarding {
    enum Sheet: String, Identifiable {
        case welcome, whatsNew
        var id: String { rawValue }
    }

    static func sheet(lastSeen: String?, current: String, showWhatsNew: Bool, hasData: Bool) -> Sheet? {
        guard let lastSeen else { return hasData ? (showWhatsNew ? .whatsNew : nil) : .welcome }
        return showWhatsNew && newer(current, than: lastSeen) ? .whatsNew : nil
    }

    static func newer(_ a: String, than b: String) -> Bool {
        let x = majorMinor(a), y = majorMinor(b)
        return x[0] != y[0] ? x[0] > y[0] : x[1] > y[1]
    }

    /// "3.0.1" → [3, 0].
    static func majorMinor(_ version: String) -> [Int] {
        let parts = version.trimmingCharacters(in: CharacterSet(charactersIn: "v")).split(separator: ".").map { Int($0) ?? 0 }
        return [parts.first ?? 0, parts.count > 1 ? parts[1] : 0]
    }

    /// Decided once per launch, never in command-line checks or window tests.
    @MainActor
    static func atLaunch() -> Sheet? {
        guard !CommandLine.arguments.dropFirst().contains(where: { $0.hasPrefix("--") }) else { return nil }
        if WindowTest.isEnabled { return ProcessInfo.processInfo.environment["METROLIST_WINDOWTEST_SHEET"].flatMap(Sheet.init(rawValue:)) }
        let defaults = AppPaths.settings
        let hasData = FileManager.default.fileExists(atPath: AppPaths.library.path)
        let sheet = sheet(lastSeen: defaults.string(forKey: "lastSeenVersion"), current: AppIdentity.version,
                          showWhatsNew: AppModel.shared.settings.showWhatsNew, hasData: hasData)
        defaults.set(AppIdentity.version, forKey: "lastSeenVersion")
        return sheet
    }

    /// Shown when GitHub can't be reached.
    static let bundledNotes = """
    **Local Music.** Add folders of your own files (FLAC, ALAC, WAV, AIFF, MP3, AAC, Ogg Opus, E-AC-3). Albums you also stream get a version menu, Hi-Res Lossless and Dolby Atmos badges, and tracks missing from your copy play streamed. Albums that aren't on YouTube Music appear on the artist's page.

    **Lyrics, restyled.** Apple Music style word lift and glow, three-dot breaks, distance blur, songwriter credits and all sources asked at once, with an option to always show background vocals.

    **Karaoke.** Turn the vocals down, or off, on any song with the stem model.

    **Concerts.** Much faster, from your cache at once, with Songkick listings alongside MusicBrainz.

    **Library.** Recently Played and Most Played sorts, Liked and Downloaded filters, a searchable playlist picker, scheduled backups, Dock progress, resume on launch and skipping songs YouTube Music labels as AI-generated.

    **Lighter.** AutoMix and playback use less power, and animated artwork pauses when hidden or in Low Power Mode.
    """

    /// The release notes for this version from the repository's GitHub releases (read-only).
    static func releaseNotes() async -> String? {
        guard let url = URL(string: "https://api.github.com/repos/James-H42/YouTube-Music-with-AutoMixing/releases?per_page=10") else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue(AppIdentity.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await URLSession.shared.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200,
              let releases = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return nil }
        return notes(in: releases, version: AppIdentity.version)
    }

    static func notes(in releases: [[String: Any]], version: String) -> String? {
        let wanted = majorMinor(version)
        let release = releases.first { ($0["draft"] as? Bool) != true && majorMinor($0["tag_name"] as? String ?? "") == wanted }
        guard let body = release?["body"] as? String, !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return body
    }
}

struct WelcomeSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @ViewState private var page = 0
    private let pages = 5

    var body: some View {
        @Bindable var settings = model.settings
        VStack(spacing: 0) {
            Group {
                switch page {
                case 0:
                    step("music.note.house", "Welcome to Metrolist+",
                         "YouTube Music on your Mac, with AutoMix transitions, synced lyrics, your own music files and concerts near you.")
                case 1:
                    step("person.crop.circle", "Your YouTube Music Account",
                         "Signing in is optional. It brings your playlists, likes and a personal Home. You can sign in now or later in Settings › Account.") {
                        if model.account.isSignedIn {
                            Label("Signed in", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        } else {
                            SettingsLink { Text("Open Account Settings…") }
                        }
                    }
                case 2:
                    step("wand.and.rays", "AutoMix",
                         "Songs blend into each other like a DJ set: matched tempo, aligned beats and, with the stem model, vocals that never clash. Music videos always play straight through.") {
                        Toggle("Use AutoMix", isOn: $settings.autoMix).toggleStyle(.switch).fixedSize()
                    }
                case 3:
                    step("internaldrive", "Your Own Music",
                         "Add folders of music files and they play alongside YouTube Music, in lossless, Hi-Res and Dolby Atmos. Files are only read, never changed.") {
                        Button("Add a Folder…") { LocalMusicSettings.chooseFolder() }
                        if !LocalLibrary.shared.folders.isEmpty {
                            Text("\(LocalLibrary.shared.folders.count) folder\(LocalLibrary.shared.folders.count == 1 ? "" : "s") added").foregroundStyle(.secondary)
                        }
                    }
                default:
                    step("ticket", "Concerts Near You",
                         "Concerts lists upcoming shows by the artists you play most. Choose your town on the Concerts page whenever you like.")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 40)
            HStack {
                HStack(spacing: 6) {
                    ForEach(0 ..< pages, id: \.self) { index in
                        Circle().fill(index == page ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary)).frame(width: 7, height: 7)
                    }
                }
                .accessibilityLabel("Step \(page + 1) of \(pages)")
                Spacer()
                if page > 0 { Button("Back") { page -= 1 } }
                if page < pages - 1 {
                    Button("Continue") { page += 1 }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                } else {
                    Button("Start Listening") { dismiss() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                }
            }
            .padding(20)
        }
        .frame(width: 560, height: 420)
    }

    private func step(_ symbol: String, _ title: String, _ text: String, @ViewBuilder extra: () -> some View = { EmptyView() }) -> some View {
        VStack(spacing: 16) {
            Image(systemName: symbol).font(.system(size: 52, weight: .regular)).foregroundStyle(.tint).padding(.bottom, 4)
            Text(title).font(.largeTitle.bold()).multilineTextAlignment(.center)
            Text(text).font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            extra().padding(.top, 6)
        }
    }
}

struct WhatsNewSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @ViewState private var notes: String?
    @ViewState private var loaded = false

    var body: some View {
        @Bindable var settings = model.settings
        VStack(alignment: .leading, spacing: 16) {
            Text("What's New in Metrolist+ \(AppIdentity.version)").font(.largeTitle.bold())
            ScrollView {
                Text(Self.attributed(notes ?? Onboarding.bundledNotes))
                    .font(.body)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .overlay { if !loaded { ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing) } }
            Text(notes == nil && loaded ? "These notes came with the app; the full release notes are on GitHub." : "From this release on GitHub.")
                .font(.caption).foregroundStyle(.tertiary)
            HStack {
                Toggle("Show What's New after updates", isOn: $settings.showWhatsNew)
                Spacer()
                Link("Release Notes on GitHub", destination: URL(string: "https://github.com/James-H42/YouTube-Music-with-AutoMixing/releases")!)
                Button("Continue") { dismiss() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }
        .padding(28)
        .frame(width: 600, height: 520)
        .task {
            notes = await Onboarding.releaseNotes()
            loaded = true
        }
    }

    static func attributed(_ markdown: String) -> AttributedString {
        (try? AttributedString(markdown: markdown, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(markdown)
    }
}
