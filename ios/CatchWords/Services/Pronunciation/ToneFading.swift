import Foundation

/// 聞き分け 2.0: in 「聞き分けの練習」 a 2nd or 3rd tone is first played with its melody widened, and comes back to the
/// natural voice step by step as the learner answers right (the redesign of 2026-12-07: 「第2声・第3声だけ大げさな手本から
/// 自然な手本へ戻す」).
///
/// - Cao, Pavlik & Bidelman (2024, Frontiers in Psychology 15, 1403816): a wider F0 range helped English speakers
///   identify Tones 2 and 3 but made Tones 1 and 4 harder — so only 2 and 3 are widened. Read from the abstract.
/// - Fading back to natural is the classic way to use exaggerated sounds (Jamieson & Morosan 1986, Perception &
///   Psychophysics 40). It is not shown to beat training on many natural voices: for Japanese adults learning English
///   r/l, fading, enhancement and many natural voices all helped about as much (Iverson, Hazan & Bannister 2005, JASA;
///   abstracts). So the practice keeps its real Taiwanese voices and adds this only while the learner still mixes the
///   pair up.
/// - Only answers to the natural voice go into the listening counts (`ListeningStats`), which say whether the pair is
///   heard: an exaggerated tone is easier, and while one tone of a pair is widened the other is easier by contrast.
///
/// How far each step widens, the two answers in a row that move a step and where a pair starts are this app's choice.
/// The widths were checked on 全字庫's woman and man (數位發展部，CNS11643中文標準交換碼全字庫網站; 400 syllables each) with
/// the tone judge learned from Taiwanese speakers (`tools/pronunciation-lab/exaggerate.py`):
/// - Up to 1.5 times the widened tone stays its own: a 2nd passes the review's line 99.4 / 97.7 / 95.4 % at 1.15 / 1.3 /
///   1.5 (100 % natural); a 3rd 98–99 %, and its lead over the 2nd grows (−0.20 natural → −0.11 at 1.5).
/// - Past it the judge doubts them: at 1.75 a 2nd passes 91.4 %, a 3rd's lead falls back to −0.20 and the pitch lands
///   0.56 semitones from where it is sent (0.28 natural). So the strongest step is 1.5.
/// - Each widening is checked before it is played (`keeps`): from the strongest step 96 % of 2nds and 94 % of 3rds play
///   there, the rest a step lower, and 1.5 % of 3rds (none of the 2nds) natural.
/// The judge hears as an average Taiwanese listener, not a learner: it says a widened tone is still that tone, not that
/// it is easier to hear apart — that is the research's part (above).
nonisolated enum ToneFading {
    /// The widening at each step: 0 is the natural voice, the last the strongest.
    static let factors: [Double] = [1, 1.15, 1.3, 1.5]
    static var strongest: Int { factors.count - 1 }
    /// Right answers in a row that make the next items one step more natural.
    static let downAfter = 2
    /// Wrong answers in a row that make them one step stronger again.
    static let upAfter = 2
    /// The share of the melody's points (from the start) that stays where it is: the movement grows from there.
    static let onset = 0.15

    static func widens(_ tone: Int) -> Bool { tone == 2 || tone == 3 }
    static func applies(to a: Int, _ b: Int) -> Bool { widens(a) || widens(b) }

    /// The widening for a tone played at `step` (1 for the 1st and 4th tones, and at step 0).
    static func factor(step: Int, tone: Int) -> Double {
        guard widens(tone) else { return 1 }
        return factors[min(max(step, 0), strongest)]
    }

    /// Where a pair is: the step, and the answers in a row since it last moved.
    nonisolated struct State: Codable, Sendable, Equatable {
        var step: Int
        var rights = 0
        var wrongs = 0

        /// A pair the learner starts: the strongest step when it has a 2nd or 3rd tone, else natural.
        static func start(_ a: Int, _ b: Int) -> State {
            State(step: ToneFading.applies(to: a, b) ? ToneFading.strongest : 0)
        }

        var isNatural: Bool { step == 0 }

        /// After an answer: two right in a row → one step more natural, two wrong in a row → one step stronger (never
        /// past the strongest; at the natural voice two wrong do bring the widening back).
        mutating func answered(right: Bool) {
            if right {
                rights += 1
                wrongs = 0
                if rights >= ToneFading.downAfter, step > 0 {
                    step -= 1
                    rights = 0
                }
            } else {
                wrongs += 1
                rights = 0
                if wrongs >= ToneFading.upAfter, step < ToneFading.strongest {
                    step += 1
                    wrongs = 0
                }
            }
        }
    }

    /// A melody (levels across a syllable) widened by `factor`: its onset stays, every later point moves `factor`
    /// times as far from it. The 2nd rises further, the 3rd falls lower.
    static func widen(_ levels: [Double], by factor: Double) -> [Double] {
        guard factor != 1, !levels.isEmpty else { return levels }
        let head = max(1, Int((onset * Double(levels.count)).rounded()))
        let anchor = levels.prefix(head).reduce(0, +) / Double(head)
        return levels.map { anchor + factor * ($0 - anchor) }
    }

    /// The highest step from `step` down to 1 at which `attempt` gives a recording — it returns nil when it cannot make
    /// one or the tone judge does not keep it (`keeps`) — and that step; nil when none does: the natural voice is
    /// played then, and its answer counts as natural.
    static func strongestKept<T>(from step: Int, _ attempt: (Int) -> T?) -> (step: Int, made: T)? {
        var s = min(step, strongest)
        while s > 0 {
            if let made = attempt(s) { return (s, made) }
            s -= 1
        }
        return nil
    }

    /// Whether the tone judge still hears syllable `k` of a widened recording as `said[k]`, the tone it is made to be:
    /// at the review's line, or — when the judge already doubts the plain recording — no less than that. A widening
    /// must not teach a tone that Taiwanese ears would not take for it. `range`: the plain recording's (the widening
    /// grows the melody on the speaker's scale, so both are measured on it). True without the judge.
    static func keeps(_ widened: [Float], plain: [Float], said: [Int], at k: Int, range: SpeakerRange,
                      judge: ToneJudge?) -> Bool {
        guard let judge else { return true }
        guard let w = ProsodyAnalyzer.analyze(widened, syllables: said.count) else { return false }
        let chance = judge.wanted(at: k, in: NormalizedSyllable.make(w, range: range), said: said)
        if chance >= judge.weights.line { return true }
        guard let p = ProsodyAnalyzer.analyze(plain, syllables: said.count) else { return false }
        return chance >= judge.wanted(at: k, in: NormalizedSyllable.make(p, range: range), said: said)
    }

    /// The step each pair has reached, on this device for this account ("2-3" → state).
    static func key(_ a: Int, _ b: Int) -> String { "\(min(a, b))-\(max(a, b))" }
}

/// Where each pair of tones stands in 聞き分け 2.0, on this device for the signed-in account (removed on sign-out and
/// with the account, `AccountCleanup`).
enum ToneFadingRecords {
    nonisolated private static func storeKey(_ userId: String?) -> String { "pron.toneFading.\(userId ?? "-")" }

    static var all: [String: ToneFading.State] {
        guard let data = UserDefaults.standard.data(forKey: storeKey(SupabaseClient.shared.userId)),
              let raw = try? JSONDecoder().decode([String: ToneFading.State].self, from: data) else { return [:] }
        return raw
    }

    static func state(_ a: Int, _ b: Int) -> ToneFading.State {
        all[ToneFading.key(a, b)] ?? .start(a, b)
    }

    static func save(_ state: ToneFading.State, _ a: Int, _ b: Int) {
        var raw = all
        raw[ToneFading.key(a, b)] = state
        guard let data = try? JSONEncoder().encode(raw) else { return }
        UserDefaults.standard.set(data, forKey: storeKey(SupabaseClient.shared.userId))
    }

    nonisolated static func removeRecords(userId: String?) {
        UserDefaults.standard.removeObject(forKey: storeKey(userId))
    }
}
