import Foundation

/// `--karaoketest [videoId]`: karaoke on a cached song in the test home. Times the segments,
/// checks that joined segments match one long separation where they meet (no clicks), how much
/// of the vocals is left at 0 %, the gain law and the cache.
@MainActor
enum KaraokeTest {
    private static var failures = 0

    private static func check(_ ok: Bool, _ name: String, _ detail: String = "") {
        if !ok { failures += 1 }
        print("\(ok ? "PASS" : "FAIL") \(name)\(detail.isEmpty ? "" : " — " + detail)")
    }

    static func energy(_ x: ArraySlice<Float>) -> Double { x.reduce(0) { $0 + Double($1) * Double($1) } / Double(max(1, x.count)) }
    static func db(_ ratio: Double) -> Double { 10 * log10(max(ratio, 1e-12)) }

    static func run() async {
        let args = CommandLine.arguments
        let id = args.firstIndex(of: "--karaoketest").flatMap { args.count > $0 + 1 && !args[$0 + 1].hasPrefix("--") ? args[$0 + 1] : nil } ?? "4tlUwgtgdZA"
        let file = AppPaths.media.appendingPathComponent(id + ".webm")
        guard FileManager.default.fileExists(atPath: file.path), let separator = StemSeparator.shared, let decoded = AudioDecode.stereo(file: file) else {
            print("FAIL needs the stem model and \(id) cached in the test home's Media folder")
            exit(1)
        }
        try? FileManager.default.removeItem(at: Karaoke.folder)
        let rate = decoded.rate
        // Decoded frame j is at song time j / rate + offset; karaoke's vocals are indexed by song time.
        let shift = Int((decoded.offset * rate).rounded())
        print(String(format: "song %@: %.1f s at %.0f Hz, first frame at %.4f s (%d frames)", id, Double(decoded.left.count) / rate, rate, decoded.offset, shift))
        func song(_ frame: Int) -> Int { frame - shift }

        // Segment timing: the first must be ready within a few seconds.
        var parts: [(index: Int, vocals: [[Float]])] = []
        let count = Int((60 / Karaoke.segment).rounded(.up))
        for index in 0 ..< count {
            let started = Date()
            guard let result = Karaoke.separateSegment(file: file, index: index) else { check(false, "segment \(index) separates"); continue }
            let took = Date().timeIntervalSince(started)
            parts.append((index, result.vocals))
            let expected = Int(((Karaoke.segment + (index > 0 ? Karaoke.overlap : 0)) * rate).rounded())
            check(abs(result.vocals[0].count - expected) <= 2, "segment \(index) covers its time and the overlap", "\(result.vocals[0].count) frames, \(expected) expected")
            // The first decodes the song too; after that a segment must be ready well within its own length.
            check(took < (index == 0 ? Karaoke.segment : Karaoke.segment / 3), "segment \(index) is separated faster than it plays", String(format: "%.2f s for %.0f s", took, Karaoke.segment))
            Karaoke.save(id, index, (result.vocals, result.rate))
        }
        let reread = Karaoke.cached(id, 1)
        check(reread?.vocals[0] == parts[1].vocals[0] && reread?.rate == rate, "a separated segment is kept on disk and read back unchanged")

        // Joins: the stitched vocals against one separation of 0–60 s, around 20 s and 40 s.
        let stitched = Karaoke.stitch(parts, rate: rate)
        check(abs(stitched[0].count - Int(Double(count) * Karaoke.segment * rate)) <= 2, "stitched segments are exactly their length", "\(stitched[0].count) frames")
        let end = min(decoded.left.count, Int((Double(count) * Karaoke.segment + 2) * rate))
        if let long = separator.separate(left: Array(decoded.left[0 ..< end]), right: Array(decoded.right[0 ..< end]), rate: rate, start: 0)?.audio.last {
            for join in (1 ..< count).map({ Double($0) * Karaoke.segment }) {
                let range = Int((join - 1) * rate) ..< Int((join + 1) * rate)
                let reference = long[0][song(range.lowerBound) ..< song(range.upperBound)]
                let difference = zip(stitched[0][range], reference).map { $0 - $1 }
                // Against the song itself: what the listener would hear of the difference.
                let mix = decoded.left[song(range.lowerBound) ..< song(range.upperBound)]
                let ratio = energy(difference[...]) / max(1e-12, energy(mix))
                check(db(ratio) < -25, String(format: "at the %.0f s join the vocals match one long separation", join),
                      String(format: "difference %.1f dB of the song (vocals there %.1f dB of the song)", db(ratio), db(energy(reference) / max(1e-12, energy(mix)))))
                // No click: the largest sample step at the join is no bigger than elsewhere nearby.
                let at = Int(join * rate)
                let stepAtJoin = (at - 64 ..< at + 64).map { abs(stitched[0][$0] - stitched[0][$0 - 1]) }.max() ?? 0
                let stepNearby = (at - Int(0.5 * rate) ..< at - 64).map { abs(stitched[0][$0] - stitched[0][$0 - 1]) }.max() ?? 0
                check(stepAtJoin <= stepNearby * 1.5 + 1e-4, String(format: "no click at %.0f s", join), String(format: "step %.4f vs %.4f nearby", stepAtJoin, stepNearby))
            }
        }

        // What's left of the vocals at 0 %: the karaoke output separated again.
        let from = Int(20 * rate), to = Int(40 * rate)
        var left = Array(decoded.left[song(from) ..< song(to)]), right = Array(decoded.right[song(from) ..< song(to)])
        let vocals = (Array(stitched[0][from ..< to]), Array(stitched[1][from ..< to]))
        for i in left.indices { left[i] -= vocals.0[i]; right[i] -= vocals.1[i] }
        if let again = separator.separate(left: left, right: right, rate: rate, start: 20)?.audio.last {
            let residue = db(energy(again[0][...]) / max(1e-12, energy(vocals.0[...])))
            let level = db(energy(vocals.0[...]) / max(1e-12, energy(decoded.left[song(from) ..< song(to)])))
            check(level > -25, "the song has vocals in 20–40 s to remove", String(format: "vocals %.1f dB of the mix", level))
            check(residue < -15, "at 0 % the vocals are turned down", String(format: "%.1f dB of the vocals left", residue))
            print(String(format: "vocal residue at 0 %%: %.1f dB", residue))
        }

        // Gain law and the fade when karaoke takes hold.
        let box = GainBox()
        box.set(0)
        check(box.gain(at: 5) == 0, "Vocals 0 %: no vocals")
        box.startFade(at: 10)
        check(box.gain(at: 9) == 0 && abs(box.gain(at: 10 + Karaoke.fadeIn / 2) - 0.5) < 0.01 && box.gain(at: 10 + Karaoke.fadeIn) == 0, "vocals fade down over 0.6 s from where karaoke starts")
        box.set(0.4)
        check(abs(box.gain(at: 30) - 0.4) < 1e-6, "Vocals 40 %: 40 % of the vocals stay")
        box.set(1.5)
        check(box.gain(at: 30) == 1, "levels are kept within 0–100 %")

        // When it isn't offered.
        let video = Song(id: "v", title: "x", isVideo: true, videoType: "MUSIC_VIDEO_TYPE_OMV")
        check(Karaoke.reason(song: video, bitPerfect: false, hasModel: true)?.contains("music videos") == true, "not for music videos")
        check(Karaoke.reason(song: Song(id: id, title: "x"), bitPerfect: true, hasModel: true)?.contains("bit-perfect") == true, "not with bit-perfect output")
        check(Karaoke.reason(song: Song(id: id, title: "x"), bitPerfect: false, hasModel: false)?.contains("stem model") == true, "not without the stem model")
        check(Karaoke.reason(song: Song(id: id, title: "x"), bitPerfect: false, hasModel: true) == nil, "offered for an ordinary song")
        check(Karaoke.shared.isOn == false && Karaoke.shared.level == 0, "karaoke starts off, with the vocals at 0 % when turned on")

        print(failures == 0 ? "all karaoke checks passed" : "\(failures) karaoke checks failed")
        exit(failures == 0 ? 0 : 1)
    }
}
