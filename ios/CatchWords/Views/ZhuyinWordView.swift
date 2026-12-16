import SwiftUI

nonisolated struct ZhuyinUnit: Hashable, Sendable {
    let char: String
    let body: [String]
    let tone: String
    let neutral: Bool
    var hasReading: Bool { !body.isEmpty }
}

/// zhuyin-layout.ts `pairZhuyin`: one syllable per Han character, or nil (then the reading goes below).
nonisolated enum ZhuyinLayout {
    static func isHan(_ c: Character) -> Bool {
        c.unicodeScalars.contains { s in
            (0x3400...0x4DBF).contains(s.value) || (0x4E00...0x9FFF).contains(s.value) || s.value == 0x3005 || s.value == 0x3007
        }
    }

    private static let allowed: CharacterSet = {
        var set = CharacterSet(charactersIn: "ˊˇˋ˙")
        if let a = Unicode.Scalar(0x3105), let b = Unicode.Scalar(0x312F) {
            set.formUnion(CharacterSet(charactersIn: a...b))
        }
        return set
    }()

    /// A reading as zhuyin: the character 一 written for the letter ㄧ (cards say 「一 ㄎㄜ」 for 一棵 — owner 2026-10-21:
    /// the reading then fell under the characters instead of beside them) becomes the letter.
    ///
    /// The tone marks written the way Taiwan writes them (owner 2026-11-27: 環保杯 came as 「ㄏㄨㄢˊ ㄅㄠˇ ㄅㄟˉ」 and its
    /// reading fell under the word on the choose screen, the GET moment and the album, and was gone from its dex square):
    /// the first tone has no mark (ˉ dropped), and the look-alikes — the acute and grave accents, the middle dots — are
    /// the zhuyin marks ˊ ˋ ˙.
    static func normalized(_ zhuyin: String?) -> String? {
        zhuyin.map { z in
            var s = z.replacingOccurrences(of: "一", with: "ㄧ")  // l10n-ignore (target word)
            for (from, to) in toneMarks { s = s.replacingOccurrences(of: from, with: to) }
            return s
        }
    }

    /// Marks written for the zhuyin tone marks: ˉ (U+02C9) and the macron ¯ (the first tone, never written in Taiwan),
    /// ´ (U+00B4) for ˊ, ` (U+0060) for ˋ, · ・ ‧ (U+00B7, U+30FB, U+2027) for the neutral tone's ˙.
    private static let toneMarks: [(String, String)] = [
        ("\u{02C9}", ""), ("\u{00AF}", ""),
        ("\u{00B4}", "\u{02CA}"), ("\u{0060}", "\u{02CB}"),
        ("\u{00B7}", "\u{02D9}"), ("\u{30FB}", "\u{02D9}"), ("\u{2027}", "\u{02D9}"),
    ]

    static func pair(_ headword: String, _ zhuyin: String?) -> [ZhuyinUnit]? {
        let word = headword.trimmingCharacters(in: .whitespaces)
        guard let reading = normalized(zhuyin)?.trimmingCharacters(in: .whitespaces), !word.isEmpty, !reading.isEmpty else { return nil }
        let syllables = reading.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let chars = Array(word)
        let hanCount = chars.filter(isHan).count
        guard hanCount > 0, hanCount == syllables.count else { return nil }
        guard syllables.allSatisfy({ $0.unicodeScalars.allSatisfy { allowed.contains($0) } }) else { return nil }
        var i = 0
        var out: [ZhuyinUnit] = []
        for ch in chars {
            guard isHan(ch) else {
                out.append(ZhuyinUnit(char: String(ch), body: [], tone: "", neutral: false))
                continue
            }
            let s = syllables[i]
            i += 1
            var body: [String] = []
            var tone = ""
            var neutral = false
            for c in s {
                if "ˊˇˋ".contains(c) { tone = String(c) } else if c == "˙" { neutral = true } else { body.append(String(c)) }
            }
            out.append(ZhuyinUnit(char: String(ch), body: body, tone: tone, neutral: neutral))
        }
        return out
    }
}

/// One character with the pinyin syllable that sits over it (nil over punctuation and Latin letters).
nonisolated struct PinyinUnit: Hashable, Sendable {
    let char: String
    let reading: String?
}

