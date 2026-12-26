import Foundation

/// The new AutoMix engine's planner: decides where one song hands over to the next, and how.
///
/// The unit of a decision is the *swap*: the bar line at which the bass changes hands. Everything
/// else is placed around it. There are two styles, both learned from reference transitions whose
/// songs were lined up with the full recordings (`Tools/ml/transition_songs.py`):
/// - A *blend*, as Apple Music's AutoMix makes: the new song comes in under the old one, highs first,
///   and takes the bass on the swap. Every pair of bar lines in the two whole songs is scored.
/// - A *drop*, as DJs make: the new song starts on its first beat at full level and the old one rings
///   out for a bar. It needs no matching tempos.
/// The weights are in `AutoMixerWeights.swift`, trained by `Tools/ml/train_automixer.py` on the
/// features below; the level curves (`Recipe`) are medians of the measured transitions.
enum AutoMixer {
    // MARK: - Bars

    /// A song seen bar by bar.
    struct Bars {
        let track: TrackAnalysis
        /// Beat index and time of each bar line.
        var beat: [Int] = []
        var time: [Double] = []
        var level: [Float] = []
        var low: [Float] = []
        var mid: [Float] = []
        var high: [Float] = []
        var chroma: [Float] = []
        var timbre: [Float] = []
        /// Bars since the last section change, and whether one happens here.
        var sinceSection: [Int] = []
        var section: [Bool] = []
        var count: Int { beat.count }

        init(_ track: TrackAnalysis) {
            self.track = track
            let beats = track.beats
            guard track.beatChroma.rows == beats.count, track.beatTimbre.rows == beats.count, track.beatLow.count == beats.count else { return }
            let harmony = track.beatChroma.values
            let tone = track.beatTimbre.values
            let tones = track.beatTimbre.columns
            let changes = track.boundaries
            let lines = track.barLines
            var since = 0
            for (position, index) in lines.enumerated() {
                let span = position + 1 < lines.count ? lines[position + 1] - index : 4
                guard span > 0, span <= 8, index + span <= beats.count else { continue }
                let range = index ..< index + span
                func mean(_ values: [Float]) -> Float { range.reduce(Float(0)) { $0 + values[$1] } / Float(span) }
                beat.append(index)
                time.append(beats[index])
                low.append(mean(track.beatLow)); mid.append(mean(track.beatMid)); high.append(mean(track.beatHigh))
                level.append((low.last! + mid.last! + high.last!) / 3)
                var sum = [Float](repeating: 0, count: 12)
                for b in range { for pitch in 0 ..< 12 { sum[pitch] += harmony[b * 12 + pitch] } }
                let length = max(1e-6, sum.reduce(Float(0)) { $0 + $1 * $1 }.squareRoot())
                chroma.append(contentsOf: sum.map { $0 / length })
                for column in 0 ..< tones { timbre.append(range.reduce(Float(0)) { $0 + tone[$1 * tones + column] } / Float(span)) }
                let here = changes.contains { abs($0 - index) <= 1 }
                since = here ? 0 : since + 1
                section.append(here)
                sinceSection.append(since)
            }
        }

        func mean(_ values: [Float], _ range: Range<Int>) -> Float {
            let inside = max(0, range.lowerBound) ..< max(0, min(count, range.upperBound))
            guard !inside.isEmpty else { return 0 }
            return inside.reduce(Float(0)) { $0 + values[$1] } / Float(inside.count)
        }
    }

    // MARK: - Features

    static let names = [
        "aLeft5", "aLeft10", "aLeft30", "aLeft90", "aLeftShare", "aTooLate", "aSection", "aPhrase4", "aPhrase8",
        "aLevel", "aLevelDrop", "aLow", "aLowDrop", "aLost",
        "bRoom", "bIn15", "bIn30", "bIn60", "bInShare", "bSection", "bPhrase4", "bPhrase8",
        "bLevel", "bLevelRise", "bLow", "bLowRise", "bSkipped",
        "match", "matchStrong", "matchNext", "harmonyBefore", "harmonyAfter", "tone", "levelStep", "lowGap",
    ]

