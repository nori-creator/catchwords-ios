import SwiftUI

// The pieces the grammar page and the pattern drill share (the learning mode, 2026-12-06).

/// Whether the learning mode shows: the developer only while it is being built (as `DiaryFeature` / `LookupFeature`
/// hid theirs). The owner tries it in TestFlight before anyone else sees it.
@MainActor
enum StudyFeature {
    static var enabled: Bool { AdminAccess.shared.isAdmin }
}

/// A Chinese sentence with the reading of every character (設定 › 発音表記: pinyin above, zhuyin at the right — the same
/// proportions as `SentenceRuby`, 0.36 and 0.3), the pattern's words in the blue, and some characters hidden behind a
/// box (まねる's second half: the pattern's words are heard, not read). Without readings (offline) the characters alone.
struct PatternSentence: View {
    let text: String
    /// From `SentenceReadings` (nil: not read yet).
    let units: [SentenceUnit]?
    let size: CGFloat
    var marks: [String] = []
    var hideMarks: Bool = false
    var showsReading: Bool = true
    var color: Color = Theme.foreground
    var markColor: Color = Theme.primaryInk
    @AppStorage("reading.pref") private var readingPref: String = "zhuyin"

    var body: some View {
        let chars = units?.map(\.char) ?? text.map(String.init)
        let marked = Self.marked(chars, marks: marks)
        let pinyin = readingPref == "pinyin"
        let reading = showsReading && units != nil
        let gap = size * (reading ? (pinyin ? 0.05 : 0.06) : 0.02)
        FlowRow(spacing: gap, alignment: .center) {
            ForEach(Array(Self.groups(chars, marked: marked).enumerated()), id: \.offset) { _, group in
                if hideMarks, group.allSatisfy({ marked.contains($0) }) {
                    hiddenBox(count: group.count, pinyin: pinyin && reading)
                } else {
                    HStack(alignment: .center, spacing: gap) {
                        ForEach(group, id: \.self) { i in
                            unit(i, chars: chars, marked: marked.contains(i), pinyin: pinyin, reading: reading)
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .taiwanGlyphs()
    }

    @ViewBuilder
    private func unit(_ i: Int, chars: [String], marked: Bool, pinyin: Bool, reading: Bool) -> some View {
        let u = units?[safe: i]
        let char = Text(chars[i])
            .font(.system(size: size, weight: marked ? .semibold : .regular))
            .foregroundStyle(marked ? markColor : color)
        if reading, pinyin {
            VStack(spacing: 0) {
                Text(u?.pinyin ?? " ")
                    .font(.system(size: max(9, size * 0.36), weight: .medium))
                    .foregroundStyle(marked ? markColor.opacity(0.8) : color.opacity(0.55))
                    .lineLimit(1)
                    .fixedSize()
                char
            }
        } else if reading, let z = u?.zhuyin, let column = ZhuyinLayout.pair(chars[i], z)?.first, column.hasReading {
            HStack(alignment: .center, spacing: size * 0.03) {
                char
                ZhuyinColumn(unit: column, size: max(7, size * 0.3), color: marked ? markColor.opacity(0.8) : color.opacity(0.55))
            }
        } else {
            char
        }
    }

    /// The pattern's words, heard and not read: a box as wide as they were, the blue outline of a formula's slot.
    private func hiddenBox(count: Int, pinyin: Bool) -> some View {
        RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
            .strokeBorder(markColor, lineWidth: 2)
            .background(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous).fill(markColor.opacity(0.08)))
            .frame(width: size * (CGFloat(count) + 0.3), height: size * (pinyin ? 1.5 : 1.18))
            .overlay(Image(systemName: "ear").font(.system(size: size * 0.42, weight: .semibold)).foregroundStyle(markColor))
            .accessibilityHidden(true)
    }

    /// The places of `marks`, each found after the one before (一面…一面 marks both).
    nonisolated static func marked(_ chars: [String], marks: [String]) -> Set<Int> {
        var out = Set<Int>()
        var from = 0
        for m in marks {
            let word = m.map(String.init)
            guard !word.isEmpty, chars.count >= word.count, from <= chars.count - word.count else { continue }
            if let at = (from...(chars.count - word.count)).first(where: { Array(chars[$0..<($0 + word.count)]) == word }) {
                out.formUnion(at..<(at + word.count))
                from = at + word.count
            }
        }
        return out
    }

    /// The runs kept on one line: a pattern word whole, a character with the punctuation after it (a line never starts
    /// with ，), every other character alone.
    nonisolated static func groups(_ chars: [String], marked: Set<Int>) -> [[Int]] {
        var out: [[Int]] = []
        var i = 0
        while i < chars.count {
            var run = [i]
            if marked.contains(i) {
                while let next = run.last.map({ $0 + 1 }), next < chars.count, marked.contains(next) { run.append(next) }
            }
            var next = (run.last ?? i) + 1
            while next < chars.count, chars[next].unicodeScalars.allSatisfy({ CharacterSet.punctuationCharacters.contains($0) }) {
                if marked.contains(run[0]) { break }
                run.append(next)
                next += 1
            }
            out.append(run)
            i = (run.last ?? i) + 1
        }
        return out
    }
}

/// A formula as blocks (第16版, owner 2026-12-06: 「見づらい 美しくない 視覚的に見やすく 分かりやすく」): the pattern's
/// words as solid blue blocks, what goes in as a dashed box with its name, a fixed word in bold, the rest muted; joined
/// by ＋, each ＋ kept with the block after it so a line never ends on ＋ (owner 2026-12-01: 「＋とか使って公式として書いて
/// …線で囲って」). Centred for the lesson's first screen, leading in the cards.
struct FormulaBlocks: View {
    let parts: [GrammarPart]
    /// The pattern's words' size (34 on the first screen, 21 in a card).
    var size: CGFloat = 34
    var centered: Bool = true

    var body: some View {
        WrapRow(spacing: size * 0.24, lineSpacing: size * 0.3, centered: centered) {
            ForEach(Array(parts.enumerated()), id: \.offset) { i, part in
                HStack(spacing: size * 0.24) {
                    if i > 0, !Self.isMark(part.text), !Self.isMark(parts[i - 1].text) {
                        Text(verbatim: "＋")
                            .font(.system(size: size * 0.62, weight: .regular))
                            .foregroundStyle(StudyColor.plus)
                    }
                    block(part)
                }
            }
        }
        .taiwanGlyphs()
    }

    @ViewBuilder
    private func block(_ part: GrammarPart) -> some View {
        let radius = size * 0.46
        switch part.kind {
        case .key:
            // fixedSize and a least width: a one-letter slot (不但不 A 反而 B) was drawn as a sliver of its letter.
            Text(part.text)
                .font(.system(size: size, weight: .bold))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(.white)
                .frame(minWidth: size * 0.62)
                .padding(.horizontal, size * 0.4)
                .padding(.vertical, size * 0.29)
                .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Theme.primary))
        case .slot:
            // Never under 11 pt: in a card (size 17) 「動作A」「起点」 were 8.5 pt. VP → 動詞 (`SlotName`).
            Text(part.shown)
                .font(.system(size: max(size * 0.5, 11), weight: .bold))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(Theme.primaryInk)
                .frame(minWidth: size * 0.62)
                .padding(.horizontal, size * 0.4)
                .padding(.vertical, size * 0.4)
                .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Theme.inset))
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(StudyColor.slot, style: StrokeStyle(lineWidth: size > 24 ? 2 : 1.5, dash: [5, 4])))
        case .word:
            Text(part.text).font(.system(size: size * 0.72, weight: .bold)).foregroundStyle(Theme.foreground)
        case .plain:
            Text(part.text).font(.system(size: size * 0.52, weight: .medium)).foregroundStyle(Theme.muted)
        }
    }

    /// Punctuation and the ellipsis: no ＋ before or after.
    nonisolated static func isMark(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespaces)
        return !t.isEmpty && t.unicodeScalars.allSatisfy { CharacterSet.punctuationCharacters.contains($0) }
    }
}

