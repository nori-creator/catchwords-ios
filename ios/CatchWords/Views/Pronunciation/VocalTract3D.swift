import SceneKit
import SwiftUI
import UIKit

/// Whether the learner's tongue (height and front–back from the voice's resonances, `VowelPlace`) is shown and coached.
/// Off: checked on real native voices (AISHELL-3, 111 speakers, 2026-11-29), the formant estimate gave 68 % of natives'
/// own syllables a tongue fix, so the learner sees the model's tongue only until a vowel judge passes the lab's line.
nonisolated enum TongueEstimate {
    static let ready = false
}

/// Where the articulators are, 0…1 — the same numbers for the native model and the learner, so the two can be drawn
/// on top of each other. Parts the phone could not measure keep the model's value and are marked as such on the page.
nonisolated struct ArticulatorPose: Equatable, Sendable {
    var jawOpen: Double = 0.3
    /// 0 spread or neutral … 1 rounded and pushed forward.
    var lipRound: Double = 0.2
    var lipSpread: Double = 0.2
    /// 0 low … 1 high (the tongue's highest point).
    var tongueHeight: Double = 0.5
    /// 0 front … 1 back.
    var tongueBack: Double = 0.4
    /// 0 down behind the lower teeth … 1 curled up toward the hard palate (zh ch sh r).
    var tongueTip: Double = 0.1
    /// 0 raised (air through the mouth) … 1 lowered (air through the nose: the n / ng at the end of a syllable).
    var velum: Double = 0
    var airflow: Airflow = .voice

    nonisolated enum Airflow: Equatable, Sendable {
        case voice
        /// A strong puff after the release (p t k q ch c): the seconds of breath.
        case puff(Double)
        /// Friction at a narrow place (s sh x f h).
        case hiss
    }

    /// The lips and jaw as the Face ID camera measured them (`MouthShape` is ARKit's 0…1; a wide-open mouth reads about
    /// 0.6, full rounding 0.6, a full spread 0.5).
    mutating func setLips(_ shape: MouthShape) {
        lipRound = min(1, max(0, shape.round / 0.6))
        lipSpread = min(1, max(0, shape.spread / 0.5))
        jawOpen = min(1, max(0, shape.open / 0.6))
    }

    /// The textbook shape of a syllable — a starting point until natives' faces and tongues are measured in the lab.
    static func textbook(_ parts: PinyinParts?) -> ArticulatorPose {
        var p = ArticulatorPose()
        switch parts?.nucleus {
        case .a: p.jawOpen = 0.85; p.tongueHeight = 0.1; p.tongueBack = 0.55; p.lipRound = 0.05; p.lipSpread = 0.3
        case .o: p.jawOpen = 0.45; p.tongueHeight = 0.45; p.tongueBack = 0.9; p.lipRound = 0.75; p.lipSpread = 0
        case .e: p.jawOpen = 0.45; p.tongueHeight = 0.45; p.tongueBack = 0.7; p.lipRound = 0.05; p.lipSpread = 0.3
        case .i: p.jawOpen = 0.12; p.tongueHeight = 0.95; p.tongueBack = 0.05; p.lipRound = 0; p.lipSpread = 0.8
        // u: 0.68 leaves about 4.6 mm between the back of the tongue and the soft palate in the lab's model (vt2d), like
        // i (4.4) and ü (4.7); 0.9 left 1.5 mm, nearly a hiss.
        case .u: p.jawOpen = 0.15; p.tongueHeight = 0.68; p.tongueBack = 0.95; p.lipRound = 0.95; p.lipSpread = 0
        case .ü: p.jawOpen = 0.12; p.tongueHeight = 0.92; p.tongueBack = 0.08; p.lipRound = 0.85; p.lipSpread = 0
        case nil: p.jawOpen = 0.2; p.tongueHeight = 0.7; p.tongueBack = 0.3
        }
        switch parts?.initial ?? "" {
        // Taiwan Mandarin curls the tip less than Beijing and often drifts toward s z c (Chou & Lee-Kim 2022), so the
        // model curls halfway; a strong Beijing curl and a weak Taiwan one are both right (`docs/pronunciation-articulation.md`).
        case "zh", "ch", "sh", "r": p.tongueTip = 0.6
        case "z", "c", "s": p.tongueTip = 0.45
        default: break
        }
        if let f = parts?.final, f.hasSuffix("n") || f.hasSuffix("ng") { p.velum = 0.6 }
        switch parts?.kind {
        case .aspirated: p.airflow = .puff(0.07)
        case .fricative: p.airflow = .hiss
        default: p.airflow = .voice
        }
        return p
    }
}

