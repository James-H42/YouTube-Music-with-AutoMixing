import SwiftUI

/// Which word a subview of `FlowLayout` belongs to. Subviews of one word stay on one row when
/// the word fits; a subview without one is a word of its own.
struct FlowWord: LayoutValueKey {
    static let defaultValue = -1
}

/// Wraps subviews onto multiple lines, like text: between words, and between the parts of a
/// word (its syllables) only when the word is wider than a whole row, as a line of Japanese
/// without spaces is. A single part wider than a row is given the row's width to wrap within.
struct FlowLayout: Layout {
    var trailing = false
    var lineSpacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.reduce(0) { $0 + $1.height } + lineSpacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: proposal.width.map { min($0, max(width, 0)) } ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = trailing ? bounds.maxX - row.width : bounds.minX
            for item in row.items {
                subviews[item.index].place(at: CGPoint(x: x, y: y + (row.height - item.size.height) / 2), proposal: item.proposal)
                x += item.size.width
            }
            y += row.height + lineSpacing
        }
    }

    private struct Item {
        var index: Int
        var size: CGSize
        var proposal: ProposedViewSize
    }

    private struct Row {
        var items: [Item] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var items = subviews.indices.map { Item(index: $0, size: subviews[$0].sizeThatFits(.unspecified), proposal: .unspecified) }
        for position in items.indices where items[position].size.width > width {
            let proposal = ProposedViewSize(width: width, height: nil)
            items[position].proposal = proposal
            items[position].size = subviews[items[position].index].sizeThatFits(proposal)
        }
        var rows: [Row] = [Row()]
        func add(_ item: Item) {
            rows[rows.count - 1].items.append(item)
            rows[rows.count - 1].width += item.size.width
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, item.size.height)
        }
        var start = 0
        while start < items.count {
            // The run of parts that make up one word.
            let word = subviews[items[start].index][FlowWord.self]
            var end = start + 1
            while word >= 0, end < items.count, subviews[items[end].index][FlowWord.self] == word { end += 1 }
            let wordWidth = items[start ..< end].reduce(0) { $0 + $1.size.width }
            if rows[rows.count - 1].width + wordWidth > width, !rows[rows.count - 1].items.isEmpty { rows.append(Row()) }
            for item in items[start ..< end] {
                // Only a word wider than a whole row is broken between its parts.
                if rows[rows.count - 1].width + item.size.width > width, !rows[rows.count - 1].items.isEmpty { rows.append(Row()) }
                add(item)
            }
            start = end
        }
        return rows
    }
}

/// Runs `update` when playback reaches one of `events`, sorted song times at which something on
/// screen changes, and when the listener seeks (`jumped`). Between them nothing is evaluated or
/// drawn.
private struct PlaybackEvents: View {
    let events: [Double]
    let clock: @MainActor () -> Double
    let update: @MainActor (_ time: Double, _ jumped: Bool) -> Void
    @Environment(AppModel.self) private var model

    private struct Moment: Equatable {
        var playing: Bool
        /// The position while paused, when it changes only because the listener seeks.
        var still: Double?
    }

    var body: some View {
        let player = model.player
        let playing = player.isPlaying
        Color.clear
            .accessibilityHidden(true)
            .allowsHitTesting(false)
            .task(id: Moment(playing: playing, still: playing ? nil : player.position)) {
                var last: (time: Double, at: ContinuousClock.Instant)?
                while !Task.isCancelled {
                    // Nothing moves while no window can be seen; it catches up when one can.
                    if playing, !player.anyWindowOnScreen {
                        last = nil
                        try? await Task.sleep(for: .seconds(0.25))
                        continue
                    }
                    let time = clock()
                    let now = ContinuousClock.now
                    let jumped = last.map { abs(time - $0.time - ($0.at.duration(to: now) / .seconds(1))) > 0.25 } ?? false
                    last = (time, now)
                    update(time, jumped)
                    guard playing else { return }
                    let next = events.first { $0 > time } ?? .infinity
                    // Looks again within a tenth of a second whatever happens, for a seek.
                    let wait = min(0.1, max(0.004, next - time + 0.002))
                    try? await Task.sleep(for: .seconds(wait), tolerance: .milliseconds(2))
                }
            }
    }
}

