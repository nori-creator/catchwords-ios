import Foundation

/// 声に出した文の添削 (owner 2026-12-09: 「ユーザーが言ったことを認識して、それが文法的に語彙的に合ってるかどうか…文法面、
/// 語彙面と発音、この3つでフィードバック」「ユーザーがアウトプットしたものを、添削してほしい…どこが間違っていて、文法的な解説、
/// 語彙解説、どういうふうに言うと自然かとか解説もしてほしい。必ずその指定のその学習している型を使って言いたい」).
///
/// The phone's own recognition writes what the learner said; that text, the pattern being learned (its formula and its
/// fixed words), the model sentence and the question go to the server (`checkSpokenSentence`, `spoken-check.ts`), where
/// a text AI corrects it: what was said → what is off (grammar or vocabulary, the fixed form, why) → how the pattern
/// was used → **two versions** (owner 2026-12-10: 「その人の文を使った添削と、最も自然な文の添削、2つ乗っけてほしい」):
/// the learner's own sentence fixed as little as possible (`corrected`, with the pattern on a pattern turn), and the
/// sentence a Taiwanese speaker would say from scratch (`natural`, free of the pattern) and why. The two marks
/// (文法・語彙) are made on the server from the number and weight of the mistakes, not by the AI.
///
/// What leaves the phone: the recognised text and its other candidates, the pattern, the model sentence, the question,
/// the word practised. **Never the voice** — the pronunciation is measured on the phone (`SpokenSentence`,
/// `SpeakGate`). A sentence said as the model needs no AI: it is right as it is (`asModel`).
///
/// Developers only for now (`enabled`): the server function is not on the production server yet, and the privacy
/// policy and the AI consent screen do not say it (the owner's call).
nonisolated enum SpokenCheck {
    @MainActor static var enabled: Bool { AdminAccess.shared.isAdmin }

    /// What the screen knows about the turn.
    struct Context: Sendable, Equatable {
        /// The pattern as it is shown: 「比起 ＋ [名詞A]，更 ＋ 喜歡 ＋ [名詞B]」.
        var formula: String? = nil
        /// The pattern's fixed words, in order.
        var keys: [String] = []
        /// The question asked (a free answer).
        var question: String? = nil
        /// The word practised (the wordbook's word).
        var headword: String? = nil

        var isEmpty: Bool { formula == nil && keys.isEmpty && question == nil && headword == nil }
    }

    struct Issue: Codable, Sendable, Equatable, Identifiable {
        enum Kind: String, Codable, Sendable { case grammar, vocabulary }
        enum Level: String, Codable, Sendable { case major, minor }

        var kind: Kind
        var level: Level
        /// The part of what was said, and its fixed form.
        var wrong: String
        var right: String
        /// Why, in the reader's language.
        var why: String

        var id: String { "\(kind.rawValue)|\(wrong)|\(right)" }
    }

    struct Pattern: Codable, Sendable, Equatable {
        enum Use: String, Codable, Sendable { case right, wrong, missing }

        var use: Use
        /// How to say it with the pattern (empty when it was used right).
        var note: String
    }

    struct Result: Codable, Sendable, Equatable {
        /// The sentence the learner said, as the AI read the recognition (same-sounding characters put right).
        var said: String
        /// What the learner meant, in the reader's language.
        var intent: String
        /// 0–100 each.
        var grammar: Int
        var vocabulary: Int
        var issues: [Issue]
        var pattern: Pattern?
        /// Whether the question was answered (nil: no question).
        var answered: Bool?
        /// あなたの文を直すと: the learner's words and order kept, only what is wrong fixed — with the pattern on a
        /// pattern turn (nil: nothing to fix).
        var corrected: String?
        /// ネイティブならこう言う: how a Taiwanese speaker would say it from scratch, free of the pattern (nil: the same
        /// as `best`).
        var natural: String?
        var naturalWhy: String
        /// Whether `natural` keeps the pattern's fixed words in order (nil: no `natural`, or no fixed words). Read by
        /// the server's code, not by the AI.
        var naturalUsesPattern: Bool? = nil

        /// Nothing to fix.
        var isClean: Bool { issues.isEmpty && (pattern?.use ?? .right) == .right }
        /// The sentence to say next time: the corrected one, else what was said.
        var best: String { corrected ?? said }

        /// The explanations kept to the reader's language (docs/language-rules.md R10): one the AI wrote in another
        /// language is left out, never shown. The server checks the language too; this is the screen's own guard.
        @MainActor func inReaderLanguage() -> Result {
            var out = self
            out.intent = ReaderLanguage.shown(intent)
            out.naturalWhy = ReaderLanguage.shown(naturalWhy)
            out.issues = issues.map { issue in
                var kept = issue
                kept.why = ReaderLanguage.shown(issue.why)
                return kept
            }
            out.pattern = pattern.map { Pattern(use: $0.use, note: ReaderLanguage.shown($0.note)) }
            return out
        }

        /// A sentence said as its model: right as it is.
        static func asModel(_ sentence: String) -> Result {
            Result(said: sentence, intent: "", grammar: 100, vocabulary: 100, issues: [],
                   pattern: Pattern(use: .right, note: ""), answered: nil, corrected: nil, natural: nil, naturalWhy: "")
        }
    }

    /// A sentence the learner wrote (聽寫の短文・作文), corrected by the same rules without the speech recognition's
    /// own (a character written wrong is the learner's): up to `writtenMax` characters.
    static let writtenMax = 120

    /// The recognition wrote the model sentence: the same syllables in the same order, whatever characters it chose
    /// for them and whatever their tones (a same-sounding character is the recogniser's choice, not the learner's
    /// mistake).
    static func saidAsModel(heard: String, expected: String) -> Bool {
        let want = DrillJudge.syllables(expected)
        return !want.isEmpty && DrillJudge.syllables(heard) == want
    }

    /// There is something to correct: at least two characters were heard.
    static func worthChecking(_ heard: String) -> Bool {
        DrillJudge.syllables(heard).count >= 2
    }

    /// The formula as one line: fixed words as they are, what goes in between brackets, joined by ＋; a mark (，)
    /// stays where it is.
    static func formulaText(_ parts: [GrammarPart]) -> String {
        var out = ""
        for part in parts {
            let text = part.text.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { continue }
            let mark = part.kind == .plain || text.unicodeScalars.allSatisfy { !CharacterSet.alphanumerics.contains($0) }
            if mark {
                out += text
            } else {
                let shown = part.kind == .slot ? "[\(text)]" : text
                let afterMark = out.last.map { !$0.isLetter && !$0.isNumber && $0 != "]" } ?? true
                out += (out.isEmpty || afterMark ? "" : " ＋ ") + shown
            }
        }
        return out
    }

    /// What differs between what was said and the corrected sentence, character by character (the longest common
    /// run of characters in order is what stayed): true marks a character of `said` that went away, and one of
    /// `corrected` that is new or moved. Marks (，。？) are never marked.
    static func changes(said: String, corrected: String) -> (said: [Bool], corrected: [Bool]) {
        let a = Array(said), b = Array(corrected)
        var keepA = [Bool](repeating: false, count: a.count), keepB = [Bool](repeating: false, count: b.count)
        if !a.isEmpty, !b.isEmpty {
            // lcs[i][j]: the longest common run of a[i...] and b[j...].
            var lcs = [[Int]](repeating: [Int](repeating: 0, count: b.count + 1), count: a.count + 1)
            for i in stride(from: a.count - 1, through: 0, by: -1) {
                for j in stride(from: b.count - 1, through: 0, by: -1) {
                    lcs[i][j] = a[i] == b[j] ? lcs[i + 1][j + 1] + 1 : max(lcs[i + 1][j], lcs[i][j + 1])
                }
            }
            var i = 0, j = 0
            while i < a.count, j < b.count {
                if a[i] == b[j] {
                    keepA[i] = true
                    keepB[j] = true
                    i += 1
                    j += 1
                } else if lcs[i + 1][j] >= lcs[i][j + 1] {
                    i += 1
                } else {
                    j += 1
                }
            }
        }
        func mark(_ c: Character) -> Bool { !c.isLetter && !c.isNumber }
        return (a.indices.map { !keepA[$0] && !mark(a[$0]) }, b.indices.map { !keepB[$0] && !mark(b[$0]) })
    }

    // MARK: - Calling the server

    private struct Reply: Decodable {
        var check: Result?
    }

    private static func clip(_ text: String, _ max: Int) -> String {
        String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(max))
    }

    /// The request as `NativeAPI.call` sends it (the server's limits kept here: 80 characters a spoken sentence, 120
    /// a written one, four other candidates, eight fixed words).
    static func body(heard: String, alternatives: [String], expected: String?, context: Context,
                     written: Bool = false) -> [String: Any]? {
        let longest = written ? writtenMax : 80
        let text = clip(heard, longest)
        guard !text.isEmpty else { return nil }
        var body: [String: Any] = ["heard": text]
        if written { body["mode"] = "written" }
        let others = written ? [] : alternatives.map { clip($0, 80) }.filter { !$0.isEmpty && $0 != text }
        if !others.isEmpty { body["alternatives"] = Array(others.prefix(4)) }
        if let expected, !clip(expected, longest).isEmpty { body["expected"] = clip(expected, longest) }
        if let formula = context.formula, !clip(formula, 160).isEmpty { body["formula"] = clip(formula, 160) }
        let keys = context.keys.map { clip($0, 12) }.filter { !$0.isEmpty }
        if !keys.isEmpty { body["keys"] = Array(keys.prefix(8)) }
        if let question = context.question, !clip(question, 80).isEmpty { body["question"] = clip(question, 80) }
        if let headword = context.headword, !clip(headword, 12).isEmpty { body["headword"] = clip(headword, 12) }
        return body
    }

    /// nil: the server had nothing usable, or could not be reached (the screen shows the pronunciation alone).
    @MainActor static func check(heard: String, alternatives: [String], expected: String?,
                                 context: Context) async -> Result? {
        guard let sent = body(heard: heard, alternatives: alternatives, expected: expected, context: context),
              let reply = try? await NativeAPI.call("checkSpokenSentence", sent, as: Reply.self, timeout: 25)
        else { return nil }
        return reply.check?.inReaderLanguage()
    }

    /// The same for a sentence the learner wrote. nil: nothing usable, or the server could not be reached.
    @MainActor static func checkWritten(_ sentence: String, context: Context) async -> Result? {
        guard let sent = body(heard: sentence, alternatives: [], expected: nil, context: context, written: true),
              let reply = try? await NativeAPI.call("checkSpokenSentence", sent, as: Reply.self, timeout: 25)
        else { return nil }
        return reply.check?.inReaderLanguage()
    }
}
