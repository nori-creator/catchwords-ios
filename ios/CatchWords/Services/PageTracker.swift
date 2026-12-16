import AVFoundation
import QuartzCore
import UIKit
import Vision

/// 連続スキャン (owner 2026-12-06, 案 X: 「連続スキャンは新しい画面を作るんじゃなく今のカメラモードで実装して。いつも連続」 —
/// the model is Google Drive's Smart Batch Scanning: hold pages under the camera, they are taken by themselves and read in
/// the background, nobody waits for a page). In 文字 mode the camera's frames are watched for a page (Vision's document
/// segmentation, about ten frames a second); a page held still and sharp for 0.6 s is taken, and the same page is not
/// taken twice: the next shot waits until that page has gone, moved somewhere else, or changed (`AutoShot`).

/// The rule that decides when a page is taken, from what each frame shows. Pure (frames in, a decision out) so it can be
/// tried without a camera (`AutoShotTests`) and the UI previews can drive it with pages of their own.
nonisolated struct AutoShot: Sendable {
    struct Frame: Sendable {
        /// Seconds (any clock that only goes forward).
        var time: Double
        /// The page's corners, 0–1 with the origin at the top left of the frame; nil when no page is seen.
        var quad: CoverCrop.Quad?
        /// How crisp the page is (the luma's mean gradient; compared only with this camera's recent frames).
        var sharpness: Double
        /// The page's look in a few numbers (`PageFrames.signature`): the same page gives nearly the same ones.
        var signature: [Float]
    }

    enum Out: Equatable, Sendable {
        /// No page in view.
        case none
        /// A page in view, held still for this share (0–1) of the time it needs.
        case holding(Double)
        /// Take it now.
        case shoot
        /// The page in view was just taken: waiting for the next one.
        case taken
    }

    /// How long a page must be held still.
    static let steadyFor = 0.6
    /// A corner may move this much (of the frame) from one frame to the next and still count as still.
    static let jitter = 0.012
    /// …and this much since the page was first held.
    static let drift = 0.025
    /// The page must fill this share of the frame (a page far off is too small to read).
    static let minArea = 0.12
    /// The frame must be at least this crisp, against the crispest of the last moments (a frame taken while moving blurs).
    static let sharpShare = 0.7
    /// After a shot: the page gone from view this long means the next one is coming.
    static let goneFor = 0.35
    /// …or the page seen now overlaps the one taken less than this (another page laid beside it).
    static let newPlace = 0.6
    /// …or it looks this different from the one taken (a page turned in place).
    static let samePage = 0.85
    /// Two shots are never closer than this.
    static let gap = 1.0

    /// No shot while paused (a page is being taken, today's words are used up, the review is open).
    var paused = false
    private var anchor: CoverCrop.Quad?
    private var last: CoverCrop.Quad?
    private var since: Double?
    private var sharp: [(t: Double, v: Double)] = []
    private var armed = true
    private var taken: (box: CGRect, signature: [Float])?
    private var goneSince: Double?
    private var lastShot: Double?

    init() {}

    mutating func feed(_ f: Frame) -> Out {
        sharp.append((f.time, f.sharpness))
        sharp.removeAll { f.time - $0.t > 1.5 }
        guard let q = f.quad, Self.usable(q) else {
            anchor = nil
            last = nil
            since = nil
            if goneSince == nil { goneSince = f.time }
            if !armed, let g = goneSince, f.time - g >= Self.goneFor {
                armed = true
                taken = nil
            }
            return .none
        }
        goneSince = nil
        if !armed, let t = taken,
           Self.overlap(q.box, t.box) < Self.newPlace || Self.likeness(f.signature, t.signature) < Self.samePage {
            armed = true
            taken = nil
        }
        let moved = last.map { Self.move(q, $0) } ?? 1
        last = q
        guard armed else {
            anchor = nil
            since = nil
            return .taken
        }
        if paused {
            anchor = nil
            since = nil
            return .holding(0)
        }
        if moved > Self.jitter || anchor.map({ Self.move(q, $0) > Self.drift }) ?? true {
            anchor = q
            since = f.time
            return .holding(0)
        }
        let held = f.time - (since ?? f.time)
        let best = sharp.map(\.v).max() ?? 0
        let crisp = f.sharpness > 0 && f.sharpness >= best * Self.sharpShare
        let rested = lastShot.map { f.time - $0 >= Self.gap } ?? true
        if held >= Self.steadyFor, crisp, rested {
            armed = false
            taken = (q.box, f.signature)
            lastShot = f.time
            anchor = nil
            since = nil
            return .shoot
        }
        return .holding(min(1, held / Self.steadyFor))
    }

    /// A page shot by hand (the shutter): the same page is not taken again by itself.
    mutating func tookByHand(_ f: Frame) {
        guard let q = f.quad, Self.usable(q) else { return }
        armed = false
        taken = (q.box, f.signature)
        lastShot = f.time
        anchor = nil
        since = nil
    }

    /// A page the camera can take: convex, large enough, and not the frame itself (Vision answers with the frame's
    /// corners when it finds no page — and a page that fills the whole frame shows none of its edges).
    static func usable(_ q: CoverCrop.Quad) -> Bool {
        q.isConvex && q.area >= minArea && !q.isWholePhoto
    }

    /// The farthest any corner moved between two quads.
    static func move(_ a: CoverCrop.Quad, _ b: CoverCrop.Quad) -> Double {
        zip(a.corners, b.corners).map { Double(hypot($0.x - $1.x, $0.y - $1.y)) }.max() ?? 0
    }

    /// Intersection over union of two boxes.
    static func overlap(_ a: CGRect, _ b: CGRect) -> Double {
        let i = a.intersection(b)
        guard !i.isNull, i.width > 0, i.height > 0 else { return 0 }
        let inter = Double(i.width * i.height)
        let union = Double(a.width * a.height + b.width * b.height) - inter
        return union > 0 ? inter / union : 0
    }

    /// How alike two signatures are (−1…1; 1 = the same look). Different lengths: unlike.
    static func likeness(_ a: [Float], _ b: [Float]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot: Float = 0
        for i in a.indices { dot += a[i] * b[i] }
        return Double(dot)
    }
}

