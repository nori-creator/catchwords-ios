import SwiftUI

/// 段8 の土台「文の区切り」（開発者だけ）: say a sentence, and see how the phone's own recognizer times each character,
/// where the boundaries land once moved onto the loudness dips, and whether every character has enough voice to be
/// measured. Natives' sentences read here tell whether the cutting is good enough to score sentences with; the numbers
/// of each try stay on this phone (`SentenceLabRecords`), the voice only while the screen is open.
struct SentenceLabView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var sentence = "我今天想喝珍珠奶茶" // l10n-ignore: the Chinese sentence to read
    @State private var recorder = VoiceRecorder()
    @State private var player = LabPlayer()
    @State private var samples: [Float] = []
    @State private var result: Outcome?
    @State private var working = false
    @State private var failure: String?
    @State private var records = SentenceLabRecords.all

    nonisolated struct Outcome: Equatable, Sendable {
        var engine: String
        var heardText: String
        var rough: [SentenceTiming.Char]
        var snapped: [SentenceTiming.Char]
        var measured: [SyllableProsody?]
        var pitch: [(time: Double, semitones: Double)]

        static func == (a: Outcome, b: Outcome) -> Bool {
            a.engine == b.engine && a.heardText == b.heardText && a.snapped == b.snapped
        }

        var heardShare: Double { Double(snapped.filter(\.heard).count) / Double(max(snapped.count, 1)) }
        var voicedShare: Double { Double(measured.compactMap { $0 }.count) / Double(max(measured.count, 1)) }
        /// How far the boundaries moved onto a dip, milliseconds (median).
        var medianShift: Double {
            let shifts = zip(rough.dropLast(), snapped.dropLast()).map { abs($0.end - $1.end) * 1000 }.sorted()
            return shifts.isEmpty ? 0 : shifts[shifts.count / 2]
        }
    }

    private var expected: [Character] { sentence.filter { WordTones.isHan(String($0)) }.map { $0 } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    input
                    if working { ProgressView().frame(maxWidth: .infinity) }
                    if let failure {
                        Text(failure).scaledFont(size: 13).foregroundStyle(Theme.destructive)
                    }
                    if let result { outcome(result) }
                    if !records.isEmpty { summary }
                }
                .padding(16)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(L("文の区切り（試作）"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button(L("閉じる")) { dismiss() } }
            }
            .onDisappear {
                recorder.cancel()
                player.stop()
                samples = []
            }
        }
    }

    private var input: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("読む文"))
                .scaledFont(size: 13, weight: .bold)
                .foregroundStyle(Theme.muted)
            TextField("", text: $sentence, axis: .vertical)
                .scaledFont(size: 22, weight: .semibold)
                .textFieldStyle(.roundedBorder)
            Text(L("ネイティブが自然な速さで読んだ文で、区切りが字と合うかを確かめます。声はこの画面を閉じると消えます。"))
                .scaledFont(size: 12)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                if recorder.phase == .recording { recorder.stop() } else { record() }
            } label: {
                Label(recorder.phase == .recording ? L("止める") : L("読む"),
                      systemImage: recorder.phase == .recording ? "stop.fill" : "mic.fill")
                    .scaledFont(size: 15, weight: .bold)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(Theme.primary, in: Capsule())
            }
            .buttonStyle(PressableStyle())
            .disabled(expected.count < 2 || working)
        }
        .coachCard()
    }

    private func outcome(_ r: Outcome) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: "\(r.engine) · \(r.heardText)")
                .scaledFont(size: 13, weight: .semibold)
                .foregroundStyle(Theme.foreground)
            HStack(spacing: 8) {
                stat(L("聞こえた字"), percent(r.heardShare))
                stat(L("声のある字"), percent(r.voicedShare))
                stat(L("区切りの移動"), String(format: "%.0f ms", r.medianShift))
            }
            SentenceChart(pitch: r.pitch, rough: r.rough, snapped: r.snapped)
                .frame(height: 170)
            ForEach(Array(r.snapped.enumerated()), id: \.offset) { i, c in
                row(i, c, measured: r.measured[safe: i] ?? nil)
            }
            Button {
                SentenceLabRecords.add(.init(sentence: sentence, heard: r.heardShare, voiced: r.voicedShare,
                                             shiftMs: r.medianShift, engine: r.engine, at: .now))
                records = SentenceLabRecords.all
                Haptics.success()
            } label: {
                Label(L("正しく読めた文として数える"), systemImage: "checkmark.seal")
                    .scaledFont(size: 14, weight: .bold)
                    .foregroundStyle(Theme.primaryInk)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Theme.primary.opacity(0.12), in: Capsule())
            }
            .buttonStyle(PressableStyle())
        }
        .coachCard()
    }

    private func row(_ i: Int, _ c: SentenceTiming.Char, measured: SyllableProsody?) -> some View {
        HStack(spacing: 10) {
            Text(String(c.char))
                .scaledFont(size: 22, weight: .bold)
                .foregroundStyle(c.heard ? Theme.foreground : Theme.muted)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: String(format: "%.2f–%.2f s", c.start, c.end))
                    .scaledFont(size: 12)
                    .foregroundStyle(Theme.muted)
                Text(movement(measured))
                    .scaledFont(size: 12, weight: .semibold)
                    .foregroundStyle(measured == nil ? Theme.destructive : Theme.primaryInk)
            }
            Spacer()
            if !c.heard {
                Text(L("聞こえず")).scaledFont(size: 11, weight: .bold).foregroundStyle(Theme.muted)
            }
            Button {
                let sr = PitchTracker.sampleRate
                let a = max(0, Int(c.start * sr)), b = min(samples.count, Int(c.end * sr))
                if b > a { player.play(samples: Array(samples[a..<b])) }
            } label: {
                Image(systemName: "play.circle.fill").font(.system(size: 26))
            }
            .accessibilityLabel(L("この字を聞く"))
        }
    }

    private var summary: some View {
        let n = Double(records.count)
        return VStack(alignment: .leading, spacing: 8) {
            Text(L("これまでの文: \(records.count)"))
                .scaledFont(size: 14, weight: .bold)
                .foregroundStyle(Theme.foreground)
            HStack(spacing: 8) {
                stat(L("聞こえた字"), percent(records.map(\.heard).reduce(0, +) / n))
                stat(L("声のある字"), percent(records.map(\.voiced).reduce(0, +) / n))
                stat(L("区切りの移動"), String(format: "%.0f ms", records.map(\.shiftMs).reduce(0, +) / n))
            }
            Button(role: .destructive) {
                SentenceLabRecords.removeAll()
                records = []
            } label: {
                Text(L("記録を消す")).scaledFont(size: 12, weight: .semibold)
            }
        }
        .coachCard()
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(value).scaledFont(size: 17, weight: .bold).foregroundStyle(Theme.foreground)
            Text(title).scaledFont(size: 11).foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Theme.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
    }

    private func percent(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }

    private func movement(_ s: SyllableProsody?) -> String {
        guard let s, let first = s.pitch.first, let last = s.pitch.last else { return L("声が足りない") }
        let d = last - first
        return String(format: "%@ %+.1f st · %.0f ms", d > 1 ? "↗" : d < -1 ? "↘" : "→", d, s.duration * 1000)
    }

    private func record() {
        failure = nil
        result = nil
        Task {
            guard await VoiceRecorder.requestPermission() else {
                failure = L("マイクが使えません")
                return
            }
            recorder.maxSeconds = 12
            recorder.silenceToStop = 1.0
            do {
                try recorder.start { got in analyse(got) }
            } catch {
                failure = L("マイクが使えません")
            }
        }
    }

    private func analyse(_ got: [Float]) {
        samples = got
        working = true
        let chars = expected
        Task {
            defer { working = false }
            guard await WordRecognizer.authorize() else {
                failure = L("音声認識が使えません")
                return
            }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("sentence-\(UUID().uuidString).wav")
            defer { try? FileManager.default.removeItem(at: url) }
            guard (try? AudioSamples.wav(got).write(to: url)) != nil,
                  let heard = await WordRecognizer.recognizeTimed(url) else {
                failure = L("この端末では字ごとの時刻が取れませんでした")
                return
            }
            let made = await Task.detached(priority: .userInitiated) { () -> Outcome? in
                let frames = PitchTracker.frames(got)
                let rough = SentenceTiming.align(expected: chars, heard: SentenceTiming.characters(heard.pieces))
                guard !rough.isEmpty else { return nil }
                let snapped = SentenceTiming.snap(rough, frames: frames)
                let track = ProsodyAnalyzer.track(frames)
                let pitch: [(time: Double, semitones: Double)] = zip(frames, track).compactMap { f, p in
                    p.map { (time: f.time, semitones: $0) }
                }
                return Outcome(engine: heard.engine, heardText: heard.text, rough: rough, snapped: snapped,
                               measured: SentenceTiming.syllables(snapped, frames: frames), pitch: pitch)
            }.value
            if let made {
                withAnimation(.easeOut(duration: 0.25)) { result = made }
            } else {
                failure = L("聞こえた字が読む文と合いませんでした（\(heard.text)）")
            }
        }
    }
}

