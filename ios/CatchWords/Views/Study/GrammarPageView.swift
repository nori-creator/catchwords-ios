import SwiftUI

/// A grammar point's lesson (the learning mode, 2026-12-06 — owner: 「文法の解説を詳しく図解とかで、MTC の授業のように
/// 詳しく解説して」, then 「見づらい 美しくない 視覚的に見やすく 分かりやすく」 → 第16版): seven screens sent sideways, one thing
/// each — 型 (the formula as blocks, the sentence under it) → 図で見る → 例文 → 文の形 → 使い方のポイント → 似た型との違い →
/// 間違えやすい所, and from the last the pattern drill. A line of seven segments at the top shows where the learner is; a
/// tap on an empty part of a screen goes on. Every sentence and explanation is the app's own (`grammar-ja.json` / the
/// server), never a textbook's.
struct GrammarPageView: View {
    let point: GrammarPoint
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0
    @State private var readings = GrammarReadings()
    @State private var drillOpen = false

    private static let count = 7

    var body: some View {
        VStack(spacing: 0) {
            progress
            topBar
            TabView(selection: $page) {
                ForEach(0..<Self.count, id: \.self) { i in
                    ScrollView {
                        screen(i)
                            .padding(.horizontal, 20)
                            .padding(.top, 16)
                            .padding(.bottom, 32)
                            .frame(maxWidth: 560)
                            .frame(maxWidth: .infinity)
                    }
                    .scrollIndicators(.hidden)
                    .contentShape(Rectangle())
                    .onTapGesture { next() }
                    .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
        }
        .background(AppBackground())
        .task { await readings.load(point.examples.map(\.zh)) }
        .fullScreenCover(isPresented: $drillOpen) { PatternDrillView(point: point) }
    }

    private func next() {
        guard page < Self.count - 1 else { return }
        withAnimation(.easeInOut(duration: 0.3)) { page += 1 }
    }

    // MARK: the top

    private var progress: some View {
        HStack(spacing: 4) {
            ForEach(0..<Self.count, id: \.self) { i in
                Capsule()
                    .fill(i <= page ? Theme.primary : Theme.border)
                    .frame(height: 3)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .animation(.easeOut(duration: 0.25), value: page)
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.muted)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Theme.surface2))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("閉じる"))
            Text(point.pattern)
                .scaledFont(size: 15, weight: .semibold)
                .foregroundStyle(Theme.foreground)
                .frame(maxWidth: .infinity)
                .taiwanGlyphs()
            Text(verbatim: "TOCFL \(point.level)")
                .scaledFont(size: 11.5, weight: .bold)
                .foregroundStyle(Theme.primaryInk)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Capsule().fill(Theme.inset))
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }

    @ViewBuilder
    private func screen(_ i: Int) -> some View {
        switch i {
        case 0: formulaScreen
        case 1: diagramScreen
        case 2: examplesScreen
        case 3: formsScreen
        case 4: pointsScreen
        case 5: contrastScreen
        default: mistakesScreen
        }
    }

    private func eyebrow(_ s: String, centered: Bool = false) -> some View {
        Text(s)
            .scaledFont(size: 13, weight: .bold)
            .foregroundStyle(Theme.primaryInk)
            .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
    }

    private func heading(_ s: String) -> some View {
        Text(s)
            .scaledFont(size: 24, weight: .bold)
            .foregroundStyle(Theme.foreground)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.card))
            .shadow(color: .black.opacity(0.06), radius: 12, y: 4)
    }

    // MARK: 1 · 型

    /// The shortest example: the one that fits under the formula best.
    private var shortExample: GrammarExample? { point.examples.min { $0.zh.count < $1.zh.count } }

    private var registerName: String? {
        switch point.register {
        case "written": L("書き言葉")
        case "spoken": L("話し言葉")
        default: nil
        }
    }

    private var formulaScreen: some View {
        VStack(spacing: 0) {
            eyebrow(L("この型を覚えましょう"), centered: true)
                .padding(.top, 28)
            FormulaBlocks(parts: point.formula, size: 34)
                .padding(.top, 12)
            markedText(point.gist, size: 20, weight: .semibold)
                .multilineTextAlignment(.center)
                .lineSpacing(5)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 18)
                .padding(.horizontal, 4)
            if let registerName {
                Text(registerName)
                    .scaledFont(size: 12.5, weight: .bold)
                    .foregroundStyle(Theme.primaryInk)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Theme.inset))
                    .padding(.top, 12)
            }
            if let ex = shortExample {
                VStack(spacing: 8) {
                    Text(L("例えば"))
                        .scaledFont(size: 12.5, weight: .semibold)
                        .foregroundStyle(Theme.muted)
                    AlignedExample(point: point, example: ex, units: readings(ex.zh))
                    Text(ReaderLanguage.shown(ex.meaning))
                        .scaledFont(size: 15)
                        .foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 4)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity)
                .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.card))
                .shadow(color: .black.opacity(0.06), radius: 12, y: 4)
                .overlay(alignment: .topTrailing) { SpeakerButton(text: ex.zh, size: 36).padding(12) }
                .padding(.top, 26)
            }
            Text(L("タップで次へ"))
                .scaledFont(size: 12.5, weight: .medium)
                .foregroundStyle(Theme.muted.opacity(0.8))
                .padding(.top, 28)
        }
    }

    // MARK: 2 · 図で見る

    @ViewBuilder
    private var diagramScreen: some View {
        VStack(alignment: .leading, spacing: 14) {
            eyebrow(L("図で見る"))
            if let diagram = point.diagram {
                heading(diagram.caption)
                GrammarDiagramView(diagram: diagram, play: page == 1)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity)
                    .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Theme.card))
                    .shadow(color: .black.opacity(0.06), radius: 12, y: 4)
            }
            if let ex = point.examples.first {
                card { PatternSentence(text: ex.zh, units: readings(ex.zh), size: 22, marks: ex.marks) }
            }
            if !point.diagramNote.isEmpty { note(point.diagramNote) }
        }
    }

    private func note(_ s: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info")
                .font(.system(size: 11, weight: .heavy))
                .foregroundStyle(Theme.primaryInk)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Theme.inset))
            Text(s)
                .scaledFont(size: 14.5)
                .foregroundStyle(Theme.muted)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: 3 · 例文

    private var examplesScreen: some View {
        VStack(alignment: .leading, spacing: 12) {
            eyebrow(L("例文"))
            ForEach(Array(point.examples.enumerated()), id: \.offset) { _, ex in
                card {
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 8) {
                            PatternSentence(text: ex.zh, units: readings(ex.zh), size: 21, marks: ex.marks)
                            Text(ReaderLanguage.shown(ex.meaning))
                                .scaledFont(size: 14.5)
                                .foregroundStyle(Theme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        SpeakerButton(text: ex.zh, size: 36)
                    }
                }
            }
        }
    }

    // MARK: 4 · 文の形

    private var formsScreen: some View {
        VStack(alignment: .leading, spacing: 12) {
            eyebrow(L("文の形"))
            heading(L("こう組み立てる"))
            ForEach(Array(point.forms.enumerated()), id: \.offset) { _, form in
                card {
                    VStack(alignment: .leading, spacing: 10) {
                        formLabel(form.label)
                        FormulaBlocks(parts: form.parts, size: 21, centered: false)
                        if !form.example.isEmpty {
                            PatternSentence(text: form.example, units: nil, size: 15, marks: point.keys,
                                            color: Theme.muted)
                        }
                    }
                }
            }
        }
    }

    private func formLabel(_ s: String) -> some View {
        let negative = s.contains(L("否定"))
        let question = s.contains(L("疑問"))
        return Text(s)
            .scaledFont(size: 11.5, weight: .bold)
            .foregroundStyle(negative ? Theme.destructive : question ? Theme.ok : Theme.primaryInk)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(negative ? StudyColor.ngBg : question ? StudyColor.okBg : Theme.inset))
    }

    // MARK: 5 · 使い方のポイント

    private var pointsScreen: some View {
        VStack(alignment: .leading, spacing: 12) {
            eyebrow(L("使い方のポイント"))
            heading(L("ここを押さえる"))
            ForEach(Array(point.points.enumerated()), id: \.offset) { i, p in
                card {
                    HStack(alignment: .top, spacing: 12) {
                        Text(verbatim: "\(i + 1)")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(Theme.primary))
                        markedText(p, size: 16.5)
                            .lineSpacing(4)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    // MARK: 6 · 似た型との違い

    private var contrastScreen: some View {
        VStack(alignment: .leading, spacing: 10) {
            eyebrow(L("似た型との違い"))
            heading(L("どれを使う？"))
            ForEach(Array(point.contrasts.enumerated()), id: \.offset) { _, c in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text(c.pattern)
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(c.main ? Theme.primaryInk : Theme.foreground)
                            .taiwanGlyphs()
                        if c.main {
                            Text(L("この型"))
                                .scaledFont(size: 11, weight: .bold)
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(Theme.primary))
                        }
                    }
                    Text(ReaderLanguage.shown(c.note))
                        .scaledFont(size: 15.5, weight: .semibold)
                        .foregroundStyle(Theme.foreground)
                        .fixedSize(horizontal: false, vertical: true)
                    if !c.example.isEmpty {
                        Text(c.example)
                            .scaledFont(size: 14.5)
                            .foregroundStyle(Theme.muted)
                            .taiwanGlyphs()
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 15)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(c.main ? Theme.inset : Theme.card))
                .overlay {
                    if c.main {
                        RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.primary, lineWidth: 2)
                    }
                }
                .shadow(color: .black.opacity(c.main ? 0 : 0.06), radius: 12, y: 4)
            }
        }
    }

    // MARK: 7 · 間違えやすい所 → the drill

    private var mistakesScreen: some View {
        VStack(alignment: .leading, spacing: 12) {
            eyebrow(L("間違えやすい所"))
            ForEach(Array(point.mistakes.enumerated()), id: \.offset) { _, m in
                card {
                    VStack(alignment: .leading, spacing: 0) {
                        mistakeRow(m.wrong, other: m.right, ok: false)
                        Rectangle().fill(Theme.border).frame(width: 2, height: 12).padding(.leading, 11).padding(.vertical, 4)
                        mistakeRow(m.right, other: m.wrong, ok: true)
                        Text(m.why)
                            .scaledFont(size: 14.5)
                            .foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.leading, 34)
                            .padding(.top, 10)
                    }
                }
            }
            Button { drillOpen = true } label: {
                HStack(spacing: 9) {
                    Image(systemName: "mic.fill").font(.system(size: 16, weight: .semibold))
                    Text(L("型のドリルで言ってみる")).scaledFont(size: 17, weight: .bold)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(Capsule().fill(Theme.primary))
            }
            .buttonStyle(.plain)
            .padding(.top, 18)
            .disabled(point.drill.items.count < 4)
        }
    }

    private func mistakeRow(_ s: String, other: String, ok: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: ok ? "circle" : "xmark")
                .font(.system(size: 10, weight: .heavy))
                .foregroundStyle(ok ? Theme.ok : Theme.destructive)
                .frame(width: 24, height: 24)
                .background(Circle().fill(ok ? StudyColor.okBg : StudyColor.ngBg))
                .padding(.top, 3)
            mistakeText(s, other: other, ok: ok, size: 19)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .taiwanGlyphs()
        }
    }
}

/// A round speaker that reads a Chinese sentence (the server's voice, the device's when it is slow).
struct SpeakerButton: View {
    let text: String
    var size: CGFloat = 40

    var body: some View {
        Button { SoundService.shared.speak(text) } label: {
            Image(systemName: "speaker.wave.2.fill")
                .font(.system(size: size * 0.4, weight: .semibold))
                .foregroundStyle(Theme.primary)
                .frame(width: size, height: size)
                .background(Circle().fill(Theme.inset))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L("発音を聞く"))
    }
}
