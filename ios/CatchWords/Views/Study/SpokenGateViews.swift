import SwiftUI

/// The pass line's verdict on a spoken turn of the learning mode (owner 2026-12-06: 「点数だけ出すのはいい」「タップしたら
/// 詳しい点数とかどこがネイティブと違って…見れるように」「不正解の場合はどこが間違ったかって一言解説…アドバイスも書いて」):
/// the pronunciation work's own badge (`SpeakGateBadge` — 合格 / もう一度 / 不正解, the score, and when it is not a pass,
/// what was off and how to say it). Tapping it opens the full feedback (`SpokenDetailsSheet`).
///
/// A target that could be judged but whose learner has no voice range yet gets a line to measure it once
/// (`VoiceRangeSheet`); a turn heard only (a longer sentence, a free answer) shows nothing.
struct SpokenGateLine: View {
    let turn: SpokenTurn
    /// Opening the details (the screen stops going on by itself while they are open).
    var onDetails: (() -> Void)? = nil
    @State private var open = false
    @State private var measuring = false

    var body: some View {
        Group {
            if let check = turn.check, let step = turn.gateStep {
                SpeakGateBadge(check: check, step: step, onDetails: turn.verdict == nil || check.score == nil ? nil : {
                    SoundService.shared.pon(open: true)
                    Haptics.selection()
                    onDetails?()
                    open = true
                })
                .frame(maxWidth: 460)
                .sheet(isPresented: $open) {
                    SpokenDetailsSheet(turn: turn)
                        .presentationDetents([.large])
                }
            } else if turn.needsRange {
                Button {
                    measuring = true
                } label: {
                    Label(L("声の高さを一度はかると、声調も確かめます"), systemImage: "waveform.path.ecg")
                        .scaledFont(size: 13, weight: .semibold)
                        .foregroundStyle(Theme.primaryInk)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(Theme.card, in: Capsule())
                }
                .buttonStyle(PressableStyle(scale: 0.97))
                .accessibilityIdentifier("spoken.range")
                .sheet(isPresented: $measuring) { VoiceRangeSheet() }
            }
        }
        .transition(.opacity.combined(with: .scale(scale: 0.96)))
    }
}

/// The pronunciation work's full feedback on the last try (`SpeakFeedbackView`: the elements' scores, what to fix with
/// the numbers, each syllable, the chart in real time, and the learner's voice against the model).
struct SpokenDetailsSheet: View {
    let turn: SpokenTurn
    @Environment(\.dismiss) private var dismiss
    @State private var player = LabPlayer()

    var body: some View {
        NavigationStack {
            ScrollView {
                if let verdict = turn.verdict, let tones = turn.tones {
                    SpeakFeedbackView(verdict: verdict, word: tones, band: turn.reference?.band,
                                      source: turn.reference?.source, samples: turn.lastTake, golden: turn.golden,
                                      previous: turn.previous, player: player)
                        .padding(16)
                        .frame(maxWidth: 640)
                        .frame(maxWidth: .infinity)
                }
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(L("発音の詳しい結果"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("閉じる")) { dismiss() }
                }
            }
        }
        .onDisappear { player.stop() }
    }
}

/// The learner's voice range, measured once with the pronunciation work's own card (`VoiceRangeCard`) and kept for
/// every check.
struct VoiceRangeSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var recorder = VoiceRecorder()

    var body: some View {
        NavigationStack {
            ScrollView {
                VoiceRangeCard(recorder: recorder, hasRange: LearnerVoiceRange.current != nil) { measured in
                    LearnerVoiceRange.save(measured)
                    Haptics.success()
                    dismiss()
                } onCancel: {
                    dismiss()
                }
                .padding(16)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(L("声の高さ"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("閉じる")) { dismiss() }
                }
            }
        }
        .onDisappear { recorder.cancel() }
    }
}
