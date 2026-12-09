import SwiftUI

/// 添削 of what the learner said on a turn of the learning mode (owner 2026-12-09: 「ユーザーがアウトプットしたものを、添削して
/// ほしい…どこが間違っていて、文法的な解説、語彙解説、どういうふうに言うと自然かとか解説もしてほしい。必ずその指定のその学習
/// している型を使って…具体的に添削、わかりやすく詳しく」; 「文法面、語彙面と発音、この3つでフィードバック」): the three marks
/// (発音・文法・語彙), what was said next to the corrected sentence with only what differs marked (the grammar page's own
/// ✕ / ○ way: red underline on what was said, green on the fix), each mistake with its explanation, how the pattern was
/// used, and a more natural way to say it.
///
/// `full`: everything in the card, for a screen that scrolls (復習じっくり). Otherwise the marks, the corrected sentence and
/// the first thing to fix, the rest behind the tap (`SpokenCorrectionSheet`) — the pattern drill's screen does not scroll.
struct SpokenCorrectionCard: View {
    let correction: SpokenCheck.Result
    /// The pronunciation's number on the same try (nil: not measured).
    var pronunciation: Int? = nil
    /// The pattern being learned, as one line.
    var formula: String? = nil
    var full = false
    var onDetails: (() -> Void)? = nil

    var body: some View {
        if full {
            VStack(alignment: .leading, spacing: 14) {
                header
                SpokenCorrectionBody(correction: correction, formula: formula)
            }
            .coachCard()
            .overlay(border)
            .accessibilityIdentifier("spokenCheck.card")
        } else {
            Button { onDetails?() } label: { compact }
                .buttonStyle(PressableStyle(scale: 0.98))
                .disabled(onDetails == nil)
                .accessibilityIdentifier("spokenCheck.card")
        }
    }

    private var tint: Color { correction.isClean ? Theme.ok : Theme.gold }

    private var border: some View {
        RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(tint.opacity(0.5), lineWidth: 1.5)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: correction.isClean ? "checkmark" : "pencil")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(tint, in: Circle())
                .accessibilityHidden(true)
            Text(L("添削"))
                .scaledFont(size: 17, weight: .heavy)
                .foregroundStyle(Theme.foreground)
                .lineLimit(1)
            Spacer(minLength: 8)
            SpokenCorrectionMarks(pronunciation: pronunciation, grammar: correction.grammar,
                                  vocabulary: correction.vocabulary)
        }
    }

    private var compact: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if let corrected = correction.corrected, !correction.isClean {
                let changes = SpokenCheck.changes(said: correction.said, corrected: corrected)
                SpokenCorrectionText.text(corrected, flags: changes.corrected, ok: true, size: 18)
                    .lineLimit(2)
                    .accessibilityIdentifier("spokenCheck.corrected")
                if let first = correction.issues.first {
                    HStack(spacing: 6) {
                        SpokenCorrectionTag(kind: first.kind)
                        Text(verbatim: "\(first.wrong) → \(first.right)")
                            .scaledFont(size: 14, weight: .semibold)
                            .foregroundStyle(Theme.foreground)
                            .lineLimit(1)
                        if correction.issues.count > 1 {
                            Text(L("ほかに\(correction.issues.count - 1)つ"))
                                .scaledFont(size: 12)
                                .foregroundStyle(Theme.muted)
                                .lineLimit(1)
                        }
                    }
                }
            } else if correction.isClean {
                Text(L("文法も語彙も合っています"))
                    .scaledFont(size: 14, weight: .semibold)
                    .foregroundStyle(Theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
                if let natural = correction.natural {
                    Text(L("もっと自然な言い方: \(natural)"))
                        .scaledFont(size: 14)
                        .foregroundStyle(Theme.foreground)
                        .lineLimit(2)
                }
            } else if let note = correction.pattern?.note, !note.isEmpty {
                Text(note)
                    .scaledFont(size: 14)
                    .foregroundStyle(Theme.foreground)
                    .lineLimit(2)
            }
            if onDetails != nil, !correction.isClean || correction.natural != nil {
                HStack(spacing: 4) {
                    Text(L("添削を詳しく見る"))
                        .scaledFont(size: 13, weight: .semibold)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                }
                .foregroundStyle(Theme.primaryInk)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .multilineTextAlignment(.leading)
        .coachCard()
        .overlay(border)
    }
}

/// 発音・文法・語彙, small: the pronunciation's number when it was measured, the two the correction made.
struct SpokenCorrectionMarks: View {
    var pronunciation: Int? = nil
    let grammar: Int
    let vocabulary: Int
    var size: CGFloat = 19

    var body: some View {
        HStack(spacing: 12) {
            if let pronunciation { mark(L("発音"), pronunciation) }
            mark(L("文法"), grammar)
            mark(L("語彙"), vocabulary)
        }
    }

