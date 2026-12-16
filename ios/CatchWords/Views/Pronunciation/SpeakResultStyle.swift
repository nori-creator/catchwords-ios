import SwiftUI
import UIKit

/// The look of a spoken try's result, word and sentence alike (2026-12-08, owner 「おけこれですすむて」 on 第6版 —
/// https://claude.ai/artifact/FwtmuSVT7sDFqtekgnChDJ): the app icon's blue at the top with the score on the left and the
/// white hexagon on the right, then white paper with the syllables, the chart and what to fix. Every mark on the paper is
/// one blue (owner: 「赤とかいろんな色混ぜなくていいし、光らせなくてもいい」).
enum ResultStyle {
    static let heroTop = Color(hex: 0x0A8EFF)
    static let heroMiddle = Color(hex: 0x0566EF)
    static let heroBottom = Color(hex: 0x0045DC)
    /// The paper under the hero.
    static let paper = Color(light: 0xF3F6FA, dark: 0x050B16)
    /// Numbers, notes, the dashed line to aim for.
    static let accent = Color(light: 0x0A6CE8, dark: 0x4D9BFF)
    /// The learner's line and bars.
    static let you = Color(light: 0x0B5BD3, dark: 0x6FB0FF)
    /// The natives' bars under the chart.
    static let model = Color(light: 0x5AA9FF, dark: 0x3F8FE8)
    /// The part said longer than the natives.
    static let pale = Color(light: 0xC9DEFA, dark: 0x1E3A63)
    /// The natives' range.
    static let band = Color(light: 0xD9ECFF, dark: 0x10305A)
    static let grid = Color(light: 0xECEEF2, dark: 0x1A2333)
    static let edge = Color(light: 0xD8DCE2, dark: 0x2A3546)
    /// Blue text on white.
    static let text = Color(light: 0x0A55C2, dark: 0x8CC2FF)
    /// The light blue of the buttons on white.
    static let tint = Color(light: 0xEEF4FD, dark: 0x13284A)
    /// Text on the blue.
    static let soft = Color.white.opacity(0.78)
    static let faint = Color.white.opacity(0.62)
    /// ✓ 手本どおり.
    static let check = Color(light: 0x248A3D, dark: 0x4CD07A)
    static let checkDot = Color(hex: 0x34C759)
    /// The weakest corner's chip on the blue (always white with blue text).
    static let chipText = Color(hex: 0x0A55C2)
}

/// The blue of the top: the app icon's gradient, with a soft white light in the upper right.
struct ResultHeroBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(stops: [
                .init(color: ResultStyle.heroTop, location: 0),
                .init(color: ResultStyle.heroMiddle, location: 0.52),
                .init(color: ResultStyle.heroBottom, location: 1),
            ], startPoint: UnitPoint(x: 0.42, y: 0), endPoint: UnitPoint(x: 0.58, y: 1))
            GeometryReader { geo in
                RadialGradient(colors: [.white.opacity(0.2), .white.opacity(0)],
                               center: UnitPoint(x: 0.85, y: 0.12), startRadius: 0,
                               endRadius: max(geo.size.width, geo.size.height) * 0.6)
            }
        }
    }
}

/// The tiers of a score (the same lines as 発音でキャッチ): OK, ナイス 70, グレート 85, エクセレント 95.
enum ResultTier {
    static func name(_ score: Int) -> String {
        if score >= 95 { return L("エクセレント") }
        if score >= 85 { return L("グレート") }
        if score >= 70 { return L("ナイス") }
        return L("OK")
    }

    /// 「グレートまで あと 10」; nil at the top tier.
    static func toNext(_ score: Int) -> String? {
        let steps: [(line: Int, name: String)] = [(70, L("ナイス")), (85, L("グレート")), (95, L("エクセレント"))]
        guard let step = steps.first(where: { score < $0.line }) else { return nil }
        let name = step.name, left = step.line - score
        return L("\(name)まで あと \(left)")
    }
}

