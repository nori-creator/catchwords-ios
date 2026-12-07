import Foundation

// 単語帳の復習（学習モード、owner 2026-12-05〜06）. What each question asks and how its answer is graded.
//
// - No question on the word alone (「ただ単語単体の問題はやめる」): every question is one of the word's chunks (使い方の型),
//   a different one each time it comes (「単語に関するチャンクは一つではなく複数問題に紛れ込ませて」).
// - The form follows the word's memory stage (`BookStage`, the days fixed on 11-29): from choosing a chunk and saying it,
//   to saying it without help, to telling the similar words apart in a sentence, to saying a sentence in the reader's
//   language with the chunk named (「日本語の訳と使うべきチャンクを指定してoutputさせる」), to answering a question in
//   one's own words with the pattern named (「最後のレベルは型の指定をして…自分の言いたいことを言う」).
// - The wrong chunks get closer to the answer as the stage goes up (「記憶の段階ごとに難しく…一箇所だけ違うような選択肢」):
//   another word (far) → one word different (near) → one character, the order, or the confusable word (one).
// - The grade is from the four things the owner named (「問題の種類、問題の難易度、回答の正解不正解、正解するまでの時間」):
//   right or wrong; the time against this learner's own usual time for the form (slow, or helped → Hard); and how
//   strong the form is as evidence (`strength`, sent as the server's `gain` — the FSRS computation stays as it is).
//   The numbers (0.35 … 1, 1.5 times the usual time) are Claude's (12-05 第6〜7版): the research supports the order
//   (recalling is stronger than recognising, a sentence stronger than a chunk), not the exact values.

/// The question's form.
nonisolated enum ReviewForm: String, Sendable, Equatable, CaseIterable {
    /// 復習ファスト: the picture and a chunk's meaning → the chunk among four (no voice).
    case pick
    /// 選んで言う: the formula and a chunk's meaning → the chunk among four, then say it.
    case chooseSay
    /// チャンクを言う: a chunk's meaning → say the chunk (段2 with the formula shown as a hint).
    case sayChunk
    /// 使い分け: a sentence with a blank → the similar word that fits.
    case contrast
    /// 指定の形で言う: a sentence in the reader's language and the chunk to use → say the sentence.
    case saySentence
    /// 型で自分の答え: a question and the pattern to use → answer in one's own words.
    case ownAnswer

    /// Answered by saying something (the microphone, or said in the head where it cannot listen).
    var speaks: Bool { self == .chooseSay || self == .sayChunk || self == .saySentence || self == .ownAnswer }

    /// The learner's usual time for the form before there are enough of their own (ms).
    var usualMs: Int {
        switch self {
        case .pick: 3500
        case .chooseSay: 7000
        case .sayChunk: 6000
        case .contrast: 6000
        case .saySentence: 12000
        case .ownAnswer: 20000
        }
    }

    var name: String {
        switch self {
        case .pick: L("チャンクを選ぶ")
        case .chooseSay: L("選んで言う")
        case .sayChunk: L("チャンクを言う")
        case .contrast: L("使い分け")
        case .saySentence: L("指定の形で言う")
        case .ownAnswer: L("型で自分の答え")
        }
    }
}

/// One question of the review.
nonisolated struct ReviewQuestion: Sendable, Equatable, Identifiable {
    nonisolated struct Option: Sendable, Equatable, Hashable {
        let text: String
        let right: Bool
        /// Why a wrong chunk is wrong (shown after the answer), when the pack says.
        let why: String
    }

    let id: String
    let stickerId: String
    let headword: String
    let stage: BookStage
    let form: ReviewForm
    /// The chunk asked (its text — the rotation remembers it).
    let chunk: String
    let formula: [GrammarPart]
    /// The formula's fixed words, in order (what the listening looks for).
    let keys: [String]
    /// The word's own part of the chunk (drawn in blue).
    let marks: [String]
    /// The prompt in the reader's language: the chunk's meaning, the sentence to say, the question's meaning.
    let ask: String
    /// The formula is on the screen before the answer.
    let showsFormula: Bool
    let options: [Option]
    /// What the learner should say (the chunk, the sentence, a model answer).
    let expected: String
    /// 使い分け: the sentence before and after its blank, and its meaning.
    let before: String
    let after: String
    /// 型で自分の答え: the question, heard and shown.
    let question: String?
    /// Shown after the answer, in the reader's language: why (使い分け), the model answer's meaning (型で自分の答え).
    var note: String = ""
    /// How strong a right answer is as evidence (the server's `gain`, 0.2–1).
    let strength: Double
    /// Asked again after a wrong answer (not graded twice).
    var again = false

    var right: String { options.first(where: \.right)?.text ?? expected }
}

