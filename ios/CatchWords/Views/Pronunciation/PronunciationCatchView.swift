import SwiftUI

/// 段3「発音でキャッチ」の試作 (developers only until integration): pick one of your words, then catch it by saying it —
/// the cut-out floats inside the app's own blue-white ring (the scan's light, `ScanGlow`; no other company's ball or
/// character), the ring breathes with the voice, and closes on the word when it is caught. At integration this stage
/// sits between choosing the word and the GET moment of a real catch; here nothing in the dex changes.
struct PronunciationCatchView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(DexStore.self) private var dex
    @State private var records = CatchRecords.all()
    @State private var picked: Sticker?

    var body: some View {
        NavigationStack {
            Group {
                if let picked, let tones = Self.tones(picked) {
                    CatchStage(sticker: picked, word: tones, zhuyin: picked.word?.readingZhuyin,
                               pinyin: picked.word?.pinyin) { record in
                        CatchRecords.set(record, for: picked.id)
                        records = CatchRecords.all()
                    }
                } else {
                    list
                }
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(L("発音でキャッチ"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if picked != nil {
                        Button(L("戻る")) { picked = nil }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("閉じる")) { dismiss() }
                }
            }
        }
    }

    static func tones(_ s: Sticker) -> WordTones? {
        guard let w = s.word else { return nil }
        return WordTones.make(headword: w.headword, zhuyin: w.readingZhuyin, pinyin: w.pinyin)
    }

    private var list: some View {
        let words = dex.stickers.filter { s in
            (s.word?.language ?? "zh-TW") == "zh-TW" && !s.id.hasPrefix("sample-") && Self.tones(s) != nil
        }
            .sorted { $0.takenAt > $1.takenAt }
            .prefix(60)
        return ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text(L("撮った物を1つ選んで、言ってキャッチしてみましょう（試作なので図鑑は変わりません）"))
                    .scaledFont(size: 13)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(Array(words)) { s in
                    Button { picked = s } label: { row(s) }
                        .buttonStyle(PressableStyle())
                }
            }
            .padding(16)
        }
    }

    private func row(_ s: Sticker) -> some View {
        let pic = dex.dexPicture(of: s)
        let record = records[s.id]
        return HStack(spacing: 12) {
            StickerImage(path: pic?.path, url: dex.url(for: pic?.path), contentMode: .fit, maxPoints: 52)
                .frame(width: 52, height: 52)
                .saturation(record?.state == .escaped ? 0 : 1)
                .opacity(record?.state == .escaped ? 0.45 : 1)
            Text(verbatim: s.word?.headword ?? "")
                .scaledFont(size: 18, weight: .bold)
                .foregroundStyle(Theme.foreground)
            Spacer()
            if let record {
                Text(Self.badge(record))
                    .scaledFont(size: 12, weight: .bold)
                    .foregroundStyle(record.state == .caught ? Theme.ok : Theme.muted)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Theme.secondary, in: Capsule())
            }
        }
        .padding(10)
        .background(Theme.card, in: .rect(cornerRadius: 16, style: .continuous))
    }

    static func badge(_ r: CatchRecord) -> String {
        switch r.state {
        case .caught: L("キャッチ済み")
        case .escaped: L("影（明日また挑戦）")
        case .waiting: L("あとで言う")
        }
    }
}

/// One word's catch: the ring, the model, the mic, three tries.
private struct CatchStage: View {
    let sticker: Sticker
    let word: WordTones
    let zhuyin: String?
    let pinyin: String?
    let onRecord: (CatchRecord) -> Void

    enum Phase: Equatable {
        case ready
        case listening
        case judging
        case missed(String)
        case caught(PronunciationCatch.Tier, Int)
        case escaped
        case waiting
    }