/// The top: the score on the left (cap, number, tier, how far to the next), something on the right (the hexagon, or the
/// sentence's bars), and one line of short facts under them.
struct ResultScoreBlock<Right: View, Meta: View>: View {
    let cap: String
    let score: Int
    @ViewBuilder let right: () -> Right
    @ViewBuilder let meta: () -> Meta

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(cap)
                        .scaledFont(size: 13, weight: .semibold)
                        .foregroundStyle(ResultStyle.soft)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(verbatim: "\(score)")
                        .scaledFont(size: 76, weight: .bold, monospacedDigit: true)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .padding(.top, 2)
                        .accessibilityLabel(L("\(score)点"))
                    Text(ResultTier.name(score))
                        .scaledFont(size: 18, weight: .bold)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .padding(.top, 6)
                    if let next = ResultTier.toNext(score) {
                        Text(next)
                            .scaledFont(size: 12.5, weight: .medium)
                            .foregroundStyle(ResultStyle.soft)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .padding(.top, 1)
                    }
                }
                .frame(width: 112, alignment: .leading)
                .accessibilityElement(children: .combine)
                right()
                    .frame(maxWidth: .infinity)
            }
            meta()
        }
    }
}

/// The six elements on the blue: white rings, this try white, the last try dashed, each corner's name, number and how it
/// moved since then (▲ / ▼). The middle stays empty (owner 12-08: 「六角形の中に数字を書かず」); the weakest corner is a
/// white chip.
struct ResultHexagon: View {
    let values: [PronunciationSkill: Int]
    var previous: [PronunciationSkill: Int]? = nil

    private let skills = PronunciationSkill.allCases

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let centre = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = min(size.width, size.height) * 0.3
            ZStack {
                Canvas { ctx, _ in draw(&ctx, centre: centre, radius: radius) }
                ForEach(Array(skills.enumerated()), id: \.offset) { k, skill in
                    corner(k, skill, centre: centre, radius: radius)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("発音の6つの要素"))
        .accessibilityValue(Text(verbatim: spoken))
    }

    private var spoken: String {
        skills.compactMap { s in values[s].map { "\(SkillText.name(s)) \($0)" } }.joined(separator: L10n.comma)
    }

    private var weakest: PronunciationSkill? {
        skills.filter { values[$0] != nil }.min { (values[$0] ?? 0) < (values[$1] ?? 0) }
    }

    private func point(_ k: Int, _ r: CGFloat, centre: CGPoint) -> CGPoint {
        let angle = -Double.pi / 2 + 2 * Double.pi * Double(k) / Double(skills.count)
        return CGPoint(x: centre.x + r * CGFloat(cos(angle)), y: centre.y + r * CGFloat(sin(angle)))
    }

    private func ring(_ share: CGFloat, centre: CGPoint, radius: CGFloat) -> Path {
        var p = Path()
        for k in skills.indices {
            let q = point(k, radius * share, centre: centre)
            if k == 0 { p.move(to: q) } else { p.addLine(to: q) }
        }
        p.closeSubpath()
        return p
    }

    /// The corners that have a number (one not measured is left out of the outline, not drawn at 0).
    private func outline(_ v: [PronunciationSkill: Int], centre: CGPoint, radius: CGFloat) -> Path? {
        let corners = skills.enumerated().compactMap { k, s in v[s].map { (k, CGFloat($0) / 100) } }
        guard corners.count >= 3 else { return nil }
        var p = Path()
        for (i, (k, share)) in corners.enumerated() {
            let q = point(k, radius * min(1, max(0.03, share)), centre: centre)
            if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
        }
        p.closeSubpath()
        return p
    }

