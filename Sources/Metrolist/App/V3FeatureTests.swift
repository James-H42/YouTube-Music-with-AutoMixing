import AppKit
import Foundation

/// Offline checks for version 3.0, run as part of `--featuretest`.
@MainActor
enum V3FeatureTests {
    typealias Check = (Bool, String, @autoclosure () -> String) -> Void

    static func run(_ check: Check) {
        artistMatching(check)
        menuBarDefault(check)
        lyricLead(check)
        lyricSources(check)
        libraryFeatures(check)
        onboarding(check)
    }

    private static func onboarding(_ check: Check) {
        check(Onboarding.sheet(lastSeen: nil, current: "3.0", showWhatsNew: true, hasData: false) == .welcome, "A new install gets the Welcome sheet", "")
        check(Onboarding.sheet(lastSeen: nil, current: "3.0", showWhatsNew: true, hasData: true) == .whatsNew, "An update from 2.x (data, no version seen) gets What's New", "")
        check(Onboarding.sheet(lastSeen: "2.0.1", current: "3.0", showWhatsNew: true, hasData: true) == .whatsNew, "A major update shows What's New", "")
        check(Onboarding.sheet(lastSeen: "3.0", current: "3.0.1", showWhatsNew: true, hasData: true) == nil, "A patch update doesn't", "")
        check(Onboarding.sheet(lastSeen: "3.0", current: "3.1", showWhatsNew: true, hasData: true) == .whatsNew, "A minor update does", "")
        check(Onboarding.sheet(lastSeen: "2.0", current: "3.0", showWhatsNew: false, hasData: true) == nil, "Turned off, What's New never shows", "")
        check(Onboarding.sheet(lastSeen: "3.0", current: "3.0", showWhatsNew: true, hasData: true) == nil, "The same version shows nothing", "")
        check(Onboarding.newer("10.0", than: "9.9") && !Onboarding.newer("3.0", than: "3.0.5"), "Versions compare as numbers", "")
        let releases: [[String: Any]] = [["tag_name": "v3.0.1", "body": "Fixes", "draft": false], ["tag_name": "v3.0", "body": "Big release"], ["tag_name": "v2.0.1", "body": "Old"]]
        check(Onboarding.notes(in: releases, version: "3.0") == "Fixes", "What's New uses the newest release of this version", Onboarding.notes(in: releases, version: "3.0") ?? "none")
        check(Onboarding.notes(in: [["tag_name": "v3.0", "body": "  ", "draft": false]], version: "3.0") == nil && Onboarding.notes(in: [["tag_name": "v3.0", "body": "x", "draft": true]], version: "3.0") == nil,
              "Empty or draft notes fall back to the bundled ones", "")
        check(AppModel.shared.settings.showWhatsNew, "What's New is on by default", "")
    }

