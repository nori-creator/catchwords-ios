import Foundation

// 舌・唇・息を音から推定する（2026-11-29、オーナー「口の形や…口内の舌の位置、空気の通り方とかは…ユーザーが見えるように視覚化…
// ネイティブとの比較、数値…何%足りないとか…推定でもいいので」）。端末の中だけ。
//
// 母音の舌は、声の共鳴（フォルマント F1・F2・F3）から推す。F1 は舌が低い（口が開く）ほど高く、F2 は舌が前ほど高い — 音響音声学の
// 基本（Fant 1970、Kent & Read 2002）。声道の長さの違い（男女・大人と子ども）は、同じ音の中の比で消す: 舌の高さ = log2(F3/F1)、
// 前後 = log2(F3/F2)（F3 が声道の長さの物差しになる）。合成の声で男女の同じ母音の差は 0.2 以内、母音どうしの差は 0.6 以上だった
// （/home/claude/proto/formant_check.py — Bark 差 Z1−Z0 は男女で 1.3 ずれたので採らなかった）。唇の丸めは音から分けにくいので
// カメラ（ARKit）で見る。学習者も手本の声も同じ物差しなので、同じ音節同士を比べてどちらへ何 % ずれたかを出せる。
// 精度は推定: ネイティブの録音（ラボ）で、測った舌の位置の向きが合うかを数で確かめてから点に使う。

/// The first three formants of a stretch of voice, Hz.
nonisolated struct Formants: Sendable, Equatable {
    var f1: Double
    var f2: Double
    var f3: Double
}

/// Formants by linear prediction (LPC, autocorrelation and Levinson–Durbin) and the roots of its polynomial, the way
/// Praat and most phonetics tools find them. 16 kHz audio; order 14; 25 ms Hamming windows every 10 ms.
nonisolated enum FormantTracker {
    static let order = 14
    static let window = 400
    static let hop = 160

    /// The median formants over `from…to` seconds (nil when no frame gave three plausible ones).
    static func formants(_ x: [Float], from: Double, to: Double, sampleRate sr: Double = PitchTracker.sampleRate) -> Formants? {
        let a = max(0, Int(from * sr)), b = min(x.count, Int(to * sr))
        guard b - a >= window else { return nil }
        var found: [Formants] = []
        var s = a
        while s + window <= b {
            if let f = frame(Array(x[s..<(s + window)]), sampleRate: sr) { found.append(f) }
            s += hop
        }
        guard !found.isEmpty else { return nil }
        func median(_ v: [Double]) -> Double { v.sorted()[v.count / 2] }
        return Formants(f1: median(found.map(\.f1)), f2: median(found.map(\.f2)), f3: median(found.map(\.f3)))
    }

    /// One 25 ms frame.
    static func frame(_ raw: [Float], sampleRate sr: Double) -> Formants? {
        let n = raw.count
        guard n > order + 1 else { return nil }
        // Pre-emphasis (lifts the upper formants the voice source tilts down) and a Hamming window.
        var x = [Double](repeating: 0, count: n)
        var energy = 0.0
        for i in 0..<n {
            let e = Double(raw[i]) - (i > 0 ? 0.97 * Double(raw[i - 1]) : 0)
            let w = 0.54 - 0.46 * cos(2 * Double.pi * Double(i) / Double(n - 1))
            x[i] = e * w
            energy += x[i] * x[i]
        }
        guard energy > 1e-9 else { return nil }
        // Autocorrelation and Levinson–Durbin.
        var r = [Double](repeating: 0, count: order + 1)
        for k in 0...order {
            var sum = 0.0
            for i in k..<n { sum += x[i] * x[i - k] }
            r[k] = sum
        }
        r[0] *= 1.0001
        guard let a = levinson(r) else { return nil }
        // Roots of A(z) = 1 + a1 z^-1 + … : z^p + a1 z^(p-1) + … + ap.
        let roots = polynomialRoots([1] + Array(a.dropFirst()))
        var candidates: [(f: Double, bw: Double)] = []
        for z in roots where z.im > 0 {
            let mag = (z.re * z.re + z.im * z.im).squareRoot()
            let f = atan2(z.im, z.re) * sr / (2 * Double.pi)
            let bw = -log(max(mag, 1e-9)) * sr / Double.pi
            if f > 150, f < 5000 { candidates.append((f, bw)) }
        }
        candidates.sort { $0.f < $1.f }
        // F1 and F2 are sharp peaks; F3 of a back rounded vowel is weak and wide (u: 1000 Hz on synthetic speech).
        let sharp = candidates.filter { $0.bw < 600 }.map(\.f)
        guard sharp.count >= 2, sharp[0] < 1300, sharp[1] < 3200 else { return nil }
        guard let f3 = candidates.first(where: { $0.f > sharp[1] + 200 && $0.bw < 1500 })?.f else { return nil }
        return Formants(f1: sharp[0], f2: sharp[1], f3: f3)
    }

    /// Prediction coefficients a[0] = 1, a[1…p].
    static func levinson(_ r: [Double]) -> [Double]? {
        let p = r.count - 1
        var a = [Double](repeating: 0, count: p + 1)
        a[0] = 1
        var err = r[0]
        guard err > 0 else { return nil }
        for i in 1...p {
            var acc = r[i]
            for j in 1..<i { acc += a[j] * r[i - j] }
            let k = -acc / err
            var next = a
            for j in 1..<i { next[j] = a[j] + k * a[i - j] }
            next[i] = k
            a = next
            err *= 1 - k * k
            guard err > 0 else { return nil }
        }
        return a
    }

    struct Complex: Sendable { var re: Double; var im: Double }

    /// All roots of a monic polynomial (coefficients from the highest power down), by Durand–Kerner.
    static func polynomialRoots(_ c: [Double]) -> [Complex] {
        let n = c.count - 1
        guard n > 0 else { return [] }
        func mul(_ a: Complex, _ b: Complex) -> Complex { Complex(re: a.re * b.re - a.im * b.im, im: a.re * b.im + a.im * b.re) }
        func sub(_ a: Complex, _ b: Complex) -> Complex { Complex(re: a.re - b.re, im: a.im - b.im) }
        func div(_ a: Complex, _ b: Complex) -> Complex {
            let d = b.re * b.re + b.im * b.im
            guard d > 1e-300 else { return Complex(re: 0, im: 0) }
            return Complex(re: (a.re * b.re + a.im * b.im) / d, im: (a.im * b.re - a.re * b.im) / d)
        }
        func eval(_ z: Complex) -> Complex {
            var v = Complex(re: c[0], im: 0)
            for k in 1...n { v = mul(v, z); v.re += c[k] }
            return v
        }
        // Start on a circle a little inside the unit circle (the formant roots of a stable predictor lie inside it).
        var z = (0..<n).map { k -> Complex in
            let angle = 2 * Double.pi * Double(k) / Double(n) + 0.4
            return Complex(re: 0.9 * cos(angle), im: 0.9 * sin(angle))
        }
        for _ in 0..<200 {
            var moved = 0.0
            for i in 0..<n {
                var den = Complex(re: 1, im: 0)
                for j in 0..<n where j != i { den = mul(den, sub(z[i], z[j])) }
                let step = div(eval(z[i]), den)
                z[i] = sub(z[i], step)
                moved = max(moved, abs(step.re) + abs(step.im))
            }
            if moved < 1e-10 { break }
        }
        return z
    }
}

