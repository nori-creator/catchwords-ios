import CoreML
import Foundation

// 子音・母音の AI の耳（2026-12-06、オーナー「母音や発音判定…足りないことを今すぐ実装を始めて」）。中国語で事前学習した音声の
// AI（TencentGameMate/chinese-hubert-base、MIT）の 10 層目を、音節の 3 つの部分（始め・中・終わり）で平均し、小さな判定
// （ロジスティック回帰）が「どの子音（声母）・どの母音（韻母）に聞こえるか」を出す。中国本土の読み上げ（AISHELL-3、Apache 2.0）の
// 聞いたことのない話者で、子音 98.6 %・母音 97.6 % を当て、学習者のよくある取り違え（zh↔z・-n↔-ng・ü↔u など）を平均 99 % 見つける
// （ネイティブの正しい音の 5 % だけを間違いと言う線。tools/pronunciation-lab/phone_ai.py・results/phone_ai.json）。
// 本土の声だけで学んだ判定は、台湾生まれの話者（Common Voice 台灣華語、CC0、333 人）の正しい音節の 11〜13 % を間違いと言った
// （zh/ch/sh 18 %・-eng/-ing 22 %・o 21 %）。2026-12-06 から台湾の話者も混ぜて学び、音ごとの線は聞いていない台湾の話者で決める:
// 台湾の人の正しい音節を間違いと言うのは 5 %、取り違えの見つけ方は子音 97 %・母音 94 %（下がったのは台湾でふつう分けない
// zh/z・ch/c・sh/s・-n/-ng だけ。復習の合格ラインもこの組は合格にしている。tools/pronunciation-lab/cv_phones.py・phone_heads.py --taiwan）。
// ただし別の単語の同じ音と比べた数 — 同じ単語の音を変えた試験（発音ラボの「音を変える」）とオーナーの実機での確認が済むまで、
// 学習者の画面には出さない。AI の本体（約 81 MB、`build_hubert_coreml.py`）はリポジトリに入れず、テスト版だけ
// CI が公開の元から作って入れる（オーナー 2026-12-06「テスト版に入れていい」、`.github/actions/hubert-ear`、ios-release の
// 「発音の AI の耳を入れる」）。入っていないビルドでは `HubertEar.shared` は nil（判定の数値 `PhoneEar.json` だけ同梱）。
// 元の AI は WenetSpeech（非商用の条件）で事前学習されている — 公開の版に入れる前にオーナーと決める。声は端末の外に出さない。

