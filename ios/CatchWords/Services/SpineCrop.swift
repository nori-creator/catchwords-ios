import CoreImage
import UIKit
import Vision

/// 背表紙を撮る (owner 2026-12-06: 「背表紙もスキャンして、そのまま背表紙に、スキャンしたものを使えるようにして、ただ背表紙は
/// 曲がったりすることがあるから読み込んでちゃんと修正してほしい。そのまま使うと曲がったりしてる可能性がある」).
///
/// A spine is a long thin strip, photographed at a slant, often sideways (held across the lap), and not always flat: a soft
/// cover bows. So it is held by six points — its four corners and the middle of each long edge — and straightened in strips
/// along a curve through them: each strip is taken out of the photo with its own perspective (`CIPerspectiveCorrection`)
/// and the strips are stacked, so a bowed spine comes out straight. The spine is found on the phone (Vision's thin
/// rectangles; the middle of each long edge is then pulled onto the strongest edge in the photo there), turned so its top
/// is up, and the learner can move every point and turn it round. Nothing but the finished spine is uploaded.
nonisolated enum SpineCrop {
    /// The spine's corners and the middle of its long edges in the upright photo, 0–1 with the origin at the top left.
    /// `tl`–`tr` is the spine's top (its head), `tl`–`bl` its left edge as it stands on a shelf.
    struct Shape: Equatable, Sendable {
        var tl: CGPoint
        var tr: CGPoint
        var br: CGPoint
        var bl: CGPoint
        /// The middle of the left edge (`tl`–`bl`) and of the right edge (`tr`–`br`): a bowed spine's bend.
        var ml: CGPoint
        var mr: CGPoint

        /// A straight spine: the middles halfway along the edges.
        static func straight(tl: CGPoint, tr: CGPoint, br: CGPoint, bl: CGPoint) -> Shape {
            Shape(tl: tl, tr: tr, br: br, bl: bl, ml: mid(tl, bl), mr: mid(tr, br))
        }

        var points: [CGPoint] { [tl, tr, br, bl, ml, mr] }

        subscript(_ i: Int) -> CGPoint {
            get { points[i] }
            set {
                switch i {
                case 0: tl = newValue
                case 1: tr = newValue
                case 2: br = newValue
                case 3: bl = newValue
                case 4: ml = newValue
                default: mr = newValue
                }
            }
        }

        /// A point on the left edge, `t` from its top (0) to its foot (1): the curve through `tl`, `ml` and `bl`.
        func left(_ t: CGFloat) -> CGPoint { Self.curve(tl, ml, bl, t) }
        func right(_ t: CGFloat) -> CGPoint { Self.curve(tr, mr, br, t) }

        /// The same spine the other way up (its head was taken for its foot).
        var turned: Shape { Shape(tl: br, tr: bl, br: tl, bl: tr, ml: mr, mr: ml) }

        /// The middle of an edge moved when a corner moves, by as much as the halfway point moved: the bend is kept.
        mutating func moveCorner(_ i: Int, to p: CGPoint) {
            let before = self
            self[i] = p
            if i == 0 || i == 3 { ml = Self.add(before.ml, Self.sub(Self.mid(tl, bl), Self.mid(before.tl, before.bl))) }
            if i == 1 || i == 2 { mr = Self.add(before.mr, Self.sub(Self.mid(tr, br), Self.mid(before.tr, before.br))) }
        }

        /// Every strip of the spine has its corners going round one way (no point dragged across the others).
        func isUsable(aspect: CGFloat) -> Bool {
            let n = 8
            for k in 0..<n {
                let t0 = CGFloat(k) / CGFloat(n), t1 = CGFloat(k + 1) / CGFloat(n)
                let q = [left(t0), right(t0), right(t1), left(t1)].map { CGPoint(x: $0.x * aspect, y: $0.y) }
                if !Self.convex(q) { return false }
            }
            return true
        }

        /// How far the middles are off the straight line, in the photo's shorter side's share (0 = straight).
        func bend(aspect: CGFloat) -> CGFloat {
            let a = Self.sub(ml, Self.mid(tl, bl)), b = Self.sub(mr, Self.mid(tr, br))
            return max(hypot(a.x * aspect, a.y), hypot(b.x * aspect, b.y)) / max(0.01, min(1, aspect))
        }

        /// The quadratic through `a` (t 0), `m` (t ½) and `b` (t 1).
        static func curve(_ a: CGPoint, _ m: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
            let c = CGPoint(x: 2 * m.x - (a.x + b.x) / 2, y: 2 * m.y - (a.y + b.y) / 2)
            let u = 1 - t
            return CGPoint(x: u * u * a.x + 2 * u * t * c.x + t * t * b.x, y: u * u * a.y + 2 * u * t * c.y + t * t * b.y)
        }

        static func mid(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
        static func add(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: a.x + b.x, y: a.y + b.y) }
        static func sub(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: a.x - b.x, y: a.y - b.y) }

        static func convex(_ p: [CGPoint]) -> Bool {
            var sign = 0.0
            for i in 0..<p.count {
                let a = p[i], b = p[(i + 1) % p.count], c = p[(i + 2) % p.count]
                let cross = Double((b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x))
                if abs(cross) < 1e-9 { return false }
                if sign == 0 { sign = cross } else if (cross > 0) != (sign > 0) { return false }
            }
            return true
        }
    }

    /// A spine standing in the middle of the photo, for a photo where none was found: the learner pulls the points onto
    /// it. Across the photo when it is wider than tall (a spine held sideways), with its head at the right.
    static func guess(aspect: CGFloat) -> Shape {
        if aspect > 1 {
            return .straight(tl: CGPoint(x: 0.9, y: 0.44), tr: CGPoint(x: 0.9, y: 0.56),
                             br: CGPoint(x: 0.1, y: 0.56), bl: CGPoint(x: 0.1, y: 0.44))
        }
        return .straight(tl: CGPoint(x: 0.44, y: 0.1), tr: CGPoint(x: 0.56, y: 0.1),
                         br: CGPoint(x: 0.56, y: 0.9), bl: CGPoint(x: 0.44, y: 0.9))
    }

    /// The spine's six points from four corners in any order round: its long edges and which end is its head. Standing
    /// (longer up and down), the upper end is the head; lying (longer across), the right end is — a spine held across
    /// with its head to the right reads top to bottom once turned up, which is how titles run down a spine.
    static func shape(corners c: [CGPoint], aspect: CGFloat) -> Shape? {
        guard c.count == 4 else { return nil }
        func px(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * aspect, y: p.y) }
        func len(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(px(a).x - px(b).x, px(a).y - px(b).y) }
        // The short edges are the ends.
        let ends: [(CGPoint, CGPoint)] = len(c[0], c[1]) + len(c[2], c[3]) <= len(c[1], c[2]) + len(c[3], c[0])
            ? [(c[0], c[1]), (c[2], c[3])] : [(c[1], c[2]), (c[3], c[0])]
        let a = Shape.mid(ends[0].0, ends[0].1), b = Shape.mid(ends[1].0, ends[1].1)
        let d = CGPoint(x: px(b).x - px(a).x, y: px(b).y - px(a).y)
        let headIsA = abs(d.y) >= abs(d.x) ? a.y <= b.y : a.x >= b.x
        let head = headIsA ? ends[0] : ends[1], foot = headIsA ? ends[1] : ends[0]
        // Up the spine, in pixels; its left as it stands is a quarter turn from up (y grows downward).
        let up = CGPoint(x: px(Shape.mid(head.0, head.1)).x - px(Shape.mid(foot.0, foot.1)).x,
                         y: px(Shape.mid(head.0, head.1)).y - px(Shape.mid(foot.0, foot.1)).y)
        let leftward = CGPoint(x: up.y, y: -up.x)
        func lefter(_ p: CGPoint, _ q: CGPoint) -> Bool {
            px(p).x * leftward.x + px(p).y * leftward.y >= px(q).x * leftward.x + px(q).y * leftward.y
        }
        let (tl, tr) = lefter(head.0, head.1) ? (head.0, head.1) : (head.1, head.0)
        let (bl, br) = lefter(foot.0, foot.1) ? (foot.0, foot.1) : (foot.1, foot.0)
        return .straight(tl: tl, tr: tr, br: br, bl: bl)
    }

    // MARK: Finding the spine

    /// The spine in an upright photo, or nil when nothing long and thin stands out.
    static func detect(_ image: UIImage) -> Shape? {
        guard let cg = image.cgImage else { return nil }
        let aspect = CGFloat(cg.width) / CGFloat(max(1, cg.height))
        let request = VNDetectRectanglesRequest()
        // Long and thin (a spine is 1:6 to 1:30), at a slant, a bowed one only roughly square-cornered.
        request.minimumAspectRatio = 0.02
        request.maximumAspectRatio = 0.4
        request.minimumSize = 0.1
        request.quadratureTolerance = 40
        request.minimumConfidence = 0.3
        request.maximumObservations = 12
        try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([request])
        var best: (shape: Shape, length: CGFloat)?
        for o in request.results ?? [] {
            let c = [o.topLeft, o.topRight, o.bottomRight, o.bottomLeft].map { CGPoint(x: $0.x, y: 1 - $0.y) }
            guard let s = shape(corners: c, aspect: aspect), s.isUsable(aspect: aspect) else { continue }
            // The longest one that runs a good way across the photo (a spine, not a line of print).
            let head = Shape.mid(s.tl, s.tr), foot = Shape.mid(s.bl, s.br)
            let length = hypot((head.x - foot.x) * aspect, head.y - foot.y)
            guard length >= 0.3 * max(1, aspect) else { continue }
            if length > (best?.length ?? 0) { best = (s, length) }
        }
        guard var found = best?.shape else { return nil }
        if let gray = Gray(image) { found = snapMiddles(found, in: gray) }
        return found
    }

    /// The middle of each long edge pulled onto the spine's edge in the photo across it (a bowed spine's edge leaves the
    /// straight line between its corners), when that edge is clearly there. The edge is told by which way it steps — the
    /// spine lighter or darker than what is behind it, as found near the corners — so the far edge of the spine (the step
    /// the other way) is not taken for it.
    static func snapMiddles(_ s: Shape, in gray: Gray) -> Shape {
        var out = s
        let w = CGFloat(gray.width), h = CGFloat(gray.height)
        func px(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * w, y: p.y * h) }
        func unit(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x / w, y: p.y / h) }
        let width = (hypot(px(s.tl).x - px(s.tr).x, px(s.tl).y - px(s.tr).y) + hypot(px(s.bl).x - px(s.br).x, px(s.bl).y - px(s.br).y)) / 2
        guard width >= 6 else { return s }
        for (side, (top, foot, other)) in [(s.tl, s.bl, s.tr), (s.tr, s.br, s.tl)].enumerated() {
            let a = px(top), b = px(foot)
            let along = CGPoint(x: b.x - a.x, y: b.y - a.y)
            let length = hypot(along.x, along.y)
            guard length > 20 else { continue }
            let dir = CGPoint(x: along.x / length, y: along.y / length)
            // Outward: away from the other edge.
            var normal = CGPoint(x: -dir.y, y: dir.x)
            let toOther = CGPoint(x: px(other).x - a.x, y: px(other).y - a.y)
            if normal.x * toOther.x + normal.y * toOther.y > 0 { normal = CGPoint(x: -normal.x, y: -normal.y) }
            let band = max(2, width * 0.08)
            // Inside minus outside, across the straight edge at `t` (0 its top … 1 its foot), moved out by `o`.
            func step(_ t: CGFloat, _ o: CGFloat) -> CGFloat {
                var inside: CGFloat = 0, outside: CGFloat = 0
                for k in -4...4 {
                    let u = min(1, max(0, t + CGFloat(k) * 0.012))
                    let c = CGPoint(x: a.x + along.x * u + normal.x * o, y: a.y + along.y * u + normal.y * o)
                    inside += gray.value(x: c.x - normal.x * band, y: c.y - normal.y * band)
                    outside += gray.value(x: c.x + normal.x * band, y: c.y + normal.y * band)
                }
                return (inside - outside) / 9
            }
            /// The strongest step near `t` within `reach`, signed.
            func strongest(_ t: CGFloat, reach: CGFloat, sign: CGFloat?) -> (o: CGFloat, v: CGFloat) {
                var best: (o: CGFloat, v: CGFloat) = (0, -.infinity)
                var o = -reach
                while o <= reach {
                    let v = step(t, o)
                    let score = sign.map { $0 * v } ?? abs(v)
                    if score > best.v { best = (o, score) }
                    o += max(1, reach / 40)
                }
                return best
            }
            // Which way the spine's edge steps, near both corners (the corners sit on the edge there).
            let ends = [0.06, 0.94].map { t -> CGFloat in
                let found = strongest(t, reach: width * 0.5, sign: nil)
                return found.v >= 10 ? (step(t, found.o) >= 0 ? 1 : -1) : 0
            }
            guard ends[0] != 0, ends[0] == ends[1] else { continue }
            let sign = ends[0]
            let here = max(0, sign * step(0.5, 0))
            let found = strongest(0.5, reach: max(width * 0.8, length * 0.12), sign: sign)
            // Only a clear edge, clearly stronger than where the straight line runs.
            guard found.v >= 14, found.v > here * 1.25, abs(found.o) >= 1.5 else { continue }
            let m = CGPoint(x: a.x + along.x / 2 + normal.x * found.o, y: a.y + along.y / 2 + normal.y * found.o)
            if side == 0 { out.ml = unit(m) } else { out.mr = unit(m) }
        }
        return out.isUsable(aspect: w / max(1, h)) ? out : s
    }

    /// A photo in grey, small, for looking at its edges.
    struct Gray: Sendable {
        let width: Int
        let height: Int
        let pixels: [UInt8]

        init(width: Int, height: Int, pixels: [UInt8]) {
            self.width = width
            self.height = height
            self.pixels = pixels
        }

        init?(_ image: UIImage, maxSide: CGFloat = 800) {
            guard let cg = image.cgImage else { return nil }
            let scale = min(1, maxSide / CGFloat(max(cg.width, cg.height)))
            let w = max(1, Int(CGFloat(cg.width) * scale)), h = max(1, Int(CGFloat(cg.height) * scale))
            var buffer = [UInt8](repeating: 0, count: w * h)
            let ok = buffer.withUnsafeMutableBytes { raw -> Bool in
                guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else {
                    return false
                }
                ctx.interpolationQuality = .medium
                ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
                return true
            }
            guard ok else { return nil }
            self.init(width: w, height: h, pixels: buffer)
        }

        /// The grey at a point (pixels, origin at the top left), the nearest pixel; off the photo, its edge.
        func value(x: CGFloat, y: CGFloat) -> CGFloat {
            let i = min(width - 1, max(0, Int(x.rounded())))
            let j = min(height - 1, max(0, Int(y.rounded())))
            return CGFloat(pixels[j * width + i])
        }
    }

    // MARK: Straightening

    /// The spine inside `shape`, straightened (slant, perspective and bend taken out), standing with its head up, at most
    /// `maxSide` pixels long.
    static func straighten(_ image: UIImage, shape s: Shape, maxSide: CGFloat = 1600) -> UIImage? {
        guard let cg = image.cgImage, let filter = CIFilter(name: "CIPerspectiveCorrection") else { return nil }
        let w = CGFloat(cg.width), h = CGFloat(cg.height)
        func px(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * w, y: p.y * h) }
        func dist(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(px(a).x - px(b).x, px(a).y - px(b).y) }
        // A straight spine is one strip; a bowed one, enough strips that each is straight to the eye.
        let strips = s.bend(aspect: w / max(1, h)) < 0.004 ? 1 : 16
        var tops: [CGFloat] = [0]
        var lengths: [CGFloat] = []
        for k in 0..<strips {
            let t0 = CGFloat(k) / CGFloat(strips), t1 = CGFloat(k + 1) / CGFloat(strips)
            lengths.append((dist(s.left(t0), s.left(t1)) + dist(s.right(t0), s.right(t1))) / 2)
        }
        let length = lengths.reduce(0, +)
        let width = (dist(s.tl, s.tr) + dist(s.bl, s.br) + dist(s.ml, s.mr)) / 3
        guard length >= 8, width >= 2 else { return nil }
        let scale = min(1, maxSide / length)
        let outW = max(2, (width * scale).rounded()), outH = max(8, (length * scale).rounded())
        for l in lengths { tops.append(tops.last! + l / length * outH) }
        let source = CIImage(cgImage: cg)
        // Core Image's origin is at the bottom left, in pixels.
        func ci(_ p: CGPoint) -> CIVector { CIVector(x: p.x * w, y: (1 - p.y) * h) }
        var out = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: outW, height: outH))
        for k in 0..<strips {
            // Each strip reaches a little into the next, so no seam shows between them.
            let t0 = CGFloat(k) / CGFloat(strips)
            let t1 = min(1, CGFloat(k + 1) / CGFloat(strips) + (strips > 1 ? 0.004 : 0))
            filter.setValue(source, forKey: kCIInputImageKey)
            filter.setValue(ci(s.left(t0)), forKey: "inputTopLeft")
            filter.setValue(ci(s.right(t0)), forKey: "inputTopRight")
            filter.setValue(ci(s.right(t1)), forKey: "inputBottomRight")
            filter.setValue(ci(s.left(t1)), forKey: "inputBottomLeft")
            guard let piece = filter.outputImage, piece.extent.width >= 1, piece.extent.height >= 1 else { return nil }
            let top = tops[k], bottom = k == strips - 1 ? outH : tops[k + 1] + (t1 - CGFloat(k + 1) / CGFloat(strips)) * outH
            // Its soft (half see-through) rim cut off and the edge pixels carried out, so the strips meet without a line.
            let e = piece.extent
            let placed = piece
                .cropped(to: e.insetBy(dx: min(1, e.width / 4), dy: min(1, e.height / 4)))
                .clampedToExtent()
                .transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
                .transformed(by: CGAffineTransform(scaleX: outW / e.width, y: (bottom - top) / e.height))
                .transformed(by: CGAffineTransform(translationX: 0, y: outH - bottom))
                .cropped(to: CGRect(x: 0, y: outH - bottom, width: outW, height: bottom - top))
            out = placed.composited(over: out)
        }
        out = out.cropped(to: CGRect(x: 0, y: 0, width: outW, height: outH))
        let context = CIContext(options: [.useSoftwareRenderer: false])
        guard let made = context.createCGImage(out, from: CGRect(x: 0, y: 0, width: outW, height: outH)) else { return nil }
        return UIImage(cgImage: made)
    }

    // MARK: The spine's file

    /// The spine's width over its length, kept in its file's name (the shelf sizes the spine before the picture is read).
    static func aspect(ofPath path: String) -> CGFloat? {
        guard let r = path.range(of: #"-w(\d{1,4})\.jpg$"#, options: .regularExpression) else { return nil }
        let digits = path[r].dropFirst(2).dropLast(4)
        guard let v = Int(digits), v > 0 else { return nil }
        return CGFloat(v) / 1000
    }

    static func fileName(bookId: String, aspect: CGFloat, at date: Date = Date()) -> String {
        "spine-\(bookId.prefix(8))-\(Int(date.timeIntervalSince1970 * 1000))-w\(min(9999, max(1, Int((aspect * 1000).rounded())))).jpg"
    }
}