/// The review's planner (pure: the tests run it).
enum ReviewPlan {
    static let roundSize = 10
    static let fastRoundSize = 20

    /// The forms a stage asks, the first one that the word has the material for (`roll` 0–9 picks the shares).
    /// Shares (12-05 第7版, Claude's): 段1 選んで言う; 段2 選んで言う 6 / チャンクを言う（ヒント）4; 段3 チャンクを言う 4 /
    /// 使い分け 3 / 選んで言う 3; 段4 指定の形で言う 6 / 使い分け 4; 段5 型で自分の答え 6 / 使い分け 4.
    static func forms(_ stage: BookStage, roll: Int) -> [ReviewForm] {
        let r = ((roll % 10) + 10) % 10
        switch stage {
        case .see: return [.chooseSay]
        case .hear: return r < 6 ? [.chooseSay, .sayChunk] : [.sayChunk, .chooseSay]
        case .say:
            if r < 4 { return [.sayChunk, .contrast, .chooseSay] }
            if r < 7 { return [.contrast, .sayChunk, .chooseSay] }
            return [.chooseSay, .sayChunk, .contrast]
        case .write:
            return r < 6 ? [.saySentence, .contrast, .sayChunk, .chooseSay] : [.contrast, .saySentence, .sayChunk, .chooseSay]
        case .use:
            return r < 6 ? [.ownAnswer, .saySentence, .contrast, .sayChunk, .chooseSay]
                : [.contrast, .ownAnswer, .saySentence, .sayChunk, .chooseSay]
        }
    }

    /// How alike the wrong chunks are at a stage.
    static func level(_ stage: BookStage) -> StudyPack.Choice.Level {
        switch stage {
        case .see: .far
        case .hear: .near
        case .say, .write, .use: .one
        }
    }

    /// The evidence of a right answer (`gain`): a 2-way choice is weak, a 4-way chunk choice half, a chunk said with the
    /// formula in view most of a recall, said without help or in a sentence a full recall. Said in the head (no
    /// microphone): at most 0.7 — the learner's own mark.
    static func strength(_ form: ReviewForm, options: Int, hint: Bool) -> Double {
        switch form {
        case .pick: 0.5
        case .chooseSay: 0.6
        case .sayChunk: hint ? 0.8 : 1
        case .contrast: options <= 2 ? 0.35 : 0.5
        case .saySentence, .ownAnswer: 1
        }
    }

    static let inHeadMax = 0.7

    // MARK: Chunks

    /// The chunks a word can be asked with: the formula chunks (most used first), else its first chunk.
    static func chunks(_ w: StudyWord) -> [UsageChunk] {
        if !w.formulaChunks.isEmpty { return w.formulaChunks }
        return w.chunk.map { [$0] } ?? []
    }

    /// The chunk not asked for the longest time (never asked first, then the oldest), most used first among equals.
    static func nextChunk(_ chunks: [UsageChunk], lastAsked: [String: Date]) -> UsageChunk? {
        chunks.enumerated().min { a, b in
            let da = lastAsked[a.element.text] ?? .distantPast
            let db = lastAsked[b.element.text] ?? .distantPast
            return da == db ? a.offset < b.offset : da < db
        }?.element
    }

    /// The formula as the review draws it: the chunk's formula, or (a chunk without one) its parts, the word's own blue.
    static func formula(_ c: UsageChunk, headword: String) -> [GrammarPart] {
        if c.formula != nil { return WordDrill.formula(c, headword: headword) }
        let head = c.headForm(headword)
        return c.parts.map { GrammarPart(text: $0.text, kind: $0.text.contains(head) || head.contains($0.text) ? .key : .word) }
    }

