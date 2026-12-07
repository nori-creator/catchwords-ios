import ARKit
import SceneKit
import SwiftUI

/// 段7「口元」の試作（開発者だけ）: the front TrueDepth camera reads how open, round and spread the mouth is, compares it with
/// the learner's own shape for each vowel (measured once), and says the one thing to change. Only the numbers stay, on
/// this phone; no camera image is kept or sent.
struct MouthLabView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var tracker = MouthTracker()
    @State private var targets = MouthCalibration.load()
    @State private var vowel: MouthVowel = .a
    @State private var calibrating: MouthVowel?
    @State private var captured: [MouthShape] = []

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if MouthTracker.isSupported {
                        camera
                        meters
                        if targets.count == MouthVowel.allCases.count {
                            practice
                            muscleBars
                        } else {
                            calibrationCard
                        }
                    } else {
                        Text(L("この端末には顔を読むカメラ（TrueDepth）がありません。Face ID のある iPhone・iPad で試してください。"))
                            .scaledFont(size: 15)
                            .foregroundStyle(Theme.foreground)
                            .coachCard()
                    }
                }
                .padding(16)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(L("口の形（試作）"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button(L("閉じる")) { dismiss() } }
            }
            .onAppear { tracker.start() }
            .onDisappear { tracker.stop() }
        }
    }

    private var camera: some View {
        MuscleMirrorView(session: tracker.session, target: MuscleTargets.current(vowel).muscles)
            .frame(height: 300)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(alignment: .topLeading) {
                if !tracker.faceFound {
                    Text(L("顔をカメラに向けてください"))
                        .scaledFont(size: 12, weight: .bold)
                        .foregroundStyle(.white)
                        .padding(8)
                        .background(.black.opacity(0.5), in: Capsule())
                        .padding(8)
                }
            }
    }

    /// The muscles the chosen vowel needs: the learner's pull against the guide (green in range, amber short).
    private var muscleBars: some View {
        let pulls = FacialMuscle.activations(tracker.blend)
        let goal = MuscleTargets.current(vowel)
        let roles = goal.muscles.filter { $0.value > 0.05 }.sorted { $0.value > $1.value }
        return VStack(alignment: .leading, spacing: 8) {
            Text(MuscleText.basis(MuscleTargets.native(vowel)))
                .scaledFont(size: 12, weight: .semibold)
                .foregroundStyle(Theme.muted)
            ForEach(roles, id: \.key) { muscle, want in
                let mine = pulls[muscle] ?? 0
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(MuscleText.name(muscle)).scaledFont(size: 12, weight: .semibold)
                        Spacer()
                        Text(verbatim: "\(Int((mine * 100).rounded()))% / \(Int((want * 100).rounded()))%")
                            .scaledFont(size: 12, weight: .bold, monospacedDigit: true)
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.surface2)
                            Capsule().fill(abs(mine - want) <= 0.15 ? Theme.ok : (mine < want ? Theme.gold : Theme.primary))
                                .frame(width: geo.size.width * min(1, mine))
                            Rectangle().fill(Theme.foreground).frame(width: 2, height: 14)
                                .offset(x: geo.size.width * want - 1)
                        }
                    }
                    .frame(height: 10)
                }
            }
        }
        .coachCard()
    }

    private var meters: some View {
        let target = targets[vowel]
        return VStack(alignment: .leading, spacing: 10) {
            meter(L("口の開き"), tracker.shape.open, target?.open)
            meter(L("唇の丸め"), tracker.shape.round, target?.round)
            meter(L("唇を横に引く"), tracker.shape.spread, target?.spread)
        }
        .coachCard()
    }

    private func meter(_ title: String, _ value: Double, _ target: Double?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).scaledFont(size: 12, weight: .semibold).foregroundStyle(Theme.muted)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.surface2)
                    Capsule().fill(Theme.primary).frame(width: geo.size.width * min(max(value, 0), 1))
                    if let target {
                        let x = geo.size.width * min(max(target, 0), 1)
                        let band = geo.size.width * MouthCoach.tolerance
                        RoundedRectangle(cornerRadius: 3)
                            .stroke(Theme.ok, lineWidth: 2)
                            .frame(width: band * 2, height: 18)
                            .offset(x: x - band)
                    }
                }
            }
            .frame(height: 14)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text(verbatim: "\(Int(value * 100))%"))
    }

    private var practice: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                ForEach(MouthVowel.allCases, id: \.self) { v in
                    Button {
                        vowel = v
                        Haptics.selection()
                    } label: {
                        Text(verbatim: v.syllable)
                            .scaledFont(size: 17, weight: .bold)
                            .foregroundStyle(vowel == v ? .white : Theme.primaryInk)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(vowel == v ? Theme.primary : Theme.primary.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(PressableStyle())
                }
            }
            if let target = targets[vowel] {
                Text(hintText(MouthCoach.hint(tracker.shape, target: target)))
                    .scaledFont(size: 20, weight: .bold)
                    .foregroundStyle(Theme.foreground)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .animation(.easeOut(duration: 0.2), value: MouthCoach.hint(tracker.shape, target: target))
            }
            if let u = targets[.u], let ü = targets[.ü], !MouthCoach.distinct(u, ü) {
                Text(L("あなたの「wū」と「yū」はカメラでは同じ形に見えます。「yū」は唇を丸めたまま、舌を「yī」の位置に。"))
                    .scaledFont(size: 12)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button(L("口の形をはかり直す")) {
                targets = [:]
                MouthCalibration.save([:])
            }
            .scaledFont(size: 13, weight: .semibold)
        }
        .coachCard()
    }

    private var calibrationCard: some View {
        let next = MouthVowel.allCases.first { targets[$0] == nil } ?? .a
        return VStack(alignment: .leading, spacing: 10) {
            Text(L("まず、あなたの口の形をはかります"))
                .scaledFont(size: 17, weight: .bold)
                .foregroundStyle(Theme.foreground)
            Text(L("口の形は人によって違うので、6つの母音をあなた自身の形で覚えます（数だけをこの端末に残します）。"))
                .scaledFont(size: 13)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Text(verbatim: next.syllable)
                .scaledFont(size: 44, weight: .bold)
                .foregroundStyle(Theme.primaryInk)
                .frame(maxWidth: .infinity)
            Button {
                measure(next)
            } label: {
                Text(calibrating == nil ? L("言いながら押す（2秒）") : L("そのまま…"))
                    .scaledFont(size: 15, weight: .bold)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(Theme.primary, in: Capsule())
            }
            .buttonStyle(PressableStyle())
            .disabled(calibrating != nil || !tracker.faceFound)
            Text(L("\(targets.count) / 6"))
                .scaledFont(size: 12)
                .foregroundStyle(Theme.muted)
        }
        .coachCard()
    }

    private func measure(_ v: MouthVowel) {
        calibrating = v
        captured = []
        Task {
            // Skip the first half second (the mouth is still moving into the shape), then gather 1.5 s.
            try? await Task.sleep(for: .milliseconds(500))
            for _ in 0..<30 {
                captured.append(tracker.raw)
                try? await Task.sleep(for: .milliseconds(50))
            }
            if let shape = MouthShape.median(captured) {
                targets[v] = shape
                MouthCalibration.save(targets)
                Haptics.success()
            }
            calibrating = nil
        }
    }

    private func hintText(_ hint: MouthCoach.Hint) -> String {
        switch hint {
        case .good: L("その形です")
        case .openMore: L("もっと口を開けて")
        case .openLess: L("口を少し閉じて")
        case .roundMore: L("唇をもっと丸く前へ")
        case .roundLess: L("唇の丸めをゆるめて")
        case .spreadMore: L("唇をもっと横に引いて")
        case .spreadLess: L("唇を横に引きすぎています")
        }
    }
}

