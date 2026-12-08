import SwiftUI
import UIKit

/// A word's pitch next to the natives' (第6版, 2026-12-08): levels 1–5 with their lines (高い / 低い) and seconds along the
/// bottom (owner: 「音の波形を書くときは必ずグラフの横線を引いて」); the natives' range as a pale blue band where they
/// say each syllable; the learner's voice as a deep blue line on its real time; above each syllable its character and
/// ✓ 手本どおり or what is off. For the first thing to fix, the line to aim for — dashed, starting where the learner
/// started that syllable, as long as the natives say it and ending at their height (owner: 「長いまま上に上げる…
/// 短く曲線で長さも調整して」) — with one note numbered as the fix below. Under the chart, the natives' and the learner's
/// lengths, the part said too long pale. One blue, nothing moves.
struct WordPitchChart: View {
    /// Above a syllable: ✓ 手本どおり, or ! and what is off (nil: nothing).
    struct Head: Equatable {
        var ok: Bool
        var text: String
    }

    /// The line to aim for on one syllable and its note.
    struct Aim: Equatable {
        var syllable: Int
        var number: Int
        var lines: [String]
        /// Said too long (true) or too short (false); nil when the length was fine.
        var long: Bool?
    }

    let syllables: [WordTones.Syllable]
    let band: ProsodyBand?
    let take: [NormalizedSyllable]
    /// The learner's pitch as levels every 10 ms from the first voice.
    let trace: [Double?]
    let heads: [Head?]
    var aim: Aim? = nil
    var onNote: ((Int) -> Void)? = nil

    static let height: CGFloat = 310

    var body: some View {
        GeometryReader { geo in
            let plan = Plan(width: geo.size.width, chart: self)
            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in plan.draw(&ctx) }
                    .accessibilityElement()
                    .accessibilityLabel(L("声の高さのグラフ"))
                if let note = plan.note, let onNote {
                    Button { onNote(note.number) } label: {
                        Color.clear.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .frame(width: note.box.width + 12, height: note.box.height + 12)
                    .position(x: note.box.midX, y: note.box.midY)
                    .accessibilityLabel(L("直す所 \(note.number) へ"))
                }
            }
        }
        .frame(height: Self.height)
    }
}

/// Where everything goes for one width.
private struct Plan {
    struct Note {
        var number: Int
        var lines: [String]
        var target: CGPoint
        var box: CGRect
    }

    let chart: WordPitchChart
    let left: CGFloat = 28
    let right: CGFloat
    /// Level 5 and level 1.
    let top: CGFloat = 82
    let bottom: CGFloat = 218
    let laneModel: CGFloat = 258
    let laneYou: CGFloat = 290
    let tEnd: Double
    let ticks: [Double]
    let step: Double
    /// The line to aim for (seconds, levels) and where it ends.
    let aimPoints: [CGPoint]
    let aimEnd: Double?
    let note: Note?

