import SwiftUI

/// 「聞いてから言う」 (`ToneVariants`): the word twice, A and B — one right, one with a syllable's tone changed — and the
/// learner picks the right one, then goes on to say it. Results go into the same listening counts as 聞き分け, so the
/// next changes aim at the pair this learner mixes up. When the word cannot be varied (一・不, no model recording), the
/// step passes straight on.
struct OwnWordListenView: View {
    let source: ReviewSpeak.Source
    let onDone: () -> Void

    @State private var player = LabPlayer()
    @State private var right: [Float] = []
    @State private var changed: [Float] = []
    @State private var change: ToneVariants.Change?
    @State private var rightIsA = Bool.random()
    @State private var chosenA: Bool?
    @State private var loading = true

    private var word: WordTones? { WordTones.make(headword: source.headword, zhuyin: source.zhuyin, pinyin: source.pinyin) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let word {
                VStack(spacing: 6) {
                    ZhuyinWordView(headword: word.headword, zhuyin: source.zhuyin, size: 34, weight: .heavy,
                                   color: Theme.foreground, pinyin: source.pinyin, language: "zh-TW")
                    Text(L("正しい言い方はどっち？"))
                        .scaledFont(size: 15, weight: .bold)
                        .foregroundStyle(Theme.foreground)
                    Text(L("1つは声調を1か所変えてあります。聞いてから言うと、言い方も良くなります。"))
                        .scaledFont(size: 12)
                        .foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity)
            }
            if loading {
                ProgressView().frame(maxWidth: .infinity)
            } else {
                HStack(spacing: 12) {
                    option(isA: true)
                    option(isA: false)
                }
                if let chosenA, let change, let word {
                    let ok = chosenA == rightIsA
                    let rightName = rightIsA ? "A" : "B", wrongName = rightIsA ? "B" : "A"
                    let char = word.syllables[safe: change.syllable]?.char ?? ""
                    Text(ok ? L("正解！") : L("正しいのは \(rightName) でした"))
                        .scaledFont(size: 16, weight: .heavy)
                        .foregroundStyle(ok ? Theme.ok : Theme.destructive)
                    Text(L("\(wrongName) は「\(char)」を\(ToneLabel.name(change.to))で言っています（正しくは\(ToneLabel.name(change.from))）。"))
                        .scaledFont(size: 13)
                        .foregroundStyle(Theme.foreground)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        Button {
                            player.play([AudioSamples.wav(right), AudioSamples.wav(changed)], gap: 0.5)
                        } label: {
                            Label(L("聞き比べる"), systemImage: "play.circle.fill")
                                .scaledFont(size: 14, weight: .bold)
                                .foregroundStyle(Theme.primaryInk)
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .background(Theme.primary.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(PressableStyle())
                        Button {
                            player.stop()
                            onDone()
                        } label: {
                            Label(L("言ってみる"), systemImage: "mic.fill")
                                .scaledFont(size: 15, weight: .bold)
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .background(Theme.primary, in: Capsule())
                        }
                        .buttonStyle(PressableStyle())
                        .accessibilityIdentifier("ownListen.say")
                    }
                }
            }
        }
        .coachCard()
        .task { await prepare() }
        .onDisappear { player.stop() }
    }

    /// One version: play it, and once both are heard, choose it.
    private func option(isA: Bool) -> some View {
        let samples = isA == rightIsA ? right : changed
        let picked = chosenA == isA
        return VStack(spacing: 8) {
            Button {
                player.play(samples: samples)
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.system(size: 22, weight: .semibold))
                    Text(verbatim: isA ? "A" : "B")
                        .scaledFont(size: 18, weight: .heavy)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 84)
                .background(Theme.primary, in: .rect(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(PressableStyle(scale: 0.95))
            .accessibilityLabel(isA ? L("A を聞く") : L("B を聞く"))
            Button {
                choose(isA)
            } label: {
                Text(isA ? L("A が正しい") : L("B が正しい"))
                    .scaledFont(size: 14, weight: .bold)
                    .foregroundStyle(picked ? .white : Theme.primaryInk)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(picked ? (isA == rightIsA ? Theme.ok : Theme.destructive) : Theme.primary.opacity(0.12),
                                in: Capsule())
            }
            .buttonStyle(PressableStyle())
            .disabled(chosenA != nil)
        }
    }

    private func choose(_ isA: Bool) {
        guard chosenA == nil, let change else { return }
        chosenA = isA
        let ok = isA == rightIsA
        var stats = ListeningRecords.current
        stats.record(heard: [change.from], chose: [ok ? change.from : change.to])
        ListeningRecords.save(stats)
        if ok { Haptics.success() } else { Haptics.warning() }
    }

    private func prepare() async {
        guard let word,
              let change = ToneVariants.pick(word.headword, tones: word.syllables.map(\.tone),
                                             worstPair: ListeningRecords.current.worstPair.map { ($0.0, $0.1) }),
              let clip = await ModelVoice.load(word), let range = ToneVariants.range(of: clip.take) else {
            onDone()
            return
        }
        let take = clip.take, samples = clip.samples
        let made = await Task.detached(priority: .userInitiated) {
            ToneVariants.make(samples, take: take, range: range, change: change)
        }.value
        guard let made, !made.isEmpty else {
            onDone()
            return
        }
        right = samples
        changed = made
        self.change = change
        loading = false
        player.play([AudioSamples.wav(rightIsA ? right : changed), AudioSamples.wav(rightIsA ? changed : right)], gap: 0.7)
    }
}
