import Accelerate
import Foundation

/// Where each syllable of a spoken sentence is (owner 2026-12-09: every spoken sentence of the learning mode scored —
/// 「文章とか長い文を言った時にどうすればネイティブっぽく聞こえるか」, each syllable's tone, consonant and vowel inside it).
///
/// The phone's own cut of a sentence (the loudness and the pitch) agrees with natives' syllable times for only about
/// half of them. This reads the AI ear's frames instead (`HubertEar`, 50 a second): a small network says of each frame
/// whether it is silence, a syllable's first frame, or inside a syllable — learned on Taiwanese natives' sentences
/// (Common Voice zh-TW; `tools/pronunciation-lab/hubert_align.py`) — and the sentence's syllables are placed on those
/// readings the one best way (Viterbi), each also where the AI ear's heads hear its own consonant and vowel
/// (`Identity`), with a silence allowed between two syllables: a learner stops, repeats and fills pauses inside a
/// sentence. Against the lab's large aligner: natives' syllable starts within 40 ms 99 %, real learners' (OMPAL) 89 %.
///
/// The weights are `SentenceAligner.json` (`export_sentence_aligner.py`): numbers only. Without the AI's model
/// (`HubertEar.shared` nil — every build but the test builds made with it) there are no frames, and a sentence is
/// scored on what the recording alone gives (understood, speed, pauses).
nonisolated final class SentenceAligner: @unchecked Sendable {
    static let shared = SentenceAligner(bundle: .main)

    nonisolated struct Weights: Decodable, Sendable {
        var inputs: Int
        var dims: Int
        var hidden: [Int]
        var classes: Int
        /// Little-endian float32, base64. `project` is inputs × dims, each layer inputs × outputs, row after row.
        var mean: String
        var project: String
        var w1: String
        var b1: String
        var w2: String
        var b2: String
        var w3: String
        var b3: String
        /// log of each class's share in the training, divided out of the network's chances.
        var prior: [Double]
        var minFrames: Int
        var maxFrames: Int
        var frameSeconds: Double
        var frameOffset: Double
        /// Added to a syllable's start (and to the last one's end): the frame convention measured in the lab.
        var startShift: Double
        var endShift: Double
    }

    let inputs: Int
    let dims: Int
    let minFrames: Int
    let maxFrames: Int
    let frameSeconds: Double
    let frameOffset: Double
    let startShift: Double
    let endShift: Double
    private let mean: [Float]
    private let project: [Float]
    private let layers: [(weights: [Float], bias: [Float], inputs: Int, outputs: Int)]
    private let prior: [Double]

    init?(weights w: Weights) {
        guard w.hidden.count == 2, w.classes == 3, w.prior.count == 3,
              let mean = Self.floats(w.mean), mean.count == w.inputs,
              let project = Self.floats(w.project), project.count == w.inputs * w.dims,
              let w1 = Self.floats(w.w1), let b1 = Self.floats(w.b1),
              let w2 = Self.floats(w.w2), let b2 = Self.floats(w.b2),
              let w3 = Self.floats(w.w3), let b3 = Self.floats(w.b3),
              w1.count == w.dims * w.hidden[0], b1.count == w.hidden[0],
              w2.count == w.hidden[0] * w.hidden[1], b2.count == w.hidden[1],
              w3.count == w.hidden[1] * w.classes, b3.count == w.classes else { return nil }
        inputs = w.inputs
        dims = w.dims
        minFrames = w.minFrames
        maxFrames = w.maxFrames
        frameSeconds = w.frameSeconds
        frameOffset = w.frameOffset
        startShift = w.startShift
        endShift = w.endShift
        self.mean = mean
        self.project = project
        layers = [(w1, b1, w.dims, w.hidden[0]), (w2, b2, w.hidden[0], w.hidden[1]), (w3, b3, w.hidden[1], w.classes)]
        prior = w.prior
    }

    convenience init?(bundle: Bundle) {
        guard let url = bundle.url(forResource: "SentenceAligner", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let w = try? JSONDecoder().decode(Weights.self, from: data) else { return nil }
        self.init(weights: w)
    }

    static func floats(_ base64: String) -> [Float]? {
        guard let data = Data(base64Encoded: base64), data.count % 4 == 0 else { return nil }
        return data.withUnsafeBytes { raw in
            (0..<(raw.count / 4)).map { i in
                Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: i * 4, as: UInt32.self)))
            }
        }
    }

    // MARK: - Frames → what each is

    /// For every frame: the log likelihood (up to the same constant in a frame) of silence, of a syllable's first
    /// frame, and of the inside of a syllable. Empty when the frames are not the AI ear's.
    func logLikelihoods(_ frames: [[Float]]) -> [[Double]] {
        let count = frames.count
        guard count > 0, frames.allSatisfy({ $0.count == inputs }) else { return [] }
        var x = [Float](repeating: 0, count: count * inputs)
        for (t, row) in frames.enumerated() {
            let at = t * inputs
            for k in 0..<inputs { x[at + k] = row[k] - mean[k] }
        }
        var z = [Float](repeating: 0, count: count * dims)
        vDSP_mmul(x, 1, project, 1, &z, 1, vDSP_Length(count), vDSP_Length(dims), vDSP_Length(inputs))
        var h = z
        for (n, layer) in layers.enumerated() {
            var out = [Float](repeating: 0, count: count * layer.outputs)
            vDSP_mmul(h, 1, layer.weights, 1, &out, 1, vDSP_Length(count), vDSP_Length(layer.outputs),
                      vDSP_Length(layer.inputs))
            let last = n == layers.count - 1
            for t in 0..<count {
                let at = t * layer.outputs
                for k in 0..<layer.outputs {
                    let v = out[at + k] + layer.bias[k]
                    out[at + k] = last ? v : max(v, 0)
                }
            }
            h = out
        }
        return (0..<count).map { t in
            let o = (0..<3).map { Double(h[t * 3 + $0]) }
            let top = o.max() ?? 0
            let e = o.map { exp($0 - top) }
            let sum = e.reduce(0, +)
            return (0..<3).map { log(min(max(e[$0] / sum, 1e-6), 1)) - prior[$0] }
        }
    }

    // MARK: - What each stretch of frames sounds like

    /// The AI ear's say, for the placement, on every stretch a syllable could take: log P(the syllable's consonant)
    /// and log P(its vowel part) by `PhoneEar`'s heads on the frames from `s`, `length` long.
    ///
    /// Counting syllable starts alone goes wrong on learners: a syllable said twice, a filled pause or a breath puts
    /// sounds in the recording that the sentence does not have, and every syllable after them is placed one off (real
    /// learners, OMPAL: a syllable's middle inside the lab's syllable 68 % of the time; 62 % in sentences with a pause,
    /// 94 % without). Knowing what each syllable should sound like finds the place again after them.
    struct Identity: Sendable {
        let total: Int
        let minFrames: Int
        let maxFrames: Int
        /// Per head and class: values[(length - minFrames) * total + s], -inf where the stretch runs past the end.
        var tables: [PhoneEar.Part: [Int: [Float]]]
        /// Per syllable: its class in each head (nil: a sound the head does not know).
        var classes: [[PhoneEar.Part: Int]]

        /// The tables of syllable `k`'s own consonant and vowel part (none for a sound the heads do not know).
        func sounds(_ k: Int) -> [[Float]] {
            [PhoneEar.Part.initial, .final].compactMap { part in classes[k][part].flatMap { tables[part]?[$0] } }
        }

        /// log P(consonant) + log P(vowel part) of syllable `k` on `length` frames from `s`; 0 where it has no say.
        func value(_ k: Int, length: Int, from s: Int) -> Double {
            guard length >= minFrames, length <= maxFrames, s >= 0, s + length <= total else { return 0 }
            return sounds(k).reduce(0) { $0 + Double($1[(length - minFrames) * total + s]) }
        }
    }

    /// The heads' log P of each syllable's sounds on every stretch of the recording (`ompal_align_lab.span_table`).
    /// A head is linear in the mean frames of a stretch's thirds, so each frame is put through it once and a stretch
    /// is three differences of running sums.
    func identity(frames: [[Float]], syllables: [String], phone: PhoneEar) -> Identity? {
        Self.identity(frames: frames, syllables: syllables, phone: phone, minFrames: minFrames, maxFrames: maxFrames)
    }

    static func identity(frames: [[Float]], syllables: [String], phone: PhoneEar, minFrames: Int, maxFrames: Int)
        -> Identity? {
        let total = frames.count
        guard total > 0, let dims = frames.first?.count, frames.allSatisfy({ $0.count == dims }) else { return nil }
        var flat = [Float](repeating: 0, count: total * dims)
        for (t, row) in frames.enumerated() { flat.replaceSubrange((t * dims)..<((t + 1) * dims), with: row) }
        var classes = [[PhoneEar.Part: Int]](repeating: [:], count: syllables.count)
        var tables: [PhoneEar.Part: [Int: [Float]]] = [:]
        for part in [PhoneEar.Part.initial, .final] {
            guard let head = phone.heads[part], head.inputs == head.thirds * dims else { continue }
            var wanted = Set<Int>()
            for (k, syllable) in syllables.enumerated() {
                let sounds = PhoneEar.parts(syllable)
                if let c = head.classes.firstIndex(of: part == .initial ? sounds.initial : sounds.final) {
                    classes[k][part] = c
                    wanted.insert(c)
                }
            }
            guard !wanted.isEmpty else { continue }
            tables[part] = Self.spanTable(flat, total: total, dims: dims, head: head, classes: wanted.sorted(),
                                          minFrames: minFrames, maxFrames: maxFrames)
        }
        return Identity(total: total, minFrames: minFrames, maxFrames: maxFrames, tables: tables, classes: classes)
    }

    /// For the classes asked: log P(class) of `head` on every stretch (`minFrames`…`maxFrames` long) of the frames.
    static func spanTable(_ flat: [Float], total: Int, dims: Int, head: PhoneEar.Head, classes: [Int],
                          minFrames: Int, maxFrames: Int) -> [Int: [Float]] {
        let count = head.classes.count, thirds = head.thirds
        // Each third's weights with the head's standardising folded in, and what is left over (the constant).
        var constant = head.bias.map { Double($0) }
        var sums: [[Double]] = []          // per third: running sums over the frames, (total + 1) × classes
        for j in 0..<thirds {
            var w = [Float](repeating: 0, count: dims * count)     // dims × classes
            for c in 0..<count {
                let row = c * head.inputs + j * dims
                for d in 0..<dims {
                    let scale = head.scale[j * dims + d] == 0 ? 1 : head.scale[j * dims + d]
                    let v = head.weights[row + d] / scale
                    w[d * count + c] = v
                    constant[c] -= Double(v) * Double(head.mean[j * dims + d])
                }
            }
            var per = [Float](repeating: 0, count: total * count)
            vDSP_mmul(flat, 1, w, 1, &per, 1, vDSP_Length(total), vDSP_Length(count), vDSP_Length(dims))
            var run = [Double](repeating: 0, count: (total + 1) * count)
            for t in 0..<total {
                for c in 0..<count { run[(t + 1) * count + c] = run[t * count + c] + Double(per[t * count + c]) }
            }
            sums.append(run)
        }
        let lengths = maxFrames - minFrames + 1
        var rows = [[Float]](repeating: [Float](repeating: -.infinity, count: lengths * total), count: classes.count)
        var logits = [Double](repeating: 0, count: count)
        guard total >= minFrames else { return Dictionary(uniqueKeysWithValues: zip(classes, rows)) }
        for length in minFrames...min(maxFrames, total) {
            // The stretch in three (numpy.array_split: the first `length % 3` parts one longer); a head reads the
            // first `thirds` of them.
            var sizes = [Int](repeating: length / 3, count: 3)
            for j in 0..<(length % 3) { sizes[j] += 1 }
            for s in 0...(total - length) {
                for c in 0..<count { logits[c] = constant[c] }
                var at = s
                for j in 0..<3 {
                    if j < thirds {
                        let lo = at * count, hi = (at + sizes[j]) * count, size = Double(sizes[j])
                        for c in 0..<count { logits[c] += (sums[j][hi + c] - sums[j][lo + c]) / size }
                    }
                    at += sizes[j]
                }
                let top = logits.max() ?? 0
                var e = 0.0
                for c in 0..<count { e += exp(logits[c] - top) }
                let logSum = log(e) + top
                let cell = (length - minFrames) * total + s
                for (i, c) in classes.enumerated() { rows[i][cell] = Float(logits[c] - logSum) }
            }
        }
        return Dictionary(uniqueKeysWithValues: zip(classes, rows))
    }

    // MARK: - The placement

    /// How much what a syllable sounds like weighs against the count of syllable starts, what a silence between two
    /// syllables costs, and how short one may be (frames). On real learners (OMPAL, 1,680 sentences) the placement
    /// with these puts 89 % of the syllable starts within 40 ms of the lab's large aligner and 92 % of the syllables
    /// mostly in the right place (counting starts alone: 69 % and 68 %); natives 99 % and 100 %. Weights 0.5 to 4 give
    /// much the same (`tools/pronunciation-lab/ompal_align_lab.py`).
    static let identityWeight = 1.0
    static let gapCost = 5.0
    static let minGap = 5

    /// The best placement of `count` syllables on the readings (`ompal_align_lab.place_ident`): silence before the
    /// first; each syllable its first frame and then insides (`minFrames`…`maxFrames` long), scoring also what it
    /// sounds like (`identity`, on the frames its score will read: the one after its first to its last); between two
    /// syllables nothing, or a silence of `minGap` frames or more at `gapCost`; silence after the last. Returns each
    /// syllable's first frame and the frame it ends before; nil when the recording is too short for that many.
    static func place(_ logp: [[Double]], count n: Int, identity: Identity? = nil,
                      weight: Double = SentenceAligner.identityWeight, gapCost: Double = SentenceAligner.gapCost,
                      minGap: Int = SentenceAligner.minGap, minFrames: Int = 3, maxFrames: Int = 60)
        -> [(start: Int, end: Int)]? {
        let total = logp.count
        guard n > 0, minFrames > 0, maxFrames >= minFrames, total >= n * minFrames + 1,
              logp.allSatisfy({ $0.count == 3 }) else { return nil }
        if let identity {
            guard identity.total == total, identity.classes.count == n, identity.minFrames == minFrames,
                  identity.maxFrames == maxFrames else { return nil }
        }
        let first = logp.map { $0[1] }
        var silence = [Double](repeating: 0, count: total + 1), inside = [Double](repeating: 0, count: total + 1)
        for t in 0..<total {
            silence[t + 1] = silence[t] + logp[t][0]
            inside[t + 1] = inside[t] + logp[t][2]
        }
        let never = -1e18
        // begin[s]: the best so far with the next syllable's first frame at s (silence before it).
        var begin = Array(silence[0..<total])
        var backStart: [[Int]] = [], backEnd: [[Int]] = []
        var ended = [Double](repeating: never, count: total + 1)
        let longest = min(maxFrames, total)
        for k in 0..<n {
            // ended[e]: syllable k ends before frame e.
            ended = [Double](repeating: never, count: total + 1)
            var from = [Int](repeating: 0, count: total + 1)
            let sounds = weight != 0 ? (identity?.sounds(k) ?? []) : []
            if longest >= minFrames {
                for length in minFrames...longest {
                    for s in 0...(total - length) {
                        let e = s + length
                        var v = begin[s] + first[s] + (inside[e] - inside[s + 1])
                        if !sounds.isEmpty {
                            // The frames s+1 … e; the stretch that ends with the recording has one frame less.
                            let heard = e <= total - 1 ? length : length - 1
                            if heard >= minFrames {
                                let cell = (heard - minFrames) * total + s + 1
                                var sum = 0.0
                                for table in sounds { sum += Double(table[cell]) }
                                v += weight * sum
                            }
                        }
                        if v > ended[e] {
                            ended[e] = v
                            from[e] = s
                        }
                    }
                }
            }
            backStart.append(from)
            if k == n - 1 { break }
            // The next first frame s: straight after (e = s), or after a silence (e ≤ s − minGap) at its cost.
            var next = [Double](repeating: never, count: total)
            var after = [Int](repeating: 0, count: total)
            var runBest = never, runAt = 0
            for s in 0..<total {
                let direct = ended[s]
                let g = s - max(minGap, 1)
                if g >= 1 {
                    let candidate = ended[g] - silence[g]
                    if candidate > runBest {
                        runBest = candidate
                        runAt = g
                    }
                }
                let gap = runBest > never / 2 ? runBest + silence[s] - gapCost : never
                if gap > direct {
                    next[s] = gap
                    after[s] = runAt
                } else {
                    next[s] = direct
                    after[s] = s
                }
            }
            backEnd.append(after)
            begin = next
        }
        var top = -Double.infinity, end = 1
        for e in 1...total {
            let v = ended[e] + (silence[total] - silence[e])
            if v > top {
                top = v
                end = e
            }
        }
        guard ended[end] > never / 2 else { return nil }
        var spans: [(start: Int, end: Int)] = []
        for k in stride(from: n - 1, through: 0, by: -1) {
            let s = backStart[k][end]
            spans.append((start: s, end: end))
            if k > 0 { end = backEnd[k - 1][s] }
        }
        return Array(spans.reversed())
    }

    /// Frames (`place`) → seconds from the start of the recording, each syllable's start and end.
    func seconds(_ spans: [(start: Int, end: Int)]) -> [(start: Double, end: Double)] {
        let edge = frameOffset - frameSeconds / 2
        return spans.map { (start: edge + frameSeconds * Double($0.start) + startShift,
                            end: edge + frameSeconds * Double($0.end) + endShift) }
    }

    /// Each syllable's start and end in the recording (`syllables`: their toneless pinyin); nil when they could not be
    /// placed. With the AI ear's heads (`phone`), what each syllable sounds like guides the placement.
    func times(frames: [[Float]], syllables: [String], phone: PhoneEar? = PhoneEar.shared)
        -> [(start: Double, end: Double)]? {
        let logp = logLikelihoods(frames)
        guard !logp.isEmpty else { return nil }
        let identity = phone.flatMap { self.identity(frames: frames, syllables: syllables, phone: $0) }
        guard let at = Self.place(logp, count: syllables.count, identity: identity, minFrames: minFrames,
                                  maxFrames: maxFrames) else { return nil }
        return seconds(at)
    }
}