/// A side view of the mouth and throat you can turn all the way round: palate, teeth, jaw, lips, tongue, soft palate
/// and the air. Built from shapes in code (no anatomy artwork), in the app's blue and white. The native model is the
/// glowing blue tongue and lips, the learner the solid ones, so where they part is what to change.
@MainActor
final class VocalTractScene {
    let scene = SCNScene()
    let camera = SCNNode()
    private let jaw = SCNNode()
    private let nativeTongue = SCNNode()
    private let learnerTongue = SCNNode()
    private let nativeLips = (upper: SCNNode(), lower: SCNNode())
    private let learnerLips = (upper: SCNNode(), lower: SCNNode())
    private let velum = SCNNode()
    private let air = SCNNode()
    private let larynx = SCNNode()

    /// Lateral width of the extruded shapes (cm).
    private static let width: CGFloat = 3.4

    init() {
        scene.background.contents = UIColor.clear
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = 38
        camera.position = SCNVector3(4, 1.5, 21)
        camera.look(at: SCNVector3(-0.5, -1.2, 0))
        scene.rootNode.addChildNode(camera)

        let key = SCNNode()
        key.light = SCNLight()
        key.light?.type = .directional
        key.light?.intensity = 900
        key.eulerAngles = SCNVector3(-0.6, 0.5, 0)
        scene.rootNode.addChildNode(key)
        let fill = SCNNode()
        fill.light = SCNLight()
        fill.light?.type = .ambient
        fill.light?.intensity = 450
        scene.rootNode.addChildNode(fill)

        // The head's outline as a thin translucent plate behind the mid-line (the cut-away).
        let head = SCNNode(geometry: Self.extrude(Self.headOutline(), depth: 0.15, color: UIColor(white: 0.85, alpha: 0.28)))
        head.position.z = -Float(Self.width) / 2 - 0.2
        scene.rootNode.addChildNode(head)

        // Hard palate with the upper teeth, and the throat's back wall.
        scene.rootNode.addChildNode(SCNNode(geometry: Self.extrude(Self.palate(), depth: Self.width + 0.6,
                                                                    color: UIColor(red: 0.96, green: 0.78, blue: 0.78, alpha: 1))))
        let teeth = SCNNode(geometry: Self.extrude(Self.upperTeeth(), depth: Self.width + 0.4, color: .white))
        scene.rootNode.addChildNode(teeth)
        scene.rootNode.addChildNode(SCNNode(geometry: Self.extrude(Self.throatWall(), depth: Self.width + 0.6,
                                                                    color: UIColor(red: 0.93, green: 0.74, blue: 0.74, alpha: 1))))

        // The lower jaw turns at the joint in front of the ear.
        jaw.position = SCNVector3(-3.6, 1.0, 0)
        let mandible = SCNNode(geometry: Self.extrude(Self.mandible(), depth: Self.width + 0.6,
                                                      color: UIColor(red: 0.95, green: 0.8, blue: 0.8, alpha: 1)))
        mandible.position = SCNVector3(3.6, -1.0, 0)
        jaw.addChildNode(mandible)
        let lowerTeeth = SCNNode(geometry: Self.extrude(Self.lowerTeeth(), depth: Self.width + 0.4, color: .white))
        lowerTeeth.position = SCNVector3(3.6, -1.0, 0)
        jaw.addChildNode(lowerTeeth)
        scene.rootNode.addChildNode(jaw)

        // Soft palate, hanging from the back of the hard palate.
        velum.position = SCNVector3(-2.6, 0.95, 0)
        let flap = SCNNode(geometry: SCNCapsule(capRadius: 0.32, height: 2.0))
        flap.geometry?.firstMaterial = Self.material(UIColor(red: 0.95, green: 0.7, blue: 0.72, alpha: 1))
        flap.position = SCNVector3(-0.25, -0.8, 0)
        flap.eulerAngles.z = 0.35
        velum.addChildNode(flap)
        scene.rootNode.addChildNode(velum)

        // The voice in the larynx: a soft glow that pulses while voicing.
        larynx.geometry = SCNSphere(radius: 0.38)
        larynx.geometry?.firstMaterial = Self.glow(UIColor(red: 0.35, green: 0.7, blue: 1, alpha: 0.8))
        larynx.position = SCNVector3(-3.2, -5.6, 0)
        scene.rootNode.addChildNode(larynx)

        for node in [nativeTongue, learnerTongue] { scene.rootNode.addChildNode(node) }
        for node in [nativeLips.upper, learnerLips.upper] { scene.rootNode.addChildNode(node) }
        for node in [nativeLips.lower, learnerLips.lower] { jaw.addChildNode(node) }
        scene.rootNode.addChildNode(air)
    }

