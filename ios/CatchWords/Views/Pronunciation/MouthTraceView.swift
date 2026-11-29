import ARKit
import SceneKit
import SwiftUI

/// 口の動きのトレース（試作）: the front camera with points traced on the learner's own lips and chin — so they can see the
/// face is being followed — and, for the vowel chosen, the model mouth drawn on their face as faint points, made from
/// their own reach (`MouthRange`). The traced points turn green when the mouth matches, amber when it falls short, blue
/// when it goes too far. A word can be said with the camera on: each syllable's mouth is then set beside its tone score.
/// Nothing is recorded but numbers, on this phone.
struct MouthTraceScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(DexStore.self) private var dex
    @State private var tracker = MouthTracker()
    @State private var range: MouthRange? = MouthRangeStore.load(userId: SupabaseClient.shared.userId)
    @State private var measuring = false
    @State private var poses: [MouthPose: MouthMeasures] = [:]
    @State private var poseNow: MouthPose?
    @State private var vowel: MouthVowel = .a
    @State private var recorder = VoiceRecorder()
    @State private var faceTrack: [(t: Double, raw: MouthMeasures)] = []
    @State private var wordIndex = 0
    @State private var rows: [WordRow] = []
    @State private var working = false
    @State private var problem: String?

    struct WordRow: Identifiable {
        let id: Int
        let char: String
        let vowel: MouthVowel?
        let tone: Int?
        let mouth: MouthMeasures?
        let model: MouthMeasures?
    }

    private var words: [WordTones] {
        ReviewSpeakView.sources(dex).prefix(60).compactMap { WordTones.make(headword: $0.headword, zhuyin: $0.zhuyin, pinyin: $0.pinyin) }
    }

    private var model: (shape: MouthMeasures, native: Bool) { MuscleTargets.mouth(vowel) }
    private var live: MouthMeasures? { range.map { $0.share(MouthMeasures.raw(tracker.blend)) } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !MouthTracker.isSupported {
                        Text(L("この端末には前の Face ID のカメラが無いため、口の動きを追えません。"))
                            .scaledFont(size: 14)
                            .foregroundStyle(Theme.muted)
                    } else {
                        camera
                        if range == nil || measuring {
                            calibrationCard
                        } else {
                            vowelPicker
                            measuresCard
                            wordCard
                        }
                    }
                }
                .padding(16)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(L("口の動きトレース（試作）"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button(L("閉じる")) { dismiss() } }
            }
            .onAppear { tracker.start() }
            .onDisappear {
                tracker.stop()
                recorder.cancel()
            }
            .onChange(of: tracker.blend) { _, values in
                guard recorder.phase == .recording, !values.isEmpty else { return }
                faceTrack.append((Date().timeIntervalSince(recorder.startedAt), MouthMeasures.raw(values)))
            }
        }
    }

    // MARK: - Camera

    private var camera: some View {
        MouthTraceARView(session: tracker.session,
                         config: MouthTraceRenderer.Config(range: measuring ? nil : range,
                                                           model: (range == nil || measuring) ? nil : model.shape))
            .frame(height: 340)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .overlay(alignment: .topLeading) {
                Text(tracker.faceFound ? L("口を追っています") : L("顔をカメラに向けてください"))
                    .scaledFont(size: 12, weight: .bold)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background((tracker.faceFound ? Theme.ok : Color.black).opacity(0.6), in: Capsule())
                    .padding(10)
            }
            .overlay(alignment: .bottomLeading) {
                if range != nil, !measuring {
                    HStack(spacing: 10) {
                        legendDot(Color(red: 0.2, green: 0.95, blue: 0.45), L("ちょうど"))
                        legendDot(Color(red: 1, green: 0.65, blue: 0.1), L("足りない"))
                        legendDot(Color(red: 0.35, green: 0.65, blue: 1), L("やり過ぎ"))
                        legendDot(.white.opacity(0.7), L("手本"))
                    }
                    .padding(8)
                    .background(.black.opacity(0.45), in: Capsule())
                    .padding(10)
                }
            }
    }

    private func legendDot(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(text).scaledFont(size: 10, weight: .semibold).foregroundStyle(.white)
        }
    }

    // MARK: - Measuring the reach

    private var calibrationCard: some View {
        let next = MouthPose.allCases.first { poses[$0] == nil } ?? .rest
        return VStack(alignment: .leading, spacing: 10) {
            Text(L("まず、あなたの口の動く幅をはかります"))
                .scaledFont(size: 17, weight: .bold)
                .foregroundStyle(Theme.foreground)
            Text(L("口の大きさや動く幅は人によって違うので、4つの形をしてもらい、手本をあなたの幅に合わせます（数だけをこの端末に残します）。"))
                .scaledFont(size: 13)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                ForEach(MouthPose.allCases, id: \.self) { p in
                    Text(Self.poseShort(p))
                        .scaledFont(size: 12, weight: .bold)
                        .foregroundStyle(poses[p] != nil ? .white : Theme.primaryInk)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 30)
                        .background(poses[p] != nil ? Theme.ok : Theme.primary.opacity(0.12), in: Capsule())
                }
            }
            Text(Self.poseInstruction(next))
                .scaledFont(size: 18, weight: .heavy)
                .foregroundStyle(Theme.foreground)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                capture(next)
            } label: {
                Text(poseNow == nil ? L("その形にしてから押す（2秒）") : L("そのまま…"))
                    .scaledFont(size: 15, weight: .bold)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(Theme.primary, in: Capsule())
            }
            .buttonStyle(PressableStyle())
            .disabled(poseNow != nil || !tracker.faceFound)
            if range != nil {
                Button(L("やめる")) {
                    measuring = false
                    poses = [:]
                }
                .scaledFont(size: 13, weight: .semibold)
            }
        }
        .coachCard()
    }

    private func capture(_ pose: MouthPose) {
        poseNow = pose
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            var readings: [MouthMeasures] = []
            for _ in 0..<30 {
                if tracker.faceFound { readings.append(MouthMeasures.raw(tracker.blend)) }
                try? await Task.sleep(for: .milliseconds(50))
            }
            if let m = MouthRange.median(readings) {
                poses[pose] = m
                Haptics.success()
            }
            poseNow = nil
            if let made = MouthRange.from(poses) {
                MouthRangeStore.save(made, userId: SupabaseClient.shared.userId)
                range = made
                measuring = false
                poses = [:]
            }
        }
    }

    // MARK: - Live

    private var vowelPicker: some View {
        HStack(spacing: 8) {
            ForEach(MouthVowel.allCases, id: \.self) { v in
                Button {
                    vowel = v
                    Haptics.selection()
                } label: {
                    Text(verbatim: v.syllable)
                        .scaledFont(size: 22, weight: .bold)
                        .foregroundStyle(vowel == v ? .white : Theme.primaryInk)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(vowel == v ? Theme.primary : Theme.primary.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var measuresCard: some View {
        let target = model
        let now = live ?? .zero
        return VStack(alignment: .leading, spacing: 10) {
            Text(target.native ? L("手本はラボのネイティブの実測を、あなたの幅に直したものです。")
                               : L("手本は教科書の形を、あなたの幅に直したものです（ラボのネイティブの実測が入ると替わります）。"))
                .scaledFont(size: 12)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(MouthMeasures.Movement.allCases, id: \.self) { m in
                bar(m, now: now[m], want: target.shape[m], usable: range?.usable(m) ?? false)
            }
            if let range {
                Text(hint(MouthModel.worst(now, model: target.shape, range: range)))
                    .scaledFont(size: 16, weight: .heavy)
                    .foregroundStyle(Theme.foreground)
                    .animation(.easeOut(duration: 0.2), value: hint(MouthModel.worst(now, model: target.shape, range: range)))
            }
            Button(L("口の幅をはかり直す")) {
                poses = [:]
                measuring = true
            }
            .scaledFont(size: 13, weight: .semibold)
        }
        .coachCard()
    }

    private func bar(_ m: MouthMeasures.Movement, now: Double, want: Double, usable: Bool) -> some View {
        let fit = MouthModel.fit(now, model: want)
        let color: Color = !usable ? Theme.muted : (fit == .good ? Theme.ok : (fit == .short ? Theme.gold : Theme.primary))
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(Self.movementName(m)).scaledFont(size: 12, weight: .semibold).foregroundStyle(Theme.muted)
                Spacer()
                Text(verbatim: usable ? "\(Int((now * 100).rounded()))% / \(Int((want * 100).rounded()))%" : "—")
                    .scaledFont(size: 12, weight: .bold, monospacedDigit: true)
                    .foregroundStyle(Theme.foreground)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.surface2)
                    Capsule().fill(color).frame(width: geo.size.width * min(1, max(0, now)))
                    Rectangle().fill(Theme.foreground).frame(width: 2, height: 16)
                        .offset(x: geo.size.width * min(1, max(0, want)) - 1)
                }
            }
            .frame(height: 12)
        }
    }

    private func hint(_ worst: (MouthMeasures.Movement, Double)?) -> String {
        guard let (m, d) = worst else { return L("ちょうど手本の形です") }
        let n = Int((abs(d) * 100).rounded())
        switch (m, d > 0) {
        case (.open, true): return L("口をあと \(n)% 開けましょう")
        case (.open, false): return L("口を \(n)% 閉じましょう")
        case (.round, true): return L("唇をあと \(n)% 丸く前へ")
        case (.round, false): return L("唇の丸めを \(n)% ゆるめましょう")
        case (.spread, true): return L("唇をあと \(n)% 横に引きましょう")
        case (.spread, false): return L("唇を横に \(n)% 引きすぎています")
        }
    }

    // MARK: - A word, with the voice

    @ViewBuilder
    private var wordCard: some View {
        if let word = words[safe: wordIndex] {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Button {
                        wordIndex = (wordIndex - 1 + max(words.count, 1)) % max(words.count, 1)
                        rows = []
                    } label: { Image(systemName: "chevron.left").frame(width: 40, height: 40) }
                    VStack(spacing: 2) {
                        Text(word.headword).scaledFont(size: 24, weight: .heavy)
                        Text(verbatim: word.syllables.map(\.pinyin).joined(separator: " "))
                            .scaledFont(size: 13)
                            .foregroundStyle(Theme.muted)
                    }
                    .frame(maxWidth: .infinity)
                    Button {
                        wordIndex = (wordIndex + 1) % max(words.count, 1)
                        rows = []
                    } label: { Image(systemName: "chevron.right").frame(width: 40, height: 40) }
                }
                .foregroundStyle(Theme.primaryInk)
                Button {
                    record(word)
                } label: {
                    Label(recorder.phase == .recording ? L("止める") : L("言ってみる"),
                          systemImage: recorder.phase == .recording ? "stop.fill" : "mic.fill")
                        .scaledFont(size: 15, weight: .bold)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(recorder.phase == .recording ? Theme.destructive : Theme.primary, in: Capsule())
                }
                .buttonStyle(PressableStyle())
                .disabled(working)
                if working { ProgressView().frame(maxWidth: .infinity) }
                if let problem {
                    Text(problem).scaledFont(size: 13).foregroundStyle(Theme.destructive)
                }
                ForEach(rows) { row($0) }
                if !rows.isEmpty {
                    Text(L("音節ごとに、声調の点と、その母音の口の形（声が出ている間の真ん中）を並べています。"))
                        .scaledFont(size: 11)
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .coachCard()
        }
    }

    private func row(_ r: WordRow) -> some View {
        HStack(spacing: 10) {
            Text(r.char).scaledFont(size: 22, weight: .bold).frame(width: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(L("声調")).scaledFont(size: 10, weight: .semibold).foregroundStyle(Theme.muted)
                Text(verbatim: r.tone.map { "\($0)" } ?? "—")
                    .scaledFont(size: 16, weight: .heavy, monospacedDigit: true)
                    .foregroundStyle(SkillText.color(r.tone))
            }
            .frame(width: 44, alignment: .leading)
            if let mouth = r.mouth, let model = r.model {
                HStack(spacing: 6) {
                    ForEach(MouthMeasures.Movement.allCases, id: \.self) { m in
                        let fit = MouthModel.fit(mouth[m], model: model[m])
                        Text(Self.movementShort(m))
                            .scaledFont(size: 11, weight: .bold)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .frame(minHeight: 26)
                            .background(fit == .good ? Theme.ok : (fit == .short ? Theme.gold : Theme.primary), in: Capsule())
                    }
                }
            } else {
                Text(r.vowel == nil ? L("口の形の手本なし") : L("顔が見えませんでした"))
                    .scaledFont(size: 11)
                    .foregroundStyle(Theme.muted)
            }
            Spacer()
        }
    }

    private func record(_ word: WordTones) {
        if recorder.phase == .recording {
            recorder.stop()
            return
        }
        problem = nil
        rows = []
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
        let face = faceTrack
        let range = self.range
        Task {
            defer { working = false }
            var take: ProsodyTake?
            var tones: [Int?] = Array(repeating: nil, count: word.syllables.count)
            if let voice = LearnerVoiceRange.current, let reference = await NativeReferenceLoader.load(word) {
                let verdict = await SpeakJudge.judge(samples, word: word, range: voice, band: reference.band)
                take = verdict.raw
                if let s = verdict.score { tones = s.syllables.map { Optional($0.total) } }
            } else {
                let n = word.syllables.count
                take = await Task.detached(priority: .userInitiated) { ProsodyAnalyzer.analyze(samples, syllables: n) }.value
            }
            guard let take, take.syllables.count == word.syllables.count else {
                problem = L("うまく聞き取れませんでした。静かな所で、少し大きな声ではっきり言ってみてください。")
                return
            }
            rows = word.syllables.enumerated().map { k, s in
                let vowel = PinyinParts.parse(s.pinyin)?.nucleus
                let syl = take.syllables[k]
                let d = syl.end - syl.start
                let inside = face.filter { $0.t >= syl.start + 0.3 * d && $0.t <= syl.end - 0.3 * d }.map(\.raw)
                let mouth = range.flatMap { r in MouthRange.median(inside).map { r.share($0) } }
                return WordRow(id: k, char: s.char, vowel: vowel, tone: tones[safe: k] ?? nil, mouth: mouth,
                               model: vowel.map { MuscleTargets.mouth($0).shape })
            }
            Haptics.success()
        }
    }

    // MARK: - Words

    static func poseShort(_ p: MouthPose) -> String {
        switch p {
        case .rest: L("口を閉じる")
        case .open: L("大きく開く")
        case .round: L("すぼめる")
        case .spread: L("横に引く")
        }
    }

    static func poseInstruction(_ p: MouthPose) -> String {
        switch p {
        case .rest: L("唇を軽く閉じて、力を抜いてください")
        case .open: L("口をできるだけ大きく開けてください")
        case .round: L("唇をできるだけ丸く、前へ突き出してください")
        case .spread: L("唇をできるだけ横に引いてください（「イー」の口）")
        }
    }

    static func movementName(_ m: MouthMeasures.Movement) -> String {
        switch m {
        case .open: L("口の開き")
        case .round: L("唇の丸め")
        case .spread: L("唇を横に引く")
        }
    }

    static func movementShort(_ m: MouthMeasures.Movement) -> String {
        switch m {
        case .open: L("開き")
        case .round: L("丸め")
        case .spread: L("横")
        }
    }
}

