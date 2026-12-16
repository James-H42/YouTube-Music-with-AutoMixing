import AVFoundation
import Foundation

/// The tags of a music file, read without changing it: ID3v2 (MP3, and inside WAV and
/// AIFF), MP4/iTunes atoms (M4A, ALAC, AAC, E-AC-3), FLAC and Ogg Vorbis comments and RIFF
/// INFO. AVFoundation's metadata reader fills anything the readers here leave out.
struct FileTags: Equatable {
    var title: String?
    var artist: String?
    var albumArtist: String?
    var album: String?
    var track: Int?
    var trackCount: Int?
    var disc: Int?
    var year: Int?
    var genre: String?
    var isrc: String?
    var barcode: String?
    var musicBrainzRecording: String?
    var musicBrainzRelease: String?
    var musicBrainzReleaseGroup: String?
    var artwork: Data?
    /// From the file itself, where the container says (FLAC STREAMINFO, ALAC).
    var bitDepth: Int?
    /// E-AC-3 with Joint Object Coding: Dolby Atmos (from the MP4 `dec3` box).
    var atmos = false

    mutating func fill(from other: FileTags) {
        title = title ?? other.title
        artist = artist ?? other.artist
        albumArtist = albumArtist ?? other.albumArtist
        album = album ?? other.album
        track = track ?? other.track
        trackCount = trackCount ?? other.trackCount
        disc = disc ?? other.disc
        year = year ?? other.year
        genre = genre ?? other.genre
        isrc = isrc ?? other.isrc
        barcode = barcode ?? other.barcode
        musicBrainzRecording = musicBrainzRecording ?? other.musicBrainzRecording
        musicBrainzRelease = musicBrainzRelease ?? other.musicBrainzRelease
        musicBrainzReleaseGroup = musicBrainzReleaseGroup ?? other.musicBrainzReleaseGroup
        artwork = artwork ?? other.artwork
        bitDepth = bitDepth ?? other.bitDepth
        atmos = atmos || other.atmos
    }

