import Foundation

struct LyricWord: Codable, Hashable {
    /// Includes a trailing space when the word is followed by one.
    var text: String
    var start: Double
    var end: Double
}

struct LyricLine: Codable, Hashable, Identifiable {
    var id: Int
    var start: Double
    var end: Double?
    var text: String
    /// Latin-script reading for lines written in another script.
    var romanized: String?
    var words: [LyricWord] = []
    var isBackground = false
    /// Secondary vocalist (duets): rendered trailing-aligned.
    var isSecondary = false
}

struct Lyrics: Codable {
    var provider: String
    var isSynced: Bool
    var lines: [LyricLine]
    /// User adjustment in seconds; positive values make lyrics appear later.
    var offset: Double = 0
    /// True for lyrics the listener edited; they are kept when providers are searched again.
    var userEdited: Bool?
    /// Who wrote the song, when the source credits them (shown after the last line).
    var songwriters: [String]?
}

enum LyricsText {
    /// The words of a line as one string, without trailing space.
    static func join(_ words: [LyricWord]) -> String {
        words.map(\.text).joined().trimmingCharacters(in: .whitespaces)
    }
}

/// Parses LRCLIB's Lyricsfile (YAML, version 1.0): lines with `start_ms`/`end_ms` and optional
/// words, a word's spacing kept in its text. Only the shape LRCLIB writes is read: block
/// mappings and sequences, plain, 'single' and "double" quoted scalars.
enum LyricsfileParser {
    static func parse(_ yaml: String) -> [LyricLine]? {
        var version: String?
        var instrumental = false
        var lines: [(text: String, start: Double?, end: Double?, words: [(text: String, start: Double?, end: Double?)])] = []
        var inLines = false
        var lineDash: Int?
        var wordDash: Int?
        var inWords = false
        for raw in yaml.split(omittingEmptySubsequences: true, whereSeparator: \.isNewline) {
            let line = String(raw)
            let indent = line.prefix { $0 == " " }.count
            var body = line.dropFirst(indent)
            if body.hasPrefix("#") { continue }
            let item = body.hasPrefix("- ")
            if item { body = body.dropFirst(2) }
            // Top-level keys.
            if indent == 0, !item {
                inLines = body.hasPrefix("lines:")
                if body.hasPrefix("version:") { version = scalar(body.dropFirst("version:".count)) }
                continue
            }
            if !inLines {
                if body.hasPrefix("instrumental:") { instrumental = scalar(body.dropFirst("instrumental:".count)) == "true" }
                continue
            }
            guard let colon = keyEnd(body) else { continue }
            let key = String(body[..<colon]).trimmingCharacters(in: .whitespaces)
            let value = scalar(body[body.index(after: colon)...])
            if item, lineDash == nil || indent == lineDash {
                lineDash = indent
                lines.append(("", nil, nil, []))
                inWords = false
            } else if item, inWords, !lines.isEmpty {
                if wordDash == nil { wordDash = indent }
                lines[lines.count - 1].words.append(("", nil, nil))
            }
            guard !lines.isEmpty, let lineDash else { continue }
            let isWordKey = inWords && !lines[lines.count - 1].words.isEmpty && indent > lineDash && (item || indent > (wordDash ?? indent))
            if !isWordKey, key == "words" { inWords = true; continue }
            if !isWordKey, indent > lineDash + 2 { continue }
            let number = value.flatMap(Double.init).map { $0 / 1000 }
            let last = lines.count - 1
            switch (key, isWordKey) {
            case ("text", true): lines[last].words[lines[last].words.count - 1].text = value ?? ""
            case ("start_ms", true): lines[last].words[lines[last].words.count - 1].start = number
            case ("end_ms", true): lines[last].words[lines[last].words.count - 1].end = number
            case ("text", false): lines[last].text = value ?? ""
            case ("start_ms", false): lines[last].start = number
            case ("end_ms", false): lines[last].end = number
            default: break
            }
        }
        guard version == "1.0", !instrumental else { return nil }
        var result: [LyricLine] = []
        for line in lines {
            guard let start = line.start else { continue }
            let timed = line.words.filter { !$0.text.isEmpty && $0.start != nil }
            var words: [LyricWord] = []
            for (index, word) in timed.enumerated() {
                // Spacing on its own, or before a word, belongs to the word before.
                if word.text.first?.isWhitespace == true, !words.isEmpty, !words[words.count - 1].text.hasSuffix(" ") { words[words.count - 1].text += " " }
                let trimmedLeading = String(word.text.drop { $0.isWhitespace })
                guard !trimmedLeading.isEmpty else { continue }
                let wordStart = word.start!
                let end = word.end.flatMap { $0 >= wordStart ? $0 : nil }
                    ?? timed.dropFirst(index + 1).first?.start.flatMap { $0 > wordStart ? $0 : nil }
                    ?? line.end.flatMap { $0 > wordStart ? $0 : nil }
                    ?? wordStart + 0.5
                words.append(LyricWord(text: trimmedLeading, start: wordStart, end: end))
            }
            if let last = words.indices.last { words[last].text = words[last].text.trimmingCharacters(in: .whitespaces) }
            let text = words.isEmpty ? line.text.trimmingCharacters(in: .whitespaces) : LyricsText.join(words)
            guard !text.isEmpty else { continue }
            result.append(LyricLine(id: 0, start: min(start, words.first?.start ?? start), end: max(line.end ?? 0, words.last?.end ?? 0) > 0 ? max(line.end ?? 0, words.last?.end ?? 0) : nil, text: text, words: words))
        }
        guard !result.isEmpty else { return nil }
        return result.sorted { $0.start < $1.start }.enumerated().map { index, line in var line = line; line.id = index; return line }
    }