/// One lyric line. When the line is active and has word timing, each word fills as it is sung
/// and lifts slightly, as in Apple Music; a long held word glows.
private struct LyricLineView: View, Equatable {
    let line: LyricLine
    let isActive: Bool
    let isPast: Bool
    /// The playback clock, supplied only while the line is active: only this line then
    /// redraws every frame (inside its own timeline), so idle lines never re-render.
    var clock: (@MainActor () -> Double)?
    var playing = false
    let fontSize: CGFloat
    let synced: Bool
    var showRomanized = true
    /// Show the romanised reading in place of the original script (no word-by-word fill then,
    /// since the timing belongs to the original words).
    var hideOriginal = false
    /// Lines from the current one: 0 for the current line. Sets how far it fades and blurs.
    var distance = 0
    /// While the listener scrolls, every line is sharp and evenly dimmed.
    var browsing = false

    static func == (a: Self, b: Self) -> Bool {
        a.line == b.line && a.isActive == b.isActive && a.isPast == b.isPast && (a.clock == nil) == (b.clock == nil) && a.playing == b.playing
            && a.fontSize == b.fontSize && a.synced == b.synced && a.showRomanized == b.showRomanized && a.hideOriginal == b.hideOriginal
            && a.distance == b.distance && a.browsing == b.browsing
    }

    private var size: CGFloat { line.isBackground ? fontSize * 0.68 : fontSize }

    private var font: Font {
        .system(size: size, weight: .bold, design: .rounded)
    }

    /// Opacity of a line that isn't being sung: nearer lines are brighter. Set on the line and
    /// not in the text's colour, so that a line which fades isn't drawn again for every frame.
    private var idleOpacity: Double {
        guard synced else { return 0.9 }
        if browsing { return 0.5 }
        let base = isPast ? 0.34 : 0.46
        return max(0.16, base - Double(max(0, distance - 1)) * 0.05)
    }

    /// Lines further from the current one are softly out of focus.
    private var blur: CGFloat {
        guard synced, !browsing, !isActive else { return 0 }
        return min(CGFloat(distance), 4) * 0.7
    }

    /// Syllables that belong to one word stay together when wrapping.
    private var wordGroups: [[LyricWord]] {
        var groups: [[LyricWord]] = [[]]
        for word in line.words {
            groups[groups.count - 1].append(word)
            if word.text.hasSuffix(" ") { groups.append([]) }
        }
        return groups.filter { !$0.isEmpty }
    }

    var body: some View {
        VStack(alignment: line.isSecondary ? .trailing : .leading, spacing: fontSize * 0.14) {
            if showRomanized, hideOriginal, let romanized = line.romanized {
                Text(romanized)
                    .font(font)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(line.isSecondary ? .trailing : .leading)
                    .lineSpacing(4)
                    .opacity(isActive ? 1 : idleOpacity)
            } else {
                lineText
            }
            if showRomanized, !hideOriginal, let romanized = line.romanized {
                Text(romanized)
                    .font(.system(size: max(12, size * 0.58), weight: .medium, design: .rounded))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(line.isSecondary ? .trailing : .leading)
                    .opacity(isActive ? 0.8 : idleOpacity * 0.85)
            }
        }
        .frame(maxWidth: .infinity, alignment: line.isSecondary ? .trailing : .leading)
        .scaleEffect(isActive && synced ? 1 : 0.965, anchor: line.isSecondary ? .trailing : .leading)
        .blur(radius: blur)
        .animation(.spring(response: 0.5, dampingFraction: 0.82), value: isActive)
        .animation(.easeInOut(duration: 0.45), value: distance)
        .animation(.easeInOut(duration: 0.3), value: browsing)
        .contentShape(.rect)
    }

