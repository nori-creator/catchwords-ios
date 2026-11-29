import Charts
import SwiftUI

/// 発音の成長（案 A の六角形）の試作 (developers only until integration; the owner chose it on 2026-11-29 from
/// https://claude.ai/artifact/K71FBP8rEkXsvEoPPdyAJE): the six elements of the learner's pronunciation this week over
/// last week's (dotted), ネイティブ度 in the middle, what rose most and where to practise next, ネイティブ度 over eight
/// weeks and each tone. Everything comes from the scores kept on this phone (`PronunciationProfile`), never the voice.
struct PronunciationRadarView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var history = PronunciationHistory.everything()

    typealias Element = PronunciationProfile.Element

    var body: some View {
        let report = PronunciationProfile.report(history)
        let trend = PronunciationProfile.trend(history)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    hexagonCard(report)
                    tiles(report)
                    if report.mostImproved != nil || report.next != nil { picksCard(report) }
                    trendCard(trend)
                    toneCard(report)
                    Text(L("数字はこの端末で言った語から出しています。声は残しません。"))
                        .scaledFont(size: 12)
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(L("発音の成長"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("閉じる")) { dismiss() }
                }
            }
        }
        .onAppear { history = PronunciationHistory.everything() }
    }

    // MARK: Words

    static func name(_ e: Element) -> String {
        switch e {
        case .tone: L("声調")
        case .sandhi: L("変調・軽声")
        case .consonant: L("子音")
        case .vowel: L("母音")
        case .loudness: L("強弱")
        case .rhythm: L("リズム")
        }
    }

    static func note(_ e: Element) -> String {
        switch e {
        case .tone: L("1〜4声の高さと動き")
        case .sandhi: L("3声＋3声・一・不・軽声")
        case .consonant: L("息の強さ（有気・無気）")
        case .vowel: L("ü・e・-n と -ng")
        case .loudness: L("音節ごとの強さの形")
        case .rhythm: L("音節の長さと速さ")
        }
    }

    /// What a tile shows instead of a number.
    static func waiting(_ s: PronunciationProfile.ElementScore, _ e: Element) -> String {
        if e == .vowel || (e == .consonant && s.count == 0) { return L("準備中") }
        return s.missing > 0 ? L("あと \(s.missing) 音節") : L("準備中")
    }

    static func change(_ delta: Int?) -> String? {
        guard let delta, delta != 0 else { return nil }
        return delta > 0 ? "▲\(delta)" : "▼\(-delta)"
    }

    // MARK: The hexagon

    private func hexagonCard(_ r: PronunciationProfile.Report) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(L("あなたの発音"))
                    .scaledFont(size: 17, weight: .heavy)
                    .foregroundStyle(Theme.foreground)
                Spacer()
                legend(color: Theme.primaryInk, dashed: false, label: L("今週"))
                legend(color: Theme.muted, dashed: true, label: L("先週"))
            }
            RadarHexagon(report: r)
                .frame(height: 300)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Self.summary(r))
            HStack(spacing: 8) {
                if let d = r.nativeDelta, d != 0 {
                    Text(d > 0 ? L("先週より +\(d)") : L("先週より −\(-d)"))
                        .scaledFont(size: 13, weight: .bold)
                        .foregroundStyle(d > 0 ? Theme.ok : Theme.destructive)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background((d > 0 ? Theme.ok : Theme.destructive).opacity(0.12), in: .capsule)
                }
                Text(L("6つの要素の総合・ネイティブにどれだけ近いか"))
                    .scaledFont(size: 12)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .coachCard()
    }

    private func legend(color: Color, dashed: Bool, label: String) -> some View {
        HStack(spacing: 4) {
            Capsule()
                .stroke(color, style: StrokeStyle(lineWidth: 2, dash: dashed ? [4, 3] : []))
                .frame(width: 14, height: 2)
            Text(label)
                .scaledFont(size: 12)
                .foregroundStyle(Theme.muted)
        }
    }

    static func summary(_ r: PronunciationProfile.Report) -> String {
        let parts = Element.allCases.map { e -> String in
            let s = r.score(e)
            return "\(name(e)) " + (s.value.map(String.init) ?? waiting(s, e))
        }
        let total = r.native.map { L("ネイティブ度 \($0)") } ?? ""
        return ([total] + parts).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    // MARK: Tiles

    private func tiles(_ r: PronunciationProfile.Report) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            ForEach(Element.allCases) { e in
                let s = r.score(e)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(Self.name(e))
                            .scaledFont(size: 14, weight: .bold)
                            .foregroundStyle(Theme.foreground)
                        Spacer()
                        if let c = Self.change(s.delta) {
                            Text(verbatim: c)
                                .scaledFont(size: 12, weight: .bold, monospacedDigit: true)
                                .foregroundStyle((s.delta ?? 0) > 0 ? Theme.ok : Theme.destructive)
                        }
                    }
                    if let v = s.value {
                        Text(verbatim: "\(v)")
                            .scaledFont(size: 26, weight: .heavy, monospacedDigit: true)
                            .foregroundStyle(Theme.foreground)
                    } else {
                        Text(Self.waiting(s, e))
                            .scaledFont(size: 15, weight: .semibold)
                            .foregroundStyle(Theme.muted)
                            .frame(minHeight: 31, alignment: .leading)
                    }
                    Text(Self.note(e)) // lang-ok: the app's own L() text, not the server's
                        .scaledFont(size: 11.5)
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
                .padding(12)
                .background(Theme.card, in: .rect(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.border, lineWidth: 1))
                .accessibilityElement(children: .combine)
            }
        }
    }

    // MARK: What rose, what next

    private func picksCard(_ r: PronunciationProfile.Report) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let e = r.mostImproved, let d = r.score(e).delta {
                pick(icon: "chart.line.uptrend.xyaxis", tint: Theme.ok, caption: L("今週いちばん伸びた"),
                     title: "\(Self.name(e)) +\(d)")
            }
            if r.mostImproved != nil, r.next != nil { Divider().overlay(Theme.border) }
            if let e = r.next, let v = r.score(e).value {
                pick(icon: "scope", tint: Theme.primaryInk, caption: L("次に伸ばすなら"), title: "\(Self.name(e)) \(v)")
            }
        }
        .coachCard()
    }

    private func pick(icon: String, tint: Color, caption: String, title: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 40, height: 40)
                .background(tint.opacity(0.12), in: .rect(cornerRadius: 12, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(caption)
                    .scaledFont(size: 12)
                    .foregroundStyle(Theme.muted)
                Text(verbatim: title)
                    .scaledFont(size: 16, weight: .bold)
                    .foregroundStyle(Theme.foreground)
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Over the weeks

    private func trendCard(_ points: [PronunciationProfile.Point]) -> some View {
        let shown = points.filter { $0.native != nil }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(L("ネイティブ度の推移"))
                    .scaledFont(size: 17, weight: .heavy)
                    .foregroundStyle(Theme.foreground)
                Spacer()
                Text(L("直近8週"))
                    .scaledFont(size: 12)
                    .foregroundStyle(Theme.muted)
            }
            if shown.isEmpty {
                Text(L("1週間に声調を8音節以上言うと、ここに線が出ます。"))
                    .scaledFont(size: 13)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Chart {
                    RuleMark(y: .value(L("ネイティブ"), PronunciationProfile.nativeLine))
                        .foregroundStyle(Theme.ok)
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                        .annotation(position: .bottom, alignment: .trailing) {
                            Text(L("ネイティブ 約\(PronunciationProfile.nativeLine)"))
                                .scaledFont(size: 10.5)
                                .foregroundStyle(Theme.ok)
                        }
                    ForEach(shown) { p in
                        LineMark(x: .value(L("週"), p.end), y: .value(L("ネイティブ度"), p.native ?? 0))
                            .foregroundStyle(Theme.primaryInk)
                            .interpolationMethod(.monotone)
                        PointMark(x: .value(L("週"), p.end), y: .value(L("ネイティブ度"), p.native ?? 0))
                            .foregroundStyle(Theme.primaryInk)
                    }
                }
                .chartYScale(domain: 40...100)
                .chartXAxis {
                    AxisMarks(values: .stride(by: .weekOfYear)) { _ in
                        AxisGridLine()
                        AxisValueLabel(format: .dateTime.month(.defaultDigits).day())
                    }
                }
                .frame(height: 170)
            }
        }
        .coachCard()
    }

    // MARK: Each tone

    private func toneCard(_ r: PronunciationProfile.Report) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("声調ごと"))
                .scaledFont(size: 17, weight: .heavy)
                .foregroundStyle(Theme.foreground)
            ForEach(1...4, id: \.self) { t in
                let s = r.tones[t] ?? PronunciationProfile.ElementScore(value: nil, count: 0, previous: nil)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(L("第\(t)声"))
                            .scaledFont(size: 14, weight: .bold)
                            .foregroundStyle(Theme.foreground)
                        Spacer()
                        Text(s.value.map { "\($0)" } ?? (s.missing > 0 ? L("あと \(s.missing) 音節") : "–"))
                            .scaledFont(size: 14, weight: .bold, monospacedDigit: true)
                            .foregroundStyle(s.value == nil ? Theme.muted : Theme.foreground)
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.surface2)
                            Capsule()
                                .fill(ProsodyChartView.color(s.value))
                                .frame(width: geo.size.width * Double(s.value ?? 0) / 100)
                            Rectangle()
                                .fill(Theme.ok)
                                .frame(width: 2, height: 16)
                                .offset(x: geo.size.width * Double(PronunciationProfile.nativeLine) / 100 - 1)
                        }
                    }
                    .frame(height: 10)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .coachCard()
    }
}