/// The colours the lesson adds to `Theme` (第16版).
enum StudyColor {
    /// The light blue behind the pattern's words in a sentence, and behind a marked phrase.
    static let mark = Color(light: 0xDCEBFF, dark: 0x123A6B)
    /// A slot's dashed line.
    static let slot = Color(light: 0x7DB8FF, dark: 0x3D7FD0)
    static let plus = Color(light: 0xA3AEBB, dark: 0x5D6B7D)
    static let okBg = Color(light: 0xE3F6EC, dark: 0x0B2E1F)
    static let ngBg = Color(light: 0xFDEBEC, dark: 0x3A1316)
}

/// A wrapping row that can centre its lines (FlowRow keeps them at the leading edge).
struct WrapRow: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8
    var centered: Bool = false
    /// Children of one line stand on their bottoms (a column's sentence on one baseline).
    var bottomAligned: Bool = false

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        let lines = lines(subviews, maxW: maxW)
        let height = lines.reduce(0) { $0 + $1.height } + lineSpacing * CGFloat(max(0, lines.count - 1))
        let widest = lines.map(\.width).max() ?? 0
        return CGSize(width: maxW.isFinite ? maxW : widest, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in lines(subviews, maxW: bounds.width) {
            var x = bounds.minX + (centered ? max(0, (bounds.width - line.width) / 2) : 0)
            for i in line.items {
                let s = subviews[i].sizeThatFits(.unspecified)
                let dy = bottomAligned ? line.height - s.height : (line.height - s.height) / 2
                subviews[i].place(at: CGPoint(x: x, y: y + dy), proposal: ProposedViewSize(s))
                x += s.width + spacing
            }
            y += line.height + lineSpacing
        }
    }

    private struct Line {
        var items: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func lines(_ subviews: Subviews, maxW: CGFloat) -> [Line] {
        var out: [Line] = [Line()]
        for i in subviews.indices {
            let s = subviews[i].sizeThatFits(.unspecified)
            let added = (out[out.count - 1].items.isEmpty ? 0 : spacing) + s.width
            if out[out.count - 1].width + added > maxW, !out[out.count - 1].items.isEmpty {
                out.append(Line())
            }
            var line = out[out.count - 1]
            line.width += (line.items.isEmpty ? 0 : spacing) + s.width
            line.height = max(line.height, s.height)
            line.items.append(i)
            out[out.count - 1] = line
        }
        return out
    }
}

