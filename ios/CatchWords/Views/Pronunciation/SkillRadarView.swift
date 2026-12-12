import Charts
import SwiftUI

/// 発音の成長（案 A の六角形）: the six elements on one chart, last week dashed, ネイティブ度 in the middle, the element that
/// grew most and the one to practise next (オーナー 2026-11-29、ELSA の五角形の中国語版を、発音だけで).
struct SkillRadarCard: View {
    let report: SkillReport
    let history: [String: [PronunciationHistory.Attempt]]
    /// The sentences said in the learning mode (`SentenceHistory`), counted next to the words.
    var sentences: [SentenceHistory.Entry] = []
    @State private var picked: PronunciationSkill?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("発音の成長"))
                .scaledFont(size: 20, weight: .heavy)
                .foregroundStyle(Theme.foreground)
            Text(L("この1週間の練習から。点線は先週です。"))
                .scaledFont(size: 12)
                .foregroundStyle(Theme.muted)
            SkillRadarChart(report: report) { picked = $0 }
                .frame(height: 300)
            if let up = report.mostImproved, let v = report.values[up], let b = report.before[up] {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "arrow.up.right").foregroundStyle(Theme.ok)
                    Text(L("今週いちばん伸びた：\(SkillText.name(up)) +\(v - b)"))
                        .scaledFont(size: 14, weight: .bold)
                        .foregroundStyle(Theme.foreground)
                }
            }
            if let focus = report.focus {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "scope").foregroundStyle(Theme.primaryInk)
                    Text(L("次に伸ばすなら：\(SkillText.name(focus))"))
                        .scaledFont(size: 14, weight: .bold)
                        .foregroundStyle(Theme.foreground)
                }
            } else if report.values.isEmpty {
                Text(L("1週間に声調を8音節以上言うと、ここに線が出ます。"))
                    .scaledFont(size: 13)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            SkillTrendChart(history: history, sentences: sentences)
            Text(L("数字はこの端末で言った語から出しています。声は残しません。"))
                .scaledFont(size: 11)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .coachCard()
        .sheet(item: $picked) { skill in
            SkillExplainSheet(skill: skill, value: report.values[skill], before: report.before[skill],
                              missing: report.missing(skill))
                .presentationDetents([.medium])
        }
    }
}

/// The hexagon: rings at 50 / 70 / 85 / 100, the learner's polygon, the earlier period dashed.
struct SkillRadarChart: View {
    let report: SkillReport
    let onPick: (PronunciationSkill) -> Void

    private var values: [PronunciationSkill: Int] { report.values }
    private var before: [PronunciationSkill: Int] { report.before }

    private let skills = PronunciationSkill.allCases

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = min(size.width, size.height) / 2 - 46
            ZStack {
                Canvas { ctx, _ in
                    for ring in [0.5, 0.7, 0.85, 1.0] {
                        let path = polygon(skills.indices.map { ($0, ring) }, center: center, radius: radius)
                        ctx.fill(path, with: .color(Theme.primary.opacity(ring == 1 ? 0.06 : 0.0)))
                        ctx.stroke(path, with: .color(Theme.border), lineWidth: ring == 0.85 ? 1.2 : 0.8)
                    }
                    for k in skills.indices {
                        var spoke = Path()
                        spoke.move(to: center)
                        spoke.addLine(to: point(k, 1, center: center, radius: radius))
                        ctx.stroke(spoke, with: .color(Theme.border), lineWidth: 0.8)
                    }
                    if before.count >= 3 {
                        let path = polygon(corners(before), center: center, radius: radius)
                        ctx.stroke(path, with: .color(Theme.muted.opacity(0.7)), style: StrokeStyle(lineWidth: 1.2, dash: [4, 4]))
                    }
                    if !values.isEmpty {
                        let path = polygon(corners(values), center: center, radius: radius)
                        ctx.fill(path, with: .color(Theme.primary.opacity(0.22)))
                        ctx.stroke(path, with: .color(Theme.primary), lineWidth: 2.2)
                        for (k, s) in skills.enumerated() {
                            guard let v = values[s] else { continue }
                            let p = point(k, Double(v) / 100, center: center, radius: radius)
                            ctx.fill(Path(ellipseIn: CGRect(x: p.x - 3.5, y: p.y - 3.5, width: 7, height: 7)),
                                     with: .color(Theme.primary))
                        }
                    }
                }
                VStack(spacing: 1) {
                    Text(report.overall.map { "\($0)" } ?? "—")
                        .scaledFont(size: 34, weight: .heavy, monospacedDigit: true)
                        .foregroundStyle(Theme.foreground)
                    Text(L("ネイティブ度"))
                        .scaledFont(size: 11, weight: .bold)
                        .foregroundStyle(Theme.muted)
                    if let now = report.overall, let then = report.overallBefore, now != then {
                        Text(now > then ? L("先週より +\(now - then)") : L("先週より −\(then - now)"))
                            .scaledFont(size: 11, weight: .semibold)
                            .foregroundStyle(now > then ? Theme.ok : Theme.destructive)
                    }
                }
                .position(center)
                .accessibilityElement(children: .combine)
                ForEach(Array(skills.enumerated()), id: \.offset) { k, s in
                    let p = point(k, 1, center: center, radius: radius + 30)
                    Button { onPick(s) } label: {
                        VStack(spacing: 1) {
                            Text(SkillText.name(s))
                                .scaledFont(size: 12, weight: .semibold)
                                .foregroundStyle(Theme.muted)
                            Text(cornerValue(s))
                                .scaledFont(size: values[s] == nil ? 11 : 15, weight: values[s] == nil ? .semibold : .heavy,
                                            monospacedDigit: true)
                                .foregroundStyle(SkillText.color(values[s]))
                        }
                        .frame(minWidth: 64, minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .position(p)
                    .accessibilityLabel(Text(verbatim: "\(SkillText.name(s)) \(cornerValue(s))"))
                }
            }
        }
    }