    /// What leaving `a` at a bar means, from that side alone.
    static func sideA(_ a: Bars, _ bar: Int) -> [Double] {
        let left = a.track.audibleEnd - a.time[bar]
        let before = a.mean(a.level, bar - 4 ..< bar), after = a.mean(a.level, bar ..< bar + 4)
        let lowBefore = a.mean(a.low, bar - 4 ..< bar), lowAfter = a.mean(a.low, bar ..< bar + 2)
        return [
            min(max(left, 0), 5) / 5, min(max(left, 0), 10) / 10, min(max(left, 0), 30) / 30, min(max(left, 0), 90) / 90, max(left, 0) / a.track.duration,
            left < 2 ? 1 : 0, a.section[bar] ? 1 : 0, a.sinceSection[bar] % 4 == 0 ? 1 : 0, a.sinceSection[bar] % 8 == 0 ? 1 : 0,
            Double(min(before, 2)), Double(max(-1, min(1, before - after))), Double(min(lowBefore, 2)), Double(max(-1, min(1, lowBefore - lowAfter))),
            a.track.energyShare(from: a.time[bar], to: a.track.duration),
        ]
    }

    /// What taking over with `b` at a bar means, from that side alone.
    static func sideB(_ b: Bars, _ bar: Int) -> [Double] {
        let into = max(0, b.time[bar] - b.track.audibleStart)
        let before = b.mean(b.level, bar - 2 ..< bar), after = b.mean(b.level, bar ..< bar + 4)
        let lowBefore = b.mean(b.low, bar - 2 ..< bar), lowAfter = b.mean(b.low, bar ..< bar + 2)
        return [
            min(into, 8) / 8, min(into, 15) / 15, min(into, 30) / 30, min(into, 60) / 60, into / b.track.duration,
            b.section[bar] ? 1 : 0, b.sinceSection[bar] % 4 == 0 ? 1 : 0, b.sinceSection[bar] % 8 == 0 ? 1 : 0,
            Double(min(after, 2)), Double(max(-1, min(1, after - before))), Double(min(lowAfter, 2)), Double(max(-1, min(1, lowAfter - lowBefore))),
            b.track.energyShare(from: 0, to: b.time[bar]),
        ]
    }

    /// How much alike the passages at every two bar lines are: the harmony of the four bars that
    /// the old song plays before the swap against the same four of the new one (`led`), and of what
    /// each would play next (`next`). In standard deviations of how alike these two songs are
    /// anywhere, so that two songs in one key don't match everywhere.
    struct Match {
        var led: [Float]
        var next: [Float]
        let columns: Int

        init(_ a: Bars, _ b: Bars) {
            columns = b.count
            func centred(_ bars: Bars) -> [Float] {
                var out = bars.chroma
                for pitch in 0 ..< 12 {
                    let mean = (0 ..< bars.count).reduce(Float(0)) { $0 + out[$1 * 12 + pitch] } / Float(max(1, bars.count))
                    for bar in 0 ..< bars.count { out[bar * 12 + pitch] -= mean }
                }
                return out
            }
            let x = centred(a), y = centred(b)
            var single = [Float](repeating: 0, count: a.count * b.count)
            for i in 0 ..< a.count {
                for j in 0 ..< b.count {
                    var sum: Float = 0
                    for pitch in 0 ..< 12 { sum += x[i * 12 + pitch] * y[j * 12 + pitch] }
                    single[i * b.count + j] = sum
                }
            }
            func run(_ steps: Range<Int>) -> [Float] {
                var out = [Float](repeating: 0, count: single.count)
                for i in 0 ..< a.count {
                    for j in 0 ..< b.count {
                        var sum: Float = 0
                        for step in steps where i + step >= 0 && i + step < a.count && j + step >= 0 && j + step < b.count {
                            sum += single[(i + step) * b.count + j + step]
                        }
                        out[i * b.count + j] = sum
                    }
                }
                let mean = out.reduce(0, +) / Float(max(1, out.count))
                let spread = max(1e-6, (out.reduce(Float(0)) { $0 + ($1 - mean) * ($1 - mean) } / Float(max(1, out.count))).squareRoot())
                return out.map { ($0 - mean) / spread }
            }
            led = run(-4 ..< 0)
            next = run(0 ..< 4)
        }
    }