    /// Where a key's colon is (outside quotes).
    private static func keyEnd(_ body: Substring) -> Substring.Index? {
        guard let first = body.first, first != "'" && first != "\"" else { return nil }
        return body.firstIndex(of: ":")
    }

    /// A YAML scalar: plain (trimmed), 'single' ('' is a quote) or "double" (backslash escapes).
    static func scalar(_ raw: Substring) -> String? {
        let text = raw.trimmingCharacters(in: .whitespaces)
        if text.isEmpty { return nil }
        if text.hasPrefix("'"), text.hasSuffix("'"), text.count >= 2 {
            return String(text.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
        }
        if text.hasPrefix("\""), text.hasSuffix("\""), text.count >= 2,
           let decoded = try? JSONSerialization.jsonObject(with: Data("[\(text)]".utf8)) as? [String] {
            return decoded.first
        }
        return text
    }
}

enum LyricsTime {
    /// Parses `1:02:03.456`, `1:02.345`, `9.731` and `12.5s`.
    static func parse(_ value: String?) -> Double? {
        guard var value = value?.trimmingCharacters(in: .whitespaces), !value.isEmpty else { return nil }
        if value.hasSuffix("ms"), let ms = Double(value.dropLast(2)) { return ms / 1000 }
        if value.hasSuffix("s") { value.removeLast() }
        var total = 0.0
        for part in value.split(separator: ":") {
            guard let number = Double(part) else { return nil }
            total = total * 60 + number
        }
        return total
    }
}

/// Parses Apple-style TTML (as served by BetterLyrics) including word timing, background
/// vocals and duet agents.
final class TTMLParser: NSObject, XMLParserDelegate {
    private var lines: [LyricLine] = []
    private var inBody = false
    private var paragraphDepth = 0

    private var lineStart = 0.0
    private var lineEnd: Double?
    private var lineAgent: String?
    private var mainWords: [LyricWord] = []
    private var backgroundWords: [LyricWord] = []
    private var plainText = ""

    private var agents: [String] = []
    private var spanStack: [SpanKind] = []
    private var currentWord: LyricWord?

    private enum SpanKind { case word, background, ignored, other }

    static func parse(_ ttml: String) -> [LyricLine] {
        let delegate = TTMLParser()
        let parser = XMLParser(data: Data(ttml.utf8))
        parser.delegate = delegate
        parser.parse()
        return delegate.lines.sorted { $0.start < $1.start }.enumerated().map { index, line in
            var line = line
            line.id = index
            return line
        }
    }