/// Chinese HuBERT, cut after layer 10, on the phone: 16 kHz samples → 50 frames a second of 768 numbers. The model is
/// `ChineseHuBERT10.mlmodelc` in the app or in Application Support/Pronunciation (nil when neither has it).
nonisolated final class HubertEar: @unchecked Sendable {
    static let modelName = "ChineseHuBERT10"
    /// Loads the 81 MB network on first use — seconds on a phone. **Never touch it on the main thread**: ask `isInstalled`
    /// there, and let `warmUp()` load it in the background (Sentry, TestFlight 2026-12-10: 「Fatal App Hang Fully
    /// Blocked」 — `SentenceEar.isAvailable` on the main thread loaded it and the watchdog stopped the app).
    static let shared: HubertEar? = HubertEar(url: HubertEar.modelURL())

    /// The model is on this phone: a file check, never a load — safe on the main thread.
    static let isInstalled: Bool = modelURL() != nil

    /// Loads the AI ear's whole chain (this network, the sentence aligner, the sound heads, the sentence tone judge) on a
    /// background queue, once, so the first spoken answer does not wait for it. Safe to call from anywhere, any number
    /// of times; does nothing in builds without the model.
    static func warmUp() { _ = warming }

    private static let warming: Void = {
        guard isInstalled else { return }
        DispatchQueue.global(qos: .utility).async {
            _ = HubertEar.shared
            _ = SentenceAligner.shared
            _ = PhoneEar.shared
            _ = SentenceEar.tones
        }
    }()

    /// The network takes 0.4–8 s of audio (`build_hubert_coreml.py`).
    static let minSamples = 6_400
    static let maxSamples = 128_000

    /// Where a downloaded model is kept (Application Support, not backed up).
    static var installedURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Pronunciation", isDirectory: true)
            .appendingPathComponent("\(modelName).mlmodelc", isDirectory: true)
    }

    static func modelURL() -> URL? {
        if let url = Bundle.main.url(forResource: modelName, withExtension: "mlmodelc") { return url }
        if let url = installedURL, FileManager.default.fileExists(atPath: url.path) { return url }
        return nil
    }

    private let model: MLModel
    private let lock = NSLock()

    init?(url: URL?) {
        guard let url else { return nil }
        let config = MLModelConfiguration()
        config.computeUnits = .all
        guard let model = try? MLModel(contentsOf: url, configuration: config) else { return nil }
        self.model = model
    }

    /// The frames of a recording (frame i is centred at 0.02·i + 0.0125 s); nil when the network fails. Audio longer
    /// than 8 s is cut; shorter than 0.4 s is padded with silence.
    func frames(_ samples: [Float]) -> [[Float]]? {
        var x = Array(samples.prefix(Self.maxSamples))
        if x.count < Self.minSamples { x += [Float](repeating: 0, count: Self.minSamples - x.count) }
        lock.lock()
        defer { lock.unlock() }
        let input = MLMultiArray(MLShapedArray<Float>(scalars: x, shape: [1, x.count]))
        guard let provider = try? MLDictionaryFeatureProvider(dictionary: ["wave": MLFeatureValue(multiArray: input)]),
              let out = try? model.prediction(from: provider).featureValue(for: "frames")?.multiArrayValue,
              out.shape.count == 3 else { return nil }
        let count = out.shape[1].intValue, dims = out.shape[2].intValue
        let scalars = MLShapedArray<Float>(converting: out).scalars
        guard scalars.count == count * dims else { return nil }
        let rows = (0..<count).map { t in Array(scalars[(t * dims)..<((t + 1) * dims)]) }
        return rows
    }
}

