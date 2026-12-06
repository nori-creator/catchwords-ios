import SwiftUI

/// 図で見る: the grammar point's diagram, drawn by the app (an image AI miscounts and turns arrows round; these are
/// exact). Five kinds — a time line (自…至今), two lanes at once (一面…一面), a scale (有…的必要), the expected way shut and
/// the actual way going the other way (不但不…反而), A becoming B (將A列為B). Laid out on a 335-wide plane (the 第16版
/// page's numbers) and scaled to the card's width. The diagram is built in four beats when it comes on screen — what the
/// sentence starts from, the line or bar, the turn, the result — so the eye follows the pattern's order; with Reduce
/// Motion it is simply there. The heading above it carries the caption (it is not repeated inside).
struct GrammarDiagramView: View {
    let diagram: GrammarDiagram
    /// True when the diagram's screen is the one showing: the beats play then (once).
    var play: Bool = true
    /// The drill's cue on its blue screen: white lines and words.
    var onBlue: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var on = false
    @State private var pulse = false

    private static let plane: CGFloat = 335

    var body: some View {
        let h = height
        GeometryReader { geo in
            let s = geo.size.width / Self.plane
            canvas
                .frame(width: Self.plane, height: h)
                .scaleEffect(s, anchor: .topLeading)
                .frame(width: geo.size.width, height: h * s, alignment: .topLeading)
        }
        .aspectRatio(Self.plane / h, contentMode: .fit)
        .frame(maxWidth: 440)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .taiwanGlyphs()
        .onAppear { if play { start() } }
        .onChange(of: play) { _, now in if now { start() } }
    }