    /// The songwriters Apple-style TTML credits in its head (`<songwriter>` elements).
    static func songwriters(_ ttml: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: "<(?:[a-z]+:)?songwriter>([^<]+)</(?:[a-z]+:)?songwriter>") else { return nil }
        let range = NSRange(ttml.startIndex..., in: ttml)
        var names: [String] = []
        for match in regex.matches(in: ttml, range: range) {
            guard let found = Range(match.range(at: 1), in: ttml) else { continue }
            let name = ttml[found].trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty, !names.contains(name) { names.append(name) }
        }
        return names.isEmpty ? nil : names
    }

    private var isIgnoring: Bool { spanStack.contains(.ignored) }
    private var isBackground: Bool { spanStack.contains(.background) }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        switch name {
        case "body":
            inBody = true
        case "p" where inBody:
            paragraphDepth += 1
            lineStart = LyricsTime.parse(attributes["begin"]) ?? 0
            lineEnd = LyricsTime.parse(attributes["end"])
            lineAgent = attributes["ttm:agent"]
            if let agent = lineAgent, !agents.contains(agent) { agents.append(agent) }
            mainWords = []
            backgroundWords = []
            plainText = ""
            spanStack = []
        case "span" where paragraphDepth > 0:
            let role = attributes["ttm:role"] ?? ""
            if role == "x-bg" {
                spanStack.append(.background)
            } else if role.hasPrefix("x-") {
                spanStack.append(.ignored)
            } else if let begin = LyricsTime.parse(attributes["begin"]), !isIgnoring {
                spanStack.append(.word)
                currentWord = LyricWord(text: "", start: begin, end: LyricsTime.parse(attributes["end"]) ?? begin)
            } else {
                spanStack.append(.other)
            }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard paragraphDepth > 0, !isIgnoring else { return }
        if currentWord != nil {
            currentWord?.text += string
            return
        }
        let hasWords = !(mainWords.isEmpty && backgroundWords.isEmpty)
        if string.allSatisfy(\.isWhitespace) {
            // Whitespace between word spans marks a word boundary.
            if isBackground, !backgroundWords.isEmpty {
                if !backgroundWords[backgroundWords.count - 1].text.hasSuffix(" ") { backgroundWords[backgroundWords.count - 1].text += " " }
            } else if !mainWords.isEmpty {
                if !mainWords[mainWords.count - 1].text.hasSuffix(" ") { mainWords[mainWords.count - 1].text += " " }
            } else if !hasWords, !plainText.isEmpty {
                plainText += " "
            }
        } else if !hasWords {
            plainText += string
        }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        switch name {
        case "body":
            inBody = false
        case "span" where paragraphDepth > 0:
            guard let kind = spanStack.popLast() else { return }
            if kind == .word, let word = currentWord {
                currentWord = nil
                guard !word.text.isEmpty else { return }
                if isBackground { backgroundWords.append(word) } else { mainWords.append(word) }
            }
        case "p" where paragraphDepth > 0:
            paragraphDepth -= 1
            finishLine()
        default:
            break
        }
    }

    private func finishLine() {
        let secondary = lineAgent.flatMap { agents.firstIndex(of: $0) }.map { $0 % 2 == 1 } ?? false
        if !mainWords.isEmpty {
            lines.append(LyricLine(
                id: 0,
                start: mainWords.first?.start ?? lineStart,
                end: lineEnd ?? mainWords.last?.end,
                text: Self.join(mainWords),
                words: Self.trimmed(mainWords),
                isSecondary: secondary
            ))
        } else {
            let text = plainText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                lines.append(LyricLine(id: 0, start: lineStart, end: lineEnd, text: text, isSecondary: secondary))
            }
        }
        if !backgroundWords.isEmpty {
            lines.append(LyricLine(
                id: 0,
                start: backgroundWords.first?.start ?? lineStart,
                end: backgroundWords.last?.end,
                text: Self.join(backgroundWords),
                words: Self.trimmed(backgroundWords),
                isBackground: true,
                isSecondary: secondary
            ))
        }
    }

    private static func join(_ words: [LyricWord]) -> String {
        words.map(\.text).joined().trimmingCharacters(in: .whitespaces)
    }

    private static func trimmed(_ words: [LyricWord]) -> [LyricWord] {
        var words = words
        if let last = words.indices.last {
            words[last].text = words[last].text.trimmingCharacters(in: .whitespaces)
        }
        return words
    }
}

