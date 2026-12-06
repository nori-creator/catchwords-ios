import SwiftUI

/// One character written by finger on a 田字格 (④, owner 2026-11-29, after the hiragana tracing video): なぞる shows the
/// character in grey, the stroke to write as a dotted line with its start and direction; 始点だけ only the start point;
/// 何も無し and 聽寫 nothing. Each stroke is checked as it is written (its place, way and order); a right stroke fills in
/// blue, a wrong one shakes the pad, and after a few misses the stroke is shown. A character without stroke data is
/// written freely and compared with the character afterwards (the learner marks it).
struct WritingPad: View {
    let character: Character
    let level: WritingLevel
    let strokes: CharStrokes?
    let size: CGFloat
    /// Goes up to play the stroke order (書き順を見る).
    let demoToken: Int
    /// Goes up to start the character again (もう一度).
    let resetToken: Int
    /// Goes up to compare a free character with the character (答え合わせ).
    var checkToken: Int = 0
    /// The character is written: the strokes missed (a free character: 0 written, 3 not).
    let onDone: (Int) -> Void

    @Environment(\.appReduceMotion) private var reduceMotion
    @State private var done = 0
    @State private var fill: [CGFloat] = []
    @State private var ink: [CGPoint] = []
    @State private var freeInk: [[CGPoint]] = []
    @State private var missesHere = 0
    /// How far each stroke written right sat from the model's (the learner's character a little to one side).
    @State private var offsets: [CGPoint] = []
    @State private var mistakes = 0
    @State private var shakes = 0
    @State private var hintFill: CGFloat = 0
    @State private var hinting = false
    @State private var demo: [CGFloat]?
    @State private var finished = false
    @State private var checking = false

    private static let box: CGFloat = 1024
    private static let paper = Color(hex: 0xFBFAF6)
    private static let grid = Color(hex: 0xC8463C)
    private static let outline = Color(hex: 0xDCE0E6)
    private static let filled = Color(hex: 0x0B57C9)
    private static let inkColor = Color(hex: 0x2A9BFF)

