import Foundation
import UIKit

/// 単語の絵 (Pro; owner 2026-11-29: 「すべての単語に画像をつけたい…すべての品詞に画像をつける」「BとAで」「みせない」).
///
/// A picture is made once per word and shared by everyone (`word_pictures`, server `word-pictures.functions.ts`): no
/// text in it — the app draws the characters, reading and meaning. One picture for a thing, an action or a scene; a row
/// of two or three panels in one wide picture for words told apart by a difference (slowly / normally / very fast,
/// on / under the table). Shown only to Pro (the server returns nothing to others) — and while in-app purchase is not
/// offered yet, only to the developer's account, so the owner can try it (`enabled`).
///
/// B: the words just put into a wordbook get theirs one after another (`makeAll`). A: a word's 「絵を作る／作り直す」.
@Observable
final class WordPictures {
    static let shared = WordPictures()

    struct Picture: Decodable, Equatable {
        let headword: String
        let kind: String
        let captions: [String]
        let url: String
        /// Where it is stored (`shared/word-pictures/…`, new for each picture): the key it is kept under on the phone.
        let path: String?
        var panels: Int { kind == "panels" ? max(2, captions.count) : 1 }
    }

    struct Job: Equatable {
        let headword: String
        let pinyin: String
        let meaning: String
        let sentence: String?
        var force = false
    }

    /// Pro the server grants, or the developer (while in-app purchase is not offered: `PlanStore.serverGrantsPro`).
    var enabled = false
    private(set) var byWord: [String: Picture] = [:]
    /// Words whose picture is being made now (their rows show the wait light).
    private(set) var making: Set<String> = []
    /// The day's pictures are used up (server `pro_image`, 30 a day).
    private(set) var limitDay: String?
    private var queue: [Job] = []
    /// Pictures being made at once (each takes about 20 s: a book of 50 words is ready in about 6 minutes, owner
    /// 2026-12-01 「明日テストがあるから、すべての単語…を画像付き見たい」).
    private var workers = 0
    private static let parallel = 3
    private var asked: Set<String> = []
    /// When the links were read: they last 6 hours (server `SIGN_SECONDS`), so after 5 the words are read again (a
    /// picture already drawn once stays on the phone under its path and needs no link).
    private var askedAt = Date.distantPast
    /// `-uiPreview`: the pictures on screen are the preview's own, drawn on the phone — nothing is read or made.
    private var frozen = false

    func picture(_ headword: String) -> Picture? { enabled ? byWord[headword] : nil }

    /// Reads the pictures these words already have (nothing for those without Pro).
    func load(_ headwords: [String]) async {
        guard enabled, !frozen else { return }
        if Date().timeIntervalSince(askedAt) > 5 * 3600 {
            asked = []
            askedAt = Date()
        }
        let want = Array(Set(headwords).subtracting(asked))
        guard !want.isEmpty else { return }
        asked.formUnion(want)
        for start in stride(from: 0, to: want.count, by: 200) {
            let part = Array(want[start..<min(start + 200, want.count)])
            guard let got = try? await NativeAPI.call("getWordPictures", ["headwords": part, "targetLanguage": NativeAPI.targetLanguage],
                                                      as: [Picture].self, timeout: 30) else { continue }
            for p in got { byWord[p.headword] = p }
        }
    }

    /// B: pictures for words just added, one after another (words that have one are skipped by the server at no cost).
    func makeAll(_ jobs: [Job]) {
        guard enabled else { return }
        for j in jobs where byWord[j.headword] == nil && !queue.contains(where: { $0.headword == j.headword }) {
            queue.append(j)
        }
        start()
    }

    /// A: make (or remake) one word's picture now, ahead of the others.
    func make(_ job: Job) {
        guard enabled else { return }
        queue.removeAll { $0.headword == job.headword }
        queue.insert(job, at: 0)
        start()
    }

    var limitedToday: Bool { limitDay == SRS.taipeiDay(Date()) }

    private func start() {
        guard !frozen else { return }
        while workers < Self.parallel, !queue.isEmpty, !limitedToday {
            workers += 1
            Task { await run() }
        }
    }

    private func run() async {
        defer { workers -= 1 }
        while !queue.isEmpty, !limitedToday {
            let job = queue.removeFirst()
            making.insert(job.headword)
            var body: [String: Any] = ["headword": job.headword, "pinyin": job.pinyin, "meaning": job.meaning,
                                       "targetLanguage": NativeAPI.targetLanguage, "force": job.force]
            if let s = job.sentence, !s.isEmpty { body["sentence"] = s }
            do {
                let p = try await NativeAPI.call("makeWordPicture", body, as: Picture?.self, timeout: 120)
                if let p { byWord[p.headword] = p }
            } catch APIError.limit(_) {
                limitDay = SRS.taipeiDay(Date())
            } catch {
                // One word failing (the AI, the network) leaves the others; the word can be made again from its row.
            }
            making.remove(job.headword)
        }
    }

    #if DEBUG
    /// `-uiPreview`: these pictures (drawn on the phone, kept in memory under their paths) and these words being made.
    func preview(_ list: [Picture], images: [String: UIImage], making: Set<String> = []) {
        enabled = true
        frozen = true
        for (path, image) in images { ImageCache.shared.set(image, for: path) }
        for p in list { byWord[p.headword] = p }
        self.making = making
    }
    #endif

    /// The account changed: nothing of the last one stays.
    func reset() {
        byWord = [:]
        making = []
        queue = []
        asked = []
        askedAt = .distantPast
        limitDay = nil
        frozen = false
        enabled = false
    }
}
