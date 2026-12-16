import SwiftUI

/// The pass line's verdict on a spoken turn of the learning mode (owner 2026-12-06: 「点数だけ出すのはいい」「タップしたら
/// 詳しい点数とかどこがネイティブと違って…見れるように」「不正解の場合はどこが間違ったかって一言解説…アドバイスも書いて」):
/// the pronunciation work's own badge (`SpeakGateBadge` — 合格 / もう一度 / 不正解, the score, and when it is not a pass,
/// what was off and how to say it). Tapping it opens the full feedback (`SpokenDetailsSheet`).
///
/// A target that could be judged but whose learner has no voice range yet gets a line to measure it once
/// (`VoiceRangeSheet`). A longer sentence or a free answer gets the pronunciation work's sentence badge
/// (`SpokenSentenceBadge`, owner 2026-12-09: every spoken turn scored — understood or not, ネイティブ度, a tap for the
/// details) a moment after the answer, once it is measured.
///
/// Under it, on a turn where the learner made the sentence, the correction of what was said (`SpokenCorrectionCard`,
/// owner 2026-12-09: 「ユーザーがアウトプットしたものを、添削してほしい」 — 発音・文法・語彙 together): `roomy` on a screen that
/// scrolls shows all of it in place; otherwise the corrected sentence and the first thing to fix, the rest behind the tap.
struct SpokenGateLine: View {
    let turn: SpokenTurn
    /// Opening the details (the screen stops going on by itself while they are open).
    var onDetails: (() -> Void)? = nil
    /// The screen scrolls: the whole correction is shown in place.
    var roomy = false
    @State private var open = false
    @State private var openSentence = false
    @State private var openCorrection = false
    @State private var measuring = false

    var body: some View {
        VStack(spacing: 10) {
            pronunciation
            if let correction = turn.correction {
                SpokenCorrectionCard(correction: correction, pronunciation: turn.pronunciationMark,
                                     formula: turn.context.formula, full: roomy) {
                    SoundService.shared.pon(open: true)
                    Haptics.selection()
                    onDetails?()
                    openCorrection = true
                }
                .frame(maxWidth: 460)
                .sheet(isPresented: $openCorrection) {
                    SpokenCorrectionSheet(turn: turn)
                        .presentationDetents([.large])
                }
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            } else if turn.isChecking {
                SpokenCheckingLine()
                    .transition(.opacity)
            }
        }
        .transition(.opacity.combined(with: .scale(scale: 0.96)))
    }

    @ViewBuilder
    private var pronunciation: some View {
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
            } else if let sentence = turn.sentence {
                SpokenSentenceBadge(sentence: sentence) {
                    SoundService.shared.pon(open: true)
                    Haptics.selection()
                    onDetails?()
                    openSentence = true
                }
                .frame(maxWidth: 460)
                .sheet(isPresented: $openSentence) {
                    SpokenSentenceSheet(turn: turn)
                        .presentationDetents([.large])
                }
            } else if turn.isScoring {
                SpokenScoringLine()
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

/// The pronunciation work's full feedback on the last try, as a page of its own (`SpeakFeedbackPage`: the score and the
/// hexagon on the blue, each syllable, the chart with the line to aim for, what to fix).
struct SpokenDetailsSheet: View {
    let turn: SpokenTurn
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let verdict = turn.verdict, let tones = turn.tones {
            SpeakFeedbackPage(verdict: verdict, word: tones, band: turn.reference?.band, source: turn.reference?.source,
                              samples: turn.lastTake, golden: turn.golden, previous: turn.previous,
                              previousElements: turn.previousElements) { dismiss() }
        }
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