    private var pad: CGFloat { size * 0.076 }
    private var scale: CGFloat { (size - pad * 2) / Self.box }

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Self.paper)
            gridLines
            content
                .frame(width: Self.box, height: Self.box, alignment: .topLeading)
                .scaleEffect(scale, anchor: .topLeading)
                .offset(x: pad, y: pad)
                .frame(width: size, height: size, alignment: .topLeading)
                .allowsHitTesting(false)
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: 22, style: .continuous))
        .shadow(color: .black.opacity(0.5), radius: 18, y: 12)
        .modifier(Shake(amount: CGFloat(shakes)))
        .contentShape(.rect)
        .gesture(drawing)
        .onAppear(perform: reset)
        .onChange(of: resetToken) { _, _ in reset() }
        .onChange(of: demoToken) { _, _ in playOrder() }
        .onChange(of: checkToken) { _, _ in checking = true }
        .accessibilityElement()
        .accessibilityLabel(L("書く枠"))
        .accessibilityIdentifier("writing.pad")
    }

    // MARK: Drawing

    @ViewBuilder private var content: some View {
        ZStack(alignment: .topLeading) {
            if let strokes {
                guided(strokes)
            } else {
                free
            }
            InkLine(points: ink).stroke(Self.inkColor, style: StrokeStyle(lineWidth: 58, lineCap: .round, lineJoin: .round))
        }
    }

    @ViewBuilder private func guided(_ s: CharStrokes) -> some View {
        if level == .trace || demo != nil {
            ForEach(0..<s.count, id: \.self) { i in
                s.outlines[i].fill(Self.outline)
            }
        }
        ForEach(0..<s.count, id: \.self) { i in
            let p = demo?[safe: i] ?? fill[safe: i] ?? 0
            if p > 0 {
                s.outlines[i].fill(Self.filled)
                    .mask(InkLine(points: s.medians[i]).trim(from: 0, to: p)
                        .stroke(style: StrokeStyle(lineWidth: 150, lineCap: .round, lineJoin: .round)))
            }
        }
        if hinting, s.medians.indices.contains(done) {
            s.outlines[done].fill(Self.inkColor.opacity(0.55))
                .mask(InkLine(points: s.medians[done]).trim(from: 0, to: hintFill)
                    .stroke(style: StrokeStyle(lineWidth: 150, lineCap: .round, lineJoin: .round)))
        }
        if demo == nil, !finished, s.medians.indices.contains(done) {
            guide(s.medians[done])
        }
    }

    /// The stroke to write: its dotted centre line (なぞる) and its start (なぞる, 始点だけ).
    @ViewBuilder private func guide(_ median: [CGPoint]) -> some View {
        if level == .trace {
            InkLine(points: median)
                .stroke(Self.inkColor.opacity(0.75), style: StrokeStyle(lineWidth: 14, lineCap: .round, lineJoin: .round, dash: [2, 34]))
        }
        if level == .trace || level == .startDots, let start = median.first {
            StartDot(direction: direction(median), arrow: level == .trace)
                .position(start)
        }
    }

    private func direction(_ m: [CGPoint]) -> Angle {
        guard m.count >= 2 else { return .zero }
        return .radians(atan2(m[1].y - m[0].y, m[1].x - m[0].x))
    }

    /// No stroke data: the character in grey under the finger at なぞる; the finger's lines; and, once checked, the
    /// character over them.
    @ViewBuilder private var free: some View {
        if level == .trace || checking {
            Text(String(character))
                .font(.custom("PingFangTC-Regular", size: 860))
                .foregroundStyle(checking ? Self.filled.opacity(0.35) : Self.outline)
                .frame(width: Self.box, height: Self.box)
        }
        ForEach(Array(freeInk.enumerated()), id: \.offset) { _, line in
            InkLine(points: line).stroke(Self.inkColor, style: StrokeStyle(lineWidth: 58, lineCap: .round, lineJoin: .round))
        }
    }

    private var gridLines: some View {
        Canvas { ctx, sz in
            let inset: CGFloat = sz.width * 0.05
            let r = CGRect(x: inset, y: inset, width: sz.width - inset * 2, height: sz.height - inset * 2)
            ctx.stroke(Path(roundedRect: r, cornerRadius: 6), with: .color(Self.grid.opacity(0.32)), lineWidth: 1.5)
            var dash = Path()
            dash.move(to: CGPoint(x: r.midX, y: r.minY))
            dash.addLine(to: CGPoint(x: r.midX, y: r.maxY))
            dash.move(to: CGPoint(x: r.minX, y: r.midY))
            dash.addLine(to: CGPoint(x: r.maxX, y: r.midY))
            ctx.stroke(dash, with: .color(Self.grid.opacity(0.28)), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
        }
        .allowsHitTesting(false)
    }

    // MARK: Finger

    private var drawing: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { v in
                guard demo == nil, !finished, !checking else { return }
                let p = CGPoint(x: (v.location.x - pad) / scale, y: (v.location.y - pad) / scale)
                if ink.isEmpty || hypot(p.x - ink[ink.count - 1].x, p.y - ink[ink.count - 1].y) > 6 { ink.append(p) }
            }
            .onEnded { _ in
                guard demo == nil, !finished, !checking else { ink = []; return }
                let line = ink
                if strokes == nil {
                    if !line.isEmpty { freeInk.append(line) }
                    ink = []
                } else {
                    judge(line)
                }
            }
    }

    private func judge(_ line: [CGPoint]) {
        guard let s = strokes, !line.isEmpty else { ink = []; return }
        let verdict = StrokeMatch.judge(line, expected: done, medians: s.medians, leniency: level.leniency, shift: shift)
        ink = []
        if verdict == .right {
            let i = done
            // Where the learner's character sits: the next strokes are looked for there too.
            let a = StrokeMatch.centroid(line), b = StrokeMatch.centroid(s.medians[i])
            offsets.append(CGPoint(x: a.x - b.x, y: a.y - b.y))
            done += 1
            missesHere = 0
            hinting = false
            Haptics.impact(.light)
            withAnimation(.easeOut(duration: reduceMotion ? 0.05 : 0.22)) { fill[i] = 1 }
            if done == s.count {
                finished = true
                Task {
                    try? await Task.sleep(for: .milliseconds(350))
                    onDone(mistakes)
                }
            }
        } else {
            mistakes += 1
            missesHere += 1
            Haptics.warning()
            withAnimation(.linear(duration: 0.4)) { shakes += 1 }
            if missesHere >= level.hintAfter { showHint() }
        }
    }

    private func showHint() {
        hintFill = 0
        hinting = true
        withAnimation(.easeInOut(duration: reduceMotion ? 0.1 : 0.6)) { hintFill = 1 }
    }

    /// The learner's strokes' offset from the model's so far, damped and kept within a stroke's reach.
    private var shift: CGPoint {
        guard !offsets.isEmpty else { return .zero }
        let m = StrokeMatch.centroid(offsets)
        let clamp = { (v: CGFloat) in max(-180, min(180, v * 0.8)) }
        return CGPoint(x: clamp(m.x), y: clamp(m.y))
    }

    private func reset() {
        let n = strokes?.count ?? 0
        offsets = []
        done = 0
        fill = Array(repeating: 0, count: n)
        ink = []
        freeInk = []
        missesHere = 0
        mistakes = 0
        hinting = false
        hintFill = 0
        demo = nil
        finished = false
        checking = false
    }

    /// 書き順を見る: every stroke filled in order, then back to where the learner was.
    private func playOrder() {
        guard let s = strokes, demo == nil else { return }
        demo = Array(repeating: 0, count: s.count)
        Task {
            for i in 0..<s.count {
                withAnimation(.easeInOut(duration: reduceMotion ? 0.05 : 0.45)) { demo?[i] = 1 }
                try? await Task.sleep(for: .milliseconds(reduceMotion ? 120 : 560))
            }
            try? await Task.sleep(for: .milliseconds(600))
            withAnimation(.easeOut(duration: 0.25)) { demo = nil }
        }
    }
}