/// Where the tongue is for a vowel, on a scale that is the same for every speaker (formant ratios).
nonisolated struct VowelPlace: Sendable, Equatable {
    /// log2(F3/F1): bigger = the tongue higher, the mouth more closed (i, u, ü ≈ 3.3–3.7); smaller = lower (a ≈ 1.7).
    var closeness: Double
    /// log2(F3/F2): bigger = the tongue further back (u, o ≈ 1.8–2); smaller = further forward (i, ü ≈ 0.3).
    var backness: Double

    init(closeness: Double, backness: Double) {
        self.closeness = closeness
        self.backness = backness
    }

    init(_ f: Formants) {
        closeness = log2(f.f3 / max(f.f1, 50))
        backness = log2(f.f3 / max(f.f2, 50))
    }

    /// A neutral vowel (schwa: F1 500, F2 1500, F3 2500), the tongue at rest.
    static let neutral = VowelPlace(closeness: 2.32, backness: 0.74)

    /// For the 3D picture, 0…1: tongue height (1 = high), tongue front–back (1 = back).
    var tongueHeight: Double { min(1, max(0, (closeness - 1.5) / 2.3)) }
    var tongueBack: Double { min(1, max(0, (backness - 0.2) / 1.9)) }
}

/// The learner's vowel against the model's: how far and which way the tongue should move.
nonisolated struct VowelGap: Sendable, Equatable {
    var learner: VowelPlace
    var model: VowelPlace

    /// How far a dimension may be off before it costs — about a third of the step between neighbouring vowels.
    static let tolerance = (closeness: 0.3, backness: 0.3)

    var closeness: Double { learner.closeness - model.closeness }
    var backness: Double { learner.backness - model.backness }

    /// 0–100.
    var score: Int {
        let t = Self.tolerance
        let d = ProsodyScore.soft(closeness, t.closeness) + ProsodyScore.soft(backness, t.backness)
        return Int((100 * d / 2).rounded())
    }

    enum Fix: Equatable, Sendable { case none, raiseTongue, lowerTongue, tongueBack, tongueFront }

    /// The one change that helps most.
    var fix: Fix {
        let t = Self.tolerance
        let misses: [(Double, Fix, Fix)] = [
            (closeness / t.closeness, .lowerTongue, .raiseTongue),
            (backness / t.backness, .tongueFront, .tongueBack),
        ]
        guard let worst = misses.max(by: { abs($0.0) < abs($1.0) }), abs(worst.0) > 1 else { return .none }
        return worst.0 > 0 ? worst.1 : worst.2
    }

    /// How much of the model's movement away from the tongue at rest is still missing, per cent — "the tongue needs
    /// 30 % more height". 0 when the learner went as far or further.
    func shortfall(_ dimension: KeyPath<VowelPlace, Double>) -> Int {
        let rest = VowelPlace.neutral[keyPath: dimension]
        let want = model[keyPath: dimension] - rest
        let got = learner[keyPath: dimension] - rest
        guard abs(want) > 0.15 else { return 0 }
        let missing = (want - got) / want
        return min(100, max(0, Int((100 * missing).rounded())))
    }
}