    @ViewBuilder
    private var lineText: some View {
        Group {
            if isActive, let clock, !line.words.isEmpty {
                // Each syllable is its own subview, tagged with its word, so a word too wide
                // for the column (Japanese often has no spaces) can still wrap.
                SungWords(line: line, groups: wordGroups, font: font, size: size, clock: clock, playing: playing)
            } else {
                Text(line.text.isEmpty ? "♪" : line.text)
                    .font(font)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(line.isSecondary ? .trailing : .leading)
                    .lineSpacing(4)
                    .opacity(isActive ? 1 : idleOpacity)
            }
        }
    }
}

/// The words of the line being sung. Only the word under way is redrawn every frame; the words
/// before and after it are still, and the line is laid out once.
private struct SungWords: View {
    let line: LyricLine
    let groups: [[LyricWord]]
    let font: Font
    let size: CGFloat
    let clock: @MainActor () -> Double
    let playing: Bool
    @ViewState private var phases: [SungWord.Phase] = []
    /// Counts seeks, after which the word under way starts again from the new position.
    @ViewState private var jumps = 0

    private func phases(at time: Double) -> [SungWord.Phase] {
        groups.joined().map { word in
            time <= word.start ? .waiting : time >= word.start + SungWord.length(word) ? .sung : .singing
        }
    }

    var body: some View {
        let words = Array(groups.enumerated()).flatMap { group in group.element.map { (group: group.offset, word: $0) } }
        let current = phases.count == words.count ? phases : phases(at: clock())
        FlowLayout(trailing: line.isSecondary) {
            ForEach(Array(words.enumerated()), id: \.offset) { index, item in
                SungWord(word: item.word, phase: current[index], font: font, size: size, clock: clock, playing: playing, jumps: jumps)
                    .equatable()
                    .layoutValue(key: FlowWord.self, value: item.group)
            }
        }
        .background {
            PlaybackEvents(events: words.flatMap { [$0.word.start, $0.word.start + SungWord.length($0.word)] }.sorted(), clock: clock) { time, jumped in
                let now = phases(at: time)
                if now != phases { phases = now }
                if jumped { jumps += 1 }
            }
        }
    }
}

/// One word (or syllable): dim until it is sung, filling and rising while it is, then full.
private struct SungWord: View, Equatable {
    enum Phase { case waiting, singing, sung }

    let word: LyricWord
    let phase: Phase
    let font: Font
    let size: CGFloat
    let clock: @MainActor () -> Double
    let playing: Bool
    let jumps: Int

    static func == (a: Self, b: Self) -> Bool {
        a.word == b.word && a.phase == b.phase && a.size == b.size && a.playing == b.playing && (a.jumps == b.jumps || a.phase != .singing)
    }

    static func length(_ word: LyricWord) -> Double { max(0.05, word.end - word.start) }

    var body: some View {
        switch phase {
        case .waiting:
            base
        case .singing:
            if Self.length(word) < 1 {
                FillingWord(word: word, font: font, size: size, clock: clock, playing: playing, jumps: jumps)
            } else {
                // Words held for a second or more glow while they are sung.
                TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !playing)) { _ in
                    glowing(min(1, max(0, (clock() - word.start) / Self.length(word))))
                }
            }
        case .sung:
            base
                .overlay { Text(word.text).font(font).foregroundStyle(.primary) }
                .offset(y: -size * 0.06)
        }
    }

    private var base: some View {
        Text(word.text)
            .font(font)
            .foregroundStyle(.primary.opacity(0.38))
    }

    private func glowing(_ progress: Double) -> some View {
        // The word rises as it is sung and stays a little raised once sung.
        let eased = 1 - pow(1 - progress, 3)
        let lift = -size * 0.06 * eased
        return base
            .overlay {
                if progress > 0 {
                    fill(progress).shadow(color: .white.opacity(progress < 1 ? sin(progress * .pi) * 0.55 : 0), radius: size * 0.3)
                }
            }
            .offset(y: lift)
    }

    private func fill(_ progress: Double) -> some View {
        Text(word.text)
            .font(font)
            .foregroundStyle(.primary)
            .mask {
                LinearGradient(
                    stops: [
                        .init(color: .black, location: progress),
                        .init(color: .clear, location: min(1, progress + (progress >= 1 ? 0 : 0.12))),
                    ],
                    startPoint: .leading, endPoint: .trailing
                )
            }
    }
}