/// The free character's buttons: compare, then 書けた / 書けなかった.
struct FreeCharCheck: View {
    let checked: Bool
    let onCheck: () -> Void
    let onMark: (Bool) -> Void

    var body: some View {
        HStack(spacing: 10) {
            if checked {
                mark(L("書けなかった"), primary: false) { onMark(false) }
                mark(L("書けた"), primary: true) { onMark(true) }
            } else {
                mark(L("答え合わせ"), primary: true, action: onCheck)
            }
        }
    }

    private func mark(_ title: String, primary: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .scaledFont(size: 15, weight: .semibold)
                .foregroundStyle(primary ? Color(hex: 0x0B1220) : .white)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(primary ? Color.white : Color.white.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// A polyline (a stroke's centre line, or the finger's).
struct InkLine: Shape {
    let points: [CGPoint]
    func path(in rect: CGRect) -> Path {
        var p = Path()
        guard let first = points.first else { return p }
        p.move(to: first)
        if points.count == 1 { p.addLine(to: CGPoint(x: first.x + 0.5, y: first.y + 0.5)) }
        for q in points.dropFirst() { p.addLine(to: q) }
        return p
    }
}

/// The stroke's start: a blue dot with a slow ring, and the way to go (なぞる).
private struct StartDot: View {
    let direction: Angle
    let arrow: Bool
    @State private var pulse = false
    @Environment(\.appReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle().stroke(Color(hex: 0x2A9BFF).opacity(pulse ? 0 : 0.5), lineWidth: 6)
                .frame(width: 68, height: 68)
                .scaleEffect(pulse ? 2.1 : 1)
            Circle().fill(Color(hex: 0x2A9BFF)).frame(width: 68, height: 68)
            if arrow {
                Path { p in
                    p.move(to: CGPoint(x: -12, y: -14))
                    p.addLine(to: CGPoint(x: 16, y: 0))
                    p.addLine(to: CGPoint(x: -12, y: 14))
                }
                .offsetBy(dx: 34, dy: 34)
                .stroke(.white, style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
                .frame(width: 68, height: 68)
                .rotationEffect(direction)
            }
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeOut(duration: 1.3).repeatForever(autoreverses: false)) { pulse = true }
        }
    }
}

/// A short side-to-side shake (a wrong stroke).
private struct Shake: GeometryEffect {
    var amount: CGFloat
    var animatableData: CGFloat {
        get { amount }
        set { amount = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 8 * sin(amount * .pi * 6), y: 0))
    }
}