nonisolated extension CoverCrop.Quad {
    /// The box round the four corners.
    var box: CGRect {
        let xs = corners.map(\.x), ys = corners.map(\.y)
        let minX = xs.min() ?? 0, minY = ys.min() ?? 0
        return CGRect(x: minX, y: minY, width: (xs.max() ?? 0) - minX, height: (ys.max() ?? 0) - minY)
    }

    /// The point between the four corners.
    var centre: CGPoint {
        CGPoint(x: corners.map(\.x).reduce(0, +) / 4, y: corners.map(\.y).reduce(0, +) / 4)
    }
}

/// What one camera frame shows: where the page is, how crisp it is, and its look.
nonisolated enum PageFrames {
    /// The page in `buffer` (the camera's frame as the sensor gives it, not turned): its corners in the frame's unit square
    /// with the origin at the top left — the camera's own "device point" space, which the preview layer converts to the
    /// screen (`CameraService.viewPoint`).
    static func read(_ buffer: CVPixelBuffer, time: Double) -> AutoShot.Frame {
        let request = VNDetectDocumentSegmentationRequest()
        let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up, options: [:])
        try? handler.perform([request])
        guard let o = request.results?.first, o.confidence >= 0.5 else {
            return AutoShot.Frame(time: time, quad: nil, sharpness: 0, signature: [])
        }
        let quad = CoverCrop.Quad(tl: CGPoint(x: o.topLeft.x, y: 1 - o.topLeft.y),
                                  tr: CGPoint(x: o.topRight.x, y: 1 - o.topRight.y),
                                  br: CGPoint(x: o.bottomRight.x, y: 1 - o.bottomRight.y),
                                  bl: CGPoint(x: o.bottomLeft.x, y: 1 - o.bottomLeft.y))
        let (sharpness, signature) = luma(buffer, box: quad.box)
        return AutoShot.Frame(time: time, quad: quad, sharpness: sharpness, signature: signature)
    }

    /// The page's crispness (the mean change of brightness between pixels two apart, on a grid of about 100 × 100 points
    /// inside the page) and its signature (12 × 12 cells' brightness, less their mean, to unit length).
    static func luma(_ buffer: CVPixelBuffer, box: CGRect) -> (Double, [Float]) {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let planar = CVPixelBufferGetPlaneCount(buffer) > 0
        let w = planar ? CVPixelBufferGetWidthOfPlane(buffer, 0) : CVPixelBufferGetWidth(buffer)
        let h = planar ? CVPixelBufferGetHeightOfPlane(buffer, 0) : CVPixelBufferGetHeight(buffer)
        let row = planar ? CVPixelBufferGetBytesPerRowOfPlane(buffer, 0) : CVPixelBufferGetBytesPerRow(buffer)
        guard let raw = planar ? CVPixelBufferGetBaseAddressOfPlane(buffer, 0) : CVPixelBufferGetBaseAddress(buffer),
              w > 8, h > 8 else { return (0, []) }
        let base = raw.assumingMemoryBound(to: UInt8.self)
        // 4 bytes a pixel (BGRA, the simulator's): its green stands for the brightness.
        let stride = planar ? 1 : 4
        let offset = planar ? 0 : 1
        func at(_ x: Int, _ y: Int) -> Int { Int(base[y * row + x * stride + offset]) }
        let inner = box.insetBy(dx: box.width * 0.1, dy: box.height * 0.1)
        let x0 = max(0, Int(inner.minX * CGFloat(w))), x1 = min(w - 3, Int(inner.maxX * CGFloat(w)))
        let y0 = max(0, Int(inner.minY * CGFloat(h))), y1 = min(h - 3, Int(inner.maxY * CGFloat(h)))
        guard x1 > x0 + 12, y1 > y0 + 12 else { return (0, []) }
        let stepX = max(2, (x1 - x0) / 100), stepY = max(2, (y1 - y0) / 100)
        var total = 0, count = 0
        var y = y0
        while y < y1 {
            var x = x0
            while x < x1 {
                let v = at(x, y)
                total += abs(at(x + 2, y) - v) + abs(at(x, y + 2) - v)
                count += 1
                x += stepX
            }
            y += stepY
        }
        let sharpness = count > 0 ? Double(total) / Double(count) : 0
        // The signature: 12 × 12 cells, each the mean of 3 × 3 samples.
        let cells = 12
        var sig = [Float](repeating: 0, count: cells * cells)
        let cw = Double(x1 - x0) / Double(cells), ch = Double(y1 - y0) / Double(cells)
        for cy in 0..<cells {
            for cx in 0..<cells {
                var s = 0
                for sy in 0..<3 {
                    for sx in 0..<3 {
                        let px = x0 + Int((Double(cx) + (Double(sx) + 0.5) / 3) * cw)
                        let py = y0 + Int((Double(cy) + (Double(sy) + 0.5) / 3) * ch)
                        s += at(min(px, w - 1), min(py, h - 1))
                    }
                }
                sig[cy * cells + cx] = Float(s) / 9
            }
        }
        let mean = sig.reduce(0, +) / Float(sig.count)
        var norm: Float = 0
        for i in sig.indices { sig[i] -= mean; norm += sig[i] * sig[i] }
        norm = norm.squareRoot()
        if norm > 1e-3 { for i in sig.indices { sig[i] /= norm } }
        return (sharpness, sig)
    }
}

