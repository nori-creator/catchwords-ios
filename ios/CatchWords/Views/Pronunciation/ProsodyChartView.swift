import SwiftUI

/// The coach's pitch chart, on real time (owner 2026-11-29: 「私のした発音とネイティブの発音の波形が一致するように…長さとか
/// 足りないとか分かりづらくなる」). Across: seconds from the first voice — the natives' and the learner's both start at 0,
/// so a word said longer runs past the natives' end, and the line drawn while speaking is the very line that is scored
/// (the same cleaned pitch track). Up: each speaker's own 1…5 scale. The blue band is the natives' range for each
/// syllable where they say it (mean ± spread of their recordings), the dashed line its middle; the learner's line is
/// blue while speaking, then green inside the range, yellow close, red off. Under the chart, two time lines: 手本 (the
/// natives' syllables) and あなた (the learner's), on the same seconds.
struct ProsodyChartView: View {
    let syllables: [WordTones.Syllable]
    let band: ProsodyBand?
    /// The learner's syllables after a try: where each is in time, and with `totals` its colour.
    var take: [NormalizedSyllable]? = nil
    /// Each syllable's score.
    var totals: [Int]? = nil
    /// The learner's pitch as levels, one value per 10 ms from their first voice (nil = no voice). While speaking:
    /// everything heard so far.
    var trace: [Double?]? = nil
    /// Speaking now: the line is drawn in the recording colour and the learner's time line grows with it.
    var recording = false
    var height: CGFloat = 250

    private static let rows: CGFloat = 62
    private static let axis: CGFloat = 46
    private static let step = ProsodyAnalyzer.frameSeconds

    var body: some View {
        Canvas { ctx, size in
            draw(&ctx, size: size)
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel(L("声の高さのグラフ"))
    }

    /// From the recorder's pitch (semitones from the start of the recording) to the chart's trace: from the first voice,
    /// on the speaker's scale.
    static func trace(_ semitones: [Double?], range: SpeakerRange?, from onset: Int? = nil) -> [Double?] {
        guard let start = onset ?? semitones.firstIndex(where: { $0 != nil }), start < semitones.count else { return [] }
        return semitones[start...].map { v in v.map { range?.level($0) ?? 3 } }
    }

    static func color(_ total: Int?) -> Color {
        guard let total else { return Theme.primaryInk }
        if total >= ProsodyScore.good { return Theme.ok }
        if total >= ProsodyScore.close { return Theme.gold }
        return Theme.destructive
    }

    // MARK: - Drawing

    private func draw(_ ctx: inout GraphicsContext, size: CGSize) {
        let plot = CGRect(x: Self.axis, y: 6, width: size.width - Self.axis - 6, height: size.height - Self.rows - 6)
        let nativeEnd = band?.syllables.last?.end ?? 0
        let traceEnd = Double(trace?.count ?? 0) * Self.step
        let learnerEnd = take?.last?.end ?? (recording ? traceEnd : 0)
        // Room after the longer of the two for its length in seconds.
        let tEnd = max(0.5, max(nativeEnd, learnerEnd) * 1.22)
        func x(_ t: Double) -> CGFloat { plot.minX + plot.width * CGFloat(max(0, t) / tEnd) }
        func y(_ level: Double) -> CGFloat {
            let v = min(max(level, 0.5), 5.5)
            return plot.maxY - CGFloat((v - 0.5) / 5) * plot.height
        }

        // The five levels.
        for level in 1...5 {
            let yy = y(Double(level))
            var line = Path()
            line.move(to: CGPoint(x: plot.minX, y: yy))
            line.addLine(to: CGPoint(x: plot.maxX, y: yy))
            ctx.stroke(line, with: .color(Theme.border), style: StrokeStyle(lineWidth: 1, dash: level == 3 ? [] : [3, 4]))
            ctx.draw(Text(verbatim: "\(level)").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.muted),
                     at: CGPoint(x: plot.minX - 9, y: yy), anchor: .center)
        }

        // The natives' band where they say each syllable, then its middle.
        if let band {
            for s in band.syllables where s.end - s.start > 0.005 {
                let times = Self.momentTimes(start: s.start, end: s.end, count: s.levels.count)
                let upper: [CGPoint] = times.indices.map { (k: Int) -> CGPoint in
                    CGPoint(x: x(times[k]), y: y(s.levels[k] + s.halfWidth(k)))
                }
                let lower: [CGPoint] = times.indices.map { (k: Int) -> CGPoint in
                    CGPoint(x: x(times[k]), y: y(s.levels[k] - s.halfWidth(k)))
                }
                var area = Self.smooth(upper)
                if let first = lower.last { area.addLine(to: first) }
                Self.append(lower.reversed(), to: &area)
                area.closeSubpath()
                ctx.fill(area, with: .color(Theme.primary.opacity(0.16)))
                let centre: [CGPoint] = times.indices.map { (k: Int) -> CGPoint in CGPoint(x: x(times[k]), y: y(s.levels[k])) }
                let middle = Self.smooth(centre)
                ctx.stroke(middle, with: .color(Theme.primary.opacity(0.6)),
                           style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [5, 5]))
            }
        }

