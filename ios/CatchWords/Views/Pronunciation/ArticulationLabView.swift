import SwiftUI

/// 段7・10「口と舌の 3D」（開発者だけの試作、オーナー 2026-11-29「口の形や口の周りの筋肉…口内の舌の位置、空気の通り方…ネイティブとの
/// 比較、数値…何%足りないとか…360度」）: say a word; the turnable 3D side view shows the model's tongue and lips (blue, glowing)
/// over yours (solid), syllable by syllable, with how much is missing and the one thing to change. The tongue comes from
/// your voice's resonances (an estimate), the lips and the muscles around the mouth from the Face ID camera when it is on,
/// the breath from the consonant's timing. Nothing leaves the phone; the voice and the face are kept only while the
/// screen is open.
struct ArticulationLabView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(DexStore.self) private var dex
    @State private var scene = VocalTractScene()
    @State private var recorder = VoiceRecorder()
    @State private var mouth = MouthTracker()
    @State private var useCamera = false
    @State private var wordIndex = 0
    @State private var syllable = 0
    @State private var result: Measured?
    @State private var working = false
    @State private var problem: String?
    /// The lips while recording, with when (seconds from the start).
    @State private var faceTrack: [(t: Double, shape: MouthShape, blend: [String: Double])] = []

    struct Measured {
        var take: ProsodyTake
        var gaps: [VowelGap?]
        var onsets: [ConsonantMeasure.Onset]
        /// Per syllable, the lips and muscles seen by the camera (nil: camera off or no face).
        var lips: [MouthShape?]
        var muscles: [[FacialMuscle: Double]?]
    }

    private var words: [WordTones] {
        ReviewSpeakView.sources(dex).prefix(60).compactMap { WordTones.make(headword: $0.headword, zhuyin: $0.zhuyin, pinyin: $0.pinyin) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let word = words[safe: wordIndex] {
                        wordPicker(word)
                        stage(word)
                        controls(word)
                        if let problem {
                            Text(problem).scaledFont(size: 13).foregroundStyle(Theme.destructive)
                        }
                        if let result { details(word, result) }
                        legend
                    } else {
                        Text(L("図鑑に台湾華語の単語があると、ここで試せます。"))
                            .scaledFont(size: 14)
                            .foregroundStyle(Theme.muted)
                    }
                }
                .padding(16)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(L("口と舌の3D（試作）"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button(L("閉じる")) { dismiss() } }
            }
            .onAppear { refresh() }
            .onDisappear {
                recorder.cancel()
                mouth.stop()
                faceTrack = []
            }
            .onChange(of: mouth.blend) { _, values in
                guard recorder.phase == .recording, !values.isEmpty else { return }
                faceTrack.append((Date().timeIntervalSince(recorder.startedAt), mouth.raw, values))
            }
        }
    }

    // MARK: - Parts

    private func wordPicker(_ word: WordTones) -> some View {
        HStack(spacing: 10) {
            Button {
                wordIndex = (wordIndex - 1 + max(words.count, 1)) % max(words.count, 1)
                reset()
            } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
            VStack(spacing: 2) {
                Text(word.headword)
                    .scaledFont(size: 28, weight: .heavy)
                    .foregroundStyle(Theme.foreground)
                Text(verbatim: word.syllables.map(\.pinyin).joined(separator: " "))
                    .scaledFont(size: 14)
                    .foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity)
            Button {
                wordIndex = (wordIndex + 1) % max(words.count, 1)
                reset()
            } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
        }
        .foregroundStyle(Theme.primaryInk)
    }

    private func stage(_ word: WordTones) -> some View {
        VStack(spacing: 8) {
            VocalTractView(model: scene)
                .frame(height: 320)
                .background(
                    RadialGradient(colors: [Theme.primary.opacity(0.12), .clear], center: .center, startRadius: 10, endRadius: 220)
                )
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .overlay(alignment: .bottomTrailing) {
                    HStack(spacing: 6) {
                        viewButton(L("横"), .side)
                        viewButton(L("斜め"), .angled)
                        viewButton(L("正面"), .front)
                    }
                    .padding(8)
                }
            Text(L("指で回すと、360度どこからでも見られます。"))
                .scaledFont(size: 11)
                .foregroundStyle(Theme.muted)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(word.syllables.enumerated()), id: \.offset) { k, s in
                        Button {
                            syllable = k
                            refresh()
                        } label: {
                            VStack(spacing: 0) {
                                Text(s.char).scaledFont(size: 18, weight: .bold)
                                Text(verbatim: s.pinyin).scaledFont(size: 11)
                            }
                            .foregroundStyle(syllable == k ? .white : Theme.primaryInk)
                            .frame(minWidth: 52, minHeight: 50)
                            .background(syllable == k ? Theme.primary : Theme.primary.opacity(0.12),
                                        in: RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func viewButton(_ title: String, _ view: VocalTractScene.View) -> some View {
        Button { scene.look(view) } label: {
            Text(title)
                .scaledFont(size: 12, weight: .bold)
                .foregroundStyle(Theme.primaryInk)
                .padding(.horizontal, 10)
                .frame(minHeight: 32)
                .background(.ultraThinMaterial, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func controls(_ word: WordTones) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if MouthTracker.isSupported {
                Toggle(isOn: $useCamera) {
                    Text(L("唇と口の筋肉もカメラで見る"))
                        .scaledFont(size: 14, weight: .semibold)
                }
                .tint(Theme.primary)
                .onChange(of: useCamera) { _, on in
                    if on { mouth.start() } else { mouth.stop() }
                }
            }
            Button {
                if recorder.phase == .recording { recorder.stop() } else { record(word) }
            } label: {
                Label(recorder.phase == .recording ? L("止める") : L("言ってみる"),
                      systemImage: recorder.phase == .recording ? "stop.fill" : "mic.fill")
                    .scaledFont(size: 16, weight: .bold)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Theme.primary, in: Capsule())
            }
            .buttonStyle(PressableStyle())
            .disabled(working)
            if working { ProgressView().frame(maxWidth: .infinity) }
        }
        .coachCard()
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 14) {
                Label { Text(L("手本")) } icon: { Circle().fill(Color(red: 0.25, green: 0.62, blue: 1)).frame(width: 10, height: 10) }
                Label { Text(L("あなた")) } icon: { Circle().fill(Color(red: 0.95, green: 0.55, blue: 0.58)).frame(width: 10, height: 10) }
            }
            .scaledFont(size: 12, weight: .semibold)
            Text(L("舌は手本の形だけ（あなたの舌の推定は準備中）、唇と筋肉はカメラ（オンの時）、息は子音の時間から。手本の形は、ネイティブの録音（ラボ）が無い所は教科書の形です。"))
                .scaledFont(size: 11)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Numbers and advice for the chosen syllable

    private func details(_ word: WordTones, _ r: Measured) -> some View {
        let parts = PinyinParts.parse(word.syllables[safe: syllable]?.pinyin ?? "")
        let gap = r.gaps[safe: syllable] ?? nil
        let onset = r.onsets[safe: syllable]
        return VStack(alignment: .leading, spacing: 12) {
            if !TongueEstimate.ready, parts?.nucleus != nil {
                Text(L("舌の位置の推定は準備中です。ネイティブの声で確かめたところ、いまの推定ではネイティブにも直しが出てしまうため、精度が上がるまで手本の舌（青）だけを見せます。"))
                    .scaledFont(size: 12)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let gap {
                meterRow(L("舌の高さ"), mine: gap.learner.tongueHeight, model: gap.model.tongueHeight)
                meterRow(L("舌の前後（奥ほど右）"), mine: gap.learner.tongueBack, model: gap.model.tongueBack)
                Text(tongueAdvice(gap))
                    .scaledFont(size: 15, weight: .bold)
                    .foregroundStyle(Theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
            } else if parts?.nucleus != nil {
                Text(L("この音節の母音は測れませんでした。もう少しはっきり、長めに言ってみてください。"))
                    .scaledFont(size: 13)
                    .foregroundStyle(Theme.muted)
            }
            if let parts, parts.kind == .aspirated || parts.kind == .unaspirated, let onset {
                breathRow(parts, onset)
            }
            if let parts, !Self.unmeasuredHints(parts).isEmpty {
                unmeasuredRows(Self.unmeasuredHints(parts))
            }
            if let lips = r.lips[safe: syllable] ?? nil, let vowel = parts?.nucleus {
                musclesRows(vowel, lips: lips, muscles: (r.muscles[safe: syllable] ?? nil) ?? [:])
            } else if useCamera {
                Text(L("顔が見えなかったので、唇は手本の形のままです。"))
                    .scaledFont(size: 12)
                    .foregroundStyle(Theme.muted)
            }
        }
        .coachCard()
    }

    private func meterRow(_ title: String, mine: Double, model: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).scaledFont(size: 12, weight: .semibold).foregroundStyle(Theme.muted)
                Spacer()
                Text(verbatim: "\(Int((mine * 100).rounded()))% / \(Int((model * 100).rounded()))%")
                    .scaledFont(size: 12, weight: .bold, monospacedDigit: true)
                    .foregroundStyle(Theme.foreground)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.surface2)
                    Capsule().fill(Color(red: 0.95, green: 0.55, blue: 0.58)).frame(width: geo.size.width * mine)
                    Rectangle().fill(Color(red: 0.25, green: 0.62, blue: 1)).frame(width: 3, height: 18)
                        .offset(x: geo.size.width * model - 1.5)
                }
            }
            .frame(height: 12)
        }
    }

    private func tongueAdvice(_ gap: VowelGap) -> String {
        switch gap.fix {
        case .none: return L("舌の位置は手本の範囲です。")
        case .raiseTongue: return L("舌をあと \(gap.shortfall(\.closeness))% 上げて、口を少し閉じましょう。")
        case .lowerTongue: return L("舌を下げて、口をもう少し大きく開けましょう。")
        case .tongueBack: return L("舌をあと \(gap.shortfall(\.backness))% 奥へ引きましょう。")
        case .tongueFront: return L("舌をもう少し前へ出しましょう（舌先を下の歯の裏へ）。")
        }
    }

    private func breathRow(_ parts: PinyinParts, _ onset: ConsonantMeasure.Onset) -> some View {
        let ms = onset.vot.map { Int(($0 * 1000).rounded()) }
        let verdict = ConsonantMeasure.judge(parts.kind, vot: onset.vot)
        let line = Int(ConsonantMeasure.aspirationLine * 1000)
        return VStack(alignment: .leading, spacing: 4) {
            Text(L("息（\(parts.initial)）"))
                .scaledFont(size: 12, weight: .semibold)
                .foregroundStyle(Theme.muted)
            Text(ms.map { L("息から声まで \($0) ms（境目 \(line) ms）") } ?? L("息の音が聞こえませんでした"))
                .scaledFont(size: 14, weight: .bold, monospacedDigit: true)
                .foregroundStyle(Theme.foreground)
            Text(breathAdvice(parts.kind, verdict))
                .scaledFont(size: 13)
                .foregroundStyle(verdict == .right ? Theme.ok : Theme.foreground)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func breathAdvice(_ kind: ConsonantMeasure.Kind, _ v: ConsonantMeasure.Aspiration?) -> String {
        switch (kind, v) {
        case (_, .some(.right)): return L("息の強さは手本どおりです。")
        case (.aspirated, _): return L("口の前に手を当てて、息がはっきり当たるくらい強く出してから声を出しましょう。")
        case (.unaspirated, _): return L("息を出さずに、すぐ声を出しましょう（濁った音にはしません）。")
        default: return ""
        }
    }

    /// Sounds the app cannot measure yet (f, the curled zh ch sh r, the n / ng at the end): one line on how to make them
    /// and no number, the same rule as the hexagon (`docs/pronunciation-articulation.md` §3).
    static func unmeasuredHints(_ parts: PinyinParts) -> [String] {
        var hints: [String] = []
        switch parts.initial {
        case "f": hints.append(L("上の歯で下唇を軽くかんで、息を出しましょう。"))
        case "zh", "ch", "sh":
            hints.append(L("舌先を上の歯ぐきの後ろへ立てましょう。舌の真ん中は上げません（『シ』にしない）。台湾では強く反らなくて大丈夫です。"))
        case "r": hints.append(L("舌先を上げたまま、どこにも当てずに、弾かずに声を伸ばしましょう。"))
        default: break
        }
        if parts.final.hasSuffix("ng") {
            hints.append(L("最後は口を開けたまま、舌の奥を上あごの奥に付けて終えましょう。"))
        } else if parts.final.hasSuffix("n") {
            hints.append(L("最後に舌先を上の歯ぐきにぴたっと付けて終えましょう。"))
        }
        return hints
    }

    private func unmeasuredRows(_ hints: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(hints, id: \.self) { hint in
                Text(hint) // lang-ok: L() の画面の文
                    .scaledFont(size: 14, weight: .bold)
                    .foregroundStyle(Theme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(L("この音はまだ測れないので、点は出しません。青い手本の形をまねしてください。"))
                .scaledFont(size: 12)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func musclesRows(_ vowel: MouthVowel, lips: MouthShape, muscles: [FacialMuscle: Double]) -> some View {
        let roles = MuscleTargets.current(vowel).muscles.sorted { $0.value > $1.value }.prefix(3)
        return VStack(alignment: .leading, spacing: 6) {
            Text(MuscleText.basis(MuscleTargets.native(vowel)))
                .scaledFont(size: 12, weight: .semibold)
                .foregroundStyle(Theme.muted)
            if let native = MuscleTargets.native(vowel) {
                lipRow(L("口の開き"), lips.open, native.lips.open, more: L("口をもっと開けましょう。"),
                       less: L("口を少し閉じましょう。"))
                lipRow(L("唇の丸め"), lips.round, native.lips.round, more: L("唇をもっと丸く、前へ突き出しましょう。"),
                       less: L("唇の丸めをゆるめましょう。"))
                lipRow(L("唇を横に引く"), lips.spread, native.lips.spread, more: L("唇をもっと横に引きましょう。"),
                       less: L("唇を横に引きすぎています。"))
            }
            ForEach(Array(roles), id: \.key) { muscle, target in
                let mine = muscles[muscle] ?? 0
                HStack {
                    Text(MuscleText.name(muscle)).scaledFont(size: 13, weight: .semibold)
                    Spacer()
                    Text(verbatim: "\(Int((mine * 100).rounded()))% / \(Int((target * 100).rounded()))%")
                        .scaledFont(size: 12, weight: .bold, monospacedDigit: true)
                        .foregroundStyle(abs(mine - target) <= 0.15 ? Theme.ok : Theme.foreground)
                }
                if mine < target - 0.15 {
                    Text(L("あと \(Int(((target - mine) * 100).rounded()))%: \(MuscleText.action(muscle))"))
                        .scaledFont(size: 12)
                        .foregroundStyle(Theme.primaryInk)
                } else if mine > target + 0.15 {
                    Text(L("\(Int(((mine - target) * 100).rounded()))% 強すぎ: \(MuscleText.relax(muscle))"))
                        .scaledFont(size: 12)
                        .foregroundStyle(Theme.primaryInk)
                }
            }
        }
    }

    /// One lip measure against the natives' (ARKit's 0…1): how far off in percent and what to do.
    @ViewBuilder
    private func lipRow(_ title: String, _ mine: Double, _ want: Double, more: String, less: String) -> some View {
        let gap = mine - want
        HStack {
            Text(title).scaledFont(size: 13, weight: .semibold)
            Spacer()
            Text(verbatim: "\(Int((mine * 100).rounded()))% / \(Int((want * 100).rounded()))%")
                .scaledFont(size: 12, weight: .bold, monospacedDigit: true)
                .foregroundStyle(abs(gap) <= MouthCoach.tolerance ? Theme.ok : Theme.foreground)
        }
        if gap < -MouthCoach.tolerance {
            Text(L("あと \(Int((-gap * 100).rounded()))%: \(more)"))
                .scaledFont(size: 12)
                .foregroundStyle(Theme.primaryInk)
        } else if gap > MouthCoach.tolerance {
            Text(L("\(Int((gap * 100).rounded()))% 多い: \(less)"))
                .scaledFont(size: 12)
                .foregroundStyle(Theme.primaryInk)
        }
    }

    // MARK: - Recording and measuring

    private func reset() {
        result = nil
        problem = nil
        syllable = 0
        refresh()
    }

    /// The 3D view for the chosen syllable: the model's shape, and the learner's when measured.
    private func refresh() {
        guard let word = words[safe: wordIndex] else { return }
        let parts = PinyinParts.parse(word.syllables[safe: syllable]?.pinyin ?? "")
        var model = ArticulatorPose.textbook(parts)
        // The natives' lips and jaw when the lab has measured them for this vowel (the tongue stays the estimate).
        if let vowel = parts?.nucleus, let native = MuscleTargets.native(vowel) { model.setLips(native.lips) }
        var learner: ArticulatorPose?
        if let r = result {
            if let gap = r.gaps[safe: syllable] ?? nil {
                model.tongueHeight = gap.model.tongueHeight
                model.tongueBack = gap.model.tongueBack
                var mine = model
                mine.tongueHeight = gap.learner.tongueHeight
                mine.tongueBack = gap.learner.tongueBack
                learner = mine
            } else {
                learner = model
            }
            if let lips = r.lips[safe: syllable] ?? nil { learner?.setLips(lips) }
            if let onset = r.onsets[safe: syllable], parts?.kind == .aspirated || parts?.kind == .unaspirated {
                learner?.airflow = (onset.vot ?? 0) >= ConsonantMeasure.aspirationLine ? .puff(onset.vot ?? 0) : .voice
            }
        }
        scene.apply(model: model, learner: learner, learnerTongue: TongueEstimate.ready)
    }

    private func record(_ word: WordTones) {
        problem = nil
        Task {
            guard await VoiceRecorder.requestPermission() else {
                problem = L("マイクが使えません")
                return
            }
            faceTrack = []
            do {
                try recorder.start { samples in analyse(samples, word: word) }
            } catch {
                problem = L("マイクが使えません")
            }
        }
    }

    private func analyse(_ samples: [Float], word: WordTones) {
        working = true
        let n = word.syllables.count
        let face = faceTrack
        Task {
            defer { working = false }
            guard let take = await Task.detached(priority: .userInitiated, operation: {
                ProsodyAnalyzer.analyze(samples, syllables: n)
            }).value else {
                problem = L("うまく聞き取れませんでした。静かな所で、少し大きな声ではっきり言ってみてください。")
                return
            }
            let gaps = await VowelScore.gaps(samples, take: take, word: word)
            let onsets = await Task.detached { ConsonantMeasure.onsets(samples, take: take) }.value
            // The face during each syllable's voice (the recorder's clock and the face's start together).
            var lips: [MouthShape?] = []
            var muscles: [[FacialMuscle: Double]?] = []
            for s in take.syllables {
                let inside = face.filter { $0.t >= s.start && $0.t <= s.end }
                lips.append(MouthShape.median(inside.map(\.shape)))
                if inside.isEmpty {
                    muscles.append(nil)
                } else {
                    var sum: [FacialMuscle: Double] = [:]
                    for f in inside {
                        for (m, v) in FacialMuscle.activations(f.blend) { sum[m, default: 0] += v }
                    }
                    muscles.append(sum.mapValues { $0 / Double(inside.count) })
                }
            }
            result = Measured(take: take, gaps: gaps.isEmpty ? Array(repeating: nil, count: n) : gaps, onsets: onsets,
                            lips: lips, muscles: muscles)
            refresh()
            Haptics.success()
        }
    }
}

enum MuscleText {
    /// What the muscles are compared with: the natives measured in 発音ラボ, or the textbook guide until there are some.
    static func basis(_ native: NativeFace.Target?) -> String {
        guard let native else { return L("口の筋肉（目安の形と比べて）") }
        return L("口の筋肉（ネイティブ \(native.speakers)人・\(native.syllables)音節の実測と比べて）")
    }

    static func name(_ m: FacialMuscle) -> String {
        switch m {
        case .orbicularisOris: L("口輪筋（唇を丸める）")
        case .zygomaticus: L("大頬骨筋（口角を上げる）")
        case .risorius: L("笑筋（唇を横に引く）")
        case .levatorLabii: L("上唇挙筋（上唇を上げる）")
        case .depressorLabii: L("下唇下制筋（下唇を下げる）")
        case .depressorAnguli: L("口角下制筋（口角を下げる）")
        case .mentalis: L("オトガイ筋（あごを上げる）")
        case .jawOpeners: L("あごを開く筋肉")
        }
    }

    static func action(_ m: FacialMuscle) -> String {
        switch m {
        case .orbicularisOris: L("唇をもっと丸く、前へ突き出しましょう。")
        case .zygomaticus, .risorius: L("唇をもっと横に引きましょう。")
        case .jawOpeners: L("あごをもっと下げて、口を大きく開けましょう。")
        default: L("この筋肉をもう少し使いましょう。")
        }
    }

    static func relax(_ m: FacialMuscle) -> String {
        switch m {
        case .orbicularisOris: L("唇の丸めをゆるめましょう。")
        case .zygomaticus, .risorius: L("唇を横に引きすぎています。")
        case .jawOpeners: L("口を開けすぎています。あごを少し閉じましょう。")
        default: L("少し力を抜きましょう。")
        }
    }
}