    /// "3/12" → (3, 12); garbage gives nil.
    static func numberPair(_ text: String?) -> (Int?, Int?) {
        guard let text else { return (nil, nil) }
        let parts = text.split(separator: "/", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        let first = parts.first.flatMap { Int($0) }.flatMap { $0 > 0 && $0 < 1000 ? $0 : nil }
        let second = parts.count > 1 ? Int(parts[1]).flatMap { $0 > 0 && $0 < 1000 ? $0 : nil } : nil
        return (first, second)
    }

    /// The first four-digit year in a date ("2007-09-11", "2007").
    static func year(_ text: String?) -> Int? {
        guard let text, let range = text.range(of: #"(1[89]|20)\d\d"#, options: .regularExpression) else { return nil }
        return Int(text[range])
    }

    /// A tag key → field, shared by Vorbis comments, MP4 freeform atoms and ID3 TXXX frames.
    mutating func set(_ key: String, _ rawValue: String) {
        let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0")))
        guard !value.isEmpty else { return }
        switch key.uppercased().replacingOccurrences(of: " ", with: "_") {
        case "TITLE": title = title ?? value
        case "ARTIST": artist = artist ?? value
        case "ALBUMARTIST", "ALBUM_ARTIST": albumArtist = albumArtist ?? value
        case "ALBUM": album = album ?? value
        case "TRACKNUMBER", "TRACK":
            let pair = Self.numberPair(value)
            track = track ?? pair.0
            trackCount = trackCount ?? pair.1
        case "TRACKTOTAL", "TOTALTRACKS": trackCount = trackCount ?? Self.numberPair(value).0
        case "DISCNUMBER", "DISC": disc = disc ?? Self.numberPair(value).0
        case "DATE", "YEAR", "ORIGINALDATE": year = year ?? Self.year(value)
        case "GENRE": genre = genre ?? value
        case "ISRC", "TSRC": isrc = isrc ?? value.uppercased().replacingOccurrences(of: "-", with: "")
        case "BARCODE", "UPC", "EAN": barcode = barcode ?? value.filter(\.isNumber)
        case "MUSICBRAINZ_TRACKID", "MUSICBRAINZ_RECORDINGID", "MUSICBRAINZ_TRACK_ID":
            musicBrainzRecording = musicBrainzRecording ?? Self.uuid(value)
        case "MUSICBRAINZ_ALBUMID", "MUSICBRAINZ_ALBUM_ID", "MUSICBRAINZ_RELEASEID":
            musicBrainzRelease = musicBrainzRelease ?? Self.uuid(value)
        case "MUSICBRAINZ_RELEASEGROUPID", "MUSICBRAINZ_RELEASE_GROUP_ID":
            musicBrainzReleaseGroup = musicBrainzReleaseGroup ?? Self.uuid(value)
        default: break
        }
    }

    /// A MusicBrainz id, only when it is one.
    static func uuid(_ text: String) -> String? {
        let lower = text.lowercased().trimmingCharacters(in: .whitespaces)
        return lower.range(of: #"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$"#, options: .regularExpression) != nil ? lower : nil
    }
}

/// What a file holds, as Core Audio opens it.
struct AudioProbe: Equatable {
    var codec: String
    var sampleRate: Double
    var bitDepth: Int?
    var channels: Int
    var duration: Double

    var isLossless: Bool { ["FLAC", "ALAC", "WAV", "AIFF", "PCM"].contains(codec) }

    static func read(_ url: URL) -> AudioProbe? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let description = file.fileFormat.streamDescription.pointee
        let rate = file.fileFormat.sampleRate
        guard rate > 0, file.length > 0 else { return nil }
        var depth: Int?
        let codec: String
        switch description.mFormatID {
        case kAudioFormatFLAC: codec = "FLAC"; depth = Self.losslessDepth(description.mFormatFlags)
        case kAudioFormatAppleLossless: codec = "ALAC"; depth = Self.losslessDepth(description.mFormatFlags)
        case kAudioFormatMPEGLayer3: codec = "MP3"
        case kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2, kAudioFormatMPEG4AAC_LD, kAudioFormatMPEG4AAC_ELD: codec = "AAC"
        case kAudioFormatOpus: codec = "Opus"
        case kAudioFormatEnhancedAC3: codec = "E-AC-3"
        case kAudioFormatAC3: codec = "AC-3"
        case kAudioFormatLinearPCM:
            let ext = url.pathExtension.lowercased()
            codec = ext == "wav" || ext == "wave" ? "WAV" : (ext == "aif" || ext == "aiff" || ext == "aifc") ? "AIFF" : "PCM"
            depth = Int(description.mBitsPerChannel)
        default:
            codec = Self.fourCC(description.mFormatID)
        }
        return AudioProbe(codec: codec, sampleRate: rate, bitDepth: depth, channels: Int(file.fileFormat.channelCount), duration: Double(file.length) / rate)
    }

    /// Core Audio's source bit depth flags for ALAC and FLAC.
    static func losslessDepth(_ flags: UInt32) -> Int? {
        switch flags {
        case 1: 16
        case 2: 20
        case 3: 24
        case 4: 32
        default: nil
        }
    }

    static func fourCC(_ value: UInt32) -> String {
        let bytes = [24, 16, 8, 0].map { UInt8((value >> UInt32($0)) & 0xFF) }
        return String(bytes: bytes, encoding: .ascii)?.trimmingCharacters(in: .whitespaces) ?? "?"
    }
}

enum TagReader {
    /// Reads at most this much of a file for its tags (artwork can make tags large).
    static let headLimit = 16 * 1024 * 1024

    static func read(_ url: URL) -> FileTags {
        var tags = FileTags()
        guard let handle = try? FileHandle(forReadingFrom: url) else { return tags }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 64 * 1024)) ?? Data()
        let bytes = [UInt8](head.prefix(12))
        if bytes.starts(with: Array("ID3".utf8)) {
            tags.fill(from: ID3.read(whole(handle, head: head)))
        } else if bytes.starts(with: Array("fLaC".utf8)) {
            tags.fill(from: FLAC.read(whole(handle, head: head)))
        } else if bytes.starts(with: Array("OggS".utf8)) {
            tags.fill(from: Ogg.read(whole(handle, head: head)))
        } else if bytes.count >= 12, bytes[4 ..< 8].elementsEqual(Array("ftyp".utf8)) {
            tags.fill(from: MP4.read(handle))
        } else if bytes.starts(with: Array("RIFF".utf8)) || bytes.starts(with: Array("FORM".utf8)) {
            tags.fill(from: RIFF.read(whole(handle, head: head)))
        }
        return tags
    }

