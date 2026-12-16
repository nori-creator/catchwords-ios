import SwiftUI

/// One lab recording, all of it: play it back, see the pitch track the way the engine heard it (where it cut the
/// syllables, which frames it took as voice), every measured number per syllable, and its score against each reference.
/// A recording judged wrong can be understood here before any rule is changed (「推測で直さない」).
struct LabTakeDetailView: View {
    let take: LabTake
    let store: LabStore

    @Environment(\.dismiss) private var dismiss
    @State private var player = LabPlayer()
    @State private var trace: LabTrace?
    @State private var verdicts: [LabReference: LabVerdict] = [:]
    @State private var confirmDelete = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                traceCard
                syllableCard
                ForEach(LabReference.allCases) { ref in
                    if let v = verdicts[ref] { verdictCard(ref, v) }
                }
                Button(role: .destructive) { confirmDelete = true } label: {
                    Text(L("この録音を消す"))
                        .scaledFont(size: 14, weight: .semibold)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
            }
            .padding(16)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(take.headword)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            let url = LabStore.audioURL(take.id), range = take.range
            trace = await Task.detached(priority: .userInitiated) { LabTrace.make(url, range: range) }.value
            let all = store.takes
            let out = await Task.detached(priority: .userInitiated) { LabEvaluation.evaluate(all, aiBands: [:]) }.value
            verdicts = out.results.first { $0.id == take.id }?.verdicts ?? [:]
        }
        .onDisappear { player.stop() }
        .confirmationDialog(L("この録音を消す"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(L("消す"), role: .destructive) {
                store.remove(take.id)
                NativeReferenceLoader.forgetAll()
                dismiss()
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                let said = take.saidZhuyin
                ZhuyinWordView(headword: take.headword, zhuyin: said,
                               size: 32, weight: .heavy, color: take.isCorrect ? Theme.foreground : Theme.destructive,
                               pinyin: said.flatMap { PinyinZhuyin.pinyin(fromZhuyin: $0, want: take.saidTones.count) },
                               language: "zh-TW")
                Spacer()
                Button { player.play(url: LabStore.audioURL(take.id)) } label: {
                    Image(systemName: "play.fill")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 52, height: 52)
                        .background(Theme.primary, in: Circle())
                }
                .buttonStyle(PressableStyle())
                .accessibilityLabel(L("再生"))
            }
            Text(take.isCorrect ? L("正しい読み")
                 : take.sound.flatMap { SoundChangePlan.line(take.headword, zhuyin: take.zhuyin, count: take.correctTones.count, change: $0) }
                 ?? L("声調を変えた読み（\(take.changed.map { String($0 + 1) }.joined(separator: ", "))文字目）"))
                .scaledFont(size: 14, weight: .bold)
                .foregroundStyle(take.isCorrect ? Theme.ok : Theme.destructive)
            Text(verbatim: "\(take.speaker) · \(take.gender) · \(take.at.formatted(date: .abbreviated, time: .shortened))"
                + " · \(Int(take.range.lowHz.rounded()))–\(Int(take.range.highHz.rounded())) Hz")
                .scaledFont(size: 12, monospacedDigit: true)
                .foregroundStyle(Theme.muted)
            if let by = take.heardBy {
                Text(L("音声認識：\(take.heard?.isEmpty == false ? take.heard ?? "" : "—")（\(by)）"))
                    .scaledFont(size: 13)
                    .foregroundStyle(WordRecognizer.matches(take.heard ?? "", headword: take.headword) ? Theme.ok : Theme.muted)
            }
        }
        .coachCard()
    }

    private var traceCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("声の高さの記録（話す人の 1〜5 の物差し）"))
                .scaledFont(size: 15, weight: .bold)
            if let trace {
                LabTraceChart(trace: trace, syllables: take.take.syllables)
                    .frame(height: 200)
                Text(L("点＝声として取った所、縦の線＝音節の区切り、薄い線＝大きさ"))
                    .scaledFont(size: 11)
                    .foregroundStyle(Theme.muted)
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 200)
            }
        }
        .coachCard()
    }

    private var syllableCard: some View {
        let normalized = NormalizedSyllable.make(take.take, range: take.range)
        let chars = take.headword.map(String.init)
        return VStack(alignment: .leading, spacing: 6) {
            Text(L("音節ごとの数値"))
                .scaledFont(size: 15, weight: .bold)
            ForEach(Array(normalized.enumerated()), id: \.offset) { i, s in
                let raw = take.take.syllables[i]
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: "\(chars.indices.contains(i) ? chars[i] : "?")  T\(take.saidTones.indices.contains(i) ? take.saidTones[i] : 0)")
                        .scaledFont(size: 15, weight: .bold)
                    Text(verbatim: String(format: "%.2f–%.2f s · %.0f ms · %.0f %% · lv %.2f→%.2f (%+.2f) · %.1f dB",
                                          raw.start, raw.end, s.duration * 1000, s.share * 100,
                                          s.levels.first ?? 0, s.levels.last ?? 0, s.slope, s.meanLoudness))
                        .scaledFont(size: 12, monospacedDigit: true)
                        .foregroundStyle(Theme.muted)
                }
                Divider().overlay(Theme.border)
            }
        }
        .coachCard()
    }

    private func verdictCard(_ ref: LabReference, _ v: LabVerdict) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(Self.title(ref))
                    .scaledFont(size: 15, weight: .bold)
                Spacer()
                Text(verbatim: "\(v.score.total)")
                    .scaledFont(size: 22, weight: .heavy, monospacedDigit: true)
                    .foregroundStyle(ProsodyChartView.color(v.score.total))
            }
            Text(L("手本：\(v.bandTakes)回分の録音"))
                .scaledFont(size: 12)
                .foregroundStyle(Theme.muted)
            ForEach(Array(v.score.syllables.enumerated()), id: \.offset) { i, s in
                Text(verbatim: String(format: "%ld  %ld · H %.2f · M %.2f · L %.2f · S %.2f · Δlv %+.2f · slope %+.2f/%+.2f",
                                      i + 1, s.total, s.height, s.movement, s.length, s.loudness, s.heightDiff,
                                      s.slope, s.refSlope))
                    .scaledFont(size: 12, monospacedDigit: true)
                    .foregroundStyle(ProsodyChartView.color(s.total))
            }
        }
        .coachCard()
    }

    static func title(_ ref: LabReference) -> String {
        switch ref {
        case .otherSpeakers: L("ほかのネイティブと比べる")
        case .sameSpeaker: L("同じ人の別の録音と比べる")
        case .aiVoice: L("AI 音声と比べる")
        }
    }
}