    /// A number, 「準備中」 (not measured yet), or 「あと n 音節」 (too few syllables this week).
    private func cornerValue(_ s: PronunciationSkill) -> String {
        if let v = values[s] { return "\(v)" }
        if !PronunciationSkills.measured.contains(s) { return L("準備中") }
        let missing = report.missing(s)
        return missing > 0 ? L("あと \(missing) 音節") : "—"
    }

    private func point(_ k: Int, _ r: Double, center: CGPoint, radius: CGFloat) -> CGPoint {
        let angle = -Double.pi / 2 + 2 * Double.pi * Double(k) / Double(skills.count)
        return CGPoint(x: center.x + radius * CGFloat(r * cos(angle)), y: center.y + radius * CGFloat(r * sin(angle)))
    }

    /// The corners that have a number (an element not measured yet is left out of the outline, not drawn at 0).
    private func corners(_ v: [PronunciationSkill: Int]) -> [(Int, Double)] {
        skills.enumerated().compactMap { k, s in v[s].map { (k, Double($0) / 100) } }
    }

    private func polygon(_ rs: [(Int, Double)], center: CGPoint, radius: CGFloat) -> Path {
        var path = Path()
        guard rs.count >= 3 else { return path }
        for (i, (k, r)) in rs.enumerated() {
            let p = point(k, max(0.02, min(1, r)), center: center, radius: radius)
            if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        path.closeSubpath()
        return path
    }
}

/// ネイティブ度の推移: one point a week for eight weeks, or one element (chips), with the natives' line.
struct SkillTrendChart: View {
    let history: [String: [PronunciationHistory.Attempt]]
    var sentences: [SentenceHistory.Entry] = []
    @State private var skill: PronunciationSkill?