    private static func whole(_ handle: FileHandle, head: Data) -> Data {
        try? handle.seek(toOffset: 0)
        return (try? handle.read(upToCount: headLimit)) ?? head
    }

    /// AVFoundation's common metadata, for whatever the readers above missed.
    static func avFallback(_ url: URL) async -> FileTags {
        var tags = FileTags()
        let asset = AVURLAsset(url: url)
        guard let items = try? await asset.load(.commonMetadata) else { return tags }
        for item in items {
            guard let key = item.commonKey else { continue }
            switch key {
            case .commonKeyTitle: tags.title = try? await item.load(.stringValue)
            case .commonKeyArtist: tags.artist = try? await item.load(.stringValue)
            case .commonKeyAlbumName: tags.album = try? await item.load(.stringValue)
            case .commonKeyArtwork: tags.artwork = try? await item.load(.dataValue)
            case .commonKeyCreationDate: tags.year = FileTags.year(try? await item.load(.stringValue))
            default: break
            }
        }
        return tags
    }

    // MARK: Byte helpers

    fileprivate static func be(_ data: [UInt8], _ at: Int, _ count: Int) -> Int {
        guard at >= 0, at + count <= data.count else { return 0 }
        return data[at ..< at + count].reduce(0) { $0 << 8 | Int($1) }
    }

    fileprivate static func le(_ data: [UInt8], _ at: Int, _ count: Int) -> Int {
        guard at >= 0, at + count <= data.count else { return 0 }
        return data[at ..< at + count].reversed().reduce(0) { $0 << 8 | Int($1) }
    }

    fileprivate static func text(_ bytes: ArraySlice<UInt8>) -> String {
        String(decoding: bytes, as: UTF8.self)
    }

    /// Vorbis comments (FLAC, Ogg): little-endian lengths, "KEY=value" strings.
    fileprivate static func vorbisComments(_ data: [UInt8], from start: Int, into tags: inout FileTags) {
        var at = start
        let vendor = le(data, at, 4)
        at += 4 + vendor
        let count = le(data, at, 4)
        at += 4
        for _ in 0 ..< min(count, 10_000) {
            let length = le(data, at, 4)
            at += 4
            guard length >= 0, at + length <= data.count else { return }
            let comment = text(data[at ..< at + length])
            at += length
            guard let equals = comment.firstIndex(of: "=") else { continue }
            let key = String(comment[..<equals])
            let value = String(comment[comment.index(after: equals)...])
            if key.uppercased() == "METADATA_BLOCK_PICTURE", tags.artwork == nil, let picture = Data(base64Encoded: value) {
                tags.artwork = FLAC.picture([UInt8](picture), from: 0)
            } else {
                tags.set(key, value)
            }
        }
    }
}

// MARK: - ID3v2

enum ID3 {
    static func read(_ blob: Data) -> FileTags {
        var tags = FileTags()
        let data = [UInt8](blob)
        guard data.count >= 10, data.starts(with: Array("ID3".utf8)) else { return tags }
        let version = Int(data[3])
        let flags = data[5]
        let size = syncsafe(data, 6)
        let end = min(data.count, 10 + size)
        var at = 10
        if flags & 0x40 != 0 { at += version >= 4 ? syncsafe(data, at) : TagReader.be(data, at, 4) + 4 }
        let idLength = version == 2 ? 3 : 4
        let headerLength = version == 2 ? 6 : 10
        while at + headerLength <= end {
            let id = TagReader.text(data[at ..< at + idLength])
            guard id.allSatisfy({ $0.isUppercase || $0.isNumber }), id.first != "\0" else { break }
            let length = version == 2 ? TagReader.be(data, at + 3, 3) : (version >= 4 ? syncsafe(data, at + 4) : TagReader.be(data, at + 4, 4))
            let body = at + headerLength
            guard length > 0, body + length <= end else { break }
            let frame = Array(data[body ..< body + length])
            apply(id, frame, to: &tags)
            at = body + length
        }
        return tags
    }

