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

    struct Picture: Codable, Equatable {
        let headword: String
        let kind: String
        let captions: [String]
        let url: String
        /// Where it is stored (`shared/word-pictures/…`, new for each picture): the key it is kept under on the phone.
        let path: String?
        /// A 4コマ's captions in the reader's language (server `getWordPictures` / `getWordStoryGlosses`).
        var glosses: [String]? = nil
        /// Side by side in one wide picture (a 4コマ is square: one picture to the page, cut into panels by
        /// `ComicPanels` where it is read as a story).
        var panels: Int { kind == "panels" ? max(2, captions.count) : 1 }
        /// A 4コマ (2026-12-07): a 2×2 comic of a short story the word is needed in.
        var isComic: Bool { kind == "comic" }
    }

    struct Job: Equatable {
        let headword: String
        let pinyin: String
        let meaning: String
        let sentence: String?
        var force = false
        /// 「4コマで作り直す」 (the developer: the server makes a 4コマ whatever the plan would choose).
        var comic = false
    }

    /// Pro the server grants, or the developer (while in-app purchase is not offered: `PlanStore.serverGrantsPro`).
    /// Turned on, the pictures kept on this phone show at once and the words asked for while it was off are read.
    var enabled = false {
        didSet {
            guard enabled, !oldValue else { return }
            restore()
            let waiting = Array(askedWhileOff)
            askedWhileOff = []
            if !waiting.isEmpty { Task { await load(waiting) } }
        }
    }
    private(set) var byWord: [String: Picture] = [:] {
        didSet { if byWord != oldValue { keepSoon() } }
    }
    /// Words asked for before the account's Pro (or developer) answer came: read once it does (owner 2026-12-06:
    /// 「過去にそれぞれの単語の画像を作ったはずなのに、アプリを開くと消えたりする」 — a wordbook opened right after launch
    /// asked while the answer was still on its way, and its pictures never came).
    private var askedWhileOff: Set<String> = []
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

    /// The server has shown this account pictures (now, or before on this phone — `Kept`): Pro or the developer,
    /// whatever the phone's own check says. The server decides who sees them (`getWordPictures` answers nothing to
    /// others), so its answer is what counts (owner 2026-12-06, 1.0.8 (1131): 「過去に取ったはずの単語帳の画像が全部消えて、
    /// 文字だけになってる」 — the developer check at launch had failed, and with it every picture went).
    private(set) var granted = false
    /// Pictures are shown (and made): the phone's own check, or the server's answer.
    var shows: Bool { enabled || granted }

    func picture(_ headword: String) -> Picture? { shows ? byWord[headword] : nil }

    /// Reads the pictures these words already have (nothing for those without Pro). Words whose read failed (the
    /// network, a launch before the session was ready) are asked again next time — never left without their picture.
    func load(_ headwords: [String]) async {
        guard !frozen else { return }
        // Asked of the server whatever the phone's check says (it answers nothing to those without Pro). Before the
        // account is known, the words wait for it.
        guard SupabaseClient.shared.userId != nil else {
            askedWhileOff.formUnion(headwords)
            return
        }
        if !restored { restore() }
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
                                                      as: [Picture].self, timeout: 30) else {
                asked.subtract(part)
                continue
            }
            // A word the server has no picture for keeps the one kept on this phone (made on it): never taken away —
            // unless the server answers nothing at all for words it gave pictures before (Pro has ended).
            if !got.isEmpty {
                granted = true
            } else if !enabled, part.contains(where: { byWord[$0] != nil }) {
                granted = false
            }
            for p in got { byWord[p.headword] = p }
        }
    }

    /// A 4コマ's captions in the reader's language, asked for when the picture came without them (it was made by
    /// someone reading another language: the server translates once and keeps it for everyone reading this one).
    func loadGlosses(_ headword: String) async {
        // Read in 繁體中文, the captions need no translation.
        guard !frozen, L10n.lang != "zh-TW", let p = byWord[headword], p.isComic, (p.glosses ?? []).isEmpty else { return }
        struct Out: Decodable { let glosses: [String] }
        guard let got = try? await NativeAPI.call("getWordStoryGlosses", ["headword": headword, "targetLanguage": NativeAPI.targetLanguage],
                                                  as: Out.self, timeout: 40),
              got.glosses.count == p.captions.count, var now = byWord[headword], now.path == p.path else { return }
        now.glosses = got.glosses
        byWord[headword] = now
    }

    /// The account is in: the pictures kept for it show, and the words asked for before it was known are read.
    func accountReady() async {
        guard !frozen, SupabaseClient.shared.userId != nil else { return }
        if !restored { restore() }
        let waiting = Array(askedWhileOff)
        askedWhileOff = []
        if !waiting.isEmpty { await load(waiting) }
    }

    // MARK: Kept on this phone

    /// The pictures known for the account signed in (`Application Support/word-pictures.json`): they show the moment
    /// the app opens, before (and without) the network — each picture's file is kept under its path (`ImageCache`).
    private struct Kept: Codable {
        let user: String
        let pictures: [Picture]
    }

    nonisolated private static var keptFile: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("word-pictures.json")
    }

    private var restored = false
    private var keepPending = false

    /// The pictures kept for this account, under any read since (a newer link for the same word wins).
    private func restore() {
        guard !restored, !frozen, let uid = SupabaseClient.shared.userId else { return }
        restored = true
        guard let data = try? Data(contentsOf: Self.keptFile),
              let kept = try? JSONDecoder().decode(Kept.self, from: data), kept.user == uid else { return }
        var merged = Dictionary(kept.pictures.map { ($0.headword, $0) }, uniquingKeysWith: { _, b in b })
        for (k, v) in byWord { merged[k] = v }
        byWord = merged
        // The server gave this account these pictures: they show at once, before any check answers.
        if !kept.pictures.isEmpty { granted = true }
    }

    /// Written a moment after the last change (a book's pictures arrive together).
    private func keepSoon() {
        guard !frozen, !keepPending, let uid = SupabaseClient.shared.userId else { return }
        keepPending = true
        Task {
            try? await Task.sleep(for: .seconds(1))
            keepPending = false
            guard SupabaseClient.shared.userId == uid else { return }
            guard let data = try? JSONEncoder().encode(Kept(user: uid, pictures: Array(byWord.values))) else { return }
            let url = Self.keptFile
            Task.detached(priority: .utility) {
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            }
        }
    }

    /// B: pictures for words just added, one after another (words that have one are skipped by the server at no cost).
    func makeAll(_ jobs: [Job]) {
        guard shows else { return }
        for j in jobs where byWord[j.headword] == nil && !queue.contains(where: { $0.headword == j.headword }) {
            queue.append(j)
        }
        start()
    }

    /// A: make (or remake) one word's picture now, ahead of the others.
    func make(_ job: Job) {
        guard shows else { return }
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
            if job.comic { body["prefer"] = "comic" }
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
        frozen = true
        enabled = true
        for (path, image) in images { ImageCache.shared.set(image, for: path) }
        for p in list { byWord[p.headword] = p }
        self.making = making
    }
    #endif

    /// The account changed: nothing of the last one stays (its list of pictures on this phone neither).
    func reset() {
        enabled = false
        granted = false
        restored = false
        byWord = [:]
        making = []
        queue = []
        asked = []
        askedWhileOff = []
        askedAt = .distantPast
        limitDay = nil
        frozen = false
        ComicStory.shared.reset()
        try? FileManager.default.removeItem(at: Self.keptFile)
    }
}