    static func keys(_ c: UsageChunk, headword: String) -> [String] {
        if c.formula != nil { return WordDrill.keys(c) }
        return [c.headForm(headword)]
    }

    // MARK: Questions

    /// The question for a word at its stage, with the material it has. Nil when the word has no chunk yet (its
    /// explanation is not written): a word alone is not asked.
    static func question(_ w: StudyWord, stage: BookStage, fast: Bool, pack: StudyPack?, pool: [String],
                         lastAsked: [String: Date], roll: Int, index: Int) -> ReviewQuestion? {
        guard let chunk = nextChunk(chunks(w), lastAsked: lastAsked) else { return nil }
        let list: [ReviewForm] = fast ? [.pick] : ReviewPlan.forms(stage, roll: roll)
        for form in list {
            if let q = make(form, w, chunk: chunk, stage: stage, pack: pack, pool: pool, roll: roll, index: index) { return q }
        }
        return nil
    }

    static func make(_ form: ReviewForm, _ w: StudyWord, chunk: UsageChunk, stage: BookStage, pack: StudyPack?,
                     pool: [String], roll: Int, index: Int) -> ReviewQuestion? {
        let formula = ReviewPlan.formula(chunk, headword: w.headword)
        let keys = ReviewPlan.keys(chunk, headword: w.headword)
        let head = chunk.headForm(w.headword)
        let marks = keys.filter { $0.contains(head) || head.contains($0) }
        let meaning = ReaderLanguage.shown(pack?.choice(for: chunk.text)?.ja ?? "").isEmpty
            ? ReaderLanguage.shown(chunk.ja) : ReaderLanguage.shown(pack?.choice(for: chunk.text)?.ja ?? "")
        let id = "\(w.id)-\(index)-\(form.rawValue)"
        func q(ask: String, showsFormula: Bool, options: [ReviewQuestion.Option] = [], expected: String,
               before: String = "", after: String = "", question: String? = nil, strength: Double) -> ReviewQuestion {
            ReviewQuestion(id: id, stickerId: w.id, headword: w.headword, stage: stage, form: form,
                           chunk: chunk.text, formula: formula, keys: keys, marks: marks.isEmpty ? keys : marks,
                           ask: ask, showsFormula: showsFormula, options: options, expected: expected, before: before,
                           after: after, question: question, strength: strength)
        }
        switch form {
        case .pick, .chooseSay:
            guard !meaning.isEmpty else { return nil }
            let wrong = wrongChunks(chunk.text, level: level(stage), pack: pack, pool: pool, seed: roll &+ index)
            guard wrong.count >= 2 else { return nil }
            let options = BookQuizPlan.rotate([ReviewQuestion.Option(text: chunk.text, right: true, why: "")] + wrong,
                                              by: roll &+ index)
            return q(ask: meaning, showsFormula: form == .chooseSay, options: options, expected: chunk.text,
                     strength: strength(form, options: options.count, hint: false))
        case .sayChunk:
            guard !meaning.isEmpty else { return nil }
            let hint = stage <= .hear
            return q(ask: meaning, showsFormula: hint, expected: chunk.text,
                     strength: strength(form, options: 0, hint: hint))
        case .contrast:
            guard let quiz = pack?.contrast?.quiz, !quiz.isEmpty else { return nil }
            let blank = quiz[((roll &+ index) % quiz.count + quiz.count) % quiz.count]
            let others = blank.options.filter { $0 != blank.answer }
            let count = stage <= .say ? 2 : min(3, blank.options.count)
            let shown = [blank.answer] + BookQuizPlan.rotate(others, by: roll).prefix(max(1, count - 1))
            let options = BookQuizPlan.rotate(shown.map { ReviewQuestion.Option(text: $0, right: $0 == blank.answer, why: "") },
                                              by: roll &+ index)
            let (before, after) = blank.halves
            var x = q(ask: ReaderLanguage.shown(blank.ja), showsFormula: false, options: options, expected: blank.filled,
                      before: before, after: after, strength: strength(form, options: options.count, hint: false))
            x.note = ReaderLanguage.shown(blank.why)
            return x
        case .saySentence:
            guard let s = sentence(w, chunk: chunk, pack: pack, roll: roll) else { return nil }
            return q(ask: s.ja, showsFormula: true, expected: s.zh, strength: strength(form, options: 0, hint: false))
        case .ownAnswer:
            let questions = pack?.questions ?? []
            guard let x = questions.first(where: { $0.chunk == chunk.text }) ?? questions.first else { return nil }
            // The pattern named is the question's own chunk (the pack writes a question per chunk).
            let c = chunks(w).first(where: { $0.text == x.chunk }) ?? chunk
            var own = ReviewQuestion(
                id: id, stickerId: w.id, headword: w.headword, stage: stage, form: form, chunk: c.text,
                formula: ReviewPlan.formula(c, headword: w.headword), keys: ReviewPlan.keys(c, headword: w.headword),
                marks: ReviewPlan.keys(c, headword: w.headword).filter { $0.contains(c.headForm(w.headword)) },
                ask: ReaderLanguage.shown(x.qJa), showsFormula: true, options: [], expected: x.model, before: "", after: "",
                question: x.q, strength: strength(form, options: 0, hint: false))
            own.note = ReaderLanguage.shown(x.modelJa)
            return own
        }
    }