    init(width: CGFloat, chart: WordPitchChart) {
        self.chart = chart
        right = max(width - 8, 120)
        let modelEnd = chart.band?.syllables.last?.end ?? 0
        let youEnd = max(chart.take.last?.end ?? 0, Double(chart.trace.count) * ProsodyAnalyzer.frameSeconds)
        var aimEnd: Double?
        if let aim = chart.aim, let s = chart.band?.syllables[safe: aim.syllable], let t = chart.take[safe: aim.syllable] {
            aimEnd = t.start + max(0.05, s.end - s.start)
        }
        let longest = max(0.4, modelEnd, youEnd, aimEnd ?? 0)
        let step: Double = longest <= 0.9 ? 0.2 : (longest <= 2.2 ? 0.5 : 1)
        let tEnd = (longest * 1.06 / step).rounded(.up) * step
        self.step = step
        self.tEnd = tEnd
        ticks = stride(from: 0, through: tEnd + step / 4, by: step).map { $0 }
        self.aimEnd = aimEnd

        // The line to aim for: the natives' shape, from where the learner started the syllable, as long as theirs.
        var points: [CGPoint] = []
        if let aim = chart.aim, let s = chart.band?.syllables[safe: aim.syllable], let t = chart.take[safe: aim.syllable],
           let end = aimEnd, s.levels.count > 1 {
            let n = s.levels.count
            points = s.levels.enumerated().map { k, level in
                let time = t.start + (end - t.start) * Double(k) / Double(n - 1)
                return CGPoint(x: Self.x(time, left: left, right: right, tEnd: tEnd),
                               y: Self.y(level, top: top, bottom: bottom))
            }
        }
        aimPoints = points

        // The note: under the line where the target is high, over it where low; the side with fewer marks under it.
        if let aim = chart.aim, let target = points.last {
            let big = UIFont.Weight.heavy, small = UIFont.Weight.semibold
            let w0 = ChartText.width(aim.lines.first ?? "", size: 13, weight: big)
            let w1 = aim.lines.count > 1 ? ChartText.width(aim.lines[1], size: 11, weight: small) : 0
            let h: CGFloat = aim.lines.count > 1 ? 44 : 32
            let bw = min(max(w0, w1) + 46, right - left - 4)
            let bx = min(max(target.x - bw * 0.65, left + 2), right - bw - 2)
            let below = CGRect(x: bx, y: bottom - h - 6, width: bw, height: h)
            let above = CGRect(x: bx, y: top + 4, width: bw, height: h)
            let marks = Self.marks(chart: chart, aim: points, left: left, right: right, top: top, bottom: bottom, tEnd: tEnd)
            func crowd(_ r: CGRect) -> Int {
                let pad = r.insetBy(dx: -3, dy: -3)
                return marks.filter { pad.contains($0) }.count
            }
            let highTarget = target.y < (top + bottom) / 2
            var box = highTarget ? below : above
            let other = highTarget ? above : below
            if crowd(box) > crowd(other) + 2 || box.insetBy(dx: 0, dy: -10).contains(target) { box = other }
            if box.insetBy(dx: 0, dy: -10).contains(target) { box = highTarget ? below : above }
            note = Note(number: aim.number, lines: aim.lines, target: target, box: box)
        } else {
            note = nil
        }
    }

    static func x(_ t: Double, left: CGFloat, right: CGFloat, tEnd: Double) -> CGFloat {
        left + (right - left) * CGFloat(max(0, t) / max(tEnd, 0.01))
    }

    static func y(_ level: Double, top: CGFloat, bottom: CGFloat) -> CGFloat {
        let v = min(max(level, 0.75), 5.25)
        return top + CGFloat(5 - v) * (bottom - top) / 4
    }

    func x(_ t: Double) -> CGFloat { Self.x(t, left: left, right: right, tEnd: tEnd) }
    func y(_ level: Double) -> CGFloat { Self.y(level, top: top, bottom: bottom) }

    /// Points of every line on the chart, to keep the note off them.
    static func marks(chart: WordPitchChart, aim: [CGPoint], left: CGFloat, right: CGFloat, top: CGFloat,
                      bottom: CGFloat, tEnd: Double) -> [CGPoint] {
        var out = aim
        let dt = ProsodyAnalyzer.frameSeconds
        for (k, v) in chart.trace.enumerated() where k % 2 == 0 {
            guard let v else { continue }
            out.append(CGPoint(x: x(Double(k) * dt, left: left, right: right, tEnd: tEnd), y: y(v, top: top, bottom: bottom)))
        }
        for s in chart.band?.syllables ?? [] {
            let times = ProsodyChartView.momentTimes(start: s.start, end: s.end, count: s.levels.count)
            for (k, t) in times.enumerated() {
                let px = x(t, left: left, right: right, tEnd: tEnd)
                out.append(CGPoint(x: px, y: y(s.levels[k] + s.halfWidth(k), top: top, bottom: bottom)))
                out.append(CGPoint(x: px, y: y(s.levels[k], top: top, bottom: bottom)))
                out.append(CGPoint(x: px, y: y(s.levels[k] - s.halfWidth(k), top: top, bottom: bottom)))
            }
        }
        return out
    }