    /// Sorts, the playlist picker, the AI label, Wrapped, scheduled backups and Dock progress.
    private static func libraryFeatures(_ check: Check) {
        func song(_ id: String, _ title: String, _ artist: String, album: String? = nil, seconds: Int = 200) -> Song {
            Song(id: id, title: title, artists: [ArtistRef(name: artist, id: "UC" + artist)], album: album.map { AlbumRef(name: $0, id: "MPRE" + $0) }, duration: seconds)
        }
        let a = song("aaaaaaaaaaa", "Banana", "Zed", album: "One")
        let b = song("bbbbbbbbbbb", "apple", "Amy", album: "Two")
        let c = song("ccccccccccc", "Cherry", "Zed", album: "One")
        let counts = ["ccccccccccc": 5, "aaaaaaaaaaa": 2]
        check(SongSort.apply(.mostPlayed, to: [a, b, c], playCounts: counts).map(\.id) == [c.id, a.id, b.id], "Most Played puts the most-played song first, unplayed last",
              SongSort.apply(.mostPlayed, to: [a, b, c], playCounts: counts).map(\.title).joined(separator: ","))
        check(SongSort.apply(.title, to: [a, b, c], playCounts: [:]).map(\.title) == ["apple", "Banana", "Cherry"], "Title sort ignores case", "")
        check(SongSort.apply(.default, to: [c, a], playCounts: counts).map(\.id) == [c.id, a.id], "Default order is left alone", "")

        let now = Date()
        let lists = [
            LocalPlaylist(id: "p1", name: "Road Trip", songIds: [], createdAt: now),
            LocalPlaylist(id: "p2", name: "Focus", songIds: [a.id], createdAt: now),
            LocalPlaylist(id: "p3", name: "Gym", songIds: [a.id, b.id], createdAt: now),
        ]
        check(PlaylistPicker.ordered(lists, for: [a]).map(\.id) == ["p2", "p3", "p1"], "Playlists holding the song come first",
              PlaylistPicker.ordered(lists, for: [a]).map(\.id).joined(separator: ","))
        check(PlaylistPicker.ordered(lists, for: [a, b]).map(\.id) == ["p3", "p1", "p2"], "With several songs, only playlists holding all of them come first", "")
        check(PlaylistPicker.matching(lists, " road ").map(\.id) == ["p1"], "Playlist search matches part of the name, any case", "")
        check(PlaylistPicker.matching(lists, "").count == 3, "An empty search lists every playlist", "")

        let labelled = JSON([
            "currentVideoEndpoint": ["watchEndpoint": ["videoId": "aaaaaaaaaaa"]],
            "playerOverlays": ["playerOverlayRenderer": ["subtitleBadges": [["musicInlineBadgeRenderer": ["onTap": ["elementsCommand": ["x": [["urlEndpoint": ["url": "https://support.google.com/youtube/answer/15447836?hl=en"]]]]]]]]]],
        ] as [String: Any])
        let plain = JSON([
            "currentVideoEndpoint": ["watchEndpoint": ["videoId": "aaaaaaaaaaa"]],
            "playerOverlays": ["playerOverlayRenderer": ["subtitleBadges": [["musicInlineBadgeRenderer": ["onTap": ["urlEndpoint": ["url": "https://support.google.com/youtube/answer/123"]]]]]]],
        ] as [String: Any])
        let noBadges = JSON(["currentVideoEndpoint": ["watchEndpoint": ["videoId": "aaaaaaaaaaa"]], "playerOverlays": ["playerOverlayRenderer": [String: Any]()]] as [String: Any])
        check(AIMusicLabel.label(in: labelled, videoId: "aaaaaaaaaaa") == true, "A badge linking to YouTube's AI disclosure marks the song", "")
        check(AIMusicLabel.label(in: plain, videoId: "aaaaaaaaaaa") == false, "Another badge doesn't", "")
        check(AIMusicLabel.label(in: noBadges, videoId: "aaaaaaaaaaa") == false, "No badges: not labelled", "")
        check(AIMusicLabel.label(in: labelled, videoId: "bbbbbbbbbbb") == nil, "An answer for another video tells nothing", "")
        check(AppModel.shared.settings.hideAIMusic == false && AppModel.shared.settings.resumeOnLaunch == false && AppModel.shared.settings.dockProgress == false,
              "AI skipping, resume on launch and Dock progress are off by default", "")

        var log = ListeningLog.Year()
        for (id, plays, day, hour) in [("ccccccccccc", 5, "2026-03-01", 21), ("aaaaaaaaaaa", 2, "2026-03-02", 21), ("bbbbbbbbbbb", 1, "2026-03-04", 8)] {
            log.plays[id] = plays
            log.seconds[id] = Double(plays * 200)
            log.hours[hour] += plays
            log.days[day, default: 0] += Double(plays * 200)
        }
        let known = [a.id: a, b.id: b, c.id: c]
        let wrapped = Wrapped.make(year: 2026, log: log, song: { known[$0] }, account: WrappedAccountData(songs: [b, song("ddddddddddd", "Elsewhere", "Kim"), song("ddddddddddd", "Elsewhere", "Kim")]))
        check(wrapped.totalPlays == 8 && wrapped.minutes == 27, "Wrapped totals plays and minutes", "\(wrapped.totalPlays) plays, \(wrapped.minutes) min")
        check(wrapped.topSongs.first?.id == c.id, "Top song is the most played", wrapped.topSongs.first?.title ?? "none")
        check(wrapped.topArtists.first?.title == "Zed" && wrapped.topArtists.first?.plays == 7, "Top artist adds up their songs", "\(wrapped.topArtists.first?.title ?? "") \(wrapped.topArtists.first?.plays ?? 0)")
        check(wrapped.topAlbums.first?.title == "One", "Top album adds up its songs", wrapped.topAlbums.first?.title ?? "none")
        check(wrapped.peakHour == 21, "Peak hour is the hour with most plays", "\(wrapped.peakHour ?? -1)")
        check(wrapped.longestStreak == 2, "Streak counts consecutive days", "\(wrapped.longestStreak)")
        check(wrapped.biggestDay?.day == "2026-03-01", "Biggest day is the day with most minutes", wrapped.biggestDay?.day ?? "none")
        check(wrapped.fromAccount.map(\.id) == ["ddddddddddd"], "Account history adds only songs not played here, once each", wrapped.fromAccount.map(\.id).joined(separator: ","))
        check(Wrapped.make(year: 2026, log: ListeningLog.Year(), song: { _ in nil }).isEmpty, "An empty year is empty", "")
        // When Wrapped opens: 2026's is kept from users; each later year's opens at midnight on
        // 1 December, Home offers it until 31 January, and History keeps it until the next.
        let gregorian = WrappedSchedule.calendar
        func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0, _ sec: Int = 0) -> Date {
            gregorian.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min, second: sec))!
        }
        check(WrappedSchedule.latestOpenYear(now: at(2026, 12, 16)) == nil && WrappedSchedule.homeYear(now: at(2026, 12, 16)) == nil
              && !WrappedSchedule.isOpen(2026, now: at(2027, 6, 1)),
              "2026's Wrapped never opens", "")
        var calendarFailures: [String] = []
        for year in 2027 ... 2060 {
            let eve = at(year, 11, 30, 23, 59, 59), opening = at(year, 12, 1), lastJanuary = at(year + 1, 1, 31, 23, 59, 59), february = at(year + 1, 2, 1)
            let before = year == 2027 ? nil : year - 1
            if WrappedSchedule.isOpen(year, now: eve) || WrappedSchedule.latestOpenYear(now: eve) != before { calendarFailures.append("\(year) open early") }
            if WrappedSchedule.homeYear(now: eve) != nil { calendarFailures.append("\(year) on Home in November") }
            if !WrappedSchedule.isOpen(year, now: opening) || WrappedSchedule.homeYear(now: opening) != year || WrappedSchedule.latestOpenYear(now: opening) != year {
                calendarFailures.append("\(year) not open on 1 December")
            }
            if WrappedSchedule.homeYear(now: lastJanuary) != year { calendarFailures.append("\(year) off Home before February") }
            if WrappedSchedule.homeYear(now: february) != nil || WrappedSchedule.latestOpenYear(now: february) != year { calendarFailures.append("\(year) wrong after January") }
            if WrappedSchedule.isOpen(year + 1, now: february) { calendarFailures.append("\(year + 1) open in February") }
        }
        check(calendarFailures.isEmpty, "Every year from 2027 to 2060 opens on 1 December, is on Home until 31 January and stays in History", calendarFailures.prefix(4).joined(separator: "; "))
        // A Mac set to another calendar still counts Gregorian years.
        var japanese = Calendar(identifier: .japanese); japanese.timeZone = .current
        var buddhist = Calendar(identifier: .buddhist); buddhist.timeZone = .current
        let december2027 = at(2027, 12, 5, 12)
        check(japanese.component(.year, from: december2027) != 2027 && buddhist.component(.year, from: december2027) != 2027
              && WrappedSchedule.year(of: december2027) == 2027 && ListeningLog.dayKey(december2027) == "2027-12-05",
              "Years and days are Gregorian whatever calendar the Mac uses", "Japanese \(japanese.component(.year, from: december2027)), Buddhist \(buddhist.component(.year, from: december2027))")
        // The page is drawn from the tables, so a figure or list is one entry to add or drop.
        check(wrapped.figures.map(\.id) == ["minutes", "songs", "peak-hour", "streak", "biggest-day"] && wrapped.rankings.map(\.id) == ["songs", "artists", "albums"],
              "The page's figures and lists come from Wrapped's tables", wrapped.figures.map(\.id).joined(separator: ","))
        let quiet = Wrapped.make(year: 2027, log: ListeningLog.Year(), song: { _ in nil })
        check(quiet.figures.map(\.id) == ["minutes", "songs"] && quiet.rankings.isEmpty, "Figures with nothing to say and empty lists are left out", quiet.figures.map(\.id).joined(separator: ","))
        var extraAccount = WrappedAccountData()
        extraAccount.figures = [Wrapped.Figure(id: "account-minutes", symbol: "clock", value: "12,000", caption: "minutes on YouTube Music", source: .youTubeMusic)]
        extraAccount.rankings = [Wrapped.Ranking(id: "account-songs", title: "Top Songs on YouTube Music", entries: [wrapped.topSongs[0]], playable: true, source: .youTubeMusic),
                                 Wrapped.Ranking(id: "account-empty", title: "Empty", entries: [], playable: false, source: .youTubeMusic)]
        let withAccount = Wrapped.make(year: 2027, log: log, song: { known[$0] }, account: extraAccount)
        check(withAccount.figures.last?.id == "account-minutes" && withAccount.rankings.last?.id == "account-songs" && !withAccount.isEmpty,
              "An account source's figures and lists follow this Mac's, and its empty lists are dropped", withAccount.rankings.map(\.id).joined(separator: ","))
        // The account history parser, on a saved response and on a changed one.
        let row: [String: Any] = ["musicResponsiveListItemRenderer": [
            "playlistItemData": ["videoId": "eeeeeeeeeee"],
            "flexColumns": [["musicResponsiveListItemFlexColumnRenderer": ["text": ["runs": [["text": "History song"]]]]]],
        ]]
        let shelf: [String: Any] = ["musicShelfRenderer": ["title": ["runs": [["text": "Today"]]], "contents": [row]]]
        let sectionList: [String: Any] = ["sectionListRenderer": ["contents": [shelf]]]
        let historyPage = JSON(["contents": ["singleColumnBrowseResultsRenderer": ["tabs": [["tabRenderer": ["content": sectionList]]]]]] as [String: Any])
        let parsed = WrappedAccount.HistorySource().parse(historyPage, year: 2027)
        let changed = WrappedAccount.HistorySource().parse(JSON(["contents": ["somethingNewRenderer": ["items": [["unknown": true]]]]] as [String: Any]), year: 2027)
        check(parsed.songs.map(\.id) == ["eeeeeeeeeee"] && changed.isEmpty && WrappedAccount.sources.count >= 1,
              "Account history is read from its response, and a changed response gives nothing instead of failing", parsed.songs.map(\.id).joined(separator: ","))
        check(Wrapped.streak(["2025-12-31", "2026-01-01", "2026-01-02", "2026-01-05"]) == 3, "A streak runs across the new year", "")

        // Scheduled backups.
        let day: TimeInterval = 86_400
        check(!ScheduledBackup.isDue(schedule: .off, last: nil), "Off never backs up", "")
        check(ScheduledBackup.isDue(schedule: .daily, last: nil), "Never backed up: due", "")
        check(!ScheduledBackup.isDue(schedule: .daily, last: now.addingTimeInterval(-day / 2), now: now), "Daily: not due after half a day", "")
        check(ScheduledBackup.isDue(schedule: .daily, last: now.addingTimeInterval(-day), now: now), "Daily: due after a day", "")
        check(!ScheduledBackup.isDue(schedule: .weekly, last: now.addingTimeInterval(-3 * day), now: now), "Weekly: not due after three days", "")
        let folder = AppPaths.root.appendingPathComponent("backup-prune-check", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for stamp in ["2026-12-01", "2026-12-02", "2026-12-03", "2026-12-04"] {
            FileManager.default.createFile(atPath: folder.appendingPathComponent(ScheduledBackup.prefix + stamp + ".zip").path, contents: Data("x".utf8))
        }
        FileManager.default.createFile(atPath: folder.appendingPathComponent("My Own Backup.zip").path, contents: Data("x".utf8))
        ScheduledBackup.prune(folder, keep: 2)
        let left = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
        check(left == ["Metrolist+ Auto Backup 2026-12-03.zip", "Metrolist+ Auto Backup 2026-12-04.zip", "My Own Backup.zip"],
              "Pruning keeps the newest automatic backups and never touches other files", left.joined(separator: ", "))
        let written = ScheduledBackup.shared.backUp(into: folder)
        let entries = written.flatMap { try? LibraryBackup.inspect($0) }
        check(written != nil && entries != nil, "A scheduled backup is a valid library backup", ScheduledBackup.shared.lastProblem ?? "")
        check(LibraryBackup.isAllowed("listening-2026.json") && !LibraryBackup.isAllowed("listening-../x.json") && !LibraryBackup.isAllowed("listening-20266.json"),
              "Backups carry Wrapped tallies, and only well-named ones", "")
        try? FileManager.default.removeItem(at: folder)

        check(DockProgress.fraction(position: 30, duration: 120, hasSong: true) == 0.25 && DockProgress.fraction(position: 500, duration: 120, hasSong: true) == 1
              && DockProgress.fraction(position: 0, duration: 0, hasSong: true) == nil && DockProgress.fraction(position: 10, duration: 100, hasSong: false) == nil,
              "Dock progress is the played fraction, none with nothing playing", "")
    }

    /// Limusic, LRCLIB's Lyricsfile, songwriter credits and the provider choice.
    private static func lyricSources(_ check: Check) {
        let yaml = """
        version: '1.0'
        metadata:
          title: Espresso
          instrumental: false
        lines:
        - text: Now he's thinkin' 'bout me
          start_ms: 8800
          end_ms: 11778
          words:
          - text: 'Now '
            start_ms: 8800
          - text: 'he''s '
            start_ms: 9069
          - text: "thinkin' "
            start_ms: 9721
            end_ms: 10100
          - text: me
            start_ms: 10731
        - text: Plain line
          start_ms: 12320
          end_ms: 13763
        """
        let parsed = LyricsfileParser.parse(yaml) ?? []
        check(parsed.count == 2, "LRCLIB Lyricsfile: both lines are read", "\(parsed.count)")
        let words = parsed.first?.words ?? []
        check(words.map(\.text) == ["Now ", "he's ", "thinkin' ", "me"], "LRCLIB Lyricsfile: words with their spacing and quotes", words.map(\.text).joined(separator: "|"))
        check(abs((words.first?.end ?? 0) - 9.069) < 0.001 && abs((words.dropFirst(2).first?.end ?? 0) - 10.1) < 0.001 && abs((words.last?.end ?? 0) - 11.778) < 0.001,
              "LRCLIB Lyricsfile: a word without an end runs to the next word or the line's end", words.map { String(format: "%.3f", $0.end) }.joined(separator: ","))
        check(parsed.last?.words.isEmpty == true && parsed.last?.text == "Plain line", "LRCLIB Lyricsfile: a line without words keeps its text", parsed.last?.text ?? "nil")
        check(LyricsfileParser.parse("version: '2.0'\nlines:\n- text: x\n  start_ms: 1") == nil && LyricsfileParser.parse("version: '1.0'\nmetadata:\n  instrumental: true\nlines: []") == nil,
              "LRCLIB Lyricsfile: unknown versions and instrumentals are not used", "")

        let limusic = Data("""
        {"video_id":"abcdefghijk","authors":["Writer One","Writer Two"],"lines":[
        {"time_ms":1000,"end_time_ms":3000,"text":"Hello there","agent":"v1","romanized":"hello","words":[{"text":"Hello ","start_ms":1000,"end_ms":1500},{"text":"there","start_ms":1500,"end_ms":2000},{"text":"(ooh)","start_ms":2000,"end_ms":3000,"bg":true}]},
        {"time_ms":4000,"end_time_ms":5000,"text":"Answer","agent":"v2","words":[{"text":"Answer","start_ms":4000,"end_ms":5000}]}]}
        """.utf8)
        let fromLimusic = LyricsService.limusicLyrics(limusic, videoId: "abcdefghijk")
        let lines = fromLimusic?.lines ?? []
        check(lines.count == 3 && lines[0].text == "Hello there" && lines[1].isBackground && lines[1].text == "(ooh)", "Limusic: background vocals become their own smaller line", lines.map(\.text).joined(separator: "|"))
        check(lines.last?.isSecondary == true && lines.first?.isSecondary == false, "Limusic: the second singer is on the other side", "")
        check(fromLimusic?.songwriters == ["Writer One", "Writer Two"] && lines.first?.romanized == "hello", "Limusic: credits and readings are kept", "")
        check(LyricsService.limusicLyrics(limusic, videoId: "zzzzzzzzzzz") == nil, "Limusic: an answer for another video is refused", "")

        let ttml = "<tt><head><metadata><iTunesMetadata><songwriters><songwriter>Amy Allen</songwriter><songwriter>Julian Bunetta</songwriter></songwriters></iTunesMetadata></metadata></head><body></body></tt>"
        check(TTMLParser.songwriters(ttml) == ["Amy Allen", "Julian Bunetta"], "TTML songwriter credits are read", TTMLParser.songwriters(ttml)?.joined(separator: ", ") ?? "nil")

        // The provider choice is the same one asking one after another made.
        func lyrics(_ name: String, _ quality: Int) -> Lyrics {
            var line = LyricLine(id: 0, start: quality > 0 ? 1 : 0, text: name)
            if quality == 2 { line.words = [LyricWord(text: name, start: 1, end: 2)] }
            return Lyrics(provider: name, isSynced: quality > 0, lines: [line])
        }
        let order: [LyricsSource] = [.betterLyrics, .limusic, .lrcRed, .lrcLib, .simpMusic, .youTube]
        let all = Set(order)
        let answers: [LyricsSource: Lyrics] = [.lrcRed: lyrics("lrc.red", 2), .lrcLib: lyrics("lrclib", 1), .youTube: lyrics("yt", 0)]
        check(LyricsService.choose(answers, order: order, wantsWords: true, settled: [.lrcRed, .lrcLib, .youTube]) == nil,
              "lyrics: no choice while an earlier source could still answer", "")
        check(LyricsService.choose(answers, order: order, wantsWords: true, settled: [.betterLyrics, .limusic, .lrcRed])?.provider == "lrc.red",
              "lyrics: the first word-timed source in order wins as soon as those before it have answered", "")
        check(LyricsService.choose([.lrcLib: lyrics("lrclib", 1), .simpMusic: lyrics("simp", 2)], order: order, wantsWords: false, settled: all)?.provider == "lrclib",
              "lyrics: with word timing not preferred, the first timed source wins", "")
        check(LyricsService.choose([.lrcLib: lyrics("lrclib", 0), .youTube: lyrics("yt", 0)], order: order, wantsWords: true, settled: all)?.provider == "lrclib"
              && LyricsService.choose([.youTube: lyrics("yt", 0)], order: order, wantsWords: true, settled: all)?.provider == "yt",
              "lyrics: YouTube Music's own lyrics only when no other source has any", "")

        check(AppModel.shared.settings.alwaysShowBackgroundVocals == false, "always-on background vocals are off by default", "")
    }

    /// Metrolist 14.1: text before a line's first word stamp was lost.
    private static func lyricLead(_ check: Check) {
        let lines = LRCParser.parse("[00:12.00]Oh <00:12.40>yeah <00:13.00>right\n[00:15.00]<00:15.00>Next")
        check(lines.first?.text == "Oh yeah right", "a word before the first word stamp is kept", lines.first?.text ?? "nil")
        let first = lines.first?.words.first
        check(first?.start == 12 && abs((first?.end ?? 0) - 12.4) < 0.001, "and is timed from the line's start to the next word", "\(first.map { "\($0.start)–\($0.end)" } ?? "nil")")
        check(lines.last?.words.count == 1 && lines.last?.text == "Next", "lines starting on a stamp are unchanged", lines.last?.text ?? "nil")
    }

    /// Don Toliver's animated artist page: "Don't Oliver!" counted as the same name, so the
    /// lookup was ambiguous and nothing was shown.
    private static func artistMatching(_ check: Check) {
        let results = [(1237012992, "Don Toliver"), (1808534017, "Don Toliver & Ludwig Göransson"), (1874316114, "Don't Oliver!"), (1879229865, "Don Toliver B")]
        let picked = AppleMusicArtwork.pickArtist(named: "Don Toliver", from: results.map { (id: $0.0, name: $0.1) })
        check(picked == 1237012992, "Don Toliver is found although “Don't Oliver!” is listed too", "\(picked.map(String.init) ?? "nil")")
        let twins = [(1, "Nirvana"), (2, "Nirvana")]
        check(AppleMusicArtwork.pickArtist(named: "Nirvana", from: twins.map { (id: $0.0, name: $0.1) }) == nil, "two artists with exactly the same name are left alone", "")
        let cased = [(1, "KAYTRANADA"), (2, "Kaytranada")]
        check(AppleMusicArtwork.pickArtist(named: "KAYTRANADA", from: cased.map { (id: $0.0, name: $0.1) }) == 1, "the exact spelling wins between two that differ only in letter case", "")
        check(AppleMusicArtwork.artistKey("Beyoncé & JAY-Z") == "beyonce and jayz", "artist names compare without accents and punctuation, keeping words", AppleMusicArtwork.artistKey("Beyoncé & JAY-Z"))
    }

    /// The menu bar player is off by default from 3.0.
    private static func menuBarDefault(_ check: Check) {
        check(AppModel.shared.settings.showMenuBarPlayer == false, "the menu bar player is off in a new install", "")
    }
}