/// Pinyin over each Han character (owner 2026-10-14: 「ピンインはなるべく、それぞれの漢字のうえに表示して」): the pinyin
/// spelled from its zhuyin (written one syllable at a time, so it never cuts a syllable wrongly), else the word's own
/// pinyin cut into one syllable per character. nil when neither gives exactly one syllable per character — then the
/// reading stays one line over the whole word.
nonisolated enum PinyinLayout {
    static func pair(_ headword: String, pinyin: String?, zhuyin: String?) -> [PinyinUnit]? {
        let chars = Array(headword.trimmingCharacters(in: .whitespaces))
        let han = chars.filter(ZhuyinLayout.isHan).count
        guard han > 0 else { return nil }
        let spelled = PinyinZhuyin.pinyin(fromZhuyin: ZhuyinLayout.normalized(zhuyin), want: han)?.split(separator: " ").map(String.init)
        let own = (pinyin ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let syllables = spelled?.count == han ? spelled : PinyinZhuyin.syllables(ofPinyin: own, want: han)
        else { return nil }
        var i = 0
        return chars.map { (ch: Character) -> PinyinUnit in
            guard ZhuyinLayout.isHan(ch) else { return PinyinUnit(char: String(ch), reading: nil) }
            defer { i += 1 }
            return PinyinUnit(char: String(ch), reading: syllables[i])
        }
    }
}

/// Pinyin centred over each character, the characters in one line (the reading line keeps its height over
/// punctuation, so every character sits on the same baseline).
struct PinyinRubyLine: View {
    let units: [PinyinUnit]
    let size: CGFloat
    var weight: Font.Weight = .medium
    var color: Color = Theme.foreground
    var readingColor: Color = Theme.muted
    /// The reading keeps the headword's proportion at every size (no 9 pt floor): a small tag reads like the word page.
    var proportional: Bool = false

    var body: some View {
        HStack(alignment: .bottom, spacing: size * 0.05) {
            ForEach(Array(units.enumerated()), id: \.offset) { _, u in
                VStack(spacing: 0) {
                    Text(u.reading ?? " ")
                        .font(.system(size: proportional ? size * 0.36 : max(9, size * 0.36), weight: .medium))
                        .foregroundStyle(readingColor)
                        .lineLimit(1)
                        .fixedSize()
                    Text(u.char)
                        .font(.system(size: size, weight: weight))
                        .foregroundStyle(color)
                }
            }
        }
        .fixedSize()
        // The characters' middle, below the pinyin line: a speaker beside the word stands on it (版25 §1).
        .alignmentGuide(.hanCenter) { d in d[.bottom] - size * 0.6 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(units.map(\.char).joined())
        .taiwanGlyphs()
    }
}

/// A headword with its reading, drawn the way the learning language is read (web phonetic.tsx ReadingOf):
/// - Taiwan Mandarin: zhuyin stacked to the RIGHT of each character (or pinyin above, 設定 › 発音表記)
/// - Japanese: furigana in hiragana above the word (or Hepburn romaji); none for a kana-only word
/// - English: the word alone — never zhuyin, pinyin or kana (2026-08-26「注音やピンインを決して表示しないで」)
struct ZhuyinWordView: View {
    let headword: String
    let zhuyin: String?
    var size: CGFloat = 22
    var weight: Font.Weight = .medium
    var color: Color = Theme.foreground
    var readingColor: Color = Theme.muted
    /// Shown instead of the zhuyin when the learner chose ピンイン (設定 › 発音表記, web reading-pref).
    var pinyin: String? = nil
    /// The word's learning language (nil = the learner's current one).
    var language: String? = nil
    /// Readings in the headword's proportion at every size, as on the word page (no minimum size): the home tags
    /// (owner 2026-10-20: the small tag's reading came out as big as its characters).
    var proportionalReading: Bool = false
    /// The zhuyin symbols' size as a proportion of the character (0.3 like the headword; the formula blocks of
    /// 「使い方パターン」 use 0.36 — owner 2026-10-23 evening's review: 「注音が小さすぎて漢字との対応が追いにくい」).
    var zhuyinScale: CGFloat = 0.3
    /// Steps down in size to fit the width (`mandarinWord`). Off where the word is laid out on every frame of an
    /// animation and never runs out of room (one character of the GET moment, owner 2026-11-27): trying three sizes
    /// typeset the word three times a frame, most of the main thread through the GET moment.
    var fits: Bool = true
    @AppStorage("reading.pref") private var readingPref: String = "zhuyin"
    /// Japanese reading: "kana" (furigana, default) or "romaji". Kept apart from the Mandarin choice.
    @AppStorage("reading.ja") private var readingJa: String = "kana"

    private var lang: String { language ?? NativeAPI.targetLanguage }

    var body: some View {
        let _ = UITestTrace.tick("ZhuyinWordView")
        switch lang {
        case "en": plainWord
        case "ja": japaneseWord
        default: mandarinWord
        }
    }

    /// Long English words and phrases ("traffic light") shrink or wrap instead of running off the row.
    private var plainWord: some View {
        Text(headword)
            .font(.system(size: size, weight: weight))
            .foregroundStyle(color)
            .lineLimit(2)
            .minimumScaleFactor(0.5)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Furigana (or romaji) centred above the word, the way Japanese readers expect it.
    @ViewBuilder private var japaneseWord: some View {
        let kana = (zhuyin ?? "").trimmingCharacters(in: .whitespaces)
        let romaji = (pinyin ?? "").trimmingCharacters(in: .whitespaces)
        let reading = readingJa == "romaji" && !romaji.isEmpty ? romaji
            : (kana.isEmpty || kana == headword ? "" : kana)
        // Only kana or romaji may sit above a Japanese word (never zhuyin from an old row).
        if reading.isEmpty || !Self.isJapaneseReading(reading) {
            plainWord
        } else {
            VStack(spacing: max(0, size * 0.04)) {
                Text(reading)
                    .font(.system(size: max(9, size * 0.36), weight: .medium))
                    .foregroundStyle(readingColor)
                    .lineLimit(1)
                Text(headword)
                    .font(.system(size: size, weight: weight))
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(headword)
        }
    }

    /// Kana, or Latin letters with macrons (tōkyō) and spaces — nothing else may be a Japanese reading.
    private static func isJapaneseReading(_ s: String) -> Bool {
        s.unicodeScalars.allSatisfy { u in
            let v = u.value
            if LanguageRules.isKana(v) || v == 0x20 { return true }
            return v < 0x250 && u.properties.isAlphabetic
        }
    }

    /// The ruby cannot wrap, so a long word (珍珠奶茶 at 38 pt beside the edit and sound buttons) steps down
    /// in size instead of pushing its row — and the whole word page — wider than the screen.
    @ViewBuilder private var mandarinWord: some View {
        if fits {
            ViewThatFits(in: .horizontal) {
                mandarinRuby(size: size)
                mandarinRuby(size: size * 0.82)
                mandarinRuby(size: size * 0.68)
            }
            .taiwanGlyphs()
        } else {
            mandarinRuby(size: size)
                .taiwanGlyphs()
        }
    }

    @ViewBuilder private func mandarinRuby(size: CGFloat) -> some View {
        if readingPref == "pinyin", let units = PinyinLayout.pair(headword, pinyin: pinyin, zhuyin: zhuyin) {
            PinyinRubyLine(units: units, size: size, weight: weight, color: color, readingColor: readingColor,
                           proportional: proportionalReading)
        } else if readingPref == "pinyin", let p = pinyin?.trimmingCharacters(in: .whitespaces), !p.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text(p)
                    .font(.system(size: reading(size * 0.4, floor: 10), weight: .medium))
                    .foregroundStyle(readingColor)
                Text(headword)
                    .font(.system(size: size, weight: weight))
                    .foregroundStyle(color)
            }
            .fixedSize()
            .alignmentGuide(.hanCenter) { d in d[.bottom] - size * 0.6 }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(headword)
        } else if let units = ZhuyinLayout.pair(headword, zhuyin) {
            HStack(alignment: .center, spacing: size * 0.06) {
                ForEach(Array(units.enumerated()), id: \.offset) { _, u in
                    HStack(alignment: .center, spacing: size * 0.03) {
                        Text(u.char)
                            .font(.system(size: size, weight: weight))
                            .foregroundStyle(color)
                        if u.hasReading { column(u, size: size) }
                    }
                }
            }
            .fixedSize()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(headword)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text(headword)
                    .font(.system(size: size, weight: weight))
                    .foregroundStyle(color)
                if let z = zhuyin, !z.isEmpty {
                    Text(z).font(.system(size: reading(size * 0.42, floor: 11))).foregroundStyle(readingColor)
                }
            }
        }
    }

    /// A reading's size: in proportion, kept from going below `floor` unless `proportionalReading`.
    private func reading(_ proportional: CGFloat, floor: CGFloat) -> CGFloat {
        proportionalReading ? proportional : max(floor, proportional)
    }

    private func column(_ u: ZhuyinUnit, size: CGFloat) -> some View {
        ZhuyinColumn(unit: u, size: reading(size * zhuyinScale, floor: 7), color: readingColor)
    }
}

/// One character's zhuyin, stacked to the right of it: its symbols top to bottom, the tone mark beside the last, the
/// neutral tone's dot on top (`size`: the symbols' size, 0.3 of the character's).
struct ZhuyinColumn: View {
    let unit: ZhuyinUnit
    let size: CGFloat
    var color: Color = Theme.muted

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                if unit.neutral {
                    Text("˙").font(.system(size: size)).frame(height: size * 1.02)
                }
                ForEach(Array(unit.body.enumerated()), id: \.offset) { _, sym in
                    Text(sym).font(.system(size: size)).frame(height: size * 1.02)
                }
            }
            Text(unit.tone.isEmpty ? " " : unit.tone)
                .font(.system(size: size))
                .frame(width: size * 0.55, height: size * 1.02)
        }
        .foregroundStyle(color)
    }
}