    /// How two bar lines suit each other.
    static func together(_ a: Bars, _ barA: Int, _ b: Bars, _ barB: Int, _ match: Match) -> [Double] {
        func likeness(_ range: Range<Int>) -> Double {
            var sum: Float = 0
            var used: Float = 0
            for step in range where barA + step >= 0 && barA + step < a.count && barB + step >= 0 && barB + step < b.count {
                let x = (barA + step) * 12, y = (barB + step) * 12
                for pitch in 0 ..< 12 { sum += a.chroma[x + pitch] * b.chroma[y + pitch] }
                used += 1
            }
            return used > 0 ? Double(sum / used) : 0.5
        }
        let columns = a.track.beatTimbre.columns
        var tone: Float = 0
        if columns > 0, columns == b.track.beatTimbre.columns {
            for column in 0 ..< columns {
                let x = (max(0, barA - 2) ..< max(1, barA)).reduce(Float(0)) { $0 + a.timbre[$1 * columns + column] } / Float(max(1, min(2, barA)))
                tone += abs(x - b.timbre[barB * columns + column])
            }
            tone /= Float(columns)
        }
        let step = abs(a.mean(a.level, barA - 4 ..< barA) - b.mean(b.level, barB ..< barB + 4))
        let gap = abs(a.mean(a.low, barA - 4 ..< barA) - b.mean(b.low, barB ..< barB + 4))
        let led = Double(match.led[barA * match.columns + barB]), next = Double(match.next[barA * match.columns + barB])
        return [max(-2, min(4, led)) / 2, max(0, min(6, led) - 2), max(-2, min(4, next)) / 2, likeness(-2 ..< 0), likeness(0 ..< 2), Double(min(tone, 3)), Double(min(step, 1.5)), Double(min(gap, 1.5))]
    }

    // MARK: - Where

    struct Choice {
        var barA: Int
        var barB: Int
        var score: Double
        /// Chosen because the two passages run alike, not by the learned placement.
        var matched = false
    }

    /// Seconds of the new song heard before the swap, and of the old one after it.
    static let before = 6.5
    static let after = 2.0
    /// A passage match this strong wins over the learned place. Reached by 14 % of unrelated pairs from
    /// a listening history, 35 % of pairs known to share music and 28 % of neighbours in "Mixed By" lists.
    static let strongMatch = 3.25
    /// Largest tempo difference bridged. Apple's AutoMix goes to 17 % (54321 → Money).
    static let maxStretch = 0.18

    /// The best places to swap, best first, over the whole of both songs. Places closer together
    /// than `apart` seconds in the first song count as one.
    static func choices(_ a: Bars, _ b: Bars, count: Int = 3, apart: Double = 15, match: Match, allowed: (Int, Int) -> Bool = { _, _ in true }) -> [Choice] {
        guard a.count >= 8, b.count >= 8 else { return [] }
        func dot(_ values: [Double], from: Int) -> Double {
            values.enumerated().reduce(0) { $0 + $1.element * weights[from + $1.offset] }
        }
        // The two sides are scored once per bar; only the pair terms need every combination.
        let endA = a.track.audibleEnd - after
        let barsA = (0 ..< a.count).filter { a.time[$0] >= a.track.audibleStart + 20 && a.time[$0] <= endA }
        let barsB = (0 ..< b.count).filter { b.time[$0] >= b.track.audibleStart + 5.5 && b.time[$0] <= b.track.duration * 0.75 }
        guard !barsA.isEmpty, !barsB.isEmpty else { return [] }
        let aWidth = sideA(a, barsA[0]).count
        let bWidth = sideB(b, barsB[0]).count
        let scoreA = barsA.map { dot(sideA(a, $0), from: 0) }
        let scoreB = barsB.map { dot(sideB(b, $0), from: aWidth) }
        var found: [Choice] = []
        for (i, barA) in barsA.enumerated() {
            for (j, barB) in barsB.enumerated() {
                found.append(Choice(barA: barA, barB: barB, score: scoreA[i] + scoreB[j] + dot(together(a, barA, b, barB, match), from: aWidth + bWidth)))
            }
        }
        found.sort { $0.score > $1.score }
        var kept: [Choice] = []
        for choice in found where allowed(choice.barA, choice.barB) {
            if kept.contains(where: { abs(a.time[$0.barA] - a.time[choice.barA]) < apart }) { continue }
            kept.append(choice)
            if kept.count == count { break }
        }
        return kept
    }

