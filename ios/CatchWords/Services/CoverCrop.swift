import CoreImage
import UIKit
import Vision

/// 単語帳の表紙の切り抜き (owner 2026-11-30: 「単語帳の表紙を取ったらその画像が切り抜けるようにして、切り抜いてそれが表紙に
/// なるようにして」). A cover is a flat rectangle photographed on a desk, at a slant: the book's four corners are found on
/// the phone (Vision's document segmentation, else its rectangles, else what stands out from the background), the learner
/// can move them, and the cover is straightened out of the photo (`CIPerspectiveCorrection`) — the way a scanned page is.
/// All on the phone; nothing but the finished cover is uploaded (as before).
nonisolated enum CoverCrop {
    /// The cover's corners in the upright photo, 0–1 with the origin at the top left.
    struct Quad: Equatable, Sendable {
        var tl: CGPoint
        var tr: CGPoint
        var br: CGPoint
        var bl: CGPoint

        var corners: [CGPoint] { [tl, tr, br, bl] }

        subscript(_ i: Int) -> CGPoint {
            get { corners[i] }
            set {
                switch i {
                case 0: tl = newValue
                case 1: tr = newValue
                case 2: br = newValue
                default: bl = newValue
                }
            }
        }

        /// The photo with a margin, for a photo where no cover was found: the learner pulls the corners in.
        static let inset = Quad(tl: CGPoint(x: 0.08, y: 0.08), tr: CGPoint(x: 0.92, y: 0.08),
                                br: CGPoint(x: 0.92, y: 0.92), bl: CGPoint(x: 0.08, y: 0.92))

        static func rect(_ r: CGRect) -> Quad {
            Quad(tl: CGPoint(x: r.minX, y: r.minY), tr: CGPoint(x: r.maxX, y: r.minY),
                 br: CGPoint(x: r.maxX, y: r.maxY), bl: CGPoint(x: r.minX, y: r.maxY))
        }

        /// The four corners go round one way (no corner dragged across the others): a cover can be cut from it.
        var isConvex: Bool {
            let p = corners
            var sign = 0.0
            for i in 0..<4 {
                let a = p[i], b = p[(i + 1) % 4], c = p[(i + 2) % 4]
                let cross = Double((b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x))
                if abs(cross) < 1e-6 { return false }
                if sign == 0 { sign = cross } else if (cross > 0) != (sign > 0) { return false }
            }
            return true
        }

        /// Every corner sits on the photo's own corner: the photo itself, not a cover found in it.
        var isWholePhoto: Bool {
            let frame = Quad.rect(CGRect(x: 0, y: 0, width: 1, height: 1)).corners
            return zip(corners, frame).allSatisfy { abs($0.x - $1.x) < 0.03 && abs($0.y - $1.y) < 0.03 }
        }

        /// The share of the photo inside the corners (shoelace).
        var area: Double {
            let p = corners
            var s = 0.0
            for i in 0..<4 {
                let a = p[i], b = p[(i + 1) % 4]
                s += Double(a.x * b.y - b.x * a.y)
            }
            return abs(s) / 2
        }
    }

    /// The photo upright (a camera photo is stored sideways with an orientation flag) and at most `maxSide` pixels.
    static func upright(_ image: UIImage, maxSide: CGFloat = 2400) -> UIImage {
        let size = image.size
        let scale = min(1, maxSide / max(size.width, size.height))
        let target = CGSize(width: max(1, floor(size.width * scale)), height: max(1, floor(size.height * scale)))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    /// The cover's corners in an upright photo, or nil when nothing like a cover stands out.
    static func detect(_ image: UIImage) -> Quad? {
        guard let cg = image.cgImage else { return nil }
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        // A book's cover is what document segmentation is made for (a page, a card, a cover on a desk).
        let document = VNDetectDocumentSegmentationRequest()
        let rectangles = VNDetectRectanglesRequest()
        rectangles.minimumAspectRatio = 0.3
        rectangles.maximumAspectRatio = 1
        rectangles.minimumSize = 0.25
        rectangles.quadratureTolerance = 30
        rectangles.minimumConfidence = 0.5
        rectangles.maximumObservations = 4
        try? handler.perform([document, rectangles])
        let found = (document.results ?? []) + (rectangles.results ?? [])
        let quads = found.map { o in
            // Vision's points have their origin at the bottom left.
            Quad(tl: CGPoint(x: o.topLeft.x, y: 1 - o.topLeft.y), tr: CGPoint(x: o.topRight.x, y: 1 - o.topRight.y),
                 br: CGPoint(x: o.bottomRight.x, y: 1 - o.bottomRight.y), bl: CGPoint(x: o.bottomLeft.x, y: 1 - o.bottomLeft.y))
        }
        // The document's answer first (it is the cover, not a label on it); a rectangle only when it is large. Vision
        // sometimes answers with the photo itself (its four corners): that is no answer — the learner would have to pull
        // every corner in — so it is passed over (CI 2026-11-30: a notebook on a desk came back as the whole photo).
        let real = quads.filter { $0.isConvex && $0.area >= 0.12 && !$0.isWholePhoto }
        if let q = real.first(where: { $0.area <= 0.92 }) ?? real.first { return q }
        // Nothing rectangular (a cover held in a hand, rounded corners): the box of what stands out from the background.
        let fore = VNGenerateForegroundInstanceMaskRequest()
        try? handler.perform([fore])
        guard let obs = fore.results?.first, !obs.allInstances.isEmpty, let box = maskBounds(obs.instanceMask) else { return nil }
        let q = Quad.rect(box)
        return q.area >= 0.12 && !q.isWholePhoto ? q : nil
    }

    /// The bounds of the labelled pixels of Vision's instance mask (one byte a pixel, 0 = background), 0–1 with the
    /// origin at the top left.
    private static func maskBounds(_ mask: CVPixelBuffer) -> CGRect? {
        CVPixelBufferLockBaseAddress(mask, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
        let w = CVPixelBufferGetWidth(mask), h = CVPixelBufferGetHeight(mask)
        guard let base = CVPixelBufferGetBaseAddress(mask), w > 0, h > 0 else { return nil }
        let row = CVPixelBufferGetBytesPerRow(mask)
        var minX = w, minY = h, maxX = -1, maxY = -1
        let step = 1
        for y in 0..<h {
            let line = (base + y * row).assumingMemoryBound(to: UInt8.self)
            for x in 0..<w where line[x] != 0 {
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX > minX, maxY > minY else { return nil }
        return CGRect(x: CGFloat(minX) / CGFloat(w), y: CGFloat(minY) / CGFloat(h),
                      width: CGFloat(maxX - minX + step) / CGFloat(w), height: CGFloat(maxY - minY + step) / CGFloat(h))
    }

    /// The cover inside `quad`, straightened (the slant of the photo taken out) and at most `maxSide` pixels.
    static func crop(_ image: UIImage, quad: Quad, maxSide: CGFloat = 1600) -> UIImage? {
        guard let cg = image.cgImage else { return nil }
        let w = CGFloat(cg.width), h = CGFloat(cg.height)
        // Core Image's origin is at the bottom left, in pixels.
        func ci(_ p: CGPoint) -> CIVector { CIVector(x: p.x * w, y: (1 - p.y) * h) }
        guard let filter = CIFilter(name: "CIPerspectiveCorrection") else { return nil }
        filter.setValue(CIImage(cgImage: cg), forKey: kCIInputImageKey)
        filter.setValue(ci(quad.tl), forKey: "inputTopLeft")
        filter.setValue(ci(quad.tr), forKey: "inputTopRight")
        filter.setValue(ci(quad.br), forKey: "inputBottomRight")
        filter.setValue(ci(quad.bl), forKey: "inputBottomLeft")
        guard var out = filter.outputImage, out.extent.width >= 8, out.extent.height >= 8 else { return nil }
        let scale = min(1, maxSide / max(out.extent.width, out.extent.height))
        if scale < 1 { out = out.transformed(by: CGAffineTransform(scaleX: scale, y: scale)) }
        let context = CIContext(options: [.useSoftwareRenderer: false])
        guard let made = context.createCGImage(out, from: out.extent.integral) else { return nil }
        return UIImage(cgImage: made)
    }
}