/// Which consonant (声母) and which vowel part (韻母) a syllable sounds like, from HuBERT frames: two logistic heads
/// (`PhoneEar.json`, written by `tools/pronunciation-lab/phone_heads.py`; `PhoneEarTests` checks this file against it).
nonisolated final class PhoneEar: @unchecked Sendable {
    static let shared = PhoneEar(bundle: .main)

    /// Shown to learners (the feedback's 直す所, the hexagon's 子音 and 母音) wherever the AI's model is on the phone —
    /// today the test builds (owner 2026-12-09: 「母音や変調を実装して」, over the 12-06 wait for the lab's 「音を変える」
    /// table). What it stands on: Taiwanese natives' right sounds named as another 4.2 % of the time
    /// (`ear_false_alarms.py`), and on real learners marked by three teachers (OMPAL, French speakers) 64.0 % of the
    /// consonants and 57.9 % of the vowels the teachers marked wrong named, 3.2 % of those they marked right
    /// (`ompal_eval.py`). Japanese speakers are still to be checked with the lab's recordings. A build without the
    /// model keeps 母音 at 準備中 and 子音 on the breath's length.
    static let forLearners: Bool = HubertEar.isInstalled

    nonisolated enum Part: String, Sendable, Equatable { case initial, final }

    nonisolated struct Head: Sendable {
        var thirds: Int
        var classes: [String]
        var mean: [Float]
        var scale: [Float]
        /// classes × inputs, row by row.
        var weights: [Float]
        var bias: [Float]
        /// Per class: log P(that sound) under which 5 % of natives' right syllables fall (nil: too few natives).
        var lines: [Double?]
        var inputs: Int { mean.count }
    }

    nonisolated struct Verdict: Sendable, Equatable {
        var part: Part
        /// The sound the word wants, as the heads name it (`parts(_:)`).
        var wanted: String
        /// log P(the wanted sound).
        var logP: Double
        var line: Double?
        /// The sound it sounds most like, and how sure.
        var heard: String
        var heardP: Double
        /// Under the natives' line: the wrong sound (nil: no line for this sound — not judged).
        var wrong: Bool? { line.map { logP < $0 } }
        /// A mistake worth naming (「〜に聞こえます」 and the low step of the score): under the line and heard as another
        /// sound — one learners say for it (`PhoneEar.mixUp`), or any other the ear is very sure of (at least e⁵ ≈ 150
        /// times as likely as the wanted one) — but not the sound Taiwan does not keep apart from it. Under the line and
        /// heard as itself, or as an unlisted sound the ear is not sure of, is close, not named.
        ///
        /// Taiwanese natives' 2-syllable words (Common Voice 台灣華語, speakers held out): any sound named 9.0 → 4.2 %,
        /// any low step 13.7 → 4.2 %; learners' usual mix-ups (another syllable's sound) still named 97.6 % (consonant)
        /// and 97.4 % (vowel) against 98.6 / 98.7 %, other close sounds 93.4 / 91.9 % against 99.2 / 99.0 %
        /// (`tools/pronunciation-lab/ear_false_alarms.py`).
        var named: Bool {
            guard wrong == true, heard != wanted, !PhoneEar.taiwanSame(wanted, heard) else { return false }
            return PhoneEar.mixUp(wanted, heard) || log(max(heardP, 1e-12)) - logP >= PhoneEar.sureMargin
        }
    }

    let heads: [Part: Head]
    /// Which tone (1–4, 5 = neutral) a syllable sounds like: a head on the same frames, learned on Taiwanese natives'
    /// words cut out and heard alone, as a learner says a review word (`tools/pronunciation-lab/tone_ear_words.py`).
    /// It helps the pitch judge at the review's pass line (`ToneJudge.withEar`); nil when `PhoneEar.json` has none.
    let toneHead: Head?
    let frameSeconds: Double
    let frameOffset: Double

    init(heads: [Part: Head], toneHead: Head? = nil, frameSeconds: Double = 0.02, frameOffset: Double = 0.0125) {
        self.heads = heads
        self.toneHead = toneHead
        self.frameSeconds = frameSeconds
        self.frameOffset = frameOffset
    }

    convenience init?(bundle: Bundle) {
        guard let url = bundle.url(forResource: "PhoneEar", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        self.init(json: data)
    }

    /// `PhoneEar.json` as `phone_heads.py` writes it (big arrays as base64 float32).
    private nonisolated struct FileFormat: Decodable {
        nonisolated struct H: Decodable {
            var thirds: Int
            var classes: [String]
            var mean: String
            var scale: String
            var weights: String
            var bias: [Float]
            var lines: [Double?]
        }

        var frameSeconds: Double
        var frameOffset: Double
        var heads: [String: H]
    }

    convenience init?(json data: Data) {
        guard let file = try? JSONDecoder().decode(FileFormat.self, from: data) else { return nil }
        var heads: [Part: Head] = [:]
        var tone: Head?
        for (name, h) in file.heads {
            guard let mean = PhoneEar.floats(h.mean), let scale = PhoneEar.floats(h.scale),
                  let weights = PhoneEar.floats(h.weights), mean.count == scale.count,
                  weights.count == mean.count * h.classes.count, h.bias.count == h.classes.count,
                  h.lines.count == h.classes.count else { return nil }
            let head = Head(thirds: h.thirds, classes: h.classes, mean: mean, scale: scale, weights: weights,
                            bias: h.bias, lines: h.lines)
            if name == Self.toneHeadName {
                tone = head
            } else if let part = Part(rawValue: name) {
                heads[part] = head
            } else {
                return nil
            }
        }
        guard heads[.initial] != nil, heads[.final] != nil else { return nil }
        self.init(heads: heads, toneHead: tone, frameSeconds: file.frameSeconds, frameOffset: file.frameOffset)
    }

    /// float32, little-endian, base64.
    static func floats(_ b64: String) -> [Float]? {
        guard let data = Data(base64Encoded: b64), data.count % 4 == 0 else { return nil }
        return data.withUnsafeBytes { raw in
            (0..<(data.count / 4)).map { Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self))) }
        }
    }

    // MARK: - Sounds

    private static let initialList = ["zh", "ch", "sh", "b", "p", "m", "f", "d", "t", "n", "l", "g", "k", "h", "j", "q",
                                      "x", "r", "z", "c", "s"]
    private static let glides: [String: String] = [
        "yi": "i", "ya": "ia", "ye": "ie", "yao": "iao", "you": "iou", "yan": "ian", "yin": "in", "yang": "iang",
        "ying": "ing", "yong": "iong", "yu": "v", "yue": "ve", "yuan": "van", "yun": "vn", "wu": "u", "wa": "ua",
        "wo": "uo", "wai": "uai", "wei": "uei", "wan": "uan", "wen": "uen", "wang": "uang", "weng": "ueng",
    ]

    /// A pinyin syllable (toneless or numbered; ü or v) → (initial, final) as the heads name them (`phone_ai.split`):
    /// ∅ for no initial, ü written v, y/w folded into the final, iu/ui/un written in full (iou, uei, uen), and the two
    /// buzzed i apart: zhi → -i(zh), si → -i(z).
    static func parts(_ syllable: String) -> (initial: String, final: String) {
        var s = syllable.lowercased().replacingOccurrences(of: "ü", with: "v")
        while let c = s.last, c.isNumber { s.removeLast() }
        if s == "er" || s == "r" { return ("∅", "er") }
        if let first = s.first, first == "y" || first == "w" {
            if let g = glides[s] { return ("∅", g) }
            return ("∅", first == "y" ? String(s.dropFirst()) : "u" + s.dropFirst())
        }
        let ini = initialList.first { s.hasPrefix($0) } ?? ""
        var fin = String(s.dropFirst(ini.count))
        let palatal = ini == "j" || ini == "q" || ini == "x"
        if palatal, fin.hasPrefix("u") { fin = "v" + fin.dropFirst() }
        switch fin {
        case "iu": fin = "iou"
        case "ui": fin = "uei"
        case "un": fin = palatal ? "vn" : "uen"
        default: break
        }
        if fin == "i", ["zh", "ch", "sh", "r"].contains(ini) { fin = "-i(zh)" }
        else if fin == "i", ["z", "c", "s"].contains(ini) { fin = "-i(z)" }
        return (ini.isEmpty ? "∅" : ini, fin)
    }

    /// A head's sound name as a learner reads pinyin: v → ü, iou → iu, uei → ui, uen → un, -i(zh) → i.
    static func display(_ sound: String) -> String {
        switch sound {
        case "iou": return "iu"
        case "uei": return "ui"
        case "uen": return "un"
        case "-i(zh)", "-i(z)": return "i"
        case "∅": return "—"
        default: return sound.replacingOccurrences(of: "v", with: "ü")
        }
    }

    /// Pinyin with tone marks → toneless, ü kept: 「lǜ」 → 「lü」, 「zhī」 → 「zhi」.
    static func toneless(_ pinyin: String) -> String {
        let marks: Set<Unicode.Scalar> = ["\u{0304}", "\u{0301}", "\u{030C}", "\u{0300}"]
        let kept = pinyin.decomposedStringWithCanonicalMapping.unicodeScalars.filter { !marks.contains($0) }
        return String(String.UnicodeScalarView(kept)).precomposedStringWithCanonicalMapping.lowercased()
    }

    /// A verdict as a part of the score (the same steps as the breath's): the wanted sound heard 100, close 70 (kept
    /// but closer to another, or under the natives' line without a mistake worth naming — `Verdict.named`), a named
    /// mistake 35; nil when not judged.
    static func score(_ v: Verdict) -> Int? {
        guard let wrong = v.wrong else { return nil }
        if wrong { return v.named ? 35 : 70 }
        return v.heard == v.wanted ? 100 : 70
    }

    /// How much likelier than the wanted sound another must be to be named when learners do not usually say it for
    /// that sound: log P(heard) − log P(wanted) ≥ 5 (lab: natives' words named 4.2 % at 5, 5.8 % at 3, 3.2 % at 7).
    nonisolated static let sureMargin = 5.0

    /// Whether learners say `heard` for `wanted` (or the sound Taiwan does not keep apart from one they say: a 「vn」 said
    /// as 「in」 may be heard as 「ing」).
    nonisolated static func mixUp(_ wanted: String, _ heard: String) -> Bool {
        mixUps[wanted]?.contains { taiwanSame($0, heard) } ?? false
    }

    /// The sounds learners say instead (wanted → said): the mix-ups the lab tests (`phone_ai.INITIAL_PAIRS` /
    /// `FINAL_PAIRS`: retroflex and flat, aspiration, r/l, f/h, n/l, ü/u/i, e/o/uo, -n/-ng…) and the vowels Japanese
    /// speakers bring: 知・四 with their own シ・ス — the apical vowels pulled toward i or u, or to e / er (関西外国語大学
    /// の舌尖母音の研究、検索の要約まで), e like エ (→ ei), ou and uo like オ (→ o).
    nonisolated static let mixUps: [String: Set<String>] = {
        let initials = [("zh", "z"), ("z", "zh"), ("ch", "c"), ("c", "ch"), ("sh", "s"), ("s", "sh"),
                        ("zh", "j"), ("j", "zh"), ("ch", "q"), ("q", "ch"), ("sh", "x"), ("x", "sh"),
                        ("r", "l"), ("l", "r"), ("f", "h"), ("h", "f"), ("n", "l"), ("l", "n"),
                        ("p", "b"), ("b", "p"), ("t", "d"), ("d", "t"), ("k", "g"), ("g", "k"),
                        ("q", "j"), ("j", "q"), ("ch", "zh"), ("zh", "ch"), ("c", "z"), ("z", "c")]
        let finals = [("v", "u"), ("u", "v"), ("v", "i"), ("i", "v"), ("e", "o"), ("o", "e"), ("e", "uo"), ("uo", "e"),
                      ("en", "eng"), ("eng", "en"), ("in", "ing"), ("ing", "in"), ("an", "ang"), ("ang", "an"),
                      ("ian", "iang"), ("iang", "ian"), ("uan", "uang"), ("uang", "uan"), ("ou", "uo"), ("uo", "ou"),
                      ("-i(zh)", "-i(z)"), ("-i(z)", "-i(zh)"), ("ve", "ie"), ("van", "ian"), ("vn", "in"),
                      ("-i(zh)", "i"), ("-i(z)", "u"), ("-i(zh)", "e"), ("-i(zh)", "er"), ("e", "ei"), ("ou", "o"),
                      ("uo", "o")]
        return Dictionary((initials + finals).map { ($0.0, Set([$0.1])) }, uniquingKeysWith: { $0.union($1) })
    }()

    /// Two sounds many people in Taiwan do not keep apart: zh/z, ch/c, sh/s (and the buzzed i after them), -eng/-en,
    /// -ing/-in. The review gate passes them (`SpeakGate.taiwanSame`, owner 2026-12-06), so the ear does not call one
    /// heard as the other wrong — it counts as close (70) and is not named as a thing to fix.
    nonisolated static func taiwanSame(_ a: String, _ b: String) -> Bool {
        guard a != b else { return true }
        return taiwanPairs.contains([a, b].sorted().joined(separator: "|"))
    }

    private static let taiwanPairs: Set<String> = Set([("zh", "z"), ("ch", "c"), ("sh", "s"), ("-i(zh)", "-i(z)"),
                                                        ("eng", "en"), ("ing", "in")].map { [$0.0, $0.1].sorted().joined(separator: "|") })

    /// Per syllable, the consonant (the AI ear's where it judged one, else the breath's score) and the vowel part (the
    /// AI ear's). Without the AI ear the consonants are the breath's and the vowels empty.
    ///
    /// The ear, not the lower of the two: on real learners it told aspirated from unaspirated (d/t, j/q…) far better
    /// than the breath's length did (OMPAL, teachers' marks: AUC 0.92 against 0.73), and the two together were no
    /// better (`tools/pronunciation-lab/ompal_aspiration.py`). The breath's milliseconds stay the picture of how.
    static func syllableScores(_ phones: [[Verdict]?], breaths: [Int?]) -> (consonants: [Int?], vowels: [Int?]) {
        guard !phones.isEmpty else { return (breaths, []) }
        let count = max(phones.count, breaths.count)
        var consonants: [Int?] = [], vowels: [Int?] = []
        for k in 0..<count {
            let verdicts = phones.indices.contains(k) ? (phones[k] ?? []) : []
            let breath = breaths.indices.contains(k) ? breaths[k] : nil
            let sound = verdicts.first { $0.part == .initial }.flatMap { PhoneEar.score($0) }
            consonants.append(sound ?? breath)
            vowels.append(verdicts.first { $0.part == .final }.flatMap { PhoneEar.score($0) })
        }
        return (consonants, vowels)
    }

    // MARK: - Frames → a syllable's input

    /// The mean of the frames centred in `from..<to`, in 3 equal parts (start, middle, end — `tone_ai.thirds`); nil
    /// with fewer than 2 frames.
    func thirds(_ frames: [[Float]], from: Double, to: Double) -> [Float]? {
        let sel = frames.indices.filter {
            let c = frameSeconds * Double($0) + frameOffset
            return c >= from && c < to
        }
        guard sel.count >= 2, let dims = frames.first?.count else { return nil }
        let n = sel.count
        let groups: [ArraySlice<Int>]
        if n >= 3 {
            // numpy.array_split: the first n % 3 parts get one more.
            var out: [ArraySlice<Int>] = []
            var at = 0
            for k in 0..<3 {
                let len = n / 3 + (k < n % 3 ? 1 : 0)
                out.append(sel[at..<(at + len)])
                at += len
            }
            groups = out
        } else {
            groups = Array(repeating: sel[...], count: 3)
        }
        var out: [Float] = []
        out.reserveCapacity(3 * dims)
        for g in groups {
            var sum = [Double](repeating: 0, count: dims)
            for i in g { for k in 0..<dims { sum[k] += Double(frames[i][k]) } }
            out += sum.map { Float($0 / Double(g.count)) }
        }
        return out
    }

    /// Where each syllable of a take is looked for: from where the voice before it ended (the first: a little before
    /// its voice, for the consonant) to where its own voice ends — the consonant belongs to the syllable it starts.
    static func spans(_ take: ProsodyTake, lead: Double = 0.12) -> [(from: Double, to: Double)] {
        take.syllables.indices.map { k in
            let s = take.syllables[k]
            let from = k == 0 ? max(0, s.start - lead) : take.syllables[k - 1].end
            return (from, s.end)
        }
    }

    /// Where each syllable's tone is listened for: its own voice, with a little before (0.12 s for the first, where the
    /// consonant is; 0.06 s for the others) and 0.08 s after. Of four cuts on the app's own syllable times, the tone head
    /// learned on this one did best on learners (OMPAL; `tools/pronunciation-lab/tone_ear_words.py`, span C).
    static func toneSpans(_ take: ProsodyTake) -> [(from: Double, to: Double)] {
        take.syllables.indices.map { k in
            let s = take.syllables[k]
            return (max(0, s.start - (k == 0 ? 0.12 : 0.06)), s.end + 0.08)
        }
    }

    // MARK: - The heads

    /// The tone head's name in `PhoneEar.json`.
    static let toneHeadName = "tone"

    /// log P(each sound) for a syllable's input (the first `thirds` thirds of it).
    func logProbabilities(_ part: Part, input: [Float]) -> [Double]? {
        heads[part].flatMap { Self.logProbabilities($0, input: input) }
    }

    /// log P(each class) of one head.
    static func logProbabilities(_ h: Head, input: [Float]) -> [Double]? {
        guard input.count >= h.inputs else { return nil }
        let n = h.inputs
        var z = [Double](repeating: 0, count: n)
        for k in 0..<n { z[k] = (Double(input[k]) - Double(h.mean[k])) / (h.scale[k] == 0 ? 1 : Double(h.scale[k])) }
        var logits = [Double](repeating: 0, count: h.classes.count)
        for c in h.classes.indices {
            var sum = Double(h.bias[c])
            let row = c * n
            for k in 0..<n { sum += Double(h.weights[row + k]) * z[k] }
            logits[c] = sum
        }
        let top = logits.max() ?? 0
        let logSum = log(logits.reduce(0) { $0 + exp($1 - top) }) + top
        return logits.map { $0 - logSum }
    }

    /// The consonant and the vowel part of one syllable against the ones its pinyin wants. A sound the heads do not
    /// know (too rare in the data) is left out.
    func judge(input: [Float], syllable: String) -> [Verdict] {
        let wanted = Self.parts(syllable)
        var out: [Verdict] = []
        for (part, sound) in [(Part.initial, wanted.initial), (Part.final, wanted.final)] {
            guard let h = heads[part], let k = h.classes.firstIndex(of: sound),
                  let lp = logProbabilities(part, input: input) else { continue }
            let best = lp.indices.max { lp[$0] < lp[$1] } ?? k
            out.append(Verdict(part: part, wanted: sound, logP: lp[k], line: h.lines[k], heard: h.classes[best],
                               heardP: exp(lp[best])))
        }
        return out
    }

    /// The chance of each tone (1–4, 5 = neutral) for a syllable's input; nil without the tone head.
    func toneChances(input: [Float]) -> [Int: Double]? {
        guard let h = toneHead, let lp = Self.logProbabilities(h, input: input) else { return nil }
        var out: [Int: Double] = [:]
        for (name, v) in zip(h.classes, lp) {
            if let tone = Int(name) { out[tone] = exp(v) }
        }
        return out
    }

    /// Every syllable of a recording: the AI ear's chance of each tone (nil for a syllable too short), each cut around
    /// its own voice (`toneSpans`). nil when the AI's model or the tone head is not on this phone.
    func tones(samples: [Float], take: ProsodyTake, ear: HubertEar? = HubertEar.shared) -> [[Int: Double]?]? {
        guard toneHead != nil, let ear, !take.syllables.isEmpty, let frames = ear.frames(samples) else { return nil }
        return tones(frames: frames, take: take)
    }

    /// The same from frames already made (the review starts the AI ear while the recognition listens).
    func tones(frames: [[Float]], take: ProsodyTake) -> [[Int: Double]?]? {
        guard toneHead != nil, !take.syllables.isEmpty else { return nil }
        return Self.toneSpans(take).map { span in
            thirds(frames, from: span.from, to: span.to).flatMap { toneChances(input: $0) }
        }
    }

    /// Every syllable of a recording: its consonant and vowel verdicts, nil for a syllable too short to judge. nil when
    /// the AI's model is not on this phone or the counts differ.
    func judge(samples: [Float], take: ProsodyTake, syllables: [String], ear: HubertEar? = HubertEar.shared) -> [[Verdict]?]? {
        guard let ear, syllables.count == take.syllables.count, let frames = ear.frames(samples) else { return nil }
        return judge(frames: frames, take: take, syllables: syllables)
    }

    /// The same from frames already made (one pass of the AI's model serves the tones and the sounds).
    func judge(frames: [[Float]], take: ProsodyTake, syllables: [String]) -> [[Verdict]?]? {
        guard syllables.count == take.syllables.count else { return nil }
        return zip(Self.spans(take), syllables).map { span, syllable in
            thirds(frames, from: span.from, to: span.to).map { judge(input: $0, syllable: syllable) }
        }
    }
}