    /// The strongest passage match anywhere in the two songs. DJs' hand-made transitions sit where the
    /// four bars before and after the swap run alike (2 to 3.6 deviations); Apple's ignore harmony. So this
    /// is a second way to choose, beside the learned one, and the only one that jumps deep into songs.
    static func strongestMatch(_ a: Bars, _ b: Bars, _ match: Match, allowed: (Int, Int) -> Bool = { _, _ in true }) -> Choice? {
        var best: Choice?
        let endA = a.track.audibleEnd - after
        for barA in 4 ..< max(4, a.count - 4) where a.time[barA] >= a.track.duration * 0.4 && a.time[barA] <= endA {
            for barB in 4 ..< max(4, b.count - 4) where b.time[barB] >= b.track.audibleStart + 5.5 && b.time[barB] <= b.track.duration * 0.6 {
                let led = match.led[barA * match.columns + barB], next = match.next[barA * match.columns + barB]
                guard min(led, next) > 1 else { continue }
                // Both songs should be playing properly there, and at a like level.
                let levelA = a.mean(a.level, barA - 4 ..< barA), levelB = b.mean(b.level, barB ..< barB + 4)
                guard levelA > 0.5, levelB > 0.5 else { continue }
                var score = Double(led + next) / 2 - 0.5 * Double(abs(levelA - levelB))
                score += (b.section[barB] ? 0.3 : 0) + (a.section[barA] ? 0.2 : 0)
                if score > best?.score ?? 0, allowed(barA, barB) { best = Choice(barA: barA, barB: barB, score: score) }
            }
        }
        return best
    }

    /// How many of A's beats one of B's lasts, so that the two tempos are close. Beat trackers
    /// often count fast hip-hop at two thirds of its tempo (98 for 147), which is why 3:2 and 4:3
    /// are tried as well as halves and doubles; they have to fit clearly better.
    static func beatRatio(_ periodA: Double, _ periodB: Double) -> (multiple: Double, stretch: Double) {
        let options: [(Double, Double)] = [(1, 0), (0.5, 0.01), (2, 0.01), (2.0 / 3, 0.05), (1.5, 0.05), (0.75, 0.06), (4.0 / 3, 0.06)]
        let best = options.min { abs(log(periodB * $0.0 / periodA)) + $0.1 < abs(log(periodB * $1.0 / periodA)) + $1.1 }!
        return (best.0, abs(periodB * best.0 / periodA - 1))
    }

    /// Beat length around a place, or nil where the beats are too uneven to match. It is the local
    /// tempo: songs that change tempo halfway ("family ties") have no useful overall one.
    static func period(_ track: TrackAnalysis, from start: Double, to end: Double) -> Double? {
        let local = track.beats.filter { $0 >= start && $0 <= end }
        guard local.count >= 7 else { return nil }
        let gaps = zip(local.dropFirst(), local).map { $0 - $1 }
        let median = gaps.sorted()[gaps.count / 2]
        let even = gaps.filter { abs($0 / median - 1) <= 0.07 }.count
        guard Double(even) >= 0.85 * Double(gaps.count) else { return nil }
        let fitted = regressionPeriod(local)
        return abs(fitted / median - 1) < 0.03 ? fitted : median
    }

