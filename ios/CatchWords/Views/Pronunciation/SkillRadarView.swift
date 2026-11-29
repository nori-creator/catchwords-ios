import Charts
import SwiftUI

/// 発音の習熟度: the six parts of Mandarin pronunciation on one chart (オーナー 2026-11-29、ELSA の五角形の中国語版を、発音だけで),
/// the period before as a dashed outline, the overall in the middle, and the part with the most room to grow.
struct SkillRadarCard: View {
    let report: SkillReport
    let history: [String: [PronunciationHistory.Attempt]]
    @State private var picked: PronunciationSkill?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("発音の習熟度"))
                .scaledFont(size: 20, weight: .heavy)
                .foregroundStyle(Theme.foreground)
            Text(L("この2週間の練習から。点線は、その前の2週間です。"))
                .scaledFont(size: 12)
                .foregroundStyle(Theme.muted)
            SkillRadarChart(values: report.values, before: report.before, overall: report.overall) { picked = $0 }
                .frame(height: 290)
            if let focus = report.focus, let v = report.values[focus] {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "scope").foregroundStyle(Theme.primaryInk)
                    Text(L("いちばん伸ばせる所: \(SkillText.name(focus)) \(v)%"))
                        .scaledFont(size: 14, weight: .bold)
                        .foregroundStyle(Theme.foreground)
                }
            } else if report.values.isEmpty {
                Text(L("3回以上言うと、ここに点が出ます。"))
                    .scaledFont(size: 13)
                    .foregroundStyle(Theme.muted)
            }
            SkillTrendChart(history: history)
        }
        .coachCard()
        .sheet(item: $picked) { skill in
            SkillExplainSheet(skill: skill, value: report.values[skill], before: report.before[skill])
                .presentationDetents([.medium])
        }
    }
}

/// The hexagon: rings at 50 / 70 / 85 / 100, the learner's polygon, the earlier period dashed.
struct SkillRadarChart: View {
    let values: [PronunciationSkill: Int]
    let before: [PronunciationSkill: Int]
    let overall: Int?
    let onPick: (PronunciationSkill) -> Void