    private func mark(_ label: String, _ value: Int) -> some View {
        VStack(spacing: 0) {
            Text(label)
                .scaledFont(size: 10, weight: .semibold)
                .foregroundStyle(Theme.muted)
                .lineLimit(1)
            Text(verbatim: "\(value)")
                .scaledFont(size: size, weight: .heavy, monospacedDigit: true)
                .foregroundStyle(ProsodyChartView.color(value))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(label) \(value)"))
    }
}

/// 文法 / 語彙 on a mistake.
struct SpokenCorrectionTag: View {
    let kind: SpokenCheck.Issue.Kind

    var body: some View {
        Text(kind == .grammar ? L("文法") : L("語彙"))
            .scaledFont(size: 11, weight: .bold)
            .foregroundStyle(kind == .grammar ? Theme.primaryInk : Theme.foreground)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(kind == .grammar ? Theme.accent : Theme.surface2, in: Capsule())
            .lineLimit(1)
    }
}

enum SpokenCorrectionText {
    /// A sentence with only its flagged characters marked: what was said in the muted ink with a red underline on
    /// what went away; the fix with what is new in green on its pale ground (`mistakeText`'s way).
    static func text(_ sentence: String, flags: [Bool], ok: Bool, size: CGFloat) -> Text {
        var out = AttributedString()
        for (i, ch) in sentence.enumerated() {
            let marked = flags.indices.contains(i) && flags[i]
            var p = AttributedString(String(ch))
            p.font = .system(size: size, weight: ok ? .semibold : .regular)
            p.foregroundColor = marked ? (ok ? Theme.ok : Theme.destructive) : (ok ? Theme.foreground : Theme.muted)
            if marked {
                if ok {
                    p.backgroundColor = StudyColor.okBg
                } else {
                    p.underlineStyle = Text.LineStyle(pattern: .solid, color: Theme.destructive)
                }
            }
            out += p
        }
        return Text(out)
    }
}

/// The whole correction: what was said → the corrected sentence, each mistake and why, the pattern's use, a more
/// natural way. The corrected sentences can be heard, and are read (pinyin or zhuyin, as the settings say) once the
/// server's dictionary has read them.
struct SpokenCorrectionBody: View {
    let correction: SpokenCheck.Result
    var formula: String? = nil
    @State private var readings: [String: [SentenceUnit]] = [:]
    @AppStorage("reading.pref") private var readingPref: String = "zhuyin"

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            sentences
            if !correction.issues.isEmpty { issues }
            if let pattern = correction.pattern, formula != nil || pattern.use != .right { patternPart(pattern) }
            if correction.answered == false {
                Label {
                    Text(L("質問の答えになっていません"))
                        .scaledFont(size: 14, weight: .semibold)
                        .foregroundStyle(Theme.foreground)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "questionmark.bubble.fill").foregroundStyle(Theme.gold)
                }
            }
            if let natural = correction.natural { naturalPart(natural) }
        }
        .task(id: correction.best + (correction.natural ?? "")) { await read() }
    }

    private func read() async {
        let wanted = [correction.corrected, correction.natural].compactMap { $0 }.filter { !$0.isEmpty }
        guard !wanted.isEmpty else { return }
        readings = await SentenceReadings.shared.load(wanted, known: [])
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .scaledFont(size: 12, weight: .bold)
            .foregroundStyle(Theme.muted)
    }

    /// The sentence's reading on one line (nil until it is read).
    private func reading(_ sentence: String) -> String? {
        guard let units = readings[sentence] else { return nil }
        let parts = units.compactMap { readingPref == "pinyin" ? $0.pinyin : $0.zhuyin }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    private func speaker(_ sentence: String) -> some View {
        Button {
            SoundService.shared.speak(sentence)
        } label: {
            Image(systemName: "speaker.wave.2.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.primaryInk)
                .frame(width: 40, height: 40)
                .background(Theme.accent, in: Circle())
        }
        .buttonStyle(PressableStyle(scale: 0.94))
        .accessibilityLabel(L("聞く"))
    }

    @ViewBuilder
    private var sentences: some View {
        let changes = SpokenCheck.changes(said: correction.said, corrected: correction.corrected ?? correction.said)
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                label(L("あなたの文"))
                SpokenCorrectionText.text(correction.said, flags: changes.said, ok: false, size: 20)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("spokenCheck.said")
            }
            if let corrected = correction.corrected {
                VStack(alignment: .leading, spacing: 4) {
                    label(L("直した文"))
                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            if let r = reading(corrected) {
                                Text(verbatim: r)
                                    .scaledFont(size: 12)
                                    .foregroundStyle(Theme.muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            SpokenCorrectionText.text(corrected, flags: changes.corrected, ok: true, size: 20)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("spokenCheck.corrected")
                        }
                        Spacer(minLength: 0)
                        speaker(corrected)
                    }
                }
            } else if correction.isClean {
                Label {
                    Text(L("文法も語彙も合っています"))
                        .scaledFont(size: 14, weight: .semibold)
                        .foregroundStyle(Theme.foreground)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.ok)
                }
            }
            if !correction.intent.isEmpty {
                Text(L("言いたかったこと: \(correction.intent)"))
                    .scaledFont(size: 13)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var issues: some View {
        VStack(alignment: .leading, spacing: 12) {
            label(L("直す所"))
            ForEach(Array(correction.issues.enumerated()), id: \.offset) { n, issue in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: "\(n + 1)")
                            .scaledFont(size: 12, weight: .heavy, monospacedDigit: true)
                            .foregroundStyle(.white)
                            .frame(width: 22, height: 22)
                            .background(Theme.primary, in: Circle())
                        SpokenCorrectionTag(kind: issue.kind)
                        if issue.level == .minor {
                            Text(L("細かい点"))
                                .scaledFont(size: 11, weight: .semibold)
                                .foregroundStyle(Theme.muted)
                                .lineLimit(1)
                        }
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: issue.wrong)
                            .scaledFont(size: 17)
                            .foregroundStyle(Theme.muted)
                            .underline(color: Theme.destructive)
                        Image(systemName: "arrow.right")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(Theme.muted)
                            .accessibilityHidden(true)
                        Text(verbatim: issue.right)
                            .scaledFont(size: 17, weight: .semibold)
                            .foregroundStyle(Theme.ok)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    if !issue.why.isEmpty {
                        Text(issue.why)
                            .scaledFont(size: 14)
                            .foregroundStyle(Theme.foreground)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Theme.surface2.opacity(0.6), in: .rect(cornerRadius: 16, style: .continuous))
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("spokenCheck.issue.\(n)")
            }
        }
    }

    private func patternPart(_ pattern: SpokenCheck.Pattern) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            label(L("型の使い方"))
            if let formula, !formula.isEmpty {
                Text(verbatim: formula)
                    .scaledFont(size: 15, weight: .semibold)
                    .foregroundStyle(Theme.primaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Label {
                Text(patternTitle(pattern.use))
                    .scaledFont(size: 14, weight: .semibold)
                    .foregroundStyle(Theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: pattern.use == .right ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .foregroundStyle(pattern.use == .right ? Theme.ok : Theme.gold)
            }
            if !pattern.note.isEmpty {
                Text(pattern.note) // lang-ok: kept to the reader's language when the reply is read (SpokenCheck.Result.inReaderLanguage)
                    .scaledFont(size: 14)
                    .foregroundStyle(Theme.foreground)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityIdentifier("spokenCheck.pattern")
    }

    private func patternTitle(_ use: SpokenCheck.Pattern.Use) -> String {
        switch use {
        case .right: L("型を正しく使えています")
        case .wrong: L("型の使い方が違います")
        case .missing: L("型を使っていません")
        }
    }

    private func naturalPart(_ natural: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            label(L("もっと自然な言い方"))
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    if let r = reading(natural) {
                        Text(verbatim: r)
                            .scaledFont(size: 12)
                            .foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text(verbatim: natural)
                        .scaledFont(size: 19, weight: .semibold)
                        .foregroundStyle(Theme.foreground)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                speaker(natural)
            }
            if !correction.naturalWhy.isEmpty {
                Text(correction.naturalWhy)
                    .scaledFont(size: 14)
                    .foregroundStyle(Theme.foreground)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityIdentifier("spokenCheck.natural")
    }
}

/// While the correction is being made (a few seconds after the answer).
struct SpokenCheckingLine: View {
    var body: some View {
        HStack(spacing: 8) {
            ProgressView()
            Text(L("添削しています…"))
                .scaledFont(size: 13, weight: .semibold)
                .foregroundStyle(Theme.muted)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Theme.card, in: Capsule())
        .accessibilityIdentifier("spokenCheck.checking")
    }
}

/// The whole correction of the last try, as a page of its own: the three marks on top, then `SpokenCorrectionBody`.
struct SpokenCorrectionSheet: View {
    let turn: SpokenTurn
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                if let correction = turn.correction {
                    VStack(alignment: .leading, spacing: 16) {
                        SpokenCorrectionMarks(pronunciation: turn.pronunciationMark, grammar: correction.grammar,
                                              vocabulary: correction.vocabulary, size: 30)
                            .frame(maxWidth: .infinity)
                            .coachCard()
                        SpokenCorrectionBody(correction: correction, formula: turn.context.formula)
                            .coachCard()
                        Text(L("AI による添削です。聞き取った文字だけを送り、声は送っていません。"))
                            .scaledFont(size: 12)
                            .foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(16)
                    .frame(maxWidth: 640)
                    .frame(maxWidth: .infinity)
                }
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(L("添削"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("閉じる")) { dismiss() }
                }
            }
        }
        .onDisappear { SoundService.shared.stopSpeaking() }
    }
}