/// The example under the formula (第16版): the sentence cut where the formula's parts are, each piece under its part —
/// a blue cap over the pattern's words, a dashed cap over what goes in, a short line between — and the rest of the
/// sentence under it. The learner sees which words fill which box.
struct AlignedExample: View {
    let point: GrammarPoint
    let example: GrammarExample
    let units: [SentenceUnit]?
    var size: CGFloat = 25

    var body: some View {
        let cut = GrammarAlign.cut(formula: point.formula, example: example)
        let chars = example.zh.map(String.init)
        let all = units?.count == chars.count ? units : nil
        VStack(spacing: 10) {
            WrapRow(spacing: 6, lineSpacing: 10, centered: true, bottomAligned: true) {
                ForEach(Array(cut.columns.enumerated()), id: \.offset) { _, column in
                    columnView(column, chars: chars, units: all)
                }
            }
            if let tail = cut.tail {
                PatternSentence(text: chars[tail].joined(), units: all.map { Array($0[tail]) }, size: size)
                    .fixedSize()
            }
        }
    }

    @ViewBuilder
    private func columnView(_ column: GrammarAlign.Column, chars: [String], units: [SentenceUnit]?) -> some View {
        let text = chars[column.range].joined()
        let piece = units.map { Array($0[column.range]) }
        VStack(spacing: 0) {
            switch column.kind {
            case .key(let name):
                Text(name)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.primary))
                stem
                PatternSentence(text: text, units: piece, size: size, marks: [example.marks.first { text.hasPrefix($0) } ?? text])
                    .fixedSize()
            case .slot(let name):
                Text(SlotName.everyday(name))
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Theme.primaryInk)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.inset))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(StudyColor.slot, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])))
                stem
                PatternSentence(text: text, units: piece, size: size)
                    .fixedSize()
                    .padding(.bottom, 3)
                    .overlay(alignment: .bottom) {
                        Line().stroke(StudyColor.slot, style: StrokeStyle(lineWidth: 2, dash: [4, 3])).frame(height: 2)
                    }
            case .bare:
                PatternSentence(text: text, units: piece, size: size)
                    .fixedSize()
            }
        }
        .taiwanGlyphs()
    }

    private var stem: some View {
        Rectangle().fill(StudyColor.slot).frame(width: 1.5, height: 12).padding(.vertical, 3)
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: rect.minX, y: rect.midY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            return p
        }
    }
}