/// The camera with the traced points, sharing `MouthTracker`'s session (one camera, one session).
struct MouthTraceARView: UIViewRepresentable {
    let session: ARSession
    var config: MouthTraceRenderer.Config

    func makeCoordinator() -> MouthTraceRenderer { MouthTraceRenderer() }

    func makeUIView(context: Context) -> ARSCNView {
        let view = ARSCNView()
        view.session = session
        view.delegate = context.coordinator
        view.automaticallyUpdatesLighting = false
        view.scene = SCNScene()
        context.coordinator.set(config)
        return view
    }

    func updateUIView(_ view: ARSCNView, context: Context) {
        context.coordinator.set(config)
    }
}

/// The points around the lips and the chin, picked once from ARKit's own face: the vertices that move most when the
/// lips round (the lips themselves), one per slice of angle around the mouth, at the middle of the lip; and the chin
/// point that drops most when the jaw opens. ARKit's face has the same vertices for everyone, so the same indices
/// follow every learner's lips.
nonisolated struct MouthPoints: Sendable {
    let ring: [Int]
    let chin: Int?

    static func make(slices: Int = 24) -> MouthPoints? {
        guard let neutral = ARFaceGeometry(blendShapes: [:]),
              let funnel = ARFaceGeometry(blendShapes: [.mouthFunnel: 1]),
              let pucker = ARFaceGeometry(blendShapes: [.mouthPucker: 1]),
              let jaw = ARFaceGeometry(blendShapes: [.jawOpen: 1]) else { return nil }
        let base = neutral.vertices
        let n = base.count
        guard funnel.vertices.count == n, pucker.vertices.count == n, jaw.vertices.count == n else { return nil }
        var moved = [Float](repeating: 0, count: n)
        for i in 0..<n {
            moved[i] = max(simd_length(funnel.vertices[i] - base[i]), simd_length(pucker.vertices[i] - base[i]))
        }
        let peak = moved.max() ?? 0
        guard peak > 0 else { return nil }
        let lips = (0..<n).filter { moved[$0] >= 0.45 * peak }
        guard lips.count >= slices else { return nil }
        let cx = lips.map { base[$0].x }.reduce(0, +) / Float(lips.count)
        let cy = lips.map { base[$0].y }.reduce(0, +) / Float(lips.count)
        var bins: [[(i: Int, r: Float)]] = Array(repeating: [], count: slices)
        for i in lips {
            let dx = base[i].x - cx, dy = base[i].y - cy
            let angle = atan2(dy, dx)
            let b = min(slices - 1, Int((angle + .pi) / (2 * .pi) * Float(slices)))
            bins[b].append((i, (dx * dx + dy * dy).squareRoot()))
        }
        let ring = bins.compactMap { bin -> Int? in
            guard !bin.isEmpty else { return nil }
            return bin.sorted { $0.r < $1.r }[bin.count / 2].i
        }
        var drop = [Float](repeating: 0, count: n)
        for i in 0..<n { drop[i] = base[i].y - jaw.vertices[i].y }
        let dropPeak = drop.max() ?? 0
        let chin = (0..<n).filter { abs(base[$0].x - cx) < 0.006 && drop[$0] >= 0.6 * dropPeak }
            .min { base[$0].y < base[$1].y }
        return MouthPoints(ring: ring, chin: chin)
    }
}