/// Parses LRC, including the enhanced `<mm:ss.xx>` per-word variant.
enum LRCParser {
    static func parse(_ lrc: String) -> [LyricLine] {
        var entries: [(start: Double, text: String, words: [LyricWord])] = []
        for rawLine in lrc.split(whereSeparator: \.isNewline) {
            var rest = Substring(rawLine)
            var stamps: [Double] = []
            while let match = rest.prefixMatch(of: #/\s*\[(\d+):(\d+(?:[.:]\d+)?)\]/#) {
                let seconds = (Double(match.1) ?? 0) * 60 + (Double(match.2.replacingOccurrences(of: ":", with: ".")) ?? 0)
                stamps.append(seconds)
                rest = rest[match.range.upperBound...]
            }
            guard !stamps.isEmpty else { continue }
            let (text, words) = parseWords(String(rest), lineStart: stamps[0])
            for stamp in stamps { entries.append((stamp, text, words)) }
        }
        entries.sort { $0.start < $1.start }
        return entries.enumerated().map { index, entry in
            let nextStart = index + 1 < entries.count ? entries[index + 1].start : nil
            var words = entry.words
            if let last = words.indices.last, words[last].end <= words[last].start {
                words[last].end = nextStart.map { min($0, words[last].start + 2) } ?? words[last].start + 1
            }
            return LyricLine(id: index, start: entry.start, end: nextStart, text: entry.text, words: words)
        }
    }

    static func parseWords(_ body: String, lineStart: Double) -> (String, [LyricWord]) {
        let pattern = #/<(\d+):(\d+(?:\.\d+)?)>/#
        let matches = body.matches(of: pattern)
        guard !matches.isEmpty else { return (body.trimmingCharacters(in: .whitespaces), []) }
        var words: [LyricWord] = []
        // Text before the first word stamp ("[00:12.00]Oh <00:12.40>yeah") is sung from the
        // line's start; it used to be dropped (Metrolist 14.1 fixed the same in its parser).
        let lead = String(body[body.startIndex ..< matches[0].range.lowerBound])
        if !lead.trimmingCharacters(in: .whitespaces).isEmpty {
            words.append(LyricWord(text: lead.drop(while: \.isWhitespace).description, start: lineStart, end: lineStart))
        }
        for (index, match) in matches.enumerated() {
            let start = (Double(match.1) ?? 0) * 60 + (Double(match.2) ?? 0)
            let textEnd = index + 1 < matches.count ? matches[index + 1].range.lowerBound : body.endIndex
            let text = String(body[match.range.upperBound ..< textEnd])
            if let last = words.indices.last { words[last].end = start }
            if !text.trimmingCharacters(in: .whitespaces).isEmpty {
                words.append(LyricWord(text: text, start: start, end: start))
            }
        }
        let text = words.map(\.text).joined().trimmingCharacters(in: .whitespaces)
        return (text, words)
    }
}

/// Writes lines back as LRC, with `<mm:ss.xx>` word tags where the line has word timing, so an
/// edited line keeps what the provider knew.
enum LRCWriter {
    static func stamp(_ seconds: Double) -> String {
        let hundredths = Int((max(0, seconds) * 100).rounded())
        return String(format: "%02d:%02d.%02d", hundredths / 6000, (hundredths / 100) % 60, hundredths % 100)
    }

    static func write(_ lines: [LyricLine]) -> String {
        lines.map { line in
            let body = line.words.isEmpty ? line.text : line.words.map { "<\(stamp($0.start))>\($0.text)" }.joined()
            return "[\(stamp(line.start))]\(body)"
        }.joined(separator: "\n")
    }
}