/// Text with `**…**` marks: the marked part bold, on the light blue (the server's mark, as the Taiwan memo's).
func markedText(_ s: String, size: CGFloat, weight: Font.Weight = .regular, color: Color = Theme.foreground) -> Text {
    var out = AttributedString()
    for (i, piece) in s.components(separatedBy: "**").enumerated() where !piece.isEmpty {
        var p = AttributedString(piece)
        p.font = .system(size: size, weight: i % 2 == 1 ? .bold : weight)
        p.foregroundColor = color
        if i % 2 == 1 { p.backgroundColor = StudyColor.mark }
        out += p
    }
    return Text(out)
}

/// A wrong and a right sentence with only the part that differs marked: red on the wrong one, green on the right one
/// (第16版: × と ○ を上下に並べ、違う所だけ).
func mistakeText(_ s: String, other: String, ok: Bool, size: CGFloat) -> Text {
    let (a, b) = GrammarAlign.differing(s, other)
    let chars = Array(s)
    var out = AttributedString()
    let ranges: [(Range<Int>, Bool)] = [(0..<a, false), (a..<b, true), (b..<chars.count, false)]
    for (r, marked) in ranges where !r.isEmpty {
        var p = AttributedString(String(chars[r]))
        p.font = .system(size: size, weight: ok ? .semibold : .regular)
        p.foregroundColor = marked ? (ok ? Theme.ok : Theme.destructive) : (ok ? Theme.foreground : Theme.muted)
        if marked {
            if ok { p.backgroundColor = StudyColor.okBg } else { p.underlineStyle = Text.LineStyle(pattern: .solid, color: Theme.destructive) }
        }
        out += p
    }
    return Text(out)
}

/// The readings of a grammar point's sentences, asked of the server once (its dictionary, no AI) and kept on the phone
/// (`SentenceReadings`). The pattern's words are passed as known words, so 的 in 的必要 reads de.
@MainActor
@Observable
final class GrammarReadings {
    private(set) var units: [String: [SentenceUnit]] = [:]

    func load(_ sentences: [String]) async {
        var have: [String: [SentenceUnit]] = [:]
        for s in sentences { if let u = SentenceReadings.shared.cached(s) { have[s] = u } }
        if !have.isEmpty { units.merge(have) { _, new in new } }
        let missing = sentences.filter { have[$0] == nil }
        guard !missing.isEmpty else { return }
        var got: [String: [SentenceUnit]] = [:]
        for chunk in stride(from: 0, to: missing.count, by: 24) {
            let part = Array(missing[chunk..<min(missing.count, chunk + 24)])
            got.merge(await SentenceReadings.shared.load(part, known: [])) { _, new in new }
        }
        units.merge(got) { _, new in new }
    }

    func callAsFunction(_ sentence: String) -> [SentenceUnit]? { units[sentence] }
}