/// The pitch over the sentence with the recognizer's boundaries (grey) and the ones moved onto a dip (blue).
private struct SentenceChart: View {
    let pitch: [(time: Double, semitones: Double)]
    let rough: [SentenceTiming.Char]
    let snapped: [SentenceTiming.Char]

    var body: some View {
        Canvas { ctx, size in
            guard let t0 = snapped.first?.start, let t1 = snapped.last?.end, t1 > t0 else { return }
            let lo = (pitch.map(\.semitones).min() ?? 0) - 1, hi = (pitch.map(\.semitones).max() ?? 12) + 1
            func x(_ t: Double) -> CGFloat { CGFloat((t - t0) / (t1 - t0)) * size.width }
            func y(_ s: Double) -> CGFloat { size.height - 18 - CGFloat((s - lo) / max(hi - lo, 1)) * (size.height - 24) }
            for c in rough.dropLast() {
                var line = Path()
                line.move(to: CGPoint(x: x(c.end), y: 0))
                line.addLine(to: CGPoint(x: x(c.end), y: size.height - 18))
                ctx.stroke(line, with: .color(.gray.opacity(0.5)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            for c in snapped.dropLast() {
                var line = Path()
                line.move(to: CGPoint(x: x(c.end), y: 0))
                line.addLine(to: CGPoint(x: x(c.end), y: size.height - 18))
                ctx.stroke(line, with: .color(Theme.primary), lineWidth: 1.5)
            }
            var previous: (time: Double, semitones: Double)?
            for p in pitch where p.time >= t0 && p.time <= t1 {
                if let q = previous, p.time - q.time < 0.025 {
                    var seg = Path()
                    seg.move(to: CGPoint(x: x(q.time), y: y(q.semitones)))
                    seg.addLine(to: CGPoint(x: x(p.time), y: y(p.semitones)))
                    ctx.stroke(seg, with: .color(Theme.foreground), lineWidth: 2)
                }
                previous = p
            }
            for c in snapped {
                ctx.draw(Text(String(c.char)).font(.system(size: 13, weight: .bold)),
                         at: CGPoint(x: x((c.start + c.end) / 2), y: size.height - 8))
            }
        }
        .accessibilityHidden(true)
    }
}

/// The numbers of each sentence the developer counted as read right, on this phone only.
nonisolated enum SentenceLabRecords {
    struct Record: Codable, Sendable, Equatable {
        var sentence: String
        var heard: Double
        var voiced: Double
        var shiftMs: Double
        var engine: String
        var at: Date
    }

    private static let key = "pron.sentenceLab"

    static var all: [Record] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let list = try? JSONDecoder().decode([Record].self, from: data) else { return [] }
        return list
    }

    static func add(_ record: Record) {
        let list = Array((all + [record]).suffix(500))
        if let data = try? JSONEncoder().encode(list) { UserDefaults.standard.set(data, forKey: key) }
    }

    static func removeAll() { UserDefaults.standard.removeObject(forKey: key) }
}
