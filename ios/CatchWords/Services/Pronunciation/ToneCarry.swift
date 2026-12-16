import Foundation

/// 「つなげても崩れない？」 (the carry-over check): does a tone the learner says right in the word alone still hold when the
/// word is said inside one of its own chunks (喝咖啡, 去學校)? Each item is said twice from the reading, no model first:
/// the word alone, then the chunk. The word's syllables are judged both times (`ToneJudge`, the review gate's line
/// without recognition), and the screen says which syllable broke, in which chunk, next to which tone.
///
/// Why: the review passes a word said alone, but the word is used in chunks and sentences, where its tones meet new
/// neighbours. For Japanese speakers (25 learners, every two-syllable tone pair; Tu et al., Interspeech 2014) the 3rd
/// and then the 2nd tone are the hardest, the first syllable's 2nd and 3rd tones break most when a high tone (1st or
/// 4th) follows, and the second syllable's 3rd is said as a 2nd. A small case study of two Japanese learners
/// (Chang, Chen & Lee 2006) found the most errors in 2-1, 2-4 and 3-4 and argued for practising tones in combination
/// rather than alone. Read from the abstracts, not the full papers. So the chunk picked for a word is the one that puts
/// the most of those risky neighbours next to it (`risk`).
///
/// How sure one break is: in the lab, the same Taiwanese speaker's syllable cut alone and inside a longer stretch is
/// judged differently 3.3 % of the time at this line (OMPAL natives; 4.1 % for learners' syllables every teacher marked
/// right, 35.7 % for those most teachers marked wrong — `tools/pronunciation-lab/README.md`, 2026-12-09). The real
/// noise is larger (two separate tries), so one break is a hint and a pair of tones counts as breaking only after
/// `weakTries` tries with half or more broken (`Context.weak`).
///
/// The same comparison is read without any extra practice from the review's own tries (`observations(history:)`): the
/// word said alone and its chunks said in 復習・予習 are both kept with the syllables the gate stopped
/// (`PronunciationHistory.Mark.heardTone`).
///
/// Pure. Recording and the learner's records are the screen's job (`ToneCarryView`, `ToneCarryRecords`).
nonisolated enum ToneCarry {
    /// Words in one check.
    static let length = 5
    /// A syllable is broken when the judge hears another tone and the chance of the right one is under this: the review
    /// gate's line without recognition (`ToneJudge.weights.line`).
    static let line = 0.05
    /// Observations older than this are left out of the map.
    static let window: TimeInterval = 60 * 86_400
    /// Observations kept on the phone (the newest).
    static let kept = 300
    /// A pair of tones counts as breaking from this many tries with the word said right alone, half or more broken.
    static let weakTries = 3
    static let weakShare = 0.5

    /// One word and one of its chunks.
    nonisolated struct Item: Identifiable, Sendable, Equatable {
        var word: WordTones
        var chunk: WordTones
        /// The word's meaning and the chunk's, in the reader's language.
        var meaning: String
        var chunkMeaning: String
        /// The chunk syllable where the word starts.
        var offset: Int
        /// The word's syllables judged both times (`compared`).
        var compared: [Int]
        var risk: Int

        var id: String { "\(word.headword)|\(chunk.headword)" }
    }

    /// What one word syllable did in one check (or in one review try of a chunk).
    nonisolated struct Observation: Codable, Sendable, Equatable {
        var at: Date
        var headword: String
        var chunk: String
        /// The word's syllable, and the tone natives say there (1–4).
        var syllable: Int
        var tone: Int
        /// The tone said right before / after it in the chunk that the word alone does not have (0: none).
        var before: Int
        var after: Int
        /// Said right in the word alone (nil: not known).
        var alone: Bool?
        /// Said right in the chunk, and when not, the tone it sounded like.
        var inChunk: Bool
        var heard: Int?
        /// The chunk syllable (for the practice's first item).
        var chunkSyllable: Int
        /// From the review's tries rather than this check.
        var fromReview: Bool = false
    }

    // MARK: - Items

    /// Where the word sits in the chunk: the first run of its characters with the same tones; nil when it is not there.
    static func place(of word: WordTones, in chunk: WordTones) -> Int? {
        let n = word.syllables.count, m = chunk.syllables.count
        guard n > 0, m > n else { return nil }
        for start in 0...(m - n) {
            let same = (0..<n).allSatisfy { k in
                word.syllables[k].char == chunk.syllables[start + k].char
                    && word.syllables[k].tone == chunk.syllables[start + k].tone
            }
            if same { return start }
        }
        return nil
    }

    /// The word's syllables compared alone and in the chunk: 1–4 and said as written in both (no 3 + 3, 一 or 不 change
    /// — a 3rd said as a 2nd before another 3rd is not the same target).
    static func compared(_ word: WordTones, in chunk: WordTones, at offset: Int) -> [Int] {
        let alone = ToneSandhi.surface(word), inside = ToneSandhi.surface(chunk)
        guard alone.count == word.syllables.count, inside.count == chunk.syllables.count else { return [] }
        return word.syllables.indices.filter { k in
            let a = alone[k], c = inside[offset + k]
            return (1...4).contains(a.said) && a.change == nil && c.change == nil && c.said == a.said
        }
    }

    /// The tones the word's syllable `k` gets as new neighbours in the chunk (0: none on that side). Only the word's
    /// first syllable can get one before and only its last one after; inside the word nothing changes.
    static func neighbours(_ item: Item, k: Int) -> (before: Int, after: Int) {
        let inside = ToneSandhi.surface(item.chunk)
        let n = item.word.syllables.count
        let i = item.offset + k
        let before = k == 0 && i > 0 && inside.indices.contains(i - 1) ? inside[i - 1].said : 0
        let after = k == n - 1 && inside.indices.contains(i + 1) ? inside[i + 1].said : 0
        return (before, after)
    }

    /// How likely the chunk is to show a break: 2 for each compared syllable in the 2nd or 3rd tone with a high tone
    /// (1st or 4th) right after it (Tu et al. 2014), 1 for any other new neighbour.
    static func risk(_ item: Item) -> Int {
        let said = ToneSandhi.surface(item.word)
        return item.compared.reduce(0) { sum, k in
            let (before, after) = neighbours(item, k: k)
            let tone = said[k].said
            if [2, 3].contains(tone), [1, 4].contains(after) { return sum + 2 }
            return sum + (before != 0 || after != 0 ? 1 : 0)
        }
    }

    /// One item per word: its chunk with the highest risk, then the shortest. A word needs a chunk that holds it and
    /// adds at least one new neighbour to a compared syllable; chunks of up to six syllables (the gate's own limit).
    static func items(_ sources: [ReviewSpeak.Source]) -> [Item] {
        sources.compactMap { s -> Item? in
            guard let word = WordTones.make(headword: s.headword, zhuyin: s.zhuyin, pinyin: s.pinyin) else { return nil }
            let options = s.chunks.compactMap { phrase -> Item? in
                guard let chunk = WordTones.make(headword: phrase.text, zhuyin: phrase.zhuyin, pinyin: phrase.pinyin),
                      chunk.syllables.count <= 6, let offset = place(of: word, in: chunk) else { return nil }
                let keep = compared(word, in: chunk, at: offset)
                var item = Item(word: word, chunk: chunk, meaning: s.meaning, chunkMeaning: phrase.meaning,
                                offset: offset, compared: keep, risk: 0)
                guard keep.contains(where: { k in
                    let (b, a) = neighbours(item, k: k)
                    return b != 0 || a != 0
                }) else { return nil }
                item.risk = risk(item)
                return item
            }
            return options.max { a, b in
                a.risk != b.risk ? a.risk < b.risk : a.chunk.syllables.count > b.chunk.syllables.count
            }
        }
    }

    /// A check: `count` items, the riskiest words first (ties in random order).
    static func session<G: RandomNumberGenerator>(_ sources: [ReviewSpeak.Source], count: Int = length,
                                                  using rng: inout G) -> [Item] {
        let all = items(sources).shuffled(using: &rng)
        return Array(all.sorted { $0.risk > $1.risk }.prefix(count))
    }

    // MARK: - One item's two tries

    /// What a syllable did: as the tone wanted, a pass leaning to another tone, or another tone (`line`).
    static func outcome(_ s: ToneJudge.Syllable, tone: Int) -> ToneSayDrill.Outcome {
        if s.heard == tone { return .clean }
        return s.wanted >= line ? .close : .miss
    }

    nonisolated enum Verdict: Sendable, Equatable {
        /// Every compared syllable held in the chunk.
        case holds
        /// Right alone, broken in the chunk: the word's syllable and the tone it sounded like there.
        case breaksInChunk(syllable: Int, heard: Int)
        /// Already broken alone (the word itself is the thing to practise).
        case breaksAlone(syllable: Int, heard: Int)
    }

    /// The two tries of an item, judged syllable by syllable (`ToneJudge.judge` on the word and on the chunk): the
    /// verdict and one observation per compared syllable. nil when a try's syllables do not match its text.
    static func judge(_ item: Item, alone: [ToneJudge.Syllable], inChunk: [ToneJudge.Syllable],
                      at: Date = Date()) -> (verdict: Verdict, observations: [Observation])? {
        guard alone.count == item.word.syllables.count, inChunk.count == item.chunk.syllables.count else { return nil }
        let said = ToneSandhi.surface(item.word)
        var observations: [Observation] = []
        var brokenAlone: (Int, Int)?
        var brokenInChunk: (Int, Int)?
        for k in item.compared {
            let tone = said[k].said
            let a = outcome(alone[k], tone: tone), c = outcome(inChunk[item.offset + k], tone: tone)
            let (before, after) = neighbours(item, k: k)
            observations.append(Observation(at: at, headword: item.word.headword, chunk: item.chunk.headword,
                                            syllable: k, tone: tone, before: before, after: after,
                                            alone: a.passes, inChunk: c.passes,
                                            heard: c.passes ? nil : inChunk[item.offset + k].heard,
                                            chunkSyllable: item.offset + k))
            if !a.passes, brokenAlone == nil { brokenAlone = (k, alone[k].heard) }
            if a.passes, !c.passes, brokenInChunk == nil { brokenInChunk = (k, inChunk[item.offset + k].heard) }
        }
        if let b = brokenInChunk { return (.breaksInChunk(syllable: b.0, heard: b.1), observations) }
        if let b = brokenAlone { return (.breaksAlone(syllable: b.0, heard: b.1), observations) }
        return (.holds, observations)
    }

    // MARK: - From the review's tries

    /// The same comparison from the review: for each of the learner's words with tries alone and tries of one of its
    /// chunks (in 復習・予習, with the gate), a syllable is right alone when most of the word's tries were not stopped
    /// on it, and each chunk try is one observation. A try stopped for another word (no syllable named) says nothing
    /// about the tones and is left out.
    static func observations(history: [String: [PronunciationHistory.Attempt]], sources: [ReviewSpeak.Source],
                             now: Date = Date()) -> [Observation] {
        func usable(_ a: PronunciationHistory.Attempt) -> Bool {
            guard a.passed != nil, let marks = a.marks, a.at <= now, now.timeIntervalSince(a.at) < window else { return false }
            return !marks.contains { $0.kind == PronunciationHistory.Mark.heardOther }
        }
        /// The gate's mark on syllable `s` when it stopped the try there for its tone.
        func stop(_ a: PronunciationHistory.Attempt, at s: Int) -> PronunciationHistory.Mark? {
            a.marks?.first { $0.kind == PronunciationHistory.Mark.heardTone && $0.syllable == s }
        }
        var out: [Observation] = []
        for s in sources {
            guard let word = WordTones.make(headword: s.headword, zhuyin: s.zhuyin, pinyin: s.pinyin) else { continue }
            let alone = (history[word.headword] ?? []).filter(usable)
            guard !alone.isEmpty else { continue }
            let said = ToneSandhi.surface(word)
            for phrase in s.chunks {
                guard let chunk = WordTones.make(headword: phrase.text, zhuyin: phrase.zhuyin, pinyin: phrase.pinyin),
                      let offset = place(of: word, in: chunk) else { continue }
                let item = Item(word: word, chunk: chunk, meaning: s.meaning, chunkMeaning: phrase.meaning,
                                offset: offset, compared: compared(word, in: chunk, at: offset), risk: 0)
                let tries = (history[chunk.headword] ?? []).filter(usable)
                guard !tries.isEmpty else { continue }
                for k in item.compared {
                    let (before, after) = neighbours(item, k: k)
                    guard before != 0 || after != 0 else { continue }
                    let stoppedAlone = alone.filter { stop($0, at: k) != nil }.count
                    let rightAlone = Double(stoppedAlone) < Double(alone.count) / 2
                    for t in tries {
                        let mark = stop(t, at: offset + k)
                        out.append(Observation(at: t.at, headword: word.headword, chunk: chunk.headword, syllable: k,
                                               tone: said[k].said, before: before, after: after, alone: rightAlone,
                                               inChunk: mark == nil, heard: mark?.heard.flatMap { Int($0) },
                                               chunkSyllable: offset + k, fromReview: true))
                    }
                }
            }
        }
        return out
    }

    // MARK: - The map

    /// The pair of tones an observation is about, for 「声の動かし方の練習」 (`ToneSayDrill`): the new neighbour after the
    /// syllable when it is a 2nd or 3rd before a 1st or 4th (the risky case above), else the one before, else the one
    /// after. nil without a new neighbour.
    static func target(_ o: Observation) -> ToneSayDrill.Target? {
        guard (1...4).contains(o.tone) else { return nil }
        if (1...4).contains(o.after), [2, 3].contains(o.tone), [1, 4].contains(o.after) {
            return ToneSayDrill.Target(tone: o.tone, neighbour: o.after, before: false)
        }
        if (1...4).contains(o.before) { return ToneSayDrill.Target(tone: o.tone, neighbour: o.before, before: true) }
        if (1...4).contains(o.after) { return ToneSayDrill.Target(tone: o.tone, neighbour: o.after, before: false) }
        return nil
    }

    /// A pair of tones and how it held when the word was said right alone.
    nonisolated struct Context: Sendable, Equatable, Identifiable {
        var target: ToneSayDrill.Target
        var tries: Int
        var breaks: Int
        /// The latest broken observation (the practice starts from its chunk), else the latest one.
        var example: Observation

        var id: String { target.key }
        var share: Double { tries == 0 ? 0 : Double(breaks) / Double(tries) }
        var weak: Bool { tries >= weakTries && share >= weakShare }
    }

    /// The pairs of tones met in the last `window`, from observations whose word was said right alone: the weak ones
    /// first, then by share broken and tries.
    static func contexts(_ all: [Observation], now: Date = Date()) -> [Context] {
        var by: [String: Context] = [:]
        for o in all.sorted(by: { $0.at < $1.at }) where o.alone == true && o.at <= now && now.timeIntervalSince(o.at) < window {
            guard let t = target(o) else { continue }
            var c = by[t.key] ?? Context(target: t, tries: 0, breaks: 0, example: o)
            c.tries += 1
            if !o.inChunk { c.breaks += 1 }
            if !o.inChunk || c.example.inChunk { c.example = o }
            by[t.key] = c
        }
        return by.values.sorted { a, b in
            if a.weak != b.weak { return a.weak }
            if a.share != b.share { return a.share > b.share }
            return a.tries != b.tries ? a.tries > b.tries : a.id < b.id
        }
    }

    /// `kept` newest observations of `old + new`.
    static func adding(_ new: [Observation], to old: [Observation]) -> [Observation] {
        Array((old + new).sorted { $0.at < $1.at }.suffix(kept))
    }
}

/// The carry-over check's observations (`ToneCarry.Observation`), per account, on this phone only. Numbers and the
/// words' text; never the voice.
@MainActor
enum ToneCarryRecords {
    nonisolated private static func storeKey(_ userId: String?) -> String { "pron.toneCarry.\(userId ?? "-")" }

    static var all: [ToneCarry.Observation] {
        guard let data = UserDefaults.standard.data(forKey: storeKey(SupabaseClient.shared.userId)),
              let raw = try? JSONDecoder().decode([ToneCarry.Observation].self, from: data) else { return [] }
        return raw
    }

    static func add(_ new: [ToneCarry.Observation]) {
        guard !new.isEmpty, let data = try? JSONEncoder().encode(ToneCarry.adding(new, to: all)) else { return }
        UserDefaults.standard.set(data, forKey: storeKey(SupabaseClient.shared.userId))
    }

    nonisolated static func removeRecords(userId: String?) {
        UserDefaults.standard.removeObject(forKey: storeKey(userId))
    }
}