/// A short word while it is sung. A soft edge slides across it and it rises, both as animations
/// the system runs to the word's end: the text itself is drawn once, not on every frame.
private struct FillingWord: View {
    let word: LyricWord
    let font: Font
    let size: CGFloat
    let clock: @MainActor () -> Double
    let playing: Bool
    let jumps: Int
    @Environment(AppModel.self) private var model
    /// How far the word is filled and raised, 0 to 1.
    @ViewState private var filled: Double
    @ViewState private var raised: Double

    init(word: LyricWord, font: Font, size: CGFloat, clock: @escaping @MainActor () -> Double, playing: Bool, jumps: Int) {
        self.word = word
        self.font = font
        self.size = size
        self.clock = clock
        self.playing = playing
        self.jumps = jumps
        let progress = Self.progress(word, clock)
        _filled = .init(initialValue: progress)
        _raised = .init(initialValue: Self.eased(progress))
    }

    private struct Run: Equatable {
        var playing: Bool
        var jumps: Int
    }

    @MainActor private static func progress(_ word: LyricWord, _ clock: @MainActor () -> Double) -> Double {
        min(1, max(0, (clock() - word.start) / SungWord.length(word)))
    }

    private static func eased(_ progress: Double) -> Double { 1 - pow(1 - progress, 3) }

    var body: some View {
        Text(word.text)
            .font(font)
            .foregroundStyle(.primary.opacity(0.38))
            .overlay {
                Text(word.text)
                    .font(font)
                    .foregroundStyle(.primary)
                    .mask {
                        GeometryReader { geometry in
                            let width = geometry.size.width
                            HStack(spacing: 0) {
                                Color.black.frame(width: width)
                                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                                    .frame(width: width * 0.12)
                            }
                            .offset(x: (filled - 1) * width)
                        }
                    }
            }
            .offset(y: -size * 0.06 * raised)
            .task(id: Run(playing: playing, jumps: jumps)) { await run() }
    }

    private func run() async {
        let progress = Self.progress(word, clock)
        // Paused, or moved within the word: go to where the song is before going on.
        if abs(progress - filled) > 0.02 || !playing {
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) {
                filled = progress
                raised = Self.eased(progress)
            }
            guard playing else { return }
            try? await Task.sleep(for: .milliseconds(17))
        }
        let left = max(0.01, (word.start + SungWord.length(word) - clock()) / model.player.playbackRate)
        withAnimation(.linear(duration: left)) { filled = 1 }
        // This curve is `eased`: 1 - (1 - t)³, from any point on it to its end.
        withAnimation(.timingCurve(1.0 / 3, 1, 2.0 / 3, 1, duration: left)) { raised = 1 }
    }
}

/// Three dots that breathe during an instrumental break of 5 s or more, filling one after the
/// other as the break passes, like Apple Music's.
private struct BreakDotsView: View {
    let start: Double
    let end: Double
    let clock: @MainActor () -> Double
    let playing: Bool
    let fontSize: CGFloat

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !playing)) { _ in
            dots(at: clock())
        }
    }

    @ViewBuilder
    private func dots(at time: Double) -> some View {
        let progress = min(1, max(0, (time - start) / max(0.1, end - start)))
        // A slow breath; the dots shrink away in the last half second.
        let breath = 1 + 0.12 * sin(time * 2 * .pi / 2.4)
        let closing = min(1, max(0, (end - time) / 0.5))
        HStack(spacing: fontSize * 0.32) {
            ForEach(0 ..< 3, id: \.self) { index in
                let fill = min(1, max(0, progress * 3 - Double(index)))
                Circle()
                    .fill(.primary.opacity(0.3 + 0.7 * fill))
                    .frame(width: fontSize * 0.42, height: fontSize * 0.42)
            }
        }
        .scaleEffect(breath * closing, anchor: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: fontSize * 1.1)
        .accessibilityLabel("Instrumental")
    }
}

/// Karaoke-style lyrics that follow playback, highlighting the current line and word.
struct LyricsView: View {
    var fontSize: CGFloat = 22
    @Environment(AppModel.self) private var model

