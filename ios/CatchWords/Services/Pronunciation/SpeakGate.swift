import Foundation

/// The pass line for one spoken answer in 復習・予習 (owner 2026-12-06: 「毎回のアウトプットは、台湾人がそれを認識できるか、
/// 最低限のその合格だったら次に問題に進んで、もし間違っているようだったらもう一回言わせる、また不合格にする」「あくまでもその
/// アウトプットは、語彙やそのチャンクを覚えることが目的だから、発音にこだわりすぎると次に進まない」「不正解の場合はどこが間違ったか
/// って一言解説入れて…アドバイスも書いて」).
///
/// The review is for remembering the word, so the line stops only a try a Taiwanese listener would not take for it:
/// 1. **The phone's recognition** (`SpeakJudge.recognize`, on the phone, never sent) is the listener. It passes when it
///    heard the word, a word that sounds the same (書 heard as 舒, both shū), or the word with a sound many people in
///    Taiwan do not keep apart: zh/z, ch/c, sh/s (Laboratory Phonology 2022, on Taiwan Mandarin's sibilant merger),
///    -eng/-en and -ing/-in (Yeh 2015, National Taiwan University; never after a — Yang 2007). It fails
///    when it heard another word — the tone line names the syllable when only a tone differs (書 heard as 樹 shù) —
///    unless the tone judge (`ToneJudge`) hears every syllable written in another tone as the right tone with a chance of
///    `sure` (0.5) or more (the recognition is less sure of an isolated word's tones). A word it heard is still checked
///    by the tone judge with a strict line (`heardWordLine`, 0.02): a recognizer leans toward the word it knows, and a
///    public one (Whisper) wrote about half the words it heard right as the same word with one whole tone said as
///    another (2026-12-06, owner: もう一度言わせる). At 0.02 the judge stops 74–91 % of those and 1–2 % said right
///    (`tools/pronunciation-lab/cv_asr_leniency.py`).
///    When the first text does not pass, the recognition's other candidates are read, most likely first (`rescued`,
///    2026-12-07, owner: 「使えるものはすべて使って」): a word said alone is often written as a near word first (明天 as
///    英雄, 錄影 as 錄音) with the right one among the next four. The first candidate that is the word, or the word with
///    only tones differing, decides with the tone judge at `rescueLine` (0.2) on every syllable (and `sure` on the ones
///    written in another tone). On Whisper's top five for 65 Taiwanese speakers (`cv_asr_leniency.py nbest`) this took
///    right readings from 32.3 % to 45.3 % and near misses from 29.2 % to 40.0 %, and a whole tone said as another from
///    5.9 % to 6.2 %: the lowest chance of a right reading taken back was 0.84 (5th percentile), a changed tone's 0.004
///    (median). The tone judge cannot hear a changed consonant or vowel, so the lab counts what this lets through on this
///    phone (`GateLab.Rescue`).
/// 2. **Without recognition** (not allowed, not on this phone, nothing came back) the tone judge is the listener: every
///    syllable's right tone at a chance of `line` (0.05) or more, except a syllable natives say in another tone than the
///    dictionary's (3+3, 一, 不 — saying the written tone is still the word) and a neutral one.
///
/// The tone judge learned from 325 Taiwanese speakers' real voices (Common Voice zh-TW, speakers held out; 2026-12-06,
/// `tools/pronunciation-lab/cv_tone_judge.py`; five small networks averaged): on words said alone it passes 98.2 % said
/// right and 96.4 % of a Japanese speaker's near misses, stops 87.8 % with a whole tone said as another, and of the tries
/// the recognition heard in another tone takes back 96.1 % said right and 0.6 % said wrong. The band check it replaces (every syllable ≥ 65)
/// passed 77 % said right against one AI-voice take and stopped 34–38 % of whole-tone swaps in sentences; it stays only
/// when `ToneJudge.json` is missing.
///
/// Everything finer (a short rise, a slow word, a 3+3 left unchanged) passes here and goes into the learner's own
/// analysis (`PronunciationHistory.Attempt.marks`, `PronunciationWeakness`). The score is shown either way.
enum SpeakGate {
    /// Tries before 不正解. A try with nothing heard does not count.
    static let tries = 3
    /// The pitch line without recognition: each syllable's score.
    static let syllableLine = ProsodyScore.close
    /// The tone judge's line on a word the recognition heard: a syllable under it is clearly another tone. Strict, so the
    /// recognition still decides everything else (a near miss passes).
    nonisolated static let heardWordLine = 0.02
    /// The tone judge's line on a word only another of the recognition's candidates had: every syllable's right tone at
    /// this chance or more. Stricter than without recognition (`ToneJudge.weights.line`, 0.05) — the first text was not
    /// the word — and far under the right readings it takes back.
    nonisolated static let rescueLine = 0.2