    // MARK: - Drawing

    func draw(_ ctx: inout GraphicsContext) {
        grid(&ctx)
        heads(&ctx)
        bandArea(&ctx)
        if let end = aimEnd, chart.aim?.long != nil {
            var stop = Path()
            stop.move(to: CGPoint(x: x(end), y: y(5) - 4))
            stop.addLine(to: CGPoint(x: x(end), y: laneYou + 15))
            ctx.stroke(stop, with: .color(ResultStyle.accent.opacity(0.75)), style: StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
        }
        yourLine(&ctx)
        aimLine(&ctx)
        lanes(&ctx)
        if let note { drawNote(&ctx, note) }
    }

    private func text(_ ctx: inout GraphicsContext, _ s: String, size: CGFloat, weight: Font.Weight = .regular,
                      color: Color, at p: CGPoint, anchor: UnitPoint) {
        ctx.draw(ChartText.make(s, size: size, weight: weight, color: color), at: p, anchor: anchor)
    }

    private func grid(_ ctx: inout GraphicsContext) {
        for t in ticks {
            var line = Path()
            line.move(to: CGPoint(x: x(t), y: y(5)))
            line.addLine(to: CGPoint(x: x(t), y: bottom))
            ctx.stroke(line, with: .color(ResultStyle.grid.opacity(0.6)), lineWidth: 1)
        }
        for level in 1...5 {
            let yy = y(Double(level))
            var line = Path()
            line.move(to: CGPoint(x: left, y: yy))
            line.addLine(to: CGPoint(x: right, y: yy))
            ctx.stroke(line, with: .color(level == 1 ? ResultStyle.edge : ResultStyle.grid), lineWidth: 1)
            text(&ctx, "\(level)", size: 11, color: Theme.muted, at: CGPoint(x: left - 6, y: yy), anchor: .trailing)
        }
        text(&ctx, L("高い"), size: 10, color: Theme.muted, at: CGPoint(x: left - 6, y: y(5) - 12), anchor: .trailing)
        text(&ctx, L("低い"), size: 10, color: Theme.muted, at: CGPoint(x: left - 6, y: bottom + 12), anchor: .trailing)
        for (i, t) in ticks.enumerated() {
            let last = i == ticks.count - 1
            let value = String(format: step < 1 ? "%.1f" : "%.0f", t)
            let label = last ? L("\(value)秒") : value
            text(&ctx, label, size: 10.5, color: Theme.muted, at: CGPoint(x: x(t), y: bottom + 12),
                 anchor: last ? .trailing : .center)
        }
    }

    /// Where each syllable is drawn across: from the earlier start to the later end of the natives' and the learner's.
    private func span(_ i: Int) -> (Double, Double)? {
        let m = chart.band?.syllables[safe: i], t = chart.take[safe: i]
        let starts = [m?.start, t?.start].compactMap { $0 }, ends = [m?.end, t?.end].compactMap { $0 }
        guard let a = starts.min(), let b = ends.max() else { return nil }
        return (a, b)
    }

    private func heads(_ ctx: inout GraphicsContext) {
        let n = chart.syllables.count
        // The lines between syllables, halfway between one's end and the next one's start.
        var cuts: [CGFloat] = []
        for i in 0..<max(0, n - 1) {
            guard let a = span(i), let b = span(i + 1) else { continue }
            let cx = (x(a.1) + x(b.0)) / 2
            cuts.append(cx)
            var line = Path()
            line.move(to: CGPoint(x: cx, y: 28))
            line.addLine(to: CGPoint(x: cx, y: bottom))
            ctx.stroke(line, with: .color(ResultStyle.edge.opacity(0.8)), lineWidth: 1)
        }
        for (i, s) in chart.syllables.enumerated() {
            guard let sp = span(i) else { continue }
            let cx = (x(sp.0) + x(sp.1)) / 2
            let lo = i > 0 && i - 1 < cuts.count ? cuts[i - 1] : left
            let hi = i < cuts.count ? cuts[i] : right
            let room = max(24, min(cx - lo, hi - cx) * 2 - 6)
            let head = chart.heads[safe: i] ?? nil
            let char = ctx.resolve(ChartText.make(s.char, size: 18, weight: .semibold,
                                                  color: head?.ok == false ? ResultStyle.text : Theme.foreground))
            let pinyin = ctx.resolve(ChartText.make(s.pinyin, size: 11.5, color: Theme.muted))
            let cw = char.measure(in: CGSize(width: 200, height: 40)).width
            let pw = pinyin.measure(in: CGSize(width: 200, height: 40)).width
            let both = cw + 5 + pw <= room
            let startX = cx - (both ? cw + 5 + pw : cw) / 2
            ctx.draw(char, at: CGPoint(x: startX, y: 40), anchor: .leading)
            if both { ctx.draw(pinyin, at: CGPoint(x: startX + cw + 5, y: 42), anchor: .leading) }
            guard let head else { continue }
            let colour = head.ok ? ResultStyle.check : ResultStyle.text
            let label = ctx.resolve(ChartText.make(head.text, size: 10.5, weight: .semibold, color: colour))
            let lw = label.measure(in: CGSize(width: 300, height: 30)).width
            let withText = 11 + 4 + lw <= room
            let ix = withText ? cx - (11 + 4 + lw) / 2 + 5.5 : cx
            let iy: CGFloat = 61
            let dot = Path(ellipseIn: CGRect(x: ix - 5.5, y: iy - 5.5, width: 11, height: 11))
            ctx.fill(dot, with: .color(head.ok ? ResultStyle.checkDot : ResultStyle.accent))
            var mark = Path()
            if head.ok {
                mark.move(to: CGPoint(x: ix - 2.6, y: iy + 0.2))
                mark.addLine(to: CGPoint(x: ix - 0.7, y: iy + 2.1))
                mark.addLine(to: CGPoint(x: ix + 2.6, y: iy - 1.5))
            } else {
                mark.move(to: CGPoint(x: ix, y: iy - 3))
                mark.addLine(to: CGPoint(x: ix, y: iy + 0.3))
                mark.move(to: CGPoint(x: ix, y: iy + 2.7))
                mark.addLine(to: CGPoint(x: ix, y: iy + 2.9))
            }
            ctx.stroke(mark, with: .color(.white), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            if withText { ctx.draw(label, at: CGPoint(x: ix + 9.5, y: iy), anchor: .leading) }
        }
    }

    private func bandArea(_ ctx: inout GraphicsContext) {
        for s in chart.band?.syllables ?? [] where s.end - s.start > 0.005 && s.levels.count > 1 {
            let times = ProsodyChartView.momentTimes(start: s.start, end: s.end, count: s.levels.count)
            let upper = times.indices.map { CGPoint(x: x(times[$0]), y: y(s.levels[$0] + s.halfWidth($0))) }
            let lower = times.indices.map { CGPoint(x: x(times[$0]), y: y(s.levels[$0] - s.halfWidth($0))) }
            var area = ProsodyChartView.smooth(upper)
            if let first = lower.last { area.addLine(to: first) }
            ProsodyChartView.append(lower.reversed(), to: &area)
            area.closeSubpath()
            ctx.fill(area, with: .color(ResultStyle.band))
        }
    }

    private func yourLine(_ ctx: inout GraphicsContext) {
        let dt = ProsodyAnalyzer.frameSeconds
        var run: [CGPoint] = []
        func flush() {
            if run.count > 1 {
                ctx.stroke(ProsodyChartView.smooth(run), with: .color(ResultStyle.you),
                           style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            }
            run.removeAll()
        }
        for (k, v) in chart.trace.enumerated() {
            guard let v else { flush(); continue }
            run.append(CGPoint(x: x(Double(k) * dt), y: y(v)))
        }
        flush()
        // A dot where each syllable's voice ends.
        for s in chart.take {
            let last = min(chart.trace.count - 1, Int((s.end / dt).rounded()))
            guard last >= 0 else { continue }
            let first = max(0, Int((s.start / dt).rounded()))
            guard first <= last, let k = (first...last).last(where: { chart.trace[$0] != nil }), let v = chart.trace[k]
            else { continue }
            let p = CGPoint(x: x(Double(k) * dt), y: y(v))
            let dot = Path(ellipseIn: CGRect(x: p.x - 4.6, y: p.y - 4.6, width: 9.2, height: 9.2))
            ctx.fill(dot, with: .color(ResultStyle.you))
            ctx.stroke(dot, with: .color(Theme.card), lineWidth: 2)
        }
    }

    private func aimLine(_ ctx: inout GraphicsContext) {
        guard aimPoints.count > 1, let e = aimPoints.last else { return }
        ctx.stroke(ProsodyChartView.smooth(aimPoints), with: .color(ResultStyle.accent),
                   style: StrokeStyle(lineWidth: 2.6, lineCap: .round, dash: [6, 4]))
        let b = aimPoints[aimPoints.count - 2]
        let angle = atan2(Double(e.y - b.y), Double(e.x - b.x))
        func wing(_ q: Double) -> CGPoint {
            CGPoint(x: e.x - 10 * CGFloat(cos(angle + q)), y: e.y - 10 * CGFloat(sin(angle + q)))
        }
        var head = Path()
        head.move(to: wing(0.5))
        head.addLine(to: e)
        head.addLine(to: wing(-0.5))
        ctx.stroke(head, with: .color(ResultStyle.accent), style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
    }

    private func bar(_ ctx: inout GraphicsContext, from a: Double, to b: Double, row: CGFloat, fill: Color,
                     char: String? = nil) {
        let rect = CGRect(x: x(a), y: row, width: max(4, x(b) - x(a) - 2), height: 14)
        ctx.fill(Path(roundedRect: rect, cornerRadius: 7, style: .continuous), with: .color(fill))
        if let char, rect.width >= 14 {
            text(&ctx, char, size: 10.5, weight: .bold, color: .white, at: CGPoint(x: rect.midX, y: rect.midY), anchor: .center)
        }
    }

    private func laneLabel(_ ctx: inout GraphicsContext, _ name: String, seconds: Double, row: CGFloat) {
        let label = ctx.resolve(ChartText.make(name, size: 11, color: Theme.muted))
        let w = label.measure(in: CGSize(width: 200, height: 30)).width
        let value = L("\(String(format: "%.2f", seconds))秒")
        ctx.draw(label, at: CGPoint(x: left, y: row - 9), anchor: .leading)
        text(&ctx, value, size: 11, weight: .bold, color: Theme.foreground, at: CGPoint(x: left + w + 4, y: row - 9),
             anchor: .leading)
    }

    private func lanes(_ ctx: inout GraphicsContext) {
        if let band = chart.band, let first = band.syllables.first, let last = band.syllables.last {
            laneLabel(&ctx, L("手本"), seconds: last.end - first.start, row: laneModel)
            for (i, s) in band.syllables.enumerated() {
                bar(&ctx, from: s.start, to: s.end, row: laneModel, fill: ResultStyle.model, char: chart.syllables[safe: i]?.char)
            }
        }
        guard !chart.take.isEmpty else { return }
        laneLabel(&ctx, L("あなた"), seconds: NormalizedSyllable.wordDuration(chart.take), row: laneYou)
        for (i, s) in chart.take.enumerated() {
            let char = chart.syllables[safe: i]?.char
            guard let aim = chart.aim, aim.syllable == i, let end = aimEnd, let long = aim.long else {
                bar(&ctx, from: s.start, to: s.end, row: laneYou, fill: ResultStyle.you, char: char)
                continue
            }
            if long, s.end > end {
                bar(&ctx, from: end, to: s.end, row: laneYou, fill: ResultStyle.pale)
                bar(&ctx, from: s.start, to: end, row: laneYou, fill: ResultStyle.you, char: char)
                mark(&ctx, L("長い"), from: end, to: s.end)
            } else if !long, s.end < end {
                bar(&ctx, from: s.start, to: s.end, row: laneYou, fill: ResultStyle.you, char: char)
                let rect = CGRect(x: x(s.end), y: laneYou, width: max(4, x(end) - x(s.end) - 2), height: 14)
                ctx.stroke(Path(roundedRect: rect, cornerRadius: 7, style: .continuous), with: .color(ResultStyle.accent),
                           style: StrokeStyle(lineWidth: 1.2, dash: [3, 2]))
                mark(&ctx, L("短い"), from: s.end, to: end)
            } else {
                bar(&ctx, from: s.start, to: s.end, row: laneYou, fill: ResultStyle.you, char: char)
            }
        }
    }

    /// 長い / 短い in the part over or under: inside it when it fits, else just after it.
    private func mark(_ ctx: inout GraphicsContext, _ s: String, from a: Double, to b: Double) {
        let label = ctx.resolve(ChartText.make(s, size: 10, weight: .bold, color: ResultStyle.text))
        let w = label.measure(in: CGSize(width: 200, height: 30)).width
        if x(b) - x(a) >= w + 8 {
            ctx.draw(label, at: CGPoint(x: (x(a) + x(b)) / 2, y: laneYou + 7), anchor: .center)
        } else {
            ctx.draw(label, at: CGPoint(x: x(b) + 4, y: laneYou + 7), anchor: .leading)
        }
    }

    private func drawNote(_ ctx: inout GraphicsContext, _ note: Note) {
        let box = note.box, t = note.target
        let above = box.maxY < t.y
        var stem = Path()
        stem.move(to: CGPoint(x: t.x, y: above ? box.maxY : box.minY))
        stem.addLine(to: CGPoint(x: t.x, y: t.y + (above ? -7 : 7)))
        ctx.stroke(stem, with: .color(ResultStyle.accent), lineWidth: 1.6)
        let ring = Path(ellipseIn: CGRect(x: t.x - 5.5, y: t.y - 5.5, width: 11, height: 11))
        ctx.fill(ring, with: .color(Theme.card))
        ctx.stroke(ring, with: .color(ResultStyle.accent), lineWidth: 2.4)
        ctx.fill(Path(roundedRect: box, cornerRadius: box.height / 2, style: .continuous), with: .color(ResultStyle.accent))
        let badge = Path(ellipseIn: CGRect(x: box.minX + 8, y: box.minY + 7, width: 18, height: 18))
        ctx.fill(badge, with: .color(.white))
        text(&ctx, "\(note.number)", size: 11.5, weight: .heavy, color: ResultStyle.accent,
             at: CGPoint(x: box.minX + 17, y: box.minY + 16), anchor: .center)
        if let first = note.lines.first {
            text(&ctx, first, size: 13, weight: .heavy, color: .white, at: CGPoint(x: box.minX + 33, y: box.minY + 16),
                 anchor: .leading)
        }
        if note.lines.count > 1 {
            text(&ctx, note.lines[1], size: 11, weight: .semibold, color: .white.opacity(0.9),
                 at: CGPoint(x: box.minX + 33, y: box.minY + 32), anchor: .leading)
        }
    }
}