    var body: some View {
        let player = model.player
        if let lyrics = player.lyrics {
            if lyrics.isSynced {
                SyncedLyricsView(lyrics: lyrics, fontSize: fontSize)
                    .id(player.currentSong?.id)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(lyrics.lines) { line in
                            let replaced = model.settings.showRomanization && model.settings.hideOriginalLyrics && line.romanized != nil
                            Text(replaced ? line.romanized! : line.text.isEmpty ? " " : line.text)
                                .font(.system(size: fontSize * 0.8, weight: .semibold, design: .rounded))
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if model.settings.showRomanization, !replaced, let romanized = line.romanized {
                                Text(romanized)
                                    .font(.system(size: max(12, fontSize * 0.52), weight: .medium, design: .rounded))
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        Text("These lyrics aren't time-synced.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.top, 8)
                    }
                    .textSelection(.enabled)
                    .padding(20)
                }
            }
        } else if player.lyricsLoading || (player.currentSong != nil && player.isBuffering) {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if player.currentSong == nil {
            ContentUnavailableView("Nothing Playing", systemImage: "quote.bubble", description: Text("Lyrics appear here when you play a song."))
        } else {
            ContentUnavailableView {
                Label("No Lyrics Found", systemImage: "quote.bubble")
            } actions: {
                // Side by side when they fit, stacked in a narrow panel.
                ViewThatFits(in: .horizontal) {
                    HStack { lyricsActions }
                    VStack(spacing: 8) { lyricsActions }
                }
            }
        }
    }
}

private extension LyricsView {
    @ViewBuilder var lyricsActions: some View {
        Button("Search Again") { model.player.reloadLyrics() }
        Button("Choose a Source…") { model.showLyricsSearch = true }
        Button("Write Lyrics…") { model.showLyricsEditor = true }
    }
}

private struct SyncedLyricsView: View {
    let lyrics: Lyrics
    let fontSize: CGFloat
    @Environment(AppModel.self) private var model
    @ViewState private var userScrolledAt = Date.distantPast
    @ViewState private var browsing = false
    /// What is being sung, updated only when that changes.
    @ViewState private var moment: Moment?

    private struct Moment: Equatable {
        var active: Int?
        /// Lines lit because they are being sung, by index.
        var singing: Set<Int> = []
        var breakStart: Double?
    }

    private func moment(at time: Double, breaks: [(after: Int?, start: Double, end: Double)]) -> Moment {
        Moment(
            active: activeIndex(at: time),
            singing: Set(lyrics.lines.indices.filter { isSinging(lyrics.lines[$0], at: time) }),
            breakStart: breaks.first { time >= $0.start && time < $0.end }?.start
        )
    }

    /// Every time at which `moment(at:)` can give another answer.
    private func events(_ breaks: [(after: Int?, start: Double, end: Double)]) -> [Double] {
        (lyrics.lines.flatMap { [$0.start, $0.end ?? $0.words.last?.end ?? $0.start] } + breaks.flatMap { [$0.start, $0.end] }).sorted()
    }

    /// Instrumental breaks of 5 s or more: before the first line, and between lines.
    private var breaks: [(after: Int?, start: Double, end: Double)] {
        let lead = lyrics.lines.filter { !$0.isBackground }
        var result: [(after: Int?, start: Double, end: Double)] = []
        if let first = lead.first, first.start >= 5 { result.append((nil, 0.5, first.start - 0.3)) }
        for (index, line) in lead.enumerated() where index + 1 < lead.count {
            let next = lead[index + 1]
            let end = line.end ?? line.words.last?.end ?? line.start
            if next.start - end >= 5 { result.append((line.id, end + 0.3, next.start - 0.3)) }
        }
        return result
    }

    var body: some View {
        let player = model.player
        let settings = model.settings
        let breaks = self.breaks
        let offset = lyrics.offset
        let clock: @MainActor () -> Double = { player.currentTime - offset }
        let now = moment ?? moment(at: clock(), breaks: breaks)
        let active = now.active
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: fontSize * 0.75) {
                    if let gap = breaks.first(where: { $0.after == nil }), now.breakStart == gap.start {
                        BreakDotsView(start: gap.start, end: gap.end, clock: clock, playing: player.isPlaying, fontSize: fontSize)
                            .transition(.opacity.combined(with: .scale(scale: 0.6, anchor: .leading)))
                    }
                    ForEach(Array(lyrics.lines.enumerated()), id: \.element.id) { index, line in
                        let singing = now.singing.contains(index)
                        let isActive = index == active || singing
                        let shown = !line.isBackground || settings.alwaysShowBackgroundVocals || singing || browsing
                        LyricLineView(
                            line: line,
                            isActive: isActive,
                            isPast: index < (active ?? -1),
                            clock: isActive ? clock : nil,
                            playing: player.isPlaying,
                            fontSize: fontSize,
                            synced: true,
                            showRomanized: settings.showRomanization,
                            hideOriginal: settings.hideOriginalLyrics,
                            distance: abs(index - (active ?? 0)),
                            browsing: browsing
                        )
                        .equatable()
                        .frame(height: shown ? nil : 0, alignment: .top)
                        .opacity(shown ? 1 : 0)
                        .clipped()
                        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: shown)
                        .id(line.id)
                        .onTapGesture { player.seek(to: max(0, line.start + lyrics.offset)) }
                        if let gap = breaks.first(where: { $0.after == line.id }), now.breakStart == gap.start {
                            BreakDotsView(start: gap.start, end: gap.end, clock: clock, playing: player.isPlaying, fontSize: fontSize)
                                .transition(.opacity.combined(with: .scale(scale: 0.6, anchor: .leading)))
                        }
                    }
                    if let writers = lyrics.songwriters, !writers.isEmpty {
                        Text("Written by \(ListFormatter.localizedString(byJoining: writers))")
                            .font(.system(size: max(12, fontSize * 0.5), weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                            .padding(.top, fontSize * 0.8)
                    }
                }
                .onChange(of: active) { _, newValue in
                    guard let newValue, Date().timeIntervalSince(userScrolledAt) > 3 else { return }
                    // A spring, so the list settles on the new line rather than sliding linearly.
                    withAnimation(.spring(response: 0.6, dampingFraction: 0.86)) {
                        proxy.scrollTo(lyrics.lines[newValue].id, anchor: UnitPoint(x: 0.5, y: 0.38))
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 140)
            }
            .scrollIndicators(.never)
            // The list changes only when a line or a break begins or ends; the word being sung
            // and the break dots redraw every frame in timelines of their own.
            .background {
                PlaybackEvents(events: events(breaks), clock: clock) { time, _ in
                    let next = moment(at: time, breaks: breaks)
                    if next != moment { moment = next }
                }
                .id(offset)
            }
            .onScrollPhaseChange { _, phase in
                if phase == .interacting || phase == .decelerating {
                    userScrolledAt = Date()
                    if !browsing { browsing = true }
                } else if browsing {
                    // Focus comes back a moment after the listener lets go.
                    Task {
                        try? await Task.sleep(for: .seconds(2.5))
                        if Date().timeIntervalSince(userScrolledAt) >= 2.4 { browsing = false }
                    }
                }
            }
            .onAppear {
                if let active = activeIndex(at: player.currentTime - lyrics.offset) {
                    proxy.scrollTo(lyrics.lines[active].id, anchor: UnitPoint(x: 0.5, y: 0.38))
                }
            }
        }
        .mask {
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .black, location: 0.12),
                    .init(color: .black, location: 0.88),
                    .init(color: .clear, location: 1),
                ],
                startPoint: .top, endPoint: .bottom
            )
        }
    }

    /// The most recently started lead-vocal line.
    private func activeIndex(at time: Double) -> Int? {
        var result: Int?
        for (index, line) in lyrics.lines.enumerated() {
            if line.start > time { break }
            if !line.isBackground { result = index }
        }
        return result
    }

    /// Background vocals and overlapping duet lines light up while they are being sung.
    private func isSinging(_ line: LyricLine, at time: Double) -> Bool {
        guard !line.words.isEmpty, let end = line.end ?? line.words.last?.end else { return false }
        return line.start <= time && time < end
    }
}