    // MARK: - How

    /// Level of each range through a transition, as (seconds from the swap, amplitude).
    enum Recipe {
        // Medians of 29 of Apple's transitions. The new highs come in while the old ones leave, the
        // middle follows, and the bass changes hands in one step on the bar line.
        static let oldHigh = [(-6.5, 1.0), (-5.0, 0.89), (-4.0, 0.64), (-3.0, 0.44), (-2.0, 0.17), (0.0, 0.0)]
        static let oldMid = [(-2.0, 1.0), (-1.0, 0.84), (0.0, 0.55), (1.0, 0.25), (2.0, 0.0)]
        static let newHigh = [(-6.5, 0.15), (-6.0, 0.41), (-5.0, 0.66), (-4.0, 0.81), (-3.0, 0.90), (0.0, 1.0)]
        static let newMid = [(-6.5, 0.05), (-4.0, 0.22), (-3.0, 0.24), (-2.0, 0.44), (-1.0, 0.76), (0.0, 1.0)]
        // Medians of 21 drops in DJ sets: the old song is whole until the new one starts, then only a
        // tail of it is left. DJs let it ring for about three seconds; here it ends within one bar.
        static let tailMid = [(0.0, 0.7), (0.35, 0.4), (0.7, 0.2), (1.0, 0.0)]
        static let tailHigh = [(0.0, 0.85), (0.35, 0.6), (0.7, 0.3), (1.0, 0.0)]
    }

    /// Fader position of the plan's EQ law (`MixPlan.levels`: -32 dB x (1 - y)^1.4) for an amplitude.
    static func fader(_ amplitude: Double) -> Double {
        guard amplitude > 0.0252 else { return 0 }
        return max(0, min(1, 1 - pow(-20 * log10(min(1, amplitude)) / 32, 1 / 1.4)))
    }

    /// The transitions this engine offers between two songs, best first; none when a song has no clear beat. `lead` is how long the new song is heard before the swap, in seconds.
    static func plans(from first: TrackAnalysis, to second: TrackAnalysis, stems: Bool, lead: Double = before, count: Int = 3) -> [MixPlan] {
        let a = Bars(first), b = Bars(second)
        guard first.beatConfidence >= 0.4, second.beatConfidence >= 0.4, a.count >= 12, b.count >= 12 else { return [] }
        let match = Match(a, b)
        let dropped = drop(a, b, match, stems: stems)
        // Local tempo of every bar line: before the swap in the old song, around it in the new one.
        let tempoA = a.time.map { period(first, from: $0 - before - 2, to: min($0 + after, first.audibleEnd)) }
        let tempoB = b.time.map { period(second, from: $0 - before, to: $0 + before) }
        func matchable(_ barA: Int, _ barB: Int) -> Bool {
            guard let x = tempoA[barA], let y = tempoB[barB] else { return false }
            return beatRatio(x, y).stretch <= maxStretch
        }
        var picks = choices(a, b, count: count, match: match, allowed: matchable)
        if var deep = strongestMatch(a, b, match, allowed: matchable), !picks.contains(where: { $0.barA == deep.barA && $0.barB == deep.barB }) {
            let wins = deep.score >= strongMatch
            deep.matched = true
            picks.insert(deep, at: wins ? 0 : min(1, picks.count))
        }
        let blends = picks.compactMap { pick -> MixPlan? in
            guard let x = tempoA[pick.barA], let y = tempoB[pick.barB],
                  var plan = blend(a, pick.barA, b, pick.barB, score: pick.score, periodA: x, periodB: y * beatRatio(x, y).multiple, lead: lead, stems: stems) else { return nil }
            if pick.matched {
                plan.reason = MixReason.similarity
                plan.note = "The two songs play alike passages here"
            }
            return plan
        }
        guard let dropped else { return blends }
        // A song that opens with its beat and bass is started, not faded in: a blend would bury the
        // opening under the old song. Only a strong passage match goes before it.
        let deep = blends.first?.reason == .similarity ? 1 : 0
        var result = blends
        result.insert(dropped, at: opensStrongly(b) ? deep : result.count)
        return result
    }