/// The vowel parts of a try, against the model's (a native's lab recording, else the AI voice).
enum VowelScore {
    /// Each syllable whose vowel has a visible shape, measured over the middle of its voice. nil when no syllable
    /// could be measured in both.
    static func score(_ samples: [Float], take: ProsodyTake, word: WordTones) async -> Int? {
        let gaps = await self.gaps(samples, take: take, word: word)
        let scores = gaps.compactMap { $0?.score }
        guard !scores.isEmpty else { return nil }
        return Int((Double(scores.reduce(0, +)) / Double(scores.count)).rounded())
    }

    static func gaps(_ samples: [Float], take: ProsodyTake, word: WordTones) async -> [VowelGap?] {
        guard take.syllables.count == word.syllables.count, let model = await ModelVoice.load(word),
              model.take.syllables.count == word.syllables.count else { return [] }
        let parts = word.syllables.map { PinyinParts.parse($0.pinyin)?.nucleus }
        return await Task.detached(priority: .userInitiated) {
            compare(samples, take, model.samples, model.take, vowels: parts)
        }.value
    }

    nonisolated static func compare(_ mine: [Float], _ myTake: ProsodyTake, _ theirs: [Float], _ theirTake: ProsodyTake,
                                    vowels: [MouthVowel?]) -> [VowelGap?] {
        return vowels.indices.map { k -> VowelGap? in
            guard vowels[k] != nil else { return nil }
            func middle(_ s: SyllableProsody) -> (Double, Double) {
                let d = s.end - s.start
                return (s.start + 0.3 * d, s.end - 0.3 * d)
            }
            let (a, b) = middle(myTake.syllables[k]), (c, d) = middle(theirTake.syllables[k])
            guard let f = FormantTracker.formants(mine, from: a, to: b),
                  let g = FormantTracker.formants(theirs, from: c, to: d) else { return nil }
            return VowelGap(learner: VowelPlace(f), model: VowelPlace(g))
        }
    }
}