    nonisolated enum Reason: Sendable, Equatable {
        case passed
        /// Nothing to score (too quiet, cut off): try again; it uses no try.
        case notHeard
        /// The phone heard another word. `syllable`/`tone`: only that syllable's tone differed (the tone it heard).
        case otherWord(String, syllable: Int?, tone: Int?)
        /// This syllable's pitch is another tone: without recognition (under the judge's `line`), or the recognition took
        /// the word but the judge clearly hears another tone (under `heardWordLine`).
        case pitch(syllable: Int)
    }

    nonisolated struct Check: Sendable, Equatable {
        var reason: Reason
        /// The try's score (0–100; nil when nothing was heard).
        var score: Int?
        /// One line: what was wrong (nil when passed).
        var problem: String?
        /// One line: how to say it (nil when passed).
        var advice: String?
        /// The thing to fix behind the two lines, when the diagnosis had one.
        var issue: SpeakIssue?
        /// The syllable said in another tone and the tone it sounded like, when that is what stopped the try: what the
        /// cause check (`ToneTriage`) works on.
        var slip: ToneSlip? = nil

        var passed: Bool { reason == .passed }
        var countsAsTry: Bool { reason != .notHeard }
    }

    nonisolated enum Step: Sendable, Equatable {
        /// 合格: on to the next question.
        case next
        /// もう一度: tries left.
        case again(left: Int)
        /// 不正解: no tries left.
        case wrong
    }

    /// What comes after a check, `used` = the tries used including this one.
    nonisolated static func step(_ check: Check, used: Int) -> Step {
        if check.passed { return .next }
        let left = tries - used
        return left > 0 || !check.countsAsTry ? .again(left: max(left, 1)) : .wrong
    }

    // MARK: - The check

    static func check(_ verdict: SpeakVerdict, word: WordTones) -> Check {
        guard let score = verdict.score else {
            return Check(reason: .notHeard, score: nil, problem: L("声が聞き取れませんでした"),
                         advice: L("マイクに近づいて、少し大きな声ではっきり言いましょう"))
        }
        let issues = verdict.diagnosis?.issues ?? []
        let surface = ToneSandhi.surface(word)
        let (reason, tones) = decide(heard: verdict.heard, alternatives: verdict.alternatives, take: verdict.take,
                                     word: word, score: score, ear: verdict.earTones)
        switch reason {
        case .passed, .notHeard:
            return Check(reason: .passed, score: score.total)
        case .otherWord(_, syllable: let k?, tone: let tone):
            let label = word.label(k)
            let issue = issues.first { $0.syllable == k && pitchKinds.contains($0.kind) }
                ?? toneIssue(k, said: surface[safe: k]?.said ?? word.syllables[k].tone)
            let problem = tone.map { L("「\(label)」が\(ToneLabel.name($0))に聞こえました") }
                ?? L("「\(label)」の声調が違って聞こえました")
            return Check(reason: reason, score: score.total, problem: problem,
                         advice: advice(issue, verdict: verdict, word: word), issue: issue,
                         slip: tone.flatMap { ToneSlip.make(word: word, syllable: k, heard: $0) })
        case .otherWord(let text, syllable: nil, tone: _):
            let shown = text.filter { WordTones.isHan(String($0)) }
            let issue = issues.first { soundKinds.contains($0.kind) } ?? issues.first
            let heardText = shown.isEmpty ? text : shown
            let problem = L("「\(heardText)」に聞こえました")
            let line = issue.map { advice($0, verdict: verdict, word: word) }
                ?? L("手本をよく聞いて、一音ずつはっきり言いましょう")
            return Check(reason: reason, score: score.total, problem: problem, advice: line, issue: issue)
        case .pitch(let k):
            let label = word.label(k)
            let said = surface[safe: k]?.said ?? word.syllables[k].tone
            let issue = issues.first { $0.syllable == k && pitchKinds.contains($0.kind) } ?? toneIssue(k, said: said)
            let heardTone = tones[safe: k].map(\.heard).flatMap { $0 != said && $0 != 5 ? $0 : nil }
            let problem = heardTone.map { L("「\(label)」が\(ToneLabel.name($0))に聞こえました") }
                ?? L("「\(label)」: \(SpeakFeedbackText.topic(issue.kind))")
            return Check(reason: reason, score: score.total, problem: problem,
                         advice: advice(issue, verdict: verdict, word: word), issue: issue,
                         slip: heardTone.flatMap { ToneSlip.make(word: word, syllable: k, heard: $0) })
        }
    }