    /// Shows both poses (`learner` nil: only the model).
    /// `learnerTongue` false: the learner's lips, jaw and breath are drawn but not their tongue (its estimate is not yet
    /// good enough to show — `TongueEstimate.ready`).
    func apply(model: ArticulatorPose, learner: ArticulatorPose?, learnerTongue: Bool = true, animated: Bool = true) {
        SCNTransaction.begin()
        SCNTransaction.animationDuration = animated ? 0.45 : 0
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        let pose = learner ?? model
        jaw.eulerAngles.z = Float(-0.26 * pose.jawOpen)
        velum.eulerAngles.z = Float(0.55 * max(model.velum, learner?.velum ?? 0))
        place(lips: nativeLips, pose: model, native: true)
        if let learner {
            place(lips: learnerLips, pose: learner, native: false)
        }
        learnerLips.upper.isHidden = learner == nil
        learnerLips.lower.isHidden = learner == nil
        SCNTransaction.commit()

        nativeTongue.geometry = Self.extrude(Self.tongue(model, jawDrop: pose.jawOpen), depth: Self.width - 0.2,
                                             color: UIColor(red: 0.25, green: 0.62, blue: 1, alpha: 0.42), glowing: true)
        if let learner, learnerTongue {
            self.learnerTongue.geometry = Self.extrude(Self.tongue(learner, jawDrop: learner.jawOpen), depth: Self.width - 0.6,
                                                       color: UIColor(red: 0.98, green: 0.62, blue: 0.64, alpha: 1))
        }
        self.learnerTongue.isHidden = learner == nil || !learnerTongue
        showAir(pose.airflow)
    }

    /// Camera presets: side, front, and three-quarter.
    enum View { case side, front, angled }

    func look(_ view: View) {
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.6
        switch view {
        case .side: camera.position = SCNVector3(-0.5, -1.0, 22)
        case .front: camera.position = SCNVector3(20, -0.5, 0.01)
        case .angled: camera.position = SCNVector3(9, 2.5, 18)
        }
        camera.look(at: SCNVector3(-0.5, -1.2, 0))
        SCNTransaction.commit()
    }

    // MARK: - Lips and air

    private func place(lips: (upper: SCNNode, lower: SCNNode), pose: ArticulatorPose, native: Bool) {
        let width = 2.6 * (1 + 0.3 * pose.lipSpread - 0.4 * pose.lipRound)
        let color = native ? UIColor(red: 0.25, green: 0.62, blue: 1, alpha: 0.5) : UIColor(red: 0.9, green: 0.45, blue: 0.5, alpha: 1)
        for (node, upper) in [(lips.upper, true), (lips.lower, false)] {
            let capsule = SCNCapsule(capRadius: 0.36 + 0.08 * pose.lipRound, height: width)
            capsule.firstMaterial = native ? Self.glow(color) : Self.material(color)
            node.geometry = capsule
            node.eulerAngles.x = .pi / 2
            let forward = 3.15 + 0.55 * pose.lipRound
            if upper {
                node.position = SCNVector3(Float(forward), -0.12, 0)
            } else {
                // In the jaw's frame (the joint at −3.6, 1.0): the lower lip sits just under the upper one when the jaw
                // is closed, and the jaw's turn opens them.
                node.position = SCNVector3(Float(forward + 3.6), Float(-0.86 - 1.0 + 0.12 * pose.lipRound), 0)
            }
        }
    }