/// Reads the camera's frames on its own queue (never the main thread) and hands each decision to `deliver`.
nonisolated final class PageTracker: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    struct Update: Sendable {
        var quad: CoverCrop.Quad?
        var out: AutoShot.Out
    }

    let queue = DispatchQueue(label: "catchwords.pages", qos: .userInitiated)
    private var shot = AutoShot()
    private var lastRun: Double = 0
    private var lastFrame: AutoShot.Frame?
    private let deliver: @Sendable (Update) -> Void

    init(deliver: @escaping @Sendable (Update) -> Void) {
        self.deliver = deliver
        super.init()
    }

    func setPaused(_ paused: Bool) {
        queue.async { self.shot.paused = paused }
    }

    /// The learner pressed the shutter over this page: it is not taken again by itself.
    func tookByHand() {
        queue.async { if let f = self.lastFrame { self.shot.tookByHand(f) } }
    }

    func reset() {
        queue.async { self.shot = AutoShot() }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        // About ten frames a second is enough to follow a hand; the rest are let go (late ones are dropped by the
        // output itself while one is being read).
        let now = CACurrentMediaTime()
        guard now - lastRun >= 0.085, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastRun = now
        let frame = PageFrames.read(buffer, time: now)
        lastFrame = frame
        let out = shot.feed(frame)
        deliver(Update(quad: frame.quad.flatMap { AutoShot.usable($0) ? $0 : nil }, out: out))
    }
}

/// Two photos of the same page (taken twice, or held under the camera again): their texts share most of their pairs of
/// characters (Jaccard of the Han bigrams, 0.6 or more). A page photographed twice reads a little differently each time,
/// so the texts are never compared whole.
nonisolated enum PageSimilarity {
    static let threshold = 0.6

    static func same(_ a: String, _ b: String) -> Bool {
        similarity(a, b) >= threshold
    }

    static func similarity(_ a: String, _ b: String) -> Double {
        let x = bigrams(a), y = bigrams(b)
        guard x.count >= 6, y.count >= 6 else { return 0 }
        let inter = x.intersection(y).count
        return Double(inter) / Double(x.union(y).count)
    }

    private static func bigrams(_ s: String) -> Set<String> {
        let han = s.unicodeScalars.filter { $0.properties.isIdeographic }.map { String($0) }
        guard han.count >= 2 else { return [] }
        var out = Set<String>()
        for i in 0..<(han.count - 1) { out.insert(han[i] + han[i + 1]) }
        return out
    }
}