/// 子音（息）: the stops' and affricates' breath against what each initial needs (`ConsonantMeasure`).
nonisolated enum ConsonantScore {
    /// 0–100 over the word's stops and affricates (right 100, close 70, wrong 35); nil when it has none.
    static func score(_ samples: [Float], take: ProsodyTake, word: WordTones) -> Int? {
        average(perSyllable(samples, take: take, word: word))
    }

    /// Each syllable's breath score (nil for a syllable without a stop or affricate, or when the syllables don't match).
    static func perSyllable(_ samples: [Float], take: ProsodyTake, word: WordTones) -> [Int?] {
        breaths(samples, take: take, word: word).map(\.score)
    }

    /// One syllable's stop or affricate: what it should be, the breath measured, and the judgement (the feedback's
    /// 「息 18 ms・目安 50〜90 ms」).
    nonisolated struct Breath: Sendable, Equatable {
        var kind: ConsonantMeasure.Kind
        /// The initial as pinyin spells it (t, ch…).
        var initial: String
        /// Burst → voice, seconds (nil: no burst heard).
        var vot: Double?
        /// nil for a syllable without a stop or affricate.
        var judged: ConsonantMeasure.Aspiration?

        var score: Int? {
            switch judged {
            case .right: 100
            case .close: 70
            case .tooShort, .tooLong: 35
            case nil: nil
            }
        }
    }

    /// Every syllable's breath (empty when the syllables don't match).
    static func breaths(_ samples: [Float], take: ProsodyTake, word: WordTones) -> [Breath] {
        guard take.syllables.count == word.syllables.count else { return [] }
        let parts = word.syllables.map { PinyinParts.parse($0.pinyin) }
        let kinds = parts.map { $0?.kind ?? .noInitial }
        guard kinds.contains(where: { $0 == .aspirated || $0 == .unaspirated }) else {
            return kinds.indices.map { Breath(kind: kinds[$0], initial: parts[$0]?.initial ?? "", vot: nil, judged: nil) }
        }
        let onsets = ConsonantMeasure.onsets(samples, take: take)
        return kinds.indices.map { k -> Breath in
            let vot = onsets.indices.contains(k) ? onsets[k].vot : nil
            let judged = onsets.indices.contains(k) ? ConsonantMeasure.judge(kinds[k], vot: vot) : nil
            return Breath(kind: kinds[k], initial: parts[k]?.initial ?? "", vot: vot, judged: judged)
        }
    }

    static func average(_ scores: [Int?]) -> Int? {
        let v = scores.compactMap { $0 }
        guard !v.isEmpty else { return nil }
        return Int((Double(v.reduce(0, +)) / Double(v.count)).rounded())
    }
}

/// The muscles around the mouth, from the face's blend shapes (ARKit) by the Facial Action Coding System's map of
/// movements to muscles (Ekman & Friesen): which muscle pulls, how hard (0…1).
nonisolated enum FacialMuscle: String, CaseIterable, Sendable, Codable {
    /// 口輪筋 — rounds and pushes the lips forward (AU18, AU22, AU24).
    case orbicularisOris
    /// 大頬骨筋 — pulls the corners up and out (AU12).
    case zygomaticus
    /// 笑筋・広頸筋 — stretches the lips sideways (AU20).
    case risorius
    /// 上唇挙筋 — lifts the upper lip (AU10).
    case levatorLabii
    /// 下唇下制筋 — pulls the lower lip down (AU16).
    case depressorLabii
    /// 口角下制筋 — pulls the corners down (AU15).
    case depressorAnguli
    /// オトガイ筋 — pushes the chin and lower lip up (AU17).
    case mentalis
    /// 顎を下げる筋（外側翼突筋・顎二腹筋）— opens the jaw (AU26, AU27).
    case jawOpeners

    static func activations(_ b: [String: Double]) -> [FacialMuscle: Double] {
        func v(_ k: String) -> Double { min(1, max(0, b[k] ?? 0)) }
        func both(_ k: String) -> Double { (v(k + "_L") + v(k + "_R")) / 2 }
        return [
            .orbicularisOris: max(v("mouthPucker"), v("mouthFunnel"), both("mouthPress"),
                                  (v("mouthRollUpper") + v("mouthRollLower")) / 2),
            .zygomaticus: both("mouthSmile"),
            .risorius: both("mouthStretch"),
            .levatorLabii: both("mouthUpperUp"),
            .depressorLabii: both("mouthLowerDown"),
            .depressorAnguli: both("mouthFrown"),
            .mentalis: v("mouthShrugLower"),
            .jawOpeners: v("jawOpen"),
        ]
    }

    /// The muscles that shape each vowel most, and how much of their pull it takes (0…1 of the learner's own
    /// measured range — `MouthCalibration` — until natives' faces are recorded in the lab).
    static func roles(_ vowel: MouthVowel) -> [FacialMuscle: Double] {
        switch vowel {
        case .a: [.jawOpeners: 0.85, .orbicularisOris: 0.05, .risorius: 0.15]
        case .o: [.jawOpeners: 0.45, .orbicularisOris: 0.7, .risorius: 0.05]
        case .e: [.jawOpeners: 0.45, .orbicularisOris: 0.1, .risorius: 0.3]
        case .i: [.jawOpeners: 0.15, .risorius: 0.7, .zygomaticus: 0.4, .orbicularisOris: 0.0]
        case .u: [.jawOpeners: 0.15, .orbicularisOris: 0.95, .risorius: 0.0]
        case .ü: [.jawOpeners: 0.15, .orbicularisOris: 0.8, .risorius: 0.1]
        }
    }
}