    /// Whether a song starts right away with its beat and bass (levels are relative to its usual one).
    /// The songs DJs dropped open with 0.79 of their bass and 0.65 of their level (medians of 21).
    static func opensStrongly(_ b: Bars) -> Bool {
        b.track.introEnd - b.track.audibleStart < 4 && b.mean(b.low, 0 ..< 4) >= 0.8 && b.mean(b.level, 0 ..< 4) >= 0.6
    }

    /// The new song from its first beat, on a bar line of the old one.
    static func drop(_ a: Bars, _ b: Bars, _ match: Match, stems: Bool) -> MixPlan? {
        // What comes before the first bar line is a pickup; more than a bar of it is an intro.
        let start = b.track.audibleStart
        let pickup = max(0, b.time[0] - start)
        let bar = 4 * 60 / a.track.bpm
        guard pickup <= max(2.5, bar) else { return nil }
        let tail = min(max(bar, 1.2), 2.4)
        let end = a.track.audibleEnd - tail
        let sideWidth = sideA(a, 0).count
        let other = sideWidth + sideB(b, 0).count
        // DJs also leave in the middle, but where could not be learned (on songs left out of training the
        // choice was no better than the end), so a drop never costs the listener much of a song.
        let earliest = max(a.track.audibleStart + 20, a.track.audibleEnd - 45, a.track.duration * 0.6)
        var best: (bar: Int, score: Double)?
        for barA in 0 ..< a.count where a.time[barA] >= earliest && a.time[barA] <= end {
            var score = 0.0
            for (index, value) in sideA(a, barA).enumerated() { score += value * dropWeights[index] }
            for (index, value) in together(a, barA, b, 0, match).enumerated() { score += value * dropWeights[other + index] }
            if score > best?.score ?? -.infinity { best = (barA, score) }
        }
        guard let best else { return nil }
        let seconds = pickup + tail
        let swap = pickup / seconds
        let period = 60 / a.track.bpm
        var plan = MixPlan(
            preset: .auto, outStart: a.time[best.bar] - pickup, inPoint: start, sync: false,
            beats: max(4, Int((seconds / period).rounded())), seconds: seconds, periodA: period, periodB: 60 / b.track.bpm,
            outgoing: DeckLanes(volume: .constant(1)), incoming: DeckLanes(volume: .constant(1)))
        let step = min(0.08 / seconds, max(0.01, swap) / 2)
        func ring(_ points: [(Double, Double)]) -> MixCurve {
            MixCurve((swap > 0.02 ? [(0, 1), (swap - step, 1)] : []) + points.map { (swap + (1 - swap) * $0.0, fader($0.1)) })
        }
        let leaves = swap > 0.02 ? MixCurve([(0, 1), (swap - step, 1), (swap, 0), (1, 0)]) : MixCurve.constant(0)
        plan.outgoing.mid = ring(Recipe.tailMid)
        plan.outgoing.high = ring(Recipe.tailHigh)
        plan.outgoing.volume = MixCurve([(0, 1), (swap + (1 - swap) * 0.8, 1), (0.98, 0), (1, 0)])
        if stems {
            // Only the old chords ring on: its voice, drums and bass end where the new song begins.
            plan.outgoingStems = StemLanes(drums: leaves, bass: leaves, other: .constant(1), vocals: leaves)
        } else {
            plan.outgoing.bass = leaves
        }
        plan.swap = swap
        plan.reason = MixReason.structure
        plan.score = best.score
        plan.note = "The next song starts on its first beat"
        return plan
    }