    static func syncsafe(_ data: [UInt8], _ at: Int) -> Int {
        guard at + 4 <= data.count else { return 0 }
        return data[at ..< at + 4].reduce(0) { $0 << 7 | Int($1 & 0x7F) }
    }

    private static func apply(_ id: String, _ frame: [UInt8], to tags: inout FileTags) {
        switch id {
        case "TIT2", "TT2": tags.set("TITLE", string(frame))
        case "TPE1", "TP1": tags.set("ARTIST", string(frame))
        case "TPE2", "TP2": tags.set("ALBUMARTIST", string(frame))
        case "TALB", "TAL": tags.set("ALBUM", string(frame))
        case "TRCK", "TRK": tags.set("TRACKNUMBER", string(frame))
        case "TPOS", "TPA": tags.set("DISCNUMBER", string(frame))
        case "TDRC", "TYER", "TYE", "TDOR": tags.set("DATE", string(frame))
        case "TCON", "TCO": tags.set("GENRE", genre(string(frame)))
        case "TSRC", "TRC": tags.set("ISRC", string(frame))
        case "TXXX", "TXX":
            let parts = strings(frame)
            if parts.count >= 2 { tags.set(parts[0], parts[1]) }
        case "UFID":
            if let zero = frame.firstIndex(of: 0), TagReader.text(frame[..<zero]) == "http://musicbrainz.org" {
                tags.set("MUSICBRAINZ_TRACKID", TagReader.text(frame[(zero + 1)...]))
            }
        case "APIC":
            guard tags.artwork == nil, let encoding = frame.first else { return }
            var at = 1
            while at < frame.count, frame[at] != 0 { at += 1 } // MIME type
            at += 2 // its terminator and the picture type
            at = skipString(frame, from: at, encoding: encoding)
            if at < frame.count { tags.artwork = Data(frame[at...]) }
        case "PIC":
            guard tags.artwork == nil, let encoding = frame.first else { return }
            let at = skipString(frame, from: 5, encoding: encoding)
            if at < frame.count { tags.artwork = Data(frame[at...]) }
        default: break
        }
    }

    /// "(17)Rock" and "17" → "Rock" is not worth a table; the text form is kept as given.
    private static func genre(_ text: String) -> String {
        text.replacingOccurrences(of: #"^\(\d+\)"#, with: "", options: .regularExpression)
    }

    private static func skipString(_ frame: [UInt8], from start: Int, encoding: UInt8) -> Int {
        var at = start
        if encoding == 1 || encoding == 2 {
            while at + 1 < frame.count, !(frame[at] == 0 && frame[at + 1] == 0) { at += 2 }
            return at + 2
        }
        while at < frame.count, frame[at] != 0 { at += 1 }
        return at + 1
    }

    static func string(_ frame: [UInt8]) -> String { strings(frame).first ?? "" }

    /// A text frame's strings (several, separated by nulls, in ID3v2.4 and TXXX).
    static func strings(_ frame: [UInt8]) -> [String] {
        guard let encoding = frame.first else { return [] }
        let body = Array(frame.dropFirst())
        let text: String
        switch encoding {
        case 0: text = String(bytes: body, encoding: .isoLatin1) ?? ""
        case 1: text = String(bytes: body, encoding: .utf16) ?? ""
        case 2: text = String(bytes: body, encoding: .utf16BigEndian) ?? ""
        default: text = String(decoding: body, as: UTF8.self)
        }
        return text.components(separatedBy: "\0").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\u{FEFF}")) }.filter { !$0.isEmpty }
    }
}

// MARK: - FLAC

enum FLAC {
    static func read(_ blob: Data) -> FileTags {
        var tags = FileTags()
        let data = [UInt8](blob)
        var at = 4
        while at + 4 <= data.count {
            let header = data[at]
            let type = header & 0x7F
            let length = TagReader.be(data, at + 1, 3)
            let body = at + 4
            guard body + length <= data.count else { break }
            switch type {
            case 0 where length >= 18:
                // STREAMINFO: bits per sample sit across bytes 12–13.
                let bits = Int((data[body + 12] & 0x01) << 4 | (data[body + 13] >> 4)) + 1
                tags.bitDepth = bits
            case 4: TagReader.vorbisComments(data, from: body, into: &tags)
            case 6 where tags.artwork == nil: tags.artwork = picture(data, from: body)
            default: break
            }
            if header & 0x80 != 0 { break }
            at = body + length
        }
        return tags
    }