nonisolated extension HubertEar {
    /// Frames of a recording of any length. The model takes at most 8 s, so a longer one is read in windows of 8 s that
    /// overlap by 2 s, each window's frames kept from the middle of an overlap to the middle of the next (a frame near a
    /// window's edge has heard less around it). The windows start on the frames' own grid (every 6 s), so the kept
    /// frames line up as one recording's (`tools/pronunciation-lab/ompal_app_sentence.frames_in_windows`, where the
    /// sentence numbers were checked on real learners with these windows).
    func framesLong(_ samples: [Float]) -> [[Float]]? {
        guard samples.count > Self.maxSamples else { return frames(samples) }
        var out: [[Float]] = []
        for w in Self.windows(samples: samples.count) {
            guard let rows = frames(Array(samples[w.from..<w.to])) else { return nil }
            for k in w.keep where rows.indices.contains(k) { out.append(rows[k]) }
        }
        let total = Self.frameCount(samples: samples.count)
        return out.count > total + 2 ? Array(out.prefix(max(total, 1))) : out
    }

    /// The frames a recording of `count` samples has (frame i is centred at 0.02·i + 0.0125 s).
    static func frameCount(samples count: Int) -> Int {
        Int(((Double(count) / 16_000 - 0.0125) / 0.02).rounded())
    }

    /// The windows of a long recording: the samples each reads and which of its frames are kept.
    static func windows(samples count: Int) -> [(from: Int, to: Int, keep: Range<Int>)] {
        let rate = 16_000.0, window = 8.0, step = 6.0, first = 0.0125, hop = 0.02
        let seconds = Double(count) / rate
        var out: [(from: Int, to: Int, keep: Range<Int>)] = []
        var a = 0.0
        while true {
            let from = Int(a * rate), to = min(count, Int((a + window) * rate))
            let last = a + window >= seconds
            let lo = a > 0 ? a + (window - step) / 2 : -1
            let hi = last ? Double.infinity : a + step + (window - step) / 2
            // The window's frames whose centre is in lo..<hi.
            let frames = max(0, Int((Double(to - from) / rate - first) / hop) + 2)
            var keepFrom = frames, keepTo = 0
            for k in 0..<frames {
                let t = a + first + hop * Double(k)
                if t >= lo, t < hi {
                    keepFrom = min(keepFrom, k)
                    keepTo = max(keepTo, k + 1)
                }
            }
            out.append((from, to, keepFrom < keepTo ? keepFrom..<keepTo : 0..<0))
            if last { break }
            a += step
        }
        return out
    }
}