    /// A blend around a swap on two given bar lines.
    static func blend(_ a: Bars, _ barA: Int, _ b: Bars, _ barB: Int, score: Double, periodA: Double, periodB: Double, lead: Double = before, stems: Bool) -> MixPlan? {
        let swapA = a.time[barA], swapB = b.time[barB]
        // Whole bars before the swap, as near to the measured length as the room allows.
        let roomB = swapB - b.track.audibleStart + 0.05
        let roomA = a.track.audibleEnd - swapA + 0.05
        func nearest(_ options: [Int], to length: Double, period: Double, room: Double) -> Int? {
            let fitting = options.filter { Double($0) * period <= room }
            return fitting.min { x, y in abs(Double(x) * periodA - length) < abs(Double(y) * periodA - length) }
        }
        guard let pre = nearest([4, 8, 12, 16, 20, 24, 32], to: lead, period: periodB, room: roomB), Double(pre) * periodA >= 3 else { return nil }
        let post = nearest([2, 4], to: after, period: periodA, room: roomA) ?? 1
        let beats = pre + post
        let swap = Double(pre) / Double(beats)
        let seconds = Double(beats) * periodA
        var plan = MixPlan(
            preset: .auto, outStart: swapA - Double(pre) * periodA, inPoint: max(0, swapB - Double(pre) * periodB),
            sync: true, beats: beats, seconds: seconds, periodA: periodA, periodB: periodB,
            outgoing: DeckLanes(volume: .constant(1)), incoming: DeckLanes(volume: .constant(1)))

        // The recipe's time runs from -6.5 s to the swap; here that is the length before the swap.
        let scale = Double(pre) * periodA / before
        func at(_ time: Double) -> Double {
            time <= 0 ? max(0, swap + time * scale / seconds) : swap + (1 - swap) * min(1, time / after)
        }
        func curve(_ points: [(Double, Double)]) -> MixCurve {
            let faders = points.map { (at($0.0), fader($0.1)) }
            return MixCurve(faders + (faders.last!.0 < 1 ? [(1, faders.last!.1)] : []))
        }
        // The step takes a quarter of a beat and is over on the bar line, so the first kick is the new song's.
        let step = 0.25 / Double(beats)
        let leaves = MixCurve([(0, 1), (swap - step, 1), (swap, 0), (1, 0)])
        let arrives = MixCurve([(0, 0), (swap - step, 0), (swap, 1), (1, 1)])
        plan.outgoing.high = curve(Recipe.oldHigh)
        plan.outgoing.mid = curve(Recipe.oldMid)
        plan.incoming.high = curve(Recipe.newHigh)
        plan.incoming.mid = curve(Recipe.newMid)
        // Nothing of the old song is heard after the last beat of the overlap.
        plan.outgoing.volume = MixCurve([(0, 1), (swap, 1), (1 - step, 0), (1, 0)])
        plan.incoming.volume = MixCurve([(0, 0), (min(swap, 1 / Double(beats)), 1), (1, 1)])
        // The old song moves to the new tempo while the bass is still its own, and has it at the swap.
        plan.tempo = MixCurve([(0, 0), (swap, 0.9), (1, 1)])
        if stems {
            // With stems the bass and the voices change hands as instruments, not as frequencies.
            var old = StemLanes(), new = StemLanes()
            old.bass = leaves
            new.bass = arrives
            old.drums = leaves
            old.vocals = MixCurve([(0, 1), (max(0, swap - 4 * step), 1), (swap, 0), (1, 0)])
            // The old chords and melody ring on under the new song's first beats, then they are gone.
            old.other = MixCurve([(0, 1), (swap, 0.7), (1 - step, 0), (1, 0)])
            // The new voice waits for the swap: two singers at once is what makes a blend sound wrong.
            new.vocals = arrives
            plan.outgoingStems = old
            plan.incomingStems = new
        } else {
            plan.outgoing.bass = leaves
            plan.incoming.bass = arrives
        }
        plan.swap = swap
        plan.reason = MixReason.structure
        plan.score = score
        plan.summary = "Blend · \(max(1, beats / 4)) bars"
        plan.note = b.section[barB] ? "The next section lands as the bass changes hands" : "Phrase-aligned"
        return plan
    }
}