    private func draw(_ ctx: inout GraphicsContext, centre: CGPoint, radius: CGFloat) {
        let outer = ring(1, centre: centre, radius: radius)
        ctx.fill(outer, with: .color(.white.opacity(0.07)))
        ctx.stroke(outer, with: .color(.white.opacity(0.55)), lineWidth: 1)
        ctx.stroke(ring(0.5, centre: centre, radius: radius), with: .color(.white.opacity(0.2)), lineWidth: 1)
        for k in skills.indices {
            var spoke = Path()
            spoke.move(to: centre)
            spoke.addLine(to: point(k, radius, centre: centre))
            ctx.stroke(spoke, with: .color(.white.opacity(0.2)), lineWidth: 1)
        }
        if let previous, let before = outline(previous.filter { values[$0.key] != nil }, centre: centre, radius: radius) {
            ctx.stroke(before, with: .color(.white.opacity(0.8)),
                       style: StrokeStyle(lineWidth: 1.2, lineJoin: .round, dash: [2.5, 3]))
        }
        if let now = outline(values, centre: centre, radius: radius) {
            ctx.fill(now, with: .color(.white.opacity(0.26)))
            ctx.stroke(now, with: .color(.white), style: StrokeStyle(lineWidth: 2.2, lineJoin: .round))
            for (k, s) in skills.enumerated() {
                guard let v = values[s] else { continue }
                let q = point(k, radius * min(1, max(0.03, CGFloat(v) / 100)), centre: centre)
                let dot = Path(ellipseIn: CGRect(x: q.x - 3.4, y: q.y - 3.4, width: 6.8, height: 6.8))
                ctx.fill(dot, with: .color(.white))
                ctx.stroke(dot, with: .color(ResultStyle.heroMiddle), lineWidth: 1.5)
            }
        }
    }

    /// A corner's name, number and change, placed outside the ring on its side.
    @ViewBuilder
    private func corner(_ k: Int, _ skill: PronunciationSkill, centre: CGPoint, radius: CGFloat) -> some View {
        let top = k == 0, bottom = k == skills.count / 2
        let p = point(k, radius + (top || bottom ? 10 : 12), centre: centre)
        let right = p.x > centre.x + 1
        let align: HorizontalAlignment = top || bottom ? .center : (right ? .leading : .trailing)
        let w: CGFloat = 96, h: CGFloat = 64
        let label = cornerLabel(skill, align: align)
        if top {
            label.frame(width: w, height: h, alignment: .bottom).position(x: p.x, y: p.y - h / 2)
        } else if bottom {
            label.frame(width: w, height: h, alignment: .top).position(x: p.x, y: p.y + h / 2)
        } else if right {
            label.frame(width: w, height: h, alignment: .leading).position(x: p.x + w / 2, y: p.y)
        } else {
            label.frame(width: w, height: h, alignment: .trailing).position(x: p.x - w / 2, y: p.y)
        }
    }

    @ViewBuilder
    private func cornerLabel(_ skill: PronunciationSkill, align: HorizontalAlignment) -> some View {
        let textAlign: TextAlignment = align == .leading ? .leading : (align == .trailing ? .trailing : .center)
        if let v = values[skill] {
            let weak = skill == weakest
            VStack(alignment: align, spacing: 0) {
                Text(SkillText.name(skill))
                    .scaledFont(size: 11, weight: .semibold)
                    .foregroundStyle(weak ? ResultStyle.chipText : .white.opacity(0.82))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(verbatim: "\(v)")
                        .scaledFont(size: 21, weight: .bold, monospacedDigit: true)
                        .foregroundStyle(weak ? ResultStyle.chipText : .white)
                    if weak, let d = change(skill) {
                        Text(verbatim: d)
                            .scaledFont(size: 10.5, weight: .bold, monospacedDigit: true)
                            .foregroundStyle(ResultStyle.chipText)
                    }
                }
                if !weak, let d = change(skill) {
                    Text(verbatim: d)
                        .scaledFont(size: 10.5, weight: .bold, monospacedDigit: true)
                        .foregroundStyle(.white.opacity(0.92))
                }
            }
            .padding(.horizontal, weak ? 9 : 0)
            .padding(.vertical, weak ? 4 : 0)
            .background {
                if weak {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(.white)
                        .shadow(color: Color(hex: 0x001E64).opacity(0.25), radius: 7, y: 6)
                }
            }
            .fixedSize()
        } else {
            VStack(alignment: align, spacing: 0) {
                Text(SkillText.name(skill))
                    .scaledFont(size: 10.5, weight: .semibold)
                    .foregroundStyle(ResultStyle.faint)
                    .multilineTextAlignment(textAlign)
                    .lineLimit(2)
                    .frame(maxWidth: 64, alignment: Alignment(horizontal: align, vertical: .center))
                Text(verbatim: "—")
                    .scaledFont(size: 13, weight: .bold)
                    .foregroundStyle(ResultStyle.faint)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// ▲16 / ▼2 / ±0 against the last try (nil without it).
    private func change(_ skill: PronunciationSkill) -> String? {
        guard let v = values[skill], let before = previous?[skill] else { return nil }
        let d = v - before
        if d > 0 { return "▲\(d)" }
        if d < 0 { return "▼\(-d)" }
        return "±0"
    }
}

/// A section's title on the paper.
struct ResultSectionTitle: View {
    let title: String

    var body: some View {
        Text(title)
            .scaledFont(size: 20, weight: .bold)
            .foregroundStyle(Theme.foreground)
            .padding(.horizontal, 4)
            .padding(.top, 22)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

extension View {
    /// The white cards on the paper.
    func resultCard(radius: CGFloat = 22, padding: CGFloat = 16) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: .rect(cornerRadius: radius, style: .continuous))
            .shadow(color: Color(hex: 0x102850).opacity(0.04), radius: 1, y: 1)
    }
}

/// 手本 / あなた / 交互に under the chart: the first filled.
struct ResultPill: View {
    let title: String
    let icon: String
    var filled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .scaledFont(size: 14, weight: .semibold)
                .foregroundStyle(filled ? .white : ResultStyle.text)
                .lineLimit(1)
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .background(filled ? ResultStyle.accent : ResultStyle.tint, in: Capsule())
        }
        .buttonStyle(PressableStyle())
    }
}