    private func showAir(_ flow: ArticulatorPose.Airflow) {
        air.childNodes.forEach { $0.removeFromParentNode() }
        let system = SCNParticleSystem()
        system.particleColor = UIColor(red: 0.6, green: 0.85, blue: 1, alpha: 0.9)
        system.particleSize = 0.08
        system.blendMode = .additive
        system.emitterShape = SCNSphere(radius: 0.25)
        system.spreadingAngle = 12
        system.particleLifeSpan = 0.6
        let emitter = SCNNode()
        switch flow {
        case .voice:
            system.birthRate = 60
            system.particleVelocity = 6
            emitter.position = SCNVector3(3.4, -1.0, 0)
            larynx.opacity = 1
        case .puff(let seconds):
            system.birthRate = 0
            system.loops = true
            system.emissionDuration = 0.12
            system.idleDuration = 0.9
            system.birthRate = CGFloat(500 + 4000 * min(seconds, 0.12))
            system.particleVelocity = 14
            system.particleSize = 0.1
            emitter.position = SCNVector3(3.5, -1.0, 0)
            larynx.opacity = 0.5
        case .hiss:
            system.birthRate = 260
            system.particleVelocity = 18
            system.particleSize = 0.05
            system.spreadingAngle = 4
            emitter.position = SCNVector3(3.2, -0.8, 0)
            larynx.opacity = 0.3
        }
        emitter.eulerAngles.z = -.pi / 2
        emitter.addParticleSystem(system)
        air.addChildNode(emitter)
    }

    // MARK: - Shapes (mid-sagittal outlines in cm: x forward, y up), extruded sideways

    private static func material(_ color: UIColor) -> SCNMaterial {
        let m = SCNMaterial()
        m.diffuse.contents = color
        m.lightingModel = .physicallyBased
        m.roughness.contents = 0.55
        m.metalness.contents = 0.0
        m.transparency = color.cgColor.alpha
        m.isDoubleSided = true
        return m
    }

    private static func glow(_ color: UIColor) -> SCNMaterial {
        let m = SCNMaterial()
        m.diffuse.contents = color
        m.emission.contents = color.withAlphaComponent(0.6)
        m.lightingModel = .constant
        m.transparency = color.cgColor.alpha
        m.blendMode = .add
        m.writesToDepthBuffer = false
        m.isDoubleSided = true
        return m
    }

    private static func extrude(_ path: UIBezierPath, depth: CGFloat, color: UIColor, glowing: Bool = false) -> SCNGeometry {
        path.flatness = 0.05
        let shape = SCNShape(path: path, extrusionDepth: depth)
        shape.chamferRadius = min(0.25, depth / 4)
        shape.firstMaterial = glowing ? glow(color) : material(color)
        return shape
    }

    /// A smooth closed curve through the points (Catmull–Rom as cubic Béziers).
    private static func smooth(_ pts: [CGPoint], closed: Bool = true) -> UIBezierPath {
        let path = UIBezierPath()
        guard pts.count > 2 else { return path }
        path.move(to: pts[0])
        let n = pts.count
        for i in 0..<(closed ? n : n - 1) {
            let p0 = pts[(i - 1 + n) % n], p1 = pts[i], p2 = pts[(i + 1) % n], p3 = pts[(i + 2) % n]
            let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
            let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
            path.addCurve(to: p2, controlPoint1: c1, controlPoint2: c2)
        }
        if closed { path.close() }
        return path
    }

    static func tongue(_ p: ArticulatorPose, jawDrop: Double) -> UIBezierPath {
        let drop = CGFloat(-0.9 * jawDrop)
        let h = CGFloat(p.tongueHeight), b = CGFloat(p.tongueBack), t = CGFloat(p.tongueTip)
        let peak = CGPoint(x: 1.0 - 3.0 * b, y: -1.35 + 2.0 * h + drop * 0.6)
        let blade = CGPoint(x: min(2.0, peak.x + 1.2), y: peak.y - 0.35 - 0.25 * (1 - h))
        let tip = CGPoint(x: 2.35 - 0.95 * t, y: -1.05 + 1.75 * t + drop * 0.8)
        let pts = [
            CGPoint(x: -3.0, y: -3.4),
            CGPoint(x: -3.15, y: -1.7 + 0.4 * (1 - b)),
            CGPoint(x: peak.x - 1.4, y: peak.y - 0.15 - 0.35 * b),
            peak,
            blade,
            tip,
            CGPoint(x: tip.x - 0.35, y: tip.y - 0.45),
            CGPoint(x: 1.6, y: -1.75 + drop),
            CGPoint(x: 0.2, y: -2.2 + drop),
            CGPoint(x: -1.6, y: -2.8 + drop * 0.5),
        ]
        return smooth(pts)
    }