    /// A FLAC PICTURE block's image (also the base64 METADATA_BLOCK_PICTURE comment).
    static func picture(_ data: [UInt8], from start: Int) -> Data? {
        var at = start + 4
        let mime = TagReader.be(data, at, 4)
        at += 4 + mime
        let description = TagReader.be(data, at, 4)
        at += 4 + description + 16
        let length = TagReader.be(data, at, 4)
        at += 4
        guard length > 0, at + length <= data.count else { return nil }
        return Data(data[at ..< at + length])
    }
}

// MARK: - Ogg

enum Ogg {
    static func read(_ blob: Data) -> FileTags {
        var tags = FileTags()
        let packets = self.packets([UInt8](blob), limit: 3)
        guard packets.count >= 2 else { return tags }
        let second = packets[1]
        if second.starts(with: Array("OpusTags".utf8)) {
            TagReader.vorbisComments(second, from: 8, into: &tags)
        } else if second.count > 7, second[0] == 3, second[1 ..< 7].elementsEqual(Array("vorbis".utf8)) {
            TagReader.vorbisComments(second, from: 7, into: &tags)
        } else if packets[0].count > 5, packets[0][0] == 0x7F, packets[0][1 ..< 5].elementsEqual(Array("FLAC".utf8)) {
            // Ogg FLAC: the comment block, after its 4-byte block header.
            TagReader.vorbisComments(second, from: 4, into: &tags)
        }
        return tags
    }

    /// The first packets of the first logical stream, joined across pages.
    static func packets(_ data: [UInt8], limit: Int) -> [[UInt8]] {
        var packets: [[UInt8]] = []
        var current: [UInt8] = []
        var at = 0
        var serial: Int?
        while at + 27 <= data.count, packets.count < limit, data[at ..< at + 4].elementsEqual(Array("OggS".utf8)) {
            let pageSerial = TagReader.le(data, at + 14, 4)
            let segments = Int(data[at + 26])
            let table = at + 27
            guard table + segments <= data.count else { break }
            var body = table + segments
            if serial == nil { serial = pageSerial }
            for index in 0 ..< segments {
                let lace = Int(data[table + index])
                guard body + lace <= data.count else { return packets }
                if pageSerial == serial { current += data[body ..< body + lace] }
                body += lace
                if lace < 255, pageSerial == serial {
                    packets.append(current)
                    current = []
                    if packets.count >= limit { return packets }
                }
            }
            at = body
        }
        return packets
    }
}

// MARK: - MP4

enum MP4 {
    static func read(_ handle: FileHandle) -> FileTags {
        var tags = FileTags()
        guard let moov = topLevel("moov", in: handle) else { return tags }
        let data = [UInt8](moov)
        if let ilst = find(["udta", "meta", "ilst"], in: data, from: 0, to: data.count, metaOffsets: true) {
            items(data, ilst.start, ilst.end, into: &tags)
        }
        // The sample description: ALAC bit depth and E-AC-3's Atmos flag.
        if let dec3 = search(Array("dec3".utf8), in: data) {
            tags.atmos = atmos(dec3: data, at: dec3)
        }
        if let alac = search(Array("alac".utf8), in: data), let cookie = search(Array("alac".utf8), in: data, from: alac + 4) {
            // ALACSpecificConfig: frameLength (4), compatibleVersion (1), bitDepth (1).
            let depth = Int(TagReader.be(data, cookie + 4 + 4 + 4 + 1, 1))
            if [16, 20, 24, 32].contains(depth) { tags.bitDepth = depth }
        }
        return tags
    }

