import Foundation

/// What the AI writes for a wordbook word's 予習 and 復習 (server `getStudyPack`, `study-pack.ts`), once per word and shared
/// by the learners with the same display language and level band (the band's row, like the examples and the chunks —
/// docs/sharing-rules.md). Everything is optional: the screens fall back to the card's own chunks and examples.
nonisolated struct StudyPack: Decodable, Sendable, Equatable {
    /// A chunk's drill: three sentences that say it, and three words to put in its slot.
    nonisolated struct Drill: Decodable, Sendable, Equatable {
        nonisolated struct Example: Decodable, Sendable, Equatable {
            let zh: String
            let ja: String
        }

        nonisolated struct Swap: Decodable, Sendable, Equatable {
            let cue: String
            let cueJa: String
            let zh: String

            enum CodingKeys: String, CodingKey {
                case cue, zh
                case cueJa = "cue_ja"
            }

            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                cue = (try? c.decode(String.self, forKey: .cue)) ?? ""
                cueJa = (try? c.decode(String.self, forKey: .cueJa)) ?? ""
                zh = (try? c.decode(String.self, forKey: .zh)) ?? ""
            }
        }

        let chunk: String
        let examples: [Example]
        let swaps: [Swap]

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            chunk = (try? c.decode(String.self, forKey: .chunk)) ?? ""
            examples = ((try? c.decode([Example].self, forKey: .examples)) ?? []).filter { !$0.zh.isEmpty }
            swaps = ((try? c.decode([Swap].self, forKey: .swaps)) ?? []).filter { !$0.cue.isEmpty && !$0.zh.isEmpty }
        }

        enum CodingKeys: String, CodingKey { case chunk, examples, swaps }
    }

    /// 「日本語 → 中国語のチャンク」: the answer and three wrong chunks at each difficulty.
    nonisolated struct Choice: Decodable, Sendable, Equatable {
        nonisolated struct Wrong: Decodable, Sendable, Equatable {
            let text: String
            let why: String

            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                text = ((try? c.decode(String.self, forKey: .text)) ?? "").trimmingCharacters(in: .whitespaces)
                why = (try? c.decode(String.self, forKey: .why)) ?? ""
            }

            init(text: String, why: String = "") {
                self.text = text
                self.why = why
            }

            enum CodingKeys: String, CodingKey { case text, why }
        }

        /// How alike the wrong chunks are: far (another word), near (one word differs), one (one character or the
        /// confusable word) — the review's stages make them harder (owner 2026-12-05: 「記憶の段階ごとに難しく…
        /// 一箇所だけ違うような選択肢」).
        enum Level: String, CaseIterable, Sendable { case far, near, one }

        let chunk: String
        let ja: String
        let far: [Wrong]
        let near: [Wrong]
        let one: [Wrong]

        func wrong(_ level: Level) -> [Wrong] {
            switch level {
            case .far: far
            case .near: near
            case .one: one
            }
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            chunk = (try? c.decode(String.self, forKey: .chunk)) ?? ""
            ja = (try? c.decode(String.self, forKey: .ja)) ?? ""
            func list(_ k: CodingKeys) -> [Wrong] {
                ((try? c.decode([Wrong].self, forKey: k)) ?? []).filter { !$0.text.isEmpty }
            }
            far = list(.far)
            near = list(.near)
            one = list(.one)
        }

        enum CodingKeys: String, CodingKey { case chunk, ja, far, near, one }
    }

    /// 似た語の区別: the conclusion (which word in which situation) and sentences with a blank.
    nonisolated struct Contrast: Decodable, Sendable, Equatable {
        nonisolated struct Line: Decodable, Sendable, Equatable {
            let when: String
            let word: String
        }

        nonisolated struct Blank: Decodable, Sendable, Equatable {
            let zh: String
            let answer: String
            let options: [String]
            let ja: String
            let why: String

            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                zh = (try? c.decode(String.self, forKey: .zh)) ?? ""
                answer = (try? c.decode(String.self, forKey: .answer)) ?? ""
                options = (try? c.decode([String].self, forKey: .options)) ?? []
                ja = (try? c.decode(String.self, forKey: .ja)) ?? ""
                why = (try? c.decode(String.self, forKey: .why)) ?? ""
            }

            enum CodingKeys: String, CodingKey { case zh, answer, options, ja, why }

            /// The sentence before and after its blank (＿＿).
            var halves: (String, String) {
                guard let r = zh.range(of: "＿＿") ?? zh.range(of: "__") else { return (zh, "") }
                return (String(zh[..<r.lowerBound]), String(zh[r.upperBound...]))
            }

            var filled: String {
                let (a, b) = halves
                return a + answer + b
            }
        }

        let conclusion: [Line]
        let quiz: [Blank]

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            conclusion = ((try? c.decode([Line].self, forKey: .conclusion)) ?? []).filter { !$0.word.isEmpty && !$0.when.isEmpty }
            quiz = ((try? c.decode([Blank].self, forKey: .quiz)) ?? [])
                .filter { !$0.zh.isEmpty && $0.options.contains($0.answer) && $0.options.count >= 2 }
        }

        enum CodingKeys: String, CodingKey { case conclusion, quiz }
    }

    /// A question answered in one's own words with a chunk (the review's last stage).
    nonisolated struct Question: Decodable, Sendable, Equatable {
        let chunk: String
        let q: String
        let qJa: String
        let model: String
        let modelJa: String

        enum CodingKeys: String, CodingKey {
            case chunk, q, model
            case qJa = "q_ja"
            case modelJa = "model_ja"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            chunk = (try? c.decode(String.self, forKey: .chunk)) ?? ""
            q = (try? c.decode(String.self, forKey: .q)) ?? ""
            qJa = (try? c.decode(String.self, forKey: .qJa)) ?? ""
            model = (try? c.decode(String.self, forKey: .model)) ?? ""
            modelJa = (try? c.decode(String.self, forKey: .modelJa)) ?? ""
        }
    }

    let drill: [Drill]
    let choices: [Choice]
    let contrast: Contrast?
    let questions: [Question]

    enum CodingKeys: String, CodingKey { case drill, choices, contrast, questions }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        drill = ((try? c.decode([Drill].self, forKey: .drill)) ?? []).filter { !$0.chunk.isEmpty }
        choices = ((try? c.decode([Choice].self, forKey: .choices)) ?? []).filter { !$0.chunk.isEmpty }
        contrast = try? c.decodeIfPresent(Contrast.self, forKey: .contrast)
        questions = ((try? c.decode([Question].self, forKey: .questions)) ?? []).filter { !$0.q.isEmpty }
    }

    func drill(for chunk: String) -> Drill? { drill.first { $0.chunk == chunk } }
    func choice(for chunk: String) -> Choice? { choices.first { $0.chunk == chunk } }
}

