import Foundation

/// The natives' faces while they speak (発音ラボ): the mouth and jaw numbers from the Face ID camera, recorded with the
/// voice, so the lips and the muscles around the mouth are compared with real natives instead of the textbook shape
/// (オーナー 2026-11-29「ネイティブの実際の筋肉の形とユーザーの比較」). Only these numbers are kept — never the camera's image —
/// on the developer's phone with the recording, under the same consent as the voice.
nonisolated enum NativeFace {
    nonisolated struct Frame: Codable, Sendable, Equatable {
        /// Seconds from the start of the recording.
        var t: Double
        var v: [String: Double]
    }

    /// The blend shapes of the mouth and jaw (ARKit's raw names) — enough for the lips (`MouthShape`) and the muscles
    /// (`FacialMuscle`).
    static let keys: Set<String> = [
        "jawOpen", "mouthClose", "mouthPucker", "mouthFunnel", "mouthRollUpper", "mouthRollLower",
        "mouthPress_L", "mouthPress_R", "mouthSmile_L", "mouthSmile_R", "mouthStretch_L", "mouthStretch_R",
        "mouthUpperUp_L", "mouthUpperUp_R", "mouthLowerDown_L", "mouthLowerDown_R", "mouthFrown_L", "mouthFrown_R",
        "mouthShrugLower", "mouthShrugUpper",
    ]

    static func url(_ id: UUID) -> URL { LabStore.folder.appendingPathComponent("\(id.uuidString).face.json") }

    static func save(_ frames: [Frame], id: UUID) {
        guard !frames.isEmpty, let data = try? JSONEncoder().encode(frames) else { return }
        try? FileManager.default.createDirectory(at: LabStore.folder, withIntermediateDirectories: true)
        try? data.write(to: url(id), options: .atomic)
    }

    static func load(_ id: UUID) -> [Frame]? {
        guard let data = try? Data(contentsOf: url(id)) else { return nil }
        return try? JSONDecoder().decode([Frame].self, from: data)
    }

    static func remove(_ id: UUID) { try? FileManager.default.removeItem(at: url(id)) }

    /// One vowel's shape as the natives make it.
    nonisolated struct Target: Sendable, Equatable {
        var muscles: [FacialMuscle: Double]
        var lips: MouthShape
        /// How many syllables (and from how many speakers) it was measured from.
        var syllables: Int
        var speakers: Int
    }

    /// Per vowel, the mean over every right native reading of the median shape during that syllable's voice.
    static func targets(_ takes: [(take: LabTake, frames: [Frame])]) -> [MouthVowel: Target] {
        var muscles: [MouthVowel: [[FacialMuscle: Double]]] = [:]
        var lips: [MouthVowel: [MouthShape]] = [:]
        var speakers: [MouthVowel: Set<String>] = [:]
        for (take, frames) in takes where take.isCorrect && !frames.isEmpty {
            let n = take.take.syllables.count
            let spelled = PinyinZhuyin.pinyin(fromZhuyin: take.zhuyin, want: n)?.split(separator: " ").map(String.init) ?? []
            guard spelled.count == n else { continue }
            for (k, s) in take.take.syllables.enumerated() {
                guard let vowel = PinyinParts.parse(spelled[k])?.nucleus else { continue }
                let inside = frames.filter { $0.t >= s.start && $0.t <= s.end }
                guard inside.count >= 2 else { continue }
                var sum: [FacialMuscle: Double] = [:]
                for f in inside {
                    for (m, v) in FacialMuscle.activations(f.v) { sum[m, default: 0] += v }
                }
                muscles[vowel, default: []].append(sum.mapValues { $0 / Double(inside.count) })
                if let shape = MouthShape.median(inside.map { MouthShape.from($0.v) }) { lips[vowel, default: []].append(shape) }
                speakers[vowel, default: []].insert(take.speaker)
            }
        }
        var out: [MouthVowel: Target] = [:]
        for (vowel, list) in muscles where !list.isEmpty {
            var mean: [FacialMuscle: Double] = [:]
            for m in FacialMuscle.allCases {
                mean[m] = list.map { $0[m] ?? 0 }.reduce(0, +) / Double(list.count)
            }
            let shapes = lips[vowel] ?? []
            let lip = shapes.isEmpty ? MouthShape.zero : MouthShape(
                open: shapes.map(\.open).reduce(0, +) / Double(shapes.count),
                round: shapes.map(\.round).reduce(0, +) / Double(shapes.count),
                spread: shapes.map(\.spread).reduce(0, +) / Double(shapes.count))
            out[vowel] = Target(muscles: mean, lips: lip, syllables: list.count, speakers: speakers[vowel]?.count ?? 0)
        }
        return out
    }
}

/// The muscle targets the pages compare with: the natives' measured shape when the lab has at least two syllables of
/// that vowel, else the textbook guide (`FacialMuscle.roles`). Read once and kept until a new native take is saved.
@MainActor
enum MuscleTargets {
    private static var cache: [MouthVowel: NativeFace.Target]?
    private static var shareCache: [MouthVowel: MouthMeasures]?

    static func forget() {
        cache = nil
        shareCache = nil
    }

    private static func labTakes() -> [(take: LabTake, frames: [NativeFace.Frame])] {
        LabStore.shared.correctTakes().compactMap { t in NativeFace.load(t.id).map { (take: t, frames: $0) } }
    }

    static func native(_ vowel: MouthVowel) -> NativeFace.Target? {
        if cache == nil { cache = NativeFace.targets(labTakes()) }
        guard let t = cache?[vowel], t.syllables >= 2 else { return nil }
        return t
    }

    /// The model mouth for the trace (shares of a reach): the natives' when the lab has that vowel, else the textbook.
    static func mouth(_ vowel: MouthVowel) -> (shape: MouthMeasures, native: Bool) {
        if shareCache == nil { shareCache = NativeFace.shares(labTakes()) }
        if native(vowel) != nil, let measured = shareCache?[vowel] { return (measured, true) }
        return (MouthModel.textbook[vowel] ?? .zero, false)
    }

    /// The muscles that matter for the vowel and how hard each should pull, and whether natives were measured.
    static func current(_ vowel: MouthVowel) -> (muscles: [FacialMuscle: Double], native: Bool) {
        let guide = FacialMuscle.roles(vowel)
        guard let measured = native(vowel) else { return (guide, false) }
        // The same muscles the guide names (the ones that shape this vowel), at the natives' measured pull.
        return (guide.keys.reduce(into: [FacialMuscle: Double]()) { $0[$1] = measured.muscles[$1] ?? 0 }, true)
    }
}