/// The hexagon itself: rings at 25/50/75/100, a spoke per element (dashed where it is not measured), last week's
/// shape dotted, this week's filled, the element names with their numbers, and ネイティブ度 in the middle. A shape
/// joins only the measured corners — an element without a number is never drawn as zero.
struct RadarHexagon: View {
    let report: PronunciationProfile.Report
    typealias Element = PronunciationProfile.Element

    var body: some View {
        GeometryReader { geo in
            let center = (x: Double(geo.size.width) / 2, y: Double(geo.size.height) / 2)
            let radius = Double(min(geo.size.width, geo.size.height)) / 2 - 44
            ZStack {
                Canvas { ctx, _ in
                    for ring in [0.25, 0.5, 0.75, 1.0] {
                        ctx.stroke(polygon(Element.allCases.map { ($0, 100 * ring) }, center: center, radius: radius),
                                   with: .color(Theme.border), lineWidth: 1)
                    }
                    for e in Element.allCases {
                        let p = PronunciationProfile.corner(e, radius: radius, center: center)
                        var spoke = Path()
                        spoke.move(to: CGPoint(x: center.x, y: center.y))
                        spoke.addLine(to: CGPoint(x: p.x, y: p.y))
                        let measured = report.score(e).value != nil
                        ctx.stroke(spoke, with: .color(Theme.border),
                                   style: StrokeStyle(lineWidth: 1, dash: measured ? [] : [4, 4]))
                    }
                    let before = Element.allCases.compactMap { e in report.score(e).previous.map { (e, Double($0)) } }
                    if before.count >= 3 {
                        ctx.stroke(polygon(before, center: center, radius: radius), with: .color(Theme.muted),
                                   style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
                    }
                    let now = Element.allCases.compactMap { e in report.score(e).value.map { (e, Double($0)) } }
                    if now.count >= 3 {
                        let shape = polygon(now, center: center, radius: radius)
                        ctx.fill(shape, with: .color(Theme.primaryInk.opacity(0.16)))
                        ctx.stroke(shape, with: .color(Theme.primaryInk), style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))
                    }
                    for (e, v) in now {
                        let p = PronunciationProfile.corner(e, radius: radius * v / 100, center: center)
                        ctx.fill(Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)),
                                 with: .color(Theme.primaryInk))
                    }
                }
                ForEach(Element.allCases) { e in
                    let p = PronunciationProfile.corner(e, radius: radius + 26, center: center)
                    let s = report.score(e)
                    VStack(spacing: 0) {
                        Text(PronunciationRadarView.name(e))
                            .scaledFont(size: 13, weight: .bold)
                            .foregroundStyle(Theme.foreground)
                        Text(s.value.map { "\($0)" } ?? PronunciationRadarView.waiting(s, e))
                            .scaledFont(size: s.value == nil ? 11 : 13, weight: .bold, monospacedDigit: true)
                            .foregroundStyle(s.value == nil ? Theme.muted : Theme.primaryInk)
                    }
                    .fixedSize()
                    .position(x: p.x, y: p.y)
                }
                VStack(spacing: 0) {
                    Text(L("ネイティブ度"))
                        .scaledFont(size: 12)
                        .foregroundStyle(Theme.muted)
                    Text(verbatim: report.native.map { "\($0)%" } ?? "–")
                        .scaledFont(size: 28, weight: .heavy, monospacedDigit: true)
                        .foregroundStyle(Theme.foreground)
                }
                .position(x: center.x, y: center.y)
            }
        }
    }

    /// The shape through the given corners, in the hexagon's order.
    private func polygon(_ points: [(Element, Double)], center: (x: Double, y: Double), radius: Double) -> Path {
        var path = Path()
        for (k, (e, v)) in points.enumerated() {
            let p = PronunciationProfile.corner(e, radius: radius * max(0, min(100, v)) / 100, center: center)
            if k == 0 { path.move(to: CGPoint(x: p.x, y: p.y)) } else { path.addLine(to: CGPoint(x: p.x, y: p.y)) }
        }
        path.closeSubpath()
        return path
    }
}