    @Environment(DexStore.self) private var dex
    @Environment(\.appReduceMotion) private var reduceMotion
    @State private var recorder = VoiceRecorder()
    @State private var player = LabPlayer()
    @State private var range: SpeakerRange? = LearnerVoiceRange.current
    @State private var reference: NativeReference?
    @State private var phase: Phase = .ready
    @State private var triesLeft = PronunciationCatch.tries
    @State private var closing = false
    @State private var micDenied = false

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                if range == nil {
                    VoiceRangeCard(recorder: recorder, hasRange: false) { measured in
                        LearnerVoiceRange.save(measured)
                        range = measured
                    } onCancel: {}
                } else {
                    stage
                    wordLine
                    status
                    controls
                }
            }
            .padding(16)
        }
        .task {
            reference = await NativeReferenceLoader.load(word)
            if let model = await SoundService.shared.pronunciationAudio(for: word.headword) { player.play(data: model) }
        }
        .onDisappear {
            recorder.cancel()
            player.stop()
        }
    }

    // MARK: Stage

    private var stage: some View {
        let pic = dex.dexPicture(of: sticker)
        let escaped = phase == .escaped
        return ZStack {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(LinearGradient(colors: [Theme.navyDeep, Theme.navyCard], startPoint: .top, endPoint: .bottom))
            StickerImage(path: pic?.path, url: dex.url(for: pic?.path, preferThumb: false), contentMode: .fit)
                .frame(width: 170, height: 170)
                .saturation(escaped ? 0 : 1)
                .brightness(escaped ? -0.5 : 0)
                .opacity(escaped ? 0.5 : 1)
                .scaleEffect(closing ? 0.9 : 1)
                .offset(x: missedShake)
                .animation(.spring(response: 0.3, dampingFraction: 0.35), value: missedKey)
            CatchRingView(level: recorder.phase == .recording ? recorder.meter : 0, closing: closing,
                          dimmed: escaped || phase == .waiting, reduceMotion: reduceMotion)
                .allowsHitTesting(false)
            if case .caught(let tier, _) = phase {
                Text(Self.tierName(tier))
                    .scaledFont(size: 34, weight: .heavy)
                    .foregroundStyle(.white)
                    .shadow(color: Color(red: 0.4, green: 0.75, blue: 1), radius: 14)
                    .offset(y: 118)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .frame(height: 300)
    }

    /// Shakes the cut-out a little after a miss.
    private var missedShake: CGFloat {
        if case .missed = phase { return triesLeft % 2 == 0 ? 6 : -6 }
        return 0
    }

    private var missedKey: Int { triesLeft }

    private var wordLine: some View {
        HStack(alignment: .hanCenter, spacing: 12) {
            ZhuyinWordView(headword: word.headword, zhuyin: zhuyin, size: 34, weight: .heavy, pinyin: pinyin,
                           language: "zh-TW")
            Button {
                Task {
                    if let model = await SoundService.shared.pronunciationAudio(for: word.headword) { player.play(data: model) }
                }
            } label: {
                Image(systemName: "speaker.wave.2.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.primaryInk)
                    .frame(width: 44, height: 44)
                    .background(Theme.primary.opacity(0.12), in: Circle())
            }
            .buttonStyle(PressableStyle(scale: 0.9))
            .accessibilityLabel(L("手本を聞く"))
        }
    }

    @ViewBuilder
    private var status: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                ForEach(0..<PronunciationCatch.tries, id: \.self) { i in
                    Circle()
                        .fill(i < triesLeft ? Theme.primary : Theme.border)
                        .frame(width: 10, height: 10)
                }
            }
            .accessibilityLabel(L("のこり \(triesLeft) 回"))
            Text(statusText)
                .scaledFont(size: 15, weight: .semibold)
                .foregroundStyle(Theme.foreground)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if micDenied {
                Text(L("マイクの使用が許可されていません。設定でマイクをオンにすると、発音をチェックできます。"))
                    .scaledFont(size: 13, weight: .semibold)
                    .foregroundStyle(Theme.destructive)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private var statusText: String {
        switch phase {
        case .ready: L("手本を聞いてから、マイクを押して言ってみましょう")
        case .listening: L("話し終わると自動で止まります")
        case .judging: L("分析しています…")
        case .missed(let advice): advice
        case .caught(_, let score): L("キャッチ！（\(score)点）試作なので図鑑はそのままです")
        case .escaped: L("逃げられた…。影として図鑑に残り、明日からもう一度挑戦できます（試作）")
        case .waiting: L("保留にしました。ホームの「まだキャッチしていない物」で待っています（試作）")
        }
    }

    @ViewBuilder
    private var controls: some View {
        switch phase {
        case .caught, .escaped, .waiting:
            Button {
                withAnimation(.easeOut(duration: 0.3)) {
                    triesLeft = PronunciationCatch.tries
                    closing = false
                    phase = .ready
                }
            } label: {
                Text(L("もう一度試す"))
                    .scaledFont(size: 16, weight: .bold)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Theme.primary, in: Capsule())
            }
            .buttonStyle(PressableStyle())
        default:
            VStack(spacing: 12) {
                Button(action: toggle) {
                    ZStack {
                        Circle().fill(recorder.phase == .recording ? Theme.destructive : Theme.primary)
                        if phase == .judging {
                            ProgressView().tint(.white)
                        } else {
                            Image(systemName: recorder.phase == .recording ? "stop.fill" : "mic.fill")
                                .font(.system(size: 28, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                    }
                    .frame(width: 76, height: 76)
                    .shadow(color: Theme.primary.opacity(0.3), radius: 10, y: 4)
                }
                .buttonStyle(PressableStyle(scale: 0.92))
                .disabled(phase == .judging || reference == nil)
                .accessibilityLabel(recorder.phase == .recording ? L("止める") : L("話す"))
                Button(L("あとで言う")) {
                    recorder.cancel()
                    withAnimation(.easeOut(duration: 0.3)) { phase = .waiting }
                    onRecord(CatchRecord(state: .waiting, at: Date(), score: nil))
                }
                .scaledFont(size: 14, weight: .semibold)
                .disabled(recorder.phase == .recording || phase == .judging)
            }
        }
    }

    // MARK: Actions

    private func toggle() {
        if recorder.phase == .recording {
            recorder.stop()
            return
        }
        player.stop()
        micDenied = false
        Task {
            guard await VoiceRecorder.requestPermission() else {
                micDenied = true
                return
            }
            do {
                phase = .listening
                try recorder.start { samples in judge(samples) }
            } catch {
                phase = .ready
            }
        }
    }

    private func judge(_ samples: [Float]) {
        guard let range, let band = reference?.band else { return }
        phase = .judging
        let n = word.syllables.count
        Task {
            let measured = await Task.detached(priority: .userInitiated) {
                ProsodyAnalyzer.analyzeWithTrace(samples, syllables: n)
            }.value
            let heard = await Self.recognize(samples, headword: word.headword)
            guard let measured,
                  let score = ProsodyScore.score(NormalizedSyllable.make(measured.take, range: range), against: band) else {
                miss(L("うまく聞き取れませんでした。静かな所で、少し大きな声ではっきり言ってみてください。"))
                return
            }
            switch PronunciationCatch.outcome(score: score.total, heard: heard) {
            case .caught(let tier):
                Haptics.success()
                withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.45, dampingFraction: 0.6)) {
                    closing = true
                    phase = .caught(tier, score.total)
                }
                onRecord(CatchRecord(state: .caught, at: Date(), score: score.total))
            case .otherWord(let text):
                miss(L("「\(text)」に聞こえました。手本をもう一度聞いてみましょう"))
            case .below:
                miss(L("\(score.total)点。") + PronunciationCoachView.adviceText(score.advice, word: word))
            }
        }
    }

    private func miss(_ advice: String) {
        Haptics.wrong()
        let left = triesLeft - 1
        withAnimation(.easeOut(duration: 0.3)) {
            triesLeft = left
            phase = left > 0 ? .missed(advice) : .escaped
        }
        if left == 0 { onRecord(CatchRecord(state: .escaped, at: Date(), score: nil)) }
    }

    /// The phone's own recognition of the try (never sent anywhere): the word, another word, or not available here.
    static func recognize(_ samples: [Float], headword: String) async -> PronunciationCatch.Heard {
        guard await WordRecognizer.authorize() else { return .unavailable }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("catch-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        guard (try? AudioSamples.wav(samples).write(to: url)) != nil else { return .unavailable }
        guard let heard = await WordRecognizer.recognize(url) else { return .unavailable }
        return WordRecognizer.matches(heard.text, headword: headword) ? .word : .other(heard.text)
    }

    static func tierName(_ tier: PronunciationCatch.Tier) -> String {
        switch tier {
        case .nice: L("ナイス！")
        case .great: L("グレート！")
        case .excellent: L("エクセレント！")
        }
    }
}

/// The catch ring: the scan's blue-white light (`ScanGlow`) as a circle round the word. It breathes with the voice while
/// the learner speaks and draws in onto the word when it is caught.
private struct CatchRingView: View {
    let level: Double
    let closing: Bool
    let dimmed: Bool
    let reduceMotion: Bool

    var body: some View {
        TimelineView(.animation(paused: reduceMotion || dimmed)) { context in
            Canvas { ctx, size in
                let t = context.date.timeIntervalSinceReferenceDate
                let centre = CGPoint(x: size.width / 2, y: size.height / 2)
                let base: CGFloat = closing ? 98 : 128
                let breath: CGFloat = reduceMotion ? 0 : CGFloat(sin(t * 2.2)) * 3
                let radius = base + breath + CGFloat(level) * 14
                let ring = Path(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius, width: 2 * radius, height: 2 * radius))
                ScanGlow.stroke(&ctx, ring, box: ring.boundingRect, alpha: dimmed ? 0.25 : 1, scale: closing ? 1.6 : 1.2)
                if !reduceMotion && !dimmed {
                    // A spark running round the ring.
                    let angle = t * 1.6
                    let spark = CGPoint(x: centre.x + radius * CGFloat(cos(angle)), y: centre.y + radius * CGFloat(sin(angle)))
                    var glow = ctx
                    glow.addFilter(.blur(radius: 6))
                    glow.fill(Path(ellipseIn: CGRect(x: spark.x - 7, y: spark.y - 7, width: 14, height: 14)),
                              with: .color(Color(red: 0.75, green: 0.9, blue: 1)))
                }
            }
        }
    }
}