/// 音節ごとに / ゆっくり / 自分の声で正しく: a square of an icon over two short lines.
struct ResultTool: View {
    let title: String
    let icon: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(ResultStyle.accent)
                    .frame(height: 22)
                Text(title)
                    .scaledFont(size: 12.5, weight: .semibold)
                    .foregroundStyle(Theme.foreground)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 4)
            .padding(.top, 12)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity, minHeight: 76, alignment: .top)
            .background(ResultStyle.paper, in: .rect(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(PressableStyle())
    }
}

/// One thing to fix: its number, one line of what and one of how, and the model's voice (owner 12-08: 「ごちゃごちゃ
/// させないで…情報が多すぎる」 — no numbers, no 「なぜ？」, nothing to open).
struct ResultFixRow: View {
    let number: Int?
    let title: String
    let how: String
    var flash = false
    var onPlay: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle().fill(ResultStyle.accent)
                if let number {
                    Text(verbatim: "\(number)")
                        .scaledFont(size: 14, weight: .bold, monospacedDigit: true)
                        .foregroundStyle(.white)
                } else {
                    Image(systemName: "sparkles")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 28, height: 28)
            .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .scaledFont(size: 16.5, weight: .bold)
                    .foregroundStyle(Theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
                Text(how)
                    .scaledFont(size: 14)
                    .foregroundStyle(Theme.foreground.opacity(0.78))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let onPlay {
                Button(action: onPlay) {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(ResultStyle.accent)
                        .frame(width: 40, height: 40)
                        .background(ResultStyle.tint, in: Circle())
                }
                .buttonStyle(PressableStyle(scale: 0.9))
                .accessibilityLabel(L("手本を聞く"))
                .frame(maxHeight: .infinity)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 14)
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: .rect(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(ResultStyle.accent, lineWidth: flash ? 2 : 0)
        }
        .shadow(color: Color(hex: 0x102850).opacity(0.04), radius: 1, y: 1)
        .accessibilityElement(children: .combine)
    }
}

/// The top bar on the blue of a full page: close, the title, and where the learner is (「3 / 8」).
struct ResultTopBar: View {
    let title: String
    var count: String? = nil
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(.white.opacity(0.18), in: Circle())
                    .frame(width: 48, height: 44)
            }
            .buttonStyle(PressableStyle(scale: 0.9))
            .accessibilityLabel(L("閉じる"))
            .accessibilityIdentifier("result.close")
            Text(title)
                .scaledFont(size: 17, weight: .semibold)
                .foregroundStyle(.white)
                .lineLimit(1)
                .frame(maxWidth: .infinity)
            Text(verbatim: count ?? "")
                .scaledFont(size: 15, monospacedDigit: true)
                .foregroundStyle(ResultStyle.soft)
                .frame(width: 48)
        }
        .frame(height: 44)
        .padding(.horizontal, 8)
    }
}

/// The key above a chart: a little picture and its name.
struct ResultKey: View {
    enum Mark { case band, line, aim, pause }
    let mark: Mark
    let text: String