/// An example sentence with the reading of every character (owner 2026-10-22: 「例文の漢字にピンインまたは注音をすべて
/// 書いて、書き方、大きさはアプリ内の書き方に統一して」), drawn as the headword is (`ZhuyinWordView`): zhuyin stacked
/// to the right of each character, or pinyin centred over it (設定 › 発音表記), in the same proportions to the character
/// (0.3 and 0.36, with the word page's smallest sizes). The sentence wraps between characters like a paragraph; the
/// learned word keeps its blue (`WordHighlight`).
struct SentenceRuby: View {
    let units: [SentenceUnit]
    let headword: String
    /// The characters' size.
    let size: CGFloat
    /// The formula's run in the sentence (docs/chunk-rules.md C19, owner 2026-10-23): drawn in the blue too, with the word.
    var span: String? = nil
    /// The sentence's words (server `chunks`): the line never breaks inside one (owner 2026-10-23: 「水完全沖不下 / 去！」).
    var words: [String] = []
    @AppStorage("reading.pref") private var readingPref: String = "zhuyin"

    /// The characters drawn in the blue: the headword's, and the formula's.
    private var markedIndexes: Set<Int> {
        let chars = units.map(\.char)
        var out = Self.marked(chars, headword: headword)
        if let span, !span.isEmpty { out.formUnion(Self.marked(chars, headword: span)) }
        return out
    }