    /// The decision alone — what `check` says before its lines, and what the lab measures on its recordings
    /// (`GateLab`). `alternatives`: the recognition's other candidates, most likely first. `tones`: the tone judge on
    /// each syllable (empty without it), with the AI ear's tones taken in when there are some (`ear`,
    /// `ToneJudge.withEar`). `score` is only the fallback when `ToneJudge.json` is missing; without either, a try the
    /// recognition did not stop passes.
    nonisolated static func decide(heard: PronunciationCatch.Heard, alternatives: [String] = [],
                                   take: [NormalizedSyllable], word: WordTones,
                                   score: ProsodyScore?, ear: [[Int: Double]?]? = nil,
                                   judge: ToneJudge? = ToneJudge.shared)
        -> (reason: Reason, tones: [ToneJudge.Syllable]) {
        let tones = judge?.judge(take, word: word, ear: ear) ?? []
        let first = firstText(heard: heard, word: word, score: score, judge: judge, tones: tones)
        guard first != .passed, case .other(let text) = heard,
              rescued(alternatives, besides: text, word: word, tones: tones, judge: judge) else {
            return (first, tones)
        }
        return (.passed, tones)
    }

    /// Whether another of the recognition's candidates takes the word back (most likely first): the first one that is
    /// the word, or the word with only tones differing, decides — the word when the tone judge hears every syllable's
    /// right tone at `rescueLine` or more (leaving out the syllables natives change and neutral ones); in other tones
    /// when, besides, every syllable written differently is at `sure`. Never without the tone judge.
    nonisolated static func rescued(_ alternatives: [String], besides text: String, word: WordTones,
                                    tones: [ToneJudge.Syllable], judge: ToneJudge?) -> Bool {
        guard let judge, tones.count == word.syllables.count else { return false }
        let han = { (s: String) in s.filter { WordTones.isHan(String($0)) } }
        let first = han(text)
        for alt in alternatives.prefix(WordRecognizer.alternativesKept) where han(alt) != first {
            let diffs: [(syllable: Int, tone: Int?)]
            if WordRecognizer.matches(alt, headword: word.headword) {
                diffs = []
            } else if let d = toneDifferences(heard: alt, word: word) {
                diffs = d
            } else {
                continue
            }
            guard toneMiss(tones, surface: ToneSandhi.surface(word), line: rescueLine) == nil else { return false }
            return diffs.allSatisfy { tones.indices.contains($0.syllable) && tones[$0.syllable].wanted >= judge.weights.sure }
        }
        return false
    }

    /// The decision on the recognition's first text alone.
    nonisolated private static func firstText(heard: PronunciationCatch.Heard, word: WordTones, score: ProsodyScore?,
                                              judge: ToneJudge?, tones: [ToneJudge.Syllable]) -> Reason {
        switch heard {
        case .word:
            // The recognition leans toward the word: a tone the judge clearly hears as another still asks again.
            guard judge != nil, let miss = toneMiss(tones, surface: ToneSandhi.surface(word), line: heardWordLine) else {
                return .passed
            }
            return .pitch(syllable: miss)
        case .other(let text):
            guard let diffs = toneDifferences(heard: text, word: word) else {
                return .otherWord(text, syllable: nil, tone: nil)
            }
            // The recognition hears an isolated word's tones less surely than its sounds: a syllable the tone judge is
            // sure of (`ToneJudge.sure`) is taken as said right — without the judge, one whose pitch is in the natives'
            // range (`ProsodyScore.good`). Every syllable it wrote in another tone has to be.
            let unsure = diffs.first { d in
                if let judge, tones.indices.contains(d.syllable) { return tones[d.syllable].wanted < judge.weights.sure }
                if let score, score.syllables.indices.contains(d.syllable) {
                    return score.syllables[d.syllable].total < ProsodyScore.good
                }
                return true
            }
            guard let miss = unsure else { return .passed }
            return .otherWord(text, syllable: miss.syllable, tone: miss.tone)
        case .unavailable:
            let surface = ToneSandhi.surface(word)
            let miss: Int? = if let judge {
                toneMiss(tones, surface: surface, line: judge.weights.line)
            } else {
                score.flatMap { pitchMiss($0, surface: surface) }
            }
            return miss.map { .pitch(syllable: $0) } ?? .passed
        }
    }

    /// The first syllable the tone judge does not hear as the tone natives say there, leaving out the syllables natives
    /// change (3+3, 一, 不) and neutral ones (a neutral syllable said full is still the word).
    nonisolated static func toneMiss(_ tones: [ToneJudge.Syllable], surface: [ToneSandhi.Syllable], line: Double) -> Int? {
        // No `[safe:]` here: it is the app's (main actor) subscript, and this runs anywhere.
        tones.indices.first { k in
            let s = surface.indices.contains(k) ? surface[k] : nil
            return s?.change == nil && s?.said != 5 && tones[k].wanted < line
        }
    }