    var body: some View {
        HStack(spacing: 5) {
            Canvas { ctx, size in
                let mid = size.height / 2
                switch mark {
                case .band:
                    ctx.fill(Path(roundedRect: CGRect(x: 0, y: mid - 4, width: size.width, height: 8), cornerRadius: 3),
                             with: .color(ResultStyle.band))
                case .line:
                    var p = Path()
                    p.move(to: CGPoint(x: 1, y: mid))
                    p.addLine(to: CGPoint(x: size.width - 6, y: mid))
                    ctx.stroke(p, with: .color(ResultStyle.you), style: StrokeStyle(lineWidth: 2.8, lineCap: .round))
                    let dot = Path(ellipseIn: CGRect(x: size.width - 7.5, y: mid - 3.2, width: 6.4, height: 6.4))
                    ctx.fill(dot, with: .color(ResultStyle.you))
                case .aim:
                    var p = Path()
                    p.move(to: CGPoint(x: 1, y: mid))
                    p.addLine(to: CGPoint(x: size.width - 4, y: mid))
                    ctx.stroke(p, with: .color(ResultStyle.accent), style: StrokeStyle(lineWidth: 2.4, dash: [5, 3]))
                    var head = Path()
                    head.move(to: CGPoint(x: size.width - 8, y: mid - 3.5))
                    head.addLine(to: CGPoint(x: size.width - 3, y: mid))
                    head.addLine(to: CGPoint(x: size.width - 8, y: mid + 3.5))
                    ctx.stroke(head, with: .color(ResultStyle.accent),
                               style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                case .pause:
                    let r = CGRect(x: 0, y: mid - 4, width: size.width, height: 8)
                    ctx.fill(Path(roundedRect: r, cornerRadius: 2), with: .color(ResultStyle.grid))
                    ctx.stroke(Path(roundedRect: r, cornerRadius: 2), with: .color(ResultStyle.edge), lineWidth: 1)
                }
            }
            .frame(width: mark == .aim ? 22 : 18, height: 10)
            Text(text)
                .scaledFont(size: 12)
                .foregroundStyle(Theme.muted)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Text drawn in a chart (`Canvas`): resolved once, so it can be measured before it is placed.
enum ChartText {
    static func make(_ s: String, size: CGFloat, weight: Font.Weight = .regular, color: Color) -> Text {
        Text(verbatim: s).font(.system(size: size, weight: weight)).foregroundColor(color)
    }

    /// A text's width with the system font (to size a note before drawing it).
    static func width(_ s: String, size: CGFloat, weight: UIFont.Weight) -> CGFloat {
        ceil((s as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: size, weight: weight)]).width)
    }
}

/// A note on a chart, numbered as the fix below it (word and sentence charts alike): a filled blue pill with the number
/// in a white dot, one or two lines, and a stem with a ring to the point it is about.
enum ChartNote {
    static func height(lines: Int) -> CGFloat { lines > 1 ? 44 : 32 }

    /// The pill's width for its lines (number, gap and text).
    static func width(_ lines: [String]) -> CGFloat {
        let w0 = ChartText.width(lines.first ?? "", size: 13, weight: .heavy)
        let w1 = lines.count > 1 ? ChartText.width(lines[1], size: 11, weight: .semibold) : 0
        return max(w0, w1) + 46
    }

    static func draw(_ ctx: inout GraphicsContext, number: Int, lines: [String], target t: CGPoint, box: CGRect) {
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
        ctx.draw(ChartText.make("\(number)", size: 11.5, weight: .heavy, color: ResultStyle.accent),
                 at: CGPoint(x: box.minX + 17, y: box.minY + 16), anchor: .center)
        if let first = lines.first {
            ctx.draw(ChartText.make(first, size: 13, weight: .heavy, color: .white),
                     at: CGPoint(x: box.minX + 33, y: box.minY + 16), anchor: .leading)
        }
        if lines.count > 1 {
            ctx.draw(ChartText.make(lines[1], size: 11, weight: .semibold, color: .white.opacity(0.9)),
                     at: CGPoint(x: box.minX + 33, y: box.minY + 32), anchor: .leading)
        }
    }
}