    var body: some View {
        let marked = markedIndexes
        let pinyin = readingPref == "pinyin"
        let gap = size * (pinyin ? 0.05 : 0.06)
        FlowRow(spacing: gap, alignment: .center) {
            ForEach(Array(Self.groups(units.map(\.char), words: words).enumerated()), id: \.offset) { _, group in
                HStack(alignment: .center, spacing: gap) {
                    ForEach(group, id: \.self) { i in
                        unit(units[i], marked: marked.contains(i), pinyin: pinyin)
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(units.map(\.char).joined())
        .taiwanGlyphs()
    }

    /// The runs of characters that stay on one line: each occurrence of each of `words` (longest first, so 馬桶刷 is kept
    /// before 馬桶), every other character on its own. Pure, so ChunkReadingTests checks it.
    nonisolated static func groups(_ chars: [String], words: [String]) -> [[Int]] {
        guard chars.count > 1 else { return chars.indices.map { [$0] } }
        var joined = [Bool](repeating: false, count: chars.count)
        let wordChars = words.map { Array($0.trimmingCharacters(in: .whitespaces)).map(String.init) }
            .filter { $0.count > 1 }
            .sorted { $0.count > $1.count }
        for w in wordChars {
            var i = 0
            while i + w.count <= chars.count {
                if Array(chars[i..<(i + w.count)]) == w {
                    for k in i..<(i + w.count - 1) { joined[k] = true }
                    i += w.count
                } else {
                    i += 1
                }
            }
        }
        var out: [[Int]] = []
        var run: [Int] = []
        for i in chars.indices {
            run.append(i)
            if !joined[i] {
                out.append(run)
                run = []
            }
        }
        if !run.isEmpty { out.append(run) }
        return out
    }

    @ViewBuilder
    private func unit(_ u: SentenceUnit, marked: Bool, pinyin: Bool) -> some View {
        let char = Text(u.char)
            .font(.system(size: size, weight: marked ? .semibold : .regular))
            .foregroundStyle(marked ? Theme.primaryInk : Theme.foreground)
        if pinyin {
            VStack(spacing: 0) {
                // The reading line keeps its height over punctuation, so every character stands on one baseline.
                Text(u.pinyin ?? " ")
                    .font(.system(size: max(9, size * 0.36), weight: .medium))
                    .foregroundStyle(marked ? Theme.primaryInk.opacity(0.8) : Theme.muted)
                    .lineLimit(1)
                    .fixedSize()
                char
            }
        } else if let z = u.zhuyin, let column = ZhuyinLayout.pair(u.char, z)?.first, column.hasReading {
            HStack(alignment: .center, spacing: size * 0.03) {
                char
                ZhuyinColumn(unit: column, size: max(7, size * 0.3),
                             color: marked ? Theme.primaryInk.opacity(0.8) : Theme.muted)
            }
        } else {
            char
        }
    }

    /// The places of the learned word's characters in the sentence.
    nonisolated static func marked(_ chars: [String], headword: String) -> Set<Int> {
        let word = headword.map(String.init)
        guard !word.isEmpty, word.count <= chars.count else { return [] }
        var out = Set<Int>()
        var i = 0
        while i + word.count <= chars.count {
            if Array(chars[i..<(i + word.count)]) == word {
                out.formUnion(i..<(i + word.count))
                i += word.count
            } else {
                i += 1
            }
        }
        return out
    }
}