    /// Reads one top-level box whole (`moov` is small next to the audio).
    static func topLevel(_ name: String, in handle: FileHandle) -> Data? {
        var offset: UInt64 = 0
        let end = (try? handle.seekToEnd()) ?? 0
        while offset + 8 <= end {
            try? handle.seek(toOffset: offset)
            guard let header = try? handle.read(upToCount: 16), header.count >= 8 else { return nil }
            let bytes = [UInt8](header)
            var size = UInt64(TagReader.be(bytes, 0, 4))
            let type = String(decoding: bytes[4 ..< 8], as: UTF8.self)
            var headerSize: UInt64 = 8
            if size == 1, bytes.count >= 16 { size = UInt64(TagReader.be(bytes, 8, 8)); headerSize = 16 }
            if size == 0 { size = end - offset }
            guard size >= headerSize else { return nil }
            if type == name {
                guard size < 64 * 1024 * 1024 else { return nil }
                try? handle.seek(toOffset: offset + headerSize)
                return try? handle.read(upToCount: Int(size - headerSize))
            }
            offset += size
        }
        return nil
    }

    /// The body range of a nested box path. `meta` is a full box: 4 bytes of version and flags.
    static func find(_ path: [String], in data: [UInt8], from start: Int, to end: Int, metaOffsets: Bool) -> (start: Int, end: Int)? {
        guard let name = path.first else { return (start, end) }
        var at = start
        while at + 8 <= end {
            let size = TagReader.be(data, at, 4)
            let type = String(decoding: data[at + 4 ..< at + 8], as: UTF8.self)
            guard size >= 8, at + size <= end else { return nil }
            if type == name {
                let body = at + 8 + (type == "meta" && metaOffsets ? 4 : 0)
                return find(Array(path.dropFirst()), in: data, from: body, to: at + size, metaOffsets: metaOffsets)
            }
            at += size
        }
        return nil
    }

    private static func items(_ data: [UInt8], _ start: Int, _ end: Int, into tags: inout FileTags) {
        var at = start
        while at + 8 <= end {
            let size = TagReader.be(data, at, 4)
            guard size >= 8, at + size <= end else { return }
            let type = Array(data[at + 4 ..< at + 8])
            let name = String(decoding: type.dropFirst(type.first == 0xA9 ? 1 : 0), as: UTF8.self)
            let body = at + 8
            let itemEnd = at + size
            if type == Array("----".utf8) {
                var key = ""
                var value = ""
                var inner = body
                while inner + 8 <= itemEnd {
                    let innerSize = TagReader.be(data, inner, 4)
                    guard innerSize >= 8, inner + innerSize <= itemEnd else { break }
                    let innerType = String(decoding: data[inner + 4 ..< inner + 8], as: UTF8.self)
                    if innerType == "name" { key = TagReader.text(data[inner + 12 ..< inner + innerSize]) }
                    if innerType == "data", inner + 16 <= inner + innerSize { value = TagReader.text(data[inner + 16 ..< inner + innerSize]) }
                    inner += innerSize
                }
                switch key {
                case "MusicBrainz Track Id": tags.set("MUSICBRAINZ_TRACKID", value)
                case "MusicBrainz Album Id": tags.set("MUSICBRAINZ_ALBUMID", value)
                case "MusicBrainz Release Group Id": tags.set("MUSICBRAINZ_RELEASEGROUPID", value)
                default: tags.set(key, value)
                }
            } else if let payload = dataAtom(data, body, itemEnd) {
                let text = TagReader.text(payload)
                switch type.first == 0xA9 ? "©" + name : name {
                case "©nam": tags.set("TITLE", text)
                case "©ART": tags.set("ARTIST", text)
                case "aART": tags.set("ALBUMARTIST", text)
                case "©alb": tags.set("ALBUM", text)
                case "©day": tags.set("DATE", text)
                case "©gen": tags.set("GENRE", text)
                case "trkn", "disk":
                    let pair = Array(payload)
                    let number = TagReader.be(pair, 2, 2)
                    let total = TagReader.be(pair, 4, 2)
                    if name == "trkn" {
                        tags.track = tags.track ?? (number > 0 ? number : nil)
                        tags.trackCount = tags.trackCount ?? (total > 0 ? total : nil)
                    } else {
                        tags.disc = tags.disc ?? (number > 0 ? number : nil)
                    }
                case "covr": if tags.artwork == nil { tags.artwork = Data(payload) }
                default: break
                }
            }
            at = itemEnd
        }
    }

