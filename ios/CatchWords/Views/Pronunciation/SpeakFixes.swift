import Foundation

/// What to fix, as the result screen lists it (第6版, 2026-12-08): the diagnosis's issues, with a syllable's pitch and its
/// length made one fix — the line to aim for shows both (owner: 「発も短く曲線で長さも調整してここまで上げる」), so
/// 「「圖」は短く、最後まで上げる」 instead of two rows.
nonisolated struct SpeakFix: Identifiable, Equatable, Sendable {
    /// One issue, or a pitch issue and a length issue of the same syllable.
    var issues: [SpeakIssue]

    var id: String { issues.map(\.id).joined(separator: "+") }
    var syllable: Int? { issues.first?.syllable }
    var pitch: SpeakIssue? { issues.first { Self.pitchKinds.contains($0.kind) } }
    var length: SpeakIssue? { issues.first { Self.lengthKinds.contains($0.kind) } }
    /// Drawn on the chart (the line to aim for): a pitch or a length issue on one syllable.
    var drawn: Bool { syllable != nil && (pitch != nil || length != nil) }

    static let pitchKinds: Set<SpeakIssue.Kind> = [.pitchLow, .pitchHigh, .riseShort, .riseWrongWay, .fallShort, .startLow,
                                                   .notLowEnough, .tailRise, .notLevel, .sandhi33, .followShape]
    static let lengthKinds: Set<SpeakIssue.Kind> = [.syllableLong, .syllableShort, .neutralLong]
    /// The pitch issues whose fix ends going up (the length's half says 「上げ切ったら」).
    static let rising: Set<SpeakIssue.Kind> = [.riseShort, .riseWrongWay, .sandhi33]

    /// The issues in the diagnosis's order (most important first), a length joined to the pitch of its syllable.
    static func make(_ issues: [SpeakIssue]) -> [SpeakFix] {
        var out: [SpeakFix] = []
        for issue in issues {
            let isPitch = pitchKinds.contains(issue.kind), isLength = lengthKinds.contains(issue.kind)
            if isPitch || isLength, let k = issue.syllable,
               let i = out.firstIndex(where: { fix in
                   fix.syllable == k && (isPitch ? (fix.pitch == nil && fix.length != nil)
                                                 : (fix.length == nil && fix.pitch != nil))
               }) {
                out[i].issues.append(issue)
            } else {
                out.append(SpeakFix(issues: [issue]))
            }
        }
        return out
    }
}

/// The words of a fix: one line of what, one of how; on the chart, what to do and what it is now.
enum SpeakFixText {
    /// 「「圖」は短く、最後まで上げる」.
    static func title(_ fix: SpeakFix, word: WordTones, breath: ConsonantScore.Breath?) -> String {
        let s = fix.syllable.flatMap { word.syllables[safe: $0]?.char } ?? ""
        if fix.drawn {
            return L("「\(s)」は\(action(fix))")
        }
        guard let issue = fix.issues.first else { return "" }
        let initial = breath?.initial ?? ""
        switch issue.kind {
        case .tempoSlow: return L("全体をもう少し速く")
        case .tempoFast: return L("全体をもう少しゆっくり")
        case .louder: return L("「\(s)」をもう少し強く")
        case .softer: return L("「\(s)」を軽く弱めに")
        case .breathShort: return L("「\(s)」の \(initial) は息を強く")
        case .breathLong: return L("「\(s)」の \(initial) は息を出さずに")
        case .consonantSound:
            let wanted = PhoneEar.display(issue.wanted ?? "")
            return L("「\(s)」の子音を「\(wanted)」に")
        case .vowelSound:
            let wanted = PhoneEar.display(issue.wanted ?? "")
            return L("「\(s)」の母音を「\(wanted)」に")
        default: return SpeakFeedbackText.topic(issue.kind)
        }
    }

    /// What to do with the syllable: 「最後まで上げる」, or with its length 「短く、最後まで上げる」.
    static func action(_ fix: SpeakFix) -> String {
        switch (fix.pitch, fix.length) {
        case (let p?, let l?):
            let adverb = lengthAdverb(l.kind), act = pitchAction(p.kind)
            return L("\(adverb)、\(act)")
        case (let p?, nil): return pitchAction(p.kind)
        case (nil, let l?): return lengthAction(l.kind)
        default: return ""
        }
    }

