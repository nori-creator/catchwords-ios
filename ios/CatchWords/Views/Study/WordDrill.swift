import Foundation

/// The pattern drill (`PatternDrillView`, one part for the words and the grammar — owner 2026-12-06: 「別に作った1つの
/// 型のoutputは単語の予習や復習、また今後作る学習モードの文法事項で使えるようにする」) built from a word's chunk.
///
/// The 予習・じっくり's short form (第14版 A): わかる 2 → まねる 4 (the first two whole, the last two with the word hidden)
/// → 型で言う 1–2 (another word in the slot). The sentences are the study pack's when it has them, else the card's own
/// sentences that say the chunk, else the chunk itself.
enum WordDrill {
    /// The formula as the drill draws it: the word's own part blue (a key), the other fixed words plain, the slots boxed.
    static func formula(_ chunk: UsageChunk, headword: String) -> [GrammarPart] {
        let head = chunk.headForm(headword)
        return ChunkFormulaLine.shownParts(chunk.formula ?? []).map { p in
            if p.slot { return GrammarPart(text: p.text, kind: .slot) }
            let isHead = p.text.contains(head) || head.contains(p.text)
            return GrammarPart(text: p.text, kind: isHead ? .key : .word)
        }
    }

    /// The fixed words a sentence must say, in order (what `DrillJudge` listens for).
    static func keys(_ chunk: UsageChunk) -> [String] {
        ChunkFormulaLine.shownParts(chunk.formula ?? []).filter { !$0.slot }.map(\.text)
    }

    /// The sentences that say the chunk (its fixed words in order), with their meaning: the pack's, else the card's.
    static func sentences(_ w: StudyWord, chunk: UsageChunk, pack: StudyPack?) -> [(zh: String, ja: String)] {
        let keys = WordDrill.keys(chunk)
        var out: [(zh: String, ja: String)] = []
        func add(_ zh: String, _ ja: String) {
            let s = zh.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !s.isEmpty, says(s, keys), !out.contains(where: { $0.zh == s }) else { return }
            out.append((zh: s, ja: ja))
        }
        for ex in pack?.drill(for: chunk.text)?.examples ?? [] { add(ex.zh, ex.ja) }
        if let ex = w.examples[chunk.text] { add(ex.zh, ex.ja) }
        for ex in w.extras?.examplesExtra ?? [] { add(ex.zh, ex.ja) }
        if out.isEmpty { add(chunk.text, chunk.ja) }
        return out
    }

    /// Another word in the slot, and the chunk said with it: the pack's, else the words natives put there (`alts`).
    static func swaps(_ chunk: UsageChunk, pack: StudyPack?) -> [(cue: String, zh: String)] {
        if let s = pack?.drill(for: chunk.text)?.swaps, !s.isEmpty { return s.map { (cue: $0.cue, zh: $0.zh) } }
        guard let slot = chunk.parts.firstIndex(where: { $0.slot == true }) else { return [] }
        return (chunk.parts[slot].alts ?? []).prefix(3).map { alt in
            (cue: alt.text, zh: chunk.parts.enumerated().map { $0.offset == slot ? alt.text : $0.element.text }.joined())
        }
    }

    static func says(_ s: String, _ keys: [String]) -> Bool {
        var rest = Substring(s)
        for k in keys where !k.isEmpty {
            guard let r = rest.range(of: k) else { return false }
            rest = rest[r.upperBound...]
        }
        return true
    }

    /// The short drill of a chunk (nil when the chunk has no formula).
    static func make(_ w: StudyWord, chunk: UsageChunk, pack: StudyPack?) -> PatternDrill? {
        guard chunk.formula != nil else { return nil }
        let keys = WordDrill.keys(chunk)
        let head = chunk.headForm(w.headword)
        let marks = keys.filter { $0.contains(head) || head.contains($0) }
        let found = sentences(w, chunk: chunk, pack: pack)
        let two = Array(found.prefix(2))
        guard !two.isEmpty else { return nil }
        var turns: [DrillTurn] = []
        for (i, s) in two.enumerated() {
            turns.append(DrillTurn(stage: .understand, number: i + 1, ofStage: two.count, sentence: s.zh, expected: s.zh,
                                   audio: s.zh, keys: keys, marks: marks.isEmpty ? keys : marks, meaning: s.ja, cue: nil,  // lang-ok: shown through ReaderLanguage.shown in the drill
                                   hidesKeys: false, speaks: false, freeAnswer: false))
        }
        for i in 0..<4 {
            let s = two[i % two.count]
            turns.append(DrillTurn(stage: .imitate, number: i + 1, ofStage: 4, sentence: s.zh, expected: s.zh,
                                   audio: s.zh, keys: keys, marks: marks.isEmpty ? keys : marks, meaning: nil, cue: nil,
                                   hidesKeys: i >= 2, speaks: true, freeAnswer: false))
        }
        let sw = Array(swaps(chunk, pack: pack).filter { says($0.zh, keys) }.prefix(2))
        for (i, s) in sw.enumerated() {
            turns.append(DrillTurn(stage: .pattern, number: i + 1, ofStage: sw.count, sentence: s.zh, expected: s.zh,
                                   audio: nil, keys: keys, marks: marks.isEmpty ? keys : marks, meaning: nil, cue: s.cue,
                                   hidesKeys: false, speaks: true, freeAnswer: false))
        }
        return PatternDrill(id: w.id + "|" + chunk.text, formula: formula(chunk, headword: w.headword), turns: turns)
    }
}