/// Moves the traced points and the model's points with the face, on SceneKit's render thread.
nonisolated final class MouthTraceRenderer: NSObject, ARSCNViewDelegate, @unchecked Sendable {
    nonisolated struct Config: Equatable, Sendable {
        var range: MouthRange?
        /// The model mouth (shares of the reach); nil: just trace.
        var model: MouthMeasures?
    }

    private let lock = NSLock()
    private var config = Config(range: nil, model: nil)
    private lazy var points: MouthPoints? = MouthPoints.make()
    private var dots: [SCNNode] = []
    private var ghosts: [SCNNode] = []
    private let line = SCNNode()
    private let ghostLine = SCNNode()
    private var frame = 0
    private var ghostOffsets: [SIMD3<Float>] = []

    func set(_ c: Config) {
        lock.lock()
        config = c
        lock.unlock()
    }

    private static func material(_ color: UIColor) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = color
        m.emission.contents = color
        m.writesToDepthBuffer = false
        m.readsFromDepthBuffer = false
        return m
    }

    private let green = MouthTraceRenderer.material(UIColor(red: 0.2, green: 0.95, blue: 0.45, alpha: 1))
    private let amber = MouthTraceRenderer.material(UIColor(red: 1, green: 0.65, blue: 0.1, alpha: 1))
    private let blue = MouthTraceRenderer.material(UIColor(red: 0.35, green: 0.65, blue: 1, alpha: 1))
    private let white = MouthTraceRenderer.material(UIColor(white: 1, alpha: 0.9))
    private let ghostMaterial = MouthTraceRenderer.material(UIColor(red: 0.85, green: 0.93, blue: 1, alpha: 0.55))

    func renderer(_ renderer: SCNSceneRenderer, nodeFor anchor: ARAnchor) -> SCNNode? {
        guard anchor is ARFaceAnchor, let points else { return nil }
        let root = SCNNode()
        let count = points.ring.count + (points.chin == nil ? 0 : 1)
        dots = (0..<count).map { _ in
            let s = SCNSphere(radius: 0.0019)
            s.segmentCount = 10
            s.firstMaterial = white
            let node = SCNNode(geometry: s)
            node.renderingOrder = 10
            root.addChildNode(node)
            return node
        }
        ghosts = points.ring.map { _ in
            let s = SCNSphere(radius: 0.0014)
            s.segmentCount = 8
            s.firstMaterial = ghostMaterial
            let node = SCNNode(geometry: s)
            node.renderingOrder = 9
            node.isHidden = true
            root.addChildNode(node)
            return node
        }
        line.renderingOrder = 8
        ghostLine.renderingOrder = 7
        root.addChildNode(line)
        root.addChildNode(ghostLine)
        return root
    }

    func renderer(_ renderer: SCNSceneRenderer, didUpdate node: SCNNode, for anchor: ARAnchor) {
        guard let face = anchor as? ARFaceAnchor, let points, !dots.isEmpty else { return }
        lock.lock()
        let config = self.config
        lock.unlock()
        let v = face.geometry.vertices
        let blend = Dictionary(uniqueKeysWithValues: face.blendShapes.map { ($0.key.rawValue, $0.value.doubleValue) })

        // The colour: how the mouth now fits the model (the worst movement), or white when only tracing.
        var material = white
        if let range = config.range, let model = config.model {
            let now = range.share(MouthMeasures.raw(blend))
            if let (m, _) = MouthModel.worst(now, model: model, range: range) {
                material = MouthModel.fit(now[m], model: model[m]) == .short ? amber : blue
            } else {
                material = green
            }
        }

        var ring: [SIMD3<Float>] = []
        for (k, index) in points.ring.enumerated() where index < v.count {
            dots[k].simdPosition = v[index]
            dots[k].geometry?.firstMaterial = material
            ring.append(v[index])
        }
        if let chin = points.chin, chin < v.count, let last = dots.last {
            last.simdPosition = v[chin]
            last.geometry?.firstMaterial = material
        }
        line.geometry = Self.loop(ring, material: material)

        // The model mouth on this face: the learner's lips moved by how ARKit's own face moves from the learner's
        // current shape to the model's (so the learner's face shape stays theirs). Refreshed every other frame.
        if let range = config.range, let model = config.model {
            frame += 1
            if frame % 2 == 0 || ghostOffsets.count != points.ring.count {
                ghostOffsets = Self.offsets(points.ring, from: Self.mouthOnly(blend), to: range.blend(model))
            }
            var ghostRing: [SIMD3<Float>] = []
            for (k, index) in points.ring.enumerated() where index < v.count && k < ghostOffsets.count {
                let p = v[index] + ghostOffsets[k]
                ghosts[k].simdPosition = p
                ghosts[k].isHidden = false
                ghostRing.append(p)
            }
            ghostLine.geometry = Self.loop(ghostRing, material: ghostMaterial)
        } else {
            for g in ghosts { g.isHidden = true }
            ghostLine.geometry = nil
        }
    }

    /// The mouth movements the model changes, from the current reading (so the offsets cancel the learner's identity).
    private static func mouthOnly(_ blend: [String: Double]) -> [String: Double] {
        let keys = ["jawOpen", "mouthPucker", "mouthFunnel", "mouthStretch_L", "mouthStretch_R", "mouthSmile_L", "mouthSmile_R"]
        return keys.reduce(into: [:]) { $0[$1] = blend[$1] ?? 0 }
    }

    private static func offsets(_ ring: [Int], from: [String: Double], to: [String: Double]) -> [SIMD3<Float>] {
        func geometry(_ b: [String: Double]) -> ARFaceGeometry? {
            var shapes: [ARFaceAnchor.BlendShapeLocation: NSNumber] = [:]
            for (k, v) in b { shapes[ARFaceAnchor.BlendShapeLocation(rawValue: k)] = NSNumber(value: v) }
            return ARFaceGeometry(blendShapes: shapes)
        }
        guard let a = geometry(from), let b = geometry(to) else { return Array(repeating: .zero, count: ring.count) }
        return ring.map { i in i < a.vertices.count && i < b.vertices.count ? b.vertices[i] - a.vertices[i] : .zero }
    }

    private static func loop(_ points: [SIMD3<Float>], material: SCNMaterial) -> SCNGeometry? {
        guard points.count >= 3 else { return nil }
        let source = SCNGeometrySource(vertices: points.map { SCNVector3($0.x, $0.y, $0.z) })
        var indices: [Int32] = []
        for k in 0..<points.count {
            indices.append(Int32(k))
            indices.append(Int32((k + 1) % points.count))
        }
        let element = SCNGeometryElement(indices: indices, primitiveType: .line)
        let geometry = SCNGeometry(sources: [source], elements: [element])
        geometry.firstMaterial = material
        return geometry
    }
}