    var body: some View {
        let points = PronunciationSkills.trend(history, sentences: sentences, skill: skill)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(L("ネイティブ度の推移"))
                    .scaledFont(size: 15, weight: .bold)
                    .foregroundStyle(Theme.foreground)
                Spacer()
                Text(L("直近8週"))
                    .scaledFont(size: 12)
                    .foregroundStyle(Theme.muted)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    chip(nil, L("ネイティブ度"))
                    ForEach(PronunciationSkill.allCases.filter { PronunciationSkills.measured.contains($0) }) {
                        chip($0, SkillText.name($0))
                    }
                }
            }
            if points.isEmpty {
                Text(L("1週間に声調を8音節以上言うと、ここに線が出ます。"))
                    .scaledFont(size: 12)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Chart {
                    RuleMark(y: .value("native", PronunciationSkills.nativeLine))
                        .foregroundStyle(Theme.ok.opacity(0.6))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .annotation(position: .top, alignment: .leading) {
                            Text(L("ネイティブ 約\(PronunciationSkills.nativeLine)"))
                                .scaledFont(size: 10, weight: .semibold)
                                .foregroundStyle(Theme.ok)
                        }
                    ForEach(points, id: \.day) { p in
                        LineMark(x: .value("week", p.day, unit: .day), y: .value("value", p.value))
                            .interpolationMethod(.monotone)
                            .foregroundStyle(Theme.primary)
                        PointMark(x: .value("week", p.day, unit: .day), y: .value("value", p.value))
                            .foregroundStyle(Theme.primary)
                    }
                }
                .chartYScale(domain: 0...100)
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day, count: 14)) { _ in
                        AxisGridLine()
                        AxisValueLabel(format: .dateTime.month(.defaultDigits).day())
                    }
                }
                .frame(height: 150)
            }
        }
    }

    private func chip(_ s: PronunciationSkill?, _ title: String) -> some View {
        Button {
            skill = s
            Haptics.selection()
        } label: {
            Text(title)
                .scaledFont(size: 12, weight: .bold)
                .foregroundStyle(skill == s ? .white : Theme.primaryInk)
                .padding(.horizontal, 12)
                .frame(minHeight: 32)
                .background(skill == s ? Theme.primary : Theme.primary.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// What an element means, how it is measured — tapping its corner.
struct SkillExplainSheet: View {
    let skill: PronunciationSkill
    let value: Int?
    let before: Int?
    var missing = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(SkillText.name(skill))
                        .scaledFont(size: 22, weight: .heavy)
                        .foregroundStyle(Theme.foreground)
                    Text(SkillText.short(skill))
                        .scaledFont(size: 12, weight: .semibold)
                        .foregroundStyle(Theme.muted)
                }
                Spacer()
                Text(value.map { "\($0)" } ?? (PronunciationSkills.measured.contains(skill) ? "—" : L("準備中")))
                    .scaledFont(size: value == nil ? 16 : 28, weight: .heavy, monospacedDigit: true)
                    .foregroundStyle(SkillText.color(value))
            }
            if let value, let before, value != before {
                Text(value > before ? L("先週より +\(value - before)") : L("先週より −\(before - value)"))
                    .scaledFont(size: 13, weight: .semibold)
                    .foregroundStyle(value > before ? Theme.ok : Theme.destructive)
            } else if missing > 0 {
                Text(L("あと \(missing) 音節"))
                    .scaledFont(size: 13, weight: .semibold)
                    .foregroundStyle(Theme.muted)
            }
            Text(SkillText.meaning(skill)) // lang-ok: L() の画面の文
                .scaledFont(size: 14)
                .foregroundStyle(Theme.foreground)
                .fixedSize(horizontal: false, vertical: true)
            Text(SkillText.how(skill))
                .scaledFont(size: 12)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
        .padding(20)
    }
}

enum SkillText {
    static func name(_ s: PronunciationSkill) -> String {
        switch s {
        case .tone: L("声調")
        case .sandhi: L("変調・軽声")
        case .consonant: L("子音")
        case .vowel: L("母音")
        case .stress: L("強弱")
        case .rhythm: L("リズム")
        }
    }

    static func short(_ s: PronunciationSkill) -> String {
        switch s {
        case .tone: L("1〜4声の高さと動き")
        case .sandhi: L("3声＋3声・一・不・軽声")
        case .consonant: L("息の強さ（有気・無気）")
        case .vowel: L("ü・e・-n と -ng")
        case .stress: L("音節ごとの強さの形")
        case .rhythm: L("音節の長さと速さ")
        }
    }

    static func meaning(_ s: PronunciationSkill) -> String {
        switch s {
        case .tone: L("声の高さと、上がり下がりの形。意味を分ける一番大事な所です。")
        case .sandhi: L("前後の音で声調が変わる所（第3声＋第3声、\(String(ToneSandhi.yi))、\(String(ToneSandhi.bu))）と、短く軽く言う軽声。")
        case .consonant: L("子音の息。p・t・k・q・ch・c は強く息を出し、b・d・g・j・zh・z は息を出さずに言います。")
        case .vowel: L("ü・e と、-n と -ng の言い分け。ネイティブの声で確かめて精度が足りるまで、数は出しません。")
        case .stress: L("音の強さの形。軽声は短く弱く言います。")
        case .rhythm: L("音節ごとの長さと、言葉全体の速さ。")
        }
    }

    static func how(_ s: PronunciationSkill) -> String {
        switch s {
        case .tone, .sandhi, .rhythm, .stress: L("ネイティブの録音の範囲と、あなたの声の高さの幅に合わせて比べています。")
        case .consonant: L("息が出てから声が出るまでの時間を測っています（0.045 秒が境目の目安）。")
        case .vowel: L("いまの声の響きからの推定は、ネイティブの声でも直しが出てしまうため使っていません。")
        }
    }

    static func color(_ v: Int?) -> Color {
        guard let v else { return Theme.muted }
        if v >= ProsodyScore.good { return Theme.ok }
        if v >= 70 { return Theme.gold }
        return Theme.destructive
    }
}
