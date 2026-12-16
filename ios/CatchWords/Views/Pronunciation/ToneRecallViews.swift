import SwiftUI

/// 「声調を覚えているか」 (`ToneMemory`): today's words one by one, without their reading — a tone picked for every
/// syllable, then the answer with the reading and the word's voice. On the daily pronunciation practice page.
struct ToneRecallCard: View {
    let words: [ReviewSpeak.Source]

    @State private var index = 0
    @State private var picked: [Int: Int] = [:]
    @State private var checked = false
    @State private var rightCount = 0

    private var current: ReviewSpeak.Source? { words[safe: index] }
    private var tones: WordTones? {
        current.flatMap { WordTones.make(headword: $0.headword, zhuyin: $0.zhuyin, pinyin: $0.pinyin) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Label(L("声調を覚えているか"), systemImage: "brain.head.profile")
                    .scaledFont(size: 15, weight: .bold)
                    .foregroundStyle(Theme.foreground)
                Spacer(minLength: 4)
                if index < words.count {
                    Text(verbatim: "\(index + 1) / \(words.count)")
                        .scaledFont(size: 12, weight: .bold, monospacedDigit: true)
                        .foregroundStyle(Theme.muted)
                }
            }
            if let current, let tones {
                question(current, tones)
            } else {
                done
            }
        }
        .coachCard()
        .accessibilityIdentifier("toneRecall.card")
    }

    // MARK: - One word

    private func question(_ source: ReviewSpeak.Source, _ word: WordTones) -> some View {
        let all = word.syllables.indices.allSatisfy { picked[$0] != nil }
        return VStack(alignment: .leading, spacing: 12) {
            if !source.meaning.isEmpty {
                Text(verbatim: source.meaning) // lang-ok: ReviewSpeakView.sources already passed it through ReaderLanguage.gloss
                    .scaledFont(size: 13)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(word.syllables.enumerated()), id: \.offset) { k, syllable in
                row(k, syllable)
            }
            if checked {
                let ok = ToneMemory.isRight(word.syllables.indices.map { picked[$0] ?? 0 }, word: word)
                Text(ok ? L("正解。次は少し間を空けて聞きます") : L("明日もう一度、この語の声調を聞きます"))
                    .scaledFont(size: 13, weight: .bold)
                    .foregroundStyle(ok ? Theme.ok : Theme.destructive)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button {
                        SoundService.shared.speak(word.headword)
                    } label: {
                        Label(L("聞く"), systemImage: "speaker.wave.2.fill")
                            .scaledFont(size: 14, weight: .bold)
                            .foregroundStyle(Theme.primaryInk)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(Theme.primary.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(PressableStyle())
                    Button {
                        next()
                    } label: {
                        Text(index + 1 < words.count ? L("次の語へ") : L("終わる"))
                            .scaledFont(size: 15, weight: .bold)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(Theme.primary, in: Capsule())
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityIdentifier("toneRecall.next")
                }
            } else {
                Button {
                    check(word)
                } label: {
                    Text(L("答え合わせ"))
                        .scaledFont(size: 15, weight: .bold)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Theme.primary.opacity(all ? 1 : 0.35), in: Capsule())
                }
                .buttonStyle(PressableStyle())
                .disabled(!all)
                .accessibilityIdentifier("toneRecall.check")
            }
        }
    }

    /// One syllable: its character (after the answer, its reading too) and the five tones to pick from.
    private func row(_ k: Int, _ syllable: WordTones.Syllable) -> some View {
        HStack(spacing: 6) {
            VStack(spacing: 0) {
                Text(verbatim: syllable.char)
                    .scaledFont(size: 26, weight: .heavy)
                    .foregroundStyle(Theme.foreground)
                Text(verbatim: checked ? syllable.pinyin : " ")
                    .scaledFont(size: 12, weight: .semibold)
                    .foregroundStyle(Theme.primaryInk)
            }
            .frame(width: 52)
            ForEach(1...5, id: \.self) { tone in
                choice(k, tone, right: syllable.tone)
            }
        }
    }

    private func choice(_ k: Int, _ tone: Int, right: Int) -> some View {
        let isPicked = picked[k] == tone
        let showsRight = checked && tone == right
        let showsWrong = checked && isPicked && tone != right
        let tint: Color = showsRight ? Theme.ok : (showsWrong ? Theme.destructive : Theme.primaryInk)
        let fill: Double = showsRight || showsWrong ? 0.18 : (isPicked ? 0.2 : 0.06)
        return Button {
            guard !checked else { return }
            picked[k] = tone
            Haptics.selection()
        } label: {
            VStack(spacing: 3) {
                if tone == 5 {
                    Circle()
                        .fill(tint)
                        .frame(width: 6, height: 6)
                        .frame(width: 26, height: 18)
                } else {
                    ToneGlyph(tone: tone)
                        .stroke(tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                        .frame(width: 26, height: 18)
                }
                Text(verbatim: tone == 5 ? "·" : "\(tone)")
                    .scaledFont(size: 11, weight: .heavy, monospacedDigit: true)
                    .foregroundStyle(tint)
            }
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(tint.opacity(fill), in: .rect(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(tint.opacity(isPicked && !checked ? 0.9 : 0), lineWidth: 1.5))
        }
        .buttonStyle(PressableStyle(scale: 0.94))
        .accessibilityLabel(ToneLabel.name(tone))
        .accessibilityIdentifier("toneRecall.tone.\(k).\(tone)")
    }

    private func check(_ word: WordTones) {
        let ok = ToneMemory.isRight(word.syllables.indices.map { picked[$0] ?? 0 }, word: word)
        ToneMemoryRecords.answer(word.headword, right: ok)
        if ok { rightCount += 1 }
        checked = true
        if ok { Haptics.success() } else { Haptics.warning() }
        SoundService.shared.speak(word.headword)
    }

    private func next() {
        picked = [:]
        checked = false
        index += 1
    }

    // MARK: - After the last word

    private var done: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("\(words.count) 語のうち \(rightCount) 語を覚えていました"))
                .scaledFont(size: 16, weight: .heavy)
                .foregroundStyle(Theme.foreground)
                .fixedSize(horizontal: false, vertical: true)
            Text(L("覚えていた語は間を空けて、間違えた語は明日もう一度聞きます。"))
                .scaledFont(size: 13)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