    /// Without the tone judge: the first syllable under the pitch line, leaving out the syllables natives change.
    nonisolated static func pitchMiss(_ score: ProsodyScore, surface: [ToneSandhi.Syllable]) -> Int? {
        score.syllables.indices.first { k in
            let changed = surface.indices.contains(k) && surface[k].change != nil
            return !changed && score.syllables[k].total < syllableLine
        }
    }

    static let pitchKinds: Set<SpeakIssue.Kind> = [.pitchLow, .pitchHigh, .riseShort, .riseWrongWay, .fallShort, .startLow,
                                                   .notLowEnough, .tailRise, .notLevel, .sandhi33, .followShape, .neutralLong]
    static let soundKinds: Set<SpeakIssue.Kind> = [.consonantSound, .vowelSound, .breathShort, .breathLong]

    /// The issue to give the advice for a tone, when the diagnosis had none on that syllable.
    nonisolated static func toneIssue(_ k: Int, said: Int) -> SpeakIssue {
        let kind: SpeakIssue.Kind = switch said {
        case 1: .notLevel
        case 2: .riseWrongWay
        case 3: .notLowEnough
        case 4: .fallShort
        default: .neutralLong
        }
        return SpeakIssue(kind: kind, syllable: k, mine: 0, model: 0, cost: 1, skill: said == 5 ? .sandhi : .tone)
    }

    private static func advice(_ issue: SpeakIssue?, verdict: SpeakVerdict, word: WordTones) -> String {
        guard let issue else { return L("手本をよく聞いて、一音ずつはっきり言いましょう") }
        let breath = issue.syllable.flatMap { verdict.breaths[safe: $0] }
        return SpeakFeedbackText.fix(issue, word: word, breath: breath)
    }

    // MARK: - What the recognition heard

    nonisolated enum Heard: Sendable, Equatable {
        /// The word, a word that sounds the same, or one with a sound Taiwan does not keep apart.
        case same
        /// The same sounds with this syllable's tone different (the tone it heard; nil when the reading has none).
        case tone(Int, Int?)
        /// Another word.
        case other
    }

    /// Compares what the recognition wrote with the word, by the readings of its characters
    /// (`StringTransform.mandarinToLatin`, the Unicode Han database's readings).
    nonisolated static func compare(heard text: String, word: WordTones) -> Heard {
        guard let diffs = toneDifferences(heard: text, word: word) else { return .other }
        return diffs.first.map { .tone($0.syllable, $0.tone) } ?? .same
    }

    /// Every syllable the recognition wrote in another tone than the word's (with the tone it wrote; nil when the
    /// reading has none) — empty when it wrote the word; nil when it wrote another word.
    nonisolated static func toneDifferences(heard text: String, word: WordTones) -> [(syllable: Int, tone: Int?)]? {
        let han = text.filter { WordTones.isHan(String($0)) }
        guard !han.isEmpty else { return nil }
        if han == word.headword { return [] }
        guard let read = readings(of: han), read.count == word.syllables.count else { return nil }
        let surface = ToneSandhi.surface(word)
        var out: [(syllable: Int, tone: Int?)] = []
        for (k, heard) in read.enumerated() {
            let want = word.syllables[k]
            guard taiwanSame(PhoneEar.toneless(heard), PhoneEar.toneless(want.pinyin)) else { return nil }
            let heardTone = WordTones.tone(ofPinyin: heard)
            // Either the dictionary's tone or the one natives say here (3+3, 一, 不) is the word.
            let said = surface.indices.contains(k) ? surface[k].said : want.tone
            let fits = heardTone == want.tone || heardTone == said || heardTone == 5 || want.tone == 5
            if !fits { out.append((k, heardTone)) }
        }
        return out
    }

    /// Each character's pinyin with its tone mark.
    nonisolated static func readings(of han: String) -> [String]? {
        var out: [String] = []
        for c in han {
            guard let r = String(c).applyingTransform(.mandarinToLatin, reverse: false)?.lowercased(),
                  !r.isEmpty, !r.contains(" "), !WordTones.isHan(String(r.prefix(1))) else { return nil }
            out.append(r)
        }
        return out
    }

    /// Two toneless syllables a Taiwanese listener takes for the same: equal, or apart only by zh/z, ch/c, sh/s or a
    /// final -ng/-n after e or i.
    nonisolated static func taiwanSame(_ a: String, _ b: String) -> Bool {
        a == b || plain(a) == plain(b)
    }

    nonisolated static func plain(_ s: String) -> String {
        var s = s
        for (from, to) in [("zh", "z"), ("ch", "c"), ("sh", "s")] where s.hasPrefix(from) {
            s = to + s.dropFirst(from.count)
        }
        if s.hasSuffix("eng") || s.hasSuffix("ing") { s.removeLast() }
        return s
    }
}