        // The learner's line: every 10 ms of their voice, coloured by the syllable it belongs to.
        if let trace, !trace.isEmpty {
            let spans: [(Double, Double)] = (take ?? []).map { ($0.start, $0.end) }
            let half: Double = Self.step / 2
            func colour(_ t: Double) -> Color {
                if recording { return Theme.primaryInk }
                let inside: ((Double, Double)) -> Bool = { span in t >= span.0 - half && t <= span.1 + half }
                guard let i = spans.firstIndex(where: inside) else { return Theme.muted.opacity(0.6) }
                return Self.color(totals?[safe: i])
            }
            var run: [CGPoint] = []
            var runColour = Theme.primaryInk
            func flush() {
                if run.count > 1 {
                    ctx.stroke(Self.smooth(run), with: .color(runColour),
                               style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                }
                run.removeAll()
            }
            for (k, v) in trace.enumerated() {
                let t = Double(k) * Self.step
                guard let v else { flush(); continue }
                let c = colour(t)
                let point = CGPoint(x: x(t), y: y(v))
                if !run.isEmpty, c != runColour {
                    let last = run.last
                    run.append(point)
                    flush()
                    if let last { run.append(last) }
                }
                runColour = c
                run.append(point)
            }
            flush()
            if !recording, let lastVoice = trace.lastIndex(where: { $0 != nil }), let v = trace[lastVoice] {
                let p = CGPoint(x: x(Double(lastVoice) * Self.step), y: y(v))
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)), with: .color(colour(Double(lastVoice) * Self.step)))
            }
        }

        // Two time lines on the same seconds: the natives' syllables, then the learner's.
        let rowHeight: CGFloat = 22
        let nativeRow = CGRect(x: plot.minX, y: plot.maxY + 8, width: plot.width, height: rowHeight)
        let learnerRow = nativeRow.offsetBy(dx: 0, dy: rowHeight + 6)
        label(&ctx, L("手本"), row: nativeRow)
        label(&ctx, L("あなた"), row: learnerRow)
        if let band {
            for (i, s) in band.syllables.enumerated() {
                segment(&ctx, from: x(s.start), to: x(s.end), row: nativeRow, fill: Theme.primary.opacity(0.18),
                        text: syllables[safe: i]?.char, ink: Theme.primaryInk)
            }
            seconds(&ctx, nativeEnd, at: x(nativeEnd), row: nativeRow)
        }
        if let take, !recording {
            for (i, s) in take.enumerated() {
                segment(&ctx, from: x(s.start), to: x(s.end), row: learnerRow,
                        fill: Self.color(totals?[safe: i]).opacity(0.22), text: syllables[safe: i]?.char, ink: Theme.foreground)
            }
            seconds(&ctx, learnerEnd, at: x(learnerEnd), row: learnerRow)
        } else if recording, traceEnd > 0 {
            segment(&ctx, from: x(0), to: x(traceEnd), row: learnerRow, fill: Theme.primaryInk.opacity(0.16), text: nil,
                    ink: Theme.foreground)
            seconds(&ctx, traceEnd, at: x(traceEnd), row: learnerRow)
        }
    }

    /// The seconds of a syllable's measured moments: 5 %, 15 %, … 95 % of where it is voiced (`ProsodyAnalyzer.resample`).
    static func momentTimes(start: Double, end: Double, count: Int) -> [Double] {
        let length = end - start
        let last = Double(max(1, count - 1))
        return (0..<count).map { k -> Double in
            let fraction: Double = 0.05 + 0.9 * Double(k) / last
            return start + fraction * length
        }
    }

    private func label(_ ctx: inout GraphicsContext, _ text: String, row: CGRect) {
        ctx.draw(Text(verbatim: text).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.muted),
                 at: CGPoint(x: row.minX - 6, y: row.midY), anchor: .trailing)
    }

    private func segment(_ ctx: inout GraphicsContext, from a: CGFloat, to b: CGFloat, row: CGRect, fill: Color,
                         text: String?, ink: Color) {
        let rect = CGRect(x: a, y: row.minY, width: max(4, b - a), height: row.height)
        ctx.fill(Path(roundedRect: rect, cornerRadius: 6, style: .continuous), with: .color(fill))
        if let text, rect.width >= 16 {
            ctx.draw(Text(verbatim: text).font(.system(size: 13, weight: .bold)).foregroundStyle(ink),
                     at: CGPoint(x: rect.midX, y: rect.midY), anchor: .center)
        }
    }

    private func seconds(_ ctx: inout GraphicsContext, _ value: Double, at end: CGFloat, row: CGRect) {
        let text = L("\(String(format: "%.2f", value))秒")
        ctx.draw(Text(verbatim: text).font(.system(size: 11, weight: .semibold).monospacedDigit()).foregroundStyle(Theme.muted),
                 at: CGPoint(x: end + 5, y: row.midY), anchor: .leading)
    }

    // MARK: - Smooth lines (Catmull–Rom through every point)

    static func smooth(_ points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        append(points, to: &path)
        return path
    }

    /// Continues `path` (already at `points[0]`) through the rest of the points.
    static func append(_ points: [CGPoint], to path: inout Path) {
        guard points.count > 1 else { return }
        for i in 0..<(points.count - 1) {
            let p0 = points[max(0, i - 1)], p1 = points[i], p2 = points[i + 1], p3 = points[min(points.count - 1, i + 2)]
            let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
            let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
            path.addCurve(to: p2, control1: c1, control2: c2)
        }
    }
}
