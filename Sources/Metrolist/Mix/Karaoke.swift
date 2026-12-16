import Foundation
import Observation

/// Karaoke, after Apple Music Sing: the vocals turned down (to nothing by default) on the playing
/// song and those after it, with HT-Demucs separating the song in 8-second segments ahead of
/// the play head. The deck subtracts `(1 − level) × vocals` from what it plays
/// (`AudioEngine.StemMix`), so the rest of the song is untouched. Segments overlap by 2 s and are
/// crossfaded where they join, so no click is made where one meets the next. Separated vocals
/// are kept on disk per song, so playing it again costs nothing.
///
/// While karaoke is on, songs play straight through (AutoMix's transitions use the same stems).
@MainActor
@Observable
final class Karaoke {
    static let shared = Karaoke()

    nonisolated static let segment = 8.0
    nonisolated static let overlap = 4.0
    /// Vocals are kept this far behind and ahead of the play head in the deck's window.
    static let keepBehind = 4.0
    static let keepAhead = 60.0
    /// How long the vocals take to fade down when the first segment arrives (or after a seek).
    nonisolated static let fadeIn = 0.6

    var isOn = false {
        didSet {
            lowLatency?(isOn)
            if !isOn { stop() }
        }
    }
    /// The vocals left in, 0…1 (0: only the music).
    var level: Double = 0 {
        didSet { gainBox.set(Float(level)) }
    }
    /// Why karaoke can't be used for the playing song, if it can't.
    private(set) var unavailable: String?
    /// Song time up to which vocals are separated, for the indicator.
    private(set) var readyUntil: Double = 0

    @ObservationIgnored private var songId: String?
    @ObservationIgnored private var file: URL?
    @ObservationIgnored private var segments: [Int: [[Float]]] = [:]
    @ObservationIgnored private var rate = 44_100.0
    @ObservationIgnored private var working: Int?
    @ObservationIgnored private var appliedWindow: ClosedRange<Int>?
    @ObservationIgnored private let gainBox = GainBox()
    @ObservationIgnored private var job = 0
    @ObservationIgnored var apply: ((AudioEngine.StemMix?) -> Void)?
    @ObservationIgnored var lowLatency: ((Bool) -> Void)?
    /// Window tests only: the next karaoke button to see this opens its popover.
    var popoverRequestedForTesting = false

    static func reason(song: Song?, bitPerfect: Bool, hasModel: Bool) -> String? {
        guard let song else { return "Nothing is playing." }
        if song.isMusicVideo { return "Karaoke isn't available for music videos." }
        if song.isLocal, let track = LocalLibrary.shared.track(song.id), track.atmos || track.channels > 2 {
            return "Karaoke isn't available for Dolby Atmos and surround files."
        }
        if bitPerfect { return "Karaoke isn't available while bit-perfect output is on." }
        if !hasModel { return "Karaoke needs the stem model (Settings › Playback › AutoMix)." }
        return nil
    }

    /// Called from the player's clock. Starts separating what comes next and keeps the deck's
    /// window of vocals around the play head.
    func update(song: Song?, file: URL?, position: Double, bitPerfect: Bool) {
        guard isOn else { return }
        unavailable = Self.reason(song: song, bitPerfect: bitPerfect, hasModel: StemSeparator.shared != nil)
        guard unavailable == nil, let song, let file else {
            if songId != nil { stop() }
            return
        }
        if song.id != songId { begin(song.id, file: file) }
        let here = Int(max(0, position) / Self.segment)
        // Separate the segment under the play head first, then the next ones.
        if working == nil, let next = (here ... here + 3).first(where: { segments[$0] == nil }) { separate(next) }
        let window = max(0, Int((position - Self.keepBehind) / Self.segment)) ... Int((position + Self.keepAhead) / Self.segment)
        let ready = window.filter { segments[$0] != nil }
        guard let first = ready.first, segments[here] != nil else { return }
        // Contiguous ready segments from the first.
        var last = first
        while last + 1 <= window.upperBound, segments[last + 1] != nil { last += 1 }
        let span = first ... last
        guard span != appliedWindow else { return }
        if appliedWindow == nil || !(appliedWindow!.contains(here)) { gainBox.startFade(at: position) }
        appliedWindow = span
        readyUntil = Double(last + 1) * Self.segment
        let vocals = Self.stitch(span.map { ($0, segments[$0]!) }, rate: rate)
        let stems = StemSeparator.Stems(start: Double(first) * Self.segment, rate: rate, audio: [vocals])
        let box = gainBox
        apply?(AudioEngine.StemMix(videoId: song.id, stems: stems, gains: { [box] time in [box.gain(at: time)] }))
    }

    /// The listener moved within the song: fade the vocals down again where it lands.
    func seeked(to position: Double) {
        gainBox.startFade(at: position)
        appliedWindow = nil
    }

    private func begin(_ id: String, file: URL) {
        stop()
        songId = id
        self.file = file
        job += 1
    }

    private func stop() {
        job += 1
        songId = nil
        file = nil
        segments = [:]
        working = nil
        appliedWindow = nil
        readyUntil = 0
        apply?(nil)
    }

    private func separate(_ index: Int) {
        guard let file, let songId else { return }
        working = index
        let job = self.job
        Task.detached(priority: .userInitiated) {
            let result = Self.cached(songId, index) ?? Self.separateSegment(file: file, index: index)
            await MainActor.run {
                guard job == self.job else { return }
                self.working = nil
                if let result {
                    self.rate = result.rate
                    self.segments[index] = result.vocals
                    Self.save(songId, index, result)
                } else {
                    // Past the end, or undecodable: mark it so it isn't asked for again.
                    self.segments[index] = [[], []]
                }
            }
        }
    }