    private static func palate() -> UIBezierPath {
        let upper = [CGPoint(x: 2.9, y: 0.25), CGPoint(x: 2.5, y: 0.75), CGPoint(x: 1.4, y: 1.2), CGPoint(x: 0, y: 1.3),
                     CGPoint(x: -1.6, y: 1.15), CGPoint(x: -2.6, y: 0.95)]
        let path = UIBezierPath()
        path.move(to: upper[0])
        for p in upper.dropFirst() { path.addLine(to: p) }
        path.addLine(to: CGPoint(x: -2.6, y: 1.6))
        path.addLine(to: CGPoint(x: 0, y: 2.0))
        path.addLine(to: CGPoint(x: 2.6, y: 1.5))
        path.addLine(to: CGPoint(x: 3.3, y: 0.9))
        path.close()
        return path
    }

    private static func upperTeeth() -> UIBezierPath {
        smooth([CGPoint(x: 2.55, y: 0.75), CGPoint(x: 3.05, y: 0.55), CGPoint(x: 3.1, y: -0.35), CGPoint(x: 2.85, y: -0.4),
                CGPoint(x: 2.6, y: 0.2)])
    }

    private static func lowerTeeth() -> UIBezierPath {
        smooth([CGPoint(x: 2.55, y: -1.25), CGPoint(x: 2.85, y: -0.55), CGPoint(x: 3.05, y: -0.6), CGPoint(x: 3.0, y: -1.5),
                CGPoint(x: 2.7, y: -1.6)])
    }

    private static func mandible() -> UIBezierPath {
        smooth([CGPoint(x: 2.6, y: -1.5), CGPoint(x: 3.1, y: -1.6), CGPoint(x: 3.2, y: -3.2), CGPoint(x: 2.2, y: -4.0),
                CGPoint(x: -0.5, y: -3.9), CGPoint(x: -2.6, y: -3.6), CGPoint(x: -2.4, y: -3.0), CGPoint(x: 0, y: -2.9),
                CGPoint(x: 2.0, y: -2.3)])
    }

    private static func throatWall() -> UIBezierPath {
        let path = UIBezierPath()
        path.move(to: CGPoint(x: -3.9, y: 1.2))
        path.addLine(to: CGPoint(x: -3.7, y: -6.6))
        path.addLine(to: CGPoint(x: -4.3, y: -6.6))
        path.addLine(to: CGPoint(x: -4.5, y: 1.4))
        path.close()
        return path
    }

    private static func headOutline() -> UIBezierPath {
        smooth([CGPoint(x: 1.5, y: 7.5), CGPoint(x: 3.6, y: 5.6), CGPoint(x: 4.0, y: 3.2), CGPoint(x: 5.0, y: 2.0),
                CGPoint(x: 3.9, y: 1.3), CGPoint(x: 3.7, y: 0.2), CGPoint(x: 3.8, y: -1.0), CGPoint(x: 3.5, y: -2.0),
                CGPoint(x: 3.6, y: -3.5), CGPoint(x: 2.0, y: -4.6), CGPoint(x: -1.0, y: -5.6), CGPoint(x: -1.6, y: -8.0),
                CGPoint(x: -5.6, y: -8.0), CGPoint(x: -6.4, y: -2.0), CGPoint(x: -7.6, y: 3.5), CGPoint(x: -5.0, y: 7.4)])
    }
}

/// The scene in SwiftUI, turnable with a finger (360°).
struct VocalTractView: UIViewRepresentable {
    let model: VocalTractScene

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.scene = model.scene
        view.pointOfView = model.camera
        view.allowsCameraControl = true
        view.defaultCameraController.interactionMode = .orbitTurntable
        view.defaultCameraController.target = SCNVector3(-0.5, -1.2, 0)
        view.backgroundColor = .clear
        view.antialiasingMode = .multisampling4X
        view.rendersContinuously = true
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {}
}