/// The mouth now, smoothed for the meters, and the latest raw reading for calibration.
@MainActor @Observable
final class MouthTracker {
    static var isSupported: Bool { ARFaceTrackingConfiguration.isSupported }

    private(set) var shape = MouthShape.zero
    private(set) var raw = MouthShape.zero
    /// The latest blend shapes as ARKit gives them (for the muscles, `FacialMuscle.activations`).
    private(set) var blend: [String: Double] = [:]
    private(set) var faceFound = false
    private let sink = FaceSink()
    var session: ARSession { sink.session }

    func start() {
        guard Self.isSupported else { return }
        sink.onShape = { [weak self] shape, tracked, values in
            Task { @MainActor in
                guard let self else { return }
                self.faceFound = tracked
                guard tracked else { return }
                self.raw = shape
                self.blend = values
                self.shape = self.shape.blended(toward: shape)
            }
        }
        sink.start()
    }

    func stop() {
        sink.onShape = nil
        sink.stop()
    }
}

/// ARKit's delegate, off the main actor (like the microphone's `MicSink`).
nonisolated final class FaceSink: NSObject, ARSessionDelegate, @unchecked Sendable {
    let session = ARSession()
    var onShape: (@Sendable (MouthShape, Bool, [String: Double]) -> Void)?

    func start() {
        session.delegate = self
        let config = ARFaceTrackingConfiguration()
        config.isLightEstimationEnabled = false
        session.run(config, options: [.resetTracking, .removeExistingAnchors])
    }

    func stop() { session.pause() }

    func session(_ session: ARSession, didUpdate anchors: [ARAnchor]) {
        guard let face = anchors.compactMap({ $0 as? ARFaceAnchor }).first else { return }
        let values = Dictionary(uniqueKeysWithValues: face.blendShapes.map { ($0.key.rawValue, $0.value.doubleValue) })
        onShape?(MouthShape.from(values), face.isTracked, values)
    }
}