    /// The payload of an item's first `data` atom (after type and locale).
    private static func dataAtom(_ data: [UInt8], _ start: Int, _ end: Int) -> ArraySlice<UInt8>? {
        guard start + 16 <= end, String(decoding: data[start + 4 ..< start + 8], as: UTF8.self) == "data" else { return nil }
        let size = TagReader.be(data, start, 4)
        guard size >= 16, start + size <= end else { return nil }
        return data[start + 16 ..< start + size]
    }

    static func search(_ needle: [UInt8], in data: [UInt8], from start: Int = 0) -> Int? {
        guard needle.count <= data.count, start <= data.count - needle.count else { return nil }
        var at = start
        while at <= data.count - needle.count {
            if data[at] == needle[0], data[at ..< at + needle.count].elementsEqual(needle) { return at }
            at += 1
        }
        return nil
    }

    /// `dec3` (ETSI TS 102 366 Annex F): after the independent substreams, an optional byte
    /// holds `flag_ec3_extension_type_a`, set for Joint Object Coding (Dolby Atmos).
    /// `at` points at the type ("dec3"); the box size is the 4 bytes before it.
    static func atmos(dec3 data: [UInt8], at: Int) -> Bool {
        let size = TagReader.be(data, at - 4, 4)
        let body = at + 4
        let end = at - 4 + size
        guard size >= 13, end <= data.count else { return false }
        // data_rate (13 bits) and num_ind_sub (3 bits).
        let substreams = (TagReader.be(data, body, 2) & 0x7) + 1
        var cursor = body + 2
        for _ in 0 ..< substreams {
            // fscod 2, bsid 5, reserved 1, asvc 1, bsmod 3, acmod 3, lfeon 1, reserved 3, num_dep_sub 4, then 9 bits chan_loc or 1 reserved
            guard cursor + 3 <= end else { return false }
            let dependents = (Int(data[cursor + 2]) >> 1) & 0x0F
            cursor += dependents > 0 ? 4 : 3
        }
        guard cursor + 2 <= end else { return false }
        return data[cursor] & 0x01 != 0
    }
}

// MARK: - RIFF (WAV) and AIFF

enum RIFF {
    static func read(_ blob: Data) -> FileTags {
        var tags = FileTags()
        let data = [UInt8](blob)
        guard data.count >= 12 else { return tags }
        let littleEndian = data.starts(with: Array("RIFF".utf8))
        var at = 12
        while at + 8 <= data.count {
            let id = TagReader.text(data[at ..< at + 4])
            let size = littleEndian ? TagReader.le(data, at + 4, 4) : TagReader.be(data, at + 4, 4)
            let body = at + 8
            guard size >= 0, body + size <= data.count else { break }
            if id.lowercased() == "id3 " {
                tags.fill(from: ID3.read(Data(data[body ..< body + size])))
            } else if id == "LIST", size >= 4, TagReader.text(data[body ..< body + 4]) == "INFO" {
                var inner = body + 4
                while inner + 8 <= body + size {
                    let key = TagReader.text(data[inner ..< inner + 4])
                    let length = TagReader.le(data, inner + 4, 4)
                    guard inner + 8 + length <= body + size else { break }
                    let value = TagReader.text(data[inner + 8 ..< inner + 8 + length])
                    switch key {
                    case "INAM": tags.set("TITLE", value)
                    case "IART": tags.set("ARTIST", value)
                    case "IPRD": tags.set("ALBUM", value)
                    case "ITRK", "IPRT": tags.set("TRACKNUMBER", value)
                    case "ICRD": tags.set("DATE", value)
                    case "IGNR": tags.set("GENRE", value)
                    default: break
                    }
                    inner += 8 + length + (length & 1)
                }
            }
            at = body + size + (size & 1)
        }
        return tags
    }
}