    /// How: one or two short sentences.
    static func how(_ fix: SpeakFix, breath: ConsonantScore.Breath?) -> String {
        if fix.drawn {
            switch (fix.pitch, fix.length) {
            case (let p?, let l?): return joined(pitchHow(p.kind), lengthTail(l.kind, rising: SpeakFix.rising.contains(p.kind)))
            case (let p?, nil): return pitchHow(p.kind)
            case (nil, let l?): return lengthHow(l.kind)
            default: return ""
            }
        }
        guard let issue = fix.issues.first else { return "" }
        switch issue.kind {
        case .tempoSlow:
            let t = SpeakText.seconds(issue.model)
            return L("ひと息で言います（手本は約 \(t) 秒）。")
        case .tempoFast:
            let t = SpeakText.seconds(issue.model)
            return L("急がずに言います（手本は約 \(t) 秒）。")
        case .louder: return L("お腹から、はっきり言います。")
        case .softer: return L("力を抜いて、軽く言います。")
        case .breathShort: return L("口の前に紙を持って、紙がゆれるくらい「ハッ」と息を出します。")
        case .breathLong: return L("息をためずに、声と同時に出します。")
        case .consonantSound:
            let heard = PhoneEar.display(issue.heard ?? "")
            return joined(L("今は「\(heard)」に聞こえます。"), SpeakFeedbackText.soundAdvice(issue.wanted ?? "", part: .initial))
        case .vowelSound:
            let heard = PhoneEar.display(issue.heard ?? "")
            return joined(L("今は「\(heard)」に聞こえます。"), SpeakFeedbackText.soundAdvice(issue.wanted ?? "", part: .final))
        default: return SpeakFeedbackText.topic(issue.kind)
        }
    }

    /// Two sentences: without a space in Japanese and Chinese, with one in the others.
    static func joined(_ a: String, _ b: String) -> String {
        ["ja", "zh-TW"].contains(L10n.lang) ? a + b : a + " " + b
    }

    /// The note on the chart: what to do, then what it is now (「上がりが足りない、長すぎる」).
    static func noteLines(_ fix: SpeakFix) -> [String] {
        let now = fix.issues.map { SpeakFeedbackText.topic($0.kind) }.joined(separator: L10n.comma)
        return [action(fix), now].filter { !$0.isEmpty }
    }

    static func pitchAction(_ kind: SpeakIssue.Kind) -> String {
        switch kind {
        case .riseShort: L("最後まで上げる")
        case .riseWrongWay: L("下げずに上げる")
        case .sandhi33: L("第2声のように上げる")
        case .fallShort: L("一気に下げる")
        case .startLow: L("高い所から下げる")
        case .notLowEnough: L("低く下げる")
        case .tailRise: L("最後を上げない")
        case .notLevel: L("高さをまっすぐ保つ")
        case .pitchLow: L("もっと高い声で言う")
        case .pitchHigh: L("もっと低い声で言う")
        default: L("手本の形に合わせる")
        }
    }

    static func pitchHow(_ kind: SpeakIssue.Kind) -> String {
        switch kind {
        case .riseShort: L("「えっ？」と聞き返すように、下から上へ。")
        case .riseWrongWay: L("低めから「えっ？」と聞き返すように上げます。")
        case .sandhi33: L("次も第3声なので、上げて言います（nǐ hǎo → ní hǎo）。")
        case .fallShort: L("一番高い所から、きっぱり下まで落とします。")
        case .startLow: L("もっと高い所から下げ始めます。")
        case .notLowEnough: L("声の一番低い所まで下げます。最後は上げません。")
        case .tailRise: L("低いまま、上げずに終えます。")
        case .notLevel: L("高い所で、高さを変えずに伸ばします。")
        case .pitchLow: L("手本の範囲の高さまで、声を上げて言います。")
        case .pitchHigh: L("手本の範囲の高さまで、声を下げて言います。")
        default: L("手本を聞いて、上がり下がりの形をまねします。")
        }
    }

    static func lengthAdverb(_ kind: SpeakIssue.Kind) -> String {
        switch kind {
        case .syllableShort: L("長めに")
        case .neutralLong: L("軽く短く")
        default: L("短く")
        }
    }

    static func lengthAction(_ kind: SpeakIssue.Kind) -> String {
        switch kind {
        case .syllableShort: L("長めに言う")
        case .neutralLong: L("軽く短く言う")
        default: L("短く言う")
        }
    }

    static func lengthHow(_ kind: SpeakIssue.Kind) -> String {
        switch kind {
        case .syllableShort: L("急がずに、手本と同じ長さまで伸ばします。")
        case .neutralLong: L("軽声です。前の音節の半分ほどで、軽く添えます。")
        default: L("手本と同じ長さで、のばさずに止めます。")
        }
    }

    /// The length's half of a joined fix, after the pitch's how.
    static func lengthTail(_ kind: SpeakIssue.Kind, rising: Bool) -> String {
        switch kind {
        case .syllableShort: L("急がずに、手本と同じ長さまで伸ばします。")
        case .neutralLong: L("前の音節の半分ほどで、軽く添えます。")
        default: rising ? L("上げ切ったら、のばさずに止めます。") : L("言い切ったら、のばさずに止めます。")
        }
    }
}