/// The packs read this session (by sticker). A word whose pack cannot be had (the server's口 not there yet, offline,
/// a word without a formula) is asked again after a while, never in a loop.
@Observable
final class StudyPacks {
    static let shared = StudyPacks()

    private(set) var byId: [String: StudyPack] = [:]
    private var asking: Set<String> = []
    private var missUntil: [String: Date] = [:]

    nonisolated private struct Reply: Decodable, Sendable {
        let pack: StudyPack?
    }

    func pack(_ stickerId: String) -> StudyPack? { byId[stickerId] }

    /// Reads (the first time, the server writes) the pack of these words, a few at a time, nearest first.
    func load(_ stickerIds: [String]) async {
        let now = Date()
        let want = stickerIds.filter { byId[$0] == nil && !asking.contains($0) && (missUntil[$0] ?? .distantPast) < now }
        guard !want.isEmpty else { return }
        asking.formUnion(want)
        await withTaskGroup(of: (String, StudyPack?).self) { group in
            for id in want.prefix(3) {
                group.addTask {
                    let r = try? await NativeAPI.call("getStudyPack", ["sticker_id": id], as: Reply.self, timeout: 60)
                    return (id, r?.pack)
                }
            }
            for await (id, pack) in group {
                asking.remove(id)
                if let pack { byId[id] = pack } else { missUntil[id] = Date().addingTimeInterval(600) }
            }
        }
        asking.subtract(want)
        let rest = Array(want.dropFirst(3))
        if !rest.isEmpty { await load(rest) }
    }
}