    private let skills = PronunciationSkill.allCases

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = min(size.width, size.height) / 2 - 46
            ZStack {
                Canvas { ctx, _ in
                    for ring in [0.5, 0.7, 0.85, 1.0] {
                        let path = polygon(skills.map { _ in ring }, center: center, radius: radius)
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
                        let path = polygon(skills.map { Double(before[$0] ?? 0) / 100 }, center: center, radius: radius)
                        ctx.stroke(path, with: .color(Theme.muted.opacity(0.7)), style: StrokeStyle(lineWidth: 1.2, dash: [4, 4]))
                    }
                    if !values.isEmpty {
                        let path = polygon(skills.map { Double(values[$0] ?? 0) / 100 }, center: center, radius: radius)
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
                VStack(spacing: 0) {
                    Text(overall.map { "\($0)" } ?? "—")
                        .scaledFont(size: 34, weight: .heavy, monospacedDigit: true)
                        .foregroundStyle(Theme.foreground)
                    Text(verbatim: "%")
                        .scaledFont(size: 13, weight: .bold)
                        .foregroundStyle(Theme.muted)
                }
                .position(center)
                ForEach(Array(skills.enumerated()), id: \.offset) { k, s in
                    let p = point(k, 1, center: center, radius: radius + 30)
                    Button { onPick(s) } label: {
                        VStack(spacing: 1) {
                            Text(SkillText.name(s))
                                .scaledFont(size: 12, weight: .semibold)
                                .foregroundStyle(Theme.muted)
                            Text(values[s].map { "\($0)%" } ?? "—")
                                .scaledFont(size: 15, weight: .heavy, monospacedDigit: true)
                                .foregroundStyle(SkillText.color(values[s]))
                        }
                        .frame(minWidth: 64, minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .position(p)
                    .accessibilityLabel(Text(verbatim: "\(SkillText.name(s)) \(values[s].map { "\($0)%" } ?? "—")"))
                }
            }
        }
    }

    private func point(_ k: Int, _ r: Double, center: CGPoint, radius: CGFloat) -> CGPoint {
        let angle = -Double.pi / 2 + 2 * Double.pi * Double(k) / Double(skills.count)
        return CGPoint(x: center.x + radius * CGFloat(r * cos(angle)), y: center.y + radius * CGFloat(r * sin(angle)))
    }

    private func polygon(_ rs: [Double], center: CGPoint, radius: CGFloat) -> Path {
        var path = Path()
        for (k, r) in rs.enumerated() {
            let p = point(k, max(0.02, min(1, r)), center: center, radius: radius)
            if k == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        path.closeSubpath()
        return path
    }
}

/// 直近の練習: the day's average, overall or one part (chips).
struct SkillTrendChart: View {
    let history: [String: [PronunciationHistory.Attempt]]
    @State private var skill: PronunciationSkill?

    var body: some View {
        let points = PronunciationSkills.trend(history, skill: skill)
        VStack(alignment: .leading, spacing: 8) {
            Text(L("直近の練習"))
                .scaledFont(size: 15, weight: .bold)
                .foregroundStyle(Theme.foreground)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    chip(nil, L("総合"))
                    ForEach(PronunciationSkill.allCases) { chip($0, SkillText.name($0)) }
                }
            }
            if points.isEmpty {
                Text(L("練習すると、1日の平均がここに並びます。"))
                    .scaledFont(size: 12)
                    .foregroundStyle(Theme.muted)
            } else {
                Chart {
                    RuleMark(y: .value("good", ProsodyScore.good))
                        .foregroundStyle(Theme.ok.opacity(0.5))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    ForEach(points, id: \.day) { p in
                        LineMark(x: .value("day", p.day, unit: .day), y: .value("value", p.value))
                            .interpolationMethod(.monotone)
                            .foregroundStyle(Theme.primary)
                        PointMark(x: .value("day", p.day, unit: .day), y: .value("value", p.value))
                            .foregroundStyle(Theme.primary)
                    }
                }
                .chartYScale(domain: 0...100)
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day, count: 3)) { _ in
                        AxisGridLine()
                        AxisValueLabel(format: .dateTime.month(.defaultDigits).day())
                    }
                }
                .frame(height: 140)
                if let last = points.last {
                    Text(L("今日 \(last.value)%"))
                        .scaledFont(size: 12, weight: .semibold)
                        .foregroundStyle(Theme.muted)
                }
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

/// What a part means, how it is measured, and what to do — tapping its label.
struct SkillExplainSheet: View {
    let skill: PronunciationSkill
    let value: Int?
    let before: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(SkillText.name(skill))
                    .scaledFont(size: 22, weight: .heavy)
                    .foregroundStyle(Theme.foreground)
                Spacer()
                Text(value.map { "\($0)%" } ?? "—")
                    .scaledFont(size: 28, weight: .heavy, monospacedDigit: true)
                    .foregroundStyle(SkillText.color(value))
            }
            if let value, let before {
                Text(L("前の2週間から \(value - before >= 0 ? "+" : "")\(value - before)"))
                    .scaledFont(size: 13, weight: .semibold)
                    .foregroundStyle(value >= before ? Theme.ok : Theme.destructive)
            }
            Text(SkillText.meaning(skill))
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
        case .consonant: L("子音")
        case .vowel: L("母音")
        case .rhythm: L("リズム")
        case .stress: L("強弱")
        case .intelligibility: L("通じる度")
        }
    }

    static func meaning(_ s: PronunciationSkill) -> String {
        switch s {
        case .tone: L("声の高さと、上がり下がりの形。意味を分ける一番大事な所です。")
        case .consonant: L("子音の息。p・t・k・q・ch・c は強く息を出し、b・d・g・j・zh・z は息を出さずに言います。")
        case .vowel: L("母音の舌の位置（高さ・前後）。声の響きから推定しています。")
        case .rhythm: L("音節ごとの長さと、言葉全体の速さ。")
        case .stress: L("音の強さの形。軽声は短く弱く言います。")
        case .intelligibility: L("この端末の音声認識に、その言葉として伝わった割合。")
        }
    }

    static func how(_ s: PronunciationSkill) -> String {
        switch s {
        case .tone, .rhythm, .stress: L("ネイティブの録音の範囲と、あなたの声の高さの幅に合わせて比べています。")
        case .consonant: L("息が出てから声が出るまでの時間を測っています（0.045 秒が境目の目安）。")
        case .vowel: L("手本の声と同じ音節を、声の響き（フォルマント）の比で比べています。推定なので目安にしてください。")
        case .intelligibility: L("声は端末の外に出しません。")
        }
    }

    static func color(_ v: Int?) -> Color {
        guard let v else { return Theme.muted }
        if v >= ProsodyScore.good { return Theme.ok }
        if v >= 70 { return Theme.gold }
        return Theme.destructive
    }
}