    private func start() {
        guard !on else { return }
        if reduceMotion {
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { on = true }
        } else {
            on = true
            withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true).delay(2)) { pulse = true }
        }
    }

    private var height: CGFloat {
        switch diagram.kind {
        case .timeline: 212
        case .lanes: 196
        case .scale: 150
        case .fork: 252
        case .becomes: 204
        }
    }

    private var accessibilityText: String {
        var words: [String] = [diagram.caption]
        if let s = diagram.start { words.append(s.zh) }
        if let s = diagram.span { words.append(s) }
        if let e = diagram.end { words.append(e.zh) }
        words += (diagram.rows ?? []).map { "\($0.tag) \($0.zh)" }
        words += (diagram.steps ?? []).map(\.zh)
        if let e = diagram.expected { words.append("\(e.tag) \(e.zh)") }
        if let a = diagram.actual { words.append("\(a.tag) \(a.zh)") }
        return words.joined(separator: ", ")
    }

    // MARK: colours

    private var acc: Color { onBlue ? .white : Theme.primary }
    private var accInk: Color { onBlue ? .white : Theme.primaryInk }
    private var ink: Color { onBlue ? .white : Theme.foreground }
    private var mut: Color { onBlue ? .white.opacity(0.72) : Theme.muted }
    private var line: Color { onBlue ? .white.opacity(0.38) : Theme.border }
    private var soft: Color { onBlue ? .white.opacity(0.16) : Theme.inset }
    private var soft2: Color { onBlue ? .white.opacity(0.16) : Theme.surface2 }
    private var slot: Color { onBlue ? .white.opacity(0.6) : StudyColor.slot }
    private var card: Color { onBlue ? Theme.primaryDeep : Theme.card }
    private var onAcc: Color { onBlue ? Theme.primaryDeep : .white }
    private var ng: Color { onBlue ? .white : Theme.destructive }
    private var ngBg: Color { onBlue ? .white.opacity(0.16) : StudyColor.ngBg }

    @ViewBuilder
    private var canvas: some View {
        switch diagram.kind {
        case .timeline: timeline
        case .lanes: lanes
        case .scale: scale
        case .fork: fork
        case .becomes: becomes
        }
    }

    // MARK: the beats (the page's a1…a4, grow, draw, pop)

    private static let beats: [Double] = [0.15, 0.75, 1.5, 2.2]

    private func beat(_ n: Int, _ v: some View) -> some View {
        v.opacity(on ? 1 : 0)
            .offset(y: on ? 0 : 4)
            .animation(.easeOut(duration: 0.45).delay(Self.beats[n - 1]), value: on)
    }

    private func pop(_ delay: Double, _ v: some View) -> some View {
        v.scaleEffect(on ? 1 : 0.01)
            .animation(.spring(response: 0.42, dampingFraction: 0.58).delay(delay), value: on)
    }

    /// A stroke drawn from its start.
    private func draw(_ color: Color, width: CGFloat, dash: [CGFloat] = [], delay: Double = 0.6,
                      _ build: @escaping (inout Path) -> Void) -> some View {
        Path { p in build(&p) }
            .trim(from: 0, to: on ? 1 : 0)
            .stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round, dash: dash))
            .animation(.timingCurve(0.4, 0.1, 0.2, 1, duration: 1.1).delay(delay), value: on)
    }

    /// A bar that grows from its left end.
    private func grow(_ v: some View, delay: Double = 0.6) -> some View {
        v.scaleEffect(x: on ? 1 : 0.001, anchor: .leading)
            .animation(.timingCurve(0.3, 0.7, 0.2, 1, duration: 1.25).delay(delay), value: on)
    }

    // MARK: pieces

    private func label(_ s: String, _ size: CGFloat, _ weight: Font.Weight = .semibold, _ color: Color) -> some View {
        Text(s).font(.system(size: size, weight: weight)).foregroundStyle(color).lineLimit(1).fixedSize()
    }

    /// A word on a rounded plate (the page's `pill`): at least `min` wide, 26 more than the word.
    private func pill(_ s: String, size: CGFloat = 16, height: CGFloat = 36, min: CGFloat = 56, radius: CGFloat = 12,
                      fill: Color, ink: Color, stroke: Color? = nil, dashed: Bool = false) -> some View {
        label(s, size, .bold, ink)
            .frame(minWidth: max(min, CGFloat(s.count) * size * 1.02 + 26), minHeight: height)
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(fill))
            .overlay {
                if let stroke {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(stroke, style: StrokeStyle(lineWidth: 2, dash: dashed ? [6, 5] : []))
                }
            }
    }

    private func stroke(_ color: Color, width: CGFloat = 2, dash: [CGFloat] = [], _ build: @escaping (inout Path) -> Void) -> some View {
        Path { p in build(&p) }
            .stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round, dash: dash))
    }

    private func chevron(at tip: CGPoint, color: Color, width: CGFloat) -> some View {
        stroke(color, width: width) { p in
            p.move(to: CGPoint(x: tip.x - 10, y: tip.y - 8))
            p.addLine(to: tip)
            p.addLine(to: CGPoint(x: tip.x - 10, y: tip.y + 8))
        }
    }

    // MARK: 1 · 自…至今 — a start, a bar that runs to now

    private var timeline: some View {
        let y: CGFloat = 132, x0: CGFloat = 58, x1: CGFloat = 286
        return ZStack(alignment: .topLeading) {
            stroke(line, width: 3, dash: [2, 7]) { p in p.move(to: CGPoint(x: 14, y: y)); p.addLine(to: CGPoint(x: x0 - 12, y: y)) }
            stroke(line, width: 3) { p in p.move(to: CGPoint(x: x0, y: y)); p.addLine(to: CGPoint(x: 322, y: y)) }
            grow(Capsule().fill(acc).frame(width: x1 - x0, height: 16))
                .position(x: (x0 + x1) / 2, y: y)
            pop(0.35, Circle().fill(card).overlay(Circle().strokeBorder(acc, lineWidth: 4)).frame(width: 22, height: 22))
                .position(x: x0, y: y)
            Circle().fill(acc).frame(width: 40, height: 40)
                .opacity(on ? (pulse ? 0.65 : 0.25) : 0)
                .position(x: x1, y: y)
            pop(1.8, Circle().fill(acc).frame(width: 26, height: 26).overlay(Circle().fill(card).frame(width: 10, height: 10)))
                .position(x: x1, y: y)
            if let start = diagram.start {
                beat(1, ZStack(alignment: .topLeading) {
                    stroke(slot, dash: [3, 4]) { p in p.move(to: CGPoint(x: x0, y: 72)); p.addLine(to: CGPoint(x: x0, y: y - 16)) }
                    pill(start.zh, size: 17, fill: soft, ink: accInk).position(x: x0 + 8, y: 52)
                    if let note = start.note, !note.isEmpty { label(note, 14, .semibold, mut).position(x: x0, y: y + 32) }
                })
            }
            if let end = diagram.end {
                beat(3, ZStack(alignment: .topLeading) {
                    stroke(acc, dash: [3, 4]) { p in p.move(to: CGPoint(x: x1, y: 72)); p.addLine(to: CGPoint(x: x1, y: y - 18)) }
                    pill(end.zh, size: 17, fill: acc, ink: onAcc).position(x: x1 - 8, y: 52)
                    if let note = end.note, !note.isEmpty { label(note, 14, .bold, accInk).position(x: x1, y: y + 32) }
                })
            }
            if let span = diagram.span {
                beat(2, label(span, 16, .bold, ink)).position(x: (x0 + x1) / 2, y: y - 30)
            }
            // A brace under the bar: the whole stretch is one span.
            beat(4, stroke(slot) { p in
                let half = (x1 - x0) / 2
                p.move(to: CGPoint(x: x0 + 4, y: y + 58))
                p.addQuadCurve(to: CGPoint(x: x0 + 14, y: y + 68), control: CGPoint(x: x0 + 4, y: y + 68))
                p.addLine(to: CGPoint(x: x0 + half - 6, y: y + 68))
                p.addQuadCurve(to: CGPoint(x: x0 + half + 4, y: y + 76), control: CGPoint(x: x0 + half + 2, y: y + 68))
                p.addQuadCurve(to: CGPoint(x: x0 + half + 14, y: y + 68), control: CGPoint(x: x0 + half + 6, y: y + 68))
                p.addLine(to: CGPoint(x: x1 - 6, y: y + 68))
                p.addQuadCurve(to: CGPoint(x: x1 + 4, y: y + 58), control: CGPoint(x: x1 + 4, y: y + 68))
            })
        }
    }

    // MARK: 2 · 一面A一面B — one person, two lanes over the same time

    private var lanes: some View {
        let rows = Array((diagram.rows ?? []).prefix(2))
        return ZStack(alignment: .topLeading) {
            beat(1, ZStack {
                Circle().fill(soft).frame(width: 52, height: 52)
                Image(systemName: "person.fill").font(.system(size: 24, weight: .semibold)).foregroundStyle(accInk)
            })
            .position(x: 36, y: 104)
            if let who = diagram.who { beat(1, label(who, 15, .semibold, mut)).position(x: 36, y: 146) }
            ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                let y: CGFloat = i == 0 ? 72 : 132
                draw(slot, width: 2, delay: 0.4 + Double(i) * 0.05) { p in
                    p.move(to: CGPoint(x: 62, y: 104))
                    p.addCurve(to: CGPoint(x: 82, y: y), control1: CGPoint(x: 72, y: 104), control2: CGPoint(x: 70, y: y))
                }
                grow(Capsule().fill(soft).frame(width: 238, height: 44), delay: 0.7 + Double(i) * 0.08)
                    .position(x: 84 + 119, y: y)
                beat(2, HStack(spacing: 10) {
                    pill(row.tag, size: 14, height: 28, min: 48, radius: 14, fill: acc, ink: onAcc)
                    label(row.zh, 17, .bold, ink)
                })
                .frame(width: 238, alignment: .leading)
                .padding(.leading, 8)
                .position(x: 84 + 119 + 4, y: y)
            }
            beat(4, stroke(line) { p in
                p.move(to: CGPoint(x: 84, y: 182)); p.addLine(to: CGPoint(x: 322, y: 182))
                p.move(to: CGPoint(x: 84, y: 176)); p.addLine(to: CGPoint(x: 84, y: 188))
                p.move(to: CGPoint(x: 322, y: 176)); p.addLine(to: CGPoint(x: 322, y: 188))
            })
        }
    }

    // MARK: 3 · 有…的必要 — weakest to strongest

    private var scale: some View {
        let steps = Array((diagram.steps ?? []).prefix(5))
        let y: CGFloat = 70
        let n = steps.count
        let xs: [CGFloat] = steps.indices.map { i in 52 + CGFloat(i) * 231 / CGFloat(max(1, n - 1)) }
        let firstOn = steps.firstIndex(where: \.on)
        return ZStack(alignment: .topLeading) {
            if let first = xs.first, let last = xs.last {
                Capsule().fill(line).frame(width: last - first, height: 12).position(x: (first + last) / 2, y: y)
                if let k = firstOn {
                    grow(Capsule().fill(acc).frame(width: last - xs[k], height: 12))
                        .position(x: (xs[k] + last) / 2, y: y)
                }
                beat(1, ZStack(alignment: .topLeading) {
                    label("←", 15, .semibold, mut).position(x: first, y: y - 30)  // l10n-ignore
                    label("→", 15, .bold, acc).position(x: last, y: y - 30)  // l10n-ignore
                })
            }
            ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                pop(0.5 + Double(i) * 0.18, Circle().fill(step.on ? acc : card)
                    .overlay(Circle().strokeBorder(step.on ? acc : mut, lineWidth: 2.5))
                    .frame(width: 26, height: 26))
                    .position(x: xs[i], y: y)
                beat(2, VStack(spacing: 6) {
                    label(step.zh, 17, .bold, step.on ? accInk : ink)
                    if let note = step.note, !note.isEmpty { label(note, 12, .medium, mut) }
                })
                .position(x: xs[i], y: y + 50)
            }
        }
    }

    // MARK: 4 · 不但不A，反而B — the expected way shut, the actual way the other way

    private var fork: some View {
        ZStack(alignment: .topLeading) {
            if let start = diagram.start {
                let w = max(92, CGFloat(start.zh.count) * 17 + 24)
                beat(1, label(start.zh, 17, .bold, card)
                    .frame(width: w, height: 48)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(ink)))
                    .position(x: 10 + w / 2, y: 126)
            }
            draw(mut, width: 2.5, dash: [7, 6], delay: 0.5) { p in
                p.move(to: CGPoint(x: 108, y: 116))
                p.addCurve(to: CGPoint(x: 206, y: 60), control1: CGPoint(x: 150, y: 116), control2: CGPoint(x: 160, y: 60))
            }
            if let expected = diagram.expected {
                beat(2, ZStack(alignment: .topLeading) {
                    pill(expected.zh, size: 18, height: 46, min: 110, fill: card, ink: mut, stroke: mut, dashed: true)
                        .position(x: 268, y: 60)
                    label(L("予想"), 13, .semibold, mut).position(x: 268, y: 22)
                })
                beat(3, label(expected.tag, 15, .heavy, ng)).position(x: 160, y: 44)
            }
            pop(1.25, ZStack {
                Circle().fill(ngBg).frame(width: 34, height: 34)
                stroke(ng, width: 3.5) { p in
                    p.move(to: CGPoint(x: 10, y: 10)); p.addLine(to: CGPoint(x: 24, y: 24))
                    p.move(to: CGPoint(x: 24, y: 10)); p.addLine(to: CGPoint(x: 10, y: 24))
                }
                .frame(width: 34, height: 34)
            })
            .position(x: 160, y: 80)
            draw(acc, width: 4, delay: 1.7) { p in
                p.move(to: CGPoint(x: 108, y: 138))
                p.addCurve(to: CGPoint(x: 204, y: 196), control1: CGPoint(x: 150, y: 138), control2: CGPoint(x: 160, y: 196))
            }
            beat(4, chevron(at: CGPoint(x: 206, y: 196), color: acc, width: 4))
            if let actual = diagram.actual {
                beat(4, ZStack(alignment: .topLeading) {
                    pill(actual.zh, size: 18, height: 46, min: 110, fill: acc, ink: onAcc).position(x: 270, y: 196)
                    label(actual.tag, 16, .heavy, accInk).position(x: 160, y: 228)
                    label(L("実際"), 13, .bold, accInk).position(x: 270, y: 234)
                })
            }
        }
    }

    // MARK: 5 · 將A列為B — A becomes B

    private var becomes: some View {
        ZStack(alignment: .topLeading) {
            if let a = diagram.start {
                beat(1, ZStack(alignment: .topLeading) {
                    pill(a.zh, size: 19, height: 52, min: 110, radius: 16, fill: soft2, ink: ink).position(x: 70, y: 92)
                    label("A", 14, .bold, mut).position(x: 70, y: 136)  // l10n-ignore
                })
                draw(acc, width: 3.5) { p in p.move(to: CGPoint(x: 136, y: 92)); p.addLine(to: CGPoint(x: 186, y: 92)) }
                beat(2, chevron(at: CGPoint(x: 190, y: 92), color: acc, width: 3.5))
                beat(2, pill(a.zh, size: 19, height: 52, min: 110, radius: 16, fill: soft2, ink: ink)).position(x: 262, y: 92)
            }
            if let b = diagram.end {
                // B stamped on A, tilted like a label stuck on.
                pop(1.35, label(b.zh, 17, .heavy, ng)
                    .frame(width: CGFloat(b.zh.count) * 17 + 28, height: 36)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(card))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(ng, lineWidth: 2.5))
                    .rotationEffect(.degrees(-8)))
                    .position(x: 282, y: 128)
                beat(4, label("A ＝ B", 16, .heavy, accInk)).position(x: 262, y: 178)  // l10n-ignore
            }
        }
    }
}
