import ARKit
import SceneKit
import SwiftUI

/// 筋肉の鏡: the front camera with the muscles around the mouth drawn on the learner's own face, lit by how hard each one
/// pulls right now (オーナー 2026-11-29 の参考動画「Muscle camera」「X-Ray Mirror」の方向。絵は借りず、ここで作る).
///
/// Where each muscle lies on the face is not painted by hand: ARKit can build its face mesh for any single movement
/// (`ARFaceGeometry(blendShapes:)`), so for every muscle the vertices that move when its movement is made (FACS: a pucker
/// for 口輪筋, a smile for 大頬骨筋…) are its area. Each frame those areas glow by the muscle's pull; with a vowel chosen,
/// a muscle that should pull glows green when it is in the target's range and amber while it still falls short.
/// Nothing is recorded.
struct MuscleMirrorView: UIViewRepresentable {
    /// The face-tracking session already running (`MouthTracker`'s): one camera, one session.
    let session: ARSession
    /// How hard each muscle should pull for the vowel chosen — the natives' measured pull or the textbook guide
    /// (`MuscleTargets.current`). Empty: just show the pulls.
    var target: [FacialMuscle: Double] = [:]

    func makeCoordinator() -> MuscleMirrorRenderer { MuscleMirrorRenderer() }

    func makeUIView(context: Context) -> ARSCNView {
        let view = ARSCNView()
        view.session = session
        view.delegate = context.coordinator
        view.automaticallyUpdatesLighting = false
        view.scene = SCNScene()
        context.coordinator.setTarget(target)
        return view
    }

    func updateUIView(_ view: ARSCNView, context: Context) {
        context.coordinator.setTarget(target)
    }
}

/// Builds the glowing face each frame, on SceneKit's render thread.
nonisolated final class MuscleMirrorRenderer: NSObject, ARSCNViewDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var target: [FacialMuscle: Double] = [:]
    /// Per muscle, how much each vertex belongs to it (0…1), from ARKit's own face for that movement.
    private lazy var areas: [FacialMuscle: [Float]] = Self.muscleAreas()

    func setTarget(_ muscles: [FacialMuscle: Double]) {
        lock.lock()
        target = muscles
        lock.unlock()
    }

    func renderer(_ renderer: SCNSceneRenderer, nodeFor anchor: ARAnchor) -> SCNNode? {
        guard anchor is ARFaceAnchor else { return nil }
        return SCNNode()
    }

    func renderer(_ renderer: SCNSceneRenderer, didUpdate node: SCNNode, for anchor: ARAnchor) {
        guard let face = anchor as? ARFaceAnchor else { return }
        let values = Dictionary(uniqueKeysWithValues: face.blendShapes.map { ($0.key.rawValue, $0.value.doubleValue) })
        let pulls = FacialMuscle.activations(values)
        lock.lock()
        let target = self.target
        lock.unlock()
        node.geometry = glowingFace(face.geometry, pulls: pulls, target: target)
    }

    private func glowingFace(_ g: ARFaceGeometry, pulls: [FacialMuscle: Double],
                             target: [FacialMuscle: Double]) -> SCNGeometry {
        let n = g.vertices.count
        var colors = [SIMD4<Float>](repeating: SIMD4(0, 0, 0, 0), count: n)
        for (muscle, area) in areas where area.count == n {
            let pull = Float(pulls[muscle] ?? 0)
            let color: SIMD3<Float>
            var strength = 0.18 + 0.82 * pull
            if let want = target[muscle], want > 0.05 {
                let diff = pull - Float(want)
                if abs(diff) <= 0.15 { color = SIMD3(0.2, 0.95, 0.45) }        // in range: green
                else if diff < 0 { color = SIMD3(1.0, 0.65, 0.1); strength = max(strength, 0.55) } // short: amber
                else { color = SIMD3(0.35, 0.65, 1.0) }                           // too much: blue
            } else {
                color = SIMD3(0.95, 0.22, 0.28)                                    // muscle red
            }
            for i in 0..<n where area[i] > 0 {
                let w = area[i] * strength
                let c = colors[i]
                if w > c.w { colors[i] = SIMD4(color * w, w) }
            }
        }
        let vertices = g.vertices.map { SCNVector3($0.x, $0.y, $0.z) }
        let vertexSource = SCNGeometrySource(vertices: vertices)
        let colorData = colors.withUnsafeBufferPointer { Data(buffer: $0) }
        let colorSource = SCNGeometrySource(data: colorData, semantic: .color, vectorCount: n, usesFloatComponents: true,
                                            componentsPerVector: 4, bytesPerComponent: MemoryLayout<Float>.size,
                                            dataOffset: 0, dataStride: MemoryLayout<SIMD4<Float>>.stride)
        let indices = Array(UnsafeBufferPointer(start: g.triangleIndices, count: g.triangleCount * 3))
        let element = SCNGeometryElement(indices: indices, primitiveType: .triangles)
        let geometry = SCNGeometry(sources: [vertexSource, colorSource], elements: [element])
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = UIColor.white
        m.blendMode = .add
        m.writesToDepthBuffer = false
        m.isDoubleSided = false
        geometry.firstMaterial = m
        return geometry
    }

    /// The movements that show each muscle's area on ARKit's face.
    private static let movements: [FacialMuscle: [ARFaceAnchor.BlendShapeLocation]] = [
        .orbicularisOris: [.mouthPucker, .mouthFunnel],
        .zygomaticus: [.mouthSmileLeft, .mouthSmileRight],
        .risorius: [.mouthStretchLeft, .mouthStretchRight],
        .levatorLabii: [.mouthUpperUpLeft, .mouthUpperUpRight],
        .depressorLabii: [.mouthLowerDownLeft, .mouthLowerDownRight],
        .depressorAnguli: [.mouthFrownLeft, .mouthFrownRight],
        .mentalis: [.mouthShrugLower],
        .jawOpeners: [.jawOpen],
    ]

    static func muscleAreas() -> [FacialMuscle: [Float]] {
        guard let neutral = ARFaceGeometry(blendShapes: [:]) else { return [:] }
        let base = neutral.vertices
        var out: [FacialMuscle: [Float]] = [:]
        for (muscle, shapes) in movements {
            var moved = [Float](repeating: 0, count: base.count)
            for shape in shapes {
                guard let g = ARFaceGeometry(blendShapes: [shape: 1]), g.vertices.count == base.count else { continue }
                for i in 0..<base.count { moved[i] = max(moved[i], simd_length(g.vertices[i] - base[i])) }
            }
            let peak = moved.max() ?? 0
            guard peak > 0 else { continue }
            // The muscle's area: where the movement moves the skin at least a fifth as far as its peak, softly edged.
            out[muscle] = moved.map { d in
                let r = d / peak
                return r < 0.2 ? 0 : min(1, (r - 0.2) / 0.5)
            }
        }
        return out
    }
}