    /// A sentence that says the chunk, with its meaning in the reader's language: the pack's, else the card's.
    static func sentence(_ w: StudyWord, chunk: UsageChunk, pack: StudyPack?, roll: Int) -> (zh: String, ja: String)? {
        let found = WordDrill.sentences(w, chunk: chunk, pack: pack)
            .map { (zh: $0.zh, ja: ReaderLanguage.shown($0.ja)) }
            .filter { !$0.ja.isEmpty && $0.zh != chunk.text }
        guard !found.isEmpty else { return nil }
        return found[((roll % found.count) + found.count) % found.count]
    }

    /// Three wrong chunks at the level, the closest the pack has: one → near → far, then other words' chunks (`pool`).
    static func wrongChunks(_ answer: String, level: StudyPack.Choice.Level, pack: StudyPack?, pool: [String],
                            seed: Int) -> [ReviewQuestion.Option] {
        var out: [ReviewQuestion.Option] = []
        var seen: Set<String> = [answer]
        func add(_ text: String, _ why: String) {
            let t = text.trimmingCharacters(in: .whitespaces)
            guard out.count < 3, !t.isEmpty, seen.insert(t).inserted else { return }
            out.append(ReviewQuestion.Option(text: t, right: false, why: why))
        }
        let order: [StudyPack.Choice.Level] = switch level {
        case .one: [.one, .near, .far]
        case .near: [.near, .far, .one]
        case .far: [.far, .near]
        }
        if let choice = pack?.choice(for: answer) {
            for l in order { for x in choice.wrong(l) { add(x.text, x.why) } }
        }
        for t in BookQuizPlan.rotate(pool, by: seed) { add(t, "") }
        return out
    }

    /// The same chunk asked again three questions later after a wrong answer, one stage easier (not graded again).
    static func again(_ q: ReviewQuestion, word: StudyWord, pack: StudyPack?, pool: [String], index: Int) -> ReviewQuestion? {
        let chunk = chunks(word).first(where: { $0.text == q.chunk }) ?? chunks(word).first
        guard let chunk else { return nil }
        let form: ReviewForm = q.form == .pick ? .pick : .chooseSay
        var x = make(form, word, chunk: chunk, stage: q.stage.easier, pack: pack, pool: pool, roll: index, index: 900 + index)
            ?? make(.sayChunk, word, chunk: chunk, stage: .hear, pack: pack, pool: pool, roll: index, index: 900 + index)
        x?.again = true
        return x
    }
}

// MARK: - What was said

