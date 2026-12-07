import Foundation

/// 段7「口元」: the lips and jaw as the front TrueDepth camera sees them (ARKit's face blend shapes, 0…1), reduced to the
/// three things a learner can see and change for Mandarin's vowels — how open (jaw), how round (lips pushed forward /
/// funnelled) and how spread (lips stretched). Tongue position cannot be seen, so this only coaches what is visible
/// (a/o/e vs i/u/ü), and each learner's targets come from their own calibration, never a fixed template (faces differ
/// as much as voices). Nothing of the camera image is kept; only these numbers, on this phone.
nonisolated struct MouthShape: Codable, Sendable, Equatable {
    var open: Double
    var round: Double
    var spread: Double

    static let zero = MouthShape(open: 0, round: 0, spread: 0)

    /// From ARKit's blend shapes (names as `ARFaceAnchor.BlendShapeLocation` raw values).
    static func from(_ b: [String: Double]) -> MouthShape {
        func v(_ k: String) -> Double { b[k] ?? 0 }
        return MouthShape(
            open: v("jawOpen"),
            round: max(v("mouthPucker"), v("mouthFunnel")),
            spread: ((v("mouthStretch_L") + v("mouthStretch_R")) / 2 + (v("mouthSmile_L") + v("mouthSmile_R")) / 2) / 2
        )
    }

    /// Exponential smoothing (the camera runs at 60 fps; a 100 ms feel).
    func blended(toward new: MouthShape, by k: Double = 0.18) -> MouthShape {
        MouthShape(open: open + (new.open - open) * k, round: round + (new.round - round) * k,
                   spread: spread + (new.spread - spread) * k)
    }

    static func median(_ shapes: [MouthShape]) -> MouthShape? {
        guard !shapes.isEmpty else { return nil }
        func mid(_ v: [Double]) -> Double { v.sorted()[v.count / 2] }
        return MouthShape(open: mid(shapes.map(\.open)), round: mid(shapes.map(\.round)),
                          spread: mid(shapes.map(\.spread)))
    }
}

/// The six vowels whose mouth shape differs visibly.
nonisolated enum MouthVowel: String, CaseIterable, Codable, Sendable {
    case a, o, e, i, u, ü

    /// The syllable to say for it (a whole syllable, so it is natural).
    var syllable: String {
        switch self {
        case .a: "ā"
        case .o: "wō"
        case .e: "ē"
        case .i: "yī"
        case .u: "wū"
        case .ü: "yū"
        }
    }

    /// The vowel a pinyin final is shaped around (nil for the apical i of zhi/chi/shi/ri/zi/ci/si, which is not an i
    /// and has no lip shape of its own, and for finals not taught here).
    static func of(pinyin raw: String) -> MouthVowel? {
        let p = raw.lowercased().folding(options: .diacriticInsensitive, locale: nil)
            .replacingOccurrences(of: "v", with: "ü")
        let toned = raw.lowercased()
        // ü with a tone mark (ǖ ǘ ǚ ǜ) is its own character, so look for the two dots in the decomposed letters.
        let umlaut = toned.decomposedStringWithCanonicalMapping.unicodeScalars.contains { $0 == "\u{0308}" }
        if umlaut || p.contains("ü") || ["ju", "qu", "xu", "yu"].contains(where: { p.hasPrefix($0) }) { return .ü }
        if ["zhi", "chi", "shi", "ri", "zi", "ci", "si"].contains(p) { return nil }
        if p.contains("a") { return .a }
        if p.contains("o") && !p.contains("ou") && !p.hasSuffix("ong") { return .o }
        if p.contains("e") && !p.contains("ei") && !p.contains("ie") && !p.contains("en") { return .e }
        if p.hasSuffix("u") || p == "wu" { return .u }
        if p.hasSuffix("i") || p == "yi" { return .i }
        return nil
    }
}

/// The learner's own mouth for each vowel, measured once (say each vowel for a moment), on this phone.
nonisolated enum MouthCalibration {
    private static func key(_ userId: String?) -> String { "pron.mouth.\(userId ?? "-")" }

    static func load(userId: String? = SupabaseClient.shared.userId) -> [MouthVowel: MouthShape] {
        guard let data = UserDefaults.standard.data(forKey: key(userId)),
              let raw = try? JSONDecoder().decode([String: MouthShape].self, from: data) else { return [:] }
        return Dictionary(uniqueKeysWithValues: raw.compactMap { k, v in MouthVowel(rawValue: k).map { ($0, v) } })
    }

    static func save(_ targets: [MouthVowel: MouthShape], userId: String? = SupabaseClient.shared.userId) {
        let raw = Dictionary(uniqueKeysWithValues: targets.map { ($0.key.rawValue, $0.value) })
        if let data = try? JSONEncoder().encode(raw) { UserDefaults.standard.set(data, forKey: key(userId)) }
    }

    static func removeRecords(userId: String?) { UserDefaults.standard.removeObject(forKey: key(userId)) }
}

/// What to change, comparing the mouth now with the learner's own shape for the vowel.
nonisolated enum MouthCoach {
    enum Hint: Equatable, Sendable { case good, openMore, openLess, roundMore, roundLess, spreadMore, spreadLess }

    /// How far from the learner's own target still counts as the same shape (blend-shape units).
    static let tolerance = 0.12

    /// The one most important change (the biggest miss beyond tolerance), or good.
    static func hint(_ now: MouthShape, target: MouthShape) -> Hint {
        let misses: [(Double, Hint, Hint)] = [
            (now.open - target.open, .openLess, .openMore),
            (now.round - target.round, .roundLess, .roundMore),
            (now.spread - target.spread, .spreadLess, .spreadMore),
        ]
        guard let worst = misses.max(by: { abs($0.0) < abs($1.0) }), abs(worst.0) > tolerance else { return .good }
        return worst.0 > 0 ? worst.1 : worst.2
    }

    /// Whether two of the learner's vowels look different enough to be told apart by the camera (u vs ü is often not).
    static func distinct(_ a: MouthShape, _ b: MouthShape) -> Bool {
        max(abs(a.open - b.open), abs(a.round - b.round), abs(a.spread - b.spread)) > tolerance * 1.5
    }
}