    /// One segment's vocals, starting `overlap` seconds early (except the first), so that
    /// consecutive segments can be crossfaded.
    nonisolated static func separateSegment(file: URL, index: Int) -> (vocals: [[Float]], rate: Double)? {
        guard let separator = StemSeparator.shared, let decoded = decodedSong(file) else { return nil }
        let start = max(0, Double(index) * segment - (index > 0 ? overlap : 0))
        let end = Double(index + 1) * segment
        let first = max(0, Int(((start - decoded.offset) * decoded.rate).rounded()))
        let last = min(decoded.left.count, Int(((end - decoded.offset) * decoded.rate).rounded()))
        guard last - first > Int(decoded.rate) else { return nil }
        guard let stems = separator.separate(left: Array(decoded.left[first ..< last]), right: Array(decoded.right[first ..< last]),
                                             rate: decoded.rate, start: Double(first) / decoded.rate + decoded.offset),
              let vocals = stems.audio.last else { return nil }
        // Pad the front of a segment that began before the file's first frame.
        let actual = Double(first) / decoded.rate + decoded.offset
        let lead = Int(((actual - start) * decoded.rate).rounded())
        return (lead > 0 ? vocals.map { Array(repeating: 0, count: lead) + $0 } : vocals, decoded.rate)
    }

    nonisolated(unsafe) private static var decoded: (file: URL, audio: (left: [Float], right: [Float], rate: Double, offset: Double))?
    nonisolated private static let decodeLock = NSLock()

    /// The playing song decoded once, not once per segment (decoding a whole song took about
    /// as long as separating a segment). Only the latest song is kept.
    nonisolated static func decodedSong(_ file: URL) -> (left: [Float], right: [Float], rate: Double, offset: Double)? {
        decodeLock.lock()
        defer { decodeLock.unlock() }
        if let decoded, decoded.file == file { return decoded.audio }
        guard let audio = AudioDecode.stereo(file: file) else { return nil }
        decoded = (file, audio)
        return audio
    }

    /// Joins segments into one stretch starting at the first segment's own start, crossfading
    /// each segment's early `overlap` seconds with the end of the one before.
    nonisolated static func stitch(_ parts: [(index: Int, vocals: [[Float]])], rate: Double) -> [[Float]] {
        let lap = Int((overlap * rate).rounded())
        var out: [[Float]] = [[], []]
        for (position, part) in parts.enumerated() {
            guard part.vocals.count >= 1, !(part.vocals.first?.isEmpty ?? true) else { continue }
            for channel in 0 ..< 2 {
                let source = part.vocals[min(channel, part.vocals.count - 1)]
                if position == 0 || part.index == 0 {
                    // The first segment of the window: drop its lead-in (it belongs to the one before).
                    let skip = part.index > 0 ? min(lap, source.count) : 0
                    out[channel] += source[skip...]
                } else {
                    let joined = min(lap, source.count, out[channel].count)
                    let base = out[channel].count - joined
                    // Equal-gain crossfade: the two separations of the same audio are correlated.
                    for offset in 0 ..< joined {
                        let fade = Float(offset) / Float(max(1, joined))
                        out[channel][base + offset] = out[channel][base + offset] * (1 - fade) + source[lap - joined + offset] * fade
                    }
                    if lap < source.count { out[channel] += source[lap...] }
                }
            }
        }
        return out
    }

    // MARK: Cache

    nonisolated static var folder: URL { AppPaths.root.appendingPathComponent("Karaoke", isDirectory: true) }

    nonisolated private static func cacheFile(_ id: String, _ index: Int) -> URL {
        folder.appendingPathComponent("\(id.replacingOccurrences(of: ":", with: "_"))-\(index).f32")
    }

    nonisolated static func cached(_ id: String, _ index: Int) -> (vocals: [[Float]], rate: Double)? {
        guard let data = try? Data(contentsOf: cacheFile(id, index)), data.count > 8 else { return nil }
        let floats = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        let rate = Double(floats[0])
        let half = (floats.count - 1) / 2
        return ([Array(floats[1 ..< 1 + half]), Array(floats[1 + half ..< 1 + 2 * half])], rate)
    }

    nonisolated static func save(_ id: String, _ index: Int, _ result: (vocals: [[Float]], rate: Double)) {
        guard result.vocals.count == 2 else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let floats = [Float(result.rate)] + result.vocals[0] + result.vocals[1]
        let data = floats.withUnsafeBufferPointer { Data(buffer: $0) }
        try? data.write(to: cacheFile(id, index), options: .atomic)
    }
}

/// The vocal level, shared with the audio thread: a fade from full vocals to the level from
/// the moment karaoke takes hold.
final class GainBox: @unchecked Sendable {
    private let lock = NSLock()
    private var level: Float = 0
    private var fadeFrom: Double = -1

    func set(_ value: Float) { lock.withLock { level = max(0, min(1, value)) } }
    func startFade(at time: Double) { lock.withLock { fadeFrom = time } }

    /// The gain of the vocals at a song time.
    func gain(at time: Double) -> Float {
        lock.withLock {
            guard fadeFrom >= 0, time >= fadeFrom else { return level }
            let progress = Float(min(1, (time - fadeFrom) / Karaoke.fadeIn))
            return 1 - (1 - level) * progress
        }
    }
}