/// Whether what the phone heard answers the question (toneless syllables, like the drill's `DrillJudge`).
nonisolated enum ReviewJudge {
    /// The chunk said: its words in order and most of it.
    static func chunk(_ heard: String, _ q: ReviewQuestion) -> Bool {
        DrillJudge.said(heard, expected: q.expected, keys: q.keys)
    }

    /// A sentence said from its meaning: the chunk's words in order, and about as long as the model (another wording of
    /// the rest is fine — the learner was given the meaning, not the words).
    static func sentence(_ heard: String, _ q: ReviewQuestion) -> Bool {
        if DrillJudge.said(heard, expected: q.expected, keys: q.keys) { return true }
        let got = DrillJudge.syllables(heard)
        let want = DrillJudge.syllables(q.expected)
        return DrillJudge.hasKeys(got, q.keys) && Double(got.count) >= Double(want.count) * 0.6
    }

    /// One's own answer: the pattern's words in order and something more.
    static func own(_ heard: String, _ q: ReviewQuestion) -> Bool {
        DrillJudge.answered(heard, keys: q.keys)
    }

    static func judge(_ heard: String, _ q: ReviewQuestion) -> Bool {
        switch q.form {
        case .saySentence: sentence(heard, q)
        case .ownAnswer: own(heard, q)
        default: chunk(heard, q)
        }
    }
}

// MARK: - The grade

/// Right or wrong, slow or helped, and how strong: what is sent to `gradeReview`.
struct ReviewGrade: Equatable {
    let correct: Bool
    /// FSRS's Hard: right, but slower than 1.5 times the learner's usual time for the form, helped (a hint, the model
    /// heard, the second try), a choice made too fast to have been read (under 0.6 s), or said with the tones under the
    /// pronunciation coach's line (`SpokenTurn.toneLow`, 2026-12-07).
    let hard: Bool
    let gain: Double
    /// `recall` for an answer the learner produced (said, said in the head), else `choice` (an older server reads this).
    let evidence: String

    static func of(_ q: ReviewQuestion, correct: Bool, ms: Int, usualMs: Int?, helped: Bool, inHead: Bool,
                   toneLow: Bool = false) -> ReviewGrade {
        let usual = usualMs ?? q.form.usualMs
        let tooFast = (q.form == .pick || q.form == .contrast) && ms < 600
        let hard = correct && (helped || Double(ms) > Double(usual) * 1.5 || tooFast || toneLow)
        var gain = q.strength
        if inHead, q.form.speaks { gain = min(gain, ReviewPlan.inHeadMax) }
        let recall = q.form.speaks
        return ReviewGrade(correct: correct, hard: hard, gain: gain, evidence: recall ? "recall" : "choice")
    }
}

/// This learner's usual time for each form: the median of the last 30 right answers (kept on this phone), used once
/// there are five.
enum ReviewTimes {
    static let keep = 30
    static let enough = 5

    private static func key(_ form: ReviewForm) -> String { "study.review.ms.\(form.rawValue)" }

    static func usual(_ form: ReviewForm, defaults: UserDefaults = .standard) -> Int? {
        median(defaults.array(forKey: key(form)) as? [Int] ?? [])
    }

    static func note(_ form: ReviewForm, ms: Int, defaults: UserDefaults = .standard) {
        guard ms > 0 else { return }
        var list = defaults.array(forKey: key(form)) as? [Int] ?? []
        list.append(ms)
        defaults.set(Array(list.suffix(keep)), forKey: key(form))
    }

    nonisolated static func median(_ list: [Int]) -> Int? {
        guard list.count >= enough else { return nil }
        let s = list.sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }
}

/// Which chunk of each word was asked when (kept on this phone): the next question asks the one not asked longest.
enum ReviewChunkLog {
    private static func key(_ stickerId: String) -> String { "study.review.chunks.\(stickerId)" }

    static func lastAsked(_ stickerId: String, defaults: UserDefaults = .standard) -> [String: Date] {
        (defaults.dictionary(forKey: key(stickerId)) as? [String: Double] ?? [:]).mapValues { Date(timeIntervalSince1970: $0) }
    }

    static func note(_ stickerId: String, chunk: String, at: Date = Date(), defaults: UserDefaults = .standard) {
        var d = defaults.dictionary(forKey: key(stickerId)) as? [String: Double] ?? [:]
        d[chunk] = at.timeIntervalSince1970
        defaults.set(d, forKey: key(stickerId))
    }
}
