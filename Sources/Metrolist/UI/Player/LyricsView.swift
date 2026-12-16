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

    /// Opacity of a line that isn't being sung: nearer lines are brighter.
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
                    .foregroundStyle(.primary.opacity(isActive ? 1 : idleOpacity))
                    .multilineTextAlignment(line.isSecondary ? .trailing : .leading)
                    .lineSpacing(4)
            } else {
                lineText
            }
            if showRomanized, !hideOriginal, let romanized = line.romanized {
                Text(romanized)
                    .font(.system(size: max(12, size * 0.58), weight: .medium, design: .rounded))
                    .foregroundStyle(.primary.opacity(isActive ? 0.8 : idleOpacity * 0.85))
                    .multilineTextAlignment(line.isSecondary ? .trailing : .leading)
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
                TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !playing)) { _ in
                    let time = clock()
                    FlowLayout(trailing: line.isSecondary) {
                        // Each syllable is its own subview, tagged with its word, so a word too wide
                        // for the column (Japanese often has no spaces) can still wrap.
                        ForEach(Array(wordGroups.enumerated()), id: \.offset) { groupIndex, group in
                            ForEach(Array(group.enumerated()), id: \.offset) { _, word in
                                wordView(word, time: time)
                                    .layoutValue(key: FlowWord.self, value: groupIndex)
                            }
                        }
                    }
                }
            } else {
                Text(line.text.isEmpty ? "♪" : line.text)
                    .font(font)
                    .foregroundStyle(.primary.opacity(isActive ? 1 : idleOpacity))
                    .multilineTextAlignment(line.isSecondary ? .trailing : .leading)
                    .lineSpacing(4)
            }
        }
    }

    private func wordView(_ word: LyricWord, time: Double) -> some View {
        let length = max(0.05, word.end - word.start)
        let progress = min(1, max(0, (time - word.start) / length))
        // The word rises as it is sung and stays a little raised once sung.
        let eased = 1 - pow(1 - progress, 3)
        let lift = -size * 0.06 * eased
        // Words held for a second or more glow while they are sung.
        let glow = length >= 1 && progress > 0 && progress < 1 ? sin(progress * .pi) * 0.55 : 0
        return Text(word.text)
            .font(font)
            .foregroundStyle(.primary.opacity(0.38))
            .overlay {
                if progress > 0 {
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
                        .shadow(color: .white.opacity(glow), radius: size * 0.3)
                }
            }
            .offset(y: lift)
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
        // Reading the coarse position keeps the view current while paused (after a seek).
        let _ = player.position
        let breaks = self.breaks
        ScrollViewReader { proxy in
            ScrollView {
                // The list follows the lines ten times a second; the sung line and the break dots
                // redraw every frame in timelines of their own.
                TimelineView(.animation(minimumInterval: 0.1, paused: !player.isPlaying)) { _ in
                    let time = player.currentTime - lyrics.offset
                    let offset = lyrics.offset
                    let clock: @MainActor () -> Double = { player.currentTime - offset }
                    let active = activeIndex(at: time)
                    let currentBreak = breaks.first { time >= $0.start && time < $0.end }
                    LazyVStack(alignment: .leading, spacing: fontSize * 0.75) {
                        if let gap = breaks.first(where: { $0.after == nil }), currentBreak?.start == gap.start {
                            BreakDotsView(start: gap.start, end: gap.end, clock: clock, playing: player.isPlaying, fontSize: fontSize)
                                .transition(.opacity.combined(with: .scale(scale: 0.6, anchor: .leading)))
                        }
                        ForEach(Array(lyrics.lines.enumerated()), id: \.element.id) { index, line in
                            let singing = isSinging(line, at: time)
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
                            if let gap = breaks.first(where: { $0.after == line.id }), currentBreak?.start == gap.start {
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
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 140)
            }
            .scrollIndicators(.never)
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