/// The recording's frame-by-frame pitch on the speaker's scale, and its loudness.
nonisolated struct LabTrace: Sendable {
    var duration: Double
    /// One per frame (10 ms): level 1…5 (nil = not taken as voice), loudness dB below the loudest frame.
    var levels: [Double?]
    var loudness: [Double]

    static func make(_ url: URL, range: SpeakerRange) -> LabTrace? {
        guard let data = try? Data(contentsOf: url), let samples = AudioSamples.decode(data) else { return nil }
        let frames = PitchTracker.frames(samples)
        guard !frames.isEmpty else { return nil }
        let pitch = ProsodyAnalyzer.track(frames)
        let peak = frames.map(\.db).max() ?? 0
        return LabTrace(duration: Double(samples.count) / PitchTracker.sampleRate,
                        levels: pitch.map { $0.map(range.level) }, loudness: frames.map { $0.db - peak })
    }
}

private struct LabTraceChart: View {
    let trace: LabTrace
    let syllables: [SyllableProsody]

    var body: some View {
        Canvas { ctx, size in
            let plot = CGRect(x: 18, y: 6, width: size.width - 22, height: size.height - 12)
            func x(_ t: Double) -> CGFloat { plot.minX + CGFloat(t / max(trace.duration, 0.01)) * plot.width }
            func y(_ level: Double) -> CGFloat {
                plot.maxY - CGFloat((min(max(level, 0.5), 5.5) - 0.5) / 5) * plot.height
            }
            for level in 1...5 {
                var line = Path()
                line.move(to: CGPoint(x: plot.minX, y: y(Double(level))))
                line.addLine(to: CGPoint(x: plot.maxX, y: y(Double(level))))
                ctx.stroke(line, with: .color(Theme.border), lineWidth: 1)
                ctx.draw(Text(verbatim: "\(level)").font(.system(size: 9)).foregroundStyle(Theme.muted),
                         at: CGPoint(x: 8, y: y(Double(level))))
            }
            let step = Double(PitchTracker.hop) / PitchTracker.sampleRate
            var loud = Path()
            for (i, db) in trace.loudness.enumerated() {
                let point = CGPoint(x: x(Double(i) * step), y: plot.maxY - CGFloat(max(0, 1 + db / 50)) * plot.height * 0.5)
                if i == 0 { loud.move(to: point) } else { loud.addLine(to: point) }
            }
            ctx.stroke(loud, with: .color(Theme.muted.opacity(0.35)), lineWidth: 1)
            for s in syllables {
                for t in [s.start, s.end] {
                    var line = Path()
                    line.move(to: CGPoint(x: x(t), y: plot.minY))
                    line.addLine(to: CGPoint(x: x(t), y: plot.maxY))
                    ctx.stroke(line, with: .color(Theme.primaryInk.opacity(0.5)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
            }
            for (i, level) in trace.levels.enumerated() {
                guard let level else { continue }
                let r = CGRect(x: x(Double(i) * step) - 1.5, y: y(level) - 1.5, width: 3, height: 3)
                ctx.fill(Path(ellipseIn: r), with: .color(Theme.primary))
            }
        }
    }
}
